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
using OpenAstroAra.Core.Model;
using OpenAstroAra.Equipment.Interfaces.Mediator;
using OpenAstroAra.Server.Contracts;
using OpenAstroAra.Server.Contracts.Refusals;
using System;
using System.Collections.Generic;
using System.Diagnostics.CodeAnalysis;
using System.Linq;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Server.Services;

/// <summary>What the Guiding step needs from the rig. The daemon's own <see cref="GuidingTuneRig"/> drives the real
/// mount and guider through their existing paths; tests hand in a fake.</summary>
public interface IGuidingTuneRig {
    /// <summary>#1871 — why the guider has no guide camera now (a <see cref="GuideCameraLoss"/> code); null while it is there.</summary>
    string? GuideCameraLost => null;
    /// <summary>The tuning spot now, or the reason there is none.</summary>
    (GuidingTuneSpotDto? Spot, string? Refusal) PickSpot(DateTimeOffset atUtc);
    GuidingTuneRecordDto? CalibrationTonight();
    /// <summary>Null when tonight's calibration may be reused; else why not ("none", "rig", "rotator").</summary>
    string? CalibrationTonightStale();
    string RigKey();
    /// <summary>#2503 — throws the refusal that <see cref="SlewAsync"/> would get now because a plan or another routine holds
    /// the mount. Asked before the step starts.</summary>
    void ThrowIfMountHeld();
    /// <summary>A person's GoTo (the same path and refusals as the app's Go to), returning once the mount stopped. It aborts
    /// its own slew when it is cancelled or the mount does not arrive, and never another's: after a refusal, a stop or a newer
    /// move the mount is not touched (#2503). <paramref name="takenOver"/>: <see cref="IHeldSlew.AbortAsync"/>.</summary>
    Task SlewAsync(double raHours, double decDeg, CancellationToken ct, CancellationToken takenOver);
    /// <summary>Item L — the ADR 0022 <c>mount-position-unverified</c> refusal a person's GoTo would get now, or null when
    /// the mount's position may be trusted. Asked before the step starts, so the app can ask "Is the mount at Home?".</summary>
    Task<RefusalException?> PositionUnverifiedRefusalAsync(CancellationToken ct) => Task.FromResult<RefusalException?>(null);
    /// <summary>Calibrate the guider here and guide; false with the guider's reason when it could not.</summary>
    Task<(bool Ok, string? Error)> CalibrateAsync(CancellationToken ct);
    /// <summary>Stop guiding, loop the guide camera and lock on a star, ready for the assistant.</summary>
    Task PrepareAssistantAsync(CancellationToken ct);
    Task<GuidingAssistantStatusDto> StartAssistantAsync(CancellationToken ct);
    Task<GuidingAssistantStatusDto> AssistantStatusAsync(CancellationToken ct);
    Task StopAssistantAsync();
    Task StopGuidingAsync();

    /// <summary>The guide camera's pixel size (µm, unbinned), the guide focal length (mm) and the binning it runs at;
    /// null when they are not known.</summary>
    Task<GuideOptics?> ReadGuideOpticsAsync(CancellationToken ct);
    /// <summary>Asked before every binning switch (<see cref="GuideDarksService.BeforeSwitchAsync"/>): true when guide
    /// darks match this binning and exposure, and puts them in place. False keeps the binning; a dark build waits.</summary>
    Task<bool> AllowGuideSwitchAsync(int binning, int exposureMs, CancellationToken ct);
    Task SetGuideBinningAsync(int binning, CancellationToken ct);
    /// <summary>The mount's guide rates as fractions of sidereal, and whether Ara may set them; null when it does not say.</summary>
    Task<GuideRateReading?> ReadGuideRatesAsync(CancellationToken ct);
    /// <summary>Set both guide rates to this fraction of sidereal; false when the mount refused.</summary>
    Task<bool> SetGuideRatesAsync(double siderealFraction, CancellationToken ct);
    /// <summary>How many steps the calibration just made per direction, and the guider's step length; null when unknown.</summary>
    Task<CalibrationStepCount?> ReadCalibrationStepsAsync(CancellationToken ct);
    /// <summary>The guider's calibration step (ms) and calibration distance (px) now; null where it does not say.</summary>
    Task<(int? StepMs, int? DistancePx)> ReadCalibrationSetupAsync(CancellationToken ct) => Task.FromResult<(int?, int?)>((null, null));
    /// <summary>Set the guider's calibration step, ms; it takes it with its equipment released and reconnected, as a binning.</summary>
    Task SetCalibrationStepMsAsync(int ms, CancellationToken ct) => Task.CompletedTask;
    /// <summary>The guider's stored calibration: its RA rate (px/s) and the declination it was made at; null when it
    /// holds none.</summary>
    Task<(double RaRatePxPerSec, double? DecDeg)?> ReadLastCalibrationRateAsync(CancellationToken ct) =>
        Task.FromResult<(double, double?)?>(null);
    /// <summary>The guide star's SNR now; null when the guider does not say.</summary>
    Task<double?> ReadStarSnrAsync(CancellationToken ct);
    /// <summary>The guider's own advanced settings now (for values the profile leaves to the guider); null when not known.</summary>
    Task<GuiderAdvancedSettingsDto?> ReadGuiderAdvancedAsync(CancellationToken ct);
    /// <summary>Apply the named Guiding Assistant results (and Ara's <c>dither_ra_only</c>); the guider takes them and
    /// they are written back into the profile (#1448). Returns what was applied.</summary>
    Task<IReadOnlyList<string>> ApplyAssistantAsync(IReadOnlyList<string> which, CancellationToken ct);
    /// <summary>Send just the profile's Dec guide mode to the guider.</summary>
    Task SendDecModeAsync();
    /// <summary>Send the profile's tuning values to the guider (exposure, min move, Dec mode, algorithms, backlash, dither).</summary>
    Task PushTuningAsync(CancellationToken ct);
    /// <summary>The guided check: guide on tonight's calibration for <paramref name="duration"/> once settled, and return
    /// the settled guide steps; guiding stops after. Guiding pulses only, no slew.</summary>
    Task<GuidedCheckSample> GuidedCheckAsync(TimeSpan duration, CancellationToken ct);
}

/// <summary>The guide camera's pixel size (µm, unbinned), the guide focal length (mm) and its binning now.</summary>
public sealed record GuideOptics(double PixelUm, double FocalMm, int Binning);

/// <summary>The mount's guide rates, × sidereal, and whether Ara may set them.</summary>
public sealed record GuideRateReading(double RaSidereal, double DecSidereal, bool CanSet);

/// <summary>The calibration's steps per direction (the RA leg west, the Dec leg north) and the guider's step, ms.</summary>
public sealed record CalibrationStepCount(int RaSteps, int DecSteps, int? StepMs);

/// <summary>
/// The Checklist's Guiding step (decided 2026-12-18; auto-apply 2026-12-19): one Start runs its parts in a row in the
/// daemon, so a client that drops off does not break it. 1. Move to the tuning spot (<see cref="GuidingTuneSpot"/>) as
/// a person's GoTo, only after the person pressed "Move the mount" (<see cref="GuidingTuneStartRequestDto.MoveConfirmed"/>).
/// 2. Check the mount's guide rate (PHD2: 0.5–1× sidereal; set 0.5× when the mount allows) and the guide camera's binning
/// (PHD2's Guiding Assistant rule: 2×2 below 0.5″/px, only with darks for it), then calibrate; every target tonight
/// reuses the calibration. 3. The Guiding Assistant with its backlash check, on the first night of a guide rig (or when
/// asked); Ara applies every value it works out itself, remembering the earlier ones for Undo. Stop ends the part that
/// runs: the slew is aborted, guiding or the assistant stopped.
/// </summary>
public sealed partial class GuidingTuneService : IDisposable {

    public const string Idle = "idle", Moving = "moving", Calibrating = "calibrating", Assistant = "assistant",
        Checking = "checking", Done = "done", Failed = "failed", Stopped = "stopped";

