#region "copyright"

/*
    Copyright (c) 2026 Open Astro and the OpenAstro Ara contributors

    This file is part of OpenAstro Ara (forked from N.I.N.A.).

    This Source Code Form is subject to the terms of the Mozilla Public
    License, v. 2.0. If a copy of the MPL was not distributed with this
    file, You can obtain one at http://mozilla.org/MPL/2.0/.
*/

#endregion "copyright"

using OpenAstroAra.Astrometry;
using PierSide = OpenAstroAra.Core.Enums.PierSide;

namespace OpenAstroAra.Server.Services;

/// <summary>
/// The narrow seam a routine that drives the mount's motors itself (Polar Align) moves it through: the
/// stop count it obeys, the mount session it started in, the tagged abort, the leased motor move, the pose-trust check and
/// a fresh, timestamped reading, and the single motion owner (<see cref="AcquireMotion"/>).
/// <see cref="ITelescopeService"/> extends it, so the daemon's telescope service is the one implementation; a routine takes
/// the seam and never casts its mount to the service.
/// </summary>
public interface IMountMotionControl {

    /// <summary>Counts every slew abort (Stop Mount, Emergency Stop, the watchdog), and every park and Find Home (#2066). A
    /// routine that drives the motors itself reads it when its run starts, and treats any change it did not raise as a stop
    /// it must obey.</summary>
    long AbortEpoch => 0;

    /// <summary>#2073 — the connected mount's ASCOM <c>AlignmentMode</c>, read once per connection; null when
    /// not connected, not yet read, or the driver would not answer. The counterweight check runs only for a
    /// German equatorial mount, and treats null as one (fail-safe).</summary>
    ASCOM.Common.DeviceInterfaces.AlignmentMode? MountAlignmentMode => null;

    /// <summary>#2173 — the driver says its FindHome is a real home-sensor search (AlpacaBridge's
    /// <c>findhomeissensorsearch</c>), read once per connection; false when not connected, not read yet, or the read
    /// failed. A Home then clears an unverified position by itself, for every reason, so the refusals word it so.</summary>
    bool HomeIsSensorSearch => false;

    /// <summary>Counts every mount session the daemon starts or ends: a connect, a disconnect, a fault trip. A run that
    /// sees it change while it ran leaves the mount's position unverified, unless its own Find Home ended at Home after
    /// that: a reconnected mount may have been moved, re-homed or swapped meanwhile.</summary>
    long SessionEpoch => 0;

    /// <summary>#2067 — how long ago the daemon connected to the mount (the present <see cref="SessionEpoch"/> began); null while
    /// it is not connected. The driver may have connected to the mount earlier, never later: its answer to the connect is waited
    /// for. The daemon does not see a driver that connects to its mount anew without it, for another program. No default body: one
    /// that says nothing would quietly drop the wait of a routine for a young connection.</summary>
    TimeSpan? ConnectedFor { get; }

    /// <summary>#2066 — what raised the first count after <paramref name="abortEpoch"/> other than
    /// <paramref name="except"/>: <c>user_request</c> (Stop Mount), <c>emergency_stop</c>, <c>watchdog</c>, <c>park</c>,
    /// <c>findhome</c>, <c>polar_align</c>. Null when there is none, or it is no longer known.</summary>
    string? AbortReasonSince(long abortEpoch, string? except) => null;

    /// <summary>#1589 — what raised every count after <paramref name="abortEpoch"/>, oldest first; empty when none came.
    /// Null when some of them are no longer kept (the service keeps only the last few), so the caller cannot tell what
    /// they were: a caller that must not miss a park reads null as one.</summary>
    IReadOnlyList<string>? AbortReasonsSince(long abortEpoch) => null;

    /// <summary>The abort, with the caller named in the abort's log line and its <c>slew_aborted</c> event
    /// (<c>user_request</c> for Stop Mount; <c>polar_align</c> for the routine's own stop). The abort reaches the driver even
    /// when <paramref name="ct"/> is already cancelled.</summary>
    Task AbortSlewAsync(string reason, CancellationToken ct);

