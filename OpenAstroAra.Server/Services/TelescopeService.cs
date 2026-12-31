#region "copyright"

/*
    Copyright (c) 2026 Open Astro and the OpenAstro Ara contributors

    This file is part of OpenAstro Ara (forked from N.I.N.A.).

    This Source Code Form is subject to the terms of the Mozilla Public
    License, v. 2.0. If a copy of the MPL was not distributed with this
    file, You can obtain one at http://mozilla.org/MPL/2.0/.
*/

#endregion "copyright"

using ASCOM.Common.DeviceInterfaces;
using Microsoft.Extensions.Logging;
using Microsoft.Extensions.Logging.Abstractions;
using OpenAstroAra.Astrometry;
using OpenAstroAra.Equipment.Interfaces.Mediator;
using OpenAstroAra.Profile.Interfaces;
using OpenAstroAra.Server.Contracts;
using OpenAstroAra.Server.Contracts.Refusals;
using OpenAstroAra.Server.Contracts.WsEvents;
using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Diagnostics.CodeAnalysis;
using System.Linq;
using System.Runtime.CompilerServices;
using System.Threading;
using System.Threading.Tasks;
using PierSide = OpenAstroAra.Core.Enums.PierSide;

namespace OpenAstroAra.Server.Services;

/// <summary>
/// §14e — ninth real Alpaca-backed device service. Replaces <c>PlaceholderTelescopeService</c>:
/// connects to a discovered Alpaca Telescope (mount), serves its capabilities + live runtime
/// (RA/Dec + tracking/parked/at-home) over the §6 REST surface, and drives it via three §60.5
/// 202-Accepted background operations — <see cref="SlewAsync"/> (goto / sync), <see cref="ParkAsync"/>,
/// <see cref="UnparkAsync"/> — plus two prompt synchronous writes, <see cref="SetTrackingAsync"/> and
/// <see cref="AbortSlewAsync"/> (the §57 panic stop). Follows the established template (generation
/// supersede, §32.4 background-refresh cache, read-once capabilities, AbortSlew-before-disconnect).
/// REST-only — the <c>ITelescopeMediator</c> unification is the follow-up.
/// </summary>
public sealed partial class TelescopeService : ITelescopeService, IRetainedDeviceSource, IRecoverableDevice, IBootConnectSource, IMountSpecSheetSource, IDriverActionsCarriers, IDisposable {

    // #1127 — the record the card names. The remembered-selection store and this can diverge
    // (a store-only DELETE /remembered keeps the device here), so the reconnector falls back to it.
    public DiscoveredDeviceDto? RetainedDevice => _lifecycle.RetainedDevice;

    public DesiredConnection? DesiredConnection => _lifecycle.Desired;

    public bool TryRecover(DiscoveredDeviceDto device) => _lifecycle.TryRecover(device);

    IBootConnect? IBootConnectSource.BootConnectFor(DiscoveredDeviceDto device) => _lifecycle;

    private static readonly TelescopeStateDto IdleRuntime = new("idle", null, null, false, false, false, null, null);

    // §57.9 — masks the mount's TargetRA/TargetDec read after a FindHome/Park until a new
    // target command (Ara's or an external one) takes over; see TargetDisplayLatch.
    // Internal for tests, like SlewWatch.
    internal TargetDisplayLatch TargetLatch { get; } = new();

    private readonly ILogger<TelescopeService> _logger;
    private long _trackingWrites;
    private readonly IEquipmentFaultSink? _faults;
    private readonly IWsBroadcaster? _ws;
    // #1229 — the site longitude and the flip window for the meridian bookkeeping GetInfo serves
    // the MeridianFlipTrigger (SiderealTime / TimeToMeridianFlip). Optional: without it both stay
    // NaN and the trigger's own NaN guard keeps it inert, never "flip now".
    private readonly IProfileService? _profileService;
    // ↑ara#1846 — the connect-time optics fill (MaybeAutoPopulateOptics) writes the Optics section through it.
    private readonly IProfileStore? _profileStore;
    private readonly MountTrackingWatch _trackingWatch = new();
    // 2026-12-03 review — the tracking_lost fault the watch raised and no tracking read has ended yet; the
    // watch's Recovered clears it through the hub. Under _gate.
    private EquipmentFaultEvent? _trackingLostFault;
    // §57.8 — slew lifecycle events from observed IsSlewing transitions (internal for tests).
    internal SlewEventWatch SlewWatch { get; } = new();
    // ADR 0011 — connect, disconnect, forget, supersede, refresh, probe, read health, the clean-read
    // gate and the desired connection state. The class keeps what is the mount's own.
    private readonly DeviceLifecycle<ITelescopeDevice> _lifecycle;
    private Func<DiscoveredDeviceDto, ITelescopeDevice> _createDevice = AlpacaTelescopeDevice.Create;
    private object _gate => _lifecycle.Gate;
    // #1649 — leased direction-pad presses: an axis whose renewals stop is stopped by CheckLeases.
    // The clock and the check cadence are init knobs for tests (a manual clock, no timer).
    internal MoveAxisLease Lease => CurrentStops.Lease;
    internal TimeProvider LeaseClock { get; init; } = TimeProvider.System;
    internal TimeSpan LeaseCheckInterval { get; init; } = TimeSpan.FromMilliseconds(100);
    private readonly Timer _leaseTimer;
    // #1265 — bench-test knob: re-arms the refresh timer at a shorter cadence. Init-only, never used by the daemon.
    internal TimeSpan RefreshPeriod { init => _lifecycle.RefreshPeriod = value; }

    // Test seam (ADR 0011 rule 4): the adapter the lifecycle builds for a selected device.
    internal Func<DiscoveredDeviceDto, ITelescopeDevice> DeviceFactory { init => _createDevice = value; }
    private TelescopeCapabilitiesDto? _capabilities;
    // Rig night 2026-12-15: abilities read while the bridge was still latched, or with a read that threw, are only
    // provisional. They are read again on the next clean ticks, for at most this long, so a driver that never answers
    // one of them is not asked for ever.
    internal TimeSpan CapabilityRereadWindow { get; init; } = TimeSpan.FromSeconds(30);
    private bool _capabilitiesProvisional;
    // Set by the first clean tick after a doubtful read, cleared by a tick that is not clean.
    private DateTimeOffset? _capabilityRereadsEnd;
    // Whether the mount answered TrackingRates and CanSetTracking: "could not read" is not "not supported".
    private bool _trackingModesUnread;
    private bool _capabilityFailureLogged;
    // #1971 — the driver's actions, read with the capabilities once per connect (a Polar Aligner may ride on them).
    private IDriverActions? _mountActions;
    // #2073 — the mount type, read with the capabilities once per connect; null = unknown (the counterweight
    // check then runs, as for a German equatorial mount).
    private AlignmentMode? _alignmentMode;
    // #1064/#1072/#1078 — per-axis MoveAxis rate BANDS (deg/s, ASCOM AxisRates [Min,Max] pairs;
    // index = TelescopeAxis), cached for the session so the nudge start path stays a single driver
    // call: an inline AxisRates GET on the press leg let a fast release's MoveAxis(0) overtake the
    // start and leave the axis running (review of #1069). Filled from the SAME two AxisRates reads
    // the capabilities pass makes for the pad's rate list; re-read on later passes only until
    // SETTLED (_axisRatesSettled): both reads completed (an honestly-empty axis is terminal), the
    // mount reports CanMoveAxis false (its AxisRates throw by spec), or AxisRatesSettleWindow of
    // wall clock passed since connect with a read still throwing (time-based, so a burst of
    // command-triggered refreshes cannot burn the retries in a second). Never read on the 2 s poll
    // path once settled; settling with an axis still unknown is logged once. null = unknown,
    // empty = the mount offers no rates for that axis.
    private IReadOnlyList<(double Min, double Max)>?[]? _axisBands;
    private bool _axisRatesSettled;
    private DateTimeOffset _axisRatesDeadline;
    private static readonly TimeSpan AxisRatesSettleWindow = TimeSpan.FromSeconds(30);
    private int _secondaryFallbackLogged;
    private TelescopeStateDto _runtime = IdleRuntime;
    // GET /server/busy (record 0025 rule 8) — the last tick's Slewing or Tracking gave no answer, so what _runtime says of it is
    // a fallback. True until the first tick; false for a driver that does not have the read (see MotionReading).
    private bool _slewingUnread = true;
    private bool _trackingUnread = true;
    // #1229 — the mount's reported pointing state, read on the same refresh as the runtime. Not
    // part of the REST TelescopeStateDto (no client consumer); the MeridianFlipTrigger reads it
    // through GetInfo for its pier-side projection and the §58.5 flip verification compares it
    // before/after the flip slew. pierUnknown until read, and whenever the mount cannot say.
    private PierSide _sideOfPier = PierSide.pierUnknown;
    // #1134 — the driver's own word for it, which can differ (PierSideWatch). The guider asks the driver itself and turns
    // its calibration by this one.
    private PierSide _driverSideOfPier = PierSide.pierUnknown;
    // Latched (under _gate) once the driver answers SideOfPier with a not-implemented error, so the
    // 2 s refresh stops spending a GET per tick on a property it will never get (#1238 review);
    // reset with the rest of the per-device state on connect.
    private bool _sideOfPierUnsupported;
    // #1193 — AlpacaBridge latches "Mount communications compromised" after a mount Wi-Fi blip and
    // keeps answering Connected=true, so the §42.3 probe streak never trips; only a disconnect +
    // reconnect of the telescope clears it. The refresh tick recognises the latched error on the
    // per-field reads and trips the mount to Error with a Disconnected fault, which hands it to the
    // §42.3 ladder (bounded reconnects, fault log, notification, card). Guarded by _gate: true from
    // the trip until a tick reads the mount with no driver error, so a bridge that stays latched
    // after the reconnect is one episode, not a trip per tick.
    private bool _bridgeFaultTripped;
    // #1246 — when the Slewing read itself is latched the never-during-a-slew guard cannot see a goto
    // in flight, so SlewWatch's open episode stands in — for at most this long, after which the trip
    // proceeds (a latch that never clears must still reach the ladder).
    internal TimeSpan LatchedSlewHold { get; set; } = TimeSpan.FromMinutes(5);
    private DateTimeOffset? _latchedSlewHoldSince;
    private bool _latchedSlewHoldExpiredLogged;

    public bool IsCleanlyConnected => _lifecycle.HasCleanReadSinceConnect;

    // Mount-native coordinate system, consumed by the ITelescopeMediator partial (coordinate
    // transform + GetInfo epoch). EquatorialCoordinateType has no "unknown" member, so Other is only
    // a placeholder and _equatorialSystemKnown is the truth: until it is set, a mediator slew/sync
    // reads the system on demand and refuses if that fails, and GetInfo reports no pointing (#1124),
    // instead of treating the placeholder as JNOW. Unlike the read-once capabilities, the read is
    // retried each refresh until ONE confirmed success: a transient failure on the first pass must
    // not leave the mount unslewable for the session.
    private EquatorialCoordinateType _equatorialSystemRaw = EquatorialCoordinateType.Other;
    private bool _equatorialSystemKnown;

    public TelescopeService(ILogger<TelescopeService>? logger = null, EquipmentEventPublisher? events = null,
            IEquipmentFaultSink? faults = null, IWsBroadcaster? ws = null, IProfileService? profileService = null,
            Func<IGuiderPort?>? guiderResolver = null, IProfileStore? profileStore = null, IMountPoseStore? poseStore = null,
            Func<ITimeSyncService?>? timeSyncResolver = null, Func<RigOccupancy?>? occupancyResolver = null,
            Func<IPolarAlignService?>? polarAlignResolver = null, Func<INotificationService?>? notificationResolver = null) {
        _profileStore = profileStore;
        // #2139, #2140 — Move Admission's person rules: what holds the mount (Rig Occupancy) and Polar Align turning it; and
        // the notice a GoTo refused by a position limit posts. All resolved lazily (built after the mount).
        _occupancyResolver = occupancyResolver;
        _polarAlignResolver = polarAlignResolver;
        _notificationResolver = notificationResolver;
        _poseStore = poseStore;
        // #2071 — the time-sync service, resolved lazily like the guider. Without it the mount-clock gate is off.
        _timeSyncResolver = timeSyncResolver;
        _logger = logger ?? NullLogger<TelescopeService>.Instance;
        _guiderResolver = guiderResolver;
        _faults = faults;
        _ws = ws;
        _profileService = profileService;
        // onConnected pushes the profile's site into the mount (one source of truth), then sets and
        // checks the mount's clock from the synced rig clock (#2071).
        _lifecycle = new DeviceLifecycle<ITelescopeDevice>(this, DeviceType.Telescope, "telescope",
            CreateDevice, ReadTick, ResetSessionLocked, DeviceHealthTracker.DefaultThreshold, _logger, events, faults,
            prepareSession: client => () => TakeBack(StopsOf(client)),
            onConnected: OnMountConnected, letGoLocked: () => LetGoOf(CurrentStops), teardownStop: StopForTeardown);
        _leaseTimer = new Timer(_ => CheckLeases(), state: null, Timeout.Infinite, Timeout.Infinite);
    }

    public Task<TelescopeDto?> GetAsync(CancellationToken ct) {
        lock (_gate) {
            ObjectDisposedException.ThrowIf(_lifecycle.IsDisposed, this);
            var device = _lifecycle.Device;
            if (device is null) {
                return Task.FromResult<TelescopeDto?>(null);
            }
            var state = _lifecycle.State;
            var connected = state == EquipmentConnectionState.Connected;
            // #2070 — read from the trust state itself, never a copy a tick old: a confirm shows at once.
            var runtime = connected
                ? _runtime with {
                    PositionUnverified = PoseTrust.Reason is not null,
                    PositionUnverifiedReason = PoseTrust.Reason,
                    SideOfPier = PierSideWord(_sideOfPier),
                    MountEpoch = _equatorialSystemKnown ? MapEpoch(_equatorialSystemRaw).ToString() : null,
                }
                : IdleRuntime;
            var caps = connected ? _capabilities : null;
            return Task.FromResult<TelescopeDto?>(new TelescopeDto(device.UniqueId, device.Name, state, caps,
                connected ? WithAltAz(runtime, SiteOrNull(), PoseClock.GetUtcNow()) : runtime,
                WaitingForDevice: _lifecycle.IsWaitingForDevice));
        }
    }

    public MountMotionReading MotionReading {
        get {
            lock (_gate) {
                ObjectDisposedException.ThrowIf(_lifecycle.IsDisposed, this);
                return _lifecycle.State == EquipmentConnectionState.Connected
                    ? new MountMotionReading(_runtime.State, _slewingUnread || _trackingUnread)
                    : default;
            }
        }
    }

    /// <summary>Item L — the mount's pier side as the wire says it; null when it cannot say.</summary>
    internal static string? PierSideWord(PierSide side) => side switch {
        PierSide.pierEast => "east",
        PierSide.pierWest => "west",
        _ => null,
    };

    /// <summary>Item L — <paramref name="runtime"/> with the altitude and azimuth of its RA/Dec seen from
    /// <paramref name="site"/> at <paramref name="atUtc"/>; unchanged without a site (latitude and longitude both 0)
    /// or a position.</summary>
    /// <summary>The site for Alt/Az, or null when the profile cannot be read: the status never fails for it.</summary>
    private SiteSettingsDto? SiteOrNull() {
        try {
            return _profileStore?.GetSiteSettings();
        } catch (Exception ex) when (ex is not OperationCanceledException) {
            return null;
        }
    }

    internal static TelescopeStateDto WithAltAz(TelescopeStateDto runtime, SiteSettingsDto? site, DateTimeOffset atUtc) {
        if (site is null || (site.LatitudeDeg == 0 && site.LongitudeDeg == 0)
                || runtime.RightAscensionHours is not double ra || runtime.DeclinationDegrees is not double dec) {
            return runtime;
        }
        var hourAngle = SiteAstrometry.Mod360(SiteAstrometry.LocalSiderealTimeDeg(atUtc, site.LongitudeDeg) - ra * 15.0);
        return runtime with {
            AltitudeDegrees = SiteAstrometry.AltitudeFromHourAngleDeg(dec, site.LatitudeDeg, hourAngle),
            AzimuthDegrees = SiteAstrometry.AzimuthFromHourAngleDeg(dec, site.LatitudeDeg, hourAngle),
        };
    }

    public Task<OperationAcceptedDto> ConnectAsync(ConnectRequestDto request, string? idempotencyKey, CancellationToken ct) {
        ArgumentNullException.ThrowIfNull(request);
        ArgumentNullException.ThrowIfNull(request.Device);
        if (_lifecycle.Device is { } before && before.UniqueId != request.Device.UniqueId) {
            LetGoOf(CurrentStops); // #2067 — the user takes another mount: a disconnect of this one
        }
        return _lifecycle.ConnectAsync(request.Device, idempotencyKey);
    }

    /// <summary>#2067 — what one mount is owed: its axes' leases and stops, and its second abort. Kept by the mount's unique id,
    /// over a reconnect too: a stop owed to one mount never goes to another that the user connected since, and a move of that
    /// one changes nothing here.</summary>
    private sealed class MountStops {
        public MoveAxisLease Lease { get; } = new();
        /// <summary>The device whose start ended last behind a stop, or that did not take the stop of the user's disconnect, and how
        /// long stops go out to it once the user disconnected it. Under the gate.</summary>
        public (ITelescopeDevice Device, DateTimeOffset Until) LateStart { get; set; }
        /// <summary>When the user let go of the mount (LeaseClock's time stamp); null once it is connected again. Under the gate, as the
        /// two below.</summary>
        public long? LeftAt { get; set; }
        /// <summary>The newest device built for the mount, and the one that the user let go of last.</summary>
        public ITelescopeDevice? Newest { get; set; }
        public ITelescopeDevice? LetGo { get; set; }
        /// <summary>Written under _abortReasonsGate, as all below.</summary>
        public OwedAbort? Abort { get => _abort; set => _abort = value; }
        private volatile OwedAbort? _abort;
        /// <summary>The abort-count reading of the newest move the mount took.</summary>
        public long AcceptedMotionFrom { get; set; } = -1;
        /// <summary>A GoTo, park or Find Home went out to the mount since Ara started: it may run, answered or not.</summary>
        public bool MoveSent { get; set; }
        /// <summary>Done when the stops on their way are: every AbortSlew, also a lease's stop and the flip watchdog's
        /// (<see cref="TakeDueStops"/>). What a GoTo, a park, a Find Home or a routine's motor start waits for.</summary>
        public Task OnTheirWay { get; set; } = Task.CompletedTask;
        /// <summary>How many AbortSlews went out to the mount, and which of them the mount took last: it settles those before it,
        /// also one that is still on its way.</summary>
        public long AbortsSent { get; set; }
        public long AbortTaken { get; set; }
    }

    private readonly Dictionary<string, MountStops> _stopsByMount = new(StringComparer.Ordinal); // under the gate
    private readonly ConditionalWeakTable<ITelescopeDevice, MountStops> _stopsByDevice = [];

    private MountStops StopsOfMount(string? uniqueId) {
        lock (_gate) {
            if (!_stopsByMount.TryGetValue(uniqueId ?? string.Empty, out var stops)) {
                _stopsByMount[uniqueId ?? string.Empty] = stops = new MountStops();
            }
            return stops;
        }
    }

    /// <summary>The selected mount's, connected or not.</summary>
    private MountStops CurrentStops {
        get {
            lock (_gate) {
                return StopsOfMount(_lifecycle.Device?.UniqueId);
            }
        }
    }

    private MountStops StopsOf(ITelescopeDevice device) => _stopsByDevice.TryGetValue(device, out var stops) ? stops : CurrentStops;

    private ITelescopeDevice CreateDevice(DiscoveredDeviceDto record) {
        var device = _createDevice(record);
        var stops = StopsOfMount(record.UniqueId);
        _stopsByDevice.AddOrUpdate(device, stops);
        lock (_gate) {
            stops.Newest = device;
        }
        return device;
    }

    public Task<bool> ForgetAsync(CancellationToken ct) => _lifecycle.ForgetAsync();

    public Task<OperationAcceptedDto> DisconnectAsync(string? idempotencyKey, CancellationToken ct) => _lifecycle.DisconnectAsync(idempotencyKey);

    /// <summary>#2067 — how long the stops a mount is owed are kept once the user let go of it. A GoTo, a park or a Find Home is over
    /// by then, and whatever moves the mount is somebody's newer move.</summary>
    private static readonly TimeSpan KeptOnceLetGo = TimeSpan.FromMinutes(5);

    /// <summary>#2067 — the user lets go of the mount: a disconnect, a removal or a connect to another one (a §42.3 trip is none, and
    /// keeps the leases as they are). It ends the leases, and a held arrow stays stopped once the mount is back. Each motor that may
    /// run is due its stop now, until the mount took one: the teardown's (<see cref="StopForTeardown"/>), or a later one.</summary>
    private void LetGoOf(MountStops stops) {
        lock (_gate) {
            stops.Lease.StopAll();
            (stops.LeftAt, stops.LetGo) = (stops.LeftAt ?? LeaseClock.GetTimestamp(), stops.Newest);
        }
        ArmLeaseTimer(true);
    }

    /// <summary>#2067 — the mount is connected again: what it is still owed goes out now, unless the user let go of it long ago.</summary>
    private void TakeBack(MountStops stops) {
        lock (_gate) {
            DropOnceLongGoneLocked(stops);
            stops.LeftAt = null;
        }
    }

    /// <summary>#2067 — the user let go of <paramref name="client"/> and has it no more. Not after a connection that was only lost, nor when
    /// Ara then connects the mount anew by itself: a safety park on its way still goes out.</summary>
    private bool UserLeft(ITelescopeDevice client) {
        lock (_gate) {
            return !_lifecycle.IsCurrent(client) && StopsOf(client).LetGo == client;
        }
    }

    private void DropOnceLongGoneLocked(MountStops stops) {
        if (stops.LeftAt is { } left && LeaseClock.GetElapsedTime(left) > KeptOnceLetGo && (stops.Lease.Any || stops.Abort is not null)) {
            stops.Lease.BeginAll();
            lock (_abortReasonsGate) {
                stops.Abort = null;
            }
            LogOwedStopsDropped((int)KeptOnceLetGo.TotalMinutes);
        }
    }

