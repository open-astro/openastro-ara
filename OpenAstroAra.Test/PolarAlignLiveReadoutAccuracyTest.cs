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
    /// The live readout against a mount built of turning parts: a turntable (the azimuth knob) that carries a level hinge
    /// square to the mount axis (the altitude knob), which carries the axis and the camera. The camera's direction is
    /// solved through the air and handed to <see cref="PolarAlignService.LiveReadout"/>; the truth is where the axis went.
    /// The model is vectors in north/east/up and shares nothing with the readout's formula but the sidereal clock.
    /// </summary>
    [TestFixture]
    public class PolarAlignLiveReadoutAccuracyTest {

        private const double Lon = -105.0;
        private static readonly DateTimeOffset At = new(2026, 12, 22, 4, 0, 0, TimeSpan.Zero);

        private static double Rad(double d) => d * Math.PI / 180.0;
        private static double Deg(double r) => r * 180.0 / Math.PI;
        private static double Wrap(double d) => ((((d + 180.0) % 360.0) + 360.0) % 360.0) - 180.0;

        /// <summary>A direction: north, east and up parts.</summary>
        private readonly record struct Way(double N, double E, double U) {
            public static Way At(double altDeg, double azDeg) =>
                new(Math.Cos(Rad(altDeg)) * Math.Cos(Rad(azDeg)), Math.Cos(Rad(altDeg)) * Math.Sin(Rad(azDeg)), Math.Sin(Rad(altDeg)));
            public double Az => Deg(Math.Atan2(E, N));
            public double Alt => Deg(Math.Atan2(U, Math.Sqrt((N * N) + (E * E))));
            // The turntable: every bearing grows by the turn.
            public Way Turntable(double deg) =>
                new((N * Math.Cos(Rad(deg))) - (E * Math.Sin(Rad(deg))), (N * Math.Sin(Rad(deg))) + (E * Math.Cos(Rad(deg))), U);
            // The hinge, for a mount that faces the bearing: turn it to north, tilt north toward up, turn it back.
            public Way Hinge(double facingDeg, double raiseDeg) {
                var p = Turntable(-facingDeg);
                return new Way((p.N * Math.Cos(Rad(raiseDeg))) - (p.U * Math.Sin(Rad(raiseDeg))), p.E,
                    (p.N * Math.Sin(Rad(raiseDeg))) + (p.U * Math.Cos(Rad(raiseDeg)))).Turntable(facingDeg);
            }
        }

        /// <summary>A mount at a site with its axis off the pole, and the camera where the measurement left it.</summary>
        private sealed class Rig {
            private readonly double _lat;
            private readonly double _facing;
            private readonly Way _axis;
            private readonly SiteSettingsDto _site;
            private readonly (double AltDeg, double AzDeg) _seedPointing;

            public Rig(double lat, double altErrArcmin, double azErrArcmin, Func<double, Way> cameraFacing) {
                _lat = lat;
                _site = new SiteSettingsDto("site", lat, Lon, 0, "UTC", false, 0, 4, 2.0, "astronomical");
                var axisAlt = Math.Abs(lat) + (altErrArcmin / 60.0);
                // East of the pole is a larger bearing facing north and a smaller one facing south.
                _facing = (lat > 0 ? 0.0 : 180.0) + ((lat > 0 ? 1 : -1) * azErrArcmin / 60.0 / Math.Cos(Rad(axisAlt)));
                _axis = Way.At(axisAlt, _facing);
                Camera = cameraFacing(_facing);
                var (ra, dec) = Solve(Camera, 0, 0);
                _seedPointing = PolarAlignGeometry.PointingAltAz(ra, dec, lat, Lon, At);
                Seed = ErrorOf(_axis);
            }

            public Way Camera { get; }
            public (double Alt, double Az) Seed { get; }

            private Way Turned(Way p, double altTurnArcmin, double azTurnArcmin) =>
                p.Hinge(_facing, altTurnArcmin / 60.0).Turntable(azTurnArcmin / 60.0);

            private (double Alt, double Az) ErrorOf(Way axis) => ((axis.Alt - Math.Abs(_lat)) * 60.0,
                Wrap(axis.Az - (_lat > 0 ? 0.0 : 180.0)) * Math.Cos(Rad(axis.Alt)) * 60.0 * (_lat > 0 ? 1 : -1));

            // The star the tube points at: lower than the tube by Bennett's refraction; then alt/az to RA/Dec by turning
            // the horizon frame about east onto the pole. The solve lands off by the noise, along the bearing and up.
            private (double Ra, double Dec) Solve(Way tube, double sideArcsec, double upArcsec) {
                var refraction = 1.0 / Math.Tan(Rad(tube.Alt + (7.31 / (tube.Alt + 4.4)))) / 60.0;
                var alt = tube.Alt - refraction + (upArcsec / 3600.0);
                var star = Way.At(alt, tube.Az + (sideArcsec / 3600.0 / Math.Cos(Rad(alt))));
                var toPole = (star.N * Math.Cos(Rad(_lat))) + (star.U * Math.Sin(Rad(_lat)));
                var toEquator = (star.U * Math.Cos(Rad(_lat))) - (star.N * Math.Sin(Rad(_lat)));
                var ha = Deg(Math.Atan2(-star.E, toEquator));
                return ((SiteAstrometry.LocalSiderealTimeDeg(At, Lon) - ha + 720.0) % 360.0, Deg(Math.Asin(Math.Clamp(toPole, -1, 1))));
            }

            public (double Alt, double Az) Truth(double altTurn, double azTurn) => ErrorOf(Turned(_axis, altTurn, azTurn));

            public (double Alt, double Az) Read(double altTurn, double azTurn, double sideArcsec = 0, double upArcsec = 0) {
                var (ra, dec) = Solve(Turned(Camera, altTurn, azTurn), sideArcsec, upArcsec);
                return PolarAlignService.LiveReadout(Seed.Alt, Seed.Az, _seedPointing, ra, dec, At, _site);
            }

            public double ReadingError(double altTurn, double azTurn) {
                var (truth, read) = (Truth(altTurn, azTurn), Read(altTurn, azTurn));
                return Math.Max(Math.Abs(read.Alt - truth.Alt), Math.Abs(read.Az - truth.Az));
            }
        }

        /// <summary>A camera at an altitude, its bearing counted from the mount axis's own.</summary>
        private static Func<double, Way> CameraAt(double altDeg, double fromAxisDeg) => facing => Way.At(altDeg, facing + fromAxisDeg);

        private static readonly double[] Turns = { -60, -26, -5, 0, 9, 60 };
        private static readonly double[] HalfDegreeTurns = { -30, -9, 0, 20, 30 };

        // Where the camera is put: how far up, and its bearing from the mount axis's.
        private static readonly double[] Altitudes = { 8, 30, 50, 75 };
        private static readonly int[] Bearings = { 0, 20, 45, 70, 84, 96, 110, 150, 180, 205, 240, 264, 276, 300, 340 };
        private static readonly double[] HomeOffsets = { 0.05, 0.5, 2.0, 5.0 };
        private static readonly int[] HomeSides = { 0, 60, 120, 180, 240, 300 };
        private static readonly double[] ZenithAltitudes = { 85, 88 };
        private static readonly int[] ZenithBearings = { 0, 50, 130, 180, 230, 310 };

        // The seed errors: a usual one, and a mount set down degrees off the pole.
        private static readonly (double Alt, double Az)[] SeedErrors = { (24, -18), (-50, 170), (110, -240) };

        private static (double Error, string Where) Worst(IEnumerable<(Rig Rig, string Where)> rigs, double[] turns) {
            var worst = (Error: 0.0, Where: "none");
            foreach (var (rig, where) in rigs) {
                foreach (var alt in turns) {
                    foreach (var az in turns) {
                        var error = rig.ReadingError(alt, az);
                        if (!(error <= worst.Error)) { // a NaN is the worst there is
                            worst = (error, $"{where}, turned alt {alt}′ az {az}′");
                        }
                    }
                }
            }
            return worst;
        }

        [Test]
        public void The_indoor_run_from_here_facing_west_reads_a_26_arcminute_altitude_turn_right() {
            // The run that showed it: latitude 40, 24′ high and 18′ west, the camera 30° up at azimuth 264°.
            var rig = new Rig(40, 24, -18, _ => Way.At(30, 264));
            foreach (var (alt, az) in new[] { (-26.0, 0.0), (-9.0, 0.0), (0.0, 5.0), (-26.0, 5.0) }) {
                Assert.That(rig.ReadingError(alt, az), Is.LessThan(0.02), $"arcmin off after alt {alt}′ az {az}′");
            }
        }

        [TestCase(4.0)]
        [TestCase(25.0)]
        [TestCase(40.0)]
        [TestCase(65.0)]
        [TestCase(80.0)]
        [TestCase(-4.0)]
        [TestCase(-34.0)]
        [TestCase(-65.0)]
        public void From_here_the_live_readout_is_exact_for_turns_up_to_a_degree_in_every_direction(double lat) {
            // All round the mount but the band square to its axis (within 6° of it), which has its own tests below.
            var rigs = from seed in SeedErrors
                       from alt in Altitudes
                       from bearing in Bearings
                       select (new Rig(lat, seed.Alt, seed.Az, CameraAt(alt, bearing)), $"seed {seed}, camera {alt}° up, {bearing}° from the axis");
            var (error, where) = Worst(rigs, Turns);
            Assert.That(error, Is.LessThan(0.02), $"arcmin, at {where}");
        }

        [TestCase(25.0)]
        [TestCase(48.0)]
        [TestCase(70.0)]
        [TestCase(-34.0)]
        public void From_Home_the_live_readout_is_exact_for_turns_up_to_a_degree(double lat) {
            // Home: the camera a little off the mount axis, on any side of it.
            var rigs = from seed in SeedErrors
                       from off in HomeOffsets
                       from side in HomeSides
                       let axisAlt = Math.Abs(lat) + (seed.Alt / 60.0)
                       let up = off * Math.Cos(Rad(side))
                       let across = off * Math.Sin(Rad(side)) / Math.Cos(Rad(axisAlt + up))
                       select (new Rig(lat, seed.Alt, seed.Az, CameraAt(axisAlt + up, across)), $"seed {seed}, camera {off}° off the axis at {side}°");
            var (error, where) = Worst(rigs, Turns);
            Assert.That(error, Is.LessThan(0.02), $"arcmin, at {where}");
        }

        [TestCase(40.0)]
        [TestCase(-34.0)]
        public void Near_the_zenith_the_live_readout_stays_right_and_follows_the_camera_over_it(double lat) {
            var rigs = from alt in ZenithAltitudes
                       from bearing in ZenithBearings
                       select (new Rig(lat, 24, -18, CameraAt(alt, bearing)), $"camera {alt}° up, {bearing}° from the axis");
            var (error, where) = Worst(rigs, HalfDegreeTurns);
            Assert.That(error, Is.LessThan(0.02), $"arcmin, at {where}");
            // 18′ short of the zenith, raised 30′: the camera comes down the other side and its bearing flips.
            Assert.That(new Rig(lat, 24, -18, CameraAt(89.7, 0)).ReadingError(30, 4), Is.LessThan(0.05), "over the zenith");
            // At the zenith itself a bearing means nothing: the altitude still reads and nothing is infinite.
            var top = new Rig(lat, 24, -18, CameraAt(90, 0));
            foreach (var turn in Turns) {
                var (alt, az) = top.Read(turn, 0);
                Assert.That(double.IsFinite(alt) && double.IsFinite(az), Is.True, $"finite at the zenith after {turn}′");
            }
        }

        // The camera square to the mount axis: the altitude knob hardly moves it in altitude.
        private static readonly double[] SquareBearings = { 84.5, 87, 89, 90, 91, 93, 95.5, 264.5, 268, 270, 272, 275.5 };

        private static readonly double[] NearlySquareBearings = { 84.5, 87, 93, 95.5, 264.5, 267, 273, 275.5 };
        private static readonly double[] WeakAltitudes = { 10, 30, 60 };
        private static readonly double[] BigTurns = { -26, 26 };

        [TestCase(40.0)]
        [TestCase(-34.0)]
        public void Between_3_and_6_degrees_from_square_a_big_turn_still_reads_within_half_an_arcminute(double lat) {
            var rigs = from alt in WeakAltitudes
                       from bearing in NearlySquareBearings
                       select (new Rig(lat, 24, -18, CameraAt(alt, bearing)), $"camera {alt}° up, {bearing}° from the axis");
            var (error, where) = Worst(rigs, BigTurns);
            Assert.That(error, Is.LessThan(0.5), $"arcmin, at {where}");
        }

        [TestCase(40.0)]
        [TestCase(-34.0)]
        public void Square_to_the_axis_the_live_readout_never_jumps_while_a_knob_turns(double lat) {
            const double Step = 0.5;
            foreach (var up in new[] { 10.0, 30.0, 60.0, 75.0 }) {
                foreach (var bearing in SquareBearings) {
                    var rig = new Rig(lat, 24, -18, CameraAt(up, bearing));
                    foreach (var other in new[] { -60.0, -20.0, 0.0, 20.0, 60.0 }) {
                        foreach (var altitudeKnob in new[] { true, false }) {
                            (double Alt, double Az)? last = null;
                            for (var turn = -60.0; turn <= 60.0; turn += Step) {
                                var now = altitudeKnob ? rig.Read(turn, other) : rig.Read(other, turn);
                                if (last is { } was) {
                                    // Never more than the knob itself moves things, on the sky at this altitude: a step of
                                    // the altitude knob turns the camera's bearing by the step times its altitude's tangent.
                                    var limit = 1.5 * Step * (1.0 + Math.Tan(Rad(up)));
                                    Assert.That(Math.Abs(now.Alt - was.Alt), Is.LessThan(limit), $"altitude: {up}° up, {bearing}°, other knob {other}′, at {turn}′");
                                    Assert.That(Math.Abs(now.Az - was.Az), Is.LessThan(limit), $"azimuth: {up}° up, {bearing}°, other knob {other}′, at {turn}′");
                                }
                                last = now;
                            }
                        }
                    }
                }
            }
        }

        [TestCase(40.0)]
        [TestCase(-34.0)]
        public void Square_to_the_axis_solve_noise_moves_the_untouched_altitude_reading_by_ten_times_at_most(double lat) {
            foreach (var up in new[] { 10.0, 30.0, 60.0 }) {
                foreach (var bearing in SquareBearings) {
                    var rig = new Rig(lat, 24, -18, CameraAt(up, bearing));
                    foreach (var arcsec in new[] { -3.0, -1.0, 1.0, 3.0 }) {
                        var moved = Math.Abs(rig.Read(0, 0, sideArcsec: 0, upArcsec: arcsec).Alt - rig.Seed.Alt);
                        Assert.That(moved, Is.LessThan(10.2 * Math.Abs(arcsec) / 60.0), $"{up}° up, {bearing}° from the axis, {arcsec}″");
                    }
                }
            }
        }

        [TestCase(40.0)]
        [TestCase(-34.0)]
        public void Square_to_the_axis_solve_noise_moves_the_altitude_reading_of_a_small_turn_by_about_thirty_times_at_most(double lat) {
            // The reading goes from steady to sharp over these turns, and shakes most there.
            const double Arcsec = 0.2;
            foreach (var up in new[] { 10.0, 30.0, 40.0 }) {
                foreach (var bearing in SquareBearings) {
                    var rig = new Rig(lat, 24, -18, CameraAt(up, bearing));
                    for (var turn = -12.0; turn <= 12.0; turn += 0.1) {
                        var moved = Math.Abs(rig.Read(turn, 0, 0, Arcsec).Alt - rig.Read(turn, 0, 0, -Arcsec).Alt);
                        Assert.That(moved, Is.LessThan(32.0 * 2.0 * Arcsec / 60.0), $"{up}° up, {bearing}° from the axis, after {turn:F1}′");
                    }
                }
            }
        }
    }
}