    /// <summary>#2067 — until the returned scope is disposed, a plan's, a Center's or the flip's GoTo sent from the calling flow is dropped when a stop was
    /// counted after <paramref name="abortEpoch"/>. For a routine that decided to move the mount before that GoTo is asked for: by
    /// itself a GoTo looks for a stop only from its own start on.</summary>
    IDisposable HoldGoTosAfterStopSince(long abortEpoch) => MotionHold.None;

    /// <summary>#2067 — the <see cref="AbortEpoch"/> that a routine of a plan begins with. While the runs are told of a stop
    /// (<see cref="HoldPlanMovesWhileRunsAreTold"/>) it is the count before that stop, so a routine that begins just then ends with it.</summary>
    long PlanAbortEpoch => AbortEpoch;

    /// <summary>#2067 — a person presses Stop Mount, and the runs hear of it only after the stop was counted. Until the returned
    /// scope is disposed, a GoTo, park or Find Home of a plan that begins in between counts as asked for before the stop, so the
    /// stop drops it. A person's own GoTo is not held.</summary>
    IDisposable HoldPlanMovesWhileRunsAreTold() => MotionHold.None;

    /// <summary>Start (rate != 0) or stop (rate 0) constant-rate motion on one mount axis (0 = primary/RA, 1 = secondary/Dec),
    /// on a lease: a non-zero <paramref name="rate"/> with <paramref name="leaseMs"/> stops by itself when no renewal comes
    /// within the lease. Refused (InvalidOperationException, nothing reaches the driver) when a non-zero rate would start
    /// the motor after an abort that came since <paramref name="unlessAbortedSince"/> (an <see cref="AbortEpoch"/>
    /// reading). A stop always reaches the driver, whatever <paramref name="ct"/> says.</summary>
    Task MoveAxisAsync(int axis, double rate, int? leaseMs, long? unlessAbortedSince, CancellationToken ct);

    /// <summary>#2070 — null when the mount's reported position may be trusted for a GoTo, Park or polar alignment;
    /// otherwise why not (a <c>position_unverified_reason</c> token, or <c>not_read_yet</c> before the session's first
    /// position read).</summary>
    Task<string?> PositionUnverifiedReasonAsync(CancellationToken ct) => Task.FromResult<string?>(null);

    /// <summary>The ADR 0022 <c>mount-position-unverified</c> refusal a GoTo would get now, worded for this mount (its
    /// Home capability), or null when the position may be trusted. Run Start answers with it for a plan that moves the
    /// mount, so the run never starts only to have its first go-to refused. No default body: only the implementation
    /// knows whether its mount can find Home, and a guessed answer would send the user the wrong way out.</summary>
    Task<OpenAstroAra.Server.Contracts.Refusals.RefusalException?> PositionUnverifiedRefusalAsync(CancellationToken ct);

    /// <summary>The mount's state read from the driver now, never the daemon's 2 s refresh cache: RA, Dec
    /// (raw, never folded over the pole), Slewing and pier side, stamped with when the read began and the mount session it
    /// came from. Null when not connected or the position read fails; a failed Slewing read is a null
    /// <see cref="MountReading.Slewing"/>, a failed pier-side read <c>pierUnknown</c>.</summary>
    Task<MountReading?> ReadNowAsync(CancellationToken ct) => Task.FromResult<MountReading?>(null);

    /// <summary>#2067 — whether the mount tracks and whether it slews, both asked of the driver now: the daemon's refresh cache
    /// is as old as a whole refresh takes, many seconds on a slow link. Null for one the driver did not answer. No
    /// default body: one that says nothing would quietly put the routine back on the cache.</summary>
    Task<(bool? Tracking, bool? Slewing)> ReadTrackingNowAsync(CancellationToken ct);

    /// <summary>#2067 — whether the mount reports AtHome, asked of the driver now, not of the refresh cache. Null when the driver
    /// did not answer. No default body, for the same reason.</summary>
    Task<bool?> ReadAtHomeNowAsync(CancellationToken ct);

    /// <summary>#2067, #2083 — the rate <see cref="MoveAxisAsync"/> runs <paramref name="axis"/> at for a routine that asks
    /// for <paramref name="requested"/> degrees per second: the fastest rate the mount offers at or below it, sign kept,
    /// never one above it (NINA's rule: a rate is never rounded up). Null when the mount offers no rate at or below it, or
    /// its rates are not known yet. A routine sends the matched rate and times its move by it.</summary>
    double? MatchMoveAxisRate(int axis, double requested) => requested;

