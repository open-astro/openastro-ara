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
using System;
using System.Linq;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Server.Services;

/// <summary>#2067 — looks for a stop of the mount all through a routine that moves or guides it (a meridian flip, a re-center,
/// what Resume does before the plan goes on). Each move looks for a stop only from its own start on, so a stop between two
/// moves (a settle, a picture) would hold neither.</summary>
internal sealed class MountStopWatch : IAsyncDisposable {
    private static readonly TimeSpan Period = TimeSpan.FromMilliseconds(100);
    private readonly IMountMotionControl? _mount;
    private readonly long _since;
    private readonly CancellationTokenSource _held;
    private readonly CancellationTokenSource _ended = new();
    private readonly Task _loop;

    /// <param name="mount">The mount; null when it keeps no stop count: nothing is watched then.</param>
    /// <param name="run">What else ends the routine.</param>
    /// <param name="since">The stop count from which on a stop holds the routine; null = from now on.</param>
    public MountStopWatch(IMountMotionControl? mount, CancellationToken run, long? since = null) {
        _mount = mount;
        _since = since ?? mount?.AbortEpoch ?? 0;
        _held = CancellationTokenSource.CreateLinkedTokenSource(run);
        _loop = mount is null ? Task.CompletedTask : Task.Run(LoopAsync, CancellationToken.None);
    }

    /// <summary>The stop count from which on a stop holds the routine; null when the mount keeps none.</summary>
    public long? Since => _mount is null ? null : _since;

    /// <summary>Cancelled when the run is, or when the mount was stopped: for the steps that wait.</summary>
    public CancellationToken Token => _held.Token;

    /// <summary>The mount was stopped since the routine began. Not by the flip's own watchdog: that ends the flip with its reason,
    /// and the safe rest follows. Reasons that are not known count as a stop.</summary>
    public bool Stopped => _mount is not null && _mount.AbortEpoch != _since
        && _mount.AbortReasonsSince(_since)?.All(reason => reason == MountStopReasons.Watchdog) != true;

    /// <summary>Asked after a stop: a person made it.</summary>
    public bool ByPerson => _mount is null || MadeByPerson(_mount, _since);

    /// <summary>A person stopped the mount since the routine began.</summary>
    public bool StoppedByPerson => Stopped && ByPerson;

    /// <summary>Whether a person stopped <paramref name="mount"/> after the count <paramref name="since"/>. False when either is
    /// not known: then nobody can have been noted.</summary>
    public static bool PersonStoppedSince(IMountMotionControl? mount, long? since) =>
        mount is not null && since is long from && mount.AbortEpoch != from && MadeByPerson(mount, from);

    // A park during a run is never a person's (it is refused): the weather or the fault reaction sent it. When nobody can tell,
    // it is a person's: no clock then parks the mount, and Ara does not move it by itself.
    internal static bool MadeByPerson(IMountMotionControl mount, long since) =>
        mount.AbortReasonsSince(since)?.Any(reason => reason is MountStopReasons.UserRequest
            or MountStopReasons.EmergencyStop or MountStopReasons.PadStop or MountStopReasons.FindHome) ?? true;

    public void ThrowIfStopped() {
        if (Stopped) {
            throw new MountStoppedException { ByPerson = ByPerson };
        }
    }

    /// <summary>Until this is disposed, a GoTo that the calling flow sends is dropped when a stop came since the routine began,
    /// and not only when it came after the GoTo was asked for.</summary>
    public IDisposable? HoldGoTos() => _mount?.HoldGoTosAfterStopSince(_since);

    private async Task LoopAsync() {
        try {
            while (!Stopped) {
                await Task.Delay(Period, _ended.Token).ConfigureAwait(false);
            }
            await _held.CancelAsync().ConfigureAwait(false);
        } catch (OperationCanceledException) when (_ended.IsCancellationRequested) {
            // the routine ended with no stop
        }
    }

    public async ValueTask DisposeAsync() {
        await _ended.CancelAsync().ConfigureAwait(false);
        await _loop.ConfigureAwait(false);
        _ended.Dispose();
        _held.Dispose();
    }
}
