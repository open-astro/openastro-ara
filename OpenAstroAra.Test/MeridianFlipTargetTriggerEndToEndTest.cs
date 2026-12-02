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
using System;
using System.Collections.Generic;
using System.Linq;
using System.Threading.Tasks;

namespace OpenAstroAra.Test {

    /// <summary>
    /// #1589 — one flip trigger per target, on the same rig as <see cref="MeridianFlipEndToEndTest"/> (see
    /// <see cref="FlipNightRig"/> for what is real). Every night here is a Simple Mode style plan: a target
    /// block whose go-to really moves the mount, then the target's filter loops. With two or more filters
    /// the loops sit in one "Imaging" group that carries the target's only flip trigger; the go-to and the
    /// first Switch Filter stay outside it. The nights hold what that shape has to give: one flip per
    /// target however many filters it has, no flip where the mount happened to stand before the target's
    /// first go-to, and one flip for each target of a run. Plans made before, with a trigger on every
    /// filter loop, still run.
    /// </summary>
    [TestFixture]
    [Category("IO")] // loopback HTTP and a real-time meridian wait: not part of the quick unit run
    [Category("bench")] // loopback-only, runs in the default job too
    public class MeridianFlipTargetTriggerEndToEndTest {

        // The night follows real time from the moment the mount stops tracking, so a time read after
        // that is later than the boundary by however long the flip took.
        private static readonly TimeSpan FlipSlack = TimeSpan.FromSeconds(30);

        // "No pause": the profile's own window, 5 to 10 minutes past the meridian. The target is 3.5
        // minutes past the meridian when the run starts, and the mount's own flip limit is 5 minutes, so
        // the plan's go-to leaves the mount on the side it is on. One-minute frames put the boundaries at
        // 3.5, 4.5 (too early), 5.5 (flip), then 6.5 to 9.5, all still inside the window, and 10.5.
        private static readonly TimeSpan StartsAt = TimeSpan.FromMinutes(3.5);
        private static readonly TimeSpan MountOwnFlipLimit = TimeSpan.FromMinutes(5);
        private static readonly TimeSpan FlipAt = TimeSpan.FromMinutes(5.5);
        private const int FlipBeforeFrame = 3;

        private static FlipNightPlan OneTarget(bool useSideOfPier, int[] filterFrames) =>
            new(FakeGemBehaviour.Physical, StartsAt) {
                TargetBlock = true,
                FilterFrames = filterFrames,
                MountOwnFlipLimit = MountOwnFlipLimit,
                UseSideOfPier = useSideOfPier,
            };

        private static readonly string[] GoToTheTarget = { "centre on target", "mount goto" };
        private static readonly string[] AnnouncedThenAskedToConfirm = { FlipNightRig.AnnounceTitle, FlipNightRig.ConfirmTitle };
        private static readonly string[] UnparkTrackAndGoTo = { "unpark", "trackingrate", "tracking=true", "goto" };

        private static readonly int[] FiveThenFive = { 5, 5 };
        private static readonly int[] TwoThenTwo = { 2, 2 };
        private static readonly int[] NineThenThree = { 9, 3 };
        private static readonly int[] OneThenFour = { 1, 4 };

        // Everything one flip puts on the night's record on these plans, in order: guiding stops, the mount
        // waits out the meridian and flips, the re-centre slews it back onto the target, then autofocus and
        // guiding. The pier-side write goes out only with NINA's switch on, to a mount that takes it.
        private static string[] Flip(bool pierSideWrite) => new[] {
            "guider stop", "mount tracking=false", "mount tracking=true", pierSideWrite ? "mount sideofpier=0" : null,
            "mount goto", "recentre", "mount goto", "autofocus", "guider select star", "guider start",
        }.OfType<string>().ToArray();

