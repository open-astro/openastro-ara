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

namespace OpenAstroAra.Test {

    /// <summary>#1311 — the polar alignment residual fitted from a guided run's Dec drift.</summary>
    [TestFixture]
    public class PaResidualEstimatorTest {

        private const double ScaleArcsec = 2.0;    // guide camera ″/px
        private const double FrameSec = 2.0;
        private const double MinMovePx = 0.25;     // the guider sends no Dec pulse below this

        /// <summary>The star drifts at <paramref name="driftPxPerSec"/> under Gaussian centroid noise; the guider sends
        /// no Dec pulse.</summary>
        private static void Drift(PaResidualEstimator estimator, double driftPxPerSec, int frames, double noisePx,
                uint seed = 1311, double startSec = 0, double startOffsetPx = 0) {
            var noise = new Noise(seed);
            for (var k = 0; k < frames; k++) {
                estimator.Add(startSec + k * FrameSec, startOffsetPx + driftPxPerSec * k * FrameSec + noise.Gaussian() * noisePx, 0);
            }
        }

        /// <summary>
        /// Five minutes on a mount whose Dec gears have <paramref name="slackArcsec"/> of play, all of it still to be taken
        /// up towards the North, under a guider that corrects every offset past <see cref="MinMovePx"/>. A pulse first
        /// turns the gears through the play and only then moves the star.
        /// </summary>
        private static PaResidualFit? GuideWithSlack(double polarErrorArcmin, double slackArcsec, uint seed) {
            const double scaleArcsec = 3.87, ratePxPerMs = 0.0018; // the 2026-12-31 rig: about 7″/s, half sidereal speed
            var estimator = new PaResidualEstimator();
            var noise = new Noise(seed);
            var driftPxPerSec = -polarErrorArcmin / PaResidualEstimator.ArcminPerArcsecPerMin / 60 / scaleArcsec;
            double star = 0, gear = 0, slack = slackArcsec / scaleArcsec;
            for (var t = 0.0; t <= 300; t += FrameSec) {
                var raw = star + noise.Gaussian() * 0.1;
                var move = Math.Abs(raw) > MinMovePx ? -raw : 0;
                estimator.Add(t, raw, move / ratePxPerMs); // North positive
                var turned = Math.Clamp(gear + move, 0, slack);
                star += move - (turned - gear) + driftPxPerSec * FrameSec;
                gear = turned;
            }
            return estimator.Fit(scaleArcsec);
        }

        // Deterministic Gaussian centroid noise (Box–Muller over a tiny LCG: System.Random trips CA5394,
        // and this is test-only pseudo-noise), reproducible across runs and platforms.
        private sealed class Noise(uint seed) {
            private uint _state = seed;
            private double Next() {
                _state = (_state * 1664525u) + 1013904223u;
                return (_state >> 8) / (double)(1 << 24);
            }
            public double Gaussian() => Math.Sqrt(-2.0 * Math.Log(1.0 - Next())) * Math.Cos(2.0 * Math.PI * (1.0 - Next()));
        }

        [Test]
        public void The_drift_to_error_factor_is_one_over_the_sidereal_rate() {
            // ε = v / ω: 1″/min of Dec drift is 3.809′ of polar axis error; PHD2's 3.8197 uses a solar day.
            var factor = PaResidualEstimator.ArcminPerArcsecPerMin;
            Assert.That(factor, Is.EqualTo(3.8093).Within(0.0005));
            Assert.That(factor / 3.8197, Is.EqualTo(1).Within(0.003));
        }

        [Test]
        public void A_run_without_a_Dec_pulse_reads_the_stars_own_drift() {
            var estimator = new PaResidualEstimator();
            const double drift = 0.02; // px/s → 0.02 × 60 × 2 = 2.4″/min → 9.14′
            Drift(estimator, drift, frames: 150, noisePx: 0.3);

            var fit = estimator.Fit(ScaleArcsec);

            Assert.That(fit, Is.Not.Null);
            Assert.That(fit!.Value.DriftArcsecPerMin, Is.EqualTo(2.4).Within(0.1));
            Assert.That(fit.Value.PaErrorMinArcmin, Is.EqualTo(2.4 * PaResidualEstimator.ArcminPerArcsecPerMin).Within(0.4));
            Assert.That(fit.Value.UncertaintyArcmin, Is.LessThan(0.5));
            Assert.That(fit.Value.Frames, Is.EqualTo(150));
            Assert.That(fit.Value.QuietSeconds, Is.EqualTo(149 * FrameSec).Within(1e-9));
        }

