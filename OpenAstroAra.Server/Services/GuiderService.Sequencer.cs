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
using OpenAstroAra.Core.Model;
using OpenAstroAra.Equipment.Equipment.MyGuider.PHD2;
using OpenAstroAra.Sequencer.Connections;
using OpenAstroAra.Server.Contracts;
using System;
using System.Diagnostics.CodeAnalysis;
using System.Threading;
using System.Threading.Tasks;
using PierSide = OpenAstroAra.Core.Enums.PierSide;

namespace OpenAstroAra.Server.Services;

/// <summary>
/// The guider for the Sequencer (<see cref="IGuiderRole"/>) and for the daemon's own routines (<see cref="IGuiderPort"/>), #1545.
/// One singleton backs both and the REST <c>IGuiderService</c>, so every start, stop and dither drives the one live guider.
/// The starts are methods that answer with a <see cref="GuidingStart"/>; the role's commands throw when one did not work.
/// </summary>
public sealed partial class GuiderService : IGuiderPort {

    private const string NotConnectedText = "the guider is not connected";

    /// <summary>How a start of guiding ended.</summary>
    /// <param name="Reason">Why not, in the guider's own words; null when it gave none.</param>
    /// <param name="EndedForGood">To ask again at once cannot help: its calibration ran and failed, or Ara stopped it.</param>
    /// <param name="NotConnected">There was no guider to ask.</param>
    internal readonly record struct GuidingStart(bool Started, string? Reason = null, bool EndedForGood = false, bool NotConnected = false) {
        internal static GuidingStart Ok => new(true);
        internal static GuidingStart NoGuider => new(false, NotConnectedText, NotConnected: true);
    }

    private static EquipmentRefusedException RefusedNotConnected() => new(EquipmentRefusalCause.NotConnected, NotConnectedText);

    public GuiderReading GetReading() {
        lock (_gate) {
            return new(IsConnectedLocked(), _guidingStoppedUtc);
        }
    }

    public GuiderStatus GetStatus() {
        lock (_gate) {
            return IsConnectedLocked()
                ? new(true, string.IsNullOrEmpty(_guider!.State) ? null : IsGuidingState(_guider.State))
                : default;
        }
    }

    private bool IsConnectedLocked() => !_disposed && _state == EquipmentConnectionState.Connected && _guider is not null;

    /// <summary>#1364 — the profile's guider-advanced block for every push; handed to each new guider
    /// connection. Program.cs wires it to the profile store; null pushes none.</summary>
    public Func<OpenAstroAra.Equipment.Equipment.MyGuider.PHD2.GuiderAdvancedSettings?>? AdvancedSettings { get; set; }

    // ── Guider ops drive the live device ───────────────────────────────────────────────────────────
    public Task StartGuidingAsync(bool forceCalibration, IProgress<ApplicationStatus> progress, CancellationToken ct) =>
        MustStartAsync(TryStartGuidingAsync(forceCalibration, progress, ct), ct);

    public Task StartGuidingCalibratedTonightAsync(IProgress<ApplicationStatus> progress, CancellationToken ct) =>
        MustStartAsync(TryStartCalibratedTonightAsync(progress, ct), ct);

    public Task RecalibrateAndGuideAsync(IProgress<ApplicationStatus> progress, CancellationToken ct) =>
        MustStartAsync(TryRecalibrateAndGuideAsync(progress, ct), ct);

    private static async Task MustStartAsync(Task<GuidingStart> asked, CancellationToken ct) {
        GuidingStart start;
        try {
            start = await asked.ConfigureAwait(false);
        } catch (GuiderOutOfStepException ex) {
            throw new EquipmentRefusedException(EquipmentRefusalCause.Busy, ex.Message);
        }
        if (start.Started) {
            return;
        }
        ct.ThrowIfCancellationRequested(); // the guider refused nothing
        throw start.NotConnected ? RefusedNotConnected() : new GuidingNotStartedException(start.Reason, start.EndedForGood);
    }

