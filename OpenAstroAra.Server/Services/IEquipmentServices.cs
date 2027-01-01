#region "copyright"

/*
    Copyright (c) 2026 Open Astro and the OpenAstro Ara contributors

    This file is part of OpenAstro Ara (forked from N.I.N.A.).

    This Source Code Form is subject to the terms of the Mozilla Public
    License, v. 2.0. If a copy of the MPL was not distributed with this
    file, You can obtain one at http://mozilla.org/MPL/2.0/.
*/

#endregion "copyright"

using OpenAstroAra.Server.Contracts;
using OpenAstroAra.Server.Contracts.Refusals;

namespace OpenAstroAra.Server.Services;

/// <summary>
/// Service interfaces per PORT_PLAYBOOK.md §8.1 mapping table. Each interface
/// replaces NINA's WPF-thread-affinity mediator with a thread-safe singleton
/// service the daemon can call from any endpoint or hosted worker.
///
/// Phase 6 lands the interfaces + endpoint shells (501 NotImplemented bodies).
/// Implementations come incrementally as each device type's Alpaca wiring lands.
/// </summary>

public interface IEquipmentDiscoveryService {
    Task<IReadOnlyList<DiscoveredDeviceDto>> DiscoverAsync(DeviceType type, bool forceRefresh, CancellationToken ct);

    /// <summary>The same search, which also asks the AlpacaBridge at <paramref name="bridge"/> (<c>host</c> or
    /// <c>host:port</c>); null = the address in the active profile, if it has one.</summary>
    Task<IReadOnlyList<DiscoveredDeviceDto>> DiscoverAsync(DeviceType type, bool forceRefresh, string? bridge, CancellationToken ct) =>
        DiscoverAsync(type, forceRefresh, ct);
}

/// <summary>#1127 — a single-instance equipment service that retains its selected device
/// (<c>GetAsync</c> non-null) even while disconnected. The remembered-selection store and this
/// record can diverge (the wizard's store-only <c>DELETE …/remembered</c> keeps the retained
/// device), and the card's Reconnect names the retained one, so the reconnector falls back to it
/// when nothing is remembered. Null when nothing is retained or the service is disposed.</summary>
public interface IRetainedDeviceSource {
    DiscoveredDeviceDto? RetainedDevice { get; }
}

public interface ICameraService {
    Task<CameraDto?> GetAsync(CancellationToken ct);
    // True when no exposure (sequenced, one-off REST, or live-view frame) holds
    // the shared in-flight gate — storage maintenance must not run otherwise.
    bool IsFreeToCapture(object consumer);
    /// <summary>A sequence frame is still on its way to disk (written in the background, or held after
    /// a failed save): storage maintenance must not move the drive under it.</summary>
    bool HasPendingFrameSaves => false;
    /// <summary>Waits for every frame still being saved in the background, retrying a held one once.
    /// Frames that still can't be saved are dropped (logged with their ids); returns how many. A run
    /// calls this before it ends, so its last frames land in its session.</summary>
    Task<int> FinishPendingSavesAsync() => Task.FromResult(0);
    /// <summary>Why a run must not start for want of somewhere to save its frames — the store drive is
    /// not mounted (<c>storage-unavailable</c>), or the save volume is critically low under an abort/pause policy
    /// (<c>storage-full</c>) — for the caller to throw; null when frames can be saved (and on a host that cannot
    /// tell). The same checks every frame passes before the shutter opens, asked once before the run instead of
    /// failing each frame of it.</summary>
    RefusalException? StoreRefusal() => null;
    Task<OperationAcceptedDto> ConnectAsync(ConnectRequestDto request, string? idempotencyKey, CancellationToken ct);
    Task<OperationAcceptedDto> DisconnectAsync(string? idempotencyKey, CancellationToken ct);

    /// <summary>Drop the retained (selected-but-not-connected) device so <c>GetAsync</c> reads null
    /// (404) again — the card's Remove, the single-instance form of the §45 stuck-device escape
    /// hatch. True when a device was dropped, false when none was retained. Throws
    /// InvalidOperationException (→ 409) while Connecting/Connected: disconnect first, so a removal
    /// on live hardware is always an explicit two-step.</summary>
    Task<bool> ForgetAsync(CancellationToken ct);
    Task<ExposureResponseDto> StartExposureAsync(ExposureRequestDto request, string? idempotencyKey, CancellationToken ct);
    /// <summary>Stop the exposure now. Refused (ADR 0022) as <c>no-camera</c> when not connected, as the cooler, the
    /// readout mode and the start of Live View are.</summary>
    Task AbortExposureAsync(CancellationToken ct);
    Task SetCoolerAsync(bool enabled, double? targetTemperatureC, CancellationToken ct);

    /// <summary>Ara switched the cooler on and nothing has switched it off since, whatever the camera
    /// reports now: Ara switches such a cooler on again when it stops by itself.</summary>
    bool CoolerCommandedOn => false;
    // §25.5.5 — select a readout mode by index into CameraCapabilitiesDto.ReadoutModes.
    Task SetReadoutModeAsync(int modeIndex, CancellationToken ct);
    // §64 Live View: a short-exposure render loop for framing/focus (no catalog write).
    Task StartLiveViewAsync(LiveViewStartRequestDto request, CancellationToken ct);
    // No CancellationToken by design: a stop is unconditional — it always runs to completion (it
    // awaits the loop draining, up to the exposure cap). Omitting the param makes that explicit at
    // every call site rather than handing callers a token that's silently ignored.
    Task StopLiveViewAsync();
    LiveViewStatusDto GetLiveViewStatus();
    // ReadOnlyMemory (not byte[]): the published buffer is shared across readers and must not be
    // mutated; the read-only view makes that explicit without a per-fetch defensive copy.
    (ReadOnlyMemory<byte> Jpeg, long Seq, long SessionId)? GetLiveViewFrame();
}

/// <summary>The mount's motion as its last status read gave it (<see cref="ITelescopeService.MotionReading"/>).</summary>
/// <param name="State">The connected mount's runtime state; null when no mount is connected.</param>
/// <param name="Unknown">A mount is connected, but its last Slewing or Tracking read failed, or none came yet:
/// <paramref name="State"/> then holds a fallback, not an answer. A driver that does not have the read has not failed.</param>
public readonly record struct MountMotionReading(string? State, bool Unknown);

