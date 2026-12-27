#region "copyright"

/*
    Copyright (c) 2026 Open Astro and the OpenAstro Ara contributors

    This file is part of OpenAstro Ara (forked from N.I.N.A.).

    This Source Code Form is subject to the terms of the Mozilla Public
    License, v. 2.0. If a copy of the MPL was not distributed with this
    file, You can obtain one at http://mozilla.org/MPL/2.0/.
*/

#endregion "copyright"

using Moq;
using NUnit.Framework;
using OpenAstroAra.Image.Interfaces;
using OpenAstroAra.PlateSolving;
using System;
using System.Linq;

namespace OpenAstroAra.Test {

    /// <summary>What the stars of a frame that did not solve say about why.</summary>
    [TestFixture]
    public class FrameStarsJudgeTest {

        private static PlateSolveParameter Optics(double focalLength = 448, double pixelSize = 3.76, int binning = 1) =>
            new() { FocalLength = focalLength, PixelSize = pixelSize, Binning = binning };

        private static FrameStars Judge(ushort[] pixels, bool bayered = false) =>
            FrameStarsJudge.Judge(DrawnSky.Image(pixels, bayered), Optics());

        [TestCase(14)]
        [TestCase(24)]
        [TestCase(40)]
        [TestCase(70)]
        public void Stars_far_out_of_focus_are_blurred(double discRadius) {
            Assert.That(Judge(DrawnSky.Frame(discRadius: discRadius)), Is.EqualTo(FrameStars.Blurred));
        }

        [TestCase(0.9)]
        [TestCase(1.5)]
        [TestCase(3.0)]
        [TestCase(1.5, 12, 4e7)] // a few bright stars, clipped, so hardly any of them counts as small
        public void Focused_stars_are_usable(double sigma, int stars = 80, double brightest = 9e6) {
            Assert.That(Judge(DrawnSky.Frame(stars, sigma: sigma, brightest: brightest)), Is.EqualTo(FrameStars.Usable));
        }

        [Test]
        public void Trailed_stars_are_not_blurred() {
            Assert.That(Judge(DrawnSky.Frame(trail: 60)), Is.EqualTo(FrameStars.Usable), "a mount that did not track is not a focus fault");
        }

        [TestCase(80, 0.9, 8)]
        [TestCase(30, 1.5, 3)] // the brightest stars are clipped, so fewer than half count as small
        public void Nebula_knots_among_focused_stars_are_not_blurred_stars(int stars, double sigma, int knots) {
            Assert.That(Judge(DrawnSky.Frame(stars, sigma: sigma, knots: knots)), Is.EqualTo(FrameStars.Usable));
        }

        // Haze puts a glow around a sharp star, and bad seeing widens it: binned, a few of them are as many wide discs.
        [TestCase(12, 2.0, 15, ExpectedResult = FrameStars.Usable)]
        [TestCase(8, 2.0, 15, ExpectedResult = FrameStars.HardlyAny)]
        [TestCase(12, 6.0, 0, ExpectedResult = FrameStars.Usable)]
        public FrameStars A_few_small_round_stars_in_haze_or_bad_seeing_are_not_blurred(int stars, double sigma, double glow) =>
            Judge(DrawnSky.Frame(stars, sigma: sigma, glow: glow, brightest: 2e6));

        [TestCase(0, ExpectedResult = FrameStars.HardlyAny)]
        [TestCase(6, ExpectedResult = FrameStars.HardlyAny)]
        [TestCase(24, ExpectedResult = FrameStars.Usable)]
        public FrameStars A_frame_with_next_to_no_stars_says_so(int stars) => Judge(DrawnSky.Frame(stars));

        [TestCase(0, ExpectedResult = FrameStars.Usable)]
        [TestCase(24, ExpectedResult = FrameStars.Blurred)]
        public FrameStars A_colour_frame_reads_as_a_mono_one(double discRadius) =>
            Judge(DrawnSky.Frame(discRadius: discRadius, bayered: true), bayered: true);

        [Test]
        public void A_colour_frame_of_nothing_has_hardly_any_stars() {
            Assert.That(Judge(DrawnSky.Frame(stars: 0, bayered: true), bayered: true), Is.EqualTo(FrameStars.HardlyAny),
                "the filter pattern is not stars");
        }

        // The limit is in unbinned pixels: a disc of 5.5 pixels on a camera that bins by two is as wide as one of 11.
        [TestCase(1, 12, ExpectedResult = FrameStars.Blurred)]
        [TestCase(2, 5.5, ExpectedResult = FrameStars.Blurred)]
        [TestCase(1, 5.5, ExpectedResult = FrameStars.Usable)]
        public FrameStars A_binned_camera_is_judged_by_its_real_pixels(int binning, double discRadius) =>
            FrameStarsJudge.Judge(DrawnSky.Image(DrawnSky.Frame(discRadius: discRadius)), Optics(binning: binning));

        [Test]
        public void A_long_telescope_may_spread_a_star_over_more_pixels() {
            var frame = DrawnSky.Image(DrawnSky.Frame(discRadius: 14));

            Assert.That(FrameStarsJudge.Judge(frame, Optics(focalLength: 448)), Is.EqualTo(FrameStars.Blurred));
            Assert.That(FrameStarsJudge.Judge(frame, Optics(focalLength: 2800)), Is.EqualTo(FrameStars.Usable), "the same width on the sky is bad seeing");
        }

        [Test]
        public void Unknown_optics_keep_the_limit_in_pixels() {
            Assert.That(FrameStarsJudge.BlurredRadius(Optics(focalLength: double.NaN)), Is.EqualTo(FrameStarsJudge.BlurredRadiusPixels));
            Assert.That(FrameStarsJudge.BlurredRadius(Optics(focalLength: 0)), Is.EqualTo(FrameStarsJudge.BlurredRadiusPixels));
        }

        [Test]
        public void A_frame_that_cannot_be_read_is_not_judged() {
            var broken = new Mock<IImageData>();
            broken.Setup(i => i.Data).Throws(new InvalidOperationException("gone"));

            Assert.That(FrameStarsJudge.Judge(null, Optics()), Is.EqualTo(FrameStars.NotJudged));
            Assert.That(FrameStarsJudge.Judge(Mock.Of<IImageData>(), Optics()), Is.EqualTo(FrameStars.NotJudged));
            Assert.That(FrameStarsJudge.Judge(broken.Object, Optics()), Is.EqualTo(FrameStars.NotJudged));
        }
    }
}
