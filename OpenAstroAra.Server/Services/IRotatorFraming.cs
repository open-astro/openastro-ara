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

namespace OpenAstroAra.Server.Services;

/// <summary>How the rotator stands, from the last read. <paramref name="MechanicalDeg"/> is null while no rotator is
/// connected and while its angle is not known.</summary>
public readonly record struct RotatorReading(bool Connected, bool IsMoving, double? MechanicalDeg);

/// <summary>What the Server's own code needs of the rotator (ADR 0023 rule 9): how the camera is turned, and to turn it to
/// the frame that is wanted. <see cref="RotatorService"/> implements it.</summary>
public interface IRotatorFraming {
    /// <summary>The current reading, without a call to the device. It never throws, also not after Dispose.</summary>
    RotatorReading GetReading();

    /// <summary>Tells the rotator which angle on the sky it has now. Nothing turns.</summary>
    /// <exception cref="OpenAstroAra.Sequencer.Connections.EquipmentRefusedException">No rotator is connected.</exception>
    /// <exception cref="OpenAstroAra.Core.Model.SequenceEntityFailedException">The rotator did not take the angle.</exception>
    void Sync(float skyAngleDeg);

    /// <summary>Turns the camera by <paramref name="deltaDeg"/> on the sky, for a frame that is as good turned by 180
    /// degrees. Without limits in the profile: by exactly that angle. With limits: the shorter of the two turns that stays
    /// in the range.</summary>
    /// <exception cref="OpenAstroAra.Equipment.Equipment.MyRotator.RotatorRangeException">Neither angle is allowed, or the
    /// rotator's angle cannot be read.</exception>
    /// <exception cref="OpenAstroAra.Sequencer.Connections.EquipmentRefusedException">No rotator is connected, or it does
    /// not say at which angle it is.</exception>
    /// <exception cref="OpenAstroAra.Core.Model.SequenceEntityFailedException">The rotator failed, or did not come to rest.</exception>
    /// <exception cref="OperationCanceledException"><paramref name="ct"/> was cancelled.</exception>
    Task TurnToFramingAsync(float deltaDeg, CancellationToken ct);
}