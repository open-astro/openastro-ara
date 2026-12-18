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
using System.Collections.Generic;
using System.Linq;

namespace OpenAstroAra.Server.Services;

/// <summary>
/// The live readout, smoothed. On the rig (2026-12-16) single readings jumped −0.27′ → −0.97′ → −0.20′ within 5 s with the
/// knobs still: seeing and mount jitter, not the knobs. The readout shows the mean of the last <see cref="Window"/> readings
/// with the 1σ of that mean from their scatter (per axis, standard deviation over √n), and calls it steady once it rests on
/// <see cref="SteadySamples"/> readings or more and that σ is at most <see cref="SteadySigmaArcmin"/>.
/// <para>Eight readings: the σ estimated from n readings is itself uncertain by about 1/√(2(n−1)), 27% at eight against 50%
/// at three, and at the guide camera's frame a second the mean lags a knob turn by a few seconds only. A reading that jumps
/// from the mean by more than <see cref="KnobJumpArcmin"/> and four times the window's scatter is a knob turn: the window
/// starts again from it, so the readout follows the knob at once instead of averaging old and new.</para>
/// </summary>
internal sealed class PolarAlignLiveSmoother {

    /// <summary>The readings averaged (the newest ones).</summary>
    public const int Window = 8;

    /// <summary>The fewest readings a steady readout rests on.</summary>
    public const int SteadySamples = 5;

    /// <summary>The largest noise σ (arcmin, the length of the per-axis σ of the mean) a steady readout has.</summary>
    public const double SteadySigmaArcmin = 0.25;

    /// <summary>The least jump (arcmin) read as a knob turn, whatever the window's scatter.</summary>
    public const double KnobJumpArcmin = 1.0;

    private readonly List<(double Alt, double Az)> _readings = new(Window);

    /// <summary>The smoothed readout after a reading.</summary>
    /// <param name="AltArcmin">The mean altitude error of the window.</param>
    /// <param name="AzArcmin">The mean azimuth error of the window.</param>
    /// <param name="AltSigmaArcmin">The 1σ of the mean altitude, from the window's scatter; null under two readings.</param>
    /// <param name="AzSigmaArcmin">The same in azimuth.</param>
    /// <param name="Samples">The readings in the window.</param>
    /// <param name="Steady">At least <see cref="SteadySamples"/> readings and a noise σ of at most <see cref="SteadySigmaArcmin"/>.</param>
    /// <param name="Restarted">This reading was read as a knob turn and started the window again.</param>
    public readonly record struct Readout(double AltArcmin, double AzArcmin, double? AltSigmaArcmin, double? AzSigmaArcmin,
            int Samples, bool Steady, bool Restarted) {
        /// <summary>The noise σ of the mean as one length, √(σalt² + σaz²); null under two readings.</summary>
        public double? SigmaArcmin => AltSigmaArcmin is double a && AzSigmaArcmin is double z ? Math.Sqrt(a * a + z * z) : null;
    }

    /// <summary>Forget every reading (a new seed).</summary>
    public void Reset() => _readings.Clear();

    /// <summary>Add a reading and return the smoothed readout.</summary>
    public Readout Add(double altArcmin, double azArcmin) {
        var restarted = false;
        if (_readings.Count >= 2) {
            var (mAlt, mAz) = Mean(_readings);
            var (sAlt, sAz) = SampleSd(_readings, mAlt, mAz);
            var jump = Math.Sqrt(Sq(altArcmin - mAlt) + Sq(azArcmin - mAz));
            var scatter = Math.Sqrt(Sq(sAlt) + Sq(sAz));
            if (jump > Math.Max(KnobJumpArcmin, 4.0 * scatter)) {
                _readings.Clear();
                restarted = true;
            }
        } else if (_readings.Count == 1) {
            var (alt, az) = _readings[0];
            if (Math.Sqrt(Sq(altArcmin - alt) + Sq(azArcmin - az)) > KnobJumpArcmin * 4.0) {
                _readings.Clear();
                restarted = true;
            }
        }
        _readings.Add((altArcmin, azArcmin));
        if (_readings.Count > Window) {
            _readings.RemoveAt(0);
        }
        var n = _readings.Count;
        var (meanAlt, meanAz) = Mean(_readings);
        if (n < 2) {
            return new Readout(meanAlt, meanAz, null, null, n, Steady: false, restarted);
        }
        var (sdAlt, sdAz) = SampleSd(_readings, meanAlt, meanAz);
        var root = Math.Sqrt(n);
        var readout = new Readout(meanAlt, meanAz, sdAlt / root, sdAz / root, n, Steady: false, restarted);
        return readout with { Steady = n >= SteadySamples && readout.SigmaArcmin <= SteadySigmaArcmin };
    }

    private static (double Alt, double Az) Mean(List<(double Alt, double Az)> r) => (r.Average(x => x.Alt), r.Average(x => x.Az));

    private static (double Alt, double Az) SampleSd(List<(double Alt, double Az)> r, double mAlt, double mAz) {
        var n = r.Count;
        return (Math.Sqrt(r.Sum(x => Sq(x.Alt - mAlt)) / (n - 1)), Math.Sqrt(r.Sum(x => Sq(x.Az - mAz)) / (n - 1)));
    }

    private static double Sq(double x) => x * x;
}
