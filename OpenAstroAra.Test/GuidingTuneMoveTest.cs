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
                var goTo = GoToAsync(by);
                await FakeMountRig.WaitForAsync(() => Mount.Fake.Slews == 2, "the other routine's slew");
                return goTo;
            }

            /// <summary>Another routine's GoTo: it ends when the mount stands at the target.</summary>
            public Task<bool> GoToAsync(MoveAsker by) =>
                Mount.Service.SlewToCoordinatesAsync(new Coordinates(7, 20, Epoch.JNOW, Coordinates.RAType.Hours), by, CancellationToken.None);

            /// <summary>The slew that a plan started just before the step: it goes on for the whole test.</summary>
            public async Task PlanSlewsAsync() {
                _ = GoToAsync(MoveAsker.Session);
                await FakeMountRig.WaitForAsync(() => Mount.Fake.IsSlewing, "the plan's slew");
            }

            /// <summary>The step ends while the mount has not answered yet: a person stops it, or it waited for too long (its slew
            /// timeout is zero then).</summary>
            public async Task<Task> EndsBeforeTheAnswerAsync(bool byTimeout) {
                var ended = byTimeout ? Step.RunTask : Step.StopAsync();
                await Task.Delay(byTimeout ? 1500 : 200); // the step looks at the mount once a second
                return ended;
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

        // Neither ends a GoTo on every mount: the step's slew may go on.
        [TestCase("a tap on the direction pad", 0)]
        [TestCase("a tap on the direction pad", 2500)]
        [TestCase("an unpark", 200)] // it is sent in the background
        public async Task Stopping_the_step_after_a_move_that_may_leave_its_slew_running_aborts_that_slew(string move, int stopAfterMs) {
            using var rig = await StepRig.MakeAsync();
            await rig.StartAsync();
            await rig.Mount.SlewedAsync();
            if (move == "an unpark") {
                await rig.Mount.Service.UnparkAsync(null, CancellationToken.None);
            } else {
                await rig.Mount.Service.MoveAxisAsync(0, 1.0, 1000, CancellationToken.None);
                await rig.Mount.Service.MoveAxisAsync(0, 0, null, CancellationToken.None);
            }
            await Task.Delay(stopAfterMs);

            await rig.Step.StopAsync();

            Assert.That((rig.Mount.Fake.Aborts, rig.Mount.Fake.IsSlewing), Is.EqualTo((1, false)));
            Assert.That(rig.StoppedBy, Is.EqualTo(OnceByTheStep));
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
            var goTo = rig.GoToAsync(MoveAsker.Session);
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

        private const string NotTaken = "The mount did not take the move to the tuning spot.";
        private static void Refuse(double ra, double dec) => throw new ASCOM.InvalidOperationException("refused");

        [Test]
        public async Task A_goto_that_the_mount_refused_ends_the_step_with_that_reason_and_no_stop([Values] bool planSlews, [Values] bool superseded) {
            using var rig = await StepRig.MakeAsync();
            if (planSlews) {
                await rig.PlanSlewsAsync();
            }
            rig.Mount.Fake.OnSlew = superseded ? (_, _) => throw new ASCOM.DriverException("superseded by a newer command") : Refuse;

            await rig.StartAsync();
            var ended = await rig.EndedAsync();

            Assert.That((ended.State, ended.Error), Is.EqualTo((GuidingTuneService.Failed, NotTaken)));
            Assert.That((rig.Mount.Fake.Aborts, rig.Mount.Fake.IsSlewing), Is.EqualTo((0, planSlews)));
        }

        [Test]
        public async Task Stopping_the_step_after_the_mount_refused_its_goto_lets_the_plans_slew_go_on() {
            using var rig = await StepRig.MakeAsync();
            await rig.PlanSlewsAsync();
            rig.Mount.Fake.OnSlew = Refuse;
            await rig.StartAsync();
            await FakeMountRig.WaitForAsync(() => rig.Mount.Fake.Slews == 2, "the step's GoTo");

            await rig.Step.StopAsync();

            Assert.That(rig.Mount.Fake.Aborts, Is.Zero);
            Assert.That(rig.StoppedBy, Is.Empty);
        }

        // Its checks are done, but its call has not started: the mount still makes the plan's slew.
        [Test]
        public async Task A_goto_that_was_not_sent_when_the_step_ends_is_never_sent_and_the_plans_slew_goes_on([Values] bool byTimeout) {
            using var rig = await StepRig.MakeAsync(slewTimeout: byTimeout ? TimeSpan.Zero : null);
            await rig.PlanSlewsAsync();
            using var tracks = new ManualResetEventSlim();
            using var held = new ManualResetEventSlim();
            rig.Mount.Fake.TrackingOn = false; // the GoTo turns it on right before its call
            rig.Mount.Fake.OnTrackingWrite = on => {
                if (on) {
                    held.Set();
                    tracks.Wait(TimeSpan.FromSeconds(20));
                }
            };
            await rig.StartAsync();
            await FakeMountRig.WaitForAsync(() => held.IsSet, "the step's GoTo before its call");

            var end = await rig.EndsBeforeTheAnswerAsync(byTimeout);
            tracks.Set();
            await end.WaitAsync(TimeSpan.FromSeconds(20));

            await Task.Delay(300); // a tracking write would come after the step's end
            Assert.That((rig.Mount.Fake.Slews, rig.Mount.Fake.Aborts, rig.Mount.Fake.TrackingOn), Is.EqualTo((1, 0, true)),
                "the plan's slew only, and it keeps the tracking");
            Assert.That(rig.StoppedBy, Is.Empty);
        }

        // Until the mount answers, it may still make the plan's slew.
        [Test]
        public async Task A_step_that_ends_while_its_goto_is_on_the_wire_aborts_it_only_once_the_mount_took_it([Values] bool byTimeout, [Values] bool taken) {
            using var rig = await StepRig.MakeAsync(slewTimeout: byTimeout ? TimeSpan.Zero : null);
            await rig.PlanSlewsAsync();
            using var answer = new ManualResetEventSlim();
            rig.Mount.Fake.OnSlew = (ra, dec) => {
                answer.Wait(TimeSpan.FromSeconds(20));
                if (!taken) {
                    Refuse(ra, dec);
                }
            };
            await rig.StartAsync();
            await FakeMountRig.WaitForAsync(() => rig.Mount.Fake.Slews == 2, "the step's GoTo on the wire");

            var end = await rig.EndsBeforeTheAnswerAsync(byTimeout);
            var abortsMeanwhile = rig.Mount.Fake.Aborts;
            answer.Set();
            await end.WaitAsync(TimeSpan.FromSeconds(20));

            Assert.That((abortsMeanwhile, rig.Mount.Fake.Aborts), Is.EqualTo((0, taken ? 1 : 0)));
            Assert.That(rig.StoppedBy, taken ? Is.EqualTo(OnceByTheStep) : Is.Empty);
        }

        /// <summary>The answer of the mount that got lost: on the way to Ara, or behind a bridge, which then reports a plain driver error.</summary>
        private static Exception Lost(bool behindTheBridge) => behindTheBridge ? new ASCOM.DriverException("the mount did not reply") : new TimeoutException("no answer");

        [Test]
        public async Task A_goto_without_an_answer_is_aborted_as_the_mount_may_have_taken_it([Values] bool moves, [Values] bool behindTheBridge) {
            using var rig = await StepRig.MakeAsync();
            rig.Mount.Fake.OnSlew = (_, _) => {
                rig.Mount.Fake.IsSlewing = moves;
                throw Lost(behindTheBridge);
            };
            await rig.StartAsync();
            await rig.Mount.SlewedAsync();

            if (moves) {
                await rig.Step.StopAsync();
            }
            var ended = await rig.EndedAsync();

            Assert.That((ended.State, ended.Error), Is.EqualTo(moves ? (GuidingTuneService.Stopped, null) : (GuidingTuneService.Failed, NotTaken)));
            Assert.That(rig.Mount.Fake.Aborts, Is.EqualTo(1));
            Assert.That(rig.StoppedBy, Is.EqualTo(OnceByTheStep));
        }

        [Test]
        public async Task Stopping_the_step_after_a_newer_goto_without_an_answer_sends_no_stop([Values] bool behindTheBridge) {
            using var rig = await StepRig.MakeAsync();
            await rig.StartAsync();
            await rig.Mount.SlewedAsync();
            rig.Mount.Fake.OnSlew = (_, _) => throw Lost(behindTheBridge);
            await ((Task)rig.GoToAsync(MoveAsker.Session)).WaitAsync(TimeSpan.FromSeconds(20)).ConfigureAwait(ConfigureAwaitOptions.SuppressThrowing);
            var abortsBefore = rig.Mount.Fake.Aborts;

            await rig.Step.StopAsync();

            Assert.That((abortsBefore, rig.Mount.Fake.Aborts), Is.EqualTo((0, 0)), "the mount may make the plan's slew");
        }

        [Test]
        public async Task Stop_Mount_ends_the_wait_of_a_step_that_a_newer_goto_holds_up() {
            using var rig = await StepRig.MakeAsync();
            await rig.StartAsync();
            await rig.Mount.SlewedAsync();
            using var answer = new ManualResetEventSlim();
            rig.Mount.Fake.OnSlew = (_, _) => answer.Wait(TimeSpan.FromSeconds(20));
            var goTo = rig.GoToAsync(MoveAsker.Session);
            await FakeMountRig.WaitForAsync(() => rig.Mount.Fake.Slews == 2, "the plan's GoTo on the wire");
            var stop = rig.Step.StopAsync();

            await rig.Mount.Service.AbortSlewAsync(CancellationToken.None);
            await stop.WaitAsync(TimeSpan.FromSeconds(5)); // the plan's GoTo has no answer yet

            Assert.That(rig.StoppedBy, Is.EqualTo(OnceByStopMount));
            answer.Set();
            await ((Task)goTo).WaitAsync(TimeSpan.FromSeconds(20)).ConfigureAwait(ConfigureAwaitOptions.SuppressThrowing);
        }

        [Test]
        public async Task Stop_Mount_after_a_refused_goto_of_the_step_is_the_only_stop() {
            using var rig = await StepRig.MakeAsync();
            await rig.PlanSlewsAsync();
            rig.Mount.Fake.OnSlew = Refuse;
            await rig.StartAsync();
            await FakeMountRig.WaitForAsync(() => rig.Mount.Fake.Slews == 2, "the step's GoTo");

            await rig.Mount.Service.AbortSlewAsync(CancellationToken.None);
            await rig.Step.StopAsync();

            Assert.That(rig.Mount.Fake.Aborts, Is.EqualTo(1));
            Assert.That(rig.StoppedBy, Is.EqualTo(OnceByStopMount));
        }

        /// <summary>The first GoTo that turns tracking on waits right there, its checks done and its call not started.</summary>
        private sealed class HeldGoTo : IDisposable {
            private readonly ManualResetEventSlim _held = new();
            private readonly ManualResetEventSlim _go = new();
            private int _writes;

            public HeldGoTo(StepRig rig) {
                rig.Mount.Fake.TrackingOn = false;
                rig.Mount.Fake.OnTrackingWrite = on => {
                    if (on && Interlocked.Increment(ref _writes) == 1) {
                        _held.Set();
                        _go.Wait(TimeSpan.FromSeconds(20));
                    }
                };
            }

            public Task HeldAsync() => FakeMountRig.WaitForAsync(() => _held.IsSet, "the GoTo before its call");
            public void Go() => _go.Set();
            public void Dispose() { _go.Set(); _go.Dispose(); _held.Dispose(); }
        }

        // The order of two moves is that of their calls to the mount, not of the end of their checks.
        [Test]
        public async Task Stopping_the_step_lets_a_plans_slew_go_on_that_was_ready_first_and_sent_last() {
            using var rig = await StepRig.MakeAsync();
            using var plan = new HeldGoTo(rig);
            _ = rig.GoToAsync(MoveAsker.Session);
            await plan.HeldAsync();
            await rig.StartAsync();
            await rig.Mount.SlewedAsync();
            plan.Go();
            await FakeMountRig.WaitForAsync(() => rig.Mount.Fake.Slews == 2, "the plan's slew");

            await rig.Step.StopAsync();

            Assert.That(rig.Mount.Fake.Aborts, Is.Zero);
            Assert.That(rig.StoppedBy, Is.Empty);
        }

        // The plan's GoTo is ready, not sent: it comes after the step's slew, whichever of the two was ready first.
        [Test]
        public async Task A_stop_of_the_step_waits_for_a_plans_goto_that_is_ready_and_does_not_drop_it([Values] bool planWasReadyFirst) {
            using var rig = await StepRig.MakeAsync();
            if (!planWasReadyFirst) {
                await rig.StartAsync();
                await rig.Mount.SlewedAsync();
            }
            using var plan = new HeldGoTo(rig);
            _ = rig.GoToAsync(MoveAsker.Session);
            await plan.HeldAsync();
            if (planWasReadyFirst) {
                await rig.StartAsync();
                await rig.Mount.SlewedAsync();
            }

            var stop = rig.Step.StopAsync();
            await Task.Delay(200);
            plan.Go();
            await stop.WaitAsync(TimeSpan.FromSeconds(20));
            await FakeMountRig.WaitForAsync(() => rig.Mount.Fake.Slews == 2, "the plan's slew");

            Assert.That(rig.Mount.Fake.Aborts, Is.Zero);
            Assert.That(rig.StoppedBy, Is.Empty);
        }

        [Test]
        public async Task Stopping_the_step_aborts_its_slew_that_was_ready_first_and_sent_last() {
            using var rig = await StepRig.MakeAsync();
            using var step = new HeldGoTo(rig);
            await rig.StartAsync();
            await step.HeldAsync();
            _ = rig.GoToAsync(MoveAsker.Session);
            await FakeMountRig.WaitForAsync(() => rig.Mount.Fake.Slews == 1, "the plan's slew");
            step.Go();
            await FakeMountRig.WaitForAsync(() => rig.Mount.Fake.Slews == 2, "the step's slew");

            await rig.Step.StopAsync();

            Assert.That(rig.Mount.Fake.Aborts, Is.EqualTo(1));
            Assert.That(rig.StoppedBy, Is.EqualTo(OnceByTheStep));
        }

        // The plan's GoTo read "on" and left it so: it needs the tracking that the step's GoTo turned on.
        [Test]
        public async Task A_goto_that_is_taken_back_leaves_tracking_on_for_the_plans_slew() {
            using var rig = await StepRig.MakeAsync();
            using var step = new HeldGoTo(rig);
            await rig.StartAsync();
            await step.HeldAsync();
            _ = rig.GoToAsync(MoveAsker.Session);
            await FakeMountRig.WaitForAsync(() => rig.Mount.Fake.Slews == 1, "the plan's slew");
            rig.Mount.Fake.IsSlewing = false; // a mount may report its slew late

            var stop = rig.Step.StopAsync();
            await Task.Delay(200);
            step.Go();
            await stop.WaitAsync(TimeSpan.FromSeconds(20));
            await Task.Delay(300); // a tracking write would come after the step's end

            Assert.That((rig.Mount.Fake.Slews, rig.Mount.Fake.Aborts, rig.Mount.Fake.TrackingOn), Is.EqualTo((1, 0, true)));
        }

        [Test]
        public async Task A_goto_that_is_taken_back_leaves_tracking_as_it_was_or_as_somebody_set_it_since([Values] bool personSetsIt) {
            using var rig = await StepRig.MakeAsync();
            using var step = new HeldGoTo(rig);
            await rig.StartAsync();
            await step.HeldAsync();
            if (personSetsIt) {
                await rig.Mount.Service.SetTrackingAsync(true, CancellationToken.None);
            }

            var stop = rig.Step.StopAsync();
            await Task.Delay(200);
            step.Go();
            await stop.WaitAsync(TimeSpan.FromSeconds(20));
            await Task.Delay(300); // the tracking write comes after the step's end

            Assert.That((rig.Mount.Fake.Slews, rig.Mount.Fake.TrackingOn), Is.EqualTo((0, personSetsIt)));
        }

        // Only a move since then needs the tracking, not one that ended before.
        [Test]
        public async Task A_goto_that_is_taken_back_turns_tracking_off_again_after_an_earlier_move([Values] bool earlierGotNoAnswer) {
            using var rig = await StepRig.MakeAsync();
            if (earlierGotNoAnswer) {
                rig.Mount.Fake.OnSlew = (_, _) => throw Lost(behindTheBridge: false);
            }
            var earlier = rig.GoToAsync(MoveAsker.Session);
            await rig.Mount.SlewedAsync();
            rig.Mount.Fake.IsSlewing = false; // it arrives
            await ((Task)earlier).WaitAsync(TimeSpan.FromSeconds(20)).ConfigureAwait(ConfigureAwaitOptions.SuppressThrowing);
            using var step = new HeldGoTo(rig);
            await rig.StartAsync();
            await step.HeldAsync();

            var stop = rig.Step.StopAsync();
            await Task.Delay(200);
            step.Go();
            await stop.WaitAsync(TimeSpan.FromSeconds(20));
            await Task.Delay(300); // the tracking write comes after the step's end

            Assert.That((rig.Mount.Fake.Slews, rig.Mount.Fake.TrackingOn), Is.EqualTo((1, false)));
        }

        [Test]
        public async Task A_goto_that_is_taken_back_before_it_turned_tracking_on_does_not_touch_it() {
            using var rig = await StepRig.MakeAsync();
            using var stopped = new ManualResetEventSlim();
            using var held = new ManualResetEventSlim();
            var writes = 0;
            await rig.Mount.Service.MoveAxisAsync(0, 1.0, null, CancellationToken.None); // the direction pad: the GoTo ends it first
            rig.Mount.Fake.TrackingOn = false;
            rig.Mount.Fake.OnTrackingWrite = _ => Interlocked.Increment(ref writes);
            rig.Mount.Fake.OnMoveAxis = (_, rate) => {
                if (rate == 0) {
                    held.Set();
                    stopped.Wait(TimeSpan.FromSeconds(20));
                }
            };
            await rig.StartAsync();
            await FakeMountRig.WaitForAsync(() => held.IsSet, "the motor's stop");

            var stop = rig.Step.StopAsync();
            await Task.Delay(200);
            stopped.Set();
            await stop.WaitAsync(TimeSpan.FromSeconds(20));

            Assert.That((rig.Mount.Fake.Slews, writes), Is.EqualTo((0, 0)));
        }

        // A park must not wait for a driver that holds the step's GoTo: the ladder takes the mount, whoever's slew it makes.
        [Test]
        public async Task A_ladder_does_not_wait_for_the_answer_to_the_steps_goto([Values] bool personStopsFirst) {
            using var rig = await StepRig.MakeAsync();
            using var answer = new ManualResetEventSlim();
            rig.Mount.Fake.OnSlew = (_, _) => {
                rig.Mount.Fake.IsSlewing = true;
                answer.Wait(TimeSpan.FromSeconds(20));
            };
            await rig.StartAsync();
            await rig.Mount.SlewedAsync();
            if (personStopsFirst) {
                _ = rig.Step.StopAsync(); // it waits
            }

            var stops = await new RigOccupancy().RegisterGuidingStep(() => rig.Step)
                .StopAsync(RigHolding.Mount, MountStopReasons.SafetyPark, TimeSpan.FromSeconds(5));

            Assert.That((stops[0].Stopped, rig.Mount.Fake.Aborts), Is.EqualTo((true, 1)), "before the answer");
            answer.Set();
            await FakeMountRig.WaitForAsync(() => rig.Mount.Fake.Aborts == 2, "the second stop, behind the GoTo that the first one may have missed");
        }
    }
}
