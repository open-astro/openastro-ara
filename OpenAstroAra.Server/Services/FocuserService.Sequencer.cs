#region "copyright"

/*
    Copyright (c) 2026 Open Astro and the OpenAstro Ara contributors

    This file is part of OpenAstro Ara (forked from N.I.N.A.).

    This Source Code Form is subject to the terms of the Mozilla Public
    License, v. 2.0. If a copy of the MPL was not distributed with this
    file, You can obtain one at http://mozilla.org/MPL/2.0/.
*/

#endregion "copyright"

using ASCOM.Alpaca.Clients;
using Microsoft.Extensions.Logging;
using OpenAstroAra.Core.Model;
using OpenAstroAra.Sequencer.Connections;
using OpenAstroAra.Server.Contracts;
using System;
using System.Diagnostics.CodeAnalysis;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Server.Services;

/// <summary>
/// #1545 / ADR 0023 — the real <see cref="FocuserService"/> also serves the Sequencer's <see cref="IFocuserRole"/> and the
/// daemon's own <see cref="IFocuserPort"/>: one singleton backs the REST service and both, so the focuser steps and
/// autofocus drive the live device.
/// </summary>
public sealed partial class FocuserService : IFocuserPort {

    // ADR 0011 rule 5: the focuser commands' timeout values and terminal condition. Hard timeout = wall-clock
    // ceiling for the blocking Move call only (the settle wait adds at most 600 x 100 ms = 60s, so ~6min worst
    // case). A move that outlasts the settle bound fails as a stall. The motion flag is optional: five
    // unreadable IsMoving reads in a row mean the driver has no IsMoving (its Move blocks until done), so the
    // wait ends rather than burning the bound.
    internal static readonly DeviceCommandPolicy MovePolicy = new(Contracts.DeviceType.Focuser,
        HardTimeout: TimeSpan.FromMinutes(5), PollInterval: TimeSpan.FromMilliseconds(100), MaxPolls: 600,
        MotionFlagOptional: true, UnreadableReadsBeforeSettled: 5);

    // Test seam: millisecond timeouts. Production keeps MovePolicy.
    internal DeviceCommandPolicy CommandPolicy { get; init; } = MovePolicy;
    private DeviceCommand? _command;
    private DeviceCommand Command => _command ??= new DeviceCommand(CommandPolicy, _faults, _logger);

    /// <summary>
    /// One consistent snapshot from the §32.4 cache the background loop maintains (no blocking HTTP on the sequence
    /// thread). Unlike the REST methods it does not throw after Dispose: <c>Live</c> is null then.
    /// </summary>
    public FocuserReading GetReading() {
        lock (_gate) {
            return _lifecycle.Live is null
                ? default
                : new FocuserReading(true, _runtime.Temperature is double t && double.IsFinite(t) ? t : null);
        }
    }

    public int? GetPosition() {
        lock (_gate) {
            return _lifecycle.Live is null ? null : KnownLocked(null);
        }
    }

    public bool MayComeBack => _lifecycle.State != EquipmentConnectionState.Disconnected;

    public Task MoveToAsync(int position, CancellationToken ct) => MoveBlockingAsync(position, ct);

    public async Task MoveByAsync(int steps, CancellationToken ct) =>
        await MoveBlockingAsync(CurrentPosition() + steps, ct).ConfigureAwait(false);

    // The move itself was confirmed, so this is neither a refusal nor a new fault: a position that cannot be read has a
    // fault of its own (§42.3).
    public async Task<int> MoveAndReadAsync(int position, CancellationToken ct) =>
        await MoveBlockingAsync(position, ct).ConfigureAwait(false)
            ?? throw new SequenceEntityFailedException("The focuser moved, but it does not say where it is.");

    // Where the focuser stands: as just read, else as last shown. A focuser that only knows steps has no position, and
    // its moves are the steps themselves, so it stands at 0. Null: it does not say. Caller holds the gate.
    private int? KnownLocked(int? read) =>
        read ?? _runtime.Position ?? (_capabilities is { AbsoluteFocuser: false } ? 0 : null);

