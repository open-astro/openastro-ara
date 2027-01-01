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
using OpenAstroAra.Core.Interfaces;
using OpenAstroAra.Core.Model;
using OpenAstroAra.Equipment.Equipment.MyGuider.PHD2;
using OpenAstroAra.Equipment.Equipment.MyGuider.PHD2.PhdEvents;
using OpenAstroAra.Profile.Interfaces;
using OpenAstroAra.Server.Contracts;
using OpenAstroAra.Server.Contracts.Refusals;
using OpenAstroAra.Server.Contracts.WsEvents;
using System;
using System.Collections.Generic;
using System.Diagnostics.CodeAnalysis;
using System.Linq;
using System.Net.Sockets;
using System.Text.Json;
using System.Text.Json.Nodes;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Server.Services;

/// <summary>
/// §63 guider-a — the first real guider service. Replaces <c>PlaceholderGuiderService</c> by driving
/// the re-ported <see cref="PHD2Guider"/> (PHD2's JSON-RPC client) over the §6 REST surface.
///
/// Unlike the Alpaca device services, PHD2 is its own protocol: there is no discovery handshake —
/// the client connects to a host/port (default <c>localhost:4400</c>) carried by the profile
/// (§63.5). <see cref="ConnectAsync"/> pushes the request's host/port into the active profile's
/// guider settings, then constructs a fresh <see cref="PHD2Guider"/> and connects on a background
/// task per the §60.5 202-Accepted contract; callers poll <see cref="GetAsync"/> for the outcome.
///
/// No §32.4 cache loop is needed: <see cref="PHD2Guider"/> maintains its <c>State</c> live from its
/// own background JSON-RPC listener, so <see cref="GetAsync"/> reads it directly.
///
/// RMS (<c>RmsTotal/Ra/Dec</c>) is left null for now — TODO(§63): accumulate it from the guider's
/// <c>GuideEvent</c> stream (guider-b). This same singleton is the sequencer's <c>IGuiderRole</c> and the daemon's
/// <c>IGuiderPort</c> (see <c>GuiderService.Sequencer.cs</c>).
/// </summary>
public sealed partial class GuiderService : IGuiderService, IGuideCameraPort, IGuideCapture, IDisposable {

    /// <inheritdoc/>
    public async Task<(int Width, int Height)?> TryGetGuideFrameSizeAsync(CancellationToken ct) {
        try {
            var guider = RequireConnectedGuider();
            return await guider.GetCameraFrameSizeAsync(ct).ConfigureAwait(false);
        } catch (Exception ex) when (ex is not OperationCanceledException) {
            // Not connected, or PHD2 dropped between the check and the RPC: the wizard then recommends
            // from the main camera only rather than failing the whole request.
            LogGuideFrameSizeUnavailable(ex);
            return null;
        }
    }

    public async Task<(double PixelSizeUm, double PixelScaleArcsec)?> TryGetGuideOpticsAsync(CancellationToken ct) {
        ct.ThrowIfCancellationRequested();
        try {
            var guider = RequireConnectedGuider();
            var scale = guider.PixelScale;
            if (!(scale > 0)) {
                return null;
            }
            // The camera the guider has open, where it says ([host:port/N]); else the guider's own stored camera.
            var ep = PHD2Guider.ParseAlpacaSelectionEndpoint(System.Text.RegularExpressions.Regex.Match(
                await guider.GetConnectedCameraNameAsync().ConfigureAwait(false) ?? "", @"\[[^\[\]]*\]").Value);
            var size = await guider.GetAlpacaCameraPixelSizeAsync(ep?.Host, ep?.Port, ep?.Device, ct).ConfigureAwait(false);
            // The guider's scale includes its binning; the pixel size is the sensor's, so unbin the scale.
            // Without the binning the scale says nothing: a binned camera would give half the focal length.
            return size > 0 && await guider.GetCameraBinningAsync(ct).ConfigureAwait(false) is int binning ? (size, scale / binning) : null;
        } catch (Exception ex) when (ex is not OperationCanceledException) {
            return null; // not connected, or the driver can't say
        }
    }

    public async Task<string?> TryGetGuideCameraNameAsync(CancellationToken ct) {
        ct.ThrowIfCancellationRequested();
        try {
            return await RequireConnectedGuider().GetConnectedCameraNameAsync().ConfigureAwait(false);
        } catch (InvalidOperationException) {
            return null; // not connected
        }
    }

    [LoggerMessage(EventId = 6368, Level = LogLevel.Debug, Message = "§36.10 guide frame size unavailable; recommending from the main camera only")]
    private partial void LogGuideFrameSizeUnavailable(Exception exception);


    private readonly ILogger<GuiderService> _logger;
    private readonly IProfileService _profileService;
    private readonly IProfileStore? _profileStore;
    private readonly Func<ISequencerService?>? _sequencerResolver;
    private readonly INotificationService? _notifications;
    // §42.2 — all three guider fault kinds (link down, guide camera dropped, star lost after its grace)
    // are published here, and the shared FaultReactionService runs the on_guider_lost plan. This service
    // keeps the detection and its two recoveries, and reports Recovered when one succeeds.
    private readonly IEquipmentFaultSink? _faultSink;
    // Guarded by _gate. The open link-down / camera-drop faults, held until the guider recovers so the
    // hub can resolve exactly those rows (SetStateLocked on a connect, real guide frames for the camera: #2169).
    // They outlive the guider dispose a reconnect does; a user disconnect or the service's dispose drops them (DropOpenFaultsLocked).
    private EquipmentFaultEvent? _linkFault;
    private EquipmentFaultEvent? _cameraFault;
    // §63.6: WS sink for guider.dark_library.* events. Optional so the service composes in tests without a hub.
    private readonly IWsBroadcaster? _ws;
    private readonly object _gate = new();
    // A no-op progress sink: the headless daemon reports guider progress to clients over the §60.9 WS
    // stream, not through NINA's in-process IProgress reporter.
    private readonly IProgress<ApplicationStatus> _noProgress = new Progress<ApplicationStatus>();

    // §63.2 RMS window: the most recent guide-step errors (raw pixels), bounded so the RMS reflects
    // recent guiding rather than the whole session. Fed by the guider's GuideEvent stream.
    private const int MaxGuideStepWindow = 200;
    private readonly Queue<(double Ra, double Dec)> _guideSteps = new();
    // #1364 — the latest guide frame's star SNR and mass, for the live guide-camera view.
    private (double? Snr, double? Mass) _latestStarStats;

    /// <summary>The guide star's SNR and mass from the most recent guide step this session; both null
    /// before the first step.</summary>
    internal (double? Snr, double? Mass) LatestStarStats {
        get {
            lock (_gate) {
                return _latestStarStats;
            }
        }
    }

    private PHD2Guider? _guider;
    private EquipmentConnectionState _state = EquipmentConnectionState.Disconnected;

    // IGuiderEpisodeListener.UserDisconnects: read without _gate (a torn read only delays the release one poll).
    private int _userDisconnects;
    int IGuiderEpisodeListener.UserDisconnects => Volatile.Read(ref _userDisconnects);
    private long _connectGeneration; // this attempt's id; later attempts/disconnects bump it to supersede
    // Cancels the in-flight background connect (incl. its systemd-start/reachability wait) when a
    // newer connect or a disconnect supersedes it — so a rapid connect→disconnect can't leave the
    // ensure-reachable loop polling for up to its full deadline.
    private CancellationTokenSource? _connectCts;
    // Service-lifetime token for the fire-and-forget calibration builds (dark library / defect map).
    // PHD2's build RPC is a long blocking call that isn't itself cancellable, but linking the
    // background Task.Run to this token + passing it into the build gives those builds a shutdown
    // signal and avoids leaving an orphaned, unobservable task behind a CancellationToken.None on
    // Dispose. Cancelled + disposed in Dispose.
    private readonly CancellationTokenSource _shutdownCts = new();
    private bool _disposed;

    // §63.1: ask systemd to start the guider service if it isn't already up when we connect
    // (the §63 deployment runs openastro-guider as a systemd unit, not as an ARA child process).
    private readonly IGuiderProcessSupervisor _supervisor;

