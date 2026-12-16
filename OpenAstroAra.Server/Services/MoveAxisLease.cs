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
using System.Collections.Generic;
using System.Linq;

namespace OpenAstroAra.Server.Services;

/// <summary>#2067 — one command sent to an axis: its number, and what held on the axis before it (whether the motor may
/// have run, its deadline, and whether the last command was a stop), for a command the mount then refuses.</summary>
public readonly record struct AxisCommand(int Axis, long Number, bool MayHaveRun, (DateTimeOffset Deadline, double Rate)? Held, bool AfterStop);

/// <summary>#1649 — per-axis MoveAxis deadlines for a leased direction-pad press. The client renews
/// while the press lasts; an axis whose deadline passes is handed back once by
/// <see cref="TakeExpired"/> so the telescope service can stop it. A renewal at the rate the axis
/// already moves at only extends the deadline (<see cref="TryRenew"/>): drivers that queue motion
/// reject a MoveAxis repeated every 300 ms ("Motion superseded before dispatch", EQMOD through
/// AlpacaBridge, 2026-11-11).
/// <para>#2067 — every command that goes out to an axis is numbered (<see cref="Begin"/>), so what came of it changes the
/// deadline only while no newer command was sent: an old command that fails late never stops a newer move. A stop the
/// mount did not take stays owed (<see cref="Owe"/>) on an axis Ara started, until a stop is taken or a newer command
/// replaces it. One that gave way to a move the mount then refuses is owed again. A start may reach the mount long after the
/// stops that were sent behind it: when it ends, the axis is stopped again (<see cref="Ended"/>).</para> Thread-safe.</summary>
public sealed class MoveAxisLease {

    public const int MinMs = 250;
    public const int MaxMs = 5000;

    private sealed class AxisState {
        public long Number;   // the last command sent
        public bool MayRun;   // Ara started this axis, and no stop was taken since
        public bool StopSent; // the last command sent is a stop
        public bool Landed;   // a start ended behind a newer move, and no stop was taken since
        public (DateTimeOffset Deadline, double Rate)? Held;
    }

    private readonly object _gate = new();
    private readonly Dictionary<int, AxisState> _axes = [];

    public static int Clamp(int leaseMs) => Math.Clamp(leaseMs, MinMs, MaxMs);

    public bool Any {
        get {
            lock (_gate) {
                return _axes.Values.Any(a => a.Held is not null);
            }
        }
    }

    /// <summary>A command for <paramref name="axis"/> goes out now: it ends the deadline the axis had.
    /// <paramref name="starts"/>: it starts the motor; otherwise it is a stop.</summary>
    public AxisCommand Begin(int axis, bool starts) {
        lock (_gate) {
            var command = NextLocked(axis, StateLocked(axis), moves: starts);
            _axes[axis].MayRun |= starts;
            return command;
        }
    }

    /// <summary>A command for the whole mount goes out now (an AbortSlew; with <paramref name="moves"/> a GoTo, a park or a
    /// Find Home): it ends the deadline of every axis.</summary>
    public IReadOnlyList<AxisCommand> BeginAll(bool moves) {
        lock (_gate) {
            return [.. _axes.Select(a => NextLocked(a.Key, a.Value, moves))];
        }
    }

    /// <summary>A GoTo, a park or a Find Home is about to go out: each axis whose motor may run is due its stop now.</summary>
    public void StopAll() {
        lock (_gate) {
            foreach (var axis in _axes.Values.Where(a => a.MayRun)) {
                axis.Held = (DateTimeOffset.MinValue, double.NaN);
            }
        }
    }

    /// <summary>A start that the mount took, or may have taken, is over: the motor runs. Its deadline (with
    /// <paramref name="leaseMs"/>) runs from now, unless the axis is to be stopped: a stop was sent since, which the mount may
    /// have taken before the start, or <paramref name="stop"/>. True when that stop is due, at once. False, with nothing
    /// changed, when the last command sent is a newer move.</summary>
    public bool Ended(AxisCommand command, double rate, int? leaseMs, DateTimeOffset now, bool stop) {
        lock (_gate) {
            var axis = StateLocked(command.Axis);
            if (axis.Number != command.Number && !axis.StopSent) {
                axis.Landed = true;
                return false;
            }
            axis.MayRun = true;
            if (stop || axis.StopSent) {
                axis.Held = (DateTimeOffset.MinValue, double.NaN);
                return true;
            }
            if (leaseMs is int ms) {
                Renew(command.Axis, rate, ms, now);
            }
            return false;
        }
    }

