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
using OpenAstroAra.Server.Contracts.WsEvents;
using System;
using System.Linq;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Test {

    /// <summary>#1871 — the guider loses the guide camera during a run: the run waits with the mount still, gives the guider its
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