    /// <summary>#2066 (ARA-2) — the routine that holds the mount's single motion owner (<see cref="MotionOwners"/>), or
    /// null. While one holds it, a GoTo (the REST one, Center, the sequencer's and every other mediator GoTo), a sync, a
    /// Park and a Home (REST or mediator) are refused. A stop never is: Emergency Stop, Stop Mount, AbortSlew, a pad stop
    /// (MoveAxis rate 0) and tracking off always reach the mount; the safety, fault and shutdown parks end the routine
    /// through its takeover first.</summary>
    string? MotionOwner => null;

    /// <summary>#2066 (ARA-2) — take the motion owner for <paramref name="owner"/> (a <see cref="MotionOwners"/> name)
    /// until the returned hold is disposed. A new hold of the same owner replaces its old one (a new run of the routine),
    /// and disposing the old one then gives nothing back. Throws <see cref="InvalidOperationException"/> while another
    /// owner holds it.</summary>
    IDisposable AcquireMotion(string owner) => MotionHold.None;

    /// <summary>The holder's own move: a GoTo, park or Find Home sent from the calling flow while the returned scope is open
    /// passes the owner check when <paramref name="hold"/> is the live hold (Polar Align's Find Home after Done). Every
    /// other flow is still refused meanwhile, so the hold never lapses.</summary>
    IDisposable ActAsHolder(IDisposable hold) => MotionHold.None;
}

/// <summary>#2066 (ARA-2) — the names a routine takes the motion owner (<see cref="IMountMotionControl.AcquireMotion"/>)
/// with.</summary>
public static class MotionOwners {

    /// <summary>The Polar Align routine: it holds the owner for its whole run, the adjust loop included, lends it to its
    /// own Find Home, and gives it back once its exit has stopped the mount. The same token as its own stop's reason (<see cref="MountStopReasons.PolarAlign"/>).</summary>
    public const string PolarAlign = MountStopReasons.PolarAlign;
}

/// <summary>A hold of the motion owner that gives nothing back: a mount that keeps no owner.</summary>
internal sealed class MotionHold : IDisposable {

    public static readonly MotionHold None = new();

    public void Dispose() {
        // Nothing to give back.
    }
}

/// <summary>One fresh reading of the mount (#2066 ARA-5): RA (hours) and Dec (degrees) as the driver reports them in its
/// own <paramref name="Frame"/> (Dec past ±90° when the Dec axis is over the pole), its Slewing (null when that read
/// failed), its reported pier side, when the read began (<paramref name="ReadAtUtc"/>; a read is never younger than
/// that), and the mount session (<see cref="IMountMotionControl.SessionEpoch"/>) it was read in.</summary>
public sealed record MountReading(double RaHours, double DecDegrees, bool? Slewing, PierSide SideOfPier,
    DateTimeOffset ReadAtUtc, long SessionEpoch, Epoch Frame = Epoch.JNOW) {

    /// <summary>#2067 — the time the driver itself gives for the state this reading comes from (ASCOM DeviceState's
    /// <c>TimeStamp</c>), on the driver's clock: a driver that answers from its last poll of the mount (AlpacaBridge) serves
    /// an old state while the link to the mount stalls, and only this tells. Compare it with other readings' stamps only,
    /// never with the daemon's clock. Null when the driver gives none.</summary>
    public DateTimeOffset? SampledAtUtc { get; init; }

    /// <summary>The mount was sampled at most this long before <see cref="SampledAtUtc"/>: how long the driver took to answer,
    /// since it may stamp its answer at the end of it.</summary>
    public TimeSpan SampledWithin { get; init; }

    /// <summary>The position and Slewing were asked for by themselves, in place of a state that took too long: no
    /// <see cref="SampledAtUtc"/>, from a driver that may have given one before. That stamp was no more than the time of the answer
    /// (<see cref="MountStateReader"/>), so this reading is no older than those were.</summary>
    public bool ValuesAlone { get; init; }
}
