#region "copyright"

/*
    Copyright (c) 2026 Open Astro and the OpenAstro Ara contributors

    This file is part of OpenAstro Ara (forked from N.I.N.A.).

    This Source Code Form is subject to the terms of the Mozilla Public
    License, v. 2.0. If a copy of the MPL was not distributed with this
    file, You can obtain one at http://mozilla.org/MPL/2.0/.
*/

#endregion "copyright"

// CS0067: the IDeviceMediator events below have no headless subscriber — connection lifecycle and
// guide-step consumption are driven through the REST surface + §60.9 WS stream, not these events.
#pragma warning disable CS0067

using Microsoft.Extensions.Logging;
using OpenAstroAra.Astrometry;
using OpenAstroAra.Core.Interfaces;
using OpenAstroAra.Core.Model;
using OpenAstroAra.Equipment.Equipment.MyGuider;
using OpenAstroAra.Equipment.Equipment.MyGuider.PHD2;
using OpenAstroAra.Equipment.Interfaces;
using OpenAstroAra.Equipment.Interfaces.Mediator;
using OpenAstroAra.Server.Contracts;
using System;
using System.Collections.Generic;
using System.Diagnostics.CodeAnalysis;
using System.Threading;
using System.Threading.Tasks;
using PierSide = OpenAstroAra.Core.Enums.PierSide;

namespace OpenAstroAra.Server.Services;

/// <summary>
/// §63 guider-c — <see cref="GuiderService"/> also serves the Sequencer's <see cref="IGuiderMediator"/>,
/// replacing <c>HeadlessGuiderMediator</c>. One singleton backs both the REST <c>IGuiderService</c> and
/// this mediator (per §8.1), so the sequencer's <c>StartGuiding</c>/<c>StopGuiding</c>/<c>Dither</c>
/// instructions drive the live PHD2 guider instead of no-op stubs. <c>GetInfo()</c> reports the live
/// connection state. <c>Connect()</c>/<c>Disconnect()</c>/<c>Rescan()</c> back the sequencer's
/// ConnectEquipment/ReconnectTrigger (#1123): Connect waits on an in-flight §63.3 recovery pass before
/// falling back to the REST connect path.
/// </summary>
public sealed partial class GuiderService : IGuiderMediator {

    // The live guider iff connected, else null — guide ops return false when not connected (the
    // sequencer's attempt policy handles false; it does not expect a throw here).
    private PHD2Guider? MediatorGuider() {
        lock (_gate) {
            return !_disposed && _state == EquipmentConnectionState.Connected ? _guider : null;
        }
    }

    public GuiderInfo GetInfo() {
        lock (_gate) {
            var connected = !_disposed && _state == EquipmentConnectionState.Connected && _guider is not null;
            return new GuiderInfo {
                Connected = connected,
                Guiding = connected && IsGuidingState(_guider!.State),
                Name = connected ? "PHD2" : string.Empty,
                DeviceId = connected ? "PHD2_Single" : string.Empty,
                PixelScale = connected ? _guider!.PixelScale : 0,
                // #1123 — StartGuiding(ForceCalibration) validates against this; PHD2 can clear it.
                CanClearCalibration = connected && _guider!.CanClearCalibration,
                // #1228 — PHD2 supports lock-position shifting; nothing validates on it today, but the
                // info should not contradict the device.
                CanSetShiftRate = connected && _guider!.CanSetShiftRate,
            };
        }
    }

    /// <summary>#1364 — the profile's guider-advanced block for every push; handed to each new guider
    /// connection. Program.cs wires it to the profile store; null pushes none.</summary>
    public Func<OpenAstroAra.Equipment.Equipment.MyGuider.PHD2.GuiderAdvancedSettings?>? AdvancedSettings { get; set; }

    // ── Guider ops drive the live device ───────────────────────────────────────────────────────────
    /// <summary>Every guiding (re)start goes through here: a Dither's restart, guiding restore, star-lost recovery,
    /// a slew's resume and the flip's resume as well as a run's Start Guiding. Without a forced calibration it keeps
    /// the Guiding step's rule (<see cref="StartGuidingOnThisPierSide"/>): tonight's calibration is reused unless the
    /// guide rig changed, an off-axis guider turned, or it is from the other pier side while the flip's
    /// Dec direction is unknown.</summary>
    public Task<bool> StartGuiding(bool forceCalibration, IProgress<ApplicationStatus> progress, CancellationToken token) =>
        forceCalibration
            ? StartGuidingAndKeepCalibrationAsync(forceCalibration: true, StartAskedNow(), progress, token)
            : StartGuidingOnThisPierSide(forceCalibration: false, progress, token);

