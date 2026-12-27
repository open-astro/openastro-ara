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
using Microsoft.Extensions.Logging;
using OpenAstroAra.Server.Contracts;

namespace OpenAstroAra.Server.Services {

    /// <summary>#2067 — a driver may answer from the position it read as it connected to the mount, for a while after that, with
    /// a new time on each answer (the iOptron driver of AlpacaBridge 5 and 6: for 30 s). A motor whose stop was lost then looks
    /// like a mount that stands still. No reading tells the two apart, so Polar Align starts no motor and no Find Home while
    /// the mount's connection is that young. The rule holds for every mount and driver (record 0003, rule 2).</summary>
    public sealed partial class PolarAlignService {

        /// <summary>How old the mount's connection must be before Polar Align moves it: the 30 s for which a driver may go on
        /// serving the position it connected with, and 5 s to spare.</summary>
        internal static readonly TimeSpan MovesMountConnectedFor = TimeSpan.FromSeconds(30 + 5);

        /// <summary>How long one move waits in all for a mount that connects again and again. Past it the run ends.</summary>
        internal static readonly TimeSpan MaxMountWait = TimeSpan.FromMinutes(2);

        private static readonly TimeSpan MountWaitPoll = TimeSpan.FromSeconds(1);

        // The run waits for a mount that connected a moment ago (the clients say so). Guarded by _gate.
        private bool _waitingForMount;

        /// <summary>The mount connected so lately that its driver may still answer with the position it connected with.</summary>
        private bool PositionMayBeOld() => _motionControl.ConnectedFor < MovesMountConnectedFor;

        /// <summary>Waits until the mount's position can be believed (<see cref="PositionMayBeOld"/>), and returns the mount session
        /// that holds for: one that began later needs a new wait. A mount that is not connected is not waited for: it refuses
        /// the move. Past <see cref="MaxMountWait"/> from <paramref name="began"/> the run ends and nothing moves.</summary>
        private async Task<long> WaitForLivePositionAsync(long began, int gen, CancellationToken ct) {
            var told = false;
            try {
                while (true) {
                    var session = _motionControl.SessionEpoch; // before the age: a newer session is always younger
                    if (!PositionMayBeOld()) {
                        return session;
                    }
                    if (Clock.GetElapsedTime(began) >= MaxMountWait) {
                        LogMountWaitGivenUp(MaxMountWait.TotalSeconds);
                        throw new RoutineFailedException("slew_failed", MountNotAnsweringMessage, cause: CauseMountNotAnswering);
                    }
                    if (!told) {
                        told = true;
                        LogWaitsForMount(MovesMountConnectedFor.TotalSeconds);
                        await TellMountWaitAsync(true, gen).ConfigureAwait(false);
                    }
                    await Task.Delay(MountWaitPoll, Clock, ct).ConfigureAwait(false);
                    ThrowIfRunEnded(gen);
                    await RenewLeaseAsync(ct).ConfigureAwait(false);
                }
            } finally {
                if (told) {
                    await TellMountWaitAsync(false, gen).ConfigureAwait(false);
                }
            }
        }

        private Task TellMountWaitAsync(bool waits, int gen) {
            lock (_gate) {
                if (_generation != gen) {
                    return Task.CompletedTask;
                }
                _waitingForMount = waits;
            }
            return PublishStageAsync(gen);
        }

        /// <summary>The last thing before a turn or a Find Home: the wait for the mount's position, then
        /// <paramref name="prepare"/> (tracking on or off), then the wait for commands that are still on their way. Once more when
        /// the mount connected again meanwhile. Returns the mount session the move starts in.</summary>
        private async Task<long> ReadyToMoveAsync(Func<Task> prepare, int gen, CancellationToken ct) {
            var began = Clock.GetTimestamp();
            while (true) {
                var session = await WaitForLivePositionAsync(began, gen, ct).ConfigureAwait(false);
                await prepare().ConfigureAwait(false);
                if (!await MayMoveAfterLateCommandsAsync(gen, ct).ConfigureAwait(false)) {
                    // A late stop would end a Find Home half way, a late start would run the motor on: nothing is sent.
                    throw new RoutineFailedException("slew_failed", MountNotAnsweringMessage, cause: CauseMountNotAnswering);
                }
                if (_motionControl.SessionEpoch == session) {
                    return session;
                }
            }
        }

        /// <summary>The start of a run on a mount that connected a moment ago. The checks of the start may have read the position it
        /// connected with, and somebody may have moved it since (the arrow pad, the hand controller). So the run waits first, and
        /// ends as <see cref="MountMoved"/> when the mount is not where the start found it.</summary>
        private async Task WaitBeforeRunAsync(SiteSettingsDto site, PolarAlignSettingsDto settings, int gen, CancellationToken ct) {
            if (!PositionMayBeOld()) {
                return;
            }
            var stood = await ReadPointingAsync(site, ct).ConfigureAwait(false);
            var tracked = _mount.GetInfo().TrackingEnabled; // it leaves Home by itself, with the sky
            var since = Clock.GetTimestamp();
            await WaitForLivePositionAsync(since, gen, ct).ConfigureAwait(false);
            var atHome = IsFromHere(settings) || !_mount.GetInfo().CanFindHome ? null : await AskAtHomeAsync(ct).ConfigureAwait(false);
            if (atHome == true) {
                return;
            }
            var stands = await ReadPointingAsync(site, ct).ConfigureAwait(false);
            if ((atHome == false && !tracked) || !StandsWhereItStood(stood, stands, Clock.GetElapsedTime(since).TotalSeconds * SiderealDegPerSecond)) {
                LogMovedBeforeRun(atHome, stood?.HaHours, stood?.DecDeg, stands?.HaHours, stands?.DecDeg);
                throw new RoutineFailedException(MountMoved, MountMovedMessage);
            }
        }

        private const string MountMovedMessage =
            "The mount may have been moved while Polar Align waited, so Ara did not turn it. Start Polar Align again.";

        [LoggerMessage(Level = LogLevel.Information, Message = "§45 polar-align: the mount connected a moment ago, and its driver may still answer with an old position — nothing moves before the connection is {Seconds:F0} s old")]
        private partial void LogWaitsForMount(double seconds);

        [LoggerMessage(Level = LogLevel.Warning, Message = "§45 polar-align: the mount connected again and again for {Seconds:F0} s — the run ends, nothing moved")]
        private partial void LogMountWaitGivenUp(double seconds);

        [LoggerMessage(Level = LogLevel.Warning, Message = "§45 polar-align: the mount is not where the start found it, now that its position can be believed (at Home: {AtHome}; HA {HaBefore:F3} h Dec {DecBefore:F2}° before, HA {HaNow:F3} h Dec {DecNow:F2}° now) — the run ends, nothing turned")]
        private partial void LogMovedBeforeRun(bool? atHome, double? haBefore, double? decBefore, double? haNow, double? decNow);

        [LoggerMessage(Level = LogLevel.Information, Message = "§45 polar-align: the mount looks still, but it connected a moment ago and its driver may answer with an old position — stop sent again ({Sends} so far)")]
        private partial void LogStopOnYoungConnection(int sends);
    }
}