        [TestCase(0.0, 0.0)]
        [TestCase(0.0, 25.0)]
        [TestCase(4.0, 0.0)]
        [TestCase(4.0, 25.0)]
        [TestCase(18.0, 0.0)]
        [TestCase(18.0, 25.0)]
        public void Pulses_the_gears_swallow_are_never_read_as_polar_error(double trueArcmin, double slackArcsec) {
            // #2524 — with 25″ of play the pulses alone would read a true 0′ as up to 27′ and a true 4′ as up to 29′.
            var figures = new List<double>();
            for (uint seed = 1; seed <= 40; seed++) {
                if (GuideWithSlack(trueArcmin, slackArcsec, seed) is PaResidualFit fit) {
                    figures.Add(fit.PaErrorMinArcmin);
                }
            }
            if (trueArcmin > 10) {
                Assert.That(figures, Is.Empty, "the pulses come too often for a quiet stretch: no figure");
                return;
            }
            Assert.That(figures, Has.Count.GreaterThan(20), "a good alignment still gets its figure");
            Assert.That(figures, Has.All.LessThan(trueArcmin + 3));
            Assert.That(figures, Has.All.GreaterThan(trueArcmin - 3));
        }

        [Test]
        public void A_pulse_between_two_quiet_stretches_is_not_drift_and_its_two_frames_are_left_out() {
            // The star sits still, a pulse throws it 3 px, and it sits still again. The frame after the pulse is caught on the way.
            var estimator = new PaResidualEstimator();
            for (var k = 0; k < 100; k++) {
                estimator.Add(k * FrameSec, k <= 50 ? 0 : k == 51 ? 1.2 : 3, k == 50 ? 400 : 0);
            }

            var fit = estimator.Fit(ScaleArcsec);

            Assert.That(fit, Is.Not.Null);
            Assert.That(fit!.Value.PaErrorMinArcmin, Is.EqualTo(0).Within(1e-9));
            Assert.That(fit.Value.Frames, Is.EqualTo(98), "without the frame that set off the pulse and the one after it");
            Assert.That(fit.Value.QuietSeconds, Is.EqualTo(49 * FrameSec + 47 * FrameSec).Within(1e-9));
        }

        [Test]
        public void Stretches_shorter_than_half_a_minute_give_no_figure_however_many_there_are() {
            var estimator = new PaResidualEstimator();
            for (var k = 0; k < 300; k++) {
                estimator.Add(k * FrameSec, 0.01 * (k % 15), k % 15 == 14 ? -40 : 0); // 24 s between two pulses' frames
            }

            Assert.That(estimator.SampleSeconds, Is.GreaterThan(500));
            Assert.That(estimator.HasDecPulses, Is.True);
            Assert.That(estimator.Fit(ScaleArcsec), Is.Null);
        }

        [Test]
        public void A_drift_south_reads_as_the_same_error() {
            var estimator = new PaResidualEstimator();
            Drift(estimator, -0.01, frames: 150, noisePx: 0.2);

            var fit = estimator.Fit(ScaleArcsec)!.Value;

            Assert.That(fit.DriftArcsecPerMin, Is.EqualTo(-1.2).Within(0.1));
            Assert.That(fit.PaErrorMinArcmin, Is.EqualTo(1.2 * PaResidualEstimator.ArcminPerArcsecPerMin).Within(0.4));
        }

        [Test]
        public void A_dither_between_segments_does_not_read_as_drift() {
            // The dither moves the lock position 6 px: each segment gets its own intercept.
            var estimator = new PaResidualEstimator();
            Drift(estimator, 0.01, frames: 60, noisePx: 0.2, seed: 1);
            estimator.Break();
            Drift(estimator, 0.01, frames: 60, noisePx: 0.2, seed: 2, startSec: 200, startOffsetPx: 6);

            var fit = estimator.Fit(ScaleArcsec)!.Value;

            Assert.That(fit.DriftArcsecPerMin, Is.EqualTo(1.2).Within(0.15));
            Assert.That(fit.QuietSeconds, Is.EqualTo(2 * 59 * FrameSec).Within(1e-9), "the settle gap is not sampled");
        }