    /// <summary>The guider's own start: no reuse rule.</summary>
    /// <param name="asked"><see cref="StartAskedNow"/> from when the start was asked for.</param>
    /// <param name="leaveGuidingAlone"><see cref="LeavesGuidingAlone"/>.</param>
    private async Task<bool> StartGuidingCore(bool forceCalibration, (PHD2Guider Guider, int StartsEnded)? asked,
            IProgress<ApplicationStatus> progress, CancellationToken token, bool leaveGuidingAlone = false) {
        var guider = MediatorGuider();
        if (guider is null) {
            return false;
        }
        // #2067 — a stop of the mount during the preparation, here or in the caller, ends this start too.
        var startsEnded = asked is { } before && before.Guider == guider ? before.StartsEnded : guider.StartsEnded;
        ThrowIfOutOfStep("A run's Start Guiding");
        NoteGuidingStartForRmsWindow();
        await Custody.TakeForGuidingAsync(this, token).ConfigureAwait(false);
        if (await guider.StartGuiding(forceCalibration, startsEnded, progress ?? _noProgress, token, leaveGuidingAlone).ConfigureAwait(false)) {
            return true;
        }
        await DropCalibrationThatNoLongerFitsAsync().ConfigureAwait(false);
        return false;
    }

    /// <summary>NINA's rule: a plan or a flip that asks for a new calibration leaves a guider alone that guides. A run that was
    /// paused while the guider calibrated asks again after Resume. Ara keeps it to a calibration of tonight that still fits
    /// (#2361).</summary>
    private bool LeavesGuidingAlone() => CalibrationTonightStale() is null;

    private (PHD2Guider Guider, int StartsEnded)? StartAskedNow() => MediatorGuider() is { } guider ? (guider, guider.StartsEnded) : null;

    private int _panelStarts; // starts asked for on the panel and not ended yet

    public bool IsStartingGuiding => Volatile.Read(ref _panelStarts) > 0 || MediatorGuider()?.IsStartingGuiding == true;

