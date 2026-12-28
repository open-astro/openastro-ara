// The device-event members satisfy the equipment mediator interfaces but are never raised
// server-side (the Flutter client drives state over REST/WS), so CS0067 "event is never used" is
// expected here and intentionally suppressed for the whole file — same as the other
// *Service.Mediator.cs partials.
#pragma warning disable CS0067

#region "copyright"

/*
    Copyright (c) 2026 Open Astro and the OpenAstro Ara contributors

    This file is part of OpenAstro Ara (forked from N.I.N.A.).

    This Source Code Form is subject to the terms of the Mozilla Public
    License, v. 2.0. If a copy of the MPL was not distributed with this
    file, You can obtain one at http://mozilla.org/MPL/2.0/.
*/

#endregion "copyright"

using ASCOM.Alpaca.Clients;
using Microsoft.Extensions.Logging;
using OpenAstroAra.Core.Model;
using OpenAstroAra.Core.Utility;
using OpenAstroAra.Equipment.Equipment.MyCamera;
using OpenAstroAra.Equipment.Interfaces;
using OpenAstroAra.Equipment.Interfaces.Mediator;
using OpenAstroAra.Equipment.Model;
using OpenAstroAra.Image.ImageData;
using OpenAstroAra.Image.Interfaces;
using OpenAstroAra.PlateSolving.Interfaces;
using OpenAstroAra.Sequencer.Connections;
using OpenAstroAra.Server.Contracts;
using System;
using System.Collections.Generic;
using System.Diagnostics.CodeAnalysis;
using System.Globalization;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Server.Services;

/// <summary>
/// §14e capture-path PRb — the real <see cref="CameraService"/> also serves the Sequencer's
/// <see cref="ICameraMediator"/> (live <c>GetInfo()</c> for <c>TakeExposure.Validate</c> + the
/// camera-control instructions' guards) and <see cref="IImagingMediator"/>, whose
/// <see cref="CaptureImage"/> runs the SAME §14e pipeline as the REST endpoint (expose → download →
/// §72 FITS → §28 catalog) and returns an inert <see cref="IExposureData"/> sentinel — the frame is
/// already persisted server-side. <see cref="CaptureAndPrepareImage"/> (the §28 plate-solve
/// capture) is real: it captures an unpersisted frame and hands the solver the raw pixels. The
/// remaining WPF-era in-memory members
/// (<see cref="PrepareImage(IImageData, PrepareImageParameters, CancellationToken)"/>/live view)
/// stay <see cref="NotSupportedException"/> until the §2105 image pipeline lands.
/// </summary>
public sealed partial class CameraService : ICameraMediator, IImagingMediator, IPlateSolveCamera {

    // How long a sequencer capture waits for a concurrent (REST-initiated) capture to release the
    // in-flight gate before each re-check; captures are seconds-to-minutes, so 100ms is plenty fine.
    private static readonly TimeSpan CaptureGatePollInterval = TimeSpan.FromMilliseconds(100);

    // Upper bound on the gate wait. A legitimate in-flight capture self-bounds to its exposure +
    // ImageReadyMargin, so the only way the gate stays held past a generous ceiling is a leaked
    // flag (e.g. a faulted background task). Surfacing a clear TimeoutException beats blocking the
    // whole sequence run until the run token is cancelled. 20 min clears the longest DSO exposure
    // (§18.J caps the workflow at 900s) plus download + margin with room to spare.
    private static readonly TimeSpan CaptureGateMaxWait = TimeSpan.FromMinutes(20);

    /// <summary>Waits until no exposure runs and takes the shared in-flight gate; the caller releases it.</summary>
    private async Task WaitForCaptureGateAsync(CancellationToken ct) {
        var gateDeadline = DateTimeOffset.UtcNow + CaptureGateMaxWait;
        while (Interlocked.CompareExchange(ref _captureInFlight, 1, 0) != 0) {
            ct.ThrowIfCancellationRequested();
            if (DateTimeOffset.UtcNow >= gateDeadline) {
                throw new TimeoutException(
                    $"timed out after {CaptureGateMaxWait.TotalMinutes:0} min waiting for an in-progress capture to release the camera. Likely a manual capture running a very long exposure or a download stalled on a slow bridge; check the daemon log for an active capture. If none is running the in-flight gate is stuck and the daemon must be restarted to clear it — a reconnect does not reset the gate.");
            }
            await Task.Delay(CaptureGatePollInterval, ct).ConfigureAwait(false);
        }
    }

    /// <summary>
    /// Synchronous live snapshot for the Sequencer from the §32.4 cache (never throws after
    /// Dispose). Populates what the instructions consume: <c>Connected</c> (TakeExposure/cooling
    /// guards), name/id, temperature + cooler state, readout modes and the dew heater for the
    /// camera-control instructions. The ~40 remaining CameraInfo members stay at defaults — no
    /// registered instruction reads them headless.
    /// </summary>
    public CameraInfo GetInfo() {
        var info = GetCameraInfo();
        // Outside _gate: the switch service takes its own lock.
        info.HasDewHeater = info.Connected && _dewHeater?.Invoke()?.HasDewHeater(info.DeviceId) == true;
        return info;
    }

    private CameraInfo GetCameraInfo() {
        lock (_gate) {
            var connected = _lifecycle.Live is not null;
            var runtime = _runtime;
            return new CameraInfo {
                Connected = connected,
                Name = _lifecycle.Device?.Name ?? string.Empty,
                DeviceId = _lifecycle.Device?.UniqueId ?? string.Empty,
                Temperature = connected ? runtime.CcdTemperature ?? double.NaN : double.NaN,
                CoolerOn = connected && runtime.CoolerOn,
                CoolerPower = connected ? runtime.CoolerPowerPct ?? double.NaN : double.NaN,
                // #1187 — the CoolCamera/WarmCamera instructions' Validate() refuses a camera that
                // reports no set-point regulation; left unset, every cooling step failed validation.
                CanSetTemperature = connected && _capabilities?.CanSetTemperature == true,
                TemperatureSetPoint = connected ? runtime.CoolerSetpointC ?? double.NaN : double.NaN,
                ReadoutModes = connected ? _capabilities?.ReadoutModes ?? [] : [],
            };
        }
    }

