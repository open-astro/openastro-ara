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

namespace OpenAstroAra.Test {

    /// <summary>Made-up guide camera frames, the same for the same seed. The defaults are fitted to two covered 4 s frames of a
    /// real uncooled 1280 × 960 camera at 25 °C (#2318): median 48 to 80, mean 201 to 220, one side at 96 to 128, about
    /// 45,000 single hot pixels, 12 bits scaled to 16.</summary>
    internal sealed record GuideCameraFrames {
        public ulong Seed { get; init; } = 1;
        public int Width { get; init; } = 1280;
        public int Height { get; init; } = 960;

        /// <summary>How warm the sensor is: this many times the dark current, and the hot pixels of as many sensors.</summary>
        public int Warm { get; init; } = 1;
        /// <summary>The part of the pixels that is hot or warm, for one sensor.</summary>
        public double HotPart { get; init; } = 0.16;
        /// <summary>The typical signal of such a pixel after 4 s (ADU), and how much they differ (sigma of the logarithm).</summary>
        public double HotLevel { get; init; } = 400;
        public double HotSpread { get; init; } = 1.3;
        /// <summary>A very hot pixel's charge that each direct neighbour gets.</summary>
        public double Crosstalk { get; init; }
        public double BlackLevel { get; init; } = 32;
        /// <summary>Levels between two values the camera can send: 16 for 12 bits scaled to 16.</summary>
        public int Step { get; init; } = 16;
        /// <summary>The camera's full scale. A camera that does not scale to 16 bits: 255 or 4095.</summary>
        public int Full { get; init; } = 65535;
        public int Binning { get; init; } = 1;
        /// <summary>A colour camera: the guider sends the mean of every 2 × 2 pixels.</summary>
        public bool Colour { get; init; }
        /// <summary>A guider that keeps its "3x3 Median" noise reduction on.</summary>
        public bool Median { get; init; }
        /// <summary>The guider takes its old darks off the test frames: this part of the dark signal stays.</summary>
        public double AfterOldDarks { get; init; } = 1;
        /// <summary>Amplifier glow at the right edge after 4 s (ADU).</summary>
        public double Glow { get; init; } = 90;
        /// <summary>How far the glow reaches in (part of the width).</summary>
        public double GlowReach { get; init; } = 0.15;

        /// <summary>Stars in the field, from bright to faint.</summary>
        public int Stars { get; init; }
        /// <summary>Total signal of the brightest star after 4 s (ADU).</summary>
        public double Brightest { get; init; } = 200_000;
        /// <summary>The stars' size (sigma, px).</summary>
        public double StarSize { get; init; } = 0.8;
        /// <summary>The outer radius of a star out of focus (px); 0 is in focus.</summary>
        public double Defocus { get; init; }
        /// <summary>The dark middle of a star out of focus, as a part of its radius (a mirror scope).</summary>
        public double Hole { get; init; }
        /// <summary>How far the sky moves in 4 s (px): a mount that does not track.</summary>
        public double Trail { get; init; }
        /// <summary>The sky's level after 4 s (ADU).</summary>
        public double Sky { get; init; }
        /// <summary>The part of the frame, from the left, that the cap covers.</summary>
        public double Capped { get; init; }
        /// <summary>Light that leaks in at the left edge, at the edge after 4 s (ADU).</summary>
        public double Leak { get; init; }
        /// <summary>How far that light reaches in (part of the width).</summary>
        public double LeakReach { get; init; } = 0.15;

        public double AduPerElectron { get; init; } = 16;
        public double ReadNoise { get; init; } = 8;

        public GuideDarksTestFrames Pair() => new(Frame(0.5), Frame(4), Width / Binning, Height / Binning, EightBit: Full == 255);

        public ushort[] Frame(double seconds) {
            var part = seconds / 4;
            var dark = new double[Width * Height];
            var pixels = new Dice(Seed);
            for (var sensor = 0; sensor < Warm; sensor++) {
                for (var i = 0; i < dark.Length; i++) {
                    dark[i] += 16 * part;
                    if (pixels.Next() < HotPart) {
                        dark[i] += part * HotLevel * Math.Exp(HotSpread * pixels.Gaussian());
                    }
                }
            }
            if (Crosstalk > 0) {
                var alone = (double[])dark.Clone();
                for (var i = Width + 1; i < dark.Length - Width - 1; i++) {
                    dark[i] += Crosstalk * (Math.Min(65535, alone[i - 1]) + Math.Min(65535, alone[i + 1])
                        + Math.Min(65535, alone[i - Width]) + Math.Min(65535, alone[i + Width]));
                }
            }
            for (var i = 0; i < dark.Length; i++) {
                dark[i] += part * Warm * Glow * Math.Exp(-(Width - 1 - i % Width) / (GlowReach * Width));
            }

            var light = new double[Width * Height];
            AddStars(light, part);
            for (var i = 0; i < light.Length; i++) {
                var x = i % Width;
                light[i] = (x < Capped * Width ? 0 : light[i] + part * Sky) + part * Leak * Math.Exp(-x / (LeakReach * Width));
            }

            var noise = new Dice(Seed * 1000 + (ulong)(seconds * 10));
            var level = new double[Width * Height];
            for (var i = 0; i < level.Length; i++) {
                var signal = dark[i] + light[i];
                // The dark frame that the guider takes off has the same hot pixels, from another temperature.
                level[i] = AfterOldDarks * dark[i] + light[i]
                    + noise.Gaussian() * Math.Sqrt(ReadNoise * ReadNoise + signal * AduPerElectron);
            }
            if (Colour) {
                level = Slide(level);
            }
            return Send(level);
        }

