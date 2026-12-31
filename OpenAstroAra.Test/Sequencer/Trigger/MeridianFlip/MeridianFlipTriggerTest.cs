#region "copyright"

/*
    Copyright © 2016 - 2024 Stefan Berg <isbeorn86+NINA@googlemail.com> and the N.I.N.A. contributors

    This file is part of N.I.N.A. - Nighttime Imaging 'N' Astronomy.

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
using OpenAstroAra.Sequencer.Connections;
using OpenAstroAra.Sequencer.Container;
using OpenAstroAra.Sequencer.Interfaces;
using OpenAstroAra.Sequencer.SequenceItem;
using OpenAstroAra.Sequencer.SequenceItem.Telescope;
using OpenAstroAra.Sequencer.Trigger.MeridianFlip;
using OpenAstroAra.Sequencer.Utility;
using System;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Test.Sequencer.Trigger.MeridianFlip {

    /// <summary>
    /// §58 — <see cref="MeridianFlipTrigger"/> decision logic (re-ported headless). Exercises
    /// <see cref="MeridianFlipTrigger.ShouldTrigger"/> against a mocked <see cref="ITelescopeMediator"/> +
    /// profile, with no equipment touched (the flip orchestration lives behind <see cref="IMeridianFlipExecutor"/>),
    /// including the side-of-pier projection matrix (coordinate + sidereal-time fixtures with a known
    /// <see cref="OpenAstroAra.Astrometry.MeridianFlip.ExpectedPierSide"/>).
    /// </summary>
    [TestFixture]
    public class MeridianFlipTriggerTest {
        private Mock<IProfileService> profileServiceMock = null!;
        private Mock<ITelescopeMediator> telescopeMediatorMock = null!;
        private Mock<IMeridianFlipExecutor> executorMock = null!;
        private Mock<IMeridianFlipSettings> settingsMock = null!;

        [SetUp]
        public void Setup() {
            profileServiceMock = new Mock<IProfileService>();
            telescopeMediatorMock = new Mock<ITelescopeMediator>();
            executorMock = new Mock<IMeridianFlipExecutor>();
            settingsMock = new Mock<IMeridianFlipSettings>();
            settingsMock.SetupGet(m => m.UseSideOfPier).Returns(false);
            settingsMock.SetupGet(m => m.AutoFlip).Returns(true);
            profileServiceMock.SetupGet(m => m.ActiveProfile.MeridianFlipSettings).Returns(settingsMock.Object);
        }

        private MeridianFlipTrigger CreateSUT() =>
            new(profileServiceMock.Object, telescopeMediatorMock.Object, executorMock.Object);

        private static readonly DateTimeOffset ForecastNow = new(2026, 11, 9, 10, 0, 0, TimeSpan.Zero);

        private void SetFlipWindow(double after, double maxAfter, double pause = 0) {
            settingsMock.SetupGet(m => m.MinutesAfterMeridian).Returns(after);
            settingsMock.SetupGet(m => m.MaxMinutesAfterMeridian).Returns(maxAfter);
            settingsMock.SetupGet(m => m.PauseTimeBeforeMeridian).Returns(pause);
        }

        [Test]
        public void Auto_flip_off_never_fires_inside_the_window() {
            SetFlipWindow(after: 5, maxAfter: 20);
            SetTelescope(0.2);
            Assert.That(CreateSUT().ShouldTrigger(null, null), Is.True, "precondition: this window fires");
            settingsMock.SetupGet(m => m.AutoFlip).Returns(false);
            Assert.That(CreateSUT().ShouldTrigger(null, null), Is.False);
        }

        [Test]
        public void Forecast_says_auto_flip_is_off() {
            SetFlipWindow(after: 5, maxAfter: 20);
            SetTelescope(2);
            settingsMock.SetupGet(m => m.AutoFlip).Returns(false);
            var forecast = CreateSUT().Forecast(ForecastNow);
            Assert.That(forecast, Is.EqualTo(new MeridianFlipForecast(MeridianFlipStates.AutoFlipOff, null)));
        }

        [Test]
        public void Forecast_is_due_when_the_flip_window_opens() {
            SetFlipWindow(after: 5, maxAfter: 20);
            SetTelescope(2);
            var forecast = CreateSUT().Forecast(ForecastNow);
            Assert.That(forecast.State, Is.EqualTo(MeridianFlipStates.DueAt));
            Assert.That(forecast.ExpectedUtc, Is.EqualTo(ForecastNow.AddMinutes(105)));
        }

        [Test]
        public void Forecast_comes_earlier_with_a_pause_before_the_meridian() {
            SetFlipWindow(after: 5, maxAfter: 20, pause: 10);
            SetTelescope(2);
            var forecast = CreateSUT().Forecast(ForecastNow);
            Assert.That(forecast.State, Is.EqualTo(MeridianFlipStates.DueAt));
            // A pause makes the window one instant, so the two-minute margin decides it.
            Assert.That(forecast.ExpectedUtc, Is.EqualTo(ForecastNow.AddMinutes(88)));
        }

        // #2044 S2 — follows the store's meridian_pause_min through ProfileStoreMapper.ApplyMeridian into the
        // flip window the trigger builds. With no minutes-after-meridian, the window starts that many minutes
        // before the meridian and start = end, so the stored value is a stop BEFORE the meridian, not a pause after a flip.
        [Test]
        public void Meridian_pause_min_from_the_store_opens_the_flip_window_that_many_minutes_before_the_meridian() {
            var policies = new OpenAstroAra.Server.Contracts.SafetyPoliciesDto(
                OnUnsafe: "pause_and_park", AutoResumeWhenSafe: true, ResumeDelayMin: 10,
                MeridianFlipAuto: true, MeridianPauseMin: 5, MeridianRecenter: true,
                MeridianRecalGuider: false, OnAltitudeLimit: "skip_target",
                ParkIfNoMoreTargets: true, OnGuiderLost: "pause_and_retry",
                GuiderRetryTimeoutSec: 60, SkipTargetIfRecoveryFails: true,
                // The mapper now carries the side-of-pier switch too; this case is the no-side-of-pier window.
                MeridianUseSideOfPier: false);
            var meridian = new Mock<IMeridianFlipSettings>();
            meridian.SetupAllProperties();
            var profile = new Mock<IProfile>();
            profile.SetupGet(p => p.MeridianFlipSettings).Returns(meridian.Object);
            OpenAstroAra.Server.Services.ProfileStoreMapper.ApplyMeridian(policies, profile.Object);
            meridian.Object.MinutesAfterMeridian = 0;
            meridian.Object.MaxMinutesAfterMeridian = 0;
            profileServiceMock.SetupGet(m => m.ActiveProfile.MeridianFlipSettings).Returns(meridian.Object);
            SetTelescope(2);
            var forecast = CreateSUT().Forecast(ForecastNow);
            Assert.That(forecast.State, Is.EqualTo(MeridianFlipStates.DueAt));
            // 120 min to the meridian - 5 min pause - the two-minute margin (no side of pier) = 113.
            Assert.That(forecast.ExpectedUtc, Is.EqualTo(ForecastNow.AddMinutes(113)));
        }

        // ─── #1589 — "Use telescope side of pier" from the store, on a mount that cannot show a flip ───

        private static readonly DateTimeOffset HourAngleAt = new(2026, 3, 20, 22, 0, 0, TimeSpan.Zero);

        /// <summary>The pier side a driver reports when it takes it from the sign of the hour angle
        /// (AlpacaBridge's iOptron and ZWO drivers): west before the meridian, east after it, whichever
        /// side the scope is really on.</summary>
        private static PierSide HourAnglePierSide(double raHours, double lstHours) =>
            AstroUtil.EuclidianModulus(lstHours - raHours + 12, 24) < 12 ? PierSide.pierWest : PierSide.pierEast;

        /// <summary>Saves the switch and "Stop before meridian", maps them onto NINA's real flip settings
        /// (flip 5 to 10 minutes after the meridian) and serves the daemon's own flip time for a target
        /// that many minutes past the meridian on an hour-angle mount.</summary>
        private TelescopeInfo HourAngleMountPastTheMeridian(bool useSideOfPier, double minutesPast, int pauseMin = 0) {
            var policies = new OpenAstroAra.Server.Contracts.SafetyPoliciesDto(
                OnUnsafe: "pause_and_park", AutoResumeWhenSafe: true, ResumeDelayMin: 10,
                MeridianFlipAuto: true, MeridianPauseMin: pauseMin, MeridianRecenter: true,
                MeridianRecalGuider: false, OnAltitudeLimit: "skip_target",
                ParkIfNoMoreTargets: true, OnGuiderLost: "pause_and_retry",
                GuiderRetryTimeoutSec: 60, SkipTargetIfRecoveryFails: true,
                MeridianUseSideOfPier: useSideOfPier);
            var settings = new OpenAstroAra.Profile.MeridianFlipSettings { UseSideOfPier = !useSideOfPier };
            var profile = new Mock<IProfile>();
            profile.SetupGet(p => p.MeridianFlipSettings).Returns(settings);
            OpenAstroAra.Server.Services.ProfileStoreMapper.ApplyMeridian(policies, profile.Object);
            profileServiceMock.SetupGet(m => m.ActiveProfile.MeridianFlipSettings).Returns(settings);

            var lst = OpenAstroAra.Server.Services.SiteAstrometry.LocalSiderealTimeDeg(HourAngleAt, 0) / 15.0;
            var ra = AstroUtil.EuclidianModulus(lst - minutesPast / 60.0, 24);
            var coordinates = new Coordinates(Angle.ByHours(ra), Angle.ByDegree(30), Epoch.JNOW);
            var side = HourAnglePierSide(ra, lst);
            var (siderealTime, timeToFlip) = OpenAstroAra.Server.Services.TelescopeService.MeridianBookkeeping(
                coordinates, side, settings, siteLongitudeDeg: 0, HourAngleAt);
            var info = new TelescopeInfo {
                Connected = true, TrackingEnabled = true, Coordinates = coordinates,
                SideOfPier = side, SiderealTime = siderealTime, TimeToMeridianFlip = timeToFlip,
            };
            telescopeMediatorMock.Setup(x => x.GetInfo()).Returns(info);
            return info;
        }

        // "Stop before meridian" 0, where the flip-time maths alone decides, and 5, the stored default, where
        // the trigger's own read of the switch does.
        [TestCase(0)]
        [TestCase(5)]
        public void An_hour_angle_pier_side_past_the_meridian_defers_the_flip_12_h_with_side_of_pier_on_and_flips_now_with_it_off(int pauseMin) {
            Assert.That(HourAnglePierSide(raHours: 6.5, lstHours: 6), Is.EqualTo(PierSide.pierWest), "before the meridian");
            Assert.That(HourAnglePierSide(raHours: 5.5, lstHours: 6), Is.EqualTo(PierSide.pierEast), "after the meridian");

            // An item ends 6 minutes past the meridian, inside the 5 to 10 minute flip window. The mount has
            // not flipped, but its driver already reports the after-flip side.
            var on = HourAngleMountPastTheMeridian(useSideOfPier: true, minutesPast: 6, pauseMin);
            Assert.That(on.SideOfPier, Is.EqualTo(PierSide.pierEast));
            Assert.That(on.TimeToMeridianFlip, Is.EqualTo(12.0 + 4.0 / 60.0).Within(1e-6), "on: read as flipped, so the flip is 12 h away");
            var trigger = CreateSUT();
            Assert.That(trigger.ShouldTrigger(null, NextItem(TimeSpan.FromMinutes(5)).Object), Is.False, "on: no flip tonight");
            Assert.That(trigger.Forecast(ForecastNow).ExpectedUtc, Is.GreaterThan(ForecastNow.AddHours(11)));

            var off = HourAngleMountPastTheMeridian(useSideOfPier: false, minutesPast: 6, pauseMin);
            Assert.That(off.SideOfPier, Is.EqualTo(PierSide.pierEast), "the same mount, the same reading");
            Assert.That(off.TimeToMeridianFlip, Is.EqualTo(4.0 / 60.0).Within(1e-6), "off: 4 minutes of the window are left");
            trigger = CreateSUT();
            Assert.That(trigger.ShouldTrigger(null, NextItem(TimeSpan.FromMinutes(5)).Object), Is.True, "off: the flip is due now");
            Assert.That(trigger.Forecast(ForecastNow).State, Is.EqualTo(MeridianFlipStates.WaitingForExposure));
        }

        [Test]
        public void Forecast_waits_for_the_exposure_once_the_window_is_open() {
            SetFlipWindow(after: 5, maxAfter: 20);
            SetTelescope(0.2);
            Assert.That(CreateSUT().Forecast(ForecastNow).State, Is.EqualTo(MeridianFlipStates.WaitingForExposure));
        }

        [TestCase(false, true, false, false, true)]
        [TestCase(true, false, false, false, true)]
        [TestCase(true, true, true, false, true)]
        [TestCase(true, true, false, true, true)]
        [TestCase(true, true, false, false, false)]
        public void Forecast_has_no_flip_when_the_trigger_could_not_evaluate_one(
                bool connected, bool tracking, bool parked, bool atHome, bool withCoordinates) {
            SetFlipWindow(after: 5, maxAfter: 20);
            SetTelescope(2, connected, tracking, parked, atHome, withCoordinates);
            var forecast = CreateSUT().Forecast(ForecastNow);
            Assert.That(forecast.State, Is.EqualTo(MeridianFlipStates.NoneTonight));
            Assert.That(forecast.ExpectedUtc, Is.Null);
        }

        [Test]
        public async Task Forecast_says_flipping_while_the_flip_runs() {
            SetFlipWindow(after: 5, maxAfter: 20);
            SetTelescope(2);
            telescopeMediatorMock.Setup(x => x.GetCurrentPosition())
                .Returns(new Coordinates(Angle.ByHours(5), Angle.ByDegree(20), Epoch.J2000));
            var release = new TaskCompletionSource<bool>();
            executorMock.Setup(x => x.MeridianFlip(It.IsAny<Coordinates>(), It.IsAny<TimeSpan>(),
                It.IsAny<IProgress<ApplicationStatus>>(), It.IsAny<CancellationToken>())).Returns(release.Task);
            var sut = CreateSUT();
            var running = sut.Execute(null!, new Progress<ApplicationStatus>(), CancellationToken.None);
            Assert.That(sut.Forecast(ForecastNow).State, Is.EqualTo(MeridianFlipStates.Flipping));
            release.SetResult(true);
            await running;
            Assert.That(sut.Forecast(ForecastNow).State, Is.Not.EqualTo(MeridianFlipStates.Flipping));
        }

        [Test]
        public async Task A_flip_whose_guiding_did_not_come_back_pauses_and_does_not_flip_again_on_resume() {
            // #1716: the mount has flipped, and a quick resume is still inside the flip window.
            SetFlipWindow(after: 5, maxAfter: 20);
            SetTelescope(0.2);
            telescopeMediatorMock.Setup(x => x.GetCurrentPosition())
                .Returns(new Coordinates(Angle.ByHours(5), Angle.ByDegree(20), Epoch.J2000));
            executorMock.Setup(x => x.MeridianFlip(It.IsAny<Coordinates>(), It.IsAny<TimeSpan>(), true,
                It.IsAny<IProgress<ApplicationStatus>>(), It.IsAny<CancellationToken>())).ThrowsAsync(new GuidingNotRestoredException());
            var gate = new PauseGate();
            var root = new SequenceRootContainer { PauseGate = gate };
            var sut = CreateSUT();
            sut.RecalibrateGuider = true;
            Assert.That(sut.ShouldTrigger(null, null), Is.True, "precondition: this window fires");

            await sut.Execute(root, new Progress<ApplicationStatus>(), CancellationToken.None);

            Assert.That(gate.PendingKind, Is.EqualTo(PauseKind.AwaitingUser));
            // #1589: after Resume the trigger runs once more, to bring guiding back, and never to flip.
            gate.Resume();
            executorMock.Setup(x => x.RestoreGuiding(true, It.IsAny<IProgress<ApplicationStatus>>(), It.IsAny<CancellationToken>(), It.IsAny<Func<bool>?>())).ReturnsAsync(true);
            Assert.That(sut.ShouldTrigger(null, null), Is.True, "guiding is owed, so the trigger runs");
            await sut.Execute(root, new Progress<ApplicationStatus>(), CancellationToken.None);
            executorMock.Verify(x => x.RestoreGuiding(true, It.IsAny<IProgress<ApplicationStatus>>(), It.IsAny<CancellationToken>(), It.IsAny<Func<bool>?>()), Times.Once(),
                "guiding was asked for, the plan's way");
            executorMock.Verify(x => x.MeridianFlip(It.IsAny<Coordinates>(), It.IsAny<TimeSpan>(), true,
                It.IsAny<IProgress<ApplicationStatus>>(), It.IsAny<CancellationToken>()), Times.Once(), "the flip happened: a resume must not flip again");
            Assert.That(sut.ShouldTrigger(null, null), Is.False, "and with guiding back nothing is left to do");
        }

        [Test]
        public async Task A_flip_on_a_plan_that_does_not_recalibrate_whose_guiding_did_not_come_back_pauses_and_does_not_flip_again_on_resume() {
            // #1589: the executor now says so on every plan, not only a Simple Mode one.
            SetFlipWindow(after: 5, maxAfter: 20);
            SetTelescope(0.2);
            telescopeMediatorMock.Setup(x => x.GetCurrentPosition())
                .Returns(new Coordinates(Angle.ByHours(5), Angle.ByDegree(20), Epoch.J2000));
            executorMock.Setup(x => x.MeridianFlip(It.IsAny<Coordinates>(), It.IsAny<TimeSpan>(),
                It.IsAny<IProgress<ApplicationStatus>>(), It.IsAny<CancellationToken>())).ThrowsAsync(new GuidingNotRestoredException());
            var gate = new PauseGate();
            var root = new SequenceRootContainer { PauseGate = gate };
            var sut = CreateSUT();
            Assert.That(sut.RecalibrateGuider, Is.False, "precondition: not a Simple Mode plan's trigger");
            Assert.That(sut.ShouldTrigger(null, null), Is.True, "precondition: this window fires");

            await sut.Execute(root, new Progress<ApplicationStatus>(), CancellationToken.None);

            Assert.That(gate.PendingKind, Is.EqualTo(PauseKind.AwaitingUser));
            // After Resume the trigger runs once more, to bring guiding back (#1589), never to flip.
            gate.Resume();
            executorMock.Setup(x => x.RestoreGuiding(false, It.IsAny<IProgress<ApplicationStatus>>(), It.IsAny<CancellationToken>(), It.IsAny<Func<bool>?>())).ReturnsAsync(true);
            Assert.That(sut.ShouldTrigger(null, null), Is.True, "guiding is owed, so the trigger runs");
            await sut.Execute(root, new Progress<ApplicationStatus>(), CancellationToken.None);
            executorMock.Verify(x => x.RestoreGuiding(false, It.IsAny<IProgress<ApplicationStatus>>(), It.IsAny<CancellationToken>(), It.IsAny<Func<bool>?>()), Times.Once());
            executorMock.Verify(x => x.MeridianFlip(It.IsAny<Coordinates>(), It.IsAny<TimeSpan>(),
                It.IsAny<IProgress<ApplicationStatus>>(), It.IsAny<CancellationToken>()), Times.Once(), "the flip happened: a resume must not flip again");
            Assert.That(sut.ShouldTrigger(null, null), Is.False, "and with guiding back nothing is left to do");
        }

        [TestCase(true)]
        [TestCase(false)]
        public async Task The_trigger_passes_on_whether_the_plan_recalibrates_the_guider(bool recalibrate) {
            // #1716
            SetFlipWindow(after: 5, maxAfter: 20);
            SetTelescope(2);
            telescopeMediatorMock.Setup(x => x.GetCurrentPosition())
                .Returns(new Coordinates(Angle.ByHours(5), Angle.ByDegree(20), Epoch.J2000));
            executorMock.Setup(x => x.MeridianFlip(It.IsAny<Coordinates>(), It.IsAny<TimeSpan>(),
                It.IsAny<IProgress<ApplicationStatus>>(), It.IsAny<CancellationToken>())).ReturnsAsync(true);
            executorMock.Setup(x => x.MeridianFlip(It.IsAny<Coordinates>(), It.IsAny<TimeSpan>(), true,
                It.IsAny<IProgress<ApplicationStatus>>(), It.IsAny<CancellationToken>())).ReturnsAsync(true);
            var sut = CreateSUT();
            sut.RecalibrateGuider = recalibrate;

            await sut.Execute(null!, new Progress<ApplicationStatus>(), CancellationToken.None);

            executorMock.Verify(x => x.MeridianFlip(It.IsAny<Coordinates>(), It.IsAny<TimeSpan>(), true,
                It.IsAny<IProgress<ApplicationStatus>>(), It.IsAny<CancellationToken>()), recalibrate ? Times.Once() : Times.Never());
            Assert.That(((MeridianFlipTrigger)sut.Clone()).RecalibrateGuider, Is.EqualTo(recalibrate));
        }

        [Test]
        public void Forecast_keeps_the_frame_length_when_the_trigger_is_asked_about_a_step_with_no_length() {
            // One trigger on a target's Imaging group is also asked before a filter change and before a
            // filter loop (length 0). The flip still waits for the next frame, so the countdown must not
            // move later while the run sits at the filter change.
            SetFlipWindow(after: 5, maxAfter: 5);
            SetTelescope(2);
            var frame = new Mock<ISequenceItem>();
            frame.Setup(x => x.GetEstimatedDuration()).Returns(TimeSpan.FromMinutes(10));
            var filterChange = new Mock<ISequenceItem>();
            filterChange.Setup(x => x.GetEstimatedDuration()).Returns(TimeSpan.Zero);
            var sut = CreateSUT();
            Assert.That(sut.ShouldTrigger(null, frame.Object), Is.False, "the flip is well ahead");
            var beforeTheFilterChange = sut.Forecast(ForecastNow).ExpectedUtc;

            Assert.That(sut.ShouldTrigger(frame.Object, filterChange.Object), Is.False);

            Assert.That(sut.Forecast(ForecastNow).ExpectedUtc, Is.EqualTo(beforeTheFilterChange));
            // 120 min to the end of the window, less the 10 minute frame and the two-minute margin (no pier side).
            Assert.That(beforeTheFilterChange, Is.EqualTo(ForecastNow.AddMinutes(108)));
        }

        [TestCase(5, 20, 0)]
        [TestCase(5, 5, 0)]
        [TestCase(5, 20, 10)]
        public void Forecast_matches_when_the_trigger_fires_within_a_minute(double after, double maxAfter, double pause) {
            SetFlipWindow(after, maxAfter, pause);
            var next = new Mock<ISequenceItem>();
            next.Setup(x => x.GetEstimatedDuration()).Returns(TimeSpan.FromMinutes(10));
            const double startHours = 2;
            SetTelescope(startHours);
            var sut = CreateSUT();
            Assert.That(sut.ShouldTrigger(null, next.Object), Is.False, "the flip is well ahead");
            var expected = sut.Forecast(ForecastNow).ExpectedUtc;
            Assert.That(expected, Is.Not.Null);
            var seconds = 0;
            do {
                seconds += 30;
                SetTelescope(startHours - seconds / 3600.0);
            } while (!sut.ShouldTrigger(null, next.Object) && seconds < 3 * 3600);
            var fired = ForecastNow.AddSeconds(seconds);
            Assert.That(Math.Abs((fired - expected!.Value).TotalSeconds), Is.LessThanOrEqualTo(60));
        }

        private void SetTelescope(double timeToMeridianFlipHours, bool connected = true, bool tracking = true, bool parked = false, bool atHome = false, bool withCoordinates = true) {
            telescopeMediatorMock.Setup(x => x.GetInfo()).Returns(new TelescopeInfo {
                Connected = connected,
                TrackingEnabled = tracking,
                AtPark = parked,
                AtHome = atHome,
                TimeToMeridianFlip = timeToMeridianFlipHours,
                // A position is required to evaluate a flip (#1221); tests that want the "unknown position"
                // guard opt out explicitly.
                Coordinates = withCoordinates ? new Coordinates(Angle.ByHours(5), Angle.ByDegree(20), Epoch.J2000) : null!,
            });
        }

        private static Mock<ISequenceItem> NextItem(TimeSpan duration) {
            var m = new Mock<ISequenceItem>();
            m.Setup(x => x.GetEstimatedDuration()).Returns(duration);
            return m;
        }

        [Test]
        public void Clone_produces_a_distinct_instance_preserving_metadata() {
            var initial = CreateSUT();
            initial.Icon = "MeridianFlipSVG";

            var sut = (MeridianFlipTrigger)initial.Clone();

            Assert.That(sut, Is.Not.SameAs(initial));
            Assert.That(sut.Icon, Is.EqualTo("MeridianFlipSVG"));
        }

        [Test]
        public void ShouldTrigger_returns_false_when_the_telescope_is_disconnected() {
            SetTelescope(timeToMeridianFlipHours: 10, connected: false);
            Assert.That(CreateSUT().ShouldTrigger(null, NextItem(TimeSpan.FromMinutes(5)).Object), Is.False);
        }

        [Test]
        public void ShouldTrigger_returns_false_when_time_to_meridian_is_NaN() {
            SetTelescope(timeToMeridianFlipHours: double.NaN);
            Assert.That(CreateSUT().ShouldTrigger(null, NextItem(TimeSpan.FromMinutes(5)).Object), Is.False);
        }

        [Test]
        public void ShouldTrigger_returns_false_when_parked() {
            SetTelescope(timeToMeridianFlipHours: 0, parked: true);
            Assert.That(CreateSUT().ShouldTrigger(null, NextItem(TimeSpan.Zero).Object), Is.False);
        }

        [Test]
        public void ShouldTrigger_returns_false_when_at_home() {
            SetTelescope(timeToMeridianFlipHours: 0, atHome: true);
            Assert.That(CreateSUT().ShouldTrigger(null, NextItem(TimeSpan.Zero).Object), Is.False);
        }

        [Test]
        public void ShouldTrigger_returns_false_when_not_tracking() {
            SetTelescope(timeToMeridianFlipHours: 0, tracking: false);
            Assert.That(CreateSUT().ShouldTrigger(null, NextItem(TimeSpan.Zero).Object), Is.False);
        }

        [Test]
        public void ShouldTrigger_returns_false_when_coordinates_are_unknown() {
            // #1221: Coordinates stays null before the first position read, and for the whole session on a
            // mount whose EquatorialSystem can't be read (#1220). The trigger must skip, not throw, even when
            // the flip window has already arrived and the previous guards all pass.
            settingsMock.SetupGet(m => m.MinutesAfterMeridian).Returns(5);
            settingsMock.SetupGet(m => m.MaxMinutesAfterMeridian).Returns(5);
            settingsMock.SetupGet(m => m.PauseTimeBeforeMeridian).Returns(0);
            SetTelescope(timeToMeridianFlipHours: 0, withCoordinates: false);

            var sut = CreateSUT();
            bool should = true;
            Assert.DoesNotThrow(() => should = sut.ShouldTrigger(null, NextItem(TimeSpan.Zero).Object));
            Assert.That(should, Is.False);
            Assert.That(sut.EarliestFlipTime, Is.EqualTo(DateTime.MinValue));
            Assert.That(sut.LatestFlipTime, Is.EqualTo(DateTime.MinValue));
        }

        [Test]
        public void ShouldTrigger_returns_false_when_coordinates_are_unknown_with_side_of_pier() {
            // Same guard on the side-of-pier path: ExpectedPierSide transforms the coordinates, so a null
            // position must never reach it.
            settingsMock.SetupGet(m => m.UseSideOfPier).Returns(true);
            settingsMock.SetupGet(m => m.MinutesAfterMeridian).Returns(5);
            settingsMock.SetupGet(m => m.MaxMinutesAfterMeridian).Returns(5);
            settingsMock.SetupGet(m => m.PauseTimeBeforeMeridian).Returns(0);
            telescopeMediatorMock.Setup(x => x.GetInfo()).Returns(new TelescopeInfo {
                Connected = true,
                TrackingEnabled = true,
                TimeToMeridianFlip = TimeSpan.FromMinutes(4).TotalHours,
                SiderealTime = 6,
                SideOfPier = PierSide.pierEast,
                Coordinates = null!,
            });

            bool should = true;
            Assert.DoesNotThrow(() => should = CreateSUT().ShouldTrigger(null, NextItem(TimeSpan.FromMinutes(10)).Object));
            Assert.That(should, Is.False);
        }

        [Test]
        public void ShouldTrigger_returns_true_when_time_to_meridian_flip_has_arrived() {
            settingsMock.SetupGet(m => m.MinutesAfterMeridian).Returns(5);
            settingsMock.SetupGet(m => m.MaxMinutesAfterMeridian).Returns(5);
            settingsMock.SetupGet(m => m.PauseTimeBeforeMeridian).Returns(0);
            SetTelescope(timeToMeridianFlipHours: 0);
            Assert.That(CreateSUT().ShouldTrigger(null, NextItem(TimeSpan.Zero).Object), Is.True);
        }

        // No pause, no side-of-pier: a flip fires once the remaining time falls into the [min, max] window.
        // minAfter/maxAfter in minutes; remaining is the telescope's reported minutes-to-flip.
        [Test]
        [TestCase(5, 5, -1, true)]
        [TestCase(5, 5, 0, true)]
        [TestCase(5, 5, 2, true)]
        [TestCase(5, 5, 5, true)]
        [TestCase(5, 10, 8, false)]
        [TestCase(5, 10, 10, false)]
        [TestCase(5, 10, 11, false)]
        public void ShouldTrigger_no_pause_no_pierside_flips_inside_the_window(double minAfter, double maxAfter, double remainingMinutes, bool expectFlip) {
            settingsMock.SetupGet(m => m.MinutesAfterMeridian).Returns(minAfter);
            settingsMock.SetupGet(m => m.MaxMinutesAfterMeridian).Returns(maxAfter);
            settingsMock.SetupGet(m => m.PauseTimeBeforeMeridian).Returns(0);
            SetTelescope(timeToMeridianFlipHours: TimeSpan.FromMinutes(remainingMinutes).TotalHours);

            var should = CreateSUT().ShouldTrigger(null, NextItem(TimeSpan.FromMinutes(minAfter)).Object);

            Assert.That(should, Is.EqualTo(expectFlip));
        }

        // ─── §58 side-of-pier projection matrix ─────────────────────────────
        // Fixtures pin the local sidereal time at 6 h and place the target by an
        // RA offset, so ExpectedPierSide is known analytically ((RA − LST) mod 24
        // < 12 → pierWest, else pierEast; JNOW coordinates so no epoch drift):
        //   offset +6 h → expected WEST (now and after any ≤ 5 min projection)
        //   offset +18 h → expected EAST (same robustness)
        // remaining ≤ next-item ⇒ the "no remaining time" branch projects the
        // pier side past the flip; remaining > next-item ⇒ the "time remaining"
        // branch compares against the CURRENT expectation, where a mismatch only
        // fires inside the delayed-flip window [11 h − maxAfter − pause, 12 h].
        [Test]
        // No remaining time (4 min ≤ 10 min next item) — projected expectation:
        [TestCase(6.0, PierSide.pierWest, 4, 10, false, TestName = "PierMatrix: no time left, already on the expected (west) side → no flip")]
        [TestCase(6.0, PierSide.pierEast, 4, 10, true, TestName = "PierMatrix: no time left, on the wrong side of an expected-west target → flip")]
        [TestCase(18.0, PierSide.pierEast, 4, 10, false, TestName = "PierMatrix: no time left, already on the expected (east) side → no flip")]
        [TestCase(18.0, PierSide.pierWest, 4, 10, true, TestName = "PierMatrix: no time left, on the wrong side of an expected-east target → flip")]
        // Time remaining (remaining > next item) — current expectation:
        [TestCase(6.0, PierSide.pierWest, 60, 5, false, TestName = "PierMatrix: time remains and the pier side matches → no flip")]
        [TestCase(6.0, PierSide.pierEast, 60, 5, false, TestName = "PierMatrix: time remains, mismatch outside the delayed window → no flip yet")]
        [TestCase(6.0, PierSide.pierEast, 690, 5, true, TestName = "PierMatrix: mismatch inside the delayed window (11.5 h) → the missed flip fires")]
        [TestCase(18.0, PierSide.pierWest, 690, 5, true, TestName = "PierMatrix: mismatch inside the delayed window, east-expected variant → fires")]
        [TestCase(6.0, PierSide.pierEast, 725, 5, false, TestName = "PierMatrix: mismatch past the 12 h ceiling → not a delayed flip")]
        public void ShouldTrigger_side_of_pier_projection_matrix(double raOffsetHours, PierSide currentSide, double remainingMinutes, double nextMinutes, bool expectFlip) {
            const double lstHours = 6;
            settingsMock.SetupGet(m => m.UseSideOfPier).Returns(true);
            settingsMock.SetupGet(m => m.MinutesAfterMeridian).Returns(5);
            settingsMock.SetupGet(m => m.MaxMinutesAfterMeridian).Returns(5);
            settingsMock.SetupGet(m => m.PauseTimeBeforeMeridian).Returns(0);
            telescopeMediatorMock.Setup(x => x.GetInfo()).Returns(new TelescopeInfo {
                Connected = true,
                TrackingEnabled = true,
                TimeToMeridianFlip = TimeSpan.FromMinutes(remainingMinutes).TotalHours,
                SiderealTime = lstHours,
                SideOfPier = currentSide,
                Coordinates = new Coordinates(Angle.ByHours(AstroUtil.EuclidianModulus(lstHours + raOffsetHours, 24)), Angle.ByDegree(20), Epoch.JNOW),
            });

            var should = CreateSUT().ShouldTrigger(null, NextItem(TimeSpan.FromMinutes(nextMinutes)).Object);

            Assert.That(should, Is.EqualTo(expectFlip));
        }

        [Test]
        public void ShouldTrigger_pierUnknown_falls_back_to_the_no_pier_evaluation() {
            // UseSideOfPier on, but the driver reports pierUnknown: the projection is
            // impossible, so the trigger evaluates like the no-pier path — which adds a
            // 2-minute safety window to the next item's duration.
            settingsMock.SetupGet(m => m.UseSideOfPier).Returns(true);
            settingsMock.SetupGet(m => m.MinutesAfterMeridian).Returns(5);
            settingsMock.SetupGet(m => m.MaxMinutesAfterMeridian).Returns(5);
            settingsMock.SetupGet(m => m.PauseTimeBeforeMeridian).Returns(0);
            telescopeMediatorMock.Setup(x => x.GetInfo()).Returns(new TelescopeInfo {
                Connected = true,
                TrackingEnabled = true,
                TimeToMeridianFlip = TimeSpan.FromMinutes(11).TotalHours,
                SiderealTime = 6,
                SideOfPier = PierSide.pierUnknown,
                Coordinates = new Coordinates(Angle.ByHours(12), Angle.ByDegree(20), Epoch.JNOW),
            });

            // 11 min remaining ≤ 10 min next + 2 min no-pier window → fires; the pier-side
            // path with these fixtures (expected west, matching) would have said no.
            var should = CreateSUT().ShouldTrigger(null, NextItem(TimeSpan.FromMinutes(10)).Object);

            Assert.That(should, Is.True);
        }

        [Test]
        public async Task ShouldTrigger_skips_a_second_flip_for_the_same_target_within_11h() {
            // A successful flip records (lastFlipTime, lastFlipCoordinates); evaluating again for the same
            // target inside 11 h (with side-of-pier off) must not re-fire — the dedup guard.
            var coords = new Coordinates(Angle.ByHours(5), Angle.ByDegree(20), Epoch.J2000);
            telescopeMediatorMock.Setup(x => x.GetCurrentPosition()).Returns(coords);
            telescopeMediatorMock.Setup(x => x.GetInfo()).Returns(new TelescopeInfo {
                Connected = true,
                TrackingEnabled = true,
                TimeToMeridianFlip = 1,
                Coordinates = coords,
            });
            executorMock
                .Setup(x => x.MeridianFlip(It.IsAny<Coordinates>(), It.IsAny<TimeSpan>(), It.IsAny<IProgress<ApplicationStatus>>(), It.IsAny<CancellationToken>()))
                .ReturnsAsync(true);

            var sut = CreateSUT();
            await sut.Execute(null!, new Progress<ApplicationStatus>(), CancellationToken.None);

            var should = sut.ShouldTrigger(null, NextItem(TimeSpan.Zero).Object);
            Assert.That(should, Is.False);
        }

        // ─── #1589 — "Use telescope side of pier" on, and a mount that reports no pier side ───
        // The trigger goes by time alone for such a mount (the pierUnknown case above), so after its flip
        // the time still reads "inside the flip window". Only the trigger's own record of the flip says
        // the flip is done. That record is read while the side reads unknown, and never while it is known.

        private static readonly Coordinates NoSideTarget = new(Angle.ByHours(5), Angle.ByDegree(20), Epoch.JNOW);
        private static readonly TimeSpan OneMinuteFrame = TimeSpan.FromMinutes(1);

        /// <summary>Side of pier on, and a tracking mount that reports <paramref name="side"/>, this many
        /// minutes before the end of the flip window. With a window of 5 to 10 minutes after the meridian,
        /// 4 and 3 minutes left are both inside it.</summary>
        private void SideOfPierOnAndTheMountReports(PierSide side, double minutesLeft, Coordinates? at = null) {
            settingsMock.SetupGet(m => m.UseSideOfPier).Returns(true);
            telescopeMediatorMock.Setup(x => x.GetCurrentPosition()).Returns(NoSideTarget);
            telescopeMediatorMock.Setup(x => x.GetInfo()).Returns(new TelescopeInfo {
                Connected = true,
                TrackingEnabled = true,
                TimeToMeridianFlip = TimeSpan.FromMinutes(minutesLeft).TotalHours,
                SiderealTime = 5.1,
                SideOfPier = side,
                Coordinates = at ?? NoSideTarget,
            });
        }

        /// <summary>The trigger at the boundary 4 minutes before the end of a 5 to 10 minute window, with
        /// the flip due there.</summary>
        private MeridianFlipTrigger ATriggerWithItsFlipDue(PierSide side, double pause = 0) {
            SetFlipWindow(after: 5, maxAfter: 10, pause);
            SideOfPierOnAndTheMountReports(side, minutesLeft: 4);
            var sut = CreateSUT();
            Assert.That(sut.ShouldTrigger(null, NextItem(OneMinuteFrame).Object), Is.True, "precondition: the flip is due");
            return sut;
        }

        private void TheFlipWorks() =>
            executorMock.Setup(x => x.MeridianFlip(It.IsAny<Coordinates>(), It.IsAny<TimeSpan>(), It.IsAny<IProgress<ApplicationStatus>>(), It.IsAny<CancellationToken>()))
                .ReturnsAsync(true);

        // ("Stop before meridian" in minutes: with 0 the flip is due inside the window; with 5 the window
        // is one instant, and the time left alone says the flip is due)
        [TestCase(0)]
        [TestCase(5)]
        public async Task With_side_of_pier_on_a_mount_with_no_pier_side_is_not_flipped_again_after_its_flip(int pauseMin) {
            var sut = ATriggerWithItsFlipDue(PierSide.pierUnknown, pauseMin);
            TheFlipWorks();

            await sut.Execute(null!, new Progress<ApplicationStatus>(), CancellationToken.None);

            // The next boundary, a minute later: the same target, the window still open, the mount still silent.
            SideOfPierOnAndTheMountReports(PierSide.pierUnknown, minutesLeft: 3);
            Assert.That(sut.ShouldTrigger(null, NextItem(OneMinuteFrame).Object), Is.False, "the flip is done: no second one");
        }

        [Test]
        public async Task With_side_of_pier_on_the_flip_of_a_no_side_mount_is_remembered_only_near_where_it_flipped() {
            // The record is for one target: less than 20 arc minutes from where the trigger flipped. A plan
            // made by hand can carry one trigger above two targets, and the second still gets its own flip.
            var sut = ATriggerWithItsFlipDue(PierSide.pierUnknown);
            TheFlipWorks();
            await sut.Execute(null!, new Progress<ApplicationStatus>(), CancellationToken.None);

            var near = new Coordinates(Angle.ByHours(5), Angle.ByDegree(20 + 19.0 / 60), Epoch.JNOW);
            SideOfPierOnAndTheMountReports(PierSide.pierUnknown, minutesLeft: 3, at: near);
            Assert.That(sut.ShouldTrigger(null, NextItem(OneMinuteFrame).Object), Is.False, "19 arc minutes away is the same target");

            var far = new Coordinates(Angle.ByHours(5), Angle.ByDegree(20 + 21.0 / 60), Epoch.JNOW);
            SideOfPierOnAndTheMountReports(PierSide.pierUnknown, minutesLeft: 3, at: far);
            Assert.That(sut.ShouldTrigger(null, NextItem(OneMinuteFrame).Object), Is.True, "21 arc minutes away is another target: it is flipped");
        }

        [Test]
        public async Task With_side_of_pier_on_the_flip_is_remembered_only_while_the_mount_reports_no_side() {
            // A mount that says which side it is on is believed over the trigger's record: when it reads
            // the old side again inside the window, it is flipped again, as before #1589.
            var sut = ATriggerWithItsFlipDue(PierSide.pierUnknown);
            TheFlipWorks();
            await sut.Execute(null!, new Progress<ApplicationStatus>(), CancellationToken.None);

            SideOfPierOnAndTheMountReports(PierSide.pierUnknown, minutesLeft: 3);
            Assert.That(sut.ShouldTrigger(null, NextItem(OneMinuteFrame).Object), Is.False, "no side: the record decides");

            SideOfPierOnAndTheMountReports(PierSide.pierWest, minutesLeft: 3);
            Assert.That(sut.ShouldTrigger(null, NextItem(OneMinuteFrame).Object), Is.True, "a known side: the record is not read");
        }

        [Test]
        public async Task With_side_of_pier_on_one_unreadable_pier_side_after_a_flip_does_not_flip_the_mount_again() {
            // A mount that reports its side, flipped. At the next boundary the side cannot be read (the
            // mount service turns a failed read into "unknown"), so the time alone reads "inside the window".
            var sut = ATriggerWithItsFlipDue(PierSide.pierWest);
            TheFlipWorks();
            await sut.Execute(null!, new Progress<ApplicationStatus>(), CancellationToken.None);

            SideOfPierOnAndTheMountReports(PierSide.pierUnknown, minutesLeft: 3);
            Assert.That(sut.ShouldTrigger(null, NextItem(OneMinuteFrame).Object), Is.False, "one failed read is not a reason to flip again");
        }

        [Test]
        public async Task Forecast_has_no_flip_after_the_flip_of_a_mount_with_no_pier_side() {
            var sut = ATriggerWithItsFlipDue(PierSide.pierUnknown);
            Assert.That(sut.Forecast(ForecastNow).State, Is.EqualTo(MeridianFlipStates.WaitingForExposure), "precondition: the countdown shows the flip");
            TheFlipWorks();
            await sut.Execute(null!, new Progress<ApplicationStatus>(), CancellationToken.None);

            SideOfPierOnAndTheMountReports(PierSide.pierUnknown, minutesLeft: 3);
            Assert.That(sut.Forecast(ForecastNow), Is.EqualTo(new MeridianFlipForecast(MeridianFlipStates.NoneTonight, null)));
        }

        [Test]
        public async Task With_side_of_pier_on_a_failed_flip_of_a_no_side_mount_is_tried_again_and_a_flip_that_worked_is_not() {
            // Only a flip that worked is on the trigger's record. A failed one pauses the run, and the
            // boundary after Resume must ask for the flip again.
            var sut = ATriggerWithItsFlipDue(PierSide.pierUnknown);
            executorMock.SetupSequence(x => x.MeridianFlip(It.IsAny<Coordinates>(), It.IsAny<TimeSpan>(), It.IsAny<IProgress<ApplicationStatus>>(), It.IsAny<CancellationToken>()))
                .ReturnsAsync(false)
                .ReturnsAsync(true);
            var gate = new PauseGate();
            var root = new SequenceRootContainer { PauseGate = gate };

            await sut.Execute(root, new Progress<ApplicationStatus>(), CancellationToken.None);

            Assert.That(gate.PendingKind, Is.EqualTo(PauseKind.AwaitingUser), "the failed flip pauses the run");
            SideOfPierOnAndTheMountReports(PierSide.pierUnknown, minutesLeft: 3);
            Assert.That(sut.ShouldTrigger(null, NextItem(OneMinuteFrame).Object), Is.True, "the flip failed: it is tried again");

            await sut.Execute(root, new Progress<ApplicationStatus>(), CancellationToken.None);

            SideOfPierOnAndTheMountReports(PierSide.pierUnknown, minutesLeft: 2);
            Assert.That(sut.ShouldTrigger(null, NextItem(OneMinuteFrame).Object), Is.False, "the second try worked: no third");
        }

        [Test]
        public async Task A_flip_of_a_no_side_mount_whose_guiding_did_not_come_back_is_not_flipped_again_on_resume() {
            // #1716 on a mount with no pier side: the mount has flipped, the run waits for the user, and a
            // Resume inside the window must not run the flip a second time.
            var sut = ATriggerWithItsFlipDue(PierSide.pierUnknown);
            sut.RecalibrateGuider = true;
            executorMock.Setup(x => x.MeridianFlip(It.IsAny<Coordinates>(), It.IsAny<TimeSpan>(), true,
                It.IsAny<IProgress<ApplicationStatus>>(), It.IsAny<CancellationToken>())).ThrowsAsync(new GuidingNotRestoredException());
            var gate = new PauseGate();
            var root = new SequenceRootContainer { PauseGate = gate };

            await sut.Execute(root, new Progress<ApplicationStatus>(), CancellationToken.None);

            Assert.That(gate.PendingKind, Is.EqualTo(PauseKind.AwaitingUser));
            SideOfPierOnAndTheMountReports(PierSide.pierUnknown, minutesLeft: 3);
            // After Resume the trigger runs once more, to bring guiding back (#1589), never to flip.
            gate.Resume();
            executorMock.Setup(x => x.RestoreGuiding(true, It.IsAny<IProgress<ApplicationStatus>>(), It.IsAny<CancellationToken>(), It.IsAny<Func<bool>?>())).ReturnsAsync(true);
            Assert.That(sut.ShouldTrigger(null, NextItem(OneMinuteFrame).Object), Is.True, "guiding is owed, so the trigger runs");
            await sut.Execute(root, new Progress<ApplicationStatus>(), CancellationToken.None);
            executorMock.Verify(x => x.RestoreGuiding(true, It.IsAny<IProgress<ApplicationStatus>>(), It.IsAny<CancellationToken>(), It.IsAny<Func<bool>?>()), Times.Once());
            executorMock.Verify(x => x.MeridianFlip(It.IsAny<Coordinates>(), It.IsAny<TimeSpan>(), true,
                It.IsAny<IProgress<ApplicationStatus>>(), It.IsAny<CancellationToken>()), Times.Once(), "the flip happened: a resume must not flip again");
            SideOfPierOnAndTheMountReports(PierSide.pierUnknown, minutesLeft: 2);
            Assert.That(sut.ShouldTrigger(null, NextItem(OneMinuteFrame).Object), Is.False, "and with guiding back nothing is left to do: no second flip");
        }

        [Test]
        public async Task Execute_throws_when_no_target_coordinates_are_available() {
            // Context has none AND the mount returns null (disconnected mid-decision) — fail loud, don't
            // continue un-flipped.
            telescopeMediatorMock.Setup(x => x.GetCurrentPosition()).Returns((Coordinates)null!);
            telescopeMediatorMock.Setup(x => x.GetInfo()).Returns(new TelescopeInfo { Connected = true, TimeToMeridianFlip = 1 });
            var sut = CreateSUT();
            await Assert.ThrowsAsync<InvalidOperationException>(
                () => sut.Execute(null!, new Progress<ApplicationStatus>(), CancellationToken.None));
        }

        private static Mock<IDeepSkyObjectContainer> TargetContext(Coordinates coords) {
            // A real context chain: RetrieveContextCoordinates needs Target.InputCoordinates
            // AND Target.DeepSkyObject non-null before it yields the coordinates.
            var target = new InputTarget(Angle.ByDegree(45), Angle.ByDegree(0), null) {
                InputCoordinates = new InputCoordinates(coords),
                DeepSkyObject = new DeepSkyObject("test-target", coords, null),
            };
            var container = new Mock<IDeepSkyObjectContainer>();
            container.Setup(x => x.GetItemsSnapshot()).Returns([]);
            container.SetupGet(x => x.Target).Returns(target);
            return container;
        }

        [Test]
        public async Task Execute_keeps_a_real_vernal_equinox_target_when_the_mount_points_there() {
            // RA 0h / Dec 0° of the go-to that comes next is only "unset" when the mount is elsewhere;
            // pointing at it (within 1°) means the user really is imaging the equinox region.
            var equinox = new Coordinates(Angle.ByHours(0), Angle.ByDegree(0), Epoch.J2000);
            var nearby = new Coordinates(Angle.ByDegree(0.2), Angle.ByDegree(0.2), Epoch.J2000);
            telescopeMediatorMock.Setup(x => x.GetCurrentPosition()).Returns(nearby);
            telescopeMediatorMock.Setup(x => x.GetInfo()).Returns(new TelescopeInfo { Connected = true, TimeToMeridianFlip = 1 });
            Coordinates? flipped = null;
            executorMock
                .Setup(x => x.MeridianFlip(It.IsAny<Coordinates>(), It.IsAny<TimeSpan>(), It.IsAny<IProgress<ApplicationStatus>>(), It.IsAny<CancellationToken>()))
                .Callback<Coordinates, TimeSpan, IProgress<ApplicationStatus>, CancellationToken>((c, _, _, _) => flipped = c)
                .ReturnsAsync(true);

            var sut = CreateSUT();
            sut.FlipDueBefore(new SlewScopeToRaDec(telescopeMediatorMock.Object, Mock.Of<IGuiderRole>()) { Coordinates = new InputCoordinates(equinox) });
            await sut.Execute(new SequentialContainer(), new Progress<ApplicationStatus>(), CancellationToken.None);

            Assert.That(flipped, Is.Not.Null);
            Assert.That(flipped!.RA, Is.EqualTo(0));
            Assert.That(flipped.Dec, Is.EqualTo(0));
        }

        [Test]
        public async Task Execute_substitutes_the_current_position_for_a_zero_target_when_the_mount_is_elsewhere() {
            // The inherited NINA heuristic: an exactly-0/0 target with the mount pointing
            // somewhere else entirely is a never-filled default, not a real target.
            var zero = new Coordinates(Angle.ByHours(0), Angle.ByDegree(0), Epoch.J2000);
            var actual = new Coordinates(Angle.ByHours(5), Angle.ByDegree(20), Epoch.J2000);
            telescopeMediatorMock.Setup(x => x.GetCurrentPosition()).Returns(actual);
            telescopeMediatorMock.Setup(x => x.GetInfo()).Returns(new TelescopeInfo { Connected = true, TimeToMeridianFlip = 1 });
            Coordinates? flipped = null;
            executorMock
                .Setup(x => x.MeridianFlip(It.IsAny<Coordinates>(), It.IsAny<TimeSpan>(), It.IsAny<IProgress<ApplicationStatus>>(), It.IsAny<CancellationToken>()))
                .Callback<Coordinates, TimeSpan, IProgress<ApplicationStatus>, CancellationToken>((c, _, _, _) => flipped = c)
                .ReturnsAsync(true);

            await CreateSUT().Execute(TargetContext(zero).Object, new Progress<ApplicationStatus>(), CancellationToken.None);

            Assert.That(flipped, Is.Not.Null);
            Assert.That(flipped!.RA, Is.EqualTo(5).Within(1e-9));
            Assert.That(flipped.Dec, Is.EqualTo(20).Within(1e-9));
        }

        [Test]
        public async Task Execute_throws_when_the_executor_reports_failure_and_no_pause_gate_is_wired() {
            // No root/gate reachable (standalone execution): the only safe halt is
            // the old throw → Failed path. Continuing un-flipped is never an option.
            var coords = new Coordinates(Angle.ByHours(5), Angle.ByDegree(20), Epoch.J2000);
            telescopeMediatorMock.Setup(x => x.GetCurrentPosition()).Returns(coords);
            telescopeMediatorMock.Setup(x => x.GetInfo()).Returns(new TelescopeInfo { Connected = true, TimeToMeridianFlip = 1, Coordinates = coords });
            executorMock
                .Setup(x => x.MeridianFlip(It.IsAny<Coordinates>(), It.IsAny<TimeSpan>(), It.IsAny<IProgress<ApplicationStatus>>(), It.IsAny<CancellationToken>()))
                .ReturnsAsync(false);
            var sut = CreateSUT();
            await Assert.ThrowsAsync<InvalidOperationException>(
                () => sut.Execute(null!, new Progress<ApplicationStatus>(), CancellationToken.None));
        }

        [Test]
        public async Task Execute_pauses_the_run_awaiting_user_instead_of_throwing_when_a_gate_is_wired() {
            // §58.12 — with the run's pause gate reachable through the root, a failed
            // flip arms it as AwaitingUser (the executor has already safe-rested the
            // mount and notified) instead of failing the whole run. The engine then
            // suspends before the next instruction; resume re-attempts the flip.
            var coords = new Coordinates(Angle.ByHours(5), Angle.ByDegree(20), Epoch.J2000);
            telescopeMediatorMock.Setup(x => x.GetCurrentPosition()).Returns(coords);
            telescopeMediatorMock.Setup(x => x.GetInfo()).Returns(new TelescopeInfo { Connected = true, TimeToMeridianFlip = 1, Coordinates = coords });
            executorMock
                .Setup(x => x.MeridianFlip(It.IsAny<Coordinates>(), It.IsAny<TimeSpan>(), It.IsAny<IProgress<ApplicationStatus>>(), It.IsAny<CancellationToken>()))
                .ReturnsAsync(false);
            var gate = new PauseGate();
            var root = new SequenceRootContainer { PauseGate = gate };

            var sut = CreateSUT();
            await sut.Execute(root, new Progress<ApplicationStatus>(), CancellationToken.None);

            Assert.That(gate.IsPauseRequested, Is.True, "the failed flip must arm the gate");
            Assert.That(gate.PendingKind, Is.EqualTo(PauseKind.AwaitingUser));
        }

        [Test]
        public async Task Execute_still_throws_on_failure_when_the_root_has_no_gate() {
            // A root without a wired gate (pause unavailable) must keep the halt path.
            var coords = new Coordinates(Angle.ByHours(5), Angle.ByDegree(20), Epoch.J2000);
            telescopeMediatorMock.Setup(x => x.GetCurrentPosition()).Returns(coords);
            telescopeMediatorMock.Setup(x => x.GetInfo()).Returns(new TelescopeInfo { Connected = true, TimeToMeridianFlip = 1, Coordinates = coords });
            executorMock
                .Setup(x => x.MeridianFlip(It.IsAny<Coordinates>(), It.IsAny<TimeSpan>(), It.IsAny<IProgress<ApplicationStatus>>(), It.IsAny<CancellationToken>()))
                .ReturnsAsync(false);
            var root = new SequenceRootContainer(); // PauseGate stays null

            await Assert.ThrowsAsync<InvalidOperationException>(
                () => CreateSUT().Execute(root, new Progress<ApplicationStatus>(), CancellationToken.None));
        }

        [Test]
        public void Validate_fails_when_the_telescope_is_disconnected() {
            SetTelescope(timeToMeridianFlipHours: 10, connected: false);
            var sut = CreateSUT();
            Assert.That(sut.Validate(), Is.False);
            Assert.That(sut.Issues, Is.Not.Empty);
        }

        [Test]
        public void Validate_passes_when_the_telescope_is_connected() {
            SetTelescope(timeToMeridianFlipHours: 10);
            var sut = CreateSUT();
            Assert.That(sut.Validate(), Is.True);
            Assert.That(sut.Issues, Is.Empty);
        }

        [Test]
        public void Validate_fails_when_minutes_after_meridian_exceeds_max() {
            // pause_after > max_wait inverts the flip-time window — caught at setup.
            settingsMock.SetupGet(m => m.MinutesAfterMeridian).Returns(15);
            settingsMock.SetupGet(m => m.MaxMinutesAfterMeridian).Returns(10);
            SetTelescope(timeToMeridianFlipHours: 10);
            var sut = CreateSUT();
            Assert.That(sut.Validate(), Is.False);
            Assert.That(sut.Issues, Is.Not.Empty);
        }
    }
}
