#region "copyright"

/*
    Copyright (c) 2026 Open Astro and the OpenAstro Ara contributors

    This file is part of OpenAstro Ara (forked from N.I.N.A.).

    This Source Code Form is subject to the terms of the Mozilla Public
    License, v. 2.0. If a copy of the MPL was not distributed with this
    file, You can obtain one at http://mozilla.org/MPL/2.0/.
*/

#endregion "copyright"

using OpenAstroAra.Equipment.Equipment.MyGuider.PHD2;
using System;
using System.Collections.Generic;

namespace OpenAstroAra.Server.Services;

/// <summary>The guided check's guide steps, in order: settled, corrected guiding only. Errors in arc-seconds, pulses in
/// milliseconds (0 = no correction on that step).</summary>
public sealed record GuidedCheckSample(
    IReadOnlyList<double> RaArcsec,
    IReadOnlyList<double> DecArcsec,
    IReadOnlyList<double> RaPulseMs,
    IReadOnlyList<double> DecPulseMs,
    double? MainScaleArcsecPerPx);

/// <summary>What the guided check works out. Null fields are left as they are.</summary>
public sealed record GuidedCheckResult(
    double RmsArcsec,
    double SettleArcsec,
    double RaAggressiveness,
    double DecAggressiveness,
    double? DitherMainPx,
    int? DitherEveryNFrames);

/// <summary>
/// The Guiding step's guided check (part 4): about 3 minutes of real guiding at the tuning spot with the settings the
/// Guiding Assistant gave, then Ara sets from it, itself:
/// <list type="bullet">
/// <item>Settle tolerance: 2.5 × the guided RMS, at least <see cref="MinSettleArcsec"/>, at most
/// <see cref="GuidingUnits.MaxSettleArcsec"/>.</item>
/// <item>RA and Dec aggressiveness: ±0.1 by Ara's own lag-1 rule (<see cref="GuidingCorrectionRule"/>; PHD2 has no tool
/// for this).</item>
/// <item>Dither amount in main-camera pixels: three times the guided RMS, at least <see cref="MinDitherMainPx"/>, at
/// most <see cref="MaxDitherMainPx"/>, so each dither moves the stars clearly further than guiding wanders.</item>
/// <item>Dither frequency for new plans, from the light exposure: every frame from 180 s, every 2nd from 60 s, else
/// every 3rd.</item>
/// </list>
/// Pure and static.
/// </summary>
public static class GuidedCheckRule {
    public const int DurationSec = 180;
    public const double MinSettleArcsec = 1.5;
    public const double SettleRmsFactor = 2.5;
    public const double DitherRmsFactor = 3.0;
    public const double MinDitherMainPx = 5, MaxDitherMainPx = 20;

    /// <summary>Fewer settled guide steps than this says nothing: the check changes nothing.</summary>
    public const int MinSteps = GuidingCorrectionRule.MinSamples;

    /// <summary>The settings the check works out, or null when there were too few guide steps.</summary>
    public static GuidedCheckResult? Work(GuidedCheckSample sample, double raAggressiveness, double decAggressiveness,
            int lightExposureSec) {
        ArgumentNullException.ThrowIfNull(sample);
        if (sample.RaArcsec.Count < MinSteps || sample.DecArcsec.Count < MinSteps) {
            return null;
        }
        var rms = Math.Sqrt(Variance(sample.RaArcsec) + Variance(sample.DecArcsec));
        var settle = Math.Round(Math.Clamp(SettleRmsFactor * rms, MinSettleArcsec, GuidingUnits.MaxSettleArcsec), 1);
        var ra = GuidingCorrectionRule.NextAggressiveness(raAggressiveness,
            GuidingCorrectionRule.Judge(sample.RaArcsec, sample.RaPulseMs).Correction);
        var dec = GuidingCorrectionRule.NextAggressiveness(decAggressiveness,
            GuidingCorrectionRule.Judge(sample.DecArcsec, sample.DecPulseMs).Correction);
        double? dither = sample.MainScaleArcsecPerPx is > 0 and var main
            ? Math.Clamp(Math.Ceiling(DitherRmsFactor * rms / main), MinDitherMainPx, MaxDitherMainPx)
            : null;
        return new GuidedCheckResult(Math.Round(rms, 2), settle, ra, dec, dither, DitherEvery(lightExposureSec));
    }

    /// <summary>How often new plans dither for a light exposure: every frame from 180 s, every 2nd from 60 s, else every
    /// 3rd; null when the exposure is not known.</summary>
    public static int? DitherEvery(int lightExposureSec) =>
        lightExposureSec <= 0 ? null : lightExposureSec >= 180 ? 1 : lightExposureSec >= 60 ? 2 : 3;

    private static double Variance(IReadOnlyList<double> x) {
        double mean = 0;
        foreach (var v in x) {
            mean += v;
        }
        mean /= x.Count;
        double sum = 0;
        foreach (var v in x) {
            sum += (v - mean) * (v - mean);
        }
        return sum / x.Count;
    }
}
