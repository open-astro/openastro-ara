#region "copyright"

/*
    Copyright (c) 2026 Open Astro and the OpenAstro Ara contributors

    This file is part of OpenAstro Ara (forked from N.I.N.A.).

    This Source Code Form is subject to the terms of the Mozilla Public
    License, v. 2.0. If a copy of the MPL was not distributed with this
    file, You can obtain one at http://mozilla.org/MPL/2.0/.
*/

#endregion "copyright"

using Newtonsoft.Json;
using OpenAstroAra.Core.Utility;
using System;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Equipment.Equipment.MyGuider.PHD2 {

    /// <summary><c>get_cooler_status</c> → <c>{coolerOn, temperature}</c> plus <c>{setpoint, power}</c> when on.</summary>
    public class Phd2CoolerStatus {

        [JsonProperty(PropertyName = "coolerOn")]
        public bool CoolerOn { get; set; }

        [JsonProperty(PropertyName = "temperature")]
        public double? Temperature { get; set; }

        [JsonProperty(PropertyName = "setpoint")]
        public double? Setpoint { get; set; }
    }

    public class Phd2CoolerStatusResponse : PhdMethodResponse {
        public Phd2CoolerStatus? result { get; set; }
    }

    // Guide darks (the Checklist's Guiding step): the guider keeps one dark library per profile, at the frame size
    // of the binning it was built at. Ara builds one per binning it may guide with, so it needs to set the binning
    // for a build and to know whether the camera is cooled.
    public sealed partial class PHD2Guider {

        /// <summary>The guide camera's cooler setpoint when its cooler is on, or null (no cooler, cooler off, or a
        /// guider that cannot say). Never throws for a camera without a cooler.</summary>
        public async Task<double?> GetCoolerSetpointAsync(CancellationToken ct) {
            ct.ThrowIfCancellationRequested();
            if (!Connected) {
                return null;
            }
            var response = await SendMessage<Phd2CoolerStatusResponse>(new Phd2GetCoolerStatus(), notifyOnError: false).ConfigureAwait(false);
            if (response.error != null || response.result is not { CoolerOn: true } status) {
                return null;
            }
            return status.Setpoint ?? status.Temperature;
        }

        /// <summary>Set the guide camera's binning. The guider takes <c>set_profile_setup</c> only with its
        /// equipment off, so this disconnects it, sends the binning and connects it again. Returns the binning the
        /// guider runs at afterwards (null when it cannot say): a camera that cannot bin answers 1.</summary>
        public async Task<int?> SetCameraBinningAsync(int binning, CancellationToken ct) {
            if (binning is < 1 or > 4) {
                throw new ArgumentOutOfRangeException(nameof(binning), binning, "binning must be 1..4.");
            }
            ct.ThrowIfCancellationRequested();
            if (!Connected) {
                throw new InvalidOperationException("guider is not connected");
            }
            await DisconnectPHD2Equipment(ct).ConfigureAwait(false);
            var setup = new Phd2SetProfileSetup { Parameters = new Phd2ProfileSetupParameter { CameraBinning = binning } };
            var response = await SendMessage<GenericPhdMethodResponse>(setup, EquipmentRpcTimeoutMs, notifyOnError: false).ConfigureAwait(false);
            if (response.error != null) {
                Logger.Warning($"Phd2 - set_profile_setup camera_binning={binning} refused: {response.error.message}");
            }
            if (!await EnsurePHD2EquipmentConnected().ConfigureAwait(false)) {
                throw new GuiderRpcException("set_connected", -1, "The guider could not connect its camera again after the binning change.");
            }
            return await GetCameraBinningAsync(ct).ConfigureAwait(false);
        }
    }
}
