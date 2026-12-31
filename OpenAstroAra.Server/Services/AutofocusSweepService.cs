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
using OpenAstroAra.Core.Enums;
using OpenAstroAra.Core.Model;
using OpenAstroAra.Image.ImageAnalysis;
using OpenAstroAra.Sequencer.Connections;
using OpenAstroAra.Sequencer.SequenceItem.Autofocus;
using OpenAstroAra.Server.Contracts;
using OpenAstroAra.Server.Contracts.WsEvents;
using System;
using System.Collections.Generic;
using System.Globalization;
using System.Linq;
using System.Text.Json;
using System.Text.Json.Nodes;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Server.Services;

/// <summary>
/// §59.8 — the LIVE autofocus V-curve sweep (the orchestrator the curve-fit math has been waiting
/// for): step the focuser through <c>2·Steps+1</c> positions spanning ±<c>Steps·StepSize</c>
/// around the starting position, HFR-probe each through the §59 analysis-capture seam (same
/// device path + in-flight gate as real captures, nothing persisted), fit the curve with
/// <see cref="FocusCurveFit.FitBest"/>, and move to the predicted best.
///
/// Semantics (fail-loud, §37.11-policy-aware):
///  * The sweep probes in ONE direction (outermost position first, then stepping down through
///    every point) so mechanical backlash biases every sample identically.
///  * A coarse search (software-binned probes, AutofocusSweepService.Coarse.cs) first centres the
///    sweep on focus, so a start far out of focus no longer feeds the sweep unmeasurable probes.
///  * A probe with fewer than <see cref="MinStarsPerProbe"/> stars is dropped; fewer than half the
///    probes surviving, a failed capture, or an unusable fit FAILS the sweep — a fabricated focus
///    position quietly ruins every subsequent frame. A curve still falling at one edge re-centres
///    there and sweeps again (up to <c>MaxSweepRecentres</c>) instead of extrapolating. A sweep whose best
///    binned reading is still far out of focus never counts, whatever its fit says (AutofocusSweepService.FarOut.cs).
///  * On failure, the starting position is restored when the profile's
///    <c>RestorePositionOnFailure</c> is set (best-effort; restore errors are logged, the sweep
///    still reports failure).
///  * Sweeps are serialized — a second caller waits; the focuser is a single physical axis.
///
/// Implements the sequencer's <see cref="IAutofocusExecutor"/> seam, which unlocks
/// <c>RunAutofocus</c>, <c>AutofocusAfterExposures</c>, and the meridian flip's
/// <c>AutoFocusAfterFlip</c> in one stroke. Live end-to-end validation is deferred (no focuser
/// on the dev rig — recorded in the P1–P5 issue backlog); the orchestration is fully unit-tested with mocked
/// equipment and an injected focus metric.
/// </summary>
public sealed partial class AutofocusSweepService : IAutofocusExecutor, IDisposable {

    /// <summary>A probe with fewer detected stars than this is untrustworthy (clouds, slew smear,
    /// heavy defocus, hot-pixel-only detections) and is dropped rather than feeding a junk HFR to the fit.</summary>
    internal const int MinStarsPerProbe = 3;

    /// <summary>A fit explaining less of the curve than this is noise, not a V, and is never acted on: the
    /// 2026-10-17 run settled 900 steps outside focus on a parabola with R² 0.59 (the 2026-10-03 RedCat
    /// plateau fit at 0.57). 0.7 is the default of the R² threshold this fork inherited from N.I.N.A.
    /// (FocuserSettings.RSquaredThreshold), which the sweep had never consulted.</summary>
    internal const double MinFitRSquared = 0.7;

    /// <summary>
    /// The sweep's probe count for a given configuration — the ONE place the
    /// `2·Steps+1` scheme lives, shared with the autofocus job endpoint so the
    /// job's progress denominator can never silently drift from the sweep's
    /// real step count.
    /// </summary>
    public static int ProbeCount(AutofocusSettingsDto settings) =>
        settings.Steps >= 1 ? settings.Steps * 2 + 1 : 1;

    private readonly IProfileStore _profiles;
    private readonly IFocuserPort _focuser;
    private readonly IAnalysisFrameSource _frames;
    private readonly Func<AnalysisFrame, CancellationToken, StarDetectionResult> _metric;
    // Null disables the coarse pass (tests that inject only the fine metric exercise the sweep alone).
    private readonly Func<AnalysisFrame, CancellationToken, double>? _coarseMetric;
    private readonly ILogger<AutofocusSweepService> _logger;
    private readonly ImageHistoryService? _history;
    private readonly IFilterWheelRole? _filterWheel;
    // §59.10 — optional surfacing of the collimation verdict (both nullable, guarded per-use like the
    // Safety precedent): a WS event for every confident read, a user notification only for the actionable
    // Slight/Significant bands. Absent in tests that don't exercise surfacing.
    private readonly IWsBroadcaster? _ws;
    private readonly INotificationService? _notifications;
    // The focuser's absolute travel [Min, Max] when the driver has reported it, else null: the sweep
    // then keeps to positions >= 0 with no upper bound (the device validates the top).
    private readonly Func<CancellationToken, Task<(int Min, int Max)?>>? _travelRange;
    // §59.8 — the focuser's reported µm/step when it has one, for the CFZ seed of an automatic step size.
    private readonly Func<CancellationToken, Task<double?>>? _focuserStepUm;
    // §59.12 — the run snapshot the Setup tab's Smart Focus pane renders (probes, fit, final focus, frame) and
    // the cancel seam. Optional: tests of the sweep maths run without it.
    private readonly AutofocusRunTracker? _tracker;
    // One sweep at a time — the focuser is a single physical axis, and interleaved sweeps would
    // corrupt each other's curves. Waiters queue (same philosophy as the capture gate).
    private readonly SemaphoreSlim _sweepGate = new(1, 1);

    public AutofocusSweepService(
            IProfileStore profiles,
            IFocuserPort focuser,
            IAnalysisFrameSource frames,
            ILogger<AutofocusSweepService>? logger = null,
            Func<AnalysisFrame, CancellationToken, StarDetectionResult>? metric = null,
            ImageHistoryService? history = null,
            IFilterWheelRole? filterWheel = null,
            IWsBroadcaster? ws = null,
            INotificationService? notifications = null,
            Func<AnalysisFrame, CancellationToken, double>? coarseMetric = null,
            Func<CancellationToken, Task<(int Min, int Max)?>>? travelRange = null,
            AutofocusRunTracker? tracker = null,
            Func<CancellationToken, Task<double?>>? focuserStepUm = null,
            Func<long>? emergencyStops = null) {
        _profiles = profiles ?? throw new ArgumentNullException(nameof(profiles));
        _focuser = focuser ?? throw new ArgumentNullException(nameof(focuser));
        _frames = frames ?? throw new ArgumentNullException(nameof(frames));
        _logger = logger ?? NullLogger<AutofocusSweepService>.Instance;
        _metric = metric ?? DefaultMetric;
        _coarseMetric = coarseMetric ?? (metric is null ? DefaultCoarseMetric : null);
        _history = history;
        _filterWheel = filterWheel;
        _ws = ws;
        _notifications = notifications;
        _travelRange = travelRange;
        _tracker = tracker;
        _focuserStepUm = focuserStepUm;
        _emergencyStops = emergencyStops;
    }

    // Production metric: the §59 StarDetector at the autofocus-canonical parameters. HFR probes
    // are relative measurements, so the fixed sensitivity matters less than it being IDENTICAL
    // for every probe of the sweep. Returns the whole result (not just HFR + count) so the sweep can
    // also read each probe's per-star donut metrics for the §59.10 end-of-sweep collimation check.
    internal static StarDetectionResult DefaultMetric(AnalysisFrame frame, CancellationToken ct) {
        // Only a raw colour mosaic has phases to equalise. A mono frame's four phases differ by sampling
        // noise alone, and shifting them by that would stamp a faint checkerboard on it, so the frame's own
        // Bayer pattern (null for mono or a binned readout) is the gate, not the medians.
        var pixels = frame.BayerPattern is null
            ? frame.Pixels.Span
            : EqualiseBayerPhases(frame.Pixels.Span, frame.Width, frame.Height);
        var result = StarDetector.Detect(
            pixels, frame.Width, frame.Height,
            new StarDetectionParams { Sensitivity = 8.0, NoiseReduction = 0, IsAutoFocus = true },
            ct);
        // More blobs than one per NoiseFloodDivisor native pixels is not a star field, it is noise that
        // crossed the threshold: a camera left at its power-on gain read one real star and 21,000
        // speckle blobs at HFR 2 px (2026-10-03), and that flat HFR fitted as "in focus" everywhere.
        // Native frames only — the 8x-binned coarse probe packs real stars far denser than this.
        result.NoiseFlooded = result.DetectedStars > frame.Width * frame.Height / NoiseFloodDivisor;
        return result;
    }

