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

/// <summary>What one axis's guided error says about its correction strength.</summary>
public enum GuidingCorrection {
    /// <summary>Nothing clear: leave it.</summary>
    Keep,
    /// <summary>Under-correcting: the error lingers on one side; correct harder (or guide faster).</summary>
    Raise,
    /// <summary>Over-correcting: each pulse throws the star across the lock point; correct softer (or guide slower).</summary>
    Lower,
}

/// <summary>The verdict for one axis and the numbers behind it.</summary>
/// <param name="Lag1">Lag-1 autocorrelation of the guided error (around its mean), −1..1.</param>
/// <param name="SameSideFraction">Share of errors on the same side of the lock point as their mean.</param>
/// <param name="FlipAfterPulseFraction">Share of corrected steps whose next error is on the other side.</param>
public sealed record GuidingAxisJudgement(
    GuidingCorrection Correction,
    double Lag1,
    double SameSideFraction,
    double FlipAfterPulseFraction,
    int Samples);

/// <summary>
/// Ara's own rule for whether guiding corrects too little or too much on one axis, from the guided error alone (PHD2
/// has no tool for this: its Guiding Assistant measures the sky with guiding off, and suggests a minimum move and
/// exposure, never an aggressiveness from guided data).
/// <list type="bullet">
/// <item>Under-correcting: consecutive errors are strongly alike (lag-1 autocorrelation above
/// <see cref="UnderCorrectingLag1"/>) and mostly on one side of the lock point (at least
/// <see cref="OneSideFraction"/>): each pulse leaves part of the error behind.</item>
/// <item>Over-correcting: consecutive errors are unlike (lag-1 below <see cref="OverCorrectingLag1"/>) and the star
/// mostly jumps to the other side right after a pulse (at least <see cref="FlipAfterPulse"/>).</item>
/// <item>Otherwise keep. Fewer than <see cref="MinSamples"/> guide steps is no verdict.</item>
/// </list>
/// Pure and static: the guiding self-tuning between frames and the Guiding step's guided check both use it.
/// </summary>
public static class GuidingCorrectionRule {

    public const int MinSamples = 30;
    public const double UnderCorrectingLag1 = 0.5;
    public const double OneSideFraction = 0.7;
    public const double OverCorrectingLag1 = -0.2;
    public const double FlipAfterPulse = 0.6;

    /// <summary>One nudge of aggressiveness, and its hard bounds (fractions of a full correction).</summary>
    public const double AggressivenessStep = 0.1;
    public const double MinAggressiveness = 0.3;
    public const double MaxAggressiveness = 1.0;

    /// <summary>The guide exposures the self-tuning moves between, one step at a time (milliseconds).</summary>
    public static readonly IReadOnlyList<int> ExposureStepsMs = [500, 1000, 2000, 4000];

    /// <summary>Judges one axis. <paramref name="errors"/> are the guided errors in order (any unit; settling and
    /// assistant steps left out). <paramref name="pulsesMs"/>, when given, are the correction pulses sent on the same
    /// steps (0 = none); without them every step counts as corrected.</summary>
    public static GuidingAxisJudgement Judge(IReadOnlyList<double> errors, IReadOnlyList<double>? pulsesMs = null) {
        ArgumentNullException.ThrowIfNull(errors);
        var n = errors.Count;
        if (n < MinSamples) {
            return new GuidingAxisJudgement(GuidingCorrection.Keep, double.NaN, double.NaN, double.NaN, n);
        }
        var lag1 = Lag1Autocorrelation(errors);
        double mean = 0;
        foreach (var e in errors) {
            mean += e;
        }
        mean /= n;
        var side = Math.Sign(mean);
        var sameSide = 0;
        foreach (var e in errors) {
            if (side != 0 && Math.Sign(e) == side) {
                sameSide++;
            }
        }
        var sameSideFraction = (double)sameSide / n;
        int pulsed = 0, flipped = 0;
        for (var i = 0; i + 1 < n; i++) {
            var corrected = pulsesMs is null || (i < pulsesMs.Count && Math.Abs(pulsesMs[i]) > 0);
            if (!corrected || errors[i] == 0) {
                continue;
            }
            pulsed++;
            if (Math.Sign(errors[i + 1]) == -Math.Sign(errors[i])) {
                flipped++;
            }
        }
        var flipFraction = pulsed == 0 ? 0 : (double)flipped / pulsed;
        var correction = lag1 > UnderCorrectingLag1 && sameSideFraction >= OneSideFraction ? GuidingCorrection.Raise
            : lag1 < OverCorrectingLag1 && flipFraction >= FlipAfterPulse ? GuidingCorrection.Lower
            : GuidingCorrection.Keep;
        return new GuidingAxisJudgement(correction, lag1, sameSideFraction, flipFraction, n);
    }

    /// <summary>Lag-1 autocorrelation around the series mean; 0 for a constant series or fewer than two values.</summary>
    public static double Lag1Autocorrelation(IReadOnlyList<double> x) {
        ArgumentNullException.ThrowIfNull(x);
        var n = x.Count;
        if (n < 2) {
            return 0;
        }
        double mean = 0;
        foreach (var v in x) {
            mean += v;
        }
        mean /= n;
        double num = 0, den = 0;
        for (var i = 0; i < n; i++) {
            var d = x[i] - mean;
            den += d * d;
            if (i + 1 < n) {
                num += d * (x[i + 1] - mean);
            }
        }
        return den <= 0 ? 0 : num / den;
    }

    /// <summary>The aggressiveness one nudge away, within the bounds; the same value when the bound stops it.</summary>
    public static double NextAggressiveness(double current, GuidingCorrection correction) {
        var next = correction switch {
            GuidingCorrection.Raise => current + AggressivenessStep,
            GuidingCorrection.Lower => current - AggressivenessStep,
            _ => current,
        };
        return Math.Round(Math.Clamp(next, MinAggressiveness, MaxAggressiveness), 2);
    }

    /// <summary>The guide exposure one step away when aggressiveness can go no further: under-correcting guides
    /// faster (shorter), over-correcting averages more seeing (longer). Only steps inside
    /// [<paramref name="minMs"/>, <paramref name="maxMs"/>] (the guide darks' range); null when there is none.</summary>
    public static int? NextExposureMs(int currentMs, GuidingCorrection correction, int minMs, int maxMs) {
        if (correction == GuidingCorrection.Keep) {
            return null;
        }
        int? best = null;
        foreach (var step in ExposureStepsMs) {
            if (step < minMs || step > maxMs) {
                continue;
            }
            if (correction == GuidingCorrection.Raise && step < currentMs && (best is null || step > best)) {
                best = step;
            } else if (correction == GuidingCorrection.Lower && step > currentMs && (best is null || step < best)) {
                best = step;
            }
        }
        return best;
    }
}
