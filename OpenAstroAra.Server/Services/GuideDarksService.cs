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
using OpenAstroAra.Equipment.Equipment.MyGuider.PHD2;
using OpenAstroAra.Server.Contracts;
using OpenAstroAra.Server.Contracts.Refusals;
using OpenAstroAra.Server.Contracts.WsEvents;
using System;
using System.Collections.Generic;
using System.Diagnostics.CodeAnalysis;
using System.Globalization;
using System.Linq;
using System.Text.Json.Nodes;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Server.Services;

/// <summary>What guide darks need from the rig. The daemon's <see cref="GuideDarksRig"/> drives the guider and the
/// cover; tests hand in a fake.</summary>
public interface IGuideDarksRig {
    /// <summary>The profile's guider settings (guide camera, gain, guide optics, guide exposure).</summary>
    Phd2SettingsDto? Settings();
    /// <summary>The active profile: a record belongs to the profile its build started under.</summary>
    Guid? ProfileId();
    bool GuiderConnected();
    /// <summary>Guiding, calibrating, paused or star lost: no dark build then.</summary>
    bool GuiderBusy();
    /// <summary>Throws <see cref="GuiderOutOfStepException"/> while the guider does not hold the profile's settings.</summary>
    void ThrowIfOutOfStep();
    /// <summary>The guide camera sees through the main optics (off-axis guider): a cap or cover on it covers the main
    /// camera too.</summary>
    bool SharesMainOptics();
    /// <summary>The guide camera's cooler setpoint while its cooler is on, else null.</summary>
    Task<double?> CoolerSetpointAsync(CancellationToken ct);
    /// <summary>What the connected guider says about its camera and its darks; null without a guider that answers.</summary>
    Task<GuideDarksFacts?> FactsAsync(CancellationToken ct);
    /// <summary>Set the guide camera's binning; returns the binning the guider runs at afterwards.</summary>
    /// <param name="quiet">A failure posts no notification: the person heard of the first one, and the page tells the rest.</param>
    Task<int> SetBinningAsync(int binning, CancellationToken ct, bool quiet = false);
    /// <summary>The guide exposure the guider uses now (ms), or null when it does not say.</summary>
    Task<int?> ExposureAsync(CancellationToken ct);
    Task SetExposureAsync(int exposureMs, CancellationToken ct);
    /// <summary>"device" when Ara can close a cover in front of the guide camera's optics, else "ask".</summary>
    string CoverKind();
    /// <summary>Is that cover open now? Waits for one that moves.</summary>
    Task<bool> CoverOpenAsync(CancellationToken ct);
    /// <summary>Close (false) or open (true) that cover and wait until it is there; false when it did not get there.</summary>
    Task<bool> SetCoverAsync(bool open, CancellationToken ct);
    /// <summary>Two test frames at the current binning, a short one and a long one, for the light check
    /// (<see cref="GuideDarksLightCheck"/>).</summary>
    Task<GuideDarksTestFrames> LightSampleAsync(int shortMs, int longMs, CancellationToken ct);
    /// <summary>Hold the guider's one calibration build (dark library or defect map) until disposed. Throws
    /// <see cref="CalibrationBuildInProgressException"/> while another holds it. <paramref name="puttingBack"/>: no darks are
    /// taken, Ara only puts back what an earlier build changed.</summary>
    IDisposable ClaimBuild(bool puttingBack = false);
    /// <summary>Does the guider know <c>cancel_dark_build</c>? Asking ends a build that it still runs.</summary>
    Task<bool> CanCancelBuildAsync(CancellationToken ct);
    /// <summary>The guider says that it takes darks now, whoever asked for them.</summary>
    Task<bool> GuiderTakesDarksAsync(CancellationToken ct);
    /// <summary>The guider answers, it is in no dark build and no setup activity has the guide camera. A guider whose link
    /// dropped in a build finishes it.</summary>
    Task<bool> GuiderFreeAsync(CancellationToken ct);
    /// <summary>One dark library call to the guider, its progress told as it goes. With
    /// <see cref="GuideDarksCall.CanCancel"/>, <paramref name="ct"/> ends it (<see cref="OperationCanceledException"/>);
    /// a guider without the command finishes the call.</summary>
    Task<GuideDarksBuilt> BuildAsync(GuideDarksCall part, Action<GuideDarksFrame> onFrame, CancellationToken ct);
    /// <summary>What the guider corrects its frames with: its dark file, its defect map, or (neither) nothing.</summary>
    Task SetLoadedAsync(bool darks, bool defectMap, CancellationToken ct);
    /// <summary>Delete the guider's dark file.</summary>
    Task DeleteLibraryAsync(CancellationToken ct);
    /// <summary>Copy between the guider's dark file (<see cref="GuideDarksRules.GuiderFile"/>) and a named copy beside it;
    /// false when Ara cannot. It works without a link to the guider; whether the guider's files are on this computer is
    /// <see cref="GuideDarksFacts.KeepsCopies"/>.</summary>
    Task<bool> CopyAsync(string libraryPath, string source, string target);
    bool HasCopy(string libraryPath, string name);
    /// <summary>The names of the copies beside the guider's dark file.</summary>
    IReadOnlyList<string> Copies(string libraryPath);
    /// <summary>Remove a named copy; nothing when there is none.</summary>
    Task RemoveCopyAsync(string libraryPath, string name);
    /// <summary>Send one of the <c>guider.dark_library.*</c> events.</summary>
    Task PublishAsync(WsEvent type, JsonObject payload);
}

