#region "copyright"

/*
    Copyright (c) 2026 Open Astro and the OpenAstro Ara contributors

    This file is part of OpenAstro Ara (forked from N.I.N.A.).

    This Source Code Form is subject to the terms of the Mozilla Public
    License, v. 2.0. If a copy of the MPL was not distributed with this
    file, You can obtain one at http://mozilla.org/MPL/2.0/.
*/

#endregion "copyright"

using Moq;
using NUnit.Framework;
using OpenAstroAra.Server.Contracts;
using OpenAstroAra.Server.Contracts.Refusals;
using OpenAstroAra.Server.Contracts.WsEvents;
using OpenAstroAra.Server.Services;
using OpenAstroAra.Test.PolarAlign;
using System;
using System.Linq;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Test {

    /// <summary>
    /// Polar Align from here: a start wherever the user pointed the mount (no view of the pole). It is not refused for being
    /// away from Home, checks its planned turn first, never goes Home, turns back the way it came, and its first solve checks
    /// an unverified mount position before anything turns. Run on the fake GEM mount, its sky at the daemon's own sidereal
    /// time so the refraction and the pier-side check read the same sky. A run that turns has a clock of its own: in real
    /// time a busy machine stops the motor late and the turn goes too far.
    /// </summary>
    public partial class PolarAlignServiceTest {

        private static readonly double[] TwoTurnsEastThenBackHere = { -10.0, -10.0, 20.0 / 3.0, 20.0 / 3.0, 20.0 / 3.0 };

        private static readonly double[] ThreeRepeatsAndBack = { -10.0, -10.0, 10.0, 10.0, -10.0, -10.0, 10.0, 10.0 };

        /// <summary>A clock the routine's timed turns move, for <see cref="GemHere"/>: it starts now, because the mount is
        /// placed under the sky of now. The position check reads the hour angle from the time of the mount's reading, so a
        /// fixed date put the scope at another hour angle, and the check could not tell the pier side for half of each day.</summary>
        private static ManualMountClock ClockFromNow() => new(DateTimeOffset.UtcNow) { AutoAdvance = true };

        /// <summary>A counterweight-down mount pointed at (<paramref name="haHours"/>, <paramref name="decDeg"/>) that can find
        /// Home and is not there, in real time unless <paramref name="clock"/> says otherwise, its sidereal time the site's now.</summary>
        private static FakeGemMount GemHere(double haHours, double decDeg, TimeProvider? clock = null) {
            var mount = FakeGemMount.CounterweightDownAt(haHours, decDeg, SiteLstHoursNow(), SiteLatDeg, clock: clock);
            mount.CanFindHome = true;
            return mount;
        }

        private static PolarAlignService NewHereService(FakeGemMount mount, WsRecorder ws, InMemoryProfileStore store,
                IPoseSolveCheckService? poseCheck = null, IPolarAlignFrameSolver? solver = null) {
            mount.EventCount = () => ws.Events.Count;
            var svc = NewServiceOn(NewFake(), solver ?? new TrueSkySolver(mount), mount, ws, store,
                poseCheck: poseCheck is null ? null : () => poseCheck);
            svc.AxisRateDegPerSec = 30.0;
            return svc;
        }

        private static PoseSolveCheckService PoseCheckOn(FakeGemMount mount, IProfileStore store) =>
            new(mount, Mock.Of<IPoseSolveCamera>(), store, new MemoryPoseSolvePaStore());

        /// <summary>A plate solve that sees the sky <paramref name="offDeg"/> away from where the tube points.</summary>
        private sealed class OffSkySolver(FakeGemMount mount, double offDeg) : IPolarAlignFrameSolver {
            public Task<PolarAlignSolveOutcome> SolveAsync(string fitsPath, int binning, double? hintRaDegJnow, double? hintDecDegJnow, CancellationToken ct) {
                var (ra, dec) = mount.TrueSky;
                return Task.FromResult(new PolarAlignSolveOutcome(true, ra + offDeg, dec));
            }
        }

        private static string? ErrorReason(WsRecorder ws) =>
            ws.Events.Where(e => e.Type == WsEventCatalog.PolarAlignError).Select(e => e.Payload.GetProperty("reason").GetString()).LastOrDefault();

        [Test]
        public async Task A_start_from_here_away_from_Home_never_goes_Home_and_its_verify_turns_back_the_way_it_came() {
            var mount = GemHere(-2.0, 30.0, ClockFromNow()); // no real time: a busy machine stops a motor late
            var ws = new WsRecorder();
            var store = TenDegreeStore();
            using var svc = NewHereService(mount, ws, store);
            var start = mount.TruePose;

            await svc.StartFromAsync(PolarAlignStartModes.Here, null, CancellationToken.None).ConfigureAwait(false);
            Assert.That((await PollStateAsync(svc, 0, "adjusting", "failed").ConfigureAwait(false)).State, Is.EqualTo("adjusting"), mount.Describe());
            var mark = ws.Events.Count;
            await svc.CompleteAsync(null, CancellationToken.None).ConfigureAwait(false);
            var status = await PollStateAsync(svc, mark, "checked", "failed").ConfigureAwait(false);

            Assert.That(status.State, Is.EqualTo("checked"), mount.Describe());
            Assert.That(status.StartMode, Is.EqualTo(PolarAlignStartModes.Here));
            Assert.That(mount.Motions.Select(m => m.Kind), Has.All.EqualTo(MotionKind.RaMotor), "no Find Home, no GoTo. " + mount.Describe());
            Assert.That(RaTurns(mount).Select(t => t.TrueDeltaHaDeg), Is.EqualTo(TwoTurnsEastThenBackHere).Within(TrueTurnToleranceDeg), mount.Describe());
            Assert.That(ws.Events.Skip(mark).Where(e => e.Type == WsEventCatalog.PolarAlignStage).Select(e => e.Payload.GetProperty("state").GetString()),
                Is.EqualTo(CheckingOnly), "never homing");
            Assert.That(mount.TruePose.DecAxisDeg, Is.EqualTo(start.DecAxisDeg).Within(1e-6), "the Dec axis never moves");
            mount.AssertEndedStopped(tracking: false);
        }

        [Test]
        public async Task A_named_start_mode_is_remembered_and_a_start_that_names_none_uses_it() {
            var mount = GemHere(-2.0, 30.0, ClockFromNow()); // no real time: a busy machine stops a motor late
            var ws = new WsRecorder();
            var store = TenDegreeStore();
            using var svc = NewHereService(mount, ws, store);

            await svc.StartFromAsync(PolarAlignStartModes.Here, null, CancellationToken.None).ConfigureAwait(false);
            await PollStateAsync(svc, 0, "adjusting", "failed").ConfigureAwait(false);
            await svc.StopAsync(null, CancellationToken.None).ConfigureAwait(false);
            Assert.That(store.GetPolarAlignSettings().StartMode, Is.EqualTo(PolarAlignStartModes.Here), "the choice is the profile's now");

            var mark = Mark(svc);
            // A plain start on a mount away from Home: from Home it would be refused as not at Home.
            await svc.StartAsync(null, CancellationToken.None).ConfigureAwait(false);
            var status = await PollStateAsync(svc, mark, "adjusting", "failed").ConfigureAwait(false);

            Assert.That((status.State, status.StartMode), Is.EqualTo(("adjusting", PolarAlignStartModes.Here)));
            await svc.StopAsync(null, CancellationToken.None).ConfigureAwait(false);
        }

        [Test]
        public async Task A_start_from_here_whose_turn_is_not_safe_is_refused_plainly_and_moves_nothing() {
            var mount = GemHere(-5.0, -35.0); // under the horizon
            var ws = new WsRecorder();
            using var svc = NewHereService(mount, ws, TenDegreeStore());

            var refusal = await Assert.ThrowsAsync<RefusalException>(
                () => svc.StartFromAsync(PolarAlignStartModes.Here, null, CancellationToken.None));

            Assert.That(refusal!.Cause, Is.EqualTo(RefusalCatalog.PolarAlignNotSafeHere));
            Assert.That(refusal.Message, Does.Contain("under your horizon").And.Contain("then start again"));
            Assert.That(refusal.Parameters["risks"], Does.StartWith("horizon"));
            Assert.That(mount.Motions, Is.Empty, mount.Describe());
            Assert.That(svc.IsActive, Is.False);
        }

        [Test]
        public async Task A_repeat_test_from_here_alternates_its_turns_and_turns_an_odd_count_back_without_Home() {
            var mount = GemHere(-2.0, 30.0, ClockFromNow()); // no real time: a busy machine stops a motor late
            var ws = new WsRecorder();
            using var svc = NewHereService(mount, ws, TenDegreeStore());

            await svc.StartPrecisionFromAsync(3, PolarAlignStartModes.Here, null, CancellationToken.None).ConfigureAwait(false);
            var status = await PollStateAsync(svc, 0, "checked", "failed").ConfigureAwait(false);

            Assert.That(status.State, Is.EqualTo("checked"), mount.Describe());
            Assert.That(status.Precision!.Done, Is.EqualTo(3));
            Assert.That(mount.Motions.Select(m => m.Kind), Has.All.EqualTo(MotionKind.RaMotor), "no Find Home. " + mount.Describe());
            Assert.That(RaTurns(mount).Select(t => t.TrueDeltaHaDeg), Is.EqualTo(ThreeRepeatsAndBack).Within(TrueTurnToleranceDeg),
                "out and back, out and back, out and back: the run ends where it started. " + mount.Describe());
        }

        [Test]
        public async Task From_here_an_unverified_position_is_checked_by_the_first_solve_and_trusted_before_any_turn() {
            var mount = GemHere(-2.0, 30.0, ClockFromNow()); // no real time: a busy machine stops a motor late
            mount.PositionUnverifiedReason = MountPoseTrust.StopUnconfirmed;
            var ws = new WsRecorder();
            var store = TenDegreeStore();
            using var check = PoseCheckOn(mount, store);
            using var svc = NewHereService(mount, ws, store, check);

            await svc.StartFromAsync(PolarAlignStartModes.Here, null, CancellationToken.None).ConfigureAwait(false);
            var status = await PollStateAsync(svc, 0, "adjusting", "failed").ConfigureAwait(false);

            Assert.That(status.State, Is.EqualTo("adjusting"), ErrorReason(ws) + " " + mount.Describe());
            Assert.That(mount.TrustedBySolve, Is.EqualTo(1), "the first solve trusted the position, through the trust API");
            Assert.That(mount.PositionUnverifiedReason, Is.Null);
            Assert.That(RaTurns(mount), Has.Length.EqualTo(2));
            await svc.StopAsync(null, CancellationToken.None).ConfigureAwait(false);
        }

        [Test]
        public async Task From_here_a_first_solve_that_disagrees_with_an_unverified_mount_ends_the_run_before_any_turn() {
            var mount = GemHere(-2.0, 30.0);
            mount.PositionUnverifiedReason = MountPoseTrust.StopUnconfirmed;
            var ws = new WsRecorder();
            var store = TenDegreeStore();
            using var check = PoseCheckOn(mount, store);
            using var svc = NewHereService(mount, ws, store, check, new OffSkySolver(mount, 5.0));

            await svc.StartFromAsync(PolarAlignStartModes.Here, null, CancellationToken.None).ConfigureAwait(false);
            var status = await PollStateAsync(svc, 0, "adjusting", "failed").ConfigureAwait(false);

            Assert.That(status.State, Is.EqualTo("failed"));
            Assert.That(ErrorReason(ws), Is.EqualTo(PolarAlignService.PoseMismatch));
            Assert.That(mount.Motions, Is.Empty, "nothing turned. " + mount.Describe());
            Assert.That(mount.PositionUnverifiedReason, Is.EqualTo(MountPoseTrust.StopUnconfirmed), "nothing trusted");
        }

        [Test]
        public async Task From_here_a_first_solve_a_few_degrees_from_a_trusted_mount_reading_still_turns() {
            // 2026-12-18 rig: the first solve was 2.0° from the mount's reading, which a mount off the pole points off by
            var mount = GemHere(-2.0, 30.0, ClockFromNow()); // no real time: a busy machine stops a motor late
            var ws = new WsRecorder();
            using var svc = NewHereService(mount, ws, TenDegreeStore(), solver: new OffSkySolver(mount, 3.0));

            await svc.StartFromAsync(PolarAlignStartModes.Here, null, CancellationToken.None).ConfigureAwait(false);
            var status = await PollStateAsync(svc, 0, "adjusting", "failed").ConfigureAwait(false);

            Assert.That(status.State, Is.EqualTo("adjusting"), ErrorReason(ws) + " " + mount.Describe());
            Assert.That(mount.Motions, Is.Not.Empty, "the RA turns ran");
        }

        [Test]
        public async Task From_here_a_first_solve_far_from_a_trusted_mount_reading_ends_the_run_before_any_turn() {
            var mount = GemHere(-2.0, 30.0);
            var ws = new WsRecorder();
            using var svc = NewHereService(mount, ws, TenDegreeStore(), solver: new OffSkySolver(mount, 15.0));

            await svc.StartFromAsync(PolarAlignStartModes.Here, null, CancellationToken.None).ConfigureAwait(false);
            var status = await PollStateAsync(svc, 0, "adjusting", "failed").ConfigureAwait(false);

            Assert.That(status.State, Is.EqualTo("failed"));
            Assert.That(ErrorReason(ws), Is.EqualTo(PolarAlignService.PoseMismatch));
            Assert.That(mount.Motions, Is.Empty, mount.Describe());
        }

        [Test]
        public async Task From_Home_an_unverified_position_is_still_refused_even_with_the_check_wired() {
            var mount = GemHere(-2.0, 30.0);
            mount.PositionUnverifiedReason = MountPoseTrust.StopUnconfirmed;
            var store = TenDegreeStore();
            using var check = PoseCheckOn(mount, store);
            using var svc = NewHereService(mount, new WsRecorder(), store, check);

            var refusal = await Assert.ThrowsAsync<RefusalException>(
                () => svc.StartFromAsync(PolarAlignStartModes.Home, null, CancellationToken.None));

            Assert.That(refusal!.Cause, Is.EqualTo(RefusalCatalog.MountPositionUnverified));
            Assert.That(mount.Motions, Is.Empty);
        }
    }
}
