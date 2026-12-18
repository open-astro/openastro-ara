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
using OpenAstroAra.Equipment.Interfaces.Mediator;
using OpenAstroAra.Server.Contracts;
using System;
using System.Diagnostics.CodeAnalysis;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Server.Services;

/// <summary>What the Guiding step needs from the rig. The daemon's own <see cref="GuidingTuneRig"/> drives the real
/// mount and guider through their existing paths; tests hand in a fake.</summary>
public interface IGuidingTuneRig {
    /// <summary>The tuning spot now, or the reason there is none.</summary>
    (GuidingTuneSpotDto? Spot, string? Refusal) PickSpot(DateTimeOffset atUtc);
    GuidingTuneRecordDto? CalibrationTonight();
    /// <summary>Null when tonight's calibration may be reused; else why not ("none", "rig", "rotator").</summary>
    string? CalibrationTonightStale();
    string RigKey();
    /// <summary>A person's GoTo (the same path and refusals as the app's Go to), returning once the mount stopped.</summary>
    Task SlewAsync(double raHours, double decDeg, CancellationToken ct);
    Task AbortSlewAsync();
    /// <summary>Calibrate the guider here and guide; false with the guider's reason when it could not.</summary>
    Task<(bool Ok, string? Error)> CalibrateAsync(CancellationToken ct);
    /// <summary>Stop guiding, loop the guide camera and lock on a star, ready for the assistant.</summary>
    Task PrepareAssistantAsync(CancellationToken ct);
    Task<GuidingAssistantStatusDto> StartAssistantAsync(CancellationToken ct);
    Task<GuidingAssistantStatusDto> AssistantStatusAsync(CancellationToken ct);
    Task StopAssistantAsync();
    Task StopGuidingAsync();
}

/// <summary>
/// The Checklist's Guiding step (decided 2026-12-18): one Start runs three parts in a row in the daemon, so a client
/// that drops off does not break it. 1. Move to the tuning spot (<see cref="GuidingTuneSpot"/>) as a person's GoTo,
/// only after the person pressed "Move the mount" (<see cref="GuidingTuneStartRequestDto.MoveConfirmed"/>).
/// 2. Calibrate the guider there; every target tonight reuses it. 3. The Guiding Assistant with its backlash check,
/// on the first night of a guide rig (or when asked); its suggestions then wait for Apply or Not now. Stop ends the
/// part that runs: the slew is aborted, guiding or the assistant stopped.
/// </summary>
public sealed partial class GuidingTuneService : IDisposable {

    public const string Idle = "idle", Moving = "moving", Calibrating = "calibrating", Assistant = "assistant",
        Review = "review", Done = "done", Failed = "failed", Stopped = "stopped";

    /// <summary>The assistant's drift leg, seconds: PHD2's own default.</summary>
    public const double AssistantDurationSec = 600;

    /// <summary>The shortest drift (seconds) whose polar error is kept and shown beside Polar Align: 10 minutes, less 6 s for
    /// the guider's sampling (its elapsed time ends on the last frame before the 600 s mark). A two-minute drift never
    /// counts.</summary>
    public const double MinDriftSeconds = AssistantDurationSec - 6.0;

    private readonly IGuidingTuneRig _rig;
    private readonly IProfileStore? _store;
    private readonly Func<DateTimeOffset> _clock;
    private readonly ILogger _logger;
    private readonly object _gate = new();
    private string _state = Idle;
    private string? _error;
    private bool _assistantThisRun;
    private CancellationTokenSource? _cts;
    private Task _run = Task.CompletedTask;
    private bool _disposed;

    internal TimeSpan PollInterval { get; set; } = TimeSpan.FromSeconds(1);
    /// <summary>The assistant's backlash test runs until the backlash is measured: ten minutes on a mount with a lot of it.</summary>
    internal TimeSpan AssistantTimeout { get; set; } = TimeSpan.FromMinutes(25);

    public GuidingTuneService(IGuidingTuneRig rig, IProfileStore? store, Func<DateTimeOffset>? clock = null, ILogger<GuidingTuneService>? logger = null) {
        _rig = rig ?? throw new ArgumentNullException(nameof(rig));
        _store = store;
        _clock = clock ?? (() => DateTimeOffset.UtcNow);
        _logger = (ILogger?)logger ?? NullLogger.Instance;
    }