/// <summary>What the connected guider says: its camera's binning now (null: it does not say, as while the camera is not
/// connected), the exposures it offers (empty: it does not say), its dark file, and whether Ara can keep copies of that file
/// beside it.</summary>
public sealed record GuideDarksFacts(int? Binning, IReadOnlyList<int> ExposuresMs, GuideDarksLibrary? Library, bool KeepsCopies);

/// <summary>The guider's dark file. <c>Compatible</c>: its frame size is the camera's now. The guider says nothing of the
/// gain, temperature or day it was taken.</summary>
public sealed record GuideDarksLibrary(string? Path, bool Exists, bool Compatible, bool Loaded, bool DefectMapLoaded,
    int Count = 0, int MinExposureMs = 0, int MaxExposureMs = 0);

/// <summary>One dark library call: every exposure the guider offers from <c>MinMs</c> to <c>MaxMs</c>.
/// <c>Clear</c>: the new darks replace the guider's; else they join them.</summary>
public sealed record GuideDarksCall(int MinMs, int MaxMs, int Frames, bool Clear, string? Notes, bool LoadAfter, bool CanCancel);

/// <summary>The guider's progress within one call.</summary>
public sealed record GuideDarksFrame(int ExposureIndex, int ExposureMs, int Frame, int FrameCount);

/// <summary>What one call built.</summary>
public sealed record GuideDarksBuilt(string? Path, int GuiderProfileId, IReadOnlyList<int> ExposuresMs);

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

    /// <summary>The guider's exposure list (ms), as PHD2 offers it: a build captures each one between its bounds.</summary>
    public static readonly IReadOnlyList<int> GuiderExposuresMs =
        [10, 20, 50, 100, 200, 500, 1000, 1500, 2000, 2500, 3000, 3500, 4000, 4500, 5000, 6000, 7000, 8000, 9000, 10000, 15000];

    /// <summary>The longest exposure the guider's dark library takes (ms).</summary>
    public const int MaxExposureMs = 600_000;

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

    /// <summary>The two test frames' time (s).</summary>
    public const int LightCheckSec = (LightCheckShortMs + LightCheckLongMs + 999) / 1000;

    /// <summary>The build's time (s): frames × the exposures it captures, per binning, plus the binning change.</summary>
    public static int EstimateSeconds(int binnings, int minMs, int maxMs, int frames = FramesPerExposure, IReadOnlyList<int>? offered = null) {
        var perBinningMs = Exposures(offered, minMs, maxMs).Sum(ms => (long)ms) * frames;
        return (int)Math.Ceiling(binnings * (perBinningMs / 1000.0 + PerBinningOverheadSec)) + LightCheckSec;
    }

    /// <summary>The exposures the guider builds from <paramref name="minMs"/> to <paramref name="maxMs"/>, rising.
    /// <paramref name="offered"/>: its own list; null or empty when it does not say.</summary>
    public static IReadOnlyList<int> Exposures(IReadOnlyList<int>? offered, int minMs, int maxMs) =>
        Offered(offered).Where(ms => ms >= minMs && ms <= maxMs).ToList();

    public static IReadOnlyList<int> Offered(IReadOnlyList<int>? offered) => offered is { Count: > 0 } ? offered : GuiderExposuresMs;

    /// <summary>The binnings a person may choose: 1×1, 2×2 unless this camera refused it, and the one in use.</summary>
    public static IReadOnlyList<int> BinningChoices(Phd2SettingsDto? s, GuideDarksRecordDto? record, int? live) {
        var refused = record is { BinTwoUnsupported: true } && record.CameraKey == CameraKey(s);
        IEnumerable<int> all = refused ? [1] : [1, 2];
        return (live is int now ? all.Union([now]) : all).Order().ToList();
    }

    /// <summary>What a build covers when nobody chose: the binnings Ara may guide with and the one in use. Where darks for
    /// one binning exist at a time (<paramref name="oneBinning"/>), the binning Ara waits to switch to, else the one in use.</summary>
    public static IReadOnlyList<int> DefaultBinnings(Phd2SettingsDto? s, GuideDarksRecordDto? record, int? live, bool oneBinning) {
        var choices = BinningChoices(s, record, live);
        if (oneBinning) {
            var pending = (record?.PendingBinnings ?? []).Intersect(choices).ToList();
            return [pending.Count > 0 ? pending.Max() : live ?? record?.LiveBinning ?? 1];
        }
        var may = Binnings(s, record);
        return (live is int now ? may.Union([now]) : may).Order().ToList();
    }

    /// <summary>The names <see cref="IGuideDarksRig.CopyAsync"/> takes: the guider's own dark file, what it held before a
    /// build that began at this binning, and the copy for a binning, which a build first makes under its new name.</summary>
    public const string GuiderFile = "guider";
    private const string BeforePrefix = "before_bin";
    public static string BeforeBuild(int binning) => string.Create(CultureInfo.InvariantCulture, $"{BeforePrefix}{binning}");
    /// <summary>The binning of a <see cref="BeforeBuild"/> name; null for any other name.</summary>
    public static int? BeforeBuildBinning(string name) {
        ArgumentNullException.ThrowIfNull(name);
        return name.StartsWith(BeforePrefix, StringComparison.Ordinal)
            && int.TryParse(name.AsSpan(BeforePrefix.Length), NumberStyles.None, CultureInfo.InvariantCulture, out var binning) ? binning : null;
    }
    public static string BinningCopy(int binning, bool isNew = false) =>
        string.Create(CultureInfo.InvariantCulture, $"bin{binning}{(isNew ? "_new" : "")}");

    /// <summary>Were the record's darks taken with this camera, gain and setpoint? (Not: are they there, or too old.)</summary>
    public static bool SameCamera(GuideDarksRecordDto record, string cameraKey, int gain, double? setpointC) {
        ArgumentNullException.ThrowIfNull(record);
        return Mismatch(record with { Sets = [new GuideDarkSetDto(0, 0, 0, DateTimeOffset.MaxValue)], LiveBinning = 0 },
            cameraKey, gain, setpointC, DateTimeOffset.MinValue, 0, 0) is null;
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
}

