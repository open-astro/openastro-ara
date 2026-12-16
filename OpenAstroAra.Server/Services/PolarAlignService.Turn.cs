#region "copyright"

/*
    Copyright (c) 2026 Open Astro and the OpenAstro Ara contributors

    This file is part of OpenAstro Ara (forked from N.I.N.A.).

    This Source Code Form is subject to the terms of the Mozilla Public
    License, v. 2.0. If a copy of the MPL was not distributed with this
    file, You can obtain one at http://mozilla.org/MPL/2.0/.
*/

#endregion "copyright"

using Microsoft.Extensions.Logging;
using OpenAstroAra.Server.Contracts.Refusals;
using System;
using System.Diagnostics;
using System.Diagnostics.CodeAnalysis;
using System.Globalization;
using System.Threading;
using System.Threading.Tasks;
using TelescopeAxes = OpenAstroAra.Core.Enums.TelescopeAxes;

namespace OpenAstroAra.Server.Services {

    /// <summary>
    /// The RA turns of a measurement, NINA's Three Point Polar Alignment way: the RA motor alone (MoveAxis on the primary
    /// axis, never a GoTo), so the firmware picks no pier side and the Dec axis cannot move. A turn is timed, not read:
    /// the motor runs at the fastest rate the mount offers at or below <see cref="AxisRateDegPerSec"/> for the time the
    /// turn takes at that rate on <see cref="Clock"/>, then it is stopped, the mount is seen standing still (NINA waits
    /// while the mount reports Slewing; <see cref="StopTurnAsync"/>) and given <see cref="AxisSettle"/> to settle. No mount
    /// reading steers a turn or is asked where the mount is. Every measurement starts from the mount's Home
    /// position (tube at the pole, counterweights down), where the two turns are safe on any equatorial mount, and the
    /// plate solves say what the mount did (<see cref="FitThreePointOrFail"/>).
    /// </summary>
    public sealed partial class PolarAlignService {

        /// <summary>The motor speed a turn asks for (°/s, NINA's 3°/s), matched to the fastest rate the mount offers at or
        /// below it (<see cref="MatchTurnRate"/>), never rounded up.</summary>
        internal double AxisRateDegPerSec { get; set; } = 3.0;

        /// <summary>The motor runs on a lease the telescope service keeps: when a run hangs or dies and renews it no more, the
        /// service stops the axis. It covers a running motor only. The service ends the lease before it sends a stop, so a
        /// stop that hangs or is lost is backed up by the next stop (<see cref="StopTurnAsync"/>), not by the lease.</summary>
        private static readonly TimeSpan AxisMoveLease = TimeSpan.FromSeconds(3);

        /// <summary>How often a turn renews the motor's lease.</summary>
        internal TimeSpan AxisLeaseRenew { get; set; } = TimeSpan.FromSeconds(1);

        /// <summary>A renewal is left out once the lease already granted outlasts the turn's end by this much: the stop is
        /// then never queued behind a renewal that stalls, and the lease does not lapse as the stop goes out.</summary>
        private static readonly TimeSpan AxisLeaseMargin = TimeSpan.FromMilliseconds(500);

        /// <summary>The least time between a turn's last stop and the next frame: the mount's settle. The check that it
        /// stands still (<see cref="StopTurnAsync"/>) runs inside it.</summary>
        internal TimeSpan AxisSettle { get; set; } = TimeSpan.FromSeconds(2.5);

        /// <summary>How long a turn waits, from the answer to its first stop (or that stop's time limit), to see the mount stand
        /// still before it ends the run. Generous: the mount's replies stall 1 to 4 s over Wi-Fi. Two good readings are enough
        /// (<see cref="WaitBeforeNextRead"/>), and where each takes 5 s a failed one fits in as well. A mount seen turning on
        /// ends the run sooner (<see cref="StopSends"/> stops). The run's exit gives a mount it has seen still as long.</summary>
        internal TimeSpan TurnStopWindow { get; set; } = TimeSpan.FromSeconds(20);

        /// <summary>How long one reading after a turn may take before another is asked for: longer than the stalls seen, so
        /// a late reading still counts. Neither a stop nor a reading waits for the other.</summary>
        internal TimeSpan TurnReadTimeout { get; set; } = TimeSpan.FromSeconds(6);

