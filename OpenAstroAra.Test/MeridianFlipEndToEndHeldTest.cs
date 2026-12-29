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
using OpenAstroAra.Core.Enums;
using OpenAstroAra.Server.Contracts;
using OpenAstroAra.TestHarness.Polling;
using System;
using System.Linq;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Test {

    /// <summary>
    /// #1134 — a run that did not get to its flip in time, and a mount that is slow to say it has flipped, on the same
    /// rig as <see cref="MeridianFlipEndToEndTest"/> (see <see cref="FlipNightRig"/> for what is real).
    /// </summary>
    [TestFixture]
    [Category("IO")] // loopback HTTP: not part of the quick unit run
    [Category("bench")] // loopback-only, runs in the default job too
    public class MeridianFlipEndToEndHeldTest {

        // A driver that works the pier side out from the hour angle, or a mount that knows its own side.
        private static FakeGemBehaviour Mount(bool hourAngleSide) => hourAngleSide ? FakeGemBehaviour.HourAngle : FakeGemBehaviour.Physical;

        // Held after the second frame, 8 minutes before the meridian, until this long after it.
        private static FlipNightPlan Held(bool hourAngleSide, double untilMinutes) => new(Mount(hourAngleSide), TimeSpan.FromMinutes(-10)) {
            Frames = 5,
            StallAfterFrame = 2,
            StallUntil = TimeSpan.FromMinutes(untilMinutes),
        };

        private static void AssertFlippedOnceBeforeTheNextFrame(FlipNightRig night, int framesBefore) {
            Assert.That(night.Mount.GoTos, Has.Count.EqualTo(1), night.TimelineText);
            Assert.That(night.Timeline.TakeWhile(e => e != "mount goto").Count(e => e == "frame"), Is.EqualTo(framesBefore), night.TimelineText);
            Assert.That(night.Frames.Skip(framesBefore).Select(f => f.MechanicalSide), Is.All.EqualTo(PierSide.pierEast), night.TimelineText);
            Assert.That(night.Frames.Skip(framesBefore).Select(f => f.Guiding), Is.All.True, "guided again. " + night.TimelineText);
            Assert.That(night.Mount.AtPark, Is.False);
        }

        // 20 minutes: past the 5 to 10 minute window. 150 minutes: past the hour in which NINA still makes a late flip.
        [TestCase(true, 20)]
        [TestCase(true, 150)]
        [TestCase(false, 20)]
        [TestCase(false, 150)]
        public async Task A_run_held_across_the_meridian_flips_before_the_next_frame(bool hourAngleSide, double untilMinutes) {
            await using var night = await FlipNightRig.ConnectAsync(Held(hourAngleSide, untilMinutes));
            await night.StartAsync();
            var done = await night.WaitForStateAsync(SequenceRunState.Completed);
            Assert.That(done.InstructionsCompleted, Is.EqualTo(5));
            AssertFlippedOnceBeforeTheNextFrame(night, framesBefore: 2);
        }

        // #2356: no pier side to go by. The switch is off (a driver that goes by the hour angle), or the driver reports none.
        [TestCase(false, 20)]
        [TestCase(false, 150)]
        [TestCase(true, 20)]
        [TestCase(true, 150)]
        public async Task A_run_held_across_the_meridian_with_no_pier_side_to_go_by_flips_once_before_the_next_frame(bool noSideReported, double untilMinutes) {
            await using var night = await FlipNightRig.ConnectAsync(Held(hourAngleSide: true, untilMinutes) with {
                Mount = noSideReported ? FakeGemBehaviour.Unknown : FakeGemBehaviour.HourAngle, UseSideOfPier = noSideReported,
            });
            await night.StartAsync();
            var done = await night.WaitForStateAsync(SequenceRunState.Completed);
            Assert.That(done.InstructionsCompleted, Is.EqualTo(5));
            AssertFlippedOnceBeforeTheNextFrame(night, framesBefore: 2);
        }

        // #2356: the go-to comes 10 minutes before the meridian, and the first frame after the whole flip window. The flip trigger
        // is on the target's imaging loop, so its first question comes there.
        [TestCase("switched off", 20)]
        [TestCase("switched off", 150)]
        [TestCase("not reported", 20)]
        [TestCase("not reported", 150)]
        [TestCase("known", 20)]
        [TestCase("known", 150)]
        public async Task A_run_that_crosses_the_meridian_between_its_go_to_and_its_first_frame_flips_before_that_frame(string pierSide, double untilMinutes) {
            var mount = pierSide switch {
                "switched off" => FakeGemBehaviour.HourAngle, "not reported" => FakeGemBehaviour.Unknown, _ => FakeGemBehaviour.Physical,
            };
            await using var night = await FlipNightRig.ConnectAsync(new FlipNightPlan(mount, TimeSpan.FromMinutes(-10)) {
                Frames = 3, TargetBlock = true, UseSideOfPier = pierSide != "switched off", StallAfterGoToUntil = TimeSpan.FromMinutes(untilMinutes),
            });
            await night.StartAsync();
            var done = await night.WaitForStateAsync(SequenceRunState.Completed);
            Assert.That(done.InstructionsCompleted, Is.EqualTo(4));
            Assert.That(night.Frames.Select(f => f.MechanicalSide), Is.All.EqualTo(PierSide.pierEast), night.TimelineText);
            Assert.That(night.Timeline.Count(e => e == "recentre"), Is.EqualTo(1), "one flip. " + night.TimelineText);
            Assert.That(night.Telescope.GetInfo().SideBeforeMeridian, Is.Null, "the flip moved the mount");
        }

        [TestCase(true)]
        [TestCase(false)]
        public async Task A_run_whose_go_to_comes_after_the_meridian_does_not_flip(bool noSideReported) {
            await using var night = await FlipNightRig.ConnectAsync(new FlipNightPlan(noSideReported ? FakeGemBehaviour.Unknown : FakeGemBehaviour.HourAngle,
                    TimeSpan.FromMinutes(15)) {
                Frames = 3, TargetBlock = true, UseSideOfPier = noSideReported, StallAfterGoToUntil = TimeSpan.FromMinutes(30),
            });
            await night.StartAsync();
            await night.WaitForStateAsync(SequenceRunState.Completed);
            Assert.That(night.Timeline, Has.None.EqualTo("recentre"), night.TimelineText);
        }

        [TestCase(true, false)]
        [TestCase(true, true)]
        [TestCase(false, false)]
        public async Task A_run_the_person_paused_across_the_meridian_flips_after_Resume_before_the_next_frame(bool hourAngleSide, bool mountReconnects) {
            await using var night = await FlipNightRig.ConnectAsync(Held(hourAngleSide, 40) with { PauseDuringFrame = 2 });
            await night.StartAsync();
            await night.WaitForStateAsync(SequenceRunState.Paused);
            var taken = night.Frames.Count;
            Assert.That(night.Mount.GoTos, Is.Empty, "a paused run moves nothing");
            if (mountReconnects) {
                await night.ReconnectTheMountAsync();
            }

            await night.Sequencer.ResumeAsync(night.SequenceId, null, null, CancellationToken.None);
            await night.WaitForStateAsync(SequenceRunState.Completed);
            AssertFlippedOnceBeforeTheNextFrame(night, taken);
        }

        // #2406 — the mount stands still from just before the meridian. Resume comes while the target is still before it, or an hour
        // after: then the target went on without the mount, and the flip goes to the target at once.
        [TestCase(true, false)]
        [TestCase(false, false)]
        [TestCase(true, true)]
        [TestCase(false, true)]
        public async Task A_run_that_waited_behind_a_stop_before_the_meridian_flips_to_its_target_before_the_next_frame(bool useSideOfPier, bool resumesLate) {
            await using var night = await FlipNightRig.ConnectAsync(new FlipNightPlan(FakeGemBehaviour.HourAngle, TimeSpan.FromMinutes(-10)) {
                Frames = 4, TargetBlock = true, UseSideOfPier = useSideOfPier, PauseMinutes = 5, MinutesAfterMeridian = resumesLate ? null : 0.03,
                StallAfterFrame = 2, StallUntil = TimeSpan.FromSeconds(-8), PauseDuringFrame = 2, ReadsTheMountInTheBackground = true,
            });
            await night.StartAsync();
            await night.WaitForStateAsync(SequenceRunState.Paused);
            await StopsWhileItWaitsAndFlipsOnResumeAsync(night, resumesLate);
        }

        // The same at a prompt between the go-to and the "Imaging" block: the block with the flip trigger has not started.
        [TestCase(true, false)]
        [TestCase(false, false)]
        [TestCase(true, true)]
        [TestCase(false, true)]
        public async Task A_run_that_waited_before_the_block_with_its_flip_flips_once_to_its_target_before_the_first_frame(bool useSideOfPier, bool resumesLate) {
            await using var night = await FlipNightRig.ConnectAsync(new FlipNightPlan(FakeGemBehaviour.HourAngle, TimeSpan.FromMinutes(-10)) {
                Frames = 2, TargetBlock = true, PromptBeforeTheFrames = true, UseSideOfPier = useSideOfPier, PauseMinutes = 5,
                MinutesAfterMeridian = resumesLate ? null : 0.03, ReadsTheMountInTheBackground = true,
            });
            await night.StartAsync();
            await night.WaitForStateAsync(SequenceRunState.PausedAwaitingUser);
            night.Clock.AdvanceTo(FlipNightRig.Meridian - TimeSpan.FromSeconds(8));
            await StopsWhileItWaitsAndFlipsOnResumeAsync(night, resumesLate);
            Assert.That(night.Timeline.Count(e => e == "recentre"), Is.EqualTo(1), "its block does not flip again. " + night.TimelineText);
        }

        private static async Task StopsWhileItWaitsAndFlipsOnResumeAsync(FlipNightRig night, bool resumesLate) {
            await Poll.UntilAsync(async () => {
                await night.MeridianWatchTickAsync(); // until the mount service has read the night's new hour
                return !night.Mount.Tracking;
            }, TimeSpan.FromSeconds(10), "the watch to stop the mount", TimeSpan.FromMilliseconds(50));
            Assert.That(night.Guiding, Is.False);
            var (taken, seen, goTos) = (night.Frames.Count, night.Timeline.Count, night.Mount.GoTos.Count);
            if (resumesLate) {
                night.Clock.AdvanceTo(FlipNightRig.Meridian + TimeSpan.FromMinutes(60));
            }

            await night.Sequencer.ResumeAsync(night.SequenceId, null, null, CancellationToken.None);
            await night.WaitForStateAsync(SequenceRunState.Completed);

            var after = night.Timeline.Skip(seen).ToList();
            Assert.That(after[0], Is.EqualTo("mount tracking=true"), night.TimelineText);
            Assert.That(after, Has.None.EqualTo("resume recentre"), night.TimelineText);
            Assert.That(after.TakeWhile(e => e != "frame"), Has.One.EqualTo("recentre"), "the flip centers on the target. " + night.TimelineText);
            Assert.That(night.Mount.GoTos.Skip(goTos).Select(g => g.RaHours), Is.All.EqualTo(FlipNightRig.TargetRaHours).Within(0.01), "back on the plan's target");
            Assert.That(night.Frames.Skip(taken).Select(f => (f.MechanicalSide, f.Tracking, f.Guiding)), Is.All.EqualTo((PierSide.pierEast, true, true)), night.TimelineText);
            Assert.That(night.Frames, Has.Count.GreaterThan(taken));
            Assert.That(night.Mount.AtPark, Is.False);
        }

        [Test]
        public async Task A_flip_due_at_a_boundary_that_also_dithers_flips_once_and_guiding_is_back_for_the_dithers_after_it() {
            await using var night = await FlipNightRig.ConnectAsync(new FlipNightPlan(FakeGemBehaviour.Physical, TimeSpan.FromMinutes(3.5)) {
                Frames = 5, DitherEvery = 1,
            });
            await night.StartAsync();
            await night.WaitForStateAsync(SequenceRunState.Completed);
            AssertFlippedOnceBeforeTheNextFrame(night, framesBefore: 2);
            Assert.That(night.Timeline, Has.None.EqualTo("guider dither refused"), night.TimelineText);
        }

        [Test]
        public async Task A_pause_pressed_during_the_flip_lets_the_flip_finish_and_then_holds_the_run() {
            await using var night = await FlipNightRig.ConnectAsync(new FlipNightPlan(FakeGemBehaviour.Physical, TimeSpan.FromMinutes(3.5)) { Frames = 5 });
            night.Mount.CommandReceived += command => {
                if (command == "goto") {
                    _ = night.Sequencer.PauseAsync(night.SequenceId, null, CancellationToken.None);
                }
            };
            await night.StartAsync();
            await night.WaitForStateAsync(SequenceRunState.Paused);
            var taken = night.Frames.Count;
            Assert.That(night.Mount.SideOfPier, Is.EqualTo(PierSide.pierEast), "the mount is not left half way");
            Assert.That(night.Mount.Tracking, Is.True);
            Assert.That(night.Guiding, Is.True, "guiding is back before the run holds. " + night.TimelineText);

            await night.Sequencer.ResumeAsync(night.SequenceId, null, null, CancellationToken.None);
            await night.WaitForStateAsync(SequenceRunState.Completed);
            AssertFlippedOnceBeforeTheNextFrame(night, taken);
        }

        [Test]
        public async Task A_mount_that_answers_its_old_pier_side_for_some_seconds_after_the_slew_is_not_parked() {
            await using var night = await FlipNightRig.ConnectAsync(new FlipNightPlan(FakeGemBehaviour.Physical, TimeSpan.FromMinutes(-10)) {
                Frames = 5, StallAfterFrame = 2, StallUntil = TimeSpan.FromMinutes(6), OldSideAfterSlew = TimeSpan.FromSeconds(3),
                MountCanSetPierSide = false, // the go-to alone turns it: a write before it would leave no old side to answer
            });
            await night.StartAsync();
            await night.WaitForStateAsync(SequenceRunState.Completed);
            AssertFlippedOnceBeforeTheNextFrame(night, framesBefore: 2);
            Assert.That(night.Notifications.Select(n => n.Title), Has.None.EqualTo(FlipNightRig.FailedTitle));
        }
    }
}