        private void AddStars(double[] light, double part) {
            var sky = new Dice(Seed + 77);
            for (var s = 0; s < Stars; s++) {
                double x = sky.Next() * Width, y = sky.Next() * Height;
                // Each star that is twice as many places down the list has about half the light.
                var flux = part * Brightest / (1 + s);
                var pieces = Math.Max(1, (int)Math.Ceiling(Trail * part * 2));
                for (var p = 0; p < pieces; p++) {
                    var along = Trail * part * p / pieces;
                    AddStar(light, x + along * 0.8, y + along * 0.6, flux / pieces);
                }
            }
        }

        private void AddStar(double[] light, double cx, double cy, double flux) {
            var reach = (int)Math.Ceiling(Defocus + 5 * StarSize);
            var area = Math.PI * Defocus * Defocus * (1 - Hole * Hole);
            for (var y = Math.Max(0, (int)cy - reach); y <= Math.Min(Height - 1, (int)cy + reach); y++) {
                for (var x = Math.Max(0, (int)cx - reach); x <= Math.Min(Width - 1, (int)cx + reach); x++) {
                    if (Defocus > 0) {
                        var r = Math.Sqrt((x + 0.5 - cx) * (x + 0.5 - cx) + (y + 0.5 - cy) * (y + 0.5 - cy));
                        // A soft edge of about one star size.
                        light[y * Width + x] += flux / area * Below((Defocus - r) / StarSize) * (1 - Below((Hole * Defocus - r) / StarSize));
                    } else {
                        light[y * Width + x] += flux
                            * (Below((x + 1 - cx) / StarSize) - Below((x - cx) / StarSize))
                            * (Below((y + 1 - cy) / StarSize) - Below((y - cy) / StarSize));
                    }
                }
            }
        }

        /// <summary>The part of a bell curve below <paramref name="z"/> (a close approximation).</summary>
        private static double Below(double z) {
            var t = 1 / (1 + 0.2316419 * Math.Abs(z));
            var tail = 0.3989423 * Math.Exp(-z * z / 2)
                * t * (0.3193815 + t * (-0.3565638 + t * (1.781478 + t * (-1.821256 + t * 1.330274))));
            return z >= 0 ? 1 - tail : tail;
        }

        private double[] Slide(double[] v) {
            var mean = new double[v.Length];
            for (var y = 0; y < Height; y++) {
                for (var x = 0; x < Width; x++) {
                    int right = Math.Min(x + 1, Width - 1), down = Math.Min(y + 1, Height - 1);
                    mean[y * Width + x] = (v[y * Width + x] + v[y * Width + right] + v[down * Width + x] + v[down * Width + right]) / 4;
                }
            }
            return mean;
        }

        /// <summary>Bin (the mean, as a guide camera that keeps its range), add the black level, cut to the steps.</summary>
        private ushort[] Send(double[] v) {
            int w = Width / Binning, h = Height / Binning;
            var sent = new ushort[w * h];
            for (var y = 0; y < h; y++) {
                for (var x = 0; x < w; x++) {
                    double sum = 0;
                    for (var b = 0; b < Binning * Binning; b++) {
                        sum += v[(y * Binning + b / Binning) * Width + x * Binning + b % Binning];
                    }
                    var level = (sum / (Binning * Binning) + BlackLevel) * Full / 65535;
                    sent[y * w + x] = (ushort)Math.Clamp(Math.Round(level / Step) * Step, 0, Full / Step * Step);
                }
            }
            return Median ? MiddleOfNine(sent, w, h) : sent;
        }

        private static ushort[] MiddleOfNine(ushort[] v, int w, int h) {
            var middle = (ushort[])v.Clone();
            Span<ushort> nine = stackalloc ushort[9];
            for (var y = 1; y < h - 1; y++) {
                for (var x = 1; x < w - 1; x++) {
                    for (var r = 0; r < 3; r++) {
                        v.AsSpan((y - 1 + r) * w + x - 1, 3).CopyTo(nine[(r * 3)..]);
                    }
                    nine.Sort();
                    middle[y * w + x] = nine[4];
                }
            }
            return middle;
        }

        /// <summary>The same numbers for the same seed, on every computer.</summary>
        private sealed class Dice(ulong seed) {
            private ulong _state = seed * 0x9E3779B97F4A7C15 + 0x1234567;

            public double Next() {
                _state += 0x9E3779B97F4A7C15;
                var z = _state;
                z = (z ^ (z >> 30)) * 0xBF58476D1CE4E5B9;
                z = (z ^ (z >> 27)) * 0x94D049BB133111EB;
                return ((z ^ (z >> 31)) >> 11) * (1.0 / (1UL << 53));
            }

            public double Gaussian() => Math.Sqrt(-2 * Math.Log(1 - Next())) * Math.Cos(2 * Math.PI * Next());
        }
    }
}
