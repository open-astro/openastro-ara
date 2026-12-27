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
using OpenAstroAra.Equipment.Equipment.MyFocuser;
using OpenAstroAra.Equipment.Equipment.MyTelescope;
using OpenAstroAra.Equipment.Interfaces.Mediator;
using OpenAstroAra.Sequencer.Container;
using OpenAstroAra.Sequencer.SequenceItem;
using OpenAstroAra.Sequencer.SequenceItem.Autofocus;
using OpenAstroAra.Sequencer.Trigger.Autofocus;
using OpenAstroAra.Sequencer.Utility;
using OpenAstroAra.Server.Services;
using System;
using System.Collections.Generic;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Test {

    /// <summary>#1892: a failed autofocus sweep is retried, then parks the run awaiting the user
    /// (the Start Guiding pattern) instead of letting the plan image on out of focus.</summary>
    [TestFixture]
    public class RunAutofocusRetryTest {
        private static readonly IProgress<ApplicationStatus> NoProgress = new Progress<ApplicationStatus>();

        private sealed class SyncProgress(Action<ApplicationStatus> report) : IProgress<ApplicationStatus> {
            public void Report(ApplicationStatus value) => report(value);
        }

        /// <summary>Answers the scripted results in order, then succeeds; counts the sweeps.</summary>
        private sealed class ScriptedAutofocus(AutofocusFailure? failure, params bool[] results) : IAutofocusExecutor {
            private readonly Queue<bool> _results = new(results);
            public int Calls;
            public Action? OnCall;
            public AutofocusFailure? LastFailure { get; private set; }
            public FocusPlace? CurrentFocus { get; set; } = new(55109, "L");

            public Task<bool> RunAutofocusAsync(IProgress<ApplicationStatus> progress, CancellationToken token) {
                Calls++;
                OnCall?.Invoke();
                var ok = _results.Count == 0 || _results.Dequeue();
                LastFailure = ok ? null : failure;
                return Task.FromResult(ok);
            }
        }

        private static IFocuserMediator Focuser() {
            var focuser = new Mock<IFocuserMediator>();
            focuser.Setup(f => f.GetInfo()).Returns(new FocuserInfo { Connected = true });
            return focuser.Object;
        }

        private static (RunAutofocus Item, PauseGate Gate) Rig(IAutofocusExecutor executor) {
            var gate = new PauseGate();
            var root = new SequenceRootContainer { PauseGate = gate };
            var item = new RunAutofocus(executor);
            item.AttachNewParent(root);
            return (item, gate);
        }

        private static async Task<bool> PauseRequested(PauseGate gate) {
            for (var i = 0; i < 100 && !gate.IsPauseRequested; i++) {
                await Task.Delay(20);
            }
            return gate.IsPauseRequested;
        }

        [TestCase(1, 55109, "L", true, TestName = "Focused_on_Resume_a_minute_ago_the_step_is_skipped")]
        [TestCase(16, 55109, "L", false, TestName = "Focused_on_Resume_more_than_15_minutes_ago_the_step_runs")]
        [TestCase(-5, 55109, "L", false, TestName = "Focused_on_Resume_by_a_clock_that_was_set_back_since_the_step_runs")]
        [TestCase(1, 55000, "L", false, TestName = "Focused_on_Resume_but_the_focuser_was_moved_since_the_step_runs")]
        [TestCase(1, 55109, "Ha", false, TestName = "Focused_on_Resume_but_the_filter_was_changed_since_the_step_runs")]
        public async Task A_focus_from_Resume_stands_in_for_the_step_once_and_only_while_it_holds(int minutesAgo, int position, string filter, bool skipped) {
            var af = new ScriptedAutofocus(null);
            var (item, _) = Rig(af);
            item.FocusedByResume = new ResumeFocus(DateTimeOffset.UtcNow.AddMinutes(-minutesAgo), new FocusPlace(position, filter));

            await item.Execute(NoProgress, CancellationToken.None);
            Assert.That(af.Calls, Is.EqualTo(skipped ? 0 : 1));

            // The next pass of a loop focuses as usual.
            await item.Execute(NoProgress, CancellationToken.None);
            Assert.That(af.Calls, Is.EqualTo(skipped ? 1 : 2), "used once");
        }

        [Test]
        public async Task A_focuser_that_cannot_be_read_lets_the_step_run() {
            var af = new ScriptedAutofocus(null) { CurrentFocus = null };
            var (item, _) = Rig(af);
            item.FocusedByResume = new ResumeFocus(DateTimeOffset.UtcNow, new FocusPlace(55109, "L"));

            await item.Execute(NoProgress, CancellationToken.None);

            Assert.That(af.Calls, Is.EqualTo(1));
        }

        [TestCase(true, true, 0, TestName = "A_plan_step_on_a_parked_mount_is_skipped")]
        [TestCase(true, false, 1, TestName = "A_plan_step_on_an_unparked_mount_focuses")]
        [TestCase(false, true, 1, TestName = "A_plan_step_with_the_mount_not_connected_focuses")]
        public async Task A_plan_step_focuses_unless_the_mount_is_parked(bool connected, bool parked, int sweeps) {
            var mount = new Mock<ITelescopeMediator>();
            mount.Setup(m => m.GetInfo()).Returns(new TelescopeInfo { Connected = connected, AtPark = parked });
            var af = new ScriptedAutofocus(null);
            // As a plan gets it: a clone of the factory's prototype.
            var factory = HeadlessSequencerFactory.WithDefaults(telescopeMediator: mount.Object, autofocusExecutor: af);
            var item = (RunAutofocus)factory.GetItem<RunAutofocus>()!.Clone();
            string? status = null;

            await item.Execute(new SyncProgress(s => status = s.Status), CancellationToken.None);

            Assert.That(af.Calls, Is.EqualTo(sweeps));
            Assert.That(status, sweeps == 0 ? Is.EqualTo("Autofocus skipped: the mount is parked") : Is.Null);
        }

        [Test]
        public async Task A_sweep_that_fails_once_is_retried_and_the_run_carries_on_focused() {
            var af = new ScriptedAutofocus(new AutofocusFailure("curve fit unusable"), false, true);
            var (item, gate) = Rig(af);

            await item.Execute(NoProgress, CancellationToken.None).WaitAsync(TimeSpan.FromSeconds(5));

            Assert.That(af.Calls, Is.EqualTo(2));
            Assert.That(gate.IsPauseRequested, Is.False);
        }

        [Test]
        public async Task Three_failed_sweeps_park_the_run_for_the_user_instead_of_imaging_out_of_focus() {
            var af = new ScriptedAutofocus(new AutofocusFailure("curve fit unusable"), false, false, false, true);
            var (item, gate) = Rig(af);
            string? status = null;

            var execute = item.Execute(new SyncProgress(s => status = s.Status), CancellationToken.None);
            Assert.That(await PauseRequested(gate), Is.True);
            Assert.That(execute.IsCompleted, Is.False, "parked, not failed and not carrying on");
            Assert.That(gate.PendingKind, Is.EqualTo(PauseKind.AwaitingUser));
            Assert.That(af.Calls, Is.EqualTo(3));
            Assert.That(status, Does.Contain("curve fit unusable"));

            gate.Resume();
            await execute.WaitAsync(TimeSpan.FromSeconds(5));
            Assert.That(af.Calls, Is.EqualTo(4), "Resume tried again");
        }

        [Test]
        public async Task Outside_a_run_three_failed_sweeps_still_throw() {
            var af = new ScriptedAutofocus(new AutofocusFailure("curve fit unusable"), false, false, false);
            var item = new RunAutofocus(af);

            await Assert.ThatAsync(() => item.Execute(NoProgress, CancellationToken.None), Throws.TypeOf<SequenceEntityFailedException>());
            Assert.That(af.Calls, Is.EqualTo(3));
        }

        [Test]
        public async Task A_curve_minimum_at_the_focuser_limit_says_to_rezero_or_move_the_focuser_out() {
            var af = new ScriptedAutofocus(new AutofocusFailure("curve fit unusable (inRange=False)", AtFocuserLimit: true), false, false, false, true);
            var (item, gate) = Rig(af);
            string? status = null;

            var execute = item.Execute(new SyncProgress(s => status = s.Status), CancellationToken.None);
            Assert.That(await PauseRequested(gate), Is.True);
            Assert.That(status, Does.Contain("re-zero the focuser or move it out"));

            gate.Resume();
            await execute.WaitAsync(TimeSpan.FromSeconds(5));
        }

        [TestCase("focus is outside the range that was searched (1897 to 2037) — move the focuser until the stars look like small dots, then run autofocus again", false,
            "Autofocus failed 3 times (focus is outside the range that was searched (1897 to 2037) — move the focuser until the stars look like small dots). Then press Resume to try again.")]
        [TestCase("focus is beyond the end of the travel — re-zero the focuser", true,
            "Autofocus failed 3 times (focus is beyond the end of the travel — re-zero the focuser). Then press Resume to try again.")]
        public async Task A_reason_that_says_what_to_do_gets_no_second_advice(string reason, bool atLimit, string expected) {
            var af = new ScriptedAutofocus(new AutofocusFailure(reason, atLimit), false, false, false, true);
            var (item, gate) = Rig(af);
            string? status = null;

            var execute = item.Execute(new SyncProgress(s => status = s.Status), CancellationToken.None);
            Assert.That(await PauseRequested(gate), Is.True);
            Assert.That(status, Is.EqualTo(expected));

            gate.Resume();
            await execute.WaitAsync(TimeSpan.FromSeconds(5));
        }

        [Test]
        public async Task A_failure_away_from_the_limit_does_not_blame_the_focuser_travel() {
            var af = new ScriptedAutofocus(new AutofocusFailure("only 2 of 9 probes had stars"), false, false, false, true);
            var (item, gate) = Rig(af);
            string? status = null;

            var execute = item.Execute(new SyncProgress(s => status = s.Status), CancellationToken.None);
            Assert.That(await PauseRequested(gate), Is.True);
            Assert.That(status, Does.Not.Contain("re-zero"));

            gate.Resume();
            await execute.WaitAsync(TimeSpan.FromSeconds(5));
        }

        [Test]
        public async Task A_cancelled_token_is_not_retried_and_does_not_pause() {
            using var cts = new CancellationTokenSource();
            var af = new ScriptedAutofocus(null, false) { OnCall = cts.Cancel };
            var (item, gate) = Rig(af);

            await Assert.ThatAsync(() => item.Execute(NoProgress, cts.Token), Throws.InstanceOf<OperationCanceledException>());
            Assert.That(af.Calls, Is.EqualTo(1));
            Assert.That(gate.IsPauseRequested, Is.False);
        }

        [Test]
        public async Task A_sweep_the_user_cancelled_is_not_retried_and_does_not_pause() {
            var af = new ScriptedAutofocus(new AutofocusFailure("cancelled", Cancelled: true), false);
            var (item, gate) = Rig(af);

            await Assert.ThatAsync(() => item.Execute(NoProgress, CancellationToken.None), Throws.TypeOf<SequenceEntityFailedException>());
            Assert.That(af.Calls, Is.EqualTo(1));
            Assert.That(gate.IsPauseRequested, Is.False);
        }

        [Test]
        public async Task An_autofocus_fired_by_the_after_exposures_trigger_parks_the_run_too() {
            var af = new ScriptedAutofocus(new AutofocusFailure("curve fit unusable"), false, false, false, true);
            var gate = new PauseGate();
            var root = new SequenceRootContainer { PauseGate = gate };
            var trigger = new AutofocusAfterExposures { AfterExposures = 1 };
            trigger.TriggerRunner.Add(new RunAutofocus(af));
            trigger.AttachNewParent(root);

            var run = trigger.Run(root, NoProgress, CancellationToken.None);
            Assert.That(await PauseRequested(gate), Is.True, "the RunAutofocus inside the trigger must reach the root's pause gate");
            Assert.That(run.IsCompleted, Is.False);

            gate.Resume();
            await run.WaitAsync(TimeSpan.FromSeconds(5));
            Assert.That(af.Calls, Is.EqualTo(4));
        }

        [Test]
        public async Task An_autofocus_fired_by_the_temperature_trigger_parks_the_run_too() {
            var af = new ScriptedAutofocus(new AutofocusFailure("curve fit unusable"), false, false, false, true);
            var gate = new PauseGate();
            var root = new SequenceRootContainer { PauseGate = gate };
            var trigger = new AutofocusAfterTemperatureChangeTrigger(Focuser());
            trigger.TriggerRunner.Add(new RunAutofocus(af));
            trigger.AttachNewParent(root);

            var run = trigger.Run(root, NoProgress, CancellationToken.None);
            Assert.That(await PauseRequested(gate), Is.True);

            gate.Resume();
            await run.WaitAsync(TimeSpan.FromSeconds(5));
            Assert.That(af.Calls, Is.EqualTo(4));
        }
    }
}