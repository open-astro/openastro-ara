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
using OpenAstroAra.Server.Contracts;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Server.Services;

/// <summary>The dome as the daemon last read it. Null = the dome did not say.</summary>
/// <param name="State">Disconnected also when no dome was ever chosen; Error also when the daemon stops.</param>
public readonly record struct DomeStatus(EquipmentConnectionState State, string Name = "", DomeShutter Shutter = DomeShutter.Unknown,
        bool? CanSetShutter = null, bool? CanSetAzimuth = null, double? AzimuthDeg = null, bool? Slewing = null) {
    public bool Connected => State == EquipmentConnectionState.Connected;
}

/// <summary>
/// What the daemon's own routines (the weather reaction and the dome follower) need from the dome beside the Sequencer's
/// <see cref="IDomeRole"/> (#1545, ADR 0023 rule 9). <see cref="DomeService"/> implements it.
/// </summary>
public interface IDomePort : IDomeRole {
    /// <summary>The last readings, without a call to the device. It never throws.</summary>
    DomeStatus GetStatus();

    /// <summary>Stops the dome and its shutter now; the same stop as <see cref="IDomeService.AbortSlewAsync"/>.</summary>
    /// <exception cref="Contracts.Refusals.RefusalException">The dome is not connected.</exception>
    Task<OperationAcceptedDto> AbortSlewAsync(string? idempotencyKey, CancellationToken ct);
}
