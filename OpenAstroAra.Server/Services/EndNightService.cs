#region "copyright"

/*
    Copyright (c) 2026 Open Astro and the OpenAstro Ara contributors

    This file is part of OpenAstro Ara (forked from N.I.N.A.).

    This Source Code Form is subject to the terms of the Mozilla Public
    License, v. 2.0. If a copy of the MPL was not distributed with this
    file, You can obtain one at http://mozilla.org/MPL/2.0/.
*/

#endregion "copyright"

using Microsoft.Extensions.Logging;
using Microsoft.Extensions.Logging.Abstractions;
using OpenAstroAra.Server.Contracts;
using OpenAstroAra.Server.Contracts.Refusals;
using OpenAstroAra.Server.Contracts.WsEvents;
using System;
using System.Collections.Generic;
using System.Diagnostics.CodeAnalysis;
using System.Linq;
using System.Text.Json;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Server.Services;

/// <summary>
/// #1901 — End Night: the user's one action that puts the rig to bed. In order: abort the run and
/// close its Session, stop guiding, Find Home when the mount can, park (or stop tracking), disconnect
/// the other devices, warm the cooler and switch it off, disconnect the camera, notify, and last the
/// host poweroff. The mount, cooler and disconnect steps are the <see cref="ShutdownLadder"/> the
/// unattended shutdown uses.
///
/// <see cref="Start"/> returns at once and the work runs on a background task, so a client that sleeps
/// or loses Wi-Fi does not stop it; <see cref="GetStatus"/> and the <c>end_night.progress</c> event
/// show where it is. Every step is best-effort: one that fails is reported and the next safe step
/// still runs. The camera disconnect waits for a finished warm-up (§58.12: a disconnect mid-warm-up
/// strands the TEC cold), so it is skipped when the warm-up failed or was cancelled.
///
/// A start that names what to do with the mount (<see cref="EndNightMountChoices"/>, the app's Shut down and Restart) makes
/// no other mount move, and the mount has to be at rest for the rest of it: when the chosen move fails or tracking is not
/// confirmed off, the action ends there (<see cref="EndNightStates.Stopped"/>), the camera keeps its cooling, the host stays
/// on and a critical notification says why.
///
/// <see cref="Cancel"/> takes effect at the next step boundary (the warm-up checks it between ramp
/// steps) and leaves the rig as it is at that point. The host poweroff runs only when the user chose
/// it AND the mount ended parked or with tracking off, and once it starts nothing cancels it. An Emergency Stop
/// pressed since the start ends the action like a cancel, before its ladder reaches this routine's own stop.
/// A second <see cref="Start"/> while one runs is the <see cref="RefusalCatalog.EndNightInProgress"/> refusal.
/// It is not the Emergency Stop and does not go through it (ADR 0009 rule 3).
/// </summary>
public sealed partial class EndNightService : IDisposable {

    private readonly ShutdownLadder _ladder;
    private readonly Func<ISequencerService?>? _sequencerResolver;
    private readonly INotificationService? _notifications;
    private readonly IHostPoweroffStarter _poweroff;
    private readonly IHostRestartStarter? _restart;
    private readonly Func<long>? _emergencyStops;
    private readonly Func<bool>? _hostBusy;
    private readonly HostGoingDown? _goingDown;
    private readonly IWsBroadcaster? _ws;
    private readonly UnattendedShutdownService? _unattended;
    private readonly TimeProvider _time;
    private readonly ILogger<EndNightService> _logger;

    private readonly object _lock = new();
    private string _state = EndNightStates.Idle;
    private Guid? _runId;
    private bool _shutDownHost;
    private string? _mount;
    private bool _restartHost;
    private long _emergencyStopsAtStart;
    private bool _cancelRequested;
    private string? _endedBy;
    // True from the moment the poweroff step commits to starting the host's poweroff: nothing cancels it after.
    private bool _poweroffStarted;
    private DateTimeOffset? _startedUtc;
    private DateTimeOffset? _endedUtc;
    private List<EndNightStepDto> _steps = [];
    // Set while the camera warms.
    private int? _warmMinutesLeft;
    private CancellationTokenSource? _cancel;
    private Task? _worker;

