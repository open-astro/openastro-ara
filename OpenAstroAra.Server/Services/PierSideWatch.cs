#region "copyright"

/*
    Copyright (c) 2026 Open Astro and the OpenAstro Ara contributors

    This file is part of OpenAstro Ara (forked from N.I.N.A.).

    This Source Code Form is subject to the terms of the Mozilla Public
    License, v. 2.0. If a copy of the MPL was not distributed with this
    file, You can obtain one at http://mozilla.org/MPL/2.0/.
*/

#endregion "copyright"

using System;
using PierSide = OpenAstroAra.Core.Enums.PierSide;

namespace OpenAstroAra.Server.Services;

/// <summary>
/// #1134 — keeps the pier side a mount is really on when its driver works the side out from the hour angle
/// (AlpacaBridge's iOptron and ZWO drivers). Such a driver says "west" until the target crosses the meridian and
/// "east" from then on, although the mount did not move. A run that was held across the meridian (a pause, a lost
/// guide star, a guider restart) then read a mount that had flipped already, and went on without its flip.
/// A mount cannot change its side while it only follows the sky: seen on the west side before the meridian, it is on
/// the west side until it moves. Observed under the telescope service's commit lock, like <see cref="SlewEventWatch"/>.
/// </summary>
internal sealed class PierSideWatch {

    // More than this between two reads, in right ascension and in hour angle, is a move: a mount that tracks keeps
    // the first and a mount that stands still keeps the second. A dither or a centring step is far smaller.
    private const double MovedHours = 1.0 / 15.0;

    private string? _deviceId;

    /// <summary>What the driver said before the meridian, since the mount last moved: "west" once it said so, else its last
    /// word, which can be "unknown". Null when the mount was not seen there.</summary>
    public PierSide? SideBeforeMeridian { get; private set; }

    private double _raHours;
    private double _hourAngleHours;

    /// <summary>A read of the mount: <paramref name="reported"/> is the driver's side, the result is the side the
    /// mount is on. An hour angle that cannot be said (no position, no site) leaves the driver's word as it is,
    /// unless the mount is known to be on the west side already.</summary>
    public PierSide Observe(string? deviceId, PierSide reported, double? raHours, double? hourAngleHours, bool slewing) {
        if (slewing || deviceId != _deviceId) {
            NoteMoved();
            _deviceId = deviceId;
        }
        if (raHours is double ra && hourAngleHours is double hourAngle && double.IsFinite(ra) && double.IsFinite(hourAngle)) {
            if (SideBeforeMeridian is not null && Apart(ra, _raHours) > MovedHours && Apart(hourAngle, _hourAngleHours) > MovedHours) {
                NoteMoved();
            }
            if (!slewing && hourAngle < 0 && SideBeforeMeridian != PierSide.pierWest
                    && (SideBeforeMeridian is null || reported != PierSide.pierUnknown)) {
                SideBeforeMeridian = reported;
            }
            (_raHours, _hourAngleHours) = (ra, hourAngle);
        }
        return SideBeforeMeridian == PierSide.pierWest && reported == PierSide.pierEast ? PierSide.pierWest : reported;
    }

    /// <summary>A go-to arrived: the driver's word counts again.</summary>
    public void NoteMoved() => SideBeforeMeridian = null;

    private static double Apart(double a, double b) {
        var d = Math.Abs(a - b) % 24.0;
        return Math.Min(d, 24.0 - d);
    }
}
