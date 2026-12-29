#region "copyright"

/*
    Copyright (c) 2026 Open Astro and the OpenAstro Ara contributors

    This file is part of OpenAstro Ara (forked from N.I.N.A.).

    This Source Code Form is subject to the terms of the Mozilla Public
    License, v. 2.0. If a copy of the MPL was not distributed with this
    file, You can obtain one at http://mozilla.org/MPL/2.0/.
*/

#endregion "copyright"

using Microsoft.Extensions.Logging.Abstractions;
using Moq;
using NUnit.Framework;
using OpenAstroAra.Astrometry;
using OpenAstroAra.Core.Enums;
using OpenAstroAra.Core.Model;
using OpenAstroAra.Equipment.Equipment.MyTelescope;
using OpenAstroAra.Equipment.Interfaces.Mediator;
using OpenAstroAra.Equipment.Model;
using OpenAstroAra.PlateSolving;
using OpenAstroAra.Sequencer.Connections;
using OpenAstroAra.Sequencer.Container;
using OpenAstroAra.Sequencer.Interfaces;
using OpenAstroAra.Sequencer.SequenceItem.Autofocus;
using OpenAstroAra.Sequencer.SequenceItem.Guider;
using OpenAstroAra.Sequencer.SequenceItem.Imaging;
using OpenAstroAra.Sequencer.SequenceItem.Platesolving;
using OpenAstroAra.Sequencer.SequenceItem.Telescope;
using OpenAstroAra.Sequencer.SequenceItem.Utility;
using OpenAstroAra.Sequencer.Serialization;
using OpenAstroAra.Sequencer.Trigger.MeridianFlip;
using OpenAstroAra.Sequencer.Utility;
using OpenAstroAra.Server.Contracts;
using OpenAstroAra.Server.Services;
using System;
using System.Collections.Concurrent;
using System.Linq;
using System.Text.Json;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Test {

    /// <summary>#2406 — the flip is on, the plan waits for a person, and the target comes to the pause before the meridian. Real:
    /// the sequencer, the flip trigger and the watch. The mount, the camera, centering and the flip itself only record.</summary>
    [TestFixture]
    public class SequencerMeridianStopTest {

        private const double Lst = 3; // hours

        private sealed class Rig {
            private readonly TaskCompletionSource _frameEnds = new(TaskCreationOptions.RunContinuationsAsynchronously);
            private volatile bool _frameStarted;

            public Guid Plan { get; } = Guid.NewGuid();
            /// <summary>What the rig was asked, in order.</summary>
            public ConcurrentQueue<string> Log { get; } = new();
            public string LogText => string.Join(", ", Log);
            public ConcurrentQueue<NotificationDto> Notices { get; } = new();
            public TelescopeInfo Mount { get; } = new() {
                Connected = true, TrackingEnabled = true, SiderealTime = Lst, SideOfPier = PierSide.pierWest,
            };
            public bool MountTakesTrackingOn { get; set; } = true;
            public bool TrackingIsConfirmed { get; set; } = true;
            public double CameraAngle { get; set; } = 2.6;
            public bool GoToFails { get; set; }
            public bool Guiding { get; set; }
            public bool GuiderRefuses { get; set; }
            public bool GuiderIsStarting { get; set; }
            /// <summary>The flip fails and leaves the mount in its park, as the real one does.</summary>
            public bool FlipFails { get; set; }
            /// <summary>The mount's stops so far, all by the weather's park.</summary>
            public long WeatherParks { get; set; }
            public bool MountTakesTrackingOff { get; set; } = true;
            public (Coordinates Target, TimeSpan Wait)? FlippedTo { get; private set; }
            public ConcurrentQueue<bool> FramesGuided { get; } = new();
            public Action? OnGoTo { get; set; }
            public Action? OnRecenter { get; set; }
            /// <summary>The step that runs until a pause ends it: "go-to", "autofocus" or "guider start".</summary>
            public string? RunsUntilPaused { get; set; }
            public Func<Task>? DuringFlip { get; set; }
            public Action? WhileStopping { get; set; }
            /// <summary>Runs in the middle of the daemon's own resume, which looks at the sky first.</summary>
            public Action? WhenTheSkyIsAsked { get; set; }
            public SequencerService Service { get; }
            public MeridianStopWatch Watch { get; }

            /// <param name="waits">What the plan waits for: "pause" (the person's), "prompt" (the plan's own step), "camera"
            /// (turned by hand), "go-to" and "go-to by altitude" (one that failed), "guiding" (it did not start), "cover" (a prompt
            /// before the go-to), "in the go-to", "in the autofocus" and "in the guider start" (the person's Pause while that step runs).</param>
            /// <param name="frameType">What the plan takes.</param>
            /// <param name="appPlan">As the app builds it: a go-to and Start Guiding in the target's block, and the flip trigger on the
            /// "Imaging" block after them.</param>
            /// <param name="twoTargets">Guiding starts once, and the prompt stands between two targets with a flip trigger each. With
            /// <paramref name="appPlan"/>: a second target, and a prompt in it.</param>
            /// <param name="targetFromTheMeridian">Where the target is at the start of the night, in hours of right ascension.</param>
            public Rig(string waits, string frameType = "LIGHT", bool appPlan = false, bool twoTargets = false, double targetFromTheMeridian = 0.1) {
                ToTheMeridian(minutes: 24);
                GoToFails = waits.StartsWith("go-to", StringComparison.Ordinal);
                GuiderRefuses = waits == "guiding";
                RunsUntilPaused = StepOf(waits);
                var telescope = new Mock<ITelescopeMediator>();
                telescope.Setup(m => m.GetInfo()).Returns(() => new() { // a reading does not change after it was taken
                    Connected = Mount.Connected, TrackingEnabled = Mount.TrackingEnabled, AtPark = Mount.AtPark, SideOfPier = Mount.SideOfPier, Slewing = Mount.Slewing,
                    SiderealTime = Mount.SiderealTime, Coordinates = Mount.Coordinates, TimeToMeridianFlip = Mount.TimeToMeridianFlip,
                });
                telescope.Setup(m => m.GetCurrentPosition()).Returns(() => Mount.Coordinates!);
                var stops = telescope.As<IMountMotionControl>();
                stops.Setup(m => m.AbortEpoch).Returns(() => WeatherParks);
                stops.Setup(m => m.AbortReasonsSince(It.IsAny<long>())).Returns((long since) => [.. Enumerable.Repeat(MountStopReasons.SafetyPark, (int)(WeatherParks - since))]);
                stops.Setup(m => m.HoldGoTosAfterStopSince(It.IsAny<long>())).Returns(Mock.Of<IDisposable>());
                telescope.Setup(m => m.UnparkTelescope(It.IsAny<IProgress<ApplicationStatus>>(), It.IsAny<CancellationToken>())).ReturnsAsync(() => {
                    Log.Enqueue("unpark");
                    Mount.AtPark = false;
                    return true;
                });
                telescope.Setup(m => m.SlewToCoordinatesAsync(It.IsAny<Coordinates>(), It.IsAny<MoveAsker>(), It.IsAny<CancellationToken>())).ReturnsAsync(() => {
                    Log.Enqueue("go back");
                    return Mount.TrackingEnabled = true;
                });
                telescope.Setup(m => m.SetTrackingEnabled(false)).Returns(() => {
                    WhileStopping?.Invoke();
                    Log.Enqueue("tracking off");
                    Mount.TrackingEnabled = false;
                    return true;
                });
                telescope.Setup(m => m.SlewToTopocentricCoordinates(It.IsAny<TopocentricCoordinates>(), It.IsAny<MoveAsker>(), It.IsAny<CancellationToken>())).ReturnsAsync(() => {
                    Log.Enqueue("go-to");
                    return !GoToFails;
                });
                var service = new Mock<ITelescopeService>();
                service.Setup(t => t.TrackingConfirmedTicks).Returns(() => !Mount.TrackingEnabled || Mount.Slewing ? 0 : TrackingIsConfirmed ? 2 : 1);
                service.Setup(t => t.SetTrackingAsync(true, It.IsAny<CancellationToken>())).Returns(() => {
                    Log.Enqueue("tracking on");
                    Mount.TrackingEnabled = MountTakesTrackingOn;
                    return Task.CompletedTask;
                });
                service.Setup(t => t.SetTrackingAsync(false, It.IsAny<CancellationToken>())).Returns(() => {
                    Log.Enqueue("tracking off again");
                    Mount.TrackingEnabled = !MountTakesTrackingOff;
                    return MountTakesTrackingOff ? Task.CompletedTask : Task.FromException(new InvalidOperationException("the mount did not answer"));
                });
                var flip = new Mock<IMeridianFlipExecutor>();
                flip.Setup(e => e.MeridianFlip(It.IsAny<Coordinates>(), It.IsAny<TimeSpan>(), It.IsAny<IProgress<ApplicationStatus>>(), It.IsAny<CancellationToken>()))
                    .Returns(async (Coordinates to, TimeSpan wait, IProgress<ApplicationStatus> _, CancellationToken _) => {
                        Log.Enqueue("flip");
                        FlippedTo = (to, wait);
                        await (DuringFlip?.Invoke() ?? Task.CompletedTask);
                        if (FlipFails) {
                            (Mount.AtPark, Mount.TrackingEnabled) = (true, false);
                            return false;
                        }
                        ToTheMeridian(minutes: 23 * 60);
                        Mount.SideOfPier = PierSide.pierEast;
                        return true;
                    });
                flip.Setup(e => e.StopGuidingBeforeMountMove(It.IsAny<CancellationToken>())).ReturnsAsync(StopGuiding);
                flip.Setup(e => e.RestoreGuiding(It.IsAny<bool>(), It.IsAny<IProgress<ApplicationStatus>>(), It.IsAny<CancellationToken>(), It.IsAny<Func<bool>?>()))
                    .ReturnsAsync(() => {
                        Log.Enqueue("guider start");
                        return Guiding = true;
                    });
                var guider = new Mock<IGuiderPort>();
                guider.SetupStatus(() => new GuiderStatus(true, Guiding));
                guider.Setup(g => g.StopGuidingAsync(It.IsAny<CancellationToken>())).ReturnsAsync(StopGuiding);
                guider.Setup(g => g.IsStartingGuiding).Returns(() => GuiderIsStarting);
                guider.Setup(g => g.StartGuidingAsync(It.IsAny<bool>(), It.IsAny<IProgress<ApplicationStatus>>(), It.IsAny<CancellationToken>())).Returns(async (bool _, IProgress<ApplicationStatus> _, CancellationToken token) => {
                    if (GuiderRefuses) {
                        throw new GuidingNotStartedException("no star", endedForGood: true);
                    }
                    await StepRuns("guider start", token);
                    Guiding = true;
                });
                var goTo = new Mock<ICenteringExecutor>();
                goTo.Setup(e => e.CenterAsync(It.IsAny<Coordinates>(), It.IsAny<IProgress<ApplicationStatus>>(), It.IsAny<CancellationToken>()))
                    .Returns(async (Coordinates _, IProgress<ApplicationStatus> _, CancellationToken token) => {
                        await StepRuns("go-to", token);
                        OnGoTo?.Invoke();
                        return GoToFails ? CenteringResult.Failed(CenteringStep.Slew) : new CenteringResult(Camera: new CameraAngle(CameraAngle, 1));
                    });
                var autofocus = new Mock<IAutofocusExecutor>();
                autofocus.Setup(e => e.RunAutofocusAsync(It.IsAny<IProgress<ApplicationStatus>>(), It.IsAny<CancellationToken>()))
                    .Returns(async (IProgress<ApplicationStatus> _, CancellationToken token) => {
                        await StepRuns("autofocus", token);
                        return true;
                    });
                var recenter = new Mock<ICenteringService>();
                recenter.Setup(c => c.CenterOnTarget(It.IsAny<Coordinates>(), It.IsAny<CenterOptions>(), It.IsAny<IProgress<PlateSolveProgress>>(), It.IsAny<IProgress<ApplicationStatus>>(), It.IsAny<CancellationToken>()))
                    .ReturnsAsync(() => {
                        Log.Enqueue("re-center");
                        OnRecenter?.Invoke();
                        Mount.TrackingEnabled = true; // its go-to does that
                        return new PlateSolveResult { Success = true };
                    });
                var camera = new Mock<ICameraRole>();
                camera.Setup(c => c.GetReading()).Returns(new CameraReading(true));
                var imaging = new Mock<IImagingRole>();
                imaging.Setup(m => m.CaptureImage(It.IsAny<CaptureSequence>(), It.IsAny<CancellationToken>(), It.IsAny<IProgress<ApplicationStatus>>(), It.IsAny<string>()))
                    .Returns(async (CaptureSequence _, CancellationToken token, IProgress<ApplicationStatus> _, string _) => {
                        _frameStarted = true;
                        if (waits == "pause") {
                            await _frameEnds.Task.WaitAsync(token); // the person's Pause ends it, or the test
                        }
                        Log.Enqueue(Mount.TrackingEnabled ? "frame" : "frame on a mount that stands still");
                        FramesGuided.Enqueue(Guiding);
                    });

                var profile = new HeadlessProfileService();
                profile.ActiveProfile.MeridianFlipSettings.AutoFlip = true;
                profile.ActiveProfile.MeridianFlipSettings.PauseTimeBeforeMeridian = 10;
                var factory = HeadlessSequencerFactory.WithDefaults(telescopeMediator: telescope.Object, guider: guider.Object, camera: camera.Object,
                    imaging: imaging.Object, profileService: profile, meridianFlipExecutor: flip.Object, centeringExecutor: goTo.Object, autofocusExecutor: autofocus.Object);
                TakeExposure Frame() {
                    var frame = (TakeExposure)factory.Items.OfType<TakeExposure>().First().Clone();
                    frame.ExposureTime = 1;
                    frame.ImageType = frameType;
                    return frame;
                }
                MeridianFlipTrigger FlipTrigger() => new(profile, telescope.Object, flip.Object);
                InputCoordinates At(double hoursFromTheMeridian) => new(new Coordinates(Angle.ByHours(Lst + hoursFromTheMeridian), Angle.ByDegree(30), Epoch.JNOW).Transform(Epoch.J2000));
                SlewScopeToRaDec GoTo(InputCoordinates place) => new(telescope.Object, guider.Object) { Coordinates = place, Center = true };
                DeepSkyObjectContainer Target(string name, InputCoordinates place) {
                    var target = new DeepSkyObjectContainer(profile) { Name = name };
                    target.Target.TargetName = name;
                    target.Target.InputCoordinates = place;
                    return target;
                }
                var root = new SequentialContainer { Name = "plan" };
                if (twoTargets && !appPlan) {
                    var (first, second) = (Target("M 31", At(0.4)), Target("M 33", At(3)));
                    first.Items.Add(Frame());
                    first.Triggers.Add(FlipTrigger());
                    second.Items.Add(GoTo(At(3)));
                    second.Items.Add(Frame());
                    second.Triggers.Add(FlipTrigger());
                    root.Items.Add(new StartGuiding(guider.Object));
                    root.Items.Add(first);
                    root.Items.Add(new WaitForUser { Text = "Look at the dew" });
                    root.Items.Add(second);
                } else if (appPlan) {
                    SequentialContainer Block(string name, double hoursFromTheMeridian, string asks) {
                        var (block, lights) = (new SequentialContainer { Name = name }, new SequentialContainer { Name = "Imaging" });
                        if (asks == "cover") {
                            block.Items.Add(new WaitForUser { Text = "Take the cover off" });
                        }
                        block.Items.Add(GoTo(At(hoursFromTheMeridian)));
                        if (asks == "prompt") {
                            block.Items.Add(new WaitForUser { Text = "Swap the filter" });
                        } else if (asks == "in the autofocus") {
                            block.Items.Add(new RunAutofocus(autofocus.Object));
                        }
                        block.Items.Add(new StartGuiding(guider.Object));
                        lights.Items.Add(Frame());
                        lights.Items.Add(Frame());
                        lights.Triggers.Add(FlipTrigger());
                        block.Items.Add(lights);
                        return block;
                    }
                    root.Items.Add(Block("M 31", targetFromTheMeridian, waits));
                    if (twoTargets) {
                        root.Items.Add(Block("M 33", 3, "prompt"));
                    }
                } else {
                    var target = Target("M 31", At(targetFromTheMeridian));
                    if (waits == "camera") {
                        target.Items.Add(new CenterAndRotate { Coordinates = target.Target.InputCoordinates.Clone(), PositionAngle = 35 });
                    } else if (waits == "go-to") {
                        target.Items.Add(GoTo(target.Target.InputCoordinates.Clone()));
                    } else if (waits == "go-to by altitude") {
                        target.Items.Add(new SlewScopeToAltAz(profile, telescope.Object, guider.Object));
                    } else if (waits == "prompt") {
                        target.Items.Add(new WaitForUser { Text = "Swap the filter" });
                    } else if (StepOf(waits) is { } step) {
                        target.Items.Add(GoTo(target.Target.InputCoordinates.Clone()));
                        if (step == "autofocus") {
                            target.Items.Add(new RunAutofocus(autofocus.Object));
                        } else if (step == "guider start") {
                            target.Items.Add(new StartGuiding(guider.Object));
                        }
                    }
                    target.Items.Add(Frame());
                    target.Items.Add(Frame());
                    target.Triggers.Add(FlipTrigger());
                    root.Items.Add(target);
                }
                using var doc = JsonDocument.Parse(new SequenceJsonConverter(factory).Serialize(root));
                var body = doc.RootElement.Clone();
                var store = new Mock<ISequenceService>();
                store.Setup(s => s.GetAsync(Plan, It.IsAny<CancellationToken>()))
                    .ReturnsAsync(new SequenceDto(Plan, "Test", null, DateTimeOffset.UnixEpoch, DateTimeOffset.UnixEpoch, body, null));
                var notifications = new Mock<INotificationService>();
                notifications.Setup(n => n.CreateAsync(It.IsAny<NotificationDto>(), It.IsAny<CancellationToken>()))
                    .Callback<NotificationDto, CancellationToken>((n, _) => Notices.Enqueue(n)).Returns(Task.CompletedTask);
                Service = new SequencerService(new SequenceBodyDeserializer(factory), sequencesResolver: () => store.Object,
                    notifications: notifications.Object, centeringResolver: () => recenter.Object,
                    telescopeResolver: () => telescope.Object, telescopeServiceResolver: () => service.Object, guiderResolver: () => guider.Object, safetyReactionResolver: () => {
                        WhenTheSkyIsAsked?.Invoke();
                        return null;
                    }) {
                    TrackingConfirmTimeout = TimeSpan.FromSeconds(1),
                };
                var profiles = new InMemoryProfileStore();
                profiles.PutSafetyPolicies(profiles.GetSafetyPolicies() with { MeridianFlipAuto = true, MeridianPauseMin = 10 });
                Watch = new MeridianStopWatch(profiles, telescope.Object, () => Service, null, NullLogger<MeridianStopWatch>.Instance, notifications: notifications.Object);
            }

            private static string? StepOf(string waits) => waits.StartsWith("in the ", StringComparison.Ordinal) ? waits["in the ".Length..] : null;

            private async Task StepRuns(string step, CancellationToken token) {
                Log.Enqueue(step);
                if (RunsUntilPaused == step) {
                    await Task.Delay(Timeout.Infinite, token);
                }
            }

            private bool StopGuiding() {
                var was = Guiding;
                Guiding = false;
                if (was) {
                    Log.Enqueue("guider stop");
                }
                return was;
            }

            public void ToTheMeridian(double minutes) {
                Mount.Coordinates = new Coordinates(Angle.ByHours(Mount.SiderealTime + minutes / 60), Angle.ByDegree(30), Epoch.JNOW);
                Mount.TimeToMeridianFlip = (minutes + 10) / 60; // the service counts to the latest flip, 10 minutes after the meridian
            }

            /// <summary>The sky goes on over a mount that stands still, 9 minutes before the meridian.</summary>
            public void HoursPassOverTheStoppedMount(double hours) {
                Mount.SiderealTime += hours;
                ToTheMeridian(minutes: 9);
            }

            public void EndTheFrames() => _frameEnds.TrySetResult();

            public async Task<SequenceRunStateDto> Until(Func<SequenceRunStateDto, bool> reached) {
                SequenceRunStateDto? s = null;
                for (var i = 0; i < 500; i++) {
                    s = await Service.GetRunStateAsync(Plan, CancellationToken.None);
                    if (s is not null && reached(s)) {
                        return s;
                    }
                    await Task.Delay(20);
                }
                Assert.Fail($"the run stays {s?.State}: {s?.CurrentInstructionDescription}. {LogText}");
                return s!;
            }

            public Task<SequenceRunStateDto> Until(SequenceRunState state) => Until(s => s.State == state);

            public Task<OperationAcceptedDto> Start() =>
                Service.StartAsync(Plan, new SequenceStartRequestDto(false, null, false), null, CancellationToken.None);

            public Task<OperationAcceptedDto> Resume(SequenceResumeRequestDto? how = null) => Service.ResumeAsync(Plan, how, null, CancellationToken.None);

            /// <summary>Starts the plan and lets it come to its wait, 24 minutes before the meridian.</summary>
            public async Task<SequenceRunState> UntilItWaits(string waits) {
                await Start();
                if (waits == "pause") {
                    await Until(_ => _frameStarted);
                    await Service.PauseAsync(Plan, null, CancellationToken.None);
                } else if (StepOf(waits) is { } step) {
                    await Until(_ => Log.Contains(step));
                    await Service.PauseAsync(Plan, null, CancellationToken.None);
                    RunsUntilPaused = null;
                }
                return (await Until(s => s.State is SequenceRunState.Paused or SequenceRunState.PausedAwaitingUser)).State;
            }

            /// <summary>The watch stopped the mount 9 minutes before the meridian; the log starts empty from here.</summary>
            public async Task StoppedWhileItWaits(string waits) {
                await UntilItWaits(waits);
                ToTheMeridian(minutes: 9);
                await Watch.TickAsync(CancellationToken.None);
                Assert.That(Mount.TrackingEnabled, Is.False);
                Log.Clear();
            }
        }

        [TestCase("pause")]
        [TestCase("prompt")]
        [TestCase("camera")]
        [TestCase("go-to")]
        [TestCase("go-to by altitude")]
        public async Task The_mount_stops_before_the_meridian_while_the_plan_waits_for_a_person_and_Resume_flips_first(string waits) {
            var rig = new Rig(waits) { Guiding = true };
            var state = await rig.UntilItWaits(waits);
            await rig.Watch.TickAsync(CancellationToken.None);
            Assert.That(rig.Mount.TrackingEnabled, Is.True, "24 minutes before the meridian");
            rig.Log.Clear();

            rig.ToTheMeridian(minutes: 9);
            await rig.Watch.TickAsync(CancellationToken.None);

            Assert.That(rig.Mount.TrackingEnabled, Is.False);
            Assert.That(rig.Log.First(), Is.EqualTo("tracking off"), "nothing slews or parks");
            Assert.That(rig.Guiding, Is.False, "a guider that chases the star would push the mount on");
            Assert.That((await rig.Service.GetRunStateAsync(rig.Plan, CancellationToken.None))!.State, Is.EqualTo(state), "the plan stays paused");
            Assert.That(rig.Notices.Count(n => n.RelatedEntityId == NotificationConditions.MeridianLimit), Is.EqualTo(1));

            rig.Log.Clear();
            (rig.CameraAngle, rig.GoToFails) = (35, false);
            rig.EndTheFrames();
            await rig.Resume();
            await rig.Until(SequenceRunState.Completed);

            Assert.That(rig.LogText, Does.StartWith("tracking on, flip, "));
            Assert.That(rig.Log, Has.None.EqualTo("re-center"), "the flip centers by itself");
            Assert.That(rig.Log.Count(e => e == "frame"), Is.EqualTo(2), rig.LogText);
            Assert.That(rig.Guiding, Is.True, "guiding is back for the frames. " + rig.LogText);
        }

        [TestCase("runs")]
        [TestCase("flips")]
        [TestCase("daemon pause")]
        [TestCase("star lost")]
        [TestCase("resuming")]
        public async Task A_mount_whose_plan_does_not_wait_for_a_person_is_left_alone(string what) {
            var rig = new Rig("pause");
            var goesOn = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
            if (what == "flips") {
                rig.DuringFlip = () => goesOn.Task;
                rig.ToTheMeridian(minutes: 9);
            } else if (what == "resuming") {
                await rig.StoppedWhileItWaits("pause");
                rig.TrackingIsConfirmed = false; // Resume looks for the tracking until its limit
                rig.Service.TrackingConfirmTimeout = TimeSpan.FromMinutes(1);
                await rig.Resume();
                await rig.Until(_ => rig.Mount.TrackingEnabled);
                rig.ToTheMeridian(minutes: 24);
                await rig.Watch.TickAsync(CancellationToken.None); // a new approach: the watch may stop the mount again
            }
            if (what != "resuming") {
                await rig.Start();
                await rig.Until(SequenceRunState.Running);
            }
            if (what == "flips") {
                await rig.Until(_ => rig.Log.Contains("flip"));
                await rig.Service.PauseAsync(rig.Plan, null, CancellationToken.None);
            } else if (what is "daemon pause" or "star lost") {
                var paused = await rig.Service.PauseActiveRunsAsync(adoptable: what == "star lost", interruptFrames: true, CancellationToken.None);
                if (what == "star lost") {
                    rig.Service.LeaveToThePerson(paused, alsoAdoptable: false); // the disk fills up too: the star may still come back
                }
                await rig.Until(SequenceRunState.Paused);
            }
            rig.ToTheMeridian(minutes: 9);

            await rig.Watch.TickAsync(CancellationToken.None);

            Assert.That(rig.Log, Has.None.EqualTo("tracking off"));
            goesOn.TrySetResult();
            rig.EndTheFrames();
            await rig.Service.AbortAsync(rig.Plan, null, CancellationToken.None);
        }

        // A full disk pauses the plan as the weather does, and Dec guiding that ran away as a lost star does, but nothing in Ara
        // ends that pause.
        [TestCase("full disk")]
        [TestCase("Dec guiding ran away")]
        public async Task A_pause_of_the_daemon_that_only_a_person_ends_is_stopped_too_and_no_reaction_takes_the_plan_on_after_it(string why) {
            var runaway = why == "Dec guiding ran away";
            var rig = new Rig("pause");
            await rig.Start();
            await rig.Until(SequenceRunState.Running);
            rig.Service.LeaveToThePerson(await rig.Service.PauseActiveRunsAsync(adoptable: runaway, interruptFrames: true, CancellationToken.None), alsoAdoptable: runaway);
            await rig.Until(SequenceRunState.Paused);
            rig.ToTheMeridian(minutes: 9);

            await rig.Watch.TickAsync(CancellationToken.None);

            Assert.That(rig.Mount.TrackingEnabled, Is.False);
            Assert.That(await rig.Service.ResumeRunsAsync([rig.Plan], CancellationToken.None), Is.Zero, "its frames would show a mount that stands still");
            rig.EndTheFrames();
            await rig.Resume();
            await rig.Until(SequenceRunState.Completed);
            Assert.That(rig.LogText, Does.EndWith("tracking off, tracking on, flip, frame, frame"));
        }

        [TestCase("does not track", "the mount does not track")]
        [TestCase("parked", "the mount is parked")]
        [TestCase("not connected", "the mount is not connected")]
        public async Task No_frame_is_taken_when_tracking_does_not_come_back(string mount, string why) {
            var rig = new Rig("pause");
            await rig.StoppedWhileItWaits("pause");
            rig.EndTheFrames();
            (rig.MountTakesTrackingOn, rig.Mount.AtPark, rig.Mount.Connected) = (false, mount == "parked", mount != "not connected");

            await rig.Resume();

            var held = await rig.Until(SequenceRunState.PausedAwaitingUser);
            Assert.That(held.CurrentInstructionDescription, Is.EqualTo($"Resume could not turn the mount's tracking on: {why}. No frame is taken while the mount stands still. Check the mount, then press Resume"));
            await rig.Until(_ => rig.Notices.Any(n => n.Title == SequencerService.FlipHoldTitle));
            Assert.That(rig.Log, Has.None.Contains("frame"));

            rig.Log.Clear();
            (rig.MountTakesTrackingOn, rig.Mount.AtPark, rig.Mount.Connected) = (true, false, true);
            await rig.Resume();
            await rig.Until(SequenceRunState.Completed);
            Assert.That(rig.LogText, Is.EqualTo("tracking on, flip, frame, frame"));
        }

        // The person who goes to the mount and turns its tracking on has the last word, also after a Resume that could not.
        [TestCase("parked")]
        [TestCase("not connected")]
        [TestCase("not seen to track")]
        public async Task Tracking_that_a_person_turns_on_after_a_Resume_that_could_not_stays_on(string mount) {
            var rig = new Rig("pause");
            await rig.StoppedWhileItWaits("pause");
            (rig.Mount.AtPark, rig.Mount.Connected, rig.TrackingIsConfirmed) = (mount == "parked", mount != "not connected", mount != "not seen to track");
            await rig.Resume();
            await rig.Until(SequenceRunState.PausedAwaitingUser);
            Assert.That(rig.Mount.TrackingEnabled, Is.False, "the plan waits again, and the mount must not track on into the pier");

            (rig.Mount.AtPark, rig.Mount.Connected, rig.Mount.TrackingEnabled) = (false, true, true);
            await rig.Watch.TickAsync(CancellationToken.None);

            Assert.That(rig.Mount.TrackingEnabled, Is.True, "one stop per approach. " + rig.LogText);
            await rig.Service.AbortAsync(rig.Plan, null, CancellationToken.None);
        }

        [Test]
        public async Task A_mount_that_tracks_on_after_a_Resume_that_could_not_is_stopped_again() {
            var rig = new Rig("pause");
            await rig.StoppedWhileItWaits("pause");
            (rig.TrackingIsConfirmed, rig.MountTakesTrackingOff) = (false, false);
            await rig.Resume();
            await rig.Until(SequenceRunState.PausedAwaitingUser);
            Assert.That(rig.Mount.TrackingEnabled, Is.True);

            await rig.Watch.TickAsync(CancellationToken.None);

            Assert.That(rig.Mount.TrackingEnabled, Is.False, rig.LogText);
            await rig.Service.AbortAsync(rig.Plan, null, CancellationToken.None);
        }

        // The app puts the flip trigger on the "Imaging" block, after Start Guiding and the autofocus: the engine asks it there only.
        [TestCase("go-to", 0, "tracking on, flip, go-to, guider start, frame, frame")]
        [TestCase("go-to", 2, "tracking on, go-to, guider start, flip, frame, frame")] // the go-to leads far away from the meridian: no flip before it
        [TestCase("prompt", 0, "tracking on, flip, guider start, frame, frame")]
        [TestCase("prompt", 2, "tracking on, flip, guider start, frame, frame")]
        [TestCase("guiding", 0, "tracking on, flip, guider start, frame, frame")]
        [TestCase("guiding", 2, "tracking on, flip, guider start, frame, frame")]
        public async Task A_plan_that_waits_before_the_block_with_its_flip_flips_before_the_step_it_waited_at(string waits, double hours, string log) {
            var rig = new Rig(waits, appPlan: true);
            await rig.StoppedWhileItWaits(waits);
            rig.HoursPassOverTheStoppedMount(hours);
            (rig.GoToFails, rig.GuiderRefuses) = (false, false);

            await rig.Resume();
            await rig.Until(SequenceRunState.Completed);

            Assert.That(rig.LogText, Is.EqualTo(log));
            Assert.That(rig.FlippedTo!.Value.Target.RA, Is.EqualTo(Lst + 0.1).Within(0.05), "to the plan's target, not to where the mount stood");
            if (hours > 0) {
                Assert.That(rig.FlippedTo!.Value.Wait, Is.EqualTo(TimeSpan.Zero), "the target is long past the meridian");
            }
        }

        // The step that asked or failed runs again after the flip, so its go-to is still to come when the flip is due. The place where
        // the mount stood is no target: 21 minutes later the target is 6 degrees from there and can be flipped to at once.
        [TestCase("camera", false, 0.35, 0)]
        [TestCase("go-to", false, 0.35, 0)]
        [TestCase("go-to", true, 0.35, 0)]
        [TestCase("camera", false, 0.15, 2)] // 3 minutes past the meridian, and the flip waits for the profile's 5
        [TestCase("go-to", false, 0.15, 2)]
        public async Task A_flip_before_the_go_to_of_the_step_that_waited_goes_to_the_plans_target(string waits, bool appPlan, double hours, double waitMinutes) {
            var rig = new Rig(waits, appPlan: appPlan);
            await rig.StoppedWhileItWaits(waits);
            rig.HoursPassOverTheStoppedMount(hours);
            (rig.CameraAngle, rig.GoToFails) = (35, false);

            await rig.Resume();
            await rig.Until(SequenceRunState.Completed);

            Assert.That(rig.LogText, Does.StartWith("tracking on, flip, go-to, "));
            var (target, wait) = rig.FlippedTo!.Value;
            Assert.That(target.Transform(Epoch.JNOW).RA, Is.EqualTo(Lst + 0.1).Within(0.01), "the mount stood at " + (Lst + hours + 0.15));
            Assert.That(wait.TotalMinutes, Is.EqualTo(waitMinutes).Within(0.2));
        }

        // The person's Pause stops the step in hand, and it stands as one that has not run: the plan is on its target all the same.
        [TestCase("in the go-to", true, 0, "tracking on, flip, go-to, guider start, frame, frame")]
        [TestCase("in the go-to", false, 0, "tracking on, flip, go-to, frame, frame")]
        [TestCase("in the go-to", true, 2, "tracking on, go-to, guider start, flip, frame, frame")] // it leads far away from the meridian
        [TestCase("in the go-to", false, 2, "tracking on, go-to, flip, frame, frame")]
        [TestCase("in the autofocus", true, 0, "tracking on, flip, autofocus, guider start, frame, frame")]
        [TestCase("in the autofocus", false, 0, "tracking on, flip, autofocus, frame, frame")]
        [TestCase("in the guider start", true, 0, "tracking on, flip, guider start, frame, frame")]
        [TestCase("in the guider start", false, 0, "tracking on, flip, guider start, frame, frame")]
        public async Task A_plan_that_a_person_paused_in_a_step_flips_before_that_step_runs_again(string waits, bool appPlan, double hours, string log) {
            var rig = new Rig(waits, appPlan: appPlan);
            await rig.StoppedWhileItWaits(waits);
            rig.HoursPassOverTheStoppedMount(hours);

            await rig.Resume();
            await rig.Until(SequenceRunState.Completed);

            Assert.That(rig.LogText, Is.EqualTo(log));
            Assert.That(rig.FlippedTo!.Value.Target.Transform(Epoch.JNOW).RA, Is.EqualTo(Lst + 0.1).Within(0.01), "to the plan's target");
        }

        // Pause again while the first Resume still looks for the tracking. That Pause stops the step that asked or failed.
        [TestCase("camera", false, "tracking on, flip, go-to, frame, frame")]
        [TestCase("go-to", false, "tracking on, flip, go-to, frame, frame")]
        [TestCase("go-to", true, "tracking on, flip, go-to, guider start, frame, frame")]
        [TestCase("guiding", true, "tracking on, flip, guider start, frame, frame")]
        public async Task A_Pause_during_the_Resume_and_another_Resume_flip_first_too(string waits, bool appPlan, string log) {
            var rig = new Rig(waits, appPlan: appPlan);
            await rig.StoppedWhileItWaits(waits);
            (rig.CameraAngle, rig.GoToFails, rig.GuiderRefuses) = (35, false, false);
            rig.TrackingIsConfirmed = false;
            rig.Service.TrackingConfirmTimeout = TimeSpan.FromMinutes(1);
            await rig.Resume();
            await rig.Until(_ => rig.Mount.TrackingEnabled);
            await rig.Service.PauseAsync(rig.Plan, null, CancellationToken.None);
            rig.TrackingIsConfirmed = true;
            await rig.Until(SequenceRunState.Paused);
            await rig.Watch.TickAsync(CancellationToken.None);
            Assert.That(rig.Mount.TrackingEnabled, Is.False, "the plan waits again. " + rig.LogText);
            rig.Log.Clear();

            await rig.Resume();
            await rig.Until(SequenceRunState.Completed);

            Assert.That(rig.LogText, Is.EqualTo(log));
        }

        // No flip is due where the person left the mount. The re-center takes it back to the target, and there one is.
        [TestCase("go-to", "tracking on, re-center, flip, go-to, guider start, frame, frame")]
        [TestCase("in the go-to", "tracking on, re-center, flip, go-to, guider start, frame, frame")]
        [TestCase("prompt", "tracking on, re-center, flip, guider start, frame, frame")]
        [TestCase("guiding", "tracking on, re-center, flip, guider start, frame, frame")]
        public async Task A_mount_that_a_person_moved_away_flips_right_after_the_re_center(string waits, string log) {
            var rig = new Rig(waits, appPlan: true);
            await rig.StoppedWhileItWaits(waits);
            (rig.GoToFails, rig.GuiderRefuses) = (false, false);
            rig.ToTheMeridian(minutes: 60);
            rig.OnRecenter = () => rig.ToTheMeridian(minutes: 6);

            await rig.Resume();
            await rig.Until(SequenceRunState.Completed);

            Assert.That(rig.LogText, Is.EqualTo(log));
        }

        // The person looked at a star near the meridian, and the watch stopped the mount there. A flip is due for that place, but the
        // plan's target crosses the meridian later: the flip would be refused, and at every later Resume again.
        [TestCase("pause", false, 108, "tracking on, re-center, frame, frame")]
        [TestCase("in the autofocus", false, 108, "tracking on, re-center, autofocus, frame, frame")]
        [TestCase("in the autofocus", true, 108, "tracking on, re-center, autofocus, guider start, frame, frame")]
        [TestCase("in the guider start", true, 108, "tracking on, re-center, guider start, frame, frame")]
        [TestCase("prompt", true, 16, "tracking on, re-center, guider start, frame, frame")]
        public async Task A_mount_that_a_person_moved_nearer_to_the_meridian_goes_back_to_its_target_first(string waits, bool appPlan, int target, string log) {
            var rig = new Rig(waits, appPlan: appPlan, targetFromTheMeridian: target / 60.0);
            await rig.StoppedWhileItWaits(waits);
            rig.EndTheFrames();
            rig.OnRecenter = () => rig.ToTheMeridian(target);

            await rig.Resume();
            await rig.Until(SequenceRunState.Completed);

            Assert.That(rig.LogText, Is.EqualTo(log));
        }

        // The mount stood still for a few minutes only. The target went on and has not crossed yet, but it is nearer to the meridian than
        // the place of the stop: a re-center would take the mount past that place.
        [Test]
        public async Task A_target_that_is_still_before_the_meridian_after_a_short_wait_is_flipped_to_first() {
            var rig = new Rig("prompt", appPlan: true);
            await rig.StoppedWhileItWaits("prompt");
            rig.HoursPassOverTheStoppedMount(0.05);

            await rig.Resume();
            await rig.Until(SequenceRunState.Completed);

            Assert.That(rig.LogText, Is.EqualTo("tracking on, flip, guider start, frame, frame"));
        }

        // The go-to failed, so the mount never left the place before it: the target is still 29 minutes before the meridian. A
        // go-to now would let the mount track to the pier from there, and a flip before the target has crossed is refused.
        [Test]
        public async Task A_flip_before_a_go_to_waits_until_the_target_of_that_go_to_has_crossed_the_meridian() {
            var rig = new Rig("go-to", targetFromTheMeridian: 29.0 / 60);
            await rig.StoppedWhileItWaits("go-to");
            rig.GoToFails = false;

            await rig.Resume();
            await rig.Until(SequenceRunState.Completed);

            Assert.That(rig.LogText, Is.EqualTo("tracking on, flip, go-to, frame, frame"), "no re-center before it");
            var (target, wait) = rig.FlippedTo!.Value;
            Assert.That(target.Transform(Epoch.JNOW).RA, Is.EqualTo(Lst + 29.0 / 60).Within(0.01));
            Assert.That(wait.TotalMinutes, Is.EqualTo(29 + 5).Within(0.2));
        }

        // The mount still stands at another place: a flip there would be for nothing.
        [Test]
        public async Task A_plan_that_waits_before_its_go_to_goes_to_its_target_and_does_not_flip_where_the_mount_stood() {
            var rig = new Rig("cover", appPlan: true);
            await rig.StoppedWhileItWaits("cover");
            rig.OnGoTo = () => rig.ToTheMeridian(minutes: 120);

            await rig.Resume();
            await rig.Until(SequenceRunState.Completed);

            Assert.That(rig.LogText, Is.EqualTo("tracking on, re-center, go-to, guider start, frame, frame"));
        }

        // In a plan that takes its targets in turns the go-to of the last round has run too, and the mount stands at the target before.
        [Test]
        public async Task A_go_to_that_ran_in_the_round_before_is_still_to_come_in_this_one() {
            var goTo = new Mock<ICenteringExecutor>();
            goTo.Setup(e => e.CenterAsync(It.IsAny<Coordinates>(), It.IsAny<IProgress<ApplicationStatus>>(), It.IsAny<CancellationToken>())).ReturnsAsync(new CenteringResult());
            var step = new CenterAndRotate(goTo.Object) { Coordinates = new InputCoordinates(new Coordinates(Angle.ByHours(Lst), Angle.ByDegree(30), Epoch.J2000)) };
            var block = new SequentialContainer();
            block.Add(step);
            await step.Run(new Progress<ApplicationStatus>(), CancellationToken.None);
            Assert.That((step.Status, ItemUtility.HasGoneToItsTarget(block)), Is.EqualTo((SequenceEntityStatus.FINISHED, true)));

            block.ResetAll();

            Assert.That(ItemUtility.HasGoneToItsTarget(block), Is.False);
        }

        [Test]
        public async Task A_flip_that_fails_before_its_block_starts_is_made_up_for_by_the_next_Resume() {
            var rig = new Rig("guiding", appPlan: true) { FlipFails = true };
            await rig.StoppedWhileItWaits("guiding");
            rig.GuiderRefuses = false;
            await rig.Resume();
            await rig.Until(s => s.State == SequenceRunState.PausedAwaitingUser && rig.Mount.AtPark);
            Assert.That(rig.LogText, Is.EqualTo("tracking on, flip"), "nothing goes on with a mount in its park");

            rig.Log.Clear();
            rig.FlipFails = false;
            await rig.Resume();
            await rig.Until(SequenceRunState.Completed);

            Assert.That(rig.LogText, Is.EqualTo("unpark, go back, flip, guider start, frame, frame"));
        }

        // The flip failed before its block started, so that block never starts and its flip stays owed for good.
        [Test]
        public async Task A_flip_that_failed_for_a_skipped_target_does_not_hold_the_next_one() {
            var rig = new Rig("guiding", appPlan: true, twoTargets: true) { FlipFails = true };
            await rig.StoppedWhileItWaits("guiding");
            rig.GuiderRefuses = false;
            rig.OnGoTo = () => {
                rig.ToTheMeridian(minutes: 180);
                rig.Mount.TrackingEnabled = true;
            };
            await rig.Resume();
            await rig.Until(s => s.State == SequenceRunState.PausedAwaitingUser && rig.Mount.AtPark);
            await rig.Service.SkipTargetAsync(rig.Plan, null, CancellationToken.None);
            await rig.Resume();
            await rig.Until(s => s.State == SequenceRunState.PausedAwaitingUser && rig.Log.Contains("go-to"));
            rig.Mount.TrackingEnabled = false;
            rig.Log.Clear();

            await rig.Resume();

            await rig.Until(SequenceRunState.Completed);
            Assert.That(rig.LogText, Is.EqualTo("re-center, guider start, frame, frame"));
        }

        [Test]
        public async Task Guiding_that_stopped_between_two_targets_is_back_for_the_next_one() {
            var rig = new Rig("prompt", twoTargets: true);
            await rig.StoppedWhileItWaits("prompt");
            Assert.That(rig.Guiding, Is.False);
            rig.OnGoTo = () => rig.ToTheMeridian(minutes: 180);

            await rig.Resume();
            await rig.Until(SequenceRunState.Completed);

            Assert.That(rig.FramesGuided, Has.Count.EqualTo(2).And.All.True, rig.LogText);
        }

        // The weather parks the mount and lets the plan go on, while Resume still looks for the tracking.
        [Test]
        public async Task A_Resume_that_the_weather_ends_does_not_leave_the_words_of_a_Resume() {
            var rig = new Rig("pause");
            await rig.StoppedWhileItWaits("pause");
            rig.TrackingIsConfirmed = false;
            rig.Service.TrackingConfirmTimeout = TimeSpan.FromMinutes(1);
            await rig.Resume();
            await rig.Until(_ => rig.Mount.TrackingEnabled);

            rig.WeatherParks++;

            var held = await rig.Until(SequenceRunState.PausedAwaitingUser);
            Assert.That(held.CurrentInstructionDescription, Is.EqualTo("Paused"));
            await rig.Service.AbortAsync(rig.Plan, null, CancellationToken.None);
        }

        // The weather paused the plan while Resume brought the mount back, and took it on again.
        [Test]
        public async Task After_the_daemon_took_the_plan_on_a_later_Resume_is_an_ordinary_one() {
            var rig = new Rig("pause");
            await rig.StoppedWhileItWaits("pause");
            rig.TrackingIsConfirmed = false;
            rig.Service.TrackingConfirmTimeout = TimeSpan.FromMinutes(1);
            await rig.Resume();
            await rig.Until(_ => rig.Mount.TrackingEnabled);
            await rig.Service.PauseActiveRunsAsync(CancellationToken.None);
            rig.TrackingIsConfirmed = true;
            await rig.Until(SequenceRunState.Paused);
            rig.ToTheMeridian(minutes: 60);
            Assert.That(await rig.Service.ResumeRunsAsync([rig.Plan], CancellationToken.None), Is.EqualTo(1));
            await rig.Until(SequenceRunState.Running);
            await rig.Service.PauseAsync(rig.Plan, null, CancellationToken.None);
            await rig.Until(SequenceRunState.Paused);
            rig.Log.Clear();
            rig.EndTheFrames();

            await rig.Resume(new SequenceResumeRequestDto(Recenter: false, Refocus: null));
            await rig.Until(SequenceRunState.Completed);

            Assert.That(rig.LogText, Is.EqualTo("frame, frame"));
        }

        // The person's Resume waited for the guider, so the tracking was not turned on yet when the weather paused the plan.
        [Test]
        public async Task The_daemon_does_not_take_a_plan_on_whose_mount_still_stands() {
            var rig = new Rig("pause");
            await rig.StoppedWhileItWaits("pause");
            rig.GuiderIsStarting = true;
            await rig.Resume();
            await rig.Service.PauseActiveRunsAsync(CancellationToken.None);
            await rig.Until(SequenceRunState.Paused);
            rig.GuiderIsStarting = false;

            Assert.That(await rig.Service.ResumeRunsAsync([rig.Plan], CancellationToken.None), Is.Zero);

            Assert.That((await rig.Service.GetRunStateAsync(rig.Plan, CancellationToken.None))!.State, Is.EqualTo(SequenceRunState.Paused));
            rig.EndTheFrames();
            await rig.Resume();
            await rig.Until(SequenceRunState.Completed);
            Assert.That(rig.LogText, Is.EqualTo("tracking on, flip, frame, frame"));
        }

        [Test]
        public async Task With_no_flip_due_Resume_turns_tracking_on_and_centers_again_as_always() {
            var rig = new Rig("pause");
            await rig.StoppedWhileItWaits("pause");
            rig.ToTheMeridian(minutes: 60); // the person moved the mount
            rig.EndTheFrames();

            await rig.Resume(new SequenceResumeRequestDto(Recenter: false, Refocus: null));
            await rig.Until(SequenceRunState.Completed);

            Assert.That(rig.LogText, Is.EqualTo("tracking on, re-center, frame, frame"), "the sky moved on over the mount");
        }

        // Darks need no mount: a cover may be on by now, and the mount in its park.
        [Test]
        public async Task A_plan_with_only_darks_left_goes_on_with_the_mount_parked() {
            var rig = new Rig("pause", frameType: "DARK");
            await rig.StoppedWhileItWaits("pause");
            rig.Mount.AtPark = true;
            rig.EndTheFrames();

            await rig.Resume(new SequenceResumeRequestDto(Recenter: false, Refocus: null));
            await rig.Until(SequenceRunState.Completed);

            Assert.That(rig.Log, Has.None.EqualTo("tracking on"));
        }

        // The person who turned tracking on by hand waits for nothing.
        [TestCase(false)]
        [TestCase(true)] // a moment ago: it is seen to track, and not for long enough yet
        public async Task A_mount_that_a_person_set_tracking_gets_no_second_command_on_Resume(bool justNow) {
            var rig = new Rig("pause");
            await rig.StoppedWhileItWaits("pause");
            rig.Mount.TrackingEnabled = true;
            await rig.Watch.TickAsync(CancellationToken.None);
            Assert.That(rig.Mount.TrackingEnabled, Is.True, "one stop per approach");
            rig.EndTheFrames();
            rig.TrackingIsConfirmed = !justNow;
            rig.Service.TrackingConfirmTimeout = TimeSpan.FromMinutes(1);

            await rig.Resume();
            await Task.Delay(300);
            rig.TrackingIsConfirmed = true;
            await rig.Until(SequenceRunState.Completed);

            Assert.That(rig.LogText, Is.EqualTo("flip, frame, frame"));
        }

        // The person moves the mount from the app and presses Resume before it is there. A driver reads no steady tracking on the way.
        [Test]
        public async Task A_Resume_while_the_persons_own_go_to_runs_waits_for_its_end() {
            var rig = new Rig("pause");
            await rig.StoppedWhileItWaits("pause");
            rig.EndTheFrames();
            rig.Service.TrackingConfirmTimeout = TimeSpan.FromMilliseconds(100);
            (rig.Mount.Slewing, rig.Mount.TrackingEnabled) = (true, true);

            await rig.Resume();
            await Task.Delay(700); // two more looks after the limit
            Assert.That((await rig.Service.GetRunStateAsync(rig.Plan, CancellationToken.None))!.State, Is.EqualTo(SequenceRunState.Running), rig.LogText);
            Assert.That(rig.Log, Is.Empty, "no command in the middle of a slew");

            rig.ToTheMeridian(minutes: 60);
            rig.Mount.Slewing = false;
            await rig.Until(SequenceRunState.Completed);
            Assert.That(rig.LogText, Is.EqualTo("re-center, frame, frame"));
        }

        [Test]
        public async Task A_mount_that_slews_on_and_on_after_a_Resume_leaves_the_plan_paused_with_the_reason() {
            var rig = new Rig("pause");
            await rig.StoppedWhileItWaits("pause");
            rig.Service.SlewEndsLimit = TimeSpan.FromMilliseconds(100);
            rig.Mount.Slewing = true;

            await rig.Resume();

            var held = await rig.Until(SequenceRunState.PausedAwaitingUser);
            Assert.That(held.CurrentInstructionDescription, Does.Contain("the mount is still moving"));
            Assert.That(rig.Log, Is.Empty, "no command in the middle of a slew");
            await rig.Service.AbortAsync(rig.Plan, null, CancellationToken.None);
        }

        // Guiding is back after a Dec runaway, and the daemon takes the plan on in the moment of the stop.
        [Test]
        public async Task A_stop_while_the_daemon_takes_the_plan_on_leaves_the_mount_to_the_plan() {
            var rig = new Rig("pause");
            await rig.Start();
            await rig.Until(SequenceRunState.Running);
            rig.Service.LeaveToThePerson(await rig.Service.PauseActiveRunsAsync(adoptable: true, interruptFrames: true, CancellationToken.None), alsoAdoptable: true);
            await rig.Until(SequenceRunState.Paused);
            rig.ToTheMeridian(minutes: 9);
            Task? stop = null;
            rig.WhenTheSkyIsAsked = () => {
                if (stop is null) {
                    stop = Task.Run(() => rig.Watch.TickAsync(CancellationToken.None));
                    stop.Wait(TimeSpan.FromMilliseconds(300)); // time enough for a stop that waits for nobody
                }
            };

            var resumed = await rig.Service.ResumeRunsAsync([rig.Plan], CancellationToken.None);
            await stop!;

            Assert.That((resumed, rig.Mount.TrackingEnabled), Is.EqualTo((1, true)), rig.LogText);
            rig.EndTheFrames();
            await rig.Service.AbortAsync(rig.Plan, null, CancellationToken.None);
        }

        [Test]
        public async Task A_stop_and_a_Resume_at_the_same_moment_leave_a_mount_that_tracks() {
            var rig = new Rig("pause");
            await rig.UntilItWaits("pause");
            rig.ToTheMeridian(minutes: 9);
            rig.EndTheFrames();
            Task? resume = null;
            rig.WhileStopping = () => {
                resume = Task.Run(() => rig.Resume());
                Thread.Sleep(300); // the mount is slow to answer, and the person presses Resume just now
            };

            await rig.Watch.TickAsync(CancellationToken.None);
            await resume!;
            await rig.Until(SequenceRunState.Completed);

            Assert.That(rig.LogText, Is.EqualTo("tracking off, tracking on, flip, frame, frame"));
        }
    }
}
