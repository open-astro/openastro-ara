#region "copyright"

/*
    Copyright (c) 2026 Open Astro and the OpenAstro Ara contributors

    This file is part of OpenAstro Ara (forked from N.I.N.A.).

    This Source Code Form is subject to the terms of the Mozilla Public
    License, v. 2.0. If a copy of the MPL was not distributed with this
    file, You can obtain one at http://mozilla.org/MPL/2.0/.
*/

#endregion "copyright"

using System;

namespace OpenAstroAra.Image.ImageAnalysis {

    /// <summary>
    /// §59.10 — where the obstruction's shadow sits inside an out-of-focus star, read from the two outlines a person
    /// sees: the outer edge of the doughnut and the edge of the dark hole. The offset is the centre of the hole minus
    /// the centre of the outer outline.
    /// <para>Not measured about the star's flux centroid: a decentered shadow pushes that the other way and coma drags
    /// it along, so it is no fixed point to measure from.</para>
    /// </summary>
    internal static class DonutShadow {

        /// <summary>Under this width (pixels) the hole of a doughnut is a few pixels and its centre means nothing.</summary>
        internal const int MinWidth = 12;

        /// <summary>The smallest central obstruction believed, as a part of the outer diameter. A smaller hole is noise or a dead pixel.</summary>
        private const double MinHoleRatio = 0.15;

        /// <summary>How far the outline's width and height may be from its mean diameter. More is two stars grown together.</summary>
        private const double MaxOutOfRound = 0.2;

        // Where the outer outline runs, as a part of the ring's brightness.
        private const float OutlineLevel = 0.25f;

        // Where the hole's outline runs, tried from the dark end: the darkest part of the hole is the least pulled over to
        // a dim side of the ring, and the seeing fills a small hole up to more than half the ring's brightness.
        private static readonly float[] HoleLevels = [0.2f, 0.3f, 0.4f, 0.5f, 0.65f];

        // Marks of a cell while the outlines are traced.
        private const byte Dark = 0, Ring = 1, Sky = 2, Counted = 3;

        /// <summary>The shadow's offset in pixels, the outer diameter it belongs to, and how far the centre of the light
        /// lies from the centre of the outline (a ring brighter on one side); all zero when the star has no closed, round
        /// ring with a hole in it.</summary>
        internal static (double OffsetX, double OffsetY, double OutlineDiameter, double LopsidedX, double LopsidedY) Measure(
                ReadOnlySpan<int> blob, ReadOnlySpan<ushort> pixels, int width, double background) {
            int x0 = int.MaxValue, y0 = int.MaxValue, x1 = 0, y1 = 0;
            foreach (int p in blob) {
                int x = p % width, y = p / width;
                x0 = Math.Min(x0, x);
                x1 = Math.Max(x1, x);
                y0 = Math.Min(y0, y);
                y1 = Math.Max(y1, y);
            }
            if (Math.Min(x1 - x0, y1 - y0) + 1 < MinWidth) {
                return default;
            }
            // Each cell is the mean of 2×2 pixels: of a raw colour frame that is one red, two green and one blue
            // pixel wherever it lies, so the colour grid is gone, and the noise is halved. The cells reach one past
            // the blob on every side; a blob never touches the picture's edge, so those pixels exist.
            int left = x0 - 1, top = y0 - 1, w = x1 - x0 + 2, h = y1 - y0 + 2;
            var cells = new float[w * h];
            var own = new bool[w * h];
            var mark = new byte[w * h];
            foreach (int p in blob) {
                int i = (((p / width) - top) * w) + (p % width) - left;
                own[i] = own[i - 1] = own[i - w] = own[i - w - 1] = true;
            }
            var bright = new float[w * h];
            int n = 0;
            for (int j = 0; j < h; j++) {
                for (int i = 0; i < w; i++) {
                    int p = ((top + j) * width) + left + i, c = (j * w) + i;
                    cells[c] = (float)(((pixels[p] + pixels[p + 1] + pixels[p + width] + pixels[p + width + 1]) / 4.0) - background);
                    if (own[c]) {
                        bright[n++] = cells[c];
                    }
                }
            }
            // The ring's brightness: a cell that three quarters of the star's cells do not reach. The dimmer ones are
            // the soft edges, and one hot pixel changes nothing.
            Array.Sort(bright, 0, n);
            float ring = bright[n * 3 / 4];
            var stack = new int[w * h];

            // The outer outline, with whatever holes are inside it filled. Low on the edge, because coma leaves one
            // side of the ring much dimmer than the other.
            MarkSky(cells, own, mark, w, h, OutlineLevel * ring, stack);
            int area = 0, minX = w, maxX = 0, minY = h, maxY = 0;
            double sumX = 0, sumY = 0;
            for (int c = 0; c < mark.Length; c++) {
                if (mark[c] == Sky) {
                    continue;
                }
                int x = c % w, y = c / w;
                area++;
                sumX += x;
                sumY += y;
                minX = Math.Min(minX, x);
                maxX = Math.Max(maxX, x);
                minY = Math.Min(minY, y);
                maxY = Math.Max(maxY, y);
            }
            double diameter = 2 * Math.Sqrt(area / Math.PI);
            if (Math.Abs(maxX - minX + 1 - diameter) > MaxOutOfRound * diameter
                    || Math.Abs(maxY - minY + 1 - diameter) > MaxOutOfRound * diameter) {
                return default;
            }

            foreach (float level in HoleLevels) {
                MarkSky(cells, own, mark, w, h, level * ring, stack);
                int hole = 0;
                double holeX = 0, holeY = 0;
                for (int c = 0; c < mark.Length; c++) {
                    if (mark[c] != Dark) {
                        continue;
                    }
                    var (count, x, y) = Fill(mark, w, h, c, Counted, stack);
                    if (count > hole) {
                        (hole, holeX, holeY) = (count, x, y);
                    }
                }
                if (hole >= MinHoleRatio * MinHoleRatio * area) {
                    double centreX = sumX / area, centreY = sumY / area;
                    var (lightX, lightY) = LightCentre(cells, own, w);
                    return ((holeX / hole) - centreX, (holeY / hole) - centreY, diameter, lightX - centreX, lightY - centreY);
                }
            }
            return default;
        }

