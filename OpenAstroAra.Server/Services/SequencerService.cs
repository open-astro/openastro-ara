#region "copyright"

/*
    Copyright (c) 2026 Open Astro and the OpenAstro Ara contributors

    This file is part of OpenAstro Ara (forked from N.I.N.A.).

    This Source Code Form is subject to the terms of the Mozilla Public
    License, v. 2.0. If a copy of the MPL was not distributed with this
    file, You can obtain one at http://mozilla.org/MPL/2.0/.
*/

#endregion "copyright"

using Microsoft.Extensions.Hosting;
using Microsoft.Extensions.Logging;
using Microsoft.Extensions.Logging.Abstractions;
using OpenAstroAra.Core.Enums;
using OpenAstroAra.Core.Model;
using OpenAstroAra.Sequencer;
using OpenAstroAra.Sequencer.Container;
using OpenAstroAra.Sequencer.Interfaces;
using OpenAstroAra.Sequencer.SequenceItem;
using OpenAstroAra.Sequencer.Trigger;
using OpenAstroAra.Server.Contracts;
using OpenAstroAra.Server.Contracts.WsEvents;
using System;
using System.Collections.Concurrent;
using System.Collections.Generic;
using System.Linq;
using System.Text.Json;
using System.Text.Json.Nodes;

namespace OpenAstroAra.Server.Services;

/// <summary>
/// §38 — the real <see cref="ISequencerService"/>. Replaces
/// <c>PlaceholderSequencerService</c>'s mock <c>Task.Delay</c> loop with actual
/// execution of a deserialized sequence body through NINA's inherited
/// <see cref="Sequencer"/> (per playbook §8.1, the sequencer engine is kept —
/// only the WPF threading/UI coupling is stripped). The container tree's own
/// <c>Run</c> preserves the full semantics: conditions, loops, triggers,
/// nested + parallel containers.
///
/// Lifecycle: <see cref="StartAsync"/> loads the saved body, deserializes it to
/// an <see cref="ISequenceRootContainer"/>, and drives it on a background worker
/// that emits the §60.9 WS events + maintains the §28 active-run checkpoint.
/// <see cref="AbortAsync"/> / <see cref="StopAsync"/> cancel the run.
///
/// Equipment is still the headless-stub set (every <c>Headless*Mediator</c>
/// reports "not connected"), so no-equipment instructions (waits, annotations,
/// conditions) execute for real while equipment-bound instructions no-op /
/// report failure cleanly. Real driving lands when the Alpaca stubs swap for
/// real drivers (§14e).
///
/// <see cref="PauseAsync"/> / <see cref="ResumeAsync"/> are REAL: each run owns a
/// <see cref="OpenAstroAra.Sequencer.Utility.PauseGate"/> attached to the root
/// container; the execution strategies await it at every instruction boundary,
/// and a user's pause also stops the instruction or trigger in progress, which
/// runs again from its start on Resume (a frame, flat set or container finishes first). The run
/// reports <c>Paused</c> and emits <c>sequence.paused</c> only when the engine
/// ACTUALLY suspends (the gate's PauseEntered callback), never on the mere
/// request; Abort/Stop win over an active pause via token cancellation.
/// </summary>
public sealed partial class SequencerService : ISequencerService, IHostedService {

    private readonly IWsBroadcaster? _ws;
    // Lazy resolver — FileSequenceService (ISequenceService) and this service
    // reference each other (ListAsync surfaces run state per §38j-4; StartAsync
    // reads the stored body). A Func<> defers resolution past the DI cycle.
    private readonly Func<ISequenceService?>? _sequencesResolver;
    private readonly ActiveSequenceCheckpoint? _checkpoint;
    private readonly IFrameRepository? _frames;
    private readonly SequenceBodyDeserializer _deserializer;
    // §58.12 — the unattended-shutdown countdown. Notified when a failure
    // (PauseKind.AwaitingUser, not a plan's own Prompt) suspends a run
    // (starts the clock), on every explicit lifecycle
    // command (the user is back — the full wait starts again, #2409) and when a
    // run is stopped (nobody is waited for). AbortActiveRunsAsync and the
    // hosted-service shutdown path deliberately do NOT notify of the user: those
    // are the daemon's own automated actions, not user attention.
    private readonly UnattendedShutdownService? _unattendedShutdown;
    // §42.5 — mirrors CaptureSessionScope enter/exit so the fault log can stamp
    // the active run session from watch/timer contexts the AsyncLocal never reaches.
    private readonly ActiveRunSessionRegistry? _runSessions;
    private readonly ILogger<SequencerService> _logger;
    private readonly ConcurrentDictionary<Guid, RunState> _runs = new();
    // Completed runs stay queryable via GetRunState after they finish (WILMA
    // polls run-state past completion); cap retention so the dictionary can't
    // grow unbounded over a long-lived daemon. Live (non-terminal) runs are
    // never evicted.
    private const int MaxRetainedRuns = 64;
    // §28 active/current.json is a single file (single-active-run by design —
    // one sequence at a time on shared equipment). Track which run currently
    // owns it so a finishing run can't clear/stomp a checkpoint a newer run wrote.
    private readonly object _checkpointGate = new();
    private Guid _checkpointOwner;

    public SequencerService(
            SequenceBodyDeserializer deserializer,
            IWsBroadcaster? ws = null,
            Func<ISequenceService?>? sequencesResolver = null,
            ActiveSequenceCheckpoint? checkpoint = null,
            ILogger<SequencerService>? logger = null,
            IFrameRepository? frames = null,
            UnattendedShutdownService? unattendedShutdown = null,
            IProfileStore? profileStore = null,
            Func<ICalibrationService?>? calibrationResolver = null,
            INotificationService? notifications = null,
            ActiveRunSessionRegistry? runSessions = null,
            // §38.10 — resume-refinement deps, resolver-shaped to dodge the
            // construction cycles the other cross-service deps already dodge.
            Func<ICenteringService?>? centeringResolver = null,
            Func<OpenAstroAra.Sequencer.SequenceItem.Autofocus.IAutofocusExecutor?>? autofocusResolver = null,
            Func<ICameraService?>? cameraResolver = null,
            Func<IPolarAlignService?>? polarAlignResolver = null,
            // #1589 — Resume after a failed flip reads the mount, and asks the safety monitor and the safety
            // reaction (monitor and weather limits together) before it moves the mount.
            Func<OpenAstroAra.Equipment.Interfaces.Mediator.ITelescopeMediator?>? telescopeResolver = null,
            Func<OpenAstroAra.Sequencer.Connections.ISafetyMonitorRole?>? safetyMonitorResolver = null,
            Func<SafetyReactionService?>? safetyReactionResolver = null,
            // 2026-12-03 — the mount service: a user's Resume re-arms its tracking watch, and turns tracking
            // back on after a tracking_lost hold.
            Func<ITelescopeService?>? telescopeServiceResolver = null,
            // #1589 — a Resume waits for a start of guiding (a calibration) that still runs.
            Func<IGuiderPort?>? guiderResolver = null,
            // #2344 — a Resume ends the by-hand rotation readout first: both take pictures with the main camera.
            Func<IRotationAssistService?>? rotationAssistResolver = null) {
        _deserializer = deserializer;
        _ws = ws;
        _sequencesResolver = sequencesResolver;
        _checkpoint = checkpoint;
        _logger = logger ?? NullLogger<SequencerService>.Instance;
        _frames = frames;
        _unattendedShutdown = unattendedShutdown;
        _profileStore = profileStore;
        _calibrationResolver = calibrationResolver;
        _notifications = notifications;
        _runSessions = runSessions;
        _centeringResolver = centeringResolver;
        _autofocusResolver = autofocusResolver;
        _cameraResolver = cameraResolver;
        _polarAlignResolver = polarAlignResolver;
        _telescopeResolver = telescopeResolver;
        _safetyMonitorResolver = safetyMonitorResolver;
        _safetyReactionResolver = safetyReactionResolver;
        _telescopeServiceResolver = telescopeServiceResolver;
        _guiderResolver = guiderResolver;
        _rotationAssistResolver = rotationAssistResolver;
    }

    // 2026-12-03 — the mount service: a user's Resume re-arms its tracking watch, and turns tracking back on
    // after a tracking_lost hold. A resolver: the mount service is built around this one.
    private readonly Func<ITelescopeService?>? _telescopeServiceResolver;

    /// <summary>2026-12-03 — the run's reason code while it is held because the mount stopped tracking.</summary>
    public const string TrackingLostReasonCode = "tracking_lost";

    /// <summary>The run's reason code while it is held because the camera's cooler stopped.</summary>
    public const string CoolerStoppedReasonCode = "cooler_stopped";

    public Task<SequenceRunStateDto?> GetRunStateAsync(Guid id, CancellationToken ct) =>
        Task.FromResult(_runs.TryGetValue(id, out var run) ? run.ToDto(id) : null);

    public async Task<SequencePlanDto?> GetPlanAsync(Guid id, CancellationToken ct) {
        // The tree while a run holds one (live edits change it); the counts an ended run (completed, stopped
        // or failed) left, only while the stored body is unchanged since its tree was released (a queue edited
        // after the run is served from the body); else the stored body (queued, never started, or evicted).
        _runs.TryGetValue(id, out var run);
        var (snap, releasedUtc) = run?.PlanRead() ?? default;
        if (snap is not null && releasedUtc is null) {
            return new SequencePlanDto(id, run!.RunId, snap.Targets);
        }
        var dto = await (_sequencesResolver?.Invoke()?.GetAsync(id, ct) ?? Task.FromResult<SequenceDto?>(null)).ConfigureAwait(false);
        if (snap is not null && dto is not null && dto.ModifiedUtc <= releasedUtc) {
            return new SequencePlanDto(id, run!.RunId, snap.Targets);
        }
        // A stored body that does not deserialize is served as 404, like an unknown id: there is no plan to read.
        if (dto is null || !_deserializer.TryDeserialize(dto.Body, out var top, out _) || top is null) {
            return null;
        }
        return new SequencePlanDto(id, run?.RunId, SequencePlanBuilder.Build(top).Targets);
    }

    public async Task<OperationAcceptedDto> StartAsync(Guid id, SequenceStartRequestDto request, string? idempotencyKey, CancellationToken ct) {
        _unattendedShutdown?.NotifyUserActivity("sequencer.start"); // here, not in StartCore: Ara's own flats are not the user
        // A generated flats or dark-library run has no lights to calibrate: asking "capture
        // calibration frames tonight?" about it (and queuing flats of the flats) is the prompt that
        // met a user retaking flats for an earlier night.
        var calibrationRun = await IsCalibrationSequenceAsync(id, ct).ConfigureAwait(false);
        StartCore(id, announceAutoFlats: !calibrationRun, out var other);
        if (other is { } running) {
            throw await SecondPlanRefusalAsync(running.Id, running.State).ConfigureAwait(false);
        }
        return PlaceholderEquipmentHelpers.Accepted("sequencer.start", idempotencyKey);
    }

    internal const string CalibrationTemplateOriginPrefix = "calibration:";

