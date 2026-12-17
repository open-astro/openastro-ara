#region "copyright"

/*
    Copyright (c) 2026 Open Astro and the OpenAstro Ara contributors

    This file is part of OpenAstro Ara (forked from N.I.N.A.).

    This Source Code Form is subject to the terms of the Mozilla Public
    License, v. 2.0. If a copy of the MPL was not distributed with this
    file, You can obtain one at http://mozilla.org/MPL/2.0/.
*/

#endregion "copyright"

using OpenAstroAra.Server.Contracts;

namespace OpenAstroAra.Server.Services;

/// <summary>#1901 — the guider's <see cref="IBootConnect"/>: PHD2 is not on the device lifecycle module, so it keeps the
/// same two flags itself. The guider starts beside the daemon, or on another box that may be up later.</summary>
public sealed partial class GuiderService : IBootConnect {

    private bool _bootWait;      // guarded by _gate
    private bool _bootTryFailed; // guarded by _gate

    /// <summary>The record is not read: the active profile says where the guider is.</summary>
    public bool TryBootConnect(DiscoveredDeviceDto device) {
        lock (_gate) {
            // Every connect and disconnect moves the generation, so 0 is "nobody decided yet".
            if (_disposed || (!_bootWait && _connectGeneration != 0)) {
                return false;
            }
            if (!_bootWait) {
                _bootWait = true;
                _bootTryFailed = false;
            }
            BeginConnect(new GuiderConnectRequestDto(), supersedeRecovery: false, recoveringFor: null);
            return true;
        }
    }

    public EquipmentConnectionState? BootWaitState { get { lock (_gate) { return _bootWait && !_disposed ? _state : null; } } }

    public void StopBootWait() { lock (_gate) { _bootWait = false; } }

    // A boot try found no guider listening: Error, and the wait goes on. False when this is no boot try (any more).
    private bool EndBootTry(long generation) {
        lock (_gate) {
            if (!_bootWait || generation != _connectGeneration) {
                return false;
            }
            SetStateLocked(EquipmentConnectionState.Error);
            return true;
        }
    }
}
