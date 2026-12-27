#region "copyright"

/*
    Copyright (c) 2026 - present Open Astro contributors

    This Source Code Form is subject to the terms of the Mozilla Public
    License, v. 2.0. If a copy of the MPL was not distributed with this
    file, You can obtain one at http://mozilla.org/MPL/2.0/.
*/

#endregion "copyright"

using OpenAstroAra.Server.Contracts;
using System.Collections.Generic;
using System.Linq;
using System.Threading.Tasks;

namespace OpenAstroAra.Server.Services;

/// <summary>
/// #1901 — a sensor that went over its limit and then gives no number does not count as safe: the last thing it said was
/// "unsafe". It counts until it reads within its limit, until the person disconnects the station, or until the weather
/// limits are switched off. A sensor that never gave a number is skipped, as before.
/// </summary>
public sealed partial class SafetyReactionService {

    internal const string SensorSilentTitle = "Still unsafe — a weather sensor does not answer";
    internal const string ResumedWithoutTheStationTitle = "Sequence resumed without the weather station";

    /// <summary>One failed read is no silence: the person hears of it after this many polls.</summary>
    private const int PollsUntilSilent = 3;

    // Touched by the poll alone.
    private readonly HashSet<string> _overLimit = new();
    private int _silentPolls;
    private bool _toldOfSilence;

    /// <summary>Not a reading but the person's word stands for "safe" now (<see cref="WithThePersonsWord"/>).</summary>
    private volatile bool _theirWord;

    /// <summary>"To go on without it, disconnect the station": the person did, and no other source is left. Their word then
    /// counts as safe until a source gives a reading; else the plan would wait for ever.</summary>
    private bool? WithThePersonsWord(bool? nowSafe, bool nothingWatches) {
        if (nowSafe is not null) {
            _toldOfSilence = _silentPolls >= PollsUntilSilent; // they were asked, and nothing else read unsafe
        }
        _theirWord = nowSafe is null && nothingWatches && _toldOfSilence;
        return _theirWord ? true : nowSafe;
    }

    // Over = null: no number now.
    private static IEnumerable<(string Sensor, bool? Over)> ReadLimits(ObservingConditionsDto? weather, SafetyPoliciesDto policy) => [
        ("wind sensor", weather?.WindSpeedMs * 3.6 > policy.MaxWindKmh ? true : weather?.WindSpeedMs is null ? null : false),
        ("wind gust sensor", weather?.WindGustMs * 3.6 > policy.MaxWindKmh ? true : weather?.WindGustMs is null ? null : false),
        ("humidity sensor", weather?.HumidityPct is { } humidity ? humidity > policy.MaxHumidityPct : null),
        ("dew point or temperature sensor", weather?.TemperatureC - weather?.DewPointC is { } delta ? delta < policy.MinDewDeltaC : null),
    ];

    /// <summary>The sensors that last read over their limit and give no number now.</summary>
    /// <param name="limits">The policy while its weather limits are on and the person has not disconnected the station, else null.</param>
    private List<string> SilentSinceOverTheLimit(ObservingConditionsDto? station, SafetyPoliciesDto? limits) {
        if (limits is null) {
            _overLimit.Clear();
            return [];
        }
        var silent = new List<string>();
        foreach (var (sensor, over) in ReadLimits(station is { State: EquipmentConnectionState.Connected } ? station : null, limits)) {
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

    private async Task TellOfSilentSensorsAsync(List<string> silent, bool nothingElseIsUnsafe) {
        _silentPolls = silent.Count > 0 && nothingElseIsUnsafe ? _silentPolls + 1 : 0;
        if (_silentPolls == PollsUntilSilent) {
            await NotifyQuietlyAsync(NotificationSeverity.Warning, SensorSilentTitle,
                $"The {string.Join(" and the ", silent)} went over the limit and gives no reading now, so Ara does not count it as safe and the plan waits. "
                + "Look at the weather station. If you want to go on without it, disconnect the station.").ConfigureAwait(false);
        }
    }
}
