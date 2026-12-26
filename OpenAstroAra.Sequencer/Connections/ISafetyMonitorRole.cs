#region "copyright"

/*
    Copyright (c) 2026 Open Astro and the OpenAstro Ara contributors

    This file is part of OpenAstro Ara (forked from N.I.N.A.).

    This Source Code Form is subject to the terms of the Mozilla Public
    License, v. 2.0. If a copy of the MPL was not distributed with this
    file, You can obtain one at http://mozilla.org/MPL/2.0/.
*/

#endregion "copyright"

namespace OpenAstroAra.Sequencer.Connections;

/// <summary>What the safety monitor says now. A safe verdict exists only with a connected monitor, so no caller has to
/// ask for the connection first; the default value is not safe.</summary>
public enum SafetyReading {
    /// <summary>There is no monitor to ask: none is selected or connected, or its last read failed.</summary>
    NotConnected,

    /// <summary>The monitor is connected, and it says unsafe or was not read yet.</summary>
    Unsafe,

    /// <summary>The monitor is connected and its last read said safe.</summary>
    Safe,
}

/// <summary>
/// The Sequencer's one view of the rig's safety monitor (#1545, ADR 0023); the Server's <c>SafetyMonitorService</c>
/// implements it. The steps that protect the gear go on only with <see cref="SafetyReading.Safe"/>.
/// </summary>
public interface ISafetyMonitorRole {
    /// <summary>The current reading, without a call to the device. It never throws: a plan may still ask while the daemon
    /// stops, and then the answer is <see cref="SafetyReading.NotConnected"/>.</summary>
    SafetyReading GetReading();
}
