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
using OpenAstroAra.Sequencer.Container;
using OpenAstroAra.Sequencer.Interfaces;
using OpenAstroAra.Sequencer.SequenceItem;
using OpenAstroAra.Sequencer.Trigger.MeridianFlip;
using OpenAstroAra.Sequencer.Utility;
using System;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Test.Sequencer.Trigger.MeridianFlip {

    /// <summary>
    /// #2356 — a run held over the whole flip window on a mount with no pier side to go by: "Use telescope side of pier"
    /// is off, or the driver reports none. The trigger flips late when it saw the target before the meridian.
    /// </summary>
    [TestFixture]
    public class MeridianFlipTriggerLateFlipByTimeTest {

        private const double TargetRa = 5;
        private const double MaxAfter = 10;

        private Mock<ITelescopeMediator> telescope = null!;
        private Mock<IMeridianFlipExecutor> executor = null!;
        private Mock<IMeridianFlipSettings> settings = null!;
        private MeridianFlipTrigger trigger = null!;

        [SetUp]
        public void Setup() {
            settings = new Mock<IMeridianFlipSettings>();
            settings.SetupGet(m => m.AutoFlip).Returns(true);
            settings.SetupGet(m => m.MinutesAfterMeridian).Returns(5);
            settings.SetupGet(m => m.MaxMinutesAfterMeridian).Returns(MaxAfter);
            var profile = new Mock<IProfileService>();
            profile.SetupGet(m => m.ActiveProfile.MeridianFlipSettings).Returns(settings.Object);
            telescope = new Mock<ITelescopeMediator>();
            executor = new Mock<IMeridianFlipExecutor>();
            executor.Setup(x => x.MeridianFlip(It.IsAny<Coordinates>(), It.IsAny<TimeSpan>(), It.IsAny<IProgress<ApplicationStatus>>(), It.IsAny<CancellationToken>()))
                .ReturnsAsync(true);
            trigger = new MeridianFlipTrigger(profile.Object, telescope.Object, executor.Object);
        }

        /// <summary>The boundary this many minutes after the meridian, asked as the engine asks it.</summary>
        private bool FlipIsDueAt(double minutesAfterMeridian, bool useSide, PierSide side, double decDeg = 20, double raHours = TargetRa,
                PierSide? before = null, bool inDoubt = false, ISequenceItem? next = null) {
            var at = new Coordinates(Angle.ByHours(raHours), Angle.ByDegree(decDeg), Epoch.JNOW);
            var lst = Angle.ByHours(raHours + minutesAfterMeridian / 60);
            settings.SetupGet(m => m.UseSideOfPier).Returns(useSide);
            telescope.Setup(t => t.GetCurrentPosition()).Returns(at);
            telescope.Setup(t => t.GetInfo()).Returns(new TelescopeInfo {
                Connected = true,
                TrackingEnabled = true,
                SiderealTime = lst.Hours,
                SideOfPier = side,
                SideBeforeMeridian = before,
                SideInDoubt = inDoubt,
                Coordinates = at,
                TimeToMeridianFlip = OpenAstroAra.Astrometry.MeridianFlip.TimeToMeridianFlip(settings.Object, at, lst, side).TotalHours,
            });
            return trigger.ShouldTrigger(null, next);
        }

        private static ISequenceItem Exposure(string type) {
            var frame = new Mock<IExposureItem>();
            frame.SetupGet(f => f.ImageType).Returns(type);
            return frame.Object;
        }

        // #2355 — only a picture of the sky, past the meridian, makes Ara ask. Before the flip window ends the flip comes by itself.
        [TestCase("LIGHT", 20, true, true)]
        [TestCase("LIGHT", 150, true, true)]
        [TestCase("LIGHT", 20, false, false)]
        [TestCase("DARK", 20, true, false)]
        [TestCase(null, 20, true, false)]
        [TestCase("LIGHT", -60, true, false)]
        public async Task A_side_that_nobody_knows_pauses_the_run_before_a_light_frame_past_the_meridian(string? next, double at, bool inDoubt, bool asks) {
            var gate = new PauseGate();
            var root = new SequenceRootContainer { PauseGate = gate };
            root.Add(trigger);
            Assert.That(FlipIsDueAt(at, true, PierSide.pierEast, inDoubt: inDoubt, next: next is null ? null : Exposure(next)), Is.EqualTo(asks));
            if (!asks) {
                Assert.That(trigger.AsksAboutTheSide, Is.False);
                return;
            }

            await trigger.Execute(root, new Progress<ApplicationStatus>(), CancellationToken.None);

            Assert.That((gate.IsPauseRequested, trigger.AsksAboutTheSide), Is.EqualTo((true, true)));
            executor.Verify(x => x.MeridianFlip(It.IsAny<Coordinates>(), It.IsAny<TimeSpan>(), It.IsAny<IProgress<ApplicationStatus>>(), It.IsAny<CancellationToken>()), Times.Never);
            Assert.That(trigger.FlipDueNow(), Is.True, "the person's Resume is the go");
            Assert.That(FlipIsDueAt(at, true, PierSide.pierEast, inDoubt: false, next: Exposure("LIGHT")), Is.False, "a go-to moved the mount meanwhile");
        }

        // (switch off, whatever the driver says; switch on and no side reported) x (inside and past NINA's hour)
        [TestCase(false, PierSide.pierWest, 20)]
        [TestCase(false, PierSide.pierEast, 150)]
        [TestCase(true, PierSide.pierUnknown, 20)]
        [TestCase(true, PierSide.pierUnknown, 150)]
        public void A_run_held_past_the_flip_window_flips_late(bool useSide, PierSide side, double heldUntil) {
            Assert.That(FlipIsDueAt(-10, useSide, side), Is.False, "precondition: before the meridian nothing is due");

            Assert.That(FlipIsDueAt(heldUntil, useSide, side), Is.True);
        }

        [TestCase(false)]
        [TestCase(true)]
        public void A_run_that_starts_past_the_meridian_does_not_flip(bool useSide) {
            Assert.That(FlipIsDueAt(20, useSide, PierSide.pierUnknown), Is.False);
            Assert.That(FlipIsDueAt(150, useSide, PierSide.pierUnknown), Is.False);
        }

        // The first question comes after the meridian: a go-to, a cooling or an autofocus lasted over the whole flip window. The mount
        // service saw the mount before the meridian, and it was not moved since.
        [TestCase(false, PierSide.pierWest, PierSide.pierEast, 20)]
        [TestCase(false, PierSide.pierUnknown, PierSide.pierUnknown, 150)]
        [TestCase(true, PierSide.pierUnknown, PierSide.pierUnknown, 20)]
        [TestCase(true, PierSide.pierUnknown, PierSide.pierUnknown, 150)]
        [TestCase(true, PierSide.pierWest, PierSide.pierUnknown, 20, Description = "one lost read")]
        [TestCase(true, PierSide.pierWest, PierSide.pierWest, 150, Description = "past the hour in which NINA flips late")]
        public void A_run_that_reaches_its_first_frame_after_the_flip_window_flips_late(bool useSide, PierSide before, PierSide side, double at) {
            Assert.That(FlipIsDueAt(at, useSide, side, before: before), Is.True);
        }

        [TestCase(PierSide.pierUnknown)]
        [TestCase(PierSide.pierEast)]
        public void A_mount_that_was_on_the_east_side_before_the_meridian_does_not_flip(PierSide side) {
            Assert.That(FlipIsDueAt(20, true, side, before: PierSide.pierEast), Is.False);
        }

        [TestCase(true)]
        [TestCase(false)]
        public async Task The_trigger_of_an_outer_block_makes_no_second_flip(bool guidingComesBack) {
            var inner = (MeridianFlipTrigger)trigger.Clone();
            var root = new SequenceRootContainer { PauseGate = new PauseGate() };
            var block = new SequentialContainer();
            root.Add(block);
            block.Add(trigger);
            var frames = new SequentialContainer();
            block.Add(frames);
            frames.Add(inner);
            Assert.That(FlipIsDueAt(-10, false, PierSide.pierUnknown), Is.False);
            Assert.That(inner.ShouldTrigger(null, null), Is.False);
            Assert.That(FlipIsDueAt(150, false, PierSide.pierUnknown), Is.True, "precondition: both are asked, and one flips");
            if (!guidingComesBack) {
                executor.Setup(x => x.MeridianFlip(It.IsAny<Coordinates>(), It.IsAny<TimeSpan>(), It.IsAny<IProgress<ApplicationStatus>>(), It.IsAny<CancellationToken>()))
                    .ThrowsAsync(new GuidingNotRestoredException());
            }
            await inner.Execute(frames, new Progress<ApplicationStatus>(), CancellationToken.None);

            Assert.That(FlipIsDueAt(155, false, PierSide.pierUnknown), Is.False);
        }

        [TestCase(true)]
        [TestCase(false)]
        public async Task A_late_flip_is_made_once(bool guidingComesBack) {
            _ = FlipIsDueAt(-10, false, PierSide.pierUnknown);
            Assert.That(FlipIsDueAt(150, false, PierSide.pierUnknown), Is.True, "precondition: the late flip is due");
            if (!guidingComesBack) {
                executor.Setup(x => x.MeridianFlip(It.IsAny<Coordinates>(), It.IsAny<TimeSpan>(), It.IsAny<IProgress<ApplicationStatus>>(), It.IsAny<CancellationToken>()))
                    .ThrowsAsync(new GuidingNotRestoredException());
            }
            await trigger.Execute(new SequenceRootContainer { PauseGate = new PauseGate() }, new Progress<ApplicationStatus>(), CancellationToken.None);

            // Half a degree off: past the 20 arc minutes of the trigger's own record of the flip.
            _ = FlipIsDueAt(155, false, PierSide.pierUnknown, decDeg: 20.5);
            Assert.That(trigger.FlipDueNow(), Is.False);
        }

        [Test]
        public void A_target_that_was_left_for_another_one_is_not_flipped_when_the_run_comes_back_to_it() {
            _ = FlipIsDueAt(-10, false, PierSide.pierUnknown);
            Assert.That(FlipIsDueAt(90, false, PierSide.pierUnknown, raHours: 4), Is.False, "another target, already past the meridian");

            Assert.That(FlipIsDueAt(60, false, PierSide.pierUnknown), Is.False, "the go-to back put the mount on the right side");
        }

        [Test]
        public void One_lost_read_of_the_pier_side_does_not_flip_a_mount_that_said_it_is_on_the_east_side() {
            _ = FlipIsDueAt(-10, true, PierSide.pierWest);
            Assert.That(FlipIsDueAt(20, true, PierSide.pierEast), Is.False, "precondition: the mount is on the right side");

            Assert.That(FlipIsDueAt(21, true, PierSide.pierUnknown), Is.False);
        }

        [Test]
        public void A_trigger_under_a_new_parent_forgets_what_it_saw() {
            _ = FlipIsDueAt(-10, false, PierSide.pierUnknown);

            trigger.AttachNewParent(new SequentialContainer());

            Assert.That(FlipIsDueAt(20, false, PierSide.pierUnknown), Is.False);
        }
    }
}