        [Test]
        public void Good_alignment_reads_near_zero_with_an_honest_uncertainty() {
            var estimator = new PaResidualEstimator();
            Drift(estimator, 0, frames: 150, noisePx: 0.4);

            var fit = estimator.Fit(ScaleArcsec)!.Value;

            Assert.That(fit.PaErrorMinArcmin, Is.LessThan(3 * fit.UncertaintyArcmin + 0.05));
            Assert.That(fit.UncertaintyArcmin, Is.GreaterThan(0));
        }

        [Test]
        public void A_lost_star_closes_the_segment_and_short_segments_are_left_out() {
            var estimator = new PaResidualEstimator();
            estimator.Add(0, 0.1, 0);
            estimator.Add(2, 0.2, 0);
            estimator.Add(4, double.NaN, 0); // lost star
            Drift(estimator, 0.01, frames: 30, noisePx: 0.1, startSec: 10);

            Assert.That(estimator.Frames, Is.EqualTo(30), "the 2-frame segment before the loss carries no slope");
        }

        [Test]
        public void No_fit_without_a_scale_or_two_minutes_without_a_Dec_pulse() {
            var estimator = new PaResidualEstimator();
            Drift(estimator, 0.01, frames: 60, noisePx: 0.1);
            Assert.That(estimator.Fit(ScaleArcsec), Is.Null, "118 s is too short");

            estimator.Add(60 * FrameSec, 1.2, 0);
            Assert.That(estimator.Fit(0), Is.Null);
            Assert.That(estimator.Fit(ScaleArcsec), Is.Not.Null);
        }
    }

    /// <summary>#1311 — when a guided run is sampled for the polar alignment residual.</summary>
    [TestFixture]
    public class PaResidualTrackerTest {

        private static PaResidualTracker NewTracker() => new(targetSeconds: 60, minSeconds: 20, progressEverySeconds: 10);

        private static PaResidualAction Frames(PaResidualTracker tracker, double fromSec, double toSec) {
            var last = PaResidualAction.None;
            for (var t = fromSec; t <= toSec; t += 2) {
                var action = tracker.OnStep(t, 0.1, 0);
                if (action != PaResidualAction.None) {
                    last = action;
                }
            }
            return last;
        }

        [Test]
        public void A_run_measures_its_first_target_seconds_then_stops_sampling() {
            var tracker = NewTracker();
            Assert.That(tracker.OnMarker("guiding_started"), Is.EqualTo(PaResidualAction.Started));
            Assert.That(tracker.OnStep(0, 0.1, 0), Is.EqualTo(PaResidualAction.None));
            Assert.That(Frames(tracker, 2, 10), Is.EqualTo(PaResidualAction.Progress));
            Assert.That(Frames(tracker, 12, 60), Is.EqualTo(PaResidualAction.Complete));
            Assert.That(tracker.Measuring, Is.False);
            Assert.That(Frames(tracker, 62, 200), Is.EqualTo(PaResidualAction.None), "one measurement per guided run");

            Assert.That(tracker.OnMarker("guiding_started"), Is.EqualTo(PaResidualAction.Started), "the next run measures again");
        }

        [Test]
        public void Frames_during_a_settle_or_a_pause_are_not_samples() {
            var tracker = NewTracker();
            tracker.OnMarker("guiding_started");
            Frames(tracker, 0, 10);
            tracker.OnMarker("dithered");
            tracker.OnMarker("settling");
            Frames(tracker, 12, 40);
            tracker.OnMarker("settle_done");
            Frames(tracker, 42, 52);
            tracker.OnMarker("paused");
            Frames(tracker, 54, 80);
            tracker.OnMarker("resumed");

            Assert.That(tracker.Estimator.SampleSeconds, Is.EqualTo(20).Within(1e-9));
            Assert.That(tracker.Measuring, Is.True);
        }

