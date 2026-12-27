#region "copyright"

/*
    Copyright (c) 2026 Open Astro and the OpenAstro Ara contributors

    This file is part of OpenAstro Ara (forked from N.I.N.A.).

    This Source Code Form is subject to the terms of the Mozilla Public
    License, v. 2.0. If a copy of the MPL was not distributed with this
    file, You can obtain one at http://mozilla.org/MPL/2.0/.
*/

#endregion "copyright"

using OpenAstroAra.Server.Services;
using System;
using System.Collections.Generic;

namespace OpenAstroAra.Test {

    /// <summary>
    /// Pictures of a star field through a telescope, made in code: what the camera would have written at one focuser
    /// position. Each star is traced as light from every part of the aperture (geometric optics), so the out-of-focus
    /// doughnut, its shadow, coma, field curvature and spherical aberration follow from the telescope described here
    /// and are not drawn by hand. Seeing blurs it, then sky, gradient, vignetting, noise and hot pixels are added.
    /// Lengths are pixels of this camera; x runs right and y runs down, as the pixels are stored.
    /// </summary>
    [System.Diagnostics.CodeAnalysis.SuppressMessage("Security", "CA5394:Do not use insecure randomness",
        Justification = "A seeded generator repeats the same sky in every run; nothing here is a secret.")]
    internal sealed record DonutSky {
        public int Width { get; init; } = 1200;
        public int Height { get; init; } = 900;

        /// <summary>Diameter of the central obstruction as a part of the aperture; 0 = a refractor.</summary>
        public double Obstruction { get; init; } = 0.35;

        /// <summary>Where the obstruction sits off the axis, in aperture DIAMETERS: 0.10 puts the shadow a tenth of
        /// the doughnut's diameter off its centre. It changes sides when the focuser crosses focus.</summary>
        public (double X, double Y) Shadow { get; init; }

        /// <summary>Coma over the whole field (pixels, the shift of the ring's centre against the axis ray): what a
        /// tilted mirror gives. It keeps its side when the focuser crosses focus.</summary>
        public (double X, double Y) TiltComa { get; init; }

        /// <summary>Coma that a well collimated telescope has off the axis, pixels at the corner, pointing outward.</summary>
        public double CornerComa { get; init; }

        /// <summary>Field curvature: extra defocus (pixels of doughnut radius) at the corner.</summary>
        public double CornerDefocus { get; init; }

        /// <summary>A tilted camera: extra defocus (pixels of doughnut radius) at the right-hand edge, minus that at the left.</summary>
        public double SensorTilt { get; init; }

        /// <summary>Spherical aberration (pixels at the rim of the aperture): brighter rim on one side of focus, brighter core on the other.</summary>
        public double Spherical { get; init; }

        /// <summary>Sigma of the seeing blur.</summary>
        public double Seeing { get; init; } = 1.8;

        /// <summary>A trailed exposure (wind, tracking): the smear's length and direction as a vector.</summary>
        public (double X, double Y) Trail { get; init; }

        /// <summary>A mount or mirror that still settles when the exposure starts: where the star starts, as a vector
        /// from the place it settles at. Four fifths of the exposure are at rest.</summary>
        public (double X, double Y) Settling { get; init; }

        public int StarCount { get; init; } = 70;
        public double FaintestFlux { get; init; } = 60_000;
        public double BrightestFlux { get; init; } = 1_200_000;

        /// <summary>The part of the starlight that thin cloud lets through.</summary>
        public double Transparency { get; init; } = 1;

        public double Sky { get; init; } = 900;

        /// <summary>Sky brightness added from the left edge to the right edge.</summary>
        public double Gradient { get; init; }

        /// <summary>The part of the light lost at the corner.</summary>
        public double Vignetting { get; init; }
        public double ReadNoise { get; init; } = 8;

        /// <summary>Electrons for one unit of brightness, which sets the shot noise.</summary>
        public double ElectronsPerAdu { get; init; } = 4;
        public int HotPixels { get; init; } = 150;

        /// <summary>The part of the light that red, green and blue pixels see (RGGB), or null for a mono camera.</summary>
        public (double R, double G, double B)? Colour { get; init; }

