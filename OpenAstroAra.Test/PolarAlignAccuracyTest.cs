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
    /// Polar Align's accuracy fixes, on synthetic solves (a known axis, Gaussian solve noise, no mount): the wider RA spread
    /// and its safety cut, the smoothed live readout, the repeat test's spread and the drift cross-check.
    /// </summary>
    [TestFixture]
    public class PolarAlignAccuracyTest {

        private const double SiteLatDeg = 45.0;
        private const double SiteLonDeg = -75.0;
        private static readonly DateTimeOffset At = new(2026, 12, 16, 6, 0, 0, TimeSpan.Zero);

        // ── the spread ───────────────────────────────────────────────────────────────────────

        private static (double X, double Y, double Z) Unit(double raDeg, double decDeg) {
            var (ra, dec) = (raDeg * Math.PI / 180.0, decDeg * Math.PI / 180.0);
            return (Math.Cos(dec) * Math.Cos(ra), Math.Cos(dec) * Math.Sin(ra), Math.Sin(dec));
        }

        private static (double X, double Y, double Z) Turn((double X, double Y, double Z) v, (double X, double Y, double Z) k, double deg) {
            var t = deg * Math.PI / 180.0;
            var c = (X: (k.Y * v.Z) - (k.Z * v.Y), Y: (k.Z * v.X) - (k.X * v.Z), Z: (k.X * v.Y) - (k.Y * v.X));
            var d = (k.X * v.X) + (k.Y * v.Y) + (k.Z * v.Z);
            return ((v.X * Math.Cos(t)) + (c.X * Math.Sin(t)) + (k.X * d * (1 - Math.Cos(t))),
                    (v.Y * Math.Cos(t)) + (c.Y * Math.Sin(t)) + (k.Y * d * (1 - Math.Cos(t))),
                    (v.Z * Math.Cos(t)) + (c.Z * Math.Sin(t)) + (k.Z * d * (1 - Math.Cos(t))));
        }

        private static (double Ra, double Dec) RaDec((double X, double Y, double Z) v) =>
            ((Math.Atan2(v.Y, v.X) * 180.0 / Math.PI + 360.0) % 360.0, Math.Asin(Math.Clamp(v.Z, -1, 1)) * 180.0 / Math.PI);

        [System.Diagnostics.CodeAnalysis.SuppressMessage("Security", "CA5394:Do not use insecure randomness",
            Justification = "Seeded synthetic solve noise for a repeatable test, not security.")]
        private static double Gauss(Random rng) =>
            Math.Sqrt(-2.0 * Math.Log(1.0 - rng.NextDouble())) * Math.Cos(2.0 * Math.PI * rng.NextDouble());

        /// <summary>The azimuth and altitude errors' standard deviation (arcmin) over <paramref name="trials"/> three-point fits
        /// of a known axis, the camera 2.07° off it (the rig's cone, Dec ≈ 87.93°), each point's solve off by
        /// <paramref name="noiseArcsec"/> 1σ per axis, the points <paramref name="spreadDeg"/> apart in all.</summary>
        internal static (double AzSd, double AltSd) FitScatter(double spreadDeg, double noiseArcsec, int trials, int seed) {
            var axis = Unit(40.0, 89.95);
            var camera = Turn(axis, Unit(130.0, 0.0), 2.07);
            var rng = new Random(seed);
            var az = new List<double>(trials);
            var alt = new List<double>(trials);
            for (var i = 0; i < trials; i++) {
                (PolarAlignSolveOutcome, DateTimeOffset) Point(double turnDeg) {
                    var (ra, dec) = RaDec(Turn(camera, axis, turnDeg));
                    var noisyDec = dec + (Gauss(rng) * noiseArcsec / 3600.0);
                    var noisyRa = ra + (Gauss(rng) * noiseArcsec / 3600.0 / Math.Cos(dec * Math.PI / 180.0));
                    return (new PolarAlignSolveOutcome(true, noisyRa, noisyDec), At);
                }
                var (fit, _) = PolarAlignService.FitThreePointOrFail(Point(0), Point(spreadDeg / 2), Point(spreadDeg),
                    spreadDeg / 2, spreadDeg / 2, north: true);
                var (altErr, azErr) = PolarAlignGeometry.AxisError(fit.RaDeg, fit.DecDeg, SiteLatDeg, SiteLonDeg, At);
                az.Add(azErr);
                alt.Add(altErr);
            }
            static double Sd(List<double> v) {
                var m = v.Average();
                return Math.Sqrt(v.Sum(x => (x - m) * (x - m)) / (v.Count - 1));
            }
            return (Sd(az), Sd(alt));
        }

        [Test]
        public void A_60_degree_spread_cuts_the_azimuth_scatter_of_synthetic_fits_several_times_against_20_degrees() {
            // Same axis, same noise (1.5″ per axis per point, a 3-frame mean at 6.45″/px), only the spread differs.
            var narrow = FitScatter(20.0, 1.5, 2000, seed: 7);
            var wide = FitScatter(60.0, 1.5, 2000, seed: 7);
            TestContext.Out.WriteLine($"az σ 20°: {narrow.AzSd:F3}′  60°: {wide.AzSd:F3}′  (alt σ {narrow.AltSd:F3}′ → {wide.AltSd:F3}′)");

            Assert.That(wide.AzSd, Is.LessThan(narrow.AzSd / 4.0), $"az σ {narrow.AzSd:F3}′ at 20° against {wide.AzSd:F3}′ at 60°");
            Assert.That(wide.AltSd, Is.LessThan(narrow.AltSd / 4.0));
            // The default is the wide one.
            Assert.That(PolarAlignSettingsClamp.Apply(new PolarAlignSettingsDto()).TurnSpreadDeg, Is.EqualTo(60.0));
        }

        [Test]
        public void The_default_spread_is_kept_and_a_spread_that_could_lift_the_counterweight_past_level_is_cut_and_said() {
            var defaults = new PolarAlignSettingsDto();
            Assert.That(PolarAlignService.SafeTurnSpread(defaults, 1), Is.EqualTo((60.0, (string?)null)));

            // 90° with long main-camera frames: the tracking of one measurement would carry the bar past level.
            var slow = defaults with { TurnSpreadDeg = 90.0, Camera = PolarAlignCameras.Main, CoarseExposureSeconds = 30.0, FramesPerPoint = 5 };
            var (spread, note) = PolarAlignService.SafeTurnSpread(slow, 1);
            var tracking = PolarAlignService.MeasurementSecondsEstimate(slow, 90.0) * PolarAlignService.SiderealDegPerSecond;
            Assert.That(spread + tracking, Is.LessThanOrEqualTo(PolarAlignService.CounterweightLevelDeg));
            Assert.That(spread, Is.GreaterThan(80.0), "the widest safe spread, not a fallback to the narrow one");
            Assert.That(note, Does.Contain($"{spread:0}° in all, not the 90° set").And.Contain("counterweight"));
            // A mount that cannot find Home turns every measurement of its run from one start: their tracking adds up.
            Assert.That(PolarAlignService.SafeTurnSpread(slow, 3).SpreadDeg, Is.LessThan(spread));
        }

        // ── the live readout (its rule: PolarAlignLiveSmootherTest) ───────────────────────────

        [Test]
        public void The_smoothed_live_readout_carries_its_own_sigma_and_jumps_far_less_than_single_readings() {
            // Knobs still, readings with 0.4′ of noise per axis (the rig's −0.27′ → −0.97′ → −0.20′).
            var rng = new Random(3);
            var smoother = new PolarAlignLiveSmoother();
            var raw = new List<double>();
            var shown = new List<double>();
            var sigmas = new List<double>();
            for (var i = 0; i < 400; i++) {
                var alt = -0.3 + (0.4 * Gauss(rng));
                var r = smoother.Add(alt, 0.5 + (0.4 * Gauss(rng)));
                raw.Add(alt);
                if (r.Samples == PolarAlignLiveSmoother.Window) { // a reading out of line is shown alone, and starts again
                    shown.Add(r.AltArcmin);
                    sigmas.Add(r.AltSigmaArcmin);
                }
            }
            static double Sd(IReadOnlyList<double> v) {
                var m = v.Average();
                return Math.Sqrt(v.Sum(x => (x - m) * (x - m)) / (v.Count - 1));
            }
            var expected = 0.4 / Math.Sqrt(PolarAlignLiveSmoother.Window);
            Assert.That(shown, Has.Count.GreaterThan(200), "still knobs are averaged over the full window most of the time");
            Assert.That(Sd(shown), Is.LessThan(Sd(raw) / 2.0), "the shown value jumps far less than a single reading");
            Assert.That(sigmas.Average(), Is.EqualTo(expected).Within(0.03), "its own σ is the noise of an 8-reading mean");
            Assert.That(Sd(shown), Is.EqualTo(expected).Within(0.04), "and that σ is what the shown value really scatters by");
        }

        [Test]
        public void The_live_readout_is_steady_only_on_enough_quiet_readings_and_follows_a_knob_turn_at_once() {
            var smoother = new PolarAlignLiveSmoother();
            double[] quiet = [0.0, 0.1, -0.1, 0.05, -0.05];
            PolarAlignLiveSmoother.Readout r = default;
            for (var i = 0; i < quiet.Length; i++) {
                r = smoother.Add(1.0 + quiet[i], 2.0 - quiet[i]);
                Assert.That(r.Steady, Is.EqualTo(i + 1 >= PolarAlignLiveSmoother.SteadySamples), $"reading {i + 1}");
            }
            Assert.That(r.SigmaArcmin, Is.LessThanOrEqualTo(PolarAlignLiveSmoother.SteadySigmaArcmin));

            // A 5′ knob turn: shown at once, and the second reading there starts the average again.
            r = smoother.Add(6.0, 2.0);
            Assert.That((r.Restarted, r.Samples, r.AltArcmin, r.Steady), Is.EqualTo((false, 1, 6.0, false)));
            r = smoother.Add(6.1, 2.0);
            Assert.That((r.Restarted, r.Samples, r.AltArcmin, r.Steady), Is.EqualTo((true, 1, 6.1, false)));

            // Readings that swing by 2′ are never steady: their mean is not sure to 0.25′.
            var noisy = new PolarAlignLiveSmoother();
            for (var i = 0; i < 8; i++) {
                r = noisy.Add(i % 2 == 0 ? 0.0 : 2.0, 0.0);
                Assert.That(r.Steady, Is.False);
            }
        }

        // ── the repeat test ──────────────────────────────────────────────────────────────────

        private static PolarAlignCheckResultDto Check(double alt, double az, double? sigma) =>
            new(alt, az, Math.Round(Math.Sqrt((alt * alt) + (az * az)), 2), 2.07, 0.0, null, null, "good", At, TotalSigmaArcmin: sigma);

        [Test]
        public void The_repeat_tests_spread_is_the_sample_standard_deviation_of_its_measurements_beside_their_stated_sigma() {
            var previous = new PolarAlignPrecisionSummaryDto(At.AddDays(-1), 3, 1.2, 0.5, 0.9);
            var r = PolarAlignService.PrecisionFrom(3, [Check(-0.2, 1.8, 0.8), Check(0.0, 1.5, 0.6), Check(0.2, 2.1, 1.0)], At, previous);

            Assert.That((r.Count, r.Done, r.Measurements.Count), Is.EqualTo((3, 3, 3)));
            Assert.That((r.MeanAltitudeArcmin, r.MeanAzimuthArcmin, r.MeanTotalArcmin), Is.EqualTo((0.0, 1.8, 1.8)));
            Assert.That((r.SpreadAltitudeArcmin, r.SpreadAzimuthArcmin), Is.EqualTo((0.2, 0.3)), "n − 1 in the denominator");
            Assert.That(r.SpreadTotalArcmin, Is.EqualTo(0.36), "√(0.2² + 0.3²)");
            Assert.That(r.StatedSigmaArcmin, Is.EqualTo(0.82), "rms of 0.8, 0.6 and 1.0");
            Assert.That((r.FinishedUtc, r.Previous), Is.EqualTo(((DateTimeOffset?)At, previous)));

            var one = PolarAlignService.PrecisionFrom(3, [Check(0.1, 0.2, null)], null, null);
            Assert.That((one.Done, one.SpreadTotalArcmin, one.StatedSigmaArcmin), Is.EqualTo((1, (double?)null, (double?)null)),
                "no spread from one measurement, no stated σ without one");
        }

        // ── the drift cross-check ────────────────────────────────────────────────────────────

        private static readonly GuidingAssistantStatusDto Assistant = new(true, "done", 600, true, 600, 600, 1.5, 0.1, 0.05, 0.3, 0.3,
            0.2, 0.5, 0.5, 1.0, 0.2, 20, 5000, 2.4, true, null, null, null, null, null, null, null);

        [Test]
        public void Only_a_drift_of_ten_minutes_is_kept_and_a_shorter_one_is_never_shown_as_a_polar_error() {
            var record = new GuidingTuneRecordDto(At, "rig");
            var kept = GuidingTuneService.WithDrift(record, Assistant, At, 0.4);
            Assert.That(kept, Is.Not.Null);
            Assert.That((kept!.DriftPolarErrorArcmin, kept.DriftPolarLowerBound, kept.DriftSeconds, kept.DriftDecDeg), Is.EqualTo(((double?)2.4, (bool?)true, (double?)600, (double?)0.4)));

            var twoMinutes = Assistant with { ElapsedSec = 120 };
            Assert.That(GuidingTuneService.WithDrift(record, twoMinutes, At, 0.4), Is.Null);
            // A record that somehow holds a short drift is not shown either.
            Assert.That(PolarAlignService.DriftCheckFrom(record with { DriftPolarErrorArcmin = 2.4, DriftSeconds = 120 }, null), Is.Null);
        }

        [Test]
        public void The_drift_cross_check_says_when_it_disagrees_with_Polar_Align_by_more_than_twice_their_combined_sigma() {
            var drift = new GuidingTuneRecordDto(At, "rig", DriftPolarErrorArcmin: 4.0, DriftPolarLowerBound: false, DriftSeconds: 600, DriftAtUtc: At);
            var before = At.AddHours(-1);

            var high = PolarAlignService.DriftCheckFrom(drift, (0.3, 0.8, before))!;
            Assert.That((high.Agreement, high.SigmaArcmin, high.Rough, high.AfterAlignment), Is.EqualTo(("drift_higher", 1.2, true, (bool?)true)),
                "4′ ± 1.2′ (rough, 30%) against 0.3′ ± 0.8′: 3.7′ apart, over 2 × 1.44′");
            Assert.That(PolarAlignService.DriftCheckFrom(drift, (2.5, 0.8, before))!.Agreement, Is.EqualTo("agrees"));
            Assert.That(PolarAlignService.DriftCheckFrom(drift with { DriftPolarErrorArcmin = 0.5 }, (6.0, 0.5, before))!.Agreement,
                Is.EqualTo("drift_lower"));
            // A lower bound below Polar Align's figure is no disagreement: the drift only says "at least".
            Assert.That(PolarAlignService.DriftCheckFrom(drift with { DriftPolarErrorArcmin = 0.5, DriftPolarLowerBound = true }, (6.0, 0.5, before))!.Agreement,
                Is.EqualTo("agrees"));
            // Measured before the result it is compared with: it describes an older alignment.
            Assert.That(PolarAlignService.DriftCheckFrom(drift, (0.3, 0.8, At.AddHours(1)))!.AfterAlignment, Is.False);
            Assert.That(PolarAlignService.DriftCheckFrom(drift, null)!.Agreement, Is.Null, "nothing to compare with");
        }
    }
}
