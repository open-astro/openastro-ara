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
using OpenAstroAra.Equipment.Interfaces.Mediator;
using OpenAstroAra.Server.Contracts;
using OpenAstroAra.Server.Services;
using OpenAstroAra.TestHarness.Polling;
using System;
using System.Collections.Generic;
using System.Globalization;
using System.Linq;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Test {

    /// <summary>#2409 — the countdown starts again after a sign of the person, for as long as the run waits for them. The clock is
    /// the test's own, with its timers: no test here waits for a countdown.</summary>
    public partial class UnattendedShutdownServiceTest {

        /// <summary>A clock that stands still until the test moves it, and then fires the timers that came due.</summary>
        private sealed class ManualClock : TimeProvider {
            private readonly object _lock = new();
            private readonly List<ManualTimer> _timers = new();
            private DateTimeOffset _now = Midnight;

            public override DateTimeOffset GetUtcNow() { lock (_lock) return _now; }

            public override ITimer CreateTimer(TimerCallback callback, object? state, TimeSpan dueTime, TimeSpan period) {
                lock (_lock) {
                    var timer = new ManualTimer(this, callback, state, _now + dueTime);
                    _timers.Add(timer);
                    return timer;
                }
            }

            /// <summary>When the pending timers end, in minutes after midnight.</summary>
            public double[] Due() { lock (_lock) return _timers.Select(t => Math.Round((t.Due - Midnight).TotalMinutes, 3)).Order().ToArray(); }

            public void MoveTo(double minutes) {
                List<ManualTimer> due;
                lock (_lock) {
                    _now = Midnight + TimeSpan.FromSeconds(Math.Round(minutes * 60));
                    due = _timers.Where(t => t.Due <= _now).ToList();
                    _timers.RemoveAll(due.Contains);
                }
                due.ForEach(t => t.Fire());
            }

            private sealed class ManualTimer(ManualClock clock, TimerCallback callback, object? state, DateTimeOffset due) : ITimer {
                public DateTimeOffset Due { get; } = due;
                public void Fire() => callback(state);
                public bool Change(TimeSpan dueTime, TimeSpan period) => throw new NotSupportedException();
                public void Dispose() { lock (clock._lock) clock._timers.Remove(this); }
                public ValueTask DisposeAsync() { Dispose(); return ValueTask.CompletedTask; }
            }
        }

        private static readonly DateTimeOffset Midnight = new(2026, 12, 29, 0, 0, 0, TimeSpan.Zero);

        // The run waits because of a failure until the test says otherwise.
        private Func<bool> stillWaits = () => true;

        private (UnattendedShutdownService Sut, ManualClock Clock) CreateForAWaitingRun(int waitMinutes = 30) {
            profiles.Setup(p => p.GetSafetyPolicies()).Returns(Safety(waitMinutes: waitMinutes));
            var clock = new ManualClock();
            var sut = new UnattendedShutdownService(profiles.Object, () => sequencer.Object, guider.Object, telescope.Object,
                camera.Object, filterWheel.Object, focuser.Object, rotator.Object, flatDevice.Object, notifications.Object, time: clock) {
                WarmTimeScale = 6000,
            };
            return (sut, clock);
        }

        /// <summary>Waits until the countdown sleeps until exactly these minutes, and nothing else does.</summary>
        private static Task SleepsUntilAsync(ManualClock clock, params double[] minutes) =>
            UntilAsync(() => clock.Due().SequenceEqual(minutes.Select(m => Math.Round(m, 3))), $"the timers to be {string.Join(", ", minutes)}");

        private static Task UntilAsync(Func<bool> reached, string what) =>
            Poll.UntilAsync(() => Task.FromResult(reached()), TimeSpan.FromSeconds(30), what, TimeSpan.FromMilliseconds(5));

        private static async Task GoToAsync(ManualClock clock, double minutes) {
            await SleepsUntilAsync(clock, minutes);
            clock.MoveTo(minutes);
        }

        private int LaddersBegun => guider.Invocations.Count(i => i.Method.Name == nameof(OpenAstroAra.Sequencer.Connections.IGuiderRole.StopGuidingAsync));

        private List<NotificationDto> Posted(string title) {
            lock (published) lock (announced) return published.Concat(announced).Where(n => n.Title == title).ToList();
        }

        private Task ShutDownIsToldAsync(string title = "Unattended shutdown executed", int times = 1) =>
            UntilAsync(() => Posted(title).Count == times, title);

        [Test]
        public async Task A_run_that_still_waits_is_shut_down_one_full_wait_after_the_last_sign_of_the_user() {
            var (sut, clock) = CreateForAWaitingRun();
            using var _ = sut;
            sut.NotifyRunPausedAwaitingUser(SeqId, RunId);
            await SleepsUntilAsync(clock, 25);

            clock.MoveTo(10);
            sut.NotifyUserActivity("ws.connect");
            await SleepsUntilAsync(clock, 35);
            clock.MoveTo(20);
            sut.NotifyUserActivity("notification.dismiss");
            await SleepsUntilAsync(clock, 45); // one countdown, timed from the second sign
            Assert.That(sut.ShutdownAt, Is.EqualTo(Midnight + TimeSpan.FromMinutes(50)));

            clock.MoveTo(45);
            await SleepsUntilAsync(clock, 50);
            Assert.That(LaddersBegun, Is.Zero, "nothing is shut down before");
            clock.MoveTo(50);
            await ShutDownIsToldAsync();
            Assert.That(LaddersBegun, Is.EqualTo(1));
        }

        [Test]
        public async Task A_run_that_stops_waiting_while_the_countdown_starts_again_keeps_no_countdown() {
            // Resume, Stop and Abort tell of the person before they change the run, and another sign can come beside them.
            var (sut, clock) = CreateForAWaitingRun();
            using var _ = sut;
            sut.NotifyRunPausedAwaitingUser(SeqId, RunId);
            var asked = 0;
            stillWaits = () => ++asked == 1;

            sut.NotifyUserActivity("ws.connect");

            Assert.That(sut.IsCountingDown, Is.False);
            await SleepsUntilAsync(clock);
        }

        [Test]
        public void A_failure_that_comes_while_the_run_is_asked_keeps_its_countdown() {
            var (sut, _) = CreateForAWaitingRun();
            using var __ = sut;
            sut.NotifyRunPausedAwaitingUser(SeqId, RunId);
            var asked = 0;
            stillWaits = () => {
                if (++asked != 2) return true;
                sut.NotifyRunPausedAwaitingUser(SeqId, RunId); // the run went on, and failed again before the answer is used
                return false;
            };

            sut.NotifyUserActivity("ws.connect");

            Assert.That(sut.IsCountingDown, Is.True);
        }

        [Test]
        public void The_end_of_a_run_ends_its_own_countdown_only() {
            var (sut, _) = CreateForAWaitingRun();
            using var __ = sut;
            sut.NotifyRunPausedAwaitingUser(SeqId, RunId);

            sut.NotifyRunEnded(Guid.NewGuid());
            Assert.That(sut.IsCountingDown, Is.True, "another run ended");
            sut.NotifyRunEnded(RunId);
            Assert.That(sut.IsCountingDown, Is.False);
        }

        [Test]
        public void A_sign_of_the_user_starts_no_countdown_while_the_profile_has_the_shutdown_off() {
            var (sut, _) = CreateForAWaitingRun();
            using var __ = sut;
            sut.NotifyRunPausedAwaitingUser(SeqId, RunId);
            profiles.Setup(p => p.GetSafetyPolicies()).Returns(Safety(enabled: false));

            sut.NotifyUserActivity("equipment.POST");
            Assert.That(sut.IsCountingDown, Is.False, "turned off during the countdown");

            profiles.Setup(p => p.GetSafetyPolicies()).Returns(Safety());
            sut.NotifyUserActivity("equipment.POST");
            Assert.That(sut.IsCountingDown, Is.True, "turned on again, and the run still waits");
        }

        [Test]
        public async Task A_wait_that_began_with_the_shutdown_off_gets_a_countdown_from_a_sign_once_it_is_on() {
            var (sut, clock) = CreateForAWaitingRun();
            using var _ = sut;
            profiles.Setup(p => p.GetSafetyPolicies()).Returns(Safety(enabled: false));
            sut.NotifyRunPausedAwaitingUser(SeqId, RunId);
            sut.NotifyUserActivity("equipment.POST");
            Assert.That(sut.IsCountingDown, Is.False);

            profiles.Setup(p => p.GetSafetyPolicies()).Returns(Safety(waitMinutes: 30));
            sut.NotifyUserActivity("equipment.POST");

            await SleepsUntilAsync(clock, 25);
        }

        [Test]
        public async Task One_notice_comes_5_minutes_before_the_shutdown_and_a_restart_posts_nothing() {
            var (sut, clock) = CreateForAWaitingRun();
            using var _ = sut;
            sut.NotifyRunPausedAwaitingUser(SeqId, RunId);
            await ShutDownIsToldAsync("Unattended shutdown scheduled");
            await SleepsUntilAsync(clock, 25);
            foreach (var minute in new[] { 3, 7, 10 }) {
                clock.MoveTo(minute);
                sut.NotifyUserActivity("equipment.POST");
            }

            await GoToAsync(clock, 35);
            await SleepsUntilAsync(clock, 40);

            var notice = Posted("Unattended shutdown soon").Single();
            var at = (Midnight + TimeSpan.FromMinutes(40)).ToLocalTime().ToString("HH:mm", CultureInfo.InvariantCulture);
            Assert.That(notice.Message, Does.Contain(at).And.Contain("Touch anything in the app"));
            Assert.That(notice.Severity, Is.EqualTo(NotificationSeverity.Warning));
            Assert.That(announced, Has.Count.EqualTo(1), "only the first countdown is announced");
            Assert.That(published, Has.Count.EqualTo(1), "and nothing else is said");

            // Closing the notice is a sign of the person: the full wait again, with its own notice at its end.
            sut.NotifyUserActivity("notification.dismiss");
            await GoToAsync(clock, 60);
            await SleepsUntilAsync(clock, 65);
            Assert.That(Posted("Unattended shutdown soon"), Has.Count.EqualTo(2));
        }

        [Test]
        public async Task The_notice_is_not_posted_for_a_run_that_does_not_wait_any_more() {
            var (sut, clock) = CreateForAWaitingRun();
            using var _ = sut;
            sut.NotifyRunPausedAwaitingUser(SeqId, RunId);
            await SleepsUntilAsync(clock, 25);
            stillWaits = () => false;

            clock.MoveTo(25);
            await SleepsUntilAsync(clock, 30);

            Assert.That(Posted("Unattended shutdown soon"), Is.Empty);
        }

        [Test]
        public async Task The_notice_is_taken_back_when_its_time_is_no_longer_true() {
            var (sut, clock) = CreateForAWaitingRun();
            using var _ = sut;
            var takenBack = new List<Guid>();
            notifications.Setup(n => n.DismissAsync(It.IsAny<Guid>(), It.IsAny<NotificationActionRequestDto>(), It.IsAny<CancellationToken>()))
                .Callback((Guid id, NotificationActionRequestDto _, CancellationToken _) => { lock (takenBack) takenBack.Add(id); })
                .ReturnsAsync((NotificationDto?)null);
            sut.NotifyRunPausedAwaitingUser(SeqId, RunId);
            await GoToAsync(clock, 25);
            await SleepsUntilAsync(clock, 30);
            var notice = Posted("Unattended shutdown soon").Single();

            sut.NotifyUserActivity("equipment.POST"); // any command: the notice itself was not closed

            await UntilAsync(() => { lock (takenBack) return takenBack.Count > 0; }, "the notice to be taken back");
            Assert.That(takenBack, Is.EqualTo(new[] { notice.Id }), "the first announcement stays");
        }

        // The person opens the app, which starts the wait again, turns the shutdown off and leaves.
        [TestCase(10, TestName = "{m}(before the notice)")]
        [TestCase(26, TestName = "{m}(after the notice)")]
        public async Task A_shutdown_that_is_turned_off_during_the_countdown_does_not_come(int offAt) {
            var (sut, clock) = CreateForAWaitingRun();
            using var _ = sut;
            sut.NotifyRunPausedAwaitingUser(SeqId, RunId);
            await SleepsUntilAsync(clock, 25);
            if (offAt > 25) {
                await GoToAsync(clock, 25);
                await SleepsUntilAsync(clock, 30);
            }
            clock.MoveTo(offAt);
            profiles.Setup(p => p.GetSafetyPolicies()).Returns(Safety(enabled: false));

            await GoToAsync(clock, offAt > 25 ? 30 : 25);
            await SleepsUntilAsync(clock);

            await UntilAsync(() => !sut.IsCountingDown, "the countdown to end");
            Assert.That(Posted("Unattended shutdown soon"), Has.Count.EqualTo(offAt > 25 ? 1 : 0));
            Assert.That(LaddersBegun, Is.Zero);
            Assert.That(sut.IsShuttingDown, Is.False);

            profiles.Setup(p => p.GetSafetyPolicies()).Returns(Safety(waitMinutes: 30));
            sut.NotifyUserActivity("equipment.POST");
            Assert.That(sut.IsCountingDown, Is.True, "turned on again, and the run still waits");
        }

        // The notice and the shutdown ask the same question: no shutdown comes for a run that would get no notice.
        [Test]
        public async Task A_run_that_a_Stop_Mount_holds_when_the_countdown_ends_is_not_shut_down() {
            var (sut, clock) = CreateForAWaitingRun();
            using var _ = sut;
            sut.NotifyRunPausedAwaitingUser(SeqId, RunId);
            await GoToAsync(clock, 25);
            await SleepsUntilAsync(clock, 30);
            stillWaits = () => false; // the run still reads PausedAwaitingUser

            clock.MoveTo(30);
            await UntilAsync(() => !sut.IsCountingDown && !sut.IsShuttingDown, "the countdown to end");

            Assert.That(LaddersBegun, Is.Zero);
            Assert.That(Posted("Unattended shutdown executed"), Is.Empty);
        }

        [Test]
        public async Task With_a_short_wait_the_notice_comes_once_until_the_run_pauses_anew() {
            var (sut, clock) = CreateForAWaitingRun(waitMinutes: 5);
            using var _ = sut;
            var soon = UnattendedShutdownService.ShortWaitNoticeAfter.TotalMinutes;
            sut.NotifyRunPausedAwaitingUser(SeqId, RunId);
            await SleepsUntilAsync(clock, 5); // the announcement is enough

            sut.NotifyUserActivity("equipment.POST");
            await GoToAsync(clock, soon);
            await SleepsUntilAsync(clock, 5);
            Assert.That(Posted("Unattended shutdown soon"), Has.Count.EqualTo(1));

            clock.MoveTo(1);
            sut.NotifyUserActivity("notification.dismiss");
            await GoToAsync(clock, 1 + soon);
            await SleepsUntilAsync(clock, 6);
            Assert.That(Posted("Unattended shutdown soon"), Has.Count.EqualTo(1), "closing the notice brings no other");

            stillWaits = () => false;
            sut.NotifyUserActivity("sequencer.resume");
            stillWaits = () => true;
            sut.NotifyRunPausedAwaitingUser(SeqId, RunId);
            clock.MoveTo(2);
            sut.NotifyUserActivity("equipment.POST");
            await GoToAsync(clock, 2 + soon);
            await SleepsUntilAsync(clock, 7);
            Assert.That(Posted("Unattended shutdown soon"), Has.Count.EqualTo(2), "a new pause");
        }

        [Test]
        public async Task A_Resume_during_a_short_wait_posts_no_notice() {
            var (sut, clock) = CreateForAWaitingRun(waitMinutes: 5);
            using var _ = sut;
            sut.NotifyRunPausedAwaitingUser(SeqId, RunId);
            await SleepsUntilAsync(clock, 5);

            sut.NotifyUserActivity("sequencer.resume"); // when the tap comes in: the run still waits
            await SleepsUntilAsync(clock, UnattendedShutdownService.ShortWaitNoticeAfter.TotalMinutes);
            stillWaits = () => false;
            sut.NotifyUserActivity("sequencer.resume"); // when the run goes on

            await SleepsUntilAsync(clock);
            Assert.That(published, Is.Empty);
        }

        [Test]
        public async Task A_shutdown_that_the_user_interrupts_is_followed_by_a_new_full_wait_and_its_own_shutdown() {
            var (sut, clock) = CreateForAWaitingRun();
            using var _ = sut;
            var step = new TaskCompletionSource<OperationAcceptedDto>(TaskCreationOptions.RunContinuationsAsynchronously);
            focuser.Setup(f => f.DisconnectAsync(It.IsAny<string?>(), It.IsAny<CancellationToken>())).Returns(step.Task);
            sut.NotifyRunPausedAwaitingUser(SeqId, RunId);
            await GoToAsync(clock, 25);
            await GoToAsync(clock, 30);
            await UntilAsync(() => focuser.Invocations.Count > 0, "the shutdown is at the focuser");

            clock.MoveTo(31);
            sut.NotifyUserActivity("equipment.POST");
            Assert.That(sut.ShutdownAt, Is.EqualTo(Midnight + TimeSpan.FromMinutes(61)), "the rig is only partly shut down");

            // The step hangs for the whole new wait: the next shutdown must not run beside it.
            await GoToAsync(clock, 56);
            await GoToAsync(clock, 61);
            await Task.Delay(200);
            Assert.That(LaddersBegun, Is.EqualTo(1));

            step.SetResult(new OperationAcceptedDto(Guid.NewGuid(), "focuser.disconnect", DateTimeOffset.UtcNow, null));
            await ShutDownIsToldAsync("Unattended shutdown abandoned");
            await ShutDownIsToldAsync();
            Assert.That(LaddersBegun, Is.EqualTo(2));
            camera.Verify(c => c.DisconnectAsync(It.IsAny<string?>(), It.IsAny<CancellationToken>()), Times.Once);
        }

        [Test]
        public async Task After_a_finished_shutdown_only_a_new_pause_starts_a_countdown() {
            var (sut, clock) = CreateForAWaitingRun();
            using var _ = sut;
            sut.NotifyRunPausedAwaitingUser(SeqId, RunId);
            await GoToAsync(clock, 25);
            await GoToAsync(clock, 30);
            await UntilAsync(() => Posted("Unattended shutdown executed").Count == 1 && !sut.IsShuttingDown, "the shutdown");

            sut.NotifyRunPausedAwaitingUser(SeqId, RunId);
            Assert.That(sut.IsCountingDown, Is.False, "nobody was here since");
            sut.NotifyUserActivity("ws.connect");
            sut.NotifyUserActivity("equipment.POST");
            Assert.That(sut.IsCountingDown, Is.False, "the rig is in bed");
            sut.NotifyRunPausedAwaitingUser(SeqId, RunId, newPause: false);
            Assert.That(sut.IsCountingDown, Is.False, "the run never went on");

            sut.NotifyRunPausedAwaitingUser(SeqId, RunId);
            Assert.That(sut.IsCountingDown, Is.True);
        }

        [Test]
        public async Task A_sign_of_the_user_during_the_last_step_of_a_shutdown_leaves_no_countdown() {
            var (sut, clock) = CreateForAWaitingRun();
            using var _ = sut;
            var step = new TaskCompletionSource<OperationAcceptedDto>(TaskCreationOptions.RunContinuationsAsynchronously);
            camera.Setup(c => c.DisconnectAsync(It.IsAny<string?>(), It.IsAny<CancellationToken>())).Returns(step.Task);
            sut.NotifyRunPausedAwaitingUser(SeqId, RunId);
            await GoToAsync(clock, 25);
            await GoToAsync(clock, 30);
            await UntilAsync(() => camera.Invocations.Any(i => i.Method.Name == nameof(ICameraService.DisconnectAsync)), "the last step");

            sut.NotifyUserActivity("ws.connect");
            step.SetResult(new OperationAcceptedDto(Guid.NewGuid(), "camera.disconnect", DateTimeOffset.UtcNow, null));

            await ShutDownIsToldAsync();
            await SleepsUntilAsync(clock);
            Assert.That(sut.IsCountingDown, Is.False);
        }

        [Test]
        public async Task The_stop_of_the_daemon_starts_no_countdown_and_is_not_held_up() {
            var (sut, clock) = CreateForAWaitingRun();
            using var _ = sut;
            sut.NotifyRunPausedAwaitingUser(SeqId, RunId);
            await SleepsUntilAsync(clock, 25);

            await ((Microsoft.Extensions.Hosting.IHostedService)sut).StopAsync(CancellationToken.None).WaitAsync(TimeSpan.FromSeconds(10));
            Assert.That(sut.IsCountingDown, Is.False);

            // Requests still end while the host stops.
            sut.NotifyUserActivity("equipment.POST");
            sut.NotifyRunPausedAwaitingUser(SeqId, RunId);
            Assert.That(sut.IsCountingDown, Is.False);
        }
    }
}
