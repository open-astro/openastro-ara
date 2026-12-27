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
using OpenAstroAra.Server.Contracts;
using System;
using System.Collections.Generic;
using System.Diagnostics.CodeAnalysis;
using System.Globalization;
using System.Linq;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Server.Services;

/// <summary>What guide darks need from the rig. The daemon's <see cref="GuideDarksRig"/> drives the guider and the
/// cover; tests hand in a fake.</summary>
public interface IGuideDarksRig {
    /// <summary>The profile's guider settings (guide camera, gain, guide optics, guide exposure).</summary>
    Phd2SettingsDto? Settings();
    bool GuiderConnected();
    /// <summary>Guiding, calibrating, paused or star lost: no dark build then.</summary>
    bool GuiderBusy();
    /// <summary>The guide camera's cooler setpoint while its cooler is on, else null.</summary>
    Task<double?> CoolerSetpointAsync(CancellationToken ct);
    /// <summary>The binning the guider runs its camera at now (1 when it cannot say).</summary>
    Task<int> BinningAsync(CancellationToken ct);
    /// <summary>Set the guide camera's binning; returns the binning the guider runs at afterwards.</summary>
    Task<int> SetBinningAsync(int binning, CancellationToken ct);
    /// <summary>"device" when Ara can close a cover in front of the guide camera's optics, else "ask".</summary>
    string CoverKind();
    /// <summary>Close (false) or open (true) that cover and wait until it is there; false when it did not get there.</summary>
    Task<bool> SetCoverAsync(bool open, CancellationToken ct);
    /// <summary>Two test frames at the current binning, a short one and a long one: their mean levels (ADU) and
    /// the stars found in the long one.</summary>
    Task<GuideDarksLightSample> LightSampleAsync(int shortMs, int longMs, CancellationToken ct);
    /// <summary>Build the guider's dark library over the exposures from <paramref name="minMs"/> to
    /// <paramref name="maxMs"/>, then load it. Returns the guider's dark file.</summary>
    Task<string?> BuildAsync(int minMs, int maxMs, int frames, CancellationToken ct);
    /// <summary>Keep a copy of the guider's dark file for <paramref name="binning"/>; false when Ara cannot (the guider runs
    /// on another computer, or the file cannot be read).</summary>
    Task<bool> KeepCopyAsync(string libraryPath, int binning);
    /// <summary>Put the kept copy for <paramref name="binning"/> in place of the guider's dark file; false when it cannot.</summary>
    Task<bool> PutCopyInPlaceAsync(string libraryPath, int binning);
}

/// <summary>Two test frames of a dark build's light check.</summary>
public sealed record GuideDarksLightSample(double ShortMean, double LongMean, int Stars);

/// <summary>Guide darks rules. Pure.</summary>
public static class GuideDarksRules {

    /// <summary>The guide exposures Ara may pick by itself (ms): the whole self-tune range.</summary>
    public const int SelfTuneMinMs = 500, SelfTuneMaxMs = 4000;

    /// <summary>Ara bins the guide camera 2×2 when the guide image scale at 1×1 is finer than this (″/px).</summary>
    public const double BinTwoBelowArcsecPerPx = 0.5;

    /// <summary>Darks older than this are built again.</summary>
    public const int MaxAgeDays = 90;

    /// <summary>A cooled camera whose setpoint moved more than this needs new darks.</summary>
    public const double SetpointToleranceC = 2.0;

    /// <summary>Frames per exposure: the guider's own default.</summary>
    public const int FramesPerExposure = 5;

    /// <summary>Test frames of the light check (ms).</summary>
    public const int LightCheckShortMs = 500, LightCheckLongMs = 4000;

    /// <summary>Stars in a capped test frame that say the scope is not covered.</summary>
    public const int LightCheckMaxStars = 3;

