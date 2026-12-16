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
using OpenAstroAra.Astrometry;
using OpenAstroAra.Core.Model;
using OpenAstroAra.Equipment.Equipment.MyTelescope;
using OpenAstroAra.Equipment.Interfaces.Mediator;
using OpenAstroAra.Profile.Interfaces;
using OpenAstroAra.Sequencer.Conditions;
using OpenAstroAra.Sequencer.Container;
using OpenAstroAra.Sequencer.SequenceItem;
using OpenAstroAra.Sequencer.Trigger.MeridianFlip;
using System;
using System.Collections.Generic;
using System.Linq;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Test.Sequencer.Trigger.MeridianFlip {

    /// <summary>
    /// #1589 — where a built plan carries its one meridian flip trigger per target, on the real containers,
    /// the real sequential strategy and the real <see cref="MeridianFlipTrigger"/>. The plan is the shape
    /// the client builds (imaging_run_body.dart): a target block that holds the go-to, the guiding start,
    /// an "Imaging" group with every filter loop and the filter change between them, and the flats. The
    /// trigger sits on the group. Stand-ins: the mount (a position and a time to the flip that the test
    /// sets), the flip executor (it records each flip) and the plan's steps (each records that it ran).
    /// </summary>
    [TestFixture]
    public class MeridianFlipTriggerPlacementTest {

        private static readonly IProgress<ApplicationStatus> NoProgress = new Progress<ApplicationStatus>();

        /// <summary>Where the mount was left by whatever it did last: 12 minutes past the meridian, inside
        /// the 5 to 20 minute flip window.</summary>
        private static readonly Coordinates StaleSpot = new(Angle.ByHours(5), Angle.ByDegree(20), Epoch.J2000);

        /// <summary>The plan's target. Each test may move it (the declination matters to the flip memory).</summary>
        private Coordinates Target = null!;

        /// <summary>A second target, for the plans that have two.</summary>
        private static readonly Coordinates OtherTarget = new(Angle.ByHours(9.3), Angle.ByDegree(-12), Epoch.J2000);

        private static Coordinates At(double decDeg) => new(Angle.ByHours(9), Angle.ByDegree(decDeg), Epoch.J2000);

        private const double InsideTheWindowHours = 0.2;
        private const double HoursBeforeTheFlip = 3;

        private Mock<IProfileService> profile = null!;
        private Mock<IMeridianFlipSettings> settings = null!;
        private Mock<ITelescopeMediator> telescope = null!;
        private Mock<IMeridianFlipExecutor> executor = null!;
        private List<string> night = null!;
        private Coordinates mountAt = null!;
        private double timeToFlipHours;

        [SetUp]
        public void Setup() {
            night = new List<string>();
            Target = At(40);
            settings = new Mock<IMeridianFlipSettings>();
            settings.SetupGet(m => m.AutoFlip).Returns(true);
            settings.SetupGet(m => m.UseSideOfPier).Returns(false);
            settings.SetupGet(m => m.MinutesAfterMeridian).Returns(5);
            settings.SetupGet(m => m.MaxMinutesAfterMeridian).Returns(20);
            profile = new Mock<IProfileService>();
            profile.SetupGet(m => m.ActiveProfile.MeridianFlipSettings).Returns(settings.Object);
            telescope = new Mock<ITelescopeMediator>();
            telescope.Setup(t => t.GetInfo()).Returns(() => new TelescopeInfo {
                Connected = true, TrackingEnabled = true, TimeToMeridianFlip = timeToFlipHours, Coordinates = mountAt,
            });
            telescope.Setup(t => t.GetCurrentPosition()).Returns(() => mountAt);
            executor = new Mock<IMeridianFlipExecutor>();
            executor
                .Setup(x => x.MeridianFlip(It.IsAny<Coordinates>(), It.IsAny<TimeSpan>(), It.IsAny<IProgress<ApplicationStatus>>(), It.IsAny<CancellationToken>()))
                .Returns((Coordinates target, TimeSpan _, IProgress<ApplicationStatus> _, CancellationToken _) => {
                    night.Add(ReferenceEquals(target, Target) ? "flip at the target"
                        : ReferenceEquals(target, OtherTarget) ? "flip at the other target" : "flip at the stale spot");
                    return Task.FromResult(true);
                });
        }

        private MeridianFlipTrigger NewTrigger() => new(profile.Object, telescope.Object, executor.Object);

        /// <summary>One step of the plan: on record when it runs.</summary>
        private sealed class Step : SequenceItem {
            private readonly Action _run;
            public Step(string name, List<string> night, Action? then = null) {
                Name = name;
                _run = () => { night.Add(name); then?.Invoke(); };
            }
            public override Task Execute(IProgress<ApplicationStatus> progress, CancellationToken token) {
                _run();
                return Task.CompletedTask;
            }
            public override object Clone() => throw new NotSupportedException();
        }

        private SequentialContainer FilterLoop(string filter, int frames, Action? afterEachFrame = null) {
            var loop = new SequentialContainer { Name = $"{filter} Imaging" };
            loop.Add(new LoopCondition { Iterations = frames });
            loop.Add(new Step($"{filter} frame", night, afterEachFrame));
            return loop;
        }

        private enum TriggerOn { TheImagingGroup, TheTargetBlock, EachFilterLoop }

        /// <summary>The target block as the client builds it for two filters, alone in a run. The go-to
        /// moves the mount to <see cref="Target"/> and sets how long it has there until its flip.</summary>
        private SequentialContainer TargetBlock(TriggerOn place, double hoursToFlipAtTheTarget, Action? afterEachLFrame = null) {
            var block = Block(place, () => Target, hoursToFlipAtTheTarget, afterEachLFrame);
            block.AttachNewParent(new SequenceRootContainer());
            return block;
        }

        /// <summary>A run of several target blocks, in order.</summary>
        private static SequenceRootContainer Run(params SequentialContainer[] blocks) {
            var run = new SequenceRootContainer();
            foreach (var block in blocks) {
                run.Add(block);
            }
            return run;
        }

        private SequentialContainer Block(TriggerOn place, Func<Coordinates> target, double hoursToFlipAtTheTarget, Action? afterEachLFrame = null) {
            var block = new SequentialContainer { Name = "M 81" };
            block.Add(new LoopCondition { Iterations = 1 });
            block.Add(new Step("go-to", night, () => { mountAt = target(); timeToFlipHours = hoursToFlipAtTheTarget; }));
            block.Add(new Step("switch to L", night));
            block.Add(new Step("start guiding", night));
            block.Add(new Step("autofocus", night));
            var l = FilterLoop("L", 2, afterEachLFrame);
            var r = FilterLoop("R", 2);
            if (place == TriggerOn.EachFilterLoop) {
                // A run built before the group: every filter loop in the block, each with its own trigger.
                l.Add(NewTrigger());
                r.Add(NewTrigger());
                block.Add(l);
                block.Add(new Step("switch to R", night));
                block.Add(r);
            } else {
                var group = new SequentialContainer { Name = "Imaging" };
                group.Add(new LoopCondition { Iterations = 1 });
                group.Add(l);
                group.Add(new Step("switch to R", night));
                group.Add(r);
                (place == TriggerOn.TheImagingGroup ? group : block).Add(NewTrigger());
                block.Add(group);
            }
            block.Add(new Step("flats", night));
            return block;
        }

        private static readonly string[] PlanWithNoFlip = [
            "go-to", "switch to L", "start guiding", "autofocus", "L frame", "L frame", "switch to R", "R frame", "R frame", "flats",
        ];

        private static readonly string[] PlanWithOneFlipBeforeTheFirstFrame = [
            "go-to", "switch to L", "start guiding", "autofocus",
            "flip at the target", "L frame", "L frame", "switch to R", "R frame", "R frame", "flats",
        ];

        private static readonly string[] PlanWithOneFlipAtTheFilterChange = [
            "go-to", "switch to L", "start guiding", "autofocus",
            "L frame", "L frame", "flip at the target", "switch to R", "R frame", "R frame", "flats",
        ];

        private static readonly string[] PlanWithOneFlipAtTheOtherTarget = [
            "go-to", "switch to L", "start guiding", "autofocus",
            "flip at the other target", "L frame", "L frame", "switch to R", "R frame", "R frame", "flats",
        ];

        [Test]
        public async Task A_flip_trigger_on_the_imaging_group_is_not_asked_before_the_targets_go_to() {
            // The mount was left tracking somewhere else, past the meridian and inside the flip window. The
            // target itself is hours from its flip.
            mountAt = StaleSpot;
            timeToFlipHours = InsideTheWindowHours;
            Assert.That(NewTrigger().ShouldTrigger(null, new Step("go-to", new List<string>())), Is.True,
                "control: a trigger asked here, before the go-to, says flip");

            await TargetBlock(TriggerOn.TheImagingGroup, HoursBeforeTheFlip).Execute(NoProgress, CancellationToken.None);

            Assert.That(night, Is.EqualTo(PlanWithNoFlip), "no flip at the stale spot, and none at the target");

            // The same plan with the trigger on the block that holds the go-to: asked before it, it flips
            // the mount where it was left. This is why the trigger is not on the block.
            night.Clear();
            mountAt = StaleSpot;
            timeToFlipHours = InsideTheWindowHours;
            await TargetBlock(TriggerOn.TheTargetBlock, HoursBeforeTheFlip).Execute(NoProgress, CancellationToken.None);
            Assert.That(night[0], Is.EqualTo("flip at the stale spot"), "control: on the block it fires before the first go-to");
        }

        // Dec 12.0: the cosine of the distance between two equal positions rounds to a hair above 1 there,
        // and before the clamp in Coordinates' subtraction the distance was NaN and the flip was forgotten.
        [TestCase(40.0)]
        [TestCase(12.0)]
        [TestCase(-35.3)]
        [TestCase(0.0)]
        [TestCase(89.9)]
        public async Task With_side_of_pier_off_one_trigger_on_the_imaging_group_flips_once_and_the_second_filter_does_not_flip_again(double targetDecDeg) {
            // Side of pier off: nothing the mount reports says it has flipped, so the flip window stays
            // open for the whole plan. Only the trigger's own memory of its flip stops a second one. The
            // mount reports the very position the flip was recorded at, as a mount that echoes its GoTo does.
            Target = At(targetDecDeg);
            mountAt = Target;
            timeToFlipHours = InsideTheWindowHours;

            await TargetBlock(TriggerOn.TheImagingGroup, InsideTheWindowHours).Execute(NoProgress, CancellationToken.None);

            Assert.That(night, Is.EqualTo(PlanWithOneFlipBeforeTheFirstFrame),
                "one flip, before the first frame; not at the filter change and not before the second filter's frames");

            // A run built with one trigger per filter loop: the second loop's trigger knows nothing of the
            // first one's flip.
            night.Clear();
            await TargetBlock(TriggerOn.EachFilterLoop, InsideTheWindowHours).Execute(NoProgress, CancellationToken.None);
            Assert.That(night.FindAll(x => x == "flip at the target"), Has.Count.EqualTo(2),
                "control: one trigger per filter loop runs the flip routine once per filter");
        }

        [Test]
        public async Task With_side_of_pier_off_a_flip_that_comes_due_at_the_filter_change_runs_before_the_change() {
            // The target is hours from its flip until the last L frame ends inside the flip window. The
            // group's trigger is asked before the filter change, so the flip (its re-center and any
            // refocus) runs through the filter that just finished, and R starts on the flipped side.
            mountAt = Target;
            timeToFlipHours = HoursBeforeTheFlip;
            var lFrames = 0;

            await TargetBlock(TriggerOn.TheImagingGroup, HoursBeforeTheFlip, afterEachLFrame: () => {
                if (++lFrames == 2) {
                    timeToFlipHours = InsideTheWindowHours;
                }
            }).Execute(NoProgress, CancellationToken.None);

            Assert.That(night, Is.EqualTo(PlanWithOneFlipAtTheFilterChange),
                "one flip, after the last L frame and before the switch to R; none before the R frames");
        }

        [Test]
        public async Task With_side_of_pier_off_a_second_block_for_the_same_target_inside_the_window_flips_once_more_and_the_plan_runs_on() {
            // The same target queued twice. The second block has a trigger of its own that made no flip,
            // and nothing the mount reports says it has flipped: the flip routine runs once more, in the
            // second block, after its go-to. The cost the design accepts with the daemon's own memory gone.
            mountAt = Target;
            timeToFlipHours = InsideTheWindowHours;
            var run = Run(
                Block(TriggerOn.TheImagingGroup, () => Target, InsideTheWindowHours),
                Block(TriggerOn.TheImagingGroup, () => Target, InsideTheWindowHours));

            await run.Execute(NoProgress, CancellationToken.None);

            Assert.That(night, Is.EqualTo(PlanWithOneFlipBeforeTheFirstFrame.Concat(PlanWithOneFlipBeforeTheFirstFrame)),
                "each block ran whole, with one flip routine each, after its own go-to; the plan ran to its last flats");
        }

        [Test]
        public async Task With_side_of_pier_off_two_targets_each_flip_once_at_their_own_position() {
            // Two targets, each block with its own trigger. The first one's flip says nothing about the
            // second target, and the second trigger is not asked until its own go-to has run.
            mountAt = Target;
            timeToFlipHours = InsideTheWindowHours;
            var run = Run(
                Block(TriggerOn.TheImagingGroup, () => Target, InsideTheWindowHours),
                Block(TriggerOn.TheImagingGroup, () => OtherTarget, InsideTheWindowHours));

            await run.Execute(NoProgress, CancellationToken.None);

            Assert.That(night, Is.EqualTo(PlanWithOneFlipBeforeTheFirstFrame.Concat(PlanWithOneFlipAtTheOtherTarget)),
                "one flip per target, each at its own target and after its own go-to");
        }

        [Test]
        public async Task With_side_of_pier_on_a_trigger_per_filter_loop_does_not_flip_again_once_the_mount_reports_the_flipped_side() {
            // A run built before the group, on a mount whose pier side can be trusted: unchanged.
            settings.SetupGet(m => m.UseSideOfPier).Returns(true);
            mountAt = Target;
            timeToFlipHours = InsideTheWindowHours;
            var flipped = false;
            telescope.Setup(t => t.GetInfo()).Returns(() => new TelescopeInfo {
                Connected = true, TrackingEnabled = true, Coordinates = mountAt,
                // A mount that has flipped reports the next flip 12 h away, on the side the target is due on.
                TimeToMeridianFlip = flipped ? 12 : timeToFlipHours,
                SiderealTime = 9.2,
                SideOfPier = flipped
                    ? OpenAstroAra.Astrometry.MeridianFlip.ExpectedPierSide(Target, Angle.ByHours(9.2))
                    : OpenAstroAra.Core.Enums.PierSide.pierUnknown,
            });
            executor
                .Setup(x => x.MeridianFlip(It.IsAny<Coordinates>(), It.IsAny<TimeSpan>(), It.IsAny<IProgress<ApplicationStatus>>(), It.IsAny<CancellationToken>()))
                .Returns(() => { night.Add("flip at the target"); flipped = true; return Task.FromResult(true); });

            await TargetBlock(TriggerOn.EachFilterLoop, InsideTheWindowHours).Execute(NoProgress, CancellationToken.None);

            Assert.That(night.FindAll(x => x == "flip at the target"), Has.Count.EqualTo(1));
            Assert.That(night[^1], Is.EqualTo("flats"), "the plan ran to its end");
        }
    }
}
