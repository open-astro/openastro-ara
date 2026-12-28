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
using System;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Sequencer.Connections;

/// <summary>What the camera says now; the default value is not connected.</summary>
/// <param name="Connected">A camera is connected.</param>
/// <param name="CanSetTemperature">Whether its cooler takes a temperature; null while the camera has not said so.</param>
/// <param name="ReadoutModes">How many readout modes it lists; null when it has no list, or the list is not read.</param>
/// <param name="HasDewHeater">Its own dew heater is on a connected switch and can be set.</param>
public readonly record struct CameraReading(bool Connected, bool? CanSetTemperature = null, int? ReadoutModes = null, bool HasDewHeater = false);

/// <summary>
/// The Sequencer's one view of the rig's main camera (#1545, ADR 0023); the Server's <c>CameraService</c> implements it.
/// A command that returns was done. One that was not done throws with the reason.
/// </summary>
public interface ICameraRole {
    /// <summary>The current reading, without a call to the device. It never throws: a plan may still ask while the daemon
    /// stops, and then the camera is not connected.</summary>
    CameraReading GetReading();

    /// <summary>Cools the sensor and returns when it is cold. A <paramref name="duration"/> above zero moves the target there
    /// step by step.</summary>
    /// <exception cref="EquipmentRefusedException">The camera is not connected, has no cooler that takes a temperature, or
    /// another cooling step runs. Nothing was sent.</exception>
    /// <exception cref="SequenceEntityFailedException">The cooler could not be started, or the sensor did not get cold.</exception>
    /// <exception cref="OperationCanceledException"><paramref name="ct"/> was cancelled; the sensor is held where it was.</exception>
    Task CoolAsync(double temperatureC, TimeSpan duration, IProgress<ApplicationStatus>? progress, CancellationToken ct);

    /// <summary>Sets the target and switches the cooler on, and does not wait for the sensor.</summary>
    /// <exception cref="EquipmentRefusedException">As <see cref="CoolAsync"/>.</exception>
    /// <exception cref="SequenceEntityFailedException">The cooler could not be started.</exception>
    Task StartCoolingAsync(double temperatureC, CancellationToken ct);

    /// <summary>Warms the sensor over <paramref name="duration"/> and switches the cooler off.</summary>
    /// <exception cref="EquipmentRefusedException">The camera is not connected, has no cooler, or another cooling step runs.
    /// Nothing was sent.</exception>
    /// <exception cref="SequenceEntityFailedException">The camera did not take a write, or was lost.</exception>
    /// <exception cref="OperationCanceledException"><paramref name="ct"/> was cancelled; the cooler stays on.</exception>
    Task WarmAsync(TimeSpan duration, IProgress<ApplicationStatus>? progress, CancellationToken ct);

    /// <summary>Sets the readout mode for every frame from now on. Waits for a running exposure.</summary>
    /// <exception cref="EquipmentRefusedException">The camera is not connected or has no such mode.</exception>
    /// <exception cref="SequenceEntityFailedException">The camera did not take the mode.</exception>
    /// <exception cref="OperationCanceledException"><paramref name="ct"/> was cancelled.</exception>
    Task SetReadoutModeAsync(short mode, CancellationToken ct);

    /// <summary>Switches the camera's own dew heater fully on or off.</summary>
    /// <exception cref="EquipmentRefusedException">The camera is not connected, has no heater, or the heater may not be set now.</exception>
    /// <exception cref="SequenceEntityFailedException">The heater did not take the write.</exception>
    /// <exception cref="OperationCanceledException"><paramref name="ct"/> was cancelled.</exception>
    Task SetDewHeaterAsync(bool onOff, CancellationToken ct);
}