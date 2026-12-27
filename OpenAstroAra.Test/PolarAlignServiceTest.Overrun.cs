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
using OpenAstroAra.Test.PolarAlign;
using System;
using System.Linq;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Test {

    /// <summary>
    /// #2067 — a turn that ran long because its stop came late, on a start from here: the photo after it says by how much, and
    /// the turns after it are shortened, so that a sweep ends where it was planned to end and no turn starts that would end
    /// past a limit. At 3°/s a stop that is lost once adds about 6°, one that is lost twice about 12°.
    /// </summary>
    public partial class PolarAlignServiceTest {

        /// <summary>A camera on <paramref name="mount"/>, whose turns run over by these degrees: the first, the second, and so
        /// on.</summary>
        private static GemCamera LateStops(FakeGemMount mount, params double[] ofTurn) => new(mount) {
            OnPhoto = _ => {
                var made = RaTurns(mount).Length;
                mount.RaStopLandsLateDeg = made < ofTurn.Length ? ofTurn[made] : 0.0;
                return true;
            },
        };

        private static InMemoryProfileStore WestStore(InMemoryProfileStore store) {
            store.PutPolarAlignSettings(store.GetPolarAlignSettings() with { EastDirection = false });
            return store;
        }

        /// <summary>In the east, 26° of counterweight: the default 60° toward the meridian end 3.6° below level, and a step the
        /// other way would go under the horizon, so the first turn is a look.</summary>
        private static FakeGemMount GemThatEndsNextToLevel() {
            var mount = GemHere((26.4 / 15.0) - 6.0, 20.0, ClockFromNow());
            Assert.That(mount.TruePhiDeg, Is.EqualTo(26.4).Within(0.01));
            return mount;
        }

        /// <summary>How far the turns so far took the mount from where it began (degrees of hour angle, west positive).</summary>
        private static double TurnedInAll(FakeGemMount mount) => RaTurns(mount).Sum(t => t.TrueDeltaHaDeg);

        private static async Task<PolarAlignStateDto> DoneAsync(PolarAlignService svc, WsRecorder ws) {
            var mark = ws.Events.Count;
            await svc.CompleteAsync(null, CancellationToken.None).ConfigureAwait(false);
            return await PollStateAsync(svc, mark, "checked", "failed").ConfigureAwait(false);
        }

        // How far the first look and the rest of the first turn run over.
        [TestCase(0.0, 0.0)]
        [TestCase(6.0, 0.0)]
        [TestCase(12.0, 0.0)]
        [TestCase(0.0, 12.0)]
        [TestCase(12.0, 12.0)]
        public async Task From_here_a_sweep_ends_where_it_was_planned_to_end_whatever_its_first_turns_ran_over(double inTheLook, double inTheRest) {
            var mount = GemThatEndsNextToLevel();
            var ws = new WsRecorder();
            using var svc = NewJudgedService(mount, ws, LateStops(mount, inTheLook, inTheRest), WestStore(NewStore()));

            Assert.That(await RunToAdjustingOrFailedAsync(svc, PolarAlignStartModes.Here).ConfigureAwait(false), Is.EqualTo("adjusting"), ErrorMessage(ws) + " " + mount.Describe());

            Assert.That(TurnedInAll(mount), Is.EqualTo(60.0).Within(0.5), mount.Describe());
            Assert.That(RaTurns(mount), Has.Length.EqualTo(3), "a look and two turns. " + mount.Describe());
            Assert.That(mount.MaxTruePhiDeg, Is.LessThan(90.0), mount.Describe());
            await svc.StopAsync(null, CancellationToken.None).ConfigureAwait(false);
        }

        [Test]
        public async Task From_here_a_sweep_cut_for_the_horizon_ends_above_it_after_a_turn_that_ran_long() {
            // In the west, going down: the plan is cut so that the sweep ends 5° over the horizon.
            var mount = GemHere(1.5, 10.0, ClockFromNow());
            var ws = new WsRecorder();
            var store = NewStore();
            store.PutPolarAlignSettings(store.GetPolarAlignSettings() with { EastDirection = false, TurnSpreadDeg = 85.0 });
            using var svc = NewJudgedService(mount, ws, LateStops(mount, 12.0), store);

            Assert.That(await RunToAdjustingOrFailedAsync(svc, PolarAlignStartModes.Here).ConfigureAwait(false), Is.EqualTo("adjusting"), ErrorMessage(ws) + " " + mount.Describe());

            var status = await svc.GetStatusAsync(CancellationToken.None).ConfigureAwait(false);
            Assert.That(status.TurnSpreadDeg, Is.LessThan(85.0), "cut");
            Assert.That(TurnedInAll(mount), Is.EqualTo(status.TurnSpreadDeg!.Value).Within(0.5), mount.Describe());
            await svc.StopAsync(null, CancellationToken.None).ConfigureAwait(false);
        }

        // Where the counterweight begins, 20° in two turns the first of which runs 12° over: is there room for one more?
        [TestCase(66.0, "failed")]
        [TestCase(40.0, "adjusting")]
        public async Task From_here_with_too_little_left_to_measure_a_run_turns_on_only_where_the_limits_allow_it(double phiDeg, string state) {
            var mount = GemHere((phiDeg / 15.0) - 6.0, 20.0, ClockFromNow());
            var ws = new WsRecorder();
            using var svc = NewJudgedService(mount, ws, LateStops(mount, 12.0), WestStore(TenDegreeStore()));

            Assert.That(await RunToAdjustingOrFailedAsync(svc, PolarAlignStartModes.Here).ConfigureAwait(false), Is.EqualTo(state), ErrorMessage(ws) + " " + mount.Describe());

            Assert.That(mount.MaxTruePhiDeg, Is.LessThan(90.0), mount.Describe());
            if (state == "failed") {
                Assert.That(ErrorReason(ws), Is.EqualTo(PolarAlignService.NotSafeHere));
                Assert.That(ErrorMessage(ws), Does.StartWith("A turn ran too far").And.Contain("lift the counterweight above level").And.Contain("start again"));
                Assert.That(RaTurns(mount), Has.Length.EqualTo(1), mount.Describe());
                mount.AssertEndedStopped(tracking: false);
            } else {
                Assert.That(RaTurns(mount)[1].TrueDeltaHaDeg, Is.EqualTo(5.0).Within(TrueTurnToleranceDeg), "half a step, past the sweep's end. " + mount.Describe());
                await svc.StopAsync(null, CancellationToken.None).ConfigureAwait(false);
            }
        }

        [Test]
        public async Task From_here_a_first_look_that_runs_on_past_the_first_point_is_the_whole_first_turn() {
            var mount = GemHere((86.0 / 15.0) - 6.0, 30.0, ClockFromNow());
            var ws = new WsRecorder();
            using var svc = NewJudgedService(mount, ws, LateStops(mount, 12.0), TenDegreeStore());

            Assert.That(await RunToAdjustingOrFailedAsync(svc, PolarAlignStartModes.Here).ConfigureAwait(false), Is.EqualTo("adjusting"), ErrorMessage(ws) + " " + mount.Describe());

            Assert.That(RaTurns(mount).Select(t => t.TrueDeltaHaDeg), Is.EqualTo(new[] { -17.0, -5.0 }).Within(0.1), "never turned back for it. " + mount.Describe());
            await svc.StopAsync(null, CancellationToken.None).ConfigureAwait(false);
        }

        [Test]
        public async Task From_here_a_first_turn_back_that_runs_on_to_the_start_is_the_whole_way_back() {
            var mount = GemHere(-2.0, 30.0, ClockFromNow());
            var ws = new WsRecorder();
            using var svc = NewJudgedService(mount, ws, LateStops(mount, 0.0, 0.0, 9.5), TenDegreeStore());
            Assert.That(await RunToAdjustingOrFailedAsync(svc, PolarAlignStartModes.Here).ConfigureAwait(false), Is.EqualTo("adjusting"), ErrorMessage(ws) + " " + mount.Describe());

            await MeasureAgainToAdjustingAsync(svc, ws, mount).ConfigureAwait(false);

            Assert.That(RaTurns(mount).Select(t => t.TrueDeltaHaDeg), Is.EqualTo(new[] { -10.0, -10.0, 19.5, -10.0, -10.0 }).Within(0.1), mount.Describe());
            await svc.StopAsync(null, CancellationToken.None).ConfigureAwait(false);
        }

        // The spread, the points of the check, and how far every turn of the run runs over, as on a slow link. 20° is the
        // smallest spread: a turn cut to half of its 10° and 12° over is more than three times what it was told.
        [TestCase(60.0, false, 6.0)]
        [TestCase(60.0, true, 6.0)]
        [TestCase(20.0, false, 6.0)]
        [TestCase(20.0, true, 6.0)]
        [TestCase(20.0, false, 12.0)]
        [TestCase(20.0, true, 12.0)]
        public async Task An_ordinary_run_whose_stops_all_come_late_still_measures_and_checks_well(double spreadDeg, bool threePoints, double lateDeg) {
            var onTime = await CheckedRunAsync(spreadDeg, threePoints).ConfigureAwait(false);
            var late = await CheckedRunAsync(spreadDeg, threePoints, lateDeg, lateDeg, lateDeg, lateDeg, lateDeg).ConfigureAwait(false);

            Assert.That(late.Measured, Is.EqualTo(onTime.Measured).Within(1.0));
            Assert.That(late.Check.AltitudeErrorArcmin, Is.EqualTo(onTime.Check.AltitudeErrorArcmin).Within(1.0));
            Assert.That(late.Check.AzimuthErrorArcmin, Is.EqualTo(onTime.Check.AzimuthErrorArcmin).Within(1.0));
            Assert.That(late.Check.TurnNotClean, Is.False);
        }

        /// <summary>A run from here to its check, on a mount half a degree off the pole.</summary>
        private static async Task<(double Measured, PolarAlignCheckResultDto Check)> CheckedRunAsync(double spreadDeg, bool threePoints, params double[] late) {
            var mount = GemHere(-2.0, 30.0, ClockFromNow());
            var ws = new WsRecorder();
            var store = NewStore();
            store.PutPolarAlignSettings(store.GetPolarAlignSettings() with { TurnSpreadDeg = spreadDeg });
            var camera = LateStops(mount, late);
            camera.AxisOffArcmin = (30.0, -40.0);
            using var svc = NewJudgedService(mount, ws, camera, store);
            if (threePoints) {
                svc.FourthPointBudget = TimeSpan.Zero;
            }

            Assert.That(await RunToAdjustingOrFailedAsync(svc, PolarAlignStartModes.Here).ConfigureAwait(false), Is.EqualTo("adjusting"), ErrorMessage(ws) + " " + mount.Describe());
            var measured = (await svc.GetStatusAsync(CancellationToken.None).ConfigureAwait(false)).CurrentErrorArcmin!.Value;
            var status = await DoneAsync(svc, ws).ConfigureAwait(false);

            Assert.That(status.State, Is.EqualTo("checked"), ErrorMessage(ws) + " " + mount.Describe());
            Assert.That(RaTurns(mount).Skip(2).Select(t => t.TrueDeltaHaDeg), Has.All.Positive, "the check turns back only. " + mount.Describe());
            return (measured, status.CheckResult!);
        }

        // How far the turns run over: the two out, then each one back. The counterweight begins 4° below level.
        [TestCase(new[] { 0.0, 12.0 }, 4)]
        [TestCase(new[] { 0.0, 0.0, 12.0 }, 4)]
        [TestCase(new[] { 0.0, 0.0, 12.0, 12.0 }, 3)]
        public async Task From_here_the_check_turns_back_to_where_the_run_began_and_not_past_it(double[] late, int points) {
            var mount = GemHere((86.0 / 15.0) - 6.0, 30.0, ClockFromNow());
            var ws = new WsRecorder();
            using var svc = NewJudgedService(mount, ws, LateStops(mount, [0.0, .. late]), NewStore());

            Assert.That(await RunToAdjustingOrFailedAsync(svc, PolarAlignStartModes.Here).ConfigureAwait(false), Is.EqualTo("adjusting"), ErrorMessage(ws) + " " + mount.Describe());
            var status = await DoneAsync(svc, ws).ConfigureAwait(false);

            Assert.That((status.State, status.CheckSolvesDone, status.CheckSolvesTotal), Is.EqualTo(("checked", points, points)), ErrorMessage(ws) + " " + mount.Describe());
            Assert.That(TurnedInAll(mount), Is.EqualTo(points == 4 ? 0.0 : -2.0).Within(0.6), mount.Describe());
            Assert.That(mount.MaxTruePhiDeg, Is.LessThan(90.0), mount.Describe());
        }

        [Test]
        public async Task From_here_the_room_for_a_fourth_point_is_judged_over_the_whole_way_back_after_a_last_turn_that_ran_long() {
            var mount = GemHere(-1.0, 10.0, ClockFromNow()); // 15° east of the meridian, 32° more after the turns
            var ws = new WsRecorder();
            var store = TenDegreeStore();
            using var svc = NewJudgedService(mount, ws, LateStops(mount, 0.0, 12.0), store);
            Assert.That(await RunToAdjustingOrFailedAsync(svc, PolarAlignStartModes.Here).ConfigureAwait(false), Is.EqualTo("adjusting"), ErrorMessage(ws) + " " + mount.Describe());
            // A limit that only the last degrees of the way back are over: 20° back do not reach it, 32° do.
            store.PutSafetyPolicies(store.GetSafetyPolicies() with { ClearanceLimitEnabled = true, ClearanceMaxAltitudeDeg = GemGeometry.AltitudeDeg(-20.0, 10.0, mount.LatitudeDeg) });

            var status = await DoneAsync(svc, ws).ConfigureAwait(false);

            Assert.That((status.State, status.CheckSolvesDone, status.CheckSolvesTotal), Is.EqualTo(("checked", 3, 3)), ErrorMessage(ws) + " " + mount.Describe());
            Assert.That(TurnedInAll(mount), Is.Zero.Within(0.5), mount.Describe());
        }

        // How far the turns run over: the look and the two out, then the two back and the first one out again.
        [TestCase(new[] { 0.0, 0.0, 6.0 })]
        [TestCase(new[] { 0.0, 0.0, 0.0, 12.0 })]
        [TestCase(new[] { 0.0, 0.0, 0.0, 6.0, 0.0, 6.0 })]
        public async Task From_here_Measure_again_goes_back_to_where_the_run_began_and_measures_the_same_sweep(double[] late) {
            var mount = GemThatEndsNextToLevel();
            var ws = new WsRecorder();
            using var svc = NewJudgedService(mount, ws, LateStops(mount, late), WestStore(NewStore()));
            Assert.That(await RunToAdjustingOrFailedAsync(svc, PolarAlignStartModes.Here).ConfigureAwait(false), Is.EqualTo("adjusting"), ErrorMessage(ws) + " " + mount.Describe());
            var out1 = RaTurns(mount).Length;

            await MeasureAgainToAdjustingAsync(svc, ws, mount).ConfigureAwait(false);

            var after = RaTurns(mount).Skip(out1).Select(t => t.TrueDeltaHaDeg).ToArray();
            Assert.That(after, Has.Length.EqualTo(4), "two back, two out. " + mount.Describe());
            Assert.That(TurnedInAll(mount) - after[2] - after[3], Is.Zero.Within(0.6), "back where the run began. " + mount.Describe());
            Assert.That(TurnedInAll(mount), Is.EqualTo(60.0).Within(0.6), mount.Describe());
            Assert.That((await svc.GetStatusAsync(CancellationToken.None).ConfigureAwait(false)).TurnSpreadDeg, Is.EqualTo(60.0), "nothing was cut: the plan knows where the way back ends");
            await svc.StopAsync(null, CancellationToken.None).ConfigureAwait(false);
        }

        // How far the turns run over: 3 measurements of two turns, then two turns back.
        [TestCase(new[] { 0.0, 12.0 })]
        [TestCase(new[] { 0.0, 0.0, 12.0, 0.0, 12.0 })]
        [TestCase(new[] { 0.0, 0.0, 0.0, 0.0, 0.0, 6.0, 12.0 })]
        public async Task From_here_a_repeat_test_stays_inside_its_sweep_and_ends_where_it_began(double[] late) {
            var mount = GemHere((86.0 / 15.0) - 6.0, 30.0, ClockFromNow());
            var ws = new WsRecorder();
            using var svc = NewJudgedService(mount, ws, LateStops(mount, [0.0, .. late]), NewStore());

            await svc.StartPrecisionFromAsync(3, PolarAlignStartModes.Here, null, CancellationToken.None).ConfigureAwait(false);
            var status = await PollStateAsync(svc, 0, "checked", "failed").ConfigureAwait(false);

            Assert.That((status.State, status.Precision?.Done), Is.EqualTo(("checked", (int?)3)), ErrorMessage(ws) + " " + mount.Describe());
            Assert.That(TurnedInAll(mount), Is.Zero.Within(1.0), mount.Describe());
            Assert.That(mount.MaxTruePhiDeg, Is.LessThan(90.0), mount.Describe());
        }

        [Test]
        public async Task From_Home_the_default_turns_keep_their_size_and_two_that_run_long_stay_under_level() {
            var mount = GemAtHome();
            var ws = new WsRecorder();
            var camera = LateStops(mount, 12.0, 12.0, 12.0, 12.0);
            camera.ConeDeg = 0.5;
            using var svc = NewJudgedService(mount, ws, camera, NewStore());

            Assert.That(await RunToAdjustingOrFailedAsync(svc, PolarAlignStartModes.Home).ConfigureAwait(false), Is.EqualTo("adjusting"), ErrorMessage(ws) + " " + mount.Describe());

            Assert.That(RaTurns(mount).Select(t => t.TrueDeltaHaDeg).ToArray(), Has.Length.EqualTo(2).And.All.EqualTo(-42.0).Within(0.5), "30° told, 12° over, twice. " + mount.Describe());
            var status = await DoneAsync(svc, ws).ConfigureAwait(false);
            Assert.That(status.State, Is.EqualTo("checked"), ErrorMessage(ws) + " " + mount.Describe());
            Assert.That(mount.MaxTruePhiDeg, Is.LessThan(90.0), "the measurement's two, then two of the check's. " + mount.Describe());
        }
    }
}
