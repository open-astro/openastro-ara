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
using OpenAstroAra.Server.Contracts.WsEvents;
using OpenAstroAra.Server.Services;
using OpenAstroAra.Test.PolarAlign;
using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Test {

    /// <summary>
    /// #2067 — the photo after a turn judges the turn before the motor starts again, on the fake GEM mount: a mount that does
    /// not do as told turns once and no more, one that does is never stopped. And the mount's Find Home is watched: one that
    /// stands still ends the run at once.
    /// </summary>
    public partial class PolarAlignServiceTest {

        private static readonly double[] OneTurnEast = { -10.0 };
        private static readonly double[] OneTurnWest = { 10.0 };
        private static readonly double[] LookThenTheRest = { -5.0, -5.0, -10.0 };
        private static readonly double[] LookTheWrongWay = { 5.0 };
        private static readonly double[] MeasuredAndHalfBack = { -10.0, -10.0, 10.0 };

        private static PolarAlignService NewJudgedService(FakeGemMount mount, WsRecorder ws, GemCamera camera, InMemoryProfileStore? store = null) {
            mount.EventCount = () => ws.Events.Count;
            return NewServiceOn(NewFake(), camera, mount, ws, store ?? TenDegreeStore()); // the daemon's own 3°/s
        }

        private static async Task<string> RunToAdjustingOrFailedAsync(PolarAlignService svc, string? mode) {
            var mark = Mark(svc);
            await svc.StartFromAsync(mode, null, CancellationToken.None).ConfigureAwait(false);
            return (await PollStateAsync(svc, mark, "adjusting", "failed").ConfigureAwait(false)).State;
        }

        private static string? ErrorMessage(WsRecorder ws) =>
            ws.Events.Where(e => e.Type == WsEventCatalog.PolarAlignError).Select(e => e.Payload.GetProperty("message").GetString()).LastOrDefault();

        // ── a mount that does not do as told ─────────────────────────────────────────────────

        [TestCase(true)]
        [TestCase(false)]
        public async Task From_here_a_turn_the_other_way_ends_the_run_after_one_turn_and_the_next_start_turns_it_right(bool tellsRoll) {
            var mount = GemHere(-2.0, 30.0, ClockFromNow());
            mount.RaMotorSign = -1.0;
            var ws = new WsRecorder();
            using var svc = NewJudgedService(mount, ws, new GemCamera(mount) { TellsRoll = tellsRoll });

            Assert.That(await RunToAdjustingOrFailedAsync(svc, PolarAlignStartModes.Here).ConfigureAwait(false), Is.EqualTo("failed"));

            Assert.That(ErrorReason(ws), Is.EqualTo(PolarAlignService.TurnWrongWay));
            Assert.That(ErrorMessage(ws), Does.Contain("10° the other way").And.Contain("start again"));
            Assert.That(RaTurns(mount).Select(t => t.TrueDeltaHaDeg), Is.EqualTo(OneTurnWest).Within(TrueTurnToleranceDeg), "the motor did not start again. " + mount.Describe());
            mount.AssertEndedStopped(tracking: false);

            Assert.That(await RunToAdjustingOrFailedAsync(svc, PolarAlignStartModes.Here).ConfigureAwait(false), Is.EqualTo("adjusting"), ErrorReason(ws) + " " + mount.Describe());
            Assert.That(RaTurns(mount).Skip(1).Select(t => t.TrueDeltaHaDeg), Is.EqualTo(HalvesOfTheSweep).Within(TrueTurnToleranceDeg),
                "east, as its plan checked. " + mount.Describe());
            var mark = ws.Events.Count;
            await svc.CompleteAsync(null, CancellationToken.None).ConfigureAwait(false);
            Assert.That((await PollStateAsync(svc, mark, "checked", "failed").ConfigureAwait(false)).State, Is.EqualTo("checked"), ErrorReason(ws));
            Assert.That(RaTurns(mount).Skip(3).Select(t => t.TrueDeltaHaDeg), Has.All.Positive, "and the check turns back west. " + mount.Describe());
        }

        [Test]
        public async Task From_Home_a_mount_that_turns_the_other_way_measures_and_a_start_from_here_knows_it_then() {
            var mount = GemAtHome();
            mount.RaMotorSign = -1.0;
            var ws = new WsRecorder();
            using var svc = NewJudgedService(mount, ws, new GemCamera(mount) { ConeDeg = 0.5 });

            Assert.That(await RunToAdjustingOrFailedAsync(svc, PolarAlignStartModes.Home).ConfigureAwait(false), Is.EqualTo("adjusting"), ErrorReason(ws));
            Assert.That(RaTurns(mount).Select(t => t.TrueDeltaHaDeg), Is.EqualTo(TwoTurnsWest).Within(TrueTurnToleranceDeg), mount.Describe());
            await svc.StopAsync(null, CancellationToken.None).ConfigureAwait(false);

            Assert.That(await RunToAdjustingOrFailedAsync(svc, PolarAlignStartModes.Here).ConfigureAwait(false), Is.EqualTo("adjusting"), ErrorReason(ws) + " " + ErrorMessage(ws));
            Assert.That(RaTurns(mount).Skip(2).Select(t => t.TrueDeltaHaDeg), Is.EqualTo(HalvesOfTheSweep).Within(TrueTurnToleranceDeg), "east, as told. " + mount.Describe());
            await svc.StopAsync(null, CancellationToken.None).ConfigureAwait(false);
        }

        // The motor turns this many times what it is told, from Home and from here.
        [TestCase(0.2, PolarAlignStartModes.Home, "hardly turned")]
        [TestCase(0.2, PolarAlignStartModes.Here, "hardly turned")]
        [TestCase(4.0, PolarAlignStartModes.Home, "turned too far")]
        [TestCase(4.0, PolarAlignStartModes.Here, "turned too far")]
        public async Task A_mount_that_turns_far_from_what_it_was_told_turns_once_and_no_more(double times, string mode, string says) {
            var mount = mode == PolarAlignStartModes.Home ? GemAtHome() : GemHere(-1.0, 30.0, ClockFromNow());
            mount.RaMotorSign = times;
            var ws = new WsRecorder();
            using var svc = NewJudgedService(mount, ws, new GemCamera(mount) { ConeDeg = 0.5 });

            Assert.That(await RunToAdjustingOrFailedAsync(svc, mode).ConfigureAwait(false), Is.EqualTo("failed"), mount.Describe());

            Assert.That(ErrorReason(ws), Is.EqualTo(PolarAlignService.TurnNotAsTold));
            Assert.That(ErrorMessage(ws), Does.Contain(says).And.Contain("10.0°").And.Contain("start again"));
            Assert.That(RaTurns(mount), Has.Length.EqualTo(1), mount.Describe());
            mount.AssertEndedStopped(tracking: false);
        }

        [TestCase(PolarAlignStartModes.Home, true)]
        [TestCase(PolarAlignStartModes.Here, true)]
        [TestCase(PolarAlignStartModes.Here, false)]
        public async Task A_Dec_axis_that_runs_away_during_the_turn_ends_the_run_after_one_turn(string mode, bool tellsRoll) {
            var mount = mode == PolarAlignStartModes.Home ? GemAtHome() : GemHere(-1.0, 20.0, ClockFromNow());
            mount.DecDriftDegPerSec = 2.0; // 7° in a 10° turn at 3°/s
            var ws = new WsRecorder();
            using var svc = NewJudgedService(mount, ws, new GemCamera(mount) { ConeDeg = 0.5, TellsRoll = tellsRoll });

            Assert.That(await RunToAdjustingOrFailedAsync(svc, mode).ConfigureAwait(false), Is.EqualTo("failed"), mount.Describe());

            Assert.That(ErrorReason(ws), Is.EqualTo(PolarAlignService.TurnOffAxis), ErrorMessage(ws));
            Assert.That(RaTurns(mount).Select(t => t.TrueDeltaHaDeg), Is.EqualTo(OneTurnEast).Within(TrueTurnToleranceDeg), mount.Describe());
            mount.AssertEndedStopped(tracking: false);
        }

        // ── a mount that does ────────────────────────────────────────────────────────────────

        // Latitude, hour angle, Dec, the way: from here with the mount axis 9° off the pole, the last ones beside the pole.
        [TestCase(45.0, -1.5, 60.0, true)]
        [TestCase(45.0, 1.5, 60.0, false)]
        [TestCase(-45.0, -1.5, -60.0, true)]
        [TestCase(-45.0, 1.5, -60.0, false)]
        [TestCase(45.0, -3.0, 88.0, true)]
        [TestCase(-45.0, 3.0, -88.0, false)]
        public async Task A_healthy_mount_nine_degrees_off_the_pole_measures_and_checks_and_no_turn_is_stopped(double latDeg, double haHours, double decDeg, bool east) {
            var mount = FakeGemMount.CounterweightDownAt(haHours, decDeg, SiteLstHoursNow(), latDeg, clock: ClockFromNow());
            var ws = new WsRecorder();
            var store = NewStore(); // the daemon's own 30° steps
            store.PutSiteSettings(store.GetSiteSettings() with { LatitudeDeg = latDeg });
            store.PutPolarAlignSettings(store.GetPolarAlignSettings() with { EastDirection = east });
            using var svc = NewJudgedService(mount, ws, new GemCamera(mount) { AxisOffArcmin = (380.0, 380.0) }, store);

            Assert.That(await RunToAdjustingOrFailedAsync(svc, PolarAlignStartModes.Here).ConfigureAwait(false), Is.EqualTo("adjusting"), ErrorMessage(ws) + " " + mount.Describe());
            Assert.That((await svc.GetStatusAsync(CancellationToken.None).ConfigureAwait(false)).CurrentErrorArcmin, Is.GreaterThan(400.0), "far off the pole");
            var mark = ws.Events.Count;
            await svc.CompleteAsync(null, CancellationToken.None).ConfigureAwait(false);
            Assert.That((await PollStateAsync(svc, mark, "checked", "failed").ConfigureAwait(false)).State, Is.EqualTo("checked"), ErrorMessage(ws));
            Assert.That(ws.Count(WsEventCatalog.PolarAlignError), Is.Zero);
        }

        // ── the first look ───────────────────────────────────────────────────────────────────

        [Test]
        public async Task Next_to_level_a_start_from_here_turns_five_degrees_and_looks_once_until_it_knows_the_mount() {
            // 5° below level on the west side: a 10° step the wrong way would take the counterweight above it.
            var mount = GemHere(-1.0 / 3.0, 30.0, ClockFromNow());
            Assert.That(mount.TruePhiDeg, Is.EqualTo(85.0).Within(0.01));
            var ws = new WsRecorder();
            using var svc = NewJudgedService(mount, ws, new GemCamera(mount));

            Assert.That(await RunToAdjustingOrFailedAsync(svc, PolarAlignStartModes.Here).ConfigureAwait(false), Is.EqualTo("adjusting"), ErrorMessage(ws));
            Assert.That(RaTurns(mount).Select(t => t.TrueDeltaHaDeg), Is.EqualTo(LookThenTheRest).Within(TrueTurnToleranceDeg), "to the same place in all. " + mount.Describe());
            var mark = ws.Events.Count;
            await svc.CompleteAsync(null, CancellationToken.None).ConfigureAwait(false);
            await PollStateAsync(svc, mark, "checked", "failed").ConfigureAwait(false);
            var turns = RaTurns(mount).Length;

            Assert.That(await RunToAdjustingOrFailedAsync(svc, PolarAlignStartModes.Here).ConfigureAwait(false), Is.EqualTo("adjusting"), ErrorMessage(ws));
            Assert.That(RaTurns(mount), Has.Length.EqualTo(turns + 2), "no second look at a mount it knows. " + mount.Describe());
            await svc.StopAsync(null, CancellationToken.None).ConfigureAwait(false);
        }

        [Test]
        public async Task Next_to_level_a_mount_that_turns_the_other_way_goes_five_degrees_and_no_farther() {
            var mount = GemHere(-1.0 / 3.0, 30.0, ClockFromNow());
            mount.RaMotorSign = -1.0;
            var ws = new WsRecorder();
            using var svc = NewJudgedService(mount, ws, new GemCamera(mount), NewStore()); // 30° steps

            Assert.That(await RunToAdjustingOrFailedAsync(svc, PolarAlignStartModes.Here).ConfigureAwait(false), Is.EqualTo("failed"));

            Assert.That(ErrorReason(ws), Is.EqualTo(PolarAlignService.TurnWrongWay));
            Assert.That(RaTurns(mount).Select(t => t.TrueDeltaHaDeg), Is.EqualTo(LookTheWrongWay).Within(TrueTurnToleranceDeg), mount.Describe());
            Assert.That(mount.MaxTruePhiDeg, Is.LessThan(90.5), "never more than a hair above level");
        }

        // ── the way back ─────────────────────────────────────────────────────────────────────

        [Test]
        public async Task Measure_again_looks_between_the_two_turns_back_and_stops_a_mount_that_went_wrong_in_the_first() {
            var mount = GemHere(-1.0, 20.0, ClockFromNow());
            var ws = new WsRecorder();
            using var svc = NewJudgedService(mount, ws, new GemCamera(mount));
            Assert.That(await RunToAdjustingOrFailedAsync(svc, PolarAlignStartModes.Here).ConfigureAwait(false), Is.EqualTo("adjusting"), ErrorMessage(ws));

            mount.DecDriftDegPerSec = 2.0;
            await svc.MeasureAgainAsync(null, CancellationToken.None).ConfigureAwait(false);
            await WaitForEventAsync(ws, WsEventCatalog.PolarAlignError).ConfigureAwait(false);

            Assert.That(ErrorReason(ws), Is.EqualTo(PolarAlignService.TurnOffAxis), ErrorMessage(ws));
            Assert.That(RaTurns(mount).Select(t => t.TrueDeltaHaDeg), Is.EqualTo(MeasuredAndHalfBack).Within(TrueTurnToleranceDeg), mount.Describe());
        }

        // The way the photos come, and how far the bolts turn after the last photo that solved (arcminutes).
        [TestCase(PolarAlignLoopModes.SingleFrame, 300.0, 0.0)]
        [TestCase(PolarAlignLoopModes.SingleFrame, 0.0, -420.0)]
        [TestCase(PolarAlignLoopModes.Loop, 300.0, 0.0)]
        public async Task Bolts_turned_after_the_last_photo_do_not_count_as_a_part_of_the_first_turn_back(string loopMode, double altArcmin, double azArcmin) {
            var mount = GemHere(-1.0, 20.0, ClockFromNow());
            var ws = new WsRecorder();
            var store = TenDegreeStore();
            store.PutPolarAlignSettings(store.GetPolarAlignSettings() with { LoopMode = loopMode });
            var camera = new GemCamera(mount);
            using var svc = NewJudgedService(mount, ws, camera, store);
            Assert.That(await RunToAdjustingOrFailedAsync(svc, PolarAlignStartModes.Here).ConfigureAwait(false), Is.EqualTo("adjusting"), ErrorMessage(ws));

            // A cloud hides the live photos, as many as there are.
            var hidden = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
            camera.OnPhoto = file => {
                if (Path.GetFileName(file).StartsWith("seed", StringComparison.Ordinal)) {
                    return true;
                }
                hidden.TrySetResult();
                return false;
            };
            if (loopMode == PolarAlignLoopModes.Loop) {
                await hidden.Task.WaitAsync(SignalTimeout).ConfigureAwait(false);
            }
            camera.AxisOffArcmin = (altArcmin, azArcmin);
            await MeasureAgainToAdjustingAsync(svc, ws, mount).ConfigureAwait(false);

            Assert.That(RaTurns(mount).Select(t => t.TrueDeltaHaDeg), Is.EqualTo(MeasuredBackAndMeasured).Within(TrueTurnToleranceDeg), mount.Describe());
            Assert.That((await svc.GetStatusAsync(CancellationToken.None).ConfigureAwait(false)).CurrentErrorArcmin, Is.GreaterThan(200.0), "the bolts as they stand now");
            await svc.StopAsync(null, CancellationToken.None).ConfigureAwait(false);
        }

        [Test]
        public async Task Measure_again_counts_its_points_from_the_first_and_never_back() {
            var mount = GemHere(-1.0, 20.0, ClockFromNow());
            var ws = new WsRecorder();
            using var svc = NewJudgedService(mount, ws, new GemCamera(mount));
            Assert.That(await RunToAdjustingOrFailedAsync(svc, PolarAlignStartModes.Here).ConfigureAwait(false), Is.EqualTo("adjusting"), ErrorMessage(ws));
            var tapped = ws.Events.Count;

            await MeasureAgainToAdjustingAsync(svc, ws, mount).ConfigureAwait(false);

            // The app reads "point 1 of 3" from the letter of the photo's name.
            var photos = ws.Events.Skip(tapped).Where(e => e.Type == WsEventCatalog.PolarAlignFrameStarted)
                .Select(e => e.Payload.GetProperty("frame_id").GetString()!).Where(id => id.StartsWith("seed-", StringComparison.Ordinal)).ToArray();
            Assert.That(photos.Select(id => id[5]), Is.Ordered, string.Join(", ", photos));
            Assert.That(photos.Select(id => id[5]).Distinct(), Is.EqualTo("abc"), string.Join(", ", photos));
            await svc.StopAsync(null, CancellationToken.None).ConfigureAwait(false);
        }

        [Test]
        public async Task Measure_again_under_a_cloud_ends_the_run_before_anything_turns() {
            var mount = GemHere(-1.0, 20.0, ClockFromNow());
            var ws = new WsRecorder();
            var camera = new GemCamera(mount);
            using var svc = NewJudgedService(mount, ws, camera);
            Assert.That(await RunToAdjustingOrFailedAsync(svc, PolarAlignStartModes.Here).ConfigureAwait(false), Is.EqualTo("adjusting"), ErrorMessage(ws));

            camera.OnPhoto = _ => false;
            await svc.MeasureAgainAsync(null, CancellationToken.None).ConfigureAwait(false);
            await WaitForEventAsync(ws, WsEventCatalog.PolarAlignError).ConfigureAwait(false);

            Assert.That(ErrorReason(ws), Is.EqualTo("seed_solve_failed"), ErrorMessage(ws));
            Assert.That(RaTurns(mount), Has.Length.EqualTo(2), "the measurement's own. " + mount.Describe());
            mount.AssertEndedStopped(tracking: false);
        }

        [Test]
        public async Task The_second_turn_back_is_judged_by_the_next_measurements_first_photo() {
            var mount = GemHere(-1.0, 20.0, ClockFromNow());
            var ws = new WsRecorder();
            var camera = new GemCamera(mount);
            using var svc = NewJudgedService(mount, ws, camera);
            Assert.That(await RunToAdjustingOrFailedAsync(svc, PolarAlignStartModes.Here).ConfigureAwait(false), Is.EqualTo("adjusting"), ErrorMessage(ws));

            // The Dec axis runs away once the photo between the two turns back is taken.
            var turnsBack = 0;
            camera.OnPhoto = _ => {
                if (RaTurns(mount).Length == 3 && turnsBack++ == 0) {
                    mount.DecDriftDegPerSec = 2.0;
                }
                return true;
            };
            await svc.MeasureAgainAsync(null, CancellationToken.None).ConfigureAwait(false);
            await WaitForEventAsync(ws, WsEventCatalog.PolarAlignError).ConfigureAwait(false);

            Assert.That(ErrorReason(ws), Is.EqualTo(PolarAlignService.TurnOffAxis), ErrorMessage(ws));
            Assert.That(RaTurns(mount), Has.Length.EqualTo(4), "no measurement on top. " + mount.Describe());
        }

        [TestCase(false, "checked", 8)]
        [TestCase(true, "failed", 7)]
        public async Task A_repeat_tests_way_back_is_looked_at_between_its_two_turns(bool decRunsAway, string state, int turns) {
            var mount = GemHere(-1.0, 20.0, ClockFromNow());
            var ws = new WsRecorder();
            var camera = new GemCamera(mount);
            using var svc = NewJudgedService(mount, ws, camera);
            camera.OnPhoto = _ => {
                if (decRunsAway && RaTurns(mount).Length == 6) {
                    mount.DecDriftDegPerSec = 2.0;
                }
                return true;
            };

            await svc.StartPrecisionFromAsync(3, PolarAlignStartModes.Here, null, CancellationToken.None).ConfigureAwait(false);

            Assert.That((await PollStateAsync(svc, 0, "checked", "failed").ConfigureAwait(false)).State, Is.EqualTo(state), ErrorMessage(ws));
            Assert.That(RaTurns(mount), Has.Length.EqualTo(turns), mount.Describe());
        }

        [Test]
        public async Task A_repeat_test_whose_last_photo_a_cloud_hides_keeps_its_result_and_turns_no_further() {
            var mount = GemHere(-1.0, 20.0, ClockFromNow());
            var ws = new WsRecorder();
            using var svc = NewJudgedService(mount, ws, new GemCamera(mount) { OnPhoto = _ => RaTurns(mount).Length < 7 });

            await svc.StartPrecisionFromAsync(3, PolarAlignStartModes.Here, null, CancellationToken.None).ConfigureAwait(false);
            var status = await PollStateAsync(svc, 0, "checked", "failed").ConfigureAwait(false);

            Assert.That((status.State, status.Precision?.Done), Is.EqualTo(("checked", (int?)3)), ErrorMessage(ws));
            Assert.That(RaTurns(mount), Has.Length.EqualTo(7), "a turn nobody can check is not followed by another. " + mount.Describe());
            mount.AssertEndedStopped(tracking: false);
        }

        // ── Find Home ────────────────────────────────────────────────────────────────────────

        /// <summary>A run from Home that adjusts, its mount 20° from Home, then Done. The clock stops passing by itself at
        /// <paramref name="moment"/> (<see cref="HoldAfterDoneAt"/>), so that the mount's way Home takes its time:
        /// <see cref="PassTimeAsync"/>.</summary>
        private static async Task<(PolarAlignService Svc, FakeGemMount Mount, WsRecorder Ws, ManualMountClock Clock)> OnItsWayHomeAsync(
                string moment, Action<FakeGemMount> onItsWay) {
            var clock = new ManualMountClock { AutoAdvance = true };
            var mount = GemAtHome(clock);
            var ws = new WsRecorder();
            var svc = NewHomeService(mount, ws);
            await FineRunToAdjustingAsync(svc).ConfigureAwait(false);
            mount.AtHomeAsked = 0; // the start asked too
            HoldAfterDoneAt(moment, svc, ws, clock);
            var hold = ws.OnPublish!;
            ws.OnPublish = type => {
                hold(type);
                if (!clock.AutoAdvance) {
                    ws.OnPublish = null;
                    onItsWay(mount);
                }
            };
            await svc.CompleteAsync(null, CancellationToken.None).ConfigureAwait(false);
            return (svc, mount, ws, clock);
        }

        /// <summary>Lets the clock pass a quarter of a second at a time, each once the run and the mount both wait on it
        /// again, until <paramref name="done"/>.</summary>
        private static async Task PassTimeAsync(ManualMountClock clock, Func<bool> done) {
            var limit = System.Diagnostics.Stopwatch.StartNew();
            while (!done()) {
                Assert.That(limit.Elapsed, Is.LessThan(SignalTimeout), "the run did not come this far");
                if (clock.PendingTimers >= 2) {
                    clock.Advance(TimeSpan.FromMilliseconds(250));
                } else {
                    await Task.Delay(1).ConfigureAwait(false);
                }
            }
        }

        private static MotionEntry LastTripHome(FakeGemMount mount) => mount.Motions.Last(m => m.Kind == MotionKind.FindHome);

        private static double Seconds(MotionEntry motion) => (motion.EndedAt!.Value - motion.StartedAt).TotalSeconds;

        [Test]
        public async Task A_mount_that_stands_still_on_its_way_Home_ends_the_run_within_seconds(
                [Values("first home", "last home")] string moment, [Values(null, 2)] int? slewingFalseAfterSeconds) {
            var tracked = new List<bool>();
            var (svc, mount, ws, clock) = await OnItsWayHomeAsync(moment, m => {
                m.GoToRateDegPerSec = 0.0; // it takes the command and jams
                m.SlewingFalseAfter = slewingFalseAfterSeconds is int s ? TimeSpan.FromSeconds(s) : null;
                m.OnFreshRead = _ => tracked.Add(m.Tracking);
            }).ConfigureAwait(false);
            using var _svc = svc;

            await PassTimeAsync(clock, () => mount.Motions.Any(m => m.Kind == MotionKind.FindHome) && LastTripHome(mount).End == MotionEnd.Aborted).ConfigureAwait(false);
            clock.AutoAdvance = true;
            clock.Advance(TimeSpan.FromSeconds(1));
            await WaitForEventAsync(ws, WsEventCatalog.PolarAlignError).ConfigureAwait(false);

            Assert.That((ErrorReason(ws), ErrorMessage(ws)), Is.EqualTo((PolarAlignService.HomeStalled, PolarAlignService.HomeStalledMessage)));
            Assert.That(Seconds(LastTripHome(mount)), Is.InRange(12.0, 17.0), mount.Describe());
            Assert.That(tracked, Is.Not.Empty.And.All.False, "a mount that tracks on would look like a driver that repeats itself");
            mount.AssertEndedStopped(tracking: false);
        }

        // The mount is Home after 7 s. The daemon's status and the end of its Find Home say so 25 s later, and all the while the
        // position does not change. The driver asked now knows it.
        [Test]
        public async Task A_mount_that_got_Home_long_before_the_daemon_saw_it_has_not_stood_still() {
            var (svc, mount, ws, clock) = await OnItsWayHomeAsync("first home", m => m.HomeSeenAfter = TimeSpan.FromSeconds(25)).ConfigureAwait(false);
            using var _svc = svc;

            await PassTimeAsync(clock, () => ws.Count(WsEventCatalog.PolarAlignError) > 0
                || svc.GetStatusAsync(CancellationToken.None).GetAwaiter().GetResult().State == "checking").ConfigureAwait(false);

            Assert.That(ErrorReason(ws), Is.Null, ErrorMessage(ws) + " " + mount.Describe());
            Assert.That((LastTripHome(mount).End, mount.AtHomeAsked), Is.EqualTo((MotionEnd.Arrived, 1)), mount.Describe());
            clock.AutoAdvance = true;
            clock.Advance(TimeSpan.FromSeconds(1));
            Assert.That((await PollStateAsync(svc, "checked", "failed").ConfigureAwait(false)).State, Is.EqualTo("checked"), ErrorMessage(ws));
        }

        // The mount stands still short of Home. Its first two answers to "are you at Home?" are none; the third is no.
        [Test]
        public async Task A_mount_that_does_not_say_whether_it_is_Home_is_asked_again_and_not_called_stalled([Values("null", "fault", "hangs")] string answer) {
            var hangs = new TaskCompletionSource<bool?>(TaskCreationOptions.RunContinuationsAsynchronously);
            var (svc, mount, ws, clock) = await OnItsWayHomeAsync("first home", m => {
                m.GoToRateDegPerSec = 0.0;
                m.AtHomeAnswer = number => number > 2 ? Task.FromResult<bool?>(false)
                    : answer == "null" ? Task.FromResult<bool?>(null)
                    : answer == "fault" ? Task.FromException<bool?>(new TimeoutException("no answer"))
                    : hangs.Task;
            }).ConfigureAwait(false);
            using var _svc = svc;
            svc.TurnReadTimeout = TimeSpan.FromMilliseconds(200); // real time; the daemon's 12 s

            await PassTimeAsync(clock, () => mount.Motions.Any(m => m.Kind == MotionKind.FindHome) && LastTripHome(mount).End == MotionEnd.Aborted).ConfigureAwait(false);
            clock.AutoAdvance = true;
            clock.Advance(TimeSpan.FromSeconds(1));
            await WaitForEventAsync(ws, WsEventCatalog.PolarAlignError).ConfigureAwait(false);

            Assert.That((ErrorReason(ws), mount.AtHomeAsked), Is.EqualTo((PolarAlignService.HomeStalled, 3)), mount.Describe());
            mount.AssertEndedStopped(tracking: false);
        }

        [Test]
        public async Task A_Stop_does_not_wait_for_the_mount_to_say_whether_it_is_Home() {
            var hangs = new TaskCompletionSource<bool?>(TaskCreationOptions.RunContinuationsAsynchronously);
            var (svc, mount, ws, clock) = await OnItsWayHomeAsync("first home", m => {
                m.GoToRateDegPerSec = 0.0;
                m.AtHomeAnswer = _ => hangs.Task;
            }).ConfigureAwait(false);
            using var _svc = svc;
            svc.TurnReadTimeout = Timeout.InfiniteTimeSpan; // only the Stop ends the question
            try {
                // On a thread of its own: a run that waits for the answer would hold up whoever advances the clock.
                await Task.Run(() => PassTimeAsync(clock, () => mount.AtHomeAsked == 1)).WaitAsync(SignalTimeout).ConfigureAwait(false);
                clock.AutoAdvance = true;
                await Task.Run(() => svc.StopAsync(null, CancellationToken.None)).WaitAsync(SignalTimeout).ConfigureAwait(false);

                Assert.That(LastTripHome(mount).End, Is.EqualTo(MotionEnd.Aborted), mount.Describe());
                Assert.That(ErrorReason(ws), Is.Null, ErrorMessage(ws));
                mount.AssertEndedStopped(tracking: false);
            } finally {
                hangs.TrySetResult(null);
            }
        }

        // Somebody parks the mount as the run is about to send it Home: it is theirs, and a tracking write is a command too.
        [Test]
        public async Task A_run_that_a_park_ended_before_its_way_Home_writes_no_tracking() {
            var mount = GemAtHome();
            var ws = new WsRecorder();
            using var svc = NewHomeService(mount, ws);
            await FineRunToAdjustingAsync(svc).ConfigureAwait(false);
            var parked = false;
            var writes = 0;
            mount.OnTrackingWrite = _ => writes += parked ? 1 : 0;
            ws.OnPublish = type => {
                if (!parked && type == WsEventCatalog.PolarAlignStage
                        && svc.GetStatusAsync(CancellationToken.None).GetAwaiter().GetResult() is { State: "homing", CheckResult: not null }) {
                    parked = true;
                    mount.FenceMotion(MountStopReasons.Park);
                }
            };

            await svc.CompleteAsync(null, CancellationToken.None).ConfigureAwait(false);
            await WaitForEventAsync(ws, WsEventCatalog.PolarAlignError).ConfigureAwait(false);

            Assert.That((ErrorReason(ws), writes), Is.EqualTo((PolarAlignService.SlewAbortedExternally, 0)), mount.Describe());
        }

        // The mount's link hangs in the tracking write that comes before the last Find Home. The run is stopped meanwhile, and
        // the write returns before the stop has answered, or only after it gave up on the run.
        [Test]
        public async Task A_run_stopped_while_its_tracking_write_hangs_does_not_send_the_mount_Home(
                [Values(MountStopReasons.UserRequest, MountStopReasons.EmergencyStop)] string by, [Values] bool answeredFirst) {
            var mount = GemAtHome();
            var ws = new WsRecorder();
            using var svc = NewHomeService(mount, ws);
            await FineRunToAdjustingAsync(svc).ConfigureAwait(false);
            if (answeredFirst) {
                svc.RunUnwindGrace = TimeSpan.FromMilliseconds(200); // the daemon's 15 s
                svc.TakeoverStopBound = TimeSpan.FromMilliseconds(200); // the daemon's 9 s
            }
            using var release = new ManualResetEventSlim();
            var hung = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
            var back = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
            mount.OnTrackingWrite = on => {
                if (!on && mount.Motions.Count(m => m.Kind == MotionKind.RaMotor) == 5 && hung.TrySetResult()) {
                    release.Wait(SignalTimeout);
                    back.TrySetResult();
                }
            };
            try {
                await svc.CompleteAsync(null, CancellationToken.None).ConfigureAwait(false);
                await hung.Task.WaitAsync(SignalTimeout).ConfigureAwait(false);
                Task stop;
                if (by == MountStopReasons.EmergencyStop) {
                    mount.FenceMotion(by); // Emergency Stop's first step
                    stop = svc.StopForTakeoverAsync(by, CancellationToken.None);
                } else {
                    stop = svc.StopAsync(null, CancellationToken.None);
                }
                if (answeredFirst) {
                    await stop.WaitAsync(SignalTimeout).ConfigureAwait(false);
                }
                var moves = mount.Motions.Count;
                release.Set();
                await back.Task.WaitAsync(SignalTimeout).ConfigureAwait(false);
                await stop.WaitAsync(SignalTimeout).ConfigureAwait(false);
                await Task.Delay(200).ConfigureAwait(false); // room for a Find Home to come

                Assert.That(mount.Motions, Has.Count.EqualTo(moves), "nothing moved after the stop. " + mount.Describe());
                Assert.That(mount.IsMoving, Is.False);
                Assert.That(mount.Tracking, Is.False);
            } finally {
                release.Set();
            }
        }

        // Degrees per second, and whether its readings repeat themselves: neither is a stall.
        [TestCase(0.2, false)]
        [TestCase(0.2, true)]
        [TestCase(1.0, null)]
        public async Task A_slow_Find_Home_is_waited_for_and_so_is_one_whose_readings_say_nothing(double degPerSec, bool? repeats) {
            var reads = 0;
            var (svc, mount, ws, clock) = await OnItsWayHomeAsync("first home", m => {
                m.GoToRateDegPerSec = degPerSec;
                m.ReadingFrozen = repeats == true;
                m.OnFreshRead = _ => reads++;
            }).ConfigureAwait(false);
            using var _svc = svc;
            await PassTimeAsync(clock, () => mount.Motions.Any(m => m.Kind == MotionKind.FindHome)).ConfigureAwait(false);
            if (repeats is null) {
                mount.FreshReadsFail = int.MaxValue; // from here on: the stop at Done needed its readings
            }

            await PassTimeAsync(clock, () => mount.Motions.Any(m => m.Kind == MotionKind.FindHome && m.End != MotionEnd.Running)).ConfigureAwait(false);

            Assert.That(LastTripHome(mount).End, Is.EqualTo(MotionEnd.Arrived), ErrorReason(ws) + " " + mount.Describe());
            Assert.That(Seconds(LastTripHome(mount)), Is.EqualTo(20.0 / degPerSec).Within(1.0));
            Assert.That(reads, Is.GreaterThan(8), "it was watched");
            Assert.That(ErrorReason(ws), Is.Null);
            mount.FreshReadsFail = 0;
            clock.AutoAdvance = true;
            clock.Advance(TimeSpan.FromSeconds(1));
            await svc.StopAsync(null, CancellationToken.None).ConfigureAwait(false);
        }
    }
}
