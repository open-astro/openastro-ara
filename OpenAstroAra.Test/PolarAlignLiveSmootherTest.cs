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
using System;
using System.Collections.Generic;
using System.Linq;

namespace OpenAstroAra.Test {

    /// <summary>
    /// The live readout's rule (<see cref="PolarAlignLiveSmoother"/>): it follows a turning knob at once and averages only
    /// while the readings agree. Replayed on the raw readings of a real night (2026-12-21) and on made-up turns.
    /// </summary>
    [TestFixture]
    public class PolarAlignLiveSmootherTest {

        // Every live reading of the two runs of 2026-12-21 as the rig measured them, one frame each 1.8 s: altitude error,
        // azimuth error, ... (arcmin). The scope pointed low in the west, where solve noise in altitude reads 9 times over.
        private static readonly double[] FirstRun = {
            -8.53, 24.38,  -8.58, 24.34,  -8.48, 24.40,  -10.58, 23.44,  -9.13, 24.15,  -9.12, 24.16,  -8.85, 24.24,
            -8.55, 24.39,  -9.01, 24.22,  -9.08, 24.15,  -9.19, 24.11,  -9.54, 23.99,  -8.24, 24.50,  -8.94, 24.17,
            -10.26, 23.64,  -8.30, 24.44,  -9.27, 24.06,  -11.14, 9.60,  -12.05, 9.25,  -10.25, 9.90,  -10.77, 9.72,
            -10.24, 9.94,  -2.82, 12.42,  -11.70, 3.89,  -11.21, 4.12,  -11.00, 4.12,  -11.61, 3.96,  -12.72, -2.06,
            -13.07, -2.19,  -13.05, -2.19,  -12.90, -2.07,  -3.92, -1.47,  -3.82, -1.39,  -4.31, -1.63,  -3.45, -2.03,
            -2.78, -1.83,  -3.18, -1.87,  -3.10, -1.90,  -1.66, -1.72,  -1.93, -1.81,  -1.89, -1.80,  -1.69, -1.77,
            -0.38, -1.89,  -0.52, -1.93,  -0.52, -1.99,  -0.16, -1.81,  0.52, -1.86,  0.35, -1.92,  0.07, -2.02,  1.33, -1.94,
            1.31, -1.95,  1.18, -1.97,  1.03, -1.93,  1.65, -0.61,  1.15, -0.78,  1.08, 0.28,  1.02, 0.22,  0.87, 2.27,
            1.13, 2.35,  1.26, 2.38,  1.02, 2.25,  0.59, 2.41,  0.51, 2.43,  -0.16, 2.13,  0.51, 2.47,  0.74, 2.50,
            -1.08, 1.83,  0.52, 2.41,  1.01, 2.62,  0.65, 2.47,  0.13, 1.36,  -0.13, 1.27,  0.66, -0.01,  -0.11, -0.27,
            -0.17, -0.34,  -0.08, -1.35,  0.04, -1.36,  -0.05, -1.39,  0.11, -1.34,  -0.04, -1.38,  -0.73, -1.66,
            -1.49, -2.01,
        };