    /// <summary>The mount took a stop, or a command that replaces the motor move: nothing is owed on its axis.</summary>
    public void Stopped(AxisCommand command) {
        lock (_gate) {
            if (LatestLocked(command) is { } axis) {
                axis.MayRun = axis.Landed = false;
            }
        }
    }

    /// <summary>No newer command was sent to the axis since.</summary>
    public bool IsLatest(AxisCommand command) {
        lock (_gate) {
            return LatestLocked(command) is not null;
        }
    }

    /// <summary>The mount refused a command that would have moved it: the axis goes on as before it. A stop that was on its
    /// way then, or had yet to go out, is due again: what came of it did not count any more. So is one that an older start
    /// landed behind.</summary>
    public void Refused(AxisCommand command) {
        lock (_gate) {
            if (LatestLocked(command) is { } axis) {
                (axis.MayRun, axis.Held, axis.StopSent) = (command.MayHaveRun, command.Held, command.AfterStop);
                if (axis.Landed && axis.StopSent) {
                    (axis.MayRun, axis.Held) = (true, (DateTimeOffset.MinValue, double.NaN));
                }
            }
        }
    }

    /// <summary>A start that has no answer yet, or a stop the mount did not take: the axis may run, so it is stopped at
    /// <paramref name="at"/>. At no rate, so a renewal asks the driver instead of extending a move nobody saw start. False
    /// when a newer command was sent since, or Ara has no motor running there.</summary>
    public bool Owe(AxisCommand command, DateTimeOffset at) {
        lock (_gate) {
            if (LatestLocked(command) is not { MayRun: true } axis) {
                return false;
            }
            axis.Held = (at, double.NaN);
            return true;
        }
    }

    /// <summary>Starts or renews <paramref name="axis"/>'s deadline for a move at <paramref name="rate"/>.</summary>
    public void Renew(int axis, double rate, int leaseMs, DateTimeOffset now) {
        lock (_gate) {
            StateLocked(axis).Held = (now.AddMilliseconds(Clamp(leaseMs)), rate);
        }
    }

    /// <summary>True, with the deadline extended, when <paramref name="axis"/> holds a live lease at
    /// <paramref name="rate"/>: the mount already moves so, and the driver need not be asked again.</summary>
    public bool TryRenew(int axis, double rate, int leaseMs, DateTimeOffset now) {
        lock (_gate) {
            if (StateLocked(axis).Held is not { } held || held.Rate != rate || held.Deadline <= now) {
                return false;
            }
            Renew(axis, rate, leaseMs, now);
            return true;
        }
    }

    /// <summary>Forgets every axis: the mount is let go of, also by a start that is still on its way to it.</summary>
    public void CancelAll() => BeginAll(moves: true);

    /// <summary>The axes whose deadline is at or before <paramref name="now"/>, each with the stop that goes out to it
    /// now; their deadlines end as they are returned.</summary>
    public IReadOnlyList<AxisCommand> TakeExpired(DateTimeOffset now) {
        lock (_gate) {
            return [.. _axes.Where(a => a.Value.Held is { } held && held.Deadline <= now).OrderBy(a => a.Key)
                .Select(a => NextLocked(a.Key, a.Value, moves: false))];
        }
    }

    private AxisState StateLocked(int axis) {
        if (!_axes.TryGetValue(axis, out var state)) {
            _axes[axis] = state = new AxisState();
        }
        return state;
    }

    private static AxisCommand NextLocked(int axis, AxisState state, bool moves) {
        var stopDue = state.StopSent && state.MayRun;
        var command = new AxisCommand(axis, ++state.Number, state.MayRun, state.Held ?? (stopDue ? (DateTimeOffset.MinValue, double.NaN) : null), state.StopSent);
        state.StopSent = !moves;
        state.Held = null;
        return command;
    }

    private AxisState? LatestLocked(AxisCommand command) =>
        StateLocked(command.Axis) is var state && state.Number == command.Number ? state : null;
}
