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
using OpenAstroAra.Equipment.Equipment.MyGuider.PHD2;
using OpenAstroAra.Server.Contracts;
using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Diagnostics.CodeAnalysis;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Server.Services;

/// <summary>
/// #2169 — the guider link went down while guiding (rig night 2026-11-21: the guider was killed mid-frame).
/// The shared reaction's pause stops the light in progress (<see cref="IGuiderEpisodeListener.GuidedWhenLost"/>),
/// so no unguided frame is saved or counted (a guide camera dropped while a run was guided is treated the same way).
/// Once the §63.3 auto-reconnect (or any connect) brings the link
/// back, PHD2 is up with guiding stopped: guiding is started again and must settle before the runs resume
/// (<see cref="IGuiderEpisodeListener.RestoreGuidingAsync"/>), and the stopped light is taken again. A start
/// that fails or never settles is tried again later by the shared reaction until it works or the user takes
/// the runs over. A guider loss during the restore cuts it short; the reaction waits for that loss's recovery
/// and restores again.
/// A guide camera drop is closed only by real frames (rig check 2026-11-21: the guider said "camera back"
/// while the camera was still unplugged): a guide step, the frames of the guider's own loop, or a guide frame this service takes to check. From the
/// drop until then the camera watch (<see cref="WatchGuideCameraAsync"/>) takes one such frame now and then,
/// whether or not a sequence is paused for it, but not while Polar Align takes its own pictures (#2440). The guider's "camera back" event is a hint that makes the watch
/// check now. The shared reaction waits for the fault's recovery like any other.
/// </summary>
public sealed partial class GuiderService {

    /// <summary>How long a restarted guider may take to settle (after PHD2's own settle wait) before the
    /// runs are left paused. Internal so tests can shorten it.</summary>
    internal TimeSpan GuidingRestoreSettleTimeout { get; set; } = TimeSpan.FromMinutes(2);

    /// <summary>How long the restore waits for the new connection's guide-camera reconcile to start and
    /// finish before it starts guiding anyway.</summary>
    internal TimeSpan GuidingRestoreReconcileWait { get; set; } = TimeSpan.FromSeconds(30);

    // The last link-down or guide-camera-drop fault published while guiding was on (under _gate); a camera
    // drop only when there was a run to guide. Only compared by reference, so a stale one never matches a later fault.
    private EquipmentFaultEvent? _guidedLossFault;
    private int _reconcileStartsAtLinkLoss;        // ReconcileStarts when the link went down (under _gate)

    /// <summary>Exposure of the frame that checks a dropped guide camera is back.</summary>
    internal TimeSpan GuideCameraCheckExposure { get; set; } = TimeSpan.FromSeconds(1);

    /// <summary>How long that frame may take to arrive before the check counts as failed.</summary>
    internal TimeSpan GuideCameraCheckTimeout { get; set; } = TimeSpan.FromSeconds(30);

    /// <summary>#2169 — the waits between the guide frames that check a dropped camera; the last one repeats.
    /// Internal so tests can shorten it.</summary>
    internal IReadOnlyList<TimeSpan> GuideCameraRetryBackoff { get; set; } = [
        TimeSpan.FromSeconds(30), TimeSpan.FromMinutes(1), TimeSpan.FromMinutes(2),
    ];

    /// <summary>#2440 — how long the check frame waits for a picture of Polar Align. A limit, because sometimes none comes: with
    /// the main camera, in single-frame mode, or when the run hangs.
    /// Internal so tests can shorten it.</summary>
    internal TimeSpan PolarAlignPictureTime { get; set; } = TimeSpan.FromMinutes(2);

    // Completed by the guider's "camera back" while a camera-drop fault is open: the watch checks now (under _gate).
    private TaskCompletionSource _cameraBackHint = NewCameraBackHint();
    private int _cameraChecksFailed; // failed check frames for the open camera-drop fault (under _gate)

