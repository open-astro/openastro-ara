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
using OpenAstroAra.Equipment.Equipment.MyTelescope;
using OpenAstroAra.Equipment.Interfaces.Mediator;
using OpenAstroAra.Server.Contracts;
using OpenAstroAra.Server.Contracts.Refusals;
using OpenAstroAra.Server.Contracts.WsEvents;
using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Diagnostics.CodeAnalysis;
using System.Globalization;
using System.IO;
using System.Text.Json;
using System.Text.Json.Nodes;
using System.Threading;
using System.Threading.Tasks;
using PierSide = OpenAstroAra.Core.Enums.PierSide;

namespace OpenAstroAra.Server.Services {

    /// <summary>
    /// §45 — the polar-alignment routine. ARA owns the whole routine: the guider is a capture + lease source
    /// (<c>capture_single_frame</c> under the PA-session camera lease), ARA runs the plate solver
    /// (<see cref="IPolarAlignFrameSolver"/>, guide optics; or the main camera's, <see cref="IPolarAlignMainCameraSolver"/>),
    /// turns the mount's RA motor (<see cref="IMountMotionControl"/>), and does the <see cref="PolarAlignGeometry"/> math.
    ///
    /// <para><b>One run</b>: Home → Start → the three-point measurement → the live adjust loop → Done → the mount goes
    /// Home → the verify measurement (the axis afresh from four points or three, with a verdict) → the mount goes Home →
    /// <c>checked</c>. Every run starts from the mount's Home position (tube at the pole, counterweights down), where two
    /// 10° RA turns are safe on any equatorial mount: a mount that can find Home by itself and is not there is refused
    /// (<c>polar-align-not-home</c>); one that cannot is set to its home position by its user, makes no Home trip, and is
    /// turned back to where the run started by the verify measurement. The routine never slews the mount and never
    /// unparks it. The turns are timed, not read (PolarAlignService.Turn.cs), and go the profile's
    /// <c>polar_align.east_direction</c>: the plate solves are the truth about what the mount did.</para>
    ///
    /// <para><b>State machine</b> (the <c>state</c> string in <see cref="PolarAlignStateDto"/>; the measurements are in
    /// PolarAlignService.Stages.cs, the chain after Done in PolarAlignService.Chain.cs):
    /// <c>idle</c> → Start → <c>seeding</c> (frame A → RA-motor turn → frame B → another turn → frame C → three-point
    /// axis fit) → <c>adjusting</c> (tracking stopped; continuous capture→solve, each
    /// solve's alt/az delta from the seed pointing is the user's knob adjustment seen from the camera — §45.8
    /// reverse-projection, no further turns) → Done → <c>homing</c> → <c>checking</c> → <c>homing</c> →
    /// <c>checked</c>. Five consecutive failed solves
    /// park the adjust loop in <c>paused</c> (it keeps retrying at a slower cadence and resumes on the next
    /// good solve); a Stop at any moment lands in <c>stopped</c>, with the mount stopped where it is; a fatal error (seed
    /// solve failure, mount fault, a Find Home that fails) lands in <c>failed</c>.
    /// Every exit path stops the mount and confirms it stopped (PolarAlignService.MountStop.cs), then turns tracking
    /// off.</para>
    /// </summary>
    public sealed partial class PolarAlignService : IPolarAlignService, IDisposable {

        private readonly IGuideCapture _guider;
        private readonly ILogger<PolarAlignService> _logger;
        private readonly IWsBroadcaster? _ws;
        private readonly IPolarAlignFrameSolver _solver;
        private readonly ITelescopeMediator _mount;
        // The seam every motor move, abort and stop count goes through, and the stop confirmation's fresh readings (the
        // daemon's telescope service): the routine never casts its mount to the service.
        private readonly IMountMotionControl _motionControl;
        private readonly IProfileStore _profileStore;
        private readonly object _gate = new();

        // Serializes the Start/Stop lifecycle (including the lease RPCs) — see the skeleton-slice
        // rationale: a retried Start racing a Stop must not interleave set_pa_session calls.
        private readonly SemaphoreSlim _opLock = new(1, 1);

        // §45.12 defaults (profile-configurable settings are the next slice — these are the playbook
        // values). The PA-session lease (timeout, renew interval) belongs to GuideCameraCustody.
        internal const int MaxConsecutiveSolveFailures = 5;
        internal const int SeedSolveAttempts = 3;

        // Instance (not const) so tests — InternalsVisibleTo — shrink the cadences: the real values
        // would make a paused-then-resume loop test take tens of seconds of wall clock. The §45.12
        // user-facing knobs (exposure, binning, seed Δ, cadence, settle) come from the profile's
        // PolarAlignSettingsDto, read once at Start.
        /// <summary>How long a start waits for a looping Guide Camera to stop (#1749).</summary>
        internal TimeSpan LoopStopTimeout { get; set; } = TimeSpan.FromSeconds(10);
        internal TimeSpan PausedRetryDelay { get; set; } = TimeSpan.FromSeconds(5);
        /// <summary>How long after its exposure a guide-camera frame may take to arrive (download and save).</summary>
        internal TimeSpan CaptureCompleteTimeout { get; set; } = TimeSpan.FromSeconds(31);
        /// <summary>The whole wait for a frame of <paramref name="exposureSeconds"/>. A fixed 31 s never let a frame of 30 s
        /// or more arrive, and Polar Align takes up to 60 s.</summary>
        internal TimeSpan CaptureWait(double exposureSeconds) =>
            CaptureCompleteTimeout + TimeSpan.FromSeconds(Math.Max(0.0, exposureSeconds));
        internal TimeSpan RunUnwindGrace { get; set; } = TimeSpan.FromSeconds(15);
        /// <summary>The clock <see cref="RunUnwindGrace"/> runs on: a test ends the grace when its scenario is in place.</summary>
        internal TimeProvider RunUnwindClock { get; set; } = TimeProvider.System;
        internal TimeSpan CaptureRequestPoll { get; set; } = TimeSpan.FromMilliseconds(200);
        internal TimeSpan TrackingConfirmTimeout { get; set; } = TimeSpan.FromSeconds(10);
        internal TimeSpan TrackingConfirmPoll { get; set; } = TimeSpan.FromMilliseconds(250);

        private bool _active;
        private string _state = "idle";
        private int _framesCaptured;
        private string? _lastFrameId;
        private double? _altErrorArcmin;
        private double? _azErrorArcmin;
        // #1565: in memory only, so a daemon restart (the mount may have moved) forgets it. Guarded by _gate.
        private PolarAlignLastResultDto? _lastResult;
        private int _liveIterations;
        // Every live frame of the run, failed ones included — the frame-id counter across the stages.
        private int _liveFrames;
        private DateTimeOffset _startedAt;
        private bool _captureRequested;
        private bool _waitingForCapture;
        private PolarAlignLastFrameDto? _lastFrame;

        // The run's measurement (PolarAlignStages): align until Done, verify from then on.
        private string? _stage;
        // #2082 — the camera this run measures with (PolarAlignCameras), and whether a point of its measurement stayed
        // scattered after its retake. Guarded by _gate.
        private string? _camera;
        private bool _measurementNoisy;
        private int _checkSolvesDone;
        private PolarAlignCheckResultDto? _checkResult;
        // Written by the run task only: whether this run changed tracking (then the exit restores it).
        private bool _trackingTouched;
        // The mount's tracking-write count right after this run's own last write; the exit hands tracking
        // back only while the count still equals it (no other caller wrote since, even the same value).
        private long _ownTrackingWrites;
        private readonly IPolarAlignMainCameraSolver? _mainCamera;

        // §45.4 — the guide camera's frame size as the daemon reported it at this run's start; null
        // when it could not (auto binning then stays at 1×1). Written by the run task only.
        private (int Width, int Height)? _runFrameSize;

        // Run-generation token: Stop abandons a run task that won't unwind within the grace period
        // (a hung guider RPC), and a new Start may then launch a fresh run while the zombie is still
        // draining. Every state write / WS publish from a run checks its generation first, so a
        // superseded run's late effects are no-ops (its unique work dir keeps the files apart too).
        private int _generation;

        /// <summary>True while the routine runs, and while a run's exit still stops the mount (#2048): a failed run is
        /// <c>failed</c> at once but sends its stop commands and its tracking write for up to 20 s more. A sequence start
        /// or Emergency Stop then ends it and waits for that exit, so a resent AbortSlew or the tracking-off write never
        /// lands on the slew or the tracking that comes after it.</summary>
        public bool IsActive {
            get {
                lock (_gate) {
                    return _active || _exitsInFlight > 0;
                }
            }
        }

        // Run exits stopping the mount right now (ExitMountOnceAsync; a failure's exit counts from the moment it clears
        // _active, in FailRoutineAsync). Guarded by _gate.
        private int _exitsInFlight;

        private bool IsCurrent(int gen) {
            lock (_gate) {
                return _generation == gen;
            }
        }

        // Start-sequence counter, bumped ONLY by StartAsync (unlike _generation, which Stop also
        // bumps). The exit's fence (#2048): a run stops the mount and sets tracking unless a NEWER RUN
        // has started — a clean Stop still gets its exit (its generation is already stale by design),
        // but a zombie unblocking after a successor Start must not cut the successor's moves short or
        // stomp its tracking (§45.8 depends on tracking staying off mid-adjust).
        private int _startSeq;

        private bool NoNewerRunStarted(int startSeq) {
            lock (_gate) {
                return _startSeq == startSeq;
            }
        }

        private CancellationTokenSource? _runCts;
        private Task? _runTask;

        private readonly IPolarAlignmentLog? _log;
        // #2071 — no start while the mount's clock is not verified.
        private readonly IMountClockGate? _mountClock;
        // This routine's hold on the Guide Camera (ADR 0016); null when it holds none. Guarded by _gate.
        private GuideCameraCustody.Claim? _claim;
        // L.2 — the plate-solve position check a start from here runs on its first point when the mount's position is
        // unverified; null where none is wired (then such a start is refused as from Home).
        private readonly Func<IPoseSolveCheckService?>? _poseCheck;
        private readonly GuideScopeCap? _cap; // #2438 — a solve with the guide camera says that its cap is off
        // Where the current (or last) run started (PolarAlignStartModes); null before the first run. Guarded by _gate.
        private string? _startMode;

        internal PolarAlignService(
                IGuideCapture guider,
                ILogger<PolarAlignService> logger,
                IPolarAlignFrameSolver solver,
                ITelescopeMediator mount,
                IMountMotionControl motion,
                IProfileStore profileStore,
                IWsBroadcaster? ws = null,
                IPolarAlignmentLog? log = null,
                IPolarAlignFrameFetcher? frameFetcher = null,
                IPolarAlignMainCameraSolver? mainCamera = null,
                IPolarAlignerSource? aligner = null,
                IMountClockGate? mountClock = null,
                Func<IPoseSolveCheckService?>? poseCheck = null,
                GuideScopeCap? cap = null) {
            _cap = cap;
            _guider = guider;
            _poseCheck = poseCheck;
            _mountClock = mountClock;
            _alignerSource = aligner;
            _mainCamera = mainCamera;
            _logger = logger;
            _solver = solver;
            _mount = mount;
            _motionControl = motion;
            _profileStore = profileStore;
            _ws = ws;
            _log = log;
            _ownsFetcher = frameFetcher is null; // the DI-provided fetcher is container-owned
            _frameFetcher = frameFetcher ?? new HttpPolarAlignFrameFetcher();
        }

        public Task<PolarAlignStateDto> GetStatusAsync(CancellationToken ct) {
            LoadLastPrecisionOnce();
            var assistant = ReadAssistantRecord();
            lock (_gate) {
                var sigma = ReadoutSigmaLocked();
                var live = _state is "adjusting" or "paused";
                // A run that ended on a readout something besides the knobs has spoiled has no number to give; the caution
                // stays and says why.
                var (altError, azError) = _mountShifted && !live ? (null, null) : (_altErrorArcmin, _azErrorArcmin);
                var total = altError is double alt && azError is double az
                    ? (double?)Math.Sqrt(alt * alt + az * az)
                    : null;
                return Task.FromResult(new PolarAlignStateDto(
                    State: _state,
                    CurrentErrorArcmin: total,
                    AzimuthAdjustmentArcmin: azError,
                    AltitudeAdjustmentArcmin: altError,
                    FramesCaptured: _framesCaptured,
                    LastFrameId: _lastFrameId,
                    WaitingForCapture: _waitingForCapture,
                    WaitingForMount: _waitingForMount && _active,
                    LastFrame: _lastFrame,
                    Stage: _stage,
                    CheckSolvesDone: _checkSolvesDone,
                    CheckResult: _checkResult,
                    LastResult: _lastResult,
                    Correction: _aligner,
                    // #2072 — the caution describes a live readout: shown only while one runs, or when it is why the run
                    // ended without a number.
                    ReadoutCaution: live || _mountShifted ? _readoutCaution : null,
                    Camera: _camera,
                    MeasurementNoisy: _measurementNoisy,
                    MeasurementCameraMoves: _measurementCameraMoves,
                    // #2072 — the readout's 1σ, beside each error, at the 0.01′ polar_align.progress gives it: the fit's, with
                    // the live readings' noise in the live loop.
                    CurrentSigmaArcmin: total is null ? null : RoundedSigma(sigma?.TotalSigmaArcmin),
                    AzimuthSigmaArcmin: total is null ? null : RoundedSigma(sigma?.AzSigmaArcmin),
                    AltitudeSigmaArcmin: total is null ? null : RoundedSigma(sigma?.AltSigmaArcmin),
                    TurnSpreadDeg: _turnSpreadDeg,
                    TurnSpreadNote: _turnSpreadNote,
                    LiveSamples: _liveSamples,
                    LiveSigmaArcmin: RoundedSigma(LiveSigmaLocked()),
                    Steady: _steady,
                    Precision: PrecisionDtoLocked(),
                    LastPrecision: _lastPrecision,
                    DriftCheck: DriftCheckLocked(assistant),
                    StartMode: _startMode,
                    CheckSolvesTotal: _checkSolvesTotal));
            }
        }

        // Caller holds _gate. Records the run's final error when it has one (a stop before the first solve has none),
        // rounded as the check's total is, so the two never read 0.99 and 0.9902 for one measurement.
        // A readout that something besides the knobs has spoiled (_mountShifted) is no result.
        private void RecordLastResultLocked() {
            if (!_mountShifted && _altErrorArcmin is double alt && _azErrorArcmin is double az) {
                _lastResult = new PolarAlignLastResultDto(Math.Round(Math.Sqrt(alt * alt + az * az), 2), DateTimeOffset.UtcNow, _measurementCameraMoves);
            }
        }

        /// <summary>Proxies the guider daemon's live-frame JPEG so a client on any network sees the
        /// frames polar align is solving (the daemon may sit on an address only this host reaches).
        /// Null when no guider is connected or the fetch fails — a missing preview is never an error.</summary>
        [SuppressMessage("Design", "CA1031:Do not catch general exception types",
            Justification = "The preview is best-effort; any fetch failure just means no image this time.")]
        public async Task<byte[]?> GetLiveFrameJpegAsync(CancellationToken ct) {
            lock (_gate) {
                if (_active && _camera == PolarAlignCameras.Main) {
                    // #2082 — this run shoots the main camera: the guider's last frame is an older one, not this run's.
                    return null;
                }
            }
            IGuideCaptureLink guiderClient;
            try {
                guiderClient = _guider.ConnectedLink();
            } catch (InvalidOperationException ex) {
                LogLiveFrameUnavailable(ex.Message);
                return null;
            }
            var host = guiderClient.Host;
            if (string.IsNullOrEmpty(host)) {
                LogLiveFrameUnavailable("guider connection endpoint unknown");
                return null;
            }
            using var timeout = CancellationTokenSource.CreateLinkedTokenSource(ct);
            timeout.CancelAfter(TimeSpan.FromSeconds(5));
            try {
                return await _frameFetcher.FetchLiveFrameJpegAsync(host, guiderClient.RpcPort, timeout.Token).ConfigureAwait(false);
            } catch (OperationCanceledException) when (ct.IsCancellationRequested) {
                throw;
            } catch (System.Net.Http.HttpRequestException ex) when (ex.StatusCode == System.Net.HttpStatusCode.NotFound) {
                // The guider has no frame yet (a run that has not captured): the normal answer, not a fault
                // worth a stack trace.
                LogLiveFrameUnavailable("the guider has no frame to show yet");
                return null;
            } catch (Exception ex) {
                LogLiveFrameFetchFailed(ex);
                return null;
            }
        }

