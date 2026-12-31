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
using System.Diagnostics;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Sequencer.Connections;

/// <summary>
/// The wait of a plan for a device that was lost and may come back (#2437, #2450). The caller looks at its device, and asks
/// here before each further look. One wait can go on over several calls of a step. When its time is over it
/// stays over until the caller ends it. A cancel ends it, so the next one has its full time again.
/// </summary>
public sealed class LostDeviceWait(TimeSpan timeout, TimeSpan poll) {

    /// <summary>The daemon's first four tries to reconnect a lost device are over by then, also when each takes its time.</summary>
    public static readonly TimeSpan DefaultTimeout = TimeSpan.FromMinutes(2);

    /// <summary>As often as a device is read.</summary>
    public static readonly TimeSpan DefaultPoll = TimeSpan.FromSeconds(2);

    private Stopwatch? _waited;

    public LostDeviceWait() : this(DefaultTimeout, DefaultPoll) {
    }

    /// <summary>True after a short while: look at the device again. False: it was away for too long.</summary>
    /// <param name="began">Called once, when the wait begins.</param>
    /// <param name="token">Ends the wait.</param>
    public async Task<bool> LookAgainAsync(Action began, CancellationToken token) {
        if (_waited is null) {
            _waited = Stopwatch.StartNew();
            began();
        }
        if (_waited.Elapsed >= timeout) {
            return false;
        }
        try {
            await Task.Delay(poll, token).ConfigureAwait(false);
        } catch (OperationCanceledException) {
            End();
            throw;
        }
        return true;
    }

    /// <summary>The device did what it was asked for, or the caller gave up: the next wait has its full time.</summary>
    public void End() => _waited = null;
}
