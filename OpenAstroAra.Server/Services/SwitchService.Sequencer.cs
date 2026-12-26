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
using OpenAstroAra.Sequencer.Connections;
using OpenAstroAra.Server.Contracts;
using System;
using System.Collections.Generic;
using System.Linq;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Server.Services;

/// <summary>
/// Full per-port snapshot cached by the §32.4 refresh. Superset of the REST
/// <see cref="SwitchPortDto"/>: Description exists only here (the DTO carries StepSize as <c>step</c> since #1680).
/// </summary>
internal readonly record struct SwitchPortSnapshot(
    short Id, string Name, string Description, double Value, double Min, double Max,
    double StepSize, bool CanWrite);

/// <summary>The place of one port on the switch, whether or not it could be read. <see cref="CanWrite"/> null: not known;
/// <see cref="Port"/> null: never read.</summary>
internal readonly record struct SwitchPortSlot(bool? CanWrite, SwitchPortSnapshot? Port);

/// <summary>
/// #1545 / ADR 0023 — the real <see cref="SwitchService"/> also serves the Sequencer's <see cref="ISwitchRole"/>: one
/// singleton backs both the REST service and the role, so the <c>SetSwitchValue</c> step drives the live switches.
/// The step's check (<see cref="GetPortRange"/>) and its write (<see cref="SetPortAsync"/>) find the port in the same
/// way, so they give the same reason when it is not there.
/// </summary>
public sealed partial class SwitchService : ISwitchRole {

    // ADR 0011 rule 5: the switch write's timeout values. Wall-clock ceiling for the blocking ASCOM write:
    // switch writes are prompt (a relay/PWM set), so a call that exceeds this is a hung driver, not a slow
    // device. No terminal condition: the write returning is the command done.
    internal static readonly DeviceCommandPolicy WritePolicy = new(Contracts.DeviceType.Switch,
        HardTimeout: TimeSpan.FromMinutes(1), PollInterval: TimeSpan.FromMilliseconds(100), MaxPolls: 600);

    // Test seam: millisecond timeouts. Production keeps WritePolicy.
    internal DeviceCommandPolicy CommandPolicy { get; init; } = WritePolicy;
    private DeviceCommand? _command;
    private DeviceCommand Command => _command ??= new DeviceCommand(CommandPolicy, _faults, _logger);

    public SwitchPortRange GetPortRange(int deviceNumber, short writableIndex) {
        lock (_gate) {
            var (conn, _) = FindSwitchLocked(deviceNumber);
            var port = FindPort(conn, writableIndex);
            return new SwitchPortRange(port.Min, port.Max, port.StepSize);
        }
    }

    public async Task SetPortAsync(int deviceNumber, short writableIndex, double value, CancellationToken ct) {
        ISwitchDevice client;
        string deviceId, name;
        short portId;
        lock (_gate) {
            (var conn, client) = FindSwitchLocked(deviceNumber);
            portId = FindPort(conn, writableIndex).Id;
            (deviceId, name) = (conn.Key, conn.Device.Name);
        }
        // §25.5.6 / #1076 — the sequencer's write goes through the same fan-off interlock as the
        // REST write: a write that would stop the designated fan while the camera cools (or its state
        // is unknown) fails the step with the refusal instead of the fan silently stopping mid-cooling.
        string? refusal;
        try {
            refusal = await FanOffRefusalForSequencerAsync(deviceId, portId, value, ct).ConfigureAwait(false);
        } catch (ObjectDisposedException) {
            throw NotConnected(name); // the daemon began to stop after the port was found
        }
        if (refusal is not null) {
            throw new EquipmentRefusedException(EquipmentRefusalCause.Busy, refusal);
        }
        if (LiveDevice(client) is null) {
            throw NotConnected(name); // it dropped off while the camera was asked, and the interlock then allows everything
        }
        await RunSwitchWriteAsync(client, portId, value, ct).ConfigureAwait(false);
        RefreshCacheOnce();
    }

