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
using OpenAstroAra.Astrometry;
using OpenAstroAra.Core.Enums;
using OpenAstroAra.Equipment.Interfaces.Mediator;
using OpenAstroAra.Server.Contracts;
using System;
using System.Collections.Generic;
using System.Linq;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Test {

    /// <summary>
    /// #1589 — the edges of the whole flip, on the same rig as <see cref="MeridianFlipEndToEndTest"/>
    /// (see <see cref="FlipNightRig"/> for what is real): a boundary that lands past the meridian with
    /// "minutes after" at 0, a resume after a failed flip, what NINA's switch off lets through, an
    /// exposure that ends inside the flip window or is too long for the time left, and the nights that
    /// need no flip at all.
    /// </summary>
    [TestFixture]
    [Category("IO")] // loopback HTTP and a real-time meridian wait: not part of the quick unit run
    [Category("bench")] // loopback-only, runs in the default job too
    public class MeridianFlipEndToEndEdgesTest {

        // The night follows real time from the moment the mount stops tracking, so a time read after
        // that is later than the boundary by however long the flip took.
        private static readonly TimeSpan FlipSlack = TimeSpan.FromSeconds(30);

        private static readonly string[] FlipWithPierSideWrite = { "tracking=false", "tracking=true", "sideofpier=0", "goto" };
        private static readonly string[] FlipWithPierSideWriteRefused = { "tracking=false", "tracking=true", "sideofpier=0 (refused)", "goto" };
        private static readonly string[] FlipByGoToAlone = { "tracking=false", "tracking=true", "goto" };
        private static readonly string[] GuiderStop = { "guider stop" };
        private static readonly string[] ResumeGoTo = { "resume recentre", "mount goto" };
        private static readonly string[] RecoveryWithGuider = { "recentre", "autofocus", "guider select star", "guider start" };
        private static readonly string[] AnnouncedThenAskedToConfirm = { FlipNightRig.AnnounceTitle, FlipNightRig.ConfirmTitle };

        private static IEnumerable<string> Frames(int count) => Enumerable.Repeat("frame", count);

        private static IEnumerable<string> OnMount(string[] commands) => commands.Select(c => "mount " + c);

        // ---- "minutes after" at 0 -------------------------------------------------------------------

        [Test]
        public async Task With_minutes_after_zero_a_boundary_just_past_the_meridian_flips_a_strict_mount_at_once() {
            // Pause 1 minute before the meridian, flip at the meridian. A stall brings the run back 2 s
            // after the target crossed, so there is nothing to wait out. The mount flips only for a GoTo
            // whose target is a second or more past the meridian.
            await using var night = await FlipNightRig.ConnectAsync(new FlipNightPlan(FakeGemBehaviour.Physical, TimeSpan.FromMinutes(-10)) {
                PauseMinutes = 1,
                MinutesAfterMeridian = 0,
                FirstFlipConfirmed = true,
                Frames = 5,
                StallAfterFrame = 1,
                StallUntil = TimeSpan.FromSeconds(2),
                MountOwnFlipLimit = TimeSpan.FromSeconds(1),
            });

            // What the run says when the mount is told to track again: no meridian wait was reported.
            var backToTracking = night.RunStateWhenTheMountReceives("tracking=true", _ => true);

            await night.StartAsync();
            var done = await night.WaitForStateAsync(SequenceRunState.Completed);

            Assert.That((await backToTracking()).ReasonCode, Is.Null, "nothing was waited out");
            Assert.That(night.Mount.Commands, Is.EqualTo(FlipWithPierSideWrite));
            Assert.That(night.Mount.GoTos, Has.Count.EqualTo(1));
            Assert.That(night.Mount.GoTos[0].TargetPastMeridian, Is.InRange(TimeSpan.FromSeconds(2), FlipSlack));
            Assert.That(night.Mount.SideOfPier, Is.EqualTo(PierSide.pierEast));
            Assert.That(night.Frames.Skip(1).Select(f => f.Side), Is.All.EqualTo(PierSide.pierEast));
            Assert.That(done.InstructionsCompleted, Is.EqualTo(5));
            Assert.That(night.Notifications, Is.Empty);
        }

        // ---- a resume after a failed flip ----------------------------------------------------------

        [Test]
        public async Task After_a_failed_flip_the_user_unparks_and_resumes_and_the_flip_is_tried_again() {
            // No pause. The mount's own flip limit is 6 minutes past the meridian, so the flip GoTo at 5.5
            // minutes leaves it on its side: the flip fails, the mount is parked and the run waits. With
            // NINA's switch on only: with it off this flip does not fail (see the switch-off night below).
            await using var night = await FlipNightRig.ConnectAsync(new FlipNightPlan(FakeGemBehaviour.Physical, TimeSpan.FromMinutes(3.5)) {
                MountOwnFlipLimit = TimeSpan.FromMinutes(6),
            });
            await night.StartAsync();
            await night.WaitForStateAsync(SequenceRunState.PausedAwaitingUser);
            Assert.That(night.Mount.AtPark, Is.True, "the failed flip parked the mount");
            Assert.That(night.Mount.GoTos, Has.Count.EqualTo(1));
            Assert.That(night.Mount.SideOfPier, Is.EqualTo(PierSide.pierWest));

            // The user unparks the mount and turns tracking on, and two minutes later presses Resume.
            // This case holds only that the flip is tried again and works; what is exposed between
            // Resume and the second try, and whether guiding comes back, is not asserted here.
            await night.UnparkAndTrackAsync();
            night.Clock.Advance(TimeSpan.FromMinutes(2));
            await night.Sequencer.ResumeAsync(night.SequenceId, null, null, CancellationToken.None);
            var done = await night.WaitForTheRunToSettleAsync();

            Assert.That(done.State, Is.EqualTo(SequenceRunState.Completed), night.TimelineText);
            Assert.That(night.Mount.GoTos, Has.Count.EqualTo(2), "the flip was tried again. " + night.TimelineText);
            Assert.That(night.Mount.GoTos[1].TargetPastMeridian, Is.InRange(TimeSpan.FromMinutes(7.5), TimeSpan.FromMinutes(10)),
                "past the mount's own limit, inside the window");
            Assert.That(night.Mount.SideOfPier, Is.EqualTo(PierSide.pierEast), "and this time the mount changed side");
            Assert.That(night.Mount.AtPark, Is.False);
            Assert.That(night.Mount.Tracking, Is.True);
            Assert.That(done.InstructionsCompleted, Is.EqualTo(8));
            Assert.That(night.Frames[^1].Side, Is.EqualTo(PierSide.pierEast));
            Assert.That(night.Frames[^1].Tracking, Is.True);
            Assert.That(night.Events.Count(e => e == "sequence.paused"), Is.EqualTo(1), "the second flip did not stop the run");
            Assert.That(night.Notifications.Count(n => n.Title == FlipNightRig.FailedTitle), Is.EqualTo(1));
            Assert.That(night.Store.GetSafetyPolicies().FirstFlipPierSideChanged, Is.True, "the flip that worked is on record");
        }

        // (how long after the failed flip the user presses Resume)
        // 3 minutes: still inside the 5 to 10 minute window. The target's place in today's sky is about 1.6
        // minutes behind the plan's J2000 numbers, so only from about 2.1 minutes on is it past the mount's
        // own 6-minute limit, where Resume's go-to turns the mount.
        [TestCase(3.0)]
        [TestCase(90.0)] // long after it
        public async Task On_a_plan_with_a_target_a_resume_after_a_failed_flip_goes_back_to_the_target_before_the_next_frame(double minutesAway) {
            // A Simple Mode plan: the frames sit in a target block. The same failed flip as above (the
            // mount's own limit is 6 minutes past the meridian, the flip GoTo comes at 5.5), with NINA's
            // switch on.
            await using var night = await FlipNightRig.ConnectAsync(new FlipNightPlan(FakeGemBehaviour.Physical, TimeSpan.FromMinutes(3.5)) {
                MountOwnFlipLimit = TimeSpan.FromMinutes(6),
                TargetBlock = true,
            });
            await night.StartAsync();
            await night.WaitForStateAsync(SequenceRunState.PausedAwaitingUser);
            Assert.That(night.Mount.AtPark, Is.True, "the failed flip parked the mount");
            Assert.That(night.Mount.MechanicalSide, Is.EqualTo(PierSide.pierWest));
            Assert.That(night.Frames, Has.Count.EqualTo(2));

            // The user unparks the mount, turns tracking on and presses Resume. Resume re-centres on the
            // plan's target first: an ordinary go-to, now past the mount's own limit, so the mount comes
            // out on the right side before anything is exposed. What the guider is sent after Resume is
            // left out of the record below: whether guiding comes back is not held by this case.
            await night.UnparkAndTrackAsync();
            night.Clock.Advance(TimeSpan.FromMinutes(minutesAway));
            await night.Sequencer.ResumeAsync(night.SequenceId, null, null, CancellationToken.None);
            var done = await night.WaitForStateAsync(SequenceRunState.Completed);

            var resumes = night.Centred.Where(c => c.Who == "resume recentre").ToList();
            Assert.That(resumes, Has.Count.EqualTo(1), "Resume went back to the target one time. " + night.TimelineText);
            var resume = resumes[0];
            Assert.That(resume.Target.RA, Is.EqualTo(FlipNightRig.TargetRaHours).Within(1e-6), "Resume went back to the plan's target");
            Assert.That(resume.Target.Dec, Is.EqualTo(FlipNightRig.TargetDecDeg).Within(1e-6));
            var afterResume = night.Timeline.Skip(night.Timeline.ToList().LastIndexOf("resume recentre"))
                .Where(entry => !entry.StartsWith("guider ", StringComparison.Ordinal));
            Assert.That(afterResume, Is.EqualTo(ResumeGoTo.Concat(Frames(6))),
                "the go-to, then the six frames left, and nothing else for the mount. " + night.TimelineText);
            Assert.That(night.Frames.Skip(2).Select(f => f.MechanicalSide), Is.All.EqualTo(PierSide.pierEast), "no frame from the old side");
            Assert.That(night.Frames.Skip(2).Select(f => f.Tracking), Is.All.True);
            Assert.That(night.Mount.AtPark, Is.False);
            Assert.That(night.Notifications.Count(n => n.Title == FlipNightRig.FailedTitle), Is.EqualTo(1), "no second failed flip");
            Assert.That(done.InstructionsCompleted, Is.EqualTo(9), "the go-to and the eight frames");
        }

        // ---- NINA's switch off: nothing compares the pier side ---------------------------------------

        // (the plan has a target block, the user confirmed a flip on this profile before)
        [TestCase(false, false)]
        [TestCase(true, false)]
        [TestCase(false, true)]
        [TestCase(true, true)]
        public async Task With_side_of_pier_off_a_flip_goto_that_leaves_the_mount_on_its_side_is_not_caught_and_the_run_carries_on(bool targetBlock, bool firstFlipConfirmed) {
            // The night of the failed flip above (the mount's own limit is 6 minutes past the meridian,
            // the flip GoTo comes at 5.5), with NINA's switch off. Nothing compares the pier side, as in
            // NINA, so Ara cannot tell that the mount stayed where it was: the flip counts as done, the
            // trigger remembers it and the rest of the night is taken from the old side. On a profile
            // with no confirmed flip the user is asked to check by eye, and that is all that says so.
            // On a profile whose flip the user confirmed before, nothing says so: the run ends
            // "Completed" with no message at all. Both are held here as they are today.
            await using var night = await FlipNightRig.ConnectAsync(new FlipNightPlan(FakeGemBehaviour.Physical, TimeSpan.FromMinutes(3.5)) {
                MountOwnFlipLimit = TimeSpan.FromMinutes(6),
                UseSideOfPier = false,
                TargetBlock = targetBlock,
                FirstFlipConfirmed = firstFlipConfirmed,
            });

            await night.StartAsync();
            var done = await night.WaitForTheRunToSettleAsync();

            Assert.That(done.State, Is.EqualTo(SequenceRunState.Completed), night.TimelineText);
            Assert.That(night.Events, Does.Contain("sequence.complete").And.Not.Contain("sequence.paused"));
            Assert.That(night.Mount.AtPark, Is.False, "no failed flip, so no park");
            Assert.That(night.Mount.Commands, Has.None.EqualTo("park").And.None.StartsWith("sideofpier"), "and no pier-side write with the switch off");
            Assert.That(night.Timeline.Count(entry => entry == "guider stop"), Is.EqualTo(1), "one flip, not tried again. " + night.TimelineText);
            Assert.That(night.Timeline.Count(entry => entry == "guider start"), Is.EqualTo(1), night.TimelineText);
            Assert.That(night.Guiding, Is.True);
            // The plan's own go-to and the flip's re-centre are GoTos too on a night with a target block.
            Assert.That(night.Mount.GoTos, Has.Count.EqualTo(targetBlock ? 3 : 1), night.TimelineText);

            // What the switch costs on a mount that did not flip: every frame is from the old side.
            Assert.That(night.Mount.MechanicalSide, Is.EqualTo(PierSide.pierWest), "the mount never changed side");
            Assert.That(night.Frames, Has.Count.EqualTo(8));
            Assert.That(night.Frames.Select(f => f.MechanicalSide), Is.All.EqualTo(PierSide.pierWest));
            Assert.That(night.Frames.Select(f => f.Tracking), Is.All.True);
            Assert.That(done.InstructionsCompleted, Is.EqualTo(targetBlock ? 9 : 8));

            if (firstFlipConfirmed) {
                Assert.That(night.Notifications, Is.Empty, "a confirmed profile gets no message of any kind. " + night.TimelineText);
            } else {
                Assert.That(night.Notifications.Select(n => n.Title), Is.EqualTo(AnnouncedThenAskedToConfirm), "no failure alert");
                Assert.That(night.Notifications[^1].Message, Does.Contain("\"Use telescope side of pier\" is off for this profile, so check by eye"));
                var recorded = night.Store.GetSafetyPolicies();
                Assert.That(recorded.FirstFlipCompletedUtc, Is.Not.Null, "the flip is on record for the user to check by eye");
                Assert.That(recorded.FirstFlipPierSideChanged, Is.False);
            }
        }

        // (the mount's side is the hour-angle sign)
        [TestCase(false)]
        [TestCase(true)]
        public async Task With_side_of_pier_off_a_run_that_starts_just_past_the_meridian_on_the_right_side_runs_the_flip_routine_once_and_stays_there(bool hourAngleSide) {
            // No pause; one-minute frames from 2 minutes past the meridian, the mount already on the
            // flipped side. With NINA's switch off the trigger goes by time alone, as in NINA, so at the
            // boundary 5 minutes past it asks for a flip the mount does not need. The whole routine runs
            // once (guiding off, the GoTo, re-centre, autofocus, guiding on); the mount stays on its
            // side, nothing fails and the run takes every frame.
            var mount = hourAngleSide ? FakeGemBehaviour.HourAngle : FakeGemBehaviour.Physical;
            await using var night = await FlipNightRig.ConnectAsync(new FlipNightPlan(mount, TimeSpan.FromMinutes(2)) {
                MountStartsOn = PierSide.pierEast,
                UseSideOfPier = false,
                Frames = 10,
            });

            await night.StartAsync();
            var done = await night.WaitForTheRunToSettleAsync();

            Assert.That(done.State, Is.EqualTo(SequenceRunState.Completed), night.TimelineText);
            Assert.That(night.Timeline, Is.EqualTo(Frames(3)
                .Concat(GuiderStop).Concat(OnMount(FlipByGoToAlone)).Concat(RecoveryWithGuider).Concat(Frames(7))), night.TimelineText);
            Assert.That(night.Mount.GoTos, Has.Count.EqualTo(1));
            Assert.That(night.Mount.GoTos[0].RaHours, Is.EqualTo(FlipNightRig.TargetRaHours).Within(1e-6), "the GoTo was to where the mount already pointed");
            Assert.That(night.Mount.GoTos[0].TargetPastMeridian, Is.InRange(TimeSpan.FromMinutes(5), TimeSpan.FromMinutes(5) + FlipSlack));
            Assert.That(night.Frames.Select(f => f.MechanicalSide), Is.All.EqualTo(PierSide.pierEast), "the mount stayed on the side it was on");
            Assert.That(night.Frames.Select(f => f.Tracking), Is.All.True);
            Assert.That(night.Mount.AtPark, Is.False);
            Assert.That(night.Guiding, Is.True);
            Assert.That(done.InstructionsCompleted, Is.EqualTo(10));
            Assert.That(night.Events, Does.Contain("sequence.complete").And.Not.Contain("sequence.paused"));
            Assert.That(night.Notifications.Select(n => n.Title), Is.EqualTo(AnnouncedThenAskedToConfirm), "no failure alert");
        }

        // ---- a flip that comes due around an exposure -------------------------------------------------

        [Test]
        public async Task An_exposure_too_long_for_the_time_left_is_held_back_until_the_mount_has_flipped() {
            // No pause; the flip window runs from 1.2 s to 10 minutes past the meridian. Twelve-minute
            // frames: the second would start half a second before the meridian and end past the window,
            // so the flip comes first, after waiting out the meridian (1.7 s). The mount stood still
            // through the wait, half a second east of the meridian, so it refuses the pier-side write.
            var exposure = TimeSpan.FromMinutes(12);
            var startsAt = -(exposure + TimeSpan.FromSeconds(0.5));
            await using var night = await FlipNightRig.ConnectAsync(new FlipNightPlan(FakeGemBehaviour.Physical, startsAt) {
                MinutesAfterMeridian = 0.02,
                FirstFlipConfirmed = true,
                Frames = 3,
                Exposure = exposure,
            });

            await night.StartAsync();
            var done = await night.WaitForStateAsync(SequenceRunState.Completed);

            Assert.That(night.Timeline, Is.EqualTo(Frames(1)
                .Concat(GuiderStop).Concat(OnMount(FlipWithPierSideWriteRefused)).Concat(RecoveryWithGuider).Concat(Frames(2))), night.TimelineText);
            Assert.That(night.Mount.GoTos, Has.Count.EqualTo(1));
            Assert.That(night.Mount.GoTos[0].TargetPastMeridian, Is.InRange(TimeSpan.Zero, FlipSlack), "the GoTo went out after the meridian");
            Assert.That(night.Frames[0].Side, Is.EqualTo(PierSide.pierWest));
            Assert.That(night.Frames[0].FromMeridian, Is.EqualTo(startsAt));
            Assert.That(night.Frames.Skip(1).Select(f => f.Side), Is.All.EqualTo(PierSide.pierEast), "no long frame was started before the flip");
            Assert.That(night.Frames[1].FromMeridian, Is.InRange(TimeSpan.Zero, FlipSlack));
            Assert.That(night.Frames.Select(f => f.Tracking), Is.All.True);
            Assert.That(done.InstructionsCompleted, Is.EqualTo(3));
        }

        [Test]
        public async Task A_frame_that_ends_inside_the_flip_window_is_taken_and_the_flip_comes_at_the_next_boundary() {
            // No pause; the window opens 1.8 s past the meridian. One-minute frames from 61 s before it:
            // at the boundary 1 s before the meridian the window is not open and the next frame ends
            // well inside it, so the frame is taken; the flip comes at the boundary after it, 59 s past.
            // A frame takes no real time on this rig, so this is about the trigger's two answers at the
            // two boundaries; it cannot show what would happen in the middle of an exposure.
            await using var night = await FlipNightRig.ConnectAsync(new FlipNightPlan(FakeGemBehaviour.Physical, TimeSpan.FromSeconds(-61)) {
                MinutesAfterMeridian = 0.03,
                FirstFlipConfirmed = true,
                Frames = 4,
            });

            await night.StartAsync();
            var done = await night.WaitForStateAsync(SequenceRunState.Completed);

            Assert.That(night.Timeline, Is.EqualTo(Frames(2)
                .Concat(GuiderStop).Concat(OnMount(FlipWithPierSideWrite)).Concat(RecoveryWithGuider).Concat(Frames(2))), night.TimelineText);
            Assert.That(night.Frames[1].FromMeridian, Is.EqualTo(TimeSpan.FromSeconds(-1)), "the frame across the meridian was started");
            Assert.That(night.Frames.Take(2).Select(f => f.Side), Is.All.EqualTo(PierSide.pierWest));
            Assert.That(night.Mount.GoTos, Has.Count.EqualTo(1));
            Assert.That(night.Mount.GoTos[0].TargetPastMeridian, Is.InRange(TimeSpan.FromSeconds(59), TimeSpan.FromSeconds(59) + FlipSlack),
                "the flip came at the boundary after that frame");
            Assert.That(night.Frames.Skip(2).Select(f => f.Side), Is.All.EqualTo(PierSide.pierEast));
            Assert.That(done.InstructionsCompleted, Is.EqualTo(4));
        }

        [Test]
        public async Task With_a_pause_no_exposure_is_started_that_would_run_into_the_pause() {
            // The run must be off the sky from 1 minute before the meridian. One-minute frames from 2.5
            // minutes before it: the first ends 1.5 minutes before, the second would end 30 s before
            // the meridian, inside the pause, so the wait starts instead: 90 s to the meridian and the
            // profile's own 5 minutes after it. The wait is real time, so the run is stopped there.
            await using var night = await FlipNightRig.ConnectAsync(new FlipNightPlan(FakeGemBehaviour.Physical, TimeSpan.FromMinutes(-2.5)) {
                PauseMinutes = 1,
                FirstFlipConfirmed = true,
            });

            await night.StartAsync();
            var waiting = await night.WaitForAsync(s => s.ReasonCode == "meridian", "the run to report the meridian wait");

            Assert.That(waiting.MeridianWaitSecondsLeft, Is.InRange(360, 391), "90 s to the meridian and 5 minutes after it");
            Assert.That(night.Frames, Has.Count.EqualTo(1), night.TimelineText);
            Assert.That(night.Frames[0].FromMeridian, Is.EqualTo(TimeSpan.FromMinutes(-2.5)));
            Assert.That(night.Mount.Tracking, Is.False, "the mount stands still through the wait");
            Assert.That(night.Mount.GoTos, Is.Empty);

            await night.Sequencer.StopAsync(night.SequenceId, null, CancellationToken.None);
            await night.WaitForStateAsync(SequenceRunState.Stopped);
            Assert.That(night.Frames, Has.Count.EqualTo(1));
        }

        // ---- nights that need no flip -----------------------------------------------------------------

        // (starts at, in minutes from the meridian; the store's pause)
        [TestCase(-120.0, 0)] // two hours east of the meridian all run
        [TestCase(-11.0, 0)] // the last frame ends 3 minutes before the meridian
        [TestCase(-15.0, 5)] // the store's own pause: the last frame ends 2 minutes before the pause
        public async Task A_run_that_ends_before_the_target_reaches_the_meridian_sends_the_mount_nothing(double startsAtMinutes, int pauseMinutes) {
            await using var night = await FlipNightRig.ConnectAsync(new FlipNightPlan(FakeGemBehaviour.Physical, TimeSpan.FromMinutes(startsAtMinutes)) {
                PauseMinutes = pauseMinutes,
            });

            await night.StartAsync();
            var done = await night.WaitForTheRunToSettleAsync();

            Assert.That(done.State, Is.EqualTo(SequenceRunState.Completed), night.TimelineText);
            Assert.That(night.Mount.Commands, Is.Empty, "no GoTo, and tracking left alone");
            Assert.That(night.Timeline, Is.EqualTo(Frames(8)));
            Assert.That(night.Frames.Select(f => f.Side), Is.All.EqualTo(PierSide.pierWest));
            Assert.That(night.Frames[^1].FromMeridian, Is.LessThan(TimeSpan.Zero));
            Assert.That(done.InstructionsCompleted, Is.EqualTo(8));
            Assert.That(night.Notifications, Is.Empty);
            Assert.That(night.Guiding, Is.True);
        }

        // (the mount's side is the hour-angle sign, starts at in minutes past the meridian, NINA's "use
        // telescope side of pier")
        [TestCase(false, 3.5, true)] // the run walks through the whole 5 to 10 minute window
        [TestCase(false, 30.0, true)]
        [TestCase(false, 30.0, false)]
        [TestCase(true, 30.0, true)]
        public async Task A_target_already_past_the_meridian_on_the_flipped_side_is_not_flipped_again(bool hourAngleSide, double startsAtMinutes, bool useSideOfPier) {
            var mount = hourAngleSide ? FakeGemBehaviour.HourAngle : FakeGemBehaviour.Physical;
            await using var night = await FlipNightRig.ConnectAsync(new FlipNightPlan(mount, TimeSpan.FromMinutes(startsAtMinutes)) {
                MountStartsOn = PierSide.pierEast,
                UseSideOfPier = useSideOfPier,
            });
            // #2355 — Ara saw how the mount got there; else it would ask the person first.
            var target = new Coordinates(FlipNightRig.TargetRaHours, FlipNightRig.TargetDecDeg, Epoch.JNOW, Coordinates.RAType.Hours);
            Assert.That(await night.Telescope.SlewToCoordinatesAsync(target, MoveAsker.Session, CancellationToken.None), Is.True);
            var (commands, seen) = (night.Mount.Commands.Count, night.Timeline.Count);

            await night.StartAsync();
            var done = await night.WaitForTheRunToSettleAsync();

            Assert.That(done.State, Is.EqualTo(SequenceRunState.Completed), night.TimelineText);
            Assert.That(night.Mount.Commands.Skip(commands), Is.Empty, "no GoTo, and tracking left alone");
            Assert.That(night.Timeline.Skip(seen), Is.EqualTo(Frames(8)));
            Assert.That(night.Frames.Select(f => f.Side), Is.All.EqualTo(PierSide.pierEast));
            Assert.That(night.Frames.Select(f => f.MechanicalSide), Is.All.EqualTo(PierSide.pierEast), "the mount stayed where it really was");
            Assert.That(night.Frames.Select(f => f.Tracking), Is.All.True);
            Assert.That(done.InstructionsCompleted, Is.EqualTo(8));
            Assert.That(night.Notifications, Is.Empty);
            Assert.That(night.Guiding, Is.True);
        }
    }
}
