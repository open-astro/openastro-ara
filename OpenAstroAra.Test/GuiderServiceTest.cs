#region "copyright"

/*
    Copyright (c) 2026 Open Astro and the OpenAstro Ara contributors

    This file is part of OpenAstro Ara (forked from N.I.N.A.).

    This Source Code Form is subject to the terms of the Mozilla Public
    License, v. 2.0. If a copy of the MPL was not distributed with this
    file, You can obtain one at http://mozilla.org/MPL/2.0/.
*/

#endregion "copyright"

using Microsoft.Extensions.Logging.Abstractions;
using Moq;
using NUnit.Framework;
using OpenAstroAra.Server.Contracts;
using OpenAstroAra.Server.Services;
using System;
using System.Collections.Generic;
using System.Threading;

namespace OpenAstroAra.Test {

    /// <summary>
    /// Sim-free coverage for the §63 guider-a <see cref="GuiderService"/>: the not-connected and
    /// post-dispose contracts that don't need a live PHD2 server. The live connect→guide→disconnect
    /// path is exercised by an integration test against a real openastro-phd2 instance.
    /// </summary>
    [TestFixture]
    public class GuiderServiceTest {

        private static GuiderService NewService() =>
            new(new HeadlessProfileService(), NewRecovery(), NullLogger<GuiderService>.Instance, Mock.Of<IGuiderProcessSupervisor>());

        // These tests never trigger a connection drop, so recovery is wired but never runs — inert
        // mocks suffice. The recovery decision tree itself is covered by GuiderRecoveryCoordinatorTest.
        private static GuiderRecoveryCoordinator NewRecovery() =>
            new(Mock.Of<IGuiderProcessSupervisor>(),
                Mock.Of<INotificationService>(),
                Mock.Of<IDiagnosticsService>(),
                NullLogger<GuiderRecoveryCoordinator>.Instance);

        /// <summary>§36.10 — the wizard's recommendation endpoint asks for the guide frame size; without a connected
        /// guider that is null (main camera only), never a throw that would fail the whole request.</summary>
        [Test]
        public async System.Threading.Tasks.Task Guide_frame_size_is_null_when_no_guider_is_connected() {
            using var svc = NewService();
            Assert.That(await svc.TryGetGuideFrameSizeAsync(CancellationToken.None), Is.Null);
        }

        [Test]
        public async System.Threading.Tasks.Task GetAsync_returns_null_before_connect() {
            using var svc = NewService();
            Assert.That(await svc.GetAsync(CancellationToken.None), Is.Null);
        }

        [Test]
        public void StartGuidingAsync_when_not_connected_throws_InvalidOperation() {
            using var svc = NewService();
            Assert.Throws<InvalidOperationException>(
                () => { _ = svc.StartGuidingAsync(null, CancellationToken.None); });
        }

        [Test]
        public void StopGuidingAsync_when_not_connected_throws_InvalidOperation() {
            using var svc = NewService();
            Assert.Throws<InvalidOperationException>(
                () => { _ = svc.StopGuidingAsync(null, CancellationToken.None); });
        }

        [Test]
        public void DitherAsync_when_not_connected_throws_InvalidOperation() {
            using var svc = NewService();
            Assert.Throws<InvalidOperationException>(
                () => { _ = svc.DitherAsync(3.0, null, CancellationToken.None); });
        }

        [Test]
        public async System.Threading.Tasks.Task DisconnectAsync_is_an_accepted_no_op_when_not_connected() {
            using var svc = NewService();
            var accepted = await svc.DisconnectAsync("idem-1", CancellationToken.None);
            Assert.That(accepted.OperationType, Is.EqualTo("guider.disconnect"));
            Assert.That(accepted.IdempotencyKey, Is.EqualTo("idem-1"));
        }

        [Test]
        public void ComputeRms_returns_null_for_empty_window() {
            var (total, ra, dec) = GuiderService.ComputeRms(System.Array.Empty<(double, double)>());
            Assert.That(total, Is.Null);
            Assert.That(ra, Is.Null);
            Assert.That(dec, Is.Null);
        }