/// <summary>#2503 — whose slew the mount makes, as the routine that sent a GoTo sees it.</summary>
public enum HeldSlewState {
    /// <summary>The mount has not answered this GoTo, or a newer move, yet.</summary>
    Undecided,
    /// <summary>The mount took this GoTo, and no move after it.</summary>
    HasTheMount,
    /// <summary>As <see cref="HasTheMount"/>, but the GoTo got no answer, or an error that is no refusal: the mount may not have taken it.</summary>
    MayHaveTheMount,
    /// <summary>The mount refused this GoTo, or it was dropped before it was sent.</summary>
    NotTaken,
    /// <summary>A newer move (a plan's, a Center's) reached the mount, or may have. The direction pad does not count: a slew may go on under it.</summary>
    Replaced,
    /// <summary>The mount was stopped since.</summary>
    Stopped,
}

/// <summary>#2503 — the GoTo of <see cref="ITelescopeService.SlewWhileHoldingAsync"/>.</summary>
public interface IHeldSlew {
    HeldSlewState State { get; }
    /// <summary>Takes the GoTo back if it was not sent, and aborts its slew if it has the mount, or may have it. In every other
    /// state it sends nothing. While the state is <see cref="HeldSlewState.Undecided"/> it waits, with no limit of its own: a
    /// driver that answers a move only at its end holds it up that long. A Stop Mount ends the wait.</summary>
    /// <param name="takenOver">Canceled once a stop ladder takes the mount, before or during the wait: the abort then goes out
    /// at once, whoever's slew the mount makes. The ladder parks or stops the mount next.</param>
    Task AbortAsync(string reason, CancellationToken takenOver);
}

/// <summary>The mount. #2066 — it is the daemon's <see cref="IMountMotionControl"/>: a routine that drives the motors itself
/// (Polar Align) takes that seam, never this interface.</summary>
public interface ITelescopeService : IMountMotionControl {
    /// <summary>#1710 — keep the profile's site out of the mount while a profile switch swaps the devices; dispose when they are done.</summary>
    IDisposable? HoldSiteFollow() => null;

    /// <summary>2026-12-03 — tracking=true reads since the last mount command's grace window ended. A
    /// re-enable counts as working only once these come: for 2 s after a tracking write AlpacaBridge
    /// answers with the value it was just given, whatever the mount does.</summary>
    int TrackingConfirmedTicks => 0;

    /// <summary>2026-12-03 review — tracking=false reads that did not throw, since the last mount command's
    /// grace window ended, on a mount neither slewing nor parked. A failed read (a link blip) leaves it as it
    /// is, so a stop is held only on real answers.</summary>
    int TrackingOffTicks => 0;

    /// <summary>2026-12-03 review — counts the mount commands the tracking watch was told of (tracking, park,
    /// home, slew, axis move, Stop Mount). A recovery that turns tracking back on stops when it moves by
    /// anything but its own writes: the user took the mount over.</summary>
    long TrackingCommandGeneration => 0;

    /// <summary>2026-12-03 — the user's Resume: a tracking loss the watch already reported may be reported
    /// again, so a mount still stopped after the Resume is caught again.</summary>
    void RearmTrackingWatch() { }

    /// <summary>2026-12-03 — the mount's hour angle in hours (-12..12, negative = east; null when unknown)
    /// and the latest Ara may flip, in minutes past the meridian.</summary>
    (double? HourAngleHours, double FlipMaxMinutesAfterMeridian) TrackingStopPosition() => (null, 10);

    Task<TelescopeDto?> GetAsync(CancellationToken ct);
    /// <summary>What the last status read says of the mount's motion, for <c>GET /server/busy</c>. No device call.</summary>
    MountMotionReading MotionReading { get; }
    Task<OperationAcceptedDto> ConnectAsync(ConnectRequestDto request, string? idempotencyKey, CancellationToken ct);
    Task<OperationAcceptedDto> DisconnectAsync(string? idempotencyKey, CancellationToken ct);

    /// <summary>Drop the retained (selected-but-not-connected) device so <c>GetAsync</c> reads null
    /// (404) again — the card's Remove, the single-instance form of the §45 stuck-device escape
    /// hatch. True when a device was dropped, false when none was retained. Throws
    /// InvalidOperationException (→ 409) while Connecting/Connected: disconnect first, so a removal
    /// on live hardware is always an explicit two-step.</summary>
    Task<bool> ForgetAsync(CancellationToken ct);
    Task<OperationAcceptedDto> SlewAsync(SlewRequestDto request, string? idempotencyKey, CancellationToken ct);
    /// <summary>A person's GoTo that <paramref name="holder"/> (its <see cref="RigOccupancy"/> name) sends while it holds the
    /// mount itself: the Guiding step's move to the tuning spot. Every rule of <see cref="SlewAsync"/> binds it, but its own
    /// hold of the mount does not refuse it; any other holder does, and no <c>force</c> gets past one. The answer says what
    /// becomes of it, and stops it.</summary>
    Task<IHeldSlew> SlewWhileHoldingAsync(SlewRequestDto request, string holder, CancellationToken ct);
    /// <summary>#2503 — throws the refusal that <see cref="SlewWhileHoldingAsync"/> would get now because something other than
    /// <paramref name="holder"/> holds the mount: a routine asks before it starts.</summary>
    void ThrowIfMountHeld(string holder);
    /// <summary>The park that never yields to the mount's motion owner: the safety and fault parks call it (they end Polar
    /// Align through its takeover first). #2066 — the user's park is <see cref="ParkUnlessMotionOwnedAsync"/>.</summary>
    Task<OperationAcceptedDto> ParkAsync(ParkRequestDto request, string? idempotencyKey, CancellationToken ct);

    /// <summary>#2066 (ARA-2) — the user's park (<c>POST /park</c>): as <see cref="ParkAsync"/>, but counted in the motion
    /// dispatch as a REST GoTo is. Refused (<c>polar-align-moving-mount</c>) when a routine took the mount's motion owner
    /// during its checks, and while it is on its way no routine can take the owner.</summary>
    Task<OperationAcceptedDto> ParkUnlessMotionOwnedAsync(ParkRequestDto request, string? idempotencyKey, CancellationToken ct);
    Task<OperationAcceptedDto> UnparkAsync(string? idempotencyKey, CancellationToken ct);
    /// <summary>The user's Find Home (<c>POST /home</c>; nothing else calls it). #2066 (ARA-2) — counted in the motion dispatch
    /// as <see cref="ParkUnlessMotionOwnedAsync"/> is.</summary>
    Task<OperationAcceptedDto> FindHomeAsync(string? idempotencyKey, CancellationToken ct);
    Task SetTrackingAsync(bool enabled, CancellationToken ct);

