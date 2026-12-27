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
using OpenAstroAra.Image.ImageAnalysis;
using OpenAstroAra.Server.Services;
using System;
using System.Collections.Generic;
using System.Linq;

namespace OpenAstroAra.Test {

    /// <summary>Is the guide scope covered (#2318)? Made-up frames with a fixed seed: a covered camera with tens of thousands of
    /// hot pixels passes, and light from the sky is seen on the same camera.</summary>
    [TestFixture]
    [Parallelizable(ParallelScope.Children)]
    public class GuideDarksLightCheckTest {

        private const double Bright = 1_000_000;

        private static readonly GuideCameraFrames Camera = new();
        private static readonly GuideCameraFrames Guiding = Camera with { Stars = 60 };
        // The second covered frame of the issue: fewer pixels stand out from more noise.
        private static readonly GuideCameraFrames SecondFrame = Camera with {
            HotPart = 0.25, HotLevel = 144, HotSpread = 1.69, ReadNoise = 14, AduPerElectron = 40, BlackLevel = 48,
        };

        // A cooled camera: few hot pixels, so the frame says little about the camera's range.
        private static readonly GuideCameraFrames Cool = Camera with { HotPart = 0.0005, HotLevel = 200, HotSpread = 0.5 };

        private static readonly Dictionary<string, GuideCameraFrames> Covered = new() {
            ["warm evening"] = Camera,
            ["warm evening, second frame"] = SecondFrame,
            ["twice the hot pixels"] = Camera with { Warm = 2 },
            ["four times the hot pixels"] = Camera with { Warm = 4 },
            ["binned"] = Camera with { Binning = 2 },
            ["binned, four times the hot pixels"] = Camera with { Binning = 2, Warm = 4 },
            ["8 bits scaled to 16"] = Camera with { Step = 256 },
            ["8 bits scaled to 16, four times the hot pixels"] = Camera with { Step = 256, Warm = 4 },
            ["8 bits as they are"] = Camera with { Step = 1, Full = 255, Warm = 2 },
            ["12 bits as they are"] = Camera with { Step = 1, Full = 4095, Warm = 2 },
            ["black level of 4000"] = Camera with { BlackLevel = 4000 },
            ["colour"] = Camera with { Colour = true },
            ["colour, four times the hot pixels"] = Camera with { Colour = true, Warm = 4 },
            ["old darks taken off"] = Camera with { AfterOldDarks = 0.3, Step = 1, BlackLevel = 0 },
            ["hot pixels leak into their neighbours"] = Camera with { Crosstalk = 0.02 },
            ["strong amplifier glow"] = Camera with { Glow = 250, Warm = 4 },
            ["a narrow strip of amplifier glow"] = Camera with { Glow = 4000, GlowReach = 0.01 },
            ["a wide strip of amplifier glow"] = Camera with { Glow = 4000, GlowReach = 0.03 },
            ["cooled"] = Camera with { HotPart = 0.0005, Glow = 0 },
            ["cooled, 16 bits, usual glow"] = Cool with { Step = 1 },
            ["cooled, 16 bits, strong glow"] = Cool with { Step = 1, Glow = 250 },
            ["cooled, 14 bits scaled to 16, strong glow"] = Cool with { Step = 4, Glow = 250, BlackLevel = 500, HotSpread = 0.1 },
            ["cooled, 12 bits scaled to 16, very strong glow"] = Cool with { Glow = 600 },
            ["cooled, no pixel above 255"] = Cool with { Step = 1, HotPart = 0, AduPerElectron = 1 },
            ["cooled, a black level just below 4095"] = Cool with { Step = 1, HotPart = 0, Glow = 0, BlackLevel = 4005, AduPerElectron = 1 },
            ["guider keeps its median filter"] = Camera with { HotPart = 0.01, Median = true },
            ["guider keeps its median filter, second frame"] = SecondFrame with { Median = true },
            ["large sensor, four times the hot pixels"] = Camera with { Width = 3096, Height = 2080, Warm = 4 },
        };

        private static readonly Dictionary<string, GuideCameraFrames> WithStars = new() {
            ["dark sky"] = Guiding with { Sky = 200 },
            ["dark sky, four times the hot pixels"] = Guiding with { Sky = 200, Warm = 4, Brightest = Bright },
            ["few stars"] = Camera with { Stars = 8 },
            ["very sharp stars"] = Guiding with { StarSize = 0.6 },
            ["soft stars"] = Guiding with { StarSize = 3 },
            ["mount not tracking"] = Guiding with { Trail = 40 },
            ["cap half on"] = Guiding with { Sky = 200, Capped = 0.5 },
            ["cap half on, four times the hot pixels"] = Guiding with { Sky = 200, Capped = 0.5, Warm = 4, Brightest = Bright },
            ["binned"] = Guiding with { Binning = 2, StarSize = 2.5, Brightest = Bright },
            ["8 bits scaled to 16"] = Guiding with { Step = 256 },
            ["8 bits as they are"] = Guiding with { Step = 1, Full = 255 },
            ["black level of 4000"] = Guiding with { BlackLevel = 4000 },
            ["colour"] = Guiding with { Colour = true, Brightest = Bright },
            ["old darks taken off"] = Guiding with { AfterOldDarks = 0.3, Step = 1, BlackLevel = 0 },
        };