        /// <summary>The star positions and the noise repeat for the same seed; another seed is another field.</summary>
        public int Seed { get; init; } = 1;

        /// <summary>Stars at these places instead of random ones.</summary>
        public IReadOnlyList<(double X, double Y, double Flux)>? Stars { get; init; }

        public IReadOnlyList<(double X, double Y, double Flux)> Field() {
            if (Stars is not null) {
                return Stars;
            }
            var rng = new Random(Seed);
            var stars = new List<(double, double, double)>(StarCount);
            for (var i = 0; i < StarCount; i++) {
                // Many faint stars and few bright ones; some lie across the edge of the picture.
                var brightness = Math.Pow(rng.NextDouble(), 1.7);
                stars.Add((rng.NextDouble() * Width, rng.NextDouble() * Height,
                    FaintestFlux * Math.Pow(BrightestFlux / FaintestFlux, brightness)));
            }
            return stars;
        }

        /// <summary>The picture with the camera <paramref name="defocus"/> out of focus: the radius of the doughnut in
        /// pixels, positive on one side of focus and negative on the other.</summary>
        public AnalysisFrame Picture(double defocus, int exposure = 0) {
            var light = new double[Width * Height];
            foreach (var star in Field()) {
                AddStar(light, star.X, star.Y, star.Flux * Transparency, defocus);
            }
            var rng = new Random((Seed * 7919) + exposure);
            var pixels = new ushort[light.Length];
            for (var y = 0; y < Height; y++) {
                for (var x = 0; x < Width; x++) {
                    var i = (y * Width) + x;
                    var (u, v) = FromCentre(x, y);
                    var value = (light[i] + Sky + (Gradient * x / Width)) * (1 - (Vignetting * ((u * u) + (v * v))));
                    if (Colour is { } c) {
                        value *= ((x & 1) + (y & 1)) switch { 0 => c.R, 1 => c.G, _ => c.B };
                    }
                    value += Gauss(rng) * Math.Sqrt((ReadNoise * ReadNoise) + (value / ElectronsPerAdu));
                    pixels[i] = (ushort)Math.Clamp(Math.Round(value), 0, ushort.MaxValue);
                }
            }
            // The same pixels are hot in every exposure.
            var hot = new Random(Seed + 31);
            for (var i = 0; i < HotPixels; i++) {
                pixels[hot.Next(pixels.Length)] = (ushort)hot.Next(3_000, 60_000);
            }
            return new AnalysisFrame(pixels, Width, Height, DateTimeOffset.UnixEpoch, Colour is null ? null : "RGGB");
        }

        /// <summary>The same sky through a camera that adds <paramref name="factor"/> × <paramref name="factor"/> pixels into one.</summary>
        public AnalysisFrame Binned(double defocus, int factor, int exposure = 0) {
            var full = Picture(defocus, exposure);
            int w = Width / factor, h = Height / factor;
            var from = full.Pixels.Span;
            var pixels = new ushort[w * h];
            for (var y = 0; y < h; y++) {
                for (var x = 0; x < w; x++) {
                    var sum = 0;
                    for (var k = 0; k < factor * factor; k++) {
                        sum += from[(((y * factor) + (k / factor)) * Width) + (x * factor) + (k % factor)];
                    }
                    pixels[(y * w) + x] = (ushort)Math.Min(sum, ushort.MaxValue);
                }
            }
            return new AnalysisFrame(pixels, w, h, DateTimeOffset.UnixEpoch);
        }

        // Place in the field, from (0, 0) at the centre to distance 1 at the corner.
        private (double X, double Y) FromCentre(double x, double y) {
            var corner = Math.Sqrt((Width * Width) + (Height * Height)) / 2;
            return ((x - (Width / 2.0)) / corner, (y - (Height / 2.0)) / corner);
        }