    private const string Applying = "applying"; // for UndoQuietlyAsync, no state of the step

    /// <summary>The assistant's drift leg, seconds: PHD2's own default.</summary>
    public const double AssistantDurationSec = 600;

    /// <summary>PHD2's advice for the mount's guide rate, × sidereal, and what Ara sets when it is outside.</summary>
    public const double GuideRateMin = 0.5, GuideRateMax = 1.0, GuideRateSet = 0.5;

    /// <summary>PHD2's Guiding Assistant bins the guide camera 2×2 below this image scale, ″/px.</summary>
    public const double BinBelowArcsecPerPx = 0.5;

    /// <summary>PHD2's calibration wants about 12 steps per direction; fewer than 8 or more than 14 is worth a new step size.</summary>
    public const int CalibrationStepsMin = 8, CalibrationStepsMax = 14, CalibrationStepsAim = 12;

    /// <summary>PHD2: a guide star under this SNR guides poorly.</summary>
    public const double SnrMin = 10;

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
    private CancellationTokenSource? _takenOver; // a stop ladder takes the mount: as long as _cts
    private Task _run = Task.CompletedTask;
    private bool _disposed;
    private GuidingTuneAppliedDto? _applied; // guarded by _gate
    private UndoState? _undo; // guarded by _gate
    private IReadOnlyList<GuidingTuneCheckDto> _checks = Array.Empty<GuidingTuneCheckDto>(); // guarded by _gate

    /// <summary>The profile's values before an auto-apply, and the names it applied. #2518 — with the Dec mode and RA-only
    /// dither as applied, the profile and mount they are for, and the flips so far.</summary>
    private sealed record UndoState(Phd2SettingsDto Phd2, GuiderAdvancedSettingsDto Advanced, IReadOnlyList<string> Applied,
        string DecGuideMode, bool? DitherRaOnly, Guid? Profile, DeviceIdentityDto? Mount, int Flips);

    private DeviceIdentityDto? Mount() => ReadQuietly(() =>
        _store?.GetEquipmentIdentity().Devices.GetValueOrDefault(EquipmentIdentityReconcile.Key(GearSlot.Telescope)));

    // As the identity check judges it: a bridge can give another mount the same id.
    private static bool SameMount(DeviceIdentityDto then, DeviceIdentityDto? now) => now is not null
        && EquipmentIdentityReconcile.Decide(GearSlot.Telescope, then, new AlpacaConfiguredDevice(now.Name, now.UniqueId)) != EquipmentIdentityOutcome.Changed;

    /// <summary>#2518 — the values before belong to the mount and the profile that the step ran with: with another one there
    /// is nothing to undo. After a flip, a one-way Dec mode from before it is not put back, nor the RA-only dither that went
    /// with it: on this side the same drift can need the other direction. The profile and the store are asked outside the gate.</summary>
    private void DropStaleUndo() {
        UndoState? undo;
        lock (_gate) {
            undo = _undo;
        }
        if (undo is null) {
            return;
        }
        UndoState? left = undo;
        if (undo.Profile != _activeProfileId?.Invoke() || (undo.Mount is not null && !SameMount(undo.Mount, Mount()))) {
            left = null;
        } else if (undo.Flips != Flips() && OneWayDecMode.Is(undo.Phd2.DecGuideMode)) {
            var names = undo.Applied.Where(n => n != "dec_guide_mode"
                && !(n == GuiderLiveService.DitherRaOnlySuggestion && undo.Advanced.DitherRaOnly == true)).ToList();
            left = names.Count > 0 ? undo with { Applied = names } : null;
        }
        lock (_gate) {
            if (ReferenceEquals(_undo, undo)) {
                _undo = left;
                _applied = _applied is { } a && left is null ? a with { CanUndo = false } : _applied;
            }
        }
    }

    internal TimeSpan PollInterval { get; set; } = TimeSpan.FromSeconds(1);
    /// <summary>The assistant's backlash test runs until the backlash is measured: ten minutes on a mount with a lot of it.</summary>
    internal TimeSpan AssistantTimeout { get; set; } = TimeSpan.FromMinutes(25);

    private readonly Func<CancellationToken, Task<string?>>? _guideDarksMissing;
    private readonly Action? _throwIfDarkBuild;
    private readonly Func<Guid?>? _activeProfileId;
    private readonly Func<int>? _flipsStarted;

    private int Flips() => _flipsStarted?.Invoke() ?? 0;