        private static readonly Dictionary<string, GuideCameraFrames> OutOfFocus = new() {
            ["guide scope"] = Guiding with { Defocus = 25, Brightest = Bright },
            ["guide scope, four times the hot pixels"] = Guiding with { Defocus = 15, Brightest = Bright, Warm = 4 },
            ["guide scope, 80 px wide"] = Guiding with { Defocus = 40, Brightest = 4 * Bright },
            ["guide scope, 80 px wide, cooled"] = Cool with { Stars = 60, Defocus = 40, Brightest = 4 * Bright },
            ["guide scope, 80 px wide, four times the hot pixels"] = Guiding with { Defocus = 40, Brightest = 4 * Bright, Warm = 4 },
            ["guide scope, 120 px wide"] = Guiding with { Defocus = 60, Brightest = 4 * Bright },
            ["guide scope, 120 px wide, cooled"] = Cool with { Stars = 60, Defocus = 60, Brightest = 4 * Bright },
            ["guide scope, 160 px wide, large sensor"] = Guiding with { Width = 3096, Height = 2080, Defocus = 80, Brightest = 10 * Bright },
            ["mirror"] = Guiding with { Defocus = 25, Hole = 0.4, Brightest = Bright },
            ["mirror, four times the hot pixels"] = Guiding with { Defocus = 25, Hole = 0.4, Brightest = 2 * Bright, Warm = 4 },
        };

        private static readonly Dictionary<string, GuideCameraFrames> WithLight = new() {
            ["twilight"] = Camera with { Sky = 20_000 },
            ["late twilight"] = Camera with { Sky = 1500 },
            ["late twilight, 12 bits as they are"] = Camera with { Sky = 1500, Step = 1, Full = 4095 },
            ["late twilight, 8 bits as they are"] = Camera with { Sky = 8000, Step = 1, Full = 255 },
            ["twilight, cap half on"] = Camera with { Sky = 8000, Capped = 0.6 },
            ["leak at one edge"] = Camera with { Leak = 3000 },
            ["leak at one edge, black level of 4000"] = Camera with { Leak = 3000, BlackLevel = 4000 },
        };

        private static IEnumerable<string> CoveredNames => Covered.Keys;
        private static IEnumerable<string> StarNames => WithStars.Keys;
        private static IEnumerable<string> OutOfFocusNames => OutOfFocus.Keys;
        private static IEnumerable<string> LightNames => WithLight.Keys;

        private static IEnumerable<GuideDarksLightReading> Read(GuideCameraFrames camera, int nights) =>
            Enumerable.Range(1, nights).Select(seed => GuideDarksLightCheck.Judge((camera with { Seed = (ulong)seed }).Pair()));

        [TestCaseSource(nameof(CoveredNames))]
        public void A_covered_scope_passes(string camera) {
            foreach (var reading in Read(Covered[camera], nights: 3)) {
                Assert.That(reading.Seen, Is.Null, reading.ToString());
                Assert.That(reading.Stars + reading.SoftStars, Is.Zero, "well below the limit, not just under it");
            }
        }

        [Test]
        public void Hot_pixels_that_the_star_detector_counts_by_the_thousand_are_not_stars() {
            var frames = Camera.Pair();
            var counted = StarDetector.Detect(frames.LongPixels.Span, frames.Width, frames.Height,
                new StarDetectionParams { Sensitivity = 8.0, NoiseReduction = 0, IsAutoFocus = true }).DetectedStars;

            Assert.That(counted, Is.GreaterThan(2000), "the frame is as bad as the real one, with 3,084");
            Assert.That(frames.LongPixels.ToArray().Average(p => (double)p), Is.EqualTo(205).Within(15), "and as bright, with 201 to 220");
            Assert.That(GuideDarksLightCheck.Judge(frames).Stars, Is.Zero);
        }

        [TestCaseSource(nameof(StarNames))]
        public void Stars_say_the_scope_is_not_covered(string sky) {
            foreach (var reading in Read(WithStars[sky], nights: 3)) {
                Assert.That(reading.Seen, Is.EqualTo("stars"), reading.ToString());
            }
        }

        [TestCaseSource(nameof(OutOfFocusNames))]
        public void Stars_far_out_of_focus_are_seen_too(string scope) {
            foreach (var reading in Read(OutOfFocus[scope], nights: 3)) {
                Assert.That(reading.SoftStars, Is.GreaterThanOrEqualTo(GuideDarksLightCheck.MaxStars), reading.ToString());
                Assert.That(reading.Seen, Is.EqualTo("stars"));
            }
        }

        [TestCaseSource(nameof(LightNames))]
        public void Light_says_the_scope_is_not_covered(string sky) {
            foreach (var reading in Read(WithLight[sky], nights: 2)) {
                Assert.That(reading.Seen, Is.EqualTo("light"), reading.ToString());
            }
        }

        [Test]
        public void Daylight_that_fills_both_frames_is_light_although_nothing_rises() {
            foreach (var full in new[] { 255, 1023, 4095, 65535 }) {
                var reading = GuideDarksLightCheck.Judge(Flat(full, full));
                Assert.That(reading.Seen, Is.EqualTo("light"), reading.ToString());
            }
        }

        [Test]
        public void A_small_rise_of_the_whole_frame_is_dark_current_and_a_larger_one_is_light() {
            Assert.That(GuideDarksLightCheck.Judge(Flat(5000, 5790)).Seen, Is.Null);
            Assert.That(GuideDarksLightCheck.Judge(Flat(5000, 5810)).Seen, Is.EqualTo("light"));
        }

        [Test]
        public void Frames_of_different_sizes_are_refused() {
            Assert.Throws<ArgumentException>(() => GuideDarksLightCheck.Judge(new GuideDarksTestFrames(new ushort[90], new ushort[100], 10, 10)));
        }

        private static GuideDarksTestFrames Flat(int shortLevel, int longLevel) =>
            new(Enumerable.Repeat((ushort)shortLevel, 100 * 80).ToArray(), Enumerable.Repeat((ushort)longLevel, 100 * 80).ToArray(), 100, 80);
    }
}
