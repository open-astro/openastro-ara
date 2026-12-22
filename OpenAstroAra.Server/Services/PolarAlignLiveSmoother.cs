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
/// The live readout: it follows a turning knob at once and averages only while the readings agree. On the rig (2026-12-16)
/// single readings jumped −0.27′ → −0.97′ → −0.20′ within 5 s with the knobs still, so still knobs need a mean. The plain
/// 8-reading mean that did this trailed a slow knob by up to 15 s (the 2026-12-21 log: 34 of 162 values shown were over 1′
/// from the frame's own reading), hence the rule, worked per axis:
/// <list type="bullet">
/// <item>A reading within <see cref="OutlierSigmas"/> noise σ of the window's mean joins the window, and the mean is
/// shown.</item>
/// <item>A reading outside it is shown as it is, and held out of the mean: one bad solve is gone with the next photo.</item>
/// <item>A second one in a row outside, on the same side of the same axis, is a turning knob: the window starts again
/// from it.</item>
/// </list>
/// The noise comes from the readings' second differences, which a turn at constant speed cancels out of, so a slow turn
/// does not raise the limit it has to cross. The start and the end of a turn do not cancel, so a confirmed turn's own part is
/// taken out again: with it in, three nudges with short pauses raised the limit over the size of the next one.
/// </summary>
internal sealed class PolarAlignLiveSmoother {

    /// <summary>The most readings averaged (the newest ones).</summary>
    public const int Window = 8;

    /// <summary>How many noise σ from the mean a reading may be and still join it. 2 follows a little sooner but starts the
    /// window again on still knobs twice as often; 3 lets twice as many of the log's values stay over 1′ off.</summary>
    public const double OutlierSigmas = 2.5;

    /// <summary>The least noise σ (arcmin) the limit is worked out from: a few readings that happen to agree do not make
    /// the next one an outlier.</summary>
    public const double NoiseFloorArcmin = 0.10;

    /// <summary>The noise σ (arcmin) assumed until <see cref="MinNoiseValues"/> second differences are in.</summary>
    public const double StartNoiseArcmin = 0.25;

    /// <summary>The second differences the noise is the median of (the newest ones).</summary>
    public const int NoiseValues = 15;

    private const int MinNoiseValues = 4;

    /// <summary>The fewest readings a steady readout rests on.</summary>
    public const int SteadySamples = 5;

    /// <summary>The largest noise σ (arcmin, the length of the per-axis σ of the mean) a steady readout has.</summary>
    public const double SteadySigmaArcmin = 0.25;

    /// <summary>The most a steady window may drift from its first reading to its last on either axis (arcmin, the fitted
    /// line). A mean trails a turn by half its drift, so this keeps it within <see cref="SteadySigmaArcmin"/>. Without
    /// it a 0.2′-a-photo turn on noisy readings showed "steady" for a third of its length.</summary>
    public const double SteadyDriftArcmin = 0.5;

    private readonly List<(double Alt, double Az)> _window = new(Window);
    private readonly Axis _alt = new();
    private readonly Axis _az = new();

    // The last reading, when it was outside: shown, but not in the window.
    private (double Alt, double Az)? _held;
    // How many readings in a row have been outside.
    private int _outside;

    /// <summary>The readout after a reading.</summary>
    /// <param name="AltArcmin">The altitude error shown: the window's mean, or the newest reading while it is outside.</param>
    /// <param name="AzArcmin">The azimuth error shown.</param>
    /// <param name="AltSigmaArcmin">The 1σ of the altitude shown: the larger of the window's scatter and the noise, over √n.</param>
    /// <param name="AzSigmaArcmin">The same in azimuth.</param>
    /// <param name="Samples">The readings the number shown rests on.</param>
    /// <param name="Steady">At least <see cref="SteadySamples"/> readings, a σ of at most <see cref="SteadySigmaArcmin"/>, no
    /// drift over <see cref="SteadyDriftArcmin"/> and no held reading.</param>
    /// <param name="Restarted">This reading confirmed a knob turn and started the window again.</param>
    /// <param name="Confirmed">False while the number shown is one out-of-line reading the next photo has not confirmed.</param>
    public readonly record struct Readout(double AltArcmin, double AzArcmin, double AltSigmaArcmin, double AzSigmaArcmin,
            int Samples, bool Steady, bool Restarted, bool Confirmed) {
        /// <summary>The noise σ of the number shown as one length, √(σalt² + σaz²).</summary>
        public double SigmaArcmin => Length(AltSigmaArcmin, AzSigmaArcmin);
    }

    /// <summary>Forget everything (a new seed).</summary>
    public void Reset() {
        ClearWindow();
        _alt.ForgetNoise();
        _az.ForgetNoise();
    }

    /// <summary>The axis was moved on purpose (the motors), or the next reading stands alone (Single): no earlier reading
    /// counts for the next one. How noisy the readings are still holds.</summary>
    public void ClearWindow() {
        _window.Clear();
        _held = null;
        _outside = 0;
        _alt.ForgetReadings();
        _az.ForgetReadings();
    }

