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
using OpenAstroAra.Core.Model.Equipment;
using OpenAstroAra.Core.Utility;
using OpenAstroAra.Equipment.Equipment.MyFilterWheel;
using OpenAstroAra.Equipment.Interfaces.Mediator;
using OpenAstroAra.Profile.Interfaces;
using OpenAstroAra.Sequencer.Conditions;
using OpenAstroAra.Sequencer.Container;
using OpenAstroAra.Sequencer.Interfaces;
using OpenAstroAra.Sequencer.SequenceItem;
using OpenAstroAra.Sequencer.Trigger;
using OpenAstroAra.Sequencer.Trigger.Autofocus;
using OpenAstroAra.Server.Services;
using System;
using System.Collections.Generic;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Test {

    /// <summary>
    /// An autofocus a trigger owes must outlive the block that holds the trigger: an outer loop starts that
    /// block again for every pass. Run through the real sequencer and its sequential strategy.
    /// </summary>
    [TestFixture]
    public class OwedAutofocusAcrossBlocksTest {

        private readonly List<string> _log = [];
        private readonly AutofocusConditionGateTestHistory _history = new();
        private readonly FakeGate _gate = new();
        private string _filter = "L";

        [SetUp]
        public void SetUp() {
            _log.Clear();
            _history.Afs.Clear();
            _gate.Reason = null;
            _filter = "L";
        }

        private sealed class FakeGate : IAutofocusConditionGate {
            public string? Reason { get; set; }
            public string? DeferralReason() => Reason;
        }

        private sealed class Step(Action run) : SequenceItem {
            public override Task Execute(IProgress<ApplicationStatus> progress, CancellationToken token) {
                run();
                return Task.CompletedTask;
            }
            public override object Clone() => new Step(run);
        }

        private sealed class LightFrame(Action run) : SequenceItem, IExposureItem {
            public double ExposureTime { get; set; } = 60;
            public int Gain { get; set; }
            public int Offset { get; set; }
            public string ImageType { get; set; } = "LIGHT";
            public BinningMode Binning { get; set; } = null!;
            public override Task Execute(IProgress<ApplicationStatus> progress, CancellationToken token) {
                run();
                return Task.CompletedTask;
            }
            public override object Clone() => new LightFrame(run);
        }

        private Step Does(string name, Action? also = null) => new(() => { _log.Add(name); also?.Invoke(); });
        private LightFrame Light() => new(() => _log.Add("L"));
        private Step Focus() => Does("AF", () => _history.Afs.Add(new AutofocusHistoryEntry(0, DateTimeOffset.UtcNow.AddSeconds(_history.Afs.Count), 5.0, _filter)));

        /// <summary>An outer loop around one block that holds the trigger and the steps.</summary>
        private SequenceRootContainer Plan(SequenceTrigger trigger, int passes, params ISequenceItem[] steps) {
            var block = new SequentialContainer();
            trigger.TriggerRunner.Add(Focus());
            block.Add(trigger);
            foreach (var step in steps) {
                block.Add(step);
            }
            var outer = new SequentialContainer();
            outer.Add(new LoopCondition { Iterations = passes });
            outer.Add(block);
            var root = new SequenceRootContainer();
            root.Add(outer);
            return root;
        }

        private async Task<string> Run(SequenceRootContainer root) {
            _log.Clear();
            await new OpenAstroAra.Sequencer.Sequencer(root).Start(new Progress<ApplicationStatus>(), skipIssuePrompt: true, CancellationToken.None);
            return string.Join(" ", _log);
        }

        /// <summary>As a plan gets it: a clone of the factory's own trigger.</summary>
        private AutofocusAfterExposures Every(int frames) {
            var factory = HeadlessSequencerFactory.WithDefaults(imageHistory: _history, autofocusConditionGate: _gate);
            var trigger = (AutofocusAfterExposures)factory.GetTrigger<AutofocusAfterExposures>()!.Clone();
            trigger.AfterExposures = frames;
            return trigger;
        }

        [Test]
        public async Task An_owed_autofocus_survives_the_restart_of_its_block() {
            var plan = Plan(Every(2), passes: 3, Light(), Light(), Does("dither"));
            Assert.That(await Run(plan), Is.EqualTo("L L dither AF L L dither AF L L dither"));
        }

        [Test]
        public async Task A_new_run_does_not_start_with_the_autofocus_the_last_run_owed() {
            var plan = Plan(Every(2), passes: 1, Light(), Light(), Does("dither"));
            Assert.That(await Run(plan), Is.EqualTo("L L dither"));
            plan.ResetAll();
            Assert.That(await Run(plan), Is.EqualTo("L L dither"));
        }

        [Test]
        public async Task An_autofocus_the_plan_ran_itself_pays_the_owed_one() {
            var plan = Plan(Every(2), passes: 3, Light(), Light(), Focus());
            Assert.That(await Run(plan), Is.EqualTo("L L AF L L AF L L AF"));
        }

        [Test]
        public async Task The_count_starts_again_at_the_autofocus_that_paid_the_owed_one() {
            // Owed after frame 2, but parked until the plan's own focus after frame 3.
            _gate.Reason = "the mount is parked";
            var plan = Plan(Every(2), passes: 1,
                Light(), Light(), Light(), Does("unpark", () => _gate.Reason = null), Focus(), Light(), Light(), Light());
            Assert.That(await Run(plan), Is.EqualTo("L L L unpark AF L L AF L"));
        }

        [Test]
        public async Task An_autofocus_owed_on_a_parked_mount_is_run_in_the_next_pass() {
            // Parked for the last light frame of the first pass, unparked in the second.
            var pass = 0;
            var plan = Plan(Every(2), passes: 2,
                Does("unpark", () => _gate.Reason = ++pass == 1 ? "the mount is parked" : null), Light(), Light(), Light());
            Assert.That(await Run(plan), Is.EqualTo("unpark L L L unpark AF L L AF L"));
        }

        /// <summary>The profile names a focus filter, so the trigger keeps its own record of the filter it focused for.</summary>
        private AutofocusAfterFilterChange OnFilterChange() {
            var wheel = new Mock<IFilterWheelMediator>();
            wheel.Setup(w => w.GetInfo()).Returns(() => new FilterWheelInfo { Connected = true, SelectedFilter = new FilterInfo(_filter, 0, 0) });
            var profile = new Mock<IProfileService>();
            profile.Setup(p => p.ActiveProfile.FilterWheelSettings.FilterWheelFilters)
                .Returns(new ObserveAllCollection<FilterInfo> { new("L", 0, 0) { AutoFocusFilter = true } });
            return new AutofocusAfterFilterChange(wheel.Object, _history, profile.Object, _gate);
        }

        [Test]
        public async Task A_filter_change_owed_on_a_parked_mount_is_focused_in_the_next_pass() {
            var pass = 0;
            var plan = Plan(OnFilterChange(), passes: 3,
                Does("Ha", () => { _filter = "Ha"; _gate.Reason = ++pass == 1 ? "the mount is parked" : null; }), Light());
            Assert.That(await Run(plan), Is.EqualTo("Ha L Ha AF L Ha L"));
        }

        [Test]
        public async Task A_new_run_does_not_start_with_the_filter_change_the_last_run_owed() {
            // Run 1 moves from L to Ha while parked. Run 2 starts its block on OIII and stays there.
            string before = "L", inside = "Ha";
            var plan = Plan(OnFilterChange(), passes: 1, Does("wheel", () => _filter = inside), Light());
            plan.InsertIntoSequenceBlocks(0, Does("wheel", () => _filter = before));
            _gate.Reason = "the mount is parked";
            Assert.That(await Run(plan), Is.EqualTo("wheel wheel L"));
            _gate.Reason = null;
            before = inside = "OIII";
            plan.ResetAll();
            Assert.That(await Run(plan), Is.EqualTo("wheel wheel L"));
        }

        [Test]
        public async Task An_autofocus_the_plan_ran_itself_pays_the_owed_filter_change() {
            var pass = 0;
            var plan = Plan(OnFilterChange(), passes: 2,
                Does("Ha", () => { _filter = "Ha"; _gate.Reason = ++pass == 1 ? "the mount is parked" : null; }), Light(), Focus());
            Assert.That(await Run(plan), Is.EqualTo("Ha L AF Ha L AF"));
        }
    }
}