        private static readonly double[] SecondRun = {
            4.13, 4.17,  3.98, 4.13,  4.02, 4.12,  -5.35, 0.55,  -5.13, 0.58,  -6.07, 0.23,  -5.03, 0.59,  -5.59, 0.42,
            -6.12, 0.24,  -1.92, 0.81,  -2.11, 0.59,  -2.52, 0.44,  -2.50, 0.45,  -2.38, 0.49,  -1.04, 0.45,  -1.27, 0.37,
            -1.26, 0.40,  -1.15, 0.42,  -0.37, 0.69,  -1.06, 0.40,  -1.26, 0.31,  -1.30, 0.31,  -1.41, 0.28,  -0.69, 0.55,
            -0.98, 0.33,  -1.09, 0.30,  -1.03, 0.32,  -0.92, 0.35,  -0.95, 0.33,  -0.75, 0.35,  -0.11, 0.65,  -0.41, 0.38,
            -0.58, 0.34,  -0.74, 0.28,  -0.58, 0.33,  -2.54, -0.51,  -0.47, -0.03,  -2.30, -0.70,  -2.47, -0.77,
            -2.40, -0.75,  -2.51, -0.77,  -2.56, -0.80,  -2.41, -0.88,  -1.85, -0.52,  -1.72, -0.41,  -3.10, -1.03,
            3.78, -0.45,  3.73, -0.46,  4.53, -0.15,  4.41, -0.43,  4.53, -0.39,  4.41, -0.50,  3.14, -0.39,  2.38, -0.21,
            2.20, -0.29,  2.11, -0.31,  2.80, 0.41,  2.13, -0.37,  0.57, -0.41,  0.65, -0.22,  0.51, -0.26,  0.18, -0.36,
            0.23, -0.44,  -0.74, -0.52,  -0.70, -0.31,  -0.89, -0.37,  -0.46, -0.21,  -2.60, -1.15,  -2.74, -1.69,
            -1.96, -1.26,  -1.82, -1.20,  -1.97, -1.24,  -1.82, -1.19,  -1.87, -1.20,  -2.09, -1.30,  -2.14, -1.30,
            -2.17, -1.33,  -2.07, -1.31,  -1.96, -1.28,  -2.35, -1.40,
        };

        private static (double Alt, double Az)[] Readings(double[] flat) =>
            flat.Chunk(2).Select(p => (p[0], p[1])).ToArray();

        private static double Apart(PolarAlignLiveSmoother.Readout shown, (double Alt, double Az) raw) =>
            Math.Sqrt(Math.Pow(shown.AltArcmin - raw.Alt, 2) + Math.Pow(shown.AzArcmin - raw.Az, 2));

        private static List<PolarAlignLiveSmoother.Readout> Replay(IEnumerable<(double Alt, double Az)> readings) {
            var smoother = new PolarAlignLiveSmoother();
            return readings.Select(r => smoother.Add(r.Alt, r.Az)).ToList();
        }

        [System.Diagnostics.CodeAnalysis.SuppressMessage("Security", "CA5394:Do not use insecure randomness",
            Justification = "Seeded synthetic solve noise for a repeatable test, not security.")]
        private static double Gauss(Random rng) =>
            Math.Sqrt(-2.0 * Math.Log(1.0 - rng.NextDouble())) * Math.Cos(2.0 * Math.PI * rng.NextDouble());

        /// <summary>Readings of a knob turned at <paramref name="perPhoto"/> arcmin a photo from 5′ on, with noise.</summary>
        private static (double Alt, double Az)[] Turn(double perPhoto, double noise, int photos, int seed) {
            var rng = new Random(seed);
            return Enumerable.Range(0, photos).Select(i => (5.0 - (perPhoto * i) + (noise * Gauss(rng)), 1.0 + (noise * Gauss(rng)))).ToArray();
        }

        // ── the real night ───────────────────────────────────────────────────────────────────

        // The 8-reading mean it replaces was over 1′ from the frame's own reading 24 and 10 times, by up to 2.84′.
        [TestCase(1)]
        [TestCase(2)]
        public void On_the_real_nights_readings_the_number_shown_stays_with_the_scope(int run) {
            var readings = Readings(run == 1 ? FirstRun : SecondRun);
            var shown = Replay(readings);

            Assert.That(shown.Zip(readings, Apart), Has.All.LessThan(1.0), "no value shown is 1′ from its own frame's reading");
            Assert.That(shown.Select(r => r.SigmaArcmin), Has.All.GreaterThan(0.0).And.All.LessThan(3.0), "every value has its ±, from the first on");
            Assert.That(shown.Where(r => r.Steady).Select(r => r.Samples), Has.All.GreaterThanOrEqualTo(PolarAlignLiveSmoother.SteadySamples));
            Assert.That(shown.Count(r => r.Steady), Is.GreaterThanOrEqualTo(5), "the readout does settle between the turns");
        }

        // ── turning knobs ────────────────────────────────────────────────────────────────────

