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
using OpenAstroAra.Server.Contracts;
using OpenAstroAra.Server.Services;
using System;
using System.Collections.Generic;
using System.Linq;

namespace OpenAstroAra.Test {

    /// <summary>
    /// The axis through four points, what they miss one circle by, and what that says about the mount. The points are made
    /// by turning a camera about a known axis at a made-up site, each at its own time, with one of them off its place as on
    /// 2026-12-25 (one point 20″ off moved that night's second check by 5′, and three points could not show it).
    /// </summary>
    [TestFixture]
    public class PolarAlignFourPointFitTest {

        private const double Lat = 45.0;
        private const double Lon = -75.0;
        private const double SiderealDegPerSecond = 360.98564736629 / 86400.0;
        private static readonly SiteSettingsDto Site = new("site", Lat, Lon, 0, "UTC", false, 0, 4, 2.0, "astronomical");
        private static readonly DateTimeOffset Began = new(2026, 12, 25, 4, 0, 0, TimeSpan.Zero);
        private static double Rad(double d) => d * Math.PI / 180.0;

        /// <summary>The solves of a check of <paramref name="count"/> points that turns <paramref name="spreadDeg"/> about an
        /// axis 0.3° from the pole, the camera <paramref name="coneDeg"/> from it, ten seconds apart while the mount tracks.
        /// <paramref name="offArcsec"/>: each point's distance from its place, away from the axis.</summary>
        private static List<(PolarAlignSolveOutcome S, DateTimeOffset At)> Check(int count, double coneDeg, double spreadDeg, double[]? offArcsec = null, double sigmaArcsec = 1.0) {
            const double AxisRa = 200.0, AxisDec = 89.7;
            var points = new List<(PolarAlignSolveOutcome, DateTimeOffset)>();
            for (var i = 0; i < count; i++) {
                var at = Began.AddSeconds(10.0 * i);
                var cone = coneDeg + ((offArcsec?[i] ?? 0.0) / 3600.0);
                var beforeLast = 10.0 * (count - 1 - i) * SiderealDegPerSecond;
                // Where the camera is on its circle about the axis (three hours west of the meridian at first): the turns go
                // east, and following the sky goes west.
                var around = 345.0 - (spreadDeg * i / (count - 1)) - beforeLast;
                var dec = Math.Asin((Math.Sin(Rad(AxisDec)) * Math.Cos(Rad(cone))) + (Math.Cos(Rad(AxisDec)) * Math.Sin(Rad(cone)) * Math.Cos(Rad(around))));
                var ra = AxisRa + (Math.Atan2(Math.Sin(Rad(cone)) * Math.Sin(Rad(around)),
                    (Math.Cos(Rad(AxisDec)) * Math.Cos(Rad(cone))) - (Math.Sin(Rad(AxisDec)) * Math.Sin(Rad(cone)) * Math.Cos(Rad(around)))) * 180.0 / Math.PI);
                // The circle stands on the ground as at the last point; the sky was not so far around at the earlier ones.
                ra -= beforeLast;
                points.Add((new PolarAlignSolveOutcome(true, ((ra % 360.0) + 360.0) % 360.0, dec * 180.0 / Math.PI, SigmaArcsec: sigmaArcsec, Solves: 3), at));
            }
            return points;
        }

        private static (double RaDeg, double DecDeg)[] OnTheGround(List<(PolarAlignSolveOutcome S, DateTimeOffset At)> points) =>
            points.Select(p => (p.S.RaDegJnow + ((points[^1].At - p.At).TotalSeconds * SiderealDegPerSecond), p.S.DecDegJnow)).ToArray();

        private static (double Total, double Sigma, double Misfit, bool NotClean) Verdict(double coneDeg, double spreadDeg, double[]? offArcsec = null, double sigmaArcsec = 1.0) {
            var points = Check(4, coneDeg, spreadDeg, offArcsec, sigmaArcsec);
            var told = Enumerable.Repeat(spreadDeg / 3.0, 3).ToArray();
            var fit = PolarAlignService.FitCheckOfFour(points, told, north: true, Site);
            var (alt, az) = PolarAlignGeometry.AxisError(fit.Axis.RaDeg, fit.Axis.DecDeg, Lat, Lon, points[^1].At);
            return (Math.Sqrt((alt * alt) + (az * az)), fit.Sigma.TotalSigmaArcmin, fit.MisfitArcsec, fit.NotClean);
        }

        // ── the circle ───────────────────────────────────────────────────────────────────────

        [TestCase(5.0, 20.0)]
        [TestCase(70.0, 40.0)]
        [TestCase(70.0, 90.0)]
        public void Four_points_of_one_circle_give_its_axis_and_no_misfit(double coneDeg, double spreadDeg) {
            var points = OnTheGround(Check(4, coneDeg, spreadDeg));

            var (axis, off) = PolarAlignGeometry.FitAxisManyPoints(points, northernHemisphere: true);

            Assert.That(PolarAlignGeometry.SeparationDeg(axis.RaDeg, axis.DecDeg, 200.0, 89.7) * 3600.0, Is.LessThan(0.01));
            Assert.That(axis.ConeHalfAngleDeg, Is.EqualTo(coneDeg).Within(1e-5));
            Assert.That(off, Has.Length.EqualTo(4).And.All.EqualTo(0.0).Within(1e-3));
        }

