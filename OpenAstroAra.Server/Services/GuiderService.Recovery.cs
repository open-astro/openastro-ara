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
using OpenAstroAra.Server.Contracts;
using System;
using System.Diagnostics.CodeAnalysis;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Server.Services;

/// <summary>
/// §63.3 guider-d — crash-recovery glue. When the live guider link drops unexpectedly (the daemon
/// crashed), kick off <see cref="GuiderRecoveryCoordinator"/> on a background task. Single-flight
/// (one recovery at a time) and cancellable: a new connect/disconnect or <see cref="Dispose"/>
/// cancels an in-flight pass via <see cref="CancelRecoveryLocked"/> so it can't emit a stale
/// "recovered"/"failed" notification for a crash the user already handled. User-initiated disconnects
/// never re-enter <c>OnConnectionLost</c> — <c>DisposeGuiderLocked</c> unsubscribes it first, so only
/// genuine socket deaths start a recovery.
/// </summary>
public sealed partial class GuiderService {

    private readonly GuiderRecoveryCoordinator _recovery;
    // The in-flight recovery pass's CTS, or null when idle. All access is under _gate.
    private CancellationTokenSource? _recoveryPassCts;
    private bool _recovering; // true while a pass is running; guarded by _gate (single-flight)
    // The most recent pass's task (#1123): the sequencer mediator's Connect() awaits it rather than
    // starting a second pass. Only meaningful while _recovering; guarded by _gate.
    private Task _recoveryPassTask = Task.CompletedTask;
    // #1185: the connection of a drop that came while a pass was running, or null. The running pass takes the
    // drops it still sees (it tries again); one that comes after its last look starts the next pass when this
    // one ends. All access is under _gate.
    private RecoveryTarget? _droppedDuringPass;

    // The post of "Guider (recovered but) not reconnected" while that notice stands. Guarded by _gate.
    private Task? _notReconnectedNotice;

    // The post of "Guider connection lost" for a guider on another machine, while that notice stands. Guarded by _gate.
    private Task? _remoteLostNotice;

