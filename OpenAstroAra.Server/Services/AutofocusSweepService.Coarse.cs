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
using System.Collections.Generic;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Server.Services;

/// <summary>
/// Coarse focus search ahead of the fine V-curve sweep. The fine sweep only spans
/// ±<c>Steps·StepSize</c> and measures at full resolution, where a badly defocused star is a faint,
/// wide disc that sinks under the detection threshold — so a start far from focus used to fail with
/// "untrustworthy probe". The coarse pass measures on a software-binned frame (averaging lifts the
/// disc's surface brightness above the noise and, on a one-shot-colour sensor, folds whole Bayer
/// tiles into luminance), walks toward smaller HFR with growing steps until it overshoots, then
/// halves the step back down to the sweep half-width and hands the fine sweep its centre.
/// </summary>
public sealed partial class AutofocusSweepService {

    /// <summary>Software bin factor for coarse probes. A multiple of 2 so each bin covers whole
    /// Bayer tiles; 8 measured ~22 px native HFR on an 80 px disc where full resolution read 4.6.</summary>
    internal const int CoarseBinFactor = 8;

    /// <summary>A frame whose binned sides would be shorter than this is measured without binning.</summary>
    internal const int MinBinnedSide = 32;

    /// <summary>Probe budget for the coarse pass (direction + expansion + refinement).</summary>
    internal const int CoarseMaxProbes = 20;

    /// <summary>The expanding step stops growing at this multiple of the sweep half-width.</summary>
    internal const int CoarseMaxStepMultiplier = 8;

    /// <summary>A one-step coarse probe whose HFR differs from the start's by no more than this fraction is
    /// indistinguishable from noise. Real V slopes move HFR 30-45 % per 100 steps in the fixtures (2.0 + |d|/50,
    /// 0.0185/step on the 2026-10-17 rig), flat wings sit within a few percent.</summary>
    internal const double CoarseNoiseBand = 0.05;

    /// <summary>Without a stored in-focus HFR, a start whose full-resolution HFR is above this (px) is clearly
    /// defocused: about twice the 1.2-1.5 px the rigs measure at focus, where the fine-sweep fixtures put the
    /// V's HFR-doubling point (2.5-3).</summary>
    internal const double CoarseDefocusedHfr = 3.0;

    /// <summary>Stars the sharpest full-resolution read needs before it can centre the sweep when the binned
    /// frame measured nothing at all. Against a binned neighbour it needs <see cref="SmartMinStars"/>.</summary>
    internal const int SharpCentreMinStars = 10;

    /// <summary>How many times the fine sweep may re-centre on an edge minimum before failing.</summary>
    internal const int MaxSweepRecentres = 2;

    /// <summary>A fine probe whose binned (coarse-metric) HFR exceeds this multiple of the sweep's best binned
    /// HFR, while its full-resolution HFR stays under <see cref="FineGateRatio"/> × the sharpest near-focus
    /// probe, is too defocused for the full-resolution measurement to be the star field, and is dropped. On 2026-10-17 (ASI533MC Pro) full resolution read HFR ≈ 1.2 on 9-15 "stars" from 540 to
    /// 1350, below the ≈ 1.27 measured near real focus, while the binned probe at 550 read 11.6 against
    /// 4.74 near focus: the plateau won the fit and the run settled at 1014. Every fine probe now logs
    /// its binned value, so the ratio can be checked against a real run.</summary>
    internal const double CoarseGateRatio = 2.0;

    /// <summary>The full-resolution side of the same veto: a probe the binned frame puts far from focus is
    /// dropped only while its full-resolution HFR stays under this multiple of the sharpest near-focus probe.
    /// The 2026-10-17 10 s run had genuine wings at 2.5-3.7 around a 1.22 minimum and the false plateau at
    /// 1.14-1.45, so 1.5× (1.83) separates them; comparing against a mid-slope probe instead dropped real
    /// wings and cost the fit.</summary>
    internal const double FineGateRatio = 1.5;

