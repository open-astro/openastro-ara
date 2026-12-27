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
using OpenAstroAra.Test.PolarAlign;
using System;
using System.Collections.Generic;

namespace OpenAstroAra.Test {

    /// <summary>
    /// The judge of one RA turn, on photos of a mount of real parts (<see cref="GemCamera"/>): wide enough for every mount that
    /// does as told, however badly it is aligned and wherever it looks, and narrow enough for the ones that do not.
    /// </summary>
    [TestFixture]
    public class PolarAlignTurnJudgeTest {

        private const double LonDeg = -75.0;
        private static readonly DateTimeOffset T0 = new(2026, 11, 24, 6, 0, 0, TimeSpan.Zero);

        private static SiteSettingsDto Site(double latDeg) => new("site", latDeg, LonDeg, 0, "UTC", false, 0, 4, 2.0, "astronomical");

        /// <summary>A turn of <paramref name="motorDeg"/> (east positive) on the RA axis and <paramref name="decDeg"/> on the
        /// Dec axis, the photos <paramref name="seconds"/> apart, judged against <paramref name="toldDeg"/>.</summary>
        private static PolarAlignJudgedTurn Judge(GemPose from, double latDeg, double toldDeg, double motorDeg, double decDeg = 0.0,
                double seconds = 30.0, (double Alt, double Az) axisOffArcmin = default, double coneDeg = 0.0, bool roll = true, bool tracks = true,
                double rollErrorDeg = 0.0) {
            var sky = tracks ? seconds * GemGeometry.SiderealDegPerSecond : 0.0;
            // East lowers the hour angle, tracking raises it.
            var to = new GemPose(GemGeometry.Wrap180(from.MechHaDeg - motorDeg + sky), from.DecAxisDeg + decDeg);
            var (a, b) = (GemCamera.Photo(from, latDeg, LonDeg, T0, axisOffArcmin, coneDeg), GemCamera.Photo(to, latDeg, LonDeg, T0.AddSeconds(seconds), axisOffArcmin, coneDeg));
            if (!roll) {
                (a, b) = (a with { PositionAngleJnowDeg = null }, b with { PositionAngleJnowDeg = null });
            } else {
                b = b with { PositionAngleJnowDeg = b.PositionAngleJnowDeg + rollErrorDeg };
            }
            return PolarAlignTurnJudge.Judge(a, T0, b, T0.AddSeconds(seconds), toldDeg, seconds, Site(latDeg));
        }

        /// <summary>Every place a run may look at from a site, on both sides of the meridian, 15° over the horizon at least at
        /// both ends of the turn.</summary>
        private static IEnumerable<GemPose> Places(double latDeg, double motorDeg) {
            var south = latDeg < 0;
            foreach (var dec in new[] { -30.0, 0.0, 35.0, 60.0, 80.0, 89.5 }) {
                var decDeg = south ? -dec : dec;
                for (var ha = -82.5; ha < 90.0; ha += 15.0) {
                    if (GemGeometry.AltitudeDeg(ha, decDeg, latDeg) > 15.0 && GemGeometry.AltitudeDeg(ha - motorDeg, decDeg, latDeg) > 15.0) {
                        yield return GemGeometry.CounterweightDown(ha, decDeg, south);
                    }
                }
            }
        }

