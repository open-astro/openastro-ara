#region "copyright"
/*
    Copyright (c) 2026 Open Astro and the OpenAstro Ara contributors

    This file is part of OpenAstro Ara (forked from N.I.N.A.).

    This Source Code Form is subject to the terms of the Mozilla Public
    License, v. 2.0. If a copy of the MPL was not distributed with this
    file, You can obtain one at http://mozilla.org/MPL/2.0/.
*/
#endregion "copyright"

using OpenAstroAra.Astrometry;
using OpenAstroAra.Server.Contracts;
using System;

namespace OpenAstroAra.Server.Services;

/// <summary>
/// The Checklist's Guiding step: where the guider calibrates. A calibration is most accurate near the meridian
/// and the celestial equator, so the spot is half an hour east of the meridian (it does not reach the meridian
/// while the step runs, so no flip comes) at Dec 0. When Dec 0 is too low there (under the horizon or the lowest
/// altitude with <see cref="MarginDeg"/> to spare, or refused by a mount limit), the spot moves along the meridian
/// towards the visible pole, one degree at a time, to the first Dec that clears. Pure.
/// </summary>
public static class GuidingTuneSpot {

    /// <summary>Hour angle of the spot, hours: east of the meridian.</summary>
    public const double HourAngleHours = -0.5;

    /// <summary>The altitude the spot keeps above the horizon limit.</summary>
    public const double MarginDeg = 10.0;

    /// <summary>The farthest from the equator the spot goes. PHD2: calibrate within 20° of Dec 0 (and within an hour
    /// or two of the meridian); near the pole a calibration cannot be done.</summary>
    public const double MaxDistanceFromEquatorDeg = 20.0;

    /// <summary>The spot at <paramref name="atUtc"/>, or null with the reason when there is none.
    /// <paramref name="admitted"/> is Move Admission's answer for a person's GoTo there (horizon, clearance,
    /// counterweight); <paramref name="clearsHorizon"/> is the horizon check alone, asked
    /// <see cref="MarginDeg"/> lower on the same hour circle so the spot keeps its margin.</summary>
    public static (GuidingTuneSpotDto? Spot, string? Refusal) Pick(SiteSettingsDto site, DateTimeOffset atUtc,
            Func<Coordinates, bool> admitted, Func<Coordinates, bool> clearsHorizon) {
        ArgumentNullException.ThrowIfNull(site);
        ArgumentNullException.ThrowIfNull(admitted);
        ArgumentNullException.ThrowIfNull(clearsHorizon);
        var lstDeg = SiteAstrometry.LocalSiderealTimeDeg(atUtc, site.LongitudeDeg);
        var haDeg = HourAngleHours * 15.0;
        var raHours = SiteAstrometry.Mod360(lstDeg - haDeg) / 15.0;
        // Towards the pole the site sees: north in the northern hemisphere, south in the southern.
        var poleward = site.LatitudeDeg >= 0 ? 1.0 : -1.0;
        for (var step = 0.0; step <= MaxDistanceFromEquatorDeg; step += 1.0) {
            var dec = poleward * step;
            // Of date: the RA is made from the sidereal time, and the step's GoTo names no epoch (#2367).
            var target = new Coordinates(raHours, dec, Epoch.JNOW, Coordinates.RAType.Hours);
            // On the hour circle a lower Dec (away from the pole) is lower in the sky by about as much.
            var lower = new Coordinates(raHours, Math.Clamp(dec - poleward * MarginDeg, -90, 90), Epoch.JNOW, Coordinates.RAType.Hours);
            if (!admitted(target) || !clearsHorizon(lower)) {
                continue;
            }
            var alt = SiteAstrometry.AltitudeFromHourAngleDeg(dec, site.LatitudeDeg, haDeg);
            var az = SiteAstrometry.AzimuthFromHourAngleDeg(dec, site.LatitudeDeg, haDeg);
            return (new GuidingTuneSpotDto(Math.Round(raHours, 4), dec, Math.Round(alt, 1), Math.Round(az, 1)), null);
        }
        return (null, "No spot near the meridian is above your horizon and limits.");
    }
}