    /// <summary>How much brighter the long test frame may be than the short one before it reads as light: a quarter of
    /// the short frame's level (its bias), and never less than <see cref="LightCheckMinRise"/> ADU. Dark current over
    /// 3.5 s is a few ADU; light through a guide scope adds far more.</summary>
    public const double LightCheckRiseFraction = 0.25, LightCheckMinRise = 50;

    /// <summary>The guider's exposure list (ms), as PHD2 offers it: a build captures each one between its bounds.</summary>
    public static readonly IReadOnlyList<int> GuiderExposuresMs =
        [10, 20, 50, 100, 200, 500, 1000, 1500, 2000, 2500, 3000, 3500, 4000, 4500, 5000, 6000, 7000, 8000, 9000, 10000, 15000];

    /// <summary>Extra time per binning for the binning change and loading the darks (s).</summary>
    public const int PerBinningOverheadSec = 20;

    /// <summary>The guide camera as darks know it: its Alpaca UniqueID when it has one, else its choice and id.</summary>
    public static string CameraKey(Phd2SettingsDto? s) {
        if (s is null) {
            return string.Empty;
        }
        var camera = string.IsNullOrWhiteSpace(s.GuiderCameraAlpacaUniqueId)
            ? (s.GuiderCamera ?? string.Empty).Trim()
            : "uid:" + s.GuiderCameraAlpacaUniqueId.Trim();
        return camera + "|" + (s.GuiderCameraId ?? string.Empty).Trim();
    }

    /// <summary>The guide image scale at 1×1 (″/px), or null without guide optics.</summary>
    public static double? ScaleArcsecPerPx(Phd2SettingsDto? s) =>
        s is { GuideFocalLength: > 0, GuidePixelSize: > 0 } ? 206.265 * s.GuidePixelSize / s.GuideFocalLength : null;

    /// <summary>The binnings Ara may guide with: 1×1, and 2×2 when the image scale is finer than
    /// <see cref="BinTwoBelowArcsecPerPx"/> (or not known yet) and the camera did not refuse it.</summary>
    public static IReadOnlyList<int> Binnings(Phd2SettingsDto? s, GuideDarksRecordDto? record) {
        var scale = ScaleArcsecPerPx(s);
        var two = (scale is null || scale < BinTwoBelowArcsecPerPx)
            && !(record is not null && record.BinTwoUnsupported && record.CameraKey == CameraKey(s));
        return two ? [1, 2] : [1];
    }

    /// <summary>The exposures a build covers: the self-tune range, widened to the profile's own guide exposure.</summary>
    public static (int MinMs, int MaxMs) ExposureRange(Phd2SettingsDto? s) {
        var chosen = s?.GuideExposureMs ?? 0;
        return chosen > 0 ? (Math.Min(SelfTuneMinMs, chosen), Math.Max(SelfTuneMaxMs, chosen)) : (SelfTuneMinMs, SelfTuneMaxMs);
    }

    /// <summary>The build's time (s): frames × the exposures it captures, per binning, plus the binning change.</summary>
    public static int EstimateSeconds(int binnings, int minMs, int maxMs, int frames = FramesPerExposure) {
        var perBinningMs = GuiderExposuresMs.Where(ms => ms >= minMs && ms <= maxMs).Sum() * (long)frames;
        return (int)Math.Ceiling(binnings * (perBinningMs / 1000.0 + PerBinningOverheadSec))
            + (int)Math.Ceiling((LightCheckShortMs + LightCheckLongMs) / 1000.0);
    }