    public void EndStartAfterMountStop() {
        if (MediatorGuider() is { } guider) {
            _ = Task.Run(() => EndStartQuietlyAsync(guider), CancellationToken.None);
        }
    }

    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "Best effort beside a stop of the mount, which must not wait for the guider. Log-and-recover boundary.")]
    private async Task EndStartQuietlyAsync(PHD2Guider guider) {
        try {
            await guider.EndStartAsync().ConfigureAwait(false);
        } catch (Exception ex) {
            LogStartNotEnded(ex);
        }
    }

    [LoggerMessage(Level = LogLevel.Warning, Message = "The mount was stopped, but the start of guiding could not be ended")]
    private partial void LogStartNotEnded(Exception ex);

    internal Func<DateTimeOffset> CalibrationNightClock { get; set; } = () => DateTimeOffset.UtcNow;

    private const string CalibrationFailedEvent = "guider.calibration.failed";

    public async Task<bool> RecalibrateAndGuide(IProgress<ApplicationStatus> progress, CancellationToken token) {
        var asked = StartAskedNow();
        // #2360 — read before the guider calibrates, because a calibration that completes changes the answer.
        if (CalibrationTonightStale() is { } stale and not NoneTonight) {
            LogCalibrationTonightStale(stale);
            // No way back to the earlier one. The second ask reads the rule again: a calibration that completed before
            // its start failed is good.
            return await CalibrateForTonightAsync(asked, progress, token).ConfigureAwait(false)
                || (!LastStartEndedForGood && !token.IsCancellationRequested
                    && await StartGuidingOnThisPierSide(forceCalibration: false, asked, progress, token).ConfigureAwait(false));
        }
        if (await StartGuidingCore(forceCalibration: true, asked, progress, token, LeavesGuidingAlone()).ConfigureAwait(false)) {
            NoteCalibrationOfTheStart();
            await RecordCalibrationOutcomeQuietlyAsync(failed: false).ConfigureAwait(false);
            return true;
        }
        // The guider erased its calibration before it calibrated, so the earlier one has to be put back first. Not after
        // a stop: whoever stopped the guider does not want it guiding.
        var guider = MediatorGuider();
        if (guider is null || guider.LastStartFailure == GuiderStartFailure.Stopped
            || CalibrationSideMisleadsTheGuider() // #1134: on that one the guider would guide the wrong way
            || !await guider.RestoreCalibrationAsync(token).ConfigureAwait(false)
            // The calibration just put back, as it is: the rule would only calibrate again.
            || !await StartGuidingCore(forceCalibration: false, asked, progress, token).ConfigureAwait(false)) {
            return false;
        }
        ForgetMeasuredCalibration(); // the guider holds the one put back, which Ara did not see measured
        await RecordCalibrationOutcomeQuietlyAsync(failed: true).ConfigureAwait(false);
        return true;
    }

    /// <summary>The Checklist's Guiding step: tonight's calibration (the step's, or the night's first start's) is
    /// reused while the guide rig is the same and an off-axis guider has not turned; otherwise the guider
    /// calibrates again here. Only the night's first calibration may fall back to an earlier one when it fails.</summary>
    public async Task<bool> StartGuidingCalibratedTonight(IProgress<ApplicationStatus> progress, CancellationToken token) {
        if (CalibrationTonightStale() is not { } stale) {
            return await StartGuidingOnThisPierSide(forceCalibration: false, progress, token).ConfigureAwait(false);
        }
        if (stale == NoneTonight) {
            return await RecalibrateAndGuide(progress, token).ConfigureAwait(false);
        }
        // #2360 — asked once: the run's Start Guiding asks a second time itself.
        LogCalibrationTonightStale(stale);
        return await CalibrateForTonightAsync(progress, token).ConfigureAwait(false);
    }

    /// <summary>#1589 field report — the mount's side of the pier, "East" or "West"; null when it is unknown or
    /// the mount is not connected. <see cref="ReadPierSidesFrom"/> wires it to the telescope.</summary>
    public Func<string?>? MountPierSide { get; set; }

    /// <summary>#1134 — the same as the mount's driver reports it. The guider asks the driver itself, stores its
    /// calibration under this side and turns it over when this side changes.</summary>
    public Func<string?>? DriverPierSide { get; set; }

    // #1134 — the guider's last completed calibration was made while the driver named the wrong side, so the guider keeps
    // it under that side: right until the mount flips, wrong from then on. Not forgotten when the guider's link drops: its
    // profile still holds the calibration. Guarded by _gate.
    private bool _calibrationUnderTheWrongSide;

    internal void ReadPierSidesFrom(Func<TelescopeService?> mount) {
        static string? Name(PierSide? side) => side switch {
            PierSide.pierEast => "East",
            PierSide.pierWest => "West",
            _ => null,
        };
        MountPierSide = () => mount()?.GetInfo() is { Connected: true } t ? Name(t.SideOfPier) : null;
        DriverPierSide = () => Name(mount()?.DriverSideOfPier);
    }

    // A driver that works its side out from the hour angle, on a mount held past the meridian without its flip.
    private bool PierSideNotAsTheDriverSays() =>
        MountPierSide?.Invoke() is { } mount && DriverPierSide?.Invoke() is { } driver && mount != driver;

    // True when the guider would guide the wrong way on the calibration it holds, whatever is known of the Dec direction:
    // it turns it over with the mount unflipped, or does not with the mount flipped.
    private bool CalibrationSideMisleadsTheGuider() {
        lock (_gate) {
            if (_calibrationUnderTheWrongSide) {
                return true;
            }
        }
        return PierSideNotAsTheDriverSays();
    }

    // The guider turns a calibration over when the driver's side changes. One made while the driver named the same wrong side
    // is right as long as that stands, so a guider that guides on it now guides the right way.
    private bool CalibratedOnTheSideTheDriverNamesNow() {
        lock (_gate) {
            if (!_calibrationUnderTheWrongSide) {
                return false;
            }
        }
        return PierSideNotAsTheDriverSays();
    }

    /// <summary>#1589 field report (2026-12-12): a park and return left the mount on the East side with a West
    /// calibration. The guider's "Meridian flip reverses Dec" was off, so it flipped the calibration wrong and
    /// Dec ran away at full pulses. A calibration from the other side is never reused: the guider calibrates
    /// again. If that fails the run does not fall back to the other side's calibration.</summary>
    /// <para>The Checklist's Guiding step (2026-12-18): once a flip has taught Ara whether it reverses Dec on this
    /// mount (<c>CalFlipRequiresDecFlip</c>), the guider flips the calibration itself and the other side's is reused.
    /// A calibration made tonight is not reused after the guide rig changed or an off-axis guider turned.</para>
    /// <para>#1134: none is reused while the mount is not on the side its driver names, nor the one made then.</para>
    public Task<bool> StartGuidingOnThisPierSide(bool forceCalibration, IProgress<ApplicationStatus> progress, CancellationToken token) =>
        StartGuidingOnThisPierSide(forceCalibration, StartAskedNow(), progress, token); // asked: before the guider is asked for its calibration

    private async Task<bool> StartGuidingOnThisPierSide(bool forceCalibration, (PHD2Guider Guider, int StartsEnded)? asked,
            IProgress<ApplicationStatus> progress, CancellationToken token) {
        if (!forceCalibration && CalibrationTonightStale() is { } stale and not NoneTonight) {
            LogCalibrationTonightStale(stale);
            return await CalibrateForTonightAsync(asked, progress, token).ConfigureAwait(false);
        }
        if (!forceCalibration && CalibrationSideMisleadsTheGuider()) {
            LogCalibrationSideMisleads();
            return await CalibrateForTonightAsync(asked, progress, token,
                LeavesGuidingAlone() && CalibratedOnTheSideTheDriverNamesNow()).ConfigureAwait(false);
        }
        if (!forceCalibration && await CalibrationSideAsync(token).ConfigureAwait(false) is { } calSide
            && MountPierSide?.Invoke() is { } mountSide && calSide != mountSide && FlipDecDirectionUnknown()) {
            LogCalibrationFromOtherPierSide(calSide, mountSide);
            return await CalibrateForTonightAsync(asked, progress, token).ConfigureAwait(false);
        }
        return await StartGuidingAndKeepCalibrationAsync(forceCalibration, asked, progress, token).ConfigureAwait(false);
    }

    private async Task<bool> StartGuidingAndKeepCalibrationAsync(bool forceCalibration, (PHD2Guider Guider, int StartsEnded)? asked,
            IProgress<ApplicationStatus> progress, CancellationToken token) {
        if (!await StartGuidingCore(forceCalibration, asked, progress, token, LeavesGuidingAlone()).ConfigureAwait(false)) {
            return false;
        }
        KeepTonightsCalibration();
        return true;
    }

    /// <summary>Calibrate again and guide; a failed calibration does not fall back to the earlier one (#1589).</summary>
    internal Task<bool> CalibrateForTonightAsync(IProgress<ApplicationStatus> progress, CancellationToken token) =>
        CalibrateForTonightAsync(StartAskedNow(), progress, token);

    private async Task<bool> CalibrateForTonightAsync((PHD2Guider Guider, int StartsEnded)? asked, IProgress<ApplicationStatus> progress,
            CancellationToken token, bool leaveGuidingAlone = false) {
        if (!await StartGuidingCore(forceCalibration: true, asked, progress, token, leaveGuidingAlone).ConfigureAwait(false)) {
            return false;
        }
        NoteCalibrationOfTheStart();
        await RecordCalibrationOutcomeQuietlyAsync(failed: false).ConfigureAwait(false);
        return true;
    }

    private void NoteCalibrationOfTheStart() {
        if (MediatorGuider()?.LastStartFoundItGuiding == true) {
            KeepTonightsCalibration(); // nothing was calibrated now
        } else {
            RecordCalibratedTonight();
        }
    }

    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "A read only: when the guider cannot say where its calibration was taken, the start goes on as before. Cancellation is rethrown.")]
    private async Task<string?> CalibrationSideAsync(CancellationToken token) {
        var guider = MediatorGuider();
        if (guider is null) {
            return null;
        }
        try {
            return await guider.GetCalibrationDataAsync(token).ConfigureAwait(false) is { Calibrated: true, PierSide: { } side } ? side : null;
        } catch (OperationCanceledException) when (token.IsCancellationRequested) {
            throw;
        } catch (Exception) {
            return null;
        }
    }

    [LoggerMessage(EventId = 6394, Level = LogLevel.Warning,
        Message = "The mount's driver names another pier side than the one the mount is on, or did when the guider calibrated: calibrating again")]
    private partial void LogCalibrationSideMisleads();

    [LoggerMessage(EventId = 6390, Level = LogLevel.Warning,
        Message = "The guider's calibration was taken on the {CalibrationSide} side of the pier and the mount is on the {MountSide} side: calibrating again")]
    private partial void LogCalibrationFromOtherPierSide(string calibrationSide, string mountSide);

    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "A diagnostics store fault must never undo a guiding start that worked; log-and-recover boundary like the other diagnostic helpers.")]
    private async Task RecordCalibrationOutcomeQuietlyAsync(bool failed) {
        if (failed) {
            await NotifyQuietlyAsync(NotificationSeverity.Warning, "Guider calibration failed",
                "The guider could not calibrate, so it is guiding on its earlier calibration.", CalibrationFailedEvent).ConfigureAwait(false);
        }
        if (_diagnostics is null) {
            return;
        }
        try {
            if (failed) {
                await _diagnostics.CreateEventAsync(
                    new DiagnosticEventDto(Guid.NewGuid(), CalibrationFailedEvent, DiagnosticHealth.Yellow,
                        "The guider could not calibrate, so it is guiding on its earlier calibration.", DateTimeOffset.UtcNow,
                        ClearedUtc: null, AutoActionTaken: true, AutoActionDescription: "Restored the earlier calibration."),
                    recommendedAction: "Check the guide star and the mount's guide output, then calibrate again.",
                    autoCorrectible: false, CancellationToken.None).ConfigureAwait(false);
            } else {
                await _diagnostics.ClearOpenEventsByTypeAsync(CalibrationFailedEvent, DateTimeOffset.UtcNow, CancellationToken.None).ConfigureAwait(false);
            }
        } catch (Exception ex) {
            LogDiagnosticRecordFailed(ex);
        }
    }

    public DateTimeOffset? GuidingStoppedUtc {
        get {
            lock (_gate) {
                return _guidingStoppedUtc;
            }
        }
    }

    public Task<GuiderCalibrationData?> GetCalibration(CancellationToken token) =>
        MediatorGuider()?.GetCalibrationDataAsync(token) ?? Task.FromResult<GuiderCalibrationData?>(null);

    public Task<bool> SetFlipReversesDec(bool reverses, CancellationToken token) =>
        MediatorGuider()?.SetFlipReversesDecAsync(reverses, token) ?? Task.FromResult(false);

    public Task<bool> StopGuiding(CancellationToken token) =>
        MediatorGuider()?.StopGuiding(token) ?? Task.FromResult(false);

    public async Task<bool> Dither(CancellationToken token) {
        var guider = MediatorGuider();
        if (guider is null) {
            // No connected guider: a plain refusal, so the previous dither's verdict can't be read as
            // this one's (the Dither instruction then reports "not connected").
            LastDitherError = "refused";
            LastDitherStartedUnsettled = false;
            return false;
        }
        // "Ara tunes guiding": between frames, before the dither, so the dither's settle absorbs the change.
        await SelfTuneAtDitherPointQuietlyAsync(token).ConfigureAwait(false);
        PrepareDither(guider);
        var sent = await guider.Dither(_noProgress, token).ConfigureAwait(false);
        // #1156 — the sequencer's dither reports its terminal status too (no operation id:
        // nothing was accepted over REST), so the Live tab sees a settle failure as it happens.
        // An abort mid-settle makes Dither() return true with no verdict (WaitForSettling
        // swallows the cancellation) — that is not a settled dither (#1351 r1 note).
        // A refusal carries the guider's own reason when it has one (the dither RPC errored); a plain
        // "refused" means it was not guiding.
        var error = !sent ? (guider.LastSettleError ?? "refused")
            : token.IsCancellationRequested ? "cancelled"
            : guider.LastSettleError;
        var startedUnsettled = false;
        if (sent) {
            lock (_gate) {
                _ditherSettleArcsec = guider.LastDitherSettleArcsec;
            }
        }
        if (sent && error is not null && IsSettleTimeout(error)) {
            // The guider ran out of settle time. Give it one more timeout while it guides; a frame started
            // unsettled is marked so, never started silently (the per-frame guiding record reads the flag).
            switch (await WaitForLateSettleAsync(guider, token).ConfigureAwait(false)) {
                case true:
                    LogDitherSettledLate();
                    error = null;
                    break;
                case false:
                    LogDitherStartedUnsettled(error);
                    startedUnsettled = true;
                    break;
                default:
                    error = "cancelled";
                    break;
            }
        }
        // The verdict is set BEFORE the publish so a publish fault can't leave the previous one in place.
        LastDitherStartedUnsettled = startedUnsettled;
        MarkNextFrameStartedUnsettled(startedUnsettled);
        LastDitherError = error;
        await PublishDitherCompleteAsync(operationId: null, ok: sent && error is null, error).ConfigureAwait(false);
        return sent;
    }

    public string? LastDitherError { get; private set; }

    public bool LastDitherStartedUnsettled { get; private set; }

    /// <summary>How often the second settle wait looks at the guide steps. Internal so tests can shorten it.</summary>
    internal static TimeSpan LateSettlePoll { get; set; } = TimeSpan.FromMilliseconds(250);

    /// <summary>The guider's settle timed out (Ara's own failsafe, or the guider's SettleDone "timed-out").</summary>
    internal static bool IsSettleTimeout(string error) =>
        error == PHD2Guider.SettleTimedOutError
        || error.Contains("timed-out", StringComparison.OrdinalIgnoreCase)
        || error.Contains("timed out", StringComparison.OrdinalIgnoreCase);

    /// <summary>Hands the guider the guiding RMS before the dither (arc-seconds), so the dither can widen its
    /// settle tolerance on a night of poor seeing.</summary>
    private void PrepareDither(PHD2Guider guider) {
        lock (_gate) {
            guider.RecentGuideRmsArcsec = RmsArcsec(ComputeRms(_guideSteps).Total, guider.PixelScale);
        }
    }

    /// <summary>The second settle wait: up to one more settle timeout while the guider guides, done as soon as
    /// the guide error has stayed inside the dither's tolerance for the settle time. True = settled, false =
    /// not (timed out again, or guiding stopped), null = cancelled.</summary>
    private async Task<bool?> WaitForLateSettleAsync(PHD2Guider guider, CancellationToken token) {
        var timeout = TimeSpan.FromSeconds(Math.Max(1, _profileService.ActiveProfile.GuiderSettings.SettleTimeout));
        LogDitherSecondSettleWait((int)timeout.TotalSeconds);
        var deadline = DateTimeOffset.UtcNow + timeout;
        try {
            while (true) {
                lock (_gate) {
                    if (GuidingSettledLocked()) {
                        return true;
                    }
                }
                if (guider.AppState?.State is not "Guiding" || DateTimeOffset.UtcNow >= deadline) {
                    return false;
                }
                await Task.Delay(LateSettlePoll, token).ConfigureAwait(false);
            }
        } catch (OperationCanceledException) {
            return null;
        }
    }

    [LoggerMessage(Level = LogLevel.Information, Message = "Dither: the guider did not settle in time; waiting up to {Seconds} s more while it guides")]
    private partial void LogDitherSecondSettleWait(int seconds);

    [LoggerMessage(Level = LogLevel.Information, Message = "Dither: the guider settled during the second wait")]
    private partial void LogDitherSettledLate();

    [LoggerMessage(Level = LogLevel.Warning, Message = "Dither: still not settled after a second wait ({Error}); the next frame starts unsettled")]
    private partial void LogDitherStartedUnsettled(string error);

    public string? LastStartError => MediatorGuider()?.LastStartError;

    public bool LastStartEndedForGood =>
        MediatorGuider()?.LastStartFailure is GuiderStartFailure.CalibrationFailed or GuiderStartFailure.Stopped;

    public Task<bool> AutoSelectGuideStar(CancellationToken token) =>
        MediatorGuider()?.AutoSelectGuideStar() ?? Task.FromResult(false);

    public Task<bool> ClearCalibration(CancellationToken token) {
        ForgetMeasuredCalibration();
        return MediatorGuider()?.ClearCalibration(token) ?? Task.FromResult(false);
    }

    public Task<bool> SetShiftRate(SiderealShiftTrackingRate shiftTrackingRate, CancellationToken ct) =>
        MediatorGuider()?.SetShiftRate(shiftTrackingRate, ct) ?? Task.FromResult(false);

    public Task<bool> StopShifting(CancellationToken ct) =>
        MediatorGuider()?.StopShifting(ct) ?? Task.FromResult(false);

    // GetLockPosition is sync on the mediator but async on the client; no registered sequence
    // instruction reads it, so return the inert origin rather than a deadlock-prone sync-over-async.
    public LockPosition GetLockPosition() => new(0f, 0f);

    // Mediator-side RMS recording (handle-based): GuiderService.FrameGuiding.cs.

    // ── IDeviceMediator lifecycle (#1123) ──────────────────────────────────────────────────────────

    /// <summary>
    /// The sequencer's connect (ConnectEquipment / ReconnectTrigger). A PHD2 socket drop leaves the
    /// guider in Error with a §63.3 recovery pass already reconnecting in the background, and the
    /// trigger fires in that window. So: wait on the in-flight pass (bounded by the profile's retry
    /// timeout) instead of starting a second one, and only if it ended without reconnecting (a
    /// non-systemd host returns Unsupervised; a failed recovery) fall back to a plain reconnect over
    /// the REST connect path. A pass still running at the deadline is left alone — it keeps owning the
    /// reconnect and its notifications — and the connect reports failure.
    /// </summary>
    public Task<bool> Connect() => Connect(CancellationToken.None);

    /// <summary>
    /// <see cref="Connect()"/> with the sequencer's token (#1228): ConnectEquipment passes its own, so a
    /// Stop/Abort during the wait cancels it instead of waiting out the window. One deadline is fixed at
    /// entry and bounds both the wait on the in-flight pass and the fallback connect, so a pass that ends
    /// without reconnecting cannot start a second full window ("up to the retry timeout" means once).
    /// </summary>
    public async Task<bool> Connect(CancellationToken token) {
        Task? pass;
        lock (_gate) {
            if (_disposed) {
                return false;
            }
            if (_state == EquipmentConnectionState.Connected && _guider is not null) {
                return true;
            }
            pass = _recovering ? _recoveryPassTask : null;
        }
        var (graceSeconds, window) = ReconnectGraceWindow();
        var deadline = DateTimeOffset.UtcNow + window;

        // A loop: a link that drops again while one pass finishes starts the next (#1185).
        while (pass is not null) {
            LogMediatorAwaitingRecovery(graceSeconds);
            // RunRecoveryAsync contains its own faults, so the pass task never faults; WhenAny just
            // bounds the wait. The timer is cancelled once the pass wins so it does not stay armed.
            using var timerCts = CancellationTokenSource.CreateLinkedTokenSource(token);
            var left = deadline - DateTimeOffset.UtcNow;
            var timer = Task.Delay(left > TimeSpan.Zero ? left : TimeSpan.Zero, timerCts.Token);
            var winner = await Task.WhenAny(pass, timer).ConfigureAwait(false);
            if (winner == timer) {
                token.ThrowIfCancellationRequested();
            } else {
                await timerCts.CancelAsync().ConfigureAwait(false);
            }
            lock (_gate) {
                if (_disposed) {
                    return false;
                }
                if (_state == EquipmentConnectionState.Connected && _guider is not null) {
                    return true;
                }
                if (_recovering && winner == timer) {
                    LogMediatorRecoveryStillRunning(graceSeconds);
                    return false;
                }
                pass = _recovering ? _recoveryPassTask : null;
            }
        }

        token.ThrowIfCancellationRequested();
        if (DateTimeOffset.UtcNow >= deadline) {
            // The pass used the whole window: a fallback connect would only run past it in the background.
            return false;
        }
        try {
            // Null host/port keep the profile's target. Never supersede a recovery pass: the mediator
            // isn't the user, and a pass that started after our check must keep running.
            await ConnectCoreAsync(new GuiderConnectRequestDto(null, null), idempotencyKey: null, supersedeRecovery: false)
                .ConfigureAwait(false);
        } catch (ObjectDisposedException) {
            return false;
        }
        return await WaitForConnectSettledAsync(deadline, token).ConfigureAwait(false);
    }

    // Poll the 202-style background connect until it settles (Connected → true; Error/Disconnected →
    // false) or the deadline passes (false; the attempt keeps running and settles on its own).
    private async Task<bool> WaitForConnectSettledAsync(DateTimeOffset deadline, CancellationToken token) {
        while (true) {
            lock (_gate) {
                if (_disposed) {
                    return false;
                }
                if (_state == EquipmentConnectionState.Connected && _guider is not null) {
                    return true;
                }
                if (_state is EquipmentConnectionState.Error or EquipmentConnectionState.Disconnected) {
                    return false;
                }
            }
            if (DateTimeOffset.UtcNow >= deadline) {
                return false;
            }
            await Task.Delay(100, token).ConfigureAwait(false);
        }
    }

    /// <summary>Test seam (#1228): runs between <see cref="Disconnect"/>'s disposed check and the disconnect
    /// call, where a concurrent <see cref="Dispose"/> lands in the race the catch below covers.</summary>
    internal Action? BeforeMediatorDisconnect { get; set; }

    public async Task Disconnect() {
        lock (_gate) {
            if (_disposed) {
                return;
            }
        }
        BeforeMediatorDisconnect?.Invoke();
        try {
            await DisconnectAsync(idempotencyKey: null, CancellationToken.None).ConfigureAwait(false);
        } catch (ObjectDisposedException) {
            // Dispose() landed between the check above and the call (#1228): disposed is disconnected.
        }
    }

    // ARA drives exactly one guider (PHD2 over §63.5). ConnectEquipment only calls Connect() when the
    // profile's guider id is in this list, so report the configured one; "No_Guider" means none.
    public Task<IList<string>> Rescan() {
        var name = _profileService.ActiveProfile.GuiderSettings.GuiderName;
        IList<string> ids = string.IsNullOrWhiteSpace(name) || name == "No_Guider"
            ? new List<string>()
            : new List<string> { name };
        return Task.FromResult(ids);
    }
    public void RegisterHandler(object handler) { }
    public void RegisterConsumer(IGuiderConsumer consumer) { }
    public void RemoveConsumer(IGuiderConsumer consumer) { }
    public void Broadcast(GuiderInfo deviceInfo) { }
    public string Action(string actionName, string actionParameters) => string.Empty;
    public string SendCommandString(string command, bool raw = true) => string.Empty;
    public bool SendCommandBool(string command, bool raw = true) => false;
    public void SendCommandBlind(string command, bool raw = true) { }

    public IDevice GetDevice() =>
        throw new NotSupportedException(
            "GuiderService does not expose a raw IDevice; the Sequencer uses GetInfo()/StartGuiding/StopGuiding/Dither and connection is driven through the REST surface.");

    public event Func<object, EventArgs, Task>? Connected;
    public event Func<object, EventArgs, Task>? Disconnected;
    public event Func<object, EventArgs, Task>? Dithered;
    public event EventHandler<IGuideStep>? GuideEvent;
    public event Func<object, EventArgs, Task>? GuidingStarted;
    public event Func<object, EventArgs, Task>? GuidingStopped;

    [LoggerMessage(EventId = 6339, Level = LogLevel.Information, Message = "Sequencer guider connect: waiting up to {GraceSeconds}s for the in-flight §63.3 recovery")]
    private partial void LogMediatorAwaitingRecovery(int graceSeconds);

    [LoggerMessage(EventId = 6340, Level = LogLevel.Warning, Message = "Sequencer guider connect: §63.3 recovery still running after {GraceSeconds}s; reporting failure and leaving recovery in charge")]
    private partial void LogMediatorRecoveryStillRunning(int graceSeconds);
}
