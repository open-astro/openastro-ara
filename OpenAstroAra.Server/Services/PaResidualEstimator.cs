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

namespace OpenAstroAra.Server.Services;

/// <summary>One polar-alignment residual fit (#1311). <see cref="PaErrorMinArcmin"/> is a lower
/// bound on the polar axis error: Dec drift at one hour angle sees only one component of it.
/// <see cref="Frames"/> and <see cref="QuietSeconds"/> count the stretches without a Dec pulse that the fit used.</summary>
internal readonly record struct PaResidualFit(
    double DriftArcsecPerMin,
    double PaErrorMinArcmin,
    double UncertaintyArcmin,
    int Frames,
    double QuietSeconds);

/// <summary>
/// #1311 — the polar alignment error left after Align, measured from the guiding Ara already does.
///
/// The star is read only while the guider leaves Dec alone (#2524). Adding the Dec pulses back onto the star's offset
/// would use every frame, but a pulse that the gears swallow never moves the star and still counts as drift: on the
/// 2026-12-31 rig a true 18′ read 48.6′ and 27.8′, both called reliable. So the stretches without a Dec pulse are
/// fitted, and a run whose pulses come too often for one says nothing. A mount well off the pole is such a run.
///
/// Geometry: a polar axis that sits ε from the true pole turns every star about the wrong pole,
/// so its Dec changes at dδ/dt = ω·ε·sin θ, with ω the sidereal rate and θ set by the hour angle
/// and the direction of the error. That rate does not depend on the star's Dec, so the 1 / cos δ
/// of Barrett's formula (which PHD2's Guiding Assistant copies) is not applied; it overstates the
/// error away from the equator. One stretch at one hour angle sees only the sin θ share of ε, so
/// |dδ/dt| / ω is a lower bound on the total error.
///
/// Samples are grouped in segments: a dither, a settle, a lost star or a pause closes one. Each quiet stretch inside a
/// segment gets its own intercept, so neither a moved lock position nor a pulse reads as drift. The slope is the pooled
/// least-squares fit within the stretches. It reads a little low, because a stretch ends once the star has wandered far
/// enough for a pulse; the figure is a lower bound anyway. Pure; the guider wiring is GuiderService.PaResidual.cs.
/// </summary>
internal sealed class PaResidualEstimator {

    /// <summary>Arc-minutes of polar axis error per arc-second-per-minute of Dec drift, ≈ 3.809.
    /// ε = v / ω in radians; with v in ″/min and ε in ′ the unit factors (60 s/min, and 60 between
    /// ″/rad and ′/rad) leave 1 / (3600 × ω), ω in rad/s. PHD2 uses 3.8197 (a solar day).</summary>
    internal const double ArcminPerArcsecPerMin = 1.0 / (3600.0 * SiderealRateRadPerSec);

    // 2π per sidereal day (86164.0905 s).
    private const double SiderealRateRadPerSec = 7.2921159e-5;

    /// <summary>The shortest stretch without a Dec pulse that is fitted, in seconds: in a shorter one the seeing makes
    /// the slope.</summary>
    internal const double DefaultMinStretchSeconds = 30;

    /// <summary>How much time without a Dec pulse a figure needs in all, in seconds.</summary>
    internal const double DefaultMinQuietSeconds = 120;

    private readonly double _minStretchSeconds, _minQuietSeconds;

    public PaResidualEstimator(double minStretchSeconds = DefaultMinStretchSeconds, double minQuietSeconds = DefaultMinQuietSeconds) {
        _minStretchSeconds = minStretchSeconds;
        _minQuietSeconds = minQuietSeconds;
    }

    // A segment shorter than this many frames carries no usable slope.
    private const int MinSegmentFrames = 3;

    // The same for a stretch without a Dec pulse, where the seeing alone must not make the slope.
    private const int MinStretchFrames = 5;

    private readonly List<List<Sample>> _segments = [];
    private List<Sample>? _open;
    // Running totals over the CLOSED usable segments, so the per-frame progress check is O(1).
    private double _closedSeconds;
    private int _closedFrames;

    private readonly record struct Sample(double TimeSec, double DecRawPx, double DecDurationMs);

    /// <summary>Total guided time across the usable segments, in seconds.</summary>
    public double SampleSeconds => _closedSeconds + (IsUsable(_open) ? _open![^1].TimeSec - _open[0].TimeSec : 0);

    /// <summary>Frames in the usable segments.</summary>
    public int Frames => _closedFrames + (IsUsable(_open) ? _open!.Count : 0);

    /// <summary>One guide frame: the star's Dec offset (px) and the Dec pulse issued on it, signed
    /// as <c>IGuideStep.DECDuration</c> (positive = North). A non-finite offset (lost star) closes
    /// the segment instead.</summary>
    public void Add(double timeSec, double decRawPx, double decDurationMs) {
        if (!double.IsFinite(timeSec) || !double.IsFinite(decRawPx)) {
            Break();
            return;
        }
        if (_open is { Count: > 0 } && timeSec <= _open[^1].TimeSec) {
            return; // out-of-order or duplicate frame
        }
        if (_open is null) {
            _open = [];
            _segments.Add(_open);
        }
        _open.Add(new Sample(timeSec, decRawPx, double.IsFinite(decDurationMs) ? decDurationMs : 0));
    }