        /// <summary>
        /// One target as the night's record shows it: the go-to, then every filter's switch and frames.
        /// <paramref name="flipBeforeFrame"/> counts the target's frames from 1; 0 = no flip. A flip that
        /// comes due at a filter's first frame is on record before that filter's switch when the trigger
        /// is the target's own (the group asks it before the Switch Filter), and after the switch when
        /// every loop carries its own (<paramref name="triggerOnEveryLoop"/>).
        /// </summary>
        private static List<string> Target(int[] filterFrames, int flipBeforeFrame, string[] flip, bool triggerOnEveryLoop = false) {
            var night = new List<string>(GoToTheTarget);
            var frame = 0;
            for (var filter = 0; filter < filterFrames.Length; filter++) {
                var dueAtItsFirstFrame = flipBeforeFrame == frame + 1;
                var beforeTheSwitch = dueAtItsFirstFrame && filter > 0 && !triggerOnEveryLoop;
                if (beforeTheSwitch) {
                    night.AddRange(flip);
                }
                night.Add("filter " + FlipNightRig.Filters[filter]);
                for (var i = 0; i < filterFrames[filter]; i++) {
                    frame++;
                    if (frame == flipBeforeFrame && !beforeTheSwitch) {
                        night.AddRange(flip);
                    }
                    night.Add("frame");
                }
            }
            return night;
        }

        private static int Count(FlipNightRig night, string what) => night.Timeline.Count(entry => entry == what);

        // The run ended by itself, the mount is where a night leaves it, and nothing stopped on the way.
        private static void AssertTheRunWentThrough(FlipNightRig night, SequenceRunStateDto done, int frames) {
            Assert.That(done.State, Is.EqualTo(SequenceRunState.Completed), night.TimelineText);
            Assert.That(night.Frames, Has.Count.EqualTo(frames), night.TimelineText);
            Assert.That(night.Frames.Select(f => f.Tracking), Is.All.True);
            Assert.That(night.Frames.Select(f => f.AtPark), Is.All.False);
            Assert.That(night.Mount.AtPark, Is.False, "the mount was not parked");
            Assert.That(night.Mount.Tracking, Is.True);
            Assert.That(night.Events, Does.Contain("sequence.complete").And.Not.Contain("sequence.paused"));
            Assert.That(night.Notifications.Select(n => n.Title), Has.None.EqualTo(FlipNightRig.FailedTitle));
        }

        // One flip for the target, at the boundary 5.5 minutes past the meridian, and none after it.
        private static void AssertOneFlipOfTheOneTarget(FlipNightRig night, bool useSideOfPier) {
            Assert.That(Count(night, "guider stop"), Is.EqualTo(1), "one flip. " + night.TimelineText);
            Assert.That(Count(night, "recentre"), Is.EqualTo(1), night.TimelineText);
            // The plan's go-to, the flip, and the re-centre's slew: all three to the target.
            Assert.That(night.Mount.GoTos, Has.Count.EqualTo(3), night.TimelineText);
            Assert.That(night.Mount.GoTos.Select(g => g.RaHours), Is.All.EqualTo(FlipNightRig.TargetRaHours).Within(1e-6));
            Assert.That(night.Mount.GoTos.Select(g => g.DecDeg), Is.All.EqualTo(FlipNightRig.TargetDecDeg).Within(1e-6));
            Assert.That(night.Mount.GoTos[0].TargetPastMeridian, Is.EqualTo(StartsAt).Within(TimeSpan.FromSeconds(5)), "the plan's own go-to");
            Assert.That(night.Mount.GoTos[1].TargetPastMeridian, Is.InRange(FlipAt, FlipAt + FlipSlack), "the flip, inside the window");
            Assert.That(night.Mount.Commands.Count(c => c.StartsWith("sideofpier", StringComparison.Ordinal)), Is.EqualTo(useSideOfPier ? 1 : 0),
                "the pier-side write goes out once with the switch on and never with it off");
            Assert.That(night.Frames.Take(FlipBeforeFrame - 1).Select(f => f.MechanicalSide), Is.All.EqualTo(PierSide.pierWest));
            Assert.That(night.Frames.Skip(FlipBeforeFrame - 1).Select(f => f.MechanicalSide), Is.All.EqualTo(PierSide.pierEast),
                "every frame after the flip was taken from the other side");
            Assert.That(night.Mount.MechanicalSide, Is.EqualTo(PierSide.pierEast));
            Assert.That(night.Notifications.Select(n => n.Title), Is.EqualTo(AnnouncedThenAskedToConfirm), "one flip was announced, one completed");
        }

