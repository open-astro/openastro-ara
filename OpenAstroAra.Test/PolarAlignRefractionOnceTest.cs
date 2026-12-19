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
using System.Linq;

namespace OpenAstroAra.Test {

    /// <summary>
    /// Refraction is counted once in the Polar Align error, as NINA's TPPA does with its refraction adjustment on: a
    /// mechanical axis a known amount off the TRUE pole, the tube turned about it, each tube direction seen through
    /// Bennett's refraction and solved without noise. The fitted error must be the known one, from Home at pole altitudes
    /// 25°, 40° and 60°, and from here with the tube 25°, 40° and 60° up. The truth is worked out in alt/az here, apart
    /// from the code's RA/Dec paths.
    /// </summary>
    [TestFixture]
    public class PolarAlignRefractionOnceTest {

        private const double Lon = -75.0;
        private static readonly DateTimeOffset At = new(2026, 12, 16, 6, 0, 0, TimeSpan.Zero);

        // The mechanical axis: 12′ above and 9′ east of the true pole.
        private const double AxisAltOffArcmin = 12.0;
        private const double AxisAzOffArcmin = 9.0;

        private static double Rad(double d) => d * Math.PI / 180.0;
        private static double Deg(double r) => r * 180.0 / Math.PI;

        // Local horizon frame: x = north, y = east, z = up.
        private static (double X, double Y, double Z) FromAltAz(double altDeg, double azDeg) =>
            (Math.Cos(Rad(altDeg)) * Math.Cos(Rad(azDeg)), Math.Cos(Rad(altDeg)) * Math.Sin(Rad(azDeg)), Math.Sin(Rad(altDeg)));

        private static (double Alt, double Az) ToAltAz((double X, double Y, double Z) v) =>
            (Deg(Math.Asin(Math.Clamp(v.Z, -1, 1))), (Deg(Math.Atan2(v.Y, v.X)) + 360.0) % 360.0);

        private static (double X, double Y, double Z) Rotate((double X, double Y, double Z) v, (double X, double Y, double Z) k, double deg) {
            var t = Rad(deg);
            var c = (X: (k.Y * v.Z) - (k.Z * v.Y), Y: (k.Z * v.X) - (k.X * v.Z), Z: (k.X * v.Y) - (k.Y * v.X));
            var d = (k.X * v.X) + (k.Y * v.Y) + (k.Z * v.Z);
            return ((v.X * Math.Cos(t)) + (c.X * Math.Sin(t)) + (k.X * d * (1 - Math.Cos(t))),
                    (v.Y * Math.Cos(t)) + (c.Y * Math.Sin(t)) + (k.Y * d * (1 - Math.Cos(t))),
                    (v.Z * Math.Cos(t)) + (c.Z * Math.Sin(t)) + (k.Z * d * (1 - Math.Cos(t))));
        }

        // A direction (alt/az) to RA/Dec of date at At.
        private static (double Ra, double Dec) ToRaDec(double altDeg, double azDeg, double latDeg) {
            var (alt, az, lat) = (Rad(altDeg), Rad(azDeg), Rad(latDeg));
            var dec = Math.Asin((Math.Sin(alt) * Math.Sin(lat)) + (Math.Cos(alt) * Math.Cos(lat) * Math.Cos(az)));
            var ha = Math.Atan2(-Math.Cos(alt) * Math.Sin(az), (Math.Sin(alt) * Math.Cos(lat)) - (Math.Cos(alt) * Math.Sin(lat) * Math.Cos(az)));
            var lst = SiteAstrometry.LocalSiderealTimeDeg(At, Lon);
            return (((lst - Deg(ha)) % 360.0 + 360.0) % 360.0, Deg(dec));
        }

        // A tube direction (apparent alt/az) to the solve a plate solver gives: the star there, at its true altitude.
        private static PolarAlignSolveOutcome Solve((double X, double Y, double Z) tube, double latDeg) {
            var (alt, az) = ToAltAz(tube);
            var (ra, dec) = ToRaDec(alt - (PolarAlignGeometry.BennettRefractionArcmin(alt) / 60.0), az, latDeg);
            return new PolarAlignSolveOutcome(true, ra, dec);
        }

        private static (double Alt, double Az) Fitted(double latDeg, double startAltDeg, double startAzDeg, double turnDeg) {
            var axis = FromAltAz(latDeg + (AxisAltOffArcmin / 60.0), AxisAzOffArcmin / 60.0);
            var start = FromAltAz(startAltDeg, startAzDeg);
            var points = new[] { 0.0, turnDeg, 2 * turnDeg }.Select(t => (Solve(Rotate(start, axis, t), latDeg), At)).ToArray();
            var site = new SiteSettingsDto("site", latDeg, Lon, 0, "UTC", false, 0, 4, 2.0, "astronomical");
            var (fit, _) = PolarAlignService.FitThreePointOrFail(points[0], points[1], points[2], turnDeg, turnDeg, north: true, site);
            return PolarAlignGeometry.AxisError(fit.RaDeg, fit.DecDeg, latDeg, Lon, At);
        }

        private static void AssertKnown((double Alt, double Az) error, double latDeg) {
            var axisAltDeg = latDeg + (AxisAltOffArcmin / 60.0);
            Assert.That(error.Alt, Is.EqualTo(AxisAltOffArcmin).Within(0.05), "altitude error, arcmin");
            Assert.That(error.Az, Is.EqualTo(AxisAzOffArcmin * Math.Cos(Rad(axisAltDeg))).Within(0.05), "azimuth error, arcmin");
        }

        [TestCase(25.0, TestName = "From Home at a pole 25 degrees up the error counts refraction once")]
        [TestCase(40.0, TestName = "From Home at a pole 40 degrees up the error counts refraction once")]
        [TestCase(60.0, TestName = "From Home at a pole 60 degrees up the error counts refraction once")]
        public void From_Home_the_error_counts_refraction_once(double latDeg) =>
            // The tube 3° above the pole, turned 30° twice: a start from Home.
            AssertKnown(Fitted(latDeg, latDeg + 3.0, 0.0, 30.0), latDeg);

        [TestCase(25.0, TestName = "From here with the tube 25 degrees up the error counts refraction once")]
        [TestCase(40.0, TestName = "From here with the tube 40 degrees up the error counts refraction once")]
        [TestCase(60.0, TestName = "From here with the tube 60 degrees up the error counts refraction once")]
        public void From_here_the_error_counts_refraction_once(double startAltDeg) =>
            // A 40° site, the tube in the south-east, turned 20° west twice.
            AssertKnown(Fitted(40.0, startAltDeg, 135.0, 20.0), 40.0);
    }
}
