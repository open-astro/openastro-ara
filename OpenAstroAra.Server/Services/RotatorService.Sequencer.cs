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
using OpenAstroAra.Core.Model;
using OpenAstroAra.Equipment.Interfaces;
using OpenAstroAra.Sequencer.Connections;
using OpenAstroAra.Server.Contracts;
using System;
using System.Diagnostics.CodeAnalysis;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Server.Services;

/// <summary>
/// #1545 / ADR 0023 — the real <see cref="RotatorService"/> also serves the Sequencer's <see cref="IRotatorRole"/> and the
/// Server's own <see cref="IRotatorFraming"/>: one singleton backs the REST service and both, so a plan and a framing turn
/// the live rotator. The framing's turn is in the limits file.
/// </summary>
public sealed partial class RotatorService : IRotatorRole {

    // ADR 0011 rule 5: the move's timeout values and terminal condition. Hard timeout = wall-clock
    // ceiling for the blocking MoveAbsolute/MoveMechanical CALL only (settle adds at most ~60s). IsMoving
    // is optional: 5 unreadable polls in a row mean the driver has none and its Move blocked until done.
    internal static readonly DeviceCommandPolicy MovePolicy = new(Contracts.DeviceType.Rotator,
        HardTimeout: TimeSpan.FromMinutes(5), PollInterval: TimeSpan.FromMilliseconds(100), MaxPolls: 600,
        MotionFlagOptional: true, UnreadableReadsBeforeSettled: 5);

    // Test seam: millisecond timeouts. Production keeps MovePolicy.
    internal DeviceCommandPolicy CommandPolicy { get; init; } = MovePolicy;
    private DeviceCommand? _command;
    private DeviceCommand Command => _command ??= new DeviceCommand(CommandPolicy, _faults, _logger);

    /// <inheritdoc/>
    public bool IsConnected => _lifecycle.Live is not null;

    // From the §32.4 cache, no blocking HTTP. Live is null after Dispose: "not connected" then, not a throw.
    /// <inheritdoc/>
    public RotatorReading GetReading() {
        lock (_gate) {
            return _lifecycle.Live is null
                ? default
                : new RotatorReading(Connected: true, IsMoving: _runtime.State == "moving",
                    MechanicalDeg: _runtime.MechanicalAngleDeg is double angle && double.IsFinite(angle) ? angle : null);
        }
    }

    /// <inheritdoc/>
    public Task MoveToMechanicalAsync(float angleDeg, CancellationToken ct) =>
        LimitedRotator() is { } limited
            ? MoveWithinLimitsAsync(limited.Client, limited.Range, angleDeg, AskedAngle.Mechanical, ct)
            : MoveBlockingAsync(NormalizeAngle(angleDeg), useMechanical: true, ct);