    public GuiderService(IProfileService profileService, GuiderRecoveryCoordinator recovery, ILogger<GuiderService> logger,
            IGuiderProcessSupervisor supervisor, IWsBroadcaster? ws = null,
            IProfileStore? profileStore = null, Func<ISequencerService?>? sequencerResolver = null,
            INotificationService? notifications = null, IEquipmentFaultSink? faultSink = null,
            Func<Guid?>? activeProfileIdResolver = null,
            Func<(Guid Id, string? Name)?>? araProfileResolver = null,
            IDiagnosticsService? diagnostics = null,
            IAlpacaManagementClient? alpaca = null,
            Func<DiscoveredDeviceDto?>? mainCameraResolver = null,
            IEquipmentIdentityReconciler? identity = null,
            IGuiderTwinDeleteStore? twinDeleteQueue = null,
            Func<IReadOnlyList<(Guid Id, string? Name)>>? araProfilesResolver = null,
            GuideCameraCustody? custody = null) {
        Custody = custody ?? new GuideCameraCustody();
        _profileService = profileService ?? throw new ArgumentNullException(nameof(profileService));
        _recovery = recovery ?? throw new ArgumentNullException(nameof(recovery));
        _logger = logger ?? throw new ArgumentNullException(nameof(logger));
        _supervisor = supervisor ?? throw new ArgumentNullException(nameof(supervisor));
        _ws = ws;
        _profileStore = profileStore;
        _sequencerResolver = sequencerResolver;
        _notifications = notifications;
        _faultSink = faultSink;
        _activeProfileIdResolver = activeProfileIdResolver;
        _araProfileResolver = araProfileResolver;
        _diagnostics = diagnostics;
        _alpaca = alpaca;
        _mainCameraResolver = mainCameraResolver;
        _identity = identity;
        _twinDeleteQueue = twinDeleteQueue;
        _araProfilesResolver = araProfilesResolver;
    }

    /// <summary>ADR 0016 — who holds the Guide Camera. The Polar Align Routine, guide focus and the live
    /// view take it through this; starting guiding takes it from them.</summary>
    internal GuideCameraCustody Custody { get; }

    // The custody module's view of this Guider: its app state and the guider program's lease.
    string? IGuideCameraPort.AppState => ConnectedGuiderOrNull()?.State;

    async Task<bool?> IGuideCameraPort.LeaseActiveAsync(CancellationToken ct) =>
        (await RequireConnectedGuider().GetPaSessionAsync(ct).ConfigureAwait(false)).Active;

    Task IGuideCameraPort.SetLeaseAsync(bool active, int? timeoutS, CancellationToken ct) =>
        RequireConnectedGuider().SetPaSessionAsync(active, timeoutS, ct);

    // ADR 0016 rule 4: the custody and capture seam the Polar Align Routine and guide focus see.
    IGuideCaptureLink IGuideCapture.ConnectedLink() => new Phd2GuideCaptureLink(RequireConnectedGuider(), ConnectedGuiderOrNull);

    string? IGuideCapture.CameraLost {
        get {
            lock (_gate) {
                return GuideCameraLostLocked;
            }
        }
    }

    string? IGuideCapture.OutOfStepReason => OutOfStepReason;

    string? IGuideCapture.AppState => ConnectedGuiderOrNull()?.State;

    CameraUse? IGuideCapture.CameraHolder => Custody.Holder;

    void IGuideCapture.ThrowIfOutOfStep(string operation) => ThrowIfOutOfStep(operation);

    Task<GuideCameraCustody.Claim> IGuideCapture.TakeCameraAsync(CameraUse use, Func<CameraUse, Task> stop, CancellationToken ct) =>
        Custody.TakeAsync(use, this, stop, ct);

    Task<GuideCameraCustody.Claim> IGuideCapture.TakeCameraIfFreeAsync(CameraUse use, Func<CameraUse, Task> stop, CancellationToken ct) =>
        Custody.TakeIfFreeAsync(use, this, stop, ct);

    // #1362 — records the guide camera's identity per connect and posts the gear-change notice on a swap.
    // Null in benches/tests → the pin is still re-read and corrected, nobody is told.
    private readonly IEquipmentIdentityReconciler? _identity;

    // #1308 — the Alpaca management reader and the imaging camera the daemon holds, for the guide-camera
    // pin check before a full profile push. Null in benches/tests → the check is skipped.
    private readonly IAlpacaManagementClient? _alpaca;
    private readonly Func<DiscoveredDeviceDto?>? _mainCameraResolver;

    // #1234 — §29 diagnostics sink for a remote guider that never returns (the coordinator records
    // the local case itself). Null in benches.
    private readonly IDiagnosticsService? _diagnostics;

    // §63.4 — active ARA profile identity (id + display name) from the multi-profile repository,
    // consumed by PHD2Guider's twin-profile mapping. Null in benches/tests → legacy-store fallback.
    private readonly Func<(Guid Id, string? Name)?>? _araProfileResolver;

    // §30.7.4 — resolves the multi-profile repository's ActiveId so the calibration-state stamp can
    // detect a profile switch during a long build (POST /profiles/{id}/select swaps the live store
    // without touching the guider). Null in benches/tests without a repository → stamp unconditionally.
    private readonly Func<Guid?>? _activeProfileIdResolver;

    public string? GuiderVersion {
        get {
            lock (_gate) {
                return _state == EquipmentConnectionState.Connected ? _guider?.GuiderVersion : null;
            }
        }
    }

    public Task<GuiderDto?> GetAsync(CancellationToken ct) {
        lock (_gate) {
            ObjectDisposedException.ThrowIf(_disposed, this);
            if (_guider is null) {
                return Task.FromResult<GuiderDto?>(null);
            }
            var (rmsTotal, rmsRa, rmsDec) = ComputeRms(_guideSteps);
            var pixelScale = _guider.PixelScale;
            var state = MapGuidingState(_guider.State, _guider.Settling, _guider.GuidingAssistantActive);
            if (_liveViewStarting && state == "stopped") {
                state = "looping"; // the guider says so only with the first picture
            }
            // The leg is reported only while calibrating: after a link drop the guider can come back
            // already guiding, with no CalibrationComplete this client saw (review of #1365).
            var calibration = state == "calibrating" ? _guider.Calibration : null;
            var runtime = new GuiderStateDto(
                State: state,
                RmsTotal: rmsTotal, // raw pixels over the recent guide-step window
                RmsRa: rmsRa,
                RmsDec: rmsDec,
                CurrentProfile: _guider.SelectedProfile?.Name,
                RmsTotalArcsec: RmsArcsec(rmsTotal, pixelScale),
                RmsRaArcsec: RmsArcsec(rmsRa, pixelScale),
                RmsDecArcsec: RmsArcsec(rmsDec, pixelScale),
                PaResidual: PaResidualSnapshot(),
                CalibrationDirection: calibration?.Direction,
                CalibrationStep: calibration?.Step,
                CalibrationDistancePx: calibration is { } cal ? Math.Round(cal.Distance, 1) : null,
                CalibrationTargetPx: calibration is null ? null : _guider.CalibrationTargetPx,
                Profiles: _guider.ProfilesSnapshot.Select(p => new GuiderProfileDto(p.Id, p.Name)).ToList(),
                OutOfStepReason: _outOfStepReason,
                GuideCameraLost: GuideCameraLostLocked,
                AfterCameraDrop: AfterCameraDropLocked,
                GuideScopeCap: Cap?.Token);
            return Task.FromResult<GuiderDto?>(new GuiderDto("PHD2_Single", "PHD2", ToldStateLocked, runtime,
                WaitingForDevice: WaitsForGuiderLocked));
        }
    }

    public Task<OperationAcceptedDto> ConnectAsync(GuiderConnectRequestDto request, string? idempotencyKey, CancellationToken ct) {
        lock (_gate) {
            _bootWait = false;
        }
        return ConnectCoreAsync(request, idempotencyKey, supersedeRecovery: true);
    }

