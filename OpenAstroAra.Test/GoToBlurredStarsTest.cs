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
using OpenAstroAra.Core.Utility;
using OpenAstroAra.Equipment.Equipment.MyDome;
using OpenAstroAra.Equipment.Equipment.MyRotator;
using OpenAstroAra.Equipment.Equipment.MyTelescope;
using OpenAstroAra.Equipment.Interfaces;
using OpenAstroAra.Equipment.Interfaces.Mediator;
using OpenAstroAra.Equipment.Model;
using OpenAstroAra.Image.Interfaces;
using OpenAstroAra.PlateSolving;
using OpenAstroAra.PlateSolving.Interfaces;
using OpenAstroAra.Sequencer.Container;
using OpenAstroAra.Sequencer.SequenceItem;
using OpenAstroAra.Sequencer.SequenceItem.Autofocus;
using OpenAstroAra.Sequencer.SequenceItem.Platesolving;
using OpenAstroAra.Sequencer.SequenceItem.Telescope;
using OpenAstroAra.Sequencer.Trigger.Autofocus;
using OpenAstroAra.Sequencer.Trigger.Platesolving;
using OpenAstroAra.Sequencer.Utility;
using OpenAstroAra.Server.Services;
using System;
using System.Collections.Generic;
using System.Linq;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Test {

    /// <summary>A plan's go-to whose pictures have blurred stars: on a tester's night it solved the same blurred pictures
    /// for minutes, then said that the mount did not reach the target. It focuses once and centers where the mount stands, or
    /// pauses at once and says why. "go to" is a try with its slew, "center" one without.</summary>
    [TestFixture]
    public class GoToBlurredStarsTest {

        private const string BlurredText = "The stars are too blurred to match the picture to the sky.";
        private static readonly string[] OneTry = ["go to"];
        private static readonly string[] FocusBetweenTwoTries = ["go to", "focus", "center"];
        private static readonly string[] FocusAfterTheSecondTry = ["go to", "go to", "focus", "center"];
        private static readonly string[] FocusAfterResume = ["go to", "go to", "go to", "focus", "center"];
        private static readonly string[] FocusAgainAfterResume = ["go to", "focus", "center", "go to", "focus", "center"];
        private static readonly string[] FailedFocusAgainAfterResume = ["go to", "focus", "go to", "focus", "center"];
        private static readonly string[] TryAndFocus = ["go to", "focus"];
        private static readonly string[] FocusThenSlew = ["go to", "focus", "go to"];

        private static InputCoordinates Somewhere() => new(new Coordinates(Angle.ByHours(5.27), Angle.ByDegree(34.36), Epoch.J2000));

        private static CenteringResult Failed(FrameStars stars) => new(CenteringStep.Centre, stars);

        private sealed class Said : IProgress<ApplicationStatus> {
            private readonly List<string> _all = new();
            public string[] All { get { lock (_all) { return [.. _all]; } } }
            public void Report(ApplicationStatus value) {
                lock (_all) {
                    if (!string.IsNullOrEmpty(value.Status)) { _all.Add(value.Status); }
                }
            }
        }

        /// <summary>One target of a run: a go-to, and a block after it that holds what the plan has of autofocus.</summary>
        private sealed class Night {
            public PauseGate Gate { get; } = new();
            public SequenceRootContainer Root { get; }
            public SequentialContainer Target { get; } = new() { Name = "target" };
            public List<string> Calls { get; } = new();
            public Said Said { get; } = new();
            public Mock<ITelescopeMediator> Mount { get; } = new();
            public Mock<ICenteringExecutor> Centering { get; } = new();
            public Mock<IAutofocusExecutor> Autofocus { get; } = new();

            public Night(params CenteringResult[] tries) {
                Root = new SequenceRootContainer { PauseGate = Gate };
                Root.Add(Target);
                Mount.Setup(m => m.GetInfo()).Returns(new TelescopeInfo { Connected = true });
                var next = new Queue<CenteringResult>(tries);
                Centering.Setup(c => c.CenterAsync(It.IsAny<Coordinates>(), It.IsAny<IProgress<ApplicationStatus>>(), It.IsAny<CancellationToken>()))
                    .ReturnsAsync(() => { Calls.Add("go to"); return next.Dequeue(); });
                Centering.Setup(c => c.CenterAgainAsync(It.IsAny<Coordinates>(), It.IsAny<double?>(), It.IsAny<IProgress<ApplicationStatus>>(), It.IsAny<CancellationToken>()))
                    .ReturnsAsync(() => { Calls.Add("center"); return next.Dequeue(); });
                Autofocus.SetupGet(a => a.CurrentFocus).Returns(new FocusPlace(1000, null));
                Autofocus.Setup(a => a.RunAutofocusAsync(It.IsAny<IProgress<ApplicationStatus>>(), It.IsAny<CancellationToken>()))
                    .Callback(() => Calls.Add("focus")).ReturnsAsync(true);
            }

            public SlewScopeToRaDec SlewAndCenter() => new(Mount.Object, Mock.Of<IGuiderMediator>(), centeringExecutor: Centering.Object, autofocusExecutor: Autofocus.Object) {
                Coordinates = Somewhere(), Center = true, ErrorBehavior = InstructionErrorBehavior.SkipInstructionSetOnError,
            };

            /// <summary>The plan focuses, but not before the go-to: its autofocus step stands in a block that has run.</summary>
            public Night WithAutofocusInThePlan() {
                Target.Add(new RunAutofocus(Autofocus.Object) { Status = SequenceEntityStatus.FINISHED });
                return this;
            }

            public async Task<string> RunUntilPausedAsync() {
                using var stop = new CancellationTokenSource();
                var run = Root.Run(Said, stop.Token);
                await UntilPausedAsync();
                await stop.CancelAsync();
                await EndAsync(run);
                return Said.All[^1];
            }

            /// <summary>Runs to the end; once the run waits at its first pause <paramref name="meanwhile"/> happens and the user presses Resume.</summary>
            public async Task RunWithOneResumeAsync(Action? meanwhile = null) {
                var waits = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
                Gate.PauseEntered += (_, _) => waits.TrySetResult();
                var run = Root.Run(Said, CancellationToken.None);
                await waits.Task.WaitAsync(TimeSpan.FromSeconds(10));
                meanwhile?.Invoke();
                Gate.Resume();
                await run.WaitAsync(TimeSpan.FromSeconds(10));
                Assert.That(Gate.IsPauseRequested, Is.False, "paused a second time");
            }

            public async Task UntilPausedAsync() {
                for (var i = 0; i < 500 && !Gate.IsPauseRequested; i++) { await Task.Delay(20); }
                Assert.That(Gate.IsPauseRequested, Is.True, "the run never paused");
                Assert.That(Gate.PendingKind, Is.EqualTo(PauseKind.AwaitingUser));
            }

            public static async Task EndAsync(Task run) {
                try {
                    await run.WaitAsync(TimeSpan.FromSeconds(10));
                } catch (OperationCanceledException) {
                    // either way of ending is a stop
                }
            }
        }

        // ─── what the user reads ───

        [Test]
        public async Task A_slew_the_mount_did_not_make_blames_the_mount() {
            var night = new Night(CenteringResult.Failed(CenteringStep.Slew), CenteringResult.Failed(CenteringStep.Slew));
            night.Target.Add(night.SlewAndCenter());

            Assert.That(await night.RunUntilPausedAsync(), Is.EqualTo("The mount did not reach the target. The mount did not make the slew to the target. "
                + "Check the mount (connected, unparked, not at a limit) and the target altitude (above the horizon). Press Resume to try again"));
        }

        [Test]
        public async Task A_picture_that_does_not_match_the_sky_does_not_blame_the_mount() {
            var night = new Night(Failed(FrameStars.Usable), Failed(FrameStars.Usable));
            night.Target.Add(night.SlewAndCenter());

            Assert.That(await night.RunUntilPausedAsync(), Is.EqualTo("The target is not centered. The picture could not be matched to the sky. "
                + "Check the plate solve (solver set up, focus, exposure). Press Resume to try again"));
            Assert.That(night.Calls, Has.Count.EqualTo(2), "tried once more, as before");
        }

        [Test]
        public async Task Hardly_any_stars_are_named_and_focus_nothing() {
            var night = new Night(Failed(FrameStars.HardlyAny), Failed(FrameStars.HardlyAny)).WithAutofocusInThePlan();
            night.Target.Add(night.SlewAndCenter());

            Assert.That(await night.RunUntilPausedAsync(), Is.EqualTo("The target is not centered. There are hardly any stars in the picture. "
                + "Check for clouds, a cap left on, or a focus that is far off. Press Resume to try again"));
            Assert.That(night.Calls, Has.None.EqualTo("focus"));
        }

        [Test]
        public void Pictures_that_match_the_sky_but_never_settle_say_so() {
            Assert.That(CenteringFailedException.For(new CenteringResult(CenteringStep.Centre, PictureMatched: true)).Message,
                Is.EqualTo("The pictures were matched to the sky, but the telescope did not settle on the target. Check the mount and the centering threshold."));
        }

        // ─── blurred stars ───

        [Test]
        public async Task Blurred_stars_are_focused_once_and_the_go_to_is_tried_again() {
            var night = new Night(Failed(FrameStars.Blurred), CenteringResult.Ok).WithAutofocusInThePlan();
            night.Target.Add(night.SlewAndCenter());

            await night.Root.Run(night.Said, CancellationToken.None).WaitAsync(TimeSpan.FromSeconds(10));

            Assert.That(night.Calls, Is.EqualTo(FocusBetweenTwoTries));
            Assert.That(night.Gate.IsPauseRequested, Is.False);
            Assert.That(night.Said.All, Does.Contain("The stars are blurred. Running autofocus, then centering again"));
        }

        [Test]
        public async Task Stars_still_blurred_after_the_autofocus_pause_the_run() {
            var night = new Night(Failed(FrameStars.Blurred), Failed(FrameStars.Blurred)).WithAutofocusInThePlan();
            night.Target.Add(night.SlewAndCenter());

            Assert.That(await night.RunUntilPausedAsync(), Is.EqualTo($"The target is not centered. {BlurredText} Autofocus did not help. "
                + "Check the focuser and the sky. Press Resume to try again"));
            Assert.That(night.Calls, Is.EqualTo(FocusBetweenTwoTries), "one autofocus, not a loop");
        }

        [Test]
        public async Task Another_failure_after_the_autofocus_pauses_without_a_third_slew() {
            var night = new Night(Failed(FrameStars.Blurred), Failed(FrameStars.Usable)).WithAutofocusInThePlan();
            night.Target.Add(night.SlewAndCenter());

            Assert.That(await night.RunUntilPausedAsync(), Does.Contain("could not be matched to the sky"));
            Assert.That(night.Calls, Is.EqualTo(FocusBetweenTwoTries), "no more slews than before");
        }

        // Before this rule a go-to slewed twice before the first pause, and once for each Resume.
        [TestCase(FrameStars.HardlyAny)]
        [TestCase(FrameStars.Usable)]
        public async Task Blurred_stars_on_the_second_try_are_focused_without_a_third_slew(FrameStars first) {
            var night = new Night(Failed(first), Failed(FrameStars.Blurred), Failed(FrameStars.Blurred)).WithAutofocusInThePlan();
            night.Target.Add(night.SlewAndCenter());

            Assert.That(await night.RunUntilPausedAsync(), Does.Contain("Autofocus did not help"));
            Assert.That(night.Calls, Is.EqualTo(FocusAfterTheSecondTry));
        }

        [Test]
        public async Task Blurred_stars_first_seen_after_Resume_are_focused_within_its_one_slew() {
            var night = new Night(Failed(FrameStars.HardlyAny), Failed(FrameStars.HardlyAny), Failed(FrameStars.Blurred), CenteringResult.Ok).WithAutofocusInThePlan();
            night.Target.Add(night.SlewAndCenter());

            await night.RunWithOneResumeAsync();

            Assert.That(night.Calls, Is.EqualTo(FocusAfterResume));
        }

        [Test]
        public async Task Resume_brings_another_autofocus_after_one_that_did_not_help() {
            var night = new Night(Failed(FrameStars.Blurred), Failed(FrameStars.Blurred), Failed(FrameStars.Blurred), CenteringResult.Ok).WithAutofocusInThePlan();
            night.Target.Add(night.SlewAndCenter());

            await night.RunWithOneResumeAsync();

            Assert.That(night.Calls, Is.EqualTo(FocusAgainAfterResume));
        }

        // The pause asks the user to check the focuser: once it is repaired, Resume must use it.
        [Test]
        public async Task Resume_brings_another_autofocus_after_one_that_failed() {
            var night = new Night(Failed(FrameStars.Blurred), Failed(FrameStars.Blurred), CenteringResult.Ok).WithAutofocusInThePlan();
            var repaired = false;
            night.Autofocus.Setup(a => a.RunAutofocusAsync(It.IsAny<IProgress<ApplicationStatus>>(), It.IsAny<CancellationToken>()))
                .Callback(() => night.Calls.Add("focus")).ReturnsAsync(() => repaired);
            night.Target.Add(night.SlewAndCenter());

            await night.RunWithOneResumeAsync(() => repaired = true);

            Assert.That(night.Calls, Is.EqualTo(FailedFocusAgainAfterResume));
            Assert.That(night.Said.All, Has.None.Contains("did not help"), "no autofocus had worked yet");
        }

        // A safety pause (it parks the mount) or a tracking stop: Resume needs a slew and may focus again.
        [TestCase(PauseKind.User)]
        [TestCase(PauseKind.AwaitingUser)]
        public async Task An_autofocus_that_a_pause_cut_short_runs_again_after_Resume(PauseKind pause) {
            var night = new Night(Failed(FrameStars.Blurred), Failed(FrameStars.Blurred), CenteringResult.Ok).WithAutofocusInThePlan();
            var cut = false;
            night.Autofocus.Setup(a => a.RunAutofocusAsync(It.IsAny<IProgress<ApplicationStatus>>(), It.IsAny<CancellationToken>()))
                .Returns(() => {
                    night.Calls.Add("focus");
                    if (cut) { return Task.FromResult(true); }
                    cut = true;
                    night.Gate.RequestPause(pause);
                    throw new OperationCanceledException();
                });
            night.Target.Add(night.SlewAndCenter());

            await night.RunWithOneResumeAsync();

            Assert.That(night.Calls, Is.EqualTo(FailedFocusAgainAfterResume));
            Assert.That(night.Said.All, Has.None.Contains("Press Resume"), "the pause was not the go-to's");
        }

        // The mount did its part: the camera or the solver is what the user has to look at.
        [TestCase(true)]
        [TestCase(false)]
        public async Task A_missing_camera_or_solver_does_not_blame_the_mount(bool camera) {
            var night = new Night();
            night.Centering.Setup(c => c.CenterAsync(It.IsAny<Coordinates>(), It.IsAny<IProgress<ApplicationStatus>>(), It.IsAny<CancellationToken>()))
                .ThrowsAsync(camera ? new CameraUnavailableException("The camera is not connected.") : new PlateSolverConfigurationException("No plate solver is set up."));
            night.Target.Add(night.SlewAndCenter());

            Assert.That(await night.RunUntilPausedAsync(), Is.EqualTo("The target is not centered. "
                + (camera ? "The camera is not connected." : "No plate solver is set up.") + " Press Resume to try again"));
        }

        [TestCase(false)]
        [TestCase(true)]
        public async Task An_autofocus_that_fails_pauses_the_run_without_another_slew(bool throws) {
            var night = new Night(Failed(FrameStars.Blurred)).WithAutofocusInThePlan();
            var autofocus = night.Autofocus.Setup(a => a.RunAutofocusAsync(It.IsAny<IProgress<ApplicationStatus>>(), It.IsAny<CancellationToken>()))
                .Callback(() => night.Calls.Add("focus"));
            if (throws) {
                autofocus.ThrowsAsync(new InvalidOperationException("the focuser is gone."));
            } else {
                autofocus.ReturnsAsync(false);
                night.Autofocus.SetupGet(a => a.LastFailure).Returns(new AutofocusFailure("the focuser is gone"));
            }
            night.Target.Add(night.SlewAndCenter());

            Assert.That(await night.RunUntilPausedAsync(), Is.EqualTo($"The target is not centered. {BlurredText} Autofocus did not work "
                + "(the focuser is gone). Check the focuser and the sky. Press Resume to try again"));
            Assert.That(night.Calls, Is.EqualTo(TryAndFocus));
        }

        [Test]
        public async Task Blurred_stars_without_a_focuser_pause_the_run_at_once() {
            var night = new Night(Failed(FrameStars.Blurred)).WithAutofocusInThePlan();
            night.Autofocus.SetupGet(a => a.CurrentFocus).Returns((FocusPlace?)null);
            night.Target.Add(night.SlewAndCenter());

            Assert.That(await night.RunUntilPausedAsync(), Is.EqualTo($"The target is not centered. {BlurredText} Focus the telescope. Press Resume to try again"));
            Assert.That(night.Calls, Is.EqualTo(OneTry));
        }

        [Test]
        public async Task A_plan_without_autofocus_leaves_the_focuser_alone() {
            var night = new Night(Failed(FrameStars.Blurred));
            night.Target.Add(new RunAutofocus(night.Autofocus.Object) { Status = SequenceEntityStatus.DISABLED });
            night.Target.Add(night.SlewAndCenter());

            await night.RunUntilPausedAsync();

            Assert.That(night.Calls, Is.EqualTo(OneTry));
        }

        [TestCase(true)]
        [TestCase(false)]
        public async Task An_autofocus_trigger_counts_as_autofocus_in_the_plan(bool switchedOn) {
            var night = new Night(Failed(FrameStars.Blurred), Failed(FrameStars.Blurred));
            var trigger = new AutofocusAfterExposures { Status = switchedOn ? SequenceEntityStatus.CREATED : SequenceEntityStatus.DISABLED };
            trigger.TriggerRunner.Add(new RunAutofocus(night.Autofocus.Object)); // as a plan file has it
            night.Target.Add(trigger);
            night.Target.Add(night.SlewAndCenter());

            await night.RunUntilPausedAsync();

            Assert.That(night.Calls, Is.EqualTo(switchedOn ? FocusBetweenTwoTries : OneTry));
        }

        [Test]
        public async Task A_pause_that_comes_during_the_autofocus_holds_the_next_slew() {
            var night = new Night(Failed(FrameStars.Blurred), CenteringResult.Ok).WithAutofocusInThePlan();
            night.Autofocus.Setup(a => a.RunAutofocusAsync(It.IsAny<IProgress<ApplicationStatus>>(), It.IsAny<CancellationToken>()))
                .Callback(() => { night.Calls.Add("focus"); night.Gate.RequestPause(PauseKind.AwaitingUser); }).ReturnsAsync(true);
            night.Target.Add(night.SlewAndCenter());

            var run = night.Root.Run(night.Said, CancellationToken.None);
            await night.UntilPausedAsync();
            await Task.Delay(200);
            Assert.That(night.Calls, Is.EqualTo(TryAndFocus), "the mount must not move under a pause");
            night.Gate.Resume();
            await run.WaitAsync(TimeSpan.FromSeconds(10));

            Assert.That(night.Calls, Is.EqualTo(FocusThenSlew), "a park may have moved the mount meanwhile");
        }

        [Test]
        public async Task A_pause_that_came_during_the_go_to_holds_the_autofocus_too() {
            var night = new Night(CenteringResult.Ok).WithAutofocusInThePlan();
            var paused = false;
            night.Centering.Setup(c => c.CenterAsync(It.IsAny<Coordinates>(), It.IsAny<IProgress<ApplicationStatus>>(), It.IsAny<CancellationToken>()))
                .ReturnsAsync(() => {
                    night.Calls.Add("go to");
                    if (!paused) { night.Gate.RequestPause(PauseKind.AwaitingUser); }
                    paused = true;
                    return Failed(FrameStars.Blurred);
                });
            night.Target.Add(night.SlewAndCenter());

            var run = night.Root.Run(night.Said, CancellationToken.None);
            await night.UntilPausedAsync();
            await Task.Delay(200);
            Assert.That(night.Calls, Is.EqualTo(OneTry), "the focuser must not move under a pause");
            night.Gate.Resume();
            await run.WaitAsync(TimeSpan.FromSeconds(10));

            Assert.That(night.Calls, Is.EqualTo(FocusAfterTheSecondTry));
        }

        [Test]
        public async Task A_step_that_does_not_pause_fails_at_once_and_focuses_nothing() {
            var night = new Night(Failed(FrameStars.Blurred)).WithAutofocusInThePlan();
            var goTo = night.SlewAndCenter();
            goTo.ErrorBehavior = InstructionErrorBehavior.SkipToSequenceEndInstructions;
            night.Target.Add(goTo);

            await night.Root.Run(night.Said, CancellationToken.None).WaitAsync(TimeSpan.FromSeconds(10));

            Assert.That((night.Gate.IsPauseRequested, goTo.Status), Is.EqualTo((false, SequenceEntityStatus.FAILED)));
            Assert.That(night.Calls, Is.EqualTo(OneTry));
        }

        // ─── a run that is stopped ───

        [TestCase(InstructionErrorBehavior.SkipInstructionSetOnError)]
        [TestCase(InstructionErrorBehavior.SkipToSequenceEndInstructions)]
        public async Task A_stopped_run_ends_the_go_to_without_a_reason_or_a_pause(InstructionErrorBehavior onError) {
            using var stop = new CancellationTokenSource();
            var night = new Night();
            night.Centering.Setup(c => c.CenterAsync(It.IsAny<Coordinates>(), It.IsAny<IProgress<ApplicationStatus>>(), It.IsAny<CancellationToken>()))
                .Returns(async () => {
                    night.Calls.Add("go to");
                    await stop.CancelAsync();
                    return Failed(FrameStars.Usable);
                });
            var goTo = night.SlewAndCenter();
            goTo.ErrorBehavior = onError;
            night.Target.Add(goTo);

            await Night.EndAsync(night.Root.Run(night.Said, stop.Token));

            Assert.That((night.Gate.IsPauseRequested, night.Calls.Count), Is.EqualTo((false, 1)));
            Assert.That(goTo.Status, Is.Not.EqualTo(SequenceEntityStatus.FAILED), "the go-to did not fail: it was stopped");
            Assert.That(night.Said.All, Is.Empty);
        }

        // ─── the other steps that share the rule ───

        [Test]
        public async Task Center_and_rotate_focuses_blurred_stars_too_also_in_a_copy() {
            var night = new Night(Failed(FrameStars.Blurred), CenteringResult.Ok).WithAutofocusInThePlan();
            var step = new CenterAndRotate(night.Centering.Object, autofocusExecutor: night.Autofocus.Object) { Coordinates = Somewhere() };
            night.Target.Add((ISequenceItem)step.Clone());

            await night.Root.Run(night.Said, CancellationToken.None).WaitAsync(TimeSpan.FromSeconds(10));

            Assert.That(night.Calls, Is.EqualTo(FocusBetweenTwoTries));
        }

        [TestCase(true, 137.5)]
        [TestCase(false, null)]
        public async Task Center_and_rotate_keeps_its_angle_after_the_autofocus(bool rotator, double? angle) {
            var night = new Night(CenteringResult.Ok).WithAutofocusInThePlan();
            night.Centering.Setup(c => c.CenterAndRotateAsync(It.IsAny<Coordinates>(), It.IsAny<double>(), It.IsAny<IProgress<ApplicationStatus>>(), It.IsAny<CancellationToken>()))
                .ReturnsAsync(new CenteringResult(CenteringStep.Rotate, FrameStars.Blurred));
            night.Centering.Setup(c => c.CenterAsync(It.IsAny<Coordinates>(), It.IsAny<IProgress<ApplicationStatus>>(), It.IsAny<CancellationToken>()))
                .ReturnsAsync(Failed(FrameStars.Blurred));
            var turns = Mock.Of<IRotatorMediator>(r => r.GetInfo() == new RotatorInfo { Connected = rotator });
            night.Target.Add(new CenterAndRotate(night.Centering.Object, turns, night.Autofocus.Object) { Coordinates = Somewhere(), PositionAngle = 137.5 });

            await night.Root.Run(night.Said, CancellationToken.None).WaitAsync(TimeSpan.FromSeconds(10));

            night.Centering.Verify(c => c.CenterAgainAsync(It.IsAny<Coordinates>(), angle, It.IsAny<IProgress<ApplicationStatus>>(), It.IsAny<CancellationToken>()), Times.Once);
        }

        [Test]
        public async Task A_copied_slew_step_keeps_its_autofocus() {
            var night = new Night(Failed(FrameStars.Blurred), CenteringResult.Ok).WithAutofocusInThePlan();
            night.Target.Add((ISequenceItem)night.SlewAndCenter().Clone());

            await night.Root.Run(night.Said, CancellationToken.None).WaitAsync(TimeSpan.FromSeconds(10));

            Assert.That(night.Calls, Is.EqualTo(FocusBetweenTwoTries));
        }

        [Test]
        public async Task Center_after_drift_focuses_blurred_stars_too_also_in_a_copy() {
            var night = new Night(Failed(FrameStars.Blurred), CenteringResult.Ok).WithAutofocusInThePlan();
            var trigger = (CenterAfterDriftTrigger)new CenterAfterDriftTrigger(centeringExecutor: night.Centering.Object, autofocusExecutor: night.Autofocus.Object) {
                Coordinates = Somewhere(),
            }.Clone();

            await trigger.Execute(night.Target, night.Said, CancellationToken.None).WaitAsync(TimeSpan.FromSeconds(10));

            Assert.That(night.Calls, Is.EqualTo(FocusBetweenTwoTries));
        }

        [Test]
        public async Task Center_after_drift_in_a_plan_without_autofocus_pauses_at_once() {
            var night = new Night(Failed(FrameStars.Blurred), CenteringResult.Ok);
            var trigger = new CenterAfterDriftTrigger(centeringExecutor: night.Centering.Object, autofocusExecutor: night.Autofocus.Object) { Coordinates = Somewhere() };

            var recentre = trigger.Execute(night.Target, night.Said, CancellationToken.None);
            await night.UntilPausedAsync();
            Assert.That(night.Calls, Is.EqualTo(OneTry));
            Assert.That(night.Said.All[^1], Does.Contain(BlurredText));
            night.Gate.Resume();
            await recentre.WaitAsync(TimeSpan.FromSeconds(10));
        }

        [Test]
        public async Task The_daemons_own_steps_come_with_the_autofocus() {
            var night = new Night(Failed(FrameStars.Blurred), CenteringResult.Ok, Failed(FrameStars.Blurred), CenteringResult.Ok, Failed(FrameStars.Blurred), CenteringResult.Ok)
                .WithAutofocusInThePlan();
            var factory = HeadlessSequencerFactory.WithDefaults(telescopeMediator: night.Mount.Object, centeringExecutor: night.Centering.Object, autofocusExecutor: night.Autofocus.Object);
            var slew = factory.GetItem<SlewScopeToRaDec>()!;
            (slew.Coordinates, slew.Center) = (Somewhere(), true);
            var rotate = factory.GetItem<CenterAndRotate>()!;
            rotate.Coordinates = Somewhere();
            var drift = factory.GetTrigger<CenterAfterDriftTrigger>()!;
            drift.Coordinates = Somewhere();
            night.Target.Add(slew);
            night.Target.Add(rotate);

            await night.Root.Run(night.Said, CancellationToken.None).WaitAsync(TimeSpan.FromSeconds(10));
            await drift.Execute(night.Target, night.Said, CancellationToken.None).WaitAsync(TimeSpan.FromSeconds(10));

            Assert.That(night.Calls.Count(c => c == "focus"), Is.EqualTo(3));
        }

        // ─── the whole way, from drawn frames through the real solve loop ───

        private sealed class SolvesOnlyFocused(Func<bool> focused) : IScaleSearchSolver {
            private int _runs;
            public int Runs => _runs;

            public Task<PlateSolveResult> SolveAsync(IImageData source, PlateSolveParameter parameter, IProgress<ApplicationStatus>? progress, CancellationToken canceltoken) {
                _runs++;
                return Task.FromResult(focused() ? new PlateSolveResult { Success = true, Coordinates = Somewhere().Coordinates } : new PlateSolveResult { Success = false });
            }
        }

        /// <summary>The night's frames: 5 tries in the profile, stars far out of focus until an autofocus.</summary>
        private static (Night Night, SolvesOnlyFocused Solver, Func<int> Frames, Func<int> Slews) BlurredNight() {
            var night = new Night();
            var focused = false;
            int frames = 0, slews = 0;
            var solver = new SolvesOnlyFocused(() => focused);
            var blurred = DrawnSky.Image(DrawnSky.Frame(discRadius: 24));
            var imaging = new Mock<IImagingMediator>();
            imaging.Setup(i => i.CaptureAndPrepareImage(It.IsAny<CaptureSequence>(), It.IsAny<PrepareImageParameters>(), It.IsAny<CancellationToken>(), It.IsAny<IProgress<ApplicationStatus>>()))
                .ReturnsAsync(() => { frames++; return Mock.Of<IRenderedImage>(i => i.RawImageData == blurred); });
            night.Mount.Setup(m => m.GetCurrentPosition()).Returns(Somewhere().Coordinates);
            var dome = Mock.Of<IDomeMediator>(d => d.GetInfo() == new DomeInfo { Connected = false });
            async Task<CenteringResult> Center(Coordinates target, IProgress<ApplicationStatus> progress, CancellationToken token) {
                var centering = new CenteringSolver(solver, solver, imaging.Object, night.Mount.Object, Mock.Of<IFilterWheelMediator>(), dome, Mock.Of<IDomeFollower>());
                var result = await centering.Center(new CaptureSequence(), new CenterSolveParameter {
                    Asker = MoveAsker.Center, Coordinates = target, Threshold = 1, Attempts = 5, SearchRadius = 30, FocalLength = 544, PixelSize = 3.76, Binning = 1,
                    StarCheck = StarCheck.StopWhenBlurred,
                }, null, progress, token);
                return result.Success ? CenteringResult.Ok : new CenteringResult(CenteringStep.Centre, result.Stars);
            }
            night.Centering.Setup(c => c.CenterAsync(It.IsAny<Coordinates>(), It.IsAny<IProgress<ApplicationStatus>>(), It.IsAny<CancellationToken>()))
                .Returns<Coordinates, IProgress<ApplicationStatus>, CancellationToken>((target, progress, token) => { slews++; return Center(target, progress, token); });
            night.Centering.Setup(c => c.CenterAgainAsync(It.IsAny<Coordinates>(), It.IsAny<double?>(), It.IsAny<IProgress<ApplicationStatus>>(), It.IsAny<CancellationToken>()))
                .Returns<Coordinates, double?, IProgress<ApplicationStatus>, CancellationToken>((target, _, progress, token) => Center(target, progress, token));
            night.Autofocus.Setup(a => a.RunAutofocusAsync(It.IsAny<IProgress<ApplicationStatus>>(), It.IsAny<CancellationToken>()))
                .Callback(() => { night.Calls.Add("focus"); focused = true; }).ReturnsAsync(true);
            return (night, solver, () => frames, () => slews);
        }

        [Test]
        public async Task A_blurred_night_takes_one_picture_and_says_the_stars_are_blurred() {
            var (night, solver, frames, slews) = BlurredNight();
            night.Target.Add(night.SlewAndCenter());

            var said = await night.RunUntilPausedAsync();

            Assert.That(said, Does.Contain(BlurredText).And.Not.Contain("mount"));
            Assert.That((frames(), slews()), Is.EqualTo((1, 1)), "ten pictures and two slews on the night");
            Assert.That(solver.Runs, Is.LessThanOrEqualTo(5), "fifty solver runs on the night");
        }

        [Test]
        public async Task A_blurred_night_with_autofocus_in_the_plan_goes_on_by_itself() {
            var (night, _, frames, slews) = BlurredNight();
            night.WithAutofocusInThePlan().Target.Add(night.SlewAndCenter());

            await night.Root.Run(night.Said, CancellationToken.None).WaitAsync(TimeSpan.FromSeconds(30));

            Assert.That((frames(), slews(), night.Gate.IsPauseRequested), Is.EqualTo((2, 1, false)));
        }
    }
}