        /// <summary>Single-frame mode: release the parked adjust loop for one frame. Accepted while
        /// adjusting or paused (a no-op in loop mode, which re-shoots on its own).</summary>
        public Task<OperationAcceptedDto> RequestCaptureAsync(string? idempotencyKey, CancellationToken ct) {
            lock (_gate) {
                if (!_active || _state is not ("adjusting" or "paused")) {
                    throw new InvalidOperationException("polar alignment is not in the adjust phase");
                }
                _captureRequested = true;
            }
            return Task.FromResult(Accepted("polar-align.capture", idempotencyKey));
        }

        /// <summary>The parked refusal's sentence: Polar Align never unparks the mount.</summary>
        internal const string MountParkedMessage = "Mount is parked — unpark it and send it Home first";

        internal const string MountNotConnectedMessage = "mount is not connected";

        internal const string SiteLatitudeMessage =
            "site latitude must be configured (non-zero) before polar alignment — the routine measures against your site's celestial pole";

        /// <summary>The <c>polar-align-not-home</c> refusal's sentence.</summary>
        internal const string NotHomeMessage =
            "The mount is not at Home — Polar Align starts from Home (tube at the pole, counterweights down): send the mount Home first, then start again";

        /// <summary>
        /// The checks of a start, before the camera is taken or anything moves, each with its own refusal: the mount
        /// connected and not parked, a site latitude (the routine measures against the site's celestial pole), the mount's
        /// clock verified (<see cref="IMountClockGate"/>), the mount's position trusted (the mount layer's own refusal,
        /// which the run's motor commands would meet anyway), and a guider that neither guides nor calibrates.
        /// </summary>
        /// <param name="fromHere">A start from here: an unverified position is not refused when the plate-solve check is
        /// wired, because the run's first solve checks it before any turn (<see cref="SolveFirstPointFromHereAsync"/>).</param>
        private async Task ThrowIfStartRefusedAsync(CancellationToken ct, bool fromHere = false) {
            var info = _mount.GetInfo();
            if (info is not { Connected: true }) {
                throw new InvalidOperationException(MountNotConnectedMessage);
            }
            if (info.AtPark) {
                throw new RefusalException(RefusalCatalog.PolarAlignMountParked, MountParkedMessage);
            }
            var latitude = _profileStore.GetSiteSettings().LatitudeDeg;
            if (!(double.IsFinite(latitude) && Math.Abs(latitude) > 0 && Math.Abs(latitude) <= 90)) {
                throw new InvalidOperationException(SiteLatitudeMessage);
            }
            if (_mountClock?.MountClockMotionRefusal() is { } clockRefusal) {
                throw new RefusalException(RefusalCatalog.MountClockNotVerified, clockRefusal);
            }
            if (await _motionControl.PositionUnverifiedReasonAsync(ct).ConfigureAwait(false) is { } reason
                    && !(fromHere && reason != MountPoseTrust.NotReadYet && _poseCheck?.Invoke() is not null)) {
                throw TelescopeService.PositionUnverifiedRefusal(reason, info.CanFindHome, _motionControl.HomeIsSensorSearch);
            }
            ThrowIfGuiderBusy();
        }

        /// <summary>A start needs the mount at Home, and nothing else about its pose: a mount that can find Home by itself
        /// (<c>CanFindHome</c>) and does not report <c>AtHome</c> is refused with <c>polar-align-not-home</c>. A mount that
        /// cannot find Home is not refused: its user sets it to its home position. Returns the status it went by.</summary>
        private TelescopeInfo ThrowIfNotAtHome() {
            var info = _mount.GetInfo();
            if (info.CanFindHome && !info.AtHome) {
                LogStartNotAtHome();
                throw new RefusalException(RefusalCatalog.PolarAlignNotHome, NotHomeMessage);
            }
            return info;
        }

        /// <summary>
        /// Begin a run, from the mount's Home position: the three-point measurement and its live adjust loop. The start's
        /// checks first (<see cref="ThrowIfStartRefusedAsync"/>, <see cref="ThrowIfNotAtHome"/>, the main camera's solver
        /// when the profile measures with it), then the guide-camera PA-session lease, then the run on a background task.
        /// Idempotent — Start on an already-running routine is a no-op accept. A mount clock
        /// push in flight is waited for first, as a GoTo waits. Throws <see cref="InvalidOperationException"/> on a refused
        /// start (409 by the endpoint; a <see cref="RefusalException"/> carries its cause). The lease is taken through the
        /// custody module before the guider's capture idles and its loop stops; when either fails, the lease is given back.
        /// </summary>
        public Task<OperationAcceptedDto> StartAsync(string? idempotencyKey, CancellationToken ct) =>
            StartRunAsync(precisionCount: null, mode: null, idempotencyKey, ct);

        /// <inheritdoc />
        public Task<OperationAcceptedDto> StartFromAsync(string? mode, string? idempotencyKey, CancellationToken ct) {
            ThrowIfUnknownMode(mode);
            return StartRunAsync(precisionCount: null, mode, idempotencyKey, ct);
        }

        private static void ThrowIfUnknownMode(string? mode) {
            if (mode is not null && !PolarAlignStartModes.IsValid(mode)) {
                throw new ArgumentException("mode must be \"home\" or \"here\"", nameof(mode));
            }
        }

        /// <summary>A run of either kind: the align run (<paramref name="precisionCount"/> null) or a repeat test of that many
        /// verify measurements (<see cref="StartPrecisionAsync"/>). The same checks, hold and camera for both.</summary>
        /// <param name="mode">Where the run starts (<see cref="PolarAlignStartModes"/>); null = the profile's last choice. A
        /// named mode becomes the profile's choice once the run is launched.</param>
        private async Task<OperationAcceptedDto> StartRunAsync(int? precisionCount, string? mode, string? idempotencyKey, CancellationToken ct) {
            var precision = precisionCount is int;
            var acceptedAs = precision ? "polar-align.precision" : "polar-align.start";
            // The run's one reading of the mount's stop count, taken at the call like a REST GoTo's: a Stop Mount,
            // Emergency Stop, park or Find Home from here on ends the run before it moves (ThrowIfStoppedFromOutside).
            var abortEpochAtCall = _motionControl.AbortEpoch;
            var ownAbortsAtCall = Interlocked.Read(ref _ownAborts);
            // An end request from here on (a Stop while this Start waits for the lock or takes the camera) means no run
            // is launched. Read at the call, before that end.
            long endRequestsAtCall;
            lock (_gate) {
                endRequestsAtCall = _endRequests;
            }
            // Like a GoTo, a Start just after the app connects waits (up to about 10 s) for the mount clock push in
            // flight; the gate is read again in the start's checks. Before the lock: a Stop must not wait behind it.
            if (_mountClock is { } clockGate) {
                await clockGate.MountClockRefusalAfterPushAsync(ct).ConfigureAwait(false);
            }
            await _opLock.WaitAsync(ct).ConfigureAwait(false);
            IDisposable? startHold = null;
            try {
                lock (_gate) {
                    if (_active) {
                        // A retry of the same start is a no-op accept.
                        return Accepted(acceptedAs, idempotencyKey);
                    }
                }
                // Drain any prior run FIRST (a self-terminated failure flips _active synchronously,
                // but its task is still publishing the error event, releasing the lease, and
                // restoring tracking). Acquiring the new lease before that release lands would race
                // the two set_pa_session calls on the wire — the old release could drop the lease
                // the new routine believes it holds. Awaiting here (under _opLock, like Stop does)
                // guarantees release-then-acquire ordering; a wedged zombie still gets abandoned
                // after the grace and is fenced by the generation bump below.
                var (priorCts, priorRun) = (_runCts, _runTask);
                _runCts = null;
                _runTask = null;
                RunEnd? priorEnd;
                lock (_gate) {
                    priorEnd = _liveRun?.End;
                    _liveRun = null; // that run ended by itself (failed or checked): its exit stopped the mount
                }
                if (priorRun is not null) {
                    await AwaitRunUnwindAsync(priorRun, priorEnd).ConfigureAwait(false);
                }
                priorEnd?.ReleaseHold(); // a run that never unwound gives the mount's motion owner back here
                priorCts?.Dispose();
                var guiderClient = _guider.ConnectedLink();
                var startMode = mode ?? PolarAlignSettingsClamp.Apply(_profileStore.GetPolarAlignSettings()).StartMode;
                var fromHere = startMode == PolarAlignStartModes.Here;
                await ThrowIfStartRefusedAsync(ct, fromHere).ConfigureAwait(false);
                // The mount's motion owner for the whole run, the adjust loop included: a GoTo, Center, Park or Home is
                // refused from here until the run's exit has stopped the mount (the run lends it to its own Find Home,
                // GoHomeAsync). Taken before Home is checked, so nothing of the daemon's moves the mount off Home after
                // the check. Given back (the catch below) when the start fails before the run takes it over.
                startHold = AcquireMountForRun();
                var judged = fromHere ? null : ThrowIfNotAtHome();
                var site = _profileStore.GetSiteSettings();
                var seenAtHome = judged is { CanFindHome: true } ? StatusPointing(judged, site) : null;
                var settings = PolarAlignSettingsClamp.Apply(_profileStore.GetPolarAlignSettings()) with { StartMode = startMode };
                var asked = settings;
                double spreadDeg;
                string? spreadNote;
                if (fromHere) {
                    // From here: the whole planned turn checked from where the mount points (PolarAlignService.FromHere.cs),
                    // every measurement of the run from this one start; the plan sets the way and the spread.
                    var plan = await PlanFromHereNowAsync(settings, site, precisionCount ?? 2, ct).ConfigureAwait(false);
                    (spreadDeg, spreadNote) = (plan.SpreadDeg, plan.Note);
                    settings = settings with { TurnSpreadDeg = spreadDeg, EastDirection = plan.East };
                } else {
                    // The run's spread, cut so the counterweight stays at or under level (PolarAlignService.Spread.cs). On a
                    // mount that cannot find Home all of the run's measurements turn from one start, and their tracking adds up.
                    var findsHome = _mount.GetInfo().CanFindHome;
                    (spreadDeg, spreadNote) = SafeTurnSpread(settings, findsHome ? 1 : precisionCount ?? 2);
                    settings = settings with { TurnSpreadDeg = spreadDeg };
                }
                if (spreadNote is not null) {
                    LogSpreadCut(settings.TurnSpreadDeg, spreadNote);
                }
                // The stored repeat test before this one, for the before/after comparison.
                var previousPrecision = precision ? await ReadLastPrecisionAsync(ct).ConfigureAwait(false) : null;
                var mainCamera = _mainCamera;
                var camera = settings.Camera;
                if (camera == PolarAlignCameras.Main) {
                    // Before the mount moves: a camera that is off would otherwise turn the mount and then
                    // fail the seed as a sky problem.
                    var mainUnavailable = mainCamera is null
                        ? "a main-camera measurement needs the main camera's plate solver, which this daemon has not wired up — measure with the guide camera instead"
                        : await mainCamera.UnavailableReasonAsync(ct).ConfigureAwait(false);
                    if (mainUnavailable is not null) {
                        throw new InvalidOperationException(mainUnavailable);
                    }
                }
                // ADR 0016: the custody module refuses while the Guider is busy, stops guide focus or the live
                // view if one holds the camera, and takes the guider's lease (a new loop cannot start under it).
                // Guiding taking the camera ends the run like a Stop, but hands back the run's tracking.
                var claim = await _guider.TakeCameraAsync(CameraUse.PolarAlign,
                    by => EndRoutineAsync(outcome: "aborted", null, CancellationToken.None,
                        endRequest: by == CameraUse.Guiding ? HandedToGuiding : null), ct).ConfigureAwait(false);
                try {
                    await WaitForAbandonedCaptureAsync(guiderClient, ct).ConfigureAwait(false);
                    // #1749: the guider refuses a single frame while it loops.
                    if (!await guiderClient.StopLoopForCaptureAsync(LoopStopTimeout, ct).ConfigureAwait(false)) {
                        ct.ThrowIfCancellationRequested();
                        throw new InvalidOperationException("the Guide Camera loop did not stop — stop looping in the Guider, then start Polar Align again");
                    }
                } catch {
                    await claim.ReleaseAsync().ConfigureAwait(false);
                    throw;
                }
                lock (_gate) {
                    _claim = claim;
                }
                int gen = 0;
                int startSeq = 0;
                var runCts = new CancellationTokenSource();
                var runEnd = new RunEnd();
                runEnd.Hold(startHold);
                startHold = null; // the run's now: its exit (or the end that drains it) gives it back
                bool endedWhileStarting;
                lock (_gate) {
                    // Checked with the run's publication in one critical section: an end request either lands first
                    // (seen here, no run) or finds the live run below and stops it.
                    endedWhileStarting = _endRequests != endRequestsAtCall;
                    if (endedWhileStarting) {
                        _claim = null;
                    } else {
                        _liveRun = (runCts, runEnd);
                        _active = true;
                        _state = precision ? "checking" : "seeding";
                        _stage = precision ? PolarAlignStages.Verify : PolarAlignStages.Align;
                        _precision = precisionCount is int k ? new PrecisionRun(k, previousPrecision) : null;
                        NoteTurnSpreadLocked(spreadDeg, spreadNote);
                        ClearLiveNoiseLocked();
                        _camera = camera;
                        _startMode = startMode;
                        _measurementNoisy = false;
                        _measurementCameraMoves = false;
                        _checkSolvesDone = 0;
                        _checkSolvesTotal = 3;
                        _checkResult = null;
                        _readoutCaution = null;
                        _mountShifted = false;
                        _fitSigma = null;
                        _framesCaptured = 0;
                        _lastFrameId = null;
                        _altErrorArcmin = null;
                        _azErrorArcmin = null;
                        _liveIterations = 0;
                        _liveFrames = 0;
                        _startedAt = DateTimeOffset.UtcNow;
                        _captureRequested = false;
                        _waitingForCapture = false;
                        _waitingForMount = false;
                        _lastFrame = null;
                        _runFrameSize = null; // read afresh per run — the guide camera may have changed since the last one
                        gen = ++_generation;
                        runEnd.Fence = StopFence; // before the run is published; a fence from here on is this run's too
                        _runFence = (gen, runEnd.Fence);
                        // Re-read at the launch when only Polar Align's own stops moved the count since the call: a Start
                        // pressed right after a failed turn must not inherit the old run's resent AbortSlew, or the
                        // telescope service would refuse the new run's first motor command.
                        var (baselineEpoch, baselineOwn) = AbortBaselineSince(abortEpochAtCall, ownAbortsAtCall);
                        runEnd.MountSession = _motionControl.SessionEpoch; // a change while the run runs leaves the pose unverified
                        _abortWatch = (gen, baselineEpoch, baselineOwn, runEnd);
                        // The last run is over (its exit ran above): a motion mark it left (a takeover, which confirms
                        // no stop; a stop that was never confirmed) is not this run's, which has moved nothing yet, and must
                        // not keep the telescope endpoints refusing Park and GoTo (IsMovingMount) while it only solves.
                        EndMotion();
                        _lastCaptureFault = null; // fresh run — stale capture faults must not color its failures
                        // _abandonedCaptureDebts was cleared above (WaitForAbandonedCaptureAsync): a capture abandoned
                        // by the just-stopped run has delivered its event by now.
                        startSeq = ++_startSeq;
                    }
                }
                if (endedWhileStarting) {
                    runCts.Dispose();
                    runEnd.ReleaseHold();
                    await claim.ReleaseAsync().ConfigureAwait(false);
                    LogStartStoppedBeforeRun();
                    throw new InvalidOperationException("polar alignment was stopped while it was starting — the mount was not moved");
                }
                _runCts = runCts;
                var runToken = runCts.Token;
                LogStarted(camera);
                // `started` goes out BEFORE the run task exists: the run's first stage event is only a directory
                // create away, and a client must fold `started` first.
                await PublishAsync(WsEventCatalog.PolarAlignStarted, new JsonObject {
                    ["state"] = precision ? "checking" : "seeding",
                    ["stage"] = precision ? PolarAlignStages.Verify : PolarAlignStages.Align,
                    ["camera"] = camera,
                    ["mode"] = precision ? "precision" : "align",
                    ["turn_spread_deg"] = spreadDeg,
                    ["turn_spread_note"] = spreadNote,
                    ["start_mode"] = startMode,
                }).ConfigureAwait(false);
                RememberStartMode(mode);
                _runTask = Task.Run(() => RunRoutineAsync(guiderClient, mainCamera, site, seenAtHome, asked, settings, spreadNote, camera, gen, startSeq, runEnd, runToken), CancellationToken.None);
                return Accepted(acceptedAs, idempotencyKey);
            } catch {
                startHold?.Dispose(); // a start that failed before its run took the mount gives it back
                throw;
            } finally {
                _opLock.Release();
            }
        }