    private string? _cameraLostWhy; // the guider's reason for the open camera-drop fault, a GuideCameraLoss code (under _gate)

    // Caller holds _gate. #1871 — why the guide camera is gone, null while no camera-drop fault is open.
    private string? GuideCameraLostLocked => _cameraFault is null ? null : _cameraLostWhy ?? GuideCameraLoss.Unknown;

    string? IGuiderEpisodeListener.GuideCameraLost(EquipmentFaultEvent fault) {
        lock (_gate) {
            return ReferenceEquals(fault, _cameraFault) ? GuideCameraLostLocked : null;
        }
    }

    private static TaskCompletionSource NewCameraBackHint() => new(TaskCreationOptions.RunContinuationsAsynchronously);

    int IGuiderEpisodeListener.FailedCameraChecks(EquipmentFaultEvent fault) {
        lock (_gate) {
            return ReferenceEquals(fault, _cameraFault) ? _cameraChecksFailed : 0;
        }
    }

    // Caller holds _gate. A new camera-drop fault: its watch runs until frames close it, a user disconnect or
    // the service's dispose drops it.
    private void StartCameraWatchLocked(EquipmentFaultEvent fault) {
        _cameraBackHint = NewCameraBackHint(); // a "camera back" from before this drop does not count
        _cameraChecksFailed = 0;
        _cameraDropPausedNoRun = false;
        var token = _shutdownCts.Token;
        _ = Task.Run(() => WatchGuideCameraAsync(fault, token), token);
    }

    // Caller holds _gate. Real frames came from the guide camera: an open camera-drop fault is over.
    private void RecoverCameraFaultOnFramesLocked() {
        if (_cameraFault is not null) {
            LogCameraFramesBack();
            RecoverFaultLocked(ref _cameraFault);
            if (_guider is { } guider && (_liveViewWaits || _guidingLostWithCamera || _pushOwed)) {
                var token = _shutdownCts.Token;
                _ = Task.Run(() => AfterCameraBackAsync(guider, token), token);
            }
        }
    }

    // #1871 — a single picture that came back, whoever asked for it (Polar Align, guide focus or Ara's own check),
    // proves the camera like a guide step does.
    private void OnSingleFrame(object? sender, SingleFrameCompleteEventArgs e) {
        lock (_gate) {
            if (e.Success && ReferenceEquals(sender, _guider)) {
                RecoverCameraFaultOnFramesLocked();
            }
        }
    }

    private bool _cameraDropPausedNoRun; // the shared reaction found no run to pause for the open drop (under _gate)
    private int? _loopFrameSinceDrop; // the first loop frame's number since the camera dropped (under _gate)

    // The guider takes pictures again: the camera is back, whether or not Ara's check frame got a turn. In its loop
    // that takes two different frame numbers, because a star search repeats the last picture from before the drop.
    private void OnGuiderFrame(object? sender, GuiderFrameEventArgs e) {
        var loopFrame = e.LoopFrame;
        lock (_gate) {
            _liveViewStarting &= loopFrame is null || !ReferenceEquals(sender, _guider);
            if (_cameraFault is null || !ReferenceEquals(sender, _guider)) {
                return;
            }
            // A calibration step does not end a drop that paused a guided run: its guiding is not restarted on top
            // of a calibration.
            var back = loopFrame is null
                ? _cameraDropPausedNoRun || !ReferenceEquals(_cameraFault, _guidedLossFault)
                : _loopFrameSinceDrop is { } first && first != loopFrame;
            _loopFrameSinceDrop ??= loopFrame;
            if (back) {
                RecoverCameraFaultOnFramesLocked();
            }
        }
    }

