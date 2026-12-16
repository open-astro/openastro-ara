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

namespace OpenAstroAra.Server.Services;

/// <summary>#1649 — per-axis MoveAxis deadlines for a leased direction-pad press. The client renews
/// while the press lasts; an axis whose deadline passes is handed back once by
/// <see cref="TakeExpired"/> so the telescope service can stop it. A renewal at the rate the axis
/// already moves at only extends the deadline (<see cref="TryRenew"/>): drivers that queue motion
/// reject a MoveAxis repeated every 300 ms ("Motion superseded before dispatch", EQMOD through
/// AlpacaBridge, 2026-11-11). Thread-safe.</summary>
public sealed class MoveAxisLease {

    public const int MinMs = 250;
    public const int MaxMs = 5000;

    private readonly object _gate = new();
    private readonly Dictionary<int, (DateTimeOffset Deadline, double Rate)> _deadlines = [];
    private readonly Dictionary<int, (DateTimeOffset Until, double Rate, long Stops)> _presses = [];

    public static int Clamp(int leaseMs) => Math.Clamp(leaseMs, MinMs, MaxMs);

    public bool Any {
        get {
            lock (_gate) {
                return _deadlines.Count > 0;
            }
        }
    }

    /// <summary>Starts or renews <paramref name="axis"/>'s deadline for a move at <paramref name="rate"/>.</summary>
    public void Renew(int axis, double rate, int leaseMs, DateTimeOffset now) {
        lock (_gate) {
            _deadlines[axis] = (now.AddMilliseconds(Clamp(leaseMs)), rate);
        }
    }

    /// <summary>True, with the deadline extended, when <paramref name="axis"/> holds a live lease at
    /// <paramref name="rate"/>: the mount already moves so, and the driver need not be asked again.</summary>
    public bool TryRenew(int axis, double rate, int leaseMs, DateTimeOffset now) {
        lock (_gate) {
            if (!_deadlines.TryGetValue(axis, out var held) || held.Rate != rate || held.Deadline <= now) {
                return false;
            }
            _deadlines[axis] = (now.AddMilliseconds(Clamp(leaseMs)), rate);
            return true;
        }
    }

    /// <summary>The stop count under which the direction pad's press on <paramref name="axis"/> began. The pad sends the
    /// same move again while the arrow is held, so an ask at the same rate within a lease of the last one is the same press:
    /// it keeps the count from its start, whatever stopped the mount meanwhile. After <see cref="Cancel"/> (the arrow was let
    /// go), another rate or a lease without an ask, it is a new press, under <paramref name="stops"/>.</summary>
    public long PressBeganAt(int axis, double rate, int leaseMs, DateTimeOffset now, long stops) {
        lock (_gate) {
            var began = _presses.TryGetValue(axis, out var press) && press.Rate == rate && press.Until > now ? press.Stops : stops;
            _presses[axis] = (now.AddMilliseconds(Clamp(leaseMs)), rate, began);
            return began;
        }
    }

    public void Cancel(int axis) {
        lock (_gate) {
            _deadlines.Remove(axis);
            _presses.Remove(axis);
        }
    }

    /// <summary>A stop: every deadline ends. The presses are still known, so a held arrow is refused (<see cref="PressBeganAt"/>).</summary>
    public void CancelAll() {
        lock (_gate) {
            _deadlines.Clear();
        }
    }

    /// <summary>The axes whose deadline is at or before <paramref name="now"/>, removed as they are returned.</summary>
    public IReadOnlyList<int> TakeExpired(DateTimeOffset now) {
        lock (_gate) {
            var expired = new List<int>();
            foreach (var (axis, held) in _deadlines) {
                if (held.Deadline <= now) {
                    expired.Add(axis);
                }
            }
            expired.Sort();
            foreach (var axis in expired) {
                _deadlines.Remove(axis);
            }
            return expired;
        }
    }
}