/// <summary>Builds the guider's dark library for <c>POST /equipment/guider/darklibrary/build</c>.</summary>
public interface IGuideDarkLibraryBuilder {
    Task<OperationAcceptedDto> BuildLibraryAsync(BuildDarkLibraryRequestDto request, string? idempotencyKey, CancellationToken ct);
}

/// <summary>
/// Guide darks (the Checklist's Guiding step, item J): the guide camera's darks always match what Ara guides with.
/// One build covers every binning Ara may pick (<see cref="GuideDarksRules.Binnings"/>) over the whole self-tune
/// exposure range, behind a cover Ara closes itself or a cap the person puts on; a light check stops a build that
/// sees light or stars. Ara switches binning or exposure only to a combination with matching darks
/// (<see cref="BeforeSwitchAsync"/>); otherwise it keeps the current one and a build waits.
/// #2321 — every dark library is built here, whichever page or route asks for it, and one record says what it holds.
/// </summary>
public sealed partial class GuideDarksService : IGuideDarkLibraryBuilder, IDisposable {

    public const string Idle = "idle", WaitingCap = "waiting_cap", ClosingCover = "closing_cover", Checking = "checking",
        Building = "building", OpeningCover = "opening_cover", Done = "done", Failed = "failed", Stopped = "stopped";

    /// <summary>What a build covers. <c>OneBinning</c>: only the guider's own file holds darks. <c>Chosen</c>: the person
    /// asked for less than Ara may guide with. <c>KeepOthers</c>, <c>Notes</c>, <c>LoadAfter</c> and <c>Key</c> come from
    /// the darklibrary route.</summary>
    private sealed record BuildPlan(IReadOnlyList<int> Binnings, int MinMs, int MaxMs, IReadOnlyList<int> ExposuresMs, int Frames,
        bool OneBinning, bool Chosen, bool KeepOthers = false, string? Notes = null, bool LoadAfter = true, string? Key = null);

    private readonly IGuideDarksRig _rig;
    private readonly IProfileStore? _store;
    private readonly Func<DateTimeOffset> _clock;
    private readonly Func<RigHolding, RunningRoutine?>? _running;
    private readonly ILogger _logger;
    private readonly GuideScopeCap? _cap;
    private readonly object _gate = new();
    private string _state = Idle;
    private string? _message;
    private string? _messageReason;
    private int _step;
    private int _steps;
    private BuildPlan? _plan;
    private GuideDarksProgressDto? _progress;
    private bool _stopWaitsForSet;
    private GuideDarksFacts? _facts;
    private long _factsAt = long.MinValue;
    private DateTimeOffset? _startedAt;
    private CancellationTokenSource? _cts;
    private Task _run = Task.CompletedTask;
    private volatile bool _disposed;
    /// <summary>What earlier builds could not put back yet, each on the guider profile it belongs to.</summary>
    private readonly List<Waiting> _waiting = [];
    /// <summary>The one of them that the message speaks of.</summary>
    private Waiting? _messageOf;
    private bool _putBackLoops;
    private volatile bool _puttingBack;
    private readonly SemaphoreSlim _putBack = new(1, 1);

    /// <param name="running">The routine that holds any of these (<see cref="RigOccupancy.Running"/>); null in tests.</param>
    /// <param name="cap">Keeps in mind that the person's cap is on the guide scope (#2438); null in tests.</param>
    public GuideDarksService(IGuideDarksRig rig, IProfileStore? store, Func<DateTimeOffset>? clock = null, ILogger<GuideDarksService>? logger = null,
            Func<RigHolding, RunningRoutine?>? running = null, GuideScopeCap? cap = null) {
        _cap = cap;
        _rig = rig ?? throw new ArgumentNullException(nameof(rig));
        _store = store;
        _clock = clock ?? (() => DateTimeOffset.UtcNow);
        _logger = (ILogger?)logger ?? NullLogger.Instance;
        _running = running;
    }

    /// <summary>How long an answer of the guider about its darks is used again (the app reads the state often).</summary>
    internal TimeSpan FactsAge { get; init; } = TimeSpan.FromSeconds(5);

    /// <summary>How long Stop waits for the build to end before it answers; the state tells the rest. Well under the 10 s
    /// that an app waits for an answer.</summary>
    internal TimeSpan StopWait { get; init; } = TimeSpan.FromSeconds(1);

    /// <summary>How long a guider that can end the darks of an earlier build gets to do so.</summary>
    internal TimeSpan EndEarlierWait { get; init; } = TimeSpan.FromSeconds(15);

    /// <summary>How often Ara tries again to put back what a build could not.</summary>
    internal TimeSpan PutBackRetry { get; init; } = TimeSpan.FromSeconds(5);

