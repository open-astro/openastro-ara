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

namespace OpenAstroAra.Equipment.Equipment.MyGuider.PHD2 {

    // §42.2 structured equipment-fault signal from openastro-guider's EquipmentDisconnected event (#57).
    // Distinct from PHD2ConnectionLost: the guide LINK is still up (the daemon is alive and self-
    // reconnecting), so this is a guiding-degraded condition, not a link drop — the session reacts per
    // the on_guider_lost policy but stays Connected (no §63.3 recovery). The paired EquipmentReconnected
    // event is the device's recovery signal (#1191): it closes the fault's §42.5 row and tells the user,
    // but drives no reaction and never re-arms the one-shot (a flapping device must not re-trigger
    // skip/abort per cycle).
    public sealed partial class PHD2Guider {

        /// <summary>Raised when the daemon reports a device disconnect (e.g. the guide camera dropped).
        /// A guiding-degraded fault — the guide link itself is still up.</summary>
        public event EventHandler<EquipmentFaultEventArgs>? EquipmentFault;

        /// <summary>Raised when the daemon reports a device it had lost is back (the guide camera
        /// reconnected) — the recovery signal for the matching <see cref="EquipmentFault"/>.</summary>
        public event EventHandler<EquipmentReconnectedEventArgs>? EquipmentReconnected;

        /// <summary>#1871 — raised when the guider's quick reconnect of a dropped device ended without it: the
        /// <see cref="EquipmentFault"/> before it goes on, with this event's reason. The guider keeps trying slowly.</summary>
        public event EventHandler<EquipmentReconnectFailedEventArgs>? EquipmentReconnectFailed;

        private void RaiseEquipmentReconnectFailed(string deviceType, int attempts, string reason) =>
            EquipmentReconnectFailed?.Invoke(this, new EquipmentReconnectFailedEventArgs(deviceType, attempts, reason));

        // The guider lost its camera and has not said it is back. The guide or dither request that ends with the drop
        // is then no message of its own.
        private volatile bool _cameraDropped;

        private static bool IsCamera(string? deviceType) =>
            string.IsNullOrWhiteSpace(deviceType) || deviceType.Equals("camera", StringComparison.OrdinalIgnoreCase);

        private void RaiseEquipmentFault(string deviceType, string reason, bool reconnecting) =>
            EquipmentFault?.Invoke(this, new EquipmentFaultEventArgs(deviceType, reason, reconnecting));

        private void RaiseEquipmentReconnected(string deviceType) =>
            EquipmentReconnected?.Invoke(this, new EquipmentReconnectedEventArgs(deviceType));
    }

    /// <summary><see cref="LoopFrame"/> is the frame's number in the guider's loop, or null for a calibration step (always
    /// a new picture). A star search on a stopped loop sends its last picture again, with the same number: only a second,
    /// different number proves the camera sends pictures.</summary>
    public sealed class GuiderFrameEventArgs(int? loopFrame) : EventArgs {
        public int? LoopFrame { get; } = loopFrame;
    }

    /// <summary>A daemon-reported device reconnect (#1191) — the device named in an earlier
    /// <see cref="EquipmentFaultEventArgs"/> is back.</summary>
    public sealed class EquipmentReconnectedEventArgs(string deviceType) : EventArgs {
        public string DeviceType { get; } = deviceType;
    }

    /// <summary>A quick reconnect that ended without the device (#1871): how many tries, and the guider's reason.</summary>
    public sealed class EquipmentReconnectFailedEventArgs(string deviceType, int attempts, string reason) : EventArgs {
        public string DeviceType { get; } = deviceType;
        public int Attempts { get; } = attempts;
        public string Reason { get; } = reason;
    }

    /// <summary>A daemon-reported device disconnect (§42.2). <see cref="Reconnecting"/> means the daemon
    /// is attempting a throttled auto-reconnect (which it may silently abandon — guider#66).</summary>
    public sealed class EquipmentFaultEventArgs(string deviceType, string reason, bool reconnecting) : EventArgs {
        public string DeviceType { get; } = deviceType;
        public string Reason { get; } = reason;
        public bool Reconnecting { get; } = reconnecting;
    }
}