        [TestCase(0.0)]
        [TestCase(0.1)]
        [TestCase(0.2)]
        public void A_slow_steady_turn_is_followed_and_is_not_called_steady(double noise) {
            // 0.2′ a photo: about 0.1′ a second. The old mean trailed it by 0.7′ and called it steady.
            var (steady, all, far) = (0, 0, 0);
            for (var seed = 0; seed < 200; seed++) {
                var readings = Turn(0.2, noise, 40, seed);
                var shown = Replay(readings);
                steady += shown.Count(r => r.Steady);
                far += Enumerable.Range(0, shown.Count).Count(i => Math.Abs(shown[i].AltArcmin - (5.0 - (0.2 * i))) > 0.8);
                all += shown.Count;
            }

            TestContext.Out.WriteLine($"noise {noise}′: steady {100.0 * steady / all:F1}% of a 0.2′-a-photo turn, over 0.8′ off {100.0 * far / all:F1}%");
            Assert.That((double)steady / all, Is.LessThanOrEqualTo(noise == 0.0 ? 0.0 : 0.03), "steady during a slow turn");
            Assert.That((double)far / all, Is.LessThanOrEqualTo(0.02), "the number trails the knob by half a dozen photos at most");
        }

        [Test]
        public void A_fast_turn_is_shown_as_it_is_from_its_first_photo() {
            // 1.5′ a second: 2.7′ a photo, after ten photos of still knobs.
            var still = Enumerable.Range(0, 10).Select(i => (5.0 + (i % 2 == 0 ? 0.05 : -0.05), 1.0));
            var turn = Enumerable.Range(1, 8).Select(i => (5.0 - (2.7 * i), 1.0)).ToArray();
            var shown = Replay(still.Concat(turn)).Skip(10).ToArray();

            Assert.That(shown.Select(r => r.AltArcmin), Is.EqualTo(turn.Select(t => t.Item1)).Within(1e-9));
            Assert.That(shown.Select(r => r.Steady), Has.All.False);
            Assert.That(shown[0].Confirmed, Is.False, "one reading out of line may still be a bad solve");
            Assert.That((shown[1].Confirmed, shown[1].Restarted, shown[1].Samples), Is.EqualTo((true, true, 1)), "the second one is a knob");
        }

        [Test]
        public void A_half_arcminute_turn_shows_in_full_within_two_photos() {
            var readings = Enumerable.Range(0, 10).Select(i => (2.0 + (i % 2 == 0 ? 0.05 : -0.05), 0.0))
                .Concat(Enumerable.Range(0, 4).Select(i => (1.5 + (i % 2 == 0 ? 0.05 : -0.05), 0.0)));

            var shown = Replay(readings).Skip(10).ToArray();

            Assert.That(shown.Select(r => r.AltArcmin), Has.All.EqualTo(1.5).Within(0.06), "it took the 8-reading mean eight photos");
        }

        /// <summary>A knob turned in steps between photos, <paramref name="first"/> arcmin and each next one
        /// <paramref name="shrink"/> times the last, with 2 or 3 photos at each stop: where it stood, and what was read.</summary>
        [System.Diagnostics.CodeAnalysis.SuppressMessage("Security", "CA5394:Do not use insecure randomness",
            Justification = "Seeded synthetic knob turns for a repeatable test, not security.")]
        private static (double[] Truth, (double Alt, double Az)[] Readings) Nudges(double first, double shrink, double noise, int seed) {
            var rng = new Random(seed);
            var truth = new List<double>();
            var (at, step) = (40.0, first);
            for (var stop = 0; stop < 12; stop++) {
                truth.AddRange(Enumerable.Repeat(at, 2 + rng.Next(2)));
                at -= step;
                step *= shrink;
            }
            return (truth.ToArray(), truth.Select(t => (t + (noise * Gauss(rng)), 1.0 + (noise * Gauss(rng)))).ToArray());
        }