        // ---- one target, several filters -------------------------------------------------------------

        // (the frames of the first filter, the frames of the second)
        [TestCase(3, 5)] // the flip comes inside the first filter; the whole second filter is inside the window
        [TestCase(2, 6)] // the flip comes at the filter change
        public async Task With_side_of_pier_off_a_two_filter_night_flips_once_and_the_second_filter_does_not_flip_again(int first, int second) {
            // With NINA's switch off the trigger goes by time alone: every boundary from 5.5 to 9.5 minutes
            // past the meridian is inside the flip window. Only what the target's one trigger remembers of
            // its own flip keeps the second filter from flipping the mount again.
            var filterFrames = new[] { first, second };
            await using var night = await FlipNightRig.ConnectAsync(OneTarget(useSideOfPier: false, filterFrames));

            await night.StartAsync();
            var done = await night.WaitForTheRunToSettleAsync();

            AssertTheRunWentThrough(night, done, frames: 8);
            AssertOneFlipOfTheOneTarget(night, useSideOfPier: false);
            Assert.That(night.Timeline, Is.EqualTo(Target(filterFrames, FlipBeforeFrame, Flip(pierSideWrite: false))));
            Assert.That(night.Frames.Count(f => f.FromMeridian > FlipAt && f.FromMeridian < TimeSpan.FromMinutes(night.FlipSettings.MaxMinutesAfterMeridian)),
                Is.GreaterThanOrEqualTo(4), "frames of the second filter started inside the window, after the flip");
        }

        // (the frames of each filter of the one target)
        [TestCase(new[] { 3, 5 })] // two filters under the target's one trigger
        [TestCase(new[] { 8 })] // one loop with its own trigger
        public async Task With_side_of_pier_off_a_mount_back_exactly_where_it_flipped_is_not_flipped_again_at_a_declination_that_rounds_badly(int[] filterFrames) {
            // The two-filter night above with the target at declination 12 degrees. The trigger skips a
            // second flip only while the mount is within 20 arc minutes of where it last flipped, and
            // the fake mount lands exactly on its GoTo target, as a mount that reports the commanded
            // position does. At this declination (and about 4 in 100 others; 30 degrees is not one) the
            // cosine of that zero distance rounds to a hair above 1: unless it is held to 1 the distance
            // is "not a number", the trigger forgets its flip and every boundary in the window flips again.
            await using var night = await FlipNightRig.ConnectAsync(OneTarget(useSideOfPier: false, filterFrames) with { TargetDecDeg = 12.0 });

            await night.StartAsync();
            var done = await night.WaitForTheRunToSettleAsync();

            AssertTheRunWentThrough(night, done, frames: 8);
            Assert.That(Count(night, "guider stop"), Is.EqualTo(1), "one flip. " + night.TimelineText);
            Assert.That(night.Mount.GoTos, Has.Count.EqualTo(3), "the plan's go-to, the flip and its re-centre. " + night.TimelineText);
            Assert.That(night.Mount.GoTos.Select(g => g.DecDeg), Is.All.EqualTo(12.0).Within(1e-6));
            Assert.That(night.Timeline, Is.EqualTo(Target(filterFrames, FlipBeforeFrame, Flip(pierSideWrite: false))));
            Assert.That(night.Frames.Skip(FlipBeforeFrame - 1).Select(f => f.MechanicalSide), Is.All.EqualTo(PierSide.pierEast));
        }

