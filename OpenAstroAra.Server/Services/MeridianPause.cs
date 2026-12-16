#region "copyright"

/*
    Copyright (c) 2026 Open Astro and the OpenAstro Ara contributors

    This file is part of OpenAstro Ara (forked from N.I.N.A.).

    This Source Code Form is subject to the terms of the Mozilla Public
    License, v. 2.0. If a copy of the MPL was not distributed with this
    file, You can obtain one at http://mozilla.org/MPL/2.0/.
*/

#endregion "copyright"

using System.Collections.Generic;
using System.Linq;

namespace OpenAstroAra.Server.Services;

/// <summary>
/// #1589 — the "Stop before meridian" choices (<c>meridian_pause_min</c>, NINA's
/// <c>PauseTimeBeforeMeridian</c>). Ara stops tracking this long before the meridian so the flip
/// runs before the mount can stop on its own. 0 (no early stop) is gone on purpose, unlike NINA:
/// a flip that always works beats a few more minutes of imaging. One rule for the stored-profile
/// heal and the PUT check, so a value the heal leaves is always one the PUT accepts.
/// </summary>
public static class MeridianPause {
    /// <summary>The allowed minutes, smallest first.</summary>
    public static readonly IReadOnlyList<int> Choices = [5, 10, 15, 20, 30];

    /// <summary>True when <paramref name="minutes"/> is one of <see cref="Choices"/>.</summary>
    public static bool IsAllowed(int minutes) => Choices.Contains(minutes);

    /// <summary>The choice a stored value reads as: the smallest choice at or above it (so below 5 is 5,
    /// 7 is 10, 25 is 30), and 30 for anything above 30.</summary>
    public static int Snap(int minutes) {
        foreach (var choice in Choices) {
            if (minutes <= choice) {
                return choice;
            }
        }
        return Choices[^1];
    }
}