    /// <summary>The run in flight (completed when none); tests wait on it.</summary>
    internal Task RunTask {
        get {
            lock (_gate) {
                return _run;
            }
        }
    }

    public bool IsRunning {
        get {
            lock (_gate) {
                return _state is Moving or Calibrating or Assistant;
            }
        }
    }

    /// <summary>The Guiding Assistant's last run on this guide rig, or null when it has none (a new rig, or never).</summary>
    public GuidingTuneRecordDto? AssistantRunOnThisRig() {
        var record = ReadQuietly(() => _store?.GetCalibrationState().GuidingAssistant);
        return record is not null && string.Equals(record.RigKey, _rig.RigKey(), StringComparison.Ordinal) ? record : null;
    }

    /// <summary>Calibrated tonight on this guide rig, and the assistant has run on it: the Preflight line.</summary>
    public bool ReadyTonight() => _rig.CalibrationTonightStale() is null && AssistantRunOnThisRig() is not null;

    public async Task<GuidingTuneDto> GetAsync(CancellationToken ct) {
        string state;
        string? error;
        bool assistantThisRun;
        lock (_gate) {
            state = _state;
            error = _error;
            assistantThisRun = _assistantThisRun;
        }
        var (spot, refusal) = SpotQuietly();
        var lastRun = ReadQuietly(() => _store?.GetCalibrationState().GuidingAssistant);
        var onThisRig = AssistantRunOnThisRig();
        // The assistant's figures and suggestions while it runs and until they are applied or put aside.
        var assistant = state is Assistant or Review ? await AssistantQuietlyAsync(ct).ConfigureAwait(false) : null;
        return new GuidingTuneDto(
            State: state,
            AssistantThisRun: assistantThisRun,
            Spot: spot,
            SpotRefusal: refusal,
            CalibratedTonight: _rig.CalibrationTonight(),
            AssistantLastRun: lastRun,
            AssistantNeeded: onThisRig is null,
            ReadyTonight: _rig.CalibrationTonightStale() is null && onThisRig is not null,
            Error: error,
            Now: ReadNow(),
            Assistant: assistant);
    }

    /// <summary>Start the step. Refused (400) without the person's "Move the mount", (409) while it runs, and (409)
    /// with the reason when there is no tuning spot.</summary>
    public GuidingTuneDto Start(GuidingTuneStartRequestDto request) {
        ArgumentNullException.ThrowIfNull(request);
        if (!request.MoveConfirmed) {
            throw new ArgumentOutOfRangeException(nameof(request), "The step moves the mount: it starts only after Move the mount is pressed.");
        }
        var mode = (request.Assistant ?? "auto").Trim().ToLowerInvariant();
        if (mode is not ("auto" or "always" or "skip")) {
            throw new ArgumentOutOfRangeException(nameof(request), $"assistant must be auto, always or skip, not '{request.Assistant}'.");
        }
        var (spot, refusal) = _rig.PickSpot(_clock());
        if (spot is null) {
            throw new InvalidOperationException(refusal ?? "There is no tuning spot above your horizon now.");
        }
        var withAssistant = mode switch {
            "always" => true,
            "skip" => false,
            _ => AssistantRunOnThisRig() is null,
        };
        lock (_gate) {
            ObjectDisposedException.ThrowIf(_disposed, this);
            if (_state is Moving or Calibrating or Assistant) {
                throw new InvalidOperationException("The Guiding step is already running.");
            }
            _cts?.Dispose();
            _cts = new CancellationTokenSource();
            _state = Moving;
            _error = null;
            _assistantThisRun = withAssistant;
            var token = _cts.Token;
            _run = Task.Run(() => RunAsync(spot, withAssistant, token), CancellationToken.None);
        }
        LogStarted(spot.DecDeg, spot.AltitudeDeg, withAssistant);
        return Snapshot();
    }

    /// <summary>Stop the part that runs. The mount stays where it is.</summary>
    public async Task StopAsync() {
        Task run;
        CancellationTokenSource? cts;
        lock (_gate) {
            if (_state is not (Moving or Calibrating or Assistant)) {
                return;
            }
            cts = _cts;
            run = _run;
        }
        if (cts is not null) {
            await cts.CancelAsync().ConfigureAwait(false);
        }
        await run.ConfigureAwait(false);
    }

