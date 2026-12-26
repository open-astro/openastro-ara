#region "copyright"

/*
    Copyright (c) 2026 Open Astro and the OpenAstro Ara contributors

    This file is part of OpenAstro Ara (forked from N.I.N.A.).

    This Source Code Form is subject to the terms of the Mozilla Public
    License, v. 2.0. If a copy of the MPL was not distributed with this
    file, You can obtain one at http://mozilla.org/MPL/2.0/.
*/

#endregion "copyright"

using OpenAstroAra.Image.ImageData;
using OpenAstroAra.Image.Interfaces;
using OpenAstroAra.Server.Services;
using System;

namespace OpenAstroAra.Test {

    /// <summary>Drawn frames of the sky for the tests that judge a frame by its stars: focused stars, stars out of focus,
    /// trailed stars, or none.</summary>
    [System.Diagnostics.CodeAnalysis.SuppressMessage("Security", "CA5394:Do not use insecure randomness",
        Justification = "Seeded on purpose: the same frame on every run.")]
    internal static class DrawnSky {
        public const int Width = 1552;
        public const int Height = 1040;

        /// <param name="stars">How many stars.</param>
        /// <param name="discRadius">Half the width of an out-of-focus star; 0 = focused.</param>
        /// <param name="trail">The length of a trailed star in pixels; 0 = round.</param>
        /// <param name="knots">Bright round nebula knots, as wide as a blurred star.</param>
        /// <param name="sigma">The width of a focused star.</param>
        /// <param name="brightest">The light of the brightest star, in electrons.</param>
        /// <param name="glow">How wide haze spreads four tenths of a star's light around its sharp core; 0 = a clear sky.</param>
        public static ushort[] Frame(int stars = 80, double discRadius = 0, int trail = 0, int knots = 0, double sigma = 1.5, double glow = 0, double brightest = 9e6, bool bayered = false, int width = Width, int height = Height) {
            var light = new double[width * height];
            Array.Fill(light, 50.0);
            var place = new Random(78);
            for (var k = 0; k < stars; k++) {
                double x = place.NextDouble() * width, y = place.NextDouble() * height;
                var flux = brightest * Math.Pow(k + 1, -1.1);
                if (glow > 0) {
                    Add(light, width, height, x, y, 0.4 * flux, 0, glow);
                    flux *= 0.6;
                }
                var steps = Math.Max(1, trail);
                for (var step = 0; step < steps; step++) {
                    Add(light, width, height, x + 0.8 * step, y + 0.6 * step, flux / steps, discRadius, sigma);
                }
            }
            for (var k = 0; k < knots; k++) {
                Add(light, width, height, 100 + place.NextDouble() * (width - 200), 100 + place.NextDouble() * (height - 200), 1e6, 0, 11);
            }
            var noise = new Random(901);
            var pixels = new ushort[light.Length];
            for (var i = 0; i < pixels.Length; i++) {
                int column = i % width, row = i / width;
                var through = !bayered || (column % 2) + (row % 2) == 1 ? 1.0 : column % 2 == 0 ? 0.5 : 1.4;
                var electrons = light[i] * through;
                var gauss = Math.Sqrt(-2 * Math.Log(1 - noise.NextDouble())) * Math.Cos(2 * Math.PI * noise.NextDouble());
                pixels[i] = (ushort)Math.Clamp(500 + (electrons + gauss * Math.Sqrt(electrons + 2.6)) * 4, 0, 65535);
            }
            return pixels;
        }

        public static IImageData Image(ushort[] pixels, bool bayered = false, int width = Width, int height = Height) =>
            new BaseImageData(pixels, width, height, bitDepth: 16, isBayered: bayered, new ImageMetaData(), new HeadlessProfileService(), null!, null!);

        private static void Add(double[] light, int width, int height, double cx, double cy, double flux, double discRadius, double sigma) {
            var reach = discRadius > 0 ? discRadius + 5 : 5 * sigma;
            for (var y = Math.Max(0, (int)(cy - reach)); y <= Math.Min(height - 1, (int)(cy + reach)); y++) {
                for (var x = Math.Max(0, (int)(cx - reach)); x <= Math.Min(width - 1, (int)(cx + reach)); x++) {
                    var d = Math.Sqrt((x - cx) * (x - cx) + (y - cy) * (y - cy));
                    light[y * width + x] += discRadius > 0
                        ? flux / (Math.PI * discRadius * discRadius) / (1 + Math.Exp(d - discRadius))
                        : flux * Math.Exp(-d * d / (2 * sigma * sigma)) / (2 * Math.PI * sigma * sigma);
                }
            }
        }
    }
}