    /// <summary>Do the darks match this binning and exposure, on this camera, gain and cooler setpoint now? Null when
    /// they do, else the reason (see <see cref="GuideDarksMatchDto"/>).</summary>
    public static string? Mismatch(GuideDarksRecordDto? record, string cameraKey, int gain, double? setpointC,
            DateTimeOffset now, int binning, int exposureMs) {
        if (record is null || record.Sets.Count == 0) {
            return "none";
        }
        if (!string.Equals(record.CameraKey, cameraKey, StringComparison.Ordinal)) {
            return "camera";
        }
        if (record.Gain != gain) {
            return "gain";
        }
        if (record.CoolerSetpointC is null != setpointC is null
            || (record.CoolerSetpointC is double then && setpointC is double nowC && Math.Abs(then - nowC) > SetpointToleranceC)) {
            return "temperature";
        }
        var set = record.Sets.FirstOrDefault(x => x.Binning == binning);
        if (set is null) {
            return "binning";
        }
        if (now - set.BuiltAtUtc > TimeSpan.FromDays(MaxAgeDays)) {
            return "old";
        }
        if (exposureMs < set.MinExposureMs || exposureMs > set.MaxExposureMs) {
            return "exposure";
        }
        if (binning != record.LiveBinning && !set.Kept) {
            return "not_kept";
        }
        return null;
    }

    /// <summary>The light check: null when the test frames look dark, else "stars" or "light".</summary>
    public static string? Light(GuideDarksLightSample sample) {
        ArgumentNullException.ThrowIfNull(sample);
        if (sample.Stars >= LightCheckMaxStars) {
            return "stars";
        }
        var allowed = Math.Max(LightCheckMinRise, LightCheckRiseFraction * Math.Max(0, sample.ShortMean));
        return sample.LongMean - sample.ShortMean > allowed ? "light" : null;
    }
}

/// <summary>
/// Guide darks (the Checklist's Guiding step, item J): the guide camera's darks always match what Ara guides with.
/// One build covers every binning Ara may pick (<see cref="GuideDarksRules.Binnings"/>) over the whole self-tune
/// exposure range, behind a cover Ara closes itself or a cap the person puts on; a light check stops a build that
/// sees light or stars. Ara switches binning or exposure only to a combination with matching darks
/// (<see cref="BeforeSwitchAsync"/>); otherwise it keeps the current one and a build waits.
/// </summary>
public sealed partial class GuideDarksService : IDisposable {

    public const string Idle = "idle", WaitingCap = "waiting_cap", ClosingCover = "closing_cover", Checking = "checking",
        Building = "building", OpeningCover = "opening_cover", Done = "done", Failed = "failed", Stopped = "stopped";

    private readonly IGuideDarksRig _rig;
    private readonly IProfileStore? _store;
    private readonly Func<DateTimeOffset> _clock;
    private readonly ILogger _logger;
    private readonly object _gate = new();
    private string _state = Idle;
    private string? _message;
    private int _step;
    private int _steps;
    private DateTimeOffset? _startedAt;
    private CancellationTokenSource? _cts;
    private Task _run = Task.CompletedTask;
    private bool _disposed;

    public GuideDarksService(IGuideDarksRig rig, IProfileStore? store, Func<DateTimeOffset>? clock = null, ILogger<GuideDarksService>? logger = null) {
        _rig = rig ?? throw new ArgumentNullException(nameof(rig));
        _store = store;
        _clock = clock ?? (() => DateTimeOffset.UtcNow);
        _logger = (ILogger?)logger ?? NullLogger.Instance;
    }

    /// <summary>The build in flight (completed when none); tests wait on it.</summary>
    internal Task RunTask {
        get {
            lock (_gate) {
                return _run;
            }
        }
    }

    private bool RunningLocked => _state is WaitingCap or ClosingCover or Checking or Building or OpeningCover;

    /// <summary>A build runs, its last steps included (the binning put back, the cover opened again). A build that only waits
    /// for the person's cap does not run: nothing is using the guide camera.</summary>
    public bool IsRunning => !RunTask.IsCompleted;

    public GuideDarksRecordDto? Record() => ReadQuietly(() => _store?.GetCalibrationState().GuideDarks);

