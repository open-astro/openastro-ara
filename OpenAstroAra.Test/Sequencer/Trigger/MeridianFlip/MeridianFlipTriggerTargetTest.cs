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
using OpenAstroAra.Sequencer.SequenceItem.Platesolving;
using OpenAstroAra.Sequencer.SequenceItem.Telescope;
using OpenAstroAra.Sequencer.SequenceItem.Utility;
using OpenAstroAra.Sequencer.Trigger.MeridianFlip;
using System;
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
            new(telescope.Object, Mock.Of<IGuiderMediator>()) { Coordinates = new InputCoordinates(to) };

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

        private static Task Flip(MeridianFlipTrigger flip, SequentialContainer runningIn) =>
            flip.Execute(runningIn, new Progress<ApplicationStatus>(), CancellationToken.None);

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
    }
}