    // #1541 — drive the focuser to the logical `target`; a reversal of the last move adds the new direction's
    // backlash to the same move (no return leg). The extra steps accumulate in _backlashOffset, so the hardware
    // sits at logical + offset and every reported position subtracts it. Blocking (runs on the pool); the sweep
    // suppresses compensation. Returns _positionChanges as this move left it. `halts` is _halts as it was when the move
    // was asked for: a stop since then keeps it from being sent.
    private int MoveCompensated(IFocuserDevice client, int target, int halts) {
        int lastDirection, offset;
        FocuserCapabilitiesDto? caps;
        lock (_gate) {
            lastDirection = _lastDirection;
            offset = _backlashOffset;
            caps = _capabilities;
        }
        var absolute = caps?.AbsoluteFocuser ?? true;
        int? from = absolute && ReadPosition(client) is int hw ? hw - offset : null;
        var inputs = FocuserBacklash.IsSuppressed || lastDirection == 0 ? null : ReadBacklashInputs();
        var move = FocuserBacklash.Plan(absolute, from, target, lastDirection,
            d => inputs is var (settings, calibration) ? FocuserBacklash.StepsFor(d, settings, calibration) : 0,
            offset, caps?.MinPosition ?? 0, caps?.MaxPosition ?? 0);
        if (halts != Volatile.Read(ref _halts)) {
            LogMoveNotSent(target);
            lock (_gate) {
                return _positionChanges;
            }
        }
        int changes;
        if (move.Extra != 0) {
            lock (_gate) {
                _compensating = true;
                _moveSequence++;
            }
        }
        try {
            client.Move(move.HardwareTarget);
        } catch {
            if (move.Extra != 0) {
                lock (_gate) {
                    _compensating = false;
                    _moveSequence++;
                }
            }
            throw;
        }
        // Move returns once the move is dispatched, so the flag stays up; RefreshCacheOnce drops it when IsMoving reads false.
        lock (_gate) {
            if (move.Extra != 0) {
                _moveSequence++; // dispatched: a read that starts from here on sees the move
            }
            if (absolute) {
                _backlashOffset = move.Offset;
            }
            if (move.Direction != 0) {
                _lastDirection = move.Direction;
            }
            changes = ++_positionChanges;
        }
        if (halts != Volatile.Read(ref _halts)) {
            // The stop came while the call was out, and can have reached the driver before the move.
            try { client.Halt(); } catch (ASCOM.NotImplementedException) { }
        }
        return changes;
    }

    // The hardware position as the user's scale sees it: minus the backlash steps added so far.
    private int? Logical(int? hardware) {
        lock (_gate) {
            return hardware - _backlashOffset;
        }
    }

    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "Best-effort profile read: a store hiccup degrades to an uncompensated move rather than failing it. Log-and-recover boundary.")]
    private (AutofocusSettingsDto Settings, FocusCalibrationDto? Calibration)? ReadBacklashInputs() {
        if (_profiles is null) {
            return null;
        }
        try {
            return (_profiles.GetAutofocusSettings(), _profiles.GetFocusCalibration());
        } catch (Exception ex) {
            LogMoveFailed(ex, 0);
            return null;
        }
    }

    // Base position for a relative move. Prefer a fresh DIRECT device read over the §32.4 cache so
    // the computed absolute target doesn't drift by up to one polling interval (the cache can lag, and
    // a relative move is only meaningful against the focuser's true current position). Falls back to
    // the cache when the read fails, and is refused when there is nothing in it either: from a made-up 0
    // the focuser would run to the wrong end.
    private int CurrentPosition() {
        var client = _lifecycle.Live ?? throw NotConnected();
        var read = Logical(ReadPosition(client));
        lock (_gate) {
            return KnownLocked(read) ?? throw new EquipmentRefusedException(
                EquipmentRefusalCause.NotKnown, "The focuser was not moved: it does not say where it is.");
        }
    }

    private static EquipmentRefusedException NotConnected() =>
        new(EquipmentRefusalCause.NotConnected, "The focuser was not moved: it is not connected.");

    // Where the focuser came to rest; null when it does not say.
    private async Task<int?> MoveBlockingAsync(int target, CancellationToken ct) {
        var client = _lifecycle.Live ?? throw NotConnected();
        ct.ThrowIfCancellationRequested(); // a run that was aborted sends no move more
        var halts = Volatile.Read(ref _halts);
        // Backlash compensation stays in MoveCompensated, inside the call; the module owns the race,
        // the settle poll (direct IsMoving reads, refreshing the §32.4 cache each tick) and the faults.
        var sent = 0;
        await Command.RunAsync(new DeviceCommandRequest($"focuser Move to {target}",
            Call: () => sent = MoveCompensated(client, target, halts),
            IsLive: () => _lifecycle.IsLive(client),
            CurrentDevice: () => _lifecycle.DeviceIfCurrent(client),
            Terminal: () => ReadIsMoving(client) is bool moving ? !moving : null,
            Polled: _lifecycle.Refresh), ct).ConfigureAwait(false);
        var settled = ReportSettled(client, sent);
        _lifecycle.RequestRefresh();
        return settled;
    }

    // A move has come to rest: where the focuser stands, read directly and shown from now on. A refresh cannot do it, as
    // one from before may be under way. After a newer move or a new zero the runtime is no longer this move's to write.
    private int? ReportSettled(IFocuserDevice client, int sent) {
        var settled = Logical(ReadPosition(client));
        lock (_gate) {
            if (sent == _positionChanges && _moveSequence % 2 == 0 && _lifecycle.IsLive(client)) {
                _positionChanges++;
                _compensating = false;
                _runtime = _runtime with { State = "idle", Position = settled ?? _runtime.Position };
            }
            return KnownLocked(settled);
        }
    }

    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "Per-field read boundary: a transient/unsupported IsMoving read throws; report null ('unknown') so the settle-wait keeps polling rather than concluding 'settled', while a genuine disconnect is caught by the connection check in the loop. CA1031's log-and-recover boundary applies.")]
    private static bool? ReadIsMoving(IFocuserDevice client) {
        try {
            return client.IsMoving;
        } catch (Exception) {
            return null;
        }
    }

    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "Per-field read boundary: a transient/unsupported Position read throws; report null so the caller falls back to the cached position rather than faulting. CA1031's log-and-recover boundary applies.")]
    private static int? ReadPosition(IFocuserDevice client) {
        try {
            return client.Position;
        } catch (Exception) {
            return null;
        }
    }
}