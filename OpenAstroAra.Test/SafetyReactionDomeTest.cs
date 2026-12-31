#region "copyright"

/*
    Copyright (c) 2026 - present Open Astro contributors

    This Source Code Form is subject to the terms of the Mozilla Public
    License, v. 2.0. If a copy of the MPL was not distributed with this
    file, You can obtain one at http://mozilla.org/MPL/2.0/.
*/

#endregion "copyright"

using Moq;
using NUnit.Framework;
using OpenAstroAra.Core.Model;
using OpenAstroAra.Equipment.Interfaces;
using OpenAstroAra.Sequencer.Connections;
using OpenAstroAra.Server.Contracts;
using OpenAstroAra.Server.Contracts.Refusals;
using OpenAstroAra.Server.Services;
using System;
using System.Collections.Generic;
using System.Linq;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Test {

    /// <summary>#1901 — "Pause + park + close dome" closes the dome on a parked mount only, and Ara never opens it.</summary>
    [TestFixture]
    public class SafetyReactionDomeTest {

        private DomeRigForSafety rig = null!;

        [SetUp]
        public void SetUp() => rig = new DomeRigForSafety();

        [TearDown]
        public void TearDown() => rig.Dispose();

        private const string FirstAlert = "Unsafe — sequence paused, mount parking";
        private const string Resumed = "Safe again — sequence resumed";
        private static readonly string[] ParkThenClose = [
            "park", "told: " + FirstAlert, "mount reads parked", "close", "told: " + SafetyReactionService.DomeClosedTitle,
        ];
        private static readonly string[] CloseOnly = ["close"];
        private static readonly string[] CloseTwice = ["close", "close"];
        private static readonly string[] ParkOnly = ["park"];
        private static readonly string[] ParkUnparkResume = ["park", "unpark", "resume"];
        private static readonly string[] ParkParkClose = ["park", "park", "close"];
        private static readonly string[] ParkUnparkPark = ["park", "unpark", "park"];

        private static Task AWhileAsync() => DomeRigForSafety.AWhileAsync();

        private NotificationDto Told(string title) => rig.Notices.Single(n => n.Title == title);

        // ─── closing ───

        [Test]
        public async Task The_dome_closes_after_the_mount_reads_parked_and_the_first_alert_does_not_wait() {
            rig.ReadsUntilParked = 8; // the mount takes a while

            await rig.CloseForTheWeatherAsync();
            await rig.WeatherAsync(safe: false);
            await AWhileAsync();

            Assert.That(rig.Log, Is.EqualTo(ParkThenClose), "in this order, and nothing twice");
            Assert.That(Told(FirstAlert).Message, Does.Contain("The dome closes when the mount is parked.").And.Contain("open the dome and press Resume"));
            Assert.That(Told(FirstAlert).Message, Does.Not.Contain("auto-resume"), "with a dome the person takes the plan on");
            var closed = Told(SafetyReactionService.DomeClosedTitle);
            Assert.That(closed.Message, Is.EqualTo("Conditions turned unsafe (safety monitor reports unsafe), so Ara parked the mount and closed the dome."));
            Assert.That((closed.Severity, closed.RelatedEntityId), Is.EqualTo((NotificationSeverity.Warning, NotificationConditions.Unsafe)));
        }

        [TestCase("refused", "its position is unverified")]
        [TestCase("failed", "telescope is not connected")]
        [TestCase("never parks", "did not report that it is parked")]
        [TestCase("does not answer", "did not report that it is parked")]
        [TestCase("stopped", "Stop Mount")]
        public async Task The_dome_stays_open_and_the_person_is_told_when_the_mount_is_not_known_to_be_parked(string how, string why) {
            rig.ReadsUntilParked = int.MaxValue;
            rig.Safety.ParkedLimit = TimeSpan.FromMilliseconds(200);
            switch (how) {
                case "refused": rig.ParkThrows = () => new RefusalException(RefusalCatalog.MountPositionUnverified, "Verify the position."); break;
                case "failed": rig.ParkThrows = () => new InvalidOperationException("telescope is not connected"); break;
                case "does not answer": rig.MountSilent = true; break;
                case "stopped": rig.MountStoppedBy = MountStopReasons.UserRequest; break;
            }

            await rig.WeatherAsync(safe: false);
            await rig.ToldAsync(SafetyReactionService.DomeStillOpenTitle);
            await AWhileAsync();

            Assert.That(rig.DomeCommands, Is.Empty, "a dome never closes on a mount that is not known to be parked");
            var told = Told(SafetyReactionService.DomeStillOpenTitle);
            Assert.That(told.Severity, Is.EqualTo(NotificationSeverity.Critical));
            Assert.That(told.Message, Does.Contain(why).And.Contain("Go to the rig"));
        }

        [TestCase(false, "it left its park")]
        [TestCase(null, "it does not answer")]
        public async Task The_park_is_read_again_right_before_the_dome_closes(bool? lastRead, string why) {
            var reads = 0;
            rig.Telescope.Setup(t => t.ReadParkedNowAsync(It.IsAny<CancellationToken>())).ReturnsAsync(() => ++reads <= 2 ? true : lastRead);

            await rig.WeatherAsync(safe: false);
            await rig.ToldAsync(SafetyReactionService.DomeStillOpenTitle);

            Assert.That(rig.DomeCommands, Is.Empty);
            Assert.That(Told(SafetyReactionService.DomeStillOpenTitle).Message, Does.Contain(why));
        }

        [Test]
        public async Task A_shutter_that_fails_once_is_closed_by_the_second_try() {
            var tries = 0;
            rig.ShutterFails = _ => ++tries == 1 ? new InvalidOperationException("a hiccup") : null;

            await rig.CloseForTheWeatherAsync();

            Assert.That(rig.DomeCommands, Is.EqualTo(CloseTwice));
            Assert.That(rig.Titles, Does.Not.Contain(SafetyReactionService.DomeNotClosedTitle));
        }

        [TestCase(true)]
        [TestCase(false)]
        public async Task A_shutter_that_does_not_close_gets_one_quick_second_try_and_then_the_person_is_told(bool failsQuickly) {
            rig.ShutterFails = _ => new SequenceEntityFailedException("dome.shutter.close failed", new InvalidOperationException("the motor is blocked"));
            if (!failsQuickly) {
                rig.Safety.QuickFailure = TimeSpan.Zero;
            }

            await rig.WeatherAsync(safe: false);
            await rig.ToldAsync(SafetyReactionService.DomeNotClosedTitle);
            await rig.WeatherAsync(safe: false);
            await AWhileAsync();

            Assert.That(rig.DomeCommands, Is.EqualTo(failsQuickly ? CloseTwice : CloseOnly), "and never again in this bad weather");
            var told = Told(SafetyReactionService.DomeNotClosedTitle);
            Assert.That(told.Severity, Is.EqualTo(NotificationSeverity.Critical));
            Assert.That(told.Message, Does.Contain("the motor is blocked.").And.Contain("close it by hand"));
        }

        [Test]
        public async Task Safe_again_before_the_mount_is_parked_leaves_the_dome_open() {
            rig.ReadsUntilParked = int.MaxValue;
            await rig.WeatherAsync(safe: false);
            await AWhileAsync();

            await rig.WeatherAsync(safe: true);
            rig.MountParked = true;
            await rig.ToldAsync(Resumed);
            await AWhileAsync();

            Assert.That(rig.DomeCommands, Is.Empty);
            Assert.That(rig.Commands, Is.EqualTo(ParkUnparkResume), "the dome is open, so the plan goes on by itself");
        }

        // A poll comes every 10 s, and a reaction can take longer: it stops guiding and the routines before it parks.
        [Test]
        public async Task Safe_while_the_reaction_still_runs_leaves_the_dome_open_and_the_next_rain_closes_it([Values] bool autoResume, [Values] bool withDome) {
            (rig.AutoResume, rig.DomeConnected) = (autoResume, withDome);
            var theMountAnswers = await rig.UnsafeWithASlowParkAsync();
            await rig.WeatherAsync(safe: true);
            await AWhileAsync();
            Assert.That(rig.Commands, Is.EqualTo(ParkOnly), "the reaction in hand ends first");
            await theMountAnswers();
            if (autoResume) {
                await rig.ToldAsync(Resumed);
            }
            await AWhileAsync();

            Assert.That(rig.Commands, Is.EqualTo(autoResume ? ParkUnparkResume : ParkOnly), "the dome stays open in good weather");
            Assert.That(rig.Safety.IsHoldingRig, Is.False);

            await rig.WeatherAsync(safe: false);
            Assert.That(rig.Commands.Count(c => c == "park"), Is.EqualTo(2));
            if (withDome) {
                await rig.ToldAsync(SafetyReactionService.DomeClosedTitle);
                Assert.That(rig.DomeCommands, Is.EqualTo(CloseOnly));
            }
        }

        [Test]
        public async Task Safe_for_a_moment_while_the_reaction_still_runs_keeps_neither_the_dome_open_nor_the_plan_forgotten() {
            rig.AutoResume = false;
            var theMountAnswers = await rig.UnsafeWithASlowParkAsync();
            await rig.WeatherAsync(safe: true);
            await rig.WeatherAsync(safe: false);
            await theMountAnswers();
            await rig.ToldAsync(SafetyReactionService.DomeClosedTitle);
            Assert.That(rig.Log, Is.EqualTo(ParkThenClose));

            await rig.WeatherAsync(safe: true);
            await rig.ToldAsync(SafetyReactionService.OpenTheDomeTitle);
            Assert.That(Told(SafetyReactionService.OpenTheDomeTitle).Message, Does.Contain("then press Resume"), "the plan still waits for the person");
        }

        [Test]
        public async Task Rain_right_after_a_safe_reading_does_not_wait_for_an_automatic_resume() {
            await rig.CloseForTheWeatherAsync();
            rig.Shutter = DomeShutter.Open;
            rig.Safety.ResumeDelayFromMinutes = _ => TimeSpan.FromMinutes(30);
            var sent = new TaskCompletionSource();
            rig.SafeIsSent = () => sent.Task;
            var safe = rig.WeatherAsync(safe: true);
            var theMountAnswers = await rig.UnsafeWithASlowParkAsync();
            sent.SetResult(); // the safe reading arms its countdown only now
            await safe;
            await theMountAnswers();

            await DomeRigForSafety.UntilAsync(() => rig.DomeCommands.Count == 2, "the dome to close again");
        }

        [Test]
        public async Task A_shutter_that_closes_already_finishes_when_it_turns_safe([Values] bool autoResume) {
            rig.AutoResume = autoResume;
            var arrived = new TaskCompletionSource();
            rig.Moving = () => arrived.Task;
            await rig.WeatherAsync(safe: false);
            await DomeRigForSafety.UntilAsync(() => rig.Shutter == DomeShutter.Closing, "the shutter to move");

            await rig.WeatherAsync(safe: true);
            await AWhileAsync();
            Assert.That(rig.Safety.DomeInTheWay(), Is.EqualTo(SafetyReactionService.DomeNotFullyOpenLine));
            arrived.SetResult();
            await rig.ToldAsync(SafetyReactionService.OpenTheDomeTitle);

            Assert.That(rig.DomeCommands, Is.EqualTo(CloseOnly));
            Assert.That(rig.Shutter, Is.EqualTo(DomeShutter.Closed));
            Assert.That(rig.Titles[^2], Is.EqualTo(SafetyReactionService.DomeClosedTitle), "said before \"open the dome\", not after it");
        }

        [Test]
        public async Task A_closed_dome_gets_no_command() {
            rig.Shutter = DomeShutter.Closed;
            await rig.WeatherAsync(safe: false);
            await AWhileAsync();

            Assert.That(rig.Commands, Is.EqualTo(ParkOnly));
            Assert.That(rig.Notices.Single().Message, Does.Contain("The dome is closed."));
        }

        [Test]
        public async Task A_dome_that_answers_again_within_the_limit_is_closed() {
            (rig.DomeConnected, rig.DomeLost) = (false, true);
            await rig.WeatherAsync(safe: false);
            await AWhileAsync();
            Assert.That(Told(FirstAlert).Message, Does.Contain("no contact with the dome"));

            rig.DomeConnected = true;
            await rig.ToldAsync(SafetyReactionService.DomeClosedTitle);
        }

        [Test]
        public async Task A_dome_that_stays_out_of_reach_sends_the_person_to_it() {
            (rig.DomeConnected, rig.DomeLost) = (false, true);
            rig.Safety.ParkedLimit = TimeSpan.FromMilliseconds(100);
            await rig.WeatherAsync(safe: false);
            await rig.ToldAsync(SafetyReactionService.DomeNotClosedTitle);
            rig.DomeConnected = true;
            await rig.WeatherAsync(safe: false);
            await AWhileAsync();

            Assert.That(Told(SafetyReactionService.DomeNotClosedTitle).Severity, Is.EqualTo(NotificationSeverity.Critical));
            Assert.That(Told(SafetyReactionService.DomeNotClosedTitle).Message, Does.Contain("no contact with the dome").And.Contain("close the dome by hand"));
            Assert.That(rig.DomeCommands, Is.Empty, "the person may stand beside it by now");
        }

        // ─── Emergency Stop, the shutdown ladder, a restart ───

        [TestCase("Emergency Stop", "Emergency Stop was pressed")]
        [TestCase("the ladder", "the rig is shutting down")]
        [TestCase("the ladder stopped a routine", "the rig is shutting down")]
        [TestCase("the computer goes down", "the rig is shutting down")]
        public async Task After_an_emergency_stop_or_in_a_shutdown_the_dome_does_not_close(string what, string why) {
            rig.ReadsUntilParked = int.MaxValue;
            await rig.WeatherAsync(safe: false);
            await AWhileAsync();

            switch (what) {
                case "Emergency Stop": rig.EmergencyStop(); break;
                case "the ladder": rig.LadderRuns = true; break;
                case "the ladder stopped a routine": rig.MountStoppedBy = MountStopReasons.Shutdown; break;
                default: rig.Host.Commit(); break;
            }
            rig.MountParked = true;
            await rig.ToldAsync(SafetyReactionService.DomeStillOpenTitle);
            rig.LadderRuns = false;
            await AWhileAsync();

            Assert.That(rig.DomeCommands, Is.Empty);
            Assert.That(Told(SafetyReactionService.DomeStillOpenTitle).Message, Does.Contain(why));
        }

        // The stop comes after the look for a shutdown and before the look for who stopped the mount.
        [Test]
        public async Task A_shutdown_that_stops_the_mount_between_two_looks_is_named_as_the_shutdown() {
            rig.Telescope.Setup(t => t.ReadParkedNowAsync(It.IsAny<CancellationToken>())).ReturnsAsync(() => {
                rig.MountStoppedBy = MountStopReasons.Shutdown;
                return false;
            });
            await rig.WeatherAsync(safe: false);
            await rig.ToldAsync(SafetyReactionService.DomeStillOpenTitle);

            Assert.That(Told(SafetyReactionService.DomeStillOpenTitle).Message, Does.Contain("the rig is shutting down"));
        }

        // #2500 — the gear must not stay open to the rain. Until then an Emergency Stop stopped this shutter too.
        [Test]
        public async Task An_emergency_stop_while_the_shutter_closes_lets_it_finish_and_nothing_moves_it_again() {
            var arrives = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
            rig.Moving = () => arrives.Task;
            await rig.WeatherAsync(safe: false);
            await DomeRigForSafety.UntilAsync(() => rig.Shutter == DomeShutter.Closing, "the shutter to move");

            rig.EmergencyStop();
            await AWhileAsync();
            Assert.That(rig.Shutter, Is.EqualTo(DomeShutter.Closing));
            arrives.SetResult();
            await rig.ToldAsync(SafetyReactionService.DomeClosedTitle);
            await rig.WeatherAsync(safe: false);
            await AWhileAsync();

            Assert.That(rig.DomeCommands, Is.EqualTo(CloseOnly));
        }

        // The mount is asked once more before the close, and that can take a while.
        [Test]
        public async Task An_emergency_stop_during_the_last_look_at_the_mount_keeps_the_closing_from_beginning() {
            var reads = 0;
            rig.Telescope.Setup(t => t.ReadParkedNowAsync(It.IsAny<CancellationToken>())).ReturnsAsync(() => {
                if (++reads == 3) {
                    rig.EmergencyStop();
                }
                return true;
            });
            await rig.WeatherAsync(safe: false);
            await rig.ToldAsync(SafetyReactionService.DomeNotClosedTitle);

            Assert.That(rig.DomeCommands, Is.Empty);
            Assert.That(Told(SafetyReactionService.DomeNotClosedTitle).Message, Does.Contain("Emergency Stop was pressed"));
        }

        [Test]
        public async Task After_a_restart_of_the_daemon_good_weather_moves_nothing() {
            await rig.CloseForTheWeatherAsync();
            var before = rig.Log.Count;
            rig.Restart();

            await rig.WeatherAsync(safe: true);
            await AWhileAsync();

            Assert.That(rig.Log.Skip(before), Is.Empty);
        }

        // The reaction starts anew with the daemon, as on a rig without a dome: it parks, and then the dome closes.
        [Test]
        public async Task After_a_restart_of_the_daemon_in_bad_weather_the_reaction_runs_again() {
            rig.ReadsUntilParked = int.MaxValue;
            await rig.WeatherAsync(safe: false);
            rig.Restart();
            Assert.That(rig.DomeCommands, Is.Empty);
            rig.ReadsUntilParked = 1;

            await rig.CloseForTheWeatherAsync();
            Assert.That(rig.Commands, Is.EqualTo(ParkParkClose));
        }

        [Test]
        public async Task A_restart_of_the_daemon_ends_a_closing_that_waits() {
            rig.ReadsUntilParked = int.MaxValue;
            await rig.WeatherAsync(safe: false);
            rig.Safety.Dispose();
            rig.MountParked = true;
            await AWhileAsync();

            Assert.That(rig.DomeCommands, Is.Empty);
        }

        // ─── a rig without a dome, and the other policies ───

        [TestCase("park_only")]
        [TestCase("abort_and_park")]
        [TestCase("ignore")]
        public async Task The_other_policies_leave_the_dome_alone(string policy) {
            rig.OnUnsafe = policy;
            rig.MountParked = true;
            await rig.WeatherAsync(safe: false);
            await AWhileAsync();
            await rig.WeatherAsync(safe: true);
            await AWhileAsync();

            Assert.That(rig.DomeCommands, Is.Empty);
            Assert.That(rig.Notices.Single().Message, Does.Not.Contain("dome"));
        }

        [TestCase("park_only")]
        [TestCase("abort_and_park")]
        public async Task With_the_other_policies_no_plan_waits_so_a_lost_source_brings_no_notice(string policy) {
            rig.OnUnsafe = policy;
            await rig.WeatherAsync(safe: false);
            rig.MonitorLost = true;
            for (var i = 0; i < 5; i++) {
                await rig.WeatherAsync(safe: null);
            }
            rig.MonitorLost = false;
            await rig.WeatherAsync(safe: null);
            Assert.That(rig.Notices, Has.Count.EqualTo(1), "the first alert alone");

            await rig.WeatherAsync(safe: false);
            Assert.That(rig.Notices, Has.Count.EqualTo(2), "the next bad weather is heard");
        }

        [TestCase("no dome")]
        [TestCase("disconnected by the person")]
        [TestCase("no shutter")]
        public async Task A_rig_with_no_dome_to_close_goes_on_by_itself_as_before(string how) {
            rig.DomeConnected = how == "no shutter";
            rig.DomeHasShutter = false;
            rig.Shutter = how == "no shutter" ? DomeShutter.None : DomeShutter.Closed; // what a shutterless dome reads
            if (how == "no dome") {
                rig.Restart(dome: () => null);
            }

            await rig.WeatherAsync(safe: false);
            await AWhileAsync();
            await rig.WeatherAsync(safe: true);
            await rig.ToldAsync(Resumed);

            Assert.That(rig.Commands, Is.EqualTo(ParkUnparkResume));
            Assert.That(rig.Notices[0].Message, Does.EndWith("the mount was told to park. It will auto-resume after conditions stay safe for 1 min."));
            Assert.That(rig.Notices.Select(n => n.Message + n.Title), Has.None.Contains("dome"));
            rig.Sequencer.Verify(s => s.MarkPausedBehindDomeAsync(It.IsAny<IReadOnlyCollection<Guid>>(), It.IsAny<CancellationToken>()), Times.Never, "Resume stays as it was");
        }

        // Taken for "no shutter", the dome stayed open in the rain and nobody heard of it.
        [Test]
        public async Task A_dome_that_has_not_said_whether_it_has_a_shutter_is_closed_once_it_says_so() {
            rig.DomeHasShutter = null;
            await rig.WeatherAsync(safe: false);
            await AWhileAsync();
            Assert.That(rig.Notices[0].Message, Does.Contain("Ara has no contact with the dome: check that it is closed."));
            Assert.That(rig.DomeCommands, Is.Empty);

            rig.DomeHasShutter = true;
            await rig.ToldAsync(SafetyReactionService.DomeClosedTitle);
            Assert.That(rig.DomeCommands.Single(), Is.EqualTo("close"));
        }

        [Test]
        public async Task A_dome_that_goes_away_before_its_close_is_named_as_out_of_contact() {
            rig.ShutterFails = _ => new EquipmentRefusedException(EquipmentRefusalCause.NotConnected, "gone");
            await rig.WeatherAsync(safe: false);
            await rig.ToldAsync(SafetyReactionService.DomeNotClosedTitle);
            Assert.That(Told(SafetyReactionService.DomeNotClosedTitle).Message, Does.Contain("the dome did not close: Ara lost contact with the dome."));
        }

        // ─── safe again ───

        [TestCase("closed", SafetyReactionService.DomeClosedLine)]
        [TestCase("opening", SafetyReactionService.DomeNotFullyOpenLine)]
        [TestCase("closing", SafetyReactionService.DomeNotFullyOpenLine)]
        [TestCase("error", SafetyReactionService.DomeNotFullyOpenLine)]
        [TestCase("none", SafetyReactionService.DomeNotFullyOpenLine)]
        [TestCase("does not say", SafetyReactionService.DomeNotFullyOpenLine)]
        [TestCase("out of reach", SafetyReactionService.DomeNotSeenLine)]
        [TestCase("disconnected since", SafetyReactionService.DomeNotSeenLine)]
        public async Task The_plan_goes_on_by_itself_only_under_a_dome_that_reads_fully_open(string dome, string line) {
            await rig.CloseForTheWeatherAsync();
            var before = rig.Commands.Count;
            rig.Shutter = dome switch {
                "opening" => DomeShutter.Opening,
                "closing" => DomeShutter.Closing,
                "error" => DomeShutter.Error,
                "none" => DomeShutter.None,
                "does not say" => DomeShutter.Unknown,
                _ => DomeShutter.Closed,
            };
            rig.DomeConnected = dome is not ("out of reach" or "disconnected since");
            rig.DomeLost = dome == "out of reach";

            await rig.WeatherAsync(safe: true);
            await rig.ToldAsync(SafetyReactionService.OpenTheDomeTitle);
            await rig.WeatherAsync(safe: true);
            await AWhileAsync();

            Assert.That(rig.Commands.Skip(before), Is.Empty, "the mount stays parked, and the plan paused");
            Assert.That(Told(SafetyReactionService.OpenTheDomeTitle).Message, Does.Contain(line).And.Contain("Ara never opens the dome").And.Not.Contain("parked"), "Ara does not know here where the mount is");
            Assert.That(rig.Safety.IsHoldingRig, Is.False, "the plan is the person's now");
            rig.Sequencer.Verify(s => s.MarkPausedBehindDomeAsync(It.Is<IReadOnlyCollection<Guid>>(ids => ids.Contains(rig.Run)), It.IsAny<CancellationToken>()), Times.AtLeastOnce);
        }

        [Test]
        public async Task A_dome_the_person_opened_in_time_lets_the_plan_go_on_by_itself() {
            await rig.CloseForTheWeatherAsync();
            rig.Shutter = DomeShutter.Open;
            var before = rig.Commands.Count;

            await rig.WeatherAsync(safe: true);
            await rig.ToldAsync(Resumed);

            Assert.That(rig.Commands.Skip(before), Is.EqualTo(ParkUnparkResume.Skip(1)));
        }

        [Test]
        public async Task A_dome_somebody_closes_while_the_mount_unparks_sends_it_back_to_its_park() {
            rig.ParkThrows = () => new InvalidOperationException("not yet"); // the dome stays open
            await rig.WeatherAsync(safe: false);
            await rig.ToldAsync(SafetyReactionService.DomeStillOpenTitle);
            rig.ParkThrows = null;
            rig.Note("park");
            rig.OnUnpark = () => rig.Shutter = DomeShutter.Closing;

            await rig.WeatherAsync(safe: true);
            await rig.ToldAsync(SafetyReactionService.OpenTheDomeTitle);

            Assert.That(rig.Commands, Is.EqualTo(ParkUnparkPark), "and the plan stays paused");
        }

        [Test]
        public async Task Without_auto_resume_the_person_hears_that_it_is_safe_and_the_dome_waits_for_them() {
            rig.AutoResume = false;
            await rig.CloseForTheWeatherAsync();
            await rig.WeatherAsync(safe: true);
            await rig.ToldAsync(SafetyReactionService.OpenTheDomeTitle);

            Assert.That(Told(SafetyReactionService.OpenTheDomeTitle).Message, Does.Contain(SafetyReactionService.DomeClosedLine));
        }

        [Test]
        public async Task With_no_plan_waiting_the_person_hears_only_that_they_can_open_the_dome() {
            rig.RunIsActive = false;
            await rig.CloseForTheWeatherAsync();
            Assert.That(Told(FirstAlert).Message, Does.Not.Contain("Resume"));

            await rig.WeatherAsync(safe: true);
            await rig.ToldAsync(SafetyReactionService.OpenTheDomeTitle);

            var told = Told(SafetyReactionService.OpenTheDomeTitle);
            Assert.That(told.Severity, Is.EqualTo(NotificationSeverity.Info));
            Assert.That(told.Message, Does.Not.Contain("Resume"));
        }

        [Test]
        public async Task A_plan_somebody_ended_in_the_rain_is_not_waited_for() {
            await rig.CloseForTheWeatherAsync();
            rig.RunIsActive = false;
            await rig.WeatherAsync(safe: true);
            await rig.ToldAsync(SafetyReactionService.OpenTheDomeTitle);

            Assert.That(Told(SafetyReactionService.OpenTheDomeTitle).Message, Does.Contain("It is safe again").And.Not.Contain("Resume").And.Not.Contain("plan"),
                "a plan the person paused themself may still wait");
        }

        [Test]
        public async Task Safe_after_a_monitor_that_was_gone_for_a_while_is_told_too() {
            await rig.CloseForTheWeatherAsync();
            rig.MonitorLost = true;
            await rig.WeatherAsync(safe: null);
            await rig.WeatherAsync(safe: true);
            await rig.ToldAsync(SafetyReactionService.OpenTheDomeTitle);

            rig.Shutter = DomeShutter.Open; // the person opens it, and it rains again
            await rig.WeatherAsync(safe: false);
            await DomeRigForSafety.UntilAsync(() => rig.DomeCommands.Count == 2, "the dome to close again");
        }

        [Test]
        public async Task A_monitor_that_misses_a_poll_while_the_automatic_resume_counts_down_does_not_silence_Ara([Values] bool withDome) {
            rig.DomeConnected = withDome;
            await rig.WeatherAsync(safe: false);
            if (withDome) {
                await rig.ToldAsync(SafetyReactionService.DomeClosedTitle);
            }
            rig.MonitorLost = true;
            rig.Safety.ResumeDelayFromMinutes = _ => TimeSpan.FromMinutes(30);
            await rig.WeatherAsync(safe: true);
            await rig.WeatherAsync(safe: null);
            await AWhileAsync();
            rig.Safety.ResumeDelayFromMinutes = _ => TimeSpan.Zero;
            await rig.WeatherAsync(safe: true);

            await rig.ToldAsync(withDome ? SafetyReactionService.OpenTheDomeTitle : Resumed);
        }

        // The missed poll ends the resume in the middle of its unpark; the safe one comes while the mount still parks again.
        [Test]
        public async Task A_safe_reading_while_a_stopped_resume_still_parks_the_mount_starts_the_resume_again() {
            rig.DomeConnected = false;
            var parked = new TaskCompletionSource();
            rig.OnUnpark = () => rig.MountParked = true; // it takes its time
            await rig.WeatherAsync(safe: false);
            await rig.WeatherAsync(safe: true);
            await DomeRigForSafety.UntilAsync(() => rig.Commands.Contains("unpark"), "the unpark");
            rig.ParkAnswers = () => parked.Task;
            rig.MonitorLost = true;
            await rig.WeatherAsync(safe: null);
            await DomeRigForSafety.UntilAsync(() => rig.Commands.Count(c => c == "park") == 2, "the second park");
            await rig.WeatherAsync(safe: true);
            rig.OnUnpark = () => { };
            parked.SetResult();

            await rig.ToldAsync(Resumed);
        }

        [Test]
        public async Task A_monitor_that_is_lost_after_it_read_safe_during_the_reaction_is_not_taken_away() {
            rig.DomeConnected = false;
            var theMountAnswers = await rig.UnsafeWithASlowParkAsync();
            await rig.WeatherAsync(safe: true);
            rig.MonitorLost = true;
            await rig.WeatherAsync(safe: null);
            await theMountAnswers();
            await rig.WeatherAsync(safe: null);
            Assert.That(rig.Titles, Does.Not.Contain(SafetyReactionService.NothingWatchesTitle), "nobody disconnected it");

            await rig.WeatherAsync(safe: true);
            await rig.ToldAsync(Resumed);
        }

        [Test]
        public async Task A_shower_while_a_shutter_still_closes_does_not_lose_the_automatic_resume() {
            var motor = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
            rig.Moving = () => motor.Task;
            await rig.WeatherAsync(safe: false);
            await DomeRigForSafety.UntilAsync(() => rig.Shutter == DomeShutter.Closing, "the shutter to move");
            await rig.WeatherAsync(safe: true);
            await AWhileAsync(); // the countdown is over, and waits for the shutter
            await rig.WeatherAsync(safe: false);
            await AWhileAsync();
            await rig.WeatherAsync(safe: true);

            rig.Shutter = DomeShutter.Open; // it never closed, and the person opened it again
            motor.SetException(new InvalidOperationException("the motor is blocked"));
            await rig.ToldAsync(Resumed);
        }

        // The person did not press Resume between two showers: the plan still waits, and the reaction finds it again.
        [Test]
        public async Task A_plan_that_waits_since_the_last_bad_weather_is_found_again() {
            rig.Sequencer.Setup(s => s.MarkPausedBehindDomeAsync(It.IsAny<IReadOnlyCollection<Guid>>(), It.IsAny<CancellationToken>())).ReturnsAsync(() => [rig.Run]);
            rig.Sequencer.Setup(s => s.PauseActiveRunsAsync(It.IsAny<CancellationToken>())).ReturnsAsync(() => []);
            await rig.CloseForTheWeatherAsync();
            rig.Shutter = DomeShutter.Open;

            await rig.WeatherAsync(safe: true);
            await rig.ToldAsync(Resumed);
        }

        // ─── a sensor that went silent ───

        private static ObservingConditionsDto Reads(double? humidity, EquipmentConnectionState state = EquipmentConnectionState.Connected) =>
            new("ws", "Station", state, 12, humidity, 1, null, null, 2, 3, null, null, false, string.Empty);

        [TestCase("no number")]
        [TestCase("lost")]
        public async Task A_sensor_that_went_over_its_limit_and_then_goes_silent_does_not_count_as_safe(string how) {
            var silent = how == "lost" ? Reads(95, EquipmentConnectionState.Error) : Reads(null);
            await rig.StationAsync(Reads(95));
            await rig.ToldAsync(SafetyReactionService.DomeClosedTitle);
            await rig.StationAsync(silent);
            Assert.That(rig.Titles, Does.Not.Contain(SafetyReactionService.SourceSilentTitle), "one failed read is no silence");
            for (var i = 0; i < 10; i++) {
                await rig.StationAsync(silent);
            }
            await AWhileAsync();

            Assert.That(rig.Titles, Does.Not.Contain(SafetyReactionService.OpenTheDomeTitle));
            Assert.That(Told(SafetyReactionService.SourceSilentTitle).Message, Does.Contain("The humidity sensor").And.Contain("disconnect the station"), "told once");

            await rig.StationAsync(Reads(40));
            await rig.ToldAsync(SafetyReactionService.OpenTheDomeTitle);
        }

        [Test]
        public async Task Disconnecting_the_station_ends_the_wait_for_a_silent_sensor() {
            await rig.StationAsync(Reads(95));
            await rig.ToldAsync(SafetyReactionService.DomeClosedTitle);
            await rig.StationAsync(Reads(null));
            await rig.StationAsync(Reads(null, EquipmentConnectionState.Disconnected));
            await rig.ToldAsync(SafetyReactionService.OpenTheDomeTitle);
        }

        // ─── the person takes a source away ───

        private Task NoMonitorAsync() => rig.WeatherAsync(safe: null);

        // "To go on without it, disconnect it", or the limits are switched off: no source is left, so nothing goes on by itself.
        [Test]
        public async Task When_the_person_takes_the_last_source_away_they_are_told_once_and_nothing_moves_by_itself(
                [Values("station disconnected", "limits off")] string how, [Values] bool withDome, [Values] bool autoResume) {
            (rig.DomeConnected, rig.AutoResume) = (withDome, autoResume);
            await NoMonitorAsync();
            await rig.StationAsync(Reads(95));
            if (withDome) {
                await rig.ToldAsync(SafetyReactionService.DomeClosedTitle);
                rig.Shutter = DomeShutter.Open;
            }
            var before = rig.Commands.Count;
            rig.WeatherLimits = how != "limits off";
            for (var i = 0; i < 5; i++) {
                await rig.StationAsync(how == "limits off" ? Reads(95) : Reads(null, EquipmentConnectionState.Disconnected));
            }
            await AWhileAsync();

            Assert.That(rig.Commands.Skip(before), Is.Empty);
            var told = Told(SafetyReactionService.NothingWatchesTitle);
            Assert.That(told.Message, Does.Contain("Ara does not know the weather").And.Contain("Press Resume").And.Not.Contain("isconnected"));
            Assert.That(told.Message.Contains("The dome is open.", StringComparison.Ordinal), Is.EqualTo(withDome));
            Assert.That(rig.Safety.IsHoldingRig, Is.False);
            Assert.That(rig.Safety.ThePersonResumes(out _), Is.EqualTo(((string?)null, false)));
        }

        [Test]
        public async Task A_plan_that_was_left_to_the_person_is_taken_in_by_the_next_bad_weather() {
            rig.DomeConnected = false;
            await NoMonitorAsync();
            await rig.StationAsync(Reads(95));
            await rig.StationAsync(Reads(null, EquipmentConnectionState.Disconnected));
            await rig.ToldAsync(SafetyReactionService.NothingWatchesTitle);
            rig.Sequencer.Setup(s => s.MarkPausedBehindDomeAsync(It.IsAny<IReadOnlyCollection<Guid>>(), It.IsAny<CancellationToken>())).ReturnsAsync(() => [rig.Run]);
            rig.Sequencer.Setup(s => s.PauseActiveRunsAsync(It.IsAny<CancellationToken>())).ReturnsAsync(() => []); // it is paused already

            await rig.StationAsync(Reads(95));
            await rig.StationAsync(Reads(40));
            await rig.ToldAsync(Resumed);
        }

        [Test]
        public async Task A_dome_that_still_waits_for_the_park_closes_before_the_person_hears_that_nothing_watches() {
            rig.ReadsUntilParked = int.MaxValue;
            await rig.WeatherAsync(safe: false);
            await NoMonitorAsync();
            Assert.That(rig.Titles, Does.Not.Contain(SafetyReactionService.NothingWatchesTitle));

            rig.MountParked = true;
            await rig.ToldAsync(SafetyReactionService.DomeClosedTitle);
            await DomeRigForSafety.UntilAsync(() => {
                NoMonitorAsync().GetAwaiter().GetResult();
                return rig.Titles.Contains(SafetyReactionService.NothingWatchesTitle);
            }, "the word that nothing watches");
            Assert.That(Told(SafetyReactionService.NothingWatchesTitle).Message, Does.Contain(SafetyReactionService.DomeClosedLine));
        }

        [Test]
        public async Task A_monitor_that_is_lost_while_the_automatic_resume_counts_down_is_named() {
            rig.DomeConnected = false;
            rig.Safety.ResumeDelayFromMinutes = _ => TimeSpan.FromMinutes(30);
            await rig.WeatherAsync(safe: false);
            await rig.WeatherAsync(safe: true);
            rig.MonitorLost = true;
            for (var i = 0; i < 5; i++) {
                await rig.WeatherAsync(safe: null);
            }
            Assert.That(Told(SafetyReactionService.SourceSilentTitle).Message, Does.Contain("The safety monitor gives no reading").And.Contain("disconnect the safety monitor."));

            rig.MonitorState = EquipmentConnectionState.Disconnected;
            await rig.WeatherAsync(safe: null);
            Assert.That(Told(SafetyReactionService.NothingWatchesTitle).Message, Does.Contain("Press Resume"));
        }

        [Test]
        public async Task A_profile_that_cannot_be_read_is_no_word_of_the_person() {
            await NoMonitorAsync();
            await rig.StationAsync(Reads(95));
            await rig.ToldAsync(SafetyReactionService.DomeClosedTitle);
            rig.ProfileFails = true;
            await rig.StationAsync(Reads(95));
            rig.ProfileFails = false;
            await rig.StationAsync(Reads(95));

            Assert.That(rig.Titles, Does.Not.Contain(SafetyReactionService.NothingWatchesTitle));
            Assert.That(rig.Commands.Count(c => c == "park"), Is.EqualTo(1));
        }

        // Two rules, for every state the two sources can be in after one of them said "unsafe":
        // the next bad weather gets its park and its alert, and doing what Ara says makes Resume work.
        [Test]
        public async Task Whatever_happens_to_the_sources_the_next_bad_weather_is_heard_and_the_person_has_a_way_on(
                [Values("monitor", "station")] string saysUnsafe, [Values("none", "closed", "open")] string dome,
                [Values] bool autoResume, [Values] bool comesBack) {
            string[] monitors = ["none", "disconnected", "error", "safe", "unsafe"];
            string[] stations = ["none", "disconnected", "error", "number", "no number"];
            var faults = await Task.WhenAll(from monitor in monitors from station in stations
                select WhatIsWrongAsync(saysUnsafe, monitor, station, dome, autoResume, comesBack));
            Assert.That(faults.Where(fault => fault is not null), Is.Empty);
        }

        private static async Task<string?> WhatIsWrongAsync(string saysUnsafe, string monitor, string station, string dome, bool autoResume, bool comesBack) {
            using var rig = new DomeRigForSafety { AutoResume = autoResume, WeatherLimits = true, DomeConnected = dome != "none" };
            var names = $"monitor {monitor}, station {station}: ";
            string Fault(string what) => names + what + " [" + string.Join(" | ", rig.Log) + "]";
            Task PollAsync(string monitorIs, string stationIs) {
                rig.MonitorState = monitorIs switch { "error" => EquipmentConnectionState.Error, "disconnected" => EquipmentConnectionState.Disconnected, _ => null };
                rig.Station = stationIs switch {
                    "none" => null,
                    "error" => Reads(95, EquipmentConnectionState.Error),
                    "disconnected" => Reads(95, EquipmentConnectionState.Disconnected),
                    "unsafe" => Reads(95),
                    "number" => Reads(50),
                    _ => Reads(null) with { WindSpeedMs = null, WindGustMs = null, TemperatureC = null, DewPointC = null },
                };
                return rig.WeatherAsync(monitorIs switch { "safe" => true, "unsafe" => false, _ => null });
            }
            static async Task<bool> SoonAsync(Func<bool> condition) {
                for (var i = 0; i < 2000 && !condition(); i++) {
                    await Task.Delay(5);
                }
                return condition();
            }
            int Parks() => rig.Commands.Count(c => c == "park");
            int Alerts() => rig.Titles.Count(t => t == FirstAlert);
            Task RainAsync() => saysUnsafe == "monitor" ? PollAsync("unsafe", station) : PollAsync(monitor, "unsafe");

            await (saysUnsafe == "monitor" ? PollAsync("safe", station) : PollAsync(monitor, "number"));
            await RainAsync();
            if ((Parks(), Alerts()) != (1, 1)) {
                return Fault("no reaction, or two");
            }
            if (dome != "none" && !await SoonAsync(() => rig.Titles.Contains(SafetyReactionService.DomeClosedTitle))) {
                return Fault("the dome did not close");
            }
            await rig.Safety.Closing;
            rig.Shutter = dome == "open" ? DomeShutter.Open : rig.Shutter;

            // The person does what Ara says until nothing changes any more; or what is lost comes back, and it is dry.
            var done = false;
            for (var asked = 0; !done;) {
                for (var i = 0; i < 4; i++) {
                    await PollAsync(monitor, station);
                }
                var silent = rig.Notices.Where(n => n.Title == SafetyReactionService.SourceSilentTitle).ToList();
                if (monitor == "unsafe") {
                    monitor = "safe"; // the rain ends
                } else if (silent.Count > asked) {
                    asked = silent.Count;
                    var toDisconnect = silent[^1].Message[silent[^1].Message.IndexOf(", disconnect", StringComparison.Ordinal)..];
                    monitor = comesBack && monitor == "error" ? "safe" : toDisconnect.Contains("monitor", StringComparison.Ordinal) ? "disconnected" : monitor;
                    station = comesBack && station is "error" or "no number" ? "number" : toDisconnect.Contains("station", StringComparison.Ordinal) ? "disconnected" : station;
                } else {
                    done = true;
                }
            }
            if ((Parks(), Alerts()) != (1, 1)) {
                return Fault("a second reaction to the same rain");
            }

            var watched = monitor == "safe" || station == "number";
            var expected = !watched ? SafetyReactionService.NothingWatchesTitle : dome == "closed" ? SafetyReactionService.OpenTheDomeTitle : autoResume ? Resumed : null;
            if (expected is not null && !await SoonAsync(() => rig.Titles.Contains(expected))) {
                return Fault("not told: " + expected);
            }
            if (dome == "closed") {
                if (rig.Safety.ThePersonResumes(out _).Line != SafetyReactionService.DomeClosedLine) {
                    return Fault("Resume does not ask for the dome");
                }
                rig.Shutter = DomeShutter.Open;
            }
            if (rig.Safety.ThePersonResumes(out _) != (null, false)) {
                return Fault("Resume does not work: " + rig.Safety.ThePersonResumes(out _));
            }
            if (!await SoonAsync(() => !rig.Safety.IsHoldingRig)) {
                return Fault("the hold never ends");
            }
            await Task.Delay(60);
            if (rig.Commands.Contains("unpark") != (expected == Resumed)) {
                return Fault("the mount moved by itself, or did not");
            }

            await RainAsync();
            return (Parks(), Alerts()) == (2, 2) ? null : Fault("deaf to the next rain");
        }

        [Test]
        public async Task A_sensor_that_never_gave_a_number_is_skipped_as_before() {
            await rig.StationAsync(Reads(null));
            await rig.StationAsync(Reads(null));
            await AWhileAsync();

            Assert.That(rig.Log, Is.Empty);
        }
    }
}