        // (NINA's "use telescope side of pier"; the frames of each filter)
        [TestCase(true, new[] { 3, 5 })] // inside the first filter
        [TestCase(true, new[] { 2, 6 })] // at the filter change
        [TestCase(true, new[] { 1, 2, 5 })] // three filters: inside the second
        [TestCase(false, new[] { 1, 2, 5 })]
        [TestCase(true, new[] { 1, 1, 6 })] // three filters: at the second filter change
        [TestCase(false, new[] { 1, 1, 6 })]
        [TestCase(true, new[] { 8 })] // one filter: the loop itself carries the trigger
        [TestCase(false, new[] { 8 })]
        public async Task A_target_with_one_flip_trigger_flips_once_wherever_the_flip_falls_among_its_filters(bool useSideOfPier, int[] filterFrames) {
            await using var night = await FlipNightRig.ConnectAsync(OneTarget(useSideOfPier, filterFrames));

            await night.StartAsync();
            var done = await night.WaitForTheRunToSettleAsync();

            AssertTheRunWentThrough(night, done, frames: 8);
            AssertOneFlipOfTheOneTarget(night, useSideOfPier);
            // A flip that comes due at a filter change runs before the next filter is put in.
            Assert.That(night.Timeline, Is.EqualTo(Target(filterFrames, FlipBeforeFrame, Flip(pierSideWrite: useSideOfPier))));
            Assert.That(night.Frames[^1].FromMeridian, Is.GreaterThan(TimeSpan.FromMinutes(night.FlipSettings.MaxMinutesAfterMeridian)),
                "the run was asked again at every boundary inside the window and once after it");
        }

        // (NINA's "use telescope side of pier")
        [TestCase(true)]
        [TestCase(false)]
        public async Task With_a_pause_an_hour_angle_side_mount_flips_once_at_the_filter_change(bool useSideOfPier) {
            // What the beta rigs run: a mount whose side is the hour-angle sign and a pause before the
            // meridian. One frame through the first filter, then a stall brings the run back 0.4 s before
            // the meridian, so the boundary that starts the wait is the filter change. "Minutes after" is
            // 1.5 s, to keep the real-time wait short.
            int[] filterFrames = OneThenFour;
            await using var night = await FlipNightRig.ConnectAsync(new FlipNightPlan(FakeGemBehaviour.HourAngle, TimeSpan.FromMinutes(-10)) {
                TargetBlock = true,
                FilterFrames = filterFrames,
                UseSideOfPier = useSideOfPier,
                PauseMinutes = 1,
                MinutesAfterMeridian = 0.025,
                StallAfterFrame = 1,
                StallUntil = TimeSpan.FromSeconds(-0.4),
            });

            await night.StartAsync();
            var done = await night.WaitForTheRunToSettleAsync();

            AssertTheRunWentThrough(night, done, frames: 5);
            // This mount takes no pier-side write, so the flip is the GoTo alone in both positions.
            Assert.That(night.Timeline, Is.EqualTo(Target(filterFrames, flipBeforeFrame: 2, Flip(pierSideWrite: false))), night.TimelineText);
            Assert.That(night.Mount.GoTos, Has.Count.EqualTo(3));
            Assert.That(night.Mount.GoTos[1].TargetPastMeridian, Is.InRange(TimeSpan.Zero, FlipSlack), "the flip GoTo went out after the meridian");
            Assert.That(night.Frames[0].MechanicalSide, Is.EqualTo(PierSide.pierWest));
            Assert.That(night.Frames.Skip(1).Select(f => f.MechanicalSide), Is.All.EqualTo(PierSide.pierEast));
            Assert.That(night.Notifications.Select(n => n.Title), Is.EqualTo(AnnouncedThenAskedToConfirm));
        }

        // ---- before the target's first go-to ---------------------------------------------------------