        [Test]
        public void A_healthy_mount_ten_degrees_off_the_pole_passes_everywhere_both_ways_in_both_hemispheres(
                [Values(45.0, 20.0, -45.0, -20.0)] double latDeg, [Values(5.0, 10.0, 30.0, 45.0)] double stepDeg, [Values] bool roll) {
            var (judged, farthest) = (0, 0.0);
            foreach (var motorDeg in new[] { stepDeg, -stepDeg }) {
                foreach (var from in Places(latDeg, motorDeg)) {
                    foreach (var (alt, az) in new[] { (600.0, 0.0), (-600.0, 0.0), (0.0, 600.0), (0.0, -600.0), (420.0, 420.0), (-420.0, 420.0), (0.0, 0.0) }) {
                        foreach (var seconds in new[] { 8.0, 120.0 }) {
                            var turn = Judge(from, latDeg, motorDeg, motorDeg, seconds: seconds, axisOffArcmin: (alt, az), roll: roll);
                            var near = !roll && turn.Verdict == PolarAlignTurnVerdict.NotKnown;
                            Assert.That(turn.Verdict == PolarAlignTurnVerdict.AsTold || near, Is.True, $"{from} axis {alt}/{az}, {motorDeg}° in {seconds} s: {turn}");
                            if (roll) {
                                Assert.That(turn.MotorDeg, Is.EqualTo(motorDeg).Within(0.05), "the photos give the turn itself");
                                farthest = Math.Max(farthest, turn.AxisOffPoleDeg!.Value);
                            }
                            judged += near ? 0 : 1;
                        }
                    }
                }
            }
            Assert.That(judged, Is.GreaterThan(300));
            Assert.That(farthest, roll ? Is.EqualTo(10.0).Within(0.1) : Is.Zero, "the axis of the turn is the mount's: half the limit is left");
        }

        [TestCase(45.0)]
        [TestCase(-45.0)]
        public void From_Home_a_mount_twenty_eight_degrees_off_the_pole_still_passes_because_the_tube_shows_its_axis(double latDeg) {
            var home = GemGeometry.Home(latDeg < 0);

            var turn = Judge(home, latDeg, toldDeg: 10.0, motorDeg: 10.0, axisOffArcmin: (0.0, 2400.0), coneDeg: 1.0);

            Assert.That(turn.AxisOffPoleDeg, Is.GreaterThan(PolarAlignTurnJudge.MaxAxisOffPoleDeg));
            Assert.That(turn.Verdict, Is.EqualTo(PolarAlignTurnVerdict.AsTold));
        }

        [TestCase(10.0)]
        [TestCase(-30.0)]
        public void A_turn_the_other_way_is_told_from_one_as_told(double toldDeg) {
            foreach (var latDeg in new[] { 45.0, -45.0 }) {
                foreach (var roll in new[] { true, false }) {
                    var from = GemGeometry.CounterweightDown(-20.0, latDeg < 0 ? -20.0 : 20.0, latDeg < 0);
                    Assert.That(Judge(from, latDeg, toldDeg, -toldDeg, axisOffArcmin: (420.0, -420.0), roll: roll).Verdict,
                        Is.EqualTo(PolarAlignTurnVerdict.WrongWay), $"lat {latDeg}, roll {roll}");
                }
                Assert.That(Judge(GemGeometry.Home(latDeg < 0), latDeg, toldDeg, -toldDeg, coneDeg: 0.5).Verdict, Is.EqualTo(PolarAlignTurnVerdict.WrongWay));
            }
        }

        // Told, turned → the verdict, at the edges of the bounds.
        [TestCase(10.0, 2.0, PolarAlignTurnVerdict.TooLittle)]
        [TestCase(10.0, 3.3, PolarAlignTurnVerdict.AsTold)]
        [TestCase(10.0, 29.0, PolarAlignTurnVerdict.AsTold)]
        [TestCase(10.0, 40.0, PolarAlignTurnVerdict.TooFar)]
        [TestCase(-10.0, -40.0, PolarAlignTurnVerdict.TooFar)]
        [TestCase(5.0, 17.0, PolarAlignTurnVerdict.AsTold)] // a first look whose stop landed 4 s late at 3°/s
        [TestCase(5.0, 27.0, PolarAlignTurnVerdict.TooFar)]
        public void A_turn_far_from_the_told_size_is_told(double toldDeg, double turnedDeg, object verdict) {
            foreach (var roll in new[] { true, false }) {
                Assert.That(Judge(GemGeometry.CounterweightDown(-30.0, 20.0, south: false), 45.0, toldDeg, turnedDeg, roll: roll).Verdict, Is.EqualTo(verdict), $"roll {roll}");
            }
            Assert.That(Judge(GemGeometry.Home(south: false), 45.0, toldDeg, turnedDeg, coneDeg: 0.5).Verdict, Is.EqualTo(verdict), "from Home");
        }

