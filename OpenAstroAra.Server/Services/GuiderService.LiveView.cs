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
using System.Diagnostics.CodeAnalysis;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Server.Services;

/// <summary>
/// The guide camera's live view (the guider's loop), and what a dropped camera leaves behind when no plan brings it
/// back (#1871). Looping moves nothing, so Ara starts it again by itself once real pictures come, unless someone
/// stopped it, or guiding or another activity took the camera meanwhile. Guiding that a person started moves the
/// mount: Ara leaves it off and says so.
/// </summary>
public sealed partial class GuiderService {

    // The live view's custody claim (ADR 0016), from its start until it is stopped or another activity takes the camera:
    // custody only, no guider lease. The loop is the guider's own state, which guiding turns into guiding without a stop.
    private GuideCameraCustody.Claim? _liveView; // under _gate
    private bool _liveViewWaits; // its camera dropped: it starts again when the camera is back (under _gate)
    private bool _liveViewStarting; // Ara asked for the loop and no loop frame came yet (under _gate)
    private bool _guidingLostWithCamera; // guiding that no run brings back ended with the camera (under _gate)
    private bool _guidingLostBesideRun; // the same, beside a run the user paused (under _gate)
    private bool _cameraDropEndedStep; // the open drop came while the Guiding step ran: its guiding was the step's (under _gate)

    // One loop or stop at a time, so that a restarted loop never lands after a stop or after guiding took the camera.
    // Never awaited under _gate.
    private readonly SemaphoreSlim _liveViewRpc = new(1, 1);

    private enum LiveViewStop { None, Waited, Starting }

    /// <summary>The waits before each try to start the live view again: the guider may still be ending the picture that
    /// showed the camera is back. Internal so tests can shorten it.</summary>
    internal IReadOnlyList<TimeSpan> LiveViewRestartWaits { get; set; } = [
        TimeSpan.Zero, TimeSpan.FromSeconds(2), TimeSpan.FromSeconds(5),
    ];

    internal bool LiveViewWaits {
        get {
            lock (_gate) {
                return _liveViewWaits;
            }
        }
    }

    // Caller holds _gate.
    private string? AfterCameraDropLocked =>
        _liveViewWaits ? "live_view_waits" : _guidingLostWithCamera ? "guiding_ended" : null;

    /// <summary>Start looping. Refused while the Guider guides, calibrates, is paused or has lost the star; a
    /// newer request takes the camera from guide focus or polar alignment first.</summary>
    internal async Task LoopLiveViewAsync(CancellationToken ct) {
        if (LiveViewWaits) {
            return; // it is on, and starts by itself when its camera is back
        }
        var guider = RequireConnectedGuider();
        // A setup activity taking the camera ends the loop; Guiding takes over from it without a stop.
        var claim = await Custody.TakeAsync(CameraUse.LiveView, this, EndLiveViewForAsync, ct).ConfigureAwait(false);
        lock (_gate) {
            _liveView = claim;
            _liveViewStarting = true;
        }
        try {
            await _liveViewRpc.WaitAsync(ct).ConfigureAwait(false);
            try {
                if (claim.IsCurrent) {
                    await guider.LoopAsync(ct).ConfigureAwait(false);
                } else { // guiding, another activity or a second request took the camera a moment ago
                    lock (_gate) {
                        if (ReferenceEquals(claim, _liveView)) {
                            _ = TakeLiveViewLocked();
                        }
                    }
                }
            } finally {
                _liveViewRpc.Release();
            }
        } catch {
            await GiveUpLiveViewAsync().ConfigureAwait(false);
            throw;
        }
    }

    /// <summary>Stop looping or guiding, or a live view that waits for its camera.</summary>
    internal async Task StopLiveViewAsync(CancellationToken ct) {
        lock (_gate) {
            ForgetLostGuidingLocked();
        }
        if (await EndLiveViewWaitAsync().ConfigureAwait(false) != LiveViewStop.Waited) {
            await RequireConnectedGuider().StopCaptureAsync(ct).ConfigureAwait(false);
        }
        await GiveUpLiveViewAsync().ConfigureAwait(false);
    }

    // Guiding or another activity takes the camera. Guiding turns the loop into guiding without a stop.
    private async Task EndLiveViewForAsync(CameraUse by) {
        var view = await EndLiveViewWaitAsync().ConfigureAwait(false);
        lock (_gate) {
            _liveView = null;
        }
        if (by != CameraUse.Guiding && view != LiveViewStop.Waited) {
            await RequireConnectedGuider().StopCaptureAsync(CancellationToken.None).ConfigureAwait(false);
        }
    }