    /// <summary>#1649 — set the drive rate (an ASCOM DriveRate name). Throws InvalidOperationException
    /// when not connected or when the mount doesn't list the rate.</summary>
    Task SetTrackingRateAsync(string rate, CancellationToken ct);

    /// <summary>Start (rate != 0) or stop (rate 0) constant-rate motion on one mount axis
    /// (0 = primary/RA-Az, 1 = secondary/Dec-Alt). CONTRACT: the underlying device call MUST run
    /// to completion regardless of <paramref name="ct"/> — a cancelled request must never leave the
    /// mount running. Implementations therefore treat the stop as unconditional (the request token
    /// is intentionally not honored); a future implementor wiring <paramref name="ct"/> into the
    /// device call would break that safety invariant. #1649 — a non-zero rate with
    /// <paramref name="leaseMs"/> (clamped to 250–5000) is stopped by the service itself when no
    /// renewal arrives within the lease; null keeps the move running until a stop.</summary>
    Task MoveAxisAsync(int axis, double rate, int? leaseMs, CancellationToken ct);
    Task AbortSlewAsync(CancellationToken ct);

    /// <summary><see cref="AbortSlewAsync(CancellationToken)"/> with the caller named in the abort's log line and its
    /// <c>slew_aborted</c> event (<c>user_request</c> for Stop Mount; <c>polar_align</c> for the routine's own stop).
    /// Like it, the abort reaches the driver even when <paramref name="ct"/> is already cancelled.</summary>
    Task IMountMotionControl.AbortSlewAsync(string reason, CancellationToken ct) => AbortSlewAsync(ct);

    /// <summary>The mount's Slewing read from the driver now, not the 2 s refresh; null when not connected or the read
    /// fails. A routine that stops the mount confirms the stop on it.</summary>
    Task<bool?> ReadSlewingNowAsync(CancellationToken ct) => Task.FromResult<bool?>(null);

    /// <summary>#1901 — whether the mount stands still in its park, read from the driver now; null when not connected or a
    /// read fails. A dome closes only on true.</summary>
    Task<bool?> ReadParkedNowAsync(CancellationToken ct) => Task.FromResult<bool?>(null);

    /// <summary>The Guiding step: the mount's guide rates as fractions of the sidereal rate, and whether the mount lets Ara
    /// set them; null when not connected or the mount does not say.</summary>
    Task<(double Ra, double Dec, bool CanSet)?> ReadGuideRatesAsync(CancellationToken ct) =>
        Task.FromResult<(double Ra, double Dec, bool CanSet)?>(null);

    /// <summary>The Guiding step: set both guide rates to <paramref name="siderealFraction"/> × sidereal. False when not
    /// connected, the mount does not allow it, or the write failed.</summary>
    Task<bool> SetGuideRatesAsync(double siderealFraction, CancellationToken ct) => Task.FromResult(false);

    /// <summary>The mount's RA (hours) and Dec (degrees) read from the driver now, not the 2 s refresh, in the
    /// mount's own frame (<see cref="OpenAstroAra.Equipment.Interfaces.Mediator.ITelescopeMediator.GetCurrentPosition"/>'s);
    /// null when not connected or the read fails. Polar Align reads <see cref="IMountMotionControl.ReadNowAsync"/>.</summary>
    Task<(double RaHours, double DecDegrees)?> ReadPointingNowAsync(CancellationToken ct) =>
        Task.FromResult<(double RaHours, double DecDegrees)?>(null);

    /// <summary>#2066 — count a stop in <see cref="IMountMotionControl.AbortEpoch"/> without sending the mount anything: Emergency Stop's first
    /// step, before any of its rungs. Every routine and queued GoTo or Park that read the count before treats it as a stop:
    /// a leased motor renewal is refused (its lease then runs out and stops the axis), and Polar Align fails its run.</summary>
    void FenceMotion(string reason) { }

    /// <summary><see cref="MoveAxisAsync(int, double, int?, CancellationToken)"/>, refused (InvalidOperationException,
    /// nothing reaches the driver) when a non-zero <paramref name="rate"/> would start the motor after an abort that
    /// came since <paramref name="unlessAbortedSince"/> (an <see cref="IMountMotionControl.AbortEpoch"/> reading): a
    /// routine's lease renewal must never restart a motor the user just stopped.</summary>
    Task IMountMotionControl.MoveAxisAsync(int axis, double rate, int? leaseMs, long? unlessAbortedSince, CancellationToken ct) =>
        MoveAxisAsync(axis, rate, leaseMs, ct);

    /// <summary>#2070 — the user says the mount is physically at Home: the position is trusted again.
    /// Throws InvalidOperationException when the mount is not connected or does not report AtHome now.</summary>
    Task ConfirmHomeAsync(CancellationToken ct) => Task.CompletedTask;

    /// <summary>#2066, #2065 (ARA-10) — a routine that drove the motors marks the mount's position unverified with
    /// <paramref name="reason"/> (<c>stop_unconfirmed</c>): its stop was not confirmed, or the mount reconnected while it
    /// ran. GoTo, Park and polar alignment are then refused, as after a power loss, until a Home search ends at Home
    /// (#2173, for the unconfirmed-stop reason only, or for any reason on a mount whose driver says its FindHome is a sensor search; <see cref="MountPoseTrust.HomeSearchMayTrust"/>) or <see cref="ConfirmHomeAsync"/>; the flag is kept per device across reconnects and restarts. Never throws.</summary>
    void MarkPositionUnverified(string reason) { }

    /// <summary>#2173 — how many Ara mount commands and axis moves the position trust has been told of: the plate-solve
    /// check reads it before its exposure and trusts nothing when it changed by the trust.</summary>
    long PoseCommandCount => 0;

    /// <summary>#2173 — the connected mount's device id (the one its trust is kept under), or null when not connected.</summary>
    string? PoseDeviceId => null;

    /// <summary>#2173 — a plate solve that moved nothing agreed with the mount's reported position and pier side: the
    /// position is trusted again for every reason, logged, persisted and pushed. Refused (null) when the mount session
    /// is no longer <paramref name="sessionEpoch"/> or an Ara command came since <paramref name="commandCount"/> was read;
    /// otherwise the reason it cleared (empty when it was already trusted). <paramref name="decDeg"/> is the read Dec.</summary>
    string? TrustPositionBySolve(long sessionEpoch, long commandCount, double decDeg) => null;

