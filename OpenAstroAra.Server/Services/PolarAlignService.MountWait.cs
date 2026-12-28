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
using PierSide = OpenAstroAra.Core.Enums.PierSide;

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
                        throw new RoutineFailedException("slew_failed", MountReconnectingMessage, cause: CauseMountReconnecting);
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
        /// <param name="standsStill">The move was planned from where the mount points (a turn; not a Find Home): after a wait
        /// it must still point there, or the run ends as <see cref="MountMoved"/>.</param>
        private async Task<long> ReadyToMoveAsync(Func<Task> prepare, bool standsStill, int gen, CancellationToken ct) {
            var began = Clock.GetTimestamp();
            Pointing? stood = null;
            var waited = false;
            while (true) {
                if (standsStill && !waited && PositionMayBeOld()) {
                    waited = true;
                    stood = await ReadPointingAsync(_profileStore.GetSiteSettings(), ct).ConfigureAwait(false);
                }
                var session = await WaitForLivePositionAsync(began, gen, ct).ConfigureAwait(false);
                if (waited) {
                    await ThrowIfMovedAsync(null, stood, began, gen, ct).ConfigureAwait(false);
                }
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

        /// <summary>Before a run's first frame. The checks of the start went by the daemon's status, which can show the position the
        /// driver connected with, and for some seconds longer than the driver does; somebody may have moved the mount since (the
        /// arrow pad, the hand controller). So the run waits for a mount that connected a moment ago and looks again, and ends as
        /// <see cref="MountMoved"/> when the mount is not where the start found it. A start at Home is looked at again however old
        /// the connection is: the status it went by may be from before the driver's first live answer.</summary>
        /// <param name="seenAtHome">Where the mount pointed in the status that said it was at Home; null when none did.</param>
        private async Task WaitBeforeRunAsync(Pointing? seenAtHome, SiteSettingsDto site, PolarAlignSettingsDto settings, int gen, CancellationToken ct) {
            var fromHome = !IsFromHere(settings);
            var mayBeOld = PositionMayBeOld();
            if (!mayBeOld && !(fromHome && _mount.GetInfo().CanFindHome)) {
                return;
            }
            var since = Clock.GetTimestamp();
            var stood = seenAtHome ?? (mayBeOld ? await ReadPointingAsync(site, ct).ConfigureAwait(false) : null);
            var tracked = _mount.GetInfo().TrackingEnabled; // it leaves Home by itself, with the sky
            await WaitForLivePositionAsync(since, gen, ct).ConfigureAwait(false);
            if (!fromHome || !_mount.GetInfo().CanFindHome) {
                await ThrowIfMovedAsync(null, stood, since, gen, ct).ConfigureAwait(false);
                return;
            }
            var atHome = await AskAtHomeAsync(ct).ConfigureAwait(false);
            if (atHome != true) {
                await ThrowIfMovedAsync(atHome, atHome == false && !tracked ? null : seenAtHome, since, gen, ct).ConfigureAwait(false);
            }
        }

        /// <summary>Ends the run as <see cref="MountMoved"/>, with no further turn, unless the driver says now that the mount points
        /// where it <paramref name="stood"/>. Null, there or from the driver, is no proof of that.</summary>
        private async Task ThrowIfMovedAsync(bool? atHome, Pointing? stood, long since, int gen, CancellationToken ct) {
            var stands = await ReadLivePointingAsync(_profileStore.GetSiteSettings(), gen, ct, stood).ConfigureAwait(false);
            if (!StandsWhereItStood(stood, stands, Clock.GetElapsedTime(since).TotalSeconds * SiderealDegPerSecond)) {
                LogMovedInMountWait(atHome, stood?.HaHours, stood?.DecDeg, stands?.HaHours, stands?.DecDeg);
                throw new RoutineFailedException(MountMoved, MountMovedMessage);
            }
        }

        /// <summary>Where the mount points, for a decision to turn it: from the driver, never from the daemon's status, and only
        /// from a connection old enough to be believed (<see cref="WaitForLivePositionAsync"/>). A failed reading is asked for
        /// again, for as long as the check after a turn asks (<see cref="TurnStopWindow"/>); null when none came. One without the
        /// pier side is asked for again too when <paramref name="stood"/>, to compare it with, has one, up to
        /// <see cref="PierSideTries"/> times in all: the position alone has to do then.</summary>
        private async Task<Pointing?> ReadLivePointingAsync(SiteSettingsDto site, int gen, CancellationToken ct, Pointing? stood = null) {
            var began = Clock.GetTimestamp();
            var asking = TimeSpan.Zero; // without the waits for the mount's connection to get old enough
            var sidesMissing = 0;
            while (true) {
                var session = await WaitForLivePositionAsync(began, gen, ct).ConfigureAwait(false);
                var asked = Clock.GetTimestamp();
                if (await ReadPointingAsync(site, ct, fromDriver: true).ConfigureAwait(false) is { } here && _motionControl.SessionEpoch == session
                        && (here.Side != PierSide.pierUnknown || stood is null or { Side: PierSide.pierUnknown } || ++sidesMissing == PierSideTries)) {
                    return here;
                }
                await Task.Delay(MountWaitPoll, Clock, ct).ConfigureAwait(false);
                ThrowIfRunEnded(gen);
                asking += Clock.GetElapsedTime(asked);
                if (asking >= TurnStopWindow) {
                    return null;
                }
            }
        }

        private const int PierSideTries = 3;

        private const string MountMovedMessage =
            "The mount may have been moved, so Ara did not turn it. Start Polar Align again.";

        [LoggerMessage(Level = LogLevel.Information, Message = "§45 polar-align: the mount connected a moment ago, and its driver may still answer with an old position — nothing moves before the connection is {Seconds:F0} s old")]
        private partial void LogWaitsForMount(double seconds);

        [LoggerMessage(Level = LogLevel.Warning, Message = "§45 polar-align: the mount connected again and again for {Seconds:F0} s — the run ends, nothing moved")]
        private partial void LogMountWaitGivenUp(double seconds);

        [LoggerMessage(Level = LogLevel.Warning, Message = "§45 polar-align: the mount is not where the run last saw it, now that its position can be believed (at Home: {AtHome}; HA {HaBefore:F3} h Dec {DecBefore:F2}° before, HA {HaNow:F3} h Dec {DecNow:F2}° now) — the run ends, no turn")]
        private partial void LogMovedInMountWait(bool? atHome, double? haBefore, double? decBefore, double? haNow, double? decNow);

        [LoggerMessage(Level = LogLevel.Information, Message = "§45 polar-align: the mount looks still, but it connected a moment ago and its driver may answer with an old position — stop sent again ({Sends} so far)")]
        private partial void LogStopOnYoungConnection(int sends);
    }
}
