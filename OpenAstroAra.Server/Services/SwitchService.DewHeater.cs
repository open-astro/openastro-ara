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
using System.Linq;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Server.Services;

/// <summary>#1545 — a camera's own dew heater as <see cref="CameraService"/> needs it for the plan's Dew Heater step.
/// Alpaca has no heater on a camera: AlpacaBridge lists it as a switch (<see cref="DewHeaterPairing"/>).</summary>
public interface IDewHeaterSwitch {
    /// <summary>True while the heater of this camera is on a connected switch and can be set.</summary>
    bool HasDewHeater(string cameraUniqueId);

    /// <summary>Sets the heater to its highest or its lowest value.</summary>
    /// <exception cref="EquipmentRefusedException">There is no such heater, or it may not be set now.</exception>
    /// <exception cref="OpenAstroAra.Core.Model.SequenceEntityFailedException">The switch did not take the write.</exception>
    Task SetDewHeaterAsync(string cameraUniqueId, bool onOff, CancellationToken ct);
}

public sealed partial class SwitchService : IDewHeaterSwitch {

    public bool HasDewHeater(string cameraUniqueId) => FindDewHeater(cameraUniqueId) is not null;

    public async Task SetDewHeaterAsync(string cameraUniqueId, bool onOff, CancellationToken ct) {
        if (FindDewHeater(cameraUniqueId) is not { } heater) {
            throw DewHeaterPairing.NoHeater();
        }
        var (client, deviceId, port) = heater;
        var value = onOff ? port.Max : port.Min;
        // As every other write of the sequencer: a port that is also the designated cooling fan stays on while the camera cools.
        if (await FanOffRefusalForSequencerAsync(deviceId, (short)port.Id, value, ct).ConfigureAwait(false) is { } refusal) {
            throw new EquipmentRefusedException(EquipmentRefusalCause.Busy, refusal);
        }
        await RunSwitchWriteAsync(client, (short)port.Id, value, ct).ConfigureAwait(false);
        RefreshCacheOnce();
    }

    private (ISwitchDevice Client, string DeviceId, SwitchPortDto Port)? FindDewHeater(string cameraUniqueId) {
        lock (_gate) {
            if (_disposed || DewHeaterPairing.Find(cameraUniqueId, _connections.Values.Select(ProjectDto)) is not var (device, port)
                || !port.CanWrite || port.Max <= port.Min
                || !_connections.TryGetValue(device.DeviceId, out var conn) || conn.Client is not { } client) {
                return null;
            }
            return (client, device.DeviceId, port);
        }
    }
}