    // No restart of the live view begins after this returns, and one under way has reached the guider.
    private async Task<LiveViewStop> EndLiveViewWaitAsync() {
        LiveViewStop view;
        lock (_gate) {
            view = _liveViewWaits ? LiveViewStop.Waited : _liveViewStarting ? LiveViewStop.Starting : LiveViewStop.None;
            _liveViewWaits = false;
            _liveViewStarting = false;
        }
        await _liveViewRpc.WaitAsync().ConfigureAwait(false);
        _liveViewRpc.Release();
        return view;
    }

    private async Task GiveUpLiveViewAsync() {
        GuideCameraCustody.Claim? claim;
        lock (_gate) {
            claim = TakeLiveViewLocked();
        }
        if (claim is not null) {
            await claim.ReleaseAsync().ConfigureAwait(false);
        }
    }

    // Caller holds _gate, and releases the claim outside it.
    private GuideCameraCustody.Claim? TakeLiveViewLocked() {
        var claim = _liveView;
        _liveView = null;
        _liveViewWaits = false;
        _liveViewStarting = false;
        return claim;
    }

    // The guider's loop ended, whoever or whatever ended it: a live view that does not wait for its camera is over, and
    // keeps the camera from nobody. While a request for the loop is under way, the end is that of an earlier one: the
    // guider answers a Stop before its exposure has ended.
    private void OnLoopStopped(object? sender, EventArgs e) {
        GuideCameraCustody.Claim? claim;
        lock (_gate) {
            if (!ReferenceEquals(sender, _guider) || _liveViewWaits || _liveViewRpc.CurrentCount == 0) {
                return;
            }
            claim = TakeLiveViewLocked();
        }
        _ = claim?.ReleaseAsync();
    }

    // The link to the guider is new. A guider that restarted has no loop and says no word about the old one: that live
    // view is over too. One that only lost the link loops on.
    private async Task EndLiveViewOfRestartedGuiderAsync(PHD2Guider guider) {
        bool LeftOver() => ReferenceEquals(guider, _guider) && _liveView is not null && !_liveViewWaits && !_liveViewStarting;
        lock (_gate) {
            if (!LeftOver()) {
                return;
            }
        }
        await guider.PingAsync().ConfigureAwait(false); // the guider's own word: its first event may still be on its way
        GuideCameraCustody.Claim? claim;
        lock (_gate) {
            if (!LeftOver() || guider.State != PhdAppState.STOPPED) {
                return;
            }
            claim = TakeLiveViewLocked();
        }
        if (claim is not null) {
            await claim.ReleaseAsync().ConfigureAwait(false);
        }
    }

    /// <summary>Ara asked for the loop and its first picture is still to come. The guider calls itself stopped until
    /// then, but the live view is on and can be stopped.</summary>
    internal bool LiveViewStarting {
        get {
            lock (_gate) {
                return _liveViewStarting;
            }
        }
    }

    private static bool Loops(PHD2Guider? guider) =>
        guider is not null && (guider.State == PhdAppState.LOOPING || guider.State == PhdAppState.SELECTED);

    // Caller holds _gate. The guide camera dropped; the guider's own stops follow this event. The Guiding step's
    // guiding and loop are its own: it ends with the drop and says that it is to be run again. Its loop's claim goes
    // when the guider says that the loop ended.
    private void NoteCameraDropLocked(bool guidingByHand, bool stepRuns) {
        if (_cameraFault is null) {
            _cameraDropEndedStep = stepRuns;
        }
        if (stepRuns) {
            _liveViewStarting = false;
            return;
        }
        _guidingLostWithCamera |= guidingByHand;
        // A view whose restart was asked for and showed no picture yet reads stopped, and is on all the same.
        _liveViewWaits |= _liveView is not null
            && (_liveViewStarting || Loops(_guider));
        _liveViewStarting = false;
    }

    // Caller holds _gate. The shared reaction has paused the runs for the drop, or found none to pause: guiding was then
    // a person's, beside a run they paused themselves. A run it did pause brings guiding back.
    private void NoteCameraDropPausedLocked(bool guided) {
        guided &= !_cameraDropEndedStep;
        _guidingLostBesideRun = _cameraDropPausedNoRun && guided;
        _guidingLostWithCamera = _cameraDropPausedNoRun && (guided || _guidingLostWithCamera);
    }

