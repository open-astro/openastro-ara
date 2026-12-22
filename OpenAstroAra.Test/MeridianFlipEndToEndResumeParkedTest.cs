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
using OpenAstroAra.Sequencer.Trigger.MeridianFlip;
using OpenAstroAra.Equipment.Equipment.MyTelescope;
using OpenAstroAra.Equipment.Interfaces.Mediator;
using OpenAstroAra.Server.Contracts;
using OpenAstroAra.Server.Services;
using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Globalization;
using System.Linq;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Test {

    /// <summary>
    /// #1589 — Resume after a failed flip, with the mount still where the flip's safe rest left it: parked.
    /// A run never exposes a frame on a parked mount and never ends "Completed" after doing so. On a plan
    /// with a target one tap on Resume brings the mount back (unpark, go to the target, re-centre) and the
    /// flip is tried again before the first frame; on a plan with no target the run keeps waiting and
    /// says why. See <see cref="FlipNightRig"/> for what is real.
    /// </summary>
    [TestFixture]
    [Category("IO")] // loopback HTTP and a real-time meridian wait: not part of the quick unit run
    [Category("bench")] // loopback-only, runs in the default job too
    public class MeridianFlipEndToEndResumeParkedTest {

        private static readonly string StillParkedLine = MeridianFlipTrigger.FailedFlipRestLine(new TelescopeInfo { Connected = true, AtPark = true })!;

        // Resume's own work on a parked mount: unpark, the go-to back to the target (which turns tracking
        // on first), then the re-centre and its slew.
        private static readonly string[] BroughtBack = { "mount unpark", "mount tracking=true", "mount goto", "resume recentre", "mount goto" };

        // The same when the flip is due where the go-to puts the mount: the flip comes before the re-centre.
        private static readonly string[] BroughtBackToFlip = { "mount unpark", "mount tracking=true", "mount goto" };

        // Two places closer than this are the same target (the plan's J2000 numbers and their place in today's sky are
        // about 0.03 h apart in 2026).
        private const double PrecessionHours = 0.05;

        // The same after the user unparked the mount by hand: no unpark, and tracking is already on.
        private static readonly string[] WentBack = { "mount goto", "resume recentre", "mount goto" };

        private static readonly string[] FlipThatWorked = {
            "mount tracking=false", "mount tracking=true", "mount sideofpier=0", "mount goto", "recentre", "autofocus",
        };

        private static IEnumerable<string> Frames(int count) => Enumerable.Repeat("frame", count);

        // What the night's record holds from the tap on Resume on, without what the guider was sent (that
        // is held by the cases under "guiding after Resume" below).
        private static List<string> SinceResume(FlipNightRig night, int entriesBefore) =>
            night.Timeline.Skip(entriesBefore).Where(entry => !entry.StartsWith("guider ", StringComparison.Ordinal)).ToList();

        // No pause; one-minute frames from 3.5 minutes past the meridian. The mount's own flip limit is 6
        // minutes past the meridian, so the flip GoTo at 5.5 minutes leaves it on its side: the flip
        // fails, the mount is parked and the run waits for the user after two frames.
        private static async Task<FlipNightRig> ANightWhoseFlipFailedAsync(bool targetBlock, FlipNightPlan? plan = null) {
            var night = await FlipNightRig.ConnectAsync(plan ?? new FlipNightPlan(FakeGemBehaviour.Physical, TimeSpan.FromMinutes(3.5)) {
                MountOwnFlipLimit = TimeSpan.FromMinutes(6),
                TargetBlock = targetBlock,
            });
            try {
                await night.StartAsync();
                await night.WaitForStateAsync(SequenceRunState.PausedAwaitingUser);
                Assert.That(night.Mount.AtPark, Is.True, "precondition: the failed flip parked the mount");
                Assert.That(night.Guiding, Is.False, "precondition: the failed flip stopped the guider");
                Assert.That(night.Frames, Has.Count.EqualTo(2), "precondition: two frames before the flip");
                Assert.That(night.Frames.Select(f => f.Guiding), Is.All.True, "precondition: the run was guided");
                return night;
            } catch {
                await night.DisposeAsync();
                throw;
            }
        }

        // The real resume path. Returns once the run has ended, waits for the user again, or never left
        // its pause (a Resume that was refused publishes no sequence.resumed).
        private static async Task<SequenceRunStateDto> ResumeAndWaitAsync(FlipNightRig night, SequenceResumeRequestDto? request = null) {
            var pausesBefore = night.Events.Count(e => e == "sequence.paused");
            await night.Sequencer.ResumeAsync(night.SequenceId, request, null, CancellationToken.None);
            return await night.WaitForAsync(
                s => s.State is SequenceRunState.Completed or SequenceRunState.Failed or SequenceRunState.Stopped
                    || (s.State == SequenceRunState.PausedAwaitingUser && night.Events.Count(e => e == "sequence.paused") > pausesBefore),
                "the resumed run to end or to wait for the user again");
        }

        private static string Describe(FlipNightRig night, SequenceRunStateDto after) =>
            $"run {after.State} (\"{after.CurrentInstructionDescription}\"); GoTos sent in all: {night.Mount.GoTos.Count}; mount commands: {string.Join(", ", night.Mount.Commands)}; " +
            $"alerts: {string.Join(" | ", night.Notifications.Select(n => n.Title))}; frames: " +
            string.Join(", ", night.Frames.Select(f => string.Create(CultureInfo.InvariantCulture,
                $"#{f.Number} at {f.FromMeridian.TotalMinutes:F1} min {f.Side}{(f.AtPark ? " parked" : "")}{(f.Tracking ? "" : " not tracking")}{(f.Guiding ? "" : " unguided")}"))) +
            ". Night: " + night.TimelineText;

        // ---- a plan with no target: the run keeps waiting ---------------------------------------------

        [Test]
        public async Task Resuming_after_a_failed_flip_takes_no_frame_on_a_parked_mount() {
            // No pause; the mount goes to the flip GoTo's target and stays on its side, so the flip fails.
            await using var night = await FlipNightRig.ConnectAsync(new FlipNightPlan(FakeGemBehaviour.NeverSwaps, TimeSpan.FromMinutes(3.5)));
            await night.StartAsync();
            var paused = await night.WaitForStateAsync(SequenceRunState.PausedAwaitingUser);
            Assert.That(night.Mount.AtPark, Is.True, "precondition: the failed flip parked the mount");
            Assert.That(paused.CurrentInstructionDescription, Is.EqualTo("The meridian flip failed and the mount was parked. Check the mount, then press Resume"),
                "the Run tab says what happened in plain words");
            var framesBeforeResume = night.Frames.Count;
            var sentBeforeResume = night.Mount.Commands.Count;

            // The user presses Resume without touching the mount.
            var after = await ResumeAndWaitAsync(night);

            var parkedFrames = night.Frames.Skip(framesBeforeResume).Count(f => f.AtPark);
            Assert.That(parkedFrames, Is.Zero,
                $"frames exposed with the mount parked and not tracking after Resume (run ended {after.State}, " +
                $"flip GoTos sent in all: {night.Mount.GoTos.Count}). Night: {night.TimelineText}");
            Assert.That(after.State, Is.EqualTo(SequenceRunState.PausedAwaitingUser), "the run waits for the user again. " + Describe(night, after));
            Assert.That(after.CurrentInstructionDescription, Is.EqualTo(StillParkedLine), "and says why");
            Assert.That(night.Frames, Has.Count.EqualTo(framesBeforeResume), "no frame at all");
            Assert.That(night.Mount.Commands, Has.Count.EqualTo(sentBeforeResume), "with no target Ara does not know where to go back to: the mount is sent nothing");
            Assert.That(night.Events, Has.None.EqualTo("sequence.resumed"), "the run never left its pause");
            var told = night.Notifications.Where(n => n.Title == SequencerService.FlipHoldTitle).ToList();
            Assert.That(told, Has.Count.EqualTo(1), "one alert for the tap");
            Assert.That(told[0].Message, Is.EqualTo(StillParkedLine + "."));
        }

        [Test]
        public async Task On_a_plan_with_no_target_the_run_waits_until_the_user_unparks_then_the_flip_is_tried_before_the_first_frame() {
            await using var night = await ANightWhoseFlipFailedAsync(targetBlock: false);

            // First tap, mount still parked: the run waits again.
            var after = await ResumeAndWaitAsync(night);
            Assert.That(after.State, Is.EqualTo(SequenceRunState.PausedAwaitingUser), Describe(night, after));
            Assert.That(night.Frames, Has.Count.EqualTo(2), "no frame on the parked mount. " + Describe(night, after));

            // The user unparks the mount, turns tracking on, and two minutes later presses Resume again.
            await night.UnparkAndTrackAsync();
            night.Clock.Advance(TimeSpan.FromMinutes(2));
            var entriesBefore = night.Timeline.Count;
            await night.Sequencer.ResumeAsync(night.SequenceId, null, null, CancellationToken.None);
            var done = await night.WaitForTheRunToSettleAsync();

            Assert.That(done.State, Is.EqualTo(SequenceRunState.Completed), Describe(night, done));
            // 7.5 minutes past the meridian, past the mount's own limit: this flip works.
            Assert.That(SinceResume(night, entriesBefore), Is.EqualTo(
                FlipThatWorked.Concat(Frames(6))),
                "the flip first, then the six frames left. " + Describe(night, done));
            Assert.That(night.Frames.Skip(2).Select(f => f.MechanicalSide), Is.All.EqualTo(PierSide.pierEast), "no frame from the old side");
            Assert.That(night.Frames.Skip(2).Select(f => f.AtPark), Is.All.False);
            Assert.That(night.Frames.Skip(2).Select(f => f.Tracking), Is.All.True);
        }

        [Test]
        public async Task Resuming_after_the_user_unparked_takes_no_frame_before_the_mount_has_flipped() {
            // A plan with no target, NINA's switch on, Resume still inside the 5 to 10 minute window.
            await using var night = await ANightWhoseFlipFailedAsync(targetBlock: false);

            // The user unparks the mount, turns tracking on, and presses Resume two minutes later.
            await night.UnparkAndTrackAsync();
            night.Clock.Advance(TimeSpan.FromMinutes(2));
            var after = await ResumeAndWaitAsync(night);

            var unflipped = night.Frames.Skip(2).Count(f => f.Side == PierSide.pierWest);
            Assert.Multiple(() => {
                Assert.That(unflipped, Is.Zero, "frames exposed after Resume with the mount still on the side it was on before the meridian: " + Describe(night, after));
                Assert.That(after.State, Is.EqualTo(SequenceRunState.Completed), "the resumed run finishes its frames: " + Describe(night, after));
                Assert.That(night.Mount.AtPark, Is.False, "and the mount is not parked again: " + Describe(night, after));
            });
        }

        [Test]
        public async Task A_safety_park_during_the_flips_recentre_holds_the_run_and_guiding_comes_back_after_Resume() {
            // #2142 — the park ends the re-centre through Rig Occupancy; the run is only paused. The flip failed: the run
            // waits for the user with guiding owed, and nothing turns tracking on beside the park.
            await using var night = await FlipNightRig.ConnectAsync(new FlipNightPlan(FakeGemBehaviour.Physical, TimeSpan.FromMinutes(3.5)));
            night.SafetyStopsTheNextRecentre();
            await night.StartAsync();
            var paused = await night.WaitForStateAsync(SequenceRunState.PausedAwaitingUser);
            await night.ParkForSafetyAsync();

            Assert.That(night.Timeline.SkipWhile(entry => entry != "recentre").Skip(1).Where(entry => entry is "mount tracking=true" or "guider start"), Is.Empty,
                Describe(night, paused));
            Assert.That(night.Notifications.Count(n => n.Title == FlipNightRig.FailedTitle), Is.EqualTo(1), "the failed flip is told");

            // Resume on the parked mount: no frame. Then the user unparks it and resumes.
            var held = await ResumeAndWaitAsync(night);
            Assert.That(held.State, Is.EqualTo(SequenceRunState.PausedAwaitingUser), Describe(night, held));
            Assert.That(night.Frames, Has.Count.EqualTo(2), "no frame on the parked mount. " + Describe(night, held));
            await night.UnparkAndTrackAsync();
            await night.Sequencer.ResumeAsync(night.SequenceId, null, null, CancellationToken.None);
            var done = await night.WaitForTheRunToSettleAsync();

            Assert.That(done.State, Is.EqualTo(SequenceRunState.Completed), Describe(night, done));
            Assert.That(night.Frames, Has.Count.EqualTo(8), Describe(night, done));
            Assert.That(night.Frames.Select(f => f.Guiding), Is.All.True, "no unguided frame. " + Describe(night, done));
        }

        // ---- a plan with a target: one tap brings the mount back --------------------------------------

        [TestCase(false)]
        [TestCase(true)]
        public async Task Resuming_with_the_mount_still_parked_takes_no_frame_before_the_mount_has_flipped(bool targetBlock) {
            await using var night = await ANightWhoseFlipFailedAsync(targetBlock);
            var entriesBefore = night.Timeline.Count;

            // The user presses Resume without touching the mount, at once: the target is still 5.5 minutes
            // past the meridian, short of the mount's own limit.
            var after = await ResumeAndWaitAsync(night);

            var unflipped = night.Frames.Skip(2).Count(f => f.Side == PierSide.pierWest);
            Assert.That(unflipped, Is.Zero, "frames exposed after Resume with the mount still on the side it was on before the meridian: " + Describe(night, after));
            Assert.That(night.Frames, Has.Count.EqualTo(2), "no frame at all: " + Describe(night, after));
            Assert.That(after.State, Is.EqualTo(SequenceRunState.PausedAwaitingUser), "the run waits for the user again: " + Describe(night, after));
            Assert.That(night.Mount.AtPark, Is.True, Describe(night, after));
            if (targetBlock) {
                // Ara brings the mount back to the target, then the flip is tried again before any frame.
                // The mount stays on its side again, so the flip fails again and its safe rest parks the mount.
                var firstFlip = night.Timeline.Take(entriesBefore).SkipWhile(entry => entry != "guider stop")
                    .Where(entry => entry.StartsWith("mount ", StringComparison.Ordinal)).ToList();
                Assert.That(firstFlip, Has.Count.EqualTo(5).And.Contain("mount goto"), "precondition: the first flip's wait, pier-side write, GoTo and park");
                Assert.That(firstFlip[^1], Is.EqualTo("mount park"));
                Assert.That(SinceResume(night, entriesBefore), Is.EqualTo(BroughtBackToFlip.Concat(firstFlip)), Describe(night, after));
                Assert.That(night.Notifications.Count(n => n.Title == FlipNightRig.FailedTitle), Is.EqualTo(2), "each failed flip is told");
            } else {
                Assert.That(SinceResume(night, entriesBefore), Is.Empty, "with no target the mount is sent nothing: " + Describe(night, after));
                Assert.That(after.CurrentInstructionDescription, Is.EqualTo(StillParkedLine));
            }
        }

        [Test]
        public async Task On_a_plan_with_a_target_one_tap_on_Resume_brings_the_parked_mount_back_and_the_run_finishes() {
            // The mount's own limit is 5.7 minutes past the meridian: the flip at 5.5 minutes fails.
            await using var night = await ANightWhoseFlipFailedAsync(targetBlock: true, new FlipNightPlan(FakeGemBehaviour.Physical, TimeSpan.FromMinutes(3.5)) {
                MountOwnFlipLimit = TimeSpan.FromMinutes(5.7),
                TargetBlock = true,
            });

            // Two minutes later the user presses Resume without touching the mount. The target is now 7.5
            // minutes past the meridian, past the mount's own limit, so the go-to back to it brings the
            // mount out on the right side and no flip is left to do.
            night.Clock.Advance(TimeSpan.FromMinutes(2));
            var entriesBefore = night.Timeline.Count;
            var goTosBefore = night.Mount.GoTos.Count;
            var done = await ResumeAndWaitAsync(night);

            Assert.That(done.State, Is.EqualTo(SequenceRunState.Completed), Describe(night, done));
            Assert.That(SinceResume(night, entriesBefore), Is.EqualTo(BroughtBack.Concat(Frames(6))),
                "unpark, the go-to, the re-centre and its slew, then the six frames left: " + Describe(night, done));
            var since = night.Mount.GoTos.Skip(goTosBefore).ToList();
            Assert.That(since, Has.Count.EqualTo(2), Describe(night, done));
            Assert.That(since[0].RaHours, Is.EqualTo(FlipNightRig.TargetRaHours).Within(PrecessionHours), "back to the plan's target");
            Assert.That(since[0].DecDeg, Is.EqualTo(FlipNightRig.TargetDecDeg).Within(0.5));
            Assert.That(since[0].SideBefore, Is.EqualTo(PierSide.pierWest), "precondition: the mount came from the old side");
            Assert.That(since[0].TargetPastMeridian, Is.GreaterThan(TimeSpan.FromMinutes(5.7)), "precondition: the go-to back is past the mount's own limit. " + Describe(night, done));
            Assert.That(since[1].SideBefore, Is.EqualTo(PierSide.pierEast), "it was Resume's go-to that brought the mount out on the right side, before the re-centre");
            Assert.That(since[1].RaHours, Is.EqualTo(FlipNightRig.TargetRaHours).Within(1e-6), "and the re-centre lands on it");
            Assert.That(since[1].DecDeg, Is.EqualTo(FlipNightRig.TargetDecDeg).Within(1e-6));
            Assert.That(night.Frames.Skip(2).Select(f => f.AtPark), Is.All.False, "no frame on a parked mount");
            Assert.That(night.Frames.Skip(2).Select(f => f.Tracking), Is.All.True);
            Assert.That(night.Frames.Skip(2).Select(f => f.MechanicalSide), Is.All.EqualTo(PierSide.pierEast), "no frame from the old side");
            Assert.That(done.InstructionsCompleted, Is.EqualTo(9), "the go-to and the eight frames");
            Assert.That(night.Notifications.Count(n => n.Title == FlipNightRig.FailedTitle), Is.EqualTo(1), "no second failed flip");
            var told = night.Notifications.Single(n => n.Title == SequencerService.FlipRecoveredTitle);
            Assert.That(told.Severity, Is.EqualTo(NotificationSeverity.Warning));
            Assert.That(told.Message, Is.EqualTo("Ara unparked the mount and went back to the target."));
            // The failed flip stopped the guider: guiding came back before the first frame.
            Assert.That(night.Frames.Skip(2).Select(f => f.Guiding), Is.All.True, Describe(night, done));
        }

        [Test]
        public async Task With_two_targets_Resume_goes_back_to_the_target_whose_flip_failed_and_the_next_target_flips_by_itself() {
            // Twelve frames a target. The mount's own limit is 5.7 minutes past the meridian. The first
            // target's flip comes at 5.5 minutes and fails; Resume two minutes later brings the mount back
            // to the first target, 7.5 minutes past the meridian, on the right side. Its ten frames left
            // end 17.5 minutes past its meridian. The second target crosses the meridian 20.7 minutes after
            // the first: its go-to finds it 3.2 minutes east of the meridian, and its boundaries fall 4.8
            // (too early) and 5.8 minutes past its own meridian, where its own trigger flips the mount.
            var secondCrossesAt = TimeSpan.FromMinutes(20.7);
            var secondRa = FlipNightRig.RaCrossingAt(secondCrossesAt);
            await using var night = await ANightWhoseFlipFailedAsync(targetBlock: true, new FlipNightPlan(FakeGemBehaviour.Physical, TimeSpan.FromMinutes(3.5)) {
                MountOwnFlipLimit = TimeSpan.FromMinutes(5.7),
                TargetBlock = true,
                Frames = 12,
                MoreTargets = new[] { new FlipNightTarget(secondCrossesAt) },
            });

            night.Clock.Advance(TimeSpan.FromMinutes(2));
            var goTosBefore = night.Mount.GoTos.Count;
            var done = await ResumeAndWaitAsync(night);

            Assert.That(done.State, Is.EqualTo(SequenceRunState.Completed), Describe(night, done));
            Assert.That(night.Frames, Has.Count.EqualTo(24), Describe(night, done));
            // Resume: the go-to back and the re-centre's slew, both to the first target. Then the second
            // target: its own go-to, its flip and the re-centre after it.
            var since = night.Mount.GoTos.Skip(goTosBefore).ToList();
            Assert.That(since, Has.Count.EqualTo(5), Describe(night, done));
            Assert.That(since.Take(2).Select(g => g.RaHours), Is.All.EqualTo(FlipNightRig.TargetRaHours).Within(PrecessionHours), "Resume went back to the first target, not on to the second");
            Assert.That(secondRa - FlipNightRig.TargetRaHours, Is.GreaterThan(5 * PrecessionHours), "precondition: the two targets are well apart");
            Assert.That(since.Skip(2).Select(g => g.RaHours), Is.All.EqualTo(secondRa).Within(1e-6));
            Assert.That(since[3].TargetPastMeridian, Is.InRange(TimeSpan.FromMinutes(5.7), TimeSpan.FromMinutes(6.3)), "the second target's flip, by its own meridian");
            // The first target: two frames, the failed flip, ten frames from the other side. The second:
            // nine frames back on the first side, its flip, three frames.
            var expectedSides = Enumerable.Repeat(PierSide.pierWest, 2).Concat(Enumerable.Repeat(PierSide.pierEast, 10))
                .Concat(Enumerable.Repeat(PierSide.pierWest, 9)).Concat(Enumerable.Repeat(PierSide.pierEast, 3));
            Assert.That(night.Frames.Select(f => f.MechanicalSide), Is.EqualTo(expectedSides), Describe(night, done));
            Assert.That(night.Frames.Select(f => f.AtPark), Is.All.False);
            Assert.That(night.Notifications.Count(n => n.Title == FlipNightRig.FailedTitle), Is.EqualTo(1), "the second target's flip did not fail");
            Assert.That(night.Events.Count(e => e == "sequence.paused"), Is.EqualTo(1), "and did not stop the run: its trigger carries nothing over from the first target's");
        }

        [Test]
        public async Task With_two_targets_whose_flips_both_fail_each_Resume_goes_back_to_the_target_it_paused_on() {
            // As the night above, but the second target crosses the meridian 21.0 minutes after the first:
            // its boundaries fall 4.5 and 5.5 minutes past its own meridian, and 5.5 is short of the
            // mount's own 5.7 minute limit, so its flip fails too. A flip can fail for each target of a night.
            var secondCrossesAt = TimeSpan.FromMinutes(21.0);
            var secondRa = FlipNightRig.RaCrossingAt(secondCrossesAt);
            await using var night = await ANightWhoseFlipFailedAsync(targetBlock: true, new FlipNightPlan(FakeGemBehaviour.Physical, TimeSpan.FromMinutes(3.5)) {
                MountOwnFlipLimit = TimeSpan.FromMinutes(5.7),
                TargetBlock = true,
                Frames = 12,
                MoreTargets = new[] { new FlipNightTarget(secondCrossesAt) },
            });

            // The first Resume brings the mount back to the first target; the run goes on to the second
            // target, whose flip fails and parks the mount again.
            night.Clock.Advance(TimeSpan.FromMinutes(2));
            var second = await ResumeAndWaitAsync(night);
            Assert.That(second.State, Is.EqualTo(SequenceRunState.PausedAwaitingUser), "precondition: the second target's flip failed too. " + Describe(night, second));
            Assert.That(night.Mount.AtPark, Is.True, Describe(night, second));
            Assert.That(night.Notifications.Count(n => n.Title == FlipNightRig.FailedTitle), Is.EqualTo(2), Describe(night, second));
            var framesAtSecondPause = night.Frames.Count;
            Assert.That(framesAtSecondPause, Is.GreaterThan(12), "precondition: the run is on the second target. " + Describe(night, second));

            night.Clock.Advance(TimeSpan.FromMinutes(2));
            var goTosBefore = night.Mount.GoTos.Count;
            var done = await ResumeAndWaitAsync(night);

            Assert.That(done.State, Is.EqualTo(SequenceRunState.Completed), Describe(night, done));
            Assert.That(night.Frames, Has.Count.EqualTo(24), Describe(night, done));
            var since = night.Mount.GoTos.Skip(goTosBefore).ToList();
            Assert.That(since, Has.Count.EqualTo(2), "the go-to back and the re-centre's slew. " + Describe(night, done));
            Assert.That(secondRa - FlipNightRig.TargetRaHours, Is.GreaterThan(5 * PrecessionHours), "precondition: the two targets are well apart");
            Assert.That(since.Select(g => g.RaHours), Is.All.EqualTo(secondRa).Within(PrecessionHours), "the second Resume went back to the second target");
            Assert.That(night.Frames.Select(f => f.AtPark), Is.All.False, "no frame on a parked mount all night");
            Assert.That(night.Frames.Select(f => f.Tracking), Is.All.True);
            Assert.That(night.Frames.Skip(framesAtSecondPause).Select(f => f.MechanicalSide), Is.All.EqualTo(PierSide.pierEast), "no frame from the old side");
            Assert.That(night.Notifications.Count(n => n.Title == SequencerService.FlipRecoveredTitle), Is.EqualTo(2), "one recovery for each failed flip");
        }

        // ---- the user unparked the mount by hand ------------------------------------------------------

        [Test]
        public async Task After_a_hand_unpark_Simple_Modes_Resume_goes_back_to_the_target_before_the_next_frame() {
            await using var night = await ANightWhoseFlipFailedAsync(targetBlock: true, new FlipNightPlan(FakeGemBehaviour.Physical, TimeSpan.FromMinutes(3.5)) {
                MountOwnFlipLimit = TimeSpan.FromMinutes(5.7),
                TargetBlock = true,
            });

            // The user unparks the mount. A real mount then tracks at its park position, far from the
            // target; the fake parks where it points, so it is sent there: 50 degrees north of the target.
            await night.UnparkAndTrackAsync();
            var parkPlace = new Coordinates(Angle.ByHours(FlipNightRig.RaCrossingAt(TimeSpan.FromHours(-2))), Angle.ByDegree(80), Epoch.JNOW);
            Assert.That(await night.Telescope.SlewToCoordinatesAsync(parkPlace, MoveAsker.Session, CancellationToken.None), Is.True, "precondition: the mount is away from the target");
            night.Clock.Advance(TimeSpan.FromMinutes(2));
            var entriesBefore = night.Timeline.Count;
            var goTosBefore = night.Mount.GoTos.Count;

            // Simple Mode's Resume asks for no re-centre.
            var done = await ResumeAndWaitAsync(night, new SequenceResumeRequestDto(Recenter: false, Refocus: false));

            Assert.That(done.State, Is.EqualTo(SequenceRunState.Completed), Describe(night, done));
            Assert.That(SinceResume(night, entriesBefore), Is.EqualTo(WentBack.Concat(Frames(6))),
                "the go-to back, the plate solve and its slew, then the six frames left: " + Describe(night, done));
            var since = night.Mount.GoTos.Skip(goTosBefore).ToList();
            Assert.That(since[0].RaHours, Is.EqualTo(FlipNightRig.TargetRaHours).Within(PrecessionHours), "back to the plan's target");
            Assert.That(since[0].DecDeg, Is.EqualTo(FlipNightRig.TargetDecDeg).Within(0.5));
            Assert.That(night.Mount.DeclinationDeg, Is.EqualTo(FlipNightRig.TargetDecDeg).Within(0.5), "the frames were taken on the target");
            Assert.That(night.Frames.Skip(2).Select(f => f.Tracking), Is.All.True);
            Assert.That(night.Frames.Skip(2).Select(f => f.MechanicalSide), Is.All.EqualTo(PierSide.pierEast), "no frame from the old side");
            var told = night.Notifications.Single(n => n.Title == SequencerService.FlipRecoveredTitle);
            Assert.That(told.Message, Is.EqualTo("Ara went back to the target."));
            Assert.That(night.Frames.Skip(2).Select(f => f.Guiding), Is.All.True, "guiding came back before the first frame. " + Describe(night, done));
        }

        // ---- guiding after Resume ---------------------------------------------------------------------
        // The failed flip stopped the guider. A run that was guided gets its guiding back before the first
        // frame after Resume; a run that was not, or a profile that says not to, is left alone.

        private static readonly string[] GuidingBroughtBack = { "guider select star", "guider start" };
        private static readonly string[] GuidingBroughtBackOnANewCalibration = { "guider select star", "guider start (new calibration)" };

        private static List<string> ToTheGuider(IEnumerable<string> entries) =>
            entries.Where(entry => entry.StartsWith("guider ", StringComparison.Ordinal)).ToList();

        // (the plan has a target block)
        // With no target the flip is tried again after Resume and works this time. With a target Resume
        // takes the mount back to the target, which brings it out on the right side with no flip left to
        // do. Either way the guider was stopped by the flip that failed.
        [TestCase(false)]
        [TestCase(true)]
        public async Task After_a_resume_that_got_the_mount_to_the_other_side_the_frames_are_guided_again(bool targetBlock) {
            // The mount's own limit is 5.7 minutes past the meridian: two minutes after the failed flip the
            // target is past it in the mount's frame, so Resume's go-to brings the mount out on the other side.
            await using var night = await ANightWhoseFlipFailedAsync(targetBlock, new FlipNightPlan(FakeGemBehaviour.Physical, TimeSpan.FromMinutes(3.5)) {
                MountOwnFlipLimit = TimeSpan.FromMinutes(5.7),
                TargetBlock = targetBlock,
            });

            await night.UnparkAndTrackAsync();
            night.Clock.Advance(TimeSpan.FromMinutes(2));
            var entriesBefore = night.Timeline.Count;
            var after = await ResumeAndWaitAsync(night);

            Assert.That(night.Mount.SideOfPier, Is.EqualTo(PierSide.pierEast), "precondition: the mount is on the other side. " + Describe(night, after));
            var afterTheFlip = night.Frames.Where(f => f.Side == PierSide.pierEast).ToList();
            Assert.That(afterTheFlip, Is.Not.Empty, "precondition: frames were taken on the other side");
            Assert.That(afterTheFlip.Count(f => !f.Guiding), Is.Zero,
                "frames exposed unguided on the other side, on a run that started guided: " + Describe(night, after));
            Assert.That(after.State, Is.EqualTo(SequenceRunState.Completed), Describe(night, after));
            var sinceResume = night.Timeline.Skip(entriesBefore).ToList();
            Assert.That(ToTheGuider(sinceResume), Is.EqualTo(GuidingBroughtBack), "one star pick and one start: " + Describe(night, after));
            Assert.That(sinceResume.IndexOf("guider start"), Is.LessThan(sinceResume.IndexOf("frame")), "guiding is back before the first frame");
            Assert.That(sinceResume.IndexOf("guider select star"), Is.GreaterThan(sinceResume.LastIndexOf("mount goto")), "and is asked for after the mount's last move");
        }

        // (the plan has a target block, dither after every N frames)
        // A plan that dithers carries the Dither trigger ahead of the flip trigger. Two frames were taken
        // before the flip failed. Asked a second time after Resume, the Dither trigger counted the second
        // frame again: with "every frame" (and with "every 3", on the recount) it fired, found the guider
        // stopped and started it itself, with no star pick and no new calibration, and on a plan with no
        // target before the retried flip had turned the mount.
        [TestCase(true, 1)]
        [TestCase(true, 3)]
        [TestCase(false, 1)]
        public async Task On_a_plan_that_dithers_guiding_after_resume_still_comes_back_the_flips_way_and_not_by_the_dither(bool targetBlock, int ditherEvery) {
            await using var night = await ANightWhoseFlipFailedAsync(targetBlock, new FlipNightPlan(FakeGemBehaviour.Physical, TimeSpan.FromMinutes(3.5)) {
                MountOwnFlipLimit = TimeSpan.FromMinutes(5.7),
                TargetBlock = targetBlock,
                GuiderRecal = "full", // "Guiding after flip" = recalibrate
                DitherEvery = ditherEvery,
            });
            Assert.That(night.Frames, Has.Count.EqualTo(2), "precondition: two frames before the flip");

            if (!targetBlock) {
                await night.UnparkAndTrackAsync();
            }
            night.Clock.Advance(TimeSpan.FromMinutes(2));
            var entriesBefore = night.Timeline.Count;
            var after = await ResumeAndWaitAsync(night);

            Assert.That(after.State, Is.EqualTo(SequenceRunState.Completed), Describe(night, after));
            var sinceResume = night.Timeline.Skip(entriesBefore).ToList();
            var toTheGuider = ToTheGuider(sinceResume);
            Assert.That(toTheGuider.Take(2), Is.EqualTo(GuidingBroughtBackOnANewCalibration),
                "the first the guider hears after Resume is the flip's own step, the profile's way: " + Describe(night, after));
            Assert.That(toTheGuider, Has.None.EqualTo("guider dither refused"), "no dither is tried on a guider that is stopped: " + Describe(night, after));
            Assert.That(sinceResume.IndexOf("guider select star"), Is.GreaterThan(sinceResume.LastIndexOf("mount goto")),
                "guiding is not started before the mount's last move: " + Describe(night, after));
            Assert.That(sinceResume.IndexOf("guider start (new calibration)"), Is.LessThan(sinceResume.IndexOf("frame")), "and is back before the first frame");
            Assert.That(night.Frames.Skip(2).Select(f => f.Guiding), Is.All.True, Describe(night, after));
        }

        [Test]
        public async Task An_unguided_plan_whose_flip_failed_is_sent_no_guider_command_after_resume() {
            // A rig whose guider is connected and idle: nobody asked for guiding, so Resume starts none.
            await using var night = await FlipNightRig.ConnectAsync(new FlipNightPlan(FakeGemBehaviour.Physical, TimeSpan.FromMinutes(3.5)) {
                MountOwnFlipLimit = TimeSpan.FromMinutes(5.7),
                TargetBlock = true,
                Guiding = false,
            });
            await night.StartAsync();
            var paused = await night.WaitForStateAsync(SequenceRunState.PausedAwaitingUser);
            Assert.That(night.Mount.AtPark, Is.True, "precondition: the failed flip parked the mount. " + Describe(night, paused));

            night.Clock.Advance(TimeSpan.FromMinutes(2));
            var entriesBefore = night.Timeline.Count;
            var done = await ResumeAndWaitAsync(night);

            Assert.That(done.State, Is.EqualTo(SequenceRunState.Completed), Describe(night, done));
            Assert.That(night.Frames, Has.Count.EqualTo(8), Describe(night, done));
            Assert.That(ToTheGuider(night.Timeline.Skip(entriesBefore)), Is.Empty, "no guiding, and no calibration, that nobody asked for: " + Describe(night, done));
            Assert.That(night.Guiding, Is.False);
            Assert.That(night.Notifications.Select(n => n.Title), Has.None.EqualTo(MeridianFlipExecutor.GuidingNotRestartedTitle));
        }

        [Test]
        public async Task With_do_not_resume_guiding_set_a_resume_after_a_failed_flip_starts_no_guiding_and_the_run_finishes() {
            await using var night = await ANightWhoseFlipFailedAsync(targetBlock: true, new FlipNightPlan(FakeGemBehaviour.Physical, TimeSpan.FromMinutes(3.5)) {
                MountOwnFlipLimit = TimeSpan.FromMinutes(5.7),
                TargetBlock = true,
                GuiderRecal = "skip",
            });

            night.Clock.Advance(TimeSpan.FromMinutes(2));
            var entriesBefore = night.Timeline.Count;
            var done = await ResumeAndWaitAsync(night);

            Assert.That(done.State, Is.EqualTo(SequenceRunState.Completed), "the run is not held for a guider the profile says to leave stopped: " + Describe(night, done));
            Assert.That(night.Frames, Has.Count.EqualTo(8), Describe(night, done));
            Assert.That(ToTheGuider(night.Timeline.Skip(entriesBefore)), Is.Empty, Describe(night, done));
            Assert.That(night.Frames.Skip(2).Select(f => f.Guiding), Is.All.False, "the frames left are unguided, as the profile says");
            Assert.That(night.Notifications.Select(n => n.Title), Has.None.EqualTo(MeridianFlipExecutor.GuidingNotRestartedTitle));
        }

        [Test]
        public async Task With_two_targets_whose_flips_both_fail_each_Resume_brings_guiding_back_for_its_own_target() {
            // The night of With_two_targets_whose_flips_both_fail_each_Resume_goes_back_to_the_target_it_paused_on:
            // a flip can fail for each target of a night, and each target's trigger owes its own guiding.
            await using var night = await ANightWhoseFlipFailedAsync(targetBlock: true, new FlipNightPlan(FakeGemBehaviour.Physical, TimeSpan.FromMinutes(3.5)) {
                MountOwnFlipLimit = TimeSpan.FromMinutes(5.7),
                TargetBlock = true,
                Frames = 12,
                MoreTargets = new[] { new FlipNightTarget(TimeSpan.FromMinutes(21.0)) },
            });

            night.Clock.Advance(TimeSpan.FromMinutes(2));
            var second = await ResumeAndWaitAsync(night);
            Assert.That(second.State, Is.EqualTo(SequenceRunState.PausedAwaitingUser), "precondition: the second target's flip failed too. " + Describe(night, second));
            var framesAtSecondPause = night.Frames.Count;
            Assert.That(framesAtSecondPause, Is.GreaterThan(12), "precondition: the run is on the second target. " + Describe(night, second));
            Assert.That(night.Frames.Select(f => f.Guiding), Is.All.True, "every frame up to the second failed flip was guided: " + Describe(night, second));
            Assert.That(night.Guiding, Is.False, "precondition: the second failed flip stopped the guider again");

            night.Clock.Advance(TimeSpan.FromMinutes(2));
            var done = await ResumeAndWaitAsync(night);

            Assert.That(done.State, Is.EqualTo(SequenceRunState.Completed), Describe(night, done));
            Assert.That(night.Frames, Has.Count.EqualTo(24), Describe(night, done));
            Assert.That(night.Frames.Skip(framesAtSecondPause).Select(f => f.Guiding), Is.All.True, "and so was every frame after it: " + Describe(night, done));
            Assert.That(night.Timeline.Count(entry => entry == "guider start"), Is.EqualTo(2), "one start for each Resume, and no more: " + Describe(night, done));
        }

        // ---- the profile's pause around the meridian --------------------------------------------------

        [Test]
        public async Task Resume_keeps_the_mount_parked_until_the_target_in_todays_sky_is_out_of_the_pause_around_the_meridian() {
            // The profile pauses the mount 5 minutes before the meridian and flips it 5 minutes after. The
            // run starts 4.9 minutes past the meridian; the flip goes out at 5.0 and fails (the mount's
            // own limit is 6 minutes).
            await using var night = await FlipNightRig.ConnectAsync(new FlipNightPlan(FakeGemBehaviour.Physical, TimeSpan.FromMinutes(4.9)) {
                PauseMinutes = 5,
                MountOwnFlipLimit = TimeSpan.FromMinutes(6),
                TargetBlock = true,
            });
            await night.StartAsync();
            var paused = await night.WaitForStateAsync(SequenceRunState.PausedAwaitingUser);
            Assert.That(night.Mount.AtPark, Is.True, "precondition: the failed flip parked the mount. " + Describe(night, paused));
            var sentBefore = night.Mount.Commands.Count;

            // While the run waits the user makes the wait after the meridian 8 minutes, and presses Resume two
            // minutes later. By the plan's J2000 numbers the target is already past the 8 minutes. In today's
            // sky, where the go-to would put the mount, it is about 7 minutes past the meridian: still inside.
            night.FlipSettings.MinutesAfterMeridian = 8;
            night.Clock.Advance(TimeSpan.FromMinutes(2));
            var held = await ResumeAndWaitAsync(night);

            Assert.That(held.State, Is.EqualTo(SequenceRunState.PausedAwaitingUser), Describe(night, held));
            Assert.That(held.CurrentInstructionDescription, Does.Match(
                @"^The target is crossing the meridian, where your profile pauses the mount, so the mount stays parked\. Press Resume in [12] min$"));
            Assert.That(night.Mount.Commands, Has.Count.EqualTo(sentBefore), "the mount was sent nothing: " + Describe(night, held));

            // Three minutes later the target is out of the pause, and past the mount's own limit.
            night.Clock.Advance(TimeSpan.FromMinutes(3));
            var goTosBefore = night.Mount.GoTos.Count;
            var done = await ResumeAndWaitAsync(night);

            Assert.That(done.State, Is.EqualTo(SequenceRunState.Completed), Describe(night, done));
            var since = night.Mount.GoTos.Skip(goTosBefore).ToList();
            Assert.That(since, Is.Not.Empty, Describe(night, done));
            Assert.That(since[0].TargetPastMeridian, Is.GreaterThanOrEqualTo(TimeSpan.FromMinutes(8)),
                "Resume's go-to puts the mount on the target outside the profile's pause, in the mount's own frame");
            Assert.That(night.Frames.Select(f => f.AtPark), Is.All.False);
        }
    }
}
