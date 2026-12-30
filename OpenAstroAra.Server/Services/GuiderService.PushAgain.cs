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
using System;
using System.Diagnostics.CodeAnalysis;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Server.Services;

/// <summary>
/// #2439 — a push that failed (the guide camera was off USB) left the guider out of step (#1665) for good: the camera came
/// back, and every start of guiding was still refused. Ara now sends the active profile's settings again by itself, once when
/// the guide camera is back and once before a start of guiding would be refused. Only for a push that failed: a selection
/// the guider does not serve waits for the person. Only a push that landed ends the refusal.
/// A push can let the guider's equipment go for a moment, so none is sent while anything uses the guider.
/// </summary>
public sealed partial class GuiderService {

    private const string EquipmentAwayText = "The Guider does not have this profile's settings, because it could not connect its camera, mount or rotator. "
        + "Check their power and cables. Ara sends the settings again when the guide camera is back and when guiding is started. "
        + "You can also press Apply in Guider settings.";

    private const string SettingsNotTakenText = "The Guider did not take this profile's settings. "
        + "Check the guide camera in Guider settings and press Apply, or reconnect the Guider.";

    /// <summary>What a person reads when a push failed; the guider's own words go to the log.</summary>
    internal static string PushFailedText(Exception ex) =>
        ex is GuiderRpcException { RpcMethod: PHD2Guider.EquipmentConnectSetter } ? EquipmentAwayText : SettingsNotTakenText;

    /// <summary>How long the guider's "camera back" is not answered after such a push: a push connects the camera itself, and
    /// with the mount away it would answer its own echo for ever. Internal so tests can change it.</summary>
    internal TimeSpan PushAgainPause { get; set; } = TimeSpan.FromSeconds(30);

    /// <summary>The guider may still be ending the picture that showed that the camera is back, so a guider that is in use is
    /// looked at once more after this. Internal so tests can shorten it.</summary>
    internal TimeSpan PushAgainSecondLook { get; set; } = TimeSpan.FromSeconds(2);

    private readonly SemaphoreSlim _pushLock = new(1, 1); // one full push at a time; never awaited under _gate
    private bool _pushOwed; // out of step because a push failed, not because of the selection (under _gate)
    private long? _pushAgainEnded; // when the last push for a camera that came back ended (under _pushLock)
    private int _startsWaitingForPush;

    private bool PushOwed {
        get {
            lock (_gate) {
                return _pushOwed;
            }
        }
    }

    /// <summary>The guide camera is back. Quietly does nothing when no push is owed, one runs, or the guider is in use: the next
    /// start of guiding sends the settings then.</summary>
    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "Fire-and-forget after the camera is back: a push that fails leaves the guider out of step, as it was. Logged.")]
    private async Task PushAgainAfterCameraAsync(CancellationToken ct) {
        try {
            if (!PushOwed || ConnectedGuiderOrNull() is not { } guider) {
                return;
            }
            if (!await GuiderIsFreeAsync(guider).ConfigureAwait(false)) {
                await Task.Delay(PushAgainSecondLook, ct).ConfigureAwait(false);
            }
            if (!await _pushLock.WaitAsync(0, ct).ConfigureAwait(false)) {
                return;
            }
            try {
                if (_pushAgainEnded is { } ended && Environment.TickCount64 - ended < PushAgainPause.TotalMilliseconds) {
                    return;
                }
                if (!PushOwed || !await GuiderIsFreeAsync(guider).ConfigureAwait(false)) {
                    return;
                }
                LogPushAgain("the guide camera is back");
                try {
                    await PushLockedAsync(guider, idempotencyKey: null, refuseUnservedSelection: true, ct, again: true).ConfigureAwait(false);
                } finally {
                    _pushAgainEnded = Environment.TickCount64;
                }
            } finally {
                _pushLock.Release();
            }
        } catch (Exception ex) {
            LogPushAgainFailed(ex.Message);
        }
    }

    // The guider's own word on its state: after a drop the state from its events can be old.
    private async Task<bool> GuiderIsFreeAsync(PHD2Guider guider) =>
        await guider.PingAsync().ConfigureAwait(false) && guider.State == PhdAppState.STOPPED
            && !IsStartingGuiding && !GuidingStepRuns && !CalibrationBuildRuns && GuiderHeldReason() is null;

    /// <summary>Before a start of guiding, and before it asks the guider for its calibration: refused while the guider is out of
    /// step (<see cref="GuiderOutOfStepException"/>), after one more try when a push is owed. A cancel ends the wait only: the
    /// push goes on, so that it does not leave the guider's equipment off.</summary>
    private async Task SendOwedSettingsOrRefuseAsync(CancellationToken ct) {
        if (ConnectedGuiderOrNull() is not { } guider) {
            return; // the start says so itself
        }
        if (PushOwed) {
            Interlocked.Increment(ref _startsWaitingForPush);
            try {
                await PushAgainBeforeStartAsync(guider, ct).WaitAsync(ct).ConfigureAwait(false);
            } finally {
                Interlocked.Decrement(ref _startsWaitingForPush);
            }
        }
        ThrowIfOutOfStep("Start guiding");
    }

    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "A push that fails leaves the guider out of step, and the start is then refused with the reason. Logged.")]
    private async Task PushAgainBeforeStartAsync(PHD2Guider guider, CancellationToken start) {
        try {
            await _pushLock.WaitAsync(start).ConfigureAwait(false); // a push under way may be all that it needs
            try {
                if (!PushOwed || !await guider.PingAsync().ConfigureAwait(false) || GuideCameraCustody.IsBusy(guider.State) || CalibrationBuildRuns
                    || Custody.Holder is not (null or CameraUse.LiveView)) { // a start takes the camera from the live view anyway
                    return;
                }
                LogPushAgain("guiding is to start");
                await PushLockedAsync(guider, idempotencyKey: null, refuseUnservedSelection: true, CancellationToken.None, again: true).ConfigureAwait(false);
            } finally {
                _pushLock.Release();
            }
        } catch (Exception ex) {
            LogPushAgainFailed(ex.Message);
        }
    }

    /// <summary>A stop while a start still waits for the settings: the guider does not guide yet, so its own stop would skip it.
    /// True when there was one to end.</summary>
    private async Task<bool> EndStartsWaitingForPushAsync(PHD2Guider guider) {
        if (Volatile.Read(ref _startsWaitingForPush) == 0) {
            return false;
        }
        await guider.EndStartAsync().ConfigureAwait(false);
        return true;
    }

    private bool CalibrationBuildRuns {
        get {
            lock (_gate) {
                return _calibrationBuildInProgress;
            }
        }
    }

    [LoggerMessage(EventId = 4268, Level = LogLevel.Information, Message = "#2439 sending the active profile's settings to the guider again: {Why}")]
    private partial void LogPushAgain(string why);

    [LoggerMessage(EventId = 4269, Level = LogLevel.Warning, Message = "#2439 the guider did not get the active profile's settings this time either: {Why}")]
    private partial void LogPushAgainFailed(string why);
}
