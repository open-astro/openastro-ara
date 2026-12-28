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
using OpenAstroAra.Core.Model;
using OpenAstroAra.Equipment.Interfaces.Mediator;
using OpenAstroAra.Equipment.Equipment.MyGuider;
using OpenAstroAra.Sequencer.Container;
using OpenAstroAra.Sequencer.SequenceItem.Guider;
using OpenAstroAra.Sequencer.Utility;
using System;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Test {

    /// <summary>
    /// Start Guiding on a rig with a guider: a refusal parks the run awaiting the user instead of letting
    /// the night run unguided (2026-10-03), and Resume tries again.
    /// </summary>
    [TestFixture]
    public class StartGuidingPauseTest {
        private static readonly IProgress<ApplicationStatus> NoProgress = new Progress<ApplicationStatus>();

        /// <summary>Reports on the caller's thread: <see cref="Progress{T}"/> posts to the thread pool,
        /// and a short delay is a race under parallel fixtures (#1265).</summary>
        private sealed class SyncProgress(Action<ApplicationStatus> report) : IProgress<ApplicationStatus> {
            public void Report(ApplicationStatus value) => report(value);
        }

        private static Mock<IGuiderMediator> Guider() {
            var guider = new Mock<IGuiderMediator> { CallBase = true }; // the run's Start Guiding calls StartGuidingOnThisPierSide, whose default calls StartGuiding
            // Validate() (run on attach) reads the guider's info; a connected guider validates clean.
            guider.Setup(g => g.GetInfo()).Returns(new GuiderInfo { Connected = true, CanClearCalibration = true });
            return guider;
        }

        private static (StartGuiding Item, PauseGate Gate) Rig(IGuiderMediator guider) {
            var gate = new PauseGate();
            var root = new SequenceRootContainer { PauseGate = gate };
            var item = new StartGuiding(guider);
            item.AttachNewParent(root);
            return (item, gate);
        }

        [Test]
        public async Task Guiding_that_starts_first_time_does_not_pause() {
            var guider = Guider();
            guider.Setup(g => g.StartGuiding(false, It.IsAny<IProgress<ApplicationStatus>>(), It.IsAny<CancellationToken>())).ReturnsAsync(true);
            var (item, gate) = Rig(guider.Object);

            await item.Execute(NoProgress, CancellationToken.None);

            Assert.That(gate.IsPauseRequested, Is.False);
            guider.Verify(g => g.StartGuiding(false, It.IsAny<IProgress<ApplicationStatus>>(), It.IsAny<CancellationToken>()), Times.Once);
        }

        [Test]
        public async Task A_runs_start_goes_through_the_pier_side_check() {
            // #1589 field report: a calibration from the other side of the pier is never reused by a run.
            var guider = Guider();
            guider.Setup(g => g.StartGuidingOnThisPierSide(false, It.IsAny<IProgress<ApplicationStatus>>(), It.IsAny<CancellationToken>())).ReturnsAsync(true);
            // A plain start would work too, so a run that skips the check fails the Verify below instead of pausing.
            guider.Setup(g => g.StartGuiding(It.IsAny<bool>(), It.IsAny<IProgress<ApplicationStatus>>(), It.IsAny<CancellationToken>())).ReturnsAsync(true);
            var (item, gate) = Rig(guider.Object);

            await item.Execute(NoProgress, CancellationToken.None);

            Assert.That(gate.IsPauseRequested, Is.False);
            guider.Verify(g => g.StartGuidingOnThisPierSide(false, It.IsAny<IProgress<ApplicationStatus>>(), It.IsAny<CancellationToken>()), Times.Once);
            guider.Verify(g => g.StartGuiding(It.IsAny<bool>(), It.IsAny<IProgress<ApplicationStatus>>(), It.IsAny<CancellationToken>()), Times.Never);
        }

        [Test]
        public async Task A_refused_start_parks_the_run_and_resume_tries_again() {
            var guider = Guider();
            var calls = 0;
            guider.Setup(g => g.StartGuiding(false, It.IsAny<IProgress<ApplicationStatus>>(), It.IsAny<CancellationToken>()))
                .ReturnsAsync(() => ++calls >= 3);
            var (item, gate) = Rig(guider.Object);
            string? status = null;
            var progress = new SyncProgress(s => status = s.Status);

            var execute = item.Execute(progress, CancellationToken.None);
            await Task.Delay(50);
            Assert.That(execute.IsCompleted, Is.False, "parked inside the pause, not failed");
            Assert.That(gate.IsPauseRequested, Is.True);
            Assert.That(gate.PendingKind, Is.EqualTo(PauseKind.AwaitingUser));
            Assert.That(calls, Is.EqualTo(2), "one retry before the pause");

            gate.Resume();
            await execute.WaitAsync(TimeSpan.FromSeconds(5));

            Assert.That(calls, Is.EqualTo(3), "Resume retried and the third attempt guided");
            Assert.That(gate.IsPauseRequested, Is.False);
            Assert.That(status, Does.Contain("Guiding did not start"));
        }

        [Test]
        public async Task A_guider_exception_is_a_pause_too_with_its_message() {
            var guider = Guider();
            var calls = 0;
            guider.Setup(g => g.StartGuiding(false, It.IsAny<IProgress<ApplicationStatus>>(), It.IsAny<CancellationToken>()))
                .Returns(() => ++calls <= 2 ? throw new InvalidOperationException("polar-alignment session in progress") : Task.FromResult(true));
            var (item, gate) = Rig(guider.Object);
            string? status = null;
            var progress = new SyncProgress(s => status = s.Status);

            var execute = item.Execute(progress, CancellationToken.None);
            await Task.Delay(50);
            Assert.That(gate.IsPauseRequested, Is.True);
            Assert.That(status, Does.Contain("polar-alignment session in progress"));

            gate.Resume();
            await execute.WaitAsync(TimeSpan.FromSeconds(5));
            Assert.That(calls, Is.EqualTo(3));
        }

        [TestCase("the guider found no guide star.", "the guider found no guide star")]
        [TestCase("RA Calibration Failed: star did not move enough", "the calibration failed: the guide star did not move enough in RA")]
        [TestCase(null, "the guider did not start guiding")]
        public async Task A_paused_run_says_why_the_old_calibration_was_not_used(string? guidersReason, string plain) {
            // #2360 — the start fails instead of guiding on a calibration that is wrong.
            var guider = Guider();
            guider.Setup(g => g.StartGuidingCalibratedTonight(It.IsAny<IProgress<ApplicationStatus>>(), It.IsAny<CancellationToken>())).ReturnsAsync(false);
            guider.SetupGet(g => g.LastStartError).Returns(guidersReason);
            guider.SetupGet(g => g.WhyCalibrationNoLongerFits).Returns("the rotator turned");
            var (item, gate) = Rig(guider.Object);
            item.CalibrateEachNight = true;
            string? status = null;
            using var stop = new CancellationTokenSource();

            var execute = item.Execute(new SyncProgress(s => status = s.Status), stop.Token);
            Assert.That(() => gate.IsPauseRequested, Is.True.After(5000, 10));

            Assert.That(gate.PendingKind, Is.EqualTo(PauseKind.AwaitingUser));
            Assert.That(status, Is.EqualTo($"Guiding did not start ({plain}; the old calibration no longer fits, because the rotator turned) "
                + "— check the guider, then press Resume to try again"));
            guider.Verify(g => g.StartGuidingCalibratedTonight(It.IsAny<IProgress<ApplicationStatus>>(), It.IsAny<CancellationToken>()), Times.Exactly(2),
                "one retry back to back, then the pause: no loop of calibrations");
            await stop.CancelAsync();
            await Assert.ThatAsync(() => execute, Throws.InstanceOf<OperationCanceledException>());
        }

        [Test]
        public async Task A_first_refusal_is_retried_once_before_the_run_pauses() {
            // #1875 — a start the guider refuses once (equipment still connecting) must not pause the run.
            var guider = Guider();
            var calls = 0;
            guider.Setup(g => g.StartGuiding(false, It.IsAny<IProgress<ApplicationStatus>>(), It.IsAny<CancellationToken>()))
                .ReturnsAsync(() => ++calls >= 2);
            var (item, gate) = Rig(guider.Object);

            await item.Execute(NoProgress, CancellationToken.None).WaitAsync(TimeSpan.FromSeconds(5));

            Assert.That(calls, Is.EqualTo(2));
            Assert.That(gate.IsPauseRequested, Is.False, "the retry guided, so no pause");
        }

        [Test]
        public async Task The_pause_reason_for_unconnected_equipment_is_plain() {
            // #1875 — a guider that throws (a refused start's LastStartError takes the same path): its "all equipment must be connected first" is not a sentence for a person at the rig.
            var guider = Guider();
            guider.Setup(g => g.StartGuiding(false, It.IsAny<IProgress<ApplicationStatus>>(), It.IsAny<CancellationToken>()))
                .Throws(new InvalidOperationException("all equipment must be connected first"));
            var (item, gate) = Rig(guider.Object);
            string? status = null;
            var progress = new SyncProgress(s => status = s.Status);

            var execute = item.Execute(progress, CancellationToken.None);
            await Task.Delay(50);

            Assert.That(gate.IsPauseRequested, Is.True);
            Assert.That(status, Does.Contain("the guider's camera or mount is not connected"));
            Assert.That(status, Does.Not.Contain("all equipment must be connected first"));
            guider.Setup(g => g.StartGuiding(false, It.IsAny<IProgress<ApplicationStatus>>(), It.IsAny<CancellationToken>())).ReturnsAsync(true);
            gate.Resume();
            await execute.WaitAsync(TimeSpan.FromSeconds(5));
        }

        [TestCase("RA Calibration Failed: star did not move enough", "the calibration failed: the guide star did not move enough in RA")]
        [TestCase("DEC Calibration Failed: star did not move enough", "the calibration failed: the guide star did not move enough in Dec")]
        [TestCase("Backlash Clearing Failed: star did not move enough", "the calibration failed: the guide star did not move enough in Dec")]
        public async Task A_calibration_that_failed_pauses_the_run_at_once_with_the_reason(string guiderSays, string told) {
            // Rig night 2026-12-15: 203 s of calibration, 301 s of silence, and then a second try.
            var guider = Guider();
            var calls = 0;
            guider.Setup(g => g.StartGuiding(false, It.IsAny<IProgress<ApplicationStatus>>(), It.IsAny<CancellationToken>()))
                .ReturnsAsync(() => ++calls >= 2);
            guider.SetupGet(g => g.LastStartError).Returns(guiderSays);
            guider.SetupGet(g => g.LastStartEndedForGood).Returns(true);
            var (item, gate) = Rig(guider.Object);
            string? status = null;

            var execute = item.Execute(new SyncProgress(s => status = s.Status), CancellationToken.None);
            await Task.Delay(50);

            Assert.That(gate.IsPauseRequested, Is.True);
            Assert.That(calls, Is.EqualTo(1));
            Assert.That(status, Does.Contain(told));
            gate.Resume();
            await execute.WaitAsync(TimeSpan.FromSeconds(5));
            Assert.That(calls, Is.EqualTo(2), "Resume tries again");
        }

        // #2067 — a start that a pause or a stop ended may answer false. The person's own pause stays an ordinary one.
        [Test]
        public async Task A_start_that_answers_false_after_the_pause_ended_it_does_not_wait_for_the_user() {
            var guider = Guider();
            using var paused = new CancellationTokenSource();
            var calls = 0;
            guider.Setup(g => g.StartGuiding(false, It.IsAny<IProgress<ApplicationStatus>>(), It.IsAny<CancellationToken>()))
                .ReturnsAsync(() => { calls++; paused.Cancel(); return false; });
            var (item, gate) = Rig(guider.Object);

            await Assert.CatchAsync<OperationCanceledException>(() => item.Execute(NoProgress, paused.Token).WaitAsync(TimeSpan.FromSeconds(5)));

            Assert.That((calls, gate.IsPauseRequested), Is.EqualTo((1, false)));
        }

        [Test]
        public async Task An_abort_during_the_pause_propagates() {
            var guider = Guider();
            guider.Setup(g => g.StartGuiding(false, It.IsAny<IProgress<ApplicationStatus>>(), It.IsAny<CancellationToken>())).ReturnsAsync(false);
            var (item, gate) = Rig(guider.Object);
            using var cts = new CancellationTokenSource();

            var execute = item.Execute(NoProgress, cts.Token);
            await Task.Delay(50);
            Assert.That(gate.IsPauseRequested, Is.True);
            await cts.CancelAsync();

            await Assert.CatchAsync<OperationCanceledException>(() => execute.WaitAsync(TimeSpan.FromSeconds(5)));
        }

        [Test]
        public async Task A_step_that_calibrates_each_night_asks_for_tonights_calibration() {
            // #1716
            var guider = Guider();
            guider.Setup(g => g.StartGuidingCalibratedTonight(It.IsAny<IProgress<ApplicationStatus>>(), It.IsAny<CancellationToken>())).ReturnsAsync(true);
            var item = new StartGuiding(guider.Object) { CalibrateEachNight = true };

            await item.Execute(NoProgress, CancellationToken.None);

            guider.Verify(g => g.StartGuidingCalibratedTonight(It.IsAny<IProgress<ApplicationStatus>>(), It.IsAny<CancellationToken>()), Times.Once);
            guider.Verify(g => g.StartGuiding(It.IsAny<bool>(), It.IsAny<IProgress<ApplicationStatus>>(), It.IsAny<CancellationToken>()), Times.Never);
            Assert.That(((StartGuiding)item.Clone()).CalibrateEachNight, Is.True);
        }

        [Test]
        public async Task Without_a_pause_gate_a_refused_start_fails_the_instruction() {
            var guider = Guider();
            guider.Setup(g => g.StartGuiding(false, It.IsAny<IProgress<ApplicationStatus>>(), It.IsAny<CancellationToken>())).ReturnsAsync(false);
            var item = new StartGuiding(guider.Object);

            await Assert.ThrowsAsync<SequenceEntityFailedException>(() => item.Execute(NoProgress, CancellationToken.None));
        }
    }
}
