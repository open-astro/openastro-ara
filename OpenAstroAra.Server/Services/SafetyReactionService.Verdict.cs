#region "copyright"

/*
    Copyright (c) 2026 - present Open Astro contributors

    This Source Code Form is subject to the terms of the Mozilla Public
    License, v. 2.0. If a copy of the MPL was not distributed with this
    file, You can obtain one at http://mozilla.org/MPL/2.0/.
*/

#endregion "copyright"

using OpenAstroAra.Server.Contracts;
using System;
using System.Collections.Generic;
using System.Linq;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Server.Services;

/// <summary>
/// #2467 — what the last poll found, for an app that was away and missed the events. It only reports: the poll alone
/// starts a reaction.
/// </summary>
public sealed partial class SafetyReactionService {

    private enum SourceSays {
        /// <summary>No reading, or not enough of one.</summary>
        Unknown,
        Safe,
        Unsafe,
        /// <summary>The person took it away, or it is a station that lacks every sensor the limits need.</summary>
        NotWatching,
        /// <summary>None was selected since the daemon started. One that is remembered may still be on its way.</summary>
        NotSelected,
    }

    /// <summary>One poll. <paramref name="Unread"/>: the sensors of the limits that make the station unknown.</summary>
    private sealed record Poll(SourceSays Monitor, SourceSays Station, IReadOnlyList<string> Unread);

    private readonly IEquipmentSelectionStore? _remembered;
    // Guarded by _lock. The reasons are those of the last unsafe poll.
    private Poll? _lastPoll;
    private IReadOnlyList<string> _unsafeReasons = [];

    /// <summary>The verdict of the last poll. It is unsafe for as long as the engine holds conditions unsafe, a reaction that
    /// still runs included: no event says "safe" before that, and none would say "unsafe" again. "Safe" needs every source
    /// that watches to read safe, and every sensor of a limit that the station does not lack. That is stricter than the
    /// engine: a station that is not back yet after a restart, or came back with its wind sensor broken, must not end an
    /// alarm that it started.</summary>
    public async Task<SafetyVerdictDto> GetVerdictAsync(CancellationToken ct) {
        Poll? poll;
        lock (_lock) {
            if (_unsafeSince is { } since) {
                return new SafetyVerdictDto(SafetyVerdictState.Unsafe, _unsafeReasons, since);
            }
            poll = _lastPoll;
        }
        if (poll is null) {
            return new SafetyVerdictDto(SafetyVerdictState.Unknown, [], null);
        }
        SourceSays[] sources = [
            await StillToComeAsync(poll.Monitor, DeviceType.SafetyMonitor, ct).ConfigureAwait(false),
            await StillToComeAsync(poll.Station, DeviceType.ObservingConditions, ct).ConfigureAwait(false),
        ];
        var state = sources.All(s => s is SourceSays.NotWatching) ? SafetyVerdictState.NotWatched
            : sources.All(s => s is SourceSays.NotWatching or SourceSays.Safe) ? SafetyVerdictState.Safe
            : SafetyVerdictState.Unknown;
        return new SafetyVerdictDto(state, [.. poll.Unread.Select(sensor => sensor + " gives no reading")], null);
    }

    private async Task<SourceSays> StillToComeAsync(SourceSays source, DeviceType type, CancellationToken ct) {
        if (source is not SourceSays.NotSelected) {
            return source;
        }
        try {
            var remembered = _remembered is null ? [] : (await _remembered.ReadRememberedAsync(ct).ConfigureAwait(false)).Devices;
            return remembered.Any(d => d.Type == type) ? SourceSays.Unknown : SourceSays.NotWatching;
        } catch (RememberedEquipmentUnreadableException) {
            return SourceSays.Unknown;
        }
    }

    private static SourceSays MonitorSays(SafetyMonitorDto? monitor, bool gone, bool? safe) =>
        gone ? monitor is null ? SourceSays.NotSelected : SourceSays.NotWatching : Says(safe);

    /// <summary>A sensor that fails, or was not read yet, makes the station unknown, also when its others read fine. One that
    /// the station lacks does not count: no wait brings it.</summary>
    private SourceSays StationSays(ObservingConditionsDto? station, bool gone, SafetyPoliciesDto? limits, bool? safe, out List<string> unread) {
        unread = [];
        if (gone) {
            return limits is { WeatherTriggersEnabled: true } && station is null ? SourceSays.NotSelected : SourceSays.NotWatching;
        }
        if (safe == false) {
            return SourceSays.Unsafe;
        }
        if (station is not { State: EquipmentConnectionState.Connected } || limits is null) {
            return SourceSays.Unknown;
        }
        unread = [.. ReadLimits(station, limits).Where(l => l.Over is null && !l.Needs.Any(_weather!.Lacks)).Select(l => l.Sensor)];
        return unread.Count > 0 ? SourceSays.Unknown : safe is null ? SourceSays.NotWatching : SourceSays.Safe;
    }

    private static SourceSays Says(bool? safe) => safe switch { true => SourceSays.Safe, false => SourceSays.Unsafe, null => SourceSays.Unknown };

    private static List<string> UnsafeReasons(bool monitorUnsafe, IReadOnlyList<string> breaches) =>
        monitorUnsafe ? ["safety monitor reports unsafe", .. breaches] : [.. breaches];

    /// <summary>The sources that said "unsafe" and give no reading now.</summary>
    private IEnumerable<string> LostReasons(bool? monitorSafe, IReadOnlyList<string> silentSensors) {
        if (monitorSafe is null && _monitorSaid == false) {
            yield return "safety monitor reported unsafe and gives no reading now";
        }
        foreach (var sensor in silentSensors) {
            yield return sensor + " was over its limit and gives no reading now";
        }
    }
}
