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
using System.Linq;

namespace OpenAstroAra.Test {

    /// <summary>
    /// The axis fitted to where the photos point against the axis their own turn shows
    /// (<see cref="PolarAlignService.AxisOfPhotoTurns"/>, #2519): on two measurements of a tester's rig, and on made-up mounts that
    /// are bolted tight. The recorded photos stand at a made-up site and hour, so only the size of an error is compared, not
    /// its direction.
    /// </summary>
    [TestFixture]
    public class PolarAlignCameraBendsTest {

        private static readonly DateTimeOffset Began = new(2026, 12, 1, 3, 0, 0, TimeSpan.Zero);
        private static SiteSettingsDto SiteAt(double latDeg) => new("site", latDeg, 0.0, 0, "UTC", false, 0, 4, 2.0, "astronomical");

        private static List<(PolarAlignSolveOutcome S, DateTimeOffset At)> Photos(params (double Ra, double Dec, double Roll, double Seconds)[] photos) =>
            photos.Select(p => (new PolarAlignSolveOutcome(true, p.Ra, p.Dec, SigmaArcsec: 0.5, Solves: 3, PositionAngleJnowDeg: (p.Roll + 360.0) % 360.0),
                Began.AddSeconds(p.Seconds))).ToList();

        // The first part of the repeat test of 2026-12-31: a guide scope that bent, the mount 21′ off by its photos, its drift and the main camera.
        private static List<(PolarAlignSolveOutcome S, DateTimeOffset At)> BentNight => Photos(
            (122.57425, 89.04893, 0.0, 0.0), (141.99139, 89.06188, -10.9017, 19.7), (160.99499, 89.07729, -22.2889, 39.5));

        // The same rig the night before, everything tight.
        private static List<(PolarAlignSolveOutcome S, DateTimeOffset At)> TightNight => Photos(
            (79.5421, 89.86266, 0.0, 0.0), (114.44206, 89.85777, 4.7138, 18.7), (147.26518, 89.84509, 7.3937, 37.2));

        private static (double Total, double Sigma, PolarAlignService.PhotoAxis Photos) Measured(List<(PolarAlignSolveOutcome S, DateTimeOffset At)> points, double turnDeg, SiteSettingsDto site) {
            var north = site.LatitudeDeg > 0;
            var (axis, _, _) = PolarAlignService.FitPointsOrFail(points, Enumerable.Repeat(turnDeg, points.Count - 1).ToArray(), north, site);
            var sigma = PolarAlignService.FitUncertaintyFor(points, north, site).TotalSigmaArcmin;
            var (alt, az) = PolarAlignGeometry.AxisError(axis.RaDeg, axis.DecDeg, site.LatitudeDeg, site.LongitudeDeg, points[^1].At);
            return (Total(alt, az), sigma, PolarAlignService.AxisOfPhotoTurns(points, (alt, az, sigma), site)!.Value);
        }

        private static double Total(double alt, double az) => Math.Sqrt((alt * alt) + (az * az));

        [Test]
        public void The_recorded_night_whose_guide_scope_bent_is_seen_and_the_photos_turn_has_the_true_size() {
            var (fit, sigma, photos) = Measured(BentNight, 30.0, SiteAt(45.0));

            TestContext.Out.WriteLine($"fit {fit:F2}′ ± {sigma:F2}′; {photos}");
            Assert.That(PolarAlignService.VerdictFor(PolarAlignService.RatedErrorArcmin(fit, sigma)), Is.EqualTo("good"), "what Ara said that night");
            Assert.That(photos.CameraMoves, Is.True);
            Assert.That(Total(photos.AltArcmin, photos.AzArcmin), Is.EqualTo(21.6).Within(1.5), "the air lifts a made-up site's pole otherwise");
            Assert.That(photos.SigmaArcmin, Is.InRange(2.0, 6.0));
        }

        [Test]
        public void The_recorded_night_with_everything_tight_agrees_with_itself() {
            var (_, _, photos) = Measured(TightNight, 30.0, SiteAt(45.0));

            TestContext.Out.WriteLine(photos.ToString());
            Assert.That(photos.CameraMoves, Is.False);
            Assert.That(photos.GapArcmin, Is.LessThan(PolarAlignService.CameraBendsMinArcmin / 2.0));
        }

        // From Home the camera looks along the axis; a start from here may look anywhere.
        [Test]
        public void A_tight_camera_is_never_said_to_move_wherever_it_looks(
                [Values(45.0, 25.0, -35.0)] double latDeg, [Values(0.1, 0.8, 5.0, 40.0, 70.0)] double coneDeg,
                [Values(20.0, 60.0, 90.0)] double spreadDeg, [Values(3, 4)] int count) {
            var south = latDeg < 0;
            foreach (var (altOff, azOff) in new[] { (0.0, 0.0), (300.0, -200.0), (-15.0, 40.0) }) {
                foreach (var rollOffDeg in new[] { 0.0, 0.02 }) {
                    var points = new List<(PolarAlignSolveOutcome S, DateTimeOffset At)>();
                    for (var i = 0; i < count; i++) {
                        var at = Began.AddSeconds(20.0 * i);
                        // From one side of the meridian to the other: all of it over the ground.
                        var mount = MountOfParts.With(latDeg, 0.0, (altOff, azOff), haDeg: (south ? -0.5 : 0.5) * spreadDeg, decDeg: south ? coneDeg - 90.0 : 90.0 - coneDeg)
                            .SlipInRa(60.0 * spreadDeg * i / (count - 1));
                        // The rolls are off to one side and the other, as much as solves scatter.
                        points.Add((mount.Photo(at, i % 2 == 0 ? rollOffDeg : -rollOffDeg) with { SigmaArcsec = 0.5, Solves = 3 }, at));
                    }
                    var (_, _, photos) = Measured(points, spreadDeg / (count - 1), SiteAt(latDeg));
                    Assert.That(photos.CameraMoves, Is.False, $"axis {altOff}′ {azOff}′, roll off {rollOffDeg}°: {photos}");
                }
            }
        }

        [Test]
        public void Photos_without_a_roll_cannot_be_compared() {
            var points = BentNight;
            points[1] = (points[1].S with { PositionAngleJnowDeg = null }, points[1].At);

            Assert.That(PolarAlignService.AxisOfPhotoTurns(points, (4.1, 2.0, 0.1), SiteAt(45.0)), Is.Null);
        }
    }
}