        /// <summary>
        /// Stop the routine, at any moment of a run. First, before any lock or wait (#2048): fence the run, send the mount
        /// AbortSlew (when a motor move or the run's own Find Home may run) and MoveAxis 0 on both axes, and cancel the
        /// state machine. Then wait
        /// for it to unwind (its exit sends the stop again, confirms the mount stopped, and turns tracking off), release
        /// the PA-session lease (best-effort — it auto-expires regardless), and report <c>stopped</c> — or
        /// <c>failed</c> with <c>mount_did_not_stop</c> when the stop could not be confirmed. Idempotent; the caller's
        /// token never cancels it. The mount stops where it is.
        /// </summary>
        public Task<OperationAcceptedDto> StopAsync(string? idempotencyKey, CancellationToken ct) =>
            EndRoutineAsync(outcome: "aborted", idempotencyKey, ct);

        /// <inheritdoc />
        public Task<OperationAcceptedDto> StopForSequenceAsync(CancellationToken ct) =>
            EndRoutineAsync(outcome: EndedBySequence, null, ct);

        // Outcome of a run a sequence start ended: stopped like an abort, but with no measured result stored.
        private const string EndedBySequence = "ended_by_sequence";

        /// <param name="endRequest">What the run's exit is told ended it, when not <paramref name="outcome"/>
        /// (<see cref="HandedToGuiding"/>).</param>
        private async Task<OperationAcceptedDto> EndRoutineAsync(
                string outcome, string? idempotencyKey, CancellationToken ct, string? endRequest = null) {
            // #2048 — the caller's token never cancels an end: a client that gave up (its 5 s timeout, a dropped link)
            // must not leave the mount moving or the routine half-ended.
            _ = ct;
            // The mount first, before _opLock: a Start or an earlier Stop holding the lock must not hold the mount's stop back.
            await StopRunFirstAsync(endRequest ?? outcome).ConfigureAwait(false);
            await _opLock.WaitAsync(CancellationToken.None).ConfigureAwait(false);
            try {
                var (cts, run) = (_runCts, _runTask);
                _runCts = null;
                _runTask = null;
                RunEnd? end;
                // Supersede the run BEFORE cancelling: if it outlives the 15s unwind grace (a
                // guider/mount call that ignores cancellation for a while), its late catch blocks
                // must see a stale generation — otherwise a delayed failure would clobber the
                // terminal "stopped" state with "failed" + a spurious error event. The generation
                // guard protects a deliberate Stop exactly like it protects a successor Start.
                // (StopRunFirstAsync bumped it already; a run a Start launched since is fenced here.)
                lock (_gate) {
                    _generation++;
                    end = _liveRun?.End;
                    _liveRun = null;
                }
                end?.Request(endRequest ?? outcome);
                if (cts is not null) {
                    await cts.CancelAsync().ConfigureAwait(false);
                }
                var unwound = run is null || await AwaitRunUnwindAsync(run, end).ConfigureAwait(false);
                cts?.Dispose();
                if (!unwound && end is { MountStopped: null } && endRequest != TakenOver) {
                    // The run is stuck in a call that ignores cancellation and never reached its exit: confirm the stop here (or
                    // take the exit's answer, when it did so and got stuck after it), and set tracking now as the exit would (it
                    // may never unwind; a mount left tracking runs on toward the pier). #2066 — Guiding's hand-back is done here too: this end fences the run
                    // below, so its exit writes nothing when it unwinds. A takeover that gave up waiting fenced the run's
                    // stops meanwhile (null): the mount is its own, nothing is written.
                    var stopped = await end.ConfirmStopAsync(() => StopMountMotionAsync(outcome, end.Fence)).ConfigureAwait(false);
                    if (stopped is not null) {
                        NotePoseUnverifiedAfterRun(end, stopped);
                    }
                    lock (_gate) {
                        // #2066 — a finding the run's own exit made meanwhile stands: a "not confirmed" is never overwritten.
                        end.MountStopped ??= stopped;
                    }
                    if (stopped is not null && !StopsFenced(end.Fence)) {
                        ApplyExitTracking(end.PriorTracking, handedToGuiding: endRequest == HandedToGuiding, stopped, outcome);
                    }
                }
                if (!unwound && end is not null && !StopsFenced(end.Fence)) {
                    // #2066 — the stuck run may unwind at any later time; its exit would then stop the mount and turn tracking
                    // off in the middle of whatever the mount does by then (a park, a GoTo, the user's imaging). This end
                    // answered for the mount: fence the run's stops.
                    FenceStops();
                    LogAbandonedRunFenced();
                }
                // #2066 (ARA-2) — the run is over: the mount's motion owner goes back (a run that unwound gave it back in its
                // exit already; a stuck one gives it back here, after the stop above).
                end?.ReleaseHold();
                bool mountNotStopped;
                bool alignerNotStopped;
                bool becameStopped;
                bool reportMountNotStopped = false;
                bool reportAlignerNotStopped = false;
                bool wasActive;
                lock (_gate) {
                    // #2066 — read under the lock the run's exit records its finding in (ExitMountOnceAsync): a finding that
                    // lands after this read is told below, as this end marks the run reported, or by the run after the mark.
                    mountNotStopped = end?.MountStopped == false;
                    // #2069 — the run's end could not confirm the Polar Aligner stopped: told like a mount that did not stop.
                    alignerNotStopped = AlignerNotStoppedLocked(end);
                    wasActive = _active;
                    _active = false;
                    if (wasActive && outcome != EndedBySequence) {
                        RecordLastResultLocked();
                    }
                    // The run's own gen-fenced resets are no-ops once the generation moved on above.
                    _waitingForCapture = false;
                    // A terminal "failed" or "checked" is a real outcome a polling client must still
                    // see — a late/stray Stop must not clobber it back to "stopped" (both already
                    // published their event, wrote their row and released the lease).
                    becameStopped = _state is not ("failed" or "checked");
                    if (becameStopped && (mountNotStopped || alignerNotStopped)) {
                        // Never "stopped" for a mount that may still move: the client shows the failure and its sentence.
                        _state = "failed";
                        becameStopped = false;
                        // #2066 — the mount's finding is claimed once (the run may have told it); #2069 — the aligner's
                        // read above is told here, and AlignerNotStoppedUntoldLocked below then leaves it alone.
                        reportMountNotStopped = mountNotStopped && end is not null && ClaimNotStoppedReportLocked(end);
                        reportAlignerNotStopped = alignerNotStopped;
                    } else if (becameStopped) {
                        _state = "stopped";
                    }
                }
                if (wasActive && outcome != EndedBySequence) {
                    // Only a routine this call actually ended gets a session row — a failed routine
                    // already wrote its own, and a repeated Stop must not duplicate.
                    await WriteSessionRowBestEffortAsync(outcome, CancellationToken.None).ConfigureAwait(false);
                }
                await ReleaseLeaseBestEffortAsync().ConfigureAwait(false);
                LogStopped();
                if (reportMountNotStopped) {
                    await PublishErrorAsync(MountDidNotStop,
                        reportAlignerNotStopped ? CutPowerSentence + " " + AlignerCutPowerSentence : CutPowerSentence).ConfigureAwait(false);
                } else if (reportAlignerNotStopped) {
                    await PublishErrorAsync(AlignerDidNotStop, AlignerCutPowerSentence).ConfigureAwait(false);
                } else if (becameStopped) {
                    await PublishStateEventAsync(WsEventCatalog.PolarAlignStopped, "stopped").ConfigureAwait(false);
                }
                bool notStoppedLate = false;
                bool alignerNotStoppedLate;
                lock (_gate) {
                    // #2066 — marked under the lock the run's exit records its finding in: a "not confirmed" that landed after
                    // the read above is told here, one after this mark by the run, never by neither and never twice.
                    // #2069 — the same for the run's aligner end (NoteAlignerEndAsync).
                    if (end is not null) {
                        end.MarkReported();
                        notStoppedLate = ClaimNotStoppedReportLocked(end);
                        if (notStoppedLate && _state == "stopped") {
                            _state = "failed";
                        }
                    }
                    alignerNotStoppedLate = AlignerNotStoppedUntoldLocked(end, alreadyRead: alignerNotStopped);
                }
                if (notStoppedLate) {
                    await PublishErrorAsync(MountDidNotStop, CutPowerSentence).ConfigureAwait(false);
                }
                if (alignerNotStoppedLate) {
                    await PublishErrorAsync(AlignerDidNotStop, AlignerCutPowerSentence).ConfigureAwait(false);
                }
                return Accepted("polar-align.stop", idempotencyKey);
            } finally {
                _opLock.Release();
            }
        }

        public void Dispose() {
            // #2048 — daemon shutdown: a running routine stops the mount and turns tracking off first.
            StopRunForShutdown();
            _runCts?.Cancel();
            _runCts?.Dispose();
            _opLock.Dispose();
            if (_ownsFetcher && _frameFetcher is IDisposable d) {
                d.Dispose(); // only the self-constructed default — a DI-injected fetcher is container-owned
            }
        }

        // ── the routine ──────────────────────────────────────────────────────────────────────

        private const string TrackingOffMessage =
            "the mount is not tracking and would not start — turn tracking on from the mount controls, then start again";

        /// <summary>A §42.3 fault recovery (a mount reconnect) can drop tracking between the routine's
        /// switch-on and a turn (CM4, 2026-11-05: six seconds later). Checked just before a turn, not
        /// during one: the iOptron reports tracking off while it moves.</summary>
        private async Task KeepTrackingOnForTurnAsync(int gen, CancellationToken ct) {
            ThrowIfStoppedFromOutside(gen); // a stop from outside since the Start: no switch-on, no turn
            if (await IsTrackingAsync(ct).ConfigureAwait(false)) {
                return;
            }
            LogTrackingDropped();
            await TurnTrackingOnOrFailAsync(gen, ct).ConfigureAwait(false);
        }

        private async Task TurnTrackingOnOrFailAsync(int gen, CancellationToken ct) {
            if (!await TurnTrackingOnAsync(gen, ct).ConfigureAwait(false)) {
                throw new RoutineFailedException("tracking_off", TrackingOffMessage);
            }
        }

        /// <summary>Set tracking and wait for the mount to report it (a driver can take a moment, and a
        /// state that never flips means the mount refused). True once it reports tracking. A superseded
        /// run (Stop, or a newer Start) writes nothing: the mount is the current run's now.</summary>
        [SuppressMessage("Design", "CA1031:Do not catch general exception types",
            Justification = "A mount fault while enabling tracking becomes the routine's tracking_off failure.")]
        private async Task<bool> TurnTrackingOnAsync(int gen, CancellationToken ct) {
            // Outside the try: the catch below would otherwise log this as a mount failure.
            if (!TryMarkTrackingTouched(gen)) {
                throw new OperationCanceledException("the run was superseded before it turned tracking on");
            }
            // #2066 — Stop Mount or Emergency Stop (its first step) landed before this switch-on: tracking stays as the stop left it.
            ThrowIfStoppedFromOutside(gen);
            try {
                bool accepted;
                try {
                    accepted = _mount.SetTrackingEnabled(true);
                } finally {
                    _ownTrackingWrites = _mount.TrackingWriteCount; // a refused or thrown write is still ours
                }
                if (!accepted) {
                    return false;
                }
            } catch (Exception ex) {
                LogTrackingEnableFailed(ex);
                return false;
            }
            var since = Clock.GetTimestamp();
            while (!await IsTrackingAsync(ct).ConfigureAwait(false)) {
                if (Clock.GetElapsedTime(since) >= TrackingConfirmTimeout) {
                    return false;
                }
                await Task.Delay(TrackingConfirmPoll, Clock, ct).ConfigureAwait(false);
            }
            return true;
        }


        /// <summary>A fatal routine failure with a machine-readable reason for the WS error event
        /// (<c>seed_solve_failed</c>, <c>slew_failed</c>, …). Anything else that escapes the run
        /// task is reported as reason <c>internal_error</c>.</summary>
        [SuppressMessage("Design", "CA1032:Implement standard exception constructors",
            Justification = "Private, never serialized or thrown without a reason code; the standard ctors would allow constructing it without one.")]
        private sealed class RoutineFailedException(string reason, string message, bool mountTakenOver = false, string? stoppedBy = null,
                bool mountNotStopped = false, string? cause = null) : Exception(message) {
            public string Reason { get; } = reason;
            /// <summary>#2066 — the stop that ended the run handed the mount to its sender (Emergency Stop, a park, a Find
            /// Home): the exit leaves the mount to it.</summary>
            public bool MountTakenOver { get; } = mountTakenOver;
            /// <summary>#2107 — for <see cref="SlewAbortedExternally"/>: the reason the stop from outside was counted with
            /// (<see cref="MountStopReasons"/>), sent as the error event's <c>stopped_by</c>; null when not known.</summary>
            public string? StoppedBy { get; } = stoppedBy;
            /// <summary>#2067 — the mount was not seen still after a turn. When the exit cannot confirm its own stop either,
            /// the run is reported as <see cref="MountDidNotStop"/> (<see cref="FailRoutineAsync"/>).</summary>
            public bool MountNotStopped { get; } = mountNotStopped;
            /// <summary>#2067 — which of the causes of <see cref="Reason"/> it was (<see cref="CauseKeptTurning"/>, …), sent as the
            /// error event's <c>cause</c>; null when the reason has no token for it.</summary>
            public string? Cause { get; } = cause;
        }

