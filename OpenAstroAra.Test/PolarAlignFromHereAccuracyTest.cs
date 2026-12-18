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
    /// Polar Align from here on synthetic solves: a known mechanical axis a little off the pole, the tube turned about it
    /// from a pointing far from the pole, each tube direction seen through Bennett's refraction and solved with Gaussian noise.
    /// The fitted error must match the known one within the noise, the reported 1σ must match the real scatter, and the live
    /// readout must follow a known knob turn. The truth is worked out in alt/az here, apart from the code's RA/Dec paths.
    /// </summary>
    [TestFixture]
    public class PolarAlignFromHereAccuracyTest {

        private const double Lat = 45.0;
        private const double Lon = -75.0;
        private static readonly DateTimeOffset At = new(2026, 12, 16, 6, 0, 0, TimeSpan.Zero);
        private static readonly SiteSettingsDto Site = new("site", Lat, Lon, 0, "UTC", false, 0, 4, 2.0, "astronomical");

        // The mechanical axis: 12′ above and 9′ east of the true pole's direction (alt/az).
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
        private static (double Ra, double Dec) ToRaDec(double altDeg, double azDeg) {
            var (alt, az, lat) = (Rad(altDeg), Rad(azDeg), Rad(Lat));
            var dec = Math.Asin((Math.Sin(alt) * Math.Sin(lat)) + (Math.Cos(alt) * Math.Cos(lat) * Math.Cos(az)));
            var ha = Math.Atan2(-Math.Cos(alt) * Math.Sin(az), (Math.Sin(alt) * Math.Cos(lat)) - (Math.Cos(alt) * Math.Sin(lat) * Math.Cos(az)));
            var lst = SiteAstrometry.LocalSiderealTimeDeg(At, Lon);
            return (((lst - Deg(ha)) % 360.0 + 360.0) % 360.0, Deg(dec));
        }

        // A tube direction (apparent alt/az) to the solve a plate solver gives: the star there, at its true altitude.
        private static (double Ra, double Dec) Solve((double X, double Y, double Z) tube) {
            var (alt, az) = ToAltAz(tube);
            return ToRaDec(alt - (PolarAlignGeometry.BennettRefractionArcmin(alt) / 60.0), az);
        }

        // The known error as AxisError reads a fit of solves near the pole: the axis lowered by refraction at its altitude,
        // against the apparent pole (the convention a start from Home already has).
        private static (double Alt, double Az) TrueError((double X, double Y, double Z) axis) {
            var (alt, az) = ToAltAz(axis);
            var lowered = alt - (PolarAlignGeometry.BennettRefractionArcmin(alt) / 60.0);
            var apparentPole = Lat + (PolarAlignGeometry.BennettRefractionArcmin(Lat) / 60.0);
            var dAz = ((az + 540.0) % 360.0) - 180.0;
            return ((lowered - apparentPole) * 60.0, dAz * Math.Cos(Rad(lowered)) * 60.0);
        }

        private static (double X, double Y, double Z) KnownAxis() =>
            FromAltAz(Lat + (PolarAlignGeometry.BennettRefractionArcmin(Lat) / 60.0) + (AxisAltOffArcmin / 60.0), AxisAzOffArcmin / 60.0);

        [System.Diagnostics.CodeAnalysis.SuppressMessage("Security", "CA5394:Do not use insecure randomness",
            Justification = "Seeded synthetic solve noise for a repeatable test, not security.")]
        private static double Gauss(Random rng) =>
            Math.Sqrt(-2.0 * Math.Log(1.0 - rng.NextDouble())) * Math.Cos(2.0 * Math.PI * rng.NextDouble());

        // The tube pointing at (haHours, decDeg) — given as the star there, raised to where the tube looks.
        private static (double X, double Y, double Z) TubeAt(double haHours, double decDeg) {
            var alt = SiteAstrometry.AltitudeFromHourAngleDeg(decDeg, Lat, ((haHours * 15.0) + 360.0) % 360.0);
            var az = SiteAstrometry.AzimuthFromHourAngleDeg(decDeg, Lat, ((haHours * 15.0) + 360.0) % 360.0);
            return FromAltAz(PolarAlignGeometry.ApparentAltitudeDeg(alt), az);
        }

        private sealed record Fits(double MeanAlt, double MeanAz, double SdAlt, double SdAz, double StatedAlt, double StatedAz,
            (double Alt, double Az) Truth, double LowestAltDeg);

        /// <summary>Many noisy three-point fits from (haHours, decDeg), turning <paramref name="turnDeg"/> per step (positive =
        /// west, the hour angle rising).</summary>
        private static Fits Run(double haHours, double decDeg, double turnDeg, double noiseArcsec, int trials, int seed, bool refracted = true) {
            var axis = KnownAxis();
            // A right-handed turn about the north end of the axis (x north, y east, z up) carries the tube west: the hour angle rises.
            var tubes = new[] { 0.0, turnDeg, 2 * turnDeg }.Select(t => Rotate(TubeAt(haHours, decDeg), axis, t)).ToArray();
            var rng = new Random(seed);
            var alts = new List<double>();
            var azs = new List<double>();
            var stated = new List<(double Alt, double Az)>();
            for (var i = 0; i < trials; i++) {
                var points = tubes.Select(tube => {
                    var (ra, dec) = Solve(tube);
                    var noisyDec = dec + (Gauss(rng) * noiseArcsec / 3600.0);
                    var noisyRa = ra + (Gauss(rng) * noiseArcsec / 3600.0 / Math.Cos(Rad(dec)));
                    return (new PolarAlignSolveOutcome(true, noisyRa, noisyDec, SigmaArcsec: noiseArcsec), At);
                }).ToArray();
                var (fit, _) = PolarAlignService.FitThreePointOrFail(points[0], points[1], points[2], turnDeg, turnDeg, north: true,
                    refractAt: refracted ? Site : null);
                var (alt, az) = PolarAlignGeometry.AxisError(fit.RaDeg, fit.DecDeg, Lat, Lon, At);
                alts.Add(alt);
                azs.Add(az);
                if (i < 20) {
                    var sigma = PolarAlignService.FitUncertaintyFor(points[0], points[1], points[2], north: true, Site, refracted);
                    stated.Add((sigma.AltSigmaArcmin, sigma.AzSigmaArcmin));
                }
            }
            static double Sd(List<double> v) {
                var m = v.Average();
                return Math.Sqrt(v.Sum(x => (x - m) * (x - m)) / (v.Count - 1));
            }
            return new Fits(alts.Average(), azs.Average(), Sd(alts), Sd(azs), stated.Average(s => s.Alt), stated.Average(s => s.Az),
                TrueError(axis), tubes.Min(t => ToAltAz(t).Alt));
        }

        private static void AssertMatches(Fits f, int trials) {
            // The mean within 4 standard errors (and a hair for the model's own sub-arcsecond approximations).
            Assert.That(f.MeanAlt, Is.EqualTo(f.Truth.Alt).Within((4 * f.SdAlt / Math.Sqrt(trials)) + 0.05), "altitude error");
            Assert.That(f.MeanAz, Is.EqualTo(f.Truth.Az).Within((4 * f.SdAz / Math.Sqrt(trials)) + 0.05), "azimuth error");
            // The stated 1σ matches the real scatter within a factor 1.5.
            Assert.That(f.StatedAlt / f.SdAlt, Is.InRange(1 / 1.5, 1.5), $"alt σ stated {f.StatedAlt:F3}′ vs scatter {f.SdAlt:F3}′");
            Assert.That(f.StatedAz / f.SdAz, Is.InRange(1 / 1.5, 1.5), $"az σ stated {f.StatedAz:F3}′ vs scatter {f.SdAz:F3}′");
        }

        [TestCase(0.0, 0.0, 30.0, TestName = "From here at Dec 0 on the meridian the fit finds the known axis and states its scatter")]
        [TestCase(-3.0, 30.0, -30.0, TestName = "From here at Dec 30 in the east the fit finds the known axis and states its scatter")]
        [TestCase(3.0, 60.0, 30.0, TestName = "From here at Dec 60 in the west the fit finds the known axis and states its scatter")]
        public void From_here_the_fit_finds_the_known_axis_and_states_its_scatter(double haHours, double decDeg, double turnDeg) {
            const int Trials = 400;
            var f = Run(haHours, decDeg, turnDeg, noiseArcsec: 3.0, Trials, seed: 7);
            AssertMatches(f, Trials);
        }

        [Test]
        public void From_here_near_the_horizon_the_refracted_fit_finds_the_axis_where_the_plain_fit_is_bent() {
            const int Trials = 400;
            // HA −3 h, Dec −5°: about 26° up in the south-east, turned west toward the meridian.
            var f = Run(-3.0, -5.0, 30.0, noiseArcsec: 3.0, Trials, seed: 11);
            Assert.That(f.LowestAltDeg, Is.LessThan(27.0));
            AssertMatches(f, Trials);
            // Without the refraction step the uneven bending of the three low points moves the axis by far more than the noise.
            var plain = Run(-3.0, -5.0, 30.0, noiseArcsec: 0.0001, 1, seed: 11, refracted: false);
            var bend = Math.Sqrt(Math.Pow(plain.MeanAlt - plain.Truth.Alt, 2) + Math.Pow(plain.MeanAz - plain.Truth.Az, 2));
            Assert.That(bend, Is.GreaterThan(10 * Math.Max(f.SdAlt, f.SdAz) / Math.Sqrt(Trials)), "the plain fit is bent at 26°");
        }

        [TestCase(0.0, 0.0, 30.0, TestName = "The live readout from Dec 0 on the meridian follows a known knob turn")]
        [TestCase(-3.0, 30.0, -30.0, TestName = "The live readout from Dec 30 in the east follows a known knob turn")]
        [TestCase(3.0, 60.0, 30.0, TestName = "The live readout from Dec 60 in the west follows a known knob turn")]
        [TestCase(-3.0, -5.0, 30.0, TestName = "The live readout from 26 degrees up follows a known knob turn")]
        public void The_live_readout_follows_a_known_knob_turn(double haHours, double decDeg, double turnDeg) {
            var axis = KnownAxis();
            // The camera where the measurement left it (its third point).
            var tube = Rotate(TubeAt(haHours, decDeg), axis, 2 * turnDeg);
            var (seedRa, seedDec) = Solve(tube);
            var seedPointing = PolarAlignGeometry.PointingAltAz(seedRa, seedDec, Lat, Lon, At);
            var seedErr = TrueError(axis);
            // The user turns the altitude knob 8′ down and the azimuth knob 6′ west: the whole mount (axis and tube) turns.
            static (double X, double Y, double Z) Knobs((double X, double Y, double Z) v) =>
                Rotate(Rotate(v, (0.0, 1.0, 0.0), 8.0 / 60.0), (0.0, 0.0, 1.0), 6.0 / 60.0);
            var movedErr = TrueError(Knobs(axis));
            var (ra, dec) = Solve(Knobs(tube));

            var (alt, az) = PolarAlignService.LiveReadout(seedErr.Alt, seedErr.Az, seedPointing, ra, dec, At, Site);

            Assert.That(Math.Abs(movedErr.Alt - seedErr.Alt), Is.GreaterThan(5.0), "the knob turn moved the axis");
            Assert.That(alt, Is.EqualTo(movedErr.Alt).Within(0.15), "altitude readout");
            Assert.That(az, Is.EqualTo(movedErr.Az).Within(0.15), "azimuth readout");
        }
    }
}