    /// <summary>
    /// §14e PRb — the sequencer capture: maps the NINA <see cref="CaptureSequence"/> onto the shared
    /// pipeline and returns once the frame is downloaded and handed to the background saver, so the
    /// next exposure starts while it is written (CameraService.Saving.cs). Serializes against REST captures via
    /// the same in-flight gate (waiting, not failing — a sequence must queue behind a manual
    /// snapshot, not abort). Throws on a failed capture so the instruction's attempt/error policy
    /// engages; genuine sequencer cancellation aborts the exposure and propagates.
    /// </summary>
    public async Task<IExposureData> CaptureImage(CaptureSequence sequence, CancellationToken token, IProgress<ApplicationStatus>? progress, string targetName = "") {
        ArgumentNullException.ThrowIfNull(sequence);
        // A store that fell off mid-run is a reason to stop and ask, not a failed frame: the typed
        // refusal parks the run awaiting the user (TakeExposure) — 2026-10-16 every frame failed in an
        // instant and still fired the dither, a loop the user saw as the guider settling for minutes.
        if (StoreEjected(out var ejectedDir)) {
            throw new StoreUnavailableException(StoreMissingMessage(ejectedDir));
        }
        ICameraDevice? client;
        lock (_gate) {
            client = _lifecycle.Live;
        }
        if (client is null) {
            throw new CameraUnavailableException(CameraNotConnectedMessage);
        }
        if (_frames is null) {
            throw new InvalidOperationException("frame catalog is not configured; captures cannot be stored");
        }
        // #1689 — a light is not taken through the dome wall: while the dome follows the mount, wait (up to
        // the profile's dome sync timeout) for it to arrive. Calibration frames don't look through the slit.
        if (string.IsNullOrWhiteSpace(sequence.ImageType) || sequence.ImageType == ImageTypes.LIGHT) {
            if (_domeFollower?.Invoke() is { IsFollowing: true } follower) {
                await follower.WaitForDomeSynchronization(token).ConfigureAwait(false);
            }
        }

        var imageType = string.IsNullOrWhiteSpace(sequence.ImageType) ? ImageTypes.LIGHT : sequence.ImageType;
        if (await HoldForColdSensorAsync(imageType, sequence.WaitsInPlan ? TimeSpan.Zero : TimeSpan.MaxValue, progress, token).ConfigureAwait(false)
                && sequence.WaitsInPlan) {
            throw new SequenceItemNotReadyException("the camera's cooler stopped");
        }

        var request = new ExposureRequestDto(
            ExposureSec: sequence.ExposureTime,
            Gain: sequence.Gain < 0 ? null : sequence.Gain, // NINA convention: -1 = camera default
            BinX: Math.Max(1, (int)(sequence.Binning?.X ?? 1)),
            BinY: Math.Max(1, (int)(sequence.Binning?.Y ?? 1)),
            FilterName: sequence.FilterType?.Name,
            CameraOffset: sequence.Offset < 0 ? null : sequence.Offset); // same -1 convention as Gain
        var effectiveTarget = string.IsNullOrWhiteSpace(targetName) ? "Sequence capture" : targetName;

        // Acquire the shared in-flight gate (REST rejects when busy; the sequencer WAITS — a
        // sequence capture must queue behind a manual snapshot, not abort the run).
        await WaitForCaptureGateAsync(token).ConfigureAwait(false);
        try {
            // Re-snapshot under the gate: a disconnect/reconnect during a long queue wait can
            // supersede the client we grabbed before the loop, and we must not issue ASCOM commands
            // (ApplyExposureSettings/StartExposure) against a stale connection — fast-fail instead.
            // (_frames needs no re-check: it's set once in the constructor and never reassigned.)
            lock (_gate) {
                client = _lifecycle.Live;
            }
            if (client is null) {
                throw new CameraUnavailableException(CameraNotConnectedMessage);
            }
            // A frame whose background save failed is retried before this shutter opens; a store that
            // still refuses it pauses the run with the frame held (StoreUnavailableException).
            await RetryFailedSavesAsync().ConfigureAwait(false);
            if (string.Equals(imageType, ImageTypes.BIAS, StringComparison.OrdinalIgnoreCase)) {
                request = request with { ExposureSec = BiasExposureSec(client, sequence.ExposureTime) };
            }
            var frameId = Guid.NewGuid();
            // progress is intentionally not forwarded: the headless daemon reports capture progress
            // to clients over the §60.9 WS stream (SequencerService), not through NINA's in-process
            // IProgress reporter, which has no subscriber in the server.
            var ok = await CaptureWithRetryAsync(
                id => CaptureCoreAsync(CurrentClientOrThrow(), id, request, imageType, MapFrameType(imageType), effectiveTarget, token, sequence.Night,
                    saveInBackground: true),
                frameId, effectiveTarget).ConfigureAwait(false);
            if (!ok) {
                // The store can drop while this capture waited its turn: still a pause, not a failed frame.
                if (StoreEjected(out var lostDir)) {
                    throw new StoreUnavailableException(StoreMissingMessage(lostDir));
                }
                throw new InvalidOperationException(
                    $"capture of '{effectiveTarget}' failed — see the daemon log for the cause (device timeout, disconnect, or storage failure)");
            }
            LogSequencerCaptureComplete(frameId, imageType, effectiveTarget);
            return new PersistedFrameExposureData();
        } finally {
            Interlocked.Exchange(ref _captureInFlight, 0);
            RefreshCacheOnce();
        }
    }

    internal const string CameraNotConnectedMessage = "The camera isn't connected.";

    // The connection each capture attempt runs on: re-read per attempt, so the retry after a lost
    // exposure uses the client a reconnect put in place rather than the superseded one.
    private ICameraDevice CurrentClientOrThrow(string? nextStep = null) {
        lock (_gate) {
            return _lifecycle.Live is { } c
                ? c
                : throw new CameraUnavailableException(CameraNotConnectedMessage, nextStep, null);
        }
    }
    internal const string CameraLostMessage = "The camera stopped responding — it may have dropped off USB or lost power.";
    // Outside a run (autofocus, plate solves, rotation assist) nothing waits for Resume (#1436).
    internal const string CameraLostTryAgain = "Check its USB cable and power, then try again.";
    internal const string CameraNotConnectedTryAgain = "Connect it, then try again.";

    /// <summary>
    /// One capture with a single retry when the camera itself failed (a stalled exposure, a driver
    /// error, the camera vanishing mid-exposure): a one-off glitch costs one frame's time, not the
    /// run. A second device failure in the same capture is a camera that's gone:
    /// <see cref="CameraUnavailableException"/>, which the sequencer turns into a pause awaiting the
    /// user; <paramref name="lostNextStep"/> is what a caller outside a run tells the user instead.
    /// Each capture gets its own retry, so a failed manual snapshot or analysis frame earlier
    /// doesn't use it up. Failures that aren't the camera's (a full or ejected disk, a catalog
    /// error) return false unchanged.
    /// </summary>
    internal async Task<bool> CaptureWithRetryAsync(Func<Guid, Task<bool>> capture, Guid frameId, string label, string? lostNextStep = null) {
        for (var failures = 1; ; failures++) {
            var before = DeviceFailureCount;
            bool ok;
            try {
                ok = await capture(frameId).ConfigureAwait(false);
            } catch (Exception ex) when (ex is not OperationCanceledException && DeviceFailureCount > before) {
                if (failures >= DeviceFailuresBeforeLost) {
                    throw new CameraUnavailableException(CameraLostMessage, lostNextStep, ex);
                }
                LogRetryingAfterDeviceFailure(label);
                frameId = Guid.NewGuid();
                continue;
            }
            if (ok || DeviceFailureCount == before) {
                return ok;
            }
            if (failures >= DeviceFailuresBeforeLost) {
                throw new CameraUnavailableException(CameraLostMessage, lostNextStep, null);
            }
            LogRetryingAfterDeviceFailure(label);
            frameId = Guid.NewGuid();
        }
    }