        [Test]
        public void A_mount_that_stands_still_has_not_turned_whether_it_tracks_or_not([Values] bool tracks, [Values] bool roll) {
            var from = GemGeometry.CounterweightDown(-30.0, 20.0, south: false);

            // A minute between the photos, and the solver's roll a tenth of a degree off.
            var turn = Judge(from, 45.0, toldDeg: 10.0, motorDeg: 0.0, seconds: 60.0, roll: roll, tracks: tracks, rollErrorDeg: 0.1);

            Assert.That(turn.Verdict, Is.EqualTo(PolarAlignTurnVerdict.TooLittle), turn.ToString());
        }

        // The Dec axis moves too: how far, in a turn of how much. The tilt it gives the turn's axis is atan(Dec / turn).
        [TestCase(10.0, 6.7)]
        [TestCase(30.0, 20.0)]
        [TestCase(45.0, 30.0)]
        [TestCase(30.0, -20.0)]
        [TestCase(-30.0, 20.0)]
        public void A_Dec_axis_that_moves_during_the_turn_is_told_wherever_the_camera_looks(double turnDeg, double decDeg) {
            foreach (var latDeg in new[] { 45.0, -45.0 }) {
                foreach (var dec in new[] { 20.0, 60.0, 80.0 }) {
                    var from = GemGeometry.CounterweightDown(-30.0, latDeg < 0 ? -dec : dec, latDeg < 0);
                    var turn = Judge(from, latDeg, turnDeg, turnDeg, decDeg);
                    Assert.That(turn.Verdict, Is.EqualTo(PolarAlignTurnVerdict.OffAxis), $"lat {latDeg}, Dec {dec}: {turn}");
                }
                Assert.That(Judge(GemGeometry.Home(latDeg < 0), latDeg, turnDeg, turnDeg, decDeg, coneDeg: 0.5).Verdict,
                    Is.EqualTo(PolarAlignTurnVerdict.OffAxis), $"from Home, lat {latDeg}");
            }
            Assert.That(Judge(GemGeometry.CounterweightDown(-30.0, 10.0, south: false), 45.0, turnDeg, turnDeg, decDeg, roll: false).Verdict,
                Is.EqualTo(PolarAlignTurnVerdict.OffAxis), "without a roll, far from the pole");
        }

        [Test]
        public void A_Dec_axis_that_moves_alone_is_told_as_that_and_not_as_no_turn() {
            Assert.That(Judge(GemGeometry.Home(south: false), 45.0, toldDeg: 10.0, motorDeg: 0.0, decDeg: 10.0, coneDeg: 0.5).Verdict,
                Is.EqualTo(PolarAlignTurnVerdict.OffAxis));
            Assert.That(Judge(GemGeometry.CounterweightDown(-30.0, 20.0, south: false), 45.0, toldDeg: 10.0, motorDeg: 0.0, decDeg: 10.0, roll: false).Verdict,
                Is.EqualTo(PolarAlignTurnVerdict.OffAxis), "without a roll");
        }

        [Test]
        public void Without_a_roll_close_to_the_pole_nothing_is_judged() =>
            Assert.That(Judge(GemGeometry.Home(south: false), 45.0, toldDeg: 10.0, motorDeg: 40.0, coneDeg: 0.5, roll: false).Verdict,
                Is.EqualTo(PolarAlignTurnVerdict.NotKnown));

        [Test]
        public void A_roll_half_a_degree_off_fails_no_turn_of_the_smallest_step() {
            foreach (var roll in new[] { 0.5, -0.5 }) {
                foreach (var from in Places(45.0, 6.67)) {
                    var turn = Judge(from, 45.0, 6.67, 6.67, axisOffArcmin: (420.0, 420.0), rollErrorDeg: roll);
                    Assert.That(turn.Verdict, Is.EqualTo(PolarAlignTurnVerdict.AsTold), $"{from}: {turn}");
                }
            }
        }
    }
}
