#region "copyright"

/*
    Copyright (c) 2026 Open Astro and the OpenAstro Ara contributors

    This file is part of OpenAstro Ara (forked from N.I.N.A.).

    This Source Code Form is subject to the terms of the Mozilla Public
    License, v. 2.0. If a copy of the MPL was not distributed with this
    file, You can obtain one at http://mozilla.org/MPL/2.0/.
*/

#endregion "copyright"

using OpenAstroAra.Core.Utility;
using OpenAstroAra.Image.ImageAnalysis;
using OpenAstroAra.Image.Interfaces;
using System;
using System.Collections.Generic;
using System.Linq;
using System.Threading;

namespace OpenAstroAra.PlateSolving {

    /// <summary>What the stars of a frame that did not solve look like.</summary>
    public enum FrameStars {
        /// <summary>Nobody looked, or the frame could not be read.</summary>
        NotJudged,
        /// <summary>Stars a solver can use: the solve failed for another reason.</summary>
        Usable,
        /// <summary>Far out of focus: the same exposure again cannot solve either.</summary>
        Blurred,
        /// <summary>Next to no stars: cloud, a cap left on, or a scope that looks at something else than the sky.</summary>
        HardlyAny,
    }

    /// <summary>
    /// Reads from a frame that did not solve why it may not: stars far out of focus, or hardly any stars. The frame is
    /// software-binned first: a star spread over 50 pixels breaks into noise at full resolution and reads as many small,
    /// sharp ones, while binned it is one round disc again.
    /// </summary>
    public static class FrameStarsJudge {

        /// <summary>The typical half-flux radius, in unbinned camera pixels, from which stars count as blurred. On the
        /// night this was built for, focused stars read about 4 when binned and the ones that did not solve 7 to 20.</summary>
        internal const double BlurredRadiusPixels = 8;

        /// <summary>The same limit on the sky: a long focal length spreads a focused star over many pixels.</summary>
        internal const double BlurredRadiusArcsec = 5;

        /// <summary>Fewer stars than this in the fine reading is "hardly any".</summary>
        internal const int HardlyAnyStars = 10;

        // Pixels a side per binned pixel, camera binning included, for the blur reading and for the count of stars.
        private const int CoarseBin = 8;
        private const int FineBin = 2;
        // Fewer round discs than this is a nebula or a galaxy, not a frame of blurred stars.
        private const int LeastDiscs = 3;
        // Minor over major axis. Under it the stars are trailed (wind, a mount that did not track) or noise.
        private const double RoundDisc = 0.6;
        private const double RoundStar = 0.8;
        private const int SmallestSide = 32;

        /// <summary>What to tell the user about a picture that did not solve, or null when its stars do not say why.</summary>
        public static string? Cause(FrameStars stars) => stars switch {
            FrameStars.Blurred => "The stars are too blurred to match the picture to the sky.",
            FrameStars.HardlyAny => "There are hardly any stars in the picture. Check for clouds, a cap left on, or a focus that is far off.",
            _ => null,
        };

        /// <summary>Never throws: a frame that cannot be read is <see cref="FrameStars.NotJudged"/>.</summary>
        /// <param name="parameter">The solve's parameters: camera binning and pixel scale.</param>
        [System.Diagnostics.CodeAnalysis.SuppressMessage("Design", "CA1031:Do not catch general exception types",
            Justification = "The verdict only words a failure and saves a repeat. A frame it cannot read must leave the solve's own outcome as it was.")]
        public static FrameStars Judge(IImageData? image, PlateSolveParameter parameter, CancellationToken token = default) {
            try {
                if (image?.Data?.FlatArray is not { Length: > 0 } pixels || parameter is null) {
                    return FrameStars.NotJudged;
                }
                return Judge(pixels, image.Properties.Width, image.Properties.Height, image.Properties.IsBayered, parameter, token);
            } catch (OperationCanceledException) {
                return FrameStars.NotJudged;
            } catch (Exception ex) {
                Logger.Warning($"Plate solve: the stars of the frame could not be read: {ex.Message}");
                return FrameStars.NotJudged;
            }
        }