    // §63.3 — the auto-reconnect path must NOT supersede the recovery pass that
    // issued it (CancelRecoveryLocked would cancel the reconnect loop's own token
    // mid-flight); every user/REST connect does.
    internal Task<OperationAcceptedDto> ConnectCoreAsync(GuiderConnectRequestDto request, string? idempotencyKey, bool supersedeRecovery) {
        BeginConnect(request, supersedeRecovery, recoveringFor: null);
        return Task.FromResult(Accepted("guider.connect", idempotencyKey));
    }

    // The connect prologue, atomic under _gate. Returns false only for a §63.3 auto-reconnect
    // (recoveringFor set) whose target is no longer the active profile's guider (#1192): a host:port
    // change since the drop (an edit, or a switch to a profile that uses another guider) must not
    // have this pass write the OLD host:port into the NEW profile and dial it as a "recovery". A
    // same-target switch keeps the pass (#1234). Every user/sequencer connect returns true.
    private bool BeginConnect(GuiderConnectRequestDto request, bool supersedeRecovery, RecoveryTarget? recoveringFor) {
        ArgumentNullException.ThrowIfNull(request);
        long generation;
        PHD2Guider guider;
        CancellationToken connectToken;
        var requestHost = request.Host?.Trim();
        lock (_gate) {
            ObjectDisposedException.ThrowIf(_disposed, this);
            // Idempotent: connecting while already connecting/connected is a no-op accept
            // (§60.5) — UNLESS the request names a DIFFERENT target than the live session.
            // A same/blank-target repeat stays a no-op; an explicit new host:port means
            // "reconnect there" (the wizard's Test connection while the daemon still
            // holds the old profile's guider would otherwise false-positive: the no-op
            // accept + an already-Connected status read as 'connected to the new box').
            if (_state is EquipmentConnectionState.Connecting or EquipmentConnectionState.Connected) {
                var current = _profileService.ActiveProfile.GuiderSettings;
                var sameTarget =
                    (requestHost is null or "" || string.Equals(requestHost, current.PHD2ServerHost, StringComparison.OrdinalIgnoreCase)) &&
                    (request.Port is null || request.Port == current.PHD2ServerPort);
                if (sameTarget) {
                    if (_state == EquipmentConnectionState.Connecting && _connectGeneration == _bootTry) {
                        _connectAfterTry = request;
                    }
                    return true;
                }
                // Different target → fall through: the connect path below disposes the
                // live guider and dials the new host/port.
            }
            if (recoveringFor is not null && RecoveryAbandonReasonLocked(recoveringFor) is { } reason) {
                LogReconnectAbandoned(recoveringFor.Host, recoveringFor.Port, reason);
                return false;
            }
            if (supersedeRecovery) {
                // A fresh user connect supersedes any §63.3 recovery still polling
                // for the dropped session.
                CancelRecoveryLocked();
            }
            // PHD2Guider reads host/port from the profile (§63.5), so honor the request by writing
            // them in before the connect. Null request fields mean "keep the profile's value" —
            // overwriting from an empty body would repoint a remote-PHD2 profile at the DTO
            // defaults and break every later reconnect/recovery.
            var settings = _profileService.ActiveProfile.GuiderSettings;
            if (requestHost is { Length: > 0 }) settings.PHD2ServerHost = requestHost;
            if (request.Port is { } port) settings.PHD2ServerPort = port;
            DisposeGuiderLocked();
            guider = new PHD2Guider(_profileService);
            guider.AdvancedSettings = AdvancedSettings; // #1364 — pushed with the engine config
            // §63.4 — the guider twin is named after the ARA profile from the MULTI-PROFILE repository
            // (what the user sees as their profile, e.g. "RC91 - Backyard"), not the Equipment layer's
            // legacy single-profile store (whose name is a constant "Default"). Null resolver (benches)
            // → the guider falls back to the legacy store.
            guider.AraProfileResolver = _araProfileResolver;
            // §63.4 — twin deletes queued while no guider was connected run before the connect's
            // ensure re-selects (and would otherwise keep) the twin the user asked to delete.
            var connecting = guider;
            guider.BeforeAraProfileEnsureAsync = token => DrainPendingTwinDeletesAsync(connecting, reconnectEquipment: false, token);
            guider.GuideExposureReplaced = OnGuideExposureReplaced;
            // Observe a mid-session socket drop: PHD2Guider raises PHD2ConnectionLost from its
            // listener's finally when the link dies. Without this, _state would stay Connected
            // forever and RequireConnectedGuider would keep dispatching to a dead guider.
            guider.PHD2ConnectionLost += OnConnectionLost;
            guider.GuideEvent += OnGuideStep;
            guider.FrameArrived += OnGuiderFrame;
            guider.LoopStopped += OnLoopStopped;
            guider.MarkerEvent += OnGuiderMarker;
            // §42.2: a structured device fault (guide camera dropped) — the link stays up, so this runs
            // the on_guider_lost policy without dropping to Error or starting §63.3 recovery.
            guider.EquipmentFault += OnEquipmentFault;
            guider.EquipmentReconnected += OnEquipmentReconnected; // #1191 / #2169 — a hint that the camera is back
            guider.EquipmentReconnectFailed += OnEquipmentReconnectFailed;
            guider.SingleFrameComplete += OnSingleFrame;
            _guideSteps.Clear(); // fresh session — drop the prior connection's RMS window
            _latestStarStats = default;
            _guider = guider;
            _connectAfterTry = null;
            generation = ++_connectGeneration;
            CancelConnectLocked();
            _connectCts = new CancellationTokenSource();
            connectToken = _connectCts.Token;
            SetStateLocked(EquipmentConnectionState.Connecting);
        }
        // 202 contract: do the blocking connect off-thread; GetAsync reports the outcome. A recovery
        // attempt carries its pass's locality verdict so the reachability gate does not re-decide (#1234).
        var knownLocal = recoveringFor?.IsLocal;
        _ = Task.Run(() => ConnectInBackground(guider, generation, knownLocal, connectToken), CancellationToken.None);
        return true;
    }

    public Task<OperationAcceptedDto> DisconnectAsync(string? idempotencyKey, CancellationToken ct) {
        lock (_gate) {
            ObjectDisposedException.ThrowIf(_disposed, this);
            ++_connectGeneration; // supersede any in-flight connect
            CancelConnectLocked(); // and cancel its ensure-reachable/start wait immediately
            CancelRecoveryLocked(); // the user gave up on the guider — stop recovering it
            DisposeGuiderLocked();
            DropOpenFaultsLocked();
            ForgetLostGuidingLocked();
            Interlocked.Increment(ref _userDisconnects);
            _bootWait = false;
            SetStateLocked(EquipmentConnectionState.Disconnected);
        }
        _ = GiveUpLiveViewAsync();
        return Task.FromResult(Accepted("guider.disconnect", idempotencyKey));
    }

    /// <summary>What runs on the rig (ADR 0025); null in benches.</summary>
    internal Func<RigOccupancy?>? Occupancy { get; set; }

    // The Checklist's Guiding step runs: it moves the mount, calibrates, loops and guides itself. Never read under _gate.
    private bool GuidingStepRuns => Occupancy?.Invoke()?.Holders(RigHolding.Mount).Contains(RigOccupancy.GuidingStep) == true;

