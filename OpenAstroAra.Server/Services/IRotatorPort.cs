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
using System;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Server.Services;

/// <summary>
/// What the daemon's own routines (centering, Verify Position, the frame's record, the guider's calibration) need from the
/// rotator beside the Sequencer's <see cref="IRotatorRole"/> (#1545, ADR 0023 rule 9). <see cref="RotatorService"/>
/// implements it.
/// </summary>
public interface IRotatorPort : IRotatorRole {
    /// <summary>The mechanical angle in degrees, without a call to the device; null when the rotator is not connected, was
    /// not read yet or does not say.</summary>
    double? GetMechanicalAngle();

    /// <summary>Tells the rotator which angle on the sky it stands at. Nothing turns.</summary>
    /// <exception cref="EquipmentRefusedException">The rotator is not connected, turns, does not say whether it turns, or
    /// has no Sync.</exception>
    /// <exception cref="OpenAstroAra.Core.Model.SequenceEntityFailedException">The rotator failed the command. That is no
    /// fault of the rig: a turn is relative and does not need the sync.</exception>
    /// <exception cref="OperationCanceledException"><paramref name="ct"/> was cancelled.</exception>
    Task SyncSkyAsync(float skyAngleDeg, CancellationToken ct);

    /// <summary>Turns the camera by <paramref name="deltaDeg"/> on the sky, for a frame that is as good turned by 180
    /// degrees, and returns when the rotator has come to rest. Without limits in the profile it is just that turn. With
    /// limits it is the shorter of the two that stays in the range.</summary>
    /// <exception cref="EquipmentRefusedException">The rotator is not connected, or does not say at which angle it is.</exception>
    /// <exception cref="OpenAstroAra.Equipment.Equipment.MyRotator.RotatorRangeException">Neither angle is allowed, or the
    /// rotator's angle cannot be read.</exception>
    /// <exception cref="OpenAstroAra.Core.Model.SequenceEntityFailedException">The rotator failed the move or did not come to rest.</exception>
    /// <exception cref="OperationCanceledException"><paramref name="ct"/> was cancelled.</exception>
    Task TurnToFramingAsync(float deltaDeg, CancellationToken ct);
}