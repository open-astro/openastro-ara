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
using OpenAstroAra.Equipment.Equipment.MyGuider.PHD2;
using System;
using System.Globalization;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Server.Services {

    /// <summary>#2440 — the guider takes one picture at a time and refuses the next one meanwhile. The other picture can be
    /// Ara's check of a dropped camera, or one that the guider takes for itself. Polar Align waits for it to end: a refusal
    /// comes in milliseconds, so without the wait all tries of a point are gone before the camera is free.</summary>
    public sealed partial class PolarAlignService {

        /// <summary>How long Polar Align waits for a busy guide camera. For one measurement it is the sum of its waits: the mount
        /// tracks meanwhile, at most 0.25° of RA. That is not in the tracking its turns are checked for
        /// (<see cref="MeasurementSecondsEstimate"/>), which already allows for twice the photos and a slow turn: counted there, it
        /// would refuse repeat tests from here that are safe today. In the live loop it counts from the last picture the guider
        /// took.</summary>
        internal static readonly TimeSpan MaxCameraBusyWait = TimeSpan.FromSeconds(60);

        // How much of MaxCameraBusyWait is used. The run task's own.
        private TimeSpan _cameraBusyWaited;

        /// <summary>Asks the guider for a frame, and again while it takes another picture: to the caller it is one try. Once
        /// <see cref="MaxCameraBusyWait"/> is used up, a busy guider is asked once, and the frame fails like any that the guider
        /// does not take.</summary>
        /// <param name="asking">Runs before each ask.</param>
        private async Task CaptureOnceFreeAsync(IGuideCaptureLink guider, int exposureMs, int? binning, string frameId, bool live, int gen,
                Action asking, CancellationToken ct) {
            var before = _cameraBusyWaited;
            long? since = null;
            while (true) {
                asking();
                try {
                    await guider.CaptureFrameAsync(exposureMs, binning, ct).ConfigureAwait(false);
                    if (live) {
                        _cameraBusyWaited = TimeSpan.Zero;
                    }
                    return;
                } catch (GuiderRpcException ex) when (ex.CameraBusy) {
                    if (since is null) {
                        since = Clock.GetTimestamp();
                        LogCameraBusy(frameId, (MaxCameraBusyWait - before).TotalSeconds);
                    }
                    _cameraBusyWaited = before + Clock.GetElapsedTime(since.Value);
                    if (_cameraBusyWaited >= MaxCameraBusyWait) {
                        throw new InvalidOperationException(string.Create(CultureInfo.InvariantCulture,
                            $"The guide camera was busy with another picture for {MaxCameraBusyWait.TotalSeconds:0} seconds. Check that nothing else uses it, then start again."), ex);
                    }
                }
                await Task.Delay(GuideCameraLoss.Poll, Clock, ct).ConfigureAwait(false);
                ThrowIfStoppedFromOutside(gen);
                await RenewLeaseAsync(ct).ConfigureAwait(false);
            }
        }

        [LoggerMessage(EventId = 4645, Level = LogLevel.Information, Message = "§45 polar-align: the guide camera takes another picture, so frame {FrameId} waits for it, at most {LimitSeconds:F0} s (#2440)")]
        private partial void LogCameraBusy(string frameId, double limitSeconds);
    }
}