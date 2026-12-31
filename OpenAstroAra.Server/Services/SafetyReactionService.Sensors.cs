#region "copyright"

/*
    Copyright (c) 2026 - present Open Astro contributors

    This Source Code Form is subject to the terms of the Mozilla Public
    License, v. 2.0. If a copy of the MPL was not distributed with this
    file, You can obtain one at http://mozilla.org/MPL/2.0/.
*/

#endregion "copyright"

using OpenAstroAra.Server.Contracts;
using OpenAstroAra.Server.Contracts.WsEvents;
using System;
using System.Collections.Generic;
using System.Text.Json.Nodes;
using System.Threading.Tasks;

namespace OpenAstroAra.Server.Services;

/// <summary>
/// #1901 — a source that last said "unsafe" and then gives no reading does not count as safe: a sensor of the weather
/// station that went over its limit, or the safety monitor. It counts until it reads safe, until the person disconnects it,
/// or until the weather limits are switched off. One that never said "unsafe" holds nothing, and a sensor that never gave
/// a number is skipped, as before.
/// </summary>
public sealed partial class SafetyReactionService {

    internal const string SourceSilentTitle = "Ara cannot tell whether it is safe";

    /// <summary>One failed read is no silence: the person hears of it after this many polls.</summary>
    private const int PollsUntilSilent = 3;

    // Touched by the poll alone. What the monitor and the station last said: true = safe, null = nothing yet, or the person
    // took the source away.
    private bool? _monitorSaid;
    private bool? _stationSaid;
    private readonly HashSet<string> _overLimit = new();
    /// <summary>The runs their word left paused on a rig without a dome: the next bad weather takes them in again.</summary>
    private volatile IReadOnlyCollection<Guid> _leftToThePerson = [];
    private int _silentPolls;
    private string? _toDisconnect;

    /// <summary>No source gives a reading, and none that said "unsafe" is only lost: the person took the last one away. That
    /// ends the hold, and Ara moves nothing by itself then. The reaction in hand, with its dome, ends first.</summary>
    private bool TheirWordCountsLocked() => !_reacting && _closing.IsCompleted
        && (_unsafeSince is not null || (_pausedRunIds.Count > 0 && _monitorSaid is null && _stationSaid is null));

    private async Task OnTheirWordAsync(IReadOnlyCollection<Guid> ids, UnsafeAction action) {
        await PublishAsync(WsEventCatalog.SafetySafe, new JsonObject()).ConfigureAwait(false); // it ends the alarm in the apps
        if (action is UnsafeAction.PauseAndPark || ids.Count > 0) { // no plan waits after another action
            await WaitForThePersonAsync(ids, DomeInTheWayOfAutoResume(), nothingWatches: true).ConfigureAwait(false);
        }
    }

    // Over = null: no number now. Needs: the Alpaca sensors the number comes from.
    private static IEnumerable<(string Sensor, bool? Over, string[] Needs)> ReadLimits(ObservingConditionsDto? weather, SafetyPoliciesDto policy) => [
        ("wind sensor", weather?.WindSpeedMs * 3.6 > policy.MaxWindKmh ? true : weather?.WindSpeedMs is null ? null : false, [nameof(IObservingConditionsDevice.WindSpeed)]),
        ("wind gust sensor", weather?.WindGustMs * 3.6 > policy.MaxWindKmh ? true : weather?.WindGustMs is null ? null : false, [nameof(IObservingConditionsDevice.WindGust)]),
        ("humidity sensor", weather?.HumidityPct is { } humidity ? humidity > policy.MaxHumidityPct : null, [nameof(IObservingConditionsDevice.Humidity)]),
        ("dew point or temperature sensor", weather?.TemperatureC - weather?.DewPointC is { } delta ? delta < policy.MinDewDeltaC : null,
            [nameof(IObservingConditionsDevice.Temperature), nameof(IObservingConditionsDevice.DewPoint)]),
    ];

    /// <summary>The sensors that last read over their limit and give no number now.</summary>
    /// <param name="limits">Null = the profile could not be read now: nothing is forgotten.</param>
    private List<string> SilentSinceOverTheLimit(ObservingConditionsDto? station, SafetyPoliciesDto? limits, bool stationGone) {
        if (stationGone) {
            _overLimit.Clear();
        }
        if (stationGone || limits is null) {
            return [.. _overLimit];
        }
        var silent = new List<string>();
        foreach (var (sensor, over, _) in ReadLimits(station is { State: EquipmentConnectionState.Connected } ? station : null, limits)) {
            if (over == true) {
                _overLimit.Add(sensor);
            } else if (over == false) {
                _overLimit.Remove(sensor);
            } else if (_overLimit.Contains(sensor)) {
                silent.Add(sensor);
            }
        }
        return silent;
    }

    // Told once for each source the person has to disconnect to go on.
    private async Task TellOfSilenceAsync(List<string> silent, bool? monitorSafe, bool? weatherSafe, bool? nowSafe, bool nothingElseIsUnsafe, UnsafeAction action) {
        bool planWaits; // it was safe already, and the automatic resume waits for a source that is lost
        lock (_lock) {
            planWaits = nowSafe is null && _unsafeSince is null && _pausedRunIds.Count > 0;
            nothingElseIsUnsafe &= action is UnsafeAction.PauseAndPark || _pausedRunIds.Count > 0; // no plan waits after another action
        }
        List<string> names = [.. silent];
        if (planWaits && _stationSaid is not null && weatherSafe is null) {
            names.Add("weather station");
        }
        var station = names.Count > 0;
        var monitor = monitorSafe is null && (_monitorSaid == false || (planWaits && _monitorSaid is not null));
        if (monitor) {
            names.Add("safety monitor");
        }
        var toDisconnect = (station, monitor) switch {
            (true, true) => "the station and the safety monitor",
            (true, false) => "the station",
            (false, true) => "the safety monitor",
            _ => null,
        };
        _silentPolls = toDisconnect is null || !nothingElseIsUnsafe ? 0 : toDisconnect == _toDisconnect ? _silentPolls + 1 : 1;
        _toDisconnect = toDisconnect;
        if (_silentPolls == PollsUntilSilent) {
            await NotifyQuietlyAsync(NotificationSeverity.Warning, SourceSilentTitle,
                $"The {string.Join(" and the ", names)} {(names.Count == 1 ? "gives" : "give")} no reading now, so Ara does not count it as safe and the plan waits. "
                + $"Look at the device. If you want to go on without it, disconnect {toDisconnect}.").ConfigureAwait(false);
        }
    }
}
