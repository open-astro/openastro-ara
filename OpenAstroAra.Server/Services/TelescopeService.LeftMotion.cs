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
using System.Linq;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Server.Services;

/// <summary>#1185 — the end of a GoTo or a park that the twilight flats left behind (<see cref="LeftMoves"/>).</summary>
public sealed partial class TelescopeService {

    // For the command module, which runs the loop (ADR 0011). Instance (not const) so tests shrink them. The values of Polar
    // Align's stop (#2048): a stop is never confirmed within 2 s of the last command, needs still readings 1.5 s apart, and
    // is sent three times at most, and once more when the mount answers the move only after them.
    internal TimeSpan LeftMotionPoll { get; set; } = TimeSpan.FromMilliseconds(250);
    internal TimeSpan LeftMotionStillFor { get; set; } = TimeSpan.FromSeconds(1.5);
    internal TimeSpan LeftMotionNotBefore { get; set; } = TimeSpan.FromSeconds(2);

    /// <summary>For tests: a command that moves the mount has not come back from it yet.</summary>
    internal bool HasOpenMotionCall { get { lock (_abortReasonsGate) { return _pendingMotions.Count > 0; } } }

    private sealed class LeftMotion(PendingMotion note, bool arrived) {
        public PendingMotion Note => note;
        /// <summary>The mount the move was sent to: a newer command to it waits for this move's stop (#2067).</summary>
        public MountStops Stops { get; } = note.OnTheWireTo!;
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

    /// <summary>What the command module needs to end the move (<see cref="DeviceCommandStop"/>). A move that the mount took
    /// after it (a person's GoTo, park, Home, unpark or direction pad, or a safety park) is never stopped: the mount is that
    /// move's then, and nothing is sent.</summary>
    private DeviceCommandStop LeftMotionStop(PendingMotion note, bool arrived) {
        var left = new LeftMotion(note, arrived) { TrackingWrites = TrackingWriteCount };
        return new DeviceCommandStop(
            HasDevice: () => ConnectedClientOrNull() is not null,
            Turn: isDue => LeftMotionTurn(left, isDue),
            Place: ReadStillPlaceAsync,
            HasMoved: (a, b) => Math.Abs(Math.IEEERemainder(b.X - a.X, 360)) >= PolarAlignService.StopStillDeg
                || Math.Abs(b.Y - a.Y) >= PolarAlignService.StopStillDeg,
            Clock: PoseClock, Poll: LeftMotionPoll, StillFor: LeftMotionStillFor, NotBefore: LeftMotionNotBefore,
            Sends: PolarAlignService.StopSends);
    }

    private DeviceCommandStopTurn LeftMotionTurn(LeftMotion left, Func<bool, bool> isDue) {
        lock (_abortReasonsGate) {
            var newer = NewerMove(left.Note);
            if (newer == NewerMotionState.Sent || _otherMotionTaken > left.Note.Order) {
                return new DeviceCommandStopTurn(IsOver: true); // somebody has moved the mount since
            }
            var callIsOver = !_pendingMotions.Values.Any(n => n.Order > 0 && n.Order <= left.Note.Order); // it, and one before it
            // A newer command on its way to the mount decides first. One that starts from here on waits for this stop.
            if (!isDue(callIsOver) || newer == NewerMotionState.Pending) {
                return new DeviceCommandStopTurn(IsOver: false, callIsOver);
            }
            var stopping = ReAbortOnItsWayLocked(left.Stops);
            return new DeviceCommandStopTurn(IsOver: false, callIsOver, () => SendLeftMotionStopAsync(left, callIsOver, stopping));
        }
    }

    private async Task<(double X, double Y)?> ReadStillPlaceAsync(DateTimeOffset after, CancellationToken ct) {
        var reading = await ReadNowAsync(ct).ConfigureAwait(false);
        return PolarAlignService.UntrustedForStillness(reading, after) || reading.Slewing != false ? null : (reading.RaHours * 15, reading.DecDegrees);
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
}
