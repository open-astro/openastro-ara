// The device-event members satisfy the equipment mediator interface but are never raised server-side
// (the Flutter client drives state over REST/WS), so CS0067 "event is never used" is expected here
// and intentionally suppressed for the whole file — same as the other *Service.Mediator.cs partials.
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
using ASCOM.Common.DeviceInterfaces;
using Microsoft.Extensions.Logging;
using OpenAstroAra.Astrometry;
using OpenAstroAra.Core.Enums;
using OpenAstroAra.Core.Model;
using OpenAstroAra.Equipment.Equipment.MyTelescope;
using OpenAstroAra.Equipment.Interfaces;
using OpenAstroAra.Equipment.Interfaces.Mediator;
using OpenAstroAra.PlateSolving.Interfaces;
using OpenAstroAra.Profile.Interfaces;
using OpenAstroAra.Server.Contracts;
using OpenAstroAra.Server.Contracts.Refusals;
using System;
using System.Collections.Generic;
using System.Diagnostics.CodeAnalysis;
using System.Globalization;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Server.Services;

/// <summary>
/// §14e — the real <see cref="TelescopeService"/> also serves the Sequencer's
/// <see cref="ITelescopeMediator"/> (playbook §8.1: one singleton backs both the REST service and the
/// mediator), so the telescope instructions (<c>SetTracking</c>, <c>UnparkScope</c>, <c>ParkScope</c>,
/// <c>FindHome</c>, <c>SlewScopeToRaDec</c>) drive the live Alpaca mount instead of the
/// <c>HeadlessTelescopeMediator</c> stub.
///
/// The long-running ops (<see cref="SlewToCoordinatesAsync(Coordinates, MoveAsker, CancellationToken)"/>,
/// <see cref="ParkTelescope"/>, <see cref="UnparkTelescope"/>,
/// <see cref="FindHome(IProgress{ApplicationStatus}, MoveAsker, CancellationToken)"/>) drive the device and
/// block on a bounded wait for their terminal condition (settled-on-target, AtPark, !AtPark, AtHome),
/// returning <c>true</c> only when reached — through the shared device-command module (ADR 0011),
/// as the focuser/rotator/dome mediators do. The tracking writes are prompt synchronous calls.
/// The §28 centering loop also drives <see cref="Sync(Coordinates)"/> (a real
/// <c>SyncToCoordinates</c>, epoch-transformed + capability/parked-guarded), and the §58.4
/// <see cref="MeridianFlip"/> is the pier-side hint + goto the flip executor runs (#1238).
/// <see cref="SlewToTopocentricCoordinates"/> aims twilight sky flats (#1185): an ordinary goto to an
/// altitude and azimuth. Members no registered consumer reaches (MoveAxis, PulseGuide, custom tracking
/// rates, snap port) stay no-op stubs — each is documented at its declaration.
/// </summary>
public sealed partial class TelescopeService : ITelescopeMediator, IPlateSolveMount {

    // ADR 0011 rule 5: the mount commands' timeout values. Hard timeout = wall-clock ceiling for a single
    // blocking mount call (Park/Unpark/FindHome/the slew kickoff/Sync): a silent device must not park a
    // sequence thread until the OS TCP timeout. The settle wait adds its own bound on top (1,800 x 100 ms
    // = ~3min for park/unpark/findhome), so ~8min worst case; cancellation cuts it short. The motion flag
    // is required: an unreadable Slewing keeps polling.
    internal static readonly DeviceCommandPolicy MountOpPolicy = new(Contracts.DeviceType.Telescope,
        HardTimeout: TimeSpan.FromMinutes(5), PollInterval: TimeSpan.FromMilliseconds(100), MaxPolls: 1800);
    // Slews get their own, larger ceiling: a slow-slew mount (1–2°/s and below) doing a long goto
    // can legitimately take 5–10 minutes, and a settled-too-early ceiling reports a SUCCESSFUL slew
    // as false to the instruction. ~600s covers a worst-case meridian-to-horizon goto on slow gear
    // without meaningfully widening the hung-driver window (cancellation still cuts it short).
    internal static readonly DeviceCommandPolicy SlewPolicy = MountOpPolicy with { MaxPolls = 6000 };

    // Test seams: millisecond timeouts. Production keeps MountOpPolicy / SlewPolicy.
    internal DeviceCommandPolicy CommandPolicy { get; set; } = MountOpPolicy;
    internal DeviceCommandPolicy SlewCommandPolicy { get; set; } = SlewPolicy;
    // Instance-settable (#1265) so a bench fixture can prove the slew's settle-exhaustion fault in a
    // few polls instead of ten minutes; the daemon never sets it.
    internal int SlewSettleMaxPolls {
        get => SlewCommandPolicy.MaxPolls;
        set => SlewCommandPolicy = SlewCommandPolicy with { MaxPolls = value };
    }

    // Built per call, inside the caller's async context, so RunWithoutOpFaultsAsync (#1536) reaches it.
    private DeviceCommand Command(DeviceCommandPolicy policy) =>
        new(OpFaultsSuppressed ? policy with { PublishFaults = false } : policy, _faults, _logger);
    // #1124 — bound on the on-demand EquatorialSystem read a slew/sync makes before the first
    // refresh has landed it: one property GET, so a few seconds is generous; Sync takes no token.
    private static readonly TimeSpan EquatorialSystemReadTimeout = TimeSpan.FromSeconds(10);
    // Sanity bound on the post-slew pointing, paired with the authoritative !Slewing signal. Generous
    // (5°, parity with the dome's azimuth window) on purpose: it only guards against a premature exit
    // where Slewing hasn't asserted yet and the mount is still at its old heading — a *completed*
    // slew (Slewing==false) settles well inside it.
    private const double SlewToleranceDeg = 5.0;

    /// <summary>
    /// Synchronous live snapshot for the Sequencer, served from the §32.4 cache (no blocking HTTP on
    /// the sequence thread). Never throws after Dispose — a running sequence may poll during shutdown,
    /// in which case it reports "not connected". Populates the fields the registered instructions'
    /// Validate/Execute read (Connected, AtPark, CanFindHome, TrackingModes), the cheap
    /// position/state fields already in the cache, and the meridian bookkeeping the
    /// <c>MeridianFlipTrigger</c> evaluates at every item boundary (#1229): <c>SideOfPier</c> from the
    /// mount, <c>SiderealTime</c> from the profile site longitude, <c>TimeToMeridianFlip</c> through
    /// the shared <see cref="OpenAstroAra.Astrometry.MeridianFlip.TimeToMeridianFlip"/> rule. The remaining TelescopeInfo
    /// members (guide rates, axis rates, …) stay at their defaults — no headless instruction consumes
    /// them and each would need additional per-poll device reads.
    /// </summary>
    public TelescopeInfo GetInfo() {
        lock (_gate) {
            var connected = _lifecycle.Live is not null;
            var runtime = _runtime;
            var caps = _capabilities;
            var epoch = MapEpoch(_equatorialSystemRaw);
            var info = new TelescopeInfo {
                Connected = connected,
                Name = _lifecycle.Device?.Name ?? string.Empty,
                DeviceId = _lifecycle.Device?.UniqueId ?? string.Empty,
                RightAscension = connected ? runtime.RightAscensionHours ?? 0 : 0,
                Declination = connected ? runtime.DeclinationDegrees ?? 0 : 0,
                TrackingEnabled = connected && runtime.Tracking,
                AtPark = connected && runtime.Parked,
                AtHome = connected && runtime.AtHome,
                Slewing = connected && runtime.State == "slewing",
                EquatorialSystem = connected ? epoch : Epoch.J2000,
                CanFindHome = connected && caps?.CanFindHome == true,
                CanPark = connected && caps?.CanPark == true,
                CanSetTrackingEnabled = connected && caps?.CanSetTracking == true,
                SideOfPier = connected ? _sideOfPier : PierSide.pierUnknown,
                SideBeforeMeridian = connected ? _pierSideWatch.SideBeforeMeridian : null,
                SiderealTime = double.NaN,
                TimeToMeridianFlip = double.NaN,
            };
            // #1124 — RA/Dec whose frame hasn't been read yet has no honest epoch label: leave the
            // pointing unset (frames record no RA/DEC/EQUINOX, as before the first position read)
            // rather than label it JNOW and have the capture path precess it into a wrong J2000.
            if (connected && _equatorialSystemKnown
                    && runtime.RightAscensionHours is double ra && runtime.DeclinationDegrees is double dec) {
                info.Coordinates = new Coordinates(Angle.ByHours(ra), Angle.ByDegree(dec), epoch);
            }
            // #1159 — where the last slew was aimed: the mount's own TargetRA/TargetDec registers (§57.9,
            // already masked after a Park/Home by the target latch), in the same frame as the position.
            // Null when the mount reports none, so a consumer never mistakes "unknown" for 0h/0°.
            if (connected && _equatorialSystemKnown
                    && runtime.TargetRightAscensionHours is double targetRa && runtime.TargetDeclinationDegrees is double targetDec) {
                info.TargetCoordinates = new Coordinates(Angle.ByHours(targetRa), Angle.ByDegree(targetDec), epoch);
            }
            if (connected) {
                info.TrackingModesUnread = caps is null || _trackingModesUnread;
                if (caps is not null) {
                    PopulateTrackingModes(info.TrackingModes, caps);
                }
            }
            // #1229 — the meridian bookkeeping. Every "can't say" lands as NaN (the TelescopeInfo
            // default of 0 read as "the flip window is NOW" to the trigger's side-of-pier-disabled
            // branch, which fired a flip at the first boundary of every run on a tracking mount).
            if (connected) {
                var profile = _profileService?.ActiveProfile;
                (info.SiderealTime, info.TimeToMeridianFlip) = MeridianBookkeeping(
                    info.Coordinates, info.SideOfPier, profile?.MeridianFlipSettings,
                    profile?.AstrometrySettings.Longitude, UtcNow());
            }
            return info;
        }
    }

