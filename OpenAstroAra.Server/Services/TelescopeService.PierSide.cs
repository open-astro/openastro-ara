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
using OpenAstroAra.Core.Enums;
using OpenAstroAra.Server.Contracts;
using System;

namespace OpenAstroAra.Server.Services;

// #1134, #2355 — the side the mount is on, against the side its driver names, also over a restart of the daemon.
public sealed partial class TelescopeService {

    private readonly PierSideWatch _pierSideWatch = new(); // under _gate; kept across a reconnect of the same mount
    private readonly object _pierSidePersistLock = new(); // orders the writes; never taken while _gate is held

    /// <summary>#2355 — keeps what the watch saw across daemon restarts. Null: in memory only.</summary>
    public IPierSideStore? PierSideStore {
        get;
        init {
            field = value;
            _pierSideWatch = new(value?.Read());
        }
    }

    // Caller holds _gate. #1134 — the driver's pier side, or the side the mount was last seen on when the driver's
    // word changed with the hour angle alone.
    private PierSide PierSideNowLocked(PierSide reported, TelescopeStateDto runtime) {
        var device = _lifecycle.Device?.UniqueId;
        double? hourAngle = runtime.RightAscensionHours is double ra
                && _profileService?.ActiveProfile?.AstrometrySettings?.Longitude is double longitude && double.IsFinite(longitude)
            ? Math.IEEERemainder(SiteAstrometry.LocalSiderealTimeDeg(UtcNow(), longitude) / 15.0 - ra, 24.0)
            : null;
        var here = device is not null && hourAngle is double angle && runtime.DeclinationDegrees is double dec && double.IsFinite(dec) && double.IsFinite(angle)
            ? new PierSideSeen(device, reported, reported, runtime.RightAscensionHours!.Value, angle, dec, UtcNow())
            : null;
        return _pierSideWatch.Observe(device, reported, here, runtime.State == "slewing");
    }

    // After each read of the mount, off the gate: a file write when something changed.
    private void KeepPierSide() {
        if (PierSideStore is null) {
            return;
        }
        lock (_pierSidePersistLock) {
            PierSideSeen? seen;
            lock (_gate) {
                seen = _pierSideWatch.Seen;
            }
            if (PierSideWatch.IsOutOfDate(PierSideStore.Read(), seen)) {
                PierSideStore.Store(seen);
            }
        }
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
}