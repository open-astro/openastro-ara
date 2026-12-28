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
using OpenAstroAra.Astrometry;
using OpenAstroAra.Core.Enums;
using OpenAstroAra.Core.Model;
using OpenAstroAra.Equipment.Equipment.MyTelescope;
using OpenAstroAra.Equipment.Interfaces.Mediator;
using OpenAstroAra.Profile.Interfaces;
using OpenAstroAra.Sequencer.Container;
using OpenAstroAra.Sequencer.Trigger.MeridianFlip;
using OpenAstroAra.Sequencer.Utility;
using System;
using System.Collections.Generic;
using System.Linq;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Test.Sequencer.Trigger.MeridianFlip {

    /// <summary>
    /// #1589 — the flip trigger after a flip that left a guided run with its guider stopped. The run paused
    /// for the user; nothing started guiding again on Resume, so the frames left were exposed unguided and
    /// the run ended "Completed". The trigger now remembers that guiding is owed and brings it back before
    /// the next frame, or the run waits for the user again.
    /// </summary>
    [TestFixture]
    public class MeridianFlipTriggerOwedGuidingTest {

        private static readonly Coordinates Target = new(Angle.ByHours(5), Angle.ByDegree(20), Epoch.J2000);

        // What the flip routine was asked, in order.
        private static readonly string[] GuidingOnly = { "guiding" };
        private static readonly string[] GuidingTwoTimes = { "guiding", "guiding" };
        private static readonly string[] TheFlipThenGuiding = { "flip", "guiding" };
        private static readonly string[] StoppedThenGuiding = { "stop guiding", "guiding" };
        private static readonly string[] OnlyAskedToStop = { "stop guiding" };

        private Mock<ITelescopeMediator> telescope = null!;
        private Mock<IMeridianFlipExecutor> executor = null!;
        private Mock<IMeridianFlipSettings> settings = null!;
        private Mock<IProfileService> profile = null!;
        private TelescopeInfo mount = null!;
        private List<string> lines = null!;
        private List<string> asked = null!;
        private PauseGate gate = null!;
        private SequenceRootContainer root = null!;

        /// <summary>Reports on the calling thread, so a line is on record before the next statement.</summary>
        private sealed class Lines(List<string> lines) : IProgress<ApplicationStatus> {
            public void Report(ApplicationStatus value) {
                if (!string.IsNullOrWhiteSpace(value.Status)) {
                    lines.Add(value.Status);
                }
            }
        }

        /// <summary>A root with no pause gate that records an interrupt.</summary>
        private sealed class RootWithNoGate : SequenceRootContainer {
            public int Interrupts { get; private set; }

            public override Task Interrupt() {
                Interrupts++;
                return Task.CompletedTask;
            }
        }

        [SetUp]
        public void Setup() {
            settings = new Mock<IMeridianFlipSettings>();
            settings.SetupGet(m => m.AutoFlip).Returns(true);
            settings.SetupGet(m => m.UseSideOfPier).Returns(false);
            settings.SetupGet(m => m.MinutesAfterMeridian).Returns(5);
            settings.SetupGet(m => m.MaxMinutesAfterMeridian).Returns(20);
            profile = new Mock<IProfileService>();
            profile.SetupGet(m => m.ActiveProfile.MeridianFlipSettings).Returns(settings.Object);
            // Tracking on the target, twelve minutes before the latest flip time: inside the window.
            mount = Tracking(hoursToFlip: 0.2);
            telescope = new Mock<ITelescopeMediator>();
            telescope.Setup(t => t.GetInfo()).Returns(() => mount);
            telescope.Setup(t => t.GetCurrentPosition()).Returns(Target);
            executor = new Mock<IMeridianFlipExecutor>();
            asked = new List<string>();
            GuidingComesBack(true);
            lines = new List<string>();
            gate = new PauseGate();
            root = new SequenceRootContainer { PauseGate = gate };
        }

        private static TelescopeInfo Tracking(double hoursToFlip) =>
            new() { Connected = true, TrackingEnabled = true, TimeToMeridianFlip = hoursToFlip, Coordinates = Target };

        private static TelescopeInfo Parked() =>
            new() { Connected = true, AtPark = true, TimeToMeridianFlip = 0.2, Coordinates = Target };

        private MeridianFlipTrigger NewTrigger(bool recalibrate = false) =>
            new(profile.Object, telescope.Object, executor.Object) { RecalibrateGuider = recalibrate };

        /// <summary>What the flip routine answers, for a plan that recalibrates and for one that does not.
        /// Every call is on record as <c>flip</c>.</summary>
        private void TheFlip(Func<Task<bool>> answer) {
            executor.Setup(x => x.MeridianFlip(It.IsAny<Coordinates>(), It.IsAny<TimeSpan>(), It.IsAny<IProgress<ApplicationStatus>>(), It.IsAny<CancellationToken>()))
                .Returns(() => { asked.Add("flip"); return answer(); });
            executor.Setup(x => x.MeridianFlip(It.IsAny<Coordinates>(), It.IsAny<TimeSpan>(), true, It.IsAny<IProgress<ApplicationStatus>>(), It.IsAny<CancellationToken>()))
                .Returns(() => { asked.Add("flip"); return answer(); });
        }

        /// <summary>The flip routine fails, leaves the mount as <paramref name="after"/> and says whether it
        /// stopped the guider of a guided run.</summary>
        private void TheFlipFails(TelescopeInfo after, bool guidingLeftStopped) {
            TheFlip(() => {
                mount = after;
                return Task.FromResult(false);
            });
            executor.SetupGet(x => x.GuidingLeftStopped).Returns(guidingLeftStopped);
        }

        /// <summary>What the routine answers when asked to bring guiding back. Every call is on record as
        /// <c>guiding</c>, or <c>guiding (recalibrate)</c> on a plan that recalibrates.</summary>
        private void GuidingComesBack(bool answer) =>
            executor.Setup(x => x.RestoreGuiding(It.IsAny<bool>(), It.IsAny<IProgress<ApplicationStatus>>(), It.IsAny<CancellationToken>(), It.IsAny<Func<bool>?>()))
                .Returns((bool recalibrate, IProgress<ApplicationStatus> _, CancellationToken _, Func<bool>? _) => {
                    asked.Add(recalibrate ? "guiding (recalibrate)" : "guiding");
                    return Task.FromResult(answer);
                });

        // The trigger as the engine runs it: asked, validated, executed.
        private async Task<bool> AskAndRunAsync(MeridianFlipTrigger trigger, CancellationToken token = default) {
            if (!trigger.ShouldTrigger(null, null)) {
                return false;
            }
            await trigger.Run(root, new Lines(lines), token);
            return true;
        }

        /// <summary>A flip that failed on a guided run and parked the mount; the user tapped Resume and the
        /// mount is back on the target, two hours short of the next flip, so no flip is due.</summary>
        private async Task<MeridianFlipTrigger> AfterAFailedFlipTheMountIsBackAsync(bool guided = true, bool recalibrate = false) {
            TheFlipFails(Parked(), guidingLeftStopped: guided);
            var trigger = NewTrigger(recalibrate);
            Assert.That(await AskAndRunAsync(trigger), Is.True, "precondition: the flip was due");
            Assert.That(gate.PendingKind, Is.EqualTo(PauseKind.AwaitingUser), "precondition: the run waits for the user");
            gate.Resume(); // the user's tap
            mount = Tracking(hoursToFlip: 2);
            asked.Clear();
            lines.Clear();
            return trigger;
        }

        /// <summary>A flip that turned the mount but could not bring guiding back; the user tapped Resume.</summary>
        private async Task<MeridianFlipTrigger> AfterGuidingDidNotComeBackAsync() {
            TheFlip(() => throw new GuidingNotRestoredException());
            var trigger = NewTrigger();
            Assert.That(await AskAndRunAsync(trigger), Is.True, "precondition: the flip was due");
            Assert.That(gate.PendingKind, Is.EqualTo(PauseKind.AwaitingUser), "precondition: the run waits for the user");
            gate.Resume();
            asked.Clear();
            lines.Clear();
            return trigger;
        }

        [TestCase(false, "guiding")]
        [TestCase(true, "guiding (recalibrate)")]
        public async Task After_a_failed_flip_on_a_guided_run_guiding_is_brought_back_before_the_next_frame_with_no_second_flip(bool recalibrate, string expected) {
            var trigger = await AfterAFailedFlipTheMountIsBackAsync(recalibrate: recalibrate);

            Assert.That(await AskAndRunAsync(trigger), Is.True, "no flip is due, but guiding is owed");

            Assert.That(asked, Is.EqualTo(new[] { expected }), "guiding was asked for, the plan's way, and the mount was not flipped");
            Assert.That(gate.IsPauseRequested, Is.False, "the run carries on");
            Assert.That(trigger.ShouldTrigger(null, null), Is.False, "and nothing is owed any more");
        }

        [Test]
        public async Task A_failed_flip_on_an_unguided_run_owes_no_guiding() {
            var trigger = await AfterAFailedFlipTheMountIsBackAsync(guided: false);

            Assert.That(await AskAndRunAsync(trigger), Is.False, "nothing to do: no flip is due and the run was not guided");
            Assert.That(asked, Is.Empty, "the guider is left alone");
        }

        [Test]
        public async Task After_guiding_did_not_come_back_a_resume_brings_guiding_back_and_does_not_flip_again() {
            // The mount flipped and the run is still inside the flip window.
            var trigger = await AfterGuidingDidNotComeBackAsync();

            Assert.That(await AskAndRunAsync(trigger), Is.True);

            Assert.That(asked, Is.EqualTo(GuidingOnly), "guiding was asked for, and no second flip");
            Assert.That(gate.IsPauseRequested, Is.False);
            Assert.That(trigger.ShouldTrigger(null, null), Is.False, "nothing is owed any more");
        }

        [Test]
        public async Task Guiding_that_does_not_come_back_holds_the_run_again_until_a_resume_brings_it_back() {
            var trigger = await AfterAFailedFlipTheMountIsBackAsync();
            GuidingComesBack(false);

            Assert.That(await AskAndRunAsync(trigger), Is.True);

            Assert.That(gate.IsPauseRequested, Is.True, "no frame is taken unguided: the run waits for the user again");
            Assert.That(gate.PendingKind, Is.EqualTo(PauseKind.AwaitingUser));
            Assert.That(trigger.Status, Is.EqualTo(SequenceEntityStatus.FINISHED), "the trigger did not fail: a failed trigger lets the frames go on");

            // The next tap: guiding is still owed, and this time it starts.
            gate.Resume();
            GuidingComesBack(true);
            Assert.That(await AskAndRunAsync(trigger), Is.True, "guiding stayed owed");
            Assert.That(asked, Is.EqualTo(GuidingTwoTimes), "one try for each tap, and no flip");
            Assert.That(gate.IsPauseRequested, Is.False);
            Assert.That(trigger.ShouldTrigger(null, null), Is.False);
        }

        [Test]
        public async Task After_guiding_owed_at_a_resume_does_not_start_a_park_while_the_run_waits_holds_the_next_resume_also_with_do_not_resume_guiding() {
            // The alert of that second wait offers "Do not resume guiding", with which the routine answers
            // yes at once. A mount parked while the run waits (the unattended shutdown, the user, the
            // weather reaction) must still take no frame.
            var trigger = await AfterAFailedFlipTheMountIsBackAsync();
            GuidingComesBack(false);
            Assert.That(await AskAndRunAsync(trigger), Is.True);
            Assert.That(gate.PendingKind, Is.EqualTo(PauseKind.AwaitingUser), "precondition: guiding did not start, the run waits");
            Assert.That(trigger.GuidingLostAfterFlip, Is.True, "Resume reads this to hold a mount put to rest while the run waits");
            Assert.That(trigger.FlipOwed, Is.False, "and no flip is owed");

            mount = Parked();
            gate.Resume();
            GuidingComesBack(true); // "Do not resume guiding": nothing is started, the routine says yes
            asked.Clear();
            lines.Clear();

            Assert.That(await AskAndRunAsync(trigger), Is.True);

            Assert.That(gate.PendingKind, Is.EqualTo(PauseKind.AwaitingUser), "no frame on the parked mount: the run waits again");
            Assert.That(lines, Is.EqualTo(new[] { MeridianFlipTrigger.GuidingLostRestLine(Parked()) }), "the Run tab says the mount is parked");
            Assert.That(asked, Is.Empty, "the guider is not asked on a parked mount");

            // Unparked and tracking: the run goes on.
            gate.Resume();
            mount = Tracking(hoursToFlip: 2);
            Assert.That(await AskAndRunAsync(trigger), Is.True);
            Assert.That(asked, Is.EqualTo(GuidingOnly));
            Assert.That(gate.IsPauseRequested, Is.False);
        }

        [Test]
        public async Task With_no_pause_gate_guiding_that_does_not_come_back_stops_the_run() {
            var trigger = await AfterAFailedFlipTheMountIsBackAsync();
            GuidingComesBack(false);
            var standalone = new RootWithNoGate();
            Assert.That(trigger.ShouldTrigger(null, null), Is.True);

            await Assert.ThatAsync(async () => await trigger.Execute(standalone, new Lines(lines), CancellationToken.None),
                Throws.InvalidOperationException);

            Assert.That(standalone.Interrupts, Is.EqualTo(1), "with nothing to pause, the run is stopped: no frame goes on unguided");
        }

        [Test]
        public async Task An_error_while_guiding_is_brought_back_holds_the_run_and_says_why() {
            var trigger = await AfterAFailedFlipTheMountIsBackAsync();
            executor.Setup(x => x.RestoreGuiding(It.IsAny<bool>(), It.IsAny<IProgress<ApplicationStatus>>(), It.IsAny<CancellationToken>(), It.IsAny<Func<bool>?>()))
                .ThrowsAsync(new TimeoutException("The guider did not answer."));

            Assert.That(await AskAndRunAsync(trigger), Is.True);

            Assert.That(gate.PendingKind, Is.EqualTo(PauseKind.AwaitingUser), "the run waits for the user");
            Assert.That(trigger.Status, Is.EqualTo(SequenceEntityStatus.FINISHED), "the trigger did not fail: a failed trigger lets the frames go on");
            Assert.That(lines.Single(), Is.EqualTo("Guiding did not start (The guider did not answer) — check the guider, then press Resume to try again"));
            gate.Resume();
            Assert.That(trigger.ShouldTrigger(null, null), Is.True, "and guiding stays owed");
        }

        [Test]
        public async Task A_stop_while_guiding_is_brought_back_is_passed_on_and_holds_nothing() {
            var trigger = await AfterAFailedFlipTheMountIsBackAsync();
            using var stop = new CancellationTokenSource();
            executor.Setup(x => x.RestoreGuiding(It.IsAny<bool>(), It.IsAny<IProgress<ApplicationStatus>>(), It.IsAny<CancellationToken>(), It.IsAny<Func<bool>?>()))
                .Returns(async (bool _, IProgress<ApplicationStatus> _, CancellationToken token, Func<bool>? _) => {
                    await stop.CancelAsync();
                    token.ThrowIfCancellationRequested();
                    return true;
                });
            Assert.That(trigger.ShouldTrigger(null, null), Is.True);

            await Assert.ThatAsync(async () => await trigger.Execute(root, new Lines(lines), stop.Token), Throws.InstanceOf<OperationCanceledException>());

            Assert.That(gate.IsPauseRequested, Is.False, "a Stop is not a guider failure");
            Assert.That(lines, Is.Empty);
        }

        [Test]
        public async Task A_retried_flip_that_works_brings_guiding_back_after_it() {
            // The first flip was refused after the guider had been stopped, and left the mount tracking
            // inside the window: the flip is tried again, and finds the guider stopped.
            TheFlipFails(Tracking(hoursToFlip: 0.2), guidingLeftStopped: true);
            var trigger = NewTrigger();
            Assert.That(await AskAndRunAsync(trigger), Is.True, "precondition: the flip was due");
            gate.Resume();
            asked.Clear();
            TheFlip(() => Task.FromResult(true));

            Assert.That(await AskAndRunAsync(trigger), Is.True);

            Assert.That(asked, Is.EqualTo(TheFlipThenGuiding), "the flip first, then guiding");
            Assert.That(gate.IsPauseRequested, Is.False);
            Assert.That(trigger.FlipOwed, Is.False);
            mount = Tracking(hoursToFlip: 2);
            Assert.That(trigger.ShouldTrigger(null, null), Is.False, "nothing is owed any more");
        }

        [Test]
        public async Task A_retried_flip_that_fails_again_keeps_guiding_owed() {
            TheFlipFails(Tracking(hoursToFlip: 0.2), guidingLeftStopped: true);
            var trigger = NewTrigger();
            Assert.That(await AskAndRunAsync(trigger), Is.True, "precondition: the flip was due");
            gate.Resume();
            // The second try finds the guider stopped, so that flip did not stop a guided run's guider.
            TheFlipFails(Parked(), guidingLeftStopped: false);
            Assert.That(await AskAndRunAsync(trigger), Is.True, "precondition: the flip was tried again");
            Assert.That(gate.PendingKind, Is.EqualTo(PauseKind.AwaitingUser), "precondition: and failed again");
            gate.Resume();
            asked.Clear();

            // The mount is brought back, with no flip due.
            mount = Tracking(hoursToFlip: 2);
            Assert.That(await AskAndRunAsync(trigger), Is.True, "the first flip's guiding is still owed");

            Assert.That(asked, Is.EqualTo(GuidingOnly));
        }

        // ---- Resume's own go-to back to the target ----

        /// <summary>A flip that failed on a run the flip found unguided, and parked the mount. The user
        /// taps Resume: before its go-to the trigger is asked to stop the guider, and the routine says
        /// whether it found one guiding. Then the mount is back on the target with no flip due.</summary>
        private async Task<MeridianFlipTrigger> AfterResumeMovedTheMountBackAsync(bool aGuiderWasGuiding) {
            TheFlipFails(Parked(), guidingLeftStopped: false);
            executor.Setup(x => x.StopGuidingBeforeMountMove(It.IsAny<CancellationToken>()))
                .Returns(() => { asked.Add("stop guiding"); return Task.FromResult(aGuiderWasGuiding); });
            var trigger = NewTrigger();
            Assert.That(await AskAndRunAsync(trigger), Is.True, "precondition: the flip was due");
            Assert.That(gate.PendingKind, Is.EqualTo(PauseKind.AwaitingUser), "precondition: the run waits for the user");
            asked.Clear();

            await trigger.StopGuidingBeforeMountMove(CancellationToken.None);
            mount = Tracking(hoursToFlip: 2);
            gate.Resume();
            return trigger;
        }

        [Test]
        public async Task A_guider_stopped_for_resumes_go_to_gets_its_guiding_back_also_on_a_run_the_flip_found_unguided() {
            // The user started guiding while the run waited: Ara stopped it for its own move, so Ara owes it.
            var trigger = await AfterResumeMovedTheMountBackAsync(aGuiderWasGuiding: true);

            Assert.That(await AskAndRunAsync(trigger), Is.True, "no flip is due, but guiding is owed");

            Assert.That(asked, Is.EqualTo(StoppedThenGuiding), "stopped before the move, brought back after it");
            Assert.That(trigger.ShouldTrigger(null, null), Is.False, "and nothing is owed any more");
        }

        [Test]
        public async Task A_guider_that_was_not_guiding_before_resumes_go_to_is_owed_nothing() {
            var trigger = await AfterResumeMovedTheMountBackAsync(aGuiderWasGuiding: false);

            Assert.That(await AskAndRunAsync(trigger), Is.False, "nothing to do: no flip is due and nobody was guiding");

            Assert.That(asked, Is.EqualTo(OnlyAskedToStop), "the routine was asked, found no guiding, and no start follows");
        }

        [Test]
        public async Task A_new_parent_forgets_the_owed_guiding() {
            // A trigger moved to another target starts with no memory of the first target's failure.
            var trigger = await AfterAFailedFlipTheMountIsBackAsync();
            Assert.That(trigger.ShouldTrigger(null, null), Is.True, "precondition: guiding is owed");

            trigger.AttachNewParent(new SequentialContainer());

            Assert.That(trigger.ShouldTrigger(null, null), Is.False);
        }

        [Test]
        public async Task A_clone_starts_with_no_guiding_owed() {
            var trigger = await AfterAFailedFlipTheMountIsBackAsync();
            Assert.That(trigger.ShouldTrigger(null, null), Is.True, "precondition: guiding is owed");

            var clone = (MeridianFlipTrigger)trigger.Clone();

            Assert.That(clone.ShouldTrigger(null, null), Is.False);
        }

        [Test]
        public async Task With_guiding_owed_a_disconnected_mount_does_not_fail_the_trigger_and_the_run_is_held() {
            // A trigger that fails its validation is skipped, and the frames would go on unguided. After a
            // failed flip whose mount is back in use only guiding is owed (after a flip whose guiding did not
            // come back, the trigger also holds the run for a mount at rest: MeridianFlipTriggerOwedFlipTest).
            var trigger = await AfterAFailedFlipTheMountIsBackAsync();
            Assert.That(trigger.ShouldTrigger(null, null), Is.True, "precondition: guiding is owed");
            Assert.That(trigger.FlipOwed, Is.False, "precondition: the mount was found back in use, so only guiding is owed");
            mount = new TelescopeInfo { Connected = false, TimeToMeridianFlip = double.NaN };
            GuidingComesBack(false); // the routine does not ask the guider with no mount, and says so

            Assert.That(await AskAndRunAsync(trigger), Is.True);

            Assert.That(trigger.Status, Is.EqualTo(SequenceEntityStatus.FINISHED));
            Assert.That(asked, Is.EqualTo(GuidingOnly));
            Assert.That(gate.PendingKind, Is.EqualTo(PauseKind.AwaitingUser), "the run waits for the user again");
        }
    }
}