    /// <summary>
    /// Shift each of the four 2×2 Bayer phases so their background medians match the lowest one. A colour
    /// sensor's raw mosaic can carry very different backgrounds per colour (2026-10-17, ASI533MC Pro with an
    /// L-eNhance filter at offset 50: R 2073, G 2004, B 3796 ADU), and the detector's robust sigma then
    /// measures that step instead of the noise: 65 ADU against a real 6-12, a threshold eight sigmas up, and
    /// 26 stars detected where the frame held about 240. Equalised, it found 237, and stopped depending on the
    /// camera offset. Resolution is kept, unlike a 2×2 superpixel bin. The caller applies it to raw colour
    /// mosaics only (<see cref="AnalysisFrame.BayerPattern"/>); a frame whose sampled medians already agree
    /// comes back as is.
    /// </summary>
    internal static ReadOnlySpan<ushort> EqualiseBayerPhases(ReadOnlySpan<ushort> pixels, int width, int height) {
        if (width < 4 || height < 4) {
            return pixels;
        }
        Span<int> medians = stackalloc int[4];
        // Sample each phase on a grid whose stride puts about 20,000 pixels in the four medians together
        // (≈ 20 rows and columns apart on an 8 MP frame): the background median needs thousands of pixels,
        // not millions (the detector's own background estimate samples the same way).
        var stride = Math.Max(2, (int)Math.Sqrt((double)width * height / 20_000) & ~1);
        for (var phase = 0; phase < 4; phase++) {
            var sample = new List<ushort>();
            for (var y = phase >> 1; y < height; y += stride) {
                for (var x = phase & 1; x < width; x += stride) {
                    sample.Add(pixels[y * width + x]);
                }
            }
            sample.Sort();
            medians[phase] = sample.Count == 0 ? 0 : sample[sample.Count / 2];
        }
        var floor = Math.Min(Math.Min(medians[0], medians[1]), Math.Min(medians[2], medians[3]));
        if (medians[0] == floor && medians[1] == floor && medians[2] == floor && medians[3] == floor) {
            return pixels;
        }
        var output = new ushort[pixels.Length];
        for (var y = 0; y < height; y++) {
            var row = y * width;
            var shiftEven = medians[(y & 1) << 1] - floor;
            var shiftOdd = medians[((y & 1) << 1) | 1] - floor;
            for (var x = 0; x < width; x++) {
                var v = pixels[row + x] - ((x & 1) == 0 ? shiftEven : shiftOdd);
                output[row + x] = (ushort)(v < 0 ? 0 : v);
            }
        }
        return output;
    }

    /// <summary>One blob per this many native pixels is the densest field the fine probe believes
    /// (21,000 on an 8.4 MP frame); more is noise. Deliberately loose: a false "noise" verdict refuses
    /// a focus run, a missed one only adds a bad point the fit may still survive.</summary>
    internal const int NoiseFloodDivisor = 400;

    /// <inheritdoc/>
    public async Task<bool> RunAutofocusAsync(IProgress<ApplicationStatus> progress, CancellationToken token) {
        await _sweepGate.WaitAsync(token).ConfigureAwait(false);
        // Released whatever the run does, setup included: a leaked gate would hang every later autofocus.
        try {
            var focused = await RunGatedAsync(progress, token).ConfigureAwait(false);
            if (focused) {
                _owedRestore = null; // Smart Focus could not put the focuser back, and the full sweep after it found the focus
            }
            return focused;
        } finally {
            _sweepGate.Release();
        }
    }

    private volatile AutofocusFailure? _lastFailure;

    /// <inheritdoc/>
    public AutofocusFailure? LastFailure => _lastFailure;

    /// <inheritdoc/>
    public FocusPlace? CurrentFocus =>
        _focuser.GetPosition() is int position ? new FocusPlace(position, CurrentFilterName()) : null;

    private async Task<bool> RunGatedAsync(IProgress<ApplicationStatus> progress, CancellationToken token) {
        _lastFailure = null;
        // The run's own cancellation source, linked to the caller's token: the §59.12 Smart Focus pane cancels a
        // run through the tracker (POST /api/v1/autofocus/cancel) whoever started it — the focuser endpoint's
        // job or a sequence instruction — and that must cancel the sweep, not just the job polling it.
        using var runCts = CancellationTokenSource.CreateLinkedTokenSource(token);
        var runToken = runCts.Token;
        // Sweep and Smart Focus land every probe from a direction of their own choosing; the service's backlash overshoot would fight it.
        using var backlashOff = FocuserBacklash.Suppress();
        var settings = _profiles.GetAutofocusSettings();
        _exposure = settings.ExposureSeconds;
        _climbOver = false;
        _restoreLanding = null;
        _owedRestore = null;
        _used = NothingUsed;
        NoteEmergencyStops();
        var startPosition = _focuser.GetPosition();
        var started = DateTimeOffset.UtcNow;
        var smartMode = _profiles.GetFocusCalibration() is not null;
        _tracker?.Begin(
            smartMode ? "smart" : "classic",
            startPosition, smartMode ? SmartMaxShots : ProbeCount(settings), CurrentFilterName(), _focuser.GetReading().Temperature, runCts);
        try {
            // §59.1 mode routing: Smart when the profile carries a usable calibration, Classic otherwise
            // and as the §59.11 safety net. true = Smart succeeded; false = Smart ran and fell back
            // (restore policy applied, `fallback_classic` published — that event IS the mode hand-off,
            // so no second `started`); null = Smart never started (announce the run as classic).
            var smart = await TrySmartFocusAsync(progress, started, runToken).ConfigureAwait(false);
            if (smart == true) {
                return true;
            }
            _tracker?.FallBackToClassic(ProbeCount(settings));
            if (smart is null) {
                await PublishAutofocusEventAsync(WsEventCatalog.AutofocusStarted, new JsonObject { ["mode"] = "classic" }).ConfigureAwait(false);
            }
            return await RunSweepCoreAsync(progress, started, runToken).ConfigureAwait(false);
        } catch (OperationCanceledException) when (runCts.IsCancellationRequested && !token.IsCancellationRequested) {
            // Cancelled through the tracker (the user's Cancel button), not by the caller: the sweep has
            // already restored per policy; report it as a cancelled run and return false so a sequence
            // step fails per its own policy instead of tearing the whole sequence down. The focuser
            // endpoint's job reads the tracker and lands as `cancelled` (see RunAutofocus).
            await RecordCancelledAsync(settings.RestorePositionOnFailure && !EmergencyStopped ? startPosition : null).ConfigureAwait(false);
            _lastFailure = new AutofocusFailure("the autofocus run was cancelled", Cancelled: true);
            return false;
        } catch (OperationCanceledException) {
            await RecordCancelledAsync(settings.RestorePositionOnFailure && !EmergencyStopped ? startPosition : null).ConfigureAwait(false);
            throw;
        }
    }

