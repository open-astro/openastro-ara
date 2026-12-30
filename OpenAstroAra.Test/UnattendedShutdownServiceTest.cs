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
using OpenAstroAra.Core.Model;
using OpenAstroAra.Equipment.Equipment.MyTelescope;
using OpenAstroAra.Equipment.Interfaces.Mediator;
using OpenAstroAra.Sequencer.Connections;
using OpenAstroAra.Server.Contracts;
using OpenAstroAra.Server.Services;
using System;
using System.Collections.Generic;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Test {

    /// <summary>
    /// §58.12 — <see cref="UnattendedShutdownService"/>: the awaiting-user
    /// countdown, its end when the user came back and the run goes on, the stale-state guard, and
    /// the graceful-shutdown ladder over fully mocked equipment. All waits are
    /// compressed to milliseconds through the internal knobs.
    /// </summary>
    [TestFixture]
    public partial class UnattendedShutdownServiceTest {

        private Mock<IProfileStore> profiles = null!;
        private Mock<ISequencerService> sequencer = null!;
        private Mock<IGuiderRole> guider = null!;
        private Mock<ITelescopeMediator> telescope = null!;
        private Mock<ICameraService> camera = null!;
        private Mock<IFilterWheelService> filterWheel = null!;
        private Mock<IFocuserService> focuser = null!;
        private Mock<IRotatorService> rotator = null!;
        private Mock<IFlatDeviceService> flatDevice = null!;
        private Mock<INotificationService> notifications = null!;
        private List<NotificationDto> published = null!;
        // The "shutdown scheduled" notice posted when a countdown starts; `published` holds the ladder summaries.
        private List<NotificationDto> announced = null!;
        private List<(bool on, double? target)> coolerCalls = null!;

        private static readonly Guid SeqId = Guid.NewGuid();
        private static readonly Guid RunId = Guid.NewGuid();

        private static SafetyPoliciesDto Safety(bool enabled = true, int waitMinutes = 10) =>
            new(OnUnsafe: "pause_and_park", AutoResumeWhenSafe: true, ResumeDelayMin: 10,
                MeridianFlipAuto: true, MeridianPauseMin: 5, MeridianRecenter: true,
                MeridianRecalGuider: false, OnAltitudeLimit: "skip_target",
                ParkIfNoMoreTargets: true, OnGuiderLost: "pause_and_retry",
                GuiderRetryTimeoutSec: 60, SkipTargetIfRecoveryFails: true,
                UnattendedShutdownEnabled: enabled, UnattendedShutdownWaitMinutes: waitMinutes);

        private static SequenceRunStateDto RunState(SequenceRunState state, Guid? runId = null) =>
            new(SeqId, runId ?? RunId, state, null, null, DateTimeOffset.UtcNow, null, 0, 2, null);

        private static CameraDto Camera(bool coolerOn, double? temperature) =>
            new("cam-1", "Test Cam", EquipmentConnectionState.Connected, null,
                new CameraStateDto("idle", temperature, 80, coolerOn, null));

        [SetUp]
        public void SetUp() {
            profiles = new Mock<IProfileStore>();
            profiles.Setup(p => p.GetSafetyPolicies()).Returns(Safety());
            profiles.Setup(p => p.GetImagingDefaults()).Returns(new ImagingDefaultsDto(
                ExposureSeconds: 60, Gain: 100, Offset: 10, Bin: 1, FrameKind: "light",
                CoolerTargetC: -10, CoolerRampCPerMin: 5, WarmupAtSessionEnd: false));

            sequencer = new Mock<ISequencerService>();
            sequencer.Setup(s => s.GetRunStateAsync(SeqId, It.IsAny<CancellationToken>()))
                .ReturnsAsync(RunState(SequenceRunState.PausedAwaitingUser));
            stillWaits = () => true;
            sequencer.Setup(s => s.WaitsBecauseOfFailure(SeqId, RunId)).Returns(() => stillWaits());

            guider = new Mock<IGuiderRole>();
            guider.Setup(g => g.GetReading()).Returns(new GuiderReading(true));
            guider.Setup(g => g.StopGuidingAsync(It.IsAny<CancellationToken>())).ReturnsAsync(true);

            telescope = new Mock<ITelescopeMediator>();
            telescope.Setup(t => t.GetInfo()).Returns(new TelescopeInfo {
                Connected = true, CanPark = true, AtPark = false, TrackingEnabled = true,
            });
            telescope.Setup(t => t.ParkTelescope(It.IsAny<IProgress<ApplicationStatus>>(), It.IsAny<MoveAsker>(), It.IsAny<CancellationToken>()))
                .ReturnsAsync(true);

            // The lists are the test's own: a shutdown that its test left behind is abandoned, and still says so later.
            var calls = coolerCalls = new List<(bool, double?)>();
            camera = new Mock<ICameraService>();
            camera.Setup(c => c.GetAsync(It.IsAny<CancellationToken>()))
                .ReturnsAsync(Camera(coolerOn: true, temperature: -10));
            camera.Setup(c => c.SetCoolerAsync(It.IsAny<bool>(), It.IsAny<double?>(), It.IsAny<CancellationToken>()))
                .Callback<bool, double?, CancellationToken>((on, t, _) => {
                    lock (calls) calls.Add((on, t));
                })
                .Returns(Task.CompletedTask);
            camera.Setup(c => c.DisconnectAsync(It.IsAny<string?>(), It.IsAny<CancellationToken>()))
                .ReturnsAsync(new OperationAcceptedDto(Guid.NewGuid(), "camera.disconnect", DateTimeOffset.UtcNow, null));

            static Mock<T> Disconnectable<T>() where T : class {
                var m = new Mock<T>();
                return m;
            }
            filterWheel = Disconnectable<IFilterWheelService>();
            filterWheel.Setup(f => f.DisconnectAsync(It.IsAny<string?>(), It.IsAny<CancellationToken>()))
                .ReturnsAsync(new OperationAcceptedDto(Guid.NewGuid(), "filterwheel.disconnect", DateTimeOffset.UtcNow, null));
            focuser = Disconnectable<IFocuserService>();
            focuser.Setup(f => f.DisconnectAsync(It.IsAny<string?>(), It.IsAny<CancellationToken>()))
                .ReturnsAsync(new OperationAcceptedDto(Guid.NewGuid(), "focuser.disconnect", DateTimeOffset.UtcNow, null));
            rotator = Disconnectable<IRotatorService>();
            rotator.Setup(f => f.DisconnectAsync(It.IsAny<string?>(), It.IsAny<CancellationToken>()))
                .ReturnsAsync(new OperationAcceptedDto(Guid.NewGuid(), "rotator.disconnect", DateTimeOffset.UtcNow, null));
            flatDevice = Disconnectable<IFlatDeviceService>();
            flatDevice.Setup(f => f.DisconnectAsync(It.IsAny<string?>(), It.IsAny<CancellationToken>()))
                .ReturnsAsync(new OperationAcceptedDto(Guid.NewGuid(), "flatpanel.disconnect", DateTimeOffset.UtcNow, null));

            var ended = published = new List<NotificationDto>();
            var begun = announced = new List<NotificationDto>();
            notifications = new Mock<INotificationService>();
            notifications.Setup(n => n.CreateAsync(It.IsAny<NotificationDto>(), It.IsAny<CancellationToken>()))
                .Callback<NotificationDto, CancellationToken>((n, _) => {
                    var scheduled = n.Title == "Unattended shutdown scheduled";
                    lock (ended) (scheduled ? begun : ended).Add(n);
                })
                .Returns(Task.CompletedTask);
        }

        // #1185 — sky flats that pause start this countdown. Its park, half an hour later, is not a move of the flats.
        [Test]
        public async Task The_park_of_a_countdown_that_the_sky_flats_started_is_not_noted_as_theirs() {
            var noted = new TaskCompletionSource<LeftMoves?>(TaskCreationOptions.RunContinuationsAsynchronously);
            telescope.Setup(t => t.ParkTelescope(It.IsAny<IProgress<ApplicationStatus>>(), It.IsAny<MoveAsker>(), It.IsAny<CancellationToken>()))
                .Callback(() => noted.TrySetResult(LeftMoves.Current)).ReturnsAsync(true);
            using var sut = CreateSUT();
            LeftMoves.Enter(new LeftMoves());

            sut.NotifyRunPausedAwaitingUser(SeqId, RunId);

            Assert.That(await noted.Task.WaitAsync(TimeSpan.FromSeconds(10)), Is.Null);
        }

        private UnattendedShutdownService CreateSUT() =>
            new(profiles.Object, () => sequencer.Object, guider.Object, telescope.Object,
                camera.Object, filterWheel.Object, focuser.Object, rotator.Object,
                flatDevice.Object, notifications.Object) {
                // Compress every wait: the countdown's "minutes" become 50 ms
                // each, and the warm-up's per-minute steps tick every 10 ms.
                WaitFromMinutes = _ => TimeSpan.FromMilliseconds(50),
                WarmTimeScale = 6000, // 1 "minute" = 10 ms
                WarmHardCap = TimeSpan.FromSeconds(5),
                ParkTimeout = TimeSpan.FromSeconds(2),
            };

        private static async Task WaitUntilAsync(Func<bool> condition, string reason) {
            for (var i = 0; i < 250; i++) { // up to ~5s
                if (condition()) return;
                await Task.Delay(20);
            }
            Assert.That(condition(), Is.True, reason);
        }

        [Test]
        public async Task Elapsed_countdown_runs_the_full_ladder_in_order() {
            using var sut = CreateSUT();
            sut.NotifyRunPausedAwaitingUser(SeqId, RunId);
            Assert.That(sut.IsCountingDown, Is.True);

            await WaitUntilAsync(() => { lock (published) return published.Count > 0; },
                "the summary notification marks the ladder's completion");

            guider.Verify(g => g.StopGuidingAsync(It.IsAny<CancellationToken>()), Times.Once);
            telescope.Verify(t => t.ParkTelescope(It.IsAny<IProgress<ApplicationStatus>>(), It.IsAny<MoveAsker>(), It.IsAny<CancellationToken>()), Times.Once);
            filterWheel.Verify(f => f.DisconnectAsync(It.IsAny<string?>(), It.IsAny<CancellationToken>()), Times.Once);
            focuser.Verify(f => f.DisconnectAsync(It.IsAny<string?>(), It.IsAny<CancellationToken>()), Times.Once);
            rotator.Verify(f => f.DisconnectAsync(It.IsAny<string?>(), It.IsAny<CancellationToken>()), Times.Once);
            flatDevice.Verify(f => f.DisconnectAsync(It.IsAny<string?>(), It.IsAny<CancellationToken>()), Times.Once);
            camera.Verify(c => c.DisconnectAsync(It.IsAny<string?>(), It.IsAny<CancellationToken>()), Times.Once);

            // The warm-up ramped: set-points climb from -10 toward +10 and the
            // LAST cooler call switches it off (camera disconnect only after).
            lock (coolerCalls) {
                Assert.That(coolerCalls, Is.Not.Empty);
                Assert.That(coolerCalls[^1].on, Is.False, "cooler ends OFF");
                var setpoints = coolerCalls.FindAll(c => c.on).ConvertAll(c => c.target!.Value);
                Assert.That(setpoints, Is.Ordered.Ascending, "the set-point only ever climbs");
                Assert.That(setpoints[^1], Is.EqualTo(UnattendedShutdownService.WarmTargetC).Within(0.001));
            }

            var n = published[0];
            Assert.That(n.Severity, Is.EqualTo(NotificationSeverity.Warning),
                "stable now — a Critical would re-trigger the §35.5 alarm the shutdown resolved");
            Assert.That(n.Message, Does.Contain("Mount parked"));
            Assert.That(n.Message, Does.Contain("Camera disconnected"));
            Assert.That(sut.IsCountingDown, Is.False, "the countdown disarmed itself");
        }

        [Test]
        public async Task User_activity_that_ends_the_wait_cancels_the_countdown_before_it_fires() {
            using var sut = CreateSUT();
            sut.NotifyRunPausedAwaitingUser(SeqId, RunId);
            Assert.That(sut.IsCountingDown, Is.True);

            stillWaits = () => false;
            sut.NotifyUserActivity("sequencer.resume");
            Assert.That(sut.IsCountingDown, Is.False);

            // Give the (cancelled) worker ample time to have fired if it were going to.
            await Task.Delay(300);
            guider.Verify(g => g.StopGuidingAsync(It.IsAny<CancellationToken>()), Times.Never);
            camera.Verify(c => c.DisconnectAsync(It.IsAny<string?>(), It.IsAny<CancellationToken>()), Times.Never);
            Assert.That(published, Is.Empty);
        }

        [Test]
        public async Task Disabled_policy_never_starts_a_countdown() {
            profiles.Setup(p => p.GetSafetyPolicies()).Returns(Safety(enabled: false));
            using var sut = CreateSUT();
            sut.NotifyRunPausedAwaitingUser(SeqId, RunId);
            Assert.That(sut.IsCountingDown, Is.False);
            await Task.Delay(200);
            guider.Verify(g => g.StopGuidingAsync(It.IsAny<CancellationToken>()), Times.Never);
        }

        [Test]
        public async Task Stale_run_state_after_the_window_declines_to_shut_down() {
            // A resume raced the timer's last tick without routing through
            // NotifyUserActivity: the re-check must catch it and do NOTHING —
            // a wrong shutdown tears down a rig that resumed imaging.
            sequencer.Setup(s => s.GetRunStateAsync(SeqId, It.IsAny<CancellationToken>()))
                .ReturnsAsync(RunState(SequenceRunState.Running));
            using var sut = CreateSUT();
            sut.NotifyRunPausedAwaitingUser(SeqId, RunId);

            await WaitUntilAsync(() => !sut.IsCountingDown, "the window elapses");
            await Task.Delay(200);
            guider.Verify(g => g.StopGuidingAsync(It.IsAny<CancellationToken>()), Times.Never);
            camera.Verify(c => c.DisconnectAsync(It.IsAny<string?>(), It.IsAny<CancellationToken>()), Times.Never);
            Assert.That(published, Is.Empty);
        }

        [Test]
        public async Task A_different_run_in_the_slot_after_the_window_declines_to_shut_down() {
            // Same sequence restarted (new RunId) and re-suspended: the elapsed
            // countdown belongs to the OLD run — its window must not shut the
            // new run's rig down; the new run's own entry starts a fresh clock.
            sequencer.Setup(s => s.GetRunStateAsync(SeqId, It.IsAny<CancellationToken>()))
                .ReturnsAsync(RunState(SequenceRunState.PausedAwaitingUser, runId: Guid.NewGuid()));
            using var sut = CreateSUT();
            sut.NotifyRunPausedAwaitingUser(SeqId, RunId);

            await WaitUntilAsync(() => !sut.IsCountingDown, "the window elapses");
            await Task.Delay(200);
            guider.Verify(g => g.StopGuidingAsync(It.IsAny<CancellationToken>()), Times.Never);
            Assert.That(published, Is.Empty);
        }

        [Test]
        public void A_second_awaiting_user_entry_joins_the_running_countdown() {
            // Use a long wait so the first countdown is still pending.
            using var sut = CreateSUT();
            sut.WaitFromMinutes = _ => TimeSpan.FromMinutes(10);
            sut.NotifyRunPausedAwaitingUser(SeqId, RunId);
            sut.NotifyRunPausedAwaitingUser(SeqId, Guid.NewGuid()); // second failure — same absent user
            Assert.That(sut.IsCountingDown, Is.True);
            sut.NotifyUserActivity("test-teardown");
        }

        private sealed class FakeClock : TimeProvider {
            public DateTimeOffset Now { get; set; } = new(2026, 11, 9, 0, 10, 0, TimeSpan.Zero);
            public override DateTimeOffset GetUtcNow() => Now;
        }

        // A countdown that cannot fire during the test, on a clock the test moves.
        private UnattendedShutdownService CreateSUTOnClock(FakeClock clock) {
            var sut = new UnattendedShutdownService(profiles.Object, () => sequencer.Object, guider.Object, telescope.Object,
                camera.Object, filterWheel.Object, focuser.Object, rotator.Object, flatDevice.Object, notifications.Object, time: clock);
            return sut;
        }

        [Test]
        public void A_second_failure_keeps_the_original_deadline() {
            // #1712: the logs showed the countdown starting again at 00:10, 00:11, 00:14 and 00:17.
            var clock = new FakeClock();
            using var sut = CreateSUTOnClock(clock);
            sut.NotifyRunPausedAwaitingUser(SeqId, RunId);
            var first = sut.ShutdownAt;

            clock.Now += TimeSpan.FromMinutes(3);
            sut.NotifyRunPausedAwaitingUser(SeqId, Guid.NewGuid());

            Assert.That(first, Is.EqualTo(clock.Now - TimeSpan.FromMinutes(3) + TimeSpan.FromMinutes(10)));
            Assert.That(sut.ShutdownAt, Is.EqualTo(first));
            sut.NotifyUserActivity("test-teardown");
        }

        [Test]
        public async Task A_failure_after_the_ladder_ran_does_not_start_another_countdown() {
            // The rig is already in bed; each further failure of the same absent user must not re-run the
            // ladder and post another summary every wait window.
            using var sut = CreateSUT();
            sut.NotifyRunPausedAwaitingUser(SeqId, RunId);
            await WaitUntilAsync(() => { lock (published) return published.Count > 0; },
                "the ladder summary is posted");
            await WaitUntilAsync(() => !sut.IsCountingDown, "the ladder finished");

            sut.NotifyRunPausedAwaitingUser(SeqId, Guid.NewGuid());

            Assert.That(sut.IsCountingDown, Is.False);
        }

        [Test]
        public void User_activity_ends_the_failure_period_so_the_next_failure_starts_a_fresh_countdown() {
            var clock = new FakeClock();
            using var sut = CreateSUTOnClock(clock);
            sut.NotifyRunPausedAwaitingUser(SeqId, RunId);
            stillWaits = () => false;
            sut.NotifyUserActivity("sequencer.resume");
            clock.Now += TimeSpan.FromMinutes(20);

            sut.NotifyRunPausedAwaitingUser(SeqId, RunId);

            Assert.That(sut.ShutdownAt, Is.EqualTo(clock.Now + TimeSpan.FromMinutes(10)));
            sut.NotifyUserActivity("test-teardown");
        }

        [Test]
        public async Task A_countdown_that_found_the_run_resumed_does_not_block_the_next_failure() {
            sequencer.Setup(s => s.GetRunStateAsync(SeqId, It.IsAny<CancellationToken>()))
                .ReturnsAsync(RunState(SequenceRunState.Running));
            using var sut = CreateSUT();
            sut.NotifyRunPausedAwaitingUser(SeqId, RunId);
            await WaitUntilAsync(() => !sut.IsCountingDown, "the window elapses");
            await Task.Delay(100); // the stale re-check runs after the slot disarms

            sut.WaitFromMinutes = _ => TimeSpan.FromMinutes(10);
            sut.NotifyRunPausedAwaitingUser(SeqId, RunId);

            Assert.That(sut.IsCountingDown, Is.True);
            sut.NotifyUserActivity("test-teardown");
        }

        [Test]
        public void With_no_wait_configured_the_countdown_gives_the_user_30_minutes() {
            profiles.Setup(p => p.GetSafetyPolicies()).Throws(new InvalidOperationException("profile unreadable"));
            var clock = new FakeClock();
            using var sut = CreateSUTOnClock(clock);

            sut.NotifyRunPausedAwaitingUser(SeqId, RunId);

            Assert.That(sut.ShutdownAt, Is.EqualTo(clock.Now + TimeSpan.FromMinutes(30)));
            sut.NotifyUserActivity("test-teardown");
        }

        [Test]
        public async Task Starting_the_countdown_tells_the_user_when_the_rig_shuts_down() {
            var clock = new FakeClock();
            using var sut = CreateSUTOnClock(clock);

            sut.NotifyRunPausedAwaitingUser(SeqId, RunId);

            await WaitUntilAsync(() => { lock (published) return announced.Count > 0; }, "the countdown notice is posted");
            var at = sut.ShutdownAt!.Value.ToLocalTime().ToString("HH:mm", System.Globalization.CultureInfo.InvariantCulture);
            Assert.That(announced[0].Message, Does.Contain(at));
            Assert.That(announced[0].Severity, Is.EqualTo(NotificationSeverity.Warning));
            sut.NotifyUserActivity("test-teardown");
        }

        [Test]
        public async Task Park_incapable_mount_gets_tracking_stopped_instead() {
            telescope.Setup(t => t.GetInfo()).Returns(new TelescopeInfo {
                Connected = true, CanPark = false, AtPark = false, TrackingEnabled = true,
            });
            using var sut = CreateSUT();
            sut.NotifyRunPausedAwaitingUser(SeqId, RunId);
            await WaitUntilAsync(() => { lock (published) return published.Count > 0; }, "ladder completes");

            telescope.Verify(t => t.ParkTelescope(It.IsAny<IProgress<ApplicationStatus>>(), It.IsAny<MoveAsker>(), It.IsAny<CancellationToken>()), Times.Never);
            telescope.Verify(t => t.SetTrackingEnabled(false), Times.Once);
            Assert.That(published[0].Message, Does.Contain("tracking stopped"));
        }

        [Test]
        public async Task A_park_that_THROWS_still_gets_tracking_stopped() {
            // r1 — the 90 s park cap fires as an OperationCanceledException, not
            // a false return; the fallback must still run (a tracking,
            // unattended mount is the exact outcome this feature prevents).
            telescope.Setup(t => t.ParkTelescope(It.IsAny<IProgress<ApplicationStatus>>(), It.IsAny<MoveAsker>(), It.IsAny<CancellationToken>()))
                .ThrowsAsync(new OperationCanceledException("park timed out"));
            using var sut = CreateSUT();
            sut.NotifyRunPausedAwaitingUser(SeqId, RunId);
            await WaitUntilAsync(() => { lock (published) return published.Count > 0; }, "ladder completes");

            telescope.Verify(t => t.SetTrackingEnabled(false), Times.Once);
            Assert.That(published[0].Message, Does.Contain("tracking stopped instead"));
        }

        [Test]
        public async Task A_throwing_mount_GetInfo_still_gets_a_blind_tracking_stop() {
            // r5 — the info read is only an optimization; when it throws, the
            // mount state is UNKNOWN and the tracking stop must still be tried
            // (a no-op on a parked mount, decisive on a tracking one).
            telescope.Setup(t => t.GetInfo()).Throws(new InvalidOperationException("driver hung"));
            using var sut = CreateSUT();
            sut.NotifyRunPausedAwaitingUser(SeqId, RunId);
            await WaitUntilAsync(() => { lock (published) return published.Count > 0; }, "ladder completes");

            telescope.Verify(t => t.ParkTelescope(It.IsAny<IProgress<ApplicationStatus>>(), It.IsAny<MoveAsker>(), It.IsAny<CancellationToken>()), Times.Never);
            telescope.Verify(t => t.SetTrackingEnabled(false), Times.Once);
            Assert.That(published[0].Message, Does.Contain("tracking stop attempted"));
        }

        [Test]
        public async Task A_throwing_guider_GetInfo_still_attempts_the_guider_stop() {
            // r5 — same principle: unknown guider state → try the stop anyway;
            // an unknown guider quietly correcting a resting mount is the risk.
            guider.Setup(g => g.GetReading()).Throws(new InvalidOperationException("phd2 gone"));
            using var sut = CreateSUT();
            sut.NotifyRunPausedAwaitingUser(SeqId, RunId);
            await WaitUntilAsync(() => { lock (published) return published.Count > 0; }, "ladder completes");

            guider.Verify(g => g.StopGuidingAsync(It.IsAny<CancellationToken>()), Times.Once);
            Assert.That(published[0].Message, Does.Contain("Guider stopped"));
        }

        [Test]
        public async Task A_new_awaiting_user_entry_during_a_running_ladder_is_dropped() {
            // r1 — the disarm happens before the (up to ~30 min) ladder; a
            // second failure landing in that window must NOT start a second
            // countdown/ladder against the same shared rig. Stall the ladder at
            // the warm-up read to hold it mid-flight deterministically.
            var gate = new TaskCompletionSource<CameraDto?>(TaskCreationOptions.RunContinuationsAsynchronously);
            camera.Setup(c => c.GetAsync(It.IsAny<CancellationToken>())).Returns(gate.Task);
            using var sut = CreateSUT();
            sut.NotifyRunPausedAwaitingUser(SeqId, RunId);
            await WaitUntilAsync(
                () => guider.Invocations.Count > 0,
                "the ladder is mid-flight (guider step reached)");

            sut.NotifyRunPausedAwaitingUser(SeqId, Guid.NewGuid());
            Assert.That(sut.IsCountingDown, Is.False,
                "no second clock while the first ladder still runs");

            gate.SetResult(Camera(coolerOn: false, temperature: 15)); // release
            await WaitUntilAsync(() => { lock (published) return published.Count > 0; }, "first ladder completes");
            await Task.Delay(200);
            guider.Verify(g => g.StopGuidingAsync(It.IsAny<CancellationToken>()), Times.Once);
            lock (published) Assert.That(published, Has.Count.EqualTo(1), "exactly one ladder ran");
        }

        [Test]
        public async Task User_activity_mid_ladder_abandons_the_remaining_steps() {
            // r4 — a user resuming during the (up to ~30 min) ladder must not
            // have equipment torn down underneath them: the in-flight step
            // finishes, everything after is skipped, and the record posts as
            // Info (the user is present) naming what already ran. Stall the
            // ladder at the FOCUSER disconnect to land the activity mid-flight.
            var gate = new TaskCompletionSource<OperationAcceptedDto>(TaskCreationOptions.RunContinuationsAsynchronously);
            focuser.Setup(f => f.DisconnectAsync(It.IsAny<string?>(), It.IsAny<CancellationToken>()))
                .Returns(gate.Task);
            using var sut = CreateSUT();
            sut.NotifyRunPausedAwaitingUser(SeqId, RunId);
            await WaitUntilAsync(
                () => focuser.Invocations.Count > 0,
                "the ladder is stalled at the focuser step");

            stillWaits = () => false;
            sut.NotifyUserActivity("sequencer.resume"); // the user is back
            gate.SetResult(new OperationAcceptedDto(Guid.NewGuid(), "focuser.disconnect", DateTimeOffset.UtcNow, null));
            await WaitUntilAsync(() => { lock (published) return published.Count > 0; }, "the ladder wraps up");

            // Steps BEFORE the stall ran; steps AFTER it were skipped.
            guider.Verify(g => g.StopGuidingAsync(It.IsAny<CancellationToken>()), Times.Once);
            rotator.Verify(f => f.DisconnectAsync(It.IsAny<string?>(), It.IsAny<CancellationToken>()), Times.Never);
            flatDevice.Verify(f => f.DisconnectAsync(It.IsAny<string?>(), It.IsAny<CancellationToken>()), Times.Never);
            camera.Verify(c => c.DisconnectAsync(It.IsAny<string?>(), It.IsAny<CancellationToken>()), Times.Never);
            lock (coolerCalls) Assert.That(coolerCalls, Is.Empty, "the warm-up never started");

            var n = published[0];
            Assert.That(n.Severity, Is.EqualTo(NotificationSeverity.Info),
                "the user is present — this is a record, not a morning alarm");
            Assert.That(n.Title, Does.Contain("abandoned"));
            Assert.That(n.Message, Does.Contain("Guider stopped"), "what already ran is named");
        }

        [Test]
        public async Task Abandon_during_the_cooler_ramp_leaves_the_cooler_ON_and_the_camera_connected() {
            // r4 — the ramp is the ladder's longest stretch; a user back mid-ramp
            // may resume imaging, so the cooler stays ON at the current set-point
            // and the camera stays connected.
            using var sut = CreateSUT();
            sut.WarmTimeScale = 60; // 1 "minute" = 1 s — the ramp is interruptibly slow
            sut.NotifyRunPausedAwaitingUser(SeqId, RunId);
            await WaitUntilAsync(() => { lock (coolerCalls) return coolerCalls.Count > 0; },
                "the ramp has started");

            stillWaits = () => false;
            sut.NotifyUserActivity("equipment.POST");
            await WaitUntilAsync(() => { lock (published) return published.Count > 0; }, "the ladder wraps up");

            camera.Verify(c => c.DisconnectAsync(It.IsAny<string?>(), It.IsAny<CancellationToken>()), Times.Never);
            lock (coolerCalls) {
                Assert.That(coolerCalls.TrueForAll(c => c.on), Is.True,
                    "no cooler-OFF call — the user keeps their cooling");
            }
            Assert.That(published[0].Message, Does.Contain("cooler left ON"));
            Assert.That(published[0].Title, Is.EqualTo("Unattended shutdown abandoned"), "the rig is not in bed: a run that still waits gets its countdown (#2409)");
        }

        [Test]
        public async Task Host_shutdown_awaits_an_in_flight_ladder() {
            // r2 — a daemon stop landing mid-ladder must let the ladder finish
            // (bounded by the host deadline) rather than killing the process
            // mid-warm-up. Stall the ladder at the warm-up read, stop the host,
            // and confirm StopAsync only completes once the ladder does.
            var gate = new TaskCompletionSource<CameraDto?>(TaskCreationOptions.RunContinuationsAsynchronously);
            camera.Setup(c => c.GetAsync(It.IsAny<CancellationToken>())).Returns(gate.Task);
            using var sut = CreateSUT();
            sut.NotifyRunPausedAwaitingUser(SeqId, RunId);
            await WaitUntilAsync(
                () => camera.Invocations.Count > 0, // a stop before this read ends the ladder with nothing to wait for
                "the ladder is mid-flight (warm-up read reached)");

            var stop = ((Microsoft.Extensions.Hosting.IHostedService)sut).StopAsync(CancellationToken.None);
            await Task.Delay(150);
            Assert.That(stop.IsCompleted, Is.False, "stop waits for the in-flight ladder");

            gate.SetResult(Camera(coolerOn: false, temperature: 15)); // release
            await stop.WaitAsync(TimeSpan.FromSeconds(5));
            lock (published) Assert.That(published, Has.Count.EqualTo(1), "the ladder ran to completion");
        }

        [Test]
        public async Task A_dead_device_mid_ladder_does_not_stop_the_rest() {
            focuser.Setup(f => f.DisconnectAsync(It.IsAny<string?>(), It.IsAny<CancellationToken>()))
                .ThrowsAsync(new InvalidOperationException("focuser driver crashed"));
            using var sut = CreateSUT();
            sut.NotifyRunPausedAwaitingUser(SeqId, RunId);
            await WaitUntilAsync(() => { lock (published) return published.Count > 0; }, "ladder completes");

            // Everything after the dead focuser still ran.
            rotator.Verify(f => f.DisconnectAsync(It.IsAny<string?>(), It.IsAny<CancellationToken>()), Times.Once);
            camera.Verify(c => c.DisconnectAsync(It.IsAny<string?>(), It.IsAny<CancellationToken>()), Times.Once);
            Assert.That(published[0].Message, Does.Contain("Focuser disconnect FAILED"));
        }

        [Test]
        public async Task A_ramp_cut_by_the_hard_cap_says_so_instead_of_claiming_completion() {
            // r6 — a slow ramp against a big delta can hit the 30-min cap short
            // of the +10 °C target; the summary must flag the early cutoff, not
            // read like a finished warm-up.
            using var sut = CreateSUT();
            sut.WarmTimeScale = 600;                       // 1 "minute" = 100 ms per step...
            sut.WarmHardCap = TimeSpan.FromMilliseconds(150); // ...but the cap fires after ~1 step
            sut.NotifyRunPausedAwaitingUser(SeqId, RunId);
            await WaitUntilAsync(() => { lock (published) return published.Count > 0; }, "ladder completes");

            lock (coolerCalls) {
                Assert.That(coolerCalls[^1].on, Is.False, "cooler still ends OFF");
                var last = coolerCalls.FindLast(c => c.on);
                Assert.That(last.target, Is.LessThan(UnattendedShutdownService.WarmTargetC),
                    "the cap fired short of the target");
            }
            Assert.That(published[0].Message, Does.Contain("cap"));
            Assert.That(published[0].Message, Does.Contain("switched off early"));
            camera.Verify(c => c.DisconnectAsync(It.IsAny<string?>(), It.IsAny<CancellationToken>()), Times.Once,
                "the camera still disconnects — the warm-up step ended, however it ended");
        }

        [Test]
        public async Task A_failing_ramp_step_still_ends_with_the_cooler_off() {
            // Review of #1084: a ramp step SetCoolerAsync(true, setpoint) can now be refused by
            // the camera service (fan interlock with the cooler state unreadable) or rejected by
            // the driver. The final cooler-off and the disconnect must run regardless — an
            // aborted ramp would leave the TEC cooling at a mid-ramp set-point overnight.
            camera.Setup(c => c.SetCoolerAsync(true, It.IsAny<double?>(), It.IsAny<CancellationToken>()))
                .Callback<bool, double?, CancellationToken>((on, t, _) => { lock (coolerCalls) coolerCalls.Add((on, t)); })
                .ThrowsAsync(new InvalidOperationException("the cooling fan could not be started (TimeoutException) — check the fan"));
            using var sut = CreateSUT();
            sut.NotifyRunPausedAwaitingUser(SeqId, RunId);
            await WaitUntilAsync(() => { lock (published) return published.Count > 0; }, "ladder completes");

            lock (coolerCalls) {
                Assert.That(coolerCalls.Count(c => c.on), Is.EqualTo(1), "the ramp stops at the first failing step");
                Assert.That(coolerCalls[^1].on, Is.False, "the cooler still ends OFF");
            }
            Assert.That(published[0].Message, Does.Contain("warm-up step").And.Contain("FAILED"));
            camera.Verify(c => c.DisconnectAsync(It.IsAny<string?>(), It.IsAny<CancellationToken>()), Times.Once,
                "the camera still disconnects after the early cut-off");
        }

        private static CameraDto Unreadable(double? setpoint, bool stateKnown = true) =>
            new("cam-1", "Test Cam", EquipmentConnectionState.Connected, null,
                new CameraStateDto("idle", null, null, stateKnown, null, CoolerSetpointC: setpoint, CoolerStateKnown: stateKnown));

        private async Task<List<(bool on, double? target)>> CoolerCallsOfAShutdownAsync() {
            using var sut = CreateSUT();
            sut.NotifyRunPausedAwaitingUser(SeqId, RunId);
            await WaitUntilAsync(() => { lock (published) return published.Count > 0; }, "ladder completes");
            lock (coolerCalls) return [.. coolerCalls];
        }

        [Test]
        public async Task A_shutdown_with_no_readable_temperature_warms_from_the_set_point() {
            camera.Setup(c => c.GetAsync(It.IsAny<CancellationToken>())).ReturnsAsync(Unreadable(setpoint: -10));

            var calls = await CoolerCallsOfAShutdownAsync();

            Assert.That(calls[0], Is.EqualTo((true, (double?)-5)), "a first small step, not a cut-off");
            Assert.That(calls[^1].on, Is.False);
            Assert.That(published[0].Message, Does.Contain("temperature could not be read"));
        }

        [Test]
        public async Task A_shutdown_that_meets_one_failed_look_at_the_camera_still_warms_it() {
            camera.Setup(c => c.CoolerCommandedOn).Returns(true);
            camera.SetupSequence(c => c.GetAsync(It.IsAny<CancellationToken>()))
                .ReturnsAsync(Unreadable(setpoint: null, stateKnown: false))
                .ReturnsAsync(Camera(coolerOn: true, temperature: -10))
                .ReturnsAsync(Camera(coolerOn: true, temperature: -5));

            var calls = await CoolerCallsOfAShutdownAsync();

            Assert.That(calls.Count(c => c.on), Is.GreaterThan(1), "warmed in steps");
            Assert.That(calls[^1].on, Is.False);
        }

        [Test]
        public async Task A_shutdown_that_loses_the_camera_while_it_looks_again_says_that_it_is_still_cold() {
            camera.Setup(c => c.CoolerCommandedOn).Returns(true);
            camera.SetupSequence(c => c.GetAsync(It.IsAny<CancellationToken>()))
                .ReturnsAsync(Unreadable(setpoint: null, stateKnown: false))
                .ReturnsAsync(Camera(coolerOn: false, temperature: null) with { State = EquipmentConnectionState.Error });

            var calls = await CoolerCallsOfAShutdownAsync();

            Assert.That(calls, Is.Empty);
            Assert.That(published[0].Message, Does.Contain("may still be cold"));
        }

        [Test]
        public async Task A_shutdown_that_never_gets_a_reading_still_switches_the_cooler_off() {
            camera.Setup(c => c.CoolerCommandedOn).Returns(true);
            camera.Setup(c => c.GetAsync(It.IsAny<CancellationToken>())).ReturnsAsync(Unreadable(setpoint: null, stateKnown: false));

            var calls = await CoolerCallsOfAShutdownAsync();

            Assert.That(calls, Is.EqualTo(new[] { (false, (double?)null) }));
        }

        [Test]
        public async Task A_cooler_that_stopped_by_itself_is_switched_off_so_Ara_does_not_start_it_again() {
            camera.Setup(c => c.GetAsync(It.IsAny<CancellationToken>()))
                .ReturnsAsync(Camera(coolerOn: false, temperature: 2));
            camera.Setup(c => c.CoolerCommandedOn).Returns(true);
            using var sut = CreateSUT();
            sut.NotifyRunPausedAwaitingUser(SeqId, RunId);
            await WaitUntilAsync(() => { lock (published) return published.Count > 0; }, "ladder completes");

            lock (coolerCalls) Assert.That(coolerCalls.Single(), Is.EqualTo((false, (double?)null)));
        }

        [Test]
        public async Task Cooler_already_off_skips_the_ramp_but_camera_still_disconnects() {
            camera.Setup(c => c.GetAsync(It.IsAny<CancellationToken>()))
                .ReturnsAsync(Camera(coolerOn: false, temperature: 15));
            using var sut = CreateSUT();
            sut.NotifyRunPausedAwaitingUser(SeqId, RunId);
            await WaitUntilAsync(() => { lock (published) return published.Count > 0; }, "ladder completes");

            lock (coolerCalls) Assert.That(coolerCalls, Is.Empty, "nothing to warm");
            camera.Verify(c => c.DisconnectAsync(It.IsAny<string?>(), It.IsAny<CancellationToken>()), Times.Once);
        }
    }
}
