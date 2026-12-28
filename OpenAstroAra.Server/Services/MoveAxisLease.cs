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
public readonly record struct AxisCommand(int Axis, long Number, bool MayHaveRun, (DateTimeOffset Deadline, double Rate)? Held, bool AfterStop) {
    /// <summary>A stop that is sent again, as the mount did not take the one before it (<see cref="MoveAxisLease.Owe"/>).</summary>
    public bool IsRepeat => AfterStop && Held is { } held && held.Deadline != DateTimeOffset.MinValue;
}

/// <summary>#1649 — per-axis MoveAxis deadlines for a leased direction-pad press. The client renews
/// while the press lasts; an axis whose deadline passes is handed back once by
/// <see cref="TakeExpired"/> so the telescope service can stop it. A renewal at the rate the axis
/// already moves at only extends the deadline (<see cref="TryRenew"/>): drivers that queue motion
/// reject a MoveAxis repeated every 300 ms ("Motion superseded before dispatch", EQMOD through
/// AlpacaBridge, 2026-11-11).
/// <para>#2067 — every command that goes out to an axis is numbered (<see cref="Begin"/>), so what came of it changes the
/// deadline only while no newer command was sent: an old command that fails late never stops a newer one. A stop the
/// mount did not take stays owed (<see cref="Owe"/>) on an axis Ara started, until a stop is taken or a newer start
/// replaces it. One that gave way to a start the mount then refuses is owed again. A start may reach the mount long after the
/// stops that were sent behind it: when it ends, the axis is stopped again (<see cref="Ended"/>). Only a newer start of the
/// same axis holds these stops back: a GoTo, a park or a Find Home is no command of an axis.</para>
/// <para>The direction pad sends its move again while the arrow is held. Which press an ask belongs to
/// (<see cref="PressBeganAt"/>) is kept beside the commands and apart from them: no stop that Ara sends ends a press, so a held
/// arrow stays refused after it, and an ask that is refused is no command, so it neither replaces nor settles a stop that is
/// owed. A new press is a newer start, and replaces it.</para> One per mount. Thread-safe.</summary>
public sealed class MoveAxisLease {

    public const int MinMs = 250;
    public const int MaxMs = 5000;

    private sealed class AxisState {
        public long Number;   // the last command sent
        public bool MayRun;   // Ara started this axis, and no stop was taken since
        public bool StopSent; // the last command sent is a stop
        public bool Landed;   // a start ended behind a newer start, and no stop was taken since
        public bool Crossed;  // an older stop was taken while the last command, a start, was under way: it may have ended it
        public (DateTimeOffset Deadline, double Rate)? Held;
        public Press? Press;
        public int Unanswered; // asks of the pad that are on their way to the mount
    }

    /// <summary>One press of an arrow: until when an ask still belongs to it, and the stop count it began under; null once Ara
    /// stopped the motor without counting a stop.</summary>
    private sealed record Press(DateTimeOffset Until, long? Stops);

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

    /// <summary>The stop count under which the direction pad's press on <paramref name="axis"/> began. The pad sends the same
    /// move again while the arrow is held, so an ask within a lease of the last one, or of its answer (<see cref="Answered"/>), is
    /// the same press: it keeps the count from its start, whatever stopped the mount meanwhile. Its rate plays no part: two apps may
    /// hold one arrow at different speeds. After <see cref="LetGo"/>, or a lease without an ask, it is a new press, under
    /// <paramref name="stops"/>.
    /// Null: a GoTo, a park, a Find Home or a disconnect stopped the motor of this press (<see cref="StopAll"/>).</summary>
    public long? PressBeganAt(int axis, int leaseMs, DateTimeOffset now, long stops) {
        lock (_gate) {
            var state = StateLocked(axis);
            var same = state.Press is { } press && (press.Until > now || state.Unanswered > 0);
            state.Press = new Press(now.AddMilliseconds(Clamp(leaseMs)), same ? state.Press!.Stops : stops);
            return state.Press.Stops;
        }
    }

