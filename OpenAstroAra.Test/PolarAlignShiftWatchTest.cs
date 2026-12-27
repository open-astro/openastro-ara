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
using OpenAstroAra.Server.Services;
using OpenAstroAra.Test.PolarAlign;
using System;
using System.Collections.Generic;
using System.Linq;

namespace OpenAstroAra.Test {

    /// <summary>
    /// The watch that tells a knob turn from a turn of anything else (§45.8): on the recorded photos of the night it was built
    /// for, near the pole where the same slip does no harm, on a leaning tripod, and with a camera that turns in its holder.
    /// The photos come from <see cref="MountOfParts"/> at a made-up site; the readout and the effect are the daemon's own.
    /// </summary>
    [TestFixture]
    public class PolarAlignShiftWatchTest {

        private const double Lat = 45.0;
        private const double Lon = -75.0;
        private static readonly DateTimeOffset Stopped = new(2026, 12, 25, 4, 0, 0, TimeSpan.Zero);

        private readonly record struct Turned(double AltitudeArcmin, double AzimuthArcmin, double RollNoiseDeg = 0.0, double SlipArcmin = 0.0, double CameraDeg = 0.0, double SinkArcmin = 0.0);

        /// <summary>One adjust phase as the run sees it: the seed's photo, then a live photo for each entry (all counted from
        /// the seed), each compared with the readout and given to the watch.</summary>
        private static (List<int> Raised, List<(double Alt, double Az)> Effects, List<(double Alt, double Az)> ReadoutOff) Adjust(
                MountOfParts mount, IEnumerable<Turned> photos, IReadOnlyList<double?>? seedRolls = null) {
            var (rollOff, spreadDeg) = PolarAlignService.MedianAngle(seedRolls ?? [0.0, 0.0, 0.0]);
            var seed = mount.Photo(Stopped, Signed(rollOff!.Value));
            var axis = mount.AxisErrorArcmin;
            var pose = new PolarAlignCameraPose(seed.RaDegJnow, seed.DecDegJnow, seed.PositionAngleJnowDeg!.Value, Stopped);
            var pointing = PolarAlignGeometry.PointingAltAz(seed.RaDegJnow, seed.DecDegJnow, Lat, Lon, Stopped);
            var axisAt = PolarAlignGeometry.AxisAltAz(axis.Alt, axis.Az, Lat);
            var away = PolarAlignGeometry.SeparationDeg(axisAt.AzDeg, axisAt.AltDeg, pointing.AzDeg, pointing.AltDeg);
            var watch = new PolarAlignShiftWatch(spreadDeg!.Value * 60.0 * Math.Sin(away * Math.PI / 180.0), 3);
            var (raised, effects, off) = (new List<int>(), new List<(double, double)>(), new List<(double, double)>());
            var n = 0;
            foreach (var turned in photos) {
                var at = Stopped.AddSeconds(3.0 * (n + 1));
                var now = mount.Copy().SlipInRa(turned.SlipArcmin).TurnCamera(turned.CameraDeg)
                    .TurnKnobs(turned.AltitudeArcmin, turned.AzimuthArcmin).Sink(turned.SinkArcmin, towardAzDeg: 120.0);
                var s = now.Photo(at, turned.RollNoiseDeg);
                var readout = PolarAlignService.LiveReadout(axis.Alt, axis.Az, pointing, s.RaDegJnow, s.DecDegJnow, at, mount.Site);
                var effect = PolarAlignService.ShiftOfReadout(axis.Alt, axis.Az, pose,
                    new PolarAlignCameraPose(s.RaDegJnow, s.DecDegJnow, s.PositionAngleJnowDeg!.Value, at), readout, mount.Site);
                if (watch.Add(effect.AltArcmin, effect.AzArcmin)) {
                    raised.Add(n);
                }
                effects.Add(effect);
                off.Add((now.AxisErrorArcmin.Alt - readout.AltErrArcmin, now.AxisErrorArcmin.Az - readout.AzErrArcmin));
                n++;
            }
            return (raised, effects, off);
        }

        private static double Signed(double deg) => deg > 180.0 ? deg - 360.0 : deg;

        private static double Size((double Alt, double Az) v) => Math.Sqrt((v.Alt * v.Alt) + (v.Az * v.Az));

        private static MountOfParts Recorded((double Alt, double Az) seed) =>
            MountOfParts.With(Lat, Lon, seed, RecordedKnobRuns.HourAngleDeg, RecordedKnobRuns.DecDeg);

        private static IEnumerable<Turned> Knobs(IEnumerable<RecordedKnobRuns.Photo> photos) =>
            photos.Select(p => new Turned(p.AltitudeTurnArcmin, p.AzimuthTurnArcmin, p.RollDeg));