        // (NINA's "use telescope side of pier"; where the target is when the run starts, in minutes from
        // the meridian)
        [TestCase(true, -60.0)] // the target stays east of the meridian all run: no flip at all
        [TestCase(false, -60.0)]
        [TestCase(true, -2.5)] // the target crosses during the run: its one flip, on the target
        [TestCase(false, -2.5)]
        public async Task A_run_started_at_a_stale_spot_inside_the_flip_window_goes_to_its_target_before_any_flip(bool useSideOfPier, double startsAtMinutes) {
            // The mount was left tracking somewhere else, 7 minutes past the meridian and not flipped: a
            // flip trigger asked there would flip it on the spot. The plan's target is still east of the
            // meridian. Ten one-minute frames, five through each filter.
            var startsAt = TimeSpan.FromMinutes(startsAtMinutes);
            var flipBeforeFrame = startsAtMinutes > -10 ? 9 : 0; // from 2.5 minutes before: the boundary at 5.5 past is the ninth frame's
            await using var night = await FlipNightRig.ConnectAsync(new FlipNightPlan(FakeGemBehaviour.Physical, startsAt) {
                TargetBlock = true,
                FilterFrames = FiveThenFive,
                UseSideOfPier = useSideOfPier,
                MountStartsElsewherePastMeridian = TimeSpan.FromMinutes(7),
            });
            Assert.That(night.Mount.PastMeridian, Is.EqualTo(TimeSpan.FromMinutes(7)).Within(TimeSpan.FromSeconds(5)), "the mount starts inside the flip window");
            Assert.That(night.Mount.DeclinationDeg, Is.EqualTo(FlipNightRig.ElsewhereDecDeg), "and not on the target");

            await night.StartAsync();
            var done = await night.WaitForTheRunToSettleAsync();

            AssertTheRunWentThrough(night, done, frames: 10);
            // The first thing the mount is told is the plan's go-to of the target.
            Assert.That(night.Mount.Commands[0], Is.EqualTo("goto"), night.TimelineText);
            Assert.That(night.Timeline.Take(2), Is.EqualTo(GoToTheTarget), night.TimelineText);
            Assert.That(night.Mount.GoTos[0].RaHours, Is.EqualTo(FlipNightRig.TargetRaHours).Within(1e-6));
            Assert.That(night.Mount.GoTos[0].DecDeg, Is.EqualTo(FlipNightRig.TargetDecDeg).Within(1e-6));
            Assert.That(night.Mount.GoTos[0].TargetPastMeridian, Is.EqualTo(startsAt).Within(TimeSpan.FromSeconds(30)));
            // Nothing ever sent the mount back to where it stood, and nothing re-centred there.
            Assert.That(night.Mount.GoTos.Select(g => g.DecDeg), Is.All.EqualTo(FlipNightRig.TargetDecDeg).Within(1e-6), "every GoTo of the night was to the target");
            Assert.That(night.Centred.Select(c => c.Target.Dec), Is.All.EqualTo(FlipNightRig.TargetDecDeg).Within(1e-6));
            // Then the target's own night: no flip while it stays east of the meridian, one when it crosses.
            Assert.That(night.Timeline, Is.EqualTo(Target(FiveThenFive, flipBeforeFrame, Flip(pierSideWrite: useSideOfPier))));
            Assert.That(night.Mount.MechanicalSide, Is.EqualTo(flipBeforeFrame == 0 ? PierSide.pierWest : PierSide.pierEast));
        }

