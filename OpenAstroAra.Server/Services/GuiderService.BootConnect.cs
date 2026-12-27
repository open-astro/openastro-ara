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
/// same fields itself. The guider starts beside the daemon, or on another box that may be up later.</summary>
public sealed partial class GuiderService : IBootConnect {

    private bool _bootWait;      // guarded by _gate
    private bool _bootTryFailed; // guarded by _gate
    private long _bootTry;       // guarded by _gate: the connect generation of the last boot try
    private GuiderConnectRequestDto? _connectAfterTry; // guarded by _gate: a connect asked for during that try, sent if it fails

    // Both under _gate. One Error from the first failed try to the end of the wait, as in the lifecycle module.
    private bool WaitsForGuiderLocked => _bootWait && _bootTryFailed;
    private EquipmentConnectionState ToldStateLocked => WaitsForGuiderLocked ? EquipmentConnectionState.Error : _state;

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
            if (_state is not (EquipmentConnectionState.Connecting or EquipmentConnectionState.Connected)) {
                BeginConnect(new GuiderConnectRequestDto(), supersedeRecovery: false, recoveringFor: null);
                _bootTry = _connectGeneration;
            }
            return true;
        }
    }

    public EquipmentConnectionState? BootWaitState { get { lock (_gate) { return _bootWait && !_disposed ? _state : null; } } }

    public void StopBootWait() {
        lock (_gate) {
            if (_bootWait && !_disposed) {
                _ = DisconnectAsync(null, CancellationToken.None);
            }
        }
    }

    // A boot try found no guider listening: it failed. False when this is no boot try (any more).
    private bool EndBootTry(long generation) {
        lock (_gate) {
            if (generation != _connectGeneration || generation != _bootTry) {
                return false;
            }
            FailConnectLocked();
            return true;
        }
    }

    // Caller holds _gate. The connect under way failed. One that was asked for while a boot try ran goes out now: that
    // try may have looked before the guider was up.
    private void FailConnectLocked() {
        if (_connectAfterTry is { } asked && !_disposed) {
            _state = EquipmentConnectionState.Disconnected; // nobody hears of it: BeginConnect says Connecting again
            BeginConnect(asked, supersedeRecovery: false, recoveringFor: null);
        } else {
            SetStateLocked(EquipmentConnectionState.Error);
        }
    }
}
