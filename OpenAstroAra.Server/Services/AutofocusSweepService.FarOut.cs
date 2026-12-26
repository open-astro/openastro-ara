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
using OpenAstroAra.Server.Contracts;
using System;
using System.Collections.Generic;

namespace OpenAstroAra.Server.Services;

/// <summary>
/// Telling a far defocused field from a focused one. Full resolution cannot: it splits each big blurred star
/// into a few small blobs and reports a small star size (2026-12-25: median HFR 1.2 to 3.2 px on 23 to 185 "stars",
/// 120 to 230 steps from focus, where the binned frame read 11 to 20 px). The binned frame can, so it decides whether a
/// Smart shot counts (<see cref="FarOutLimit"/>) and whether a sweep reached focus (<see cref="StillOutOfFocus"/>).
/// Not in a crowded field (<see cref="Crowded"/>), where its stars run together: there full resolution decides alone.
/// </summary>
public sealed partial class AutofocusSweepService {

    /// <summary>How much lower than the reading a quarter of the sweep further in the binned reading at the edge must
    /// be to say the V still falls there. On the V recorded on 2026-12-25 a sweep of 8 to 10-step probes that ends right on
    /// focus falls 16 to 22 %, and the three that ended 62 steps short of it 28 to 29 %.</summary>
    internal const double FallingEdgeFraction = 0.2;

    /// <summary>How much both ends of a sweep must rise above its best binned reading to show a minimum between
    /// them. Both, because far from focus one reading alone can differ that much from the next (22 % on 2026-12-25).</summary>
    internal const double BinnedRiseFactor = 1.2;

    /// <summary>What a star of <paramref name="hfr"/> reads on the binned frame: the bin itself adds about half its
    /// width. 4.2 px for 1.2 px stars, which read 4.25 on 2026-12-25.</summary>
    internal static double BinnedHfrOf(double hfr) => Math.Sqrt(hfr * hfr + CoarseBinFactor * CoarseBinFactor / 4.0);

    /// <summary>The most a stored binned reading counts for, as a multiple of <see cref="BinnedHfrOf"/> of the stored
    /// in-focus HFR. In simulated fields a long focal length read up to 1.3 times it. More comes from a crowded field, whose
    /// stars run together in the bins, and says nothing of the next field.</summary>
    internal const double InFocusBinnedCap = 1.3;

    /// <summary>
    /// The binned HFR above which a frame is far out of focus: <see cref="CoarseGateRatio"/> × what this rig reads in
    /// focus. That is the binned HFR its last sweep stored (up to <see cref="InFocusBinnedCap"/>), or without one the stored
    /// in-focus HFR through <see cref="BinnedHfrOf"/>, or for a rig never measured <paramref name="sharpest"/>, the best
    /// this run saw. A fixed number would not do: simulated crowded fields and long focal lengths read 6 to 8 px in focus.
    /// On the 2026-12-25 V the limit is reached 85 steps out, about two half-widths: past the outer probes of a sweep sized
    /// from the V (<see cref="HalfWidthSweepFactor"/>). Where the stars are big in focus it is reached at one half-width, so the
    /// check shots of Smart Focus may read over it.
    /// </summary>
    private double FarOutLimit(double? sharpest = null) => FarOutLimit(_profiles.GetFocusCalibration(), sharpest);

    internal static double FarOutLimit(FocusCalibrationDto? calibration, double? sharpest = null) {
        static bool Known(double? value) => value is double v && double.IsFinite(v) && v > 0;
        var estimate = BinnedHfrOf(Known(calibration?.InFocusHfr) ? calibration!.InFocusHfr!.Value : Known(sharpest) ? sharpest!.Value : CoarseDefocusedHfr / 2);
        return CoarseGateRatio * (Known(calibration?.InFocusBinnedHfr) ? Math.Min(calibration!.InFocusBinnedHfr!.Value, InFocusBinnedCap * estimate) : estimate);
    }

    /// <summary>What a sweep around <paramref name="focus"/> says the rig reads in focus on the binned frame: its lowest
    /// reading. Null when binning lost the stars of a probe within a step of focus (a narrowband filter, faint stars): the
    /// lowest one left then lies out on the slope, and twice that would let a blurred shot pass.</summary>
    internal static double? InFocusBinned(IReadOnlyList<(int Position, double Binned)> readings, double focus, int stepSize) {
        var best = double.PositiveInfinity;
        foreach (var r in readings) {
            if (double.IsPositiveInfinity(r.Binned) && Math.Abs(r.Position - focus) <= stepSize) {
                return null;
            }
            best = r.Binned < best ? r.Binned : best;
        }
        return double.IsFinite(best) ? best : null;
    }

    /// <summary>A frame with more than one full-resolution star per this many native pixels shows a crowded field. In
    /// rendered fields twice as dense the stars ran together in the bins and read about 9 px in perfect focus, over the
    /// limit; at this density they still read under 8. The frames far out of focus on 2026-12-25 had 185 "stars" at most, and
    /// rendered dense fields break up into small blobs at under half this density.</summary>
    internal const int CrowdedFieldDivisor = 4000;

