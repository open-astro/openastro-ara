#region "copyright"

/*
    Copyright (c) 2026 Open Astro and the OpenAstro Ara contributors

    This file is part of OpenAstro Ara (forked from N.I.N.A.).

    This Source Code Form is subject to the terms of the Mozilla Public
    License, v. 2.0. If a copy of the MPL was not distributed with this
    file, You can obtain one at http://mozilla.org/MPL/2.0/.
*/

#endregion "copyright"

using Microsoft.Extensions.Logging;
using Microsoft.Extensions.Logging.Abstractions;
using OpenAstroAra.Server.Contracts;
using OpenAstroAra.Server.Contracts.WsEvents;
using System;
using System.Collections.Generic;
using System.Diagnostics.CodeAnalysis;
using System.Text.Json;
using System.Text.Json.Nodes;

namespace OpenAstroAra.Server.Services;

/// <summary>The in-proc sink device services publish detected §42.2 faults into. Detection-side
/// fire-and-forget: publishing must never block, throw into, or slow a device path.</summary>
public interface IEquipmentFaultSink {
    void Publish(EquipmentFaultEvent fault);

    /// <summary>The device's own reads came back after a standing fault it published (a
    /// <c>degraded</c> episode ended on its own, or the guider's own recovery succeeded and the reaction
    /// service resumes the runs it paused): resolve the §42.5 row and broadcast the same
    /// <c>equipment.fault_action_taken { action: "recovered" }</c> the reaction ladder sends, so the
    /// chip clears either way. Default no-op keeps test fakes compiling.</summary>
    void Recovered(EquipmentFaultEvent fault) { }

    /// <summary>#1901 — a lost device is connected again, or the person let it go or took another: a loss that is held
    /// back while the host goes down (<see cref="HostGoingDown"/>) must not be published later. Says nothing to anyone.</summary>
    void LossIsOver(DeviceType type, string? deviceId) { }
}

/// <summary>
/// §42.2 — the one place detected equipment faults converge. On every publish it logs the fault,
/// persists it to the §42.5 fault log (fire-and-forget — the store must never slow a device
/// path), and broadcasts the <c>equipment.fault</c> WS event (the EquipmentEventPublisher
/// pattern: JsonObject → AOT-safe element, best-effort, never propagates); the §42.3 reaction
/// service subscribes via <see cref="Subscribe"/> and stamps its outcome onto the same
/// fault-log row as the episode progresses.
/// </summary>
public sealed partial class EquipmentFaultHub : IEquipmentFaultSink {

    private readonly IWsBroadcaster _broadcaster;
    private readonly ILogger<EquipmentFaultHub> _logger;
    private readonly IFaultLogService? _faultLog;
    private readonly HostGoingDown? _goingDown;
    // Faults published while the host goes down: nobody hears of them unless that is called off. Its own lock.
    private readonly List<EquipmentFaultEvent> _held = [];

    public EquipmentFaultHub(IWsBroadcaster broadcaster, ILogger<EquipmentFaultHub>? logger = null,
            IFaultLogService? faultLog = null, HostGoingDown? goingDown = null) {
        _broadcaster = broadcaster ?? throw new ArgumentNullException(nameof(broadcaster));
        _logger = logger ?? NullLogger<EquipmentFaultHub>.Instance;
        _faultLog = faultLog;
        _goingDown = goingDown;
        if (goingDown is not null) {
            goingDown.CalledOff += (_, _) => PublishHeld();
        }
    }

    public void LossIsOver(DeviceType type, string? deviceId) {
        lock (_held) {
            // One device of each type, but for switches: another mount is the end of the lost one too.
            _held.RemoveAll(f => f.Kind == EquipmentFaultKind.Disconnected && f.DeviceType.Canonical() == type.Canonical()
                && (type != DeviceType.Switch || f.DeviceId == deviceId));
        }
    }

    private bool HoldWhileGoingDown(EquipmentFaultEvent fault) {
        lock (_held) {
            if (_goingDown?.IsGoingDown != true) {
                return false;
            }
            _held.Add(fault);
            return true;
        }
    }

