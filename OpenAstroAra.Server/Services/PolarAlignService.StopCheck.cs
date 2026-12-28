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
using System.Diagnostics.CodeAnalysis;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Server.Services {

    /// <summary>#2067 — how Polar Align sees that the mount stopped: one check, after each turn
    /// (<see cref="StopTurnAsync"/>) and at the end of a run (<see cref="StopMountMotionAsync"/>).</summary>
    public sealed partial class PolarAlignService {

        /// <summary>How a check of a stop ended.</summary>
        private enum StopSeen {
            /// <summary>The mount stands still.</summary>
            Still,
            /// <summary>The mount stands still after a turn, whatever its driver says: it goes on reporting Slewing.</summary>
            StillThoughSlewing,
            /// <summary>The mount stands still, but a command that got no answer in time is still on its way to it.</summary>
            StillWithCommandsLate,
            /// <summary>New samples show the mount moving on after <see cref="StopSends"/> rounds of stops.</summary>
            Moving,
            /// <summary>The window ended, and no reading proved that the mount stands.</summary>
            NotSeen,
            /// <summary>No stop reached the mount: it is not connected.</summary>
            NotReached,
            /// <summary>The caller no longer wants to know.</summary>
            GivenUp,
        }

        /// <summary>
        /// Stops the mount and watches it until it stands still. The stops and the readings go out side by side: on a link
        /// where each answer takes seconds, neither holds up the other.
        /// <para><b>Still</b> is two new samples of the mount, <see cref="StillTime"/> or more apart, that both say not
        /// slewing, at the same place (<see cref="StillWatch"/>), the second one <see cref="StopVerifyNotBefore"/> or more after the
        /// mount took a stop. The place is compared because Slewing alone does not tell: a driver need not report it for a
        /// MoveAxis, and AlpacaBridge takes it back as soon as the stop went out. Where the mount says it is plays no part.
        /// After a turn, a driver that goes on reporting Slewing at one place for <see cref="TurnSamePlaceFor"/> is not believed
        /// (some do while the mount tracks). At the exit it is, always; a mount that took none of the stops must stand that
        /// long there; and a reading asked for while a command was on its way to the mount proves nothing by itself: that
        /// command could land on the move that comes after the run, so the mount is watched until it landed or the window ends.</para>
        /// <para><b>The stop is sent again</b> until the mount took one of each command: at once when a round got no answer at
        /// all, else <see cref="StopResendAfter"/> after the last. From then on only when a new sample shows motion, at most every
        /// <see cref="StopResendAfter"/>; and while nobody can see the mount: two readings in a row failed, or no new sample came in
        /// for <see cref="StopUnseenFor"/>. A driver can take a stop that the mount never carries out, and then only another
        /// one helps. One late or failed reading, or an old sample served again, says nothing either way.</para>
        /// <para><b>The end</b>: <paramref name="reachWithin"/> to get the first round to the mount, then
        /// <paramref name="window"/>, whatever the readings say. Sooner only when the mount is seen moving on after
        /// <see cref="StopSends"/> rounds, by two new samples in a row; the round after them waits up to
        /// <see cref="StopResendAfter"/> longer for the second one. A reading asked for inside the window counts, also when it
        /// comes in after it.</para>
        /// </summary>
        /// <param name="send">Sends one round; true, from the second one on, asks for an AbortSlew whatever the run
        /// knows of its own motions and the driver says of Slewing.</param>
        /// <param name="resent">Told of each round after the first: how many so far, and the seconds since the first.</param>
        /// <param name="givenUp">Asked on every pass; it may throw.</param>
        private async Task<(StopSeen Seen, int Sends, long LastSent)> WatchUntilStillAsync(
                bool atExit, TimeProvider clock, TimeSpan reachWithin, TimeSpan window, Func<StopsTaken, bool, Task<StopSent>> send,
                Action<int, double> resent, Func<bool> givenUp, CancellationToken ct) {
            var began = clock.GetTimestamp();
            var taken = new StopsTaken(clock);
            var still = new StillWatch();
            var sends = 0;
            var lastSent = began;
            TimeSpan firstSent = default, lastSentAt = default, nextSend = default, nextRead = default, askedAt = default;
            var firstSentUtc = DateTimeOffset.MinValue;
            var moving = false; // a new sample showed motion since the last round began
            var movedOn = 0; // new samples in a row, asked for after the last round, that found the mount somewhere else
            var slewing = true; // what the last reading said; none does not say that it stands
            var stood = false; // still, but for a command on its way
            var notSure = false; // still by the readings, on a connection too young to believe them
            TimeSpan lastNew = default; // when the last new sample came in
            var failed = 0; // readings in a row that failed
            var askedClear = true; // no command was on its way when the reading was asked for
            Task<StopSent>? stop = null;
            Task<StillReading?>? reading = null;
            while (true) {
                if (stop is { IsCompleted: true }) {
                    RoundEnded(await stop.ConfigureAwait(false));
                }
                if (givenUp()) {
                    return (StopSeen.GivenUp, sends, lastSent);
                }
                var now = Elapsed();
                if (reading is { IsCompleted: true }) {
                    var proof = ReadingEnded(await reading.ConfigureAwait(false), now);
                    reading = null;
                    if (proof && atExit && sends < StopSends && CurrentMotion != MountMotion.None && PositionMayBeOld()) {
                        // The link came back a moment ago, in the middle of a move. Nobody can see a lost stop yet, and the exit
                        // cannot wait for it: the mount gets all its stops.
                        (proof, notSure) = (false, true);
                        LogStopOnYoungConnection(sends);
                    }
                    if (proof) {
                        stood |= !askedClear;
                        if (askedClear) {
                            return await EndAsync(slewing ? StopSeen.StillThoughSlewing : StopSeen.Still).ConfigureAwait(false);
                        }
                    }
                }
                var deadline = sends == 0 ? reachWithin : firstSent + window;
                if (now >= deadline && reading is null && (sends > 0 || stop is null)) {
                    return await EndAsync(sends == 0 ? StopSeen.NotReached
                        : stood ? StopSeen.StillWithCommandsLate : StopSeen.NotSeen).ConfigureAwait(false);
                }
                // Another stop for a mount that stands would only put one more command on its way.
                var blind = failed >= 2 || now - lastNew >= StopUnseenFor;
                var sendWanted = stop is null && now < deadline && (sends == 0 || moving || notSure || (!stood && (blind || !taken.All)));
                if (sendWanted && now >= nextSend) {
                    if (moving && sends >= StopSends && (!atExit || LateCommandNames().Length == 0)) {
                        if (movedOn >= 2) {
                            return await EndAsync(StopSeen.Moving).ConfigureAwait(false);
                        }
                        if (movedOn == 1 && now < lastSentAt + (2 * StopResendAfter)) {
                            // One new sample more tells. A driver may take one a second, and a round now would start the count again.
                            sendWanted = false;
                            nextSend = now + StopVerifyPoll;
                        }
                    }
                }
                if (sendWanted && now >= nextSend) {
                    moving = notSure = false;
                    stop = send(taken, sends > 0);
                    sendWanted = false;
                    if (stop.IsCompleted) {
                        continue;
                    }
                }
                if (sends > 0 && reading is null && now < deadline && now >= nextRead) {
                    askedAt = now;
                    askedClear = !atExit || LateCommandNames().Length == 0;
                    var left = deadline + (StopCommandTimeout * 3) - now; // as long as a last round of stops (EndWorstCase)
                    reading = ReadStillnessAsync(atExit ? firstSentUtc : DateTimeOffset.MinValue, left < TurnReadTimeout ? left : TurnReadTimeout);
                    if (reading.IsCompleted) {
                        continue;
                    }
                }
                // A stop round and a reading each end within their own time limits. A timer only for what is due before that.
                var next = reading is null && sends > 0 ? nextRead : TimeSpan.MaxValue;
                if (sendWanted && nextSend < next) {
                    next = nextSend;
                }
                if (next > deadline && reading is null && stop is null) {
                    next = deadline;
                }
                using var wakeCts = CancellationTokenSource.CreateLinkedTokenSource(ct);
                Task wake = next <= deadline ? Task.Delay(WholeMilliseconds(next - Elapsed()), clock, wakeCts.Token) : Task.Delay(Timeout.Infinite, wakeCts.Token);
                await Task.WhenAny(stop ?? wake, reading ?? wake, wake).ConfigureAwait(false);
                await wakeCts.CancelAsync().ConfigureAwait(false);
                ct.ThrowIfCancellationRequested();
            }

            TimeSpan Elapsed() => clock.GetElapsedTime(began);

            void RoundEnded(StopSent sent) {
                stop = null;
                var now = Elapsed();
                if (sent == StopSent.NotSent) {
                    nextSend = now + StopVerifyPoll; // the mount is not connected: again as soon as it is back
                    return;
                }
                (lastSent, lastSentAt, movedOn) = (clock.GetTimestamp(), now, 0);
                nextSend = sent == StopSent.NoAnswer && taken.FirstAt is null ? now : now + StopResendAfter;
                if (++sends == 1) {
                    (firstSent, lastNew, firstSentUtc, nextRead) = (now, now, Clock.GetUtcNow(), atExit ? now + StopVerifyPoll : now);
                } else {
                    resent(sends, (now - firstSent).TotalSeconds);
                }
            }

            // True when the reading proves that the mount stands.
            bool ReadingEnded(StillReading? answer, TimeSpan now) {
                var took = now - askedAt;
                var stillFor = still.Note(answer, askedAt, now);
                slewing = answer is not { Slewing: false };
                nextRead = now + StopVerifyPoll;
                failed = answer is null ? failed + 1 : 0;
                if (!still.NewSample) {
                    return false;
                }
                lastNew = now;
                var moves = still.Turning || (atExit && slewing);
                if (moves) {
                    (moving, stood) = (true, false);
                }
                movedOn = still.Turning && askedAt >= lastSentAt ? movedOn + 1 : 0;
                if (took > StopVerifyStillFor && !still.Turning && !slewing && still.SamePlaceFor is null) {
                    // A slow link: the next reading then confirms the stop. One asked for at once could not, and would take
                    // seconds to say so. Two polls more, as the answers do not all take as long.
                    nextRead = now + StillTime(answer) + (2 * StopVerifyPoll);
                }
                if (taken.FirstAt is not { } at) {
                    return atExit && !slewing && still.SamePlaceFor >= TurnSamePlaceFor;
                }
                var since = now - clock.GetElapsedTime(began, at);
                return (stillFor >= StillTime(answer) && since >= StopVerifyNotBefore)
                    || (!atExit && still.SamePlaceFor >= TurnSamePlaceFor && since >= TurnSamePlaceFor);
            }

            // No stop of this check goes out after it ended: the next move must not meet one.
            async Task<(StopSeen, int, long)> EndAsync(StopSeen seen) {
                if (stop is not null) {
                    RoundEnded(await stop.ConfigureAwait(false));
                }
                return (seen, sends, lastSent);
            }
        }

        /// <summary>Which stop commands of one check went out, and which of them the mount took, however late.</summary>
        private sealed class StopsTaken(TimeProvider clock) {
            private readonly object _gate = new();
            private readonly HashSet<string> _waiting = [];
            private readonly HashSet<string> _taken = [];
            private long? _firstAt;

            public void Sent(string command) {
                lock (_gate) {
                    if (!_taken.Contains(command)) {
                        _waiting.Add(command);
                    }
                }
            }

            public void Taken(string command) {
                lock (_gate) {
                    _firstAt ??= clock.GetTimestamp();
                    _taken.Add(command);
                    _waiting.Remove(command);
                }
            }

            /// <summary>The mount took each command that went out, at least once.</summary>
            public bool All {
                get {
                    lock (_gate) {
                        return _waiting.Count == 0;
                    }
                }
            }

            /// <summary>When the mount first took one (the clock's time stamp); null when it took none.</summary>
            public long? FirstAt {
                get {
                    lock (_gate) {
                        return _firstAt;
                    }
                }
            }
        }

        /// <summary>One reading for <see cref="StillWatch"/>: where the mount is, whether it slews, and the driver's own time
        /// for that (<see cref="MountReading.SampledAtUtc"/>; null from a driver that gives none).</summary>
        private readonly record struct StillReading(double RaDeg, double DecDeg, bool Slewing, DateTimeOffset? SampledAt, TimeSpan SampledWithin, bool ValuesAlone) {
            /// <summary>The mount was sampled at this time or later, on the driver's clock.</summary>
            public DateTimeOffset? SampledNotBefore => SampledAt - SampledWithin;
        }

        /// <summary>How long the mount must be seen at one place, not slewing: <see cref="StopVerifyStillFor"/> between two samples
        /// of it, three times that for a driver that does not say when it sampled the mount. That one may answer from an old
        /// poll, and its answers must lie further apart than a slow poll or the stalls seen (4 s). One that repeats an old
        /// position for longer than that can hide a motor whose stop was lost: the photo after the turn then shows that the
        /// mount did not do as told (<see cref="JudgeTurnOrFail"/>). A stamp is taken at its word:
        /// an AlpacaBridge before 7.0 stamps each answer with the time it was asked, and may serve one position for up to 30 s
        /// after it connected to the mount. So nothing is moved in that time (<see cref="MovesMountConnectedFor"/>).</summary>
        private TimeSpan StillTime(StillReading? reading) => reading is { SampledAt: null } ? 3 * StopVerifyStillFor : StopVerifyStillFor;

        /// <summary>Two reads closer than this in RA and in Dec (degrees) count as standing still.</summary>
        internal const double StopStillDeg = 0.05;

        /// <summary>How fast the RA of a mount that stands still without tracking grows (degrees a second): allowed for on
        /// top of <see cref="StopStillDeg"/>, for readings that come far apart.</summary>
        private const double SiderealDegPerSec = 360.98564736629 / 86400.0;

        /// <summary>
        /// Reads a run of fresh readings for a mount that stands still: one that does not slew and reads where an earlier
        /// one found it (within <see cref="StopStillDeg"/> in RA and in Dec, and in RA what the sky turned meanwhile, for a
        /// mount that does not track). Only the change between readings counts, never where they say the mount is.
        /// <para>A driver may answer from its last poll of the mount, and goes on serving that one state while the link to the
        /// mount stalls (AlpacaBridge, for up to 30 s). Where the driver says when it sampled the mount, the same sample served
        /// again says nothing new, and the still time is the time between the samples, not between the answers. A driver that
        /// does not say is taken at its word: each answer is a new sample, but the mount must stand longer (<see cref="StillTime"/>).
        /// A failed or missing reading, as an old sample, never
        /// counts as still and takes nothing back either: the samples before and after it, at the same place, still say that
        /// the mount did not move between them.</para>
        /// </summary>
        private sealed class StillWatch {
            private (StillReading Reading, TimeSpan ReadAt)? _place; // the first sample of this place
            private (StillReading Reading, TimeSpan ReadAt)? _still; // the first one since then from which on none slews
            private StillReading? _last; // the last new sample

            /// <summary>The last reading was a new sample.</summary>
            public bool NewSample { get; private set; }

            /// <summary>The last new sample found the mount somewhere else than the one before it.</summary>
            public bool Turning { get; private set; }

            /// <summary>How long the mount has been at this place for certain, whether or not it reports Slewing; null when the
            /// last reading does not tell.</summary>
            public TimeSpan? SamePlaceFor { get; private set; }

            /// <summary>Notes a reading that was asked for at <paramref name="askedAt"/> and in at <paramref name="readAt"/>.
            /// Returns how long the mount has stood still for certain: from when the first sample of this place was in to
            /// when this one was asked for, or between the samples when that is shorter; null when it is not seen still.</summary>
            public TimeSpan? Note(StillReading? reading, TimeSpan askedAt, TimeSpan readAt) {
                NewSample = false;
                SamePlaceFor = null;
                // No reading, or one with no sample time from a driver that gave it before: it may be an old one. Not so the single
                // values of a slow driver (MountStateReader): its stamps never told an old one.
                if (reading is not { } r || (r is { SampledAt: null, ValuesAlone: false } && _last is { SampledAt: not null })) {
                    return null;
                }
                if (r.SampledAt is { } sampled) {
                    if (_last is not { SampledAt: { } served } last) {
                        _place = _still = null; // the first sample with a time
                    } else if (sampled < served - last.SampledWithin) {
                        _place = _still = null; // the driver's clock was set back: the still time starts again on the new one
                    } else if (r.SampledNotBefore <= served) {
                        return null; // the same sample again
                    }
                }
                NewSample = true;
                _last = r;
                Turning = _place is { } a
                    && (Math.Abs(Wrap180(r.RaDeg - a.Reading.RaDeg)) >= StopStillDeg + (SiderealDegPerSec * (readAt - a.ReadAt).TotalSeconds)
                        || Math.Abs(r.DecDeg - a.Reading.DecDeg) >= StopStillDeg);
                if (_place is not { } place || Turning) {
                    _place = (r, readAt);
                    _still = r.Slewing ? null : _place;
                    return null;
                }
                SamePlaceFor = Since(place);
                if (r.Slewing) {
                    _still = null;
                    return null;
                }
                if (_still is not { } still) {
                    _still = (r, readAt); // it says not slewing from here on
                    return null;
                }
                return Since(still);

                TimeSpan Since((StillReading Reading, TimeSpan ReadAt) first) {
                    var answers = askedAt - first.ReadAt;
                    return r.SampledNotBefore - first.Reading.SampledAt is { } samples && samples < answers ? samples : answers;
                }
            }
        }

        /// <summary>A fresh reading for the check of a stop: the driver's position now (never the cached one) and its
        /// Slewing now (the cache when the driver gives no answer). Null when there is no reading within
        /// <paramref name="within"/>, or one that cannot be trusted (<see cref="UntrustedForStillness"/>).</summary>
        [SuppressMessage("Design", "CA1031:Do not catch general exception types",
            Justification = "A failed read is 'not confirmed' by contract: the check reads again or gives up.")]
        private async Task<StillReading?> ReadStillnessAsync(DateTimeOffset stopSentUtc, TimeSpan within) {
            try {
                var r = await _motionControl.ReadNowAsync(CancellationToken.None).WaitAsync(within).ConfigureAwait(false);
                if (UntrustedForStillness(r, stopSentUtc)) {
                    return null;
                }
                return new StillReading(r.RaHours * 15.0, r.DecDegrees, r.Slewing ?? SlewingByTheCache(), r.SampledAtUtc, r.SampledWithin, r.ValuesAlone);
            } catch (Exception) {
                return null;
            }
        }

        /// <summary>A reading the check of a stop must not count: none, the (0, 0) placeholder the daemon answers after a failed
        /// status poll, or one asked for (<see cref="MountReading.ReadAtUtc"/>) before the first stop had gone out
        /// (<paramref name="stopSentUtc"/>, on <see cref="Clock"/>). Its age plays no part: a driver that answered it from an
        /// older sample is seen by the sample's own time (<see cref="StillWatch"/>).</summary>
        internal static bool UntrustedForStillness([NotNullWhen(false)] MountReading? r, DateTimeOffset stopSentUtc) =>
            r is null || (r.RaHours == 0.0 && r.DecDegrees == 0.0) || r.ReadAtUtc < stopSentUtc;
    }
}
