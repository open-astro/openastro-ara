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
using OpenAstroAra.Equipment.Model;
using OpenAstroAra.Sequencer.Conditions;
using OpenAstroAra.Sequencer.Connections;
using OpenAstroAra.Sequencer.Container;
using OpenAstroAra.Sequencer.Interfaces;
using OpenAstroAra.Sequencer.SequenceItem;
using OpenAstroAra.Sequencer.SequenceItem.Guider;
using OpenAstroAra.Sequencer.SequenceItem.Imaging;
using OpenAstroAra.Sequencer.SequenceItem.Platesolving;
using OpenAstroAra.Sequencer.SequenceItem.Telescope;
using OpenAstroAra.Sequencer.Utility;
using OpenAstroAra.Server.Services;
using System;
using System.Collections.Concurrent;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Test {

    /// <summary>#2362 — a plan that starts guiding once. Center and Rotate stops it while a person turns the camera, and it comes
    /// back however that wait ends, except when the run ends.</summary>
    [TestFixture]
    public partial class GuidingAfterCameraTurnTest {

        private sealed class Step(Action does) : SequenceItem {
            public override Task Execute(IProgress<ApplicationStatus> progress, CancellationToken token) {
                does();
                return Task.CompletedTask;
            }
            public override object Clone() => new Step(does);
        }

        /// <summary>A rig that guides already, with the camera 33° off the plan's angle.</summary>
        private sealed class Night {
            private readonly ConcurrentQueue<string> _record = new();
            private readonly Mock<IImagingRole> _imaging = new();
            private readonly Mock<ITelescopeMediator> _mount = new();
            private Task? _run;

            public Mock<IGuiderRole> Guider { get; } = new();
            public Mock<ICenteringExecutor> Centering { get; } = new();
            public PauseGate Gate { get; } = new();
            public SequenceRootContainer Root { get; }
            public CancellationTokenSource Stop { get; } = new();
            public double CameraAngle { get; set; } = 2;
            public bool HasSet { get; set; } // the target is under the horizon limit
            public bool Guiding { get; set; } = true;
            public DateTimeOffset? GuidingStoppedUtc { get; set; }
            /// <summary>What a start of guiding does before it works.</summary>
            public Func<CancellationToken, Task> AtTheStart { get; set; } = _ => Task.CompletedTask;
            /// <summary>What comes between the guider's stop and its answer.</summary>
            public Func<CancellationToken, Task> AtTheStop { get; set; } = _ => Task.CompletedTask;
            /// <summary>What the mount does in a slew step.</summary>
            public Func<CancellationToken, Task<bool>> Slew { get; set; } = _ => Task.FromResult(true);

            /// <summary>What a centering does before it has its result.</summary>
            public Func<CancellationToken, Task> AtTheCentering { get; set; } = _ => Task.CompletedTask;

            /// <summary>What happened, in order: "stop start frame".</summary>
            public string Record => string.Join(' ', _record);

            public void Note(string what) => _record.Enqueue(what);

            public Night() {
                Root = new SequenceRootContainer { PauseGate = Gate };
                _mount.Setup(m => m.GetInfo()).Returns(new TelescopeInfo { Connected = true, CanFindHome = true });
                _mount.Setup(m => m.ParkTelescope(It.IsAny<IProgress<ApplicationStatus>>(), It.IsAny<MoveAsker>(), It.IsAny<CancellationToken>()))
                    .Callback(() => Note("park")).ReturnsAsync(true);
                _mount.Setup(m => m.FindHome(It.IsAny<IProgress<ApplicationStatus>>(), It.IsAny<MoveAsker>(), It.IsAny<CancellationToken>()))
                    .Callback(() => Note("home")).ReturnsAsync(true);
                _mount.Setup(m => m.SlewToCoordinatesAsync(It.IsAny<Coordinates>(), It.IsAny<MoveAsker>(), It.IsAny<CancellationToken>()))
                    .Returns((Coordinates _, MoveAsker _, CancellationToken token) => Slew(token));
                _mount.Setup(m => m.SlewToTopocentricCoordinates(It.IsAny<TopocentricCoordinates>(), It.IsAny<MoveAsker>(), It.IsAny<CancellationToken>()))
                    .Returns((TopocentricCoordinates _, MoveAsker _, CancellationToken token) => Slew(token));
                Guider.Setup(g => g.GetReading()).Returns(() => new GuiderReading(true, GuidingStoppedUtc));
                Guider.Setup(g => g.StopGuidingAsync(It.IsAny<CancellationToken>())).Returns(async (CancellationToken token) => {
                    if (!Guiding) {
                        await AtTheStop(token);
                        return false;
                    }
                    Note("stop");
                    (Guiding, GuidingStoppedUtc) = (false, DateTimeOffset.UtcNow);
                    await AtTheStop(token);
                    return true;
                });
                Guider.Setup(g => g.StartGuidingAsync(false, It.IsAny<IProgress<ApplicationStatus>>(), It.IsAny<CancellationToken>()))
                    .Returns(async (bool _, IProgress<ApplicationStatus> _, CancellationToken token) => {
                        await AtTheStart(token);
                        Note("start");
                        (Guiding, GuidingStoppedUtc) = (true, null);
                    });
                Centering.Setup(c => c.CenterAsync(It.IsAny<Coordinates>(), It.IsAny<IProgress<ApplicationStatus>>(), It.IsAny<CancellationToken>()))
                    .Returns(async (Coordinates _, IProgress<ApplicationStatus> _, CancellationToken token) => {
                        await AtTheCentering(token);
                        return HasSet
                            ? throw new TargetBelowHorizonException("The target is under the horizon limit.")
                            : new CenteringResult(Camera: new CameraAngle(CameraAngle, 1));
                    });
                _imaging.Setup(i => i.CaptureImage(It.IsAny<CaptureSequence>(), It.IsAny<CancellationToken>(), It.IsAny<IProgress<ApplicationStatus>?>(), It.IsAny<string>()))
                    .Callback((CaptureSequence s, CancellationToken _, IProgress<ApplicationStatus>? _, string _) => Note(s.ImageType))
                    .Returns(Task.CompletedTask);
            }

            public SequentialContainer Target(params ISequenceItem[] afterTheGoTo) {
                var target = new SequentialContainer { Name = "target" };
                target.Add(new CenterAndRotate(Centering.Object, guider: Guider.Object) {
                    Coordinates = new InputCoordinates(new Coordinates(Angle.ByHours(0.71), Angle.ByDegree(41.3), Epoch.J2000)), PositionAngle = 35,
                    ErrorBehavior = InstructionErrorBehavior.SkipInstructionSetOnError, // as the app writes it
                });
                foreach (var item in afterTheGoTo) {
                    target.Add(item);
                }
                Root.Add(target);
                return target;
            }

            public TakeExposure Frame(string type = "LIGHT") {
                var camera = new Mock<ICameraRole>();
                camera.Setup(c => c.GetReading()).Returns(new CameraReading(true));
                return new TakeExposure(camera.Object, _imaging.Object) { ExposureTime = 300, ImageType = type };
            }

            public StopGuiding StopGuidingStep() => new(Guider.Object);

            public StartGuiding StartGuidingStep() => new(Guider.Object);

            public ParkScope Park() => new(_mount.Object, Guider.Object);

            public FindHome Home() => new(_mount.Object, Guider.Object);

            public SlewScopeToRaDec SlewToTarget() => new(_mount.Object, Guider.Object);

            public SlewScopeToAltAz SlewToAltAz() => new(new HeadlessProfileService(), _mount.Object, Guider.Object);

            public Step Marker(string what) => new(() => Note(what));

            public void Start() => _run = Root.Run(new Progress<ApplicationStatus>(), Stop.Token);

            public async Task UntilItAsksForTheCamera() {
                Start();
                await Until(() => Gate.IsPauseRequested && Gate.CameraTurns.Pending is not null, "the run asks for the camera");
                Assert.That(Record, Is.EqualTo("stop"));
            }

            public Task UntilGuidingDoesNotStart() =>
                Until(() => Gate.IsPauseRequested && Gate.PendingKind == PauseKind.AwaitingUser && Gate.CameraTurns.Pending is null, "the run waits for the user");

            public static async Task Until(Func<bool> seen, string what) {
                for (var i = 0; i < 500 && !seen(); i++) {
                    await Task.Delay(10);
                }
                Assert.That(seen(), Is.True, what);
            }

            public async Task Skip() {
                var skipped = 0;
                await Until(() => (skipped += Root.SkipCurrentRunningItems()) > 0, "a step to skip");
            }

            public async Task UntilEnd() {
                try {
                    await _run!.WaitAsync(TimeSpan.FromSeconds(10));
                } catch (OperationCanceledException) when (Stop.IsCancellationRequested) {
                    // a stop
                }
            }
        }

        [Test]
        public async Task After_a_Skip_guiding_starts_once_before_the_next_light_frame() {
            var night = new Night();
            night.Target(night.Frame("DARK"), night.Marker("step"), night.Frame(), night.Frame());

            await night.UntilItAsksForTheCamera();
            await night.Skip();
            night.Gate.Resume();
            await night.UntilEnd();

            Assert.That(night.Record, Is.EqualTo("stop DARK step start LIGHT LIGHT"));
        }

        [Test]
        public async Task After_a_Skip_guiding_starts_before_a_light_frame_in_a_parallel_block() {
            var night = new Night();
            var parallel = new ParallelContainer();
            parallel.Add(night.Frame());
            night.Target(parallel);

            await night.UntilItAsksForTheCamera();
            await night.Skip();
            night.Gate.Resume();
            await night.UntilEnd();

            Assert.That(night.Record, Is.EqualTo("stop start LIGHT"));
        }

        /// <summary>The safety pause for unsafe weather is the same pause, on top of the question.</summary>
        [Test]
        public async Task After_a_Pause_and_Resume_the_step_starts_guiding_again() {
            var night = new Night();
            night.Target(night.Marker("step"), night.Frame());

            await night.UntilItAsksForTheCamera();
            night.Gate.RequestPause(PauseKind.User);
            await Task.Delay(200);
            Assert.That(night.Record, Is.EqualTo("stop"), "nothing guides while the run is paused");
            night.CameraAngle = 35;
            night.Gate.Resume();
            await night.UntilEnd();

            Assert.That(night.Record, Is.EqualTo("stop start step LIGHT"));
        }

        [TestCase(false)]
        [TestCase(true)] // Skip, and then Stop before Resume
        public async Task A_Stop_never_starts_guiding(bool skippedFirst) {
            var night = new Night();
            night.Target(night.Frame());

            await night.UntilItAsksForTheCamera();
            if (skippedFirst) {
                await night.Skip();
            }
            await night.Stop.CancelAsync();
            night.Gate.Resume();
            await night.UntilEnd();

            Assert.That(night.Record, Is.EqualTo("stop"));
        }

        [Test]
        public async Task A_plan_that_ends_without_another_light_frame_leaves_guiding_off() {
            var night = new Night();
            night.Target(night.Frame("DARK"), night.Marker("park"));

            await night.UntilItAsksForTheCamera();
            await night.Skip();
            night.Gate.Resume();
            await night.UntilEnd();

            Assert.That(night.Record, Is.EqualTo("stop DARK park"));
        }

        [Test]
        public async Task After_a_target_that_set_the_next_target_is_guided() {
            var night = new Night();
            night.Target(night.Frame());
            var next = new SequentialContainer { Name = "next" };
            next.Add(night.Frame());
            night.Root.Add(next);

            await night.UntilItAsksForTheCamera();
            night.HasSet = true;
            night.Gate.Resume();
            await night.UntilEnd();

            Assert.That(night.Record, Is.EqualTo("stop start LIGHT"), "no frame of the first target, a guided one of the next");
        }

        [Test]
        public async Task A_Stop_Guiding_step_after_the_Skip_keeps_guiding_off() {
            var night = new Night();
            night.Target(night.StopGuidingStep(), night.Frame());

            await night.UntilItAsksForTheCamera();
            await night.Skip();
            night.Gate.Resume();
            await night.UntilEnd();

            Assert.That(night.Record, Is.EqualTo("stop LIGHT"));
        }

        [TestCase(true)]
        [TestCase(false)]
        public async Task A_plan_that_parks_or_goes_home_after_the_Skip_keeps_guiding_off(bool park) {
            var night = new Night();
            night.Target(park ? night.Park() : night.Home(), night.Frame());

            await night.UntilItAsksForTheCamera();
            await night.Skip();
            night.Gate.Resume();
            await night.UntilEnd();

            Assert.That(night.Record, Is.EqualTo(park ? "stop park LIGHT" : "stop home LIGHT"));
        }

        [Test]
        public async Task A_later_go_to_does_not_start_guiding_before_a_dark() {
            var night = new Night();
            night.Target();
            night.Target(night.Frame("DARK"));

            await night.UntilItAsksForTheCamera();
            await night.Skip();
            night.CameraAngle = 35;
            night.Gate.Resume();
            await night.UntilEnd();

            Assert.That(night.Record, Is.EqualTo("stop DARK"));
        }

        [Test]
        public async Task A_loop_that_stops_guiding_after_the_skipped_step_stays_without_guiding() {
            var night = new Night();
            var target = night.Target(night.StopGuidingStep(), night.Frame());
            target.Add(new LoopCondition { Iterations = 2 });

            await night.UntilItAsksForTheCamera();
            await night.Skip();
            night.CameraAngle = 35;
            night.Gate.Resume();
            await night.UntilEnd();

            Assert.That(night.Record, Is.EqualTo("stop LIGHT LIGHT"));
        }

        [TestCase(true)]
        [TestCase(false)]
        public async Task Guiding_that_a_person_started_and_stopped_meanwhile_stays_off(bool skip) {
            var night = new Night();
            night.Target(night.Frame());

            await night.UntilItAsksForTheCamera();
            night.GuidingStoppedUtc = DateTimeOffset.UtcNow.AddMinutes(1); // from the panel
            if (skip) {
                await night.Skip();
            } else {
                night.CameraAngle = 35;
            }
            night.Gate.Resume();
            await night.UntilEnd();

            Assert.That(night.Record, Is.EqualTo("stop LIGHT"));
        }

        [TestCase(true)]
        [TestCase(false)]
        public async Task A_guider_that_does_not_start_pauses_the_run_until_Resume_or_a_Skip(bool resume) {
            var night = new Night { AtTheStart = _ => throw new GuidingNotStartedException("no star", endedForGood: true) };
            night.Target(night.Frame(), night.Frame());

            await night.UntilItAsksForTheCamera();
            await night.Skip();
            night.Gate.Resume();
            await night.UntilGuidingDoesNotStart();
            Assert.That(night.Record, Is.EqualTo("stop"));
            if (resume) {
                night.AtTheStart = _ => Task.CompletedTask;
            } else {
                await night.Skip();
            }
            night.Gate.Resume();
            await night.UntilEnd();

            Assert.That(night.Record, Is.EqualTo(resume ? "stop start LIGHT LIGHT" : "stop LIGHT"), "the skipped light is the only frame lost");
        }

        /// <summary>Skip says "without guiding" once, to whichever step tried to start it.</summary>
        [TestCase("center and rotate")] // after a plain Resume
        [TestCase("start guiding")] // the plan's own step, after a Skip of the question
        [TestCase("slew to target")] // after a Skip of the question; somebody started guiding, and the slew stopped it
        [TestCase("slew to alt/az")]
        public async Task A_Skip_of_the_step_that_cannot_start_guiding_is_not_asked_again_at_the_light(string step) {
            var night = new Night { AtTheStart = _ => throw new GuidingNotStartedException("no star", endedForGood: true) };
            var somebodyGuides = new Step(() => (night.Guiding, night.GuidingStoppedUtc) = (true, null));
            night.Target(step switch {
                "start guiding" => [night.StartGuidingStep(), night.Frame(), night.Frame()],
                "slew to target" => [somebodyGuides, night.SlewToTarget(), night.Frame(), night.Frame()],
                "slew to alt/az" => [somebodyGuides, night.SlewToAltAz(), night.Frame(), night.Frame()],
                _ => [night.Frame(), night.Frame()],
            });
            var questionIsSkipped = step != "center and rotate";

            await night.UntilItAsksForTheCamera();
            if (questionIsSkipped) {
                await night.Skip();
            }
            night.CameraAngle = 35;
            night.Gate.Resume();
            await night.UntilGuidingDoesNotStart();
            await night.Skip();
            night.Gate.Resume();
            await night.UntilEnd();

            Assert.That(night.Record, Is.EqualTo(step.StartsWith("slew", StringComparison.Ordinal) ? "stop stop LIGHT LIGHT" : "stop LIGHT LIGHT"));
        }

        [Test]
        public async Task A_Pause_while_guiding_starts_again_starts_it_after_Resume() {
            var began = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
            var night = new Night { AtTheStart = async token => { began.TrySetResult(); await Task.Delay(Timeout.Infinite, token); } };
            night.Target(night.Frame());

            await night.UntilItAsksForTheCamera();
            await night.Skip();
            night.Gate.Resume();
            await began.Task.WaitAsync(TimeSpan.FromSeconds(10));
            night.AtTheStart = _ => Task.CompletedTask;
            night.Gate.RequestPause(FrameInterrupt.All);
            night.Gate.Resume();
            await night.UntilEnd();

            Assert.That(night.Record, Is.EqualTo("stop start LIGHT"));
        }

        /// <summary>The start can calibrate for minutes, and a flip can become due meanwhile.</summary>
        [Test]
        public async Task The_meridian_flip_is_asked_again_after_guiding_started() {
            var night = new Night();
            var flip = new Mock<IMeridianFlipTrigger>();
            flip.SetupGet(t => t.Status).Returns(SequenceEntityStatus.CREATED);
            flip.Setup(t => t.ShouldTrigger(It.IsAny<ISequenceItem?>(), It.IsAny<ISequenceItem?>())).Returns(() => night.Guiding && night.Record.EndsWith("start", StringComparison.Ordinal));
            flip.Setup(t => t.Run(It.IsAny<ISequenceContainer>(), It.IsAny<IProgress<ApplicationStatus>>(), It.IsAny<CancellationToken>()))
                .Callback(() => night.Note("flip")).Returns(Task.CompletedTask);
            night.Target(night.Frame()).Triggers.Add(flip.Object);

            await night.UntilItAsksForTheCamera();
            await night.Skip();
            night.Gate.Resume();
            await night.UntilEnd();

            Assert.That(night.Record, Is.EqualTo("stop start flip LIGHT"));
        }
    }
}