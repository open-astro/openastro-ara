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
        /// <summary>The person took it away.</summary>
        NotWatching,
        /// <summary>None was selected since the daemon started. One that is remembered may still be on its way.</summary>
        NotSelected,
    }

    /// <summary>One poll. <paramref name="Unsafe"/> is the engine's own verdict: a source that is lost while it said
    /// "unsafe" counts.</summary>
    private sealed record Poll(bool Unsafe, SourceSays Monitor, SourceSays Station, IReadOnlyList<string> Reasons, DateTimeOffset? Since);

    private readonly IEquipmentSelectionStore? _remembered;
    private volatile Poll? _lastPoll;
    // Since when this spell of unsafe conditions lasts, a poll without a reading in it included. Guarded by _lock.
    private DateTimeOffset? _unsafeSince;

    /// <summary>The verdict of the last poll. "Safe" needs every source that watches to read safe, which is stricter than
    /// the engine: a station that is not back yet after a restart must not end an alarm that it started.</summary>
    public async Task<SafetyVerdictDto> GetVerdictAsync(CancellationToken ct) {
        if (_lastPoll is not { } poll) {
            return new SafetyVerdictDto(SafetyVerdictState.Unknown, [], null);
        }
        if (poll.Unsafe) {
            return new SafetyVerdictDto(SafetyVerdictState.Unsafe, poll.Reasons, poll.Since);
        }
        SourceSays[] sources = [
            await StillToComeAsync(poll.Monitor, DeviceType.SafetyMonitor, ct).ConfigureAwait(false),
            await StillToComeAsync(poll.Station, DeviceType.ObservingConditions, ct).ConfigureAwait(false),
        ];
        var state = sources.All(s => s is SourceSays.NotWatching) ? SafetyVerdictState.NotWatched
            : sources.All(s => s is SourceSays.NotWatching or SourceSays.Safe) ? SafetyVerdictState.Safe
            : SafetyVerdictState.Unknown;
        return new SafetyVerdictDto(state, [], null);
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

    // A connected station that gives none of the numbers is Unknown: right after its connect that is no answer yet.
    private static SourceSays StationSays(ObservingConditionsDto? station, bool gone, SafetyPoliciesDto? limits, bool? safe) =>
        !gone ? Says(safe)
        : limits is { WeatherTriggersEnabled: true } && station is null ? SourceSays.NotSelected
        : SourceSays.NotWatching;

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