    /// <summary>Apply or Not now closed the assistant's suggestions: the step is done.</summary>
    public void Finish() {
        lock (_gate) {
            if (_state == Review) {
                _state = Done;
            }
        }
    }

    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "The step's own boundary: any fault of the mount or the guider ends the step as failed with its reason, never the daemon.")]
    private async Task RunAsync(GuidingTuneSpotDto spot, bool withAssistant, CancellationToken ct) {
        var part = Moving;
        try {
            await _rig.SlewAsync(spot.RaHours, spot.DecDeg, ct).ConfigureAwait(false);
            part = Set(Calibrating);
            var (ok, error) = await _rig.CalibrateAsync(ct).ConfigureAwait(false);
            if (!ok) {
                End(Failed, StartGuidingPlain(error));
                return;
            }
            if (!withAssistant) {
                End(Done, null);
                return;
            }
            part = Set(Assistant);
            await _rig.PrepareAssistantAsync(ct).ConfigureAwait(false);
            var status = await _rig.StartAssistantAsync(ct).ConfigureAwait(false);
            var deadline = _clock() + AssistantTimeout;
            while (status.State is not ("done" or "failed")) {
                if (_clock() > deadline) {
                    await _rig.StopAssistantAsync().ConfigureAwait(false);
                    End(Failed, "The Guiding Assistant did not finish in time.");
                    return;
                }
                await Task.Delay(PollInterval, ct).ConfigureAwait(false);
                status = await _rig.AssistantStatusAsync(ct).ConfigureAwait(false);
            }
            if (status.State == "failed") {
                End(Failed, status.Error ?? "The Guiding Assistant failed.");
                return;
            }
            RecordAssistantRun(spot.DecDeg, status);
            End(Review, null);
        } catch (OperationCanceledException) when (ct.IsCancellationRequested) {
            await UndoQuietlyAsync(part).ConfigureAwait(false);
            End(Stopped, null);
        } catch (Exception ex) {
            await UndoQuietlyAsync(part).ConfigureAwait(false);
            LogFailed(part, ex);
            End(Failed, ex.Message);
        }
    }

    private static string StartGuidingPlain(string? error) =>
        string.IsNullOrWhiteSpace(error) ? "The guider could not calibrate." : OpenAstroAra.Sequencer.SequenceItem.Guider.StartGuiding.PlainReason(error);

    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "Best effort after a Stop or a fault: the step ends either way, and a failed abort is logged.")]
    private async Task UndoQuietlyAsync(string part) {
        try {
            switch (part) {
                case Moving:
                    await _rig.AbortSlewAsync().ConfigureAwait(false);
                    break;
                case Calibrating:
                    await _rig.StopGuidingAsync().ConfigureAwait(false);
                    break;
                case Assistant:
                    await _rig.StopAssistantAsync().ConfigureAwait(false);
                    break;
            }
        } catch (Exception ex) {
            LogUndoFailed(part, ex);
        }
    }

    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "A profile-store fault only means the assistant runs again next night.")]
    private void RecordAssistantRun(double decDeg, GuidingAssistantStatusDto status) {
        if (_store is null) {
            return;
        }
        try {
            var now = _clock();
            var record = new GuidingTuneRecordDto(now, _rig.RigKey(), DecDeg: decDeg);
            var prior = _store.GetCalibrationState().GuidingAssistant;
            record = WithDrift(record, status, now, decDeg) ?? (prior is { DriftPolarErrorArcmin: not null } p
                // A short run keeps the last long run's drift: only 10 minutes or more say something about the polar axis.
                ? record with {
                    DriftPolarErrorArcmin = p.DriftPolarErrorArcmin, DriftPolarLowerBound = p.DriftPolarLowerBound,
                    DriftSeconds = p.DriftSeconds, DriftAtUtc = p.DriftAtUtc ?? p.AtUtc, DriftDecDeg = p.DriftDecDeg ?? p.DecDeg,
                }
                : record);
            _store.PutCalibrationState(_store.GetCalibrationState() with { GuidingAssistant = record });
        } catch (Exception ex) {
            LogUndoFailed("record", ex);
        }
    }

    /// <summary>The record with the assistant's drift-based polar error, when the drift ran <see cref="MinDriftSeconds"/>
    /// or more and the guider gave one; null otherwise.</summary>
    internal static GuidingTuneRecordDto? WithDrift(GuidingTuneRecordDto record, GuidingAssistantStatusDto status, DateTimeOffset at, double decDeg) {
        ArgumentNullException.ThrowIfNull(record);
        ArgumentNullException.ThrowIfNull(status);
        return status is { PolarAlignErrorArcmin: double error, ElapsedSec: double seconds }
                && double.IsFinite(error) && error >= 0 && seconds >= MinDriftSeconds
            ? record with {
                DriftPolarErrorArcmin = error, DriftPolarLowerBound = status.PolarAlignErrorIsLowerBound,
                DriftSeconds = seconds, DriftAtUtc = at, DriftDecDeg = decDeg,
            }
            : null;
    }

    private string Set(string state) {
        lock (_gate) {
            _state = state;
        }
        return state;
    }

    private void End(string state, string? error) {
        lock (_gate) {
            _state = state;
            _error = error;
        }
        LogEnded(state, error);
    }

    private GuidingTuneDto Snapshot() {
        lock (_gate) {
            return new GuidingTuneDto(_state, _assistantThisRun, null, null, null, null, false, false, _error, ReadNow(), null);
        }
    }

    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "A read for the screen: no spot to offer is the answer when the profile cannot be read.")]
    private (GuidingTuneSpotDto?, string?) SpotQuietly() {
        try {
            return _rig.PickSpot(_clock());
        } catch (Exception ex) {
            return (null, ex.Message);
        }
    }

    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "A read for the screen: a guider that does not answer shows no figures.")]
    private async Task<GuidingAssistantStatusDto?> AssistantQuietlyAsync(CancellationToken ct) {
        try {
            return await _rig.AssistantStatusAsync(ct).ConfigureAwait(false);
        } catch (Exception ex) when (ex is not OperationCanceledException) {
            return null;
        }
    }

    private GuidingTuneNowDto ReadNow() {
        var phd2 = ReadQuietly(() => _store?.GetPhd2Settings());
        var advanced = ReadQuietly(() => _store?.GetGuiderAdvancedSettings());
        return new GuidingTuneNowDto(
            ExposureMs: phd2 is { GuideExposureMs: > 0 } ? phd2.GuideExposureMs : null,
            MinMoveRaPx: phd2?.MinimumMove,
            MinMoveDecPx: phd2 is null ? null : phd2.DecMinimumMove ?? phd2.MinimumMove,
            DecGuideMode: phd2?.DecGuideMode,
            BacklashEnabled: advanced?.BacklashEnabled,
            BacklashPulseMs: advanced?.BacklashPulseMs,
            DecAlgorithm: advanced?.DecAlgorithm,
            DitherRaOnly: advanced?.DitherRaOnly);
    }

    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "A read for the screen: a profile-store fault shows nothing rather than failing the read.")]
    private static T? ReadQuietly<T>(Func<T?> read) where T : class {
        try {
            return read();
        } catch (Exception) {
            return null;
        }
    }

    public void Dispose() {
        lock (_gate) {
            if (_disposed) {
                return;
            }
            _disposed = true;
            _cts?.Cancel();
            _cts?.Dispose();
            _cts = null;
        }
    }

    [LoggerMessage(EventId = 6395, Level = LogLevel.Information,
        Message = "Guiding step started: tuning spot Dec {DecDeg}°, {AltitudeDeg}° up; Guiding Assistant {WithAssistant}")]
    private partial void LogStarted(double decDeg, double altitudeDeg, bool withAssistant);

    [LoggerMessage(EventId = 6396, Level = LogLevel.Information, Message = "Guiding step ended: {State} {Error}")]
    private partial void LogEnded(string state, string? error);

    [LoggerMessage(EventId = 6397, Level = LogLevel.Warning, Message = "Guiding step failed while {Part}")]
    private partial void LogFailed(string part, Exception ex);

    [LoggerMessage(EventId = 6398, Level = LogLevel.Warning, Message = "Guiding step: could not end {Part} cleanly")]
    private partial void LogUndoFailed(string part, Exception ex);
}

