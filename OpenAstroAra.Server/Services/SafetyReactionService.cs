#region "copyright"

/*
    Copyright (c) 2026 - present Open Astro contributors

    This Source Code Form is subject to the terms of the Mozilla Public
    License, v. 2.0. If a copy of the MPL was not distributed with this
    file, You can obtain one at http://mozilla.org/MPL/2.0/.
*/

#endregion "copyright"

using Microsoft.Extensions.Hosting;
using Microsoft.Extensions.Logging;
using Microsoft.Extensions.Logging.Abstractions;
using OpenAstroAra.Equipment.Interfaces.Mediator;
using OpenAstroAra.Server.Contracts;
using OpenAstroAra.Server.Contracts.Refusals;
using OpenAstroAra.Server.Contracts.WsEvents;
using System;
using System.Collections.Generic;
using System.Diagnostics.CodeAnalysis;
using System.Globalization;
using System.Linq;
using System.Text.Json;
using System.Text.Json.Nodes;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Server.Services;

/// <summary>
/// §35.4 safety-reaction engine. Polls the connected Alpaca SafetyMonitor and, on a
/// safe→unsafe transition, executes the profile's <c>safety_policies.on_unsafe</c>
/// action: <c>ignore</c> (notify only), <c>park_only</c> (stop guiding + park, the
/// sequence untouched), <c>pause_and_park</c> (pause active runs at the instruction
/// boundary + stop guiding + park, then close the dome once the mount reads parked — the default), or <c>abort_and_park</c>. The
/// <c>safety.unsafe</c> WS event fires BEFORE the action per §35.4 so WILMA can raise
/// its alarm modal while the daemon reacts. When conditions turn safe again and the
/// engine paused the runs itself, <c>auto_resume_when_safe</c> + <c>resume_delay_min</c>
/// drive the resume: unpark → wait for the mount to report unparked → tracking on →
/// release exactly the runs this engine paused, and with a dome only while that reads fully open. A <c>PausedAwaitingUser</c> run is
/// never auto-resumed, and an automated action never counts as §58.12 user activity.
/// </summary>
public sealed partial class SafetyReactionService : IHostedService, IDisposable {

    private readonly ISafetyMonitorService? _safetyMonitor;
    private readonly IObservingConditionsService? _weather;
    private readonly IProfileStore? _profiles;
    private readonly Func<ISequencerService?>? _sequencerResolver;
    private readonly TargetRecenter? _recenter;
    private readonly IGuiderService? _guider;
    private readonly ITelescopeService? _telescope;
    private readonly INotificationService? _notifications;
    private readonly IWsBroadcaster? _ws;
    // #1689 — an unsafe reaction wins over following the mount.
    private readonly Func<DomeFollower?>? _domeFollower;
    // #2066, #2142 — the park stops every routine that holds the mount (Rig Occupancy) and the Polar Aligner first.
    private readonly RigOccupancy? _occupancy;
    private readonly IPolarAlignerService? _polarAligner;
    private readonly ILogger<SafetyReactionService> _logger;

    private readonly object _lock = new();
    private Timer? _timer;
    // null = unknown (monitor disconnected / never read). A disconnect is neither
    // safe nor unsafe: it cancels a pending auto-resume but takes no new action.
    private bool? _lastSafe;
    // Non-empty exactly while a pause_and_park reaction of OURS is outstanding —
    // the run ids the engine paused, i.e. the only runs auto-resume may release.
    private readonly List<Guid> _pausedRunIds = new();
    // Since when conditions are unsafe: set when an unsafe reaction starts, and
    // null once the engine no longer holds them unsafe. That takes a genuine
    // safe reading, after a reaction that still runs, or the person who took the
    // sources away. A transient monitor read fault resets _lastSafe to unknown, and
    // without this latch the next unsafe reading (unknown→unsafe) would re-fire
    // the whole reaction — pause/park commands + a fresh Critical notification —
    // on every read hiccup of a persistently-unsafe flaky driver (#731 round-2).
    private DateTimeOffset? _unsafeSince;
    // Single-flight: reactions and resumes run on background tasks; a poll tick
    // never starts a second one while the first is still executing.
    private bool _reacting;
    // What the sources said last, a poll without a reading left out: the reaction asks for it when it ends.
    private bool _lastReadSafe;
    [SuppressMessage("Usage", "CA2213:Disposable fields should be disposed",
        Justification = "Owned by the auto-resume countdown task, which disposes its local reference in a finally after nulling this field; disposing here would race that owner (the UnattendedShutdownService._ladderCts pattern).")]
    private CancellationTokenSource? _resumeCountdown;
    private readonly HostGoingDown? _goingDown;
    // The in-flight auto-resume countdown task; kept so the launch site has an
    // owner for the task (and tests can await it via TickAsync-driven flows).
    private Task? _resumeWorker;
    internal Task ResumeWorker { get { lock (_lock) { return _resumeWorker ?? Task.CompletedTask; } } }
    private bool _disposed;

    /// <summary>§42.2 — true while this engine owns the rig: an unsafe reaction is latched, it
    /// holds paused runs, or an auto-resume countdown is running. The star-lost recovery defers
    /// to it (the sky is not the guider's to judge while the safety monitor says unsafe, and a
    /// pause safety adopted is safety's to release).</summary>
    internal bool IsHoldingRig {
        get {
            lock (_lock) {
                return _unsafeSince is not null || _pausedRunIds.Count > 0 || _resumeCountdown is not null;
            }
        }
    }

    // ─── test seams (the UnattendedShutdownService knob pattern) ───
    /// <summary>§35.4 poll cadence; production 10 s, tests compress it.</summary>
    internal TimeSpan PollInterval { get; set; } = TimeSpan.FromSeconds(10);
    /// <summary>Maps the profile's resume_delay_min to the actual delay; tests compress it.</summary>
    internal Func<int, TimeSpan> ResumeDelayFromMinutes { get; set; } = m => TimeSpan.FromMinutes(Math.Max(0, m));
    /// <summary>Bound on the wait for the mount to report unparked before runs resume.</summary>
    internal TimeSpan UnparkTimeout { get; set; } = TimeSpan.FromSeconds(90);
    /// <summary>Bound on the pre-release re-center (capture→solve→slew iterates for minutes on a
    /// slow rig); expiry degrades to the resume-with-verify-pointing warning, never a stuck release.</summary>
    internal TimeSpan RecenterTimeout { get; set; } = TimeSpan.FromMinutes(10);
    /// <summary>Cadence of the unpark read-back poll inside <see cref="UnparkTimeout"/>.</summary>
    internal TimeSpan UnparkPollInterval { get; set; } = TimeSpan.FromSeconds(2);
    /// <summary>#2066, #2142 — how long the park waits for each routine that holds the mount, and the Polar Aligner, to
    /// stop first. A routine that hangs must not hold the park back: the park also counts as a stop, so the routine starts
    /// no move after it.</summary>
    internal TimeSpan StopRoutinesBeforeParkTimeout { get; set; } = TimeSpan.FromSeconds(10);

