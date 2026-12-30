#region "copyright"

/*
    Copyright (c) 2026 Open Astro and the OpenAstro Ara contributors

    This file is part of OpenAstro Ara (forked from N.I.N.A.).

    This Source Code Form is subject to the terms of the Mozilla Public
    License, v. 2.0. If a copy of the MPL was not distributed with this
    file, You can obtain one at http://mozilla.org/MPL/2.0/.
*/

#endregion "copyright"

using OpenAstroAra.Equipment.Equipment.MyTelescope;
using System;

namespace OpenAstroAra.Server.Services;

/// <summary>
/// §58.9 Layer 2 — judges the mount's position during one flip slew, one sample at a time. A mount that stands still
/// at a position it reports for <paramref name="stallWindow"/> is stalled.
/// #2436 — a mount can slew and have no position: a Celestron CGX looks for its home switches first (27 to 39 s). That is
/// no stall while the mount says that it slews, and it has its own limit, <paramref name="noPositionLimit"/>. A mount that
/// gives no position and does not say that it slews gets the stall window only: nothing shows that it moves.
/// </summary>
/// <param name="log">Gets one line when the position goes missing and one when it is back.</param>
internal sealed class FlipPositionWatch(TimeSpan stallWindow, TimeSpan noPositionLimit, Action<string> log) {

    // Below this, hours or degrees, a change is a driver's jitter in the last decimals of an unmoving report.
    private const double Jitter = 1e-4;

    private (double Ra, double Dec)? _lastPosition; // null: the next position that is read starts the stall window
    private TimeSpan _aliveAt; // the last sample that showed a slew
    private TimeSpan? _noPositionSince;

    /// <summary>One sample at <paramref name="now"/>, counted from the start of the slew. Returns why the slew must be
    /// stopped, or null when it may go on.</summary>
    public string? Observe(TelescopeInfo mount, TimeSpan now) {
        if (!double.IsFinite(mount.RightAscension) || !double.IsFinite(mount.Declination)) {
            return ObserveNoPosition(mount.Slewing, now);
        }
        if (_noPositionSince is { } since) {
            log($"the mount gives its position again, after {(now - since).TotalSeconds:0}s without one.");
            _noPositionSince = null;
        }
        if (_lastPosition is not { } last
                || Math.Abs(mount.RightAscension - last.Ra) > Jitter || Math.Abs(mount.Declination - last.Dec) > Jitter) {
            _lastPosition = (mount.RightAscension, mount.Declination);
            _aliveAt = now;
            return null;
        }
        return now - _aliveAt >= stallWindow
            ? $"the mount position has not changed for {stallWindow.TotalSeconds:0}s (stalled slew)"
            : null;
    }

    private string? ObserveNoPosition(bool slewing, TimeSpan now) {
        if (_noPositionSince is not { } since) {
            _noPositionSince = since = now;
            log($"the mount gives no position during the flip slew (it says {(slewing ? "that it slews" : "nothing of a slew")}).");
        }
        _lastPosition = null;
        if (!slewing) {
            return now - _aliveAt >= stallWindow
                ? $"the mount gives no position and has not said for {stallWindow.TotalSeconds:0}s that it slews"
                : null;
        }
        _aliveAt = now;
        return now - since >= noPositionLimit
            ? $"the mount has given no position for {noPositionLimit.TotalSeconds:0}s"
            : null;
    }
}