        // #2072 — the start-guiding settle: the star pulled onto the lock position, every Dec pulse South.
        private static void Recovery(PaResidualTracker tracker, double fromSec, double toSec) {
            for (var t = fromSec; t <= toSec; t += 2) {
                tracker.OnStep(t, 4.0, -2000);
            }
        }

        [Test]
        public void A_start_settle_recovery_is_left_out_and_only_the_frames_after_settle_done_are_sampled() {
            var tracker = NewTracker();
            Assert.That(tracker.OnMarker("guiding_started"), Is.EqualTo(PaResidualAction.Started));
            tracker.OnMarker("settle_begin");
            Recovery(tracker, 0, 20);
            tracker.OnMarker("settle_done");
            Frames(tracker, 22, 42);

            Assert.That(tracker.Estimator.Frames, Is.EqualTo(11), "the clean frames only");
            Assert.That(tracker.Estimator.SampleSeconds, Is.EqualTo(20).Within(1e-9));
            Assert.That(tracker.Measuring, Is.True);
        }

        [Test]
        public void A_settle_reported_before_the_guiding_start_is_not_lost() {
            var tracker = NewTracker();
            tracker.OnMarker("settling");
            Assert.That(tracker.OnMarker("guiding_started"), Is.EqualTo(PaResidualAction.Started));
            Recovery(tracker, 0, 20);
            tracker.OnMarker("settle_done");
            Frames(tracker, 22, 42);

            Assert.That(tracker.Estimator.Frames, Is.EqualTo(11), "the start did not wipe the open settle");
            Assert.That(tracker.Estimator.SampleSeconds, Is.EqualTo(20).Within(1e-9));
        }

        [Test]
        public void The_rig_order_restart_then_dither_samples_only_the_settled_frames() {
            // Rig night 2026-11-22: a re-center slew stopped guiding, the Dither restarted it (guiding_started,
            // its settle) and then dithered (dithered, settling, settle_done).
            var tracker = NewTracker();
            tracker.OnMarker("guiding_stopped");
            tracker.OnMarker("guiding_started");
            tracker.OnMarker("settle_begin");
            Recovery(tracker, 0, 20);
            tracker.OnMarker("settle_done");
            Frames(tracker, 22, 32);
            tracker.OnMarker("dithered");
            tracker.OnMarker("settling");
            Recovery(tracker, 34, 44);
            tracker.OnMarker("settle_done");
            Frames(tracker, 46, 56);

            Assert.That(tracker.Estimator.Frames, Is.EqualTo(12), "6 + 6 settled frames");
            Assert.That(tracker.Estimator.SampleSeconds, Is.EqualTo(20).Within(1e-9));
            Assert.That(tracker.Measuring, Is.True);
        }

        [Test]
        public void A_stop_ends_an_open_settle_so_the_next_start_without_one_samples() {
            // #2072 — a dither whose settle_done never came (guiding stopped mid-settle), then a start from the guider's
            // own page (no settle_begin): its frames are samples, not held back by the old run's settle.
            var tracker = NewTracker();
            tracker.OnMarker("guiding_started");
            Frames(tracker, 0, 10);
            tracker.OnMarker("dithered");
            tracker.OnMarker("settle_begin");
            tracker.OnMarker("guiding_stopped");
            Assert.That(tracker.OnMarker("guiding_started"), Is.EqualTo(PaResidualAction.Started));
            Frames(tracker, 100, 120);

            Assert.That(tracker.Estimator.Frames, Is.EqualTo(11));
            Assert.That(tracker.Estimator.SampleSeconds, Is.EqualTo(20).Within(1e-9));
        }

        [Test]
        public void A_start_the_guider_runs_no_settle_for_samples_from_its_first_frame() {
            // A start from the guider's own page: no settle_begin before its first frame, so no settle_done will come.
            var tracker = NewTracker();
            tracker.OnMarker("guiding_started");
            Frames(tracker, 0, 20);

            Assert.That(tracker.Estimator.Frames, Is.EqualTo(11));
            Assert.That(tracker.Estimator.SampleSeconds, Is.EqualTo(20).Within(1e-9));
        }

