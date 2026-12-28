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
using OpenAstroAra.Sequencer.Interfaces;
using OpenAstroAra.Sequencer.Trigger.MeridianFlip;
using OpenAstroAra.Sequencer.Utility;
using System;
using System.Collections.Generic;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Test.Sequencer.Trigger.MeridianFlip {

    /// <summary>
    /// #1589 — the flip trigger after a failed flip. NINA's trigger skips a parked or untracked mount;
    /// Ara's failed flip leaves the mount exactly there (its safe rest) with the run waiting for the user,
    /// so until the mount is found connected, unparked and tracking again the trigger holds the run
    /// instead of skipping, and the frames do not go on.
    /// </summary>
    [TestFixture]
    public class MeridianFlipTriggerOwedFlipTest {

        private static readonly Coordinates Target = new(Angle.ByHours(5), Angle.ByDegree(20), Epoch.J2000);

        private Mock<ITelescopeMediator> telescope = null!;
        private Mock<IMeridianFlipExecutor> executor = null!;
        private Mock<IMeridianFlipSettings> settings = null!;
        private Mock<IProfileService> profile = null!;
        private TelescopeInfo mount = null!;
        private List<string> lines = null!;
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
            lines = new List<string>();
            gate = new PauseGate();
            root = new SequenceRootContainer { PauseGate = gate };
        }

        private static TelescopeInfo Tracking(double hoursToFlip) =>
            new() { Connected = true, TrackingEnabled = true, TimeToMeridianFlip = hoursToFlip, Coordinates = Target };

        private static TelescopeInfo Parked() =>
            new() { Connected = true, AtPark = true, TimeToMeridianFlip = 0.2, Coordinates = Target };

        private MeridianFlipTrigger NewTrigger() => new(profile.Object, telescope.Object, executor.Object);

        /// <summary>The flip routine fails and leaves the mount as <paramref name="after"/> (its safe rest).</summary>
        private void TheFlipFailsAndLeavesTheMount(TelescopeInfo after) =>
            executor.Setup(x => x.MeridianFlip(It.IsAny<Coordinates>(), It.IsAny<TimeSpan>(), It.IsAny<IProgress<ApplicationStatus>>(), It.IsAny<CancellationToken>()))
                .Returns(() => {
                    mount = after;
                    return Task.FromResult(false);
                });

        private int FlipsAsked => executor.Invocations.Count(i => i.Method.Name == nameof(IMeridianFlipExecutor.MeridianFlip));

        // The trigger as the engine runs it: asked, validated, executed.
        private async Task<bool> AskAndRunAsync(MeridianFlipTrigger trigger) {
            if (!trigger.ShouldTrigger(null, null)) {
                return false;
            }
            await trigger.Run(root, new Lines(lines), CancellationToken.None);
            return true;
        }

        private async Task<MeridianFlipTrigger> ATriggerWhoseFlipFailedAsync(TelescopeInfo after) {
            TheFlipFailsAndLeavesTheMount(after);
            var trigger = NewTrigger();
            Assert.That(await AskAndRunAsync(trigger), Is.True, "precondition: the flip was due");
            Assert.That(FlipsAsked, Is.EqualTo(1), "precondition: the flip routine ran");
            Assert.That(gate.PendingKind, Is.EqualTo(PauseKind.AwaitingUser), "precondition: the run waits for the user");
            gate.Resume(); // the user's tap
            lines.Clear();
            return trigger;
        }

        public static IEnumerable<TestCaseData> MountsAtRest() {
            yield return new TestCaseData(Parked()).SetArgDisplayNames("parked");
            yield return new TestCaseData(new TelescopeInfo { Connected = true, TrackingEnabled = false, TimeToMeridianFlip = 0.2, Coordinates = Target })
                .SetArgDisplayNames("not tracking");
            yield return new TestCaseData(new TelescopeInfo { Connected = false, TimeToMeridianFlip = double.NaN }).SetArgDisplayNames("not connected");
        }

        [TestCaseSource(nameof(MountsAtRest))]
        public async Task After_a_failed_flip_a_mount_still_at_rest_holds_the_run_again_and_the_flip_routine_is_not_asked(TelescopeInfo atRest) {
            var trigger = await ATriggerWhoseFlipFailedAsync(atRest);

            Assert.That(await AskAndRunAsync(trigger), Is.True, "the mount at rest is not skipped");

            Assert.That(gate.IsPauseRequested, Is.True, "the run waits for the user again");
            Assert.That(gate.PendingKind, Is.EqualTo(PauseKind.AwaitingUser));
            Assert.That(FlipsAsked, Is.EqualTo(1), "the flip routine was not asked: it would only refuse");
            Assert.That(lines, Is.EqualTo(new[] { MeridianFlipTrigger.FailedFlipRestLine(atRest) }), "the run status says why");
            Assert.That(trigger.FlipOwed, Is.True, "and the flip stays owed for the next tap");
        }

        [Test]
        public async Task With_auto_flip_turned_off_during_the_wait_a_parked_mount_still_holds_the_run() {
            var trigger = await ATriggerWhoseFlipFailedAsync(Parked());
            settings.SetupGet(m => m.AutoFlip).Returns(false);

            Assert.That(trigger.ShouldTrigger(null, null), Is.True, "the frames that follow would be exposed on the parked mount");
        }

        [Test]
        public async Task Once_the_mount_is_unparked_and_tracking_the_owed_flip_is_forgotten_and_NINAs_rule_decides_again() {
            var trigger = await ATriggerWhoseFlipFailedAsync(Parked());

            // The user (or Resume) brought the mount back, two hours short of the next flip.
            mount = Tracking(hoursToFlip: 2);
            Assert.That(trigger.ShouldTrigger(null, null), Is.False, "no flip is due");
            Assert.That(trigger.FlipOwed, Is.False, "and nothing is owed any more");
            Assert.That(trigger.ParkedByFailedFlip, Is.False);

            // Parked later by the plan or by hand: skipped, as in NINA, and not held.
            mount = Parked();
            Assert.That(trigger.ShouldTrigger(null, null), Is.False);
            Assert.That(gate.IsPauseRequested, Is.False);
        }

        [Test]
        public async Task A_flip_that_works_after_a_failed_one_leaves_nothing_owed() {
            var trigger = await ATriggerWhoseFlipFailedAsync(Tracking(hoursToFlip: 0.2)); // refused: the mount was left tracking
            Assert.That(trigger.FlipOwed, Is.True, "precondition: the refused flip is owed");
            executor.Setup(x => x.MeridianFlip(It.IsAny<Coordinates>(), It.IsAny<TimeSpan>(), It.IsAny<IProgress<ApplicationStatus>>(), It.IsAny<CancellationToken>()))
                .ReturnsAsync(true);

            await trigger.Execute(root, new Lines(lines), CancellationToken.None);

            Assert.That(trigger.FlipOwed, Is.False);
            Assert.That(gate.IsPauseRequested, Is.False);
        }

        [Test]
        public async Task A_flip_whose_only_failure_was_guiding_is_not_owed() {
            // #1716: the mount did flip. The run pauses for the guider; a park while it waits (the unattended
            // shutdown's, the user's) still holds the run, but with its own line and no flip owed. Guiding is
            // owed (see MeridianFlipTriggerOwedGuidingTest): once the mount tracks again the trigger runs to
            // bring it back, and the flip routine is not asked a second time.
            executor.Setup(x => x.MeridianFlip(It.IsAny<Coordinates>(), It.IsAny<TimeSpan>(), It.IsAny<IProgress<ApplicationStatus>>(), It.IsAny<CancellationToken>()))
                .ThrowsAsync(new GuidingNotRestoredException());
            var trigger = NewTrigger();
            Assert.That(await AskAndRunAsync(trigger), Is.True, "precondition: the flip was due");
            Assert.That(gate.PendingKind, Is.EqualTo(PauseKind.AwaitingUser), "precondition: the run waits for the user");
            gate.Resume();

            Assert.That(trigger.FlipOwed, Is.False);
            mount = Parked();
            Assert.That(trigger.ShouldTrigger(null, null), Is.True, "the frames do not go on with the mount parked");
            Assert.That(trigger.FlipOwed, Is.False);
            Assert.That(trigger.ParkedByFailedFlip, Is.False, "not the flip's park: Resume does not undo it");

            mount = Tracking(hoursToFlip: 0.2);
            Assert.That(await AskAndRunAsync(trigger), Is.True, "guiding is owed");
            Assert.That(FlipsAsked, Is.EqualTo(1), "the flip routine was not asked again");
            executor.Verify(x => x.RestoreGuiding(false, It.IsAny<IProgress<ApplicationStatus>>(), It.IsAny<CancellationToken>(), It.IsAny<Func<bool>?>()), Times.Once());
            // The routine answered no (it does not guide a parked mount): the run waits for the user again.
            Assert.That(gate.PendingKind, Is.EqualTo(PauseKind.AwaitingUser));
        }

        [Test]
        public async Task A_new_parent_forgets_the_owed_flip() {
            // A trigger moved to another target starts with no memory of the first target's failure.
            var trigger = await ATriggerWhoseFlipFailedAsync(Parked());
            Assert.That(trigger.FlipOwed, Is.True, "precondition");

            trigger.AttachNewParent(new SequentialContainer());

            Assert.That(trigger.FlipOwed, Is.False);
            Assert.That(trigger.ShouldTrigger(null, null), Is.False, "the parked mount is skipped, as in NINA");
        }

        // (the mount was already parked when the flip routine started, by a weather reaction in the gap
        // between the trigger's decision and the routine)
        [TestCase(false, true)]
        [TestCase(true, false)]
        public async Task The_park_counts_as_the_flips_own_only_when_the_mount_was_not_parked_before_it(bool parkedBefore, bool expected) {
            TheFlipFailsAndLeavesTheMount(Parked());
            var trigger = NewTrigger();
            Assert.That(trigger.ShouldTrigger(null, null), Is.True, "precondition: the flip was due");
            if (parkedBefore) {
                mount = Parked();
            }

            await trigger.Execute(root, new Lines(lines), CancellationToken.None);

            Assert.That(trigger.FlipOwed, Is.True);
            Assert.That(trigger.ParkedByFailedFlip, Is.EqualTo(expected));
        }

        [Test]
        public async Task The_first_failure_says_in_plain_words_that_the_mount_was_parked() {
            TheFlipFailsAndLeavesTheMount(Parked());
            var trigger = NewTrigger();

            await AskAndRunAsync(trigger);

            Assert.That(lines, Has.Count.EqualTo(1));
            Assert.That(lines[0], Is.EqualTo("The meridian flip failed and the mount was parked. Check the mount, then press Resume"));
        }

        public static IEnumerable<TestCaseData> RestsThatAreNotAPark() {
            yield return new TestCaseData(new TelescopeInfo { Connected = false, TimeToMeridianFlip = double.NaN })
                .Returns("The meridian flip failed and the mount is not connected. Connect it, then press Resume").SetArgDisplayNames("not connected");
            yield return new TestCaseData(new TelescopeInfo { Connected = true, TrackingEnabled = false, TimeToMeridianFlip = 0.2, Coordinates = Target })
                .Returns("The meridian flip failed and the mount's tracking was stopped. Check the mount, then press Resume").SetArgDisplayNames("tracking stopped");
        }

        [TestCaseSource(nameof(RestsThatAreNotAPark))]
        public async Task<string> The_first_failure_says_in_plain_words_when_the_mount_is_not_connected_or_its_tracking_was_stopped(TelescopeInfo after) {
            TheFlipFailsAndLeavesTheMount(after);
            var trigger = NewTrigger();

            await AskAndRunAsync(trigger);

            Assert.That(lines, Has.Count.EqualTo(1));
            Assert.That(trigger.ParkedByFailedFlip, Is.False, "not a park: Resume does not undo it");
            return lines[0];
        }

        [Test]
        public async Task A_refused_flip_that_left_the_mount_tracking_keeps_the_routines_own_reason_on_the_run_status() {
            // The flight check refused the flip and touched nothing: its "Flip refused: ..." line stays.
            TheFlipFailsAndLeavesTheMount(Tracking(hoursToFlip: 0.2));
            var trigger = NewTrigger();

            await AskAndRunAsync(trigger);

            Assert.That(lines, Is.Empty, "the trigger adds no line of its own");
            Assert.That(gate.PendingKind, Is.EqualTo(PauseKind.AwaitingUser));
        }

        // (minutes of pause before the meridian, minutes after it)
        [TestCase(0, 5, false)]
        [TestCase(5, 7, true)]
        public void The_pause_around_the_meridian_is_the_profiles(double before, double after, bool hasOne) {
            settings.SetupGet(m => m.PauseTimeBeforeMeridian).Returns(before);
            settings.SetupGet(m => m.MinutesAfterMeridian).Returns(after);

            var pause = NewTrigger().MeridianPause;

            Assert.That(pause, hasOne ? Is.EqualTo((TimeSpan.FromMinutes(before), TimeSpan.FromMinutes(after))) : Is.Null);
        }

        [Test]
        public async Task After_guiding_did_not_come_back_a_mount_parked_while_the_run_waited_holds_the_run_and_the_flip_is_not_run_again() {
            // The flip worked but guiding did not come back: no flip is owed, but the unattended shutdown parks
            // the mount while the run waits. The frames must not go on with the mount parked.
            executor.Setup(x => x.MeridianFlip(It.IsAny<Coordinates>(), It.IsAny<TimeSpan>(), It.IsAny<IProgress<ApplicationStatus>>(), It.IsAny<CancellationToken>()))
                .ThrowsAsync(new GuidingNotRestoredException());
            var trigger = NewTrigger();
            Assert.That(await AskAndRunAsync(trigger), Is.True, "precondition: the flip was due");
            Assert.That(gate.PendingKind, Is.EqualTo(PauseKind.AwaitingUser), "precondition: the run waits for the user");
            Assert.That(trigger.FlipOwed, Is.False, "the flip worked");
            Assert.That(trigger.GuidingLostAfterFlip, Is.True);
            gate.Resume(); // the user's tap
            lines.Clear();
            mount = Parked();

            Assert.That(await AskAndRunAsync(trigger), Is.True, "the run is held, not let on to the frames");
            Assert.That(FlipsAsked, Is.EqualTo(1), "the flip routine is not asked again");
            Assert.That(gate.PendingKind, Is.EqualTo(PauseKind.AwaitingUser), "the run waits for the user again");
            Assert.That(lines, Is.EqualTo(new[] { MeridianFlipTrigger.GuidingLostRestLine(mount) }));

            // The user unparks the mount: it tracks again, and the flip is not run a second time. Guiding is
            // still owed: the trigger runs once more to bring it back, then nothing is left to do.
            gate.Resume();
            mount = Tracking(hoursToFlip: 0.2);
            executor.Setup(x => x.RestoreGuiding(false, It.IsAny<IProgress<ApplicationStatus>>(), It.IsAny<CancellationToken>(), It.IsAny<Func<bool>?>())).ReturnsAsync(true);
            Assert.That(await AskAndRunAsync(trigger), Is.True, "guiding is owed, so the trigger runs");
            Assert.That(trigger.GuidingLostAfterFlip, Is.False);
            Assert.That(FlipsAsked, Is.EqualTo(1), "the flip is done and the mount is in use");
            executor.Verify(x => x.RestoreGuiding(false, It.IsAny<IProgress<ApplicationStatus>>(), It.IsAny<CancellationToken>(), It.IsAny<Func<bool>?>()), Times.Once());
            Assert.That(await AskAndRunAsync(trigger), Is.False, "and with guiding back nothing is left to do");
        }

        /// <summary>The flip works but guiding does not come back; the run waits for the user, who taps Resume.</summary>
        private async Task<MeridianFlipTrigger> ATriggerWhoseGuidingWasLostAsync() {
            executor.Setup(x => x.MeridianFlip(It.IsAny<Coordinates>(), It.IsAny<TimeSpan>(), It.IsAny<IProgress<ApplicationStatus>>(), It.IsAny<CancellationToken>()))
                .ThrowsAsync(new GuidingNotRestoredException());
            var trigger = NewTrigger();
            Assert.That(await AskAndRunAsync(trigger), Is.True, "precondition: the flip was due");
            Assert.That(gate.PendingKind, Is.EqualTo(PauseKind.AwaitingUser), "precondition: the run waits for the user");
            Assert.That(trigger.GuidingLostAfterFlip, Is.True, "precondition: guiding was lost");
            gate.Resume(); // the user's tap
            lines.Clear();
            return trigger;
        }

        // Through SequenceTrigger.Run, so Validate is asked before Execute: a failed Validate would end the trigger
        // FAILED and let the frames go on with no mount.
        [Test]
        public async Task After_guiding_did_not_come_back_a_mount_disconnected_while_the_run_waited_holds_the_run_and_the_trigger_does_not_fail() {
            var trigger = await ATriggerWhoseGuidingWasLostAsync();
            mount = new TelescopeInfo { Connected = false, TimeToMeridianFlip = double.NaN };

            Assert.That(await AskAndRunAsync(trigger), Is.True, "the run is held, not let on to the frames");

            Assert.That(trigger.Status, Is.Not.EqualTo(SequenceEntityStatus.FAILED), "Validate let the hold through");
            Assert.That(gate.IsPauseRequested, Is.True, "the run waits for the user again");
            Assert.That(gate.PendingKind, Is.EqualTo(PauseKind.AwaitingUser));
            Assert.That(FlipsAsked, Is.EqualTo(1), "the flip routine is not asked again");
            Assert.That(lines, Is.EqualTo(new[] { MeridianFlipTrigger.GuidingLostRestLine(mount) }), "the run status says why");
            Assert.That(trigger.GuidingLostAfterFlip, Is.True, "and the hold stays for the next tap");
        }

        [Test]
        public async Task After_guiding_did_not_come_back_a_mount_whose_tracking_stopped_while_the_run_waited_holds_the_run() {
            var trigger = await ATriggerWhoseGuidingWasLostAsync();
            mount = new TelescopeInfo { Connected = true, TrackingEnabled = false, TimeToMeridianFlip = 0.2, Coordinates = Target };

            Assert.That(await AskAndRunAsync(trigger), Is.True, "the run is held, not let on to the frames");

            Assert.That(trigger.Status, Is.Not.EqualTo(SequenceEntityStatus.FAILED));
            Assert.That(gate.IsPauseRequested, Is.True, "the run waits for the user again");
            Assert.That(gate.PendingKind, Is.EqualTo(PauseKind.AwaitingUser));
            Assert.That(FlipsAsked, Is.EqualTo(1), "the flip routine is not asked again");
            Assert.That(lines, Is.EqualTo(new[] { MeridianFlipTrigger.GuidingLostRestLine(mount) }), "the run status says why");
            Assert.That(trigger.GuidingLostAfterFlip, Is.True, "and the hold stays for the next tap");
        }
    }
}
