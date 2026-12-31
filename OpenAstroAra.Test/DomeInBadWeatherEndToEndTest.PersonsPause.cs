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
using OpenAstroAra.Sequencer.Connections;
using OpenAstroAra.Server.Contracts;
using OpenAstroAra.Server.Services;
using System;
using System.Collections.Generic;
using System.Threading;
using System.Threading.Tasks;
using AscomShutter = ASCOM.Common.DeviceInterfaces.ShutterState;

namespace OpenAstroAra.Test {

    // Ara paused the run for a reason that only a person can settle, and then the weather turned: the good weather settles nothing.
    public partial class DomeInBadWeatherEndToEndTest {

        private async Task<EquipmentFaultEvent> GuidingRanAwayAsync() {
            var fault = Lose(DeviceType.Guider, "dec_runaway", EquipmentFaultKind.TrackingLost);
            await DomeRigForSafety.UntilAsync(() => { lock (faultNotices) { return faultNotices.Count > 0; } }, "the notice about guiding");
            return fault;
        }

        [Test]
        public async Task A_run_paused_for_guiding_that_ran_away_is_not_brought_back_by_good_weather([Values] bool theFrameStillRuns) {
            await StartAsync(withFrame: true, withDome: false);
            await GuidingRanAwayAsync();
            if (!theFrameStillRuns) {
                FrameInHand.Ends.SetResult();
                await PausedAsync();
            }
            await ItIsUnsafeAndTheMountIsParkedAsync();
            FrameInHand.Ends.TrySetResult();
            await PausedAsync();

            await rig.WeatherAsync(safe: true);
            await StaysPausedAsync("guiding would run away again");
            await rig.ToldAsync(SafetyReactionService.PlanStaysPausedTitle);

            await ResumeAsync();
            await CompletedAsync();
        }

        [Test]
        public async Task A_run_paused_for_a_full_disk_whose_frame_still_runs_is_not_brought_back_by_good_weather() {
            await StartAsync(withFrame: true, withDome: false);
            await TheDiskIsFullAsync();
            await ItIsUnsafeAndTheMountIsParkedAsync();
            FrameInHand.Ends.SetResult();
            await PausedAsync();

            await rig.WeatherAsync(safe: true);
            await StaysPausedAsync("the disk is still full");
            await rig.ToldAsync(SafetyReactionService.PlanStaysPausedTitle);
        }

        // The mark belongs to one pause: the next one is Ara's again.
        [Test]
        public async Task A_run_that_went_on_after_guiding_ran_away_is_brought_back_after_the_next_bad_weather() {
            await StartAsync(withFrame: true, withDome: false);
            await GuiderIsBackAsync(await GuidingRanAwayAsync());
            Assert.That((await sequencer.DaemonPausedRunsAsync([id], CancellationToken.None)), Is.Empty, "it goes on");

            await ItIsUnsafeAndTheMountIsParkedAsync();
            FrameInHand.Ends.SetResult();
            await PausedAsync();
            Assert.That(await sequencer.StopTrackingWhileAPersonIsAwaitedAsync(() => true, CancellationToken.None), Is.Null, "this pause waits for the weather, not for a person");
            await rig.WeatherAsync(safe: true);
            await CompletedAsync();
            Assert.That(gear.Driver.Moves, Is.EqualTo((1, 1)));
        }

        // #2459 — the person asked for the pause first: the weather only joins it.
        [Test]
        public async Task A_run_the_person_paused_whose_frame_still_runs_is_not_brought_back_by_good_weather([Values] bool afterFrame) {
            await StartAsync(withFrame: true, withDome: false);
            await sequencer.PauseAsync(id, afterFrame, null, CancellationToken.None);
            Assert.That(await StateAsync(), Is.EqualTo(SequenceRunState.Running), "the step in hand still runs");
            await ItIsUnsafeAndTheMountIsParkedAsync();
            Assert.That(sequencer.RunsPausedForTheWeather(), Is.Empty, "the weather has no run to bring back");
            FrameInHand.Ends.SetResult();
            await PausedAsync();

            Assert.That(rig.Notices[0].Message, Does.Contain("The plan stays paused until you press Resume").And.Not.Contain("No sequence was running"));

            await rig.WeatherAsync(safe: true);
            await StaysPausedAsync("the person asked for the pause");
            await rig.ToldAsync(SafetyReactionService.PlanStaysPausedTitle);

            await ResumeAsync();
            await CompletedAsync();
            Assert.That(gear.Driver.Moves, Is.EqualTo((1, 1)), "their Resume brings the mount out of the weather's park");
        }