    [System.Diagnostics.CodeAnalysis.SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "Sweep boundary: probe captures / focuser moves / the metric can throw device, HTTP, or math exceptions; any escape must degrade to a logged failed sweep (with the focuser restored) so the calling sequence step fails cleanly instead of faulting the worker. CA1031's log-and-recover boundary applies.")]
    private async Task<bool> RunSweepCoreAsync(IProgress<ApplicationStatus> progress, DateTimeOffset started, CancellationToken token) {
        var settings = _profiles.GetAutofocusSettings();
        if (settings.Steps < 1 || settings.StepSize < 1) {
            return await RejectAsync($"invalid sweep configuration (Steps={settings.Steps}, StepSize={settings.StepSize})").ConfigureAwait(false);
        }
        if (!_focuser.GetReading().Connected) {
            return await RejectAsync("focuser is not connected").ConfigureAwait(false);
        }
        if (_focuser.GetPosition() is not int startPosition) {
            return await RejectAsync("the focuser does not say where it is").ConfigureAwait(false);
        }
        var restoreOnFailure = settings.RestorePositionOnFailure;
        // §59.8 — the step size this run sweeps with (auto: measured V width → CFZ seed → the stored value as the
        // wide first sweep; manual: the stored value). Everything below — coarse half-width, probe spacing, the
        // travel clamp, re-centring — reads it from `settings`.
        var (stepSize, stepSource) = await ResolveStepSizeQuietlyAsync(settings, token).ConfigureAwait(false);
        settings = settings with { StepSize = stepSize };
        _tracker?.SetStepSize(stepSize, stepSource);
        LogStepSize(stepSize, stepSource, settings.Steps);

        try {
            // Coarse search first: a start far from focus (big defocused discs) would otherwise feed the
            // ±Steps·StepSize sweep nothing but unmeasurable probes.
            _tracker?.SetPhase("coarse");
            var travel = (_travelRange is null ? null : await _travelRange(token).ConfigureAwait(false)) ?? (0, int.MaxValue);
            // A sweep wider than the travel cannot keep its probes inside it: the top ones would be refused
            // past MaxStep (or clamped, which breaks the downward-only approach). Say so instead of sweeping.
            var span = 2L * settings.Steps * settings.StepSize;
            // Only a fully bounded travel can be compared: FocuserTravelAsync reports bounded, unbounded or none.
            if (travel.Min != int.MinValue && travel.Max != int.MaxValue && span > (long)travel.Max - travel.Min) {
                // An automatic step the user never set says so, and how to override it.
                var fix = stepSource == "manual"
                    ? "lower the step size or the number of steps"
                    : $"the step size was chosen automatically ({stepSource}) — turn off Settings → Imaging → Autofocus → Automatic step size and set a smaller one, or use fewer steps";
                return await FailAsync($"the sweep (±{settings.Steps} × {settings.StepSize} = {span} steps) is wider than the focuser's travel [{travel.Min}, {travel.Max}] — {fix}",
                    restoreOnFailure, startPosition).ConfigureAwait(false);
            }
            // The overshoot the travel clamp keeps room for (one step, or 1.5× a measured backlash), and the one every
            // landing from above uses, stopped at the top of the travel. Read once.
            var approach = ApproachOvershoot(settings);
            var landing = new Landing(SweepOvershoot(settings), travel);
            _restoreLanding = landing;
            var coarse = await CoarseCentreAsync(settings, startPosition, landing, progress, token).ConfigureAwait(false);
            if (coarse is not int coarseCentre) {
                // CoarseCentreAsync logged the reason and left it in _lastCoarseFailure for the run record.
                return await FailAsync(_lastCoarseFailure ?? "coarse search found no measurable focus", restoreOnFailure, startPosition, alreadyLogged: true).ConfigureAwait(false);
            }
            // Every fine probe, and the overshoot above the top one, must stay inside the travel.
            var centre = ClampSweepCentre(coarseCentre, settings, travel, approach);
            var points = new List<FocusPoint>(ProbeCount(settings));
            // §59.10 — retain each probe's (position, detected stars) for the end-of-sweep collimation read.
            // At completion the evaluator reads one probe at a time, those above focus first, from the outside
            // inward, rather than the union across steps, which would double-count the same physical star and
            // inflate the independent-star confidence.
            var probeStars = new List<(int Position, IReadOnlyList<DetectedStar> Stars)>(ProbeCount(settings));
            // §59.2 — every probe also yields a labelled (position, feature-vector) calibration sample for
            // free: the sweep IS the Smart Focus calibration pass (§59.15 "calibration piggybacks on Classic").
            var probeFeatures = new List<(int Position, FocusFeatureVector Features)>(ProbeCount(settings));
            int frameWidth = 0, frameHeight = 0;
            var totalProbes = ProbeCount(settings);
            FocusCurveFitResult? fit = null;
            double? inFocusBinned = null;
            for (var attempt = 0; ; attempt++) {
                points.Clear();
                probeStars.Clear();
                probeFeatures.Clear();
                var tooDefocused = 0;
                // Binned HFR per kept point (NaN where none was measured), for the end-of-sweep veto below.
                var pointBinned = new List<double>(totalProbes);
                var binnedReadings = new List<(int Position, double Binned)>(totalProbes);
                _tracker?.BeginSweepAttempt();
                // Outermost-first, stepping DOWN through every position: one approach direction means
                // backlash biases every sample identically instead of splitting the curve in two.
                var top = centre + settings.Steps * settings.StepSize;
                // The FIRST probe needs the same treatment: `top` is reached by an UPWARD move from
                // the start position, so without this overshoot its sample would carry up-approach
                // backlash while every other sample is approached downward — and the topmost point is
                // one of the two boundary points that most influence the fit. Overshoot above, then
                // enter the sweep moving down.
                // Clamped: on a travel that holds the probes but not the overshoot above them, ClampSweepCentre
                // can only keep the bottom probe inside it, and a focuser refuses a move past its MaxStep.
                await MoveFocuserAsync((int)Math.Min((long)top + landing.Approach, travel.Max), token).ConfigureAwait(false);
                for (var i = 0; i <= settings.Steps * 2; i++) {
                    token.ThrowIfCancellationRequested();
                    var position = top - i * settings.StepSize;
                    // Structured per-probe progress (Progress/MaxProgress), so consumers
                    // (the §65.5 job endpoint) can tick real numbers instead of parsing
                    // the status string.
                    progress.Report(new ApplicationStatus {
                        Status = $"Autofocus: probing position {position} ({i + 1}/{totalProbes})",
                        Progress = i + 1,
                        MaxProgress = totalProbes,
                        ProgressType = ApplicationStatus.StatusProgressType.ValueOfMaxValue,
                    });
                    var reached = await MoveFocuserAndReadAsync(position, token).ConfigureAwait(false);
                    var frame = await _frames.CaptureForAnalysisAsync(_exposure, settings.Binning, token).ConfigureAwait(false);
                    var result = _metric(frame, token);
                    var hfr = result.AverageHFR;
                    var stars = result.DetectedStars;
                    var kept = !(stars < MinStarsPerProbe || hfr <= 0 || double.IsNaN(hfr) || result.NoiseFlooded);
                    var probeBinned = double.NaN;
                    if (kept && _coarseMetric is not null) {
                        // Full resolution cannot see a badly defocused star field (the reason the coarse pass
                        // exists), yet it can still find a few small blobs there and report a low HFR. The binned
                        // measurement of the same frame does see the defocus; keep it for the veto after the sweep.
                        probeBinned = _coarseMetric(frame, token);
                        LogProbeBinned(reached, probeBinned);
                    }
                    if (kept) {
                        LogProbe(reached, hfr, stars);
                    } else if (result.NoiseFlooded) {
                        LogProbeNoiseFlooded(reached, stars, frame.Width, frame.Height);
                    } else {
                        // The sweep's outer probes can be too defocused to measure; drop them and let the
                        // remaining points carry the fit. Too few survivors still fails below.
                        LogProbeSkipped(reached, stars, hfr);
                    }
                    // A kept probe's feature vector (the calibration sample) also gives the run record its
                    // rim-vs-core asymmetry, the per-probe side signal the pane shows (#1139).
                    var features = kept ? FocusFeatureExtractor.Extract(result) : null;
                    await RecordProbeAsync("fine", reached, hfr, stars, kept, totalProbes, frame, features?.MedianRimCoreAsymmetry).ConfigureAwait(false);
                    if (!kept) {
                        continue;
                    }
                    points.Add(new FocusPoint(reached, hfr, stars));
                    pointBinned.Add(probeBinned);
                    binnedReadings.Add((reached, probeBinned));
                    probeStars.Add((reached, result.StarList));
                    probeFeatures.Add((reached, features!));
                    frameWidth = frame.Width;
                    frameHeight = frame.Height;
                }

                // Veto the probes where the two measurements disagree (see FalsePlateauProbes).
                var bestBinned = BestFinite(pointBinned);
                foreach (var k in FalsePlateauProbes(points, pointBinned)) {
                    var dropped = points[k];
                    var droppedAt = (int)Math.Round(dropped.Position);
                    LogProbeTooDefocused(droppedAt, pointBinned[k], CoarseGateRatio, bestBinned, dropped.Hfr, dropped.StarCount);
                    points.RemoveAt(k);
                    probeStars.RemoveAt(k);
                    probeFeatures.RemoveAt(k);
                    pointBinned.RemoveAt(k);
                    tooDefocused++;
                }

                // Probes the binned frame placed far from focus were measured fine, just outside the V: they
                // say nothing about clouds, so the half-the-sweep floor counts only the others.
                var nearFocusProbes = totalProbes - tooDefocused;
                var minTrustworthy = Math.Max(FocusCurveFit.MinPoints, (nearFocusProbes + 1) / 2);
                if (points.Count < minTrustworthy) {
                    return await FailAsync($"only {points.Count} of {nearFocusProbes} probes near focus had measurable stars (need {minTrustworthy}; {tooDefocused} more were too defocused to measure) — check for clouds or a cover, then run autofocus again",
                        restoreOnFailure, startPosition).ConfigureAwait(false);
                }

                // The outer probes of a wide sweep find a handful of stars on doughnut-shaped images and
                // their HFR stops tracking defocus (11-star probes at ±350 steps read lower than the
                // 48-star ones at ±150, 2026-10-03); they drag the fit's minimum up and its vertex sideways.
                // Fit the V on the probes that saw a real star field.
                var fitPoints = TrimThinWings(points, minTrustworthy);
                if (fitPoints.Count < points.Count) {
                    LogThinWingsDropped(points.Count - fitPoints.Count, points.Count);
                }
                fit = FocusCurveFit.FitBest(fitPoints);
                if (fit is not null) {
                    await RecordFitAsync(fit, fitPoints).ConfigureAwait(false);
                }
                // Decided once, by the sharpest probe: the blurred ones at the ends of the same sweep find fewer stars.
                var sharpest = SharpestProbe(fitPoints);
                var crowded = Crowded(sharpest.StarCount, frameWidth, frameHeight);
                if (crowded) {
                    LogCrowdedField(sharpest.StarCount, sharpest.Position);
                }
                var missed = crowded ? null : StillOutOfFocus(binnedReadings, FarOutLimit(sharpest.Hfr));
                if (missed is { Far: false } atStop && ClampSweepCentre(atStop.Position, settings, travel, approach) == centre) {
                    // The focuser's travel ends there: no sweep can look further, so the fit decides.
                    missed = null;
                }
                if (missed is null && fit is { IsUsable: true, WithinSampledRange: true } && fit.RSquared >= MinFitRSquared
                        && !FitOnBlurredProbe(fit, fitPoints, binnedReadings, settings.StepSize)) {
                    inFocusBinned = InFocusBinned(binnedReadings, fit.BestPosition, settings.StepSize);
                    break;
                }
                if (missed is { } m) {
                    LogSweepMissedFocus(bestBinned, m.Position, m.Far ? "far out of focus" : "still falling at the edge of the sweep");
                    string? searchFailed = null;
                    if (attempt < MaxSweepRecentres) {
                        // Far out a sweep moved over by its own half-width would mostly read more of the same blur, so
                        // the coarse search goes on from the best position instead.
                        if (m.Far) {
                            _tracker?.SetPhase("coarse");
                        }
                        var onward = m.Far
                            ? await CoarseCentreAsync(settings, m.Position, landing, progress, token).ConfigureAwait(false)
                            : m.Position;
                        if (onward is int next && ClampSweepCentre(next, settings, travel, approach) is var followed && followed != centre) {
                            LogSweepRecentred(followed, attempt + 1);
                            centre = followed;
                            continue;
                        }
                        searchFailed = onward is null ? _lastCoarseFailure : null;
                    }
                    var stopped = AtTravelLimit(m.Position, travel, approach);
                    if (!stopped && searchFailed is not null) {
                        // What stopped the search says more than the blur of the sweep before it: clouds, for one.
                        return await FailAsync(searchFailed, restoreOnFailure, startPosition, alreadyLogged: true).ConfigureAwait(false);
                    }
                    return await FailAsync(OutOfFocusReason(m, centre, settings, stopped), restoreOnFailure, startPosition,
                        atFocuserLimit: stopped).ConfigureAwait(false);
                }
                // The curve still falls toward one edge: focus lies just beyond the sampled range.
                // Re-centre on that edge and sweep again rather than give up. Judged on the probes the fit
                // used: a thin-wing probe the fit already distrusts must not steer the re-sweep either.
                if (attempt < MaxSweepRecentres && EdgeMinimum(fitPoints) is int edge
                        && ClampSweepCentre(edge, settings, travel, approach) is var recentred && recentred != centre) {
                    LogSweepRecentred(recentred, attempt + 1);
                    centre = recentred;
                    continue;
                }
                // Automatic sizing that overshot the V (a stored width dragged wide by flat wings) puts half the
                // probes on the flat and the fit fails, and a failed run stores nothing, so it would stay stuck.
                // Re-sweep at the step the probes themselves measure, centred on the sharpest probe.
                if (attempt < MaxSweepRecentres && stepSource != "manual" && MeasuredHalfWidth(fitPoints) is double measuredWidth) {
                    var resized = StepSizeFor(measuredWidth, settings.Steps);
                    if (resized < settings.StepSize * 3 / 4) {
                        LogStepResized(settings.StepSize, resized, measuredWidth, attempt + 1);
                        settings = settings with { StepSize = resized };
                        _tracker?.SetStepSize(resized, "measured");
                        centre = ClampSweepCentre((int)Math.Round(SharpestProbe(fitPoints).Position), settings, travel, approach);
                        continue;
                    }
                }
                // The whole V bottom can sit in the outer half of the sweep with too little of the far side to fit.
                if (attempt < MaxSweepRecentres && OffCentreMinimum(fitPoints, binnedReadings, centre, settings.Steps * settings.StepSize) is int offCentre
                        && ClampSweepCentre(offCentre, settings, travel, approach) is var moved && moved != centre) {
                    LogSweepRecentred(moved, attempt + 1);
                    centre = moved;
                    continue;
                }
                LogFitUnusable(fit?.IsUsable ?? false, fit?.WithinSampledRange ?? false, fit?.RSquared ?? double.NaN, MinFitRSquared);
                var (why, atLimit) = NoFitReason(fitPoints, binnedReadings, centre, settings, stepSource, travel, approach);
                return await FailAsync(why, restoreOnFailure, startPosition, atFocuserLimit: atLimit).ConfigureAwait(false);
            }

            var best = (int)Math.Round(fit.BestPosition);
            _tracker?.SetPhase("moving");
            Report(progress, $"Autofocus: moving to best focus {best} (R²={fit.RSquared:0.##})");
            // Approach best from the SAME direction as the probes (from above) so backlash at the
            // final move matches the backlash baked into every sample. Unconditional: the sweep
            // ends at the bottom, so even a best at (or rounding to) the top edge needs the
            // overshoot — a direct move there would be upward, i.e. backlash-inconsistent.
            // The overshoot clears the focuser's play (SweepOvershoot).
            var final = await LandAndReadAsync(best, landing, token).ConfigureAwait(false);
            LogSweepComplete(final, fit.PredictedHfr, fit.RSquared, fit.Method);
            // §59.12 — one confirmation frame AT best focus: the measured in-focus HFR (not the fit's
            // prediction) and the picture of the focused field the Smart Focus pane shows. Best-effort.
            var (finalHfr, finalStars) = await ConfirmFocusQuietlyAsync(settings, final, token).ConfigureAwait(false);
            // §59.7 (#1139) — the backlash probe rides on the calibrating sweep: three more frames, ending
            // back on best from above. Needs the measured baseline; without one there is nothing to compare to.
            // Not during an imaging run that already knows the answer (BacklashProbeNeeded).
            var backlash = finalHfr is double baseline && BacklashProbeNeeded()
                ? await MeasureBacklashQuietlyAsync(settings, fit, final, baseline, landing, token).ConfigureAwait(false)
                : new BacklashMeasurement(null, false);
            await EvaluateCollimationQuietlyAsync(settings, probeStars, fit.BestPosition, frameWidth, frameHeight).ConfigureAwait(false);
            RecordAutofocusQuietly();
            RecordCalibrationQuietly(probeFeatures, fit, points, finalHfr, backlash, inFocusBinned);
            await RecordCompletedAsync("classic", final, finalHfr ?? fit.PredictedHfr, finalStars, started, _tracker?.Snapshot().Probes.Count ?? points.Count, backlash).ConfigureAwait(false);
            return true;
        } catch (OperationCanceledException) {
            // A cancelled sweep (abort/stop/shutdown) restores best-effort and propagates — the
            // caller decides what a cancelled step means; we just don't leave focus stranded at
            // a random probe position.
            await RestoreAsync(restoreOnFailure, startPosition, CancellationToken.None).ConfigureAwait(false);
            throw;
        } catch (Exception ex) {
            LogSweepError(ex);
            return await FailAsync(ex.Message, restoreOnFailure, startPosition, alreadyLogged: true).ConfigureAwait(false);
        }
    }

    // ─── §59.12 run record + §59.15 events ───

    // The reason the coarse pass gave up, kept for the run record (CoarseCentreAsync logs it where it
    // happens; the sweep boundary reports it). Guarded by the sweep gate — one run at a time.
    private string? _lastCoarseFailure;

    // How a failed or cancelled run goes back to its start; null before the run has read the focuser's travel.
    private Landing? _restoreLanding;

    [System.Diagnostics.CodeAnalysis.SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "A filter-wheel info read is cosmetic for the run record; a device fault here must not stop the sweep.")]
    private string? CurrentFilterName() {
        try {
            return _filterWheel?.GetReading().Filter?.Name;
        } catch (Exception) {
            return null;
        }
    }

    /// <summary>True when the sweep's sharpest probe is the one at the focuser's own end of travel (its
    /// minimum or, allowing the approach overshoot above the top probe, its maximum): focus lies beyond the
    /// focuser's reach, so only re-zeroing or moving it out helps.</summary>
    internal static bool AtTravelLimit(int? edge, (int Min, int Max) travel, int approach) =>
        edge is int e && ((travel.Min != int.MinValue && e <= travel.Min)
            || (travel.Max != int.MaxValue && (long)e + approach >= travel.Max));

    private async Task<bool> RejectAsync(string reason) {
        LogSweepRejected(reason);
        _tracker?.Fail(reason, null);
        await PublishFailedAsync(reason, null).ConfigureAwait(false);
        _lastFailure = new AutofocusFailure(reason);
        return false;
    }

    private async Task<bool> FailAsync(string reason, bool restore, int startPosition, bool alreadyLogged = false, bool atFocuserLimit = false) {
        if (!alreadyLogged) {
            LogSweepFailed(reason);
        }
        restore = restore && !EmergencyStopped;
        await RestoreAsync(restore, startPosition, CancellationToken.None).ConfigureAwait(false);
        _tracker?.Fail(reason, restore ? startPosition : null);
        await PublishFailedAsync(reason, restore ? startPosition : null).ConfigureAwait(false);
        _lastFailure = new AutofocusFailure(reason, atFocuserLimit);
        return false;
    }

    private async Task RecordCancelledAsync(int? restoredPosition) {
        _tracker?.Cancel(restoredPosition);
        await PublishFailedAsync("cancelled", restoredPosition).ConfigureAwait(false);
    }

    private Task PublishFailedAsync(string reason, int? restoredPosition) {
        var payload = new JsonObject { ["reason"] = reason };
        if (restoredPosition is { } r) {
            payload["restored_position"] = r;
        }
        return PublishAutofocusEventAsync(WsEventCatalog.AutofocusFailed, payload);
    }

    /// <summary>One probe into the run record + the §59.15 <c>step_complete</c> event; its
    /// <paramref name="frame"/>, when given, is rendered as the run's current picture. The picture carries the
    /// HFR only of a kept fine or Smart probe: a dropped one measured nothing to trust, and a coarse one is
    /// measured on the binned frame, another scale. Smart shots record but don't publish here (they
    /// have their own <c>shot_complete</c>).</summary>
    private async Task RecordProbeAsync(string phase, int position, double hfr, int stars, bool kept, int totalSteps, AnalysisFrame? frame,
            double? asymmetry = null) {
        var probe = _tracker?.AddProbe(phase, position, hfr, stars, kept, asymmetry);
        if (frame is not null) {
            RenderFrameQuietly(frame, position, kept && phase != "coarse" ? hfr : double.NaN);
        }
        if (phase == "smart") {
            return;
        }
        var payload = new JsonObject {
            ["step_index"] = probe?.Index ?? 0,
            ["phase"] = phase,
            ["position"] = position,
            ["hfr"] = double.IsFinite(hfr) ? Math.Round(hfr, 3) : 0.0,
            ["stars"] = stars,
            ["kept"] = kept,
            ["total_steps"] = totalSteps,
        };
        await PublishAutofocusEventAsync(WsEventCatalog.AutofocusStepComplete, payload).ConfigureAwait(false);
    }

    private async Task RecordFitAsync(FocusCurveFitResult fit, IReadOnlyList<FocusPoint> points) {
        double min = double.PositiveInfinity, max = double.NegativeInfinity;
        foreach (var p in points) {
            min = Math.Min(min, p.Position);
            max = Math.Max(max, p.Position);
        }
        _tracker?.SetFit(fit, min, max);
        var payload = new JsonObject {
            ["algorithm"] = fit.Method.ToString().ToLowerInvariant(),
            ["r_squared"] = double.IsFinite(fit.RSquared) ? Math.Round(fit.RSquared, 4) : 0.0,
            ["best_position"] = double.IsFinite(fit.BestPosition) ? Math.Round(fit.BestPosition, 1) : 0.0,
            ["predicted_hfr"] = double.IsFinite(fit.PredictedHfr) ? Math.Round(fit.PredictedHfr, 3) : 0.0,
            ["usable"] = fit.IsUsable,
            ["within_range"] = fit.WithinSampledRange,
        };
        await PublishAutofocusEventAsync(WsEventCatalog.AutofocusCurveFit, payload).ConfigureAwait(false);
    }

    private async Task RecordCompletedAsync(string mode, int finalPosition, double finalHfr, int? finalStars, DateTimeOffset started, int probes, BacklashMeasurement? backlash = null) {
        _tracker?.Complete(finalPosition, finalHfr, finalStars);
        var payload = new JsonObject {
            ["mode"] = mode,
            ["final_position"] = finalPosition,
            ["final_hfr"] = double.IsFinite(finalHfr) ? Math.Round(finalHfr, 3) : 0.0,
            ["duration_seconds"] = Math.Round((DateTimeOffset.UtcNow - started).TotalSeconds, 1),
            ["probes"] = probes,
        };
        if (finalStars is { } s) {
            payload["final_stars"] = s;
        }
        if (backlash is { UpSteps: double steps }) {
            payload["backlash_up_steps"] = steps;
            payload["backlash_verified"] = backlash.Value.Verified;
        }
        await PublishAutofocusEventAsync(WsEventCatalog.AutofocusCompleted, payload).ConfigureAwait(false);
    }

    // The confirmation frame at best focus. Cancellation here is swallowed on purpose: the focuser is
    // already at the fitted best, and a cancel that restored the START position now would undo real work.
    [System.Diagnostics.CodeAnalysis.SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "Post-success measurement: a capture/metric fault must not turn a completed sweep into a failure; the fit's prediction stands in. Log-and-recover boundary.")]
    private async Task<(double? Hfr, int? Stars)> ConfirmFocusQuietlyAsync(AutofocusSettingsDto settings, int position, CancellationToken token) {
        try {
            _tracker?.SetPhase("confirming");
            var frame = await _frames.CaptureForAnalysisAsync(_exposure, settings.Binning, token).ConfigureAwait(false);
            var result = _metric(frame, token);
            var hfr = result.AverageHFR;
            var measurable = result.DetectedStars >= MinStarsPerProbe && hfr > 0 && double.IsFinite(hfr) && !result.NoiseFlooded;
            if (result.NoiseFlooded) {
                LogProbeNoiseFlooded(position, result.DetectedStars, frame.Width, frame.Height);
            }
            RenderFrameQuietly(frame, position, measurable ? hfr : double.NaN);
            return measurable ? (hfr, result.DetectedStars) : (null, null);
        } catch (Exception ex) {
            LogConfirmFailed(ex);
            return (null, null);
        }
    }

    // §64's renderer (auto-stretch + star rings, ≤1024 px) gives the Smart Focus pane its picture. Frames too
    // small to carry stars (unit-test stubs) are skipped; a render fault never touches the sweep.
    /// <summary>The Bayer pattern a preview of <paramref name="frame"/> should debayer by, or null for mono.
    /// Previews used to pass null always, so a colour camera's autofocus frame showed the raw colour-filter
    /// grid (2026-10-17, ASI533MC Pro + L-eNhance: a checkerboard with the stars lost in it).</summary>
    internal static OpenAstroAra.Stretch.BayerPattern? PreviewBayer(AnalysisFrame frame) =>
        OpenAstroAra.Stretch.Debayer.TryParse(frame.BayerPattern, out var pattern) ? pattern : null;

    [System.Diagnostics.CodeAnalysis.SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "Cosmetic: a failed JPEG render must never fail or stall the sweep. Log-and-recover boundary.")]
    private void RenderFrameQuietly(AnalysisFrame frame, int position, double hfr) {
        if (_tracker is null || frame.Width < 64 || frame.Height < 64) {
            return;
        }
        try {
            var (jpeg, _, _) = CameraService.RenderLiveFrame(frame.Pixels.ToArray(), frame.Width, frame.Height, PreviewBayer(frame), annotate: true);
            _tracker.SetFrame(jpeg, position, hfr);
        } catch (Exception ex) {
            LogRenderFailed(ex);
        }
    }

    // §59.5 — the trigger family's reference point: temperature drift and HFR trend are both
    // measured "since the last autofocus", and the filter records which wheel slot this focus
    // position belongs to (first-use-of-a-filter trigger). Bookkeeping AFTER a completed sweep:
    // a GetInfo hiccup here must not turn a successful autofocus into a reported failure (which
    // would also restore the focuser to the stale pre-sweep position, undoing real work).
    [System.Diagnostics.CodeAnalysis.SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "Post-success bookkeeping boundary: device-info reads for the history record may surface any device/comms exception; the sweep already succeeded and must be reported as such. CA1031's log-and-recover boundary applies.")]
    private void RecordAutofocusQuietly() {
        if (_history is null) return;
        try {
            _history.RecordAutofocus(
                _focuser.GetReading().Temperature ?? double.NaN,
                _filterWheel?.GetReading().Filter?.Name);
        } catch (Exception ex) {
            LogHistoryRecordFailed(ex);
        }
    }

    // §59.2 — refresh the Smart Focus calibration from THIS sweep's labelled samples. Every successful
    // Classic sweep recalibrates (the newest sweep reflects the rig's current optical + thermal state —
    // design decision flagged in PR #780), but only when the samples actually rebuild a usable
    // FocusInverseMap: a sweep whose feature medians can't anchor an inverse map (e.g. probes with junk
    // star lists despite a fittable AverageHFR curve) must not clobber a good stored calibration.
    // Post-success + best-effort like the other bookkeeping: a store/device fault here must never turn
    // a completed autofocus into a reported failure.
    [System.Diagnostics.CodeAnalysis.SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "Post-success bookkeeping boundary: the calibration write touches device info + the profile store; the sweep already succeeded and must be reported as such. CA1031's log-and-recover boundary applies.")]
    private void RecordCalibrationQuietly(List<(int Position, FocusFeatureVector Features)> probeFeatures,
            FocusCurveFitResult fit, IReadOnlyList<FocusPoint> points, double? measuredInFocusHfr = null, BacklashMeasurement? backlash = null,
            double? inFocusBinned = null) {
        try {
            // Gate on the ROUND-TRIPPED wire shape — Build validates exactly what a later session will
            // reload, so a DTO-bridge regression can never store samples the load path can't use.
            var dtos = new List<FocusCalibrationSampleDto>(probeFeatures.Count);
            var samples = new List<FocusCalibrationSample>(probeFeatures.Count);
            foreach (var (position, features) in probeFeatures) {
                var dto = FocusCalibrationSampleDto.From(position, features);
                dtos.Add(dto);
                samples.Add(dto.ToSample());
            }
            if (FocusInverseMap.Build(samples) is null) {
                LogCalibrationSkipped(samples.Count);
                return;
            }

            var temperature = _focuser.GetReading().Temperature; // null: the focuser has no temperature probe

            // §59.8 — the V's half-width rides along: the next automatic sweep is sized from it.
            double min = double.PositiveInfinity, max = double.NegativeInfinity;
            foreach (var p in points) {
                min = Math.Min(min, p.Position);
                max = Math.Max(max, p.Position);
            }
            // Both estimates only err wide (flat wings drag the model out; interpolating between coarse probes on
            // a convex V overshoots), so the narrower one is the better width.
            var modelWidth = CurveHalfWidth(fit, min, max);
            var halfWidth = (MeasuredHalfWidth(points), modelWidth) switch {
                (double probeWidth, double model) => Math.Min(probeWidth, model),
                (double probeWidth, null) => probeWidth,
                _ => modelWidth,
            };
            if (halfWidth is { } hw) {
                LogCurveHalfWidth(hw);
            }

            var (backlashSteps, backlashVerified) = BacklashToStore(_profiles.GetFocusCalibration(), backlash);
            _profiles.PutFocusCalibration(new FocusCalibrationDto(
                Samples: dtos,
                CalibratedUtc: DateTimeOffset.UtcNow,
                FocuserTemperatureC: temperature,
                Filter: _filterWheel?.GetReading().Filter?.Name,
                CurveHalfWidthSteps: halfWidth is { } w ? Math.Round(w, 1) : null,
                // The MEASURED in-focus HFR (the confirmation frame), not the fit's minimum: Smart Focus
                // judges "already in focus" against it.
                InFocusHfr: measuredInFocusHfr is { } measured && double.IsFinite(measured) && measured > 0
                    ? Math.Round(measured, 4)
                    : Math.Round(fit.PredictedHfr, 4),
                // §59.7 — the probe's upward backlash, or the verified one it did not improve on.
                BacklashUpSteps: backlashSteps,
                BacklashVerified: backlashVerified,
                // What "in focus" reads on the binned frame, for the far-out-of-focus limit of the next runs.
                InFocusBinnedHfr: inFocusBinned is { } binned ? Math.Round(binned, 2) : null));
            LogCalibrationRecorded(dtos.Count);
        } catch (Exception ex) {
            LogCalibrationRecordFailed(ex);
        }
    }

    // §59.10 collimation health — a free byproduct of the completed sweep. One probe's donut stars vector-average
    // (in CollimationEvaluator) into a decentering verdict; an in-focus field yields no donut stars → Insufficient,
    // silently skipped, and a refractor has no obstruction to be off centre. A confident read is logged + broadcast
    // as a WS event; the actionable Slight/Significant bands also post a user notification. Post-success +
    // best-effort: a diagnostic read must never turn a completed autofocus into a failure.
    [System.Diagnostics.CodeAnalysis.SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "Post-success diagnostic boundary: the §59.10 collimation read runs after a successful sweep and must never fail it; any fault is logged and swallowed. CA1031's log-and-recover boundary applies.")]
    private async Task EvaluateCollimationQuietlyAsync(
            AutofocusSettingsDto settings,
            IReadOnlyList<(int Position, IReadOnlyList<DetectedStar> Stars)> probeStars,
            double bestPosition, int width, int height) {
        try {
            if (FocusFeatureProfile.Parse(settings.TelescopeType) == TelescopeType.Refractor) {
                return;
            }
            // One probe at a time, each near-centre star counted once. The furthest from focus first: the widest
            // donut with the best-resolved shadow; it can be too faint to tell, and then the next one in is read.
            // The probes above focus come before those below, because the shadow changes sides when the focuser
            // crosses focus: the direction must mean the same after every run.
            var outwardIn = probeStars.OrderByDescending(p => p.Position > bestPosition)
                .ThenByDescending(p => Math.Abs(p.Position - bestPosition));
            var reads = outwardIn.Select(p => (p.Position, Verdict: CollimationEvaluator.Evaluate(p.Stars, width, height))).ToList();
            // Rings that are brighter on one side in any picture can come from a tilted mirror: then only an alarm counts,
            // and a picture that looks good does not take that back.
            var least = reads.Exists(r => r.Verdict.Lopsided) ? CollimationSeverity.Slight : CollimationSeverity.Good;
            var (at, verdict) = reads.Find(r => r.Verdict.Severity >= least);
            if (verdict.Severity == CollimationSeverity.Insufficient) {
                return; // no confident read (in-focus, too few near-centre donut stars, stars that do not agree, or lopsided rings)
            }
            LogCollimation(verdict.Severity, verdict.AtLeast ? "at least " : string.Empty, verdict.OffsetPercent, verdict.DirectionDegrees, verdict.StarsUsed);
            await PublishCollimationAsync(verdict, at).ConfigureAwait(false);
            if (verdict.Severity is CollimationSeverity.Slight or CollimationSeverity.Significant) {
                await NotifyCollimationAsync(verdict, at).ConfigureAwait(false);
            }
        } catch (Exception ex) {
            LogCollimationFailed(ex);
        }
    }

    // Broadcast every confident verdict on the WS channel (cheap; the client decides what to show). AOT-safe
    // JsonElement construction (ToJsonString → Parse) per the GuiderService/SafetyReactionService precedent.
    [System.Diagnostics.CodeAnalysis.SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "WS publish is best-effort; a broadcaster fault must never abort the post-success collimation read. Log-and-recover boundary.")]
    private async Task PublishCollimationAsync(CollimationVerdict verdict, int focuserPosition) {
        if (_ws is null) {
            return;
        }
        try {
            var payload = new JsonObject {
                ["severity"] = verdict.Severity.ToString().ToLowerInvariant(),
                ["offset_percent"] = Math.Round(verdict.OffsetPercent, 2),
                ["direction_degrees"] = Math.Round(verdict.DirectionDegrees, 1),
                ["stars_used"] = verdict.StarsUsed,
                ["focuser_position"] = focuserPosition,
                ["at_least"] = verdict.AtLeast,
            };
            using var doc = JsonDocument.Parse(payload.ToJsonString());
            await _ws.PublishAsync(WsEventCatalog.AutofocusCollimationVerdict, doc.RootElement.Clone(), CancellationToken.None).ConfigureAwait(false);
        } catch (Exception ex) {
            LogCollimationPublishFailed(ex);
        }
    }

    // The hour on the clock face of the picture. From the angle as it is published and rounded like the client does
    // (CollimationVerdict.clockHour), so that the notification and the card name the same hour.
    internal static int ClockHour(double directionDegrees) {
        var degrees = ((Math.Round(directionDegrees, 1) % 360) + 360) % 360;
        var hour = ((int)Math.Round(degrees / 30, MidpointRounding.AwayFromZero) + 3) % 12;
        return hour == 0 ? 12 : hour;
    }

    // Only the actionable bands notify the user (§59.10): Slight → a warning, Significant → critical with the
    // "collimate before continuing" recommendation. The clock face is that of the picture, and the picture is named:
    // the eyepiece view would need the optical train's mirror flips. A size that is a lower limit is said as "at least",
    // and "slight" then as what it is: the least it can be.
    [System.Diagnostics.CodeAnalysis.SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "Notification store faults must never mask the completed sweep. Log-and-recover boundary.")]
    private async Task NotifyCollimationAsync(CollimationVerdict verdict, int focuserPosition) {
        if (_notifications is null) {
            return;
        }
        try {
            bool significant = verdict.Severity == CollimationSeverity.Significant;
            bool canBeMoreThanSlight = verdict.AtLeast && !significant;
            var hour = ClockHour(verdict.DirectionDegrees);
            var message = string.Create(CultureInfo.InvariantCulture,
                $"Collimation check after autofocus: the dark middle of the out-of-focus stars is {(verdict.AtLeast ? "at least " : string.Empty)}{verdict.OffsetPercent:0.#}% of the star's width off center, toward {hour} o'clock in the picture taken at focuser position {focuserPosition} ({verdict.StarsUsed} stars). On the other side of focus it can point the other way.")
                + (significant ? " Recommended to collimate before continuing."
                    : canBeMoreThanSlight ? " It can be more than slight: check the collimation before you continue."
                    : string.Empty);
            await _notifications.CreateAsync(new NotificationDto(
                Id: Guid.NewGuid(),
                PostedUtc: DateTimeOffset.UtcNow,
                Severity: significant ? NotificationSeverity.Critical : NotificationSeverity.Warning,
                Category: NotificationCategory.Equipment,
                Title: significant ? "Significant miscollimation detected"
                    : canBeMoreThanSlight ? "Miscollimation detected, slight or more"
                    : "Slight miscollimation detected",
                Message: message,
                Read: false,
                Dismissed: false,
                DismissedUtc: null,
                Payload: null,
                RelatedEntityType: null,
                RelatedEntityId: null), CancellationToken.None).ConfigureAwait(false);
        } catch (Exception ex) {
            LogCollimationNotifyFailed(ex);
        }
    }

    [System.Diagnostics.CodeAnalysis.SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "Best-effort restore boundary: a restore failure (device fault mid-recovery) must not mask the sweep's own failure/cancellation being reported. CA1031's log-and-recover boundary applies.")]
    private async Task<bool> RestoreAsync(bool restore, int startPosition, CancellationToken ct = default) {
        if (!restore || EmergencyStopped) return true;
        try {
            // From above, like every probe: a sweep ends below the start, and moved straight back up a focuser with
            // play stops short of it while its counter reads the start.
            if (_restoreLanding is { } landing) {
                await LandFromAboveAsync(startPosition, landing, ct).ConfigureAwait(false);
            } else {
                await MoveFocuserAsync(startPosition, ct).ConfigureAwait(false);
            }
            _owedRestore = null;
            LogRestored(startPosition);
            return true;
        } catch (Exception ex) {
            OweRestore(startPosition);
            LogRestoreFailed(ex, startPosition);
            return false;
        }
    }

    private static void Report(IProgress<ApplicationStatus> progress, string status) =>
        progress?.Report(new ApplicationStatus { Status = status });

    public void Dispose() => _sweepGate.Dispose();

    [LoggerMessage(Level = Microsoft.Extensions.Logging.LogLevel.Warning, Message = "Autofocus sweep rejected: {Reason}")]
    private partial void LogSweepRejected(string reason);

    [LoggerMessage(Level = Microsoft.Extensions.Logging.LogLevel.Warning, Message = "Autofocus sweep failed: {Reason}")]
    private partial void LogSweepFailed(string reason);

    [LoggerMessage(Level = Microsoft.Extensions.Logging.LogLevel.Error, Message = "Autofocus sweep errored")]
    private partial void LogSweepError(Exception ex);

    /// <summary>A probe with fewer stars than this fraction of the sweep's best-populated probe is a
    /// thin wing: dropped from the fit (never below the trustworthy minimum) so the V is fitted on the
    /// probes that measured a star field rather than a few fragments of doughnuts.</summary>
    internal const double ThinWingStarFraction = 0.1;

    /// <summary>The probe with the lowest full-resolution HFR, the first of equals.</summary>
    private static FocusPoint SharpestProbe(IReadOnlyList<FocusPoint> points) {
        var sharpest = points[0];
        foreach (var p in points) {
            sharpest = p.Hfr < sharpest.Hfr ? p : sharpest;
        }
        return sharpest;
    }

    private static double BestFinite(IReadOnlyList<double> values) {
        var best = double.PositiveInfinity;
        foreach (var v in values) {
            if (double.IsFinite(v) && v < best) {
                best = v;
            }
        }
        return best;
    }

    /// <summary>
    /// Indices (descending, so they can be removed in order) of the probes whose two measurements disagree:
    /// the binned frame puts them far from focus (over <see cref="CoarseGateRatio"/> × the sweep's best binned
    /// HFR) while full resolution reads an HFR no worse than <see cref="FineGateRatio"/> × the sharpest probe
    /// near focus. Near focus means a binned HFR within the gate, or a binned frame that lost its stars
    /// (+∞, faint sharp stars averaged away), which is where the real minimum sits. A genuine wing reads high
    /// on both measurements and stays, even where full-resolution HFR stops growing (the 2026-10-17 10 s run:
    /// wings at 2.5-3.7 around a 1.22 minimum); the false plateau reads at or below the minimum (1.14-1.45
    /// there, 1.2 on the first run) and goes. <paramref name="binned"/> is NaN where none was measured.
    /// </summary>
    internal static List<int> FalsePlateauProbes(IReadOnlyList<FocusPoint> points, IReadOnlyList<double> binned) {
        var dropped = new List<int>();
        var bestBinned = BestFinite(binned);
        if (!double.IsFinite(bestBinned)) {
            return dropped;
        }
        var sharpest = double.PositiveInfinity;
        for (var k = 0; k < points.Count; k++) {
            var nearFocus = double.IsPositiveInfinity(binned[k]) || (double.IsFinite(binned[k]) && binned[k] <= CoarseGateRatio * bestBinned);
            if (nearFocus) {
                sharpest = Math.Min(sharpest, points[k].Hfr);
            }
        }
        if (!double.IsFinite(sharpest)) {
            return dropped;
        }
        bool Far(int k) => double.IsFinite(binned[k]) && binned[k] > CoarseGateRatio * bestBinned;
        var sharpestAt = 0.0;
        for (var k = 0; k < points.Count; k++) {
            var nearFocus = double.IsPositiveInfinity(binned[k]) || (double.IsFinite(binned[k]) && binned[k] <= CoarseGateRatio * bestBinned);
            if (nearFocus && points[k].Hfr == sharpest) {
                sharpestAt = points[k].Position;
                break;
            }
        }
        for (var k = points.Count - 1; k >= 0; k--) {
            if (!Far(k) || points[k].Hfr >= FineGateRatio * sharpest) {
                continue;
            }
            // The plateau runs out to the sweep edge. A far binned reading with an in-gate one beyond it, on
            // the same side of focus, is a spike where binning starts losing stars near focus (22:24: 11.8
            // at 261 with 4.5 at 301), not the plateau.
            var side = Math.Sign(points[k].Position - sharpestAt);
            var contiguous = true;
            for (var j = 0; j < points.Count; j++) {
                var beyond = Math.Sign(points[j].Position - points[k].Position) == side && side != 0;
                if (beyond && !Far(j)) {
                    contiguous = false;
                    break;
                }
            }
            if (contiguous) {
                dropped.Add(k);
            }
        }
        return dropped;
    }

    internal static List<FocusPoint> TrimThinWings(IReadOnlyList<FocusPoint> points, int keepAtLeast) {
        var kept = new List<FocusPoint>(points);
        if (kept.Count == 0) {
            return kept;
        }
        var maxStars = 0;
        foreach (var p in kept) {
            maxStars = Math.Max(maxStars, p.StarCount);
        }
        var threshold = maxStars * ThinWingStarFraction;
        // Thinnest first, so the trustworthy floor spares the better-populated of the thin probes.
        var thin = new List<FocusPoint>();
        foreach (var p in kept) {
            if (p.StarCount < threshold) {
                thin.Add(p);
            }
        }
        thin.Sort((a, b) => a.StarCount.CompareTo(b.StarCount));
        foreach (var p in thin) {
            if (kept.Count <= keepAtLeast) {
                break;
            }
            kept.Remove(p);
        }
        return kept;
    }

    [LoggerMessage(Level = Microsoft.Extensions.Logging.LogLevel.Information, Message = "Autofocus: curve fit unusable (usable={Usable}, inRange={InRange}, R²={RSquared:0.###}, need ≥ {Needed})")]
    private partial void LogFitUnusable(bool usable, bool inRange, double rSquared, double needed);

    [LoggerMessage(Level = Microsoft.Extensions.Logging.LogLevel.Information, Message = "Autofocus: {Dropped} of {Total} probes saw too few stars to trust far from focus — fitting the V on the rest")]
    private partial void LogThinWingsDropped(int dropped, int total);

    [LoggerMessage(Level = Microsoft.Extensions.Logging.LogLevel.Information, Message = "Autofocus: the probes say the V doubles {Width:0} steps out, so step {Old} overshot it — re-sweeping at step {New} (re-sweep {Attempt})")]
    private partial void LogStepResized(int old, int @new, double width, int attempt);

    [LoggerMessage(Level = Microsoft.Extensions.Logging.LogLevel.Information, Message = "Autofocus probe: position {Position} HFR {Hfr} ({Stars} stars)")]
    private partial void LogProbe(int position, double hfr, int stars);

    [LoggerMessage(Level = Microsoft.Extensions.Logging.LogLevel.Warning, Message = "Autofocus probe at {Position} is noise, not stars: {Blobs} blobs on a {Width}x{Height} frame — check the camera's gain and offset; the probe is dropped")]
    private partial void LogProbeNoiseFlooded(int position, int blobs, int width, int height);

    [LoggerMessage(Level = Microsoft.Extensions.Logging.LogLevel.Information, Message = "Autofocus complete: position {Position}, predicted HFR {PredictedHfr}, R²={RSquared} ({Method})")]
    private partial void LogSweepComplete(int position, double predictedHfr, double rSquared, AFCurveFitting method);

    [LoggerMessage(Level = Microsoft.Extensions.Logging.LogLevel.Information, Message = "Autofocus: restored focuser to starting position {Position}")]
    private partial void LogRestored(int position);

    [LoggerMessage(Level = Microsoft.Extensions.Logging.LogLevel.Error, Message = "Autofocus: failed to restore focuser to {Position}")]
    private partial void LogRestoreFailed(Exception ex, int position);

    [LoggerMessage(Level = Microsoft.Extensions.Logging.LogLevel.Warning, Message = "Autofocus: the confirmation frame at best focus could not be measured — reporting the fit's predicted HFR instead")]
    private partial void LogConfirmFailed(Exception ex);

    [LoggerMessage(Level = Microsoft.Extensions.Logging.LogLevel.Warning, Message = "Autofocus: could not render the probe frame for the Smart Focus pane — the sweep continues")]
    private partial void LogRenderFailed(Exception ex);

    [LoggerMessage(Level = Microsoft.Extensions.Logging.LogLevel.Warning, Message = "Autofocus: completed sweep could not be recorded into the session history — the §59.5 triggers keep their previous reference point")]
    private partial void LogHistoryRecordFailed(Exception ex);

    [LoggerMessage(Level = Microsoft.Extensions.Logging.LogLevel.Information, Message = "Autofocus: §59.2 Smart Focus calibration refreshed from this sweep ({Samples} labelled samples)")]
    private partial void LogCalibrationRecorded(int samples);

    [LoggerMessage(Level = Microsoft.Extensions.Logging.LogLevel.Warning, Message = "Autofocus: this sweep's {Samples} samples could not rebuild a usable inverse map — keeping the previously stored §59.2 Smart Focus calibration")]
    private partial void LogCalibrationSkipped(int samples);

    [LoggerMessage(Level = Microsoft.Extensions.Logging.LogLevel.Warning, Message = "Autofocus: failed to record the §59.2 Smart Focus calibration — the sweep still succeeded")]
    private partial void LogCalibrationRecordFailed(Exception ex);

    [LoggerMessage(Level = Microsoft.Extensions.Logging.LogLevel.Information, Message = "Autofocus collimation ({Severity}): centroid offset {AtLeast}{OffsetPercent:0.#}% of donut diameter toward {DirectionDegrees:0.#}° in the image frame, from {StarsUsed} donut stars")]
    private partial void LogCollimation(CollimationSeverity severity, string atLeast, double offsetPercent, double directionDegrees, int starsUsed);

    [LoggerMessage(Level = Microsoft.Extensions.Logging.LogLevel.Warning, Message = "Autofocus: §59.10 collimation evaluation failed on a completed sweep — the sweep still succeeded")]
    private partial void LogCollimationFailed(Exception ex);

    [LoggerMessage(Level = Microsoft.Extensions.Logging.LogLevel.Warning, Message = "Autofocus: failed to broadcast the §59.10 collimation verdict WS event — the sweep still succeeded")]
    private partial void LogCollimationPublishFailed(Exception ex);

    [LoggerMessage(Level = Microsoft.Extensions.Logging.LogLevel.Warning, Message = "Autofocus: failed to post the §59.10 collimation notification — the sweep still succeeded")]
    private partial void LogCollimationNotifyFailed(Exception ex);
}