        /// <summary>How long a command that starts the RA motor or renews its lease may take: longer than the stalls seen (4 s)
        /// and than the telescope client waits (<see cref="AlpacaTelescopeDevice.MotionTimeoutSeconds"/>). Past it the motor may
        /// run with no lease, so the turn stops the mount and ends the run. In real time, as
        /// <see cref="StopCommandTimeout"/>.</summary>
        internal TimeSpan MotorCommandTimeout { get; set; } = TimeSpan.FromSeconds(10);

        /// <summary>A mount whose driver goes on reporting Slewing counts as still once it has been at the same place this
        /// long after a stop it took: longer than the stalls seen.</summary>
        internal TimeSpan TurnSamePlaceFor { get; set; } = TimeSpan.FromSeconds(6);

        /// <summary>The clock a turn is timed on (its monotonic timestamp and its timers), the one the wait for the mount's
        /// Find Home is paced on, and the one a stop's send is stamped on, against the sample times of the readings that
        /// confirm it (<see cref="UntrustedForStillness"/>). A test sets its own.</summary>
        internal TimeProvider Clock { get; set; } = TimeProvider.System;

        /// <summary>The rate a turn runs the RA motor at (°/s, unsigned): the fastest the mount offers at or below
        /// <see cref="AxisRateDegPerSec"/>, never above it. A mount that offers none fails the run with <c>slew_failed</c>
        /// before the motor starts.</summary>
        private double MatchTurnRate() {
            var requested = AxisRateDegPerSec;
            var matched = _motionControl.MatchMoveAxisRate((int)TelescopeAxes.Primary, requested);
            if (matched is not double rate || !double.IsFinite(rate) || Math.Abs(rate) <= 0) {
                LogNoRateAtOrBelow(requested);
                throw new RoutineFailedException("slew_failed", string.Create(CultureInfo.InvariantCulture,
                    $"the mount offers no motor speed at or below {requested:0.##}°/s for the turn (Polar Align never runs a motor faster than it asks) — check the mount's connection and its rates, then start again"));
            }
            var magnitude = Math.Min(Math.Abs(rate), Math.Abs(requested)); // never above the request, whatever the seam says
            if (magnitude < Math.Abs(requested)) {
                LogRateMatched(requested, magnitude);
            }
            return magnitude;
        }