        /// <param name="settings">What the run turns by: <paramref name="asked"/>, the profile's, with the start's planned
        /// spread and way (<paramref name="spreadNote"/> says a cut).</param>
        [SuppressMessage("Design", "CA1031:Do not catch general exception types",
            Justification = "The run task is the routine's top-level boundary: any escaped exception must land in the 'failed' state + WS error event, never fault an unobserved background task.")]
        private async Task RunRoutineAsync(
                IGuideCaptureLink guiderClient, IPolarAlignMainCameraSolver? mainCamera, SiteSettingsDto site, Pointing? seenAtHome,
                PolarAlignSettingsDto asked, PolarAlignSettingsDto settings, string? spreadNote,
                string camera, int gen, int startSeq, RunEnd end, CancellationToken ct) {
            // Per-run unique dir: an abandoned (zombie) run and its successor must never share
            // files — this run's cleanup deletes only its own directory.
            var workDir = Path.Combine(Path.GetTempPath(), "ara-polar-align", Guid.NewGuid().ToString("N"));
            // The user's tracking setting, handed back on every exit path once this run has touched it.
            bool? priorTracking = null;
            lock (_gate) {
                _trackingTouched = false;
            }
            BeginTurnJudging();
            var alignerRun = BeginAlignerRun(site.LatitudeDeg);
            // #2069 — the Polar Aligner's end stop, once: started beside the mount's stop (its up to 3 s of polling never
            // holds the mount's stop back) at Done, or before a failure is reported, else in the finally.
            Task<bool>? alignerEnd = null;
            Task<bool> EndAlignerOnceAsync() => alignerEnd ??= EndAlignerRunAsync(alignerRun);
            var alignerEndReported = false;
            // #2048 — the exit every path takes: stop the mount and confirm it, then tracking off. Before a failure or the
            // verdict is reported (the mount is safe by the time the client hears of the end), else in the finally. Done
            // takes it too, before the run moves the mount again (StopMountOrFailAsync), and then owes it once more.
            var exited = false;
            bool? exitStopped = null;
            var tellNotStopped = false;
            var exitGoesOn = false;
            async Task<bool?> ExitMountOnceAsync(string why, bool handedToGuiding = false, bool takenOver = false) {
                if (exited) {
                    return exitStopped;
                }
                exited = true;
                if (!NoNewerRunStarted(startSeq)) {
                    // A newer run owns the mount (and has its own exit): a stop from here would cut its moves short.
                    LogExitLeftToSuccessor();
                    return null;
                }
                if (takenOver || end.Requested == TakenOver || StopsFenced(end.Fence)) {
                    // #2066 — Emergency Stop, the safety park, a park or a Find Home owns the mount now: it stops and checks
                    // the mount itself (Emergency Stop's second pass), or moves it on purpose. A stop round from here would
                    // abort the park, and the confirmation (up to 20 s) would hold Emergency Stop's rung past its bound. A
                    // fenced run (a takeover gave up waiting for it, or an end abandoned it) is in the same place.
                    LogExitLeftToTakeover(why);
                    return null;
                }
                lock (_gate) {
                    _exitsInFlight++;
                }
                try {
                    // Done's check is a step of the run: once a Stop comes it makes way for the one that ends the run.
                    exitStopped = exitGoesOn
                        ? await StopMountMotionAsync(why, end.Fence, handedOn: () => !IsCurrent(gen)).ConfigureAwait(false)
                        : await end.ConfirmStopAsync(() => StopMountMotionAsync(why, end.Fence)).ConfigureAwait(false);
                    if (exitStopped is null && exitGoesOn && !StopsFenced(end.Fence)) {
                        (exited, exitGoesOn) = (false, false);
                        return null;
                    }
                    if (exitStopped is null) {
                        // Fenced while it stopped the mount: the mount is a takeover's now, no tracking write.
                        LogExitLeftToTakeover(why);
                        return null;
                    }
                    // #2066 — an unconfirmed stop (or a mount that reconnected while the run ran) leaves the pose unverified.
                    // Not at Done's confirmed stop: the run goes on to its own Find Home, which the flag would refuse; its
                    // final exit flags a reconnect.
                    if (!(exitGoesOn && exitStopped == true)) {
                        NotePoseUnverifiedAfterRun(end, exitStopped);
                    }
                    lock (_gate) {
                        // #2066 — recorded under the lock the stop path reads it and marks the run reported in
                        // (EndRoutineAsync): once the stop path has told the client the run ended, the finding is this run's
                        // to tell; before, the stop path tells it. Never by neither, never twice.
                        end.MountStopped = exitStopped;
                        tellNotStopped = end.Reported && ClaimNotStoppedReportLocked(end);
                        if (tellNotStopped && _state == "stopped" && _startSeq == startSeq) {
                            _state = "failed"; // never "stopped" for a mount that may still move (no newer run owns the state)
                        }
                    }
                    // Read again after the stop: Guiding taking the camera meanwhile still gets its hand-back.
                    ApplyExitTracking(priorTracking, handedToGuiding: handedToGuiding || end.Requested == HandedToGuiding, exitStopped, why);
                } finally {
                    lock (_gate) {
                        _exitsInFlight--;
                    }
                }
                if (tellNotStopped) {
                    // The stop path already told the client this run ended: the finding is this run's to report.
                    await PublishErrorAsync(MountDidNotStop, CutPowerSentence).ConfigureAwait(false);
                }
                return exitStopped;
            }
            // The mount stopped and confirmed, by the exit's own stop, before the run takes its next step: a stop that is
            // not confirmed fails the run. With <paramref name="runGoesOn"/> (Done) the run moves the mount again
            // afterwards, so it owes its exit once more, and the stop path a new finding.
            async Task StopMountOrFailAsync(string why, bool runGoesOn) {
                exitGoesOn = runGoesOn;
                switch (await ExitMountOnceAsync(why).ConfigureAwait(false)) {
                    case false:
                        throw new RoutineFailedException(MountDidNotStop, CutPowerSentence);
                    case null:
                        throw new OperationCanceledException("the mount is no longer this run's to stop");
                }
                if (runGoesOn) {
                    exitGoesOn = false;
                    exited = false;
                    exitStopped = null;
                    end.MountStopped = null;
                }
            }
            try {
                Directory.CreateDirectory(workDir);

                // #1665 — never capture with another profile's Guide Camera.
                if (_guider.OutOfStepReason is { } outOfStep) {
                    throw new RoutineFailedException("guider_out_of_step", outOfStep);
                }

                // Polar Align never unparks (NINA refuses a parked mount too). StartAsync refused one; a park
                // that landed since then fails the run before anything moves.
                var mountInfo = _mount.GetInfo();
                if (mountInfo.AtPark) {
                    throw new RoutineFailedException("mount_parked", MountParkedMessage);
                }
                priorTracking = mountInfo.TrackingEnabled;
                end.PriorTracking = priorTracking;
                // One PA-session lease renewer for the whole run: the stages share its clock, so a
                // hand-off never renews twice back to back.
                Func<Task> renew = () => RenewLeaseAsync(ct);

                ThrowIfStoppedFromOutside(gen); // a stop from outside since the Start
                await WaitBeforeRunAsync(seenAtHome, site, settings, gen, ct).ConfigureAwait(false);
                // StartAsync refused a main-camera start without the main camera's solver.
                var main = camera == PolarAlignCameras.Main
                    ? mainCamera ?? throw new InvalidOperationException("a main-camera measurement started without a main-camera solver")
                    : null;
                bool repeatTest;
                lock (_gate) {
                    repeatTest = _precision is not null;
                }
                if (repeatTest) {
                    // The repeat test: the verify measurement again and again from Home, nothing adjusted between them.
                    var precisionResult = await RunPrecisionStagesAsync(guiderClient, main, workDir, site, settings, renew, end, gen, ct).ConfigureAwait(false);
                    await StopMountOrFailAsync("checked", runGoesOn: false).ConfigureAwait(false);
                    await FinishPrecisionAsync(gen, precisionResult).ConfigureAwait(false);
                    return;
                }
                // The align measurement from the mount's Home position, and its live loop until Done (a Stop cancels the run).
                var plan = new RunPlan(asked, settings, spreadNote, site, Aligns: 1);
                while (true) {
                    NoteRunPlan(gen, end, plan);
                    await RunAlignStageAsync(guiderClient, main, site, plan.Turning, workDir, renew, end, gen, ct).ConfigureAwait(false);
                    if (await BeginMeasureAgainAsync(plan, end, gen).ConfigureAwait(false) is not { } next) {
                        break;
                    }
                    // Measure again: as at Done, the mount and the Polar Aligner are stopped and confirmed before the mount
                    // moves, back to where the run began and through the measurement once more.
                    var alignerHeld = HoldAlignerForMeasurementAsync(alignerRun, gen);
                    await StopMountOrFailAsync("measure again", runGoesOn: true).ConfigureAwait(false);
                    if (!await alignerHeld.ConfigureAwait(false)) {
                        throw new RoutineFailedException(AlignerDidNotStop, AlignerCutPowerSentence);
                    }
                    await ReturnToRunStartAsync(guiderClient, main, workDir, site, plan.Turning, renew, end, gen, ct).ConfigureAwait(false);
                    plan = next;
                }
                settings = plan.Turning;
                // Done: the adjust readout is recorded, then the mount and the Polar Aligner (#2069) are stopped and
                // confirmed before the mount moves again.
                var done = await BeginVerifyAsync(settings, gen).ConfigureAwait(false);
                var alignerStopping = EndAlignerOnceAsync();
                await StopMountOrFailAsync("done", runGoesOn: true).ConfigureAwait(false);
                if (!await alignerStopping.ConfigureAwait(false)) {
                    throw new RoutineFailedException(AlignerDidNotStop, AlignerCutPowerSentence);
                }
                // Home, the verify measurement, Home again. The verdict is a finished run: the mount is stopped and
                // confirmed before the client hears that the run is over.
                var verdict = await VerifyAfterDoneAsync(guiderClient, main, workDir, site, settings, done, renew, end, gen, ct).ConfigureAwait(false);
                await StopMountOrFailAsync("checked", runGoesOn: false).ConfigureAwait(false);
                await FinishCheckedAsync(gen, verdict).ConfigureAwait(false);
            } catch (OperationCanceledException) when (ct.IsCancellationRequested || !IsCurrent(gen)) {
                // Stop — the stopping path owns the state + events. Any other cancellation (a solver or
                // HTTP timeout surfacing as TaskCanceledException) is a failure like any other below: left
                // here it would end the run silently with the state still "adjusting" and the lease held.
            } catch (OpenAstroAra.PlateSolving.PlateSolverConfigurationException ex) when (IsCurrent(gen)) {
                // Solver setup problems (guide optics unset, ASTAP path wrong) are user-fixable —
                // surface the solver's own actionable message, not internal_error.
                alignerEndReported = true;
                await FailRoutineAsync("solver_configuration", ex, gen, end, () => ExitMountOnceAsync("failed"), EndAlignerOnceAsync()).ConfigureAwait(false);
            } catch (RoutineFailedException ex) when (IsCurrent(gen)) {
                alignerEndReported = true;
                await FailRoutineAsync(ex.Reason, ex, gen, end, () => ExitMountOnceAsync("failed", takenOver: ex.MountTakenOver),
                    EndAlignerOnceAsync(), stoppedBy: ex.StoppedBy).ConfigureAwait(false);
            } catch (Exception ex) when (IsCurrent(gen)) {
                alignerEndReported = true;
                await FailRoutineAsync("internal_error", ex, gen, end, () => ExitMountOnceAsync("failed"), EndAlignerOnceAsync()).ConfigureAwait(false);
            } catch (Exception ex) {
                // A superseded (zombie) run: its failure must not touch state, events, the lease, or
                // the session log the successor run now owns — log and drain quietly.
                LogRoutineFailed("superseded", ex);
            } finally {
                // #2069 — the Polar Aligner's verified stop starts first and runs beside the mount's exit, so its up to 3 s
                // of polling never holds the mount's stop back; the run ends once both are done.
                var alignerEnded = EndAlignerOnceAsync();
                try {
                    // Every exit stops the mount, a clean Stop included (it bumps the generation but not the start
                    // sequence); only a run that a NEWER RUN superseded leaves the mount to that run. Tracking goes off
                    // (ApplyExitTracking).
                    if (!exited) {
                        await ExitMountOnceAsync(end.Requested ?? "ended", handedToGuiding: end.Requested == HandedToGuiding).ConfigureAwait(false);
                    }
                    // #2066 (ARA-2) — the exit has stopped the mount (or left it to a takeover): the motion owner goes back,
                    // not held while the Polar Aligner's end stop finishes.
                    end.ReleaseHold();
                    await NoteAlignerEndAsync(end, await alignerEnded.ConfigureAwait(false), alignerEndReported || !NoNewerRunStarted(startSeq))
                        .ConfigureAwait(false);
                } finally {
                    // #2069 — whatever the exit or the aligner's end threw, the motion owner goes back (once) and the run's
                    // frames are not left behind.
                    end.ReleaseHold();
                    TryDeleteWorkDir(workDir);
                }
            }
        }

        /// <summary>Record that the CURRENT run is about to write tracking; false for a superseded
        /// run (a Stop or a newer Start bumped the generation), whose late write would land on a mount
        /// the successor now owns — and whose flag would make the successor hand back tracking it
        /// never touched. Guarded by <c>_gate</c> like every other run-task field.</summary>
        private bool TryMarkTrackingTouched(int gen) {
            lock (_gate) {
                if (_generation != gen) {
                    return false;
                }
                _trackingTouched = true;
                return true;
            }
        }

        /// <summary>§45.4 — the guide camera's frame size from the daemon, or null when it has no
        /// answer (older daemon, refused RPC, dropped connection). Never fails the routine.</summary>
        private async Task<(int Width, int Height)?> ReadGuideFrameSizeAsync(IGuideCaptureLink guiderClient, CancellationToken ct) {
            try {
                var size = await guiderClient.GetCameraFrameSizeAsync(ct).ConfigureAwait(false);
                if (size is null) {
                    LogFrameSizeUnavailable("the RPC returned no size");
                }
                return size;
            } catch (OperationCanceledException) {
                throw;
            } catch (InvalidOperationException ex) {
                // Not connected. A refused RPC never throws: SendMessage turns it into an error
                // response and GetCameraFrameSizeAsync into null (handled above).
                LogFrameSizeUnavailable(ex.Message);
                return null;
            }
        }

        /// <summary>One capture-and-solve of a live loop: the frame id, the hint (the solve before it, or
        /// the pole for a measurement's first frame), the settings read for this frame, and the timing to fill.</summary>
        private delegate Task<PolarAlignSolveOutcome> LiveCapture(
            string frameId, (double RaDeg, double DecDeg)? hint, PolarAlignSettingsDto settings, FrameTiming timing, CancellationToken ct);

