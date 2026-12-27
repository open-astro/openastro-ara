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
using System;
using System.Diagnostics.CodeAnalysis;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Server.Services {

    /// <summary>
    /// The watch on the mount's Find Home (<see cref="PolarAlignHomeWatch"/>): a mount that stands still on the way ends the
    /// run about 15 s after the command, not after the minutes Find Home is given. Readings that prove nothing end nothing:
    /// Find Home's own bound then stands as before. A mount that stands still at Home looks the same, and the daemon's own status
    /// can be many seconds behind it on a slow link, so the driver is asked before the run ends.
    /// </summary>
    public sealed partial class PolarAlignService {

        /// <summary>The <c>polar_align.error</c> reason when the mount stood still on its way Home.</summary>
        internal const string HomeStalled = "home_stalled";

        internal const string HomeStalledMessage =
            "the mount stood still on its way Home, so Ara stopped it. Check its power and that nothing blocks it, "
            + "send it Home from the mount controls, then start again";

        /// <summary>How often the watch reads the mount's position on the way Home.</summary>
        private static readonly TimeSpan HomeReadEvery = TimeSpan.FromMilliseconds(1500);

        /// <summary>A read that took longer says too little about when the mount stood there.</summary>
        private static readonly TimeSpan HomeReadSlow = TimeSpan.FromSeconds(3);

        /// <summary>Tracking off before Find Home: a mount that ignores the command would otherwise go on following the sky,
        /// and its readings would look like those of a driver that repeats itself. Best effort; the measurement after Home
        /// turns tracking on again, and a mount that went Home stands still anyway.</summary>
        private void TrackingOffForHome(int gen) {
            if (_mount.GetInfo().TrackingEnabled && TryMarkTrackingTouched(gen)) {
                TrackingOffBestEffort("going home");
            }
        }

        /// <summary>One Find Home's watch: reads the mount beside the wait, one read at a time, and never holds the wait up. When the
        /// readings show a mount that stands still, the driver is asked whether it is at Home. Only a no proves the stall. After a
        /// yes the watch starts afresh, and Find Home's own next look ends the trip: to leave it behind here would send the mount
        /// a stop. With no answer the driver is asked again after the next reading.</summary>
        private sealed class HomeTrip(PolarAlignService svc) {
            private readonly PolarAlignHomeWatch _watch = new();
            private readonly DateTimeOffset _sentAt = svc.Clock.GetUtcNow();
            private Task<MountReading?>? _read;
            private long _readBegan = svc.Clock.GetTimestamp();
            private bool _still;
            private Task<bool?>? _atHome;

            /// <summary>Takes a finished read, starts the next when it is due. True when the mount stood still too long, and not at
            /// Home.</summary>
            public bool Stalled(CancellationToken ct) {
                if (_read is { IsCompleted: true } done) {
                    _read = null;
                    if (svc._mount.GetInfo().AtHome) {
                        IsHome();
                    } else if (svc.Clock.GetElapsedTime(_readBegan) <= HomeReadSlow && done.Result is { } reading && !UntrustedForStillness(reading, _sentAt)) {
                        _still = _watch.Stalled(reading);
                    }
                    if (_still) {
                        _atHome ??= svc.AskAtHomeAsync(ct);
                    }
                }
                if (_atHome is { IsCompleted: true } asked) {
                    _atHome = null;
                    if (asked.Result == false && _still) {
                        return true;
                    }
                    if (asked.Result == true) {
                        IsHome();
                    }
                }
                if (_read is null && svc.Clock.GetElapsedTime(_readBegan) >= HomeReadEvery) {
                    _readBegan = svc.Clock.GetTimestamp();
                    _read = svc.ReadOnTheWayHomeAsync(ct);
                }
                return false;
            }

            private void IsHome() {
                _watch.Reset();
                _still = false;
            }
        }

        /// <summary>Whether the mount is at Home, asked of the driver now; null when it gave no answer within
        /// <see cref="TurnReadTimeout"/>.</summary>
        [SuppressMessage("Design", "CA1031:Do not catch general exception types",
            Justification = "No answer proves nothing: the watch asks again.")]
        private async Task<bool?> AskAtHomeAsync(CancellationToken ct) {
            try {
                return await _motionControl.ReadAtHomeNowAsync(ct).WaitAsync(TurnReadTimeout, ct).ConfigureAwait(false);
            } catch (Exception) {
                return null;
            }
        }

        [SuppressMessage("Design", "CA1031:Do not catch general exception types",
            Justification = "A read that fails proves nothing: the watch goes on, and Find Home's own bound stands.")]
        private async Task<MountReading?> ReadOnTheWayHomeAsync(CancellationToken ct) {
            try {
                return await _motionControl.ReadNowAsync(ct).ConfigureAwait(false);
            } catch (Exception) {
                return null;
            }
        }

        [LoggerMessage(EventId = 4606, Level = LogLevel.Error, Message = "§45 polar-align: the mount stood still for {Seconds:F0} s on its way Home — the run ends (home_stalled)")]
        private partial void LogHomeStalled(double seconds);
    }
}
