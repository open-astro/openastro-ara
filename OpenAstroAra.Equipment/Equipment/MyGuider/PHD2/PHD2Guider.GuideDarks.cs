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
using System.Collections.Generic;
using System.Linq;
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

    /// <summary><c>cancel_dark_build</c> (no params) → <c>{cancelling}</c>: true when a dark build was running (its own call
    /// then fails with <see cref="PHD2Guider.DarkBuildCancelledText"/>), false when none was. Guiders up to 3.1.0 do not
    /// have it.</summary>
    public class Phd2CancelDarkBuild : Phd2Method {
        public override string Method => "cancel_dark_build";
    }

    public class Phd2CancelDarkBuildResult {

        [JsonProperty(PropertyName = "cancelling")]
        public bool Cancelling { get; set; }
    }

    public class Phd2CancelDarkBuildResponse : PhdMethodResponse {
        public Phd2CancelDarkBuildResult? result { get; set; }
    }

    // Guide darks (the Checklist's Guiding step): the guider keeps one dark library per profile, at the frame size
    // of the binning it was built at. Ara builds one per binning it may guide with, so it needs to set the binning
    // for a build and to know whether the camera is cooled.
    public sealed partial class PHD2Guider {

        /// <summary>The error text of a dark build that <c>cancel_dark_build</c> ended.</summary>
        public const string DarkBuildCancelledText = "dark build cancelled";

        /// <summary>The error code of a call that got no answer (<see cref="SendMessage{T}"/>), as when the link dropped in it.</summary>
        public const int NoAnswerCode = -1;

        /// <summary>JSON-RPC: the guider does not know the command.</summary>
        public const int MethodNotFoundCode = -32601;

        /// <summary>Ask the guider to end the dark build in progress. True: one was running and ends now; false: none was
        /// running; null: the guider did not say, as every guider up to 3.1.0, which does not know the command.</summary>
        public async Task<bool?> CancelDarkBuildAsync(CancellationToken ct) {
            ct.ThrowIfCancellationRequested();
            if (!Connected) {
                return null;
            }
            var response = await SendMessage<Phd2CancelDarkBuildResponse>(new Phd2CancelDarkBuild(), LiveRpcTimeoutMs, notifyOnError: false)
                .ConfigureAwait(false);
            return response.error != null ? null : response.result?.Cancelling;
        }

        /// <summary>The exposures (ms) the guider offers, rising: a dark build captures each one between its bounds. Empty when
        /// the guider does not say.</summary>
        public async Task<IReadOnlyList<int>> GetExposureDurationsAsync(CancellationToken ct) {
            ct.ThrowIfCancellationRequested();
            if (!Connected) {
                return [];
            }
            var response = await SendMessage<Phd2IntListResponse>(new Phd2GetExposureDurations(), LiveRpcTimeoutMs, notifyOnError: false)
                .ConfigureAwait(false);
            return response.error != null || response.result is null ? [] : response.result.Where(ms => ms > 0).Distinct().Order().ToList();
        }

        /// <summary>The guide exposure the guider uses now (ms), or null when it does not say.</summary>
        public async Task<int?> GetExposureMsAsync(CancellationToken ct) {
            ct.ThrowIfCancellationRequested();
            if (!Connected) {
                return null;
            }
            var response = await SendMessage<GetExposureResponse>(new Phd2GetExposure(), LiveRpcTimeoutMs, notifyOnError: false).ConfigureAwait(false);
            return response.error != null ? null : response.result;
        }

        /// <summary>Set the guide exposure (ms); a value below zero is the guider's automatic exposure.</summary>
        public async Task SetExposureMsAsync(int exposureMs, CancellationToken ct) {
            ct.ThrowIfCancellationRequested();
            var response = await SendMessage(new Phd2SetExposure { Parameters = new int[] { exposureMs } }).ConfigureAwait(false);
            if (response.error != null) {
                throw new GuiderRpcException("set_exposure", -1, response.error.ToString());
            }
        }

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

        /// <summary>The guider's own name for no noise reduction.</summary>
        public const string NoNoiseReduction = "None";

        /// <summary>The filter the guider runs over every frame ("None", "2x2 Mean" or "3x3 Median"), or null when it does
        /// not say (an older build).</summary>
        public async Task<string?> GetNoiseReductionAsync(CancellationToken ct) {
            ct.ThrowIfCancellationRequested();
            if (!Connected) {
                return null;
            }
            var response = await SendMessage<GenericPhdMethodResponse>(new Phd2NamedGetter("get_noise_reduction"), LiveRpcTimeoutMs, notifyOnError: false).ConfigureAwait(false);
            return response.error == null ? response.result as string : null;
        }

        /// <summary>Set that filter; false when the guider did not take it.</summary>
        public async Task<bool> SetNoiseReductionAsync(string method) {
            var response = await SendMessage<GenericPhdMethodResponse>(
                new Phd2NamedSetter("set_noise_reduction", new() { ["method"] = method }), LiveRpcTimeoutMs, notifyOnError: false).ConfigureAwait(false);
            return response.error == null;
        }
    }
}