        /// <summary>The align measurement's live loop, on the guide camera or the main one: each solve is read as a §45.8
        /// reverse-projection from the seed. Captures and solves until <paramref name="ct"/> is cancelled (Done, or a
        /// Stop). <paramref name="toError"/> turns a good solve (and the middle of its exposure) into the alt/az error, and
        /// <paramref name="shifted"/> says whether that error still counts (<see cref="ReadoutShifted"/>).</summary>
        private async Task SolveLoopAsync(
                LiveCapture capture,
                Func<PolarAlignSolveOutcome, DateTimeOffset, (double AltErr, double AzErr)> toError,
                Func<string, PolarAlignSolveOutcome, DateTimeOffset, (double AltErr, double AzErr), bool> shifted,
                (double RaDeg, double DecDeg)? initialHint, Func<Task> renewLeaseIfDue,
                int gen, CancellationToken ct) {
            // The count runs on from the run's start: frame ids stay unique within a run (failed frames
            // included) and the §45.13 row counts every live frame.
            int iteration;
            lock (_gate) {
                iteration = _liveFrames;
            }
            var consecutiveFailures = 0;
            var hint = initialHint;
            _cameraBusyWaited = TimeSpan.Zero;

            while (!ct.IsCancellationRequested) {
                // #2066 — Stop Mount or Emergency Stop while the user adjusts ends the run too.
                ThrowIfStoppedFromOutside(gen);
                // Re-read every frame: exposure, binning, cadence and loop mode apply mid-run.
                var settings = PolarAlignSettingsClamp.Apply(_profileStore.GetPolarAlignSettings());
                if (settings.LoopMode == PolarAlignLoopModes.SingleFrame) {
                    settings = await WaitForCaptureRequestAsync(gen, renewLeaseIfDue, ct).ConfigureAwait(false);
                } else {
                    lock (_gate) {
                        _captureRequested = false; // loop mode re-shoots anyway
                    }
                }
                var cadence = TimeSpan.FromMilliseconds(settings.LoopCadenceMs);
                var iterationStart = DateTimeOffset.UtcNow;
                await renewLeaseIfDue().ConfigureAwait(false);
                iteration++;
                lock (_gate) {
                    if (_generation == gen) {
                        _liveFrames = iteration;
                    }
                }
                var frameId = "live-" + iteration.ToString(CultureInfo.InvariantCulture);
                var timing = new FrameTiming();
                var s = await capture(frameId, hint, settings, timing, ct).ConfigureAwait(false);
                // #2072 — the readout below assumes a camera fixed in alt/az: every frame, solved or not, ends the run
                // when the mount reads tracking on.
                var tracking = await RequireTrackingOffAsync(frameId, ct).ConfigureAwait(false);
                if (!s.Success) {
                    consecutiveFailures++;
                    ClearSteady(gen);
                    await CompleteFrameAsync(gen, frameId, s, timing, consecutiveFailures).ConfigureAwait(false);
                    // #1871 — no frame can come while the guide camera is gone: paused at once, and on by itself once it is back.
                    var cameraLost = timing.GuideCamera is not null && _guider.CameraLost is not null;
                    if (consecutiveFailures == MaxConsecutiveSolveFailures || (cameraLost && consecutiveFailures < MaxConsecutiveSolveFailures)) {
                        // Park in paused (§45.11: "no solve — check sky") but KEEP retrying at a
                        // slower cadence; the next good solve resumes adjusting automatically.
                        lock (_gate) {
                            if (_generation == gen) {
                                _state = "paused";
                            }
                        }
                        LogLoopPaused(consecutiveFailures);
                        if (IsCurrent(gen)) {
                            await PublishStateEventAsync(WsEventCatalog.PolarAlignPaused, "paused").ConfigureAwait(false);
                        }
                    }
                    if (await WaitOutGuideCameraAsync(timing, gen, ct).ConfigureAwait(false)) {
                        consecutiveFailures = 0;
                        lock (_gate) {
                            _captureRequested |= _generation == gen; // the photo asked for is still owed
                        }
                        continue;
                    }
                    if (settings.LoopMode != PolarAlignLoopModes.SingleFrame) {
                        await Task.Delay(consecutiveFailures >= MaxConsecutiveSolveFailures ? PausedRetryDelay : cadence, ct).ConfigureAwait(false);
                    }
                    continue;
                }
                consecutiveFailures = 0;
                hint = (s.RaDegJnow, s.DecDegJnow);
                // Where the scope pointed while the shutter was open: the sky turns 15″ in each second the solve takes.
                var (altErr, azErr) = toError(s, timing.MidExposure);
                LogLiveReadout(frameId, altErr, azErr, s.RaDegJnow, s.DecDegJnow, tracking);
                var readoutShifted = shifted(frameId, s, timing.MidExposure, (altErr, azErr));
                // The readout averages while the readings agree (single ones jump with seeing); the Polar Aligner acts on each.
                var smoothed = SmoothLiveReading(gen, frameId, altErr, azErr, alone: settings.LoopMode == PolarAlignLoopModes.SingleFrame);
                if (readoutShifted) {
                    ClearSteady(gen);
                }
                SetErrors(gen, smoothed.AltArcmin, smoothed.AzArcmin, "adjusting", frameId);
                lock (_gate) {
                    if (_generation == gen) {
                        _liveIterations = iteration;
                    }
                }
                await CompleteFrameAsync(gen, frameId, s, timing, consecutiveSolveFailures: 0).ConfigureAwait(false);
                await PublishProgressAsync(gen, iteration, smoothed.AltArcmin, smoothed.AzArcmin, solved: true).ConfigureAwait(false);
                // #1971: the motors' turn. The frame after it measures what they did.
                int movesBefore;
                lock (_gate) {
                    movesBefore = _alignerMoves;
                }
                if (readoutShifted) {
                    await HoldAlignerAfterShiftAsync(gen).ConfigureAwait(false);
                } else {
                    await CorrectAsync(gen, altErr, azErr, settings, ct).ConfigureAwait(false);
                }
                bool motorsMoved;
                lock (_gate) {
                    motorsMoved = _alignerMoves != movesBefore;
                }
                if (motorsMoved) {
                    ForgetReadingsBeforeMove(gen);
                }

                var elapsed = DateTimeOffset.UtcNow - iterationStart;
                if (settings.LoopMode != PolarAlignLoopModes.SingleFrame && elapsed < cadence) {
                    await Task.Delay(cadence - elapsed, ct).ConfigureAwait(false);
                }
            }
            ct.ThrowIfCancellationRequested();
        }

        /// <summary>The guider PA-session lease renewer for a run: the custody module renews it, at most once
        /// per its interval.</summary>
        private Task RenewLeaseAsync(CancellationToken ct) {
            GuideCameraCustody.Claim? claim;
            lock (_gate) {
                claim = _claim;
            }
            return claim?.RenewIfDueAsync(ct) ?? Task.CompletedTask;
        }

        /// <summary>#1871 — a guide camera frame failed: when the guider lost its camera, waits until it is back and
        /// returns true (<see cref="GuideCameraLoss.WaitOutAsync"/>). A stop from outside still ends the run. False at
        /// once for a camera that is there, or a frame of the main camera. The live loop waits here as it is, with no
        /// limit: its tracking is off and it plans no turn. <paramref name="stillWaits"/> runs at each look.</summary>
        private async Task<bool> WaitOutGuideCameraAsync(FrameTiming timing, int gen, CancellationToken ct, Action? stillWaits = null) {
            if (timing.GuideCamera is not { } link) {
                return false;
            }
            GuideCameraCustody.Claim? claim;
            lock (_gate) {
                claim = _claim;
            }
            return await GuideCameraLoss.WaitOutAsync(_guider, link, claim, () => {
                ThrowIfStoppedFromOutside(gen);
                stillWaits?.Invoke();
            }, ct).ConfigureAwait(false);
        }

        /// <summary>The <c>polar_align.error</c> reason when a measurement ended because its guide camera stayed away.</summary>
        internal const string GuideCameraLost = "guide_camera_lost";

        /// <summary>#1871 — the longest a measurement waits for its guide camera: the time of the least tracking a turn is
        /// checked for (<see cref="MinTrackingAllowanceDeg"/>, about 8 minutes). Its points belong to one setup of the
        /// mount: after a longer wait somebody has been at the rig, and the sky has turned further from the point before
        /// than the check of the turn allows for.</summary>
        internal static readonly TimeSpan MaxMeasurementCameraWait = TimeSpan.FromSeconds(MinTrackingAllowanceDeg / SiderealDegPerSecond);

        /// <summary>The <c>polar_align.error</c> reason when the mount did not stand where it stood before a measurement
        /// waited for its guide camera, or a run for a mount that had just connected (<see cref="WaitBeforeRunAsync"/>), or did
        /// not say where it points: nothing turned after the wait.</summary>
        internal const string MountMoved = "mount_moved";

        /// <summary>#1871 — how far the mount's own reading of a standing mount may differ after the wait, on each axis: what
        /// a sidereal time read a little late makes of it, and well inside the tracking a turn is checked for
        /// (<see cref="MinTrackingAllowanceDeg"/>).</summary>
        internal const double StandingToleranceDeg = 0.5;

        // How many times this service waited in a measurement (SolveFirstPointFromHereAsync compares it).
        private int _measurementCameraWaits;

        // How long all those waits were together: the mount did not track then (JudgeTurnOrFail). The run task's own.
        private TimeSpan _measurementCameraWaited;

        /// <summary>#1871 — <see cref="WaitOutGuideCameraAsync"/> for a measurement. A measurement tracks, and its turns were
        /// checked for the tracking of its own frames only: tracking goes off for the wait, so the RA axis stands still and
        /// the turns that follow stay inside the checked sweep. It comes on again for the next frame. Past
        /// <see cref="MaxMeasurementCameraWait"/> the run ends (<see cref="GuideCameraLost"/>) and nothing turns. Nor when the
        /// mount's reading says that somebody moved it meanwhile (<see cref="MountMoved"/>).</summary>
        private async Task<bool> WaitOutGuideCameraInMeasurementAsync(FrameTiming timing, int gen, CancellationToken ct) {
            if (timing.GuideCamera is null || _guider.CameraLost is not { } lost) {
                return false;
            }
            try {
                await TurnTrackingOffForLiveLoopAsync(gen, ct).ConfigureAwait(false);
            } catch (RoutineFailedException ex) when (ex.Reason == TrackingNotOff) {
                // The mount would track on through the wait. The run's exit stops it.
                throw MeasurementLostItsCamera(lost);
            }
            Interlocked.Increment(ref _measurementCameraWaits);
            var site = _profileStore.GetSiteSettings();
            var stood = await ReadPointingAsync(site, ct).ConfigureAwait(false);
            LogMeasurementWaitsForCamera(lost, MaxMeasurementCameraWait.TotalMinutes);
            var since = Clock.GetTimestamp();
            await WaitOutGuideCameraAsync(timing, gen, ct, stillWaits: () => {
                if (Clock.GetElapsedTime(since) > MaxMeasurementCameraWait) {
                    throw MeasurementLostItsCamera(_guider.CameraLost ?? lost);
                }
            }).ConfigureAwait(false);
            if (Clock.GetElapsedTime(since) > MaxMeasurementCameraWait) {
                throw MeasurementLostItsCamera(lost);
            }
            // The turns left were checked from where it stood, and a person can have been at the mount.
            var stands = await ReadLivePointingAsync(site, gen, ct, stood).ConfigureAwait(false);
            _measurementCameraWaited += Clock.GetElapsedTime(since);
            if (!StandsWhereItStood(stood, stands, Clock.GetElapsedTime(since).TotalSeconds * SiderealDegPerSecond)) {
                LogMovedInCameraWait(stood?.HaHours, stood?.DecDeg, stood?.Side, stands?.HaHours, stands?.DecDeg, stands?.Side);
                throw new RoutineFailedException(MountMoved,
                    MountMovedMessage);
            }
            await EnsureTrackingOnAsync(gen, ct).ConfigureAwait(false);
            return true;
        }

        /// <summary>Whether a mount that does not track still points where it did: the same pier side, where both readings tell it,
        /// and each axis within <see cref="StandingToleranceDeg"/>. The hour angle counts as it is, not as a distance on the sky:
        /// near the pole a big turn of the RA axis is a small one there. A reading that is missing says nothing, so it is not "yes".
        /// <para>A mount that reports J2000 so near the pole (<see cref="Pointing.OwnHaHours"/>): the two poles are about 0.15°
        /// apart, so the hour angle of date turns with the sky when the mount only calls its numbers J2000, and says nothing at
        /// the pole itself. There it stands too when its own hour angle is unchanged, or went with the sky
        /// (<paramref name="skyTurnDeg"/>, at most <see cref="MinTrackingAllowanceDeg"/>).</para></summary>
        private static bool StandsWhereItStood(Pointing? before, Pointing? now, double skyTurnDeg) {
            if (before is not { } b || now is not { } n || Math.Abs(n.DecDeg - b.DecDeg) > StandingToleranceDeg
                    || (b.Side != n.Side && b.Side != PierSide.pierUnknown && n.Side != PierSide.pierUnknown)) {
                return false;
            }
            static double TurnDeg(double from, double to) => WrapHours(to - from) * 15.0;
            if (Math.Abs(TurnDeg(b.HaHours, n.HaHours)) <= StandingToleranceDeg) {
                return true;
            }
            return b.OwnHaHours is { } ownBefore && n.OwnHaHours is { } ownNow && TurnDeg(ownBefore, ownNow) is var own
                && (Math.Abs(own) <= StandingToleranceDeg || Math.Abs(own - skyTurnDeg) <= StandingToleranceDeg);
        }

        private static RoutineFailedException MeasurementLostItsCamera(string lost) => new(GuideCameraLost,
            GuideCameraLoss.Sentence(lost) + " Polar Align ended its measurement. Start it again once the camera is back.");

        /// <summary>Single-frame mode: park until the client asks for a frame (or switches back to
        /// loop mode), keeping the guider lease alive meanwhile. Returns the settings to shoot with.</summary>
        private async Task<PolarAlignSettingsDto> WaitForCaptureRequestAsync(
                int gen, Func<Task> renewLeaseIfDue, CancellationToken ct) {
            SetWaitingForCapture(gen, true);
            try {
                while (true) {
                    lock (_gate) {
                        if (_captureRequested) {
                            _captureRequested = false;
                            return PolarAlignSettingsClamp.Apply(_profileStore.GetPolarAlignSettings());
                        }
                    }
                    var settings = PolarAlignSettingsClamp.Apply(_profileStore.GetPolarAlignSettings());
                    if (settings.LoopMode != PolarAlignLoopModes.SingleFrame) {
                        return settings;
                    }
                    await renewLeaseIfDue().ConfigureAwait(false);
                    await Task.Delay(CaptureRequestPoll, ct).ConfigureAwait(false);
                }
            } finally {
                SetWaitingForCapture(gen, false);
            }
        }

        private void SetWaitingForCapture(int gen, bool waiting) {
            lock (_gate) {
                if (_generation == gen) {
                    _waitingForCapture = waiting;
                }
            }
        }

        /// <summary>Per-frame timings for the client's frame readout: capture = exposure + the
        /// guider's download + our fetch; solve = the plate solve alone (null when the frame never
        /// reached the solver).</summary>
        private sealed class FrameTiming {
            /// <summary>The guider the frame came through; null for a frame of the main camera.</summary>
            public IGuideCaptureLink? GuideCamera { get; set; }
            public double ExposureSeconds { get; set; }
            /// <summary>The middle of the exposure, set for every frame that solved: what the live readout reads the
            /// solve at.</summary>
            public DateTimeOffset MidExposure { get; set; }
            public TimeSpan Capture { get; set; }
            public TimeSpan? Solve { get; set; }
            /// <summary>Ask CaptureAndSolveAsync to keep the frame when it fails to solve (the seed's last attempt).</summary>
            public bool KeepUnsolvedFrame { get; set; }
            /// <summary>The unsolved frame kept for the focal-length measurement; the caller deletes it.</summary>
            public string? KeptFramePath { get; set; }
        }

        // ── capture + solve plumbing ─────────────────────────────────────────────────────────

        /// <summary>#2082 — a point whose solves scatter more than this about their mean is retaken once; still over it,
        /// the measurement is flagged noisy.</summary>
        internal const double MaxPointScatterArcsec = 3.0;

        /// <summary>One point of a measurement (the align seed's or the verify measurement's): <see cref="PolarAlignSettingsDto.FramesPerPoint"/>
        /// good solves with the mount still, averaged as unit vectors (#2082), with the rms scatter of the solves about their
        /// mean logged in arcseconds. A frame that does not solve is retaken until the point has its solves, up to
        /// <see cref="MaxPointTries"/> frames (2026-12-16: a verify point kept on one solve of three). A set with fewer than
        /// <see cref="MinGoodSolves"/> is retaken once as a whole; still short, the run stops and says why. A first set with
        /// no solve in <c>SeedSolveAttempts</c> frames fails the routine at once (clouds or focus the live loop can't fix
        /// either). A point scattered over <see cref="MaxPointScatterArcsec"/> is retaken once; still over it (or with too
        /// few solves in the retake: the first set stands), the run goes on and its result is flagged noisy
        /// (<see cref="MarkMeasurementNoisy"/>).</summary>
        /// <returns>The point's mean pointing and the mean time of its solves (the three-point fit moves each point to
        /// the last one's time by the Earth's turn since it was taken).</returns>
        private async Task<(PolarAlignSolveOutcome Point, DateTimeOffset At)> SolveSeedFrameAsync(
                LiveCapture capture, string frameId,
                (double RaDeg, double DecDeg)? hint, PolarAlignSettingsDto settings, int gen, CancellationToken ct) {
            var frames = FramesPerPoint(settings);
            var set = await SolvePointSetAsync(capture, frameId, hint, settings, frames, attemptsBefore: 0, gen, ct).ConfigureAwait(false);
            LogPointScatter(frameId, set.Solved, set.Failed, set.Point.RaDegJnow, set.Point.DecDegJnow, set.ScatterArcsec);
            var minGood = MinGoodSolves(frames);
            if (set.Solved < minGood) {
                // Too few solves to trust the point's mean: the whole point once more, the mount still where it was.
                LogPointShort(frameId, set.Solved, set.Solved + set.Failed, minGood);
                var again = await SolvePointSetAsync(capture, frameId, (set.Point.RaDegJnow, set.Point.DecDegJnow), settings, frames,
                    attemptsBefore: set.Attempts, gen, ct, retake: true).ConfigureAwait(false);
                if (again.Solved < minGood) {
                    if (again.CameraFault is { } fault) {
                        throw new RoutineFailedException("capture_rejected",
                            $"the camera gave too few photos of the {frameId} point: {fault}");
                    }
                    var tries = MaxPointTries(frames);
                    throw new RoutineFailedException("seed_solve_failed", string.Create(CultureInfo.InvariantCulture,
                        $"the {frameId} point solved only {Math.Max(set.Solved, again.Solved)} of {tries} frames, twice — too few to trust the measurement. Check for cloud, dew or a star field that is too sparse, then start again"));
                }
                set = again;
                LogPointScatter(frameId, set.Solved, set.Failed, set.Point.RaDegJnow, set.Point.DecDegJnow, set.ScatterArcsec);
            }
            if (set.ScatterArcsec > MaxPointScatterArcsec) {
                LogPointRetake(frameId, set.ScatterArcsec, MaxPointScatterArcsec);
                var retake = await SolvePointSetAsync(capture, frameId, (set.Point.RaDegJnow, set.Point.DecDegJnow), settings, frames,
                    attemptsBefore: set.Attempts, gen, ct, retake: true).ConfigureAwait(false);
                if (retake.Solved < minGood) {
                    // The retake did not solve (a cloud, a busy camera): the first set still stands for the point, flagged noisy.
                    LogPointRetakeUnsolved(frameId, set.ScatterArcsec);
                    MarkMeasurementNoisy(gen);
                    return (set.Point, set.At);
                }
                set = retake;
                LogPointScatter(frameId, set.Solved, set.Failed, set.Point.RaDegJnow, set.Point.DecDegJnow, set.ScatterArcsec);
                if (set.ScatterArcsec > MaxPointScatterArcsec) {
                    LogPointNoisy(frameId, set.ScatterArcsec);
                    MarkMeasurementNoisy(gen);
                }
            }
            return (set.Point, set.At);
        }

