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
using System;

namespace OpenAstroAra.Server.Services;

/// <summary>
/// The per-device half of the §42.3 second channel: a <see cref="DeviceHealthTracker"/> plus the
/// standing <c>degraded</c> fault it published. Its one user is <see cref="DeviceLifecycle{TDevice}"/> (ADR 0011
/// rule 2: no device class holds its own copy). Not synchronized — the module calls it under its gate, like the probe.
/// </summary>
internal sealed class DeviceHealthWatch {
    private readonly DeviceType _deviceType;
    private readonly IEquipmentFaultSink? _faults;
    private readonly int _threshold;
    private readonly DeviceHealthTracker _tracker;
    private EquipmentFaultEvent? _degradedFault; // the standing fault to resolve when the reads come back

    public DeviceHealthWatch(DeviceType deviceType, IEquipmentFaultSink? faults,
            int threshold = DeviceHealthTracker.DefaultThreshold, TimeProvider? clock = null) {
        _deviceType = deviceType;
        _faults = faults;
        _threshold = threshold;
        _tracker = new DeviceHealthTracker(threshold, clock);
    }

    /// <summary>The pace of the regular ticks. A streak must last about as long as its reads take at this
    /// pace (3 s for 3 reads at 2 s; a quarter is left for timer jitter), so a real outage is reported on the
    /// same tick as before and a burst of extra ticks reports nothing sooner.</summary>
    public TimeSpan RefreshPeriod { set => _tracker.MinDuration = value * (_threshold - 1) * 0.75; }

    /// <summary>One call per refresh tick with the essential read's outcome. Publishes the
    /// <c>degraded</c> fault once when the streak is long enough and the <c>recovered</c>
    /// action on the first good read afterwards.</summary>
    public void Observe(bool ok, string? reason, DiscoveredDeviceDto? device) {
        switch (_tracker.Observe(ok, reason)) {
            case HealthVerdict.BecameDegraded: {
                var fault = new EquipmentFaultEvent(_deviceType, device?.UniqueId, device?.Name,
                    EquipmentFaultKind.Degraded,
                    $"still answers its connection probe but its runtime read has failed {_tracker.FailureStreak} ticks in a row: {_tracker.LastReason ?? "unknown error"}",
                    DateTimeOffset.UtcNow);
                _degradedFault = fault;
                _faults?.Publish(fault);
                break;
            }
            case HealthVerdict.Recovered: {
                var fault = _degradedFault;
                _degradedFault = null;
                if (fault is not null) {
                    _faults?.Recovered(fault);
                }
                break;
            }
        }
    }

    /// <summary>A fresh session (connect / disconnect / trip) starts clean. A degraded episode that
    /// was standing ends here too — resolved as recovered, so its §42.5 row does not seed the chip
    /// amber again on the next relaunch (a disconnect fires no reconnect hook; a row left behind by
    /// a daemon restart is closed by the next connect's reconnect hook instead).</summary>
    public void Reset() {
        _tracker.Reset();
        var fault = _degradedFault;
        _degradedFault = null;
        if (fault is not null) {
            _faults?.Recovered(fault);
        }
    }
}