        [Test]
        public async Task A_run_the_person_paused_whose_frame_still_ran_in_the_rain_waits_behind_the_dome([Values] bool afterFrame) {
            await StartAsync(withFrame: true);
            await sequencer.PauseAsync(id, afterFrame, null, CancellationToken.None);
            await rig.CloseForTheWeatherAsync();
            Assert.That((await RefusedAsync()).Message, Is.EqualTo(SafetyReactionService.StillUnsafeLine), "the frame still runs");
            FrameInHand.Ends.SetResult();
            await PausedAsync();
            Assert.That((await RefusedAsync()).Message, Is.EqualTo(SafetyReactionService.StillUnsafeLine));

            await rig.WeatherAsync(safe: true);
            await rig.ToldAsync(SafetyReactionService.PlanStaysPausedTitle);
            Assert.That((await RefusedAsync()).Message, Is.EqualTo(SafetyReactionService.DomeClosedLine));
            await gear.ByHandAsync(AscomShutter.Open, DomeShutter.Open);
            await rig.WeatherAsync(safe: true);
            await StaysPausedAsync("the dome is open, and the person asked for the pause");

            await ResumeAsync();
            await CompletedAsync();
            Assert.That(gear.Driver.Moves, Is.EqualTo((1, 1)));
        }

        // The same with no weather in it: the closed dome is no reason to hold darks.
        [Test]
        public async Task A_run_the_person_paused_that_another_reaction_pauses_too_resumes_behind_the_closed_dome() {
            await StartAsync(withFrame: true);
            await gear.ByHandAsync(AscomShutter.Closed, DomeShutter.Closed);
            await sequencer.PauseAsync(id, afterFrame: true, null, CancellationToken.None);
            await sequencer.PauseActiveRunsAsync(CancellationToken.None);
            FrameInHand.Ends.SetResult();
            await PausedAsync();

            await ResumeAsync();
            await CompletedAsync();
            Assert.That(gear.Driver.Moves, Is.EqualTo((0, 0)));
        }

        // The mark goes with the person's tap, not only when the run moves: the rain that comes back meanwhile pauses the run as Ara's.
        [Test]
        public async Task A_run_the_person_paused_and_resumed_is_brought_back_after_the_next_bad_weather() {
            await StartAsync(withFrame: true, withDome: false);
            await sequencer.PauseAsync(id, afterFrame: true, null, CancellationToken.None);
            await ItIsUnsafeAndTheMountIsParkedAsync();
            await rig.WeatherAsync(safe: true);
            await ResumeAsync(); // waits for the frame before it moves the mount

            await rig.WeatherAsync(safe: false);
            Assert.That(sequencer.RunsPausedForTheWeather(), Is.EqualTo(new[] { id }));
            FrameInHand.Ends.SetResult();
            await PausedAsync();
            await rig.WeatherAsync(safe: true);
            await CompletedAsync();
            Assert.That(gear.Driver.Moves, Is.EqualTo((1, 1)));
        }

        private async Task TheDiskIsFullAsync() =>
            sequencer.LeaveToThePerson(await sequencer.PauseActiveRunsAsync(CancellationToken.None), alsoAdoptable: false);

        // The run waits behind the dome too, and that makes it no run of the weather's.
        [Test]
        public async Task With_a_dome_a_run_that_waits_for_a_person_is_not_brought_back_by_good_weather(
                [Values("guiding ran away", "full disk")] string why, [Values] bool safeBeforeTheShutterCloses) {
            await StartAsync(withFrame: true);
            await (why == "full disk" ? TheDiskIsFullAsync() : GuidingRanAwayAsync());
            if (safeBeforeTheShutterCloses) {
                gear.Mount.Fake.AtParkScript = () => false; // the closing waits for the park
                await rig.WeatherAsync(safe: false);
            } else {
                await rig.CloseForTheWeatherAsync();
                await gear.ByHandAsync(AscomShutter.Open, DomeShutter.Open);
            }
            Assert.That(sequencer.RunsPausedForTheWeather(), Is.Empty);
            Assert.That(rig.Notices[0].Message, Does.Contain("The plan stays paused until you press Resume"));
            FrameInHand.Ends.SetResult();
            await PausedAsync();

            await rig.WeatherAsync(safe: true);
            await StaysPausedAsync(why);
            await rig.ToldAsync(SafetyReactionService.PlanStaysPausedTitle);

            gear.Mount.Fake.AtParkScript = () => gear.Driver.Parked;
            await ResumeAsync();
            await CompletedAsync();
        }

