#region "copyright"

/*
    Copyright (c) 2026 Open Astro and the OpenAstro Ara contributors

    This file is part of OpenAstro Ara (forked from N.I.N.A.).

    This Source Code Form is subject to the terms of the Mozilla Public
    License, v. 2.0. If a copy of the MPL was not distributed with this
    file, You can obtain one at http://mozilla.org/MPL/2.0/.
*/

#endregion "copyright"

using Microsoft.AspNetCore.Builder;
using Microsoft.AspNetCore.Hosting;
using Microsoft.Extensions.DependencyInjection;
using Moq;
using NUnit.Framework;
using OpenAstroAra.Core.Model;
using OpenAstroAra.Core.Model.Equipment;
using OpenAstroAra.Profile.Interfaces;
using OpenAstroAra.Sequencer.Connections;
using OpenAstroAra.Sequencer.SequenceItem.Autofocus;
using OpenAstroAra.Server;
using OpenAstroAra.Server.Contracts;
using OpenAstroAra.Server.Contracts.Refusals;
using OpenAstroAra.Server.Endpoints;
using OpenAstroAra.Server.Services;
using System;
using System.Collections.Generic;
using System.Linq;
using System.Net.Http;
using System.Net.Http.Json;
using System.Text.Json;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Test {

    /// <summary>#1675 — the focus offset calibration routes end to end over loopback HTTP: a fake motorised
    /// wheel and focuser, and an autofocus executor that scripts a best position (or a failure) per filter and
    /// writes the run record the way the real sweep does.</summary>
    [TestFixture]
    [Category("IO")] // loopback HTTP: not part of the quick unit run
    public class FilterOffsetCalibrationEndpointsTest {

        private const string Base = "/api/v1/equipment/filterwheel/offsets";
        private static readonly string[] LrgbThenL = ["L", "R", "G", "B", "L"];
        private static readonly int[] Untouched4 = [0, 10, 20, 30];
        private static readonly int[] Untouched2 = [0, 10];
        private static readonly FilterFocusOffsetDto[] SavedAfterFailedG = [new(0, 0), new(1, 40)];

        /// <summary>The rig behind the routes. Script: per slot, the best positions its autofocus runs return
        /// in order (null = the run fails).</summary>
        private sealed class Rig : IAsyncDisposable {
            public string[] Names = ["L", "R", "G", "B"];
            public Dictionary<int, Queue<int?>> Script = new();
            public int? BlockOnSlot;
            public int? BlockChangeToSlot;
            public int? BreakChangeToSlot;
            public readonly TaskCompletionSource ChangeBlocked = new(TaskCreationOptions.RunContinuationsAsynchronously);
            /// <summary>Set: the move back to the reference filter at the end (the one change nothing can cancel) waits for it.</summary>
            public TaskCompletionSource? HoldReturn;
            /// <summary>The wheel jams on that move back.</summary>
            public bool BreakReturn;
            public readonly TaskCompletionSource Returning = new(TaskCreationOptions.RunContinuationsAsynchronously);
            public int CurrentSlot = 3;
            public int FocuserPosition = 5000;
            /// <summary>False: the focuser does not say where it is, and no autofocus records where it ended.</summary>
            public bool PositionReadable = true;
            public bool Manual;
            public bool Absolute = true;
            public bool CameraConnected = true;
            public bool FocuserConnected = true;
            public bool WheelConnected = true;
            public string AfFilter = "L";
            public OpticsSettingsDto? Optics;
            public readonly List<(int Slot, string? Filter, string? Trigger)> AutofocusRuns = new();
            public readonly AutofocusRunTracker Tracker = new();
            public readonly ActiveRunSessionRegistry Runs = new();
            public bool PolarAligning;
            /// <summary>How often Emergency Stop was pressed.</summary>
            public long EmergencyStops;
            public readonly InMemoryProfileStore Store = new();
            public readonly OpenAstroAra.Profile.Profile Profile = new();
            public readonly Mock<IBahtinovFocusService> Bahtinov = new();
            public readonly Mock<IGuideFocusService> GuideFocus = new();
            public readonly TaskCompletionSource Blocked = new(TaskCreationOptions.RunContinuationsAsynchronously);
            public WebApplication App = null!;
            public HttpClient Http = null!;
            public FilterOffsetCalibrationService Service = null!;

            public void Seed(params int?[][] perSlot) {
                for (var i = 0; i < perSlot.Length; i++) {
                    Script[i] = new Queue<int?>(perSlot[i]);
                }
            }

            public async Task StartAsync() {
                Store.PutAutofocusSettings(Store.GetAutofocusSettings() with { AfFilter = AfFilter });
                if (Optics is not null) {
                    Store.PutOpticsSettings(Optics);
                }
                var slots = Names.Select((n, i) => new FilterSlotDto(i, n, 0)).ToList();
                var wheel = new Mock<IFilterWheelService>();
                wheel.Setup(w => w.GetAsync(It.IsAny<CancellationToken>())).ReturnsAsync(() =>
                    new FilterWheelDto("fw", "Wheel", WheelConnected ? EquipmentConnectionState.Connected : EquipmentConnectionState.Disconnected, new FilterWheelStateDto("idle", CurrentSlot), slots, Manual));
                var wheelRole = new Mock<IFilterWheelRole>();
                wheelRole.Setup(w => w.ChangeFilter(It.IsAny<FilterInfo>(), It.IsAny<IProgress<ApplicationStatus>?>(), It.IsAny<CancellationToken>()))
                    .Returns(async (FilterInfo f, IProgress<ApplicationStatus>? _, CancellationToken ct) => {
                        if (BlockChangeToSlot == f.Position) {
                            ChangeBlocked.TrySetResult();
                            await Task.Delay(Timeout.Infinite, ct);
                        }
                        if (BreakChangeToSlot == f.Position) {
                            throw new InvalidOperationException("the wheel is stuck");
                        }
                        if (HoldReturn is not null && !ct.CanBeCanceled) {
                            Returning.TrySetResult();
                            await HoldReturn.Task;
                        }
                        if (BreakReturn && !ct.CanBeCanceled) {
                            throw new InvalidOperationException("the wheel jammed");
                        }
                        CurrentSlot = AskedFilter.Find([.. Names.Select((n, i) => new FilterInfo(n, 0, (short)i))], f)!.Position; // as the wheels do
                        return null;
                    });
                var focuser = new Mock<IFocuserService>();
                focuser.Setup(f => f.GetAsync(It.IsAny<CancellationToken>())).ReturnsAsync(() =>
                    new FocuserDto("foc", "Focuser", FocuserConnected ? EquipmentConnectionState.Connected : EquipmentConnectionState.Disconnected,
                        new FocuserCapabilitiesDto(0, 100_000, 2.0, false, Absolute), new FocuserStateDto("idle", FocuserPosition, null, false)));
                var focuserPort = new Mock<IFocuserPort>();
                focuserPort.SetupMoves((p, _) => Task.FromResult(FocuserPosition = p));
                focuserPort.Setup(f => f.GetPosition()).Returns(() => PositionReadable ? FocuserPosition : null);
                var camera = new Mock<ICameraService>();
                camera.Setup(c => c.GetAsync(It.IsAny<CancellationToken>())).ReturnsAsync(() =>
                    new CameraDto("cam", "Camera", CameraConnected ? EquipmentConnectionState.Connected : EquipmentConnectionState.Disconnected,
                        null, new CameraStateDto("idle", null, null, false, null)));
                var profile = new Mock<IProfileService>();
                profile.SetupGet(p => p.ActiveProfile).Returns(Profile);

                var polar = new Mock<IPolarAlignService>();
                polar.SetupGet(p => p.IsActive).Returns(() => PolarAligning);

                var builder = WebApplication.CreateSlimBuilder();
                builder.WebHost.UseUrls("http://127.0.0.1:0");
                builder.Services.AddSingleton<IAutofocusExecutor>(new ScriptedAutofocus(this));
                builder.Services.AddSingleton(Tracker);
                builder.Services.AddSingleton<IBatchJobService>(new InMemoryBatchJobService(null));
                builder.Services.AddSingleton(camera.Object);
                builder.Services.AddSingleton(focuser.Object);
                builder.Services.AddSingleton(focuserPort.Object);
                builder.Services.AddSingleton(wheel.Object);
                builder.Services.AddSingleton(wheelRole.Object);
                builder.Services.AddSingleton<IProfileStore>(Store);
                builder.Services.AddSingleton(profile.Object);
                builder.Services.AddSingleton(Runs);
                builder.Services.AddSingleton(new RigOccupancy().RegisterSession(Runs, () => null)
                    .RegisterPolarAlign(() => polar.Object)
                    .RegisterFilterOffsetCalibration(() => Service)
                    .RegisterAutofocus(() => Tracker)
                    .RegisterBahtinov(() => Bahtinov.Object)
                    .RegisterGuideFocus(() => GuideFocus.Object));
                builder.Services.AddSingleton(Bahtinov.Object);
                builder.Services.AddSingleton(GuideFocus.Object);
                builder.Services.AddSingleton(sp => ActivatorUtilities.CreateInstance<FilterOffsetCalibrationService>(sp, (Func<long>)(() => Interlocked.Read(ref EmergencyStops))));
                builder.Services.ConfigureHttpJsonOptions(opts => {
                    opts.SerializerOptions.TypeInfoResolverChain.Insert(0, AraJsonSerializerContext.Default);
                    opts.SerializerOptions.PropertyNamingPolicy = System.Text.Json.JsonNamingPolicy.SnakeCaseLower; // as Program.cs
                });
                App = builder.Build();
                App.Use(RefusalHandler.Middleware); // as Program.cs: a refusal's answer is built there only (ADR 0022)
                EquipmentEndpoints.MapOffsetCalibration(App.MapGroup("/api/v1/equipment/filterwheel"));
                await App.StartAsync();
                Http = new HttpClient { BaseAddress = new Uri(App.Urls.First()) };
                Service = App.Services.GetRequiredService<FilterOffsetCalibrationService>();
            }

            public async Task<HttpResponseMessage> CalibrateAsync(params int[] positions) =>
                await Http.PostAsJsonAsync<object>(new Uri(Base + "/calibrate", UriKind.Relative),
                    positions.Length == 0 ? new { } : new { positions });

            public async Task<int> PostAsync(string action) {
                using var response = await Http.PostAsync(new Uri($"{Base}/calibration/{action}", UriKind.Relative), null);
                return (int)response.StatusCode;
            }

            public async Task<JsonElement?> GetAsync() {
                using var response = await Http.GetAsync(new Uri(Base + "/calibration", UriKind.Relative));
                if ((int)response.StatusCode == 404) {
                    return null;
                }
                Assert.That((int)response.StatusCode, Is.EqualTo(200));
                return JsonDocument.Parse(await response.Content.ReadAsStringAsync()).RootElement.Clone();
            }

            public async Task<JsonElement> WaitForEndAsync() {
                for (var i = 0; i < 250; i++) {
                    var state = await GetAsync();
                    if (state?.GetProperty("state").GetString() != "running") {
                        return state!.Value;
                    }
                    await Task.Delay(20);
                }
                Assert.Fail("the calibration never ended");
                return default;
            }

            /// <summary>The job of a calibration lands a moment after the calibration itself; until then a new one is refused.</summary>
            public async Task WaitForTheJobAsync() {
                var jobs = App.Services.GetRequiredService<IBatchJobService>();
                var job = Service.Snapshot()!.JobId;
                for (var i = 0; jobs.GetJob(job)?.State is "queued" or "running"; i++) {
                    Assert.That(i, Is.LessThan(250), "the job never landed");
                    await Task.Delay(20);
                }
            }

            public async ValueTask DisposeAsync() {
                Http?.Dispose();
                if (App is not null) {
                    await App.StopAsync();
                    await App.DisposeAsync();
                }
                Profile.Dispose();
            }
        }

        /// <summary>Writes the run record the way AutofocusSweepService does (Begin with the filter in place,
        /// then Complete with the fit, or Fail), and lands the focuser on the scripted best.</summary>
        private sealed class ScriptedAutofocus(Rig rig) : IAutofocusExecutor {
            public async Task<bool> RunAutofocusAsync(IProgress<ApplicationStatus> progress, CancellationToken token) {
                var slot = rig.CurrentSlot;
                using var runCts = CancellationTokenSource.CreateLinkedTokenSource(token);
                rig.Tracker.Begin("classic", rig.FocuserPosition, 9, rig.Names[slot], null, runCts);
                var record = rig.Tracker.Snapshot();
                rig.AutofocusRuns.Add((slot, record.Filter, record.Trigger));
                if (rig.BlockOnSlot == slot) {
                    rig.Blocked.TrySetResult();
                    try {
                        await Task.Delay(Timeout.Infinite, token);
                    } catch (OperationCanceledException) {
                        rig.Tracker.Cancel(rig.FocuserPosition); // as the sweep does (AutofocusSweepService)
                        throw;
                    }
                }
                if (rig.Script[slot].Dequeue() is int best) {
                    rig.FocuserPosition = best;
                    rig.Tracker.SetFit(new FocusCurveFitResult { BestPosition = best, PredictedHfr = 2, RSquared = 0.97, IsUsable = true, WithinSampledRange = true },
                        best - 100, best + 100);
                    if (rig.PositionReadable) {
                        rig.Tracker.Complete(best, 2.0, 40);
                    }
                    return true;
                }
                rig.Tracker.Fail("only 2 of 9 probes had measurable stars", null);
                return false;
            }
        }

        private static JsonElement Row(JsonElement calibration, int position) =>
            calibration.GetProperty("filters").EnumerateArray().Single(f => f.GetProperty("position").GetInt32() == position);

        private static int? IntOrNull(JsonElement e, string name) =>
            e.GetProperty(name).ValueKind == JsonValueKind.Null ? null : e.GetProperty(name).GetInt32();

        private static void SeedProfileOffsets(Rig rig, params int[] offsets) {
            for (var i = 0; i < offsets.Length; i++) {
                rig.Profile.FilterWheelSettings.FilterWheelFilters.Add(new FilterInfo(rig.Names[i], offsets[i], (short)i));
            }
        }

        [Test]
        public async Task Offsets_are_measured_against_the_mean_of_both_reference_runs() {
            await using var rig = new Rig();
            rig.Seed([1000, 1010], [1050], [990], [1100]);
            await rig.StartAsync();

            using var started = await rig.CalibrateAsync(0, 1, 2, 3);
            Assert.That((int)started.StatusCode, Is.EqualTo(202));
            var job = await started.Content.ReadFromJsonAsync<JsonElement>();
            Assert.That(job.GetProperty("job_type").GetString(), Is.EqualTo("filter_offset_calibration"));

            var result = await rig.WaitForEndAsync();
            Assert.That(result.GetProperty("state").GetString(), Is.EqualTo("complete"));
            Assert.That(result.GetProperty("reference_position").GetInt32(), Is.EqualTo(0));
            Assert.That(result.GetProperty("reference_first_position").GetInt32(), Is.EqualTo(1000));
            Assert.That(result.GetProperty("reference_second_position").GetInt32(), Is.EqualTo(1010));
            Assert.That(IntOrNull(Row(result, 0), "offset"), Is.EqualTo(0), "the reference stays 0");
            Assert.That(IntOrNull(Row(result, 1), "offset"), Is.EqualTo(45), "1050 − 1005");
            Assert.That(IntOrNull(Row(result, 2), "offset"), Is.EqualTo(-15), "990 − 1005");
            Assert.That(IntOrNull(Row(result, 3), "offset"), Is.EqualTo(95), "1100 − 1005");
            Assert.That(Row(result, 1).GetProperty("r_squared").GetDouble(), Is.EqualTo(0.97));
            Assert.That(rig.CurrentSlot, Is.EqualTo(0), "the reference filter is back in place");
            Assert.That(rig.FocuserPosition, Is.EqualTo(1010), "the focuser sits at the reference's latest best");
        }

        /// <summary>#2450 — the calibration means the slots that it started with, by their position.</summary>
        [Test]
        public async Task A_calibration_measures_its_slots_also_when_a_wheel_with_other_names_is_connected_meanwhile() {
            await using var rig = new Rig();
            rig.Seed([1000, 1010], [1050], [990]);
            await rig.StartAsync();
            rig.Names = ["R", "G", "L", "B"]; // the calibration still reads L, R, G, B

            using var started = await rig.CalibrateAsync(0, 1, 2);
            await rig.WaitForEndAsync();

            Assert.That(string.Join(" ", rig.AutofocusRuns.Select(r => r.Slot)), Is.EqualTo("0 1 2 0"));
            Assert.That(rig.CurrentSlot, Is.EqualTo(0), "the reference filter goes back to its slot");
        }

        [Test]
        public async Task Each_autofocus_is_recorded_as_an_offset_calibration_run_with_its_filter() {
            await using var rig = new Rig();
            rig.Seed([1000, 1000], [1050], [990], [1100]);
            await rig.StartAsync();

            using var started = await rig.CalibrateAsync(0, 1, 2, 3);
            await rig.WaitForEndAsync();

            Assert.That(rig.AutofocusRuns.Select(r => r.Filter), Is.EqualTo(LrgbThenL));
            Assert.That(rig.AutofocusRuns.Select(r => r.Trigger), Is.All.EqualTo("offset calibration"));
        }

        [TestCase(1000, 1100, true, TestName = "Drift_over_the_CFZ_is_flagged")]
        [TestCase(1000, 1050, false, TestName = "Drift_inside_the_CFZ_is_not_flagged")]
        public async Task Drift_is_checked_against_the_reference_CFZ(int first, int second, bool warned) {
            await using var rig = new Rig {
                // f/8: CFZ ≈ 2.2 µm × 64 = 140.8 µm; at 2 µm/step, half is 35 steps, so the CFZ is 70.
                Optics = new OpticsSettingsDto(FocalLengthMm: 800, ReducerFactor: 1, SensorWidthPx: 0, SensorHeightPx: 0, PixelSizeUm: 0, ApertureMm: 100),
            };
            rig.Seed([first, second], [1050]);
            await rig.StartAsync();

            using var started = await rig.CalibrateAsync(0, 1);
            var result = await rig.WaitForEndAsync();

            Assert.That(result.GetProperty("cfz_steps").GetInt32(), Is.EqualTo(70));
            Assert.That(result.GetProperty("drift_checked").GetBoolean(), Is.True);
            Assert.That(result.GetProperty("drift_warning").GetBoolean(), Is.EqualTo(warned));
            Assert.That(result.GetProperty("state").GetString(), Is.EqualTo("complete"), "a drift warning still completes");
        }

        [Test]
        public async Task Without_optics_or_a_second_reference_the_drift_is_not_checked() {
            await using var rig = new Rig();
            rig.Seed([1000, null], [1050]);
            await rig.StartAsync();

            using var started = await rig.CalibrateAsync(0, 1);
            var result = await rig.WaitForEndAsync();

            Assert.That(result.GetProperty("drift_checked").GetBoolean(), Is.False);
            Assert.That(IntOrNull(Row(result, 1), "offset"), Is.EqualTo(50), "the first reference alone is the baseline");
        }

        [Test]
        public async Task A_failed_filter_keeps_its_previous_offset_after_save() {
            await using var rig = new Rig();
            rig.Seed([1000, 1000], [1040], [null]);
            await rig.StartAsync();
            SeedProfileOffsets(rig, 0, 10, 20);

            using var started = await rig.CalibrateAsync(0, 1, 2);
            var result = await rig.WaitForEndAsync();
            Assert.That(Row(result, 2).GetProperty("status").GetString(), Is.EqualTo("failed"));
            Assert.That(Row(result, 2).GetProperty("failure_reason").GetString(), Does.Contain("measurable stars"));
            Assert.That(Row(result, 2).GetProperty("previous_offset").GetInt32(), Is.EqualTo(20));

            Assert.That(await rig.PostAsync("save"), Is.EqualTo(204));
            var offsets = rig.Profile.FilterWheelSettings.FilterWheelFilters.ToDictionary(f => (int)f.Position, f => f.FocusOffset);
            Assert.That(offsets[1], Is.EqualTo(40), "the measured filter is written");
            Assert.That(offsets[2], Is.EqualTo(20), "the failed filter keeps its offset");
            Assert.That(offsets[0], Is.EqualTo(0));
            Assert.That(rig.Store.GetFilterFocusOffsets().Offsets, Is.EqualTo(SavedAfterFailedG), "Save persists the measured offsets with the profile");
            Assert.That(await rig.GetAsync(), Is.Null, "Save clears the results");
        }

        [Test]
        public async Task A_reference_that_fails_both_times_fails_the_run_with_a_reason() {
            await using var rig = new Rig();
            rig.Seed([null, null], [1050]);
            await rig.StartAsync();

            using var started = await rig.CalibrateAsync(0, 1);
            var result = await rig.WaitForEndAsync();

            Assert.That(result.GetProperty("state").GetString(), Is.EqualTo("failed"));
            Assert.That(result.GetProperty("reason").GetString(), Does.Contain("reference filter L failed both autofocus runs"));
            Assert.That(Row(result, 1).GetProperty("offset").ValueKind, Is.EqualTo(JsonValueKind.Null), "no offset against nothing");
            Assert.That(Row(result, 0).GetProperty("status").GetString(), Is.EqualTo("failed"));
        }

        // Taken for 0, it became the filter's offset.
        [Test]
        public async Task A_best_position_nobody_knows_fails_the_filter() {
            await using var rig = new Rig { PositionReadable = false };
            rig.Seed([1000, 1000], [1050]);
            await rig.StartAsync();

            using var started = await rig.CalibrateAsync(0, 1);
            var result = await rig.WaitForEndAsync();

            Assert.That(result.GetProperty("state").GetString(), Is.EqualTo("failed"));
            Assert.That(result.GetProperty("reason").GetString(), Does.Contain("the focuser does not say where it is"));
        }

        [Test]
        public async Task Cancel_mid_run_leaves_the_offsets_untouched_and_the_reference_in_place() {
            await using var rig = new Rig { BlockOnSlot = 2 };
            rig.Seed([1000, 1000], [1040], [990], [1100]);
            await rig.StartAsync();
            SeedProfileOffsets(rig, 0, 10, 20, 30);

            using var started = await rig.CalibrateAsync(0, 1, 2, 3);
            await rig.Blocked.Task.WaitAsync(TimeSpan.FromSeconds(5));
            Assert.That(await rig.PostAsync("cancel"), Is.EqualTo(204));
            var result = await rig.WaitForEndAsync();

            Assert.That(result.GetProperty("state").GetString(), Is.EqualTo("cancelled"));
            Assert.That(Row(result, 3).GetProperty("status").GetString(), Is.EqualTo("skipped"));
            Assert.That(rig.Profile.FilterWheelSettings.FilterWheelFilters.Select(f => f.FocusOffset), Is.EqualTo(Untouched4));
            Assert.That(rig.CurrentSlot, Is.EqualTo(0), "the reference filter is back in place");
            Assert.That(rig.FocuserPosition, Is.EqualTo(1000), "at the reference's best");
            Assert.That(await rig.PostAsync("cancel"), Is.EqualTo(409), "nothing left to cancel");
        }

        // #2500 — Emergency Stop ends it like Cancel, but what stands still stays where it is.
        [Test]
        public async Task An_Emergency_Stop_leaves_the_wheel_and_the_focuser_where_they_are() {
            await using var rig = new Rig { BlockOnSlot = 2 };
            rig.Seed([1000, 1000], [1040], [990], [1100]);
            await rig.StartAsync();

            using var started = await rig.CalibrateAsync(0, 1, 2, 3);
            await rig.Blocked.Task.WaitAsync(TimeSpan.FromSeconds(5));
            Interlocked.Increment(ref rig.EmergencyStops);
            Assert.That(await rig.PostAsync("cancel"), Is.EqualTo(204));
            var result = await rig.WaitForEndAsync();

            Assert.That(result.GetProperty("state").GetString(), Is.EqualTo("cancelled"));
            Assert.That((rig.CurrentSlot, rig.FocuserPosition), Is.EqualTo((2, 1040)));
        }

        // The wheel and the focuser still move while the reference filter goes back: the run is not over until they are done.
        [TestCase(true, "cancelled", "skipped")]
        [TestCase(false, "complete", "measured")]
        [TestCase(false, "failed", "skipped")]
        public async Task A_calibration_still_runs_while_the_reference_filter_goes_back(bool cancel, string state, string lastFilter) {
            await using var rig = new Rig {
                BlockOnSlot = cancel ? 1 : null,
                BreakChangeToSlot = state == "failed" ? 1 : null,
                HoldReturn = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously),
            };
            rig.Seed([1000, 1000], [1040], [990]);
            await rig.StartAsync();
            var occupancy = rig.App.Services.GetRequiredService<RigOccupancy>();

            using var started = await rig.CalibrateAsync(0, 1, 2);
            if (cancel) {
                await rig.Blocked.Task.WaitAsync(TimeSpan.FromSeconds(5));
                Assert.That(await rig.PostAsync("cancel"), Is.EqualTo(204));
            }
            await rig.Returning.Task.WaitAsync(TimeSpan.FromSeconds(5));

            Assert.That((await rig.GetAsync())!.Value.GetProperty("state").GetString(), Is.EqualTo("running"));
            Assert.That(occupancy.Holder(RigHolding.Focuser), Is.EqualTo("filter-offset calibration"), "nothing else may take the focuser yet");
            using (var second = await rig.CalibrateAsync(0, 1)) {
                Assert.That((int)second.StatusCode, Is.EqualTo(409));
            }
            Assert.That(await rig.PostAsync("save"), Is.EqualTo(409), "nothing to save yet");
            Assert.That(await rig.PostAsync("discard"), Is.EqualTo(409), "nothing to discard yet");

            rig.HoldReturn.SetResult();
            var result = await rig.WaitForEndAsync();
            Assert.That(result.GetProperty("state").GetString(), Is.EqualTo(state));
            Assert.That(Row(result, 2).GetProperty("status").GetString(), Is.EqualTo(lastFilter));
            Assert.That(rig.CurrentSlot, Is.EqualTo(0));
            Assert.That(rig.FocuserPosition, Is.EqualTo(1000));
            Assert.That(occupancy.Holder(RigHolding.Focuser), Is.Null);
        }

        // A return that does not work ends the calibration too, and says so: nothing waits for a wheel that will not come back.
        [TestCase("a jammed wheel", "Could not return to the reference filter L: the wheel jammed")]
        [TestCase("a manual wheel", "Could not return to the reference filter L: the manual filter wheel can't change filters by itself")]
        public async Task A_reference_filter_that_does_not_come_back_ends_the_calibration_with_the_reason(string instead, string reason) {
            await using var rig = new Rig { BlockOnSlot = 1, BreakReturn = instead == "a jammed wheel" };
            rig.Seed([1000, 1000, 1000], [1040]);
            await rig.StartAsync();
            using var started = await rig.CalibrateAsync(0, 1);
            await rig.Blocked.Task.WaitAsync(TimeSpan.FromSeconds(5));
            if (instead == "a manual wheel") {
                rig.Manual = true; // connected in the middle of the calibration
                rig.HoldReturn = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously); // it waits for a hand
            }

            Assert.That(await rig.PostAsync("cancel"), Is.EqualTo(204));
            var result = await rig.WaitForEndAsync();

            Assert.Multiple(() => {
                Assert.That(result.GetProperty("state").GetString(), Is.EqualTo("cancelled"));
                Assert.That(result.GetProperty("reason").GetString(), Is.EqualTo(reason));
                Assert.That(result.GetProperty("filters").EnumerateArray().Select(f => f.GetProperty("status").GetString()), Has.None.EqualTo("pending"));
            });

            await rig.WaitForTheJobAsync();
            (rig.Manual, rig.HoldReturn, rig.BreakReturn, rig.BlockOnSlot) = (false, null, false, null);
            using var again = await rig.CalibrateAsync(0, 1);
            Assert.That((int)again.StatusCode, Is.EqualTo(202), "a new calibration starts");
            Assert.That((await rig.WaitForEndAsync()).GetProperty("state").GetString(), Is.EqualTo("complete"));
        }

        // The job of the calibration before this one may need a moment more to land.
        [TestCase(false)]
        [TestCase(true)]
        public async Task A_calibration_the_job_service_refuses_does_not_stay_running(bool resultsWaitForSave) {
            await using var rig = new Rig();
            rig.Seed([1000, 1000], [1040]);
            await rig.StartAsync();
            var jobs = rig.App.Services.GetRequiredService<IBatchJobService>();
            if (resultsWaitForSave) {
                using var first = await rig.CalibrateAsync(0, 1);
                await rig.WaitForEndAsync();
                await rig.WaitForTheJobAsync();
            }
            var earlier = jobs.Enqueue("filter_offset_calibration", 1, (_, ct) => Task.Delay(Timeout.Infinite, ct), "an earlier calibration");

            using var refused = await rig.CalibrateAsync(0, 1);
            var problem = await refused.Content.ReadFromJsonAsync<JsonElement>();
            Assert.Multiple(() => {
                Assert.That((int)refused.StatusCode, Is.EqualTo(409));
                Assert.That(problem.GetProperty("detail").GetString(), Is.EqualTo("Focus offsets can't be calibrated while an offset calibration is already running."));
                Assert.That(rig.Service.IsRunning, Is.False, "no job runs for it, so nothing would ever end it");
            });
            var kept = await rig.GetAsync();
            Assert.That(kept is { } results ? IntOrNull(Row(results, 1), "offset") : null, Is.EqualTo(resultsWaitForSave ? 40 : (int?)null), "the results before it still wait for Save");
            jobs.TryCancel(earlier.JobId);
        }

        // #2143 — the calibration is a Rig Occupancy routine: Emergency Stop ends the job, not just the autofocus run in it,
        // and the job ends as a cancel does (the reference filter back in place).
        [Test]
        public async Task Emergency_Stop_ends_the_calibration_job() {
            await using var rig = new Rig { BlockOnSlot = 2 };
            rig.Seed([1000, 1000], [1040], [990], [1100]);
            await rig.StartAsync();
            using var started = await rig.CalibrateAsync(0, 1, 2, 3);
            await rig.Blocked.Task.WaitAsync(TimeSpan.FromSeconds(5));
            var occupancy = rig.App.Services.GetRequiredService<RigOccupancy>();
            Assert.That(occupancy.Holder(RigHolding.Focuser), Is.EqualTo("filter-offset calibration"), "the job names itself, not its autofocus run");

            var stop = await new EmergencyStopService(occupancy: occupancy).ExecuteAsync().WaitAsync(TimeSpan.FromSeconds(15));
            var result = await rig.WaitForEndAsync();

            Assert.Multiple(() => {
                Assert.That(stop.FailedRungs, Is.Empty);
                Assert.That(result.GetProperty("state").GetString(), Is.EqualTo("cancelled"));
                Assert.That(rig.CurrentSlot, Is.EqualTo(0), "the reference filter is back in place");
                Assert.That(rig.Service.IsRunning, Is.False);
            });
        }

        [TestCase("plan", "another-routine-running", "a sequence is running", "plan")]
        [TestCase("polar_align", "another-routine-running", "polar alignment is running", "polar_align")]
        [TestCase("autofocus", "another-routine-running", "autofocus is running", "autofocus")]
        [TestCase("bahtinov", "another-routine-running", "the Bahtinov focus readout is running", "bahtinov")]
        [TestCase("guide_focus", "another-routine-running", "guide-camera focus is running", "guide_focus")]
        [TestCase("calibration", "offset-calibration-active", "an offset calibration is already running", null)]
        [TestCase("manual_wheel", "offset-calibration-manual-wheel", "motorised filter wheel", null)]
        [TestCase("relative_focuser", "offset-calibration-relative-focuser", "absolute focuser", null)]
        [TestCase("no_camera", "no-camera", "Connect the camera to", "camera")]
        [TestCase("no_focuser", "focuser-not-connected", "Connect the focuser to", "focuser")]
        [TestCase("no_wheel", "filter-wheel-not-connected", "Connect the filter wheel to", "filter_wheel")]
        [TestCase("no_camera_or_focuser", "no-camera", "Connect the camera and focuser to", "camera, focuser")]
        [TestCase("nothing_picked", "offset-calibration-no-filter", "besides the reference", null)]
        public async Task A_precondition_that_fails_is_a_409_with_the_declared_cause(string precondition, string cause, string detail, string? named) {
            await using var rig = new Rig {
                Manual = precondition == "manual_wheel",
                Absolute = precondition != "relative_focuser",
                CameraConnected = precondition is not ("no_camera" or "no_camera_or_focuser"),
                FocuserConnected = precondition is not ("no_focuser" or "no_camera_or_focuser"),
                WheelConnected = precondition != "no_wheel",
                BlockOnSlot = 1,
            };
            rig.Seed([1000, 1000], [1040]);
            await rig.StartAsync();
            using var runCts = new CancellationTokenSource();
            switch (precondition) {
                case "plan": rig.Runs.Enter(Guid.NewGuid()); break;
                case "polar_align": rig.PolarAligning = true; break;
                case "autofocus": rig.Tracker.Begin("classic", 0, 9, "L", null, runCts); break;
                case "bahtinov": rig.Bahtinov.SetupGet(b => b.IsActive).Returns(true); break;
                case "guide_focus": rig.GuideFocus.SetupGet(g => g.IsActive).Returns(true); break;
                case "calibration":
                    using (var first = await rig.CalibrateAsync(0, 1)) {
                        Assert.That((int)first.StatusCode, Is.EqualTo(202));
                    }
                    await rig.Blocked.Task.WaitAsync(TimeSpan.FromSeconds(5));
                    break;
            }

            using var response = precondition == "nothing_picked" ? await rig.CalibrateAsync(0) : await rig.CalibrateAsync(0, 1);
            Assert.That((int)response.StatusCode, Is.EqualTo(409));
            var problem = await response.Content.ReadFromJsonAsync<JsonElement>();
            Assert.That(problem.GetProperty("reason").GetString(), Is.EqualTo(cause));
            Assert.That(problem.GetProperty("title").GetString(), Is.EqualTo(RefusalCatalog.All.Single(c => c.Token == cause).Title));
            Assert.That(problem.GetProperty("detail").GetString(), Does.Contain(detail));
            // The app does not show the detail of a cause it knows: what is in the way is a parameter too.
            Assert.That(problem.TryGetProperty("routine", out var routine) ? routine.GetString()
                : problem.TryGetProperty("missing", out var missing) ? string.Join(", ", missing.EnumerateArray().Select(m => m.GetString())) : null, Is.EqualTo(named));
            if (precondition == "calibration") {
                Assert.That(await rig.PostAsync("cancel"), Is.EqualTo(204));
                await rig.WaitForEndAsync();
            }
        }

        // The last calibration's results can be on view a moment before its job ends.
        // A start then has no job of its own: it must not read as a calibration that runs for good.
        [Test]
        public async Task A_start_while_the_last_job_still_finishes_is_refused_and_leaves_no_calibration_running() {
            await using var rig = new Rig();
            await rig.StartAsync();
            var jobs = rig.App.Services.GetRequiredService<IBatchJobService>();
            var last = jobs.Enqueue("filter_offset_calibration", 1, (_, ct) => Task.Delay(Timeout.Infinite, ct), "the last run");

            using var refused = await rig.CalibrateAsync(0, 1);
            Assert.That((int)refused.StatusCode, Is.EqualTo(409));
            var problem = await refused.Content.ReadFromJsonAsync<JsonElement>();
            Assert.That(problem.GetProperty("reason").GetString(), Is.EqualTo("offset-calibration-active"));
            Assert.That(rig.Service.IsRunning, Is.False);

            Assert.That(jobs.TryCancel(last.JobId), Is.True);
        }

        [Test]
        public async Task Discard_clears_the_results() {
            await using var rig = new Rig();
            rig.Seed([1000, 1000], [1040]);
            await rig.StartAsync();
            SeedProfileOffsets(rig, 0, 10);

            using var started = await rig.CalibrateAsync(0, 1);
            await rig.WaitForEndAsync();

            Assert.That(await rig.PostAsync("discard"), Is.EqualTo(204));
            Assert.That(await rig.GetAsync(), Is.Null);
            Assert.That(rig.Profile.FilterWheelSettings.FilterWheelFilters.Select(f => f.FocusOffset), Is.EqualTo(Untouched2));
            Assert.That(await rig.PostAsync("discard"), Is.EqualTo(409), "nothing left to discard");
            Assert.That(await rig.PostAsync("save"), Is.EqualTo(409), "nothing left to save");
        }

        [TestCase(new[] { "Ha", "Dark", "OIII", "" }, "", 0, new[] { 0, 2 }, TestName = "Default_picks_skip_dark_and_unnamed_slots_and_the_lowest_pick_is_the_reference")]
        [TestCase(new[] { "L", "R", "OIII" }, "OIII", 2, new[] { 0, 1, 2 }, TestName = "The_profiles_autofocus_filter_is_the_reference")]
        [TestCase(new[] { "R", "lum", "G" }, "", 1, new[] { 0, 1, 2 }, TestName = "Without_an_autofocus_filter_L_or_Lum_is_the_reference")]
        public async Task Default_picks_and_the_reference_choice(string[] names, string afFilter, int reference, int[] measured) {
            await using var rig = new Rig { Names = names, AfFilter = afFilter };
            rig.Seed([1000, 1000], [1000, 1000], [1000, 1000], [1000, 1000]);
            await rig.StartAsync();

            using var started = await rig.CalibrateAsync(); // no positions: the default picks
            Assert.That((int)started.StatusCode, Is.EqualTo(202));
            var result = await rig.WaitForEndAsync();

            Assert.That(result.GetProperty("reference_position").GetInt32(), Is.EqualTo(reference));
            Assert.That(result.GetProperty("filters").EnumerateArray().Select(f => f.GetProperty("position").GetInt32()), Is.EqualTo(measured));
        }

        [Test]
        public async Task Bahtinov_and_guide_camera_focus_are_refused_between_the_calibrations_autofocus_runs() {
            await using var rig = new Rig { BlockChangeToSlot = 1 };
            rig.Seed([1000, 1000], [1040]);
            await rig.StartAsync();
            using var started = await rig.CalibrateAsync(0, 1);
            await rig.ChangeBlocked.Task.WaitAsync(TimeSpan.FromSeconds(5));
            Assert.That(rig.Tracker.IsRunning, Is.False, "in the gap: no autofocus is running");

            var bahtinov = new Mock<IBahtinovFocusService>(MockBehavior.Strict);
            var guideFocus = new Mock<IGuideFocusService>(MockBehavior.Strict);
            var refusals = new[] {
                await Assert.ThrowsAsync<RefusalException>(() => BahtinovFocusEndpoints.StartAsync(new BahtinovFocusStartRequestDto(), bahtinov.Object, rig.Service, CancellationToken.None)),
                await Assert.ThrowsAsync<RefusalException>(() => EquipmentEndpoints.StartGuideFocusAsync(new GuideFocusStartRequestDto(), guideFocus.Object, rig.Service, CancellationToken.None)),
            };

            Assert.That(refusals.Select(r => r!.Cause), Is.All.EqualTo(RefusalCatalog.OffsetCalibrationActive));
            bahtinov.VerifyNoOtherCalls();
            guideFocus.VerifyNoOtherCalls();
            Assert.That(await rig.PostAsync("cancel"), Is.EqualTo(204));
            await rig.WaitForEndAsync();
        }

        [Test]
        public async Task Autofocus_is_refused_while_a_calibration_runs() {
            await using var rig = new Rig { BlockOnSlot = 1 };
            rig.Seed([1000, 1000], [1040]);
            await rig.StartAsync();
            using var started = await rig.CalibrateAsync(0, 1);
            await rig.Blocked.Task.WaitAsync(TimeSpan.FromSeconds(5));

            var jobs = new Mock<IBatchJobService>(MockBehavior.Strict);
            var refusal = Assert.Throws<RefusalException>(() => EquipmentEndpoints.RunAutofocus(new Mock<IAutofocusExecutor>().Object, jobs.Object, rig.Store, rig.Tracker,
                rig.Bahtinov.Object, rig.Service));

            Assert.That(refusal!.Cause, Is.EqualTo(RefusalCatalog.OffsetCalibrationActive));
            jobs.VerifyNoOtherCalls();
            Assert.That(await rig.PostAsync("cancel"), Is.EqualTo(204));
            await rig.WaitForEndAsync();
        }
    }
}