    // #2169 — Joey's rule: never give up after one try. Waits (the backoff, or less on the guider's "camera
    // back"), then takes one guide frame; again until a frame comes back or the fault is gone.
    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "Fire-and-forget watch: any escape is logged; the fault stays open for a guide step to close.")]
    private async Task WatchGuideCameraAsync(EquipmentFaultEvent fault, CancellationToken ct) {
        try {
            for (var waits = 0; ; waits++) {
                Task hint;
                lock (_gate) {
                    if (_disposed || !ReferenceEquals(fault, _cameraFault)) {
                        return;
                    }
                    hint = _cameraBackHint.Task;
                }
                var backoff = GuideCameraRetryBackoff;
                var delay = backoff.Count == 0 ? TimeSpan.Zero : backoff[Math.Min(waits, backoff.Count - 1)];
                await Task.WhenAny(hint, Task.Delay(delay, ct)).ConfigureAwait(false);
                ct.ThrowIfCancellationRequested();
                lock (_gate) {
                    if (_cameraBackHint.Task.IsCompleted) {
                        _cameraBackHint = NewCameraBackHint(); // used: the next wait needs a new hint
                    }
                }
                await LeaveCameraToPolarAlignAsync(fault, ct).ConfigureAwait(false);
                if (!await CheckGuideCameraAsync(fault, ct).ConfigureAwait(false)) {
                    lock (_gate) {
                        if (ReferenceEquals(fault, _cameraFault)) {
                            _cameraChecksFailed++;
                        }
                    }
                }
            }
        } catch (OperationCanceledException) when (ct.IsCancellationRequested) {
            // the service is disposed
        } catch (Exception ex) {
            LogGuideCameraCheckFailed(ex.Message);
        }
    }

    // #2440 — the guider takes one picture at a time, so a check frame makes it refuse the picture that Polar Align asks for.
    // Its own pictures close the fault (OnSingleFrame). A run that waits for the camera to come back has lent its lease
    // (GuideCameraLoss.WaitOutAsync): it takes no picture, and this returns at once so that the check frame is taken.
    private async Task LeaveCameraToPolarAlignAsync(EquipmentFaultEvent fault, CancellationToken ct) {
        var since = Stopwatch.GetTimestamp();
        while (Custody.PolarAlignHasLease && Stopwatch.GetElapsedTime(since) < PolarAlignPictureTime) {
            lock (_gate) {
                if (!ReferenceEquals(fault, _cameraFault)) {
                    return;
                }
            }
            await Task.Delay(GuideCameraLoss.Poll, ct).ConfigureAwait(false);
        }
    }

    // One guide frame: true = it came back and [fault] is recovered (or gone already).
    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "A capture that throws (camera still gone, RPC) is a failed check: tried again later. Logged.")]
    private async Task<bool> CheckGuideCameraAsync(EquipmentFaultEvent fault, CancellationToken ct) {
        PHD2Guider guider;
        lock (_gate) {
            if (!ReferenceEquals(fault, _cameraFault)) {
                return true; // frames came back already, or the user let the guider go
            }
            if (_guider is null || _state != EquipmentConnectionState.Connected) {
                return false; // the link is down too: checked again once it is back
            }
            guider = _guider;
        }
        var frame = new TaskCompletionSource<SingleFrameCompleteEventArgs>(TaskCreationOptions.RunContinuationsAsynchronously);
        void OnFrame(object? sender, SingleFrameCompleteEventArgs e) => frame.TrySetResult(e);
        // A frame that was asked for as the link went down never arrives. Waiting for it would hold up the check on the new link.
        void OnLinkLost(object? sender, EventArgs e) => frame.TrySetResult(new SingleFrameCompleteEventArgs(false, "the guider link went down", null));
        guider.SingleFrameComplete += OnFrame;
        guider.PHD2ConnectionLost += OnLinkLost;
        try {
            await guider.CaptureSolverFrameAsync((int)GuideCameraCheckExposure.TotalMilliseconds, binning: null, gain: null,
                subframe: null, path: null, save: false, ct,
                notifyOnError: false).ConfigureAwait(false); // refused while the guider is busy: its own frames tell
            var done = await frame.Task.WaitAsync(GuideCameraCheckExposure + GuideCameraCheckTimeout, ct).ConfigureAwait(false);
            if (!done.Success) {
                LogGuideCameraCheckFailed(done.Error ?? "the frame failed");
                return false;
            }
        } catch (OperationCanceledException) when (ct.IsCancellationRequested) {
            throw;
        } catch (Exception ex) {
            LogGuideCameraCheckFailed(ex.Message);
            return false;
        } finally {
            guider.SingleFrameComplete -= OnFrame;
            guider.PHD2ConnectionLost -= OnLinkLost;
        }
        lock (_gate) {
            return !ReferenceEquals(fault, _cameraFault); // OnSingleFrame closed it
        }
    }

    /// <summary>How soon before the link closes a guiding stop that Ara did not ask for is the guider going away:
    /// it stops guiding first, then lets its gear go, then closes the link. Internal so tests can change it.</summary>
    internal TimeSpan GuiderClosingTime { get; set; } = TimeSpan.FromSeconds(10);

    // Caller holds _gate. A guide step or guiding_started since the last stop, or PHD2 still reading a
    // guiding state: either says the frame in progress was being guided.
    private bool GuidingOnLocked() => _guidingSeen || (_guider is not null && IsGuidingState(_guider.State));

    // Caller holds _gate, as the link goes down. A guider that is shut down (a service restart, a package update)
    // says "guiding stopped" just before it closes the link: the frame in progress was a guided one all the same.
    // Not when Ara asked for that stop, or sent one after it (during a new calibration, for one): guiding is to stay off.
    private bool GuidedUntilTheLinkClosedLocked() =>
        GuidingOnLocked() || (_guidingEndedUtc is { } ended && DateTimeOffset.UtcNow - ended < GuiderClosingTime
            && _guider?.StoppedByAra == false);

    bool IGuiderEpisodeListener.GuidedWhenLost(EquipmentFaultEvent fault) {
        lock (_gate) {
            return _guidedLossFault is not null && ReferenceEquals(fault, _guidedLossFault);
        }
    }

    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "A guiding start that throws (out of step, custody, RPC) is a failed restore: the runs stay paused. Logged.")]
    async Task<bool> IGuiderEpisodeListener.RestoreGuidingAsync(IReadOnlyList<Guid> runIds, CancellationToken ct) {
        int reconcileStartsAtLoss;
        lock (_gate) {
            reconcileStartsAtLoss = _reconcileStartsAtLinkLoss;
        }
        var sequencer = _sequencerResolver?.Invoke();
        if (sequencer is null || runIds.Count == 0) {
            return true;
        }
        // #2067 — the guider's pulses move the mount, so a stop of the mount from here on ends the start. An earlier stop by a
        // person has taken the runs from Ara, which the next line sees.
        await using var stop = Recenter?.WatchForMountStop(null, ct) ?? new MountStopWatch(null, ct);
        if ((await sequencer.DaemonPausedRunsAsync(runIds, ct).ConfigureAwait(false)).Count == 0) {
            return true; // the user resumed, paused or stopped the runs: guiding is theirs to start
        }
        if (SafetyHoldsRig?.Invoke() == true) {
            LogGuidingRestoreFailed("the safety engine holds the rig");
            return false;
        }
        var guidedAlready = false;
        string? failure;
        try {
            await WaitForReconcileAsync(reconcileStartsAtLoss, stop.Token).ConfigureAwait(false);
            LogGuidingRestoreStarted();
            guidedAlready = GetStatus().Guiding == true; // not this start's to end
            failure = await RestartAndSettleGuidingAsync(stop.Token).ConfigureAwait(false);
        } catch (OperationCanceledException) when (ct.IsCancellationRequested) {
            throw;
        } catch (Exception ex) {
            failure = ex.Message;
        }
        if (stop.Stopped) {
            failure = "the mount was stopped"; // tried again while the runs are still Ara's, so not after a person's stop
            if (stop.ByPerson && !guidedAlready && ConnectedGuiderOrNull()?.State is not ("Guiding" or "LostLock")) { // guiding that runs goes on
                await StopGuiderAfterMountStopAsync().ConfigureAwait(false);
                await NotifyQuietlyAsync(NotificationSeverity.Warning, GuidingOffTitle,
                    "The mount was stopped while Ara was starting guiding again, so guiding is off. Resume does not start it: "
                    + "start guiding first if this plan needs it.").ConfigureAwait(false);
            }
        }
        if (failure is not null) {
            LogGuidingRestoreFailed(failure);
            return false;
        }
        LogGuidingRestored();
        return true;
    }

    internal const string GuidingOffTitle = "Guiding is off";

    /// <summary>Null when the guider guides and has settled, else what went wrong.</summary>
    private async Task<string?> RestartAndSettleGuidingAsync(CancellationToken ct) {
        var start = RestartGuidingOverride is { } restart
            ? new GuidingStart(await restart(ct).ConfigureAwait(false))
            : await TryStartGuidingAsync(forceCalibration: false, _noProgress, ct).ConfigureAwait(false);
        if (!start.Started) {
            return start.Reason is { } reason ? $"guiding did not start: {reason}" : "guiding did not start";
        }
        return await WaitForGuidingSettledAsync(GuidingRestoreSettleTimeout, ct).ConfigureAwait(false) ? null : "guiding did not settle";
    }

    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "Stopping the guider is best-effort: the restore is over whatever it answers. Log-and-recover boundary.")]
    private async Task StopGuiderAfterMountStopAsync() {
        try {
            await StopGuidingAsync(CancellationToken.None).ConfigureAwait(false);
        } catch (Exception ex) {
            LogGuidingRestoreFailed(ex.Message);
        }
    }

    // The connect task starts the guide-camera reconcile right after Connected (and Recovered); guiding
    // starts after it, so it never races a camera re-pick.
    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "The reconcile contains its own errors; a late or faulted one must not block the restart.")]
    private async Task WaitForReconcileAsync(int startsAtLoss, CancellationToken ct) {
        var deadline = DateTime.UtcNow + GuidingRestoreReconcileWait;
        while (ReconcileStarts == startsAtLoss && DateTime.UtcNow < deadline) {
            await Task.Delay(50, ct).ConfigureAwait(false);
        }
        var left = deadline - DateTime.UtcNow;
        if (left <= TimeSpan.Zero) {
            return;
        }
        try {
            await ReconcileTask.WaitAsync(left, ct).ConfigureAwait(false);
        } catch (OperationCanceledException) when (ct.IsCancellationRequested) {
            throw;
        } catch (Exception) {
            // timed out or faulted: start guiding anyway
        }
    }

    [LoggerMessage(EventId = 4261, Level = LogLevel.Information, Message = "#2169 guider back after a loss while guiding — restarting guiding before the paused runs resume")]
    private partial void LogGuidingRestoreStarted();

    [LoggerMessage(EventId = 4262, Level = LogLevel.Information, Message = "#2169 guiding restarted and settled — the paused runs resume and the stopped frame is taken again")]
    private partial void LogGuidingRestored();

    [LoggerMessage(EventId = 4263, Level = LogLevel.Warning, Message = "#2169 guiding not restored after the guider loss ({Why}) — the paused runs stay paused and Ara tries again")]
    private partial void LogGuidingRestoreFailed(string why);

    [LoggerMessage(EventId = 4264, Level = LogLevel.Information, Message = "#2169 real guide frames again — the guide camera drop is over")]
    private partial void LogCameraFramesBack();

    [LoggerMessage(EventId = 4265, Level = LogLevel.Warning, Message = "#2169 guide camera check frame failed ({Why}) — the camera drop stays open and Ara tries again")]
    private partial void LogGuideCameraCheckFailed(string why);
}
