#region "copyright"

/*
    Copyright (c) 2026 Open Astro and the OpenAstro Ara contributors

    This file is part of OpenAstro Ara (forked from N.I.N.A.).

    This Source Code Form is subject to the terms of the Mozilla Public
    License, v. 2.0. If a copy of the MPL was not distributed with this
    file, You can obtain one at http://mozilla.org/MPL/2.0/.
*/

#endregion "copyright"

using OpenAstroAra.PlateSolving;
using System;

namespace OpenAstroAra.Server.Services;

/// <summary>
/// The main camera's orientation on the sky from its last plate solve (a Center, a center-after-drift check, a solve
/// from the library). A light frame near the same spot reads it to turn its stars' stretch direction into RA or Dec.
/// A meridian flip turns the picture by 180°, which leaves the North-South line where it was; a rotator move is
/// picked up by the next solve.
/// </summary>
public sealed class SkyOrientationMemo {

    /// <summary>A solve this far (degrees) from the frame's pointing is about another field.</summary>
    public const double MaxSeparationDeg = 1.0;

    /// <summary>A solve this old no longer describes tonight's framing.</summary>
    public static readonly TimeSpan MaxAge = TimeSpan.FromHours(12);

    private readonly object _gate = new();
    private readonly Func<DateTimeOffset> _clock;
    private (double RaDeg, double DecDeg, double NorthAxisDeg, DateTimeOffset At)? _last;

    public SkyOrientationMemo(Func<DateTimeOffset>? clock = null) {
        _clock = clock ?? (() => DateTimeOffset.UtcNow);
    }

    public void Record(double raDeg, double decDeg, double positionAngleDeg, bool flipped) {
        if (!double.IsFinite(raDeg) || !double.IsFinite(decDeg) || !double.IsFinite(positionAngleDeg)) {
            return;
        }
        lock (_gate) {
            _last = (raDeg, decDeg, SkyAxes.NorthAxisImageDeg(positionAngleDeg, flipped), _clock());
        }
    }

    /// <summary>Remembers a successful solve; a failed one, or one without coordinates, changes nothing.</summary>
    public void Record(PlateSolveResult? result) {
        if (result is { Success: true, Coordinates: { } c }) {
            Record(c.RADegrees, c.Dec, result.PositionAngle, result.Flipped);
        }
    }

    /// <summary>Where North-South runs in a picture taken at this J2000 RA/Dec (degrees), or null when no recent
    /// solve was near it. An unknown pointing (no mount) trusts the last solve if it is recent.</summary>
    public double? NorthAxisFor(double? raDeg, double? decDeg) {
        lock (_gate) {
            if (_last is not { } last || _clock() - last.At > MaxAge) {
                return null;
            }
            if (raDeg is double ra && decDeg is double dec
                && Separation(ra, dec, last.RaDeg, last.DecDeg) > MaxSeparationDeg) {
                return null;
            }
            return last.NorthAxisDeg;
        }
    }

    private static double Separation(double ra1, double dec1, double ra2, double dec2) {
        double r = Math.PI / 180;
        var cos = Math.Sin(dec1 * r) * Math.Sin(dec2 * r) + Math.Cos(dec1 * r) * Math.Cos(dec2 * r) * Math.Cos((ra1 - ra2) * r);
        return Math.Acos(Math.Clamp(cos, -1, 1)) / r;
    }
}