    /// <summary>The guider's own start: no reuse rule.</summary>
    /// <param name="asked"><see cref="StartAskedNow"/> from when the start was asked for.</param>
    /// <param name="leaveGuidingAlone"><see cref="LeavesGuidingAlone"/>.</param>
    private async Task<GuidingStart> StartGuidingCore(bool forceCalibration, (PHD2Guider Guider, int StartsEnded)? asked,
            IProgress<ApplicationStatus> progress, CancellationToken token, bool leaveGuidingAlone = false) {
        var guider = ConnectedGuiderOrNull();
        if (guider is null) {
            return GuidingStart.NoGuider;
        }
        // #2067 — a stop of the mount during the preparation, here or in the caller, ends this start too.
        var startsEnded = asked is { } before && before.Guider == guider ? before.StartsEnded : guider.StartsEnded;
        ThrowIfOutOfStep("A run's Start Guiding");
        NoteGuidingStartForRmsWindow();
        await Custody.TakeForGuidingAsync(this, token).ConfigureAwait(false);
        if (await guider.StartGuiding(forceCalibration, startsEnded, progress ?? _noProgress, token, leaveGuidingAlone).ConfigureAwait(false)) {
            Cap?.SawLight(); // it has a guide star
            return GuidingStart.Ok;
        }
        // Read from the guider that was asked, and now: when its link drops, or another start runs, the reason is still this one's.
        var failed = new GuidingStart(false, guider.LastStartError,
            guider.LastStartFailure is GuiderStartFailure.CalibrationFailed or GuiderStartFailure.Stopped);
        KeepTonightsCalibration(); // the guider may have calibrated before the start failed
        await DropCalibrationThatNoLongerFitsAsync().ConfigureAwait(false);
        if (guider.LastStartFailure == GuiderStartFailure.Stopped || token.IsCancellationRequested
                || SeesOnlyBlack is not { } look || !await look(token).ConfigureAwait(false)) {
            return failed;
        }
        Cap?.AskIfStillOn();
        return failed with { Reason = string.IsNullOrWhiteSpace(failed.Reason) ? GuideScopeCap.Question + "."
            : $"{GuideScopeCap.Question}. The guider said: {OpenAstroAra.Sequencer.SequenceItem.Guider.StartGuiding.PlainReason(failed.Reason)}" };
    }

    /// <summary>#2438 — the cap that a person put on the guide scope for the guide darks. Program.cs sets both.</summary>
    internal GuideScopeCap? Cap { get; set; }

    /// <summary>#2438 — asked after a start of guiding that failed: does the guide camera see only black, as behind that cap?</summary>
    internal Func<CancellationToken, Task<bool>>? SeesOnlyBlack { get; set; }

    /// <summary>NINA's rule: a plan or a flip that asks for a new calibration leaves a guider alone that guides. A run that was
    /// paused while the guider calibrated asks again after Resume. Ara keeps it to a calibration of tonight that still fits
    /// (#2361).</summary>
    private bool LeavesGuidingAlone() => CalibrationTonightStale() is null;

    private (PHD2Guider Guider, int StartsEnded)? StartAskedNow() => ConnectedGuiderOrNull() is { } guider ? (guider, guider.StartsEnded) : null;

    private int _panelStarts; // starts asked for on the panel and not ended yet

    public bool IsStartingGuiding =>
        Volatile.Read(ref _panelStarts) > 0 || Volatile.Read(ref _startsWaitingForPush) > 0 || ConnectedGuiderOrNull()?.IsStartingGuiding == true;