    private readonly PierSideWatch _pierSideWatch = new(); // under _gate; kept across a reconnect of the same mount

    // Caller holds _gate. #1134 — the driver's pier side, or the side the mount was last seen on when the driver's
    // word changed with the hour angle alone.
    private PierSide PierSideNowLocked(PierSide reported, TelescopeStateDto runtime) {
        double? hourAngle = runtime.RightAscensionHours is double ra
                && _profileService?.ActiveProfile?.AstrometrySettings?.Longitude is double longitude && double.IsFinite(longitude)
            ? Math.IEEERemainder(SiteAstrometry.LocalSiderealTimeDeg(UtcNow(), longitude) / 15.0 - ra, 24.0)
            : null;
        return _pierSideWatch.Observe(_lifecycle.Device?.UniqueId, reported, runtime.RightAscensionHours, hourAngle, runtime.State == "slewing");
    }

    /// <summary>#1134 — the pier side as the driver reports it; <see cref="GetInfo"/> has the side the mount is on.
    /// Unknown when the mount is not connected.</summary>
    internal PierSide DriverSideOfPier {
        get {
            lock (_gate) {
                return _lifecycle.Live is not null ? _driverSideOfPier : PierSide.pierUnknown;
            }
        }
    }

    // Injectable clock for the sidereal-time bookkeeping (tests pin the instant).
    internal Func<DateTimeOffset> UtcNow { get; set; } = () => DateTimeOffset.UtcNow;

    /// <summary>
    /// #1229 — the two trigger inputs, from the cached position + the profile site rather than the
    /// mount's own clock (the profile is the authority for every other sky computation: the §58.9
    /// altitude floor, Tonight's Sky, polar alignment — one sky model). Local sidereal time in hours
    /// from the site longitude; time to the flip in hours through the NINA rule the trigger's
    /// window math expects (<c>MaxMinutesAfterMeridian</c> shift + the side-of-pier 12 h deferrals).
    /// NaN for either when it cannot be computed: no site, no position, no flip settings, or the
    /// J2000→JNOW transform's natives missing — the trigger skips a NaN with a warning, which is
    /// the safe side (a flip never fires on a guess). Extracted (internal) for direct unit testing.
    /// </summary>
    internal static (double SiderealTimeHours, double TimeToMeridianFlipHours) MeridianBookkeeping(
            Coordinates? coordinates, PierSide sideOfPier, IMeridianFlipSettings? flipSettings,
            double? siteLongitudeDeg, DateTimeOffset atUtc) {
        if (siteLongitudeDeg is not double longitude || double.IsNaN(longitude)) {
            return (double.NaN, double.NaN);
        }
        var lstHours = SiteAstrometry.LocalSiderealTimeDeg(atUtc, longitude) / 15.0;
        if (coordinates is null || flipSettings is null) {
            return (lstHours, double.NaN);
        }
        try {
            var timeToFlip = OpenAstroAra.Astrometry.MeridianFlip.TimeToMeridianFlip(flipSettings, coordinates, Angle.ByHours(lstHours), sideOfPier);
            return (lstHours, timeToFlip.TotalHours);
        } catch (Exception ex) when (ex is DllNotFoundException or EntryPointNotFoundException
                or BadImageFormatException or TypeInitializationException) {
            // Same native-load failure set TransformBestEffort tolerates: a J2000 mount's position
            // needs the SOFA/NOVAS precession to JNOW, and a dev box without the natives must
            // degrade to "unknown" (NaN), never to a flip time computed in the wrong frame.
            return (lstHours, double.NaN);
        }
    }

    /// <summary>2026-12-03 — where a mount that stopped tracking points: its hour angle (LST minus the JNow
    /// RA, in -12..12 h; negative = east of the meridian) and the latest Ara may flip (the profile's
    /// <c>MaxMinutesAfterMeridian</c>). Null hour angle when it cannot be said: not connected, no
    /// position or site, or the J2000→JNow natives missing. A stopped mount's hour angle stays where it
    /// stopped (its RA follows the sky), so a read seconds later still says where the stop happened.</summary>
    public (double? HourAngleHours, double FlipMaxMinutesAfterMeridian) TrackingStopPosition() {
        var info = GetInfo();
        var profile = _profileService?.ActiveProfile;
        var flipMax = profile?.MeridianFlipSettings?.MaxMinutesAfterMeridian ?? 10;
        if (!info.Connected || profile?.AstrometrySettings.Longitude is not double longitude || double.IsNaN(longitude)) {
            return (null, flipMax);
        }
        // The RA is the cached read: if fresh reads keep failing it is a little older than this LST, so the
        // hour angle can read a few seconds further west than the mount is. That only leans toward "do not
        // turn tracking on", the safe side.
        var lstHours = SiteAstrometry.LocalSiderealTimeDeg(UtcNow(), longitude) / 15.0;
        return (HourAngleHours(info.Coordinates, lstHours), flipMax);
    }

    /// <summary>The hour angle in hours, -12..12 (negative = east), of <paramref name="coordinates"/> at the
    /// local sidereal time <paramref name="lstHours"/>; null when unknown. Extracted for direct unit testing.</summary>
    internal static double? HourAngleHours(Coordinates? coordinates, double lstHours) {
        if (coordinates is null || double.IsNaN(lstHours)) {
            return null;
        }
        try {
            var hourAngle = (lstHours - coordinates.Transform(Epoch.JNOW).RA) % 24.0;
            if (hourAngle < -12.0) {
                hourAngle += 24.0;
            } else if (hourAngle >= 12.0) {
                hourAngle -= 24.0;
            }
            return hourAngle;
        } catch (Exception ex) when (ex is DllNotFoundException or EntryPointNotFoundException
                or BadImageFormatException or TypeInitializationException) {
            return null; // the same native-load failures MeridianBookkeeping tolerates
        }
    }

    // TrackingModes drives SetTracking.Validate (it checks Contains(TrackingMode)). The cached
    // capability strings are our own ReadCapabilities output (DriveRate.ToString()), so exact
    // enum-name matching is correct; Stopped is always reachable when the mount lets us stop tracking.
    // An empty list means the mount didn't say which rates it has: every mount that tracks does so at the
    // sidereal rate, so that one is offered and the driver decides (as SetTrackingRateAsync does).
    private static void PopulateTrackingModes(IList<TrackingMode> modes, TelescopeCapabilitiesDto caps) {
        foreach (var rate in caps.SupportedSiderealRates) {
            if (MapDriveRateName(rate) is { } mode && !modes.Contains(mode)) {
                modes.Add(mode);
            }
        }
        if (caps.CanSetTracking && caps.SupportedSiderealRates.Count == 0) {
            modes.Add(TrackingMode.Sidereal);
        }
        if (caps.CanSetTracking && !modes.Contains(TrackingMode.Stopped)) {
            modes.Add(TrackingMode.Stopped);
        }
    }

    // Extracted (internal) for direct unit testing.
    internal static TrackingMode? MapDriveRateName(string driveRate) => driveRate switch {
        nameof(DriveRate.Sidereal) => TrackingMode.Sidereal,
        nameof(DriveRate.Lunar) => TrackingMode.Lunar,
        nameof(DriveRate.Solar) => TrackingMode.Solar,
        nameof(DriveRate.King) => TrackingMode.King,
        _ => null,
    };

    // ASCOM's mount-native coordinate system → NINA Epoch. Topocentric/Other map to JNOW: the mount
    // wants current-epoch coordinates. Only meaningful for a system actually READ from the device:
    // the "not yet read" sentinel (also Other) must never reach the slew/sync transform or the
    // capture pointing, so those paths gate on _equatorialSystemKnown (#1124). Extracted (internal)
    // for direct unit testing.
    internal static Epoch MapEpoch(EquatorialCoordinateType equatorialSystem) => equatorialSystem switch {
        EquatorialCoordinateType.J2000 => Epoch.J2000,
        EquatorialCoordinateType.J2050 => Epoch.J2050,
        EquatorialCoordinateType.B1950 => Epoch.B1950,
        _ => Epoch.JNOW,
    };

    // The epoch a slew target is transformed into. Coordinates.Transform only supports the
    // J2000/JNOW target frames (it throws NotSupportedException for the rest), so a mount reporting
    // J2050/B1950 (vanishingly rare) gets current-epoch coordinates — the nearest supported frame,
    // and far better than faulting the sequence. Extracted (internal) for direct unit testing.
    internal static Epoch MapSlewEpoch(EquatorialCoordinateType equatorialSystem) {
        var epoch = MapEpoch(equatorialSystem);
        return epoch is Epoch.J2000 or Epoch.JNOW ? epoch : Epoch.JNOW;
    }

