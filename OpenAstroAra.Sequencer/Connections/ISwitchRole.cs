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
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Sequencer.Connections;

/// <summary>What a port can be set to.</summary>
public readonly record struct SwitchPortRange(double Minimum, double Maximum, double StepSize);

/// <summary>
/// The Sequencer's one view of the rig's switches (#1545, ADR 0023); the Server's <c>SwitchService</c> implements it.
/// A step names a port by the Alpaca number of its switch (-1: the first switch, the one with the lowest number) and by
/// its place among the writable ports of that switch, counted from 0. A port can carry power to the gear, so a name
/// that does not lead to exactly one port on a connected switch is refused, never led to another one.
/// </summary>
public interface ISwitchRole {
    /// <summary>What the named port can be set to, from the last read.</summary>
    /// <exception cref="EquipmentRefusedException">The switch or the port is not there, or it is not sure which one is meant.</exception>
    SwitchPortRange GetPortRange(int deviceNumber, short writableIndex);

    /// <summary>Sets the named port, once. Returns when the switch has taken the value.</summary>
    /// <exception cref="EquipmentRefusedException">As <see cref="GetPortRange"/>, or the port may not be set to this value now. Nothing was sent.</exception>
    /// <exception cref="OpenAstroAra.Core.Model.SequenceEntityFailedException">The switch did not take the value, or did not answer.</exception>
    /// <exception cref="OperationCanceledException"><paramref name="ct"/> was cancelled.</exception>
    Task SetPortAsync(int deviceNumber, short writableIndex, double value, CancellationToken ct);
}
