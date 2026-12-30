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
using OpenAstroAra.Server.Contracts;
using OpenAstroAra.Server.Contracts.Refusals;
using OpenAstroAra.Server.Contracts.WsEvents;
using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Diagnostics.CodeAnalysis;
using System.Linq;
using System.Text.Json;
using System.Text.Json.Nodes;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Server.Services;

/// <summary>§42.2 — the guider learns which runs (possibly none) the shared reaction paused for one of its
/// faults, so its star-lost recovery probes and re-centres only for the runs its own episode paused.</summary>
public interface IGuiderEpisodeListener {
    void Paused(EquipmentFaultEvent fault, IReadOnlyList<Guid> runIds);

    /// <summary>Counts the user's guider disconnects. A disconnect drops the open faults without
    /// <c>Recovered</c> and leaves no Disconnected state to read (the guider reads null), so the
    /// paused episode ends when this count moves. A count, not a flag: a Disconnect then Connect
    /// between two polls still ends it.</summary>
    int UserDisconnects => 0;

    /// <summary>#1589 — the shared reaction holds this guider fault no longer: its episode ended (it skipped,
    /// aborted or only notified, the fault was recovered, or the user took the guider back), or the fault
    /// joined a guider episode already running. A fault the guider still has open can then make way for a
    /// new one that runs the plan again. Called outside the reaction's lock.</summary>
    void Released(EquipmentFaultEvent fault) { }

    /// <summary>#2169 — the guider was guiding when this fault took guiding away (a link loss mid-guide;
    /// for a guide camera drop, only when a run was there to guide): the pause also stops the LIGHT in progress, which is not saved or counted and is taken again on
    /// Resume. Called outside the reaction's lock.</summary>
    bool GuidedWhenLost(EquipmentFaultEvent fault) => false;

    /// <summary>#2169 — the episode's fault was one <see cref="GuidedWhenLost"/> said took guiding away; it is
    /// recovered and the runs it paused are about to resume. The guider starts guiding again and waits for it
    /// to settle first, so the run never resumes unguided. False = guiding did not come back: the runs stay
    /// paused and the reaction tries again later. Cancelled when the guider is lost again first. Called outside
    /// the reaction's lock.</summary>
    Task<bool> RestoreGuidingAsync(IReadOnlyList<Guid> runIds, CancellationToken ct) => Task.FromResult(true);

    /// <summary>#2169 — the guide frames the guider took to check this camera-drop fault that did not come back
    /// (0 once it is closed, or for any other fault). Called outside the reaction's lock.</summary>
    int FailedCameraChecks(EquipmentFaultEvent fault) => 0;

    /// <summary>#1871 — why the guide camera of this camera-drop fault is gone, as far as the guider said until now (a
    /// <see cref="GuideCameraLoss"/> code); null once it is closed, or for any other fault. Called outside the reaction's lock.</summary>
    string? GuideCameraLost(EquipmentFaultEvent fault) => null;

}

/// <summary>
/// §42.3 — executes the <see cref="FaultPolicyMatrix"/> plan for each detected equipment fault:
/// pause a running sequence immediately when a sequence-critical device (camera/mount) drops,
/// hot-reconnect on the 0/5/15/30/60 s ladder via <see cref="IEquipmentReconnector"/>, resume
/// the paused runs on recovery, and fall to the plan's terminal action (stay paused / abort +
/// best-effort park) when every attempt fails. One episode per device type at a time; each step
/// is best-effort (SafetyReactionService's rung pattern) and every action is observable via the
/// <c>equipment.fault_action_taken</c> WS event + a notification. The guider's faults take the same
/// path with its own row (<c>on_guider_lost</c>) and no Recovery rung yet: GuiderService runs its own
/// §63.3 / star-lost recoveries and reports <see cref="EquipmentFaultHub.Recovered"/>, which ends the
/// episode and resumes exactly the runs it paused.
/// </summary>
public sealed partial class FaultReactionService : IHostedService, IDisposable {

    private readonly EquipmentFaultHub? _hub;
    private readonly IEquipmentReconnector? _reconnector;
    private readonly IProfileStore? _profiles;
    private readonly Func<ISequencerService?>? _sequencerResolver;
    private readonly ITelescopeService? _telescope;
    private readonly INotificationService? _notifications;
    private readonly IWsBroadcaster? _ws;
    private readonly ILogger<FaultReactionService> _logger;
    private readonly IFaultLogService? _faultLog;
    private readonly Func<IGuiderEpisodeListener?>? _guiderEpisodes;
    // #2066, #2142 — the give-up park stops every routine that holds the mount (Rig Occupancy) and the Polar Aligner
    // first, as the safety park does.
    private readonly RigOccupancy? _occupancy;
    private readonly IPolarAlignerService? _polarAligner;
    private readonly HostGoingDown? _goingDown;

    private readonly object _gate = new();
    // Keyed by normalized DeviceType for recovery-running kinds (their ladder must not stack);
    // notify-only kinds get a unique key so they always run — see OnFault.
    private readonly Dictionary<object, Task> _episodes = [];
    // A guider episode waits here for the hub's Recovered (the guider service's own recoveries are
    // not behind a Recovery rung yet). Registered in OnFault, before the episode task starts, so a
    // Recovered that lands while the pause is still being placed is not lost. Mutated under _gate.
    private readonly Dictionary<object, (EquipmentFaultEvent Fault, TaskCompletionSource Recovered)> _recoveryWaiters = [];
    // #2169 review — a guider episode whose fault recovered and that is now restoring guiding or resuming.
    // A guider fault that lands in that window is the episode's follow-up (the runs it paused stay paused
    // and it waits for that fault's recovery) instead of being let go with no episode. Mutated under _gate.
    private readonly Dictionary<object, GuiderRestore> _guiderRestores = [];
    // #1871 — guide camera drops announced with no run active: their Recovered posts "Guide camera back".
    // Mutated under _gate. shortcut: a drop the user ends by disconnecting the guider (no Recovered) stays here; upgrade if that ever adds up.
    private readonly HashSet<EquipmentFaultEvent> _announcedCameraDrops = [];
    // Guide camera drops with no run active, still inside GuideCameraDropGrace; completed by their Recovered. They
    // wait outside the guider's episode slot, so another guider fault still gets its own episode. Mutated under _gate.
    private readonly Dictionary<EquipmentFaultEvent, TaskCompletionSource> _quietCameraDrops = [];
    // §42.2 items 2+5 — persistence counter for op-channel faults (mutated under _gate).
    private readonly OpFaultEscalator _escalator = new();
    private readonly CancellationTokenSource _cts = new();
    private bool _disposed;

    // Test seams — compress the §42.3 ladder and the connect-confirm polling so unit tests
    // run in milliseconds (the SafetyReactionService knob pattern).
    internal Func<TimeSpan, TimeSpan> DelayShaper { get; set; } = static d => d;
    internal TimeSpan ConnectConfirmTimeout { get; set; } = TimeSpan.FromSeconds(12);
    /// <summary>With no run active, how long a dropped guide camera has to come back before the user is told.
    /// A restarted AlpacaBridge closes it; the guider reopens it by itself in about 3 s, or in about 20 s when the
    /// bridge was still down at its first try (its next one is 15 s later).</summary>
    internal TimeSpan GuideCameraDropGrace { get; set; } = TimeSpan.FromSeconds(40);
    // A connect the service still reports as Connecting is waited out to the Alpaca connect budget
    // (plus slack for the background dispatch) instead of the confirm window: a bridge searching
    // for its hardware answers late, and walking the next rung would only count a false failure.
    internal TimeSpan ConnectInFlightTimeout { get; set; } = AlpacaConnect.Timeout + TimeSpan.FromSeconds(5);
    internal TimeSpan ConnectPollInterval { get; set; } = TimeSpan.FromMilliseconds(500);
    /// <summary>2026-12-03 — fresh tracking=true reads (after the re-enable's grace window) that prove a
    /// re-enable worked. For 2 s after a tracking write the bridge answers with the value it was just given,
    /// so the read right after the write proves nothing (the rig's false "recovered on attempt 1").</summary>
    internal const int TrackingConfirmTicks = 2;
    /// <summary>How long a re-enable rung waits for <see cref="TrackingConfirmTicks"/>: the watch's grace window,
    /// the fresh reads, and slack (20 s at the 2 s refresh).</summary>
    internal TimeSpan TrackingConfirmTimeout { get; set; } = DeviceLifecycle<ITelescopeDevice>.DefaultRefreshInterval
        * (MountTrackingWatch.DefaultCommandGraceTicks + TrackingConfirmTicks + 3);
    /// <summary>Tracking is turned back on by Ara only when the mount stopped more than this east of the
    /// meridian: at or past it, the mount may have stopped at its own limit, and tracking on would drive it
    /// further past its limit, toward the pier.</summary>
    internal const double ReenableEastMarginHours = 2.0 / 60.0;
    /// <summary>2026-12-03 review — how long a tracking stop is re-read before it is held while reads fail
    /// (a link blip): five refresh ticks (10 s). A fresh real read decides sooner.</summary>
    internal TimeSpan TrackingRecheckTimeout { get; set; } = DeviceLifecycle<ITelescopeDevice>.DefaultRefreshInterval * 5;
    // §42.3 linger phase — slow-cadence post-give-up re-adoption (~an hour at the defaults).
    // How often a guider episode that waits for Recovered checks whether the user disconnected the guider.
    internal TimeSpan ReleasePollInterval { get; set; } = TimeSpan.FromSeconds(2);
    /// <summary>#2169 — the waits between tries to bring guiding (or a dropped guide camera) back; the last
    /// one repeats. Internal so tests can shorten it.</summary>
    internal IReadOnlyList<TimeSpan> GuiderRetryBackoff { get; set; } = [
        TimeSpan.FromSeconds(30), TimeSpan.FromMinutes(1), TimeSpan.FromMinutes(2),
    ];
    internal TimeSpan LingerInterval { get; set; } = TimeSpan.FromSeconds(120);
    internal int LingerMaxAttempts { get; set; } = 30;
    /// <summary>#2066, #2142 — how long the park waits for each routine that holds the mount, and the Polar Aligner, to
    /// stop first. A routine that hangs must not hold the park back: the park also counts as a stop, so the routine starts
    /// no move after it.</summary>
    internal TimeSpan StopRoutinesBeforeParkTimeout { get; set; } = TimeSpan.FromSeconds(10);

    public FaultReactionService(
            EquipmentFaultHub? hub = null,
            IEquipmentReconnector? reconnector = null,
            IProfileStore? profiles = null,
            Func<ISequencerService?>? sequencerResolver = null,
            ITelescopeService? telescope = null,
            INotificationService? notifications = null,
            IWsBroadcaster? ws = null,
            ILogger<FaultReactionService>? logger = null,
            IFaultLogService? faultLog = null,
            Func<IGuiderEpisodeListener?>? guiderEpisodes = null,
            RigOccupancy? occupancy = null,
            IPolarAlignerService? polarAligner = null,
            HostGoingDown? goingDown = null) {
        _goingDown = goingDown;
        _occupancy = occupancy;
        _polarAligner = polarAligner;
        _hub = hub;
        _reconnector = reconnector;
        _profiles = profiles;
        _sequencerResolver = sequencerResolver;
        _telescope = telescope;
        _notifications = notifications;
        _ws = ws;
        _logger = logger ?? NullLogger<FaultReactionService>.Instance;
        _faultLog = faultLog;
        _guiderEpisodes = guiderEpisodes;
    }

    public Task StartAsync(CancellationToken cancellationToken) {
        _hub?.Subscribe(OnFault);
        _hub?.SubscribeRecovered(OnRecovered);
        return Task.CompletedTask;
    }

    public async Task StopAsync(CancellationToken cancellationToken) {
        await _cts.CancelAsync().ConfigureAwait(false);
        Task[] running;
        lock (_gate) {
            running = [.. _episodes.Values];
        }
        if (running.Length > 0) {
            // Episodes observe the cancel at their next delay/poll; give them a moment to
            // unwind, but never hold up daemon shutdown.
            await Task.WhenAny(Task.WhenAll(running), Task.Delay(TimeSpan.FromSeconds(3), CancellationToken.None))
                .ConfigureAwait(false);
        }
    }