    public Task<OperationAcceptedDto> StartGuidingAsync(string? idempotencyKey, CancellationToken ct) {
        var guider = RequireConnectedGuider();
        // A start from a panel would guide against the Guiding step's slew. Other routines stay as they are: a paused
        // plan takes guiding from the panel.
        if (GuidingStepRuns) {
            throw new RefusalException(RefusalCatalog.AnotherRoutineRunning, $"Guiding can't be started while {RigOccupancy.GuidingStep} is running.",
                new Dictionary<string, object?> { ["routine"] = RigOccupancy.GuidingStepToken });
        }
        // #2321 — and so does a dark build: guiding would take the camera from it.
        if (DarkBuildRunning) {
            throw GuideDarksService.Refused("Guiding can't be started", DarksPutBackRunning);
        }
        var accepted = Accepted("guider.start", idempotencyKey);
        // Guide pressed by hand gets the same preparation as a run's Start Guiding: the custody module
        // takes the guide camera from any setup holder and clears a stale lease, so the guider does not
        // refuse with "polar-alignment session in progress" (review of #1365).
        // #1589 — and it follows the run's rule for a new calibration: the run goes on with this one after Resume.
        Interlocked.Increment(ref _panelStarts);
        _ = EndPanelStartAsync(RunAndReportAsync(accepted, async () => {
            return (await TryStartGuidingAsync(forceCalibration: false, _noProgress, CancellationToken.None).ConfigureAwait(false)).Started;
        }, ditherGuider: null, startGuider: guider));
        return Task.FromResult(accepted);
    }

    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "Fire-and-forget boundary: a fault in telling the run how the start ended must not become an unobserved task exception. Log-and-recover.")]
    private async Task EndPanelStartAsync(Task<bool> start) {
        var guiding = false;
        try {
            guiding = await start.ConfigureAwait(false);
        } finally {
            Interlocked.Decrement(ref _panelStarts);
        }
        try {
            if (_sequencerResolver?.Invoke() is { } sequencer) {
                await sequencer.PanelGuidingStartEndedAsync(guiding, CancellationToken.None).ConfigureAwait(false);
            }
        } catch (Exception ex) {
            LogRunNotTold(ex);
        }
    }

    [LoggerMessage(Level = LogLevel.Warning, Message = "Could not tell the paused run that guiding was started from the panel")]
    private partial void LogRunNotTold(Exception ex);

    public Task<OperationAcceptedDto> StopGuidingAsync(string? idempotencyKey, CancellationToken ct) {
        // The live view waits for its camera while the guider itself is away: that wait is all there is to stop.
        var guider = LiveViewWaits ? ConnectedGuiderOrNull() : RequireConnectedGuider();
        var accepted = Accepted("guider.stop", idempotencyKey);
        // StopGuiding acts only while guiding, calibrating or lost: a start still looping or on its star
        // (the routine's first steps), or a paused guider (ALP-5018), was skipped, so Stop and Emergency
        // Stop did nothing. The guider's own Stop (stop_capture) ends those; a guider already idle still
        // reports the refusal (#1156).
        _ = RunAndReportAsync(accepted, async () => {
            lock (_gate) {
                ForgetLostGuidingLocked();
            }
            // First, so that no restart of the live view can follow this stop.
            var view = await EndLiveViewWaitAsync().ConfigureAwait(false);
            if (view == LiveViewStop.Waited || guider is null) {
                await GiveUpLiveViewAsync().ConfigureAwait(false);
                return true;
            }
            var endedStart = await EndStartsWaitingForPushAsync(guider).ConfigureAwait(false);
            if (await guider.StopGuiding(CancellationToken.None).ConfigureAwait(false)) {
                return true;
            }
            if (view != LiveViewStop.Starting && guider.State != PhdAppState.LOOPING && guider.State != PhdAppState.SELECTED
                && guider.State != PhdAppState.PAUSED) {
                return endedStart;
            }
            await guider.StopCaptureAsync(CancellationToken.None).ConfigureAwait(false);
            await GiveUpLiveViewAsync().ConfigureAwait(false);
            return true;
        }, ditherGuider: null);
        return Task.FromResult(accepted);
    }

    public Task<OperationAcceptedDto> DitherAsync(double pixels, string? idempotencyKey, CancellationToken ct) {
        var guider = RequireConnectedGuider();
        // PHD2Guider.Dither reads the amplitude from the profile; honor the request's pixels.
        // The REST pixels are main-camera pixels, like the profile's; the guider converts them for its RPC.
        _profileService.ActiveProfile.GuiderSettings.DitherMainPx = pixels;
        PrepareDither(guider);
        var accepted = Accepted("guider.dither", idempotencyKey);
        _ = RunAndReportAsync(accepted, () => guider.Dither(_noProgress, CancellationToken.None), ditherGuider: guider);
        return Task.FromResult(accepted);
    }

    /// <summary>
    /// #1156 — the terminal status behind a guider 202. Start/Stop/Dither used to be
    /// fire-and-forget, so a refused dither (not guiding, RPC error, settle failure or
    /// timeout) looked exactly like a success to the client. Every op now ends in one
    /// <c>guider.operation_complete</c> event carrying the 202's operation id; a dither also
    /// publishes <c>guider.dither_complete</c>, the event the catalog declared for it. A false
    /// from the op is a refusal (its reason is in the guider log; the daemon's settle error
    /// is the one text we have); an exception is a fault with its message.
    /// </summary>
    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "Fire-and-forget boundary: the op's fault becomes the terminal event's error instead of an unobserved task exception.")]
    private async Task<bool> RunAndReportAsync(OperationAcceptedDto accepted, Func<Task<bool>> op, PHD2Guider? ditherGuider, PHD2Guider? startGuider = null) {
        bool ok;
        string? error = null;
        try {
            ok = await Task.Run(op, CancellationToken.None).ConfigureAwait(false);
        } catch (Exception ex) {
            ok = false;
            error = ex.Message;
        }
        if (ditherGuider is not null && ok) {
            // Dither() returns true once the RPC was sent; the settle verdict is read separately.
            error = ditherGuider.LastSettleError;
            ok = error is null;
        } else if (!ok) {
            // A false return is the guider saying no (not guiding, already stopped, RPC refused); a
            // refusal that names its reason (calibrating, paused) keeps it, as the sequencer's path does.
            // #1664 — a failed start carries the guider's own reason (e.g. "Stopped capturing").
            error ??= ditherGuider?.LastSettleError ?? startGuider?.LastStartError ?? "refused";
        }
        await PublishOperationCompleteAsync(accepted, ok, error).ConfigureAwait(false);
        if (ditherGuider is not null) {
            await PublishDitherCompleteAsync(accepted.OperationId, ok, error).ConfigureAwait(false);
        }
        return ok;
    }

    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "WS publish is best-effort; a broadcaster fault is logged, never propagated into the op's continuation.")]
    private async Task PublishOperationCompleteAsync(OperationAcceptedDto accepted, bool ok, string? error) {
        if (_ws is null) {
            return;
        }
        try {
            var payload = new JsonObject {
                ["operation_id"] = accepted.OperationId.ToString(),
                ["operation"] = accepted.OperationType,
                ["ok"] = ok,
            };
            if (error is not null) {
                payload["error"] = error;
            }
            using var doc = JsonDocument.Parse(payload.ToJsonString());
            await _ws.PublishAsync(WsEventCatalog.GuiderOperationComplete, doc.RootElement.Clone(), CancellationToken.None).ConfigureAwait(false);
        } catch (Exception ex) {
            LogGuiderTerminalPublishFailed(ex, accepted.OperationType);
        }
    }

    /// <summary>Also used by the sequencer's dither, which has no operation id.</summary>
    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "WS publish is best-effort; a broadcaster fault is logged, never propagated into the op's continuation.")]
    private async Task PublishDitherCompleteAsync(Guid? operationId, bool ok, string? error) {
        if (_ws is null) {
            return;
        }
        try {
            var payload = new JsonObject { ["ok"] = ok };
            if (operationId is Guid id) {
                payload["operation_id"] = id.ToString();
            }
            if (error is not null) {
                payload["error"] = error;
            }
            using var doc = JsonDocument.Parse(payload.ToJsonString());
            await _ws.PublishAsync(WsEventCatalog.GuiderDitherComplete, doc.RootElement.Clone(), CancellationToken.None).ConfigureAwait(false);
        } catch (Exception ex) {
            LogGuiderTerminalPublishFailed(ex, "guider.dither");
        }
    }

    [LoggerMessage(Level = LogLevel.Warning, Message = "terminal WS event for {Operation} failed to publish")]
    private partial void LogGuiderTerminalPublishFailed(Exception ex, string operation);

    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "Background connect boundary: PHD2Guider.Connect can throw arbitrary socket/IO/protocol exceptions; any escape must surface as the Error state and be contained. Log-and-recover.")]
    private async Task ConnectInBackground(PHD2Guider guider, long generation, bool? knownLocal, CancellationToken ct) {
        try {
            // §63.1: the guider runs as a systemd service. If it isn't reachable yet (e.g. it
            // hasn't finished booting, or is stopped), ask systemd to start it and wait briefly —
            // ARA never spawns the guider itself. Off-systemd (dev/CI) the start is a no-op, so
            // this just probes; the bench's FakeGuider is already listening and passes immediately.
            // ct is cancelled if a newer connect or a disconnect supersedes this attempt.
            var reachable = await EnsureGuiderReachableAsync(knownLocal, ct).ConfigureAwait(false);
            // Bail before the (potentially long, uncancellable) socket connect if a disconnect or a
            // newer connect already superseded us — otherwise this task lingers on the OS connect
            // timeout for an unreachable guider even though its result will be discarded.
            ct.ThrowIfCancellationRequested();
            if (!reachable && EndBootTry(generation)) {
                return; // nothing listens: the next try looks again, and a dial would only log its stack trace
            }
            var tuningAtStart = TuningInProfile();
            var ok = await guider.Connect(CancellationToken.None).ConfigureAwait(false);
            lock (_gate) {
                if (generation != _connectGeneration) {
                    return; // superseded by a newer connect/disconnect
                }
                if (ok && !guider.Connected) {
                    // #1850: the event socket dropped during the post-connect init, while OnConnectionLost
                    // ignored it (state was Connecting). Treat it as the link-down it is, not as Connected.
                    ok = false;
                    HandleLinkDownLocked();
                } else if (ok) {
                    SetStateLocked(EquipmentConnectionState.Connected);
                } else {
                    FailConnectLocked();
                }
            }
            if (ok) {
                var inStep = await SendTuningChangedWhileConnectingAsync(guider, tuningAtStart, ct).ConfigureAwait(false);
                await TakeLinkFailureBackAsync().ConfigureAwait(false);
                await EndLiveViewOfRestartedGuiderAsync(guider).ConfigureAwait(false);
                // #1362 — after the state is Connected and outside this try's failure path: the reconcile
                // contains its own errors and can never turn a good connect into Error.
                ReconcileTask = ReconcileGuideCameraAsync(guider, ct);
                Interlocked.Increment(ref _reconcileStarts);
                await ReconcileTask.ConfigureAwait(false);
                if (inStep) {
                    await RecheckSelectionAsync(ct).ConfigureAwait(false);
                }
            }
        } catch (OperationCanceledException) {
            // Superseded by a newer connect/disconnect — that operation already owns the state;
            // this attempt just stops quietly (not a connect failure).
        } catch (Exception ex) {
            LogConnectFailed(ex);
            lock (_gate) {
                if (generation == _connectGeneration) {
                    FailConnectLocked();
                }
            }
        }
    }

    // Ensure the guider service is up before connecting. If it's already reachable (the normal
    // case — it booted with the Pi), return at once; otherwise ask systemd to start it and poll
    // for it to come up, bounded by a timeout. Off-systemd the start is a no-op, so this degrades
    // to a probe — fine for dev/CI/bench where the guider (or FakeGuider) is started externally.
    private async Task<bool> EnsureGuiderReachableAsync(bool? knownLocal, CancellationToken ct) {
        var settings = _profileService.ActiveProfile.GuiderSettings;
        string host = settings.PHD2ServerHost;
        int port = settings.PHD2ServerPort;
        if (await IsReachableAsync(host, port, ct).ConfigureAwait(false)) {
            return true;
        }
        // IsReachableAsync swallows cancellation as "not reachable", so bail explicitly if the
        // attempt was already superseded — otherwise we'd log + systemctl-start spuriously for a
        // connect that's being torn down. The OCE is handled cleanly in ConnectInBackground.
        ct.ThrowIfCancellationRequested();
        // #1192: the unit the supervisor starts is the LOCAL openastro-guider. A profile that points
        // at a guider on another machine gets no start and no wait — go straight to the connect,
        // which fails into Error (and §63.3 recovery) if that box really is down.
        // #1234: a recovery pass decided locality once; its attempts reuse that verdict.
        var isLocal = knownLocal ?? await IsLocalGuiderHostDecision(host, ct).ConfigureAwait(false);
        if (!isLocal) {
            ct.ThrowIfCancellationRequested();
            LogRemoteHostNoLocalStart(host, port);
            return false;
        }
        LogGuiderNotReachableStarting(host, port);
        // Not awaited: the supervisor logs a refusal, and the wait below goes on either way (systemd may be
        // bringing the unit up by itself).
        _ = _supervisor.RequestStartAsync(ct);
        // Re-probe until the unit comes up, bounded by a ~10s wall-clock deadline (so the worst
        // case is the deadline, not iterations × per-probe-timeout) and cancelled the moment a
        // disconnect/reconnect supersedes this attempt.
        using var deadline = CancellationTokenSource.CreateLinkedTokenSource(ct);
        deadline.CancelAfter(TimeSpan.FromSeconds(10));
        while (!deadline.IsCancellationRequested) {
            try {
                await Task.Delay(TimeSpan.FromMilliseconds(500), deadline.Token).ConfigureAwait(false);
            } catch (OperationCanceledException) {
                // The linked token covers both the supersede (ct) and the 10s deadline. A supersede
                // stops quietly; a deadline-during-delay should still reach the timeout log below.
                if (ct.IsCancellationRequested) {
                    return false;
                }
                break;
            }
            if (await IsReachableAsync(host, port, deadline.Token).ConfigureAwait(false)) {
                return true;
            }
        }
        // Reaching here means the 10s deadline expired (a supersede would have returned from the
        // loop's OCE catch). Log it for ops diagnosis, then fall through and let guider.Connect()
        // fail into the Error state — the §63.3 recovery path handles it from there.
        if (!ct.IsCancellationRequested) {
            LogGuiderStartTimeout(host, port);
        }
        return false;
    }

    private static async Task<bool> IsReachableAsync(string host, int port, CancellationToken ct) {
        using var probe = new TcpClient();
        try {
            using var cts = CancellationTokenSource.CreateLinkedTokenSource(ct);
            cts.CancelAfter(TimeSpan.FromMilliseconds(750));
            await probe.ConnectAsync(host, port, cts.Token).ConfigureAwait(false);
            // ConnectAsync returned without throwing ⇒ connected (reachable). Shut down gracefully
            // (FIN, not the RST a bare Dispose sends) to be polite to a remote guider; a failure to
            // do so doesn't change the reachable verdict.
            try {
                probe.Client?.Shutdown(SocketShutdown.Both);
            } catch (Exception e) when (e is SocketException or ObjectDisposedException) {
                // already closed / disposed by the peer — still reachable
            }
            return true;
        } catch (SocketException) {
            return false; // nothing listening / host unresolved
        } catch (OperationCanceledException) {
            return false; // probe timed out / superseded
        }
    }

    // PHD2 dropped the socket mid-session: surface it as Error so GetAsync stops reporting Connected
    // and RequireConnectedGuider rejects further guide ops until the client reconnects. Guarded on
    // the current guider so a torn-down stale instance's late event can't clobber a newer connect.
    private void OnConnectionLost(object? sender, EventArgs e) {
        lock (_gate) {
            if (ReferenceEquals(sender, _guider) && _state == EquipmentConnectionState.Connected) {
                HandleLinkDownLocked();
            }
        }
    }

    // §42.2: the daemon reported a structured device fault (the guide camera dropped). Unlike a socket
    // drop this leaves the guider LINK up and the daemon may be self-reconnecting, so we do NOT go to
    // Error or start §63.3 process recovery — guiding is simply degraded now, so we run the
    // on_guider_lost policy and stay Connected. We react only to the guide CAMERA: the daemon emits only
    // camera today, and a future non-guiding device (rotator/aux) must not pause the sequence as "guiding
    // lost". (Pairing reconnecting=false / the daemon's silent reconnect-abandonment — guider#66 — with an
    // ARA-side watchdog is a tracked follow-up.)
    private void OnEquipmentFault(object? sender, EquipmentFaultEventArgs e) {
        // Outside _gate: another service's reading. A run the user paused counts too; no sequencer to ask counts as a run.
        var hasRun = _sequencerResolver?.Invoke()?.HasUnfinishedRun != false;
        var stepRuns = GuidingStepRuns;
        lock (_gate) {
            if (ReferenceEquals(sender, _guider) && _state == EquipmentConnectionState.Connected
                    && AffectsGuiding(e.DeviceType)) {
                // #1241 — a repeat drop while the first is still open adds no row of its own.
                // #2169 review — guiding stops with the camera: guided, the light in progress is stopped and
                // guiding restarts (after the camera is back) before the runs resume, as for a link loss.
                // Guided or calibrated by hand, with no run: no run needs that guiding back.
                var guided = hasRun && GuidingOnLocked();
                NoteCameraDropLocked(guidingByHand: !hasRun && GuidingOnLocked(), stepRuns);
                _loopFrameSinceDrop = null; // each drop counts its own frames, a repeat drop too: earlier ones prove nothing
                _cameraLostWhy = GuideCameraLoss.Of(e.Reason, _cameraFault is null ? null : _cameraLostWhy);
                if (_cameraFault is null) {
                    _cameraFault = PublishFaultLocked(EquipmentFaultKind.Disconnected, "equipment_disconnected", f => {
                        if (guided) {
                            _guidedLossFault = f;
                        }
                    });
                    if (_cameraFault is not null) {
                        StartCameraWatchLocked(_cameraFault); // #2169 — frames close it, sequence or not
                    }
                }
            }
        }
    }

    // Caller holds _gate. A disposed service publishes nothing.
    // [opening] sees the fault before the hub's subscribers do (#1589).
    private EquipmentFaultEvent? PublishFaultLocked(EquipmentFaultKind kind, string details, Action<EquipmentFaultEvent>? opening = null) {
        if (_disposed) {
            return null;
        }
        var fault = new EquipmentFaultEvent(DeviceType.Guider, DeviceId: null, DeviceName: "PHD2", kind, details, DateTimeOffset.UtcNow);
        opening?.Invoke(fault);
        _faultSink?.Publish(fault);
        return fault;
    }

    // Caller holds _gate.
    private void RecoverFaultLocked(ref EquipmentFaultEvent? fault) {
        if (fault is not null) {
            _faultSink?.Recovered(fault);
            fault = null;
        }
    }

    // Caller holds _gate. A user disconnect (or the service's dispose) drops the open faults without
    // Recovered: the user disconnect bumps UserDisconnects, and the shared reaction releases its episode by user.
    private void DropOpenFaultsLocked() {
        _linkFault = null;
        _cameraFault = null;
        _starLostReacted = false;
        _starLostFault = null;
        _starLostPausedRuns = [];
        DropDecRunawayFaultLocked();
    }

    // #1191 — the guider reports the lost device back: the camera-drop fault is recovered now, not on
    // the next guider connect (the link never went down).
    private void OnEquipmentReconnected(object? sender, EquipmentReconnectedEventArgs e) {
        lock (_gate) {
            if (_disposed || !ReferenceEquals(sender, _guider) || _state != EquipmentConnectionState.Connected
                    || !AffectsGuiding(e.DeviceType)) {
                return;
            }
            if (_cameraFault is null) { // no open camera-drop fault (an unsolicited or repeated reconnect)
                if (_pushOwed) { // #2439 — with a drop open, its end sends them
                    var token = _shutdownCts.Token;
                    _ = Task.Run(() => PushAgainAfterCameraAsync(token), token);
                }
                return;
            }
            // #2169 rig check — the guider said "camera back" while the camera was still unplugged. The event
            // is only a hint: the fault stays open until real frames come (a guide step, or the check frame
            // the camera watch takes). The hint makes the watch check now instead of after its wait.
            LogCameraReconnected(e.DeviceType);
            _cameraBackHint.TrySetResult();
        }
    }

    // #1871 — the guider's quick reconnect ended without the camera. It goes on trying slowly, so the fault its
    // drop opened stays the only one: it only learns the reason. Its drop was missed (Ara connected in between): the
    // fault opens now. The guider sends this for its camera only; another device is not the guide camera's fault.
    private void OnEquipmentReconnectFailed(object? sender, EquipmentReconnectFailedEventArgs e) {
        lock (_gate) {
            if (_disposed || !ReferenceEquals(sender, _guider) || !AffectsGuiding(e.DeviceType)) {
                return;
            }
            LogCameraNotReconnected(e.Attempts, e.Reason);
            if (_cameraFault is not null) {
                _cameraLostWhy = GuideCameraLoss.Of(e.Reason, _cameraLostWhy);
                return;
            }
        }
        OnEquipmentFault(sender, new EquipmentFaultEventArgs(e.DeviceType, e.Reason, reconnecting: false));
    }

    // Moved from the retired FaultReaction partial: the guider's own notifications.
    private Task NotifyFaultQuietlyAsync(string title, string message) =>
        NotifyQuietlyAsync(NotificationSeverity.Critical, title, message, NotificationConditions.GuiderLink);

    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "Notification store faults must never mask the recovery itself (the §58.7 precedent). Log-and-recover boundary.")]
    private async Task NotifyQuietlyAsync(NotificationSeverity severity, string title, string message, string? condition = null, JsonObject? payload = null) {
        if (_notifications is null) {
            return;
        }
        try {
            await _notifications.CreateAsync(new NotificationDto(
                Id: Guid.NewGuid(),
                PostedUtc: DateTimeOffset.UtcNow,
                Severity: severity,
                Category: NotificationCategory.Equipment,
                Title: title,
                Message: message,
                Read: false,
                Dismissed: false,
                DismissedUtc: null,
                Payload: payload is null ? null : JsonElement.Parse(payload.ToJsonString()),
                RelatedEntityType: condition is null ? null : NotificationConditions.RelatedEntityType,
                RelatedEntityId: condition), CancellationToken.None).ConfigureAwait(false);
        } catch (Exception ex) {
            LogFaultNotifyFailed(ex);
        }
    }

    [LoggerMessage(EventId = 4226, Level = LogLevel.Warning, Message = "§42.2 fault notification post failed (best-effort)")]
    private partial void LogFaultNotifyFailed(Exception exception);

    [LoggerMessage(EventId = 4229, Level = LogLevel.Information, Message = "§42.2 guider reports its {DeviceType} back — the camera-drop fault stays open until real guide frames come (#2169)")]
    private partial void LogCameraReconnected(string deviceType);

    [LoggerMessage(EventId = 4230, Level = LogLevel.Warning, Message = "#1871 the guider did not get its camera back ({Attempts} tries in the last minute; {Reason}); it keeps trying and the camera-drop fault stays open")]
    private partial void LogCameraNotReconnected(int attempts, string reason);

    // The daemon's device-type enum is effectively "camera" today. Treat a missing/blank type as the
    // guide camera (fail toward alerting on the one device we know it emits) and ignore any other named
    // device until per-device guiding impact is modelled.
    private static bool AffectsGuiding(string? deviceType) =>
        string.IsNullOrWhiteSpace(deviceType)
        || deviceType.Equals("camera", StringComparison.OrdinalIgnoreCase);

    // Shared §63.3/§42.2 link-down path: a dead socket (PHD2ConnectionLost) and a
    // wedged-but-connected daemon (the active-poll ping streak, GuiderService.ActivePoll.cs)
    // converge here. Caller holds _gate and has verified the loss belongs to the
    // current guider/session.
    private void HandleLinkDownLocked() {
        // #2169 — read before anything: the reconnect's dispose of this guider forgets that it guided.
        var guided = GuidedUntilTheLinkClosedLocked();
        _reconcileStartsAtLinkLoss = ReconcileStarts;
        _bootWait = false; // the §63.3 recovery below owns it from here
        SetStateLocked(EquipmentConnectionState.Error);
        // §63.3 guider-d: the daemon dropped mid-session — try to recover the process
        // (and, on success, auto-reconnect within the §63.3 grace window).
        BeginRecoveryLocked();
        // §42.2: guiding is gone NOW — any running sequence is shooting unguided, so the shared
        // reaction runs the profile's on_guider_lost plan.
        // #2169 — guided, the light in progress is stopped and guiding restarts before the runs resume.
        // A loss with guiding off leaves an earlier guided loss marked: its episode may still be deciding.
        _linkFault ??= PublishFaultLocked(EquipmentFaultKind.Disconnected, "link_down", f => {
            if (guided) {
                _guidedLossFault = f;
            }
        });
    }

    // Append each guide step's raw RA/Dec error to the bounded RMS window. Guarded on the current
    // guider so a torn-down stale instance's late event can't pollute a newer session's window.
    private void OnGuideStep(object? sender, IGuideStep step) {
        if (step is null) {
            return;
        }
        double pixelScale;
        PHD2Guider guider;
        bool settling;
        lock (_gate) {
            if (!ReferenceEquals(sender, _guider)) {
                return;
            }
            settling = _guider!.Settling;
            // #1749 — settling frames are the dither's own move, not guiding error (the Full UI strip leaves them out).
            if (!_guider!.Settling) {
                AddToRmsWindowLocked(step.RADistanceRaw, step.DECDistanceRaw);
            }
            // #1364 — the live view shows the guide star's SNR and mass from the latest frame.
            if (step is PhdEventGuideStep phd) {
                _latestStarStats = (phd.SNR, phd.StarMass);
            }
            NoteGuideStepLocked(step); // settled guide steps mean the guider has its star: the star-lost watch stands down
            // #2169 — a guide step is a real frame with a star: the guide camera is back for sure.
            RecoverCameraFaultOnFramesLocked();
            guider = _guider!; // non-null: ReferenceEquals(sender, _guider) with a non-null sender
            pixelScale = guider.PixelScale;
        }
        KeepCalibrationOnceGuiding();
        // Every step counts for the frames being exposed, settling ones too: the picture saw them.
        FeedFrameRecordings(step, pixelScale);
        FeedSelfTuner(step, settling, guider.GuidingAssistantActive);
        FeedSettledStepTaps(step, pixelScale, settling, guider.GuidingAssistantActive);
        // #1311 — the first minutes of each guided run also measure the polar alignment residual.
        // Not during the Guiding Assistant: its frames are deliberately uncorrected drift.
        if (!guider.GuidingAssistantActive) {
            FeedPaResidualStep(guider, step);
            FeedDecRunawayStep(guider, step); // #1589 — Dec growing at its maximum pulses stops guiding
        }
        // §63.18 — the Live tab's guide graph is drawn from these, one point per guide frame
        // (the REST status only carries the windowed RMS). Fire-and-forget off the guider's
        // listener thread; a publish fault is logged, never thrown back into the socket reader.
        if (_ws is not null) {
            _ = PublishGuideStepAsync(BuildGuideStepPayload(step, pixelScale > 0 ? pixelScale : null));
        }
    }

    // §63.18 — PHD2's non-step session events (dither / settling / settle done / star lost /
    // calibration + guiding transitions) relayed as guider.event so the client draws PHD2's own
    // graph markers. Same stale-instance guard and fire-and-forget discipline as OnGuideStep.
    private void OnGuiderMarker(object? sender, PhdGuiderMarkerEventArgs marker) {
        if (marker is null) {
            return;
        }
        PHD2Guider guider;
        lock (_gate) {
            if (!ReferenceEquals(sender, _guider)) {
                return;
            }
            guider = _guider!;
        }
        NoteCalibrationMarker(guider, marker.Kind);
        if (marker.Kind == "calibration_complete") {
            // The Checklist's Guiding step: whoever started it, a calibration that completed is tonight's.
            // Off the guider's event thread, and in memory only: a profile write in the middle of a guide start
            // re-hydrates the guider settings under it. The start's own path keeps it in the profile once it guides.
            _ = Task.Run(() => RecordCalibratedTonight(keep: false));
            _ = RecordCalibrationOutcomeQuietlyAsync(failed: false); // #1716: whoever started it, the warning is over
        }
        if (_ws is not null) {
            _ = PublishGuiderEventAsync(BuildGuiderEventPayload(marker));
        }
        if (guider.GuidingAssistantActive) {
            // The assistant's own "guiding" is a drift measurement: not a PA residual (its frames are
            // uncorrected drift, which the estimator would read as a polar error) and not a guided
            // run whose lost star should pause anything. Rig night 2026-10-18 at 22:03: a new PA
            // residual began at the assistant's start and the strip read "Guiding".
            return;
        }
        FeedPaResidualMarker(guider, marker.Kind, marker.Error);
        NoteStarLostMarker(marker.Kind);
        NoteDecRunawayMarker(marker.Kind);
    }

    /// <summary>The <c>guider.event</c> payload: <c>kind</c> plus whichever details the PHD2
    /// message carried (absent fields are omitted, not nulled). Pure for unit tests.</summary>
    internal static JsonObject BuildGuiderEventPayload(PhdGuiderMarkerEventArgs marker) {
        ArgumentNullException.ThrowIfNull(marker);
        var payload = new JsonObject { ["kind"] = marker.Kind };
        void Put(string key, double? v) {
            if (v is double d && double.IsFinite(d)) {
                payload[key] = d;
            }
        }
        Put("dx_px", marker.Dx);
        Put("dy_px", marker.Dy);
        Put("distance_px", marker.Distance);
        Put("time_sec", marker.TimeSec);
        Put("settle_time_sec", marker.SettleTimeSec);
        Put("star_mass", marker.StarMass);
        Put("snr", marker.Snr);
        if (marker.Status is int status) {
            payload["status"] = status;
        }
        if (marker.Frame is int frame) {
            payload["frame"] = frame;
        }
        if (!string.IsNullOrEmpty(marker.Error)) {
            payload["error"] = marker.Error;
        }
        if (!string.IsNullOrEmpty(marker.Direction)) {
            payload["direction"] = marker.Direction;
        }
        if (!string.IsNullOrEmpty(marker.State)) {
            payload["state"] = marker.State;
        }
        return payload;
    }

    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "WS publish is best-effort: a broadcaster fault must never reach the guider's socket listener. Log-and-recover boundary.")]
    private async Task PublishGuiderEventAsync(JsonObject payload) {
        try {
            using var doc = JsonDocument.Parse(payload.ToJsonString());
            await _ws!.PublishAsync(WsEventCatalog.GuiderEvent, doc.RootElement.Clone(), CancellationToken.None).ConfigureAwait(false);
        } catch (Exception ex) {
            LogGuiderEventPublishFailed(ex);
        }
    }

    [LoggerMessage(Level = LogLevel.Warning, Message = "guider.event WS event failed to publish")]
    private partial void LogGuiderEventPublishFailed(Exception ex);

    /// <summary>
    /// The <c>guider.step</c> payload. Raw distances are the guider's star offset in guide-camera
    /// pixels; the arcsec pair is only present once the guider has reported a pixel scale. The
    /// pulse durations keep <see cref="IGuideStep"/>'s sign convention (negative = East / South),
    /// which is what PHD2's own graph plots. Pure, so the shape is unit-tested without a guider.
    /// </summary>
    internal static JsonObject BuildGuideStepPayload(IGuideStep step, double? pixelScaleArcsec) {
        ArgumentNullException.ThrowIfNull(step);
        var payload = new JsonObject {
            ["frame"] = step.Frame,
            ["time_sec"] = step.Time,
            ["ra_raw_px"] = Finite(step.RADistanceRaw),
            ["dec_raw_px"] = Finite(step.DECDistanceRaw),
            ["ra_arcsec"] = pixelScaleArcsec is double s1 ? Finite(step.RADistanceRaw * s1) : null,
            ["dec_arcsec"] = pixelScaleArcsec is double s2 ? Finite(step.DECDistanceRaw * s2) : null,
            ["ra_duration_ms"] = Finite(step.RADuration),
            ["dec_duration_ms"] = Finite(step.DECDuration),
            ["pixel_scale_arcsec"] = pixelScaleArcsec,
        };
        if (step is PhdEventGuideStep phd) {
            payload["star_mass"] = Finite(phd.StarMass);
            payload["snr"] = Finite(phd.SNR);
        }
        return payload;
    }

    // JSON has no NaN/Infinity; a guider that reports one (PHD2 does on a lost star's first
    // frame) must not make the whole event unserializable. Null reads as "no value" client-side.
    private static double? Finite(double v) => double.IsFinite(v) ? v : null;

    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "WS publish is best-effort: a broadcaster fault must never reach the guider's socket listener. Log-and-recover boundary.")]
    private async Task PublishGuideStepAsync(JsonObject payload) {
        try {
            using var doc = JsonDocument.Parse(payload.ToJsonString());
            await _ws!.PublishAsync(WsEventCatalog.GuiderStep, doc.RootElement.Clone(), CancellationToken.None).ConfigureAwait(false);
        } catch (Exception ex) {
            LogGuideStepPublishFailed(ex);
        }
    }

    [LoggerMessage(Level = LogLevel.Warning, Message = "guider.step WS event failed to publish")]
    private partial void LogGuideStepPublishFailed(Exception ex);

    // RMS of the windowed guide errors, in raw pixels, measured around the window's mean as PHD2 does (its RMS is
    // the standard deviation): a steady offset from the lock point is not guiding error. Total = sqrt(varRa + varDec).
    // Null when no steps have arrived yet.
    internal static (double? Total, double? Ra, double? Dec) ComputeRms(IReadOnlyCollection<(double Ra, double Dec)> steps) {
        if (steps.Count == 0) {
            return (null, null, null);
        }
        double sumRa = 0, sumDec = 0;
        foreach (var (ra, dec) in steps) {
            sumRa += ra;
            sumDec += dec;
        }
        var n = steps.Count;
        double meanRa = sumRa / n, meanDec = sumDec / n, varRa = 0, varDec = 0;
        foreach (var (ra, dec) in steps) {
            varRa += (ra - meanRa) * (ra - meanRa);
            varDec += (dec - meanDec) * (dec - meanDec);
        }
        varRa /= n;
        varDec /= n;
        return (Math.Sqrt(varRa + varDec), Math.Sqrt(varRa), Math.Sqrt(varDec));
    }

    // §63 guider-a follow-up — the arcsec twin of a pixel RMS: scaled by the guider's reported
    // pixel scale (arcsec/px), the unit guiding accuracy is conventionally quoted in. A scale of
    // 0 means PHD2 hasn't reported one yet → arcsec unknown (null), never a fake 0″.
    internal static double? RmsArcsec(double? rmsPixels, double pixelScaleArcsecPerPx) =>
        rmsPixels is { } px && pixelScaleArcsecPerPx > 0 ? px * pixelScaleArcsecPerPx : null;

    // internal (not private): the guider-side code (GuiderLiveService, this service's IGuideCapture seam) reaches
    // the connected guider through this, with the connected-or-throw contract the guide ops use. The Polar Align
    // Routine and guide focus no longer call it: they take the IGuideCapture seam (ADR 0016 rule 4).
    internal PHD2Guider RequireConnectedGuider() {
        lock (_gate) {
            ObjectDisposedException.ThrowIf(_disposed, this);
            if (_guider is null || _state != EquipmentConnectionState.Connected) {
                throw new InvalidOperationException("guider is not connected");
            }
            return _guider;
        }
    }

    // What a flip must stop and bring back; Looping and Selected are not a guiding session.
    internal static bool IsGuidingState(string? phdState) => phdState is "Guiding" or "Calibrating" or "LostLock";

    // NINA PhdAppState → §63.2 GuiderStateDto.State token. #1364 item 6 — one guider state everywhere:
    // looping and a selected star are their own states (they used to read "stopped", so the strip said
    // "stopped" while the guide camera was busy and refused a single frame), and a guiding session that
    // is settling after a dither or a start reads "settling". Unknown tokens still read "stopped".
    internal static string MapGuidingState(string? phdState, bool settling = false, bool assistant = false) => phdState switch {
        // The Guiding Assistant runs with corrections off: PHD2 says "Guiding", nothing is guided, and
        // the run must not look guided to the user or to the services below (#1364 ga-side).
        "Guiding" or "Looping" or "Selected" when assistant => "assistant",
        "Calibrating" => "calibrating",
        "Guiding" => settling ? "settling" : "guiding",
        "Paused" => "paused",
        "LostLock" => "star_lost",
        "Looping" => "looping",
        "Selected" => "star_selected",
        _ => "stopped",
    };

    private static OperationAcceptedDto Accepted(string operationType, string? idempotencyKey) =>
        new(OperationId: Guid.NewGuid(),
            OperationType: operationType,
            AcceptedUtc: DateTimeOffset.UtcNow,
            IdempotencyKey: idempotencyKey);

    private void SetStateLocked(EquipmentConnectionState state) {
        _state = state;
        if (state == EquipmentConnectionState.Error) {
            _bootTryFailed = _bootWait;
        }
        if (state == EquipmentConnectionState.Connected) {
            _bootWait = false;
            // §42.5 — a connect is the guider's recovery from a link drop: the hub resolves that row.
            // #2169 — not a camera drop's: the camera may still be unplugged. Only real frames close that one.
            RecoverFaultLocked(ref _linkFault);
            // A star-lost episode stays open across the reconnect (the star may still be lost), but the
            // dispose stopped its probe: re-arm it, or nothing sees a Resume or a clear sky for its runs.
            if (_starLostReacted) {
                ArmStarLostRecoveryLocked(StarLostProbeInterval);
            }
            StartPingLoopLocked();
        } else {
            StopPingLoopLocked();
        }
    }

    private void DisposeGuiderLocked() {
        if (_guider is not null) {
            _guider.PHD2ConnectionLost -= OnConnectionLost;
            _guider.GuideEvent -= OnGuideStep;
            _guider.FrameArrived -= OnGuiderFrame;
            _guider.LoopStopped -= OnLoopStopped;
            _liveViewStarting &= _liveViewRpc.CurrentCount == 0; // a request still under way says itself how it ends
            _guider.MarkerEvent -= OnGuiderMarker;
            _guider.EquipmentFault -= OnEquipmentFault;
            _guider.EquipmentReconnected -= OnEquipmentReconnected;
            _guider.EquipmentReconnectFailed -= OnEquipmentReconnectFailed;
            _guider.SingleFrameComplete -= OnSingleFrame;
            _guider.Disconnect();
            _guider.Dispose();
            _guider = null;
            InStepLocked();
            ResetPaResidual();
            ResetStarLostWatchLocked();
            ResetDecRunawayLocked();
        }
    }

    public void Dispose() {
        lock (_gate) {
            if (_disposed) {
                return;
            }
            _disposed = true;
            _liveViewRpc.Dispose();
            _pushLock.Dispose();
            _twinDeleteLock.Dispose(); // §63.4 — no drain can start past _disposed
            ResetStarLostRecoveryLocked();
            // Cancel + dispose the in-flight recovery pass (if any). RunRecoveryAsync's finally also
            // disposes under the gate; the null-check there makes either order safe, and disposing
            // here satisfies CA2213. No new pass can start — BeginRecoveryLocked checks _disposed.
            CancelRecoveryLocked();
            _recoveryPassCts?.Dispose();
            _recoveryPassCts = null;
            CancelConnectLocked();
            // §63.3 — stop + dispose the liveness-ping timer (CA2213).
            StopPingLoopLocked();
            // Signal any in-flight calibration build to wind down. Its background task observes the
            // token where it can and its finally releases the gate; no new build can start
            // (a build needs a connected guider).
            _shutdownCts.Cancel();
            _shutdownCts.Dispose();
            DisposeGuiderLocked();
            DropOpenFaultsLocked();
        }
    }

    // Cancel + dispose the in-flight background connect's token (its ensure-reachable/systemd-start
    // wait). Void so the synchronous Cancel() doesn't trip CA1849 in the Task-returning callers.
    private void CancelConnectLocked() {
        _connectCts?.Cancel();
        _connectCts?.Dispose();
        _connectCts = null;
    }

    [LoggerMessage(Level = LogLevel.Error, Message = "PHD2 guider connect failed")]
    partial void LogConnectFailed(Exception ex);

    [LoggerMessage(Level = LogLevel.Information, Message = "Guider not reachable at {Host}:{Port} — requesting a systemd start before connecting")]
    partial void LogGuiderNotReachableStarting(string host, int port);

    [LoggerMessage(Level = LogLevel.Warning, Message = "Guider still not reachable at {Host}:{Port} after the start wait")]
    partial void LogGuiderStartTimeout(string host, int port);
}