        // Turn, pause, turn. With the turns counted as noise, over half of these photos showed a number over 1′ off; the
        // 8-reading mean had 0, 1, 6 and 36% (single readings with 0.4′ of noise are over 1′ off 4% of the time themselves).
        [TestCase(5.0, 1.0, 0.1, 0.002)]
        [TestCase(10.0, 0.8, 0.1, 0.002)]
        [TestCase(5.0, 1.0, 0.4, 0.01)]
        [TestCase(10.0, 0.8, 0.4, 0.04)]
        public void Nudges_with_short_pauses_are_each_followed(double first, double shrink, double noise, double overTheReadings) {
            var (all, over, rawOver) = (0, 0, 0);
            for (var seed = 0; seed < 500; seed++) {
                var (truth, readings) = Nudges(first, shrink, noise, seed);
                var shown = Replay(readings);
                all += truth.Length;
                over += Enumerable.Range(0, truth.Length).Count(i => Apart(shown[i], (truth[i], 1.0)) > 1.0);
                rawOver += readings.Zip(truth).Count(p => Math.Sqrt(Math.Pow(p.First.Alt - p.Second, 2) + Math.Pow(p.First.Az - 1.0, 2)) > 1.0);
            }

            TestContext.Out.WriteLine($"{first}′ × {shrink}, noise {noise}′: over 1′ off {100.0 * over / all:F1}%, single readings {100.0 * rawOver / all:F1}%");
            Assert.That((double)over / all, Is.LessThanOrEqualTo(((double)rawOver / all) + overTheReadings));
        }

        [Test]
        public void After_several_nudges_the_number_is_the_knobs_and_it_settles_as_fast_as_after_one() {
            static double Jitter(int i) => i % 2 == 0 ? 0.05 : -0.05;
            var stops = Enumerable.Range(0, 6).SelectMany(n => Enumerable.Repeat(25.0 - (5.0 * n), 3)).ToArray();
            var shown = Replay(stops.Concat(Enumerable.Repeat(0.0, 5)).Select((t, i) => (t + Jitter(i), 1.0)));

            Assert.That(shown.Take(stops.Length).Zip(stops, (r, t) => Math.Abs(r.AltArcmin - t)), Has.All.LessThan(0.06));
            Assert.That(shown[^1].Steady, Is.True, "the eighth photo at the last stop");
            Assert.That(shown.FindIndex(r => r.Steady), Is.LessThanOrEqualTo(stops.Length - 3 + 5), "the first photo out of line, then five that agree");
        }

        // ── still knobs ──────────────────────────────────────────────────────────────────────

        [Test]
        public void On_still_knobs_the_readings_are_averaged_and_the_readout_is_steady() {
            var smoother = new PolarAlignLiveSmoother();
            var rng = new Random(5);
            var (raw, shown) = (new List<double>(), new List<PolarAlignLiveSmoother.Readout>());
            for (var i = 0; i < 1000; i++) {
                var alt = 0.4 + (0.2 * Gauss(rng));
                raw.Add(alt - 0.4);
                shown.Add(smoother.Add(alt, -0.3 + (0.2 * Gauss(rng))));
            }
            static double Rms(IEnumerable<double> v) => Math.Sqrt(v.Average(x => x * x));

            Assert.That(Rms(shown.Select(r => r.AltArcmin - 0.4)), Is.LessThan(0.7 * Rms(raw)), "the shown value is quieter than a reading");
            Assert.That(shown.Count(r => r.Steady) / 1000.0, Is.GreaterThan(0.8));
            Assert.That(shown.Count(r => r.Restarted), Is.LessThan(15), "noise is hardly ever taken for a knob");
        }

        [Test]
        public void A_lone_bad_reading_is_shown_unconfirmed_and_gone_with_the_next_photo() {
            var smoother = new PolarAlignLiveSmoother();
            PolarAlignLiveSmoother.Readout before = default;
            for (var i = 0; i < 8; i++) {
                before = smoother.Add(1.0 + (i % 2 == 0 ? 0.05 : -0.05), 2.0);
            }
            Assert.That((before.Steady, before.Confirmed), Is.EqualTo((true, true)));

            var bad = smoother.Add(3.5, 2.0);
            var after = smoother.Add(1.0, 2.0);

            Assert.That((bad.AltArcmin, bad.Samples, bad.Steady, bad.Confirmed, bad.Restarted), Is.EqualTo((3.5, 1, false, false, false)));
            Assert.That(after.AltArcmin, Is.EqualTo(1.0).Within(0.03), "the bad reading is not in the mean");
            Assert.That((after.Samples, after.Steady, after.Confirmed), Is.EqualTo((PolarAlignLiveSmoother.Window, true, true)));
        }