    /// <summary>#2173 — the user's one-tap Sync after a plate-solve mismatch, to <paramref name="sky"/>: the existing
    /// mediator Sync (the motion owner, the parked mount, the mount clock, the coordinate system and range guards
    /// apply). False when it was refused or failed.</summary>
    Task<bool> SyncForPoseCheckAsync(OpenAstroAra.Astrometry.Coordinates sky, CancellationToken ct) => Task.FromResult(false);
}

public interface IFocuserService {
    Task<FocuserDto?> GetAsync(CancellationToken ct);
    Task<OperationAcceptedDto> ConnectAsync(ConnectRequestDto request, string? idempotencyKey, CancellationToken ct);
    Task<OperationAcceptedDto> DisconnectAsync(string? idempotencyKey, CancellationToken ct);

    /// <summary>Drop the retained (selected-but-not-connected) device so <c>GetAsync</c> reads null
    /// (404) again — the card's Remove, the single-instance form of the §45 stuck-device escape
    /// hatch. True when a device was dropped, false when none was retained. Throws
    /// InvalidOperationException (→ 409) while Connecting/Connected: disconnect first, so a removal
    /// on live hardware is always an explicit two-step.</summary>
    Task<bool> ForgetAsync(CancellationToken ct);
    /// <summary>Move the focuser. Refused (ADR 0022) as <c>focuser-not-connected</c> when not connected, as every
    /// focuser command below is.</summary>
    Task<OperationAcceptedDto> MoveAsync(FocuserMoveRequestDto request, string? idempotencyKey, CancellationToken ct);
    /// <summary>#1542: stop a focuser move now, the same panic-stop shape as the rotator, and a run of the driver's
    /// travel calibration. A move that has not reached the driver yet is not sent any more. Refused (ADR 0022) as
    /// <c>focuser-cannot-stop</c> when the driver has no stop.</summary>
    Task<OperationAcceptedDto> HaltAsync(string? idempotencyKey, CancellationToken ct);

    /// <summary>#2500 — the focuser's step of Emergency Stop: the same stop. True: it moved and took the stop. False: it
    /// stands still, is not connected or its driver has no stop. Throws when it may still move. Blocks until the driver
    /// has answered.</summary>
    bool StopForEmergency();

    /// <summary>Make where the focuser is now 0; it doesn't move. Throws InvalidOperationException (→ 409)
    /// when moving or calibrating, or when the driver offers no SetZero.</summary>
    Task<OperationAcceptedDto> SetZeroAsync(string? idempotencyKey, CancellationToken ct);

    /// <summary>Start the driver's travel calibration (it runs to both stops); the runtime's
    /// <c>Calibration</c> reads "calibrating" until it ends. Throws as <see cref="SetZeroAsync"/>.</summary>
    Task<OperationAcceptedDto> CalibrateAsync(string? idempotencyKey, CancellationToken ct);

    /// <summary>Stop a travel calibration. Throws when the driver can't calibrate.</summary>
    Task<OperationAcceptedDto> AbortCalibrationAsync(string? idempotencyKey, CancellationToken ct);
}

public interface IFilterWheelService {
    Task<FilterWheelDto?> GetAsync(CancellationToken ct);
    Task<OperationAcceptedDto> ConnectAsync(ConnectRequestDto request, string? idempotencyKey, CancellationToken ct);
    Task<OperationAcceptedDto> DisconnectAsync(string? idempotencyKey, CancellationToken ct);

    /// <summary>Drop the retained (selected-but-not-connected) device so <c>GetAsync</c> reads null
    /// (404) again — the card's Remove, the single-instance form of the §45 stuck-device escape
    /// hatch. True when a device was dropped, false when none was retained. Throws
    /// InvalidOperationException (→ 409) while Connecting/Connected: disconnect first, so a removal
    /// on live hardware is always an explicit two-step.</summary>
    Task<bool> ForgetAsync(CancellationToken ct);
    Task<OperationAcceptedDto> ChangeFilterAsync(FilterChangeRequestDto request, string? idempotencyKey, CancellationToken ct);
}

public interface IRotatorService {
    Task<RotatorDto?> GetAsync(CancellationToken ct);
    Task<OperationAcceptedDto> ConnectAsync(ConnectRequestDto request, string? idempotencyKey, CancellationToken ct);
    Task<OperationAcceptedDto> DisconnectAsync(string? idempotencyKey, CancellationToken ct);

    /// <summary>Drop the retained (selected-but-not-connected) device so <c>GetAsync</c> reads null
    /// (404) again — the card's Remove, the single-instance form of the §45 stuck-device escape
    /// hatch. True when a device was dropped, false when none was retained. Throws
    /// InvalidOperationException (→ 409) while Connecting/Connected: disconnect first, so a removal
    /// on live hardware is always an explicit two-step.</summary>
    Task<bool> ForgetAsync(CancellationToken ct);
    Task<OperationAcceptedDto> MoveAsync(RotatorMoveRequestDto request, string? idempotencyKey, CancellationToken ct);
    Task<OperationAcceptedDto> SetReverseAsync(RotatorReverseRequestDto request, string? idempotencyKey, CancellationToken ct);
    Task<OperationAcceptedDto> SyncAsync(RotatorSyncRequestDto request, string? idempotencyKey, CancellationToken ct);
    /// <summary>Stop the rotator where it is (ASCOM <c>Halt</c>). Awaited, so the 202 means the
    /// stop reached the driver. Refused (ADR 0022) as <c>rotator-not-connected</c> when not connected, as
    /// every other rotator command is.</summary>
    Task<OperationAcceptedDto> HaltAsync(string? idempotencyKey, CancellationToken ct);
}

public interface IDomeService {
    Task<DomeDto?> GetAsync(CancellationToken ct);
    Task<OperationAcceptedDto> ConnectAsync(ConnectRequestDto request, string? idempotencyKey, CancellationToken ct);
    Task<OperationAcceptedDto> DisconnectAsync(string? idempotencyKey, CancellationToken ct);