        // (NINA's "use telescope side of pier"; the mount reports AtHome, or else AtPark)
        [TestCase(true, false)]
        [TestCase(false, false)]
        [TestCase(true, true)]
        [TestCase(false, true)]
        public async Task A_mount_found_parked_or_at_home_inside_the_flip_window_is_sent_to_the_target_and_never_flipped_where_it_stood(bool useSideOfPier, bool atHome) {
            // The mount stands 7 minutes past the meridian, parked or at Home. The plan starts as the
            // client's does: Unpark Scope and Set Tracking at the root, then the target block. From Set
            // Tracking on the mount tracks inside the flip window, and reports neither AtPark nor AtHome.
            // The target is an hour east of the meridian and stays east all run.
            await using var night = await FlipNightRig.ConnectAsync(new FlipNightPlan(FakeGemBehaviour.Physical, TimeSpan.FromMinutes(-60)) {
                TargetBlock = true,
                FilterFrames = FiveThenFive,
                UseSideOfPier = useSideOfPier,
                UnparksAndTracksFirst = true,
                MountStartsElsewherePastMeridian = TimeSpan.FromMinutes(7),
                MountStart = atHome ? FakeGemStart.AtHome : FakeGemStart.Parked,
            });

            await night.StartAsync();
            var done = await night.WaitForTheRunToSettleAsync();

            AssertTheRunWentThrough(night, done, frames: 10);
            // Unpark and tracking on, then one GoTo: the target's. No tracking off, no pier-side write.
            Assert.That(night.Mount.Commands, Is.SubsetOf(UnparkTrackAndGoTo), night.TimelineText);
            Assert.That(night.Mount.Commands, Does.Contain("tracking=true"));
            Assert.That(night.Mount.Commands[^1], Is.EqualTo("goto"));
            Assert.That(night.Mount.GoTos, Has.Count.EqualTo(1), night.TimelineText);
            Assert.That(night.Mount.GoTos[0].RaHours, Is.EqualTo(FlipNightRig.TargetRaHours).Within(1e-6));
            Assert.That(night.Mount.GoTos[0].DecDeg, Is.EqualTo(FlipNightRig.TargetDecDeg).Within(1e-6));
            Assert.That(night.Timeline.SkipWhile(entry => entry != "centre on target"), Is.EqualTo(Target(FiveThenFive, 0, Flip(pierSideWrite: false))),
                "the go-to, the ten frames, and nothing else");
            Assert.That(night.Timeline, Has.None.EqualTo("guider stop").And.None.EqualTo("recentre"));
            Assert.That(night.Frames.Select(f => f.MechanicalSide), Is.All.EqualTo(PierSide.pierWest));
            Assert.That(night.Notifications, Is.Empty);
        }

        // ---- two targets in one run ------------------------------------------------------------------

        // (NINA's "use telescope side of pier")
        [TestCase(true)]
        [TestCase(false)]
        public async Task Two_targets_in_one_run_each_flip_once_at_their_own_meridian(bool useSideOfPier) {
            // Two target blocks, each with its own trigger. The first target is flipped at its filter
            // change, 5.5 minutes past its meridian, and is done 7.5 minutes past it. The second crosses
            // the meridian 10 minutes after the first: its go-to finds it 2.5 minutes east of the meridian
            // and brings the mount back to the first side, and it is flipped 5.5 minutes past its own
            // meridian, at its ninth frame.
            var secondCrossesAt = TimeSpan.FromMinutes(10);
            await using var night = await FlipNightRig.ConnectAsync(OneTarget(useSideOfPier, TwoThenTwo) with {
                MoreTargets = new[] { new FlipNightTarget(secondCrossesAt, NineThenThree) },
            });

            await night.StartAsync();
            var done = await night.WaitForTheRunToSettleAsync();

            AssertTheRunWentThrough(night, done, frames: 16);
            var flip = Flip(pierSideWrite: useSideOfPier);
            Assert.That(night.Timeline, Is.EqualTo(Target(TwoThenTwo, FlipBeforeFrame, flip).Concat(Target(NineThenThree, 9, flip))), night.TimelineText);
            Assert.That(Count(night, "guider stop"), Is.EqualTo(2), "two flips, one for each target");

            // Six GoTos: for each target its go-to, its flip and the re-centre after it.
            var secondRa = FlipNightRig.RaCrossingAt(secondCrossesAt);
            Assert.That(night.Mount.GoTos, Has.Count.EqualTo(6));
            Assert.That(night.Mount.GoTos.Take(3).Select(g => g.RaHours), Is.All.EqualTo(FlipNightRig.TargetRaHours).Within(1e-6));
            Assert.That(night.Mount.GoTos.Skip(3).Select(g => g.RaHours), Is.All.EqualTo(secondRa).Within(1e-6));
            Assert.That(night.Mount.GoTos[1].TargetPastMeridian, Is.InRange(FlipAt, FlipAt + FlipSlack), "the first target's flip");
            Assert.That(night.Mount.GoTos[3].TargetPastMeridian, Is.InRange(TimeSpan.FromMinutes(-3), TimeSpan.Zero), "the second target is still east of the meridian");
            Assert.That(night.Mount.GoTos[4].TargetPastMeridian, Is.InRange(FlipAt, FlipAt + FlipSlack), "the second target's flip, by its own meridian");

            // The first target: two frames, the flip, two frames. The second: eight frames back on the
            // first side, the flip, four frames.
            var expectedSides = Enumerable.Repeat(PierSide.pierWest, 2).Concat(Enumerable.Repeat(PierSide.pierEast, 2))
                .Concat(Enumerable.Repeat(PierSide.pierWest, 8)).Concat(Enumerable.Repeat(PierSide.pierEast, 4));
            Assert.That(night.Frames.Select(f => f.MechanicalSide), Is.EqualTo(expectedSides), night.TimelineText);
            Assert.That(night.Notifications.Select(n => n.Title), Is.EqualTo(AnnouncedThenAskedToConfirm.Concat(AnnouncedThenAskedToConfirm)));
        }