    // Cross-epoch transforms P/Invoke the SOFA/NOVAS natives. The Pi package ships them (#1092)
    // and Program.cs logs their presence at boot, but a dev box or a hand-rolled install can still
    // lack them, so a missing/broken native must degrade to the untransformed target (≤ ~arcminutes of precession drift J2000↔JNOW today,
    // within a typical pointing model's slop) instead of failing the instruction. Only the
    // native-load failure modes are caught — a genuine astrometry error still surfaces (and then
    // fails the instruction). Internal for direct unit testing.
    internal Coordinates TransformBestEffort(Coordinates coords, Epoch targetEpoch) {
        try {
            return coords.Transform(targetEpoch);
        } catch (Exception ex) when (ex is DllNotFoundException or EntryPointNotFoundException
                or BadImageFormatException or TypeInitializationException) {
            LogTransformFallback(ex, targetEpoch);
            return coords;
        }
    }

    // #1124 — the mount's coordinate system for a slew/sync target. Known → the cached value.
    // Not read yet (the connect's first refresh is still in flight, or every read so far failed) →
    // one on-demand read, bounded by EquatorialSystemReadTimeout, committed to the cache on success
    // so the refresh stops retrying. Null means still unknown: the caller refuses the op rather than
    // guess JNOW (a J2000 target precessed into JNOW for a J2000 mount lands ~0.36° off). A read
    // against a client that was superseded or disconnected meanwhile is not trusted.
    private async Task<EquatorialCoordinateType?> ResolveEquatorialSystemAsync(ITelescopeDevice client, CancellationToken ct) {
        lock (_gate) {
            if (_equatorialSystemKnown && _lifecycle.IsCurrent(client)) {
                return _equatorialSystemRaw;
            }
        }
        // ReadEquatorialSystem never throws (a failed read is null), so the task abandoned on a
        // timeout needs no observer.
        var read = Task.Run(() => ReadEquatorialSystem(client), CancellationToken.None);
        EquatorialCoordinateType? value;
        try {
            value = await read.WaitAsync(EquatorialSystemReadTimeout, ct).ConfigureAwait(false); // a sequencer cancel propagates
        } catch (TimeoutException) {
            value = null;
        }
        lock (_gate) {
            if (!_lifecycle.IsLive(client)) {
                return null;
            }
            if (_equatorialSystemKnown) {
                return _equatorialSystemRaw; // a refresh pass landed the read meanwhile
            }
            if (value is not null) {
                _equatorialSystemRaw = value.Value;
                _equatorialSystemKnown = true;
            }
            return value;
        }
    }

    public Task<bool> SlewToCoordinatesAsync(Coordinates coords, MoveAsker asker, CancellationToken token) {
        ArgumentNullException.ThrowIfNull(coords);
        _ = MoveAdmission.RulesFor(asker, MoveKind.Slew); // #2139 — an asker with no slew row cannot ask for one
        return GotoThenSettleAsync();

        async Task<bool> GotoThenSettleAsync() {
            var arrived = await GotoAsync(coords, asker, token).ConfigureAwait(false);
            if (arrived) {
                await PostSlewSettleAsync(token).ConfigureAwait(false);
            }
            return arrived;
        }
    }

    // Test knob: the altitude and azimuth to RA/Dec conversion (a test stands in for a missing astronomy library).
    internal Func<TopocentricCoordinates, Coordinates> ToEquatorial { get; set; } = coords => coords.Transform(Epoch.JNOW);

    /// <summary>#1185 — a goto to an altitude and azimuth (SlewScopeToAltAz: twilight sky flats). The place becomes the RA/Dec
    /// it has at this moment and goes the way of every goto, so the asker's Move Admission rules, the position limits, the
    /// parked and clock checks and the settle apply. With nothing to work the place out from it is refused: never a guess.</summary>
    public Task<bool> SlewToTopocentricCoordinates(TopocentricCoordinates coords, MoveAsker asker, CancellationToken token) {
        ArgumentNullException.ThrowIfNull(coords);
        if (ConnectedClientOrNull() is null) {
            return Task.FromResult(false); // before the conversion, as in GotoAsync: it calls the native library
        }
        if (!HasSite(coords.Latitude.Degree, coords.Longitude.Degree)) {
            throw AltAzRefused("The site has no location, so there is no way to tell where that part of the sky is. Set the location in Settings.");
        }
        Coordinates target;
        try {
            target = ToEquatorial(coords);
        } catch (Exception ex) when (ex is DllNotFoundException or EntryPointNotFoundException
                or BadImageFormatException or TypeInitializationException) {
            throw AltAzRefused("The astronomy library is missing on the server, so there is no way to tell where that part of the sky is. Install the server again.", ex);
        }
        return SlewToCoordinatesAsync(target, asker, token);
    }

    [Obsolete("Use SlewToTopocentricCoordinates instead.")]
    public Task<bool> SlewToCoordinatesAsync(TopocentricCoordinates coords, MoveAsker asker, CancellationToken token) =>
        SlewToTopocentricCoordinates(coords, asker, token);

    private SequenceEntityFailedException AltAzRefused(string reason, Exception? cause = null) {
        LogSlewTargetRefused("telescope.slew", reason);
        return cause is null ? new SequenceEntityFailedException(reason) : new SequenceEntityFailedException(reason, cause);
    }

    // The goto alone: drive the slew and wait for arrival, no settle. The flip goto uses it directly —
    // MeridianFlipExecutor settles after it with MeridianFlipSettings.SettleTime. #2075 — every
    // mediator slew (sequence, centering, meridian flip) is range-checked here, after the
    // epoch transform: RA is wrapped into [0, 24) and a Dec outside ±90° or a non-finite coordinate is
    // refused before anything reaches the mount. #2139 — each check runs where Move Admission's table binds the asker
    // (record 0026). #2140 — this replaces the old "no horizon check here" note: a Session's, Center's and the flip's GoTo
    // are checked for the position limits too (lowest altitude, counterweight); a refusal fails the instruction carrying the
    // Refusal and posts a notice. Target recenter and the resume refinement still ask the horizon up front and skip.
    private Task<bool> GotoAsync(Coordinates coords, MoveAsker asker, CancellationToken token, long? askedAt = null) {
        var abortEpoch = askedAt ?? PlanMoveAskedAt(goTo: true); // #2067 — a stop from here on wins over this GoTo, however long its checks take
        var parkedBinds = MoveAdmission.Binds(asker, MoveKind.Slew, MoveRule.Parked);
        ITelescopeDevice client;
        bool parked;
        lock (_gate) {
            // Connected check BEFORE the transform: Transform P/Invokes NOVAS, which must not run
            // (and on a dev box without the native lib, cannot run) for a slew that is going to be
            // reported as failed anyway.
            var live = _lifecycle.Live;
            if (live is null) {
                return Task.FromResult(false);
            }
            client = live;
            parked = _runtime.Parked;
        }
        if (parked && parkedBinds) {
            // ASCOM mounts throw on slew-while-parked; pre-empt with a clean failure (the instruction
            // has already surfaced the parked warning to the user).
            LogMountOpRejectedParked("telescope.slew");
            return Task.FromResult(false);
        }
        return SlewCoreAsync();

        async Task<bool> SlewCoreAsync() {
            // #2140 — the position limits, before the clock wait and before anything is sent.
            await ThrowIfPastALimitAsync(asker, coords, "telescope.slew").ConfigureAwait(false);
            // #2071 — a sequencer slew, Center and the flip goto all come
            // here: refuse before anything is sent while the mount's clock is not verified.
            if (MoveAdmission.Binds(asker, MoveKind.Slew, MoveRule.Clock)
                    && await MountClockRefusalAfterPushAsync(token).ConfigureAwait(false) is { } clockRefusal) {
                LogMountOpRejectedClock("telescope.slew", clockRefusal);
                throw new SequenceEntityFailedException(clockRefusal);
            }
            // The wait above can span a reconnect: go on with the device connected now, never the one
            // read before it (disposed by then), and check it again as GotoAsync did.
            lock (_gate) {
                var live = _lifecycle.Live;
                if (live is null) {
                    return false;
                }
                client = live;
                parked = _runtime.Parked;
            }
            if (parked && parkedBinds) {
                LogMountOpRejectedParked("telescope.slew");
                return false;
            }
            // #2070 — a goto from a position model that is not trusted (a false zero after a power loss)
            // drives the tube to the wrong place: fail the instruction before anything is sent. It throws,
            // like the unknown-system refusal below, so a blind SlewScopeToRaDec shows it.
            if (MoveAdmission.Binds(asker, MoveKind.Slew, MoveRule.Pose)) {
                await ThrowIfPoseUnverifiedForSequenceAsync(client, "telescope.slew", token).ConfigureAwait(false);
            }
            // #1124 — a slew right after connect can beat the first refresh: read the system now
            // rather than guess. Still unknown → fail the instruction without sending anything
            // (SlewScopeToRaDec's blind slew ignores a false return, so a refusal must throw to be seen;
            // its centring path turns a false return into a failed step).
            var equatorialSystem = await ResolveEquatorialSystemAsync(client, token).ConfigureAwait(false);
            if (equatorialSystem is null) {
                LogMountOpRejectedUnknownSystem("telescope.slew");
                throw new SequenceEntityFailedException(UnknownSystemMessage("telescope.slew"));
            }
            // Transform to the mount's native coordinate system (a J2000 sequence target sent raw to
            // a JNOW mount would be off by the precession drift, ~arcminutes). Best-effort: the
            // cross-epoch path P/Invokes SOFA/NOVAS (shipped with the Pi package since #1092, but
            // absent on an unstaged dev box) — a missing native falls back to the untransformed
            // target rather than failing the run (same-epoch transforms are pure managed).
            var target = TransformBestEffort(coords, MapSlewEpoch(equatorialSystem.Value));
            // #2075 — validate before the target latch, the slew watch and the mount op: a refused
            // target sends nothing to the mount and publishes no op fault (the mount did nothing
            // wrong, so it must not count toward abort_and_park). Throw rather than return false:
            // SlewScopeToRaDec's blind slew ignores a false return, and the mount's own refusal
            // already reaches the caller as this exception type through RunMountCommandAsync.
            var targetRa = WrapRaHours(target.RA);
            var targetDec = target.Dec;
            if (MoveAdmission.Binds(asker, MoveKind.Slew, MoveRule.Range)
                    && SlewTargetRefusal(targetRa, targetDec, "telescope.slew") is string refusal) {
                LogSlewTargetRefused("telescope.slew", refusal);
                throw new SequenceEntityFailedException(refusal);
            }
            lock (_gate) {
                TargetLatch.NoteTargetCommand(); // §57.9 — a goto re-arms the target display
                SlewWatch.NoteSlewTarget(targetRa, targetDec); // §57.8 — slew_started carries the intent
            }
            try {
                return await RunMountCommandAsync(SlewCommandPolicy, "telescope.slew", (asker, MoveKind.Slew),
                    // Async goto: returns immediately, Slewing goes true; the settle-wait
                    // confirms arrival. Same call the REST SlewInBackground path uses.
                    c => {
                        token.ThrowIfCancellationRequested(); // #2067 — as in FindHome
                        c.SlewToCoordinatesAsync(targetRa, targetDec);
                    },
                    c => !ReadSlewing(c) && PointingNear(c, targetRa, targetDec),
                    token,
                    gotoTargetDecDeg: targetDec,
                    askedAt: abortEpoch).ConfigureAwait(false);
            } finally {
                // Consume-or-clear (#836 r2/r5): when the op returns — success, failure, or throw —
                // this command's episode is over. Either the poll consumed the target (clear is a
                // no-op) or a fast slew settled between ticks and never opened an episode; in both
                // cases the target must not ride an unrelated later episode's slew_started.
                ClearPendingSlewTarget();
            }
        }
    }

