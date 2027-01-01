#region "copyright"

/*
    Copyright (c) 2026 Open Astro and the OpenAstro Ara contributors

    This file is part of OpenAstro Ara (forked from N.I.N.A.).

    This Source Code Form is subject to the terms of the Mozilla Public
    License, v. 2.0. If a copy of the MPL was not distributed with this
    file, You can obtain one at http://mozilla.org/MPL/2.0/.
*/

#endregion "copyright"

using OpenAstroAra.Equipment.Equipment.MyGuider.PHD2;
using Moq;
using NUnit.Framework;
using OpenAstroAra.Astrometry;
using OpenAstroAra.Core.Enums;
using OpenAstroAra.Core.Model;
using OpenAstroAra.Equipment.Equipment.MyGuider;
using OpenAstroAra.Equipment.Equipment.MyTelescope;
using OpenAstroAra.Equipment.Interfaces;
using OpenAstroAra.Equipment.Interfaces.Mediator;
using OpenAstroAra.PlateSolving;
using OpenAstroAra.Profile.Interfaces;
using OpenAstroAra.Sequencer.Connections;
using OpenAstroAra.Sequencer.Trigger.MeridianFlip;
using OpenAstroAra.Server.Contracts;
using OpenAstroAra.Server.Services;
// Both the server contracts and the equipment interfaces define a DeviceType; the §58.9
// reconnector tests speak the server-contract one (same alias as the executor itself).
using DeviceType = OpenAstroAra.Server.Contracts.DeviceType;
using System;
using System.Collections.Generic;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Test {

    /// <summary>
    /// §58.4 — <see cref="MeridianFlipExecutor"/>. Verifies the post-flip recovery orchestration (stop guiding →
    /// pass meridian → flip slew → recenter → resume guiding → settle → side-of-pier) over fully mocked
    /// mediators + a mocked centering service. No real equipment is touched; SettleTime + timeToFlip are 0 so
    /// the wait loops are skipped and the tests run instantly.
    /// </summary>
    [TestFixture]
    public class MeridianFlipExecutorTest {

        private Mock<IProfileService> profileService = null!;
        private Mock<ITelescopeMediator> telescope = null!;
        private Mock<IGuiderPort> guider = null!;
        // What the guider answers with a start that does not work.
        private string? guidersReason;
        private bool endedForGood;
        private Mock<ICenteringService> centering = null!;
        private Mock<IDomeRole> dome = null!;
        private Mock<IDomeFollower> domeFollower = null!;
        private List<string> callLog = null!;

        private static readonly Coordinates Target = new(Angle.ByHours(5), Angle.ByDegree(20), Epoch.J2000);

        private static readonly string[] FullSequenceWithGuider = {
            "StopGuiding",
            "SetTracking(False)",
            "SetTracking(True)",
            "Flip",
            "Recenter",
            "AutoSelectGuideStar",
            "StartGuiding",
        };

        private void SetupProfile(bool recenter = true, bool autoFocus = false, int settleTime = 0, bool useSideOfPier = true) {
            var settings = new Mock<IMeridianFlipSettings>();
            // On is the profile default (NINA's and the store's); a bare mock would read off.
            settings.SetupGet(s => s.UseSideOfPier).Returns(useSideOfPier);
            settings.SetupGet(s => s.Recenter).Returns(recenter);
            settings.SetupGet(s => s.AutoFocusAfterFlip).Returns(autoFocus);
            settings.SetupGet(s => s.SettleTime).Returns(settleTime);
            profileService.SetupGet(p => p.ActiveProfile.MeridianFlipSettings).Returns(settings.Object);
        }

        [SetUp]
        public void SetUp() {
            callLog = new List<string>();
            profileService = new Mock<IProfileService>();

            telescope = new Mock<ITelescopeMediator>();
            telescope.Setup(t => t.GetInfo()).Returns(new TelescopeInfo { Connected = true, SideOfPier = PierSide.pierEast });
            telescope.Setup(t => t.SetTrackingEnabled(It.IsAny<bool>()))
                .Callback<bool>(on => callLog.Add($"SetTracking({on})")).Returns(true);
            telescope.Setup(t => t.MeridianFlip(It.IsAny<Coordinates>(), It.IsAny<CancellationToken>()))
                .Callback(() => callLog.Add("Flip")).ReturnsAsync(true);

            (guidersReason, endedForGood) = (null, false);
            guider = new Mock<IGuiderPort>();
            guider.SetupStatus(() => new GuiderStatus(true, true));
            guider.Setup(g => g.StopGuidingAsync(It.IsAny<CancellationToken>()))
                .Callback(() => callLog.Add("StopGuiding")).ReturnsAsync(true);
            guider.Setup(g => g.AutoSelectGuideStarAsync(It.IsAny<CancellationToken>()))
                .Callback(() => callLog.Add("AutoSelectGuideStar")).Returns(Task.CompletedTask);
            guider.Setup(g => g.StartGuidingAsync(It.IsAny<bool>(), It.IsAny<IProgress<ApplicationStatus>>(), It.IsAny<CancellationToken>()))
                .Callback(() => callLog.Add("StartGuiding")).Returns(() => Answer(true));

            centering = new Mock<ICenteringService>();
            centering.Setup(c => c.CenterOnTarget(It.IsAny<Coordinates>(), It.IsAny<IProgress<PlateSolveProgress>>(),
                    It.IsAny<IProgress<ApplicationStatus>>(), It.IsAny<CancellationToken>()))
                .Callback(() => callLog.Add("Recenter")).ReturnsAsync(new PlateSolveResult { Success = true });
            // #1589 — the flip-safety recenter (one centre, 5 tries, a 2° bound) calls the options overload.
            centering.Setup(c => c.CenterOnTarget(It.IsAny<Coordinates>(), It.IsAny<CenterOptions>(), It.IsAny<IProgress<PlateSolveProgress>>(),
                    It.IsAny<IProgress<ApplicationStatus>>(), It.IsAny<CancellationToken>()))
                .Callback(() => callLog.Add("Recenter")).ReturnsAsync(new PlateSolveResult { Success = true, Coordinates = SafeTarget });

            dome = new Mock<IDomeRole>();
            dome.Setup(d => d.GetReading()).Returns(default(DomeReading));
            domeFollower = new Mock<IDomeFollower>();
        }

        private MeridianFlipExecutor CreateSUT() =>
            new(profileService.Object, telescope.Object, guider.Object, centering.Object, dome.Object, domeFollower.Object) {
                PierSideLooks = 0, // these mounts answer one side for good
            };

        // ─── §58.9 harness — the safety-collaborator overload with test-speed timing knobs ───

        private Mock<IProfileStore> profileStore = null!;
        private Mock<INotificationService> notifications = null!;
        private Mock<IEquipmentReconnector> reconnector = null!;
        private Mock<ICameraRole> camera = null!;
        private Mock<IFocuserRole> focuser = null!;
        private List<NotificationDto> published = null!;

        /// <summary>A safety-policies DTO with §58.9 enabled and everything else at inert values.
        /// <c>firstFlipConfirmed</c> defaults TRUE here (unlike the DTO's false) so the many
        /// existing layer tests exercise their own concern without the §58.8 announce+wait in
        /// front; the dedicated §58.8 tests opt into false.</summary>
        private static SafetyPoliciesDto Safety(bool enabled = true, int expectedSlewSeconds = 90,
                bool recalGuider = false, bool firstFlipConfirmed = true,
                DateTimeOffset? firstFlipCompletedUtc = null, bool firstFlipPierSideChanged = false) =>
            new(OnUnsafe: "pause_and_park", AutoResumeWhenSafe: true, ResumeDelayMin: 10,
                MeridianFlipAuto: true, MeridianPauseMin: 5, MeridianRecenter: true,
                MeridianRecalGuider: recalGuider, OnAltitudeLimit: "skip_target",
                ParkIfNoMoreTargets: true, OnGuiderLost: "pause_and_retry",
                GuiderRetryTimeoutSec: 60, SkipTargetIfRecoveryFails: true,
                FlipSafetyEnabled: enabled, ExpectedFlipSlewSeconds: expectedSlewSeconds,
                FirstFlipConfirmed: firstFlipConfirmed,
                FirstFlipCompletedUtc: firstFlipCompletedUtc, FirstFlipPierSideChanged: firstFlipPierSideChanged);

        /// <summary>Site at lat 40 N with a 20° horizon floor. The default <see cref="SafeTarget"/>
        /// (dec 89°) is circumpolar with min altitude ≈ 39° — above the floor at ANY sidereal time,
        /// so flight-check-passing tests never depend on the clock. <see cref="LowTarget"/> (dec
        /// −40°) peaks at 10° — below the floor at any time.</summary>
        private static SiteSettingsDto Site(double horizon = 20) =>
            new(SiteName: "Test", LatitudeDeg: 40, LongitudeDeg: 0, ElevationM: 0, TimeZone: "UTC",
                UseCustomHorizon: false, DefaultHorizonAltitudeDeg: horizon, BortleClass: 4,
                TypicalSeeingArcsec: 2.5, TwilightDefinition: "astronomical");

        private static readonly Coordinates SafeTarget = new(Angle.ByHours(5), Angle.ByDegree(89), Epoch.J2000);
        private static readonly Coordinates LowTarget = new(Angle.ByHours(5), Angle.ByDegree(-40), Epoch.J2000);

        /// <summary>#1589 — every value the executor wrote through UpdateSafetyPolicies, in order.</summary>
        private List<SafetyPoliciesDto> safetyWrites = null!;

        private void SetupSafety(SafetyPoliciesDto safety) {
            profileStore = new Mock<IProfileStore>();
            profileStore.Setup(p => p.GetSafetyPolicies()).Returns(safety);
            profileStore.Setup(p => p.GetSiteSettings()).Returns(Site());
            // Apply the executor's transform to the stored policies, like the real store does.
            safetyWrites = new List<SafetyPoliciesDto>();
            profileStore.Setup(p => p.UpdateSafetyPolicies(It.IsAny<Func<SafetyPoliciesDto, SafetyPoliciesDto?>>()))
                .Returns<Func<SafetyPoliciesDto, SafetyPoliciesDto?>>(f => {
                    var next = f(safety);
                    if (next is null) {
                        return safety;
                    }
                    safetyWrites.Add(next);
                    return next;
                });

            published = new List<NotificationDto>();
            notifications = new Mock<INotificationService>();
            notifications.Setup(n => n.CreateAsync(It.IsAny<NotificationDto>(), It.IsAny<CancellationToken>()))
                .Callback<NotificationDto, CancellationToken>((dto, _) => published.Add(dto))
                .Returns(Task.CompletedTask);

            reconnector = new Mock<IEquipmentReconnector>();
            camera = new Mock<ICameraRole>();
            camera.Setup(c => c.GetReading()).Returns(new CameraReading(true));
            focuser = new Mock<IFocuserRole>();
            focuser.Setup(f => f.GetReading()).Returns(new FocuserReading(true, null));
        }

        private MeridianFlipExecutor CreateSafetySUT() =>
            new(profileService.Object, telescope.Object, guider.Object, centering.Object, dome.Object,
                domeFollower.Object, profileStore.Object, notifications.Object, reconnector.Object,
                camera.Object, focuser.Object) {
                // Spec timings shrunk so the watchdog/reconnect tests run in milliseconds.
                // Near the meridian, as at any flip: at other hours the weight limit refuses SafeTarget.
                UtcNow = () => FlipInstant,
                WatchdogSampleInterval = TimeSpan.FromMilliseconds(20),
                WatchdogStallWindow = TimeSpan.FromMilliseconds(60),
                WatchdogHardCap = TimeSpan.FromSeconds(30),
                ReconnectPollInterval = TimeSpan.FromMilliseconds(10),
                ReconnectWait = TimeSpan.FromMilliseconds(60),
                FirstFlipConfirmWait = TimeSpan.FromMilliseconds(30),
                PierSidePollInterval = TimeSpan.FromMilliseconds(2),
            };

        private static IProgress<ApplicationStatus> Progress => new Progress<ApplicationStatus>();

        /// <summary>Records reports synchronously (Progress&lt;T&gt; posts to the pool and would reorder them).</summary>
        private sealed class RecordingProgress : IProgress<ApplicationStatus> {
            public readonly List<ApplicationStatus> Reports = new();
            /// <summary>Runs after each report is on record, on the reporting thread.</summary>
            public Action<ApplicationStatus>? Then { get; init; }
            public void Report(ApplicationStatus value) {
                Reports.Add(value);
                Then?.Invoke(value);
            }
        }

        private const string RecalibrateAndGuide = "RecalibrateAndGuide";

        private Task Answer(bool guides) => GuiderMocks.Start(guides, guidersReason, endedForGood);

        private void SetupRecalibrateAndGuide(bool result) =>
            guider.Setup(g => g.RecalibrateAndGuideAsync(It.IsAny<IProgress<ApplicationStatus>>(), It.IsAny<CancellationToken>()))
                .Callback(() => callLog.Add(RecalibrateAndGuide)).Returns(() => Answer(result));

        [Test]
        public async Task A_plan_that_asks_for_it_recalibrates_the_guider_after_the_flip() {
            // #1716
            SetupProfile(recenter: false);
            SetupRecalibrateAndGuide(true);

            var ok = await CreateSUT().MeridianFlip(Target, TimeSpan.Zero, recalibrateGuider: true, Progress, CancellationToken.None);

            Assert.That(ok, Is.True);
            Assert.That(callLog, Has.Member(RecalibrateAndGuide).And.None.EqualTo("StartGuiding"));
        }

        [Test]
        public async Task A_flip_that_cannot_get_guiding_back_on_any_calibration_reports_failure_without_a_safe_rest() {
            // #1716: the failed return pauses the run. The flip itself worked, so the mount keeps tracking.
            SetupProfile(recenter: false);
            SetupRecalibrateAndGuide(false);

            await Assert.ThatAsync(
                () => CreateSUT().MeridianFlip(Target, TimeSpan.Zero, recalibrateGuider: true, Progress, CancellationToken.None),
                Throws.TypeOf<GuidingNotRestoredException>());

            Assert.That(callLog.Last(), Is.EqualTo(RecalibrateAndGuide));
        }

        [Test]
        public async Task The_passing_meridian_countdown_is_reported_as_a_wait() {
            // #1596 — the run status shows a "meridian" reason only for WaitSource reports.
            SetupProfile(recenter: false);
            var sut = CreateSUT();
            var progress = new RecordingProgress();

            await sut.MeridianFlip(Target, TimeSpan.FromSeconds(1), progress, CancellationToken.None);

            var countdown = progress.Reports.Where(r => r.Status.StartsWith("Passing meridian", StringComparison.Ordinal)).ToList();
            Assert.That(countdown, Is.Not.Empty);
            Assert.That(countdown.Select(r => r.Source), Is.All.EqualTo(MeridianFlipExecutor.WaitSource));
        }

        [Test]
        public async Task The_passing_meridian_countdown_carries_its_whole_seconds_left() {
            // #1747 — the run status reads the seconds from the wait's own report.
            SetupProfile(recenter: false);
            var progress = new RecordingProgress();

            await CreateSUT().MeridianFlip(Target, TimeSpan.FromSeconds(1.5), progress, CancellationToken.None);

            var first = progress.Reports.OfType<MeridianFlipExecutor.WaitStatus>().First();
            Assert.That(first.SecondsLeft, Is.EqualTo(2), "1.5 s rounds up");
        }

        [Test]
        public async Task A_failed_flight_check_is_reported_as_a_refusal_that_starts_with_Flip_refused() {
            SetupProfile();
            SetupSafety(Safety());
            SetupHealthyTrackingMount();
            var sut = CreateSafetySUT();
            var progress = new RecordingProgress();

            var ok = await sut.MeridianFlip(LowTarget, TimeSpan.Zero, progress, CancellationToken.None);

            Assert.That(ok, Is.False);
            var refused = progress.Reports.Single(r => r.Status.StartsWith("Flip refused:", StringComparison.Ordinal));
            // #1747 — its own source, so the run status never shows it as a wait.
            Assert.That(refused.Source, Is.EqualTo(MeridianFlipExecutor.RefusedSource), "stays on the run status until the resumed flip reports again");
        }

        /// <summary>A mount 5 minutes past the meridian, at RA 5 h, and the profile that flips it there.</summary>
        private void SetupMountAtTheFlip(double siderealHours = 5.0 + 5 / 60d) {
            SetupProfile(recenter: false);
            profileService.SetupGet(p => p.ActiveProfile.MeridianFlipSettings.MinutesAfterMeridian).Returns(5);
            telescope.Setup(t => t.GetInfo()).Returns(new TelescopeInfo {
                Connected = true, TrackingEnabled = true, SideOfPier = PierSide.pierUnknown, SiderealTime = siderealHours,
                Coordinates = new Coordinates(Angle.ByHours(5), Angle.ByDegree(60), Epoch.JNOW),
            });
        }

        [TestCase(true, 6.5, 5.0833)]
        [TestCase(false, 6.5, 5.0833)]
        [TestCase(false, 5.1, 5.0833)]          // 1.5 degrees of sky away at Dec 60: at the meridian, not past it
        [TestCase(true, 3.0, double.NaN)]       // nothing to check it against
        public async Task A_target_far_from_the_mount_that_is_not_past_the_meridian_is_refused_with_an_alert(bool flipSafety, double targetRaHours, double siderealHours) {
            SetupMountAtTheFlip(siderealHours);
            SetupSafety(Safety(enabled: flipSafety));
            var progress = new RecordingProgress();
            var target = new Coordinates(Angle.ByHours(targetRaHours), Angle.ByDegree(62), Epoch.JNOW);

            var ok = await CreateSafetySUT().MeridianFlip(target, TimeSpan.Zero, progress, CancellationToken.None);

            Assert.That(ok, Is.False, "the run pauses");
            Assert.That(callLog, Is.Empty, "neither the mount nor the guider was asked anything");
            var alert = published.Single();
            Assert.That(alert.Severity, Is.EqualTo(NotificationSeverity.Critical));
            Assert.That(alert.Message, Does.Contain("away from the run's target").And.Contain("press Resume"));
            Assert.That(progress.Reports.Single(r => r.Source == MeridianFlipExecutor.RefusedSource).Status, Does.StartWith("Flip refused: the mount points "));
        }

        [TestCase(2.0, 62)]       // far, and long past the meridian: the flip brings the mount back to it
        [TestCase(5.01, 60.1)]    // where the mount points, give or take the drift of a night
        public async Task A_target_past_the_meridian_or_close_to_the_mount_is_flipped_to(double targetRaHours, double targetDecDeg) {
            SetupMountAtTheFlip();
            SetupSafety(Safety(enabled: false));
            var target = new Coordinates(Angle.ByHours(targetRaHours), Angle.ByDegree(targetDecDeg), Epoch.JNOW);

            var ok = await CreateSafetySUT().MeridianFlip(target, TimeSpan.Zero, Progress, CancellationToken.None);

            Assert.That(ok, Is.True);
            telescope.Verify(t => t.MeridianFlip(target, It.IsAny<CancellationToken>()), Times.Once);
            Assert.That(published, Is.Empty);
        }

        [Test]
        public async Task A_far_target_that_passes_the_meridian_during_the_wait_is_flipped_to() {
            SetupMountAtTheFlip();
            SetupSafety(Safety(enabled: false));
            // 4 s short of 5 minutes past the meridian now, and past them once the 6 s are waited out.
            var target = new Coordinates(Angle.ByHours(5 + 64 / 3600d), Angle.ByDegree(80), Epoch.JNOW);
            Assert.That(await CreateSafetySUT().MeridianFlip(target, TimeSpan.Zero, Progress, CancellationToken.None), Is.False, "precondition: not yet past it now");

            using var cts = new CancellationTokenSource();
            var progress = new RecordingProgress { Then = r => { if (r is MeridianFlipExecutor.WaitStatus) { cts.Cancel(); } } };

            await Assert.ThatAsync(() => CreateSafetySUT().MeridianFlip(target, TimeSpan.FromSeconds(66), progress, cts.Token),
                Throws.InstanceOf<OperationCanceledException>(), "the flip started its wait");
        }

        [Test]
        public async Task MeridianFlip_runs_the_full_recovery_sequence_in_order_when_a_guider_is_connected() {
            SetupProfile(recenter: true);
            var sut = CreateSUT();

            var ok = await sut.MeridianFlip(Target, TimeSpan.Zero, Progress, CancellationToken.None);

            Assert.That(ok, Is.True);
            // Stop guiding → pass meridian (tracking off then on) → flip → recenter → select+resume guiding.
            Assert.That(callLog, Is.EqualTo(FullSequenceWithGuider));
        }

        [TestCase("Guiding", true)]
        [TestCase("Calibrating", true)]
        [TestCase("LostLock", true)]
        [TestCase("Looping", false)]
        [TestCase("Stopped", false)]
        [TestCase(null, false)]
        public void Only_a_guiding_session_counts_as_guiding(string? phdState, bool expected) {
            Assert.That(OpenAstroAra.Server.Services.GuiderService.IsGuidingState(phdState), Is.EqualTo(expected));
        }

        [Test]
        public async Task MeridianFlip_leaves_a_connected_guider_alone_when_the_plan_was_not_guiding() {
            SetupProfile();
            guider.SetupStatus(() => new GuiderStatus(true, false));

            var ok = await CreateSUT().MeridianFlip(Target, TimeSpan.Zero, Progress, CancellationToken.None);

            Assert.That(ok, Is.True);
            Assert.That(callLog, Has.None.EqualTo("StopGuiding").And.None.EqualTo("AutoSelectGuideStar").And.None.EqualTo("StartGuiding"));
        }

        [Test]
        public async Task MeridianFlip_skips_all_guider_steps_when_no_guider_is_connected() {
            SetupProfile(recenter: true);
            guider.SetupStatus(() => new GuiderStatus(false));
            var sut = CreateSUT();

            var ok = await sut.MeridianFlip(Target, TimeSpan.Zero, Progress, CancellationToken.None);

            Assert.That(ok, Is.True);
            guider.Verify(g => g.StopGuidingAsync(It.IsAny<CancellationToken>()), Times.Never);
            guider.Verify(g => g.AutoSelectGuideStarAsync(It.IsAny<CancellationToken>()), Times.Never);
            guider.Verify(g => g.StartGuidingAsync(It.IsAny<bool>(), It.IsAny<IProgress<ApplicationStatus>>(), It.IsAny<CancellationToken>()), Times.Never);
            // The flip + recenter still run.
            Assert.That(callLog, Does.Contain("Flip"));
            Assert.That(callLog, Does.Contain("Recenter"));
        }

        [Test]
        public async Task MeridianFlip_does_not_recenter_when_recenter_is_disabled() {
            SetupProfile(recenter: false);
            var sut = CreateSUT();

            var ok = await sut.MeridianFlip(Target, TimeSpan.Zero, Progress, CancellationToken.None);

            Assert.That(ok, Is.True);
            centering.Verify(c => c.CenterOnTarget(It.IsAny<Coordinates>(), It.IsAny<IProgress<PlateSolveProgress>>(),
                It.IsAny<IProgress<ApplicationStatus>>(), It.IsAny<CancellationToken>()), Times.Never);
        }

        [Test]
        public async Task MeridianFlip_succeeds_even_when_the_recenter_solve_fails() {
            SetupProfile(recenter: true);
            centering.Setup(c => c.CenterOnTarget(It.IsAny<Coordinates>(), It.IsAny<IProgress<PlateSolveProgress>>(),
                    It.IsAny<IProgress<ApplicationStatus>>(), It.IsAny<CancellationToken>()))
                .ReturnsAsync(new PlateSolveResult { Success = false });
            var sut = CreateSUT();

            // Recenter is best-effort — a failed solve logs + continues, the flip still succeeds.
            var ok = await sut.MeridianFlip(Target, TimeSpan.Zero, Progress, CancellationToken.None);

            Assert.That(ok, Is.True);
        }

        [Test]
        public async Task MeridianFlip_does_not_throw_when_autofocus_after_flip_is_enabled() {
            SetupProfile(recenter: true, autoFocus: true);
            var sut = CreateSUT();

            // The live AF sweep is unbuilt; the executor logs the skip rather than failing.
            var ok = await sut.MeridianFlip(Target, TimeSpan.Zero, Progress, CancellationToken.None);

            Assert.That(ok, Is.True);
        }

        [Test]
        public async Task MeridianFlip_fails_and_restores_tracking_when_the_mount_reports_the_flip_did_not_succeed() {
            SetupProfile(recenter: true);
            telescope.Setup(t => t.MeridianFlip(It.IsAny<Coordinates>(), It.IsAny<CancellationToken>()))
                .ReturnsAsync(false);
            var sut = CreateSUT();

            var ok = await sut.MeridianFlip(Target, TimeSpan.Zero, Progress, CancellationToken.None);

            Assert.That(ok, Is.False);
            // No recenter once the flip failed.
            centering.Verify(c => c.CenterOnTarget(It.IsAny<Coordinates>(), It.IsAny<IProgress<PlateSolveProgress>>(),
                It.IsAny<IProgress<ApplicationStatus>>(), It.IsAny<CancellationToken>()), Times.Never);
            // Tracking is re-enabled exactly twice: once resuming after PassMeridian, once in the failure-path
            // TryRestoreTracking. The guider is resumed once (the failure-path best-effort resume).
            telescope.Verify(t => t.SetTrackingEnabled(true), Times.Exactly(2));
            guider.Verify(g => g.StartGuidingAsync(It.IsAny<bool>(), It.IsAny<IProgress<ApplicationStatus>>(), It.IsAny<CancellationToken>()), Times.Once);
        }

        [Test]
        public async Task MeridianFlip_fails_and_restores_tracking_when_the_flip_slew_throws() {
            SetupProfile(recenter: true);
            telescope.Setup(t => t.MeridianFlip(It.IsAny<Coordinates>(), It.IsAny<CancellationToken>()))
                .ThrowsAsync(new InvalidOperationException("mount fault"));
            var sut = CreateSUT();

            var ok = await sut.MeridianFlip(Target, TimeSpan.Zero, Progress, CancellationToken.None);

            Assert.That(ok, Is.False);
            telescope.Verify(t => t.SetTrackingEnabled(true), Times.AtLeastOnce);
        }

        [Test]
        public async Task MeridianFlip_propagates_cancellation_and_restores_tracking() {
            SetupProfile(recenter: true);
            using var cts = new CancellationTokenSource();
            telescope.Setup(t => t.MeridianFlip(It.IsAny<Coordinates>(), It.IsAny<CancellationToken>()))
                .Callback(() => cts.Cancel())
                .ThrowsAsync(new OperationCanceledException());
            var sut = CreateSUT();

            await Assert.ThrowsAsync<OperationCanceledException>(
                () => sut.MeridianFlip(Target, TimeSpan.Zero, Progress, cts.Token));
            // Cancellation still restores tracking before propagating...
            telescope.Verify(t => t.SetTrackingEnabled(true), Times.AtLeastOnce);
            // ...but deliberately does NOT resume the guider — a cancel is the user stopping, so PHD2 stays
            // stopped rather than being restarted against that intent.
            guider.Verify(g => g.StartGuidingAsync(It.IsAny<bool>(), It.IsAny<IProgress<ApplicationStatus>>(), It.IsAny<CancellationToken>()), Times.Never);
        }

        [Test]
        public async Task MeridianFlip_throws_on_a_null_target() {
            SetupProfile();
            var sut = CreateSUT();
            await Assert.ThrowsAsync<ArgumentNullException>(
                () => sut.MeridianFlip(null!, TimeSpan.Zero, Progress, CancellationToken.None));
        }

        [Test]
        public async Task MeridianFlip_succeeds_when_the_pier_side_changes_across_the_flip() {
            SetupProfile(recenter: false);
            // §58.5 — pier side is snapshotted before the flip (pierEast) and re-read after (pierWest): a genuine
            // change is the verified-flip path. The check is log-only, so the flip still succeeds either way.
            // A third pierWest fallback guards against a future refactor adding a GetInfo() call (Moq would
            // otherwise return null past the sequence end → a misleading NRE rather than the regression).
            telescope.SetupSequence(t => t.GetInfo())
                .Returns(new TelescopeInfo { Connected = true, SideOfPier = PierSide.pierEast })
                .Returns(new TelescopeInfo { Connected = true, SideOfPier = PierSide.pierWest })
                .Returns(new TelescopeInfo { Connected = true, SideOfPier = PierSide.pierWest });
            var sut = CreateSUT();

            var ok = await sut.MeridianFlip(Target, TimeSpan.Zero, Progress, CancellationToken.None);

            Assert.That(ok, Is.True);
        }

        [Test]
        public async Task MeridianFlip_does_not_resume_or_restore_when_stopping_the_guider_threw_first() {
            SetupProfile(recenter: true);
            // StopAutoguider throws before PassMeridian runs: guiding was never stopped and tracking never
            // disabled, so the failure path must NOT resume the guider or "restore" tracking (both would log a
            // state change that never happened).
            guider.Setup(g => g.StopGuidingAsync(It.IsAny<CancellationToken>()))
                .ThrowsAsync(new InvalidOperationException("guider fault"));
            var sut = CreateSUT();

            var ok = await sut.MeridianFlip(Target, TimeSpan.Zero, Progress, CancellationToken.None);

            Assert.That(ok, Is.False);
            guider.Verify(g => g.StartGuidingAsync(It.IsAny<bool>(), It.IsAny<IProgress<ApplicationStatus>>(), It.IsAny<CancellationToken>()), Times.Never);
            telescope.Verify(t => t.SetTrackingEnabled(It.IsAny<bool>()), Times.Never);
        }

        [Test]
        public async Task MeridianFlip_synchronizes_a_connected_following_dome_after_the_flip() {
            SetupProfile(recenter: false);
            dome.Setup(d => d.GetReading()).Returns(new DomeReading(true, CanSetAzimuth: true));
            domeFollower.SetupGet(d => d.IsFollowing).Returns(true);
            domeFollower.Setup(d => d.WaitForDomeSynchronization(It.IsAny<CancellationToken>()))
                .Returns(Task.CompletedTask).Verifiable();
            var sut = CreateSUT();

            var ok = await sut.MeridianFlip(Target, TimeSpan.Zero, Progress, CancellationToken.None);

            Assert.That(ok, Is.True);
            domeFollower.Verify(d => d.WaitForDomeSynchronization(It.IsAny<CancellationToken>()), Times.Once);
        }

        // ─── §58.9 Layer 1 — pre-flip flight check ───

        [Test]
        public void Predicted_altitude_matches_the_transit_geometry() {
            // dec −40 from lat 40: peak altitude 90 − |40 − (−40)| = 10°, at ANY time ≤ 10°.
            var alt = MeridianFlipExecutor.PredictedTargetAltitudeDeg(LowTarget, 40, 0, DateTimeOffset.UtcNow);
            Assert.That(alt, Is.LessThanOrEqualTo(10.0 + 1e-6));
            // dec 89 from lat 40 is circumpolar: min altitude = 40 + 89 − 90 = 39°.
            var safe = MeridianFlipExecutor.PredictedTargetAltitudeDeg(SafeTarget, 40, 0, DateTimeOffset.UtcNow);
            Assert.That(safe, Is.GreaterThanOrEqualTo(39.0 - 1e-6));
        }

        [Test]
        public async Task Flight_check_blocks_a_flip_to_a_target_below_the_horizon_floor() {
            SetupProfile();
            SetupSafety(Safety());
            SetupHealthyTrackingMount();
            var sut = CreateSafetySUT();

            var ok = await sut.MeridianFlip(LowTarget, TimeSpan.Zero, Progress, CancellationToken.None);

            Assert.That(ok, Is.False);
            telescope.Verify(t => t.MeridianFlip(It.IsAny<Coordinates>(), It.IsAny<CancellationToken>()), Times.Never,
                "the flip must never start on a failed flight check");
            telescope.Verify(t => t.SetTrackingEnabled(It.IsAny<bool>()), Times.Never,
                "the mount stays untouched in its known-safe pre-flip state");
            guider.Verify(g => g.StopGuidingAsync(It.IsAny<CancellationToken>()), Times.Never);
            Assert.That(published, Has.Count.EqualTo(1));
            Assert.That(published[0].Severity, Is.EqualTo(NotificationSeverity.Critical));
            Assert.That(published[0].Message, Does.Contain("below the 20.0° horizon limit").And.Contain("below-horizon-limit")); // #2140 — Move Admission answers it
        }

        [Test]
        public async Task Flight_check_blocks_on_a_parked_or_untracked_or_slewing_mount() {
            SetupProfile();
            SetupSafety(Safety());
            var sut = CreateSafetySUT();

            foreach (var (info, expected) in new (TelescopeInfo, string)[] {
                (new TelescopeInfo { Connected = false }, "not connected"),
                (new TelescopeInfo { Connected = true, AtPark = true }, "parked"),
                (new TelescopeInfo { Connected = true, Slewing = true }, "already slewing"),
                (new TelescopeInfo { Connected = true, TrackingEnabled = false }, "not tracking"),
            }) {
                published.Clear();
                telescope.Setup(t => t.GetInfo()).Returns(info);
                var ok = await sut.MeridianFlip(SafeTarget, TimeSpan.Zero, Progress, CancellationToken.None);
                Assert.That(ok, Is.False, expected);
                Assert.That(published.Single().Message, Does.Contain(expected));
            }
            telescope.Verify(t => t.MeridianFlip(It.IsAny<Coordinates>(), It.IsAny<CancellationToken>()), Times.Never);
        }

        [Test]
        public async Task A_throwing_flight_check_is_a_failed_check_not_an_unnotified_escape() {
            // #629 review: an equipment/profile query throwing INSIDE the flight check must yield
            // the same outcome as a failed gate — no flip, notification fired — never an uncaught
            // escape that skips the §35.5 alarm.
            SetupProfile();
            SetupSafety(Safety());
            SetupHealthyTrackingMount();
            profileStore.Setup(p => p.GetSiteSettings()).Throws(new InvalidOperationException("profile store on fire"));
            var sut = CreateSafetySUT();

            var ok = await sut.MeridianFlip(SafeTarget, TimeSpan.Zero, Progress, CancellationToken.None);

            Assert.That(ok, Is.False);
            telescope.Verify(t => t.MeridianFlip(It.IsAny<Coordinates>(), It.IsAny<CancellationToken>()), Times.Never);
            Assert.That(published.Single().Message, Does.Contain("flight check itself failed"));
        }

        [Test]
        public async Task A_disconnected_camera_that_hot_reconnects_lets_the_flip_proceed() {
            SetupProfile(recenter: false);
            SetupSafety(Safety());
            SetupHealthyTrackingMount();
            var connected = false;
            camera.Setup(c => c.GetReading()).Returns(() => new CameraReading(connected));
            reconnector.Setup(r => r.ReconnectAsync(DeviceType.Camera, It.IsAny<CancellationToken>()))
                .Callback(() => connected = true)   // the background reconnect "lands" immediately
                .ReturnsAsync(new ReconnectOutcome(1, 1));
            var sut = CreateSafetySUT();

            var ok = await sut.MeridianFlip(SafeTarget, TimeSpan.Zero, Progress, CancellationToken.None);

            Assert.That(ok, Is.True);
            reconnector.Verify(r => r.ReconnectAsync(DeviceType.Camera, It.IsAny<CancellationToken>()), Times.Once);
        }

        [Test]
        public async Task A_camera_that_stays_disconnected_blocks_the_flip() {
            SetupProfile();
            SetupSafety(Safety());
            SetupHealthyTrackingMount();
            camera.Setup(c => c.GetReading()).Returns(new CameraReading(false));
            reconnector.Setup(r => r.ReconnectAsync(DeviceType.Camera, It.IsAny<CancellationToken>()))
                .ReturnsAsync(new ReconnectOutcome(1, 1));
            var sut = CreateSafetySUT();

            var ok = await sut.MeridianFlip(SafeTarget, TimeSpan.Zero, Progress, CancellationToken.None);

            Assert.That(ok, Is.False);
            Assert.That(published.Single().Message, Does.Contain("Camera"));
            telescope.Verify(t => t.MeridianFlip(It.IsAny<Coordinates>(), It.IsAny<CancellationToken>()), Times.Never);
        }

        // ─── §58.9 Layer 2 — in-slew watchdog + hard pier-side gate ───

        [Test]
        public async Task Watchdog_aborts_a_stalled_slew_and_fails_the_flip() {
            SetupProfile();
            SetupSafety(Safety());
            SetupHealthyTrackingMount(); // fixed RA/Dec → the position never progresses
            var neverCompletes = new TaskCompletionSource<bool>();
            telescope.Setup(t => t.MeridianFlip(It.IsAny<Coordinates>(), It.IsAny<CancellationToken>()))
                .Returns(neverCompletes.Task);
            // StopSlew is how the real driver ends an aborted slew — unwind the flip call then.
            telescope.Setup(t => t.StopSlew()).Callback(() => neverCompletes.TrySetCanceled());
            var sut = CreateSafetySUT();

            var ok = await sut.MeridianFlip(SafeTarget, TimeSpan.Zero, Progress, CancellationToken.None);

            Assert.That(ok, Is.False);
            telescope.Verify(t => t.StopSlew(), Times.Once);
            Assert.That(published.Single().Message, Does.Contain("stalled"));
        }

        // #2436 — a home search that does not end, and a link that drops during one.
        [TestCase(true, "given no position")]
        [TestCase(false, "dropped its connection")]
        public async Task Watchdog_ends_a_slew_without_a_position(bool staysConnected, string reason) {
            SetupProfile();
            SetupSafety(Safety());
            var slewing = false;
            var looks = 0;
            telescope.Setup(t => t.GetInfo()).Returns(() => new TelescopeInfo {
                Connected = !slewing || staysConnected || ++looks < 3, TrackingEnabled = true, SideOfPier = PierSide.pierEast,
                Slewing = slewing, RightAscension = slewing ? double.NaN : 5, Declination = slewing ? double.NaN : 20,
            });
            var neverCompletes = new TaskCompletionSource<bool>();
            telescope.Setup(t => t.MeridianFlip(It.IsAny<Coordinates>(), It.IsAny<CancellationToken>()))
                .Callback(() => slewing = true).Returns(neverCompletes.Task);
            telescope.Setup(t => t.StopSlew()).Callback(() => neverCompletes.TrySetCanceled());
            var sut = CreateSafetySUT();
            sut.WatchdogNoPositionLimit = staysConnected ? TimeSpan.FromMilliseconds(200) : TimeSpan.FromMinutes(2);

            var ok = await sut.MeridianFlip(SafeTarget, TimeSpan.Zero, Progress, CancellationToken.None);

            Assert.That(ok, Is.False);
            telescope.Verify(t => t.StopSlew(), Times.Once);
            Assert.That(published.Single().Message, Does.Contain(reason));
        }

        [Test]
        public async Task Watchdog_aborts_on_the_hard_timeout_even_while_the_mount_is_moving() {
            SetupProfile();
            SetupSafety(Safety(expectedSlewSeconds: 1)); // hard timeout = 3 s… shrunk below
            var ra = 0.0;
            telescope.Setup(t => t.GetInfo()).Returns(() => new TelescopeInfo {
                Connected = true, TrackingEnabled = true, SideOfPier = PierSide.pierEast,
                RightAscension = ra += 0.1, Declination = 0,   // always progressing — only the timeout can fire
            });
            var neverCompletes = new TaskCompletionSource<bool>();
            telescope.Setup(t => t.MeridianFlip(It.IsAny<Coordinates>(), It.IsAny<CancellationToken>()))
                .Returns(neverCompletes.Task);
            telescope.Setup(t => t.StopSlew()).Callback(() => neverCompletes.TrySetCanceled());
            var sut = CreateSafetySUT();
            sut.WatchdogHardCap = TimeSpan.FromMilliseconds(80); // min(3 s, 80 ms) → 80 ms

            var ok = await sut.MeridianFlip(SafeTarget, TimeSpan.Zero, Progress, CancellationToken.None);

            Assert.That(ok, Is.False);
            telescope.Verify(t => t.StopSlew(), Times.Once);
            Assert.That(published.Single().Message, Does.Contain("timeout"));
        }

        [Test]
        public async Task An_unchanged_known_pier_side_hard_fails_with_safety_on_but_only_warns_with_it_off() {
            // A healthy tracking mount whose pier side stays pierEast through the "flip".
            SetupProfile(recenter: false);
            SetupSafety(Safety());
            telescope.Setup(t => t.GetInfo()).Returns(new TelescopeInfo {
                Connected = true, TrackingEnabled = true, SideOfPier = PierSide.pierEast,
                RightAscension = 5, Declination = 20,
            });
            var sut = CreateSafetySUT();
            var ok = await sut.MeridianFlip(SafeTarget, TimeSpan.Zero, Progress, CancellationToken.None);
            Assert.That(ok, Is.False, "safety ON → an unflipped pier side must fail the flip");
            Assert.That(published.Single().Message, Does.Contain("pier side"));

            // Same rig with the §58.9 toggle off → the §58.5 warn-and-continue baseline.
            SetupSafety(Safety(enabled: false));
            var relaxed = CreateSafetySUT();
            var okRelaxed = await relaxed.MeridianFlip(SafeTarget, TimeSpan.Zero, Progress, CancellationToken.None);
            Assert.That(okRelaxed, Is.True, "safety OFF → misreporting drivers keep working");
        }

        // #1134 — what the mount answers at the looks after the slew; the last answer stays. The mount was on the east side.
        [TestCase(false, PierSide.pierEast, PierSide.pierUnknown, PierSide.pierEast)]
        [TestCase(false, PierSide.pierEast, PierSide.pierUnknown)]
        [TestCase(false, PierSide.pierUnknown, PierSide.pierEast)]
        [TestCase(true, PierSide.pierEast, PierSide.pierUnknown, PierSide.pierWest)]
        public async Task A_lost_pier_side_read_after_the_slew_clears_no_doubt(bool flipped, params PierSide[] answers) {
            SetupProfile(recenter: false);
            SetupSafety(Safety());
            var slewed = false;
            var look = 0;
            telescope.Setup(t => t.GetInfo()).Returns(() => new TelescopeInfo {
                Connected = true, TrackingEnabled = true, RightAscension = 5, Declination = 20,
                SideOfPier = slewed ? answers[Math.Min(look++, answers.Length - 1)] : PierSide.pierEast,
            });
            telescope.Setup(t => t.MeridianFlip(It.IsAny<Coordinates>(), It.IsAny<CancellationToken>()))
                .Callback(() => slewed = true).ReturnsAsync(true);

            Assert.That(await CreateSafetySUT().MeridianFlip(SafeTarget, TimeSpan.Zero, Progress, CancellationToken.None), Is.EqualTo(flipped));
        }

        // ─── §58.9 Layer 3 — post-flip verification gate ───

        /// <summary>#1589 — the safety recenter's one centre call, with what it returns.</summary>
        private void SetupSafetyRecenter(PlateSolveResult result) =>
            centering.Setup(c => c.CenterOnTarget(It.IsAny<Coordinates>(), It.IsAny<CenterOptions>(), It.IsAny<IProgress<PlateSolveProgress>>(),
                    It.IsAny<IProgress<ApplicationStatus>>(), It.IsAny<CancellationToken>()))
                .Callback(() => callLog.Add("Recenter")).ReturnsAsync(result);

        [Test]
        public async Task Recenter_with_safety_makes_one_centre_of_5_solve_tries_with_a_2_degree_bound_and_pauses_when_it_fails() {
            // #1589 owner decision: 5 solve tries back to back, then alert and pause.
            SetupProfile(recenter: true);
            SetupSafety(Safety());
            SetupHealthyTrackingMount();   // CanPark false → safe rest stops tracking
            SetupSafetyRecenter(new PlateSolveResult { Success = false });
            var sut = CreateSafetySUT();

            var ok = await sut.MeridianFlip(SafeTarget, TimeSpan.Zero, Progress, CancellationToken.None);

            Assert.That(ok, Is.False, "no verified pointing → imaging must not resume");
            centering.Verify(c => c.CenterOnTarget(It.IsAny<Coordinates>(),
                It.Is<CenterOptions>(o => o.Attempts == 5 && o.MaxSolveOffsetDeg == 2.0), It.IsAny<IProgress<PlateSolveProgress>>(),
                It.IsAny<IProgress<ApplicationStatus>>(), It.IsAny<CancellationToken>()), Times.Once);
            centering.Verify(c => c.CenterOnTarget(It.IsAny<Coordinates>(), It.IsAny<IProgress<PlateSolveProgress>>(),
                It.IsAny<IProgress<ApplicationStatus>>(), It.IsAny<CancellationToken>()), Times.Never);
            Assert.That(callLog.Last(), Is.EqualTo("SetTracking(False)"), "safe rest ran");
            var n = published.Single();
            Assert.That(n.Severity, Is.EqualTo(NotificationSeverity.Critical));
            Assert.That(n.Message, Does.Contain("did not succeed after 5 tries"));
        }

        // Only the words change: the tries, the safe rest and the pause stay as they are.
        [TestCase(FrameStars.Blurred, "did not succeed after 5 tries (the stars are blurred). Imaging will not resume")]
        [TestCase(FrameStars.HardlyAny, "did not succeed after 5 tries (hardly any stars in the picture). Imaging will not resume")]
        [TestCase(FrameStars.Usable, "did not succeed after 5 tries. Imaging will not resume")]
        public async Task A_post_flip_check_that_fails_names_what_the_stars_say(FrameStars stars, string says) {
            SetupProfile(recenter: true);
            SetupSafety(Safety());
            SetupHealthyTrackingMount();
            SetupSafetyRecenter(new PlateSolveResult { Success = false, Stars = stars });
            var sut = CreateSafetySUT();

            var ok = await sut.MeridianFlip(SafeTarget, TimeSpan.Zero, Progress, CancellationToken.None);

            Assert.That(ok, Is.False);
            Assert.That(callLog.Last(), Is.EqualTo("SetTracking(False)"), "safe rest ran");
            Assert.That(published.Single().Message, Does.Contain(says));
            centering.Verify(c => c.CenterOnTarget(It.IsAny<Coordinates>(),
                It.Is<CenterOptions>(o => !o.RefocusWhenBlurred), It.IsAny<IProgress<PlateSolveProgress>>(),
                It.IsAny<IProgress<ApplicationStatus>>(), It.IsAny<CancellationToken>()), Times.Once);
        }

        [Test]
        public async Task A_post_flip_centre_that_solves_but_never_settles_says_it_could_not_centre_not_that_solving_failed() {
            // Centering gives up after its re-slews with the last solve's coordinates: the solves worked.
            SetupProfile(recenter: true);
            SetupSafety(Safety());
            SetupHealthyTrackingMount();
            SetupSafetyRecenter(new PlateSolveResult {
                Success = false, Coordinates = new Coordinates(Angle.ByHours(5), Angle.ByDegree(20), Epoch.J2000),
            });
            var sut = CreateSafetySUT();

            var ok = await sut.MeridianFlip(SafeTarget, TimeSpan.Zero, Progress, CancellationToken.None);

            Assert.That(ok, Is.False, "an unverified pointing still fails the flip");
            var n = published.Single();
            Assert.That(n.Severity, Is.EqualTo(NotificationSeverity.Critical));
            Assert.That(n.Message, Does.Contain("could not be centred").And.Not.Contain("did not succeed"));
        }

        [Test]
        public async Task A_solve_more_than_2_degrees_off_fails_the_flip_at_once_and_names_the_offset() {
            // #1589 owner decision: a solve that says the scope is more than 2° off alerts and pauses at once.
            // Centering refused it before any sync or slew (CenteringSolver); the flip makes no second call.
            SetupProfile(recenter: true);
            SetupSafety(Safety());
            SetupHealthyTrackingMount();
            SetupSafetyRecenter(new CenteringSolveResult(new PlateSolveResult { Success = false },
                    new OpenAstroAra.Equipment.Model.CaptureSequence(), DateTimeOffset.UtcNow, DateTimeOffset.UtcNow, []) {
                OffsetRefused = true,
                RefusedOffsetDeg = 30.04,
            });
            var sut = CreateSafetySUT();

            var ok = await sut.MeridianFlip(SafeTarget, TimeSpan.Zero, Progress, CancellationToken.None);

            Assert.That(ok, Is.False);
            centering.Verify(c => c.CenterOnTarget(It.IsAny<Coordinates>(), It.IsAny<CenterOptions>(), It.IsAny<IProgress<PlateSolveProgress>>(),
                It.IsAny<IProgress<ApplicationStatus>>(), It.IsAny<CancellationToken>()), Times.Once);
            var n = published.Single();
            Assert.That(n.Severity, Is.EqualTo(NotificationSeverity.Critical));
            Assert.That(n.Message, Does.Contain("the scope is 30° from the target"));
        }

        [Test]
        public async Task A_solve_the_second_frame_did_not_confirm_fails_the_flip_and_says_so() {
            SetupProfile(recenter: true);
            SetupSafety(Safety());
            SetupHealthyTrackingMount();
            SetupSafetyRecenter(new CenteringSolveResult(new PlateSolveResult { Success = false },
                    new OpenAstroAra.Equipment.Model.CaptureSequence(), DateTimeOffset.UtcNow, DateTimeOffset.UtcNow, []) {
                OffsetRefused = true,
            });
            var sut = CreateSafetySUT();

            Assert.That(await sut.MeridianFlip(SafeTarget, TimeSpan.Zero, Progress, CancellationToken.None), Is.False);
            Assert.That(published.Single().Message, Does.Contain("a second frame did not confirm it").And.Not.Contain("from the target"));
        }

        [Test]
        public async Task With_safety_off_a_failed_recenter_still_continues() {
            SetupProfile(recenter: true);
            SetupSafety(Safety(enabled: false));
            SetupHealthyTrackingMount();
            centering.Setup(c => c.CenterOnTarget(It.IsAny<Coordinates>(), It.IsAny<IProgress<PlateSolveProgress>>(),
                    It.IsAny<IProgress<ApplicationStatus>>(), It.IsAny<CancellationToken>()))
                .ReturnsAsync(new PlateSolveResult { Success = false });
            var sut = CreateSafetySUT();

            var ok = await sut.MeridianFlip(SafeTarget, TimeSpan.Zero, Progress, CancellationToken.None);

            Assert.That(ok, Is.True, "baseline §58.4: re-centering stays best-effort");
            centering.Verify(c => c.CenterOnTarget(It.IsAny<Coordinates>(), It.IsAny<IProgress<PlateSolveProgress>>(),
                It.IsAny<IProgress<ApplicationStatus>>(), It.IsAny<CancellationToken>()), Times.Once);
        }

        private void SetupRecenterThatThrows(Exception ex) {
            centering.Setup(c => c.CenterOnTarget(It.IsAny<Coordinates>(), It.IsAny<IProgress<PlateSolveProgress>>(),
                    It.IsAny<IProgress<ApplicationStatus>>(), It.IsAny<CancellationToken>()))
                .Callback(() => callLog.Add("Recenter")).ThrowsAsync(ex);
            centering.Setup(c => c.CenterOnTarget(It.IsAny<Coordinates>(), It.IsAny<CenterOptions>(), It.IsAny<IProgress<PlateSolveProgress>>(),
                    It.IsAny<IProgress<ApplicationStatus>>(), It.IsAny<CancellationToken>()))
                .Callback(() => callLog.Add("Recenter")).ThrowsAsync(ex);
        }

        // #2142 — the safety or fault park ends the flip's re-center through Rig Occupancy and then parks the mount. The run
        // itself is only paused: the flip failed, and what it would send the mount now would land beside that park.
        [TestCase(true)]
        [TestCase(false)]
        public async Task A_recenter_stopped_for_a_park_fails_the_flip_and_sends_the_mount_nothing_more(bool flipSafety) {
            SetupProfile(recenter: true);
            SetupSafety(Safety(enabled: flipSafety));
            SetupHealthyTrackingMount();
            SetupRecenterThatThrows(new CenteringStoppedException());
            var sut = CreateSafetySUT();

            var ok = await sut.MeridianFlip(SafeTarget, TimeSpan.Zero, Progress, CancellationToken.None);

            Assert.That(ok, Is.False, "the trigger holds the run for the user");
            Assert.That(callLog.Last(), Is.EqualTo("Recenter"), "no tracking write and no guiding start after the stop: " + string.Join(",", callLog));
            telescope.Verify(t => t.ParkTelescope(It.IsAny<IProgress<ApplicationStatus>>(), It.IsAny<MoveAsker>(), It.IsAny<CancellationToken>()),
                Times.Never, "the ladder parks the mount, not the flip");
            Assert.That(sut.GuidingLeftStopped, Is.True, "guiding is owed after Resume");
            Assert.That(published.Single().Severity, Is.EqualTo(NotificationSeverity.Critical));
            Assert.That(published.Single().Title, Is.EqualTo("Meridian flip failed"));
        }

        // #2067 — the user presses Stop Mount while the flip's slew, or the slew of its re-center, is under way: a park or guiding
        // that Ara starts by itself right after it would move the mount they stopped.
        [Test]
        public async Task A_flip_that_a_stop_ended_sends_the_mount_nothing_more([Values] bool flipSafety, [Values] bool inTheRecenter) {
            SetupProfile(recenter: true);
            SetupSafety(Safety(enabled: flipSafety));
            SetupHealthyTrackingMount();
            if (inTheRecenter) {
                SetupRecenterThatThrows(new MountStoppedException());
            } else {
                telescope.Setup(t => t.MeridianFlip(It.IsAny<Coordinates>(), It.IsAny<CancellationToken>()))
                    .Callback(() => callLog.Add("Flip")).ThrowsAsync(new MountStoppedException());
            }
            var sut = CreateSafetySUT();

            var ok = await sut.MeridianFlip(SafeTarget, TimeSpan.Zero, Progress, CancellationToken.None);

            Assert.That(ok, Is.False, "the trigger holds the run for the user");
            Assert.That(callLog.Last(), Is.EqualTo(inTheRecenter ? "Recenter" : "Flip"), string.Join(",", callLog));
            telescope.Verify(t => t.ParkTelescope(It.IsAny<IProgress<ApplicationStatus>>(), It.IsAny<MoveAsker>(), It.IsAny<CancellationToken>()), Times.Never);
            Assert.That(sut.GuidingLeftStopped, Is.True, "guiding is owed after Resume");
            Assert.That(published.Single().Severity, Is.EqualTo(NotificationSeverity.Critical));
            Assert.That(published.Single().Message, Does.StartWith("The mount was stopped during the flip"));
        }

        // #2067 — Stop Mount is counted a moment before the runs hear of it, and the flip, or the return of guiding, begins in between.
        [Test]
        public async Task A_flip_that_begins_while_the_run_is_told_of_Stop_Mount_ends_with_that_stop([Values] bool onlyGuiding) {
            var mount = telescope.As<IMountMotionControl>();
            mount.SetupGet(m => m.AbortEpoch).Returns(4);
            mount.SetupGet(m => m.PlanAbortEpoch).Returns(3);
            mount.Setup(m => m.AbortReasonsSince(3)).Returns([MountStopReasons.UserRequest]);
            SetupProfile(recenter: true);
            SetupSafety(Safety());
            SetupHealthyTrackingMount();
            var sut = CreateSafetySUT();

            var ok = onlyGuiding
                ? await sut.RestoreGuiding(false, Progress, CancellationToken.None)
                : await sut.MeridianFlip(SafeTarget, TimeSpan.Zero, Progress, CancellationToken.None);

            Assert.That((ok, sut.MountStoppedByPerson), Is.EqualTo((false, true)));
            Assert.That(callLog.Where(c => c is "Flip" or "StartGuiding" or "Recenter"), Is.Empty, string.Join(",", callLog));
        }

        // A device call that timed out throws a cancel too; nobody else has the mount then, so the safe rest runs.
        [Test]
        public async Task A_recenter_that_times_out_is_a_failed_flip_with_its_safe_rest_and_not_a_Stop() {
            SetupProfile(recenter: true);
            SetupSafety(Safety());
            SetupHealthyTrackingMount();   // CanPark false → safe rest stops tracking
            SetupRecenterThatThrows(new TaskCanceledException());
            var sut = CreateSafetySUT();

            var ok = await sut.MeridianFlip(SafeTarget, TimeSpan.Zero, Progress, CancellationToken.None);

            Assert.That(ok, Is.False);
            Assert.That(callLog.Last(), Is.EqualTo("SetTracking(False)"), "safe rest ran");
            Assert.That(sut.GuidingLeftStopped, Is.True);
            Assert.That(published.Single().Message, Does.Contain("did not answer in time").And.Not.Contain("cancel"));
        }

        [Test]
        public async Task A_dome_sync_that_times_out_does_not_end_the_flip() {
            SetupProfile(recenter: false);
            dome.Setup(d => d.GetReading()).Returns(new DomeReading(true, CanSetAzimuth: true));
            domeFollower.SetupGet(d => d.IsFollowing).Returns(true);
            domeFollower.Setup(d => d.WaitForDomeSynchronization(It.IsAny<CancellationToken>())).ThrowsAsync(new TaskCanceledException());

            var ok = await CreateSUT().MeridianFlip(Target, TimeSpan.Zero, Progress, CancellationToken.None);

            Assert.That(ok, Is.True, "the dome sync is best effort");
            Assert.That(callLog.Last(), Is.EqualTo("StartGuiding"));
        }

        [Test]
        public async Task A_reconnect_that_times_out_in_the_flight_check_refuses_the_flip_and_says_so() {
            SetupProfile();
            SetupSafety(Safety());
            SetupHealthyTrackingMount();
            camera.Setup(c => c.GetReading()).Returns(new CameraReading(false));
            reconnector.Setup(r => r.ReconnectAsync(It.IsAny<DeviceType>(), It.IsAny<CancellationToken>())).ThrowsAsync(new TaskCanceledException());

            var ok = await CreateSafetySUT().MeridianFlip(SafeTarget, TimeSpan.Zero, Progress, CancellationToken.None);

            Assert.That(ok, Is.False);
            Assert.That(callLog, Is.Empty, "nothing was touched");
            Assert.That(published.Single().Title, Is.EqualTo("Meridian flip aborted before it started"));
        }

        // ─── §58.9 Layer 4 — safe rest on failure ───

        [Test]
        public async Task A_failed_flip_parks_a_parkable_mount_and_leaves_the_guider_stopped() {
            SetupProfile(recenter: true);
            SetupSafety(Safety());
            var side = PierSide.pierEast;
            telescope.Setup(t => t.GetInfo()).Returns(() => new TelescopeInfo {
                Connected = true, TrackingEnabled = true, SideOfPier = side,
                RightAscension = 5, Declination = 20, CanPark = true,
            });
            telescope.Setup(t => t.MeridianFlip(It.IsAny<Coordinates>(), It.IsAny<CancellationToken>()))
                .Callback(() => side = PierSide.pierWest).ReturnsAsync(true);
            telescope.Setup(t => t.ParkTelescope(It.IsAny<IProgress<ApplicationStatus>>(), It.IsAny<MoveAsker>(), It.IsAny<CancellationToken>()))
                .ReturnsAsync(true);
            SetupSafetyRecenter(new PlateSolveResult { Success = false });   // Layer 3 fails → Layer 4
            var sut = CreateSafetySUT();

            var ok = await sut.MeridianFlip(SafeTarget, TimeSpan.Zero, Progress, CancellationToken.None);

            Assert.That(ok, Is.False);
            telescope.Verify(t => t.ParkTelescope(It.IsAny<IProgress<ApplicationStatus>>(), It.IsAny<MoveAsker>(), It.IsAny<CancellationToken>()), Times.Once);
            guider.Verify(g => g.StartGuidingAsync(It.IsAny<bool>(), It.IsAny<IProgress<ApplicationStatus>>(), It.IsAny<CancellationToken>()),
                Times.Never, "PHD2 corrections on a mis-aimed scope drift it further — the guider stays stopped");
            Assert.That(published.Single().Message, Does.Contain("parked"));
        }

        [Test]
        public async Task A_pier_side_that_did_not_change_fails_before_recenter_and_guider_resume() {
            // #1589: the pier side is checked as soon as the flip slew returns. A mount that did
            // not flip must never be re-centred or guided first: safe rest follows at once, with
            // the guider stopped.
            SetupProfile(recenter: true);
            SetupSafety(Safety());
            telescope.Setup(t => t.GetInfo()).Returns(new TelescopeInfo {
                Connected = true, TrackingEnabled = true, SideOfPier = PierSide.pierEast,   // never flips
                RightAscension = 5, Declination = 20,
            });
            var sut = CreateSafetySUT();

            var ok = await sut.MeridianFlip(SafeTarget, TimeSpan.Zero, Progress, CancellationToken.None);

            Assert.That(ok, Is.False);
            var afterFlip = callLog.Skip(callLog.IndexOf("Flip") + 1).ToList();
            Assert.That(afterFlip, Has.None.EqualTo("Recenter").And.None.EqualTo("AutoSelectGuideStar").And.None.EqualTo("StartGuiding"),
                "nothing re-centres or guides a mount that did not flip: " + string.Join(", ", callLog));
            Assert.That(afterFlip, Does.Contain("StopGuiding"), "safe rest stops the guider");
            Assert.That(published.Single().Message, Does.Contain("pier side"));
        }

        [Test]
        public async Task A_failed_park_attempt_reports_itself_honestly_not_as_cannot_park() {
            // #630 review: CanPark=true but the attempt fails → the notification must say the
            // ATTEMPT failed (an operator diagnostic), not misreport "the mount cannot park".
            SetupProfile(recenter: true);
            SetupSafety(Safety());
            var side = PierSide.pierEast;
            telescope.Setup(t => t.GetInfo()).Returns(() => new TelescopeInfo {
                Connected = true, TrackingEnabled = true, SideOfPier = side,
                RightAscension = 5, Declination = 20, CanPark = true,
            });
            telescope.Setup(t => t.MeridianFlip(It.IsAny<Coordinates>(), It.IsAny<CancellationToken>()))
                .Callback(() => side = PierSide.pierWest).ReturnsAsync(true);
            telescope.Setup(t => t.ParkTelescope(It.IsAny<IProgress<ApplicationStatus>>(), It.IsAny<MoveAsker>(), It.IsAny<CancellationToken>()))
                .ReturnsAsync(false);   // parkable, but this attempt fails
            SetupSafetyRecenter(new PlateSolveResult { Success = false });
            var sut = CreateSafetySUT();

            var ok = await sut.MeridianFlip(SafeTarget, TimeSpan.Zero, Progress, CancellationToken.None);

            Assert.That(ok, Is.False);
            Assert.That(callLog.Last(), Is.EqualTo("SetTracking(False)"), "fallback action still runs");
            Assert.That(published.Single().Message, Does.Contain("park attempt failed"));
            Assert.That(published.Single().Message, Does.Not.Contain("cannot park"));
        }

        [Test]
        public async Task A_failed_flip_on_an_unparkable_mount_stops_tracking_instead() {
            SetupProfile(recenter: true);
            SetupSafety(Safety());
            SetupHealthyTrackingMount();   // CanPark defaults to false
            SetupSafetyRecenter(new PlateSolveResult { Success = false });
            var sut = CreateSafetySUT();

            var ok = await sut.MeridianFlip(SafeTarget, TimeSpan.Zero, Progress, CancellationToken.None);

            Assert.That(ok, Is.False);
            telescope.Verify(t => t.ParkTelescope(It.IsAny<IProgress<ApplicationStatus>>(), It.IsAny<MoveAsker>(), It.IsAny<CancellationToken>()), Times.Never);
            Assert.That(callLog.Last(), Is.EqualTo("SetTracking(False)"),
                "safe rest ends with tracking OFF — the §58.4 restore-to-tracking path must not run");
            Assert.That(published.Single().Message, Does.Contain("tracking was stopped"));
        }

        // ─── §58.8 — the first-flip confirmation safety net ───

        private static readonly DateTimeOffset FlipInstant = new(2026, 11, 20, 3, 0, 0, TimeSpan.Zero);

        [Test]
        public async Task An_unconfirmed_flip_records_the_completed_flip_and_its_pier_side_change_but_does_not_confirm() {
            // #1589: the 60 s window is no consent. A flip that ran to the end is recorded for
            // the user to confirm; only the user confirms. recenter off: the §58.9 Layer-3 solve
            // gate is another test's concern.
            SetupProfile(recenter: false);
            SetupSafety(Safety(firstFlipConfirmed: false));
            SetupHealthyTrackingMount();
            var sut = CreateSafetySUT();
            sut.UtcNow = () => FlipInstant;

            var ok = await sut.MeridianFlip(SafeTarget, TimeSpan.Zero, Progress, CancellationToken.None);

            Assert.That(ok, Is.True);
            Assert.That(published[0].Title, Does.Contain("not confirmed"),
                "the announce fires BEFORE any flip state is touched");
            Assert.That(published[0].Severity, Is.EqualTo(NotificationSeverity.Critical));
            var record = safetyWrites.Single();
            Assert.That(record.FirstFlipConfirmed, Is.False, "the executor never confirms a flip");
            Assert.That(record.FirstFlipCompletedUtc, Is.EqualTo(FlipInstant));
            Assert.That(record.FirstFlipPierSideChanged, Is.True, "the mount went east to west");
        }

        [Test]
        public async Task A_completed_unconfirmed_flip_asks_the_user_to_confirm_it() {
            SetupProfile(recenter: false);
            SetupSafety(Safety(firstFlipConfirmed: false));
            SetupHealthyTrackingMount();
            var sut = CreateSafetySUT();

            Assert.That(await sut.MeridianFlip(SafeTarget, TimeSpan.Zero, Progress, CancellationToken.None), Is.True);

            var ask = published.Last();
            Assert.That(ask.Title, Is.EqualTo("Confirm this profile's meridian flip"));
            Assert.That(ask.Severity, Is.EqualTo(NotificationSeverity.Warning));
            Assert.That(ask.Message, Does.Contain("When to stop").And.Contain("at least 60 s before the mount moves"));
        }

        [Test]
        public async Task An_unknown_pier_side_records_the_flip_as_not_seen_to_change() {
            // A mount that reports no pier side cannot show the flip; the user checks it by eye.
            SetupProfile(recenter: false);
            SetupSafety(Safety(firstFlipConfirmed: false));
            telescope.Setup(t => t.GetInfo()).Returns(new TelescopeInfo {
                Connected = true, TrackingEnabled = true, SideOfPier = PierSide.pierUnknown,
                RightAscension = 5, Declination = 20,
            });
            var sut = CreateSafetySUT();

            Assert.That(await sut.MeridianFlip(SafeTarget, TimeSpan.Zero, Progress, CancellationToken.None), Is.True);

            var record = safetyWrites.Single();
            Assert.That(record.FirstFlipCompletedUtc, Is.Not.Null);
            Assert.That(record.FirstFlipPierSideChanged, Is.False);
            Assert.That(record.FirstFlipConfirmed, Is.False);
        }

        [Test]
        public async Task A_recenter_gate_failure_records_no_completed_flip() {
            SetupProfile(recenter: true);
            SetupSafety(Safety(firstFlipConfirmed: false));
            SetupHealthyTrackingMount();
            SetupSafetyRecenter(new PlateSolveResult { Success = false });
            var sut = CreateSafetySUT();

            Assert.That(await sut.MeridianFlip(SafeTarget, TimeSpan.Zero, Progress, CancellationToken.None), Is.False);

            Assert.That(safetyWrites, Is.Empty, "a failed flip is nothing to confirm");
        }

        [Test]
        public async Task With_safety_off_an_unchanged_pier_side_warns_at_the_slew_and_records_the_flip_to_check_by_eye() {
            // A driver that always reports one pier side is why flip safety can be off: its flips
            // must still be confirmable, or every flip alerts for good.
            SetupProfile(recenter: true);
            SetupSafety(Safety(enabled: false, firstFlipConfirmed: false));
            // The SetUp mount reports pierEast before and after the "flip".
            notifications.Setup(n => n.CreateAsync(It.IsAny<NotificationDto>(), It.IsAny<CancellationToken>()))
                .Callback<NotificationDto, CancellationToken>((dto, _) => { published.Add(dto); callLog.Add("Notify:" + dto.Title); })
                .Returns(Task.CompletedTask);
            var sut = CreateSafetySUT();

            var ok = await sut.MeridianFlip(Target, TimeSpan.Zero, Progress, CancellationToken.None);

            Assert.That(ok, Is.True, "safety off: misreporting drivers keep working");
            var warning = published.Single(n => n.Title == "The mount may not have flipped");
            Assert.That(warning.Severity, Is.EqualTo(NotificationSeverity.Warning));
            Assert.That(callLog.IndexOf("Notify:" + warning.Title), Is.LessThan(callLog.IndexOf("Recenter")),
                "the warning goes out at the slew, before the recovery: " + string.Join(", ", callLog));
            var record = safetyWrites.Single();
            Assert.That(record.FirstFlipCompletedUtc, Is.Not.Null, "the user can confirm what they watched");
            Assert.That(record.FirstFlipPierSideChanged, Is.False, "the mount showed no pier-side change");
            Assert.That(record.FirstFlipConfirmed, Is.False, "the executor never confirms a flip");
            Assert.That(published.Last().Message, Does.Contain("same pier side").And.Contain("check by eye"));
        }

        /// <summary>A healthy tracking mount that reports pierEast before and after the flip slew.</summary>
        private void SetupMountThatReportsOnePierSide() =>
            telescope.Setup(t => t.GetInfo()).Returns(new TelescopeInfo {
                Connected = true, TrackingEnabled = true, SideOfPier = PierSide.pierEast,
                RightAscension = 5, Declination = 20,
            });

        [Test]
        public async Task With_the_side_of_pier_switch_off_an_unchanged_pier_side_completes_the_flip_with_flip_safety_on() {
            // #1589: a driver that takes the pier side from the hour angle (iOptron, ZWO) reads the same
            // side before and after a flip that starts past the meridian. With "Use telescope side of
            // pier" off the trigger flips by time alone, so the flip must not then fail on that reading.
            // Flip safety stays on: the flight check and the watchdog still run.
            SetupSafety(Safety(firstFlipConfirmed: false));
            SetupMountThatReportsOnePierSide();

            // Control, today's behaviour: with the switch on the same reading fails the flip.
            SetupProfile(recenter: false, useSideOfPier: true);
            Assert.That(await CreateSafetySUT().MeridianFlip(SafeTarget, TimeSpan.Zero, Progress, CancellationToken.None), Is.False,
                "switch on: an unchanged pier side fails the flip");
            Assert.That(safetyWrites, Is.Empty, "a failed flip is nothing to confirm");

            SetupSafety(Safety(firstFlipConfirmed: false));
            SetupProfile(recenter: false, useSideOfPier: false);
            var ok = await CreateSafetySUT().MeridianFlip(SafeTarget, TimeSpan.Zero, Progress, CancellationToken.None);

            Assert.That(ok, Is.True, "switch off: the reported pier side is not compared");
            Assert.That(published.Select(n => n.Title), Has.None.EqualTo("The mount may not have flipped"),
                "no pier-side warning either: nothing was compared");
            var record = safetyWrites.Single();
            Assert.That(record.FirstFlipCompletedUtc, Is.Not.Null, "the user can confirm what they watched");
            Assert.That(record.FirstFlipPierSideChanged, Is.False, "no pier-side change was seen");
            Assert.That(published.Last().Message, Does.Contain("\"Use telescope side of pier\" is off").And.Contain("check by eye"),
                "the notice names the switch as Settings does");
        }

        [Test]
        public async Task With_the_side_of_pier_switch_off_and_flip_safety_off_an_unchanged_pier_side_sends_no_may_not_have_flipped_warning() {
            // #1589: flip safety off only softens the pier-side check to a warning. The switch turns the check off.
            SetupMountThatReportsOnePierSide();

            // Control: switch on, flip safety off. The same reading warns.
            SetupSafety(Safety(enabled: false, firstFlipConfirmed: false));
            SetupProfile(recenter: false, useSideOfPier: true);
            Assert.That(await CreateSafetySUT().MeridianFlip(SafeTarget, TimeSpan.Zero, Progress, CancellationToken.None), Is.True);
            var warning = published.Single(n => n.Title == "The mount may not have flipped");
            Assert.That(warning.Message, Does.Contain("turn off \"Use telescope side of pier\""),
                "the warning names the switch that fixes a mount like this");
            Assert.That(published.Last().Message, Does.Contain("same pier side").And.Contain("check by eye"));

            SetupSafety(Safety(enabled: false, firstFlipConfirmed: false));
            SetupProfile(recenter: false, useSideOfPier: false);
            var ok = await CreateSafetySUT().MeridianFlip(SafeTarget, TimeSpan.Zero, Progress, CancellationToken.None);

            Assert.That(ok, Is.True);
            Assert.That(published.Select(n => n.Title), Has.None.EqualTo("The mount may not have flipped"),
                "nothing was compared, so there is nothing to warn about");
            var record = safetyWrites.Single();
            Assert.That(record.FirstFlipCompletedUtc, Is.Not.Null, "the user can confirm what they watched");
            Assert.That(record.FirstFlipPierSideChanged, Is.False, "no pier-side change was seen");
            Assert.That(published.Last().Message, Does.Contain("\"Use telescope side of pier\" is off").And.Contain("check by eye")
                .And.Not.Contain("same pier side"));
        }

        [Test]
        public async Task The_side_of_pier_switch_as_it_was_at_flip_start_judges_the_pier_side_after_the_slew() {
            // #1589: a save during the flip slew must not change how that flip is checked. The switch is on
            // when the flip starts and turned off while the mount slews; with flip safety on, the unchanged
            // pier side still fails the flip.
            SetupSafety(Safety());
            SetupMountThatReportsOnePierSide();
            var useSideOfPier = true;
            // Recenter, refocus and settle read their mock defaults: off and 0.
            var settings = new Mock<IMeridianFlipSettings>();
            settings.SetupGet(s => s.UseSideOfPier).Returns(() => useSideOfPier);
            profileService.SetupGet(p => p.ActiveProfile.MeridianFlipSettings).Returns(settings.Object);
            telescope.Setup(t => t.MeridianFlip(It.IsAny<Coordinates>(), It.IsAny<CancellationToken>()))
                .Callback(() => useSideOfPier = false).ReturnsAsync(true);

            var ok = await CreateSafetySUT().MeridianFlip(SafeTarget, TimeSpan.Zero, Progress, CancellationToken.None);

            Assert.That(useSideOfPier, Is.False, "control: the switch was turned off during the slew");
            Assert.That(ok, Is.False, "the switch was on at flip start, so the unchanged pier side fails the flip");
            Assert.That(published.Single(n => n.Severity == NotificationSeverity.Critical).Message,
                Does.Contain("same pier side"));
        }

        [Test]
        public async Task With_flip_safety_on_an_unchanged_pier_side_fails_the_flip_and_names_the_side_of_pier_switch() {
            // #1589: the fix for a mount that misreports its pier side is the switch, not flip safety off.
            SetupSafety(Safety());
            SetupMountThatReportsOnePierSide();
            SetupProfile(recenter: false, useSideOfPier: true);

            Assert.That(await CreateSafetySUT().MeridianFlip(SafeTarget, TimeSpan.Zero, Progress, CancellationToken.None), Is.False);

            var failure = published.Single(n => n.Severity == NotificationSeverity.Critical);
            Assert.That(failure.Message, Does.Contain("turn off \"Use telescope side of pier\""));
            Assert.That(failure.Message, Does.Not.Contain("disable flip safety"), "that would drop the flight check and the watchdog too");
        }

        [Test]
        public async Task The_first_flip_window_reports_its_countdown_as_run_progress() {
            // #1783 — the run status must show the wait, not the last exposure.
            SetupProfile(recenter: false);
            SetupSafety(Safety(firstFlipConfirmed: false));
            SetupHealthyTrackingMount();
            var sut = CreateSafetySUT();
            var recorded = new RecordingProgress();

            await sut.MeridianFlip(SafeTarget, TimeSpan.Zero, recorded, CancellationToken.None);

            Assert.That(recorded.Reports.Select(r => r.Status),
                Has.Some.StartsWith(MeridianFlipExecutor.FirstFlipWaitText));
        }

        // The two flips of 2026-12-15 (9 min 36 s and 11 min 3 s from the wait to the flip), and a flip with no wait.
        [TestCase("00:09:35.8500000", 636, "The mount moves in about 10 min 36 s.", "the mount moves in 10:36")]
        [TestCase("00:11:02.7400000", 723, "The mount moves in about 12 min 3 s.", "the mount moves in 12:03")]
        [TestCase("00:00:00", 60, "The mount moves in 60 s.", "the mount moves in 1:00")]
        public async Task An_unconfirmed_flip_is_announced_with_the_real_time_until_the_mount_moves(string timeToFlip, int secondsLeft, string alert, string status) {
            SetupProfile(recenter: false);
            SetupSafety(Safety(firstFlipConfirmed: false));
            SetupHealthyTrackingMount();
            var sut = CreateSafetySUT();
            sut.FirstFlipConfirmWait = TimeSpan.FromSeconds(60);
            using var cts = new CancellationTokenSource();
            var progress = new RecordingProgress { Then = _ => cts.Cancel() }; // the first report is enough

            await Assert.CatchAsync<OperationCanceledException>(
                () => sut.MeridianFlip(SafeTarget, TimeSpan.Parse(timeToFlip, System.Globalization.CultureInfo.InvariantCulture), progress, cts.Token));

            var announced = published.Single();
            Assert.That(announced.Severity, Is.EqualTo(NotificationSeverity.Critical));
            Assert.That(announced.Message, Does.Contain(alert).And.Not.Contain("starts in"));
            Assert.That(progress.Reports, Has.Count.EqualTo(2));
            Assert.That((progress.Reports[1].Source, progress.Reports[1].Status), Is.EqualTo(("MeridianFlip", string.Empty)), "a Stop or an Abort during the notice ends the wait on the run status");
            var first = progress.Reports[0];
            Assert.That(first, Is.TypeOf<MeridianFlipExecutor.WaitStatus>(), "the run status counts down from here");
            Assert.That((first.Source, ((MeridianFlipExecutor.WaitStatus)first).SecondsLeft), Is.EqualTo((MeridianFlipExecutor.WaitSource, secondsLeft)));
            Assert.That(first.Status, Does.StartWith(MeridianFlipExecutor.FirstFlipWaitText).And.EndWith(status), "the same number as the countdown");
        }

        [Test]
        public async Task The_countdown_of_an_unconfirmed_flip_runs_on_from_the_notice_into_the_meridian_wait() {
            SetupProfile(recenter: false);
            SetupSafety(Safety(firstFlipConfirmed: false));
            SetupHealthyTrackingMount();
            var sut = CreateSafetySUT();
            sut.FirstFlipConfirmWait = TimeSpan.FromSeconds(1);
            var progress = new RecordingProgress();

            await sut.MeridianFlip(SafeTarget, TimeSpan.FromSeconds(2), progress, CancellationToken.None);

            Assert.That(progress.Reports.OfType<MeridianFlipExecutor.WaitStatus>().Select(w => w.SecondsLeft).Take(2), Is.EqualTo(Enumerable.Range(2, 2).Reverse()));
            Assert.That(progress.Reports.OfType<MeridianFlipExecutor.WaitStatus>().Select(w => w.Unconfirmed), Is.All.True, "through the notice and the wait");
        }

        [Test]
        public async Task A_confirmed_profile_flips_without_the_announce() {
            SetupProfile(recenter: false);
            SetupSafety(Safety());   // firstFlipConfirmed defaults true in the test helper
            SetupHealthyTrackingMount();
            var sut = CreateSafetySUT();

            var progress = new RecordingProgress();

            var ok = await sut.MeridianFlip(SafeTarget, TimeSpan.FromSeconds(1), progress, CancellationToken.None);

            Assert.That(ok, Is.True);
            Assert.That(published, Is.Empty, "a confirmed profile's flip is silent");
            Assert.That(progress.Reports.OfType<MeridianFlipExecutor.WaitStatus>().Select(w => w.Unconfirmed), Is.Not.Empty.And.All.False);
            profileStore.Verify(p => p.UpdateSafetyPolicies(It.IsAny<Func<SafetyPoliciesDto, SafetyPoliciesDto?>>()), Times.Never);
        }

        [Test]
        public async Task The_announce_is_independent_of_the_flip_safety_toggle() {
            // §58.8 is its own net — a rig that turned the §58.9 layers off (misreporting pier
            // side) still gets the unconfirmed-flip announce, on every flip until the user confirms one.
            SetupProfile(recenter: true);
            SetupSafety(Safety(enabled: false, firstFlipConfirmed: false));
            SetupHealthyTrackingMount();
            var sut = CreateSafetySUT();

            var ok = await sut.MeridianFlip(Target, TimeSpan.Zero, Progress, CancellationToken.None);

            Assert.That(ok, Is.True);
            Assert.That(published[0].Title, Does.Contain("not confirmed"));
        }

        [Test]
        public async Task Stopping_the_sequence_during_the_window_leaves_the_flag_unconfirmed() {
            // The user's "no" is cancellation: it propagates as CANCELLED (not a failed flip),
            // nothing was touched, and the flag stays false so the next attempt announces again.
            SetupProfile(recenter: true);
            SetupSafety(Safety(firstFlipConfirmed: false));
            SetupHealthyTrackingMount();
            var sut = CreateSafetySUT();
            using var cts = new CancellationTokenSource();
            await cts.CancelAsync();

            await Assert.CatchAsync<OperationCanceledException>(
                () => sut.MeridianFlip(SafeTarget, TimeSpan.Zero, Progress, cts.Token));
            profileStore.Verify(p => p.UpdateSafetyPolicies(It.IsAny<Func<SafetyPoliciesDto, SafetyPoliciesDto?>>()), Times.Never,
                "an unconsented window must not confirm");
            telescope.Verify(t => t.SetTrackingEnabled(It.IsAny<bool>()), Times.Never,
                "the announce runs before any state is touched");
        }

        // ─── §58.7 — failure notifications on the BASELINE (safety-off) paths ───

        [Test]
        public async Task A_failed_flip_notifies_critically_even_without_the_safety_layers() {
            SetupProfile(recenter: true);
            SetupSafety(Safety(enabled: false));
            telescope.Setup(t => t.MeridianFlip(It.IsAny<Coordinates>(), It.IsAny<CancellationToken>()))
                .ReturnsAsync(false);
            var sut = CreateSafetySUT();

            var ok = await sut.MeridianFlip(Target, TimeSpan.Zero, Progress, CancellationToken.None);

            Assert.That(ok, Is.False);
            var n = published.Single();
            Assert.That(n.Severity, Is.EqualTo(NotificationSeverity.Critical),
                "an unattended sequence just stopped imaging — the user must hear it in BOTH modes");
            Assert.That(n.Message, Does.Contain("paused awaiting your attention"));
            Assert.That(n.Message, Does.Not.Contain("could NOT be resumed"),
                "the guider resume succeeded here, so the message must not cry wolf");
        }

        [Test]
        public async Task A_flip_that_cannot_get_guiding_back_tells_the_user_the_run_is_paused() {
            // #1716: nobody is watching at the meridian.
            SetupProfile(recenter: false);
            SetupSafety(Safety(enabled: false));
            SetupHealthyTrackingMount();
            SetupRecalibrateAndGuide(false);
            var sut = CreateSafetySUT();

            await Assert.ThatAsync(
                () => sut.MeridianFlip(Target, TimeSpan.Zero, recalibrateGuider: true, Progress, CancellationToken.None),
                Throws.TypeOf<GuidingNotRestoredException>());

            var n = published.Single();
            Assert.That(n.Severity, Is.EqualTo(NotificationSeverity.Critical));
            Assert.That(n.Title, Is.EqualTo(GuidingDidNotComeBackTitle));
            Assert.That(n.Message, Does.StartWith("The mount flipped, but guiding did not start again on a new calibration or on an earlier one. The run is paused"));
            Assert.That(n.Message, Does.Contain("Check the guider, then press Resume"));
        }

        // ─── #1589 — the guider will not start again after a good flip, on a plan that does not recalibrate ───

        private const string GuidingDidNotComeBackTitle = "Guiding did not come back after the flip";
        private const string EquipmentNotConnected = "all equipment must be connected first";

        /// <summary>The guider's answers to the flip's guiding starts, in order (an answer may throw). Returns
        /// the calibration flag of every start that was asked for.</summary>
        private List<bool> SetupGuidingStarts(params Func<bool>[] answers) {
            var asked = new List<bool>();
            var left = new Queue<Func<bool>>(answers);
            guider.Setup(g => g.StartGuidingAsync(It.IsAny<bool>(), It.IsAny<IProgress<ApplicationStatus>>(), It.IsAny<CancellationToken>()))
                .Returns<bool, IProgress<ApplicationStatus>, CancellationToken>((force, _, _) => {
                    asked.Add(force);
                    callLog.Add("StartGuiding");
                    return Answer(left.Dequeue()());
                });
            return asked;
        }

        /// <summary>The sequencer's guider connect (what the flip waits on when the link is down).</summary>
        private void SetupGuiderConnect(Action onConnect, bool reconnects = true) =>
            guider.Setup(g => g.ConnectAsync(It.IsAny<CancellationToken>())).Returns(() => {
                callLog.Add("Connect");
                onConnect();
                return reconnects ? Task.CompletedTask : Task.FromException(new SequenceEntityFailedException("it did not come back in 60 s"));
            });

        private static readonly string[] TrackingOffThenOn = { "SetTracking(False)", "SetTracking(True)" };
        private static readonly string[] ConnectThenPickThenTwoStarts = { "Connect", "AutoSelectGuideStar", "StartGuiding", "StartGuiding" };
        private static readonly string[] PickThenTwoStarts = { "AutoSelectGuideStar", "StartGuiding", "StartGuiding" };
        private static readonly string[] RecalibrateThenConnectThenRecalibrate = { RecalibrateAndGuide, "Connect", "AutoSelectGuideStar", RecalibrateAndGuide };
        private static readonly bool[] TrueTwice = { true, true };

        private static bool Refused() => false;

        private static bool Started() => true;

        /// <summary>A good flip with flip safety on (the default), on a mount that can park.</summary>
        private MeridianFlipExecutor AGoodFlipWithFlipSafetyOn(string? guiderRecal = null) {
            SetupProfile(recenter: false);
            SetupSafety(Safety() with { MeridianGuiderRecal = guiderRecal });
            var side = PierSide.pierEast;
            telescope.Setup(t => t.GetInfo()).Returns(() => new TelescopeInfo {
                Connected = true, TrackingEnabled = true, SideOfPier = side, RightAscension = 5, Declination = 20, CanPark = true,
            });
            telescope.Setup(t => t.MeridianFlip(It.IsAny<Coordinates>(), It.IsAny<CancellationToken>()))
                .Callback(() => { callLog.Add("Flip"); side = PierSide.pierWest; }).ReturnsAsync(true);
            telescope.Setup(t => t.ParkTelescope(It.IsAny<IProgress<ApplicationStatus>>(), It.IsAny<MoveAsker>(), It.IsAny<CancellationToken>()))
                .Callback(() => callLog.Add("Park")).ReturnsAsync(true);
            return CreateSafetySUT();
        }

        [Test]
        public async Task A_guiding_start_refused_twice_after_a_good_flip_alerts_with_the_reason_and_leaves_the_mount_tracking() {
            var sut = AGoodFlipWithFlipSafetyOn();
            var asked = SetupGuidingStarts(Refused, Refused);
            guidersReason = EquipmentNotConnected;

            await Assert.ThatAsync(() => sut.MeridianFlip(SafeTarget, TimeSpan.Zero, Progress, CancellationToken.None),
                Throws.TypeOf<GuidingNotRestoredException>(), "the trigger reads this as: flipped, guiding down, pause the run");

            Assert.That(asked, Has.Count.EqualTo(2), "the start and one more try");
            var alert = published.Single();
            Assert.That(alert.Title, Is.EqualTo(GuidingDidNotComeBackTitle));
            Assert.That(alert.Severity, Is.EqualTo(NotificationSeverity.Critical));
            Assert.That(alert.Message, Does.Contain("guiding did not start again (the guider's camera or mount is not connected)"));
            Assert.That(alert.Message, Does.Contain("paused").And.Contain("Check the guider, then press Resume"));
            // The flip was good: no safe rest. Tracking went off once, for the meridian wait, and is on.
            Assert.That(callLog, Has.None.EqualTo("Park"));
            Assert.That(callLog.Where(c => c.StartsWith("SetTracking", StringComparison.Ordinal)), Is.EqualTo(TrackingOffThenOn));
            guider.Verify(g => g.StopGuidingAsync(It.IsAny<CancellationToken>()), Times.Once, "only the flip's own stop: nothing stops the guider again");
        }

        [Test]
        public async Task A_calibration_that_failed_after_a_good_flip_is_not_run_a_second_time() {
            // Rig night 2026-12-15: 3 min 23 s of pulses per try, and the same pulses move the same star as far.
            var sut = AGoodFlipWithFlipSafetyOn();
            var asked = SetupGuidingStarts(Refused, Refused);
            guidersReason = "RA Calibration Failed: star did not move enough";
            endedForGood = true;

            await Assert.ThatAsync(() => sut.MeridianFlip(SafeTarget, TimeSpan.Zero, Progress, CancellationToken.None),
                Throws.TypeOf<GuidingNotRestoredException>());

            Assert.That(asked, Has.Count.EqualTo(1));
            Assert.That(published.Single().Message, Does.Contain("the calibration failed: the guide star did not move enough in RA"));
        }

        [Test]
        public async Task A_guider_that_did_not_answer_is_named_in_plain_words_in_the_alert() {
            // The guider client's own text for a guider that did not answer names a program the user never sees.
            var sut = AGoodFlipWithFlipSafetyOn();
            SetupGuidingStarts(Refused, Refused);
            guidersReason = "Unable to get response from phd2";

            await Assert.ThatAsync(() => sut.MeridianFlip(SafeTarget, TimeSpan.Zero, Progress, CancellationToken.None),
                Throws.TypeOf<GuidingNotRestoredException>());

            var alert = published.Single();
            Assert.That(alert.Message, Does.Contain("guiding did not start again (the guider did not answer)"));
            Assert.That(alert.Message, Does.Not.Contain("phd2"));
        }

        [Test]
        public async Task A_guiding_start_refused_once_after_a_good_flip_is_tried_again_and_the_flip_completes_with_no_alert() {
            var sut = AGoodFlipWithFlipSafetyOn();
            var asked = SetupGuidingStarts(Refused, Started);

            var ok = await sut.MeridianFlip(SafeTarget, TimeSpan.Zero, Progress, CancellationToken.None);

            Assert.That(ok, Is.True);
            Assert.That(asked, Has.Count.EqualTo(2));
            Assert.That(published, Is.Empty, "a retry that worked is not an alert");
        }

        [Test]
        public async Task With_full_recalibration_set_the_second_try_asks_for_a_new_calibration_too() {
            var sut = AGoodFlipWithFlipSafetyOn(guiderRecal: "full");
            var asked = SetupGuidingStarts(Refused, Started);

            Assert.That(await sut.MeridianFlip(SafeTarget, TimeSpan.Zero, Progress, CancellationToken.None), Is.True);

            Assert.That(asked, Is.EqualTo(TrueTwice));
        }

        [Test]
        public async Task A_guiding_start_that_throws_after_a_good_flip_is_guiding_that_did_not_come_back_and_not_a_failed_flip() {
            var sut = AGoodFlipWithFlipSafetyOn();
            var asked = SetupGuidingStarts(Refused, () => throw new InvalidOperationException("the guider's settings do not match the profile"));

            await Assert.ThatAsync(() => sut.MeridianFlip(SafeTarget, TimeSpan.Zero, Progress, CancellationToken.None),
                Throws.TypeOf<GuidingNotRestoredException>());

            Assert.That(asked, Has.Count.EqualTo(2));
            var alert = published.Single();
            Assert.That(alert.Title, Is.EqualTo(GuidingDidNotComeBackTitle), "not \"Meridian flip failed\": the mount did flip");
            Assert.That(alert.Message, Does.Contain("(the guider's settings do not match the profile)"));
            Assert.That(callLog, Has.None.EqualTo("Park"), "a mount that flipped is not parked for a guider error");
        }

        [Test]
        public async Task A_first_guiding_start_that_throws_after_a_good_flip_is_tried_again_and_the_flip_completes() {
            var sut = AGoodFlipWithFlipSafetyOn();
            var asked = SetupGuidingStarts(() => throw new InvalidOperationException("the guider's settings do not match the profile"), Started);

            var ok = await sut.MeridianFlip(SafeTarget, TimeSpan.Zero, Progress, CancellationToken.None);

            Assert.That(ok, Is.True, "one guider error is not a failed flip");
            Assert.That(asked, Has.Count.EqualTo(2));
            Assert.That(published, Is.Empty);
            Assert.That(callLog, Has.None.EqualTo("Park"));
        }

        [Test]
        public async Task A_guiding_start_that_is_cancelled_with_no_Stop_is_a_guider_fault_that_is_tried_again_and_then_alerted() {
            // A timeout inside the guider client can come out as a cancel. Passed on, the trigger would
            // read it as a Stop and the run would go on unguided with no alert.
            var sut = AGoodFlipWithFlipSafetyOn();
            var asked = SetupGuidingStarts(
                () => throw new TaskCanceledException("the guider did not answer"),
                () => throw new TaskCanceledException("the guider did not answer"));

            await Assert.ThatAsync(() => sut.MeridianFlip(SafeTarget, TimeSpan.Zero, Progress, CancellationToken.None),
                Throws.TypeOf<GuidingNotRestoredException>());

            Assert.That(asked, Has.Count.EqualTo(2));
            Assert.That(published.Single().Title, Is.EqualTo(GuidingDidNotComeBackTitle));
            Assert.That(published.Single().Message, Does.Contain("(the guider did not answer)"));
        }

        [Test]
        public async Task A_guide_star_pick_that_throws_after_a_good_flip_is_not_a_failed_flip_and_guiding_is_still_started() {
            var sut = AGoodFlipWithFlipSafetyOn();
            guider.Setup(g => g.AutoSelectGuideStarAsync(It.IsAny<CancellationToken>()))
                .Callback(() => callLog.Add("AutoSelectGuideStar")).ThrowsAsync(new InvalidOperationException("guider fault while picking a star"));
            var asked = SetupGuidingStarts(Refused, Started);

            var ok = await sut.MeridianFlip(SafeTarget, TimeSpan.Zero, Progress, CancellationToken.None);

            Assert.That(ok, Is.True, "the guiding start picks a star itself");
            Assert.That(callLog.SkipWhile(c => c != "Flip").Skip(1), Is.EqualTo(PickThenTwoStarts), "one pick, and both asks");
            Assert.That(asked, Has.Count.EqualTo(2));
            Assert.That(published, Is.Empty);
            Assert.That(callLog, Has.None.EqualTo("Park"));
        }

        // ─── #1589 — the same on a plan that recalibrates (a Simple Mode plan, #1716) ───

        [Test]
        public async Task On_a_plan_that_recalibrates_the_alert_gives_the_guiders_reason_and_the_guider_is_not_asked_a_third_time() {
            // RecalibrateAndGuide is two asks already: a new calibration, then the earlier one.
            var sut = AGoodFlipWithFlipSafetyOn();
            SetupRecalibrateAndGuide(false);
            guidersReason = EquipmentNotConnected;

            await Assert.ThatAsync(() => sut.MeridianFlip(SafeTarget, TimeSpan.Zero, recalibrateGuider: true, Progress, CancellationToken.None),
                Throws.TypeOf<GuidingNotRestoredException>());

            Assert.That(callLog.Count(c => c == RecalibrateAndGuide), Is.EqualTo(1));
            guider.Verify(g => g.ConnectAsync(It.IsAny<CancellationToken>()), Times.Never, "the link is up: nothing to wait for");
            var alert = published.Single();
            Assert.That(alert.Title, Is.EqualTo(GuidingDidNotComeBackTitle));
            Assert.That(alert.Message, Does.Contain(
                "guiding did not start again on a new calibration or on an earlier one (the guider's camera or mount is not connected)"));
            Assert.That(callLog, Has.None.EqualTo("Park"));
        }

        [TestCase("the guider found no guide star", "the guider found no guide star")]
        [TestCase(null, "the guider did not start guiding")]
        public async Task On_a_plan_that_recalibrates_the_alert_says_why_the_earlier_calibration_was_not_used(string? guidersReason, string plain) {
            // #2360 — after a rotator turn the earlier calibration is wrong, so nothing went back to it.
            var sut = AGoodFlipWithFlipSafetyOn();
            SetupRecalibrateAndGuide(false);
            this.guidersReason = guidersReason;
            guider.SetupGet(g => g.WhyCalibrationNoLongerFits).Returns("the rotator turned");

            await Assert.ThatAsync(() => sut.MeridianFlip(SafeTarget, TimeSpan.Zero, recalibrateGuider: true, Progress, CancellationToken.None),
                Throws.TypeOf<GuidingNotRestoredException>());

            Assert.That(published.Single().Message, Does.StartWith("The mount flipped, but guiding did not start again "
                + $"({plain}; the old calibration no longer fits, because the rotator turned). The run is paused"));
            Assert.That(callLog.Count(c => c == RecalibrateAndGuide), Is.EqualTo(1));
        }

        [Test]
        public async Task On_a_plan_that_recalibrates_a_guider_whose_link_dropped_is_waited_for_and_asked_once_more() {
            var sut = AGoodFlipWithFlipSafetyOn();
            var connected = true;
            guider.SetupStatus(() => new GuiderStatus(connected, connected));
            // The first ask finds the link gone; the second works only when the link is back.
            guider.Setup(g => g.RecalibrateAndGuideAsync(It.IsAny<IProgress<ApplicationStatus>>(), It.IsAny<CancellationToken>()))
                .Returns(() => {
                    callLog.Add(RecalibrateAndGuide);
                    var was = connected;
                    connected = callLog.Contains("Connect");
                    return Answer(was && connected);
                });
            SetupGuiderConnect(() => connected = true);

            var ok = await sut.MeridianFlip(SafeTarget, TimeSpan.Zero, recalibrateGuider: true, Progress, CancellationToken.None);

            Assert.That(ok, Is.True, "a short link drop during the flip does not stop the night");
            Assert.That(callLog.SkipWhile(c => c != RecalibrateAndGuide), Is.EqualTo(RecalibrateThenConnectThenRecalibrate));
            Assert.That(published, Is.Empty);
        }

        [Test]
        public async Task On_a_plan_that_recalibrates_a_guider_that_stays_disconnected_alerts_that_it_is_not_connected() {
            var sut = AGoodFlipWithFlipSafetyOn();
            var connected = true;
            guider.SetupStatus(() => new GuiderStatus(connected, connected));
            guider.Setup(g => g.RecalibrateAndGuideAsync(It.IsAny<IProgress<ApplicationStatus>>(), It.IsAny<CancellationToken>()))
                .Returns(() => { callLog.Add(RecalibrateAndGuide); connected = false; return Answer(false); });
            SetupGuiderConnect(() => { }, reconnects: false);

            await Assert.ThatAsync(() => sut.MeridianFlip(SafeTarget, TimeSpan.Zero, recalibrateGuider: true, Progress, CancellationToken.None),
                Throws.TypeOf<GuidingNotRestoredException>());

            guider.Verify(g => g.ConnectAsync(It.IsAny<CancellationToken>()), Times.Once, "one wait for the link");
            Assert.That(published.Single().Message, Does.Contain("(the guider is not connected)"));
            Assert.That(callLog, Has.None.EqualTo("Park"));
        }

        [Test]
        public async Task On_a_plan_that_recalibrates_a_guiding_start_that_throws_after_a_good_flip_is_not_a_failed_flip() {
            var sut = AGoodFlipWithFlipSafetyOn();
            guider.Setup(g => g.RecalibrateAndGuideAsync(It.IsAny<IProgress<ApplicationStatus>>(), It.IsAny<CancellationToken>()))
                .Callback(() => callLog.Add(RecalibrateAndGuide))
                .ThrowsAsync(new InvalidOperationException("the guider's settings do not match the profile"));

            await Assert.ThatAsync(() => sut.MeridianFlip(SafeTarget, TimeSpan.Zero, recalibrateGuider: true, Progress, CancellationToken.None),
                Throws.TypeOf<GuidingNotRestoredException>());

            Assert.That(callLog.Count(c => c == RecalibrateAndGuide), Is.EqualTo(2), "a start that throws is tried once more, as on any plan");
            var alert = published.Single();
            Assert.That(alert.Title, Is.EqualTo(GuidingDidNotComeBackTitle), "not \"Meridian flip failed\": the mount did flip");
            Assert.That(alert.Message, Does.Contain("(the guider's settings do not match the profile)"));
            Assert.That(callLog, Has.None.EqualTo("Park"), "a mount that flipped is not parked for a guider error");
        }

        [Test]
        public async Task A_guider_that_refuses_with_no_reason_gets_an_alert_with_no_empty_reason() {
            var sut = AGoodFlipWithFlipSafetyOn();
            SetupGuidingStarts(Refused, Refused);

            await Assert.ThatAsync(() => sut.MeridianFlip(SafeTarget, TimeSpan.Zero, Progress, CancellationToken.None),
                Throws.TypeOf<GuidingNotRestoredException>());

            Assert.That(published.Single().Message, Does.StartWith("The mount flipped, but guiding did not start again. The run is paused"));
        }

        [Test]
        public async Task A_guider_whose_link_dropped_during_the_flip_is_reconnected_before_the_second_try() {
            var sut = AGoodFlipWithFlipSafetyOn();
            var connected = true;
            guider.SetupStatus(() => new GuiderStatus(connected, connected));
            // The first start finds the link gone (the guider service answers false at once); the second
            // works only when the link is back.
            var asked = SetupGuidingStarts(() => connected = false, () => connected);
            SetupGuiderConnect(() => connected = true);

            var ok = await sut.MeridianFlip(SafeTarget, TimeSpan.Zero, Progress, CancellationToken.None);

            Assert.That(ok, Is.True, "a short link drop during the flip slew does not stop the night");
            Assert.That(asked, Has.Count.EqualTo(2));
            Assert.That(published, Is.Empty);
            Assert.That(callLog.Count(c => c == "AutoSelectGuideStar"), Is.EqualTo(2), "a star is picked again on the new link");
        }

        [Test]
        public async Task A_guider_whose_link_is_down_when_the_flip_gets_to_it_is_waited_for_and_then_asked_as_any_other() {
            var sut = AGoodFlipWithFlipSafetyOn();
            var connected = true;
            guider.SetupStatus(() => new GuiderStatus(connected, connected));
            // The link drops during the flip slew.
            telescope.Setup(t => t.SetTrackingEnabled(true)).Callback(() => { callLog.Add("SetTracking(True)"); connected = false; }).Returns(true);
            SetupGuiderConnect(() => connected = true);
            var asked = SetupGuidingStarts(Refused, Started);

            var ok = await sut.MeridianFlip(SafeTarget, TimeSpan.Zero, Progress, CancellationToken.None);

            Assert.That(ok, Is.True);
            Assert.That(callLog.SkipWhile(c => c != "Flip").Skip(1), Is.EqualTo(ConnectThenPickThenTwoStarts),
                "the wait comes first, and the guider still gets its two asks");
            Assert.That(asked, Has.Count.EqualTo(2));
            Assert.That(published, Is.Empty);
        }

        [Test]
        public async Task The_wait_for_a_dropped_guider_link_is_the_sequencers_connect_and_never_the_users() {
            // The user's connect (the reconnector's) ends the guider's own recovery and dials one time: a
            // guider that needs longer than that one dial to come back would never be reconnected.
            var sut = AGoodFlipWithFlipSafetyOn();
            var connected = true;
            guider.SetupStatus(() => new GuiderStatus(connected, connected));
            SetupGuidingStarts(() => connected = false, () => connected);
            SetupGuiderConnect(() => connected = true);

            Assert.That(await sut.MeridianFlip(SafeTarget, TimeSpan.Zero, Progress, CancellationToken.None), Is.True);

            guider.Verify(g => g.ConnectAsync(It.IsAny<CancellationToken>()), Times.Once, "one wait for the link");
            Assert.That(reconnector.Invocations, Is.Empty, "the reconnector's connect is the user's connect");
        }

        [Test]
        public async Task A_Stop_during_the_wait_for_the_guider_link_is_a_cancel_and_not_a_guider_alert() {
            var sut = AGoodFlipWithFlipSafetyOn();
            var connected = true;
            guider.SetupStatus(() => new GuiderStatus(connected, connected));
            using var cts = new CancellationTokenSource();
            var asked = SetupGuidingStarts(() => connected = false, Refused);
            // The connect is still waiting on the guider's recovery when the user presses Stop.
            var never = new TaskCompletionSource();
            guider.Setup(g => g.ConnectAsync(It.IsAny<CancellationToken>())).Returns(async () => {
                await cts.CancelAsync();
                await never.Task;
            });

            await Assert.ThatAsync(() => sut.MeridianFlip(SafeTarget, TimeSpan.Zero, Progress, cts.Token),
                Throws.InstanceOf<OperationCanceledException>());

            Assert.That(asked, Has.Count.EqualTo(1), "no second try after a Stop");
            Assert.That(published, Is.Empty, "a Stop is not a guider failure");
        }

        [Test]
        public async Task A_guider_that_stays_disconnected_after_the_flip_alerts_that_it_is_not_connected() {
            var sut = AGoodFlipWithFlipSafetyOn();
            var connected = true;
            guider.SetupStatus(() => new GuiderStatus(connected, connected));
            SetupGuidingStarts(() => connected = false, Refused);
            SetupGuiderConnect(() => { }, reconnects: false); // waited for, and it never comes back

            await Assert.ThatAsync(() => sut.MeridianFlip(SafeTarget, TimeSpan.Zero, Progress, CancellationToken.None),
                Throws.TypeOf<GuidingNotRestoredException>());

            Assert.That(published.Single().Message, Does.Contain("guiding did not start again (the guider is not connected)"));
            Assert.That(callLog, Has.None.EqualTo("Park"));
        }

        [Test]
        public async Task A_Stop_during_the_guiding_start_after_the_flip_is_a_cancel_and_not_a_guider_alert() {
            var sut = AGoodFlipWithFlipSafetyOn();
            using var cts = new CancellationTokenSource();
            // The guider's start answers false when the run is stopped under it.
            var asked = SetupGuidingStarts(() => { cts.Cancel(); return false; }, Refused);

            await Assert.ThatAsync(() => sut.MeridianFlip(SafeTarget, TimeSpan.Zero, Progress, cts.Token),
                Throws.InstanceOf<OperationCanceledException>());

            Assert.That(asked, Has.Count.EqualTo(1), "no second try after a Stop");
            Assert.That(published, Is.Empty, "a Stop is not a guider failure");
        }

        [Test]
        public async Task A_Stop_during_a_recalibration_after_the_flip_is_a_cancel_and_not_a_guider_alert() {
            // #1716's path (a Simple Mode plan): the same false answer on a Stop.
            var sut = AGoodFlipWithFlipSafetyOn();
            using var cts = new CancellationTokenSource();
            guider.Setup(g => g.RecalibrateAndGuideAsync(It.IsAny<IProgress<ApplicationStatus>>(), It.IsAny<CancellationToken>()))
                .Callback(() => cts.Cancel()).Returns(() => Answer(false));

            await Assert.ThatAsync(() => sut.MeridianFlip(SafeTarget, TimeSpan.Zero, recalibrateGuider: true, Progress, cts.Token),
                Throws.InstanceOf<OperationCanceledException>());

            Assert.That(published, Is.Empty, "a Stop is not a guider failure");
        }

        [TestCase(false)]
        [TestCase(true)] // a Simple Mode plan
        public async Task A_flip_whose_guiding_did_not_come_back_leaves_a_run_status_that_says_what_to_do(bool recalibrateGuider) {
            var sut = AGoodFlipWithFlipSafetyOn();
            SetupGuidingStarts(Refused, Refused);
            SetupRecalibrateAndGuide(false);
            var progress = new RecordingProgress();

            await Assert.ThatAsync(() => sut.MeridianFlip(SafeTarget, TimeSpan.Zero, recalibrateGuider, progress, CancellationToken.None),
                Throws.TypeOf<GuidingNotRestoredException>());

            // The run status keeps the last report that has text: the closing one is empty.
            var shown = progress.Reports.Last(r => !string.IsNullOrWhiteSpace(r.Status));
            Assert.That(shown.Status, Does.Contain("Guiding did not come back").And.Contain("press Resume"));
        }

        [Test]
        public async Task A_failed_flip_tells_the_user_when_the_guider_refused_to_start_again() {
            // The flip slew failed with flip safety off: Ara hands the mount back guided when it can.
            SetupProfile(recenter: true);
            SetupSafety(Safety(enabled: false));
            telescope.Setup(t => t.MeridianFlip(It.IsAny<Coordinates>(), It.IsAny<CancellationToken>()))
                .ReturnsAsync(false);
            SetupGuidingStarts(Refused);
            var sut = CreateSafetySUT();

            var ok = await sut.MeridianFlip(Target, TimeSpan.Zero, Progress, CancellationToken.None);

            Assert.That(ok, Is.False);
            var alert = published.Single();
            Assert.That(alert.Title, Is.EqualTo("Meridian flip failed"));
            Assert.That(alert.Message, Does.Contain("could NOT be resumed"), "a refusal is an answer, not only a thrown error");
        }

        [Test]
        public async Task A_failed_flip_asks_the_guider_to_start_only_once() {
            // No second try here: the alert and the tracking restore come after this call, and Stop cannot cut it short.
            SetupProfile(recenter: true);
            SetupSafety(Safety(enabled: false));
            telescope.Setup(t => t.MeridianFlip(It.IsAny<Coordinates>(), It.IsAny<CancellationToken>()))
                .ReturnsAsync(false);
            var asked = SetupGuidingStarts(Refused, Started);
            var sut = CreateSafetySUT();

            Assert.That(await sut.MeridianFlip(Target, TimeSpan.Zero, Progress, CancellationToken.None), Is.False);

            Assert.That(asked, Has.Count.EqualTo(1));
            Assert.That(callLog.Last(), Is.EqualTo("SetTracking(True)"), "tracking is restored right after the one try");
        }

        // (what the stop of a guider that did not say what it does finds, guiding comes back after the flip)
        [TestCase(true, true)]
        [TestCase(false, false)]
        [TestCase(null, false)] // it does not say then either
        public async Task A_guider_that_did_not_say_what_it_does_is_asked_to_stop_before_the_flip(bool? itGuided, bool guidesAgain) {
            var sut = AGoodFlipWithFlipSafetyOn();
            guider.SetupStatus(() => new GuiderStatus(true, Guiding: null));
            guider.Setup(g => g.StopGuidingAsync(It.IsAny<CancellationToken>())).Returns(() => {
                callLog.Add("StopGuiding");
                return itGuided is { } guided ? Task.FromResult(guided)
                    : throw new EquipmentRefusedException(EquipmentRefusalCause.NotKnown, "the guider did not say whether it is guiding");
            });

            Assert.That(await sut.MeridianFlip(SafeTarget, TimeSpan.Zero, Progress, CancellationToken.None), Is.True);

            Assert.That(callLog.IndexOf("StopGuiding"), Is.InRange(0, callLog.IndexOf("Flip") - 1), string.Join(", ", callLog));
            Assert.That(callLog.Contains("StartGuiding"), Is.EqualTo(guidesAgain), string.Join(", ", callLog));
        }

        [Test]
        public async Task A_guider_that_does_not_stop_for_the_flip_does_not_end_it_and_is_started_again_after_it() {
            var sut = AGoodFlipWithFlipSafetyOn();
            guider.Setup(g => g.StopGuidingAsync(It.IsAny<CancellationToken>()))
                .ThrowsAsync(new SequenceEntityFailedException("the guider did not stop: no answer"));

            Assert.That(await sut.MeridianFlip(SafeTarget, TimeSpan.Zero, Progress, CancellationToken.None), Is.True);

            Assert.That(callLog, Has.Member("Flip").And.Member("StartGuiding"));
        }

        [TestCase("stops", "The guider is stopped, ")]
        [TestCase("fails", "The guider could NOT be stopped, ")]
        [TestCase("loses its link", "The guider is not connected, ")]
        [TestCase("was never connected", "The guider is not connected, ")]
        public async Task The_alert_of_a_failed_flip_says_the_guider_is_stopped_only_when_it_is(string stop, string says) {
            SetupProfile(recenter: false);
            SetupSafety(Safety());
            SetupAFlipThatFails();
            if (stop == "was never connected") {
                guider.SetupStatus(() => new GuiderStatus(false));
            } else if (stop != "stops") {
                guider.Setup(g => g.StopGuidingAsync(It.IsAny<CancellationToken>()))
                    .ThrowsAsync(stop == "fails" ? new SequenceEntityFailedException("the guider did not stop: no answer")
                        : new EquipmentRefusedException(EquipmentRefusalCause.NotConnected, "the guider is not connected"));
            }

            Assert.That(await CreateSafetySUT().MeridianFlip(SafeTarget, TimeSpan.Zero, Progress, CancellationToken.None), Is.False);

            Assert.That(published.Single().Message, Does.Contain(says));
        }

        [TestCase(true)]
        [TestCase(false)]
        public async Task Before_resumes_go_to_a_guider_that_did_not_say_what_it_does_is_asked_to_stop(bool itGuided) {
            SetupForRestoringGuiding(Safety());
            guider.SetupStatus(() => new GuiderStatus(true, Guiding: null));
            guider.Setup(g => g.StopGuidingAsync(It.IsAny<CancellationToken>())).Callback(() => callLog.Add("StopGuiding")).ReturnsAsync(itGuided);

            var owed = await CreateSafetySUT().StopGuidingBeforeMountMove(CancellationToken.None);

            Assert.That(callLog, Is.EqualTo(OnlyAStop));
            Assert.That(owed, Is.EqualTo(itGuided));
        }

        [Test]
        public async Task An_early_failure_does_not_claim_a_tracking_restore_or_an_unresumed_guider() {
            // StopAutoguider throws BEFORE PassMeridian: tracking was never disabled and guiding
            // was never stopped — the message must not claim a restore that never ran, nor cry
            // wolf about a guider that was never stopped in the first place.
            SetupProfile(recenter: true);
            SetupSafety(Safety(enabled: false));
            guider.Setup(g => g.StopGuidingAsync(It.IsAny<CancellationToken>()))
                .ThrowsAsync(new InvalidOperationException("PHD2 hiccup"));
            var sut = CreateSafetySUT();

            var ok = await sut.MeridianFlip(Target, TimeSpan.Zero, Progress, CancellationToken.None);

            Assert.That(ok, Is.False);
            telescope.Verify(t => t.SetTrackingEnabled(It.IsAny<bool>()), Times.Never,
                "tracking was never touched — no disable, no restore");
            var n = published.Single();
            Assert.That(n.Message, Does.Contain("never disabled"));
            Assert.That(n.Message, Does.Not.Contain("could NOT be resumed"));
        }

        [Test]
        public async Task The_failure_notification_reports_an_unresumable_guider() {
            SetupProfile(recenter: true);
            SetupSafety(Safety(enabled: false));
            telescope.Setup(t => t.MeridianFlip(It.IsAny<Coordinates>(), It.IsAny<CancellationToken>()))
                .ReturnsAsync(false);
            guider.Setup(g => g.StartGuidingAsync(It.IsAny<bool>(), It.IsAny<IProgress<ApplicationStatus>>(), It.IsAny<CancellationToken>()))
                .ThrowsAsync(new InvalidOperationException("PHD2 is gone"));
            var sut = CreateSafetySUT();

            var ok = await sut.MeridianFlip(Target, TimeSpan.Zero, Progress, CancellationToken.None);

            Assert.That(ok, Is.False);
            Assert.That(published.Single().Message, Does.Contain("could NOT be resumed"),
                "'restored but unguided' and 'restored' are different mornings");
        }

        [Test]
        public async Task A_best_effort_recenter_failure_notifies_but_does_not_fail_the_flip() {
            SetupProfile(recenter: true);
            SetupSafety(Safety(enabled: false));
            SetupHealthyTrackingMount();
            centering.Setup(c => c.CenterOnTarget(It.IsAny<Coordinates>(), It.IsAny<IProgress<PlateSolveProgress>>(),
                    It.IsAny<IProgress<ApplicationStatus>>(), It.IsAny<CancellationToken>()))
                .ReturnsAsync(new PlateSolveResult { Success = false });
            var sut = CreateSafetySUT();

            var ok = await sut.MeridianFlip(Target, TimeSpan.Zero, Progress, CancellationToken.None);

            Assert.That(ok, Is.True, "without the safety layers re-centering stays best-effort");
            var n = published.Single();
            Assert.That(n.Severity, Is.EqualTo(NotificationSeverity.Error));
            Assert.That(n.Message, Does.Contain("unverified pointing"));
        }

        [Test]
        public async Task A_failed_best_effort_recenter_names_the_blurred_stars() {
            SetupProfile(recenter: true);
            SetupSafety(Safety(enabled: false));
            SetupHealthyTrackingMount();
            centering.Setup(c => c.CenterOnTarget(It.IsAny<Coordinates>(), It.IsAny<IProgress<PlateSolveProgress>>(),
                    It.IsAny<IProgress<ApplicationStatus>>(), It.IsAny<CancellationToken>()))
                .ReturnsAsync(new PlateSolveResult { Success = false, Stars = FrameStars.Blurred });
            var sut = CreateSafetySUT();

            await sut.MeridianFlip(Target, TimeSpan.Zero, Progress, CancellationToken.None);

            Assert.That(published.Single().Message, Does.Contain("re-center after the meridian flip failed (the stars are blurred); imaging continues"));
        }

        [Test]
        public async Task A_failed_post_flip_autofocus_notifies_a_warning_and_continues() {
            SetupProfile(recenter: false, autoFocus: true);
            // #1138: the store's policy decides now; "always" is the one that re-focuses regardless of
            // the (absent) history and focuser temperature this fixture carries.
            SetupSafety(Safety(enabled: false) with { MeridianRefocus = "always" });
            SetupHealthyTrackingMount();
            var autofocus = new Mock<OpenAstroAra.Sequencer.SequenceItem.Autofocus.IAutofocusExecutor>();
            autofocus.Setup(a => a.RunAutofocusAsync(It.IsAny<IProgress<ApplicationStatus>>(), It.IsAny<CancellationToken>()))
                .ReturnsAsync(false);
            var sut = new MeridianFlipExecutor(profileService.Object, telescope.Object, guider.Object,
                centering.Object, dome.Object, domeFollower.Object, profileStore.Object,
                notifications.Object, reconnector.Object, camera.Object, focuser.Object, autofocus.Object);

            var ok = await sut.MeridianFlip(Target, TimeSpan.Zero, Progress, CancellationToken.None);

            Assert.That(ok, Is.True, "per §58.7 a re-focus failure never aborts the night");
            var n = published.Single();
            Assert.That(n.Severity, Is.EqualTo(NotificationSeverity.Warning));
            Assert.That(n.Message, Does.Contain("focus may have drifted"));
        }

        // ── #1138 — the §58.6 recovery policies: meridian_refocus / meridian_guider_recal ──

        private static readonly bool[] OnlyFalse = { false };
        private static readonly bool[] OnlyTrue = { true };

        private Mock<OpenAstroAra.Sequencer.SequenceItem.Autofocus.IAutofocusExecutor> AutofocusLogging() {
            var autofocus = new Mock<OpenAstroAra.Sequencer.SequenceItem.Autofocus.IAutofocusExecutor>();
            autofocus.Setup(a => a.RunAutofocusAsync(It.IsAny<IProgress<ApplicationStatus>>(), It.IsAny<CancellationToken>()))
                .Callback(() => callLog.Add("Autofocus")).ReturnsAsync(true);
            return autofocus;
        }

        private static OpenAstroAra.Sequencer.Interfaces.IImageHistory History(double? lastAutofocusTemperature) {
            var history = new Mock<OpenAstroAra.Sequencer.Interfaces.IImageHistory>();
            history.SetupGet(h => h.ImagePoints).Returns(Array.Empty<OpenAstroAra.Sequencer.Interfaces.ImageHistoryEntry>());
            history.SetupGet(h => h.AutofocusPoints).Returns(lastAutofocusTemperature is double t
                ? new[] { new OpenAstroAra.Sequencer.Interfaces.AutofocusHistoryEntry(1, DateTimeOffset.UtcNow, t, "L") }
                : Array.Empty<OpenAstroAra.Sequencer.Interfaces.AutofocusHistoryEntry>());
            return history.Object;
        }

        private MeridianFlipExecutor PolicySUT(SafetyPoliciesDto safety, Mock<OpenAstroAra.Sequencer.SequenceItem.Autofocus.IAutofocusExecutor> autofocus,
                double? lastAutofocusTemperature, double focuserTemperature) {
            SetupProfile(recenter: true, autoFocus: false);
            SetupSafety(safety with { FlipSafetyEnabled = false, MeridianGuiderRecal = safety.MeridianGuiderRecal ?? "auto_restore" });
            focuser.Setup(f => f.GetReading()).Returns(new FocuserReading(true, focuserTemperature));
            return new MeridianFlipExecutor(profileService.Object, telescope.Object, guider.Object,
                centering.Object, dome.Object, domeFollower.Object, profileStore.Object,
                notifications.Object, reconnector.Object, camera.Object, focuser.Object, autofocus.Object,
                History(lastAutofocusTemperature));
        }

        [Test]
        public async Task If_temp_drifted_refocuses_after_the_recentre_only_when_the_focuser_moved_past_the_threshold() {
            var autofocus = AutofocusLogging();
            var sut = PolicySUT(Safety() with { MeridianRefocus = "if_temp_drifted", MeridianRefocusTempThresholdC = 2.0 }, autofocus,
                lastAutofocusTemperature: 10.0, focuserTemperature: 13.5);

            Assert.That(await sut.MeridianFlip(Target, TimeSpan.Zero, Progress, CancellationToken.None), Is.True);

            Assert.That(callLog, Does.Contain("Autofocus"));
            Assert.That(callLog.IndexOf("Autofocus"), Is.GreaterThan(callLog.IndexOf("Recenter")), "§58.4: re-centre first, then re-focus");
            Assert.That(callLog.IndexOf("Autofocus"), Is.LessThan(callLog.IndexOf("AutoSelectGuideStar")), "…then the guider");

            callLog.Clear();
            var steady = PolicySUT(Safety() with { MeridianRefocus = "if_temp_drifted" }, autofocus, lastAutofocusTemperature: 10.0, focuserTemperature: 11.0);
            Assert.That(await steady.MeridianFlip(Target, TimeSpan.Zero, Progress, CancellationToken.None), Is.True);
            Assert.That(callLog, Does.Not.Contain("Autofocus"), "1 °C of drift is under the 2 °C threshold");
        }

        [Test]
        public async Task Always_and_never_override_the_drift_and_no_autofocus_this_session_refocuses() {
            var autofocus = AutofocusLogging();
            var always = PolicySUT(Safety() with { MeridianRefocus = "always" }, autofocus, lastAutofocusTemperature: 10.0, focuserTemperature: 10.0);
            Assert.That(await always.MeridianFlip(Target, TimeSpan.Zero, Progress, CancellationToken.None), Is.True);
            Assert.That(callLog, Does.Contain("Autofocus"));

            callLog.Clear();
            var never = PolicySUT(Safety() with { MeridianRefocus = "never" }, autofocus, lastAutofocusTemperature: 10.0, focuserTemperature: 30.0);
            Assert.That(await never.MeridianFlip(Target, TimeSpan.Zero, Progress, CancellationToken.None), Is.True);
            Assert.That(callLog, Does.Not.Contain("Autofocus"));

            callLog.Clear();
            var fresh = PolicySUT(Safety() with { MeridianRefocus = "if_temp_drifted" }, autofocus, lastAutofocusTemperature: null, focuserTemperature: 10.0);
            Assert.That(await fresh.MeridianFlip(Target, TimeSpan.Zero, Progress, CancellationToken.None), Is.True);
            Assert.That(callLog, Does.Contain("Autofocus"), "nothing to compare against: hours of imaging have passed");
        }

        [Test]
        public async Task The_guider_comes_back_per_meridian_guider_recal() {
            var autofocus = AutofocusLogging();
            var calibrations = new List<bool>();
            guider.Setup(g => g.StartGuidingAsync(It.IsAny<bool>(), It.IsAny<IProgress<ApplicationStatus>>(), It.IsAny<CancellationToken>()))
                .Callback<bool, IProgress<ApplicationStatus>, CancellationToken>((force, _, _) => { calibrations.Add(force); callLog.Add("StartGuiding"); })
                .Returns(() => Answer(true));

            var restore = PolicySUT(Safety() with { MeridianRefocus = "never", MeridianGuiderRecal = "auto_restore" }, autofocus, null, 10);
            Assert.That(await restore.MeridianFlip(Target, TimeSpan.Zero, Progress, CancellationToken.None), Is.True);
            Assert.That(calibrations, Is.EqualTo(OnlyFalse), "auto_restore: the guider's own restore, no recalibration");

            calibrations.Clear(); callLog.Clear();
            var full = PolicySUT(Safety() with { MeridianRefocus = "never", MeridianGuiderRecal = "full" }, autofocus, null, 10);
            Assert.That(await full.MeridianFlip(Target, TimeSpan.Zero, Progress, CancellationToken.None), Is.True);
            Assert.That(calibrations, Is.EqualTo(OnlyTrue), "full: a forced recalibration");

            calibrations.Clear(); callLog.Clear();
            var skip = PolicySUT(Safety() with { MeridianRefocus = "never", MeridianGuiderRecal = "skip" }, autofocus, null, 10);
            Assert.That(await skip.MeridianFlip(Target, TimeSpan.Zero, Progress, CancellationToken.None), Is.True);
            Assert.That(calibrations, Is.Empty, "skip: guiding is not resumed");
            Assert.That(callLog, Does.Not.Contain("AutoSelectGuideStar"));
        }

        // ── #2518 rig night 2026-12-31: a one-way Dec mode after a flip ──

        private async Task<(Phd2SettingsDto Kept, NotificationDto? Told)> FlipWithDecMode(string mode, string? setBy, bool connected = true, bool guiderTakesIt = true, string? savedMeanwhile = null) {
            var sut = PolicySUT(Safety() with { MeridianRefocus = "never" }, AutofocusLogging(), null, 10);
            sut.PierSideLooks = 0;
            var kept = new InMemoryProfileStore().GetPhd2Settings() with { DecGuideMode = mode, DecGuideModeSetBy = setBy };
            profileStore.Setup(p => p.GetPhd2Settings()).Returns(() => kept);
            profileStore.Setup(p => p.UpdatePhd2Settings(It.IsAny<Func<Phd2SettingsDto, Phd2SettingsDto?>>()))
                .Returns<Func<Phd2SettingsDto, Phd2SettingsDto?>>(f => {
                    kept = savedMeanwhile is null ? kept : kept with { DecGuideMode = savedMeanwhile, DecGuideModeSetBy = SettingSetBy.Person };
                    return kept = f(kept) ?? kept;
                });
            guider.Setup(g => g.SendDecGuideModeAsync(It.IsAny<CancellationToken>()))
                .Callback<CancellationToken>(_ => callLog.Add($"SetDecGuideMode({profileStore.Object.GetPhd2Settings().DecGuideMode})"))
                .Returns(guiderTakesIt ? Task.CompletedTask : Task.FromException(new SequenceEntityFailedException("no mount")));
            if (!connected) {
                guider.SetupStatus(() => new GuiderStatus(false, false));
            }
            Assert.That(await sut.MeridianFlip(Target, TimeSpan.Zero, Progress, CancellationToken.None), Is.True);
            Assert.That(sut.FlipsStarted, Is.EqualTo(1), "the Guiding step's Undo asks for it");
            return (kept, published.SingleOrDefault(n => n.Title is MeridianFlipExecutor.DecModeBackToAutoTitle or MeridianFlipExecutor.DecModeAutoNotTakenTitle or MeridianFlipExecutor.DecModeOneWayTitle));
        }

        [TestCase("north", "North")]
        [TestCase("south", "South")]
        public async Task After_a_flip_a_one_way_Dec_mode_that_Ara_set_goes_to_Auto_before_the_mount_turns_and_the_person_is_told(string mode, string named) {
            var (kept, told) = await FlipWithDecMode(mode, SettingSetBy.Ara);

            Assert.That(kept.DecGuideMode, Is.EqualTo("auto"));
            Assert.That(callLog, Does.Contain("SetDecGuideMode(auto)"));
            Assert.That(callLog.IndexOf("SetDecGuideMode(auto)"), Is.GreaterThan(callLog.IndexOf("StopGuiding")).And.LessThan(callLog.IndexOf("Flip")), string.Join(",", callLog));
            Assert.That((told!.Title, told.Severity), Is.EqualTo((MeridianFlipExecutor.DecModeBackToAutoTitle, NotificationSeverity.Info)));
            Assert.That(told.Message, Does.Contain($"to {named}").And.Contain("Auto"));
        }

        [TestCase(SettingSetBy.Person)]
        [TestCase(null)] // a profile from before Ara kept who set it
        public async Task After_a_flip_a_one_way_Dec_mode_that_Ara_did_not_set_stays_with_a_warning(string? setBy) {
            var (kept, told) = await FlipWithDecMode("north", setBy);

            Assert.That((kept.DecGuideMode, kept.DecGuideModeSetBy), Is.EqualTo(("north", setBy)));
            Assert.That(callLog, Has.None.StartsWith("SetDecGuideMode"));
            Assert.That((told!.Title, told.Severity), Is.EqualTo((MeridianFlipExecutor.DecModeOneWayTitle, NotificationSeverity.Warning)));
        }

        [TestCase("auto")]
        [TestCase("off")]
        public async Task After_a_flip_a_Dec_mode_that_is_not_one_way_is_left_alone(string mode) {
            var (kept, told) = await FlipWithDecMode(mode, SettingSetBy.Ara);
            Assert.That((kept.DecGuideMode, told), Is.EqualTo((mode, (NotificationDto?)null)));
        }

        [Test]
        public async Task A_Dec_mode_that_the_person_saves_just_then_stays_and_the_guider_and_the_notice_agree() {
            var (kept, told) = await FlipWithDecMode("north", SettingSetBy.Ara, savedMeanwhile: "off");
            Assert.That((kept.DecGuideMode, kept.DecGuideModeSetBy, told), Is.EqualTo(("off", "person", (NotificationDto?)null)));
            Assert.That(callLog, Has.None.StartsWith("SetDecGuideMode"));
        }

        /// <summary>The mount is on its new side when it is stopped: no second flip is due, and Resume starts the guider.</summary>
        [TestCase(MountStopReasons.UserRequest)]
        [TestCase(MountStopReasons.SafetyPark)]
        public async Task A_stop_right_after_the_flip_slew_does_not_leave_the_guider_on_Aras_one_way_mode(string reason) {
            var epoch = 0L;
            var mount = telescope.As<IMountMotionControl>();
            mount.SetupGet(m => m.AbortEpoch).Returns(() => epoch);
            mount.SetupGet(m => m.PlanAbortEpoch).Returns(() => epoch);
            mount.Setup(m => m.AbortReasonsSince(It.IsAny<long>())).Returns([reason]);
            SetupHealthyTrackingMount();
            var (sut, store) = DecModeSUT();
            sut.PierSideLooks = 100; // the mount still answers its old side: the look at it waits
            telescope.Setup(t => t.MeridianFlip(It.IsAny<Coordinates>(), It.IsAny<CancellationToken>()))
                .Callback(() => { callLog.Add("Flip"); epoch = 1; }).ReturnsAsync(true);

            Assert.That(await sut.MeridianFlip(Target, TimeSpan.Zero, Progress, CancellationToken.None), Is.False);

            Assert.That(store.GetPhd2Settings().DecGuideMode, Is.EqualTo("auto"));
            guider.SetupStatus(() => new GuiderStatus(true, false));
            Assert.That(await sut.RestoreGuiding(false, Progress, CancellationToken.None), Is.True, string.Join(",", callLog));
            Assert.That(callLog.IndexOf("SetDecGuideMode(auto)"), Is.LessThan(callLog.IndexOf("StartGuiding")), string.Join(",", callLog));
            Assert.That(callLog.Count(c => c == "SetDecGuideMode(auto)"), Is.EqualTo(1));
            Assert.That(published.Count(n => n.Title == MeridianFlipExecutor.DecModeBackToAutoTitle), Is.EqualTo(1), "told once");
        }

        /// <summary>The mount can have turned before the slew ended: no second flip is due then, and the run guides on.</summary>
        [TestCase("refused")]
        [TestCase("fault")]
        [TestCase("stopped")]
        [TestCase("run cancelled")]
        public async Task A_flip_slew_that_does_not_end_well_leaves_the_guider_on_Auto_and_the_person_knows(string end) {
            var (sut, store) = DecModeSUT();
            using var run = new CancellationTokenSource();
            telescope.Setup(t => t.MeridianFlip(It.IsAny<Coordinates>(), It.IsAny<CancellationToken>())).Returns(async () => {
                callLog.Add("Flip");
                if (end == "run cancelled") {
                    await run.CancelAsync();
                    run.Token.ThrowIfCancellationRequested();
                }
                return end switch {
                    "fault" => throw new InvalidOperationException("the driver went away"),
                    "stopped" => throw new MountStoppedException("Stop Mount"),
                    _ => false,
                };
            });

            if (end == "run cancelled") {
                Assert.That(() => sut.MeridianFlip(Target, TimeSpan.Zero, Progress, run.Token), Throws.InstanceOf<OperationCanceledException>());
            } else {
                Assert.That(await sut.MeridianFlip(Target, TimeSpan.Zero, Progress, run.Token), Is.False);
            }

            Assert.That((store.GetPhd2Settings().DecGuideMode, store.GetPhd2Settings().DecGuideModeSetBy), Is.EqualTo(("auto", "ara")));
            Assert.That(callLog.Count(c => c == "SetDecGuideMode(auto)"), Is.EqualTo(1), string.Join(",", callLog));
            var told = published.Single(n => n.Title == MeridianFlipExecutor.DecModeBackToAutoTitle);
            Assert.That(told.Message, Does.Contain("also when the flip does not finish"));
        }

        private (MeridianFlipExecutor Sut, InMemoryProfileStore Store) DecModeSUT() {
            var sut = PolicySUT(Safety() with { MeridianRefocus = "never" }, AutofocusLogging(), null, 10);
            var store = new InMemoryProfileStore();
            store.PutPhd2Settings(store.GetPhd2Settings() with { DecGuideMode = "north", DecGuideModeSetBy = SettingSetBy.Ara });
            profileStore.Setup(p => p.GetPhd2Settings()).Returns(store.GetPhd2Settings);
            profileStore.Setup(p => p.UpdatePhd2Settings(It.IsAny<Func<Phd2SettingsDto, Phd2SettingsDto?>>())).Returns<Func<Phd2SettingsDto, Phd2SettingsDto?>>(store.UpdatePhd2Settings);
            guider.Setup(g => g.SendDecGuideModeAsync(It.IsAny<CancellationToken>()))
                .Callback<CancellationToken>(_ => callLog.Add($"SetDecGuideMode({profileStore.Object.GetPhd2Settings().DecGuideMode})")).Returns(Task.CompletedTask);
            return (sut, store);
        }

        [Test]
        public async Task A_guider_that_is_away_or_refuses_Auto_does_not_fail_the_flip() {
            var (away, toldAway) = await FlipWithDecMode("north", SettingSetBy.Ara, connected: false);
            Assert.That(away.DecGuideMode, Is.EqualTo("auto"), "its next connect brings the profile's");
            Assert.That(callLog, Has.None.StartsWith("SetDecGuideMode"));
            Assert.That(toldAway!.Severity, Is.EqualTo(NotificationSeverity.Info));

            guider.SetupStatus(() => new GuiderStatus(true, true));
            var (refused, toldRefused) = await FlipWithDecMode("north", SettingSetBy.Ara, guiderTakesIt: false);
            Assert.That(refused.DecGuideMode, Is.EqualTo("auto"));
            Assert.That((toldRefused!.Title, toldRefused.Severity), Is.EqualTo((MeridianFlipExecutor.DecModeAutoNotTakenTitle, NotificationSeverity.Warning)));
            Assert.That(toldRefused.Message, Does.Contain("press Apply"));
        }

        // ── #1589 rig night 2026-12-15: Ara learns whether a flip reverses Dec ──

        private static GuiderCalibrationData Calibration(double raDeg, double decDeg, bool calibrated = true) =>
            new(calibrated, raDeg, decDeg, 0.585, 1.056, "+", "-", 58.4);

        // The first row is that night's West calibration and an East one on the same mount.
        [TestCase(-80.1, 12.1, 99.0, -168.5, true)]
        [TestCase(-80.1, 12.1, 99.9, 12.1, false)]
        [TestCase(170.0, -95.0, -8.0, 88.0, true)]
        [TestCase(-80.1, 12.1, -79.0, -168.5, null)] // RA did not turn round
        [TestCase(-80.1, 12.1, 99.9, 100.0, null)]   // Dec is neither kept nor turned round
        public void Two_calibrations_say_whether_a_flip_reverses_Dec(double ra1, double dec1, double ra2, double dec2, bool? expected) {
            Assert.That(MeridianFlipPolicy.FlipReversesDec(Calibration(ra1, dec1), Calibration(ra2, dec2)), Is.EqualTo(expected));
            Assert.That(MeridianFlipPolicy.FlipReversesDec(Calibration(ra1, dec1), Calibration(ra2, dec2, calibrated: false)), Is.Null);
            Assert.That(MeridianFlipPolicy.FlipReversesDec(null, Calibration(ra2, dec2)), Is.Null);
        }

        /// <summary>One guided flip that changes the pier side, on a store that keeps its settings.</summary>
        /// <param name="measuredBefore">What Ara saw the guider measure before the flip, and on which side; null = nothing.</param>
        /// <param name="measuredAfter">The same after the flip.</param>
        /// <param name="heldBefore">What the guider holds before the flip, when that is not what Ara saw being measured.</param>
        /// <param name="stoppedBefore">The guider was stopped before the flip, and guiding is brought back after it.</param>
        /// <param name="side">What the flip sees of the pier side: "changed", "unknown" after the slew, or "not used" (the profile's switch is off).</param>
        private async Task<(GuiderAdvancedSettingsDto Kept, List<bool> Calibrations)> FlipAndLearn(bool? known, string mode, bool guiderTakesIt,
                MeasuredGuiderCalibration? measuredBefore, MeasuredGuiderCalibration? measuredAfter, GuiderCalibrationData? heldBefore = null, bool stoppedBefore = false, string side = "changed", int refusals = 0) {
            var sut = PolicySUT(Safety() with { MeridianRefocus = "never", MeridianGuiderRecal = mode }, AutofocusLogging(), null, 10);
            sut.PierSideLooks = 0; // the mount answers one side for good
            SetupProfile(useSideOfPier: side != "not used");
            var kept = new GuiderAdvancedSettingsDto() with { CalFlipRequiresDecFlip = known };
            profileStore.Setup(p => p.GetGuiderAdvancedSettings()).Returns(() => kept);
            profileStore.Setup(p => p.PutGuiderAdvancedSettings(It.IsAny<GuiderAdvancedSettingsDto>())).Callback<GuiderAdvancedSettingsDto>(v => kept = v);
            telescope.Setup(t => t.GetInfo()).Returns(() => new TelescopeInfo {
                Connected = true, TrackingEnabled = true, SideOfPier = !callLog.Contains("Flip") ? PierSide.pierWest : side == "unknown" ? PierSide.pierUnknown : PierSide.pierEast,
            });
            guider.Setup(g => g.GetCalibrationAsync(It.IsAny<CancellationToken>()))
                .ReturnsAsync(() => callLog.Contains("Flip") ? measuredAfter?.Data : heldBefore ?? measuredBefore?.Data);
            guider.Setup(g => g.GetMeasuredCalibrationAsync(It.IsAny<CancellationToken>()))
                .ReturnsAsync(() => callLog.Contains("Flip") ? measuredAfter : measuredBefore);
            guider.Setup(g => g.SetFlipReversesDecAsync(It.IsAny<bool>(), It.IsAny<CancellationToken>()))
                .Callback<bool, CancellationToken>((on, _) => callLog.Add($"SetFlipReversesDec({on})"))
                .Returns(guiderTakesIt ? Task.CompletedTask : Task.FromException(new SequenceEntityFailedException("method not found")));
            var calibrations = new List<bool>();
            guider.Setup(g => g.StartGuidingAsync(It.IsAny<bool>(), It.IsAny<IProgress<ApplicationStatus>>(), It.IsAny<CancellationToken>()))
                .Callback<bool, IProgress<ApplicationStatus>, CancellationToken>((force, _, _) => calibrations.Add(force)).Returns(() => Answer(calibrations.Count > refusals));
            if (stoppedBefore) {
                guider.SetupStatus(() => new GuiderStatus(true, false));
            }
            if (refusals > 0) {
                await Assert.ThatAsync(() => sut.MeridianFlip(Target, TimeSpan.Zero, Progress, CancellationToken.None), Throws.TypeOf<GuidingNotRestoredException>());
                guider.SetupStatus(() => new GuiderStatus(true, false));
                Assert.That(await sut.RestoreGuiding(false, Progress, CancellationToken.None), Is.True, "after Resume");
                return (kept, calibrations);
            }
            Assert.That(await sut.MeridianFlip(Target, TimeSpan.Zero, Progress, CancellationToken.None), Is.True);
            if (stoppedBefore) {
                Assert.That(calibrations, Is.Empty, "the flip leaves a guider alone that does not guide");
                Assert.That(await sut.RestoreGuiding(false, Progress, CancellationToken.None), Is.True);
            }
            return (kept, calibrations);
        }

        private Task<(GuiderAdvancedSettingsDto Kept, List<bool> Calibrations)> FlipAndLearn(bool? known, string mode, bool guiderTakesIt = true) =>
            FlipAndLearn(known, mode, guiderTakesIt, new(Calibration(-80.1, 12.1), "West"), new(Calibration(99.0, -168.5), "East"));

        [TestCase("West")]
        [TestCase(null)]
        public async Task Two_calibrations_Ara_saw_measured_teach_the_Dec_direction_whatever_the_guider_says_of_its_side(string? pierSide) {
            // The second flip of 2026-12-15. Guider 2.2 does not say which side its calibration is from.
            var (kept, _) = await FlipAndLearn(null, "auto_restore", true,
                new(Calibration(-83.9, 9.5) with { PierSide = pierSide }, "West"),
                new(Calibration(96.1, -172.4) with { PierSide = pierSide is null ? null : "East" }, "East"));
            Assert.That(kept.CalFlipRequiresDecFlip, Is.True);
        }

        [Test]
        public async Task A_calibration_the_guider_turned_itself_teaches_nothing() {
            // The first flip of 2026-12-15 as "before": measured on the East side as -80.1/12.1, then turned by the guider to
            // 99.9/12.1 when it guided on the West side. With a fresh calibration after this run's flip it reads as "keeps Dec".
            var measured = new MeasuredGuiderCalibration(Calibration(-80.1, 12.1), "East");
            var after = new MeasuredGuiderCalibration(Calibration(-80.1, 12.1), "East");
            var (kept, calibrations) = await FlipAndLearn(null, "auto_restore", true, measured, after, heldBefore: Calibration(99.9, 12.1) with { PierSide = "West" });
            Assert.That(calibrations, Is.EqualTo(OnlyTrue));
            Assert.That(kept.CalFlipRequiresDecFlip, Is.Null, "the next flip calibrates again");
            Assert.That(callLog, Has.None.StartsWith("SetFlipReversesDec"));
        }

        [TestCase("not seen before the flip")]
        [TestCase("measured on the other side")]
        [TestCase("not the one the guider holds")]
        [TestCase("no new one after the flip")]
        public async Task Without_a_measured_calibration_on_each_side_nothing_is_learned(string what) {
            MeasuredGuiderCalibration before = new(Calibration(-80.1, 12.1), what == "measured on the other side" ? "East" : "West");
            MeasuredGuiderCalibration after = new(Calibration(99.0, -168.5), "East");
            var (kept, _) = await FlipAndLearn(null, "auto_restore", true,
                what == "not seen before the flip" ? null : before,
                what == "no new one after the flip" ? null : after,
                heldBefore: what == "not the one the guider holds" ? Calibration(-60.0, 32.2) : before.Data);
            Assert.That(kept.CalFlipRequiresDecFlip, Is.Null);
        }

        [TestCase("auto_restore")]
        [TestCase("full")]
        public async Task The_first_flip_calibrates_again_and_keeps_the_Dec_direction_it_learns(string mode) {
            var (kept, calibrations) = await FlipAndLearn(known: null, mode);
            Assert.That(calibrations, Is.EqualTo(OnlyTrue));
            Assert.That(kept.CalFlipRequiresDecFlip, Is.True);
            Assert.That(callLog, Does.Contain("SetFlipReversesDec(True)"), "the running guider gets it too");
        }

        /// <summary>A profile that does not use the pier side has a driver that misreports it. #2449: Resume stops the guider to
        /// center again, so a flip that is due right after it finds it stopped.</summary>
        [Test]
        public async Task Only_a_flip_that_saw_the_pier_side_change_teaches_the_Dec_direction([Values("changed", "unknown", "not used")] string side,
                [Values] bool stoppedBefore) {
            var (kept, calibrations) = await FlipAndLearn(known: null, "auto_restore", guiderTakesIt: true,
                new(Calibration(-80.1, 12.1), "West"), new(Calibration(99.0, -168.5), "East"), stoppedBefore: stoppedBefore, side: side);
            Assert.That(calibrations, Is.EqualTo(OnlyTrue));
            Assert.That(kept.CalFlipRequiresDecFlip, side == "changed" ? Is.True : Is.Null);
            Assert.That(callLog.Contains("SetFlipReversesDec(True)"), Is.EqualTo(side == "changed"));
        }

        [Test]
        public async Task A_start_after_Resume_teaches_the_Dec_direction_when_the_flips_own_starts_failed() {
            var (kept, calibrations) = await FlipAndLearn(known: null, "auto_restore", guiderTakesIt: true,
                new(Calibration(-80.1, 12.1), "West"), new(Calibration(99.0, -168.5), "East"), refusals: 2);
            Assert.That(calibrations, Has.Count.EqualTo(3).And.All.True);
            Assert.That(kept.CalFlipRequiresDecFlip, Is.True);
        }

        [Test]
        public async Task A_known_Dec_direction_needs_no_new_calibration_and_is_never_changed() {
            var (kept, calibrations) = await FlipAndLearn(known: false, "auto_restore");
            Assert.That(calibrations, Is.EqualTo(OnlyFalse));
            Assert.That(kept.CalFlipRequiresDecFlip, Is.False);

            callLog.Clear();
            (kept, calibrations) = await FlipAndLearn(known: false, "full");
            Assert.That(calibrations, Is.EqualTo(OnlyTrue));
            Assert.That(kept.CalFlipRequiresDecFlip, Is.False, "the user's value stays");
        }

        [Test]
        public async Task A_Dec_direction_the_guider_does_not_take_is_not_kept() {
            var (kept, _) = await FlipAndLearn(known: null, "auto_restore", guiderTakesIt: false);
            Assert.That(kept.CalFlipRequiresDecFlip, Is.Null, "the next flip calibrates again");
        }

        [Test]
        public async Task A_rig_without_a_focuser_flips_with_the_default_policies_and_never_refocuses() {
            // Review of #1320: a manual-focus refractor has no focuser; the default if_temp_drifted must
            // neither fail the pre-flip check nor run a sweep. Flip safety ON (the default) here; re-centre
            // off because this fixture's mount sits nowhere near the target and the §58.9 pointing check
            // is not what is under test.
            SetupProfile(recenter: false, autoFocus: false);
            SetupSafety(Safety(enabled: true, firstFlipConfirmed: true));
            SetupHealthyTrackingMount();
            focuser.Setup(f => f.GetReading()).Returns(default(FocuserReading));
            var autofocus = AutofocusLogging();
            var sut = new MeridianFlipExecutor(profileService.Object, telescope.Object, guider.Object,
                centering.Object, dome.Object, domeFollower.Object, profileStore.Object,
                notifications.Object, reconnector.Object, camera.Object, focuser.Object, autofocus.Object, History(null)) {
                UtcNow = () => FlipInstant,
                WatchdogSampleInterval = TimeSpan.FromMilliseconds(20), WatchdogStallWindow = TimeSpan.FromMilliseconds(60),
                WatchdogHardCap = TimeSpan.FromSeconds(30), ReconnectPollInterval = TimeSpan.FromMilliseconds(10),
                ReconnectWait = TimeSpan.FromMilliseconds(60), FirstFlipConfirmWait = TimeSpan.FromMilliseconds(30),
                PierSidePollInterval = TimeSpan.FromMilliseconds(2),
            };

            var flipped = await sut.MeridianFlip(SafeTarget, TimeSpan.Zero, Progress, CancellationToken.None);
            Assert.That(flipped, Is.True, "no focuser is not a pre-flip failure: " + string.Join(" | ", published.Select(n => n.Title)));
            Assert.That(callLog, Does.Contain("Flip"));
            Assert.That(callLog, Does.Not.Contain("Autofocus"));
            Assert.That(published.Where(n => n.Severity == NotificationSeverity.Critical), Is.Empty);
            reconnector.Verify(r => r.ReconnectAsync(DeviceType.Focuser, It.IsAny<CancellationToken>()), Times.Never, "nothing to reconnect: no focuser is configured");

            // "always" is the one policy that insists — then the focuser IS required.
            callLog.Clear(); published.Clear();
            SetupSafety(Safety(enabled: true, firstFlipConfirmed: true) with { MeridianRefocus = "always" });
            focuser.Setup(f => f.GetReading()).Returns(default(FocuserReading));
            var insisting = CreateSafetySUT();
            Assert.That(await insisting.MeridianFlip(SafeTarget, TimeSpan.Zero, Progress, CancellationToken.None), Is.False);
            Assert.That(published.Any(n => n.Severity == NotificationSeverity.Critical), Is.True, "aborted before it started: the focuser the policy needs is missing");
        }

        [Test]
        public async Task A_profile_from_before_the_guider_mode_keeps_its_switched_off_recalibration() {
            // Review of #1320: an unguided rig had meridian_recal_guider = false and no meridian_guider_recal
            // (an older profile.json / client). It must still flip without a guider, and not resume one.
            SetupProfile(recenter: false, autoFocus: false);
            SetupSafety(Safety(enabled: true, recalGuider: false, firstFlipConfirmed: true) with { MeridianRefocus = "never", MeridianGuiderRecal = null });
            SetupHealthyTrackingMount();
            guider.SetupStatus(() => new GuiderStatus(false));
            var sut = CreateSafetySUT();

            Assert.That(await sut.MeridianFlip(SafeTarget, TimeSpan.Zero, Progress, CancellationToken.None), Is.True,
                "no guider required: " + string.Join(" | ", published.Select(n => n.Title)));
            Assert.That(callLog, Does.Not.Contain("StartGuiding"), "no guider connected: nothing to resume");
            reconnector.Verify(r => r.ReconnectAsync(DeviceType.Guider, It.IsAny<CancellationToken>()), Times.Never);

            // The same legacy profile WITH a guider connected still gets guiding back (the pre-field behaviour).
            callLog.Clear(); published.Clear();
            SetupHealthyTrackingMount(); // re-arm: the mock's pier side already flipped once
            guider.SetupStatus(() => new GuiderStatus(true, true));
            Assert.That(await CreateSafetySUT().MeridianFlip(SafeTarget, TimeSpan.Zero, Progress, CancellationToken.None), Is.True,
                string.Join(" | ", published.Select(n => n.Title)));
            Assert.That(callLog, Does.Contain("AutoSelectGuideStar"));

            Assert.That(MeridianFlipPolicy.GuiderPlan(Safety(recalGuider: false) with { MeridianGuiderRecal = null }), Is.EqualTo(("auto_restore", false)));
            Assert.That(MeridianFlipPolicy.GuiderPlan(Safety(recalGuider: true) with { MeridianGuiderRecal = null }), Is.EqualTo(("auto_restore", true)));
            Assert.That(MeridianFlipPolicy.GuiderPlan(Safety(recalGuider: true) with { MeridianGuiderRecal = "skip" }), Is.EqualTo(("skip", false)), "an explicit mode decides both");
            Assert.That(MeridianFlipPolicy.GuiderPlan(Safety(recalGuider: false) with { MeridianGuiderRecal = "full" }), Is.EqualTo(("full", true)));
        }

        [Test]
        public async Task A_probe_less_focuser_keeps_its_focus_even_after_an_earlier_autofocus() {
            // Review of #1320: ImageHistoryService records NaN when the focuser has no temperature.
            var autofocus = AutofocusLogging();
            var sut = PolicySUT(Safety() with { MeridianRefocus = "if_temp_drifted" }, autofocus, lastAutofocusTemperature: double.NaN, focuserTemperature: double.NaN);
            Assert.That(await sut.MeridianFlip(Target, TimeSpan.Zero, Progress, CancellationToken.None), Is.True);
            Assert.That(callLog, Does.Not.Contain("Autofocus"));
        }

        [Test]
        public void The_refocus_decision_is_pure() {
            Assert.That(MeridianFlipPolicy.RefocusDecision("always", 2, 10, 10).Refocus, Is.True);
            Assert.That(MeridianFlipPolicy.RefocusDecision("never", 2, 10, 40).Refocus, Is.False);
            Assert.That(MeridianFlipPolicy.RefocusDecision("if_temp_drifted", 2, 10, 12.5).Refocus, Is.True);
            Assert.That(MeridianFlipPolicy.RefocusDecision("if_temp_drifted", 2, 10, 11.9).Refocus, Is.False);
            Assert.That(MeridianFlipPolicy.RefocusDecision("if_temp_drifted", 2, null, 11.9).Refocus, Is.True, "no autofocus this session");
            Assert.That(MeridianFlipPolicy.RefocusDecision("if_temp_drifted", 2, 10, double.NaN).Refocus, Is.False, "no temperature probe: keep the focus");
            Assert.That(MeridianFlipPolicy.RefocusDecision("if_temp_drifted", 2, double.NaN, double.NaN).Refocus, Is.False, "a probe-less focuser's earlier autofocus recorded NaN: still keep the focus");
            Assert.That(MeridianFlipPolicy.RefocusDecision("if_temp_drifted", 2, double.NaN, 12).Refocus, Is.False, "the last autofocus had no temperature: nothing to compare");
            Assert.That(MeridianFlipPolicy.RefocusDecision("always", 2, double.NaN, double.NaN).Refocus, Is.True, "always is always");
            Assert.That(MeridianFlipPolicy.RefocusDecision("garbage", 0, 10, 13).Refocus, Is.True, "unknown mode and threshold read as the spec defaults (if_temp_drifted, 2 °C)");
            Assert.That(MeridianFlipPolicy.GuiderMode(" FULL "), Is.EqualTo("full"));
            Assert.That(MeridianFlipPolicy.GuiderPlan(null), Is.EqualTo(("auto_restore", false)));
            Assert.That(MeridianFlipPolicy.GuiderMode(null), Is.EqualTo("auto_restore"));
        }

        /// <summary>A healthy tracking mount whose pier side flips east→west when MeridianFlip is
        /// called — so safety tests that should PASS the pier-side gate do.</summary>
        // ─── #1589 — the clearance limit ───

        /// <summary>A target at the zenith at <see cref="FlipInstant"/> from the lat 40 N, lon 0 test site.</summary>
        private static Coordinates ZenithTarget() =>
            new(Angle.ByDegree(SiteAstrometry.LocalSiderealTimeDeg(FlipInstant, 0)), Angle.ByDegree(40), Epoch.J2000);

        [Test]
        public async Task With_the_clearance_limit_on_a_flip_to_a_target_above_it_is_refused_before_anything_moves() {
            SetupProfile(recenter: false);
            SetupSafety(Safety() with { ClearanceLimitEnabled = true, ClearanceMaxAltitudeDeg = 80 });
            SetupHealthyTrackingMount();
            var sut = CreateSafetySUT();
            sut.UtcNow = () => FlipInstant;
            var progress = new RecordingProgress();

            var ok = await sut.MeridianFlip(ZenithTarget(), TimeSpan.Zero, progress, CancellationToken.None);

            Assert.That(ok, Is.False);
            telescope.Verify(t => t.SetTrackingEnabled(It.IsAny<bool>()), Times.Never, "the pre-flip state is untouched");
            telescope.Verify(t => t.MeridianFlip(It.IsAny<Coordinates>(), It.IsAny<CancellationToken>()), Times.Never);
            guider.Verify(g => g.StopGuidingAsync(It.IsAny<CancellationToken>()), Times.Never);
            var refused = progress.Reports.Single(r => r.Status.StartsWith("Flip refused:", StringComparison.Ordinal));
            Assert.That(refused.Status, Does.Contain("80° clearance limit"));
            Assert.That(published.Single().Severity, Is.EqualTo(NotificationSeverity.Critical));
        }

        [Test]
        public async Task The_clearance_limit_refuses_the_flip_even_with_flip_safety_off() {
            SetupProfile(recenter: false);
            SetupSafety(Safety(enabled: false) with { ClearanceLimitEnabled = true, ClearanceMaxAltitudeDeg = 80 });
            SetupHealthyTrackingMount();
            var sut = CreateSafetySUT();
            sut.UtcNow = () => FlipInstant;

            var ok = await sut.MeridianFlip(ZenithTarget(), TimeSpan.Zero, Progress, CancellationToken.None);

            Assert.That(ok, Is.False);
            telescope.Verify(t => t.MeridianFlip(It.IsAny<Coordinates>(), It.IsAny<CancellationToken>()), Times.Never);
        }

        [Test]
        public async Task With_the_clearance_limit_off_a_flip_near_the_zenith_runs_as_before() {
            SetupProfile(recenter: false);
            SetupSafety(Safety());
            SetupHealthyTrackingMount();
            var sut = CreateSafetySUT();
            sut.UtcNow = () => FlipInstant;

            var ok = await sut.MeridianFlip(ZenithTarget(), TimeSpan.Zero, Progress, CancellationToken.None);

            Assert.That(ok, Is.True);
            Assert.That(callLog, Has.Member("Flip"));
        }

        // ─── #1589 — guiding after Resume: what a failed flip owes, and the guider step alone ───

        /// <summary>A flip slew that the mount reports as failed, on a mount that can park.</summary>
        private void SetupAFlipThatFails() {
            telescope.Setup(t => t.GetInfo()).Returns(() => new TelescopeInfo {
                Connected = true, TrackingEnabled = true, SideOfPier = PierSide.pierEast,
                RightAscension = 5, Declination = 20, CanPark = true,
            });
            telescope.Setup(t => t.MeridianFlip(It.IsAny<Coordinates>(), It.IsAny<CancellationToken>())).ReturnsAsync(false);
            telescope.Setup(t => t.ParkTelescope(It.IsAny<IProgress<ApplicationStatus>>(), It.IsAny<MoveAsker>(), It.IsAny<CancellationToken>())).ReturnsAsync(true);
        }

        // (flip safety: on = safe rest keeps the guider stopped; off = the fail-safe restart, whose answer
        // is not known)
        [TestCase(true)]
        [TestCase(false)]
        public async Task A_failed_flip_on_a_guided_run_says_it_left_guiding_stopped(bool flipSafety) {
            SetupProfile(recenter: false);
            SetupSafety(Safety(enabled: flipSafety));
            SetupAFlipThatFails();
            var sut = CreateSafetySUT();
            Assert.That(sut.GuidingLeftStopped, Is.False, "precondition: nothing is said before a flip");

            var ok = await sut.MeridianFlip(SafeTarget, TimeSpan.Zero, Progress, CancellationToken.None);

            Assert.That(ok, Is.False, "precondition: the flip failed");
            Assert.That(callLog, Has.Member("StopGuiding"), "precondition: the flip stopped the guider");
            Assert.That(sut.GuidingLeftStopped, Is.True);
        }

        [Test]
        public async Task A_failed_flip_with_an_idle_guider_does_not_say_it_left_guiding_stopped() {
            SetupProfile(recenter: false);
            SetupSafety(Safety());
            SetupAFlipThatFails();
            guider.SetupStatus(() => new GuiderStatus(true, false));
            var sut = CreateSafetySUT();

            var ok = await sut.MeridianFlip(SafeTarget, TimeSpan.Zero, Progress, CancellationToken.None);

            Assert.That(ok, Is.False, "precondition: the flip failed");
            Assert.That(sut.GuidingLeftStopped, Is.False, "an unguided run is owed no guiding");
        }

        [Test]
        public async Task A_flip_refused_by_the_flight_check_does_not_say_it_left_guiding_stopped() {
            SetupProfile();
            SetupSafety(Safety());
            SetupHealthyTrackingMount();
            var sut = CreateSafetySUT();

            var ok = await sut.MeridianFlip(LowTarget, TimeSpan.Zero, Progress, CancellationToken.None);

            Assert.That(ok, Is.False, "precondition: the flight check refused the flip");
            guider.Verify(g => g.StopGuidingAsync(It.IsAny<CancellationToken>()), Times.Never, "precondition: the guider was not touched");
            Assert.That(sut.GuidingLeftStopped, Is.False, "the guider is still guiding");
        }

        [Test]
        public async Task The_next_flip_forgets_that_the_last_one_left_guiding_stopped() {
            SetupProfile(recenter: false);
            SetupSafety(Safety());
            SetupAFlipThatFails();
            var sut = CreateSafetySUT();
            await sut.MeridianFlip(SafeTarget, TimeSpan.Zero, Progress, CancellationToken.None);
            Assert.That(sut.GuidingLeftStopped, Is.True, "precondition");
            SetupHealthyTrackingMount();

            var ok = await sut.MeridianFlip(SafeTarget, TimeSpan.Zero, Progress, CancellationToken.None);

            Assert.That(ok, Is.True, "precondition: this flip worked");
            Assert.That(sut.GuidingLeftStopped, Is.False);
        }

        private static readonly string[] OnlyAStop = { "StopGuiding" };
        private const string StartOnTheCalibrationItHas = "StartGuiding(False)";
        private const string StartWithANewCalibration = "StartGuiding(True)";

        /// <summary>A mount fit to be guided, a guider that is connected and stopped, and a guider log that
        /// says whether a start asked for a calibration.</summary>
        private void SetupForRestoringGuiding(SafetyPoliciesDto safety, bool guiderInASession = false, int settleTime = 0) {
            SetupProfile(recenter: false, settleTime: settleTime);
            SetupSafety(safety);
            SetupHealthyTrackingMount();
            guider.SetupStatus(() => new GuiderStatus(true, guiderInASession));
            guider.Setup(g => g.StartGuidingAsync(It.IsAny<bool>(), It.IsAny<IProgress<ApplicationStatus>>(), It.IsAny<CancellationToken>()))
                .Callback<bool, IProgress<ApplicationStatus>, CancellationToken>((force, _, _) => callLog.Add($"StartGuiding({force})")).Returns(() => Answer(true));
            SetupRecalibrateAndGuide(true);
        }

        private static string[] Statuses(RecordingProgress progress) =>
            progress.Reports.Select(r => r.Status).Where(s => !string.IsNullOrEmpty(s)).ToArray();

        // (the profile's "Guiding after flip", the plan recalibrates, what the guider is asked)
        [TestCase(null, false, StartOnTheCalibrationItHas, "Resuming guiding")]
        [TestCase("auto_restore", false, StartOnTheCalibrationItHas, "Resuming guiding")]
        [TestCase("full", false, StartWithANewCalibration, "Recalibrating the guider")]
        [TestCase(null, true, RecalibrateAndGuide, "Recalibrating the guider")]
        [TestCase("full", true, RecalibrateAndGuide, "Recalibrating the guider")]
        public async Task Restoring_guiding_picks_a_star_and_starts_guiding_the_way_a_flip_does(string? mode, bool recalibrate, string start, string status) {
            SetupForRestoringGuiding(Safety() with { MeridianGuiderRecal = mode });
            var progress = new RecordingProgress();

            var ok = await CreateSafetySUT().RestoreGuiding(recalibrate, progress, CancellationToken.None);

            Assert.That(ok, Is.True);
            Assert.That(callLog, Is.EqualTo(new[] { "AutoSelectGuideStar", start }), "a star, then one start; the mount is sent nothing");
            Assert.That(Statuses(progress), Is.EqualTo(new[] { status }), "the Run tab says what is going on");
            Assert.That(published, Is.Empty, "no alert when guiding came back");
        }

        [TestCase(false)]
        [TestCase(true)]
        public async Task Restoring_guiding_with_do_not_resume_guiding_sends_the_guider_nothing(bool recalibrate) {
            SetupForRestoringGuiding(Safety() with { MeridianGuiderRecal = "skip" });

            var ok = await CreateSafetySUT().RestoreGuiding(recalibrate, Progress, CancellationToken.None);

            Assert.That(ok, Is.True, "nothing is owed: the run carries on unguided, as the profile says");
            Assert.That(callLog, Is.Empty);
            Assert.That(published, Is.Empty);
        }

        // A guider that reads as guiding may be guiding, calibrating or looking for a lost star.
        [TestCase(null, false)]
        [TestCase("full", false)]
        [TestCase(null, true)]
        public async Task Restoring_guiding_on_a_guider_already_in_a_session_picks_no_star_and_asks_for_no_new_calibration(string? mode, bool recalibrate) {
            SetupForRestoringGuiding(Safety() with { MeridianGuiderRecal = mode }, guiderInASession: true);

            var ok = await CreateSafetySUT().RestoreGuiding(recalibrate, Progress, CancellationToken.None);

            Assert.That(ok, Is.True);
            Assert.That(callLog, Is.EqualTo(new[] { StartOnTheCalibrationItHas }),
                "no star pick (it would end a running calibration); the start waits for a calibration or starts again after a lost star");
        }

        [Test]
        public async Task Restoring_guiding_lets_guiding_settle_after_a_start_and_not_when_the_guider_was_already_in_a_session() {
            // The settle is real seconds: the first report of it stops the run, so the test does not wait it out.
            SetupForRestoringGuiding(Safety(), settleTime: 30);
            using var stop = new CancellationTokenSource();
            var started = new RecordingProgress {
                Then = report => {
                    if (report.Status?.StartsWith("Settling", StringComparison.Ordinal) == true) {
                        stop.Cancel();
                    }
                },
            };
            await Assert.ThatAsync(async () => await CreateSafetySUT().RestoreGuiding(false, started, stop.Token),
                Throws.InstanceOf<OperationCanceledException>(), "the start was followed by the settle wait");
            Assert.That(Statuses(started), Has.Some.StartsWith("Settling"));

            SetupForRestoringGuiding(Safety(), guiderInASession: true, settleTime: 1);
            var alreadyGuiding = new RecordingProgress();
            Assert.That(await CreateSafetySUT().RestoreGuiding(false, alreadyGuiding, CancellationToken.None), Is.True);
            Assert.That(Statuses(alreadyGuiding), Has.None.StartsWith("Settling"));
        }

        private void AssertToldGuidingDidNotStart(RecordingProgress progress, string why, string check) {
            var alert = published.Single();
            Assert.That(alert.Title, Is.EqualTo(MeridianFlipExecutor.GuidingNotRestartedTitle));
            Assert.That(alert.Severity, Is.EqualTo(NotificationSeverity.Critical));
            Assert.That(alert.Message, Does.Contain($"guiding did not start again ({why})").And.Contain($"Check {check}, then press Resume to try again"));
            Assert.That(alert.Message, Does.Contain("stop the run"));
            // The other way out, carrying on unguided, is not offered for a mount at rest: the frames would be taken there.
            Assert.That(alert.Message, check == "the guider" ? Does.Contain("\"Do not resume guiding\"") : Does.Not.Contain("Do not resume guiding"));
            // That setting outlives the night: the alert that points at it also says to set it back.
            Assert.That(alert.Message, check == "the guider" ? Does.Contain("set it back") : Does.Not.Contain("set it back"));
            Assert.That(Statuses(progress).Last(), Is.EqualTo($"Guiding did not start ({why}) — check {check}, then press Resume to try again"),
                "the run status keeps the reason while the run waits");
        }

        // (the guider reads as guiding, so it is only asked to guide on)
        [TestCase(false)]
        [TestCase(true)]
        public async Task Restoring_guiding_says_why_the_old_calibration_was_not_used(bool guiderInASession) {
            SetupForRestoringGuiding(Safety(), guiderInASession);
            guider.Setup(g => g.StartGuidingAsync(It.IsAny<bool>(), It.IsAny<IProgress<ApplicationStatus>>(), It.IsAny<CancellationToken>())).Returns(() => Answer(false));
            guidersReason = "the guider found no guide star";
            guider.SetupGet(g => g.WhyCalibrationNoLongerFits).Returns("the rotator turned");
            var progress = new RecordingProgress();

            Assert.That(await CreateSafetySUT().RestoreGuiding(false, progress, CancellationToken.None), Is.False);

            AssertToldGuidingDidNotStart(progress, "the guider found no guide star; the old calibration no longer fits, because the rotator turned", "the guider");
        }

        // (the plan recalibrates)
        [TestCase(false)]
        [TestCase(true)]
        public async Task Restoring_guiding_on_a_guider_that_refuses_says_why_and_reports_failure(bool recalibrate) {
            SetupForRestoringGuiding(Safety());
            guider.Setup(g => g.StartGuidingAsync(It.IsAny<bool>(), It.IsAny<IProgress<ApplicationStatus>>(), It.IsAny<CancellationToken>())).Returns(() => Answer(false));
            SetupRecalibrateAndGuide(false);
            guidersReason = "Calibration failed: the star did not move enough.";
            var progress = new RecordingProgress();

            var ok = await CreateSafetySUT().RestoreGuiding(recalibrate, progress, CancellationToken.None);

            Assert.That(ok, Is.False);
            AssertToldGuidingDidNotStart(progress, "Calibration failed: the star did not move enough", "the guider");
        }

        [Test]
        public async Task Restoring_guiding_on_a_guider_that_refuses_once_asks_it_once_more_as_after_a_flip() {
            SetupForRestoringGuiding(Safety());
            var answers = new Queue<bool>();
            answers.Enqueue(false);
            answers.Enqueue(true);
            guider.Setup(g => g.StartGuidingAsync(It.IsAny<bool>(), It.IsAny<IProgress<ApplicationStatus>>(), It.IsAny<CancellationToken>()))
                .Returns<bool, IProgress<ApplicationStatus>, CancellationToken>((force, _, _) => {
                    callLog.Add($"StartGuiding({force})");
                    return Answer(answers.Dequeue());
                });
            guidersReason = "the guide star was lost";

            var ok = await CreateSafetySUT().RestoreGuiding(false, new RecordingProgress(), CancellationToken.None);

            Assert.That(ok, Is.True, "the second ask worked");
            Assert.That(callLog.Count(c => c.StartsWith("StartGuiding", StringComparison.Ordinal)), Is.EqualTo(2));
            Assert.That(published, Is.Empty, "nothing to tell the user");
        }

        [Test]
        public async Task Restoring_guiding_on_a_guider_that_throws_says_why_and_reports_failure() {
            SetupForRestoringGuiding(Safety());
            guider.Setup(g => g.StartGuidingAsync(It.IsAny<bool>(), It.IsAny<IProgress<ApplicationStatus>>(), It.IsAny<CancellationToken>()))
                .ThrowsAsync(new InvalidOperationException("all equipment must be connected first"));
            var progress = new RecordingProgress();

            var ok = await CreateSafetySUT().RestoreGuiding(false, progress, CancellationToken.None);

            Assert.That(ok, Is.False, "an error is guiding that did not come back, never an escape that lets the frames go on");
            AssertToldGuidingDidNotStart(progress, "the guider's camera or mount is not connected", "the guider");
        }

        [Test]
        public async Task Restoring_guiding_when_the_guider_cannot_be_read_reports_failure_and_does_not_throw() {
            SetupForRestoringGuiding(Safety());
            guider.Setup(g => g.GetStatus()).Throws(new TimeoutException("The guider did not answer"));
            var progress = new RecordingProgress();

            var ok = await CreateSafetySUT().RestoreGuiding(false, progress, CancellationToken.None);

            Assert.That(ok, Is.False);
            AssertToldGuidingDidNotStart(progress, "The guider did not answer", "the guider");
        }

        [Test]
        public async Task Restoring_guiding_with_the_guider_not_connected_waits_once_for_its_link_and_says_so_when_it_stays_down() {
            // The flip's own guider step: one wait on the guider's recovery, then the start and one more try.
            SetupForRestoringGuiding(Safety());
            guider.SetupStatus(() => new GuiderStatus(false));
            guider.Setup(g => g.StartGuidingAsync(It.IsAny<bool>(), It.IsAny<IProgress<ApplicationStatus>>(), It.IsAny<CancellationToken>()))
                .Callback<bool, IProgress<ApplicationStatus>, CancellationToken>((force, _, _) => callLog.Add($"StartGuiding({force})")).Returns(() => Answer(false));
            SetupGuiderConnect(() => { }, reconnects: false);
            var progress = new RecordingProgress();

            var ok = await CreateSafetySUT().RestoreGuiding(false, progress, CancellationToken.None);

            Assert.That(ok, Is.False);
            guider.Verify(g => g.ConnectAsync(It.IsAny<CancellationToken>()), Times.Once, "one wait for the link, as after a flip");
            AssertToldGuidingDidNotStart(progress, "the guider is not connected", "the guider");
        }

        private static readonly string[] ConnectThenStart = { "Connect", "StartGuiding(False)" };

        [Test]
        public async Task Restoring_guiding_after_the_guider_link_comes_back_starts_guiding_the_way_a_flip_does() {
            SetupForRestoringGuiding(Safety());
            var connected = false;
            guider.SetupStatus(() => new GuiderStatus(connected, false));
            SetupGuiderConnect(() => connected = true);
            var progress = new RecordingProgress();

            var ok = await CreateSafetySUT().RestoreGuiding(false, progress, CancellationToken.None);

            Assert.That(ok, Is.True, "the guider's own recovery brought the link back: guiding starts");
            Assert.That(callLog.Where(c => c is "Connect" || c.StartsWith("StartGuiding", StringComparison.Ordinal)),
                Is.EqualTo(ConnectThenStart), "the wait for the link comes before the start");
            Assert.That(published, Is.Empty);
        }

        public static IEnumerable<TestCaseData> MountsThatCannotBeGuided() {
            yield return new TestCaseData(new TelescopeInfo { Connected = false }, "the mount is not connected").SetArgDisplayNames("not connected");
            yield return new TestCaseData(new TelescopeInfo { Connected = true, AtPark = true }, "the mount is parked").SetArgDisplayNames("parked");
            yield return new TestCaseData(new TelescopeInfo { Connected = true, TrackingEnabled = false }, "the mount is not tracking").SetArgDisplayNames("not tracking");
            yield return new TestCaseData(new TelescopeInfo { Connected = true, TrackingEnabled = true, Slewing = true }, "the mount is still moving").SetArgDisplayNames("still moving");
        }

        [TestCaseSource(nameof(MountsThatCannotBeGuided))]
        public async Task Restoring_guiding_on_a_mount_that_cannot_be_guided_asks_the_guider_nothing_and_points_at_the_mount(TelescopeInfo mount, string why) {
            // A calibration on a parked, stopped or moving mount would be wrong all night.
            SetupForRestoringGuiding(Safety());
            telescope.Setup(t => t.GetInfo()).Returns(mount);
            var progress = new RecordingProgress();

            var ok = await CreateSafetySUT().RestoreGuiding(true, progress, CancellationToken.None);

            Assert.That(ok, Is.False);
            Assert.That(callLog, Is.Empty, "the guider was sent nothing");
            AssertToldGuidingDidNotStart(progress, why, "the mount");
        }

        // (how the guider's start ends when the run is stopped: it answers no, or it throws the cancel)
        [TestCase(false)]
        [TestCase(true)]
        public async Task A_stop_while_guiding_is_restored_is_a_cancel_and_not_a_guider_failure(bool startThrows) {
            SetupForRestoringGuiding(Safety());
            using var stop = new CancellationTokenSource();
            guider.Setup(g => g.StartGuidingAsync(It.IsAny<bool>(), It.IsAny<IProgress<ApplicationStatus>>(), It.IsAny<CancellationToken>()))
                .Returns(async (bool _, IProgress<ApplicationStatus> _, CancellationToken token) => {
                    await stop.CancelAsync();
                    if (startThrows) {
                        token.ThrowIfCancellationRequested();
                    }
                    await Answer(false);
                });
            var sut = CreateSafetySUT();

            await Assert.ThatAsync(async () => await sut.RestoreGuiding(false, Progress, stop.Token), Throws.InstanceOf<OperationCanceledException>());

            Assert.That(published, Is.Empty, "no \"Guiding did not start again\" alert for a run the user stopped");
        }

        // ---- the guider before Resume's own go-to back to the target ----

        [Test]
        public async Task Before_resumes_go_to_a_guider_in_a_session_is_stopped_and_guiding_is_owed() {
            // The user started guiding while the run waited, or a flip that failed with flip safety off put it back.
            SetupForRestoringGuiding(Safety(), guiderInASession: true);

            var owed = await CreateSafetySUT().StopGuidingBeforeMountMove(CancellationToken.None);

            Assert.That(owed, Is.True, "the trigger brings guiding back after the move");
            Assert.That(callLog, Is.EqualTo(OnlyAStop), "the guider is stopped, and nothing else is sent");
        }

        // (the guider is connected)
        [TestCase(true)]
        [TestCase(false)]
        public async Task Before_resumes_go_to_a_guider_that_is_not_guiding_is_sent_nothing_and_nothing_is_owed(bool connected) {
            SetupForRestoringGuiding(Safety());
            guider.SetupStatus(() => new GuiderStatus(connected, false));

            var owed = await CreateSafetySUT().StopGuidingBeforeMountMove(CancellationToken.None);

            Assert.That(owed, Is.False);
            Assert.That(callLog, Is.Empty, "a guider that only loops, or an unguided rig's, is left alone");
        }

        [Test]
        public async Task Before_resumes_go_to_a_guider_that_will_not_stop_does_not_block_the_move_and_guiding_is_still_owed() {
            SetupForRestoringGuiding(Safety(), guiderInASession: true);
            guider.Setup(g => g.StopGuidingAsync(It.IsAny<CancellationToken>())).ThrowsAsync(new InvalidOperationException("the guider did not answer"));

            var owed = await CreateSafetySUT().StopGuidingBeforeMountMove(CancellationToken.None);

            Assert.That(owed, Is.True, "the mount is moved all the same, and guiding is asked for after it");
        }

        [Test]
        public async Task Before_resumes_go_to_a_guider_that_never_answers_the_stop_holds_the_move_only_for_the_bound() {
            SetupForRestoringGuiding(Safety(), guiderInASession: true);
            guider.Setup(g => g.StopGuidingAsync(It.IsAny<CancellationToken>())).Returns(new TaskCompletionSource<bool>().Task); // PHD2 hung
            var sut = CreateSafetySUT();
            sut.StopGuidingBeforeMoveTimeout = TimeSpan.FromMilliseconds(50);

            var call = sut.StopGuidingBeforeMountMove(CancellationToken.None);
            var finished = await Task.WhenAny(call, Task.Delay(TimeSpan.FromSeconds(5)));

            Assert.That(finished, Is.SameAs(call), "the move back to the target goes ahead once the bound passes");
            Assert.That(await call, Is.True, "the stop was sent: guiding is still owed after the move");
        }

        [Test]
        public async Task Before_resumes_go_to_a_Stop_Mount_ends_the_wait_for_a_guider_that_never_answers_and_guiding_is_still_owed() {
            SetupForRestoringGuiding(Safety(), guiderInASession: true);
            guider.Setup(g => g.StopGuidingAsync(It.IsAny<CancellationToken>())).Returns(new TaskCompletionSource<bool>().Task); // ignores its token
            var sut = CreateSafetySUT();
            sut.StopGuidingBeforeMoveTimeout = TimeSpan.FromMinutes(5);
            using var move = new CancellationTokenSource();

            var call = sut.StopGuidingBeforeMountMove(move.Token);
            await move.CancelAsync(); // the Stop Mount
            var finished = await Task.WhenAny(call, Task.Delay(TimeSpan.FromSeconds(5)));

            Assert.That(finished, Is.SameAs(call), "the cancel ends the wait at once, not at the bound");
            Assert.That(await call, Is.True, "the stop was sent: the caller's token ends the move, and guiding stays owed");
        }

        private void SetupHealthyTrackingMount() {
            var side = PierSide.pierEast;
            telescope.Setup(t => t.GetInfo()).Returns(() => new TelescopeInfo {
                Connected = true, TrackingEnabled = true, AtPark = false, Slewing = false,
                SideOfPier = side, RightAscension = 5, Declination = 20,
            });
            telescope.Setup(t => t.MeridianFlip(It.IsAny<Coordinates>(), It.IsAny<CancellationToken>()))
                .Callback(() => { callLog.Add("Flip"); side = PierSide.pierWest; })
                .ReturnsAsync(true);
        }
    }
}