    /// <summary>How often it does so while the guide camera does not connect again, or the guider does not let go of its equipment.
    /// Each try takes that equipment off and on.</summary>
    internal TimeSpan CameraRetry { get; init; } = TimeSpan.FromMinutes(1);

    /// <summary>The build in flight (completed when none); tests wait on it.</summary>
    internal Task RunTask {
        get {
            lock (_gate) {
                return _run;
            }
        }
    }

    private bool RunningLocked => _state is ClosingCover or Checking or Building or OpeningCover || !_run.IsCompleted;

    /// <summary>A build runs, its last steps included (the binning put back, the cover opened again), or Ara puts back now what
    /// an earlier one could not. A build that only waits for the person's cap does not run: nothing is using the guide
    /// camera.</summary>
    public bool IsRunning => _puttingBack || !RunTask.IsCompleted;

    /// <summary>No build runs: Ara puts back now what an earlier one could not. That is over in seconds, and there is nothing to
    /// stop.</summary>
    public bool IsPuttingBack => _puttingBack;

    /// <summary>A build runs with a cap or cover on the main optics (off-axis guider): the main camera sees nothing.</summary>
    public bool CoversMainOptics => !RunTask.IsCompleted && _rig.SharesMainOptics();

    /// <summary>Refuses (ADR 0022, <c>another-routine-running</c>) what needs the guide camera while a build runs, or while
    /// Ara puts back what an earlier one changed.</summary>
    /// <param name="what">The start of the sentence: "A plan can't start".</param>
    public void ThrowIfBuilding(string what) {
        var puttingBack = _puttingBack;
        if (puttingBack || IsRunning) {
            throw Refused(what, puttingBack);
        }
    }

    internal static RefusalException Refused(string what, bool puttingBack = false) => puttingBack
        ? InUseBy(RigOccupancy.GuideDarksPutBackToken, $"{what} while Ara puts the guide camera's settings back. Try again in a moment.")
        : InUseBy(RigOccupancy.GuideDarksToken, $"{what} while the guide dark build is running.");

    private static RefusalException InUseBy(string routine, string detail) =>
        new(RefusalCatalog.AnotherRoutineRunning, detail, new Dictionary<string, object?> { ["routine"] = routine });

    private static RefusalException AlreadyBuilding() => InUseBy(RigOccupancy.GuideDarksToken, "Guide darks are already being built.");

    public GuideDarksRecordDto? Record() => ReadQuietly(() => _store?.GetCalibrationState().GuideDarks);

    /// <summary>
    /// Are there guide darks for this binning and exposure, on the guide camera, gain and cooler setpoint now?
    /// </summary>
    public async Task<GuideDarksMatchDto> MatchAsync(int binning, int exposureMs, CancellationToken ct) {
        var record = Record();
        var reason = await RecordMismatchAsync(record, binning, exposureMs, ct).ConfigureAwait(false);
        if (reason is null && binning == record!.LiveBinning) {
            // The guider's own file has the last word on what is in it.
            var facts = IsRunning ? _facts : await FactsQuietlyAsync(ct).ConfigureAwait(false);
            reason = facts is { Library.Exists: false } ? "none" : facts?.Binning == binning && FileOfOtherSize(facts) ? "binning" : null;
        }
        return new GuideDarksMatchDto(reason is null, reason, binning, exposureMs);
    }

    private async Task<string?> RecordMismatchAsync(GuideDarksRecordDto? record, int binning, int exposureMs, CancellationToken ct) {
        var settings = _rig.Settings();
        var setpoint = await SetpointQuietlyAsync(ct).ConfigureAwait(false);
        return GuideDarksRules.Mismatch(record, GuideDarksRules.CameraKey(settings), settings?.GuideCameraGain ?? 0,
            setpoint, _clock(), binning, exposureMs);
    }

    /// <summary>
    /// The rule for every guide binning or exposure switch Ara makes by itself: call this first. Allowed when guide
    /// darks match the new binning and exposure; for another binning, the kept dark file for it is put in place of the
    /// guider's first (the caller then changes the binning, which makes the guider load it). Not allowed: keep the
    /// current binning and exposure; a dark build for the new one now waits (<see cref="GuideDarksDto.Missing"/>), unless
    /// the person chose what the darks cover (Ara then stays within it), or the darks are only not put back yet.
    /// </summary>
    public async Task<GuideDarksSwitchDto> BeforeSwitchAsync(int binning, int exposureMs, CancellationToken ct) {
        var match = await MatchAsync(binning, exposureMs, ct).ConfigureAwait(false);
        var record = Record();
        var waits = false;
        if (match.Matching && record is not null) {
            if (binning == record.LiveBinning) {
                return new GuideDarksSwitchDto(true, null, false);
            }
            var facts = await FactsQuietlyAsync(ct).ConfigureAwait(false);
            waits = WaitsForThisProfile();
            if (record.LibraryPath is { } path && !waits && facts is { KeepsCopies: true }
                    && await _rig.CopyAsync(path, GuideDarksRules.BinningCopy(binning), GuideDarksRules.GuiderFile).ConfigureAwait(false)) {
                Save(record with { LiveBinning = binning });
                _facts = null; // what the guider said of the file before it
                LogSwitchAllowed(binning, exposureMs);
                return new GuideDarksSwitchDto(true, null, false);
            }
            match = match with { Matching = false, Reason = "not_kept" };
        } else if (WaitsForThisProfile()) {
            // The guider's file is not what the record says until the darks are put back.
            waits = WaitsToLeave(binning) || await RecordMismatchAsync(record, binning, exposureMs, ct).ConfigureAwait(false) is null;
        }
        var chosen = match.Reason is "binning" or "exposure" && record is not null && record.Sets.Any(s => s.Chosen);
        var build = !chosen && !waits;
        if (build) {
            ScheduleBuild(binning);
        }
        LogSwitchRefused(binning, exposureMs, match.Reason ?? "none");
        return new GuideDarksSwitchDto(false, match.Reason, build);
    }