        [Test]
        public void ComputeRms_is_root_mean_square_over_the_window() {
            // RA errors {3,-3} → rmsRa=3; Dec errors {4,-4} → rmsDec=4; total=sqrt((9+9+16+16)/2)=5.
            var steps = new[] { (3.0, 4.0), (-3.0, -4.0) };
            var (total, ra, dec) = GuiderService.ComputeRms(steps);
            Assert.That(ra!.Value, Is.EqualTo(3.0).Within(1e-9));
            Assert.That(dec!.Value, Is.EqualTo(4.0).Within(1e-9));
            Assert.That(total!.Value, Is.EqualTo(5.0).Within(1e-9));
        }

        [Test]
        public void RmsArcsec_scales_by_pixel_scale_and_never_fakes_a_zero() {
            // A 0.5 px RMS at 1.62 ″/px (a typical guide scope) reads 0.81″.
            Assert.That(GuiderService.RmsArcsec(0.5, 1.62), Is.EqualTo(0.81).Within(1e-9));
            Assert.That(GuiderService.RmsArcsec(null, 1.62), Is.Null, "no pixel RMS → no arcsec");
            Assert.That(GuiderService.RmsArcsec(0.5, 0), Is.Null,
                "PHD2 hasn't reported a scale yet — unknown, never a fake 0 arcsec");
            Assert.That(GuiderService.RmsArcsec(0.5, -1), Is.Null);
        }

        [Test]
        public void Mediator_GetInfo_reports_disconnected_before_connect() {
            using var svc = NewService();
            // GuiderService also serves IGuiderMediator (§63 guider-c); GetInfo is the mediator member.
            Assert.That(svc.GetInfo().Connected, Is.False);
        }

        [Test]
        public async System.Threading.Tasks.Task Mediator_StartGuiding_without_a_connected_guider_leaves_the_camera_holder_alone() {
            // Not connected: no guider to drive, so no setup holder is stopped either.
            using var svc = NewService();
            var stopped = 0;
            await svc.Custody.TakeAsync(CameraUse.LiveView, svc, _ => { stopped++; return System.Threading.Tasks.Task.CompletedTask; }, CancellationToken.None);
            Assert.That(await svc.StartGuiding(false, null!, CancellationToken.None), Is.False);
            Assert.That(stopped, Is.Zero);
        }

        [Test]
        public void The_selected_stars_stats_come_from_the_centroid_under_the_lock_within_the_search_region() {
            var stars = new List<GuiderLiveStarDto> {
                new(100, 100, 11, 500, 2.0),
                new(640.5, 480.2, 42, 12000, 2.1),
                new(645, 486, 30, 9000, 2.4),
            };
            Assert.That(GuiderLiveService.SelectedStarStats(stars, 640.12, 480.46, 15), Is.EqualTo(((double?)42.0, (double?)12000.0)), "nearest within the region");
            Assert.That(GuiderLiveService.SelectedStarStats(stars, 300, 300, 15), Is.EqualTo(((double?)null, (double?)null)), "nothing under the lock");
            Assert.That(GuiderLiveService.SelectedStarStats(stars, 646, 487, 2), Is.EqualTo(((double?)30.0, (double?)9000.0)), "a small region still finds the star it covers");
            Assert.That(GuiderLiveService.SelectedStarStats(new List<GuiderLiveStarDto>(), 640, 480, null), Is.EqualTo(((double?)null, (double?)null)));
        }

