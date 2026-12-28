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
using OpenAstroAra.Equipment.Equipment.MyRotator;
using OpenAstroAra.Equipment.Equipment.MyTelescope;
using OpenAstroAra.Equipment.Interfaces.Mediator;
using OpenAstroAra.Sequencer.Connections;
using OpenAstroAra.Sequencer.SequenceItem.Utility;
using OpenAstroAra.Sequencer.Container;
using OpenAstroAra.Sequencer.SequenceItem;
using OpenAstroAra.Sequencer.SequenceItem.Platesolving;
using OpenAstroAra.Sequencer.SequenceItem.Rotator;
using OpenAstroAra.Sequencer.SequenceItem.Telescope;
using OpenAstroAra.Sequencer.Utility;
using OpenAstroAra.TestHarness.Polling;
using System;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Test {

    /// <summary>The night of 2026-12-21: a slew refused under the horizon and three failed centrings, each followed by frames
    /// of another field filed under the target's name. A run no longer goes on from a target it did not reach.</summary>
    [TestFixture]
    public class GoToOrPauseTest {

        private static readonly IProgress<ApplicationStatus> NoProgress = new Progress<ApplicationStatus>();

        private sealed class Exposure : SequenceItem {
            public int Ran { get; private set; }

            public override Task Execute(IProgress<ApplicationStatus> progress, CancellationToken token) {
                Ran++;
                return Task.CompletedTask;
            }

            public override object Clone() => new Exposure();
        }

        /// <summary>Goes on for ever, without looking at the sky; only marks the block as a target's.</summary>
        private sealed class TargetMark : LoopForAltitudeBase {
            public TargetMark() : base(new OpenAstroAra.Server.Services.HeadlessProfileService(), useCustomHorizon: false) { }
            public override void CalculateExpectedTime() { }
            public override bool Check(ISequenceItem? previousItem, ISequenceItem? nextItem) => (Parent?.Iterations ?? 0) == 0;
            public override void AfterParentChanged() { }
            public override object Clone() => new TargetMark();
        }

        private static InputCoordinates Carina() => new(new Coordinates(Angle.ByHours(10.75), Angle.ByDegree(-59.7), Epoch.J2000));

        private static Mock<ITelescopeMediator> Mount(Func<Task<bool>> slew, bool connected = true) {
            var mount = new Mock<ITelescopeMediator>();
            mount.Setup(m => m.GetInfo()).Returns(new TelescopeInfo { Connected = connected });
            mount.Setup(m => m.SlewToCoordinatesAsync(It.IsAny<Coordinates>(), It.IsAny<MoveAsker>(), It.IsAny<CancellationToken>())).Returns(slew);
            return mount;
        }

        private static SlewScopeToRaDec Slew(Func<Task<bool>> slew, bool connected = true) =>
            new(Mount(slew, connected).Object, Mock.Of<IGuiderRole>()) { Coordinates = Carina() };

        private sealed record Plan(SequenceRootContainer Root, PauseGate Gate, Exposure Frame, Exposure NextTargetsFrame) {
            public Task Run() => Root.Run(NoProgress, CancellationToken.None).WaitAsync(TimeSpan.FromSeconds(10));
        }

        /// <summary>Two targets; the first one starts with <paramref name="goTo"/>, inside a block of its own steps when
        /// <paramref name="nested"/>.</summary>
        private static Plan TwoTargets(ISequenceItem goTo, bool nested = false, bool isTarget = true) {
            var gate = new PauseGate();
            var root = new SequenceRootContainer { PauseGate = gate };
            var frame = new Exposure();
            var target = new SequentialContainer { Name = "Carina" };
            if (isTarget) target.Add(new TargetMark());
            if (nested) {
                var prepare = new SequentialContainer { Name = "prepare" };
                prepare.Add(goTo);
                target.Add(prepare);
            } else {
                target.Add(goTo);
            }
            target.Add(frame);
            var next = new SequentialContainer { Name = "next" };
            var nextFrame = new Exposure();
            next.Add(nextFrame);
            root.Add(target);
            root.Add(next);
            return new Plan(root, gate, frame, nextFrame);
        }

        private static async Task UntilPaused(PauseGate gate, PauseKind kind = PauseKind.AwaitingUser) {
            for (var i = 0; i < 250 && !gate.IsPauseRequested; i++) {
                await Task.Delay(20);
            }
            Assert.That(gate.IsPauseRequested, Is.True, "the run never paused");
            Assert.That(gate.PendingKind, Is.EqualTo(kind));
        }

        [TestCase(false)]
        [TestCase(true)]
        public async Task A_target_under_the_horizon_is_skipped_and_the_next_one_runs(bool nested) {
            var plan = TwoTargets(Slew(() => throw new TargetBelowHorizonException("The target is at -24.7°, below the 12.0° horizon limit.")), nested);

            await plan.Run();

            Assert.That(plan.Frame.Ran, Is.Zero, "a frame of the field before, filed as Carina");
            Assert.That(plan.NextTargetsFrame.Ran, Is.EqualTo(1));
            Assert.That(plan.Gate.IsPauseRequested, Is.False);
        }

        [Test]
        public async Task A_target_under_the_horizon_with_no_target_block_to_skip_pauses_the_run() {
            var up = false;
            var plan = TwoTargets(Slew(() => up ? Task.FromResult(true) : throw new TargetBelowHorizonException("too low")), isTarget: false);

            var run = plan.Run();
            await UntilPaused(plan.Gate);
            Assert.That(plan.Frame.Ran, Is.Zero);
            up = true;
            plan.Gate.Resume();
            await run;

            Assert.That(plan.Frame.Ran, Is.EqualTo(1));
        }

        [TestCase(InstructionErrorBehavior.ContinueOnError)]
        [TestCase(InstructionErrorBehavior.SkipInstructionSetOnError)] // what the app writes on every target it plans
        public async Task A_refused_slew_is_tried_twice_then_pauses_and_Resume_tries_again(InstructionErrorBehavior onError) {
            var tries = 0;
            var goTo = Slew(() => Task.FromResult(++tries > 2));
            goTo.ErrorBehavior = onError;
            var plan = TwoTargets(goTo);

            var run = plan.Run();
            await UntilPaused(plan.Gate);
            Assert.That(tries, Is.EqualTo(2));
            Assert.That(plan.Frame.Ran, Is.Zero);
            plan.Gate.Resume();
            await run;

            Assert.That(tries, Is.EqualTo(3));
            Assert.That(plan.Frame.Ran, Is.EqualTo(1));
        }

        // The user pressed Stop Mount while the go-to waited to go out: a second try at once would move the mount after that stop.
        [Test]
        public async Task A_slew_that_a_stop_dropped_is_not_tried_again_before_Resume() {
            var tries = 0;
            var plan = TwoTargets(Slew(() => ++tries == 1 ? throw new MountStoppedException() : Task.FromResult(true)));
            var said = new Said();

            var run = plan.Root.Run(said, CancellationToken.None);
            await UntilPaused(plan.Gate, PauseKind.User); // whoever stopped the mount is there: no clock of the unattended shutdown
            Assert.That(tries, Is.EqualTo(1));
            Assert.That(plan.Frame.Ran, Is.Zero);
            Assert.That(said.Last, Is.EqualTo("The mount did not reach the target. The mount was stopped. Press Resume to try again"));
            plan.Gate.Resume();
            await run.WaitAsync(TimeSpan.FromSeconds(10));

            Assert.That((tries, plan.Frame.Ran), Is.EqualTo((2, 1)));
        }

        // A stop is no failure of the step: to end the run, or to go on to the end of the plan and its park, would move the mount.
        [TestCase(InstructionErrorBehavior.AbortOnError)]
        [TestCase(InstructionErrorBehavior.SkipToSequenceEndInstructions)]
        public async Task A_stopped_slew_pauses_the_run_whatever_the_step_does_on_an_error(InstructionErrorBehavior onError) {
            var tries = 0;
            var goTo = Slew(() => ++tries == 1 ? throw new MountStoppedException() : Task.FromResult(true));
            goTo.ErrorBehavior = onError;
            var plan = TwoTargets(goTo);

            var run = plan.Run();
            await UntilPaused(plan.Gate, PauseKind.User);
            await Task.Delay(100);
            Assert.That((tries, plan.Frame.Ran), Is.EqualTo((1, 0)));
            plan.Gate.Resume();
            await run;

            Assert.That((tries, plan.Frame.Ran, goTo.Status), Is.EqualTo((2, 1, SequenceEntityStatus.FINISHED)));
        }

        // Ara itself parked or stopped the mount, and nobody is there: the run waits for the user, with the clock of the unattended shutdown.
        // The weather pauses the run before it parks, and ends that pause itself: it stays as it is, also in a parallel block, where a pause
        // does not cancel the step.
        [Test]
        public async Task A_slew_that_Ara_itself_stopped_waits_for_the_user_and_is_not_tried_again_before_Resume(
                [Values(InstructionErrorBehavior.ContinueOnError, InstructionErrorBehavior.AbortOnError)] InstructionErrorBehavior onError,
                [Values] bool inParallel, [Values(null, PauseKind.User, PauseKind.Prompt)] PauseKind? pausedFirst) {
            var tries = 0;
            var kind = pausedFirst == PauseKind.User ? PauseKind.User : PauseKind.AwaitingUser; // a prompt starts no countdown and does not end by itself
            Plan plan = null!;
            var goTo = Slew(() => {
                if (++tries > 1) {
                    return Task.FromResult(true);
                }
                if (pausedFirst is { } first) {
                    plan.Gate.RequestPause(first);
                }
                throw new MountStoppedException { ByPerson = false };
            });
            goTo.ErrorBehavior = onError;
            var block = new ParallelContainer();
            if (inParallel) {
                block.Add(goTo);
            }
            plan = TwoTargets(inParallel ? block : goTo);
            var said = new Said();

            var run = plan.Root.Run(said, CancellationToken.None);
            await Poll.UntilAsync(() => Task.FromResult(plan.Gate.IsPauseRequested && plan.Gate.PendingKind == kind), TimeSpan.FromSeconds(10), "the pause", TimeSpan.FromMilliseconds(5));
            await Task.Delay(100);
            Assert.That((tries, plan.Frame.Ran), Is.EqualTo((1, 0)));
            Assert.That(plan.Gate.PendingKind, Is.EqualTo(kind));
            if (pausedFirst is null) {
                Assert.That(said.Last, Does.Contain("Ara parked or stopped the mount").And.Contain("Press Resume"));
            }
            plan.Gate.Resume();
            await run.WaitAsync(TimeSpan.FromSeconds(10));

            Assert.That((tries, plan.Frame.Ran, goTo.Status), Is.EqualTo((2, 1, SequenceEntityStatus.FINISHED)));
        }

        // With no pause gate the step can only fail: its own attempts must not move the mount after that stop either.
        [Test]
        public async Task A_stopped_slew_is_not_tried_again_by_the_steps_own_attempts() {
            var tries = 0;
            var goTo = Slew(() => { tries++; throw new MountStoppedException(); });
            (goTo.ErrorBehavior, goTo.Attempts) = (InstructionErrorBehavior.AbortOnError, 3);
            var plan = TwoTargets(goTo);
            plan.Root.PauseGate = null;

            await plan.Run();

            Assert.That(tries, Is.EqualTo(1));
            Assert.That(goTo.Status, Is.EqualTo(SequenceEntityStatus.FAILED));
        }

        [Test]
        public async Task A_target_the_rotator_limits_do_not_allow_pauses_at_once_with_the_reason() {
            var tries = 0;
            var centering = new Mock<ICenteringExecutor>();
            centering.Setup(e => e.CenterAsync(It.IsAny<Coordinates>(), It.IsAny<IProgress<ApplicationStatus>>(), It.IsAny<CancellationToken>()))
                .ReturnsAsync(() => ++tries == 1 ? throw new RotatorRangeException("The rotator cannot turn to 80°.") : CenteringResult.Ok);
            var plan = TwoTargets(new CenterAndRotate(centering.Object) { Coordinates = Carina() });
            var said = new Said();

            var run = plan.Root.Run(said, CancellationToken.None);
            await UntilPaused(plan.Gate);
            Assert.That(tries, Is.EqualTo(1), "a second slew and solve would end the same way");
            Assert.That(plan.Frame.Ran, Is.Zero);
            Assert.That(said.Last, Is.EqualTo("The camera was not turned for this target. The rotator cannot turn to 80°. Press Resume to try again"));
            plan.Gate.Resume();
            await run.WaitAsync(TimeSpan.FromSeconds(10));

            Assert.That(plan.Frame.Ran, Is.EqualTo(1));
        }

        [Test]
        public async Task Flats_wait_for_the_user_when_the_rotator_limits_do_not_allow_the_lights_angle() {
            var tries = 0;
            var rotator = new Mock<IRotatorMediator>();
            rotator.Setup(r => r.GetInfo()).Returns(new RotatorInfo { Connected = true });
            rotator.Setup(r => r.MoveMechanical(80f, It.IsAny<CancellationToken>()))
                .Returns(() => ++tries == 1 ? throw new RotatorRangeException("The rotator cannot turn to 80°.") : Task.FromResult(80f));
            var plan = TwoTargets(new MoveRotatorMechanical(rotator.Object) { MechanicalPosition = 80f }, isTarget: false);
            var said = new Said();

            var run = plan.Root.Run(said, CancellationToken.None);
            await UntilPaused(plan.Gate);
            Assert.That(plan.Frame.Ran, Is.Zero, "a flat at another angle than the lights");
            Assert.That(said.Last, Is.EqualTo("The rotator did not turn. The rotator cannot turn to 80°. Press Resume to try again"));
            plan.Gate.Resume();
            await run.WaitAsync(TimeSpan.FromSeconds(10));

            Assert.That(tries, Is.EqualTo(2));
            Assert.That(plan.Frame.Ran, Is.EqualTo(1));
        }

        [Test]
        public async Task A_rotator_step_that_says_skip_the_set_on_an_error_still_skips_it() {
            var rotator = new Mock<IRotatorMediator>();
            rotator.Setup(r => r.GetInfo()).Returns(new RotatorInfo { Connected = true });
            rotator.Setup(r => r.MoveMechanical(80f, It.IsAny<CancellationToken>())).Throws(new RotatorRangeException());
            var plan = TwoTargets(new MoveRotatorMechanical(rotator.Object) {
                MechanicalPosition = 80f, ErrorBehavior = InstructionErrorBehavior.SkipInstructionSetOnError,
            }, isTarget: false);

            await plan.Run();

            Assert.That(plan.Frame.Ran, Is.Zero);
            Assert.That(plan.NextTargetsFrame.Ran, Is.EqualTo(1));
        }

        private sealed class Said : IProgress<ApplicationStatus> {
            private volatile string? _last;
            public string? Last => _last;
            public void Report(ApplicationStatus value) { if (!string.IsNullOrEmpty(value.Status)) { _last = value.Status; } }
        }

        [Test]
        public async Task A_centring_that_works_the_second_time_does_not_pause() {
            var tries = 0;
            var centering = new Mock<ICenteringExecutor>();
            centering.Setup(e => e.CenterAsync(It.IsAny<Coordinates>(), It.IsAny<IProgress<ApplicationStatus>>(), It.IsAny<CancellationToken>()))
                .ReturnsAsync(() => ++tries == 1 ? CenteringResult.Failed(CenteringStep.Centre) : CenteringResult.Ok);
            var plan = TwoTargets(new CenterAndRotate(centering.Object) { Coordinates = Carina() });

            await plan.Run();

            Assert.That(tries, Is.EqualTo(2));
            Assert.That(plan.Frame.Ran, Is.EqualTo(1));
        }

        [Test]
        public async Task A_plan_that_says_jump_to_the_end_does_not_pause() {
            var goTo = Slew(() => Task.FromResult(false));
            goTo.ErrorBehavior = InstructionErrorBehavior.SkipToSequenceEndInstructions;
            var plan = TwoTargets(goTo);

            await plan.Run();

            Assert.That(plan.Gate.IsPauseRequested, Is.False);
            Assert.That(plan.Frame.Ran, Is.Zero);
        }

        [Test]
        public async Task A_try_after_Resume_that_fails_pauses_again_at_once() {
            var tries = 0;
            var plan = TwoTargets(Slew(() => Task.FromResult(++tries > 3)));

            var run = plan.Run();
            await UntilPaused(plan.Gate);
            plan.Gate.Resume();
            await UntilPaused(plan.Gate);
            Assert.That(tries, Is.EqualTo(3), "two more mount faults after a Resume would reach the limit that parks the rig");
            plan.Gate.Resume();
            await run;

            Assert.That(plan.Frame.Ran, Is.EqualTo(1));
        }

        [Test]
        public async Task A_device_timeout_during_the_go_to_pauses_without_a_second_try() {
            var tries = 0;
            var plan = TwoTargets(Slew(() => ++tries == 1 ? throw new TaskCanceledException("HttpClient.Timeout") : Task.FromResult(true)));

            var run = plan.Run();
            await UntilPaused(plan.Gate);
            Assert.That(tries, Is.EqualTo(1));
            Assert.That(plan.Frame.Ran, Is.Zero, "a timeout read as 'skipped' and the run imaged on");
            plan.Gate.Resume();
            await run;

            Assert.That(tries, Is.EqualTo(2));
            Assert.That(plan.Frame.Ran, Is.EqualTo(1));
        }

        [Test]
        public async Task A_device_timeout_fails_a_step_that_says_jump_to_the_end() {
            var goTo = Slew(() => throw new TaskCanceledException("HttpClient.Timeout"));
            goTo.ErrorBehavior = InstructionErrorBehavior.SkipToSequenceEndInstructions;
            var plan = TwoTargets(goTo);

            await plan.Run();

            Assert.That(goTo.Status, Is.EqualTo(SequenceEntityStatus.FAILED));
            Assert.That(plan.Frame.Ran, Is.Zero);
        }

        [Test]
        public async Task Stopping_the_run_during_the_go_to_does_not_pause_it() {
            using var stop = new CancellationTokenSource();
            var plan = TwoTargets(Slew(async () => {
                await stop.CancelAsync();
                throw new OperationCanceledException(stop.Token);
            }));

            try {
                await plan.Root.Run(NoProgress, stop.Token).WaitAsync(TimeSpan.FromSeconds(10));
            } catch (OperationCanceledException) {
                // either way of ending is a stop
            }

            Assert.That(plan.Gate.IsPauseRequested, Is.False);
            Assert.That(plan.Frame.Ran, Is.Zero);
        }

        [Test]
        public async Task A_go_to_with_no_mount_connected_skips_the_target() {
            var plan = TwoTargets(Slew(() => Task.FromResult(true), connected: false));

            await plan.Run();

            Assert.That(plan.Frame.Ran, Is.Zero);
            Assert.That(plan.NextTargetsFrame.Ran, Is.EqualTo(1));
        }
    }
}