        [Test]
        public void The_2026_11_22_rig_window_replayed_gives_no_figure() {
            // #2072 — the guide log of the bad window, 30 s bins of mean DECRaw and Dec pulse ms (6.45″/px; the daemon's
            // 45.61′ from net −8161 ms puts the Dec rate at 1.14 px/s). Start settle 0–20 s, a dither and its settle
            // 20–60 s, then guiding: North pulses with the star on the lock position, a reversal to South at 210 s, and
            // the star creeping North (+0.17 → +0.33 px) while every pulse goes South. The real error was ≈0.6′.
            (double Raw, double PulseMs)[] bins = [
                (-0.24, 1930), (-1.13, 6313), (0.00, 192), (-0.02, 148), (-0.03, 109), (-0.01, 212),
                (0.05, 0), (0.17, -1302), (0.24, -1675), (0.26, -2193), (0.33, -923), (0.35, -923),
            ];
            const double frameSec = 2.3, binSec = 30;
            var tracker = new PaResidualTracker(); // the daemon's own settings
            tracker.OnMarker("guiding_started");
            tracker.OnMarker("settle_begin");
            var (startSettleDone, ditherSettleDone) = (false, false);
            for (var t = 0.0; t < 365; t += frameSec) {
                if (!startSettleDone && t >= 20) {
                    tracker.OnMarker("settle_done");
                    tracker.OnMarker("dithered");
                    tracker.OnMarker("settle_begin");
                    startSettleDone = true;
                }
                if (!ditherSettleDone && t >= 60) {
                    tracker.OnMarker("settle_done");
                    ditherSettleDone = true;
                }
                var (raw, pulseMs) = bins[Math.Min((int)(t / binSec), bins.Length - 1)]; // 330–365 s: the last bin
                tracker.OnStep(t, raw, pulseMs * frameSec / binSec);
            }

            Assert.That(tracker.Estimator.Fit(pixelScaleArcsec: 6.45), Is.Null, "the pulses never stop for long enough; counted, they read 45.6′");
        }