    [LoggerMessage(Level = LogLevel.Warning, Message = "The camera failed a capture of '{Label}' — trying once more before treating it as lost.")]
    private partial void LogRetryingAfterDeviceFailure(string label);

    // A bias is the sensor's read-out with no exposure at all, so it runs at the shortest exposure
    // the camera can take, whatever the step asked for (generated bias steps carry a 1 ms placeholder).
    // A camera that can't report its minimum, or reports 0, keeps the step's exposure.
    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "ExposureMin is an optional ASCOM read; any driver/HTTP failure means 'unknown' and the step's exposure stands.")]
    private double BiasExposureSec(ICameraDevice client, double requested) {
        double min;
        var readThisConnection = false;
        lock (_gate) {
            min = _capabilities?.MinExposureSec ?? 0;
            if (min <= 0 && _exposureMinRead is { } read && ReferenceEquals(read.Client, client)) {
                // Final for this connection whatever it was: a driver that can't report it (threw,
                // or said 0) isn't asked again on every bias frame.
                min = read.Min;
                readThisConnection = true;
            }
        }
        if (min <= 0 && !readThisConnection) {
            // Read once per connection, not on every bias frame (a new client re-reads it).
            try { min = client.ExposureMin; } catch (Exception) { min = 0; }
            lock (_gate) {
                _exposureMinRead = (client, min);
            }
        }
        return min > 0 && double.IsFinite(min) ? min : requested;
    }

    // ExposureMin read straight from the driver when the cached capabilities lack it, with the
    // connection it was read on.
    private (ICameraDevice Client, double Min)? _exposureMinRead;

    // NINA ImageTypes → §28 catalog FrameType. SNAPSHOT counts as a light; DARKFLAT (used by some
    // NINA flows) coarsens to the catalog's Dark — the FrameType enum has no DarkFlat — while the
    // FITS IMAGETYP header preserves the finer "DARKFLAT" string. The catalog type is intentionally
    // broader than the header for these, not a mismatch.
    internal static FrameType MapFrameType(string? imageType) => imageType?.ToUpperInvariant() switch {
        "FLAT" => FrameType.Flat,
        "DARK" or "DARKFLAT" => FrameType.Dark,
        "BIAS" => FrameType.Bias,
        _ => FrameType.Light,
    };

    /// <summary>
    /// Inert <see cref="IExposureData"/> returned by <see cref="CaptureImage"/>: the frame is
    /// persisted server-side by the pipeline, and the WPF-era in-memory image path is not ported —
    /// ARA's <c>TakeExposure</c> discards this by design; anything that tries to consume it fails
    /// loudly rather than silently working with no data.
    /// </summary>
    private sealed class PersistedFrameExposureData : IExposureData {
        public int BitDepth => 16;
        public ImageMetaData MetaData { get; } = new ImageMetaData();
        public Task<IImageData> ToImageData(IProgress<ApplicationStatus>? progress = default, CancellationToken cancelToken = default) =>
            Task.FromException<IImageData>(new NotSupportedException(
                "The captured frame was persisted to the §28 catalog server-side; the in-memory image pipeline is not ported (§2105)."));
    }

    // ── §28 plate-solve capture ──────────────────────────────────────────────────────────────────
    // CaptureSolver's only image source. Before this landed it threw NotSupported, which took down
    // every centering caller (CenterAndRotate, POST /platesolve/center, the §58.4 flip recenter,
    // the §35 safety re-center) on the first exposure. Rides the same unpersisted capture core as
    // the §59 autofocus probe: expose → download → wrap the raw 16-bit frame as IImageData (the
    // CLI solvers write it to a temp FITS themselves) → an AutoSTF 8-bit render for the progress
    // thumbnail. The frame is deliberately not catalogued (SNAPSHOT semantics).
    public async Task<IRenderedImage> CaptureAndPrepareImage(CaptureSequence sequence, PrepareImageParameters parameters, CancellationToken token, IProgress<ApplicationStatus>? progress) {
        ArgumentNullException.ThrowIfNull(sequence);
        var request = SolveCaptureRequest(sequence);
        if (request.ExposureSec <= 0 || double.IsNaN(request.ExposureSec) || double.IsInfinity(request.ExposureSec)) {
            throw new ArgumentOutOfRangeException(nameof(sequence), request.ExposureSec,
                "plate-solve exposure must be a positive, finite number of seconds (Options → Plate solving → Exposure time)");
        }
        // Same caps check as the autofocus probe: ApplyExposureSettings' TrySet logs-and-skips an
        // unsupported binning, so the frame would come back unbinned while PlateSolveParameter
        // still hands the solver a binned pixel scale — an opaque solver failure instead of this.
        CameraCapabilitiesDto? caps;
        lock (_gate) {
            caps = _capabilities;
        }
        if (caps is not null && caps.MaxBinX > 0 && caps.MaxBinY > 0
                && (request.BinX > caps.MaxBinX || request.BinY > caps.MaxBinY)) {
            throw new ArgumentOutOfRangeException(nameof(sequence), $"{request.BinX}x{request.BinY}",
                $"plate-solve binning exceeds the camera's supported maximum ({caps.MaxBinX}x{caps.MaxBinY}) — lower it in Options → Plate solving → Binning");
        }
        // Same shape for the exposure: outside the camera's range it would surface as an opaque
        // StartExposure device fault instead of this.
        if (caps is not null && caps.MaxExposureSec > 0
                && (request.ExposureSec < caps.MinExposureSec || request.ExposureSec > caps.MaxExposureSec)) {
            throw new ArgumentOutOfRangeException(nameof(sequence), request.ExposureSec,
                $"plate-solve exposure is outside the camera's supported range ({caps.MinExposureSec}–{caps.MaxExposureSec} s) — change it in Options → Plate solving → Exposure time");
        }
        var frame = await CaptureUnpersistedAsync(request, "plate-solve", token).ConfigureAwait(false);
        // Hardware binning mixes the CFA cells, so only a 1×1 OSC frame is still a Bayer mosaic.
        // Metadata-only on this path: the solver's temp FITS carries no BAYERPAT card (the persisted
        // capture path stamps that header itself); the CLI solvers work on the raw mosaic regardless.
        var isBayered = caps?.BayerPattern is not null && request.BinX == 1 && request.BinY == 1;
        // The legacy profile is only CARRIED by the wrap (RenderImage hands it to the RenderedImage,
        // which reads it in Stretch/DetectStars); the solve path never calls those and SaveToDisk
        // does not touch it — so null is fine.
        var profile = _legacyProfile?.Invoke();
        var cameraName = _lifecycle.Device?.Name;
        // The AutoSTF render is ~50-200 ms on a full frame; keep it off the caller's thread.
        return await Task.Run(() => RenderForSolve(frame, request, isBayered, cameraName, profile), token)
            .ConfigureAwait(false);
    }

    /// <summary>
    /// The exposure the solve sequence asks for, in the daemon's own request shape. NINA's
    /// CaptureSequence uses -1 for "leave gain/offset at the camera's current value"; ARA's DTO
    /// says that with null. Binning below 1 (an unset BinningMode) reads as 1×1. FilterName is
    /// carried for completeness only: ApplyExposureSettings does not drive the wheel from it (both
    /// centering call sites pass no filter, and CaptureSolver owns the filter restore).
    /// </summary>
    internal static ExposureRequestDto SolveCaptureRequest(CaptureSequence sequence) {
        var binX = Math.Max(1, (int)(sequence.Binning?.X ?? 1));
        var binY = Math.Max(1, (int)(sequence.Binning?.Y ?? 1));
        return new ExposureRequestDto(
            ExposureSec: sequence.ExposureTime,
            Gain: sequence.Gain >= 0 ? sequence.Gain : null,
            BinX: binX,
            BinY: binY,
            FilterName: sequence.FilterType?.Name,
            CameraOffset: sequence.Offset >= 0 ? sequence.Offset : null);
    }

    /// <summary>
    /// Wrap an unpersisted frame for the solver: the raw 16-bit pixels as <see cref="IImageData"/>
    /// (what <c>ImageSolver</c> hands the CLI solver, which writes its own temp FITS) plus an
    /// AutoSTF 8-bit render whose only consumer is <c>CaptureSolver</c>'s progress thumbnail.
    /// Static and side-effect free so the wrap is unit-testable without a camera.
    /// </summary>
    internal static IRenderedImage RenderForSolve(AnalysisFrame frame, ExposureRequestDto request, bool isBayered,
            string? cameraName, OpenAstroAra.Profile.Interfaces.IProfileService? profile) {
        // AnalysisFrame owns the only reference to the downloaded buffer; reuse it rather than
        // copying a full frame (~120 MB on a 60 MP sensor) per solve attempt.
        var pixels = System.Runtime.InteropServices.MemoryMarshal.TryGetArray(frame.Pixels, out var segment)
                && segment.Offset == 0 && segment.Array is { } arr && segment.Count == arr.Length
            ? arr
            : frame.Pixels.ToArray();
        var meta = new ImageMetaData();
        meta.Image.ExposureTime = request.ExposureSec;
        meta.Image.ImageType = "SNAPSHOT";
        meta.Image.ExposureStart = frame.CapturedAt.UtcDateTime;
        meta.Camera.BinX = request.BinX;
        meta.Camera.BinY = request.BinY;
        meta.Camera.Gain = request.Gain ?? -1;
        meta.Camera.Offset = request.CameraOffset ?? -1;
        if (!string.IsNullOrEmpty(cameraName)) {
            meta.Camera.Name = cameraName;
        }
        var raw = new BaseImageData(pixels, frame.Width, frame.Height, bitDepth: 16, isBayered: isBayered,
            meta, profile!, null!, null!);
        // The one AutoSTF display render the codebase has, so the two paths cannot drift.
        return raw.RenderImage();
    }

    // ── Unported IImagingMediator surface — the §2105 image pipeline lands these ────────────────
    public Task<IRenderedImage> PrepareImage(IImageData imageData, PrepareImageParameters parameters, CancellationToken token) =>
        Task.FromException<IRenderedImage>(new NotSupportedException("the in-memory render pipeline is not ported (§2105)"));
    public Task<IRenderedImage> PrepareImage(IExposureData imageData, PrepareImageParameters parameters, CancellationToken token) =>
        Task.FromException<IRenderedImage>(new NotSupportedException("the in-memory render pipeline is not ported (§2105)"));
    public Task<bool> StartLiveView(CaptureSequence sequence, CancellationToken ct) =>
        Task.FromException<bool>(new NotSupportedException("live view is not ported (§2105)"));
    public void DestroyImage() { }
    public int GetImageRotation() => 0;
    public void SetImageRotation(int rotation) { }
    void IImagingMediator.SetSubSambleRectangle(ObservableRectangle observableRectangle) { }
    public event EventHandler<ImagePreparedEventArgs>? ImagePrepared;

    // ── ICameraMediator control surface ──────────────────────────────────────────────────────────
    // The capture-producing members stay NotSupported: TakeExposure goes through IImagingMediator
    // above, and no registered instruction calls raw Capture/Download/LiveView (per the #315
    // capture-block note, IsFreeToCapture now truthfully reflects the shared in-flight gate).

    public Task Capture(CaptureSequence sequence, CancellationToken token, IProgress<ApplicationStatus> progress) =>
        Task.FromException(new NotSupportedException("raw mediator Capture is not wired; captures go through IImagingMediator.CaptureImage"));
    public IAsyncEnumerable<IExposureData> LiveView(CancellationToken token) =>
        throw new NotSupportedException("live view is not ported (§2105)");
    public IAsyncEnumerable<IExposureData> LiveView(CaptureSequence sequence, CancellationToken token) =>
        throw new NotSupportedException("live view is not ported (§2105)");
    public Task<IExposureData> Download(CancellationToken token) =>
        Task.FromException<IExposureData>(new NotSupportedException("raw mediator Download is not wired; captures go through IImagingMediator.CaptureImage"));

    void ICameraMediator.AbortExposure() {
        ICameraDevice? client;
        lock (_gate) {
            client = _lifecycle.Live;
        }
        if (client is not null) {
            TryAbortQuietly(client);
            RefreshCacheOnce();
        }
    }

    // Per-exposure settings ride on the CaptureSequence; these WPF-era knobs are no-ops headless.
    public void SetBinning(short x, short y) { }
    void ICameraMediator.SetSubSambleRectangle(ObservableRectangle observableRectangle) { }

    // ── #1545 the camera steps of an imported plan ───────────────────────────────────────────────

    // Wall-clock ceiling for one property write: a call that takes longer is a hung driver. No terminal condition:
    // the write returning is the command done.
    internal static readonly DeviceCommandPolicy WritePolicy = new(Contracts.DeviceType.Camera,
        HardTimeout: TimeSpan.FromMinutes(1), PollInterval: TimeSpan.FromMilliseconds(100), MaxPolls: 600);
    private DeviceCommand? _command;
    private DeviceCommand Command => _command ??= new DeviceCommand(WritePolicy, _faults, _logger);

    private static EquipmentRefusedException NotConnected() => new(EquipmentRefusalCause.NotConnected, CameraNotConnectedMessage);

    async Task ICameraMediator.SetReadoutMode(short mode, CancellationToken ct) {
        if (_lifecycle.Live is null) {
            throw NotConnected();
        }
        // As in NINA, the mode changes between exposures: under a running one the driver refuses it or spoils the frame.
        await WaitForCaptureGateAsync(ct).ConfigureAwait(false);
        try {
            var client = _lifecycle.Live ?? throw NotConnected();
            await Command.RunAsync(new DeviceCommandRequest($"change to readout mode {mode}",
                Call: () => WriteReadoutModeIfListed(client, mode),
                IsLive: () => _lifecycle.IsLive(client),
                CurrentDevice: () => _lifecycle.DeviceIfCurrent(client)), ct).ConfigureAwait(false);
        } finally {
            Interlocked.Exchange(ref _captureInFlight, 0);
            RefreshCacheOnce();
        }
    }

    // The list comes from the driver, not from the cached capabilities, as in SetReadoutModeAsync. A driver without
    // one has a single mode, number 0 (as in NINA): the camera is in it already.
    private void WriteReadoutModeIfListed(ICameraDevice client, short mode) {
        IList<string>? modes;
        try { modes = client.ReadoutModes; } catch (ASCOM.NotImplementedException) { modes = null; }
        var highest = Math.Max(modes?.Count ?? 0, 1) - 1;
        if (mode < 0 || mode > highest) {
            throw new EquipmentRefusedException(EquipmentRefusalCause.NotSupported,
                $"This camera has no readout mode {mode}. The highest is {highest}.");
        }
        if (modes is { Count: > 0 }) {
            WriteReadoutMode(client, mode);
        }
    }

    async Task ICameraMediator.SetDewHeater(bool onOff, CancellationToken ct) {
        var info = GetInfo();
        if (!info.Connected) {
            throw NotConnected();
        }
        if (_dewHeater?.Invoke() is not { } heater) {
            throw DewHeaterPairing.NoHeater();
        }
        await heater.SetDewHeaterAsync(info.DeviceId, onOff, ct).ConfigureAwait(false);
    }

    // ── #1187 sequencer cooling (NINA CameraVM.CoolCamera/WarmCamera semantics) ──────────────────
    // Every set-point and cooler write goes through SetCoolerAsync, so the §25.5.5 capability gate
    // and the #1076 cooling-fan interlock (fan started before the first cooler-on, a fan that cannot
    // start refuses the cool, fan stopped after the cooler-off) cover sequences exactly as they
    // cover the REST cooler control.

    /// <summary>Ramp checkpoint spacing: the set-point moves along the start→target line every
    /// 15 s (NINA), in whole degrees until the last checkpoint, which writes the exact target.</summary>
    internal static readonly TimeSpan CoolingRampInterval = TimeSpan.FromSeconds(15);
    /// <summary>Sensor poll spacing while waiting for the final set-point (NINA: 5 s).</summary>
    internal static readonly TimeSpan CoolingPollInterval = TimeSpan.FromSeconds(5);
    /// <summary>Give up after this long without the sensor closing on the target by
    /// <see cref="CoolingProgressC"/> while the TEC has been pinned for the WHOLE of it — ≥99 % on a
    /// cool, ≤1 % on a warm — or its power is unreadable (NINA: 2 min at saturated power). #1210:
    /// the saturated reading must persist for the full stall; one 100 % sample from a driver that
    /// regulates at full power for a while no longer puts the whole descent under this bound, and
    /// ≤1 % during a cool is headroom (the TEC is idling), never saturation.</summary>
    internal static readonly TimeSpan CoolingStallTimeout = TimeSpan.FromMinutes(2);
    /// <summary>The same, while the TEC still reports headroom. NINA waited forever here;
    /// a bound keeps a regulator that settles just outside tolerance from hanging the sequence.</summary>
    internal static readonly TimeSpan CoolingRegulatingTimeout = TimeSpan.FromMinutes(10);
    /// <summary>#1210 — how often a ramp re-runs the cooling-fan interlock (switch-list read + fan
    /// write) while it steps the set-point: the §58 warm ramp's once a minute, not every 15 s step.
    /// The first write of a ramp always syncs (that is the hazardous off→on edge).</summary>
    internal static readonly TimeSpan CoolingFanSyncInterval = TimeSpan.FromMinutes(1);
    /// <summary>Pause at the warm target before the cooler-off (NINA: 20 s).</summary>
    internal static readonly TimeSpan WarmCoolerOffSettle = TimeSpan.FromSeconds(20);
    /// <summary>Cooling is done at target + 1 °C, warming at target − 1 °C (NINA).</summary>
    internal const double CoolingReachedToleranceC = 1.0;
    internal const double CoolingProgressC = 0.5;
    /// <summary><see cref="AtTargetTemp"/> tolerance (NINA's CameraVM.AtTargetTemp: ±2 °C).</summary>
    internal const double AtTargetToleranceC = 2.0;
    /// <summary>WarmCamera's set-point target (NINA): a TEC cannot warm past ambient, so on a
    /// colder night the warm stalls short of it and still switches the cooler off. Deliberately
    /// NOT <see cref="UnattendedShutdownService.WarmTargetC"/> (10 °C), decided in #1210: this is an
    /// operator-authored step (imported NINA plans expect NINA's 20 °C and may give it an hour),
    /// whereas the §58 unattended warm-up is a time-capped safety ramp that only needs the sensor
    /// off the deep-cold shock before the daemon switches the TEC off on its own.</summary>
    internal const double WarmCameraTargetC = 20.0;

    /// <summary>Test seam for the cooling ramp's waits (ramps run minutes; tests run them instantly).</summary>
    internal Func<TimeSpan, CancellationToken, Task> CoolingDelay { get; set; } = Task.Delay;

    // The final target of an in-flight CoolCamera/WarmCamera (the device set-point read-back is only
    // the current ramp step). NaN when no sequencer cooling is running. Guarded by _gate.
    private double _coolingTargetC = double.NaN;
    // #1210 — one sequencer cooling call at a time: a second CoolCamera/WarmCamera while one is in
    // flight would clobber _coolingTargetC and fight the ramp for the set-point. Not reachable
    // from the single sequencer executor today; refused with a clear reason rather than raced.
    // Guarded by _gate.
    private bool _sequencerCoolingActive;

    /// <summary>The in-flight sequencer cooling target, else the cooler's set-point read-back while
    /// the cooler is on; NaN when disconnected or the cooler is off.</summary>
    public double TargetTemp {
        get {
            lock (_gate) {
                if (_lifecycle.Live is null) {
                    return double.NaN;
                }
                if (!double.IsNaN(_coolingTargetC)) {
                    return _coolingTargetC;
                }
                return _runtime.CoolerOn ? _runtime.CoolerSetpointC ?? double.NaN : double.NaN;
            }
        }
    }

    public bool AtTargetTemp {
        get {
            double temperature;
            lock (_gate) {
                temperature = _lifecycle.State == EquipmentConnectionState.Connected ? _runtime.CcdTemperature ?? double.NaN : double.NaN;
            }
            var target = TargetTemp;
            return !double.IsNaN(temperature) && !double.IsNaN(target) && Math.Abs(temperature - target) <= AtTargetToleranceC;
        }
    }

    /// <summary>
    /// #1187 — the sequencer's CoolCamera. <paramref name="duration"/> zero (or a start already
    /// within 1 °C) writes the target at once; otherwise the set-point ramps linearly over it. Then
    /// waits for the sensor to reach target + 1 °C. False (with the reason reported on
    /// <paramref name="progress"/>) when the camera is disconnected, cannot take a set-point, the
    /// fan interlock or driver refuses the write, or the sensor stalls short of the target.
    /// Cancellation holds the set-point at the current sensor temperature and rethrows.
    /// </summary>
    public async Task<bool> CoolCamera(double temperature, TimeSpan duration, IProgress<ApplicationStatus> progress, CancellationToken ct) {
        const string operation = "Cooling";
        var refusal = BeginSequencerCooling(needsSetpoint: true);
        if (refusal is not null) {
            return CoolingFailed(operation, refusal, progress);
        }
        LogSequencerCoolStart(temperature, duration);
        SetCoolingTarget(temperature);
        try {
            var shortfall = await RegulateTemperatureAsync(temperature, duration, cooling: true, progress, ct).ConfigureAwait(false);
            if (shortfall is not null) {
                return CoolingFailed(operation, shortfall, progress);
            }
            progress?.Report(new ApplicationStatus { Status = string.Empty });
            return true;
        } catch (InvalidOperationException ex) {
            // SetCoolerAsync's refusals (fan interlock, capability gate, driver rejection) and a
            // camera that disconnected mid-ramp.
            return CoolingFailed(operation, ex.Message, progress);
        } finally {
            EndSequencerCooling();
        }
    }

    /// <summary>Simple Mode's plan starts the cool and slews meanwhile: write the target and switch
    /// the cooler on, then return. Nothing keeps running, so Stop and Emergency Stop have nothing
    /// to cancel; the target's own Cool Camera waits for the sensor before the first light.</summary>
    // It leaves _coolingTargetC alone: the waiting Cool Camera after it sets that when it regulates.
    public async Task<bool> StartCooling(double temperature, CancellationToken ct) {
        lock (_gate) {
            if (_sequencerCoolingActive) {
                return false; // a cooling step is regulating: leave it be
            }
        }
        try {
            await SetCoolerAsync(enabled: true, temperature, ct).ConfigureAwait(false);
            return true;
        } catch (InvalidOperationException ex) {
            LogStartCoolingFailed(ex.Message);
            return false;
        }
    }

    /// <summary>
    /// #1187 — the sequencer's WarmCamera: with the cooler on, ramp the set-point toward
    /// <see cref="WarmCameraTargetC"/> over <paramref name="duration"/> (a stall short of it — a cold
    /// night — is logged, not a failure), settle 20 s, then switch the cooler off. A cooler that is
    /// off (or whose state cannot be read) is never switched on; it only gets the cooler-off.
    /// Cancellation (an operator stopping the sequence) skips the cooler-off and leaves the TEC
    /// holding, unlike the §58 unattended warm ramp, which must always reach its cooler-off.
    /// #1210: the on/off decision is one direct read backed by the §32.4 cache — a single transient
    /// Alpaca failure on <c>CoolerOn</c> must not skip the ramp and cut a TEC straight from −20 °C.
    /// </summary>
    public async Task<bool> WarmCamera(TimeSpan duration, IProgress<ApplicationStatus> progress, CancellationToken ct) {
        const string operation = "Warming";
        var refusal = BeginSequencerCooling(needsSetpoint: false);
        if (refusal is not null) {
            return CoolingFailed(operation, refusal, progress);
        }
        LogSequencerWarmStart(duration);
        try {
            var telemetry = await ReadCoolingTelemetryAsync().ConfigureAwait(false)
                ?? throw new InvalidOperationException("camera is not connected");
            bool canSetTemperature;
            bool? coolerOn;
            double temperature;
            lock (_gate) {
                canSetTemperature = _capabilities?.CanSetTemperature != false;
                // The direct read decides; a read that threw this pass falls back to the cached
                // state when the refresh pass knows it (SetCoolerAsync's interlock reads the same
                // cache). Unknown both ways still only gets the cooler-off below.
                coolerOn = telemetry.CoolerOn ?? (_runtime.CoolerStateKnown ? _runtime.CoolerOn : null);
                temperature = double.IsNaN(telemetry.Temperature) ? _runtime.CcdTemperature ?? double.NaN : telemetry.Temperature;
            }
            if (coolerOn is null) {
                LogSequencerWarmCoolerUnknown();
            }
            if (coolerOn == true) {
                if (canSetTemperature && !double.IsNaN(temperature)
                        && temperature < WarmCameraTargetC - CoolingReachedToleranceC) {
                    SetCoolingTarget(WarmCameraTargetC);
                    var shortfall = await RegulateTemperatureAsync(WarmCameraTargetC, duration, cooling: false, progress, ct, temperature).ConfigureAwait(false);
                    if (shortfall is not null) {
                        LogSequencerWarmShort(shortfall);
                    }
                }
                progress?.Report(new ApplicationStatus { Status = "Waiting to turn the cooler off" });
                await CoolingDelay(WarmCoolerOffSettle, ct).ConfigureAwait(false);
            }
            await SetCoolerAsync(enabled: false, targetTemperatureC: null, ct).ConfigureAwait(false);
            progress?.Report(new ApplicationStatus { Status = string.Empty });
            return true;
        } catch (InvalidOperationException ex) {
            return CoolingFailed(operation, ex.Message, progress);
        } finally {
            EndSequencerCooling();
        }
    }

    /// <summary>Ramp (or set) the set-point, then wait for the sensor. Null when the target was
    /// reached, else why not. Throws <see cref="InvalidOperationException"/> on a refused write or
    /// a lost camera, and rethrows cancellation after holding the set-point where the sensor is.</summary>
    private async Task<string?> RegulateTemperatureAsync(double target, TimeSpan duration, bool cooling,
            IProgress<ApplicationStatus>? progress, CancellationToken ct, double startTemperature = double.NaN) {
        var label = cooling ? "Cooling camera" : "Warming camera";
        // The caller's already-resolved start (WarmCamera: direct read with the cache behind it)
        // wins; a second direct read here could fail where the first did not and skip the ramp.
        var start = double.IsNaN(startTemperature)
            ? (await ReadCoolingTelemetryAsync().ConfigureAwait(false))?.Temperature ?? double.NaN
            : startTemperature;
        var wrote = false;
        // A cooler-off after this point (Emergency Stop, the REST control) wins over the hold below.
        var offsAtStart = Interlocked.Read(ref _coolerOffs);
        // #1210 — the fan interlock runs on the first write and then once per
        // CoolingFanSyncInterval of ramp time, not on every 15 s set-point step — but ONLY while
        // the cache knows the cooler is still on. A cooler switched off mid-ramp (the REST control,
        // which also stopped the fan; a driver that dropped CoolerOn) makes the next step an
        // off→on edge again, and that edge always runs the #1076 interlock (review of #1317).
        var sinceFanSync = TimeSpan.Zero;
        async Task WriteStepAsync(double step) {
            ct.ThrowIfCancellationRequested();
            bool coolerKnownOn;
            lock (_gate) {
                coolerKnownOn = _lifecycle.State == EquipmentConnectionState.Connected && _runtime.CoolerStateKnown && _runtime.CoolerOn;
            }
            var syncFan = !wrote || !coolerKnownOn || sinceFanSync >= CoolingFanSyncInterval;
            await SetCoolerAsync(enabled: true, step, syncFan, ct).ConfigureAwait(false);
            wrote = true;
            if (syncFan) {
                sinceFanSync = TimeSpan.Zero;
            }
        }
        // #2076 — how long (virtual time) the cooler has read back off while this cool commanded it
        // on: a camera with no 12 V. A known-on read restarts it; an unknown read leaves it; a
        // cooler-off since the start (Emergency Stop, the REST control) is not this fault. Cooling
        // only: a warm whose cooler drops to off is not short of power.
        var coolerOffFor = TimeSpan.Zero;
        bool CoolerNotResponding(bool? coolerOn, TimeSpan elapsed) {
            if (!cooling || Interlocked.Read(ref _coolerOffs) != offsAtStart) {
                coolerOffFor = TimeSpan.Zero;
                return false;
            }
            if (coolerOn == true) {
                coolerOffFor = TimeSpan.Zero;
            } else if (coolerOn == false) {
                coolerOffFor += elapsed;
            }
            return coolerOffFor >= CoolerResponseWatch.DefaultWindow;
        }
        string NotRespondingShortfall() {
            // Warn, then fail (#2076 user decision): the step's poll time can reach the minute a
            // refresh pass before the watch does, and a cooler-off right after the failure would
            // reset the watch before it ever warned.
            ReportCoolerNotRespondingFromStep();
            return string.Create(CultureInfo.InvariantCulture,
                $"the cooler is not responding: is the camera's 12 V connected? (CoolerOn still reads off {coolerOffFor.TotalMinutes:0} min after it was switched on)");
        }
        try {
            double? last = null;
            if (duration > TimeSpan.Zero && !double.IsNaN(start) && Math.Abs(start - target) > CoolingReachedToleranceC) {
                var checkpoints = (int)(duration.Ticks / CoolingRampInterval.Ticks);
                for (var i = 1; i <= checkpoints; i++) {
                    var fraction = (double)(i * CoolingRampInterval.Ticks) / duration.Ticks;
                    var step = fraction >= 1
                        ? target
                        : Math.Round(start + ((target - start) * fraction), MidpointRounding.AwayFromZero);
                    if (step != last) {
                        await WriteStepAsync(step).ConfigureAwait(false);
                        last = step;
                    }
                    ReportCooling(progress, label, target, fraction);
                    await CoolingDelay(CoolingRampInterval, ct).ConfigureAwait(false);
                    sinceFanSync += CoolingRampInterval;
                    // #2076 — a long imported ramp must not re-send the set-point (and run the fan
                    // interlock, the cooler reading off) every 15 s for its whole duration.
                    if (cooling && CoolerNotResponding((await ReadCoolingTelemetryAsync().ConfigureAwait(false))?.CoolerOn, CoolingRampInterval)) {
                        var shortfall = NotRespondingShortfall();
                        // The plan's Resume cools to the target, not to a step of this ramp.
                        await WriteStepAsync(target).ConfigureAwait(false);
                        return shortfall;
                    }
                }
            }
            if (last != target) {
                await WriteStepAsync(target).ConfigureAwait(false);
            }

            var telemetry = await ReadCoolingTelemetryAsync().ConfigureAwait(false)
                ?? throw new InvalidOperationException("camera is not connected");
            var stall = new CoolingStall(Distance(telemetry.Temperature, target));
            while (!Reached(telemetry.Temperature, target, cooling)) {
                var span = Math.Abs(start - target);
                ReportCooling(progress, label, target, double.IsNaN(span) || span == 0 ? 0 : 1 - (Distance(telemetry.Temperature, target) / span));
                await CoolingDelay(CoolingPollInterval, ct).ConfigureAwait(false);
                telemetry = await ReadCoolingTelemetryAsync().ConfigureAwait(false)
                    ?? throw new InvalidOperationException("camera is not connected");
                if (CoolerNotResponding(telemetry.CoolerOn, CoolingPollInterval)) {
                    return NotRespondingShortfall();
                }
                stall.Poll(Distance(telemetry.Temperature, target), Saturated(telemetry.CoolerPowerPct, cooling),
                    !cooling || CoolerResponseWatch.Runs(telemetry.CoolerOn, telemetry.CoolerPowerPct, telemetry.Temperature, target));
                if (stall.AtFullPower || stall.WithHeadroom) {
                    var power = telemetry.CoolerPowerPct is double p ? p.ToString("0", CultureInfo.InvariantCulture) + " %" : "unknown";
                    var bound = stall.AtFullPower
                        ? string.Create(CultureInfo.InvariantCulture, $"pinned at that power for {stall.Pinned.TotalMinutes:0} min")
                        : string.Create(CultureInfo.InvariantCulture, $"still regulating after {stall.Idle.TotalMinutes:0} min");
                    return string.Create(CultureInfo.InvariantCulture,
                        $"could not reach {target:0.#} °C (sensor at {telemetry.Temperature:0.#} °C, cooler power {power}, no progress for {stall.Idle.TotalMinutes:0} min, {bound})");
                }
            }
            return null;
        } catch (OperationCanceledException) when (ct.IsCancellationRequested && wrote) {
            // NINA: a cancelled ramp leaves the TEC holding where the sensor is, not still driving
            // toward a target nobody is waiting for.
            await HoldSetpointAtSensorAsync(offsAtStart).ConfigureAwait(false);
            throw;
        }
    }

    /// <summary>How long a sensor has not closed on its target, one poll at a time. Progress restarts it.
    /// Progress counts from the reading at which the cooler started to run: a sensor that warmed up while the
    /// cooler was stopped has to come back first.</summary>
    private sealed class CoolingStall(double distance) {
        private double _best = distance;
        private bool _ran;

        /// <summary>Time without progress.</summary>
        public TimeSpan Idle { get; private set; }

        /// <summary>Consecutive no-progress polls at saturated (or unreadable) power.</summary>
        public TimeSpan Pinned { get; private set; }

        public bool AtFullPower => Pinned >= CoolingStallTimeout;
        public bool WithHeadroom => Idle >= CoolingRegulatingTimeout;

        public void Poll(double distance, bool saturated, bool runs) {
            if (!runs || !_ran) {
                _best = Math.Max(_best, distance);
            }
            _ran = runs;
            if (_best - distance >= CoolingProgressC) {
                _best = distance;
                Idle = Pinned = TimeSpan.Zero;
                return;
            }
            Idle += CoolingPollInterval;
            Pinned = saturated && runs ? Pinned + CoolingPollInterval : TimeSpan.Zero;
        }
    }

    private static double Distance(double temperature, double target) =>
        double.IsNaN(temperature) ? double.PositiveInfinity : Math.Abs(temperature - target);

    /// <summary>Whether the TEC has nothing left to give in the direction it is asked to move: full
    /// power on a cool, idle on a warm (a TEC cannot push the sensor above ambient). Unreadable
    /// power counts as saturated so the shorter bound still applies (#1187). ≤1 % during a cool is
    /// headroom, not saturation (#1210).</summary>
    internal static bool Saturated(double? coolerPowerPct, bool cooling) =>
        coolerPowerPct is not double power || (cooling ? power >= 99 : power <= 1);

    private static bool Reached(double temperature, double target, bool cooling) =>
        !double.IsNaN(temperature)
        && (cooling ? temperature <= target + CoolingReachedToleranceC : temperature >= target - CoolingReachedToleranceC);

    private async Task HoldSetpointAtSensorAsync(long offsAtStart) {
        var temperature = (await ReadCoolingTelemetryAsync().ConfigureAwait(false))?.Temperature ?? double.NaN;
        if (double.IsNaN(temperature)) {
            return;
        }
        try {
            await SetCoolerAsync(enabled: true, temperature, syncFan: true, CancellationToken.None, skipIfOffSince: offsAtStart).ConfigureAwait(false);
        } catch (InvalidOperationException ex) {
            LogSequencerCoolingHoldFailed(ex);
        }
    }

    /// <summary>Why a sequencer cooling call cannot start, or null — in which case the call now
    /// OWNS the sequencer cooling slot and must ALWAYS reach <see cref="EndSequencerCooling"/>
    /// (CoolCamera/WarmCamera do so from a <c>finally</c>; a new caller must too, or the slot
    /// stays taken and every later cooling step is refused). Reads the
    /// capabilities first if the refresh has not yet; unknown capabilities let the write be
    /// attempted. A second call while one is in flight is refused (#1210).</summary>
    private string? BeginSequencerCooling(bool needsSetpoint) {
        bool connected;
        CameraCapabilitiesDto? caps;
        lock (_gate) {
            connected = _lifecycle.Live is not null;
            caps = _capabilities;
        }
        if (!connected) {
            return "camera is not connected";
        }
        if (caps is null) {
            RefreshCacheOnce();
            lock (_gate) {
                caps = _capabilities;
            }
        }
        var refusal = CoolerCapabilityError(caps?.CanSetTemperature, caps?.HasCooler, needsSetpoint ? 0.0 : null);
        if (refusal is not null) {
            return refusal;
        }
        lock (_gate) {
            if (_sequencerCoolingActive) {
                return "another camera cooling step is still running";
            }
            _sequencerCoolingActive = true;
        }
        return null;
    }

    private void EndSequencerCooling() {
        lock (_gate) {
            _coolingTargetC = double.NaN;
            _sequencerCoolingActive = false;
        }
    }

    private bool CoolingFailed(string operation, string reason, IProgress<ApplicationStatus>? progress) {
        LogSequencerCoolingFailed(operation, reason);
        progress?.Report(new ApplicationStatus { Status = $"{operation} failed: {reason}" });
        return false;
    }

    private static void ReportCooling(IProgress<ApplicationStatus>? progress, string label, double target, double fraction) =>
        progress?.Report(new ApplicationStatus {
            Status = string.Create(CultureInfo.InvariantCulture, $"{label} to {target:0.#} °C"),
            Progress = Math.Clamp(fraction, 0, 1),
        });

    private void SetCoolingTarget(double target) {
        lock (_gate) {
            _coolingTargetC = target;
        }
    }

    private readonly record struct CoolingTelemetry(double Temperature, double? CoolerPowerPct, bool? CoolerOn);

    /// <summary>A direct (uncached) sensor read for the ramp's decisions — the §32.4 cache can be a
    /// refresh pass behind. Null when the camera is not connected.</summary>
    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "Per-field read boundary: an unsupported or failing temperature/power/cooler read (or a client disposed by a concurrent disconnect) degrades to unknown, which the stall timeout then bounds. Same pattern as ReadRuntime.")]
    private async Task<CoolingTelemetry?> ReadCoolingTelemetryAsync() {
        ICameraDevice? client;
        lock (_gate) {
            client = _lifecycle.Live;
        }
        if (client is null) {
            return null;
        }
        return await Task.Run(() => {
            double temperature;
            try { temperature = client.CCDTemperature; } catch (Exception) { temperature = double.NaN; }
            double? power;
            try { power = client.CoolerPower; } catch (Exception) { power = null; }
            bool? coolerOn;
            try { coolerOn = client.CoolerOn; } catch (Exception) { coolerOn = null; }
            return new CoolingTelemetry(temperature, power, coolerOn);
        }, CancellationToken.None).ConfigureAwait(false);
    }

    public void RegisterCaptureBlock(ICameraConsumer cameraConsumer) { }
    public void ReleaseCaptureBlock(ICameraConsumer cameraConsumer) { }
    public bool IsFreeToCapture(ICameraConsumer cameraConsumer) => Volatile.Read(ref _captureInFlight) == 0;
    public void RegisterCaptureBlock(object cameraConsumer) { }
    public void ReleaseCaptureBlock(object cameraConsumer) { }
    public bool IsFreeToCapture(object cameraConsumer) => Volatile.Read(ref _captureInFlight) == 0;

    // Connection lifecycle is REST-driven; these mirror the headless stub. The instructions never
    // call them.
    public Task<bool> Connect() => Task.FromResult(false);
    public Task Disconnect() => Task.CompletedTask;
    public Task<IList<string>> Rescan() => Task.FromResult<IList<string>>(new List<string>());

    public void RegisterHandler(object handler) { }
    public void RegisterConsumer(ICameraConsumer consumer) { }
    public void RemoveConsumer(ICameraConsumer consumer) { }
    public void Broadcast(CameraInfo deviceInfo) { }

    public string Action(string actionName, string actionParameters) => string.Empty;
    public string SendCommandString(string command, bool raw = true) => string.Empty;
    public bool SendCommandBool(string command, bool raw = true) => false;
    public void SendCommandBlind(string command, bool raw = true) { }

    public IDevice GetDevice() =>
        throw new NotSupportedException(
            "CameraService does not expose a raw ASCOM IDevice; the Sequencer uses GetInfo()/CaptureImage and connection is driven through the REST surface.");

    public event Func<object, EventArgs, Task>? Connected;
    public event Func<object, EventArgs, Task>? Disconnected;
    public event Func<object, EventArgs, Task>? DownloadTimeout;

    [LoggerMessage(Level = LogLevel.Information, Message = "Sequencer CoolCamera: target {TargetC} °C over {Duration}")]
    private partial void LogSequencerCoolStart(double targetC, TimeSpan duration);

    [LoggerMessage(Level = LogLevel.Warning, Message = "Starting the cool failed: {Reason}")]
    private partial void LogStartCoolingFailed(string reason);

    [LoggerMessage(Level = LogLevel.Information, Message = "Sequencer WarmCamera over {Duration}")]
    private partial void LogSequencerWarmStart(TimeSpan duration);

    [LoggerMessage(Level = LogLevel.Information, Message = "Sequencer WarmCamera stopped short of ambient ({Reason}); switching the cooler off anyway")]
    private partial void LogSequencerWarmShort(string reason);

    [LoggerMessage(Level = LogLevel.Warning, Message = "Sequencer WarmCamera: cooler state unreadable (direct read failed, cache unknown); switching the cooler off without a ramp")]
    private partial void LogSequencerWarmCoolerUnknown();

    [LoggerMessage(Level = LogLevel.Warning, Message = "Sequencer {Operation} failed: {Reason}")]
    private partial void LogSequencerCoolingFailed(string operation, string reason);

    [LoggerMessage(Level = LogLevel.Warning, Message = "Sequencer cooling cancelled; holding the set-point at the sensor temperature failed")]
    private partial void LogSequencerCoolingHoldFailed(Exception ex);

    [LoggerMessage(Level = LogLevel.Information, Message = "Sequencer capture {FrameId} complete ({ImageType}, target '{Target}')")]
    private partial void LogSequencerCaptureComplete(Guid frameId, string imageType, string target);
}
