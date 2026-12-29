#region "copyright"

/*
    Copyright (c) 2026 Open Astro and the OpenAstro Ara contributors

    This file is part of OpenAstro Ara (forked from N.I.N.A.).

    This Source Code Form is subject to the terms of the Mozilla Public
    License, v. 2.0. If a copy of the MPL was not distributed with this
    file, You can obtain one at http://mozilla.org/MPL/2.0/.
*/

#endregion "copyright"

using OpenAstroAra.Core.Model;
using OpenAstroAra.Equipment.Model;
using System;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Sequencer.Connections;

/// <summary>
/// How the Sequencer takes a frame that is kept (#1545, ADR 0023). The Server's <c>CameraService</c> implements it beside
/// <see cref="ICameraRole"/>, which holds the camera's own settings.
/// </summary>
public interface IImagingRole {
    /// <summary>Takes one frame and files it under <paramref name="targetName"/>. It waits for another exposure to end, and
    /// returns when the frame is downloaded; the frame is written while the next one is exposed.</summary>
    /// <exception cref="CameraUnavailableException">The camera is not connected, or was lost. A run pauses for the user.</exception>
    /// <exception cref="StoreUnavailableException">There is no disk to keep the frame on. A run pauses for the user.</exception>
    /// <exception cref="CoolerStoppedException">The cooler stopped and did not come back. A run pauses for the user.</exception>
    /// <exception cref="SequenceItemNotReadyException">The sensor is not cold and the plan asked not to wait here
    /// (<see cref="CaptureSequence.WaitsInPlan"/>).</exception>
    /// <exception cref="EquipmentRefusedException">There is no catalog to keep the frame in. Nothing was exposed.</exception>
    /// <exception cref="SequenceEntityFailedException">The capture failed for another reason, such as a full disk.</exception>
    /// <exception cref="OperationCanceledException"><paramref name="token"/> was cancelled.</exception>
    Task CaptureImage(CaptureSequence sequence, CancellationToken token, IProgress<ApplicationStatus>? progress, string targetName = "");

    /// <summary>Waits a short while (about 30 s) when an exposure of this type has to wait until the sensor is cold
    /// again. True when it waited: ask again. False when the exposure can start now.</summary>
    /// <exception cref="CoolerStoppedException">The cooler stopped and did not come back.</exception>
    Task<bool> WaitForColdSensor(string imageType, CancellationToken token, IProgress<ApplicationStatus>? progress);
}