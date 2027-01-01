#region "copyright"
/*
    Copyright (c) 2026 Open Astro and the OpenAstro Ara contributors

    This file is part of OpenAstro Ara (forked from N.I.N.A.).

    This Source Code Form is subject to the terms of the Mozilla Public
    License, v. 2.0. If a copy of the MPL was not distributed with this
    file, You can obtain one at http://mozilla.org/MPL/2.0/.
*/
#endregion "copyright"

using Microsoft.Extensions.Logging;
using Moq;
using NUnit.Framework;
using OpenAstroAra.Equipment.Equipment.MyGuider.PHD2;
using OpenAstroAra.Astrometry;
using OpenAstroAra.Server.Contracts;
using OpenAstroAra.Server.Contracts.Refusals;
using OpenAstroAra.Server.Services;
using System;
using System.Collections.Generic;
using System.Linq;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Test {

    /// <summary>The Checklist's Guiding step (2026-12-18): one Start moves to the tuning spot, calibrates, then runs
    /// the Guiding Assistant, in the daemon, with a fake rig. Nothing here talks to a real mount or guider.</summary>
    [TestFixture]
    public class GuidingTuneServiceTest {

        private static readonly DateTimeOffset Now = new(2026, 12, 18, 4, 0, 0, TimeSpan.Zero);
        private static readonly GuidingTuneSpotDto Spot = new(5.5, 3, 58, 170);
        private static readonly string[] AllThreeParts = ["slew 5.5 3", "calibrate", "prepare", "assistant", "apply", "check 180"];
        private static readonly string[] MoveAndCalibrate = ["slew 5.5 3", "calibrate"];

        private sealed class FakeRig : IGuidingTuneRig {
            public readonly List<string> Calls = new();
            public string Key = "rig-A";
            public GuidingTuneRecordDto? Tonight;
            public bool CalibrateOk = true;
            public string? CalibrateError;
            public string? GuideCameraLost { get; set; }
            public Queue<string> AssistantStates = new(["measuring", "measuring_backlash", "done"]);
            public InMemoryProfileStore? Store;
            public GuidingAssistantRecommendationsDto? Recommendations = new(
                MinMoveRaPx: 0.2, MinMoveDecPx: 0.3, MinMoveSeeingBased: true, ExposureSec: 1, ExposureMaxSec: 2,
                DriftLimitingExposureSec: null, DecBacklashMs: 420, DecGuideMode: "North", DecAlgorithm: "Lowpass2",
                Messages: Array.Empty<GuidingAssistantMessageDto>());
            public string? BacklashResult = "valid";
            public double? AssistantSnr = 40;
            public double? LiveSnr = 40;
            public GuideOptics? Optics;
            public bool Darks = true;
            public GuideRateReading? Rates;
            public bool SetRatesOk = true;
            public CalibrationStepCount? Steps;
            public GuiderAdvancedSettingsDto? GuiderAdvanced;
            public IReadOnlyList<string>? AppliedWhich;
            public Action? OnApply;

            private void Note(string call) { lock (Calls) { Calls.Add(call); } }

            public RefusalException? Unverified;
            public Task<RefusalException?> PositionUnverifiedRefusalAsync(CancellationToken ct) => Task.FromResult(Unverified);

            public (GuidingTuneSpotDto? Spot, string? Refusal) PickSpot(DateTimeOffset atUtc) => (Spot, null);
            public GuidingTuneRecordDto? CalibrationTonight() => Tonight;
            public string? CalibrationTonightStale() => Tonight is null ? "none" : Tonight.RigKey == Key ? null : "rig";
            public string RigKey() => Key;

            public void ThrowIfMountHeld() { }

            public Task SlewAsync(double raHours, double decDeg, CancellationToken ct, CancellationToken takenOver) { Note($"slew {raHours} {decDeg}"); return Task.CompletedTask; }

            public Task<(bool Ok, string? Error)> CalibrateAsync(CancellationToken ct) {
                Note("calibrate");
                if (CalibrateOk) {
                    Tonight = new GuidingTuneRecordDto(Now, Key, 3);
                }
                return Task.FromResult((CalibrateOk, CalibrateError));
            }

            public Task PrepareAssistantAsync(CancellationToken ct) { Note("prepare"); return Task.CompletedTask; }

            public Task<GuidingAssistantStatusDto> StartAssistantAsync(CancellationToken ct) {
                Note("assistant");
                return Task.FromResult(Status("measuring"));
            }

            public Task<GuidingAssistantStatusDto> AssistantStatusAsync(CancellationToken ct) =>
                Task.FromResult(Status(AssistantStates.Count > 1 ? AssistantStates.Dequeue() : AssistantStates.Peek()));

            public Task StopAssistantAsync() { Note("stop-assistant"); return Task.CompletedTask; }
            public Task StopGuidingAsync() { Note("stop-guiding"); return Task.CompletedTask; }

            public Task<GuideOptics?> ReadGuideOpticsAsync(CancellationToken ct) => Task.FromResult(Optics);
            public Task<bool> AllowGuideSwitchAsync(int binning, int exposureMs, CancellationToken ct) => Task.FromResult(Darks);
            public Task SetGuideBinningAsync(int binning, CancellationToken ct) { Note($"bin {binning}"); return Task.CompletedTask; }
            public Task<GuideRateReading?> ReadGuideRatesAsync(CancellationToken ct) => Task.FromResult(Rates);
            public Task<bool> SetGuideRatesAsync(double siderealFraction, CancellationToken ct) {
                Note($"guide-rate {siderealFraction}");
                return Task.FromResult(SetRatesOk);
            }
            public Task<CalibrationStepCount?> ReadCalibrationStepsAsync(CancellationToken ct) => Task.FromResult(Steps);
            public (int? StepMs, int? DistancePx) CalSetup;
            public Task<(int? StepMs, int? DistancePx)> ReadCalibrationSetupAsync(CancellationToken ct) => Task.FromResult(CalSetup);
            public Task SetCalibrationStepMsAsync(int ms, CancellationToken ct) { Note($"cal-step {ms}"); return Task.CompletedTask; }
            public (double RaRatePxPerSec, double? DecDeg)? LastRate;
            public Task<(double RaRatePxPerSec, double? DecDeg)?> ReadLastCalibrationRateAsync(CancellationToken ct) => Task.FromResult(LastRate);
            public Task<double?> ReadStarSnrAsync(CancellationToken ct) => Task.FromResult(LiveSnr);
            public Task<GuiderAdvancedSettingsDto?> ReadGuiderAdvancedAsync(CancellationToken ct) => Task.FromResult(GuiderAdvanced);

            /// <summary>As the daemon's apply path: the guider takes the values, and they are written back into the profile, by Ara.</summary>
            public Task<IReadOnlyList<string>> ApplyAssistantAsync(IReadOnlyList<string> which, CancellationToken ct) {
                Note("apply");
                AppliedWhich = which;
                OnApply?.Invoke();
                if (Store is { } store) {
                    var p = store.GetPhd2Settings();
                    store.PutPhd2Settings(GuiderService.WithGuidingAssistantApplied(p, new GuidingAssistantAppliedValues {
                        ExposureMs = which.Contains("exposure") ? 1000 : null,
                        MinMoveRaPx = which.Contains("min_move_ra") ? 0.2 : null,
                        MinMoveDecPx = which.Contains("min_move_dec") ? 0.3 : null,
                        DecGuideMode = which.Contains("dec_guide_mode") ? "North" : null,
                    }));
                    var a = store.GetGuiderAdvancedSettings();
                    store.PutGuiderAdvancedSettings(a with {
                        BacklashEnabled = which.Contains("dec_backlash") ? true : a.BacklashEnabled,
                        BacklashPulseMs = which.Contains("dec_backlash") ? 420 : a.BacklashPulseMs,
                        DecAlgorithm = which.Contains("dec_algorithm") ? "Lowpass2" : a.DecAlgorithm,
                        DitherRaOnly = which.Contains("dither_ra_only") ? true : a.DitherRaOnly,
                        DitherRaOnlySetBy = which.Contains("dither_ra_only")
                            ? SettingSetBy.AfterApply(a.DitherRaOnly, true, a.DitherRaOnlySetBy) : a.DitherRaOnlySetBy,
                    });
                }
                return Task.FromResult(which);
            }

            public Task SendDecModeAsync() { Note("dec mode"); return Task.CompletedTask; }

            /// <summary>As the guider's: a cancelled push sends nothing more.</summary>
            public Task PushTuningAsync(CancellationToken ct) { ct.ThrowIfCancellationRequested(); Note("push"); return GuiderTakesPush; }
            public Task GuiderTakesPush = Task.CompletedTask;

            public GuidedCheckSample Check = new([], [], [], [], null);

            public Task<GuidedCheckSample> GuidedCheckAsync(TimeSpan duration, CancellationToken ct) {
                ct.ThrowIfCancellationRequested();
                Note($"check {duration.TotalSeconds}");
                return Task.FromResult(Check);
            }

            private GuidingAssistantStatusDto Status(string state) => new(true, state, 120, true, null, null, null, null, null,
                null, null, null, null, null, null, null, state == "done" ? AssistantSnr : null, null, null, null, null, null, null, null, null,
                state == "done" ? Recommendations : null,
                state == "failed" ? "lost the star" : null) { BacklashResult = state == "done" ? BacklashResult : null };
        }

        private static (GuidingTuneService Svc, FakeRig Rig, InMemoryProfileStore Store) Make() {
            var store = new InMemoryProfileStore();
            var rig = new FakeRig { Store = store };
            var svc = new GuidingTuneService(rig, store, () => Now) { PollInterval = TimeSpan.FromMilliseconds(1) };
            return (svc, rig, store);
        }

        private static async Task<GuidingTuneDto> RunAsync(GuidingTuneService svc, string assistant = "auto") {
            svc.Start(new GuidingTuneStartRequestDto(MoveConfirmed: true, Assistant: assistant));
            await svc.RunTask.WaitAsync(TimeSpan.FromSeconds(10)).ConfigureAwait(false);
            return await svc.GetAsync(CancellationToken.None).ConfigureAwait(false);
        }

        [Test]
        public void A_start_without_the_move_press_is_refused_and_nothing_moves() {
            var (svc, rig, _) = Make();
            using (svc) {
                Assert.Throws<ArgumentOutOfRangeException>(() => svc.Start(new GuidingTuneStartRequestDto(MoveConfirmed: false)));
                Assert.That(rig.Calls, Is.Empty, "no slew without the person's Move the mount");
            }
        }

        // Item L — the move to the spot is refused before the step starts, with the reason the app asks about.
        [Test]
        public async Task A_start_while_the_mounts_position_is_unverified_is_refused_up_front_and_nothing_moves() {
            var (svc, rig, _) = Make();
            using (svc) {
                rig.Unverified = TelescopeService.PositionUnverifiedRefusal(MountPoseTrust.AtHomeOnConnect, canFindHome: true);

                var refusal = await Assert.ThrowsAsync<RefusalException>(() =>
                    svc.StartAsync(new GuidingTuneStartRequestDto(MoveConfirmed: true), CancellationToken.None));

                Assert.That(refusal!.Cause, Is.EqualTo(RefusalCatalog.MountPositionUnverified));
                Assert.That((await svc.GetAsync(CancellationToken.None)).State, Is.Not.EqualTo(GuidingTuneService.Moving));
                Assert.That(rig.Calls, Is.Empty, "nothing moves");
            }
        }

        [Test]
        public async Task One_start_moves_to_the_spot_calibrates_then_runs_the_assistant_and_is_done() {
            var (svc, rig, store) = Make();
            using (svc) {
                var dto = await RunAsync(svc).ConfigureAwait(false);

                Assert.That(rig.Calls, Is.EqualTo(AllThreeParts));
                Assert.That(dto.State, Is.EqualTo(GuidingTuneService.Done), "no Apply press: the step ends done");
                Assert.That(store.GetCalibrationState().GuidingAssistant?.RigKey, Is.EqualTo("rig-A"));
                Assert.That(dto.ReadyTonight, Is.True);
            }
        }

        [Test]
        public async Task The_assistant_is_skipped_when_it_already_ran_on_this_guide_rig() {
            var (svc, rig, store) = Make();
            using (svc) {
                store.PutCalibrationState(store.GetCalibrationState() with { GuidingAssistant = new GuidingTuneRecordDto(Now.AddDays(-6), "rig-A") });
                svc.Start(new GuidingTuneStartRequestDto(MoveConfirmed: true));
                await svc.RunTask.WaitAsync(TimeSpan.FromSeconds(10)).ConfigureAwait(false);

                Assert.That(rig.Calls, Is.EqualTo(MoveAndCalibrate));
                var dto = await svc.GetAsync(CancellationToken.None).ConfigureAwait(false);
                Assert.That(dto.State, Is.EqualTo(GuidingTuneService.Done));
                Assert.That(dto.AssistantNeeded, Is.False);
            }
        }

        [Test]
        public async Task A_new_guide_rig_runs_the_assistant_again() {
            var (svc, rig, store) = Make();
            using (svc) {
                store.PutCalibrationState(store.GetCalibrationState() with { GuidingAssistant = new GuidingTuneRecordDto(Now.AddDays(-6), "old-rig") });
                Assert.That((await svc.GetAsync(CancellationToken.None).ConfigureAwait(false)).AssistantNeeded, Is.True);

                svc.Start(new GuidingTuneStartRequestDto(MoveConfirmed: true));
                await svc.RunTask.WaitAsync(TimeSpan.FromSeconds(10)).ConfigureAwait(false);

                Assert.That(rig.Calls, Does.Contain("assistant"));
            }
        }

        [Test]
        public async Task Calibrate_again_skips_the_assistant_and_Run_assistant_runs_it_on_a_known_rig() {
            var (svc, rig, store) = Make();
            using (svc) {
                svc.Start(new GuidingTuneStartRequestDto(MoveConfirmed: true, Assistant: "skip"));
                await svc.RunTask.WaitAsync(TimeSpan.FromSeconds(10)).ConfigureAwait(false);
                Assert.That(rig.Calls, Does.Not.Contain("assistant"));

                store.PutCalibrationState(store.GetCalibrationState() with { GuidingAssistant = new GuidingTuneRecordDto(Now.AddDays(-6), "rig-A") });
                svc.Start(new GuidingTuneStartRequestDto(MoveConfirmed: true, Assistant: "always"));
                await svc.RunTask.WaitAsync(TimeSpan.FromSeconds(10)).ConfigureAwait(false);
                Assert.That(rig.Calls, Does.Contain("assistant"));
            }
        }

        [Test]
        public async Task A_failed_calibration_fails_the_step_with_the_guiders_reason_and_no_assistant() {
            var (svc, rig, _) = Make();
            using (svc) {
                rig.CalibrateOk = false;
                rig.CalibrateError = "calibration failed: star did not move enough";
                svc.Start(new GuidingTuneStartRequestDto(MoveConfirmed: true));
                await svc.RunTask.WaitAsync(TimeSpan.FromSeconds(10)).ConfigureAwait(false);

                var dto = await svc.GetAsync(CancellationToken.None).ConfigureAwait(false);
                Assert.That(dto.State, Is.EqualTo(GuidingTuneService.Failed));
                Assert.That(dto.Error, Does.Contain("star did not move enough"));
                Assert.That(rig.Calls, Does.Not.Contain("assistant"));
            }
        }

        [Test]
        public async Task A_step_that_ended_with_the_guide_camera_says_so_in_plain_words() {
            // #1871 — the guider names the calibration it lost, the step names the camera.
            var (svc, rig, _) = Make();
            using (svc) {
                rig.CalibrateOk = false;
                rig.CalibrateError = "Stopped capturing";
                rig.GuideCameraLost = "not_connected";
                svc.Start(new GuidingTuneStartRequestDto(MoveConfirmed: true));
                await svc.RunTask.WaitAsync(TimeSpan.FromSeconds(10)).ConfigureAwait(false);

                var dto = await svc.GetAsync(CancellationToken.None).ConfigureAwait(false);
                Assert.That(dto.State, Is.EqualTo(GuidingTuneService.Failed));
                Assert.That(dto.Error, Is.EqualTo("The guide camera is disconnected. Check its USB cable and its power. Run the step again once it is back."));
            }
        }

        [Test]
        public async Task Ready_tonight_needs_tonights_calibration_and_the_assistant_on_this_rig() {
            var (svc, rig, store) = Make();
            using (svc) {
                Assert.That(svc.ReadyTonight(), Is.False, "nothing yet");
                store.PutCalibrationState(store.GetCalibrationState() with { GuidingAssistant = new GuidingTuneRecordDto(Now.AddDays(-6), "rig-A") });
                Assert.That(svc.ReadyTonight(), Is.False, "the assistant ran on this rig, but no calibration tonight");
                rig.Tonight = new GuidingTuneRecordDto(Now, "rig-A");
                Assert.That(svc.ReadyTonight(), Is.True);
                store.PutCalibrationState(store.GetCalibrationState() with { GuidingAssistant = null });
                Assert.That(svc.ReadyTonight(), Is.False, "calibrated, but the assistant never ran on this rig");
                store.PutCalibrationState(store.GetCalibrationState() with { GuidingAssistant = new GuidingTuneRecordDto(Now.AddDays(-6), "rig-A") });
                rig.Key = "rig-B";
                Assert.That(svc.ReadyTonight(), Is.False, "a new guide rig");
                Assert.That((await svc.GetAsync(CancellationToken.None).ConfigureAwait(false)).ReadyTonight, Is.False);
            }
        }

        private static readonly string[] EveryResult =
            ["exposure", "min_move_ra", "min_move_dec", "dec_backlash", "dec_guide_mode", "dec_algorithm", "dither_ra_only"];
        private static readonly string[] EveryResultButDither =
            ["exposure", "min_move_ra", "min_move_dec", "dec_backlash", "dec_guide_mode", "dec_algorithm"];

        [Test]
        public async Task The_assistants_results_are_applied_without_a_press_and_summed_up() {
            var (svc, rig, store) = Make();
            using (svc) {
                store.PutPhd2Settings(store.GetPhd2Settings() with { GuideExposureMs = 2000, DecGuideMode = "auto" });
                var dto = await RunAsync(svc).ConfigureAwait(false);

                Assert.That(rig.AppliedWhich, Is.EqualTo(EveryResult), "every value, and RA-only dither for one-way Dec");
                Assert.That(store.GetPhd2Settings().GuideExposureMs, Is.EqualTo(1000));
                var a = dto.Applied!;
                Assert.That(a.ExposureMs, Is.EqualTo(1000), "the exposure is always in the summary");
                Assert.That(a.DecGuideMode, Is.EqualTo("north"));
                Assert.That(a.BacklashEnabled, Is.True);
                Assert.That(a.BacklashPulseMs, Is.EqualTo(420));
                Assert.That(a.DecAlgorithm, Is.EqualTo("Lowpass2"));
                Assert.That(a.MinMoveRaPx, Is.EqualTo(0.2));
                Assert.That(a.DitherRaOnly, Is.True);
                Assert.That(a.CanUndo, Is.True);
            }
        }

        [Test]
        public async Task The_guided_check_after_the_assistant_sets_settle_aggressiveness_and_dither_itself_and_Undo_puts_them_back() {
            var (svc, rig, store) = Make();
            using (svc) {
                store.PutPhd2Settings(store.GetPhd2Settings() with {
                    SettleArcsec = 1.5, RaAggressiveness = 0.7, DecAggressiveness = 0.7, DitherMainPx = 5, DitherEveryNFrames = 1,
                });
                store.PutImagingDefaults(store.GetImagingDefaults() with { ExposureSeconds = 120 });
                // ±1.2″ each step, flipping side after every pulse: over-correcting on both axes, RMS 1.7″.
                var flip = Enumerable.Range(0, 60).Select(i => i % 2 == 0 ? 1.2 : -1.2).ToList();
                var pulses = Enumerable.Repeat(100.0, 60).ToList();
                rig.Check = new GuidedCheckSample(flip, flip, pulses, pulses, MainScaleArcsecPerPx: 0.5);

                var dto = await RunAsync(svc).ConfigureAwait(false);

                var phd2 = store.GetPhd2Settings();
                Assert.That(dto.State, Is.EqualTo(GuidingTuneService.Done));
                Assert.That(phd2.SettleArcsec, Is.EqualTo(4.0), "2.5 × 1.7″, capped at 4″");
                Assert.That(phd2.RaAggressiveness, Is.EqualTo(0.6));
                Assert.That(phd2.DecAggressiveness, Is.EqualTo(0.6));
                Assert.That(phd2.DitherMainPx, Is.EqualTo(11), "3 × 1.7″ at 0.5″/px");
                Assert.That(phd2.DitherEveryNFrames, Is.EqualTo(2), "120 s lights dither every 2nd frame");
                Assert.That(dto.Applied!.GuidedRmsArcsec, Is.EqualTo(1.7));
                Assert.That(dto.Applied.SettleArcsec, Is.EqualTo(4.0));
                Assert.That(dto.Applied.DitherEveryNFrames, Is.EqualTo(2));
                Assert.That(rig.Calls[^1], Is.EqualTo("push"), "the guider gets them at once");

                await svc.UndoAsync(CancellationToken.None).ConfigureAwait(false);
                phd2 = store.GetPhd2Settings();
                Assert.That((phd2.SettleArcsec, phd2.RaAggressiveness, phd2.DecAggressiveness, phd2.DitherMainPx, phd2.DitherEveryNFrames),
                    Is.EqualTo((1.5, 0.7, 0.7, 5.0, 1)));
            }
        }

        [Test]
        public async Task A_guided_check_with_too_few_guide_steps_changes_nothing() {
            var (svc, rig, store) = Make();
            using (svc) {
                var before = store.GetPhd2Settings();
                rig.Check = new GuidedCheckSample([1, -1], [1, -1], [100, 100], [100, 100], 0.5);

                var dto = await RunAsync(svc).ConfigureAwait(false);

                Assert.That(dto.State, Is.EqualTo(GuidingTuneService.Done));
                Assert.That(store.GetPhd2Settings().SettleArcsec, Is.EqualTo(before.SettleArcsec));
                Assert.That(dto.Applied?.GuidedRmsArcsec, Is.Null);
            }
        }

        [Test]
        public void Settle_is_two_and_a_half_times_the_guided_rms_between_one_and_a_half_and_four_arcseconds() {
            static GuidedCheckSample Steady(double amp) {
                var x = Enumerable.Range(0, 40).Select(i => i % 2 == 0 ? amp : -amp).ToList();
                return new GuidedCheckSample(x, new double[40], new double[40], new double[40], null);
            }
            Assert.That(GuidedCheckRule.Work(Steady(0.2), 0.7, 0.7, 0)!.SettleArcsec, Is.EqualTo(1.5));
            Assert.That(GuidedCheckRule.Work(Steady(0.8), 0.7, 0.7, 0)!.SettleArcsec, Is.EqualTo(2.0));
            Assert.That(GuidedCheckRule.Work(Steady(3.0), 0.7, 0.7, 0)!.SettleArcsec, Is.EqualTo(4.0));
        }

        [Test]
        public void Lingering_one_sided_error_raises_aggressiveness_by_a_tenth() {
            // A slow wave that stays above the lock point: each pulse leaves error behind.
            var lag = Enumerable.Range(0, 60).Select(i => 1.0 + 0.5 * Math.Sin(i / 6.0)).ToList();
            var r = GuidedCheckRule.Work(new GuidedCheckSample(lag, lag, new double[60], new double[60], null), 0.7, 1.0, 0)!;
            Assert.That(r.RaAggressiveness, Is.EqualTo(0.8));
            Assert.That(r.DecAggressiveness, Is.EqualTo(1.0), "never above 1.0");
        }

        [Test]
        public void Dither_amount_is_three_times_the_guided_rms_in_main_pixels_between_five_and_twenty() {
            var x = Enumerable.Range(0, 40).Select(i => i % 2 == 0 ? 1.0 : -1.0).ToList();
            var zero = new double[40];
            Assert.That(GuidedCheckRule.Work(new GuidedCheckSample(x, zero, zero, zero, 0.5), 0.7, 0.7, 0)!.DitherMainPx, Is.EqualTo(6));
            Assert.That(GuidedCheckRule.Work(new GuidedCheckSample(x, zero, zero, zero, 2.0), 0.7, 0.7, 0)!.DitherMainPx, Is.EqualTo(5));
            Assert.That(GuidedCheckRule.Work(new GuidedCheckSample(x, zero, zero, zero, 0.1), 0.7, 0.7, 0)!.DitherMainPx, Is.EqualTo(20));
            Assert.That(GuidedCheckRule.Work(new GuidedCheckSample(x, zero, zero, zero, null), 0.7, 0.7, 0)!.DitherMainPx, Is.Null,
                "no main image scale: the amount stays");
        }

        [Test]
        public void New_plans_dither_every_frame_from_three_minutes_every_second_from_one_and_every_third_below() {
            Assert.That(GuidedCheckRule.DitherEvery(300), Is.EqualTo(1));
            Assert.That(GuidedCheckRule.DitherEvery(180), Is.EqualTo(1));
            Assert.That(GuidedCheckRule.DitherEvery(120), Is.EqualTo(2));
            Assert.That(GuidedCheckRule.DitherEvery(60), Is.EqualTo(2));
            Assert.That(GuidedCheckRule.DitherEvery(30), Is.EqualTo(3));
            Assert.That(GuidedCheckRule.DitherEvery(0), Is.Null);
        }

        [Test]
        public async Task Undo_puts_back_the_earlier_values_and_sends_them_to_the_guider() {
            var (svc, rig, store) = Make();
            using (svc) {
                store.PutPhd2Settings(store.GetPhd2Settings() with { GuideExposureMs = 2000, MinimumMove = 0.15, DecGuideMode = "auto" });
                store.PutGuiderAdvancedSettings(store.GetGuiderAdvancedSettings() with { DecAlgorithm = "ResistSwitch", MultiStarEnabled = false });
                rig.GuiderAdvanced = new GuiderAdvancedSettingsDto(BacklashEnabled: false, BacklashPulseMs: 100);
                await RunAsync(svc).ConfigureAwait(false);

                var dto = await svc.UndoAsync(CancellationToken.None).ConfigureAwait(false);

                var phd2 = store.GetPhd2Settings();
                var advanced = store.GetGuiderAdvancedSettings();
                Assert.That(phd2.GuideExposureMs, Is.EqualTo(2000));
                Assert.That(phd2.MinimumMove, Is.EqualTo(0.15));
                Assert.That(phd2.DecGuideMode, Is.EqualTo("auto"));
                Assert.That(advanced.DecAlgorithm, Is.EqualTo("ResistSwitch"));
                Assert.That(advanced.BacklashEnabled, Is.False, "the guider's own backlash setting, as it was");
                Assert.That(advanced.BacklashPulseMs, Is.EqualTo(100));
                Assert.That(advanced.DitherRaOnly, Is.False, "RA-only dither goes back off, so the push turns it off");
                Assert.That(advanced.MultiStarEnabled, Is.False, "what the step did not touch stays");
                Assert.That(rig.Calls[^1], Is.EqualTo("push"));
                Assert.That(dto.Applied!.Undone, Is.True);
                Assert.That(dto.Applied.CanUndo, Is.False);
                Assert.That(() => svc.UndoAsync(CancellationToken.None), Throws.InvalidOperationException, "once only");
            }
        }

        private static GuidingAssistantRecommendationsDto Advice(double? backlashMs, string? decMode) => new(
            MinMoveRaPx: null, MinMoveDecPx: null, MinMoveSeeingBased: null, ExposureSec: null, ExposureMaxSec: null,
            DriftLimitingExposureSec: null, DecBacklashMs: backlashMs, DecGuideMode: decMode, DecAlgorithm: null, Messages: []);

        private static void Guide(InMemoryProfileStore store, string mode, string? modeSetBy, bool? raOnly, string? raOnlySetBy) {
            store.PutPhd2Settings(store.GetPhd2Settings() with { DecGuideMode = mode, DecGuideModeSetBy = modeSetBy });
            store.PutGuiderAdvancedSettings(store.GetGuiderAdvancedSettings() with { DitherRaOnly = raOnly, DitherRaOnlySetBy = raOnlySetBy });
        }

        private static (string, string?, bool?, string?) Guided(InMemoryProfileStore store) =>
            (store.GetPhd2Settings().DecGuideMode, store.GetPhd2Settings().DecGuideModeSetBy,
                store.GetGuiderAdvancedSettings().DitherRaOnly, store.GetGuiderAdvancedSettings().DitherRaOnlySetBy);

        // 870 ms: the rig night of 2026-12-31. Null: backlash too small to compensate.
        [TestCase(870.0)]
        [TestCase(null)]
        public async Task A_good_backlash_result_takes_back_the_one_way_Dec_mode_and_dither_that_Ara_set_and_Undo_covers_both(double? backlashMs) {
            var (svc, rig, store) = Make();
            using (svc) {
                rig.Recommendations = Advice(null, "North");
                await RunAsync(svc, "always").ConfigureAwait(false);
                Assert.That(Guided(store), Is.EqualTo(("north", "ara", (bool?)true, "ara")), "precondition: Ara chose them");
                rig.Recommendations = Advice(backlashMs, null);

                var dto = await RunAsync(svc, "always").ConfigureAwait(false);

                Assert.That(Guided(store), Is.EqualTo(("auto", "ara", (bool?)false, "ara")));
                Assert.That(rig.Calls, Does.Contain("push"), "the guider gets them");
                Assert.That((dto.State, dto.Applied!.DecGuideMode, dto.Applied.DitherRaOnly, dto.Applied.CanUndo), Is.EqualTo((GuidingTuneService.Done, "auto", false, true)));

                await svc.UndoAsync(CancellationToken.None).ConfigureAwait(false);

                Assert.That(Guided(store), Is.EqualTo(("north", "ara", (bool?)true, "ara")), "with who set them");
            }
        }

        [TestCase(SettingSetBy.Person, "valid")]
        [TestCase(null, "valid")] // a profile from before Ara kept it
        [TestCase(SettingSetBy.Ara, "impaired")] // only a lower limit
        [TestCase(SettingSetBy.Ara, "aborted")]
        public async Task A_one_way_Dec_mode_stays_when_Ara_did_not_set_it_or_the_backlash_test_did_not_work(string? setBy, string backlashResult) {
            var (svc, rig, store) = Make();
            using (svc) {
                Guide(store, "south", setBy, true, setBy);
                rig.Recommendations = Advice(backlashResult == "aborted" ? null : 870, null);
                rig.BacklashResult = backlashResult;

                await RunAsync(svc).ConfigureAwait(false);

                Assert.That(Guided(store), Is.EqualTo(("south", setBy, (bool?)true, setBy)));
            }
        }

        // A person picked North and the assistant only added the dither, or a person changed Ara's North to South.
        [TestCase("north")]
        [TestCase("south")]
        public async Task Aras_RA_only_dither_stays_while_a_persons_one_way_Dec_mode_stays(string mode) {
            var (svc, rig, store) = Make();
            using (svc) {
                Guide(store, mode, SettingSetBy.Person, true, SettingSetBy.Ara);
                rig.Recommendations = Advice(870, null);

                await RunAsync(svc).ConfigureAwait(false);

                Assert.That(Guided(store), Is.EqualTo((mode, "person", (bool?)true, "ara")));
            }
        }

        [Test]
        public async Task A_dither_that_alone_goes_back_to_both_axes_is_in_the_summary() {
            var (svc, rig, store) = Make();
            using (svc) {
                Guide(store, "auto", SettingSetBy.Ara, true, SettingSetBy.Ara); // after a flip
                rig.Recommendations = Advice(null, null);

                var applied = (await RunAsync(svc).ConfigureAwait(false)).Applied!;

                Assert.That(Guided(store), Is.EqualTo(("auto", "ara", (bool?)false, "ara")));
                Assert.That((applied.DitherBothAxes, applied.DitherRaOnly, applied.CanUndo), Is.EqualTo((true, false, true)));
            }
        }

        /// <summary>The step took Ara's North back, then the mount flipped: North is for the side it left.</summary>
        [TestCase(null, false)]
        [TestCase(870.0, true)] // the backlash values can still go back
        public async Task Undo_after_a_flip_leaves_the_Dec_mode_and_the_dither_that_went_with_it(double? backlashMs, bool canUndo) {
            var (_, rig, store) = Make();
            var flips = 0;
            using var svc = new GuidingTuneService(rig, store, () => Now, flipsStarted: () => flips) { PollInterval = TimeSpan.FromMilliseconds(1) };
            Guide(store, "north", SettingSetBy.Ara, true, SettingSetBy.Ara);
            rig.Recommendations = Advice(backlashMs, null);
            Assert.That((await RunAsync(svc).ConfigureAwait(false)).Applied!.CanUndo, Is.True, "precondition");

            flips++;

            Assert.That((await svc.GetAsync(CancellationToken.None).ConfigureAwait(false)).Applied!.CanUndo, Is.EqualTo(canUndo));
            if (canUndo) {
                await svc.UndoAsync(CancellationToken.None).ConfigureAwait(false);
                Assert.That(store.GetGuiderAdvancedSettings().BacklashEnabled, Is.False, "the rest is put back");
            } else {
                Assert.That(() => svc.UndoAsync(CancellationToken.None), Throws.InvalidOperationException);
            }
            Assert.That(Guided(store), Is.EqualTo(("auto", "ara", (bool?)false, "ara")));
        }

        /// <summary>The step set North and RA-only dither, and the mode is another one by the time of the Undo.</summary>
        [TestCase("auto", SettingSetBy.Ara, false, null)] // a flip: both axes suit Auto
        [TestCase("south", SettingSetBy.Person, true, SettingSetBy.Ara)] // RA only stays with a one-way mode
        public async Task Undo_puts_the_dither_back_only_when_it_suits_the_Dec_mode_that_stays(string mode, string setBy, bool raOnly, string? raOnlySetBy) {
            var (svc, rig, store) = Make();
            using (svc) {
                Guide(store, "auto", SettingSetBy.Person, null, null);
                rig.Recommendations = Advice(null, "North");
                await RunAsync(svc).ConfigureAwait(false);
                store.PutPhd2Settings(store.GetPhd2Settings() with { DecGuideMode = mode, DecGuideModeSetBy = setBy });

                await svc.UndoAsync(CancellationToken.None).ConfigureAwait(false);

                Assert.That(Guided(store), Is.EqualTo((mode, setBy, (bool?)raOnly, raOnlySetBy)));
            }
        }

        [Test]
        public async Task A_guider_that_disconnects_before_the_push_does_not_fail_the_step() {
            var (svc, rig, store) = Make();
            using (svc) {
                Guide(store, "north", SettingSetBy.Ara, null, null);
                rig.Recommendations = Advice(null, null);
                rig.GuiderTakesPush = Task.FromException(new InvalidOperationException("The guider is not connected."));

                var dto = await RunAsync(svc).ConfigureAwait(false);

                Assert.That((dto.State, dto.Error, store.GetPhd2Settings().DecGuideMode), Is.EqualTo((GuidingTuneService.Done, (string?)null, "auto")));
            }
        }

        [Test]
        public async Task A_push_that_fails_after_the_step_went_on_is_logged() {
            var (_, rig, store) = Make();
            var log = new Mock<ILogger<GuidingTuneService>>();
            log.Setup(l => l.IsEnabled(It.IsAny<LogLevel>())).Returns(true);
            using var svc = new GuidingTuneService(rig, store, () => Now, log.Object) { PollInterval = TimeSpan.FromMilliseconds(1), PushWait = TimeSpan.FromMilliseconds(20) };
            Guide(store, "north", SettingSetBy.Ara, null, null);
            rig.Recommendations = Advice(null, null);
            var push = new TaskCompletionSource();
            rig.GuiderTakesPush = push.Task;
            await RunAsync(svc).ConfigureAwait(false);

            push.SetException(new InvalidOperationException("gone later"));

            Assert.That(() => log.Invocations.Any(i => i.Arguments.OfType<AggregateException>().Any(e => e.InnerException!.Message == "gone later")),
                Is.True.After(5000, 10));
        }

        /// <summary>An older Ara set them and kept no record: the next measurement that says the same makes them Ara's, so a flip
        /// takes the mode back. A person's stay the person's.</summary>
        [TestCase(null, SettingSetBy.Ara)]
        [TestCase(SettingSetBy.Person, SettingSetBy.Person)]
        public async Task A_one_way_mode_and_dither_without_a_record_become_Aras_when_they_are_measured_again(string? setBy, string expected) {
            var (svc, rig, store) = Make();
            using (svc) {
                Guide(store, "north", setBy, true, setBy);
                rig.Recommendations = Advice(null, "North");

                await RunAsync(svc).ConfigureAwait(false);

                Assert.That(Guided(store), Is.EqualTo(("north", expected, (bool?)true, expected)));
            }
        }

        [Test]
        public async Task A_guider_that_goes_silent_during_the_push_does_not_hold_a_Stop() {
            var (svc, rig, store) = Make();
            using (svc) {
                Guide(store, "north", SettingSetBy.Ara, null, null);
                rig.Recommendations = Advice(870, null);
                rig.GuiderTakesPush = new TaskCompletionSource().Task;
                rig.OnApply = () => _ = svc.StopAsync();
                svc.PushWait = TimeSpan.FromMilliseconds(50);

                Assert.That((await RunAsync(svc).ConfigureAwait(false)).State, Is.EqualTo(GuidingTuneService.Stopped));
            }
        }

        [Test]
        public async Task A_Dec_mode_picked_by_hand_that_the_assistant_agrees_with_stays_the_persons() {
            var (svc, rig, store) = Make();
            using (svc) {
                Guide(store, "north", SettingSetBy.Person, null, null);
                rig.Recommendations = Advice(null, "North");

                await RunAsync(svc).ConfigureAwait(false);

                Assert.That(Guided(store), Is.EqualTo(("north", "person", (bool?)true, "ara")));
            }
        }

        [Test]
        public async Task A_Stop_while_the_results_are_saved_does_not_leave_the_guider_on_the_one_way_mode_that_went() {
            var (svc, rig, store) = Make();
            using (svc) {
                Guide(store, "north", SettingSetBy.Ara, true, SettingSetBy.Ara);
                rig.Recommendations = Advice(870, null);
                rig.OnApply = () => _ = svc.StopAsync();

                var dto = await RunAsync(svc).ConfigureAwait(false);

                Assert.That((dto.State, store.GetPhd2Settings().DecGuideMode), Is.EqualTo((GuidingTuneService.Stopped, "auto")));
                Assert.That(rig.Calls, Does.Contain("push"), "the guider gets what the profile says");
            }
        }

        [TestCase(true, "auto")] // no answer: the guider may have taken it
        [TestCase(false, "auto")] // taken, and then the guider did not say which mode it holds
        [TestCase(false, "south")]
        public async Task The_guider_gets_the_profiles_Dec_mode_back_when_the_profile_did_not_learn_the_one_that_was_applied(bool noAnswer, string mode) {
            var (svc, rig, store) = Make();
            using (svc) {
                Guide(store, mode, SettingSetBy.Person, null, null);
                rig.Recommendations = Advice(null, "North");
                rig.Store = null; // nothing is written back
                rig.OnApply = () => {
                    if (noAnswer) {
                        throw new TimeoutException("no answer");
                    }
                };

                var dto = await RunAsync(svc).ConfigureAwait(false);

                Assert.That((dto.State, store.GetPhd2Settings().DecGuideMode), Is.EqualTo((noAnswer ? GuidingTuneService.Failed : GuidingTuneService.Done, mode)));
                // Only the mode when the guider is silent: a whole push to it held a Stop for more than a minute.
                Assert.That(rig.Calls, noAnswer ? Does.Contain("dec mode").And.Not.Contain("push") : Does.Contain("push"));
            }
        }

        private static void SetMount(InMemoryProfileStore store, string id, string? name = null) =>
            store.PutEquipmentIdentity(new EquipmentIdentityDto(new Dictionary<string, DeviceIdentityDto> { ["telescope"] = new(id, name ?? id, Now) }));

        // A bridge numbers its devices by slot, so the next mount can answer with the same id.
        [TestCase("CGX", "AM5", false)]
        [TestCase("iOptron Telescope", "iOptron HAE29C EQ", true)] // the same mount, once the bridge has read its model
        public async Task Undo_goes_with_another_mount_under_the_same_id_and_stays_for_the_same_mount(string then, string now, bool canUndo) {
            var (svc, _, store) = Make();
            using (svc) {
                SetMount(store, "bridge-telescope-0", then);
                await RunAsync(svc).ConfigureAwait(false);
                SetMount(store, "bridge-telescope-0", now);

                Assert.That((await svc.GetAsync(CancellationToken.None).ConfigureAwait(false)).Applied!.CanUndo, Is.EqualTo(canUndo));
            }
        }

        // The CGX's North, dither and backlash must not come back on the AM5, nor in another profile.
        [TestCase(true)]
        [TestCase(false)]
        public async Task Undo_is_gone_once_the_mount_or_the_active_profile_is_another_one(bool otherMount) {
            var (_, rig, store) = Make();
            var profile = Guid.NewGuid();
            using var svc = new GuidingTuneService(rig, store, () => Now, activeProfileId: () => profile) { PollInterval = TimeSpan.FromMilliseconds(1) };
            SetMount(store, "CGX_1");
            Guide(store, "south", null, null, null);
            Assert.That((await RunAsync(svc).ConfigureAwait(false)).Applied!.CanUndo, Is.True, "precondition");
            if (otherMount) {
                SetMount(store, "AM5_1");
            } else {
                profile = Guid.NewGuid();
            }
            var phd2 = store.GetPhd2Settings();
            var advanced = store.GetGuiderAdvancedSettings();

            Assert.That((await svc.GetAsync(CancellationToken.None).ConfigureAwait(false)).Applied!.CanUndo, Is.False, "not offered");
            Assert.That(() => svc.UndoAsync(CancellationToken.None), Throws.InvalidOperationException);
            Assert.That((store.GetPhd2Settings(), store.GetGuiderAdvancedSettings()), Is.EqualTo((phd2, advanced)));
        }

        [Test]
        public async Task Undo_leaves_a_Dec_mode_and_dither_that_changed_since_the_step_applied_them() {
            var (svc, _, store) = Make();
            using (svc) {
                Guide(store, "south", SettingSetBy.Ara, null, null);
                var exposure = store.GetPhd2Settings().GuideExposureMs;
                await RunAsync(svc).ConfigureAwait(false);
                Guide(store, "auto", SettingSetBy.Ara, false, SettingSetBy.Person); // a flip, and the person

                await svc.UndoAsync(CancellationToken.None).ConfigureAwait(false);

                Assert.That(Guided(store), Is.EqualTo(("auto", "ara", (bool?)false, "person")));
                Assert.That(store.GetPhd2Settings().GuideExposureMs, Is.EqualTo(exposure), "the rest is put back");
            }
        }

        [Test]
        public async Task Ra_only_dither_is_left_out_when_the_guide_camera_has_fixed_pattern_noise() {
            var (svc, rig, store) = Make();
            using (svc) {
                store.PutGuiderAdvancedSettings(store.GetGuiderAdvancedSettings() with { GuideCameraFixedPatternNoise = true });
                var dto = await RunAsync(svc).ConfigureAwait(false);

                Assert.That(rig.AppliedWhich, Is.EqualTo(EveryResultButDither));
                Assert.That(dto.Applied!.DitherRaOnly, Is.False);
                Assert.That(store.GetGuiderAdvancedSettings().DitherRaOnly, Is.Null);
            }
        }

        [Test]
        public void The_guide_camera_bins_2x2_below_half_an_arcsecond_a_pixel() {
            // 206.265 × 2.9 µm / 1500 mm = 0.40″/px; 3.75 µm at 400 mm = 1.93″/px.
            Assert.That(GuidingTuneService.ImageScale(2.9, 1, 1500), Is.EqualTo(0.399).Within(0.001));
            Assert.That(GuidingTuneService.WantedBinning(new GuideOptics(2.9, 1500, 1)), Is.EqualTo(2));
            Assert.That(GuidingTuneService.WantedBinning(new GuideOptics(3.75, 400, 1)), Is.Null);
            Assert.That(GuidingTuneService.WantedBinning(new GuideOptics(2.9, 1500, 2)), Is.Null, "already binned");
        }

        [Test]
        public async Task The_step_bins_the_guide_camera_before_calibrating_only_with_darks_for_it() {
            var (svc, rig, _) = Make();
            using (svc) {
                rig.Optics = new GuideOptics(2.9, 1500, 1);
                var dto = await RunAsync(svc, "skip").ConfigureAwait(false);
                Assert.That(rig.Calls, Is.EqualTo(BinThenCalibrate));
                Assert.That(dto.Checks, Has.Some.Matches<GuidingTuneCheckDto>(c => c != null && c.Id == "binning_set" && c.Value == 2));

                rig.Calls.Clear();
                rig.Darks = false;
                dto = await RunAsync(svc, "skip").ConfigureAwait(false);
                Assert.That(rig.Calls, Is.EqualTo(MoveAndCalibrate), "no darks at 2×2: no switch");
                Assert.That(dto.Checks, Has.Some.Matches<GuidingTuneCheckDto>(c => c != null && c.Id == "binning_no_darks"));
            }
        }

        [Test]
        public void The_planned_calibration_step_gives_about_12_steps_each_way() {
            // The stellavita rig (2026-12-18): ASI120 on a 107 mm guide scope, 7.2″/px, 0.5× sidereal, 25 px —
            // PHD2's 750 ms default took 32 steps each way.
            var rig = new GuideOptics(3.75, 107.4, 1);
            Assert.That(GuidingTuneService.PlannedCalibrationStepMs(rig, 0.5, 25), Is.EqualTo(2000));
            Assert.That(GuidingTuneService.PlannedCalibrationStepMs(rig with { Binning = 2 }, 0.5, 25), Is.EqualTo(4000), "twice the scale");
            Assert.That(GuidingTuneService.PlannedCalibrationStepMs(rig, 1.0, 25), Is.EqualTo(1000), "twice the speed");
            Assert.That(GuidingTuneService.PlannedCalibrationStepMs(new GuideOptics(2.9, 1500, 1), 0.5, 25), Is.EqualTo(100), "clamped low");
            Assert.That(GuidingTuneService.PlannedCalibrationStepMs(rig, 0, 25), Is.Null, "no guide rate");
            Assert.That(GuidingTuneService.PlannedCalibrationStepMs(rig with { FocalMm = 0 }, 0.5, 25), Is.Null, "no optics");
        }

        [Test]
        public async Task The_step_sets_the_calibration_step_itself_before_calibrating() {
            var (svc, rig, _) = Make();
            using (svc) {
                rig.Optics = new GuideOptics(3.75, 107.4, 1);
                rig.Rates = new GuideRateReading(0.5, 0.5, CanSet: true);
                rig.CalSetup = (750, 25);
                var dto = await RunAsync(svc, "skip").ConfigureAwait(false);
                Assert.That(rig.Calls, Is.EqualTo(StepThenCalibrate));
                Assert.That(dto.Checks, Has.Some.Matches<GuidingTuneCheckDto>(c => c != null && c.Id == "calibration_step_set" && c.Value == 2000 && c.Suggested == 750));

                rig.Calls.Clear();
                rig.CalSetup = (1900, 25);
                dto = await RunAsync(svc, "skip").ConfigureAwait(false);
                Assert.That(rig.Calls, Is.EqualTo(MoveAndCalibrate), "within 15%: left as it is");
                Assert.That(dto.Checks, Has.None.Matches<GuidingTuneCheckDto>(c => c != null && c.Id == "calibration_step_set"));
            }
        }

        [Test]
        public void The_learned_calibration_step_comes_from_the_last_calibration_s_measured_speed() {
            // The stellavita rig: 32 steps of 750 ms for 25 px at Dec 0 → 25 px / 24 s ≈ 1.04 px/s.
            Assert.That(GuidingTuneService.LearnedCalibrationStepMs(25.0 / 24.0, 0, 25), Is.EqualTo(2000));
            Assert.That(GuidingTuneService.LearnedCalibrationStepMs(25.0 / 24.0 * 0.5, 60, 25), Is.EqualTo(2000), "Dec 60°: half the speed, same mount");
            Assert.That(GuidingTuneService.LearnedCalibrationStepMs(1, 85, 25), Is.Null, "too near the pole to trust");
            Assert.That(GuidingTuneService.LearnedCalibrationStepMs(0, 0, 25), Is.Null);
        }

        [Test]
        public async Task The_step_learns_the_calibration_step_from_the_last_calibration_on_any_mount() {
            var (svc, rig, _) = Make();
            using (svc) {
                // A mount that does not report its guide rate: only the measurement can size the step.
                rig.LastRate = (25.0 / 24.0, 0);
                rig.CalSetup = (750, 25);
                var dto = await RunAsync(svc, "skip").ConfigureAwait(false);
                Assert.That(rig.Calls, Is.EqualTo(StepThenCalibrate));
                Assert.That(dto.Checks, Has.Some.Matches<GuidingTuneCheckDto>(c => c != null && c.Id == "calibration_step_set" && c.Value == 2000));

                // The measurement wins over a mount that reports a wrong rate.
                rig.Calls.Clear();
                rig.Optics = new GuideOptics(3.75, 107.4, 1);
                rig.Rates = new GuideRateReading(0.5, 0.5, CanSet: false);
                rig.LastRate = (25.0 / 12.0, 0);
                dto = await RunAsync(svc, "skip").ConfigureAwait(false);
                Assert.That(rig.Calls, Is.EqualTo(FasterStepThenCalibrate));
            }
        }

        private static readonly string[] FasterStepThenCalibrate = ["slew 5.5 3", "cal-step 1000", "calibrate"];
        private static readonly string[] StepThenCalibrate = ["slew 5.5 3", "cal-step 2000", "calibrate"];
        private static readonly string[] BinThenCalibrate = ["slew 5.5 3", "bin 2", "calibrate"];
        private static readonly string[] RateThenCalibrate = ["slew 5.5 3", "guide-rate 0.5", "calibrate"];

        [Test]
        public async Task A_guide_rate_outside_half_to_one_sidereal_is_set_to_half_or_reported() {
            var (svc, rig, _) = Make();
            using (svc) {
                rig.Rates = new GuideRateReading(0.25, 0.25, CanSet: true);
                var dto = await RunAsync(svc, "skip").ConfigureAwait(false);
                Assert.That(rig.Calls, Is.EqualTo(RateThenCalibrate), "set before the calibration");
                Assert.That(dto.Checks, Has.Some.Matches<GuidingTuneCheckDto>(c => c != null && c.Id == "guide_rate_set" && c.Value == 0.25));

                rig.Calls.Clear();
                rig.Rates = new GuideRateReading(0.9, 1.5, CanSet: false);
                dto = await RunAsync(svc, "skip").ConfigureAwait(false);
                Assert.That(rig.Calls, Is.EqualTo(MoveAndCalibrate));
                Assert.That(dto.Checks, Has.Some.Matches<GuidingTuneCheckDto>(c => c != null && c.Id == "guide_rate" && c.Value == 1.5));

                rig.Calls.Clear();
                rig.Rates = new GuideRateReading(0.5, 0.5, CanSet: true);
                dto = await RunAsync(svc, "skip").ConfigureAwait(false);
                Assert.That(rig.Calls, Is.EqualTo(MoveAndCalibrate), "inside the range: left alone");
                Assert.That(dto.Checks, Is.Empty);
            }
        }

        [Test]
        public async Task Too_few_or_too_many_calibration_steps_suggest_a_step_size() {
            var (svc, rig, _) = Make();
            using (svc) {
                rig.Steps = new CalibrationStepCount(5, 6, 1000);
                var dto = await RunAsync(svc, "skip").ConfigureAwait(false);
                Assert.That(dto.Checks, Has.Some.Matches<GuidingTuneCheckDto>(c => c != null && c.Id == "calibration_steps_few" && c.Value == 5 && c.Suggested == 400));

                rig.Steps = new CalibrationStepCount(12, 30, 600);
                dto = await RunAsync(svc, "skip").ConfigureAwait(false);
                Assert.That(dto.Checks, Has.Some.Matches<GuidingTuneCheckDto>(c => c != null && c.Id == "calibration_steps_many" && c.Value == 30 && c.Suggested == 1500));

                rig.Steps = new CalibrationStepCount(11, 12, 600);
                dto = await RunAsync(svc, "skip").ConfigureAwait(false);
                Assert.That(dto.Checks, Is.Empty);
            }
        }

        [Test]
        public async Task A_faint_guide_star_is_reported() {
            var (svc, rig, _) = Make();
            using (svc) {
                rig.AssistantSnr = 6.4;
                var dto = await RunAsync(svc).ConfigureAwait(false);
                Assert.That(dto.Checks, Has.Some.Matches<GuidingTuneCheckDto>(c => c != null && c.Id == "snr_low" && c.Value == 6.4));

                rig.LiveSnr = 25;
                dto = await RunAsync(svc, "skip").ConfigureAwait(false);
                Assert.That(dto.Checks, Has.None.Matches<GuidingTuneCheckDto>(c => c != null && c.Id == "snr_low"));
            }
        }
    }

    /// <summary>Where the Guiding step calibrates: near the meridian and the equator, above the horizon with margin.</summary>
    [TestFixture]
    public class GuidingTuneSpotTest {

        private static readonly DateTimeOffset Now = new(2026, 12, 18, 4, 0, 0, TimeSpan.Zero);

        private static SiteSettingsDto Site(double lat, double horizon = 0) =>
            ProfileSections.Site.Default! with { LatitudeDeg = lat, LongitudeDeg = -111, UseCustomHorizon = false, DefaultHorizonAltitudeDeg = horizon };

        private static InMemoryProfileStore StoreFor(SiteSettingsDto site) {
            var store = new InMemoryProfileStore();
            store.PutSiteSettings(site);
            return store;
        }

        private static (GuidingTuneSpotDto? Spot, string? Refusal) Pick(SiteSettingsDto site) {
            var store = StoreFor(site);
            return GuidingTuneSpot.Pick(site, Now, _ => true, c => HorizonGuard.TargetBelowHorizon(store, c, null, Now) is null);
        }

        [Test]
        public void The_spot_is_half_an_hour_east_of_the_meridian_at_Dec_0_when_it_clears() {
            var site = Site(35);
            var (spot, refusal) = Pick(site);

            Assert.That(refusal, Is.Null);
            Assert.That(spot!.DecDeg, Is.EqualTo(0));
            var lstHours = SiteAstrometry.LocalSiderealTimeDeg(Now, site.LongitudeDeg) / 15.0;
            var ha = (lstHours - spot.RaHours + 36) % 24 - 12;
            Assert.That(ha, Is.EqualTo(-0.5).Within(0.01), "east of the meridian: no flip comes while the step runs");
            Assert.That(spot.AltitudeDeg, Is.EqualTo(54.4).Within(0.5));
            Assert.That(spot.AzimuthDeg, Is.InRange(150, 180), "high in the south");
        }

        [Test]
        public void A_low_equator_moves_the_spot_north_to_the_first_Dec_with_margin() {
            var site = Site(35, horizon: 50);
            var store = StoreFor(site);
            var (spot, _) = Pick(site);

            Assert.That(spot!.DecDeg, Is.GreaterThan(0));
            Coordinates Lower(double dec) => new(spot.RaHours, dec - GuidingTuneSpot.MarginDeg, Epoch.J2000, Coordinates.RAType.Hours);
            Assert.That(HorizonGuard.TargetBelowHorizon(store, Lower(spot.DecDeg), null, Now), Is.Null, "the spot keeps its margin");
            Assert.That(HorizonGuard.TargetBelowHorizon(store, Lower(spot.DecDeg - 1), null, Now), Is.Not.Null, "and is the lowest Dec that does");
        }

        [Test]
        public void In_the_southern_hemisphere_the_spot_moves_south() {
            var (spot, _) = Pick(Site(-35, horizon: 50));
            Assert.That(spot!.DecDeg, Is.LessThan(0));
        }

        [Test]
        public void A_spot_that_move_admission_refuses_is_passed_over() {
            var site = Site(35);
            var (spot, _) = GuidingTuneSpot.Pick(site, Now, c => c.Dec >= 7, _ => true);
            Assert.That(spot!.DecDeg, Is.EqualTo(7));
        }

        // #2367 — its RA is made from the sidereal time, and the step's GoTo is sent as JNOW.
        [Test]
        public void The_spot_is_held_against_the_limits_as_a_place_of_date() {
            var epochs = new List<Epoch>();
            GuidingTuneSpot.Pick(Site(35), Now, c => { epochs.Add(c.Epoch); return true; }, c => { epochs.Add(c.Epoch); return true; });
            Assert.That(epochs, Is.EqualTo(new[] { Epoch.JNOW, Epoch.JNOW }));
        }

        [Test]
        public void The_spot_stays_within_20_degrees_of_the_equator() {
            // PHD2: calibrate within 20° of Dec 0. At latitude 35 with a 70° horizon only Dec 30 and up would clear.
            var (spot, refusal) = Pick(Site(35, horizon: 70));
            Assert.That(spot, Is.Null);
            Assert.That(refusal, Is.Not.Null);
        }

        [Test]
        public void No_spot_when_nothing_on_the_meridian_clears() {
            var (spot, refusal) = GuidingTuneSpot.Pick(Site(35), Now, _ => false, _ => true);
            Assert.That(spot, Is.Null);
            Assert.That(refusal, Does.Contain("horizon"));
        }
    }
}
