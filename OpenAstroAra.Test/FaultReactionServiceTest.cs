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
using OpenAstroAra.Server.Contracts;
using OpenAstroAra.Server.Contracts.WsEvents;
using OpenAstroAra.Server.Contracts.Refusals;
using OpenAstroAra.Server.Services;
using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Linq;
using System.Text.Json;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Test {

    /// <summary>§42.3 — the fault-reaction episode machine: pause-first for sequence-critical
    /// devices, the hot-reconnect ladder, resume-on-recovery, terminal actions on give-up,
    /// and the one-episode-per-device-type discipline.</summary>
    [TestFixture]
    public class FaultReactionServiceTest {

        private Mock<IEquipmentReconnector> reconnector = null!;
        private Mock<IProfileStore> profiles = null!;
        private Mock<ISequencerService> sequencer = null!;
        private Mock<ITelescopeService> telescope = null!;
        private Mock<INotificationService> notifications = null!;
        private Mock<IWsBroadcaster> ws = null!;
        private List<(string Type, JsonElement Payload)> published = null!;
        private List<NotificationDto> posted = null!;
        private FaultReactionService service = null!;

        private static readonly OperationAcceptedDto Accepted =
            new(Guid.NewGuid(), "test", DateTimeOffset.UtcNow, null);

        private static readonly string[] PauseReconnectRecover = ["sequence_paused", "reconnecting", "recovered"];
        private static readonly string[] ReconnectRecover = ["reconnecting", "recovered"];
        private static readonly string[] NotifyOnly = ["notify_only"];
        private static readonly string[] Skipped = ["skipped"];
        private static readonly string[] GaveUp = ["gave_up"];
        private static readonly string[] PausedReleased = ["sequence_paused", "released"];
        private static readonly string[] GuidingLostTitle = ["Guiding lost"];
        private static readonly string[] GuideCameraDroppedThenBack = ["Guide camera dropped", "Guide camera back"];
        private static readonly string[] NotifyNotifyEscalated = ["notify_only", "notify_only", "escalated"];
        private static readonly string[] PauseReconnectReleased = ["sequence_paused", "reconnecting", "released"];

        private long trackingGeneration;

        private void NoteTrackingWrite() => Interlocked.Increment(ref trackingGeneration);

        [SetUp]
        public void SetUp() {
            reconnector = new Mock<IEquipmentReconnector>();
            // ADR 0011 rule 2 — a device's lifecycle says whether a Connected device read cleanly; clean unless a test says otherwise.
            reconnector.Setup(r => r.IsCleanlyConnected(It.IsAny<DeviceType>())).Returns(true);
            profiles = new Mock<IProfileStore>();
            sequencer = new Mock<ISequencerService>();
            telescope = new Mock<ITelescopeService>();
            notifications = new Mock<INotificationService>();
            ws = new Mock<IWsBroadcaster>();
            // The fakes keep the lists of their own test: a late call of the test before lands in that one's lists.
            var events = published = new List<(string, JsonElement)>();
            var notices = posted = new List<NotificationDto>();
            lock (heldTexts) { heldTexts.Clear(); } // the fixture instance is shared across tests

            ws.Setup(w => w.PublishAsync(It.IsAny<OpenAstroAra.Server.Contracts.WsEvents.WsEvent>(), It.IsAny<JsonElement>(), It.IsAny<CancellationToken>()))
                .Callback<OpenAstroAra.Server.Contracts.WsEvents.WsEvent, JsonElement, CancellationToken>((t, p, _) => { lock (events) { events.Add((t, p)); } })
                .Returns(Task.CompletedTask);
            notifications.Setup(n => n.CreateAsync(It.IsAny<NotificationDto>(), It.IsAny<CancellationToken>()))
                .Callback<NotificationDto, CancellationToken>((n, _) => { lock (notices) { notices.Add(n); } })
                .Returns(Task.CompletedTask);
            sequencer.Setup(s => s.PauseActiveRunsAsync(It.IsAny<CancellationToken>())).ReturnsAsync(new List<Guid>());
            sequencer.Setup(s => s.ResumeRunsAsync(It.IsAny<IReadOnlyCollection<Guid>>(), It.IsAny<CancellationToken>())).ReturnsAsync(0);
            sequencer.Setup(s => s.AbortActiveRunsAsync(It.IsAny<CancellationToken>())).ReturnsAsync(0);
            telescope.Setup(t => t.ParkAsync(It.IsAny<ParkRequestDto>(), It.IsAny<string?>(), It.IsAny<CancellationToken>())).ReturnsAsync(Accepted);
            // Like TelescopeService: each tracking write notes one command.
            trackingGeneration = 0;
            telescope.Setup(t => t.SetTrackingAsync(It.IsAny<bool>(), It.IsAny<CancellationToken>()))
                .Callback(NoteTrackingWrite).Returns(Task.CompletedTask);
            telescope.Setup(t => t.TrackingCommandGeneration).Returns(() => Interlocked.Read(ref trackingGeneration));
            SetPolicy();

            service = new FaultReactionService(
                hub: null, reconnector.Object, profiles.Object, () => sequencer.Object,
                telescope.Object, notifications.Object, ws.Object) {
                DelayShaper = _ => TimeSpan.Zero,             // collapse the ladder for tests
                ConnectConfirmTimeout = TimeSpan.FromMilliseconds(200),
                ConnectPollInterval = TimeSpan.FromMilliseconds(5),
                TrackingConfirmTimeout = TimeSpan.FromMilliseconds(50),
                TrackingRecheckTimeout = TimeSpan.FromMilliseconds(30),
                LingerMaxAttempts = 0,                        // linger tests opt in explicitly
            };
        }

        [TearDown]
        public void TearDown() => service.Dispose();

        private void SetPolicy(bool hotReconnect = true, string onCameraLost = "reconnect_then_pause",
                string onMountLost = "reconnect_then_abort_park", string onGuiderLost = "pause_and_retry",
                string onTrackingLost = "reenable_then_pause", int meridianPauseMin = 5, bool meridianFlipAuto = true) =>
            profiles.Setup(p => p.GetSafetyPolicies()).Returns(new SafetyPoliciesDto(
                OnUnsafe: "pause_and_park", AutoResumeWhenSafe: true, ResumeDelayMin: 1,
                MeridianFlipAuto: meridianFlipAuto, MeridianPauseMin: meridianPauseMin, MeridianRecenter: true, MeridianRecalGuider: false,
                OnAltitudeLimit: "pause_sequence", ParkIfNoMoreTargets: true, OnGuiderLost: onGuiderLost,
                GuiderRetryTimeoutSec: 60, SkipTargetIfRecoveryFails: false,
                HotReconnectEnabled: hotReconnect, OnCameraLost: onCameraLost, OnMountLost: onMountLost) {
                OnTrackingLost = onTrackingLost,
            });

        private static EquipmentFaultEvent Fault(DeviceType type = DeviceType.Camera,
                EquipmentFaultKind kind = EquipmentFaultKind.Disconnected) =>
            new(type, "dev-1", "Test Device", kind, "3 probes failed",
                new DateTimeOffset(2026, 7, 10, 4, 0, 0, TimeSpan.Zero));

        private void ReconnectSucceeds(DeviceType type) {
            reconnector.Setup(r => r.RecoverAsync(type, It.IsAny<CancellationToken>()))
                .ReturnsAsync(new ReconnectOutcome(1, 1));
            reconnector.Setup(r => r.GetConnectionStateAsync(type, It.IsAny<CancellationToken>()))
                .ReturnsAsync(EquipmentConnectionState.Connected);
        }

        private void ReconnectAlwaysFails(DeviceType type) {
            reconnector.Setup(r => r.RecoverAsync(type, It.IsAny<CancellationToken>()))
                .ReturnsAsync(new ReconnectOutcome(1, 1));
            reconnector.Setup(r => r.GetConnectionStateAsync(type, It.IsAny<CancellationToken>()))
                .ReturnsAsync(EquipmentConnectionState.Error);
        }

        private List<string> Actions() {
            lock (published) {
                return published
                    .Where(e => e.Type == WsEventCatalog.EquipmentFaultActionTaken)
                    .Select(e => e.Payload.GetProperty("action").GetString()!)
                    .ToList();
            }
        }

        private JsonElement ActionPayload(string action) {
            lock (published) {
                return published.First(e => e.Type == WsEventCatalog.EquipmentFaultActionTaken
                    && e.Payload.GetProperty("action").GetString() == action).Payload;
            }
        }

        private static async Task StandsStillAsync(HostGoingDown host) {
            var deadline = DateTime.UtcNow + TimeSpan.FromSeconds(10);
            while (host.Waiting == 0) {
                Assert.That(DateTime.UtcNow, Is.LessThan(deadline), "the reaction went on while the host goes down");
                await Task.Delay(5);
            }
        }

        // #1901 — rig, 2026-12-17: the bridge stopped with the host and the mount's ladder, which ends in a park, ran.
        [TestCase(1, TestName = "A_reconnect_ladder_under_way_stands_still_while_the_host_goes_down")]
        [TestCase(5, TestName = "A_ladder_at_its_end_does_not_park_while_the_host_goes_down")]
        public async Task A_ladder_waits_out_the_shutdown(int commitAtTry) {
            using var host = new HostGoingDown();
            ReconnectAlwaysFails(DeviceType.Telescope);
            var tries = 0;
            reconnector.Setup(r => r.RecoverAsync(DeviceType.Telescope, It.IsAny<CancellationToken>())).ReturnsAsync(() => {
                if (++tries == commitAtTry) {
                    host.Commit();
                }
                return new ReconnectOutcome(1, 1);
            });
            service.Dispose();
            service = new FaultReactionService(hub: null, reconnector.Object, profiles.Object, () => sequencer.Object,
                telescope.Object, notifications.Object, ws.Object, goingDown: host) {
                DelayShaper = _ => TimeSpan.Zero,
                ConnectPollInterval = TimeSpan.FromMilliseconds(5),
                LingerMaxAttempts = 0,
            };

            service.OnFault(Fault(DeviceType.Telescope));
            await StandsStillAsync(host);
            Assert.Multiple(() => {
                Assert.That(tries, Is.EqualTo(commitAtTry));
                sequencer.Verify(s => s.AbortActiveRunsAsync(It.IsAny<CancellationToken>()), Times.Never);
                telescope.Verify(t => t.ParkAsync(It.IsAny<ParkRequestDto>(), It.IsAny<string?>(), It.IsAny<CancellationToken>()), Times.Never);
                Assert.That(Actions(), Does.Not.Contain("gave_up"));
            });

            host.CallOff();
            await service.WhenIdleAsync().WaitAsync(TimeSpan.FromSeconds(10));
            Assert.That(tries, Is.EqualTo(5), "the host stays up: the ladder goes on");
            telescope.Verify(t => t.ParkAsync(It.IsAny<ParkRequestDto>(), It.IsAny<string?>(), It.IsAny<CancellationToken>()), Times.Once);
        }

        [Test]
        public async Task A_ladder_that_waits_out_a_stopping_daemon_ends_without_a_park() {
            using var stopping = new CancellationTokenSource();
            using var host = new HostGoingDown(applicationStopping: stopping.Token);
            ReconnectAlwaysFails(DeviceType.Telescope);
            reconnector.Setup(r => r.RecoverAsync(DeviceType.Telescope, It.IsAny<CancellationToken>())).ReturnsAsync(() => {
                stopping.Cancel();
                return new ReconnectOutcome(1, 1);
            });
            service.Dispose();
            service = new FaultReactionService(hub: null, reconnector.Object, profiles.Object, () => sequencer.Object,
                telescope.Object, notifications.Object, ws.Object, goingDown: host) { DelayShaper = _ => TimeSpan.Zero };

            service.OnFault(Fault(DeviceType.Telescope));
            await StandsStillAsync(host);
            await service.StopAsync(CancellationToken.None).WaitAsync(TimeSpan.FromSeconds(10));
            await service.WhenIdleAsync().WaitAsync(TimeSpan.FromSeconds(10));

            telescope.Verify(t => t.ParkAsync(It.IsAny<ParkRequestDto>(), It.IsAny<string?>(), It.IsAny<CancellationToken>()), Times.Never);
        }

        // #1185 — a fault in a step of the sky flats: what the reaction does later is not a move of the flats.
        [Test]
        public async Task A_reaction_to_a_fault_in_the_sky_flats_does_not_note_its_moves_as_theirs() {
            LeftMoves? noted = new();
            sequencer.Setup(s => s.AbortActiveRunsAsync(It.IsAny<CancellationToken>())).Callback(() => noted = LeftMoves.Current).ReturnsAsync(1);
            LeftMoves.Enter(new LeftMoves());

            for (var i = 0; i < 3; i++) {
                service.OnFault(Fault(DeviceType.Telescope, EquipmentFaultKind.StallTimeout));
                await service.WhenIdleAsync();
            }

            Assert.That(noted, Is.Null);
        }

        [Test]
        public async Task The_third_mount_op_fault_within_the_window_aborts_and_parks() {
            sequencer.Setup(s => s.AbortActiveRunsAsync(It.IsAny<CancellationToken>())).ReturnsAsync(2);
            for (var i = 0; i < 3; i++) {
                service.OnFault(Fault(DeviceType.Telescope, EquipmentFaultKind.StallTimeout));
                await service.WhenIdleAsync();
            }

            Assert.That(Actions(), Is.EqualTo(NotifyNotifyEscalated),
                "the first two are instruction-level news; the third is persistence");
            var payload = ActionPayload("escalated");
            Assert.That(payload.GetProperty("terminal").GetString(), Is.EqualTo("abort_and_park"));
            Assert.That(payload.GetProperty("aborted_runs").GetInt32(), Is.EqualTo(2));
            Assert.That(payload.GetProperty("parked").GetBoolean(), Is.True);
            telescope.Verify(t => t.ParkAsync(It.IsAny<ParkRequestDto>(), It.IsAny<string?>(), It.IsAny<CancellationToken>()), Times.Once);
            Assert.That(posted.Any(n => n.Severity == NotificationSeverity.Error
                    && n.Title.Contains("persistent op faults", StringComparison.Ordinal)),
                Is.True, "the escalation posts an Error notification naming the pattern");
        }

        [Test]
        public async Task A_mount_fault_after_the_users_Resume_does_not_park_for_the_faults_before_it() {
            for (var i = 0; i < 2; i++) {
                service.OnFault(Fault(DeviceType.Telescope, EquipmentFaultKind.OpError));
                await service.WhenIdleAsync();
            }
            sequencer.Setup(s => s.LastUserResumeUtc).Returns(DateTimeOffset.UtcNow);
            await Task.Delay(20);
            service.OnFault(Fault(DeviceType.Telescope, EquipmentFaultKind.OpError));
            await service.WhenIdleAsync();

            telescope.Verify(t => t.ParkAsync(It.IsAny<ParkRequestDto>(), It.IsAny<string?>(), It.IsAny<CancellationToken>()), Times.Never);
        }

        // #1901 — the escalation runs no ladder: it aborts and parks as soon as it starts.
        [TestCase(false, TestName = "A_device_that_keeps_failing_aborts_and_parks_nothing_while_the_host_goes_down")]
        [TestCase(true, TestName = "The_host_that_goes_down_during_the_abort_gets_no_park_after_it")]
        public async Task An_escalation_waits_out_the_shutdown(bool commitInTheAbort) {
            using var host = new HostGoingDown();
            sequencer.Setup(s => s.AbortActiveRunsAsync(It.IsAny<CancellationToken>())).ReturnsAsync(() => {
                if (commitInTheAbort) {
                    host.Commit();
                }
                return 1;
            });
            service.Dispose();
            service = new FaultReactionService(hub: null, reconnector.Object, profiles.Object, () => sequencer.Object,
                telescope.Object, notifications.Object, ws.Object, goingDown: host);
            for (var i = 0; i < 2; i++) {
                service.OnFault(Fault(DeviceType.Telescope, EquipmentFaultKind.StallTimeout));
                await service.WhenIdleAsync();
            }
            if (!commitInTheAbort) {
                host.Commit();
            }

            service.OnFault(Fault(DeviceType.Telescope, EquipmentFaultKind.StallTimeout));
            await StandsStillAsync(host);
            sequencer.Verify(s => s.AbortActiveRunsAsync(It.IsAny<CancellationToken>()), commitInTheAbort ? Times.Once : Times.Never);
            telescope.Verify(t => t.ParkAsync(It.IsAny<ParkRequestDto>(), It.IsAny<string?>(), It.IsAny<CancellationToken>()), Times.Never);

            host.CallOff();
            await service.WhenIdleAsync().WaitAsync(TimeSpan.FromSeconds(10));
            sequencer.Verify(s => s.AbortActiveRunsAsync(It.IsAny<CancellationToken>()), Times.Once);
            telescope.Verify(t => t.ParkAsync(It.IsAny<ParkRequestDto>(), It.IsAny<string?>(), It.IsAny<CancellationToken>()), Times.Once);
        }

        private static readonly string[] PolarAlignThenAlignerThenPark = ["polar fault_park", "aligner", "park"];

        // #2066 — the fault park, like the safety park, first ends a running polar alignment (told to leave the mount to the
        // park: no stop of its own that could land on the park) and stops its Polar Aligner.
        [Test]
        public async Task The_fault_park_stops_a_running_polar_alignment_first() {
            var calls = new List<string>();
            var polar = new Mock<IPolarAlignService>();
            polar.Setup(p => p.IsActive).Returns(true);
            polar.Setup(p => p.StopForTakeoverAsync(It.IsAny<string>(), It.IsAny<CancellationToken>()))
                .Callback<string, CancellationToken>((by, _) => { lock (calls) { calls.Add("polar " + by); } }).ReturnsAsync(Accepted);
            var aligner = new Mock<IPolarAlignerService>();
            aligner.Setup(a => a.IsPresent).Returns(true);
            aligner.Setup(a => a.StopAsync(It.IsAny<string?>(), It.IsAny<CancellationToken>()))
                .Callback(() => { lock (calls) { calls.Add("aligner"); } }).ReturnsAsync(Accepted);
            telescope.Setup(t => t.ParkAsync(It.IsAny<ParkRequestDto>(), It.IsAny<string?>(), It.IsAny<CancellationToken>()))
                .Callback(() => { lock (calls) { calls.Add("park"); } }).ReturnsAsync(Accepted);
            service.Dispose();
            service = new FaultReactionService(
                hub: null, reconnector.Object, profiles.Object, () => sequencer.Object,
                telescope.Object, notifications.Object, ws.Object,
                occupancy: new RigOccupancy().RegisterPolarAlign(() => polar.Object), polarAligner: aligner.Object) {
                DelayShaper = _ => TimeSpan.Zero,
            };

            for (var i = 0; i < 3; i++) {
                service.OnFault(Fault(DeviceType.Telescope, EquipmentFaultKind.StallTimeout));
                await service.WhenIdleAsync();
            }

            Assert.That(calls, Is.EqualTo(PolarAlignThenAlignerThenPark));
            polar.Verify(p => p.StopAsync(It.IsAny<string?>(), It.IsAny<CancellationToken>()), Times.Never, "not the Stop that confirms its own stop first");
        }

        // #2142 — the fault park ends a Center under way first: its next attempt does not slew against the park.
        [Test]
        public async Task A_fault_park_ends_a_center_under_way_first() {
            using var center = await RunningCenter.StartAsync();
            service.Dispose();
            service = new FaultReactionService(
                hub: null, reconnector.Object, profiles.Object, () => sequencer.Object,
                telescope.Object, notifications.Object, ws.Object,
                occupancy: new RigOccupancy().RegisterCenter(() => center.Service)) {
                DelayShaper = _ => TimeSpan.Zero,
            };

            for (var i = 0; i < 3; i++) {
                service.OnFault(Fault(DeviceType.Telescope, EquipmentFaultKind.StallTimeout));
                await service.WhenIdleAsync();
            }
            await center.ReleaseNextAttemptAsync();

            telescope.Verify(t => t.ParkAsync(It.IsAny<ParkRequestDto>(), It.IsAny<string?>(), It.IsAny<CancellationToken>()), Times.Once);
            Assert.That(center.Slewed(), Is.False, "the Center slewed after the fault park");
        }

        // #2066 — a polar alignment that hangs on its stop must not hold the fault park back.
        [Test]
        public async Task A_polar_alignment_that_hangs_on_its_stop_does_not_hold_the_fault_park_back() {
            var never = new TaskCompletionSource<OperationAcceptedDto>();
            var polar = new Mock<IPolarAlignService>();
            polar.Setup(p => p.IsActive).Returns(true);
            polar.Setup(p => p.StopForTakeoverAsync(It.IsAny<string>(), It.IsAny<CancellationToken>())).Returns(never.Task);
            service.Dispose();
            service = new FaultReactionService(
                hub: null, reconnector.Object, profiles.Object, () => sequencer.Object,
                telescope.Object, notifications.Object, ws.Object,
                occupancy: new RigOccupancy().RegisterPolarAlign(() => polar.Object)) {
                DelayShaper = _ => TimeSpan.Zero,
                StopRoutinesBeforeParkTimeout = TimeSpan.FromMilliseconds(50),
            };

            for (var i = 0; i < 3; i++) {
                service.OnFault(Fault(DeviceType.Telescope, EquipmentFaultKind.StallTimeout));
                await service.WhenIdleAsync().WaitAsync(TimeSpan.FromSeconds(10));
            }

            telescope.Verify(t => t.ParkAsync(It.IsAny<ParkRequestDto>(), It.IsAny<string?>(), It.IsAny<CancellationToken>()), Times.Once);
            never.TrySetResult(Accepted);
        }

        [Test]
        public async Task The_third_camera_op_fault_pauses_the_sequence() {
            var run = Guid.NewGuid();
            sequencer.Setup(s => s.PauseActiveRunsAsync(It.IsAny<CancellationToken>()))
                .ReturnsAsync(new List<Guid> { run });
            for (var i = 0; i < 3; i++) {
                service.OnFault(Fault(DeviceType.Camera, EquipmentFaultKind.OpError));
                await service.WhenIdleAsync();
            }

            Assert.That(Actions().Last(), Is.EqualTo("escalated"));
            var payload = ActionPayload("escalated");
            Assert.That(payload.GetProperty("terminal").GetString(), Is.EqualTo("pause_sequence"));
            Assert.That(payload.GetProperty("paused_runs").GetInt32(), Is.EqualTo(1));
            sequencer.Verify(s => s.LeaveToThePerson(new List<Guid> { run }, false), Times.Once, "no reaction takes it on again (#2406)");
            telescope.Verify(t => t.ParkAsync(It.IsAny<ParkRequestDto>(), It.IsAny<string?>(), It.IsAny<CancellationToken>()), Times.Never,
                "a camera escalation pauses — it never touches the mount");
        }

        [Test]
        public async Task A_degraded_device_is_notify_only_and_is_never_reported_recovered_by_the_ladder() {
            // Review on #1384: a ladder "reconnect" on an already-Connected device is a no-op that would
            // publish recovered while the reads still fail, dropping the amber chip back to green for
            // the rest of the outage. The device's own Recovered (reads back) is the only clear.
            foreach (var type in new[] { DeviceType.FilterWheel, DeviceType.Camera, DeviceType.Focuser, DeviceType.Rotator }) {
                ReconnectSucceeds(type); // would succeed if it were ever asked
                service.OnFault(Fault(type, EquipmentFaultKind.Degraded));
                await service.WhenIdleAsync();
            }

            Assert.That(Actions(), Is.All.EqualTo("notify_only"));
            Assert.That(Actions(), Does.Not.Contain("recovered").And.Not.Contain("reconnecting"));
            reconnector.Verify(r => r.RecoverAsync(It.IsAny<DeviceType>(), It.IsAny<CancellationToken>()), Times.Never,
                "no attempt: ConnectAsync on a Connected device reopens nothing");
            sequencer.Verify(s => s.PauseActiveRunsAsync(It.IsAny<CancellationToken>()), Times.Never);
            Assert.That(posted.Select(n => n.Severity), Is.All.EqualTo(NotificationSeverity.Warning));
        }

        [Test]
        public async Task Peripheral_op_fault_bursts_never_escalate() {
            for (var i = 0; i < 5; i++) {
                service.OnFault(Fault(DeviceType.Focuser, EquipmentFaultKind.StallTimeout));
                await service.WhenIdleAsync();
            }

            Assert.That(Actions(), Is.All.EqualTo("notify_only"),
                "focuser stalls stay notify-only however often they repeat (matrix row: Retry → Notify)");
            sequencer.Verify(s => s.AbortActiveRunsAsync(It.IsAny<CancellationToken>()), Times.Never);
            sequencer.Verify(s => s.PauseActiveRunsAsync(It.IsAny<CancellationToken>()), Times.Never);
        }

        [Test]
        public async Task Advisory_kinds_never_feed_the_escalation_streak() {
            for (var i = 0; i < 5; i++) {
                service.OnFault(Fault(DeviceType.Camera, EquipmentFaultKind.CoolingDrift));
                await service.WhenIdleAsync();
            }
            service.OnFault(Fault(DeviceType.Camera, EquipmentFaultKind.OpError));
            await service.WhenIdleAsync();

            Assert.That(Actions(), Is.All.EqualTo("notify_only"),
                "five cooling-drift advisories plus one op error is not persistence");
        }

        [Test]
        public async Task A_lost_camera_pauses_the_sequence_reconnects_and_resumes() {
            var run = Guid.NewGuid();
            sequencer.Setup(s => s.PauseActiveRunsAsync(It.IsAny<CancellationToken>()))
                .ReturnsAsync(new List<Guid> { run });
            sequencer.Setup(s => s.ResumeRunsAsync(It.Is<IReadOnlyCollection<Guid>>(ids => ids.Contains(run)), It.IsAny<CancellationToken>()))
                .ReturnsAsync(1);
            ReconnectSucceeds(DeviceType.Camera);

            service.OnFault(Fault());
            await service.WhenIdleAsync();

            Assert.That(Actions(), Is.EqualTo(PauseReconnectRecover),
                "pause FIRST, then the ladder, then resume");
            Assert.That(ActionPayload("recovered").GetProperty("resumed_runs").GetInt32(), Is.EqualTo(1));
            sequencer.Verify(s => s.ResumeRunsAsync(It.IsAny<IReadOnlyCollection<Guid>>(), It.IsAny<CancellationToken>()), Times.Once);
            Assert.That(posted.Select(n => n.Severity), Does.Contain(NotificationSeverity.Info),
                "recovery posts the all-clear");
        }

        [Test]
        public async Task A_connect_still_in_flight_past_the_confirm_window_is_waited_out_not_retried() {
            // AB #1452 — a bridge that searches serial ports answers Connected=true late. The ladder
            // must keep waiting while the service reports Connecting, not walk the next rung.
            service.ConnectInFlightTimeout = TimeSpan.FromSeconds(10);
            reconnector.Setup(r => r.RecoverAsync(DeviceType.Camera, It.IsAny<CancellationToken>()))
                .ReturnsAsync(new ReconnectOutcome(1, 1));
            var connecting = new Stopwatch();
            reconnector.Setup(r => r.GetConnectionStateAsync(DeviceType.Camera, It.IsAny<CancellationToken>()))
                .ReturnsAsync(() => {
                    lock (connecting) {
                        if (!connecting.IsRunning) {
                            connecting.Start();
                        }
                        // three confirm windows (200 ms) of Connecting before the connect lands
                        return connecting.Elapsed < TimeSpan.FromMilliseconds(600)
                            ? EquipmentConnectionState.Connecting
                            : EquipmentConnectionState.Connected;
                    }
                });

            service.OnFault(Fault());
            await service.WhenIdleAsync();

            Assert.That(Actions(), Is.EqualTo(ReconnectRecover));
            Assert.That(ActionPayload("recovered").GetProperty("attempts").GetInt32(), Is.EqualTo(1),
                "the first attempt's connect landed; no rung was spent waiting on it");
            reconnector.Verify(r => r.RecoverAsync(DeviceType.Camera, It.IsAny<CancellationToken>()), Times.Once);
        }

        [Test]
        public async Task A_slow_mount_connect_gets_a_fresh_confirm_window_for_its_clean_read() {
            // #1246 + AB #1452 — an iOptron on `network` answers Connected after the confirm window,
            // then needs one clean refresh tick. That wait is timed from when the connect landed,
            // not from the dispatch, or a connect that worked counts as a failed rung.
            service.ConnectInFlightTimeout = TimeSpan.FromSeconds(10);
            reconnector.Setup(r => r.RecoverAsync(DeviceType.Telescope, It.IsAny<CancellationToken>()))
                .ReturnsAsync(new ReconnectOutcome(1, 1));
            var sinceDispatch = new Stopwatch();
            TimeSpan Elapsed() {
                lock (sinceDispatch) {
                    if (!sinceDispatch.IsRunning) {
                        sinceDispatch.Start();
                    }
                    return sinceDispatch.Elapsed;
                }
            }
            // Connecting past the 200 ms confirm window, then Connected; the clean read lands 100 ms later.
            reconnector.Setup(r => r.GetConnectionStateAsync(DeviceType.Telescope, It.IsAny<CancellationToken>()))
                .ReturnsAsync(() => Elapsed() < TimeSpan.FromMilliseconds(300)
                    ? EquipmentConnectionState.Connecting
                    : EquipmentConnectionState.Connected);
            reconnector.Setup(r => r.IsCleanlyConnected(DeviceType.Telescope)).Returns(() => Elapsed() >= TimeSpan.FromMilliseconds(400));

            service.OnFault(Fault(DeviceType.Telescope));
            await service.WhenIdleAsync();

            Assert.That(ActionPayload("recovered").GetProperty("attempts").GetInt32(), Is.EqualTo(1));
            reconnector.Verify(r => r.RecoverAsync(DeviceType.Telescope, It.IsAny<CancellationToken>()), Times.Once);
        }

        [Test]
        public async Task A_connect_stuck_in_Connecting_gives_up_at_the_in_flight_window() {
            // In-flight window well past the fixture's 200 ms confirm window, so a rung that stopped
            // at the confirm window shows up as a short gap between dispatches.
            service.ConnectInFlightTimeout = TimeSpan.FromMilliseconds(500);
            var clock = Stopwatch.StartNew();
            var dispatches = new List<TimeSpan>();
            reconnector.Setup(r => r.RecoverAsync(DeviceType.Camera, It.IsAny<CancellationToken>()))
                .Callback(() => { lock (dispatches) { dispatches.Add(clock.Elapsed); } })
                .ReturnsAsync(new ReconnectOutcome(1, 1));
            reconnector.Setup(r => r.GetConnectionStateAsync(DeviceType.Camera, It.IsAny<CancellationToken>()))
                .ReturnsAsync(EquipmentConnectionState.Connecting);

            service.OnFault(Fault());
            await service.WhenIdleAsync();

            Assert.That(Actions(), Does.Not.Contain("recovered"), "a connect that never lands is not a recovery");
            Assert.That(dispatches, Has.Count.GreaterThan(1), "the ladder walks its rungs");
            var gaps = dispatches.Zip(dispatches.Skip(1), (a, b) => b - a).ToList();
            Assert.That(gaps, Has.All.GreaterThanOrEqualTo(TimeSpan.FromMilliseconds(500)),
                "each rung waited out the in-flight window, not the 200 ms confirm window");
        }

        [Test]
        public async Task An_unrecovered_camera_exhausts_the_ladder_and_stays_paused() {
            ReconnectAlwaysFails(DeviceType.Camera);

            service.OnFault(Fault());
            await service.WhenIdleAsync();

            Assert.That(Actions(), Does.Contain("gave_up"));
            Assert.That(ActionPayload("gave_up").GetProperty("terminal").GetString(), Is.EqualTo("pause_sequence"));
            Assert.That(ActionPayload("gave_up").GetProperty("attempts").GetInt32(), Is.EqualTo(5));
            reconnector.Verify(r => r.RecoverAsync(DeviceType.Camera, It.IsAny<CancellationToken>()), Times.Exactly(5),
                "every rung of the 0/5/15/30/60 ladder ran");
            sequencer.Verify(s => s.ResumeRunsAsync(It.IsAny<IReadOnlyCollection<Guid>>(), It.IsAny<CancellationToken>()), Times.Never,
                "a dead camera must leave the sequence paused");
            Assert.That(posted.Select(n => n.Severity), Does.Contain(NotificationSeverity.Error));
        }

        [Test]
        public async Task A_device_that_comes_back_after_give_up_is_readopted_and_paused_runs_resume() {
            var run = Guid.NewGuid();
            sequencer.Setup(s => s.PauseActiveRunsAsync(It.IsAny<CancellationToken>()))
                .ReturnsAsync(new List<Guid> { run });
            sequencer.Setup(s => s.ResumeRunsAsync(It.Is<IReadOnlyCollection<Guid>>(ids => ids.Contains(run)), It.IsAny<CancellationToken>()))
                .ReturnsAsync(1);
            // Every read says Error until the ladder has given up; then the device is back — the
            // user re-seated the hub — and the first linger tick finds it. Phase-based on the
            // published actions (synchronously, so the collapsed-delay linger cannot outrun it),
            // not a read count: #1307 added release checks that read the state too.
            reconnector.Setup(r => r.RecoverAsync(DeviceType.Camera, It.IsAny<CancellationToken>()))
                .ReturnsAsync(new ReconnectOutcome(1, 1));
            reconnector.Setup(r => r.GetConnectionStateAsync(DeviceType.Camera, It.IsAny<CancellationToken>()))
                .ReturnsAsync(() => Actions().Contains("gave_up") ? EquipmentConnectionState.Connected : EquipmentConnectionState.Error);
            service.LingerMaxAttempts = 10;

            service.OnFault(Fault());
            await service.WhenIdleAsync();

            Assert.That(Actions(), Does.Contain("gave_up"), "the ladder still gave up first");
            Assert.That(Actions().Last(), Is.EqualTo("readopted"), $"the linger picked the device back up (actions: {string.Join(",", Actions())})");
            var readopted = ActionPayload("readopted");
            Assert.That(readopted.GetProperty("resumed_runs").GetInt32(), Is.EqualTo(1),
                "the runs the terminal pause left paused resume on re-adoption");
            sequencer.Verify(s => s.ResumeRunsAsync(It.Is<IReadOnlyCollection<Guid>>(ids => ids.Contains(run)), It.IsAny<CancellationToken>()), Times.Once);
            sequencer.Verify(s => s.LeaveToThePerson(It.Is<IReadOnlyCollection<Guid>>(ids => ids.Contains(run)), It.IsAny<bool>()), Times.Never, "Ara ended this pause itself (#2406)");
            Assert.That(posted.Any(n => n.Severity == NotificationSeverity.Info
                    && n.Title.Contains("re-adopted", StringComparison.Ordinal)), Is.True);
        }

        [Test]
        public async Task A_deliberate_user_disconnect_stops_the_linger_silently() {
            ReconnectAlwaysFails(DeviceType.Camera);
            var gaveUp = false;
            // After the ladder gives up, the user disconnects the camera on purpose: the
            // service state reads Disconnected (only a LOST device parks in Error).
            reconnector.Setup(r => r.GetConnectionStateAsync(DeviceType.Camera, It.IsAny<CancellationToken>()))
                .ReturnsAsync(() => gaveUp ? EquipmentConnectionState.Disconnected : EquipmentConnectionState.Error);
            service.LingerMaxAttempts = 10;

            service.OnFault(Fault());
            // Flip to "user disconnected" the moment the give-up lands (the WS publish is the signal).
            _ = Task.Run(async () => {
                while (!Actions().Contains("gave_up")) {
                    await Task.Delay(5);
                }
                gaveUp = true;
            });
            await service.WhenIdleAsync();

            Assert.That(Actions(), Does.Not.Contain("readopted"),
                "the daemon must not fight the user for a deliberately disconnected device");
            sequencer.Verify(s => s.ResumeRunsAsync(It.IsAny<IReadOnlyCollection<Guid>>(), It.IsAny<CancellationToken>()), Times.Never);
        }

        [Test]
        public async Task A_user_disconnect_mid_ladder_releases_the_episode_without_reconnecting_or_parking() {
            // #1307 — the field case: the ladder was still walking when the user disconnected the
            // mount. Before the fix the next rung re-dispatched a connect, which overwrote the user's
            // Disconnected with Error, and the linger later re-adopted the mount (AbortSlew + connect).
            // Rung 1 fails (Error throughout its confirm window); then the user disconnects, so every
            // later read says Disconnected.
            var reconnects = 0;
            reconnector.Setup(r => r.RecoverAsync(DeviceType.Telescope, It.IsAny<CancellationToken>()))
                .ReturnsAsync(() => { reconnects++; return new ReconnectOutcome(1, 1); });
            reconnector.Setup(r => r.GetConnectionStateAsync(DeviceType.Telescope, It.IsAny<CancellationToken>()))
                .ReturnsAsync(() => reconnects == 0 ? EquipmentConnectionState.Error : EquipmentConnectionState.Disconnected);
            service.LingerMaxAttempts = 10;

            service.OnFault(Fault(DeviceType.Telescope));
            await service.WhenIdleAsync();

            Assert.That(reconnects, Is.EqualTo(1), "no rung after the user's disconnect may re-dispatch a connect");
            Assert.That(Actions(), Does.Contain("released"));
            Assert.That(Actions(), Does.Not.Contain("gave_up").And.Not.Contain("readopted").And.Not.Contain("recovered"));
            telescope.Verify(t => t.ParkAsync(It.IsAny<ParkRequestDto>(), It.IsAny<string?>(), It.IsAny<CancellationToken>()), Times.Never,
                "a mount the user let go of is not parked by the terminal action");
            sequencer.Verify(s => s.ResumeRunsAsync(It.IsAny<IReadOnlyCollection<Guid>>(), It.IsAny<CancellationToken>()), Times.Never);
            Assert.That(posted.Any(n => n.Title.Contains("released", StringComparison.Ordinal)), Is.True);
        }

        [Test]
        public async Task A_user_disconnect_before_the_first_rung_releases_without_any_dispatch() {
            // The disconnect landed during the first rung's delay: nothing is dispatched at all and
            // the paused runs stay paused, which the release record says.
            var run = Guid.NewGuid();
            sequencer.Setup(s => s.PauseActiveRunsAsync(It.IsAny<CancellationToken>()))
                .ReturnsAsync(new List<Guid> { run });
            reconnector.Setup(r => r.GetConnectionStateAsync(DeviceType.Camera, It.IsAny<CancellationToken>()))
                .ReturnsAsync(EquipmentConnectionState.Disconnected);

            service.OnFault(Fault());
            await service.WhenIdleAsync();

            reconnector.Verify(r => r.RecoverAsync(It.IsAny<DeviceType>(), It.IsAny<CancellationToken>()), Times.Never);
            Assert.That(Actions(), Is.EqualTo(PauseReconnectReleased));
            Assert.That(ActionPayload("released").GetProperty("paused_runs").GetInt32(), Is.EqualTo(1));
            sequencer.Verify(s => s.LeaveToThePerson(It.Is<IReadOnlyCollection<Guid>>(ids => ids.Contains(run)), It.IsAny<bool>()), Times.Once, "nobody but the person resumes it now (#2406)");
        }

        [Test]
        public async Task A_recorded_user_disconnect_releases_the_episode_whatever_the_state_reads() {
            // #1539 — a service with the lifecycle module records the user's disconnect; the ladder
            // asks it first, so a state read that fails (and reads as Error) does not hide it.
            reconnector.Setup(r => r.GetDesiredConnection(DeviceType.Rotator)).Returns(DesiredConnection.DisconnectedByUser);
            reconnector.Setup(r => r.GetConnectionStateAsync(DeviceType.Rotator, It.IsAny<CancellationToken>()))
                .ReturnsAsync(EquipmentConnectionState.Error);

            service.OnFault(Fault(DeviceType.Rotator));
            await service.WhenIdleAsync();

            reconnector.Verify(r => r.RecoverAsync(It.IsAny<DeviceType>(), It.IsAny<CancellationToken>()), Times.Never);
            Assert.That(Actions(), Does.Contain("released").And.Not.Contain("gave_up"));
        }

        [Test]
        public async Task A_user_disconnect_with_no_retries_skips_the_terminal_park() {
            // Policy "abort_and_park" with hot reconnect off goes straight to the terminal action; a
            // user disconnect seen there must not park the mount they just released.
            SetPolicy(hotReconnect: false, onMountLost: "abort_park");
            reconnector.Setup(r => r.GetConnectionStateAsync(DeviceType.Telescope, It.IsAny<CancellationToken>()))
                .ReturnsAsync(EquipmentConnectionState.Disconnected);

            service.OnFault(Fault(DeviceType.Telescope));
            await service.WhenIdleAsync();

            telescope.Verify(t => t.ParkAsync(It.IsAny<ParkRequestDto>(), It.IsAny<string?>(), It.IsAny<CancellationToken>()), Times.Never);
            Assert.That(Actions(), Does.Contain("released").And.Not.Contain("gave_up"));
        }

        [Test]
        public async Task An_exhausted_linger_stops_re_dispatching() {
            ReconnectAlwaysFails(DeviceType.Camera);
            service.LingerMaxAttempts = 3;

            service.OnFault(Fault());
            await service.WhenIdleAsync();

            Assert.That(Actions(), Does.Not.Contain("readopted"));
            reconnector.Verify(r => r.RecoverAsync(DeviceType.Camera, It.IsAny<CancellationToken>()),
                Times.Exactly(5 + 3), "5 ladder rungs, then exactly LingerMaxAttempts linger re-dispatches");
        }

        [Test]
        public async Task A_tracking_lost_episode_never_lingers() {
            TrackingStoppedAt(hourAngle: -1);
            telescope.Setup(t => t.SetTrackingAsync(true, It.IsAny<CancellationToken>()))
                .ThrowsAsync(new InvalidOperationException("mount refuses"));
            service.LingerMaxAttempts = 10;

            service.OnFault(Fault(DeviceType.Telescope, EquipmentFaultKind.TrackingLost));
            await service.WhenIdleAsync();

            Assert.That(Actions(), Does.Contain("gave_up"));
            Assert.That(Actions(), Does.Not.Contain("readopted"),
                "tracking-lost means the mount is still CONNECTED — there is nothing to re-adopt");
            reconnector.Verify(r => r.GetConnectionStateAsync(It.IsAny<DeviceType>(), It.IsAny<CancellationToken>()),
                Times.Never);
        }

        // An app shows the newest word about a device, so "lost" makes way for "recovered".
        [Test]
        public async Task Each_notice_of_a_fault_names_its_device() {
            ReconnectSucceeds(DeviceType.Camera);

            service.OnFault(Fault(DeviceType.Camera));
            await service.WhenIdleAsync();

            List<NotificationDto> notices;
            lock (posted) { notices = [.. posted]; }
            Assert.That(string.Join("; ", notices.Select(n => n.Title)), Is.EqualTo("Camera lost — recovering; Camera recovered"));
            Assert.That(notices.Select(n => (n.RelatedEntityType, n.RelatedEntityId)), Is.All.EqualTo(("condition", "fault.camera")));
        }

        // What an app still shows: the newest word about a fault stands for those before it, a notice with no
        // condition stands by itself, and info is not shown.
        private List<NotificationDto> Standing() {
            lock (posted) {
                return [.. posted.Where((n, i) => n.Severity > NotificationSeverity.Info
                    && (n.RelatedEntityId is null || !posted.Skip(i + 1).Any(later => later.RelatedEntityId == n.RelatedEntityId)))];
            }
        }

        private string StandingTitles() => string.Join("; ", Standing().Select(n => n.Title));

        // The device is back, the night is not: the run is gone and nobody parked the mount.
        [Test]
        public async Task A_run_aborted_with_a_failed_park_still_stands_after_the_mount_is_readopted() {
            reconnector.Setup(r => r.RecoverAsync(DeviceType.Telescope, It.IsAny<CancellationToken>()))
                .ReturnsAsync(new ReconnectOutcome(1, 1));
            reconnector.Setup(r => r.GetConnectionStateAsync(DeviceType.Telescope, It.IsAny<CancellationToken>()))
                .ReturnsAsync(() => Actions().Contains("gave_up") ? EquipmentConnectionState.Connected : EquipmentConnectionState.Error);
            sequencer.Setup(s => s.AbortActiveRunsAsync(It.IsAny<CancellationToken>())).ReturnsAsync(1);
            telescope.Setup(t => t.ParkAsync(It.IsAny<ParkRequestDto>(), It.IsAny<string?>(), It.IsAny<CancellationToken>()))
                .ThrowsAsync(new InvalidOperationException("no link"));
            service.LingerMaxAttempts = 10;

            service.OnFault(Fault(DeviceType.Telescope));
            await service.WhenIdleAsync();

            Assert.That(Actions().Last(), Is.EqualTo("readopted"));
            Assert.That(StandingTitles(), Is.EqualTo("Sequence aborted, mount NOT parked"));
            Assert.That(Standing()[0].Severity, Is.EqualTo(NotificationSeverity.Error));
        }

        [Test]
        public async Task An_escalation_s_outcome_is_not_tied_to_the_fault() {
            sequencer.Setup(s => s.AbortActiveRunsAsync(It.IsAny<CancellationToken>())).ReturnsAsync(1);
            for (var i = 0; i < 3; i++) {
                service.OnFault(Fault(DeviceType.Telescope, EquipmentFaultKind.StallTimeout));
                await service.WhenIdleAsync();
            }
            // Later the same night the link drops and comes back.
            ReconnectSucceeds(DeviceType.Telescope);
            service.OnFault(Fault(DeviceType.Telescope));
            await service.WhenIdleAsync();

            Assert.That(StandingTitles(), Is.EqualTo("Telescope: persistent op faults"));
        }

        [TestCase(true)]
        [TestCase(false)]
        public async Task A_device_that_is_back_without_its_run_says_the_run_is_still_paused(bool afterGiveUp) {
            var run = Guid.NewGuid();
            sequencer.Setup(s => s.PauseActiveRunsAsync(It.IsAny<CancellationToken>())).ReturnsAsync(new List<Guid> { run });
            sequencer.Setup(s => s.DaemonPausedRunsAsync(It.IsAny<IReadOnlyCollection<Guid>>(), It.IsAny<CancellationToken>()))
                .ReturnsAsync(new List<Guid> { run });
            ReconnectSucceeds(DeviceType.Camera);
            if (afterGiveUp) {
                reconnector.Setup(r => r.GetConnectionStateAsync(DeviceType.Camera, It.IsAny<CancellationToken>()))
                    .ReturnsAsync(() => Actions().Contains("gave_up") ? EquipmentConnectionState.Connected : EquipmentConnectionState.Error);
                service.LingerMaxAttempts = 10;
            }

            service.OnFault(Fault());
            await service.WhenIdleAsync();

            Assert.That(StandingTitles(),
                Is.EqualTo(afterGiveUp ? "Camera re-adopted, sequence still paused" : "Camera recovered, sequence still paused"));
            Assert.That(Standing()[0].Message, Does.Contain("Press Resume"));
        }

        [Test]
        public async Task A_device_that_is_back_after_the_plan_was_stopped_does_not_promise_that_it_goes_on() {
            // #1871 — the camera and the mount went together, and the person stopped the plan meanwhile.
            var run = Guid.NewGuid();
            var stopped = false;
            sequencer.Setup(s => s.PauseActiveRunsAsync(It.IsAny<CancellationToken>())).ReturnsAsync(new List<Guid> { run });
            sequencer.Setup(s => s.DaemonPausedRunsAsync(It.IsAny<IReadOnlyCollection<Guid>>(), It.IsAny<CancellationToken>()))
                .ReturnsAsync(() => Volatile.Read(ref stopped) ? new List<Guid>() : new List<Guid> { run });
            var mount = new TaskCompletionSource<ReconnectOutcome>(TaskCreationOptions.RunContinuationsAsynchronously);
            ReconnectSucceeds(DeviceType.Telescope);
            reconnector.Setup(r => r.RecoverAsync(DeviceType.Telescope, It.IsAny<CancellationToken>())).Returns(mount.Task);
            var camera = new TaskCompletionSource<ReconnectOutcome>(TaskCreationOptions.RunContinuationsAsynchronously);
            ReconnectSucceeds(DeviceType.Camera);
            reconnector.Setup(r => r.RecoverAsync(DeviceType.Camera, It.IsAny<CancellationToken>())).Returns(camera.Task);
            async Task UntilAsync(Func<bool> condition, string what) {
                var deadline = DateTime.UtcNow + TimeSpan.FromSeconds(10);
                while (!condition()) {
                    Assert.That(DateTime.UtcNow, Is.LessThan(deadline), what);
                    await Task.Delay(5);
                }
            }
            NotificationDto? Back() { lock (posted) { return posted.FirstOrDefault(n => n.Title.StartsWith("Camera recovered", StringComparison.Ordinal)); } }

            service.OnFault(Fault(DeviceType.Telescope));
            service.OnFault(Fault());
            await UntilAsync(() => Actions().Count(a => a == "reconnecting") == 2, "precondition: both hold the plan");
            Volatile.Write(ref stopped, true);
            camera.SetResult(new ReconnectOutcome(1, 1));
            await UntilAsync(() => Back() is not null, "the camera is back");

            Assert.That((Back()!.Title, Back()!.Message), Is.EqualTo(("Camera recovered", "'Test Device' recovered on attempt 1.")), "there is no plan to go on");
            mount.SetResult(new ReconnectOutcome(1, 1));
            await service.WhenIdleAsync();
        }

        [Test]
        public async Task A_device_taken_away_by_hand_says_the_run_is_still_paused() {
            sequencer.Setup(s => s.PauseActiveRunsAsync(It.IsAny<CancellationToken>())).ReturnsAsync(new List<Guid> { Guid.NewGuid() });
            reconnector.Setup(r => r.GetConnectionStateAsync(DeviceType.Camera, It.IsAny<CancellationToken>()))
                .ReturnsAsync(EquipmentConnectionState.Disconnected);

            service.OnFault(Fault());
            await service.WhenIdleAsync();

            Assert.That(StandingTitles(), Is.EqualTo("Camera released"));
        }

        [Test]
        public async Task An_unrecovered_mount_aborts_and_best_effort_parks() {
            ReconnectAlwaysFails(DeviceType.Telescope);
            sequencer.Setup(s => s.AbortActiveRunsAsync(It.IsAny<CancellationToken>())).ReturnsAsync(1);

            service.OnFault(Fault(DeviceType.Telescope));
            await service.WhenIdleAsync();

            var gaveUp = ActionPayload("gave_up");
            Assert.That(gaveUp.GetProperty("terminal").GetString(), Is.EqualTo("abort_and_park"));
            Assert.That(gaveUp.GetProperty("aborted_runs").GetInt32(), Is.EqualTo(1));
            Assert.That(gaveUp.GetProperty("parked").GetBoolean(), Is.True);
            telescope.Verify(t => t.ParkAsync(It.IsAny<ParkRequestDto>(), It.IsAny<string?>(), It.IsAny<CancellationToken>()), Times.Once);
        }

        // #1246 — a bridge still latched after the reconnect answers Connected while every read fails:
        // that is not recovered. The ladder walks on and ends in the terminal action, which is also
        // the user's signal that the reconnect did not clear the latch.
        [Test]
        public async Task A_mount_that_reconnects_without_a_clean_read_is_not_recovered_and_the_ladder_walks_on() {
            ReconnectSucceeds(DeviceType.Telescope);
            reconnector.Setup(r => r.IsCleanlyConnected(DeviceType.Telescope)).Returns(false);
            sequencer.Setup(s => s.AbortActiveRunsAsync(It.IsAny<CancellationToken>())).ReturnsAsync(1);
            service.LingerMaxAttempts = 3; // the post-give-up linger must not re-adopt a still-latched mount either

            service.OnFault(Fault(DeviceType.Telescope));
            await service.WhenIdleAsync();

            Assert.That(Actions(), Does.Not.Contain("recovered"), "Connected with latched reads is not recovered");
            Assert.That(ActionPayload("gave_up").GetProperty("terminal").GetString(), Is.EqualTo("abort_and_park"));
            NotificationDto notRecovered;
            lock (posted) { notRecovered = posted.Find(n => n.Title.Contains("not recovered", StringComparison.Ordinal))!; }
            Assert.That(notRecovered, Is.Not.Null, "the give-up notice is the 'reconnect did not clear the latch' signal");
            Assert.That(Actions(), Does.Not.Contain("readopted"), "nor is the linger fooled by Connected-but-latched");
            // Every rung and every linger tick re-dispatched the connect (the pair that clears the bridge).
            reconnector.Verify(r => r.RecoverAsync(DeviceType.Telescope, It.IsAny<CancellationToken>()), Times.AtLeast(2));
        }

        [Test]
        public async Task The_linger_readopts_a_latched_mount_only_once_it_reads_cleanly() {
            ReconnectSucceeds(DeviceType.Telescope);
            var clean = false;
            reconnector.Setup(r => r.IsCleanlyConnected(DeviceType.Telescope)).Returns(() => Volatile.Read(ref clean));
            service.LingerMaxAttempts = 10;

            service.OnFault(Fault(DeviceType.Telescope));
            _ = Task.Run(async () => {
                while (!Actions().Contains("gave_up")) {
                    await Task.Delay(5);
                }
                await Task.Delay(50); // a linger tick or two sees Connected-but-latched first
                Volatile.Write(ref clean, true); // the bridge finally answers
            });
            await service.WhenIdleAsync();

            Assert.That(Actions(), Does.Contain("gave_up"));
            Assert.That(Actions().Last(), Is.EqualTo("readopted"), "re-adopted once a read succeeded, not before");
        }

        [Test]
        public async Task A_mount_that_reconnects_with_a_clean_read_is_recovered() {
            ReconnectSucceeds(DeviceType.Telescope);
            reconnector.Setup(r => r.IsCleanlyConnected(DeviceType.Telescope)).Returns(true);

            service.OnFault(Fault(DeviceType.Telescope));
            await service.WhenIdleAsync();

            Assert.That(Actions(), Does.Contain("recovered"));
            Assert.That(Actions(), Does.Not.Contain("gave_up"));
        }

        [Test]
        public async Task A_camera_reconnect_is_recovered_by_its_own_gate_whatever_the_mount_reads() {
            ReconnectSucceeds(DeviceType.Camera);
            reconnector.Setup(r => r.IsCleanlyConnected(DeviceType.Telescope)).Returns(false);

            service.OnFault(Fault(DeviceType.Camera));
            await service.WhenIdleAsync();

            Assert.That(Actions(), Does.Contain("recovered"), "the clean-read gate is the device's own");
        }

        [Test]
        public async Task A_failed_park_is_reported_not_thrown() {
            ReconnectAlwaysFails(DeviceType.Telescope);
            telescope.Setup(t => t.ParkAsync(It.IsAny<ParkRequestDto>(), It.IsAny<string?>(), It.IsAny<CancellationToken>()))
                .ThrowsAsync(new InvalidOperationException("mount is gone"));

            service.OnFault(Fault(DeviceType.Telescope));
            await service.WhenIdleAsync();

            Assert.That(ActionPayload("gave_up").GetProperty("parked").GetBoolean(), Is.False,
                "the usual §42.3 case — a mount that never reconnected can't park either");
        }

        [Test]
        public async Task Lost_tracking_reenables_tracking_instead_of_reconnecting() {
            TrackingStoppedAt(hourAngle: -1, reenableWorks: true); // well east of the meridian; tracking really came back

            service.OnFault(Fault(DeviceType.Telescope, EquipmentFaultKind.TrackingLost));
            await service.WhenIdleAsync();

            telescope.Verify(t => t.SetTrackingAsync(true, It.IsAny<CancellationToken>()), Times.Once);
            reconnector.Verify(r => r.RecoverAsync(It.IsAny<DeviceType>(), It.IsAny<CancellationToken>()), Times.Never);
            Assert.That(Actions(), Does.Contain("recovered"));
        }

        // ── 2026-12-03 rig: the mount stopped at its own meridian limit and the run imaged on for 1.5 h ──

        private static readonly Guid TrackingRun = Guid.NewGuid();
        private readonly List<string> heldTexts = new();

        // A LIGHT run that needs tracking; reenableWorks: fresh tracking reads come once Ara turned it on.
        private void TrackingStoppedAt(double? hourAngle, double flipMaxMinutes = 10, bool reenableWorks = false) {
            telescope.Setup(t => t.TrackingStopPosition()).Returns((hourAngle, flipMaxMinutes));
            var turnedOn = false;
            telescope.Setup(t => t.SetTrackingAsync(true, It.IsAny<CancellationToken>()))
                .Callback(() => { NoteTrackingWrite(); Volatile.Write(ref turnedOn, true); }).Returns(Task.CompletedTask);
            telescope.Setup(t => t.TrackingConfirmedTicks).Returns(() => reenableWorks && Volatile.Read(ref turnedOn) ? 2 : 0);
            RunsNeedTracking(holdable: [TrackingRun]);
            sequencer.Setup(s => s.PauseRunsAsync(It.IsAny<IReadOnlyCollection<Guid>>(), true, It.IsAny<CancellationToken>()))
                .ReturnsAsync(new List<Guid> { TrackingRun });
            sequencer.Setup(s => s.DaemonPausedRunsAsync(It.IsAny<IReadOnlyCollection<Guid>>(), It.IsAny<CancellationToken>()))
                .ReturnsAsync(new List<Guid> { TrackingRun });
            sequencer.Setup(s => s.HoldRunsForUserAsync(It.IsAny<IReadOnlyCollection<Guid>>(), It.IsAny<string>(), It.IsAny<string>(), It.IsAny<CancellationToken>()))
                .Callback<IReadOnlyCollection<Guid>, string, string, CancellationToken>((_, _, text, _) => { lock (heldTexts) { heldTexts.Add(text); } })
                .ReturnsAsync(1);
        }

        private void RunsNeedTracking(Guid[]? holdable = null, Guid[]? userPaused = null, int? unfinished = null) {
            holdable ??= [];
            userPaused ??= [];
            sequencer.Setup(s => s.RunsNeedingTrackingAsync(It.IsAny<CancellationToken>()))
                .ReturnsAsync(new TrackingRuns(holdable, userPaused, unfinished ?? holdable.Length + userPaused.Length));
        }

        private string? PostedMessage(string title) {
            lock (posted) {
                return posted.LastOrDefault(n => n.Title == title)?.Message;
            }
        }

        private string HeldText() {
            lock (heldTexts) {
                Assert.That(heldTexts, Has.Count.EqualTo(1), "the run is held for the user once");
                return heldTexts[0];
            }
        }

        [Test]
        public async Task A_reenable_the_mount_only_echoes_is_not_recovered() {
            // The bridge answers tracking=true for 2 s after the write, whatever the mount does (the rig's "recovered on attempt 1").
            telescope.Setup(t => t.GetAsync(It.IsAny<CancellationToken>()))
                .ReturnsAsync(new TelescopeDto("t1", "Mount", EquipmentConnectionState.Connected, null,
                    new TelescopeStateDto("tracking", null, null, Tracking: true, Parked: false, AtHome: false)));
            TrackingStoppedAt(hourAngle: -2); // 2 h east: far from the meridian

            service.OnFault(Fault(DeviceType.Telescope, EquipmentFaultKind.TrackingLost));
            await service.WhenIdleAsync();

            Assert.That(Actions(), Does.Not.Contain("recovered"));
            sequencer.Verify(s => s.ResumeRunsAsync(It.IsAny<IReadOnlyCollection<Guid>>(), It.IsAny<CancellationToken>()), Times.Never,
                "the run must not image on while the mount stands still");
            Assert.That(HeldText(), Does.Contain("did not start again"));
            sequencer.Verify(s => s.HoldRunsForUserAsync(It.Is<IReadOnlyCollection<Guid>>(ids => ids.Contains(TrackingRun)),
                SequencerService.TrackingLostReasonCode, It.IsAny<string>(), It.IsAny<CancellationToken>()), Times.Once);
        }

        [Test]
        public async Task Tracking_lost_at_the_meridian_holds_the_run_without_turning_tracking_on() {
            TrackingStoppedAt(hourAngle: 0.01); // the rig: the mount's own limit, just past the meridian

            service.OnFault(Fault(DeviceType.Telescope, EquipmentFaultKind.TrackingLost));
            await service.WhenIdleAsync();

            telescope.Verify(t => t.SetTrackingAsync(true, It.IsAny<CancellationToken>()), Times.Never,
                "turning tracking on past the mount's limit could drive it into the pier");
            Assert.That(HeldText(), Does.Contain("Stop before meridian"));
            Assert.That(ActionPayload("gave_up").GetProperty("terminal").GetString(), Is.EqualTo("pause_sequence"));
            lock (posted) {
                Assert.That(posted.Any(n => n.Title == "Mount stopped tracking: run paused" && n.Message == heldTexts[0]), Is.True);
            }
        }

        [Test]
        public async Task Tracking_lost_with_an_unknown_position_holds_without_turning_tracking_on() {
            TrackingStoppedAt(hourAngle: null);

            service.OnFault(Fault(DeviceType.Telescope, EquipmentFaultKind.TrackingLost));
            await service.WhenIdleAsync();

            telescope.Verify(t => t.SetTrackingAsync(true, It.IsAny<CancellationToken>()), Times.Never);
            Assert.That(HeldText(), Does.Contain("could not read where it is pointing"));
        }

        [Test]
        public async Task Tracking_lost_stops_the_light_in_progress() {
            TrackingStoppedAt(hourAngle: 0.01);

            service.OnFault(Fault(DeviceType.Telescope, EquipmentFaultKind.TrackingLost));
            await service.WhenIdleAsync();

            sequencer.Verify(s => s.PauseRunsAsync(It.Is<IReadOnlyCollection<Guid>>(ids => ids.Contains(TrackingRun)), true,
                It.IsAny<CancellationToken>()), Times.AtLeastOnce, "the light in flight is trailed: it is stopped and taken again");
            sequencer.Verify(s => s.PauseActiveRunsAsync(It.IsAny<CancellationToken>()), Times.Never);
        }

        // ── #2368: tracking reads on again, or the bad weather parked the mount, while the sky holds the run ──

        [TestCase(SkyHold.WaitsForThePerson, NotificationSeverity.Warning, "Telescope recovered, sequence still paused", FaultReactionService.SkyText)]
        [TestCase(SkyHold.GoesOnByItself, NotificationSeverity.Info, "Telescope recovered", FaultReactionService.SkyGoesOnText)]
        public async Task Tracking_that_reads_on_again_under_an_unsafe_sky_says_that_the_run_waits(SkyHold sky, NotificationSeverity severity, string title, string text) {
            TrackingStoppedAt(hourAngle: -2);
            telescope.Setup(t => t.TrackingConfirmedTicks).Returns(2);
            sequencer.Setup(s => s.WaitsForTheSky(TrackingRun)).Returns(sky);

            service.OnFault(Fault(DeviceType.Telescope, EquipmentFaultKind.TrackingLost));
            await service.WhenIdleAsync();

            sequencer.Verify(s => s.ResumeRunsAsync(It.IsAny<IReadOnlyCollection<Guid>>(), It.IsAny<CancellationToken>()), Times.Once, "the release that asks the sky");
            sequencer.Verify(s => s.ResumeRunsAsync(It.IsAny<IReadOnlyCollection<Guid>>(), It.IsAny<bool>(), It.IsAny<CancellationToken>()), Times.Never);
            Assert.That((posted[^1].Severity, posted[^1].Title), Is.EqualTo((severity, title)));
            Assert.That(posted[^1].Message, Is.EqualTo("'Test Device' is tracking again. " + text));
        }

        [TestCase(SkyHold.WaitsForThePerson, NotificationSeverity.Warning, FaultReactionService.SkyText)]
        [TestCase(SkyHold.GoesOnByItself, NotificationSeverity.Info, FaultReactionService.SkyGoesOnText)]
        public async Task A_mount_the_weather_parked_while_tracking_was_off_is_not_called_used(SkyHold sky, NotificationSeverity severity, string text) {
            TrackingStoppedAt(hourAngle: -2);
            telescope.Setup(t => t.GetAsync(It.IsAny<CancellationToken>()))
                .ReturnsAsync(new TelescopeDto("t1", "Mount", EquipmentConnectionState.Connected, null,
                    new TelescopeStateDto("parked", null, null, Tracking: false, Parked: true, AtHome: false)));
            sequencer.Setup(s => s.WaitsForTheSky(TrackingRun)).Returns(sky);

            service.OnFault(Fault(DeviceType.Telescope, EquipmentFaultKind.TrackingLost));
            await service.WhenIdleAsync();

            telescope.Verify(t => t.SetTrackingAsync(true, It.IsAny<CancellationToken>()), Times.Never);
            Assert.That(posted[^1].Severity, Is.EqualTo(severity));
            Assert.That(PostedMessage("Mount stopped tracking"), Is.EqualTo("'Test Device' stopped tracking, and Ara does not turn it back on now. " + text));
        }

        // ── #1589: a stop near the meridian names both fixes ──

        private const string StopBeforeMeridianText =
            "The mount stopped tracking on its own before Ara paused for the flip. In Ara, set \"Stop before meridian\" to a longer time "
            + "(Settings → Unattended running → When to stop, or the Mount window in Simple Mode), or set the mount's own meridian "
            + "limit later. Then press Resume.";

        private const string ReenableFailedText =
            "The mount stopped tracking and did not start again when Ara turned it back on. "
            + "Check the mount, then press Resume to try again.";

        [Test]
        public async Task A_stop_just_past_the_meridian_with_auto_flip_names_Stop_before_meridian() {
            TrackingStoppedAt(hourAngle: 0.01);

            service.OnFault(Fault(DeviceType.Telescope, EquipmentFaultKind.TrackingLost));
            await service.WhenIdleAsync();

            Assert.That(HeldText(), Is.EqualTo(StopBeforeMeridianText));
            Assert.That(PostedMessage("Mount stopped tracking: run paused"), Is.EqualTo(StopBeforeMeridianText));
        }

        [Test]
        public async Task A_stop_20_min_east_whose_reenable_fails_names_Stop_before_meridian() {
            SetPolicy(meridianPauseMin: 15);
            TrackingStoppedAt(hourAngle: -20 / 60.0); // before Ara's 15 min pause: the mount's own limit came first

            service.OnFault(Fault(DeviceType.Telescope, EquipmentFaultKind.TrackingLost));
            await service.WhenIdleAsync();

            telescope.Verify(t => t.SetTrackingAsync(true, It.IsAny<CancellationToken>()), Times.AtLeastOnce,
                "east of the meridian Ara still tries to turn tracking back on");
            Assert.That(HeldText(), Is.EqualTo(StopBeforeMeridianText));
        }

        [Test]
        public async Task A_stop_45_min_east_names_only_the_mount_limit_because_no_pause_choice_reaches_it() {
            SetPolicy(meridianPauseMin: 5);
            TrackingStoppedAt(hourAngle: -0.75); // 45 min east: even the largest pause (30 min) comes after this stop

            service.OnFault(Fault(DeviceType.Telescope, EquipmentFaultKind.TrackingLost));
            await service.WhenIdleAsync();

            Assert.That(HeldText(), Is.EqualTo(
                "The mount stopped tracking on its own before Ara paused for the flip. Set the mount's own meridian limit later, "
                + "then press Resume."));
        }

        [Test]
        public async Task A_stop_90_min_east_keeps_the_did_not_start_again_text() {
            SetPolicy(meridianPauseMin: 15);
            TrackingStoppedAt(hourAngle: -1.5); // more than an hour before Ara's pause: not the meridian limit

            service.OnFault(Fault(DeviceType.Telescope, EquipmentFaultKind.TrackingLost));
            await service.WhenIdleAsync();

            Assert.That(HeldText(), Is.EqualTo(ReenableFailedText));
        }

        [Test]
        public async Task At_the_largest_pause_a_meridian_stop_names_only_the_mount_limit() {
            SetPolicy(meridianPauseMin: 30);
            TrackingStoppedAt(hourAngle: 0.01);

            service.OnFault(Fault(DeviceType.Telescope, EquipmentFaultKind.TrackingLost));
            await service.WhenIdleAsync();

            Assert.That(HeldText(), Is.EqualTo(
                "The mount stopped tracking on its own before Ara paused for the flip. Set the mount's own meridian limit later, "
                + "then press Resume."));
        }

        [Test]
        public async Task With_auto_flip_off_a_stop_past_the_meridian_says_at_or_past_the_meridian() {
            SetPolicy(meridianFlipAuto: false);
            TrackingStoppedAt(hourAngle: 0.01);

            service.OnFault(Fault(DeviceType.Telescope, EquipmentFaultKind.TrackingLost));
            await service.WhenIdleAsync();

            Assert.That(HeldText(), Does.Contain("at or past the meridian").And.Not.Contain("Stop before meridian"));
        }

        // ── 2026-12-03 review ──

        [Test]
        public async Task A_tracking_stop_that_reads_on_again_resumes_the_run_without_a_hold() {
            // A link blip: three failed reads looked like a stop, and the next fresh read says tracking.
            TrackingStoppedAt(hourAngle: null);
            telescope.Setup(t => t.TrackingConfirmedTicks).Returns(1);

            service.OnFault(Fault(DeviceType.Telescope, EquipmentFaultKind.TrackingLost));
            await service.WhenIdleAsync();

            sequencer.Verify(s => s.HoldRunsForUserAsync(It.IsAny<IReadOnlyCollection<Guid>>(), It.IsAny<string>(), It.IsAny<string>(),
                It.IsAny<CancellationToken>()), Times.Never, "a mount that never stopped is not held");
            sequencer.Verify(s => s.ResumeRunsAsync(It.Is<IReadOnlyCollection<Guid>>(ids => ids.Contains(TrackingRun)), It.IsAny<CancellationToken>()),
                Times.Once);
            telescope.Verify(t => t.SetTrackingAsync(It.IsAny<bool>(), It.IsAny<CancellationToken>()), Times.Never);
            Assert.That(Actions(), Does.Contain("recovered").And.Not.Contain("gave_up"));
        }

        [Test]
        public async Task A_darks_or_flats_run_is_neither_paused_nor_held_when_tracking_stops() {
            TrackingStoppedAt(hourAngle: 0.01);
            RunsNeedTracking(unfinished: 1); // a run goes on, but no LIGHT frame is ahead

            service.OnFault(Fault(DeviceType.Telescope, EquipmentFaultKind.TrackingLost));
            await service.WhenIdleAsync();

            sequencer.Verify(s => s.PauseRunsAsync(It.IsAny<IReadOnlyCollection<Guid>>(), It.IsAny<bool>(), It.IsAny<CancellationToken>()), Times.Never);
            sequencer.Verify(s => s.HoldRunsForUserAsync(It.IsAny<IReadOnlyCollection<Guid>>(), It.IsAny<string>(), It.IsAny<string>(),
                It.IsAny<CancellationToken>()), Times.Never, "a darks run needs no tracking: no hold, no alarm");
            Assert.That(Actions(), Is.EqualTo(NotifyOnly));
            Assert.That(PostedMessage("Mount stopped tracking"), Is.EqualTo(FaultReactionService.NoTrackingRunStopText));
        }

        [Test]
        public async Task The_reenable_ladder_stops_when_the_user_commands_the_mount() {
            TrackingStoppedAt(hourAngle: -1);
            // Ara's own write moves the count to 1; the user's Stop Mount (or tracking off) then moves it to 2.
            var writes = 0;
            var readsAfterWrite = 0;
            telescope.Setup(t => t.SetTrackingAsync(true, It.IsAny<CancellationToken>()))
                .Callback(() => Interlocked.Increment(ref writes)).Returns(Task.CompletedTask);
            telescope.Setup(t => t.TrackingCommandGeneration)
                .Returns(() => Volatile.Read(ref writes) == 0 ? 0 : Interlocked.Increment(ref readsAfterWrite) == 1 ? 1 : 2);

            service.OnFault(Fault(DeviceType.Telescope, EquipmentFaultKind.TrackingLost));
            await service.WhenIdleAsync();

            telescope.Verify(t => t.SetTrackingAsync(true, It.IsAny<CancellationToken>()), Times.Once,
                "no rung turns tracking back on after the user's own command");
            Assert.That(Actions(), Does.Contain("released").And.Not.Contain("gave_up"));
            sequencer.Verify(s => s.LeaveToThePerson(It.Is<IReadOnlyCollection<Guid>>(ids => ids.Contains(TrackingRun)), false), Times.AtLeastOnce, "the pause is the person's to end (#2406)");
            sequencer.Verify(s => s.HoldRunsForUserAsync(It.IsAny<IReadOnlyCollection<Guid>>(), It.IsAny<string>(), It.IsAny<string>(),
                It.IsAny<CancellationToken>()), Times.Never);
        }

        [Test]
        public async Task The_reenable_ladder_stops_when_the_user_takes_the_paused_run_back() {
            TrackingStoppedAt(hourAngle: -1);
            // After Ara's first write the user presses Resume (or Stop) on the paused run: it leaves the daemon's custody.
            var writes = 0;
            telescope.Setup(t => t.SetTrackingAsync(true, It.IsAny<CancellationToken>()))
                .Callback(() => { NoteTrackingWrite(); Interlocked.Increment(ref writes); }).Returns(Task.CompletedTask);
            sequencer.Setup(s => s.DaemonPausedRunsAsync(It.IsAny<IReadOnlyCollection<Guid>>(), It.IsAny<CancellationToken>()))
                .ReturnsAsync(() => Volatile.Read(ref writes) == 0 ? new List<Guid> { TrackingRun } : new List<Guid>());

            service.OnFault(Fault(DeviceType.Telescope, EquipmentFaultKind.TrackingLost));
            await service.WhenIdleAsync();

            telescope.Verify(t => t.SetTrackingAsync(true, It.IsAny<CancellationToken>()), Times.Once,
                "no rung turns tracking back on after the user took the run back");
            Assert.That(Actions(), Does.Contain("released").And.Not.Contain("gave_up"));
            sequencer.Verify(s => s.HoldRunsForUserAsync(It.IsAny<IReadOnlyCollection<Guid>>(), It.IsAny<string>(), It.IsAny<string>(),
                It.IsAny<CancellationToken>()), Times.Never);
        }

        [Test]
        public async Task A_user_command_right_after_Aras_tracking_write_ends_the_reenable_ladder() {
            TrackingStoppedAt(hourAngle: -1);
            // Ara's write moves the count by 1, and the user's Stop Mount lands before Ara reads it back.
            long generation = 0;
            telescope.Setup(t => t.SetTrackingAsync(true, It.IsAny<CancellationToken>()))
                .Callback(() => Interlocked.Add(ref generation, 2)).Returns(Task.CompletedTask);
            telescope.Setup(t => t.TrackingCommandGeneration).Returns(() => Interlocked.Read(ref generation));

            service.OnFault(Fault(DeviceType.Telescope, EquipmentFaultKind.TrackingLost));
            await service.WhenIdleAsync();

            telescope.Verify(t => t.SetTrackingAsync(true, It.IsAny<CancellationToken>()), Times.Once,
                "the user's command is not taken for Ara's own write");
            Assert.That(Actions(), Does.Contain("released").And.Not.Contain("gave_up"));
        }

        [Test]
        public async Task An_abort_and_park_tracking_stop_at_the_meridian_reports_no_reenable_attempts() {
            SetPolicy(onTrackingLost: "reenable_then_abort_park");
            TrackingStoppedAt(hourAngle: 0.01); // at the meridian: no re-enable is tried

            service.OnFault(Fault(DeviceType.Telescope, EquipmentFaultKind.TrackingLost));
            await service.WhenIdleAsync();

            telescope.Verify(t => t.SetTrackingAsync(true, It.IsAny<CancellationToken>()), Times.Never);
            var gaveUp = ActionPayload("gave_up");
            Assert.That(gaveUp.GetProperty("terminal").GetString(), Is.EqualTo("abort_and_park"));
            Assert.That(gaveUp.GetProperty("attempts").GetInt32(), Is.Zero, "nothing was tried, so the event says 0");
        }

        [Test]
        public async Task The_reenable_ladder_never_turns_tracking_on_for_a_parked_mount() {
            TrackingStoppedAt(hourAngle: -1);
            telescope.Setup(t => t.GetAsync(It.IsAny<CancellationToken>()))
                .ReturnsAsync(new TelescopeDto("t1", "Mount", EquipmentConnectionState.Connected, null,
                    new TelescopeStateDto("parked", null, null, Tracking: false, Parked: true, AtHome: false)));

            service.OnFault(Fault(DeviceType.Telescope, EquipmentFaultKind.TrackingLost));
            await service.WhenIdleAsync();

            telescope.Verify(t => t.SetTrackingAsync(true, It.IsAny<CancellationToken>()), Times.Never, "the user parked it");
            Assert.That(Actions(), Does.Contain("released"));
        }

        [Test]
        public async Task Tracking_lost_holds_a_run_another_reaction_had_already_paused() {
            var weatherRun = Guid.NewGuid();
            TrackingStoppedAt(hourAngle: 0.01);
            RunsNeedTracking(holdable: [weatherRun]); // paused by the weather reaction: not paused again here
            sequencer.Setup(s => s.PauseRunsAsync(It.IsAny<IReadOnlyCollection<Guid>>(), true, It.IsAny<CancellationToken>()))
                .ReturnsAsync(new List<Guid>());

            service.OnFault(Fault(DeviceType.Telescope, EquipmentFaultKind.TrackingLost));
            await service.WhenIdleAsync();

            sequencer.Verify(s => s.HoldRunsForUserAsync(It.Is<IReadOnlyCollection<Guid>>(ids => ids.Contains(weatherRun)),
                SequencerService.TrackingLostReasonCode, It.IsAny<string>(), It.IsAny<CancellationToken>()), Times.Once,
                "its later auto-resume must not image a still mount");
            Assert.That(PostedMessage("Mount stopped tracking: run paused"), Does.Contain("Stop before meridian"));
        }

        [Test]
        public async Task A_stop_east_of_the_meridian_with_no_reenable_says_so() {
            SetPolicy(hotReconnect: false); // no tries: on_tracking_lost has nothing to retry with
            TrackingStoppedAt(hourAngle: -2); // 2 h east: far from the meridian

            service.OnFault(Fault(DeviceType.Telescope, EquipmentFaultKind.TrackingLost));
            await service.WhenIdleAsync();

            telescope.Verify(t => t.SetTrackingAsync(true, It.IsAny<CancellationToken>()), Times.Never);
            Assert.That(HeldText(), Is.EqualTo("The mount stopped tracking. Check the mount, then press Resume to turn tracking back on."),
                "nothing about the meridian: the mount is well east of it");
        }

        [Test]
        public async Task A_stop_while_the_user_paused_the_run_says_so() {
            TrackingStoppedAt(hourAngle: 0.01);
            RunsNeedTracking(userPaused: [TrackingRun]);

            service.OnFault(Fault(DeviceType.Telescope, EquipmentFaultKind.TrackingLost));
            await service.WhenIdleAsync();

            sequencer.Verify(s => s.HoldRunsForUserAsync(It.IsAny<IReadOnlyCollection<Guid>>(), It.IsAny<string>(), It.IsAny<string>(),
                It.IsAny<CancellationToken>()), Times.Never, "the user owns that pause");
            Assert.That(PostedMessage("Mount stopped tracking"), Is.EqualTo(FaultReactionService.UserPausedTrackingStopText),
                "never 'no run was going' while a run is paused");
        }

        [Test]
        public void The_tracking_confirm_window_outlasts_the_grace_window_and_two_fresh_reads() {
            using var fresh = new FaultReactionService();
            var needed = DeviceLifecycle<ITelescopeDevice>.DefaultRefreshInterval
                * (MountTrackingWatch.DefaultCommandGraceTicks + FaultReactionService.TrackingConfirmTicks);
            Assert.That(fresh.TrackingConfirmTimeout, Is.GreaterThan(needed),
                "a re-enable that works must have time to show it");
        }

        // ── §42.2 guider row: the guider's faults enter the hub and the shared reaction runs on_guider_lost ──

        private static EquipmentFaultEvent GuiderFault(EquipmentFaultKind kind, string details) =>
            new(DeviceType.Guider, null, "PHD2", kind, details, new DateTimeOffset(2026, 7, 10, 4, 0, 0, TimeSpan.Zero));

        private (EquipmentFaultHub Hub, FaultReactionService Service, Mock<IFaultLogService> Log) GuiderRig() {
            var log = new Mock<IFaultLogService>();
            log.Setup(l => l.RecordActionAsync(It.IsAny<EquipmentFaultEvent>(), It.IsAny<string>(), It.IsAny<DateTimeOffset?>(), It.IsAny<CancellationToken>()))
                .Returns(Task.CompletedTask);
            log.Setup(l => l.ResolveAsync(It.IsAny<EquipmentFaultEvent>(), It.IsAny<DateTimeOffset>(), It.IsAny<CancellationToken>())).ReturnsAsync(true);
            var hub = new EquipmentFaultHub(ws.Object, logger: null, faultLog: log.Object);
            var guiderService = new FaultReactionService(hub, reconnector.Object, profiles.Object, () => sequencer.Object,
                telescope.Object, notifications.Object, ws.Object, faultLog: log.Object) {
                ReleasePollInterval = TimeSpan.FromMilliseconds(10),
                GuideCameraDropGrace = TimeSpan.Zero,
            };
            guiderService.StartAsync(CancellationToken.None).GetAwaiter().GetResult();
            return (hub, guiderService, log);
        }

        private static async Task<bool> WaitUntilAsync(Func<bool> condition) {
            var deadline = DateTime.UtcNow.AddSeconds(10);
            while (DateTime.UtcNow < deadline && !condition()) {
                await Task.Delay(5);
            }
            return condition();
        }

        [Test]
        public async Task A_guider_star_lost_pauses_adoptably_and_publishes_sequence_paused() {
            var run = Guid.NewGuid();
            sequencer.Setup(s => s.PauseActiveRunsAsync(true, It.IsAny<CancellationToken>())).ReturnsAsync(new List<Guid> { run });
            var (hub, guiderService, _) = GuiderRig();
            using var _ = guiderService;

            hub.Publish(GuiderFault(EquipmentFaultKind.TrackingLost, "star_lost"));

            Assert.That(await WaitUntilAsync(() => Actions().Contains("sequence_paused")), Is.True);
            sequencer.Verify(s => s.PauseActiveRunsAsync(true, It.IsAny<CancellationToken>()), Times.Once, "adoptable: safety may take the pause over");
            sequencer.Verify(s => s.PauseActiveRunsAsync(It.IsAny<CancellationToken>()), Times.Never);
            var payload = ActionPayload("sequence_paused");
            Assert.That(payload.GetProperty("device_type").GetString(), Is.EqualTo("guider"));
            Assert.That(payload.GetProperty("kind").GetString(), Is.EqualTo("tracking_lost"));
            Assert.That(payload.GetProperty("paused_runs").GetInt32(), Is.EqualTo(1));
            lock (published) {
                Assert.That(published.Select(e => e.Type), Does.Contain(WsEventCatalog.EquipmentFault.Token));
            }
            // The action goes out first, the notification follows.
            Assert.That(await WaitUntilAsync(() => { lock (posted) { return posted.Any(n => n.Title == "Guide star lost — sequence paused"); } }), Is.True);
        }

        [Test]
        public async Task A_guider_link_down_pauses_non_adoptably() {
            sequencer.Setup(s => s.PauseActiveRunsAsync(It.IsAny<CancellationToken>())).ReturnsAsync(new List<Guid> { Guid.NewGuid() });
            var (hub, guiderService, _) = GuiderRig();
            using var _ = guiderService;

            hub.Publish(GuiderFault(EquipmentFaultKind.Disconnected, "link_down"));

            Assert.That(await WaitUntilAsync(() => Actions().Contains("sequence_paused")), Is.True);
            sequencer.Verify(s => s.PauseActiveRunsAsync(It.IsAny<CancellationToken>()), Times.Once);
            sequencer.Verify(s => s.PauseActiveRunsAsync(true, It.IsAny<CancellationToken>()), Times.Never);
            reconnector.Verify(r => r.RecoverAsync(It.IsAny<DeviceType>(), It.IsAny<CancellationToken>()), Times.Never,
                "no Recovery rung in this slice: the guider service runs its own recoveries");
        }

        [Test]
        public async Task Recovered_from_the_hub_resumes_exactly_the_paused_runs_and_resolves_the_row() {
            var run = Guid.NewGuid();
            sequencer.Setup(s => s.PauseActiveRunsAsync(true, It.IsAny<CancellationToken>())).ReturnsAsync(new List<Guid> { run });
            sequencer.Setup(s => s.ResumeRunsAsync(It.IsAny<IReadOnlyCollection<Guid>>(), It.IsAny<CancellationToken>()))
                .ReturnsAsync((IReadOnlyCollection<Guid> ids, CancellationToken _) => ids.Count);
            var (hub, guiderService, log) = GuiderRig();
            using var _ = guiderService;
            var fault = GuiderFault(EquipmentFaultKind.TrackingLost, "star_lost");

            hub.Publish(fault);
            Assert.That(await WaitUntilAsync(() => Actions().Contains("sequence_paused")), Is.True);
            sequencer.Verify(s => s.ResumeRunsAsync(It.IsAny<IReadOnlyCollection<Guid>>(), It.IsAny<CancellationToken>()), Times.Never,
                "the episode waits for the guider's recovery");
            hub.Recovered(fault);
            await guiderService.WhenIdleAsync();

            sequencer.Verify(s => s.ResumeRunsAsync(It.Is<IReadOnlyCollection<Guid>>(ids => ids.Single() == run), It.IsAny<CancellationToken>()), Times.Once);
            log.Verify(l => l.ResolveAsync(fault, It.IsAny<DateTimeOffset>(), It.IsAny<CancellationToken>()), Times.Once);
            Assert.That(Actions(), Does.Contain("recovered"));
            Assert.That(posted.Select(n => n.Title), Does.Contain("Guide star back — sequence resumed"));
        }

        [Test]
        public async Task A_Recovered_that_lands_while_the_pause_is_still_being_placed_still_resumes() {
            var run = Guid.NewGuid();
            var pausing = new TaskCompletionSource<IReadOnlyList<Guid>>(TaskCreationOptions.RunContinuationsAsynchronously);
            sequencer.Setup(s => s.PauseActiveRunsAsync(true, It.IsAny<CancellationToken>())).Returns(pausing.Task);
            sequencer.Setup(s => s.ResumeRunsAsync(It.IsAny<IReadOnlyCollection<Guid>>(), It.IsAny<CancellationToken>())).ReturnsAsync(1);
            var (hub, guiderService, _) = GuiderRig();
            using var _ = guiderService;
            var fault = GuiderFault(EquipmentFaultKind.TrackingLost, "star_lost");

            hub.Publish(fault);
            hub.Recovered(fault); // the star is back before the pause landed
            pausing.SetResult(new List<Guid> { run });
            await guiderService.WhenIdleAsync();

            sequencer.Verify(s => s.ResumeRunsAsync(It.Is<IReadOnlyCollection<Guid>>(ids => ids.Single() == run), It.IsAny<CancellationToken>()), Times.Once);
        }

        [Test]
        public async Task A_Recovered_for_a_fault_folded_into_the_running_episode_does_not_end_it() {
            sequencer.Setup(s => s.PauseActiveRunsAsync(It.IsAny<CancellationToken>())).ReturnsAsync(new List<Guid> { Guid.NewGuid() });
            var (hub, guiderService, _) = GuiderRig();
            using var _ = guiderService;
            var first = GuiderFault(EquipmentFaultKind.Disconnected, "link_down");
            var duplicate = GuiderFault(EquipmentFaultKind.Disconnected, "equipment_disconnected");

            hub.Publish(first);
            Assert.That(await WaitUntilAsync(() => Actions().Contains("sequence_paused")), Is.True);
            hub.Publish(duplicate); // one episode per device type: dropped by the module (the hub still records its row)
            hub.Recovered(duplicate);
            await Task.Delay(100);

            sequencer.Verify(s => s.ResumeRunsAsync(It.IsAny<IReadOnlyCollection<Guid>>(), It.IsAny<CancellationToken>()), Times.Never,
                "the episode's own fault has not recovered");
            sequencer.Verify(s => s.PauseActiveRunsAsync(It.IsAny<CancellationToken>()), Times.Once);
            hub.Recovered(first);
            await guiderService.WhenIdleAsync();
            sequencer.Verify(s => s.ResumeRunsAsync(It.IsAny<IReadOnlyCollection<Guid>>(), It.IsAny<CancellationToken>()), Times.Once);
        }

        [Test]
        public async Task Skip_target_publishes_skipped_with_the_run_count_and_does_not_pause() {
            SetPolicy(onGuiderLost: "skip_target");
            sequencer.Setup(s => s.SkipActiveRunsAsync(It.IsAny<CancellationToken>())).ReturnsAsync(2);
            var (hub, guiderService, log) = GuiderRig();
            using var _ = guiderService;
            var fault = GuiderFault(EquipmentFaultKind.Disconnected, "equipment_disconnected");

            hub.Publish(fault);
            await Task.Delay(50);
            await guiderService.WhenIdleAsync();

            Assert.That(Actions(), Is.EqualTo(Skipped));
            Assert.That(ActionPayload("skipped").GetProperty("skipped_runs").GetInt32(), Is.EqualTo(2));
            log.Verify(l => l.RecordActionAsync(fault, "skipped", null, It.IsAny<CancellationToken>()), Times.Once);
            sequencer.Verify(s => s.PauseActiveRunsAsync(It.IsAny<CancellationToken>()), Times.Never);
            sequencer.Verify(s => s.PauseActiveRunsAsync(true, It.IsAny<CancellationToken>()), Times.Never);
        }

        [Test]
        public async Task Abort_sequence_aborts_the_runs_without_parking_the_mount() {
            SetPolicy(onGuiderLost: "abort_sequence");
            sequencer.Setup(s => s.AbortActiveRunsAsync(It.IsAny<CancellationToken>())).ReturnsAsync(1);
            var (hub, guiderService, log) = GuiderRig();
            using var _ = guiderService;
            var fault = GuiderFault(EquipmentFaultKind.TrackingLost, "star_lost");

            hub.Publish(fault);
            await Task.Delay(50);
            await guiderService.WhenIdleAsync();

            sequencer.Verify(s => s.AbortActiveRunsAsync(It.IsAny<CancellationToken>()), Times.Once);
            telescope.Verify(t => t.ParkAsync(It.IsAny<ParkRequestDto>(), It.IsAny<string?>(), It.IsAny<CancellationToken>()), Times.Never,
                "park on abort is not part of the guider row");
            sequencer.Verify(s => s.PauseActiveRunsAsync(It.IsAny<CancellationToken>()), Times.Never);
            Assert.That(Actions(), Is.EqualTo(GaveUp));
            Assert.That(ActionPayload("gave_up").GetProperty("aborted_runs").GetInt32(), Is.EqualTo(1));
            log.Verify(l => l.RecordActionAsync(fault, "gave_up:abort", null, It.IsAny<CancellationToken>()), Times.Once);
        }

        [Test]
        public async Task A_guider_fault_with_no_run_active_is_notify_only() {
            var (hub, guiderService, log) = GuiderRig();
            using var _ = guiderService;
            var fault = GuiderFault(EquipmentFaultKind.Disconnected, "link_down");

            hub.Publish(fault);
            await Task.Delay(50);
            await guiderService.WhenIdleAsync();

            Assert.That(Actions(), Is.EqualTo(NotifyOnly));
            log.Verify(l => l.RecordActionAsync(fault, "notify_only", null, It.IsAny<CancellationToken>()), Times.Once);
            Assert.That(posted.Select(n => n.Title), Is.EqualTo(GuidingLostTitle));
            sequencer.Verify(s => s.ResumeRunsAsync(It.IsAny<IReadOnlyCollection<Guid>>(), It.IsAny<CancellationToken>()), Times.Never);
        }

        // #1871 — rig 2026-11-22: with no run active, the guide camera drop posted "Guide camera dropped"
        // and its recovery posted nothing, so the critical notice read as still down.
        [Test]
        public async Task A_guide_camera_drop_with_no_run_active_posts_guide_camera_back_when_it_recovers() {
            var (hub, guiderService, _) = GuiderRig();
            using var _ = guiderService;
            var fault = GuiderFault(EquipmentFaultKind.Disconnected, "equipment_disconnected");

            hub.Publish(fault);
            Assert.That(await WaitUntilAsync(() => { lock (posted) { return posted.Count == 1; } }), Is.True, "still gone after the grace: the user is told");
            hub.Recovered(fault);

            Assert.That(await WaitUntilAsync(() => { lock (posted) { return posted.Count == 2; } }), Is.True);
            Assert.That(posted.Select(n => n.Title), Is.EqualTo(GuideCameraDroppedThenBack));
            Assert.That(posted[0].Message, Does.Not.Contain("equipment_disconnected"), "the user reads words, not the wire token");
        }

        [Test]
        public async Task A_guide_camera_back_within_the_grace_with_no_run_active_is_recorded_and_not_announced() {
            var pausing = new TaskCompletionSource<IReadOnlyList<Guid>>(TaskCreationOptions.RunContinuationsAsynchronously);
            sequencer.Setup(s => s.PauseActiveRunsAsync(It.IsAny<bool>(), It.IsAny<CancellationToken>())).Returns(pausing.Task);
            sequencer.Setup(s => s.PauseActiveRunsAsync(It.IsAny<CancellationToken>())).Returns(pausing.Task);
            var (hub, guiderService, log) = GuiderRig();
            using var _ = guiderService;
            guiderService.GuideCameraDropGrace = TimeSpan.FromSeconds(30);
            var fault = GuiderFault(EquipmentFaultKind.Disconnected, "equipment_disconnected");

            hub.Publish(fault);
            pausing.SetResult(new List<Guid>());
            Assert.That(await WaitUntilAsync(() => Actions().Contains("notify_only")), Is.True);
            // The guider reopened its camera, as after an AlpacaBridge restart. "Guide camera back" would be posted inside
            // this call, or by an episode that is not over yet.
            hub.Recovered(fault);
            await guiderService.WhenIdleAsync().WaitAsync(TimeSpan.FromSeconds(10));

            Assert.That(posted, Is.Empty, "nothing was running and the camera is back: nothing to tell");
            log.Verify(l => l.RecordActionAsync(fault, "notify_only", null, It.IsAny<CancellationToken>()), Times.Once, "the drop stays in the fault log");
        }

        [Test]
        public async Task A_run_started_while_the_guide_camera_is_gone_is_paused_after_the_grace() {
            var active = false;
            sequencer.Setup(s => s.PauseActiveRunsAsync(It.IsAny<CancellationToken>()))
                .ReturnsAsync(() => Volatile.Read(ref active) ? new List<Guid> { Guid.NewGuid() } : []);
            var (hub, guiderService, log) = GuiderRig();
            using var _ = guiderService;
            guiderService.GuideCameraDropGrace = TimeSpan.FromMilliseconds(400);
            var fault = GuiderFault(EquipmentFaultKind.Disconnected, "equipment_disconnected");

            hub.Publish(fault);
            Assert.That(await WaitUntilAsync(() => Actions().Contains("notify_only")), Is.True);
            Volatile.Write(ref active, true); // the user presses Start, told nothing about the camera

            Assert.That(await WaitUntilAsync(() => { lock (posted) { return posted.Count > 0; } }), Is.True);
            lock (posted) {
                Assert.That(posted[0].Title, Is.EqualTo("Guide camera dropped — sequence paused"), "never \"no sequence was running\"");
            }
            log.Verify(l => l.RecordActionAsync(fault, "notify_only", null, It.IsAny<CancellationToken>()), Times.Once);
        }

        [Test]
        public async Task Another_guider_fault_while_a_camera_drop_waits_still_gets_its_own_reaction() {
            var active = false;
            sequencer.Setup(s => s.PauseActiveRunsAsync(It.IsAny<CancellationToken>()))
                .ReturnsAsync(() => Volatile.Read(ref active) ? new List<Guid> { Guid.NewGuid() } : []);
            var (hub, guiderService, _) = GuiderRig();
            using var _ = guiderService;
            guiderService.GuideCameraDropGrace = TimeSpan.FromSeconds(30);

            hub.Publish(GuiderFault(EquipmentFaultKind.Disconnected, "equipment_disconnected"));
            Assert.That(await WaitUntilAsync(() => Actions().Contains("notify_only")), Is.True);
            Assert.That(await WaitUntilAsync(() => !guiderService.HasEpisode(DeviceType.Guider)), Is.True, "the drop's first episode is over; its wait goes on");
            Volatile.Write(ref active, true);
            hub.Publish(GuiderFault(EquipmentFaultKind.Disconnected, "link_down")); // the guider program died

            Assert.That(await WaitUntilAsync(() => Actions().Contains("sequence_paused")), Is.True, "the lost guider must pause the run");
        }

        [Test]
        public async Task A_user_disconnecting_the_guider_releases_the_episode_and_leaves_the_runs_paused() {
            sequencer.Setup(s => s.PauseActiveRunsAsync(It.IsAny<CancellationToken>())).ReturnsAsync(new List<Guid> { Guid.NewGuid() });
            var state = EquipmentConnectionState.Error;
            reconnector.Setup(r => r.GetConnectionStateAsync(DeviceType.Guider, It.IsAny<CancellationToken>()))
                .ReturnsAsync(() => state);
            var (hub, guiderService, log) = GuiderRig();
            using var _ = guiderService;
            var fault = GuiderFault(EquipmentFaultKind.Disconnected, "link_down");

            hub.Publish(fault);
            Assert.That(await WaitUntilAsync(() => Actions().Contains("sequence_paused")), Is.True);
            state = EquipmentConnectionState.Disconnected; // the user pressed Disconnect
            await guiderService.WhenIdleAsync();

            Assert.That(Actions(), Is.EqualTo(PausedReleased));
            log.Verify(l => l.RecordActionAsync(fault, "released:user_disconnect", It.Is<DateTimeOffset?>(d => d != null), It.IsAny<CancellationToken>()), Times.Once);
            sequencer.Verify(s => s.ResumeRunsAsync(It.IsAny<IReadOnlyCollection<Guid>>(), It.IsAny<CancellationToken>()), Times.Never,
                "the user took the guider away: the runs stay paused");
        }

        [Test]
        public async Task A_paused_guider_episode_ends_at_once_on_daemon_shutdown() {
            sequencer.Setup(s => s.PauseActiveRunsAsync(true, It.IsAny<CancellationToken>())).ReturnsAsync(new List<Guid> { Guid.NewGuid() });
            reconnector.Setup(r => r.GetConnectionStateAsync(DeviceType.Guider, It.IsAny<CancellationToken>()))
                .ReturnsAsync((EquipmentConnectionState?)null); // the real guider answers no DTO while it recovers
            var (hub, guiderService, _) = GuiderRig();
            using var _ = guiderService;
            hub.Publish(GuiderFault(EquipmentFaultKind.TrackingLost, "star_lost"));
            Assert.That(await WaitUntilAsync(() => Actions().Contains("sequence_paused")), Is.True);

            var watch = System.Diagnostics.Stopwatch.StartNew();
            await guiderService.StopAsync(CancellationToken.None);

            Assert.That(watch.Elapsed, Is.LessThan(TimeSpan.FromSeconds(1)), "the wait loop must see the cancel, not spin out the 3 s grace");
            var idle = guiderService.WhenIdleAsync();
            Assert.That(await Task.WhenAny(idle, Task.Delay(1000)), Is.SameAs(idle));
        }

        [Test]
        public async Task Notify_only_policy_posts_the_notification_and_touches_nothing() {
            SetPolicy(onCameraLost: "notify_only");

            service.OnFault(Fault());
            await service.WhenIdleAsync();

            Assert.That(Actions(), Is.EqualTo(NotifyOnly));
            Assert.That(posted, Has.Count.EqualTo(1));
            reconnector.Verify(r => r.RecoverAsync(It.IsAny<DeviceType>(), It.IsAny<CancellationToken>()), Times.Never);
            sequencer.Verify(s => s.PauseActiveRunsAsync(It.IsAny<CancellationToken>()), Times.Never);
        }

        [Test]
        public async Task Hot_reconnect_off_goes_straight_to_the_terminal_action() {
            SetPolicy(hotReconnect: false);
            var run = Guid.NewGuid();
            sequencer.Setup(s => s.PauseActiveRunsAsync(It.IsAny<CancellationToken>()))
                .ReturnsAsync(new List<Guid> { run });

            service.OnFault(Fault());
            await service.WhenIdleAsync();

            reconnector.Verify(r => r.RecoverAsync(It.IsAny<DeviceType>(), It.IsAny<CancellationToken>()), Times.Never);
            Assert.That(ActionPayload("gave_up").GetProperty("terminal").GetString(), Is.EqualTo("pause_sequence"));
        }

        [Test]
        public async Task A_second_fault_during_an_active_episode_folds_into_it() {
            var firstAttemptStarted = new TaskCompletionSource();
            var releaseFirst = new TaskCompletionSource();
            reconnector.Setup(r => r.RecoverAsync(DeviceType.Camera, It.IsAny<CancellationToken>()))
                .Returns(async (DeviceType _, CancellationToken _) => {
                    firstAttemptStarted.TrySetResult();
                    await releaseFirst.Task;
                    return new ReconnectOutcome(1, 1);
                });
            reconnector.Setup(r => r.GetConnectionStateAsync(DeviceType.Camera, It.IsAny<CancellationToken>()))
                .ReturnsAsync(EquipmentConnectionState.Connected);

            service.OnFault(Fault());
            await firstAttemptStarted.Task;
            service.OnFault(Fault()); // detection re-fired while the episode is still recovering
            releaseFirst.SetResult();
            await service.WhenIdleAsync();

            Assert.That(Actions().Count(a => a == "reconnecting"), Is.EqualTo(1), "one episode, not two");
            reconnector.Verify(r => r.RecoverAsync(DeviceType.Camera, It.IsAny<CancellationToken>()), Times.Once);
        }

        [Test]
        public async Task A_cooler_that_does_not_cool_holds_an_active_run_for_the_user_with_the_reason() {
            var run = Guid.NewGuid();
            sequencer.Setup(s => s.ActiveRunIdsAsync(It.IsAny<CancellationToken>())).ReturnsAsync(new List<Guid> { run });
            sequencer.Setup(s => s.HoldRunsForUserAsync(It.IsAny<IReadOnlyCollection<Guid>>(), It.IsAny<string>(), It.IsAny<string>(), It.IsAny<CancellationToken>()))
                .ReturnsAsync(1);

            service.OnFault(Fault(DeviceType.Camera, EquipmentFaultKind.ValueMismatch));
            await service.WhenIdleAsync();

            sequencer.Verify(s => s.HoldRunsForUserAsync(It.Is<IReadOnlyCollection<Guid>>(ids => ids.Contains(run)),
                SequencerService.CoolerStoppedReasonCode, CameraService.CoolerStoppedText, It.IsAny<CancellationToken>()), Times.Once);
            Assert.That(PostedMessage("Camera cooler stopped: run paused"), Does.Contain("12 V cable").And.Contain("press Resume"));
            Assert.That(posted, Has.Count.EqualTo(1));
            Assert.That(Actions(), Does.Contain("sequence_paused"));
        }

        [Test]
        public async Task Notify_only_faults_are_never_deduped_against_each_other() {
            service.OnFault(Fault(kind: EquipmentFaultKind.ValueMismatch));
            service.OnFault(Fault(kind: EquipmentFaultKind.ValueMismatch));
            await service.WhenIdleAsync();

            Assert.That(posted, Has.Count.EqualTo(2),
                "each op/state fault carries its own one-shot detection — dropping one loses it forever");
        }

        [Test]
        public async Task A_notify_only_fault_still_notifies_while_the_same_device_type_is_reconnecting() {
            var reconnectStarted = new TaskCompletionSource();
            var releaseReconnect = new TaskCompletionSource();
            reconnector.Setup(r => r.RecoverAsync(DeviceType.Switch, It.IsAny<CancellationToken>()))
                .Returns(async (DeviceType _, CancellationToken _) => {
                    reconnectStarted.TrySetResult();
                    await releaseReconnect.Task;
                    return new ReconnectOutcome(1, 1);
                });
            reconnector.Setup(r => r.GetConnectionStateAsync(DeviceType.Switch, It.IsAny<CancellationToken>()))
                .ReturnsAsync(EquipmentConnectionState.Connected);

            // Power box A drops → the quiet reconnect episode holds the Switch slot...
            service.OnFault(Fault(DeviceType.Switch));
            await reconnectStarted.Task;
            // ...while relay board B's written port goes out of tolerance: its ONE mismatch
            // notification must not be folded into A's episode (review finding).
            service.OnFault(Fault(DeviceType.Switch, EquipmentFaultKind.ValueMismatch));
            releaseReconnect.SetResult();
            await service.WhenIdleAsync();

            Assert.That(Actions(), Does.Contain("notify_only"), "the mismatch ran as its own episode");
            Assert.That(posted.Count, Is.GreaterThanOrEqualTo(1), "the mismatch notification survived");
        }

        [Test]
        public async Task A_throwing_sequencer_does_not_kill_the_episode() {
            sequencer.Setup(s => s.PauseActiveRunsAsync(It.IsAny<CancellationToken>()))
                .ThrowsAsync(new InvalidOperationException("sequencer down"));
            ReconnectAlwaysFails(DeviceType.Camera);

            service.OnFault(Fault());
            await service.WhenIdleAsync();

            Assert.That(Actions(), Does.Contain("gave_up"), "the ladder and terminal still ran");
        }

        [Test]
        public async Task A_lost_peripheral_reconnects_without_touching_the_sequence() {
            ReconnectSucceeds(DeviceType.Focuser);

            service.OnFault(Fault(DeviceType.Focuser));
            await service.WhenIdleAsync();

            Assert.That(Actions(), Is.EqualTo(ReconnectRecover), "no pause for a peripheral");
            sequencer.Verify(s => s.PauseActiveRunsAsync(It.IsAny<CancellationToken>()), Times.Never);
        }

        [Test]
        public async Task An_unrecovered_peripheral_gives_up_with_a_warning_and_no_terminal_action() {
            ReconnectAlwaysFails(DeviceType.Focuser);

            service.OnFault(Fault(DeviceType.Focuser));
            await service.WhenIdleAsync();

            Assert.That(ActionPayload("gave_up").GetProperty("terminal").GetString(), Is.EqualTo("none"));
            sequencer.Verify(s => s.PauseActiveRunsAsync(It.IsAny<CancellationToken>()), Times.Never);
            sequencer.Verify(s => s.AbortActiveRunsAsync(It.IsAny<CancellationToken>()), Times.Never);
            Assert.That(posted.Last().Severity, Is.EqualTo(NotificationSeverity.Warning),
                "a peripheral that stays gone is a warning, not an error — the instruction that needs it will fail loudly");
        }

        [Test]
        public async Task Recovery_on_a_later_rung_reports_the_attempt_number() {
            var calls = 0;
            reconnector.Setup(r => r.RecoverAsync(DeviceType.Camera, It.IsAny<CancellationToken>()))
                .ReturnsAsync(() => new ReconnectOutcome(1, ++calls >= 3 ? 1 : 0));
            reconnector.Setup(r => r.GetConnectionStateAsync(DeviceType.Camera, It.IsAny<CancellationToken>()))
                .ReturnsAsync(EquipmentConnectionState.Connected);

            service.OnFault(Fault());
            await service.WhenIdleAsync();

            Assert.That(ActionPayload("recovered").GetProperty("attempts").GetInt32(), Is.EqualTo(3));
        }

        // #2070 — the escalation's park from a false zero is refused: the mount stops tracking, loudly.
        [Test]
        public async Task Escalation_park_refused_for_an_unverified_position_stops_tracking_and_alerts() {
            telescope.Setup(t => t.ParkAsync(It.IsAny<ParkRequestDto>(), It.IsAny<string?>(), It.IsAny<CancellationToken>()))
                .ThrowsAsync(TelescopeService.PositionUnverifiedRefusal(MountPoseTrust.PoseJumpInSession));
            for (var i = 0; i < 3; i++) {
                service.OnFault(Fault(DeviceType.Telescope, EquipmentFaultKind.StallTimeout));
                await service.WhenIdleAsync();
            }

            Assert.That(ActionPayload("escalated").GetProperty("parked").GetBoolean(), Is.False);
            telescope.Verify(t => t.AbortSlewAsync(MountStopReasons.FaultReaction, It.IsAny<CancellationToken>()), Times.Once,
                "the mount's motion stops instead of parking (a pad lease the refused park no longer ends), under its own name (#2107)");
            telescope.Verify(t => t.AbortSlewAsync(It.IsAny<CancellationToken>()), Times.Never, "never counted as Stop Mount");
            telescope.Verify(t => t.SetTrackingAsync(false, It.IsAny<CancellationToken>()), Times.Once,
                "the mount stops tracking instead of parking");
            Assert.That(posted.Any(n => n.Severity == NotificationSeverity.Critical
                    && n.Title.Contains("NOT parked", StringComparison.Ordinal)), Is.True,
                "a Critical alert says the mount was not parked");
        }
    }
}