    /// <summary>#2067 — the AbortSlew before Ara leaves a mount. A move of the next connection waits for it, as for any stop on its way.
    /// When the user let go of the mount, one it took settles what it was owed. One it did not take leaves that owed, and a motor
    /// gets its own stop from here on, at first on <paramref name="client"/>.</summary>
    private void StopForTeardown(ITelescopeDevice client) {
        var stops = StopsOf(client);
        IReadOnlyList<AxisCommand> axes = [];
        OwedAbort? owed = null;
        TaskCompletionSource sent;
        long number;
        lock (_gate) {
            lock (_abortReasonsGate) {
                if (stops.LetGo == client) {
                    (axes, owed) = (stops.Lease.BeginAll(), stops.Abort);
                }
                (sent, number) = (ReAbortOnItsWayLocked(stops), ++stops.AbortsSent);
            }
        }
        try {
            client.Stop();
            foreach (var axis in axes) {
                stops.Lease.Stopped(axis);
            }
            NoteAbortTaken(stops, number);
            SettleOwedAbort(stops, owed, again: false);
        } catch (Exception ex) {
            if (axes.Any(axis => axis.MayHaveRun)) {
                lock (_gate) {
                    stops.LateStart = (client, LeaseClock.GetUtcNow() + LateStartStopsFor);
                }
            }
            foreach (var axis in axes) {
                OweStop(client, axis, ex);
            }
            throw;
        } finally {
            sent.TrySetResult();
        }
    }

    // Caller holds the gate (adopt, disconnect and trip): a fresh, ended or tripped session forgets the last one's reads.
    private void ResetSessionLocked() {
        Interlocked.Exchange(ref _sessionBegan, SessionClock.GetTimestamp()); // before the count: a new session is never read as an old one
        Interlocked.Increment(ref _sessionEpoch); // #2089 — a pose kept across this boundary is stale
        _capabilities = null;       // re-read for the new device
        _capabilitiesProvisional = false;
        _capabilityRereadsEnd = null;
        _trackingModesUnread = false;
        _capabilityFailureLogged = false;
        _mountActions = null;
        _alignmentMode = null;
        _axisBands = null;          // #1064 — per-axis rate bands re-read for the new device
        _axisRatesSettled = false;
        _axisRatesDeadline = DateTimeOffset.UtcNow + AxisRatesSettleWindow;
        Interlocked.Exchange(ref _secondaryFallbackLogged, 0); // same primitive as the read side
        _equatorialSystemRaw = EquatorialCoordinateType.Other; // "not yet read" until the first successful read
        _equatorialSystemKnown = false;
        _positionFrameReadAttempted = false; // #1222 — one on-demand read per connection
        _runtime = IdleRuntime;     // don't serve a prior device's runtime
        _slewingUnread = _trackingUnread = true; // nothing is read yet
        _sideOfPier = _driverSideOfPier = PierSide.pierUnknown; // #1229 — nor its pier side
        _sideOfPierUnsupported = false;      // the new device may answer it
        _latchedSlewHoldSince = null;
        _latchedSlewHoldExpiredLogged = false;
        // _bridgeFaultTripped is deliberately NOT reset here: the §42.3 ladder's reconnect
        // comes through the adopt, and a bridge still latched after it must stay one
        // episode (#1193). A hand-connected different device clears it on its first clean tick.
        _trackingWatch.Reset();     // §42.2 — no expectations carry across sessions
        _trackingLostFault = null;  // a fresh connect clears the client's chip on its own
        SlewWatch.Reset();          // §57.8 — no slew episode carries across sessions
        TargetLatch.Reset();        // §57.9 — a fresh session trusts the mount's own target registers again
        BeginPoseSessionLocked();   // #2070 — the first read decides again; an unverified position stays unverified
        ForgetPushedSite();
        ForgetMountClockLocked(); // #2071 — every session sets and checks the mount's clock again
    }

    private readonly Func<RigOccupancy?>? _occupancyResolver;
    private readonly Func<IPolarAlignService?>? _polarAlignResolver;
    private readonly Func<INotificationService?>? _notificationResolver;

    /// <summary>A person's GoTo or sync (the REST endpoint). #2139 — a GoTo is checked by Move Admission's person row
    /// (record 0026), in the order the endpoint and this service checked it before: Polar Align moving and the motion
    /// owner, the mount held (<see cref="MountHeldException"/>), the range, the horizon, the clearance limit (#1589), the counterweight, then the
    /// connection, the clock and the position. A sync is not a move: it keeps its own checks (the range, the clock; the
    /// endpoint checks Polar Align and the owner for it).</summary>
    public Task<OperationAcceptedDto> SlewAsync(SlewRequestDto request, string? idempotencyKey, CancellationToken ct) {
        ArgumentNullException.ThrowIfNull(request);
        if (request.Sync == true) {
            // A sync is not a move (#2139 leaves it out): the endpoint checks Polar Align and the owner for it, as before,
            // and the send drops it if a routine took the mount since.
            return SlewAdmittedAsync(request, idempotencyKey, ct);
        }
        ThrowUnlessPersonAdmitted(MoveKind.Slew, "slew", forced: request.Force == true);
        return SlewAdmittedAsync(request, idempotencyKey, ct);
    }

    /// <summary>#2139, #2140 — a person's park, home or GoTo: Polar Align turning the mount, a routine holding its motion
    /// owner, then anything that holds the mount in Rig Occupancy (record 0025; <paramref name="forced"/> skips only a
    /// Session, for a GoTo; <paramref name="asker"/> is the holder that sends the move itself), where the person row binds
    /// them, before the connection check.</summary>
    private void ThrowUnlessPersonAdmitted(MoveKind kind, string what, bool forced = false, string? asker = null) {
        if (MoveAdmission.Binds(MoveAsker.Person, kind, MoveRule.PolarAlignMoving)) {
            MoveAdmission.ThrowIfPolarAlignMovesTheMount(_polarAlignResolver?.Invoke(), what);
        }
        if (MoveAdmission.Binds(MoveAsker.Person, kind, MoveRule.MotionOwner)) {
            MoveAdmission.ThrowIfPolarAlignMovesTheMount(null, what, this);
        }
        if (MoveAdmission.Binds(MoveAsker.Person, kind, MoveRule.MountHeld)
                && MoveAdmission.MountHeldRefusal(_occupancyResolver?.Invoke()?.Holders(RigHolding.Mount) ?? [], forced, kind, asker) is { } held) {
            throw held;
        }
    }

    private Task<OperationAcceptedDto> SlewAdmittedAsync(SlewRequestDto request, string? idempotencyKey, CancellationToken ct, PendingMotion? held = null) {
        var sync = request.Sync ?? false;
        bool Binds(MoveRule rule) => sync || MoveAdmission.Binds(MoveAsker.Person, MoveKind.Slew, rule);
        // Dispose check first, then argument range, then connection state — aligned with the other
        // device services.
        ITelescopeDevice? client;
        lock (_gate) {
            ObjectDisposedException.ThrowIf(_lifecycle.IsDisposed, this);
            client = _lifecycle.Live;
        }
        if (!TryReadEpoch(request.Epoch, out var named)) {
            throw new ArgumentException(UnknownEpochMessage, nameof(request));
        }
        var place = new AskedPlace(request.RightAscensionHours, request.DeclinationDegrees, named ?? (sync ? null : Epoch.JNOW));
        if (Binds(MoveRule.Range) && IsCoordinateOutOfRange(request.RightAscensionHours, request.DeclinationDegrees)) {
            throw new ArgumentOutOfRangeException(nameof(request), request,
                "RightAscensionHours must be in [0, 24) and DeclinationDegrees in [-90, 90].");
        }
        if (!sync && !IsCoordinateOutOfRange(request.RightAscensionHours, request.DeclinationDegrees)) {
            // #2044, #1589, #2073 — the target's limits (horizon, clearance, counterweight), after its range (an out-of-range target keeps the range answer).
            var target = new Coordinates(place.RaHours, place.DecDegrees, named ?? Epoch.JNOW, Coordinates.RAType.Hours);
            if (MoveAdmission.LimitRefusal(MoveAsker.Person, _profileStore, target, MountAlignmentMode, _logger) is { } limit) {
                throw limit;
            }
        }
        if (client is null) {
            throw new InvalidOperationException("telescope is not connected");
        }
        // #2071 — a GoTo or a Sync on a wrong mount clock points at (or bakes in) the wrong sky.
        var clockRefusal = Binds(MoveRule.Clock) ? MountClockMotionRefusal() : null;
        if (clockRefusal is not null && !MountClockSettling()) {
            LogMountOpRejectedClock(request.Sync == true ? "telescope.sync" : "telescope.slew", clockRefusal);
            throw new RefusalException(RefusalCatalog.MountClockNotVerified, clockRefusal);
        }
        if (clockRefusal is not null) {
            // #2071 — a clock push is running (the app's time sync just after it connects), or a host clock step is
            // about to start one: wait for it, as a sequencer GoTo does, instead of refusing a GoTo the push is about
            // to allow. A GoTo is noted as a move from its request (#2066), so a stop during the wait wins over it.
            return SlewOnceMountClockSettledAsync(place, idempotencyKey, sync ? null : NoteMotionRequested(held).Token, ct);
        }
        // A sync moves nothing, so guiding carries on, and it is allowed while the position is
        // unverified (#2070). The checks above still throw synchronously.
        if (sync) {
            return SyncAsync(client, place, idempotencyKey, ct);
        }
        // #2073 — read before the pose check, the read of the mount's frame (#2367) and the guider stop (up to StopGuidingBeforeMoveTimeout): an
        // abort or an emergency stop that lands after this request must win over its goto. See SlewInBackground.
        // #2066 — noted as a move from here, not from its send: a raced GoTo's second abort must not go out while this
        // one waits for the guider and then race its PUT.
        return SlewAfterGuidingStoppedAsync(client, place, idempotencyKey, NoteMotionRequested(held).Token, ct);
    }

    /// <summary>#2367 — the place a person's GoTo or sync names. With no <paramref name="Epoch"/> (a sync that names none) the
    /// numbers are in the mount's own frame already: the app converts a solve itself before it syncs.</summary>
    private readonly record struct AskedPlace(double RaHours, double DecDegrees, Epoch? Epoch);

    /// <summary>#2367 — the epoch a slew request names, <c>J2000</c> or <c>JNOW</c>; null when it names none. False for any other
    /// word.</summary>
    internal static bool TryReadEpoch(string? word, out Epoch? epoch) {
        (var known, epoch) = word switch {
            null => (true, (Epoch?)null),
            nameof(Epoch.J2000) => (true, Epoch.J2000),
            nameof(Epoch.JNOW) => (true, Epoch.JNOW),
            _ => (false, null),
        };
        return known;
    }

    internal const string UnknownEpochMessage = "epoch must be J2000 or JNOW, or left out.";

    /// <summary>#2367 — <paramref name="place"/> in the frame the mount reports, by the rule of a plan's GoTo. A mount whose frame
    /// cannot be read is refused (<c>mount-frame-unknown</c>): a guess lands about a third of a degree off.</summary>
    private async Task<(double RaHours, double DecDegrees)> InMountFrameAsync(ITelescopeDevice client, AskedPlace place, string op, string what, CancellationToken ct) {
        if (place.Epoch is not { } epoch) {
            return (place.RaHours, place.DecDegrees);
        }
        if (await ResolveEquatorialSystemAsync(client, ct).ConfigureAwait(false) is not { } system) {
            LogMountOpRejectedUnknownSystem(op);
            throw new RefusalException(RefusalCatalog.MountFrameUnknown,
                $"The mount has not said which coordinates it uses (J2000 or JNow), so the {what} was not sent. Check the mount's connection and try again.");
        }
        var target = TransformBestEffort(new Coordinates(place.RaHours, place.DecDegrees, epoch, Coordinates.RAType.Hours), MapSlewEpoch(system));
        return (WrapRaHours(target.RA), target.Dec);
    }

    private async Task<OperationAcceptedDto> SyncAsync(ITelescopeDevice client, AskedPlace place, string? idempotencyKey, CancellationToken ct) {
        var (ra, dec) = await InMountFrameAsync(client, place, "telescope.sync", "sync", ct).ConfigureAwait(false);
        return DispatchSlew(client, ra, dec, sync: true, idempotencyKey, motion: null);
    }

    // With no motion it is a sync.
    private async Task<OperationAcceptedDto> SlewOnceMountClockSettledAsync(AskedPlace place, string? idempotencyKey, long? motion, CancellationToken ct) {
        string? clockRefusal;
        try {
            clockRefusal = await MountClockRefusalAfterPushAsync(ct).ConfigureAwait(false);
        } catch {
            if (motion is { } m) {
                NoteMotionFailed(m);
            }
            throw;
        }
        // The wait can span a reconnect: send to the device connected now, never the one read before the
        // wait (disposed by then).
        ITelescopeDevice? client;
        lock (_gate) {
            client = _lifecycle.Live;
        }
        if (clockRefusal is not null || client is null) {
            if (motion is { } m) {
                NoteMotionFailed(m);
            }
            if (clockRefusal is not null) {
                LogMountOpRejectedClock(motion is null ? "telescope.sync" : "telescope.slew", clockRefusal);
                throw new RefusalException(RefusalCatalog.MountClockNotVerified, clockRefusal);
            }
            throw new InvalidOperationException("telescope is not connected");
        }
        return motion is { } token
            ? await SlewAfterGuidingStoppedAsync(client, place, idempotencyKey, token, ct).ConfigureAwait(false)
            : await SyncAsync(client, place, idempotencyKey, ct).ConfigureAwait(false);
    }

    private async Task<OperationAcceptedDto> SlewAfterGuidingStoppedAsync(ITelescopeDevice client, AskedPlace place, string? idempotencyKey, long motion, CancellationToken ct) {
        double ra, dec;
        try {
            // #2070 — before the guider stops: a refused GoTo leaves everything as it was. force does not bypass it.
            // It runs before SlewInBackground's TryEnableTracking (#2073), so a refused GoTo turns nothing on.
            if (MoveAdmission.Binds(MoveAsker.Person, MoveKind.Slew, MoveRule.Pose)) {
                await ThrowIfPoseUnverifiedAsync(client, "slew", ct).ConfigureAwait(false);
            }
            // #2367 — before the guider stops, for the same reason. The read may take seconds right after a connect: the GoTo is
            // noted already, so a stop meanwhile drops it.
            (ra, dec) = await InMountFrameAsync(client, place, "telescope.slew", "GoTo", ct).ConfigureAwait(false);
            await StopGuidingBeforeMountMoveAsync("slew").ConfigureAwait(false);
        } catch {
            NoteMotionFailed(motion);
            throw;
        }
        return DispatchSlew(client, ra, dec, sync: false, idempotencyKey, motion);
    }

    // ra and dec are in the mount's own frame (#2367), as everything here and in SlewInBackground that is held against its position.
    private OperationAcceptedDto DispatchSlew(ITelescopeDevice client, double ra, double dec, bool sync, string? idempotencyKey, long? motion) {
        NoteMountCommand(w => w.NoteMotionCommanded());
        lock (_gate) {
            // §57.9 — a goto or sync re-arms the target display (a Home/Park may have cleared it).
            TargetLatch.NoteTargetCommand();
            if (!sync) {
                // §57.8 — the upcoming slew_started event carries the commanded target (a sync
                // moves nothing, so it never opens a slew episode).
                SlewWatch.NoteSlewTarget(ra, dec);
                // #2173 — the Dec the GoTo lands at is its own, never a jump, however long the slew runs.
                PoseTrust.NoteGotoTarget(dec, PoseClock.GetUtcNow());
            }
        }
        // #2066 — the GoTo's checks are done: its calls (the tracking enable, then the PUT) start here.
        if (motion is long sending) {
            _ = NoteMotionOnTheWire(sending, client);
        }
        _ = Task.Run(() => SlewInBackground(client, ra, dec, sync, motion), CancellationToken.None);
        return Accepted(sync ? "telescope.sync" : "telescope.slew", idempotencyKey);
    }

