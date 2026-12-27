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

namespace OpenAstroAra.Equipment.Equipment.MyGuider.PHD2.PhdEvents {

    /// <summary>
    /// #1871 — openastro-guider's <c>EquipmentReconnectFailed</c>: its quick reconnect of a dropped camera ended
    /// without the camera. It goes on trying slowly by itself and sends <c>EquipmentReconnected</c> once the camera
    /// is back. <c>device_type</c> is always <c>"camera"</c> today.
    /// </summary>
    public class PhdEventEquipmentReconnectFailed : PhdEvent {

        [JsonProperty(PropertyName = "device_type")]
        public string DeviceType { get; set; } = string.Empty;

        [JsonProperty(PropertyName = "attempts")]
        public int Attempts { get; set; }

        [JsonProperty(PropertyName = "reason")]
        public string Reason { get; set; } = string.Empty;
    }
}