    // Caller holds _gate. Guiding is on again, someone stopped it, or the guider was let go: nothing to tell.
    private void ForgetLostGuidingLocked() => _guidingLostWithCamera = false;

    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "Fire-and-forget after the camera is back: any escape is logged, and the live view can be started by hand.")]
    private async Task AfterCameraBackAsync(PHD2Guider guider, CancellationToken ct) {
        try {
            // The guider's own word: after a drop the state from its events can be old.
            await guider.PingAsync().ConfigureAwait(false);
            await TellLostGuidingAsync().ConfigureAwait(false);
            await PushAgainAfterCameraAsync(ct).ConfigureAwait(false); // #2439 — before the loop, which it would stop
            await RestartLiveViewAsync(ct).ConfigureAwait(false);
        } catch (OperationCanceledException) when (ct.IsCancellationRequested) {
            // the service is disposed
        } catch (ObjectDisposedException) when (ct.IsCancellationRequested) {
            // likewise
        } catch (Exception ex) {
            LogLiveViewNotRestarted(ex.Message);
        }
    }

    // Guiding needs its star, its calibration and a mount that is where the person left it, and it moves the mount. A
    // plan's restart knows all that; for guiding started by hand nobody waits, so the person starts it.
    private async Task TellLostGuidingAsync() {
        var routine = GuidingStepRuns || Custody.Holder is not (null or CameraUse.LiveView);
        var hasRun = _sequencerResolver?.Invoke()?.HasUnfinishedRun == true;
        lock (_gate) {
            if (GuidingOnLocked() || routine || (hasRun && !_guidingLostBesideRun)) {
                ForgetLostGuidingLocked(); // the guider guides on, or a plan or another routine has the camera now
            }
            if (!_guidingLostWithCamera || _cameraFault is not null) {
                return;
            }
        }
        await NotifyQuietlyAsync(NotificationSeverity.Warning, "Guiding is off",
            "Guiding stopped when the guide camera was lost. The camera is back. Ara does not start guiding again by itself, because it moves the mount: start it when you are ready.")
            .ConfigureAwait(false);
    }

    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "A loop the guider refuses is tried again, then given up and logged; the last try posts the guider's reason.")]
    private async Task RestartLiveViewAsync(CancellationToken ct) {
        var waits = LiveViewRestartWaits;
        for (var i = 0; i < waits.Count; i++) {
            await Task.Delay(waits[i], ct).ConfigureAwait(false);
            await _liveViewRpc.WaitAsync(ct).ConfigureAwait(false);
            try {
                PHD2Guider guider;
                GuideCameraCustody.Claim claim;
                lock (_gate) {
                    if (!_liveViewWaits || _liveView is null || _cameraFault is not null) {
                        return; // stopped or taken meanwhile, or dropped again: the next "back" starts it
                    }
                    if (_guider is null || _state != EquipmentConnectionState.Connected) {
                        continue;
                    }
                    (guider, claim) = (_guider, _liveView);
                }
                var current = claim.IsCurrent; // outside _gate: the custody module asks this service under its own lock
                lock (_gate) {
                    if (!_liveViewWaits || !ReferenceEquals(claim, _liveView)) {
                        return;
                    }
                    _liveViewWaits = false;
                    if (!current || Loops(guider) || GuideCameraCustody.IsBusy(guider.State)) {
                        return; // the guider kept its loop, or it does something else
                    }
                    if (DarkBuildRunning) {
                        break; // the guider says "Stopped" all the while, and a loop would spoil the darks
                    }
                    _liveViewStarting = true; // before the ask: a drop while it is under way finds the view on
                }
                try {
                    await guider.LoopAsync(ct, notifyOnError: i == waits.Count - 1).ConfigureAwait(false);
                    LogLiveViewRestarted();
                    return;
                } catch (Exception ex) when (ex is not OperationCanceledException) {
                    LogLiveViewNotRestarted(ex.Message);
                    lock (_gate) {
                        if (_liveViewStarting) { // not stopped meanwhile
                            _liveViewStarting = false;
                            _liveViewWaits = true;
                        }
                    }
                }
            } finally {
                _liveViewRpc.Release();
            }
        }
        bool droppedAgain;
        lock (_gate) {
            droppedAgain = _cameraFault is not null;
        }
        if (!droppedAgain) {
            await GiveUpLiveViewAsync().ConfigureAwait(false);
        }
    }

    [LoggerMessage(EventId = 4266, Level = LogLevel.Information, Message = "#1871 the guide camera is back — its live view started again")]
    private partial void LogLiveViewRestarted();

    [LoggerMessage(EventId = 4267, Level = LogLevel.Warning, Message = "#1871 the guide camera is back, but its live view did not start ({Why})")]
    private partial void LogLiveViewNotRestarted(string why);
}