        [Test]
        public void No_axis_near_the_fitted_one_passes_closer_to_the_points() {
            var points = OnTheGround(Check(4, 70.0, 40.0, [0.0, 25.0, -10.0, 5.0]));
            var (axis, off) = PolarAlignGeometry.FitAxisManyPoints(points, northernHemisphere: true);

            double Miss(double raDeg, double decDeg) {
                var away = points.Select(p => PolarAlignGeometry.SeparationDeg(raDeg, decDeg, p.RaDeg, p.DecDeg) * 3600.0).ToArray();
                return away.Sum(a => (a - away.Average()) * (a - away.Average()));
            }

            var best = off.Sum(e => e * e);
            Assert.That(Miss(axis.RaDeg, axis.DecDeg), Is.EqualTo(best).Within(0.01 * best));
            for (var toward = 0; toward < 360; toward += 45) {
                var (ra, dec) = PolarAlignGeometry.AlongPositionAngle(axis.RaDeg, axis.DecDeg, toward, 20.0 / 3600.0);
                Assert.That(Miss(ra, dec), Is.GreaterThan(best), $"20″ toward {toward}°");
            }
        }

        // ── what the misfit says ─────────────────────────────────────────────────────────────

        // The night's two checks: a camera 70° from the axis, a spread of 40°. In the first the mount gave way by about 65″
        // on the way to the last point, in the second one middle point was 20″ off.
        [TestCase(new[] { 0.0, 0.0, 0.0, 65.0 })]
        [TestCase(new[] { 0.0, 20.0, 0.0, 0.0 })]
        [TestCase(new[] { 0.0, 0.0, 20.0, 20.0 })]
        public void A_point_off_its_place_is_told_and_the_stated_uncertainty_covers_what_it_did(double[] offArcsec) {
            var clean = Verdict(70.0, 40.0);
            var shaken = Verdict(70.0, 40.0, offArcsec);

            TestContext.Out.WriteLine($"{string.Join(" ", offArcsec)}: result {shaken.Total:F2}′ ± {shaken.Sigma:F2}′ (clean {clean.Total:F2}′ ± {clean.Sigma:F2}′), misfit {shaken.Misfit:F1}″");
            Assert.That(shaken.NotClean, Is.True);
            Assert.That(shaken.Sigma, Is.GreaterThan(2.0 * clean.Sigma));
            Assert.That(Math.Abs(shaken.Total - clean.Total), Is.LessThan(3.0 * shaken.Sigma));
        }

        // What the solver's own noise does on a sound mount.
        [TestCase(new[] { 1.0, -1.5, 1.0, -0.5 })]
        [TestCase(new[] { 0.0, 3.0, 0.0, 0.0 })]
        [TestCase(new[] { -2.0, 2.0, 2.0, -2.0 })]
        public void Points_off_by_the_solvers_own_noise_are_not_told(double[] offArcsec) {
            Assert.That(Verdict(70.0, 40.0, offArcsec, sigmaArcsec: 1.5).NotClean, Is.False);
        }

        [Test]
        public void A_misfit_that_the_solves_scatter_explains_is_not_the_mounts() {
            Assert.That(Verdict(70.0, 40.0, [0.0, 20.0, 0.0, 0.0], sigmaArcsec: 10.0).NotClean, Is.False);
        }

        [Test]
        public void A_misfit_worth_less_than_a_minute_of_the_result_is_not_told() {
            // A sweep of 90° far from the axis holds the result well: 8″ on one point is worth less than 1′.
            var verdict = Verdict(80.0, 90.0, [0.0, 14.0, 0.0, 0.0]);

            Assert.That(verdict.Misfit, Is.GreaterThan(PolarAlignService.NotCleanMisfitArcsec));
            Assert.That(verdict.NotClean, Is.False, $"± {verdict.Sigma:F2}′");
        }

        [Test]
        public void The_misfit_is_split_into_the_solves_noise_and_the_rest() {
            // The distances of four points share one pattern: a point with half of it holds a quarter of the noise.
            var (misfit, noise, extra) = PolarAlignService.TurnMisfit([-3.0, 9.0, -9.0, 3.0], [2.0, 2.0, 2.0, 2.0]);

            Assert.That(misfit, Is.EqualTo(Math.Sqrt(180.0)).Within(1e-9));
            Assert.That(noise, Is.EqualTo(2.0).Within(1e-9));
            Assert.That(extra, Is.EqualTo(Math.Sqrt(176.0)).Within(1e-9));
            Assert.That(PolarAlignService.TurnMisfit([0.0, 0.0, 0.0, 0.0], [2.0, 2.0, 2.0, 2.0]), Is.EqualTo((0.0, 0.0, 0.0)));
            Assert.That(PolarAlignService.TurnMisfit([-0.3, 0.9, -0.9, 0.3], [2.0, 2.0, 2.0, 2.0]).ExtraArcsec, Is.Zero, "under the noise there is no rest");
        }
    }
}