        /// <summary>Turn the RA axis by <paramref name="signedDeltaDeg"/> (+ a positive motor rate, east by ASCOM's
        /// convention): run the RA motor at the matched rate for degrees / rate seconds, renewing its lease every
        /// <see cref="AxisLeaseRenew"/> until the lease granted covers the rest of the turn, then stop it and wait until
        /// the mount stands still (<see cref="StopTurnAsync"/>). The motion is marked from before
        /// the motor starts until the settle is over, so a Stop meanwhile sends AbortSlew. A stop from outside (Stop Mount,
        /// Emergency Stop, a park) ends the run and gets no renewal; every exit stops the motor, unless a takeover fenced
        /// the run's stops; a motor command the mount refuses, or does not answer, fails the run with <c>slew_failed</c>.</summary>
        [SuppressMessage("Design", "CA1031:Do not catch general exception types",
            Justification = "A refused motor command is this routine's slew_failed with a recovery sentence, never internal_error.")]
        private async Task TurnRaAsync(double signedDeltaDeg, int gen, CancellationToken ct) {
            // A mount fault's recovery may have dropped tracking since the measurement turned it on.
            await KeepTrackingOnForTurnAsync(gen, ct).ConfigureAwait(false);
            var degrees = Math.Abs(signedDeltaDeg);
            var rate = Math.CopySign(MatchTurnRate(), signedDeltaDeg);
            var runFor = TimeSpan.FromSeconds(degrees / Math.Abs(rate));
            // The run's stop count from its Start, not a fresh one per turn: a stop between two turns (during a solve) is
            // a stop too, and the telescope service refuses a motor command that would start under a count read before it.
            var abortEpoch = RunAbortEpoch(gen);
            var stopped = false;
            if (!await MayMoveAfterLateCommandsAsync(gen, ct).ConfigureAwait(false)) {
                throw new RoutineFailedException("slew_failed", MountNotAnsweringMessage);
            }
            LogTurn(degrees, rate, runFor.TotalSeconds);
            BeginMotion(MountMotion.AxisMove, gen, ct);
            try {
                // A lease lasts at least AxisMoveLease from before its command was sent.
                var leased = Clock.GetTimestamp();
                await RunMotorAsync("the RA motor start", rate, abortEpoch).ConfigureAwait(false);
                // Timed from when the mount took the motor command, on the monotonic clock: a wall clock that steps (chrony,
                // a UTCDate write) neither stretches nor cuts the turn.
                var began = Clock.GetTimestamp();
                while (true) {
                    var left = runFor - Clock.GetElapsedTime(began);
                    if (left <= TimeSpan.Zero) {
                        break;
                    }
                    await Task.Delay(TurnWait(left), Clock, ct).ConfigureAwait(false);
                    ThrowIfRunEnded(gen);
                    left = runFor - Clock.GetElapsedTime(began);
                    if (left <= TimeSpan.Zero) {
                        break;
                    }
                    if (AxisMoveLease - Clock.GetElapsedTime(leased) >= left + AxisLeaseMargin) {
                        continue; // the lease already granted outlasts the turn: no renewal for the stop to wait behind
                    }
                    leased = Clock.GetTimestamp();
                    await RunMotorAsync("the RA motor lease renewal", rate, abortEpoch).ConfigureAwait(false);
                }
                stopped = true; // from here the stop is StopTurnAsync's, and then the run's exit's
                await StopTurnAsync(gen, ct).ConfigureAwait(false);
            } catch (OperationCanceledException) {
                throw;
            } catch (Exception) when (!IsCurrent(gen)) {
                // A Stop (its AbortSlew refuses the next renewal, or ends the move) is a stop, not a failure.
                throw new OperationCanceledException("the run was stopped while the mount turned");
            } catch (RoutineFailedException) {
                throw;
            } catch (Exception) when (AbortedSince(abortEpoch)) {
                // A refused motor command after a stop: from outside, the run-wide watch's failure. Only Polar Align's own
                // stop moved the count (a superseded run's late resend): the mount still refused the move.
                ThrowIfStoppedFromOutside(gen);
                throw new RoutineFailedException("slew_failed",
                    "the mount refused the motor move right after a stop — check it is still, then start again");
            } catch (RefusalException ex) {
                // The mount layer's own refusal (an unverified position): its sentence says what to do.
                LogTurnRefused(ex);
                throw new RoutineFailedException("slew_failed", ex.Message);
            } catch (Exception ex) when (AlpacaTelescopeDevice.IsNoAnswer(ex)) {
                // No answer: the mount may have taken the command, so the motor may run. The stop below and the run's exit see to it.
                LogMotorNotAnswered(ex);
                throw new RoutineFailedException("slew_failed", MotorNoAnswerMessage, mountNotStopped: true);
            } catch (Exception ex) {
                // The user gets the recovery; the driver's own text goes to the log.
                LogTurnRefused(ex);
                throw new RoutineFailedException("slew_failed",
                    "the mount refused to turn its motor for the measurement — check it is unparked and free to move, then start again");
            } finally {
                // Not once a takeover or an end gave up on this run and fenced it: a late MoveAxis 0 would land on the park
                // or the move that came after.
                if (!stopped) {
                    await SendTurnStopAsync(gen).ConfigureAwait(false); // best effort: the run's exit stops the mount and confirms it
                }
            }
            // Ended normally. A turn that threw keeps the motion marked: the run's exit stops the mount again.
            EndMotion();
            LogTurnDone(degrees);
        }

