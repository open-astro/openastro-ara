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
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Test {

    /// <summary>"Ara tunes guiding" on synthetic guided-error series.</summary>
    [TestFixture]
    [System.Diagnostics.CodeAnalysis.SuppressMessage("Security", "CA5394:Do not use insecure randomness",
        Justification = "Seeded noise for synthetic guiding series, not security.")]
    public class GuidingSelfTunerTest {

        private sealed class FakeRig : IGuidingTuningRig {
            public bool Enabled { get; set; } = true;
            public GuidingTuningValues Values = new(0.7, 0.7, 2000);
            public (int, int) Range = (500, 4000);
            public string? Why;
            public List<GuidingTuningValues> Applied { get; } = [];
            public GuidingTuningValues? Current() => Values;
            public (int MinMs, int MaxMs) ExposureRange() => Range;
            public string? WhyNotNow() => Why;
            public Task<bool> ApplyAsync(GuidingTuningValues values, CancellationToken ct) {
                Applied.Add(values);
                Values = values;
                return Task.FromResult(true);
            }
        }

        // Slow drift the corrections never catch: each error mostly the last one, all on one side.
        private static List<double> UnderCorrected(int n, int seed = 1) {
            var rnd = new Random(seed);
            var e = new List<double>();
            double x = 0.5;
            for (var i = 0; i < n; i++) {
                x = 0.9 * x + 0.06 + 0.03 * (rnd.NextDouble() - 0.5);
                e.Add(x);
            }
            return e;
        }

        // Each pulse throws the star across the lock point.
        private static List<double> OverCorrected(int n, int seed = 2) {
            var rnd = new Random(seed);
            var e = new List<double>();
            double x = 0.4;
            for (var i = 0; i < n; i++) {
                x = -0.85 * x + 0.1 * (rnd.NextDouble() - 0.5);
                e.Add(x);
            }
            return e;
        }

        private static List<double> Seeing(int n, int seed = 3) {
            var rnd = new Random(seed);
            return Enumerable.Range(0, n).Select(_ => rnd.NextDouble() - 0.5).ToList();
        }

        private static void Feed(GuidingSelfTuner tuner, List<double> ra, List<double>? dec = null) {
            dec ??= Seeing(ra.Count, 7).Select(v => 0.05 * v).ToList();
            for (var i = 0; i < ra.Count; i++) {
                tuner.OnGuideStep(ra[i], dec[i], 200, 50);
            }
        }

        private static void Frames(GuidingSelfTuner tuner, int count, double rms, double ecc) {
            for (var i = 0; i < count; i++) {
                var id = Guid.NewGuid();
                tuner.FrameGuided(id, DateTimeOffset.UtcNow, new GuidingFrameStats(rms, rms / 2, rms, rms * 2, 30));
                tuner.FrameShape(id, 2.0, ecc);
            }
        }

        [Test]
        public void The_rule_says_raise_for_under_correction_lower_for_over_correction_and_keep_for_seeing() {
            Assert.That(GuidingCorrectionRule.Judge(UnderCorrected(120)).Correction, Is.EqualTo(GuidingCorrection.Raise));
            Assert.That(GuidingCorrectionRule.Judge(OverCorrected(120)).Correction, Is.EqualTo(GuidingCorrection.Lower));
            Assert.That(GuidingCorrectionRule.Judge(Seeing(120)).Correction, Is.EqualTo(GuidingCorrection.Keep));
            Assert.That(GuidingCorrectionRule.Judge(UnderCorrected(10)).Correction, Is.EqualTo(GuidingCorrection.Keep), "too few steps");
            // Over-correction needs the flips to follow pulses: with no pulse sent, the swing is not Ara's doing.
            var none = Enumerable.Repeat(0.0, 120).ToList();
            Assert.That(GuidingCorrectionRule.Judge(OverCorrected(120), none).Correction, Is.EqualTo(GuidingCorrection.Keep));
        }

        [Test]
        public void Aggressiveness_and_exposure_stay_inside_their_bounds() {
            Assert.That(GuidingCorrectionRule.NextAggressiveness(0.95, GuidingCorrection.Raise), Is.EqualTo(1.0));
            Assert.That(GuidingCorrectionRule.NextAggressiveness(1.0, GuidingCorrection.Raise), Is.EqualTo(1.0));
            Assert.That(GuidingCorrectionRule.NextAggressiveness(0.3, GuidingCorrection.Lower), Is.EqualTo(0.3));
            Assert.That(GuidingCorrectionRule.NextExposureMs(2000, GuidingCorrection.Raise, 500, 4000), Is.EqualTo(1000));
            Assert.That(GuidingCorrectionRule.NextExposureMs(2000, GuidingCorrection.Lower, 500, 4000), Is.EqualTo(4000));
            Assert.That(GuidingCorrectionRule.NextExposureMs(500, GuidingCorrection.Raise, 500, 4000), Is.Null);
            Assert.That(GuidingCorrectionRule.NextExposureMs(2000, GuidingCorrection.Lower, 1000, 3000), Is.Null,
                "no guide darks at 4 s: stay");
        }

        [Test]
        public async Task Under_correction_raises_RA_aggressiveness_between_frames() {
            var rig = new FakeRig();
            var tuner = new GuidingSelfTuner(rig);
            Feed(tuner, UnderCorrected(100));
            Frames(tuner, 4, 1.0, 0.4);
            await tuner.AtDitherPointAsync(CancellationToken.None);
            Assert.That(rig.Applied, Is.Empty, "at most one change per five frames");

            Frames(tuner, 1, 1.0, 0.4);
            await tuner.AtDitherPointAsync(CancellationToken.None);
            Assert.That(rig.Applied.Single(), Is.EqualTo(new GuidingTuningValues(0.8, 0.7, 2000)));
            var change = tuner.Changes().Single();
            Assert.That((change.Setting, change.From, change.To, change.Reason, change.Outcome),
                Is.EqualTo(("ra_aggressiveness", 0.7, 0.8, "under_correcting", "trial")));
        }

        [Test]
        public async Task Over_correction_lowers_aggressiveness() {
            var rig = new FakeRig();
            var tuner = new GuidingSelfTuner(rig);
            Feed(tuner, OverCorrected(100));
            Frames(tuner, 5, 1.0, 0.4);
            await tuner.AtDitherPointAsync(CancellationToken.None);
            Assert.That(rig.Applied.Single().RaAggressiveness, Is.EqualTo(0.6));
            Assert.That(tuner.Changes().Single().Reason, Is.EqualTo("over_correcting"));
        }

        [Test]
        public async Task Worse_frames_after_a_change_put_the_old_value_back() {
            var rig = new FakeRig();
            var tuner = new GuidingSelfTuner(rig);
            Feed(tuner, UnderCorrected(100));
            Frames(tuner, 5, 1.0, 0.4);
            await tuner.AtDitherPointAsync(CancellationToken.None);
            Frames(tuner, 5, 1.4, 0.4); // guiding got worse
            await tuner.AtDitherPointAsync(CancellationToken.None);
            Assert.That(rig.Applied.Last(), Is.EqualTo(new GuidingTuningValues(0.7, 0.7, 2000)));
            var change = tuner.Changes().Single();
            Assert.That((change.Outcome, change.Result), Is.EqualTo(("reverted", "worse")));
        }

        [Test]
        public async Task Better_frames_keep_the_change_and_say_why() {
            var rig = new FakeRig();
            var tuner = new GuidingSelfTuner(rig);
            Feed(tuner, UnderCorrected(100));
            Frames(tuner, 5, 1.0, 0.4);
            await tuner.AtDitherPointAsync(CancellationToken.None);
            Frames(tuner, 5, 1.0, 0.3); // rounder stars
            await tuner.AtDitherPointAsync(CancellationToken.None);
            Assert.That(rig.Applied, Has.Count.EqualTo(1));
            var change = tuner.Changes().Single();
            Assert.That((change.Outcome, change.Result), Is.EqualTo(("kept", "stars_rounder")));
        }

        [Test]
        public async Task At_full_aggressiveness_the_guide_exposure_steps_instead_and_never_past_its_bounds() {
            var rig = new FakeRig { Values = new(1.0, 0.7, 2000) };
            var tuner = new GuidingSelfTuner(rig);
            Feed(tuner, UnderCorrected(100));
            Frames(tuner, 5, 1.0, 0.4);
            await tuner.AtDitherPointAsync(CancellationToken.None);
            Assert.That(rig.Applied.Single(), Is.EqualTo(new GuidingTuningValues(1.0, 0.7, 1000)));

            var floor = new FakeRig { Values = new(1.0, 0.7, 1000), Range = (1000, 4000) };
            var stuck = new GuidingSelfTuner(floor);
            Feed(stuck, UnderCorrected(100));
            Frames(stuck, 5, 1.0, 0.4);
            await stuck.AtDitherPointAsync(CancellationToken.None);
            Assert.That(floor.Applied, Is.Empty, "no guide darks below 1 s and aggressiveness at 100 %: nothing to change");
        }

        [Test]
        public async Task Nothing_changes_while_the_rig_is_busy_or_the_switch_is_off() {
            var rig = new FakeRig { Why = "exposing" };
            var tuner = new GuidingSelfTuner(rig);
            Feed(tuner, UnderCorrected(100));
            Frames(tuner, 5, 1.0, 0.4);
            await tuner.AtDitherPointAsync(CancellationToken.None);
            Assert.That(rig.Applied, Is.Empty);

            rig.Why = null;
            rig.Enabled = false;
            await tuner.AtDitherPointAsync(CancellationToken.None);
            Assert.That(rig.Applied, Is.Empty);
        }

        [Test]
        public void Settings_never_change_during_calibration_the_assistant_settling_a_flip_or_an_exposure() {
            Assert.That(GuiderService.WhyNotTuneNow("Guiding", false, false, false, false), Is.Null);
            Assert.That(GuiderService.WhyNotTuneNow("Calibrating", false, false, false, false), Is.EqualTo("calibrating"));
            Assert.That(GuiderService.WhyNotTuneNow("Guiding", false, true, false, false), Is.EqualTo("guiding assistant"));
            Assert.That(GuiderService.WhyNotTuneNow("Guiding", true, false, false, false), Is.EqualTo("settling"));
            Assert.That(GuiderService.WhyNotTuneNow("Guiding", false, false, true, false), Is.EqualTo("meridian flip"));
            Assert.That(GuiderService.WhyNotTuneNow("Guiding", false, false, false, true), Is.EqualTo("exposing"));
            Assert.That(GuiderService.WhyNotTuneNow("Stopped", false, false, false, false), Is.EqualTo("not guiding"));
        }

        [Test]
        public async Task The_nights_record_lists_the_changes_and_the_frames_far_above_their_night() {
            var session = Guid.NewGuid();
            var t0 = DateTimeOffset.UtcNow.AddHours(-2);
            var rows = Enumerable.Range(0, 6)
                .Select(i => new FrameGuidingRow(Guid.NewGuid(), session, t0.AddMinutes(i), "M31", 0.6, 0.4, 0.8 + 0.01 * i, 1.6, null, 0.3, null, null))
                .Append(new FrameGuidingRow(Guid.NewGuid(), session, t0.AddMinutes(9), "M31", 2.0, 0.5, 2.4, 4, null, 0.3, 3, 90))
                .ToList();
            var frames = new Moq.Mock<IFrameRepository>();
            frames.Setup(f => f.ListLightGuidingAsync(Moq.It.IsAny<DateTimeOffset>(), Moq.It.IsAny<DateTimeOffset>(), null, Moq.It.IsAny<CancellationToken>()))
                .Returns(Task.FromResult<IReadOnlyList<FrameGuidingRow>>(rows));
            var change = new GuidingTuningChange(t0.AddMinutes(5), "ra_aggressiveness", 0.7, 0.8, "under_correcting", "kept", "stars_rounder");

            var report = await GuidingNightReport.BuildAsync(frames.Object, [change], tuningEnabled: true, DateTimeOffset.UtcNow, CancellationToken.None);

            Assert.That(report.TuningEnabled, Is.True);
            Assert.That(report.Changes.Single().Result, Is.EqualTo("stars_rounder"));
            Assert.That(report.MeasuredFrames, Is.EqualTo(7));
            var flagged = report.FlaggedFrames.Single();
            Assert.That(flagged.FrameId, Is.EqualTo(rows[6].Id));
            Assert.That(flagged.Guiding.ElongationAxis, Is.EqualTo("ra"));
        }
    }
}