        [Test]
        public void Every_guider_phase_has_its_own_state_token() {
            // #1364 item 6 — looping and a selected star used to read "stopped" while the guide camera was
            // busy; a guiding session that settles reads "settling".
            Assert.That(GuiderService.MapGuidingState("Looping"), Is.EqualTo("looping"));
            Assert.That(GuiderService.MapGuidingState("Selected"), Is.EqualTo("star_selected"));
            Assert.That(GuiderService.MapGuidingState("Calibrating"), Is.EqualTo("calibrating"));
            Assert.That(GuiderService.MapGuidingState("Guiding"), Is.EqualTo("guiding"));
            Assert.That(GuiderService.MapGuidingState("Guiding", settling: true), Is.EqualTo("settling"));
            Assert.That(GuiderService.MapGuidingState("Calibrating", settling: true), Is.EqualTo("calibrating"), "settling only qualifies guiding");
            // The Guiding Assistant: PHD2 says Guiding (or Looping/Selected between phases) while nothing is corrected.
            Assert.That(GuiderService.MapGuidingState("Guiding", assistant: true), Is.EqualTo("assistant"));
            Assert.That(GuiderService.MapGuidingState("Guiding", settling: true, assistant: true), Is.EqualTo("assistant"));
            Assert.That(GuiderService.MapGuidingState("Selected", assistant: true), Is.EqualTo("assistant"));
            Assert.That(GuiderService.MapGuidingState("Looping", assistant: true), Is.EqualTo("assistant"));
            Assert.That(GuiderService.MapGuidingState("Calibrating", assistant: true), Is.EqualTo("calibrating"), "a calibration is still a calibration");
            Assert.That(GuiderService.MapGuidingState("Stopped", assistant: true), Is.EqualTo("stopped"), "a stale flag never invents a run");
            Assert.That(GuiderService.MapGuidingState("LostLock"), Is.EqualTo("star_lost"));
            Assert.That(GuiderService.MapGuidingState("Paused"), Is.EqualTo("paused"));
            Assert.That(GuiderService.MapGuidingState("Stopped"), Is.EqualTo("stopped"));
            Assert.That(GuiderService.MapGuidingState(null), Is.EqualTo("stopped"));
        }

        [Test]
        public async System.Threading.Tasks.Task Mediator_guide_ops_are_noop_false_when_not_connected() {
            using var svc = NewService();
            // Unlike the REST StartGuidingAsync (which throws), the mediator path returns false so the
            // sequencer's attempt policy handles a not-connected guider gracefully.
            Assert.That(await svc.StartGuiding(false, null!, CancellationToken.None), Is.False);
            Assert.That(await svc.StopGuiding(CancellationToken.None), Is.False);
            Assert.That(await svc.Dither(CancellationToken.None), Is.False);
        }

        // ── §63.6 guider-e-4b-2: dark-library build dispatch ──

        [Test]
        public void BuildDarkLibraryAsync_when_not_connected_throws_InvalidOperation() {
            using var svc = NewService();
            // A valid request still can't be accepted with no guider connected.
            Assert.Throws<InvalidOperationException>(
                () => { _ = svc.BuildDarkLibraryAsync(new BuildDarkLibraryRequestDto(FrameCount: 5), null, CancellationToken.None); });
        }

        [Test]
        public void BuildDarkLibraryAsync_validates_before_the_connection_check() {
            using var svc = NewService();
            // Validation runs first, so a bad request surfaces as ArgumentException even while disconnected
            // (a 400, not a 409) — the endpoint relies on this ordering.
            Assert.Throws<ArgumentOutOfRangeException>(
                () => { _ = svc.BuildDarkLibraryAsync(new BuildDarkLibraryRequestDto(FrameCount: 0), null, CancellationToken.None); });
            Assert.Throws<ArgumentException>(
                () => { _ = svc.BuildDarkLibraryAsync(new BuildDarkLibraryRequestDto(MinExposureMs: 5000, MaxExposureMs: 1000), null, CancellationToken.None); });
        }

        [Test]
        public async System.Threading.Tasks.Task GetCalibrationFilesStatusAsync_returns_null_before_connect() {
            using var svc = NewService();
            Assert.That(await svc.GetCalibrationFilesStatusAsync(CancellationToken.None), Is.Null);
        }

        // ── §63.17 PR 1: equipment choices + daemon-side Alpaca discovery ──

