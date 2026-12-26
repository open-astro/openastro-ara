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
using OpenAstroAra.Image.Interfaces;
using OpenAstroAra.PlateSolving;
using OpenAstroAra.PlateSolving.Interfaces;
using OpenAstroAra.Profile.Interfaces;
using OpenAstroAra.Server.Services;
using System;
using System.IO;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Test {

    /// <summary>§45.4 — the real frame solver hands the capture binning to the plate solver, so a
    /// binned guide-camera frame is searched at its true scale (pixel size × binning).</summary>
    [TestFixture]
    [Category("IO")] // writes a small FITS for the loader
    public class PolarAlignFrameSolverTest {

        private string _dir = null!;

        [SetUp]
        public void SetUp() {
            _dir = Path.Combine(Path.GetTempPath(), "ara-pa-solver-" + Guid.NewGuid().ToString("N"));
            Directory.CreateDirectory(_dir);
        }

        [TearDown]
        public void TearDown() {
            try { Directory.Delete(_dir, recursive: true); } catch (IOException) { }
        }

        private static (PolarAlignFrameSolver Sut, Func<PlateSolveParameter?> Seen) NewSolver() {
            var store = new InMemoryProfileStore();
            store.PutPhd2Settings(store.GetPhd2Settings() with { GuideFocalLength = 200, GuidePixelSize = 3.75 });
            PlateSolveParameter? seen = null;
            var imageSolver = new Mock<IImageSolver>();
            imageSolver.Setup(s => s.Solve(It.IsAny<IImageData>(), It.IsAny<PlateSolveParameter>(),
                    It.IsAny<IProgress<ApplicationStatus>?>(), It.IsAny<CancellationToken>()))
                .Callback<IImageData, PlateSolveParameter, IProgress<ApplicationStatus>?, CancellationToken>((_, p, _, _) => seen = p)
                .ReturnsAsync(new PlateSolveResult { Success = false });
            var factory = new Mock<IPlateSolverFactory>();
            factory.Setup(f => f.GetPlateSolver(It.IsAny<IPlateSolveSettings>())).Returns(Mock.Of<IPlateSolver>());
            factory.Setup(f => f.GetImageSolver(It.IsAny<IPlateSolver>(), It.IsAny<IPlateSolver>())).Returns(imageSolver.Object);
            return (new PolarAlignFrameSolver(new HeadlessProfileService(), store, factory.Object), () => seen);
        }

        private string WriteFrame() {
            var path = Path.Combine(_dir, "live-1.fits");
            using (var fits = OpenAstroAra.Fits.FitsImage.Create(path, 8, 8, OpenAstroAra.Fits.FitsBitDepth.UnsignedShort)) {
                fits.WriteImageData(new ushort[64]);
                fits.Complete();
            }
            return path;
        }

        [TestCase(1)]
        [TestCase(2)]
        [TestCase(3)]
        public async Task The_plate_solver_is_told_the_frames_binning_and_scale(int binning) {
            var (sut, seen) = NewSolver();

            await sut.SolveAsync(WriteFrame(), binning, null, null, CancellationToken.None).ConfigureAwait(false);

            var p = seen();
            Assert.That(p, Is.Not.Null, "the image solver was called");
            Assert.That(p!.Binning, Is.EqualTo(binning));
            Assert.That(p.FocalLength, Is.EqualTo(200), "the guide optics, not the main scope");
            Assert.That(p.PixelSize, Is.EqualTo(3.75 * binning).Within(1e-9),
                "PlateSolveParameter scales the pixel size by the binning — the number the solver's field of view is built from");
        }

        [TestCase("live", true)]
        [TestCase("measurement", false)]
        [TestCase("position check", false)]
        public async Task Only_a_live_photo_that_does_not_solve_stays_out_of_the_messages(string photo, bool quiet) {
            var (sut, seen) = NewSolver();
            var frame = WriteFrame();

            var outcome = photo switch {
                "live" => await sut.SolveLiveAsync(frame, 1, 10, 85, CancellationToken.None).ConfigureAwait(false),
                "measurement" => await sut.SolveAsync(frame, 1, 10, 85, CancellationToken.None).ConfigureAwait(false),
                _ => await sut.SolveAsync(frame, 1, 10, 85, blindFailover: true, CancellationToken.None).ConfigureAwait(false),
            };

            Assert.That(outcome.Success, Is.False, "the caller still learns that it did not solve");
            Assert.That(seen()!.QuietWhenUnsolved, Is.EqualTo(quiet));
            Assert.That(seen()!.DisableNotifications, Is.False, "a solver that gives no answer at all is still shown");
            Assert.That(seen()!.BlindFailoverEnabled, Is.EqualTo(photo == "position check"), "a live photo gets the same fast look");
        }

        [Test]
        public async Task The_measuring_solve_searches_the_scale_and_reports_the_focal_length_it_implies() {
            // #1715: the profile says 375 mm, the guide frame is 6.04292"/px at 3.75 µm: 128 mm.
            var store = new InMemoryProfileStore();
            store.PutPhd2Settings(store.GetPhd2Settings() with { GuideFocalLength = 375, GuidePixelSize = 3.75 });
            PlateSolveParameter? seen = null;
            var imageSolver = new Mock<IImageSolver>();
            imageSolver.Setup(s => s.Solve(It.IsAny<IImageData>(), It.IsAny<PlateSolveParameter>(),
                    It.IsAny<IProgress<ApplicationStatus>?>(), It.IsAny<CancellationToken>()))
                .Callback<IImageData, PlateSolveParameter, IProgress<ApplicationStatus>?, CancellationToken>((_, p, _, _) => seen = p)
                .ReturnsAsync(new PlateSolveResult { Success = true, Pixscale = 6.04292 });
            var factory = new Mock<IPlateSolverFactory>();
            factory.Setup(f => f.GetPlateSolver(It.IsAny<IPlateSolveSettings>())).Returns(Mock.Of<IPlateSolver>());
            factory.Setup(f => f.GetImageSolver(It.IsAny<IPlateSolver>(), It.IsAny<IPlateSolver>())).Returns(imageSolver.Object);
            var sut = new PolarAlignFrameSolver(new HeadlessProfileService(), store, factory.Object);

            var measured = await sut.MeasureFocalLengthAsync(WriteFrame(), 1, 10, 85, CancellationToken.None).ConfigureAwait(false);

            Assert.That(seen!.SearchScale, Is.True, "no scale hint");
            Assert.That(measured, Is.EqualTo(128).Within(0.1));
        }

        // The solver counts the angle from J2000's north. North of date is somewhere else, by about 0.1° at Dec 0 and more
        // toward the pole: the camera's roll must be counted from the north its coordinates are given in.
        [TestCase(30.0, 20.0, 40.0)]
        [TestCase(200.0, 85.0, 310.0)]
        [TestCase(110.0, -60.0, 0.0)]
        public void The_position_angle_of_date_points_at_the_same_star(double raDeg, double decDeg, double angleDeg) {
            var j2000 = new Coordinates(raDeg, decDeg, Epoch.J2000, Coordinates.RAType.Degrees);
            var ofDate = j2000.Transform(Epoch.JNOW);
            // A star two degrees from the photo's middle, along the solver's angle.
            var (starRa, starDec) = PolarAlignGeometry.AlongPositionAngle(raDeg, decDeg, angleDeg, 2.0);
            var star = new Coordinates(starRa, starDec, Epoch.J2000, Coordinates.RAType.Degrees).Transform(Epoch.JNOW);

            var angle = PolarAlignSolveOutcome.PositionAngleOfDate(new PlateSolveResult { Success = true, Coordinates = j2000, PositionAngle = angleDeg }, ofDate);

            var expected = PolarAlignGeometry.PositionAngleDeg(ofDate.RADegrees, ofDate.Dec, star.RADegrees, star.Dec);
            Assert.That(((angle!.Value - expected + 540.0) % 360.0) - 180.0, Is.EqualTo(0.0).Within(0.002));
            Assert.That(Math.Abs(((angle.Value - angleDeg + 540.0) % 360.0) - 180.0), Is.GreaterThan(0.02), "and it is not the solver's number");
            Assert.That(PolarAlignSolveOutcome.PositionAngleOfDate(new PlateSolveResult { Success = true, Coordinates = j2000, PositionAngle = double.NaN }, ofDate), Is.Null);
        }

        // A mirrored photo (a diagonal, or the camera's own row order) must tell the same turn of the camera as a straight one:
        // its angle may start elsewhere, but it must grow the same way.
        [TestCase(false)]
        [TestCase(true)]
        public void The_solvers_angle_grows_with_the_cameras_turn_in_a_straight_and_in_a_mirrored_photo(bool mirrored) {
            // The image's up direction toward a position angle, as a WCS matrix: up = (sin, cos) and right = ±(cos, -sin) in
            // (east, north).
            static double Angle(double upDeg, bool mirrored) {
                var (sin, cos) = Math.SinCos(upDeg * Math.PI / 180.0);
                var right = mirrored ? 1.0 : -1.0;
                const double Scale = 1.0 / 3600.0;
                var wcs = new WorldCoordinateSystem(10.0, 20.0, 100.0, 100.0, right * cos * Scale, sin * Scale, -right * sin * Scale, cos * Scale);
                return 360.0 - (wcs.Rotation - 180.0); // as ASTAPSolver reads it
            }

            foreach (var up in new[] { 5.0, 80.0, 170.0, 200.0, 300.0 }) {
                var turned = Angle(up + 3.0, mirrored) - Angle(up, mirrored);
                Assert.That(((turned + 540.0) % 360.0) - 180.0, Is.EqualTo(3.0).Within(1e-6), $"from {up}°");
            }
        }

        [Test]
        public async Task A_solved_frame_carries_the_plate_solves_position_angle() {
            // #2067 ARA-13 — the field check between frames runs only on solves that carry the angle: one dropped here
            // would switch the pier-flip check off for every real run.
            var store = new InMemoryProfileStore();
            store.PutPhd2Settings(store.GetPhd2Settings() with { GuideFocalLength = 200, GuidePixelSize = 3.75 });
            var imageSolver = new Mock<IImageSolver>();
            imageSolver.Setup(s => s.Solve(It.IsAny<IImageData>(), It.IsAny<PlateSolveParameter>(),
                    It.IsAny<IProgress<ApplicationStatus>?>(), It.IsAny<CancellationToken>()))
                .ReturnsAsync(new PlateSolveResult {
                    Success = true,
                    Coordinates = new Coordinates(40.0, 85.0, Epoch.J2000, Coordinates.RAType.Degrees),
                    PositionAngle = 123.4,
                });
            var factory = new Mock<IPlateSolverFactory>();
            factory.Setup(f => f.GetPlateSolver(It.IsAny<IPlateSolveSettings>())).Returns(Mock.Of<IPlateSolver>());
            factory.Setup(f => f.GetImageSolver(It.IsAny<IPlateSolver>(), It.IsAny<IPlateSolver>())).Returns(imageSolver.Object);
            var sut = new PolarAlignFrameSolver(new HeadlessProfileService(), store, factory.Object);

            var outcome = await sut.SolveAsync(WriteFrame(), 1, null, null, CancellationToken.None).ConfigureAwait(false);

            Assert.That(outcome.Success, Is.True);
            Assert.That(outcome.PositionAngleDeg, Is.EqualTo(123.4).Within(1e-9));
            Assert.That(outcome.PositionAngleJnowDeg, Is.EqualTo(123.4).Within(5.0).And.Not.EqualTo(123.4).Within(0.01),
                "and from north of date, which a shift of the mount is told by");
        }

        [Test]
        public async Task A_solved_frame_carries_the_guide_pixel_scale_it_was_solved_at() {
            // #2072: the fit's precision floor scales with it. 200 mm, 3.75 µm, 2×2: 206.265 × 7.5 / 200 = 7.73″/px.
            var store = new InMemoryProfileStore();
            store.PutPhd2Settings(store.GetPhd2Settings() with { GuideFocalLength = 200, GuidePixelSize = 3.75 });
            var imageSolver = new Mock<IImageSolver>();
            imageSolver.Setup(s => s.Solve(It.IsAny<IImageData>(), It.IsAny<PlateSolveParameter>(),
                    It.IsAny<IProgress<ApplicationStatus>?>(), It.IsAny<CancellationToken>()))
                .ReturnsAsync(new PlateSolveResult { Success = true, Coordinates = new Coordinates(10.0, 85.0, Epoch.J2000, Coordinates.RAType.Degrees) });
            var factory = new Mock<IPlateSolverFactory>();
            factory.Setup(f => f.GetPlateSolver(It.IsAny<IPlateSolveSettings>())).Returns(Mock.Of<IPlateSolver>());
            factory.Setup(f => f.GetImageSolver(It.IsAny<IPlateSolver>(), It.IsAny<IPlateSolver>())).Returns(imageSolver.Object);
            var sut = new PolarAlignFrameSolver(new HeadlessProfileService(), store, factory.Object);

            var outcome = await sut.SolveAsync(WriteFrame(), 2, 10, 85, CancellationToken.None).ConfigureAwait(false);

            Assert.That(outcome.Success, Is.True);
            Assert.That(outcome.PixelScaleArcsec, Is.EqualTo(206.265 * 3.75 * 2 / 200).Within(1e-9));
        }

        [Test]
        public void Optics_with_no_finite_positive_scale_give_no_pixel_scale() {
            // #2072 review: a focal length of 0 would make the scale infinite; the outcome carries null (unknown) instead.
            Assert.That(PolarAlignFrameSolver.PixelScaleArcsecOrNull(7.5, 200), Is.EqualTo(206.265 * 7.5 / 200).Within(1e-12));
            Assert.That(PolarAlignFrameSolver.PixelScaleArcsecOrNull(7.5, 0), Is.Null);
            Assert.That(PolarAlignFrameSolver.PixelScaleArcsecOrNull(0, 200), Is.Null);
            Assert.That(PolarAlignFrameSolver.PixelScaleArcsecOrNull(double.NaN, 200), Is.Null);
        }

        [Test]
        public async Task The_measuring_solve_reports_nothing_when_the_frame_does_not_solve() {
            var (sut, _) = NewSolver();

            Assert.That(await sut.MeasureFocalLengthAsync(WriteFrame(), 1, null, null, CancellationToken.None).ConfigureAwait(false), Is.Null);
        }

        [Test]
        public async Task Polar_alignment_solves_fail_fast_with_no_staged_search_and_the_profiles_timeout() {
            // #1136 bot round 3 — the §45 loop's contract is fail-fast-and-retry: without this flag a
            // failed frame would run the last-good-solve, 30° and 90° stages (minutes at the 60 s
            // default) before the loop saw the failure. The timeout comes from the profile.
            var store = new InMemoryProfileStore();
            store.PutPhd2Settings(store.GetPhd2Settings() with { GuideFocalLength = 200, GuidePixelSize = 3.75 });
            store.PutPlateSolveSettings(store.GetPlateSolveSettings() with { TimeoutSeconds = 25 });
            PlateSolveParameter? seen = null;
            var imageSolver = new Mock<IImageSolver>();
            imageSolver.Setup(s => s.Solve(It.IsAny<IImageData>(), It.IsAny<PlateSolveParameter>(),
                    It.IsAny<IProgress<ApplicationStatus>?>(), It.IsAny<CancellationToken>()))
                .Callback<IImageData, PlateSolveParameter, IProgress<ApplicationStatus>?, CancellationToken>((_, p, _, _) => seen = p)
                .ReturnsAsync(new PlateSolveResult { Success = false });
            var factory = new Mock<IPlateSolverFactory>();
            factory.Setup(f => f.GetPlateSolver(It.IsAny<IPlateSolveSettings>())).Returns(Mock.Of<IPlateSolver>());
            factory.Setup(f => f.GetImageSolver(It.IsAny<IPlateSolver>(), It.IsAny<IPlateSolver>())).Returns(imageSolver.Object);
            var sut = new PolarAlignFrameSolver(new HeadlessProfileService(), store, factory.Object);

            await sut.SolveAsync(WriteFrame(), 1, null, null, CancellationToken.None).ConfigureAwait(false);

            Assert.That(seen, Is.Not.Null);
            Assert.That(seen!.StagedSearchEnabled, Is.False, "no last-good-solve / scale / widened stages for a PA frame");
            Assert.That(seen.BlindFailoverEnabled, Is.False, "and no blind failover either");
            Assert.That(seen.Timeout, Is.EqualTo(TimeSpan.FromSeconds(25)), "the profile's timeout reaches the solver");
        }

        [Test]
        public async Task Unset_guide_optics_come_from_the_guider_its_cameras_pixel_size_and_its_pixel_scale() {
            // The rig: the profile leaves both 0, the guider's camera reports 3.75 µm over AlpacaBridge
            // and the guider works at 6.04292″/px, so the guide scope is 206.265 × 3.75 / 6.04292 = 128 mm.
            var store = new InMemoryProfileStore();
            PlateSolveParameter? seen = null;
            var imageSolver = new Mock<IImageSolver>();
            imageSolver.Setup(s => s.Solve(It.IsAny<IImageData>(), It.IsAny<PlateSolveParameter>(),
                    It.IsAny<IProgress<ApplicationStatus>?>(), It.IsAny<CancellationToken>()))
                .Callback<IImageData, PlateSolveParameter, IProgress<ApplicationStatus>?, CancellationToken>((_, p, _, _) => seen = p)
                .ReturnsAsync(new PlateSolveResult { Success = false });
            var factory = new Mock<IPlateSolverFactory>();
            factory.Setup(f => f.GetPlateSolver(It.IsAny<IPlateSolveSettings>())).Returns(Mock.Of<IPlateSolver>());
            factory.Setup(f => f.GetImageSolver(It.IsAny<IPlateSolver>(), It.IsAny<IPlateSolver>())).Returns(imageSolver.Object);
            var sut = new PolarAlignFrameSolver(new HeadlessProfileService(), store, factory.Object,
                _ => Task.FromResult<(double, double)?>((3.75, 6.04292)));

            await sut.SolveAsync(WriteFrame(), 1, null, null, CancellationToken.None).ConfigureAwait(false);

            Assert.That(seen, Is.Not.Null, "solved instead of refusing");
            Assert.That(seen!.PixelSize, Is.EqualTo(3.75).Within(1e-9));
            Assert.That(seen.FocalLength, Is.EqualTo(128).Within(0.1));
        }

        private sealed class Clock : TimeProvider {
            public DateTimeOffset Now = new(2026, 11, 4, 10, 0, 0, TimeSpan.Zero);
            public override DateTimeOffset GetUtcNow() => Now;
        }

        [Test]
        public async Task The_guiders_optics_are_asked_once_a_minute_not_on_every_frame() {
            // ALP-4982 (#1486 review): each ~1 s frame asked the guider again (camera name, pixel size,
            // binning: three RPCs) while the profile left the guide optics unset.
            var asks = 0;
            var clock = new Clock();
            var factory = new Mock<IPlateSolverFactory>();
            var imageSolver = new Mock<IImageSolver>();
            imageSolver.Setup(s => s.Solve(It.IsAny<IImageData>(), It.IsAny<PlateSolveParameter>(),
                    It.IsAny<IProgress<ApplicationStatus>?>(), It.IsAny<CancellationToken>()))
                .ReturnsAsync(new PlateSolveResult { Success = false });
            factory.Setup(f => f.GetPlateSolver(It.IsAny<IPlateSolveSettings>())).Returns(Mock.Of<IPlateSolver>());
            factory.Setup(f => f.GetImageSolver(It.IsAny<IPlateSolver>(), It.IsAny<IPlateSolver>())).Returns(imageSolver.Object);
            var sut = new PolarAlignFrameSolver(new HeadlessProfileService(), new InMemoryProfileStore(), factory.Object,
                _ => { asks++; return Task.FromResult<(double, double)?>((3.75, 6.04292)); }, clock);
            var frame = WriteFrame();

            await sut.SolveAsync(frame, 1, null, null, CancellationToken.None).ConfigureAwait(false);
            clock.Now += TimeSpan.FromSeconds(1);
            await sut.SolveAsync(frame, 1, null, null, CancellationToken.None).ConfigureAwait(false);
            Assert.That(asks, Is.EqualTo(1), "the next frame reuses the answer");

            clock.Now += TimeSpan.FromSeconds(60);
            await sut.SolveAsync(frame, 1, null, null, CancellationToken.None).ConfigureAwait(false);
            Assert.That(asks, Is.EqualTo(2), "a minute on it asks again (a swapped guide camera shows)");
        }

        [Test]
        public async Task With_no_optics_anywhere_it_still_says_what_is_missing() {
            var store = new InMemoryProfileStore();
            var sut = new PolarAlignFrameSolver(new HeadlessProfileService(), store, Mock.Of<IPlateSolverFactory>(),
                _ => Task.FromResult<(double, double)?>(null));
            await Assert.ThatAsync(
                () => sut.SolveAsync(WriteFrame(), 1, null, null, CancellationToken.None),
                Throws.TypeOf<PlateSolverConfigurationException>()).ConfigureAwait(false);
        }

        [TestCase(0)]
        [TestCase(-1)]
        public async Task A_binning_below_one_is_refused(int binning) {
            var (sut, _) = NewSolver();
            await Assert.ThatAsync(
                () => sut.SolveAsync(WriteFrame(), binning, null, null, CancellationToken.None),
                Throws.TypeOf<ArgumentOutOfRangeException>()).ConfigureAwait(false);
        }
    }
}