    /// <summary>
    /// Are there guide darks for this binning and exposure, on the guide camera, gain and cooler setpoint now?
    /// </summary>
    public async Task<GuideDarksMatchDto> MatchAsync(int binning, int exposureMs, CancellationToken ct) {
        var settings = _rig.Settings();
        var setpoint = await SetpointQuietlyAsync(ct).ConfigureAwait(false);
        var reason = GuideDarksRules.Mismatch(Record(), GuideDarksRules.CameraKey(settings), settings?.GuideCameraGain ?? 0,
            setpoint, _clock(), binning, exposureMs);
        return new GuideDarksMatchDto(reason is null, reason, binning, exposureMs);
    }

    /// <summary>
    /// The rule for every guide binning or exposure switch Ara makes by itself: call this first. Allowed when guide
    /// darks match the new binning and exposure; for another binning, the kept dark file for it is put in place of the
    /// guider's first (the caller then changes the binning, which makes the guider load it). Not allowed: keep the
    /// current binning and exposure; a dark build for the new one now waits (<see cref="GuideDarksDto.Missing"/>).
    /// </summary>
    public async Task<GuideDarksSwitchDto> BeforeSwitchAsync(int binning, int exposureMs, CancellationToken ct) {
        var match = await MatchAsync(binning, exposureMs, ct).ConfigureAwait(false);
        var record = Record();
        if (match.Matching && record is not null) {
            if (binning == record.LiveBinning) {
                return new GuideDarksSwitchDto(true, null, false);
            }
            if (record.LibraryPath is { } path && await _rig.PutCopyInPlaceAsync(path, binning).ConfigureAwait(false)) {
                Save(record with { LiveBinning = binning });
                LogSwitchAllowed(binning, exposureMs);
                return new GuideDarksSwitchDto(true, null, false);
            }
            match = match with { Matching = false, Reason = "not_kept" };
        }
        ScheduleBuild(binning);
        LogSwitchRefused(binning, exposureMs, match.Reason ?? "none");
        return new GuideDarksSwitchDto(false, match.Reason, true);
    }

    /// <summary>A build for <paramref name="binning"/> waits: the Guiding step and Rig setup offer it.</summary>
    private void ScheduleBuild(int binning) {
        var settings = _rig.Settings();
        var record = Record() ?? new GuideDarksRecordDto(GuideDarksRules.CameraKey(settings), settings?.GuideCameraGain ?? 0, null, []);
        var pending = (record.PendingBinnings ?? []).Union([binning]).Order().ToList();
        Save(record with { PendingBinnings = pending });
    }

    public async Task<GuideDarksDto> GetAsync(CancellationToken ct) {
        string state;
        string? message;
        int step, steps;
        DateTimeOffset? started;
        lock (_gate) {
            state = _state;
            message = _message;
            step = _step;
            steps = _steps;
            started = _startedAt;
        }
        var settings = _rig.Settings();
        var record = Record();
        var binnings = GuideDarksRules.Binnings(settings, record);
        var (min, max) = GuideDarksRules.ExposureRange(settings);
        var missingReason = await MissingReasonAsync(settings, record, binnings, min, max, ct).ConfigureAwait(false);
        return new GuideDarksDto(
            State: state,
            Cover: CoverKindQuietly(),
            Binnings: binnings,
            ExposureMinMs: min,
            ExposureMaxMs: max,
            EstimateSec: GuideDarksRules.EstimateSeconds(binnings.Count, min, max),
            Missing: missingReason is not null,
            MissingReason: missingReason,
            Record: record,
            Step: step,
            Steps: steps,
            StartedAtUtc: started,
            Message: message);
    }

    /// <summary>Darks missing: null when every binning Ara may guide with has darks over the whole range and no
    /// switch waits for a build; else the first reason.</summary>
    public async Task<string?> MissingReasonAsync(CancellationToken ct) {
        var settings = _rig.Settings();
        var record = Record();
        var (min, max) = GuideDarksRules.ExposureRange(settings);
        return await MissingReasonAsync(settings, record, GuideDarksRules.Binnings(settings, record), min, max, ct).ConfigureAwait(false);
    }