        /// <summary>
        /// The end of a turn, as NINA ends its own (<c>MoveAxis 0</c>, then wait while the mount reports Slewing): stop the
        /// RA motor and wait until the mount stands still, then for the rest of <see cref="AxisSettle"/>. Still means two
        /// fresh readings at least <see cref="StopVerifyStillFor"/> apart that both say not slewing, at the same place, the
        /// second one <see cref="StopVerifyNotBefore"/> or more after a stop the mount took (a refused or unanswered one confirms
        /// nothing). Two answers from one sample of the mount are one reading (<see cref="StillWatch"/>). The place is compared
        /// because Slewing alone does not tell: a driver need not report it for a MoveAxis, and AlpacaBridge takes it back as
        /// soon as the stop went out. A driver that goes on reporting it at one place for <see cref="TurnSamePlaceFor"/> is not
        /// believed (some do while the mount tracks). Where
        /// the mount says it is plays no part. The stops and the readings go out side by side: on a link where each answer
        /// takes seconds, neither holds up the other. The stop is sent again until the mount took one: at once after one that
        /// got no answer within <see cref="StopCommandTimeout"/>, <see cref="StopResendAfter"/> after one it refused. From then
        /// on it is sent again only when a reading finds the mount turning, at most every <see cref="StopResendAfter"/>. A late
        /// or failed reading is read again and fails nothing. The run ends when the mount
        /// still turns after <see cref="StopSends"/> stops, or is not seen still within <see cref="TurnStopWindow"/>; its exit
        /// then sends AbortSlew and confirms the stop.
        /// </summary>
        private async Task StopTurnAsync(int gen, CancellationToken ct) {
            var began = Clock.GetTimestamp();
            var still = new StillWatch();
            var sends = 0;
            TimeSpan firstSent = default, lastSent = default, lastRoundSent = default, nextSend = default;
            var taken = 0L; // when the mount first took a stop (its time stamp on Clock), also one that answered late
            var readSinceLastRound = 0; // the good readings asked for after StopSends stops had gone out: turning on takes two
            Task<StopSent>? stop = null; // the stop on its way
            Task<StillReading?>? reading = null; // the reading on its way
            TimeSpan askedAt = default, nextRead = default;
            TimeSpan Elapsed() => Clock.GetElapsedTime(began);
            TimeSpan? TakenAt() => Interlocked.Read(ref taken) is var at and not 0 ? Clock.GetElapsedTime(began, at) : null;
            bool StopIsWanted() => stop is null && (TakenAt() is null || still.Turning);
            void StopTaken() => Interlocked.CompareExchange(ref taken, Math.Max(1, Clock.GetTimestamp()), 0);
            void StopEnded(StopSent sent) {
                stop = null;
                if (sent == StopSent.NotSent) {
                    nextSend = Elapsed() + StopVerifyPoll; // the mount is not connected: again as soon as it is back
                    return;
                }
                lastSent = Elapsed();
                nextSend = sent == StopSent.NoAnswer && TakenAt() is null ? lastSent : lastSent + StopResendAfter;
                if (++sends == 1) {
                    firstSent = lastSent;
                } else {
                    LogTurnStopResent(sends, (lastSent - firstSent).TotalSeconds);
                }
                if (sends == StopSends) {
                    lastRoundSent = lastSent;
                }
            }
            while (true) {
                if (stop is { IsCompleted: true }) {
                    StopEnded(await stop.ConfigureAwait(false));
                    ThrowIfRunEnded(gen); // a takeover or a Stop may have ended the run meanwhile: nothing more from here
                }
                var deadline = firstSent + TurnStopWindow;
                if (Elapsed() >= deadline) {
                    LogTurnNotStopped(sends, Elapsed().TotalSeconds);
                    throw new RoutineFailedException("slew_failed", TurnNotSeenStillMessage, mountNotStopped: true);
                }
                if (StopIsWanted() && Elapsed() >= nextSend) {
                    if (still.Turning && readSinceLastRound >= 2) {
                        LogTurnNotStopped(sends, Elapsed().TotalSeconds);
                        throw new RoutineFailedException("slew_failed", TurnKeptTurningMessage, mountNotStopped: true);
                    }
                    stop = SendTurnStopAsync(gen, StopTaken);
                    if (stop.IsCompleted) {
                        continue;
                    }
                }
                if (sends > 0 && reading is null && Elapsed() >= nextRead) {
                    // Asked for after a stop went out. What it says may still be older: StillWatch tells by the sample's time.
                    askedAt = Elapsed();
                    reading = ReadStillnessAsync(DateTimeOffset.MinValue, TurnReadTimeout);
                }
                if (reading is { IsCompleted: true }) {
                    var readAt = Elapsed();
                    var stillFor = still.Note(await reading.ConfigureAwait(false), askedAt, readAt);
                    reading = null;
                    nextRead = readAt + WaitBeforeNextRead(still, readAt - askedAt);
                    if (still.NewSample && sends >= StopSends && askedAt >= lastRoundSent) {
                        readSinceLastRound++;
                    }
                    if (TakenAt() is { } takenAt) {
                        if (stillFor >= StopVerifyStillFor && readAt - takenAt >= StopVerifyNotBefore) {
                            LogTurnStood((readAt - firstSent).TotalSeconds, sends);
                            break;
                        }
                        if (still.SamePlaceFor >= TurnSamePlaceFor && readAt - takenAt >= TurnSamePlaceFor) {
                            LogTurnStoodSlewing((readAt - firstSent).TotalSeconds, sends);
                            break;
                        }
                    }
                    await Task.Delay(WholeMilliseconds(StopVerifyPoll), Clock, ct).ConfigureAwait(false);
                } else if (stop is not null) {
                    // Each of the two ends within its own time limit.
                    var other = reading ?? (sends > 0 ? Task.Delay(WholeMilliseconds(nextRead - Elapsed()), Clock, ct) : stop);
                    await Task.WhenAny(stop, other).WaitAsync(ct).ConfigureAwait(false);
                } else {
                    var next = reading is null ? Elapsed() + StopVerifyPoll : StopIsWanted() && nextSend < deadline ? nextSend : deadline;
                    Task wake = Task.Delay(WholeMilliseconds(next - Elapsed()), Clock, ct);
                    await Task.WhenAny(reading ?? wake, wake).ConfigureAwait(false);
                    ct.ThrowIfCancellationRequested();
                }
                ThrowIfRunEnded(gen);
            }
            if (stop is not null) {
                StopEnded(await stop.ConfigureAwait(false)); // it ends within its time limit; the next move waits for a late one
            }
            var settle = lastSent + AxisSettle - Elapsed();
            if (settle > TimeSpan.Zero) {
                await Task.Delay(WholeMilliseconds(settle), Clock, ct).ConfigureAwait(false);
            }
            ThrowIfRunEnded(gen);
        }

