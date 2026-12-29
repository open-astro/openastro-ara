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

/// <summary>What the dome says of its shutter. <see cref="Unknown"/>: it did not say. That is neither open nor closed.
/// <see cref="None"/>: it says that it has no shutter. <see cref="Error"/>: it says that its shutter failed.</summary>
public enum DomeShutter { Unknown, None, Open, Closed, Opening, Closing, Error }

/// <summary>What the dome says now. A null ability was not said yet; the default value is not connected.</summary>
public readonly record struct DomeReading(bool Connected, DomeShutter Shutter = DomeShutter.Unknown, bool? CanSetAzimuth = null, bool? CanFindHome = null);

/// <summary>
/// The Sequencer's one view of the rig's dome (#1545, ADR 0023); the Server's <c>DomeService</c> implements it.
/// A command returns when the dome says that it is done. Each command throws:
/// <see cref="EquipmentRefusedException"/> when the dome is not connected or says that it cannot do it, and nothing was
/// sent; <see cref="OpenAstroAra.Core.Model.SequenceEntityFailedException"/> when the dome failed the command or did not
/// say in time that it is done; <see cref="OperationCanceledException"/> when the token was cancelled.
/// </summary>
public interface IDomeRole {
    /// <summary>The current reading, without a call to the device. It never throws: a plan may still ask while the daemon
    /// stops, and then the dome is not connected.</summary>
    DomeReading GetReading();

    Task OpenShutterAsync(CancellationToken ct);

    /// <summary>Closes the shutter. It is sent also to a dome that says it cannot move one: a try costs nothing, and an
    /// open dome in the rain does.</summary>
    Task CloseShutterAsync(CancellationToken ct);

    /// <summary>Parks the dome. It no longer follows the mount.</summary>
    Task ParkAsync(CancellationToken ct);

    /// <summary>Sends the dome to its home position. It no longer follows the mount.</summary>
    Task FindHomeAsync(CancellationToken ct);

    /// <summary>Turns the dome to an azimuth. It no longer follows the mount.</summary>
    Task SlewToAzimuthAsync(double azimuthDeg, CancellationToken ct);

    /// <summary>Lets the dome follow the mount. It is refused also when the dome's geometry is not set.</summary>
    Task EnableFollowingAsync(CancellationToken ct);

    Task DisableFollowingAsync(CancellationToken ct);
}