    // #1445 — NINA's post-slew settle (TelescopeSettings.SettleTime, default 5 s): Slewing goes false
    // while the mount is still ringing, and the first frame after the goto (an autofocus probe, a
    // centering solve) must not catch it. Every slew consumer gets it, as in NINA's TelescopeVM.
    private async Task PostSlewSettleAsync(CancellationToken token) {
        var seconds = _profileService?.ActiveProfile?.TelescopeSettings.SettleTime ?? 0;
        if (seconds <= 0) {
            return;
        }
        LogPostSlewSettle(seconds);
        await SettleDelay(TimeSpan.FromSeconds(seconds), token).ConfigureAwait(false);
    }

    // Test knob: the settle wait (tests record the requested settle instead of sleeping through it).
    internal Func<TimeSpan, CancellationToken, Task> SettleDelay { get; set; } = Task.Delay;

    [LoggerMessage(Level = Microsoft.Extensions.Logging.LogLevel.Information, Message = "Slew complete; settling the mount for {Seconds} s before the next frame (#1445)")]
    private partial void LogPostSlewSettle(int seconds);

    private void ClearPendingSlewTarget() {
        lock (_gate) {
            SlewWatch.ClearPendingTarget();
        }
    }

    public Task<bool> ParkTelescope(IProgress<ApplicationStatus> progress, MoveAsker asker, CancellationToken token) =>
        RunMountCommandAsync(CommandPolicy, "telescope.park", (asker, MoveKind.Park), c => {
                token.ThrowIfCancellationRequested(); // #2067 — as in FindHome
                c.Park();
            },
            c => ReadAtPark(c) && !ReadSlewing(c), token);

    public Task<bool> UnparkTelescope(IProgress<ApplicationStatus> progress, CancellationToken token) =>
        // !Slewing matters here too: a motorised unpark can clear AtPark the moment the command is
        // accepted while the mount is still moving to its unpark position — returning early would
        // let a back-to-back slew/tracking change land mid-motion.
        RunMountCommandAsync(CommandPolicy, "telescope.unpark", move: null, c => { c.Unpark(); NoteOtherMotionTaken(); },
            c => !ReadAtPark(c) && !ReadSlewing(c), token);

    public Task<bool> FindHome(IProgress<ApplicationStatus> progress, MoveAsker asker, CancellationToken token) =>
        RunMountCommandAsync(CommandPolicy, "telescope.findhome", (asker, MoveKind.Home), c => {
                token.ThrowIfCancellationRequested(); // #2067 — the checks before the send can wait: a stopped asker's Home is not sent
                c.FindHome();
            },
            c => ReadAtHome(c) && !ReadSlewing(c), token);

    public long TrackingWriteCount => Interlocked.Read(ref _trackingWrites);

    // UTC ticks of the last tracking write the driver answered; 0 = none yet.
    private long _trackingWrittenAt;

    public DateTimeOffset? TrackingWrittenAt =>
        Interlocked.Read(ref _trackingWrittenAt) is var ticks and not 0 ? new DateTimeOffset(ticks, TimeSpan.Zero) : null;

    public bool SetTrackingEnabled(bool trackingEnabled) {
        Interlocked.Increment(ref _trackingWrites);
        var client = ConnectedClientOrNull();
        if (client is null) {
            return false;
        }
        NoteMountCommand(w => w.NoteTrackingCommanded(trackingEnabled));
        return TrySetTracking(client, trackingEnabled);
    }

    public bool SetTrackingMode(TrackingMode trackingMode) {
        Interlocked.Increment(ref _trackingWrites);
        if (trackingMode == TrackingMode.Custom) {
            // Custom needs the separate RA/Dec offset-rate surface (SiderealShiftTrackingRate) — not
            // wired headless; SetTracking.Validate already excludes it via TrackingModes.
            return false;
        }
        var client = ConnectedClientOrNull();
        if (client is null) {
            return false;
        }
        // A mode change asserts tracking on most drivers — expected-on with grace. Stopped is a plan's own
        // tracking off (darks, flats): expected off, never a tracking loss.
        NoteMountCommand(w => w.NoteTrackingCommanded(trackingMode != TrackingMode.Stopped));
        return TrySetTrackingMode(client, trackingMode);
    }

    public void StopSlew() {
        var client = ConnectedClientOrNull();
        if (client is null) {
            return;
        }
        // Fire-and-forget on purpose (the flip watchdog must never block or throw into the
        // flip-recovery path), but routed through the shared §57 abort core so an internal
        // abort gets the same lifecycle events as the panic button — tagged reason=watchdog,
        // so a watchdog-killed flip slew no longer reads as a normal slew_complete (the
        // #836 r4 follow-up from PORT_TODO).
        // #2067 — counted and on its way before this returns: the park that follows it is the newer command, so this stop
        // neither drops it nor reaches the mount after it (SendMotion).
        var stops = StopsOf(client);
        lock (_abortReasonsGate) {
            stops.Abort = new OwedAbort(BumpAbortEpoch(MountStopReasons.Watchdog), MountStopReasons.Watchdog, what: null);
        }
        SendDueStops(stops);
    }

    public async Task WaitForSlew(CancellationToken token) {
        var client = ConnectedClientOrNull();
        if (client is null) {
            return;
        }
        // Nothing to send: the module only waits. Still slewing at the bound is a stall (#1808).
        await Command(SlewCommandPolicy).RunAsync(MountRequest(client, "telescope.waitforslew", () => { }, c => !ReadSlewing(c)),
            token).ConfigureAwait(false);
    }

    // #1222 — GetCurrentPosition tries the on-demand equatorial-system read at most once per
    // connection (reset on adopt): a mount whose read never answers must not add the 10 s bound to
    // every centering iteration and rotation frame; the refresh pass keeps retrying the read anyway.
    private bool _positionFrameReadAttempted;

    /// <summary>
    /// Current pointing from the §32.4 cache in the mount's native epoch; the headless-stub
    /// (0, 0, J2000) sentinel when not connected or the position hasn't been read yet.
    /// </summary>
    public Coordinates GetCurrentPosition() {
        ITelescopeDevice? unresolved = null;
        lock (_gate) {
            var live = _lifecycle.Live;
            if (live is not null && !_equatorialSystemKnown && !_positionFrameReadAttempted) {
                _positionFrameReadAttempted = true;
                unresolved = live;
            }
        }
        if (unresolved is not null) {
            // #1222 — the centering loop labels this position with the mount's frame to compute its
            // offset; in the window before the first refresh read the system, the label was a guess
            // (JNOW) and a J2000 mount's first iteration carried the ~0.36° precession error into the
            // offset. Read the system now, once, bounded like the slew/sync paths (#1124). This is a
            // sync API on the sequencer thread; a mount command blocks it the same way.
            var resolved = ResolveEquatorialSystemAsync(unresolved, CancellationToken.None).GetAwaiter().GetResult();
            if (resolved is null) {
                LogPositionFrameGuessed(); // once per connection, by construction
            }
        }
        lock (_gate) {
            var connected = _lifecycle.Live is not null;
            if (connected && _runtime.RightAscensionHours is double ra && _runtime.DeclinationDegrees is double dec) {
                // #2075 — a synced mount can report its Dec axis over the pole (an iOptron HAE29C read
                // 90.9°). Fold it to the same sky point so the centering offset and the meridian-flip
                // fallback target compare like with like and never carry a Dec past ±90°.
                return new Coordinates(Angle.ByHours(ra), Angle.ByDegree(dec), MapEpoch(_equatorialSystemRaw)).FoldedOverPole();
            }
        }
        return new Coordinates(Angle.ByDegree(0), Angle.ByDegree(0), Epoch.J2000);
    }