    /// <summary>True when full resolution finds so many stars that the binned reading says nothing of the focus. Never
    /// for as many blobs as noise makes (<see cref="NoiseFloodDivisor"/>), nor on a frame too small to be binned.</summary>
    internal static bool Crowded(int stars, int width, int height) =>
        Math.Min(width, height) / CoarseBinFactor >= MinBinnedSide
            && stars > width * height / CrowdedFieldDivisor && stars <= width * height / NoiseFloodDivisor;

    // A binned frame without measurable stars (+∞) proves nothing: sharp faint stars vanish in it too.
    private bool FarOut(double binned, int stars, AnalysisFrame frame) =>
        double.IsFinite(binned) && binned > FarOutLimit() && !Crowded(stars, frame.Width, frame.Height);

    /// <summary>Where a sweep that did not reach focus should go on. <c>Far</c>: every reading is far out, so
    /// search again from there; otherwise the V only runs out of the window, so centre the next sweep there.</summary>
    internal readonly record struct OutOfFocus(int Position, bool Far);

    /// <summary>
    /// Null when a sweep's binned readings are what a sweep across focus gives. Not null when even the best
    /// one is above <paramref name="farLimit"/> with no minimum between the ends, or when they still fall at one end of
    /// the sweep: focus lies beyond that end, whatever V the full-resolution readings show. A frame whose stars binning
    /// lost says focus may be inside the sweep, so then only the first test counts, and not that one either when most of the
    /// sweep is lost beyond a lowest reading just over the limit. NaN: not measured.
    /// </summary>
    internal static OutOfFocus? StillOutOfFocus(IReadOnlyList<(int Position, double Binned)> readings, double farLimit) {
        var sorted = new List<(int Position, double Binned)>(readings.Count);
        var lost = new List<int>();
        foreach (var r in readings) {
            if (double.IsFinite(r.Binned)) {
                sorted.Add(r);
            } else if (double.IsPositiveInfinity(r.Binned)) {
                lost.Add(r.Position);
            }
        }
        if (sorted.Count < FocusCurveFit.MinPoints) {
            return null;
        }
        sorted.Sort((a, b) => a.Position.CompareTo(b.Position));
        var last = sorted.Count - 1;
        var min = 0;
        for (var i = 1; i <= last; i++) {
            if (sorted[i].Binned < sorted[min].Binned) {
                min = i;
            }
        }
        var best = sorted[min].Binned;
        if (best > farLimit) {
            // The V falls into the probes that lost their stars, most of the sweep: a narrowband filter hides them near focus.
            // Only just over the limit: the false stars of 2026-12-25 came with readings of 11 px and more.
            var intoLost = lost.Count > sorted.Count && best <= BinnedRiseFactor * farLimit
                && ((min == 0 && lost.TrueForAll(p => p < sorted[0].Position)) || (min == last && lost.TrueForAll(p => p > sorted[last].Position)));
            return intoLost || Math.Min(sorted[0].Binned, sorted[last].Binned) >= BinnedRiseFactor * best
                ? null
                : new OutOfFocus(sorted[min].Position, Far: true);
        }
        var quarter = (last + 3) / 4;
        var inner = min == 0 ? quarter : min == last ? last - quarter : -1;
        return lost.Count == 0 && inner >= 0 && best <= (1 - FallingEdgeFraction) * sorted[inner].Binned
            ? new OutOfFocus(sorted[min].Position, Far: false)
            : null;
    }

    /// <summary>True when the fit puts focus next to a probe that read clearly blurrier than the sharpest one on both
    /// measurements, or on the full-resolution one alone when it is also more than a step away from the sharpest probe of a
    /// <see cref="ClearV"/>. Flat, uneven wings can pull a fit that still passes <see cref="MinFitRSquared"/> that far.</summary>
    internal static bool FitOnBlurredProbe(FocusCurveFitResult fit, IReadOnlyList<FocusPoint> points, IReadOnlyList<(int Position, double Binned)> readings, int stepSize) {
        var binned = new Dictionary<int, double>(readings.Count);
        foreach (var r in readings) {
            binned[r.Position] = r.Binned;
        }
        FocusPoint sharpest = points[0], nearest = points[0];
        foreach (var p in points) {
            sharpest = p.Hfr < sharpest.Hfr ? p : sharpest;
            nearest = Math.Abs(p.Position - fit.BestPosition) < Math.Abs(nearest.Position - fit.BestPosition) ? p : nearest;
        }
        if (nearest.Hfr < FineGateRatio * sharpest.Hfr) {
            return false;
        }
        return (Math.Abs(fit.BestPosition - sharpest.Position) > stepSize && ClearV(points, readings, stepSize))
            || (binned.TryGetValue((int)Math.Round(nearest.Position), out var there)
                && binned.TryGetValue((int)Math.Round(sharpest.Position), out var best)
                && double.IsFinite(there) && there >= BinnedRiseFactor * best);
    }

