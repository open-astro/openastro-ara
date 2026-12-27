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
using System.Linq;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Test {

    /// <summary>#1871 — the guider loses the guide camera during a run: the run waits with tracking off, gives the guider its
    /// lease back meanwhile (the guider does not look for its camera while it is held), and goes on by itself.</summary>
    public partial class PolarAlignServiceTest {

        // The guide camera goes at capture [at] and answers again once CameraLost is cleared.
        private static FakeGuideCapture FakeThatLosesItsCameraAt(int at) {
            var fake = NewFake();
            fake.RefusalMessage = "cannot capture single frame when camera is not connected";
            fake.Script = n => {
                if (n == at) {
                    fake.CameraLost = "not_connected";
                }
                return fake.CameraLost is null ? FakeCaptureOutcome.Saved : FakeCaptureOutcome.Refused;
            };
            return fake;
        }

        [Test]
        public async Task The_live_loop_waits_for_a_lost_guide_camera_and_goes_on_by_itself() {
            var fake = FakeThatLosesItsCameraAt(6);
            var ws = new WsRecorder();
            using var svc = NewService(fake, new ScriptedSolver(), ws: ws);

            await svc.StartAsync(null, CancellationToken.None).ConfigureAwait(false);
            await WaitForEventAsync(ws, WsEventCatalog.PolarAlignPaused).ConfigureAwait(false);
            await fake.WhenLeaseReleasedAsync().WaitAsync(SignalTimeout).ConfigureAwait(false);
            Assert.That((await svc.GetStatusAsync(CancellationToken.None).ConfigureAwait(false)).State, Is.EqualTo("paused"));
            Assert.That(fake.Captures, Has.Count.EqualTo(6), "no photo is asked for while the camera is gone");
            var readings = ws.Count(WsEventCatalog.PolarAlignProgress);
            fake.CameraLost = null;

            await ws.WhenCountAsync(WsEventCatalog.PolarAlignProgress, readings + 1).WaitAsync(SignalTimeout).ConfigureAwait(false);
            Assert.That((await svc.GetStatusAsync(CancellationToken.None).ConfigureAwait(false)).State, Is.EqualTo("adjusting"));
            Assert.That(PaCalls(fake), Is.EqualTo(AcquireReleaseAcquire), "the lease is back for the photos");
            Assert.That(fake.LeaseAtMoves, Is.EqualTo(new[] { fake.LeaseCalls[0] }), "on with the guider connected now, once its lease is back");
            Assert.That(ws.Count(WsEventCatalog.PolarAlignPaused), Is.EqualTo(1));
            await svc.StopAsync(null, CancellationToken.None).ConfigureAwait(false);
        }

        [Test]
        public async Task A_measurement_waits_for_a_lost_guide_camera_and_takes_that_point_again() {
            // The camera goes at the point's second photo: the first one is from before the wait and does not count.
            var fake = FakeThatLosesItsCameraAt(2);
            var solver = new OffsetFrameSolver();
            var ws = new WsRecorder();
            using var svc = NewService(fake, solver, ws: ws, store: StoreWith(s => s with { FramesPerPoint = 2 }));

            await svc.StartAsync(null, CancellationToken.None).ConfigureAwait(false);
            await fake.WhenLeaseReleasedAsync().WaitAsync(SignalTimeout).ConfigureAwait(false);
            Assert.That(ws.Count(WsEventCatalog.PolarAlignError), Is.Zero);
            Assert.That(fake.Captures, Has.Count.EqualTo(2));
            fake.CameraLost = null;

            var state = await PollStateAsync(svc, "adjusting", "failed").ConfigureAwait(false);
            Assert.That(state.State, Is.EqualTo("adjusting"));
            Assert.That(solver.Count("seed-a"), Is.EqualTo(3), "one photo before the drop, then the point's two");
            await svc.StopAsync(null, CancellationToken.None).ConfigureAwait(false);
        }

        // One photo a point, so the photo's number says which point it is; from here, on a mount and a clock of its own.
        private static PolarAlignService NewCameraLostGem(FakeGuideCapture fake, FakeGemMount mount, WsRecorder ws, bool? east = null,
                IPoseSolveCheckService? poseCheck = null, InMemoryProfileStore? store = null) {
            store ??= TenDegreeStore();
            store.PutPolarAlignSettings(store.GetPolarAlignSettings() with { FramesPerPoint = 1, EastDirection = east });
            mount.EventCount = () => ws.Events.Count;
            var svc = NewServiceOn(fake, new TrueSkySolver(mount), mount, ws, store, poseCheck: poseCheck is null ? null : () => poseCheck);
            svc.AxisRateDegPerSec = 30.0;
            return svc;
        }

        [TestCase(true)]
        [TestCase(false)]
        public async Task A_measurement_does_not_track_while_its_guide_camera_is_gone_and_ends_after_a_long_wait_without_a_turn(bool east) {
            var clock = ClockFromNow();
            var mount = GemHere(-2.0, 30.0, clock);
            var fake = FakeThatLosesItsCameraAt(2); // the second point: one turn is made, one is left
            var ws = new WsRecorder();
            using var svc = NewCameraLostGem(fake, mount, ws, east);

            await svc.StartFromAsync(PolarAlignStartModes.Here, null, CancellationToken.None).ConfigureAwait(false);
            await fake.WhenLeaseReleasedAsync().WaitAsync(SignalTimeout).ConfigureAwait(false);
            var phi = mount.TruePhiDeg;
            Assert.That(mount.Tracking, Is.False, mount.Describe());
            clock.Advance(TimeSpan.FromHours(4.5));
            var status = await PollStateAsync(svc, 0, "adjusting", "failed").ConfigureAwait(false);
            fake.CameraLost = null;

            Assert.That((status.State, ErrorReason(ws)), Is.EqualTo(("failed", PolarAlignService.GuideCameraLost)));
            Assert.That(mount.TruePhiDeg, Is.EqualTo(phi).Within(0.01), "the RA axis stood still. " + mount.Describe());
            Assert.That(mount.MaxTruePhiDeg, Is.LessThan(PolarAlignService.CounterweightLevelDeg), mount.Describe());
            Assert.That(RaTurns(mount), Has.Length.EqualTo(1), "no turn after the wait. " + mount.Describe());
            mount.AssertEndedStopped(tracking: false);
        }

        [Test]
        public async Task A_measurement_goes_on_from_where_the_mount_stands_when_its_guide_camera_is_back_in_time() {
            var clock = ClockFromNow();
            var mount = GemHere(-2.0, 30.0, clock);
            var fake = FakeThatLosesItsCameraAt(2);
            var ws = new WsRecorder();
            using var svc = NewCameraLostGem(fake, mount, ws);
            var camera = fake.Script;
            bool? trackedAgain = null;
            fake.Script = n => {
                if (n == 3) {
                    trackedAgain = mount.Tracking;
                }
                return camera(n);
            };

            await svc.StartFromAsync(PolarAlignStartModes.Here, null, CancellationToken.None).ConfigureAwait(false);
            await fake.WhenLeaseReleasedAsync().WaitAsync(SignalTimeout).ConfigureAwait(false);
            var phi = mount.TruePhiDeg;
            Assert.That(mount.Tracking, Is.False, mount.Describe());
            clock.Advance(PolarAlignService.MaxMeasurementCameraWait - TimeSpan.FromMinutes(1));
            Assert.That(mount.TruePhiDeg, Is.EqualTo(phi).Within(0.01), mount.Describe());
            fake.CameraLost = null;
            var status = await PollStateAsync(svc, 0, "adjusting", "failed").ConfigureAwait(false);

            Assert.That(status.State, Is.EqualTo("adjusting"), ErrorReason(ws) + " " + mount.Describe());
            Assert.That(RaTurns(mount), Has.Length.EqualTo(2), mount.Describe());
            Assert.That(trackedAgain, Is.True, "the photo after the wait is taken with tracking on");
            await svc.StopAsync(null, CancellationToken.None).ConfigureAwait(false);
        }

        // Close to the pole a turn of the RA axis hardly moves the tube on the sky: the axis itself is what counts.
        [TestCase(30.0, 0, TestName = "{m}(RA)")]
        [TestCase(30.0, 1, TestName = "{m}(Dec)")]
        [TestCase(89.9, 0, TestName = "{m}(RA near the pole)")]
        [TestCase(89.4, 0, true, TestName = "{m}(RA near the pole, called J2000)")]
        public async Task A_mount_that_was_moved_while_the_guide_camera_was_gone_is_not_turned(double decDeg, int axis, bool calledJ2000 = false) {
            var clock = ClockFromNow();
            var mount = GemHere(-2.0, decDeg, clock);
            mount.ReadingFrame = calledJ2000 ? ReportedFrame.CalledJ2000 : ReportedFrame.OfDate;
            mount.CanFindHome = false; // near the pole the run starts as from Home
            var fake = FakeThatLosesItsCameraAt(2); // the second point: one turn is made, one is left
            var ws = new WsRecorder();
            using var svc = NewCameraLostGem(fake, mount, ws);

            await svc.StartFromAsync(decDeg > 80.0 ? PolarAlignStartModes.Home : PolarAlignStartModes.Here, null, CancellationToken.None).ConfigureAwait(false);
            await fake.WhenLeaseReleasedAsync().WaitAsync(SignalTimeout).ConfigureAwait(false);
            // Somebody at the rig moves the mount a few degrees and lets go.
            await mount.MoveAxisAsync(axis, -2.0, leaseMs: 5000, CancellationToken.None).ConfigureAwait(false);
            clock.Advance(TimeSpan.FromSeconds(1.5));
            await mount.MoveAxisAsync(axis, 0, leaseMs: null, CancellationToken.None).ConfigureAwait(false);
            var motions = mount.Motions.Count;
            fake.CameraLost = null;
            var status = await PollStateAsync(svc, 0, "adjusting", "failed").ConfigureAwait(false);

            Assert.That((status.State, ErrorReason(ws)), Is.EqualTo(("failed", PolarAlignService.MountMoved)), mount.Describe());
            Assert.That(mount.Motions, Has.Count.EqualTo(motions), "no turn from a place that was not checked. " + mount.Describe());
            mount.AssertEndedStopped(tracking: false);
        }

        // At Home, close to the pole: the poles of J2000 and of date are 0.15 degrees apart, so an hour angle that was converted
        // turns with the sky, or says nothing at all.
        [TestCase(89.9, false, TestName = "{m}(called J2000)")]
        [TestCase(90.0, false, TestName = "{m}(called J2000, at the pole)")]
        [TestCase(90.0, true, TestName = "{m}(converted to J2000, at the pole)")]
        public async Task A_mount_that_reports_J2000_and_stood_still_near_the_pole_is_not_called_moved(double decDeg, bool converted) {
            var clock = ClockFromNow();
            var mount = GemHere(-2.0, decDeg, clock);
            mount.CanFindHome = false;
            mount.ReadingFrame = converted ? ReportedFrame.ConvertedToJ2000 : ReportedFrame.CalledJ2000;
            var fake = FakeThatLosesItsCameraAt(2);
            var ws = new WsRecorder();
            using var svc = NewCameraLostGem(fake, mount, ws);

            await svc.StartFromAsync(PolarAlignStartModes.Home, null, CancellationToken.None).ConfigureAwait(false);
            await fake.WhenLeaseReleasedAsync().WaitAsync(SignalTimeout).ConfigureAwait(false);
            clock.Advance(TimeSpan.FromMinutes(6));
            fake.CameraLost = null;
            await PollStateAsync(svc, 0, "adjusting", "failed").ConfigureAwait(false);

            // The fake has no cone error: at the pole itself its three points are one, and the fit after the turns fails.
            Assert.That(ErrorReason(ws), Is.Not.EqualTo(PolarAlignService.MountMoved), mount.Describe());
            Assert.That(RaTurns(mount), Has.Length.GreaterThanOrEqualTo(2), "the turn that was left is made. " + mount.Describe());
            await svc.StopAsync(null, CancellationToken.None).ConfigureAwait(false);
        }

        [Test]
        public async Task From_here_a_first_point_whose_guide_camera_was_gone_is_checked_against_a_fresh_reading() {
            // The mount stood still while the sky turned: the solve after the wait is over a degree from the reading before it.
            var clock = ClockFromNow();
            var mount = GemHere(-2.0, 30.0, clock);
            mount.PositionUnverifiedReason = MountPoseTrust.StopUnconfirmed;
            var fake = FakeThatLosesItsCameraAt(1);
            var ws = new WsRecorder();
            var store = TenDegreeStore();
            using var check = PoseCheckOn(mount, store);
            using var svc = NewCameraLostGem(fake, mount, ws, poseCheck: check, store: store);

            await svc.StartFromAsync(PolarAlignStartModes.Here, null, CancellationToken.None).ConfigureAwait(false);
            await fake.WhenLeaseReleasedAsync().WaitAsync(SignalTimeout).ConfigureAwait(false);
            clock.Advance(TimeSpan.FromMinutes(6));
            fake.CameraLost = null;
            var status = await PollStateAsync(svc, 0, "adjusting", "failed").ConfigureAwait(false);

            Assert.That(status.State, Is.EqualTo("adjusting"), ErrorReason(ws) + " " + mount.Describe());
            Assert.That(mount.TrustedBySolve, Is.EqualTo(1));
            await svc.StopAsync(null, CancellationToken.None).ConfigureAwait(false);
        }

        // The sky turns 1.75 degrees in 7 minutes: more than the least a first look of 5 degrees must show.
        [Test]
        public async Task A_mount_that_hardly_turned_is_not_taken_for_one_that_did_after_a_wait_for_the_guide_camera() {
            var clock = ClockFromNow();
            var mount = GemHere(-1.0 / 3.0, 30.0, clock);
            mount.RaMotorSign = 0.0; // it takes the command and stands still
            var fake = FakeThatLosesItsCameraAt(2); // the photo of the first look
            var ws = new WsRecorder();
            using var svc = NewCameraLostGem(fake, mount, ws, store: NewStore()); // 30 degree steps

            await svc.StartFromAsync(PolarAlignStartModes.Here, null, CancellationToken.None).ConfigureAwait(false);
            await fake.WhenLeaseReleasedAsync().WaitAsync(SignalTimeout).ConfigureAwait(false);
            clock.Advance(TimeSpan.FromMinutes(7));
            fake.CameraLost = null;
            var status = await PollStateAsync(svc, 0, "adjusting", "failed").ConfigureAwait(false);

            Assert.That((status.State, ErrorReason(ws)), Is.EqualTo(("failed", PolarAlignService.TurnNotAsTold)), mount.Describe());
            Assert.That(RaTurns(mount), Has.Length.EqualTo(1), "one look, and no turn after it. " + mount.Describe());
        }

        [Test]
        public async Task A_guide_camera_that_drops_at_every_photo_of_a_point_ends_the_measurement() {
            var fake = NewFake();
            fake.RefusalMessage = "cannot capture single frame when camera is not connected";
            fake.Script = _ => {
                fake.CameraLost = "not_connected";
                return FakeCaptureOutcome.Refused;
            };
            var ws = new WsRecorder();
            using var svc = NewService(fake, new ScriptedSolver(), ws: ws, store: StoreWith(s => s with { FramesPerPoint = 1 }));
            await svc.StartAsync(null, CancellationToken.None).ConfigureAwait(false);
            for (var drop = 1; drop <= PolarAlignService.MaxPointTries(1); drop++) {
                await fake.WhenLeaseCallsAsync(2 * drop).WaitAsync(SignalTimeout).ConfigureAwait(false);
                fake.CameraLost = null;
            }

            await PollStateAsync(svc, "failed").ConfigureAwait(false);
            Assert.That(ErrorReason(ws), Is.EqualTo(PolarAlignService.GuideCameraLost), "the camera is why, not the sky");
            Assert.That(fake.Captures, Has.Count.EqualTo(PolarAlignService.MaxPointTries(1)));
        }

        [Test]
        public async Task A_run_that_waits_for_the_guide_camera_can_be_stopped() {
            var fake = FakeThatLosesItsCameraAt(1);
            using var svc = NewService(fake, new ScriptedSolver());
            await svc.StartAsync(null, CancellationToken.None).ConfigureAwait(false);
            await fake.WhenLeaseReleasedAsync().WaitAsync(SignalTimeout).ConfigureAwait(false);

            await svc.StopAsync(null, CancellationToken.None).WaitAsync(SignalTimeout).ConfigureAwait(false);

            Assert.That((await svc.GetStatusAsync(CancellationToken.None).ConfigureAwait(false)).State, Is.EqualTo("stopped"));
            Assert.That(fake.Custody.Holder, Is.Null);
        }
    }
}