        // The brightness-weighted middle of the star's cells.
        private static (double X, double Y) LightCentre(float[] cells, bool[] own, int w) {
            double light = 0, x = 0, y = 0;
            for (int c = 0; c < cells.Length; c++) {
                if (own[c]) {
                    light += cells[c];
                    x += (double)cells[c] * (c % w);
                    y += (double)cells[c] * (c / w);
                }
            }
            return (x / light, y / light);
        }

        // Marks the star's cells of at least this brightness as ring and everything dark that is joined to the border
        // of the box as sky. The cells still dark afterwards are holes in the ring.
        private static void MarkSky(float[] cells, bool[] own, byte[] mark, int w, int h, float level, int[] stack) {
            for (int c = 0; c < cells.Length; c++) {
                mark[c] = own[c] && cells[c] >= level ? Ring : Dark;
            }
            for (int i = 0; i < w; i++) {
                Fill(mark, w, h, i, Sky, stack);
                Fill(mark, w, h, ((h - 1) * w) + i, Sky, stack);
            }
            for (int j = 0; j < h; j++) {
                Fill(mark, w, h, j * w, Sky, stack);
                Fill(mark, w, h, (j * w) + w - 1, Sky, stack);
            }
        }

        // Marks the dark cells joined side by side to `start`; returns how many there were and the sums of their places.
        private static (int Count, double SumX, double SumY) Fill(byte[] mark, int w, int h, int start, byte with, int[] stack) {
            if (mark[start] != Dark) {
                return default;
            }
            int depth = 0, count = 0;
            double sumX = 0, sumY = 0;
            mark[start] = with;
            stack[depth++] = start;
            while (depth > 0) {
                int c = stack[--depth], x = c % w, y = c / w;
                count++;
                sumX += x;
                sumY += y;
                if (x > 0 && mark[c - 1] == Dark) { mark[c - 1] = with; stack[depth++] = c - 1; }
                if (x < w - 1 && mark[c + 1] == Dark) { mark[c + 1] = with; stack[depth++] = c + 1; }
                if (y > 0 && mark[c - w] == Dark) { mark[c - w] = with; stack[depth++] = c - w; }
                if (y < h - 1 && mark[c + w] == Dark) { mark[c + w] = with; stack[depth++] = c + w; }
            }
            return (count, sumX, sumY);
        }
    }
}
