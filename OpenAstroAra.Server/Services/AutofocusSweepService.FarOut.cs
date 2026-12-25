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

    /// <summary>
    /// The binned HFR above which a frame is far out of focus: <see cref="CoarseGateRatio"/> × what this rig reads in
    /// focus. That is the binned HFR its last sweep stored, or for an older calibration the stored in-focus HFR through
    /// <see cref="BinnedHfrOf"/>, or for a rig never measured <paramref name="sharpest"/>, the best this run saw. A fixed
    /// number would not do: simulated crowded fields and long focal lengths read 6 to 8 px in focus. On the 2026-12-25 V
    /// the limit is reached 85 steps out, about two half-widths: past the outer probes of a sweep sized from the V
    /// (<see cref="HalfWidthSweepFactor"/>), so no shot the calibration covers is refused.
    /// </summary>
    private double FarOutLimit(double? sharpest = null) => FarOutLimit(_profiles.GetFocusCalibration(), sharpest);

    internal static double FarOutLimit(FocusCalibrationDto? calibration, double? sharpest = null) {
        static bool Known(double? value) => value is double v && double.IsFinite(v) && v > 0;
        return CoarseGateRatio * (Known(calibration?.InFocusBinnedHfr)
            ? calibration!.InFocusBinnedHfr!.Value
            : BinnedHfrOf(Known(calibration?.InFocusHfr) ? calibration!.InFocusHfr!.Value : Known(sharpest) ? sharpest!.Value : CoarseDefocusedHfr / 2));
    }

    // A binned frame without measurable stars (+∞) proves nothing: sharp faint stars vanish in it too.
    private bool FarOut(double binned) => double.IsFinite(binned) && binned > FarOutLimit();

    /// <summary>Where a sweep that did not reach focus should go on. <c>Far</c>: every reading is far out, so
    /// search again from there; otherwise the V only runs out of the window, so centre the next sweep there.</summary>
    internal readonly record struct OutOfFocus(int Position, bool Far);

    /// <summary>
    /// Null when a sweep's binned readings are what a sweep across focus gives. Not null when even the best
    /// one is above <paramref name="farLimit"/> with no minimum between the ends, or when they still fall at one end of
    /// the sweep: focus lies beyond that end, whatever V the full-resolution readings show. A frame whose stars binning
    /// lost says focus may be inside the sweep, so then only the first test counts. NaN: not measured.
    /// </summary>
    internal static OutOfFocus? StillOutOfFocus(IReadOnlyList<(int Position, double Binned)> readings, double farLimit) {
        var sorted = new List<(int Position, double Binned)>(readings.Count);
        var lost = false;
        foreach (var r in readings) {
            if (double.IsFinite(r.Binned)) {
                sorted.Add(r);
            } else {
                lost |= double.IsPositiveInfinity(r.Binned);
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
            return Math.Min(sorted[0].Binned, sorted[last].Binned) >= BinnedRiseFactor * best
                ? null
                : new OutOfFocus(sorted[min].Position, Far: true);
        }
        var quarter = (last + 3) / 4;
        var inner = min == 0 ? quarter : min == last ? last - quarter : -1;
        return !lost && inner >= 0 && best <= (1 - FallingEdgeFraction) * sorted[inner].Binned
            ? new OutOfFocus(sorted[min].Position, Far: false)
            : null;
    }

    /// <summary>True when the fit puts focus next to a probe that read clearly blurrier than the sharpest one on both
    /// measurements. Flat, uneven wings can pull a fit that still passes <see cref="MinFitRSquared"/> that far.</summary>
    internal static bool FitOnBlurredProbe(FocusCurveFitResult fit, IReadOnlyList<FocusPoint> points, IReadOnlyList<(int Position, double Binned)> readings) {
        var binned = new Dictionary<int, double>(readings.Count);
        foreach (var r in readings) {
            binned[r.Position] = r.Binned;
        }
        FocusPoint sharpest = points[0], nearest = points[0];
        foreach (var p in points) {
            sharpest = p.Hfr < sharpest.Hfr ? p : sharpest;
            nearest = Math.Abs(p.Position - fit.BestPosition) < Math.Abs(nearest.Position - fit.BestPosition) ? p : nearest;
        }
        return nearest.Hfr >= FineGateRatio * sharpest.Hfr
            && binned.TryGetValue((int)Math.Round(nearest.Position), out var there)
            && binned.TryGetValue((int)Math.Round(sharpest.Position), out var best)
            && double.IsFinite(there) && there >= BinnedRiseFactor * best;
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

    private static string OutOfFocusReason(OutOfFocus missed, int centre, AutofocusSettingsDto settings, bool atTravelLimit) {
        var half = settings.Steps * settings.StepSize;
        return atTravelLimit
            ? $"the sharpest position is at the end of the focuser's travel ({missed.Position}) and focus is beyond it — re-zero the focuser or move the camera in or out by hand"
            : missed.Far
                ? $"the stars are still big and blurred at the best position found ({missed.Position}) — {FocusByHand}"
                : $"focus is outside the range that was searched ({centre - half} to {centre + half}) — {FocusByHand}";
    }

    [LoggerMessage(Level = LogLevel.Information, Message = "Autofocus: the binned HFR is still {Best:0.##} at {Position} ({Why}) — focus is not in this sweep")]
    private partial void LogSweepMissedFocus(double best, int position, string why);
}
