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
using OpenAstroAra.Server.Contracts;
using OpenAstroAra.Server.Services;
using System;
using System.Collections.Generic;
using System.Linq;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Test {

    /// <summary>
    /// §63.3 guider-d crash-recovery decision tree. The supervisor (systemctl I/O) is faked and the
    /// backoff delay is a no-op, so the whole tree runs instantly and deterministically.
    /// </summary>
    [TestFixture]
    public class GuiderRecoveryCoordinatorTest {

        // A scripted supervisor: returns the queued statuses in order (repeating the last one), and
        // counts restart requests.
        private sealed class FakeSupervisor : IGuiderProcessSupervisor {
            private readonly Queue<GuiderProcessStatus> _statuses;
            private GuiderProcessStatus _last;
            public int RestartCount { get; private set; }

            public FakeSupervisor(params GuiderProcessStatus[] statuses) {
                _statuses = new Queue<GuiderProcessStatus>(statuses);
                _last = statuses.Length > 0 ? statuses[^1] : GuiderProcessStatus.Unknown;
            }

            public Task<GuiderProcessStatus> QueryStatusAsync(CancellationToken ct) {
                if (_statuses.Count > 0) {
                    _last = _statuses.Dequeue();
                }
                return Task.FromResult(_last);
            }

            public GuiderUnitAnswer RestartAnswer { get; init; }
            public Task<GuiderUnitAnswer> RequestRestartAsync(CancellationToken ct) {
                RestartCount++;
                return Task.FromResult(RestartAnswer);
            }
            public Task<GuiderUnitAnswer> RequestStartAsync(CancellationToken ct) => throw new NotSupportedException("recovery only restarts");
        }

        private static readonly IReadOnlyList<TimeSpan> FastBackoff = new[] {
            TimeSpan.Zero, TimeSpan.Zero, TimeSpan.Zero, TimeSpan.Zero,
        };

        private static GuiderRecoveryCoordinator NewCoordinator(
            IGuiderProcessSupervisor supervisor,
            out Mock<INotificationService> notifications,
            out Mock<IDiagnosticsService> diagnostics,
            TimeSpan? pollTimeout = null,
            Func<TimeSpan, CancellationToken, Task>? delay = null,
            HostGoingDown? goingDown = null) {
            // Explicit CreateAsync/CreateEventAsync setups (not implicit Moq defaults) so the emit
            // calls resolve to a real completed Task on every path, including the cancellation tests.
            notifications = new Mock<INotificationService>();
            notifications.Setup(n => n.CreateAsync(It.IsAny<NotificationDto>(), It.IsAny<CancellationToken>()))
                .Returns(Task.CompletedTask);
            diagnostics = new Mock<IDiagnosticsService>();
            diagnostics.Setup(d => d.CreateEventAsync(It.IsAny<DiagnosticEventDto>(), It.IsAny<string?>(),
                    It.IsAny<bool?>(), It.IsAny<CancellationToken>()))
                .Returns(Task.CompletedTask);
            return new GuiderRecoveryCoordinator(
                supervisor, notifications.Object, diagnostics.Object,
                NullLogger<GuiderRecoveryCoordinator>.Instance,
                FastBackoff,
                delay ?? ((_, _) => Task.CompletedTask),
                pollTimeout ?? TimeSpan.FromSeconds(30),
                goingDown);
        }

        // Hangs the first poll (until the per-poll timeout cancels it), then reports active.
        private sealed class HangingThenActiveSupervisor : IGuiderProcessSupervisor {
            private int _calls;
            public async Task<GuiderProcessStatus> QueryStatusAsync(CancellationToken ct) {
                if (_calls++ == 0) {
                    await Task.Delay(Timeout.Infinite, ct);
                }
                return GuiderProcessStatus.Active;
            }
            public Task<GuiderUnitAnswer> RequestRestartAsync(CancellationToken ct) => Task.FromResult(default(GuiderUnitAnswer));
            public Task<GuiderUnitAnswer> RequestStartAsync(CancellationToken ct) => Task.FromResult(default(GuiderUnitAnswer));
        }

        [Test]
        public async Task Active_on_first_poll_recovers_without_restart() {
            var supervisor = new FakeSupervisor(GuiderProcessStatus.Active);
            var coordinator = NewCoordinator(supervisor, out var notifications, out _);

            var outcome = await coordinator.RecoverAsync(CancellationToken.None);

            Assert.That(outcome, Is.EqualTo(GuiderRecoveryOutcome.Recovered));
            Assert.That(supervisor.RestartCount, Is.Zero, "no restart needed when systemd already brought it back");
            // A "lost" Warning and a "recovered" Info notification were emitted.
            notifications.Verify(n => n.CreateAsync(
                It.Is<NotificationDto>(x => x.Severity == NotificationSeverity.Info), It.IsAny<CancellationToken>()),
                Times.Once);
        }

        [Test]
        public async Task Activating_then_active_recovers() {
            var supervisor = new FakeSupervisor(GuiderProcessStatus.Activating, GuiderProcessStatus.Active);
            var coordinator = NewCoordinator(supervisor, out _, out _);

            var outcome = await coordinator.RecoverAsync(CancellationToken.None);

            Assert.That(outcome, Is.EqualTo(GuiderRecoveryOutcome.Recovered));
            Assert.That(supervisor.RestartCount, Is.Zero, "activating means systemd is already restarting it");
        }

        [Test]
        public async Task Failed_nudges_restart_once_then_recovers_when_it_comes_up() {
            var supervisor = new FakeSupervisor(
                GuiderProcessStatus.Failed, GuiderProcessStatus.Activating, GuiderProcessStatus.Active);
            var coordinator = NewCoordinator(supervisor, out _, out _);

            var outcome = await coordinator.RecoverAsync(CancellationToken.None);

            Assert.That(outcome, Is.EqualTo(GuiderRecoveryOutcome.Recovered));
            Assert.That(supervisor.RestartCount, Is.EqualTo(1), "a failed unit is nudged exactly once");
        }

        [Test]
        public async Task Persistent_failure_reports_failed_with_critical_notification_and_red_diagnostic() {
            // Always failed → nudge once, never recovers, exhaust backoff.
            var supervisor = new FakeSupervisor(GuiderProcessStatus.Failed);
            var coordinator = NewCoordinator(supervisor, out var notifications, out var diagnostics);

            var outcome = await coordinator.RecoverAsync(CancellationToken.None);

            Assert.That(outcome, Is.EqualTo(GuiderRecoveryOutcome.Failed));
            Assert.That(supervisor.RestartCount, Is.EqualTo(1), "restart is nudged once, not on every poll");
            notifications.Verify(n => n.CreateAsync(
                It.Is<NotificationDto>(x => x.Severity == NotificationSeverity.Critical), It.IsAny<CancellationToken>()),
                Times.Once);
            // We did nudge a restart, so the diagnostic claims the auto-action.
            diagnostics.Verify(d => d.CreateEventAsync(
                It.Is<DiagnosticEventDto>(x => x.Severity == DiagnosticHealth.Red
                    && x.EventType == "guider.process.failed" && x.AutoActionTaken),
                It.IsAny<string?>(), It.IsAny<bool?>(), It.IsAny<CancellationToken>()),
                Times.Once);
        }

        [TestCase(GuiderUnitRefusal.NotAllowed, "Ara was not allowed to restart the guider.")]
        [TestCase(GuiderUnitRefusal.Failed, "Ara could not restart the guider.")]
        public async Task A_refused_restart_is_not_claimed_as_an_action(GuiderUnitRefusal refusal, string told) {
            var supervisor = new FakeSupervisor(GuiderProcessStatus.Failed) {
                RestartAnswer = new GuiderUnitAnswer(refusal, "systemctl's own words"),
            };
            var coordinator = NewCoordinator(supervisor, out var notifications, out var diagnostics);

            Assert.That(await coordinator.RecoverAsync(CancellationToken.None), Is.EqualTo(GuiderRecoveryOutcome.Failed));

            notifications.Verify(n => n.CreateAsync(
                It.Is<NotificationDto>(x => x.Severity == NotificationSeverity.Critical && x.Title == "Guider failed to recover"
                    && x.Message.Contains(told, StringComparison.Ordinal)),
                It.IsAny<CancellationToken>()), Times.Once);
            diagnostics.Verify(d => d.CreateEventAsync(
                It.Is<DiagnosticEventDto>(x => x.EventType == "guider.process.failed"
                    && !x.AutoActionTaken && x.AutoActionDescription == null
                    && x.Description.Contains(told, StringComparison.Ordinal)
                    && x.Description.Contains("systemctl's own words", StringComparison.Ordinal)),
                It.IsAny<string?>(), It.IsAny<bool?>(), It.IsAny<CancellationToken>()), Times.Once);
        }

        [Test]
        public async Task A_refused_restart_is_told_at_once_and_only_once() {
            var supervisor = new FakeSupervisor(GuiderProcessStatus.Failed) {
                RestartAnswer = new GuiderUnitAnswer(GuiderUnitRefusal.NotAllowed, "Access denied"),
            };
            Mock<INotificationService> notifications = null!;
            var told = new List<int>(); // how often, at each wait
            var coordinator = NewCoordinator(supervisor, out notifications, out _, delay: (_, _) => {
                told.Add(notifications.Invocations.Count(i => i.Arguments[0] is NotificationDto { Title: "Guider failed to recover" }));
                return Task.CompletedTask;
            });

            await coordinator.RecoverAsync(CancellationToken.None);

            Assert.That(string.Join(' ', told), Is.EqualTo("0 1 1 1"), "the first look asks for the restart; the person hears of the refusal before the next wait");
        }

        [Test]
        public async Task A_refused_restart_still_waits_for_a_guider_somebody_else_starts() {
            var supervisor = new FakeSupervisor(GuiderProcessStatus.Failed, GuiderProcessStatus.Failed, GuiderProcessStatus.Active) {
                RestartAnswer = new GuiderUnitAnswer(GuiderUnitRefusal.NotAllowed, "Access denied"),
            };
            var coordinator = NewCoordinator(supervisor, out _, out var diagnostics);

            Assert.That(await coordinator.RecoverAsync(CancellationToken.None), Is.EqualTo(GuiderRecoveryOutcome.Recovered));
            Assert.That(supervisor.RestartCount, Is.EqualTo(1));
            diagnostics.VerifyNoOtherCalls();
        }

        [Test]
        public async Task Persistent_activating_fails_without_claiming_a_restart_it_never_issued() {
            // systemd keeps trying on its own (always activating) but never finishes within the window.
            var supervisor = new FakeSupervisor(GuiderProcessStatus.Activating);
            var coordinator = NewCoordinator(supervisor, out _, out var diagnostics);

            var outcome = await coordinator.RecoverAsync(CancellationToken.None);

            Assert.That(outcome, Is.EqualTo(GuiderRecoveryOutcome.Failed));
            Assert.That(supervisor.RestartCount, Is.Zero, "activating never triggers a nudge");
            // ARA never restarted it, so the diagnostic must NOT claim an auto-action.
            diagnostics.Verify(d => d.CreateEventAsync(
                It.Is<DiagnosticEventDto>(x => x.EventType == "guider.process.failed"
                    && !x.AutoActionTaken && x.AutoActionDescription == null),
                It.IsAny<string?>(), It.IsAny<bool?>(), It.IsAny<CancellationToken>()),
                Times.Once);
        }

        [Test]
        public async Task Unknown_status_is_unsupervised_and_never_restarts() {
            var supervisor = new FakeSupervisor(GuiderProcessStatus.Unknown);
            var coordinator = NewCoordinator(supervisor, out var notifications, out var diagnostics);

            var outcome = await coordinator.RecoverAsync(CancellationToken.None);

            Assert.That(outcome, Is.EqualTo(GuiderRecoveryOutcome.Unsupervised));
            Assert.That(supervisor.RestartCount, Is.Zero, "no systemd host → never shells out");
            // No Critical/failed notification on a dev box without systemd.
            notifications.Verify(n => n.CreateAsync(
                It.Is<NotificationDto>(x => x.Severity == NotificationSeverity.Critical), It.IsAny<CancellationToken>()),
                Times.Never);
            diagnostics.Verify(d => d.CreateEventAsync(It.IsAny<DiagnosticEventDto>(), It.IsAny<string?>(),
                It.IsAny<bool?>(), It.IsAny<CancellationToken>()), Times.Never);
            // But the "attempting to recover" warning is closed out with an Info so the user isn't left hanging.
            notifications.Verify(n => n.CreateAsync(
                It.Is<NotificationDto>(x => x.Severity == NotificationSeverity.Info), It.IsAny<CancellationToken>()),
                Times.Once);
        }

        private static async Task StandsStillAsync(HostGoingDown host) {
            var deadline = DateTime.UtcNow + TimeSpan.FromSeconds(10);
            while (host.Waiting == 0) {
                Assert.That(DateTime.UtcNow, Is.LessThan(deadline), "the recovery went on while the host goes down");
                await Task.Delay(5);
            }
        }

        [Test]
        public async Task A_guider_that_goes_down_with_the_host_is_neither_reported_nor_restarted() {
            // #1901 — rig, 2026-12-17: the daemon asked for a restart 1 s after systemd stopped the guider for the power off.
            using var host = new HostGoingDown();
            var supervisor = new FakeSupervisor(GuiderProcessStatus.Inactive, GuiderProcessStatus.Active);
            var coordinator = NewCoordinator(supervisor, out var notifications, out _, goingDown: host);
            host.Commit();

            var pass = coordinator.RecoverAsync(CancellationToken.None);
            await StandsStillAsync(host);
            Assert.That(supervisor.RestartCount, Is.Zero);
            notifications.Verify(n => n.CreateAsync(It.IsAny<NotificationDto>(), It.IsAny<CancellationToken>()), Times.Never);

            host.CallOff();
            Assert.That(await pass.WaitAsync(TimeSpan.FromSeconds(10)), Is.EqualTo(GuiderRecoveryOutcome.Recovered));
            Assert.That(supervisor.RestartCount, Is.EqualTo(1), "the host stays up: the guider is brought back");
        }

        [Test]
        public async Task A_recovery_under_way_restarts_nothing_once_the_host_goes_down() {
            using var host = new HostGoingDown();
            var supervisor = new FakeSupervisor(GuiderProcessStatus.Inactive);
            var coordinator = NewCoordinator(supervisor, out _, out _, goingDown: host,
                delay: (_, _) => { host.Commit(); return Task.CompletedTask; });
            using var stop = new CancellationTokenSource();

            var pass = coordinator.RecoverAsync(stop.Token);
            await StandsStillAsync(host);
            Assert.That(supervisor.RestartCount, Is.Zero);

            await stop.CancelAsync();
            await Assert.ThatAsync(() => pass, Throws.InstanceOf<OperationCanceledException>());
        }

        private sealed class LastPollCommits(HostGoingDown host) : IGuiderProcessSupervisor {
            private int _polls;
            public Task<GuiderProcessStatus> QueryStatusAsync(CancellationToken ct) {
                if (++_polls == FastBackoff.Count) {
                    host.Commit();
                }
                return Task.FromResult(GuiderProcessStatus.Failed);
            }
            public Task<GuiderUnitAnswer> RequestRestartAsync(CancellationToken ct) => Task.FromResult(default(GuiderUnitAnswer));
            public Task<GuiderUnitAnswer> RequestStartAsync(CancellationToken ct) => Task.FromResult(default(GuiderUnitAnswer));
        }

        [Test]
        public async Task A_recovery_that_failed_is_not_reported_while_the_host_goes_down() {
            using var host = new HostGoingDown();
            var coordinator = NewCoordinator(new LastPollCommits(host), out var notifications, out var diagnostics, goingDown: host);

            var pass = coordinator.RecoverAsync(CancellationToken.None);
            await StandsStillAsync(host);
            notifications.Verify(n => n.CreateAsync(It.Is<NotificationDto>(x => x.Severity == NotificationSeverity.Critical), It.IsAny<CancellationToken>()), Times.Never);
            diagnostics.VerifyNoOtherCalls();

            host.CallOff();
            Assert.That(await pass.WaitAsync(TimeSpan.FromSeconds(10)), Is.EqualTo(GuiderRecoveryOutcome.Failed));
            notifications.Verify(n => n.CreateAsync(It.Is<NotificationDto>(x => x.Severity == NotificationSeverity.Critical), It.IsAny<CancellationToken>()), Times.Once);
        }

        [Test]
        public async Task Cancellation_propagates_out_of_recovery() {
            var supervisor = new FakeSupervisor(GuiderProcessStatus.Activating);
            using var cts = new CancellationTokenSource();
            await cts.CancelAsync();
            // Delay that throws on a cancelled token so the loop observes cancellation pre-poll.
            var coordinator = NewCoordinator(supervisor, out _, out _,
                delay: static (_, ct) => Task.FromCanceled(ct));

            await Assert.ThrowsAsync<TaskCanceledException>(() => coordinator.RecoverAsync(cts.Token));
        }

        [Test]
        public async Task Cancellation_mid_loop_propagates() {
            // The unit never resolves (always activating); cancel after the first poll completes so
            // cancellation is observed mid-loop, not pre-loop.
            var supervisor = new FakeSupervisor(GuiderProcessStatus.Activating);
            using var cts = new CancellationTokenSource();
            var delayCalls = 0;
            var coordinator = NewCoordinator(supervisor, out _, out _,
                delay: async (_, ct) => {
                    if (++delayCalls >= 2) {
                        await cts.CancelAsync();
                        ct.ThrowIfCancellationRequested();
                    }
                });

            await Assert.ThrowsAsync<OperationCanceledException>(() => coordinator.RecoverAsync(cts.Token));
            Assert.That(delayCalls, Is.EqualTo(2), "cancellation should land on the second loop iteration");
        }

        [Test]
        public async Task Poll_timeout_keeps_waiting_and_recovers() {
            // First poll wedges (systemctl hung) and is cut off by the per-poll timeout; recovery
            // must keep going rather than give up, and recover when the next poll succeeds.
            var supervisor = new HangingThenActiveSupervisor();
            var coordinator = NewCoordinator(supervisor, out _, out _,
                pollTimeout: TimeSpan.FromMilliseconds(50));

            var outcome = await coordinator.RecoverAsync(CancellationToken.None);

            Assert.That(outcome, Is.EqualTo(GuiderRecoveryOutcome.Recovered));
        }
    }
}