        [Test]
        public void Readings_that_get_noisier_are_averaged_again_and_not_taken_for_turns_for_good() {
            // Seeing goes from 0.1′ to 1′. Leaving the turns' part out of the noise altogether keeps the old noise for good:
            // nearly every photo then "confirms" a turn (over half of the numbers over 1′ off, as single readings nearly are).
            var (all, over) = (0, 0);
            for (var seed = 0; seed < 300; seed++) {
                var rng = new Random(seed);
                var shown = Replay(Enumerable.Range(0, 90).Select(i => i < 30 ? 0.1 : 1.0).Select(n => (n * Gauss(rng), n * Gauss(rng))));
                all += 60;
                over += shown.Skip(30).Count(r => Apart(r, (0.0, 0.0)) > 1.0);
            }

            Assert.That((double)over / all, Is.LessThan(0.40));
        }

        [Test]
        public void Any_number_of_readings_out_of_line_on_alternate_sides_can_come_before_a_turn() {
            var smoother = new PolarAlignLiveSmoother();
            for (var i = 0; i < 4; i++) {
                smoother.Add(0.0, 0.0);
            }
            // Each three times as far as the last, so the noise never catches up; more of them than the noise is worked out from.
            var far = 10.0;
            for (var i = 0; i < PolarAlignLiveSmoother.NoiseValues + 5; i++) {
                far *= -3.0;
                Assert.That(smoother.Add(far, 0.0).Confirmed, Is.False);
            }

            var turned = smoother.Add(far, 0.0);

            Assert.That((turned.AltArcmin, turned.Restarted, turned.Confirmed), Is.EqualTo((far, true, true)));
        }

        [Test]
        public void Two_bad_readings_on_opposite_sides_are_not_a_knob_turn() {
            var smoother = new PolarAlignLiveSmoother();
            for (var i = 0; i < 8; i++) {
                smoother.Add(1.0, 2.0);
            }

            smoother.Add(2.0, 2.0);
            var other = smoother.Add(0.0, 2.0);
            var after = smoother.Add(1.0, 2.0);

            Assert.That((other.Restarted, other.Confirmed), Is.EqualTo((false, false)));
            Assert.That((after.AltArcmin, after.Confirmed), Is.EqualTo((1.0, true)));
        }

        // ── the ± and the clearing ───────────────────────────────────────────────────────────

        [Test]
        public void The_first_reading_already_has_a_sigma() {
            var first = new PolarAlignLiveSmoother().Add(4.0, -2.0);

            Assert.That((first.AltArcmin, first.AzArcmin, first.Samples, first.Steady, first.Confirmed), Is.EqualTo((4.0, -2.0, 1, false, true)));
            Assert.That(first.SigmaArcmin, Is.EqualTo(PolarAlignLiveSmoother.StartNoiseArcmin * Math.Sqrt(2)).Within(1e-9));
        }

        [Test]
        public void After_a_motor_move_no_earlier_reading_counts_and_a_held_one_is_forgotten() {
            var smoother = new PolarAlignLiveSmoother();
            for (var i = 0; i < 12; i++) {
                smoother.Add(6.0 + (i % 2 == 0 ? 0.02 : -0.02), 0.0);
            }
            smoother.Add(3.0, 0.0); // held

            smoother.ClearWindow();
            var moved = smoother.Add(1.0, 0.0);
            var next = smoother.Add(1.0, 0.0);

            Assert.That((moved.AltArcmin, moved.Samples, moved.Restarted, moved.Confirmed), Is.EqualTo((1.0, 1, false, true)));
            Assert.That(next.Samples, Is.EqualTo(2));
            Assert.That(moved.SigmaArcmin, Is.LessThan(0.1), "how quiet the readings are is still known");

            smoother.Reset();
            Assert.That(smoother.Add(1.0, 0.0).SigmaArcmin, Is.GreaterThan(0.3), "a new seed starts from nothing");
        }
    }
}