    // The guider is resolved lazily (it is built after the mount in the composition root). A REST
    // GoTo / Park / Find Home stops guiding first, exactly as the sequencer's Park and Find Home instructions
    // do: on 2026-10-16 the client's Home button moved the mount under a guiding PHD2, which chased a
    // lost star for nine minutes (313 dropped frames) until the daemon was restarted.
    private readonly Func<IGuiderPort?>? _guiderResolver;

    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "Best-effort pre-step: a guider that will not stop must not block a goto, park or home (the mount move is the safety action); logged and the move proceeds.")]
    private async Task StopGuidingBeforeMountMoveAsync(string op) {
        var guider = _guiderResolver?.Invoke();
        // A guider that is not guiding (the safety and emergency parks stop guiding themselves first;
        // an idle guider between targets) is left alone: no RPC, no wait. The read is in-memory. One that did not
        // say what it does is asked to stop.
        if (guider?.GetStatus() is not { Connected: true } status || status.Guiding == false) {
            return;
        }
        try {
            // PHD2Guider.StopGuiding largely ignores its token (its RPCs carry their own timeouts, about
            // 13 s on a hung guider), so the bound is enforced here: the move goes ahead when the limit
            // passes, inside the emergency stop's 10 s rung.
            using var cts = new CancellationTokenSource();
            var stop = guider.StopGuidingAsync(cts.Token);
            var finished = await Task.WhenAny(stop, Task.Delay(StopGuidingBeforeMoveTimeout, cts.Token)).ConfigureAwait(false);
            if (!ReferenceEquals(finished, stop)) {
                LogGuidingStopBeforeMoveTimedOut(op, (int)StopGuidingBeforeMoveTimeout.TotalSeconds);
                _ = stop.ContinueWith(t => _ = t.Exception, CancellationToken.None, TaskContinuationOptions.OnlyOnFaulted, TaskScheduler.Default); // observe a late fault
                return;
            }
            await cts.CancelAsync().ConfigureAwait(false); // retire the delay
            var stopped = await stop.ConfigureAwait(false);
            LogGuidingStoppedBeforeMove(op, stopped);
        } catch (Exception ex) {
            LogGuidingStopBeforeMoveFailed(ex, op);
        }
    }

    /// <summary>How long a REST goto/park/home waits for the guider to stop before moving anyway. Short on
    /// purpose: a healthy stop takes milliseconds, and the emergency stop's park rung allows 10 s.</summary>
    internal TimeSpan StopGuidingBeforeMoveTimeout { get; set; } = TimeSpan.FromSeconds(3);

    [LoggerMessage(EventId = 6370, Level = LogLevel.Warning, Message = "telescope.{Op}: the guider did not stop within {Seconds} s; moving anyway")]
    private partial void LogGuidingStopBeforeMoveTimedOut(string op, int seconds);

    [LoggerMessage(EventId = 6368, Level = LogLevel.Information, Message = "telescope.{Op}: guiding stopped first (stopped={Stopped})")]
    private partial void LogGuidingStoppedBeforeMove(string op, bool stopped);

    [LoggerMessage(EventId = 6369, Level = LogLevel.Warning, Message = "telescope.{Op}: could not stop guiding first; moving anyway")]
    private partial void LogGuidingStopBeforeMoveFailed(Exception exception, string op);

    // The safety and fault parks: never yield to the motion owner (they end Polar Align through its takeover first).
    public Task<OperationAcceptedDto> ParkAsync(ParkRequestDto request, string? idempotencyKey, CancellationToken ct) =>
        ParkAsync(request, idempotencyKey, MoveAsker.SafetyPark, ct);

    // #2066 (ARA-2) — the user's park (POST /park): counted in the motion dispatch, as a REST GoTo is.
    public Task<OperationAcceptedDto> ParkUnlessMotionOwnedAsync(ParkRequestDto request, string? idempotencyKey, CancellationToken ct) {
        ThrowUnlessPersonAdmitted(MoveKind.Park, "park");
        return ParkAsync(request, idempotencyKey, MoveAsker.Person, ct);
    }

    // #2139 — the asker's park row decides the position check and whether the park yields to the motion owner.
    private Task<OperationAcceptedDto> ParkAsync(ParkRequestDto request, string? idempotencyKey, MoveAsker asker, CancellationToken ct) {
        var yieldToOwner = MoveAdmission.Binds(asker, MoveKind.Park, MoveRule.MotionOwner);
        // No ArgumentNullException.ThrowIfNull(request): the /park endpoint substitutes
        // `request ?? new ParkRequestDto()`, so request is never null here, and the Reason field is
        // unused by the park itself — the param is kept only for the interface contract.
        _ = request;
        // Not-connected / disposed still throw synchronously (the endpoint and tests rely on it); only
        // the guider stop and the move itself are deferred.
        var client = RequireConnectedClient();
        // #2073 — read before the pose check and the guider stop, as the GoTo does: a Stop Mount or emergency
        // stop that lands after this request must win over its tracking enable and park. #2066 — a move from here on.
        var (motion, abortEpoch) = NoteMotionRequested();
        return ParkAfterGuidingStoppedAsync(client, idempotencyKey, abortEpoch, motion, asker, yieldToOwner, ct);
    }

    [SuppressMessage("Reliability", "CA2000:Dispose objects before losing scope",
        Justification = "#2066 — the dispatch scope is handed to the background send, which disposes it when the move is sent or dropped; a throw before the hand-off disposes it here.")]
    private async Task<OperationAcceptedDto> ParkAfterGuidingStoppedAsync(ITelescopeDevice client, string? idempotencyKey, long abortEpoch, long motion, MoveAsker asker, bool yieldToOwner, CancellationToken ct) {
        try {
            // #2070 — a park drives to a position the mount's model computes: refused while that model is
            // not trusted, before the leases end or the guider stops. The safety and fault parks fall back to
            // stopping tracking on this refusal.
            if (MoveAdmission.Binds(asker, MoveKind.Park, MoveRule.Pose)) {
                await ThrowIfPoseUnverifiedAsync(client, "park", ct).ConfigureAwait(false);
            }
        } catch {
            NoteMotionFailed(motion);
            throw;
        }
        // #2066 (ARA-2) — the user's park: the owner was checked when it was accepted, and Polar Align may have taken the
        // mount during the checks. Checked again and counted in one step with the owner, before the park ends anything:
        // refused once Polar Align has it, and Polar Align cannot take it while the park is on its way (to its send).
        var dispatch = yieldToOwner ? BeginRestMotionDispatchOrRefuse("telescope.park", "park", motion) : null;
        try {
            // #2066 — a park ends any routine that drives the motors (Polar Align): it counts as a stop, so the routine starts
            // no further move and fails at its next check. A Stop Mount that landed since the request still wins (below).
            abortEpoch = BumpAbortEpochUnlessAbortedSince(abortEpoch, MountStopReasons.Park, motion);
            await StopGuidingBeforeMountMoveAsync("park").ConfigureAwait(false);
            lock (_gate) { TargetLatch.NoteNonTargetCommand(); } // §57.9 — parking isn't a target command
            NoteMountCommand(w => w.NoteParkCommanded());
            _ = Task.Run(() => {
                using var sending = dispatch;
                RunControlInBackground("telescope.park", client, c => {
                    // Some mounts (e.g. iOptron) won't park from a stationary/home state with tracking off —
                    // enable tracking first (best-effort), exactly as ConformU/NINA do before parking, then
                    // issue the park. The park itself stops tracking once the mount reaches the park position.
                    // #2073 — a stop that landed after this park was accepted wins: the park is dropped rather
                    // than turning tracking back on and moving the mount after the stop.
                    SettleOnThrow(motion, () => {
                        var poseMove = BeginPoseMove(); // #2173 — the park's own motion, while its call runs and after
                        var parkSent = false;
                        try {
                            parkSent = SendMotion(motion, c, "park", c.Park, tracks: true);
                            if (!parkSent) {
                                LogParkDropped(WhyDropped(c, abortEpoch)); // #2107 — named: a second park in flight too
                            }
                        } finally {
                            if (parkSent) {
                                // #2173 review — many drivers return from Park at once: the move stays Ara's own until the
                                // mount reports AtPark or not slewing (bounded), off this control call.
                                _ = Task.Run(async () => {
                                    try {
                                        await HoldPoseMoveUntilSettledAsync(c, abortEpoch, d => d.AtPark).ConfigureAwait(false);
                                    } finally {
                                        EndPoseMove(poseMove, arrived: true);
                                    }
                                }, CancellationToken.None);
                            } else {
                                EndPoseMove(poseMove, arrived: false);
                            }
                        }
                    });
                });
            }, CancellationToken.None);
        } catch {
            dispatch?.Dispose();
            NoteMotionFailed(motion);
            throw;
        }
        return Accepted("telescope.park", idempotencyKey);
    }

    public Task<OperationAcceptedDto> UnparkAsync(string? idempotencyKey, CancellationToken ct) {
        var client = RequireConnectedClient();
        NoteMountCommand(w => w.NoteMotionCommanded());
        _ = Task.Run(() => RunControlInBackground("telescope.unpark", client, c => { c.Unpark(); NoteOtherMotionTaken(); }), CancellationToken.None);
        return Task.FromResult(Accepted("telescope.unpark", idempotencyKey));
    }

    /// <summary>A person's Find Home (the REST endpoint), checked by Move Admission's person row (#2139, record 0026).</summary>
    public Task<OperationAcceptedDto> FindHomeAsync(string? idempotencyKey, CancellationToken ct) {
        ThrowUnlessPersonAdmitted(MoveKind.Home, "home");
        var client = RequireConnectedClient(); // synchronous throw when not connected / disposed, as before
        // #2140 — a park on a parked mount does nothing; a Find Home from it is refused (the mount would throw).
        if (MoveAdmission.Binds(MoveAsker.Person, MoveKind.Home, MoveRule.Parked) && IsParkedNow()) {
            LogMountOpRejectedParked("telescope.findhome");
            throw new MountParkedException("The mount is parked: unpark it before Find Home.");
        }
        var (motion, abortEpoch) = NoteMotionRequested(); // #2066 — read at the request, and a move from here on, as Park does
        return FindHomeAfterGuidingStoppedAsync(client, idempotencyKey, abortEpoch, motion, ct);
    }

    [SuppressMessage("Reliability", "CA2000:Dispose objects before losing scope",
        Justification = "#2066 — the dispatch scope is handed to the background send, which disposes it when the move is sent or dropped; a throw before the hand-off disposes it here.")]
    private async Task<OperationAcceptedDto> FindHomeAfterGuidingStoppedAsync(ITelescopeDevice client, string? idempotencyKey, long abortEpoch, long motion, CancellationToken ct) {
        // #2173 — NINA allows Find Home at any time, so the user's Home is not refused while the position is unverified on
        // any mount whose Alpaca CanFindHome is true (ADR 0003 rule 2: no brand or driver check): it is the way out, and a
        // search seen to run that ends at Home trusts the position again by itself only for a reason that leaves the
        // mount's own model intact; otherwise the user confirms Home by eye after it (TrustPoseAfterHomeSearchAsync). A
        // mount that cannot find Home keeps the #2070 refusal, with the hand controller's search as the way out. GoTo, Park
        // and polar alignment stay refused either way, and so does the sequencer's Find Home instruction (RunMountCommandAsync).
        bool? freshCanFindHome;
        try {
            freshCanFindHome = await Task.Run(() => ReadCanFindHomeBestEffort(client), CancellationToken.None)
                .WaitAsync(PoseReadTimeout, ct).ConfigureAwait(false);
        } catch (TimeoutException) {
            freshCanFindHome = null;
        } catch {
            NoteMotionFailed(motion);
            throw;
        }
        // #2173 review — a read that failed or timed out (a slow link) falls back to the connect's capability read, so a
        // capable mount is not refused for it, and the refusal below words the same answer the decision used.
        var canFindHome = freshCanFindHome ?? CanFindHomeKnown;
        if (!canFindHome && MoveAdmission.Binds(MoveAsker.Person, MoveKind.Home, MoveRule.Pose)) {
            try {
                await ThrowIfPoseUnverifiedAsync(client, "findhome", ct, canFindHome: false).ConfigureAwait(false);
            } catch {
                NoteMotionFailed(motion);
                throw;
            }
        }
        // #2066 (ARA-2) — the user's Find Home (nothing else calls this) is counted in the dispatch as the user's park is.
        var dispatch = MoveAdmission.Binds(MoveAsker.Person, MoveKind.Home, MoveRule.MotionOwner)
            ? BeginRestMotionDispatchOrRefuse("telescope.findhome", "home", motion) : null;
        try {
            // #2066 — like a park, a Find Home ends any routine that drives the motors (Polar Align). Its send ends the leases
            // (SendMotion): one that a refused renewal left to run out must not send MoveAxis 0 in the middle of the homing.
            var fence = BumpAbortEpochUnlessAbortedSince(abortEpoch, MountStopReasons.FindHome, motion);
            await StopGuidingBeforeMountMoveAsync("findhome").ConfigureAwait(false);
            lock (_gate) { TargetLatch.NoteNonTargetCommand(); } // §57.9 — homing isn't a target command
            // FindHome blocks until the mount reaches its home switch; run it off the request
            // thread like Park/Unpark so the endpoint returns 202 and the refresh cache surfaces
            // AtHome when it settles. The panel gates this on CanFindHome.
            // No TryEnableTracking here (unlike Park): the iOptron homing that motivated the park
            // workaround executes fine from a stationary state — verified on-device, the mount moves
            // to home with tracking off — so homing doesn't need the motors pre-engaged.
            // Park semantics for the watch (matching the mediator's park and find home requests, which
            // note NoteParkCommanded before dispatch): homing ends idle-not-parked with tracking off,
            // so a motion note would leave the old expectation armed and fire a spurious TrackingLost
            // ~6 s after a normal Find Home (review finding).
            NoteMountCommand(w => w.NoteParkCommanded());
            _ = Task.Run(async () => {
                var sent = false;
                PoseReading atSend = default;
                long homeEpoch = 0;
                var poseMove = BeginPoseMove(); // #2173 — the search's own motion, until it ends or is given up on
                try {
                    using (dispatch) {
                        RunControlInBackground("telescope.findhome", client, c => {
                            // #2066 — a stop that landed after this Find Home was accepted (Stop Mount, Emergency Stop's latch, the
                            // watchdog) wins, as it does over a park or a GoTo: the homing is dropped rather than moving the mount
                            // after the stop.
                            if (AbortedSince(fence)) {
                                NoteMotionFailed(motion);
                                LogFindHomeDropped(WhyDropped(c, fence));
                                return;
                            }
                            atSend = canFindHome ? ReadPoseBestEffort(c) : default; // #2173 — where the search starts
                            homeEpoch = SessionEpoch; // #2173 — a reconnect after this voids the search
                            sent = SendMotion(motion, c, "Find Home", c.FindHome);
                            if (!sent) {
                                LogFindHomeDropped(WhyDropped(c, fence));
                            }
                        });
                    }
                    if (sent && canFindHome) {
                        await TrustPoseAfterHomeSearchAsync(client, fence, homeEpoch, atSend).ConfigureAwait(false);
                    } else if (sent) {
                        // #2173 review — a Home on a mount that says it cannot find Home (sent only from a trusted
                        // position) whose call returned at once may still move: it stays Ara's own until the mount
                        // reports Home or not slewing (bounded).
                        await HoldPoseMoveUntilSettledAsync(client, fence, d => d.AtHome).ConfigureAwait(false);
                    }
                } finally {
                    EndPoseMove(poseMove, arrived: sent);
                }
            }, CancellationToken.None);
        } catch {
            dispatch?.Dispose();
            NoteMotionFailed(motion);
            throw;
        }
        return Accepted("telescope.findhome", idempotencyKey);
    }

    public async Task SetTrackingAsync(bool enabled, CancellationToken ct) {
        var client = RequireConnectedClient();
        Interlocked.Increment(ref _trackingWrites);
        // Prompt synchronous write off the request thread (blocking ASCOM HTTP PUT), then reflect.
        // CancellationToken.None (not ct): Task.Run(lambda, ct) never schedules the lambda if ct is
        // already cancelled, which would silently skip the write — the same hazard as the abort path.
        NoteMountCommand(w => w.NoteTrackingCommanded(enabled));
        await Task.Run(() => client.Tracking = enabled, CancellationToken.None).ConfigureAwait(false);
        RefreshCacheOnce();
    }

    public async Task SetTrackingRateAsync(string rate, CancellationToken ct) {
        var client = RequireConnectedClient();
        if (!Enum.TryParse<DriveRate>(rate, ignoreCase: false, out var driveRate) || !Enum.IsDefined(driveRate)) {
            throw new ArgumentException($"Unknown tracking rate '{rate}'.", nameof(rate));
        }
        IReadOnlyList<string>? offered;
        lock (_gate) {
            offered = _capabilities?.SupportedSiderealRates;
        }
        // An empty list means the mount didn't say; let the driver decide then.
        if (offered is { Count: > 0 } && !offered.Contains(driveRate.ToString())) {
            throw new InvalidOperationException($"This mount doesn't offer the {driveRate} tracking rate.");
        }
        try {
            await Task.Run(() => client.TrackingRate = driveRate, CancellationToken.None).ConfigureAwait(false);
        } catch (ASCOM.DriverException ex) {
            // The driver's refusal (a mount that lists no rates lets it decide; InvalidValue and
            // NotImplemented derive from DriverException) is a refusal with its words (409), not a crash.
            throw new InvalidOperationException(ex.Message, ex);
        }
        RefreshCacheOnce();
    }

    [System.Diagnostics.CodeAnalysis.SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "A failed read is 'no fresh reading' (null) by contract; the caller falls back or fails its own way.")]
    public async Task<(double RaHours, double DecDegrees)?> ReadPointingNowAsync(CancellationToken ct) {
        ITelescopeDevice? client;
        lock (_gate) {
            client = _lifecycle.Live;
        }
        if (client is null) {
            return null;
        }
        try {
            var (ra, dec) = await Task.Run(() => (client.RightAscension, client.Declination), ct).ConfigureAwait(false);
            return double.IsFinite(ra) && double.IsFinite(dec) ? (ra, dec) : null;
        } catch (OperationCanceledException) {
            throw;
        } catch (Exception) {
            return null;
        }
    }

    private long _abortEpoch;

    public long AbortEpoch => Interlocked.Read(ref _abortEpoch);

    // #2066 — who raised the latest counts (Stop Mount, Emergency Stop, the watchdog, a park, a Find Home, Polar Align's own
    // stop), so a routine that sees the count change can say what stopped it. Only the last few are kept: a routine reads
    // them right after the change. Every increment happens under this lock, so a conditional bump can test and count in one step.
    private readonly object _abortReasonsGate = new();
    private readonly Queue<(long Epoch, string Reason)> _abortReasons = new();
    private const int AbortReasonsKept = 32;

    private long BumpAbortEpoch(string reason) {
        lock (_abortReasonsGate) {
            var epoch = Interlocked.Increment(ref _abortEpoch);
            _abortReasons.Enqueue((epoch, reason));
            while (_abortReasons.Count > AbortReasonsKept) {
                _abortReasons.Dequeue();
            }
            return epoch;
        }
    }

    // #2067 — the count from which on a stop drops the GoTos of the calling flow (HoldGoTosAfterStopSince).
    private static readonly AsyncLocal<long?> s_goTosHeldSince = new();
    // #2067 — how many stops the runs are being told of now, and the count before the first of them. Under _abortReasonsGate.
    private int _runsBeingTold;
    private long _beforeRunsWereTold;

    /// <inheritdoc />
    public IDisposable HoldGoTosAfterStopSince(long abortEpoch) {
        var prior = s_goTosHeldSince.Value;
        s_goTosHeldSince.Value = abortEpoch;
        return new Scope(() => s_goTosHeldSince.Value = prior);
    }

    /// <inheritdoc />
    public IDisposable HoldPlanMovesWhileRunsAreTold() {
        lock (_abortReasonsGate) {
            if (_runsBeingTold++ == 0) {
                _beforeRunsWereTold = _abortEpoch;
            }
        }
        return new Scope(() => {
            lock (_abortReasonsGate) {
                _runsBeingTold--;
            }
        });
    }

    /// <inheritdoc />
    public long PlanAbortEpoch => PlanMoveAskedAt(goTo: false);

    /// <summary>#2067 — the stop count that a move of a plan, a Center or the flip is asked for at: a later stop drops it.</summary>
    private long PlanMoveAskedAt(bool goTo) {
        lock (_abortReasonsGate) {
            var now = _runsBeingTold > 0 ? _beforeRunsWereTold : _abortEpoch;
            return goTo && s_goTosHeldSince.Value is long since && since < now ? since : now;
        }
    }

    private sealed class Scope(Action end) : IDisposable {
        private Action? _end = end;
        public void Dispose() => Interlocked.Exchange(ref _end, null)?.Invoke();
    }

    /// <summary>#2066 — a park or Find Home counts as a stop for the routines that drive the motors, unless a stop came since
    /// <paramref name="abortEpoch"/> (the request's own reading): then the request is dropped later, as before, and the count
    /// stays. Returns the reading the request fences its own steps on from here.</summary>
    internal long BumpAbortEpochUnlessAbortedSince(long abortEpoch, string reason, long? motion = null) {
        lock (_abortReasonsGate) {
            if (Interlocked.Read(ref _abortEpoch) != abortEpoch) {
                return abortEpoch;
            }
            var bumped = BumpAbortEpoch(reason);
            if (motion is long token && _pendingMotions.TryGetValue(token, out var note)) {
                note.From = bumped; // #2066 — the park or Find Home is as new as its own count
            }
            return bumped;
        }
    }

    public void FenceMotion(string reason) {
        BumpAbortEpoch(reason);
        LogMotionFenced(reason);
    }

    public string? AbortReasonSince(long abortEpoch, string? except) {
        lock (_abortReasonsGate) {
            foreach (var (epoch, reason) in _abortReasons) {
                if (epoch > abortEpoch && !string.Equals(reason, except, StringComparison.Ordinal)) {
                    return reason;
                }
            }
        }
        return null;
    }

    public IReadOnlyList<string>? AbortReasonsSince(long abortEpoch) {
        lock (_abortReasonsGate) {
            // Every count is queued with its reason under this lock (BumpAbortEpoch), one epoch apart: the reasons since are
            // all kept exactly when the queue holds one for each count after abortEpoch.
            var since = Interlocked.Read(ref _abortEpoch) - abortEpoch;
            if (since <= 0) {
                return [];
            }
            var kept = _abortReasons.Where(r => r.Epoch > abortEpoch).Select(r => r.Reason).ToList();
            return kept.Count == since ? kept : null;
        }
    }

    // #2066 — the motion commands (a GoTo or slew, a park, a Find Home; REST, sequencer or mediator) and the abort-count
    // reading each carries, from when it was asked for: a stop counted since then drops it, so it is no newer than that stop.
    // What follows says GoTo; #2067 — it holds for a park and a Find Home that a stop overtook too.
    // A raced GoTo whose latest count is a stop is not aborted again when a command at least as new as that stop reached the mount: the user moved the mount after the stop,
    // and an AbortSlew now would stop the newer move. A command whose call is on the wire when the raced GoTo returns may yet
    // be refused, so the GoTo's second abort is kept back (MountStops.Abort) until it settles: sent if the command fails and
    // nothing else as new is left. A command still in its checks (a guider stop, a pose or system read, a pier-side settle)
    // does not hold the abort back: that would leave the mount driving on to the stopped GoTo's target for as long as the
    // checks take. The abort goes out at once, and every command waits for an abort on its way (MountStops.OnTheirWay) before its own
    // call, so the abort cannot reach the mount after it. Guarded by _abortReasonsGate.
    private sealed class PendingMotion(long from = 0, bool mayBeIgnored = false) {
        /// <summary>#2067 — a mount that slews may ignore the command (a flip's pier-side write), so it stands in for no older
        /// move: that one's second abort goes out all the same.</summary>
        public bool MayBeIgnored => mayBeIgnored;
        /// <summary>The abort-count reading.</summary>
        public long From { get; set; } = from;
        /// <summary>The mount the command's call is on its way to (from <see cref="SendMotion"/> on); null until then.</summary>
        public MountStops? OnTheWireTo { get; set; }
        /// <summary>#1185 — the count of calls when it last went a step on: at the end of its checks, then again at its own call; 0
        /// before that. Only two calls that have started compare by it; one that has not comes after them (<see cref="NewerMove"/>).</summary>
        public long Order { get; set; }
        /// <summary>#2503 — what the mount made of it.</summary>
        public MotionOutcome Outcome { get; set; }
        private volatile bool _withdrawn;
        /// <summary>#2503 — whoever asked for it does not want it any more: it is dropped, unless its call has started.</summary>
        public bool Withdrawn { get => _withdrawn; set => _withdrawn = value; }
    }

    private enum MotionOutcome {
        /// <summary>Its call has not started.</summary>
        NotCalled,
        /// <summary>Its call has not come back.</summary>
        Called,
        Taken,
        /// <summary>Refused by the mount, or dropped before its call.</summary>
        NotTaken,
        /// <summary>The call failed, but nobody refused it: no answer, or a plain driver error, as a bridge reports an answer of the
        /// mount that it lost. The mount may have taken it.</summary>
        NoAnswer,
    }

    /// <summary>#2067 — an AbortSlew that a stop still owes the mount: the second one behind a move that the stop overtook, the
    /// flip watchdog's, or one the mount did not take (<see cref="OweLostStop"/>). <see cref="CheckLeases"/> sends it, again and
    /// again until the mount takes an AbortSlew, or a move at least as new as the stop (<paramref name="epoch"/>, its count).</summary>
    private sealed class OwedAbort(long epoch, string reason, string? what) {
        public long Epoch => epoch;
        public string Reason => reason;
        /// <summary>The move it stops, for the log; null for the watchdog's.</summary>
        public string? What => what;
        /// <summary>A stop the mount did not take, wanted only until the mount is seen standing still.</summary>
        public bool UntilStill { get; init; }
        /// <summary>What the readings since then say about that. Only the refresh uses it.</summary>
        public PolarAlignService.StillWatch Still { get; } = new();
        /// <summary>When it is due; <see cref="DateTimeOffset.MaxValue"/> while one is on its way.</summary>
        public DateTimeOffset At { get; set; }
    }

    internal DateTimeOffset? OwedAbortDue => CurrentStops.Abort?.At; // for tests

    private readonly Dictionary<long, PendingMotion> _pendingMotions = new();
    private long _nextMotionToken;
    // #1185 — the calls that move the mount, counted as they start, and the newest one the mount took (LeftMotionTurn).
    private long _motionOrder;
    private long _motionTaken;
    private long _otherMotionTaken; // the newest one of NoteOtherMotionTaken, in the same order
    private long _motionUnanswered; // #2503 — the newest one with no answer

    /// <summary>How long a motion command waits for a raced GoTo's second abort, or a lease's stop, to reach the mount before
    /// its own call.</summary>
    internal TimeSpan ReAbortWaitBound { get; set; } = TimeSpan.FromSeconds(15);

    /// <summary>#2066 — notes a motion command on its way; returns the token <see cref="NoteMotionSent"/> or
    /// <see cref="NoteMotionFailed"/> settles. <paramref name="abortEpoch"/> is the abort count when it was asked for.</summary>
    private long NoteMotionDispatched(long abortEpoch, bool mayBeIgnored = false) => NoteMotionDispatched(new PendingMotion(abortEpoch, mayBeIgnored));

    private long NoteMotionDispatched(PendingMotion note) {
        lock (_abortReasonsGate) {
            var token = ++_nextMotionToken;
            _pendingMotions[token] = note;
            return token;
        }
    }

    /// <summary>#2066 — a REST move noted at its request: its reading and token, read and noted in one step.
    /// <paramref name="held"/>: the note to use, of a routine that asks later what became of its GoTo (<see cref="HeldSlew"/>).</summary>
    private (long Token, long AbortEpoch) NoteMotionRequested(PendingMotion? held = null) {
        lock (_abortReasonsGate) {
            var epoch = Interlocked.Read(ref _abortEpoch);
            var note = held ?? new PendingMotion();
            note.From = epoch;
            return (NoteMotionDispatched(note), epoch);
        }
    }

    /// <summary>#2066 — the mount took the command: it replaces a raced GoTo, whose kept-back abort is dropped.</summary>
    private void NoteMotionSent(long token) {
        lock (_abortReasonsGate) {
            if (!_pendingMotions.Remove(token, out var note) || note.OnTheWireTo is not { } stops) {
                return;
            }
            note.Outcome = MotionOutcome.Taken;
            _motionTaken = Math.Max(_motionTaken, note.Order);
            if (note.MayBeIgnored) {
                return;
            }
            stops.AcceptedMotionFrom = Math.Max(stops.AcceptedMotionFrom, note.From);
            if (stops.Abort is { } owed && note.From >= owed.Epoch) {
                stops.Abort = null;
            }
        }
    }

    /// <summary>#2066 — the command was refused or dropped and moved nothing. A raced GoTo's second abort that waited on it
    /// is sent now, unless another command as new is still on its way or reached the mount. <paramref name="noAnswer"/>: the
    /// mount may have taken it after all.</summary>
    private void NoteMotionFailed(long token, bool noAnswer = false) {
        lock (_abortReasonsGate) {
            if (!_pendingMotions.Remove(token, out var note)) {
                return;
            }
            note.Outcome = noAnswer ? MotionOutcome.NoAnswer : MotionOutcome.NotTaken;
            if (noAnswer) {
                _motionUnanswered = Math.Max(_motionUnanswered, note.Order);
            }
            if (note.OnTheWireTo?.Abort is null) {
                return;
            }
        }
        _ = Task.Run(CheckLeases, CancellationToken.None);
    }

    /// <summary>#2066 — an AbortSlew or a lease's stop (#2067) is going out: a command that starts its call from now on waits for it
    /// (<see cref="SendMotion"/>). Under _abortReasonsGate, in the same step that decides the abort.</summary>
    private static TaskCompletionSource ReAbortOnItsWayLocked(MountStops stops) {
        var sent = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
        stops.OnTheirWay = stops.OnTheirWay.IsCompleted ? sent.Task : Task.WhenAll(stops.OnTheirWay, sent.Task);
        return sent;
    }

    /// <summary>#2066 — sends a noted motion command and settles its note: sent when the call returns, failed when it throws.
    /// A raced GoTo's second abort already on its way goes first: the command waits for it (bounded), so the abort cannot
    /// reach the mount after the command and stop it. From here on the command is on the wire: a raced GoTo that returns now
    /// keeps its abort back for it.
    /// <para>#2067 — a motor that runs, or may run, is stopped first: a GoTo does not end a motor's own move on every mount, and
    /// a driver may drop a move for a stop that comes after it. The command waits for these stops too, then turns tracking on
    /// (<paramref name="tracks"/>, for a GoTo and a park, #2073): some mounts refuse either without it (ITelescopeV4; an iOptron
    /// does not park from a stationary state), and a stop may turn it off. All that takes seconds on a slow link: a stop that
    /// came since the command was asked for, up to its own call, drops it: false, nothing was sent, and tracking is as the stop
    /// left it. A motor whose stop the mount did not take yet, or whose start lands after the command, still gets a MoveAxis 0:
    /// it ends that motor and not the command on most mounts, and one that the stop ends is better than a motor that nobody
    /// stops.</para>
    /// <para>So does a disconnect by the user since (<see cref="UserLeft"/>): the command would go out behind its AbortSlew, with
    /// nobody left to stop the mount.</para>
    /// <para>#2503 — and so does whoever asked for it, by taking it back (<see cref="PendingMotion.Withdrawn"/>).</para>
    /// <para>A stop that came while the command was on its way may have reached the mount first, which then moves after it: the
    /// mount is stopped again (<see cref="StopAgainIfOvertaken"/>). <paramref name="what"/> names the command in the log.</para></summary>
    private bool SendMotion(long token, ITelescopeDevice client, string what, Action send, bool tracks = false) {
        var note = NoteMotionOnTheWire(token, client);
        var asked = note.From;
        var stops = StopsOf(client);
        if (!AbortedSince(asked) && !note.Withdrawn) {
            stops.Lease.StopAll();
            SendDueStops(stops);
            WaitForReAbort(stops);
        }
        if (note.Withdrawn) {
            NoteMotionFailed(token);
            return false;
        }
        var (trackingTurnedOn, trackingWrites) = (false, TrackingWriteCount);
        if (tracks) {
            if (!TryEnableTrackingUnlessAborted(client, asked, out trackingTurnedOn)) {
                NoteMotionFailed(token);
                return false;
            }
            WaitForReAbort(stops);
        }
        var userLeft = UserLeft(client);
        bool stopped, dropped;
        lock (_abortReasonsGate) { // #2503 — in one step: a stop is counted before this place among the calls is given, or sees it
            stopped = AbortedSince(asked) || userLeft;
            dropped = stopped || note.Withdrawn;
            if (!dropped) {
                stops.MoveSent = true;
                note.Order = ++_motionOrder;
                note.Outcome = MotionOutcome.Called;
            }
        }
        if (dropped) {
            NoteMotionFailed(token);
            if (stopped) {
                TurnTrackingOffAgain(client, trackingTurnedOn);
            } else if (trackingTurnedOn) {
                TurnTrackingOffAgainUnlessNeeded(note, client, stops, trackingWrites);
            }
            return false;
        }
        try {
            send();
        } catch (Exception ex) {
            var canceled = ex.GetType() == typeof(OperationCanceledException);
            NoteMotionFailed(token, noAnswer: !(canceled || IsRefusal(ex) || IsSuperseded(ex)));
            if (AlpacaTelescopeDevice.IsNoAnswer(ex)) {
                StopAgainIfOvertaken(stops, what, asked); // the mount may have taken it
            } else if (canceled) {
                TurnTrackingOffAgain(client, trackingTurnedOn); // whoever asked for it does not want it any more: it was not sent
            }
            throw;
        }
        NoteMotionSent(token);
        StopAgainIfOvertaken(stops, what, asked);
        return true;
    }

    /// <summary>#2066 (ADR rule 3) — a stop that landed while the command was on the wire (Emergency Stop's latch, Stop Mount,
    /// the watchdog) may have reached the mount before the command did: the mount then moves after the stop. It is aborted
    /// again, under the stop's own reason; the stop is already counted. A park or Find Home counts too, but nobody stops a move
    /// with it: with no other count since, this move is left alone.
    /// A GoTo, park or Find Home sent after the latest stop is the user's newer move: it is not aborted once the mount took it. One whose call
    /// is on the wire may yet be refused: the second abort is kept back, and sent if it is (<see cref="NoteMotionFailed"/>).
    /// One still in its checks does not hold the abort back: it goes out now, and that move waits for it. One that failed
    /// stands in for nothing.</summary>
    private void StopAgainIfOvertaken(MountStops stops, string what, long asked) {
        if (!AbortedSince(asked)) {
            return;
        }
        var (move, stop, newer) = OweAbortSince(stops, asked, what);
        ArmLeaseTimer(true);
        if (move is not null) {
            LogNotAbortedAgainMoveWins(what, move);
        } else if (newer == NewerMotionState.Sent) {
            LogNotAbortedAgainNewerCommand(what);
        } else if (newer == NewerMotionState.Pending) {
            LogReAbortKeptBack(what);
        } else {
            if (stop is null) {
                // The counts since the reading are no longer kept (more than AbortReasonsKept came while the command was on
                // the wire): the stop's reason is lost. Abort anyway, under a stand-in reason, and say so.
                LogAbortReasonUnknown(what);
            }
            CheckLeases(); // on the command's own thread, which its call blocked too
        }
    }

    /// <summary>#2066 — the command's checks are done and its calls start now: a raced GoTo that returns from here on keeps
    /// its second abort back for it. Returns its note.</summary>
    private PendingMotion NoteMotionOnTheWire(long token, ITelescopeDevice client) {
        var stops = StopsOf(client);
        lock (_abortReasonsGate) {
            var note = _pendingMotions[token];
            note.OnTheWireTo = stops;
            note.Order = ++_motionOrder;
            return note;
        }
    }

    /// <summary>#1185 — the mount took a move that is not noted on its way: the direction pad, or an unpark. #2503 — it does not
    /// replace a GoTo: on some mounts the GoTo goes on under it.</summary>
    private void NoteOtherMotionTaken() {
        lock (_abortReasonsGate) {
            _otherMotionTaken = ++_motionOrder;
        }
    }

    /// <summary>Waits for the stops that are on their way to the mount.</summary>
    private void WaitForReAbort(MountStops stops) {
        Task reAbort;
        lock (_abortReasonsGate) {
            reAbort = stops.OnTheirWay;
        }
        if (reAbort.IsCompleted) {
            return;
        }
        LogMoveWaitsForReAbort();
        if (!reAbort.Wait(ReAbortWaitBound)) {
            LogMoveReAbortWaitExpired((int)ReAbortWaitBound.TotalSeconds);
        }
    }

    /// <summary>#2066 — runs a noted move's steps; a throw before its send settles the note as failed (never left on its way).</summary>
    private void SettleOnThrow(long token, Action steps) {
        try {
            steps();
        } catch {
            NoteMotionFailed(token); // a no-op once SendMotion settled it
            throw;
        }
    }

    private enum NewerMotionState { None, Pending, Sent }

    // Under _abortReasonsGate. Only a command on the wire is Pending: one still in its checks has not started its call, and
    // waits for the abort before it does (SendMotion).
    private NewerMotionState NewerMotion(MountStops stops, long epoch) =>
        stops.AcceptedMotionFrom >= epoch ? NewerMotionState.Sent
        : _pendingMotions.Values.Any(note => note.OnTheWireTo == stops && !note.MayBeIgnored && note.From >= epoch) ? NewerMotionState.Pending
        : NewerMotionState.None;

    // Under _abortReasonsGate. The mount took a command after this one, or may have (MotionOutcome.NoAnswer).
    private bool MayBeReplaced(PendingMotion note) => _motionUnanswered > note.Order || NewerMove(note) == NewerMotionState.Sent;

    // Under _abortReasonsGate. By the order of the calls: whether another command has come after this one, or will: its checks
    // are done, but its call has not started.
    private NewerMotionState NewerMove(PendingMotion note) =>
        _motionTaken > note.Order ? NewerMotionState.Sent
        : _pendingMotions.Values.Any(other => other != note && other.Order > 0
            && (other.Outcome is MotionOutcome.NotCalled || other.Order > note.Order)) ? NewerMotionState.Pending
        : NewerMotionState.None;

    /// <summary>#2066 — what a raced GoTo whose PUT returned after the counts since <paramref name="abortEpoch"/> does.
    /// <c>Move</c> is the park or Find Home, when nothing else was counted: no stop. <c>Stop</c> is the latest count that is
    /// a stop, the reason the re-abort carries (null when it is no longer kept). <c>Newer</c>: a motion command at least as
    /// new as that stop reached the mount (<c>Sent</c>), or its call is on the wire (<c>Pending</c>). Unless it was sent, the
    /// second abort is owed from here on (<see cref="OwedAbort"/>): it waits for a command on the wire, and goes out if that
    /// command fails.</summary>
    private (string? Move, string? Stop, NewerMotionState Newer) OweAbortSince(MountStops stops, long abortEpoch, string what) {
        lock (_abortReasonsGate) {
            string? stop = null;
            var stopEpoch = _abortReasons.Peek().Epoch - 1; // the last count no longer kept, when none of the kept ones is a stop
            foreach (var (epoch, reason) in _abortReasons) {
                if (epoch > abortEpoch && reason is not (MountStopReasons.Park or MountStopReasons.FindHome)) {
                    (stop, stopEpoch) = (reason, epoch);
                }
            }
            if (stop is null && stopEpoch <= abortEpoch) {
                return (_abortReasons.Last().Reason, null, NewerMotionState.None);
            }
            var newer = NewerMotion(stops, stopEpoch);
            if (newer != NewerMotionState.Sent) {
                stops.Abort = new OwedAbort(stopEpoch, stop ?? MountStopReasons.UserRequest, what);
            }
            return (null, stop, newer);
        }
    }

    // #2089 — bumped by ResetSessionLocked (adopt, disconnect, trip): a new mount session.
    private long _sessionEpoch;

    public long SessionEpoch => Interlocked.Read(ref _sessionEpoch);

    // #2067 — when that session began, on SessionClock.
    private long _sessionBegan;
    internal TimeProvider SessionClock { get; init; } = TimeProvider.System;

    /// <inheritdoc />
    public TimeSpan? ConnectedFor => _lifecycle.Live is null ? null : SessionClock.GetElapsedTime(Interlocked.Read(ref _sessionBegan));

    /// <summary>#2067 — a motor command that takes this long or longer is named in the log, with the seconds until the
    /// driver took it apart from the seconds the read-back of the mount's state took.</summary>
    internal TimeSpan MoveAxisSlowAfter { get; set; } = TimeSpan.FromSeconds(1);

    public Task MoveAxisAsync(int axis, double rate, int? leaseMs, CancellationToken ct) =>
        MoveAxisAsync(axis, rate, leaseMs, unlessAbortedSince: null, ct);

    public async Task MoveAxisAsync(int axis, double rate, int? leaseMs, long? unlessAbortedSince, CancellationToken ct) {
        // ct is intentionally NOT honored — see the ITelescopeService.MoveAxisAsync contract: a stop
        // must always run to completion even if the request token cancelled, or a dropped token could
        // strand the mount in motion (the same panic-stop reasoning as AbortSlewAsync). Discarded
        // explicitly so the omission reads as deliberate, not an oversight.
        _ = ct;
        // The direction pad tags nothing: its renewals count from the press they belong to. A held arrow would otherwise
        // start the motor again after every stop, also one sent from another device. Without a lease each ask is its own press.
        // Asked before anything else: an arrow that is held while the mount is away is still the same press once it is back.
        var asksForPad = rate != 0 && leaseMs is not null && unlessAbortedSince is null;
        var stopsAtStart = asksForPad ? CurrentStops.Lease.PressBeganAt(axis, leaseMs!.Value, LeaseClock.GetUtcNow(), AbortEpoch)
            : unlessAbortedSince ?? AbortEpoch;
        var client = RequireConnectedClient();
        var lease = StopsOf(client).Lease;
        // #2070 — a routine's motor move (polar alignment, the only unlessAbortedSince caller) turns the
        // mount from where its model says it is: refused while that is unverified. The pad's own nudge
        // (no unlessAbortedSince) and every stop stay allowed, so the user can always back the mount off.
        if (unlessAbortedSince is not null && rate != 0 && !double.IsNaN(rate)) {
            await ThrowIfPoseUnverifiedAsync(client, "moveaxis", CancellationToken.None).ConfigureAwait(false);
            await WaitForLeaseStopAsync(client).ConfigureAwait(false); // #2067 — before the stop count is checked below
        }
        // Manual nudge: start (rate != 0) or stop (rate 0) constant-rate motion on one axis. The
        // direction pad sends a rate on press and 0 on release; AbortSlew (the Stop button) is the
        // backstop that halts all axes.
        // #1064/#1072 — the daemon is the guard on hardware motion, not the client's speed picker: a
        // nonzero rate is SNAPPED into the axis's reported rate bands (sign preserved): above the top
        // band → its max; below the lowest band → its min while within 4x of it (#1085: any slower
        // is refused rather than sped up); in a gap between bands → the nearest band edge. An axis
        // with no usable rate refuses the nudge (409) rather than forwarding an unbounded rate. A
        // stop (rate 0) is never gated — it must always reach the driver.
        // The bands come from the session cache (read with the capabilities), never a device
        // round-trip here: the press leg must reach the driver as fast as the release leg.
        // #1078 — a secondary axis whose AxisRates never answered (driver bug: CanMoveAxis true,
        // AxisRates(Secondary) throws) borrows the primary's bands rather than losing N/S for the
        // session (BandsForAxis); the picker applies the same "primary set as-is" fallback.
        IReadOnlyList<(double Min, double Max)>? bands;
        bool borrowedPrimary;
        lock (_gate) {
            bands = BandsForAxis(_axisBands, axis, out borrowedPrimary);
        }
        var axisEnum = (TelescopeAxis)axis;
        var effective = SnapMoveAxisRate(rate, bands);
        if (borrowedPrimary && rate != 0 && Interlocked.Exchange(ref _secondaryFallbackLogged, 1) == 0) {
            LogSecondaryBandsBorrowed(_logger);
        }
        // #1649 — a stop or an unleased move ends any lease on this axis before the driver call; a
        // leased move starts its deadline only once the mount took it. A renewal at the speed the
        // axis already moves at only extends the lease: the driver is not asked again.
        // A routine's renewal after a stop (Stop Mount, Emergency Stop, a park or Find Home) would extend or restart its
        // motor: refuse it. #2066 — checked before the renewal, not after it: Emergency Stop's first step and a park count
        // the stop without cancelling the leases, so a renewal that only extended a lease would outlive them. A refused
        // renewal lets the lease run out, and the lease timer stops the axis.
        var starts = effective != 0;
        if (stopsAtStart is not long since) {
            throw new InvalidOperationException("the mount was stopped for another move, or disconnected, after this move began; the move is not restarted");
        }
        if (starts && AbortedSince(since)) {
            throw new InvalidOperationException($"the mount was stopped ({StoppedSinceWords(since)}) after this move began; the move is not restarted");
        }
        if (!starts || leaseMs is null) {
            lease.LetGo(axis);
        }
        if (starts && leaseMs is int renewMs && lease.TryRenew(axis, effective, renewMs, LeaseClock.GetUtcNow())) {
            NotePoseAxis(axis, moving: true); // #2070 — still Ara's move
            return;
        }
        // Logged once per driver call, not on every lease renewal (a polar-align move renews four times a second).
        if (rate != 0 && !double.IsNaN(rate) && effective != rate) {
            LogMoveAxisRateSnapped(_logger, axis, rate, effective);
        }
        NoteMountCommand(w => w.NoteMotionCommanded());
        NotePoseAxis(axis, moving: starts); // #2070
        var command = lease.Begin(axis, starts);
        if (starts && leaseMs is int unansweredMs) {
            // #2067 — its lease runs from its answer, or from here once the time a stop gets is over: the motor may run by then.
            lease.Owe(command, LeaseClock.GetUtcNow() + TimeSpan.FromSeconds(AlpacaTelescopeDevice.MotionTimeoutSeconds) + TimeSpan.FromMilliseconds(MoveAxisLease.Clamp(unansweredMs)));
            ArmLeaseTimer(true);
        }
        if (asksForPad) {
            lease.Asked(axis);
        }
        var began = Stopwatch.GetTimestamp();
        try {
            try {
                await Task.Run(() => client.MoveAxis(axisEnum, effective), CancellationToken.None).ConfigureAwait(false);
            } finally {
                if (asksForPad) {
                    lease.Answered(axis, leaseMs!.Value, LeaseClock.GetUtcNow());
                }
            }
        } catch (ASCOM.DriverException ex) when (IsSuperseded(ex)) {
            // A driver that queues motion (AlpacaBridge) replaced this move with a newer one before
            // it reached the mount: the newer command decides, so this is not a failure (rig,
            // 2026-11-11: a short pad press read "Couldn't move the mount").
            LogMoveAxisSuperseded(_logger, axis, effective);
            if (starts) {
                RestoreLease(client, command);
            }
            return;
        } catch (Exception ex) {
            if (!starts) {
                OweStop(client, command, ex);
            } else if (IsRefusal(ex)) {
                RestoreLease(client, command);
            } else {
                // #2067 — no answer from the driver, or an error that refused nothing (a bridge reports an answer of the mount that it
                // lost that way): the motor may have started, and the caller is told that it did not.
                LogMoveAxisStartUnanswered(_logger, ex, axis, effective, Stopwatch.GetElapsedTime(began).TotalSeconds);
                await StartEndedAsync(client, command, effective, leaseMs: null, stop: true).ConfigureAwait(false);
            }
            throw;
        }
        var driverTook = Stopwatch.GetElapsedTime(began);
        if (!starts) {
            lease.Stopped(command);
        }
        if (effective != 0) {
            NoteOtherMotionTaken();
        }
        // An abort that landed between the check above and the driver call: the move may have reached the mount
        // after the AbortSlew, so stop the axis again rather than leave it running.
        var raced = starts && AbortedSince(since);
        if (starts) {
            await StartEndedAsync(client, command, effective, leaseMs, stop: raced).ConfigureAwait(false);
        }
        if (raced && unlessAbortedSince is not null) { // the pad hears it from its next renewal, which is refused
            throw new InvalidOperationException($"the mount was stopped ({StoppedSinceWords(since)}) while this move started; the axis is stopped again");
        }
        // #2067 — the caller has its answer before the read-back: on a slow link that takes many times as long as the command.
        _ = Task.Run(() => {
            var readBackBegan = Stopwatch.GetTimestamp();
            RefreshCacheOnce();
            var readBackTook = Stopwatch.GetElapsedTime(readBackBegan);
            if (driverTook + readBackTook >= MoveAxisSlowAfter) {
                LogMoveAxisSlow(_logger, axis, effective, driverTook.TotalSeconds, readBackTook.TotalSeconds);
            }
        }, CancellationToken.None);
    }

    /// <summary>#2067 — a start came back from the driver, or never will: its lease runs from here. When a stop was sent since,
    /// or <paramref name="stop"/>, the motor may run behind that stop, and the axis is stopped again now (and until the mount
    /// takes it): whoever sent the start or the stop believes that it stands. On <paramref name="client"/>, which the start went
    /// out on, when the user disconnected the mount meanwhile.</summary>
    private async Task StartEndedAsync(ITelescopeDevice client, AxisCommand start, double rate, int? leaseMs, bool stop) {
        var stops = StopsOf(client);
        var stopDue = stops.Lease.Ended(start, rate, leaseMs, LeaseClock.GetUtcNow(), stop);
        ArmLeaseTimer(true);
        if (stopDue) {
            lock (_gate) {
                stops.LateStart = (client, LeaseClock.GetUtcNow() + LateStartStopsFor);
            }
            await Task.Run(CheckLeases, CancellationToken.None).ConfigureAwait(false);
        }
    }

    /// <summary>#2067 — long enough for a few stops that each get no answer (8 s). Not for good: the mount may be somebody else's
    /// by then, and the next connection sends what is still owed (<see cref="KeptOnceLetGo"/>).</summary>
    private static readonly TimeSpan LateStartStopsFor = TimeSpan.FromSeconds(30);

    /// <summary>#2067 — how soon a stop the mount did not take is sent again (after the failed one ended).</summary>
    private static readonly TimeSpan OwedStopRetry = TimeSpan.FromSeconds(1.5);

    /// <summary>#2067 — the mount did not take this stop: it is sent again (<see cref="CheckLeases"/>) until one is taken or a
    /// newer start replaces it. False when nothing is owed: on an axis Ara has not started, on a mount that is parked, or for a stop the
    /// driver replaced with a newer command.</summary>
    private bool OweStop(ITelescopeDevice client, AxisCommand command, Exception ex) {
        var stops = StopsOf(client);
        if (ex is ASCOM.ParkedException || IsSuperseded(ex)) {
            stops.Lease.Stopped(command);
            return false;
        }
        var due = LeaseClock.GetUtcNow() + OwedStopRetry;
        if (!stops.Lease.Owe(command, due)) {
            return false;
        }
        ArmLeaseTimer(true);
        if (StopTarget(stops, due) is null) {
            LogMoveAxisStopOwedOnceConnected(_logger, command.Axis);
        } else if (!command.IsRepeat) { // said once: the tries may go on for hours
            LogMoveAxisStopOwed(_logger, command.Axis, OwedStopRetry.TotalSeconds);
        }
        return true;
    }

    /// <summary>#2067 — the mount did not carry out this start: the axis goes on as before it, and so does its lease or the
    /// stop it was owed. Nothing changes when Ara sent the axis a newer command.</summary>
    private void RestoreLease(ITelescopeDevice client, AxisCommand start) {
        StopsOf(client).Lease.Refused(start);
        ArmLeaseTimer(true);
    }

    /// <summary>#2067 — a routine's motor start waits, as a GoTo does, for a lease's stop that is on its way to the mount.</summary>
    private Task WaitForLeaseStopAsync(ITelescopeDevice client) => Task.Run(() => WaitForReAbort(StopsOf(client)), CancellationToken.None);

    /// <summary>#2107 — who stopped the mount since <paramref name="since"/>, for a refused renewal's sentence: the stop
    /// from outside the routine when there is one (Polar Align reads its own stop last), else whatever counted.</summary>
    private string StoppedSinceWords(long since) =>
        MountStopReasons.Describe(AbortReasonSince(since, except: MountStopReasons.PolarAlign) ?? AbortReasonSince(since, except: null));

    /// <summary>#2067 — why a move was not sent (<see cref="SendMotion"/>), for the log.</summary>
    private string WhyDropped(ITelescopeDevice client, long? since = null) => UserLeft(client) ? "the mount was disconnected"
        : since is long epoch ? $"the mount was stopped ({StoppedSinceWords(epoch)})" : "the mount was stopped";

    /// <summary>#2067 — the driver refused a motor's start, or a move (#2503), so nothing moves: the ASCOM errors that say so. Any other one leaves it
    /// open.</summary>
    private static bool IsRefusal(Exception ex) => ex is ASCOM.InvalidValueException or ASCOM.NotImplementedException or ASCOM.ParkedException
        or ASCOM.InvalidOperationException or ASCOM.NotConnectedException or ASCOM.SlavedException;

    internal static bool IsSuperseded(Exception ex) =>
        ex.Message.Contains("superseded", StringComparison.OrdinalIgnoreCase);

    /// <summary>#1649 — stops every leased axis whose renewals stopped, and sends a stop the mount did not take, or an abort it
    /// is owed, again (#2067) (the timer's tick; internal for tests).</summary>
    internal void CheckLeases() {
        MountStops[] mounts;
        lock (_gate) {
            var current = CurrentStops;
            mounts = [current, .. _stopsByMount.Values.Where(stops => stops != current)]; // the connected one first: the others may take long
        }
        foreach (var stops in mounts) {
            if (TakeDueStops(stops) is { } due) {
                SendStops(due.Client, due.Axes, due.Abort, due.Sent);
            }
        }
    }

    /// <summary>As <see cref="CheckLeases"/>, without waiting for the stops: they are on their way when this returns, so a move
    /// sent after it waits for them.</summary>
    private void SendDueStops(MountStops stops) {
        ArmLeaseTimer(true);
        if (TakeDueStops(stops) is { } due) {
            _ = Task.Run(() => SendStops(due.Client, due.Axes, due.Abort, due.Sent), CancellationToken.None);
        }
    }

    /// <summary>The stops that are due, taken in one step: a GoTo, park or Find Home sent from here on waits for them
    /// (<c>Sent</c>, <see cref="SendMotion"/>). Null when none is.</summary>
    private (ITelescopeDevice Client, IReadOnlyList<AxisCommand> Axes, OwedAbort? Abort, TaskCompletionSource Sent)? TakeDueStops(MountStops stops) {
        var client = StopTarget(stops, LeaseClock.GetUtcNow());
        if (client is not null) { // a mount that is gone (a §42.3 trip) keeps its leases: the stop goes out once it is back
            var selected = CurrentStops == stops;
            lock (_abortReasonsGate) {
                var now = LeaseClock.GetUtcNow();
                var axes = stops.Lease.TakeExpired(now);
                // The abort not while a newer move is on the wire: the mount may take that one. Nor to a mount the user left for
                // another: it waits until that one is back.
                if (selected && stops.Abort is { } abort && abort.At <= now && NewerMotion(stops, abort.Epoch) == NewerMotionState.None) {
                    abort.At = DateTimeOffset.MaxValue;
                    return (client, axes, abort, ReAbortOnItsWayLocked(stops));
                }
                if (axes.Count > 0) {
                    return (client, axes, null, ReAbortOnItsWayLocked(stops));
                }
            }
        } else {
            lock (_gate) {
                DropOnceLongGoneLocked(stops);
            }
        }
        ArmLeaseTimer(false);
        return null;
    }

    /// <summary>Where a stop that is due <paramref name="at"/> goes: to the mount it is owed to, when that one is connected. Else
    /// to the device that took a start after the user let go of it (<see cref="MountStops.LateStart"/>), for a while: a driver that
    /// took its start takes its stop. Null: it goes out once that mount is connected again. Never to another mount.</summary>
    private ITelescopeDevice? StopTarget(MountStops stops, DateTimeOffset at) {
        lock (_gate) {
            var selected = CurrentStops == stops;
            if (selected && _lifecycle.Live is { } live) {
                return live;
            }
            return stops.LateStart.Device is not { } device || at > stops.LateStart.Until || _lifecycle.IsCurrent(device)
                || (selected && _lifecycle.State == EquipmentConnectionState.Connecting) ? null : device; // a new connection sends it itself
        }
    }

    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "Timer-callback boundary: the expired-lease stop is a blocking ASCOM MoveAxis(0) that can throw arbitrary driver/HTTP exceptions; an exception escaping a timer callback crashes the process. The failure is logged and the next axis is still stopped. CA1031's log-and-recover boundary applies.")]
    private void SendStops(ITelescopeDevice client, IReadOnlyList<AxisCommand> axes, OwedAbort? abort, TaskCompletionSource sent) {
        var stops = StopsOf(client);
        var taken = false;
        try {
            if (abort is not null) {
                if (abort.What is { } what) {
                    LogAbortedAgain(what, abort.Reason);
                }
                AbortSlewCoreAsync(client, abort.Reason, rethrow: false, counted: true).GetAwaiter().GetResult();
                // One the mount took stopped these axes too. One it did not take is no stop: each axis still gets its own now.
                axes = [.. axes.Select(stops.Lease.StopStillDue).OfType<AxisCommand>()];
            }
            foreach (var command in axes) {
                if (!stops.Lease.IsLatest(command)) {
                    continue; // while the abort or the other axis's stop went out, this one got a newer command: a stop now would end that
                }
                try {
                    if (CurrentStops == stops) { // else another mount's watch and position
                        if (!command.IsRepeat) {
                            NoteMountCommand(w => w.NoteMotionCommanded());
                        }
                        NotePoseAxis(command.Axis, moving: false); // #2070
                    }
                    client.MoveAxis((TelescopeAxis)command.Axis, 0);
                    if (command.IsRepeat && CurrentStops == stops) {
                        // Only one that was taken may turn tracking off. Told before each try, the watch would never see that it is off.
                        NoteMountCommand(w => w.NoteMotionCommanded());
                    }
                    stops.Lease.Stopped(command);
                    taken = true;
                    LogMoveAxisLeaseExpired(_logger, command.Axis);
                } catch (Exception ex) {
                    if (!command.IsRepeat) {
                        LogMoveAxisLeaseStopFailed(_logger, ex, command.Axis);
                    }
                    OweStop(client, command, ex);
                }
            }
        } finally {
            sent.TrySetResult(); // whatever went wrong: the moves wait for it
        }
        if (taken) {
            RefreshCacheOnce(); // not after one that failed: the refresh would count as a miss of the mount's connection
        }
    }

    private void ArmLeaseTimer(bool on) {
        lock (_gate) {
            // Re-checked under the gate: a renewal racing this tick's "nothing left" must keep the timer.
            if (_lifecycle.IsDisposed || (!on && _stopsByMount.Values.Any(stops => stops.Lease.Any || stops.Abort is not null))) {
                return;
            }
            var period = on ? LeaseCheckInterval : Timeout.InfiniteTimeSpan;
            _leaseTimer.Change(period, period);
        }
    }

    /// <summary>#1078 — the bands the nudge on <paramref name="axis"/> is snapped into: the axis's own
    /// when known; for the secondary axis whose AxisRates never ANSWERED (null — a driver that
    /// throws on it while CanMoveAxis is true) the primary's bands are borrowed (<paramref name="borrowed"/>).
    /// An honestly EMPTY secondary (the mount says it offers no rates) is not borrowed for: by spec
    /// MoveAxis(Secondary) throws on such a mount, so the nudge must stay refused (409). Null when
    /// nothing usable is known. Internal static so the rule is unit-testable.</summary>
    internal static IReadOnlyList<(double Min, double Max)>? BandsForAxis(IReadOnlyList<(double Min, double Max)>?[]? cached, int axis, out bool borrowed) {
        borrowed = false;
        if (cached is null || axis < 0 || axis >= cached.Length) {
            return null;
        }
        var own = cached[axis];
        if (axis == 1 && own is null && cached[0] is { Count: > 0 } primary) {
            borrowed = true;
            return primary;
        }
        return own;
    }

    /// <summary>The #1064 rate-cache settle rule: stop re-reading AxisRates once both pad-axis reads
    /// completed (an empty answer is the mount's and terminal), once the mount reports CanMoveAxis
    /// false (its AxisRates throw by spec), or once <see cref="AxisRatesSettleWindow"/> of wall clock
    /// has passed since connect with a read still throwing (#1078: time-based, not pass-counted).
    /// Internal static so the rule is unit-testable like the snap itself.</summary>
    internal static bool ShouldSettleAxisRates(bool readsCompleted, bool mountCannotMoveAxis, bool windowElapsed) =>
        readsCompleted || mountCannotMoveAxis || windowElapsed;

    /// <summary>#1085 — how far below the lowest band's minimum a request may sit and still be
    /// raised to it. A request slower than <c>Min / SnapUpBoundFactor</c> is refused instead: on a
    /// mount whose lowest band starts high (a single band <c>(2.0, 6.0)</c>, say) the picker's 1 %
    /// preset would otherwise become a press-and-hold many times faster than the user chose, with
    /// only a daemon log to say so.</summary>
    internal const double SnapUpBoundFactor = 4.0;

    /// <summary>Snap a MoveAxis request into the axis's reported rate bands (#1064/#1072). <c>0</c>
    /// (stop) passes through untouched. A nonzero rate with no known bands (the axis reports none,
    /// or the capabilities have not been read yet) throws — the driver would either reject it or,
    /// worse, honour it. Otherwise the magnitude is kept when a band contains it, capped at the top
    /// band's max, raised to the lowest band's min while it is within <see cref="SnapUpBoundFactor"/>
    /// of it (#1085: any slower is refused rather than sped up), or moved to the nearest edge of a
    /// gap between bands (a discrete-rate mount has Min == Max bands). Sign preserved. Internal for
    /// direct unit testing (the rate read itself sits behind a sealed Alpaca client).</summary>
    internal static double SnapMoveAxisRate(double requested, IReadOnlyList<(double Min, double Max)>? bands) {
        if (requested == 0 || double.IsNaN(requested)) {
            return 0;
        }
        if (bands is not { Count: > 0 }) {
            throw new InvalidOperationException(
                "Mount reports no MoveAxis rate for this axis (or its capabilities are still being read); manual nudge refused.");
        }
        var magnitude = Math.Abs(requested);
        // ReadAxisBands returns the bands ascending by Min; no re-sort on the press leg.
        var top = bands.Max(b => b.Max);
        var bottom = bands.Min(b => b.Min);
        double snapped;
        if (magnitude >= top) {
            snapped = top;
        } else if (magnitude <= bottom) {
            if (magnitude * SnapUpBoundFactor < bottom) {
                throw new InvalidOperationException(
                    $"Requested rate {magnitude:G4} deg/s is more than {SnapUpBoundFactor:0}x slower than the mount's slowest rate ({bottom:G4} deg/s); manual nudge refused. Pick a faster speed.");
            }
            snapped = bottom;
        } else if (bands.Any(b => magnitude >= b.Min && magnitude <= b.Max)) {
            snapped = magnitude;
        } else {
            // In a gap: nearest edge — the max of the band below or the min of the band above.
            var below = bands.Where(b => b.Max < magnitude).Max(b => b.Max);
            var above = bands.Where(b => b.Min > magnitude).Min(b => b.Min);
            snapped = magnitude - below <= above - magnitude ? below : above;
        }
        return requested < 0 ? -snapped : snapped;
    }

    [LoggerMessage(Level = Microsoft.Extensions.Logging.LogLevel.Warning,
        Message = "MoveAxis rate cache settled with an axis still unknown (primary max={Primary}, secondary max={Secondary}): {Reason}. A nudge on an unknown primary is refused (409) for this session; an unanswered secondary borrows the primary's bands (#1064/#1078).")]
    private static partial void LogAxisRatesUnknown(ILogger logger, double? primary, double? secondary, string reason);

    [LoggerMessage(Level = Microsoft.Extensions.Logging.LogLevel.Information,
        Message = "MoveAxis: the secondary axis's AxisRates never answered; borrowing the primary axis's bands for N/S nudges this session (#1078).")]
    private static partial void LogSecondaryBandsBorrowed(ILogger logger);

    [LoggerMessage(Level = Microsoft.Extensions.Logging.LogLevel.Warning,
        Message = "MoveAxis rate {Requested} deg/s on axis {Axis} is outside the mount's rate bands; snapped to {Effective} deg/s.")]
    private static partial void LogMoveAxisRateSnapped(ILogger logger, int axis, double requested, double effective);

    [LoggerMessage(Level = Microsoft.Extensions.Logging.LogLevel.Debug,
        Message = "MoveAxis {Rate} deg/s on axis {Axis} was superseded by a newer motion command before it reached the mount.")]
    private static partial void LogMoveAxisSuperseded(ILogger logger, int axis, double rate);

    [LoggerMessage(Level = Microsoft.Extensions.Logging.LogLevel.Warning,
        Message = "MoveAxis on axis {Axis} at {Rate}°/s was slow: the driver took it in {DriverSeconds:F2} s, the read-back took {ReadBackSeconds:F2} s (#2067).")]
    private static partial void LogMoveAxisSlow(ILogger logger, int axis, double rate, double driverSeconds, double readBackSeconds);

    [LoggerMessage(Level = Microsoft.Extensions.Logging.LogLevel.Warning,
        Message = "MoveAxis on axis {Axis} at {Rate}°/s failed or got no answer ({Seconds:F1} s): the motor may run, so the axis is stopped, unless a newer MoveAxis has it (#2067).")]
    private static partial void LogMoveAxisStartUnanswered(ILogger logger, Exception ex, int axis, double rate, double seconds);

    [LoggerMessage(Level = Microsoft.Extensions.Logging.LogLevel.Warning,
        Message = "Axis {Axis} was stopped: its MoveAxis lease ran out with no renewal, its start came back after a stop or not at all, or an earlier stop failed (#1649, #2067).")]
    private static partial void LogMoveAxisLeaseExpired(ILogger logger, int axis);

    [LoggerMessage(Level = Microsoft.Extensions.Logging.LogLevel.Error,
        Message = "Axis {Axis} was to be stopped (its MoveAxis lease ran out, or an earlier stop did not hold), but that failed (#1649, #2067).")]
    private static partial void LogMoveAxisLeaseStopFailed(ILogger logger, Exception ex, int axis);

    [LoggerMessage(Level = Microsoft.Extensions.Logging.LogLevel.Warning,
        Message = "The mount did not take the stop of axis {Axis}, which may still turn: the stop is sent again every {Seconds:F1} s, until the mount takes one or the axis is started again (#2067).")]
    private static partial void LogMoveAxisStopOwed(ILogger logger, int axis, double seconds);

    [LoggerMessage(Level = Microsoft.Extensions.Logging.LogLevel.Warning,
        Message = "The mount never took a stop it was owed. The user let go of it more than {Minutes} minutes ago, so that stop is not sent any more (#2067).")]
    private partial void LogOwedStopsDropped(int minutes);

    [LoggerMessage(Level = Microsoft.Extensions.Logging.LogLevel.Error,
        Message = "The mount did not take the stop of axis {Axis}, which may still turn, and Ara is not connected to it: the stop is sent once the mount is connected again (#2067).")]
    private static partial void LogMoveAxisStopOwedOnceConnected(ILogger logger, int axis);

    public Task AbortSlewAsync(CancellationToken ct) => AbortSlewAsync(MountStopReasons.UserRequest, ct);

    public async Task AbortSlewAsync(string reason, CancellationToken ct) {
        var client = RequireConnectedClient();
        // §57 panic stop: issue AbortSlew immediately (universal — every mount supports it).
        // CancellationToken.None (not ct) is critical: Task.Run(lambda, ct) returns a pre-cancelled
        // task WITHOUT running the lambda if ct is already cancelled, so an HTTP-timeout/disconnect
        // that cancelled the token would silently never send the abort and the slew would continue.
        _ = ct;
        await AbortSlewCoreAsync(client, reason, rethrow: true).ConfigureAwait(false);
    }

    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "A failed read is 'no fresh reading' (null) by contract; the caller treats it as not confirmed.")]
    public async Task<bool?> ReadSlewingNowAsync(CancellationToken ct) {
        ITelescopeDevice? client;
        lock (_gate) {
            client = _lifecycle.Live;
        }
        if (client is null) {
            return null;
        }
        try {
            return await Task.Run(() => client.Slewing, ct).ConfigureAwait(false);
        } catch (OperationCanceledException) {
            throw;
        } catch (Exception) {
            return null;
        }
    }

    /// <summary>The sidereal rate in degrees per second (ASCOM's guide-rate unit): 15.0411″/s.</summary>
    internal const double SiderealDegPerSec = 15.0410686 / 3600.0;

    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "A read for the Guiding step's check: a mount that does not answer is 'does not say' (null).")]
    public async Task<(double Ra, double Dec, bool CanSet)?> ReadGuideRatesAsync(CancellationToken ct) {
        ITelescopeDevice? client;
        lock (_gate) {
            client = _lifecycle.Live;
        }
        if (client is null) {
            return null;
        }
        try {
            return await Task.Run<(double Ra, double Dec, bool CanSet)?>(() => {
                var ra = client.GuideRateRightAscension;
                var dec = client.GuideRateDeclination;
                bool canSet;
                try {
                    canSet = client.CanSetGuideRates;
                } catch (Exception) {
                    canSet = false;
                }
                return ra > 0 && double.IsFinite(ra)
                    ? (ra / SiderealDegPerSec, (dec > 0 && double.IsFinite(dec) ? dec : ra) / SiderealDegPerSec, canSet)
                    : null;
            }, ct).ConfigureAwait(false);
        } catch (OperationCanceledException) {
            throw;
        } catch (Exception) {
            return null;
        }
    }

    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "The Guiding step's best-effort write: a mount that refuses it is reported to the user, not thrown.")]
    public async Task<bool> SetGuideRatesAsync(double siderealFraction, CancellationToken ct) {
        ITelescopeDevice? client;
        lock (_gate) {
            client = _lifecycle.Live;
        }
        if (client is null || !(siderealFraction > 0)) {
            return false;
        }
        try {
            return await Task.Run(() => {
                if (!client.CanSetGuideRates) {
                    return false;
                }
                client.GuideRateRightAscension = siderealFraction * SiderealDegPerSec;
                client.GuideRateDeclination = siderealFraction * SiderealDegPerSec;
                return true;
            }, ct).ConfigureAwait(false);
        } catch (OperationCanceledException) {
            throw;
        } catch (Exception) {
            return false;
        }
    }

    /// <summary>The shared §57 abort flow — the user panic stop (<c>user_request</c>, throwing)
    /// and the flip watchdog's internal abort (<c>watchdog</c>, fire-and-forget) both run it, so
    /// every abort source gets the same watch-noting races and lifecycle guarantees. <paramref name="onlyIf"/> is asked in the
    /// step that counts the abort; false sends nothing.</summary>
    private async Task AbortSlewCoreAsync(ITelescopeDevice client, string reason, bool rethrow, bool counted = false, Func<bool>? onlyIf = null) {
        // Before the lease goes: a routine's renewal must see the abort first. A renewal landing between the two only
        // extends a lease that is cancelled on the next line, and makes no driver call, so the order is safe. A stop that
        // is already counted (a move's abort again, StopAgainIfOvertaken) is not counted twice, and is on its way already.
        var stops = StopsOf(client);
        if (counted) {
            await SendAbortSlewAsync(client, stops, reason, rethrow, stopEpoch: null, sent: null).ConfigureAwait(false);
            return;
        }
        long stopEpoch;
        TaskCompletionSource sent;
        lock (_abortReasonsGate) { // #2067 — in one step: a move asked for after this stop goes out behind it (SendMotion)
            if (onlyIf?.Invoke() == false) {
                return;
            }
            (stopEpoch, sent) = (BumpAbortEpoch(reason), ReAbortOnItsWayLocked(stops));
        }
        try {
            await SendAbortSlewAsync(client, stops, reason, rethrow, stopEpoch, sent).ConfigureAwait(false);
        } finally {
            sent.TrySetResult(); // whatever went wrong: the moves wait for it
        }
    }

    /// <summary>Sends the AbortSlew of <see cref="AbortSlewCoreAsync"/>. <paramref name="sent"/> ends as soon as the mount took it or
    /// did not, and what it is owed then is settled.</summary>
    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "Fire-and-forget abort boundary (rethrow=false): the watchdog's StopSlew must never throw into the flip-recovery path; the failure is logged. The throwing path (rethrow=true) re-raises after the lifecycle bookkeeping. CA1031's log-and-recover boundary applies.")]
    private async Task SendAbortSlewAsync(ITelescopeDevice client, MountStops stops, string reason, bool rethrow, long? stopEpoch, TaskCompletionSource? sent) {
        long number;
        OwedAbort? owed;
        lock (_abortReasonsGate) {
            (number, owed) = (++stops.AbortsSent, stops.Abort); // #2066 — once the mount took this AbortSlew, it settles one that was owed before it
        }
        var axes = stops.Lease.BeginAll();
        // Some mounts stop tracking on an abort: the stop is the user's, not a tracking loss.
        NoteMountCommand(w => w.NoteStopCommanded());
        lock (_gate) {
            PoseTrust.NoteAllAxesStopped(PoseClock.GetUtcNow()); // #2070
        }
        // §57.5 — measure issue latency (request-received → device call returned) per Stop Mount
        // incident so the panic budget is tunable from the logs. The tap→request network leg is
        // client-side and unmeasurable here.
        var issueTimer = System.Diagnostics.Stopwatch.StartNew();
        // The abort is noted on the watch BEFORE the device call (#836 r2): the mount's IsSlewing
        // can read false the instant the physical abort lands, and a poll tick racing into that
        // gap would otherwise close the episode as a normal slew_complete and leave no episode
        // for the aborted event. Noting first makes the abort win by design, not by timing. An
        // abort with no open episode publishes nothing (#836 r1): there is nothing to close, and
        // a latched flag would swallow a later park/home slew's complete.
        bool episodeOpen;
        lock (_gate) {
            episodeOpen = SlewWatch.NoteAborted();
        }
        try {
            await Task.Run(() => client.AbortSlew(), CancellationToken.None).ConfigureAwait(false);
            foreach (var axis in axes) {
                stops.Lease.Stopped(axis);
            }
            NoteAbortTaken(stops, number);
            SettleOwedAbort(stops, owed, again: false);
            sent?.TrySetResult();
        } catch (Exception ex) {
            var motorStopOwed = false;
            foreach (var axis in axes) {
                motorStopOwed |= OweStop(client, axis, ex); // #2067 — it ended the leases, so nothing else would stop a motor that runs
            }
            var again = ex is not (ASCOM.ParkedException or ASCOM.NotImplementedException);
            SettleOwedAbort(stops, owed, again);
            // Polar Align looks whether the mount stands and sends its stop again itself.
            if (again && stopEpoch is { } epoch && reason != MountStopReasons.PolarAlign && !IsSuperseded(ex)) {
                OweLostStop(stops, epoch, number, reason, motorStopOwed);
            }
            sent?.TrySetResult();
            bool noteStillLatched;
            lock (_gate) {
                noteStillLatched = SlewWatch.ClearAbortNote();
            }
            if (episodeOpen && !noteStillLatched) {
                // #836 r6 — the poll consumed the abort note while the FAILING device call was
                // in flight: the mount genuinely stopped (its complete was suppressed), so the
                // aborted event must still close the lifecycle for clients before we rethrow.
                await PublishAbortedAsync(client, reason).ConfigureAwait(false);
            }
            // Otherwise the note was unwound — the slew is still running and its eventual
            // complete must not be suppressed by the pre-noted abort (#836 r2).
            if (rethrow) {
                throw;
            }
            LogStopSlewFailed(ex);
            return;
        }
        issueTimer.Stop();
        LogAbortIssued(reason, issueTimer.ElapsedMilliseconds, episodeOpen);
        // §57.4 step 3 — the aborted event fires NOW (not a poll-tick later), with the position
        // read FRESH after the physical stop (#836 r4 — the cached runtime is up to a poll tick
        // stale, which is several degrees of travel mid-slew; "where did the mount stop" is the
        // event's whole point). A failed read falls back to the cache rather than delaying the
        // panic event.
        if (episodeOpen) {
            await PublishAbortedAsync(client, reason).ConfigureAwait(false);
        }
        RefreshCacheOnce();
    }

    private void NoteAbortTaken(MountStops stops, long number) {
        lock (_abortReasonsGate) {
            stops.AbortTaken = Math.Max(stops.AbortTaken, number);
        }
    }

    /// <summary>#2067 — an AbortSlew that was sent while <paramref name="owed"/> was owed is over: it is owed no more, or, when the
    /// mount did not take it, due <paramref name="again"/> soon.</summary>
    private void SettleOwedAbort(MountStops stops, OwedAbort? owed, bool again) {
        lock (_abortReasonsGate) {
            if (owed is null || stops.Abort != owed) {
                return;
            }
            if (again) {
                owed.At = LeaseClock.GetUtcNow() + OwedStopRetry;
            } else {
                stops.Abort = null;
            }
        }
        if (again) {
            ArmLeaseTimer(true);
            LogAbortOwed(OwedStopRetry.TotalSeconds);
        }
    }

    /// <summary>#2067 — the mount did not take a Stop Mount, or another stop that nothing follows up: it may slew, park or look
    /// for Home on by itself, so the stop is sent again until the mount takes one, a newer move, or is seen standing still
    /// (<see cref="ForgetLostStopOnceStill"/>). Not when the mount took a newer AbortSlew than this one (<paramref name="number"/>)
    /// meanwhile. A motor's own stop (<paramref name="motorStopOwed"/>) stands in for it only while Ara has
    /// sent the mount no such move: on most mounts a MoveAxis 0 ends that motor and not the move.</summary>
    private void OweLostStop(MountStops stops, long epoch, long number, string reason, bool motorStopOwed) {
        lock (_abortReasonsGate) {
            if (stops.Abort is not null || stops.AbortTaken > number || (motorStopOwed && !stops.MoveSent) || NewerMotion(stops, epoch) == NewerMotionState.Sent) {
                return;
            }
            stops.Abort = new OwedAbort(epoch, reason, what: null) { UntilStill = true, At = LeaseClock.GetUtcNow() + OwedStopRetry };
        }
        ArmLeaseTimer(true);
        LogAbortOwed(OwedStopRetry.TotalSeconds);
    }

    /// <summary>#2067 — how long the mount must be seen standing still before a lost stop is forgotten: longer than a driver may need
    /// to report a slew that it was sent, and than a Find Home pauses between its two parts.</summary>
    private static readonly TimeSpan LostStopStillFor = PolarAlignHomeWatch.StallAfter;

    /// <summary>#2067 — forgets a lost stop once the mount has stood still for <see cref="LostStopStillFor"/>: at one place, and not
    /// slewing, as the check of a Polar Align turn's stop sees it (<see cref="PolarAlignService.StillWatch"/>). "Does not slew" once is
    /// no proof. Nor is anything a driver says in the time for which it may answer with the position it connected with. One look at
    /// each refresh, and only while a stop is lost. <paramref name="slewing"/>: what the refresh read just now; null when unknown.</summary>
    private void ForgetLostStopOnceStill(MountStops stops, OwedAbort owed, bool? slewing) {
        if (ConnectedFor is not { } connected || connected < PolarAlignService.MovesMountConnectedFor) {
            return;
        }
        var askedAt = LeaseClock.GetElapsedTime(0); // not the time of day: that one may be set
        var r = ReadNowAsync(CancellationToken.None).GetAwaiter().GetResult();
        PolarAlignService.StillReading? reading =
            !PolarAlignService.UntrustedForStillness(r, DateTimeOffset.MinValue) && (r.Slewing ?? slewing) is bool slews
                ? new(r.RaHours * 15.0, r.DecDegrees, slews, r.SampledAtUtc, r.SampledWithin, r.ValuesAlone) : null;
        if (owed.Still.Note(reading, askedAt, LeaseClock.GetElapsedTime(0)) is not { } still || still < LostStopStillFor) {
            return;
        }
        lock (_abortReasonsGate) {
            if (stops.Abort == owed) {
                stops.Abort = null;
            }
        }
    }

    private ITelescopeDevice RequireConnectedClient() {
        ITelescopeDevice? client;
        lock (_gate) {
            ObjectDisposedException.ThrowIf(_lifecycle.IsDisposed, this);
            client = _lifecycle.Live;
        }
        return client ?? throw new InvalidOperationException("telescope is not connected");
    }

    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "Background slew boundary: the blocking ASCOM SlewToCoordinatesAsync/SyncToCoordinates can throw arbitrary driver/HTTP exceptions, and a concurrent Disconnect/Dispose can dispose the captured client mid-call; any escape must be contained and logged, never fault the fire-and-forget task or the daemon. CA1031's log-and-recover boundary applies.")]
    private void SlewInBackground(ITelescopeDevice client, double raHours, double decDeg, bool sync, long? motion) {
        try {
            // #2066 (ARA-2) — the owner was checked when the GoTo or sync was accepted; Polar Align may have taken the
            // mount since (a GoTo waits up to 3 s for the guider to stop). Checked again and counted in one step with the
            // owner, so Polar Align cannot take the mount while this goes out, and it is dropped once Polar Align has it.
            // #2139 — where the person row binds the motion owner (a sync keeps its own check, as before).
            string? owner = null;
            using var dispatch = sync || MoveAdmission.Binds(MoveAsker.Person, MoveKind.Slew, MoveRule.MotionOwner)
                ? TryBeginMotionDispatch(out owner) : null;
            if (owner is not null) {
                if (motion is long owned) {
                    NoteMotionFailed(owned); // #2066 — dropped: it moved nothing, so a kept-back second abort may go out
                }
                LogSlewDroppedOwned(sync ? "sync" : "slew", raHours, decDeg, owner!);
                ClearPendingSlewTarget();
                if (!sync) {
                    ClearPoseGotoTarget(); // #2173 review — never sent: its target explains no later Dec
                }
                return;
            }
            if (sync) {
                // Sync recalibrates the pointing model to the given coordinates without moving.
                client.SyncToCoordinates(raHours, decDeg);
            } else {
                // #2073 — a Stop Mount or emergency stop (AbortSlew, then Tracking off) that landed after
                // this goto was accepted wins: the goto is dropped rather than turning tracking back on
                // and moving the mount after the stop.
                // Same pre-slew tracking enable as the mediator goto: ITelescopeV4 mounts refuse an
                // equatorial goto with Tracking off (#2073; AlpacaBridge answers "SlewToCoordinatesAsync
                // requires Tracking to be true", e.g. right after Find Home). Read fresh on this thread;
                // a refused write is logged at Debug and the slew attempt stays authoritative.
                // Async goto: returns immediately, Slewing goes true; the refresh cache surfaces
                // State="slewing" until the mount settles.
                var note = PendingMotionOf(motion!.Value);
                if (!SendMotion(motion.Value, client, string.Create(System.Globalization.CultureInfo.InvariantCulture, $"slew to RA {raHours}h Dec {decDeg}°"),
                        () => client.SlewToCoordinatesAsync(raHours, decDeg), tracks: true)) {
                    LogSlewDropped(raHours, decDeg, note?.Withdrawn == true ? "the routine that asked for it has ended" : WhyDropped(client));
                    ClearPendingSlewTarget();
                    ClearPoseGotoTarget(); // #2173 review — never sent
                    return;
                }
            }
            RefreshCacheOnce();
        } catch (Exception ex) {
            // The reason goes in the one-line message too (#2073), not only in the exception (@x).
            LogSlewFailed(ex, raHours, decDeg, ex.Message);
            if (motion is long failed) {
                NoteMotionFailed(failed); // #2066 — a no-op once the PUT was settled
            }
            // The dispatch failed — no episode will open for this command, so its noted target
            // must not ride an unrelated later episode's slew_started (#836 r2).
            ClearPendingSlewTarget();
            // #2173 review — nor may it excuse a later jump near that Dec for the rest of the session.
            if (!sync) {
                ClearPoseGotoTarget();
            }
        }
    }

    private bool AbortedSince(long abortEpoch) => Interlocked.Read(ref _abortEpoch) != abortEpoch;

    /// <summary>#2073 — the pre-move tracking enable of a REST GoTo or Park, unless a Stop Mount or emergency
    /// stop came since <paramref name="abortEpoch"/>. False = drop the move: the stop came before the enable,
    /// or during it (then tracking this call turned on is turned off again, as the stop left it).</summary>
    private bool TryEnableTrackingUnlessAborted(ITelescopeDevice client, long abortEpoch, out bool trackingTurnedOn) {
        trackingTurnedOn = false;
        if (AbortedSince(abortEpoch)) {
            return false;
        }
        trackingTurnedOn = TryEnableTracking(client);
        if (AbortedSince(abortEpoch)) {
            TurnTrackingOffAgain(client, trackingTurnedOn);
            return false;
        }
        return true;
    }

    /// <summary>#2503 — turns off the tracking that a command turned on which was then taken back (<paramref name="note"/>, settled
    /// already), but not under another move: one that is on the wire, has reached the mount since, or still slews counts on it. Nor
    /// when somebody has set the tracking since (<paramref name="trackingWrites"/>, the count before). A move that comes now
    /// waits, as for a stop, and then turns tracking on itself.</summary>
    private void TurnTrackingOffAgainUnlessNeeded(PendingMotion note, ITelescopeDevice client, MountStops stops, long trackingWrites) {
        TaskCompletionSource written;
        lock (_abortReasonsGate) {
            if (MayBeReplaced(note) || _pendingMotions.Values.Any(other => other.Order > 0)) {
                return;
            }
            written = ReAbortOnItsWayLocked(stops);
        }
        try {
            if (ReadCondition(client, ReadSlewing) != true && TrackingWriteCount == trackingWrites) {
                TurnTrackingOffAgain(client, trackingTurnedOn: true);
            }
        } finally {
            written.TrySetResult();
        }
    }

    private void TurnTrackingOffAgain(ITelescopeDevice client, bool trackingTurnedOn) {
        if (trackingTurnedOn) {
            NoteMountCommand(w => w.NoteTrackingCommanded(false));
            _ = TrySetTracking(client, enabled: false);
        }
    }

    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "Background control boundary: the blocking ASCOM Park/Unpark can throw arbitrary driver/HTTP exceptions, and a concurrent Disconnect/Dispose can dispose the captured client mid-call; any escape must be contained and logged, never fault the fire-and-forget task or the daemon. CA1031's log-and-recover boundary applies.")]
    private void RunControlInBackground(string op, ITelescopeDevice client, Action<ITelescopeDevice> action) {
        try {
            action(client);
            RefreshCacheOnce();
        } catch (Exception ex) {
            LogControlFailed(ex, op, ex.Message);
        }
    }

    // The post-write reflects in SetTrackingAsync/AbortSlewAsync/MoveAxis and the settle polls funnel
    // here: a refresh requested while a tick is in flight is not dropped — the module makes one more
    // pass after it, so a write that lands mid-tick is reflected without waiting out the next period.
    private void RefreshCacheOnce() => _lifecycle.RequestRefresh();

    // The mount's runtime read (ADR 0011): the module has probed the mount, this reads it off the gate and
    // hands back the commit. The essential read is RA/Dec (both mandatory ITelescope members): any failure
    // there, or the #1193 latch on any read, is a failed read for read health and the clean-read gate. A driver
    // that always refuses an optional property (a not-implemented AtHome or SideOfPier) still reads clean.
    private DeviceRead ReadTick(ITelescopeDevice client) {
        bool needEquatorialSystem;
        bool readPierSide;
        lock (_gate) {
            needEquatorialSystem = !_equatorialSystemKnown;
            readPierSide = !_sideOfPierUnsupported;
        }
        var stops = StopsOf(client);
        var lostStop = stops.Abort is { UntilStill: true } owed ? owed : null; // before the reading
        var asked = Stopwatch.GetTimestamp();
        var runtime = ReadRuntime(client, out var readError, out var positionError, out var slewingError, out var trackingError);
        if (positionError is null) {
            client.RefreshTook(Stopwatch.GetElapsedTime(asked)); // #2067
        }
        var slewingUnknown = slewingError is not null;
        var trackingUnknown = trackingError is not null;
        // #1732 — asked only while tracking reads off on an unparked mount; the watch ignores a parked one.
        var pulseGuiding = !runtime.Tracking && !runtime.Parked && ReadPulseGuiding(client);
        var (sideOfPier, pierSideUnsupported) = readPierSide ? ReadSideOfPier(client) : (PierSide.pierUnknown, true);
        // #1193 — the bridge's latched fault answers the probe but fails the reads. Never
        // during a slew (the reconnect would abandon a moving mount mid-goto; the slew's own
        // watchdog and the next tick get it), and once per episode.
        if (readError is not null && IsLatchedBridgeFault(readError)) {
            if (!SlewMayBeInFlight(runtime, slewingUnknown) && TripLatchedBridgeFault(client, readError)) {
                return new DeviceRead(null, () => { }); // tripped to Error — nothing from this pass is worth committing
            }
        } else {
            // A tick with no latched error ends the episode — including one where some other
            // read threw (a driver that always refuses AtHome, say): only the latch itself may
            // hold the flag, or that driver's next latch episode would never be detected.
            lock (_gate) {
                _bridgeFaultTripped = false;
                _latchedSlewHoldSince = null;
                _latchedSlewHoldExpiredLogged = false;
            }
        }
        // A tick that answered without the latch and with RA/Dec: only such a tick's abilities are the mount's word.
        var cleanTick = positionError is null && !(readError is not null && IsLatchedBridgeFault(readError));
        bool needCaps;
        bool needAxisRates;
        bool lastCapabilityRead;
        TelescopeCapabilitiesDto? previousCaps;
        AlignmentMode? previousAlignment;
        IDriverActions? previousActions;
        lock (_gate) {
            var now = DateTimeOffset.UtcNow;
            _capabilityRereadsEnd = cleanTick ? _capabilityRereadsEnd ?? now + CapabilityRereadWindow : null;
            lastCapabilityRead = now >= _capabilityRereadsEnd;
            needCaps = _capabilities is null || (_capabilitiesProvisional && cleanTick);
            // #1064 — retried only until settled (see _axisRatesSettled): a thrown read is transient; an empty
            // result is the mount's answer and terminal. Not asked again of a mount that is still not answering.
            needAxisRates = !_axisRatesSettled && (needCaps || !_capabilitiesProvisional);
            (previousCaps, previousAlignment, previousActions) = (_capabilities, _alignmentMode, _mountActions);
        }
        // The two pad-axis AxisRates reads feed BOTH the caps DTO's rate list and the #1064
        // clamp cache — one pair of GETs, only while either still needs them.
        var pad = needCaps || needAxisRates ? ReadPadAxisBands(client) : default;
        var reads = new CapabilityReads();
        var caps = needCaps ? ReadCapabilities(client, pad, reads, previousCaps) : null;
        var alignmentMode = needCaps ? ReadAlignmentMode(client, reads, previousAlignment) : null;
        var actions = needCaps ? ReadDriverActions(client, reads, previousActions) : null;
        // Abilities from a doubtful tick, or with a read that threw, are kept but asked for again.
        var capsProvisional = !cleanTick || (reads.Failed.Count > 0 && !lastCapabilityRead);
        var capsFailureToLog = false;
        var axisReadsCompleted = needAxisRates && pad.Primary is not null && pad.Secondary is not null;
        // Retried every pass until one read succeeds (null = read failed; a genuine "Other" from
        // the device counts as success and stops the retries).
        var equatorialSystem = needEquatorialSystem ? ReadEquatorialSystem(client) : null;
        var trackingVerdict = TrackingWatchVerdict.Idle;
        EquipmentFaultEvent? trackingLostFault = null;
        var slewVerdict = new SlewEventWatch.Verdict(SlewEventWatch.Kind.None);
        DiscoveredDeviceDto? watchedDevice = null;
        string? axisRatesUnknownReason = null;
        int? republishedBands = null;
        (double? Primary, double? Secondary) axisRatesUnknownValues = default;
        var poseFlagged = false;
        string? poseReason = null;
        // #1246 — the ladder's "recovered" waits for a tick without the latch and with RA/Dec read (the module's
        // clean-read gate); the same failure feeds read health (ADR 0011 rule 2).
        var latched = readError is not null && IsLatchedBridgeFault(readError);
        return new DeviceRead(latched ? LatchedBridgeFaultMessage(readError!) : positionError?.Message,
            CommitLocked: () => {
                // §57.9 — mask the stale post-Park/Home target; the latch self-releases
                // when the registers change (an external goto/sync wrote a new target).
                _runtime = TargetLatch.Observe(runtime.TargetRightAscensionHours, runtime.TargetDeclinationDegrees)
                    ? runtime with { TargetRightAscensionHours = null, TargetDeclinationDegrees = null }
                    : runtime;
                // A driver that does not have the read answered: a mount like that must not read as busy for good.
                _slewingUnread = slewingError is not (null or ASCOM.NotImplementedException);
                _trackingUnread = trackingError is not (null or ASCOM.NotImplementedException);
                _driverSideOfPier = sideOfPier;
                _sideOfPier = PierSideNowLocked(sideOfPier, runtime);
                if (pierSideUnsupported && !_sideOfPierUnsupported) {
                    _sideOfPierUnsupported = true;
                    LogSideOfPierUnsupported(_lifecycle.Device?.Name ?? "?");
                }
                if (caps is not null) {
                    _capabilities = caps;
                    _capabilitiesProvisional = capsProvisional;
                    _trackingModesUnread = (caps.SupportedSiderealRates.Count == 0 && reads.Failed.Contains(nameof(client.TrackingRates)))
                        || (!caps.CanSetTracking && reads.Failed.Contains(nameof(client.CanSetTracking)));
                    capsFailureToLog = reads.Failed.Count > 0 && !_capabilityFailureLogged;
                    _capabilityFailureLogged |= capsFailureToLog;
                    _mountActions = actions;
                    _alignmentMode = alignmentMode;
                }
                if (needAxisRates) {
                    // Keep any axis already known; fill the rest from this pass.
                    _axisBands ??= new IReadOnlyList<(double Min, double Max)>?[3];
                    // Keep an axis once it answered with bands; a null (threw) or empty read
                    // never overwrites a known set, and an empty read is not latched — a later
                    // pass may still return the bands (AxisRates is static per mount, so this
                    // is belt-and-braces, not a retry path).
                    _axisBands[0] = _axisBands[0] is { Count: > 0 } ? _axisBands[0] : pad.Primary ?? _axisBands[0];
                    _axisBands[1] = _axisBands[1] is { Count: > 0 } ? _axisBands[1] : pad.Secondary ?? _axisBands[1];
                    // Provisional abilities decide nothing: their CanMoveAxis=false may be a read that threw.
                    var mountCannotMoveAxis = !_capabilitiesProvisional && _capabilities?.CanMoveAxis == false;
                    var windowElapsed = !_capabilitiesProvisional && DateTimeOffset.UtcNow >= _axisRatesDeadline;
                    // Both axes known across passes (primary on one, secondary on a later one)
                    // counts as completed too — no point re-reading until the window closes.
                    var bothKnown = _axisBands[0] is { Count: > 0 } && _axisBands[1] is { Count: > 0 };
                    if (ShouldSettleAxisRates(axisReadsCompleted || bothKnown, mountCannotMoveAxis, windowElapsed)) {
                        _axisRatesSettled = true; // settled: no more AxisRates reads this session
                        if (_axisBands[0] is not { Count: > 0 } || _axisBands[1] is not { Count: > 0 }) {
                            // Logged after the lock (below): the nudge/stop path takes _gate too.
                            axisRatesUnknownReason = (mountCannotMoveAxis, axisReadsCompleted) switch {
                                (true, true) => "CanMoveAxis is false and the mount reported no rates",
                                (true, false) => "CanMoveAxis is false",
                                (false, true) => "the mount reported no rates",
                                _ => $"AxisRates kept throwing for {AxisRatesSettleWindow.TotalSeconds:0} s after connect",
                            };
                            axisRatesUnknownValues = (MaxOf(_axisBands[0]), MaxOf(_axisBands[1]));
                        }
                    }
                }
                if (needAxisRates || caps is not null) {
                    republishedBands = RepublishPadBandsLocked(); // #1230 — caps built before an axis answered catch up here
                }
                if (equatorialSystem is not null) {
                    _equatorialSystemRaw = equatorialSystem.Value;
                    _equatorialSystemKnown = true;
                }
                // §42.2 — tracking-lost watch, observed under the same commit lock so the
                // liveness check and the observation are one critical section (the #789
                // probe lesson); command notes take this gate too.
                trackingVerdict = _trackingWatch.Observe(
                    runtime.Tracking,
                    // #1246 — a latched Slewing read is a fallback; a goto the daemon saw start still counts.
                    slewing: runtime.State == "slewing" || (slewingUnknown && SlewWatch.InSlew),
                    parked: runtime.Parked,
                    pulseGuiding: pulseGuiding,
                    // 2026-12-03 review — a Tracking read that threw is no evidence of a stop (a link blip).
                    trackingKnown: !trackingUnknown);
                watchedDevice = _lifecycle.Device;
                if (trackingVerdict == TrackingWatchVerdict.Lost) {
                    _trackingLostFault = new EquipmentFaultEvent(DeviceType.Telescope,
                        watchedDevice?.UniqueId, watchedDevice?.Name, EquipmentFaultKind.TrackingLost,
                        $"tracking reported off for {MountTrackingWatch.DefaultDropThreshold} consecutive status ticks with no daemon command",
                        DateTimeOffset.UtcNow);
                    trackingLostFault = _trackingLostFault;
                } else if (trackingVerdict == TrackingWatchVerdict.Recovered) {
                    trackingLostFault = _trackingLostFault;
                    _trackingLostFault = null;
                }
                // §57.8 — slew lifecycle from the same observed snapshot.
                // #1246 — a latched Slewing read is a fallback false, not an answer: feeding it would
                // close the episode the guard above relies on. The watch waits for a real read. (A
                // driver whose Slewing is never implemented never opens an episode either, since
                // the runtime state can never read "slewing" — so nothing is left unfinished.)
                slewVerdict = slewingUnknown ? new SlewEventWatch.Verdict(SlewEventWatch.Kind.None) : SlewWatch.Observe(runtime.State == "slewing");
                // #2070 — the same snapshot decides whether the position can be trusted.
                poseFlagged = ObservePoseLocked(runtime, slewingUnknown);
                poseReason = PoseTrust.Reason;
            },
            AfterCommit: () => {
                KeepPierSide(); // #2355
                if (lostStop is not null) {
                    ForgetLostStopOnceStill(stops, lostStop, _slewingUnread ? null : runtime.State == "slewing");
                }
                if (poseFlagged && poseReason is not null) {
                    AfterPoseFlagged(poseReason);
                }
                if (republishedBands is { } republished) {
                    LogPadBandsRepublished(_logger, republished);
                }
                if (axisRatesUnknownReason is not null) {
                    LogAxisRatesUnknown(_logger, axisRatesUnknownValues.Primary, axisRatesUnknownValues.Secondary, axisRatesUnknownReason);
                }
                if (slewVerdict.Kind == SlewEventWatch.Kind.Started) {
                    PublishSlewEvent(WsEventCatalog.TelescopeSlewStarted, new TelescopeSlewStartedPayload(
                        slewVerdict.TargetRaHours, slewVerdict.TargetDecDegrees, runtime.RightAscensionHours, runtime.DeclinationDegrees),
                        AraJsonSerializerContext.Default.TelescopeSlewStartedPayload);
                } else if (slewVerdict.Kind == SlewEventWatch.Kind.Completed) {
                    PublishSlewEvent(WsEventCatalog.TelescopeSlewComplete, new TelescopeSlewCompletePayload(
                        runtime.RightAscensionHours, runtime.DeclinationDegrees, slewVerdict.DurationSeconds),
                        AraJsonSerializerContext.Default.TelescopeSlewCompletePayload);
                }
                if (trackingVerdict == TrackingWatchVerdict.Lost && trackingLostFault is not null) {
                    LogTrackingLost(watchedDevice?.Name ?? "?");
                    _faults?.Publish(trackingLostFault);
                } else if (trackingVerdict == TrackingWatchVerdict.Recovered) {
                    LogTrackingRecovered(watchedDevice?.Name ?? "?");
                    // 2026-12-03 review — the mount tracks again (the user's Resume after a hold, or a fix at the
                    // mount): the standing tracking_lost fault is cleared, so the mount chip is not left red.
                    if (trackingLostFault is not null) {
                        _faults?.Recovered(trackingLostFault);
                    }
                }
                // Outside the lock: it does profile IO. caps is non-null only on the first read of a connect and its re-reads.
                if (capsFailureToLog) {
                    LogCapabilitiesUnread(watchedDevice?.Name ?? "?", string.Join(", ", reads.Failed), reads.FirstReason ?? "no reason given");
                }
                if (caps is not null) {
                    if (alignmentMode is null && previousCaps is null && !reads.Failed.Contains(nameof(client.AlignmentMode))) {
                        LogAlignmentModeUnknown(watchedDevice?.Name ?? "?"); // once per connect, with the caps
                    }
                    MaybeAutoPopulateOptics(caps);
                }
                WatchMountClock(); // #2071 — a host clock step, or a recheck of an unverified mount clock
            });
    }

    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "Runs on the status-refresh timer: a profile read/write failure must not crash the timer or fail the mount connect — log and skip; the user can still set optics manually. CA1031's log-and-recover boundary applies.")]
    internal void MaybeAutoPopulateOptics(TelescopeCapabilitiesDto caps) {
        if (_profileStore is null) {
            return;
        }
        try {
            // Atomic read-modify-write like the camera fill: the decision runs under the store lock
            // against the live value, so a user's PUT /optics that races the connect wins.
            var populated = false;
            _profileStore.UpdateOpticsSettings(current => {
                var next = AutoPopulatedOptics(current, caps);
                populated = next is not null;
                return next;
            });
            if (populated) {
                LogOpticsAutoPopulated(_logger, caps.FocalLengthMm, caps.ApertureDiameterMm);
            }
        } catch (Exception ex) {
            LogOpticsAutoPopulateFailed(_logger, ex);
        }
    }

    /// <summary>↑ara#1846 — the optics to persist given the connected mount's reported focal length and
    /// aperture, or null when nothing changes. A field fills only when the stored value is empty (≤ 0)
    /// and the mount reported one; a user-entered value is never overwritten.</summary>
    internal static OpticsSettingsDto? AutoPopulatedOptics(OpticsSettingsDto current, TelescopeCapabilitiesDto caps) {
        var fillFocal = current.FocalLengthMm <= 0 && caps.FocalLengthMm is > 0;
        var fillAperture = current.ApertureMm <= 0 && caps.ApertureDiameterMm is > 0;
        if (!fillFocal && !fillAperture) {
            return null;
        }
        return current with {
            FocalLengthMm = fillFocal ? caps.FocalLengthMm!.Value : current.FocalLengthMm,
            ApertureMm = fillAperture ? caps.ApertureDiameterMm!.Value : current.ApertureMm,
        };
    }

    [LoggerMessage(Level = LogLevel.Information, Message = "Auto-populated optics from the connected mount: focal length {FocalLengthMm} mm, aperture {ApertureMm} mm")]
    private static partial void LogOpticsAutoPopulated(ILogger logger, double? focalLengthMm, double? apertureMm);

    [LoggerMessage(Level = LogLevel.Warning, Message = "Could not auto-populate optics from the connected mount; set them manually")]
    private static partial void LogOpticsAutoPopulateFailed(ILogger logger, Exception ex);

    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "Event publication is best-effort UX freshness: serialization or channel faults must be logged and dropped, never propagated into a status-poll or abort path. CA1031's log-and-recover boundary applies.")]
    private void PublishSlewEvent<T>(WsEvent eventType, T payload, System.Text.Json.Serialization.Metadata.JsonTypeInfo<T> json) {
        if (_ws is null) {
            return;
        }
        try {
            var task = _ws.PublishAsync(eventType, System.Text.Json.JsonSerializer.SerializeToElement(payload, json), CancellationToken.None);
            // Observe async faults too (the EquipmentEventPublisher pattern) — a bare discard
            // would silently drop a failure inside the publish path.
            _ = task.ContinueWith(
                t => LogSlewEventPublishFailed(t.Exception!.GetBaseException(), eventType),
                CancellationToken.None, TaskContinuationOptions.OnlyOnFaulted, TaskScheduler.Default);
        } catch (Exception ex) {
            LogSlewEventPublishFailed(ex, eventType);
        }
    }

    private async Task PublishAbortedAsync(ITelescopeDevice client, string reason) {
        var (freshRa, freshDec) = await Task.Run(() => ReadPositionBestEffort(client), CancellationToken.None)
            .ConfigureAwait(false);
        TelescopeStateDto cached;
        lock (_gate) {
            cached = _runtime;
        }
        PublishSlewEvent(WsEventCatalog.TelescopeSlewAborted, new TelescopeSlewAbortedPayload(
            freshRa ?? cached.RightAscensionHours, freshDec ?? cached.DeclinationDegrees, reason),
            AraJsonSerializerContext.Default.TelescopeSlewAbortedPayload);
    }

    // §57.5 — one structured line per Stop Mount incident (reason, server-side issue latency,
    // whether an episode was open). Kept in the log rather than the faults table: an abort is a
    // measurement, not a fault, and a fault-feed row per panic press would read as equipment
    // trouble in the §42.6 UI.
    [LoggerMessage(Level = Microsoft.Extensions.Logging.LogLevel.Information,
        Message = "Slew abort issued (reason={Reason}) in {IssueMs} ms; episodeOpen={EpisodeOpen}")]
    private partial void LogAbortIssued(string reason, long issueMs, bool episodeOpen);

    // Fresh post-abort position for the slew_aborted payload — per-field best-effort, same
    // shape as ReadRuntime's field reads (an unsupported/transient property must stay benign).
    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "Per-field read boundary: a transiently-failing telescope property throws; the field falls back to null (the caller then uses the cached runtime) rather than failing the panic-stop event. CA1031's log-and-recover boundary applies.")]
    private static (double? Ra, double? Dec) ReadPositionBestEffort(ITelescopeDevice c) {
        double? ra;
        try { ra = c.RightAscension; } catch (Exception) { ra = null; }
        double? dec;
        try { dec = c.Declination; } catch (Exception) { dec = null; }
        return (ra, dec);
    }

    [LoggerMessage(Level = Microsoft.Extensions.Logging.LogLevel.Warning, Message = "Telescope: failed to broadcast the {EventType} WS event")]
    private partial void LogSlewEventPublishFailed(Exception ex, string eventType);

    // §42.2 — every daemon-issued mount command is noted BEFORE its device write is dispatched,
    // so a refresh tick that commits after the command already sees the grace window (a command
    // noted after dispatch could race a tick observing its effect and accuse the mount).
    /// <summary>Tracking=true reads after the last command's grace window (<see cref="MountTrackingWatch.ConfirmedOnTicks"/>).</summary>
    public int TrackingConfirmedTicks {
        get {
            lock (_gate) {
                return _trackingWatch.ConfirmedOnTicks;
            }
        }
    }

    /// <summary>Tracking=false reads that did not throw, after the last command's grace window (<see cref="MountTrackingWatch.ConfirmedOffTicks"/>).</summary>
    public int TrackingOffTicks {
        get {
            lock (_gate) {
                return _trackingWatch.ConfirmedOffTicks;
            }
        }
    }

    /// <summary>Mount commands the tracking watch was told of (<see cref="MountTrackingWatch.CommandGeneration"/>).</summary>
    public long TrackingCommandGeneration {
        get {
            lock (_gate) {
                return _trackingWatch.CommandGeneration;
            }
        }
    }

    /// <summary>The user's Resume: a tracking loss already reported may be reported again (<see cref="MountTrackingWatch.Rearm"/>).</summary>
    public void RearmTrackingWatch() {
        lock (_gate) {
            _trackingWatch.Rearm();
        }
    }

    private void NoteMountCommand(Action<MountTrackingWatch> note) {
        lock (_gate) {
            note(_trackingWatch);
            PoseTrust.NoteCommand(PoseClock.GetUtcNow()); // #2070 — an Ara command explains the next position change
        }
    }

    // #2070 — a command the tracking watch does not see (a mediator sync) still explains a position change.
    private void NotePoseCommand() {
        lock (_gate) {
            PoseTrust.NoteCommand(PoseClock.GetUtcNow());
        }
    }

    [LoggerMessage(Level = Microsoft.Extensions.Logging.LogLevel.Warning, Message = "Telescope '{Device}' silently dropped tracking — §42.2 fault published")]
    private partial void LogTrackingLost(string device);

    [LoggerMessage(Level = Microsoft.Extensions.Logging.LogLevel.Information, Message = "Telescope '{Device}' tracking recovered — watch re-armed (§42.2)")]
    private partial void LogTrackingRecovered(string device);

    private static TelescopeStateDto ReadRuntime(ITelescopeDevice c) => ReadRuntime(c, out _, out _, out _, out _);

    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "Per-field read boundary: a mount that cannot report it counts as not pulsing, so the tracking watch keeps working.")]
    private static bool ReadPulseGuiding(ITelescopeDevice c) {
        try {
            return c.IsPulseGuiding;
        } catch (Exception) {
            return false;
        }
    }

    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "Per-field read boundary: an unsupported/transiently-failing telescope property throws; that field falls back to its default rather than failing the whole runtime read (every exception is reported to the caller, aggregated when several, for #1193/#1246). CA1031's log-and-recover boundary applies.")]
    // readError: EVERY exception the per-field reads threw (null when all answered; one exception
    // as-is, several as an AggregateException), so the refresh can recognise a driver-reported
    // latched fault (#1193) even when an unrelated read (a not-implemented AtHome) threw first
    // (#1246), without changing the per-field fallback semantics. The target registers are left
    // out of it: they legitimately throw before the first target is set. slewingError: what the
    // Slewing read itself threw (the "slewing" state is then a fallback, not an answer). positionError: the
    // first exception the RA/Dec reads threw (the mount's essential read), null when both answered.
    // trackingError: what the Tracking read threw; its false is then a fallback, not an answer (2026-12-03 review).
    private static TelescopeStateDto ReadRuntime(ITelescopeDevice c, out Exception? readError, out Exception? positionError,
            out Exception? slewingError, out Exception? trackingError) {
        List<Exception>? errors = null;
        T Read<T>(Func<T> read, T fallback) {
            try {
                return read();
            } catch (Exception ex) {
                (errors ??= []).Add(ex);
                return fallback;
            }
        }
        bool slewing;
        try {
            slewing = c.Slewing;
            slewingError = null;
        } catch (Exception ex) {
            errors = [ex]; // the first read: nothing has failed yet
            slewing = false;
            slewingError = ex; // its own try/catch: not inferred from the error count (#1246)
        }
        var errorsBeforePosition = errors?.Count ?? 0;
        var ra = Read<double?>(() => c.RightAscension, null);
        var dec = Read<double?>(() => c.Declination, null);
        positionError = errors is not null && errors.Count > errorsBeforePosition ? errors[errorsBeforePosition] : null;
        // §57.9 — the slew/sync destination, read back from the mount's own target registers.
        // Same per-field best-effort boundary as RA/Dec: a mount that throws
        // PropertyNotImplemented (or InvalidOperationException before the first target is set)
        // simply reports null rather than failing the whole runtime read.
        double? targetRa;
        try { targetRa = c.TargetRightAscension; } catch (Exception) { targetRa = null; }
        double? targetDec;
        try { targetDec = c.TargetDeclination; } catch (Exception) { targetDec = null; }
        // #1649 — the drive rate, best-effort like the targets (many mounts NotImplement it).
        string? trackingRate;
        try { trackingRate = c.TrackingRate.ToString(); } catch (Exception) { trackingRate = null; }
        var errorsBeforeTracking = errors?.Count ?? 0;
        var tracking = Read(() => c.Tracking, false);
        trackingError = errors is not null && errors.Count > errorsBeforeTracking ? errors[errorsBeforeTracking] : null;
        var parked = Read(() => c.AtPark, false);
        var atHome = Read(() => c.AtHome, false);
        readError = errors is null ? null : errors.Count == 1 ? errors[0] : new AggregateException(errors);

        // §42.9 — resolve the runtime-state token from the raw mount flags via
        // the shared helper so the precedence (incl. the parked-over-slewing
        // contradiction guard) is unit-tested in one place.
        var state = ResolveRuntimeState(slewing, parked, tracking);
        return new TelescopeStateDto(state, ra, dec, tracking, parked, atHome, targetRa, targetDec, trackingRate);
    }

    // #1229 — the mount's SideOfPier (ASCOM PointingState), per-field best-effort like ReadRuntime:
    // an optional property on many drivers, so a throw (not implemented, transient) reads as
    // pierUnknown, which every consumer already treats as "cannot say" (the trigger ignores the
    // pier side, the §58.5 verification only warns).
    // Unsupported = the driver said so (ASCOM's not-implemented family), which is terminal for the
    // session; any other failure is transient and read again next tick.
    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "Per-field read boundary: SideOfPier is optional and throws PropertyNotImplemented on many drivers; the read falls back to pierUnknown rather than failing the whole refresh. CA1031's log-and-recover boundary applies.")]
    private static (PierSide SideOfPier, bool Unsupported) ReadSideOfPier(ITelescopeDevice c) {
        try {
            return (MapPointingState(c.SideOfPier), false);
        } catch (ASCOM.NotImplementedException) {
            return (PierSide.pierUnknown, true);
        } catch (Exception) {
            return (PierSide.pierUnknown, false);
        }
    }

    [LoggerMessage(Level = Microsoft.Extensions.Logging.LogLevel.Information, Message = "Telescope '{Device}' does not implement SideOfPier — pier side stays unknown this session (no further reads)")]
    private partial void LogSideOfPierUnsupported(string device);

    // ASCOM PointingState → NINA PierSide: the library renamed the Platform's PierSide enum, and its
    // own docs pin Normal = pierEast, ThroughThePole = pierWest. Anything else is unknown.
    // Extracted (internal) for direct unit testing.
    internal static PierSide MapPointingState(PointingState state) => state switch {
        PointingState.Normal => PierSide.pierEast,
        PointingState.ThroughThePole => PierSide.pierWest,
        _ => PierSide.pierUnknown,
    };

    /// <summary>
    /// Maps raw mount flags to the runtime-state token. Precedence: a slew in
    /// progress wins (the mount is moving), then a parked mount (a definite rest
    /// state), then active tracking, otherwise idle.
    /// </summary>
    /// <remarks>
    /// §42.9 contradiction guard: <c>AtPark</c> is a definite rest state — a
    /// parked mount cannot be slewing. A driver/bridge that reports
    /// <c>Slewing == true</c> while <c>AtPark == true</c> is lying or stale (the
    /// AlpacaBridge ZWO vendor did exactly this with no mount attached), so
    /// "parked" wins over "slewing" — a buggy/phantom device can never paint
    /// the mount as moving.
    /// </remarks>
    internal static string ResolveRuntimeState(bool slewing, bool parked, bool tracking) =>
        (slewing && !parked) ? "slewing"
        : parked ? "parked"
        : tracking ? "tracking"
        : "idle";

    private static TelescopeCapabilitiesDto ReadCapabilities(ITelescopeDevice c,
            (IReadOnlyList<(double Min, double Max)>? Primary, IReadOnlyList<(double Min, double Max)>? Secondary) pad,
            CapabilityReads reads, TelescopeCapabilitiesDto? previous) {
        // Each slew capability is its OWN read: an older driver can THROW NotImplemented from CanSlewAsync, and a
        // combined read would then fall to false even when sync CanSlew is true. CanSlew is true if the mount
        // supports either goto mode.
        var canSlewAsync = reads.Read(nameof(c.CanSlewAsync), () => c.CanSlewAsync, false, previous?.CanSlew == true);
        var canSlewSync = reads.Read(nameof(c.CanSlew), () => c.CanSlew, false, previous?.CanSlew == true);
        var canSync = reads.Read(nameof(c.CanSync), () => c.CanSync, false, previous?.CanSync == true);
        var canPark = reads.Read(nameof(c.CanPark), () => c.CanPark, false, previous?.CanPark == true);
        var canUnpark = reads.Read(nameof(c.CanUnpark), () => c.CanUnpark, false, previous?.CanUnpark == true);
        var canSetTracking = reads.Read(nameof(c.CanSetTracking), () => c.CanSetTracking, false, previous?.CanSetTracking == true);
        var canPulseGuide = reads.Read(nameof(c.CanPulseGuide), () => c.CanPulseGuide, false, previous?.CanPulseGuide == true);
        var canFindHome = reads.Read(nameof(c.CanFindHome), () => c.CanFindHome, false, previous?.CanFindHome == true);
        // Optics: ASCOM reports these in METRES; convert via OpticsMmFromMetres (×1000, non-positive → null). Each
        // is its own read (most mounts NotImplement them → null).
        var focalLengthMm = reads.Read(nameof(c.FocalLength), () => OpticsMmFromMetres(c.FocalLength), null, previous?.FocalLengthMm);
        var apertureMm = reads.Read(nameof(c.ApertureDiameter), () => OpticsMmFromMetres(c.ApertureDiameter), null, previous?.ApertureDiameterMm);
        // The direction pad drives BOTH axes (N/S = secondary, E/W = primary, corners = both), so
        // gate it conservatively on the mount supporting MoveAxis on each — a mount that can move only
        // one axis would silently fail the other half of the pad. The bands below are the primary
        // axis's bands intersected with the secondary's (PadBandsFrom, #1126/#1230).
        var canMoveAxis = reads.Read(nameof(c.CanMoveAxis),
            () => c.CanMoveAxis(TelescopeAxis.Primary) && c.CanMoveAxis(TelescopeAxis.Secondary), false, previous?.CanMoveAxis == true);
        // All or nothing: a list torn by a failure half way is never reported. Empty = the mount didn't say.
        var rates = reads.Read(nameof(c.TrackingRates), () => TrackingRateNames(c.TrackingRates), [], previous?.SupportedSiderealRates ?? []);
        var padBands = PadBandsFrom(pad);
        return new TelescopeCapabilitiesDto(
            CanSlew: canSlewAsync || canSlewSync, CanSync: canSync, CanPark: canPark, CanUnpark: canUnpark,
            CanSetTracking: canSetTracking, CanPulseGuide: canPulseGuide, CanFindHome: canFindHome,
            SupportedSiderealRates: rates,
            FocalLengthMm: focalLengthMm, ApertureDiameterMm: apertureMm,
            CanMoveAxis: canMoveAxis,
            MoveAxisRatesDegPerSec: [.. EndpointsOf(padBands)],
            MoveAxisRateBandsDegPerSec: BandDtosOf(padBands),
            // #1264 — the bridge's spec sheet rides the same once-per-connect read; null without one.
            MountSpecs: MountSpecSheet.TryRead(c) ?? previous?.MountSpecs,
            // #2173 — the same once-per-connect read: does the driver's FindHome search a home sensor?
            HomeIsSensorSearch: ReadHomeIsSensorSearch(c) || previous?.HomeIsSensorSearch == true);
    }

    /// <summary>The names of the rates a mount lists. Read by index (from 1): the Alpaca client's own walk of the list
    /// keeps its place in one field for the whole process, so two walks at the same time each lose rates.</summary>
    internal static IReadOnlyList<string> TrackingRateNames(ITrackingRates rates) =>
        [.. Enumerable.Range(1, rates.Count).Select(i => rates[i].ToString())];

    /// <summary>#1971 — the connected mount's driver actions, or null when it is not connected.</summary>
    internal IDriverActions? MountActions() {
        lock (_gate) {
            return _lifecycle.Live is not null ? _mountActions : null;
        }
    }

    IReadOnlyList<DriverActionsCarrier> IDriverActionsCarriers.ConnectedActionCarriers() {
        lock (_gate) {
            return MountActions() is { } actions && _lifecycle.Device is { } device
                ? [new DriverActionsCarrier(device.UniqueId, device.Name, actions)]
                : [];
        }
    }

    /// <inheritdoc/>
    public MountSpecSheetDto? CurrentMountSpecs {
        get {
            lock (_gate) {
                return MountSpecsWhileConnected(_lifecycle.State, _capabilities);
            }
        }
    }

    /// <summary>Only while connected: a disconnect keeps the last capabilities for a fast reconnect,
    /// but the prior must not be built from a mount that is not there. Pure (the test project has no
    /// fake Alpaca harness to drive a real connect/disconnect through).</summary>
    internal static MountSpecSheetDto? MountSpecsWhileConnected(EquipmentConnectionState state, TelescopeCapabilitiesDto? capabilities) =>
        state == EquipmentConnectionState.Connected ? capabilities?.MountSpecs : null;

    /// <summary>The direction pad's two AxisRates reads (Primary, Secondary) as [Min,Max] bands, each
    /// null when the read threw (transient or NotImplemented) and empty when the mount answered with
    /// no bands. Read once per need by RefreshPass and shared by the caps DTO and the #1064 rate
    /// cache. Tertiary is never read (it throws on most mounts and the pad never drives it).</summary>
    private static (IReadOnlyList<(double Min, double Max)>? Primary, IReadOnlyList<(double Min, double Max)>? Secondary) ReadPadAxisBands(ITelescopeDevice c) =>
        (ReadAxisBands(c, TelescopeAxis.Primary), ReadAxisBands(c, TelescopeAxis.Secondary));

    // Both endpoints of every band (discrete rate → Min==Max), ascending + deduped, positive only —
    // the LEGACY picker shape (`move_axis_rates_deg_per_sec`), kept for clients that predate the
    // bands. It cannot tell (0, 6) from (6, 6) — both flatten to [6] — which is why the bands
    // themselves ride the wire since #1126 (BandDtosOf).
    internal static SortedSet<double> EndpointsOf(IReadOnlyList<(double Min, double Max)> bands) {
        var rates = new SortedSet<double>();
        foreach (var (min, max) in bands) {
            if (min > 0) {
                rates.Add(min);
            }
            if (max > 0) {
                rates.Add(max);
            }
        }
        return rates;
    }

    /// <summary>The bands on the wire (#1126): <c>[{min, max}]</c> in the order given.</summary>
    internal static List<MoveAxisRateBandDto> BandDtosOf(IReadOnlyList<(double Min, double Max)> bands) =>
        bands.Select(b => new MoveAxisRateBandDto(b.Min, b.Max)).ToList();

    /// <summary>The bands the direction pad may pick from: every non-empty intersection of a primary
    /// axis band with a secondary axis band, ascending by Min. The pad drives BOTH axes with the same
    /// picked rate, but ASCOM allows each axis its own range, so a rate the primary honours could be
    /// refused on the secondary (N/S): above its ceiling it is capped, below its floor by more than
    /// <see cref="SnapUpBoundFactor"/> it is REFUSED (#1085) — which used to leave a slow diagonal
    /// press moving E/W while N/S 409'd (#1126). Clipping to the secondary's [floor, ceiling] alone
    /// stopped the 409 but not a large mismatch: a continuous primary over a discrete secondary
    /// (0.002),(0.008),(0.033),(1–4) published (0.002, 4.0), and a 5 % chip (0.2 °/s) snapped to
    /// 0.033 on N/S, so a diagonal press ran E/W 6× faster than N/S (#1230). Intersecting with the
    /// secondary's bands publishes exactly the rates BOTH axes honour as given: a rate inside any
    /// published band is never refused and never snapped on either axis. A thrown (null) or
    /// honestly-empty secondary applies no clip. When no intersection is non-empty (two discrete
    /// ladders with no step in common) the #1126 clip to the secondary's [floor, ceiling] is used
    /// instead — inside that window the secondary snaps but never refuses — and only when that is
    /// empty too is the primary set offered as-is rather than no speeds at all. Internal static so
    /// the rule is unit-testable.</summary>
    internal static List<(double Min, double Max)> PadBandsFrom((IReadOnlyList<(double Min, double Max)>? Primary, IReadOnlyList<(double Min, double Max)>? Secondary) pad) {
        if (pad.Primary is not { Count: > 0 }) {
            return [];
        }
        var primary = pad.Primary.OrderBy(b => b.Min).ToList();
        if (pad.Secondary is not { Count: > 0 }) {
            return primary;
        }
        var usable = new List<(double Min, double Max)>();
        foreach (var (pMin, pMax) in primary) {
            foreach (var (sMin, sMax) in pad.Secondary) {
                var lo = Math.Max(pMin, sMin);
                var hi = Math.Min(pMax, sMax);
                if (lo > hi + 1e-9) {
                    continue; // disjoint
                }
                var both = (lo, Math.Max(lo, hi));
                // Two pairs that intersect to the same window would publish twice.
                if (!usable.Contains(both)) {
                    usable.Add(both);
                }
            }
        }
        usable.Sort((a, b) => a.Min != b.Min ? a.Min.CompareTo(b.Min) : a.Max.CompareTo(b.Max));
        if (usable.Count > 0) {
            return usable;
        }
        var clipped = ClipToWindow(primary, pad.Secondary.Min(b => b.Min), pad.Secondary.Max(b => b.Max));
        return clipped.Count > 0 ? clipped : primary;
    }

    // The #1126 rule, kept as the fallback: each primary band clipped to [floor, ceiling], deduped.
    private static List<(double Min, double Max)> ClipToWindow(List<(double Min, double Max)> primary, double floor, double ceiling) {
        var usable = new List<(double Min, double Max)>();
        foreach (var (min, max) in primary) {
            var lo = Math.Max(min, floor);
            var hi = Math.Min(max, ceiling);
            var clipped = (lo, Math.Max(lo, hi));
            if (lo <= hi + 1e-9 && !usable.Contains(clipped)) {
                usable.Add(clipped);
            }
        }
        return usable;
    }

    /// <summary>#1230 — the capabilities are built on the first pass whose reads answered; if the
    /// secondary's AxisRates threw on that pass, the unclipped primary bands went on the wire for the
    /// session while the snap later used the real secondary bands (a chip under its floor 409'd).
    /// Called under <c>_gate</c> after the band cache is updated: re-publishes the two rate lists from
    /// the cache whenever they differ from what is published.</summary>
    /// <returns>The number of bands re-published, or null when nothing changed — logged by the
    /// caller after <c>_gate</c> is released (the nudge/stop path takes the gate too).</returns>
    private int? RepublishPadBandsLocked() {
        if (_capabilities is null || _axisBands is null) {
            return null;
        }
        var padBands = PadBandsFrom((_axisBands[0], _axisBands[1]));
        var bandDtos = BandDtosOf(padBands);
        if (_capabilities.MoveAxisRateBandsDegPerSec is { } published && published.SequenceEqual(bandDtos)) {
            return null;
        }
        _capabilities = _capabilities with {
            MoveAxisRatesDegPerSec = [.. EndpointsOf(padBands)],
            MoveAxisRateBandsDegPerSec = bandDtos,
        };
        return bandDtos.Count;
    }

    [LoggerMessage(Level = LogLevel.Information,
        Message = "MoveAxis pad bands re-published from the settled AxisRates cache ({Count} band(s)); the first capabilities pass had an axis still unread (#1230).")]
    private static partial void LogPadBandsRepublished(ILogger logger, int count);

    // Every [Minimum, Maximum] rate band for one axis (discrete rate → Min==Max), ascending by Min,
    // bands with a non-positive maximum dropped; empty when the mount answers with no bands; NULL
    // when the read threw (NotImplemented or a transient failure) so the #1064 cache can retry a
    // throw but settle on an honest empty answer.
    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "Capability read boundary: AxisRates throws on a mount that NotImplements MoveAxis for the axis; null is the honest degraded result — the caps DTO offers no speeds for it and the #1064 rate cache retries on the next pass. CA1031's log-and-recover boundary applies.")]
    private static List<(double Min, double Max)>? ReadAxisBands(ITelescopeDevice c, TelescopeAxis axis) {
        var bands = new List<(double Min, double Max)>();
        try {
            foreach (IRate rate in c.AxisRates(axis)) {
                // Finite, positive maximum only: a NaN endpoint would reach the gap branch and throw.
                if (double.IsFinite(rate.Maximum) && rate.Maximum > 0) {
                    var min = double.IsFinite(rate.Minimum) ? Math.Max(0, Math.Min(rate.Minimum, rate.Maximum)) : rate.Maximum;
                    bands.Add((min, rate.Maximum));
                }
            }
        } catch (Exception) {
            return null;
        }
        return bands.OrderBy(b => b.Min).ToList();
    }

    private static double? MaxOf(IReadOnlyList<(double Min, double Max)>? bands) =>
        bands is { Count: > 0 } ? bands.Max(b => b.Max) : null;

    /// <summary>Convert an ASCOM optics property (metres) to mm for the wire, or
    /// null when the driver reports a non-positive value (an unconfigured 0 / a
    /// bogus negative) — so the wizard never auto-fills a useless 0. Internal for
    /// direct unit testing (the read itself sits behind a sealed Alpaca client).</summary>
    internal static double? OpticsMmFromMetres(double metres) =>
        metres > 0 ? metres * 1000.0 : null;

    // Null means 'unknown', which keeps the counterweight check on (fail-safe).
    private static AlignmentMode? ReadAlignmentMode(ITelescopeDevice c, CapabilityReads reads, AlignmentMode? previous) =>
        reads.Read(nameof(c.AlignmentMode), () => c.AlignmentMode is var mode && Enum.IsDefined(mode) ? mode : (AlignmentMode?)null, null, previous);

    // The carrier object stands for the connection (a Polar Aligner may hold it), so a re-read that lists the same
    // actions keeps it.
    private IDriverActions ReadDriverActions(ITelescopeDevice client, CapabilityReads reads, IDriverActions? previous) {
        var listed = reads.Read<IReadOnlyList<string>>(nameof(client.SupportedActions),
            () => client.SupportedActions?.ToArray() ?? [], [], previous?.SupportedActions ?? []);
        return previous is not null && previous.SupportedActions.SequenceEqual(listed)
            ? previous
            : new LiveDriverActions(listed, () => _lifecycle.IsLive(client), client.Action);
    }

    /// <summary>#2073 — the mount type read at connect; see <see cref="IMountMotionControl.MountAlignmentMode"/>.</summary>
    public AlignmentMode? MountAlignmentMode {
        get {
            lock (_gate) {
                return _alignmentMode;
            }
        }
    }

    [LoggerMessage(Level = LogLevel.Warning, Message = "Telescope '{Device}': could not read {Properties} after the connect ({Reason}); asking again while the mount answers")]
    private partial void LogCapabilitiesUnread(string device, string properties, string reason);

    [LoggerMessage(Level = LogLevel.Information, Message = "Mount {Device} did not report its AlignmentMode; the counterweight check on a GoTo stays on, as for a German equatorial mount (#2073)")]
    private partial void LogAlignmentModeUnknown(string device);

    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "Per-field read boundary: an unsupported/transiently-failing EquatorialSystem read throws; report null ('read failed, retry next pass') rather than failing the whole refresh — RefreshPass distinguishes a failed read from a device genuinely reporting Other. CA1031's log-and-recover boundary applies.")]
    private static EquatorialCoordinateType? ReadEquatorialSystem(ITelescopeDevice c) {
        try {
            return c.EquatorialSystem;
        } catch (Exception) {
            return null;
        }
    }

    // #1193 — the phrases AlpacaBridge reports once it has latched after a mount link blip. Matched
    // on the whole exception chain (the Alpaca client wraps the bridge's text in a DriverException).
    // Extracted (internal) for direct unit testing.
    private static readonly string[] LatchedBridgeFaultPhrases = ["communications compromised"];

    // The message of the exception (in the chain or aggregate) that carries the latch phrase, so the
    // fault row says "Mount communications compromised", not "One or more errors occurred" (#1246).
    internal static string LatchedBridgeFaultMessage(Exception ex) {
        for (var e = ex; e is not null; e = e.InnerException) {
            if (e is AggregateException aggregate) {
                foreach (var inner in aggregate.InnerExceptions) {
                    if (IsLatchedBridgeFault(inner)) {
                        return LatchedBridgeFaultMessage(inner);
                    }
                }
            }
            foreach (var phrase in LatchedBridgeFaultPhrases) {
                if (e.Message.Contains(phrase, StringComparison.OrdinalIgnoreCase)) {
                    return e.Message;
                }
            }
        }
        return ex.Message;
    }

    internal static bool IsLatchedBridgeFault(Exception? ex) {
        for (var e = ex; e is not null; e = e.InnerException) {
            // #1246 — ReadRuntime reports every failed read; any one of them carrying the phrase is the latch.
            if (e is AggregateException aggregate) {
                foreach (var inner in aggregate.InnerExceptions) {
                    if (IsLatchedBridgeFault(inner)) {
                        return true;
                    }
                }
            }
            foreach (var phrase in LatchedBridgeFaultPhrases) {
                if (e.Message.Contains(phrase, StringComparison.OrdinalIgnoreCase)) {
                    return true;
                }
            }
        }
        return false;
    }

    // #1193's never-during-a-slew rule. The runtime's own Slewing answer decides when it answered;
    // when the Slewing read is latched too (#1246) its false is a fallback, so SlewWatch's open
    // episode (the goto this daemon saw start) stands in — bounded by LatchedSlewHold, after which
    // the latch trips anyway, since a bridge that never clears must still reach the ladder.
    private bool SlewMayBeInFlight(TelescopeStateDto runtime, bool slewingUnknown) {
        if (runtime.State.Equals("slewing", StringComparison.Ordinal)) {
            return true;
        }
        if (!slewingUnknown) {
            return false;
        }
        string? logExpired = null;
        try {
            lock (_gate) {
                if (!SlewWatch.InSlew) {
                    _latchedSlewHoldSince = null;
                    _latchedSlewHoldExpiredLogged = false;
                    return false;
                }
                _latchedSlewHoldSince ??= DateTimeOffset.UtcNow;
                // Once expired it stays expired while the latch persists (only a clean tick or a closed
                // episode resets it), so every later latched tick trips at once rather than holding again.
                if (DateTimeOffset.UtcNow - _latchedSlewHoldSince.Value >= LatchedSlewHold) {
                    if (!_latchedSlewHoldExpiredLogged) {
                        _latchedSlewHoldExpiredLogged = true; // once per hold, not per tick
                        logExpired = _lifecycle.Device?.Name ?? "?";
                    }
                    return false;
                }
                return true;
            }
        } finally {
            if (logExpired is not null) {
                LogLatchedSlewHoldExpired(logExpired); // off-lock, like the file's other logs
            }
        }
    }

    [LoggerMessage(Level = LogLevel.Warning, Message = "Telescope '{Device}': the Slewing read has been latched for the whole slew hold with a goto open — tripping the latched fault anyway (#1246)")]
    private partial void LogLatchedSlewHoldExpired(string device);

    // Same transition as the probe streak (the module's trip), with its own fault details so the log
    // says what happened, and latched once per episode (see _bridgeFaultTripped). The §42.3 ladder's
    // reconnect is the disconnect + reconnect that clears the bridge. Returns true when it tripped.
    private bool TripLatchedBridgeFault(ITelescopeDevice probed, Exception error) {
        lock (_gate) {
            if (_bridgeFaultTripped || !_lifecycle.IsLive(probed)) {
                return false;
            }
            _bridgeFaultTripped = true; // before the trip: the ladder's reconnect may follow at once
        }
        var message = LatchedBridgeFaultMessage(error); // the matching read's text, not an aggregate's wrapper
        if (!_lifecycle.TripConnectionLost(probed,
                $"bridge reports a latched mount fault ({message}) — reconnecting clears it (#1193)")) {
            lock (_gate) {
                _bridgeFaultTripped = false; // a reconnect swapped the session first: nothing was tripped
            }
            return false;
        }
        LogBridgeFaultLatched(_lifecycle.Device?.Name ?? "?", message);
        return true;
    }

    [LoggerMessage(Level = Microsoft.Extensions.Logging.LogLevel.Warning, Message = "Telescope '{Device}' reports a latched bridge fault ('{Error}') — marked Error for the §42.3 reconnect (#1193)")]
    private partial void LogBridgeFaultLatched(string device, string error);

    private static OperationAcceptedDto Accepted(string operationType, string? idempotencyKey) =>
        new(OperationId: Guid.NewGuid(),
            OperationType: operationType,
            AcceptedUtc: DateTimeOffset.UtcNow,
            IdempotencyKey: idempotencyKey);

    // Extracted (internal) for direct unit testing. ASCOM equatorial coordinates: RA in [0, 24)
    // hours, Dec in [-90, 90] degrees (the poles are valid). #2075 — NaN and ±Infinity are out of
    // range too: every ordered comparison with NaN is false, so without the IsFinite terms a NaN
    // target passed this check and reached the mount.
    internal static bool IsCoordinateOutOfRange(double raHours, double decDeg) =>
        !double.IsFinite(raHours) || !double.IsFinite(decDeg)
        || raHours < 0 || raHours >= 24 || decDeg < -90 || decDeg > 90;

    public void Dispose() {
        _leaseTimer.Dispose();
        _lifecycle.Dispose();
        GC.SuppressFinalize(this);
    }

    [LoggerMessage(Level = LogLevel.Warning, Message = "Telescope slew to RA {Ra}h Dec {Dec}° failed: {Reason}")]
    private partial void LogSlewFailed(Exception ex, double ra, double dec, string reason);

    [LoggerMessage(Level = LogLevel.Warning, Message = "Telescope slew to RA {Ra}h Dec {Dec}° dropped: {Why} after the GoTo was accepted")]
    private partial void LogSlewDropped(double ra, double dec, string why);

    [LoggerMessage(Level = LogLevel.Warning, Message = "Telescope {What}: a stop ({By}) landed while it was being sent; the mount is aborted again")]
    private partial void LogAbortedAgain(string what, string by);

    [LoggerMessage(Level = LogLevel.Warning, Message = "Telescope {What}: a {Move} came while it was being sent; it is not aborted again, so the {Move} is not stopped")]
    private partial void LogNotAbortedAgainMoveWins(string what, string move);

    [LoggerMessage(Level = LogLevel.Warning, Message = "Telescope {What}: a newer move was sent after the stop that landed while this one was being sent; it is not aborted again, so that move is not stopped")]
    private partial void LogNotAbortedAgainNewerCommand(string what);

    [LoggerMessage(Level = LogLevel.Warning, Message = "Telescope {What}: a newer move sent after the stop that landed while this one was being sent is still on its way; this one is aborted again only if that move fails")]
    private partial void LogReAbortKeptBack(string what);

    [LoggerMessage(Level = LogLevel.Warning, Message = "Telescope: the mount did not take the AbortSlew it is owed; it is sent again in {Seconds:F1} s, until the mount takes one or a newer move, or stands still (#2067)")]
    private partial void LogAbortOwed(double seconds);

    [LoggerMessage(Level = LogLevel.Information, Message = "Telescope: a move waits for a stop already on its way to reach the mount first")]
    private partial void LogMoveWaitsForReAbort();

    [LoggerMessage(Level = LogLevel.Warning, Message = "Telescope: a stop already on its way did not finish within {Seconds} s; the move is sent anyway")]
    private partial void LogMoveReAbortWaitExpired(int seconds);

    [LoggerMessage(Level = LogLevel.Warning, Message = "Telescope {What}: no stop reason was kept for the count that raced it; aborting it again as user_request")]
    private partial void LogAbortReasonUnknown(string what);

    [LoggerMessage(Level = LogLevel.Warning, Message = "Telescope park dropped: {Why} after the Park was accepted")]
    private partial void LogParkDropped(string why);

    [LoggerMessage(Level = LogLevel.Warning, Message = "Telescope Find Home dropped: {Why} after the Find Home was accepted")]
    private partial void LogFindHomeDropped(string why);

    [LoggerMessage(Level = LogLevel.Warning, Message = "telescope: motion fenced ({Reason}) — every routine that drives the motors stops, and no queued GoTo or Park goes out")]
    private partial void LogMotionFenced(string reason);

    [LoggerMessage(Level = LogLevel.Warning, Message = "Telescope control op {Op} failed: {Reason}")]
    private partial void LogControlFailed(Exception ex, string op, string reason);
}