    // The host stays up after all: a device lost meanwhile is a fault like any other.
    private void PublishHeld() {
        EquipmentFaultEvent[] held;
        lock (_held) {
            held = [.. _held];
            _held.Clear();
        }
        foreach (var fault in held) {
            Publish(fault);
        }
    }

    // Invoked synchronously on each publish, AFTER the log line (so the reaction slice can never
    // suppress the record of a fault). Subscribers must hand off promptly — the publisher may be
    // a device service's refresh tick. Copy-on-write array: subscriptions happen at startup
    // (the reaction service), publishes for a daemon lifetime.
    private Action<EquipmentFaultEvent>[] _subscribers = [];
    private Action<EquipmentFaultEvent>[] _recoveredSubscribers = [];
    private readonly object _subscribeGate = new();

    /// <summary>Register a consumer of <see cref="Recovered"/> (the §42.3 reaction service, which ends
    /// the guider episode and resumes the runs it paused). Same lifetime as <see cref="Subscribe"/>.</summary>
    public void SubscribeRecovered(Action<EquipmentFaultEvent> consumer) {
        ArgumentNullException.ThrowIfNull(consumer);
        lock (_subscribeGate) {
            var next = new Action<EquipmentFaultEvent>[_recoveredSubscribers.Length + 1];
            _recoveredSubscribers.CopyTo(next, 0);
            next[^1] = consumer;
            _recoveredSubscribers = next;
        }
    }

