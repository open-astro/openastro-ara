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

namespace OpenAstroAra.Server.Services;

/// <summary>Two test frames of the guide camera, a short and a long exposure at the same size and binning.
/// <paramref name="EightBit"/>: the camera sends 0 to 255.</summary>
public sealed record GuideDarksTestFrames(ReadOnlyMemory<ushort> ShortPixels, ReadOnlyMemory<ushort> LongPixels, int Width, int Height, bool EightBit = false);

/// <summary>What the light check read. <paramref name="Seen"/> is null when the scope is covered, else "stars" or
/// "light"; the rest is for the log.</summary>
/// <param name="Seen">null, "stars" or "light".</param>
/// <param name="Stars">Sharp stars in the long frame.</param>
/// <param name="SoftStars">Large, soft (out of focus) stars in the long frame.</param>
/// <param name="ShortMedian">The short frame's median level (ADU).</param>
/// <param name="LongMedian">The long frame's median level (ADU).</param>
/// <param name="RegionRise">The largest rise of a region's median from the short to the long frame (ADU).</param>
public sealed record GuideDarksLightReading(string? Seen, int Stars, int SoftStars, int ShortMedian, int LongMedian, int RegionRise);

/// <summary>
/// Is the guide scope covered? Asked before every guide dark build. Pure: two frames in, one answer out.
///
/// A warm, uncooled guide camera shows tens of thousands of hot pixels, so a plain star count or a mean level says
/// "light" behind a perfect cap. What tells them apart: light goes through optics, so it always lands on several pixels
/// at once, and a hot pixel is on its own. A star counts only when its whole neighbourhood is lit with it; how bright "lit"
/// is follows from the frame itself, so that hot pixels cannot make such a group by chance, however many there are. The
/// background is judged by medians, which hot pixels do not move.
/// </summary>
public static class GuideDarksLightCheck {

    /// <summary>Stars, sharp or soft, that say the scope is not covered.</summary>
    public const int MaxStars = 3;

    /// <summary>How far the frame's median may rise from the short to the long test frame (ADU, for a camera that uses the
    /// whole 16 bits). A covered camera with four times the hot pixels of a real warm one, binned, rises by about 400.</summary>
    internal const double FrameRise = 800;

    /// <summary>The same for one region of the frame (1/64 of it): more, because amplifier glow lights one side.</summary>
    internal const double RegionRise = 1200;

    /// <summary>A median above this is light (ADU): a frame that is full in the short exposure already does not rise. Far
    /// above any camera's black level.</summary>
    internal const double LitLevel = 0.2 * 65535;

    /// <summary>At most this part of a neighbourhood's pixels counts as lit. With one in ten lit, nine together by
    /// chance hardly ever happen, however hot the camera is.</summary>
    private const double LitPart = 0.10;

    /// <summary>The same when the guider sends the mean of every 2 × 2 pixels (a colour camera): each hot pixel is four
    /// lit ones then, and two or three of them already make a group.</summary>
    private const double LitPartSmoothed = 0.01;

    /// <summary>The same for the large cells that find very wide stars: such stars fill a big part of the frame, and hot
    /// pixels do not reach these cells.</summary>
    private const double LitPartWide = 0.25;

    /// <summary>A lit pixel has a lit one at its right this often, or more, only when the frame is smoothed. In a frame
    /// that is not, it is about the lit part.</summary>
    private const double SmoothedPairs = 0.35;

    private const int RegionsAcross = 8;
    private const int SharpBlock = 64, SoftBlock = 32, Reach = 8;
    /// <summary>How many join on each side, one after the other: cells of 4, 8 and 16 pixels.</summary>
    private static readonly int[] SoftCells = [4, 2, 2];
    internal const double LitSigma = 5;
    private const double PeakSigma = 8;

