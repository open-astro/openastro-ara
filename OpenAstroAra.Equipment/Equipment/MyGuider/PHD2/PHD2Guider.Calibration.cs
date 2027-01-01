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
using System;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Equipment.Equipment.MyGuider.PHD2 {

    /// <summary>The guider's stored mount calibration (<c>get_calibration_data</c>): the RA and Dec
    /// axis angles on the camera (degrees), the guide rates (px/s), the parities and the declination it
    /// was taken at. <c>Calibrated</c> false means the rest is stale or absent. <c>PierSide</c> is the
    /// side of the pier it was taken on ("East" or "West"), null when the guider did not know it.</summary>
    public sealed record GuiderCalibrationData(
        bool Calibrated,
        double? XAngleDeg,
        double? YAngleDeg,
        double? XRatePxPerSec,
        double? YRatePxPerSec,
        string? XParity,
        string? YParity,
        double? DeclinationDeg,
        string? PierSide = null);

    /// <summary>A calibration as the guider held it the moment it completed, with the side of the pier the mount was on
    /// ("East" or "West"), read from the mount because guider 2.2 does not say.</summary>
    public sealed record MeasuredGuiderCalibration(GuiderCalibrationData Data, string? MountSide);

    public partial class PHD2Guider {

        /// <summary>#1364 — the stored calibration, or null when the guider is not connected or did not
        /// answer. <c>get_calibration_data</c> reports rates in px/ms × 1000 (px/s) and angles in degrees.</summary>
        public async Task<GuiderCalibrationData?> GetCalibrationDataAsync(CancellationToken ct) {
            ct.ThrowIfCancellationRequested();
            if (!Connected) {
                return null;
            }
            // The calibration view polls this once a second; a guider without a mount defined refuses it,
            // which is expected and handled here — never an inbox Error (#1366's lesson).
            var resp = await SendMessage<GenericPhdMethodResponse>(new Phd2GetCalibrationData(), LiveRpcTimeoutMs, notifyOnError: false).ConfigureAwait(false);
            if (resp?.error != null || resp?.result is not JObject cal) {
                return null;
            }
            static double? Num(JObject o, string key) =>
                o[key] is JToken t && t.Type is JTokenType.Float or JTokenType.Integer && double.IsFinite(t.Value<double>()) ? t.Value<double>() : null;
            return new GuiderCalibrationData(
                Calibrated: cal["calibrated"]?.Type == JTokenType.Boolean && cal["calibrated"]!.Value<bool>(),
                XAngleDeg: Num(cal, "xAngle"),
                YAngleDeg: Num(cal, "yAngle"),
                XRatePxPerSec: Num(cal, "xRate"),
                YRatePxPerSec: Num(cal, "yRate"),
                XParity: cal["xParity"]?.ToString(),
                YParity: cal["yParity"]?.ToString(),
                DeclinationDeg: Num(cal, "declination"),
                PierSide: cal["pierSide"]?.Type == JTokenType.String && cal["pierSide"]!.Value<string>() is "East" or "West"
                    ? cal["pierSide"]!.Value<string>() : null);
        }

        /// <summary>#1716: put back the calibration saved in the guider's profile. False when nothing was
        /// saved, or the guider is too old to know the call.</summary>
        public async Task<bool> RestoreCalibrationAsync(CancellationToken ct) {
            ct.ThrowIfCancellationRequested();
            if (!Connected) {
                return false;
            }
            var response = await SendMessage<BooleanPhdMethodResponse>(new Phd2RestoreCalibration(), LiveRpcTimeoutMs, notifyOnError: false).ConfigureAwait(false);
            return response?.error is null && (response?.result ?? false);
        }

        /// <summary>#1589: set "Meridian flip reverses Dec" on the running guider. It is read at the next flip of
        /// a calibration, so guiding that runs now is not changed. Throws with the reason when the guider did not take it.</summary>
        public async Task SetFlipReversesDecAsync(bool reverses, CancellationToken ct) {
            ct.ThrowIfCancellationRequested();
            RequireConnectedForLive();
            var response = await SendMessage<GenericPhdMethodResponse>(
                new Phd2NamedSetter("set_mount_options", new() { ["CalFlipRequiresDecFlip"] = reverses }), LiveRpcTimeoutMs, notifyOnError: false).ConfigureAwait(false);
            ThrowOnError("set_mount_options", response);
        }

        // #2518 — one Dec guide mode on its way at a time. A push reads the mode inside it, so a push that was built before the
        // profile's mode changed does not send the old one after it. The innermost lock: only the one RPC runs under it.
        [System.Diagnostics.CodeAnalysis.SuppressMessage("Usage", "CA2213:Disposable fields should be disposed",
            Justification = "As _startGate: a send still running at Dispose releases it, and it holds no wait handle.")]
        private readonly SemaphoreSlim _decModeGate = new(1, 1);

        private async Task<GenericPhdMethodResponse> SendProfileDecModeAsync(CancellationToken ct) {
            await _decModeGate.WaitAsync(ct).ConfigureAwait(false);
            try {
                return await SendMessage<GenericPhdMethodResponse>(DecModeMessage(profileService.ActiveProfile.GuiderSettings), LiveRpcTimeoutMs, notifyOnError: false).ConfigureAwait(false);
            } finally {
                _decModeGate.Release();
            }
        }

        private static Phd2SetDecGuideMode DecModeMessage(OpenAstroAra.Profile.Interfaces.IGuiderSettings guider) =>
            new() { Parameters = new() { Mode = MapDecGuideMode(guider.DecGuideMode) } };

        /// <summary>#2518: set the Dec guide mode (Ara's word for it) on the running guider. Throws with the reason when the
        /// guider did not take it.</summary>
        public async Task SetDecGuideModeAsync(string mode, CancellationToken ct) {
            ct.ThrowIfCancellationRequested();
            RequireConnectedForLive();
            var message = new Phd2SetDecGuideMode { Parameters = new() { Mode = MapDecGuideMode(mode) } };
            await _decModeGate.WaitAsync(ct).ConfigureAwait(false);
            try {
                ThrowOnError(message.Method, await SendMessage<GenericPhdMethodResponse>(message, LiveRpcTimeoutMs, notifyOnError: false).ConfigureAwait(false));
            } finally {
                _decModeGate.Release();
            }
        }

        /// <summary>Dither in RA only (or not) on the running guider (<c>set_dither_settings</c> RaOnly). With a one-way Dec
        /// guide mode a dither the "wrong" way in Dec cannot be guided back, so PHD2 advises RA-only dither then.</summary>
        public async Task SetDitherRaOnlyAsync(bool raOnly, CancellationToken ct) {
            ct.ThrowIfCancellationRequested();
            RequireConnectedForLive();
            var response = await SendMessage<GenericPhdMethodResponse>(
                new Phd2NamedSetter("set_dither_settings", new() { ["RaOnly"] = raOnly }), LiveRpcTimeoutMs).ConfigureAwait(false);
            ThrowOnError("set_dither_settings", response);
        }

        /// <summary>The guider's calibration step, ms (<c>get_profile_setup</c> calibration_duration); null when it does not say.</summary>
        public async Task<int?> GetCalibrationStepMsAsync(CancellationToken ct) {
            ct.ThrowIfCancellationRequested();
            if (!Connected) {
                return null;
            }
            var token = (await ReadProfileSetupAsync().ConfigureAwait(false))?["calibration_duration"];
            return token is { Type: JTokenType.Integer or JTokenType.Float } && token.Value<double>() > 0
                ? (int)Math.Round(token.Value<double>()) : null;
        }

        /// <summary>The guider's calibration distance, px (<c>get_profile_setup</c> calibration_distance); null when it does not say.</summary>
        public async Task<int?> GetCalibrationDistancePxAsync(CancellationToken ct) {
            ct.ThrowIfCancellationRequested();
            if (!Connected) {
                return null;
            }
            var token = (await ReadProfileSetupAsync().ConfigureAwait(false))?["calibration_distance"];
            return token is { Type: JTokenType.Integer or JTokenType.Float } && token.Value<double>() > 0
                ? (int)Math.Round(token.Value<double>()) : null;
        }

        /// <summary>The Guiding step: set the calibration step, ms (<c>set_profile_setup</c> calibration_duration). As the
        /// binning, the guider takes it only with its equipment disconnected: refused (<see cref="GuiderBusyException"/>)
        /// while guiding, otherwise the equipment is released, the step written and the equipment reconnected.</summary>
        public async Task SetCalibrationStepMsAsync(int ms, CancellationToken ct) {
            ArgumentOutOfRangeException.ThrowIfLessThan(ms, 50);
            ArgumentOutOfRangeException.ThrowIfGreaterThan(ms, 60000);
            ct.ThrowIfCancellationRequested();
            if (!Connected) {
                throw new InvalidOperationException("guider is not connected");
            }
            var state = State;
            if (state == PhdAppState.GUIDING || state == PhdAppState.CALIBRATING || state == PhdAppState.LOSTLOCK || state == PhdAppState.PAUSED) {
                throw new GuiderBusyException("The calibration step is set with the guider's equipment disconnected: stop guiding first.");
            }
            await DisconnectPHD2Equipment(ct).ConfigureAwait(false);
            var response = await SendMessage(new Phd2SetProfileSetup { Parameters = new() { CalibrationDuration = ms } }).ConfigureAwait(false);
            var reconnected = await EnsurePHD2EquipmentConnected().ConfigureAwait(false);
            if (response.error != null) {
                throw new GuiderRpcException("set_profile_setup", -1, response.error.ToString());
            }
            if (!reconnected) {
                throw new GuiderRpcException("set_connected", -1, "the calibration step was set, but the guider's equipment did not reconnect.");
            }
            await SetPixelScale().ConfigureAwait(false);
        }

        /// <summary>The command that sets the binning: a refusal of it (<see cref="GuiderRpcException.RpcMethod"/>) is the guider's
        /// answer to the change; one of <c>set_connected</c> says only that its equipment did not come back.</summary>
        public const string ProfileSetupSetter = "set_profile_setup";

        /// <summary>The Guiding step: set the guide camera's binning (<c>set_profile_setup</c> camera_binning). The guider
        /// takes it only with its equipment disconnected, so it is refused (<see cref="GuiderBusyException"/>) while guiding;
        /// otherwise the equipment is released, the binning written and the equipment reconnected. The next calibration
        /// is made at the new binning. Returns the binning the guider runs at afterwards (null when it cannot say): a
        /// camera that cannot bin answers 1. An answer that did not come, so that the binning is not known, throws with
        /// <see cref="NoAnswerCode"/>; a refusal throws with the guider's own code.</summary>
        /// <param name="notifyOnError">false for a try that is made again and again: it posts no notification.</param>
        public async Task<int?> SetCameraBinningAsync(int binning, CancellationToken ct, bool notifyOnError = true) {
            ArgumentOutOfRangeException.ThrowIfLessThan(binning, 1);
            ct.ThrowIfCancellationRequested();
            if (!Connected) {
                throw new InvalidOperationException("guider is not connected");
            }
            var state = State;
            if (state == PhdAppState.GUIDING || state == PhdAppState.CALIBRATING || state == PhdAppState.LOSTLOCK || state == PhdAppState.PAUSED) {
                throw new GuiderBusyException("The guide camera's binning is set with the guider's equipment disconnected: stop guiding first.");
            }
            var disconnectError = await DisconnectPHD2Equipment(notifyOnError, ct).ConfigureAwait(false);
            var response = await SendMessage<GenericPhdMethodResponse>(
                new Phd2SetProfileSetup { Parameters = new() { CameraBinning = binning } }, notifyOnError: notifyOnError).ConfigureAwait(false);
            var connectError = await ConnectPHD2Equipment(notifyOnError).ConfigureAwait(false);
            // A guider that did not get the disconnect, or did not make it, refuses the binning for that alone.
            if (response.error != null && disconnectError != null) {
                throw new GuiderRpcException("set_connected", disconnectError.code, disconnectError.message);
            }
            if (connectError != null && (response.error is null || connectError.code == NoAnswerCode)) {
                throw new GuiderRpcException("set_connected", connectError.code, "the guider's equipment did not reconnect after the change of binning.");
            }
            ThrowOnError(ProfileSetupSetter, response);
            await SetPixelScale().ConfigureAwait(false);
            return await GetCameraBinningAsync(ct, noAnswerThrows: true).ConfigureAwait(false);
        }

        /// <summary>Drop the stored calibration so the next guide start calibrates again.</summary>
        public async Task ClearCalibrationAsync(CancellationToken ct) {
            ct.ThrowIfCancellationRequested();
            RequireConnectedForLive();
            var response = await SendMessage<GenericPhdMethodResponse>(
                new Phd2ClearCalibration { Parameters = new object[] { "Mount" } }, LiveRpcTimeoutMs).ConfigureAwait(false);
            ThrowOnError("clear_calibration", response);
            ResetCalibrationRun();
        }
    }
}