        [Test]
        public async System.Threading.Tasks.Task GetEquipmentChoicesAsync_returns_null_before_connect() {
            using var svc = NewService();
            // Same disconnected contract as the calibration-status read: null, not an error.
            Assert.That(await svc.GetEquipmentChoicesAsync(CancellationToken.None), Is.Null);
        }

        [Test]
        public void DiscoverAlpacaServersAsync_when_not_connected_throws_InvalidOperation() {
            using var svc = NewService();
            // An explicit user action ARA can't run — 409 at the endpoint, unlike the null-contract choices read.
            Assert.Throws<InvalidOperationException>(
                () => { _ = svc.DiscoverAlpacaServersAsync(new DiscoverAlpacaServersRequestDto(), CancellationToken.None); });
        }

        [Test]
        public void DiscoverAlpacaServersAsync_validates_before_the_connection_check() {
            using var svc = NewService();
            // Validation runs first, so a bad range surfaces as 400 even while disconnected — the endpoint
            // relies on this ordering (same as the calibration builds).
            Assert.Throws<ArgumentOutOfRangeException>(
                () => { _ = svc.DiscoverAlpacaServersAsync(new DiscoverAlpacaServersRequestDto(NumQueries: 0), CancellationToken.None); });
            Assert.Throws<ArgumentOutOfRangeException>(
                () => { _ = svc.DiscoverAlpacaServersAsync(new DiscoverAlpacaServersRequestDto(TimeoutSeconds: 31), CancellationToken.None); });
        }

        [Test]
        public async System.Threading.Tasks.Task RestartGuiderAsync_requests_a_supervisor_restart_even_when_disconnected() {
            // §63.17 — the manual restart is deliberately NOT gated on a connected guider (it's most useful
            // when the daemon is hung), so it must accept and kick the supervisor with nothing connected.
            var supervisor = new Mock<IGuiderProcessSupervisor>();
            using var svc = new GuiderService(new HeadlessProfileService(), NewRecovery(),
                NullLogger<GuiderService>.Instance, supervisor.Object);
            var accepted = await svc.RestartGuiderAsync("idem-r", CancellationToken.None);
            Assert.That(accepted.OperationType, Is.EqualTo("guider.restart"));
            supervisor.Verify(s => s.RequestRestartAsync(It.IsAny<CancellationToken>()), Times.Once);
        }

        [Test]
        public async System.Threading.Tasks.Task RestartGuiderAsync_answers_at_once_and_tells_the_user_when_the_restart_is_refused() {
            // #1185: the app got its 202 and nothing else, though systemd had said no.
            var systemd = new System.Threading.Tasks.TaskCompletionSource<GuiderUnitAnswer>();
            var supervisor = new Mock<IGuiderProcessSupervisor>();
            supervisor.Setup(s => s.RequestRestartAsync(It.IsAny<CancellationToken>())).Returns(systemd.Task);
            var posted = new System.Threading.Tasks.TaskCompletionSource<NotificationDto>(System.Threading.Tasks.TaskCreationOptions.RunContinuationsAsynchronously);
            var notifications = new Mock<INotificationService>();
            notifications.Setup(n => n.CreateAsync(It.IsAny<NotificationDto>(), It.IsAny<CancellationToken>()))
                .Callback<NotificationDto, CancellationToken>((n, _) => posted.SetResult(n))
                .Returns(System.Threading.Tasks.Task.CompletedTask);
            using var svc = new GuiderService(new HeadlessProfileService(), NewRecovery(),
                NullLogger<GuiderService>.Instance, supervisor.Object, notifications: notifications.Object);

            await svc.RestartGuiderAsync("idem-r", CancellationToken.None).WaitAsync(TimeSpan.FromSeconds(10));
            Assert.That(posted.Task.IsCompleted, Is.False, "systemd has not answered yet");

            systemd.SetResult(new GuiderUnitAnswer(GuiderUnitRefusal.NotAllowed, "Access denied"));
            var notice = await posted.Task.WaitAsync(TimeSpan.FromSeconds(10));
            Assert.Multiple(() => {
                Assert.That(notice.Title, Is.EqualTo("Guider not restarted"));
                Assert.That(notice.Message, Is.EqualTo("Ara was not allowed to restart the guider. Restart the rig's computer instead."));
                Assert.That(notice.Severity, Is.EqualTo(NotificationSeverity.Warning));
                Assert.That(notice.RelatedEntityId, Is.Null, "under guider.link it would take the place of an open guider alarm");
            });
        }