        // The guide log of the 2026-12-31 rig (3.87″/px, Dec corrected towards the North only), from the end of the start
        // settle: seconds, DECRaw in px, and the Dec pulse in ms when there was one. The unguided test just before read 18.6′.
        private const string FirstRun =
            "16.9,-0.37 18.9,-0.17 20.9,-0.13 23.4,-0.31 26.7,-0.44,242 29.3,-0.19 32.7,-0.48,267 36.1,-0.57,317 38.9,-0.46,251 " +
            "41.5,-0.07 43.5,-0.14 45.4,-0.01 47.4,-0.07 49.4,-0.10 51.3,-0.11 53.9,-0.20 56.7,-0.45,246 58.7,0.02 60.7,-0.08 " +
            "63.3,0.09 66.0,0.10 68.6,0.04 70.6,-0.07 73.2,-0.27,148 75.1,-0.09 77.1,-0.05 79.1,-0.14 81.1,-0.15 83.1,-0.18 " +
            "85.8,-0.31,169 88.4,-0.23 90.9,-0.06 92.9,-0.10 94.9,0.02 97.0,-0.17 99.7,-0.32,176 101.7,-0.10 104.3,-0.32,176 " +
            "106.3,-0.18 108.3,-0.21 111.6,-0.39,216 115.0,-0.30,163 117.7,-0.39,214 119.6,-0.06 123.0,-0.34,190 126.2,-0.34,187 " +
            "129.5,-0.27,151 132.9,-0.25,140 135.5,-0.20 138.3,-0.57,316 140.9,-0.08 142.9,-0.18 145.5,-0.34,189 148.1,-0.15 " +
            "150.8,-0.27,150 153.4,-0.27,146 156.1,-0.28,153 158.8,-0.33,184 161.4,-0.33,185 164.0,-0.14 166.0,-0.11 168.6,-0.03 " +
            "171.2,-0.28,157 173.7,-0.19 175.7,-0.18 178.3,-0.18 180.3,-0.23 183.1,-0.70,388 185.8,-0.32,177 189.3,-0.68,378 " +
            "191.8,0.06 193.8,0.17 195.8,0.50";
        private const string SecondRun =
            "15.1,-0.23 17.8,-0.45,248 20.4,-0.24 23.1,-0.33,184 25.7,-0.37,204 29.0,-0.29,162 31.0,-0.08 33.5,0.06 36.1,0.05 " +
            "38.1,-0.07 40.0,-0.07 42.6,-0.10 44.6,-0.11 46.6,-0.20 49.2,-0.20 51.8,-0.10 54.3,-0.19 57.0,-0.31,170 59.7,-0.38,212 " +
            "61.7,0.01 64.3,-0.07 66.2,-0.23 68.8,-0.24 71.5,-0.39,218 73.4,0.10 75.4,0.00 77.4,-0.23 80.0,-0.27,149 82.0,-0.22 " +
            "84.0,-0.17 87.2,-0.30,168 89.8,-0.19 92.4,-0.16 95.0,-0.29,158 97.6,-0.05 100.2,-0.13 102.2,-0.06 104.7,0.07 " +
            "106.7,-0.12 109.3,-0.00 112.5,-0.28,153 114.5,-0.24 116.5,-0.03 118.4,-0.19 120.4,-0.25 122.4,-0.14 125.1,-0.34,185 " +
            "127.7,-0.21 129.6,-0.15 132.2,-0.10 134.2,-0.04 136.2,-0.08 138.8,-0.27,151 140.8,-0.17 142.7,-0.12 145.3,-0.04 " +
            "147.8,0.04 149.8,-0.05 152.4,-0.07 154.9,-0.08 156.9,-0.17 158.9,-0.03 162.4,-0.55,303 165.0,0.01 167.0,0.01 " +
            "168.9,-0.00 170.9,-0.07 172.9,-0.18 174.9,-0.17 177.5,-0.17 180.1,-0.35,194 183.4,-0.38,208 186.0,-0.14 188.5,-0.16 " +
            "190.5,0.02 192.5,0.02 195.0,-0.20 197.0,-0.19 200.4,-0.41,228 203.0,-0.26,145 205.6,-0.13 207.6,-0.14 209.6,-0.11 " +
            "212.2,-0.21 214.1,-0.20 216.1,-0.12 218.7,-0.24 220.7,-0.12 222.6,-0.17 224.6,-0.24 227.3,-0.32,176 230.0,-0.26,146 " +
            "232.5,-0.15 235.1,-0.06 237.1,-0.12 240.4,-0.25,140 242.3,-0.07 244.3,-0.04 246.9,-0.28,156 249.5,-0.07 " +
            "252.8,-0.38,211 255.5,-0.17 258.8,-0.29,163 260.8,-0.14 263.4,-0.14 265.4,-0.10 268.1,-0.53,291 271.5,-0.29,163 " +
            "274.8,-0.25,140 276.8,-0.09 279.4,-0.10 281.4,-0.10 283.3,-0.09 286.6,-0.28,156 288.5,-0.07 291.3,-0.44,241 " +
            "293.3,-0.21 295.3,-0.25 297.3,-0.18 300.1,-0.51,282 302.7,0.07 304.6,-0.24 306.7,-0.05 308.6,-0.05 310.6,-0.10 " +
            "312.6,-0.12 315.2,-0.30,164 317.2,-0.12 319.2,-0.04 321.2,-0.07 323.8,-0.23 325.7,-0.14 327.7,-0.12 329.7,-0.17";
        private const string RunWithoutPulses =
            "35.5,0.02 37.5,0.01 39.5,-0.02 41.4,0.01 44.0,0.08 46.6,0.18 48.5,0.32 50.5,0.27 52.5,0.24 54.5,0.41 57.1,0.39 " +
            "59.1,0.71 61.6,0.70 64.2,0.60 66.2,0.60 68.2,0.86 70.1,0.89 72.1,0.91 74.6,0.98 76.6,0.99 78.6,1.20 80.6,1.22 " +
            "82.5,1.22 84.5,1.30 86.5,1.28 88.5,1.41 90.4,1.35 92.4,1.53 95.0,1.57 105.8,1.70 108.4,1.92 110.4,1.98 112.4,1.83 " +
            "114.3,2.01 116.3,2.13 118.9,2.12 120.9,2.35 123.4,2.23 125.4,2.39 127.4,2.63 130.0,2.58 132.0,2.66 133.9,2.60 " +
            "135.9,2.77 137.9,2.79 139.8,2.91 141.8,2.97 162.5,3.77 164.5,3.58 166.5,3.65 168.4,3.64 173.1,3.64 177.1,3.76 " +
            "179.1,3.80 181.7,3.70 183.6,3.92 185.6,3.75 187.6,3.86 235.9,5.53 237.9,5.50 239.9,5.66 242.4,5.61 244.4,5.63 " +
            "259.5,5.87 261.5,6.06 263.4,6.15 269.6,6.50 271.6,6.53 274.1,6.40 276.7,6.56 279.3,6.70 281.9,6.68 283.8,6.71 " +
            "285.8,6.66 287.8,6.79 289.7,6.94 298.6,7.16";