    [LoggerMessage(Level = Microsoft.Extensions.Logging.LogLevel.Warning, Message = "Telescope position requested while its equatorial system is still unknown (the read did not answer); labelling it JNOW — a J2000 mount's centering offset is off by the precession until the system reads (#1222)")]
    private partial void LogPositionFrameGuessed();

    // ADR 0011 — park/unpark/findhome/goto through the command module. The connected check stays here
    // (not connected = false, nothing sent: the instruction's Validate has already blocked this).
    // #2139 — move: who moves the mount and how, explicit (null only for an unpark, which is not a move Move Admission
    // admits); the owner and position checks run where the table binds the asker (record 0026).
    private async Task<bool> RunMountCommandAsync(DeviceCommandPolicy policy, string op, (MoveAsker Asker, MoveKind Kind)? move, Action<ITelescopeDevice> action, Func<ITelescopeDevice, bool> isDone, CancellationToken ct,
            double? gotoTargetDecDeg = null, long? askedAt = null) {
        // #2067 — a stop since then drops the move. The ladder's own moves are not a plan's.
        var abortEpoch = askedAt ?? (move is { Asker: MoveAsker.Session } ? PlanMoveAskedAt(goTo: false) : AbortEpoch);
        ct.ThrowIfCancellationRequested(); // whoever asked for it does not want it any more: the command module would send it all the same
        bool Binds(MoveRule rule) => move is { } m && MoveAdmission.Binds(m.Asker, m.Kind, rule);
        if (move is { } asked) {
            _ = MoveAdmission.RulesFor(asked.Asker, asked.Kind); // an asker with no row for this move cannot ask for it
        }
        var client = ConnectedClientOrNull();
        if (client is null) {
            return false;
        }
        // #2140 — a Find Home from a parked mount is refused before the module runs (the mount would throw, an op fault);
        // it throws, so a Find Home instruction shows it. A park on a parked mount does nothing and goes ahead.
        if (move is { Kind: MoveKind.Home } && Binds(MoveRule.Parked) && IsParkedNow()) {
            LogMountOpRejectedParked(op);
            throw new SequenceEntityFailedException("The mount is parked: unpark it before Find Home.");
        }
        // #2066 (ARA-2) — Polar Align holds the mount for its whole run: a sequencer, Center or flip GoTo, a Park Scope or
        // Find Home instruction, an end-of-sequence park or a failed flip's safe rest would run beside its next turn
        // (Joey, 2026-11-20 on #2048). Refused before the module runs (never an op fault), and it throws, so a blind
        // SlewScopeToRaDec shows it. A refused park leaves tracking as it is (the run tracks). Checked and counted with
        // the owner in one step, right before the send: a routine that took the mount while this GoTo read the pose or
        // the coordinate system still refuses it, and none can take it while the move goes out. The shutdown ladder's
        // Find Home and park end Polar Align through its takeover first; the safety and fault parks do not come here.
        using var dispatch = !Binds(MoveRule.MotionOwner) ? null : op switch {
            "telescope.slew" => BeginMotionDispatchOrThrow(op, "GoTo"),
            "telescope.park" => BeginMotionDispatchOrThrow(op, "park"),
            "telescope.findhome" => BeginMotionDispatchOrThrow(op, "Find Home"),
            _ => null,
        };
        // #2066 — a raced move's second abort must not stop this one: noted here, settled when its call returns or throws.
        // SendMotion first waits for a second abort already on its way.
        long? motion = op is "telescope.slew" or "telescope.park" or "telescope.findhome" ? NoteMotionDispatched(abortEpoch) : null;
        // #2070 — a park or a model Home from a position that is not trusted is refused before the module
        // runs: inside it the refusal would publish an op fault, and op faults escalate to an abort-and-park.
        if (op is "telescope.park" or "telescope.findhome" && Binds(MoveRule.Pose)) {
            try {
                await ThrowIfPoseUnverifiedForSequenceAsync(client, op, ct,
                    // A refused park (a plan's Park Scope at the end of the night) must not leave the mount tracking
                    // unattended on a model whose limits may be wrong too: tracking stops, as the safety park's does.
                    stopTrackingOnRefusal: op == "telescope.park").ConfigureAwait(false);
            } catch {
                NoteMotionFailed(motion!.Value);
                throw;
            }
        }
        // §42.2 — note the command before dispatch so the tracking watch's grace window is armed by
        // the time any refresh tick can observe the op's effect (the module's Dispatched hook runs
        // after the call: too late). Park/home end with tracking legitimately off; everything else
        // just suppresses without re-expecting.
        NoteMountCommand(op is "telescope.park" or "telescope.findhome"
            ? w => w.NoteParkCommanded()
            : w => w.NoteMotionCommanded());
        // #2066 — the move's checks are done: from here a raced GoTo keeps its second abort back for it (SendMotion,
        // on the call's thread, waits first for one already on its way).
        PendingMotion? noted = null;
        if (motion is long sending) {
            _ = NoteMotionOnTheWire(sending, client);
            noted = PendingMotionOf(sending);
        }
        // #2173 — the move (its call and the wait for its end) is Ara's own: no change it makes reads as a jump,
        // however long a slew, park or Home runs, and the quiet window counts from its end. A GoTo's target Dec stays
        // its own after that too (a re-center after a resume that outlasts the window with no Slewing read).
        var poseMove = BeginPoseMove(gotoTargetDecDeg);
        // A GoTo that arrived leaves its tracking on; a park or a Home that did leaves nothing.
        DeviceCommandStop? LeftStop(bool there) => noted is not null && (!there || op == "telescope.slew") ? LeftMotionStop(noted, there) : null;
        // #2067 — a GoTo that a stop ended never arrives: it fails at once, not after the whole settle bound, and as the stop
        // that it is, so nobody sends the mount off again. No op fault either (below).
        bool GoToStopped() => op == "telescope.slew" && AbortedSince(abortEpoch);
        MountStoppedException Stopped(Exception? inner = null) {
            var byPerson = !AbortedSince(abortEpoch) || MountStopWatch.MadeByPerson(this, abortEpoch);
            return inner is null ? new() { ByPerson = byPerson } : new("The mount was stopped.", inner) { ByPerson = byPerson };
        }
        var arrived = false;
        try {
            var request = MountRequest(client, op, () => {
                if (motion is not long token) {
                    action(client);
                } else if (!SendMotion(token, client, op, () => action(client), tracks: op != "telescope.findhome")) {
                    // No op fault: a fault parks the mount, and the mount was just told to stop.
                    throw AbortedSince(abortEpoch) || !UserLeft(client) ? Stopped()
                        : new SequenceEntityFailedException("The mount was disconnected."); // nobody stopped it
                }
            }, isDone, LeftStop);
            var terminal = request.Terminal!;
            await Command(policy).RunAsync(request with {
                Terminal = () => GoToStopped() ? throw Stopped() : terminal(),
                FaultWhen = _ => !GoToStopped(),
            }, ct).ConfigureAwait(false);
            arrived = true;
            if (op == "telescope.slew") {
                lock (_gate) {
                    _pierSideWatch.NoteMoved(); // a short go-to may have ended between two reads
                }
            }
        } catch (SequenceEntityFailedException ex) when (ex is not MountStoppedException && GoToStopped()) {
            throw Stopped(ex);
        } finally {
            // #2173 review — a move that failed or timed out: a GoTo's target no longer explains a later Dec.
            EndPoseMove(poseMove, arrived);
        }
        return true;
    }