        [Test]
        public async System.Threading.Tasks.Task RestartGuiderAsync_gives_the_reason_when_the_restart_failed() {
            // The guider package is only recommended, so a rig can be without it: restarting the computer does not help.
            var supervisor = new Mock<IGuiderProcessSupervisor>();
            supervisor.Setup(s => s.RequestRestartAsync(It.IsAny<CancellationToken>()))
                .ReturnsAsync(new GuiderUnitAnswer(GuiderUnitRefusal.Failed, "Failed to restart openastro-guider.service: Unit openastro-guider.service not found."));
            var notifications = new Mock<INotificationService>();
            using var svc = new GuiderService(new HeadlessProfileService(), NewRecovery(),
                NullLogger<GuiderService>.Instance, supervisor.Object, notifications: notifications.Object);

            await svc.RestartGuiderAsync(null, CancellationToken.None);

            notifications.Verify(n => n.CreateAsync(It.Is<NotificationDto>(d => d.Title == "Guider not restarted"
                && d.Message == "Ara could not restart the guider. systemd said: Failed to restart openastro-guider.service: Unit openastro-guider.service not found."),
                It.IsAny<CancellationToken>()), Times.Once);
        }

        [Test]
        public async System.Threading.Tasks.Task RestartGuiderAsync_says_nothing_when_the_restart_is_not_refused() {
            var notifications = new Mock<INotificationService>();
            using var svc = new GuiderService(new HeadlessProfileService(), NewRecovery(),
                NullLogger<GuiderService>.Instance, Mock.Of<IGuiderProcessSupervisor>(), notifications: notifications.Object);
            await svc.RestartGuiderAsync(null, CancellationToken.None);
            notifications.VerifyNoOtherCalls();
        }

        [Test]
        public void DeleteCalibrationFilesAsync_when_not_connected_throws_InvalidOperation() {
            using var svc = NewService();
            Assert.Throws<InvalidOperationException>(
                () => { _ = svc.DeleteCalibrationFilesAsync(true, true, CancellationToken.None); });
        }

        // ── §63.17: dark-library invalidation decision (pure) ──

        [Test]
        public void GuideCameraChanged_needs_a_baseline_and_a_real_difference() {
            // No baseline (first push this session) → never invalidate.
            Assert.That(GuiderService.GuideCameraChanged(null, null, "Cam A", ""), Is.False);
            // Same selection re-pushed → no invalidation.
            Assert.That(GuiderService.GuideCameraChanged("Cam A", "", "Cam A", ""), Is.False);
            // Camera or camera-id changed → invalidate.
            Assert.That(GuiderService.GuideCameraChanged("Cam A", "", "Cam B", ""), Is.True);
            Assert.That(GuiderService.GuideCameraChanged("Cam A", "id-1", "Cam A", "id-2"), Is.True);
            // Clearing the selection to unset ("") is not a change — nothing new was pushed.
            Assert.That(GuiderService.GuideCameraChanged("Cam A", "", "", ""), Is.False);
        }

        [Test]
        public void PushGuiderProfileAsync_when_not_connected_throws_InvalidOperation() {
            using var svc = NewService();
            // §63.17 — a push ARA can't run is a 409 at the endpoint, not a silent no-op.
            Assert.Throws<InvalidOperationException>(
                () => { _ = svc.PushGuiderProfileAsync(null, CancellationToken.None); });
        }

        // ── §63.6 guider-e-4c-b-2: defect-map build dispatch (mirrors the dark-library dispatch) ──