    // A sync that fails is thrown and is no fault: nothing turned, and the caller knows whether it can go on without.
    /// <inheritdoc/>
    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "A driver's Sync can throw arbitrary driver/HTTP exceptions; every one becomes the failure this member declares.")]
    public void Sync(float skyAngleDeg) {
        var client = _lifecycle.Live ?? throw NotConnected("synced");
        try {
            client.Sync(NormalizeAngle(skyAngleDeg));
        } catch (Exception ex) {
            throw new SequenceEntityFailedException($"The rotator did not take the angle on the sky: {ex.Message}", ex);
        }
        ResetDriftIfLive(client); // sync redefines the sky-angle frame — the old expectation is stale
        _lifecycle.RequestRefresh();
    }

    // Base sky angle for a relative move — prefer a fresh DIRECT device read over the §32.4 cache so
    // the computed absolute target doesn't drift by a polling interval. Falls back to the cache, and is
    // refused when there is nothing in it either: from a made-up 0 the frame would be turned wrongly.
    // NOTE: this single read runs synchronously on the caller's thread (before the move is offloaded);
    // a slow-but-not-failing HTTP call could briefly block it, bounded by the Alpaca client's socket
    // timeout. Alpaca reads are normally sub-ms and any exception falls back to the cache, so this is
    // an accepted tradeoff (parity with the focuser-mediator temperature read).
    private float CurrentSkyAngle() {
        var client = _lifecycle.Live ?? throw NotConnected("turned");
        if (ReadAngle(client, useMechanical: false) is float a) {
            return a;
        }
        lock (_gate) {
            return (float)(_runtime.SkyAngleDeg ?? throw new EquipmentRefusedException(
                EquipmentRefusalCause.NotKnown, "The rotator was not turned: it does not say at which angle it is."));
        }
    }

    private static EquipmentRefusedException NotConnected(string what) =>
        new(EquipmentRefusalCause.NotConnected, $"The rotator was not {what}: it is not connected.");

    private async Task MoveBlockingAsync(float target, bool useMechanical, CancellationToken ct) {
        var client = _lifecycle.Live ?? throw NotConnected("turned");
        try {
            var what = $"rotator move to {target}°";
            await Command.RunAsync(new DeviceCommandRequest(what,
                Call: () => { if (useMechanical) { client.MoveMechanical(target); } else { client.MoveAbsolute(target); } },
                IsLive: () => _lifecycle.IsLive(client),
                CurrentDevice: () => _lifecycle.DeviceIfCurrent(client),
                Terminal: () => ReadIsMoving(client) is bool moving ? !moving : null,
                // §42.2 item 4 — the move dispatched: arm the drift watch on the commanded target so a
                // rotator that settles off-target (or slips later) is caught by the refresh tick.
                Dispatched: () => RecordMoveIfLive(client, target, useMechanical),
                Polled: _lifecycle.Refresh), ct).ConfigureAwait(false);
        } catch (Exception) {
            // On every failure path the drift watch forgets the expectation: the module already
            // classified and published the fault, and where the rotator sits after a cancelled/failed/
            // stalled move is unknown — a lingering record would double-report it ~16s later.
            ResetDriftIfLive(client);
            throw;
        }
        ReportSettled(client);
    }

    // A move has come to rest: where the rotator stands, read directly and shown from now on. A refresh cannot do it, as
    // one from before may be under way. After a newer move the runtime is no longer this move's to write. An angle that
    // cannot be read is unknown until the next refresh, as the one from before the move is wrong now.
    private void ReportSettled(IRotatorDevice client) {
        int changes;
        lock (_gate) {
            changes = _moveChanges;
        }
        var settled = ReadRuntime(client, out _);
        lock (_gate) {
            if (changes == _moveChanges && _lifecycle.IsLive(client)) {
                _moveChanges++;
                _runtime = settled;
            }
        }
        _lifecycle.RequestRefresh(); // the drift watch looks at refreshes only
    }

    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "Per-field read boundary: a transient/unsupported IsMoving read throws; report null ('unknown') so the settle-wait keeps polling rather than concluding 'settled', while a genuine disconnect is caught by the connection check in the loop. CA1031's log-and-recover boundary applies.")]
    private static bool? ReadIsMoving(IRotatorDevice client) {
        try {
            return client.IsMoving;
        } catch (Exception) {
            return null;
        }
    }

    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "Per-field read boundary: a transient/unsupported angle read throws; report null so the caller falls back to the cached angle rather than faulting. CA1031's log-and-recover boundary applies.")]
    private static float? ReadAngle(IRotatorDevice client, bool useMechanical) {
        try {
            return useMechanical ? client.MechanicalPosition : client.Position;
        } catch (Exception) {
            return null;
        }
    }

    // §42.4 — the drift watch's fault publish (a move's own faults go through the command module).
    // A fault may only be blamed on the LIVE client: the liveness check and the device snapshot share
    // one critical section, so a superseded client's drift stays a log line.
    private void PublishOpFault(IRotatorDevice client, EquipmentFaultKind kind, string details) {
        if (_faults is null || _lifecycle.DeviceIfCurrent(client) is not { } device) {
            return;
        }
        _faults.Publish(new EquipmentFaultEvent(Contracts.DeviceType.Rotator, device.UniqueId, device.Name,
            kind, details, DateTimeOffset.UtcNow));
    }

    // Normalize any angle into [0, 360).
    private static float NormalizeAngle(float angle) {
        var a = angle % 360f;
        return a < 0 ? a + 360f : a;
    }
}