        /// <summary>How long the next reading is held back after one that took <paramref name="took"/>: not at all (it is asked for
        /// at the next poll), but on a slow link, after the first reading that finds the mount quiet, for the still time and
        /// two polls more (the answers do not all take as long). The next reading then confirms the stop; one asked for at
        /// once could not, and would take seconds to say so.</summary>
        private TimeSpan WaitBeforeNextRead(StillWatch still, TimeSpan took) =>
            took > StopVerifyStillFor && still is { NewSample: true, Quiet: true, Standing: false }
                ? StopVerifyStillFor + (2 * StopVerifyPoll)
                : TimeSpan.Zero;

        /// <summary>One MoveAxis 0 on the RA axis, with its time limit (<see cref="StopCommandAsync"/>): never throws, and is
        /// not sent once the run's stops are fenced (a late one would land on the park or the move that came after).
        /// <paramref name="taken"/> is called when the mount took it, however late.</summary>
        private Task<StopSent> SendTurnStopAsync(int gen, Action? taken = null) =>
            StopCommandAsync("MoveAxis primary 0", async () => {
                await RunAxisAsync(TelescopeAxes.Primary, 0).ConfigureAwait(false);
                taken?.Invoke();
            }, RunFence(gen));

        internal const string TurnKeptTurningMessage =
            "the mount kept turning after Ara told it to stop, so polar alignment ended. Check the mount, send it Home, then start again";

        internal const string TurnNotSeenStillMessage =
            "Ara could not see the mount stand still after a turn, so polar alignment ended. Check the mount and its connection, send it Home, then start again";

        internal const string MotorNoAnswerMessage =
            "the mount did not answer when Ara started its motor, so Ara sent it a stop and ended polar alignment. Check the mount and its connection, send it Home, then start again";

        internal const string MountNotAnsweringMessage =
            "the mount did not answer an earlier command, so Ara did not turn it. Check the mount and its connection, then start again";

        /// <summary>The next wait of a turn with <paramref name="left"/> to run: to its end or to the next lease renewal,
        /// whichever comes first, in whole milliseconds rounded up (a timer waits whole milliseconds: a wait rounded down
        /// to none would never end the turn).</summary>
        private TimeSpan TurnWait(TimeSpan left) {
            return WholeMilliseconds(left < AxisLeaseRenew ? left : AxisLeaseRenew);
        }

        private static TimeSpan WholeMilliseconds(TimeSpan wait) =>
            TimeSpan.FromMilliseconds(Math.Max(1.0, Math.Ceiling(wait.TotalMilliseconds)));

