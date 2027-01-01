#region "copyright"

/*
    Copyright (c) 2026 Open Astro and the OpenAstro Ara contributors

    This file is part of OpenAstro Ara (forked from N.I.N.A.).

    This Source Code Form is subject to the terms of the Mozilla Public
    License, v. 2.0. If a copy of the MPL was not distributed with this
    file, You can obtain one at http://mozilla.org/MPL/2.0/.
*/

#endregion "copyright"

using OpenAstroAra.Core.Model.Equipment;
using System;
using System.Collections.Generic;
using System.Linq;

namespace OpenAstroAra.Sequencer.Connections;

/// <summary>#2450 — which filter a plan means: one rule for the wheels and for the profile.</summary>
public static class AskedFilter {

    /// <summary>The filter with the name that the plan gives, else the one in the position that the plan gives, else null. Of two
    /// filters with the name, the one in the plan's position.</summary>
    public static FilterInfo? Find(IReadOnlyList<FilterInfo> filters, FilterInfo asked) {
        ArgumentNullException.ThrowIfNull(filters);
        ArgumentNullException.ThrowIfNull(asked);
        var given = asked.Position < 0 ? null : filters.FirstOrDefault(f => f.Position == asked.Position);
        if (given is not null && IsNamedAs(given, asked)) {
            return given;
        }
        return filters.FirstOrDefault(f => Name(f).Length > 0 && IsNamedAs(f, asked)) ?? given;
    }

    /// <summary><paramref name="found"/> when it is another filter than the plan names, and only the position is the same. Null: it is
    /// the one that was asked for, or the plan gives no name.</summary>
    public static FilterInfo? Other(FilterInfo found, FilterInfo asked) {
        ArgumentNullException.ThrowIfNull(found);
        ArgumentNullException.ThrowIfNull(asked);
        return Name(asked).Length == 0 || IsNamedAs(found, asked) ? null : found;
    }

    private static bool IsNamedAs(FilterInfo filter, FilterInfo asked) => Name(filter) == Name(asked);

    private static string Name(FilterInfo filter) => filter.Name?.Trim() ?? string.Empty;
}