/// <summary>The rig's side of the Guiding step: the person's GoTo through the Telescope service (Move Admission's
/// person row, record 0026), and the guider's own calibration and Guiding Assistant paths.</summary>
public sealed class GuidingTuneRig : IGuidingTuneRig {
    private readonly GuiderService _guider;
    private readonly IGuiderLiveService _live;
    private readonly ITelescopeService _telescope;
    private readonly IProfileStore _store;

    /// <summary>How long a GoTo may take before the step gives up on it.</summary>
    internal static readonly TimeSpan SlewTimeout = TimeSpan.FromMinutes(5);

    public GuidingTuneRig(GuiderService guider, IGuiderLiveService live, ITelescopeService telescope, IProfileStore store) {
        _guider = guider ?? throw new ArgumentNullException(nameof(guider));
        _live = live ?? throw new ArgumentNullException(nameof(live));
        _telescope = telescope ?? throw new ArgumentNullException(nameof(telescope));
        _store = store ?? throw new ArgumentNullException(nameof(store));
    }

    public (GuidingTuneSpotDto? Spot, string? Refusal) PickSpot(DateTimeOffset atUtc) {
        var mode = ((IMountMotionControl)_telescope).MountAlignmentMode;
        return GuidingTuneSpot.Pick(_store.GetSiteSettings(), atUtc,
            c => MoveAdmission.LimitRefusal(MoveAsker.Person, _store, c, mode, null, atUtc) is null,
            c => HorizonGuard.TargetBelowHorizon(_store, c, null, atUtc) is null);
    }

