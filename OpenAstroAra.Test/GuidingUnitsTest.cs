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
using OpenAstroAra.Equipment.Equipment.MyGuider.PHD2;
using OpenAstroAra.Profile;
using OpenAstroAra.Server.Contracts;
using OpenAstroAra.Server.Services;

namespace OpenAstroAra.Test {

    /// <summary>PHD2's guiding defaults and the dither's unit changes (main px and arc-seconds to guide px).</summary>
    [TestFixture]
    public class GuidingUnitsTest {

        [TestCase("Hysteresis", false, 0.7)]
        [TestCase("Resist Switch", true, 1.0)]
        [TestCase("Lowpass2", true, 0.8)]
        [TestCase(null, false, 0.7)]
        [TestCase(null, true, 1.0)]
        public void The_default_aggressiveness_is_the_algorithms_own(string? algorithm, bool dec, double expected) {
            Assert.That(GuidingUnits.DefaultAggressiveness(algorithm, dec), Is.EqualTo(expected));
        }

        [Test]
        public void An_algorithm_without_aggressiveness_has_no_default() {
            Assert.That(GuidingUnits.DefaultAggressiveness("Lowpass", dec: true), Is.Null);
            Assert.That(GuidingUnits.DefaultAggressiveness("ZFilter", dec: false), Is.Null);
        }

        [Test]
        public void A_new_profile_guides_with_PHD2s_defaults_for_its_default_algorithms() {
            var phd2 = ProfileSnapshotNormalizer.Defaults.Phd2!;
            Assert.That(phd2.RaAggressiveness, Is.EqualTo(0.7), "RA Hysteresis");
            Assert.That(phd2.DecAggressiveness, Is.EqualTo(1.0), "Dec Resist Switch");
            Assert.That(new GuiderSettings().DecAggressiveness, Is.EqualTo(1.0), "the in-memory profile agrees");
            Assert.That(phd2.DitherMainPx, Is.EqualTo(5.0));
            Assert.That(phd2.SettleArcsec, Is.EqualTo(1.5));
            Assert.That(phd2.SettleTimeSec, Is.EqualTo(10));
            Assert.That(phd2.SettleTimeoutSec, Is.EqualTo(60));
        }

        [Test]
        public void Changing_the_algorithm_moves_an_untuned_aggressiveness_to_the_new_default() {
            var phd2 = ProfileSnapshotNormalizer.Defaults.Phd2!;
            var after = GuidingDefaults.FollowAlgorithms(phd2, new GuiderAdvancedSettingsDto(), new GuiderAdvancedSettingsDto(DecAlgorithm: "Lowpass2"));
            Assert.That(after.DecAggressiveness, Is.EqualTo(0.8), "Resist Switch's 1.0 becomes Lowpass2's 0.8");
            Assert.That(after.RaAggressiveness, Is.EqualTo(0.7), "RA kept its algorithm");
        }

        [Test]
        public void Changing_the_algorithm_keeps_an_aggressiveness_the_user_set() {
            var phd2 = ProfileSnapshotNormalizer.Defaults.Phd2! with { DecAggressiveness = 0.55 };
            var after = GuidingDefaults.FollowAlgorithms(phd2, null, new GuiderAdvancedSettingsDto(DecAlgorithm: "Lowpass2"));
            Assert.That(after.DecAggressiveness, Is.EqualTo(0.55));
        }

        [TestCase(1.0, 0.31)]  // 0.1515 + 0.1548 / 1.0 = 0.3063
        [TestCase(2.0, 0.23)]  // 0.2289
        [TestCase(6.0, 0.18)]  // 0.1773
        [TestCase(50.0, 0.15)] // below the floor
        public void The_minimum_move_follows_PHD2s_wizard_formula(double scale, double expected) {
            Assert.That(GuidingUnits.DefaultMinMovePx(scale), Is.EqualTo(expected).Within(1e-9));
        }

        [Test]
        public void The_minimum_move_is_015_when_the_guide_scale_is_unknown() {
            Assert.That(GuidingUnits.DefaultMinMovePx(null), Is.EqualTo(0.15));
            Assert.That(GuidingUnits.DefaultMinMovePx(0), Is.EqualTo(0.15));
        }

        [Test]
        public void New_guide_optics_set_a_default_minimum_move_from_their_scale() {
            var before = ProfileSnapshotNormalizer.Defaults.Phd2!;
            // 3.75 µm behind 240 mm = 3.22″/px → 0.1515 + 0.1548 / 3.22 = 0.199
            var after = GuidingDefaults.FollowGuideOptics(before, before with { GuidePixelSize = 3.75, GuideFocalLength = 240 });
            Assert.That(after.MinimumMove, Is.EqualTo(0.2).Within(1e-9));
            Assert.That(after.DecMinimumMove, Is.EqualTo(0.2).Within(1e-9));
        }

        [Test]
        public void New_guide_optics_keep_a_minimum_move_the_user_set() {
            var before = ProfileSnapshotNormalizer.Defaults.Phd2! with { MinimumMove = 0.4 };
            var after = GuidingDefaults.FollowGuideOptics(before, before with { GuidePixelSize = 3.75, GuideFocalLength = 240 });
            Assert.That(after.MinimumMove, Is.EqualTo(0.4), "the user's RA value");
            Assert.That(after.DecMinimumMove, Is.EqualTo(0.2).Within(1e-9), "Dec was still the default");
        }

        [Test]
        public void A_dither_in_main_pixels_is_converted_to_guide_pixels_with_both_scales() {
            // Main 1.0″/px, guide 4.0″/px: 5 main px = 5″ = 1.25 guide px.
            Assert.That(GuidingUnits.DitherGuidePx(5, 1.0, 4.0), Is.EqualTo(1.25).Within(1e-9));
            Assert.That(GuidingUnits.ImageScale(3.76, 775.5), Is.EqualTo(1.0).Within(1e-3));
        }

        [Test]
        public void A_dither_with_a_scale_unknown_goes_through_as_it_is() {
            Assert.That(GuidingUnits.DitherGuidePx(5, null, 4.0), Is.EqualTo(5));
            Assert.That(GuidingUnits.DitherGuidePx(5, 1.0, null), Is.EqualTo(5));
        }

        [Test]
        public void A_settle_tolerance_in_arcsec_is_converted_to_guide_pixels() {
            Assert.That(GuidingUnits.SettleGuidePx(1.5, 3.0), Is.EqualTo(0.5).Within(1e-9));
            Assert.That(GuidingUnits.SettleGuidePx(1.5, null), Is.EqualTo(1.5), "unknown guide scale: the number as pixels");
        }

        [Test]
        public void The_settle_tolerance_widens_to_twice_the_recent_rms_capped_at_4_arcsec() {
            Assert.That(GuidingUnits.SettleToleranceArcsec(1.5, 0.5), Is.EqualTo(1.5), "a good night keeps the setting");
            Assert.That(GuidingUnits.SettleToleranceArcsec(1.5, 1.2), Is.EqualTo(2.4).Within(1e-9));
            Assert.That(GuidingUnits.SettleToleranceArcsec(1.5, 3.0), Is.EqualTo(4.0), "capped");
            Assert.That(GuidingUnits.SettleToleranceArcsec(5.0, 3.0), Is.EqualTo(5.0), "a wider setting stands");
            Assert.That(GuidingUnits.SettleToleranceArcsec(1.5, null), Is.EqualTo(1.5));
        }
    }
}
