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

/// <summary>
/// The Sequencer's one view of the rig's rotator (#1545, ADR 0023); the Server's <c>RotatorService</c> implements it.
/// </summary>
public interface IRotatorRole {
    /// <summary>Whether a rotator is connected, without a call to the device. It never throws: a plan may still ask while
    /// the daemon stops, and then the rotator is not connected.</summary>
    bool IsConnected { get; }

    /// <summary>Turns the rotator to a mechanical angle and returns when it has come to rest.</summary>
    /// <exception cref="EquipmentRefusedException">The rotator is not connected. Nothing was sent.</exception>
    /// <exception cref="OpenAstroAra.Equipment.Equipment.MyRotator.RotatorRangeException">The profile's limits do not allow
    /// the angle, or the turn was stopped to keep them.</exception>
    /// <exception cref="OpenAstroAra.Core.Model.SequenceEntityFailedException">The rotator failed the move or did not come to rest.</exception>
    /// <exception cref="OperationCanceledException"><paramref name="ct"/> was cancelled.</exception>
    Task MoveToMechanicalAsync(float angleDeg, CancellationToken ct);
}