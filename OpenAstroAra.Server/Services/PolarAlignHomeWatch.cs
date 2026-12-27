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

namespace OpenAstroAra.Server.Services;

/// <summary>
/// Tells a mount that stands still on its way Home from one that moves, by its position readings alone. The proof is the
/// sky: with tracking off, a mount that stands still keeps its Dec while its right ascension rises with the sidereal clock.
/// A reading that repeats itself (a driver that answers from its cache, a mount that tracks) does not do that, nor does one
/// that failed, so neither is proof of anything. Whether the mount reports that it slews plays no part: some report false
/// between the two parts of their Find Home, and a jammed one may report true to the end.
/// </summary>
internal sealed class PolarAlignHomeWatch {

    /// <summary>How long the readings must show no motion. Longer than any pause a Find Home makes on purpose.</summary>
    internal static readonly TimeSpan StallAfter = TimeSpan.FromSeconds(12);

    /// <summary>The readings that must show it.</summary>
    internal const int MinReadings = 4;

    /// <summary>What still counts as standing still, on each axis (degrees). In <see cref="StallAfter"/> the sky turns more
    /// than three times this, so a repeated reading stays outside it, and one up to 3 s old inside. An axis that moves
    /// faster than 5″ a second leaves it.</summary>
    internal const double StillDeg = 0.015;

    private MountReading? _since;
    private int _readings;

    /// <summary>Counts one reading. <paramref name="reading"/> is null when the read failed or the mount says that it is
    /// Home. True once the mount has stood still for <see cref="StallAfter"/>.</summary>
    internal bool Stalled(MountReading? reading) {
        if (reading is null) {
            return false; // no proof either way: what the good readings around it show stands
        }
        if (_since is not { } since || reading.SessionEpoch != since.SessionEpoch || !StoodStill(since, reading)) {
            (_since, _readings) = (reading, 1);
            return false;
        }
        _readings++;
        return _readings >= MinReadings && reading.ReadAtUtc - since.ReadAtUtc >= StallAfter;
    }

    /// <summary>The mount is where it should be: start afresh.</summary>
    internal void Reset() => (_since, _readings) = (null, 0);

    private static bool StoodStill(MountReading from, MountReading to) {
        var skyDeg = (to.ReadAtUtc - from.ReadAtUtc).TotalSeconds * PolarAlignService.SiderealDegPerSecond;
        var raDeg = Math.IEEERemainder(((to.RaHours - from.RaHours) * 15.0) - skyDeg, 360.0);
        return Math.Abs(raDeg) <= StillDeg && Math.Abs(to.DecDegrees - from.DecDegrees) <= StillDeg;
    }
}