    /// <summary>A build for <paramref name="binning"/> waits: the Guiding step and Rig setup offer it.</summary>
    private void ScheduleBuild(int binning) {
        var settings = _rig.Settings();
        var record = Record() ?? new GuideDarksRecordDto(GuideDarksRules.CameraKey(settings), settings?.GuideCameraGain ?? 0, null, []);
        var pending = (record.PendingBinnings ?? []).Union([binning]).Order().ToList();
        Save(record with { PendingBinnings = pending });
    }

    public async Task<GuideDarksDto> GetAsync(CancellationToken ct) {
        bool running;
        lock (_gate) {
            running = RunningLocked;
        }
        // A build that runs has the guider's one connection busy: what the guider said before it stands.
        var facts = running ? _facts : await FactsQuietlyAsync(ct).ConfigureAwait(false);
        var settings = _rig.Settings();
        var record = Record();
        var reason = running ? null : await MissingReasonAsync(settings, record, facts, ct).ConfigureAwait(false);
        return Compose(settings, record, facts, reason);
    }

    private GuideDarksDto Compose(Phd2SettingsDto? settings, GuideDarksRecordDto? record, GuideDarksFacts? facts, string? missingReason) {
        var oneBinning = OneBinning(facts, record);
        var cover = CoverKindQuietly();
        lock (_gate) {
            var plan = _state == WaitingCap || RunningLocked ? _plan : null;
            var binnings = plan?.Binnings ?? GuideDarksRules.DefaultBinnings(settings, record, facts?.Binning, oneBinning);
            var (min, max) = plan is null ? DefaultRange(settings, facts) : (plan.MinMs, plan.MaxMs);
            var frames = plan?.Frames ?? GuideDarksRules.FramesPerExposure;
            var stopping = _cts is { IsCancellationRequested: true } && !_run.IsCompleted;
            return new GuideDarksDto(
                State: _state,
                Cover: cover,
                Binnings: binnings,
                ExposureMinMs: min,
                ExposureMaxMs: max,
                EstimateSec: GuideDarksRules.EstimateSeconds(binnings.Count, min, max, frames, facts?.ExposuresMs),
                Missing: missingReason is not null,
                MissingReason: missingReason,
                Record: record,
                Step: _step,
                Steps: _steps,
                StartedAtUtc: _startedAt,
                Message: _message,
                Choices: new GuideDarksChoicesDto(
                    GuideDarksRules.Offered(facts?.ExposuresMs),
                    GuideDarksRules.BinningChoices(settings, record, facts?.Binning),
                    oneBinning,
                    GuideDarksRules.FramesPerExposure,
                    GuideDarksRules.PerBinningOverheadSec,
                    GuideDarksRules.LightCheckSec),
                Progress: _state == Building ? _progress : null,
                Stopping: !stopping ? null : _state == Building && _stopWaitsForSet ? "after_frame_set" : "soon",
                MessageReason: _messageReason,
                Loaded: facts?.Library is { Loaded: true, Count: > 0 } l
                    ? new GuideDarksLoadedDto(l.Count, l.MinExposureMs, l.MaxExposureMs)
                    : null);
        }
    }

    /// <summary>Only the guider's own file can hold darks. A guider that is not connected cannot be asked: a record none of
    /// whose sets has a copy says so too.</summary>
    private static bool OneBinning(GuideDarksFacts? facts, GuideDarksRecordDto? record) =>
        facts is not null ? !facts.KeepsCopies : record is { Sets.Count: > 0 } && !record.Sets.Any(s => s.Kept);

    /// <summary>The self-tune range and the profile's guide exposure. An exposure between two the guider offers needs the
    /// longer one's dark: that is the one the guider uses for it.</summary>
    private static (int MinMs, int MaxMs) DefaultRange(Phd2SettingsDto? settings, GuideDarksFacts? facts) {
        var (min, max) = GuideDarksRules.ExposureRange(settings);
        var longer = GuideDarksRules.Offered(facts?.ExposuresMs).Where(ms => ms >= max).DefaultIfEmpty(max).Min();
        return (min, longer);
    }

    /// <summary>Darks missing: null when every binning Ara may guide with has darks over the whole range and no
    /// switch waits for a build; else the first reason.</summary>
    public async Task<string?> MissingReasonAsync(CancellationToken ct) {
        var facts = IsRunning ? _facts : await FactsQuietlyAsync(ct).ConfigureAwait(false);
        return await MissingReasonAsync(_rig.Settings(), Record(), facts, ct).ConfigureAwait(false);
    }