    private async Task<string?> MissingReasonAsync(Phd2SettingsDto? settings, GuideDarksRecordDto? record,
            IReadOnlyList<int> binnings, int min, int max, CancellationToken ct) {
        if (string.IsNullOrWhiteSpace(settings?.GuiderCamera) && string.IsNullOrWhiteSpace(settings?.GuiderCameraAlpacaUniqueId)) {
            return null; // no guide camera in the profile: nothing to build darks for
        }
        if (record?.PendingBinnings is { Count: > 0 }) {
            return "pending";
        }
        var setpoint = await SetpointQuietlyAsync(ct).ConfigureAwait(false);
        var camera = GuideDarksRules.CameraKey(settings);
        var gain = settings?.GuideCameraGain ?? 0;
        var now = _clock();
        foreach (var binning in binnings) {
            foreach (var ms in new[] { min, max }) {
                var reason = GuideDarksRules.Mismatch(record, camera, gain, setpoint, now, binning, ms);
                if (reason is not null and not "not_kept") {
                    return reason;
                }
            }
        }
        return null;
    }

    /// <summary>Start a build. With a cover Ara can close it starts at once; else it waits for the person's cap
    /// (<see cref="Continue"/>). Refused (409) without a connected guider, while guiding, or while one runs.</summary>
    public GuideDarksDto Start() {
        if (!_rig.GuiderConnected()) {
            throw new InvalidOperationException("Connect the guider first: guide darks are taken with the guide camera.");
        }
        if (_rig.GuiderBusy()) {
            throw new InvalidOperationException("Stop guiding first: guide darks need the guide camera.");
        }
        var device = CoverKindQuietly() == "device";
        lock (_gate) {
            ObjectDisposedException.ThrowIf(_disposed, this);
            if (RunningLocked) {
                throw new InvalidOperationException("Guide darks are already being built.");
            }
            _message = null;
            _step = 0;
            _steps = 0;
            _startedAt = null;
            if (device) {
                BeginLocked(useCover: true);
            } else {
                _state = WaitingCap;
            }
        }
        return Snapshot();
    }

    /// <summary>The person capped the guide scope: the build goes on.</summary>
    public GuideDarksDto Continue() {
        lock (_gate) {
            if (_state != WaitingCap) {
                throw new InvalidOperationException("No guide dark build is waiting for the cap.");
            }
            BeginLocked(useCover: false);
        }
        return Snapshot();
    }

    private void BeginLocked(bool useCover) {
        _cts?.Dispose();
        _cts = new CancellationTokenSource();
        _startedAt = _clock();
        _state = useCover ? ClosingCover : Checking;
        var token = _cts.Token;
        _run = Task.Run(() => RunAsync(useCover, token), CancellationToken.None);
    }