        // The weather has the run already when the disk fills up.
        [Test]
        public async Task A_run_the_weather_paused_first_waits_for_the_person_when_the_disk_is_full_too([Values] bool withDome) {
            await StartAsync(withFrame: true, withDome: withDome);
            await ItIsUnsafeAndTheMountIsParkedAsync();
            await TheDiskIsFullAsync();
            FrameInHand.Ends.SetResult();
            await PausedAsync();
            if (withDome) {
                await rig.ToldAsync(SafetyReactionService.DomeClosedTitle);
                await gear.ByHandAsync(AscomShutter.Open, DomeShutter.Open);
            }

            await rig.WeatherAsync(safe: true);
            await rig.ToldAsync(SafetyReactionService.PlanStaysPausedTitle);
            await StaysPausedAsync("the disk is still full");

            await ResumeAsync();
            await CompletedAsync();
            Assert.That(gear.Driver.Moves, Is.EqualTo((1, 1)), "their Resume brings the mount out of the weather's park");
        }

        [Test]
        public async Task A_run_that_waits_for_a_person_is_not_promised_to_go_on_when_the_lost_camera_is_back() {
            await StartAsync(withFrame: true, withDome: false);
            await ItIsUnsafeAndTheMountIsParkedAsync();
            await TheDiskIsFullAsync();
            Lose(DeviceType.Camera);
            FrameInHand.Ends.SetResult();
            await PausedAsync();

            await rig.WeatherAsync(safe: true);
            await rig.ToldAsync(SafetyReactionService.PlanStaysPausedTitle);
            Assert.That(rig.Titles, Has.None.EqualTo(SafetyReactionService.WaitsForADeviceTitle));

            await IsBackAsync(DeviceType.Camera);
            await StaysPausedAsync("the disk is still full");
        }

        // The restart of guiding after a lost link runs away, and then guiding works again. That ends the guider's own pause, and no other.
        [Test]
        public async Task Guiding_that_ran_away_after_a_lost_link_ends_only_its_own_pause([Values("nobody", "the person", "a full disk", "the weather")] string whoElse) {
            guider.Setup(g => g.GuidedWhenLost(It.IsAny<EquipmentFaultEvent>())).Returns((EquipmentFaultEvent f) => f.Kind == EquipmentFaultKind.Disconnected);
            var restarts = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
            guider.Setup(g => g.RestoreGuidingAsync(It.IsAny<IReadOnlyList<Guid>>(), It.IsAny<CancellationToken>()))
                .Returns(async (IReadOnlyList<Guid> _, CancellationToken ct) => {
                    restarts.TrySetResult();
                    await Task.Delay(Timeout.Infinite, ct);
                    return true;
                });
            var ranAway = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
            guider.Setup(g => g.Paused(It.Is<EquipmentFaultEvent>(f => f.Details == "dec_runaway"), It.IsAny<IReadOnlyList<Guid>>())).Callback(() => ranAway.TrySetResult());
            await StartAsync(withFrame: true, withDome: false);
            var link = Lose(DeviceType.Guider, "link_down");
            await DomeRigForSafety.UntilAsync(() => sequencer.DaemonPausedRunsAsync([id], CancellationToken.None).Result.Count == 1, "the pause for the link");
            faults.OnRecovered(link);
            await restarts.Task.WaitAsync(TimeSpan.FromSeconds(20));
            await (whoElse switch {
                "the person" => sequencer.PauseAsync(id, true, null, CancellationToken.None),
                "a full disk" => TheDiskIsFullAsync(),
                "the weather" => ItIsUnsafeAndTheMountIsParkedAsync(),
                _ => Task.CompletedTask,
            });
            var runaway = Lose(DeviceType.Guider, "dec_runaway", EquipmentFaultKind.TrackingLost);
            await ranAway.Task.WaitAsync(TimeSpan.FromSeconds(20));
            FrameInHand.Ends.SetResult();
            await PausedAsync();

            await GuiderIsBackAsync(runaway);
            if (whoElse == "nobody") {
                await CompletedAsync();
                return;
            }
            await DomeRigForSafety.AWhileAsync();
            Assert.That(await StateAsync(), Is.EqualTo(SequenceRunState.Paused), whoElse);
            if (whoElse == "the weather") {
                await rig.WeatherAsync(safe: true);
                await StaysPausedAsync("guiding ran away under this pause");
            }
        }
    }
}
