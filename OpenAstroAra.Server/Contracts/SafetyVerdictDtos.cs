#region "copyright"

/*
    Copyright (c) 2026 - present Open Astro contributors

    This Source Code Form is subject to the terms of the Mozilla Public
    License, v. 2.0. If a copy of the MPL was not distributed with this
    file, You can obtain one at http://mozilla.org/MPL/2.0/.
*/

#endregion "copyright"

using System;
using System.Collections.Generic;

namespace OpenAstroAra.Server.Contracts;

/// <summary>What the safety monitor and the weather limits say together.</summary>
public enum SafetyVerdictState {
    /// <summary>A source that watches gives no reading. It ends no alarm.</summary>
    Unknown,
    Safe,
    Unsafe,
    /// <summary>No safety monitor and no weather limits watch the sky.</summary>
    NotWatched,
}

/// <summary>#2467 — the verdict of the last safety poll. <paramref name="Reasons"/> belong to "unsafe", and to an
/// "unknown" that a sensor of the weather station causes. <paramref name="Since"/> belongs to "unsafe": it is the
/// same in the <c>safety.unsafe</c> event and names this spell of unsafe conditions.</summary>
public sealed record SafetyVerdictDto(
    SafetyVerdictState State,
    IReadOnlyList<string> Reasons,
    DateTimeOffset? Since);