        private static FrameStars Judge(ushort[] pixels, int width, int height, bool bayered, PlateSolveParameter parameter, CancellationToken token) {
            var cameraBin = Math.Max(1, parameter.Binning);
            // A colour frame's neighbouring pixels differ by filter and read as stars, so it is always binned.
            var fineBin = bayered ? FineBin : Math.Max(1, FineBin / cameraBin);
            var (fine, clipped) = Stars(pixels, width, height, fineBin, cameraBin, token);
            var coarseBin = Math.Max(1, CoarseBin / cameraBin);
            var (discs, _) = Stars(pixels, width, height, coarseBin, cameraBin, token);

            var limit = BlurredRadius(parameter);
            var radius = Median(discs.Select(s => s.HFR));
            var small = fine.Count(s => s.HFR < limit && s.Roundness >= RoundStar);
            var stars = fine.Count + clipped;
            var verdict = discs.Count >= LeastDiscs && radius > limit && Median(discs.Select(s => s.Roundness)) >= RoundDisc
                    // A focused frame with a few bright nebula knots has far more small round stars than discs.
                    && small <= 2 * discs.Count
                    // A few sharp stars in haze read as wide discs too, but most of them are small and round.
                    && small * 2 < stars
                ? FrameStars.Blurred
                : Math.Max(stars, discs.Count) < HardlyAnyStars ? FrameStars.HardlyAny : FrameStars.Usable;
            Logger.Info(FormattableString.Invariant(
                $"Plate solve: the stars of the failed frame: {verdict} ({stars} stars, {small} of them small; binned {discs.Count}, half-flux radius {radius:0.0} px, blurred from {limit:0.0} px)"));
            return verdict;
        }

        /// <summary>The limit in unbinned camera pixels.</summary>
        internal static double BlurredRadius(PlateSolveParameter parameter) {
            // PixelSize is the binned pixel's; the radius is in unbinned pixels.
            var unbinnedMicrons = parameter.PixelSize / Math.Max(1, parameter.Binning);
            var arcsecPerPixel = 206.265 * unbinnedMicrons / parameter.FocalLength;
            return arcsecPerPixel > 0 && double.IsFinite(arcsecPerPixel)
                ? Math.Max(BlurredRadiusPixels, BlurredRadiusArcsec / arcsecPerPixel)
                : BlurredRadiusPixels;
        }

        /// <summary>The stars of the frame binned by <paramref name="bin"/>, their radius in unbinned camera pixels.</summary>
        private static (IReadOnlyList<(double HFR, double Roundness)> Stars, int Clipped) Stars(ushort[] pixels, int width, int height, int bin, int cameraBin, CancellationToken token) {
            if (Math.Min(width, height) / bin < SmallestSide) {
                bin = 1;
            }
            var binned = bin == 1 ? pixels : Bin(pixels, width, height, bin);
            var found = StarDetector.Detect(binned, width / bin, height / bin, new StarDetectionParams { Sensitivity = 8 }, token);
            return (found.StarList.Select(s => (s.HFR * bin * cameraBin, s.Roundness)).ToList(), found.ClippedStars);
        }

        private static ushort[] Bin(ushort[] pixels, int width, int height, int bin) {
            int w = width / bin, h = height / bin;
            var binned = new ushort[w * h];
            for (var y = 0; y < h; y++) {
                for (var x = 0; x < w; x++) {
                    long sum = 0;
                    for (var row = 0; row < bin; row++) {
                        var at = (y * bin + row) * width + x * bin;
                        for (var column = 0; column < bin; column++) {
                            sum += pixels[at + column];
                        }
                    }
                    binned[y * w + x] = (ushort)(sum / (bin * bin));
                }
            }
            return binned;
        }

        private static double Median(IEnumerable<double> values) {
            var sorted = values.Order().ToList();
            return sorted.Count == 0 ? 0 : sorted[sorted.Count / 2];
        }
    }
}