    /// <summary>#1689 — the profile switch's disconnect: the store already holds the new profile's dome block,
    /// so its "Follow the mount" is left as saved (DisconnectAsync would turn it off).</summary>
    Task<OperationAcceptedDto> DisconnectForProfileSwitchAsync(CancellationToken ct) => DisconnectAsync(null, ct);

    /// <summary>Drop the retained (selected-but-not-connected) device so <c>GetAsync</c> reads null
    /// (404) again — the card's Remove, the single-instance form of the §45 stuck-device escape
    /// hatch. True when a device was dropped, false when none was retained. Throws
    /// InvalidOperationException (→ 409) while Connecting/Connected: disconnect first, so a removal
    /// on live hardware is always an explicit two-step.</summary>
    Task<bool> ForgetAsync(CancellationToken ct);
    // Every command below is refused (ADR 0022) as dome-not-connected when no dome is connected.
    Task<OperationAcceptedDto> SlewAsync(DomeSlewRequestDto request, string? idempotencyKey, CancellationToken ct);
    Task<OperationAcceptedDto> ParkAsync(string? idempotencyKey, CancellationToken ct);
    Task<OperationAcceptedDto> OpenShutterAsync(string? idempotencyKey, CancellationToken ct);
    Task<OperationAcceptedDto> CloseShutterAsync(string? idempotencyKey, CancellationToken ct);
    // §25.5.5 — the remaining Alpaca dome motions (caps for all four were already in DomeCapabilitiesDto).
    Task<OperationAcceptedDto> FindHomeAsync(string? idempotencyKey, CancellationToken ct);
    Task<OperationAcceptedDto> AbortSlewAsync(string? idempotencyKey, CancellationToken ct);
    Task<OperationAcceptedDto> SetParkAsync(string? idempotencyKey, CancellationToken ct);
    Task<OperationAcceptedDto> SyncToAzimuthAsync(DomeSlewRequestDto request, string? idempotencyKey, CancellationToken ct);

    /// <summary>#1689 — turn "the dome follows the mount" on or off; returns the resulting state.
    /// Throws InvalidOperationException (→ 409) with the reason when it cannot be turned on for another cause than a dome
    /// that is not connected.</summary>
    Task<bool> SetFollowingAsync(bool enabled, CancellationToken ct);
}

public interface ISwitchService {
    // Multi-instance: switches are addressed by their Alpaca UniqueId (the {id} in
    // /api/v1/equipment/switch/{id}) — NOT the AlpacaDeviceNumber, which is only unique within a
    // single Alpaca host. Two hubs on different hosts are both "device 0"; keying by number made
    // the second connect evict the first (#multi-switch collision). GetAllAsync lists every
    // connected/known switch.
    Task<IReadOnlyList<SwitchDto>> GetAllAsync(CancellationToken ct);
    Task<SwitchDto?> GetAsync(string deviceId, CancellationToken ct);

    /// <summary>The discovery record a KNOWN switch was connected from (its Alpaca host, port and
    /// device number), for <c>GET /driver/switch/{id}</c>; null for an unknown id.</summary>
    DiscoveredDeviceDto? GetDevice(string deviceId);
    Task<OperationAcceptedDto> ConnectAsync(ConnectRequestDto request, string? idempotencyKey, CancellationToken ct);
    Task<OperationAcceptedDto> DisconnectAsync(string deviceId, string? idempotencyKey, CancellationToken ct);
    Task SetValueAsync(string deviceId, SwitchValueRequestDto request, CancellationToken ct);

    /// <summary>Drop a NON-connected switch from the known list (the stuck-device escape hatch: a
    /// dead/duplicate switch otherwise stays listed until a daemon restart). True when removed,
    /// false for an unknown id; throws InvalidOperationException (→ 409) for a Connected switch —
    /// disconnect it first so a removal is always an explicit two-step on live hardware.</summary>
    Task<bool> RemoveAsync(string deviceId, CancellationToken ct);

    /// <summary>Reconnect a KNOWN switch by id — the per-card Connect after a Disconnect (or an
    /// Error) — from the endpoint the registry already holds, so the client needs neither a
    /// rediscovery nor the device's host/port (the <c>SwitchDto</c> carries neither). Null for an
    /// unknown id (→ 404: removed, or never connected this daemon session — use <c>/connect</c>).
    /// Idempotent for a switch that is already Connecting/Connected, like <see cref="ConnectAsync"/>.</summary>
    Task<OperationAcceptedDto?> ReconnectAsync(string deviceId, string? idempotencyKey, CancellationToken ct);
}

public interface IObservingConditionsService {
    Task<ObservingConditionsDto?> GetAsync(CancellationToken ct);

    /// <summary>The station said at the last read that it does not have this sensor (its Alpaca name). False for one that
    /// fails, and before the first read: GetAsync gives no number for those either.</summary>
    bool Lacks(string sensor);

    Task<OperationAcceptedDto> ConnectAsync(ConnectRequestDto request, string? idempotencyKey, CancellationToken ct);
    Task<OperationAcceptedDto> DisconnectAsync(string? idempotencyKey, CancellationToken ct);

    /// <summary>Drop the retained (selected-but-not-connected) device so <c>GetAsync</c> reads null
    /// (404) again — the card's Remove, the single-instance form of the §45 stuck-device escape
    /// hatch. True when a device was dropped, false when none was retained. Throws
    /// InvalidOperationException (→ 409) while Connecting/Connected: disconnect first, so a removal
    /// on live hardware is always an explicit two-step.</summary>
    Task<bool> ForgetAsync(CancellationToken ct);
}

public interface ISafetyMonitorService {
    Task<SafetyMonitorDto?> GetAsync(CancellationToken ct);
    Task<OperationAcceptedDto> ConnectAsync(ConnectRequestDto request, string? idempotencyKey, CancellationToken ct);
    Task<OperationAcceptedDto> DisconnectAsync(string? idempotencyKey, CancellationToken ct);

    /// <summary>Drop the retained (selected-but-not-connected) device so <c>GetAsync</c> reads null
    /// (404) again — the card's Remove, the single-instance form of the §45 stuck-device escape
    /// hatch. True when a device was dropped, false when none was retained. Throws
    /// InvalidOperationException (→ 409) while Connecting/Connected: disconnect first, so a removal
    /// on live hardware is always an explicit two-step.</summary>
    Task<bool> ForgetAsync(CancellationToken ct);
}