    public static GuideDarksLightReading Judge(GuideDarksTestFrames frames) {
        ArgumentNullException.ThrowIfNull(frames);
        var (width, height) = (frames.Width, frames.Height);
        if (width <= 0 || height <= 0 || frames.ShortPixels.Length != (long)width * height || frames.LongPixels.Length != frames.ShortPixels.Length) {
            throw new ArgumentException("The two test frames do not have the same size.", nameof(frames));
        }
        var shortPixels = frames.ShortPixels.Span;
        var longPixels = frames.LongPixels.Span;
        var step = Step(longPixels);
        var highest = Math.Max(Highest(shortPixels), Highest(longPixels));
        var (frameLimit, regionLimit) = Allowed(frames.EightBit, step, highest);
        var shortMedian = MedianOf(shortPixels, width, 0, 0, width, height);
        var longMedian = MedianOf(longPixels, width, 0, 0, width, height);
        var (regionRise, regionLevel) = Regions(shortPixels, longPixels, width, height);

        var stars = CountSharp(longPixels, width, height, step);
        var soft = CountSoft(longPixels, width, height, step);
        var light = longMedian - shortMedian > frameLimit || regionRise > regionLimit
            || regionLevel > LitLevel || IsFull(regionLevel, highest);
        return new GuideDarksLightReading(
            stars >= MaxStars || soft >= MaxStars ? "stars" : light ? "light" : null,
            stars, soft, shortMedian, longMedian, regionRise);
    }

    /// <summary>How far the frame's and a region's median may rise (ADU). No pixel above 4095, one level apart, is either a
    /// camera that sends its own 10 or 12 bits, or a cool 16-bit camera with few hot pixels. The frames do not say which, so
    /// these limits are lower but leave room for the amplifier glow of the second one.</summary>
    private static (double Frame, double Region) Allowed(bool eightBit, int step, int highest) =>
        eightBit ? (25, 25) : step == 1 && highest <= 4095 ? (75, 300) : (FrameRise, RegionRise);

    /// <summary>Daylight that fills an 8, 10 or 12-bit camera: half of a region at the very top of that range. The noise of a
    /// covered camera with a high black level always reaches above its median.</summary>
    private static bool IsFull(int regionLevel, int highest) =>
        highest <= 4095 && regionLevel >= highest - 1 && regionLevel >= 0.98 * (highest <= 255 ? 255 : highest <= 1023 ? 1023 : 4095);

    /// <summary>The step between two levels of the frame: 16 for a 12-bit camera scaled to 16 bits.</summary>
    private static int Step(ReadOnlySpan<ushort> pixels) {
        int first = pixels[0], step = 0;
        foreach (var p in pixels) {
            var (a, b) = (step, Math.Abs(p - first));
            while (b != 0) {
                (a, b) = (b, a % b);
            }
            step = a;
            if (step == 1) {
                break;
            }
        }
        return Math.Clamp(step, 1, 256);
    }

    private static int Highest(ReadOnlySpan<ushort> pixels) {
        ushort highest = 0;
        foreach (var p in pixels) {
            highest = Math.Max(highest, p);
        }
        return highest;
    }

    private static int MedianOf(ReadOnlySpan<ushort> pixels, int width, int x0, int y0, int x1, int y1) {
        var counts = new int[65536];
        for (var y = y0; y < y1; y++) {
            foreach (var p in pixels.Slice(y * width + x0, x1 - x0)) {
                counts[p]++;
            }
        }
        var half = (long)(x1 - x0) * (y1 - y0) / 2;
        long seen = 0;
        for (var level = 0; level < counts.Length; level++) {
            seen += counts[level];
            if (seen > half) {
                return level;
            }
        }
        return 0;
    }

    /// <summary>A frame's level, and the noise of one pixel (ADU). The noise comes from the pixels above the level: the guider
    /// takes its dark off, and the pixels below then all end at 0.</summary>
    internal static (int Median, double Noise) LevelOf(ReadOnlySpan<ushort> pixels) {
        var sorted = pixels.ToArray();
        Array.Sort(sorted);
        var median = sorted[sorted.Length / 2];
        return (median, Math.Max((sorted[(int)(sorted.Length * 0.75)] - median) / 0.6745, Step(pixels)));
    }

    private static (int Rise, int Level) Regions(ReadOnlySpan<ushort> shortPixels, ReadOnlySpan<ushort> longPixels, int width, int height) {
        int rise = 0, level = 0;
        var across = Math.Min(RegionsAcross, width);
        var down = Math.Min(RegionsAcross, height);
        for (var j = 0; j < down; j++) {
            for (var i = 0; i < across; i++) {
                int x0 = i * width / across, x1 = (i + 1) * width / across, y0 = j * height / down, y1 = (j + 1) * height / down;
                var lit = MedianOf(longPixels, width, x0, y0, x1, y1);
                rise = Math.Max(rise, lit - MedianOf(shortPixels, width, x0, y0, x1, y1));
                level = Math.Max(level, lit);
            }
        }
        return (rise, level);
    }