    // The switch that a step names, among ALL the switches Ara knows and not only the connected ones: when the first
    // switch, or one of two with the same number, drops off, another one would take its name and get its write. The map
    // is keyed by UniqueId, since device numbers repeat across hosts. Caller holds _gate.
    private (SwitchConnection Connection, ISwitchDevice Client) FindSwitchLocked(int deviceNumber) {
        var first = deviceNumber < 0;
        var named = _connections.Values
            .Where(c => first || c.DeviceNumber == deviceNumber)
            .OrderBy(c => c.DeviceNumber).ThenBy(c => c.Key, StringComparer.Ordinal)
            .ToList();
        if (named.Count == 0) {
            throw new EquipmentRefusedException(EquipmentRefusalCause.NotConnected,
                first ? "No switch is connected." : $"Switch number {deviceNumber} is not connected.");
        }
        if (!first && named.Count > 1) {
            throw new EquipmentRefusedException(EquipmentRefusalCause.NotKnown,
                $"More than one switch has the number {deviceNumber}: {string.Join(" and ", named.Select(c => $"'{c.Device.Name}'"))}. "
                + "Ara cannot tell which one this step means. Remove the one that you do not use.");
        }
        var conn = named[0];
        if (conn.State == EquipmentConnectionState.Connected && conn.Client is { } client) {
            return (conn, client);
        }
        throw first && named.Count > 1
            ? new EquipmentRefusedException(EquipmentRefusalCause.NotConnected,
                $"The first switch, '{conn.Device.Name}', is not connected. Connect it, or choose another switch in this step.")
            : NotConnected(conn.Device.Name);
    }

    private static EquipmentRefusedException NotConnected(string name) =>
        new(EquipmentRefusalCause.NotConnected, $"Switch '{name}' is not connected.");

    // The writable ports in the order in which a step counts them, up to the first port that may be writable but was never
    // read (its id is Unread): the place of the ports after it is not sure, because the port list, and so the plan, may
    // have been made without it. The step and the REST port list both take the place from here, so they always agree.
    private static (List<SwitchPortSnapshot> Ports, int? Unread) WritablePorts(IReadOnlyList<SwitchPortSlot> slots) {
        var ports = new List<SwitchPortSnapshot>();
        for (var id = 0; id < slots.Count; id++) {
            if (slots[id].CanWrite == false) {
                continue;
            }
            if (slots[id].Port is not { } port) {
                return (ports, id);
            }
            ports.Add(port);
        }
        return (ports, null);
    }

    // The port that a step names by its place among the writable ones.
    private static SwitchPortSnapshot FindPort(SwitchConnection conn, short writableIndex) {
        var name = conn.Device.Name;
        if (conn.Slots is not { } slots) {
            throw new EquipmentRefusedException(EquipmentRefusalCause.NotKnown, $"Ara has not read the ports of switch '{name}' yet.");
        }
        var (ports, unread) = WritablePorts(slots);
        if (writableIndex >= 0 && writableIndex < ports.Count) {
            return ports[writableIndex];
        }
        if (unread is { } id) {
            throw new EquipmentRefusedException(EquipmentRefusalCause.NotKnown,
                $"Ara cannot read port {id} of switch '{name}', so it is not sure which port this step means.");
        }
        throw new EquipmentRefusedException(EquipmentRefusalCause.NotSupported,
            ports.Count == 0 ? $"Switch '{name}' has no writable port."
            : $"Switch '{name}' has no writable port #{writableIndex}. "
                + (ports.Count == 1 ? "Its only writable port is #0." : $"Its writable ports are #0 to #{ports.Count - 1}."));
    }

    // What one refresh did not read keeps the answer from the refresh before it.
    private static List<SwitchPortSlot> KeepUnread(IReadOnlyList<SwitchPortSlot> read, IReadOnlyList<SwitchPortSlot>? before) =>
        read.Select((slot, id) => before is null || id >= before.Count ? slot
            : new SwitchPortSlot(slot.CanWrite ?? before[id].CanWrite, slot.Port ?? before[id].Port)).ToList();

    // The module owns the race, the faults and the abandoned write. A fault may only be blamed on a live
    // client: the faulted device is resolved from the live CONNECTED connection whose client ran the write
    // (ReferenceEquals scan under the gate); a write whose client was superseded or disposed mid-call stays a
    // log line (the §42.3 probe owns genuine disconnects).
    private Task RunSwitchWriteAsync(ISwitchDevice client, short portId, double value, CancellationToken ct) =>
        Command.RunAsync(new DeviceCommandRequest($"switch write to port {portId}",
            Call: () => WritePort(client, portId, value),
            IsLive: () => LiveDevice(client) is not null,
            CurrentDevice: () => LiveDevice(client),
            // §42.4 — the write succeeded: remember what was commanded so the refresh loop can
            // check the read-back (same recording the REST SetValueAsync path does).
            Dispatched: () => RecordCommandedValue(client, portId, value)), ct);

    private DiscoveredDeviceDto? LiveDevice(ISwitchDevice client) {
        lock (_gate) {
            foreach (var conn in _connections.Values) {
                if (conn.Lifecycle.IsLive(client)) {
                    return conn.Device;
                }
            }
        }
        return null;
    }
}