    // ─── test seams (the UnattendedShutdownService knob pattern) ───
    /// <summary>How long the abort step waits for the aborted run to finish and close its Session.</summary>
    internal TimeSpan AbortWait { get; set; } = TimeSpan.FromSeconds(60);
    /// <summary>How often the abort step looks for the run to be over.</summary>
    internal TimeSpan AbortPoll { get; set; } = TimeSpan.FromMilliseconds(250);

    public EndNightService(
            ShutdownLadder ladder,
            IHostPoweroffStarter poweroff,
            Func<ISequencerService?>? sequencerResolver = null,
            INotificationService? notifications = null,
            IWsBroadcaster? ws = null,
            UnattendedShutdownService? unattended = null,
            ILogger<EndNightService>? logger = null,
            TimeProvider? time = null,
            IHostRestartStarter? restart = null,
            Func<long>? emergencyStops = null,
            Func<bool>? hostBusy = null,
            HostGoingDown? goingDown = null) {
        _ladder = ladder;
        _poweroff = poweroff;
        _restart = restart;
        _emergencyStops = emergencyStops;
        _hostBusy = hostBusy;
        _goingDown = goingDown;
        _sequencerResolver = sequencerResolver;
        _notifications = notifications;
        _ws = ws;
        _unattended = unattended;
        _logger = logger ?? NullLogger<EndNightService>.Instance;
        _time = time ?? TimeProvider.System;
    }

    /// <summary>The task of the action in progress (or the last one); tests await it.</summary>
    internal Task? Worker { get { lock (_lock) { return _worker; } } }

    public EndNightStatusDto GetStatus() {
        lock (_lock) { return StatusLocked(); }
    }

    private EndNightStatusDto StatusLocked() => new(
        _state, _runId, _shutDownHost, CancellableLocked(), _cancelRequested, _startedUtc, _endedUtc, _steps.ToList(),
        _mount, _restartHost, HostActions(), _warmMinutesLeft);

    private List<string> HostActions() {
        var actions = new List<string>(2);
        if (_poweroff.IsInstalled) actions.Add(EndNightHostActions.ShutDown);
        if (_restart?.IsInstalled == true) actions.Add(EndNightHostActions.Restart);
        return actions;
    }

    private bool CancellableLocked() => _state == EndNightStates.Running && !_poweroffStarted;

    /// <summary>#2143 — End Night's reading in <see cref="RigOccupancy"/>.</summary>
    public bool IsRunning {
        get { lock (_lock) { return _state == EndNightStates.Running; } }
    }

    /// <summary>Start the action and return its status at once. Refused while one runs.</summary>
    /// <param name="mount">What the person chose for the mount; null: send it Home and park it (a bare start).</param>
    /// <param name="restartHost">Restart the host at the end, in place of <paramref name="shutDownHost"/>.</param>
    public EndNightStatusDto Start(bool shutDownHost, string? mount = null, bool restartHost = false) {
        // Known now, so not after a warm-up of many minutes. A bare start keeps its old answer: a failed last step.
        if (restartHost ? _restart?.IsInstalled != true : shutDownHost && mount is not null && !_poweroff.IsInstalled) {
            throw new RefusalException(RefusalCatalog.HostActionUnavailable,
                "The helper that " + (restartHost ? "restarts" : "shuts down") + " this computer is not installed; install the openastroara-server package of this version.");
        }
        // A bare start keeps its old answer here too.
        if ((restartHost || (shutDownHost && mount is not null)) && HostBusy()) {
            throw new RefusalException(RefusalCatalog.HostBusy,
                "An update is being installed, or a drive is being formatted or checked; start again when that is done.");
        }
        Guid runId;
        EndNightStatusDto status;
        lock (_lock) {
            if (_state == EndNightStates.Running) {
                throw new RefusalException(RefusalCatalog.EndNightInProgress,
                    "End Night is already running; read GET /api/v1/end-night/status, or cancel it with POST /api/v1/end-night/cancel.");
            }
            runId = Guid.NewGuid();
            _runId = runId;
            _state = EndNightStates.Running;
            _shutDownHost = shutDownHost && !restartHost;
            _mount = mount;
            _restartHost = restartHost;
            _emergencyStopsAtStart = EmergencyStops();
            _cancelRequested = false;
            _endedBy = null;
            _poweroffStarted = false;
            _startedUtc = _time.GetUtcNow();
            _endedUtc = null;
            _steps = EndNightStepIds.For(mount, restartHost).Select(id => new EndNightStepDto(id, EndNightStepStates.Pending, null)).ToList();
            _cancel?.Dispose();
            var cancel = _cancel = new CancellationTokenSource();
            _worker = Task.Run(() => RunAsync(runId, new Ask(shutDownHost, mount, restartHost), cancel.Token), CancellationToken.None);
            status = StatusLocked();
        }
        // An explicit user command: the unattended countdown (or its ladder) must not race this one on the rig.
        _unattended?.NotifyUserActivity("end-night");
        LogStarted(runId, shutDownHost, restartHost, mount ?? "home and park");
        return status;
    }

