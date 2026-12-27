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

namespace OpenAstroAra.Server.Services;

/// <summary>What the photos before and after one motor turn show it was.</summary>
internal enum PolarAlignTurnVerdict {
    /// <summary>The photos cannot tell: no roll from the solver, and the camera looks close to the pole.</summary>
    NotKnown,
    /// <summary>About as far as told, about an axis near the pole, the way told.</summary>
    AsTold,
    /// <summary>The same, the other way.</summary>
    WrongWay,
    /// <summary>The mount hardly turned.</summary>
    TooLittle,
    /// <summary>The mount turned much farther than told.</summary>
    TooFar,
    /// <summary>The mount turned about something else than an axis near the pole: its Dec axis moved.</summary>
    OffAxis,
}

/// <summary>One judged turn. <paramref name="MotorDeg"/>: what the RA motor turned, east positive (null when not known);
/// <paramref name="AxisOffPoleDeg"/>: how far the axis of the whole turn stands from the pole (null without a roll).</summary>
internal readonly record struct PolarAlignJudgedTurn(PolarAlignTurnVerdict Verdict, double? MotorDeg, double? AxisOffPoleDeg);

/// <summary>
/// One RA turn, judged by the photos before and after it and by nothing the mount says. A solve gives the camera's whole
/// attitude, so two of them give the one turn that carries the first into the second: its axis and its size, on the ground,
/// wherever the camera looks and however it sits on the mount. A turn of the RA axis, tracking included, has the mount axis
/// as that axis, which stands as far from the pole as the mount is badly aligned; a Dec move of d in a turn of t tilts it by
/// atan(d / t) more. Without a roll the pointings alone are compared with a turn about the pole, where the camera looks
/// <see cref="MinFromPoleDeg"/> away from it at least; closer in they say nothing about one turn, and the axis fit is the
/// check. The bounds are wide on purpose: only a mount that does something else than it was told is stopped.
/// </summary>
internal static class PolarAlignTurnJudge {

    /// <summary>The farthest the axis of a turn may stand from the pole (degrees): a mount set down twice as badly as the 10°
    /// a start from here takes.</summary>
    internal const double MaxAxisOffPoleDeg = 20.0;

    /// <summary>With the camera within <see cref="MinFromPoleDeg"/> of the pole, as from Home, the tube shows where the mount
    /// axis is, however badly the mount is aligned: a turn about an axis this close to it is an RA turn too.</summary>
    internal const double MaxAxisOffTubeDeg = 10.0;

    /// <summary>How far from the pole the camera must look for its pointing alone to say how far the mount turned.</summary>
    internal const double MinFromPoleDeg = 30.0;

    /// <summary>A turn counts as too far only when it is also this much over (degrees): a stop that lands late adds the same
    /// to a short turn as to a long one.</summary>
    internal const double MinOverrunDeg = 20.0;

    /// <summary>The largest turn the photos may show for a told one (both without a sign): the final fit takes what the judge
    /// of the single turns took.</summary>
    internal static double MostTurnDeg(double toldDeg) =>
        Math.Max(PolarAlignService.MaxSolvedTurnRatio * toldDeg, toldDeg + MinOverrunDeg);

    /// <param name="before">The photo before the turn.</param>
    /// <param name="beforeAt">When the camera stood there, the mount still.</param>
    /// <param name="after">The photo after it.</param>
    /// <param name="toldDeg">The turn the mount was told, east positive.</param>
    /// <param name="trackedSeconds">How long the mount followed the sky between the two.</param>
    internal static PolarAlignJudgedTurn Judge(PolarAlignSolveOutcome before, DateTimeOffset beforeAt,
            PolarAlignSolveOutcome after, DateTimeOffset afterAt, double toldDeg, double trackedSeconds, SiteSettingsDto site) {
        ArgumentNullException.ThrowIfNull(site);
        var tracked = trackedSeconds * PolarAlignService.SiderealDegPerSecond;
        if (before.PositionAngleJnowDeg is double rollBefore && after.PositionAngleJnowDeg is double rollAfter) {
            var turn = PolarAlignGeometry.CameraTurn(
                new PolarAlignCameraPose(before.RaDegJnow, before.DecDegJnow, rollBefore, beforeAt),
                new PolarAlignCameraPose(after.RaDegJnow, after.DecDegJnow, rollAfter, afterAt), site.LatitudeDeg, site.LongitudeDeg);
            var motorDeg = turn.EastDeg + tracked;
            var offAxis = turn.AxisOffPoleDeg > MaxAxisOffPoleDeg
                && !(FromPoleDeg(before) < MinFromPoleDeg && turn.AxisOffTubeDeg <= MaxAxisOffTubeDeg);
            return new PolarAlignJudgedTurn(Verdict(motorDeg, Math.Abs(turn.EastDeg), toldDeg, offAxis), motorDeg, turn.AxisOffPoleDeg);
        }
        if (Math.Min(FromPoleDeg(before), FromPoleDeg(after)) < MinFromPoleDeg) {
            return new PolarAlignJudgedTurn(PolarAlignTurnVerdict.NotKnown, null, null);
        }
        // The sky turned under the mount between the photos; tracking followed some of that, the motor made the rest.
        var east = Math.IEEERemainder(after.RaDegJnow - before.RaDegJnow
            - ((afterAt - beforeAt).TotalSeconds * PolarAlignService.SiderealDegPerSecond) + tracked, 360.0);
        var decDeg = Math.Abs(after.DecDegJnow - before.DecDegJnow);
        // The most the Dec changes in a turn about an axis that far off the pole.
        var mostDec = 2.0 * Math.Asin(Math.Sin(Math.Abs(east) / 2.0 * Math.PI / 180.0) * Math.Sin(MaxAxisOffPoleDeg * Math.PI / 180.0)) * 180.0 / Math.PI;
        return new PolarAlignJudgedTurn(
            Verdict(east, Math.Max(Math.Abs(east), decDeg), toldDeg, offAxis: decDeg > mostDec), east, null);
    }

    private static PolarAlignTurnVerdict Verdict(double motorDeg, double movedDeg, double toldDeg, bool offAxis) {
        var told = Math.Abs(toldDeg);
        var least = PolarAlignService.MinSolvedTurnRatio * told;
        if (movedDeg < least && Math.Abs(motorDeg) < least) {
            return PolarAlignTurnVerdict.TooLittle; // it stood almost still: the photos' noise names no axis
        }
        if (offAxis) {
            return PolarAlignTurnVerdict.OffAxis;
        }
        if (Math.Abs(motorDeg) < least) {
            return PolarAlignTurnVerdict.TooLittle;
        }
        if (Math.Abs(motorDeg) > MostTurnDeg(told)) {
            return PolarAlignTurnVerdict.TooFar;
        }
        return Math.Sign(motorDeg) == Math.Sign(toldDeg) ? PolarAlignTurnVerdict.AsTold : PolarAlignTurnVerdict.WrongWay;
    }

    private static double FromPoleDeg(PolarAlignSolveOutcome s) => 90.0 - Math.Abs(s.DecDegJnow);
}
