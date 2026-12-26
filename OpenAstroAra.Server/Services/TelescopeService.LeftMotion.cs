#region "copyright"

/*
    Copyright (c) 2026 Open Astro and the OpenAstro Ara contributors

    This file is part of OpenAstro Ara (forked from N.I.N.A.).

    This Source Code Form is subject to the terms of the Mozilla Public
    License, v. 2.0. If a copy of the MPL was not distributed with this
    file, You can obtain one at http://mozilla.org/MPL/2.0/.
*/

#endregion "copyright"

using OpenAstroAra.Server.Contracts;
using System;
using System.Diagnostics;
using System.Linq;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Server.Services;

/// <summary>#1185 — the end of a GoTo or a park that the twilight flats left behind (<see cref="LeftMoves"/>).</summary>
public sealed partial class TelescopeService {

    // Instance (not const) so tests shrink them. The values of Polar Align's stop (#2048): a stop is never confirmed within
    // 2 s of the last command, needs still readings 1.5 s apart, and is sent three times at most, and once more when the
    // mount answers the move only after them.
    internal TimeSpan LeftMotionPoll { get; set; } = TimeSpan.FromMilliseconds(250);
    internal TimeSpan LeftMotionStillFor { get; set; } = TimeSpan.FromSeconds(1.5);
    internal TimeSpan LeftMotionNotBefore { get; set; } = TimeSpan.FromSeconds(2);

    private sealed class LeftMotion(PendingMotion note, bool arrived) {
        public PendingMotion Note => note;
        /// <summary>The move ended by itself: only its tracking may still be on.</summary>
        public bool Arrived => arrived;
        /// <summary>The count of tracking writes at the last one that belongs to this move.</summary>
        public long TrackingWrites { get; set; }
    }

    private PendingMotion? PendingMotionOf(long token) {
        lock (_abortReasonsGate) {
            return _pendingMotions.GetValueOrDefault(token);
        }
    }

    /// <summary>Stops the mount if it may still turn for <paramref name="left"/>, and comes back when fresh readings say that
    /// it stands still. A move that the mount took after it (a person's GoTo, park, Home, unpark or direction pad, or a
    /// safety park) is never stopped: the mount is that move's then, and nothing is sent.</summary>
    /// <param name="ct">The limit. Past it the mount is not at rest as far as Ara can tell.</param>
    private async Task StopLeftMotionAsync(LeftMotion left, CancellationToken ct) {
        var sends = 0;
        var sentAt = 0L;
        var sentUtc = default(DateTimeOffset);
        var callWasOver = false;
        (double RaDeg, double DecDeg, long At)? anchor = null;
        if (ConnectedClientOrNull() is null) {
            return; // no mount to stop, and none that the plan could turn
        }
        while (true) {
            ct.ThrowIfCancellationRequested();
            TaskCompletionSource? stopping = null;
            bool callIsOver;
            lock (_abortReasonsGate) {
                if (_motionTaken > left.Note.Order) {
                    return; // somebody has moved the mount since
                }
                callIsOver = !_pendingMotions.Values.Any(n => n.Order > 0 && n.Order <= left.Note.Order); // it, and one before it
                // A stop that went out while the move's own call was still open may have reached the mount first: once more.
                var due = sends == 0 || (callIsOver && !callWasOver)
                    || (sends < PolarAlignService.StopSends && Stopwatch.GetElapsedTime(sentAt) >= LeftMotionNotBefore
                        && (anchor is not { } still || Stopwatch.GetElapsedTime(still.At) < LeftMotionStillFor));
                // A newer command on its way to the mount decides first. One that starts from here on waits for this stop.
                if (due && !_pendingMotions.Values.Any(n => n.Order > left.Note.Order)) {
                    stopping = ReAbortOnItsWayLocked();
                }
            }
            if (stopping is not null) {
                if (!await SendLeftMotionStopAsync(left, callIsOver, stopping).WaitAsync(ct).ConfigureAwait(false)) {
                    return;
                }
                callWasOver = callIsOver;
                (sends, sentAt, sentUtc, anchor) = (sends + 1, Stopwatch.GetTimestamp(), PoseClock.GetUtcNow(), null);
            }
            await Task.Delay(LeftMotionPoll, ct).ConfigureAwait(false);
            if (sends == 0) {
                continue;
            }
            var reading = await ReadNowAsync(ct).WaitAsync(ct).ConfigureAwait(false);
            if (PolarAlignService.UntrustedForStillness(reading, sentUtc) || reading.Slewing != false) {
                anchor = null;
            } else if (anchor is not { } a || Math.Abs(Math.IEEERemainder((reading.RaHours * 15) - a.RaDeg, 360)) >= PolarAlignService.StopStillDeg
                    || Math.Abs(reading.DecDegrees - a.DecDeg) >= PolarAlignService.StopStillDeg) {
                anchor = (reading.RaHours * 15, reading.DecDegrees, Stopwatch.GetTimestamp());
            } else if (callWasOver && Stopwatch.GetElapsedTime(a.At) >= LeftMotionStillFor && Stopwatch.GetElapsedTime(sentAt) >= LeftMotionNotBefore) {
                LogLeftMotionStopped(sends);
                return;
            }
        }
    }

    /// <summary>The stop, then the tracking off that the canceled step's plan had asked for. In one piece: a command that
    /// waits for it (<see cref="SendMotion"/>) turns tracking on after it, never before. False when no stop is to be
    /// confirmed: the move had ended by itself.</summary>
    private async Task<bool> SendLeftMotionStopAsync(LeftMotion left, bool callIsOver, TaskCompletionSource stopping) {
        try {
            if (ConnectedClientOrNull() is not { } client) {
                return !left.Arrived; // it dropped off since: not confirmed
            }
            if (callIsOver && await Task.Run(() => ReadCondition(client, c => ReadAtPark(c) && !ReadSlewing(c))).ConfigureAwait(false) == true) {
                return false;
            }
            if (!left.Arrived) {
                // "counted" keeps it out of the stop count: that would drop a GoTo a person has just asked for.
                await AbortSlewCoreAsync(client, MountStopReasons.SkyFlats, rethrow: false, counted: true).ConfigureAwait(false);
            }
            if (TrackingWriteCount == left.TrackingWrites) { // else somebody has set the tracking since
                await Task.Run(() => SetTrackingEnabled(false)).ConfigureAwait(false);
                left.TrackingWrites = TrackingWriteCount;
            }
            return !left.Arrived;
        } finally {
            stopping.TrySetResult();
        }
    }

    [LoggerMessage(Level = Microsoft.Extensions.Logging.LogLevel.Information, Message = "The mount stands still: the twilight flats' last move was stopped ({Sends} stops sent, #1185)")]
    private partial void LogLeftMotionStopped(int sends);
}
