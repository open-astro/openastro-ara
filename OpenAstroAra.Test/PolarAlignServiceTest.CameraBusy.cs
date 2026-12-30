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
using OpenAstroAra.Equipment.Equipment.MyGuider.PHD2;
using OpenAstroAra.Server.Contracts;
using OpenAstroAra.Server.Contracts.WsEvents;
using OpenAstroAra.Server.Services;
using System;
using System.Linq;
using System.Text.Json;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Test {

    /// <summary>#2440 — the guider refuses a frame while it takes another picture, for example Ara's check of a dropped
    /// guide camera: the run waits for the camera, for a limited time, and that uses up no try.</summary>
    public partial class PolarAlignServiceTest {

        // One photo a point: photos 1 to 3 are the points, photo 4 is the live loop's first.
        private static InMemoryProfileStore OneFrameStore() => StoreWith(s => s with { FramesPerPoint = 1 });

        private static JsonElement LastError(WsRecorder ws) => ws.Events.Last(e => e.Type == WsEventCatalog.PolarAlignError).Payload;

        private static void AssertCameraIsToBlame(WsRecorder ws, string why) {
            var error = LastError(ws);
            Assert.That(error.GetProperty("reason").GetString(), Is.EqualTo("capture_rejected"));
            Assert.That(error.GetProperty("message").GetString(), Does.Contain(why)
                .And.Not.Contain("cloud").And.Not.Contain("dew").And.Not.Contain("focus"));
        }

        private static Task WhenFrameSolvedAsync(WsRecorder ws, string frameId) =>
            ws.WhenAsync(events => events.Any(e => e.Type == WsEventCatalog.PolarAlignFrameComplete
                && e.Payload.GetProperty("frame_id").GetString() == frameId && e.Payload.GetProperty("solved").GetBoolean())).WaitAsync(SignalTimeout);

        // Three photos a point; the first set of seed-a is scattered, so photos 4 to 6 are its retake and photo 13 is the live loop's first.
        [TestCase(1, PolarAlignLoopModes.Loop, TestName = "{m}(first photo of a point)")]
        [TestCase(8, PolarAlignLoopModes.Loop, TestName = "{m}(inside a point)")]
        [TestCase(4, PolarAlignLoopModes.Loop, TestName = "{m}(retake of a point)")]
        [TestCase(13, PolarAlignLoopModes.Loop, TestName = "{m}(live loop)")]
        [TestCase(13, PolarAlignLoopModes.SingleFrame, TestName = "{m}(single frame)")]
        public async Task A_photo_asked_for_while_the_check_frame_runs_waits_for_the_guide_camera_and_uses_up_no_try(int photo, string loopMode) {
            var refusals = 2 * PolarAlignService.MaxPointTries(3);
            var fake = NewFake();
            fake.Script = n => n >= photo && n < photo + refusals ? FakeCaptureOutcome.Busy : FakeCaptureOutcome.Saved;
            var solver = new OffsetFrameSolver { DecOffsetArcsec = { ["seed-a-3"] = 10.0 } };
            var ws = new WsRecorder();
            using var svc = NewService(fake, solver, NewPoleMount(), ws, store: StoreWith(s => s with { FramesPerPoint = 3, LoopMode = loopMode }));

            await svc.StartAsync(null, CancellationToken.None).ConfigureAwait(false);
            var status = await PollStateAsync(svc, "adjusting", "failed").ConfigureAwait(false);
            Assert.That(status.State, Is.EqualTo("adjusting"), ErrorReason(ws));
            if (loopMode == PolarAlignLoopModes.SingleFrame) {
                await svc.RequestCaptureAsync(null, CancellationToken.None).ConfigureAwait(false);
            }
            await WhenFrameSolvedAsync(ws, "live-1").ConfigureAwait(false);
            await svc.StopAsync(null, CancellationToken.None).ConfigureAwait(false);

            Assert.That((solver.Count("seed-a"), solver.Count("seed-b"), solver.Count("seed-c")), Is.EqualTo((6, 3, 3)), "each point has its photos, and no more");
            Assert.That(ws.Events.Where(e => e.Type == WsEventCatalog.PolarAlignFrameComplete).Select(e => e.Payload.GetProperty("solved").GetBoolean()),
                Has.None.False, "a refusal is no failed photo");
            Assert.That(ws.Events.Where(e => e.Type == WsEventCatalog.PolarAlignFrameStarted).Select(e => e.Payload.GetProperty("frame_id").GetString()),
                Is.Unique, "each photo is announced once");
        }

        [TestCase(1, TestName = "{m}(no photo of the point yet)")]
        [TestCase(2, TestName = "{m}(after a photo of the point)")]
        public async Task A_guide_camera_that_stays_busy_ends_a_measurement_and_the_message_says_so(int photo) {
            var fake = NewFake();
            fake.Script = n => n >= photo ? FakeCaptureOutcome.Busy : FakeCaptureOutcome.Saved;
            var ws = new WsRecorder();
            using var svc = NewService(fake, new OffsetFrameSolver(), NewPoleMount(), ws, store: StoreWith(s => s with { FramesPerPoint = 3 }));

            await svc.StartAsync(null, CancellationToken.None).ConfigureAwait(false);
            await PollStateAsync(svc, "failed").ConfigureAwait(false);

            AssertCameraIsToBlame(ws, "guide camera was busy");
            Assert.That(fake.Custody.Holder, Is.Null);
        }

        // On the mount's clock one photo is asked for during the whole limit. The next ones are asked for once each, until the
        // guider takes one: then the limit counts afresh.
        [Test]
        public async Task A_live_loop_whose_guide_camera_stays_busy_pauses_and_goes_on_by_itself() {
            var fake = NewFake();
            var free = false;
            fake.Script = n => n <= 3 || Volatile.Read(ref free) ? FakeCaptureOutcome.Saved : FakeCaptureOutcome.Busy;
            var ws = new WsRecorder();
            using var svc = NewService(fake, new OffsetFrameSolver(), NewPoleMount(), ws, store: OneFrameStore());
            svc.PausedRetryDelay = TimeSpan.FromMilliseconds(10);

            await svc.StartAsync(null, CancellationToken.None).ConfigureAwait(false);
            await WaitForEventAsync(ws, WsEventCatalog.PolarAlignPaused).ConfigureAwait(false);
            var asked = fake.Captures.Count - 3;
            Volatile.Write(ref free, true);
            await ws.WhenAsync(events => events.Any(e => e.Type == WsEventCatalog.PolarAlignFrameComplete && e.Payload.GetProperty("solved").GetBoolean()
                && e.Payload.GetProperty("frame_id").GetString()!.StartsWith("live-", StringComparison.Ordinal))).WaitAsync(SignalTimeout).ConfigureAwait(false);
            await svc.StopAsync(null, CancellationToken.None).ConfigureAwait(false);

            Assert.That(ws.Count(WsEventCatalog.PolarAlignError), Is.Zero);
            var looks = (int)(PolarAlignService.MaxCameraBusyWait / GuideCameraLoss.Poll);
            Assert.That(asked, Is.InRange(looks, looks + 100), "only the first photo waits for the limit");
        }

        // Each photo waits 25 s on the mount's clock: three points are over the limit together, a live photo is not.
        [Test]
        public async Task The_waits_of_one_measurement_count_together_and_each_live_photo_has_its_own([Values] bool live) {
            const int refusals = 100;
            var fake = NewFake();
            var photos = 0;
            var refused = 0;
            fake.Script = _ => {
                if ((live ? photos >= 3 : photos < 3) && refused < refusals) {
                    refused++;
                    return FakeCaptureOutcome.Busy;
                }
                refused = 0;
                photos++;
                return FakeCaptureOutcome.Saved;
            };
            var ws = new WsRecorder();
            using var svc = NewService(fake, new OffsetFrameSolver(), NewPoleMount(), ws, store: OneFrameStore());

            await svc.StartAsync(null, CancellationToken.None).ConfigureAwait(false);

            if (live) {
                await WhenFrameSolvedAsync(ws, "live-4").ConfigureAwait(false);
                await svc.StopAsync(null, CancellationToken.None).ConfigureAwait(false);
            } else {
                await PollStateAsync(svc, "adjusting", "failed").ConfigureAwait(false);
                Assert.That((ErrorReason(ws), photos), Is.EqualTo(("capture_rejected", 2)), "the third point was over the limit");
            }
        }

        [Test]
        public async Task A_Stop_ends_the_wait_for_a_busy_guide_camera_at_once() {
            var mount = NewPoleMount();
            var clock = BenchClockOf(mount);
            var fake = NewFake();
            var refused = new TaskCompletionSource<Task>(TaskCreationOptions.RunContinuationsAsynchronously);
            fake.Script = _ => {
                clock.AutoAdvance = false; // the wait lasts until this test ends it
                refused.TrySetResult(clock.TimerSet.Task);
                return FakeCaptureOutcome.Busy;
            };
            using var svc = NewService(fake, new OffsetFrameSolver(), mount, store: OneFrameStore());
            await svc.StartAsync(null, CancellationToken.None).ConfigureAwait(false);
            var waits = await refused.Task.WaitAsync(SignalTimeout).ConfigureAwait(false);
            await waits.WaitAsync(SignalTimeout).ConfigureAwait(false);

            await svc.StopAsync(null, CancellationToken.None).WaitAsync(SignalTimeout).ConfigureAwait(false);

            Assert.That((await svc.GetStatusAsync(CancellationToken.None).ConfigureAwait(false)).State, Is.EqualTo("stopped"));
            Assert.That(clock.PendingTimers, Is.Zero, "the Stop itself ended the wait: this clock stands still");
            Assert.That(fake.Captures, Has.Count.EqualTo(1), "nothing was asked for after the Stop");
            Assert.That(fake.Custody.Holder, Is.Null);
        }

        [Test]
        public async Task A_guide_camera_that_is_lost_while_it_is_busy_is_waited_for_as_a_lost_one() {
            var fake = NewFake();
            fake.Script = n => {
                if (n == 2) {
                    fake.CameraLost = "no_pictures";
                }
                return fake.CameraLost is null ? FakeCaptureOutcome.Saved : FakeCaptureOutcome.Busy;
            };
            var ws = new WsRecorder();
            using var svc = NewService(fake, new OffsetFrameSolver(), NewPoleMount(), ws, store: OneFrameStore());

            await svc.StartAsync(null, CancellationToken.None).ConfigureAwait(false);
            await fake.WhenLeaseReleasedAsync().WaitAsync(SignalTimeout).ConfigureAwait(false); // the guider can look for its camera
            Assert.That(ws.Count(WsEventCatalog.PolarAlignError), Is.Zero);
            fake.CameraLost = null;

            var status = await PollStateAsync(svc, "adjusting", "failed").ConfigureAwait(false);
            Assert.That(status.State, Is.EqualTo("adjusting"), ErrorReason(ws));
            await svc.StopAsync(null, CancellationToken.None).ConfigureAwait(false);
        }

        // The picture before ends at three moments: while the run waits, and between the ask that is accepted and its answer.
        [TestCase(2, null, TestName = "{m}(another picture ends during the wait)")]
        [TestCase(4, null, TestName = "{m}(the check frame ends at the accepted ask)")]
        [TestCase(2, "frame_1.fits", TestName = "{m}(a photo the run gave up on ends during the wait)")]
        [TestCase(4, "frame_1.fits", TestName = "{m}(a photo the run gave up on ends at the accepted ask)")]
        public async Task The_picture_the_guider_was_busy_with_is_not_taken_for_the_photo_asked_for(int endsAtAsk, string? gaveUpOn) {
            var fake = NewFake();
            fake.Script = n => {
                if (n == 1 && gaveUpOn is not null) {
                    return FakeCaptureOutcome.NeverCompletes;
                }
                if (n == endsAtAsk) {
                    // Ara's check frame is not saved, so it has no file name; during the wait it can be any picture.
                    var file = gaveUpOn ?? (endsAtAsk == 4 ? null : "another.fits");
                    fake.RaiseFrameComplete(new SingleFrameCompleteEventArgs(true, null, file, file));
                }
                return n < 4 ? FakeCaptureOutcome.Busy : FakeCaptureOutcome.Saved;
            };
            var fetcher = new FakeFrameFetcher();
            var ws = new WsRecorder();
            using var svc = NewService(fake, new OffsetFrameSolver(), NewPoleMount(), ws, store: OneFrameStore(), fetcher: fetcher);
            svc.CaptureCompleteTimeout = TimeSpan.FromMilliseconds(300);

            await svc.StartAsync(null, CancellationToken.None).ConfigureAwait(false);
            await PollStateAsync(svc, "adjusting", "failed").ConfigureAwait(false);
            await svc.StopAsync(null, CancellationToken.None).ConfigureAwait(false);

            Assert.That(fetcher.Fetched.First().Filename, Is.EqualTo("frame_4.fits"));
            Assert.That(ws.Events.Count(e => e.Type == WsEventCatalog.PolarAlignFrameComplete && !e.Payload.GetProperty("solved").GetBoolean()),
                Is.EqualTo(gaveUpOn is null ? 0 : 1), "only the photo that never came counts as failed");
        }

        // Photo 1 solves and then every one is refused; or one photo of each set solves (1 and 7) and the others are refused.
        [TestCase(0, TestName = "{m}(no photo in the second set)")]
        [TestCase(7, TestName = "{m}(one photo in the second set)")]
        public async Task A_point_with_too_few_photos_from_the_camera_says_why_and_not_cloud_or_dew(int secondSolve) {
            var fake = NewFake();
            fake.RefusalMessage = "cannot capture single frame when camera is not connected";
            fake.Script = n => n == 1 || n == secondSolve ? FakeCaptureOutcome.Saved : FakeCaptureOutcome.Refused;
            var ws = new WsRecorder();
            using var svc = NewService(fake, new OffsetFrameSolver(), NewPoleMount(), ws, store: StoreWith(s => s with { FramesPerPoint = 3 }));

            await svc.StartAsync(null, CancellationToken.None).ConfigureAwait(false);
            await PollStateAsync(svc, "failed").ConfigureAwait(false);

            AssertCameraIsToBlame(ws, "camera is not connected");
        }

        // Photos 4 to 9 are the retake of a scattered point. The busy camera uses up the whole limit there.
        [TestCase(false, 4)]
        [TestCase(true, 4)]
        [TestCase(true, 5)]
        public async Task A_refused_retake_of_a_scattered_point_keeps_the_first_set(bool busy, int from) {
            var fake = NewFake();
            var ws = new WsRecorder();
            bool InSeedA() => ws.Events.Last(e => e.Type == WsEventCatalog.PolarAlignFrameStarted).Payload.GetProperty("frame_id").GetString()!
                .StartsWith("seed-a", StringComparison.Ordinal);
            fake.Script = n => n < from || !InSeedA() ? FakeCaptureOutcome.Saved : busy ? FakeCaptureOutcome.Busy : FakeCaptureOutcome.Refused;
            var solver = new OffsetFrameSolver { DecOffsetArcsec = { ["seed-a-3"] = 10.0 } };
            using var svc = NewService(fake, solver, NewPoleMount(), ws, store: StoreWith(s => s with { FramesPerPoint = 3 }));

            await svc.StartAsync(null, CancellationToken.None).ConfigureAwait(false);
            var status = await PollStateAsync(svc, "adjusting", "failed").ConfigureAwait(false);
            await svc.StopAsync(null, CancellationToken.None).ConfigureAwait(false);

            Assert.That((status.State, status.MeasurementNoisy), Is.EqualTo(("adjusting", true)), ErrorReason(ws));
        }
    }
}