    public SafetyReactionService(
            ISafetyMonitorService? safetyMonitor = null,
            IObservingConditionsService? weather = null,
            IProfileStore? profiles = null,
            Func<ISequencerService?>? sequencerResolver = null,
            IGuiderService? guider = null,
            ITelescopeService? telescope = null,
            INotificationService? notifications = null,
            IWsBroadcaster? ws = null,
            ILogger<SafetyReactionService>? logger = null,
            Func<ICenteringService?>? centeringResolver = null,
            TargetRecenter? recenter = null,
            Func<DomeFollower?>? domeFollower = null,
            RigOccupancy? occupancy = null,
            IPolarAlignerService? polarAligner = null,
            HostGoingDown? goingDown = null,
            Func<IDomePort?>? dome = null,
            Func<long>? emergencyStops = null,
            Func<bool>? shutdownLadderRuns = null,
            Func<FaultReactionService?>? faults = null,
            IEquipmentSelectionStore? remembered = null) {
        _faults = faults;
        _remembered = remembered;
        _goingDown = goingDown;
        _dome = dome;
        _emergencyStops = emergencyStops;
        _shutdownLadderRuns = shutdownLadderRuns;
        _domeFollower = domeFollower;
        _occupancy = occupancy;
        _polarAligner = polarAligner;
        _safetyMonitor = safetyMonitor;
        _weather = weather;
        _profiles = profiles;
        _sequencerResolver = sequencerResolver;
        _guider = guider;
        _telescope = telescope;
        _notifications = notifications;
        _ws = ws;
        _logger = logger ?? NullLogger<SafetyReactionService>.Instance;
        // The ONE re-center implementation (TargetRecenter) is shared with the §38.10 resume
        // refinement and the §42.2 star-lost recovery; tests that only pass a resolver get a
        // private one over it.
        _recenter = recenter ?? (centeringResolver is null ? null : new TargetRecenter(centeringResolver, profiles));
    }

    // ─── pure decision helpers (unit-tested sim-free) ───

    internal enum Transition { None, BecameUnsafe, BecameSafe }

    /// <summary>
    /// Classifies one poll observation against the previous one. First-ever
    /// observation of unsafe (prev unknown) counts as BecameUnsafe — a monitor
    /// that connects during rain must trigger the reaction, not wait for a
    /// flap. First observation of safe is None (nothing to react to, nothing
    /// to resume). An unknown <paramref name="now"/> (disconnect) is None:
    /// losing the monitor is not evidence conditions changed.
    /// </summary>
    internal static Transition ClassifyTransition(bool? prev, bool? now) => (prev, now) switch {
        (_, null) => Transition.None,
        (null or true, false) => Transition.BecameUnsafe,
        (false, true) => Transition.BecameSafe,
        _ => Transition.None,
    };

    internal enum UnsafeAction { Ignore, ParkOnly, PauseAndPark, AbortAndPark }

    /// <summary>
    /// Maps the profile's snake_case on_unsafe token. An unrecognized token maps
    /// to the default <c>pause_and_park</c> (fail toward protecting the gear; the
    /// mapping is logged so a typo'd profile is visible, never silently inert).
    /// </summary>
    internal static UnsafeAction ParseAction(string? token) => token switch {
        "ignore" => UnsafeAction.Ignore,
        "park_only" => UnsafeAction.ParkOnly,
        "abort_and_park" => UnsafeAction.AbortAndPark,
        "pause_and_park" => UnsafeAction.PauseAndPark,
        _ => UnsafeAction.PauseAndPark,
    };

    internal static string ActionToken(UnsafeAction action) => action switch {
        UnsafeAction.Ignore => "ignore",
        UnsafeAction.ParkOnly => "park_only",
        UnsafeAction.AbortAndPark => "abort_and_park",
        _ => "pause_and_park",
    };

    // ─── poll loop ───