public interface IFlatDeviceService {
    Task<FlatDeviceDto?> GetAsync(CancellationToken ct);
    Task<OperationAcceptedDto> ConnectAsync(ConnectRequestDto request, string? idempotencyKey, CancellationToken ct);
    Task<OperationAcceptedDto> DisconnectAsync(string? idempotencyKey, CancellationToken ct);

    /// <summary>Drop the retained (selected-but-not-connected) device so <c>GetAsync</c> reads null
    /// (404) again — the card's Remove, the single-instance form of the §45 stuck-device escape
    /// hatch. True when a device was dropped, false when none was retained. Throws
    /// InvalidOperationException (→ 409) while Connecting/Connected: disconnect first, so a removal
    /// on live hardware is always an explicit two-step.</summary>
    Task<bool> ForgetAsync(CancellationToken ct);
    /// <summary>Change the cover, the light or the brightness. Refused (ADR 0022) as <c>flat-panel-not-connected</c> when
    /// not connected.</summary>
    Task<OperationAcceptedDto> ApplyFlatPanelAsync(FlatPanelRequestDto request, string? idempotencyKey, CancellationToken ct);
    /// <summary>#2500 — stop the cover where it is (ASCOM <c>HaltCover</c>). Awaited, so the 202 means that the stop reached
    /// the driver. A cover command that has not reached the driver yet is not sent any more, and a light that waited for
    /// the cover stays off. Refused (ADR 0022) as <c>flat-panel-not-connected</c>, or as <c>flat-cover-cannot-stop</c>
    /// when the driver has no stop.</summary>
    Task<OperationAcceptedDto> HaltCoverAsync(string? idempotencyKey, CancellationToken ct);
    /// <summary>#2500 — the cover's step of Emergency Stop: the same stop, for a cover that does not stand open or closed.
    /// True: it took the stop. False: it stands still, there is none, it is not connected or cannot be stopped. Throws when
    /// it may still move. Blocks until the driver has answered.</summary>
    bool StopCoverForEmergency();
}

public interface IGuiderService {
    Task<GuiderDto?> GetAsync(CancellationToken ct);
    /// <summary>The connected guider's version from its handshake (OpenAstro Guider or PHD2), or null when
    /// it isn't connected or didn't say.</summary>
    string? GuiderVersion => null;
    /// <summary>§36.10 — the guide camera's frame size from the connected guider, or null when the guider or
    /// its camera is not connected (the profile never holds it; polar alignment reads the same RPC).</summary>
    Task<(int Width, int Height)?> TryGetGuideFrameSizeAsync(CancellationToken ct);
    /// <summary>The connected guider's camera pixel size (µm, from its Alpaca driver) and the guider's
    /// pixel scale at 1x binning (″/px), or null when it isn't connected or either is unknown.</summary>
    Task<(double PixelSizeUm, double PixelScaleArcsec)?> TryGetGuideOpticsAsync(CancellationToken ct) =>
        Task.FromResult<(double, double)?>(null);
    /// <summary>The camera the connected guider has open, or null when it isn't connected or has none.</summary>
    Task<string?> TryGetGuideCameraNameAsync(CancellationToken ct) => Task.FromResult<string?>(null);
    Task<OperationAcceptedDto> ConnectAsync(GuiderConnectRequestDto request, string? idempotencyKey, CancellationToken ct);
    Task<OperationAcceptedDto> DisconnectAsync(string? idempotencyKey, CancellationToken ct);
    Task<OperationAcceptedDto> StartGuidingAsync(string? idempotencyKey, CancellationToken ct);
    Task<OperationAcceptedDto> StopGuidingAsync(string? idempotencyKey, CancellationToken ct);
    Task<OperationAcceptedDto> DitherAsync(double pixels, string? idempotencyKey, CancellationToken ct);

    /// <summary>§63.6 — dispatch a defect-map (bad-pixel) build (202-Accepted; shares the single calibration-build
    /// gate with the dark-library build, <see cref="GuideDarksService"/>). Validates synchronously; throws on a bad request or a disconnected
    /// guider before accepting.</summary>
    Task<OperationAcceptedDto> BuildDefectMapDarksAsync(BuildDefectMapDarksRequestDto request, string? idempotencyKey, CancellationToken ct);

    /// <summary>§63.6 — read the guider's calibration-files status. Returns null when no guider is connected.</summary>
    Task<CalibrationFilesStatusDto?> GetCalibrationFilesStatusAsync(CancellationToken ct);

    /// <summary>#2502 — the calibration build that runs now, one of <see cref="CalibrationBuilds"/>.</summary>
    string CalibrationBuildNow => CalibrationBuilds.None;

    /// <summary>§63.6 — enable/disable dark subtraction; returns the updated calibration status. Throws when
    /// disconnected (→ 409) or when the daemon rejects the toggle (→ 422).</summary>
    Task<CalibrationFilesStatusDto> SetDarkLibraryEnabledAsync(bool enabled, CancellationToken ct);

    /// <summary>§63.6 — enable/disable bad-pixel (defect-map) correction; returns the updated calibration status.</summary>
    Task<CalibrationFilesStatusDto> SetDefectMapEnabledAsync(bool enabled, CancellationToken ct);

    /// <summary>§63.17 — read the daemon's per-slot equipment choices (camera / mount / aux-mount / AO /
    /// rotator device names). Returns null when no guider is connected.</summary>
    Task<GuiderEquipmentChoicesDto?> GetEquipmentChoicesAsync(CancellationToken ct);

    /// <summary>§63.20 — read a camera's sensor pixel size (µm) from its Alpaca driver via the daemon.
    /// Null when no guider is connected OR the camera is unreachable / reports no usable size (best-effort
    /// picker assist). Omitted params fall back to the daemon profile's stored Alpaca camera.</summary>
    Task<GuiderCameraPixelSizeResponseDto> GetAlpacaCameraPixelSizeAsync(string? host, int? port, int? deviceNumber, CancellationToken ct);

    /// <summary>§63.17 — daemon-side Alpaca network discovery (blocking for roughly queries × timeout).
    /// Throws ArgumentOutOfRangeException on out-of-range parameters (→ 400), InvalidOperationException when
    /// disconnected (→ 409), and GuiderRpcException when the daemon rejects the sweep (→ 422, e.g. a build
    /// without Alpaca support).</summary>
    Task<GuiderAlpacaDiscoveryDto> DiscoverAlpacaServersAsync(DiscoverAlpacaServersRequestDto request, CancellationToken ct);

