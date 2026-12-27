#region "copyright"

/*
    Copyright (c) 2026 Open Astro and the OpenAstro Ara contributors

    This file is part of OpenAstro Ara (forked from N.I.N.A.).

    This Source Code Form is subject to the terms of the Mozilla Public
    License, v. 2.0. If a copy of the MPL was not distributed with this
    file, You can obtain one at http://mozilla.org/MPL/2.0/.
*/

#endregion "copyright"

using OpenAstroAra.Core.Enums;
using OpenAstroAra.Equipment.Interfaces.Mediator;
using OpenAstroAra.Server.Services;
using System;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Test.PolarAlign {

    /// <summary>
    /// The <see cref="IMountMotionControl"/> seam over a bare mediator mock, for the Polar Align tests whose mount
    /// models its motors on the mediator (<c>MoveAxis</c>, <c>GetCurrentPosition</c>) rather than the telescope service.
    /// Its reading is the mediator's position, stamped now on <paramref name="clock"/> (the clock the routine ages a
    /// reading on), in mount session 0; it keeps no stop count. The daemon never takes this path: Polar Align gets the
    /// telescope service itself.
    /// </summary>
    internal sealed class MediatorMotionControl(ITelescopeMediator mount, TimeProvider clock) : IMountMotionControl {

        /// <summary>The seam a test's mount offers: its own (the fake GEM mount, a mock set up as the telescope service),
        /// else this one over its mediator.</summary>
        public static IMountMotionControl For(ITelescopeMediator mount, TimeProvider? clock = null) =>
            mount as IMountMotionControl ?? new MediatorMotionControl(mount, clock ?? TimeProvider.System);

        public Task AbortSlewAsync(string reason, CancellationToken ct) => Task.Run(mount.StopSlew, CancellationToken.None);

        public Task MoveAxisAsync(int axis, double rate, int? leaseMs, long? unlessAbortedSince, CancellationToken ct) =>
            Task.Run(() => mount.MoveAxis((TelescopeAxes)axis, rate), CancellationToken.None);

        /// <summary>Never a refusal: this seam reports no unverified position (the default
        /// <see cref="IMountMotionControl.PositionUnverifiedReasonAsync"/>).</summary>
        public Task<OpenAstroAra.Server.Contracts.Refusals.RefusalException?> PositionUnverifiedRefusalAsync(CancellationToken ct) =>
            Task.FromResult<OpenAstroAra.Server.Contracts.Refusals.RefusalException?>(null);

        /// <summary>A mediator has no reading but its cached one: the caller keeps to that.</summary>
        public Task<(bool? Tracking, bool? Slewing)> ReadTrackingNowAsync(CancellationToken ct) =>
            Task.FromResult<(bool?, bool?)>((null, null));

        /// <summary>A mediator does not say when it connected.</summary>
        public TimeSpan? ConnectedFor => null;

        public Task<bool?> ReadAtHomeNowAsync(CancellationToken ct) => Task.FromResult(mount.GetInfo()?.AtHome);

        public Task<MountReading?> ReadNowAsync(CancellationToken ct) {
            var pos = mount.GetCurrentPosition();
            if (pos is null) {
                return Task.FromResult<MountReading?>(null);
            }
            var info = mount.GetInfo();
            return Task.FromResult<MountReading?>(new MountReading(pos.RA, pos.Dec, info?.Slewing, info?.SideOfPier ?? PierSide.pierUnknown,
                clock.GetUtcNow(), SessionEpoch: 0, pos.Epoch));
        }
    }
}