    /// <summary>Production coarse metric: native-pixel HFR measured on a software-binned frame, or
    /// +∞ when too few stars are measurable (treated as "worse than anything measured").</summary>
    internal static double DefaultCoarseMetric(AnalysisFrame frame, CancellationToken ct) {
        var factor = CoarseBinFactor;
        if (frame.Width / factor < MinBinnedSide || frame.Height / factor < MinBinnedSide) {
            factor = 1;
        }
        var (pixels, width, height) = SoftwareBin(frame.Pixels.Span, frame.Width, frame.Height, factor);
        var result = StarDetector.Detect(
            pixels, width, height,
            new StarDetectionParams { Sensitivity = 8.0, NoiseReduction = 0, IsAutoFocus = true },
            ct);
        var hfr = result.AverageHFR;
        return result.DetectedStars >= MinStarsPerProbe && hfr > 0 && double.IsFinite(hfr)
            ? hfr * factor
            : double.PositiveInfinity;
    }

    internal static (ushort[] Pixels, int Width, int Height) SoftwareBin(ReadOnlySpan<ushort> pixels, int width, int height, int factor) {
        if (factor <= 1) {
            return (pixels.ToArray(), width, height);
        }
        int ow = width / factor, oh = height / factor;
        var output = new ushort[ow * oh];
        var area = factor * factor;
        for (int y = 0; y < oh; y++) {
            for (int x = 0; x < ow; x++) {
                long sum = 0;
                for (int j = 0; j < factor; j++) {
                    int row = (y * factor + j) * width + x * factor;
                    for (int i = 0; i < factor; i++) {
                        sum += pixels[row + i];
                    }
                }
                output[y * ow + x] = (ushort)(sum / area);
            }
        }
        return (output, ow, oh);
    }

