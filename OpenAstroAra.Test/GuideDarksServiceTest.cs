#region "copyright"
/*
    Copyright (c) 2026 Open Astro and the OpenAstro Ara contributors

    This file is part of OpenAstro Ara (forked from N.I.N.A.).

    This Source Code Form is subject to the terms of the Mozilla Public
    License, v. 2.0. If a copy of the MPL was not distributed with this
    file, You can obtain one at http://mozilla.org/MPL/2.0/.
*/
#endregion "copyright"

using NUnit.Framework;
using OpenAstroAra.Server.Contracts;
using OpenAstroAra.Server.Services;
using System;
using System.Collections.Generic;
using System.Linq;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Test {

    /// <summary>Guide darks match what Ara guides with: the switch rule, the build over every binning, the light check
    /// and the cover. A fake rig; nothing here talks to a real guider or cover.</summary>
    [TestFixture]
    public class GuideDarksServiceTest {

        private static readonly int[] PendingTwo = { 2 };
        private static readonly string[] PutTwo = { "put 2" };
        private static readonly string[] BuildBothEndOnOne = {
                    "light check", "bin 2", "build 2 500-4000", "keep 2", "bin 1", "build 1 500-4000", "keep 1",
                };
        private static readonly int[] OneAndTwo = { 1, 2 };
        private static readonly int[] OneOnly = { 1 };
        private static readonly string[] LightCheckOnly = { "light check" };
        private static readonly string[] CoverClosedCheckedOpened = { "close cover", "light check", "open cover" };

        private static readonly DateTimeOffset Now = new(2026, 12, 18, 4, 0, 0, TimeSpan.Zero);

        // 3.76 µm at 2000 mm: 0.39″/px, so Ara may bin 2×2.
        private static Phd2SettingsDto ProfileSettings(int focal = 2000, int gain = 50) =>
            new("localhost", 4400, "", false, 0, 0, 0, 0, 0,
                GuideFocalLength: focal, GuidePixelSize: 3.76, GuiderCamera: "Alpaca Camera", GuiderCameraAlpacaUniqueId: "cam-1",
                GuideCameraGain: gain);

        // Hot pixels and all, and small, so that each test stays quick.
        private static readonly GuideCameraFrames SmallCamera = new() { Width = 320, Height = 240 };

        private sealed class FakeRig : IGuideDarksRig {
            public readonly List<string> Calls = new();
            public Phd2SettingsDto? Profile = ProfileSettings();
            public bool Connected = true;
            public bool Busy;
            public double? Setpoint;
            public int Binning = 1;
            public int MaxBinning = 2;
            public string Cover = "ask";
            public bool CoverMoves = true;
            public GuideDarksTestFrames Frames = SmallCamera.Pair();
            public bool Keep = true;
            public bool PutBack = true;

            public Phd2SettingsDto? Settings() => Profile;
            public bool GuiderConnected() => Connected;
            public bool GuiderBusy() => Busy;
            public Task<double?> CoolerSetpointAsync(CancellationToken ct) => Task.FromResult(Setpoint);
            public Task<int> BinningAsync(CancellationToken ct) => Task.FromResult(Binning);

            public Task<int> SetBinningAsync(int binning, CancellationToken ct) {
                Add($"bin {binning}");
                Binning = Math.Min(binning, MaxBinning);
                return Task.FromResult(Binning);
            }

            public string CoverKind() => Cover;

            public Task<bool> SetCoverAsync(bool open, CancellationToken ct) {
                Add(open ? "open cover" : "close cover");
                return Task.FromResult(CoverMoves);
            }

            public Task<GuideDarksTestFrames> LightSampleAsync(int shortMs, int longMs, CancellationToken ct) {
                Add("light check");
                return Task.FromResult(Frames);
            }

            public Task<string?> BuildAsync(int minMs, int maxMs, int frames, CancellationToken ct) {
                Add($"build {Binning} {minMs}-{maxMs}");
                return Task.FromResult<string?>("/darks/PHD2_dark_lib_1.fit");
            }

            public Task<bool> KeepCopyAsync(string libraryPath, int binning) {
                Add($"keep {binning}");
                return Task.FromResult(Keep);
            }

            public Task<bool> PutCopyInPlaceAsync(string libraryPath, int binning) {
                Add($"put {binning}");
                return Task.FromResult(PutBack);
            }

            private void Add(string call) {
                lock (Calls) { Calls.Add(call); }
            }
        }

        private static (GuideDarksService Svc, FakeRig Rig, InMemoryProfileStore Store) Make() {
            var rig = new FakeRig();
            var store = new InMemoryProfileStore();
            return (new GuideDarksService(rig, store, () => Now), rig, store);
        }

        private static GuideDarksRecordDto Built(int liveBinning = 1, bool kept = true, int gain = 50, DateTimeOffset? at = null) =>
            new("uid:cam-1|", gain, null,
                [new GuideDarkSetDto(1, 500, 4000, at ?? Now.AddDays(-1), kept), new GuideDarkSetDto(2, 500, 4000, at ?? Now.AddDays(-1), kept)],
                LiveBinning: liveBinning, LibraryPath: "/darks/PHD2_dark_lib_1.fit");

        [Test]
        public async Task Missing_darks_keep_the_current_binning_and_schedule_a_build() {
            var (svc, rig, store) = Make();
            using (svc) {
                var answer = await svc.BeforeSwitchAsync(2, 2000, CancellationToken.None).ConfigureAwait(false);

                Assert.That(answer.Allowed, Is.False, "no switch to a binning without darks");
                Assert.That(answer.Reason, Is.EqualTo("none"));
                Assert.That(answer.BuildScheduled, Is.True);
                Assert.That(rig.Calls, Is.Empty, "nothing was put in place or switched");
                Assert.That(store.GetCalibrationState().GuideDarks?.PendingBinnings, Is.EqualTo(PendingTwo));
                var dto = await svc.GetAsync(CancellationToken.None).ConfigureAwait(false);
                Assert.That(dto.Missing, Is.True);
                Assert.That(dto.MissingReason, Is.EqualTo("pending"));
            }
        }

        [Test]
        public async Task An_exposure_outside_the_darks_is_refused() {
            var (svc, _, store) = Make();
            using (svc) {
                store.PutCalibrationState(store.GetCalibrationState() with { GuideDarks = Built() });
                var answer = await svc.BeforeSwitchAsync(1, 6000, CancellationToken.None).ConfigureAwait(false);
                Assert.That(answer.Allowed, Is.False);
                Assert.That(answer.Reason, Is.EqualTo("exposure"));
            }
        }

        [Test]
        public async Task A_switch_to_a_binning_with_kept_darks_puts_them_in_place_first() {
            var (svc, rig, store) = Make();
            using (svc) {
                store.PutCalibrationState(store.GetCalibrationState() with { GuideDarks = Built() });
                var answer = await svc.BeforeSwitchAsync(2, 2000, CancellationToken.None).ConfigureAwait(false);

                Assert.That(answer.Allowed, Is.True);
                Assert.That(rig.Calls, Is.EqualTo(PutTwo));
                Assert.That(store.GetCalibrationState().GuideDarks?.LiveBinning, Is.EqualTo(2));
            }
        }

        [Test]
        public async Task A_switch_whose_darks_cannot_be_put_back_is_refused() {
            var (svc, rig, store) = Make();
            using (svc) {
                rig.PutBack = false;
                store.PutCalibrationState(store.GetCalibrationState() with { GuideDarks = Built() });
                var answer = await svc.BeforeSwitchAsync(2, 2000, CancellationToken.None).ConfigureAwait(false);
                Assert.That(answer.Allowed, Is.False);
                Assert.That(answer.Reason, Is.EqualTo("not_kept"));
            }
        }

        [Test]
        public async Task A_new_gain_or_old_darks_do_not_match() {
            var (svc, rig, store) = Make();
            using (svc) {
                store.PutCalibrationState(store.GetCalibrationState() with { GuideDarks = Built(gain: 30) });
                Assert.That((await svc.MatchAsync(1, 1000, CancellationToken.None).ConfigureAwait(false)).Reason, Is.EqualTo("gain"));

                store.PutCalibrationState(store.GetCalibrationState() with { GuideDarks = Built(at: Now.AddDays(-91)) });
                Assert.That((await svc.MatchAsync(1, 1000, CancellationToken.None).ConfigureAwait(false)).Reason, Is.EqualTo("old"));

                store.PutCalibrationState(store.GetCalibrationState() with { GuideDarks = Built() });
                rig.Setpoint = -10;
                Assert.That((await svc.MatchAsync(1, 1000, CancellationToken.None).ConfigureAwait(false)).Reason, Is.EqualTo("temperature"));

                rig.Setpoint = null;
                Assert.That((await svc.MatchAsync(1, 1000, CancellationToken.None).ConfigureAwait(false)).Matching, Is.True);
            }
        }

        [Test]
        public async Task A_build_covers_both_binnings_and_ends_on_the_one_in_use() {
            var (svc, rig, store) = Make();
            using (svc) {
                svc.Start();
                svc.Continue();
                await svc.RunTask.WaitAsync(TimeSpan.FromSeconds(10)).ConfigureAwait(false);

                Assert.That(rig.Calls, Is.EqualTo(BuildBothEndOnOne));
                var record = store.GetCalibrationState().GuideDarks!;
                Assert.That(record.Sets.Select(s => s.Binning), Is.EquivalentTo(OneAndTwo));
                Assert.That(record.LiveBinning, Is.EqualTo(1));
                var dto = await svc.GetAsync(CancellationToken.None).ConfigureAwait(false);
                Assert.That(dto.State, Is.EqualTo(GuideDarksService.Done));
                Assert.That(dto.Missing, Is.False, "the Rig setup item goes once they are built");
            }
        }

        [Test]
        public async Task A_camera_that_cannot_bin_two_by_two_gets_one_by_one_darks_only() {
            var (svc, rig, store) = Make();
            using (svc) {
                rig.MaxBinning = 1;
                svc.Start();
                svc.Continue();
                await svc.RunTask.WaitAsync(TimeSpan.FromSeconds(10)).ConfigureAwait(false);

                var record = store.GetCalibrationState().GuideDarks!;
                Assert.That(record.Sets.Select(s => s.Binning), Is.EqualTo(OneOnly));
                Assert.That(record.BinTwoUnsupported, Is.True);
                var dto = await svc.GetAsync(CancellationToken.None).ConfigureAwait(false);
                Assert.That(dto.Binnings, Is.EqualTo(OneOnly));
                Assert.That(dto.Missing, Is.False);
            }
        }

        [Test]
        public async Task Stars_in_the_test_frame_stop_the_build() {
            var (svc, rig, store) = Make();
            using (svc) {
                rig.Frames = (SmallCamera with { Stars = 30 }).Pair();
                svc.Start();
                svc.Continue();
                await svc.RunTask.WaitAsync(TimeSpan.FromSeconds(10)).ConfigureAwait(false);

                var dto = await svc.GetAsync(CancellationToken.None).ConfigureAwait(false);
                Assert.That(dto.State, Is.EqualTo(GuideDarksService.Failed));
                Assert.That(dto.Message, Does.Contain("sees stars"));
                Assert.That(rig.Calls, Is.EqualTo(LightCheckOnly), "no dark frame was built");
                Assert.That(store.GetCalibrationState().GuideDarks, Is.Null);
            }
        }

        [Test]
        public async Task Light_in_the_test_frame_stops_the_build() {
            var (svc, rig, _) = Make();
            using (svc) {
                rig.Frames = (SmallCamera with { Sky = 2100 }).Pair();
                svc.Start();
                svc.Continue();
                await svc.RunTask.WaitAsync(TimeSpan.FromSeconds(10)).ConfigureAwait(false);

                var dto = await svc.GetAsync(CancellationToken.None).ConfigureAwait(false);
                Assert.That(dto.State, Is.EqualTo(GuideDarksService.Failed));
                Assert.That(dto.Message, Does.Contain("sees light"));
                Assert.That(rig.Calls.Any(c => c.StartsWith("build", StringComparison.Ordinal)), Is.False);
            }
        }

        [Test]
        public async Task A_cover_Ara_can_close_is_closed_then_opened_again() {
            var (svc, rig, _) = Make();
            using (svc) {
                rig.Cover = "device";
                var started = svc.Start();
                Assert.That(started.State, Is.Not.EqualTo(GuideDarksService.WaitingCap), "no cap to ask for");
                await svc.RunTask.WaitAsync(TimeSpan.FromSeconds(10)).ConfigureAwait(false);

                Assert.That(rig.Calls.First(), Is.EqualTo("close cover"));
                Assert.That(rig.Calls.Last(), Is.EqualTo("open cover"));
                Assert.That((await svc.GetAsync(CancellationToken.None).ConfigureAwait(false)).State, Is.EqualTo(GuideDarksService.Done));
            }
        }

        [Test]
        public async Task The_cover_is_opened_again_after_a_light_leak_too() {
            var (svc, rig, _) = Make();
            using (svc) {
                rig.Cover = "device";
                rig.Frames = (SmallCamera with { Sky = 2100 }).Pair();
                svc.Start();
                await svc.RunTask.WaitAsync(TimeSpan.FromSeconds(10)).ConfigureAwait(false);
                Assert.That(rig.Calls, Is.EqualTo(CoverClosedCheckedOpened));
            }
        }

        [Test]
        public async Task Without_a_cover_device_the_build_waits_for_the_cap() {
            var (svc, rig, _) = Make();
            using (svc) {
                var dto = svc.Start();
                Assert.That(dto.State, Is.EqualTo(GuideDarksService.WaitingCap));
                Assert.That(dto.Cover, Is.EqualTo("ask"));
                await Task.Delay(50).ConfigureAwait(false);
                Assert.That(rig.Calls, Is.Empty, "nothing runs before Continue");
                await svc.StopAsync().ConfigureAwait(false);
                Assert.That((await svc.GetAsync(CancellationToken.None).ConfigureAwait(false)).State, Is.EqualTo(GuideDarksService.Stopped));
            }
        }

        [Test]
        public void A_build_is_refused_while_guiding() {
            var (svc, rig, _) = Make();
            using (svc) {
                rig.Busy = true;
                Assert.Throws<InvalidOperationException>(() => svc.Start());
            }
        }

        [Test]
        public void Two_by_two_is_planned_only_below_half_an_arcsecond_per_pixel() {
            Assert.That(GuideDarksRules.Binnings(ProfileSettings(focal: 2000), null), Is.EqualTo(OneAndTwo));
            Assert.That(GuideDarksRules.Binnings(ProfileSettings(focal: 400), null), Is.EqualTo(OneOnly));
        }

        [Test]
        public void The_estimate_counts_every_exposure_of_the_range() {
            // 0.5–4 s: 0.5+1+…+4 = 18 s × 5 frames = 90 s, +20 s per binning; +5 s of test frames.
            Assert.That(GuideDarksRules.EstimateSeconds(2, 500, 4000), Is.EqualTo(2 * 110 + 5));
        }

        [Test]
        public async Task The_Guiding_step_says_when_guide_darks_are_missing() {
            var store = new InMemoryProfileStore();
            using var tune = new GuidingTuneService(new NoTuneRig(), store, () => Now,
                guideDarksMissing: _ => Task.FromResult<string?>("none"));
            Assert.That((await tune.GetAsync(CancellationToken.None).ConfigureAwait(false)).DarksMissing, Is.True);
        }

        private sealed class NoTuneRig : IGuidingTuneRig {
            public (GuidingTuneSpotDto? Spot, string? Refusal) PickSpot(DateTimeOffset atUtc) => (null, "none");
            public GuidingTuneRecordDto? CalibrationTonight() => null;
            public string? CalibrationTonightStale() => "none";
            public string RigKey() => "rig";
            public Task SlewAsync(double raHours, double decDeg, CancellationToken ct) => Task.CompletedTask;
            public Task AbortSlewAsync() => Task.CompletedTask;
            public Task<(bool Ok, string? Error)> CalibrateAsync(CancellationToken ct) => Task.FromResult((true, (string?)null));
            public Task PrepareAssistantAsync(CancellationToken ct) => Task.CompletedTask;
            public Task<GuidingAssistantStatusDto> StartAssistantAsync(CancellationToken ct) => throw new NotSupportedException();
            public Task<GuidingAssistantStatusDto> AssistantStatusAsync(CancellationToken ct) => throw new NotSupportedException();
            public Task StopAssistantAsync() => Task.CompletedTask;
            public Task StopGuidingAsync() => Task.CompletedTask;
            public Task<GuideOptics?> ReadGuideOpticsAsync(CancellationToken ct) => Task.FromResult<GuideOptics?>(null);
            public Task<bool> AllowGuideSwitchAsync(int binning, int exposureMs, CancellationToken ct) => Task.FromResult(false);
            public Task SetGuideBinningAsync(int binning, CancellationToken ct) => Task.CompletedTask;
            public Task<GuideRateReading?> ReadGuideRatesAsync(CancellationToken ct) => Task.FromResult<GuideRateReading?>(null);
            public Task<bool> SetGuideRatesAsync(double siderealFraction, CancellationToken ct) => Task.FromResult(false);
            public Task<CalibrationStepCount?> ReadCalibrationStepsAsync(CancellationToken ct) => Task.FromResult<CalibrationStepCount?>(null);
            public Task<double?> ReadStarSnrAsync(CancellationToken ct) => Task.FromResult<double?>(null);
            public Task<GuiderAdvancedSettingsDto?> ReadGuiderAdvancedAsync(CancellationToken ct) => Task.FromResult<GuiderAdvancedSettingsDto?>(null);
            public Task<IReadOnlyList<string>> ApplyAssistantAsync(IReadOnlyList<string> which, CancellationToken ct) =>
                Task.FromResult<IReadOnlyList<string>>([]);
            public Task PushTuningAsync(CancellationToken ct) => Task.CompletedTask;
            public Task<GuidedCheckSample> GuidedCheckAsync(TimeSpan duration, CancellationToken ct) =>
                Task.FromResult(new GuidedCheckSample([], [], [], [], null));
        }
    }
}