    /// <summary>Stars in focus, or trailed by a mount that does not track: a peak whose neighbours are lit too.</summary>
    private static int CountSharp(ReadOnlySpan<ushort> pixels, int width, int height, int step) {
        var plane = new float[pixels.Length];
        for (var i = 0; i < pixels.Length; i++) {
            plane[i] = pixels[i];
        }
        var over = new Plane(plane, width, height, SharpBlock);
        over.SetLit(LitPart, step);
        if (over.LitPairs() > SmoothedPairs) {
            over.SetLit(LitPartSmoothed, step);
        }
        return CountPeaks(over);
    }

    /// <summary>Stars far out of focus: the same on cells of 4 × 4 pixels, then of 8 and 16. A wide star stays lit as far as
    /// <see cref="StandsAlone"/> looks on small cells, and only the large ones show where it ends.</summary>
    private static int CountSoft(ReadOnlySpan<ushort> pixels, int width, int height, int step) {
        var cells = new float[pixels.Length];
        for (var i = 0; i < pixels.Length; i++) {
            cells[i] = pixels[i];
        }
        var (w, h, most) = (width, height, 0);
        foreach (var joined in SoftCells) {
            (cells, w, h) = Join(cells, w, h, joined);
            if (w == 0 || h == 0) {
                break;
            }
            // The plane takes the background off in place, and the next size needs the cells as they are.
            var over = new Plane((float[])cells.Clone(), w, h, SoftBlock);
            over.SetLit(w == width / SoftCells[0] ? LitPart : LitPartWide, step);
            most = Math.Max(most, CountPeaks(over));
        }
        return most;
    }

    /// <summary>Join <paramref name="side"/> × <paramref name="side"/> cells to one, the mean of their lower half: hot pixels
    /// do not reach it.</summary>
    private static (float[] Cells, int Width, int Height) Join(float[] from, int width, int height, int side) {
        int w = width / side, h = height / side;
        var cells = new float[w * h];
        Span<float> cell = stackalloc float[side * side];
        for (var y = 0; y < h; y++) {
            for (var x = 0; x < w; x++) {
                for (var r = 0; r < side; r++) {
                    from.AsSpan((y * side + r) * width + x * side, side).CopyTo(cell[(r * side)..]);
                }
                cell.Sort();
                var sum = 0f;
                foreach (var v in cell[..(cell.Length / 2)]) {
                    sum += v;
                }
                cells[y * w + x] = sum / (cell.Length / 2);
            }
        }
        return (cells, w, h);
    }

    private static int CountPeaks(Plane plane) {
        var count = 0;
        var (w, h, over) = (plane.Width, plane.Height, plane.Over);
        for (var y = 2; y < h - 2; y++) {
            for (var x = 2; x < w - 2; x++) {
                var i = y * w + x;
                var peak = over[i];
                if (peak > plane.PeakAt(x, y) && IsHighest(over, w, i) && NeighboursLit(over, w, i, plane.LitAt(x, y))
                    && StandsAlone(over, w, h, x, y)) {
                    count++;
                }
            }
        }
        return count;
    }

    /// <summary>The highest of its 5 × 5 pixels; of equal ones the first.</summary>
    private static bool IsHighest(float[] v, int w, int i) {
        for (var dy = -2; dy <= 2; dy++) {
            for (var dx = -2; dx <= 2; dx++) {
                var d = dy * w + dx;
                if (d != 0 && (v[i + d] > v[i] || (d < 0 && v[i + d] == v[i]))) {
                    return false;
                }
            }
        }
        return true;
    }

    /// <summary>All four direct neighbours and three of the four diagonal ones are lit, and by a fair part of the peak:
    /// a very hot pixel leaks a little charge into its neighbours.</summary>
    private static bool NeighboursLit(float[] v, int w, int i, float lit) {
        var side = Math.Max(lit, 0.08f * v[i]);
        if (v[i - 1] <= side || v[i + 1] <= side || v[i - w] <= side || v[i + w] <= side) {
            return false;
        }
        var corner = Math.Max(lit, 0.03f * v[i]);
        var corners = (v[i - w - 1] > corner ? 1 : 0) + (v[i - w + 1] > corner ? 1 : 0)
            + (v[i + w - 1] > corner ? 1 : 0) + (v[i + w + 1] > corner ? 1 : 0);
        return corners >= 3;
    }