    /// <summary>
    /// Find the centre for the fine sweep. Returns <paramref name="start"/> unchanged when the start
    /// already brackets the minimum (the usual in-session refocus), a new centre when focus lies
    /// elsewhere, or null (logged) when no position yields measurable stars, the blur is the same everywhere, or the
    /// probe budget runs out before the minimum is bracketed.
    /// Every probe is entered moving down, like the sweep's: an upward one goes past its position by
    /// <paramref name="landing"/>'s overshoot and comes back. Moved straight up, a focuser with play turns without moving
    /// the camera, so the search compared one blur with itself and noise picked the direction (2026-12-25: three
    /// searches read 10.7 to 11.6 px on three positions that read 11.5, 12.9 and 15.1 from above, and went the wrong way).
    /// </summary>
    private async Task<int?> CoarseCentreAsync(AutofocusSettingsDto settings, int start, Landing landing, IProgress<ApplicationStatus> progress, CancellationToken token) {
        if (_coarseMetric is null) {
            return start;
        }
        var baseStep = settings.Steps * settings.StepSize;
        // #1540 — the direction probe moves one step size, not the whole half-width: a wide default step
        // (focuser with no µm/step) otherwise throws the first move far past focus.
        var probeStep = Math.Min(settings.StepSize, baseStep);
        var measured = new Dictionary<int, double>();
        // Positions where the binned frame lost every star but full resolution still measured enough of them.
        var sharpUnbinned = new HashSet<int>();
        var sharpReads = new Dictionary<int, StarDetectionResult>();
        var farOutAt = new HashSet<int>();
        _lastCoarseFailure = null;
        _longestExposure = 0;
        _mostStars = 0;
        var travel = landing.Travel;
        // Null until the first probe: which side of its play the focuser rests on is not known yet.
        int? at = null;

        async Task<int> GoTo(int position) {
            var reached = at is int from && position < from
                ? await _focuser.MoveAndReadAsync(position, token).ConfigureAwait(false)
                : await LandAndReadAsync(position, landing, token).ConfigureAwait(false);
            at = position;
            return reached;
        }

        async Task<double> Measure(int position, bool enoughStars = false) {
            if (measured.TryGetValue(position, out var known)) {
                return known;
            }
            token.ThrowIfCancellationRequested();
            Report(progress, $"Autofocus: coarse search at {position}");
            var reached = await GoTo(position).ConfigureAwait(false);
            var (frame, sharp, hfr, far) = enoughStars
                ? await ShootEnoughStarsAsync(settings, position, NearFocusHfr(), progress, token).ConfigureAwait(false)
                : await ShootAsync(settings, token).ConfigureAwait(false);
            // #1445 — full resolution beside every binned reading, so a run that walks away from focus on
            // bad frames (a slew still settling, a passing cloud) shows it in the log: the binned/full-res
            // ratio swings with defocus, so no rule is drawn from it until real runs show the pattern.
            LogCoarseProbe(reached, hfr, sharp.AverageHFR, sharp.DetectedStars);
            sharpReads[position] = sharp;
            measured[position] = hfr;
            if (far) {
                farOutAt.Add(position);
            }
            // +∞ has two causes: discs too big even for the binned frame, or stars so sharp and faint
            // (a narrowband filter) that binning averages them into the noise. Full resolution tells
            // whether anything is there; the neighbours decide which side of the V it is.
            if (!double.IsFinite(hfr) && Measurable(sharp)) {
                sharpUnbinned.Add(position);
            }
            // The coarse metric reports no star count (∞ = too few to measure); the run record shows it as 0.
            // A frame nothing could be measured on is always shown: big blurred discs tell the user why (2026-12-15).
            // The others only when the user started the run and is watching: a picture cost ~1.2 s on that rig.
            var measurable = double.IsFinite(hfr);
            var shown = !measurable || _tracker?.Trigger == AutofocusRunTracker.ManualTrigger;
            await RecordProbeAsync("coarse", reached, hfr, 0, measurable, CoarseMaxProbes, shown ? frame : null).ConfigureAwait(false);
            return hfr;
        }

        var pos = start;
        var h = await Measure(pos, enoughStars: true).ConfigureAwait(false);
        int dir;
        // A flat one-step probe is a wing only when the start is clearly defocused at full resolution: nothing
        // measurable there, or an HFR over twice the stored in-focus HFR (else CoarseDefocusedHfr). At the V's
        // bottom a small step reads flat too, and that must stay put.
        bool StartClearlyDefocused() => !Measurable(sharpReads[start]) || sharpReads[start].AverageHFR > NearFocusHfr();
        bool InTravel(int position) => position >= travel.Min && position <= travel.Max;
        // Never leap more than a quarter of a bounded travel in one move.
        var maxStep = baseStep * CoarseMaxStepMultiplier;
        if (travel.Min != int.MinValue && travel.Max != int.MaxValue) {
            maxStep = (int)Math.Min(maxStep, Math.Max(probeStep, ((long)travel.Max - travel.Min) / 4));
        }
        // Far out the V's wings are flat, so there a neighbour must differ by more than noise to say anything.
        var farOut = farOutAt.Contains(start);
        bool Lower(double neighbour) => neighbour < (farOut ? h * (1 - CoarseNoiseBand) : h);
        bool Higher(double neighbour) => neighbour > h * (1 + CoarseNoiseBand);
        while (true) {
            var up = start + probeStep;
            var hUp = InTravel(up) ? await Measure(up).ConfigureAwait(false) : double.PositiveInfinity;
            if (!double.IsFinite(h) && sharpUnbinned.Contains(start) && double.IsFinite(hUp)) {
                // A start whose stars only full resolution can see, between two neighbours the binned frame can
                // measure, sits inside the V: a start too defocused to bin would have a far neighbour lost too. Near
                // the travel stop the lower neighbour is the stop itself (2026-10-17: focus 220, half-width 288).
                var down = Math.Max(start - probeStep, travel.Min);
                var hDown = down < start ? await Measure(down).ConfigureAwait(false) : double.PositiveInfinity;
                if (double.IsFinite(hDown)) {
                    LogCoarseSharpStart(start, hUp, hDown);
                    return start;
                }
            }
            if (!double.IsFinite(h) && sharpUnbinned.Contains(start) && probeStep == baseStep) {
                // The binned frame lost the start and at least one far neighbour. When full resolution shows a
                // V across the same positions, its sharpest one is the centre.
                var down = Math.Max(start - probeStep, travel.Min);
                var hDown = down < start ? await Measure(down).ConfigureAwait(false) : double.PositiveInfinity;
                var needed = double.IsFinite(hUp) || double.IsFinite(hDown) ? SmartMinStars : SharpCentreMinStars;
                if (SharpestOfV(sharpReads, needed, NearFocusHfr()) is int sharpest) {
                    LogCoarseSharpCentre(sharpest, sharpReads[sharpest].AverageHFR, sharpReads[sharpest].DetectedStars);
                    return sharpest;
                }
            }
            if (Lower(hUp)) {
                dir = 1;
                pos = up;
                h = hUp;
            } else {
                var down = start - probeStep;
                var hDown = InTravel(down) ? await Measure(down).ConfigureAwait(false) : double.PositiveInfinity;
                if (Lower(hDown)) {
                    dir = -1;
                    pos = down;
                    h = hDown;
                } else if (farOut) {
                    if (Higher(hUp) && Higher(hDown)) {
                        // A minimum all the same: a rig whose stars are this big in focus, not yet measured.
                        LogCoarseResult(start, h);
                        return start;
                    }
                    if (probeStep >= maxStep || measured.Count + 2 > CoarseMaxProbes) {
                        _lastCoarseFailure = $"the stars are big and blurred everywhere from {Math.Max(down, travel.Min)} to {Math.Min(up, travel.Max)} — {FocusByHand}";
                        LogSweepFailed(_lastCoarseFailure);
                        return null;
                    }
                    // Not a direction yet: look further out on both sides.
                    probeStep = Math.Min(maxStep, probeStep < baseStep ? baseStep : probeStep * 2);
                    continue;
                } else if (double.IsFinite(h)) {
                    if (probeStep < baseStep && Math.Abs(hUp - h) <= CoarseNoiseBand * h && Math.Abs(hDown - h) <= CoarseNoiseBand * h && StartClearlyDefocused()) {
                        // Both neighbours one step out read the same as the start within noise, and the start is far out: a flat wing.
                        probeStep = baseStep;
                        continue;
                    }
                    LogCoarseResult(start, h);
                    return start;
                } else {
                    if (probeStep < baseStep) {
                        // Nothing measurable that close in (the binned frame is blind near focus): probe the half-width.
                        probeStep = baseStep;
                        continue;
                    }
                    // One longer frame before giving up, unless the start already read as blurred. It only starts
                    // the search again when it shows sharp stars, so a covered or clouded sky, or a focuser far
                    // out, costs that one frame.
                    if (!Measurable(sharpReads[start]) || LooksSharp(sharpReads[start], NearFocusHfr())) {
                        await GoTo(start).ConfigureAwait(false);
                        if (await ShootLongerAsync(settings, start, sharpReads[start].DetectedStars, progress, token).ConfigureAwait(false) is { } longer
                                && LooksSharp(longer.Result, NearFocusHfr())) {
                            return await CoarseCentreAsync(settings, start, landing, progress, token).ConfigureAwait(false);
                        }
                    }
                    _lastCoarseFailure = _mostStars == 0
                        ? $"no measurable stars at {start} or ±{probeStep} in frames of up to {_longestExposure:0.#} s — check for clouds or a cover, or rough-focus by hand"
                        : $"too little to focus on at {start} or ±{probeStep}: at most {_mostStars} stars in frames of up to {_longestExposure:0.#} s, and they do not show where focus is — check for clouds, or rough-focus by hand";
                    LogSweepFailed(_lastCoarseFailure);
                    return null;
                }
            }
            break;
        }

        // Expand: double the step while HFR keeps improving; the first rise brackets the minimum.
        var step = probeStep;
        var bracketed = false;
        while (measured.Count < CoarseMaxProbes) {
            step = Math.Min(step * 2, maxStep);
            var next = pos + dir * step;
            if (!InTravel(next)) {
                bracketed = true; // the travel stop is the far side of the bracket
                break;
            }
            var hNext = await Measure(next).ConfigureAwait(false);
            if (hNext < h) {
                pos = next;
                h = hNext;
            } else {
                bracketed = true;
                break;
            }
        }
        if (!bracketed) {
            _lastCoarseFailure = $"focus is further away than the search can reach (it went from {start} to {pos}) — {FocusByHand}";
            LogSweepFailed(_lastCoarseFailure);
            return null;
        }

        // Refine: halve the step around the best point until it is within the fine sweep's half-width.
        while (step > baseStep) {
            step = Math.Max(baseStep, step / 2);
            foreach (var candidate in new[] { pos + step, pos - step }) {
                if (!InTravel(candidate)) {
                    continue;
                }
                var hc = await Measure(candidate).ConfigureAwait(false);
                if (hc < h) {
                    pos = candidate;
                    h = hc;
                }
            }
        }
        LogCoarseResult(pos, h);
        // The walk ended near focus but with too few stars there: find the exposure the sweep needs first.
        if (pos != start && TooFewNearFocus(sharpReads[pos], farOutAt.Contains(pos), NearFocusHfr())) {
            await GoTo(pos).ConfigureAwait(false);
            var read = sharpReads[pos];
            while (TooFewNearFocus(read, farOut: false, NearFocusHfr())
                    && await ShootLongerAsync(settings, pos, read.DetectedStars, progress, token).ConfigureAwait(false) is { } longer) {
                read = longer.Result;
            }
        }
        return pos;
    }