        /// <summary>The frames each point of a measurement averages (<c>polar_align.frames_per_point</c>, clamped).</summary>
        private static int FramesPerPoint(PolarAlignSettingsDto settings) =>
            Math.Clamp(settings.FramesPerPoint, PolarAlignSettingsClamp.MinFramesPerPoint, PolarAlignSettingsClamp.MaxFramesPerPoint);

        /// <summary>The most frames one set of a point takes to reach its <paramref name="frames"/> good solves: twice
        /// as many (6 for 3), and never fewer than <c>SeedSolveAttempts</c>.</summary>
        internal static int MaxPointTries(int frames) => Math.Max(SeedSolveAttempts, 2 * frames);

        /// <summary>The fewest good solves a point is accepted on: 2 (1 when the profile asks for one frame).</summary>
        internal static int MinGoodSolves(int frames) => Math.Min(2, Math.Max(1, frames));

        /// <summary>One set of a point's frames (<see cref="SolveSeedFrameAsync"/>). <paramref name="CameraFault"/>: why its last
        /// failed frame did not come, when each failed frame failed in the camera; null when one of them did not solve.</summary>
        private sealed record PointSet(
            PolarAlignSolveOutcome Point, DateTimeOffset At, int Solved, int Failed, double ScatterArcsec, int Attempts, string? CameraFault);

        /// <param name="attemptsBefore">The frames this point took already (a retake): frame ids stay unique.</param>
        /// <param name="retake">A retake: a set with no solve is returned as it is and keeps no frame.</param>
        private async Task<PointSet> SolvePointSetAsync(
                LiveCapture capture, string frameId, (double RaDeg, double DecDeg)? hint, PolarAlignSettingsDto settings,
                int frames, int attemptsBefore, int gen, CancellationToken ct, bool retake = false) {
            var anyFrameReachedSolver = false;
            string? captureFault = null;
            string? keptFrame = null;
            var solves = new List<(PolarAlignSolveOutcome S, DateTimeOffset At)>(frames);
            var failed = 0;
            var attempt = attemptsBefore;
            var frameHint = hint;
            var maxTries = attemptsBefore + MaxPointTries(frames);
            // Until the point has its solves, within its tries; a set whose first SeedSolveAttempts frames all fail stops
            // there (no solve at all is clouds or focus, and a dark site's night is not spent on it).
            while (solves.Count < frames && attempt < maxTries && !(solves.Count == 0 && failed >= SeedSolveAttempts)) {
                attempt++;
                // #1871 — nothing to do before it is due; after a wait for the camera a lease call that failed is made again.
                await RenewLeaseAsync(ct).ConfigureAwait(false);
                // The frame kept for the focal-length measurement: the last one a set with no solve may take.
                var timing = new FrameTiming { KeepUnsolvedFrame = !retake && solves.Count == 0 && failed == SeedSolveAttempts - 1 };
                // One id per frame, on frame_started and frame_complete alike.
                var attemptId = frameId + "-" + attempt.ToString(CultureInfo.InvariantCulture);
                var s = await capture(attemptId, frameHint, settings, timing, ct).ConfigureAwait(false);
                var at = DateTimeOffset.UtcNow;
                await CompleteFrameAsync(gen, attemptId, s, timing, s.Success ? 0 : failed + 1).ConfigureAwait(false);
                // #2066 — a stop during the exposure or the solve: no further frame, and no turn after it.
                ThrowIfStoppedFromOutside(gen);
                if (!s.Success && await WaitOutGuideCameraInMeasurementAsync(timing, gen, ct).ConfigureAwait(false)) {
                    if (attempt >= maxTries) {
                        throw MeasurementLostItsCamera(GuideCameraLoss.KeepsDropping);
                    }
                    // #1871 — the sky turned on meanwhile: photos from before the drop do not average with new ones. The
                    // point keeps its count of tries, so it tracks no longer than the checked turn allows for.
                    solves.Clear();
                    failed = 0;
                    frameHint = hint;
                    continue;
                }
                keptFrame = timing.KeptFramePath;
                if (s.Success) {
                    solves.Add((s, at));
                    frameHint = (s.RaDegJnow, s.DecDegJnow); // the mount is still: the next frame solves near this one
                    continue;
                }
                failed++;
                // _lastCaptureFault reflects THIS attempt (set on any capture-layer fault, cleared
                // when the fetch delivers a frame to the solver) — a null here means the attempt
                // failed in the SOLVER, i.e. a real focus/sky problem exists regardless of what the
                // capture layer does on later attempts (review r4: classifying by the LAST attempt
                // alone let one trailing transient RPC fault relabel a genuine solve problem as
                // capture_rejected, pointing the operator at the wrong layer).
                lock (_gate) {
                    if (_generation == gen) {
                        anyFrameReachedSolver |= _lastCaptureFault is null;
                        captureFault = _lastCaptureFault;
                    }
                }
            }
            // A capture-layer fault (daemon rejected the capture, NO failed frame ever reached the solver)
            // is NOT a sky/focus problem — blame the right layer, with the daemon's own message.
            var cameraFault = anyFrameReachedSolver ? null : captureFault;
            if (solves.Count > 0) {
                // #2072 — the mean carries its 1σ from the scatter, for the fit's uncertainty.
                var (point, meanAt, scatter) = AveragePointSolves(solves);
                return new PointSet(point, meanAt, solves.Count, failed, scatter, attempt, cameraFault);
            }
            if (retake) {
                return new PointSet(new PolarAlignSolveOutcome(false, 0, 0), default, 0, failed, 0.0, attempt, cameraFault);
            }
            if (cameraFault is not null) {
                throw new RoutineFailedException("capture_rejected",
                    $"the {frameId} seed frame could not be captured after {SeedSolveAttempts} attempts: {cameraFault}");
            }
            var measured = keptFrame is null ? null : await MeasureAndDiscardAsync(keptFrame, settings, hint, ct).ConfigureAwait(false);
            throw new RoutineFailedException("seed_solve_failed",
                $"the {frameId} seed frame failed to solve after {SeedSolveAttempts} attempts — check focus, sky conditions, and the optics configuration of the camera in use"
                + (measured is { } mm ? $". With no scale hint the frame solves at a scale that implies a guide focal length of about {mm:0} mm: set it in Settings → Guiding if that is your guide scope" : ""));
        }

        /// <summary>#2082 — a point of this run's measurement stayed scattered after its retake: the status, each progress
        /// event and the verdict say the readout rests on noisy solves.</summary>
        private void MarkMeasurementNoisy(int gen) {
            lock (_gate) {
                if (_generation == gen) {
                    _measurementNoisy = true;
                }
            }
        }

        /// <summary>#1715 — one solve with no scale hint on the last unsolved seed frame; null when it does not solve
        /// or when the scale it found matches the profile's focal length (the optics are not the problem).</summary>
        [SuppressMessage("Design", "CA1031:Do not catch general exception types",
            Justification = "A best-effort diagnostic on a failing routine: its own fault must not hide the seed failure it explains.")]
        private async Task<double?> MeasureAndDiscardAsync(
                string framePath, PolarAlignSettingsDto settings, (double RaDeg, double DecDeg)? hint, CancellationToken ct) {
            try {
                var binning = PolarAlignBinning.Resolve(settings.Binning, _runFrameSize);
                var measured = await _solver.MeasureFocalLengthAsync(framePath, binning, hint?.RaDeg, hint?.DecDeg, ct).ConfigureAwait(false);
                var configured = _profileStore.GetPhd2Settings().GuideFocalLength;
                return measured is { } mm && !(configured > 0 && Math.Abs(mm - configured) / configured <= 0.1) ? mm : null;
            } catch (Exception ex) when (ex is not OperationCanceledException) {
                return null;
            } finally {
                TryDeleteFile(framePath);
            }
        }

        /// <summary>One loop body: ask the guider for a saved solver frame, await its
        /// <c>SingleFrameComplete</c> event (the RPC only acks — the saved-FITS path arrives on the
        /// event), then hand the file to the solver. The FITS is deleted afterwards (§45.5 — PA
        /// frames never pollute the catalogue). A failed capture or solve returns
        /// <c>Success=false</c>; only transport-level faults throw.</summary>
        [SuppressMessage("Design", "CA1031:Do not catch general exception types",
            Justification = "A corrupt/truncated guider FITS or solver fault is one failed solve, not a routine abort (§45.11); configuration exceptions are deliberately excluded and fail the routine with an actionable message.")]
        private async Task<PolarAlignSolveOutcome> CaptureAndSolveAsync(
                IGuideCaptureLink guiderClient, string workDir, string frameId,
                (double RaDeg, double DecDeg)? hint, PolarAlignSettingsDto settings, bool live, int gen, FrameTiming timing, CancellationToken ct) {
            var localPath = Path.Combine(workDir, frameId + ".fits");
            var binning = PolarAlignBinning.Resolve(settings.Binning, _runFrameSize);
            var captureStart = Stopwatch.GetTimestamp();
            timing.ExposureSeconds = settings.ExposureSeconds;
            timing.GuideCamera = guiderClient;
            await PublishFrameStartedAsync(gen, frameId, settings.ExposureSeconds).ConfigureAwait(false);
            var tcs = new TaskCompletionSource<SingleFrameCompleteEventArgs>(TaskCreationOptions.RunContinuationsAsynchronously);
            // §45 capture-fetch: the capture saves DAEMON-SIDE (save:true, no path — the daemon
            // sandboxes saves to its own directory and rejects foreign paths, the first-real-rig
            // failure), so completions can no longer be correlated by requested path. Captures are
            // strictly serialized per run (the PA lease is single-client and this method is the only
            // capture site), so the first completion after our RPC is ours — EXCEPT the event a
            // previously TIMED-OUT capture still owes. Accepting that stale event would silently
            // fetch/solve the PREVIOUS frame and feed seconds-old RA/Dec into the seed/adjust
            // geometry (review r1). The timeout path below records the debt (_abandonedCaptures);
            // this handler pays it by SWALLOWING exactly that many events — the stale capture then
            // surfaces as a clean timed-out/failed solve, never as misattributed data.
            // Set when this wait swallowed an event against a debt. Events can't be correlated to
            // captures (the daemon broadcast carries no request id), so the swallow is a guess: if
            // the abandoned capture never delivers (daemon hung — the common timeout cause), the
            // swallowed event was actually THIS capture's own completion. When that happens this
            // capture times out too — and it must NOT enqueue a fresh debt (review r3: doing so
            // re-arms the mistake against the NEXT capture, cascading one lost event through the
            // whole seed budget with each misfire refreshing the TTL). One swallow pays one debt,
            // rightly or wrongly; the cost of a wrong guess is capped at one retried capture.
            int swallowedThisWait = 0;
            // #2440 — a busy guider is asked again, and what ended before this ask is not its picture. What ends between the ask
            // and the guider's answer can be: the two come on their own ways, and a short exposure ends soon.
            var asks = 0;
            var asked = DateTimeOffset.UtcNow;
            void Asking() {
                asks++;
                asked = DateTimeOffset.UtcNow;
                captureStart = Stopwatch.GetTimestamp();
                tcs = new TaskCompletionSource<SingleFrameCompleteEventArgs>(TaskCreationOptions.RunContinuationsAsynchronously);
                Interlocked.Exchange(ref swallowedThisWait, 0);
            }
            void OnComplete(object? sender, SingleFrameCompleteEventArgs e) {
                if (asks > 1 && e.Success && string.IsNullOrEmpty(e.Filename) && string.IsNullOrEmpty(e.Path)) {
                    return; // the picture the guider was busy with (Ara's check frame): it is not saved, and this one is
                }
                if (TryConsumeStaleDebt()) {
                    Interlocked.Exchange(ref swallowedThisWait, 1);
                    LogCaptureFailed(frameId, "swallowed a stale SingleFrameComplete owed by an abandoned capture");
                    return; // keep waiting for THIS capture's own event
                }
                tcs.TrySetResult(e);
            }
            var subscription = guiderClient.OnFrameComplete(e => OnComplete(guiderClient, e));
            try {
                // The capture RPC gets the same one-failed-solve treatment as the solver call
                // below: a daemon-side rejection (camera busy, guiding running) or a dropped
                // guider is transient — it must feed the consecutive-failure/pause path (and the
                // seed retry loop), not hard-fail the routine (§45.11). The rejection text is kept
                // so an exhausted seed loop can say "the daemon refused the capture" instead of
                // blaming focus/sky (capture_rejected).
                DateTimeOffset started;
                try {
                    var exposureMs = Math.Max(1, (int)Math.Round(settings.ExposureSeconds * 1000.0));
                    await CaptureOnceFreeAsync(guiderClient, exposureMs, binning > 1 ? binning : null, frameId, live, gen, Asking, ct).ConfigureAwait(false);
                    started = DateTimeOffset.UtcNow; // the guider answers once it has started the exposure
                } catch (GuiderRpcException ex) {
                    RecordCaptureFault(gen, frameId, ex.Message);
                    return new PolarAlignSolveOutcome(false, 0, 0);
                } catch (InvalidOperationException ex) {
                    RecordCaptureFault(gen, frameId, ex.Message);
                    return new PolarAlignSolveOutcome(false, 0, 0);
                }
                SingleFrameCompleteEventArgs completed;
                try {
                    completed = await tcs.Task.WaitAsync(CaptureWait(settings.ExposureSeconds), ct).ConfigureAwait(false);
                } catch (OperationCanceledException) {
                    // Stop/restart cancelled the wait AFTER the RPC ack — the daemon still owes this
                    // capture's event, and without the debt the NEXT run would adopt it as fresh
                    // data (review r2: the common abandonment path, not just the timeout). Unless
                    // this wait already swallowed one (see swallowedThisWait) — then the books are
                    // square and a second debt would cascade (review r3).
                    if (Volatile.Read(ref swallowedThisWait) == 0) {
                        RecordAbandonedCapture(settings.ExposureSeconds);
                    }
                    throw;
                }
                timing.MidExposure = MidExposure(asked, started, DateTimeOffset.UtcNow, settings.ExposureSeconds);
                lock (_gate) {
                    if (_generation == gen) {
                        _framesCaptured++;
                        _lastFrameId = frameId;
                    }
                }
                var filename = completed.Filename ?? (completed.Path is { Length: > 0 } p ? Path.GetFileName(p) : null);
                if (!completed.Success || string.IsNullOrEmpty(filename)) {
                    RecordCaptureFault(gen, frameId, completed.Error ?? "no saved filename on SingleFrameComplete");
                    return new PolarAlignSolveOutcome(false, 0, 0);
                }
                // Fetch the daemon-saved FITS over the guider#77 HTTP capture endpoint into the run's
                // work dir — the only frame transport that works when the daemon runs on another
                // machine (and equally fine same-host). A failed download is one failed solve.
                var host = guiderClient.Host;
                if (string.IsNullOrEmpty(host)) {
                    RecordCaptureFault(gen, frameId, "guider connection endpoint unknown — cannot fetch the saved frame");
                    return new PolarAlignSolveOutcome(false, 0, 0);
                }
                try {
                    await _frameFetcher.FetchAsync(
                        host, guiderClient.RpcPort, filename, localPath, ct).ConfigureAwait(false);
                } catch (OperationCanceledException) {
                    throw;
                } catch (Exception ex) {
                    RecordCaptureFault(gen, frameId,
                        $"fetching the saved frame '{filename}' from the guider failed: {ex.Message} " +
                        "(daemon builds before openastro-guider#77 have no capture endpoint)");
                    return new PolarAlignSolveOutcome(false, 0, 0);
                }
                lock (_gate) {
                    if (_generation == gen) {
                        _lastCaptureFault = null; // the capture layer delivered — any failure now is a solve failure
                    }
                }
                timing.Capture = Stopwatch.GetElapsedTime(captureStart);
                var solveStart = Stopwatch.GetTimestamp();
                try {
                    var outcome = live
                        ? await _solver.SolveLiveAsync(localPath, binning, hint?.RaDeg, hint?.DecDeg, ct).ConfigureAwait(false)
                        : await _solver.SolveAsync(localPath, binning, hint?.RaDeg, hint?.DecDeg, ct).ConfigureAwait(false);
                    if (outcome.Success) {
                        _cap?.SawLight();
                    }
                    if (!outcome.Success && timing.KeepUnsolvedFrame) {
                        timing.KeptFramePath = localPath;
                    }
                    return outcome;
                } catch (OperationCanceledException) {
                    throw;
                } catch (OpenAstroAra.PlateSolving.PlateSolverConfigurationException) {
                    throw; // user-fixable setup problem — fail the routine with the solver's message
                } catch (Exception ex) {
                    // A torn/partial FITS write or a solver crash on one frame is ONE failed solve.
                    LogCaptureFailed(frameId, ex.Message);
                    return new PolarAlignSolveOutcome(false, 0, 0);
                } finally {
                    timing.Solve = Stopwatch.GetElapsedTime(solveStart);
                }
            } catch (TimeoutException) {
                // The daemon may still deliver this capture's event later — the next capture's
                // handler must swallow it rather than adopt its (stale) frame. But if THIS wait
                // already swallowed an event, the likeliest story is that the swallow ate our own
                // completion (the earlier abandoned capture never delivered): the old debt is paid,
                // and enqueueing a new one would hand the mistake to the next capture in a chain
                // (review r3). No swallow → genuinely lost event → record the debt.
                if (Volatile.Read(ref swallowedThisWait) == 0) {
                    RecordAbandonedCapture(settings.ExposureSeconds);
                }
                RecordCaptureFault(gen, frameId, "SingleFrameComplete timed out");
                return new PolarAlignSolveOutcome(false, 0, 0);
            } finally {
                subscription.Dispose();
                if (timing.KeptFramePath != localPath) {
                    TryDeleteFile(localPath);
                }
                if (timing.Capture == TimeSpan.Zero) {
                    timing.Capture = Stopwatch.GetElapsedTime(captureStart); // never reached the solver
                }
            }
        }

