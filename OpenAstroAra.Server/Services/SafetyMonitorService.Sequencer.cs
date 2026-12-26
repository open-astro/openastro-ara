#region "copyright"

/*
    Copyright (c) 2026 Open Astro and the OpenAstro Ara contributors

    This file is part of OpenAstro Ara (forked from N.I.N.A.).

    This Source Code Form is subject to the terms of the Mozilla Public
    License, v. 2.0. If a copy of the MPL was not distributed with this
    file, You can obtain one at http://mozilla.org/MPL/2.0/.
*/

#endregion "copyright"

using OpenAstroAra.Sequencer.Connections;

namespace OpenAstroAra.Server.Services;

/// <summary>
/// #1545 / ADR 0023 — the real <see cref="SafetyMonitorService"/> also serves the Sequencer's
/// <see cref="ISafetyMonitorRole"/>: one singleton backs both the REST service and the role, so <c>WaitUntilSafe</c>
/// reads the live monitor.
/// </summary>
public sealed partial class SafetyMonitorService : ISafetyMonitorRole {

    /// <summary>
    /// One consistent snapshot from the cache that the lifecycle's refresh maintains (§32.4): no blocking HTTP read on
    /// the sequence thread. Unlike the REST methods it does not throw after Dispose: <c>Live</c> is null then, also after
    /// a failed read or probe, and that reads as not connected.
    /// </summary>
    public SafetyReading GetReading() {
        lock (_gate) {
            if (_lifecycle.Live is null) {
                return SafetyReading.NotConnected;
            }
            return _cachedSafe ? SafetyReading.Safe : SafetyReading.Unsafe;
        }
    }
}