    // The guider is connected: a notice that it is lost, not reconnected, or did not recover, is over. The newer notice on
    // the same condition takes its place in the app. An attempt that outlived the retry window comes here, and so does a
    // connect by hand, also one that ends a running recovery.
    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "A notice whose post failed or was cancelled needs no taking back; the connect itself went well and must not end in Error over it.")]
    private async Task TakeLinkFailureBackAsync() {
        Task? standing;
        lock (_gate) {
            (standing, _notReconnectedNotice) = (_notReconnectedNotice, null);
            // A recovery that goes on takes its own notice back when its attempt connects.
            if (_recoveryPassCts is not { IsCancellationRequested: false }) {
                standing ??= _remoteLostNotice;
                _remoteLostNotice = null;
            }
        }
        if ((standing ?? _recovery.TakeStandingNotice()) is not { } notice) {
            return;
        }
        _ = _recovery.TakeStandingNotice();
        try {
            await notice.ConfigureAwait(false); // never before the notice it takes back
        } catch (Exception) {
            // not posted, or cancelled by this connect after it was
        }
        lock (_gate) {
            if (_state != EquipmentConnectionState.Connected) {
                return; // lost again meanwhile: that loss has its own notice
            }
        }
        await NotifyQuietlyAsync(NotificationSeverity.Info, "Guider connected again", "Ara is connected to the guider again.",
            NotificationConditions.GuiderLink).ConfigureAwait(false);
    }

    // Begin a recovery pass for an unexpected drop. Called from OnConnectionLost while holding _gate;
    // the work runs off-thread so we never block the lock or the listener.
    private void BeginRecoveryLocked() {
        if (_recovering) {
            _droppedDuringPass = CaptureRecoveryTargetLocked();
        } else {
            StartRecoveryPassLocked(CaptureRecoveryTargetLocked());
        }
    }

    private void StartRecoveryPassLocked(RecoveryTarget target) {
        if (_disposed) {
            return;
        }
        _recovering = true;
        _recoveryPassCts = new CancellationTokenSource();
        var token = _recoveryPassCts.Token;
        // Assigned under _gate before the pass's finally can take the gate, so a reader that sees
        // _recovering == true always gets this pass's task.
        _recoveryPassTask = Task.Run(() => RunRecoveryAsync(target, token), CancellationToken.None);
    }

    // The active profile's guider target + identity, read under _gate at the drop.
    // #1192: this pins the pass to the connection that dropped. A profile switch during the pass
    // (POST /profiles/{id}/select swaps the live store without touching the guider) must not
    // turn "recover profile A's guider" into a connect to profile B's.
    private RecoveryTarget CaptureRecoveryTargetLocked() {
        var settings = _profileService.ActiveProfile.GuiderSettings;
        return new RecoveryTarget(settings.PHD2ServerHost ?? string.Empty, settings.PHD2ServerPort, _activeProfileIdResolver?.Invoke());
    }

    // Null while the pass's target is still the active profile's guider; else the reason to stop.
    private string? RecoveryAbandonReasonLocked(RecoveryTarget target) {
        var settings = _profileService.ActiveProfile.GuiderSettings;
        return RecoveryAbandonReason(target, settings.PHD2ServerHost ?? string.Empty, settings.PHD2ServerPort, _activeProfileIdResolver?.Invoke());
    }

    /// <summary>#1192 — the connection a recovery pass is recovering: the host:port that dropped and
    /// the ARA profile that was active when it dropped (null without a profile repository — benches).
    /// Captured at link-down, compared before every reconnect attempt. <see cref="IsLocal"/> is the
    /// #1192 host-locality verdict for <see cref="Host"/>, resolved once per pass (#1234) so the
    /// reconnect attempts inside the pass neither re-enumerate the interfaces nor re-resolve DNS;
    /// null until the pass has decided.</summary>
    internal sealed record RecoveryTarget(string Host, int Port, Guid? ProfileId, bool? IsLocal = null);

    /// <summary>Why a recovery pass must be abandoned, or null while its target is still current:
    /// the active profile's guider target no longer matches the connection that dropped. A profile
    /// switch alone is not a reason (#1234): two profiles that both use the SBC's local guider share
    /// one target, and the reconnect is the same connect either way — the #1192 write-through hazard
    /// only exists when host:port differ, and that is what is compared.</summary>
    internal static string? RecoveryAbandonReason(RecoveryTarget target, string activeHost, int activePort, Guid? activeProfileId) {
        if (!string.Equals(activeHost?.Trim(), target.Host.Trim(), StringComparison.OrdinalIgnoreCase) || activePort != target.Port) {
            var switched = activeProfileId != target.ProfileId
                ? $" (the active profile changed from {target.ProfileId?.ToString() ?? "(none)"} to {activeProfileId?.ToString() ?? "(none)"})"
                : string.Empty;
            return $"the profile's guider target changed from {target.Host}:{target.Port} to {activeHost}:{activePort}{switched}";
        }
        return null;
    }

    // Cancel an in-flight recovery pass. Called under _gate when the guider state changes out from
    // under it (the user reconnected, disconnected, or disposed the service) so the pass unwinds
    // quietly instead of acting on a crash that's no longer current.
    private void CancelRecoveryLocked() {
        _droppedDuringPass = null;
        _recoveryPassCts?.Cancel();
    }

    // ─── §63.3 auto-reconnect test seams ───
    /// <summary>Cadence of the reconnect attempts inside the grace window.</summary>
    internal TimeSpan ReconnectAttemptInterval { get; set; } = TimeSpan.FromSeconds(5);
    /// <summary>Maps the profile's guider_retry_timeout_sec to the reconnect grace window; tests compress it.</summary>
    internal Func<int, TimeSpan> ReconnectGraceFromSeconds { get; set; } = s => TimeSpan.FromSeconds(Math.Max(10, s));

    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "Background recovery boundary: the §63.3 tree shells out to systemctl and emits notifications; any escape must be contained so a recovery failure can't crash the daemon. Log-and-recover.")]
    private async Task RunRecoveryAsync(RecoveryTarget target, CancellationToken token) {
        try {
            await _recovery.HoldWhileGoingDownAsync(token).ConfigureAwait(false);
            // #1192: the coordinator supervises the LOCAL openastro-guider unit. A guider on another
            // machine has nothing here to poll or restart — its own host supervises it — so skip the
            // systemd tree and just retry the connection within the grace window.
            // #1234: decided once per pass; the attempts inside it reuse the verdict (RecoveryTarget.IsLocal).
            target = target with { IsLocal = await IsLocalGuiderHostDecision(target.Host, token).ConfigureAwait(false) };
            if (target.IsLocal == false) {
                token.ThrowIfCancellationRequested();
                LogRemoteHostNoLocalRecovery(target.Host, target.Port);
                // The coordinator would have posted its "Guider connection lost" here, and the §42.2
                // fault reaction stays quiet on a LinkDown with no sequence running because it
                // expects that — so a dropped remote guider must announce itself, or the user
                // hears nothing until the grace window expires. Same severity as the coordinator's
                // identically titled notification (Warning; #1234): the loss is being handled.
                var lost = NotifyQuietlyAsync(NotificationSeverity.Warning, "Guider connection lost",
                    $"Lost the link to the guider at {target.Host}:{target.Port}. It runs on another machine, so ARA cannot restart it; "
                    + "retrying the connection within the guider retry window…", NotificationConditions.GuiderLink);
                lock (_gate) {
                    _remoteLostNotice = lost;
                }
                await lost.ConfigureAwait(false);
                await TryAutoReconnectAsync(target, localUnitRestarted: false, token).ConfigureAwait(false);
                return;
            }
            var outcome = await _recovery.RecoverAsync(token).ConfigureAwait(false);
            if (outcome == GuiderRecoveryOutcome.Recovered) {
                // §63.3 auto-reconnect: the systemd unit is active again, but ARA's
                // own client is still down (the daemon inside may still be opening
                // its listener). Re-establish within the profile's grace window so
                // an unattended night doesn't stay guider-less over a recovered
                // crash. Runs under the same pass token — a user connect/disconnect
                // cancels it (their action supersedes).
                await TryAutoReconnectAsync(target, localUnitRestarted: true, token).ConfigureAwait(false);
            }
        } catch (OperationCanceledException) {
            // Cancelled by a new connect/disconnect or by Dispose — the user/host moved on.
        } catch (Exception ex) {
            LogRecoveryError(ex);
        } finally {
            // Dispose under _gate. Dispose() may have already disposed+nulled the CTS (both paths run
            // under the gate, so they're serialized and the null-check makes either order safe).
            lock (_gate) {
                _recoveryPassCts?.Dispose();
                _recoveryPassCts = null;
                _recovering = false;
                var again = _droppedDuringPass;
                _droppedDuringPass = null;
                // Error only: the link can be back by itself, or the user can have disconnected since.
                if (again is not null && _state == EquipmentConnectionState.Error) {
                    LogRecoveryAgain(again.Host, again.Port);
                    StartRecoveryPassLocked(again);
                }
            }
        }
    }

    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "Best-effort reconnect: any fault leaves the guider in Error for the user to reconnect manually (the pre-auto-reconnect behavior); logged, never rethrown into the recovery pass.")]
    private async Task TryAutoReconnectAsync(RecoveryTarget target, bool localUnitRestarted, CancellationToken token) {
        try {
            var (graceSeconds, grace) = ReconnectGraceWindow();
            var deadline = DateTimeOffset.UtcNow + grace;

            // #1192: reconnect to the connection that DROPPED (the pass's target), never to
            // whatever the active profile says now — and stop the moment they disagree.
            var (host, port) = (target.Host, target.Port);
            lock (_gate) {
                // Only auto-reconnect over the Error state this pass created; if the
                // user already reconnected (Connected/Connecting) or gave up
                // (Disconnected), their action wins.
                if (_disposed || _state != EquipmentConnectionState.Error) {
                    return;
                }
            }
            LogReconnectStarted(host, port, graceSeconds);

            while (DateTimeOffset.UtcNow < deadline && !token.IsCancellationRequested) {
                lock (_gate) {
                    if (_disposed || _state is EquipmentConnectionState.Connected or EquipmentConnectionState.Disconnected) {
                        return; // the user (or a prior attempt) settled it
                    }
                }
                // A re-targeted active profile since the drop (a different host:port, whether by edit
                // or by a switch to a profile that uses another guider) makes this pass's guider no
                // longer the one in use: BeginConnect refuses (false, logged) and we leave Error for
                // the new target's own connect — the sequencer's ConnectEquipment / ReconnectTrigger
                // and the user's connect both go to the ACTIVE profile's target (a clean restart, not
                // a carry-over). A switch to a profile on the SAME target keeps the pass (#1234).
                if (!BeginConnect(new GuiderConnectRequestDto(host, port), supersedeRecovery: false, recoveringFor: target)) {
                    return;
                }

                // The connect runs 202-style in the background; poll its outcome
                // until it settles (Connected or back to Error) or the grace expires.
                while (DateTimeOffset.UtcNow < deadline && !token.IsCancellationRequested) {
                    var state = await LookAtReconnectAsync(target, localUnitRestarted).ConfigureAwait(false);
                    if (state == EquipmentConnectionState.Connected) {
                        return;
                    }
                    if (state is EquipmentConnectionState.Error or EquipmentConnectionState.Disconnected) {
                        break; // this attempt settled unsuccessfully — retry after the interval
                    }
                    await Task.Delay(TimeSpan.FromMilliseconds(Math.Min(500, ReconnectAttemptInterval.TotalMilliseconds)), token).ConfigureAwait(false);
                }
                await Task.Delay(ReconnectAttemptInterval, token).ConfigureAwait(false);
            }

            token.ThrowIfCancellationRequested();
            await _recovery.HoldWhileGoingDownAsync(token).ConfigureAwait(false);
            var posted = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
            var gaveUp = false;
            while (!gaveUp) {
                // The last attempt can have connected after the loop's last look at it: nothing to give up on then.
                if (await LookAtReconnectAsync(target, localUnitRestarted).ConfigureAwait(false) == EquipmentConnectionState.Connected) {
                    return;
                }
                lock (_gate) {
                    // Decided in one step with the state: an attempt that connects after this finds the notice and takes it
                    // back. One that connected since the look is looked at again, as it can be lost again by then.
                    gaveUp = _state != EquipmentConnectionState.Connected;
                    if (gaveUp) {
                        _notReconnectedNotice = posted.Task;
                        _remoteLostNotice = null; // this one takes its place
                    }
                }
            }
            LogReconnectGaveUp(graceSeconds);
            try {
                await NotifyFaultQuietlyAsync(localUnitRestarted ? "Guider recovered but not reconnected" : "Guider not reconnected",
                    (localUnitRestarted
                        ? "The guider process was restarted, but ARA could not re-establish its connection within the retry window. "
                        : $"The guider at {host}:{port} runs on another machine (ARA cannot restart it) and did not come back within the retry window. ")
                    + "Reconnect it manually (Equipment → Guider), then Resume any paused run.").ConfigureAwait(false);
            } finally {
                posted.TrySetResult();
            }
            if (!localUnitRestarted) {
                // #1234: a local failure leaves a guider.process.failed diagnostic through the coordinator;
                // a remote guider that never returned gets the same §29 record here.
                await RecordRemoteGuiderLostQuietlyAsync(host, port, graceSeconds).ConfigureAwait(false);
            }
        } catch (OperationCanceledException) {
            // User action superseded the auto-reconnect — nothing to report.
        } catch (Exception ex) {
            LogReconnectFailed(ex);
        }
    }

    // One look at what became of the reconnect. When the guider is back, the user is told so.
    private async Task<EquipmentConnectionState> LookAtReconnectAsync(RecoveryTarget target, bool localUnitRestarted) {
        EquipmentConnectionState state;
        bool starStillLost;
        lock (_gate) {
            state = _state;
            starStillLost = _starLostFault is not null;
            _droppedDuringPass = null; // a drop up to here is this look's: up again, tried again, or given up on
            if (state == EquipmentConnectionState.Connected) {
                _remoteLostNotice = null; // taken back below
            }
        }
        if (state == EquipmentConnectionState.Connected) {
            LogReconnectSucceeded();
            // Info, as every other "recovered": it takes the loss back, nothing is left to act on.
            await NotifyQuietlyAsync(NotificationSeverity.Info, "Guider reconnected automatically",
                (localUnitRestarted
                    ? "The guider process was recovered and ARA reconnected to it. "
                    : $"The guider at {target.Host}:{target.Port} is reachable again and ARA reconnected to it. ")
                + "Guiding settings were re-pushed on connect. "
                // An open star-lost episode outlives the reconnect: its runs wait for the star.
                + (starStillLost
                    ? "Runs the lost guide star paused resume once the star is back, or when you Resume them."
                    : "Runs the guider loss paused resume on their own."), NotificationConditions.GuiderLink).ConfigureAwait(false);
        }
        return state;
    }

    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "Diagnostics store faults must never mask the recovery outcome itself; log-and-recover boundary like the notification helpers.")]
    private async Task RecordRemoteGuiderLostQuietlyAsync(string host, int port, int graceSeconds) {
        if (_diagnostics is null) {
            return;
        }
        try {
            await _diagnostics.CreateEventAsync(
                new DiagnosticEventDto(
                    Id: Guid.NewGuid(),
                    EventType: "guider.process.failed",
                    Severity: DiagnosticHealth.Red,
                    Description: $"The guider at {host}:{port} runs on another machine and did not come back within the {graceSeconds} s retry window.",
                    DetectedUtc: DateTimeOffset.UtcNow,
                    ClearedUtc: null,
                    AutoActionTaken: false,
                    AutoActionDescription: null),
                recommendedAction: $"Check the guider on {host} (its own service and journal), then reconnect under Equipment → Guider.",
                autoCorrectible: false,
                CancellationToken.None).ConfigureAwait(false);
        } catch (Exception ex) {
            LogDiagnosticRecordFailed(ex);
        }
    }

    [LoggerMessage(EventId = 6367, Level = LogLevel.Warning, Message = "Could not record the remote-guider diagnostic (best-effort, #1234)")]
    private partial void LogDiagnosticRecordFailed(Exception exception);

    // The profile's guider_retry_timeout_sec and the grace window it maps to. Shared by the §63.3
    // auto-reconnect and the sequencer mediator's Connect() (#1123) so both honour the same bound.
    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "A profile-store read failure must not break a reconnect; fall back to the 60 s default and log.")]
    private (int Seconds, TimeSpan Window) ReconnectGraceWindow() {
        int graceSeconds;
        try {
            graceSeconds = _profileStore?.GetSafetyPolicies().GuiderRetryTimeoutSec ?? 60;
        } catch (Exception ex) {
            LogReconnectPolicyReadFailed(ex);
            graceSeconds = 60;
        }
        return (graceSeconds, ReconnectGraceFromSeconds(graceSeconds));
    }

    [LoggerMessage(Level = LogLevel.Error, Message = "Guider crash-recovery pass threw")]
    partial void LogRecoveryError(Exception ex);

    [LoggerMessage(EventId = 6375, Level = LogLevel.Warning, Message = "The guider link at {Host}:{Port} dropped again while its recovery was finishing; starting another recovery")]
    private partial void LogRecoveryAgain(string host, int port);

    [LoggerMessage(EventId = 6334, Level = LogLevel.Information, Message = "§63.3 auto-reconnect started: {Host}:{Port}, grace {GraceSeconds}s")]
    private partial void LogReconnectStarted(string host, int port, int graceSeconds);

    [LoggerMessage(EventId = 6335, Level = LogLevel.Information, Message = "§63.3 auto-reconnect succeeded")]
    private partial void LogReconnectSucceeded();

    [LoggerMessage(EventId = 6336, Level = LogLevel.Warning, Message = "§63.3 auto-reconnect gave up after the {GraceSeconds}s grace window")]
    private partial void LogReconnectGaveUp(int graceSeconds);

    [LoggerMessage(EventId = 6337, Level = LogLevel.Warning, Message = "§63.3 profile read failed for the reconnect grace window; using 60s")]
    private partial void LogReconnectPolicyReadFailed(Exception exception);

    [LoggerMessage(EventId = 6338, Level = LogLevel.Error, Message = "§63.3 auto-reconnect failed; the guider stays in Error for a manual reconnect")]
    private partial void LogReconnectFailed(Exception exception);

    [LoggerMessage(EventId = 6366, Level = LogLevel.Warning, Message = "§63.3 auto-reconnect to {Host}:{Port} abandoned: {Reason}. The guider stays in Error; connect the active profile's guider")]
    private partial void LogReconnectAbandoned(string host, int port, string reason);
}