    /// <summary>Register a fault consumer (the §42.3 reaction service). No unsubscribe — the
    /// hub and its consumers are daemon-lifetime singletons.</summary>
    public void Subscribe(Action<EquipmentFaultEvent> consumer) {
        ArgumentNullException.ThrowIfNull(consumer);
        lock (_subscribeGate) {
            var next = new Action<EquipmentFaultEvent>[_subscribers.Length + 1];
            _subscribers.CopyTo(next, 0);
            next[^1] = consumer;
            _subscribers = next;
        }
    }

    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "Fault publication is a detection-side, best-effort path invoked from device refresh ticks and op sites; serialization/channel/subscriber faults must be logged and dropped, never propagated back into a device path. CA1031's log-and-recover boundary applies.")]
    public void Publish(EquipmentFaultEvent fault) {
        ArgumentNullException.ThrowIfNull(fault);
        if (HoldWhileGoingDown(fault)) {
            return;
        }
        LogFault(fault.DeviceType, fault.Kind, fault.DeviceName ?? fault.DeviceId ?? "?", fault.Details ?? "");
        if (_faultLog is not null) {
            _ = PersistQuietlyAsync(fault);
        }
        try {
            var payload = new JsonObject {
                ["device_type"] = fault.DeviceType.ToString().ToLowerInvariant(),
                ["device_id"] = fault.DeviceId,
                ["device_name"] = fault.DeviceName,
                ["kind"] = WireToken(fault.Kind),
                ["details"] = fault.Details,
                ["detected_utc"] = fault.DetectedUtc.UtcDateTime.ToString("O", System.Globalization.CultureInfo.InvariantCulture),
            };
            using var doc = JsonDocument.Parse(payload.ToJsonString());
            var element = doc.RootElement.Clone();
            _ = _broadcaster.PublishAsync(WsEventCatalog.EquipmentFault, element, System.Threading.CancellationToken.None);
        } catch (Exception ex) {
            LogPublishFailed(ex);
        }
        foreach (var subscriber in _subscribers) {
            try {
                subscriber(fault);
            } catch (Exception ex) {
                LogSubscriberFailed(ex);
            }
        }
    }

    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "§42.5 persistence is best-effort off a device path: a store fault is logged and dropped, never propagated — and the task is fire-and-forget, so the catch also keeps it from dying unobserved. CA1031's log-and-recover boundary applies.")]
    private async System.Threading.Tasks.Task PersistQuietlyAsync(EquipmentFaultEvent fault) {
        try {
            await _faultLog!.RecordFaultAsync(fault, System.Threading.CancellationToken.None).ConfigureAwait(false);
        } catch (Exception ex) {
            LogPersistFailed(ex);
        }
    }

    /// <summary>The §42.2 snake_case wire token for a fault kind.</summary>
    public static string WireToken(EquipmentFaultKind kind) => kind switch {
        EquipmentFaultKind.Disconnected => "disconnected",
        EquipmentFaultKind.TrackingLost => "tracking_lost",
        EquipmentFaultKind.StallTimeout => "stall_timeout",
        EquipmentFaultKind.ValueMismatch => "value_mismatch",
        EquipmentFaultKind.CoolingDrift => "cooling_drift",
        EquipmentFaultKind.Degraded => "degraded",
        _ => "op_error",
    };

    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "Recovery publication is the same best-effort detection-side path as Publish: a serialization or channel fault is logged and dropped, never propagated into a device refresh tick. CA1031's log-and-recover boundary applies.")]
    public void Recovered(EquipmentFaultEvent fault) {
        ArgumentNullException.ThrowIfNull(fault);
        lock (_held) {
            if (_held.Remove(fault)) {
                return; // nobody heard of it
            }
        }
        LogRecovered(fault.DeviceType, fault.Kind, fault.DeviceName ?? fault.DeviceId ?? "?");
        if (_faultLog is not null) {
            _ = ResolveQuietlyAsync(fault);
        }
        try {
            var payload = new JsonObject {
                ["device_type"] = fault.DeviceType.ToString().ToLowerInvariant(),
                ["device_id"] = fault.DeviceId,
                ["device_name"] = fault.DeviceName,
                ["kind"] = WireToken(fault.Kind),
                ["action"] = "recovered",
                ["source"] = "device_reads",
            };
            using var doc = JsonDocument.Parse(payload.ToJsonString());
            var element = doc.RootElement.Clone();
            _ = _broadcaster.PublishAsync(WsEventCatalog.EquipmentFaultActionTaken, element, System.Threading.CancellationToken.None);
        } catch (Exception ex) {
            LogPublishFailed(ex);
        }
        foreach (var subscriber in _recoveredSubscribers) {
            try {
                subscriber(fault);
            } catch (Exception ex) {
                LogSubscriberFailed(ex);
            }
        }
    }

    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "§42.5 resolution is best-effort off a device path: a store fault is logged and dropped; the task is fire-and-forget so the catch also keeps it from dying unobserved. CA1031's log-and-recover boundary applies.")]
    private async System.Threading.Tasks.Task ResolveQuietlyAsync(EquipmentFaultEvent fault) {
        try {
            await _faultLog!.ResolveAsync(fault, DateTimeOffset.UtcNow, System.Threading.CancellationToken.None).ConfigureAwait(false);
        } catch (Exception ex) {
            LogResolveFailed(ex);
        }
    }

    [LoggerMessage(Level = LogLevel.Warning, Message = "Equipment fault hub: failed to resolve the §42.5 fault-log row on recovery — the recovery is still logged/broadcast")]
    private partial void LogResolveFailed(Exception ex);

    [LoggerMessage(Level = LogLevel.Information, Message = "Equipment recovered: {DeviceType} {Kind} on '{Device}' — the device's reads are back")]
    private partial void LogRecovered(DeviceType deviceType, EquipmentFaultKind kind, string device);

    [LoggerMessage(Level = LogLevel.Warning, Message = "Equipment fault: {DeviceType} {Kind} on '{Device}' — {Details}")]
    private partial void LogFault(DeviceType deviceType, EquipmentFaultKind kind, string device, string details);

    [LoggerMessage(Level = LogLevel.Warning, Message = "Equipment fault hub: failed to broadcast the equipment.fault WS event")]
    private partial void LogPublishFailed(Exception ex);

    [LoggerMessage(Level = LogLevel.Error, Message = "Equipment fault hub: a fault subscriber threw — the fault is still logged/broadcast")]
    private partial void LogSubscriberFailed(Exception ex);

    [LoggerMessage(Level = LogLevel.Warning, Message = "Equipment fault hub: failed to persist the fault to the §42.5 fault log — it is still logged/broadcast")]
    private partial void LogPersistFailed(Exception ex);
}