    /// <summary>The position with the sharpest full-resolution read, when the reads form a V: that read has
    /// <paramref name="minStars"/> stars and is near focus, and the worst one is clearly blurrier
    /// (<see cref="FineGateRatio"/>). Null otherwise, as on the flat field of a few false stars that full
    /// resolution reports far from focus.</summary>
    private static int? SharpestOfV(Dictionary<int, StarDetectionResult> reads, int minStars, double nearFocusHfr) {
        int? sharpest = null;
        double best = double.PositiveInfinity, worst = 0;
        foreach (var (position, read) in reads) {
            if (!Measurable(read)) {
                continue;
            }
            worst = Math.Max(worst, read.AverageHFR);
            if (read.AverageHFR < best) {
                best = read.AverageHFR;
                sharpest = position;
            }
        }
        return sharpest is int p && reads[p].DetectedStars >= minStars && best <= nearFocusHfr && worst >= FineGateRatio * best ? p : null;
    }

    /// <summary>Production travel source: an absolute focuser's cached [Min, Max] once its driver has
    /// reported a real range; unbounded for a relative focuser (its tracked position has no travel stop
    /// at 0, so clamping there would pin every sweep near the start); null for an unreported range or
    /// no focuser, which keeps the sweep at or above 0.</summary>
    internal static async Task<(int Min, int Max)?> FocuserTravelAsync(IFocuserService focusers, CancellationToken ct) =>
        (await focusers.GetAsync(ct).ConfigureAwait(false))?.Capabilities switch {
            { AbsoluteFocuser: false } => (int.MinValue, int.MaxValue),
            { MaxPosition: > 0 } caps => (caps.MinPosition, caps.MaxPosition),
            _ => null,
        };