    /// <summary>§63.17 — request a systemd restart of the guider unit (fire-and-forget 202; §63.3 recovery
    /// reports the outcome through the guider connection status). Never requires a connected guider — a manual restart is most
    /// useful when the daemon is hung. A restart that systemd refuses is told in a notification (#1185).</summary>
    Task<OperationAcceptedDto> RestartGuiderAsync(string? idempotencyKey, CancellationToken ct);

    /// <summary>§63.17 — delete the stored calibration files (dark library and/or defect map); returns the
    /// updated status. Disconnected → InvalidOperationException (409); both flags false → ArgumentException
    /// (400); daemon rejection → GuiderRpcException (422).</summary>
    Task<CalibrationFilesStatusDto> DeleteCalibrationFilesAsync(bool deleteDarkLibrary, bool deleteDefectMap, CancellationToken ct);

    /// <summary>§63.17 — on-demand re-push of the §63.5 engine config + equipment selections to the daemon
    /// (runs to completion before the accept returns, then emits <c>guider.profile_pushed</c>). Throws
    /// InvalidOperationException when disconnected (→ 409, typed). With <paramref name="refuseUnservedSelection"/>
    /// (the explicit <c>POST /guider/profile/push</c>), a bare Alpaca selection with no server throws
    /// <see cref="GuiderSelectionInvalidException"/> before anything is sent (→ 422, #1306); the §63.4
    /// profile-switch follow passes false so the twin ensure and tuning still land on such a profile.</summary>
    Task<OperationAcceptedDto> PushGuiderProfileAsync(string? idempotencyKey, CancellationToken ct, bool refuseUnservedSelection = true);

    /// <summary>Tuning-only push (<c>POST /guider/profile/push?scope=tuning</c>): just the runtime-safe
    /// messages (aggressiveness, minimum move, dec guide mode, guide exposure) — no equipment disconnect, so
    /// guiding continues. Emits <c>guider.profile_pushed</c> with <c>scope: "tuning"</c>. Throws
    /// InvalidOperationException when disconnected (→ 409, typed).</summary>
    Task<OperationAcceptedDto> PushGuiderTuningAsync(string? idempotencyKey, CancellationToken ct);

    /// <summary>#1592 — write the profile's multi-star setting to the connected guider (needs its equipment
    /// disconnected for a moment). Throws GuiderBusyException while guiding (409), InvalidOperationException
    /// when disconnected (409, typed), GuiderRpcException when the guider refuses (422).</summary>
    Task ApplyGuiderMultiStarAsync(CancellationToken ct);

    /// <summary>§63.4 — what the daemon holds for a profile's guider twin, for the delete dialog: whether
    /// either twin name exists (null = no guider connected), whether it is the daemon's selected profile,
    /// and whether a delete could run right now (idle guider) or would be queued, with the reason. Never
    /// throws; a daemon fault reads as unknown (<c>Exists</c> null) with the fault's text as the reason.</summary>
    Task<GuiderTwinStatus> DescribeAraGuiderTwinAsync(string? araProfileName, Guid araProfileId, CancellationToken ct);

    /// <summary>§63.4 — delete the guider twin of a just-deleted ARA profile (its display-name twin and the
    /// legacy <c>ara-&lt;slug&gt;-&lt;id8&gt;</c> twin), the dark library with it when
    /// <paramref name="deleteDarkFiles"/>. Runs now when the guider is connected and idle (releasing and
    /// reconnecting the daemon's equipment around the RPC, since the daemon refuses the delete while any
    /// equipment is connected); otherwise — no guider, guider busy, or <paramref name="ct"/> ran out — the
    /// delete is queued and drained on the next connect or the next idle moment. Never throws.</summary>
    Task<GuiderTwinDeleteOutcome> DeleteAraGuiderProfileAsync(string? araProfileName, Guid araProfileId, bool deleteDarkFiles, CancellationToken ct);

    /// <summary>#1156 clone hook — best-effort <c>create_profile</c> + <c>copy_from</c> so a duplicated ARA
    /// profile's twin inherits the source twin's calibration. Never throws; false when no guider is
    /// connected, the names map to the same twin, the source twin is missing or the daemon refused.</summary>
    Task<bool> TryCloneAraGuiderProfileAsync(string? sourceAraProfileName, string? newAraProfileName, CancellationToken ct);

    /// <summary>#1156 rename hook — best-effort <c>rename_profile</c> of the twin (display name, then the
    /// legacy id-suffixed name) so a renamed ARA profile keeps its calibration. Never throws.</summary>
    Task<bool> TryRenameAraGuiderProfileAsync(string? oldAraProfileName, Guid araProfileId, string? newAraProfileName, CancellationToken ct);
}

/// <summary>§63.4 — daemon-side half of the twin preview (see <see cref="Contracts.GuiderTwinPreviewDto"/>).</summary>
public sealed record GuiderTwinStatus(bool? Exists, bool SelectedOnDaemon, bool CanDeleteNow, string? Reason);

/// <summary>§63.4 — how a twin delete ended.</summary>
public enum GuiderTwinDeleteStatus {
    Deleted,
    Queued,
    NotFound,
    Failed,
}

/// <summary>§63.4 — the twin delete's outcome plus a human sentence for Queued / Failed.</summary>
public sealed record GuiderTwinDeleteOutcome(GuiderTwinDeleteStatus Status, string? Reason);

