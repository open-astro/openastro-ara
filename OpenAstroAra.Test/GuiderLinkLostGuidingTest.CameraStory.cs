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
using OpenAstroAra.Core.Enums;
using OpenAstroAra.Server.Contracts;
using OpenAstroAra.Server.Services;
using OpenAstroAra.TestHarness.Guider;
using System;
using System.Linq;
using System.Text.Json.Nodes;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Test {

    /// <summary>
    /// #1871 — a guide camera that drops off USB, with the guider's own events in the order of its API contract
    /// (openastro-guider 3.1): <c>EquipmentDisconnected</c>, <c>EquipmentReconnectFailed</c>, the stops, and much later
    /// <c>EquipmentReconnected</c> from its slow retry, which starts no capture. One drop is one fault with one alarm, the
    /// status says the camera is gone and why, and guiding comes back by itself.
    /// </summary>
    public partial class GuiderLinkLostGuidingTest {

        private const string UnpluggedReason = "The Alpaca server reports the camera as not connected: ASI120MM is unplugged";
        private const string ThrottleReason = "auto-reconnect throttle exhausted (3 attempts in 60 s)";
        private const string CameraDroppedPaused = "Guide camera dropped — sequence paused";

        private static string? CameraLost(Rig rig) => rig.Service.GetAsync(CancellationToken.None).Result?.Runtime.GuideCameraLost;

        private static int CameraFaults(Rig rig) {
            lock (rig.Faults) {
                return rig.Faults.Count(f => f.Details == "equipment_disconnected");
            }
        }

        private static JsonObject SettleDone(string error) => new() {
            ["Event"] = "SettleDone", ["Timestamp"] = 0.0, ["Host"] = "fake-guider", ["Inst"] = 1, ["Status"] = 1, ["Error"] = error,
        };

        // The guider's quick reconnect of a camera that is still unplugged, while it guides.
        private static async Task SendFailedReconnectAsync(FakeGuider fake, string reason) {
            await fake.BroadcastAsync(PhdEvents.EquipmentReconnectFailed(attempts: 1, reason: reason)).ConfigureAwait(false);
            fake.OnRpc("get_app_state", JsonValue.Create("Stopped"));
            await fake.BroadcastAsync(PhdEvents.GuidingStopped()).ConfigureAwait(false);
            await fake.BroadcastAsync(SettleDone(reason)).ConfigureAwait(false);
            await fake.BroadcastAsync(PhdEvents.LoopingExposuresStopped()).ConfigureAwait(false);
        }

        [Test]
        public async Task A_failed_camera_reconnect_in_a_guided_plan_stays_one_fault_with_one_alarm_and_guiding_comes_back_by_itself() {
            using var turn = await NotifierTurn.TakeAsync().ConfigureAwait(false); // Notifier.Use is process-global
            using var rig = new Rig();
            await using var fake = await ConnectedFakeAsync(rig, guiding: true).ConfigureAwait(false);
            var cameraOut = true;
            CheckFrames(fake, cameraOut: () => Volatile.Read(ref cameraOut));
            var sink = new RecordingSink();
            var previous = OpenAstroAra.Core.Utility.Notification.Notifier.Current;
            OpenAstroAra.Core.Utility.Notification.Notifier.Use(sink);
            try {
                await fake.BroadcastAsync(PhdEvents.EquipmentDisconnected(reason: UnpluggedReason)).ConfigureAwait(false);
                await SendFailedReconnectAsync(fake, "the camera did not reconnect").ConfigureAwait(false);
                Assert.That(await WaitUntilAsync(() => rig.Paused() == 1 && rig.Titled(CameraDroppedPaused) == 1).ConfigureAwait(false), Is.True,
                    "the plan was not paused, or nobody was told");
                Assert.That(CameraLost(rig), Is.EqualTo("not_connected"), "\"did not reconnect\" keeps the drop's own reason");

                await fake.BroadcastAsync(PhdEvents.EquipmentReconnectFailed(attempts: 3, reason: ThrottleReason)).ConfigureAwait(false);
                Assert.That(await WaitUntilAsync(() => CameraLost(rig) == "keeps_dropping").ConfigureAwait(false), Is.True, "the newer reason was not taken");
                await fake.BroadcastAsync(PhdEvents.EquipmentReconnectFailed(attempts: 3, reason: ThrottleReason)).ConfigureAwait(false);
                Assert.That(await WaitUntilAsync(() => rig.Titled(StillTryingTitle) == 1).ConfigureAwait(false), Is.True);

                Assert.That((CameraFaults(rig), rig.Paused(), rig.Resumed()), Is.EqualTo((1, 1, 0)), "one drop is one fault, and the plan waits");
                lock (rig.Notifications) {
                    Assert.That(rig.Notifications.Count(n => n.Severity is NotificationSeverity.Error or NotificationSeverity.Critical), Is.EqualTo(1), "one alarm for one drop");
                    var alarm = rig.Notifications.Single(n => n.Title == CameraDroppedPaused).Message;
                    Assert.That(alarm, Does.Contain("The guide camera is disconnected. Check its USB cable and its power.").And.Not.Contain("equipment_disconnected"));
                    Assert.That(rig.Notifications.Single(n => n.Title == StillTryingTitle).Message, Does.Contain("USB cable"));
                }
                // Only this test's own words: a fixture that runs beside it posts to the same Notifier.
                Assert.That(sink.Messages, Has.None.Contains("did not reconnect"), "the guide request that ended with the camera is no message of its own");

                Volatile.Write(ref cameraOut, false);
                await fake.BroadcastAsync(PhdEvents.EquipmentReconnected()).ConfigureAwait(false);
                Assert.That(await WaitUntilAsync(() => rig.Resumed() == 1).ConfigureAwait(false), Is.True, "the plan never went on");
                lock (rig.Steps) {
                    Assert.That(rig.Steps, Is.EqualTo(RestartThenResume), "guiding first, then the plan");
                }
                Assert.That(CameraLost(rig), Is.Null, "the camera is back");
            } finally {
                OpenAstroAra.Core.Utility.Notification.Notifier.Use(previous);
            }
        }

        [TestCase("Stopped", UnpluggedReason, "not_connected")]
        [TestCase("Looping", "Cannot connect to the Alpaca server at 192.0.2.10:6800 (refused or unreachable)", "bridge_silent")]
        [TestCase("Calibrating", "The camera failed 3 image acquisitions in a row (Alpaca error 1280)", "no_pictures")]
        public async Task The_status_says_the_guide_camera_is_gone_and_why_until_its_pictures_come_again(string appState, string reason, string expected) {
            using var rig = new Rig();
            rig.Sequencer.SetupGet(s => s.HasUnfinishedRun).Returns(false);
            rig.Sequencer.Setup(s => s.PauseActiveRunsAsync(It.IsAny<CancellationToken>())).ReturnsAsync(Array.Empty<Guid>());
            rig.Service.GuideCameraRetryBackoff = [TimeSpan.FromMinutes(10)];
            await using var fake = await ConnectedFakeAsync(rig, guiding: false).ConfigureAwait(false);
            await fake.BroadcastAsync(PhdEvents.AppState(appState)).ConfigureAwait(false);
            Assert.That(CameraLost(rig), Is.Null, "precondition: the camera is there");

            await fake.BroadcastAsync(PhdEvents.EquipmentDisconnected(reason: reason)).ConfigureAwait(false);
            await fake.BroadcastAsync(PhdEvents.EquipmentReconnectFailed()).ConfigureAwait(false);
            await fake.BroadcastAsync(PhdEvents.LoopingExposuresStopped()).ConfigureAwait(false);

            Assert.That(await WaitUntilAsync(() => CameraLost(rig) == expected).ConfigureAwait(false), Is.True, $"it says {CameraLost(rig) ?? "nothing"}");
            Assert.That((await rig.Service.GetAsync(CancellationToken.None).ConfigureAwait(false))!.State, Is.EqualTo(EquipmentConnectionState.Connected), "the guider itself is there");
            await fake.BroadcastAsync(PhdEvents.EquipmentReconnected()).ConfigureAwait(false);
            Assert.That(await WaitUntilAsync(() => CameraLost(rig) is null).ConfigureAwait(false), Is.True, "still called gone after its pictures came");
        }

        [Test]
        public async Task A_failed_reconnect_whose_drop_was_missed_opens_the_one_camera_fault() {
            using var rig = new Rig();
            await using var fake = await ConnectedFakeAsync(rig, guiding: false).ConfigureAwait(false);
            CheckFrames(fake, cameraOut: () => true);

            await fake.BroadcastAsync(PhdEvents.EquipmentReconnectFailed(reason: ThrottleReason)).ConfigureAwait(false);
            await fake.BroadcastAsync(PhdEvents.EquipmentReconnectFailed(reason: ThrottleReason)).ConfigureAwait(false);

            Assert.That(await WaitUntilAsync(() => rig.Titled(CameraDroppedPaused) == 1).ConfigureAwait(false), Is.True, "nobody was told");
            Assert.That((CameraFaults(rig), CameraLost(rig)), Is.EqualTo((1, "keeps_dropping")));
        }

        [TestCase("mount")]
        [TestCase("rotator")]
        public async Task A_failed_reconnect_of_another_device_is_not_the_guide_cameras_fault(string device) {
            using var rig = new Rig();
            await using var fake = await ConnectedFakeAsync(rig, guiding: true).ConfigureAwait(false);
            CheckFrames(fake, cameraOut: () => true); // else Ara's own check frame ends the drop before the last look

            await fake.BroadcastAsync(PhdEvents.EquipmentReconnectFailed(device)).ConfigureAwait(false);
            await fake.BroadcastAsync(PhdEvents.EquipmentDisconnected(reason: UnpluggedReason)).ConfigureAwait(false); // the camera's own, read after it
            Assert.That(await WaitUntilAsync(() => CameraFaults(rig) > 0).ConfigureAwait(false), Is.True);
            lock (rig.Faults) {
                Assert.That(rig.Faults, Has.Count.EqualTo(1), "only the camera's own drop is a fault");
            }

            await fake.BroadcastAsync(PhdEvents.EquipmentReconnectFailed(device, reason: ThrottleReason)).ConfigureAwait(false);
            await fake.BroadcastAsync(PhdEvents.AppState("Looping")).ConfigureAwait(false);
            var guider = rig.Service.RequireConnectedGuider();
            Assert.That(await WaitUntilAsync(() => guider.AppState?.State == "Looping").ConfigureAwait(false), Is.True, "precondition: Ara read the events");
            Assert.That(CameraLost(rig), Is.EqualTo("not_connected"), "the other device's reason is not the camera's");
        }

        [Test]
        public async Task A_guider_restart_does_not_forget_that_the_guide_camera_is_gone() {
            using var rig = new Rig();
            await using var fake = await ConnectedFakeAsync(rig, guiding: true).ConfigureAwait(false);
            var cameraOut = true;
            CheckFrames(fake, cameraOut: () => Volatile.Read(ref cameraOut));
            await fake.BroadcastAsync(PhdEvents.EquipmentDisconnected(reason: UnpluggedReason)).ConfigureAwait(false);
            await SendFailedReconnectAsync(fake, "the camera did not reconnect").ConfigureAwait(false);
            Assert.That(await WaitUntilAsync(() => rig.Paused() == 1).ConfigureAwait(false), Is.True, "the plan was not paused");
            fake.OnRpc("get_connected", JsonValue.Create(false));

            await DropAndReconnectStoppedAsync(rig, fake).ConfigureAwait(false);

            Assert.That((CameraLost(rig), rig.Resumed(), CameraFaults(rig)), Is.EqualTo(("not_connected", 0, 1)), "the new guider has no camera either");
            fake.OnRpc("get_connected", JsonValue.Create(true));
            Volatile.Write(ref cameraOut, false);
            await fake.BroadcastAsync(PhdEvents.EquipmentReconnected()).ConfigureAwait(false);
            Assert.That(await WaitUntilAsync(() => rig.Resumed() == 1).ConfigureAwait(false), Is.True, "the plan never went on");
            Assert.That(CameraLost(rig), Is.Null);
        }

        [Test]
        public async Task A_single_picture_another_activity_took_ends_the_camera_drop() {
            // Polar Align or guide focus takes the picture: Ara's own check frame is refused while theirs is out.
            using var rig = new Rig();
            await using var fake = await DroppedWithNoRunAsync(rig).ConfigureAwait(false);

            await fake.BroadcastAsync(SingleFrameComplete(success: false)).ConfigureAwait(false);
            await fake.BroadcastAsync(PhdEvents.AppState("Looping")).ConfigureAwait(false);
            var guider = rig.Service.RequireConnectedGuider();
            Assert.That(await WaitUntilAsync(() => guider.AppState?.State == "Looping").ConfigureAwait(false), Is.True, "precondition: Ara read the events");
            Assert.That(rig.WasRecovered("equipment_disconnected"), Is.False, "a picture that failed proves nothing");
            await fake.BroadcastAsync(SingleFrameComplete(success: true)).ConfigureAwait(false);

            Assert.That(await WaitUntilAsync(() => rig.WasRecovered("equipment_disconnected")).ConfigureAwait(false), Is.True);
        }

        [Test]
        public async Task A_failed_camera_reconnect_reaches_the_apps_as_a_guider_event() {
            using var rig = new Rig();
            await using var fake = await ConnectedFakeAsync(rig, guiding: false).ConfigureAwait(false);
            var guider = rig.Service.RequireConnectedGuider();
            var lostAtTheEvent = new System.Collections.Concurrent.ConcurrentQueue<(string Kind, string? Error, string? Lost)>();
            guider.MarkerEvent += (_, m) => lostAtTheEvent.Enqueue((m.Kind, m.Error, CameraLost(rig)));

            await fake.BroadcastAsync(PhdEvents.EquipmentReconnectFailed(reason: ThrottleReason)).ConfigureAwait(false);

            Assert.That(await WaitUntilAsync(() => !lostAtTheEvent.IsEmpty).ConfigureAwait(false), Is.True, "no event");
            Assert.That(lostAtTheEvent.First(), Is.EqualTo(("camera_reconnect_failed", ThrottleReason, "keeps_dropping")),
                "the status an app reads on the event has the reason already");
        }
    }
}