        [Test]
        public async Task With_side_of_pier_off_a_second_block_for_the_same_target_inside_the_window_repeats_the_flip_routine_and_the_run_goes_on() {
            // The same target queued twice, flip safety on. The first block flips the mount at its filter
            // change, 5.5 minutes past the meridian, and is done at 7.5: still inside the 5 to 10 minute
            // window. The second block has a new trigger that knows of no flip, and NINA's switch is off,
            // so it goes by time alone and runs the flip routine once more. Nothing compares the pier
            // side with the switch off, so the repeat does not fail: the mount stays on the side it is on.
            await using var night = await FlipNightRig.ConnectAsync(OneTarget(useSideOfPier: false, TwoThenTwo) with {
                MoreTargets = new[] { new FlipNightTarget(TimeSpan.Zero) },
            });

            await night.StartAsync();
            var done = await night.WaitForTheRunToSettleAsync();

            // The run goes on: no park, no pause, every frame of both blocks.
            AssertTheRunWentThrough(night, done, frames: 8);
            Assert.That(night.Timeline, Has.None.EqualTo("mount park"));

            // The mount flipped once and stayed on that side: the repeat sent it nowhere else.
            Assert.That(night.Frames.Take(2).Select(f => f.MechanicalSide), Is.All.EqualTo(PierSide.pierWest));
            Assert.That(night.Frames.Skip(2).Select(f => f.MechanicalSide), Is.All.EqualTo(PierSide.pierEast));
            Assert.That(night.Mount.MechanicalSide, Is.EqualTo(PierSide.pierEast));
            Assert.That(night.Mount.GoTos.Select(g => g.RaHours), Is.All.EqualTo(FlipNightRig.TargetRaHours).Within(1e-6), "every GoTo was to the target");
            Assert.That(night.Mount.Commands.Where(c => c.StartsWith("sideofpier", StringComparison.Ordinal)), Is.Empty, "no pier-side write with the switch off");

            // The cost: the flip routine ran once more, in the second block, and only once more.
            Assert.That(Count(night, "guider stop"), Is.EqualTo(2), "the flip and one repeat. " + night.TimelineText);
            Assert.That(Count(night, "recentre"), Is.EqualTo(2), night.TimelineText);
            var secondBlock = night.Timeline.ToList().LastIndexOf("centre on target");
            Assert.That(night.Timeline.Skip(secondBlock).Count(entry => entry == "guider stop"), Is.EqualTo(1), "the repeat is the second block's");
        }

        // ---- a mount that reports no pier side, with NINA's switch on --------------------------------

