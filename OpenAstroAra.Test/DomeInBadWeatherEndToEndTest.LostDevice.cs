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
using OpenAstroAra.Astrometry;
using OpenAstroAra.Core.Model;
using OpenAstroAra.Equipment.Interfaces.Mediator;
using OpenAstroAra.PlateSolving;
using OpenAstroAra.PlateSolving.Interfaces;
using OpenAstroAra.Server.Contracts;
using OpenAstroAra.Server.Contracts.WsEvents;
using OpenAstroAra.Server.Services;
using System;
using System.Collections.Generic;
using System.Linq;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Test {

    // #2368 — a device is lost, the sky turns unsafe, and the device comes back: the fault reaction is real too.
    public partial class DomeInBadWeatherEndToEndTest {

        private FaultReactionService faults = null!;
        private readonly Mock<IGuiderEpisodeListener> guider = new();
        private readonly List<NotificationDto> faultNotices = new();
        private readonly HashSet<DeviceType> back = new();
        private volatile bool looksOnlyDuringTheTries;
        private Action<string>? onEvent;
        private int wentOn; // how many times an app was told that a run goes on

        [SetUp]
        public void ConnectTheFaultReaction() {
            (looksOnlyDuringTheTries, onEvent, wentOn) = (false, null, 0);
            back.Clear();
            faultNotices.Clear();
            guider.Reset();
            guider.Setup(g => g.RestoreGuidingAsync(It.IsAny<IReadOnlyList<Guid>>(), It.IsAny<CancellationToken>())).ReturnsAsync(true);
            var reconnector = new Mock<IEquipmentReconnector>();
            reconnector.Setup(r => r.IsCleanlyConnected(It.IsAny<DeviceType>())).Returns(true);
            // The first of the quick tries lasts until the device is there; else all five fail, and the slower checks find it.
            reconnector.Setup(r => r.RecoverAsync(It.IsAny<DeviceType>(), It.IsAny<CancellationToken>())).Returns(async (DeviceType device, CancellationToken ct) => {
                while (looksOnlyDuringTheTries && !Answers(device)) {
                    await Task.Delay(5, ct);
                }
                return new ReconnectOutcome(1, 1);
            });
            reconnector.Setup(r => r.GetConnectionStateAsync(It.IsAny<DeviceType>(), It.IsAny<CancellationToken>()))
                .ReturnsAsync((DeviceType device, CancellationToken _) => Answers(device) ? EquipmentConnectionState.Connected : EquipmentConnectionState.Error);
            var notifications = new Mock<INotificationService>();
            notifications.Setup(n => n.CreateAsync(It.IsAny<NotificationDto>(), It.IsAny<CancellationToken>()))
                .Callback<NotificationDto, CancellationToken>((n, _) => { lock (faultNotices) { faultNotices.Add(n); } }).Returns(Task.CompletedTask);
            faults = new FaultReactionService(reconnector: reconnector.Object, sequencerResolver: () => sequencer, notifications: notifications.Object,
                guiderEpisodes: () => guider.Object) {
                DelayShaper = _ => TimeSpan.FromMilliseconds(20),
                LingerMaxAttempts = 100_000, // it is looked for until the test brings it back
                ReleasePollInterval = TimeSpan.FromMilliseconds(10),
            };
        }

        [TearDown]
        public void DisposeTheFaultReaction() => faults.Dispose();

        private bool Answers(DeviceType device) {
            lock (back) {
                return back.Contains(device);
            }
        }

        private EquipmentFaultEvent Lose(DeviceType device, string details = "3 probes failed", EquipmentFaultKind kind = EquipmentFaultKind.Disconnected) {
            var fault = new EquipmentFaultEvent(device, "dev-1", "Test Device", kind, details, DateTimeOffset.UtcNow);
            faults.OnFault(fault);
            return fault;
        }

        private async Task LoseAndPauseAsync(DeviceType device) {
            Lose(device);
            await PausedAsync();
        }

        private async Task ItIsUnsafeAndTheMountIsParkedAsync() {
            await rig.WeatherAsync(safe: false);
            await DomeRigForSafety.UntilAsync(() => ((ITelescopeMediator)gear.Mount.Service).GetInfo().AtPark, "the mount to read parked");
        }

        private Task TheEpisodesEndAsync() => faults.WhenIdleAsync().WaitAsync(TimeSpan.FromSeconds(10));

        private Task IsBackAsync(DeviceType device) {
            lock (back) {
                back.Add(device);
            }
            return TheEpisodesEndAsync();
        }

        private Task GuiderIsBackAsync(EquipmentFaultEvent fault) {
            faults.OnRecovered(fault);
            return TheEpisodesEndAsync();
        }

        private NotificationDto LastFaultNotice() {
            lock (faultNotices) {
                return faultNotices[^1];
            }
        }

        private async Task StaysPausedAsync(string because) {
            await DomeRigForSafety.AWhileAsync();
            Assert.That(await StateAsync(), Is.EqualTo(SequenceRunState.Paused), because);
            NothingMoved(because);
        }

        private void AppsAreTold(string e) {
            if (e == WsEventCatalog.SequenceResumed.Token) {
                Interlocked.Increment(ref wentOn);
            }
            onEvent?.Invoke(e);
        }

        private void ToldThatTheRunWaitsForTheirResume(string title) {
            Assert.That(wentOn, Is.Zero, "it did not run for a moment either");
            var notice = LastFaultNotice();
            Assert.That((notice.Severity, notice.Title), Is.EqualTo((NotificationSeverity.Warning, title + ", sequence still paused")));
            Assert.That(notice.Message, Does.EndWith(FaultReactionService.SkyText).And.Not.Contain("resumed"));
        }

        private void NobodyWasToldOfAResume() {
            lock (faultNotices) {
                Assert.That(faultNotices.Select(n => n.Title + n.Message), Has.None.Contains("resumed"));
            }
            Assert.That(rig.Titles, Has.None.Contains("resumed"));
        }

        [TestCase(DeviceType.Camera, true, "Camera recovered")]
        [TestCase(DeviceType.Camera, false, "Camera re-adopted")]
        [TestCase(DeviceType.Telescope, true, "Telescope recovered")]
        public async Task A_run_paused_for_a_lost_device_waits_for_the_person_when_it_is_back_under_an_unsafe_sky(DeviceType device, bool duringTheTries, string title) {
            looksOnlyDuringTheTries = duringTheTries;
            await StartAsync(withDome: false);
            await LoseAndPauseAsync(device);
            await ItIsUnsafeAndTheMountIsParkedAsync();

            await IsBackAsync(device);
            await StaysPausedAsync("the sky is unsafe");
            ToldThatTheRunWaitsForTheirResume(title);

            await rig.WeatherAsync(safe: true);
            await rig.ToldAsync(SafetyReactionService.PlanStaysPausedTitle);
            await StaysPausedAsync("it is safe again, and nobody pressed Resume");
            NobodyWasToldOfAResume();

            await ResumeAsync();
            await CompletedAsync();
            Assert.That(gear.Driver.Moves, Is.EqualTo((0, 0)), "Resume is as before: it does not unpark for such a run");
        }

        // The park of the shower that is over still holds the mount.
        [Test]
        public async Task A_run_paused_for_a_lost_device_waits_for_the_person_when_the_sky_cleared_before_it_is_back() {
            await StartAsync(withDome: false);
            await LoseAndPauseAsync(DeviceType.Camera);
            await ItIsUnsafeAndTheMountIsParkedAsync();
            await rig.WeatherAsync(safe: true);
            await rig.ToldAsync(SafetyReactionService.PlanStaysPausedTitle);

            await IsBackAsync(DeviceType.Camera);
            await StaysPausedAsync("the mount is in the weather's park");
            ToldThatTheRunWaitsForTheirResume("Camera re-adopted");
        }

        // The second case: bad weather before the loss is over, and the mount came back from it.
        [Test]
        public async Task A_run_paused_for_a_lost_device_goes_on_when_the_sky_was_safe_for_the_whole_pause([Values] bool badWeatherBefore) {
            await StartAsync(withDome: false);
            if (badWeatherBefore) {
                await ItIsUnsafeAndTheMountIsParkedAsync();
                await PausedAsync();
                await rig.WeatherAsync(safe: true);
                await rig.ToldAsync("Safe again — sequence resumed");
            }
            await LoseAndPauseAsync(DeviceType.Camera);

            await IsBackAsync(DeviceType.Camera);
            await CompletedAsync();
            Assert.That(LastFaultNotice().Message, Does.EndWith("1 paused sequence run(s) resumed."));
        }

        // "Take no action": nothing is parked, and the plan goes on in bad weather without a fault too.
        [Test]
        public async Task A_run_paused_for_a_lost_device_goes_on_under_an_unsafe_sky_when_the_policy_takes_no_action() {
            rig.OnUnsafe = "ignore";
            await StartAsync(withDome: false);
            await LoseAndPauseAsync(DeviceType.Camera);
            await rig.WeatherAsync(safe: false);

            await IsBackAsync(DeviceType.Camera);
            await CompletedAsync();
        }

        [TestCase("link_down", "Guider back")]
        [TestCase("equipment_disconnected", "Guide camera back")]
        public async Task A_run_paused_for_a_lost_guider_waits_for_the_person_when_guiding_was_off(string details, string title) {
            await StartAsync(withDome: false);
            var fault = Lose(DeviceType.Guider, details);
            await PausedAsync();
            await ItIsUnsafeAndTheMountIsParkedAsync();

            await GuiderIsBackAsync(fault);
            await StaysPausedAsync("the sky is unsafe");
            ToldThatTheRunWaitsForTheirResume(title);

            await rig.WeatherAsync(safe: true);
            await StaysPausedAsync("it is safe again, and nobody pressed Resume");
        }

        // Guiding was on: no pulse goes to the parked mount, also when it is safe again.
        [Test]
        public async Task A_guided_run_the_sky_holds_gets_no_new_start_of_guiding([Values] bool safeAgain) {
            guider.Setup(g => g.GuidedWhenLost(It.IsAny<EquipmentFaultEvent>())).Returns(true);
            await StartAsync(withDome: false);
            var fault = Lose(DeviceType.Guider, "link_down");
            await PausedAsync();
            await ItIsUnsafeAndTheMountIsParkedAsync();
            if (safeAgain) {
                await rig.WeatherAsync(safe: true);
            }

            await GuiderIsBackAsync(fault);
            await StaysPausedAsync("the sky was unsafe");
            ToldThatTheRunWaitsForTheirResume("Guider back");
            guider.Verify(g => g.RestoreGuidingAsync(It.IsAny<IReadOnlyList<Guid>>(), It.IsAny<CancellationToken>()), Times.Never);
        }

        [Test]
        public async Task The_notice_about_a_guide_camera_that_stays_away_promises_no_resume_under_an_unsafe_sky() {
            await StartAsync(withDome: false);
            Lose(DeviceType.Guider, "equipment_disconnected");
            await PausedAsync();
            await ItIsUnsafeAndTheMountIsParkedAsync();

            guider.Setup(g => g.FailedCameraChecks(It.IsAny<EquipmentFaultEvent>())).Returns(1);
            await DomeRigForSafety.UntilAsync(() => LastFaultNotice().Title.StartsWith("Guide camera not back yet", StringComparison.Ordinal), "the notice");
            Assert.That(LastFaultNotice().Message, Does.EndWith("Ara keeps checking. " + FaultReactionService.SkyText));
        }

        // The weather takes over the pause for a lost star, and brings that run back itself: it is the weather's own run.
        [Test]
        public async Task A_run_the_weather_took_over_goes_on_by_itself_after_a_refused_release() {
            await StartAsync(withDome: false);
            var fault = Lose(DeviceType.Guider, "star_lost", EquipmentFaultKind.TrackingLost);
            await PausedAsync();
            await ItIsUnsafeAndTheMountIsParkedAsync();

            await GuiderIsBackAsync(fault);
            await StaysPausedAsync("the sky is unsafe");
            Assert.That((LastFaultNotice().Severity, LastFaultNotice().Title), Is.EqualTo((NotificationSeverity.Info, "Guide star back")));
            Assert.That(LastFaultNotice().Message, Does.EndWith(FaultReactionService.SkyGoesOnText));

            await rig.WeatherAsync(safe: true);
            await CompletedAsync();
            Assert.That(gear.Driver.Moves, Is.EqualTo((1, 1)), "unparked and tracking, as for each run the weather paused");
        }

        // The star is back when the weather reaction has begun, and has not looked at the runs yet.
        [Test]
        public async Task A_guide_star_that_is_back_just_before_the_weather_takes_the_run_leaves_it_to_the_weather() {
            await StartAsync(withDome: false);
            EquipmentFaultEvent? lost = Lose(DeviceType.Guider, "star_lost", EquipmentFaultKind.TrackingLost);
            await PausedAsync();
            rig.Restart(sequencer: () => {
                if (Interlocked.Exchange(ref lost, null) is { } fault) {
                    GuiderIsBackAsync(fault).Wait(TimeSpan.FromSeconds(5));
                }
                return sequencer;
            }, dome: () => null, telescope: gear.Mount.Service, faults: () => faults);

            await ItIsUnsafeAndTheMountIsParkedAsync();
            Assert.That(lost, Is.Null);
            await StaysPausedAsync("the sky is unsafe");

            await rig.WeatherAsync(safe: true);
            await CompletedAsync();
            Assert.That(gear.Driver.Moves, Is.EqualTo((1, 1)));
        }

        // Auto-resume is off, or the person has to open the dome first.
        [Test]
        public async Task A_run_the_weather_took_over_and_does_not_bring_back_waits_for_the_person([Values] bool withDome) {
            rig.AutoResume = withDome;
            await StartAsync(withDome: withDome);
            var fault = Lose(DeviceType.Guider, "star_lost", EquipmentFaultKind.TrackingLost);
            await PausedAsync();
            await ItIsUnsafeAndTheMountIsParkedAsync();

            await GuiderIsBackAsync(fault);
            await StaysPausedAsync("the sky is unsafe");
            ToldThatTheRunWaitsForTheirResume("Guide star back");
        }

        // The pause for the camera still waits for the frame, so the weather takes the run too, and both have to be over.
        // The weather brings it back: the reaction to the lost camera does not take it out of its hands.
        [Test]
        public async Task A_run_paused_for_a_lost_device_and_the_weather_at_once_goes_on_when_both_are_over() {
            await StartAsync(withFrame: true, withDome: false);
            Lose(DeviceType.Camera);
            await DomeRigForSafety.UntilAsync(() => sequencer.DaemonPausedRunsAsync([id], CancellationToken.None).Result.Count == 1, "the pause for the camera");
            await ItIsUnsafeAndTheMountIsParkedAsync();
            FrameInHand.Ends.SetResult();
            await PausedAsync();

            await rig.WeatherAsync(safe: true);
            await rig.ToldAsync(SafetyReactionService.WaitsForADeviceTitle);
            await StaysPausedAsync("it is safe again, and the camera is still away");

            await IsBackAsync(DeviceType.Camera);
            await CompletedAsync();
            Assert.That(gear.Driver.Moves, Is.EqualTo((1, 1)));
            Assert.That(wentOn, Is.EqualTo(1));
            Assert.That(rig.Titles, Does.Contain("Safe again — sequence resumed"));
        }

        [Test]
        public async Task The_first_of_two_lost_devices_that_is_back_under_an_unsafe_sky_promises_no_resume() {
            looksOnlyDuringTheTries = true;
            await StartAsync(withDome: false);
            await LoseAndPauseAsync(DeviceType.Camera);
            Lose(DeviceType.Telescope);
            await DomeRigForSafety.UntilAsync(() => { lock (faultNotices) { return faultNotices.Any(n => n.Title.StartsWith("Telescope lost", StringComparison.Ordinal)); } }, "the second loss");
            await ItIsUnsafeAndTheMountIsParkedAsync();

            lock (back) {
                back.Add(DeviceType.Camera);
            }
            await DomeRigForSafety.UntilAsync(() => LastFaultNotice().Title == "Camera recovered", "the camera");
            Assert.That(LastFaultNotice().Message, Does.EndWith(FaultReactionService.SkyAndOthersText));

            await IsBackAsync(DeviceType.Telescope);
            await StaysPausedAsync("the sky is unsafe");
            ToldThatTheRunWaitsForTheirResume("Telescope recovered");
        }

        // The person's run stays theirs: the next bad weather does not take it over, and so does not bring it back.
        [Test]
        public async Task A_run_left_to_the_person_is_not_resumed_after_the_next_bad_weather() {
            rig.OnUnsafe = "park_only";
            await StartAsync(withDome: false);
            var fault = Lose(DeviceType.Guider, "star_lost", EquipmentFaultKind.TrackingLost);
            await PausedAsync();
            await ItIsUnsafeAndTheMountIsParkedAsync();
            await GuiderIsBackAsync(fault);
            ToldThatTheRunWaitsForTheirResume("Guide star back");
            Assert.That(await sequencer.DaemonPausedRunsAsync([id], CancellationToken.None), Is.Empty);

            rig.OnUnsafe = "pause_and_park";
            await rig.WeatherAsync(safe: true);
            await rig.WeatherAsync(safe: false);
            await rig.WeatherAsync(safe: true);
            await StaysPausedAsync("nobody pressed Resume");
        }

        [Test]
        public async Task Safe_again_behind_a_closed_dome_the_last_notice_is_about_the_plan_that_waits() {
            await StartAsync();
            await LoseAndPauseAsync(DeviceType.Camera);
            await rig.CloseForTheWeatherAsync();
            await IsBackAsync(DeviceType.Camera);
            ToldThatTheRunWaitsForTheirResume("Camera re-adopted");

            await rig.WeatherAsync(safe: true);
            await rig.ToldAsync(SafetyReactionService.PlanStaysPausedTitle);
            await StaysPausedAsync("nobody pressed Resume");
            Assert.That(rig.Titles, Has.None.EqualTo(SafetyReactionService.OpenTheDomeTitle));
            Assert.That(rig.Notices[^1].Message, Does.Contain("dome open").And.Contain("press Resume"));
        }

        // The run reads Running a moment before its gate opens. When the sky turns in that moment, the weather finds it running,
        // or it looked just before and found it paused.
        [Test]
        public async Task A_sky_that_turns_while_the_run_is_let_go_on_keeps_it_paused([Values] bool theWeatherFoundItRunning) {
            await StartAsync(withDome: false);
            await LoseAndPauseAsync(DeviceType.Camera);
            rig.Restart(sequencer: () => theWeatherFoundItRunning ? sequencer : null, dome: () => null, telescope: gear.Mount.Service, faults: () => faults);
            Task? weather = null;
            onEvent = e => {
                if (e == WsEventCatalog.SequenceResumed.Token) {
                    weather ??= rig.WeatherAsync(safe: false);
                    weather.Wait(TimeSpan.FromSeconds(5));
                }
            };

            await IsBackAsync(DeviceType.Camera);
            Assert.That(weather, Is.Not.Null);
            await PausedAsync();
            Assert.That(LastFaultNotice().Message, Does.EndWith(theWeatherFoundItRunning ? FaultReactionService.SkyGoesOnText : FaultReactionService.SkyText));
            NobodyWasToldOfAResume();
            await DomeRigForSafety.UntilAsync(() => gear.Driver.Parked, "the park");
            await StaysPausedAsync("the sky is unsafe");

            await rig.WeatherAsync(safe: true);
            if (theWeatherFoundItRunning) {
                await CompletedAsync();
            } else {
                await StaysPausedAsync("nobody pressed Resume");
            }
        }

        // The other way round: the weather has the run paused, and then a device goes. Both have to be over.
        [TestCase(DeviceType.Camera, "camera")]
        [TestCase(DeviceType.Telescope, "mount")]
        [TestCase(DeviceType.Guider, "guider")]
        public async Task A_run_the_weather_paused_waits_for_a_device_that_is_lost_meanwhile(DeviceType device, string named) {
            looksOnlyDuringTheTries = true; // a mount that stays away ends the run
            var fault = await TheWeatherPausesAndThenLoseAsync(device);

            await rig.WeatherAsync(safe: true);
            await rig.ToldAsync(SafetyReactionService.WaitsForADeviceTitle);
            await StaysPausedAsync("it is safe again, and the device is still away");
            Assert.That(rig.Notices[^1].Message, Does.Contain("lost the " + named).And.Contain("goes on by itself when the device is back"));
            Assert.That(rig.Titles.Count(t => t == SafetyReactionService.WaitsForADeviceTitle), Is.EqualTo(1), "told once");
            if (device == DeviceType.Guider) {
                Assert.That(LastFaultNotice().Message, Does.Contain("once the guider is back and it is safe again"));
            }

            await (device == DeviceType.Guider ? GuiderIsBackAsync(fault) : IsBackAsync(device));
            await CompletedAsync();
            Assert.That(gear.Driver.Moves, Is.EqualTo((1, 1)), "unparked and tracking, once");
            Assert.That(wentOn, Is.EqualTo(1));
        }

        [Test]
        public async Task A_device_that_is_back_in_the_rain_leaves_the_run_to_the_weather() {
            await TheWeatherPausesAndThenLoseAsync(DeviceType.Camera);

            await IsBackAsync(DeviceType.Camera);
            await StaysPausedAsync("the sky is unsafe");
            Assert.That(LastFaultNotice().Message, Does.EndWith(FaultReactionService.SkyGoesOnText));

            await rig.WeatherAsync(safe: true);
            await CompletedAsync();
            Assert.That(rig.Titles, Has.None.EqualTo(SafetyReactionService.WaitsForADeviceTitle));
        }

        [Test]
        public async Task A_run_the_weather_paused_waits_for_the_person_when_the_lost_device_never_comes_back([Values] bool givenUpBeforeItIsSafe) {
            faults.LingerMaxAttempts = givenUpBeforeItIsSafe ? 1 : 40;
            await TheWeatherPausesAndThenLoseAsync(DeviceType.Camera);
            if (givenUpBeforeItIsSafe) {
                await TheEpisodesEndAsync();
            }

            await rig.WeatherAsync(safe: true);
            await rig.ToldAsync(SafetyReactionService.PlanStaysPausedTitle);
            Assert.That(rig.Notices[^1].Message, Does.Contain("does not look for it any more").And.Contain("press Resume"));
            Assert.That(rig.Titles.Contains(SafetyReactionService.WaitsForADeviceTitle), Is.EqualTo(!givenUpBeforeItIsSafe));
            await StaysPausedAsync("nobody pressed Resume");
            Assert.That(rig.Safety.IsHoldingRig, Is.False, "the plan is the person's now");

            await rig.WeatherAsync(safe: false);
            await rig.WeatherAsync(safe: true);
            await StaysPausedAsync("the next bad weather does not take it over");

            await ResumeAsync();
            await CompletedAsync();
        }

        // The device they gave up is forgotten with the person's Resume.
        [Test]
        public async Task A_run_the_person_took_on_after_a_lost_device_is_brought_back_after_the_next_bad_weather() {
            faults.LingerMaxAttempts = 1;
            await StartAsync(withFrame: true, withDome: false);
            Lose(DeviceType.Camera);
            await DomeRigForSafety.UntilAsync(() => sequencer.DaemonPausedRunsAsync([id], CancellationToken.None).Result.Count == 1, "the pause for the camera");
            await TheEpisodesEndAsync();
            Assert.That(sequencer.WaitsWithoutADevice(id), Is.True);
            await ResumeAsync();
            Assert.That(sequencer.WaitsWithoutADevice(id), Is.False);

            await ItIsUnsafeAndTheMountIsParkedAsync();
            FrameInHand.Ends.SetResult();
            await PausedAsync();
            await rig.WeatherAsync(safe: true);
            await CompletedAsync();
            Assert.That(gear.Driver.Moves, Is.EqualTo((1, 1)));
        }

        [Test]
        public async Task The_persons_Resume_takes_a_run_on_that_waits_for_a_device() {
            await TheWeatherPausesAndThenLoseAsync(DeviceType.Camera);
            await rig.WeatherAsync(safe: true);
            await rig.ToldAsync(SafetyReactionService.WaitsForADeviceTitle);

            await ResumeAsync();
            await CompletedAsync();
            await DomeRigForSafety.UntilAsync(() => !rig.Safety.IsHoldingRig, "the weather reaction to let go");
            Assert.That(gear.Driver.Moves, Is.EqualTo((0, 0)));
        }

        [Test]
        public async Task Bad_weather_during_the_wait_for_a_device_keeps_the_run_paused_when_it_is_back() {
            await TheWeatherPausesAndThenLoseAsync(DeviceType.Camera);
            await rig.WeatherAsync(safe: true);
            await rig.ToldAsync(SafetyReactionService.WaitsForADeviceTitle);
            await rig.WeatherAsync(safe: false);

            await IsBackAsync(DeviceType.Camera);
            await StaysPausedAsync("the sky is unsafe");

            await rig.WeatherAsync(safe: true);
            await CompletedAsync();
            Assert.That(gear.Driver.Moves, Is.EqualTo((1, 1)));
        }

        // Lost while the mount leaves its park, or while it re-centers: it goes back, and the run waits as if it had stayed there.
        [Test]
        public async Task A_device_that_is_lost_during_the_automatic_resume_sends_the_mount_back_to_its_park([Values] bool duringTheRecenter) {
            await StartAsync(withDome: false, aimed: true);
            var lost = 0;
            void TheCameraIsLost() {
                if (Interlocked.Exchange(ref lost, 1) == 0) {
                    Lose(DeviceType.Camera);
                    DomeRigForSafety.UntilAsync(() => faults.DeviceAwayFor([id]) == DeviceType.Camera, "the pause for the camera").Wait(TimeSpan.FromSeconds(5));
                }
            }
            var solver = new Mock<ICenteringService>();
            solver.Setup(c => c.CenterOnTarget(It.IsAny<Coordinates>(), It.IsAny<CenterOptions>(), It.IsAny<IProgress<PlateSolveProgress>?>(),
                It.IsAny<IProgress<ApplicationStatus>?>(), It.IsAny<CancellationToken>())).ReturnsAsync(() => {
                    TheCameraIsLost();
                    return new PlateSolveResult { Success = true };
                });
            rig.Restart(sequencer: () => sequencer, dome: () => null, telescope: gear.Mount.Service, centering: () => solver.Object, faults: () => faults);
            await ItIsUnsafeAndTheMountIsParkedAsync();
            await PausedAsync();
            if (!duringTheRecenter) {
                gear.Driver.OnUnpark = TheCameraIsLost;
            }

            await rig.WeatherAsync(safe: true);
            await rig.ToldAsync(SafetyReactionService.WaitsForADeviceTitle);
            await DomeRigForSafety.UntilAsync(() => gear.Driver.Parked, "the park");
            await DomeRigForSafety.AWhileAsync();
            Assert.That(await StateAsync(), Is.EqualTo(SequenceRunState.Paused));
            Assert.That(gear.Driver.Parked, Is.True);
            Assert.That(rig.Titles, Has.None.Contains("resumed"));

            await IsBackAsync(DeviceType.Camera);
            await CompletedAsync();
            Assert.That(wentOn, Is.EqualTo(1));
        }

        // The last look at the devices and the release are one step: a loss in between would let the run go on without the device.
        [Test]
        public async Task The_release_asks_for_the_devices_itself() {
            await TheWeatherPausesAndThenLoseAsync(DeviceType.Camera);
            var released = false;
            Task<int> Release() {
                released = true;
                return Task.FromResult(1);
            }

            Assert.That(await faults.ResumeUnlessADeviceIsAwayAsync([id], Release), Is.Null);
            Assert.That(released, Is.False);

            await IsBackAsync(DeviceType.Camera);
            Assert.That(await faults.ResumeUnlessADeviceIsAwayAsync([id], Release), Is.EqualTo(1));
            Assert.That(released, Is.True);
        }

        // It starts guiding again only when the weather has let go of the run: a wait for that would have no end.
        [Test]
        public async Task A_guider_that_is_connected_again_and_does_not_guide_yet_does_not_hold_the_automatic_resume() {
            guider.Setup(g => g.GuidedWhenLost(It.IsAny<EquipmentFaultEvent>())).Returns(true);
            guider.Setup(g => g.RestoreGuidingAsync(It.IsAny<IReadOnlyList<Guid>>(), It.IsAny<CancellationToken>())).ReturnsAsync(() => !rig.Safety.IsHoldingRig);
            faults.GuiderRetryBackoff = [TimeSpan.FromMilliseconds(10)];
            var fault = await TheWeatherPausesAndThenLoseAsync(DeviceType.Guider);
            faults.OnRecovered(fault);

            await rig.WeatherAsync(safe: true);
            await CompletedAsync();
            await TheEpisodesEndAsync();
        }

        private async Task<EquipmentFaultEvent> TheWeatherPausesAndThenLoseAsync(DeviceType device) {
            await StartAsync(withDome: false);
            await ItIsUnsafeAndTheMountIsParkedAsync();
            await PausedAsync();
            var fault = Lose(device, "link_down");
            await DomeRigForSafety.UntilAsync(() => faults.DeviceAwayFor([id]) == device, "the pause for the device");
            return fault;
        }
    }
}
