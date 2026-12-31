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
using OpenAstroAra.Core.Model;
using OpenAstroAra.Equipment.Model;
using OpenAstroAra.PlateSolving;
using OpenAstroAra.Sequencer.Connections;
using OpenAstroAra.Sequencer.Container;
using OpenAstroAra.Sequencer.SequenceItem.Autofocus;
using OpenAstroAra.Sequencer.SequenceItem.Imaging;
using OpenAstroAra.Sequencer.SequenceItem.Utility;
using OpenAstroAra.Sequencer.Serialization;
using OpenAstroAra.Server.Contracts;
using OpenAstroAra.Server.Services;
using System;
using System.Collections.Concurrent;
using System.Linq;
using System.Text.Json;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Test {

    /// <summary>#2449 — Resume centers the target again before the plan goes on. The mount moves, so guiding stops first, and the
    /// run starts it again before its next light frame.</summary>
    [TestFixture]
    public class SequencerResumeGuidingTest {

        private static readonly Guid Plan = Guid.NewGuid();

        /// <summary>A plan on one target, with a rig that writes down what it does.</summary>
        private sealed class Rig {
            private readonly ConcurrentQueue<string> _record = new();
            private readonly HeadlessSequencerFactory _factory;
            private JsonElement _body;

            public SequencerService Service { get; }
            public bool Guiding { get; set; } = true;
            public Exception? GuiderFault { get; set; }
            public Exception? CameraFault { get; set; }
            public Func<CancellationToken, Task<PlateSolveResult>> Center { get; set; } = _ => Task.FromResult(new PlateSolveResult { Success = true });

            /// <summary>What happened, in order: "stop center start LIGHT".</summary>
            public string Record => string.Join(' ', _record);

            public Rig() {
                DateTimeOffset? stoppedUtc = null;
                var guider = new Mock<IGuiderPort>();
                guider.Setup(g => g.GetReading()).Returns(() => new GuiderReading(true, stoppedUtc));
                guider.Setup(g => g.StopGuidingAsync(It.IsAny<CancellationToken>())).ReturnsAsync(() => {
                    if (GuiderFault is { } fault) {
                        throw fault;
                    }
                    if (!Guiding) {
                        return false;
                    }
                    _record.Enqueue("stop");
                    (Guiding, stoppedUtc) = (false, DateTimeOffset.UtcNow);
                    return true;
                });
                guider.Setup(g => g.StartGuidingAsync(false, It.IsAny<IProgress<ApplicationStatus>>(), It.IsAny<CancellationToken>()))
                    .Callback(() => {
                        _record.Enqueue("start");
                        (Guiding, stoppedUtc) = (true, null);
                    }).Returns(Task.CompletedTask);
                var camera = new Mock<ICameraRole>();
                camera.Setup(c => c.GetReading()).Returns(new CameraReading(true));
                var imaging = new Mock<IImagingRole>();
                imaging.Setup(i => i.CaptureImage(It.IsAny<CaptureSequence>(), It.IsAny<CancellationToken>(), It.IsAny<IProgress<ApplicationStatus>?>(), It.IsAny<string>()))
                    .Returns((CaptureSequence s, CancellationToken _, IProgress<ApplicationStatus>? _, string _) => {
                        if (CameraFault is { } fault) {
                            return Task.FromException(fault);
                        }
                        _record.Enqueue(s.ImageType);
                        return Task.CompletedTask;
                    });
                var centering = new Mock<ICenteringService>();
                centering.Setup(c => c.CenterOnTarget(It.IsAny<Coordinates>(), It.IsAny<CenterOptions>(), It.IsAny<IProgress<PlateSolveProgress>?>(),
                        It.IsAny<IProgress<ApplicationStatus>?>(), It.IsAny<CancellationToken>()))
                    .Returns((Coordinates _, CenterOptions _, IProgress<PlateSolveProgress>? _, IProgress<ApplicationStatus>? _, CancellationToken token) => {
                        _record.Enqueue("center");
                        return Center(token);
                    });
                var autofocus = new Mock<IAutofocusExecutor>();
                autofocus.Setup(a => a.RunAutofocusAsync(It.IsAny<IProgress<ApplicationStatus>>(), It.IsAny<CancellationToken>()))
                    .Callback(() => _record.Enqueue("focus")).ReturnsAsync(true);
                _factory = HeadlessSequencerFactory.WithDefaults(guider: guider.Object, camera: camera.Object, imaging: imaging.Object);
                var store = new Mock<ISequenceService>();
                store.Setup(s => s.GetAsync(Plan, It.IsAny<CancellationToken>()))
                    .ReturnsAsync(() => new SequenceDto(Plan, "Test", null, DateTimeOffset.UnixEpoch, DateTimeOffset.UnixEpoch, _body, null));
                Service = new SequencerService(new SequenceBodyDeserializer(_factory), sequencesResolver: () => store.Object,
                    centeringResolver: () => centering.Object, autofocusResolver: () => autofocus.Object, guiderResolver: () => guider.Object);
            }

            private TakeExposure Light() {
                var light = (TakeExposure)_factory.Items.OfType<TakeExposure>().First().Clone();
                (light.ExposureTime, light.ImageType) = (1, "LIGHT");
                return light;
            }

            /// <summary>Starts a plan that waits a second and then takes a light, on its own or in a parallel block.</summary>
            public async Task StartAsync(bool parallel = false) {
                var target = new DeepSkyObjectContainer(new HeadlessProfileService()) { Name = "M 31" };
                target.Target.InputCoordinates = new InputCoordinates(new Coordinates(Angle.ByHours(0.7123), Angle.ByDegree(41.269), Epoch.J2000));
                target.Items.Add(new WaitForTimeSpan { Time = 1 });
                if (parallel) {
                    var block = new ParallelContainer();
                    block.Items.Add(Light());
                    target.Items.Add(block);
                } else {
                    target.Items.Add(Light());
                }
                var root = new SequentialContainer { Name = "plan" };
                root.Items.Add(target);
                using var doc = JsonDocument.Parse(new SequenceJsonConverter(_factory).Serialize(root));
                _body = doc.RootElement.Clone();
                await Service.StartAsync(Plan, new SequenceStartRequestDto(false, null, false), null, CancellationToken.None);
                await Until(SequenceRunState.Running);
            }

            public async Task PauseAsync() {
                await Service.PauseAsync(Plan, null, CancellationToken.None);
                await Until(SequenceRunState.Paused);
            }

            public async Task ResumeAsync(bool recenter = true, bool refocus = false) =>
                await Service.ResumeAsync(Plan, new SequenceResumeRequestDto(Recenter: recenter, Refocus: refocus), null, CancellationToken.None);

            public async Task Until(SequenceRunState state) {
                SequenceRunState? now = null;
                for (var i = 0; i < 500 && now != state; i++) {
                    now = (await Service.GetRunStateAsync(Plan, CancellationToken.None))?.State;
                    await Task.Delay(10);
                }
                Assert.That(now, Is.EqualTo(state));
            }
        }

        [TestCase(true, true, "stop center start LIGHT")]
        [TestCase(true, false, "stop center start LIGHT")] // the run owes guiding whatever the re-center did
        [TestCase(false, true, "center LIGHT")]
        public async Task Resume_re_centers_without_guiding_and_brings_back_only_what_was_on(bool guiding, bool centers, string record) {
            var rig = new Rig { Guiding = guiding, Center = _ => Task.FromResult(new PlateSolveResult { Success = centers }) };
            await rig.StartAsync();
            await rig.PauseAsync();

            await rig.ResumeAsync();
            await rig.Until(SequenceRunState.Completed);

            Assert.That(rig.Record, Is.EqualTo(record));
        }

        [Test]
        public async Task A_Resume_that_only_focuses_leaves_guiding_on() {
            var rig = new Rig();
            await rig.StartAsync();
            await rig.PauseAsync();

            await rig.ResumeAsync(recenter: false, refocus: true);
            await rig.Until(SequenceRunState.Completed);

            Assert.That(rig.Record, Is.EqualTo("focus LIGHT"));
        }

        [Test]
        public async Task A_guider_that_cannot_be_asked_does_not_hold_the_Resume_up() {
            var rig = new Rig { GuiderFault = new TimeoutException("no answer") };
            await rig.StartAsync();
            await rig.PauseAsync();

            await rig.ResumeAsync();
            await rig.Until(SequenceRunState.Completed);

            Assert.That(rig.Record, Is.EqualTo("center LIGHT"));
        }

        [Test]
        public async Task A_Stop_during_the_re_center_of_a_Resume_never_starts_guiding() {
            var began = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
            var rig = new Rig {
                Center = async token => {
                    began.TrySetResult();
                    await Task.Delay(Timeout.Infinite, token);
                    return new PlateSolveResult { Success = true };
                },
            };
            await rig.StartAsync();
            await rig.PauseAsync();
            await rig.ResumeAsync();
            await began.Task.WaitAsync(TimeSpan.FromSeconds(10));

            await rig.Service.AbortAsync(Plan, null, CancellationToken.None);
            await rig.Until(SequenceRunState.Stopped);

            Assert.That(rig.Record, Is.EqualTo("stop center"));
        }

        /// <summary>The frame waits inside itself until the camera is back, and Resume centers meanwhile.</summary>
        [TestCase(false)]
        [TestCase(true)]
        public async Task A_light_that_waited_for_the_camera_is_guided_again_after_the_re_center(bool parallel) {
            var rig = new Rig { CameraFault = new CameraUnavailableException("The camera is gone.") };
            await rig.StartAsync(parallel);
            await rig.Until(SequenceRunState.PausedAwaitingUser);
            rig.CameraFault = null;

            await rig.ResumeAsync();
            await rig.Until(SequenceRunState.Completed);

            Assert.That(rig.Record, Is.EqualTo("stop center start LIGHT"));
        }
    }
}
