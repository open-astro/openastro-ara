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
using System.Globalization;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Server.Services;

/// <summary>
/// The mechanical angles the rotator may turn through, from the profile's rig setup: the arc that runs upward from
/// <see cref="MinDeg"/> to <see cref="MaxDeg"/> (-170 to 170, 350 to 10). The camera's cables cannot follow it past
/// either end. Pure angle maths, no device.
/// </summary>
internal readonly record struct RotatorRange(double MinDeg, double MaxDeg) {

    /// <summary>Float noise at an edge: the Alpaca angles are floats. Not a margin for the mechanics.</summary>
    internal const double ToleranceDeg = 0.05;

    /// <summary>The smallest arc the limits must leave out. A rotator may settle up to
    /// <see cref="RotatorDriftWatch.DefaultToleranceDeg"/> past an edge, and it must still be clear which edge it is
    /// at: with less left out, one reading past the edge would look like the other end of the range, a full turn
    /// of cable away.</summary>
    internal const double MinGapDeg = 2;

    /// <summary>The longest turn sent as one move. Most drivers turn the short way round, so a turn of 180 degrees or more
    /// would go through the angles the limits leave out. One that goes the other way is caught by <see cref="IsOnTheWay"/>.</summary>
    internal const double MaxSingleMoveDeg = 170;

    /// <summary>The longest step of a turn that has to be split.</summary>
    internal const double MaxStepDeg = 90;

    /// <summary>The range in the rig setup, or null when it holds none.</summary>
    public static RotatorRange? From(RigSetupDto setup) =>
        setup is { RotatorMinAngleDeg: double min, RotatorMaxAngleDeg: double max } && Error(min, max) is null
            ? new RotatorRange(min, max)
            : null;

    /// <summary>Why a pair of limits cannot be saved, or null when it can. Both null = no limits.</summary>
    public static string? Error(double? minDeg, double? maxDeg) {
        if (minDeg is null && maxDeg is null) {
            return null;
        }
        if (minDeg is not double min || maxDeg is not double max) {
            return "Set both rotator_min_angle_deg and rotator_max_angle_deg, or neither.";
        }
        if (!double.IsFinite(min) || !double.IsFinite(max) || Math.Abs(min) > 360 || Math.Abs(max) > 360) {
            return "The rotator angles must be between -360 and 360 degrees.";
        }
        var span = new RotatorRange(min, max).SpanDeg;
        if (span <= 0) {
            return "The rotator's maximum angle must be above its minimum angle.";
        }
        return span <= 360 - MinGapDeg
            ? null
            : string.Create(CultureInfo.InvariantCulture,
                $"The rotator angles must leave out at least {MinGapDeg:0.##} degrees of the circle (got {min:0.##} to {max:0.##}). Leave both empty for no limits.");
    }

    /// <summary>How far the allowed arc runs up from <see cref="MinDeg"/>.</summary>
    public double SpanDeg => MaxDeg < MinDeg ? MaxDeg - MinDeg + 360 : MaxDeg - MinDeg;

    /// <summary>Whether the rotator may be at this mechanical angle.</summary>
    public bool Allows(double angleDeg) {
        var along = AlongRange(angleDeg);
        return along >= -ToleranceDeg && along <= SpanDeg + ToleranceDeg;
    }

    /// <summary>How far the rotator turns from one angle to the other without leaving the range.</summary>
    public double TurnDeg(double fromDeg, double toDeg) => Math.Abs(AlongRange(toDeg) - AlongRange(fromDeg));

    /// <summary>The next move of a turn from <paramref name="nowDeg"/> to the allowed <paramref name="targetDeg"/>, both
    /// ways round measured inside the range: the target itself when one move gets there the right way round, else a
    /// step towards it. A rotator found outside the range goes back in by the nearer end.</summary>
    public (double AngleDeg, bool IsTarget) NextMove(double nowDeg, double targetDeg) {
        var from = AlongRange(nowDeg);
        var turn = AlongRange(targetDeg) - from;
        if (Math.Abs(turn) <= MaxSingleMoveDeg) {
            return (Wrap(targetDeg), true);
        }
        var steps = Math.Ceiling(Math.Abs(turn) / MaxStepDeg);
        return (Wrap(MinDeg + from + turn / steps), false);
    }

    /// <summary>How far off its way a turn may read before it is stopped: a reading from before a turn round, or a driver
    /// that ends every move from the same side. Outside the range there is no such room.</summary>
    internal const double WayToleranceDeg = 5;

    /// <summary>Whether a rotator that was sent from one angle to the other may read <paramref name="angleDeg"/> meanwhile:
    /// it is between the two, inside the range. One that started outside the range may still come back in.</summary>
    public bool IsOnTheWay(double fromDeg, double toDeg, double angleDeg) {
        var (from, to, at) = (AlongRange(fromDeg), AlongRange(toDeg), AlongRange(angleDeg));
        var (low, high) = (Math.Min(from, to), Math.Max(from, to));
        return at >= Math.Max(low - WayToleranceDeg, Math.Min(low, 0) - RotatorDriftWatch.DefaultToleranceDeg)
            && at <= Math.Min(high + WayToleranceDeg, Math.Max(high, SpanDeg) + RotatorDriftWatch.DefaultToleranceDeg);
    }

    /// <summary>A short allowed turn from <paramref name="nowDeg"/>, towards the end that is further away.</summary>
    public double ShortTurnFrom(double nowDeg) {
        var from = AlongRange(nowDeg);
        return Wrap(MinDeg + (from < SpanDeg / 2 ? Math.Min(from + WayToleranceDeg, SpanDeg) : Math.Max(from - WayToleranceDeg, 0)));
    }

    /// <summary>Where a turn of <paramref name="turnDeg"/> ends, or null when the range does not allow that angle. With
    /// <paramref name="framing"/> a frame turned by 180 degrees is as good: then the shorter allowed one of the two.</summary>
    public double? TargetOf(double nowDeg, double turnDeg, bool framing) {
        var straight = Wrap(nowDeg + turnDeg);
        double? target = Allows(straight) ? straight : null;
        if (framing) {
            var turned = Wrap(straight + 180);
            if (Allows(turned) && (target is null || TurnDeg(nowDeg, turned) < TurnDeg(nowDeg, straight))) {
                target = turned;
            }
        }
        return target;
    }

    /// <summary>The angle into [0, 360).</summary>
    public static double Wrap(double angleDeg) {
        var a = angleDeg % 360;
        return a < 0 ? a + 360 : a;
    }

    // Degrees up from the lower limit: 0 to SpanDeg inside the range, below 0 or above SpanDeg outside it (whichever
    // end is nearer). A straight line, so a turn between two of these never crosses the arc that is left out.
    private double AlongRange(double angleDeg) {
        var up = Wrap(angleDeg - MinDeg);
        return up > SpanDeg + (360 - SpanDeg) / 2 ? up - 360 : up;
    }
}

/// <summary>What the rotator service offers a framing: the same frame can be reached at two angles.</summary>
internal interface IRotatorFraming {
    /// <summary>Turns the camera by <paramref name="deltaDeg"/> on the sky, for a frame that is as good turned by 180
    /// degrees. No limits: the relative move, unchanged. With limits: the shorter of the two that stays in the range.</summary>
    /// <exception cref="OpenAstroAra.Equipment.Equipment.MyRotator.RotatorRangeException">Neither angle is allowed, or the
    /// rotator's angle cannot be read.</exception>
    Task<float> TurnToFramingAsync(float deltaDeg, CancellationToken ct);
}
