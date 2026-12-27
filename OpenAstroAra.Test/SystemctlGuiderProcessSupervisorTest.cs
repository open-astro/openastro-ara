#region "copyright"

/*
    Copyright (c) 2026 Open Astro and the OpenAstro Ara contributors

    This file is part of OpenAstro Ara (forked from N.I.N.A.).

    This Source Code Form is subject to the terms of the Mozilla Public
    License, v. 2.0. If a copy of the MPL was not distributed with this
    file, You can obtain one at http://mozilla.org/MPL/2.0/.
*/

#endregion "copyright"

using Microsoft.Extensions.Logging;
using Microsoft.Extensions.Logging.Abstractions;
using NUnit.Framework;
using OpenAstroAra.Server.Services;
using System;
using System.Collections.Concurrent;
using System.Collections.Generic;
using System.ComponentModel;
using System.Diagnostics;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Test {

    /// <summary>
    /// The <c>systemctl</c> seam. Start and restart are asserted through the process seam only: a real
    /// <c>systemctl start|restart openastro-guider</c> from a test run reaches polkit, and on a Linux
    /// desktop with an auth agent that popped a password dialog on every run. The read-only is-active
    /// call needs no authorisation, so its no-crash contract still runs against the real process.
    /// The §63.3 decision logic is covered by <see cref="GuiderRecoveryCoordinatorTest"/> against a
    /// fake supervisor.
    /// </summary>
    [TestFixture]
    public class SystemctlGuiderProcessSupervisorTest {
        private static readonly string[] StartArgs = ["--no-ask-password", "start", "openastro-guider"];
        private static readonly string[] RestartArgs = ["--no-ask-password", "restart", "openastro-guider"];
        private static readonly string[] IsActiveArgs = ["--no-ask-password", "is-active", "openastro-guider"];

        private static SystemctlGuiderProcessSupervisor NewSupervisor(List<string[]> launched,
                Func<string[], CancellationToken, Task<string?>>? readStdout = null,
                Func<string[], Task<(int ExitCode, string Error)>>? run = null, HostGoingDown? host = null) =>
            new(NullLogger<SystemctlGuiderProcessSupervisor>.Instance,
                run ?? (args => {
                    launched.Add(args);
                    return Task.FromResult((0, ""));
                }),
                readStdout ?? ((_, _) => Task.FromResult<string?>(null)), host);

        private sealed class WarningLog : ILogger<SystemctlGuiderProcessSupervisor> {
            public readonly ConcurrentQueue<string> Warnings = new();
            public IDisposable? BeginScope<TState>(TState state) where TState : notnull => null;
            public bool IsEnabled(LogLevel logLevel) => true;
            public void Log<TState>(LogLevel logLevel, EventId eventId, TState state, Exception? exception, Func<TState, Exception?, string> formatter) {
                if (logLevel == LogLevel.Warning) {
                    Warnings.Enqueue(formatter(state, exception));
                }
            }
        }

        private static SystemctlGuiderProcessSupervisor Answering(WarningLog log, Task<(int ExitCode, string Error)> answer, TimeSpan? answerTimeout = null) =>
            new(log, _ => answer, (_, _) => Task.FromResult<string?>(null), answerTimeout: answerTimeout ?? TimeSpan.FromSeconds(30));

        [Test]
        public async Task QueryStatusAsync_returns_a_defined_status_and_never_throws() {
            var supervisor = new SystemctlGuiderProcessSupervisor(NullLogger<SystemctlGuiderProcessSupervisor>.Instance);
            // On a host without the openastro-guider unit (every dev/CI box) this is Unknown or Inactive;
            // the contract under test is simply "a valid enum, no exception".
            var status = await supervisor.QueryStatusAsync(CancellationToken.None);
            Assert.That(Enum.IsDefined(status), Is.True);
        }

        [Test]
        public void Unit_is_the_one_the_guider_deb_ships() {
            // openastro-guider's debian/ ships openastro-guider.service; the old "openastro-phd2" name
            // made every is-active read Unknown and every restart a silent no-op on a real Pi.
            Assert.That(SystemctlGuiderProcessSupervisor.Unit, Is.EqualTo("openastro-guider"));
        }

        [Test]
        public async Task RequestStart_runs_systemctl_no_ask_password_start_of_the_guider_unit() {
            var launched = new List<string[]>();
            await NewSupervisor(launched).RequestStartAsync(CancellationToken.None);
            Assert.That(launched, Is.EqualTo(new[] { StartArgs }));
        }

        [Test]
        public async Task RequestRestart_runs_systemctl_no_ask_password_restart_of_the_guider_unit() {
            var launched = new List<string[]>();
            await NewSupervisor(launched).RequestRestartAsync(CancellationToken.None);
            Assert.That(launched, Is.EqualTo(new[] { RestartArgs }));
        }

        // systemd 257 on Debian 13 gave a user without the polkit rule two answers: exit 1 with "Interactive
        // authentication required", and exit 4 with "Access denied". So the text and the exit code each count alone.
        [TestCase(1, "Failed to restart openastro-guider.service: Interactive authentication required.\nSee system logs and 'systemctl status openastro-guider.service' for details.\n",
            GuiderUnitRefusal.NotAllowed, "Failed to restart openastro-guider.service: Interactive authentication required.")]
        [TestCase(1, "Failed to restart openastro-guider.service: Access denied\n",
            GuiderUnitRefusal.NotAllowed, "Failed to restart openastro-guider.service: Access denied")]
        [TestCase(4, "Failed to restart openastro-guider.service: no\n",
            GuiderUnitRefusal.NotAllowed, "Failed to restart openastro-guider.service: no")]
        [TestCase(5, "Failed to restart openastro-guider.service: Unit openastro-guider.service not found.\n",
            GuiderUnitRefusal.Failed, "Failed to restart openastro-guider.service: Unit openastro-guider.service not found.")]
        [TestCase(1, "", GuiderUnitRefusal.Failed, "systemctl restart ended with exit code 1")]
        public async Task A_refused_restart_is_reported(int exitCode, string error, GuiderUnitRefusal refusal, string detail) {
            var log = new WarningLog();
            var answer = await Answering(log, Task.FromResult((exitCode, error))).RequestRestartAsync(CancellationToken.None);
            Assert.Multiple(() => {
                Assert.That(answer, Is.EqualTo(new GuiderUnitAnswer(refusal, detail)));
                Assert.That(log.Warnings, Has.Exactly(1).EqualTo($"systemctl restart of the guider unit was refused (exit {exitCode}): {detail}"));
            });
        }

        [Test]
        public async Task A_restart_that_was_done_is_not_a_refusal_whatever_systemctl_warns_about() {
            var log = new WarningLog();
            var answer = await Answering(log, Task.FromResult((0, "Warning: The unit file changed on disk."))).RequestRestartAsync(CancellationToken.None);
            Assert.Multiple(() => {
                Assert.That(answer.Refusal, Is.EqualTo(GuiderUnitRefusal.None));
                Assert.That(answer.RestartRefusedText, Is.Null);
                Assert.That(log.Warnings, Is.Empty);
            });
        }

        [Test]
        public async Task A_systemctl_that_hangs_holds_nobody_and_its_late_refusal_is_still_logged() {
            var log = new WarningLog();
            var systemctl = new TaskCompletionSource<(int, string)>();
            var answer = await Answering(log, systemctl.Task, TimeSpan.FromMilliseconds(50)).RequestRestartAsync(CancellationToken.None)
                .WaitAsync(TimeSpan.FromSeconds(20));
            Assert.That(answer.Refusal, Is.EqualTo(GuiderUnitRefusal.None), "no answer is not a refusal");

            systemctl.SetResult((1, "Job for openastro-guider.service failed."));
            for (var i = 0; i < 1000 && log.Warnings.IsEmpty; i++) {
                await Task.Delay(10);
            }
            Assert.That(log.Warnings, Has.Exactly(1).Contains("Job for openastro-guider.service failed."));
        }

        [Test]
        public async Task A_caller_that_gives_up_does_not_wait_for_the_answer() {
            using var stop = new CancellationTokenSource();
            var request = Answering(new WarningLog(), new TaskCompletionSource<(int, string)>().Task).RequestRestartAsync(stop.Token);
            await stop.CancelAsync();
            await Assert.ThatAsync(() => request.WaitAsync(TimeSpan.FromSeconds(20)), Throws.InstanceOf<OperationCanceledException>());
        }

        [Test]
        [Platform(Exclude = "Win")]
        public async Task The_exit_code_and_the_error_text_come_from_the_process() {
            // sh stands in for systemctl: more error text than a pipe holds, then the exit code.
            var shell = new ProcessStartInfo("/bin/sh", ["-c", "i=0; while [ $i -lt 3000 ]; do echo 'Failed to restart: Access denied' >&2; i=$((i+1)); done; exit 4"]) {
                UseShellExecute = false,
            };
            var (exitCode, error) = await SystemctlGuiderProcessSupervisor.RunForAnswerAsync(shell).WaitAsync(TimeSpan.FromSeconds(30));
            Assert.Multiple(() => {
                Assert.That(exitCode, Is.EqualTo(4));
                Assert.That(error.Split('\n'), Has.Exactly(3000).EqualTo("Failed to restart: Access denied"));
            });
        }

        [Test]
        public async Task No_start_or_restart_is_asked_for_while_the_host_goes_down() {
            // #1901 — systemd is stopping the unit with the host; a connect that finds no guider would start it again.
            var launched = new List<string[]>();
            using var host = new HostGoingDown();
            var supervisor = NewSupervisor(launched, host: host);

            host.Commit();
            await supervisor.RequestStartAsync(CancellationToken.None);
            await supervisor.RequestRestartAsync(CancellationToken.None);
            Assert.That(launched, Is.Empty);

            host.CallOff();
            await supervisor.RequestRestartAsync(CancellationToken.None);
            Assert.That(launched, Is.EqualTo(new[] { RestartArgs }));
        }

        [Test]
        public async Task QueryStatusAsync_runs_systemctl_no_ask_password_is_active_of_the_guider_unit() {
            string[]? asked = null;
            var supervisor = NewSupervisor([], (args, _) => {
                asked = args;
                return Task.FromResult<string?>("active\n");
            });

            var status = await supervisor.QueryStatusAsync(CancellationToken.None);

            Assert.Multiple(() => {
                Assert.That(asked, Is.EqualTo(IsActiveArgs));
                Assert.That(status, Is.EqualTo(GuiderProcessStatus.Active));
            });
        }

        [TestCase("activating", GuiderProcessStatus.Activating)]
        [TestCase("reloading", GuiderProcessStatus.Activating)]
        [TestCase("failed", GuiderProcessStatus.Failed)]
        [TestCase("inactive", GuiderProcessStatus.Inactive)]
        [TestCase("deactivating", GuiderProcessStatus.Inactive)]
        [TestCase("unknown-word", GuiderProcessStatus.Unknown)]
        public async Task QueryStatusAsync_classifies_the_is_active_word(string word, GuiderProcessStatus expected) {
            var supervisor = NewSupervisor([], (_, _) => Task.FromResult<string?>(word + "\n"));
            Assert.That(await supervisor.QueryStatusAsync(CancellationToken.None), Is.EqualTo(expected));
        }

        [Test]
        public async Task QueryStatusAsync_is_Unknown_when_systemctl_cannot_run() {
            var supervisor = NewSupervisor([], (_, _) => throw new Win32Exception(2, "No such file or directory"));
            Assert.That(await supervisor.QueryStatusAsync(CancellationToken.None), Is.EqualTo(GuiderProcessStatus.Unknown));
        }

        [Test]
        public void RequestStart_and_RequestRestart_do_not_throw_when_systemctl_is_unavailable() {
            var supervisor = NewSupervisor([], run: _ => throw new Win32Exception(2, "No such file or directory"));
            Assert.Multiple(() => {
                Assert.That(async () => await supervisor.RequestStartAsync(CancellationToken.None), Is.EqualTo(default(GuiderUnitAnswer)));
                Assert.That(async () => await supervisor.RequestRestartAsync(CancellationToken.None), Is.EqualTo(default(GuiderUnitAnswer)));
            });
        }
    }
}