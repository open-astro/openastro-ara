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
using OpenAstroAra.Core.Model;
using OpenAstroAra.Equipment.Equipment.MyTelescope;
using OpenAstroAra.Equipment.Interfaces.Mediator;
using OpenAstroAra.Sequencer.Trigger.MeridianFlip;
using OpenAstroAra.Server.Contracts;
using OpenAstroAra.Server.Services;
using System;
using System.Collections.Concurrent;
using System.Collections.Generic;
using System.Diagnostics;
using System.Linq;
using System.Text.Json.Nodes;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Test {

    /// <summary>
    /// #1589 — the whole flip again (<see cref="MeridianFlipEndToEndTest"/>), this time with the real
    /// <c>GuiderService</c> and the real guider client talking to a guider program on loopback
    /// (<see cref="FakeNightGuider"/>). Every case asserts on the messages the guider program received
    /// around the flip, and on their order against the mount's commands and the frames.
    ///
    /// What the code intends on this branch, pinned here:
    /// a flip stops guiding first, and afterwards picks a guide star and starts guiding again. With the
    /// default setting (<c>meridian_guider_recal</c> unset or "auto_restore") the start does not ask for
    /// a calibration: the guider turns its own calibration over from the mount's pier side. "full", or a
    /// Simple Mode plan's flip trigger (<c>RecalibrateGuider</c>), asks the guider to calibrate again on
    /// the new side. "skip" leaves guiding stopped. Ara never sends <c>flip_calibration</c> or
    /// <c>clear_calibration</c>.
    ///
    /// A start the guider refuses is asked once more (a Simple Mode plan's second ask is on the earlier
    /// calibration). When it is refused again the flip stays done, no frame is exposed, the run waits for
    /// the user and a critical alert says why. That holds at every flip of the night, on every plan. A
    /// guider link that dropped during the flip is waited for first: the guider service's own recovery
    /// brings it back.
    ///
    /// "Guiding is back before the next frame" is held with the guider program itself: one case holds
    /// back its "settled" and one holds it in its calibration, and no frame may be exposed until the
    /// test lets it go on.
    ///
    /// What these cases cannot prove: that guiding works after a flip. The guider program is a fake: it
    /// takes no frames, its calibration always succeeds and it never reads the mount's pier side.
    ///
    /// The real guider client waits in real time with no seam: 5 s after it starts the loop and about 1 s
    /// for a frame before it picks a star, and 5 s more when a calibration was asked for. A guided flip
    /// therefore takes 7 to 13 s here, far over what a test in this suite should take. Shortening it
    /// needs injectable delays in the guider client (production code, not part of this change), so the
    /// cases are kept few and run side by side, which is why this fixture departs from the house rule
    /// (ParallelismInfo.cs). NINA's switch is run in both positions only where it decides the outcome;
    /// a Simple Mode flip whose new calibration works differs from the "full" case only in which flag
    /// asks for it, and its path is the one the refused-calibration case walks.
    /// </summary>
    [TestFixture]
    [Category("IO")] // loopback HTTP and TCP, and the guider client's real-time waits: not part of the quick unit run
    [Category("bench")] // loopback-only, runs in the default job too
    [Parallelizable(ParallelScope.All)] // every case owns its night; nothing is shared
    public class MeridianFlipGuiderEndToEndTest {

        private const int FramesBeforeFlip = 2;
        private const int FramesInAll = 8;
        private const string CalibrationFailedTitle = "Guider calibration failed";
        private const string GuidingDidNotComeBackTitle = "Guiding did not come back after the flip";

        // No pause, a mount with a real mechanical side, one-minute frames from 3.5 minutes past the
        // meridian: the boundaries are at 3.5, 4.5 (too early) and 5.5 minutes (flip).
        private static FlipNightPlan AGuidedNight() => new(FakeGemBehaviour.Physical, TimeSpan.FromMinutes(3.5)) { RealGuider = true };

        private static readonly string[] FlipWithPierSideWrite = { "tracking=false", "tracking=true", "sideofpier=0", "goto" };
        private static readonly string[] FlipByGoToAlone = { "tracking=false", "tracking=true", "goto" };
        private static readonly string[] Recovery = { "recentre", "autofocus" };
        private static readonly string[] UsualResumeRecentre = { "resume recentre", "mount goto" };
        private static readonly string[] AnnouncedThenAskedToConfirm = { FlipNightRig.AnnounceTitle, FlipNightRig.ConfirmTitle };

        private const string Stop = "stop_capture";
        private const string Loop = "loop";
        private const string FindStar = "find_star";
        private const string RestoreCalibration = "restore_calibration";
        private static readonly string GuideOnTheCalibrationItHas = FakeNightGuider.Guide(recalibrate: false);
        private static readonly string GuideWithANewCalibration = FakeNightGuider.Guide(recalibrate: true);
        private static readonly string RefusedGuideWithANewCalibration = FakeNightGuider.Guide(recalibrate: true, refused: true);
        private const string EquipmentNotConnected = "all equipment must be connected first";

        private static IEnumerable<string> Frames(int count) => Enumerable.Repeat("frame", count);

        private static IEnumerable<string> OnMount(string[] commands) => commands.Select(c => "mount " + c);

        private static IEnumerable<string> ToGuider(params string[] messages) => messages.Select(m => "guider " + m);

        // The guider program's state at each command the mount receives.
        private static ConcurrentQueue<string> GuiderStateAtEachMountCommand(FlipNightRig night) {
            var states = new ConcurrentQueue<string>();
            night.Mount.CommandReceived += _ => states.Enqueue(night.Guider!.State);
            return states;
        }

        // How long a held guider is kept waiting before the test looks for a frame that should not be
        // there: longer than the guider client's own 500 ms look for "settled".
        private static readonly TimeSpan Hold = TimeSpan.FromMilliseconds(700);

        private static async Task WaitForTheGuiderAsync(FlipNightRig night, Func<FakeNightGuider, bool> reached, string what) {
            var waited = Stopwatch.StartNew();
            while (!reached(night.Guider!)) {
                if (waited.Elapsed > TimeSpan.FromSeconds(30)) {
                    Assert.Fail($"timed out waiting for {what}. Night so far: {night.TimelineText}");
                }
                await Task.Delay(10);
            }
        }

        private static async Task<SequenceRunStateDto> RunToTheEndAsync(FlipNightRig night) {
            await night.StartAsync();
            return await TheRestOfTheRunAsync(night);
        }

        private static async Task<SequenceRunStateDto> TheRestOfTheRunAsync(FlipNightRig night) {
            var done = await night.WaitForTheRunToSettleAsync();
            Assert.That(done.State, Is.EqualTo(SequenceRunState.Completed), night.TimelineText);
            Assert.That(done.InstructionsCompleted, Is.EqualTo(FramesInAll));
            return done;
        }

        private static void AssertOneFlip(FlipNightRig night, string[] mountCommands) {
            Assert.That(night.Mount.Commands, Is.EqualTo(mountCommands));
            Assert.That(night.Mount.GoTos, Has.Count.EqualTo(1), night.TimelineText);
            Assert.That(night.Mount.SideOfPier, Is.EqualTo(PierSide.pierEast), "the mount changed side");
            Assert.That(night.Frames.Take(FramesBeforeFlip).Select(f => f.Side), Is.All.EqualTo(PierSide.pierWest));
            Assert.That(night.Frames.Skip(FramesBeforeFlip).Select(f => f.Side), Is.All.EqualTo(PierSide.pierEast));
        }

        [Test]
        public async Task Guiding_stops_before_the_flip_and_is_back_on_the_guiders_own_calibration_before_the_next_frame() {
            await using var night = await FlipNightRig.ConnectAsync(AGuidedNight());
            var guiderDuringTheFlip = GuiderStateAtEachMountCommand(night);
            var mountCommands = FlipWithPierSideWrite;
            night.Guider!.HoldSettle = true; // the flip's own start: guiding, and not settled until the test says so

            await night.StartAsync();
            await WaitForTheGuiderAsync(night, g => g.SettleOwed, "the flip to start guiding again");
            await Task.Delay(Hold);
            Assert.That(night.Frames, Has.Count.EqualTo(FramesBeforeFlip), "no frame is exposed while the guider has not settled");
            night.LetTheGuiderSettle();
            await TheRestOfTheRunAsync(night);

            // What the guider program was sent, all of it: stop, then after the flip a star and a start
            // that asks for no calibration. Nothing clears, restores or turns the calibration over.
            Assert.That(night.Guider!.Commands, Is.EqualTo(new[] { Stop, Loop, FindStar, GuideOnTheCalibrationItHas }));
            Assert.That(night.Guider.Calibrated, Is.True);

            // The order: guiding stopped before the mount is touched, and guiding again, and settled,
            // before the next frame.
            Assert.That(night.Timeline, Is.EqualTo(Frames(FramesBeforeFlip)
                .Concat(ToGuider(Stop)).Concat(OnMount(mountCommands)).Concat(Recovery)
                .Concat(ToGuider(Loop, FindStar, GuideOnTheCalibrationItHas, "settled"))
                .Concat(Frames(FramesInAll - FramesBeforeFlip))));
            Assert.That(guiderDuringTheFlip, Has.Count.EqualTo(mountCommands.Length).And.All.EqualTo(FakeNightGuider.Stopped),
                "the guider was stopped the whole time the mount was being commanded");
            AssertOneFlip(night, mountCommands);
            Assert.That(night.Frames.Select(f => f.Guiding), Is.All.True, "every frame was exposed with the guider guiding");
            Assert.That(night.GuiderMediator!.GetStatus().Guiding, Is.True, "and the guider service reads it as guiding");

            Assert.That(night.Notifications.Select(n => n.Title), Is.EqualTo(AnnouncedThenAskedToConfirm), "no guider warning");
            Assert.That(night.Store.GetSafetyPolicies().FirstFlipCompletedUtc, Is.Not.Null, "the completed flip is on record");
        }

        /// <summary>#2518 — a formula, not a recording: 75 guide frames of a constant Dec drift, corrected in full by each pulse that
        /// the Dec mode lets through. Only the size of the drift is from the rig night of 2026-12-31 (6.632″/min, 144 s,
        /// 3.9″/px). That the drift needs North on the West side and South on the East side is assumed here, for a mount
        /// that keeps its Dec direction over a flip.</summary>
        private static (int Pulses, double FarthestPx) ModelOfAConstantDecDrift(string decMode, PierSide side) {
            const double DriftPxPerFrame = 6.632 / 60 * 144 / 75 / 3.9, MinimumMovePx = 0.15;
            var needed = side == PierSide.pierWest ? "North" : "South";
            var (pulses, error, farthest) = (0, 0.0, 0.0);
            for (var frame = 0; frame < 75; frame++) {
                error += DriftPxPerFrame;
                farthest = Math.Max(farthest, error);
                if (error > MinimumMovePx && (decMode == "Auto" || decMode == needed)) {
                    pulses++;
                    error = 0;
                }
            }
            return (pulses, farthest);
        }

        [TestCase(SettingSetBy.Ara, "Auto")]
        [TestCase(SettingSetBy.Person, "North")]
        public async Task After_a_real_flip_the_mode_in_the_guider_corrects_a_modelled_Dec_drift_again_when_Ara_chose_North(string setBy, string expectedMode) {
            await using var night = await FlipNightRig.ConnectAsync(AGuidedNight());
            night.Store.PutPhd2Settings(night.Store.GetPhd2Settings() with { DecGuideMode = "north", DecGuideModeSetBy = setBy });
            var mode = "North"; // what the guider holds
            night.Guider!.Server.OnRpc("set_dec_guide_mode", request => {
                mode = request["params"]!["mode"]!.GetValue<string>();
                return JsonValue.Create(0);
            });
            Assert.That(ModelOfAConstantDecDrift(mode, PierSide.pierWest).Pulses, Is.GreaterThan(0), "before the flip North is the way that is needed");

            await RunToTheEndAsync(night);

            Assert.That(night.Mount.SideOfPier, Is.EqualTo(PierSide.pierEast));
            Assert.That(mode, Is.EqualTo(expectedMode), night.TimelineText);
            var (pulses, farthest) = ModelOfAConstantDecDrift(mode, night.Mount.SideOfPier);
            if (setBy == SettingSetBy.Ara) {
                Assert.That(pulses, Is.GreaterThan(0), "the corrections are sent again");
                Assert.That(farthest, Is.LessThan(0.3));
                Assert.That(night.Timeline.ToList().IndexOf("guider set_dec_guide_mode"), Is.LessThan(night.Timeline.ToList().IndexOf(GuiderStart)).And.GreaterThan(0),
                    "before guiding starts: " + night.TimelineText);
                Assert.That(night.Notifications.Select(n => n.Title), Does.Contain(MeridianFlipExecutor.DecModeBackToAutoTitle));
            } else {
                Assert.That((pulses, farthest > 4), Is.EqualTo((0, true)), "nothing corrects it; it was picked by hand, so the person is warned");
                Assert.That(night.Notifications.Select(n => n.Title), Does.Contain(MeridianFlipExecutor.DecModeOneWayTitle));
            }
        }

        private static readonly string GuiderStart = "guider " + FakeNightGuider.Guide(recalibrate: false);

        [Test]
        public async Task With_full_recalibration_set_the_guider_is_asked_to_calibrate_again_after_the_flip() {
            await using var night = await FlipNightRig.ConnectAsync(AGuidedNight() with { GuiderRecal = "full" });
            night.Guider!.HoldCalibration = true; // the new calibration runs until the test says it is done

            await night.StartAsync();
            await WaitForTheGuiderAsync(night, g => g.State == FakeNightGuider.Calibrating, "the flip to start the new calibration");
            await Task.Delay(Hold);
            Assert.That(night.Frames, Has.Count.EqualTo(FramesBeforeFlip), "no frame is exposed while the guider calibrates");
            Assert.That(night.Guider.Calibrated, Is.False, "the calibration from the old side is gone");
            night.FinishTheGuidersCalibration();
            await TheRestOfTheRunAsync(night);

            Assert.That(night.Guider!.Commands, Is.EqualTo(new[] { Stop, Loop, FindStar, GuideWithANewCalibration }),
                "one start with a new calibration; the earlier calibration is not asked for when that works");
            Assert.That(night.Guider.Calibrated, Is.True);
            Assert.That(night.Timeline, Is.EqualTo(Frames(FramesBeforeFlip)
                .Concat(ToGuider(Stop)).Concat(OnMount(FlipWithPierSideWrite)).Concat(Recovery)
                .Concat(ToGuider(Loop, FindStar, GuideWithANewCalibration, "calibrated"))
                .Concat(Frames(FramesInAll - FramesBeforeFlip))));
            AssertOneFlip(night, FlipWithPierSideWrite);
            Assert.That(night.Frames.Select(f => f.Guiding), Is.All.True);
            Assert.That(night.Notifications.Select(n => n.Title), Is.EqualTo(AnnouncedThenAskedToConfirm), "no guider warning");
        }

        [Test]
        public async Task When_the_new_calibration_is_refused_the_flip_puts_the_earlier_one_back_guides_on_it_and_warns() {
            // A Simple Mode plan turns RecalibrateGuider on at its flip trigger; the profile's own
            // setting stays at its default.
            await using var night = await FlipNightRig.ConnectAsync(AGuidedNight() with { RecalibrateGuiderAtFlip = true });
            night.Guider!.RefuseGuide("Calibration failed: the star did not move enough");

            await RunToTheEndAsync(night);

            Assert.That(night.Guider.Commands, Is.EqualTo(new[] {
                Stop, Loop, FindStar, RefusedGuideWithANewCalibration, RestoreCalibration, GuideOnTheCalibrationItHas,
            }));
            Assert.That(night.Guider.Calibrated, Is.True, "the earlier calibration is back in use");
            Assert.That(night.Timeline.Skip(FramesBeforeFlip).First(), Is.EqualTo("guider " + Stop));
            Assert.That(night.Timeline.TakeLast(FramesInAll - FramesBeforeFlip + 1), Is.EqualTo(
                ToGuider(GuideOnTheCalibrationItHas).Concat(Frames(FramesInAll - FramesBeforeFlip))),
                "guiding was back before the next frame");
            AssertOneFlip(night, FlipWithPierSideWrite);
            Assert.That(night.Frames.Select(f => f.Guiding), Is.All.True);

            var warning = night.Notifications.Single(n => n.Title == CalibrationFailedTitle);
            Assert.That(warning.Severity, Is.EqualTo(NotificationSeverity.Warning));
            Assert.That(warning.Message, Does.Contain("earlier calibration"));
            Assert.That(night.Store.GetSafetyPolicies().FirstFlipCompletedUtc, Is.Not.Null, "the completed flip is on record");
        }

        [Test]
        public async Task A_flip_does_not_go_back_to_a_calibration_from_before_the_rotator_turned_and_the_run_waits() {
            // #2360 — thin cloud after the flip: no guide star, two times. The guider still holds the calibration then.
            await using var night = await FlipNightRig.ConnectAsync(AGuidedNight() with { RecalibrateGuiderAtFlip = true });
            night.Store.PutPhd2Settings(night.Store.GetPhd2Settings() with { GuiderSetupType = "oag" });
            var service = (GuiderService)night.GuiderMediator!;
            double rotator = 10;
            service.RotatorMechanicalDeg = () => rotator;
            service.RecordCalibratedTonight();
            rotator = 40;
            const string NoStar = "failed to find a suitable guide star";
            const string ClearCalibration = "clear_calibration";
            night.Guider!.RefuseGuide(NoStar, times: 2);

            await night.StartAsync();
            await night.WaitForStateAsync(SequenceRunState.PausedAwaitingUser);

            Assert.That(night.Guider.Commands, Is.EqualTo(new[] {
                Stop, Loop, FindStar, RefusedGuideWithANewCalibration, ClearCalibration, RefusedGuideWithANewCalibration, ClearCalibration,
            }), night.TimelineText);
            Assert.That(night.Guider.Calibrated, Is.False, "nothing is left for a later start to guide on");
            Assert.That(night.Frames, Has.Count.EqualTo(FramesBeforeFlip), "no frame is taken");
            Assert.That(night.Notifications.Single(n => n.Title == GuidingDidNotComeBackTitle).Message, Does.Contain(
                $"guiding did not start again ({NoStar}; the old calibration no longer fits, because the rotator turned)"));
            Assert.That(night.Notifications.Select(n => n.Title), Has.None.EqualTo(CalibrationFailedTitle), "that one says it guides on the earlier calibration");
            night.Guider.ClearCommands();

            await night.Sequencer.ResumeAsync(night.SequenceId, null, null, CancellationToken.None);
            await night.WaitForStateAsync(SequenceRunState.Completed);

            Assert.That(night.Guider.Commands, Is.EqualTo(new[] { Loop, FindStar, GuideWithANewCalibration }), night.TimelineText);
            Assert.That(night.Frames.Select(f => f.Guiding), Is.All.True);
        }

        [TestCase(true)]
        [TestCase(false)]
        public async Task When_guiding_cannot_be_brought_back_the_run_waits_for_the_user_and_a_resume_does_not_flip_again(bool useSideOfPier) {
            // The new calibration is refused and the guider has no earlier one to put back. With NINA's
            // switch off the mount's side is not looked at, so only the trigger's own record of the flip
            // keeps the resumed run, still inside the flip window, from flipping a second time.
            await using var night = await FlipNightRig.ConnectAsync(AGuidedNight() with {
                RecalibrateGuiderAtFlip = true, GuiderHasSavedCalibration = false, UseSideOfPier = useSideOfPier,
            });
            night.Guider!.RefuseGuide("Calibration failed: the star did not move enough");
            var mountCommands = useSideOfPier ? FlipWithPierSideWrite : FlipByGoToAlone;

            await night.StartAsync();
            var paused = await night.WaitForStateAsync(SequenceRunState.PausedAwaitingUser);

            // The flip itself was good: the mount is on the new side, tracking, and was not parked.
            Assert.That(night.Mount.Commands, Is.EqualTo(mountCommands), "no park: the mount did flip");
            Assert.That(night.Mount.SideOfPier, Is.EqualTo(PierSide.pierEast));
            Assert.That(night.Mount.Tracking, Is.True);
            Assert.That(night.Mount.AtPark, Is.False);
            Assert.That(night.Guider.Commands, Is.EqualTo(new[] {
                Stop, Loop, FindStar, RefusedGuideWithANewCalibration, RestoreCalibration,
            }));
            Assert.That(night.Guider.IsGuiding, Is.False);

            // The run waits, and says why.
            Assert.That(paused.InstructionsCompleted, Is.EqualTo(FramesBeforeFlip));
            Assert.That(night.Frames, Has.Count.EqualTo(FramesBeforeFlip), "no frame while guiding is down");
            var alert = night.Notifications.Single(n => n.Title == GuidingDidNotComeBackTitle);
            Assert.That(alert.Severity, Is.EqualTo(NotificationSeverity.Critical));
            Assert.That(night.Notifications.Select(n => n.Title), Has.None.EqualTo(FlipNightRig.FailedTitle), "the flip is not called failed");

            // The user presses Resume. The window is still open (it closes 10 minutes past the meridian).
            // This case holds only that the resumed run does not flip again. What the guider is sent
            // after Resume, and that the frames left are guided, is held by
            // After_guiding_did_not_come_back_a_resume_exposes_no_frame_unguided.
            await night.Sequencer.ResumeAsync(night.SequenceId, null, null, CancellationToken.None);
            var done = await night.WaitForStateAsync(SequenceRunState.Completed);

            Assert.That(night.Mount.GoTos, Has.Count.EqualTo(1), "the resumed run did not flip the mount again: " + night.TimelineText);
            Assert.That(night.Mount.Commands, Is.EqualTo(mountCommands), "and sent the mount nothing more");
            Assert.That(night.Frames.Skip(FramesBeforeFlip).Select(f => f.Side), Is.All.EqualTo(PierSide.pierEast));
            Assert.That(night.Frames.Skip(FramesBeforeFlip).First().FromMeridian,
                Is.LessThan(TimeSpan.FromMinutes(night.FlipSettings.MaxMinutesAfterMeridian - 2)),
                "the resumed run met boundaries inside the flip window");
            Assert.That(done.InstructionsCompleted, Is.EqualTo(FramesInAll));
        }

        [Test]
        public async Task A_flip_calibrates_the_guider_again_while_nobody_knows_whether_it_reverses_Dec() {
            await using var night = await FlipNightRig.ConnectAsync(AGuidedNight() with { FlipReversesDec = null });

            await night.StartAsync();
            var settled = await night.WaitForTheRunToSettleAsync();

            Assert.That(settled.State, Is.EqualTo(SequenceRunState.Completed), night.TimelineText);
            Assert.That(night.Guider!.Commands, Is.EqualTo(new[] { Stop, Loop, FindStar, GuideWithANewCalibration }), night.TimelineText);
            Assert.That(night.Frames.Select(f => f.Guiding), Is.All.True);
        }

        // The profile's setting: not set (the default, the guider keeps its own calibration) and "full"
        // (calibrate again). Neither is a Simple Mode plan: the flip trigger does not recalibrate.
        [TestCase(null)]
        [TestCase("full")]
        public async Task When_the_guider_refuses_to_start_after_the_flip_no_frame_is_exposed_unguided_and_the_user_is_told(string? guiderRecal) {
            await using var night = await FlipNightRig.ConnectAsync(AGuidedNight() with { GuiderRecal = guiderRecal });
            // The guider's answer to "guide" after the flip, as when its camera or mount link has dropped.
            // The flip asks twice (the start and one more try) and both are refused.
            night.Guider!.RefuseGuide(EquipmentNotConnected, times: 2);
            var refusedGuide = FakeNightGuider.Guide(recalibrate: guiderRecal == "full", refused: true);

            await night.StartAsync();
            var settled = await night.WaitForTheRunToSettleAsync();

            var what = $"run {settled.State}; frames: {night.Frames.Count}; " +
                $"notifications: [{string.Join(" | ", night.Notifications.Select(n => n.Severity + ": " + n.Title))}]. Night: {night.TimelineText}";
            // The flip itself was good: the mount is on the new side, tracking, and was not parked.
            Assert.That(night.Mount.Commands, Is.EqualTo(FlipWithPierSideWrite), "no park: the mount did flip. " + what);
            Assert.That(night.Mount.SideOfPier, Is.EqualTo(PierSide.pierEast));
            Assert.That(night.Mount.Tracking, Is.True);
            Assert.That(night.Mount.AtPark, Is.False);
            Assert.That(night.Guider.Commands, Is.EqualTo(new[] { Stop, Loop, FindStar, refusedGuide, refusedGuide }), what);
            Assert.That(night.Guider.IsGuiding, Is.False);

            // No frame without guiding, and the run waits and says why.
            Assert.That(night.Frames, Has.Count.EqualTo(FramesBeforeFlip), "no frame while guiding is down. " + what);
            Assert.That(night.Frames.Select(f => f.Guiding), Is.All.True);
            Assert.That(settled.State, Is.EqualTo(SequenceRunState.PausedAwaitingUser), what);
            var alert = night.Notifications.Single(n => n.Title == GuidingDidNotComeBackTitle);
            Assert.That(alert.Severity, Is.EqualTo(NotificationSeverity.Critical));
            Assert.That(alert.Message, Does.Contain("camera or mount is not connected"), "the alert says why, in plain words");
            Assert.That(alert.Message, Does.Contain("Check the guider, then press Resume"), "and what to do");
            Assert.That(night.Notifications.Select(n => n.Title), Has.None.EqualTo(FlipNightRig.FailedTitle), "the flip is not called failed");
        }

        [Test]
        public async Task After_guiding_did_not_come_back_the_user_starts_guiding_and_presses_Resume_and_every_frame_left_is_guided() {
            // What the alert and the run status tell the user to do, walked to the end of the night.
            await using var night = await FlipNightRig.ConnectAsync(AGuidedNight());
            night.Guider!.RefuseGuide(EquipmentNotConnected, times: 2);
            var refusedGuide = FakeNightGuider.Guide(recalibrate: false, refused: true);

            await night.StartAsync();
            var paused = await night.WaitForStateAsync(SequenceRunState.PausedAwaitingUser);

            // The run state a client reads says what to do, and so does the alert.
            Assert.That(paused.CurrentInstructionDescription,
                Is.EqualTo("Guiding did not come back after the flip — check the guider, then press Resume"), night.TimelineText);
            var alert = night.Notifications.Single(n => n.Title == GuidingDidNotComeBackTitle);
            Assert.That(alert.Message, Does.Contain("Check the guider, then press Resume"));
            Assert.That(alert.Message, Does.Contain("Ara starts guiding again before the next frame"));
            Assert.That(night.Frames, Has.Count.EqualTo(FramesBeforeFlip));
            var mountCommandsAtThePause = night.Mount.Commands.ToArray();

            // The user starts guiding (through the guider service, as the app does), then presses Resume.
            // Resume would start guiding itself (After_guiding_did_not_come_back_a_resume_exposes_no_frame_unguided);
            // a guider the user already started is left to guide on.
            Assert.That(await night.GuiderMediator!.StartGuidingAsync(false, new Progress<ApplicationStatus>(_ => { }), CancellationToken.None).Guides(), Is.True,
                "the user's own guiding start works");
            night.Guider.Settled();
            Assert.That(night.Guider.IsGuiding, Is.True);
            await night.Sequencer.ResumeAsync(night.SequenceId, null, null, CancellationToken.None);
            var done = await night.WaitForStateAsync(SequenceRunState.Completed);

            Assert.That(done.InstructionsCompleted, Is.EqualTo(FramesInAll), night.TimelineText);
            Assert.That(night.Frames, Has.Count.EqualTo(FramesInAll));
            Assert.That(night.Frames.Select(f => f.Guiding), Is.All.True, "every frame of the night was guided");
            Assert.That(night.Frames.Skip(FramesBeforeFlip).Select(f => f.Side), Is.All.EqualTo(PierSide.pierEast));
            Assert.That(night.Guider.Commands, Is.EqualTo(new[] {
                Stop, Loop, FindStar, refusedGuide, refusedGuide, GuideOnTheCalibrationItHas,
            }), "the flip's two asks, then the user's start; the resumed run sends the guider nothing");
            Assert.That(night.Mount.Commands, Is.EqualTo(mountCommandsAtThePause), "no second flip and no other mount command after Resume");
            Assert.That(night.Mount.GoTos, Has.Count.EqualTo(1));
            Assert.That(night.Mount.AtPark, Is.False);
            Assert.That(night.Notifications.Count(n => n.Title == GuidingDidNotComeBackTitle), Is.EqualTo(1), "one alert");
        }

        // #1134 — the driver says "east" from the meridian on, and the guider, which asks the driver, would turn its calibration
        // over on a mount that did not flip. What it calibrates now it keeps as "east", so the flip leaves that one wrong.
        [Test]
        public async Task Guiding_that_starts_again_on_a_plan_held_past_the_meridian_calibrates_there_and_again_after_the_late_flip() {
            await using var night = await FlipNightRig.ConnectAsync(new FlipNightPlan(FakeGemBehaviour.HourAngle, TimeSpan.FromMinutes(-10)) {
                RealGuider = true, StallAfterFrame = FramesBeforeFlip, StallUntil = TimeSpan.FromMinutes(20), PauseDuringFrame = FramesBeforeFlip,
            });
            await night.StartAsync();
            await night.WaitForStateAsync(SequenceRunState.Paused);
            Assert.That(night.Mount.SideOfPier, Is.EqualTo(PierSide.pierEast), "what the driver says");
            Assert.That(night.Mount.MechanicalSide, Is.EqualTo(PierSide.pierWest), "where the mount is");
            var framesBefore = night.Frames.Count;

            await night.GuiderMediator!.StopGuidingAsync(CancellationToken.None);
            night.Guider!.ClearCommands();
            // As the star-lost recovery and the guiding restore start it, before the run goes on.
            Assert.That(await night.GuiderMediator.StartGuidingAsync(false, new Progress<ApplicationStatus>(_ => { }), CancellationToken.None).Guides(), Is.True);
            night.Guider.Settled();
            Assert.That(night.Guider.Commands[^1], Is.EqualTo(GuideWithANewCalibration), "held past the meridian");
            night.Guider.ClearCommands();

            await night.Sequencer.ResumeAsync(night.SequenceId, null, null, CancellationToken.None);
            await night.WaitForStateAsync(SequenceRunState.Completed);

            Assert.That(night.Mount.GoTos, Has.Count.EqualTo(1), night.TimelineText);
            Assert.That(night.Guider.Commands, Is.EqualTo(new[] { Stop, Loop, FindStar, GuideWithANewCalibration }), "after the late flip");
            Assert.That(night.Frames.Skip(framesBefore).Select(f => f.MechanicalSide), Is.All.EqualTo(PierSide.pierEast));
            Assert.That(night.Frames.Select(f => f.Guiding), Is.All.True, night.TimelineText);
        }

        [Test]
        public async Task When_the_mount_is_parked_while_the_run_waits_for_guiding_Resume_takes_no_frame_until_it_is_unparked_and_then_goes_back_to_the_target() {
            // Guiding does not come back after a good flip and nobody answers: the unattended shutdown parks the
            // mount (here through the mount service, as the shutdown does). In the morning the user starts
            // guiding and presses Resume with the mount still parked, then unparks it and presses Resume again.
            await using var night = await FlipNightRig.ConnectAsync(AGuidedNight() with { TargetBlock = true, MountOwnFlipLimit = TimeSpan.FromMinutes(5) });
            night.Guider!.RefuseGuide(EquipmentNotConnected, times: 2);
            await night.StartAsync();
            await night.WaitForStateAsync(SequenceRunState.PausedAwaitingUser);
            var framesAtThePause = night.Frames.Count;
            Assert.That(night.Mount.AtPark, Is.False, "precondition: the flip worked and the mount was left tracking");

            Assert.That(await night.Telescope.ParkTelescope(new Progress<ApplicationStatus>(_ => { }), MoveAsker.Session, CancellationToken.None), Is.True);
            Assert.That(night.Mount.AtPark, Is.True);
            Assert.That(await night.GuiderMediator!.StartGuidingAsync(false, new Progress<ApplicationStatus>(_ => { }), CancellationToken.None).Guides(), Is.True);
            night.Guider.Settled();
            var goTosBefore = night.Mount.GoTos.Count;
            await night.Sequencer.ResumeAsync(night.SequenceId, null, null, CancellationToken.None);
            var held = await night.RunStateAsync();

            Assert.That(held.State, Is.EqualTo(SequenceRunState.PausedAwaitingUser), night.TimelineText);
            Assert.That(held.CurrentInstructionDescription,
                Is.EqualTo(MeridianFlipTrigger.GuidingLostRestLine(new TelescopeInfo { Connected = true, AtPark = true })));
            Assert.That(night.Frames, Has.Count.EqualTo(framesAtThePause), "no frame on the parked mount: " + night.TimelineText);
            Assert.That(night.Mount.AtPark, Is.True, "a park Ara did not make is not undone");
            Assert.That(night.Mount.GoTos, Has.Count.EqualTo(goTosBefore));

            // The user unparks the mount and presses Resume. A real mount then points at its park position;
            // this simulated one parks where it points, so the mount service sends it to the pole first.
            await night.UnparkAndTrackAsync();
            Assert.That(await night.Telescope.SlewToCoordinatesAsync(
                new Coordinates(Angle.ByHours(FlipNightRig.TargetRaHours), Angle.ByDegree(85), Epoch.J2000), MoveAsker.Session, CancellationToken.None), Is.True);
            goTosBefore = night.Mount.GoTos.Count;
            await night.Sequencer.ResumeAsync(night.SequenceId, null, null, CancellationToken.None);
            var done = await night.WaitForStateAsync(SequenceRunState.Completed);

            Assert.That(night.Frames, Has.Count.EqualTo(FramesInAll), night.TimelineText);
            var since = night.Mount.GoTos.Skip(goTosBefore).ToList();
            Assert.That(since, Is.Not.Empty, "Resume went back to the target before the first frame: " + night.TimelineText);
            Assert.That(since[0].RaHours, Is.EqualTo(FlipNightRig.TargetRaHours).Within(0.05), "back to the plan's target");
            Assert.That(since[0].DecDeg, Is.EqualTo(FlipNightRig.TargetDecDeg).Within(0.5));
            Assert.That(night.Frames.Skip(framesAtThePause).Select(f => f.AtPark), Is.All.False, "no frame on a parked mount");
            Assert.That(night.Frames.Skip(framesAtThePause).Select(f => f.Side), Is.All.EqualTo(PierSide.pierEast));
            Assert.That(night.Frames.Skip(framesAtThePause).Select(f => f.Guiding), Is.All.True, "the user started guiding");
            Assert.That(night.Notifications.Count(n => n.Title == SequencerService.GuidingLostRecoveredTitle), Is.EqualTo(1), "the user is told: " + night.TimelineText + " | " + string.Join(" | ", night.Notifications.Select(n => n.Title)));
            Assert.That(night.Notifications.Count(n => n.Title == FlipNightRig.FailedTitle), Is.Zero, "the flip did not fail");
            Assert.That(done.State, Is.EqualTo(SequenceRunState.Completed));
        }

        [Test]
        public async Task When_the_mount_kept_tracking_on_the_target_while_the_run_waited_for_guiding_Resume_does_not_take_it_back_first() {
            // The same night with a target, but nothing parks the mount: Resume is the usual one (its own
            // re-centre), with no go-to back to the target before it.
            await using var night = await FlipNightRig.ConnectAsync(AGuidedNight() with { TargetBlock = true, MountOwnFlipLimit = TimeSpan.FromMinutes(5) });
            night.Guider!.RefuseGuide(EquipmentNotConnected, times: 2);
            await night.StartAsync();
            await night.WaitForStateAsync(SequenceRunState.PausedAwaitingUser);
            var entriesAtThePause = night.Timeline.Count;
            Assert.That(await night.GuiderMediator!.StartGuidingAsync(false, new Progress<ApplicationStatus>(_ => { }), CancellationToken.None).Guides(), Is.True);
            night.Guider.Settled();

            await night.Sequencer.ResumeAsync(night.SequenceId, null, null, CancellationToken.None);
            await night.WaitForStateAsync(SequenceRunState.Completed);

            var sinceThePause = night.Timeline.Skip(entriesAtThePause).Where(e => e.StartsWith("mount ", StringComparison.Ordinal) || e == "resume recentre").ToList();
            Assert.That(sinceThePause, Is.EqualTo(UsualResumeRecentre), "only the usual Resume's re-centre: " + night.TimelineText);
            Assert.That(night.Notifications.Count(n => n.Title == SequencerService.GuidingLostRecoveredTitle), Is.Zero);
            Assert.That(night.Frames.Select(f => f.Guiding), Is.All.True);
        }

        [TestCase(null)]
        [TestCase("full")]
        public async Task When_the_guider_refuses_the_start_once_after_the_flip_it_is_asked_again_and_the_run_goes_on_guided(string? guiderRecal) {
            await using var night = await FlipNightRig.ConnectAsync(AGuidedNight() with { GuiderRecal = guiderRecal });
            night.Guider!.RefuseGuide(EquipmentNotConnected);
            var recalibrate = guiderRecal == "full";

            await RunToTheEndAsync(night);

            Assert.That(night.Guider.Commands, Is.EqualTo(new[] {
                Stop, Loop, FindStar, FakeNightGuider.Guide(recalibrate, refused: true), FakeNightGuider.Guide(recalibrate),
            }), night.TimelineText);
            AssertOneFlip(night, FlipWithPierSideWrite);
            Assert.That(night.Frames.Select(f => f.Guiding), Is.All.True, "every frame was exposed with the guider guiding");
            Assert.That(night.Notifications.Select(n => n.Title), Is.EqualTo(AnnouncedThenAskedToConfirm), "a retry that worked is not an alert");
        }

        [Test]
        public async Task On_a_night_with_two_targets_a_guider_that_refuses_at_the_second_flip_only_stops_the_run_there() {
            // Every target of a night can need its own flip. Two target blocks, each with its own trigger:
            // the first is flipped 5.5 minutes past its meridian and guiding comes back; the second crosses
            // the meridian 10 minutes later and is flipped at its ninth frame, and there the guider refuses.
            // (The mount's own flip limit, 5 minutes, keeps the first go-to on the side the mount is on.)
            // The profile's flips are confirmed: on this rig the write that records a first flip maps the
            // store onto the profile again and loses the guider program's port, which the store does not hold.
            var firstTarget = new[] { 2, 2 };
            var secondTarget = new[] { 9, 3 };
            const int framesBeforeTheSecondFlip = 4 + 8;
            await using var night = await FlipNightRig.ConnectAsync(AGuidedNight() with {
                TargetBlock = true, FilterFrames = firstTarget, MountOwnFlipLimit = TimeSpan.FromMinutes(5), FirstFlipConfirmed = true,
                MoreTargets = new[] { new FlipNightTarget(TimeSpan.FromMinutes(10), secondTarget) },
            });
            // From the second flip's own "stop" on, the guider refuses every start.
            var stops = 0;
            night.Guider!.CommandReceived += command => {
                if (command == Stop && Interlocked.Increment(ref stops) == 2) {
                    night.Guider.RefuseGuide(EquipmentNotConnected, times: 2);
                }
            };

            await night.StartAsync();
            // Two flips and three guiding starts, each with the guider client's real-time waits: about
            // 16 s on a quiet machine, so this night gets more than the rig's usual 30 s.
            var settled = await night.WaitForAsync(
                s => s.State is SequenceRunState.Completed or SequenceRunState.Failed or SequenceRunState.Stopped or SequenceRunState.PausedAwaitingUser,
                "the run to end or to wait for the user", TimeSpan.FromSeconds(90));

            var what = $"run {settled.State}; frames: {night.Frames.Count}; guider was sent: [{string.Join(", ", night.Guider.Commands)}]. Night: {night.TimelineText}";
            var refusedGuide = FakeNightGuider.Guide(recalibrate: false, refused: true);
            Assert.That(night.Guider.Commands, Is.EqualTo(new[] {
                Stop, Loop, FindStar, GuideOnTheCalibrationItHas, // the first target's flip: guiding came back
                Stop, Loop, FindStar, refusedGuide, refusedGuide, // the second target's flip
            }), what);
            Assert.That(settled.State, Is.EqualTo(SequenceRunState.PausedAwaitingUser), what);
            Assert.That(night.Frames, Has.Count.EqualTo(framesBeforeTheSecondFlip), "no frame after the second flip. " + what);
            Assert.That(night.Frames.Select(f => f.Guiding), Is.All.True, "every frame of the night was guided. " + what);
            Assert.That(night.Notifications.Count(n => n.Title == GuidingDidNotComeBackTitle), Is.EqualTo(1), "one alert, at the flip where guiding stayed down");
            Assert.That(night.Notifications.Select(n => n.Title), Has.None.EqualTo(FlipNightRig.FailedTitle));
            // Both flips were good: the second target's frames before its flip were on the first side, and
            // the mount is on the other side now, tracking, not parked.
            Assert.That(night.Frames.Skip(4).Select(f => f.MechanicalSide), Is.All.EqualTo(PierSide.pierWest));
            Assert.That(night.Mount.MechanicalSide, Is.EqualTo(PierSide.pierEast));
            Assert.That(night.Mount.Tracking, Is.True);
            Assert.That(night.Mount.AtPark, Is.False);
        }

        [Test]
        public async Task On_a_Simple_Mode_plan_a_guider_that_refuses_on_both_calibrations_stops_the_run_and_the_alert_gives_its_reason() {
            // A Simple Mode plan turns RecalibrateGuider on at its flip trigger. Its two asks are a new
            // calibration and then the earlier one; the guider refuses both, as when its camera or mount
            // link has dropped.
            await using var night = await FlipNightRig.ConnectAsync(AGuidedNight() with { RecalibrateGuiderAtFlip = true });
            night.Guider!.RefuseGuide(EquipmentNotConnected, times: 2);

            await night.StartAsync();
            var settled = await night.WaitForTheRunToSettleAsync();

            var what = $"run {settled.State}; frames: {night.Frames.Count}; " +
                $"notifications: [{string.Join(" | ", night.Notifications.Select(n => n.Severity + ": " + n.Title))}]. Night: {night.TimelineText}";
            Assert.That(night.Guider.Commands, Is.EqualTo(new[] {
                Stop, Loop, FindStar, RefusedGuideWithANewCalibration, RestoreCalibration, FakeNightGuider.Guide(recalibrate: false, refused: true),
            }), "two asks, and no third. " + what);
            Assert.That(night.Mount.Commands, Is.EqualTo(FlipWithPierSideWrite), "no park: the mount did flip. " + what);
            Assert.That(night.Mount.Tracking, Is.True);
            Assert.That(night.Mount.AtPark, Is.False);
            Assert.That(night.Frames, Has.Count.EqualTo(FramesBeforeFlip), "no frame while guiding is down. " + what);
            Assert.That(settled.State, Is.EqualTo(SequenceRunState.PausedAwaitingUser), what);
            var alert = night.Notifications.Single(n => n.Title == GuidingDidNotComeBackTitle);
            Assert.That(alert.Severity, Is.EqualTo(NotificationSeverity.Critical));
            Assert.That(alert.Message, Does.Contain("on a new calibration or on an earlier one (the guider's camera or mount is not connected)"),
                "the alert gives the guider's reason, in plain words");
            Assert.That(alert.Message, Does.Contain("Check the guider, then press Resume"), "and what to do");
            Assert.That(night.Notifications.Select(n => n.Title), Has.None.EqualTo(FlipNightRig.FailedTitle), "the flip is not called failed");
        }

        [Test]
        public async Task When_the_guiders_link_drops_during_the_flip_slew_the_flip_waits_for_the_guiders_own_recovery_and_the_run_goes_on_guided() {
            // The real guider service, its own recovery after a lost link, and the real guider client:
            // the guider program drops the link while the mount slews, and keeps listening. The recovery
            // reconnects about a second later. The flip waits for it and then starts guiding as always.
            await using var night = await FlipNightRig.ConnectAsync(AGuidedNight() with { FirstFlipConfirmed = true });
            var dropped = 0;
            night.Mount.CommandReceived += command => {
                if (command != "goto" || Interlocked.Exchange(ref dropped, 1) == 1) {
                    return;
                }
                night.Guider!.Server.DropConnections();
                // The mount holds its answer until the guider service has seen the drop, so the flip
                // meets a link that is known to be down and no timing decides the night.
                var waited = Stopwatch.StartNew();
                while (night.GuiderMediator!.GetReading().Connected && waited.Elapsed < TimeSpan.FromSeconds(10)) {
                    Thread.Sleep(10);
                }
            };

            await night.StartAsync();
            var done = await night.WaitForAsync(
                s => s.State is SequenceRunState.Completed or SequenceRunState.Failed or SequenceRunState.Stopped or SequenceRunState.PausedAwaitingUser,
                "the run to end or to wait for the user", TimeSpan.FromSeconds(90));

            var what = $"run {done.State}; guider was sent: [{string.Join(", ", night.Guider!.Commands)}]; " +
                $"notifications: [{string.Join(" | ", night.Notifications.Select(n => n.Title))}]. Night: {night.TimelineText}";
            Assert.That(dropped, Is.EqualTo(1), "the link was dropped. " + what);
            Assert.That(done.State, Is.EqualTo(SequenceRunState.Completed), what);
            Assert.That(done.InstructionsCompleted, Is.EqualTo(FramesInAll));
            // The flip's own stop, then what the guider service sends on a new link, then the guiding
            // start of any flip: one "guide", asked after the link was back.
            Assert.That(night.Guider.Commands[0], Is.EqualTo(Stop), what);
            Assert.That(night.Guider.Commands.TakeLast(3), Is.EqualTo(new[] { Loop, FindStar, GuideOnTheCalibrationItHas }), what);
            Assert.That(night.Guider.Commands.Count(c => c.StartsWith("guide ", StringComparison.Ordinal)), Is.EqualTo(1), what);
            AssertOneFlip(night, FlipWithPierSideWrite);
            Assert.That(night.Frames.Select(f => f.Guiding), Is.All.True, "every frame was exposed with the guider guiding. " + what);
            // The guider's own recovery ran to its end: it was not cut short by another connect.
            Assert.That(night.Notifications.Select(n => n.Title), Has.Member("Guider reconnected automatically"), what);
            Assert.That(night.Notifications.Select(n => n.Title), Has.None.EqualTo(GuidingDidNotComeBackTitle), what);
        }

        // ---- Resume after "Guiding did not come back after the flip" (#1589) ---------------------------
        // The flip itself was good: the mount is on the new side and tracking. Only guiding is owed.

        private const string GuidingDidNotStartAgainTitle = MeridianFlipExecutor.GuidingNotRestartedTitle;
        private const string CalibrationRefused = "Calibration failed: the star did not move enough";

        // A Simple Mode plan's flip whose new calibration was refused, on a guider with no earlier
        // calibration to put back: the run waits for the user with the guider stopped.
        private static async Task<FlipNightRig> ANightWhoseGuidingDidNotComeBackAsync(bool useSideOfPier = true, int refusals = 1) {
            var night = await FlipNightRig.ConnectAsync(AGuidedNight() with {
                RecalibrateGuiderAtFlip = true, GuiderHasSavedCalibration = false, UseSideOfPier = useSideOfPier,
            });
            try {
                night.Guider!.RefuseGuide(CalibrationRefused, refusals);
                await night.StartAsync();
                await night.WaitForStateAsync(SequenceRunState.PausedAwaitingUser);
                Assert.That(night.Frames, Has.Count.EqualTo(FramesBeforeFlip), "precondition: two frames before the flip");
                Assert.That(night.Frames.Select(f => f.Guiding), Is.All.True, "precondition: the run was guided");
                Assert.That(night.Guider.IsGuiding, Is.False, "precondition: guiding did not come back");
                Assert.That(night.Mount.GoTos, Has.Count.EqualTo(1), "precondition: the mount flipped");
                return night;
            } catch {
                await night.DisposeAsync();
                throw;
            }
        }

        // The real resume path. Returns once the run has ended or waits for the user again.
        private static async Task<SequenceRunStateDto> ResumeAndWaitAsync(FlipNightRig night) {
            var pausesBefore = night.Events.Count(e => e == "sequence.paused");
            await night.Sequencer.ResumeAsync(night.SequenceId, null, null, CancellationToken.None);
            return await night.WaitForAsync(
                s => s.State is SequenceRunState.Completed or SequenceRunState.Failed or SequenceRunState.Stopped
                    || (s.State == SequenceRunState.PausedAwaitingUser && night.Events.Count(e => e == "sequence.paused") > pausesBefore),
                "the resumed run to end or to wait for the user again", TimeSpan.FromSeconds(60));
        }

        private static string Describe(FlipNightRig night, SequenceRunStateDto after, int guiderMessagesBefore, int notificationsBefore) =>
            $"run {after.State} (\"{after.CurrentInstructionDescription}\"); " +
            $"sent to the guider after Resume: [{string.Join(", ", night.Guider!.Commands.Skip(guiderMessagesBefore))}]; " +
            $"new messages after Resume: [{string.Join(" | ", night.Notifications.Skip(notificationsBefore).Select(n => n.Severity + ": " + n.Title))}]; frames: " +
            string.Join(", ", night.Frames.Select(f => string.Create(System.Globalization.CultureInfo.InvariantCulture,
                $"#{f.Number} at {f.FromMeridian.TotalMinutes:F1} min{(f.Guiding ? "" : " unguided")}"))) +
            ". Night: " + night.TimelineText;

        [TestCase(true)]
        [TestCase(false)]
        public async Task After_guiding_did_not_come_back_a_resume_exposes_no_frame_unguided(bool useSideOfPier) {
            // The guider refused one time only: it starts when it is asked again.
            await using var night = await ANightWhoseGuidingDidNotComeBackAsync(useSideOfPier);
            var guiderMessagesBefore = night.Guider!.Commands.Count;
            var notificationsBefore = night.Notifications.Count;
            var mountCommandsBefore = night.Mount.Commands.Count;

            // The user presses Resume.
            var after = await ResumeAndWaitAsync(night);

            var told = Describe(night, after, guiderMessagesBefore, notificationsBefore);
            var unguided = night.Frames.Skip(FramesBeforeFlip).Count(f => !f.Guiding);
            Assert.That(unguided, Is.Zero, "frames exposed unguided after Resume, on a run that started guided: " + told);
            Assert.That(after.State, Is.EqualTo(SequenceRunState.Completed), told);
            Assert.That(night.Frames, Has.Count.EqualTo(FramesInAll), told);
            // The plan recalibrates at a flip, so guiding comes back the same way after Resume.
            Assert.That(night.Guider.Commands.Skip(guiderMessagesBefore), Is.EqualTo(new[] { Loop, FindStar, GuideWithANewCalibration }), told);
            Assert.That(night.Mount.Commands, Has.Count.EqualTo(mountCommandsBefore), "the mount is sent nothing: it had flipped. " + told);
            Assert.That(night.Notifications.Skip(notificationsBefore).Select(n => n.Title), Has.None.EqualTo(GuidingDidNotStartAgainTitle), told);
        }

        [Test]
        public async Task A_guider_that_still_refuses_after_resume_holds_the_run_again_and_the_next_resume_brings_guiding_back() {
            await using var night = await ANightWhoseGuidingDidNotComeBackAsync(refusals: 2);
            var guiderMessagesBefore = night.Guider!.Commands.Count;
            var notificationsBefore = night.Notifications.Count;

            // First tap: the guider refuses again.
            var again = await ResumeAndWaitAsync(night);

            var told = Describe(night, again, guiderMessagesBefore, notificationsBefore);
            Assert.That(again.State, Is.EqualTo(SequenceRunState.PausedAwaitingUser), "the run waits for the user again: " + told);
            Assert.That(night.Frames, Has.Count.EqualTo(FramesBeforeFlip), "no frame is exposed unguided: " + told);
            Assert.That(again.CurrentInstructionDescription,
                Is.EqualTo($"Guiding did not start ({CalibrationRefused}) — check the guider, then press Resume to try again"), "the Run tab says why");
            var alert = night.Notifications.Skip(notificationsBefore).Single(n => n.Title == GuidingDidNotStartAgainTitle);
            Assert.That(alert.Severity, Is.EqualTo(NotificationSeverity.Critical));
            Assert.That(alert.Message, Does.Contain(CalibrationRefused));
            Assert.That(night.Mount.AtPark, Is.False, "the mount is left tracking on the new side");
            Assert.That(night.Mount.Tracking, Is.True);

            // Nothing but the user's own tap takes the run on from here: the daemon's own resume
            // (weather cleared, the guider's link came back) does not.
            Assert.That(await night.Sequencer.ResumeRunsAsync(new[] { night.SequenceId }, CancellationToken.None), Is.Zero);
            Assert.That((await night.RunStateAsync()).State, Is.EqualTo(SequenceRunState.PausedAwaitingUser));
            Assert.That(night.Frames, Has.Count.EqualTo(FramesBeforeFlip));

            // Second tap: the guider starts.
            var done = await ResumeAndWaitAsync(night);

            told = Describe(night, done, guiderMessagesBefore, notificationsBefore);
            Assert.That(done.State, Is.EqualTo(SequenceRunState.Completed), told);
            Assert.That(night.Frames.Skip(FramesBeforeFlip).Select(f => f.Guiding), Is.All.True, told);
            Assert.That(night.Frames, Has.Count.EqualTo(FramesInAll), told);
            Assert.That(night.Guider.Commands.Skip(guiderMessagesBefore), Is.EqualTo(new[] {
                Loop, FindStar, RefusedGuideWithANewCalibration, RestoreCalibration, // the first tap
                Loop, FindStar, GuideWithANewCalibration, // the second
            }), "one try for each tap: " + told);
            Assert.That(night.Mount.GoTos, Has.Count.EqualTo(1), "and the mount was not flipped again: " + told);
            Assert.That(night.Notifications.Count(n => n.Title == GuidingDidNotStartAgainTitle), Is.EqualTo(1), "one alert, for the try that failed");
        }

        // A good flip, guiding does not come back; the first Resume finds the guider still refusing, so
        // the run waits again with "Guiding did not start again", whose alert offers "Do not resume
        // guiding". The mount is parked while the run waits (the unattended shutdown, the user, the
        // weather reaction). The user sets "Do not resume guiding" and taps Resume: no frame is taken on
        // the parked mount. With and without a target block on the plan.
        [TestCase(false)]
        [TestCase(true)]
        public async Task After_guiding_does_not_start_at_a_resume_a_park_while_the_run_waits_takes_no_frame_also_with_do_not_resume_guiding(bool targetBlock) {
            await using var night = await FlipNightRig.ConnectAsync(AGuidedNight() with {
                TargetBlock = targetBlock, MountOwnFlipLimit = targetBlock ? TimeSpan.FromMinutes(5) : TimeSpan.Zero,
            });
            night.Guider!.RefuseGuide(EquipmentNotConnected, times: 4);
            await night.StartAsync();
            await night.WaitForStateAsync(SequenceRunState.PausedAwaitingUser);
            Assert.That(night.Frames, Has.Count.EqualTo(FramesBeforeFlip), "precondition: " + night.TimelineText);
            Assert.That(night.Mount.AtPark, Is.False, "precondition: the flip worked");
            var guiderMessagesBefore = night.Guider.Commands.Count;
            var notificationsBefore = night.Notifications.Count;

            var second = await ResumeAndWaitAsync(night);
            var told = Describe(night, second, guiderMessagesBefore, notificationsBefore);
            Assert.That(second.State, Is.EqualTo(SequenceRunState.PausedAwaitingUser), "precondition: " + told);
            Assert.That(second.CurrentInstructionDescription, Does.StartWith("Guiding did not start"), "precondition: " + told);
            Assert.That(night.Notifications.Last(n => n.Title == GuidingDidNotStartAgainTitle).Message, Does.Contain("Do not resume guiding"),
                "precondition: the alert offers carrying on unguided");

            Assert.That(await night.Telescope.ParkTelescope(new Progress<ApplicationStatus>(_ => { }), MoveAsker.Session, CancellationToken.None), Is.True, "precondition: the park worked");
            night.Store.PutSafetyPolicies(night.Store.GetSafetyPolicies() with { MeridianGuiderRecal = "skip" });
            guiderMessagesBefore = night.Guider.Commands.Count;
            notificationsBefore = night.Notifications.Count;

            var held = await ResumeAndWaitAsync(night);

            told = Describe(night, held, guiderMessagesBefore, notificationsBefore);
            Assert.That(night.Frames, Has.Count.EqualTo(FramesBeforeFlip), "no frame on the parked mount: " + told);
            Assert.That(held.State, Is.EqualTo(SequenceRunState.PausedAwaitingUser), told);
            Assert.That(held.CurrentInstructionDescription,
                Is.EqualTo(MeridianFlipTrigger.GuidingLostRestLine(new TelescopeInfo { Connected = true, AtPark = true })), "the Run tab says the mount is parked: " + told);
            Assert.That(night.Mount.AtPark, Is.True, "a park Ara did not make is not undone");

            // The user unparks the mount and taps Resume: the run finishes unguided, as the setting says.
            await night.UnparkAndTrackAsync();
            var done = await ResumeAndWaitAsync(night);

            told = Describe(night, done, guiderMessagesBefore, notificationsBefore);
            Assert.That(done.State, Is.EqualTo(SequenceRunState.Completed), told);
            Assert.That(night.Frames, Has.Count.EqualTo(FramesInAll), told);
            Assert.That(night.Frames.Skip(FramesBeforeFlip).Select(f => f.AtPark), Is.All.False, told);
            Assert.That(night.Guider.Commands.Skip(guiderMessagesBefore), Is.Empty, "\"Do not resume guiding\" starts nothing: " + told);
        }

        [Test]
        public async Task After_guiding_did_not_come_back_a_resume_on_a_mount_the_user_parked_waits_and_says_the_mount_is_parked() {
            // The flip was good and only guiding is owed. The user parks the mount while the run waits,
            // then taps Resume: no guiding, and no frame, on a parked mount.
            await using var night = await ANightWhoseGuidingDidNotComeBackAsync();
            var guiderMessagesBefore = night.Guider!.Commands.Count;
            var notificationsBefore = night.Notifications.Count;
            Assert.That(await night.Telescope.ParkTelescope(new Progress<ApplicationStatus>(_ => { }), MoveAsker.Session, CancellationToken.None), Is.True, "precondition: the park worked");
            Assert.That(night.Telescope.GetInfo().AtPark, Is.True, "precondition: the mount service reads parked");

            var again = await ResumeAndWaitAsync(night);

            var told = Describe(night, again, guiderMessagesBefore, notificationsBefore);
            Assert.That(again.State, Is.EqualTo(SequenceRunState.PausedAwaitingUser), "the run waits for the user again: " + told);
            Assert.That(night.Frames, Has.Count.EqualTo(FramesBeforeFlip), "no frame on the parked mount: " + told);
            // Resume holds the run itself (the park is not Ara's to undo), so the gate never opens.
            Assert.That(again.CurrentInstructionDescription,
                Is.EqualTo(MeridianFlipTrigger.GuidingLostRestLine(new TelescopeInfo { Connected = true, AtPark = true })), told);
            Assert.That(night.Guider.Commands.Skip(guiderMessagesBefore), Is.Empty, "the guider is not asked to guide a parked mount: " + told);
            var alert = night.Notifications.Skip(notificationsBefore).Single(n => n.Title == SequencerService.FlipHoldTitle);
            Assert.That(alert.Message, Does.Contain("parked").And.Not.Contain("Do not resume guiding"),
                "carrying on unguided is not offered: the frames would be taken at the park position");

            // The user unparks and taps Resume again: guiding comes back and the run finishes guided.
            await night.UnparkAndTrackAsync();
            var done = await ResumeAndWaitAsync(night);

            told = Describe(night, done, guiderMessagesBefore, notificationsBefore);
            Assert.That(done.State, Is.EqualTo(SequenceRunState.Completed), told);
            Assert.That(night.Frames, Has.Count.EqualTo(FramesInAll), told);
            Assert.That(night.Frames.Skip(FramesBeforeFlip).Select(f => f.Guiding), Is.All.True, told);
            Assert.That(night.Frames.Select(f => f.AtPark), Is.All.False, told);
        }

        // (a Simple Mode plan: the trigger recalibrates; otherwise "Guiding after flip" = recalibrate)
        // A plan with a target. The flip fails and parks the mount. The user unparks, starts guiding by
        // hand and taps Resume. Resume's own go-to takes the mount back to the target, onto the other
        // side: the guider is stopped before that move and calibrates again after it.
        [TestCase(true)]
        [TestCase(false)]
        public async Task A_guider_the_user_started_is_stopped_before_Resume_moves_the_mount_and_calibrates_again_after_the_move(bool simpleModePlan) {
            // The mount's own limit is 5.7 minutes past the meridian: two minutes after the failed flip the
            // target is past it in the mount's frame, so Resume's go-to brings the mount out on the other side.
            await using var night = await FlipNightRig.ConnectAsync(AGuidedNight() with {
                MountOwnFlipLimit = TimeSpan.FromMinutes(5.7),
                TargetBlock = true,
                RecalibrateGuiderAtFlip = simpleModePlan,
                GuiderRecal = simpleModePlan ? null : "full",
            });
            await night.StartAsync();
            await night.WaitForStateAsync(SequenceRunState.PausedAwaitingUser);
            Assert.That(night.Mount.AtPark, Is.True, "precondition: the failed flip parked the mount");
            Assert.That(night.Guider!.IsGuiding, Is.False, "precondition: the failed flip stopped the guider");
            var sideBefore = night.Mount.SideOfPier;
            await night.UnparkAndTrackAsync();
            Assert.That(await night.GuiderMediator!.StartGuidingAsync(forceCalibration: false, new Progress<ApplicationStatus>(_ => { }), CancellationToken.None).Guides(),
                Is.True, "precondition: the user's own start worked");
            Assert.That(night.Guider.IsGuiding, Is.True, "precondition: the guider is guiding");
            night.Clock.Advance(TimeSpan.FromMinutes(2));
            var guiderMessagesBefore = night.Guider.Commands.Count;
            var notificationsBefore = night.Notifications.Count;
            var entriesBefore = night.Timeline.Count;

            var done = await ResumeAndWaitAsync(night);

            var told = Describe(night, done, guiderMessagesBefore, notificationsBefore);
            var sinceResume = night.Timeline.Skip(entriesBefore).ToList();
            Assert.That(done.State, Is.EqualTo(SequenceRunState.Completed), told);
            Assert.That(night.Mount.SideOfPier, Is.Not.EqualTo(sideBefore), "precondition: Resume's go-to took the mount to the other side. " + told);
            var firstMove = sinceResume.IndexOf("mount goto");
            Assert.That(firstMove, Is.GreaterThan(0), "precondition: Resume moved the mount. " + told);
            Assert.That(sinceResume.Take(firstMove), Has.Some.EqualTo("guider " + Stop), "the guider is stopped before the mount moves: " + told);
            Assert.That(night.Guider.Commands.Skip(guiderMessagesBefore), Is.EqualTo(new[] { Stop, Loop, FindStar, GuideWithANewCalibration }),
                "one stop, then the flip's own step with a new calibration: " + told);
            Assert.That(sinceResume.IndexOf("guider " + GuideWithANewCalibration), Is.GreaterThan(sinceResume.LastIndexOf("mount goto")),
                "the calibration is made where the mount ended up: " + told);
            Assert.That(sinceResume.IndexOf("guider " + GuideWithANewCalibration), Is.LessThan(sinceResume.IndexOf("frame")), "and before the first frame: " + told);
            Assert.That(night.Frames.Skip(FramesBeforeFlip).Select(f => f.Guiding), Is.All.True, told);
        }

        // The same night with "Guiding after flip" set to "Do not resume guiding": the guider the user
        // started is stopped before Resume's go-to and nothing starts it again, so the alert says so.
        [Test]
        public async Task With_do_not_resume_guiding_a_guider_the_user_started_is_stopped_for_Resumes_go_to_and_the_alert_says_it_stays_stopped() {
            await using var night = await FlipNightRig.ConnectAsync(AGuidedNight() with {
                MountOwnFlipLimit = TimeSpan.FromMinutes(5.7),
                TargetBlock = true,
                GuiderRecal = "skip",
            });
            await night.StartAsync();
            await night.WaitForStateAsync(SequenceRunState.PausedAwaitingUser);
            Assert.That(night.Mount.AtPark, Is.True, "precondition: the failed flip parked the mount");
            await night.UnparkAndTrackAsync();
            Assert.That(await night.GuiderMediator!.StartGuidingAsync(forceCalibration: false, new Progress<ApplicationStatus>(_ => { }), CancellationToken.None).Guides(),
                Is.True, "precondition: the user's own start worked");
            night.Clock.Advance(TimeSpan.FromMinutes(2));
            var guiderMessagesBefore = night.Guider!.Commands.Count;
            var notificationsBefore = night.Notifications.Count;

            var done = await ResumeAndWaitAsync(night);

            var told = Describe(night, done, guiderMessagesBefore, notificationsBefore);
            Assert.That(done.State, Is.EqualTo(SequenceRunState.Completed), told);
            Assert.That(night.Guider.Commands.Skip(guiderMessagesBefore), Is.EqualTo(new[] { Stop }), "stopped before the move, and not started again: " + told);
            var alert = night.Notifications.Skip(notificationsBefore).Single(n => n.Title == SequencerService.FlipRecoveredTitle);
            Assert.That(alert.Message, Is.EqualTo("Ara went back to the target. " + SequencerService.GuidingStoppedNotRestartedSentence),
                "the user is told that guiding stays stopped: " + told);
            Assert.That(night.Frames.Skip(FramesBeforeFlip).Select(f => f.Guiding), Is.All.False, "the frames left are unguided, as the alert says: " + told);
        }

        [Test]
        public async Task When_the_user_started_guiding_by_hand_a_resume_sends_the_guider_nothing() {
            await using var night = await ANightWhoseGuidingDidNotComeBackAsync();
            // The user starts guiding in the guider's own way before pressing Resume.
            Assert.That(await night.GuiderMediator!.StartGuidingAsync(forceCalibration: false, new Progress<ApplicationStatus>(_ => { }), CancellationToken.None).Guides(),
                Is.True, "precondition: the user's own start worked");
            Assert.That(night.Guider!.IsGuiding, Is.True, "precondition: the guider is guiding");
            var guiderMessagesBefore = night.Guider.Commands.Count;
            var notificationsBefore = night.Notifications.Count;

            var done = await ResumeAndWaitAsync(night);

            var told = Describe(night, done, guiderMessagesBefore, notificationsBefore);
            Assert.That(done.State, Is.EqualTo(SequenceRunState.Completed), told);
            Assert.That(night.Guider.Commands.Skip(guiderMessagesBefore), Is.Empty,
                "no second start, no star pick and no new calibration over the user's own: " + told);
            Assert.That(night.Frames.Skip(FramesBeforeFlip).Select(f => f.Guiding), Is.All.True, told);
            Assert.That(night.Mount.GoTos, Has.Count.EqualTo(1), told);
        }

        [Test]
        public async Task While_guiding_is_brought_back_a_second_resume_starts_nothing_more_and_a_pause_is_kept() {
            await using var night = await ANightWhoseGuidingDidNotComeBackAsync();
            var guiderMessagesBefore = night.Guider!.Commands.Count;
            var notificationsBefore = night.Notifications.Count;
            night.Guider.HoldCalibration = true; // the new calibration runs until the test says it is done

            await night.Sequencer.ResumeAsync(night.SequenceId, null, null, CancellationToken.None);
            await WaitForTheGuiderAsync(night, g => g.State == FakeNightGuider.Calibrating, "Resume to start the new calibration");
            var calibrating = await night.RunStateAsync();
            // The step's own "Recalibrating the guider", then the start's "Guider - Calibrating" once the guider says so.
            Assert.That(calibrating.CurrentInstructionDescription, Is.EqualTo("Recalibrating the guider").Or.EndsWith("Calibrating"),
                "the Run tab shows the guider at work: " + Describe(night, calibrating, guiderMessagesBefore, notificationsBefore));

            // A second tap on Resume, then a Pause, while the guider calibrates.
            await night.Sequencer.ResumeAsync(night.SequenceId, null, null, CancellationToken.None);
            await night.Sequencer.PauseAsync(night.SequenceId, null, CancellationToken.None);
            await Task.Delay(Hold);
            Assert.That(night.Frames, Has.Count.EqualTo(FramesBeforeFlip), "no frame is exposed while the guider calibrates");
            night.FinishTheGuidersCalibration();
            var paused = await night.WaitForAsync(s => s.State == SequenceRunState.Paused, "the Pause to land once guiding is back", TimeSpan.FromSeconds(60));

            var told = Describe(night, paused, guiderMessagesBefore, notificationsBefore);
            Assert.That(night.Frames, Has.Count.EqualTo(FramesBeforeFlip), "the Pause was kept: " + told);
            Assert.That(night.Guider.IsGuiding, Is.True, "and guiding was not cut short by it: " + told);
            Assert.That(night.Guider.Commands.Skip(guiderMessagesBefore), Is.EqualTo(new[] { Loop, FindStar, GuideWithANewCalibration }),
                "the second tap started nothing more: " + told);

            var done = await ResumeAndWaitAsync(night);

            told = Describe(night, done, guiderMessagesBefore, notificationsBefore);
            Assert.That(done.State, Is.EqualTo(SequenceRunState.Completed), told);
            Assert.That(night.Frames.Skip(FramesBeforeFlip).Select(f => f.Guiding), Is.All.True, told);
            Assert.That(night.Guider.Commands.Skip(guiderMessagesBefore), Is.EqualTo(new[] { Loop, FindStar, GuideWithANewCalibration }),
                "guiding was owed one time and paid one time: " + told);
        }

        [Test]
        public async Task With_the_guider_set_to_skip_the_flip_stops_guiding_and_sends_the_guider_nothing_more() {
            await using var night = await FlipNightRig.ConnectAsync(AGuidedNight() with { GuiderRecal = "skip" });

            await RunToTheEndAsync(night);

            Assert.That(night.Guider!.Commands, Is.EqualTo(new[] { Stop }));
            Assert.That(night.Timeline, Is.EqualTo(Frames(FramesBeforeFlip)
                .Concat(ToGuider(Stop)).Concat(OnMount(FlipWithPierSideWrite)).Concat(Recovery)
                .Concat(Frames(FramesInAll - FramesBeforeFlip))));
            AssertOneFlip(night, FlipWithPierSideWrite);
            Assert.That(night.Frames.Take(FramesBeforeFlip).Select(f => f.Guiding), Is.All.True);
            Assert.That(night.Frames.Skip(FramesBeforeFlip).Select(f => f.Guiding), Is.All.False, "skip means the rest of the run is unguided");
        }

        [Test]
        public async Task A_guider_that_is_connected_but_not_guiding_is_sent_nothing_by_the_flip() {
            // An unguided plan on a rig whose guider is connected: the flip must not start a guiding
            // session, or a calibration, that nobody asked for.
            await using var night = await FlipNightRig.ConnectAsync(AGuidedNight() with { Guiding = false });

            await RunToTheEndAsync(night);

            Assert.That(night.Guider!.Commands, Is.Empty);
            Assert.That(night.Guider.State, Is.EqualTo(FakeNightGuider.Stopped));
            Assert.That(night.Timeline, Is.EqualTo(Frames(FramesBeforeFlip)
                .Concat(OnMount(FlipWithPierSideWrite)).Concat(Recovery)
                .Concat(Frames(FramesInAll - FramesBeforeFlip))));
            AssertOneFlip(night, FlipWithPierSideWrite);
        }
    }
}