    private void OnTick(object? state) {
        // Timer callback boundary: nothing here may throw (a timer-callback
        // exception kills the process), and overlapping work is skipped.
        _ = TickAsync();
    }

    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "Timer-callback boundary: any fault is logged and the next tick retries; an escaped exception would be an unobserved task fault.")]
    internal async Task TickAsync() {
        // #1901 — the host goes down: a monitor that vanishes with the bridge must not start a park, and the mount is
        // at rest already. A verdict that changed meanwhile is seen by the first poll after a called-off shutdown.
        if ((_safetyMonitor is null && _weather is null) || _goingDown?.IsGoingDown == true) {
            return;
        }
        try {
            SafetyMonitorDto? dto = null;
            var monitorFailed = false;
            if (_safetyMonitor is not null) {
                try {
                    dto = await _safetyMonitor.GetAsync(CancellationToken.None).ConfigureAwait(false);
                } catch (Exception ex) {
                    LogMonitorReadFailed(ex);
                    dto = null;
                    monitorFailed = true;
                }
            }
            bool? monitorSafe = dto is { State: EquipmentConnectionState.Connected } ? dto.Safe : null;

            // §35.1 — granular weather thresholds over the ObservingConditions
            // device. A breach makes conditions UNSAFE through the same
            // transition classifier + reaction + auto-resume machinery as the
            // SafetyMonitor: thresholds decide WHEN, on_unsafe decides WHAT.
            bool? weatherSafe = null;
            IReadOnlyList<string> breaches = Array.Empty<string>();
            var tickPolicy = ReadPolicies();
            ObservingConditionsDto? weather = null;
            var stationFailed = false;
            if (tickPolicy is { WeatherTriggersEnabled: true } && _weather is not null) {
                try {
                    weather = await _weather.GetAsync(CancellationToken.None).ConfigureAwait(false);
                } catch (Exception ex) {
                    LogWeatherReadFailed(ex);
                    stationFailed = true;
                }
                if (weather is { State: EquipmentConnectionState.Connected }) {
                    breaches = EvaluateWeatherBreaches(weather, tickPolicy);
                    // #1901 — a station that gives none of these numbers does not watch the weather: it says nothing.
                    weatherSafe = breaches.Count > 0 ? false : ReadLimits(weather, tickPolicy).Any(limit => limit.Over is not null) ? true : null;
                }
            }

            // #1901 — a source that last said "unsafe" and is lost keeps saying it. Only the person takes a source away.
            var monitorGone = !monitorFailed && dto is null or { State: EquipmentConnectionState.Disconnected };
            var stationGone = tickPolicy is { WeatherTriggersEnabled: false }
                || (tickPolicy is not null && !stationFailed && weather is null or { State: EquipmentConnectionState.Disconnected });
            var silent = SilentSinceOverTheLimit(weather, tickPolicy, stationGone);
            if (silent.Count > 0) {
                weatherSafe = false;
            }
            _monitorSaid = monitorGone ? null : monitorSafe ?? _monitorSaid;
            _stationSaid = stationGone ? null : weatherSafe ?? _stationSaid;

            var stationSays = StationSays(weather, stationGone, tickPolicy, weatherSafe, out var unread);
            var poll = new Poll(MonitorSays(dto, monitorGone, monitorSafe), stationSays, unread);

            // Combined verdict: unknown only when NO source has a reading;
            // otherwise any unsafe source wins (auto-resume therefore requires
            // monitor AND weather to read safe, which is the conservative side).
            bool? nowSafe = _monitorSaid == false || weatherSafe == false ? false : monitorSafe ?? weatherSafe;
            await TellOfSilenceAsync(silent, monitorSafe, weatherSafe, nowSafe,
                nothingElseIsUnsafe: breaches.Count == 0 && monitorSafe != false, ParseAction(tickPolicy?.OnUnsafe)).ConfigureAwait(false);

            // #1901 — only "Pause + park + close dome" knows a dome.
            var dome = nowSafe == false && ParseAction(tickPolicy?.OnUnsafe) is UnsafeAction.PauseAndPark ? ReadDome() : DomeReads.None;
            Transition transition;
            DateTimeOffset? unsafeSince;
            IReadOnlyCollection<Guid>? theirWord = null;
            lock (_lock) {
                if (_disposed) {
                    return;
                }
                transition = ClassifyTransition(_lastSafe, nowSafe);
                if (transition == Transition.None && nowSafe == true
                        && (_unsafeSince is not null || (_lastSafe is null && _pausedRunIds.Count > 0))) {
                    // Unsafe, or an automatic resume that counted down, then no reading, then safe: the plan goes on, or the
                    // person hears that the dome can be opened. And the next bad weather gets its reaction.
                    transition = Transition.BecameSafe;
                }
                if (transition == Transition.BecameSafe && _reacting) {
                    transition = Transition.None; // the reaction in hand ends first, and turns to it then
                }
                _lastReadSafe = nowSafe ?? _lastReadSafe;
                if (nowSafe == false && _lastSafe != false && ParseAction(tickPolicy?.OnUnsafe) is not UnsafeAction.Ignore) {
                    _badSkies++; // before the reaction looks at the runs: one that is let go on meanwhile is paused again
                }
                _lastSafe = nowSafe;
                _lastPoll = poll;
                if (nowSafe == false) {
                    _unsafeReasons = [.. UnsafeReasons(monitorSafe == false, breaches), .. LostReasons(monitorSafe, silent)];
                }
                if (nowSafe is null && TheirWordCountsLocked()) {
                    theirWord = [.. _pausedRunIds];
                    _leftToThePerson = _behindDome ? [] : theirWord;
                    _pausedRunIds.Clear();
                    _unsafeSince = null; // a source that comes back and says "unsafe" gets its own reaction
                }
                if (nowSafe == true) {
                    EndTheWaitingClosingLocked(); // a dome that is still open stays open
                }
                if (nowSafe is null or false) {
                    // Unsafe again (or the monitor vanished) — a pending resume
                    // countdown is no longer standing on solid ground.
                    CancelResumeCountdownLocked();
                }
                if (transition == Transition.BecameSafe) {
                    _unsafeSince = null;
                }
                if (transition == Transition.BecameUnsafe) {
                    if (_reacting) {
                        // A reaction is still executing (e.g. a slow park from a
                        // fast safe→unsafe→safe→unsafe flap) — don't stack another.
                        transition = Transition.None;
                    } else if (_unsafeSince is not null) {
                        // unknown→unsafe after a read hiccup, with no genuine safe
                        // reading in between — the reaction already ran; don't
                        // re-park/re-notify per flake (#731 round-2 debounce).
                        transition = Transition.None;
                        LogUnsafeDebounced();
                    } else {
                        _reacting = true;
                        _takesRuns = ParseAction(tickPolicy?.OnUnsafe) is UnsafeAction.PauseAndPark;
                        _unsafeSince = DateTimeOffset.UtcNow;
                        _behindDome = dome is not (DomeReads.None or DomeReads.NoShutter);
                    }
                }
                unsafeSince = _unsafeSince;
            }

            switch (transition) {
                case Transition.BecameUnsafe:
                    Action? closeTheDome = null;
                    var safeMeanwhile = false;
                    try {
                        closeTheDome = await ReactToUnsafeAsync(dto, breaches, monitorSafe == false, unsafeSince, tickPolicy, dome).ConfigureAwait(false);
                    } finally {
                        lock (_lock) {
                            _reacting = false;
                            _takesRuns = false;
                            safeMeanwhile = _lastSafe == true;
                            if (_lastReadSafe) {
                                _unsafeSince = null; // the next bad weather gets its reaction, also if the source is lost since
                            }
                            if (!safeMeanwhile) {
                                closeTheDome?.Invoke(); // beside the reaction, and its words come after the reaction's
                            }
                        }
                    }
                    if (safeMeanwhile) {
                        await OnBecameSafeAsync().ConfigureAwait(false);
                    }
                    break;
                case Transition.BecameSafe:
                    await OnBecameSafeAsync().ConfigureAwait(false);
                    break;
            }
            if (theirWord is not null) {
                await OnTheirWordAsync(theirWord, ParseAction(tickPolicy?.OnUnsafe)).ConfigureAwait(false);
            }
        } catch (Exception ex) {
            LogTickFailed(ex);
        }
    }

    // ─── unsafe reaction ───

    /// <summary>
    /// §35.1 threshold evaluation — pure so tests drive it directly. A sensor
    /// the device doesn't report (null) skips its check: no data is not a
    /// breach. Wind uses the worse of sustained speed and gust.
    /// </summary>
    internal static IReadOnlyList<string> EvaluateWeatherBreaches(ObservingConditionsDto weather, SafetyPoliciesDto policy) {
        var breaches = new List<string>();
        double? windMs = (weather.WindSpeedMs, weather.WindGustMs) switch {
            (double s, double g) => Math.Max(s, g),
            (double s, null) => s,
            (null, double g) => g,
            _ => null,
        };
        if (windMs is double w && w * 3.6 > policy.MaxWindKmh) {
            breaches.Add(string.Create(CultureInfo.InvariantCulture,
                $"wind {w * 3.6:F0} km/h over the {policy.MaxWindKmh} km/h limit"));
        }
        if (weather.HumidityPct is double h && h > policy.MaxHumidityPct) {
            breaches.Add(string.Create(CultureInfo.InvariantCulture,
                $"humidity {h:F0}% over the {policy.MaxHumidityPct}% limit"));
        }
        if (weather.TemperatureC is double t && weather.DewPointC is double d && t - d < policy.MinDewDeltaC) {
            breaches.Add(string.Create(CultureInfo.InvariantCulture,
                $"dew delta {t - d:F1}\u00b0C under the {policy.MinDewDeltaC:F1}\u00b0C minimum"));
        }
        return breaches;
    }

    // breaches/monitorUnsafe ride in as the FIRING tick's own locals — an
    // overlapping slow tick must not be able to re-attribute the reasons
    // (round-2 review race).
    // Returns the closing of the dome, for the caller to start, or null: there is none to close.
    private async Task<Action?> ReactToUnsafeAsync(SafetyMonitorDto? monitor, IReadOnlyList<string> breaches, bool monitorUnsafe,
            DateTimeOffset? since, SafetyPoliciesDto? policy, DomeReads dome) {
        var emergencyStops = EmergencyStopCount();
        var action = ParseAction(policy?.OnUnsafe);
        if (policy is not null && ParseActionIsFallback(policy.OnUnsafe)) {
            LogUnknownActionToken(policy.OnUnsafe);
        }

        var reasons = UnsafeReasons(monitorUnsafe, breaches);

        // §35.4: the unsafe event fires BEFORE the action so the client can alarm
        // while the daemon reacts.
        var reasonsJson = new JsonArray();
        foreach (var reason in reasons) { reasonsJson.Add(reason); }
        await PublishAsync(WsEventCatalog.SafetyUnsafe, new JsonObject {
            ["device_name"] = monitor?.Name,
            ["action"] = ActionToken(action),
            ["reasons"] = reasonsJson,
            ["since"] = since,
        }).ConfigureAwait(false);

        var pausedRuns = 0;
        var abortedRuns = 0;
        var waitingRuns = 0;
        var behindDome = dome is not (DomeReads.None or DomeReads.NoShutter);
        if (action is UnsafeAction.PauseAndPark) {
            IReadOnlyCollection<Guid> ids = await PauseActiveRunsAsync().ConfigureAwait(false);
            pausedRuns = ids.Count;
            ids = behindDome ? await MarkBehindTheDomeAsync(ids).ConfigureAwait(false)
                : _leftToThePerson is { Count: > 0 } left ? [.. ids.Union(left.Intersect(await MarkBehindTheDomeAsync([]).ConfigureAwait(false)))]
                : ids;
            waitingRuns = ids.Count;
            lock (_lock) {
                // UNION, never clear: on a second unsafe reaction (unsafe → safe,
                // resume armed → unsafe again) the still-paused run is excluded
                // from the fresh ids (the bulk pause skips already-paused runs),
                // so clearing here would orphan it from auto-resume tracking
                // forever (#731 review).
                foreach (var id in ids) {
                    if (!_pausedRunIds.Contains(id)) {
                        _pausedRunIds.Add(id);
                    }
                }
                _takesRuns = false;
            }
        } else if (action is UnsafeAction.AbortAndPark) {
            abortedRuns = await AbortActiveRunsAsync().ConfigureAwait(false);
        }

        var guidingStopped = false;
        var parkRequested = false;
        var domeSentence = string.Empty;
        Action? closeTheDome = null;
        if (action is not UnsafeAction.Ignore) {
            _domeFollower?.Invoke()?.TurnOff("conditions are unsafe");
            guidingStopped = await StopGuidingQuietlyAsync().ConfigureAwait(false);
            var park = await ParkQuietlyAsync().ConfigureAwait(false);
            parkRequested = park.WhyNot is null;
            if (behindDome) {
                domeSentence = DomeSentence(dome, park, waitingRuns);
                closeTheDome = () => BeginClosingTheDome(park, string.Join("; ", reasons), emergencyStops);
            }
        }

        LogReacted(ActionToken(action), pausedRuns, abortedRuns, guidingStopped, parkRequested);

        await PublishAsync(WsEventCatalog.SafetyActionTaken, new JsonObject {
            ["action"] = ActionToken(action),
            ["runs_paused"] = pausedRuns,
            ["runs_aborted"] = abortedRuns,
            ["guiding_stopped"] = guidingStopped,
            ["park_requested"] = parkRequested,
        }).ConfigureAwait(false);

        // §35.1: when weather thresholds tripped the verdict, say WHICH ones —
        // "wind 41 km/h over the 36 km/h limit" beats a bare "unsafe".
        var deviceName = reasons.Count > 0 && !monitorUnsafe
            ? "The weather station (" + string.Join("; ", breaches) + ")"
            : string.IsNullOrWhiteSpace(monitor?.Name) ? "The safety monitor" : monitor!.Name;
        var (severity, title, message) = action switch {
            UnsafeAction.Ignore => (NotificationSeverity.Warning, "Unsafe conditions reported",
                deviceName + " reports conditions are UNSAFE. Your safety policy is set to take no action — imaging continues. Check the sky."),
            UnsafeAction.ParkOnly => (NotificationSeverity.Critical, "Unsafe — mount parking",
                deviceName + " reports conditions are UNSAFE. Guiding was stopped and the mount was told to park; any running sequence was left as-is per your safety policy."),
            UnsafeAction.AbortAndPark => (NotificationSeverity.Critical, "Unsafe — sequence aborted, mount parking",
                deviceName + " reports conditions are UNSAFE. " + (abortedRuns > 0 ? "The running sequence was aborted, " : "No sequence was running, ")
                + "guiding was stopped, and the mount was told to park."),
            _ => (NotificationSeverity.Critical, "Unsafe — sequence paused, mount parking",
                deviceName + " reports conditions are UNSAFE. " + (pausedRuns > 0 ? "The running sequence pauses at the current instruction, "
                    : await APlanWaitsForThePersonAsync().ConfigureAwait(false) ? "The plan stays paused until you press Resume, " : "No sequence was running, ")
                + "guiding was stopped, and the mount was told to park." + domeSentence
                + (!behindDome && policy is { AutoResumeWhenSafe: true } && pausedRuns > 0
                    ? " It will auto-resume after conditions stay safe for " + policy.ResumeDelayMin + " min."
                    : string.Empty)),
        };
        if (monitorUnsafe && breaches.Count > 0) {
            // Combined breach: the monitor drove the deviceName, so the weather
            // reasons must still reach the operator — never a bare "unsafe".
            message += " Weather thresholds also breached: " + string.Join("; ", breaches) + ".";
        }
        await NotifyQuietlyAsync(severity, title, message, NotificationConditions.Unsafe).ConfigureAwait(false);
        return closeTheDome;
    }

    private static bool ParseActionIsFallback(string? token) =>
        token is not ("ignore" or "park_only" or "abort_and_park" or "pause_and_park");

    // ─── safe again ───

    private async Task OnBecameSafeAsync() {
        await PublishAsync(WsEventCatalog.SafetySafe, new JsonObject()).ConfigureAwait(false);

        var policy = ReadPolicies();
        bool armResume;
        IReadOnlyCollection<Guid> waiting;
        lock (_lock) {
            waiting = [.. _pausedRunIds];
            armResume = _pausedRunIds.Count > 0 && policy is { AutoResumeWhenSafe: true } && _resumeCountdown is null;
        }
        if (!armResume) {
            if (policy is { AutoResumeWhenSafe: false }) {
                lock (_lock) { _pausedRunIds.Clear(); }
            }
            if (waiting.Count == 0 || policy is not { AutoResumeWhenSafe: true }) {
                _ = Task.Run(() => TellThatItIsSafeAsync(waiting), CancellationToken.None); // a shutter that still closes is waited for
            }
            return;
        }

        var delay = ResumeDelayFromMinutes(policy!.ResumeDelayMin);
        lock (_lock) {
            if (_disposed || _resumeCountdown is not null || _lastSafe != true) {
                return; // it can rain again while the lines above run: a closing would wait for this countdown
            }
            // Task.Run + stored worker (the §58.12 CountdownAsync launch pattern):
            // the countdown owns cts and disposes it in its finally.
            var cts = new CancellationTokenSource();
            _resumeCountdown = cts;
            _resumeWorker = Task.Run(() => ResumeCountdownAsync(cts, delay), CancellationToken.None);
        }
        LogResumeArmed(policy.ResumeDelayMin);
    }

    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "Background countdown boundary: a fault is logged and the paused run simply stays paused for the user — never an unobserved task exception.")]
    private async Task ResumeCountdownAsync(CancellationTokenSource cts, TimeSpan delay) {
        var waitsAgain = false; // a device was lost after the unpark
        try {
            try {
                await Task.Delay(delay, cts.Token).ConfigureAwait(false);
                Task closing;
                lock (_lock) {
                    if (_disposed || _lastSafe != true) {
                        return;
                    }
                    closing = _closing;
                }
                // A shutter that closes finishes closing. A countdown that rain ended does not wait: the next closing waits for it.
                await closing.WaitAsync(cts.Token).ConfigureAwait(false);
                await WaitForLostDevicesAsync(cts.Token).ConfigureAwait(false);
            } catch (OperationCanceledException) {
                LogResumeCancelled();
                return;
            }
            List<Guid> ids;
            lock (_lock) {
                if (_disposed || _lastSafe != true) {
                    return;
                }
                ids = new List<Guid>(_pausedRunIds);
                _bringsBack = [.. ids];
                _pausedRunIds.Clear();
            }
            if (ids.Count == 0) {
                return;
            }

            if (DomeInTheWayOfAutoResume() is { } notOpen) {
                await WaitForThePersonAsync(ids, notOpen).ConfigureAwait(false);
                return;
            }

            // Drop the runs that Ara itself no longer holds paused BEFORE touching the
            // mount: one the user stopped, or resumed and paused again (#2397), during
            // the countdown (or one a later abort_and_park reaction took down) must not
            // trigger an unpark + tracking-on + "resumed" notification with nothing to
            // resume (#731 round-3). A run is dropped permanently; a sequencer fault
            // keeps the ids (the release path is guarded and honest, and a hiccup must
            // not strand a resumable run).
            var stopsBefore = _telescope?.AbortEpoch; // #2067 — a person's stop from here on ends this resume
            var stoppedByPerson = ids.RemoveAll(WaitsAfterMountStop) > 0;
            ids = [.. await StillPausedForTheWeatherAsync(ids).ConfigureAwait(false)];
            var withoutADevice = ids.RemoveAll(WaitsWithoutADevice) > 0;
            if (ids.FindAll(OnlyAPersonEndsThePause) is { Count: > 0 } theirs) {
                await MarkBehindTheDomeAsync(theirs).ConfigureAwait(false); // their Resume brings the mount out of its park
                ids.RemoveAll(theirs.Contains);
            }
            if (ids.Count == 0) {
                if (stoppedByPerson) {
                    await TellThatThePlanWaitsAfterAMountStopAsync().ConfigureAwait(false);
                } else if (withoutADevice) {
                    await TellThatThePlanWaitsWithoutADeviceAsync().ConfigureAwait(false);
                } else if (!await TellThatAPlanWaitsForThePersonAsync().ConfigureAwait(false)) {
                    LogResumeNothingLeft();
                }
                return;
            }

            var unparked = await UnparkAndWaitQuietlyAsync(stopsBefore, cts.Token).ConfigureAwait(false);

            // Re-check AFTER the (up to 90 s) unpark wait: a relapse to unsafe in
            // that window cancels cts / flips _lastSafe, and resuming then would
            // release the run into unsafe conditions — the exact failure this
            // feature exists to prevent (#731 review). On abort: restore the ids
            // to tracking (union — the relapse reaction's own bulk pause skipped
            // these already-paused runs) and counter our own unpark with a fresh
            // best-effort park; the run stays paused for the next safe window.
            bool proceed;
            lock (_lock) {
                proceed = !_disposed && !cts.IsCancellationRequested && _lastSafe == true;
                if (!proceed) {
                    foreach (var id in ids) {
                        if (!_pausedRunIds.Contains(id)) {
                            _pausedRunIds.Add(id);
                        }
                    }
                }
            }
            if (!proceed) {
                await ParkQuietlyAsync().ConfigureAwait(false);
                LogResumeCancelled();
                return;
            }

            if (PersonStoppedMount(ids, stopsBefore)) {
                await TellThatThePlanWaitsAfterAMountStopAsync().ConfigureAwait(false);
                return; // no park either: the mount stays where the person stopped it
            }
            if (await ParkAgainBehindTheDomeAsync(ids).ConfigureAwait(false)) {
                return; // somebody closed it while the mount left its park
            }

            // #2397 — the person took the plan over while the mount left its park: it is theirs, and so is the mount.
            ids = [.. await StillPausedForTheWeatherAsync(ids).ConfigureAwait(false)];
            if (ids.Count == 0) {
                await TellThatNothingWasResumedAsync().ConfigureAwait(false);
                return;
            }
            if (waitsAgain = LacksADevice(ids)) {
                await ParkAgainForALostDeviceAsync(ids).ConfigureAwait(false);
                return;
            }

            // §35 refinement (PORT_TODO auto-resume pointing): best-effort re-center on the
            // paused run's target BEFORE the release, so the first post-resume frames aren't
            // pointed wherever the park left the mount. A relapse to unsafe mid-recenter
            // cancels via cts and takes the same restore-and-repark path as the proceed check.
            var recenter = await TryRecenterQuietlyAsync(ids, stopsBefore, cts.Token).ConfigureAwait(false);
            if (recenter == RecenterOutcome.CancelledByRelapse) {
                lock (_lock) {
                    foreach (var id in ids) {
                        if (!_pausedRunIds.Contains(id)) {
                            _pausedRunIds.Add(id);
                        }
                    }
                }
                await ParkQuietlyAsync().ConfigureAwait(false);
                LogResumeCancelled();
                return;
            }

            if (PersonStoppedMount(ids, stopsBefore)) {
                await TellThatThePlanWaitsAfterAMountStopAsync().ConfigureAwait(false);
                return;
            }
            if (await ParkAgainBehindTheDomeAsync(ids).ConfigureAwait(false)) {
                return;
            }

            var letGo = LacksADevice(ids) ? null
                : LostDevices is { } faults
                ? await faults.ResumeUnlessADeviceIsAwayAsync(ids, () => ResumeRunsAsync(ids)).ConfigureAwait(false)
                : await ResumeRunsAsync(ids).ConfigureAwait(false);
            if (letGo is not { } resumed) {
                waitsAgain = true;
                await ParkAgainForALostDeviceAsync(ids).ConfigureAwait(false);
                return;
            }
            if (resumed == 0 && PersonStoppedMount(ids, stopsBefore)) {
                await TellThatThePlanWaitsAfterAMountStopAsync().ConfigureAwait(false);
                return;
            }
            LogAutoResumed(resumed, unparked);

            await PublishAsync(WsEventCatalog.SafetyActionTaken, new JsonObject {
                ["action"] = "auto_resume",
                ["runs_resumed"] = resumed,
                ["unparked"] = unparked,
                ["recentered"] = recenter == RecenterOutcome.Recentered,
            }).ConfigureAwait(false);
            if (resumed > 0) {
                var pointing = recenter switch {
                    RecenterOutcome.Recentered =>
                        "The target was re-centered by plate solve before the resume, so pointing is confirmed.",
                    RecenterOutcome.Failed =>
                        "An automatic re-center was attempted but did not converge — verify the pointing before trusting new frames.",
                    RecenterOutcome.TargetTooLow =>
                        "The target has set below your horizon limit during the pause, so no re-center was attempted; the plan's altitude conditions decide what's next.",
                    _ =>
                        "Verify the pointing: unless your sequence re-centers the target, frames after an unsafe pause may need the target re-slewed.",
                };
                await NotifyQuietlyAsync(NotificationSeverity.Warning, "Safe again — sequence resumed",
                    "Conditions stayed safe through the configured delay, so the mount was unparked and the paused sequence resumed. "
                    + pointing
                    + (unparked ? string.Empty : " NOTE: the mount did not confirm it unparked in time — check it before trusting new frames."), NotificationConditions.Unsafe).ConfigureAwait(false);
            } else {
                await TellThatNothingWasResumedAsync().ConfigureAwait(false);
            }
        } catch (Exception ex) {
            LogResumeFailed(ex);
        } finally {
            bool safeSince;
            lock (_lock) {
                _bringsBack = [];
                if (ReferenceEquals(_resumeCountdown, cts)) {
                    _resumeCountdown = null;
                }
                // A missing reading ended this resume, and the next one was safe while the mount still went back to its park.
                safeSince = (waitsAgain || cts.IsCancellationRequested) && !_disposed && !_reacting && _lastSafe == true && _pausedRunIds.Count > 0;
            }
            cts.Dispose();
            if (safeSince) {
                await OnBecameSafeAsync().ConfigureAwait(false);
            }
        }
    }

    // After the unpark was sent: the run ended, the person took it over, or the sequencer did not let it go on.
    private Task TellThatNothingWasResumedAsync() =>
        NotifyQuietlyAsync(NotificationSeverity.Warning, "Safe again — nothing was resumed",
            "Conditions cleared, but Ara resumed no plan: it had ended, you had taken it over, or it could not go on. "
            + "Check the plan and the mount, and press Resume if the plan is still paused.", NotificationConditions.Unsafe);

    internal const string PlanStaysPausedTitle = "Safe again — the plan stays paused";

    /// <summary>#2067 — a person stopped the mount: the plan is theirs, and Ara moves nothing by itself.</summary>
    private bool PersonStoppedMount(IReadOnlyList<Guid> ids, long? since) =>
        MountStopWatch.PersonStoppedSince(_telescope, since) || ids.Any(WaitsAfterMountStop);

    private bool WaitsAfterMountStop(Guid id) => _sequencerResolver?.Invoke()?.WaitsAfterMountStop(id) == true;

    private Task TellThatThePlanWaitsAfterAMountStopAsync() {
        LogResumeLeftAfterMountStop();
        return NotifyQuietlyAsync(NotificationSeverity.Warning, PlanStaysPausedTitle,
            "You stopped the mount, so Ara does not move it by itself. Check the mount, then press Resume.", NotificationConditions.Unsafe);
    }

    [LoggerMessage(Level = LogLevel.Information, Message = "Auto-resume: a person stopped the mount — it is not moved, and the run waits for their Resume")]
    private partial void LogResumeLeftAfterMountStop();

    internal enum RecenterOutcome { NotAttempted, Recentered, Failed, CancelledByRelapse, TargetTooLow }

    /// <summary>§35 auto-resume pointing — best-effort re-center on the first paused run whose
    /// live plan carries a coordinate target, through the shared <see cref="TargetRecenter"/>.
    /// NotAttempted when there is no centering service, no sequencer or no coordinate-bearing
    /// target; TargetTooLow when the §38.10a horizon guard finds the target has set below the
    /// limit during the pause (no slew; the resume says so and the plan's altitude conditions
    /// decide). Bounded by <see cref="RecenterTimeout"/> (expiry = Failed); a relapse to
    /// unsafe cancels via <paramref name="ct"/> and reports CancelledByRelapse so the caller
    /// restores the pause + re-parks.</summary>
    private async Task<RecenterOutcome> TryRecenterQuietlyAsync(IReadOnlyList<Guid> ids, long? stopsBefore, CancellationToken ct) {
        var sequencer = _sequencerResolver?.Invoke();
        if (_recenter is null || sequencer is null) {
            return RecenterOutcome.NotAttempted;
        }
        LogRecenterStarted();
        var result = await _recenter.RecenterActiveTargetAsync(sequencer, ids, RecenterTimeout, ct, stopsBefore).ConfigureAwait(false);
        switch (result.Outcome) {
            case TargetRecenterOutcome.Recentered:
                return RecenterOutcome.Recentered;
            case TargetRecenterOutcome.Cancelled:
                // A relapse during the coordinate lookup or the centering itself must take the same
                // restore-and-repark path — letting it escape would land in ResumeCountdownAsync's
                // outer catch, dropping the run from tracking with the mount unparked.
                return RecenterOutcome.CancelledByRelapse;
            case TargetRecenterOutcome.Timeout:
                LogRecenterTimedOut();
                return RecenterOutcome.Failed;
            case TargetRecenterOutcome.Failed:
            case TargetRecenterOutcome.MountStopped: // the caller looks whether a person made the stop
                return RecenterOutcome.Failed;
            case TargetRecenterOutcome.TargetTooLow:
                return RecenterOutcome.TargetTooLow;
            default:
                return RecenterOutcome.NotAttempted;
        }
    }

    [LoggerMessage(Level = LogLevel.Information, Message = "Auto-resume: re-centering the paused run's target before release (§35 pointing refinement)")]
    private partial void LogRecenterStarted();

    [LoggerMessage(Level = LogLevel.Warning, Message = "Auto-resume: the pre-release re-center timed out — resuming with a verify-pointing warning")]
    private partial void LogRecenterTimedOut();

    // ─── equipment rungs (each best-effort; a fault never blocks the rest) ───

    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "Best-effort rung: pausing runs must proceed to guider-stop + park even if the sequencer faults; logged, never rethrown.")]
    private async Task<IReadOnlyList<Guid>> PauseActiveRunsAsync() {
        try {
            var sequencer = _sequencerResolver?.Invoke();
            if (sequencer is null) {
                return Array.Empty<Guid>();
            }
            return await sequencer.PauseActiveRunsAsync(CancellationToken.None).ConfigureAwait(false);
        } catch (Exception ex) {
            LogRungFailed("pause", ex);
            return Array.Empty<Guid>();
        }
    }

    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "Best-effort rung: aborting runs must proceed to guider-stop + park even if the sequencer faults; logged, never rethrown.")]
    private async Task<int> AbortActiveRunsAsync() {
        try {
            var sequencer = _sequencerResolver?.Invoke();
            if (sequencer is null) {
                return 0;
            }
            return await sequencer.AbortActiveRunsAsync(CancellationToken.None).ConfigureAwait(false);
        } catch (Exception ex) {
            LogRungFailed("abort", ex);
            return 0;
        }
    }

    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "Best-effort rung: a disconnected/faulting guider must not prevent the mount park; logged, never rethrown.")]
    private async Task<bool> StopGuidingQuietlyAsync() {
        try {
            if (_guider is null) {
                return false;
            }
            await _guider.StopGuidingAsync(null, CancellationToken.None).ConfigureAwait(false);
            return true;
        } catch (Exception ex) {
            LogRungFailed("stop_guiding", ex);
            return false;
        }
    }

    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "Best-effort rung: a disconnected mount (or one that can't park) must not abort the reaction; logged, never rethrown.")]
    private async Task<ParkAttempt> ParkQuietlyAsync() {
        var stopsBefore = 0L;
        try {
            if (_telescope is null) {
                return new ParkAttempt("no mount is connected", stopsBefore);
            }
            // #2066, #2142 — a routine that holds the mount (a polar alignment turning the RA motor, a Center) and the Polar
            // Aligner are stopped before the park: a next turn or re-slew, or a routine's own stop, would otherwise land on it.
            await StopMountHoldersQuietlyAsync().ConfigureAwait(false);
            stopsBefore = _telescope.AbortEpoch;
            await _telescope.ParkAsync(new ParkRequestDto("safety.unsafe"), null, CancellationToken.None).ConfigureAwait(false);
            return new ParkAttempt(null, stopsBefore);
        } catch (RefusalException refusal) when (refusal.Cause == RefusalCatalog.MountPositionUnverified) {
            // #2070 — a park from a false zero drives the tube to the wrong place: the mount stops instead.
            await StopTrackingInsteadOfParkAsync(refusal).ConfigureAwait(false);
            return new ParkAttempt("its position is unverified, so it was not parked", stopsBefore);
        } catch (Exception ex) {
            LogRungFailed("park", ex);
            return new ParkAttempt(ex.Message, stopsBefore);
        }
    }

    /// <summary>#2066 — the park's first step (<see cref="ReactionMountStops.StopMountHoldersBeforeParkAsync"/>, shared with the
    /// other reaction's park so the two stay in step), each step bounded by <see cref="StopRoutinesBeforeParkTimeout"/>.</summary>
    private Task StopMountHoldersQuietlyAsync() =>
        ReactionMountStops.StopMountHoldersBeforeParkAsync(_occupancy, _polarAligner, MountStopReasons.SafetyPark,
            StopRoutinesBeforeParkTimeout, LogRungFailed);

    // #2070 — the park was refused because the mount's position is unverified: stop its motion and its
    // tracking (best effort) and say so loudly, since the mount is now unparked in unsafe conditions. The
    // abort also ends any axis lease (a pad move): the refused park no longer cancels them itself.
    private async Task StopTrackingInsteadOfParkAsync(RefusalException refusal) {
        // #2107 — counted under its own reason: a polar alignment this stop ends names this reaction, not Stop Mount.
        var (motionStopped, stopped) = await ReactionMountStops.StopMotionAndTrackingAsync(_telescope, MountStopReasons.PoseUnverified, LogRungFailed)
            .ConfigureAwait(false);
        LogParkRefusedUnverified(stopped);
        // No condition: "Unsafe — sequence paused, mount parking" may come after it and must not take its place.
        await NotifyQuietlyAsync(NotificationSeverity.Critical, "Unsafe — mount NOT parked (position unverified)",
            "Conditions are UNSAFE, but the mount was not parked: its position is unverified (it may have lost power), so a park could drive it to the wrong place. "
            + (motionStopped ? "Its motion was stopped. " : "Stopping its motion FAILED. ")
            + (stopped ? "Tracking was stopped instead. " : "Stopping tracking FAILED too. ")
            + "Go to the rig: cover or park the mount by hand. " + refusal.Message).ConfigureAwait(false);
    }

    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "Best-effort rung: an unpark fault degrades to 'resume anyway + warn' — the notification carries the caveat; logged, never rethrown.")]
    private async Task<bool> UnparkAndWaitQuietlyAsync(long? stopsBefore, CancellationToken ct) {
        try {
            if (_telescope is null) {
                return false;
            }
            // Fresh gate immediately before commanding the unpark: a relapse to
            // unsafe between the countdown's check and this call must not move
            // the mount at all (#731 round-2) — the post-wait re-check then only
            // covers a relapse landing DURING the wait.
            lock (_lock) {
                if (_disposed || ct.IsCancellationRequested || _lastSafe != true || MountStopWatch.PersonStoppedSince(_telescope, stopsBefore)) {
                    return false;
                }
            }
            await _telescope.UnparkAsync(null, CancellationToken.None).ConfigureAwait(false);
            // Unpark is a 202 background op; resuming a run whose next instruction
            // slews a still-parked mount would fail it, so wait (bounded) for the
            // runtime to read back unparked, then restore tracking.
            var deadline = DateTimeOffset.UtcNow + UnparkTimeout;
            while (DateTimeOffset.UtcNow < deadline && !ct.IsCancellationRequested && !MountStopWatch.PersonStoppedSince(_telescope, stopsBefore)) {
                var dto = await _telescope.GetAsync(CancellationToken.None).ConfigureAwait(false);
                if (dto is { State: EquipmentConnectionState.Connected, Runtime.Parked: false }) {
                    try {
                        await _telescope.SetTrackingAsync(true, CancellationToken.None).ConfigureAwait(false);
                    } catch (Exception ex) {
                        LogRungFailed("tracking_on", ex);
                    }
                    return true;
                }
                await Task.Delay(UnparkPollInterval, ct).ConfigureAwait(false);
            }
            return false;
        } catch (OperationCanceledException) {
            return false;
        } catch (Exception ex) {
            LogRungFailed("unpark", ex);
            return false;
        }
    }

    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "Best-effort rung: a sequencer fault on resume leaves the run paused for the user; logged, never rethrown.")]
    private async Task<int> ResumeRunsAsync(IReadOnlyCollection<Guid> ids) {
        try {
            var sequencer = _sequencerResolver?.Invoke();
            if (sequencer is null) {
                return 0;
            }
            return await sequencer.ResumeRunsAsync(ids, bySafety: true, CancellationToken.None).ConfigureAwait(false);
        } catch (Exception ex) {
            LogRungFailed("resume", ex);
            return 0;
        }
    }

    // ─── plumbing ───

    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "Best-effort profile read: a store fault falls back to the default policy rather than skipping the reaction; logged via the rung path.")]
    private SafetyPoliciesDto? ReadPolicies() {
        try {
            return _profiles?.GetSafetyPolicies();
        } catch (Exception ex) {
            LogRungFailed("read_policy", ex);
            return null;
        }
    }

    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "WS publish is best-effort; a broadcaster fault must never abort the safety reaction. Log-and-recover boundary.")]
    private async Task PublishAsync(WsEvent eventType, JsonObject payload) {
        if (_ws is null) {
            return;
        }
        try {
            // ToJsonString()+Parse (not JsonSerializer.SerializeToElement) is the
            // AOT-safe JsonElement construction — matches GuiderService/SequencerService.
            using var doc = JsonDocument.Parse(payload.ToJsonString());
            await _ws.PublishAsync(eventType, doc.RootElement.Clone(), CancellationToken.None).ConfigureAwait(false);
        } catch (Exception ex) {
            LogWsPublishFailed(eventType, ex);
        }
    }

    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "Notification store faults must never mask the safety reaction itself (the §58.7 precedent). Log-and-recover boundary.")]
    private async Task NotifyQuietlyAsync(NotificationSeverity severity, string title, string message, string? condition = null) {
        if (_notifications is null) {
            return;
        }
        try {
            await _notifications.CreateAsync(new NotificationDto(
                Id: Guid.NewGuid(),
                PostedUtc: DateTimeOffset.UtcNow,
                Severity: severity,
                Category: NotificationCategory.Safety,
                Title: title,
                Message: message,
                Read: false,
                Dismissed: false,
                DismissedUtc: null,
                Payload: null,
                RelatedEntityType: condition is null ? null : NotificationConditions.RelatedEntityType,
                RelatedEntityId: condition), CancellationToken.None).ConfigureAwait(false);
        } catch (Exception ex) {
            LogRungFailed("notify", ex);
        }
    }

    private void CancelResumeCountdownLocked() {
        try {
            _resumeCountdown?.Cancel();
        } catch (ObjectDisposedException) {
            // Countdown finished + disposed concurrently — already gone.
        }
    }

    // ─── lifecycle ───

    Task IHostedService.StartAsync(CancellationToken cancellationToken) {
        lock (_lock) {
            // Weather-only operation is first-class (§35.1): the timer runs
            // when EITHER source exists, mirroring TickAsync's own bail-out.
            if (!_disposed && (_safetyMonitor is not null || _weather is not null)) {
                _timer = new Timer(OnTick, null, PollInterval, PollInterval);
            }
        }
        return Task.CompletedTask;
    }

    Task IHostedService.StopAsync(CancellationToken cancellationToken) {
        Dispose();
        return Task.CompletedTask;
    }

    public void Dispose() {
        lock (_lock) {
            if (_disposed) {
                return;
            }
            _disposed = true;
            _timer?.Dispose();
            _timer = null;
            CancelResumeCountdownLocked();
            EndTheWaitingClosingLocked();
        }
    }

    // ─── logging (source-gen per repo convention) ───

    [LoggerMessage(EventId = 3501, Level = LogLevel.Warning, Message = "§35 safety monitor read failed; treating state as unknown")]
    private partial void LogMonitorReadFailed(Exception exception);

    [LoggerMessage(EventId = 3502, Level = LogLevel.Error, Message = "§35 safety poll tick failed")]
    private partial void LogTickFailed(Exception exception);

    [LoggerMessage(EventId = 3503, Level = LogLevel.Warning, Message = "§35 unrecognized on_unsafe token '{Token}' — falling back to pause_and_park")]
    private partial void LogUnknownActionToken(string? token);

    [LoggerMessage(EventId = 3504, Level = LogLevel.Warning, Message = "§35 unsafe reaction executed: action={Action} pausedRuns={PausedRuns} abortedRuns={AbortedRuns} guidingStopped={GuidingStopped} parkRequested={ParkRequested}")]
    private partial void LogReacted(string action, int pausedRuns, int abortedRuns, bool guidingStopped, bool parkRequested);

    [LoggerMessage(EventId = 3505, Level = LogLevel.Information, Message = "§35 conditions safe — auto-resume armed for {DelayMinutes} min")]
    private partial void LogResumeArmed(int delayMinutes);

    [LoggerMessage(EventId = 3506, Level = LogLevel.Information, Message = "§35 auto-resume cancelled (conditions turned unsafe again or the daemon is stopping)")]
    private partial void LogResumeCancelled();

    [LoggerMessage(EventId = 3507, Level = LogLevel.Warning, Message = "§35 auto-resumed after safe delay: runsResumed={RunsResumed} unparkConfirmed={UnparkConfirmed}")]
    private partial void LogAutoResumed(int runsResumed, bool unparkConfirmed);

    [LoggerMessage(EventId = 3508, Level = LogLevel.Error, Message = "§35 auto-resume failed; the run stays paused for the user")]
    private partial void LogResumeFailed(Exception exception);

    [LoggerMessage(Level = LogLevel.Error, Message = "§35 unsafe park refused: the mount's position is unverified (#2070); tracking stopped instead: {Stopped}")]
    private partial void LogParkRefusedUnverified(bool stopped);

    [LoggerMessage(EventId = 3509, Level = LogLevel.Warning, Message = "§35 reaction rung '{Rung}' failed (best-effort; continuing)")]
    private partial void LogRungFailed(string rung, Exception exception);

    [LoggerMessage(EventId = 3510, Level = LogLevel.Warning, Message = "§35 WS publish of {EventType} failed (best-effort)")]
    private partial void LogWsPublishFailed(string eventType, Exception exception);

    [LoggerMessage(EventId = 3511, Level = LogLevel.Debug, Message = "§35 unsafe reading after a monitor read hiccup — reaction already latched, not re-firing")]
    private partial void LogUnsafeDebounced();

    [LoggerMessage(EventId = 3514, Level = LogLevel.Warning, Message = "§35.1 weather read failed; weather thresholds treated as unknown this tick")]
    private partial void LogWeatherReadFailed(Exception exception);

    [LoggerMessage(EventId = 3513, Level = LogLevel.Information, Message = "§35 auto-resume: no tracked run is still paused — nothing to resume, mount stays parked")]
    private partial void LogResumeNothingLeft();
}