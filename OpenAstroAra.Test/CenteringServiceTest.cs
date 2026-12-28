#region "copyright"

/*
    Copyright (c) 2026 Open Astro and the OpenAstro Ara contributors

    This file is part of OpenAstro Ara (forked from N.I.N.A.).

    This Source Code Form is subject to the terms of the Mozilla Public
    License, v. 2.0. If a copy of the MPL was not distributed with this
    file, You can obtain one at http://mozilla.org/MPL/2.0/.
*/

#endregion "copyright"

using Moq;
using NUnit.Framework;
using OpenAstroAra.Astrometry;
using OpenAstroAra.Core.Model;
using OpenAstroAra.Equipment.Interfaces;
using OpenAstroAra.Equipment.Interfaces.Mediator;
using OpenAstroAra.Equipment.Model;
using OpenAstroAra.PlateSolving;
using OpenAstroAra.PlateSolving.Interfaces;
using OpenAstroAra.Profile.Interfaces;
using OpenAstroAra.Sequencer.Connections;
using OpenAstroAra.Sequencer.SequenceItem.Platesolving;
using OpenAstroAra.Server.Contracts;
using OpenAstroAra.Server.Services;
using System;
using System.Collections.Generic;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Test {

    /// <summary>
    /// §28 — <see cref="CenteringService"/>. Verifies it assembles the <see cref="CenterSolveParameter"/> +
    /// capture sequence from the active profile and delegates to the factory-built centering solver (no real
    /// equipment or solver touched).
    /// </summary>
    [TestFixture]
    public class CenteringServiceTest {

        private static CenteringService CreateSUT(IProfileService profileService, IPlateSolverFactory factory, IMountMotionControl? mountMotion = null) =>
            new(profileService, factory, Mock.Of<IPlateSolveCamera>(),
                Mock.Of<IPlateSolveMount>(m => m.SlewToCoordinatesAsync(It.IsAny<Coordinates>(), It.IsAny<MoveAsker>(), It.IsAny<CancellationToken>()) == Task.FromResult(true)),
                mountMotion ?? Mock.Of<IMountMotionControl>(),
                Mock.Of<IPlateSolveFilterWheel>(), Mock.Of<IPlateSolveDome>(), Mock.Of<IDomeFollower>());

        [Test]
        public async Task CenterOnTarget_builds_param_from_profile_and_delegates_to_the_centering_solver() {
            var settings = new Mock<IPlateSolveSettings>();
            settings.SetupGet(s => s.ExposureTime).Returns(5);
            settings.SetupGet(s => s.Gain).Returns(120);
            settings.SetupGet(s => s.Binning).Returns((short)1);
            settings.SetupGet(s => s.Threshold).Returns(2.0);
            settings.SetupGet(s => s.SearchRadius).Returns(15);
            settings.SetupGet(s => s.Regions).Returns(2);
            settings.SetupGet(s => s.DownSampleFactor).Returns(2);
            settings.SetupGet(s => s.MaxObjects).Returns(500);
            settings.SetupGet(s => s.SolveTimeoutSeconds).Returns(45);
            settings.SetupGet(s => s.NumberOfAttempts).Returns(3);
            settings.SetupGet(s => s.ReattemptDelay).Returns(1.0);

            var profileService = new Mock<IProfileService>();
            profileService.SetupGet(p => p.ActiveProfile.PlateSolveSettings).Returns(settings.Object);
            profileService.SetupGet(p => p.ActiveProfile.TelescopeSettings.FocalLength).Returns(800);
            profileService.SetupGet(p => p.ActiveProfile.CameraSettings.PixelSize).Returns(3.8);

            var expected = new PlateSolveResult { Success = true };
            CenterSolveParameter? captured = null;
            CaptureSequence? capturedSeq = null;
            var centeringSolver = new Mock<ICenteringSolver>();
            centeringSolver
                .Setup(s => s.Center(It.IsAny<CaptureSequence>(), It.IsAny<CenterSolveParameter>(),
                    It.IsAny<IProgress<PlateSolveProgress>>(), It.IsAny<IProgress<ApplicationStatus>>(), It.IsAny<CancellationToken>()))
                .Callback<CaptureSequence, CenterSolveParameter, IProgress<PlateSolveProgress>?, IProgress<ApplicationStatus>?, CancellationToken>(
                    (seq, p, _, _, _) => { capturedSeq = seq; captured = p; })
                .ReturnsAsync(expected);

            var factory = new Mock<IPlateSolverFactory>();
            factory.Setup(f => f.GetPlateSolver(It.IsAny<IPlateSolveSettings>())).Returns(Mock.Of<IPlateSolver>());
            factory.Setup(f => f.GetBlindSolver(It.IsAny<IPlateSolveSettings>())).Returns(Mock.Of<IPlateSolver>());
            factory.Setup(f => f.GetCenteringSolver(It.IsAny<IPlateSolver>(), It.IsAny<IPlateSolver>(),
                    It.IsAny<IPlateSolveCamera>(), It.IsAny<IPlateSolveMount>(), It.IsAny<IPlateSolveFilterWheel>(),
                    It.IsAny<IPlateSolveDome>(), It.IsAny<IDomeFollower>()))
                .Returns(centeringSolver.Object);

            using var sut = CreateSUT(profileService.Object, factory.Object);
            var target = new Coordinates(Angle.ByHours(5), Angle.ByDegree(20), Epoch.J2000);

            var result = await sut.CenterOnTarget(target, null, null, CancellationToken.None);

            Assert.That(result, Is.SameAs(expected));
            Assert.That(captured, Is.Not.Null);
            Assert.That(captured!.FocalLength, Is.EqualTo(800));
            Assert.That(captured.PixelSize, Is.EqualTo(3.8));
            Assert.That(captured.Threshold, Is.EqualTo(2.0));
            Assert.That(captured.Attempts, Is.EqualTo(3));
            Assert.That(captured.ReattemptDelay, Is.EqualTo(TimeSpan.FromMinutes(1))); // ReattemptDelay is minutes
            Assert.That(captured.Regions, Is.EqualTo(2));
            Assert.That(captured.DownSampleFactor, Is.EqualTo(2));
            Assert.That(captured.MaxObjects, Is.EqualTo(500));
            Assert.That(captured.Timeout, Is.EqualTo(TimeSpan.FromSeconds(45))); // #1136 — the profile's timeout reaches the solver
            Assert.That(captured.Coordinates!.RA, Is.EqualTo(5).Within(1e-6)); // target threaded through
            // The solve exposure is built from the profile too.
            Assert.That(capturedSeq, Is.Not.Null);
            Assert.That(capturedSeq!.ExposureTime, Is.EqualTo(5));
            Assert.That(capturedSeq.Gain, Is.EqualTo(120));
            Assert.That(capturedSeq.Binning.X, Is.EqualTo(1));
        }

        // A centre over mocked equipment: the settings start from a usable profile, configure() changes them,
        // and Seen() is the CenterSolveParameter the centering solver was handed.
        private static (CenteringService Sut, Func<CenterSolveParameter?> Seen) CentreWith(Action<Mock<IPlateSolveSettings>> configure,
                IMountMotionControl? mountMotion = null) {
            var settings = new Mock<IPlateSolveSettings>();
            settings.SetupGet(s => s.ExposureTime).Returns(5);
            settings.SetupGet(s => s.Binning).Returns((short)1);
            settings.SetupGet(s => s.Threshold).Returns(1.0);
            settings.SetupGet(s => s.SolveTimeoutSeconds).Returns(45);
            settings.SetupGet(s => s.NumberOfAttempts).Returns(3);
            settings.SetupGet(s => s.BlindFailoverEnabled).Returns(true);
            configure(settings);
            var profileService = new Mock<IProfileService>();
            profileService.SetupGet(p => p.ActiveProfile.PlateSolveSettings).Returns(settings.Object);
            profileService.SetupGet(p => p.ActiveProfile.TelescopeSettings.FocalLength).Returns(800);
            profileService.SetupGet(p => p.ActiveProfile.CameraSettings.PixelSize).Returns(3.8);
            CenterSolveParameter? seen = null;
            var centeringSolver = new Mock<ICenteringSolver>();
            centeringSolver
                .Setup(s => s.Center(It.IsAny<CaptureSequence>(), It.IsAny<CenterSolveParameter>(),
                    It.IsAny<IProgress<PlateSolveProgress>>(), It.IsAny<IProgress<ApplicationStatus>>(), It.IsAny<CancellationToken>()))
                .Callback<CaptureSequence, CenterSolveParameter, IProgress<PlateSolveProgress>?, IProgress<ApplicationStatus>?, CancellationToken>(
                    (_, p, _, _, _) => seen = p)
                .ReturnsAsync(new PlateSolveResult { Success = true });
            var factory = new Mock<IPlateSolverFactory>();
            factory.Setup(f => f.GetPlateSolver(It.IsAny<IPlateSolveSettings>())).Returns(Mock.Of<IPlateSolver>());
            factory.Setup(f => f.GetBlindSolver(It.IsAny<IPlateSolveSettings>())).Returns(Mock.Of<IPlateSolver>());
            factory.Setup(f => f.GetCenteringSolver(It.IsAny<IPlateSolver>(), It.IsAny<IPlateSolver>(),
                    It.IsAny<IPlateSolveCamera>(), It.IsAny<IPlateSolveMount>(), It.IsAny<IPlateSolveFilterWheel>(),
                    It.IsAny<IPlateSolveDome>(), It.IsAny<IDomeFollower>()))
                .Returns(centeringSolver.Object);
            return (CreateSUT(profileService.Object, factory.Object, mountMotion), () => seen);
        }

        // #2067 — a stop while a picture is taken or solved, the mount standing still, holds the re-slew that follows it.
        [Test]
        public async Task A_stop_of_the_mount_since_the_centre_began_holds_its_next_re_slew([Values] bool forAPlan, [Values] bool byPerson) {
            var mount = new Mock<IMountMotionControl>();
            var stops = 3L; // from earlier: they hold nothing
            mount.SetupGet(m => m.AbortEpoch).Returns(() => stops);
            mount.Setup(m => m.AbortReasonsSince(3)).Returns([byPerson ? MountStopReasons.UserRequest : MountStopReasons.Park]);
            var (sut, seen) = CentreWith(_ => { }, mount.Object);
            using var _ = sut;

            if (forAPlan) {
                await sut.CenterAsync(Target, new Progress<ApplicationStatus>(), CancellationToken.None);
            } else {
                await sut.CenterOnTarget(Target, null, null, CancellationToken.None);
            }

            var beforeSlew = seen()!.BeforeSlew!;
            Assert.That(() => beforeSlew(), Throws.Nothing);
            stops++;
            Assert.That(() => beforeSlew(), Throws.InstanceOf<MountStoppedException>().With.Property(nameof(MountStoppedException.ByPerson)).EqualTo(byPerson));
        }

        [Test]
        public async Task CenterOnTarget_honours_the_blind_fallback_switch() {
            // #1589 — the parameter defaults to blind fallback ON; with the user's switch off, centering must
            // not fall back to slow whole-sky solves on a cloudy frame.
            var (sut, seen) = CentreWith(s => s.SetupGet(x => x.BlindFailoverEnabled).Returns(false));
            using var _ = sut;

            await sut.CenterOnTarget(Target, null, null, CancellationToken.None);

            Assert.That(seen()!.BlindFailoverEnabled, Is.False);
        }

        [Test]
        public async Task CenterOnTarget_options_reach_the_solver_parameter() {
            // #1589 — the post-flip recenter asks for 5 tries and a 2° bound, whatever the profile says.
            var (sut, seen) = CentreWith(s => s.SetupGet(x => x.NumberOfAttempts).Returns(3));
            using var _ = sut;

            await sut.CenterOnTarget(Target, new CenterOptions(Attempts: 5, MaxSolveOffsetDeg: 2.0), null, null, CancellationToken.None);

            Assert.That(seen()!.Attempts, Is.EqualTo(5));
            Assert.That(seen()!.MaxSolveOffsetDeg, Is.EqualTo(2.0));
        }

        [Test]
        public async Task CenterOnTarget_throws_on_a_null_target() {
            using var sut = CreateSUT(new Mock<IProfileService>().Object, new Mock<IPlateSolverFactory>().Object);
            await Assert.ThrowsAsync<ArgumentNullException>(
                () => sut.CenterOnTarget(null!, null, null, CancellationToken.None));
        }

        [Test]
        public async Task CenterOnTarget_throws_when_no_active_profile_is_loaded() {
            var profileService = new Mock<IProfileService>();
            profileService.SetupGet(p => p.ActiveProfile).Returns((IProfile)null!);
            using var sut = CreateSUT(profileService.Object, new Mock<IPlateSolverFactory>().Object);
            var target = new Coordinates(Angle.ByHours(5), Angle.ByDegree(20), Epoch.J2000);
            await Assert.ThrowsAsync<PlateSolverConfigurationException>(
                () => sut.CenterOnTarget(target, null, null, CancellationToken.None));
        }

        [Test]
        [TestCase(0.0, 3.8)]          // focal length zero
        [TestCase(double.NaN, 3.8)]   // focal length NaN (default)
        [TestCase(800.0, 0.0)]        // pixel size zero
        [TestCase(800.0, double.NaN)] // pixel size NaN
        public async Task CenterOnTarget_throws_when_focal_length_or_pixel_size_is_unconfigured(double focalLength, double pixelSize) {
            var profileService = new Mock<IProfileService>();
            profileService.SetupGet(p => p.ActiveProfile.PlateSolveSettings).Returns(new Mock<IPlateSolveSettings>().Object);
            profileService.SetupGet(p => p.ActiveProfile.TelescopeSettings.FocalLength).Returns(focalLength);
            profileService.SetupGet(p => p.ActiveProfile.CameraSettings.PixelSize).Returns(pixelSize);
            using var sut = CreateSUT(profileService.Object, new Mock<IPlateSolverFactory>().Object);
            var target = new Coordinates(Angle.ByHours(5), Angle.ByDegree(20), Epoch.J2000);
            await Assert.ThrowsAsync<PlateSolverConfigurationException>(
                () => sut.CenterOnTarget(target, null, null, CancellationToken.None));
        }

        // ─── §38 CenterAndRotateAsync — the rotate-then-centre executor path ───

        private static readonly Coordinates Target = new(Angle.ByHours(5), Angle.ByDegree(20), Epoch.J2000);
        private static readonly IProgress<ApplicationStatus> NoProgress = new Progress<ApplicationStatus>();
        private static readonly string[] SlewRotateCentre = { "slew", "rotation solve", "rotation solve", "centre" };
        private static readonly string[] SlewCentre = { "slew", "centre" };

        private sealed class RotateHarness {
            public Mock<IProfileService> ProfileService { get; } = new();
            public Mock<IPlateSolverFactory> Factory { get; } = new();
            public Mock<ICaptureSolver> CaptureSolver { get; } = new();
            public Mock<ICenteringSolver> CenteringSolver { get; } = new();
            public Mock<IRotatorPort> Rotator { get; } = new();
            public Mock<IPlateSolveMount> Telescope { get; } = new();
            public List<string> Calls { get; } = new();

            // solvedAngles yields each rotation solve's PositionAngle in turn (the last repeats).
            public RotateHarness(double rotationTolerance, params double[] solvedAngles) {
                var settings = new Mock<IPlateSolveSettings>();
                settings.SetupGet(s => s.ExposureTime).Returns(5);
                settings.SetupGet(s => s.Binning).Returns((short)1);
                settings.SetupGet(s => s.NumberOfAttempts).Returns(1); // deliberately low — must NOT bound rotation moves
                settings.SetupGet(s => s.RotationTolerance).Returns(rotationTolerance);
                settings.SetupGet(s => s.SolveTimeoutSeconds).Returns(45);
                ProfileService.SetupGet(p => p.ActiveProfile.PlateSolveSettings).Returns(settings.Object);
                ProfileService.SetupGet(p => p.ActiveProfile.TelescopeSettings.FocalLength).Returns(800);
                ProfileService.SetupGet(p => p.ActiveProfile.CameraSettings.PixelSize).Returns(3.8);

                Telescope.Setup(t => t.SlewToCoordinatesAsync(It.IsAny<Coordinates>(), It.IsAny<MoveAsker>(), It.IsAny<CancellationToken>()))
                    .Callback(() => Calls.Add("slew"))
                    .ReturnsAsync(true);

                var call = 0;
                CaptureSolver
                    .Setup(s => s.Solve(It.IsAny<CaptureSequence>(), It.IsAny<CaptureSolverParameter>(),
                        It.IsAny<IProgress<PlateSolveProgress>>(), It.IsAny<IProgress<ApplicationStatus>>(), It.IsAny<CancellationToken>()))
                    .Callback(() => Calls.Add("rotation solve"))
                    .ReturnsAsync(() => new PlateSolveResult {
                        Success = true,
                        PositionAngle = solvedAngles[Math.Min(call++, solvedAngles.Length - 1)],
                    });
                CenteringSolver
                    .Setup(s => s.Center(It.IsAny<CaptureSequence>(), It.IsAny<CenterSolveParameter>(),
                        It.IsAny<IProgress<PlateSolveProgress>>(), It.IsAny<IProgress<ApplicationStatus>>(), It.IsAny<CancellationToken>()))
                    .Callback(() => Calls.Add("centre"))
                    .ReturnsAsync(new PlateSolveResult { Success = true });

                Factory.Setup(f => f.GetPlateSolver(It.IsAny<IPlateSolveSettings>())).Returns(Mock.Of<IPlateSolver>());
                Factory.Setup(f => f.GetBlindSolver(It.IsAny<IPlateSolveSettings>())).Returns(Mock.Of<IPlateSolver>());
                Factory.Setup(f => f.GetCaptureSolver(It.IsAny<IPlateSolver>(), It.IsAny<IPlateSolver>(),
                        It.IsAny<IPlateSolveCamera>(), It.IsAny<IPlateSolveFilterWheel>()))
                    .Returns(CaptureSolver.Object);
                Factory.Setup(f => f.GetCenteringSolver(It.IsAny<IPlateSolver>(), It.IsAny<IPlateSolver>(),
                        It.IsAny<IPlateSolveCamera>(), It.IsAny<IPlateSolveMount>(), It.IsAny<IPlateSolveFilterWheel>(),
                        It.IsAny<IPlateSolveDome>(), It.IsAny<IDomeFollower>()))
                    .Returns(CenteringSolver.Object);
            }

            public CenteringService CreateSUT(IProfileStore? profileStore = null, IRotatorPort? rotator = null) =>
                new(ProfileService.Object, Factory.Object, Mock.Of<IPlateSolveCamera>(), Telescope.Object, Mock.Of<IMountMotionControl>(),
                    Mock.Of<IPlateSolveFilterWheel>(), Mock.Of<IPlateSolveDome>(), Mock.Of<IDomeFollower>(), rotator ?? Rotator.Object,
                    profileStore: profileStore);
        }

        [Test]
        public async Task CenterAndRotate_rotation_solve_uses_the_store_optics_when_the_legacy_focal_length_is_unset() {
            // Rig night 2026-10-17: Options → Optics said 448 mm but the legacy profile's focal
            // length was NaN, and every Center and Rotate failed "focal length (NaN)".
            var h = new RotateHarness(rotationTolerance: 0.5, solvedAngles: 0.0);
            h.ProfileService.SetupGet(p => p.ActiveProfile.TelescopeSettings.FocalLength).Returns(double.NaN);
            var store = new Mock<IProfileStore>();
            store.Setup(s => s.GetPlateSolveSettings()).Returns(ProfileSnapshotNormalizer.Defaults.PlateSolve);
            store.Setup(s => s.GetOpticsSettings()).Returns(new OpticsSettingsDto(448, 0.8, 6248, 4176, 3.76));
            CaptureSolverParameter? seen = null;
            h.CaptureSolver
                .Setup(s => s.Solve(It.IsAny<CaptureSequence>(), It.IsAny<CaptureSolverParameter>(),
                    It.IsAny<IProgress<PlateSolveProgress>>(), It.IsAny<IProgress<ApplicationStatus>>(), It.IsAny<CancellationToken>()))
                .Callback<CaptureSequence, CaptureSolverParameter, IProgress<PlateSolveProgress>?, IProgress<ApplicationStatus>?, CancellationToken>(
                    (_, p, _, _, _) => seen = p)
                .ReturnsAsync(new PlateSolveResult { Success = true, PositionAngle = 0.0 });
            using var sut = h.CreateSUT(store.Object);

            var ok = await sut.CenterAndRotateAsync(Target, 0.0, NoProgress, CancellationToken.None);

            Assert.That(ok.Success, Is.True);
            Assert.That(seen, Is.Not.Null);
            Assert.That(seen!.FocalLength, Is.EqualTo(448 * 0.8).Within(1e-9), "reducer folded in, as for the centre solve");
            Assert.That(seen.PixelSize, Is.EqualTo(3.76));
            Assert.That(seen.Timeout, Is.EqualTo(TimeSpan.FromSeconds(45)), "#1136 — the profile's timeout reaches the rotation solve");
        }

        [Test]
        public async Task CenterAndRotate_rotation_solve_honours_the_blind_fallback_switch() {
            // #1589 — the rotation solve reads the same switch as the centre.
            var h = new RotateHarness(rotationTolerance: 0.5, solvedAngles: 0.0);
            Mock.Get(h.ProfileService.Object.ActiveProfile.PlateSolveSettings)
                .SetupGet(s => s.BlindFailoverEnabled).Returns(false);
            CaptureSolverParameter? seen = null;
            h.CaptureSolver
                .Setup(s => s.Solve(It.IsAny<CaptureSequence>(), It.IsAny<CaptureSolverParameter>(),
                    It.IsAny<IProgress<PlateSolveProgress>>(), It.IsAny<IProgress<ApplicationStatus>>(), It.IsAny<CancellationToken>()))
                .Callback<CaptureSequence, CaptureSolverParameter, IProgress<PlateSolveProgress>?, IProgress<ApplicationStatus>?, CancellationToken>(
                    (_, p, _, _, _) => seen = p)
                .ReturnsAsync(new PlateSolveResult { Success = true, PositionAngle = 0.0 });
            using var sut = h.CreateSUT();

            await sut.CenterAndRotateAsync(Target, 0.0, NoProgress, CancellationToken.None);

            Assert.That(seen!.BlindFailoverEnabled, Is.False);
        }

        [Test]
        public async Task CenterAndRotate_slews_to_the_target_before_the_first_solve() {
            // Rig night 2026-10-17: the rotation solve ran at the pole after unpark and the mount
            // never left it. The slew must come first, to the plan's own coordinates.
            var h = new RotateHarness(rotationTolerance: 0.5, 350.0, 10.0);
            Coordinates? slewedTo = null;
            h.Telescope.Setup(t => t.SlewToCoordinatesAsync(It.IsAny<Coordinates>(), It.IsAny<MoveAsker>(), It.IsAny<CancellationToken>()))
                .Callback<Coordinates, MoveAsker, CancellationToken>((c, _, _) => { slewedTo = c; h.Calls.Add("slew"); })
                .ReturnsAsync(true);
            using var sut = h.CreateSUT();

            var ok = await sut.CenterAndRotateAsync(Target, 10.0, NoProgress, CancellationToken.None);

            Assert.That(ok.Success, Is.True);
            Assert.That(h.Calls, Is.EqualTo(SlewRotateCentre));
            Assert.That(slewedTo, Is.SameAs(Target));
        }

        [Test]
        public async Task CenterAndRotate_fails_without_solving_when_the_slew_fails() {
            var h = new RotateHarness(rotationTolerance: 0.5, solvedAngles: 0.0);
            h.Telescope.Setup(t => t.SlewToCoordinatesAsync(It.IsAny<Coordinates>(), It.IsAny<MoveAsker>(), It.IsAny<CancellationToken>()))
                .ReturnsAsync(false);
            using var sut = h.CreateSUT();

            var ok = await sut.CenterAndRotateAsync(Target, 0.0, NoProgress, CancellationToken.None);

            Assert.That(ok, Is.EqualTo(CenteringResult.Failed(CenteringStep.Slew)));
            Assert.That(h.Calls, Is.Empty, "no solve, rotation or centre off target");
            h.Rotator.VerifyNoOtherCalls();
        }

        [Test]
        public async Task Center_slews_to_the_target_before_centering() {
            var h = new RotateHarness(rotationTolerance: 0.5, solvedAngles: 0.0);
            using var sut = h.CreateSUT();

            var ok = await sut.CenterAsync(Target, NoProgress, CancellationToken.None);

            Assert.That(ok.Success, Is.True);
            Assert.That(h.Calls, Is.EqualTo(SlewCentre));
        }

        [Test]
        public async Task A_centering_that_worked_says_how_the_camera_stands() {
            // #2344 — the plan compares it with its own angle, so no second picture is needed.
            var h = new RotateHarness(rotationTolerance: 1.5, solvedAngles: 0.0);
            h.CenteringSolver
                .Setup(s => s.Center(It.IsAny<CaptureSequence>(), It.IsAny<CenterSolveParameter>(),
                    It.IsAny<IProgress<PlateSolveProgress>>(), It.IsAny<IProgress<ApplicationStatus>>(), It.IsAny<CancellationToken>()))
                .ReturnsAsync(new PlateSolveResult { Success = true, PositionAngle = 211.4 });
            using var sut = h.CreateSUT();

            var centred = await sut.CenterAsync(Target, NoProgress, CancellationToken.None);

            Assert.That(centred.Camera, Is.EqualTo(new OpenAstroAra.Sequencer.Utility.CameraAngle(211.4, 1.5)), "as solved, with the profile's rotation tolerance");
        }

        [Test]
        public async Task Center_fails_without_solving_when_the_slew_fails() {
            var h = new RotateHarness(rotationTolerance: 0.5, solvedAngles: 0.0);
            h.Telescope.Setup(t => t.SlewToCoordinatesAsync(It.IsAny<Coordinates>(), It.IsAny<MoveAsker>(), It.IsAny<CancellationToken>()))
                .ReturnsAsync(false);
            using var sut = h.CreateSUT();

            var ok = await sut.CenterAsync(Target, NoProgress, CancellationToken.None);

            Assert.That(ok, Is.EqualTo(CenteringResult.Failed(CenteringStep.Slew)));
            Assert.That(h.Calls, Is.Empty);
        }

        [Test]
        public async Task CenterAndRotate_already_at_angle_syncs_but_never_moves_then_centres() {
            var h = new RotateHarness(rotationTolerance: 0.5, solvedAngles: 137.6);
            using var sut = h.CreateSUT();

            var ok = await sut.CenterAndRotateAsync(Target, 137.5, NoProgress, CancellationToken.None);

            Assert.That(ok.Success, Is.True);
            h.Rotator.Verify(r => r.SyncSkyAsync(137.6f, It.IsAny<CancellationToken>()), Times.Once, "the solved angle feeds the rotator's sky frame");
            h.Rotator.Verify(r => r.TurnToFramingAsync(It.IsAny<float>(), It.IsAny<CancellationToken>()), Times.Never);
            h.CenteringSolver.Verify(s => s.Center(It.IsAny<CaptureSequence>(), It.IsAny<CenterSolveParameter>(),
                It.IsAny<IProgress<PlateSolveProgress>>(), It.IsAny<IProgress<ApplicationStatus>>(), It.IsAny<CancellationToken>()),
                Times.Once, "the centre half still runs");
        }

        [Test]
        public async Task CenterAndRotate_moves_by_the_folded_delta_and_verifies_before_centering() {
            // Solved 350°, target 10° → the short way across zero is +20°, not -340°.
            var h = new RotateHarness(rotationTolerance: 0.5, 350.0, 10.0);
            using var sut = h.CreateSUT();

            var ok = await sut.CenterAndRotateAsync(Target, 10.0, NoProgress, CancellationToken.None);

            Assert.That(ok.Success, Is.True);
            h.Rotator.Verify(r => r.TurnToFramingAsync(It.Is<float>(d => Math.Abs(d - 20f) < 1e-3), It.IsAny<CancellationToken>()),
                Times.Once);
            h.CaptureSolver.Verify(s => s.Solve(It.IsAny<CaptureSequence>(), It.IsAny<CaptureSolverParameter>(),
                It.IsAny<IProgress<PlateSolveProgress>>(), It.IsAny<IProgress<ApplicationStatus>>(), It.IsAny<CancellationToken>()),
                Times.Exactly(2), "the move is verified by a fresh solve before centering");
        }

        // A connected rotator at mechanical 0 whose profile allows these angles, asked to turn the camera by +80.
        private static async Task<(RotatorService Service, SimRotatorDevice Device)> LimitedRotatorAsync(double min, double max) {
            var device = new SimRotatorDevice(0);
            var store = new InMemoryProfileStore();
            store.PutRigSetup(new RigSetupDto(RotatorMinAngleDeg: min, RotatorMaxAngleDeg: max));
            return (await RotatorLimitsTest.ConnectAsync(device, store), device);
        }

        [Test]
        public async Task CenterAndRotate_turns_to_the_same_framing_that_the_rotator_limits_allow() {
            // +80 is past the limits; the frame turned by 180 (that is -100) is the same framing and is inside them.
            var (rotator, device) = await LimitedRotatorAsync(-120, 60);
            using (device)
            using (rotator) {
                var h = new RotateHarness(rotationTolerance: 0.5, 0.0, 260.0);
                using var sut = h.CreateSUT(rotator: rotator);

                var ok = await sut.CenterAndRotateAsync(Target, 80.0, NoProgress, CancellationToken.None);

                Assert.That(ok.Success, Is.True);
                Assert.That(device.Mechanical, Is.EqualTo(260).Within(0.01));
            }
        }

        [Test]
        public async Task CenterAndRotate_that_the_rotator_limits_do_not_allow_says_so_and_does_not_centre() {
            var (rotator, device) = await LimitedRotatorAsync(-50, 50);
            using (device)
            using (rotator) {
                var h = new RotateHarness(rotationTolerance: 0.5, solvedAngles: 0.0);
                using var sut = h.CreateSUT(rotator: rotator);

                var ex = await Assert.ThrowsAsync<OpenAstroAra.Equipment.Equipment.MyRotator.RotatorRangeException>(
                    () => sut.CenterAndRotateAsync(Target, 80.0, NoProgress, CancellationToken.None));

                Assert.That(ex!.Message, Does.Contain("80°").And.Contain("-50° to 50°"));
                Assert.That(device.Calls, Is.Empty);
                Assert.That(h.Calls, Does.Not.Contain("centre"));
            }
        }

        [Test]
        public async Task CenterAndRotate_that_never_converges_fails_without_centering_bounded_independently_of_solve_retries() {
            // Every solve reads 90° off target; NumberOfAttempts is 1 in the harness — the
            // rotation loop's own bound (10 moves) must apply, not the solve-retry setting.
            var h = new RotateHarness(rotationTolerance: 0.5, solvedAngles: 90.0);
            using var sut = h.CreateSUT();

            var ok = await sut.CenterAndRotateAsync(Target, 0.0, NoProgress, CancellationToken.None);

            Assert.That(ok, Is.EqualTo(CenteringResult.Failed(CenteringStep.Rotate)));
            h.Rotator.Verify(r => r.TurnToFramingAsync(It.IsAny<float>(), It.IsAny<CancellationToken>()), Times.Exactly(10),
                "exactly MaxRotationMoves moves, the last solve verify-only");
            h.CenteringSolver.Verify(s => s.Center(It.IsAny<CaptureSequence>(), It.IsAny<CenterSolveParameter>(),
                It.IsAny<IProgress<PlateSolveProgress>>(), It.IsAny<IProgress<ApplicationStatus>>(), It.IsAny<CancellationToken>()),
                Times.Never, "an un-rotated field must not be centred and reported converged");
        }

        [Test]
        public async Task CenterAndRotate_fails_when_the_rotation_solve_fails() {
            var h = new RotateHarness(rotationTolerance: 0.5, solvedAngles: 0.0);
            h.CaptureSolver
                .Setup(s => s.Solve(It.IsAny<CaptureSequence>(), It.IsAny<CaptureSolverParameter>(),
                    It.IsAny<IProgress<PlateSolveProgress>>(), It.IsAny<IProgress<ApplicationStatus>>(), It.IsAny<CancellationToken>()))
                .ReturnsAsync(new PlateSolveResult { Success = false });
            using var sut = h.CreateSUT();

            var ok = await sut.CenterAndRotateAsync(Target, 0.0, NoProgress, CancellationToken.None);

            Assert.That(ok, Is.EqualTo(CenteringResult.Failed(CenteringStep.Rotate)));
            h.Rotator.Verify(r => r.TurnToFramingAsync(It.IsAny<float>(), It.IsAny<CancellationToken>()), Times.Never,
                "an unverifiable position angle must never drive a move");
        }

        [Test]
        public async Task CenterAndRotate_never_turns_by_an_angle_that_the_solve_did_not_give() {
            var h = new RotateHarness(rotationTolerance: 0.5, solvedAngles: double.NaN);
            using var sut = h.CreateSUT();

            var ok = await sut.CenterAndRotateAsync(Target, 35.0, NoProgress, CancellationToken.None);

            Assert.That(ok, Is.EqualTo(CenteringResult.Failed(CenteringStep.Rotate)));
            h.Rotator.VerifyNoOtherCalls();
            Assert.That(h.Calls, Does.Not.Contain("centre"));
        }

        [Test]
        public async Task CenterAndRotate_reaches_the_angle_with_a_rotator_that_takes_no_sync() {
            var h = new RotateHarness(rotationTolerance: 0.5, 350.0, 10.0);
            h.Rotator.Setup(r => r.SyncSkyAsync(It.IsAny<float>(), It.IsAny<CancellationToken>()))
                .ThrowsAsync(new EquipmentRefusedException(EquipmentRefusalCause.NotSupported, "it has no Sync"));
            using var sut = h.CreateSUT();

            var ok = await sut.CenterAndRotateAsync(Target, 10.0, NoProgress, CancellationToken.None);

            Assert.That(ok.Success, Is.True);
            h.Rotator.Verify(r => r.TurnToFramingAsync(It.Is<float>(d => Math.Abs(d - 20f) < 1e-3), It.IsAny<CancellationToken>()), Times.Once);
        }

        [Test]
        public async Task CenterAndRotate_reports_the_centre_step_when_centring_does_not_converge() {
            var h = new RotateHarness(rotationTolerance: 0.5, solvedAngles: 0.0);
            h.CenteringSolver
                .Setup(s => s.Center(It.IsAny<CaptureSequence>(), It.IsAny<CenterSolveParameter>(),
                    It.IsAny<IProgress<PlateSolveProgress>>(), It.IsAny<IProgress<ApplicationStatus>>(), It.IsAny<CancellationToken>()))
                .ReturnsAsync(new PlateSolveResult { Success = false });
            using var sut = h.CreateSUT();

            var ok = await sut.CenterAndRotateAsync(Target, 0.0, NoProgress, CancellationToken.None);

            Assert.That(ok, Is.EqualTo(CenteringResult.Failed(CenteringStep.Centre)));
        }

        [Test]
        public async Task Center_reports_the_centre_step_when_centring_does_not_converge() {
            var h = new RotateHarness(rotationTolerance: 0.5, solvedAngles: 0.0);
            h.CenteringSolver
                .Setup(s => s.Center(It.IsAny<CaptureSequence>(), It.IsAny<CenterSolveParameter>(),
                    It.IsAny<IProgress<PlateSolveProgress>>(), It.IsAny<IProgress<ApplicationStatus>>(), It.IsAny<CancellationToken>()))
                .ReturnsAsync(new PlateSolveResult { Success = false });
            using var sut = h.CreateSUT();

            var ok = await sut.CenterAsync(Target, NoProgress, CancellationToken.None);

            Assert.That(ok, Is.EqualTo(CenteringResult.Failed(CenteringStep.Centre)));
        }

        [Test]
        public async Task CenterAndRotate_throws_when_no_rotator_is_wired() {
            using var sut = CreateSUT(new Mock<IProfileService>().Object, new Mock<IPlateSolverFactory>().Object);
            await Assert.ThrowsAsync<PlateSolverConfigurationException>(
                () => sut.CenterAndRotateAsync(Target, 0.0, NoProgress, CancellationToken.None));
        }

        // #2142 — Center's stop: the centering under way ends cancelled (its next attempt sends no slew), the call returns
        // once none is under way, and a Center started afterwards runs.
        [Test]
        public async Task StopAsync_ends_the_centering_under_way_and_a_later_one_still_runs() {
            using var center = await RunningCenter.StartAsync();

            await center.Service.StopAsync(CancellationToken.None).WaitAsync(TimeSpan.FromSeconds(10));
            Assert.That(center.Service.IsCentering, Is.False, "the stop returned while a centering was under way");
            await center.ReleaseNextAttemptAsync();
            Assert.That(center.Slewed(), Is.False);

            var later = await center.Service.CenterOnTarget(new Coordinates(Angle.ByHours(5), Angle.ByDegree(20), Epoch.J2000),
                null, null, CancellationToken.None).WaitAsync(TimeSpan.FromSeconds(10));
            Assert.That(later.Success, Is.True, "a Center after the stop is not stopped");
        }

        // #2142 — the meridian flip's recenter runs through the options overload: a stop ladder ends it too.
        [Test]
        public async Task StopAsync_ends_a_centering_started_with_options() {
            using var center = await RunningCenter.StartAsync(new CenterOptions(Attempts: 5, MaxSolveOffsetDeg: 2.0));

            await center.Service.StopAsync(CancellationToken.None).WaitAsync(TimeSpan.FromSeconds(10));
            Assert.That(center.Service.IsCentering, Is.False, "the stop returned while a centering was under way");
            await center.ReleaseNextAttemptAsync();

            Assert.That(center.Slewed(), Is.False, "the stopped recenter sends no slew");
        }

        // The meridian flip must tell a stop ladder's stop (the mount is the ladder's) from a Stop of its own run.
        [TestCase(false)]
        [TestCase(true)]
        public async Task A_centering_ended_by_StopAsync_says_so_and_one_its_caller_cancels_does_not(bool withOptions) {
            var options = withOptions ? new CenterOptions(Attempts: 5, MaxSolveOffsetDeg: 2.0) : null;
            using var stopped = await RunningCenter.StartAsync(options);
            using var caller = new CancellationTokenSource();
            using var cancelled = await RunningCenter.StartAsync(options, caller.Token);

            await stopped.Service.StopAsync(CancellationToken.None).WaitAsync(TimeSpan.FromSeconds(10));
            await caller.CancelAsync();

            await Assert.ThrowsAsync<CenteringStoppedException>(() => stopped.Run.WaitAsync(TimeSpan.FromSeconds(10)));
            var ownCancel = await Assert.CatchAsync<OperationCanceledException>(() => cancelled.Run.WaitAsync(TimeSpan.FromSeconds(10)));
            Assert.That(ownCancel, Is.Not.InstanceOf<CenteringStoppedException>());
        }
    }
}