    private async Task<string?> MissingReasonAsync(Phd2SettingsDto? settings, GuideDarksRecordDto? record, GuideDarksFacts? facts, CancellationToken ct) {
        if (string.IsNullOrWhiteSpace(settings?.GuiderCamera) && string.IsNullOrWhiteSpace(settings?.GuiderCameraAlpacaUniqueId)) {
            return null; // no guide camera in the profile: nothing to build darks for
        }
        if ((record?.PendingBinnings ?? []).Intersect(GuideDarksRules.BinningChoices(settings, record, facts?.Binning)).Any()) {
            return "pending";
        }
        var library = facts?.Library;
        if (library is { Exists: false }) {
            return "none"; // the guider's file is gone, whatever the record says
        }
        var setpoint = await SetpointQuietlyAsync(ct).ConfigureAwait(false);
        var camera = GuideDarksRules.CameraKey(settings);
        var gain = settings?.GuideCameraGain ?? 0;
        var now = _clock();
        // Darks the person chose are enough when they cover the exposure in use; Ara's own choice covers all it may pick.
        var chosen = record is not null && record.Sets.Any(s => s.Chosen);
        IEnumerable<int> binnings = chosen
            ? [facts?.Binning ?? record!.LiveBinning]
            : GuideDarksRules.DefaultBinnings(settings, record, facts?.Binning, OneBinning(facts, record));
        var (min, max) = GuideDarksRules.ExposureRange(settings);
        int[] exposures = !chosen ? [min, max]
            : settings!.GuideExposureMs > 0 ? [settings.GuideExposureMs]
            : [record!.Sets.First(s => s.Chosen).MinExposureMs];
        foreach (var binning in binnings) {
            foreach (var ms in exposures) {
                var reason = GuideDarksRules.Mismatch(record, camera, gain, setpoint, now, binning, ms);
                if (reason == "none" && library is { Exists: true, Compatible: true }) {
                    return "unrecorded";
                }
                if (reason is not null and not "not_kept") {
                    return reason;
                }
            }
        }
        // A build that Ara lost sight of can have left darks of another binning in the file, whatever the record says.
        return FileOfOtherSize(facts) ? "binning" : OtherDarksLoaded(record, facts) ? "unrecorded" : null;
    }

    /// <summary>The guider cannot use its own dark file at the binning in use: it holds frames of another size.</summary>
    private static bool FileOfOtherSize(GuideDarksFacts? facts) => facts?.Library is { Exists: true, Compatible: false };

    /// <summary>The guider's loaded darks do not reach over what the record says is in its file: something else built
    /// them.</summary>
    private static bool OtherDarksLoaded(GuideDarksRecordDto? record, GuideDarksFacts? facts) {
        if (facts?.Library is not { Loaded: true, Count: > 0 } loaded || record is null || record.LiveBinning != facts.Binning
                || record.Sets.FirstOrDefault(s => s.Binning == record.LiveBinning) is not { } set) {
            return false;
        }
        var built = GuideDarksRules.Exposures(facts.ExposuresMs, set.MinExposureMs, set.MaxExposureMs);
        return built.Count > 0 && (loaded.MinExposureMs > built[0] || loaded.MaxExposureMs < built[^1]);
    }

    /// <summary>Start a build of <paramref name="request"/>, or of what Ara guides with. With a cover Ara can close it starts
    /// at once; else it waits for the person's cap (<see cref="Continue"/>). Refused (409) without a connected guider, and
    /// (ADR 0022) while the guide camera's binning is not known, while one runs, while guiding and while a routine uses the
    /// guide camera.</summary>
    public async Task<GuideDarksDto> StartAsync(GuideDarksBuildRequestDto? request, CancellationToken ct) {
        ThrowIfNotFree();
        var (facts, _) = await FactsForBuildAsync(ct).ConfigureAwait(false);
        var settings = _rig.Settings();
        var plan = Plan(request, settings, Record(), facts);
        var device = CoverKindQuietly() == "device";
        lock (_gate) {
            ObjectDisposedException.ThrowIf(_disposed, this);
            if (RunningLocked) {
                throw AlreadyBuilding();
            }
            if (device) {
                BeginLocked(useCover: true, plan);
            } else {
                ResetLocked(plan);
                _state = WaitingCap;
            }
        }
        return Compose(settings, Record(), facts, null);
    }

    /// <summary>The person capped the guide scope: the build goes on.</summary>
    public GuideDarksDto Continue() {
        lock (_gate) {
            if (_state != WaitingCap) {
                throw new InvalidOperationException("No guide dark build is waiting for the cap.");
            }
        }
        // The rig can have changed while the build waited.
        ThrowIfNotFree();
        lock (_gate) {
            if (_state != WaitingCap) {
                throw new InvalidOperationException("No guide dark build is waiting for the cap.");
            }
            BeginLocked(useCover: false);
        }
        return Compose(_rig.Settings(), Record(), _facts, null);
    }