    // One mount command for the module. The settle poll refreshes the §32.4 cache each tick so GetInfo
    // stays current. The module waits one poll interval before the first read: ASCOM does not require
    // Slewing to be asserted before SlewToCoordinatesAsync returns, so an immediate check could read
    // !Slewing + near-target and declare a slew settled before the mount ever moved.
    // leftStop: DeviceCommandRequest.LeftStop. A mount is never waited for, so a command without one says "nothing to stop".
    private DeviceCommandRequest MountRequest(ITelescopeDevice client, string op, Action call, Func<ITelescopeDevice, bool>? isDone,
            Func<bool, DeviceCommandStop?>? leftStop = null) {
        var loggedReadFailure = false; // per command, never a field
        return new DeviceCommandRequest(op, call,
            IsLive: () => _lifecycle.IsLive(client),
            CurrentDevice: () => _lifecycle.DeviceIfCurrent(client),
            Terminal: isDone is null ? null : () => {
                var done = ReadCondition(client, isDone);
                if (done is null && !loggedReadFailure) {
                    // A consistently-throwing condition read (e.g. an unsupported property) would
                    // otherwise time out silently after the full bound — log it once so the timeout is
                    // diagnosable, then keep polling (treat as not-yet-met).
                    LogConditionReadFailed();
                    loggedReadFailure = true;
                }
                return done;
            },
            Polled: RefreshCacheOnce,
            LeftStop: leftStop ?? (_ => null));
    }

    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "Per-poll predicate boundary: a transient/unsupported device read throws; report null ('unknown') so the wait keeps polling (and logs once) rather than faulting. CA1031's log-and-recover boundary applies.")]
    private static bool? ReadCondition(ITelescopeDevice client, Func<ITelescopeDevice, bool> isDone) {
        try {
            return isDone(client);
        } catch (Exception) {
            return null;
        }
    }

    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "Best-effort pre-op aid: a goto needs Tracking, and some mounts (e.g. iOptron) won't park from a stationary/home state — both want Tracking enabled first. A mount that rejects the write may still accept the op (or fail it with its own clear error, which the op path logs); swallowing the write failure keeps the op attempt authoritative. CA1031's log-and-recover boundary applies.")]
    /// <returns>True when this call turned tracking on (it read off and the write went through).</returns>
    private bool TryEnableTracking(ITelescopeDevice client) {
        try {
            if (!client.Tracking) {
                client.Tracking = true;
                return true;
            }
        } catch (Exception ex) {
            LogTrackingWriteIgnored(ex);
        }
        return false;
    }

    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "Prompt tracking write boundary: the blocking ASCOM property write can throw arbitrary driver/HTTP exceptions; the failure is logged and reported as false to the instruction rather than faulting the sequence. CA1031's log-and-recover boundary applies.")]
    private bool TrySetTracking(ITelescopeDevice client, bool enabled) {
        try {
            client.Tracking = enabled;
            Interlocked.Exchange(ref _trackingWrittenAt, DateTimeOffset.UtcNow.UtcTicks);
            RefreshCacheOnce();
            return true;
        } catch (Exception ex) {
            LogTrackingWriteFailed(ex);
            return false;
        }
    }

    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "Prompt tracking write boundary: the blocking ASCOM TrackingRate/Tracking writes can throw arbitrary driver/HTTP exceptions; the failure is logged and reported as false to the instruction rather than faulting the sequence. CA1031's log-and-recover boundary applies.")]
    private bool TrySetTrackingMode(ITelescopeDevice client, TrackingMode trackingMode) {
        try {
            if (trackingMode == TrackingMode.Stopped) {
                client.Tracking = false;
            } else {
                try {
                    client.TrackingRate = MapDriveRate(trackingMode);
                } catch (ASCOM.NotImplementedException) when (trackingMode == TrackingMode.Sidereal) {
                    // A mount with no rate to choose tracks at the sidereal one.
                }
                client.Tracking = true;
            }
            RefreshCacheOnce();
            return true;
        } catch (Exception ex) {
            LogTrackingWriteFailed(ex);
            return false;
        }
    }

    // Extracted (internal) for direct unit testing. Custom is rejected before this map is consulted.
    internal static DriveRate MapDriveRate(TrackingMode trackingMode) => trackingMode switch {
        TrackingMode.Lunar => DriveRate.Lunar,
        TrackingMode.Solar => DriveRate.Solar,
        TrackingMode.King => DriveRate.King,
        _ => DriveRate.Sidereal,
    };

    private ITelescopeDevice? ConnectedClientOrNull() {
        lock (_gate) {
            return _lifecycle.Live;
        }
    }

    private static readonly AsyncLocal<bool> _opFaultsSuppressed = new();

    // True inside RunWithoutOpFaultsAsync; Command(...) reads it per call.
    internal static bool OpFaultsSuppressed => _opFaultsSuppressed.Value;

    /// <summary>Runs <paramref name="op"/> with this call's mount-op faults (§42.4) left unpublished. For a
    /// caller that reports its own failure to the user and must not feed the fault escalation to
    /// abort-and-park (#1536 Polar Align's slews). The flag is set inside this method's own async
    /// context, so no other caller's ops are affected.</summary>
    public static Task<T> RunWithoutOpFaultsAsync<T>(Func<Task<T>> op) {
        ArgumentNullException.ThrowIfNull(op);
        return RunAsync();

        async Task<T> RunAsync() {
            _opFaultsSuppressed.Value = true;
            return await op().ConfigureAwait(false);
        }
    }

    // Guarded per-field reads used by the terminal-condition predicates (each may throw on an
    // unsupported/transient property; the predicate treats a throw as not-yet-done via ReadCondition).
    private static bool ReadSlewing(ITelescopeDevice c) => c.Slewing;
    private static bool ReadAtPark(ITelescopeDevice c) => c.AtPark;
    private static bool ReadAtHome(ITelescopeDevice c) => c.AtHome;

    private static bool PointingNear(ITelescopeDevice c, double targetRaHours, double targetDecDeg) =>
        PointingNear(c.RightAscension, c.Declination, targetRaHours, targetDecDeg);

    // #2075 — the per-axis compare alone fails over the pole: a mount that reports its Dec axis past
    // ±90° (RA r, Dec 90.6°) after a goto to the folded target (r + 12h, 89.4°) is on target, but its
    // RA differs by 180°, the settle never completes and a StallTimeout fault is published. Folding
    // the reading instead would split the sky at the pole (a goto to (r, 89.99°) on a mount that then
    // reads (r, 90.001°) folds to 12h off). So a great-circle separation inside the tolerance also
    // counts as near: the unit vector of (r, 90.6°) is the one of (r + 12h, 89.4°), so it needs no
    // fold, and it is the only sane compare near the pole, where RA is ill-defined.
    internal static bool PointingNear(double raHours, double decDeg, double targetRaHours, double targetDecDeg) {
        var raDiffHours = Math.Abs(raHours - targetRaHours);
        var raDiffDeg = Math.Min(raDiffHours, 24.0 - raDiffHours) * 15.0; // wrap-aware, hours → degrees
        return (raDiffDeg < SlewToleranceDeg && Math.Abs(decDeg - targetDecDeg) < SlewToleranceDeg)
            || GreatCircleSeparationDeg(raHours, decDeg, targetRaHours, targetDecDeg) < SlewToleranceDeg;
    }

    // Angular distance between two (RA hours, Dec degrees) points. A NaN input gives NaN (never near).
    private static double GreatCircleSeparationDeg(double ra1Hours, double dec1Deg, double ra2Hours, double dec2Deg) {
        var d1 = dec1Deg * Math.PI / 180.0;
        var d2 = dec2Deg * Math.PI / 180.0;
        var dRa = (ra1Hours - ra2Hours) * 15.0 * Math.PI / 180.0;
        var cos = Math.Sin(d1) * Math.Sin(d2) + Math.Cos(d1) * Math.Cos(d2) * Math.Cos(dRa);
        return Math.Acos(Math.Clamp(cos, -1.0, 1.0)) * 180.0 / Math.PI;
    }

    // #2075 — RA into [0, 24): the same sky point, so nothing is lost. A non-finite value is returned
    // as is for SlewTargetRefusal to refuse. The last clause catches a tiny negative input that
    // rounds to exactly 24 after the + 24.
    internal static double WrapRaHours(double raHours) {
        if (!double.IsFinite(raHours)) {
            return raHours;
        }
        var r = raHours % 24.0;
        if (r < 0) {
            r += 24.0;
        }
        return r >= 24.0 ? 0.0 : r;
    }

    /// <summary>
    /// #2075 — the range part of the mediator's slew/sync guard: null when the target may go to the
    /// mount, else the plain refusal message. RA is wrapped into [0, 24) first (the same sky point);
    /// a non-finite coordinate or a Dec outside −90..90° is refused.
    /// </summary>
    internal static string? SlewTargetRefusal(double raHours, double decDeg, string op = "telescope.slew") {
        var ra = WrapRaHours(raHours);
        if (!IsCoordinateOutOfRange(ra, decDeg)) {
            return null;
        }
        if (!double.IsFinite(ra) || !double.IsFinite(decDeg)) {
            return string.Create(CultureInfo.InvariantCulture,
                $"{op} refused: the target is not a valid position (RA {raHours}h, Dec {decDeg}°). Nothing was sent to the mount.");
        }
        return string.Create(CultureInfo.InvariantCulture,
            $"{op} refused: the target Dec {decDeg:F2}° is outside -90..90°. Nothing was sent to the mount.");
    }

    /// <summary>
    /// §28 — recalibrate the mount's pointing model to <paramref name="coordinates"/> (no motion). The
    /// centering loop (<see cref="OpenAstroAra.PlateSolving.CenteringSolver"/>) calls this after a solve so
    /// the follow-up slew lands accurately; it degrades to offset compensation when this returns false, so a
    /// mount without sync (returns false on <c>CanSync</c>), a parked/disconnected mount, or a driver fault
    /// is a clean "not synced", never a fault. Coordinates are transformed to the mount's native epoch first
    /// (a J2000 solve result synced raw to a JNOW mount would recalibrate to the wrong place). Unlike a slew,
    /// sync is instantaneous, so there's no settle-poll — a returning <c>SyncToCoordinates</c> is done.
    /// </summary>
    public Task<bool> Sync(Coordinates coordinates) => Sync(coordinates, CancellationToken.None);

    /// <summary>#1222 — <see cref="Sync(Coordinates)"/> with the caller's token: the equatorial-system
    /// read it may need (#1124) waits up to its 10 s bound, and a sequence Stop during a centering
    /// sync used to sit that out. The centering loop passes its token.</summary>
    public async Task<bool> Sync(Coordinates coordinates, CancellationToken token) {
        ArgumentNullException.ThrowIfNull(coordinates);
        bool parked;
        lock (_gate) {
            // Connected check before the transform (which P/Invokes NOVAS): don't run native astrometry
            // for a sync that's going to be reported failed anyway.
            if (_lifecycle.Live is null) {
                return false;
            }
            parked = _runtime.Parked;
        }
        if (parked) {
            // Syncing a parked mount would recalibrate to the park position; ASCOM drivers throw. Pre-empt.
            LogMountOpRejectedParked("telescope.sync");
            return false;
        }
        // #2071 — a sync on a wrong mount clock bakes the error into the pointing model: a clean
        // "not synced", so the centring loop offset-compensates (its re-slew is refused in turn).
        if (MountClockMotionRefusal() is { } clockRefusal) {
            LogMountOpRejectedClock("telescope.sync", clockRefusal);
            return false;
        }
        var client = ConnectedClientOrNull();
        if (client is null) {
            return false;
        }
        // #1124 — as for the slew: read the system now if the first refresh hasn't. Still unknown →
        // a clean "not synced" (the centering loop offset-compensates, and its re-slew is refused in
        // turn) rather than recalibrate the pointing model in a guessed frame.
        var equatorialSystem = await ResolveEquatorialSystemAsync(client, token).ConfigureAwait(false);
        if (equatorialSystem is null) {
            LogMountOpRejectedUnknownSystem("telescope.sync");
            return false;
        }
        var target = TransformBestEffort(coordinates, MapSlewEpoch(equatorialSystem.Value));
        // #2075 — the same range check as the slew core; a refused sync is a clean "not synced".
        var syncRa = WrapRaHours(target.RA);
        var syncDec = target.Dec;
        if (SlewTargetRefusal(syncRa, syncDec, "telescope.sync") is string refusal) {
            LogSlewTargetRefused("telescope.sync", refusal);
            return false;
        }
        // #2066 (ARA-2) — while Polar Align holds the mount, a sync (Center's, after its solve) would shift the RA reading
        // its turn steers by and reverse the motor: a clean "not synced", and Center falls back to its offset. Counted with
        // the owner in one step until the sync returns, so Polar Align cannot take the mount while it goes out.
        using var dispatch = TryBeginMotionDispatch(out var owner);
        if (dispatch is null) {
            LogMountOpRejectedOwned("telescope.sync", owner!);
            return false;
        }
        NotePoseCommand(); // #2070 — the sync moves the reported position; it is no power blip
        var synced = false;
        try {
            // The module bounds the blocking round-trip so a hung driver can't pin the sequencer thread.
            // No terminal condition (a returning SyncToCoordinates is done), no fault, and not the
            // sequencer's token: a sync is never cancelled half-way.
            await Command(CommandPolicy with { PublishFaults = false }).RunAsync(MountRequest(client, "telescope.sync", () => {
                if (!client.CanSync) {
                    // Encoder/absolute mounts don't sync — a clean "not synced", the loop offset-compensates.
                    LogSyncUnsupported();
                    return;
                }
                TryEnableTracking(client); // some mounts require tracking engaged to accept a sync
                client.SyncToCoordinates(syncRa, syncDec);
                RefreshCacheOnce(); // reflect the recalibrated pointing into the §32.4 cache
                synced = true;
            }, isDone: null), CancellationToken.None).ConfigureAwait(false);
        } catch (SequenceEntityFailedException) {
            return false; // the module has logged it; a failed sync is "not synced", never a fault
        }
        return synced;
    }

    // ── §58.4 — the flip slew (#1238) ─────────────────────────────────────────────────────────────
    // What NINA's AscomTelescope.MeridianFlip does: make sure the mount tracks, and when the profile
    // uses side of pier and the driver can set it, command the pier side the target should be on
    // after the flip (the mount's own flip, for drivers that need the hint), then an ordinary goto
    // to the same target — a GEM past the meridian lands on the other side on its own. The goto is
    // the shared slew core (epoch transform, parked/unknown-system guards, bounded settle), so the
    // MeridianFlipExecutor's watchdog, settle, recenter and VerifySideOfPier wrap a real flip. The
    // cache is refreshed before returning so the §58.5 verification reads the POST-flip pier side,
    // not the 2 s-old one.
    public async Task<bool> MeridianFlip(Coordinates targetCoordinates, CancellationToken token) {
        ArgumentNullException.ThrowIfNull(targetCoordinates);
        var abortEpoch = PlanMoveAskedAt(goTo: true); // #2067 — a stop while the pier-side write moves the mount drops the GoTo after it
        var client = ConnectedClientOrNull();
        if (client is null) {
            return false;
        }
        // #2066 (ARA-2) — before the pier-side write, which starts the flip slew on some mounts: while Polar Align holds
        // the mount the flip is refused here, not at its GoTo after the write (which checks again before it is sent).
        // #2139 — each check where Move Admission's table binds the flip (record 0026).
        const MoveAsker flip = MoveAsker.MeridianFlip;
        if (MoveAdmission.Binds(flip, MoveKind.Slew, MoveRule.MotionOwner)) {
            ThrowIfMotionOwned("telescope.flip", "meridian flip");
        }
        // #2075 — refuse an out-of-range flip target BEFORE the pier-side write: some mounts start
        // moving on that write, and the goto's own guard runs only after it.
        if (MoveAdmission.Binds(flip, MoveKind.Slew, MoveRule.Range)
                && SlewTargetRefusal(targetCoordinates.RA, targetCoordinates.Dec, "telescope.flip") is string refusal) {
            LogSlewTargetRefused("telescope.flip", refusal);
            throw new SequenceEntityFailedException(refusal);
        }
        // #2140, #1589 — the position limits (the clearance limit too), before the pier-side write (the flip executor also asks in its flight check).
        await ThrowIfPastALimitAsync(flip, targetCoordinates, "telescope.flip").ConfigureAwait(false);
        // #2071 — before the pier-side hint: some mounts start the flip slew on that write. Waits for a
        // clock push in flight like the goto does, so a time sync landing at the flip does not abort it.
        if (MoveAdmission.Binds(flip, MoveKind.Slew, MoveRule.Clock)
                && await MountClockRefusalAfterPushAsync(token).ConfigureAwait(false) is { } clockRefusal) {
            LogMountOpRejectedClock("telescope.flip", clockRefusal);
            throw new SequenceEntityFailedException(clockRefusal);
        }
        // The wait can span a reconnect: the pose check and the pier-side hint go to the device connected
        // now, never the one read before it (disposed by then).
        client = ConnectedClientOrNull();
        if (client is null) {
            return false;
        }
        // #2070 — before the pier-side write: some mounts start the flip slew on that write alone.
        if (MoveAdmission.Binds(flip, MoveKind.Slew, MoveRule.Pose)) {
            await ThrowIfPoseUnverifiedForSequenceAsync(client, "telescope.flip", token).ConfigureAwait(false);
        }
        if (_profileService?.ActiveProfile?.MeridianFlipSettings.UseSideOfPier == true) {
            await CommandDestinationPierSideAsync(client, targetCoordinates, abortEpoch, token).ConfigureAwait(false);
        }
        var slewed = await GotoAsync(targetCoordinates, flip, token, abortEpoch).ConfigureAwait(false);
        RefreshCacheOnce();
        return slewed;
    }

    // The pier-side hint: only when the driver advertises CanSetPierSide, the current side is
    // known, and it differs from the side the target is expected on at the current LST. A driver
    // that rejects the write (some only accept it from a specific state) just leaves the goto to
    // do the flip, as before. Best-effort by design — it never fails the flip on its own.
    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "Best-effort pier-side hint ahead of the flip goto: any driver/HTTP failure here is logged and the goto still runs (the mount flips on its own past the meridian). CA1031's log-and-recover boundary applies.")]
    private async Task CommandDestinationPierSideAsync(ITelescopeDevice client, Coordinates target, long abortEpoch, CancellationToken token) {
        try {
            if (!client.CanSetPierSide) {
                return;
            }
            var info = GetInfo();
            if (info.SideOfPier == PierSide.pierUnknown || double.IsNaN(info.SiderealTime)) {
                return; // nothing to compare against — the goto alone flips
            }
            var expected = OpenAstroAra.Astrometry.MeridianFlip.ExpectedPierSide(target, Angle.ByHours(info.SiderealTime));
            if (expected == info.SideOfPier) {
                return;
            }
            LogFlipPierSideCommanded(expected);
            var side = expected == PierSide.pierWest ? PointingState.ThroughThePole : PointingState.Normal;
            // Some mounts start the flip slew on the write itself; let it settle before the goto.
            // A mount still moving at the bound gets the goto anyway (the executor's watchdog
            // owns that case), but say so in the log. Never a fault: the hint is best-effort.
            await Command(SlewCommandPolicy with { PublishFaults = false }).RunAsync(
                MountRequest(client, "telescope.pierside", () => {
                    // #2067 — sent as any other move: a stop since the flip began drops it, and one that overtakes it is sent again.
                    if (!SendMotion(NoteMotionDispatched(abortEpoch, mayBeIgnored: true), client, "pier side", () => {
                        token.ThrowIfCancellationRequested(); // it may have waited for a stop to go out first
                        client.SideOfPier = side;
                    })) {
                        throw new MountStoppedException();
                    }
                }, c => AbortedSince(abortEpoch) || !ReadSlewing(c)),
                token).ConfigureAwait(false);
        } catch (OperationCanceledException) when (token.IsCancellationRequested) {
            throw;
        } catch (MountStoppedException) {
            // Not sent. The goto after it is dropped for the same reason, and says who stopped the mount.
        } catch (SequenceEntityFailedException ex) when (ex.InnerException is null) {
            LogFlipPierSideStillMoving(); // stall at the bound, or the mount dropped mid-wait
        } catch (Exception ex) {
            LogFlipPierSideFailed(ex); // the write threw or timed out; the goto does the flip
        }
    }

    [LoggerMessage(Level = Microsoft.Extensions.Logging.LogLevel.Information, Message = "Meridian flip: commanding pier side {PierSide} ahead of the flip goto (§58.4)")]
    private partial void LogFlipPierSideCommanded(PierSide pierSide);

    [LoggerMessage(Level = Microsoft.Extensions.Logging.LogLevel.Warning, Message = "Meridian flip: the pier-side hint was refused; the flip goto runs without it")]
    private partial void LogFlipPierSideFailed(Exception ex);

    [LoggerMessage(Level = Microsoft.Extensions.Logging.LogLevel.Warning, Message = "Meridian flip: the mount was still moving after the pier-side write when the settle bound expired; issuing the flip goto anyway")]
    private partial void LogFlipPierSideStillMoving();

    // The driver's own answer for which side a goto to these coordinates would land on, in the
    // mount's native epoch (best-effort: pierUnknown when the driver cannot say or the frame is
    // not known yet). The §28 centering path and the flip executor's callers may consult it.
    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "Optional-property read boundary: DestinationSideOfPier is unimplemented on many drivers; the read falls back to pierUnknown rather than failing the caller. CA1031's log-and-recover boundary applies.")]
    public PierSide DestinationSideOfPier(Coordinates coordinates) {
        ArgumentNullException.ThrowIfNull(coordinates);
        ITelescopeDevice? client;
        EquatorialCoordinateType system;
        lock (_gate) {
            client = _equatorialSystemKnown ? _lifecycle.Live : null;
            system = _equatorialSystemRaw;
        }
        if (client is null) {
            return PierSide.pierUnknown;
        }
        try {
            var target = TransformBestEffort(coordinates, MapSlewEpoch(system));
            return MapPointingState(client.DestinationSideOfPier(target.RA, target.Dec));
        } catch (Exception) {
            return PierSide.pierUnknown;
        }
    }

    private bool IsParkedNow() {
        lock (_gate) {
            return _runtime.Parked;
        }
    }

    /// <summary>#2140 — the position-limit Refusal for a mediator GoTo or flip (record 0026): the instruction fails carrying
    /// it (inside a <see cref="SequenceEntityFailedException"/>, so the block's error setting decides what is next), and a
    /// notice says why, the same kind as "target is low". Nothing is sent to the mount.</summary>
    private async Task ThrowIfPastALimitAsync(MoveAsker asker, Coordinates target, string op) {
        if (MoveAdmission.LimitRefusal(asker, _profileStore, target, MountAlignmentMode, _logger, UtcNow()) is not { } limit) {
            return;
        }
        LogSlewTargetRefused(op, limit.Message);
        await NotifyLimitRefusedQuietlyAsync(limit).ConfigureAwait(false);
        // Its own type: a run skips a target under the horizon, and pauses for the other limits.
        throw limit.Cause == RefusalCatalog.BelowHorizonLimit
            ? new TargetBelowHorizonException(limit.Message, limit)
            : new SequenceEntityFailedException(limit.Message, limit);
    }

    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "The notice is advisory: a notification store fault must not hide the refusal itself. Logged, never rethrown.")]
    private async Task NotifyLimitRefusedQuietlyAsync(RefusalException limit) {
        if (_notificationResolver?.Invoke() is not { } notifications) {
            return;
        }
        try {
            await notifications.CreateAsync(new NotificationDto(
                Id: Guid.NewGuid(),
                PostedUtc: DateTimeOffset.UtcNow,
                Severity: NotificationSeverity.Warning,
                Category: NotificationCategory.Sequence,
                Title: limit.Cause == RefusalCatalog.BelowHorizonLimit ? "GoTo refused — the target is below the horizon limit"
                    : limit.Cause == RefusalCatalog.AboveClearanceLimit ? "GoTo refused — the target is above the clearance limit"
                    : "GoTo refused — past the counterweight limit",
                // #1589 — the clearance text already says that nothing was sent.
                Message: limit.Message + (limit.Cause == RefusalCatalog.AboveClearanceLimit ? " The" : " Nothing was sent to the mount; the")
                    + " sequence's error setting decides what comes next.",
                Read: false,
                Dismissed: false,
                DismissedUtc: null,
                Payload: null,
                RelatedEntityType: null,
                RelatedEntityId: null), CancellationToken.None).ConfigureAwait(false);
        } catch (Exception ex) {
            LogLimitNoticeFailed(ex);
        }
    }

    [LoggerMessage(Level = Microsoft.Extensions.Logging.LogLevel.Warning, Message = "The notice for a GoTo refused by a position limit could not be posted")]
    private partial void LogLimitNoticeFailed(Exception ex);

    // ── Unconsumed mediator surface — documented no-op stubs ─────────────────────────────────────
    // No registered headless instruction reaches these: MoveAxis/PulseGuide are interactive-GUI /
    // guider-calibration aids; custom tracking rates and the snap port have no headless consumer.
    // Each reports "didn't succeed" like the stub.

    public void MoveAxis(TelescopeAxes axis, double rate) { }
    public void PulseGuide(GuideDirections direction, int duration) { }

    public bool SetCustomTrackingRate(SiderealShiftTrackingRate rate) => false;
    public bool SendToSnapPort(bool start) => false;

    // Connection lifecycle is REST-driven; these mirror the headless stub. The instructions never
    // call them.
    public Task<bool> Connect() => Task.FromResult(false);
    public Task Disconnect() => Task.CompletedTask;
    public Task<IList<string>> Rescan() => Task.FromResult<IList<string>>(new List<string>());

    public void RegisterHandler(object handler) { }
    public void RegisterConsumer(ITelescopeConsumer consumer) { }
    public void RemoveConsumer(ITelescopeConsumer consumer) { }
    public void Broadcast(TelescopeInfo deviceInfo) { }

    public string Action(string actionName, string actionParameters) => string.Empty;
    public string SendCommandString(string command, bool raw = true) => string.Empty;
    public bool SendCommandBool(string command, bool raw = true) => false;
    public void SendCommandBlind(string command, bool raw = true) { }

    public IDevice GetDevice() =>
        throw new NotSupportedException(
            "TelescopeService does not expose a raw ASCOM IDevice; the Sequencer uses GetInfo() and the mount ops, and connection is driven through the REST surface.");

    public Task RaiseMeridianFlipping(BeforeMeridianFlipEventArgs e) => Task.CompletedTask;
    public Task RaiseMeridianFlipped(AfterMeridianFlipEventArgs e) => Task.CompletedTask;

    public event Func<object, EventArgs, Task>? Connected;
    public event Func<object, EventArgs, Task>? Disconnected;
    public event Func<object, BeforeMeridianFlipEventArgs, Task>? MeridianFlipping;
    public event Func<object, AfterMeridianFlipEventArgs, Task>? MeridianFlipped;
    public event Func<object, EventArgs, Task>? Parked;
    public event Func<object, EventArgs, Task>? Homed;
    public event Func<object, EventArgs, Task>? Unparked;
    public event Func<object, MountSlewedEventArgs, Task>? Slewed;

    [LoggerMessage(Level = Microsoft.Extensions.Logging.LogLevel.Warning, Message = "Mount mediator op {Op} rejected: mount is parked")]
    private partial void LogMountOpRejectedParked(string op);

    [LoggerMessage(Level = Microsoft.Extensions.Logging.LogLevel.Warning,
        Message = "Mount mediator op {Op} rejected: the mount's EquatorialSystem could not be read, so the target's epoch is unknown")]
    private partial void LogMountOpRejectedUnknownSystem(string op);

    [LoggerMessage(Level = Microsoft.Extensions.Logging.LogLevel.Warning,
        Message = "Mount mediator op {Op} refused before the mount (#2075): {Reason}")]
    private partial void LogSlewTargetRefused(string op, string reason);

    private static string UnknownSystemMessage(string op) =>
        $"{op} refused: the mount has not reported its coordinate system (EquatorialSystem), so the target cannot be put in its epoch without guessing. Check the mount connection and retry.";

    [LoggerMessage(Level = Microsoft.Extensions.Logging.LogLevel.Information, Message = "Mount sync skipped: the mount reports CanSync=false; the centering loop will offset-compensate instead")]
    private partial void LogSyncUnsupported();

    [LoggerMessage(Level = Microsoft.Extensions.Logging.LogLevel.Warning, Message = "Mount tracking write failed")]
    private partial void LogTrackingWriteFailed(Exception ex);

    [LoggerMessage(Level = Microsoft.Extensions.Logging.LogLevel.Debug, Message = "pre-slew tracking enable ignored (slew attempt remains authoritative)")]
    private partial void LogTrackingWriteIgnored(Exception ex);

    [LoggerMessage(Level = Microsoft.Extensions.Logging.LogLevel.Warning, Message = "Mount StopSlew (AbortSlew) failed")]
    private partial void LogStopSlewFailed(Exception ex);

    [LoggerMessage(Level = Microsoft.Extensions.Logging.LogLevel.Debug, Message = "mount terminal-condition read failed during settle-wait (will keep polling)")]
    private partial void LogConditionReadFailed();

    [LoggerMessage(Level = Microsoft.Extensions.Logging.LogLevel.Warning,
        Message = "epoch transform to {TargetEpoch} unavailable (SOFA/NOVAS native not packaged yet) — slewing with the untransformed target")]
    private partial void LogTransformFallback(Exception ex, Epoch targetEpoch);
}