    /// <summary>Clamp a fine-sweep centre so every probe, from <c>centre − Steps·StepSize</c> up to the
    /// overshoot at <c>centre + Steps·StepSize + approach</c>, lies inside <paramref name="travel"/>.
    /// <paramref name="approach"/> is the run's backlash overshoot (<see cref="ApproachOvershoot(int, double?)"/>),
    /// one step when not given. A travel that holds the probes but not the overshoot (a wider sweep fails before
    /// this is reached) only keeps the bottom probe at or
    /// above the minimum.</summary>
    internal static int ClampSweepCentre(int centre, AutofocusSettingsDto settings, (int Min, int Max) travel, int? approach = null) {
        var halfWidth = settings.Steps * settings.StepSize;
        var lowest = travel.Min == int.MinValue ? int.MinValue : travel.Min + halfWidth;
        var highest = travel.Max == int.MaxValue ? int.MaxValue : travel.Max - halfWidth - (approach ?? settings.StepSize);
        return highest >= lowest ? Math.Clamp(centre, lowest, highest) : Math.Max(centre, lowest);
    }

    /// <summary>The edge position when the sampled minimum sits strictly at an end of the sweep.</summary>
    internal static int? EdgeMinimum(IReadOnlyList<FocusPoint> points) {
        if (points.Count < 2) {
            return null;
        }
        var sorted = new List<FocusPoint>(points);
        sorted.Sort((a, b) => a.Position.CompareTo(b.Position));
        var minIdx = 0;
        for (int i = 1; i < sorted.Count; i++) {
            if (sorted[i].Hfr < sorted[minIdx].Hfr) {
                minIdx = i;
            }
        }
        if (minIdx == 0 && sorted[0].Hfr < sorted[1].Hfr) {
            return (int)Math.Round(sorted[0].Position);
        }
        var last = sorted.Count - 1;
        if (minIdx == last && sorted[last].Hfr < sorted[last - 1].Hfr) {
            return (int)Math.Round(sorted[last].Position);
        }
        return null;
    }