    /// <summary>True when the binned readings show one clear V around the sharpest probe: every probe more than a step
    /// away from it reads clearly blurrier. The sky is then fine and focus is within a step of that probe.</summary>
    internal static bool ClearV(IReadOnlyList<FocusPoint> points, IReadOnlyList<(int Position, double Binned)> readings, int stepSize) {
        var best = double.PositiveInfinity;
        foreach (var r in readings) {
            best = r.Binned < best ? r.Binned : best;
        }
        var sharpest = SharpestProbe(points).Position;
        foreach (var r in readings) {
            if (Math.Abs(r.Position - sharpest) > stepSize && r.Binned < BinnedRiseFactor * best) {
                return false;
            }
        }
        return double.IsFinite(best);
    }

    /// <summary>The sharpest probe of a sweep that gave no usable fit, when it lies more than half the half-width from
    /// the centre and the binned readings have their minimum on the same side, as far out. Both must agree: through
    /// clouds either one alone is sharpest somewhere by chance, and following it only costs the user time.</summary>
    internal static int? OffCentreMinimum(IReadOnlyList<FocusPoint> points, IReadOnlyList<(int Position, double Binned)> readings, int centre, int halfWidth) {
        (double Position, double Hfr)? sharpest = null;
        foreach (var p in points) {
            if (sharpest is null || p.Hfr < sharpest.Value.Hfr) {
                sharpest = (p.Position, p.Hfr);
            }
        }
        (int Position, double Binned)? binned = null;
        foreach (var r in readings) {
            if (double.IsFinite(r.Binned) && (binned is null || r.Binned < binned.Value.Binned)) {
                binned = r;
            }
        }
        if (sharpest is not { } s || binned is not { } b) {
            return null;
        }
        var (off, binnedOff) = (s.Position - centre, (double)b.Position - centre);
        return Math.Min(Math.Abs(off), Math.Abs(binnedOff)) > halfWidth / 2.0 && Math.Sign(off) == Math.Sign(binnedOff)
            ? (int)Math.Round(s.Position)
            : null;
    }

    /// <summary>What to do when the search could not reach focus, for the end of a failure text.</summary>
    internal const string FocusByHand = "move the focuser until the stars look like small dots, then run autofocus again";

    private const string MoreTravel = "re-zero the focuser or move the camera in or out by hand";

    private static string OutOfFocusReason(OutOfFocus missed, int centre, AutofocusSettingsDto settings, bool atTravelLimit) {
        var half = settings.Steps * settings.StepSize;
        return atTravelLimit
            ? $"the sharpest position is at the end of the focuser's travel ({missed.Position}) and focus is beyond it — {MoreTravel}"
            : missed.Far
                ? $"the stars are still big and blurred at the best position found ({missed.Position}) — {FocusByHand}"
                : $"focus is outside the range that was searched ({centre - half} to {centre + half}) — {FocusByHand}";
    }

    /// <summary>Why a sweep whose binned readings are fine gave no usable fit, and whether the end of the travel is to
    /// blame. The sky only when nothing else explains it: a step too wide for the telescope and a V too close to the end of
    /// the travel fail the same way under a clear sky, on every try.</summary>
    private static (string Reason, bool AtTravelLimit) NoFitReason(IReadOnlyList<FocusPoint> points, IReadOnlyList<(int Position, double Binned)> readings,
            int centre, AutofocusSettingsDto settings, string stepSource, (int Min, int Max) travel, int approach) {
        if (EdgeMinimum(points) is int edge) {
            var atLimit = AtTravelLimit(edge, travel, approach);
            return (OutOfFocusReason(new OutOfFocus(edge, Far: false), centre, settings, atLimit), atLimit);
        }
        // An automatic step this wide was already made smaller.
        if (stepSource == "manual" && MeasuredHalfWidth(points) is double width && StepSizeFor(width, settings.Steps) is var fits
                && fits < settings.StepSize * 3 / 4 && ClearV(points, readings, settings.StepSize)) {
            return ($"the step size of {settings.StepSize} is too wide for this telescope (about {fits} fits) — turn on Settings → Imaging → Autofocus → Automatic step size, then run autofocus again", false);
        }
        if (OffCentreMinimum(points, readings, centre, settings.Steps * settings.StepSize) is int offCentre && ClampSweepCentre(offCentre, settings, travel, approach) == centre) {
            var fix = stepSource == "manual" ? $"lower the step size, or {MoreTravel}" : MoreTravel;
            return ($"focus (near {offCentre}) is too close to the end of the focuser's travel ({(offCentre > centre ? travel.Max : travel.Min)}) to measure both sides of it — {fix}", true);
        }
        return ("the star sizes do not show where focus is — check for clouds, wind or a cover, then run autofocus again", false);
    }

    [LoggerMessage(Level = LogLevel.Information, Message = "Autofocus: the binned HFR is still {Best:0.##} at {Position} ({Why}) — focus is not in this sweep")]
    private partial void LogSweepMissedFocus(double best, int position, string why);

    [LoggerMessage(Level = LogLevel.Information, Message = "Autofocus: {Stars} stars at {Position:0}, a crowded field — the binned HFR does not say whether this sweep reached focus")]
    private partial void LogCrowdedField(int stars, double position);
}