        // ── the night's own photos ───────────────────────────────────────────────────────────

        [Test]
        public void The_recorded_run_whose_axis_turned_under_the_knobs_raises_the_message_once_within_five_photos() {
            var (raised, effects, _) = Adjust(Recorded(RecordedKnobRuns.FirstSeed), Knobs(RecordedKnobRuns.First), RecordedKnobRuns.FirstSeedRolls);

            TestContext.Out.WriteLine($"raised at photo {string.Join(", ", raised)} of {effects.Count}; the last photo's effect {Size(effects[^1]):F1}′");
            Assert.That(raised, Has.Count.EqualTo(1), "once, and not again after each knob turn");
            Assert.That(raised[0], Is.InRange(RecordedKnobRuns.FirstPhotoAfterTheTurn, RecordedKnobRuns.FirstPhotoAfterTheTurn + 4));
            Assert.That(effects.Skip(RecordedKnobRuns.FirstPhotoAfterTheTurn).Average(Size), Is.EqualTo(25.0).Within(4.0),
                "what the check found the readout to be off by");
        }

        [Test]
        public void The_recorded_run_where_only_the_knobs_turned_never_raises_the_message() {
            var (raised, effects, _) = Adjust(Recorded(RecordedKnobRuns.SecondSeed), Knobs(RecordedKnobRuns.Second), RecordedKnobRuns.SecondSeedRolls);

            TestContext.Out.WriteLine($"the largest single photo: {effects.Max(Size):F1}′");
            Assert.That(raised, Is.Empty);
            Assert.That(effects.Max(Size), Is.GreaterThan(PolarAlignShiftWatch.FloorArcmin), "one photo alone is over the limit: the median is needed");
        }

        // ── the same slip where it does harm, and where it does not ──────────────────────────

        /// <summary>The first run's knob turns and the noise of its roll, on a mount whose axis turns by itself with the big turn.</summary>
        private static IEnumerable<Turned> FirstRunWithASlipOf(double arcmin) {
            var photos = RecordedKnobRuns.First;
            var settled = PolarAlignShiftWatch.Median(photos.Skip(RecordedKnobRuns.FirstPhotoAfterTheTurn).Select(p => p.RollDeg));
            return photos.Select((p, i) => i < RecordedKnobRuns.FirstPhotoAfterTheTurn
                ? new Turned(p.AltitudeTurnArcmin, p.AzimuthTurnArcmin, p.RollDeg)
                : new Turned(p.AltitudeTurnArcmin, p.AzimuthTurnArcmin, p.RollDeg - settled, SlipArcmin: arcmin));
        }

        [Test]
        public void The_same_slip_raises_the_message_far_from_the_pole_and_not_near_it_where_the_readout_stays_right() {
            var far = Adjust(Recorded(RecordedKnobRuns.FirstSeed), FirstRunWithASlipOf(5.5));
            var near = Adjust(MountOfParts.With(Lat, Lon, RecordedKnobRuns.FirstSeed, RecordedKnobRuns.HourAngleDeg, decDeg: 89.0), FirstRunWithASlipOf(5.5));

            TestContext.Out.WriteLine($"the readout is off by {Size(far.ReadoutOff[^1]):F2}′ far from the pole and {Size(near.ReadoutOff[^1]):F2}′ near it");
            Assert.That(Size(far.ReadoutOff[^1]), Is.GreaterThan(10.0));
            Assert.That(far.Raised, Has.Count.EqualTo(1));
            Assert.That(near.ReadoutOff.Max(Size), Is.LessThan(1.0), "the number on the screen is right within a minute of arc");
            Assert.That(near.Raised, Is.Empty);
        }

        [Test]
        public void The_effect_is_how_far_the_readout_is_from_the_axis_whatever_moved_the_whole_mount() {
            var mount = Recorded(RecordedKnobRuns.FirstSeed);
            var (_, effects, off) = Adjust(mount, [
                new(0, 0), new(-60, -80), new(30, 40), new(0, 0, SlipArcmin: 6), new(-60, -80, SlipArcmin: 6), new(-60, -80, SlipArcmin: -20), new(-60, -80, SinkArcmin: 15),
            ]);

            for (var i = 0; i < effects.Count; i++) {
                Assert.That(effects[i].Alt, Is.EqualTo(off[i].Alt).Within(0.02), $"altitude, photo {i}");
                Assert.That(effects[i].Az, Is.EqualTo(off[i].Az).Within(0.02), $"azimuth, photo {i}");
            }
            Assert.That(off.Take(3).Select(Size), Has.All.LessThan(0.02), "the knobs alone: the readout is right");
            Assert.That(off.Skip(3).Select(Size), Has.All.GreaterThan(10.0), "anything else: it is not");
        }

        // ── a tripod that leans, a camera that turns ─────────────────────────────────────────