        [Test]
        public void BuildDefectMapDarksAsync_when_not_connected_throws_InvalidOperation() {
            using var svc = NewService();
            Assert.Throws<InvalidOperationException>(
                () => { _ = svc.BuildDefectMapDarksAsync(new BuildDefectMapDarksRequestDto(), null, CancellationToken.None); });
        }

        [Test]
        public void SetDarkLibraryEnabledAsync_when_not_connected_throws_InvalidOperation() {
            using var svc = NewService();
            Assert.Throws<InvalidOperationException>(
                () => { _ = svc.SetDarkLibraryEnabledAsync(true, CancellationToken.None); });
        }

        [Test]
        public void SetDefectMapEnabledAsync_when_not_connected_throws_InvalidOperation() {
            using var svc = NewService();
            Assert.Throws<InvalidOperationException>(
                () => { _ = svc.SetDefectMapEnabledAsync(false, CancellationToken.None); });
        }

        [Test]
        public void BuildDefectMapDarksAsync_validates_before_the_connection_check() {
            using var svc = NewService();
            Assert.Throws<ArgumentOutOfRangeException>(
                () => { _ = svc.BuildDefectMapDarksAsync(new BuildDefectMapDarksRequestDto(FrameCount: 0), null, CancellationToken.None); });
            Assert.Throws<ArgumentOutOfRangeException>(
                () => { _ = svc.BuildDefectMapDarksAsync(new BuildDefectMapDarksRequestDto(ExposureMs: 0), null, CancellationToken.None); });
        }

        // The concurrent-build gate sits behind RequireConnectedGuider (needs a live daemon), so its decision is
        // factored into a pure helper that's tested here directly — the 409 / idempotent-202 / start branches.
        private const string DarkOp = "guider.dark_library.build";
        private const string DefectOp = "guider.defect_map.build";

        [Test]
        public void ResolveBuildAdmission_starts_when_no_build_in_flight() {
            Assert.That(GuiderService.ResolveBuildAdmission(false, inFlightKey: "k1", inFlightOp: DarkOp, requestKey: "k2", requestOp: DefectOp),
                Is.EqualTo(GuiderService.BuildAdmission.Start));
        }

        [Test]
        public void ResolveBuildAdmission_idempotent_accepts_same_non_null_key_and_same_op() {
            Assert.That(GuiderService.ResolveBuildAdmission(true, inFlightKey: "k1", inFlightOp: DarkOp, requestKey: "k1", requestOp: DarkOp),
                Is.EqualTo(GuiderService.BuildAdmission.IdempotentAccept));
        }

        [Test]
        public void ResolveBuildAdmission_rejects_different_key_keyless_or_cross_op_concurrent_build() {
            Assert.That(GuiderService.ResolveBuildAdmission(true, inFlightKey: "k1", inFlightOp: DarkOp, requestKey: "k2", requestOp: DarkOp),
                Is.EqualTo(GuiderService.BuildAdmission.Reject));
            // A null request key must never collapse onto an in-flight null key as "idempotent".
            Assert.That(GuiderService.ResolveBuildAdmission(true, inFlightKey: null, inFlightOp: DarkOp, requestKey: null, requestOp: DarkOp),
                Is.EqualTo(GuiderService.BuildAdmission.Reject));
            // Same key but a DIFFERENT op must reject — else the caller gets a 202 for an op whose WS events
            // (the in-flight op's) never fire for it, and it waits forever.
            Assert.That(GuiderService.ResolveBuildAdmission(true, inFlightKey: "k1", inFlightOp: DarkOp, requestKey: "k1", requestOp: DefectOp),
                Is.EqualTo(GuiderService.BuildAdmission.Reject));
        }

        [Test]
        public void Ops_after_Dispose_throw_ObjectDisposed() {
            var svc = NewService();
            svc.Dispose();
            Assert.Throws<ObjectDisposedException>(
                () => { _ = svc.GetAsync(CancellationToken.None); });
            Assert.Throws<ObjectDisposedException>(
                () => { _ = svc.ConnectAsync(new GuiderConnectRequestDto(), null, CancellationToken.None); });
        }
    }
}