public interface IPolarAlignService {
    /// <summary>A routine is running (any stage, any state short of a terminal one), or a run that just ended is still
    /// stopping the mount (#2048) — the one test Emergency Stop and the start gates need; never a list of state names
    /// that a new stage outgrows.</summary>
    bool IsActive { get; }
    Task<PolarAlignStateDto> GetStatusAsync(CancellationToken ct);
    /// <summary>Begin a run from the mount's Home position: the three-point measurement, then the live adjust loop until
    /// <see cref="CompleteAsync"/> or <see cref="StopAsync"/>. A mount that can find Home by itself and is not there is
    /// refused (<c>polar-align-not-home</c>); a parked mount is refused (<c>polar-align-mount-parked</c>) and never
    /// unparked; so is a start while the guider guides or another routine moves the mount
    /// (<c>polar-align-mount-busy</c>), before the mount's clock is verified (<c>mount-clock-not-verified</c>), or while
    /// its position is unverified (<c>mount-position-unverified</c>). A start while a run is active is a no-op accept.
    /// Throws <see cref="InvalidOperationException"/> (→ 409) for a refused start.</summary>
    Task<OperationAcceptedDto> StartAsync(string? idempotencyKey, CancellationToken ct);
    /// <summary>Begin a repeat test from Home: the verify measurement <paramref name="count"/> times (2–5, null = 3) with
    /// nothing adjusted, its spread the measurement's real precision (<see cref="PolarAlignStateDto.Precision"/>). The
    /// same refusals as <see cref="StartAsync"/>; <see cref="ArgumentOutOfRangeException"/> (→ 400) for a count out of
    /// range.</summary>
    Task<OperationAcceptedDto> StartPrecisionAsync(int? count, string? idempotencyKey, CancellationToken ct) =>
        throw new InvalidOperationException("this daemon has no repeat test");
    /// <summary>Begin a run from where <paramref name="mode"/> says (<see cref="PolarAlignStartModes"/>; null = the profile's
    /// last choice, which a named mode replaces): <c>home</c> is <see cref="StartAsync"/>; <c>here</c> starts wherever the
    /// user pointed the mount, checks the whole planned turn first and never goes Home. <see cref="ArgumentException"/>
    /// (→ 400) for an unknown mode.</summary>
    Task<OperationAcceptedDto> StartFromAsync(string? mode, string? idempotencyKey, CancellationToken ct) =>
        mode is null or PolarAlignStartModes.Home
            ? StartAsync(idempotencyKey, ct)
            : throw new InvalidOperationException("this daemon starts Polar Align from Home only");
    /// <summary>The repeat test from where <paramref name="mode"/> says, as <see cref="StartFromAsync"/>.</summary>
    Task<OperationAcceptedDto> StartPrecisionFromAsync(int? count, string? mode, string? idempotencyKey, CancellationToken ct) =>
        mode is null or PolarAlignStartModes.Home
            ? StartPrecisionAsync(count, idempotencyKey, ct)
            : throw new InvalidOperationException("this daemon starts Polar Align from Home only");
    /// <summary>#1971 — stop the Polar Aligner's motors; the routine carries on by hand. Throws
    /// <see cref="InvalidOperationException"/> (→ 409) when no routine is running with a Polar Aligner.</summary>
    Task<OperationAcceptedDto> StopAlignerAsync(string? idempotencyKey, CancellationToken ct);
    /// <summary>#1971 — after a stop, correct with the motors again (a new probe first). Throws
    /// <see cref="InvalidOperationException"/> (→ 409) when the Polar Aligner is not stopped.</summary>
    Task<OperationAcceptedDto> ResumeAlignerAsync(string? idempotencyKey, CancellationToken ct);
    /// <summary>Stop, at any moment of a run, the mount's trips Home included: logged with outcome <c>aborted</c>, state
    /// <c>stopped</c>. The mount stops where it is (AbortSlew and MoveAxis 0 go out before any wait, so a Find Home in
    /// flight is aborted), the stop is confirmed, and tracking is left off.</summary>
    Task<OperationAcceptedDto> StopAsync(string? idempotencyKey, CancellationToken ct);
    /// <summary>A sequence run starts over an open routine: the same unwind as <see cref="StopAsync"/>
    /// (state <c>stopped</c>), but no measured result is stored (no last result, no session row).</summary>
    Task<OperationAcceptedDto> StopForSequenceAsync(CancellationToken ct);
    /// <summary>#2066 — Emergency Stop or the safety park takes the mount over (<paramref name="by"/> names it in the log):
    /// the run ends like a Stop (its first stop round goes out before any wait, state <c>stopped</c>), but its exit sends
    /// no stop of its own, does not confirm one and writes no tracking. The caller stops and checks the mount itself, or
    /// parks it. Bounded by the run's unwind, not by the stop's confirmation.</summary>
    Task<OperationAcceptedDto> StopForTakeoverAsync(string by, CancellationToken ct) => StopAsync(null, ct);
    /// <summary>#2066 — a run's motor move or its own Find Home is under way, or its stop is not confirmed yet: the
    /// telescope endpoints answer GoTo, pad moves, Home and Park with the <c>polar-align-moving-mount</c> Refusal
    /// meanwhile.</summary>
    bool IsMovingMount => false;
    /// <summary>Done: the user is satisfied with the adjust loop's readout. Answers at once; the run then carries on by
    /// itself. The achieved error is logged with outcome <c>complete</c> (§45.13), the mount is stopped and goes Home
    /// (state <c>homing</c>), the alignment is verified with a second measurement, of four points or three (<c>checking</c>), and the
    /// mount goes Home again (<c>homing</c>, then the terminal <c>checked</c>). A mount that cannot find Home makes no
    /// Home trip: the verify measurement turns it back to where the run started. Acts only while the run adjusts
    /// (<c>adjusting</c> or <c>paused</c>); at any other moment, and with no run active, it is a no-op accept.</summary>
    Task<OperationAcceptedDto> CompleteAsync(string? idempotencyKey, CancellationToken ct);
    /// <summary>Measure again, while the run adjusts: for a readout that something besides the knobs has spoiled
    /// (<see cref="PolarAlignReadoutCautions.MountShifted"/>). Answers once the turns are planned and fit every limit of a
    /// start; the run then stops the mount, brings it back to where the run began (Home, or its own two turns back) and
    /// measures as a start does (state <c>homing</c> or <c>seeding</c>, then <c>adjusting</c>). A repeated tap while it does is a
    /// no-op accept. Throws <see cref="InvalidOperationException"/> (→ 409) outside the adjust phase, and the
    /// <c>polar-align-not-safe-here</c> Refusal when a run from here has no safe turn left: it goes on adjusting.</summary>
    Task<OperationAcceptedDto> MeasureAgainAsync(string? idempotencyKey, CancellationToken ct) =>
        throw new InvalidOperationException("this daemon cannot measure again in a run");
    /// <summary>Single-frame mode: take the next adjust frame now. A request made while a frame is
    /// already exposing queues exactly one more frame after it (requests do not stack). Throws
    /// <see cref="InvalidOperationException"/> (→ 409) outside the adjust phase.</summary>
    Task<OperationAcceptedDto> RequestCaptureAsync(string? idempotencyKey, CancellationToken ct);
    /// <summary>The guide camera's latest frame as a JPEG (the polar-align live view), or null
    /// when no guider is connected or the daemon has no frame to serve.</summary>
    Task<byte[]?> GetLiveFrameJpegAsync(CancellationToken ct);
}