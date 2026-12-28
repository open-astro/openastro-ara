#region "copyright"

/*
    Copyright (c) 2026 Open Astro and the OpenAstro Ara contributors

    This file is part of OpenAstro Ara (forked from N.I.N.A.).

    This Source Code Form is subject to the terms of the Mozilla Public
    License, v. 2.0. If a copy of the MPL was not distributed with this
    file, You can obtain one at http://mozilla.org/MPL/2.0/.
*/

#endregion "copyright"

using NUnit.Framework;
using OpenAstroAra.Astrometry;
using OpenAstroAra.Core.Model;
using OpenAstroAra.Equipment.Interfaces.Mediator;
using OpenAstroAra.Server.Contracts;
using OpenAstroAra.Server.Services;
using OpenAstroAra.Test.PolarAlign;
using System;
using System.Collections.Concurrent;
using System.Linq;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Test {

    /// <summary>
    /// What a mount is owed is kept until the mount took it or it is not wanted any more: over a removal that is refused, over
    /// the user's disconnect, and over a reading that only seems to say that the mount stands still. No move goes out for
    /// somebody who does not want it any more, and none ahead of a stop that is still on its way.
    /// </summary>
    public partial class TelescopeOwedStopTest {

        private static EquipmentConnectionState? StateOf(TelescopeService svc) => svc.GetAsync(CancellationToken.None).Result?.State;

        private static Task ConnectedAgainAsync(TelescopeService svc) =>
            WaitForAsync(() => StateOf(svc) == EquipmentConnectionState.Connected, "never back");

        private static void LoseEveryStop(FakeTelescopeDevice device) {
            device.OnAbort = () => throw new TimeoutException("no answer");
            device.OnMoveAxis = (_, rate) => {
                if (rate == 0) {
                    throw new TimeoutException("no answer");
                }
            };
        }

        /// <summary><paramref name="seconds"/> pass, and Ara reads the mount every two of them.</summary>
        private static async Task WatchForAsync(FakeTelescopeDevice device, ManualMountClock clock, int seconds) {
            for (var passed = 0; passed < seconds; passed += 2) {
                clock.Advance(TimeSpan.FromSeconds(2));
                var reads = device.Reads;
                await WaitForAsync(() => device.Reads >= reads + 5, "the mount is not read any more"); // two whole refreshes
            }
        }

        // ── the motors ───────────────────────────────────────────────────────────────────────

        // A bridge also reports a lost answer of the mount as a driver error. The start and the arrow's release both end so: the
        // motor may run, and is stopped once the link is good again.
        [Test]
        public async Task A_start_and_its_release_that_both_fail_with_a_driver_error_leave_the_axis_its_stop() {
            using var device = new FakeTelescopeDevice();
            var (svc, clock) = await ConnectedAsync(device);
            using var _ = svc;
            device.OnMoveAxis = (_, _) => throw new ASCOM.DriverException("Timed out waiting for the mount's reply");
            await Assert.ThatAsync(() => AskAsync(svc, 0), Throws.InstanceOf<ASCOM.DriverException>());
            await Assert.ThatAsync(() => LetGoAsync(svc, 0), Throws.InstanceOf<ASCOM.DriverException>());
            device.OnMoveAxis = null;
            var stops = device.MoveAxisStops;

            for (var i = 0; i < 10; i++) {
                clock.Advance(TimeSpan.FromSeconds(2));
                svc.CheckLeases();
            }

            Assert.That(device.MoveAxisStops, Is.EqualTo(stops + 1));
        }

        // Two apps hold the same arrow at different speeds, and somebody stops the mount: neither starts the motor again.
        [Test]
        public async Task After_a_stop_a_second_app_at_another_speed_does_not_start_the_motor_again() {
            using var device = new FakeTelescopeDevice();
            var (svc, clock) = await ConnectedAsync(device);
            using var _ = svc;
            await AskAsync(svc, 0, 1.0);
            await AskAsync(svc, 0, 2.0);
            await svc.AbortSlewAsync(CancellationToken.None);
            var starts = device.MoveAxisStarts;

            for (var i = 0; i < 5; i++) {
                clock.Advance(Renewal);
                await Assert.ThatAsync(() => AskAsync(svc, 0, 1.0), Throws.InvalidOperationException);
                await Assert.ThatAsync(() => AskAsync(svc, 0, 2.0), Throws.InvalidOperationException);
            }
            Assert.That(device.MoveAxisStarts, Is.EqualTo(starts));

            await LetGoAsync(svc, 0);
            await AskAsync(svc, 0, 2.0);
            Assert.That(device.MoveAxisStarts, Is.EqualTo(starts + 1), "a new press moves");
        }
    }
}