    /// <summary>The darklibrary route: the same build, started at once (a person of an older app has no Continue; the light
    /// check stops an uncovered scope). Exposures left out are Ara's, as in the app's own build. The binning in use only:
    /// this request cannot name one.</summary>
    public async Task<OperationAcceptedDto> BuildLibraryAsync(BuildDarkLibraryRequestDto request, string? idempotencyKey, CancellationToken ct) {
        ArgumentNullException.ThrowIfNull(request);
        // A bad request is refused now (ArgumentException, 400), also while the guider is not connected.
        var valid = PHD2Guider.BuildDarkLibraryRequest(request.FrameCount, request.MinExposureMs, request.MaxExposureMs,
            request.ClearExisting, request.Notes, request.LoadAfter).Parameters!;
        const string op = "guider.dark_library.build";
        var accepted = new OperationAcceptedDto(OperationId: Guid.NewGuid(), OperationType: op, AcceptedUtc: DateTimeOffset.UtcNow, IdempotencyKey: idempotencyKey);
        if (!_rig.GuiderConnected()) {
            throw new InvalidOperationException("guider is not connected");
        }
        lock (_gate) {
            if (RunningLocked) {
                // The retry of the request that runs is accepted again; anything else waits for its end.
                return idempotencyKey is not null && _plan?.Key == idempotencyKey ? accepted : throw new CalibrationBuildInProgressException();
            }
        }
        ThrowIfNotFree();
        var (facts, binning) = await FactsForBuildAsync(ct).ConfigureAwait(false);
        var settings = _rig.Settings();
        var range = DefaultRange(settings, facts);
        var min = valid.MinExposureMs ?? Math.Min(range.MinMs, valid.MaxExposureMs ?? range.MinMs);
        var max = valid.MaxExposureMs ?? Math.Max(range.MaxMs, min);
        var plan = new BuildPlan([binning], min, max, GuideDarksRules.Exposures(facts.ExposuresMs, min, max), valid.FrameCount,
            OneBinning(facts, Record()), Chosen: min > range.MinMs || max < range.MaxMs, KeepOthers: !valid.ClearExisting,
            Notes: valid.Notes, LoadAfter: valid.LoadAfter, Key: idempotencyKey);
        var device = CoverKindQuietly() == "device";
        lock (_gate) {
            ObjectDisposedException.ThrowIf(_disposed, this);
            if (RunningLocked) {
                throw new CalibrationBuildInProgressException();
            }
            BeginLocked(useCover: device, plan);
        }
        return accepted;
    }

    /// <summary>What the guider says now. A build that does not know the binning in use could change it.</summary>
    private async Task<(GuideDarksFacts Facts, int Binning)> FactsForBuildAsync(CancellationToken ct) =>
        await FactsQuietlyAsync(ct, fresh: true).ConfigureAwait(false) is { Binning: int binning } facts
            ? (facts, binning)
            : throw new RefusalException(RefusalCatalog.GuideBinningUnknown,
                "The guider does not say the guide camera's binning, so no guide darks are built. Check that the guide camera is connected, then try again.");

    private void ThrowIfNotFree() {
        if (!_rig.GuiderConnected()) {
            throw new InvalidOperationException("Connect the guider first: guide darks are taken with the guide camera.");
        }
        _rig.ThrowIfOutOfStep();
        lock (_gate) {
            if (RunningLocked) {
                throw AlreadyBuilding();
            }
            ThrowIfPuttingBackLocked();
        }
        // A cap or cover over an off-axis guider covers the main camera too.
        var needs = RigHolding.GuideCamera | (_rig.SharesMainOptics() ? RigHolding.MainCamera : RigHolding.None);
        if (_running?.Invoke(needs) is { } holder) {
            throw InUseBy(holder.Token, $"Guide darks can't be built while {holder.Name} is running.");
        }
        if (_rig.GuiderBusy()) {
            throw InUseBy(RigOccupancy.GuidingToken, "Stop guiding first: guide darks need the guide camera.");
        }
    }

    private void ThrowIfPuttingBackLocked() {
        if (_puttingBack) {
            throw Refused("Guide darks can't be built", puttingBack: true);
        }
    }

    private static BuildPlan Plan(GuideDarksBuildRequestDto? request, Phd2SettingsDto? settings, GuideDarksRecordDto? record, GuideDarksFacts? facts) {
        var one = OneBinning(facts, record);
        var defaults = GuideDarksRules.DefaultBinnings(settings, record, facts?.Binning, one);
        var range = DefaultRange(settings, facts);
        var min = request?.MinExposureMs ?? range.MinMs;
        var max = request?.MaxExposureMs ?? range.MaxMs;
        if (min < 1 || max > GuideDarksRules.MaxExposureMs || min > max) {
            throw new ArgumentOutOfRangeException(nameof(request), "The shortest exposure must not be longer than the longest one, and both must be 1 ms to 10 min.");
        }
        var exposures = GuideDarksRules.Exposures(facts?.ExposuresMs, min, max);
        if (exposures.Count == 0) {
            throw new ArgumentOutOfRangeException(nameof(request), "The guider offers no exposure in this range.");
        }
        var binnings = request?.Binnings is { Count: > 0 } asked ? asked.Distinct().Order().ToList() : defaults;
        if (binnings.Except(GuideDarksRules.BinningChoices(settings, record, facts?.Binning)).Any()) {
            throw new ArgumentOutOfRangeException(nameof(request), "The guide camera does not offer this binning.");
        }
        if (one && binnings.Count > 1) {
            throw new ArgumentOutOfRangeException(nameof(request), "This guider keeps darks for one binning at a time. Choose one.");
        }
        // One binning at a time: another one than Ara waits for is a choice, another one than the one in use is not (Ara
        // guides at it afterwards).
        var wanted = one ? (record?.PendingBinnings ?? []).Intersect(defaults) : defaults;
        return new BuildPlan(binnings, min, max, exposures, GuideDarksRules.FramesPerExposure, one,
            Chosen: min > range.MinMs || max < range.MaxMs || wanted.Except(binnings).Any(), Notes: "Ara guide darks");
    }