        /// <summary>The middle of a guide-camera exposure. It started between the request (<paramref name="asked"/>) and
        /// the guider's answer (<paramref name="answered"/>), at the answer unless that came late: a frame that is here at
        /// <paramref name="arrived"/> started at least its exposure before.</summary>
        internal static DateTimeOffset MidExposure(DateTimeOffset asked, DateTimeOffset answered, DateTimeOffset arrived, double exposureSeconds) {
            var exposure = TimeSpan.FromSeconds(exposureSeconds);
            var latest = arrived - exposure;
            var start = answered <= latest ? answered : latest >= asked ? latest : asked;
            return start + (exposure / 2.0);
        }

        // §45 capture-fetch — downloads daemon-saved frames over the guider's HTTP capture endpoint.
        private readonly IPolarAlignFrameFetcher _frameFetcher;
        private readonly bool _ownsFetcher;

        // §45 capture-fetch — timestamps of ABANDONED captures (timed out OR cancelled by a
        // Stop/restart after the RPC ack) that still owe a SingleFrameComplete. Guarded by _gate.
        // Debts survive run boundaries by design (review r2: a Stop→Start abandons a capture whose
        // late event would otherwise be adopted by the NEW run as fresh data) and EXPIRE StaleDebtTtl after
        // the exposure could have ended, so a daemon that never delivers can't starve future captures — worst case
        // one swallowed-then-retried capture per anomaly.
        private readonly Queue<DateTimeOffset> _abandonedCaptureDebts = new();
        internal TimeSpan StaleDebtTtl { get; set; } = TimeSpan.FromSeconds(60);

        /// <summary>#1711 — a capture an earlier loop abandoned (the last run's, or this run's adjust loop at Done) may
        /// still be exposing, and the guider refuses a new one until it ends. Once it is idle that capture's event has
        /// been delivered, and nothing is owed.</summary>
        private async Task WaitForAbandonedCaptureAsync(IGuideCaptureLink guiderClient, CancellationToken ct) {
            await guiderClient.WaitForCaptureIdleAsync(ct).ConfigureAwait(false);
            lock (_gate) {
                _abandonedCaptureDebts.Clear();
            }
        }

        private void RecordAbandonedCapture(double exposureSeconds) {
            lock (_gate) {
                _abandonedCaptureDebts.Enqueue(DateTimeOffset.UtcNow + TimeSpan.FromSeconds(Math.Max(0.0, exposureSeconds)));
            }
        }

        private bool TryConsumeStaleDebt() {
            lock (_gate) {
                var cutoff = DateTimeOffset.UtcNow - StaleDebtTtl;
                while (_abandonedCaptureDebts.Count > 0 && _abandonedCaptureDebts.Peek() < cutoff) {
                    _abandonedCaptureDebts.Dequeue(); // expired — the daemon evidently never delivered
                }
                if (_abandonedCaptureDebts.Count == 0) {
                    return false;
                }
                _abandonedCaptureDebts.Dequeue();
                return true;
            }
        }

        // §45 — the most recent CAPTURE-layer fault (RPC rejection, missing filename, failed fetch,
        // completion timeout) for the current run; null once a capture gets as far as the solver.
        // Lets an exhausted seed loop report capture_rejected with the daemon's actual message
        // instead of blaming focus/sky for a frame that was never taken.
        private string? _lastCaptureFault;

        private void RecordCaptureFault(int gen, string frameId, string message) {
            LogCaptureFailed(frameId, message);
            lock (_gate) {
                if (_generation == gen) {
                    _lastCaptureFault = message;
                }
            }
        }

        /// <param name="frameId">The frame these errors came from; null keeps the last captured frame's id.</param>
        private void SetErrors(int gen, double altErrArcmin, double azErrArcmin, string state, string? frameId) {
            lock (_gate) {
                if (_generation != gen) {
                    return; // a superseded run's late write is a no-op
                }
                _altErrorArcmin = altErrArcmin;
                _azErrorArcmin = azErrArcmin;
                _state = state;
                _lastFrameId = frameId ?? _lastFrameId;
            }
        }

        // The current-generation failure path: state → failed, WS error event, §45.13 session row,
        // lease released. The generation is re-checked ATOMICALLY with the write (the
        // `when (IsCurrent(gen))` filter alone leaves a TOCTOU window against a Start that bumps
        // the generation between the filter and this write — same discipline as SetErrors).
        // #2048: the state turns failed at once (a Stop meanwhile must not relabel it), then the mount is stopped and
        // confirmed (exitMount), and only then is the failure reported — with the cut-power sentence when the stop was not
        // confirmed. #2069: the Polar Aligner's end stop (alignerEnded, started beside the mount's) is awaited too, and its
        // own sentence appended when it was not confirmed.
        private async Task FailRoutineAsync(string reason, Exception ex, int gen, RunEnd end, Func<Task<bool?>> exitMount, Task<bool> alignerEnded,
                string? stoppedBy = null) {
            LogRoutineFailed(reason, ex);
            bool claimed;
            lock (_gate) {
                claimed = _generation == gen; // superseded between the catch filter and here — the successor owns state
                if (claimed) {
                    // #2066 — this failure is the run's last event and carries an unconfirmed stop itself (the sentence below):
                    // neither the stop path nor the exit tells mount_did_not_stop for it again.
                    end.ReportsItself = true;
                    _state = "failed";
                    _active = false;
                    // In the same section that clears _active: a sequence start reading IsActive between the two would
                    // otherwise see no run and go on while the exit below still sends its stop rounds and tracking write.
                    _exitsInFlight++;
                }
            }
            bool? mountStopped;
            bool alignerStopped;
            try {
                mountStopped = await exitMount().ConfigureAwait(false);
                alignerStopped = await alignerEnded.ConfigureAwait(false);
            } finally {
                if (claimed) {
                    lock (_gate) {
                        _exitsInFlight--;
                    }
                }
            }
            if (!claimed) {
                return;
            }
            var message = ex.Message;
            var cause = (ex as RoutineFailedException)?.Cause;
            if (mountStopped == false && ex is RoutineFailedException { MountNotStopped: true }) {
                // #2067 — a turn's stop was not confirmed and the exit's is not either: one cause, told in its own plain sentence.
                (reason, message, cause) = (MountDidNotStop, CutPowerSentence, null);
            }
            var notStopped = mountStopped == false && reason != MountDidNotStop;
            if (notStopped) {
                message += " " + CutPowerSentence;
            }
            if (!alignerStopped && reason != AlignerDidNotStop) {
                message += " " + AlignerCutPowerSentence;
            }
            await PublishErrorAsync(reason, message, stoppedBy, stopUnconfirmed: notStopped, cause: cause).ConfigureAwait(false);
            await WriteSessionRowBestEffortAsync("failed", CancellationToken.None).ConfigureAwait(false);
            await ReleaseLeaseBestEffortAsync().ConfigureAwait(false);
        }

        private static double Wrap180(double deg) => ((deg + 540.0) % 360.0) - 180.0;

        // §45.13 — one row at Done (the adjust readout, outcome complete) and one at the run's end. Best-effort: a DB
        // fault must not fail the unwind.
        private Task WriteSessionRowBestEffortAsync(string outcome, CancellationToken ct) {
            if (_log is null) {
                return Task.CompletedTask;
            }
            PolarAlignmentRecord record;
            lock (_gate) {
                record = SessionRowLocked(outcome);
            }
            return WriteSessionRowBestEffortAsync(record, ct);
        }

        /// <summary>Caller holds <c>_gate</c>. The run's §45.13 row as it stands now, with <paramref name="outcome"/>; no error
        /// on a readout that something besides the knobs has spoiled.</summary>
        private PolarAlignmentRecord SessionRowLocked(string outcome) {
            var (altError, azError) = _mountShifted ? (null, null) : (_altErrorArcmin, _azErrorArcmin);
            var total = altError is double alt && azError is double az
                ? (double?)Math.Sqrt(alt * alt + az * az)
                : null;
            return new PolarAlignmentRecord(
                StartedAt: _startedAt,
                EndedAt: DateTimeOffset.UtcNow,
                FinalErrorArcmin: total,
                FinalAltErrorArcmin: altError,
                FinalAzErrorArcmin: azError,
                Iterations: _liveIterations,
                Outcome: outcome,
                AlignerMoves: _alignerMoves,
                FinalSigmaArcmin: total is null ? null : _fitSigma?.TotalSigmaArcmin);
        }

        [SuppressMessage("Design", "CA1031:Do not catch general exception types",
            Justification = "Session logging is best-effort record-keeping; the routine outcome must not depend on it. Log-and-recover boundary.")]
        private async Task WriteSessionRowBestEffortAsync(PolarAlignmentRecord record, CancellationToken ct) {
            if (_log is null) {
                return;
            }
            LogFinalError(record.Outcome, record.FinalErrorArcmin, record.FinalSigmaArcmin, record.FinalAltErrorArcmin, record.FinalAzErrorArcmin, record.Iterations);
            try {
                await _log.InsertAsync(record, ct).ConfigureAwait(false);
            } catch (Exception ex) {
                LogSessionRowFailed(ex);
            }
        }

        // Stop cancelled the loop; the unwind is bounded by the loop's own timeouts, but Stop must
        // not hang forever behind a wedged capture — after a grace period the task is abandoned
        // (its finally still runs whenever the underlying call returns). #2067 — the time the run's exit takes to confirm
        // the mount's stop does not count.
        /// <returns>False when the run did not unwind within the grace and was abandoned.</returns>
        [SuppressMessage("Design", "CA1031:Do not catch general exception types",
            Justification = "Stop must always complete; the run task's own boundary already logged any failure.")]
        private async Task<bool> AwaitRunUnwindAsync(Task run, RunEnd? end) {
            try {
                var began = RunUnwindClock.GetTimestamp();
                await Task.WhenAny(run, end?.StopCheckBegan ?? run).WaitAsync(RunUnwindGrace, RunUnwindClock).ConfigureAwait(false);
                var left = RunUnwindGrace - RunUnwindClock.GetElapsedTime(began);
                if (!run.IsCompleted) {
                    // The run's exit is confirming its stop, inside its own time limits: that is no run that hangs.
                    await end!.ConfirmStopAsync(static () => Task.FromResult<bool?>(null)).ConfigureAwait(false);
                }
                await run.WaitAsync(left > TimeSpan.Zero ? left : TimeSpan.Zero, RunUnwindClock).ConfigureAwait(false);
            } catch (TimeoutException) {
                LogRunUnwindTimedOut();
                return false;
            } catch (Exception) {
                // Already handled + logged at the run task's boundary.
            }
            return true;
        }

        [SuppressMessage("Design", "CA1031:Do not catch general exception types",
            Justification = "Hand-back is best-effort on every exit path; a mount fault here must not mask the routine's outcome. Log-and-recover boundary.")]
        private void RestoreTrackingBestEffort(bool? priorTracking) {
            if (priorTracking is not bool tracking) {
                return;
            }
            if (_mount.TrackingWriteCount != _ownTrackingWrites) {
                LogTrackingLeftToOtherCaller();
                return;
            }
            try {
                _mount.SetTrackingEnabled(tracking);
            } catch (Exception ex) {
                LogTrackingRestoreFailed(ex);
            }
        }

        // Releasing the camera must not fail Stop: the custody module logs a release fault (the guider may
        // already be disconnected, and the lease auto-expires).
        private async Task ReleaseLeaseBestEffortAsync() {
            GuideCameraCustody.Claim? claim;
            lock (_gate) {
                claim = _claim;
                _claim = null;
            }
            if (claim is not null) {
                await claim.ReleaseAsync().ConfigureAwait(false);
            }
        }

        [SuppressMessage("Design", "CA1031:Do not catch general exception types",
            Justification = "Temp-file cleanup is best-effort; the OS temp dir is reclaimed eventually regardless.")]
        private static void TryDeleteFile(string path) {
            try {
                File.Delete(path);
            } catch (Exception) {
                // best-effort
            }
        }

        [SuppressMessage("Design", "CA1031:Do not catch general exception types",
            Justification = "Temp-dir cleanup is best-effort; the OS temp dir is reclaimed eventually regardless.")]
        private static void TryDeleteWorkDir(string workDir) {
            try {
                if (Directory.Exists(workDir)) {
                    Directory.Delete(workDir, recursive: true);
                }
            } catch (Exception) {
                // best-effort
            }
        }