    /// <summary>Ask the action to stop at the next step boundary. A no-op when nothing runs or the host
    /// poweroff has started; the returned status says whether it can still be cancelled.</summary>
    /// <param name="by">The ladder that ends it in place of a person (a <see cref="MountStopReasons"/> value): the safety or
    /// a fault park. Nobody asked for that end, so a start with a mount choice then ends as <c>stopped</c>, with its notice.</param>
    public EndNightStatusDto Cancel(string? by = null) {
        CancellationTokenSource? toCancel = null;
        EndNightStatusDto status;
        Guid runId;
        lock (_lock) {
            if (CancellableLocked() && !_cancelRequested) {
                _cancelRequested = true;
                _endedBy = by is MountStopReasons.EmergencyStop ? null : by;
                toCancel = _cancel;
            }
            runId = _runId ?? Guid.Empty;
            status = StatusLocked();
        }
        if (toCancel is not null) {
            LogCancelRequested(runId);
            // Not Cancel(): what waits on the token would go on inside this call, and Emergency Stop makes it too.
            _ = toCancel.CancelAsync();
            _ = PublishAsync(runId, null, null, null);
        }
        return status;
    }

    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "Best-effort by design: a fault in one step must not stop the remaining steps, and the worker is fire-and-forget.")]
    private async Task RunAsync(Guid runId, Ask ask, CancellationToken cancel) {
        var summary = new System.Text.StringBuilder();
        var rest = MountRest.Unknown;
        var warmFinished = false;
        var failures = 0;
        var cancelled = false;
        // Why the action stopped by itself (the mount is not at rest), for the notice; null while it goes on.
        string? stopped = null;
        // Runs that did not end at the abort: they cannot be what someone started since.
        IReadOnlyCollection<Guid> hung = [];
        await PublishAsync(runId, null, null, null).ConfigureAwait(false);

        async Task<bool> StepAsync(string id, Func<Task<(string State, string? Detail)>> body) {
            // A step boundary: a cancel asked for earlier ends the action here, and the rest never starts.
            if (IsCancelRequested()) {
                cancelled = true;
                return false;
            }
            SetStep(id, EndNightStepStates.Running, null);
            await PublishAsync(runId, id, EndNightStepStates.Running, null).ConfigureAwait(false);
            string state;
            string? detail;
            try {
                (state, detail) = await body().ConfigureAwait(false);
            } catch (Exception ex) {
                LogStepFailed(id, ex);
                (state, detail) = (EndNightStepStates.Failed, "The step failed; see the daemon log.");
            }
            if (state == EndNightStepStates.Failed) failures++;
            if (!string.IsNullOrEmpty(detail)) summary.Append(detail).Append(' ');
            SetStep(id, state, detail);
            await PublishAsync(runId, id, state, detail).ConfigureAwait(false);
            return true;
        }

        bool GoesOn() => !cancelled && stopped is null;

        static (string, string?) Of(LadderStep s) => (s.Outcome switch {
            LadderOutcome.Done => EndNightStepStates.Done,
            LadderOutcome.Failed or LadderOutcome.CutShort => EndNightStepStates.Failed,
            _ => EndNightStepStates.Skipped,
        }, string.IsNullOrWhiteSpace(s.Text) ? null : s.Text.Trim());

        try {
            await StepAsync(EndNightStepIds.AbortRun, async () => {
                (var step, hung) = await AbortRunAsync().ConfigureAwait(false);
                // A bare start ends them in its mount steps, and only with a mount connected.
                if (ask.Mount is not null) await _ladder.EndRoutinesFirstAsync().ConfigureAwait(false);
                return step;
            }).ConfigureAwait(false);
            if (!cancelled) await StepAsync(EndNightStepIds.StopGuiding, async () => Of(await _ladder.StopGuidingAsync().ConfigureAwait(false))).ConfigureAwait(false);
            if (ask.Mount is null) {
                if (!cancelled) await StepAsync(EndNightStepIds.FindHome, async () => Of(await _ladder.FindHomeAsync().ConfigureAwait(false))).ConfigureAwait(false);
                if (!cancelled) await StepAsync(EndNightStepIds.ParkMount, async () => {
                    var mount = await _ladder.RestMountAsync().ConfigureAwait(false);
                    rest = mount.Rest;
                    return Of(mount.Step);
                }).ConfigureAwait(false);
            } else {
                async Task<(string, string?)> MoveAsync(Func<Task<LadderStep>> move) {
                    var step = await move().ConfigureAwait(false);
                    if (step.Outcome != LadderOutcome.Done) stopped = step.Text;
                    return Of(step);
                }
                if (!cancelled && ask.Mount == EndNightMountChoices.Home) await StepAsync(EndNightStepIds.FindHome, () => MoveAsync(_ladder.SendHomeAsync)).ConfigureAwait(false);
                if (!cancelled && ask.Mount == EndNightMountChoices.Park) await StepAsync(EndNightStepIds.ParkMount, () => MoveAsync(_ladder.ParkMountAsync)).ConfigureAwait(false);
                // Also after a move that failed: the host stays on, and a mount that tracks on would not be safe.
                if (!cancelled) await StepAsync(EndNightStepIds.StopTracking, async () => {
                    var mount = await _ladder.StopTrackingAsync(cancel).ConfigureAwait(false);
                    rest = mount.Rest;
                    if (mount.Step.Outcome == LadderOutcome.Cancelled) cancelled = true;
                    else if (rest == MountRest.Unknown) stopped += mount.Step.Text;
                    return Of(mount.Step);
                }).ConfigureAwait(false);
            }
            if (stopped is not null) stopped = stopped.Trim() + " The steps after it did not run: a cooled camera is still cold. Check the mount, then try again.";
            if (GoesOn()) await StepAsync(EndNightStepIds.DisconnectDevices, async () => {
                var steps = new List<LadderStep>();
                foreach (var device in Enum.GetValues<AncillaryDevice>()) {
                    steps.Add(await _ladder.DisconnectAsync(device).ConfigureAwait(false));
                }
                var state = steps.Any(s => s.Outcome == LadderOutcome.Failed) ? EndNightStepStates.Failed
                    : steps.Any(s => s.Outcome == LadderOutcome.Done) ? EndNightStepStates.Done : EndNightStepStates.Skipped;
                return (state, string.Concat(steps.Select(s => s.Text)).Trim());
            }).ConfigureAwait(false);
            if (GoesOn()) await StepAsync(EndNightStepIds.WarmCooler, async () => {
                // A restart is a reset, not the end of the night: the camera stays cold and cools again once the
                // rig is back, so the warm-up's minutes are not spent (Joey, 2026-12-18).
                if (ask.RestartHost) {
                    warmFinished = true;
                    return (EndNightStepStates.Skipped, "Not warmed: a restart keeps the camera cold.");
                }
                LadderStep warm;
                try {
                    warm = await _ladder.WarmCoolerAsync(cancel, left => SetWarmMinutesLeft(runId, left)).ConfigureAwait(false);
                } finally {
                    lock (_lock) { _warmMinutesLeft = null; }
                }
                // The cooler is off: the camera may go. Failed or abandoned: it stays connected.
                warmFinished = warm.Outcome is not (LadderOutcome.Failed or LadderOutcome.Cancelled);
                if (warm.Outcome == LadderOutcome.Cancelled) cancelled = true;
                return Of(warm);
            }).ConfigureAwait(false);
            if (GoesOn()) await StepAsync(EndNightStepIds.DisconnectCamera, async () => warmFinished
                ? Of(await _ladder.DisconnectCameraAsync().ConfigureAwait(false))
                : (EndNightStepStates.Skipped, "Camera left connected: the cooler was not warmed.")).ConfigureAwait(false);
            if (GoesOn()) await StepAsync(EndNightStepIds.Notify, () => NotifyAsync(ask, summary.ToString(), failures)).ConfigureAwait(false);
            if (GoesOn()) {
                var last = ask.RestartHost ? EndNightStepIds.HostRestart : EndNightStepIds.HostPoweroff;
                await StepAsync(last, () => PowerAsync(ask, rest, hung, cancel)).ConfigureAwait(false);
                // Also when it broke: the summary is posted already and says the host goes down.
                if (ask.Mount is not null && GetStatus().Steps.Single(s => s.Id == last) is { State: EndNightStepStates.Failed } step) stopped = step.Detail + " The other steps ran.";
            }
            if (ask.Mount is not null && EndedBy() is not null) {
                cancelled = false;
                stopped = "The rig's own reaction to bad weather or a fault ended it. The steps after it did not run: a cooled camera is still cold. Check the rig, then try again.";
                await NotifyStoppedAsync(ask, stopped).ConfigureAwait(false);
            } else if (stopped is not null && !cancelled && !IsCancelRequested()) {
                await NotifyStoppedAsync(ask, stopped).ConfigureAwait(false);
            }
        } finally {
            await FinishAsync(runId, cancelled || (IsCancelRequested() && EndedBy() is null) ? EndNightStates.Cancelled
                : stopped is not null ? EndNightStates.Stopped : EndNightStates.Complete).ConfigureAwait(false);
        }
    }

    /// <summary>What one start asked for.</summary>
    private sealed record Ask(bool ShutDownHost, string? Mount, bool RestartHost);

    // The ladder that ended the action; null while none did, and for an end a person asked for.
    private string? EndedBy() {
        lock (_lock) { return EmergencyStops() != _emergencyStopsAtStart ? null : _endedBy; }
    }

    private bool IsCancelRequested() {
        lock (_lock) { return IsCancelRequestedLocked(); }
    }

    // Emergency Stop is counted before its first rung; its ladder reaches this routine's stop only after the device rungs,
    // each of which a hung driver can hold for 10 s.
    private bool IsCancelRequestedLocked() =>
        _cancelRequested || (!_poweroffStarted && EmergencyStops() != _emergencyStopsAtStart);

    private bool HostBusy() => _hostBusy?.Invoke() == true;

    private long EmergencyStops() => _emergencyStops?.Invoke() ?? 0;

    private void SetStep(string id, string state, string? detail) {
        lock (_lock) {
            var i = _steps.FindIndex(s => s.Id == id);
            if (i >= 0) _steps[i] = new EndNightStepDto(id, state, detail);
        }
    }

    // An event about the action itself makes the app read the status anew, which has the minutes.
    private void SetWarmMinutesLeft(Guid runId, int minutes) {
        lock (_lock) { _warmMinutesLeft = minutes; }
        _ = PublishAsync(runId, null, null, null);
    }

    private async Task FinishAsync(Guid runId, string state) {
        lock (_lock) {
            _state = state;
            _endedUtc = _time.GetUtcNow();
            // The steps that never ran say so, rather than reading as pending forever.
            for (var i = 0; i < _steps.Count; i++) {
                if (_steps[i].State == EndNightStepStates.Pending) {
                    _steps[i] = new EndNightStepDto(_steps[i].Id, EndNightStepStates.Skipped,
                        state == EndNightStates.Stopped ? "The action stopped before this step." : "Cancelled before this step.");
                }
            }
        }
        LogFinished(runId, state);
        await PublishAsync(runId, null, null, null).ConfigureAwait(false);
    }

    /// <summary>Abort the run and wait until it is over, so its Session is closed before the mount moves.</summary>
    private async Task<((string, string?) Step, IReadOnlyCollection<Guid> Hung)> AbortRunAsync() {
        var sequencer = _sequencerResolver?.Invoke();
        if (sequencer is null) return ((EndNightStepStates.Done, null), []);
        var aborted = await sequencer.AbortActiveRunsAsync(CancellationToken.None).ConfigureAwait(false);
        var deadline = _time.GetUtcNow() + AbortWait;
        while (await sequencer.UnfinishedRunIdsAsync(CancellationToken.None).ConfigureAwait(false) is { Count: > 0 } unfinished) {
            if (_time.GetUtcNow() >= deadline) return ((EndNightStepStates.Failed, "The run did not finish aborting in time; End Night went on."), [.. unfinished]);
            await Task.Delay(AbortPoll, CancellationToken.None).ConfigureAwait(false);
        }
        return ((EndNightStepStates.Done, aborted > 0 ? "Run aborted and its Session closed." : "No run was running."), []);
    }

    private Task<(string State, string? Detail)> NotifyAsync(Ask ask, string summary, int failures) => PostAsync(
        failures > 0 ? NotificationSeverity.Warning : NotificationSeverity.Info,
        (ask.Mount, ask.RestartHost, failures > 0) switch {
            (null, _, true) => "End Night finished with problems",
            (null, _, false) => "End Night finished",
            (_, true, _) => "The rig's computer restarts now",
            _ => ask.ShutDownHost ? "The rig's computer shuts down now" : "End Night finished",
        },
        summary.Length == 0 ? "End Night ran; there was nothing to do." : summary.Trim());

    /// <summary>The rig is not at rest as the person chose, and they may have walked away: critical, so it also goes
    /// to the push channels.</summary>
    private Task<(string State, string? Detail)> NotifyStoppedAsync(Ask ask, string why) => PostAsync(
        NotificationSeverity.Critical,
        ask.RestartHost ? "The rig's computer did not restart"
            : ask.ShutDownHost ? "The rig's computer stays on" : "End Night stopped before its last step",
        why);

    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "Best-effort notice: failing to post it must not stop the host poweroff decision behind it.")]
    private async Task<(string State, string? Detail)> PostAsync(NotificationSeverity severity, string title, string message) {
        if (_notifications is null) return (EndNightStepStates.Skipped, null);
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
                RelatedEntityType: null,
                RelatedEntityId: null), CancellationToken.None).ConfigureAwait(false);
            return (EndNightStepStates.Done, null);
        } catch (Exception ex) {
            LogStepFailed(EndNightStepIds.Notify, ex);
            return (EndNightStepStates.Failed, "The summary notification could not be posted.");
        }
    }

    private async Task<(string State, string? Detail)> PowerAsync(Ask ask, MountRest rest, IReadOnlyCollection<Guid> hung, CancellationToken cancel) {
        if (!ask.ShutDownHost && !ask.RestartHost) return (EndNightStepStates.Skipped, "The Pi stays on, as chosen.");
        if (rest == MountRest.Unknown) {
            return (EndNightStepStates.Skipped, "The Pi stays on: the mount did not end parked or with tracking off.");
        }
        // A plan someone started during the warm-up wins: it is never killed unasked.
        if (ask.Mount is not null && _sequencerResolver?.Invoke() is { } sequencer
                && (await sequencer.UnfinishedRunIdsAsync(CancellationToken.None).ConfigureAwait(false)).Except(hung).Any()) {
            return (EndNightStepStates.Failed, "A plan was started meanwhile.");
        }
        if (ask.Mount is not null && HostBusy()) {
            return (EndNightStepStates.Failed, "An update is being installed, or a drive is being formatted or checked. Try again when that is done.");
        }
        // Many minutes of warm-up lie behind: look again, and stop tracking again when something turned it on.
        if (ask.Mount is not null && !_ladder.MountStillAtRest()
                && (await _ladder.StopTrackingAsync(cancel).ConfigureAwait(false)).Rest == MountRest.Unknown) {
            return (EndNightStepStates.Failed, "The mount moves or tracks again, and it did not stop. Check the mount.");
        }
        lock (_lock) {
            // The last boundary: a cancel that arrived while the notice was posting still wins; after this it cannot.
            if (IsCancelRequestedLocked()) return (EndNightStepStates.Skipped, "Cancelled before the shutdown.");
            _poweroffStarted = true;
        }
        // From here the bridge and the guider go down with the host: a device lost now is no fault.
        _goingDown?.Commit();
        var started = false;
        try {
            var step = await StartPowerStepAsync(ask).ConfigureAwait(false);
            started = step.State == EndNightStepStates.Done;
            return step;
        } finally {
            if (!started) _goingDown?.CallOff();
        }
    }

    private async Task<(string State, string? Detail)> StartPowerStepAsync(Ask ask) {
        await PublishAsync(_runId ?? Guid.Empty, ask.RestartHost ? EndNightStepIds.HostRestart : EndNightStepIds.HostPoweroff,
            EndNightStepStates.Running, null).ConfigureAwait(false);
        if (ask.RestartHost) {
            var restart = await _restart!.StartAsync(CancellationToken.None).ConfigureAwait(false);
            return restart.Started
                ? (EndNightStepStates.Done, "The Pi is restarting.")
                : (EndNightStepStates.Failed, "The Pi did not restart: " + restart.Message);
        }
        var result = await _poweroff.StartAsync(CancellationToken.None).ConfigureAwait(false);
        return result.Started
            ? (EndNightStepStates.Done, "The Pi is shutting down; it is safe to switch the power off once it is unreachable.")
            : (EndNightStepStates.Failed, "The Pi did not shut down: " + result.Message);
    }

    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "A progress event is best-effort: a broadcaster fault must not stop the rig being put to bed.")]
    private async Task PublishAsync(Guid runId, string? step, string? stepState, string? detail) {
        if (_ws is null) return;
        try {
            string state;
            bool cancellable;
            lock (_lock) { state = _state; cancellable = CancellableLocked(); }
            var payload = new EndNightProgressPayload(runId.ToString(), state, step, stepState, detail, cancellable);
            await _ws.PublishAsync(WsEventCatalog.EndNightProgress,
                JsonSerializer.SerializeToElement(payload, AraJsonSerializerContext.Default.EndNightProgressPayload),
                CancellationToken.None).ConfigureAwait(false);
        } catch (Exception ex) {
            LogPublishFailed(ex);
        }
    }

    public void Dispose() {
        lock (_lock) {
            _cancel?.Dispose();
            _cancel = null;
        }
    }

    [LoggerMessage(Level = LogLevel.Information, Message = "END_NIGHT {RunId} started (shut down host: {ShutDownHost}, restart host: {RestartHost}, mount: {Mount})")]
    private partial void LogStarted(Guid runId, bool shutDownHost, bool restartHost, string mount);

    [LoggerMessage(Level = LogLevel.Information, Message = "END_NIGHT {RunId} cancel requested; it stops at the next step boundary")]
    private partial void LogCancelRequested(Guid runId);

    [LoggerMessage(Level = LogLevel.Information, Message = "END_NIGHT {RunId} finished ({State})")]
    private partial void LogFinished(Guid runId, string state);

    [LoggerMessage(Level = LogLevel.Warning, Message = "END_NIGHT step {Step} failed")]
    private partial void LogStepFailed(string step, Exception ex);

    [LoggerMessage(Level = LogLevel.Warning, Message = "END_NIGHT could not publish a progress event")]
    private partial void LogPublishFailed(Exception ex);
}