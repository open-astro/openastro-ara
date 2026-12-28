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
using ASCOM.Common.DeviceStateClasses;
using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Diagnostics.CodeAnalysis;
using System.Threading;
using System.Threading.Tasks;
using PierSide = OpenAstroAra.Core.Enums.PierSide;

namespace OpenAstroAra.Server.Services;

/// <summary>The fresh, timestamped reading of <see cref="IMountMotionControl"/>, and its motor rate matching.</summary>
public sealed partial class TelescopeService {

    /// <inheritdoc />
    /// <remarks>Stamped when the read begins (<see cref="PoseClock"/>), so a slow round trip ages the reading by its whole
    /// length. The session is the one the driver client belongs to, read with it under the gate: a reconnect during the
    /// read leaves the old session's number on a reading the old client answered. The frame is the session's equatorial
    /// system once the refresh read it; until then the driver is asked with the position (its answer is not kept: the
    /// refresh owns that state). Pier side is not asked of a mount that does not implement it (<c>pierUnknown</c>).</remarks>
    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "A failed read is 'no fresh reading' (null) by contract; the caller reads again or gives up its own way.")]
    public async Task<MountReading?> ReadNowAsync(CancellationToken ct) {
        ITelescopeDevice? client;
        long session;
        EquatorialCoordinateType? knownSystem;
        bool readPierSide;
        lock (_gate) {
            client = _lifecycle.Live;
            session = SessionEpoch;
            knownSystem = _equatorialSystemKnown ? _equatorialSystemRaw : null;
            readPierSide = !_sideOfPierUnsupported;
        }
        if (client is null) {
            return null;
        }
        var readAt = PoseClock.GetUtcNow();
        try {
            if (await Task.Run(() => ReadOneState(client, readPierSide), ct).ConfigureAwait(false) is { } state) {
                var frame = knownSystem ?? await Task.Run(() => ReadEquatorialSystem(client), ct).ConfigureAwait(false) ?? EquatorialCoordinateType.Other;
                return state with { ReadAtUtc = readAt, SessionEpoch = session, Frame = MapEpoch(frame) };
            }
            // #2067 — all at once: one after the other they take four times as long on a slow link, longer than Polar Align
            // gives a reading.
            var raRead = Task.Run(() => client.RightAscension, ct);
            var decRead = Task.Run(() => client.Declination, ct);
            var slewingRead = Task.Run(() => ReadOrNull(() => client.Slewing), ct);
            var sideRead = Task.Run(() => readPierSide ? ReadSideOfPier(client).SideOfPier : PierSide.pierUnknown, ct);
            var systemRead = Task.Run(() => knownSystem ?? ReadEquatorialSystem(client) ?? EquatorialCoordinateType.Other, ct);
            await Task.WhenAll(raRead, decRead, slewingRead, sideRead, systemRead).ConfigureAwait(false);
            var (ra, dec) = (await raRead.ConfigureAwait(false), await decRead.ConfigureAwait(false));
            if (!double.IsFinite(ra) || !double.IsFinite(dec)) {
                return null;
            }
            return new MountReading(ra, dec, await slewingRead.ConfigureAwait(false), await sideRead.ConfigureAwait(false), readAt, session,
                MapEpoch(await systemRead.ConfigureAwait(false)));
        } catch (OperationCanceledException) {
            throw;
        } catch (Exception) {
            return null;
        }
    }

    /// <inheritdoc />
    public async Task<(bool? Tracking, bool? Slewing)> ReadTrackingNowAsync(CancellationToken ct) {
        if (ConnectedClientOrNull() is not { } client) {
            return (null, null);
        }
        var tracking = Task.Run(() => ReadOrNull(() => client.Tracking), ct);
        var slewing = Task.Run(() => ReadOrNull(() => client.Slewing), ct);
        return (await tracking.ConfigureAwait(false), await slewing.ConfigureAwait(false));
    }

    /// <inheritdoc />
    public async Task<bool?> ReadAtHomeNowAsync(CancellationToken ct) =>
        ConnectedClientOrNull() is { } client ? await Task.Run(() => ReadOrNull(() => client.AtHome), ct).ConfigureAwait(false) : null;

    /// <summary>#2067 — the driver's state in one answer with its own time stamp (ASCOM DeviceState): position, Slewing, pier
    /// side and stamp belong together, and the stamp tells an old state from a new one. One with no stamp, or one that makes
    /// no sense, is a reading of which nobody knows when the mount was sampled. Null when the driver has no state, or
    /// refuses it, or gives no position in it: each property is then read by itself. A call that got no answer throws: the
    /// reading failed. A Slewing the driver leaves out is one it could not tell (null).</summary>
    internal static MountReading? ReadOneState(ITelescopeDevice client, bool readPierSide) {
        var asked = Stopwatch.GetTimestamp();
        TelescopeState? state;
        bool valuesAlone;
        try {
            state = client.ReadState(out valuesAlone);
        } catch (Exception ex) when (!AlpacaTelescopeDevice.IsNoAnswer(ex)) {
            return null;
        }
        if (state is not { RightAscension: double ra, Declination: double dec } || !double.IsFinite(ra) || !double.IsFinite(dec)) {
            return null;
        }
        var within = Stopwatch.GetElapsedTime(asked);
        var side = !readPierSide ? PierSide.pierUnknown : state.SideOfPier is { } p ? MapPointingState(p) : ReadSideOfPier(client).SideOfPier;
        return new MountReading(ra, dec, state.Slewing, side, ReadAtUtc: default, SessionEpoch: 0) {
            SampledAtUtc = state.TimeStamp is { } stamp && stamp > DateTime.UnixEpoch ? new DateTimeOffset(AlpacaTelescopeDevice.AsUtc(stamp)) : null,
            SampledWithin = within,
            ValuesAlone = valuesAlone,
        };
    }

    /// <inheritdoc />
    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "A failed read is 'not known' (null) by contract: no dome closes on it.")]
    public async Task<bool?> ReadParkedNowAsync(CancellationToken ct) {
        ITelescopeDevice? client;
        lock (_gate) {
            client = _lifecycle.Live;
        }
        if (client is null) {
            return null;
        }
        try {
            return await Task.Run(() => ReadAtPark(client) && !ReadSlewing(client), ct).ConfigureAwait(false);
        } catch (OperationCanceledException) when (ct.IsCancellationRequested) {
            throw;
        } catch (Exception) {
            return null;
        }
    }

    /// <inheritdoc />
    public double? MatchMoveAxisRate(int axis, double requested) {
        IReadOnlyList<(double Min, double Max)>? bands;
        lock (_gate) {
            bands = BandsForAxis(_axisBands, axis, out _);
        }
        return MatchMoveAxisRateAtOrBelow(requested, bands);
    }

    /// <summary>#2067, #2083 — the fastest rate within <paramref name="bands"/> at or below |<paramref name="requested"/>|,
    /// sign kept: a rate inside a band is kept, one between two bands takes the top of the band below, and one under every
    /// band has none (null). Never rounds up, unlike the pad's <see cref="SnapMoveAxisRate"/> (which raises a slow press
    /// to the nearest band): a routine's turn is timed on the rate it sends. 0 (and NaN) is a stop: 0. Null when no
    /// bands are known. Internal static so the rule is unit-testable.</summary>
    internal static double? MatchMoveAxisRateAtOrBelow(double requested, IReadOnlyList<(double Min, double Max)>? bands) {
        if (requested == 0 || double.IsNaN(requested)) {
            return 0;
        }
        if (bands is not { Count: > 0 }) {
            return null;
        }
        var magnitude = Math.Abs(requested);
        double? best = null;
        foreach (var (min, max) in bands) {
            if (min <= magnitude && max > 0) {
                var candidate = Math.Min(max, magnitude);
                if (best is not double b || candidate > b) {
                    best = candidate;
                }
            }
        }
        return best is double r && r > 0 ? Math.CopySign(r, requested) : null;
    }

    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "Per-field read boundary: a failed Slewing, Tracking or AtHome read is 'unknown' (null), never a failed reading.")]
    private static bool? ReadOrNull(Func<bool> read) {
        try {
            return read();
        } catch (Exception) {
            return null;
        }
    }
}