        // ── WS events ────────────────────────────────────────────────────────────────────────

        private Task PublishStateEventAsync(WsEvent eventType, string state) =>
            PublishAsync(eventType, new JsonObject { ["state"] = state });

        // The in-loop publishes are generation-fenced like the state writes: a superseded run's
        // last iteration completing must not emit a stray progress/frame event after the client
        // was already told the routine stopped.
        private Task PublishProgressAsync(int gen, int iteration, double altErrArcmin, double azErrArcmin, bool solved) {
            if (!IsCurrent(gen)) {
                return Task.CompletedTask;
            }
            var total = Math.Sqrt(altErrArcmin * altErrArcmin + azErrArcmin * azErrArcmin);
            string? stage;
            string? caution;
            bool noisy;
            bool cameraMoves;
            FitUncertainty? sigma;
            int liveSamples;
            double? liveSigma;
            bool steady;
            bool readingConfirmed;
            lock (_gate) {
                stage = _stage;
                caution = _readoutCaution;
                noisy = _measurementNoisy;
                cameraMoves = _measurementCameraMoves;
                sigma = ReadoutSigmaLocked();
                liveSamples = _liveSamples;
                liveSigma = LiveSigmaLocked();
                steady = _steady;
                readingConfirmed = _readingConfirmed;
            }
            return PublishAsync(WsEventCatalog.PolarAlignProgress, new JsonObject {
                ["stage"] = stage,
                ["readout_caution"] = caution,
                ["measurement_noisy"] = noisy,
                ["measurement_camera_moves"] = cameraMoves,
                ["iteration"] = iteration,
                ["altitude_error_arcmin"] = Math.Round(altErrArcmin, 2),
                ["azimuth_error_arcmin"] = Math.Round(azErrArcmin, 2),
                ["total_error_arcmin"] = Math.Round(total, 2),
                // #2072 — the readout's 1σ (the seed fit's, with the live readings' noise), beside each error.
                ["altitude_sigma_arcmin"] = sigma is null ? null : Math.Round(sigma.AltSigmaArcmin, 2),
                ["azimuth_sigma_arcmin"] = sigma is null ? null : Math.Round(sigma.AzSigmaArcmin, 2),
                ["total_sigma_arcmin"] = sigma is null ? null : Math.Round(sigma.TotalSigmaArcmin, 2),
                // A number that something besides the knobs has spoiled is in no zone: it counts for nothing.
                ["zone"] = caution == PolarAlignReadoutCautions.MountShifted ? null : total < 10.0 ? "green" : total < 60.0 ? "yellow" : "red",
                ["solved"] = solved,
                // The live readout: how many readings it rests on, their noise, and whether it is steady.
                ["live_samples"] = liveSamples,
                ["live_sigma_arcmin"] = liveSigma is double ls ? Math.Round(ls, 2) : null,
                ["steady"] = steady,
                // False only while the number is one out-of-line reading: the next photo confirms a knob turn or drops it.
                ["reading_confirmed"] = readingConfirmed,
            });
        }

        private Task PublishFrameStartedAsync(int gen, string frameId, double exposureSeconds) =>
            !IsCurrent(gen) ? Task.CompletedTask :
            PublishAsync(WsEventCatalog.PolarAlignFrameStarted, new JsonObject {
                ["frame_id"] = frameId,
                ["exposure_seconds"] = exposureSeconds,
            });

        // Records the frame for the status snapshot and publishes frame_complete with its timings
        // and (when solved) the solved pointing.
        private Task CompleteFrameAsync(
                int gen, string frameId, PolarAlignSolveOutcome s, FrameTiming timing, int consecutiveSolveFailures) {
            var frame = new PolarAlignLastFrameDto(
                FrameId: frameId,
                Solved: s.Success,
                ExposureSeconds: timing.ExposureSeconds,
                CaptureMs: (int)Math.Round(timing.Capture.TotalMilliseconds),
                SolveMs: timing.Solve is TimeSpan solve ? (int)Math.Round(solve.TotalMilliseconds) : null,
                RaDeg: s.Success ? s.RaDegJnow : null,
                DecDeg: s.Success ? s.DecDegJnow : null,
                CompletedAt: DateTimeOffset.UtcNow);
            lock (_gate) {
                if (_generation != gen) {
                    return Task.CompletedTask;
                }
                _lastFrame = frame;
            }
            var payload = new JsonObject {
                ["frame_id"] = frameId,
                ["solved"] = s.Success,
                ["consecutive_solve_failures"] = consecutiveSolveFailures,
                ["exposure_seconds"] = frame.ExposureSeconds,
                ["capture_ms"] = frame.CaptureMs,
            };
            if (frame.SolveMs is int solveMs) {
                payload["solve_ms"] = solveMs;
            }
            if (s.Success) {
                payload["ra_deg"] = Math.Round(s.RaDegJnow, 5);
                payload["dec_deg"] = Math.Round(s.DecDegJnow, 5);
            }
            return PublishAsync(WsEventCatalog.PolarAlignFrameComplete, payload);
        }

        /// <param name="stoppedBy">#2107 — for <see cref="SlewAbortedExternally"/>: what stopped the mount
        /// (<see cref="MountStopReasons"/>), so the app words the end in its own language; left out when not known.</param>
        /// <param name="stopUnconfirmed">#2066 — the run's exit could not confirm its stop, and this error carries the
        /// cut-power sentence itself (no <c>mount_did_not_stop</c> follows): an app that words the end from
        /// <paramref name="stoppedBy"/> keeps the warning. Sent only when true.</param>
        /// <param name="cause">#2067 — for <c>slew_failed</c> (<see cref="CauseKeptTurning"/>, …) and <c>not_safe_here</c>
        /// (<see cref="CauseNoTurnLeftFromHome"/>): which of its causes it was, so the app words the end in its own language; left out
        /// when there is no token for it.</param>
        private Task PublishErrorAsync(string reason, string message, string? stoppedBy = null, bool stopUnconfirmed = false,
                string? cause = null) {
            var payload = new JsonObject {
                ["reason"] = reason,
                ["message"] = message,
            };
            if (stoppedBy is not null) {
                payload["stopped_by"] = stoppedBy;
            }
            if (stopUnconfirmed) {
                payload["stop_unconfirmed"] = true;
            }
            if (cause is not null) {
                payload["cause"] = cause;
            }
            return PublishAsync(WsEventCatalog.PolarAlignError, payload);
        }

        /// <summary>#2066 — under <c>_gate</c>: whether the caller is the one to tell the client that the run's stop was not
        /// confirmed (<c>mount_did_not_stop</c>), and if so claims it. Not when the stop was confirmed or is not known yet,
        /// when the run's own failure report carries it, or when it was told already.</summary>
        private static bool ClaimNotStoppedReportLocked(RunEnd end) {
            if (end.MountStopped != false || end.ReportsItself || end.NotStoppedTold) {
                return false;
            }
            end.NotStoppedTold = true;
            return true;
        }

        [SuppressMessage("Design", "CA1031:Do not catch general exception types",
            Justification = "WS publish is best-effort; a broadcaster fault must not abort the routine. Log-and-recover boundary.")]
        private async Task PublishAsync(WsEvent eventType, JsonObject payload) {
            if (_ws is null) {
                return;
            }
            try {
                using var doc = JsonDocument.Parse(payload.ToJsonString());
                await _ws.PublishAsync(eventType, doc.RootElement.Clone(), CancellationToken.None).ConfigureAwait(false);
            } catch (Exception ex) {
                LogWsPublishFailed(ex);
            }
        }

        private static OperationAcceptedDto Accepted(string operationType, string? idempotencyKey) =>
            new(OperationId: Guid.NewGuid(),
                OperationType: operationType,
                AcceptedUtc: DateTimeOffset.UtcNow,
                IdempotencyKey: idempotencyKey);

        [LoggerMessage(EventId = 4527, Level = LogLevel.Information, Message = "§45 polar-align {Frame} solved at RA {RaDeg:F4}° Dec {DecDeg:F4}° (JNOW)")]
        private partial void LogSeedSolve(string frame, double raDeg, double decDeg);

        [LoggerMessage(EventId = 4574, Level = LogLevel.Information, Message = "§45 polar-align {Frame}: {Solved} solves averaged ({Failed} failed), mean RA {RaDeg:F5}° Dec {DecDeg:F5}° (JNOW), rms scatter {ScatterArcsec:F2}″")]
        private partial void LogPointScatter(string frame, int solved, int failed, double raDeg, double decDeg, double scatterArcsec);

        [LoggerMessage(EventId = 4584, Level = LogLevel.Warning, Message = "§45 polar-align: the measurements turn {SpreadDeg:F0}° in all — {Note}")]
        private partial void LogSpreadCut(double spreadDeg, string note);

        [LoggerMessage(EventId = 4578, Level = LogLevel.Warning, Message = "§45 polar-align {Frame}: only {Solved} of {Tries} frames solved (needs {MinGood}) — retaking the point")]
        private partial void LogPointShort(string frame, int solved, int tries, int minGood);

        [LoggerMessage(EventId = 4575, Level = LogLevel.Information, Message = "§45 polar-align {Frame}: rms scatter {ScatterArcsec:F2}″ is over {LimitArcsec:F0}″ — retaking the point once")]
        private partial void LogPointRetake(string frame, double scatterArcsec, double limitArcsec);

        [LoggerMessage(EventId = 4576, Level = LogLevel.Warning, Message = "§45 polar-align {Frame}: still {ScatterArcsec:F2}″ rms after the retake — the result is flagged noisy")]
        private partial void LogPointNoisy(string frame, double scatterArcsec);

        [LoggerMessage(EventId = 4577, Level = LogLevel.Warning, Message = "§45 polar-align {Frame}: the retake did not solve — the first set ({ScatterArcsec:F2}″ rms) stands for the point and the result is flagged noisy")]
        private partial void LogPointRetakeUnsolved(string frame, double scatterArcsec);

        [LoggerMessage(Level = LogLevel.Warning, Message = "§45 polar-align: the guide camera is gone ({Why}) in a measurement — tracking is off and the run waits up to {Minutes:F0} min for it")]
        private partial void LogMeasurementWaitsForCamera(string why, double minutes);

        [LoggerMessage(Level = LogLevel.Warning, Message = "§45 polar-align: the mount does not stand where it stood before the wait for the guide camera (HA {HaBefore:F3} h Dec {DecBefore:F2}° {SideBefore}, now HA {HaNow:F3} h Dec {DecNow:F2}° {SideNow}) — no turn, the run ends (mount_moved)")]
        private partial void LogMovedInCameraWait(double? haBefore, double? decBefore, PierSide? sideBefore, double? haNow, double? decNow, PierSide? sideNow);

        [LoggerMessage(EventId = 4528, Level = LogLevel.Information, Message = "§45 polar-align seed fit: axis RA {AxisRaDeg:F4}° Dec {AxisDecDeg:F4}°; cone {ConeDeg:F3}°; turn mismatch {MismatchDeg:F3}°; seed error alt {AltArcmin:F2}′ ± {AltSigmaArcmin:F2}′ az {AzArcmin:F2}′ ± {AzSigmaArcmin:F2}′, total ± {TotalSigmaArcmin:F2}′ (1σ); solves {Solves}; σ floor {Floor}")]
        private partial void LogSeedFit(double axisRaDeg, double axisDecDeg, double coneDeg, double mismatchDeg, double altArcmin, double altSigmaArcmin, double azArcmin, double azSigmaArcmin, double totalSigmaArcmin, string solves, string floor);

        [LoggerMessage(EventId = 4529, Level = LogLevel.Information, Message = "§45 polar-align live readout {FrameId}: alt {AltArcmin:F2}′ az {AzArcmin:F2}′ (solve JNOW RA {RaDeg:F5}° Dec {DecDeg:F5}°, tracking {Tracking})")]
        private partial void LogLiveReadout(string? frameId, double altArcmin, double azArcmin, double raDeg, double decDeg, bool tracking);

        [LoggerMessage(EventId = 4530, Level = LogLevel.Information, Message = "§45 polar-align finished ({Outcome}): final error {TotalArcmin}′ ± {SigmaArcmin}′ (1σ; alt {AltArcmin}′ az {AzArcmin}′) after {Iterations} live iterations")]
        private partial void LogFinalError(string outcome, double? totalArcmin, double? sigmaArcmin, double? altArcmin, double? azArcmin, int iterations);

        [LoggerMessage(EventId = 4510, Level = LogLevel.Information, Message = "§45 polar-align routine started on the {Camera} camera, from Home (PA-session lease acquired)")]
        private partial void LogStarted(string camera);

        [LoggerMessage(EventId = 4511, Level = LogLevel.Information, Message = "§45 polar-align routine stopped (PA-session lease released)")]
        private partial void LogStopped();


        [LoggerMessage(EventId = 4513, Level = LogLevel.Warning, Message = "§45 WS publish of a polar-align event failed (best-effort)")]
        private partial void LogWsPublishFailed(Exception exception);

        [LoggerMessage(EventId = 4514, Level = LogLevel.Error, Message = "§45 polar-align routine failed: {Reason}")]
        private partial void LogRoutineFailed(string reason, Exception exception);

        [LoggerMessage(EventId = 4515, Level = LogLevel.Warning, Message = "§45 polar-align capture {FrameId} failed: {Error}")]
        private partial void LogCaptureFailed(string frameId, string error);

        [LoggerMessage(EventId = 4516, Level = LogLevel.Warning, Message = "§45 polar-align live loop paused after {Failures} consecutive failed solves (still retrying)")]
        private partial void LogLoopPaused(int failures);

        [LoggerMessage(EventId = 4517, Level = LogLevel.Warning, Message = "§45 polar-align tracking restore failed on hand-back (best-effort)")]
        private partial void LogTrackingRestoreFailed(Exception exception);

        [LoggerMessage(EventId = 4542, Level = LogLevel.Information, Message = "§45 polar-align left tracking as another caller set it (no hand-back)")]
        private partial void LogTrackingLeftToOtherCaller();

        [LoggerMessage(EventId = 4518, Level = LogLevel.Warning, Message = "§45 polar-align run task did not unwind within the stop grace period; abandoning (its cleanup still runs on return)")]
        private partial void LogRunUnwindTimedOut();

        [LoggerMessage(EventId = 4519, Level = LogLevel.Warning, Message = "§45.13 polar-alignment session row insert failed (best-effort)")]
        private partial void LogSessionRowFailed(Exception exception);


        [LoggerMessage(EventId = 4521, Level = LogLevel.Information, Message = "§45 live frame unavailable: {Reason}")]
        private partial void LogLiveFrameUnavailable(string reason);

        [LoggerMessage(EventId = 4522, Level = LogLevel.Information, Message = "§45 live frame fetch from the guider failed")]
        private partial void LogLiveFrameFetchFailed(Exception exception);

        [LoggerMessage(EventId = 4524, Level = LogLevel.Information, Message = "§45.4 polar-align binning {Binning}×{Binning} ({Source}; guide camera frame {Width}×{Height})")]
        private partial void LogBinningChosen(int binning, string source, int width, int height);

        [LoggerMessage(EventId = 4525, Level = LogLevel.Information, Message = "§45.4 the guider did not report the guide camera's frame size — auto binning stays at 1×1: {Reason}")]
        private partial void LogFrameSizeUnavailable(string reason);

        [LoggerMessage(EventId = 4531, Level = LogLevel.Information, Message = "§45 polar-align turned tracking on for the measurement")]
        private partial void LogTrackingEnabled();

        [LoggerMessage(EventId = 4532, Level = LogLevel.Warning, Message = "§45 polar-align could not turn tracking on")]
        private partial void LogTrackingEnableFailed(Exception exception);

        [LoggerMessage(EventId = 4533, Level = LogLevel.Warning, Message = "§45 polar-align tracking dropped before a turn — turning it back on")]
        private partial void LogTrackingDropped();

        [LoggerMessage(EventId = 4568, Level = LogLevel.Warning, Message = "§45 polar-align start refused: the mount can find Home and is not there (polar-align-not-home)")]
        private partial void LogStartNotAtHome();
    }
}