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
    /// Find Home's own bound then stands as before.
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

        /// <summary>One Find Home's watch: reads the mount beside the wait, one read at a time, and never holds the wait up.</summary>
        private sealed class HomeTrip(PolarAlignService svc) {
            private readonly PolarAlignHomeWatch _watch = new();
            private readonly DateTimeOffset _sentAt = svc.Clock.GetUtcNow();
            private Task<MountReading?>? _read;
            private long _readBegan = svc.Clock.GetTimestamp();

            /// <summary>Takes a finished read, starts the next when it is due. True when the mount stood still too long.</summary>
            public bool Stalled(CancellationToken ct) {
                var stalled = false;
                if (_read is { IsCompleted: true } done) {
                    _read = null;
                    if (svc._mount.GetInfo().AtHome) {
                        _watch.Reset();
                    } else if (svc.Clock.GetElapsedTime(_readBegan) <= HomeReadSlow) {
                        var reading = done.Result;
                        stalled = _watch.Stalled(UntrustedForStillness(reading, _sentAt) ? null : reading);
                    }
                }
                if (_read is null && svc.Clock.GetElapsedTime(_readBegan) >= HomeReadEvery) {
                    _readBegan = svc.Clock.GetTimestamp();
                    _read = svc.ReadOnTheWayHomeAsync(ct);
                }
                return stalled;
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