        /// <summary>A turn goes on only for the run that started it, and only while nothing outside stopped the mount.</summary>
        private void ThrowIfRunEnded(int gen) {
            if (!IsCurrent(gen)) {
                throw new OperationCanceledException("the run was superseded while the mount turned");
            }
            ThrowIfStoppedFromOutside(gen);
        }

        /// <summary>The daemon's leased motor command (the same one the app's direction pad uses), through the seam. Never
        /// the mediator's <c>MoveAxis</c>: <c>TelescopeService</c>'s is a no-op stub.</summary>
        private Task RunAxisAsync(TelescopeAxes axis, double rate, long? abortEpoch = null) =>
            _motionControl.MoveAxisAsync((int)axis, rate, rate == 0 ? null : (int)AxisMoveLease.TotalMilliseconds, rate == 0 ? null : abortEpoch, CancellationToken.None);

        /// <summary>A command that starts the RA motor or renews its lease, with the time it took in the log, so a turn
        /// that took too long says which command hung. One with no answer within <see cref="MotorCommandTimeout"/> throws
        /// <see cref="TimeoutException"/> and is still on its way (<see cref="TrackCommand"/>).</summary>
        private async Task RunMotorAsync(string what, double rate, long? abortEpoch) {
            var began = Stopwatch.GetTimestamp();
            try {
                var sent = TrackCommand(what, () => RunAxisAsync(TelescopeAxes.Primary, rate, abortEpoch), isStop: false, MotorCommandTimeout);
                await sent.WaitAsync(MotorCommandTimeout).ConfigureAwait(false);
            } finally {
                var seconds = Stopwatch.GetElapsedTime(began).TotalSeconds;
                LogMountCommandTook(what, seconds);
            }
        }

        private bool AbortedSince(long? abortEpoch) =>
            abortEpoch is long since && _motionControl.AbortEpoch != since;

        [LoggerMessage(EventId = 4550, Level = LogLevel.Information, Message = "§45 polar-align: RA motor turn of {Degrees:F1}° at {Rate:F3}°/s for {Seconds:F2} s (timed, no GoTo)")]
        private partial void LogTurn(double degrees, double rate, double seconds);

        [LoggerMessage(EventId = 4552, Level = LogLevel.Information, Message = "§45 polar-align: RA motor turn of {Degrees:F1}° stopped and settled")]
        private partial void LogTurnDone(double degrees);

        [LoggerMessage(EventId = 4554, Level = LogLevel.Warning, Message = "§45 polar-align: the mount refused the RA motor turn")]
        private partial void LogTurnRefused(Exception exception);

        [LoggerMessage(Level = LogLevel.Warning, Message = "§45 polar-align: the mount did not answer the RA motor command — the motor may run; the mount is stopped and the run ends")]
        private partial void LogMotorNotAnswered(Exception exception);

        [LoggerMessage(Level = LogLevel.Warning, Message = "§45 polar-align: the mount has not moved since the stop but still reports Slewing, {Seconds:F1} s after it ({Sends} stop sends) — taken as standing still")]
        private partial void LogTurnStoodSlewing(double seconds, int sends);

        [LoggerMessage(Level = LogLevel.Information, Message = "§45 polar-align: the mount stood still {Seconds:F1} s after the stop ({Sends} stop sends)")]
        private partial void LogTurnStood(double seconds, int sends);

        [LoggerMessage(Level = LogLevel.Warning, Message = "§45 polar-align: the mount is not seen still after the turn — stop sent again ({Sends} so far, {Seconds:F1} s after the first)")]
        private partial void LogTurnStopResent(int sends, double seconds);

        [LoggerMessage(Level = LogLevel.Error, Message = "§45 polar-align: the mount is not seen still after the turn, {Sends} stop sends in {Seconds:F1} s — the run ends, and its exit stops the mount")]
        private partial void LogTurnNotStopped(int sends, double seconds);

        [LoggerMessage(EventId = 4620, Level = LogLevel.Warning, Message = "§45 polar-align: the mount offers no RA motor rate at or below {Requested:F2}°/s — no turn (slew_failed)")]
        private partial void LogNoRateAtOrBelow(double requested);

        [LoggerMessage(EventId = 4621, Level = LogLevel.Information, Message = "§45 polar-align: RA turn rate {Requested:F2}°/s matched to the mount's {Matched:F3}°/s (at or below, never above)")]
        private partial void LogRateMatched(double requested, double matched);
    }
}