    [LoggerMessage(Level = LogLevel.Information, Message = "Autofocus coarse probe: position {Position} HFR {Hfr:0.##} (native px, binned measurement); full resolution HFR {FullHfr:0.###} ({Stars} stars)")]
    private partial void LogCoarseProbe(int position, double hfr, double fullHfr, int stars);

    [LoggerMessage(Level = LogLevel.Information, Message = "Autofocus coarse search: the binned frame lost the stars at {Position} but full resolution sees them, between measurable neighbours (HFR {Up:0.##} above, {Down:0.##} below) — keeping it as the sweep centre")]
    private partial void LogCoarseSharpStart(int position, double up, double down);

    [LoggerMessage(Level = LogLevel.Information, Message = "Autofocus coarse search: the binned frame lost the stars but full resolution is sharpest at {Position} (HFR {Hfr:0.###}, {Stars} stars) — centring the fine sweep there")]
    private partial void LogCoarseSharpCentre(int position, double hfr, int stars);

    [LoggerMessage(Level = LogLevel.Information, Message = "Autofocus coarse search: centring the fine sweep at {Position} (HFR {Hfr:0.##})")]
    private partial void LogCoarseResult(int position, double hfr);

    [LoggerMessage(Level = LogLevel.Information, Message = "Autofocus probe at {Position} skipped: too few stars to measure ({Stars} stars, HFR {Hfr:0.###})")]
    private partial void LogProbeSkipped(int position, int stars, double hfr);

    [LoggerMessage(Level = LogLevel.Information, Message = "Autofocus probe at {Position} dropped: the binned frame reads HFR {Binned:0.##}, over {Ratio}× the sweep best {Best:0.##}, yet full resolution read HFR {Hfr:0.###} ({Stars} stars), as sharp as focus — not the star field, dropped")]
    private partial void LogProbeTooDefocused(int position, double binned, double ratio, double best, double hfr, int stars);

    [LoggerMessage(Level = LogLevel.Information, Message = "Autofocus probe at {Position}: binned HFR {Binned:0.##}")]
    private partial void LogProbeBinned(int position, double binned);

    [LoggerMessage(Level = LogLevel.Information, Message = "Autofocus: curve minimum at the sweep edge — re-centring at {Position} (re-sweep {Attempt})")]
    private partial void LogSweepRecentred(int position, int attempt);
}