    /// <summary>On six of eight sides the frame falls to less than half of the peak: a strip of amplifier glow, or a leak
    /// at an edge, stays as high along the edge. A star's trail does too, on two sides.</summary>
    private static bool StandsAlone(float[] v, int w, int h, int x, int y) {
        var lower = 0;
        for (var side = 0; side < 8; side++) {
            var (sin, cos) = Math.SinCos(side * Math.PI / 4);
            int sx = x + (int)Math.Round(Reach * cos), sy = y + (int)Math.Round(Reach * sin);
            if (sx >= 0 && sy >= 0 && sx < w && sy < h && v[sy * w + sx] < v[y * w + x] / 2) {
                lower++;
            }
        }
        return lower >= 6;
    }

    /// <summary>A frame above its local background, with the level per block that counts as lit.</summary>
    private sealed class Plane {
        public int Width { get; }
        public int Height { get; }
        public float[] Over { get; }
        private readonly int _across, _down;
        private readonly float[] _lit, _peak;

        public Plane(float[] v, int width, int height, int block) {
            (Width, Height, Over) = (width, height, v);
            _across = Math.Max(1, (int)Math.Round((double)width / block));
            _down = Math.Max(1, (int)Math.Round((double)height / block));
            _lit = new float[_across * _down];
            _peak = new float[_across * _down];
            var background = new float[_across * _down];
            Each((b, values) => background[b] = values[values.Length / 2]);
            Subtract(background);
        }

        /// <summary>Lit: clearly above the block's noise and the camera's steps, and one of the brightest
        /// <paramref name="part"/> of the block.</summary>
        public void SetLit(double part, int step) =>
            Each((b, values) => {
                var top = values[(int)((values.Length - 1) * (1 - part))];
                for (var i = 0; i < values.Length; i++) {
                    values[i] = Math.Abs(values[i]);
                }
                Array.Sort(values);
                var sigma = 1.4826f * values[values.Length / 2];
                _lit[b] = Math.Max(top, (float)Math.Max(LitSigma * sigma, 1.9 * step));
                _peak[b] = Math.Max(top, (float)Math.Max(PeakSigma * sigma, 2.9 * step));
            });

        /// <summary>How often the pixel to the right of a lit one is lit too.</summary>
        public double LitPairs() {
            int lit = 0, pairs = 0;
            for (var y = 0; y < Height; y++) {
                for (var x = 0; x < Width - 1; x++) {
                    var level = LitAt(x, y);
                    if (Over[y * Width + x] > level) {
                        lit++;
                        pairs += Over[y * Width + x + 1] > level ? 1 : 0;
                    }
                }
            }
            return lit == 0 ? 0 : (double)pairs / lit;
        }

        public float LitAt(int x, int y) => _lit[BlockOf(x, y)];
        public float PeakAt(int x, int y) => _peak[BlockOf(x, y)];

        private int BlockOf(int x, int y) =>
            (int)((long)y * _down / Height) * _across + (int)((long)x * _across / Width);

        private void Each(Action<int, float[]> use) {
            for (var j = 0; j < _down; j++) {
                for (var i = 0; i < _across; i++) {
                    // The first pixel whose block is i (rounded up), as BlockOf counts them.
                    int x0 = (i * Width + _across - 1) / _across, x1 = ((i + 1) * Width + _across - 1) / _across;
                    int y0 = (j * Height + _down - 1) / _down, y1 = ((j + 1) * Height + _down - 1) / _down;
                    var values = new float[(x1 - x0) * (y1 - y0)];
                    for (var y = y0; y < y1; y++) {
                        Over.AsSpan(y * Width + x0, x1 - x0).CopyTo(values.AsSpan((y - y0) * (x1 - x0)));
                    }
                    Array.Sort(values);
                    use(j * _across + i, values);
                }
            }
        }

        /// <summary>Take the background off, in a straight line from the middle of one block to the next.</summary>
        private void Subtract(float[] background) {
            for (var y = 0; y < Height; y++) {
                var (j0, j1, fy) = Between(y, Height, _down);
                for (var x = 0; x < Width; x++) {
                    var (i0, i1, fx) = Between(x, Width, _across);
                    var above = background[j0 * _across + i0] * (1 - fx) + background[j0 * _across + i1] * fx;
                    var below = background[j1 * _across + i0] * (1 - fx) + background[j1 * _across + i1] * fx;
                    Over[y * Width + x] -= above * (1 - fy) + below * fy;
                }
            }
        }

        private static (int Low, int High, float Part) Between(int at, int size, int blocks) {
            var place = Math.Clamp((at + 0.5f) * blocks / size - 0.5f, 0, blocks - 1);
            var low = Math.Min((int)place, blocks - 1);
            return (low, Math.Min(low + 1, blocks - 1), place - low);
        }
    }
}
