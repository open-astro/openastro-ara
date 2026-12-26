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
using System.IO;
using System.Linq;
using System.Text.Json;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Test {

    /// <summary>
    /// The check's fourth point through the routine: the same sweep in three turns, a mount that did not turn cleanly told
    /// and put into the uncertainty, and three points as before where a fourth does not fit. The fit itself is in
    /// <see cref="PolarAlignFourPointFitTest"/>.
    /// </summary>
    public partial class PolarAlignServiceTest {

        /// <summary>The fake's sky from a camera off the axis, one point of the check moved on the sky (a mount that gave way
        /// for a moment, square to its turn).</summary>
        private sealed class OnePointOffSolver(FakeGemMount mount, double coneDeg, string? point = null, double offArcsec = 0.0) : IPolarAlignFrameSolver {
            /// <summary>How much longer that point's photos take.</summary>
            public TimeSpan Slower { get; init; }

            public async Task<PolarAlignSolveOutcome> SolveAsync(string fitsPath, int binning, double? hintRaDegJnow, double? hintDecDegJnow, CancellationToken ct) {
                var (ra, dec) = mount.TrueSky;
                var there = point is not null && Path.GetFileNameWithoutExtension(fitsPath).StartsWith(point, StringComparison.Ordinal);
                if (there && Slower > TimeSpan.Zero) {
                    await Task.Delay(Slower, ct).ConfigureAwait(false);
                }
                return new PolarAlignSolveOutcome(true, ra, dec - coneDeg - (there ? offArcsec / 3600.0 : 0.0));
            }
        }

        private static async Task<(PolarAlignStateDto Status, FakeGemMount Mount, WsRecorder Ws)> CheckedFromHomeAsync(
                Func<FakeGemMount, IPolarAlignFrameSolver> solver, Action<PolarAlignService>? set = null, Func<PolarAlignSettingsDto, PolarAlignSettingsDto>? settings = null) {
            var mount = GemAtHome();
            var ws = new WsRecorder();
            mount.EventCount = () => ws.Events.Count;
            var store = TenDegreeStore();
            store.PutPolarAlignSettings((settings ?? (s => s))(store.GetPolarAlignSettings()));
            using var svc = NewServiceOn(NewFake(), solver(mount), mount, ws, store);
            set?.Invoke(svc);
            var status = await RunThroughDoneAsync(svc).ConfigureAwait(false);
            Assert.That(status.State, Is.EqualTo("checked"), ErrorReason(ws) + " " + mount.Describe());
            return (status, mount, ws);
        }

        /// <summary>The check's own turns: what came after the Find Home at Done.</summary>
        private static double[] CheckTurns(FakeGemMount mount) =>
            mount.Motions.SkipWhile(m => m.Kind != MotionKind.FindHome).Where(m => m.Kind == MotionKind.RaMotor).Select(m => m.TrueDeltaHaDeg).ToArray();

        private static readonly double[] ThirdsOfTheSweep = { -20.0 / 3.0, -20.0 / 3.0, -20.0 / 3.0 };
        private static readonly double[] HalvesOfTheSweep = { -10.0, -10.0 };
        private static readonly double[] TwoTurnsEastThenTwoBack = { -10.0, -10.0, 10.0, 10.0 };

        [Test]
        public async Task The_check_takes_a_fourth_point_on_the_same_sweep_and_a_clean_turn_reads_clean() {
            var (status, mount, ws) = await CheckedFromHomeAsync(m => new OnePointOffSolver(m, 3.0)).ConfigureAwait(false);

            Assert.That(CheckTurns(mount), Is.EqualTo(ThirdsOfTheSweep).Within(TrueTurnToleranceDeg), "the same 20° the same way, in three turns. " + mount.Describe());
            Assert.That((status.CheckSolvesDone, status.CheckSolvesTotal), Is.EqualTo((4, 4)));
            var checking = ws.Events.Where(e => IsStage(e, "checking")).Select(e => e.Payload).ToArray();
            Assert.That(checking.Select(p => p.GetProperty("check_solves_total").GetInt32()), Has.All.EqualTo(4), "told from the check's start");
            Assert.That(status.CheckResult!.MisfitArcsec, Is.Not.Null.And.LessThan(1.0));
            Assert.That(status.CheckResult.TurnNotClean, Is.False);
            var told = await WaitForEventAsync(ws, WsEventCatalog.PolarAlignChecked).ConfigureAwait(false);
            Assert.That(told.GetProperty("misfit_arcsec").GetDouble(), Is.EqualTo(status.CheckResult.MisfitArcsec));
            Assert.That(told.GetProperty("turn_not_clean").GetBoolean(), Is.False);
        }

        [TestCase("check-2", 40.0)]
        [TestCase("check-4", 60.0)]
        public async Task A_mount_that_gave_way_during_the_check_is_told_and_the_uncertainty_holds_the_misfit(string point, double offArcsec) {
            var (clean, _, _) = await CheckedFromHomeAsync(m => new OnePointOffSolver(m, 3.0)).ConfigureAwait(false);
            var (status, _, ws) = await CheckedFromHomeAsync(m => new OnePointOffSolver(m, 3.0, point, offArcsec)).ConfigureAwait(false);

            Assert.That(status.CheckResult!.TurnNotClean, Is.True);
            Assert.That(status.CheckResult.MisfitArcsec, Is.GreaterThan(PolarAlignService.NotCleanMisfitArcsec));
            Assert.That(status.CheckResult.TotalSigmaArcmin, Is.GreaterThan(3.0 * clean.CheckResult!.TotalSigmaArcmin!.Value));
            // What the bad point did to the result is inside twice the stated 1σ.
            Assert.That(Math.Abs(status.CheckResult.TotalErrorArcmin - clean.CheckResult.TotalErrorArcmin), Is.LessThan(2.0 * status.CheckResult.TotalSigmaArcmin!.Value));
            var told = await WaitForEventAsync(ws, WsEventCatalog.PolarAlignChecked).ConfigureAwait(false);
            Assert.That(told.GetProperty("turn_not_clean").GetBoolean(), Is.True);
        }

        private static void AssertThreePoints(PolarAlignStateDto status, FakeGemMount mount, WsRecorder ws, double[] turns, string why) {
            // The sky goes on while a long turn runs: 0.06° in the 15 s of a 44° one.
            Assert.That(CheckTurns(mount), Is.EqualTo(turns).Within(0.1), why + ". " + mount.Describe());
            Assert.That((status.CheckSolvesDone, status.CheckSolvesTotal), Is.EqualTo((3, 3)), why);
            Assert.That((status.CheckResult!.MisfitArcsec, status.CheckResult.TurnNotClean), Is.EqualTo(((double?)null, false)), "three points always lie on one circle");
            Assert.That(ws.Events.Where(e => IsStage(e, "checking")).Select(e => e.Payload.GetProperty("check_solves_total").GetInt32()), Has.All.EqualTo(3));
        }

        [Test]
        public async Task A_fourth_point_that_would_take_too_long_is_left_out() {
            var (status, mount, ws) = await CheckedFromHomeAsync(m => new OnePointOffSolver(m, 3.0),
                set: svc => svc.FourthPointBudget = TimeSpan.FromSeconds(1.0)).ConfigureAwait(false);

            AssertThreePoints(status, mount, ws, HalvesOfTheSweep, "one more point and its settle take over a second");
        }

        [Test]
        public async Task A_check_whose_first_point_shows_that_a_fourth_would_take_too_long_goes_on_with_three() {
            // The align points were quick. The check's need their photos retaken, say, so a fourth would break the promise.
            var (status, mount, ws) = await CheckedFromHomeAsync(m => new OnePointOffSolver(m, 3.0, "check-1") { Slower = TimeSpan.FromSeconds(3.0) },
                set: svc => svc.FourthPointBudget = TimeSpan.FromSeconds(3.5)).ConfigureAwait(false);

            Assert.That(CheckTurns(mount), Is.EqualTo(HalvesOfTheSweep).Within(TrueTurnToleranceDeg), "nothing had turned yet: the same two turns as ever. " + mount.Describe());
            Assert.That((status.CheckSolvesDone, status.CheckSolvesTotal), Is.EqualTo((3, 3)));
            Assert.That((status.CheckResult!.MisfitArcsec, status.CheckResult.TurnNotClean), Is.EqualTo(((double?)null, false)));
            var checking = ws.Events.Where(e => IsStage(e, "checking")).Select(e => e.Payload)
                .Select(p => (p.GetProperty("check_solves_done").GetInt32(), p.GetProperty("check_solves_total").GetInt32())).ToArray();
            Assert.That(checking, Is.EqualTo(FourthPointGivenUp), "told with the first point");
        }

        private static readonly (int Done, int Total)[] FourthPointGivenUp = { (0, 4), (1, 3), (2, 3), (3, 3) };

        [Test]
        public async Task A_camera_that_looks_almost_down_the_axis_gets_three_points() {
            // 0.06° off the axis, a 10° turn moves the camera 37″: a third of the sweep would leave 25″, near the 20″ limit.
            var (status, mount, ws) = await CheckedFromHomeAsync(m => new OnePointOffSolver(m, 0.06)).ConfigureAwait(false);

            AssertThreePoints(status, mount, ws, HalvesOfTheSweep, "the points would be too close together");
        }

        [Test]
        public async Task A_check_whose_longer_tracking_could_lift_the_counterweight_gets_three_points() {
            // The widest turn there is, cut for the tracking of three slow points: no room is left for that of a fourth.
            var (status, mount, ws) = await CheckedFromHomeAsync(m => new OnePointOffSolver(m, 3.0),
                settings: s => s with { TurnSpreadDeg = 90.0, ExposureSeconds = 45.0 }).ConfigureAwait(false);

            var half = -status.TurnSpreadDeg!.Value / 2.0;
            Assert.That(half, Is.GreaterThan(-45.0), "the start cut the turn");
            AssertThreePoints(status, mount, ws, [half, half], "no room for the tracking of a fourth point");
        }

        [Test]
        public async Task From_here_a_check_with_no_safe_room_for_the_longer_tracking_gets_three_points() {
            var mount = GemHere(-1.0, 10.0, new ManualMountClock { AutoAdvance = true }); // no real time: a busy machine stops a motor late
            var ws = new WsRecorder();
            var store = TenDegreeStore();
            using var svc = NewHereService(mount, ws, store);
            await svc.StartFromAsync(PolarAlignStartModes.Here, null, CancellationToken.None).ConfigureAwait(false);
            Assert.That((await PollStateAsync(svc, 0, "adjusting", "failed").ConfigureAwait(false)).State, Is.EqualTo("adjusting"), ErrorReason(ws) + " " + mount.Describe());
            // The sweep back is the one the start allowed; only what a fourth point adds is judged by the limits of now.
            store.PutSafetyPolicies(store.GetSafetyPolicies() with { ClearanceLimitEnabled = true, ClearanceMaxAltitudeDeg = 30.0 });
            var mark = ws.Events.Count;

            await svc.CompleteAsync(null, CancellationToken.None).ConfigureAwait(false);
            var status = await PollStateAsync(svc, mark, "checked", "failed").ConfigureAwait(false);

            Assert.That((status.State, status.CheckSolvesDone, status.CheckSolvesTotal), Is.EqualTo(("checked", 3, 3)), ErrorReason(ws));
            Assert.That(RaTurns(mount).Select(t => t.TrueDeltaHaDeg), Is.EqualTo(TwoTurnsEastThenTwoBack).Within(TrueTurnToleranceDeg), mount.Describe());
        }

        [Test]
        public async Task A_repeat_test_keeps_its_three_points() {
            var mount = GemAtHome();
            var ws = new WsRecorder();
            using var svc = NewHomeService(mount, ws);

            await svc.StartPrecisionAsync(2, null, CancellationToken.None).ConfigureAwait(false);
            var status = await PollStateAsync(svc, "checked", "failed").ConfigureAwait(false);

            Assert.That((status.State, status.CheckSolvesTotal), Is.EqualTo(("checked", 3)), ErrorReason(ws));
            Assert.That(RaTurns(mount), Has.Length.EqualTo(4), "two turns a measurement. " + mount.Describe());
        }
    }
}
