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
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Server.Services;

/// <summary>
/// #1901 — this computer is going down (or the daemon alone is stopping), so a device that stops answering is
/// expected: systemd stops the bridge and the guider beside the daemon. While it lasts nothing reacts to a lost
/// device: no guider restart, no reconnect ladder, no park or abort, no alert.
///
/// <para>True from the moment End Night commits to the power off or the restart (<see cref="Commit"/>), and from
/// the moment the host's application stopping fires, which is never taken back. A commit is over when the power
/// step fails (<see cref="CallOff"/>), or by itself after <see cref="Limit"/>: systemd stops the daemon within
/// seconds, so a daemon still alive then is on a computer that stayed on.</para>
/// </summary>
public sealed class HostGoingDown : IDisposable {

    internal static readonly TimeSpan Limit = TimeSpan.FromMinutes(1);

    private static readonly Task Never = new TaskCompletionSource().Task;

    private readonly CancellationToken _stopping;
    private readonly TimeProvider _time;
    private readonly object _gate = new();
    private TaskCompletionSource? _committed; // completes when the commit is over; null while there is none
    private ITimer? _limit;
    private int _waiting;

    public HostGoingDown(TimeProvider? time = null, CancellationToken applicationStopping = default) {
        _stopping = applicationStopping;
        _time = time ?? TimeProvider.System;
    }

    /// <summary>A commit is over and the daemon lives on. Raised outside this module's lock.</summary>
    public event EventHandler? CalledOff;

    public bool IsGoingDown {
        get {
            if (_stopping.IsCancellationRequested) {
                return true;
            }
            lock (_gate) {
                return _committed is not null;
            }
        }
    }

    /// <summary>How many waits stand still now, for tests.</summary>
    internal int Waiting => Volatile.Read(ref _waiting);

    public void Commit() {
        lock (_gate) {
            _committed ??= new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
            _limit?.Dispose();
            _limit = _time.CreateTimer(_ => CallOff(), null, Limit, Timeout.InfiniteTimeSpan);
        }
    }

    public void CallOff() {
        TaskCompletionSource? over;
        lock (_gate) {
            over = _committed;
            _committed = null;
            _limit?.Dispose();
            _limit = null;
        }
        if (over is null) {
            return;
        }
        over.TrySetResult();
        CalledOff?.Invoke(this, EventArgs.Empty);
    }

    /// <summary>Returns at once while the host stays up, else when the commit is called off. A stopping daemon
    /// never gets past it: the wait ends with <paramref name="ct"/>.</summary>
    public async Task WaitWhileGoingDownAsync(CancellationToken ct) {
        while (IsGoingDown) {
            Task over;
            lock (_gate) {
                over = _stopping.IsCancellationRequested ? Never : _committed?.Task ?? Task.CompletedTask;
            }
            Interlocked.Increment(ref _waiting);
            try {
                await over.WaitAsync(ct).ConfigureAwait(false);
            } finally {
                Interlocked.Decrement(ref _waiting);
            }
        }
    }

    public void Dispose() {
        lock (_gate) {
            _limit?.Dispose();
            _limit = null;
        }
    }
}
