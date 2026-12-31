#region "copyright"
/*
    Copyright (c) 2026 Open Astro and the OpenAstro Ara contributors

    This file is part of OpenAstro Ara (forked from N.I.N.A.).

    This Source Code Form is subject to the terms of the Mozilla Public
    License, v. 2.0. If a copy of the MPL was not distributed with this
    file, You can obtain one at http://mozilla.org/MPL/2.0/.
*/
#endregion "copyright"

using Microsoft.AspNetCore.Http;
using Microsoft.AspNetCore.Http.HttpResults;
using Microsoft.Extensions.Logging.Abstractions;
using Moq;
using NUnit.Framework;
using OpenAstroAra.Astrometry;
using OpenAstroAra.Equipment.Interfaces.Mediator;
using OpenAstroAra.Server.Contracts;
using OpenAstroAra.Server.Endpoints;
using OpenAstroAra.Server.Services;
using System;
using System.Collections.Generic;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Test {

    /// <summary>#2503 — the Guiding step's move to the tuning spot, through the real Telescope service to a fake mount: it is
    /// refused while something else holds the mount, and the step stops no slew but its own.</summary>
    [TestFixture]
    public class GuidingTuneMoveTest {

        private static readonly string[] OnceByTheStep = ["guiding_step"];
        private static readonly string[] OnceByStopMount = [MountStopReasons.UserRequest];

        private sealed class StepRig : IDisposable {
            public required FakeMountRig Mount { get; init; }
            public required GuidingTuneService Step { get; init; }
            public required GuiderService Guider { get; init; }
            public required long StopsBefore { get; init; }

            /// <param name="holder">What else holds the mount; null for nothing.</param>
            /// <param name="holds">Whether it does now, asked with whether the step runs.</param>
            public static async Task<StepRig> MakeAsync(string? holder = null, Func<bool, bool>? holds = null, TimeSpan? slewTimeout = null) {
                GuidingTuneService? step = null;
                var occupancy = new RigOccupancy();
                if (holder is not null) {
                    occupancy.Register(holder, RigHolding.Mount, () => holds?.Invoke(step?.IsRunning == true) ?? true);
                }
                occupancy.RegisterGuidingStep(() => step);
                var mount = await FakeMountRig.ConnectAsync(occupancy: occupancy, configure: fake => {
                    fake.OnSlew = (_, _) => fake.IsSlewing = true; // and it does not arrive by itself
                    fake.OnAbort = () => fake.IsSlewing = false;
                });
                var store = new InMemoryProfileStore();
                store.PutSiteSettings(store.GetSiteSettings() with { LatitudeDeg = 40, LongitudeDeg = 0 });
                var guider = new GuiderService(new HeadlessProfileService(),
                    new GuiderRecoveryCoordinator(Mock.Of<IGuiderProcessSupervisor>(), Mock.Of<INotificationService>(),
                        Mock.Of<IDiagnosticsService>(), NullLogger<GuiderRecoveryCoordinator>.Instance),
                    NullLogger<GuiderService>.Instance, Mock.Of<IGuiderProcessSupervisor>());
                step = new GuidingTuneService(new GuidingTuneRig(guider, Mock.Of<IGuiderLiveService>(), mount.Service, store) {
                    SlewTimeout = slewTimeout ?? TimeSpan.FromMinutes(5),
                }, store);
                return new StepRig { Mount = mount, Step = step, Guider = guider, StopsBefore = mount.Service.AbortEpoch };
            }

            public Task<IResult> StartAsync() => EquipmentEndpoints.GuiderLiveResultAsync(() =>
                Step.StartAsync(new GuidingTuneStartRequestDto(MoveConfirmed: true), CancellationToken.None));

            public async Task<GuidingTuneDto> EndedAsync() {
                await Step.RunTask.WaitAsync(TimeSpan.FromSeconds(20));
                return await Step.GetAsync(CancellationToken.None);
            }

            /// <summary>The step's own slew is under way, then another routine's GoTo reaches the mount.</summary>
            public async Task<Task<bool>> TakenOverAsync(MoveAsker by) {
                await StartAsync();
                await Mount.SlewedAsync();
                var goTo = Mount.Service.SlewToCoordinatesAsync(new Coordinates(7, 20, Epoch.JNOW, Coordinates.RAType.Hours), by, CancellationToken.None);
                await FakeMountRig.WaitForAsync(() => Mount.Fake.Slews == 2, "the other routine's slew");
                return goTo;
            }

            /// <summary>Who stopped the mount since the rig was made.</summary>
            public IReadOnlyList<string>? StoppedBy => Mount.Service.AbortReasonsSince(StopsBefore);

            public void Dispose() {
                Step.Dispose();
                Guider.Dispose();
                Mount.Dispose();
            }
        }

        [TestCase(RigOccupancy.Session, "run_in_progress", "stop it before you start the Guiding step")]
        [TestCase(RigOccupancy.Center, "mount_held", "Stop it first")]
        public async Task A_start_while_something_else_holds_the_mount_is_refused_and_nothing_is_sent(string holder, string title, string wayOut) {
            using var rig = await StepRig.MakeAsync(holder);
            rig.Mount.Fake.IsSlewing = true; // the slew that the holder makes

            var answer = await rig.StartAsync();
            await rig.EndedAsync();

            Assert.That((rig.Mount.Fake.Slews, rig.Mount.Fake.Aborts), Is.EqualTo((0, 0)), "the holder's slew goes on");
            Assert.That(rig.StoppedBy, Is.Empty);
            var problem = (answer as ProblemHttpResult)?.ProblemDetails;
            Assert.That((problem?.Status, problem?.Title), Is.EqualTo(((int?)StatusCodes.Status409Conflict, title)));
            Assert.That(problem!.Detail, Does.Contain($"{holder} is running").And.Contain(wayOut).And.Not.Contain("force"));
        }

        // The plan starts after the start's check: only the move itself is refused.
        [Test]
        public async Task A_move_that_a_plan_got_ahead_of_is_refused_and_the_plans_slew_goes_on() {
            using var rig = await StepRig.MakeAsync(RigOccupancy.Session, holds: stepRuns => stepRuns);
            rig.Mount.Fake.IsSlewing = true;

            Assert.That(await rig.StartAsync(), Is.InstanceOf<Ok<GuidingTuneDto>>());
            var ended = await rig.EndedAsync();

            Assert.That((rig.Mount.Fake.Slews, rig.Mount.Fake.Aborts), Is.EqualTo((0, 0)));
            Assert.That(rig.StoppedBy, Is.Empty);
            Assert.That((ended.State, ended.Error), Is.EqualTo((GuidingTuneService.Failed, "a sequence is running: stop it before you start the Guiding step.")));
        }

        [Test]
        public async Task Stopping_the_step_during_its_slew_aborts_that_slew_once_in_the_steps_name() {
            using var rig = await StepRig.MakeAsync();
            await rig.StartAsync();
            await rig.Mount.SlewedAsync();

            await rig.Step.StopAsync();

            Assert.That((await rig.EndedAsync()).State, Is.EqualTo(GuidingTuneService.Stopped));
            Assert.That(rig.Mount.Fake.Aborts, Is.EqualTo(1));
            Assert.That(rig.StoppedBy, Is.EqualTo(OnceByTheStep));
        }

        [Test]
        public async Task A_slew_of_the_step_that_does_not_arrive_is_aborted_in_the_steps_name() {
            using var rig = await StepRig.MakeAsync(slewTimeout: TimeSpan.Zero);
            await rig.StartAsync();

            var ended = await rig.EndedAsync();

            Assert.That((ended.State, ended.Error), Is.EqualTo((GuidingTuneService.Failed, "The mount did not reach the tuning spot in time.")));
            Assert.That(rig.Mount.Fake.Aborts, Is.EqualTo(1));
            Assert.That(rig.StoppedBy, Is.EqualTo(OnceByTheStep));
        }

        [Test]
        public async Task A_failed_abort_does_not_hide_why_the_step_ended() {
            using var rig = await StepRig.MakeAsync(slewTimeout: TimeSpan.Zero);
            rig.Mount.Fake.OnAbort = () => throw new InvalidOperationException("no answer");
            await rig.StartAsync();

            Assert.That((await rig.EndedAsync()).Error, Is.EqualTo("The mount did not reach the tuning spot in time."));
        }

        // Whoever stopped the mount has it now: a second stop from the step could end a park that came with the first.
        [Test]
        public async Task Stop_Mount_ends_the_step_and_the_step_sends_no_second_stop() {
            using var rig = await StepRig.MakeAsync();
            await rig.StartAsync();
            await rig.Mount.SlewedAsync();

            await rig.Mount.Service.AbortSlewAsync(CancellationToken.None);

            Assert.That((await rig.EndedAsync()).State, Is.EqualTo(GuidingTuneService.Failed));
            Assert.That(rig.Mount.Fake.Aborts, Is.EqualTo(1));
            Assert.That(rig.StoppedBy, Is.EqualTo(OnceByStopMount));
        }

        // A plan's start and a person's Center do not look at the step, so their GoTo can replace the step's.
        [TestCase(MoveAsker.Session)]
        [TestCase(MoveAsker.Center)]
        public async Task Stopping_the_step_after_another_routine_moved_the_mount_lets_that_slew_go_on(MoveAsker by) {
            using var rig = await StepRig.MakeAsync();
            var goTo = await rig.TakenOverAsync(by);

            await rig.Step.StopAsync();

            Assert.That(rig.Mount.Fake.Aborts, Is.Zero);
            Assert.That(rig.StoppedBy, Is.Empty);
            rig.Mount.Fake.IsSlewing = false; // it arrives
            Assert.That(await goTo.WaitAsync(TimeSpan.FromSeconds(20)), Is.True);
        }

        [TestCase(MoveAsker.Session)]
        [TestCase(MoveAsker.Center)]
        public async Task The_step_ends_with_the_reason_when_another_routine_moved_the_mount(MoveAsker by) {
            using var rig = await StepRig.MakeAsync();
            var goTo = await rig.TakenOverAsync(by);
            rig.Mount.Fake.IsSlewing = false; // it stands still, at the other routine's target

            var ended = await rig.EndedAsync();

            Assert.That((ended.State, ended.Error), Is.EqualTo((GuidingTuneService.Failed, "Something else moved the mount before it reached the tuning spot.")));
            Assert.That(rig.Mount.Fake.Aborts, Is.Zero);
            Assert.That(await goTo.WaitAsync(TimeSpan.FromSeconds(20)), Is.True);
        }

        // The newer GoTo decides first: refused, it moved nothing, and the step's own slew goes on until the step stops it.
        [Test]
        public async Task A_stop_of_the_step_waits_for_a_newer_goto_and_aborts_its_own_slew_when_the_mount_refuses_that_one() {
            using var rig = await StepRig.MakeAsync();
            await rig.StartAsync();
            await rig.Mount.SlewedAsync();
            using var answer = new ManualResetEventSlim();
            rig.Mount.Fake.OnSlew = (_, _) => {
                answer.Wait(TimeSpan.FromSeconds(20));
                throw new ASCOM.InvalidOperationException("refused");
            };
            var goTo = rig.Mount.Service.SlewToCoordinatesAsync(new Coordinates(7, 20, Epoch.JNOW, Coordinates.RAType.Hours), MoveAsker.Session, CancellationToken.None);
            await FakeMountRig.WaitForAsync(() => rig.Mount.Fake.Slews == 2, "the plan's GoTo on the wire");

            var stop = rig.Step.StopAsync();
            await Task.Delay(200);
            var abortsMeanwhile = rig.Mount.Fake.Aborts;
            answer.Set();
            await stop.WaitAsync(TimeSpan.FromSeconds(20));
            await ((Task)goTo).WaitAsync(TimeSpan.FromSeconds(20)).ConfigureAwait(ConfigureAwaitOptions.SuppressThrowing);

            Assert.That((abortsMeanwhile, rig.Mount.Fake.Aborts), Is.EqualTo((0, 1)));
            Assert.That(rig.StoppedBy, Is.EqualTo(OnceByTheStep));
        }

        [Test]
        public async Task A_stop_of_the_step_right_after_Stop_Mount_sends_no_second_stop() {
            using var rig = await StepRig.MakeAsync();
            await rig.StartAsync();
            await rig.Mount.SlewedAsync();

            await rig.Mount.Service.AbortSlewAsync(CancellationToken.None);
            await rig.Step.StopAsync();

            Assert.That(rig.Mount.Fake.Aborts, Is.EqualTo(1));
            Assert.That(rig.StoppedBy, Is.EqualTo(OnceByStopMount));
        }
    }
}