    /// <summary>Add a reading and return the readout.</summary>
    public Readout Add(double altArcmin, double azArcmin) {
        // The noise before this reading: a jump must not raise the limit it is judged by.
        var (altNoise, azNoise) = (_alt.Noise, _az.Noise);
        _alt.Note(altArcmin);
        _az.Note(azArcmin);
        var restarted = false;
        if (_window.Count > 0) {
            var (meanAlt, meanAz) = (_window.Average(r => r.Alt), _window.Average(r => r.Az));
            var altLimit = Limit(altNoise, _window.Count);
            var azLimit = Limit(azNoise, _window.Count);
            var side = (Alt: Side(altArcmin - meanAlt, altLimit), Az: Side(azArcmin - meanAz, azLimit));
            if (side != (0, 0)) {
                _outside++;
                restarted = _held is var (heldAlt, heldAz)
                    && (SameSide(Side(heldAlt - meanAlt, altLimit), side.Alt) || SameSide(Side(heldAz - meanAz, azLimit), side.Az));
                if (!restarted) {
                    _held = (altArcmin, azArcmin);
                    return new Readout(altArcmin, azArcmin, altNoise, azNoise, 1, Steady: false, Restarted: false, Confirmed: false);
                }
                _window.Clear();
                _alt.WasTurn(_outside, altArcmin);
                _az.WasTurn(_outside, azArcmin);
            }
        }
        _held = null;
        _outside = 0;
        _window.Add((altArcmin, azArcmin));
        if (_window.Count > Window) {
            _window.RemoveAt(0);
        }
        var n = _window.Count;
        var alt = Fit(r => r.Alt);
        var az = Fit(r => r.Az);
        var readout = new Readout(alt.Mean, az.Mean, Math.Max(alt.Sd, altNoise) / Math.Sqrt(n), Math.Max(az.Sd, azNoise) / Math.Sqrt(n),
            n, Steady: false, restarted, Confirmed: true);
        return readout with {
            Steady = n >= SteadySamples && readout.SigmaArcmin <= SteadySigmaArcmin
                && Math.Max(Math.Abs(alt.Drift), Math.Abs(az.Drift)) <= SteadyDriftArcmin,
        };
    }

    private static double Limit(double noise, int n) =>
        OutlierSigmas * Math.Max(noise, NoiseFloorArcmin) * Math.Sqrt(1.0 + (1.0 / n));

    private static int Side(double off, double limit) => Math.Abs(off) <= limit ? 0 : Math.Sign(off);

    private static bool SameSide(int a, int b) => a != 0 && a == b;

    private static double Length(double a, double b) => Math.Sqrt((a * a) + (b * b));

    /// <summary>One axis of the window: its mean, its standard deviation (0 for one reading) and how far the line fitted
    /// through it runs from the first reading to the last.</summary>
    private (double Mean, double Sd, double Drift) Fit(Func<(double Alt, double Az), double> axis) {
        var n = _window.Count;
        var mean = _window.Average(axis);
        if (n < 2) {
            return (mean, 0.0, 0.0);
        }
        double squares = 0, cross = 0;
        for (var i = 0; i < n; i++) {
            var off = axis(_window[i]) - mean;
            squares += off * off;
            cross += (i - ((n - 1) / 2.0)) * off;
        }
        var slope = cross / (n * ((n * (double)n) - 1.0) / 12.0);
        return (mean, Math.Sqrt(squares / (n - 1)), slope * (n - 1));
    }

    /// <summary>One axis's noise σ, from how far each reading is from the middle of its two neighbours.</summary>
    private sealed class Axis {
        // Bend: how far the middle one of three readings is from the middle of the other two. Step: the smaller of the two
        // steps between them, scaled to the size noise gives a bend. The newest last.
        private readonly List<(double Bend, double Step)> _bends = new(NoiseValues);
        private double? _last;
        private double? _beforeLast;
        // How many of the bends are from after the readings were last forgotten.
        private int _run;

        public double Noise {
            get {
                if (_bends.Count < MinNoiseValues) {
                    return StartNoiseArcmin;
                }
                var sorted = _bends.Select(b => b.Bend).Order().ToArray();
                var median = (sorted[(sorted.Length - 1) / 2] + sorted[sorted.Length / 2]) / 2.0;
                // 1.4826: a median deviation to σ. √1.5: the noise of a reading and of the middle of two others together.
                return 1.4826 * median / Math.Sqrt(1.5);
            }
        }

        public void Note(double reading) {
            if (_last is double last && _beforeLast is double beforeLast) {
                var step = Math.Min(Math.Abs(reading - last), Math.Abs(last - beforeLast));
                // Noise σ gives a step √2 σ and a bend √1.5 σ.
                _bends.Add((Math.Abs(last - ((beforeLast + reading) / 2.0)), step * Math.Sqrt(1.5 / 2.0)));
                if (_bends.Count > NoiseValues) {
                    _bends.RemoveAt(0);
                }
                _run = Math.Min(_run + 1, _bends.Count);
            }
            _beforeLast = _last;
            _last = reading;
        }

        /// <summary>The last <paramref name="readings"/> were a turn. A turn that starts or stops between two photos bends the
        /// readings by half its size, but one of the two steps around the bend is only noise: that one counts instead. (Left
        /// out altogether, readings that got noisier would be taken for turns for good.) The next bend starts from
        /// <paramref name="newest"/>.</summary>
        public void WasTurn(int readings, double newest) {
            for (var i = _bends.Count - Math.Min(readings, _run); i < _bends.Count; i++) {
                var least = Math.Min(_bends[i].Bend, _bends[i].Step);
                _bends[i] = (least, least);
            }
            ForgetReadings();
            _last = newest;
        }

        public void ForgetReadings() {
            _last = null;
            _beforeLast = null;
            _run = 0;
        }

        public void ForgetNoise() => _bends.Clear();
    }
}