    public GuidingTuneRecordDto? CalibrationTonight() => _guider.CalibrationTonight();
    public string? CalibrationTonightStale() => _guider.CalibrationTonightStale();
    public string RigKey() => _guider.CurrentRigKey();

    public async Task SlewAsync(double raHours, double decDeg, CancellationToken ct) {
        await _telescope.SlewAsync(new SlewRequestDto(raHours, decDeg), idempotencyKey: null, ct).ConfigureAwait(false);
        // The GoTo is accepted at once and sent after guiding stopped: wait for the mount to start, then to stop.
        var started = DateTimeOffset.UtcNow;
        var seenSlewing = false;
        while (true) {
            await Task.Delay(TimeSpan.FromSeconds(1), ct).ConfigureAwait(false);
            var slewing = await _telescope.ReadSlewingNowAsync(ct).ConfigureAwait(false);
            var waited = DateTimeOffset.UtcNow - started;
            if (slewing == true) {
                seenSlewing = true;
            } else if (slewing == false && (seenSlewing || waited > TimeSpan.FromSeconds(5))) {
                return;
            }
            if (waited > SlewTimeout) {
                throw new TimeoutException("The mount did not reach the tuning spot in time.");
            }
        }
    }

    public Task AbortSlewAsync() => _telescope.AbortSlewAsync(CancellationToken.None);

    public async Task<(bool Ok, string? Error)> CalibrateAsync(CancellationToken ct) {
        var ok = await _guider.CalibrateForTonightAsync(new Progress<OpenAstroAra.Core.Model.ApplicationStatus>(), ct).ConfigureAwait(false);
        return (ok, ok ? null : _guider.LastStartError);
    }

    public async Task PrepareAssistantAsync(CancellationToken ct) {
        // The assistant measures the star drifting freely: guiding must stop, the camera keep looping on a star.
        await _guider.StopGuiding(ct).ConfigureAwait(false);
        await _live.LoopAsync(ct).ConfigureAwait(false);
        Exception? last = null;
        for (var attempt = 0; attempt < 5; attempt++) {
            await Task.Delay(TimeSpan.FromSeconds(2), ct).ConfigureAwait(false);
            try {
                await _live.FindStarAsync(ct).ConfigureAwait(false);
                return;
            } catch (Exception ex) when (ex is not OperationCanceledException) {
                last = ex;
            }
        }
        throw new InvalidOperationException("The guider found no star for the Guiding Assistant.", last);
    }

    public Task<GuidingAssistantStatusDto> StartAssistantAsync(CancellationToken ct) =>
        _live.StartGuidingAssistantAsync(GuidingTuneService.AssistantDurationSec, measureBacklash: true, ct);

    public Task<GuidingAssistantStatusDto> AssistantStatusAsync(CancellationToken ct) => _live.GetGuidingAssistantAsync(ct);

    public Task StopAssistantAsync() => _live.StopGuidingAssistantAsync(CancellationToken.None);

    public Task StopGuidingAsync() => _guider.StopGuiding(CancellationToken.None);
}
