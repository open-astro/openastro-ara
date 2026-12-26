#region "copyright"

/*
    Copyright (c) 2026 Open Astro and the OpenAstro Ara contributors

    This file is part of OpenAstro Ara (forked from N.I.N.A.).

    This Source Code Form is subject to the terms of the Mozilla Public
    License, v. 2.0. If a copy of the MPL was not distributed with this
    file, You can obtain one at http://mozilla.org/MPL/2.0/.
*/

#endregion "copyright"

using Microsoft.Extensions.Logging;
using OpenAstroAra.Core.Model;
using OpenAstroAra.Image.ImageAnalysis;
using OpenAstroAra.Server.Contracts;
using System;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Server.Services;

/// <summary>
/// The exposure of one autofocus run. It starts at the profile's autofocus exposure. A frame near focus with
/// too few stars is taken again at twice the exposure, up to <see cref="LongestClimbSeconds"/>, and the
/// exposure that found more stars is kept for the rest of the run. On 2026-12-21 a 2 s exposure gave 8 to 23
/// sharp stars: Smart Focus refused them nine times and two autofocus steps paused the plan. The stored
/// calibration still applies: from 2 s to 8 s the detector's median HFR moves by a few percent only.
/// </summary>
public sealed partial class AutofocusSweepService {

    /// <summary>The exposure is never doubled past this. A profile that asks for more keeps its own.</summary>
    internal const double LongestClimbSeconds = 10;

    /// <summary>A longer frame must find this × the stars, or the run stays at the shorter exposure and does not
    /// try again (a cloud, or stars that saturate).</summary>
    internal const double ClimbGainFactor = 1.2;

    // Per run, guarded by the sweep gate.
    private double _exposure;
    private bool _climbOver;
    // What the frames since the coarse search began showed, for a truthful failure text.
    private double _longestExposure;
    private int _mostStars;

    /// <summary>One frame and its two measurements. <c>Binned</c> is NaN when the run has no binned metric;
    /// <c>FarOut</c> is what it says of the focus, never true in a crowded field.</summary>
    private readonly record struct Shot(AnalysisFrame Frame, StarDetectionResult Result, double Binned, bool FarOut);

    /// <summary>HFR up to which a frame counts as near focus: twice the stored in-focus HFR, else
    /// <see cref="CoarseDefocusedHfr"/>. Further out few stars means big discs, not a short exposure.</summary>
    private double NearFocusHfr() =>
        _profiles.GetFocusCalibration()?.InFocusHfr is double inFocus && inFocus > 0 ? 2 * inFocus : CoarseDefocusedHfr;

    private static bool Measurable(StarDetectionResult read) =>
        read.DetectedStars >= MinStarsPerProbe && read.AverageHFR > 0 && double.IsFinite(read.AverageHFR) && !read.NoiseFlooded;

    // The median, not the average: with ten stars one blurred blob moves the average a lot.
    private static bool LooksSharp(StarDetectionResult read, double nearFocusHfr) =>
        Measurable(read) && FocusFeatureExtractor.Extract(read).MedianHFR is > 0 and var hfr && hfr <= nearFocusHfr;

    // Far out, full resolution reads a few small blobs on the blurred stars. A longer frame finds more of them and
    // would pass the star count (2026-12-25), so the binned reading has the last word.
    private static bool TooFewNearFocus(StarDetectionResult read, bool farOut, double nearFocusHfr) =>
        read.DetectedStars < SmartMinStars && LooksSharp(read, nearFocusHfr) && !farOut;

    private async Task<Shot> ShootAsync(AutofocusSettingsDto settings, CancellationToken token) {
        var frame = await _frames.CaptureForAnalysisAsync(_exposure, settings.Binning, token).ConfigureAwait(false);
        var result = _metric(frame, token);
        _longestExposure = Math.Max(_longestExposure, _exposure);
        if (!result.NoiseFlooded) {
            _mostStars = Math.Max(_mostStars, result.DetectedStars);
        }
        var binned = _coarseMetric?.Invoke(frame, token) ?? double.NaN;
        return new Shot(frame, result, binned, FarOut(binned, result.DetectedStars, frame));
    }

    /// <summary>One frame, taken again at a longer exposure while it has too few stars, reads no wider than
    /// <paramref name="nearFocusHfr"/> and is not far out of focus on the binned frame.</summary>
    private async Task<Shot> ShootEnoughStarsAsync(AutofocusSettingsDto settings, int position, double nearFocusHfr,
            IProgress<ApplicationStatus> progress, CancellationToken token) {
        var shot = await ShootAsync(settings, token).ConfigureAwait(false);
        while (TooFewNearFocus(shot.Result, shot.FarOut, nearFocusHfr)
                && await ShootLongerAsync(settings, position, shot.Result.DetectedStars, progress, token).ConfigureAwait(false) is { } longer) {
            shot = longer;
        }
        return shot;
    }

    /// <summary>The same frame at twice the exposure, which the run then keeps. Null, with the exposure unchanged,
    /// when that is too long, the frame failed, it did not find clearly more stars or it shows that they are far out of
    /// focus; the run then stops trying.</summary>
    [System.Diagnostics.CodeAnalysis.SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "The longer frame is an extra: when the camera refuses it, the run goes on with the frame it has. A real device fault shows on the next frame.")]
    private async Task<Shot?> ShootLongerAsync(AutofocusSettingsDto settings, int position, int stars,
            IProgress<ApplicationStatus> progress, CancellationToken token) {
        var shorter = _exposure;
        if (_climbOver || shorter * 2 > LongestClimbSeconds) {
            return null;
        }
        _exposure = shorter * 2;
        LogLongerExposure(stars, position, shorter, _exposure);
        Report(progress, $"Autofocus: few stars at {position}, taking a {_exposure:0.#} s frame");
        try {
            var longer = await ShootAsync(settings, token).ConfigureAwait(false);
            if (Measurable(longer.Result) && longer.Result.DetectedStars >= stars * ClimbGainFactor && !longer.FarOut) {
                LogExposureKept(_exposure, longer.Result.DetectedStars);
                return longer;
            }
            LogExposureNoGain(_exposure, longer.Result.DetectedStars, longer.Binned, shorter);
        } catch (Exception ex) when (ex is not OperationCanceledException) {
            LogExposureFailed(ex, _exposure, shorter);
        }
        _exposure = shorter;
        _climbOver = true;
        return null;
    }

    [LoggerMessage(Level = LogLevel.Information, Message = "Autofocus: {Stars} stars at {Position} in {Exposure:0.#} s, too few — taking it again at {Longer:0.#} s")]
    private partial void LogLongerExposure(int stars, int position, double exposure, double longer);

    [LoggerMessage(Level = LogLevel.Information, Message = "Autofocus: {Exposure:0.#} s found {Stars} stars — keeping that exposure for this autofocus")]
    private partial void LogExposureKept(double exposure, int stars);

    [LoggerMessage(Level = LogLevel.Information, Message = "Autofocus: {Exposure:0.#} s found {Stars} stars (binned HFR {Binned:0.##}), no real gain — staying at {Shorter:0.#} s")]
    private partial void LogExposureNoGain(double exposure, int stars, double binned, double shorter);

    [LoggerMessage(Level = LogLevel.Warning, Message = "Autofocus: the {Exposure:0.#} s frame failed — staying at {Shorter:0.#} s")]
    private partial void LogExposureFailed(Exception ex, double exposure, double shorter);
}
