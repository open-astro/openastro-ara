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
using OpenAstroAra.Core.Enums;
using OpenAstroAra.Core.Model;
using OpenAstroAra.Equipment.Equipment.MyTelescope;
using OpenAstroAra.Equipment.Interfaces.Mediator;
using OpenAstroAra.Profile.Interfaces;
using OpenAstroAra.Sequencer.Conditions;
using OpenAstroAra.Sequencer.Connections;
using OpenAstroAra.Sequencer.Container;
using OpenAstroAra.Sequencer.SequenceItem;
using OpenAstroAra.Sequencer.SequenceItem.Platesolving;
using OpenAstroAra.Sequencer.SequenceItem.Telescope;
using OpenAstroAra.Sequencer.SequenceItem.Utility;
using OpenAstroAra.Sequencer.Trigger.MeridianFlip;
using System;
using System.Collections.Generic;
using System.Linq;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Test.Sequencer.Trigger.MeridianFlip {

    /// <summary>
    /// #1589 — where a flip goes: the target of the run's own block, in the plans the client builds (a plain
    /// block with the go-to and the horizon condition, the trigger on its "Imaging" group). The numbers are
    /// those of the rig night of 2026-12-15, where every flip went to the mount's own reading instead.
    /// </summary>
    [TestFixture]
    public class MeridianFlipTriggerTargetTest {

        private static Coordinates First => new(Angle.ByDegree(19.8875), Angle.ByDegree(58.290556), Epoch.J2000);   // 01:19:33 +58°17'26"
        private static Coordinates Second => new(Angle.ByDegree(38.175), Angle.ByDegree(61.456944), Epoch.J2000);   // 02:32:42 +61°27'25"
        private static Coordinates MountReads => new(Angle.ByDegree(20.279167), Angle.ByDegree(58.428611), Epoch.JNOW); // 01:21:07 +58°25'43"

        private Mock<IProfileService> profile = null!;
        private Mock<ITelescopeMediator> telescope = null!;
        private Mock<IMeridianFlipExecutor> executor = null!;
        private Coordinates? flippedTo;

        [SetUp]
        public void Setup() {
            flippedTo = null;
            profile = new Mock<IProfileService>();
            profile.SetupGet(p => p.ActiveProfile.MeridianFlipSettings).Returns(Mock.Of<IMeridianFlipSettings>(s => s.AutoFlip == true));
            profile.SetupGet(p => p.ActiveProfile.AstrometrySettings.Latitude).Returns(40);
            profile.SetupGet(p => p.ActiveProfile.AstrometrySettings.Longitude).Returns(0);
            telescope = new Mock<ITelescopeMediator>();
            telescope.Setup(t => t.GetInfo()).Returns(() => new TelescopeInfo { Connected = true, TrackingEnabled = true, TimeToMeridianFlip = 0.2, Coordinates = MountReads });
            telescope.Setup(t => t.GetCurrentPosition()).Returns(() => MountReads);
            executor = new Mock<IMeridianFlipExecutor>();
            executor.Setup(x => x.MeridianFlip(It.IsAny<Coordinates>(), It.IsAny<TimeSpan>(), It.IsAny<IProgress<ApplicationStatus>>(), It.IsAny<CancellationToken>()))
                .Callback<Coordinates, TimeSpan, IProgress<ApplicationStatus>, CancellationToken>((to, _, _, _) => flippedTo = to)
                .ReturnsAsync(true);
        }

        private MeridianFlipTrigger NewTrigger() => new(profile.Object, telescope.Object, executor.Object);

        private SlewScopeToRaDec GoTo(Coordinates to) =>
            new(telescope.Object, Mock.Of<IGuiderRole>()) { Coordinates = new InputCoordinates(to) };

        private AboveHorizonCondition Horizon(Coordinates of) {
            var condition = new AboveHorizonCondition(profile.Object);
            condition.Data.Coordinates = new InputCoordinates(of);
            return condition;
        }

        /// <summary>A target as imaging_run_body.dart builds it: the go-to, the "Imaging" group with the flip
        /// trigger, one filter loop in it, and the horizon condition on the block.</summary>
        private (SequentialContainer Block, SequentialContainer Loop, MeridianFlipTrigger Flip) ClientTarget(Coordinates target, bool horizon = true) {
            var block = new SequentialContainer { Name = "target" };
            block.Add(GoTo(target));
            var imaging = new SequentialContainer { Name = "Imaging" };
            var loop = new SequentialContainer { Name = "L Imaging" };
            loop.Add(new WaitForTimeSpan());
            imaging.Add(loop);
            var flip = NewTrigger();
            imaging.Add(flip);
            block.Add(imaging);
            if (horizon) {
                block.Add(Horizon(target));
            }
            return (block, loop, flip);
        }

        private static SequenceRootContainer Run(params SequentialContainer[] blocks) {
            var root = new SequenceRootContainer();
            foreach (var block in blocks) {
                root.Add(block);
            }
            return root;
        }

        /// <summary>The flip while <paramref name="runningIn"/> runs. The go-tos that the plan has before it ran.</summary>
        private static async Task Flip(MeridianFlipTrigger flip, SequentialContainer runningIn) {
            for (ISequenceContainer at = runningIn; at.Parent is { } around; at = around) {
                await NestedBlocks.RanAsync([.. around.Items.TakeWhile(item => item != at).SelectMany(Moves)]);
            }
            await flip.Execute(runningIn, new Progress<ApplicationStatus>(), CancellationToken.None);
        }

        private static IEnumerable<ISequenceItem> Moves(ISequenceItem item) => item switch {
            { Status: not SequenceEntityStatus.CREATED } or WaitForTimeSpan => [],
            ISequenceContainer block => block.Items.SelectMany(Moves),
            _ => [item],
        };

        private void FlippedTo(Coordinates target) {
            Assert.That(flippedTo, Is.Not.Null, "precondition: the flip was asked for");
            Assert.That(flippedTo!.Epoch, Is.EqualTo(target.Epoch));
            Assert.That(flippedTo.RADegrees, Is.EqualTo(target.RADegrees).Within(0.005));
            Assert.That(flippedTo.Dec, Is.EqualTo(target.Dec).Within(0.001));
        }

        [TestCase(true)]
        [TestCase(false)]
        public async Task A_client_built_target_flips_to_the_plans_target_not_to_the_mounts_own_reading(bool withHorizonCondition) {
            var (block, loop, flip) = ClientTarget(First, withHorizonCondition);
            Run(block);

            await Flip(flip, loop);

            FlippedTo(First);
        }

        [TestCase(true)]
        [TestCase(false)]
        public async Task The_second_target_of_a_plan_flips_to_its_own_coordinates(bool withHorizonCondition) {
            var (first, _, _) = ClientTarget(First, withHorizonCondition);
            var (second, loop, flip) = ClientTarget(Second, withHorizonCondition);
            Run(first, second);

            await Flip(flip, loop);

            FlippedTo(Second);
        }

        [Test]
        public async Task A_framed_target_flips_to_its_center_and_rotate_coordinates() {
            var block = new SequentialContainer { Name = "framed" };
            block.Add(new CenterAndRotate { Coordinates = new InputCoordinates(First) });
            var imaging = new SequentialContainer { Name = "Imaging" };
            imaging.Add(new WaitForTimeSpan());
            var flip = NewTrigger();
            imaging.Add(flip);
            block.Add(imaging);
            Run(block);

            await Flip(flip, imaging);

            FlippedTo(First);
        }

        [Test]
        public async Task In_a_flat_plan_the_go_to_before_the_running_loop_is_the_target_not_the_first_or_the_next_one() {
            var root = new SequenceRootContainer();
            SequentialContainer Loop() {
                var loop = new SequentialContainer { Name = "Imaging" };
                loop.Add(new WaitForTimeSpan());
                return loop;
            }
            var running = Loop();
            var flip = NewTrigger();
            running.Add(flip);
            root.Add(GoTo(First));
            root.Add(Loop());
            root.Add(GoTo(Second));
            root.Add(running);
            root.Add(GoTo(First));

            await Flip(flip, running);

            FlippedTo(Second);
        }

        [Test]
        public async Task Another_blocks_target_is_never_taken() {
            // The running block names no target: the one in the block beside it is not this flip's.
            var (beside, _, _) = ClientTarget(Second);
            var block = new SequentialContainer { Name = "no target" };
            block.Add(new WaitForTimeSpan());
            var flip = NewTrigger();
            block.Add(flip);
            Run(beside, block);

            await Flip(flip, block);

            FlippedTo(MountReads);
        }

        private SequentialContainer Imaging(out MeridianFlipTrigger flip) {
            var imaging = new SequentialContainer { Name = "Imaging" };
            imaging.Add(new WaitForTimeSpan());
            flip = NewTrigger();
            imaging.Add(flip);
            return imaging;
        }

        private SlewScopeToAltAz ToThePanel() => new(profile.Object, telescope.Object, Mock.Of<IGuiderRole>());

        [Test]
        public async Task An_edited_go_to_wins_over_the_horizon_condition_that_kept_the_old_target() {
            // The app writes the target twice, and nothing keeps the two in step when one is edited.
            var block = new SequentialContainer { Name = "target" };
            block.Add(GoTo(Second));
            var imaging = Imaging(out var flip);
            block.Add(imaging);
            block.Add(Horizon(First));
            Run(block);

            await Flip(flip, imaging);

            FlippedTo(Second);
        }

        [Test]
        public async Task A_go_to_nobody_filled_in_leaves_the_horizon_condition_its_say() {
            var block = new SequentialContainer { Name = "framed" };
            block.Add(new CenterAndRotate());
            var imaging = Imaging(out var flip);
            block.Add(imaging);
            block.Add(Horizon(First));
            Run(block);

            await Flip(flip, imaging);

            FlippedTo(First);
        }

        [Test]
        public async Task A_panel_flips_to_its_own_go_to_not_to_the_target_of_the_block_around_it() {
            var outer = new SequentialContainer { Name = "mosaic" };
            var panel = new SequentialContainer { Name = "panel 2" };
            panel.Add(GoTo(Second));
            var imaging = Imaging(out var flip);
            panel.Add(imaging);
            outer.Add(panel);
            outer.Add(Horizon(First));
            Run(outer);

            await Flip(flip, imaging);

            FlippedTo(Second);
        }

        [Test]
        public async Task The_go_to_in_a_block_that_prepares_the_target_is_found() {
            var root = new SequenceRootContainer();
            root.Add(GoTo(First));
            root.Add(Imaging(out _));
            var prepare = new SequentialContainer { Name = "Prepare B" };
            prepare.Add(GoTo(Second));
            root.Add(prepare);
            var running = Imaging(out var flip);
            root.Add(running);

            await Flip(flip, running);

            FlippedTo(Second);
        }

        [TestCase("alt/az")]
        [TestCase("park")]
        [TestCase("home")]
        public async Task After_a_move_to_no_target_the_flip_goes_to_where_the_mount_points(string move) {
            // [go-to, Imaging, Slew to Alt/Az, Flats]: the target imaged earlier is past the meridian, so the flip went there.
            var root = new SequenceRootContainer();
            root.Add(GoTo(Second));
            root.Add(Imaging(out _));
            root.Add(move switch {
                "alt/az" => ToThePanel(),
                "park" => new ParkScope(telescope.Object, Mock.Of<IGuiderRole>()),
                _ => new FindHome(telescope.Object, Mock.Of<IGuiderRole>()),
            });
            var flats = Imaging(out var flip);
            root.Add(flats);

            await Flip(flip, flats);

            FlippedTo(MountReads);
        }

        [Test]
        public async Task The_old_copy_on_a_step_of_a_block_without_a_target_is_no_place_to_flip_to([Values] bool beforeTheGoTo) {
            var block = new DeepSkyObjectContainer(new OpenAstroAra.Server.Services.HeadlessProfileService()) { Name = "New block" };
            var goTo = GoTo(Second);
            goTo.Inherited = true;
            block.Add(goTo);
            var imaging = Imaging(out var flip);
            block.Add(imaging);
            Run(block);
            if (beforeTheGoTo) {
                flip.FlipDueBefore(goTo);
            }

            await Flip(flip, imaging);

            FlippedTo(MountReads);
        }

        [Test]
        public async Task A_block_that_was_skipped_never_moved_the_mount() {
            var root = new SequenceRootContainer();
            root.Add(GoTo(First));
            var skipped = new SequentialContainer { Name = "Prepare B" };
            skipped.Add(GoTo(Second));
            skipped.Status = SequenceEntityStatus.SKIPPED;
            root.Add(skipped);
            var running = Imaging(out var flip);
            root.Add(running);

            await Flip(flip, running);

            FlippedTo(First);
        }

        [Test]
        public async Task Before_the_go_to_of_the_next_target_the_flip_goes_to_the_last_one() {
            // The trigger sits on the second block and is asked before its first step, which is no go-to.
            var root = new SequenceRootContainer();
            root.Add(GoTo(First));
            root.Add(Imaging(out _));
            var next = new SequentialContainer { Name = "second" };
            next.Add(new WaitForTimeSpan());
            next.Add(GoTo(Second));
            next.Add(Horizon(Second));
            var flip = NewTrigger();
            next.Add(flip);
            root.Add(next);

            await Flip(flip, next);

            FlippedTo(First);
        }

        [Test]
        public async Task In_the_next_round_of_a_loop_the_mount_is_still_on_the_last_go_to() {
            var loop = new SequentialContainer { Name = "two targets, over and over" };
            loop.Add(new LoopCondition { Iterations = 2 });
            loop.Add(GoTo(First));
            loop.Add(GoTo(Second));
            var flip = NewTrigger();
            loop.Add(flip);
            Run(loop);
            telescope.Setup(t => t.GetInfo()).Returns(() => new TelescopeInfo { Connected = true, TrackingEnabled = true, TimeToMeridianFlip = 6, Coordinates = MountReads });
            foreach (var step in loop.GetItemsSnapshot()) {
                await step.Run(new Progress<ApplicationStatus>(), CancellationToken.None);
                step.ResetProgress();
            }
            loop.Iterations = 1;

            await Flip(flip, loop);

            FlippedTo(Second);
        }

        /// <summary>The second of two targets with the flip trigger on its block, run by the engine while the mount is still at
        /// the first target, 2 minutes before its meridian.</summary>
        private async Task<int> RunSecondTargetAsync(bool goToIsNext) {
            var at = First;
            var slews = 0;
            telescope.Setup(t => t.GetInfo()).Returns(() => new TelescopeInfo {
                Connected = true, TrackingEnabled = true, Coordinates = at, TimeToMeridianFlip = slews == 0 ? 1.9 / 60 : 1.2,
            });
            telescope.Setup(t => t.GetCurrentPosition()).Returns(() => at);
            telescope.Setup(t => t.SlewToCoordinatesAsync(It.IsAny<Coordinates>(), It.IsAny<MoveAsker>(), It.IsAny<CancellationToken>()))
                .Callback<Coordinates, MoveAsker, CancellationToken>((to, _, _) => { at = to; slews++; }).ReturnsAsync(true);
            profile.SetupGet(p => p.ActiveProfile.MeridianFlipSettings).Returns(Mock.Of<IMeridianFlipSettings>(s =>
                s.AutoFlip == true && s.MinutesAfterMeridian == 5 && s.MaxMinutesAfterMeridian == 5));
            var block = new SequentialContainer { Name = "second" };
            if (!goToIsNext) {
                block.Add(new WaitForTimeSpan { Time = 0 });
            }
            block.Add(GoTo(Second));
            block.Add(new WaitForTimeSpan { Time = 0 });
            block.Add(NewTrigger());
            Run(block);

            await block.Run(new Progress<ApplicationStatus>(), CancellationToken.None);
            return slews;
        }

        [Test]
        public async Task The_go_to_to_the_next_target_runs_before_a_flip_of_the_last_one() {
            Assert.That(await RunSecondTargetAsync(goToIsNext: true), Is.EqualTo(1));
            Assert.That(flippedTo, Is.Null, "the next step moves the mount away from the meridian, and the trigger is asked again after it");
        }

        [TestCase("close by")]
        [TestCase("on the same meridian")]
        [TestCase("mount parked after a failed flip")]
        [TestCase("inside a block")]
        public async Task Only_a_go_to_that_leads_away_from_the_meridian_comes_before_the_flip(string how) {
            telescope.Setup(t => t.GetInfo()).Returns(() => new TelescopeInfo { Connected = true, TrackingEnabled = true, TimeToMeridianFlip = 0.01, Coordinates = MountReads });
            var flip = NewTrigger();
            ISequenceItem next = GoTo(how switch {
                "close by" => First,
                "on the same meridian" => new Coordinates(First.RADegrees, 20, Epoch.J2000, Coordinates.RAType.Degrees),
                _ => Second,
            });
            if (how == "inside a block") {
                var block = new SequentialContainer { Name = "second" };
                block.Add(new WaitForTimeSpan { Status = SequenceEntityStatus.DISABLED });
                block.Add(next);
                next = block;
            } else if (how.StartsWith("mount", StringComparison.Ordinal)) {
                executor.Setup(x => x.MeridianFlip(It.IsAny<Coordinates>(), It.IsAny<TimeSpan>(), It.IsAny<IProgress<ApplicationStatus>>(), It.IsAny<CancellationToken>())).ReturnsAsync(false);
                var block = Imaging(out _);
                new SequenceRootContainer { PauseGate = new OpenAstroAra.Sequencer.Utility.PauseGate() }.Add(block);
                await Flip(flip, block);
                telescope.Setup(t => t.GetInfo()).Returns(() => new TelescopeInfo { Connected = true, AtPark = true, TimeToMeridianFlip = 0.01, Coordinates = MountReads });
            }

            Assert.That(flip.ShouldTrigger(null, next), Is.EqualTo(how != "inside a block"));
            Assert.That(flip.ShouldTrigger(null, new WaitForTimeSpan()), Is.True, "precondition: the flip is due");
        }

        [Test]
        public async Task With_another_step_before_the_go_to_the_flip_does_not_wait() {
            // That step can be an hour long, and the mount tracks on.
            Assert.That(await RunSecondTargetAsync(goToIsNext: false), Is.EqualTo(1));
            FlippedTo(First);
        }
    }
}
