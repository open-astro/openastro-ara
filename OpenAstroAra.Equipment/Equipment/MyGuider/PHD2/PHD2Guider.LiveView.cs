#region "copyright"

/*
    Copyright (c) 2026 Open Astro and the OpenAstro Ara contributors

    This file is part of OpenAstro Ara (forked from N.I.N.A.).

    This Source Code Form is subject to the terms of the Mozilla Public
    License, v. 2.0. If a copy of the MPL was not distributed with this
    file, You can obtain one at http://mozilla.org/MPL/2.0/.
*/

#endregion "copyright"

using Newtonsoft.Json.Linq;
using OpenAstroAra.Equipment.Equipment.MyGuider.PHD2.PhdEvents;
using System;
using System.Collections.Generic;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Equipment.Equipment.MyGuider.PHD2 {

    /// <summary>
    /// #1364 (epic item 1) — the live guide-camera view's RPCs. Each wrapper throws
    /// <see cref="InvalidOperationException"/> when the guider is not connected and
    /// <see cref="GuiderRpcException"/> when the guider refuses, the same contract as the polar-align
    /// wrappers, so the daemon's endpoint layer maps them to 409 / 422 the same way.
    /// </summary>
    public partial class PHD2Guider {

        /// <summary>The live view's bound on each guider RPC: a guider that stops answering costs one
        /// poll, not a minute.</summary>
        public const int LiveRpcTimeoutMs = 5000;

        private void RequireConnectedForLive() {
            if (!Connected) {
                throw new InvalidOperationException("guider is not connected");
            }
        }

        private static void ThrowOnError(string method, PhdMethodResponse response) {
            if (response.error != null) {
                throw new GuiderRpcException(method, response.error.code, response.error.message);
            }
        }

        /// <summary>The guide camera's frame size in pixels, or null when the camera is not connected to
        /// the guider (the guider answers that with an error, which is not a fault of ours) or has no frame
        /// yet (it answers [0, 0]; #1730).</summary>
        public async Task<(int Width, int Height)?> GetCameraFrameSizeAsync(CancellationToken ct) {
            ct.ThrowIfCancellationRequested();
            RequireConnectedForLive();
            var response = await SendMessage<Phd2IntListResponse>(new Phd2GetCameraFrameSize(), LiveRpcTimeoutMs, notifyOnError: false).ConfigureAwait(false);
            if (response.error != null || response.result is not { Count: 2 } size || size[0] <= 0 || size[1] <= 0) {
                return null;
            }
            return (size[0], size[1]);
        }

        /// <summary>The binning the guider runs its camera at, or null when it can't say, as while its camera is not
        /// connected. A guider without <c>get_camera_binning</c> is taken for 1. With <paramref name="noAnswerThrows"/>, no
        /// answer at all throws (<see cref="NoAnswerCode"/>).</summary>
        public async Task<int?> GetCameraBinningAsync(CancellationToken ct, bool noAnswerThrows = false) {
            ct.ThrowIfCancellationRequested();
            RequireConnectedForLive();
            var response = await SendMessage<Phd2IntResponse>(new Phd2NamedGetter("get_camera_binning"), LiveRpcTimeoutMs, notifyOnError: false).ConfigureAwait(false);
            if (noAnswerThrows && response.error is { code: NoAnswerCode }) {
                ThrowOnError("get_camera_binning", response);
            }
            if (response.error is { code: MethodNotFoundCode }) {
                return 1;
            }
            return response.error == null && response.result is > 0 ? response.result : null;
        }

        /// <summary>The locked star's position, or null when none is locked. Quiet: no star is the
        /// normal answer while stopped, never an inbox error (the live view polls it).</summary>
        public async Task<LockPosition?> GetLockPositionQuietlyAsync(CancellationToken ct) {
            ct.ThrowIfCancellationRequested();
            RequireConnectedForLive();
            var response = await SendMessage<GetLockPositionResponse>(new Phd2GetLockPosition(), LiveRpcTimeoutMs, notifyOnError: false).ConfigureAwait(false);
            return response.error == null && response.result is { Count: 2 } p ? new LockPosition(p[0], p[1]) : null;
        }

        /// <summary>Half-size of the star search box, in guide pixels.</summary>
        public async Task<int?> GetSearchRegionAsync(CancellationToken ct) {
            ct.ThrowIfCancellationRequested();
            RequireConnectedForLive();
            var response = await SendMessage<Phd2IntResponse>(new Phd2GetSearchRegion(), LiveRpcTimeoutMs, notifyOnError: false).ConfigureAwait(false);
            return response.error != null ? null : response.result;
        }

        /// <summary>Whether the guider tracks several stars (its multi-star mode).</summary>
        public async Task<bool?> GetMultiStarEnabledAsync(CancellationToken ct) {
            ct.ThrowIfCancellationRequested();
            RequireConnectedForLive();
            var response = await SendMessage<Phd2GuiderOptionsResponse>(new Phd2GetGuiderOptions(), LiveRpcTimeoutMs, notifyOnError: false).ConfigureAwait(false);
            if (response.error == null && response.result?.MultiStarEnabled is bool fromOptions) {
                return fromOptions;
            }
            // openastro-guider 2.1.0's get_guider_options answers FastRecenter, AutoSelDownsample and
            // TolerateJumps only; the flag lives in get_profile_setup (multistar_enabled), which the
            // guider answers whether or not its equipment is connected. Without this the dialog's
            // Multi-star / Single star chip never showed (2026-10-18).
            var token = (await ReadProfileSetupAsync().ConfigureAwait(false))?["multistar_enabled"];
            return token?.Type == JTokenType.Boolean ? token.Value<bool>() : null;
        }

        /// <summary>The guider's <c>get_profile_setup</c> result object; null when the guider refuses or
        /// answers anything but an object (it answers whether or not its equipment is connected).</summary>
        private async Task<JObject?> ReadProfileSetupAsync() {
            var setup = await SendMessage<GenericPhdMethodResponse>(new Phd2NamedGetter("get_profile_setup", new Dictionary<string, object>()), LiveRpcTimeoutMs, notifyOnError: false).ConfigureAwait(false);
            if (setup.error != null || setup.result is null) {
                return null;
            }
            return JToken.FromObject(setup.result) as JObject;
        }

        /// <summary>Lock on the star nearest (<paramref name="x"/>, <paramref name="y"/>) frame pixels —
        /// a tap on the live picture. The guider must be looping or guiding to have an image.</summary>
        public async Task SetLockPositionAsync(double x, double y, CancellationToken ct) {
            ct.ThrowIfCancellationRequested();
            RequireConnectedForLive();
            // Positional params [x, y, exact]: exact false lets the guider snap to the nearest star,
            // which is what a tap on a picture wants.
            var request = new Phd2SetLockPosition { Parameters = new object[] { x, y, false } };
            var response = await SendMessage<GenericPhdMethodResponse>(request, LiveRpcTimeoutMs).ConfigureAwait(false);
            ThrowOnError("set_lock_position", response);
        }

        /// <summary>Let the guider pick its best star in the current frame (<c>find_star</c>) and answer where
        /// it locked. The guider refuses (no image yet, no usable star) in its own words.</summary>
        public async Task<LockPosition> FindStarAsync(CancellationToken ct) {
            ct.ThrowIfCancellationRequested();
            RequireConnectedForLive();
            var response = await SendMessage<GetLockPositionResponse>(new Phd2FindStar(), LiveRpcTimeoutMs).ConfigureAwait(false);
            ThrowOnError("find_star", response);
            return response.result is { Count: 2 } p
                ? new LockPosition(p[0], p[1])
                : throw new GuiderRpcException("find_star", 1, "the guider found no usable star");
        }

        public async Task DeselectStarAsync(CancellationToken ct) {
            ct.ThrowIfCancellationRequested();
            RequireConnectedForLive();
            var response = await SendMessage<GenericPhdMethodResponse>(new Phd2DeselectStar(), LiveRpcTimeoutMs).ConfigureAwait(false);
            ThrowOnError("deselect_star", response);
            // PHD2 sends no event for a deselect: the next LoopingExposures reads Looping again.
            _starSelectedWhileLooping = false;
            if (AppState?.State == PhdAppState.SELECTED) {
                AppState = new PhdEventAppState() { State = PhdAppState.LOOPING };
            }
        }

        /// <summary>Start looping exposures (no guiding) so the live view has frames to show and a star
        /// can be chosen. The guider's camera and mount are connected first when they are not: a guider
        /// whose equipment is disconnected answers <c>loop</c> with "could not start looping" (seen
        /// 2026-10-16 after a session's equipment had been dropped), which tells the user nothing.</summary>
        /// <param name="notifyOnError">false when the caller asks again by itself: a refusal is then no message.</param>
        public async Task LoopAsync(CancellationToken ct, bool notifyOnError = true) {
            ct.ThrowIfCancellationRequested();
            RequireConnectedForLive();
            if (!await EnsurePHD2EquipmentConnected(notifyOnError).ConfigureAwait(false)) {
                throw new GuiderRpcException("loop", 1, "the guider could not connect its camera and mount — check Settings → Guider");
            }
            var response = await SendMessage<GenericPhdMethodResponse>(new Phd2Loop(), LiveRpcTimeoutMs, notifyOnError).ConfigureAwait(false);
            ThrowOnError("loop", response);
        }

        /// <summary>#1364 item 5 — the guider's own graph history (<c>get_guide_history</c>, newest last,
        /// up to <paramref name="maxPoints"/> 1..400) as its raw JSON result, or null when the guider has
        /// none (not guiding yet) or is not connected.</summary>
        public async Task<Newtonsoft.Json.Linq.JObject?> GetGuideHistoryAsync(int maxPoints, CancellationToken ct) {
            ct.ThrowIfCancellationRequested();
            if (!Connected) {
                return null;
            }
            var request = new Phd2NamedGetter("get_guide_history", new() { ["max_points"] = Math.Clamp(maxPoints, 1, 400) });
            // Read on every client connect; a guider that has not guided yet has no graph and refuses it —
            // expected and handled, never an inbox Error.
            var response = await SendMessage<GenericPhdMethodResponse>(request, LiveRpcTimeoutMs, notifyOnError: false).ConfigureAwait(false);
            if (response.error != null || response.result is null) {
                return null;
            }
            return Newtonsoft.Json.Linq.JToken.FromObject(response.result) as Newtonsoft.Json.Linq.JObject;
        }

        /// <summary>Stop looping (or guiding) — the guider's Stop button.</summary>
        public async Task StopCaptureAsync(CancellationToken ct) {
            ct.ThrowIfCancellationRequested();
            RequireConnectedForLive();
            _stoppedByAra = true;
            var response = await SendMessage<GenericPhdMethodResponse>(new Phd2StopCapture(), LiveRpcTimeoutMs).ConfigureAwait(false);
            ThrowOnError("stop_capture", response);
        }
    }
}