    /// <summary>Hub callback — invoked synchronously from a device refresh tick, so it only
    /// hands off: one RECOVERY episode per device type at a time (detection publishes once per
    /// episode; a device that recovers and drops again starts a fresh one). Notify-only kinds
    /// (§42.4 op/state-channel faults) never hold the slot and never dedupe — a switch port
    /// mismatch must not lose its one notification just because the same device type happens
    /// to be mid-reconnect (review finding).</summary>
    internal void OnFault(EquipmentFaultEvent fault) {
        // #1589 — the guider publishes its faults while it holds its own _gate, and its listener
        // methods (Paused, Released) take that _gate. So never call _guiderEpisodes
        // inside this service's lock(_gate): a guider thread holding its _gate would wait here for
        // ours while we wait for its _gate — a deadlock. Call the listener after the lock is released.
        if (!TryStartEpisode(fault) && !TryFollowUpGuiderEpisode(fault) && fault.DeviceType == DeviceType.Guider) {
            // #1589 — joined the running guider episode (or none started): no episode holds this fault.
            _guiderEpisodes?.Invoke()?.Released(fault);
        }
    }

    // #2169 review — the guider episode is restoring guiding after its fault recovered: a new guider loss
    // (the link dropped again, the star lost in the restart's settle) becomes its follow-up. The restore in
    // flight is cut short and the episode waits for the new fault's recovery, with the runs still paused.
    private bool TryFollowUpGuiderEpisode(EquipmentFaultEvent fault) {
        if (fault.DeviceType != DeviceType.Guider || fault.Kind is not (EquipmentFaultKind.Disconnected or EquipmentFaultKind.TrackingLost)) {
            return false;
        }
        lock (_gate) {
            var key = (object)NormalizeType(fault.DeviceType);
            if (_disposed || _cts.IsCancellationRequested || !_guiderRestores.TryGetValue(key, out var restore)
                    || restore.FollowUp is not null) {
                return false;
            }
            restore.FollowUp = fault;
            _recoveryWaiters[key] = (fault, new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously));
            // Asynchronous continuations: the restore stops on the pool, never on the guider's publishing thread.
            restore.LostAgain.TrySetResult();
            return true;
        }
    }

    private sealed class GuiderRestore {
        public readonly TaskCompletionSource LostAgain = new(TaskCreationOptions.RunContinuationsAsynchronously);
        public EquipmentFaultEvent? FollowUp;
    }

    // [cameraStayedGone]: the second look at a guide camera drop, after its grace.
    private bool TryStartEpisode(EquipmentFaultEvent fault, bool cameraStayedGone = false) {
        var userResumedUtc = _sequencerResolver?.Invoke()?.LastUserResumeUtc;
        lock (_gate) {
            if (_disposed || _cts.IsCancellationRequested) {
                return false;
            }
            var recoverable = fault.Kind is EquipmentFaultKind.Disconnected or EquipmentFaultKind.TrackingLost;
            var key = recoverable ? (object)NormalizeType(fault.DeviceType) : new object();
            if (recoverable && _episodes.ContainsKey(key)) {
                LogEpisodeAlreadyActive(fault.DeviceType, fault.Kind);
                return false;
            }
            if (cameraStayedGone && !_quietCameraDrops.Remove(fault)) {
                return false; // back just now
            }
            // §42.2 items 2+5 — non-recoverable kinds also feed the persistence counter: the
            // fault that tips its device over the threshold escalates (its episode runs the
            // matrix's escalation plan instead of the plain notify).
            if (recoverable && fault.DeviceType == DeviceType.Guider) {
                _recoveryWaiters[key] = (fault, new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously));
            }
            var escalated = !recoverable
                && _escalator.Observe(NormalizeType(fault.DeviceType), fault.Kind, DateTimeOffset.UtcNow, userResumedUtc);
            _episodes[key] = Task.Run(() => RunEpisodeAsync(key, fault, escalated, cameraStayedGone), CancellationToken.None);
            return true;
        }
    }

    /// <summary>Hub callback for <see cref="EquipmentFaultHub.Recovered"/>: ends the guider episode
    /// that fault started. A recovery of a fault folded into the running episode (a duplicate) does
    /// not end it.</summary>
    internal void OnRecovered(EquipmentFaultEvent fault) {
        bool announceBack;
        lock (_gate) {
            var key = (object)NormalizeType(fault.DeviceType);
            if (_recoveryWaiters.TryGetValue(key, out var waiter) && waiter.Fault == fault && waiter.Recovered.TrySetResult()) {
                // #2169 review — from here a new guider fault is this episode's follow-up (TryFollowUpGuiderEpisode).
                _guiderRestores.TryAdd(key, new GuiderRestore());
            }
            announceBack = _announcedCameraDrops.Remove(fault);
            if (_quietCameraDrops.Remove(fault, out var quiet)) {
                quiet.TrySetResult();
            }
        }
        if (announceBack) {
            _ = NotifyGuideCameraBackAsync(fault);
        }
    }

    private Task NotifyGuideCameraBackAsync(EquipmentFaultEvent fault) =>
        NotifyQuietlyAsync(NotificationSeverity.Info, "Guide camera back",
            $"'{fault.DeviceName ?? "The guider"}' reconnected the guide camera and is taking frames again.");

    /// <summary>Completion of every in-flight episode (tests await this after OnFault).</summary>
    internal Task WhenIdleAsync() {
        Task[] running;
        lock (_gate) {
            running = [.. _episodes.Values];
        }
        return Task.WhenAll(running);
    }

    /// <summary>Whether an episode of this device is under way (a guide camera drop that waits out its grace is none).</summary>
    internal bool HasEpisode(DeviceType type) {
        lock (_gate) {
            return _episodes.ContainsKey(NormalizeType(type));
        }
    }

    // FlatDevice/CoverCalibrator are one physical device under two tokens — one episode
    // covers both (shared collapse: DeviceTypeExtensions.Canonical).
    private static DeviceType NormalizeType(DeviceType t) => t.Canonical();

    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "Episode boundary: a reaction episode runs on a fire-and-forget task; any escape must be logged and contained, never surface as an unobserved task exception. CA1031's log-and-recover boundary applies.")]
    private async Task RunEpisodeAsync(object key, EquipmentFaultEvent fault, bool escalated = false, bool cameraStayedGone = false) {
        LeftMoves.Leave();
        try {
            var plan = FaultPolicyMatrix.Resolve(fault.DeviceType, fault.Kind, ReadPolicies(), escalated);
            var label = fault.DeviceName ?? fault.DeviceId ?? fault.DeviceType.ToString();
            LogEpisodeStarted(fault.DeviceType, fault.Kind, label, plan.RetrySchedule.Count, plan.TerminalAction);

            if (plan.Escalated) {
                await ExecuteEscalationAsync(fault, plan, label).ConfigureAwait(false);
                return;
            }

            Task? guiderRecovered = null;
            lock (_gate) {
                if (_recoveryWaiters.TryGetValue(key, out var waiter)) {
                    guiderRecovered = waiter.Recovered.Task;
                }
            }
            if (guiderRecovered is not null) {
                await RunGuiderEpisodeAsync(key, fault, plan, label, guiderRecovered, cameraStayedGone).ConfigureAwait(false);
                return;
            }

            if (fault.DeviceType == DeviceType.Telescope && fault.Kind == EquipmentFaultKind.TrackingLost
                    && plan.TerminalAction != FaultTerminalAction.None) {
                await RunTrackingEpisodeAsync(fault, plan, label).ConfigureAwait(false);
                return;
            }

            if (fault.DeviceType == DeviceType.Camera && fault.Kind == EquipmentFaultKind.ValueMismatch
                    && await HoldRunsForCoolerAsync(fault, label).ConfigureAwait(false)) {
                return;
            }

            if (plan.RetrySchedule.Count == 0 && plan.TerminalAction == FaultTerminalAction.None) {
                await PublishActionAsync(fault, "notify_only").ConfigureAwait(false);
                await NotifyFaultQuietlyAsync(fault.DeviceType, plan.GiveUpSeverity, $"{fault.DeviceType} fault: {EquipmentFaultHub.WireToken(fault.Kind)}",
                    $"'{label}' reported {EquipmentFaultHub.WireToken(fault.Kind)}{Detail(fault)}.").ConfigureAwait(false);
                return;
            }

            // Pause FIRST (§42.3 flagged decision): the pause lets a frame in progress finish
            // and stops any other instruction, to run again on Resume — and a sequence must
            // not keep exposing into a dead camera or slewing an unwatched mount while the
            // ladder runs.
            IReadOnlyList<Guid> pausedRuns = plan.PauseWhileRecovering
                ? await PauseOrJoinAsync(key, join: fault.Kind == EquipmentFaultKind.Disconnected).ConfigureAwait(false)
                : [];
            if (pausedRuns.Count > 0) {
                await PublishActionAsync(fault, "sequence_paused", extra: p => p["paused_runs"] = pausedRuns.Count)
                    .ConfigureAwait(false);
            }

            if (plan.RetrySchedule.Count > 0) {
                await PublishActionAsync(fault, "reconnecting", extra: p => p["max_attempts"] = plan.RetrySchedule.Count)
                    .ConfigureAwait(false);
                await NotifyFaultQuietlyAsync(fault.DeviceType, NotificationSeverity.Warning, $"{fault.DeviceType} lost — recovering",
                    $"'{label}' {EquipmentFaultHub.WireToken(fault.Kind)}{Detail(fault)}; attempting recovery "
                    + $"(up to {plan.RetrySchedule.Count} tries{(pausedRuns.Count > 0 ? ", sequence paused" : "")}).")
                    .ConfigureAwait(false);
                for (var attempt = 1; attempt <= plan.RetrySchedule.Count; attempt++) {
                    await DelayAsync(plan.RetrySchedule[attempt - 1]).ConfigureAwait(false);
                    if (_cts.IsCancellationRequested) {
                        return;
                    }
                    // #1307 — a user who disconnected the device while the ladder ran has taken it
                    // back: the rung must not re-dispatch (that connect would overwrite their
                    // Disconnected with Error and the linger could no longer tell it from a lost
                    // device). Checked before the attempt AND after a failed one, so a disconnect
                    // that lands mid-confirm is seen before the next rung.
                    if (fault.Kind == EquipmentFaultKind.Disconnected
                            && await ReleasedByUserAsync(fault, label, pausedRuns).ConfigureAwait(false)) {
                        return;
                    }
                    var recovered = await TryReconnectAsync(fault.DeviceType).ConfigureAwait(false);
                    if (!recovered && fault.Kind == EquipmentFaultKind.Disconnected
                            && await ReleasedByUserAsync(fault, label, pausedRuns).ConfigureAwait(false)) {
                        return;
                    }
                    if (recovered) {
                        var resumed = pausedRuns.Count > 0 ? await ResumeRunsAsync(pausedRuns, key).ConfigureAwait(false) : 0;
                        var n = attempt;
                        await PublishActionAsync(fault, "recovered", extra: p => {
                            p["attempts"] = n;
                            p["resumed_runs"] = resumed;
                        }).ConfigureAwait(false);
                        await NotifyBackQuietlyAsync(fault.DeviceType, $"{fault.DeviceType} recovered",
                            $"'{label}' recovered on attempt {attempt}", pausedRuns, resumed).ConfigureAwait(false);
                        LogRecovered(fault.DeviceType, attempt);
                        return;
                    }
                }
            }

            // #1307 — a plan with no retries reaches here straight from the pause; the same release
            // check applies before the terminal action parks a mount the user just let go of.
            if (fault.Kind == EquipmentFaultKind.Disconnected
                    && await ReleasedByUserAsync(fault, label, pausedRuns).ConfigureAwait(false)) {
                return;
            }
            var stillPaused = await ExecuteTerminalAsync(fault, plan, label, pausedRuns).ConfigureAwait(false);

            // §42.3 — the ladder is ~2 min end-to-end, but real outages (a USB hub off for ten
            // minutes, an AlpacaBridge host rebooting) outlive it. After the terminal action a
            // DISCONNECT episode lingers at a slow cadence and re-adopts the device if it comes
            // back — no user surgery. The episode keeps holding its device-type slot so a
            // re-fire can't stack a second ladder on top of the linger.
            if (fault.Kind == EquipmentFaultKind.Disconnected) {
                await LingerForReadoptionAsync(key, fault, label, stillPaused).ConfigureAwait(false);
            }
        } catch (OperationCanceledException) {
            // daemon shutting down — the episode just stops
        } catch (Exception ex) {
            LogEpisodeFailed(fault.DeviceType, ex);
        } finally {
            bool guiderEpisode;
            EquipmentFaultEvent? lastHeld = null;
            LeavePausedRuns(key);
            lock (_gate) {
                _episodes.Remove(key);
                guiderEpisode = _recoveryWaiters.Remove(key, out var waiter);
                lastHeld = waiter.Fault;
                _guiderRestores.Remove(key);
            }
            // #1589 — after the slot is free, so a fault the guider publishes in answer starts its own episode.
            // #2169 review — a follow-up the episode took over is let go too.
            if (guiderEpisode) {
                _guiderEpisodes?.Invoke()?.Released(fault);
                if (lastHeld is not null && !ReferenceEquals(lastHeld, fault)) {
                    _guiderEpisodes?.Invoke()?.Released(lastHeld);
                }
            }
        }
    }

    // A camera's only value_mismatch is a cooler that Ara switched on and that does not cool. One that had
    // worked was switched on again first: an active run waits for the user, with the reason. False with no run to hold.
    private async Task<bool> HoldRunsForCoolerAsync(EquipmentFaultEvent fault, string label) {
        var held = await HoldRunsForUserQuietlyAsync(await ActiveRunIdsQuietlyAsync().ConfigureAwait(false),
            SequencerService.CoolerStoppedReasonCode, CameraService.CoolerStoppedText).ConfigureAwait(false);
        if (held == 0) {
            return false;
        }
        await PublishActionAsync(fault, "sequence_paused", extra: p => p["paused_runs"] = held).ConfigureAwait(false);
        await NotifyFaultQuietlyAsync(fault.DeviceType, NotificationSeverity.Error, "Camera cooler stopped: run paused",
            $"'{label}': {CameraService.CoolerStoppedText}").ConfigureAwait(false);
        return true;
    }

    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "Best-effort rung: a sequencer fault reads as no active run (nothing is held). CA1031's log-and-recover boundary applies.")]
    private async Task<IReadOnlyList<Guid>> ActiveRunIdsQuietlyAsync() {
        var sequencer = _sequencerResolver?.Invoke();
        if (sequencer is null) {
            return [];
        }
        try {
            return await sequencer.ActiveRunIdsAsync(CancellationToken.None).ConfigureAwait(false) ?? [];
        } catch (Exception ex) {
            LogRungFailed("active_runs", ex);
            return [];
        }
    }

    // 2026-12-03 rig — the mount stopped tracking at its own meridian limit and the run imaged a still
    // mount for 1.5 h. Only runs that still need tracking (a LIGHT frame ahead) are touched: they are
    // paused at once and the trailed light in flight stopped. A fresh read then confirms the stop (a link
    // blip that ends with tracking on resumes them). Ara turns tracking back on only when the mount stopped
    // well east of the meridian, counts it back only on fresh reads, and stops trying when the user takes
    // the mount over; otherwise (or when that fails) the runs are held for the user with the reason in
    // plain words, which sounds the client's safety alarm, and a notification is posted. A darks or flats
    // run, or no run, gets the notification only. on_tracking_lost's abort-and-park terminal stays as it was.
    private async Task RunTrackingEpisodeAsync(EquipmentFaultEvent fault, FaultPlan plan, string label) {
        var generation = TrackingCommandGenerationQuietly();
        var offAtFault = TrackingOffTicksQuietly();
        var runs = await RunsNeedingTrackingQuietlyAsync().ConfigureAwait(false);
        IReadOnlyList<Guid> pausedRuns = plan.PauseWhileRecovering && runs.Holdable.Count > 0
            ? await PauseRunsQuietlyAsync(runs.Holdable).ConfigureAwait(false)
            : [];
        if (pausedRuns.Count > 0) {
            await PublishActionAsync(fault, "sequence_paused", extra: p => p["paused_runs"] = pausedRuns.Count)
                .ConfigureAwait(false);
        }

        // 2026-12-03 review — one more fresh read before anything else: a link blip that ends with tracking on
        // is not a stop, and while reads fail the position may be unknown for a moment.
        var (stillOff, hourAngle, flipMaxMinutes) = await RecheckTrackingStopAsync(offAtFault).ConfigureAwait(false);
        if (!stillOff) {
            await RecoveredTrackingAsync(fault, label, pausedRuns, attempts: 0).ConfigureAwait(false);
            return;
        }

        runs = await RunsNeedingTrackingQuietlyAsync().ConfigureAwait(false);
        if (runs.Holdable.Count == 0 && runs.UserPaused.Count == 0) {
            // Nothing needs tracking (no run, or darks, bias or flats): the user is told, nothing is held, and
            // tracking is left off (no unasked mount motion).
            await PublishActionAsync(fault, "notify_only").ConfigureAwait(false);
            await NotifyFaultQuietlyAsync(fault.DeviceType, NotificationSeverity.Warning, "Mount stopped tracking",
                runs.Unfinished > 0 ? NoTrackingRunStopText : NoRunTrackingStopText).ConfigureAwait(false);
            LogTrackingStopHeld(0, hourAngle);
            return;
        }

        var reenableTried = false;
        if (plan.RetrySchedule.Count > 0 && runs.Holdable.Count > 0 && hourAngle is double ha && ha < -ReenableEastMarginHours) {
            reenableTried = true;
            await PublishActionAsync(fault, "reconnecting", extra: p => p["max_attempts"] = plan.RetrySchedule.Count)
                .ConfigureAwait(false);
            await NotifyFaultQuietlyAsync(fault.DeviceType, NotificationSeverity.Warning, "Mount stopped tracking — turning it back on",
                $"'{label}' stopped tracking; Ara is turning tracking back on (up to {plan.RetrySchedule.Count} tries"
                + $"{(pausedRuns.Count > 0 ? ", run paused" : "")}).").ConfigureAwait(false);
            for (var attempt = 1; attempt <= plan.RetrySchedule.Count; attempt++) {
                await DelayAsync(plan.RetrySchedule[attempt - 1]).ConfigureAwait(false);
                if (_cts.IsCancellationRequested) {
                    return;
                }
                // 2026-12-03 review — the user parked, stopped the mount, changed tracking or took the runs back:
                // the mount is theirs, and no rung may turn tracking back on behind them.
                if (await UserTookOverTrackingAsync(generation, pausedRuns).ConfigureAwait(false)) {
                    await ReleasedTrackingAsync(fault, label, pausedRuns).ConfigureAwait(false);
                    return;
                }
                var (back, own) = await TryReenableTrackingAsync().ConfigureAwait(false);
                generation = own ?? generation;
                if (back) {
                    await RecoveredTrackingAsync(fault, label, pausedRuns, attempt).ConfigureAwait(false);
                    return;
                }
            }
            if (await UserTookOverTrackingAsync(generation, pausedRuns).ConfigureAwait(false)) {
                await ReleasedTrackingAsync(fault, label, pausedRuns).ConfigureAwait(false);
                return;
            }
        }

        if (plan.TerminalAction != FaultTerminalAction.PauseSequence) {
            // 2026-12-04 review — `attempts` says what was tried: none at or past the meridian.
            await ExecuteTerminalAsync(fault, plan, label, pausedRuns, attempts: reenableTried ? plan.RetrySchedule.Count : 0)
                .ConfigureAwait(false);
            return;
        }
        var policies = ReadPolicies();
        var text = TrackingStopText(hourAngle, flipMaxMinutes, policies?.MeridianFlipAuto ?? true, policies?.MeridianPauseMin,
            reenableTried);
        // 2026-12-03 review — every run that needs tracking and is Running or paused by the daemon (another
        // reaction's pause too: its later auto-resume must not image a still mount), not only the ones paused here.
        runs = await RunsNeedingTrackingQuietlyAsync().ConfigureAwait(false);
        var held = await HoldRunsForUserQuietlyAsync(runs.Holdable, SequencerService.TrackingLostReasonCode, text).ConfigureAwait(false);
        await PublishActionAsync(fault, "gave_up", persistAs: "gave_up:pause_sequence", extra: p => {
            p["terminal"] = "pause_sequence";
            p["attempts"] = reenableTried ? plan.RetrySchedule.Count : 0;
            if (held > 0) {
                p["paused_runs"] = held;
            }
        }).ConfigureAwait(false);
        await NotifyFaultQuietlyAsync(fault.DeviceType, plan.GiveUpSeverity,
            held > 0 ? "Mount stopped tracking: run paused" : "Mount stopped tracking",
            held > 0 ? text : NotHeldTrackingStopText(reenableTried, runs.UserPaused.Count > 0)).ConfigureAwait(false);
        LogTrackingStopHeld(held, hourAngle);
    }

    // Tracking reads on again (a blip, or a re-enable that worked): the runs this episode paused go on.
    private async Task RecoveredTrackingAsync(EquipmentFaultEvent fault, string label, IReadOnlyList<Guid> pausedRuns, int attempts) {
        var resumed = pausedRuns.Count > 0 ? await ResumeRunsAsync(pausedRuns).ConfigureAwait(false) : 0;
        await PublishActionAsync(fault, "recovered", extra: p => {
            p["attempts"] = attempts;
            p["resumed_runs"] = resumed;
        }).ConfigureAwait(false);
        await NotifyBackQuietlyAsync(fault.DeviceType, $"{fault.DeviceType} recovered",
            $"'{label}' is tracking again{(attempts > 0 ? $" (attempt {attempts})" : "")}", pausedRuns, resumed).ConfigureAwait(false);
        LogRecovered(fault.DeviceType, attempts);
    }

    // The user took the mount over while Ara was turning tracking back on: Ara stops, and the runs it paused
    // stay paused for the user's Resume.
    private async Task ReleasedTrackingAsync(EquipmentFaultEvent fault, string label, IReadOnlyList<Guid> pausedRuns) {
        await PublishActionAsync(fault, "released", persistAs: "released:user_command", extra: p => {
            p["paused_runs"] = pausedRuns.Count;
        }).ConfigureAwait(false);
        // #2368 — the bad weather parks the mount too, and then nobody used it.
        var (why, needsThePerson) = WaitsForTheSky(pausedRuns) == SkyHold.None ? (null, true) : await StillPausedAsync(pausedRuns).ConfigureAwait(false);
        if (needsThePerson) {
            LeaveToThePersonQuietly(pausedRuns);
        }
        await NotifyFaultQuietlyAsync(fault.DeviceType, needsThePerson ? ReleasedSeverity(pausedRuns) : NotificationSeverity.Info, "Mount stopped tracking",
            why is not null ? $"'{label}' stopped tracking, and Ara does not turn it back on now. {why}"
            : $"'{label}' was used while Ara was turning tracking back on, so Ara stopped. "
            + (pausedRuns.Count > 0 ? "The run stays paused. Press Resume when the mount is ready." : "Tracking was left as you set it."))
            .ConfigureAwait(false);
        LogTrackingReleasedByUser();
    }

    /// <summary>2026-12-03 review — after the pause: wait for a fresh tracking read. Tracking reads on → not
    /// stopped. A fresh real off read with a known position → stopped. While reads fail, keep re-reading up to
    /// <see cref="TrackingRecheckTimeout"/>; then the last real read (off) and whatever position is known decide.</summary>
    private async Task<(bool StillOff, double? HourAngleHours, double FlipMaxMinutes)> RecheckTrackingStopAsync(int offAtFault) {
        var sw = Stopwatch.StartNew();
        while (true) {
            var (hourAngle, flipMax) = TrackingStopPositionQuietly();
            if (TrackingConfirmedTicksQuietly() > 0) {
                return (false, hourAngle, flipMax);
            }
            if (TrackingOffTicksQuietly() > offAtFault && hourAngle is not null) {
                return (true, hourAngle, flipMax);
            }
            if (sw.Elapsed >= TrackingRecheckTimeout) {
                return (true, hourAngle, flipMax);
            }
            await Task.Delay(ConnectPollInterval, _cts.Token).ConfigureAwait(false);
        }
    }

    // The user took the mount over: a mount command that is not the ladder's own write, a parked mount, or
    // none of the runs this episode paused still in the daemon's custody (resumed, re-paused or stopped).
    private async Task<bool> UserTookOverTrackingAsync(long generation, IReadOnlyList<Guid> pausedRuns) {
        if (TrackingCommandGenerationQuietly() != generation) {
            return true;
        }
        if (await MountParkedQuietlyAsync().ConfigureAwait(false)) {
            return true;
        }
        return pausedRuns.Count > 0 && !await AnyStillDaemonPausedAsync(pausedRuns).ConfigureAwait(false);
    }

    internal const string NoRunTrackingStopText =
        "The mount stopped tracking while no run was going. Ara did not turn tracking back on.";

    internal const string NoTrackingRunStopText =
        "The mount stopped tracking. The run going now does not need it (darks, bias or flats), so it goes on. "
        + "Ara did not turn tracking back on.";

    internal const string UserPausedTrackingStopText =
        "The mount stopped tracking while the run was paused. Ara checks the mount again when you press Resume.";

    internal const string ReenableFailedNoRunText =
        "The mount stopped tracking and did not start again when Ara turned it back on. Check the mount.";

    /// <summary>2026-12-03 review — the notification when no run was held: the facts, never "no run" when one
    /// was paused or Ara tried to turn tracking on.</summary>
    internal static string NotHeldTrackingStopText(bool reenableTried, bool userPausedRun) =>
        userPausedRun ? UserPausedTrackingStopText
        : reenableTried ? ReenableFailedNoRunText
        : NoRunTrackingStopText;

    /// <summary>#1589 — a stop near the meridian with auto flip on: the mount's own limit came before Ara's
    /// pause. Either fix works: a longer "Stop before meridian", or a later limit on the mount.</summary>
    internal const string StopBeforeMeridianTrackingStopText =
        "The mount stopped tracking on its own before Ara paused for the flip. In Ara, set \"Stop before meridian\" to a longer time "
        + "(Settings → Unattended running → When to stop, or the Mount window in Simple Mode), or set the mount's own meridian "
        + "limit later. Then press Resume.";

    /// <summary>#1589 — the same stop when no "Stop before meridian" choice can reach it (the pause is already the
    /// largest choice, or the stop came more than 30 minutes east): only the mount's limit is left to change.</summary>
    internal const string MountLimitOnlyTrackingStopText =
        "The mount stopped tracking on its own before Ara paused for the flip. Set the mount's own meridian limit later, "
        + "then press Resume.";

    /// <summary>2026-12-03 — why the run is held, in plain words (the run's reason, the alarm and the
    /// notification). <paramref name="hourAngleHours"/> null = the position is unknown. <paramref name="pauseMin"/>
    /// is the profile's "Stop before meridian" (null = unread: the smallest choice).</summary>
    internal static string TrackingStopText(double? hourAngleHours, double flipMaxMinutes, bool autoFlip, int? pauseMin,
            bool reenableFailed) {
        if (hourAngleHours is not double ha) {
            return "The mount stopped tracking. Ara could not read where it is pointing, so it did not turn tracking back on. "
                + "Check the mount, then press Resume to turn tracking back on.";
        }
        // #1589 — Ara pauses `pause` min before the meridian and may flip up to flipMaxMinutes past it. A stop from
        // an hour before that pause up to Ara's latest flip is most likely the mount's own meridian limit, set too
        // early. This holds whether or not turning tracking back on was tried.
        var pause = pauseMin ?? MeridianPause.Choices[0];
        var nearMeridian = ha >= -(pause + 60) / 60.0 && ha <= flipMaxMinutes / 60.0;
        if (autoFlip && nearMeridian) {
            // A longer "Stop before meridian" helps only when a larger choice reaches the stop: the largest choice
            // is 30 min, so a stop further east than that (or a pause already at 30) leaves only the mount's limit.
            var minutesEast = -ha * 60.0;
            var longerPauseHelps = pause < MeridianPause.Choices[^1] && minutesEast <= MeridianPause.Choices[^1];
            return longerPauseHelps ? StopBeforeMeridianTrackingStopText : MountLimitOnlyTrackingStopText;
        }
        if (reenableFailed) {
            return "The mount stopped tracking and did not start again when Ara turned it back on. "
                + "Check the mount, then press Resume to try again.";
        }
        if (ha < -ReenableEastMarginHours) {
            // East of the meridian with no re-enable tried (on_tracking_lost = pause, or no retries).
            return "The mount stopped tracking. Check the mount, then press Resume to turn tracking back on.";
        }
        return "The mount stopped tracking at or past the meridian. Ara did not turn tracking back on, so the mount cannot run "
            + "into its limit or the pier. Check the mount, then press Resume to turn tracking back on.";
    }

    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "Best-effort read: a mount read fault counts as not parked (the other take-over checks still run). CA1031's log-and-recover boundary applies.")]
    private async Task<bool> MountParkedQuietlyAsync() {
        if (_telescope is null) {
            return false;
        }
        try {
            var dto = await _telescope.GetAsync(_cts.Token).ConfigureAwait(false);
            return dto?.Runtime?.Parked == true;
        } catch (OperationCanceledException) {
            throw;
        } catch (Exception ex) {
            LogRungFailed("parked_read", ex);
            return false;
        }
    }

    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "Best-effort read of an in-memory counter; a fault reads as zero. CA1031's log-and-recover boundary applies.")]
    private int TrackingConfirmedTicksQuietly() {
        try {
            return _telescope?.TrackingConfirmedTicks ?? 0;
        } catch (Exception ex) {
            LogRungFailed("tracking_confirmed", ex);
            return 0;
        }
    }

    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "Best-effort read of an in-memory counter; a fault reads as zero. CA1031's log-and-recover boundary applies.")]
    private int TrackingOffTicksQuietly() {
        try {
            return _telescope?.TrackingOffTicks ?? 0;
        } catch (Exception ex) {
            LogRungFailed("tracking_off", ex);
            return 0;
        }
    }

    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "Best-effort read of an in-memory counter; a fault reads as zero. CA1031's log-and-recover boundary applies.")]
    private long TrackingCommandGenerationQuietly() {
        try {
            return _telescope?.TrackingCommandGeneration ?? 0;
        } catch (Exception ex) {
            LogRungFailed("tracking_generation", ex);
            return 0;
        }
    }

    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "Best-effort rung: a sequencer fault reads as no run needing tracking (nothing is held). CA1031's log-and-recover boundary applies.")]
    private async Task<TrackingRuns> RunsNeedingTrackingQuietlyAsync() {
        var sequencer = _sequencerResolver?.Invoke();
        if (sequencer is null) {
            return TrackingRuns.None;
        }
        try {
            return await sequencer.RunsNeedingTrackingAsync(CancellationToken.None).ConfigureAwait(false) ?? TrackingRuns.None;
        } catch (Exception ex) {
            LogRungFailed("tracking_runs", ex);
            return TrackingRuns.None;
        }
    }

    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "Best-effort rung: a sequencer fault must not stop the remaining reaction steps. CA1031's log-and-recover boundary applies.")]
    private async Task<IReadOnlyList<Guid>> PauseRunsQuietlyAsync(IReadOnlyList<Guid> ids) {
        var sequencer = _sequencerResolver?.Invoke();
        if (sequencer is null) {
            return [];
        }
        try {
            // The light in flight on a stopped mount is trailed: it is stopped and taken again on Resume.
            return await sequencer.PauseRunsAsync(ids.ToArray(), interruptFrames: true, CancellationToken.None).ConfigureAwait(false) ?? [];
        } catch (Exception ex) {
            LogRungFailed("pause", ex);
            return [];
        }
    }

    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "Best-effort read: an unknown position is the safe answer (tracking is not turned back on). CA1031's log-and-recover boundary applies.")]
    private (double? HourAngleHours, double FlipMaxMinutes) TrackingStopPositionQuietly() {
        if (_telescope is null) {
            return (null, 10);
        }
        try {
            return _telescope.TrackingStopPosition();
        } catch (Exception ex) {
            LogRungFailed("tracking_stop_position", ex);
            return (null, 10);
        }
    }

    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "Best-effort rung: a sequencer fault must not stop the remaining reaction steps. CA1031's log-and-recover boundary applies.")]
    private async Task<int> HoldRunsForUserQuietlyAsync(IReadOnlyList<Guid> ids, string reasonCode, string text) {
        var sequencer = _sequencerResolver?.Invoke();
        if (sequencer is null || ids.Count == 0) {
            return 0;
        }
        try {
            return await sequencer.HoldRunsForUserAsync(ids.ToArray(), reasonCode, text, CancellationToken.None)
                .ConfigureAwait(false);
        } catch (Exception ex) {
            LogRungFailed("hold", ex);
            return 0;
        }
    }

    // §42.2 guider row (FaultPolicyMatrix.ResolveGuider): skip / abort act and end; a pause waits for
    // the guider service's Recovered (or the user taking the guider back) and resumes exactly the runs
    // it paused. No runs: the fault is recorded and broadcast, the action is notify_only.
    private async Task RunGuiderEpisodeAsync(object key, EquipmentFaultEvent fault, FaultPlan plan, string label, Task recovered,
            bool cameraStayedGone) {
        var disconnectsAtFault = _guiderEpisodes?.Invoke()?.UserDisconnects ?? 0;
        var what = fault.Details switch {
            "star_lost" => "Guide star lost",
            "equipment_disconnected" => "Guide camera dropped",
            "dec_runaway" => "Dec guiding ran away",
            _ => "Guiding lost",
        };
        // #1589 — the daemon stopped guiding itself: guiding on the same calibration would run away again.
        var advice = fault.Details == "dec_runaway"
            ? " Guiding was stopped. Calibrate the guider again (after a meridian flip, check the guider's 'Meridian flip reverses Dec' setting) before you resume."
            : "";
        if (plan.Skip || plan.TerminalAction == FaultTerminalAction.Abort) {
            var acted = plan.Skip ? await SkipActiveRunsAsync().ConfigureAwait(false) : await AbortActiveRunsAsync().ConfigureAwait(false);
            if (acted == 0) {
                await NotifyNoRunGuiderFaultAsync(fault, plan, label, what, advice, recovered, disconnectsAtFault, cameraStayedGone).ConfigureAwait(false);
            } else if (plan.Skip) {
                await PublishActionAsync(fault, "skipped", extra: p => p["skipped_runs"] = acted).ConfigureAwait(false);
                await NotifyQuietlyAsync(plan.GiveUpSeverity, $"{what} — current target skipped",
                    $"{Reported(fault, label)} and your safety policy is set to skip: the current instructions were skipped.{advice}").ConfigureAwait(false);
            } else {
                await PublishActionAsync(fault, "gave_up", persistAs: "gave_up:abort", extra: p => {
                    p["terminal"] = "abort";
                    p["aborted_runs"] = acted;
                }).ConfigureAwait(false);
                await NotifyQuietlyAsync(plan.GiveUpSeverity, $"{what} — sequence aborted",
                    $"{Reported(fault, label)} and your safety policy is set to abort: {acted} run(s) aborted, the mount was not parked.{advice}").ConfigureAwait(false);
            }
            return;
        }

        // Outside _gate: the guider takes its own lock (lock order guider, hub, reaction).
        // #2169 — guiding was on when the link went: the light in progress is stopped, not finished unguided,
        // and guiding is restarted before the runs resume.
        var guided = _guiderEpisodes?.Invoke()?.GuidedWhenLost(fault) == true;
        var interruptFrames = plan.Adoptable || guided;
        var paused = await PauseOrJoinAsync(key, join: fault.Kind == EquipmentFaultKind.Disconnected, plan.Adoptable, interruptFrames).ConfigureAwait(false);
        _guiderEpisodes?.Invoke()?.Paused(fault, paused);
        if (paused.Count == 0) {
            await NotifyNoRunGuiderFaultAsync(fault, plan, label, what, advice, recovered, disconnectsAtFault, cameraStayedGone).ConfigureAwait(false);
            return;
        }
        LeaveARunawayToThePerson(fault);
        await PublishActionAsync(fault, "sequence_paused", extra: p => p["paused_runs"] = paused.Count).ConfigureAwait(false);
        await NotifyFaultQuietlyAsync(fault.DeviceType, plan.GiveUpSeverity, $"{what} — sequence paused",
            $"{Reported(fault, label)}: {paused.Count} run(s) paused so no unguided frame burns sky time. "
            + $"They resume on their own once the guider is back{AndForTheSky(paused)}; otherwise Resume them.{advice}").ConfigureAwait(false);

        var current = fault;
        var retry = new GuiderRetry();
        var guidingIsBack = true;
        while (true) {
            // #2169 rig check — a camera drop is over only when real frames come (the guider's own camera watch
            // checks it); until then the user is told once and a run the user takes over ends the wait.
            var cameraDrop = current.Details == "equipment_disconnected";
            while (!recovered.IsCompleted) {
                await Task.WhenAny(recovered, Task.Delay(ReleasePollInterval, _cts.Token)).ConfigureAwait(false);
                if (_cts.IsCancellationRequested) {
                    return; // daemon shutdown: the runs stay paused, as the ladder leaves them
                }
                if (recovered.IsCompleted) {
                    break;
                }
                if (cameraDrop) {
                    if (await UserTookOverAsync(current, label, paused, disconnectsAtFault).ConfigureAwait(false)) {
                        return;
                    }
                    // Not after the grace: that check failed before the runs were paused, and the user was told just now.
                    if (!(cameraStayedGone && ReferenceEquals(current, fault)) && !retry.Told && (_guiderEpisodes?.Invoke()?.FailedCameraChecks(current) ?? 0) > 0) {
                        await TellStillTryingAsync(retry, label, paused, guided: false, camera: !guided, CameraLostSentence(current) + " ").ConfigureAwait(false);
                    }
                    continue;
                }
                var userDisconnected = (_guiderEpisodes?.Invoke()?.UserDisconnects ?? 0) != disconnectsAtFault;
                if (await ReleasedByUserAsync(current, label, paused, userDisconnected).ConfigureAwait(false)) {
                    return;
                }
            }
            GuiderRestore restore;
            lock (_gate) {
                if (!_guiderRestores.TryGetValue(key, out restore!)) {
                    restore = new GuiderRestore();
                    _guiderRestores[key] = restore;
                }
            }
            // #2169 — guiding first: a run that was guided resumes only once guiding is back and settled. If it
            // does not come back yet, the runs stay paused (never resumed unguided) and Ara tries again.
            var outcome = guided
                ? await RetryUntilBackAsync(current, label, paused, restore.LostAgain.Task, disconnectsAtFault, retry).ConfigureAwait(false)
                : GuiderRetryOutcome.Back;
            EquipmentFaultEvent? followUp = null;
            lock (_gate) {
                if (_guiderRestores.Remove(key)) {
                    followUp = restore.FollowUp;
                    if (followUp is not null && _recoveryWaiters.TryGetValue(key, out var waiter)) {
                        recovered = waiter.Recovered.Task;
                    }
                }
            }
            if (followUp is not null) {
                // #2169 review — guider lost again before the runs resumed: they stay paused for the new fault.
                // A link or camera loss during a guided restore still needs guiding back; a star loss
                // relocks on its own.
                guided = followUp.Kind == EquipmentFaultKind.Disconnected
                    ? guided || _guiderEpisodes?.Invoke()?.GuidedWhenLost(followUp) == true
                    : _guiderEpisodes?.Invoke()?.GuidedWhenLost(followUp) == true;
                _guiderEpisodes?.Invoke()?.Paused(followUp, paused);
                LeaveARunawayToThePerson(followUp);
                LogGuiderFollowUp(followUp.Details ?? EquipmentFaultHub.WireToken(followUp.Kind));
                current = followUp;
                continue;
            }
            if (outcome == GuiderRetryOutcome.Stopped) {
                return; // daemon shutdown, or the user took the runs or the guider over
            }
            guidingIsBack = outcome == GuiderRetryOutcome.Back;
            break;
        }
        var resumed = await ResumeRunsAsync(paused, key).ConfigureAwait(false);
        // The hub's Recovered already broadcast `recovered` and resolved the fault-log row.
        var (why, needsThePerson) = resumed == 0 ? await StillPausedAsync(paused).ConfigureAwait(false) : (null, false);
        if (resumed == 0 && why is null) {
            return; // the user (or safety) already settled the pause: nothing to announce
        }
        var guides = guidingIsBack && (guided || fault.Details is "star_lost" or "dec_runaway");
        var back = (fault.Details, guides) switch {
            ("equipment_disconnected", _) => "Guide camera back",
            ("star_lost", true) => "Guide star back",
            (_, true) => "Guiding restored",
            _ => "Guider back",
        };
        var doing = $"'{label}' is {(guides ? "guiding" : fault.Details == "equipment_disconnected" ? "sending guide frames" : "connected")} again";
        if (why is not null) {
            await NotifyFaultQuietlyAsync(fault.DeviceType, needsThePerson ? NotificationSeverity.Warning : NotificationSeverity.Info,
                needsThePerson ? $"{back}, sequence still paused" : back, $"{doing}. {why}").ConfigureAwait(false);
            return;
        }
        await NotifyFaultQuietlyAsync(fault.DeviceType, NotificationSeverity.Info, $"{back} — sequence resumed",
            $"{doing}; {resumed} paused sequence run(s) resumed.").ConfigureAwait(false);

        // #2406 — Ara does not start guiding again on the calibration that ran away: that waits for the person.
        void LeaveARunawayToThePerson(EquipmentFaultEvent guiderFault) {
            if (guiderFault.Details == "dec_runaway") {
                LeaveToThePersonQuietly(paused, alsoAdoptable: true);
            }
        }
    }

    // What the guider reported, in words. A lost guide camera says why, as far as the guider told until now (#1871).
    private string Reported(EquipmentFaultEvent fault, string label) => fault.Details == "equipment_disconnected"
        ? $"{CameraLostSentence(fault)} The guider is reconnecting it"
        : $"'{label}' reported {fault.Details}";

    private string CameraLostSentence(EquipmentFaultEvent fault) =>
        GuideCameraLoss.Sentence(_guiderEpisodes?.Invoke()?.GuideCameraLost(fault) ?? GuideCameraLoss.Unknown);

    // A guider fault with no run to pause or act on: record notify_only and tell the user. A guide camera that
    // comes back within the grace is only recorded: nothing was running, so there is nothing to tell. One that
    // stays gone gets a second episode, which pauses a run started meanwhile, or tells the user from here.
    // An announced drop also gets its "Guide camera back" (#1871), from OnRecovered or here.
    private async Task NotifyNoRunGuiderFaultAsync(EquipmentFaultEvent fault, FaultPlan plan, string label, string what,
            string advice, Task recovered, int disconnectsAtFault, bool cameraStayedGone) {
        if (!cameraStayedGone) {
            await PublishActionAsync(fault, "notify_only").ConfigureAwait(false);
        }
        var cameraDrop = fault.Details == "equipment_disconnected";
        if (cameraDrop && !cameraStayedGone) {
            lock (_gate) {
                if (!recovered.IsCompleted && !_disposed && !_cts.IsCancellationRequested) {
                    var back = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
                    _quietCameraDrops[fault] = back;
                    var waitKey = new object();
                    _episodes[waitKey] = Task.Run(() => WaitOutCameraDropAsync(waitKey, fault, back.Task, disconnectsAtFault), CancellationToken.None);
                }
            }
            return;
        }
        await NotifyFaultQuietlyAsync(fault.DeviceType, plan.GiveUpSeverity, what, $"{Reported(fault, label)}; {(plan.Skip ? "no target was being imaged" : "no sequence was running")}.{advice}").ConfigureAwait(false);
        if (!cameraDrop) {
            return;
        }
        // After the drop is posted, so "back" never lands first. The waiter is still registered here
        // (the episode's finally removes it), so a Recovered so far has completed `recovered`.
        bool backAlready;
        lock (_gate) {
            backAlready = recovered.IsCompleted;
            if (!backAlready) {
                _announcedCameraDrops.Add(fault);
            }
        }
        if (backAlready) {
            await NotifyGuideCameraBackAsync(fault).ConfigureAwait(false);
        }
    }

    // Ends when the camera is back, the user lets the guider go or the daemon stops; else starts the drop's second
    // episode after the grace, once no other guider episode is under way.
    private async Task WaitOutCameraDropAsync(object waitKey, EquipmentFaultEvent fault, Task back, int disconnectsAtFault) {
        try {
            var wait = GuideCameraDropGrace;
            do {
                await Task.WhenAny(back, Task.Delay(wait, _cts.Token)).ConfigureAwait(false);
                await HoldWhileGoingDownAsync().ConfigureAwait(false);
                wait = ReleasePollInterval;
            } while (!back.IsCompleted && !_cts.IsCancellationRequested
                && (_guiderEpisodes?.Invoke()?.UserDisconnects ?? 0) == disconnectsAtFault
                && !TryStartEpisode(fault, cameraStayedGone: true));
        } catch (OperationCanceledException) when (_cts.IsCancellationRequested) {
            // the daemon stops
        } finally {
            lock (_gate) {
                _quietCameraDrops.Remove(fault);
                _episodes.Remove(waitKey);
            }
        }
    }

    // §42.2 items 2+5 — a persistent-op-fault escalation is not a failed recovery: the device is
    // still connected, it just keeps failing its ops, so the terminal action runs immediately and
    // the record/notification say "escalated", not "did not recover after N attempts".
    private async Task ExecuteEscalationAsync(EquipmentFaultEvent fault, FaultPlan plan, string label) {
        await HoldWhileGoingDownAsync().ConfigureAwait(false);
        var terminal = plan.TerminalAction == FaultTerminalAction.AbortAndPark ? "abort_and_park" : "pause_sequence";
        var paused = 0;
        var aborted = 0;
        var parked = false;
        if (plan.TerminalAction == FaultTerminalAction.AbortAndPark) {
            aborted = await AbortActiveRunsAsync().ConfigureAwait(false);
            // Unlike the give-up park, the mount is still answering here (its faults are op
            // failures, not a disconnect) — but a mount that keeps failing slews may fail the
            // park too, so it stays best-effort and the outcome is reported honestly.
            parked = await ParkQuietlyAsync().ConfigureAwait(false);
        } else {
            var held = await PauseActiveRunsAsync().ConfigureAwait(false);
            LeaveToThePersonQuietly(held);
            paused = held.Count;
        }
        await PublishActionAsync(fault, "escalated", persistAs: $"escalated:{terminal}", extra: p => {
            p["terminal"] = terminal;
            p["threshold"] = OpFaultEscalator.DefaultThreshold;
            if (aborted > 0) {
                p["aborted_runs"] = aborted;
            }
            if (paused > 0) {
                p["paused_runs"] = paused;
            }
            if (plan.TerminalAction == FaultTerminalAction.AbortAndPark) {
                p["parked"] = parked;
            }
        }).ConfigureAwait(false);
        var outcome = plan.TerminalAction == FaultTerminalAction.AbortAndPark
            ? $"; {aborted} run(s) aborted, park {(parked ? "dispatched" : "failed")}"
            : $"; sequence paused ({paused} run(s))";
        await NotifyQuietlyAsync(plan.GiveUpSeverity, $"{fault.DeviceType}: persistent op faults",
            $"'{label}' has failed {OpFaultEscalator.DefaultThreshold} operations within "
            + $"{OpFaultEscalator.DefaultWindow.TotalMinutes:0} min (latest: {EquipmentFaultHub.WireToken(fault.Kind)}{Detail(fault)})"
            + $"{outcome}.").ConfigureAwait(false);
        LogEscalated(fault.DeviceType, terminal);
    }

    // Returns the runs left paused by the terminal action (empty for abort/none), so the §42.3
    // linger phase can resume exactly those on a late re-adoption.
    private async Task<IReadOnlyList<Guid>> ExecuteTerminalAsync(EquipmentFaultEvent fault, FaultPlan plan, string label,
            IReadOnlyList<Guid> pausedRuns, int? attempts = null) {
        await HoldWhileGoingDownAsync().ConfigureAwait(false);
        var terminal = plan.TerminalAction switch {
            FaultTerminalAction.PauseSequence => "pause_sequence",
            FaultTerminalAction.AbortAndPark => "abort_and_park",
            _ => "none",
        };
        IReadOnlyList<Guid> stillPaused = [];
        var pausedNow = 0;
        var aborted = 0;
        var parked = false;
        switch (plan.TerminalAction) {
            case FaultTerminalAction.PauseSequence:
                // Usually already paused up-front; this covers plans that skipped the
                // pause (policy "pause" with no retries) or a run started mid-episode.
                stillPaused = pausedRuns.Count > 0 ? pausedRuns : await PauseActiveRunsAsync().ConfigureAwait(false);
                pausedNow = stillPaused.Count;
                break;
            case FaultTerminalAction.AbortAndPark:
                aborted = await AbortActiveRunsAsync().ConfigureAwait(false);
                // Best-effort: a mount that never reconnected usually can't park either, but
                // trying costs nothing and covers driver-side drops where transport survives.
                parked = await ParkQuietlyAsync().ConfigureAwait(false);
                break;
            default:
                break;
        }
        // The stored action carries the terminal outcome inline (gave_up:abort_and_park)
        // — the DB row has no extras object like the WS payload does.
        await PublishActionAsync(fault, "gave_up", persistAs: $"gave_up:{terminal}", extra: p => {
            p["terminal"] = terminal;
            p["attempts"] = attempts ?? plan.RetrySchedule.Count;
            if (aborted > 0) {
                p["aborted_runs"] = aborted;
            }
            if (pausedNow > 0) {
                p["paused_runs"] = pausedNow;
            }
            if (plan.TerminalAction == FaultTerminalAction.AbortAndPark) {
                p["parked"] = parked;
            }
        }).ConfigureAwait(false);
        var outcome = plan.TerminalAction switch {
            FaultTerminalAction.PauseSequence when pausedNow > 0 => $"; sequence paused ({pausedNow} run(s))",
            _ => "",
        };
        await NotifyFaultQuietlyAsync(fault.DeviceType, plan.GiveUpSeverity, $"{fault.DeviceType} not recovered",
            $"'{label}' did not recover"
            + $"{(plan.RetrySchedule.Count > 0 ? $" after {plan.RetrySchedule.Count} attempts" : "")}{outcome}.")
            .ConfigureAwait(false);
        if (plan.TerminalAction == FaultTerminalAction.AbortAndPark) {
            // Its own notice: the device coming back does not bring the run back or park the mount.
            await NotifyQuietlyAsync(plan.GiveUpSeverity,
                (aborted > 0 ? "Sequence aborted, mount " : "Mount ") + (parked ? "sent to park" : "NOT parked"),
                $"'{label}' did not recover; {aborted} run(s) aborted, park {(parked ? "dispatched" : "failed")}.").ConfigureAwait(false);
        }
        LogGaveUp(fault.DeviceType, plan.RetrySchedule.Count, terminal);
        return stillPaused;
    }

    // #1307 — a Disconnected state during a DISCONNECT episode is the shape of a deliberate user (or
    // API) disconnect: the services only park a LOST device in Error, and only DisconnectAsync /
    // Forget write Disconnected. The device is no longer ours to chase: the episode ends here with
    // no further reconnect dispatch and no terminal park. Runs the up-front pause left paused stay
    // paused — the user chose to take the device away, so resuming would be wrong — and the
    // outcome is recorded and notified so the sequence state is not a mystery. Same convention
    // the linger has always used; the ladder and the terminal action now honour it too.
    // #1539 — a service with the lifecycle module records the user's disconnect, and that answer
    // comes first; the Disconnected state stays the signal for the services without it.
    // The guider passes its own answer ([userDisconnected], IGuiderEpisodeListener.UserDisconnects).
    private async Task<bool> ReleasedByUserAsync(EquipmentFaultEvent fault, string label, IReadOnlyList<Guid> pausedRuns,
            bool userDisconnected = false) {
        if (!userDisconnected && _reconnector?.GetDesiredConnection(fault.DeviceType) != DesiredConnection.DisconnectedByUser) {
            var state = await GetConnectionStateQuietlyAsync(fault.DeviceType).ConfigureAwait(false);
            if (state != EquipmentConnectionState.Disconnected) {
                return false;
            }
        }
        await PublishActionAsync(fault, "released", persistAs: "released:user_disconnect", extra: p => {
            p["paused_runs"] = pausedRuns.Count;
        }).ConfigureAwait(false);
        await NotifyFaultQuietlyAsync(fault.DeviceType, ReleasedSeverity(pausedRuns), $"{fault.DeviceType} released",
            $"'{label}' was disconnected by hand while recovery was running; recovery stopped"
            + $"{(pausedRuns.Count > 0 ? $", {pausedRuns.Count} paused sequence run(s) left paused" : "")}.")
            .ConfigureAwait(false);
        LogReleasedByUser(fault.DeviceType);
        return true;
    }

    // §42.3 — the post-give-up linger: poll the device type's state at LingerInterval for up to
    // LingerMaxAttempts (~an hour at the defaults). While the service reports Error the remembered
    // device is re-dispatched through the same TryReconnectAsync the ladder uses; the moment the
    // type reads Connected — whether the linger's own dispatch landed or the user re-seated a
    // cable and the daemon auto-connected — and, for a device on the lifecycle module, has had a
    // clean read since that connect (#1246: a latched bridge answers Connected while every read
    // fails, and gets the re-dispatch instead) — the device is re-adopted: runs the terminal pause left
    // paused are resumed, and the recovery is published + notified. A Disconnected state stops the
    // linger silently: that is the shape of a DELIBERATE user disconnect (the services only park
    // in Error on a lost device), and the daemon must not fight the user for the device.
    private async Task LingerForReadoptionAsync(object key, EquipmentFaultEvent fault, string label,
            IReadOnlyList<Guid> pausedRuns) {
        for (var attempt = 1; attempt <= LingerMaxAttempts; attempt++) {
            await DelayAsync(LingerInterval).ConfigureAwait(false);
            if (_cts.IsCancellationRequested) {
                return;
            }
            var state = await GetConnectionStateQuietlyAsync(fault.DeviceType).ConfigureAwait(false);
            switch (state) {
                case EquipmentConnectionState.Connected when !IsCleanlyConnected(fault.DeviceType):
                    // #1246 — Connected with no clean read since the connect (a latched bridge, failing
                    // reads): not back. Re-dispatch like the Error branch; the lifecycle's recovery
                    // dispatch sends the disconnect/connect pair (DeviceLifecycle.Dispatch).
                    if (!await TryReconnectAsync(fault.DeviceType).ConfigureAwait(false)) {
                        continue;
                    }
                    break;
                case EquipmentConnectionState.Connected:
                    break; // re-adopted (by us or by the user) — fall through to the celebration
                case EquipmentConnectionState.Connecting:
                    continue; // someone's connect is in flight — just wait for the verdict
                case EquipmentConnectionState.Error:
                    if (!await TryReconnectAsync(fault.DeviceType).ConfigureAwait(false)) {
                        continue;
                    }
                    break; // the linger's own dispatch landed
                default:
                    // Disconnected (a deliberate user disconnect) or null (nothing remembered /
                    // no service) — the device is no longer ours to chase.
                    LogLingerStopped(fault.DeviceType, state);
                    return;
            }
            var resumed = pausedRuns.Count > 0 ? await ResumeRunsAsync(pausedRuns, key).ConfigureAwait(false) : 0;
            var n = attempt;
            await PublishActionAsync(fault, "readopted", extra: p => {
                p["linger_attempts"] = n;
                p["resumed_runs"] = resumed;
            }).ConfigureAwait(false);
            await NotifyBackQuietlyAsync(fault.DeviceType, $"{fault.DeviceType} re-adopted",
                $"'{label}' came back after the recovery ladder had given up and was reconnected", pausedRuns, resumed).ConfigureAwait(false);
            LogReadopted(fault.DeviceType, attempt);
            return;
        }
        LogLingerExhausted(fault.DeviceType, LingerMaxAttempts);
    }

    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "Best-effort linger poll: a state read fault counts as 'still gone' and the linger moves on; it must never abort the episode. CA1031's log-and-recover boundary applies.")]
    private async Task<EquipmentConnectionState?> GetConnectionStateQuietlyAsync(DeviceType type) {
        if (_reconnector is null) {
            return null;
        }
        try {
            return await _reconnector.GetConnectionStateAsync(type, _cts.Token).ConfigureAwait(false);
        } catch (OperationCanceledException) {
            throw;
        } catch (Exception ex) {
            LogAttemptFailed("linger_state_poll", type, ex);
            return EquipmentConnectionState.Error;
        }
    }

    // ─── recovery attempts ───

    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "Best-effort recovery attempt: any reconnect/poll fault counts as a failed attempt and the ladder moves on; it must never abort the episode. CA1031's log-and-recover boundary applies.")]
    private async Task<bool> TryReconnectAsync(DeviceType type) {
        if (_reconnector is null) {
            return false;
        }
        try {
            // #1539 — RecoverAsync, not ReconnectAsync: a device the user disconnected is refused in
            // the same step as the dispatch, so a disconnect after the release check is not undone.
            var outcome = await _reconnector.RecoverAsync(type, _cts.Token).ConfigureAwait(false);
            if (outcome.Dispatched == 0) {
                return false; // nothing remembered, the user let it go, or every dispatch failed on the spot
            }
            // The dispatch connects in the background — poll the service state to a verdict.
            var sw = Stopwatch.StartNew();
            TimeSpan? landedAt = null; // when the state first left Connecting
            while (true) {
                var state = await _reconnector.GetConnectionStateAsync(type, _cts.Token).ConfigureAwait(false);
                // #1246 — Connected is not recovered: a bridge still latched after the reconnect answers
                // Connected while every read fails. Wait for one clean tick, or let the confirm window run
                // out and walk the next rung.
                if (state == EquipmentConnectionState.Connected && IsCleanlyConnected(type)) {
                    return true;
                }
                if (state == EquipmentConnectionState.Error) {
                    return false; // the background connect already failed — next rung
                }
                if (state == EquipmentConnectionState.Connecting) {
                    if (sw.Elapsed >= ConnectInFlightTimeout) {
                        return false;
                    }
                } else {
                    // The confirm window (e.g. the mount's clean tick) starts when the connect
                    // lands; timed from the dispatch, a slow connect would leave it already spent.
                    landedAt ??= sw.Elapsed;
                    if (sw.Elapsed - landedAt >= ConnectConfirmTimeout) {
                        return false;
                    }
                }
                await Task.Delay(ConnectPollInterval, _cts.Token).ConfigureAwait(false);
            }
        } catch (OperationCanceledException) {
            throw; // unwind the episode on shutdown
        } catch (Exception ex) {
            LogAttemptFailed("reconnect", type, ex);
            return false;
        }
    }

    // #1246 — Connected is not "recovered": a bridge can answer Connected while every read fails after a
    // latch. The device's lifecycle says whether a clean read followed the connect (ADR 0011 rule 2); a
    // guider (PHD2, not on the module) answers true (EquipmentReconnector.IsCleanlyConnected).
    private bool IsCleanlyConnected(DeviceType type) => _reconnector?.IsCleanlyConnected(type) ?? true;

    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "Best-effort recovery attempt: a SetTracking/read fault counts as a failed attempt; it must never abort the episode. CA1031's log-and-recover boundary applies.")]
    // Returns whether tracking is back, and the command count right after Ara's own write (null when no write
    // was sent): a count that moves past it afterwards is the user's command.
    private async Task<(bool Back, long? OwnGeneration)> TryReenableTrackingAsync() {
        if (_telescope is null) {
            return (false, null);
        }
        long? own = null;
        try {
            // 2026-12-04 review — the write notes exactly one command, so Ara's own generation is the one before
            // it plus 1: a user command that lands right after the write is never taken for Ara's.
            var before = _telescope.TrackingCommandGeneration;
            await _telescope.SetTrackingAsync(true, _cts.Token).ConfigureAwait(false);
            own = before + 1;
            // 2026-12-03 — not the read right after the write: the bridge echoes the value it was just given for
            // 2 s. Tracking is back only once fresh reads after the write's grace window say so.
            var sw = Stopwatch.StartNew();
            while (_telescope.TrackingConfirmedTicks < TrackingConfirmTicks) {
                if (sw.Elapsed >= TrackingConfirmTimeout || _telescope.TrackingCommandGeneration != own) {
                    return (false, own); // timed out, or the user commanded the mount meanwhile
                }
                await Task.Delay(ConnectPollInterval, _cts.Token).ConfigureAwait(false);
            }
            return (true, own);
        } catch (OperationCanceledException) {
            throw;
        } catch (Exception ex) {
            LogAttemptFailed("reenable_tracking", DeviceType.Telescope, ex);
            return (false, own ?? TrackingCommandGenerationQuietly());
        }
    }

    private async Task DelayAsync(TimeSpan delay) {
        var shaped = DelayShaper(delay);
        if (shaped > TimeSpan.Zero) {
            await Task.Delay(shaped, _cts.Token).ConfigureAwait(false);
        }
        await HoldWhileGoingDownAsync().ConfigureAwait(false);
    }

    // An episode already under way when the host starts to go down: no further rung and, above all, no park or
    // abort. It goes on where it was when the shutdown is called off.
    private Task HoldWhileGoingDownAsync() => _goingDown?.WaitWhileGoingDownAsync(_cts.Token) ?? Task.CompletedTask;

    // ─── terminal rungs (SafetyReactionService's best-effort pattern) ───

    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "Best-effort rung: a sequencer fault must not stop the remaining reaction steps. CA1031's log-and-recover boundary applies.")]
    private async Task<IReadOnlyList<Guid>> PauseActiveRunsAsync(bool adoptable = false, bool interruptFrames = false) {
        var sequencer = _sequencerResolver?.Invoke();
        if (sequencer is null) {
            return [];
        }
        try {
            // An adoptable pause lets the safety engine take the runs over (a parked guider sends no
            // guide step to resume on), and stops the light in progress. #2169 — a guided link loss stops
            // the light too, without handing the pause to anyone.
            if (adoptable) {
                return await sequencer.PauseActiveRunsAsync(adoptable: true, CancellationToken.None).ConfigureAwait(false);
            }
            return (interruptFrames
                ? await sequencer.PauseActiveRunsAsync(adoptable: false, interruptFrames: true, CancellationToken.None).ConfigureAwait(false)
                : await sequencer.PauseActiveRunsAsync(CancellationToken.None).ConfigureAwait(false)) ?? [];
        } catch (Exception ex) {
            LogRungFailed("pause", ex);
            return [];
        }
    }

    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "Best-effort rung: a sequencer fault must not stop the remaining reaction steps. CA1031's log-and-recover boundary applies.")]
    private async Task<int> ResumeRunsQuietlyAsync(IReadOnlyList<Guid> ids) {
        var sequencer = _sequencerResolver?.Invoke();
        if (sequencer is null) {
            return 0;
        }
        try {
            return await sequencer.ResumeRunsAsync(ids.ToArray(), CancellationToken.None).ConfigureAwait(false);
        } catch (Exception ex) {
            LogRungFailed("resume", ex);
            return 0;
        }
    }

    // TheSky (#2368): guiding is not started again, because the runs wait for the person anyway.
    private enum GuiderRetryOutcome { Back, Stopped, TheSky }

    private sealed class GuiderRetry {
        public int Waits;   // waits so far this episode: picks the next backoff step
        public bool Told;   // the one "still trying" notice was sent
    }

    // #2169 — Joey's rule: Ara recovers on its own and never gives up after one try. Tries to bring guiding
    // back until it works, the user takes the runs or the guider over, the daemon stops, or the guider is lost
    // again (the caller picks up that follow-up). The runs stay paused throughout; the user hears it once.
    private async Task<GuiderRetryOutcome> RetryUntilBackAsync(EquipmentFaultEvent fault, string label, IReadOnlyList<Guid> paused,
            Task lostAgain, int disconnectsAtFault, GuiderRetry retry) {
        var wait = false;
        while (true) {
            if (wait) {
                var backoff = GuiderRetryBackoff;
                var delay = backoff.Count == 0 ? TimeSpan.Zero : backoff[Math.Min(retry.Waits, backoff.Count - 1)];
                retry.Waits++;
                var deadline = DateTime.UtcNow + delay;
                while (!lostAgain.IsCompleted) {
                    var left = deadline - DateTime.UtcNow;
                    if (left <= TimeSpan.Zero) {
                        break;
                    }
                    await Task.WhenAny(lostAgain, Task.Delay(left < ReleasePollInterval ? left : ReleasePollInterval, _cts.Token))
                        .ConfigureAwait(false);
                    if (_cts.IsCancellationRequested) {
                        return GuiderRetryOutcome.Stopped;
                    }
                    if (await UserTookOverAsync(fault, label, paused, disconnectsAtFault).ConfigureAwait(false)) {
                        return GuiderRetryOutcome.Stopped;
                    }
                }
            }
            wait = true;
            if (lostAgain.IsCompleted) {
                return GuiderRetryOutcome.Stopped; // the caller takes the follow-up
            }
            if (_cts.IsCancellationRequested || await UserTookOverAsync(fault, label, paused, disconnectsAtFault).ConfigureAwait(false)) {
                return GuiderRetryOutcome.Stopped;
            }
            if (WaitsForTheSky(paused) == SkyHold.WaitsForThePerson) {
                return GuiderRetryOutcome.TheSky;
            }
            var back = await RestoreGuidingQuietlyAsync(paused, lostAgain).ConfigureAwait(false);
            if (lostAgain.IsCompleted || _cts.IsCancellationRequested) {
                return GuiderRetryOutcome.Stopped;
            }
            if (back) {
                return GuiderRetryOutcome.Back;
            }
            await TellStillTryingAsync(retry, label, paused, guided: true, camera: false).ConfigureAwait(false);
        }
    }

    // The one "still trying" notice of an episode, sent only while the runs are still the daemon's. [camera] =
    // an unguided run waits for its guide camera; [guided] = a guiding start failed (else no guide frames yet).
    private async Task TellStillTryingAsync(GuiderRetry retry, string label, IReadOnlyList<Guid> paused, bool guided, bool camera,
            string why = "") {
        if (retry.Told || !await AnyStillDaemonPausedAsync(paused).ConfigureAwait(false)) {
            return;
        }
        retry.Told = true;
        var title = camera ? "Guide camera not back yet — still trying, sequence stays paused"
            : "Guiding not back yet — still trying, sequence stays paused";
        var resumes = WaitsForTheSky(paused) == SkyHold.WaitsForThePerson ? $"Ara keeps checking. {SkyText}"
            : $"Ara keeps checking and resumes them once the guide camera is back{AndForTheSky(paused)}. You can also Resume them yourself.";
        await NotifyFaultQuietlyAsync(DeviceType.Guider, NotificationSeverity.Warning, title, why + (camera
            ? $"'{label}' sends no guide frames yet, so {paused.Count} run(s) stay paused. "
              + resumes
            : $"'{label}' did not {(guided ? "restart guiding and settle" : "send guide frames")} yet, so {paused.Count} run(s) stay paused "
              + "and no unguided frame is taken. Ara keeps trying and resumes them once guiding is back. You can also Resume them yourself."))
            .ConfigureAwait(false);
    }

    // The user disconnected the guider, or resumed, paused or stopped the runs: the retries stop.
    private async Task<bool> UserTookOverAsync(EquipmentFaultEvent fault, string label, IReadOnlyList<Guid> paused, int disconnectsAtFault) {
        var userDisconnected = (_guiderEpisodes?.Invoke()?.UserDisconnects ?? 0) != disconnectsAtFault;
        if (await ReleasedByUserAsync(fault, label, paused, userDisconnected).ConfigureAwait(false)) {
            return true;
        }
        return !await AnyStillDaemonPausedAsync(paused).ConfigureAwait(false);
    }

    // #2169 — the guider brings guiding back before its runs resume (IGuiderEpisodeListener.RestoreGuidingAsync).
    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "Best-effort rung: a guider fault while restarting guiding leaves the runs paused, the safe outcome. CA1031's log-and-recover boundary applies.")]
    private async Task<bool> RestoreGuidingQuietlyAsync(IReadOnlyList<Guid> paused, Task? lostAgain) {
        var listener = _guiderEpisodes?.Invoke();
        if (listener is null) {
            return true;
        }
        using var ct = CancellationTokenSource.CreateLinkedTokenSource(_cts.Token);
        try {
            var restore = listener.RestoreGuidingAsync(paused, ct.Token);
            if (lostAgain is not null && await Task.WhenAny(restore, lostAgain).ConfigureAwait(false) == lostAgain) {
                await ct.CancelAsync().ConfigureAwait(false); // the guider was lost again: stop waiting on this restore
            }
            return await restore.ConfigureAwait(false);
        } catch (OperationCanceledException) when (ct.IsCancellationRequested) {
            return false; // daemon shutdown, or the guider was lost again (the episode's follow-up)
        } catch (Exception ex) {
            LogRungFailed("restore_guiding", ex);
            return false;
        }
    }

    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "Best-effort read: a sequencer fault counts as still paused, so the user hears why. CA1031's log-and-recover boundary applies.")]
    private async Task<bool> AnyStillDaemonPausedAsync(IReadOnlyList<Guid> ids) {
        var sequencer = _sequencerResolver?.Invoke();
        if (sequencer is null) {
            return false;
        }
        try {
            return (await sequencer.DaemonPausedRunsAsync(ids.ToArray(), CancellationToken.None).ConfigureAwait(false)).Count > 0;
        } catch (Exception ex) {
            LogRungFailed("custody", ex);
            return true;
        }
    }

    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "Best-effort rung: a sequencer fault must not stop the remaining reaction steps. CA1031's log-and-recover boundary applies.")]
    private async Task<int> SkipActiveRunsAsync() {
        var sequencer = _sequencerResolver?.Invoke();
        if (sequencer is null) {
            return 0;
        }
        try {
            return await sequencer.SkipActiveRunsAsync(CancellationToken.None).ConfigureAwait(false);
        } catch (Exception ex) {
            LogRungFailed("skip", ex);
            return 0;
        }
    }

    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "Best-effort rung: a sequencer fault must not stop the remaining reaction steps. CA1031's log-and-recover boundary applies.")]
    private async Task<int> AbortActiveRunsAsync() {
        var sequencer = _sequencerResolver?.Invoke();
        if (sequencer is null) {
            return 0;
        }
        try {
            return await sequencer.AbortActiveRunsAsync(CancellationToken.None).ConfigureAwait(false);
        } catch (Exception ex) {
            LogRungFailed("abort", ex);
            return 0;
        }
    }

    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "Best-effort rung: the give-up park frequently fails (the mount is the lost device); the failure is logged and reported in the WS payload, never thrown. CA1031's log-and-recover boundary applies.")]
    private async Task<bool> ParkQuietlyAsync() {
        if (_telescope is null) {
            return false;
        }
        await HoldWhileGoingDownAsync().ConfigureAwait(false); // the abort before it can take a while
        try {
            // #2066, #2142 — a routine that holds the mount (a polar alignment turning the RA motor, a Center) and the Polar
            // Aligner are stopped before the park: a re-slew, or the stop a turn sends when it ends, would otherwise land on it.
            await StopMountHoldersQuietlyAsync().ConfigureAwait(false);
            await _telescope.ParkAsync(new ParkRequestDto("equipment.fault"), null, CancellationToken.None)
                .ConfigureAwait(false);
            return true;
        } catch (RefusalException refusal) when (refusal.Cause == RefusalCatalog.MountPositionUnverified) {
            // #2070 — a park from a false zero drives the tube to the wrong place: the mount stops instead.
            await StopTrackingInsteadOfParkAsync(refusal).ConfigureAwait(false);
            return false;
        } catch (Exception ex) {
            LogRungFailed("park", ex);
            return false;
        }
    }

    /// <summary>#2066 — the park's first step (<see cref="ReactionMountStops.StopMountHoldersBeforeParkAsync"/>, shared with the
    /// other reaction's park so the two stay in step), each step bounded by <see cref="StopRoutinesBeforeParkTimeout"/>.</summary>
    private Task StopMountHoldersQuietlyAsync() =>
        ReactionMountStops.StopMountHoldersBeforeParkAsync(_occupancy, _polarAligner, MountStopReasons.FaultPark,
            StopRoutinesBeforeParkTimeout, LogRungFailed);

    // #2070 — the park was refused because the mount's position is unverified: stop its motion and its
    // tracking (best effort) and say so loudly, since the run ended with the mount unparked. The abort
    // also ends any axis lease (a pad move): the refused park no longer cancels them itself.
    private async Task StopTrackingInsteadOfParkAsync(RefusalException refusal) {
        // #2107 — counted under its own reason: a polar alignment this stop ends names this reaction, not Stop Mount.
        var (motionStopped, stopped) = await ReactionMountStops.StopMotionAndTrackingAsync(_telescope, MountStopReasons.FaultReaction, LogRungFailed)
            .ConfigureAwait(false);
        LogParkRefusedUnverified(stopped);
        // Not tied to the fault: no later word about the device ("not recovered") may take this one's place.
        await NotifyQuietlyAsync(NotificationSeverity.Critical, "Mount NOT parked (position unverified)",
            "An equipment fault asked for a park, but the mount was not parked: its position is unverified (it may have lost power), so a park could drive it to the wrong place. "
            + (motionStopped ? "Its motion was stopped. " : "Stopping its motion FAILED. ")
            + (stopped ? "Tracking was stopped instead. " : "Stopping tracking FAILED too. ")
            + "Check the rig. " + refusal.Message).ConfigureAwait(false);
    }

    // ─── plumbing ───

    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "Best-effort profile read: a store fault falls back to the default policy rather than skipping the reaction. CA1031's log-and-recover boundary applies.")]
    private SafetyPoliciesDto? ReadPolicies() {
        try {
            return _profiles?.GetSafetyPolicies();
        } catch (Exception ex) {
            LogRungFailed("read_policy", ex);
            return null;
        }
    }

    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "WS publish is best-effort; a broadcaster fault must never abort the reaction. CA1031's log-and-recover boundary applies.")]
    private async Task PublishActionAsync(EquipmentFaultEvent fault, string action, Action<JsonObject>? extra = null,
            string? persistAs = null) {
        // §42.5 — every reaction outcome is stamped onto the fault's history row
        // (last write wins across the episode); 'recovered' and 'released:*' also resolve it.
        await RecordActionQuietlyAsync(fault, persistAs ?? action).ConfigureAwait(false);
        if (_ws is null) {
            return;
        }
        try {
            var payload = new JsonObject {
                ["device_type"] = fault.DeviceType.ToString().ToLowerInvariant(),
                ["device_id"] = fault.DeviceId,
                ["device_name"] = fault.DeviceName,
                ["kind"] = EquipmentFaultHub.WireToken(fault.Kind),
                ["action"] = action,
            };
            extra?.Invoke(payload);
            // ToJsonString()+Parse (not JsonSerializer.SerializeToElement) is the AOT-safe
            // JsonElement construction — matches EquipmentFaultHub/SafetyReactionService.
            using var doc = JsonDocument.Parse(payload.ToJsonString());
            await _ws.PublishAsync(WsEventCatalog.EquipmentFaultActionTaken, doc.RootElement.Clone(), CancellationToken.None)
                .ConfigureAwait(false);
        } catch (Exception ex) {
            LogRungFailed("ws_publish", ex);
        }
    }

    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "§42.5 fault-log persistence is best-effort; a store fault must never abort the reaction. CA1031's log-and-recover boundary applies.")]
    private async Task RecordActionQuietlyAsync(EquipmentFaultEvent fault, string action) {
        if (_faultLog is null) {
            return;
        }
        try {
            // 'recovered' resolves the row; so does a #1307 release — the user took the device back,
            // nothing is pending, and the §42.5 reconnect hook must not later report it as an
            // unresolved disconnect it "fixed".
            var resolvedUtc = action == "recovered" || action.StartsWith("released", StringComparison.Ordinal)
                ? DateTimeOffset.UtcNow : (DateTimeOffset?)null;
            await _faultLog.RecordActionAsync(fault, action, resolvedUtc, CancellationToken.None).ConfigureAwait(false);
        } catch (Exception ex) {
            LogRungFailed("fault_log", ex);
        }
    }

    // The device is back, and so are its runs: info, which takes the fault's earlier warning back. A run that did
    // not resume keeps a warning up.
    private async Task NotifyBackQuietlyAsync(DeviceType device, string title, string message, IReadOnlyList<Guid> pausedRuns, int resumed) {
        var (why, needsThePerson) = resumed < pausedRuns.Count ? await StillPausedAsync(pausedRuns).ConfigureAwait(false) : (null, false);
        if (why is not null && !needsThePerson) {
            await NotifyFaultQuietlyAsync(device, NotificationSeverity.Info, title, $"{message}. {why}").ConfigureAwait(false);
            return;
        }
        await NotifyFaultQuietlyAsync(device, needsThePerson ? NotificationSeverity.Warning : NotificationSeverity.Info,
            needsThePerson ? $"{title}, sequence still paused" : title,
            $"{message}{(resumed > 0 ? $"; {resumed} paused sequence run(s) resumed" : "")}."
            + (why is not null ? $" {why}" : "")).ConfigureAwait(false);
    }

    // A run left paused waits for the user, so the notice stays up.
    private static NotificationSeverity ReleasedSeverity(IReadOnlyList<Guid> pausedRuns) =>
        pausedRuns.Count > 0 ? NotificationSeverity.Warning : NotificationSeverity.Info;

    // Each word about a device's fault names that device, so the newest one takes the place of those before it. What
    // a fault cost the night (a run aborted or skipped, no park) goes out through NotifyQuietlyAsync, untied: it
    // stands until the user closes it.
    private Task NotifyFaultQuietlyAsync(DeviceType device, NotificationSeverity severity, string title, string message) =>
        NotifyQuietlyAsync(severity, title, message, NotificationConditions.Fault(device));

    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "Notification store faults must never mask the reaction itself. CA1031's log-and-recover boundary applies.")]
    private async Task NotifyQuietlyAsync(NotificationSeverity severity, string title, string message, string? condition = null) {
        if (_notifications is null) {
            return;
        }
        try {
            await _notifications.CreateAsync(new NotificationDto(
                Id: Guid.NewGuid(),
                PostedUtc: DateTimeOffset.UtcNow,
                Severity: severity,
                Category: NotificationCategory.Equipment,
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

    private static string Detail(EquipmentFaultEvent fault) =>
        string.IsNullOrWhiteSpace(fault.Details) ? "" : $" ({fault.Details})";

    public void Dispose() {
        lock (_gate) {
            if (_disposed) {
                return;
            }
            _disposed = true;
        }
        _cts.Cancel();
        _cts.Dispose();
        _pauseTurn.Dispose();
    }

    [LoggerMessage(Level = LogLevel.Information, Message = "Fault reaction: {DeviceType} {Kind} on '{Device}' — plan has {Attempts} recovery attempt(s), terminal {Terminal} (§42.3)")]
    private partial void LogEpisodeStarted(DeviceType deviceType, EquipmentFaultKind kind, string device, int attempts, FaultTerminalAction terminal);

    [LoggerMessage(Level = LogLevel.Debug, Message = "Fault reaction: episode already active for {DeviceType} — {Kind} folded into it")]
    private partial void LogEpisodeAlreadyActive(DeviceType deviceType, EquipmentFaultKind kind);

    [LoggerMessage(Level = LogLevel.Information, Message = "Fault reaction: {DeviceType} recovered on attempt {Attempt} (§42.3)")]
    private partial void LogRecovered(DeviceType deviceType, int attempt);

    [LoggerMessage(Level = LogLevel.Warning, Message = "Fault reaction: {DeviceType} not recovered after {Attempts} attempt(s) — terminal action '{Terminal}' executed (§42.3)")]
    private partial void LogGaveUp(DeviceType deviceType, int attempts, string terminal);

    [LoggerMessage(Level = LogLevel.Warning, Message = "Fault reaction: persistent op faults on {DeviceType} — escalated to '{Terminal}' (§42.2)")]
    private partial void LogEscalated(DeviceType deviceType, string terminal);

    [LoggerMessage(Level = LogLevel.Information, Message = "Fault reaction: {DeviceType} re-adopted on linger attempt {Attempt} (§42.3)")]
    private partial void LogReadopted(DeviceType deviceType, int attempt);

    [LoggerMessage(Level = LogLevel.Information, Message = "Fault reaction: {DeviceType} was disconnected by the user during recovery — episode released, no reconnect or park (#1307)")]
    private partial void LogReleasedByUser(DeviceType deviceType);

    [LoggerMessage(Level = LogLevel.Information, Message = "Fault reaction: linger for {DeviceType} stopped — state {State} means the device is no longer ours to chase (§42.3)")]
    private partial void LogLingerStopped(DeviceType deviceType, EquipmentConnectionState? state);

    [LoggerMessage(Level = LogLevel.Information, Message = "Fault reaction: linger for {DeviceType} exhausted after {Attempts} attempts — a manual reconnect will still be resolved by the §42.5 reconnect hook")]
    private partial void LogLingerExhausted(DeviceType deviceType, int attempts);

    [LoggerMessage(Level = LogLevel.Warning, Message = "Fault reaction: {Stage} attempt for {DeviceType} failed; the ladder moves on")]
    private partial void LogAttemptFailed(string stage, DeviceType deviceType, Exception ex);

    [LoggerMessage(Level = LogLevel.Warning, Message = "Fault reaction: best-effort rung '{Rung}' failed; remaining steps still run")]
    private partial void LogRungFailed(string rung, Exception ex);

    [LoggerMessage(Level = LogLevel.Error, Message = "Fault reaction park refused: the mount's position is unverified (#2070); tracking stopped instead: {Stopped}")]
    private partial void LogParkRefusedUnverified(bool stopped);

    [LoggerMessage(Level = LogLevel.Error, Message = "Fault reaction: episode for {DeviceType} failed unexpectedly")]
    private partial void LogEpisodeFailed(DeviceType deviceType, Exception ex);

    [LoggerMessage(Level = LogLevel.Warning, Message = "Fault reaction: the mount stopped tracking (hour angle {HourAngleHours} h); {Held} run(s) held for the user, tracking left off")]
    private partial void LogTrackingStopHeld(int held, double? hourAngleHours);

    [LoggerMessage(Level = LogLevel.Information, Message = "Fault reaction: the user took the mount over while tracking was being turned back on; recovery stopped")]
    private partial void LogTrackingReleasedByUser();

    [LoggerMessage(Level = LogLevel.Warning, Message = "Fault reaction: the guider was lost again ({Details}) before its paused runs resumed; they stay paused until it is back")]
    private partial void LogGuiderFollowUp(string details);
}