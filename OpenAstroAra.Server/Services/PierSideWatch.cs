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
internal sealed class PierSideWatch(PierSideSeen? seen = null) {

    // More than this between two reads, in right ascension and in hour angle, is a move: a mount that tracks keeps
    // the first and a mount that stands still keeps the second. A dither or a centring step is far smaller.
    private const double MovedHours = 1.0 / 15.0;
    private const double MovedDecDeg = 1;

    // The next night the same target passes the same place, and nobody knows what the mount did in between.
    private static readonly TimeSpan OneNight = TimeSpan.FromHours(12);

    // A driver that still says "west" this far past the meridian does not go by the hour angle, also when its clock is late.
    private const double WellPastHours = 0.25;

    // Long enough without a read for a flip that nobody saw.
    private static readonly TimeSpan Unwatched = TimeSpan.FromMinutes(1);

    private string? _deviceId = seen?.DeviceId;

    // The mount moved while Ara looked, and no read has said yet where to.
    private bool _moved;

    /// <summary>The last read of a mount that did not move since it was seen before the meridian, or since Ara saw it arrive past
    /// it; null when there is none. A new daemon starts with what the last one stored (#2355).</summary>
    public PierSideSeen? Seen { get; private set; } = seen;

    /// <summary>What the driver said before the meridian, since the mount last moved: "west" once it said so, else its last
    /// word, which can be "unknown". Null when the mount was not seen there.</summary>
    public PierSide? SideBeforeMeridian => Seen is { Arrived: false } ? Seen.SideBeforeMeridian : null;

    /// <summary>#2355 — past the meridian, nobody knows on which side the mount is: Ara did not see it before the meridian and did
    /// not see it move to where it points.</summary>
    public bool SideInDoubt => Seen is null && !_moved;

    /// <summary>A read of the mount: <paramref name="reported"/> is the driver's side, the result is the side the
    /// mount is on. With no <paramref name="here"/> (no position, no site) the driver's word stays as it is,
    /// unless the mount is known to be on the west side already.</summary>
    public PierSide Observe(string? deviceId, PierSide reported, PierSideSeen? here, bool slewing) {
        if (deviceId != _deviceId) {
            _deviceId = deviceId;
            (Seen, _moved) = (null, false);
        }
        if (slewing) {
            NoteMoved();
        } else if (here is not null) {
            if (Seen is not null && MayHaveMoved(Seen, here)) {
                var inSight = (here.AtUtc - Seen.AtUtc).Duration() <= Unwatched || FlippedInTheDriversWord(Seen, here);
                (Seen, _moved) = (null, inSight);
            }
            if (here.HourAngleHours < 0 && SideBeforeMeridian != PierSide.pierWest
                    && (Seen is null or { Arrived: true } || reported != PierSide.pierUnknown)) {
                Seen = here;
            } else if (Seen is not null) {
                Seen = here with { SideBeforeMeridian = Seen.SideBeforeMeridian, Arrived = Seen.Arrived };
            } else if (_moved) {
                Seen = here with { Arrived = true };
            }
            _moved = false;
        }
        return SideBeforeMeridian == PierSide.pierWest && reported == PierSide.pierEast ? PierSide.pierWest : reported;
    }

    /// <summary>A go-to arrived: the driver's word counts again.</summary>
    public void NoteMoved() => (Seen, _moved) = (null, true);

    // The same for two reads in a row, over a reconnect and over a restart of the daemon. The clock can be set back a little at any time.
    private static bool MayHaveMoved(PierSideSeen before, PierSideSeen now) =>
        (now.AtUtc - before.AtUtc).Duration() > OneNight
        || Math.Abs(now.DecDeg - before.DecDeg) > MovedDecDeg
        || (Apart(now.RaHours, before.RaHours) > MovedHours && Apart(now.HourAngleHours, before.HourAngleHours) > MovedHours)
        || FlippedInTheDriversWord(before, now);

    // Such a driver reads the side from the mount, so its word is enough for a flip that nobody saw.
    private static bool FlippedInTheDriversWord(PierSideSeen before, PierSideSeen now) =>
        before.DriverSide == PierSide.pierWest && before.HourAngleHours > WellPastHours
            && now.DriverSide == PierSide.pierEast && now.AtUtc - before.AtUtc > Unwatched && now.AtUtc - before.AtUtc <= OneNight;

    /// <summary>Whether <paramref name="now"/> has to be stored in place of <paramref name="kept"/>: it says something else, or
    /// the mount drifted half the way to what reads as a move. While nothing happens, and the driver answers for its side each time, that is a write every 2 minutes.</summary>
    public static bool IsOutOfDate(PierSideSeen? kept, PierSideSeen? now) =>
        kept is null || now is null
            ? kept != now
            : (kept.DeviceId, kept.SideBeforeMeridian, kept.DriverSide, kept.Arrived) != (now.DeviceId, now.SideBeforeMeridian, now.DriverSide, now.Arrived)
                || Apart(kept.RaHours, now.RaHours) > MovedHours / 2
                || Apart(kept.HourAngleHours, now.HourAngleHours) > MovedHours / 2
                || Math.Abs(kept.DecDeg - now.DecDeg) > MovedDecDeg / 2;

    private static double Apart(double a, double b) {
        var d = Math.Abs(a - b) % 24.0;
        return Math.Min(d, 24.0 - d);
    }
}
