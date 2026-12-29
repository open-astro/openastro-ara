#region "copyright"

/*
    Copyright (c) 2026 Open Astro and the OpenAstro Ara contributors

    This file is part of OpenAstro Ara (forked from N.I.N.A.).

    This Source Code Form is subject to the terms of the Mozilla Public
    License, v. 2.0. If a copy of the MPL was not distributed with this
    file, You can obtain one at http://mozilla.org/MPL/2.0/.
*/

#endregion "copyright"

using Microsoft.Extensions.DependencyInjection;
using Microsoft.Extensions.Logging.Abstractions;
using Moq;
using NUnit.Framework;
using OpenAstroAra.Astrometry;
using OpenAstroAra.Core.Model;
using OpenAstroAra.Equipment.Equipment.MyTelescope;
using OpenAstroAra.Equipment.Interfaces.Mediator;
using OpenAstroAra.PlateSolving;
using OpenAstroAra.Sequencer.Connections;
using OpenAstroAra.Sequencer.Container;
using OpenAstroAra.Sequencer.SequenceItem.Platesolving;
using OpenAstroAra.Sequencer.SequenceItem.Utility;
using OpenAstroAra.Sequencer.Serialization;
using OpenAstroAra.Sequencer.Utility;
using OpenAstroAra.Server.Contracts;
using OpenAstroAra.Server.Contracts.Refusals;
using OpenAstroAra.Server.Contracts.WsEvents;
using OpenAstroAra.Server.Services;
using System;
using System.Collections.Concurrent;
using System.Linq;
using System.Text.Json;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Test {

    /// <summary>#2344 — what the rig says and takes while a run waits for the camera to be turned.</summary>
    [TestFixture]
    public class SequencerCameraTurnTest {

        private sealed class Rig : IDisposable {
            public Guid Plan { get; } = Guid.NewGuid();
            public double CameraAngle { get; set; } = 2.6;
            public int GoTos;
            /// <summary>The mount at the target: every go-to turns its tracking on, as the telescope service does.</summary>
            public TelescopeInfo Mount { get; } = new() {
                Connected = true, TrackingEnabled = true, SiderealTime = 3, Coordinates = new Coordinates(Angle.ByHours(3.4), Angle.ByDegree(30), Epoch.JNOW),
            };
            public Mock<ICenteringService> Centering { get; } = new();
            public Mock<IRotationAssistService> Readout { get; } = new();
            public ConcurrentQueue<NotificationDto> Notifications { get; } = new();
            public ConcurrentQueue<JsonElement> Paused { get; } = new();
            public ConcurrentQueue<JsonElement> Resumed { get; } = new();
            public UnattendedShutdownService Shutdown { get; } = new();
            public SequencerService Service { get; }

            public Rig(params (string Name, double Angle)[] more) {
                var executor = new Mock<ICenteringExecutor>();
                executor.Setup(e => e.CenterAsync(It.IsAny<Coordinates>(), It.IsAny<IProgress<ApplicationStatus>>(), It.IsAny<CancellationToken>()))
                    .ReturnsAsync(() => {
                        Interlocked.Increment(ref GoTos);
                        Mount.TrackingEnabled = true;
                        return new CenteringResult(Camera: new CameraAngle(CameraAngle, 1));
                    });
                var factory = HeadlessSequencerFactory.WithDefaults(centeringExecutor: executor.Object);
                var root = new SequentialContainer { Name = "plan" };
                foreach (var ((name, angle), i) in more.Prepend(("M 31", 35)).Select((t, i) => (t, i))) {
                    var target = new DeepSkyObjectContainer(new HeadlessProfileService()) { Name = name };
                    target.Target.TargetName = name;
                    target.Items.Add(new CenterAndRotate {
                        Coordinates = new InputCoordinates(new Coordinates(Angle.ByHours(0.71 + i), Angle.ByDegree(41.3), Epoch.J2000)), PositionAngle = angle,
                    });
                    target.Items.Add(new Annotation { Name = "a frame" });
                    root.Items.Add(target);
                }
                using var doc = JsonDocument.Parse(new SequenceJsonConverter(factory).Serialize(root));
                var body = doc.RootElement.Clone();
                var store = new Mock<ISequenceService>();
                store.Setup(s => s.GetAsync(Plan, It.IsAny<CancellationToken>()))
                    .ReturnsAsync(new SequenceDto(Plan, "Test", null, DateTimeOffset.UnixEpoch, DateTimeOffset.UnixEpoch, body, null));
                var ws = new Mock<IWsBroadcaster>();
                ws.Setup(w => w.PublishAsync(It.IsAny<WsEvent>(), It.IsAny<JsonElement>(), It.IsAny<CancellationToken>()))
                    .Callback<WsEvent, JsonElement, CancellationToken>((type, payload, _) => {
                        if (type == WsEventCatalog.SequencePaused) Paused.Enqueue(payload);
                        if (type == WsEventCatalog.SequenceResumed) Resumed.Enqueue(payload);
                    });
                var notifications = new Mock<INotificationService>();
                notifications.Setup(n => n.CreateAsync(It.IsAny<NotificationDto>(), It.IsAny<CancellationToken>()))
                    .Callback<NotificationDto, CancellationToken>((n, _) => Notifications.Enqueue(n));
                Service = new SequencerService(new SequenceBodyDeserializer(factory), ws: ws.Object, sequencesResolver: () => store.Object,
                    unattendedShutdown: Shutdown, notifications: notifications.Object,
                    centeringResolver: () => Centering.Object, rotationAssistResolver: () => Readout.Object);
            }

            public async Task<SequenceRunStateDto> Until(SequenceRunState state, Func<SequenceRunStateDto, bool>? and = null) {
                SequenceRunStateDto? s = null;
                for (var i = 0; i < 250; i++) {
                    s = await Service.GetRunStateAsync(Plan, CancellationToken.None);
                    if (s?.State == state && (and is null || and(s))) {
                        return s;
                    }
                    await Task.Delay(20);
                }
                Assert.Fail($"the run stays {s?.State}: {s?.CurrentInstructionDescription}");
                return s!;
            }

            public async Task<SequenceCameraTurnDto> UntilAsked() {
                await Service.StartAsync(Plan, new SequenceStartRequestDto(false, null, false), null, CancellationToken.None);
                return (await Until(SequenceRunState.PausedAwaitingUser)).CameraTurn!;
            }

            /// <summary>The daemon's own watch on <see cref="Mount"/>, with the meridian flip off.</summary>
            public MeridianStopWatch MeridianWatch(int stopBeforeMin) {
                var profiles = new InMemoryProfileStore();
                profiles.PutSafetyPolicies(profiles.GetSafetyPolicies() with { MeridianFlipAuto = false, StopBeforeMeridianMin = stopBeforeMin });
                return new MeridianStopWatch(profiles, MountPort(), () => Service, null, NullLogger<MeridianStopWatch>.Instance, notifications: Inbox());
            }

            /// <summary>The same for the clearance limit. The site is at the pole, so <see cref="Mount"/> stands 30° high.</summary>
            public MountClearanceWatch ClearanceWatch(double limitDeg) {
                var profiles = new InMemoryProfileStore();
                profiles.PutSiteSettings(profiles.GetSiteSettings() with { LatitudeDeg = 89.9, LongitudeDeg = 0 });
                profiles.PutSafetyPolicies(profiles.GetSafetyPolicies() with { ClearanceLimitEnabled = true, ClearanceMaxAltitudeDeg = limitDeg });
                return new MountClearanceWatch(MountPort(), profiles, () => Service, notifications: Inbox());
            }

            private ITelescopeMediator MountPort() {
                var mount = new Mock<ITelescopeMediator>();
                mount.Setup(m => m.GetInfo()).Returns(Mount);
                mount.Setup(m => m.SetTrackingEnabled(false)).Callback(() => Mount.TrackingEnabled = false).Returns(true);
                return mount.Object;
            }

            private INotificationService Inbox() {
                var notifications = new Mock<INotificationService>();
                notifications.Setup(n => n.CreateAsync(It.IsAny<NotificationDto>(), It.IsAny<CancellationToken>()))
                    .Callback<NotificationDto, CancellationToken>((n, _) => Notifications.Enqueue(n));
                return notifications.Object;
            }

            public Task<OperationAcceptedDto> Resume(SequenceResumeRequestDto? how = null) => Service.ResumeAsync(Plan, how, null, CancellationToken.None);

            public void Dispose() => Shutdown.Dispose();
        }

        [Test]
        public async Task The_run_state_and_the_pause_event_say_which_way_and_how_far() {
            using var rig = new Rig();

            var asked = await rig.UntilAsked();

            Assert.That(asked, Is.EqualTo(new SequenceCameraTurnDto("M 31", 35, 2.6, 32.4, 1, false)));
            for (var i = 0; i < 100 && rig.Paused.IsEmpty; i++) {
                await Task.Delay(10);
            }
            var said = rig.Paused.Last().GetProperty("camera_turn");
            Assert.That(said.GetProperty("target_name").GetString(), Is.EqualTo("M 31"));
            Assert.That(said.GetProperty("position_angle_deg").GetDouble(), Is.EqualTo(35));
            Assert.That(said.GetProperty("camera_angle_deg").GetDouble(), Is.EqualTo(2.6));
            Assert.That(said.GetProperty("turn_deg").GetDouble(), Is.EqualTo(32.4));
            Assert.That(said.GetProperty("tolerance_deg").GetDouble(), Is.EqualTo(1));
            Assert.That(said.GetProperty("rotator_not_connected").GetBoolean(), Is.False);

            rig.CameraAngle = 35;
            await rig.Resume();
            Assert.That((await rig.Until(SequenceRunState.Completed)).CameraTurn, Is.Null);
            Assert.That(rig.Resumed.Last().GetProperty("camera_turn").ValueKind, Is.EqualTo(JsonValueKind.Null), "the event takes the question back");
        }

        [Test]
        public async Task The_person_is_told_once_per_question() {
            using var rig = new Rig();
            await rig.UntilAsked();

            var told = rig.Notifications.Single(n => n.RelatedEntityId == NotificationConditions.CameraTurn);
            Assert.That((told.Severity, told.RelatedEntityType, told.Title, told.Message), Is.EqualTo((NotificationSeverity.Warning, "condition", "Turn the camera",
                "M 31: the camera is 32.4° off the angle in the plan. Turn it by hand, then press Resume.")));
        }

        [TestCase(false)]
        [TestCase(true)] // and a readout that cannot be asked keeps the question
        public async Task An_earlier_readout_is_forgotten_when_the_run_asks(bool stuck) {
            using var rig = new Rig();
            var forget = rig.Readout.Setup(r => r.Forget());
            if (stuck) {
                forget.Throws(new InvalidOperationException("stuck"));
            }

            Assert.That(await rig.UntilAsked(), Is.Not.Null);
            for (var i = 0; i < 100 && rig.Paused.IsEmpty; i++) {
                await Task.Delay(10);
            }

            Assert.That(rig.Paused, Is.Not.Empty);
            rig.Readout.Verify(r => r.Forget(), Times.Once);
        }

        [TestCase(true)]
        [TestCase(false)]
        public async Task The_guider_can_ask_whether_a_run_waits_for_the_camera(bool resumed) {
            using var rig = new Rig();
            Assert.That(rig.Service.WaitsForTheCamera, Is.False);
            await rig.UntilAsked();
            Assert.That(rig.Service.WaitsForTheCamera, Is.True);
            await rig.Service.PauseAsync(rig.Plan, null, CancellationToken.None);
            Assert.That(rig.Service.WaitsForTheCamera, Is.True, "a pause on top of the question");

            rig.CameraAngle = 35;
            await (resumed ? rig.Resume() : rig.Service.StopAsync(rig.Plan, null, CancellationToken.None));

            await rig.Until(resumed ? SequenceRunState.Completed : SequenceRunState.Stopped);
            Assert.That(rig.Service.WaitsForTheCamera, Is.False);
        }

        [Test]
        public async Task Keeping_the_cameras_angle_goes_on_and_is_not_asked_again() {
            using var rig = new Rig();
            await rig.UntilAsked();

            await rig.Resume(new SequenceResumeRequestDto(null, null, KeepCameraAngle: true));

            await rig.Until(SequenceRunState.Completed);
            Assert.That(rig.Notifications.Count(n => n.RelatedEntityId == NotificationConditions.CameraTurn), Is.EqualTo(1));
        }

        [Test]
        public async Task Keeping_an_angle_nobody_asked_about_is_refused() {
            using var rig = new Rig();
            await rig.UntilAsked();
            await rig.Service.StopAsync(rig.Plan, null, CancellationToken.None);
            await rig.Until(SequenceRunState.Stopped);

            var refused = await Assert.ThrowsAsync<RefusalException>(() => rig.Resume(new SequenceResumeRequestDto(null, null, KeepCameraAngle: true)));

            Assert.That(refused!.Cause.Token, Is.EqualTo("camera-turn-not-asked"));
        }

        [Test]
        public async Task Resume_centers_once_not_twice() {
            using var rig = new Rig();
            await rig.UntilAsked();

            rig.CameraAngle = 35;
            await rig.Resume();
            await rig.Until(SequenceRunState.Completed);

            Assert.That(rig.GoTos, Is.EqualTo(2), "the step's own look");
            Assert.That(rig.Centering.Invocations, Is.Empty, "and not the Resume's re-center before it");
        }

        [TestCase(true)]
        [TestCase(false)]
        public async Task Resume_ends_the_readout_before_the_plan_takes_pictures(bool readoutRuns) {
            using var rig = new Rig();
            await rig.UntilAsked();
            var goTosAtStop = -1;
            rig.Readout.Setup(r => r.IsBusy).Returns(readoutRuns);
            rig.Readout.Setup(r => r.StopAsync()).Returns(async () => {
                await Task.Delay(100); // a solve that is still under way
                goTosAtStop = rig.GoTos;
            });

            rig.CameraAngle = 35;
            await rig.Resume();
            await rig.Until(SequenceRunState.Completed);

            Assert.That(goTosAtStop, Is.EqualTo(readoutRuns ? 1 : -1), "stopped before the second go-to");
        }

        [Test]
        public async Task A_readout_that_will_not_stop_does_not_keep_the_run_paused() {
            using var rig = new Rig();
            await rig.UntilAsked();
            rig.Readout.Setup(r => r.IsBusy).Returns(true);
            rig.Readout.Setup(r => r.StopAsync()).ThrowsAsync(new InvalidOperationException("stuck"));

            rig.CameraAngle = 35;
            await rig.Resume();

            await rig.Until(SequenceRunState.Completed);
        }

        // The limit stopped the mount while the run waited, and Resume's go-to turns tracking on again inside the same window.
        [TestCase(false)]
        [TestCase(true)]
        public async Task The_stop_before_the_meridian_holds_again_after_the_answer_to_the_question(bool keepsTheAngle) {
            using var rig = new Rig(("M 33", 120));
            await rig.UntilAsked();
            using var watch = rig.MeridianWatch(stopBeforeMin: 10);
            await watch.TickAsync(CancellationToken.None);
            Assert.That(rig.Mount.TrackingEnabled, Is.True, "24 minutes before the meridian");
            rig.Mount.SiderealTime = 3.25; // 9 minutes before it
            await watch.TickAsync(CancellationToken.None);
            Assert.That(rig.Mount.TrackingEnabled, Is.False, "the limit holds while the run waits");
            var told = rig.Notifications.Single(n => n.RelatedEntityId == NotificationConditions.MeridianLimit);
            Assert.That(told.Message, Does.Not.Contain("Plan paused").And.EndWith("Skip this target, or wait until it is past the meridian. Then resume the plan."), "the plan waited already");
            Assert.That((await rig.Until(SequenceRunState.PausedAwaitingUser)).CameraTurn, Is.Not.Null, "and it goes on asking");
            await watch.TickAsync(CancellationToken.None);

            rig.CameraAngle = keepsTheAngle ? rig.CameraAngle : 35;
            await rig.Resume(keepsTheAngle ? new SequenceResumeRequestDto(null, null, KeepCameraAngle: true) : null);
            await rig.Until(SequenceRunState.PausedAwaitingUser, s => s.CameraTurn?.TargetName == "M 33");
            Assert.That(rig.Mount.TrackingEnabled, Is.True, "the go-to turned it on");
            await watch.TickAsync(CancellationToken.None);

            Assert.That(rig.Mount.TrackingEnabled, Is.False, "nothing else stops this mount before the pier");
            Assert.That(rig.Notifications.Count(n => n.RelatedEntityId == NotificationConditions.MeridianLimit), Is.EqualTo(2));
        }

        [Test]
        public async Task The_clearance_limit_holds_while_the_run_waits_and_after_the_go_to_of_Resume() {
            using var rig = new Rig(("M 33", 120));
            await rig.UntilAsked();
            using var watch = rig.ClearanceWatch(limitDeg: 20);

            Assert.That(await watch.TickAsync(), Is.True);
            Assert.That(rig.Mount.TrackingEnabled, Is.False);
            Assert.That((await rig.Until(SequenceRunState.PausedAwaitingUser)).CameraTurn, Is.Not.Null, "it goes on asking");
            await watch.TickAsync();

            rig.CameraAngle = 35;
            await rig.Resume();
            await rig.Until(SequenceRunState.PausedAwaitingUser, s => s.CameraTurn?.TargetName == "M 33");

            Assert.That(await watch.TickAsync(), Is.True);
            Assert.That(rig.Mount.TrackingEnabled, Is.False);
        }

        [TestCase(false)]
        [TestCase(true)] // a pause on top of the question: the step is not in hand any more
        public async Task A_skipped_target_is_not_asked_about_any_more(bool pausedOnTop) {
            using var rig = new Rig(("M 33", 35));
            await rig.UntilAsked();
            if (pausedOnTop) {
                await rig.Service.PauseAsync(rig.Plan, null, CancellationToken.None);
                await Task.Delay(200);
                Assert.That((await rig.Until(SequenceRunState.PausedAwaitingUser)).CameraTurn, Is.Not.Null, "a pause alone does not answer it");
            }

            await rig.Service.SkipTargetAsync(rig.Plan, null, CancellationToken.None);

            var after = await rig.Until(SequenceRunState.PausedAwaitingUser, s => s.CameraTurn is null);
            Assert.That(rig.Service.WaitsForTheCamera, Is.False);
            after = await rig.Until(SequenceRunState.PausedAwaitingUser, s => s.CurrentInstructionDescription?.Contains("M 31", StringComparison.Ordinal) != true);
            Assert.That(after.CurrentInstructionDescription, Is.EqualTo("Paused. Press Resume to go on with the plan"));
            for (var i = 0; i < 100 && rig.Paused.Count < 2; i++) {
                await Task.Delay(10);
            }
            Assert.That(rig.Paused.Last().GetProperty("camera_turn").ValueKind, Is.EqualTo(JsonValueKind.Null), "an open app hears it too");
            Assert.That(rig.GoTos, Is.EqualTo(1), "nothing moves before Resume");

            await rig.Resume();
            Assert.That((await rig.Until(SequenceRunState.PausedAwaitingUser, s => s.CameraTurn is not null)).CameraTurn!.TargetName, Is.EqualTo("M 33"));
        }

        [Test]
        public async Task A_skipped_go_to_says_that_the_run_only_waits_for_Resume() {
            using var rig = new Rig();
            await rig.UntilAsked();

            await rig.Service.SkipAsync(rig.Plan, null, CancellationToken.None);

            var after = await rig.Until(SequenceRunState.PausedAwaitingUser, s => s.CurrentInstructionDescription?.Contains("M 31", StringComparison.Ordinal) != true);
            Assert.That((after.CameraTurn, after.CurrentInstructionDescription), Is.EqualTo(((SequenceCameraTurnDto?)null, "Paused. Press Resume to go on with the plan")));
        }

        [Test]
        public async Task The_plan_and_the_by_hand_readout_say_the_same_degrees_for_the_same_solve([Values(0.4, 2.6, 34.004, 36.004, 100, 124.99, 125.01, 215, 359.9)] double solved,
                [Values(0, 35, 179.5, 350)] double plan) {
            var solver = new Mock<IPositionAngleSolver>();
            solver.Setup(s => s.SolvePositionAngleAsync(It.IsAny<double>(), It.IsAny<int>(), It.IsAny<CancellationToken>()))
                .ReturnsAsync(new RotationSolve(solved, 10.7, 41.3, 2.3, false, new AnalysisFrame(new ushort[16], 4, 4, DateTimeOffset.UtcNow, null)));
            using var readout = new RotationAssistService(solver.Object, () => 1.0);
            await readout.StartAsync(new RotationAssistStartRequestDto(plan, Mode: RotationAssistModes.SingleShot), CancellationToken.None);
            for (var i = 0; i < 250 && readout.IsBusy; i++) {
                await Task.Delay(10);
            }
            var shown = readout.GetStatus();

            var asked = new CameraTurns().Check("M 31", new Coordinates(Angle.ByHours(0.71), Angle.ByDegree(41.3), Epoch.J2000), plan, new CameraAngle(solved, 1.0), false);

            Assert.That(asked is null, Is.EqualTo(shown.WithinTolerance), "one says done and the other does not");
            Assert.That(asked?.TurnDeg ?? shown.Latest!.DeltaDeg, Is.EqualTo(shown.Latest!.DeltaDeg));
        }

        [Test]
        public void A_rotator_counts_as_known_while_the_rig_remembers_it([Values] bool remembered) {
            var device = new DiscoveredDeviceDto("uid", "Rotator", DeviceType.Rotator, "host", "192.0.2.1", 11111, 0, false);
            var store = new Mock<IEquipmentSelectionStore>();
            store.Setup(s => s.GetAllAsync(It.IsAny<CancellationToken>())).ReturnsAsync(remembered ? [device] : []);
            using var services = new ServiceCollection().BuildServiceProvider();
            var connections = new EquipmentReconnector(services, store.Object, NullLogger<EquipmentReconnector>.Instance);

            Assert.That(connections.IsKnown(EquipmentRole.Rotator), Is.EqualTo(remembered));
        }
    }
}
