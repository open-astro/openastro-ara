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
using OpenAstroAra.Astrometry;
using OpenAstroAra.Server.Contracts;
using OpenAstroAra.Server.Services;
using System;
using System.Collections.Generic;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Test {

    /// <summary>The Checklist's Guiding step (2026-12-18): one Start moves to the tuning spot, calibrates, then runs
    /// the Guiding Assistant, in the daemon, with a fake rig. Nothing here talks to a real mount or guider.</summary>
    [TestFixture]
    public class GuidingTuneServiceTest {

        private static readonly DateTimeOffset Now = new(2026, 12, 18, 4, 0, 0, TimeSpan.Zero);
        private static readonly GuidingTuneSpotDto Spot = new(5.5, 3, 58, 170);
        private static readonly string[] AllThreeParts = ["slew 5.5 3", "calibrate", "prepare", "assistant"];
        private static readonly string[] MoveAndCalibrate = ["slew 5.5 3", "calibrate"];
        private static readonly string[] MoveThenAbort = ["slew 5.5 3", "abort"];

        private sealed class FakeRig : IGuidingTuneRig {
            public readonly List<string> Calls = new();
            public string Key = "rig-A";
            public GuidingTuneRecordDto? Tonight;
            public bool CalibrateOk = true;
            public string? CalibrateError;
            public TaskCompletionSource? SlewGate;
            public Queue<string> AssistantStates = new(["measuring", "measuring_backlash", "done"]);

            public (GuidingTuneSpotDto? Spot, string? Refusal) PickSpot(DateTimeOffset atUtc) => (Spot, null);
            public GuidingTuneRecordDto? CalibrationTonight() => Tonight;
            public string? CalibrationTonightStale() => Tonight is null ? "none" : Tonight.RigKey == Key ? null : "rig";
            public string RigKey() => Key;

            public async Task SlewAsync(double raHours, double decDeg, CancellationToken ct) {
                lock (Calls) { Calls.Add($"slew {raHours} {decDeg}"); }
                if (SlewGate is { } gate) {
                    await gate.Task.WaitAsync(ct).ConfigureAwait(false);
                }
            }

            public Task AbortSlewAsync() { lock (Calls) { Calls.Add("abort"); } return Task.CompletedTask; }

            public Task<(bool Ok, string? Error)> CalibrateAsync(CancellationToken ct) {
                lock (Calls) { Calls.Add("calibrate"); }
                if (CalibrateOk) {
                    Tonight = new GuidingTuneRecordDto(Now, Key, 3);
                }
                return Task.FromResult((CalibrateOk, CalibrateError));
            }

            public Task PrepareAssistantAsync(CancellationToken ct) { lock (Calls) { Calls.Add("prepare"); } return Task.CompletedTask; }

            public Task<GuidingAssistantStatusDto> StartAssistantAsync(CancellationToken ct) {
                lock (Calls) { Calls.Add("assistant"); }
                return Task.FromResult(Status("measuring"));
            }

            public Task<GuidingAssistantStatusDto> AssistantStatusAsync(CancellationToken ct) =>
                Task.FromResult(Status(AssistantStates.Count > 1 ? AssistantStates.Dequeue() : AssistantStates.Peek()));

            public Task StopAssistantAsync() { lock (Calls) { Calls.Add("stop-assistant"); } return Task.CompletedTask; }
            public Task StopGuidingAsync() { lock (Calls) { Calls.Add("stop-guiding"); } return Task.CompletedTask; }

            private static GuidingAssistantStatusDto Status(string state) => new(true, state, 120, true, null, null, null, null, null,
                null, null, null, null, null, null, null, null, null, null, null, null, null, null, null, null, null,
                state == "failed" ? "lost the star" : null);
        }

        private static (GuidingTuneService Svc, FakeRig Rig, InMemoryProfileStore Store) Make() {
            var rig = new FakeRig();
            var store = new InMemoryProfileStore();
            var svc = new GuidingTuneService(rig, store, () => Now) { PollInterval = TimeSpan.FromMilliseconds(1) };
            return (svc, rig, store);
        }

        [Test]
        public void A_start_without_the_move_press_is_refused_and_nothing_moves() {
            var (svc, rig, _) = Make();
            using (svc) {
                Assert.Throws<ArgumentOutOfRangeException>(() => svc.Start(new GuidingTuneStartRequestDto(MoveConfirmed: false)));
                Assert.That(rig.Calls, Is.Empty, "no slew without the person's Move the mount");
            }
        }

        [Test]
        public async Task One_start_moves_to_the_spot_calibrates_then_runs_the_assistant_and_waits_for_review() {
            var (svc, rig, store) = Make();
            using (svc) {
                svc.Start(new GuidingTuneStartRequestDto(MoveConfirmed: true));
                await svc.RunTask.WaitAsync(TimeSpan.FromSeconds(10)).ConfigureAwait(false);

                Assert.That(rig.Calls, Is.EqualTo(AllThreeParts));
                var dto = await svc.GetAsync(CancellationToken.None).ConfigureAwait(false);
                Assert.That(dto.State, Is.EqualTo(GuidingTuneService.Review), "the suggestions wait for Apply or Not now");
                Assert.That(store.GetCalibrationState().GuidingAssistant?.RigKey, Is.EqualTo("rig-A"));
                Assert.That(dto.ReadyTonight, Is.True);
            }
        }

        [Test]
        public async Task Finish_after_the_suggestions_marks_the_step_done() {
            var (svc, _, _) = Make();
            using (svc) {
                svc.Start(new GuidingTuneStartRequestDto(MoveConfirmed: true));
                await svc.RunTask.WaitAsync(TimeSpan.FromSeconds(10)).ConfigureAwait(false);
                svc.Finish();
                Assert.That((await svc.GetAsync(CancellationToken.None).ConfigureAwait(false)).State, Is.EqualTo(GuidingTuneService.Done));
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
        public async Task Stop_while_moving_aborts_the_slew_and_the_step_reads_stopped() {
            var (svc, rig, _) = Make();
            using (svc) {
                rig.SlewGate = new TaskCompletionSource();
                svc.Start(new GuidingTuneStartRequestDto(MoveConfirmed: true));
                Assert.That(svc.IsRunning, Is.True);

                await svc.StopAsync().ConfigureAwait(false);

                Assert.That(rig.Calls, Is.EqualTo(MoveThenAbort), "the slew is aborted; nothing else runs");
                Assert.That((await svc.GetAsync(CancellationToken.None).ConfigureAwait(false)).State, Is.EqualTo(GuidingTuneService.Stopped));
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