    /// <summary>Stop a build (or the wait for the cap). A cover Ara closed is opened again. The guider has no cancel for the
    /// library it shoots: that one finishes first, then the cover opens and this returns.</summary>
    public async Task StopAsync() {
        Task run;
        CancellationTokenSource? cts;
        lock (_gate) {
            if (_state == WaitingCap) {
                _state = Stopped;
                return;
            }
            if (!RunningLocked) {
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

    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "Background build boundary: the guider, the cover and the frame fetch can throw anything; the build ends failed with the reason, never an unobserved task fault.")]
    private async Task RunAsync(bool useCover, CancellationToken ct) {
        var closedCover = false;
        int? startBinning = null;
        int? current = null;
        try {
            if (useCover) {
                if (!await _rig.SetCoverAsync(open: false, ct).ConfigureAwait(false)) {
                    Fail("The cover did not close. Close it, or put the cap on the guide scope, then try again.");
                    return;
                }
                closedCover = true;
            }
            SetState(Checking);
            var light = GuideDarksRules.Light(await _rig.LightSampleAsync(GuideDarksRules.LightCheckShortMs, GuideDarksRules.LightCheckLongMs, ct)
                .ConfigureAwait(false));
            if (light is not null) {
                Fail(light == "stars"
                    ? "The guide camera sees stars. Cover the guide scope fully, then try again."
                    : "The guide camera sees light. Cover the guide scope fully, then try again.");
                return;
            }
            var settings = _rig.Settings();
            var record = Record();
            var binnings = GuideDarksRules.Binnings(settings, record);
            var (min, max) = GuideDarksRules.ExposureRange(settings);
            startBinning = await _rig.BinningAsync(ct).ConfigureAwait(false);
            // The binning in use is built last, so the guider ends with darks for what it guides with.
            var order = binnings.Where(b => b != startBinning).Append(startBinning.Value).Distinct().ToList();
            lock (_gate) {
                _steps = order.Count;
            }
            var setpoint = await SetpointQuietlyAsync(ct).ConfigureAwait(false);
            var sets = new List<GuideDarkSetDto>();
            var binTwoUnsupported = false;
            string? path = null;
            current = startBinning.Value;
            for (var i = 0; i < order.Count; i++) {
                var binning = order[i];
                lock (_gate) {
                    _step = i + 1;
                    _state = Building;
                }
                if (binning != current) {
                    current = await _rig.SetBinningAsync(binning, ct).ConfigureAwait(false);
                    if (current != binning) {
                        // The camera cannot bin this way: Ara never picks it.
                        binTwoUnsupported |= binning == 2;
                        LogBinningRefused(binning, current.Value);
                        continue;
                    }
                }
                path = await _rig.BuildAsync(min, max, GuideDarksRules.FramesPerExposure, ct).ConfigureAwait(false) ?? path;
                var kept = path is not null && await _rig.KeepCopyAsync(path, binning).ConfigureAwait(false);
                sets.Add(new GuideDarkSetDto(binning, min, max, _clock(), kept));
            }
            if (current != startBinning.Value) {
                current = await _rig.SetBinningAsync(startBinning.Value, ct).ConfigureAwait(false);
            }
            var cameraKey = GuideDarksRules.CameraKey(settings);
            Save(new GuideDarksRecordDto(cameraKey, settings?.GuideCameraGain ?? 0, setpoint, sets,
                LiveBinning: startBinning.Value, LibraryPath: path, BinTwoUnsupported: binTwoUnsupported, PendingBinnings: []));
            LogBuilt(sets.Count, min, max);
            SetState(Done);
        } catch (OperationCanceledException) when (ct.IsCancellationRequested) {
            SetState(Stopped);
        } catch (Exception ex) {
            LogBuildFailed(ex);
            Fail("The guide darks could not be built: " + ex.Message);
        } finally {
            // A build that ended at another binning puts the guider back on the one it guided with.
            if (startBinning is int start && current is int now && now != start) {
                await RestoreBinningQuietlyAsync(start).ConfigureAwait(false);
            }
            if (closedCover) {
                lock (_gate) {
                    if (_state == Done) {
                        _state = OpeningCover;
                    }
                }
                var opened = await OpenCoverQuietlyAsync().ConfigureAwait(false);
                lock (_gate) {
                    if (_state == OpeningCover) {
                        _state = Done;
                    }
                    if (!opened && _message is null) {
                        _message = "The cover did not open again. Open it before you image.";
                    }
                }
            }
        }
    }

    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "Putting the binning back after a failed or stopped build is best-effort; a fault is logged.")]
    private async Task RestoreBinningQuietlyAsync(int binning) {
        try {
            await _rig.SetBinningAsync(binning, CancellationToken.None).ConfigureAwait(false);
        } catch (Exception ex) {
            LogBinningNotRestored(binning, ex);
        }
    }

    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "Opening the cover after a build is best-effort: a fault is told to the person, never a daemon fault.")]
    private async Task<bool> OpenCoverQuietlyAsync() {
        try {
            return await _rig.SetCoverAsync(open: true, CancellationToken.None).ConfigureAwait(false);
        } catch (Exception ex) {
            LogCoverOpenFailed(ex);
            return false;
        }
    }

    private void Fail(string message) {
        lock (_gate) {
            _state = Failed;
            _message = message;
        }
    }

    private void SetState(string state) {
        lock (_gate) {
            _state = state;
        }
    }

    private GuideDarksDto Snapshot() {
        var settings = _rig.Settings();
        var record = Record();
        var binnings = GuideDarksRules.Binnings(settings, record);
        var (min, max) = GuideDarksRules.ExposureRange(settings);
        lock (_gate) {
            return new GuideDarksDto(_state, CoverKindQuietly(), binnings, min, max,
                GuideDarksRules.EstimateSeconds(binnings.Count, min, max), false, null, record, _step, _steps, _startedAt, _message);
        }
    }

    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "A profile-store fault only loses the note; the darks themselves are on the guider.")]
    private void Save(GuideDarksRecordDto record) {
        try {
            if (_store is not null) {
                _store.PutCalibrationState(_store.GetCalibrationState() with { GuideDarks = record });
            }
        } catch (Exception ex) {
            LogRecordNotKept(ex);
        }
    }

    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "A cooler read is advisory: no answer reads as no cooler.")]
    private async Task<double?> SetpointQuietlyAsync(CancellationToken ct) {
        try {
            return await _rig.CoolerSetpointAsync(ct).ConfigureAwait(false);
        } catch (Exception ex) when (ex is not OperationCanceledException) {
            return null;
        }
    }

    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "No answer about the cover means asking the person, the safe way.")]
    private string CoverKindQuietly() {
        try {
            return _rig.CoverKind();
        } catch (Exception) {
            return "ask";
        }
    }

    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "A profile read fault reads as no record.")]
    private static T? ReadQuietly<T>(Func<T?> read) where T : class {
        try {
            return read();
        } catch (Exception) {
            return null;
        }
    }

    public void Dispose() {
        lock (_gate) {
            _disposed = true;
            _cts?.Cancel();
            _cts?.Dispose();
            _cts = null;
        }
    }

    [LoggerMessage(Level = LogLevel.Information, Message = "Guide darks: switch to {Binning}x{Binning} at {ExposureMs} ms allowed, its darks put in place")]
    private partial void LogSwitchAllowed(int binning, int exposureMs);

    [LoggerMessage(Level = LogLevel.Information, Message = "Guide darks: switch to {Binning}x{Binning} at {ExposureMs} ms refused ({Reason}); the current binning and exposure stay, a dark build waits")]
    private partial void LogSwitchRefused(int binning, int exposureMs, string reason);

    [LoggerMessage(Level = LogLevel.Information, Message = "Guide darks: the camera answered {Got}x{Got} when asked for {Binning}x{Binning}; that binning is skipped")]
    private partial void LogBinningRefused(int binning, int got);

    [LoggerMessage(Level = LogLevel.Information, Message = "Guide darks built for {Binnings} binning(s), {MinMs}-{MaxMs} ms")]
    private partial void LogBuilt(int binnings, int minMs, int maxMs);

    [LoggerMessage(Level = LogLevel.Warning, Message = "Guide darks: the build failed")]
    private partial void LogBuildFailed(Exception ex);

    [LoggerMessage(Level = LogLevel.Warning, Message = "Guide darks: the cover did not open after the build")]
    private partial void LogCoverOpenFailed(Exception ex);

    [LoggerMessage(Level = LogLevel.Warning, Message = "Guide darks: the guider's binning could not be put back to {Binning}x{Binning}")]
    private partial void LogBinningNotRestored(int binning, Exception ex);

    [LoggerMessage(Level = LogLevel.Warning, Message = "Guide darks: the record could not be kept in the profile")]
    private partial void LogRecordNotKept(Exception ex);
}