    /// <param name="guideDarksMissing">Why guide darks are missing (<see cref="GuideDarksService.MissingReasonAsync(CancellationToken)"/>),
    /// null when they are there; the step's card offers the build.</param>
    /// <param name="throwIfDarkBuild">Throws the refusal while a guide dark build has the guide camera.</param>
    public GuidingTuneService(IGuidingTuneRig rig, IProfileStore? store, Func<DateTimeOffset>? clock = null, ILogger<GuidingTuneService>? logger = null,
            Func<CancellationToken, Task<string?>>? guideDarksMissing = null, Action? throwIfDarkBuild = null, Func<Guid?>? activeProfileId = null,
            Func<int>? flipsStarted = null) {
        _flipsStarted = flipsStarted;
        _activeProfileId = activeProfileId;
        _guideDarksMissing = guideDarksMissing;
        _throwIfDarkBuild = throwIfDarkBuild;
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
                return _state is Moving or Calibrating or Assistant or Checking;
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
        DropStaleUndo();
        string state;
        string? error;
        bool assistantThisRun;
        GuidingTuneAppliedDto? applied;
        IReadOnlyList<GuidingTuneCheckDto> checks;
        lock (_gate) {
            state = _state;
            error = _error;
            assistantThisRun = _assistantThisRun;
            applied = _applied;
            checks = _checks;
        }
        var (spot, refusal) = SpotQuietly();
        var lastRun = ReadQuietly(() => _store?.GetCalibrationState().GuidingAssistant);
        var onThisRig = AssistantRunOnThisRig();
        // The assistant's progress while it runs.
        var assistant = state is Assistant ? await AssistantQuietlyAsync(ct).ConfigureAwait(false) : null;
        var darksMissing = await DarksMissingQuietlyAsync(ct).ConfigureAwait(false);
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
            Assistant: assistant,
            Applied: applied,
            Checks: checks,
            DarksMissing: darksMissing);
    }

    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "The darks line is advisory: a fault reading it hides the line, never the step.")]
    private async Task<bool> DarksMissingQuietlyAsync(CancellationToken ct) {
        if (_guideDarksMissing is null) {
            return false;
        }
        try {
            return await _guideDarksMissing(ct).ConfigureAwait(false) is not null;
        } catch (Exception ex) when (ex is not OperationCanceledException) {
            return false;
        }
    }

    /// <summary><see cref="Start"/>, refused first with what would refuse the move to the spot inside the run, where the app
    /// could only show a sentence: something else holds the mount (#2503), then the mount-position-unverified refusal (item L,
    /// ADR 0022) while the mount's position is not trusted.</summary>
    public async Task<GuidingTuneDto> StartAsync(GuidingTuneStartRequestDto request, CancellationToken ct) {
        ArgumentNullException.ThrowIfNull(request);
        if (request.MoveConfirmed) {
            _rig.ThrowIfMountHeld();
            if (await _rig.PositionUnverifiedRefusalAsync(ct).ConfigureAwait(false) is { } unverified) {
                throw unverified;
            }
        }
        return Start(request);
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
        _throwIfDarkBuild?.Invoke();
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
            if (_state is Moving or Calibrating or Assistant or Checking) {
                throw new InvalidOperationException("The Guiding step is already running.");
            }
            _cts?.Dispose();
            _cts = new CancellationTokenSource();
            _takenOver?.Dispose();
            _takenOver = new CancellationTokenSource();
            _state = Moving;
            _error = null;
            _assistantThisRun = withAssistant;
            _checks = Array.Empty<GuidingTuneCheckDto>();
            var (token, takenOver) = (_cts.Token, _takenOver.Token);
            _run = Task.Run(() => RunAsync(spot, withAssistant, token, takenOver), CancellationToken.None);
        }
        LogStarted(spot.DecDeg, spot.AltitudeDeg, withAssistant);
        return Snapshot();
    }

    /// <summary>Stop the part that runs. The mount stays where it is. It returns once the step has ended: during its move that may
    /// wait for the mount's answer (<see cref="IHeldSlew.AbortAsync"/>).</summary>
    public Task StopAsync() => EndRunAsync(takeOver: false);

    /// <summary>#2503 — the stop of a ladder that takes the mount (a safety park, the shutdown): it does not wait for that answer.</summary>
    public Task StopForTakeoverAsync() => EndRunAsync(takeOver: true);

    private async Task EndRunAsync(bool takeOver) {
        Task run;
        CancellationTokenSource? cts, takenOver;
        lock (_gate) {
            if (_state is not (Moving or Calibrating or Assistant or Checking)) {
                return;
            }
            (cts, takenOver) = (_cts, takeOver ? _takenOver : null);
            run = _run;
        }
        if (takenOver is not null) {
            await takenOver.CancelAsync().ConfigureAwait(false);
        }
        if (cts is not null) {
            await cts.CancelAsync().ConfigureAwait(false);
        }
        await run.ConfigureAwait(false);
    }

    /// <summary>Undo the last auto-apply: the profile gets back the values it had before (the guider's own where the
    /// profile left one to it) and they are sent to the guider. Refused (409) while the step runs or with nothing to undo.
    /// A guider that is not connected gets them on its next connect, as every profile value.</summary>
    public async Task<GuidingTuneDto> UndoAsync(CancellationToken ct) {
        DropStaleUndo();
        UndoState undo;
        lock (_gate) {
            if (_state is Moving or Calibrating or Assistant or Checking) {
                throw new InvalidOperationException("The Guiding step is running: Undo once it has finished.");
            }
            undo = _undo ?? throw new InvalidOperationException("There is nothing to undo.");
        }
        if (_store is null) {
            throw new InvalidOperationException("There is no profile to put the settings back in.");
        }
        _store.PutPhd2Settings(Restored(_store.GetPhd2Settings(), undo));
        _store.PutGuiderAdvancedSettings(Restored(_store.GetGuiderAdvancedSettings(), undo, _store.GetPhd2Settings().DecGuideMode));
        try {
            await PushTuningAsync().ConfigureAwait(false); // the profile has them already
        } catch (InvalidOperationException ex) when (ex is not ObjectDisposedException) {
            LogUndoNotPushed(ex);
        }
        lock (_gate) {
            _undo = null;
            if (_applied is not null) {
                _applied = _applied with { CanUndo = false, Undone = true };
            }
        }
        LogUndone(undo.Applied);
        return await GetAsync(ct).ConfigureAwait(false);
    }

    /// <summary>The PHD2 block with the applied values put back. Pure.</summary>
    private static Phd2SettingsDto Restored(Phd2SettingsDto now, UndoState undo) {
        var was = undo.Phd2;
        bool Did(string name) => undo.Applied.Contains(name, StringComparer.Ordinal);
        var decMode = Did("dec_guide_mode") && now.DecGuideMode == undo.DecGuideMode; // #2518 — not one set since, by a flip or the person
        return now with {
            GuideExposureMs = Did("exposure") ? was.GuideExposureMs : now.GuideExposureMs,
            MinimumMove = Did("min_move_ra") ? was.MinimumMove : now.MinimumMove,
            DecMinimumMove = Did("min_move_dec") ? was.DecMinimumMove : now.DecMinimumMove,
            DecGuideMode = decMode ? was.DecGuideMode : now.DecGuideMode,
            DecGuideModeSetBy = decMode ? was.DecGuideModeSetBy : now.DecGuideModeSetBy,
            SettleArcsec = Did(CheckSettle) ? was.SettleArcsec : now.SettleArcsec,
            RaAggressiveness = Did(CheckRaAggressiveness) ? was.RaAggressiveness : now.RaAggressiveness,
            DecAggressiveness = Did(CheckDecAggressiveness) ? was.DecAggressiveness : now.DecAggressiveness,
            DitherMainPx = Did(CheckDitherAmount) ? was.DitherMainPx : now.DitherMainPx,
            DitherEveryNFrames = Did(CheckDitherEvery) ? was.DitherEveryNFrames : now.DitherEveryNFrames,
        };
    }

    /// <summary>The advanced block with the applied values put back. RA-only dither that was unset goes back to off, so
    /// the push turns it off in the guider. #2518 — where the Dec mode is not the one from before, dither goes back only when it
    /// suits the mode: RA only with a one-way mode, else both axes. Pure.</summary>
    private static GuiderAdvancedSettingsDto Restored(GuiderAdvancedSettingsDto now, UndoState undo, string decGuideMode) {
        var was = undo.Advanced;
        bool Did(string name) => undo.Applied.Contains(name, StringComparer.Ordinal);
        var next = now;
        if (Did("dec_algorithm")) {
            next = next with { DecAlgorithm = was.DecAlgorithm };
        }
        if (Did("dec_backlash")) {
            next = next with {
                BacklashEnabled = was.BacklashEnabled ?? false,
                BacklashPulseMs = was.BacklashPulseMs,
                BacklashFloorMs = was.BacklashFloorMs,
                BacklashCeilingMs = was.BacklashCeilingMs,
            };
        }
        if (Did(GuiderLiveService.DitherRaOnlySuggestion) && now.DitherRaOnly == undo.DitherRaOnly
                && (decGuideMode == undo.Phd2.DecGuideMode || OneWayDecMode.Is(decGuideMode) == (was.DitherRaOnly ?? false))) {
            next = next with { DitherRaOnly = was.DitherRaOnly ?? false, DitherRaOnlySetBy = was.DitherRaOnlySetBy };
        }
        return next;
    }

    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "The step's own boundary: any fault of the mount or the guider ends the step as failed with its reason, never the daemon.")]
    private async Task RunAsync(GuidingTuneSpotDto spot, bool withAssistant, CancellationToken ct, CancellationToken takenOver) {
        var part = Moving;
        var checks = new List<GuidingTuneCheckDto>();
        try {
            await _rig.SlewAsync(spot.RaHours, spot.DecDeg, ct, takenOver).ConfigureAwait(false);
            part = Set(Calibrating);
            await CheckGuideRateAsync(checks, ct).ConfigureAwait(false);
            await CheckBinningAsync(checks, ct).ConfigureAwait(false);
            await SetCalibrationStepAsync(checks, ct).ConfigureAwait(false);
            var (ok, error) = await _rig.CalibrateAsync(ct).ConfigureAwait(false);
            if (!ok) {
                End(Failed, StartGuidingPlain(error), checks);
                return;
            }
            await CheckCalibrationStepsAsync(checks, ct).ConfigureAwait(false);
            if (!withAssistant) {
                await CheckSnrAsync(checks, null, ct).ConfigureAwait(false);
                End(Done, null, checks);
                return;
            }
            part = Set(Assistant);
            await _rig.PrepareAssistantAsync(ct).ConfigureAwait(false);
            var status = await _rig.StartAssistantAsync(ct).ConfigureAwait(false);
            var deadline = _clock() + AssistantTimeout;
            while (status.State is not ("done" or "failed")) {
                if (_clock() > deadline) {
                    await _rig.StopAssistantAsync().ConfigureAwait(false);
                    End(Failed, "The Guiding Assistant did not finish in time.", checks);
                    return;
                }
                await Task.Delay(PollInterval, ct).ConfigureAwait(false);
                status = await _rig.AssistantStatusAsync(ct).ConfigureAwait(false);
            }
            if (status.State == "failed") {
                End(Failed, status.Error ?? "The Guiding Assistant failed.", checks);
                return;
            }
            RecordAssistantRun(spot.DecDeg, status);
            await ApplyAssistantResultsAsync(status, ct).ConfigureAwait(false);
            await CheckSnrAsync(checks, status.Snr, ct).ConfigureAwait(false);
            part = Set(Checking);
            var sample = await _rig.GuidedCheckAsync(TimeSpan.FromSeconds(GuidedCheckRule.DurationSec), ct).ConfigureAwait(false);
            await ApplyGuidedCheckAsync(sample, ct).ConfigureAwait(false);
            End(Done, null, checks);
        } catch (OperationCanceledException) when (ct.IsCancellationRequested) {
            await UndoQuietlyAsync(part).ConfigureAwait(false);
            End(Stopped, null, checks);
        } catch (Exception ex) {
            await UndoQuietlyAsync(part).ConfigureAwait(false);
            LogFailed(part, ex);
            End(Failed, ex.Message, checks);
        }
    }

    /// <summary>PHD2 advises a guide rate of 0.5–1× sidereal. Outside it, Ara sets 0.5× when the mount allows (the
    /// calibration that follows measures the new rate); else the step says what to change on the mount.</summary>
    private async Task CheckGuideRateAsync(List<GuidingTuneCheckDto> checks, CancellationToken ct) {
        if (await _rig.ReadGuideRatesAsync(ct).ConfigureAwait(false) is not { } rates) {
            return;
        }
        static bool Outside(double x) => x < GuideRateMin - 0.01 || x > GuideRateMax + 0.01;
        if (!Outside(rates.RaSidereal) && !Outside(rates.DecSidereal)) {
            return;
        }
        var off = Math.Round(Outside(rates.RaSidereal) ? rates.RaSidereal : rates.DecSidereal, 2);
        if (rates.CanSet && await _rig.SetGuideRatesAsync(GuideRateSet, ct).ConfigureAwait(false)) {
            checks.Add(new GuidingTuneCheckDto("guide_rate_set", off, GuideRateSet));
            LogGuideRateSet(off, GuideRateSet);
        } else {
            checks.Add(new GuidingTuneCheckDto("guide_rate", off, GuideRateSet));
        }
    }

    /// <summary>The guide image scale, ″/px: 206.265 × pixel size (µm) × binning / focal length (mm). Pure.</summary>
    public static double ImageScale(double pixelUm, int binning, double focalMm) => 206.265 * pixelUm * binning / focalMm;

    /// <summary>The binning PHD2's Guiding Assistant would pick: 2×2 when the unbinned scale is under 0.5″/px, else null
    /// (keep what it is: Ara never bins down a camera someone binned on purpose). Pure.</summary>
    public static int? WantedBinning(GuideOptics optics) {
        ArgumentNullException.ThrowIfNull(optics);
        if (!(optics.PixelUm > 0) || !(optics.FocalMm > 0) || optics.Binning >= 2) {
            return null;
        }
        return ImageScale(optics.PixelUm, 1, optics.FocalMm) < BinBelowArcsecPerPx ? 2 : null;
    }

    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "Binning is a tuning step: a guider that refuses it guides unbinned, as before; the fault is logged.")]
    private async Task CheckBinningAsync(List<GuidingTuneCheckDto> checks, CancellationToken ct) {
        if (await _rig.ReadGuideOpticsAsync(ct).ConfigureAwait(false) is not { } optics || WantedBinning(optics) is not int bin) {
            return;
        }
        var phd2 = ReadQuietly(() => _store?.GetPhd2Settings());
        var exposureMs = phd2 is { GuideExposureMs: > 0 } ? phd2.GuideExposureMs : 1000;
        if (!await _rig.AllowGuideSwitchAsync(bin, exposureMs, ct).ConfigureAwait(false)) {
            checks.Add(new GuidingTuneCheckDto("binning_no_darks", bin));
            return;
        }
        try {
            await _rig.SetGuideBinningAsync(bin, ct).ConfigureAwait(false);
            checks.Add(new GuidingTuneCheckDto("binning_set", bin));
        } catch (Exception ex) when (ex is not OperationCanceledException) {
            LogBinningFailed(bin, ex);
        }
    }

    /// <summary>A calibration step the guider should use for about 12 steps per direction, rounded to 50 ms. Pure.</summary>
    public static int SuggestedCalibrationStepMs(int stepMs, int steps) =>
        Math.Max(50, (int)Math.Round(stepMs * (double)steps / CalibrationStepsAim / 50.0) * 50);

    /// <summary>PHD2's calibration distance when the guider does not say its own, px.</summary>
    public const int DefaultCalibrationDistancePx = 25;

    /// <summary>The calibration step for about <see cref="CalibrationStepsAim"/> steps per direction, as PHD2's
    /// calibration-step calculator: the distance in arc-seconds over the RA guide speed, at the equator (the guider
    /// lengthens the West/East pulses for the Dec itself). Rounded to 50 ms, 100–5000 ms; null when the optics or the
    /// guide rate are unknown. Pure.</summary>
    public static int? PlannedCalibrationStepMs(GuideOptics optics, double raSidereal, int distancePx) {
        ArgumentNullException.ThrowIfNull(optics);
        if (!(optics.PixelUm > 0) || !(optics.FocalMm > 0) || !(raSidereal > 0) || distancePx <= 0) {
            return null;
        }
        var arcsec = distancePx * ImageScale(optics.PixelUm, Math.Max(1, optics.Binning), optics.FocalMm);
        var speedArcsecPerSec = raSidereal * 15.041;
        var ms = arcsec / speedArcsecPerSec / CalibrationStepsAim * 1000.0;
        return Math.Clamp((int)Math.Round(ms / 50.0) * 50, 100, 5000);
    }

    /// <summary>The calibration step for about <see cref="CalibrationStepsAim"/> steps per direction from the star's
    /// measured RA speed in the guider's last calibration — any mount, whatever it reports about its guide rate. The
    /// rate is brought to the equator (RA motion shrinks with cos dec); null above 80° Dec or without a rate.
    /// Rounded to 50 ms, 100–5000 ms. Pure.</summary>
    public static int? LearnedCalibrationStepMs(double raRatePxPerSec, double? decDeg, int distancePx) {
        var dec = decDeg ?? 0;
        if (!(raRatePxPerSec > 0) || distancePx <= 0 || Math.Abs(dec) > 80) {
            return null;
        }
        var atEquator = raRatePxPerSec / Math.Cos(dec * Math.PI / 180.0);
        var ms = distancePx / atEquator / CalibrationStepsAim * 1000.0;
        return Math.Clamp((int)Math.Round(ms / 50.0) * 50, 100, 5000);
    }

    /// <summary>Ara sets the calibration step itself before it calibrates, so calibration takes about 12 steps each
    /// way instead of PHD2's fixed 750 ms default (32 steps, five minutes, on a 7″/px guide scope at 0.5×). Left as it
    /// is within 15% of the plan.</summary>
    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "A tuning step: a guider that refuses the step calibrates with its own; the fault is logged.")]
    private async Task SetCalibrationStepAsync(List<GuidingTuneCheckDto> checks, CancellationToken ct) {
        var (current, distance) = await _rig.ReadCalibrationSetupAsync(ct).ConfigureAwait(false);
        var px = distance ?? DefaultCalibrationDistancePx;
        // First the guider's last calibration, measured on this mount; it is in the old pixels and speed when this
        // run just changed the binning or the guide rate, so then the calculation.
        int? learned = null;
        if (!checks.Exists(c => c.Id is "binning_set" or "guide_rate_set")
            && await _rig.ReadLastCalibrationRateAsync(ct).ConfigureAwait(false) is { } last) {
            learned = LearnedCalibrationStepMs(last.RaRatePxPerSec, last.DecDeg, px);
        }
        int? planned = null;
        if (learned is null
            && await _rig.ReadGuideOpticsAsync(ct).ConfigureAwait(false) is { } optics
            && await _rig.ReadGuideRatesAsync(ct).ConfigureAwait(false) is { } rates) {
            planned = PlannedCalibrationStepMs(optics, rates.RaSidereal, px);
        }
        if ((learned ?? planned) is not int ms) {
            return;
        }
        if (current is int now && Math.Abs(now - ms) <= now * 0.15) {
            return;
        }
        try {
            await _rig.SetCalibrationStepMsAsync(ms, ct).ConfigureAwait(false);
            checks.Add(new GuidingTuneCheckDto("calibration_step_set", ms, current));
            LogCalibrationStepSet(current ?? 0, ms);
        } catch (Exception ex) when (ex is not OperationCanceledException) {
            LogCalibrationStepFailed(ms, ex);
        }
    }

    private async Task CheckCalibrationStepsAsync(List<GuidingTuneCheckDto> checks, CancellationToken ct) {
        if (await _rig.ReadCalibrationStepsAsync(ct).ConfigureAwait(false) is not { } c || c.RaSteps <= 0 || c.DecSteps <= 0) {
            return;
        }
        var fewest = Math.Min(c.RaSteps, c.DecSteps);
        var most = Math.Max(c.RaSteps, c.DecSteps);
        var (id, steps) = fewest < CalibrationStepsMin ? ("calibration_steps_few", fewest)
            : most > CalibrationStepsMax ? ("calibration_steps_many", most)
            : (null, 0);
        if (id is null) {
            return;
        }
        double? suggested = c.StepMs is int ms and > 0 ? SuggestedCalibrationStepMs(ms, steps) : null;
        checks.Add(new GuidingTuneCheckDto(id, steps, suggested));
    }

    private async Task CheckSnrAsync(List<GuidingTuneCheckDto> checks, double? measured, CancellationToken ct) {
        var snr = measured ?? await _rig.ReadStarSnrAsync(ct).ConfigureAwait(false);
        if (snr is double v && v > 0 && v < SnrMin) {
            checks.Add(new GuidingTuneCheckDto("snr_low", Math.Round(v, 1)));
        }
    }

    /// <summary>The names to apply from the assistant's results: every value it worked out, and Ara's RA-only dither when
    /// the Dec mode it suggests is one-way (North or South), unless the guide camera is flagged for strong fixed-pattern
    /// noise or dither is RA-only already (#2518: and it is known who set it; else this makes it Ara's). Pure.</summary>
    public static IReadOnlyList<string> NamesToApply(GuidingAssistantRecommendationsDto? r, GuiderAdvancedSettingsDto advanced) {
        ArgumentNullException.ThrowIfNull(advanced);
        var which = new List<string>();
        if (r is null) {
            return which;
        }
        if (r.ExposureSec is > 0) {
            which.Add("exposure");
        }
        if (r.MinMoveRaPx is > 0) {
            which.Add("min_move_ra");
        }
        if (r.MinMoveDecPx is > 0) {
            which.Add("min_move_dec");
        }
        if (r.DecBacklashMs is > 0) {
            which.Add("dec_backlash");
        }
        if (!string.IsNullOrWhiteSpace(r.DecGuideMode)) {
            which.Add("dec_guide_mode");
        }
        if (!string.IsNullOrWhiteSpace(r.DecAlgorithm)) {
            which.Add("dec_algorithm");
        }
        var oneWay = r.DecGuideMode?.Trim().ToUpperInvariant() is "NORTH" or "SOUTH";
        if (oneWay && advanced.GuideCameraFixedPatternNoise != true
                && advanced is not { DitherRaOnly: true, DitherRaOnlySetBy: not null }) {
            which.Add(GuiderLiveService.DitherRaOnlySuggestion);
        }
        return which;
    }

    /// <summary>#2518 — the backlash was measured to the end and is not too large: the guider then names no Dec mode. An
    /// "impaired" test gives only a lower limit. A guider that does not say how the test ended says it with a
    /// compensation. Pure.</summary>
    internal static bool BacklashIsGood(GuidingAssistantStatusDto status) =>
        status.Recommendations is { } r && string.IsNullOrWhiteSpace(r.DecGuideMode)
        && (status.BacklashResult is { } result ? result == "valid" : r.DecBacklashMs is > 0);

    /// <summary>Apply everything the assistant worked out, remembering the profile's values first for Undo. The values the
    /// guider now holds are read back into the profile by the apply path (#1448); the summary is read from there.</summary>
    private async Task ApplyAssistantResultsAsync(GuidingAssistantStatusDto status, CancellationToken ct) {
        if (_store is null) {
            return;
        }
        var phd2Before = _store.GetPhd2Settings();
        var advancedBefore = _store.GetGuiderAdvancedSettings();
        var which = NamesToApply(status.Recommendations, advancedBefore);
        // #2518 — what Ara set for a backlash that was too large goes back; what a person set stays.
        var good = BacklashIsGood(status);
        var decBackToAuto = good && OneWayDecMode.SetByAra(phd2Before);
        // The dither stays with a one-way mode that stays: the guider could not correct a dither the other way.
        var ditherBack = good && (decBackToAuto || !OneWayDecMode.Is(phd2Before.DecGuideMode))
            && advancedBefore is { DitherRaOnly: true, DitherRaOnlySetBy: SettingSetBy.Ara };
        if (which.Count == 0 && !decBackToAuto && !ditherBack) {
            lock (_gate) {
                _applied = null;
                _undo = null;
            }
            return;
        }
        // Where the profile leaves a value to the guider, Undo puts back the guider's own.
        var guider = await _rig.ReadGuiderAdvancedAsync(ct).ConfigureAwait(false);
        var before = advancedBefore with {
            DecAlgorithm = advancedBefore.DecAlgorithm ?? guider?.DecAlgorithm,
            BacklashEnabled = advancedBefore.BacklashEnabled ?? guider?.BacklashEnabled,
            BacklashPulseMs = advancedBefore.BacklashPulseMs ?? guider?.BacklashPulseMs,
            BacklashFloorMs = advancedBefore.BacklashFloorMs ?? guider?.BacklashFloorMs,
            BacklashCeilingMs = advancedBefore.BacklashCeilingMs ?? guider?.BacklashCeilingMs,
            DitherRaOnly = advancedBefore.DitherRaOnly ?? guider?.DitherRaOnly,
        };
        var applied = new List<string>();
        try {
            if (which.Count > 0) {
                applied.AddRange(await _rig.ApplyAssistantAsync(which, ct).ConfigureAwait(false));
            }
        } catch (Exception ex) when (ex is not OperationCanceledException) {
            await UndoQuietlyAsync(Applying).ConfigureAwait(false);
            throw new InvalidOperationException($"The Guiding Assistant's settings could not be saved: {ex.Message}", ex);
        }
        bool Did(string name) => applied.Contains(name, StringComparer.Ordinal);
        if (decBackToAuto && OneWayDecMode.TakeBack(_store) is not null) {
            applied.Add("dec_guide_mode");
        }
        ditherBack = ditherBack && !OneWayDecMode.Is(_store.GetPhd2Settings().DecGuideMode); // as it is now: a person can save one in between
        if (ditherBack) {
            _store.PutGuiderAdvancedSettings(_store.GetGuiderAdvancedSettings() with { DitherRaOnly = false, DitherRaOnlySetBy = SettingSetBy.Ara });
            applied.Add(GuiderLiveService.DitherRaOnlySuggestion);
        }
        var phd2 = _store.GetPhd2Settings();
        var advanced = _store.GetGuiderAdvancedSettings();
        var summary = new GuidingTuneAppliedDto(
            AtUtc: _clock(),
            ExposureMs: Did("exposure") && phd2.GuideExposureMs > 0 ? phd2.GuideExposureMs : null,
            MinMoveRaPx: Did("min_move_ra") ? phd2.MinimumMove : null,
            MinMoveDecPx: Did("min_move_dec") ? phd2.DecMinimumMove ?? phd2.MinimumMove : null,
            DecGuideMode: Did("dec_guide_mode") ? phd2.DecGuideMode : null,
            BacklashEnabled: Did("dec_backlash") ? advanced.BacklashEnabled : null,
            BacklashPulseMs: Did("dec_backlash") ? advanced.BacklashPulseMs : null,
            DecAlgorithm: Did("dec_algorithm") ? advanced.DecAlgorithm : null,
            DitherRaOnly: Did(GuiderLiveService.DitherRaOnlySuggestion) && !ditherBack,
            CanUndo: applied.Count > 0,
            DitherBothAxes: ditherBack);
        var undo = applied.Count > 0
            ? new UndoState(phd2Before, before, applied, phd2.DecGuideMode, advanced.DitherRaOnly, _activeProfileId?.Invoke(), Mount(), Flips()) : null;
        lock (_gate) {
            _applied = summary;
            _undo = undo;
        }
        LogApplied(applied);
        // The assistant's own apply does not know these. Also when the guider took the recommended mode and did not say so: the
        // profile does not have it then, and no flip would take it back. A Stop here must not leave the two apart.
        var recommended = decBackToAuto ? phd2.DecGuideMode : GuiderService.DecGuideModeFromGuider(status.Recommendations?.DecGuideMode);
        if (decBackToAuto || ditherBack || (Did("dec_guide_mode") && phd2.DecGuideMode != recommended)) {
            try {
                await PushTuningAsync().ConfigureAwait(false);
            } catch (Exception ex) when (ex is not OperationCanceledException) {
                LogPushFailed(ex); // the profile has them, and the next connect sends them
            }
        }
    }

    /// <summary>How long the step waits for the guider to take a push. Internal so tests can shorten it.</summary>
    internal TimeSpan PushWait { get; set; } = TimeSpan.FromSeconds(5);

    /// <summary>Sends what the profile has now. No Stop cuts it short, and a guider that went silent does not hold a Stop: after
    /// <see cref="PushWait"/> only the wait ends.</summary>
    private async Task PushTuningAsync() {
        var push = _rig.PushTuningAsync(CancellationToken.None);
        try {
            await push.WaitAsync(PushWait).ConfigureAwait(false);
        } catch (TimeoutException ex) {
            LogPushSlow(ex);
            _ = push.ContinueWith(t => LogPushFailed(t.Exception!), CancellationToken.None, TaskContinuationOptions.OnlyOnFaulted, TaskScheduler.Default);
        }
    }

    [LoggerMessage(Level = LogLevel.Warning, Message = "The guider has not taken the settings of the Guiding step yet; going on (#2518)")]
    private partial void LogPushSlow(Exception exception);

    [LoggerMessage(Level = LogLevel.Warning, Message = "The guider did not take the settings of the Guiding step; the profile has them, and its next connect sends them (#2518)")]
    private partial void LogPushFailed(Exception exception);

    /// <summary>What the guided check may set, by name (for Undo).</summary>
    internal const string CheckSettle = "settle", CheckRaAggressiveness = "ra_aggressiveness",
        CheckDecAggressiveness = "dec_aggressiveness", CheckDitherAmount = "dither_main_px", CheckDitherEvery = "dither_every";

    /// <summary>Part 4: set what the guided check worked out (<see cref="GuidedCheckRule"/>) in the profile, add it to the
    /// summary and to Undo, and send it to the guider. Too few guide steps changes nothing.</summary>
    private async Task ApplyGuidedCheckAsync(GuidedCheckSample sample, CancellationToken ct) {
        if (_store is null) {
            return;
        }
        var phd2 = _store.GetPhd2Settings();
        var lightSec = ReadQuietly(() => _store.GetImagingDefaults())?.ExposureSeconds ?? 0;
        if (GuidedCheckRule.Work(sample, phd2.RaAggressiveness, phd2.DecAggressiveness, lightSec) is not { } r) {
            LogGuidedCheckTooShort(sample.RaArcsec.Count);
            return;
        }
        var changed = new List<string>();
        var next = phd2;
        if (Math.Abs(r.SettleArcsec - phd2.SettleArcsec) > 0.05) {
            next = next with { SettleArcsec = r.SettleArcsec };
            changed.Add(CheckSettle);
        }
        if (Math.Abs(r.RaAggressiveness - phd2.RaAggressiveness) > 0.005) {
            next = next with { RaAggressiveness = r.RaAggressiveness };
            changed.Add(CheckRaAggressiveness);
        }
        if (Math.Abs(r.DecAggressiveness - phd2.DecAggressiveness) > 0.005) {
            next = next with { DecAggressiveness = r.DecAggressiveness };
            changed.Add(CheckDecAggressiveness);
        }
        if (r.DitherMainPx is double px && Math.Abs(px - phd2.DitherMainPx) > 0.05) {
            next = next with { DitherMainPx = px };
            changed.Add(CheckDitherAmount);
        }
        if (r.DitherEveryNFrames is int every && every != phd2.DitherEveryNFrames) {
            next = next with { DitherEveryNFrames = every };
            changed.Add(CheckDitherEvery);
        }
        bool Did(string name) => changed.Contains(name, StringComparer.Ordinal);
        var advanced = _store.GetGuiderAdvancedSettings();
        var undo = new UndoState(phd2, advanced, changed, phd2.DecGuideMode, advanced.DitherRaOnly, _activeProfileId?.Invoke(), Mount(), Flips());
        lock (_gate) {
            var applied = _applied ?? new GuidingTuneAppliedDto(_clock(), null, null, null, null, null, null, null, false, false);
            _applied = applied with {
                GuidedRmsArcsec = r.RmsArcsec,
                SettleArcsec = Did(CheckSettle) ? r.SettleArcsec : null,
                RaAggressiveness = Did(CheckRaAggressiveness) ? r.RaAggressiveness : null,
                DecAggressiveness = Did(CheckDecAggressiveness) ? r.DecAggressiveness : null,
                DitherMainPx = Did(CheckDitherAmount) ? r.DitherMainPx : null,
                DitherEveryNFrames = Did(CheckDitherEvery) ? r.DitherEveryNFrames : null,
                CanUndo = applied.CanUndo || changed.Count > 0,
            };
            if (changed.Count > 0) {
                _undo = _undo is { } u
                    ? u with { Applied = u.Applied.Concat(changed).ToList() }
                    : undo;
            }
        }
        if (changed.Count == 0) {
            return;
        }
        _store.PutPhd2Settings(next);
        await PushTuningAsync().ConfigureAwait(false);
        LogCheckApplied(r.RmsArcsec, changed);
    }

    private static string StartGuidingPlain(string? error) =>
        string.IsNullOrWhiteSpace(error) ? "The guider could not calibrate." : OpenAstroAra.Sequencer.SequenceItem.Guider.StartGuiding.PlainReason(error);

    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "Best effort after a Stop or a fault: the step ends either way, and a failed abort is logged.")]
    private async Task UndoQuietlyAsync(string part) {
        try {
            switch (part) {
                case Applying: // the guider may have taken it without an answer. Not a whole push: a silent guider would hold a Stop
                    await _rig.SendDecModeAsync().ConfigureAwait(false);
                    break;
                // the move ends its own slew (IGuidingTuneRig.SlewAsync)
                case Calibrating:
                    await _rig.StopGuidingAsync().ConfigureAwait(false);
                    break;
                case Assistant:
                    await _rig.StopAssistantAsync().ConfigureAwait(false);
                    break;
                case Checking:
                    await _rig.StopGuidingAsync().ConfigureAwait(false);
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

    private void End(string state, string? error, List<GuidingTuneCheckDto> checks) {
        // #1871 — the camera went: that is why, whatever the guider called the calibration or the assistant it ended.
        if (state == Failed && _rig.GuideCameraLost is { } lost) {
            error = GuideCameraLoss.Sentence(lost) + " Run the step again once it is back.";
        }
        lock (_gate) {
            _state = state;
            _error = error;
            _checks = checks.ToArray();
        }
        LogEnded(state, error);
    }

    private GuidingTuneDto Snapshot() {
        lock (_gate) {
            return new GuidingTuneDto(_state, _assistantThisRun, null, null, null, null, false, false, _error, null, _applied, _checks);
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
            _takenOver?.Dispose();
            _takenOver = null;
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

    [LoggerMessage(EventId = 6399, Level = LogLevel.Information, Message = "Guiding step applied the Guiding Assistant's results: {Applied}")]
    private partial void LogApplied(IReadOnlyList<string> applied);

    [LoggerMessage(Level = LogLevel.Information, Message = "Guiding step: the guided check had {Steps} settled guide steps, too few to set anything")]
    private partial void LogGuidedCheckTooShort(int steps);

    [LoggerMessage(Level = LogLevel.Information, Message = "Guiding step: the guided check measured {RmsArcsec}\" RMS and set {Applied}")]
    private partial void LogCheckApplied(double rmsArcsec, IReadOnlyList<string> applied);

    [LoggerMessage(EventId = 6400, Level = LogLevel.Information, Message = "Guiding step: Undo put back the earlier {Applied}")]
    private partial void LogUndone(IReadOnlyList<string> applied);

    [LoggerMessage(EventId = 6401, Level = LogLevel.Information, Message = "Guiding step: the guider is not connected; the restored settings reach it on its next connect")]
    private partial void LogUndoNotPushed(Exception ex);

    [LoggerMessage(EventId = 6402, Level = LogLevel.Information, Message = "Guiding step: the mount's guide rate was {Old}× sidereal; set {New}×")]
    private partial void LogGuideRateSet(double old, double @new);

    [LoggerMessage(EventId = 6403, Level = LogLevel.Warning, Message = "Guiding step: the guide camera could not be set to bin {Binning}×{Binning}; it guides as it was")]
    private partial void LogBinningFailed(int binning, Exception ex);

    [LoggerMessage(EventId = 6404, Level = LogLevel.Information, Message = "Guiding step: calibration step was {Old} ms; set {New} ms for about 12 steps each way")]
    private partial void LogCalibrationStepSet(int old, int @new);

    [LoggerMessage(EventId = 6405, Level = LogLevel.Warning, Message = "Guiding step: the guider did not take a {Ms} ms calibration step; it calibrates with its own")]
    private partial void LogCalibrationStepFailed(int ms, Exception ex);
}

/// <summary>The rig's side of the Guiding step: the person's GoTo through the Telescope service (Move Admission's
/// person row, record 0026), the mount's guide rates, and the guider's own calibration, binning and Guiding Assistant paths.</summary>
public sealed class GuidingTuneRig : IGuidingTuneRig {
    private readonly GuiderService _guider;
    private readonly IGuiderLiveService _live;
    private readonly ITelescopeService _telescope;
    private readonly IProfileStore _store;
    private readonly Func<int, int, CancellationToken, Task<bool>> _allowGuideSwitch;

    /// <summary>How long a GoTo may take before the step gives up on it.</summary>
    internal TimeSpan SlewTimeout { get; init; } = TimeSpan.FromMinutes(5);

    /// <param name="allowGuideSwitch">The guide darks' switch rule (binning, exposure ms); null allows every switch.</param>
    public GuidingTuneRig(GuiderService guider, IGuiderLiveService live, ITelescopeService telescope, IProfileStore store,
            Func<int, int, CancellationToken, Task<bool>>? allowGuideSwitch = null) {
        _guider = guider ?? throw new ArgumentNullException(nameof(guider));
        _live = live ?? throw new ArgumentNullException(nameof(live));
        _telescope = telescope ?? throw new ArgumentNullException(nameof(telescope));
        _store = store ?? throw new ArgumentNullException(nameof(store));
        _allowGuideSwitch = allowGuideSwitch ?? ((_, _, _) => Task.FromResult(true));
    }

    public (GuidingTuneSpotDto? Spot, string? Refusal) PickSpot(DateTimeOffset atUtc) {
        var mode = ((IMountMotionControl)_telescope).MountAlignmentMode;
        return GuidingTuneSpot.Pick(_store.GetSiteSettings(), atUtc,
            c => MoveAdmission.LimitRefusal(MoveAsker.Person, _store, c, mode, null, atUtc) is null,
            c => HorizonGuard.TargetBelowHorizon(_store, c, null, atUtc) is null);
    }

    public string? GuideCameraLost => ((IGuideCapture)_guider).CameraLost;
    public GuidingTuneRecordDto? CalibrationTonight() => _guider.CalibrationTonight();
    public string? CalibrationTonightStale() => _guider.CalibrationTonightStale();
    public string RigKey() => _guider.CurrentRigKey();

    public void ThrowIfMountHeld() => _telescope.ThrowIfMountHeld(RigOccupancy.GuidingStep);

    public async Task SlewAsync(double raHours, double decDeg, CancellationToken ct, CancellationToken takenOver) {
        // The step holds the mount in Rig Occupancy: its own hold must not refuse its own GoTo.
        var slew = await _telescope.SlewWhileHoldingAsync(new SlewRequestDto(raHours, decDeg), RigOccupancy.GuidingStep, ct).ConfigureAwait(false);
        try {
            await WaitForArrivalAsync(slew, ct).ConfigureAwait(false);
        } catch {
            await AbortQuietlyAsync(slew, takenOver).ConfigureAwait(false);
            throw;
        }
    }

    /// <summary>The GoTo is accepted at once and sent in the background: wait for the mount to take it and to start, then to stop.</summary>
    private async Task WaitForArrivalAsync(IHeldSlew slew, CancellationToken ct) {
        const string NotTaken = "The mount did not take the move to the tuning spot.";
        var started = DateTimeOffset.UtcNow;
        DateTimeOffset? answered = null;
        var seenSlewing = false;
        while (true) {
            await Task.Delay(TimeSpan.FromSeconds(1), ct).ConfigureAwait(false);
            var slewing = await _telescope.ReadSlewingNowAsync(ct).ConfigureAwait(false);
            var state = slew.State;
            switch (state) {
                case HeldSlewState.Stopped:
                    throw new MountStoppedException(); // #2067 — it stands still, but not at the spot: no calibration starts there
                case HeldSlewState.Replaced:
                    throw new InvalidOperationException("Something else moved the mount before it reached the tuning spot.");
                case HeldSlewState.NotTaken:
                    throw new InvalidOperationException(NotTaken);
            }
            if (state is not HeldSlewState.Undecided) { // before that it may be an older slew that is seen
                answered ??= DateTimeOffset.UtcNow;
                seenSlewing |= slewing == true;
                if (slewing == false && (seenSlewing || DateTimeOffset.UtcNow - answered > TimeSpan.FromSeconds(5))) {
                    if (!seenSlewing && state is HeldSlewState.MayHaveTheMount) {
                        throw new InvalidOperationException(NotTaken); // no answer, and it never moved
                    }
                    return;
                }
            }
            if (DateTimeOffset.UtcNow - started > SlewTimeout) {
                throw new TimeoutException("The mount did not reach the tuning spot in time.");
            }
        }
    }

    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "Best effort: a failed abort must not hide why the step ended.")]
    private static async Task AbortQuietlyAsync(IHeldSlew slew, CancellationToken takenOver) {
        try {
            await slew.AbortAsync(MountStopReasons.GuidingStep, takenOver).ConfigureAwait(false);
        } catch (Exception ex) {
            OpenAstroAra.Core.Utility.Logger.Warning($"Guiding step: the slew to the tuning spot was not aborted: {ex.Message}");
        }
    }

    public Task<RefusalException?> PositionUnverifiedRefusalAsync(CancellationToken ct) =>
        _telescope.PositionUnverifiedRefusalAsync(ct);

    public async Task<(bool Ok, string? Error)> CalibrateAsync(CancellationToken ct) {
        var start = await _guider.CalibrateForTonightAsync(new Progress<OpenAstroAra.Core.Model.ApplicationStatus>(), ct).ConfigureAwait(false);
        return (start.Started, start.Reason);
    }

    public async Task PrepareAssistantAsync(CancellationToken ct) {
        // The assistant measures the star drifting freely: guiding must stop, the camera keep looping on a star.
        await StopGuidingAndGoOnAsync(ct).ConfigureAwait(false);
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

    public Task StopGuidingAsync() => _guider.StopGuidingAsync(CancellationToken.None);

    /// <summary>What comes next does not wait for the stop to work: only the reason is kept.</summary>
    private async Task StopGuidingAndGoOnAsync(CancellationToken ct) {
        try {
            await _guider.StopGuidingAsync(ct).ConfigureAwait(false);
        } catch (OpenAstroAra.Core.Model.SequenceEntityFailedException ex) {
            OpenAstroAra.Core.Utility.Logger.Warning($"Guiding step: guiding was not stopped: {ex.Message}");
        }
    }

    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "A read for a tuning check: a guider that cannot say its binning leaves the binning as it is.")]
    public async Task<GuideOptics?> ReadGuideOpticsAsync(CancellationToken ct) {
        if (_guider.ConnectedGuiderOrNull() is not { } guider) {
            return null;
        }
        int binning;
        try {
            if (await guider.GetCameraBinningAsync(ct).ConfigureAwait(false) is not int said) {
                return null;
            }
            binning = said;
        } catch (Exception ex) when (ex is not OperationCanceledException) {
            return null;
        }
        var phd2 = _store.GetPhd2Settings();
        if (phd2.GuidePixelSize > 0 && phd2.GuideFocalLength > 0) {
            return new GuideOptics(phd2.GuidePixelSize, phd2.GuideFocalLength, binning);
        }
        // The profile does not say: the guider's own pixel size and unbinned scale give the focal length.
        if (await _guider.TryGetGuideOpticsAsync(ct).ConfigureAwait(false) is { } optics && optics.PixelScaleArcsec > 0) {
            return new GuideOptics(optics.PixelSizeUm, 206.265 * optics.PixelSizeUm / optics.PixelScaleArcsec, binning);
        }
        return null;
    }

    public Task<bool> AllowGuideSwitchAsync(int binning, int exposureMs, CancellationToken ct) => _allowGuideSwitch(binning, exposureMs, ct);

    public async Task<GuidedCheckSample> GuidedCheckAsync(TimeSpan duration, CancellationToken ct) {
        var gate = new object();
        var collecting = false;
        List<double> ra = new(), dec = new(), raPulse = new(), decPulse = new();
        using var tap = _guider.TapSettledGuideSteps((r, d, rp, dp) => {
            lock (gate) {
                if (collecting) {
                    ra.Add(r);
                    dec.Add(d);
                    raPulse.Add(rp);
                    decPulse.Add(dp);
                }
            }
        });
        // Tonight's calibration, reused: the guided check never calibrates again.
        var start = await _guider.TryStartCalibratedTonightAsync(new Progress<OpenAstroAra.Core.Model.ApplicationStatus>(), ct).ConfigureAwait(false);
        if (!start.Started) {
            throw new InvalidOperationException(StartGuidingPlainReason(start.Reason));
        }
        try {
            lock (gate) {
                collecting = true;
            }
            await Task.Delay(duration, ct).ConfigureAwait(false);
        } finally {
            await StopGuidingAndGoOnAsync(CancellationToken.None).ConfigureAwait(false);
        }
        lock (gate) {
            return new GuidedCheckSample(ra.ToList(), dec.ToList(), raPulse.ToList(), decPulse.ToList(), _guider.MainImageScaleArcsec());
        }
    }

    private static string StartGuidingPlainReason(string? error) =>
        string.IsNullOrWhiteSpace(error) ? "Guiding did not start for the guided check."
            : OpenAstroAra.Sequencer.SequenceItem.Guider.StartGuiding.PlainReason(error);

    public Task SetGuideBinningAsync(int binning, CancellationToken ct) => _guider.RequireConnectedGuider().SetCameraBinningAsync(binning, ct);

    public async Task<GuideRateReading?> ReadGuideRatesAsync(CancellationToken ct) =>
        await _telescope.ReadGuideRatesAsync(ct).ConfigureAwait(false) is { } r ? new GuideRateReading(r.Ra, r.Dec, r.CanSet) : null;

    public Task<bool> SetGuideRatesAsync(double siderealFraction, CancellationToken ct) => _telescope.SetGuideRatesAsync(siderealFraction, ct);

    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "A read for a tuning check: a guider that cannot say its step leaves the suggestion out.")]
    public async Task<CalibrationStepCount?> ReadCalibrationStepsAsync(CancellationToken ct) {
        if (_guider.ConnectedGuiderOrNull() is not { } guider) {
            return null;
        }
        var (state, steps, _) = guider.CalibrationRun;
        if (state != "complete" || steps.Count == 0) {
            return null;
        }
        static int Most(IReadOnlyList<OpenAstroAra.Equipment.Equipment.MyGuider.PHD2.PhdEvents.PhdEventCalibrating> steps, string dir) =>
            steps.Where(s => string.Equals(s.Direction, dir, StringComparison.OrdinalIgnoreCase)).Select(s => s.Step).DefaultIfEmpty(0).Max();
        int? stepMs;
        try {
            stepMs = await guider.GetCalibrationStepMsAsync(ct).ConfigureAwait(false);
        } catch (Exception ex) when (ex is not OperationCanceledException) {
            stepMs = null;
        }
        return new CalibrationStepCount(Most(steps, "West"), Most(steps, "North"), stepMs);
    }

    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "A read for a tuning step: a guider that cannot say leaves its calibration step as it is.")]
    public async Task<(int? StepMs, int? DistancePx)> ReadCalibrationSetupAsync(CancellationToken ct) {
        if (_guider.ConnectedGuiderOrNull() is not { } guider) {
            return (null, null);
        }
        try {
            return (await guider.GetCalibrationStepMsAsync(ct).ConfigureAwait(false),
                await guider.GetCalibrationDistancePxAsync(ct).ConfigureAwait(false));
        } catch (Exception ex) when (ex is not OperationCanceledException) {
            return (null, null);
        }
    }

    public Task SetCalibrationStepMsAsync(int ms, CancellationToken ct) =>
        _guider.RequireConnectedGuider().SetCalibrationStepMsAsync(ms, ct);

    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "A read for a tuning step: without the stored calibration the step is calculated instead.")]
    public async Task<(double RaRatePxPerSec, double? DecDeg)?> ReadLastCalibrationRateAsync(CancellationToken ct) {
        if (_guider.ConnectedGuiderOrNull() is not { } guider) {
            return null;
        }
        try {
            return await guider.GetCalibrationDataAsync(ct).ConfigureAwait(false) is { Calibrated: true, XRatePxPerSec: double rate } d && rate > 0
                ? (rate, d.DeclinationDeg) : null;
        } catch (Exception ex) when (ex is not OperationCanceledException) {
            return null;
        }
    }

    public async Task<double?> ReadStarSnrAsync(CancellationToken ct) => (await _live.GetAsync(ct).ConfigureAwait(false)).Snr;

    public async Task<GuiderAdvancedSettingsDto?> ReadGuiderAdvancedAsync(CancellationToken ct) =>
        await _live.GetAdvancedAsync(ct).ConfigureAwait(false) is { Connected: true } view ? view.Current : null;

    public Task<IReadOnlyList<string>> ApplyAssistantAsync(IReadOnlyList<string> which, CancellationToken ct) =>
        _live.ApplyGuidingAssistantAsync(which, ct);

    public Task SendDecModeAsync() => _guider.SendDecGuideModeAsync(CancellationToken.None);

    public Task PushTuningAsync(CancellationToken ct) => _guider.PushGuiderTuningAsync(null, ct);
}