    public void EndStartAfterMountStop() {
        if (ConnectedGuiderOrNull() is { } guider) {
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

    internal async Task<GuidingStart> TryRecalibrateAndGuideAsync(IProgress<ApplicationStatus> progress, CancellationToken token) {
        var asked = StartAskedNow();
        await SendOwedSettingsOrRefuseAsync(token).ConfigureAwait(false);
        // #2360 — read before the guider calibrates, because a calibration that completes changes the answer.
        if (CalibrationTonightStale() is { } stale and not NoneTonight) {
            LogCalibrationTonightStale(stale);
            // No way back to the earlier one. The second ask reads the rule again: a calibration that completed before
            // its start failed is good.
            var first = await CalibrateForTonightAsync(asked, progress, token).ConfigureAwait(false);
            return first.Started || first.EndedForGood || token.IsCancellationRequested
                ? first
                : await TryStartGuidingAsync(forceCalibration: false, asked, progress, token).ConfigureAwait(false);
        }
        var calibrated = await StartGuidingCore(forceCalibration: true, asked, progress, token, LeavesGuidingAlone()).ConfigureAwait(false);
        if (calibrated.Started) {
            NoteCalibrationOfTheStart();
            await RecordCalibrationOutcomeQuietlyAsync(failed: false).ConfigureAwait(false);
            return calibrated;
        }
        // The guider erased its calibration before it calibrated, so the earlier one has to be put back first. Not after
        // a stop: whoever stopped the guider does not want it guiding.
        var guider = ConnectedGuiderOrNull();
        if (guider is null || guider.LastStartFailure == GuiderStartFailure.Stopped
            || CalibrationSideMisleadsTheGuider() // #1134: on that one the guider would guide the wrong way
            || !await guider.RestoreCalibrationAsync(token).ConfigureAwait(false)) {
            return calibrated;
        }
        // The calibration just put back, as it is: the rule would only calibrate again.
        var onTheEarlierOne = await StartGuidingCore(forceCalibration: false, asked, progress, token).ConfigureAwait(false);
        if (!onTheEarlierOne.Started) {
            return onTheEarlierOne;
        }
        ForgetMeasuredCalibration(); // the guider holds the one put back, which Ara did not see measured
        await RecordCalibrationOutcomeQuietlyAsync(failed: true).ConfigureAwait(false);
        return onTheEarlierOne;
    }

    /// <summary>The Checklist's Guiding step: tonight's calibration (the step's, or the night's first start's) is
    /// reused while the guide rig is the same and an off-axis guider has not turned; otherwise the guider
    /// calibrates again here. Only the night's first calibration may fall back to an earlier one when it fails.</summary>
    internal async Task<GuidingStart> TryStartCalibratedTonightAsync(IProgress<ApplicationStatus> progress, CancellationToken token) {
        if (CalibrationTonightStale() is not { } stale) {
            return await TryStartGuidingAsync(forceCalibration: false, progress, token).ConfigureAwait(false);
        }
        if (stale == NoneTonight) {
            return await TryRecalibrateAndGuideAsync(progress, token).ConfigureAwait(false);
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
    // profile still holds the calibration. Null = none completed since Ara started: the record in the profile says it (#2355).
    // Guarded by _gate.
    private bool? _calibrationUnderTheWrongSide;

    private bool CalibrationIsUnderTheWrongSide() {
        bool? seen;
        lock (_gate) {
            seen = _calibrationUnderTheWrongSide;
        }
        return seen ?? ReadQuietly(() => _profileStore?.GetCalibrationState())?.GuiderCalibration?.UnderWrongPierSide == true;
    }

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
    private bool CalibrationSideMisleadsTheGuider() => CalibrationIsUnderTheWrongSide() || PierSideNotAsTheDriverSays();

    // The guider turns a calibration over when the driver's side changes. One made while the driver named the same wrong side
    // is right as long as that stands, so a guider that guides on it now guides the right way.
    private bool CalibratedOnTheSideTheDriverNamesNow() => CalibrationIsUnderTheWrongSide() && PierSideNotAsTheDriverSays();

    /// <summary>Every guiding (re)start goes through here: a run's Start Guiding, a Dither's restart, guiding restore, star-lost
    /// recovery, a slew's resume and the flip's resume, and a start from the panel. Without a forced calibration tonight's
    /// calibration is reused unless the guide rig changed, an off-axis guider turned, or it is from the other pier side while
    /// the flip's Dec direction is unknown.
    /// <para>#1589 field report (2026-12-12): a park and return left the mount on the East side with a West
    /// calibration. The guider's "Meridian flip reverses Dec" was off, so it flipped the calibration wrong and
    /// Dec ran away at full pulses. A calibration from the other side is never reused: the guider calibrates
    /// again. If that fails the run does not fall back to the other side's calibration.</para>
    /// <para>The Checklist's Guiding step (2026-12-18): once a flip has taught Ara whether it reverses Dec on this
    /// mount (<c>CalFlipRequiresDecFlip</c>), the guider flips the calibration itself and the other side's is reused.
    /// A calibration made tonight is not reused after the guide rig changed or an off-axis guider turned.</para>
    /// <para>#1134: none is reused while the mount is not on the side its driver names, nor the one made then.</para></summary>
    internal Task<GuidingStart> TryStartGuidingAsync(bool forceCalibration, IProgress<ApplicationStatus> progress, CancellationToken token) =>
        TryStartGuidingAsync(forceCalibration, StartAskedNow(), progress, token); // asked: before the guider is asked for its calibration

    private async Task<GuidingStart> TryStartGuidingAsync(bool forceCalibration, (PHD2Guider Guider, int StartsEnded)? asked,
            IProgress<ApplicationStatus> progress, CancellationToken token) {
        await SendOwedSettingsOrRefuseAsync(token).ConfigureAwait(false);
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
        var start = await StartGuidingCore(forceCalibration, asked, progress, token, LeavesGuidingAlone()).ConfigureAwait(false);
        if (start.Started) {
            KeepTonightsCalibration();
        }
        return start;
    }

    /// <summary>Calibrate again and guide; a failed calibration does not fall back to the earlier one (#1589).</summary>
    internal Task<GuidingStart> CalibrateForTonightAsync(IProgress<ApplicationStatus> progress, CancellationToken token) =>
        CalibrateForTonightAsync(StartAskedNow(), progress, token);

    private async Task<GuidingStart> CalibrateForTonightAsync((PHD2Guider Guider, int StartsEnded)? asked, IProgress<ApplicationStatus> progress,
            CancellationToken token, bool leaveGuidingAlone = false) {
        await SendOwedSettingsOrRefuseAsync(token).ConfigureAwait(false);
        var start = await StartGuidingCore(forceCalibration: true, asked, progress, token, leaveGuidingAlone).ConfigureAwait(false);
        if (start.Started) {
            NoteCalibrationOfTheStart();
            await RecordCalibrationOutcomeQuietlyAsync(failed: false).ConfigureAwait(false);
        }
        return start;
    }

    private void NoteCalibrationOfTheStart() {
        if (ConnectedGuiderOrNull()?.LastStartFoundItGuiding == true) {
            KeepTonightsCalibration(); // nothing was calibrated now
        } else {
            RecordCalibratedTonight();
        }
    }

    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "A read only: when the guider cannot say where its calibration was taken, the start goes on as before. Cancellation is rethrown.")]
    private async Task<string?> CalibrationSideAsync(CancellationToken token) {
        var guider = ConnectedGuiderOrNull();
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

    public Task<GuiderCalibrationData?> GetCalibrationAsync(CancellationToken ct) =>
        ConnectedGuiderOrNull()?.GetCalibrationDataAsync(ct) ?? Task.FromResult<GuiderCalibrationData?>(null);

    public async Task SetDecGuideModeAsync(string mode, CancellationToken ct) {
        var guider = ConnectedGuiderOrNull() ?? throw RefusedNotConnected();
        try {
            await guider.SetDecGuideModeAsync(mode, ct).ConfigureAwait(false);
        } catch (GuiderRpcException ex) {
            throw new SequenceEntityFailedException(ex.Message, ex);
        }
    }

    public async Task SetFlipReversesDecAsync(bool reverses, CancellationToken ct) {
        var guider = ConnectedGuiderOrNull() ?? throw RefusedNotConnected();
        try {
            await guider.SetFlipReversesDecAsync(reverses, ct).ConfigureAwait(false);
        } catch (GuiderRpcException ex) {
            throw new SequenceEntityFailedException(ex.Message, ex);
        }
    }

    public async Task<bool> StopGuidingAsync(CancellationToken ct) {
        var guider = ConnectedGuiderOrNull() ?? throw RefusedNotConnected();
        await EndStartsWaitingForPushAsync(guider).ConfigureAwait(false);
        var stop = await guider.StopGuidingAsync(ct).ConfigureAwait(false);
        if (stop.Outcome is GuiderStopOutcome.Stopped or GuiderStopOutcome.WasNotGuiding) {
            return stop.Outcome == GuiderStopOutcome.Stopped;
        }
        ct.ThrowIfCancellationRequested(); // the wait for the guider's answer was cut short
        throw stop.Outcome switch {
            GuiderStopOutcome.NotConnected => RefusedNotConnected(),
            GuiderStopOutcome.StateNotKnown => new EquipmentRefusedException(EquipmentRefusalCause.NotKnown, stop.Reason!),
            _ => new SequenceEntityFailedException($"the guider did not stop: {stop.Reason}"),
        };
    }

    public async Task<DitherResult> DitherAsync(CancellationToken ct) {
        var guider = ConnectedGuiderOrNull() ?? throw RefusedNotConnected();
        // "Ara tunes guiding": between frames, before the dither, so the dither's settle absorbs the change.
        await SelfTuneAtDitherPointQuietlyAsync(ct).ConfigureAwait(false);
        PrepareDither(guider);
        if (!await guider.Dither(_noProgress, ct).ConfigureAwait(false)) {
            // Read before the publish: a dither from the panel may follow this one.
            var (failure, reason) = (guider.LastDitherFailure, guider.LastSettleError);
            MarkNextFrameStartedUnsettled(false);
            // A plain "refused" means that the guider gave no reason: it was not guiding.
            await PublishDitherCompleteAsync(operationId: null, ok: false, reason ?? "refused").ConfigureAwait(false);
            ct.ThrowIfCancellationRequested();
            throw DitherNotMade(failure, reason);
        }
        // #1156 — the sequencer's dither reports its terminal status too (no operation id:
        // nothing was accepted over REST), so the Live tab sees a settle failure as it happens.
        // An abort mid-settle makes Dither() return true with no verdict (WaitForSettling
        // swallows the cancellation) — that is not a settled dither (#1351 r1 note).
        var error = ct.IsCancellationRequested ? "cancelled" : guider.LastSettleError;
        var startedUnsettled = false;
        lock (_gate) {
            _ditherSettleArcsec = guider.LastDitherSettleArcsec;
        }
        if (error is not null && IsSettleTimeout(error)) {
            // The guider ran out of settle time. Give it one more timeout while it guides; a frame started
            // unsettled is marked so, never started silently (the per-frame guiding record reads the flag).
            switch (await WaitForLateSettleAsync(guider, ct).ConfigureAwait(false)) {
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
        MarkNextFrameStartedUnsettled(startedUnsettled);
        await PublishDitherCompleteAsync(operationId: null, ok: error is null, error).ConfigureAwait(false);
        ct.ThrowIfCancellationRequested();
        return new(error, startedUnsettled);
    }

    private static SequenceEntityFailedException DitherNotMade(GuiderDitherFailure failure, string? reason) => failure switch {
        GuiderDitherFailure.NotConnected => RefusedNotConnected(),
        GuiderDitherFailure.StateNotKnown => new EquipmentRefusedException(EquipmentRefusalCause.NotKnown, "the guider did not say whether it is guiding"),
        GuiderDitherFailure.Busy => new EquipmentRefusedException(EquipmentRefusalCause.Busy, reason!),
        GuiderDitherFailure.Rejected => new SequenceEntityFailedException(reason!),
        _ => new EquipmentRefusedException(EquipmentRefusalCause.NotGuiding, "the guider is not guiding"),
    };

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

    public async Task AutoSelectGuideStarAsync(CancellationToken ct) {
        ct.ThrowIfCancellationRequested();
        var guider = ConnectedGuiderOrNull() ?? throw RefusedNotConnected();
        if (await guider.PickGuideStarAsync().ConfigureAwait(false) is { } reason) {
            throw new SequenceEntityFailedException($"the guider did not pick a guide star: {reason}");
        }
    }

    internal Task<bool> ClearCalibration(CancellationToken token) {
        ForgetMeasuredCalibration();
        return ConnectedGuiderOrNull()?.ClearCalibration(token) ?? Task.FromResult(false);
    }

    // ── Connect (#1123) ────────────────────────────────────────────────────────────────────────────

    /// <summary>
    /// The sequencer's connect (ConnectEquipment / ReconnectTrigger). A PHD2 socket drop leaves the
    /// guider in Error with a §63.3 recovery pass already reconnecting in the background, and the
    /// trigger fires in that window. So: wait on the in-flight pass (bounded by the profile's retry
    /// timeout) instead of starting a second one, and only if it ended without reconnecting (a
    /// non-systemd host returns Unsupervised; a failed recovery) fall back to a plain reconnect over
    /// the REST connect path. A pass still running at the deadline is left alone — it keeps owning the
    /// reconnect and its notifications — and the connect reports failure.
    /// The token is the sequencer's (#1228), so a Stop/Abort during the wait cancels it instead of waiting out the window. One
    /// deadline is fixed at entry and bounds both the wait on the in-flight pass and the fallback connect, so a pass that ends
    /// without reconnecting cannot start a second full window ("up to the retry timeout" means once).
    /// </summary>
    public async Task ConnectAsync(CancellationToken ct) {
        if (await TryConnectAsync(ct).ConfigureAwait(false) is { } reason) {
            throw new SequenceEntityFailedException($"Failed to connect to Guider: {reason}");
        }
    }

    private const string DaemonStops = "the Ara server is stopping";

    // Null when it is connected, else why not.
    private async Task<string?> TryConnectAsync(CancellationToken token) {
        Task? pass;
        lock (_gate) {
            if (_disposed) {
                return DaemonStops;
            }
            if (_state == EquipmentConnectionState.Connected && _guider is not null) {
                return null;
            }
            pass = _recovering ? _recoveryPassTask : null;
        }
        var (graceSeconds, window) = ReconnectGraceWindow();
        var deadline = DateTimeOffset.UtcNow + window;

        // A loop: a link that drops again while one pass finishes starts the next (#1185).
        while (pass is not null) {
            LogConnectAwaitsRecovery(graceSeconds);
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
                    return DaemonStops;
                }
                if (_state == EquipmentConnectionState.Connected && _guider is not null) {
                    return null;
                }
                if (_recovering && winner == timer) {
                    LogConnectRecoveryStillRunning(graceSeconds);
                    return NotInTime(graceSeconds);
                }
                pass = _recovering ? _recoveryPassTask : null;
            }
        }

        token.ThrowIfCancellationRequested();
        if (DateTimeOffset.UtcNow >= deadline) {
            // The pass used the whole window: a fallback connect would only run past it in the background.
            return NotInTime(graceSeconds);
        }
        try {
            // Null host/port keep the profile's target. Never supersede a recovery pass: the sequencer
            // isn't the user, and a pass that started after our check must keep running.
            await ConnectCoreAsync(new GuiderConnectRequestDto(null, null), idempotencyKey: null, supersedeRecovery: false)
                .ConfigureAwait(false);
        } catch (ObjectDisposedException) {
            return DaemonStops;
        }
        return await WaitForConnectSettledAsync(deadline, graceSeconds, token).ConfigureAwait(false);
    }

    // Poll the 202-style background connect until it settles (null = Connected, else why not) or
    // the deadline passes (the attempt keeps running and settles on its own).
    private async Task<string?> WaitForConnectSettledAsync(DateTimeOffset deadline, int graceSeconds, CancellationToken token) {
        while (true) {
            lock (_gate) {
                if (_disposed) {
                    return DaemonStops;
                }
                if (_state == EquipmentConnectionState.Connected && _guider is not null) {
                    return null;
                }
                if (_state is EquipmentConnectionState.Error or EquipmentConnectionState.Disconnected) {
                    return "it did not answer";
                }
            }
            if (DateTimeOffset.UtcNow >= deadline) {
                return NotInTime(graceSeconds);
            }
            await Task.Delay(100, token).ConfigureAwait(false);
        }
    }

    private static string NotInTime(int seconds) => string.Create(System.Globalization.CultureInfo.InvariantCulture, $"it did not come back in {seconds} s");

    [LoggerMessage(EventId = 6339, Level = LogLevel.Information, Message = "Sequencer guider connect: waiting up to {GraceSeconds}s for the in-flight §63.3 recovery")]
    private partial void LogConnectAwaitsRecovery(int graceSeconds);

    [LoggerMessage(EventId = 6340, Level = LogLevel.Warning, Message = "Sequencer guider connect: §63.3 recovery still running after {GraceSeconds}s; reporting failure and leaving recovery in charge")]
    private partial void LogConnectRecoveryStillRunning(int graceSeconds);
}