        private static PaResidualTracker Replay(string log) {
            var tracker = new PaResidualTracker(); // the daemon's own settings
            tracker.OnMarker("guiding_started");
            foreach (var frame in log.Split(' ', StringSplitOptions.RemoveEmptyEntries)) {
                var v = Array.ConvertAll(frame.Split(','), x => double.Parse(x, System.Globalization.CultureInfo.InvariantCulture));
                tracker.OnStep(v[0], v[1], v.Length > 2 ? v[2] : 0);
            }
            return tracker;
        }

        [TestCase(FirstRun, TestName = "The_2026_12_31_first_run_replayed_gives_no_figure")]
        [TestCase(SecondRun, TestName = "The_2026_12_31_second_run_replayed_gives_no_figure")]
        public void The_2026_12_31_runs_replayed_give_no_figure(string log) {
            // #2524 — Ara said 48.6′ and 27.8′ and called both reliable.
            var tracker = Replay(log);

            Assert.That(tracker.Estimator.SampleSeconds, Is.GreaterThan(tracker.MinSeconds), "precondition: the run is long enough");
            Assert.That(tracker.Estimator.HasDecPulses, Is.True);
            Assert.That(tracker.Estimator.Fit(pixelScaleArcsec: 3.87), Is.Null);
        }

        [Test]
        public void The_2026_12_31_run_without_pulses_replayed_still_reads_its_polar_error() {
            // After the meridian flip the star drifted North, where that guider did not correct it.
            var fit = Replay(RunWithoutPulses).Estimator.Fit(pixelScaleArcsec: 3.87);

            Assert.That(fit, Is.Not.Null);
            Assert.That(fit!.Value.PaErrorMinArcmin, Is.EqualTo(24.5).Within(1.0));
            Assert.That(fit.Value.UncertaintyArcmin, Is.LessThan(1));
        }

        [Test]
        public void Guiding_stopped_early_reports_what_it_has_only_past_the_minimum() {
            var tracker = NewTracker();
            tracker.OnMarker("guiding_started");
            Frames(tracker, 0, 10);
            Assert.That(tracker.OnMarker("guiding_stopped"), Is.EqualTo(PaResidualAction.Cancelled));
            Assert.That(tracker.OnStep(12, 0.1, 0), Is.EqualTo(PaResidualAction.None), "nothing until guiding starts again");

            tracker.OnMarker("guiding_started");
            Frames(tracker, 100, 130);
            Assert.That(tracker.OnMarker("guiding_stopped"), Is.EqualTo(PaResidualAction.Complete));
        }

        [Test]
        public void Recalibrating_drops_the_measurement() {
            var tracker = NewTracker();
            tracker.OnMarker("guiding_started");
            Frames(tracker, 0, 10);
            Assert.That(tracker.OnMarker("calibration_started"), Is.EqualTo(PaResidualAction.Cancelled));
            Assert.That(tracker.Measuring, Is.False);
        }

        [Test]
        public void A_guider_already_guiding_at_connect_starts_on_its_first_frame() {
            var tracker = NewTracker();
            Assert.That(tracker.OnStep(0, 0.1, 0), Is.EqualTo(PaResidualAction.Started));
            Assert.That(tracker.Measuring, Is.True);
        }

        [Test]
        public void Reset_drops_a_measurement_in_flight() {
            var tracker = NewTracker();
            tracker.OnMarker("guiding_started");
            Frames(tracker, 0, 10);
            Assert.That(tracker.Reset(), Is.EqualTo(PaResidualAction.Cancelled));
            Assert.That(tracker.Reset(), Is.EqualTo(PaResidualAction.None));
        }
    }
}