        private void AddStar(double[] light, double starX, double starY, double flux, double defocus) {
            var (u, v) = FromCentre(starX, starY);
            var d = defocus + (CornerDefocus * ((u * u) + (v * v))) + (SensorTilt * ((starX / Width) - 0.5));
            var comaX = TiltComa.X + (CornerComa * u);
            var comaY = TiltComa.Y + (CornerComa * v);
            var reach = (int)Math.Ceiling(Math.Abs(d) + (3 * Math.Sqrt((comaX * comaX) + (comaY * comaY))) + Math.Abs(Spherical)
                + (4 * Seeing) + Math.Abs(Trail.X) + Math.Abs(Trail.Y) + Math.Abs(Settling.X) + Math.Abs(Settling.Y)) + 2;
            var size = (2 * reach) + 1;
            var stamp = new double[size * size];
            // The aperture as a grid of rays, less than half a picture pixel apart.
            var n = (int)Math.Clamp(5 * (Math.Abs(d) + Math.Abs(Spherical)), 40, 260);
            var rays = 0;
            for (var j = 0; j < n; j++) {
                for (var i = 0; i < n; i++) {
                    double px = (((2.0 * i) + 1) / n) - 1, py = (((2.0 * j) + 1) / n) - 1;
                    var r2 = (px * px) + (py * py);
                    double hx = px - (2 * Shadow.X), hy = py - (2 * Shadow.Y);
                    if (r2 > 1 || (hx * hx) + (hy * hy) < Obstruction * Obstruction) {
                        continue;
                    }
                    rays++;
                    // Primary coma sends the aperture's zones into circles that grow and drift away from the axis ray:
                    // (3x² + y², 2xy) for coma along x, turned to its own direction.
                    var dot = (comaX * px) + (comaY * py);
                    var x = (d * px) + (Spherical * r2 * px) + ((comaX * r2) + (2 * dot * px)) / 2;
                    var y = (d * py) + (Spherical * r2 * py) + ((comaY * r2) + (2 * dot * py)) / 2;
                    var trail = ((rays * 0.6180339887) % 1) - 0.5;
                    var settling = Math.Max(0, 1 - (5 * (trail + 0.5)));
                    Drop(stamp, size, reach + (starX - Math.Floor(starX)) + x + (trail * Trail.X) + (settling * Settling.X),
                        reach + (starY - Math.Floor(starY)) + y + (trail * Trail.Y) + (settling * Settling.Y));
                }
            }
            Blur(stamp, size, Seeing);
            int left = (int)Math.Floor(starX) - reach, top = (int)Math.Floor(starY) - reach;
            for (var j = 0; j < size; j++) {
                for (var i = 0; i < size; i++) {
                    int x = left + i, y = top + j;
                    if (x >= 0 && y >= 0 && x < Width && y < Height) {
                        light[(y * Width) + x] += stamp[(j * size) + i] * flux / rays;
                    }
                }
            }
        }

        private static void Drop(double[] stamp, int size, double x, double y) {
            int x0 = (int)Math.Floor(x), y0 = (int)Math.Floor(y);
            if (x0 < 0 || y0 < 0 || x0 >= size - 1 || y0 >= size - 1) {
                return;
            }
            double fx = x - x0, fy = y - y0;
            var i = (y0 * size) + x0;
            stamp[i] += (1 - fx) * (1 - fy);
            stamp[i + 1] += fx * (1 - fy);
            stamp[i + size] += (1 - fx) * fy;
            stamp[i + size + 1] += fx * fy;
        }

        private static void Blur(double[] stamp, int size, double sigma) {
            var half = (int)Math.Ceiling(3.5 * sigma);
            var weights = new double[(2 * half) + 1];
            double total = 0;
            for (var k = -half; k <= half; k++) {
                total += weights[k + half] = Math.Exp(-(k * k) / (2 * sigma * sigma));
            }
            var pass = new double[stamp.Length];
            foreach (var (from, to, step) in new[] { (stamp, pass, 1), (pass, stamp, size) }) {
                Array.Clear(to);
                for (var i = 0; i < from.Length; i++) {
                    if (from[i] == 0) {
                        continue;
                    }
                    var along = step == 1 ? i % size : i / size;
                    for (var k = Math.Max(-half, -along); k <= half && along + k < size; k++) {
                        to[i + (k * step)] += from[i] * weights[k + half] / total;
                    }
                }
            }
        }

        private static double Gauss(Random rng) =>
            Math.Sqrt(-2 * Math.Log(1 - rng.NextDouble())) * Math.Cos(2 * Math.PI * rng.NextDouble());
    }
}