        [Test]
        public void On_a_leaning_tripod_a_big_turn_raises_the_message_once_and_after_measuring_again_the_small_turns_raise_nothing() {
            MountOfParts Leaning((double Alt, double Az) error) => MountOfParts.With(Lat, Lon, error,
                RecordedKnobRuns.HourAngleDeg, RecordedKnobRuns.DecDeg, leanDeg: 2.0, leanTowardAzDeg: 0.0);
            // About a degree and a half on each knob, in twenty steps, with the night's noise; then the axis is measured again.
            var noise = RecordedKnobRuns.Second.Select(p => p.RollDeg).ToArray();
            var big = Adjust(Leaning((66.9, 91.6)), Enumerable.Range(1, 30).Select(i =>
                new Turned(-3.0 * Math.Min(i, 20), -4.5 * Math.Min(i, 20), noise[i % noise.Length])));
            var small = Adjust(Leaning((9.0, 7.0)), Enumerable.Range(1, 30).Select(i =>
                new Turned(-0.45 * Math.Min(i, 20), -0.5 * Math.Min(i, 20), noise[i % noise.Length])));

            TestContext.Out.WriteLine($"off by {Size(big.ReadoutOff[^1]):F1}′ after the big turns, {Size(small.ReadoutOff[^1]):F1}′ after the small ones");
            Assert.That(Size(big.ReadoutOff[^1]), Is.GreaterThan(PolarAlignShiftWatch.FloorArcmin));
            Assert.That(big.Raised, Has.Count.EqualTo(1));
            Assert.That(Size(small.ReadoutOff[^1]), Is.LessThan(2.0));
            Assert.That(small.Raised, Is.Empty);
        }

        [Test]
        public void A_camera_that_turns_in_its_holder_raises_the_message() {
            var (raised, _, _) = Adjust(Recorded(RecordedKnobRuns.SecondSeed),
                Enumerable.Range(0, 12).Select(i => new Turned(-10, -10, CameraDeg: i < 5 ? 0.0 : 1.0)));

            Assert.That(raised, Has.Count.EqualTo(1));
            Assert.That(raised[0], Is.InRange(5, 9));
        }

        // ── the watch by itself ──────────────────────────────────────────────────────────────

        [Test]
        public void Two_bad_photos_of_five_raise_nothing_and_a_third_does() {
            var watch = new PolarAlignShiftWatch(0.0, 3);
            foreach (var effect in new[] { 0.1, -0.1, 0.0, 30.0, 30.0, 0.1, 0.0, -0.1, 0.1 }) {
                Assert.That(watch.Add(effect, 0.0), Is.False);
            }
            Assert.That(Enumerable.Repeat(30.0, 3).Select(effect => watch.Add(0.0, effect)), Is.EqualTo(ThirdOfThree));
            Assert.That(watch.Add(0.0, 30.0), Is.False, "told once");
            Assert.That(watch.Shifted, Is.True, "and remembered");
        }

        private static readonly bool[] ThirdOfThree = { false, false, true };

        [Test]
        public void A_camera_whose_roll_is_noisy_needs_a_larger_shift() {
            // ±6′ from photo to photo: a median of 6′ may be chance, one of 40′ is not.
            static IEnumerable<double> Noisy(double shift) => Enumerable.Range(0, 20).Select(i => shift + (i % 2 == 0 ? 6.0 : -6.0));
            bool Raised(double shift, double referenceSpread) {
                var watch = new PolarAlignShiftWatch(referenceSpread, 3);
                return Noisy(shift).Aggregate(false, (seen, effect) => watch.Add(effect, 0.0) || seen);
            }

            Assert.That(Raised(6.0, 0.0), Is.False);
            Assert.That(Raised(80.0, 0.0), Is.True);
            // Quiet photos, but the measured point they are compared with was not sure of its roll.
            var quiet = new PolarAlignShiftWatch(referenceSpreadArcmin: 6.0, referencePhotos: 3);
            Assert.That(Enumerable.Repeat(12.0, 8).Select(effect => quiet.Add(effect, 0.0)), Has.All.False);
        }

        [Test]
        public void The_angle_of_a_point_is_the_median_of_its_photos_across_north() {
            var (median, spread) = PolarAlignService.MedianAngle([359.99, 0.02, null, 0.01]);

            Assert.That(median, Is.EqualTo(0.01).Within(1e-9));
            Assert.That(spread, Is.EqualTo(0.01528).Within(1e-4));
            Assert.That(PolarAlignService.MedianAngle([12.0]), Is.EqualTo(((double?)12.0, (double?)null)));
            Assert.That(PolarAlignService.MedianAngle([null, double.NaN]), Is.EqualTo(((double?)null, (double?)null)));
        }
    }
}