    /// <summary>An ask of the pad goes out to the mount: its press lasts at least until the answer, however long that takes.</summary>
    public void Asked(int axis) {
        lock (_gate) {
            StateLocked(axis).Unanswered++;
        }
    }

    /// <summary>The mount answered the pad's ask, or never will: its press lasts for a lease from here, as the lease does.</summary>
    public void Answered(int axis, int leaseMs, DateTimeOffset now) {
        lock (_gate) {
            var state = StateLocked(axis);
            state.Unanswered--;
            var until = now.AddMilliseconds(Clamp(leaseMs));
            if (state.Press is { } press && press.Until < until) {
                state.Press = press with { Until = until };
            }
        }
    }

    /// <summary>The arrow was let go, or the axis got a move without a lease: the next ask is a new press.</summary>
    public void LetGo(int axis) {
        lock (_gate) {
            StateLocked(axis).Press = null;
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

    /// <summary>An AbortSlew goes out now: a stop of every axis, which ends their deadlines.</summary>
    public IReadOnlyList<AxisCommand> BeginAll() {
        lock (_gate) {
            return [.. _axes.Select(a => NextLocked(a.Key, a.Value, moves: false))];
        }
    }

    /// <summary>A GoTo, a park or a Find Home is about to go out: each axis whose motor may run is due its stop now. The move
    /// itself changes nothing here: it ends no motor. An arrow that is held stays stopped: its next ask would start the motor
    /// beside the move.</summary>
    public void StopAll() {
        lock (_gate) {
            foreach (var axis in _axes.Values.Where(a => a.MayRun)) {
                axis.Held = (DateTimeOffset.MinValue, double.NaN);
                axis.Press = axis.Press is { } press ? press with { Stops = null } : null;
            }
        }
    }

    /// <summary>A start that the mount took, or may have taken, is over: the motor runs. Its deadline (with
    /// <paramref name="leaseMs"/>) runs from now, unless the axis is to be stopped: a stop was sent since, which the mount may
    /// have taken before the start, or <paramref name="stop"/>. True when that stop is due, at once. False, with nothing
    /// changed, when the last command sent is a newer start.</summary>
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

    /// <summary>The mount took a stop: nothing is owed on its axis. When a newer start was sent meanwhile, nobody knows which of
    /// the two reached the mount last: the next renewal asks the mount once more (<see cref="TryRenew"/>).</summary>
    public void Stopped(AxisCommand command) {
        lock (_gate) {
            if (LatestLocked(command) is { } axis) {
                axis.MayRun = axis.Landed = false;
            } else {
                StateLocked(command.Axis).Crossed = true;
            }
        }
    }

    /// <summary>No newer command was sent to the axis since.</summary>
    public bool IsLatest(AxisCommand command) {
        lock (_gate) {
            return LatestLocked(command) is not null;
        }
    }

    /// <summary>The stop to send for <paramref name="command"/>, a stop that waited for an AbortSlew to go out first: itself, or
    /// a new one when the mount took no stop since. Null when it took one, or a newer start was sent.</summary>
    public AxisCommand? StopStillDue(AxisCommand command) {
        lock (_gate) {
            return LatestLocked(command) is not null ? command
                : StateLocked(command.Axis) is { StopSent: true, MayRun: true } axis ? NextLocked(command.Axis, axis, moves: false)
                : null;
        }
    }

    /// <summary>The mount refused a start: the axis goes on as before it. A stop that was on its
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
            if (StateLocked(axis) is not { Crossed: false, Held: { } held } || held.Rate != rate || held.Deadline <= now) {
                return false;
            }
            Renew(axis, rate, leaseMs, now);
            return true;
        }
    }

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
        state.Crossed = false;
        state.Held = null;
        return command;
    }

    private AxisState? LatestLocked(AxisCommand command) =>
        StateLocked(command.Axis) is var state && state.Number == command.Number ? state : null;
}