    /// <summary>Closes the open segment: the next frame starts a new one with its own intercept.</summary>
    public void Break() {
        if (IsUsable(_open)) {
            _closedSeconds += _open![^1].TimeSec - _open[0].TimeSec;
            _closedFrames += _open.Count;
        }
        _open = null;
    }

    public void Clear() {
        _segments.Clear();
        _open = null;
        _closedSeconds = 0;
        _closedFrames = 0;
    }

    /// <summary>The guider sent a Dec pulse in the usable segments.</summary>
    public bool HasDecPulses {
        get {
            foreach (var segment in Usable()) {
                if (segment.Exists(x => x.DecDurationMs != 0)) {
                    return true;
                }
            }
            return false;
        }
    }

    /// <summary>Time in the stretches without a Dec pulse that are long enough to fit, in seconds.</summary>
    public double QuietSeconds {
        get {
            double total = 0;
            foreach (var stretch in QuietStretches()) {
                total += stretch[^1].TimeSec - stretch[0].TimeSec;
            }
            return total;
        }
    }

    /// <summary>
    /// Fits the star's own Dec drift over the stretches without a Dec pulse. <paramref name="pixelScaleArcsec"/> is the
    /// guide camera's scale. Null without a scale, or with less quiet time than a figure needs.
    /// </summary>
    public PaResidualFit? Fit(double pixelScaleArcsec) {
        var quietSeconds = QuietSeconds;
        if (!(pixelScaleArcsec > 0) || quietSeconds < _minQuietSeconds) {
            return null;
        }
        var stretches = new List<(double[] T, double[] U)>();
        int n = 0;
        foreach (var stretch in QuietStretches()) {
            stretches.Add((stretch.ConvertAll(x => x.TimeSec).ToArray(), stretch.ConvertAll(x => x.DecRawPx).ToArray()));
            n += stretch.Count;
        }
        var dof = n - stretches.Count - 1;
        if (dof < 3) {
            return null;
        }

        double sxx = 0, sxy = 0;
        foreach (var (t, u) in stretches) {
            var (tMean, uMean) = (Mean(t), Mean(u));
            for (var k = 0; k < t.Length; k++) {
                sxx += (t[k] - tMean) * (t[k] - tMean);
                sxy += (t[k] - tMean) * (u[k] - uMean);
            }
        }
        if (!(sxx > 0)) {
            return null;
        }
        var slope = sxy / sxx; // px / s

        // Slope uncertainty from the residuals. Guide residuals are correlated frame to frame
        // (seeing), which white-noise least squares would under-state, so the variance is widened by the lag-1 autocorrelation: (1 + ρ) / (1 − ρ).
        double sse = 0, lag = 0;
        foreach (var (t, u) in stretches) {
            var (tMean, uMean) = (Mean(t), Mean(u));
            double? previous = null;
            for (var k = 0; k < t.Length; k++) {
                var e = u[k] - uMean - slope * (t[k] - tMean);
                sse += e * e;
                if (previous is double p) {
                    lag += p * e;
                }
                previous = e;
            }
        }
        var rho = sse > 0 ? Math.Clamp(lag / sse, 0.0, 0.95) : 0.0;
        var slopeSe = Math.Sqrt(sse / dof / sxx * (1 + rho) / (1 - rho));

        var toArcsecPerMin = 60.0 * pixelScaleArcsec;
        var drift = slope * toArcsecPerMin;
        return new PaResidualFit(
            DriftArcsecPerMin: drift,
            PaErrorMinArcmin: Math.Abs(drift) * ArcminPerArcsecPerMin,
            UncertaintyArcmin: slopeSe * toArcsecPerMin * ArcminPerArcsecPerMin,
            Frames: n,
            QuietSeconds: quietSeconds);
    }

    // The frame that set off a pulse is left out (its offset is why there was one), and so is the frame after it: the
    // mount may still be moving while that one is taken.
    private IEnumerable<List<Sample>> QuietStretches() {
        foreach (var segment in Usable()) {
            var stretch = new List<Sample>();
            var afterPulse = false;
            foreach (var sample in segment) {
                if (sample.DecDurationMs != 0) {
                    if (IsLongEnough(stretch)) {
                        yield return stretch;
                    }
                    stretch = [];
                    afterPulse = true;
                } else if (afterPulse) {
                    afterPulse = false;
                } else {
                    stretch.Add(sample);
                }
            }
            if (IsLongEnough(stretch)) {
                yield return stretch;
            }
        }
    }

    private bool IsLongEnough(List<Sample> stretch) =>
        stretch.Count >= MinStretchFrames && stretch[^1].TimeSec - stretch[0].TimeSec >= _minStretchSeconds;

    private static bool IsUsable(List<Sample>? segment) => segment is { Count: >= MinSegmentFrames };

    private IEnumerable<List<Sample>> Usable() {
        foreach (var segment in _segments) {
            if (IsUsable(segment)) {
                yield return segment;
            }
        }
    }

    private static double Mean(double[] values) {
        double sum = 0;
        foreach (var v in values) {
            sum += v;
        }
        return sum / values.Length;
    }
}
