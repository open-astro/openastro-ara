#region "copyright"

/*
    Copyright (c) 2026 Open Astro and the OpenAstro Ara contributors

    This file is part of OpenAstro Ara (forked from N.I.N.A.).

    This Source Code Form is subject to the terms of the Mozilla Public
    License, v. 2.0. If a copy of the MPL was not distributed with this
    file, You can obtain one at http://mozilla.org/MPL/2.0/.
*/

#endregion "copyright"

using OpenAstroAra.Server.Contracts;
using System;
using System.Collections.Generic;
using System.Linq;

namespace OpenAstroAra.Server.Services;

/// <summary>What the catalog holds about one light frame's guiding and star shape: the raw facts a grade is built from.</summary>
public sealed record FrameGuidingRow(
    Guid Id,
    Guid SessionId,
    DateTimeOffset CapturedUtc,
    string TargetName,
    double? RaRmsArcsec,
    double? DecRmsArcsec,
    double? TotalRmsArcsec,
    double? PeakArcsec,
    bool? StartedUnsettled,
    double? Eccentricity,
    double? ElongationAngleDeg,
    double? SkyNorthImageDeg);

/// <summary>The direction stars are stretched, as one axis over the whole frame.</summary>
public static class StarElongation {

    /// <summary>The frame's common long axis in degrees [0, 180), from each star's axis and roundness, or null when the
    /// stars do not agree on one (round stars, or stretched every which way, as coma or tilt in the corners does).
    /// Axes are averaged as doubled angles, each weighted by how stretched the star is (1 − roundness); the result
    /// counts only when the weighted resultant keeps at least half of the total weight.</summary>
    public static double? CommonAxisDeg(IEnumerable<(double AngleDeg, double Roundness)> stars) {
        ArgumentNullException.ThrowIfNull(stars);
        double sx = 0, sy = 0, w = 0;
        foreach (var (angle, roundness) in stars) {
            if (!double.IsFinite(angle) || !double.IsFinite(roundness)) {
                continue;
            }
            var weight = Math.Clamp(1 - roundness, 0, 1);
            var a = 2 * angle * Math.PI / 180;
            sx += weight * Math.Cos(a);
            sy += weight * Math.Sin(a);
            w += weight;
        }
        if (w <= 1e-9 || Math.Sqrt(sx * sx + sy * sy) / w < 0.5) {
            return null;
        }
        return Fold180(Math.Atan2(sy, sx) * 180 / Math.PI / 2);
    }

    internal static double Fold180(double deg) {
        var d = deg % 180;
        return d < 0 ? d + 180 : d;
    }
}

/// <summary>Turns a picture direction into the sky's RA or Dec using the plate solve's position angle.</summary>
public static class SkyAxes {

    /// <summary>The line North–South runs along in the picture, degrees [0, 180) from +x towards +y (rows downwards).
    /// <paramref name="positionAngleDeg"/> is the solve's position angle: North from the picture's up, through East.
    /// Up is −90° in these coordinates; a mirrored picture turns the other way. Only the line matters (an axis), so
    /// which way East points makes no difference to RA versus Dec.</summary>
    public static double NorthAxisImageDeg(double positionAngleDeg, bool flipped) =>
        StarElongation.Fold180(flipped ? 90 + positionAngleDeg : 90 - positionAngleDeg);

    /// <summary>"dec" when the stretch runs within 30° of North–South, "ra" within 30° of East–West, else "between".</summary>
    public static string Classify(double elongationDeg, double northAxisDeg) {
        var diff = Math.Abs(StarElongation.Fold180(elongationDeg - northAxisDeg));
        var fromDec = Math.Min(diff, 180 - diff);
        return fromDec <= 30 ? "dec" : fromDec >= 60 ? "ra" : "between";
    }
}

/// <summary>A frame is flagged against its own night, never against a fixed number: guiding that is fine on one rig is
/// poor on another.</summary>
public static class NightOutlier {

    /// <summary>A night needs this many measured frames before any is called unusual.</summary>
    public const int MinFrames = 5;

    /// <summary>True when <paramref name="value"/> is above both 1.5 × the night's median and the median + 3 × MAD
    /// (the median absolute deviation, scaled to a standard deviation). Both: one wild frame in a calm night trips
    /// the MAD bar easily, and a noisy night needs the ratio too.</summary>
    public static bool IsHigh(double value, IReadOnlyList<double> night) {
        ArgumentNullException.ThrowIfNull(night);
        if (night.Count < MinFrames || !double.IsFinite(value)) {
            return false;
        }
        var median = Median(night);
        var mad = 1.4826 * Median(night.Select(v => Math.Abs(v - median)).ToList());
        return value > 1.5 * median && value > median + 3 * mad;
    }

    public static double Median(IReadOnlyList<double> values) {
        ArgumentNullException.ThrowIfNull(values);
        if (values.Count == 0) {
            return double.NaN;
        }
        var sorted = values.OrderBy(v => v).ToArray();
        var mid = sorted.Length / 2;
        return sorted.Length % 2 == 1 ? sorted[mid] : (sorted[mid - 1] + sorted[mid]) / 2;
    }
}

/// <summary>Builds a frame's guiding grade: the per-frame figures, the direction stars are stretched in the sky's
/// terms, and whether guiding or stretch is far above the night's own median.</summary>
public static class FrameGuidingGrade {

    /// <summary>The frames that make up a frame's night: the same session, within this much of its capture.</summary>
    public static readonly TimeSpan NightWindow = TimeSpan.FromHours(12);

    public static FrameGuidingDto? Build(FrameGuidingRow frame, IReadOnlyList<FrameGuidingRow> night) {
        ArgumentNullException.ThrowIfNull(frame);
        ArgumentNullException.ThrowIfNull(night);
        if (frame.TotalRmsArcsec is null && frame.ElongationAngleDeg is null && frame.StartedUnsettled is null) {
            return null;
        }
        var rmsNight = night.Where(r => r.TotalRmsArcsec is not null).Select(r => r.TotalRmsArcsec!.Value).ToList();
        var eccNight = night.Where(r => r.Eccentricity is not null).Select(r => r.Eccentricity!.Value).ToList();
        string? axis = frame.ElongationAngleDeg is double e && frame.SkyNorthImageDeg is double n ? SkyAxes.Classify(e, n) : null;
        return new FrameGuidingDto(
            RaRmsArcsec: frame.RaRmsArcsec,
            DecRmsArcsec: frame.DecRmsArcsec,
            TotalRmsArcsec: frame.TotalRmsArcsec,
            PeakArcsec: frame.PeakArcsec,
            StartedUnsettled: frame.StartedUnsettled,
            ElongationAngleDeg: frame.ElongationAngleDeg,
            ElongationAxis: axis,
            RmsHigh: frame.TotalRmsArcsec is double rms && NightOutlier.IsHigh(rms, rmsNight),
            ElongationHigh: frame.Eccentricity is double ecc && NightOutlier.IsHigh(ecc, eccNight),
            NightMedianRmsArcsec: rmsNight.Count >= NightOutlier.MinFrames ? NightOutlier.Median(rmsNight) : null,
            NightMedianEccentricity: eccNight.Count >= NightOutlier.MinFrames ? NightOutlier.Median(eccNight) : null);
    }
}