    private void ResetLocked(BuildPlan plan) {
        _plan = plan;
        _message = null;
        _messageReason = null;
        _messageOf = null;
        _progress = null;
        _stopWaitsForSet = false;
        _step = 0;
        _steps = 0;
        _startedAt = null;
    }

    /// <param name="plan">The build's plan; null for the one that waited for the cap.</param>
    private void BeginLocked(bool useCover, BuildPlan? plan = null) {
        ThrowIfPuttingBackLocked();
        var claim = _rig.ClaimBuild();
        // Only now: a claim that is refused leaves what the page shows of the last build.
        if (plan is not null) {
            ResetLocked(plan);
        }
        _cts?.Dispose();
        _cts = new CancellationTokenSource();
        _startedAt = _clock();
        _state = useCover ? ClosingCover : Checking;
        var token = _cts.Token;
        var begun = _plan!;
        // The darks belong to the profile that is open now, also when another one is opened during the build.
        var profile = _rig.ProfileId();
        _run = Task.Run(() => RunAsync(begun, profile, useCover, claim, token), CancellationToken.None);
    }

    /// <summary>Stop a build (or the wait for the cap): what it took so far is thrown away and the guider has the darks,
    /// binning and exposure it had before. A cover Ara closed is opened again. A guider without a cancel command finishes
    /// the exposures it takes now first: this then returns before the end (<see cref="GuideDarksDto.Stopping"/>).</summary>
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
        try {
            await run.WaitAsync(StopWait).ConfigureAwait(false);
        } catch (TimeoutException) {
            // it ends later: Stopping says so
        }
    }

    /// <summary>The guider's darks were deleted: the record and the kept copies go too.</summary>
    public async Task ForgetAsync() {
        var record = Record();
        await _putBack.WaitAsync().ConfigureAwait(false);
        try {
            // Nothing from before a build comes back after this either. What waits for another profile stays.
            List<Waiting> here;
            lock (_gate) {
                here = _waiting.Where(MayBeHere).ToList();
            }
            var paths = here.Where(w => !w.Found).Select(w => w.Changes.Path).Append(_facts?.Library?.Path).Append(record?.LibraryPath)
                .OfType<string>().Distinct().ToList();
            foreach (var path in paths) {
                foreach (var name in _rig.Copies(path).Where(n => GuideDarksRules.BeforeBuildBinning(n) is not null)) {
                    await _rig.RemoveCopyAsync(path, name).ConfigureAwait(false);
                }
            }
            lock (_gate) {
                _copiesSettled++;
                _waiting.RemoveAll(w => here.Contains(w) && (!w.Found || paths.Contains(w.Changes.Path!)));
                if (_messageOf is { } gone && !_waiting.Contains(gone)) {
                    (_message, _messageReason, _messageOf) = (gone.Message, gone.Reason, null);
                }
            }
            _facts = null;
        } finally {
            _putBack.Release();
        }
        if (record is null) {
            return;
        }
        if (record.LibraryPath is { } library) {
            foreach (var set in record.Sets) {
                await _rig.RemoveCopyAsync(library, GuideDarksRules.BinningCopy(set.Binning)).ConfigureAwait(false);
            }
        }
        // What the camera cannot do stays true.
        Save(record.BinTwoUnsupported ? record with { Sets = [], PendingBinnings = [], LibraryPath = null } : null);
    }

    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "What the guider says is advisory here: no answer reads as not known.")]
    private async Task<GuideDarksFacts?> FactsQuietlyAsync(CancellationToken ct, bool fresh = false) {
        if (!_rig.GuiderConnected()) {
            return _facts = null;
        }
        if (!fresh && _facts is { } known && Environment.TickCount64 - Volatile.Read(ref _factsAt) < FactsAge.TotalMilliseconds) {
            return known;
        }
        try {
            _facts = await _rig.FactsAsync(ct).ConfigureAwait(false);
        } catch (Exception ex) when (ex is not OperationCanceledException || !ct.IsCancellationRequested) {
            LogFactsUnread(ex);
            _facts = null;
        }
        Volatile.Write(ref _factsAt, Environment.TickCount64);
        NoteCopyLeftBehind(_facts);
        return _facts;
    }

    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "A profile-store fault only loses the note; the darks themselves are on the guider.")]
    private void Save(GuideDarksRecordDto? record, GuiderCalibrationEntryDto? stamp = null) {
        try {
            if (_store is not null) {
                var state = _store.GetCalibrationState();
                _store.PutCalibrationState(state with { GuideDarks = record, DarkLibrary = stamp ?? state.DarkLibrary });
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
        _putBack.Dispose();
    }

    [LoggerMessage(Level = LogLevel.Information, Message = "Guide darks: switch to {Binning}x{Binning} at {ExposureMs} ms allowed, its darks put in place")]
    private partial void LogSwitchAllowed(int binning, int exposureMs);

    [LoggerMessage(Level = LogLevel.Information, Message = "Guide darks: switch to {Binning}x{Binning} at {ExposureMs} ms refused ({Reason}); the current binning and exposure stay")]
    private partial void LogSwitchRefused(int binning, int exposureMs, string reason);

    [LoggerMessage(Level = LogLevel.Debug, Message = "Guide darks: the guider did not say what darks it has")]
    private partial void LogFactsUnread(Exception ex);

    [LoggerMessage(Level = LogLevel.Warning, Message = "Guide darks: the record could not be kept in the profile")]
    private partial void LogRecordNotKept(Exception ex);
}
