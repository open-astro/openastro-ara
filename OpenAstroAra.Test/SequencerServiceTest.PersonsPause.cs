#region "copyright"

/*
    Copyright (c) 2026 - present Open Astro contributors

    This Source Code Form is subject to the terms of the Mozilla Public
    License, v. 2.0. If a copy of the MPL was not distributed with this
    file, You can obtain one at http://mozilla.org/MPL/2.0/.
*/

#endregion "copyright"

using Moq;
using NUnit.Framework;
using OpenAstroAra.Server.Contracts;
using OpenAstroAra.Server.Services;
using System;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Test {

    // #2459 — a daemon pause that comes before the person's own pause has landed.
    public partial class SequencerServiceTest {

        [Test]
        public async Task A_daemon_pause_never_takes_over_a_pause_after_the_frame() {
            var (svc, id, imaging, frame) = ExposingRun(exposureSeconds: 299);
            await svc.StartAsync(id, StartReq, null, CancellationToken.None);
            await WaitForInstructionInFlightAsync(svc, id, 0);
            var capture = await CaptureTokenAsync(imaging);
            await svc.PauseAsync(id, afterFrame: true, null, CancellationToken.None);

            Assert.That(await svc.PauseActiveRunsAsync(CancellationToken.None), Is.Empty, "the daemon gets no run to resume");
            Assert.That(await svc.ResumeRunsAsync([id], bySafety: true, CancellationToken.None), Is.Zero, "and releases none");
            Assert.That(capture.IsCancellationRequested, Is.False, "the exposure in progress is not lost");

            frame.SetResult();
            await WaitForStateAsync(svc, id, SequenceRunState.Paused);
            Assert.That((await svc.GetRunStateAsync(id, CancellationToken.None))!.InstructionsCompleted, Is.EqualTo(1), "the frame was filed before the pause");
            await svc.ResumeAsync(id, new SequenceResumeRequestDto(Recenter: false, Refocus: false), null, CancellationToken.None);
            Assert.That((await WaitForTerminalAsync(svc, id))!.State, Is.EqualTo(SequenceRunState.Completed), "the person's Resume does");
        }

        [Test]
        public async Task A_daemon_pause_still_stops_the_frame_that_a_pause_after_the_frame_waits_for() {
            var (svc, id, imaging, frame) = ExposingRun(exposureSeconds: 299);
            AbortableCapture(imaging, frame);
            await svc.StartAsync(id, StartReq, null, CancellationToken.None);
            await WaitForInstructionInFlightAsync(svc, id, 0);
            var capture = await CaptureTokenAsync(imaging);
            await svc.PauseAsync(id, afterFrame: true, null, CancellationToken.None);

            Assert.That(await svc.PauseActiveRunsAsync(adoptable: true, CancellationToken.None), Is.Empty, "the pause stays the person's");

            Assert.That(capture.IsCancellationRequested, Is.True, "a light without guiding is stopped");
            await WaitForStateAsync(svc, id, SequenceRunState.Paused);
            Assert.That(await svc.PauseActiveRunsAsync(CancellationToken.None), Is.Empty, "no later daemon pause adopts it");
            await svc.AbortAsync(id, null, CancellationToken.None);
            await WaitForTerminalAsync(svc, id);
        }

        // The gate drops that Pause, as before. Its mark must go with it, or no later bad weather would bring the run back.
        [Test]
        public async Task A_pause_that_a_resume_under_way_drops_leaves_the_next_pause_to_the_daemon() {
            SequencerService? svc = null;
            var id = Guid.Empty;
            var telescope = new Mock<ITelescopeService>();
            telescope.Setup(t => t.SetTrackingAsync(true, It.IsAny<CancellationToken>())).Returns(() => svc!.PauseAsync(id, null, CancellationToken.None));
            (svc, id, _) = await TrackingHeldRunAsync(telescope.Object);

            await svc.ResumeAsync(id, null, null, CancellationToken.None);
            telescope.Verify(t => t.SetTrackingAsync(true, It.IsAny<CancellationToken>()), Times.Once);
            Assert.That((await svc.GetRunStateAsync(id, CancellationToken.None))!.State, Is.EqualTo(SequenceRunState.Running), "it went on");

            Assert.That(await svc.PauseActiveRunsAsync(CancellationToken.None), Is.EqualTo(new[] { id }));
            await svc.AbortAsync(id, null, CancellationToken.None);
            await WaitForTerminalAsync(svc, id);
        }

        // A lost camera and then a full disk pause the run: the camera that is back does not free the disk.
        [Test]
        public async Task No_daemon_resume_releases_a_pause_that_only_a_person_ends([Values] bool bySafety) {
            var (svc, id, _) = await LongWaitRunAsync();
            var paused = await svc.PauseActiveRunsAsync(CancellationToken.None);
            svc.LeaveToThePerson(paused, alsoAdoptable: false);
            await WaitForStateAsync(svc, id, SequenceRunState.Paused);

            Assert.That(await svc.ResumeRunsAsync(paused, bySafety, CancellationToken.None), Is.Zero);
            Assert.That((await svc.GetRunStateAsync(id, CancellationToken.None))!.State, Is.EqualTo(SequenceRunState.Paused));

            await svc.ResumeAsync(id, null, null, CancellationToken.None);
            await WaitForStateAsync(svc, id, SequenceRunState.Running);
            await svc.AbortAsync(id, null, CancellationToken.None);
            await WaitForTerminalAsync(svc, id);
        }
    }
}