    [System.Diagnostics.CodeAnalysis.SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "Best-effort lookup on the start path: a store fault falls back to the normal prompt (fail toward asking), and the worker's own load reports the real error.")]
    private async Task<bool> IsCalibrationSequenceAsync(Guid id, CancellationToken ct) {
        var sequences = _sequencesResolver?.Invoke();
        if (sequences is null) {
            return false;
        }
        try {
            var dto = await sequences.GetAsync(id, ct).ConfigureAwait(false);
            return dto?.TemplateOrigin?.StartsWith(CalibrationTemplateOriginPrefix, StringComparison.Ordinal) == true;
        } catch (Exception ex) when (ex is not OperationCanceledException) {
            LogAutoFlatsPolicyReadFailed(ex);
            return false;
        }
    }

    // §48 — the auto-started end-of-session flats run must not itself announce
    // (a prompt asking whether to calibrate the calibration run, or a re-tagged
    // profile default re-executing against the flats-only session — #735 review).
    // False when no new run began: a live run already owns the slot (idempotent), or the run of another plan is in the
    // way (#1185, other).
    private bool StartCore(Guid id, bool announceAutoFlats, out (Guid Id, SequenceRunState State)? other, bool ownFlats = false, bool nextDawnOnly = false) {
        // Atomically reserve the run slot BEFORE any async work. Two concurrent
        // starts for the same id otherwise both pass a separate guard and both
        // spawn a worker (TOCTOU). AddOrUpdate is atomic per key: an absent slot
        // takes this fresh run; a live (non-terminal) run keeps the slot; a
        // finished run is replaced (restart allowed). We own the run iff the
        // returned reference is ours.
        var run = TryReserveOnlyRun(id, ownFlats, nextDawnOnly, out other);
        if (run is null) {
            return false;
        }
        PruneTerminalRuns();
        Interlocked.Increment(ref _runsSetGoing);

        // Assign the worker synchronously — before any await — so
        // IHostedService.StopAsync always finds a Worker to await (closes the
        // null-Worker shutdown window). The body load + deserialize + §28
        // checkpoint claim run inside the worker, off the request path.
        // §48.1 — resolve the profile's capture default SYNCHRONOUSLY before the
        // worker exists: a fast run must never reach its completion check before
        // the choice lands (#735 review — the two-Task.Run race). Only the WS
        // announcement rides a background task.
        string? autoFlatsToken = null;
        if (announceAutoFlats) {
            autoFlatsToken = ResolveAutoFlatsToken();
            if (autoFlatsToken is ChoicePanelAtEnd or ChoiceSkyAtTwilight) {
                run.AutoFlatsChoice = autoFlatsToken;
            }
        }
        run.Worker = Task.Run(() => LoadAndRunAsync(id, run), CancellationToken.None);
        if (autoFlatsToken is not null) {
            var runId = run.RunId;
            _ = Task.Run(() => EmitAutoFlatsAnnouncementAsync(id, runId, autoFlatsToken), CancellationToken.None);
        }
        return true;
    }

    // Worker entry: load + deserialize the body, then drive it. Split from
    // StartAsync so the worker Task is assigned synchronously (no null-Worker
    // window during shutdown). Broad catch on the load boundary: a bad body or
    // store error must mark the run Failed + notify, never fault the worker task.
    [System.Diagnostics.CodeAnalysis.SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "Body-load boundary on the background worker: deserialization / store access can throw IO/Json/argument/etc.; any escape must surface as a Failed run via WS and be contained, not fault the worker. CA1031's log-and-recover boundary exception applies.")]
    private async Task LoadAndRunAsync(Guid id, RunState run) {
        await EndOpenPolarAlignAsync(id);
        ISequenceRootContainer? root;
        ISequenceContainer? bodyTop;
        try {
            (root, bodyTop) = await LoadRootAsync(id, run);
        } catch (OperationCanceledException) when (run.Cts.IsCancellationRequested) {
            // Abort/stop arrived during the body load (RequestCancelAsync already
            // set Aborting/Stopped + cancelled the token). Route through the
            // worker's terminal path with a throwaway root: it skips execution for
            // a non-Starting state and emits aborted/stopped (NOT failed), clears
            // any checkpoint, and disposes the CTS.
            await RunWorkerAsync(id, run, new SequenceRootContainer());
            return;
        } catch (Exception ex) {
            LogRunFailed(ex, id);
            run.SetReason("run_failed", $"The plan could not be loaded: {ex.Message}");
            run.State = SequenceRunState.Failed;
            await EmitAsync(WsEventCatalog.SequenceFailed, id, run);
            return;
        }

        if (root is null) {
            // No body / undeserializable: fail rather than spin over nothing. The
            // §38.5 validator normally enforces body validity at persist time.
            run.SetReason("run_failed", "The plan could not be loaded. Open it, check it and save it again.");
            run.State = SequenceRunState.Failed;
            await EmitAsync(WsEventCatalog.SequenceFailed, id, run);
            return;
        }

        if (await WaitForTheRigAsync(id, run) is { } notOver) {
            run.SetReason(RigNotFreeReasonCode, notOver);
            run.State = SequenceRunState.Failed;
            await EmitAsync(WsEventCatalog.SequenceFailed, id, run);
            return;
        }
        if (run.OwnFlats) {
            LeftMoves.Enter(_ownFlatsMoves);
        }
        // §28 — checkpoint from start-of-run so the §28.2 reconciler can spot an
        // interrupted run. Claim ownership first so this run's writes/clear win.
        ClaimCheckpoint(run);
        WriteCheckpointIfOwner(run, id);
        // §38 pause — hang the run's gate off the root so the execution
        // strategies suspend on it at instruction boundaries, and observe actual
        // suspension (not the mere request) for the Paused state + WS event.
        if (root is OpenAstroAra.Sequencer.Utility.IPauseGateHost host) {
            host.PauseGate = run.Gate;
            run.Gate.PauseEntered += (_, _) => OnPauseEntered(id, run);
        }
        if (root is SequenceRootContainer plan) {
            plan.NextDawnOnly = run.NextDawnOnly;
        }
        // Publish the running root (and the body's top container — the §38.9
        // live-edit path anchor) so SkipAsync / live edits can reach it for the
        // duration of the run.
        run.SetRoot(root, bodyTop);
        try {
            await RunWorkerAsync(id, run, root);
        } finally {
            // Release the sequence tree as soon as the run ends. The terminal RunState
            // lingers in _runs (up to MaxRetainedRuns) so it stays queryable, but it no
            // longer needs to pin every SequenceItem/container in memory. SkipAsync only
            // reaches Root for abortable (non-terminal) runs, so a null here is harmless.
            run.SetRoot(null);
        }
    }

    // A Polar Align run left open would keep capturing through this run's slews and store a result taken
    // while the mount moved; end it before the first instruction, the way the guide start does.
    [System.Diagnostics.CodeAnalysis.SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "Best-effort on the start path: a fault ending the routine must not fail the run.")]
    private async Task EndOpenPolarAlignAsync(Guid id) {
        try {
            if (_polarAlignResolver?.Invoke() is { IsActive: true } polar) {
                await polar.StopForSequenceAsync(CancellationToken.None);
                LogPolarAlignEnded(id);
            }
        } catch (Exception ex) {
            LogPolarAlignEndFailed(ex, id);
        }
    }

    private async Task<(ISequenceRootContainer? Root, ISequenceContainer? BodyTop)> LoadRootAsync(Guid id, RunState run) {
        var sequences = _sequencesResolver?.Invoke();
        if (sequences is null) return (null, null);
        // Use the run's own token (the request CT is gone once StartAsync
        // returned), so an abort during load still cancels it.
        var dto = await sequences.GetAsync(id, run.Cts.Token);
        if (dto is null) return (null, null);
        // instructions_total + instructions_completed are derived from the deserialized leaf
        // instructions by the worker (UpdateProgress) — the precise denominator we
        // count completions against — so no separate inspector count is set here.
        var root = ToRootContainer(dto.Body, out var bodyTop);
        return (root, bodyTop);
    }

    public Task<OperationAcceptedDto> PauseAsync(Guid id, string? idempotencyKey, CancellationToken ct) =>
        PauseAsync(id, afterFrame: false, idempotencyKey, ct);

    public Task<OperationAcceptedDto> PauseAsync(Guid id, bool afterFrame, string? idempotencyKey, CancellationToken ct) {
        _unattendedShutdown?.NotifyUserActivity("sequencer.pause");
        // Arm the run's pause gate: the instruction or trigger in progress stops and
        // runs again from its start on Resume, and the engine suspends at that boundary
        // (SequentialStrategy). A plain Pause stops the exposure in progress too, light,
        // dark or bias (#2172, as NINA's Stop does): it is not saved or counted and is
        // taken again on Resume. With afterFrame (and for Stop after frame) the exposure
        // finishes and is filed first. A flat set and a meridian flip always finish.
        // The state flip to Paused + the sequence.paused event happen in OnPauseEntered when
        // the engine ACTUALLY suspends, never on the mere request. Idempotent, and
        // harmless for terminal/aborting runs (a cancelled token wins the gate).
        if (_runs.TryGetValue(id, out var run) && IsAbortableRun(run.State)) {
            if (!afterFrame) {
                // A Pause now overrides a pending Stop after frame: the person asked to hold the run here,
                // and the stopped frame it would have filed is gone.
                run.StopAfterFrame = false;
            }
            // While Resume is still bringing the mount back or re-centring, the run is Running with its
            // gate shut: the Pause is kept and the run stays paused when that work ends (#1589).
            run.RequestUserPause(afterFrame
                ? OpenAstroAra.Sequencer.Utility.FrameInterrupt.None
                : OpenAstroAra.Sequencer.Utility.FrameInterrupt.All);
        }
        return Task.FromResult(PlaceholderEquipmentHelpers.Accepted("sequencer.pause", idempotencyKey));
    }

    /// <summary>The run's one-line description from an instruction's progress report: the status and, when
    /// the instruction gives one, its detail — "Start guiding · Calibrating" rather than a bare "Start
    /// guiding" that left the Run tab saying nothing while the guider calibrated for minutes. Pure.</summary>
    internal static string? DescribeStatus(ApplicationStatus status) {
        var main = status.Status;
        var detail = status.Status2;
        if (string.IsNullOrWhiteSpace(main)) {
            return string.IsNullOrWhiteSpace(detail) ? main : detail;
        }
        return string.IsNullOrWhiteSpace(detail) ? main : $"{main} · {detail}";
    }

    /// <summary>How far the reporting instruction has got, 0–1, when it reports a fraction (cooling, a
    /// wait, autofocus); null when it reports none. Pure.</summary>
    internal static double? ProgressOf(ApplicationStatus status) =>
        status.Progress < 0 || status.MaxProgress <= 0
            ? null
            : Math.Clamp(status.Progress / status.MaxProgress, 0, 1);

    /// <summary>What the Run tab shows from Resume until the retried instruction reports again. The pause
    /// text ("Guiding did not start … press Resume") otherwise stood for minutes over a run that was
    /// already calibrating (2026-10-16).</summary>
    internal const string ResumedDescription = "Resumed — trying the step again";
    internal const string PausedDescription = "Paused";

    private long _lastUserResumeTicks;

    private long _runsSetGoing;

    public long RunsSetGoing => Interlocked.Read(ref _runsSetGoing);

    public void NoteRecenterEnded() => Interlocked.Increment(ref _runsSetGoing);

    public DateTimeOffset? LastUserResumeUtc =>
        Interlocked.Read(ref _lastUserResumeTicks) is > 0 and var ticks ? new DateTimeOffset(ticks, TimeSpan.Zero) : null;

    public async Task<OperationAcceptedDto> ResumeAsync(Guid id, SequenceResumeRequestDto? request, string? idempotencyKey, CancellationToken ct) {
        _unattendedShutdown?.NotifyUserActivity("sequencer.resume");
        if (!_runs.TryGetValue(id, out var asked)) {
            return PlaceholderEquipmentHelpers.Accepted("sequencer.resume", idempotencyKey);
        }
        await _stopOrResume.WaitAsync(ct).ConfigureAwait(false); // #2406 — a stop before the meridian lands before this Resume or after it
        try {
            return await ResumeAskedRunAsync(id, asked, request, idempotencyKey).ConfigureAwait(false);
        } finally {
            _stopOrResume.Release();
        }
    }

    private async Task<OperationAcceptedDto> ResumeAskedRunAsync(Guid id, RunState asked, SequenceResumeRequestDto? request, string? idempotencyKey) {
        var mountStops = MountStopsNow(); // #2067 — a stop from here on is newer than this Resume
        var asksForTheCamera = asked.CameraTurn is not null;
        var leavesTheWeatherPark = AskTheDome(asked, out var settleTheClosing); // #1901 — refuses before anything changes
        try {
            if (request?.KeepCameraAngle == true && !asked.Gate.CameraTurns.KeepAngle()) {
                throw CameraTurnNotAsked();
            }
            if (IsPaused(asked.State)) {
                await StopTheRotationReadoutAsync(id).ConfigureAwait(false);
            }
            return await ResumeRunAsync(id, mountStops, leavesTheWeatherPark, asksForTheCamera, request, idempotencyKey).ConfigureAwait(false);
        } finally {
            settleTheClosing?.Invoke(asked.State == SequenceRunState.Running || asked.ResumeRefinementInFlight);
        }
    }

    private async Task<OperationAcceptedDto> ResumeRunAsync(Guid id, long? mountStops, bool leavesTheWeatherPark, bool asksForTheCamera, SequenceResumeRequestDto? request, string? idempotencyKey) {
        if (_runs.TryGetValue(id, out var run)) {
            Interlocked.Exchange(ref _lastUserResumeTicks, DateTimeOffset.UtcNow.UtcTicks);
            // The user settles whatever pause stood: daemon custody (and adoptability) ends here.
            run.LeftToThePersonByTheSky = false;
            run.OnlyAPersonEndsThePause = false;
            run.LeftWithoutADevice = false;
            run.DaemonPaused = false;
            run.AdoptablePause = false;
            // A run that asked for the camera goes to its target and centers by itself (#2344): once is enough.
            var refinement = asksForTheCamera ? (request ?? new SequenceResumeRequestDto(null, null)) with { Recenter = false } : request;
            run.LastResume = refinement;
            run.MountStopsAtResume = mountStops;
            run.HeldByMountStop = false;
            // A focus found on an earlier Resume no longer stands in for the plan's own: the user may have touched the rig since.
            if (run.FocusedStep is { } focused) {
                focused.FocusedByResume = null;
                run.FocusedStep = null;
            }
            // The last tap wins: a Pause that was waiting for the end of a Resume's re-centre is dropped.
            run.ForgetPauseDuringRefinement();
            // 2026-12-03 — a hold for a tracking stop is settled by this tap, whichever way the Resume goes on
            // below: the reason is taken here, so neither path leaves a stale "tracking_lost" (and its alarm).
            var telescope = _telescopeServiceResolver?.Invoke();
            var trackingLostHold = run.TryClearReason(TrackingLostReasonCode);
            var wasTrackingLostHold = trackingLostHold;
            run.TryClearReason(CoolerStoppedReasonCode);
            // A flip that WORKED but whose guiding did not come back leaves the mount on its new side, so the
            // reason below for waiting does not apply: tracking goes back on first, or the guiding-loss check
            // reads "not tracking" and holds the run with no way left to turn it on from Resume.
            if (trackingLostHold && GuidingLossResumeOwed(id, run)) {
                await TurnTrackingOnForResumeAsync(telescope, id).ConfigureAwait(false);
                trackingLostHold = false;
            }
            // #2406 — Ara stopped the tracking itself while this run waited. Asked first: the checks below would read the mount
            // that stands still as a failed flip's rest. The weather may have parked the mount since: the way out of that park
            // turns the tracking on itself.
            if (run.StoppedBeforeMeridian && leavesTheWeatherPark && TryLeaveTheWeatherPark(id, run, request)) {
                return PlaceholderEquipmentHelpers.Accepted("sequencer.resume", idempotencyKey);
            }
            if (TryResumeAfterMeridianStop(id, run, refinement, asksForTheCamera, telescope)) {
                return PlaceholderEquipmentHelpers.Accepted("sequencer.resume", idempotencyKey);
            }
            // #1589 — a failed flip left the mount at rest: bring it back first, or stay paused and say why. Asked
            // before tracking is turned on: on a failed flip the mount may sit past the meridian, and only the
            // flip's own go-to back to the target turns tracking on there. A go-to it starts re-arms the
            // tracking watch itself (TryResumeAfterFailedFlip); a hold moves nothing and re-arms nothing.
            if (TryResumeAfterFailedFlip(id, run, request)) {
                return PlaceholderEquipmentHelpers.Accepted("sequencer.resume", idempotencyKey);
            }
            if (leavesTheWeatherPark && TryLeaveTheWeatherPark(id, run, request)) {
                return PlaceholderEquipmentHelpers.Accepted("sequencer.resume", idempotencyKey);
            }
            // 2026-12-03 — the run is still held here (the engine cannot move before the release below), so
            // the mount is ready before it goes on. A hold for a tracking stop: the user's Resume is the go-ahead
            // to turn tracking back on. A Resume of a run that needs tracking re-arms the tracking watch, so a mount
            // still stopped (the limit not fixed, or a stop during the user's own pause) holds the run again. A
            // darks or flats run (2026-12-04 review) is left alone: its stop was only a notification, and
            // re-arming would post it again on every pause and Resume.
            if (trackingLostHold) {
                await TurnTrackingOnForResumeAsync(telescope, id).ConfigureAwait(false);
            }
            if (wasTrackingLostHold || (run.Root is ISequenceContainer resumedRoot && NeedsTracking(resumedRoot))) {
                RearmTrackingWatchQuietly(telescope, id);
            }
            if (HoldAfterStopSinceResume(id, run)) { // tracking on can take seconds
                return PlaceholderEquipmentHelpers.Accepted("sequencer.resume", idempotencyKey);
            }
            // CAS BEFORE releasing the gate: while the engine is suspended it
            // cannot advance, so a successful Paused→Running here always gets its
            // sequence.resumed out — the resumed run can't race to Completed/
            // Stopped and starve the event (it only moves once Resume() below
            // releases it). The CAS still keeps this from resurrecting a run an
            // Abort/Stop moved past Paused (their unconditional state write +
            // token cancel win; a released gate is then harmless). Resume covers
            // BOTH paused flavors — a §58.12 awaiting-user pause is cleared by
            // the same explicit user command (that IS the user coming back).
            var takenOn = TakeOnForUser(run, SequenceRunState.Paused) || TakeOnForUser(run, SequenceRunState.PausedAwaitingUser);
            var setGoing = takenOn || run.State == SequenceRunState.Running; // or a pause that had not landed yet is taken back
            if (takenOn) {
                run.SetDescription(GuiderIsStarting(id) ? WaitsForGuiderDescription : ResumedDescription);
                _ = EmitAsync(WsEventCatalog.SequenceResumed, id, run);
                WriteCheckpointIfOwner(run, id);
                // §38.10 — while the rig sat paused on the SAME target, pointing
                // (and focus) may have drifted: plate-solve + re-center — and
                // optionally refocus — BEFORE the gate releases, while the engine
                // is still suspended and the rig idle. The background task owns
                // the gate release; every path ends in Gate.Resume().
                if (TryBeginResumeRefinement(id, run, refinement) || TryHoldResumeForGuider(id, run)) {
                    Interlocked.Increment(ref _runsSetGoing);
                    return PlaceholderEquipmentHelpers.Accepted("sequencer.resume", idempotencyKey);
                }
            }
            // Always disarm — this also cancels a pause that was requested but
            // never reached a boundary (state still Running, CAS above failed),
            // and is harmless on terminal runs. EXCEPT while a §38.10 resume
            // refinement is in flight: that task owns the release, and a
            // double-tapped Resume must not yank the gate open mid-solve.
            if (!run.ResumeRefinementInFlight) {
                run.PausedBehindDome = false;
                HoldAfterStopSinceResume(id, run);
                if (run.OpenGateUnlessMountStopped()) {
                    // #2344 — counted once the gate is open: opening it drops the pause of a watch that stopped the mount a
                    // moment ago, so that watch has to look again.
                    if (setGoing) {
                        Interlocked.Increment(ref _runsSetGoing);
                    }
                } else if (takenOn) {
                    PauseAgainAfterMountStop(id, run);
                }
            }
        }
        return PlaceholderEquipmentHelpers.Accepted("sequencer.resume", idempotencyKey);
    }

    /// <summary>#2067 — a person stopped the mount after they pressed Resume: the stop is their last word, and the run waits for
    /// another Resume.</summary>
    private bool HoldAfterStopSinceResume(Guid id, RunState run) {
        if (!PersonStoppedMountSinceResume(run)) {
            return false;
        }
        run.HeldByMountStop = true;
        LogResumeOvertakenByMountStop(id);
        return true;
    }

    /// <summary>#2067 — a Resume took the run on, a person's Stop Mount came before the gate opened: it reads paused again.</summary>
    private void PauseAgainAfterMountStop(Guid id, RunState run) {
        if (run.TryTransition(SequenceRunState.Running, SequenceRunState.Paused)) {
            run.SetDescription(PausedDescription);
            AnnouncePause(id, run, needsUser: false);
        }
    }

    private bool PersonStoppedMountSinceResume(RunState run) => MountStopWatch.PersonStoppedSince(MountStops(), run.MountStopsAtResume);

    /// <summary>The user's Resume takes a paused run on. It stops the unattended-shutdown clock again, not only when the tap
    /// came in: the pause it answers may have started the clock since then. With the look at the state in
    /// <see cref="AnnouncePause"/>, no clock is left on a run that goes on, whichever of the two is first.</summary>
    private bool TakeOnForUser(RunState run, SequenceRunState from) {
        if (!run.TryTransition(from, SequenceRunState.Running)) {
            return false;
        }
        run.PausedBehindDome = false;
        _unattendedShutdown?.NotifyUserActivity("sequencer.resume");
        return true;
    }

    // How long a Resume waits for the mount to take the tracking-on write before the run goes on anyway.
    internal static readonly TimeSpan ResumeTrackingTimeout = TimeSpan.FromSeconds(10);

    /// <summary>2026-12-04 review — guarded like the flip Resume's re-arm: a fault here must never keep the
    /// gate below shut.</summary>
    [System.Diagnostics.CodeAnalysis.SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "Runs before the resume CAS and the gate release: a mount-service fault must not leave the run paused with a shut gate. Log-and-recover boundary.")]
    private void RearmTrackingWatchQuietly(ITelescopeService? telescope, Guid id) {
        try {
            telescope?.RearmTrackingWatch();
        } catch (Exception ex) {
            LogResumeRearmFailed(ex, id);
        }
    }

    // Best effort: a mount that refuses is caught again by the re-armed watch, which holds the run again.
    // Never throws, so the gate is always released.
    [System.Diagnostics.CodeAnalysis.SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "Best-effort mount write on the user's Resume: any failure is logged and the Resume goes on (the re-armed tracking watch holds the run again if tracking stays off). CA1031's log-and-recover boundary applies.")]
    private async Task TurnTrackingOnForResumeAsync(ITelescopeService? telescope, Guid id) {
        if (telescope is null) {
            return;
        }
        try {
            await telescope.SetTrackingAsync(true, CancellationToken.None).WaitAsync(ResumeTrackingTimeout).ConfigureAwait(false);
        } catch (Exception ex) {
            LogResumeTrackingFailed(ex, id);
        }
    }

    // PauseGate.PauseEntered callback — runs on the engine worker at the moment a
    // strategy actually suspends. Running→Paused (or PausedAwaitingUser, when the
    // gate was armed by the engine itself after an urgent failure — §58.12) via
    // CAS so a concurrent Abort/Stop (which sets Aborting/Stopped unconditionally)
    // is never clobbered; parallel branches may fire this repeatedly — the CAS
    // also makes it idempotent. The Paused→PausedAwaitingUser escalation handles
    // a failure that arms an ALREADY-suspended run (a parallel branch's flip
    // failing while the user has the run paused): the next branch to reach its
    // boundary re-fires this callback and upgrades the state.
    private void OnPauseEntered(Guid sequenceId, RunState run) {
        if (run.StopAfterFrame) {
            _ = RequestCancelAsync(sequenceId, SequenceRunState.Stopped);
            return;
        }
        if (run.ResumeRefinementInFlight && !run.ResumeWaitsForPause) {
            // A target skipped while Resume brings the mount back walks the engine on to the next entry. The
            // gate there is shut by Resume's own task, which opens it when it ends, or pauses the run: for a
            // Pause, or for a parallel step that needs the user meanwhile (RunState.EndResumeRefinement).
            return;
        }
        run.Gate.CameraTurns.WithdrawIfOver();
        var kind = run.Gate.PendingKind;
        var target = kind >= OpenAstroAra.Sequencer.Utility.PauseKind.Prompt
            ? SequenceRunState.PausedAwaitingUser
            : SequenceRunState.Paused;
        // §38.10 — snapshot which target the pause interrupted, so a later
        // resume can tell "still on the same target" (re-center applies)
        // from "the plan moved on" (a re-center would slew backwards).
        // Reference identity is the cleanest test: the tree is pinned via
        // run.SetRoot for the run's lifetime. Runs on the engine thread.
        var pausedTarget = run.Root is ISequenceContainer pausedRoot ? FindActiveTarget(pausedRoot) : null;
        var mountStops = MountStopsNow(); // #1589 — a park after this one is not a failed flip's own
        if (run.TryPause(SequenceRunState.Running, target, pausedTarget, mountStops)
            || (target == SequenceRunState.PausedAwaitingUser
                && run.TryPause(SequenceRunState.Paused, SequenceRunState.PausedAwaitingUser, pausedTarget, mountStops))) {
            AnnouncePause(sequenceId, run, needsUser: kind == OpenAstroAra.Sequencer.Utility.PauseKind.AwaitingUser);
        } else if (kind == OpenAstroAra.Sequencer.Utility.PauseKind.AwaitingUser && run.State == SequenceRunState.PausedAwaitingUser) {
            // #1712 — a plan's prompt already holds the run there with no clock; a failure still starts it (repeats join). After a
            // finished shutdown a "Skip this target" comes here too: that wait had its clock.
            StartShutdownClock(sequenceId, run);
            SayTheCameraQuestionIsOver(sequenceId, run);
        }
    }

    /// <summary>§58.12 — not on a run that a person's Stop Mount holds, whatever else needs the user there (#2067): the clock's
    /// end parks the mount. What came while the clock was started is looked at after it.</summary>
    private void StartShutdownClock(Guid id, RunState run) {
        if (run.HeldByMountStop) {
            return;
        }
        _unattendedShutdown?.NotifyRunPausedAwaitingUser(id, run.RunId, newPause: run.TakeClockOfThisWait());
        if (run.State == SequenceRunState.Running) {
            // A Resume followed the state at once and took the run on before the clock was there to stop (TakeOnForUser).
            _unattendedShutdown?.NotifyUserActivity("sequencer.resume");
        } else if (run.HeldByMountStop) {
            EndCountdownAfterMountStop();
        } else if (run.State != SequenceRunState.PausedAwaitingUser) {
            _unattendedShutdown?.NotifyRunEnded(run.RunId); // a Stop or Abort got in first
        }
    }

    // Only a countdown is ended. A shutdown that already puts the rig to bed goes on, as before.
    private void EndCountdownAfterMountStop() {
        if (_unattendedShutdown?.IsCountingDown == true) {
            _unattendedShutdown.NotifyUserActivity("telescope.abort");
        }
    }

    /// <summary>Tells everybody that the run is paused. <paramref name="needsUser"/> (a failure or a hold, not a plan's own
    /// prompt) starts the §58.12 unattended-shutdown clock, and that comes first: a Resume that answers the event stops
    /// the clock, and a clock started after it would run on a rig whose user is there. Only arms a timer, so it is fine on
    /// the engine thread.</summary>
    private void AnnouncePause(Guid id, RunState run, bool needsUser) {
        if (needsUser) {
            StartShutdownClock(id, run);
        }
        var turn = run.CameraTurn is not null ? run.Gate.CameraTurns.Pending : null;
        run.AskedForTheCamera = turn is not null;
        if (turn is not null) {
            ForgetTheLastRotationReadout(id);
        }
        _ = EmitAsync(WsEventCatalog.SequencePaused, id, run);
        WriteCheckpointIfOwner(run, id);
        if (turn is not null) {
            _ = NotifyQuietlyAsync("Turn the camera", turn.Text + ".", condition: NotificationConditions.CameraTurn);
        }
    }

    public Task<OperationAcceptedDto> SkipAsync(Guid id, string? idempotencyKey, CancellationToken ct) {
        _unattendedShutdown?.NotifyUserActivity("sequencer.skip");
        // Skip whatever the run is currently executing (e.g. a target that isn't well-positioned):
        // SkipCurrentRunningItems() cancels each running item so the sequence advances to the next.
        // A no-op for a non-running run — skipping nothing is harmless, so it's always Accepted.
        if (_runs.TryGetValue(id, out var run) && IsAbortableRun(run.State)) {
            run.Root?.SkipCurrentRunningItems();
        }
        return Task.FromResult(PlaceholderEquipmentHelpers.Accepted("sequencer.skip", idempotencyKey));
    }

    public async Task<OperationAcceptedDto?> SkipTargetAsync(Guid id, string? idempotencyKey, CancellationToken ct) {
        _unattendedShutdown?.NotifyUserActivity("sequencer.skip_target");
        return _runs.TryGetValue(id, out var run) && await SkipRunningTargetAsync(run).ConfigureAwait(false)
            ? PlaceholderEquipmentHelpers.Accepted("sequencer.skip_target", idempotencyKey)
            : null;
    }

    /// <summary>How long a skip waits for the target to wind down (a frame being aborted, a slew stopping)
    /// before it answers; the target is ended either way.</summary>
    private static readonly TimeSpan SkipTargetWait = TimeSpan.FromSeconds(10);

    /// <summary>Ends the target in hand as its own failed go-to does (NINA's "skip instruction set"): every
    /// loop of it, also while the run is paused. The run then stands before the next entry, where a pause
    /// still holds it. False when no target is in hand.</summary>
    private static async Task<bool> SkipRunningTargetAsync(RunState run) {
        if (run.Root is not ISequenceContainer root || RunningTarget(root) is not { } target) {
            return false;
        }
        // Read while the target still runs: the failed flip's trigger ends with it, the mount at rest does not. With the
        // gate open the run goes on, and a flag its trigger has not cleared yet says nothing about the mount.
        run.SkippedFlip = run.Gate.IsPauseRequested && OwedFlip(run, root) is { } flip ? new SkippedFlip(flip, flip.ParkedByFailedFlip) : null;
        try {
            await target.Interrupt().WaitAsync(SkipTargetWait).ConfigureAwait(false);
        } catch (Exception ex) when (ex is TimeoutException or OperationCanceledException) {
            // Already cancelled: it ends when its step lets go.
        }
        return true;
    }

    /// <summary>The target that runs now (a deep-sky container or Simple Mode's block), or the Flats or
    /// Calibration block after the targets (ADR 0010 rule 4); null between two, and in the run's own start
    /// and end steps.</summary>
    private static ISequenceContainer? RunningTarget(ISequenceContainer container) {
        foreach (var child in container.GetItemsSnapshot().OfType<ISequenceContainer>()) {
            if (child.Status != SequenceEntityStatus.RUNNING) {
                continue;
            }
            return CanBeSkippedAsATarget(child) ? child : RunningTarget(child);
        }
        return null;
    }

    /// <summary>Whether <paramref name="block"/> runs now and is, or holds, the target that Skip target ends.</summary>
    internal static bool HoldsRunningTarget(ISequenceContainer block) =>
        block.Status == SequenceEntityStatus.RUNNING && (CanBeSkippedAsATarget(block) || RunningTarget(block) is not null);

    private static bool CanBeSkippedAsATarget(ISequenceContainer block) =>
        block is IDeepSkyObjectContainer || OpenAstroAra.Sequencer.Utility.ItemUtility.CarriesTarget(block) || IsFlatsOrCalibration(block);

    /// <summary>The blocks after the targets (ADR 0010 rule 4), found by their name: they need no guiding.</summary>
    private static bool IsFlatsOrCalibration(ISequenceContainer block) => block.Name is "Flats" or "Calibration";

    public async Task<OperationAcceptedDto> AbortAsync(Guid id, string? idempotencyKey, CancellationToken ct) {
        _unattendedShutdown?.NotifyUserActivity("sequencer.abort");
        await RequestCancelAsync(id, SequenceRunState.Aborting);
        return PlaceholderEquipmentHelpers.Accepted("sequencer.abort", idempotencyKey);
    }

    public async Task<OperationAcceptedDto> StopAsync(Guid id, string? idempotencyKey, CancellationToken ct) {
        _unattendedShutdown?.NotifyUserActivity("sequencer.stop");
        await RequestCancelAsync(id, SequenceRunState.Stopped);
        return PlaceholderEquipmentHelpers.Accepted("sequencer.stop", idempotencyKey);
    }

    public async Task<OperationAcceptedDto> StopAfterFrameAsync(Guid id, string? idempotencyKey, CancellationToken ct) {
        _unattendedShutdown?.NotifyUserActivity("sequencer.stop_after_frame");
        if (_runs.TryGetValue(id, out var run) && run.State == SequenceRunState.Running && HasFrameInProgress(run)) {
            // The pause gate waits for the running exposure; OnPauseEntered turns its landing into the stop.
            run.StopAfterFrame = true;
            await PauseAsync(id, afterFrame: true, idempotencyKey, ct);
        } else {
            await RequestCancelAsync(id, SequenceRunState.Stopped);
        }
        return PlaceholderEquipmentHelpers.Accepted("sequencer.stop_after_frame", idempotencyKey);
    }

    public Task<IReadOnlyList<Guid>> ActiveRunIdsAsync(CancellationToken ct) {
        var active = new List<Guid>();
        foreach (var id in _runs.Keys) {
            ct.ThrowIfCancellationRequested();
            if (_runs.TryGetValue(id, out var run) && IsAbortableRun(run.State)) {
                active.Add(id);
            }
        }
        return Task.FromResult<IReadOnlyList<Guid>>(active);
    }

    public Task<IReadOnlyList<Guid>> UnfinishedRunIdsAsync(CancellationToken ct) =>
        Task.FromResult<IReadOnlyList<Guid>>(_runs.Where(kv => !IsTerminal(kv.Value.State)).Select(kv => kv.Key).ToList());

    public bool HasUnfinishedRun => _runs.Any(kv => !IsTerminal(kv.Value.State));

    public bool StartBeginsNothing(Guid id) => _runs.Any(kv => !IsTerminal(kv.Value.State) && (kv.Key == id || !kv.Value.OwnFlats));

    public async Task<int> AbortActiveRunsAsync(CancellationToken ct) {
        var aborted = 0;
        // Snapshot the keys (ConcurrentDictionary.Keys copies) so a worker removing itself mid-iteration — while
        // we await below — can't matter; re-fetch each run by id since it may have changed by the time we reach it.
        foreach (var id in _runs.Keys) {
            ct.ThrowIfCancellationRequested();
            if (!_runs.TryGetValue(id, out var run)) {
                continue;
            }
            // Skip terminal AND already-Aborting runs: a re-entrant call (a fast Critical→Warn→Critical
            // oscillation) must not re-count / re-notify a run that's already being aborted.
            if (!IsAbortableRun(run.State)) {
                continue;
            }
            // Count only runs this call actually transitioned — a run that finished naturally in the TOCTOU
            // window between the check above and the cancel returns false and isn't counted.
            if (await RequestCancelAsync(id, SequenceRunState.Aborting)) {
                aborted++;
            }
        }
        return aborted;
    }

    public Task<IReadOnlyList<Guid>> PauseActiveRunsAsync(CancellationToken ct) => PauseActiveRunsAsync(adoptable: false, ct);

    public Task<IReadOnlyList<Guid>> PauseActiveRunsAsync(bool adoptable, CancellationToken ct) =>
        PauseActiveRunsAsync(adoptable, interruptFrames: adoptable, ct);

    public Task<IReadOnlyList<Guid>> PauseActiveRunsAsync(bool adoptable, bool interruptFrames, CancellationToken ct) =>
        PauseRunsWhereAsync(adoptable, interruptFrames, only: null, ct);

    public Task<IReadOnlyList<Guid>> PauseRunsAsync(IReadOnlyCollection<Guid> ids, bool interruptFrames, CancellationToken ct) =>
        PauseRunsWhereAsync(adoptable: false, interruptFrames, only: ids, ct);

    public async Task HoldRunsAfterMountStopAsync(CancellationToken ct) {
        foreach (var run in _runs.Values) {
            if (IsAbortableRun(run.State)) {
                run.HeldByMountStop = true; // before the look at the state: a run that reads paused may be about to go on
            }
        }
        EndCountdownAfterMountStop(); // after the note on the runs: from here on none starts
        await PauseActiveRunsAsync(ct).ConfigureAwait(false);
        EndGuiderStartAfterMountStop(); // after the pause: a plan's own start then ends as a paused step, not as one that failed
    }

    public bool WaitsBecauseOfFailure(Guid id, Guid runId) =>
        _runs.TryGetValue(id, out var run) && run.RunId == runId && WaitsBecauseOfFailure(run);

    // A plan's own prompt and the user's own pause have no unattended clock, and Stop Mount ended it for good (#2067).
    private static bool WaitsBecauseOfFailure(RunState run) =>
        run.State == SequenceRunState.PausedAwaitingUser && run.Gate.PendingKind == OpenAstroAra.Sequencer.Utility.PauseKind.AwaitingUser
            && !run.HeldByMountStop;

    public bool WaitsAfterMountStop(Guid id) => _runs.TryGetValue(id, out var run) && run.HeldByMountStop && IsAbortableRun(run.State);

    private Task<IReadOnlyList<Guid>> PauseRunsWhereAsync(bool adoptable, bool interruptFrames, IReadOnlyCollection<Guid>? only,
            CancellationToken ct) {
        // §35 safety pause — daemon-automated, so no NotifyUserActivity (an automated
        // reaction must never masquerade as the user coming back per §58.12). Same
        // gate-arm semantics as PauseAsync: the work in progress stops (a frame finishes
        // first) and the engine suspends; the state flip + sequence.paused event fire in OnPauseEntered.
        var paused = new System.Collections.Generic.List<Guid>();
        var goodSky = GoodSkyNow();
        var safety = _safetyReactionResolver?.Invoke();
        foreach (var id in _runs.Keys) {
            ct.ThrowIfCancellationRequested();
            if (only is not null && !only.Contains(id)) {
                continue;
            }
            if (!_runs.TryGetValue(id, out var run)) {
                continue;
            }
            var state = run.State;
            if (!IsAbortableRun(state) || state is SequenceRunState.PausedAwaitingUser) {
                continue;
            }
            // An already-Paused run is excluded so the safety engine never "adopts" a pause the
            // user (or a flip failure) owns — auto-resume must release only pauses this call
            // created. The one exception is a pause its owner marked adoptable (§42.2 star-lost
            // watch): that owner's release depends on guide steps a parked, stopped guider will
            // never send, so a later daemon pause takes it over, and both may release it. A pause that is
            // left to a person since then is not taken over.
            if (state == SequenceRunState.Paused) {
                if (run.IsTheDaemons && run.AdoptablePause && !run.OnlyAPersonEndsThePause) {
                    paused.Add(id);
                }
                continue;
            }
            // An adoptable pause is the star-lost watch's, and a guided link loss asks for the same (#2169):
            // a light in flight without guiding is stopped (not saved) and taken again on Resume. Every
            // other pause lets the frame finish.
            if (run.TakeDaemonPause(adoptable, interruptFrames: adoptable || interruptFrames, goodSky, theWeatherParks: safety?.Has(id) == true)) {
                paused.Add(id);
            }
        }
        return Task.FromResult<IReadOnlyList<Guid>>(paused);
    }

    /// <summary>Whether the run's pending pause also stops the frame in progress (tests).</summary>
    internal bool PauseInterruptsFrame(Guid id) => _runs.TryGetValue(id, out var run) && run.Gate.FrameInterruptToken.IsCancellationRequested;

    /// <summary>Whether the run's pending pause also stops a dark or bias in progress (tests).</summary>
    internal bool PauseInterruptsEveryExposure(Guid id) => _runs.TryGetValue(id, out var run) && run.Gate.ExposureInterruptToken.IsCancellationRequested;

    public Task<int> ResumeRunsAsync(IReadOnlyCollection<Guid> ids, CancellationToken ct) => ResumeRunsAsync(ids, bySafety: false, ct);

    public async Task<int> ResumeRunsAsync(IReadOnlyCollection<Guid> ids, bool bySafety, CancellationToken ct) {
        await _stopOrResume.WaitAsync(ct).ConfigureAwait(false); // #2406 — a stop before the meridian never lands on a run that goes on
        try {
            return ResumeTheDaemonsRuns(ids, bySafety, ct);
        } finally {
            _stopOrResume.Release();
        }
    }

    private int ResumeTheDaemonsRuns(IReadOnlyCollection<Guid> ids, bool bySafety, CancellationToken ct) {
        // §35 safety auto-resume — daemon-automated (no NotifyUserActivity), and it
        // deliberately does NOT clear PausedAwaitingUser: that state is a debt to the
        // user (§58.12) that only an explicit command settles. Mirrors ResumeAsync's
        // CAS-before-release ordering so the resumed event can't be starved.
        var resumed = 0;
        foreach (var id in ids) {
            ct.ThrowIfCancellationRequested();
            if (!_runs.TryGetValue(id, out var run)) {
                continue;
            }
            if (run.State == SequenceRunState.PausedAwaitingUser) {
                continue;
            }
            if (!run.IsTheDaemons) {
                // The user paused this run or stopped the mount (or already settled the daemon's pause): a daemon resume
                // never releases a pause it does not own.
                continue;
            }
            // Whoever put the run in the list. An adoptable pause that carries the mark is the guider's, after guiding ran away: guiding
            // that works again still ends it, good weather does not.
            if (run.OnlyAPersonEndsThePause && (bySafety || !run.AdoptablePause)) {
                continue;
            }
            if (!bySafety && !SkyWasSafeAllThePause(run)) {
                KeepPausedForTheSky(id, run);
                continue;
            }
            if (bySafety && run.LeftWithoutADevice) {
                continue; // the good weather does not bring the device back
            }
            if (run.PausedBehindDome && _safetyReactionResolver?.Invoke()?.DomeInTheWay() is not null) {
                continue; // #1901 — the person opens the dome and presses Resume
            }
            if (WaitsOnAMountThatStandsStill(run)) {
                run.DaemonPaused = false; // #2406 — only the person's Resume turns the tracking on again
                continue;
            }
            run.PausedBehindDome = false;
            var released = false;
            var takenOn = false;
            var goodSky = run.GoodSkyAtPause;
            run.DaemonPaused = false; // custody ends with the release, whoever releases
            run.AdoptablePause = false;
            if (run.TryTransition(SequenceRunState.Paused, SequenceRunState.Running)) {
                run.StoppedBeforeMeridian = false; // #2406 — the mount tracks again: the next Resume is an ordinary one
                _ = EmitAsync(WsEventCatalog.SequenceResumed, id, run);
                WriteCheckpointIfOwner(run, id);
                released = takenOn = true;
            } else if (run.State == SequenceRunState.Running) {
                // Pause was requested but the run never reached a boundary — the
                // disarm below genuinely un-pauses it, so it counts as released.
                released = true;
            }
            // Always disarm — also cancels a pause that was requested but never
            // reached a boundary; harmless on terminal runs (which don't count:
            // the returned figure feeds the safety.action_taken runs_resumed
            // payload and must not overstate — #731 review). EXCEPT while a
            // §38.10 resume refinement holds the gate (review #873): the user
            // already resumed this run and the refinement task owns the ONE
            // release — yanking the gate open here would let imaging continue
            // mid-plate-solve. The run still counts as released: it IS resuming.
            if (!run.ResumeRefinementInFlight && !run.OpenGateUnlessMountStopped()) {
                if (takenOn) {
                    PauseAgainAfterMountStop(id, run);
                }
                continue;
            }
            if (released) {
                Interlocked.Increment(ref _runsSetGoing); // after the gate, as in ResumeRunAsync
            }
            if (released && !bySafety && GoodSkyNow() != goodSky) {
                // #2368 — the sky turned while the gate opened. The safety engine saw the run still paused, or its own pause
                // went with the gate: the run is paused again here.
                run.RequestDaemonPause(interruptFrames: true);
                run.DaemonPaused = true;
                KeepPausedForTheSky(id, run);
                continue;
            }
            if (released) {
                resumed++;
            }
        }
        return resumed;
    }

    public Task<IReadOnlyList<Guid>> DaemonPausedRunsAsync(IReadOnlyCollection<Guid> ids, CancellationToken ct) {
        ct.ThrowIfCancellationRequested();
        var held = new List<Guid>();
        foreach (var id in ids) {
            if (!_runs.TryGetValue(id, out var run) || !run.IsTheDaemons) {
                continue; // unknown, or the user re-paused / resumed / stopped it, or stopped the mount
            }
            // A daemon pause lands at the next instruction boundary (OnPauseEntered): a 600 s sub
            // keeps the run Running with the gate armed for minutes. That pending pause is still
            // the daemon's — counting it as "the user acted" would drop the episode and the relock
            // resume with it (review round 2).
            if (PauseStands(run)) {
                held.Add(id);
            }
        }
        return Task.FromResult<IReadOnlyList<Guid>>(held);
    }

    public Task<int> HoldRunsForUserAsync(IReadOnlyCollection<Guid> ids, string reasonCode, string reasonText, CancellationToken ct) {
        // Daemon-automated (no NotifyUserActivity). The reason is set FIRST, so the sequence.paused frame
        // that lands the hold carries it (the client's safety alarm rings on it).
        var held = 0;
        foreach (var id in ids) {
            ct.ThrowIfCancellationRequested();
            if (!_runs.TryGetValue(id, out var run)) {
                continue;
            }
            var state = run.State;
            if ((state == SequenceRunState.Paused && !run.DaemonPaused) || run.HeldByMountStop) {
                continue; // the user paused it or stopped the mount: their pause, their Resume
            }
            if (state is not (SequenceRunState.Running or SequenceRunState.Paused)) {
                continue;
            }
            run.SetReason(reasonCode, reasonText);
            // From here only the user's Resume releases the run; no daemon resume may.
            run.DaemonPaused = false;
            run.AdoptablePause = false;
            // Running: the pause lands at the next boundary in PausedAwaitingUser (OnPauseEntered), which emits
            // sequence.paused and starts the §58.12 clock. Already Paused: the engine is suspended and will not
            // call OnPauseEntered again, so the hold is moved here.
            // While a Resume's go-to or re-centre owns the gate (the run reads Running), the hold is kept for
            // the refinement's end, which lands it awaiting the user (EndResumeRefinement).
            run.RequestHoldForUser();
            if (run.TryTransition(SequenceRunState.Paused, SequenceRunState.PausedAwaitingUser)) {
                AnnouncePause(id, run, needsUser: true);
            }
            held++;
        }
        return Task.FromResult(held);
    }

    public Task<TrackingRuns> RunsNeedingTrackingAsync(CancellationToken ct) {
        var holdable = new List<Guid>();
        var userPaused = new List<Guid>();
        var unfinished = 0;
        foreach (var (id, run) in _runs) {
            ct.ThrowIfCancellationRequested();
            var state = run.State;
            if (!IsAbortableRun(state)) {
                continue;
            }
            unfinished++;
            if (run.Root is not ISequenceContainer root || !NeedsTracking(root)) {
                continue; // a darks, bias or flats plan: a stopped mount spoils nothing
            }
            if (state == SequenceRunState.PausedAwaitingUser || (state == SequenceRunState.Paused && !run.DaemonPaused) || run.HeldByMountStop) {
                userPaused.Add(id);
            } else {
                holdable.Add(id);
            }
        }
        return Task.FromResult(new TrackingRuns(holdable, userPaused, unfinished));
    }

    /// <summary>2026-12-03 review — whether a run still needs the mount to track: a LIGHT exposure (blank
    /// type is LIGHT) that is in flight or not yet taken, or one a running loop may take again (a container
    /// with conditions that is still running). A disabled one never runs.</summary>
    internal static bool NeedsTracking(ISequenceContainer root) {
        return Walk(root, root.Status == SequenceEntityStatus.RUNNING && Loops(root));

        static bool Walk(ISequenceContainer container, bool inRunningLoop) {
            foreach (var item in container.GetItemsSnapshot()) {
                if (item.Status == SequenceEntityStatus.DISABLED) {
                    continue;
                }
                if (item is ISequenceContainer child) {
                    if (Walk(child, inRunningLoop || (child.Status == SequenceEntityStatus.RUNNING && Loops(child)))) {
                        return true;
                    }
                } else if (item is IExposureItem exposure && OpenAstroAra.Sequencer.Utility.UnguidedExposureWriter.IsLight(exposure)
                        && (inRunningLoop || item.Status is SequenceEntityStatus.CREATED or SequenceEntityStatus.RUNNING)) {
                    return true;
                }
            }
            return false;
        }

        static bool Loops(ISequenceContainer container) =>
            container is OpenAstroAra.Sequencer.Conditions.IConditionable conditionable && conditionable.GetConditionsSnapshot().Count > 0;
    }

    public async Task<int> SkipActiveRunsAsync(CancellationToken ct) {
        // §42.2 skip_target — daemon-automated (no NotifyUserActivity). The whole
        // target ends, as SkipTargetAsync; outside a target the step in hand
        // does. A no-op for suspended/terminal runs, and for the Flats and
        // Calibration blocks: a guide star lost behind a closed panel must not
        // cost the frames that need no guiding.
        var skipped = 0;
        foreach (var id in _runs.Keys) {
            ct.ThrowIfCancellationRequested();
            if (!_runs.TryGetValue(id, out var run)) {
                continue;
            }
            if (run.State != SequenceRunState.Running) {
                continue;
            }
            if (run.Root is ISequenceContainer root && RunningTarget(root) is { } inHand && IsFlatsOrCalibration(inHand)) {
                continue;
            }
            // Between two steps, or before the first one, nothing runs: the reaction must not tell the user of a skip then.
            if (await SkipRunningTargetAsync(run).ConfigureAwait(false) || run.Root?.SkipCurrentRunningItems() > 0) {
                skipped++;
            }
        }
        return skipped;
    }

    public Task<OpenAstroAra.Astrometry.Coordinates?> GetActiveTargetCoordinatesAsync(Guid id, CancellationToken ct) {
        ct.ThrowIfCancellationRequested();
        if (!_runs.TryGetValue(id, out var run) || run.Root is not ISequenceContainer root) {
            return Task.FromResult<OpenAstroAra.Astrometry.Coordinates?>(null);
        }
        var target = FindActiveTarget(root);
        return Task.FromResult(target is null ? null : TargetCoordinates(target));
    }

    /// <summary>#1890 — the active target in either plan shape: a deep-sky container, else a Simple
    /// Mode block (a plain SequentialContainer carrying the target's slew and AboveHorizonCondition).
    /// The running block wins; with none running, the first block that has not run yet. A block that
    /// already ran or never runs (FINISHED, SKIPPED, FAILED, DISABLED) is never the target, so a pause between two blocks does not
    /// slew back to the finished one; when every block has run the result is null.</summary>
    internal static ISequenceContainer? FindActiveTarget(ISequenceContainer root) {
        if (FindActiveDeepSkyTarget(root) is { } dso) return dso;
        ISequenceContainer? first = null;
        ISequenceContainer? running = null;
        Walk(root);
        return running ?? first;

        void Walk(ISequenceContainer container) {
            foreach (var item in container.GetItemsSnapshot()) {
                if (item is not ISequenceContainer child) continue;
                var around = running;
                if (OpenAstroAra.Sequencer.Utility.ItemUtility.CarriesTarget(child)) {
                    if (child.Status is not (SequenceEntityStatus.FINISHED or SequenceEntityStatus.SKIPPED or SequenceEntityStatus.FAILED or SequenceEntityStatus.DISABLED)) {
                        first ??= child;
                    }
                    if (child.Status == SequenceEntityStatus.RUNNING) {
                        running = child;
                    }
                }
                // A panel that runs inside a target block is the target, not the block around it.
                Walk(child);
                if (!ReferenceEquals(running, around) || (running is not null && child.Status == SequenceEntityStatus.RUNNING)) return;
            }
        }
    }

    /// <summary>The coordinates of a target found by <see cref="FindActiveTarget"/>.</summary>
    internal static OpenAstroAra.Astrometry.Coordinates? TargetCoordinates(ISequenceContainer target) =>
        target is IDeepSkyObjectContainer dso ? dso.Target?.InputCoordinates?.Coordinates
            : OpenAstroAra.Sequencer.Utility.ItemUtility.BlockTargetCoordinates(target);

    /// <summary>Prefer the RUNNING target container (the one a pause interrupted) over the
    /// plan's first, so a multi-target plan re-centers the right target. Reads the live plan
    /// tree via <see cref="ISequenceContainer.GetItemsSnapshot"/> — sibling parallel branches
    /// only observe a pause at their next gate check, so parts of the tree can still be
    /// mutating while this walk runs.</summary>
    internal static IDeepSkyObjectContainer? FindActiveDeepSkyTarget(ISequenceContainer root) {
        IDeepSkyObjectContainer? first = null;
        IDeepSkyObjectContainer? running = null;
        Walk(root);
        return running ?? first;

        void Walk(ISequenceContainer container) {
            foreach (var item in container.GetItemsSnapshot()) {
                if (item is IDeepSkyObjectContainer dso) {
                    first ??= dso;
                    if (dso.Status == SequenceEntityStatus.RUNNING) {
                        running = dso;
                        return;
                    }
                }
                if (item is ISequenceContainer child) {
                    Walk(child);
                    if (running is not null) {
                        return;
                    }
                }
            }
        }
    }

    /// <summary>What the user is told when a step of a run fails: the target it failed in and the
    /// failure's own words, e.g. "A step failed in M51: Mount position unverified: ... press Home ...".
    /// A trigger or condition (an autofocus, a re-centre) is named after the target:
    /// "A step failed in M51 (Autofocus after filter change): ...". Never a C# type name: a failure with no words falls back to
    /// the entity's name.</summary>
    internal static string FailureText(ISequenceEntity entity, Exception? ex) {
        var name = string.IsNullOrWhiteSpace(entity.Name) ? null : entity.Name.Trim();
        var step = entity is ISequenceItem;
        var target = entity is ISequenceItem item ? TargetNameOf(item) : TargetNameAt(entity.Parent);
        var lead = target is null ? "A step failed" : $"A step failed in {target}";
        if (!step) {
            // A trigger's name is empty unless the user named it: say its kind ("Autofocus after filter change").
            lead = $"{lead} ({name ?? Humanize(entity.GetType().Name)})";
        }
        var detail = ex?.Message?.Trim();
        if (string.IsNullOrWhiteSpace(detail)) {
            detail = step ? name : null;
        }
        return detail is null ? $"{lead}." : $"{lead}: {detail}";
    }

    /// <summary>The target a trigger or condition hangs on: its own container when that is a target, else
    /// the nearest target above it.</summary>
    private static string? TargetNameAt(ISequenceContainer? container) => container switch {
        null => null,
        IDeepSkyObjectContainer dso when !string.IsNullOrWhiteSpace(dso.Target?.TargetName) => dso.Target.TargetName,
        _ when IsTargetBlock(container) && !string.IsNullOrWhiteSpace(container.Name) => container.Name,
        _ => TargetNameOf(container),
    };

    /// <summary>A target as the client writes it (imaging_run_body.dart): a plain container named for the
    /// target and carrying an AboveHorizonCondition (the marker <see cref="SequencePlanBuilder"/> reads too).</summary>
    private static bool IsTargetBlock(ISequenceContainer container) =>
        container is OpenAstroAra.Sequencer.Conditions.IConditionable conditionable
        && conditionable.GetConditionsSnapshot().OfType<OpenAstroAra.Sequencer.Conditions.AboveHorizonCondition>().Any();

    /// <summary>Whether a plan moves the mount: an enabled go-to, Center and Rotate, park or Find Home step,
    /// or an enabled meridian flip or drift re-centre trigger, anywhere in it. A disabled step or trigger
    /// never runs.</summary>
    internal static bool MovesMount(ISequenceContainer container) {
        if (container is ITriggerable triggerable) {
            foreach (var trigger in triggerable.GetTriggersSnapshot()) {
                if (trigger.Status != SequenceEntityStatus.DISABLED && trigger is OpenAstroAra.Sequencer.Trigger.MeridianFlip.MeridianFlipTrigger
                        or OpenAstroAra.Sequencer.Trigger.Platesolving.CenterAfterDriftTrigger) {
                    return true;
                }
            }
        }
        foreach (var item in container.GetItemsSnapshot()) {
            if (item.Status == SequenceEntityStatus.DISABLED) {
                continue;
            }
            if (item is ISequenceContainer child ? MovesMount(child) : IsMountMove(item)) {
                return true;
            }
        }
        return false;
    }

    private static bool IsMountMove(ISequenceItem item) =>
        item is OpenAstroAra.Sequencer.SequenceItem.Telescope.SlewScopeToRaDec
            or OpenAstroAra.Sequencer.SequenceItem.Telescope.SlewScopeToAltAz
            or OpenAstroAra.Sequencer.SequenceItem.Platesolving.CenterAndRotate
            or OpenAstroAra.Sequencer.SequenceItem.Telescope.ParkScope
            or OpenAstroAra.Sequencer.SequenceItem.Telescope.FindHome;

    /// <summary>Whether the stored plan <paramref name="id"/> moves the mount (<see cref="MovesMount"/>). False
    /// for an unknown id or a body that does not load: the run's own load reports that.</summary>
    public async Task<bool> PlanMovesMountAsync(Guid id, CancellationToken ct) {
        var dto = await (_sequencesResolver?.Invoke()?.GetAsync(id, ct) ?? Task.FromResult<SequenceDto?>(null)).ConfigureAwait(false);
        return dto is not null && _deserializer.TryDeserialize(dto.Body, out var top, out _) && top is not null && MovesMount(top);
    }

    /// <summary>#1596 — the reason a finished run imaged nothing: every target in the tree (a deep-sky
    /// container, or Simple Mode's target block) has no finished instruction under it (its conditions
    /// were false, so the root skipped its steps). Null when there is no target or any target ran.</summary>
    internal static (string Code, string Text)? SkippedTargetsReason(ISequenceContainer root) {
        var names = new List<string>();
        var ran = false;
        Walk(root);
        return names.Count > 0 && !ran
            ? ("target_skipped", $"Skipped, nothing was imaged: {string.Join(", ", names)} did not run ({(names.Count == 1 ? "its" : "their")} start conditions were not met).")
            : null;

        void Walk(ISequenceContainer container) {
            foreach (var item in container.GetItemsSnapshot()) {
                if (item is IDeepSkyObjectContainer dso) {
                    if (HasFinishedLeaf(dso)) ran = true;
                    else names.Add(string.IsNullOrWhiteSpace(dso.Target?.TargetName) ? "the target" : dso.Target.TargetName);
                } else if (item is ISequenceContainer block && IsTargetBlock(block)) {
                    if (HasFinishedLeaf(block)) ran = true;
                    else names.Add(string.IsNullOrWhiteSpace(block.Name) ? "the target" : block.Name);
                } else if (item is ISequenceContainer child) {
                    Walk(child);
                }
            }
        }

        static bool HasFinishedLeaf(ISequenceContainer c) =>
            c.GetItemsSnapshot().Any(i => i is ISequenceContainer sub ? HasFinishedLeaf(sub) : i.Status == SequenceEntityStatus.FINISHED);
    }

    /// <summary>
    /// Whether a run can still be aborted: not terminal (Completed/Failed/Stopped) and not already in the
    /// transient Aborting state. The §29 disk-space monitor's "abort on critical" path uses this (via
    /// <see cref="AbortActiveRunsAsync"/>) so a re-entrant abort doesn't double-count an in-flight abort.
    /// Note: in-memory runs don't survive a daemon restart, so a post-restart Ok→Critical transition finds no
    /// active runs and aborts nothing.
    /// </summary>
    public static bool IsAbortableRun(SequenceRunState state) =>
        !IsTerminal(state) && state != SequenceRunState.Aborting;

    // IHostedService — explicit impl so it doesn't collide with the public
    // StartAsync(Guid, ...) above. On daemon shutdown, cancel every live run so
    // in-flight workers stop promptly instead of being abandoned mid-execution
    // (the §28.2 reconciler still classifies whatever checkpoint survives).
    Task IHostedService.StartAsync(CancellationToken cancellationToken) => Task.CompletedTask;

    async Task IHostedService.StopAsync(CancellationToken cancellationToken) {
        var workers = new System.Collections.Generic.List<Task>();
        foreach (var run in _runs.Values) {
            if (IsTerminal(run.State)) continue;
            // Narrow race: a run that finished its execution this instant (worker
            // about to set Completed) gets marked Stopped here and reports
            // "stopped" instead of "complete". Acceptable at shutdown — the run
            // did stop, and the §28.2 reconciler (which keys off the checkpoint,
            // cleared by the worker's finally) is unaffected.
            run.State = SequenceRunState.Stopped;
            try {
                await run.Cts.CancelAsync();
            } catch (ObjectDisposedException) {
                // Worker reached terminal + disposed concurrently — already ending.
            }
            if (run.Worker is { } w) workers.Add(w);
        }
        if (workers.Count == 0) return;
        try {
            // Let the cancelled workers run their finally (checkpoint clear + CTS
            // dispose) so a clean stop leaves no leftover checkpoint — but never
            // past the host's shutdown deadline; the §28.2 reconciler is the
            // safety net for anything that doesn't finish in time. RunWorkerAsync
            // never throws (it catches everything), so WhenAll only completes.
            await Task.WhenAll(workers).WaitAsync(cancellationToken);
        } catch (OperationCanceledException) {
            // Host shutdown deadline hit — leave the rest to the §28.2 reconciler.
        }
    }

    public static bool IsTerminal(SequenceRunState s) =>
        s is SequenceRunState.Completed or SequenceRunState.Failed or SequenceRunState.Stopped;

    /// <summary>
    /// Atomically reserve the run slot for <paramref name="id"/>. Returns the
    /// owned <see cref="RunState"/> if this caller won (absent slot, or replacing
    /// a finished run), or null if a live run already owns it. A run built but not
    /// installed (lost the race) is disposed here so its CTS never leaks — and
    /// because the disposal stays local to this helper, the run the caller uses is
    /// provably never disposed.
    /// Called through <see cref="TryReserveOnlyRun"/>, which looks for the run of another plan.
    /// </summary>
    private RunState? TryReserveRun(Guid id, bool ownFlats, bool nextDawnOnly) {
        var run = new RunState { EstimateCacheTtlMs = EstimateCacheTtlMsForTests, OwnFlats = ownFlats, NextDawnOnly = nextDawnOnly };
        var reserved = _runs.AddOrUpdate(id, run, (_, existing) => IsTerminal(existing.State) ? run : existing);
        if (ReferenceEquals(reserved, run)) {
            return run;
        }
        run.Dispose();
        return null;
    }

    /// <summary>
    /// Transition a live run to Aborting/Stopped and cancel its token. No-ops on
    /// an already-terminal run so we never touch a disposed CTS; the CancelAsync
    /// is still guarded against the narrow worker-disposes-during-abort race.
    /// </summary>
    // Returns true when this call actually transitioned the run (false when the run was missing or already
    // terminal) — so AbortActiveRunsAsync counts only runs it really stopped, not ones that finished naturally
    // in the TOCTOU window between the abortability check and here.
    private async Task<bool> RequestCancelAsync(Guid id, SequenceRunState desired) {
        // Also bail on an already-Aborting run: this closes the TOCTOU window where a concurrent abort (a user
        // AbortAsync or a second AbortActiveRunsAsync) sets Aborting between the caller's abortability check and
        // here — the losing writer returns false and isn't counted (no inflated "Sequence halted" tally). A
        // run heading to a terminal state via Aborting still terminates; re-labelling it adds nothing.
        if (!_runs.TryGetValue(id, out var run) || IsTerminal(run.State) || run.State == SequenceRunState.Aborting) return false;
        run.SetReason(null, null); // #1596 — before the state, so a Stopped status never carries it
        _lettingGo[run] = id; // before the state too: a plan that starts right after it waits for the last step
        run.State = desired;
        _unattendedShutdown?.NotifyRunEnded(run.RunId); // after the state: a sign of the person meanwhile starts no countdown (#2409)
        try {
            await run.Cts.CancelAsync();
        } catch (ObjectDisposedException) {
            // Worker reached terminal + disposed the CTS between the check above
            // and here — the run is already ending, nothing more to cancel.
        }
        _ = WatchLastStepAsync(id, run);
        return true;
    }

    // Checkpoint ownership — only the run that currently owns active/current.json
    // writes or clears it, so concurrent runs (should they occur) can't stomp each
    // other's §28 checkpoint. The latest run to start takes ownership.
    private void ClaimCheckpoint(RunState run) {
        lock (_checkpointGate) { _checkpointOwner = run.RunId; }
    }

    /// <summary>#1219 — the shortest gap between two progress-driven checkpoint writes (lifecycle writes
    /// are immediate). Tests shorten it.</summary>
    internal static TimeSpan CheckpointMinInterval { get; set; } = TimeSpan.FromSeconds(1);

    private void WriteCheckpointIfOwner(RunState run, Guid sequenceId) {
        if (_checkpoint is null) return;
        lock (_checkpointGate) {
            if (_checkpointOwner != run.RunId) return;
            _checkpoint.Write(run.ToDto(sequenceId));
        }
    }

    private void ClearCheckpointIfOwner(RunState run) {
        if (_checkpoint is null) return;
        lock (_checkpointGate) {
            if (_checkpointOwner != run.RunId) return;
            _checkpoint.Clear();
            _checkpointOwner = Guid.Empty;
        }
    }

    /// <summary>Evict the oldest terminal runs once retention exceeds the cap (live runs are kept).</summary>
    private void PruneTerminalRuns() {
        var count = _runs.Count;
        if (count <= MaxRetainedRuns) return;
        var terminal = _runs.Where(kv => IsTerminal(kv.Value.State))
                            .OrderBy(kv => kv.Value.StartedUtc)
                            .ToList();
        var toRemove = count - MaxRetainedRuns;
        foreach (var kv in terminal) {
            if (toRemove-- <= 0) break;
            // Value-matching removal: only evict if this exact RunState is still
            // stored, so a same-id restart between the snapshot and here can't
            // delete the new live run.
            if (_runs.TryRemove(new System.Collections.Generic.KeyValuePair<Guid, RunState>(kv.Key, kv.Value))) {
                kv.Value.Dispose();
            }
        }
    }

    /// <summary>
    /// Deserialize the body and present it as a runnable
    /// <see cref="ISequenceRootContainer"/>. A body whose top node is already a
    /// root container is used directly; any other container is wrapped in a fresh
    /// root so the <see cref="Sequencer"/> can drive it. Returns null when the
    /// body can't be deserialized.
    /// </summary>
    private ISequenceRootContainer? ToRootContainer(JsonElement body) =>
        ToRootContainer(body, out _);

    private ISequenceRootContainer? ToRootContainer(JsonElement body, out ISequenceContainer? bodyTop) {
        bodyTop = null;
        if (!_deserializer.TryDeserialize(body, out var container, out _) || container is null) {
            return null;
        }
        bodyTop = container;
        if (container is ISequenceRootContainer root) {
            return root;
        }
        var wrapper = new SequenceRootContainer();
        wrapper.Add(container);
        return wrapper;
    }

    // Flatten the container tree to its ordered leaf instructions (containers are
    // themselves ISequenceItems; only non-containers are real instructions).
    internal static List<ISequenceItem> CollectLeaves(ISequenceItem root) {
        var leaves = new List<ISequenceItem>();
        void Walk(ISequenceItem item) {
            // #1155 — a DISABLED item (and everything under it) never runs: it is not part of
            // instructions_total, the same way the ETA's Full() leaves it out of the time estimate.
            if (item.Status == SequenceEntityStatus.DISABLED) {
                return;
            }
            if (item is ISequenceContainer c) {
                foreach (var child in c.GetItemsSnapshot()) {
                    Walk(child);
                }
            } else {
                leaves.Add(item);
            }
        }
        Walk(root);
        return leaves;
    }

    internal static int CountTerminalLeaves(List<ISequenceItem> leaves) {
        var n = 0;
        foreach (var leaf in leaves) {
            // #1155 — DISABLED leaves are no longer collected (they never run), so total and
            // completed both count only what the run can execute; a leaf disabled live after
            // collection is still terminal (it will never run) and counts as done.
            if (leaf.Status is SequenceEntityStatus.FINISHED or SequenceEntityStatus.FAILED
                            or SequenceEntityStatus.SKIPPED or SequenceEntityStatus.DISABLED) {
                n++;
            }
        }
        return n;
    }

    // The first RUNNING leaf — current_instruction_index is a single value. Under a
    // ParallelStrategy container several leaves can be RUNNING at once; this reports
    // the first and drops the rest (acceptable for the single-index API).
    internal static int? RunningLeafIndex(List<ISequenceItem> leaves) {
        for (var i = 0; i < leaves.Count; i++) {
            if (leaves[i].Status == SequenceEntityStatus.RUNNING) {
                return i;
            }
        }
        return null;
    }

    // Sequence execution is a background log-and-recover boundary: an instruction
    // can throw anything (hardware/SDK/parse/domain), and an escaped exception
    // must mark the run Failed + notify, never crash the daemon. CA1031 sanctions
    // a general catch at exactly this kind of boundary.
    [System.Diagnostics.CodeAnalysis.SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "Top-level sequence-run boundary: arbitrary instruction code executes here, so any escaped exception must be caught, logged, surfaced as a Failed run via WS, and contained — letting it propagate would fault the background worker and take down the daemon. CA1031's 'boundary that logs and recovers' exception applies.")]
    private async Task RunWorkerAsync(Guid sequenceId, RunState run, ISequenceRootContainer root) {
        // Declared ahead of the try so the catch blocks can seal+drain it before
        // their terminal emits; null until the run body constructs it.
        CoalescingAsyncPublisher? progressPublisher = null;
        CoalescingCheckpointWriter? checkpointWriter = null;
        // Same hoisting for the §42.4 failure-report drain: the exception/cancellation
        // paths below must also await in-flight failure emits before their terminal
        // emits, or an instruction_failed could land after sequence.failed/stopped
        // (review finding).
        Func<Task>? drainFailureReports = null;
        // The run's §40 catalog session; null when no frame repository is wired
        // or its creation failed. Closed in the finally on every terminal path.
        Guid? captureSession = null;
        try {
            // If an abort/stop landed before this worker started (in the window
            // between StartAsync spawning it and it running), skip both the
            // execution AND the misleading "sequence.started" event — fall
            // straight through to the terminal (aborted/stopped) emit below.
            if (run.State is not (SequenceRunState.Aborting or SequenceRunState.Stopped)) {
                run.State = SequenceRunState.Running;
                // Flatten the tree to the ordered leaf instructions; their Status
                // drives precise instructions_completed / current_instruction_index.
                // (instructions_total = leaf count, the same denominator we count
                // against.) Held on the RunState — NOT a local — because a §38.9
                // live edit re-bases it mid-run; every reader below re-fetches
                // run.Leaves so it always counts against the current plan shape.
                run.SetLeaves(CollectLeaves(root));
                run.UpdateProgress(run.Leaves.Count, completed: 0, runningIndex: null);
                await EmitAsync(WsEventCatalog.SequenceStarted, sequenceId, run);

                // §42.4 — sequence.instruction_failed: the engine raises FailureEvent with the
                // item already FAILED exactly once per failure OCCURRENCE (the exception and
                // validation paths, plus the retries-exhausted transition in SequenceItem.Run) —
                // so this single subscription IS the whole reporting channel. One event source
                // means one reporter per occurrence: no per-leaf latch to race a status scan
                // against (the round-3 review's duplicate under ParallelStrategy), and no latch
                // to go stale when a loop container resets and re-fails a child between progress
                // ticks (the round-2 review's swallowed repeat). Mid-attempt raises arrive with
                // the item still RUNNING (it may yet succeed on a retry) and are skipped; the
                // engine raises again, FAILED, if the attempts run out. This is the
                // instruction-level failure channel; the §42.4 equipment.fault publishes cover
                // the mediator degrade paths that complete "successfully" at this level.
                //
                // Ordering: RaiseFailureEvent dispatches subscribers synchronously up to their
                // first await (async-method prefix + Task.WhenAll's eager enumeration in
                // InvokeAsync), so the lock section below — including registering the emit in
                // failureEmits — completes on the failing thread inside the raise statement,
                // before the engine can reset the leaf or let Start() return. The terminal
                // drain therefore sees every emit the run ever started.
                var failedGate = new object();
                var failureEmits = new List<Task>(); // every emit ever started, guarded by failedGate
                async Task DrainFailureReportsAsync() {
                    // The terminal-ordering barrier: await every emit before the terminal event,
                    // or a still-publishing instruction_failed could land after it.
                    Task[] pending;
                    lock (failedGate) {
                        pending = [.. failureEmits];
                    }
                    await Task.WhenAll(pending);
                }
                drainFailureReports = DrainFailureReportsAsync;
                Task OnLeafFailure(object _, OpenAstroAra.Sequencer.Utility.SequenceEntityFailureEventArgs args) {
                    if (args.Entity is ISequenceTrigger or OpenAstroAra.Sequencer.Conditions.ISequenceCondition && args.Entity.Status == SequenceEntityStatus.FAILED) {
                        // A failed trigger (an autofocus, a re-centre) or condition is no step of the plan, so it has
                        // no instruction_failed index; the run's end state and the user still hear why.
                        lock (failedGate) {
                            var entityFailure = FailureText(args.Entity, args.Exception);
                            if (run.RecordFailure(entityFailure)) {
                                var notify = NotifyQuietlyAsync("A plan step failed", entityFailure,
                                    NotificationSeverity.Error, sequenceId);
                                failureEmits.Add(notify);
                                return notify;
                            }
                        }
                        return Task.CompletedTask;
                    }
                    if (args.Entity is not ISequenceItem item || item.Status != SequenceEntityStatus.FAILED) {
                        return Task.CompletedTask; // mid-attempt raise — not (yet) a FAILED transition
                    }
                    var index = run.Leaves.IndexOf(item);
                    if (index < 0) {
                        return Task.CompletedTask; // a container reports through its leaves
                    }
                    lock (failedGate) {
                        var name = item.Name;
                        var label = string.IsNullOrWhiteSpace(name) ? item.GetType().Name : name;
                        LogInstructionFailed(sequenceId, index, label);
                        // 2026-12-03 — a refused go-to skipped the only target and the run read "Completed" with
                        // no reason. Each failure is kept for the run's end state, and the user is told the first
                        // time each distinct failure happens (a step failing on every loop pass is one entry).
                        var failure = FailureText(item, args.Exception);
                        var emit = EmitInstructionFailedAsync(sequenceId, run, index, label);
                        if (run.RecordFailure(failure)) {
                            emit = Task.WhenAll(emit, NotifyQuietlyAsync("A plan step failed", failure,
                                NotificationSeverity.Error, sequenceId));
                        }
                        failureEmits.Add(emit);
                        return emit;
                    }
                }
                root.FailureEvent += OnLeafFailure;

                // §60.9 progress back-pressure: equipment instructions (TakeExposure et al.)
                // report at capture rates, and the old per-tick fire-and-forget queued one
                // publish task per tick with nothing bounding the backlog. The coalescing
                // single-flight pump keeps at most ONE sequence.progress publish in flight
                // and collapses a burst into one trailing publish carrying the freshest run
                // state (read at publish time). Lifecycle events stay unthrottled.
                progressPublisher = new CoalescingAsyncPublisher(
                    () => EmitAsync(WsEventCatalog.SequenceProgress, sequenceId, run));
                // #1219 — the checkpoint write that rides every progress report is rate-limited:
                // a solver's per-line output (#1188) reaches this sink, and each report used to
                // serialize + move the checkpoint on the SD card.
                checkpointWriter = new CoalescingCheckpointWriter(
                    () => WriteCheckpointIfOwner(run, sequenceId), CheckpointMinInterval);
                var checkpoints = checkpointWriter;
                var publisher = progressPublisher;
                // In order and at once: a step says what the user must do and then pauses the run, and whoever
                // reads "paused" must read that text with it.
                var progress = new OpenAstroAra.Sequencer.Utility.InOrderProgress<ApplicationStatus>(status => {
                    if (status.Source == CameraService.ColdSensorWaitSource && string.IsNullOrEmpty(status.Status)) {
                        run.ShowRunningLeafAgain(); // the wait is over: the line says what the light does, not that it waits
                    }
                    // Tree-derived status first, so the instruction's own report wins.
                    RefreshLiveStatus(run);
                    // #1596 — only the executor's wait / refusal report is a reason; any other flip report
                    // (the flip proper, its closing empty one) ends it. #1747 — the wait carries its seconds
                    // left, and a refusal has its own code so no client reads it as a wait.
                    // 2026-12-03 — a tracking_lost hold is kept over all three (SetMeridianReason).
                    if (status.Source == MeridianFlipExecutor.WaitSource) {
                        var wait = status as MeridianFlipExecutor.WaitStatus;
                        run.MeridianFlipUnconfirmed = wait?.Unconfirmed == true;
                        run.SetMeridianReason("meridian", status.Status, wait?.SecondsLeft);
                    } else if (status.Source == MeridianFlipExecutor.RefusedSource) {
                        run.MeridianFlipUnconfirmed = false;
                        run.SetMeridianReason("meridian_refused", status.Status);
                    } else if (status.Source == "MeridianFlip") {
                        run.MeridianFlipUnconfirmed = false;
                        run.SetMeridianReason(null, null);
                    }
                    run.SetDescription(DescribeStatus(status));
                    run.SetProgress(ProgressOf(status));
                    // Not on the step's thread: the checkpoint is a write to the SD card.
                    ThreadPool.QueueUserWorkItem(_ => {
                        publisher.Poke();
                        checkpoints.Poke();
                    });
                });

                // §40/§50 — this run owns its own catalog session: frames its
                // instructions capture land grouped per-run instead of in the
                // shared manual bucket. The id rides CaptureSessionScope
                // (AsyncLocal), flowing through the whole awaited instruction
                // chain into the camera's frame-register step with no mediator
                // interface changes — and concurrent runs each see their own.
                // Catalog trouble must never block imaging: creation failure
                // logs and the run proceeds session-less (manual fallback).
                captureSession = await TryOpenRunSessionAsync(run.Cts.Token);
                run.CaptureSessionId = captureSession;
                if (captureSession is Guid sid) {
                    CaptureSessionScope.Enter(sid);
                    _runSessions?.Enter(sid);
                    await EmitSessionAsync(WsEventCatalog.SessionStarted, sid);
                }

                // Real execution. Sequencer.Start runs MainContainer.Run with
                // Initialize/Teardown and swallows OperationCanceledException, so
                // cancellation surfaces via run.Cts below rather than as a throw.
                // §37.5 — the max-sequence-runtime watchdog runs alongside the
                // engine and requests a graceful STOP (the user-stop path, so
                // the terminal emit is sequence.stopped) once the run exceeds
                // the profile's cap. Linked to run.Cts so any terminal path
                // also ends the watchdog; drained in the finally so its stop
                // request can't land on a later run of the same id.
                var sequencer = new OpenAstroAra.Sequencer.Sequencer(root);
                using var capCts = CancellationTokenSource.CreateLinkedTokenSource(run.Cts.Token);
                var capTask = WatchRuntimeCapAsync(sequenceId, run, capCts.Token);
                // Instructions that never report progress (TakeExposure) still move the
                // status: poll the running leaf until the engine returns.
                var pollTask = PollLiveStatusAsync(run, () => {
                    publisher.Poke();
                    checkpoints.Poke();
                }, capCts.Token);
                try {
                    await sequencer.Start(progress, skipIssuePrompt: true, run.Cts.Token);
                } finally {
                    // The last frames are still being written in the background: they land in this
                    // run's session before it ends and before the terminal event reports the run.
                    await FinishPendingSavesAsync(sequenceId, run.Cts.IsCancellationRequested);
                    await capCts.CancelAsync();
                    await capTask;
                    await pollTask;
                    checkpoints.Flush(); // the freshest progress state lands before the terminal write
                }

                // Final snapshot — fast instructions may finish without firing a
                // progress tick, so settle the completed count after the run.
                var finalLeaves = run.Leaves;
                run.UpdateProgress(finalLeaves.Count, CountTerminalLeaves(finalLeaves), runningIndex: null);
                // The last frame is filed after the live status was last read.
                await RefreshFrameCountAsync(run, CancellationToken.None);
                // Every instruction_failed for this run is published before its
                // terminal event below.
                await DrainFailureReportsAsync();

                // r1 ordering: seal (late queued Progress<T> ticks become no-ops — the
                // #648 lesson) and drain any in-flight/trailing progress publish BEFORE
                // the terminal event below, so sequence.progress can never arrive after
                // sequence.complete/stopped/aborted for this run.
                await progressPublisher.SealAndDrainAsync();
            }

            // Terminal transition is driven by the state Abort/Stop set before
            // cancelling (Sequencer.Start swallows OperationCanceledException, so
            // it returns normally on cancel). No discrete "Aborted" state — the
            // DTO enum folds abort + stop into Stopped; the WS event type carries
            // the distinction.
            // The state comes before its event, here and wherever a run changes state: a client reads the
            // state again when it hears the event, and must not read the old one.
            run.SetReason(null, null); // #1596 — a run that is over is not waiting on the meridian
            if (run.State == SequenceRunState.Aborting) {
                run.State = SequenceRunState.Stopped;
                await EmitAsync(WsEventCatalog.SequenceAborted, sequenceId, run);
            } else if (run.State == SequenceRunState.Stopped) {
                if (!run.EndReported) {
                    await EmitAsync(WsEventCatalog.SequenceStopped, sequenceId, run);
                }
            } else if (run.Cts.IsCancellationRequested) {
                // Defensive: cancelled but the Aborting/Stopped marker was lost
                // to a race — treat as a stop rather than reporting completion.
                run.State = SequenceRunState.Stopped;
                await EmitAsync(WsEventCatalog.SequenceStopped, sequenceId, run);
            } else {
                // Set CompletedUtc (under the lock) before the volatile State
                // write, so a reader that observes Completed always also sees
                // CompletedUtc populated — never a Completed/null transient.
                if (run.Root is ISequenceContainer doneRoot && SkippedTargetsReason(doneRoot) is var (skipCode, skipText)) {
                    run.SetReason(skipCode, skipText);
                }
                // #1185 — sky flats that Ara started by itself met the sun: none were taken.
                if (run.Root is SequenceRootContainer { DawnIsOver: true }) {
                    run.SetReason("target_skipped", $"{SkyFlatsTooLateTitle}. {SkyFlatsTooLateMessage}");
                    await NotifySkyFlatsNotTakenAsync(NextDawn.SunIsUp);
                }
                // A failed step wins over target_skipped: a target its go-to failed in was not skipped for its
                // start conditions. The run still completes (NINA's error behaviour went on past the failure).
                if (FailedStepsReason(run) is { } failedSteps) {
                    run.SetReason("instruction_failed", failedSteps);
                }
                run.MarkCompleted();
                run.State = SequenceRunState.Completed;
                await EmitAsync(WsEventCatalog.SequenceComplete, sequenceId, run);
            }
        } catch (OperationCanceledException) {
            // Today NINA's Sequencer.Start swallows OCE and returns normally, so
            // the terminal block above handles abort/stop. This guard keeps the
            // engine correct if a Sequencer subclass / future NINA version ever
            // lets OCE escape — a cancelled run is reported Stopped, not Failed.
            if (progressPublisher is not null) {
                await progressPublisher.SealAndDrainAsync();
            }
            if (drainFailureReports is not null) {
                await drainFailureReports();
            }
            run.SetReason(null, null);
            run.State = SequenceRunState.Stopped;
            await EmitAsync(WsEventCatalog.SequenceStopped, sequenceId, run);
        } catch (Exception ex) {
            LogRunFailed(ex, sequenceId);
            if (progressPublisher is not null) {
                await progressPublisher.SealAndDrainAsync();
            }
            if (drainFailureReports is not null) {
                await drainFailureReports();
            }
            run.SetReason(null, null);
            // Set before the state: a terminal run takes no reason.
            if (FailedStepsReason(run) is { } failedSteps) {
                run.SetReason("instruction_failed", failedSteps);
            } else {
                run.SetReason("run_failed", $"The run stopped on an error: {ex.Message}");
            }
            run.State = SequenceRunState.Failed;
            await EmitAsync(WsEventCatalog.SequenceFailed, sequenceId, run);
        } finally {
            if (captureSession is Guid endSid) {
                // Scope off first (a late fire-and-forget register outside the
                // scope falls back to manual rather than a closed run session),
                // then stamp the end time — on EVERY terminal path.
                CaptureSessionScope.Exit();
                _runSessions?.Exit(endSid);
                await TryEndRunSessionAsync(endSid);
                // §48.1 — a COMPLETED run with a "capture tonight" answer kicks off
                // the end-of-session flats (generated from this very session's
                // frames via the §39.5 machinery). Aborted/stopped/failed runs
                // never do: the user ended the night on their own terms.
                if (run.State == SequenceRunState.Completed && run.AutoFlatsChoice is { } flatsChoice) {
                    _ = Task.Run(() => ExecuteAutoFlatsAsync(sequenceId, endSid, flatsChoice), CancellationToken.None);
                }
            }
            // §28 — terminal transition clears active/current.json (only if this
            // run still owns it); a missing file is the canonical "nothing
            // running" signal for §28.2.
            checkpointWriter?.Stop(); // #1219 — no trailing write may land after the clear below
            ClearCheckpointIfOwner(run);
            // The run is terminal: dispose its CTS (the only IDisposable). The
            // RunState record stays in _runs for post-completion GetRunState
            // polling; Abort/Stop guard against touching a disposed CTS, and
            // PruneTerminalRuns bounds retention.
            run.DisposeCts();
        }
    }

    [System.Diagnostics.CodeAnalysis.SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "The catalog is best-effort from the run's perspective: a sessions-table fault must log and leave the run imaging (frames fall back to the manual bucket), never fail or delay execution. CA1031's log-and-recover boundary applies.")]
    private async Task<Guid?> TryOpenRunSessionAsync(CancellationToken ct) {
        if (_frames is null) return null;
        try {
            return await _frames.CreateRunSessionAsync(ct);
        } catch (Exception ex) {
            LogRunSessionFailed(ex);
            return null;
        }
    }

    private readonly Func<ICameraService?>? _cameraResolver;
    private readonly Func<IPolarAlignService?>? _polarAlignResolver;

    /// <summary>How long a run's end waits for its last frames to be saved. A stalled drive must not keep
    /// the run from ending; the saves carry on in the background.</summary>
    internal TimeSpan PendingSavesWait { get; set; } = TimeSpan.FromMinutes(2);

    /// <summary>The same wait for a run that was stopped, aborted or cut short by daemon shutdown: short
    /// enough that shutdown (this plus the camera's own 30 s) stays inside systemd's 90 s stop timeout.</summary>
    internal TimeSpan StoppedRunSavesWait { get; set; } = TimeSpan.FromSeconds(20);

    /// <summary>The run's frames still being written in the background land before it ends; a frame
    /// that can't be saved even now is dropped (the camera logs its id) and the user is told.</summary>
    [System.Diagnostics.CodeAnalysis.SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "Teardown must reach the terminal event whatever the saver does; a fault is logged.")]
    private async Task FinishPendingSavesAsync(Guid sequenceId, bool cancelled) {
        if (_cameraResolver?.Invoke() is not { } camera) {
            return;
        }
        var wait = cancelled ? StoppedRunSavesWait : PendingSavesWait;
        Task<int> finishing;
        try {
            finishing = camera.FinishPendingSavesAsync();
        } catch (Exception ex) {
            LogFinishSavesFailed(ex, sequenceId);
            return;
        }
        try {
            await ReportLostFramesAsync(sequenceId, await finishing.WaitAsync(wait).ConfigureAwait(false)).ConfigureAwait(false);
        } catch (TimeoutException) {
            LogPendingSavesStillRunning(sequenceId, wait.TotalSeconds);
            // The run ends now; whatever the saver drops when the drive finally answers is still reported.
            _ = ReportWhenSettledAsync(sequenceId, finishing);
        } catch (Exception ex) {
            LogFinishSavesFailed(ex, sequenceId);
        }
    }

    [System.Diagnostics.CodeAnalysis.SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "Background reporting after the run ended; a fault is logged.")]
    private async Task ReportWhenSettledAsync(Guid sequenceId, Task<int> finishing) {
        try {
            await ReportLostFramesAsync(sequenceId, await finishing.ConfigureAwait(false)).ConfigureAwait(false);
        } catch (Exception ex) {
            LogFinishSavesFailed(ex, sequenceId);
        }
    }

    private async Task ReportLostFramesAsync(Guid sequenceId, int lost) {
        if (lost <= 0) {
            return;
        }
        LogFramesLostAtRunEnd(sequenceId, lost);
        await NotifyQuietlyAsync(lost == 1 ? "A frame couldn't be saved" : $"{lost} frames couldn't be saved",
            $"{(lost == 1 ? "One frame" : $"{lost} frames")} from the run that just ended could not be saved to the storage drive "
            + "and were dropped. Check the drive. A frame that was written but not catalogued is recovered when the daemon next starts.")
            .ConfigureAwait(false);
    }

    /// <summary>The end-state reason of a run with failed steps: the first failure's words, and how many
    /// failed when more than one did. Null when no step failed.</summary>
    private static string? FailedStepsReason(RunState run) {
        var (count, first) = run.Failures;
        if (count == 0 || first is null) {
            return null;
        }
        return count == 1 ? first : string.Create(System.Globalization.CultureInfo.InvariantCulture, $"{first} {count} steps failed in all.");
    }

    [System.Diagnostics.CodeAnalysis.SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "Notification store faults must never delay the run's teardown. Log-and-recover boundary.")]
    private async Task NotifyQuietlyAsync(string title, string message,
            NotificationSeverity severity = NotificationSeverity.Warning, Guid? sequenceId = null, string? condition = null) {
        if (_notifications is null) {
            return;
        }
        try {
            await _notifications.CreateAsync(new NotificationDto(
                Id: Guid.NewGuid(),
                PostedUtc: DateTimeOffset.UtcNow,
                Severity: severity,
                Category: NotificationCategory.Sequence,
                Title: title,
                Message: message,
                Read: false,
                Dismissed: false,
                DismissedUtc: null,
                Payload: null,
                // The session summary lists the run's own notifications among its incidents.
                RelatedEntityType: condition is not null ? NotificationConditions.RelatedEntityType : sequenceId is null ? null : "sequence",
                RelatedEntityId: condition ?? sequenceId?.ToString()), CancellationToken.None).ConfigureAwait(false);
        } catch (Exception ex) {
            LogSequenceNotifyFailed(ex, title);
        }
    }

    [LoggerMessage(Level = Microsoft.Extensions.Logging.LogLevel.Error, Message = "Sequence run {SequenceId} ended with {Count} frame(s) that could not be saved; they are dropped")]
    private partial void LogFramesLostAtRunEnd(Guid sequenceId, int count);

    [LoggerMessage(Level = Microsoft.Extensions.Logging.LogLevel.Warning, Message = "Sequence run {SequenceId}: frames were still being saved after {Seconds} s; the run ends and they land when the drive responds")]
    private partial void LogPendingSavesStillRunning(Guid sequenceId, double seconds);

    [LoggerMessage(Level = Microsoft.Extensions.Logging.LogLevel.Error, Message = "Sequence run {SequenceId}: waiting for its last frames to be saved failed")]
    private partial void LogFinishSavesFailed(Exception ex, Guid sequenceId);

    [LoggerMessage(Level = Microsoft.Extensions.Logging.LogLevel.Warning, Message = "Failed to post the sequence notification '{Title}'")]
    private partial void LogSequenceNotifyFailed(Exception ex, string title);

    [LoggerMessage(Level = Microsoft.Extensions.Logging.LogLevel.Warning, Message = "Sequence run {SequenceId}: turning mount tracking back on for the Resume failed; the run goes on and the tracking watch holds it again if tracking stays off")]
    private partial void LogResumeTrackingFailed(Exception ex, Guid sequenceId);

    [System.Diagnostics.CodeAnalysis.SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "Same best-effort catalog boundary as TryOpenRunSessionAsync, on the teardown side.")]
    private async Task TryEndRunSessionAsync(Guid sessionId) {
        try {
            await _frames!.EndSessionAsync(sessionId, CancellationToken.None);
            await EmitSessionAsync(WsEventCatalog.SessionEnded, sessionId);
        } catch (Exception ex) {
            LogRunSessionFailed(ex);
        }
    }

    [System.Diagnostics.CodeAnalysis.SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "WS publish is best-effort; a broadcaster fault must not affect the run. Same boundary as EmitAsync.")]
    private async Task EmitSessionAsync(WsEvent eventType, Guid sessionId) {
        if (_ws is null) return;
        try {
            var payload = new JsonObject { ["session_id"] = sessionId.ToString() };
            using var doc = JsonDocument.Parse(payload.ToJsonString());
            await _ws.PublishAsync(eventType, doc.RootElement.Clone(), CancellationToken.None);
        } catch (Exception) {
            // Best-effort; the in-catalog session is the source of truth.
        }
    }

    [System.Diagnostics.CodeAnalysis.SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "WS publish is best-effort and EmitAsync is called fire-and-forget from the progress callback (_ = EmitAsync(...)); ANY failure from a custom IWsBroadcaster (e.g. SocketException) must be swallowed here so it cannot surface as an unobserved task exception or affect the run. CA1031's 'boundary that logs and recovers' exception applies.")]
    private async Task EmitAsync(WsEvent eventType, Guid sequenceId, RunState run) {
        if (_ws is null) return;
        try {
            // Built with JsonObject (not string interpolation) so values are
            // always correctly escaped — robust even if a user-supplied string
            // field is added to the payload later.
            var payload = new JsonObject {
                ["sequence_id"] = sequenceId.ToString(),
                ["run_id"] = run.RunId.ToString(),
                ["state"] = run.State.ToString().ToLowerInvariant(),
                ["current_instruction_index"] = run.CurrentInstructionIndex,
                ["instructions_completed"] = run.InstructionsCompleted,
                ["instructions_total"] = run.InstructionCount,
                // What the run is doing right now, as GET /sequences/{id}/state says it. The client
                // re-reads that endpoint only on lifecycle events, so without these on the progress
                // frame a step that reports no frames (cooling the camera for 4.7 min on 2026-10-18)
                // left the Run tab on "Run started" until the first exposure.
                ["current_instruction_description"] = run.CurrentInstructionDescription,
                ["current_target_name"] = run.CurrentTargetName,
                ["current_instruction_progress"] = run.CurrentInstructionProgress,
                ["frames_captured"] = run.FramesCaptured,
                ["stop_after_frame"] = run.StopAfterFrame,
            };
            // #1875 — a client re-reads the plan when either changes.
            var plan = run.PlanSnapshot();
            payload["plan_frames_done"] = plan?.FramesDone ?? 0;
            payload["current_block_name"] = plan?.CurrentBlockName;
            // #1747 — the meridian wait starts mid-run, so its reason rides the progress frame too.
            var (reasonCode, reasonText, meridianWaitSecondsLeft) = run.Reason;
            payload["reason_code"] = reasonCode;
            payload["reason_text"] = reasonText;
            payload["meridian_wait_seconds_left"] = meridianWaitSecondsLeft;
            payload["meridian_flip_unconfirmed"] = run.MeridianFlipUnconfirmed;
            var (estimatedTotal, estimatedRemaining) = run.EstimatedSeconds();
            payload["estimated_total_seconds"] = estimatedTotal;
            payload["estimated_remaining_seconds"] = estimatedRemaining;
            payload["meridian_flip"] = run.MeridianFlipStatus() is { } flip
                ? new JsonObject { ["expected_utc"] = flip.ExpectedUtc, ["state"] = flip.State, ["target"] = flip.Target }
                : null;
            // #2344 — always there: null takes the question back.
            payload["camera_turn"] = run.CameraTurn is { } turn
                ? new JsonObject {
                    ["target_name"] = turn.TargetName,
                    ["position_angle_deg"] = turn.PositionAngleDeg,
                    ["camera_angle_deg"] = turn.CameraAngleDeg,
                    ["turn_deg"] = turn.TurnDeg,
                    ["tolerance_deg"] = turn.ToleranceDeg,
                    ["rotator_not_connected"] = turn.RotatorNotConnected,
                }
                : null;
            using var doc = JsonDocument.Parse(payload.ToJsonString());
            await _ws.PublishAsync(eventType, doc.RootElement.Clone(), CancellationToken.None);
        } catch (Exception) {
            // WS is best-effort; a failed publish must not affect the run.
        }
    }

    /// <summary>#1597 — the run's next flip, from the trigger that will fire it.</summary>
    internal static MeridianFlipStatusDto FlipStatus(ISequenceContainer top, string? target, double? remainingSeconds, DateTimeOffset now) {
        var trigger = FindFlipTrigger(top);
        if (trigger is null) {
            return new(null, MeridianFlipStates.AutoFlipOff, target);
        }
        var forecast = trigger.Forecast(now);
        if (forecast.State == MeridianFlipStates.DueAt && remainingSeconds is { } remaining && forecast.ExpectedUtc > now.AddSeconds(remaining)) {
            return new(null, MeridianFlipStates.NoneTonight, target);
        }
        return new(forecast.ExpectedUtc, forecast.State, target);
    }

    // The running branch's trigger, else the first in the tree (a block not started yet).
    private static IMeridianFlipTrigger? FindFlipTrigger(ISequenceContainer container) {
        var own = (container as ITriggerable)?.GetTriggersSnapshot().OfType<IMeridianFlipTrigger>().FirstOrDefault();
        IMeridianFlipTrigger? later = null;
        foreach (var child in container.GetItemsSnapshot().OfType<ISequenceContainer>()) {
            var found = FindFlipTrigger(child);
            if (found is not null && child.Status == SequenceEntityStatus.RUNNING) {
                return found;
            }
            later ??= found;
        }
        return own ?? later;
    }

    // §42.4 — the instruction-level failure event. Same payload as the run events plus the
    // failed leaf's index/name, so WILMA can pin the failure to a row without diffing statuses.
    [System.Diagnostics.CodeAnalysis.SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "WS publish is best-effort: a broadcaster/serialization fault must never affect the run — the leaf's FAILED status and the log line already carry the failure. CA1031's log-and-recover boundary applies.")]
    private async Task EmitInstructionFailedAsync(Guid sequenceId, RunState run, int index, string name) {
        if (_ws is null) return;
        try {
            var payload = new JsonObject {
                ["sequence_id"] = sequenceId.ToString(),
                ["run_id"] = run.RunId.ToString(),
                ["state"] = run.State.ToString().ToLowerInvariant(),
                ["failed_instruction_index"] = index,
                ["failed_instruction_name"] = name,
                ["instructions_completed"] = run.InstructionsCompleted,
                ["instructions_total"] = run.InstructionCount,
            };
            var (estimatedTotal, estimatedRemaining) = run.EstimatedSeconds();
            payload["estimated_total_seconds"] = estimatedTotal;
            payload["estimated_remaining_seconds"] = estimatedRemaining;
            using var doc = JsonDocument.Parse(payload.ToJsonString());
            await _ws.PublishAsync(WsEventCatalog.SequenceInstructionFailed, doc.RootElement.Clone(), CancellationToken.None);
        } catch (Exception) {
            // WS is best-effort; a failed publish must not affect the run.
        }
    }

    [LoggerMessage(Level = Microsoft.Extensions.Logging.LogLevel.Warning, Message = "Sequence run {SequenceId}: instruction {Index} ('{Name}') failed — sequence.instruction_failed published (§42.4)")]
    private partial void LogInstructionFailed(Guid sequenceId, int index, string name);

    [LoggerMessage(Level = Microsoft.Extensions.Logging.LogLevel.Information, Message = "Sequence run {SequenceId}: an open Polar Align run was stopped before the first instruction")]
    private partial void LogPolarAlignEnded(Guid sequenceId);

    [LoggerMessage(Level = Microsoft.Extensions.Logging.LogLevel.Warning, Message = "Sequence run {SequenceId}: stopping the open Polar Align run failed")]
    private partial void LogPolarAlignEndFailed(Exception ex, Guid sequenceId);

    [LoggerMessage(Level = Microsoft.Extensions.Logging.LogLevel.Error, Message = "Sequence run {SequenceId} failed")]
    private partial void LogRunFailed(Exception ex, Guid sequenceId);

    [LoggerMessage(Level = Microsoft.Extensions.Logging.LogLevel.Warning, Message = "§40 run-session catalog operation failed — the run continues; frames fall back to the manual session")]
    private partial void LogRunSessionFailed(Exception ex);

    // §37.5 runtime-cap watchdog seams — the poll interval (a minute resolves a
    // minutes-denominated cap finely enough) and a test-only cap override so a
    // bench can trip the watchdog in milliseconds without a fake clock.
    internal TimeSpan RuntimeCapPollInterval { get; set; } = TimeSpan.FromSeconds(60);
    internal TimeSpan? RuntimeCapOverrideForTests { get; set; }
    // #1080 — the ETA cache's TTL, copied into each new RunState. A test sets it to an hour so
    // the tree-version bump is the only thing that can refresh the estimate.
    internal long EstimateCacheTtlMsForTests { get; set; } = 250;

    // §37.5 — stop a run that has exceeded the profile's max-sequence-runtime
    // cap. Reads the cap EVERY tick (a mid-run Settings change applies without a
    // restart; 0/negative = no limit) and requests the same graceful stop the
    // user's Stop button takes, so the run's terminal event is sequence.stopped
    // and every drain/session invariant of that path holds unchanged.
    [System.Diagnostics.CodeAnalysis.SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "A profile-store read fault must never stop or destabilize a healthy run — the watchdog skips the tick and retries; the cap simply doesn't bind while the profile is unreadable. Log-and-recover boundary.")]
    private async Task WatchRuntimeCapAsync(Guid sequenceId, RunState run, CancellationToken ct) {
        try {
            while (!ct.IsCancellationRequested) {
                await Task.Delay(RuntimeCapPollInterval, ct).ConfigureAwait(false);
                TimeSpan? cap;
                try {
                    var capMin = _profileStore?.GetSiteSettings().MaxSequenceRuntimeMin ?? 0;
                    cap = RuntimeCapOverrideForTests ?? (capMin > 0 ? TimeSpan.FromMinutes(capMin) : null);
                } catch (Exception ex) {
                    LogRuntimeCapReadFailed(ex, sequenceId);
                    continue;
                }
                if (cap is not { } limit) {
                    continue;
                }
                var elapsed = DateTimeOffset.UtcNow - run.StartedUtc;
                if (elapsed < limit) {
                    continue;
                }
                LogRuntimeCapReached(sequenceId, Math.Round(elapsed.TotalMinutes), Math.Round(limit.TotalMinutes));
                await NotifyRuntimeCapQuietlyAsync(limit).ConfigureAwait(false);
                await RequestCancelAsync(sequenceId, SequenceRunState.Stopped).ConfigureAwait(false);
                return;
            }
        } catch (OperationCanceledException) {
            // The run ended (or the daemon is shutting down) — normal watchdog exit.
        }
    }

    [System.Diagnostics.CodeAnalysis.SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "Notification store faults must never mask or delay the cap-stop itself. Log-and-recover boundary.")]
    private async Task NotifyRuntimeCapQuietlyAsync(TimeSpan limit) {
        if (_notifications is null) {
            return;
        }
        try {
            await _notifications.CreateAsync(new NotificationDto(
                Id: Guid.NewGuid(),
                PostedUtc: DateTimeOffset.UtcNow,
                Severity: NotificationSeverity.Warning,
                Category: NotificationCategory.Sequence,
                Title: "Sequence stopped — max runtime reached",
                Message: $"The run passed the profile's {Math.Round(limit.TotalMinutes)}-minute ceiling and was "
                    + "stopped gracefully. Raise or clear Settings → Safety → Site → Max sequence runtime "
                    + "if this run should have kept going.",
                Read: false,
                Dismissed: false,
                DismissedUtc: null,
                Payload: null,
                RelatedEntityType: null,
                RelatedEntityId: null), CancellationToken.None).ConfigureAwait(false);
        } catch (Exception ex) {
            LogRuntimeCapNotifyFailed(ex);
        }
    }

    [LoggerMessage(Level = Microsoft.Extensions.Logging.LogLevel.Warning, Message = "§37.5 run {SequenceId} exceeded the max-sequence-runtime cap ({ElapsedMin} min elapsed > {CapMin} min) — stopping gracefully")]
    private partial void LogRuntimeCapReached(Guid sequenceId, double elapsedMin, double capMin);

    [LoggerMessage(Level = Microsoft.Extensions.Logging.LogLevel.Warning, Message = "§37.5 runtime-cap watchdog could not read the site settings for run {SequenceId} — tick skipped, run unaffected")]
    private partial void LogRuntimeCapReadFailed(Exception ex, Guid sequenceId);

    [LoggerMessage(Level = Microsoft.Extensions.Logging.LogLevel.Warning, Message = "Resume of run {SequenceId}: the mount's tracking watch could not be re-armed; the run goes on")]
    private partial void LogResumeRearmFailed(Exception ex, Guid sequenceId);

    [LoggerMessage(Level = Microsoft.Extensions.Logging.LogLevel.Warning, Message = "§37.5 failed to post the runtime-cap notification — the stop itself proceeded")]
    private partial void LogRuntimeCapNotifyFailed(Exception ex);

    private sealed class RunState : IDisposable {
        // State is written from Abort/Stop (request threads), the background
        // worker, AND the pause-gate callback; int-backed so transitions that must
        // not clobber a concurrent abort (Running→Paused, Paused→Running) can CAS.
        private int _state = (int)SequenceRunState.Starting;
        // The remaining telemetry fields are written on the worker and read via
        // ToDto on request threads (GetRunState / checkpoint). _gate guards both
        // sides so a request thread always sees a consistent snapshot.
        private readonly object _gate = new();

        public Guid RunId { get; } = Guid.NewGuid();

        /// <summary>The end of the run was reported before its worker ended (<see cref="WatchLastStepAsync"/>).</summary>
        public bool EndReported { get => Volatile.Read(ref _endReported); set => Volatile.Write(ref _endReported, value); }
        private bool _endReported;

        /// <summary>Ends when no plan waits any more for the last step of this run (<see cref="WatchLastStepAsync"/>).</summary>
        public TaskCompletionSource GivenUp { get; } = new(TaskCreationOptions.RunContinuationsAsynchronously);

        /// <summary>§35/§42.2 custody of the current pause. DaemonPaused: a daemon reaction armed it
        /// (PauseActiveRunsAsync), so a daemon resume may release it; the user's Pause and Resume clear
        /// it, and a daemon resume never releases a pause the user owns. AdoptablePause: that daemon pause
        /// may also be reported by a later daemon pause (the star-lost watch's), and its
        /// owner can end it after <see cref="LeaveToThePerson"/>. Both clear on release.</summary>
        public volatile bool DaemonPaused;
        public volatile bool AdoptablePause;

        /// <summary>Only the person's Resume ends this pause, also while its frame still runs: they asked for it (#2459), or nothing
        /// in Ara ends the daemon's any more (a full disk, a device that did not come back, #2406).</summary>
        public volatile bool OnlyAPersonEndsThePause;

        /// <summary>#2406 — Ara stopped the mount's tracking before the meridian while this run waited for a person. Until a Resume
        /// has seen the mount track again.</summary>
        public volatile bool StoppedBeforeMeridian;

        /// <summary>#2406 — the flip trigger that a Resume had the engine ask before its next step, last.</summary>
        public volatile IMeridianFlipTrigger? FlipAskedFirst;

        /// <summary>#2067 — a person stopped the mount while this run was active, and has not pressed Resume since: the pause is theirs,
        /// whoever asked for it.</summary>
        public bool HeldByMountStop {
            get { lock (_refinementEnd) { return _heldByMountStop; } }
            set { lock (_refinementEnd) { Gate.MountStopped = _heldByMountStop = value; } }
        }
        private bool _heldByMountStop;

        /// <summary>#2067 — opens the gate, or answers false when a person stopped the mount. Stop Mount says so here first and then
        /// asks each run that reads Running for a pause, so it finds the gate still shut or a run that takes the pause.</summary>
        public bool OpenGateUnlessMountStopped() {
            lock (_refinementEnd) {
                if (_heldByMountStop) {
                    return false;
                }
                Gate.Resume();
                EndTheMarks();
                return true;
            }
        }

        // The gate is open: the marks go with the pause, and the next one is Ara's again.
        private void EndTheMarks() {
            OnlyAPersonEndsThePause = false;
            LeftToThePersonByTheSky = false;
        }

        /// <summary>The daemon's pause that stands is the person's to end from now on.</summary>
        public void LeaveToThePerson(bool alsoAdoptable) {
            lock (_refinementEnd) {
                if (DaemonPaused && (alsoAdoptable || !AdoptablePause)) {
                    AdoptablePause |= alsoAdoptable && !OnlyAPersonEndsThePause; // the caller can still end it, unless it was a person's before
                    OnlyAPersonEndsThePause = true;
                }
            }
        }

        /// <summary>The pause is the daemon's to release.</summary>
        public bool IsTheDaemons => DaemonPaused && !HeldByMountStop;

        /// <summary>#2368 — the sky when the daemon paused this run (<see cref="SafetyReactionService.GoodSky"/>); null = it read
        /// unsafe then.</summary>
        public long? GoodSkyAtPause {
            get { lock (_gate) { return _goodSkyAtPause; } }
            set { lock (_gate) { _goodSkyAtPause = value; } }
        }
        private long? _goodSkyAtPause;

        /// <summary>#2368 — the sky was unsafe during a daemon pause, and the reaction that made it wanted to let go, or during a pause
        /// that only a person ends (#2459): only the person's Resume takes the run on.</summary>
        public volatile bool LeftToThePersonByTheSky;

        /// <summary>A device was lost during this daemon pause, and Ara does not look for it any more: only the person's Resume takes
        /// the run on, also when the weather is good again.</summary>
        public volatile bool LeftWithoutADevice;

        /// <summary>#2067 — the mount's stop count when the person last pressed Resume; null when the mount service gives none. A stop
        /// of theirs after it holds the run again, whatever Resume was doing.</summary>
        public long? MountStopsAtResume {
            get { lock (_gate) { return _mountStopsAtResume; } }
            set { lock (_gate) { _mountStopsAtResume = value; } }
        }
        private long? _mountStopsAtResume;

        /// <summary>#2067 — what the person's last Resume asks for; null = the usual. Written before <see cref="MountStopsAtResume"/>.</summary>
        public SequenceResumeRequestDto? LastResume {
            get { lock (_gate) { return _lastResume; } }
            set { lock (_gate) { _lastResume = value; } }
        }
        private SequenceResumeRequestDto? _lastResume;

        /// <summary>#1901 — the weather parked the mount for this run, so a Resume asks the dome and brings the mount out of that park,
        /// and Ara's own release waits for an open dome. It says where the mount stands, not who may end the pause. Set on a rig with
        /// a dome, when nothing watches the weather any more, and for a pause that only a person ends and that was still on its way
        /// (#2459), with a dome or without. Nobody has released the run since.</summary>
        public volatile bool PausedBehindDome;

        /// <summary>#1901 — a Resume that came while the last frame still runs holds the claim, and waits for the pause to land
        /// before it moves the mount.</summary>
        public volatile bool ResumeWaitsForPause;

        public bool TryClaimResumeThatWaitsForPause() {
            lock (_refinementEnd) {
                if (ResumeRefinementInFlight) {
                    return false;
                }
                ResumeWaitsForPause = true; // before the claim: a pause that lands right now counts
                return TryClaimResumeRefinement();
            }
        }

        /// <summary>#1589 — the plan's Run Autofocus that the last Resume's own autofocus stands in for, if any.</summary>
        public volatile OpenAstroAra.Sequencer.SequenceItem.Autofocus.RunAutofocus? FocusedStep;

        public SequenceRunState State {
            get => (SequenceRunState)Volatile.Read(ref _state);
            set {
                Volatile.Write(ref _state, (int)value);
                // #1080 — a lifecycle transition changes what is left; the frame that announces it
                // must not carry a remaining figure cached from before it.
                Interlocked.Increment(ref _treeVersion);
            }
        }

        /// <summary>
        /// Atomically transition <paramref name="from"/> → <paramref name="to"/>;
        /// false when another writer got there first. Used by the pause paths so
        /// entering/leaving Paused can never clobber a concurrent Abort/Stop
        /// (whose unconditional write always wins over a failed CAS).
        /// #1080 — deliberately does NOT bump <c>_treeVersion</c> (unlike the <see cref="State"/>
        /// setter): pause/resume change nothing in the tree, and the ETA cache's TTL covers the
        /// frame that announces them. Do not route this through the setter to "fix" that.
        /// </summary>
        public bool TryTransition(SequenceRunState from, SequenceRunState to) {
            if (Interlocked.CompareExchange(ref _state, (int)to, (int)from) != (int)from) {
                return false;
            }
            Volatile.Write(ref _waitHadItsClock, 0);
            return true;
        }

        private int _waitHadItsClock;

        /// <summary>#2409 — true for the first unattended-shutdown clock of this wait, false for what asks after it while the run
        /// never went on: after a finished shutdown only a new pause starts a clock.</summary>
        public bool TakeClockOfThisWait() => Interlocked.Exchange(ref _waitHadItsClock, 1) == 0;

        /// <summary>
        /// Pauses the run (or lets a pause ask for the user). What a Resume needs, the target of the pause and the mount's
        /// stop count, is written before the state says "paused": a Resume can follow the state at once, and one that found
        /// no target left a failed flip's mount where it was, or went on without the re-centre. Only the pause that lands
        /// writes them, so a parallel branch that comes later leaves the notes of the pause that stands alone.
        /// </summary>
        public bool TryPause(SequenceRunState from, SequenceRunState to, ISequenceContainer? target, long? mountStops) {
            lock (_gate) {
                if (State != from) {
                    return false;
                }
                _pausedTarget = target;
                MountStopsAtPause = mountStops;
                if (!TryTransition(from, to)) {
                    return false;
                }
                // #1784 — an ordinary pause drops the last step's stale countdown. A prompt or awaiting-user pause keeps the
                // text its step reported just before it ("Put the lens cap on … press Resume"): that text is the instruction.
                if (to == SequenceRunState.Paused) SetDescription(PausedDescription);
                // A branch's "… press Resume" that landed while the run was still Paused is that instruction too.
                if (from == SequenceRunState.Paused) ShowHeldDescription();
                return true;
            }
        }

        /// <summary>
        /// §38 pause — the run's instruction-boundary gate, attached to the root
        /// container before execution and driven by Pause/Resume.
        /// </summary>
        public OpenAstroAra.Sequencer.Utility.PauseGate Gate { get; } = new();
        // §48.1 — the run's "capture calibration tonight?" answer:
        // "panel_at_end" | "sky_at_twilight" | null (later / undecided / never).
        // Volatile: written by the start path / the HTTP decide handler, read by
        // the worker at completion (#735 review — cross-thread visibility).
        private string? _autoFlatsChoice;
        public string? AutoFlatsChoice {
            get => Volatile.Read(ref _autoFlatsChoice);
            set => Volatile.Write(ref _autoFlatsChoice, value);
        }
        /// <summary>#1185 — flats that Ara started by itself after a night, twilight or panel: they give way to a plan that a
        /// person starts.</summary>
        public bool OwnFlats { get; init; }
        /// <summary>#1185 — the twilight ones of them (<see cref="SequenceRootContainer.NextDawnOnly"/>).</summary>
        public bool NextDawnOnly { get; init; }
        /// <summary>#1185 — the frames are taken: what is left only ends the night.</summary>
        public bool OnlyEndsTheNight() => Leaves is { Count: > 0 } leaves && leaves.All(l =>
            l is OpenAstroAra.Sequencer.SequenceItem.Telescope.ParkScope or OpenAstroAra.Sequencer.SequenceItem.Camera.WarmCamera
            || l.Status is not (SequenceEntityStatus.CREATED or SequenceEntityStatus.RUNNING));
        public int? CurrentInstructionIndex { get; private set; }   // wired with instruction-level hooks (deferred)
        public string? CurrentInstructionDescription { get; private set; }
        public int InstructionsCompleted { get; private set; }            // wired with instruction-level hooks (deferred)
        // Filled in after the body loads (StartAsync reserves the run slot before
        // the async body read, so the count isn't known at construction). Set once
        // before the run becomes observable; an int read/write is atomic.
        public int InstructionCount { get; private set; }
        public DateTimeOffset StartedUtc { get; } = DateTimeOffset.UtcNow;
        public DateTimeOffset? CompletedUtc { get; private set; }
        public CancellationTokenSource Cts { get; } = new();
        // The RunWorkerAsync task, so shutdown can await teardown. volatile: written
        // on the request thread (StartAsync) and read on the shutdown thread.
        private volatile Task? _worker;
        public Task? Worker { get => _worker; set => _worker = value; }

        // The running root container, so live controls (skip-current, §38.9 live
        // edits) can reach it. Set on the worker once the body loads; read on
        // request threads — guarded by _gate. BodyTop is the container the STORED
        // body's top node deserialized to (== Root unless ToRootContainer wrapped a
        // plain container in a fresh root): §38.9 edit paths are rooted at the
        // body's top container so tree walks and JSON replays address identically.
        private ISequenceRootContainer? _root;
        private ISequenceContainer? _bodyTop;
        public ISequenceRootContainer? Root { get { lock (_gate) { return _root; } } }
        public ISequenceContainer? BodyTop { get { lock (_gate) { return _bodyTop; } } }
        public void SetRoot(ISequenceRootContainer? root, ISequenceContainer? bodyTop = null) {
            lock (_gate) {
                if (root is null) {
                    // #1068 — the tree is released at run end; keep its final estimate so a
                    // terminal run state still reports the total (and remaining = what was left).
                    _finalEstimate = EstimatedSecondsLocked(fresh: true);
                    if (_bodyTop is not null) {
                        var last = SequencePlanBuilder.Build(_bodyTop);
                        _finalPlan = last with { CurrentBlockName = null };
                        _finalPlanUtc = DateTimeOffset.UtcNow;
                    }
                }
                _root = root;
                _bodyTop = bodyTop ?? root;
            }
        }

        private SequencePlanBuilder.Plan? _finalPlan;
        private DateTimeOffset? _finalPlanUtc;

        /// <summary>#1875 — the plan read off the live tree; after release, the last one read (counts as the run left them).</summary>
        public SequencePlanBuilder.Plan? PlanSnapshot() => PlanRead().Plan;

        /// <summary><see cref="PlanSnapshot"/> with the time the tree was released (null while it is live),
        /// read together: every terminal path releases it, whatever the run's end state.</summary>
        public (SequencePlanBuilder.Plan? Plan, DateTimeOffset? ReleasedUtc) PlanRead() {
            ISequenceContainer? top;
            lock (_gate) {
                top = _bodyTop;
                if (top is null) {
                    return (_finalPlan, _finalPlanUtc);
                }
            }
            return (SequencePlanBuilder.Build(top), null);
        }

        private (double? Total, double? Remaining) _finalEstimate;

        // §38.9 — serializes competing live-edit requests against each other,
        // ACROSS the persist await (review #871: an object lock can't span the
        // file write, and releasing before persisting lets a slower request's
        // older tree snapshot overwrite a newer one on disk). The engine itself
        // serializes on each container's own lock for the list ops. Disposed
        // with the RunState on eviction; the live-edit path guards the
        // wait against that narrow disposal race.
        public SemaphoreSlim EditLock { get; } = new(1, 1);

        // §38.10 — the target container (DSO or Simple Mode block) the pause interrupted (set by TryPause,
        // consumed by the resume refinement's same-target check). Reference to a
        // node of the pinned run tree; cleared when consumed.
        private ISequenceContainer? _pausedTarget;
        public ISequenceContainer? PausedTarget {
            get { lock (_gate) { return _pausedTarget; } }
            set { lock (_gate) { _pausedTarget = value; } }
        }

        /// <summary>The flip owed by a target the user skipped (<see cref="SkippedFlip"/>); null once the mount
        /// is in use again.</summary>
        public SkippedFlip? SkippedFlip {
            get { lock (_gate) { return _skippedFlip; } }
            set { lock (_gate) { _skippedFlip = value; } }
        }
        private SkippedFlip? _skippedFlip;

        // §38.10 — single-flight claim for the resume refinement (re-center /
        // refocus): the claimant owns the eventual Gate.Resume(); a second
        // resume request while it runs must neither start another refinement
        // nor release the gate early.
        private int _resumeRefinement;
        public bool ResumeRefinementInFlight => Volatile.Read(ref _resumeRefinement) == 1;
        public bool TryClaimResumeRefinement() {
            lock (_refinementEnd) { // a claim that is being given up is free for the Resume that follows the state
                if (Interlocked.CompareExchange(ref _resumeRefinement, 1, 0) != 0) {
                    return false;
                }
                // This Resume settles what had stopped the run; whatever needs the user from here on is kept for its end.
                Gate.SettleKind();
                return true;
            }
        }

        /// <summary>A recovery that failed: the run waits for the user again and the claim is given up, as one step for a
        /// Resume. One that comes before finds the claim taken, one that follows the state gets it and tries again: no tap
        /// is lost, and none finds a free gate on a mount at rest. False = the run ended meanwhile.</summary>
        /// <param name="line">What the Run tab says.</param>
        /// <param name="needsUser">False = a person stopped the mount and is there: no clock.</param>
        public bool PauseAgainAfterRecovery(string line, bool needsUser) {
            lock (_refinementEnd) {
                var paused = TryTransition(SequenceRunState.Running, SequenceRunState.PausedAwaitingUser);
                if (paused) {
                    // The claim had settled the kind.
                    Gate.RequestPause(needsUser ? OpenAstroAra.Sequencer.Utility.PauseKind.AwaitingUser : OpenAstroAra.Sequencer.Utility.PauseKind.Prompt);
                    SetDescription(line);
                }
                ReleaseResumeRefinementClaim();
                return paused;
            }
        }

        /// <summary>#2409 — a Resume that is held settled the pause that stood, and the run now waits because of the failed flip. After
        /// a Stop Mount during the flip or the go-to back the gate still said "a prompt", which has no unattended clock. Not when
        /// another Resume took the run on meanwhile.</summary>
        public void HoldForUserAfterTheFlip() {
            lock (_refinementEnd) {
                if (State == SequenceRunState.PausedAwaitingUser && !ResumeRefinementInFlight) {
                    Gate.RequestPause(OpenAstroAra.Sequencer.Utility.PauseKind.AwaitingUser);
                }
            }
        }

        /// <summary>Gives the claim up without opening the gate (a Stop, or a recovery that failed and
        /// paused the run again). A Pause that was waiting for the refinement's end has nothing left to hold.</summary>
        public void ReleaseResumeRefinementClaim() {
            lock (_refinementEnd) {
                _pauseDuringRefinement = false;
                Volatile.Write(ref _resumeRefinement, 0);
            }
        }

        // #1589 — a user's Pause that arrives while a resume refinement owns the gate. The run is Running
        // with the gate already shut, so the request alone changes nothing and the refinement's end would
        // open the gate over it. One lock orders the Pause against that end: the Pause is either kept
        // here and honoured, or it lands on the opened gate as an ordinary pause.
        private readonly object _refinementEnd = new();
        private bool _pauseDuringRefinement;

        public void RequestUserPause(OpenAstroAra.Sequencer.Utility.FrameInterrupt frames) {
            lock (_refinementEnd) {
                // The user owns this pause: no daemon resume (safety, star-lost watch) may release it.
                DaemonPaused = false;
                AdoptablePause = false;
                OnlyAPersonEndsThePause = true;
                if (ResumeRefinementInFlight) {
                    _pauseDuringRefinement = true;
                }
                Gate.RequestPause(frames);
            }
        }

        public bool PauseAskedDuringRefinement { get { lock (_refinementEnd) { return _pauseDuringRefinement; } } }

        public void ForgetPauseDuringRefinement() {
            lock (_refinementEnd) {
                _pauseDuringRefinement = false;
                if (ResumeRefinementInFlight) {
                    Gate.SettleKind();
                }
            }
        }

        /// <summary>The end of a resume refinement: the claim is given up and the gate opens. Not null = a Pause,
        /// a hold for the user, or a parallel step that needs the user (a failure, a prompt) came meanwhile: the
        /// gate stays shut and the run is paused for that kind.</summary>
        public OpenAstroAra.Sequencer.Utility.PauseKind? EndResumeRefinement(ISequenceContainer? target) {
            lock (_refinementEnd) {
                var held = _pauseDuringRefinement || _heldByMountStop || Gate.PendingKind > OpenAstroAra.Sequencer.Utility.PauseKind.User ? PauseForPendingKind(target) : null;
                _pauseDuringRefinement = false;
                Volatile.Write(ref _resumeRefinement, 0);
                // The gate itself answers last: a step that failed since the line above keeps it shut too.
                if (held is not null) {
                    return held;
                }
                if (!Gate.TryResume()) {
                    return PauseForPendingKind(target);
                }
                EndTheMarks();
                return null;
            }
        }

        // Null when the run is not Running any more: it ended, or OnPauseEntered paused it first.
        private OpenAstroAra.Sequencer.Utility.PauseKind? PauseForPendingKind(ISequenceContainer? target) {
            var kind = Gate.PendingKind;
            var to = kind > OpenAstroAra.Sequencer.Utility.PauseKind.User ? SequenceRunState.PausedAwaitingUser : SequenceRunState.Paused;
            return TryPause(SequenceRunState.Running, to, target, MountStopsAtPause) ? kind : null;
        }

        /// <summary>2026-12-03 — a daemon hold for the user (a tracking stop). While a resume refinement owns the
        /// gate the hold is kept, as a Pause is, and the refinement's end lands it awaiting the user.</summary>
        public void RequestHoldForUser() {
            lock (_refinementEnd) {
                if (ResumeRefinementInFlight) {
                    _pauseDuringRefinement = true;
                }
                Gate.RequestPause(OpenAstroAra.Sequencer.Utility.FrameInterrupt.Lights, OpenAstroAra.Sequencer.Utility.PauseKind.AwaitingUser);
            }
        }

        /// <summary>#1589 — a daemon pause (a safety reaction, Stop Mount) is kept through a resume refinement as a
        /// user's Pause is: the refinement's end would otherwise open the gate over it.</summary>
        public void RequestDaemonPause(bool interruptFrames) {
            lock (_refinementEnd) {
                if (ResumeRefinementInFlight) {
                    _pauseDuringRefinement = true;
                }
                Gate.RequestPause(interruptFrames: interruptFrames);
            }
        }

        /// <summary>A daemon pause of a run that is not paused yet. False = only a person ends the pause that is on its way (their own
        /// #2459, guiding that ran away, a full disk): the frame can still stop for this one, but the caller must not get the run,
        /// or auto-resume would let it go on after bad weather. One step with <see cref="RequestUserPause"/>.</summary>
        /// <param name="theWeatherParks">The weather reaction parks the mount for this run: whoever ends the pause, their Resume asks
        /// the dome and brings the mount out of that park.</param>
        public bool TakeDaemonPause(bool adoptable, bool interruptFrames, long? goodSky, bool theWeatherParks) {
            lock (_refinementEnd) {
                RequestDaemonPause(interruptFrames); // kept through a Resume's re-centre (#1589)
                if (OnlyAPersonEndsThePause) {
                    if (theWeatherParks) {
                        PausedBehindDome = LeftToThePersonByTheSky = true;
                    }
                    return false;
                }
                if (!DaemonPaused) {
                    GoodSkyAtPause = goodSky; // a second daemon pause before the first one lands keeps the first one's sky
                    LeftWithoutADevice = false;
                }
                DaemonPaused = true;
                AdoptablePause = adoptable;
                return true;
            }
        }

        /// <summary>#1589 — the mount's stop count when the run last paused (or when a failed flip recovery parked it
        /// again); null when the mount service gives none. A park counted after it is not the failed flip's own.</summary>
        public long? MountStopsAtPause {
            get {
                var stops = Interlocked.Read(ref _mountStopsAtPause);
                return stops == long.MinValue ? null : stops;
            }
            set => Interlocked.Exchange(ref _mountStopsAtPause, value ?? long.MinValue);
        }
        private long _mountStopsAtPause = long.MinValue;

        // §38.9 — per-run Idempotency-Key replay cache for live edits: a retry
        // after a lost response returns the original Applied outcome instead of
        // double-applying. Written/read only under EditLock.
        public ConcurrentDictionary<string, SequenceLiveEditResult> LiveEditReplays { get; } = new();

        // §38.9 — the run's ordered leaf-instruction list, the denominator for
        // instructions_total / completed / index. Captured once at run start and
        // REBASED after every accepted live edit, so the worker's progress
        // callbacks always count against the current plan shape.
        private List<ISequenceItem> _leaves = [];
        public List<ISequenceItem> Leaves { get { lock (_gate) { return _leaves; } } }
        public void SetLeaves(List<ISequenceItem> leaves) { lock (_gate) { _leaves = leaves; } }

        /// <summary>#1155 — the tree's shape changed without a count changing (a live-edit MOVE): the
        /// cached ETA walk is stale even though <see cref="UpdateProgress"/> would see nothing new.</summary>
        public void NoteTreeChanged() => Interlocked.Increment(ref _treeVersion);

        // The last report that landed during an ordinary pause, shown if the pause escalates to awaiting the user.
        private string? _heldDescription;

        public void SetDescription(string? description) {
            if (string.IsNullOrWhiteSpace(description)) return;
            // #1784 — a report can come after an ordinary pause (a parallel branch still at work); it keeps "Paused".
            lock (_gate) {
                if (State == SequenceRunState.Paused && description != PausedDescription) {
                    _heldDescription = description;
                    return;
                }
                _heldDescription = null;
                CurrentInstructionDescription = description;
            }
        }

        public void ShowHeldDescription() {
            lock (_gate) {
                if (_heldDescription is not null) CurrentInstructionDescription = _heldDescription;
                _heldDescription = null;
            }
        }

        /// <summary>The running instruction's own fraction done; cleared when the next leaf starts.</summary>
        public double? CurrentInstructionProgress { get; private set; }

        public void SetProgress(double? fraction) {
            if (fraction is null) return;
            lock (_gate) { CurrentInstructionProgress = fraction; }
        }

        /// <summary>Set the instruction total + completed count + current index as one consistent snapshot.</summary>
        public bool UpdateProgress(int total, int completed, int? runningIndex) {
            lock (_gate) {
                var clamped = Math.Min(completed, total); // clamp: a leaf subset count can't exceed the total
                var changed = total != InstructionCount || clamped != InstructionsCompleted || runningIndex != CurrentInstructionIndex;
                if (changed) {
                    // #1080 — a leaf changed status (not merely reported another tick): the cached
                    // estimate is stale whatever its age.
                    Interlocked.Increment(ref _treeVersion);
                }
                // A new running leaf starts without a fraction, even when it reads like the last.
                if (runningIndex != CurrentInstructionIndex) CurrentInstructionProgress = null;
                InstructionCount = total;
                InstructionsCompleted = clamped;
                CurrentInstructionIndex = runningIndex;
                return changed;
            }
        }

        public string? CurrentTargetName { get; private set; }
        private string? _lastLeafDescription;

        /// <summary>The §40 run session this run files frames under (null when the catalog is unavailable).</summary>
        public Guid? CaptureSessionId { get; set; }

        /// <summary>Frames filed under <see cref="CaptureSessionId"/> so far; polled by the live status.</summary>
        public int FramesCaptured { get; private set; }

        /// <summary>#1557 — end as Stopped when the run reaches the boundary after this exposure.</summary>
        public volatile bool StopAfterFrame;

        public bool SetFramesCaptured(int count) {
            lock (_gate) {
                if (count == FramesCaptured) return false;
                FramesCaptured = count;
                return true;
            }
        }

        /// <summary>The next <see cref="ApplyRunningLeaf"/> writes the description, also of the same item.</summary>
        public void ShowRunningLeafAgain() {
            lock (_gate) { _lastLeafDescription = null; }
        }

        /// <summary>
        /// Apply the running leaf's derived description + target. The description only
        /// replaces the current one when the derived text itself changes (a new leaf or the
        /// next loop iteration), so a richer instruction-reported status isn't clobbered on
        /// every poll. A null target keeps the last one (setup steps between targets).
        /// </summary>
        public bool ApplyRunningLeaf(string description, string? targetName) {
            lock (_gate) {
                var changed = false;
                if (description != _lastLeafDescription) {
                    _lastLeafDescription = description;
                    CurrentInstructionDescription = description;
                    CurrentInstructionProgress = null;
                    changed = true;
                }
                if (targetName is not null && targetName != CurrentTargetName) {
                    CurrentTargetName = targetName;
                    changed = true;
                }
                return changed;
            }
        }

        private string? _reasonCode;
        private string? _reasonText;
        private int? _meridianWaitSecondsLeft;
        private bool _meridianFlipUnconfirmed;

        /// <summary>#1589 — an unconfirmed flip was announced and the mount has not moved yet. Apart from the reason slot,
        /// which a tracking_lost hold keeps. Never true on a run that is over: a late report can land after its end.</summary>
        public bool MeridianFlipUnconfirmed {
            get { lock (_gate) { return _meridianFlipUnconfirmed && !IsTerminal(State) && State != SequenceRunState.Aborting; } }
            set { lock (_gate) { _meridianFlipUnconfirmed = value; } }
        }

        public (string? Code, string? Text, int? MeridianWaitSecondsLeft) Reason {
            get { lock (_gate) { return (_reasonCode, _reasonText, _meridianWaitSecondsLeft); } }
        }

        public void SetReason(string? code, string? text, int? meridianWaitSecondsLeft = null) {
            lock (_gate) {
                // #1596 — a report can come after the run ended (a step that did not stop at once); a clear always applies.
                if (code is not null && (IsTerminal(State) || State == SequenceRunState.Aborting)) {
                    return;
                }
                (_reasonCode, _reasonText, _meridianWaitSecondsLeft) =
                    code is null ? (null, null, null) : (code, text, meridianWaitSecondsLeft);
            }
        }

        /// <summary>2026-12-03 — clears the reason only when it is <paramref name="code"/>; true when it was.</summary>
        public bool TryClearReason(string code) {
            lock (_gate) {
                if (_reasonCode != code) {
                    return false;
                }
                (_reasonCode, _reasonText, _meridianWaitSecondsLeft) = (null, null, null);
                return true;
            }
        }

        /// <summary>2026-12-03 — a meridian flip report's reason (a wait, a refusal, or the clear when the flip
        /// moves on). A tracking_lost or cooler_stopped hold wins over it until the user's Resume: a flip that reports while the
        /// hold waits for its pause boundary must not take the reason (and the safety alarm) away.</summary>
        public void SetMeridianReason(string? code, string? text, int? meridianWaitSecondsLeft = null) {
            lock (_gate) {
                if (_reasonCode is TrackingLostReasonCode or CoolerStoppedReasonCode) {
                    return;
                }
                SetReason(code, text, meridianWaitSecondsLeft);
            }
        }

        public void MarkCompleted() {
            lock (_gate) { CompletedUtc = DateTimeOffset.UtcNow; }
        }

        // The run's failed steps, kept apart from the Reason slot: a meridian report and the terminal clear
        // both wipe that slot, and the run's end state still has to say what failed.
        private int _failureCount;
        private string? _firstFailureText;
        private readonly HashSet<string> _failureTexts = new(StringComparer.Ordinal);

        /// <summary>Count one failed step; true the first time this run sees <paramref name="text"/> (the
        /// user is told once per distinct failure, not on every loop pass).</summary>
        public bool RecordFailure(string text) {
            lock (_gate) {
                _failureCount++;
                _firstFailureText ??= text;
                return _failureTexts.Add(text);
            }
        }

        public (int Count, string? First) Failures {
            get { lock (_gate) { return (_failureCount, _firstFailureText); } }
        }

        private int _ctsDisposed;
        // Dispose the CTS exactly once — it's reached from both the worker's
        // finally (terminal) and PruneTerminalRuns eviction. CTS.Dispose is
        // documented idempotent, but the guard makes that explicit + cheap.
        private void DisposeCtsOnce() {
            if (Interlocked.Exchange(ref _ctsDisposed, 1) == 0) {
                Cts.Dispose();
            }
        }

        /// <summary>Dispose the CTS once — the record itself stays queryable in _runs.</summary>
        public void DisposeCts() => DisposeCtsOnce();

        public void Dispose() {
            DisposeCtsOnce();
            // Only full eviction (terminal runs leaving _runs) disposes the edit
            // lock — DisposeCts at run end keeps it, since a late live-edit
            // request may still be queued on it (and gets its terminal-state
            // refusal after acquiring). Review #871 r5: the worker flips State
            // terminal WITHOUT holding EditLock, so eviction can race an
            // in-flight edit that still owns the semaphore — only dispose when
            // it's free right now; otherwise leak it (SemaphoreSlim without a
            // wait handle holds no unmanaged resources, and the holder's
            // Release is additionally ODE-guarded).
            if (EditLock.Wait(0)) {
                EditLock.Dispose();
            }
        }

        /// <summary>#1068 — the sequencer's estimated total / remaining seconds for this run, walked
        /// off the live tree (null until it has loaded). Cheap: the tree is a few dozen nodes.</summary>
        public (double? Total, double? Remaining) EstimatedSeconds() {
            lock (_gate) {
                return EstimatedSecondsLocked();
            }
        }

        // #1080 — the two tree walks run on the per-report checkpoint path as well as every WS
        // publish and GET /state. The pair is cached against a tree version (bumped when a leaf
        // changes status or the run reaches a lifecycle state through the State setter; pause and
        // resume go through TryTransition and rely on the TTL; never on a same-status progress
        // tick) plus a short TTL for the time-based estimates (WaitForTime counts down between
        // status changes).
        // The final capture at tree release walks fresh (fresh: true) so a terminal state never
        // reports a stale "remaining".
        public long EstimateCacheTtlMs { get; init; } = 250;
        private long _treeVersion;
        private long _cachedEstimateVersion = -1;
        private (double? Total, double? Remaining) _cachedEstimate;
        // Monotonic (Environment.TickCount64), not wall clock: a backwards NTP step on an RTC-less
        // Pi must not serve the cache past its TTL and freeze a WaitForTime countdown.
        private long _cachedEstimateAtMs = long.MinValue / 2;

        // Caller holds _gate.
        private (double? Total, double? Remaining) EstimatedSecondsLocked(bool fresh = false) {
            var top = (ISequenceItem?)_bodyTop ?? _root;
            if (top is null) {
                return _finalEstimate; // (null, null) before the tree loads; the last walk after it is released
            }
            var now = Environment.TickCount64;
            var version = Interlocked.Read(ref _treeVersion);
            if (!fresh && version == _cachedEstimateVersion && now - _cachedEstimateAtMs < EstimateCacheTtlMs) {
                return _cachedEstimate;
            }
            _cachedEstimate = (RunEtaEstimator.EstimateTotalSeconds(top), RunEtaEstimator.EstimateRemainingSeconds(top));
            _cachedEstimateAtMs = now;
            _cachedEstimateVersion = version;
            return _cachedEstimate;
        }

        // Outside the run's lock: the forecast reads the telescope, which has a lock of its own.
        public MeridianFlipStatusDto? MeridianFlipStatus() {
            ISequenceContainer? top;
            string? target;
            double? remaining;
            lock (_gate) {
                top = (ISequenceContainer?)_root ?? _bodyTop;
                if (top is null || CompletedUtc is not null) {
                    return null;
                }
                target = CurrentTargetName;
                remaining = EstimatedSecondsLocked().Remaining;
            }
            return FlipStatus(top, target, remaining, DateTimeOffset.UtcNow);
        }

        /// <summary>#2344 — the last pause was announced with a question about the camera.</summary>
        public bool AskedForTheCamera { get; set; }

        /// <summary>#2344 — what the run asks about the camera's angle, while it waits for that.</summary>
        public SequenceCameraTurnDto? CameraTurn => State == SequenceRunState.PausedAwaitingUser && Gate.CameraTurns.Pending is { } t
            ? new(t.TargetName, t.PositionAngleDeg, t.CameraAngleDeg, t.TurnDeg, t.ToleranceDeg, t.RotatorNotConnected)
            : null;

        public SequenceRunStateDto ToDto(Guid sequenceId) {
            SequenceRunStateDto dto;
            lock (_gate) {
                var (total, remaining) = EstimatedSecondsLocked();
                dto = new(
                    SequenceId: sequenceId,
                    RunId: RunId,
                    State: State,
                    CurrentInstructionIndex: CurrentInstructionIndex,
                    CurrentTargetName: CurrentTargetName,
                    FramesCaptured: FramesCaptured,
                    StopAfterFrame: StopAfterFrame,
                    StartedUtc: StartedUtc,
                    CompletedUtc: CompletedUtc,
                    InstructionsCompleted: InstructionsCompleted,
                    InstructionsTotal: InstructionCount,
                    CurrentInstructionDescription: CurrentInstructionDescription,
                    EstimatedTotalSeconds: total,
                    EstimatedRemainingSeconds: remaining,
                    CurrentInstructionProgress: CurrentInstructionProgress,
                    ReasonCode: _reasonCode,
                    ReasonText: _reasonText,
                    MeridianWaitSecondsLeft: _meridianWaitSecondsLeft,
                    MeridianFlipUnconfirmed: MeridianFlipUnconfirmed,
                    GivesWay: OwnFlats,
                    CameraTurn: CameraTurn);
            }
            var plan = PlanSnapshot();
            return dto with { MeridianFlip = MeridianFlipStatus(), PlanFramesDone = plan?.FramesDone ?? 0, CurrentBlockName = plan?.CurrentBlockName };
        }
    }
}