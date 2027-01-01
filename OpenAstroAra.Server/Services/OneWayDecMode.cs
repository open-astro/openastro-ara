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

namespace OpenAstroAra.Server.Services;

/// <summary>#2518 — a Dec guide mode that corrects one way only ("north", "south"), and how Ara takes back one that it set.</summary>
internal static class OneWayDecMode {

    internal static bool Is(string? decGuideMode) => GuiderService.DecGuideModeFromGuider(decGuideMode) is "north" or "south";

    /// <summary>A one-way mode that Ara set.</summary>
    internal static bool SetByAra(Phd2SettingsDto phd2) => Is(phd2.DecGuideMode) && phd2.DecGuideModeSetBy == SettingSetBy.Ara;

    /// <summary>Sets a one-way mode that Ara set back to auto, in one step with the look at who set it, so a save by the
    /// person in between stays. Returns the mode that went, or null when nothing changed.</summary>
    /// <param name="alsoUnknown">Also one that nobody knows who set (a profile from before it was kept).</param>
    internal static string? TakeBack(IProfileStore store, bool alsoUnknown = false) {
        string? was = null;
        store.UpdatePhd2Settings(now => {
            if (!SetByAra(now) && !(alsoUnknown && Is(now.DecGuideMode) && now.DecGuideModeSetBy is null)) {
                return null;
            }
            was = now.DecGuideMode;
            return now with { DecGuideMode = "auto", DecGuideModeSetBy = SettingSetBy.Ara };
        });
        return was;
    }
}
