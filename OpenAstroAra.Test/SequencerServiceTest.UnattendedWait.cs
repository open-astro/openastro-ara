#region "copyright"

/*
    Copyright (c) 2026 Open Astro and the OpenAstro Ara contributors

    This file is part of OpenAstro Ara (forked from N.I.N.A.).

    This Source Code Form is subject to the terms of the Mozilla Public
    License, v. 2.0. If a copy of the MPL was not distributed with this
    file, You can obtain one at http://mozilla.org/MPL/2.0/.
*/

#endregion "copyright"

using NUnit.Framework;
using OpenAstroAra.Sequencer.SequenceItem.Utility;
using OpenAstroAra.Server.Contracts;
using OpenAstroAra.Server.Services;
using System;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Test {

    /// <summary>#2409 — which runs a sign of the person gives a new unattended-shutdown countdown, and which commands leave none:
    /// the real sequencer and the real service, wired to each other as the daemon does.</summary>
    public partial class SequencerServiceTest {

        private sealed class WaitingRun : IDisposable {
            public readonly Guid Id = Guid.NewGuid();
            public readonly SequencerService Svc;
            public readonly UnattendedShutdownService Shutdown;

            public WaitingRun() {
                Shutdown = new UnattendedShutdownService(sequencerResolver: () => Svc);
                Svc = BuildService(Id, BuildBody(c => c.Items.Add(new WaitForTimeSpan { Time = 3600 })), unattendedShutdown: Shutdown);
            }

            public async Task StartAsync() {
                await Svc.StartAsync(Id, StartReq, null, CancellationToken.None);
                await WaitForInstructionInFlightAsync(Svc, Id, 0);
            }

            /// <summary>As the daemon does when the mount stops tracking: a pause, and then the hold for the person.</summary>
            public async Task FailAsync() {
                await Svc.PauseActiveRunsAsync(adoptable: false, interruptFrames: true, CancellationToken.None);
                await WaitForStateAsync(Svc, Id, SequenceRunState.Paused);
                await Svc.HoldRunsForUserAsync([Id], "tracking_lost", "The mount stopped tracking.", CancellationToken.None);
                await WaitForStateAsync(Svc, Id, SequenceRunState.PausedAwaitingUser);
                Assert.That(Shutdown.IsCountingDown, Is.True, "precondition");
            }

            public async Task<bool> WaitsBecauseOfFailureAsync() =>
                Svc.WaitsBecauseOfFailure(Id, (await Svc.GetRunStateAsync(Id, CancellationToken.None))!.RunId);

            public void Dispose() {
                Svc.AbortAsync(Id, null, CancellationToken.None).GetAwaiter().GetResult();
                Shutdown.Dispose();
            }
        }

        [Test]
        public async Task A_sign_of_the_person_leaves_a_countdown_on_a_run_that_waits_because_of_a_failure() {
            using var run = new WaitingRun();
            await run.StartAsync();
            await run.FailAsync();
            var first = run.Shutdown.ShutdownAt!.Value;

            run.Shutdown.NotifyUserActivity("ws.connect");

            Assert.That(await run.WaitsBecauseOfFailureAsync(), Is.True);
            Assert.That(run.Shutdown.ShutdownAt, Is.GreaterThan(first));
        }

        [TestCase("stop")]
        [TestCase("abort")]
        [TestCase("stop after frame")]
        [TestCase("emergency stop")]
        public async Task A_command_that_ends_the_run_leaves_no_countdown(string command) {
            using var run = new WaitingRun();
            await run.StartAsync();
            await run.FailAsync();

            await (command switch {
                "stop" => run.Svc.StopAsync(run.Id, null, CancellationToken.None),
                "abort" => run.Svc.AbortAsync(run.Id, null, CancellationToken.None),
                "stop after frame" => run.Svc.StopAfterFrameAsync(run.Id, null, CancellationToken.None),
                _ => (Task)run.Svc.AbortActiveRunsAsync(CancellationToken.None),
            });
            Assert.That(run.Shutdown.IsCountingDown, Is.False);

            run.Shutdown.NotifyUserActivity("ws.connect");
            Assert.That(run.Shutdown.IsCountingDown, Is.False, "nobody is waited for");
        }

        [Test]
        public async Task A_Resume_leaves_no_countdown_although_the_run_still_waits_when_the_tap_comes_in() {
            using var run = new WaitingRun();
            await run.StartAsync();
            await run.FailAsync();

            await run.Svc.ResumeAsync(run.Id, new SequenceResumeRequestDto(Recenter: false, Refocus: false), null, CancellationToken.None);

            await WaitForStateAsync(run.Svc, run.Id, SequenceRunState.Running);
            Assert.That(run.Shutdown.IsCountingDown, Is.False);
        }

        [Test]
        public async Task A_run_that_Stop_Mount_holds_gets_no_countdown_from_a_sign_of_the_person() {
            using var run = new WaitingRun();
            await run.StartAsync();
            await run.FailAsync();

            run.Shutdown.NotifyUserActivity("equipment.POST"); // the tap itself, before the hold is noted on the run
            await run.Svc.HoldRunsAfterMountStopAsync(CancellationToken.None);
            Assert.That(run.Shutdown.IsCountingDown, Is.False, "its end parks the mount");

            run.Shutdown.NotifyUserActivity("ws.connect");
            Assert.That(run.Shutdown.IsCountingDown, Is.False);
            Assert.That(await run.WaitsBecauseOfFailureAsync(), Is.False);
        }

        [Test]
        public async Task A_run_that_the_person_paused_gets_no_countdown_from_a_sign_of_the_person() {
            using var run = new WaitingRun();
            await run.StartAsync();
            await run.Svc.PauseAsync(run.Id, null, CancellationToken.None);
            await WaitForStateAsync(run.Svc, run.Id, SequenceRunState.Paused);

            run.Shutdown.NotifyUserActivity("ws.connect");

            Assert.That(run.Shutdown.IsCountingDown, Is.False);
            Assert.That(await run.WaitsBecauseOfFailureAsync(), Is.False);
        }
    }
}
