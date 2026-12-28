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

/// <summary>What the focuser says now. <see cref="Temperature"/> (°C) is null when the focuser is not connected or reports
/// none; the default value is not connected.</summary>
public readonly record struct FocuserReading(bool Connected, double? Temperature);

/// <summary>
/// The Sequencer's one view of the rig's focuser (#1545, ADR 0023); the Server's <c>FocuserService</c> implements it.
/// A move returns when the focuser has come to rest. It does not say where: a step that asked for a move does not need it.
/// </summary>
public interface IFocuserRole {
    /// <summary>The current reading, without a call to the device. It never throws: a plan may still ask while the daemon
    /// stops, and then the focuser is not connected.</summary>
    FocuserReading GetReading();

    /// <summary>Moves the focuser to a position.</summary>
    /// <exception cref="EquipmentRefusedException">The focuser is not connected. Nothing was sent.</exception>
    /// <exception cref="OpenAstroAra.Core.Model.SequenceEntityFailedException">The focuser failed the move or did not come to rest.</exception>
    /// <exception cref="OperationCanceledException"><paramref name="ct"/> was cancelled.</exception>
    Task MoveToAsync(int position, CancellationToken ct);

    /// <summary>Moves the focuser by a number of steps, negative for inward.</summary>
    /// <exception cref="EquipmentRefusedException">As <see cref="MoveToAsync"/>, or the focuser does not say where it is.</exception>
    /// <exception cref="OpenAstroAra.Core.Model.SequenceEntityFailedException">As <see cref="MoveToAsync"/>.</exception>
    /// <exception cref="OperationCanceledException"><paramref name="ct"/> was cancelled.</exception>
    Task MoveByAsync(int steps, CancellationToken ct);
}