        [Test]
        public async Task On_a_mount_with_no_pier_side_two_targets_in_one_run_each_flip_once_at_their_own_meridian() {
            // The two-target night above on a mount that answers "unknown" for its side, with NINA's
            // switch on. The trigger goes by time alone for such a mount, and each target's trigger keeps
            // its own record of its flip: the first target's last frame (6.5 minutes past its meridian)
            // and three frames of the second target's last filter (6.5 to 8.5 past its own) meet a flip
            // window that is still open and do not flip again. The first target's record does not hold
            // the second target's flip back.
            var secondCrossesAt = TimeSpan.FromMinutes(10);
            await using var night = await FlipNightRig.ConnectAsync(OneTarget(useSideOfPier: true, TwoThenTwo) with {
                Mount = FakeGemBehaviour.Unknown,
                MoreTargets = new[] { new FlipNightTarget(secondCrossesAt, NineThenThree) },
            });

            await night.StartAsync();
            var done = await night.WaitForTheRunToSettleAsync();

            AssertTheRunWentThrough(night, done, frames: 16);
            // This mount takes no pier-side write, so each flip is the GoTo alone.
            var flip = Flip(pierSideWrite: false);
            Assert.That(night.Timeline, Is.EqualTo(Target(TwoThenTwo, FlipBeforeFrame, flip).Concat(Target(NineThenThree, 9, flip))), night.TimelineText);
            Assert.That(Count(night, "guider stop"), Is.EqualTo(2), "two flips, one for each target");

            // Six GoTos: for each target its go-to, its flip and the re-centre after it.
            Assert.That(night.Mount.GoTos, Has.Count.EqualTo(6), night.TimelineText);
            Assert.That(night.Mount.GoTos[1].TargetPastMeridian, Is.InRange(FlipAt, FlipAt + FlipSlack), "the first target's flip");
            Assert.That(night.Mount.GoTos[4].RaHours, Is.EqualTo(FlipNightRig.RaCrossingAt(secondCrossesAt)).Within(1e-6));
            Assert.That(night.Mount.GoTos[4].TargetPastMeridian, Is.InRange(FlipAt, FlipAt + FlipSlack), "the second target's flip, by its own meridian");

            // The mount says nothing, so look at the side it was really on at each frame.
            Assert.That(night.Frames.Select(f => f.Side), Is.All.EqualTo(PierSide.pierUnknown), "precondition: the mount never reported a side");
            var expectedSides = Enumerable.Repeat(PierSide.pierWest, 2).Concat(Enumerable.Repeat(PierSide.pierEast, 2))
                .Concat(Enumerable.Repeat(PierSide.pierWest, 8)).Concat(Enumerable.Repeat(PierSide.pierEast, 4));
            Assert.That(night.Frames.Select(f => f.MechanicalSide), Is.EqualTo(expectedSides), night.TimelineText);
        }

        // ---- a plan made before: a trigger on every filter loop ------------------------------------

        // (the frames of the first filter, the frames of the second)
        [TestCase(3, 5)] // the flip comes inside the first filter
        [TestCase(2, 6)] // the flip comes at the filter change
        public async Task A_plan_with_a_flip_trigger_on_every_filter_loop_still_flips_once_with_side_of_pier_on(int first, int second) {
            // Runs created before keep their shape: the filter loops are direct children of the target
            // block and each has its own trigger. With NINA's switch on the mount's pier side tells the
            // second loop's trigger that the flip is done.
            var filterFrames = new[] { first, second };
            await using var night = await FlipNightRig.ConnectAsync(OneTarget(useSideOfPier: true, filterFrames) with {
                FlipTrigger = FlipTriggerPlace.OnePerFilterLoop,
            });

            await night.StartAsync();
            var done = await night.WaitForTheRunToSettleAsync();

            AssertTheRunWentThrough(night, done, frames: 8);
            AssertOneFlipOfTheOneTarget(night, useSideOfPier: true);
            // No trigger is asked before the Switch Filter here, so a flip due at the filter change comes
            // after the new filter is in.
            Assert.That(night.Timeline, Is.EqualTo(Target(filterFrames, FlipBeforeFrame, Flip(pierSideWrite: true), triggerOnEveryLoop: true)));
        }
    }
}
