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

        // ── a move nobody wants any more, and one that would overtake a stop ─────────────────

        private static Task<bool> PlanMoveAsync(TelescopeService svc, string move, CancellationToken ct) => move switch {
            "park" => svc.ParkTelescope(new Progress<ApplicationStatus>(), MoveAsker.Session, ct),
            "home" => svc.FindHome(new Progress<ApplicationStatus>(), MoveAsker.Session, ct),
            _ => svc.SlewToCoordinatesAsync(new Coordinates(Angle.ByHours(6.0), Angle.ByDegree(40.0), Epoch.JNOW), MoveAsker.Session, ct),
        };

        // A plan is canceled while its GoTo, park or Find Home waits for a motor's stop: it does not go out behind that, and the
        // tracking that Ara turned on for it goes off again.
        [Test]
        public async Task A_plans_move_that_is_canceled_while_it_waits_for_a_motors_stop_is_not_sent([Values("goto", "park", "home")] string move) {
            using var device = new FakeTelescopeDevice { TrackingOn = false };
            var (svc, clock) = await ConnectedAsync(device);
            using var _ = svc;
            var (checking, answer, _) = await HangTheFirstOfTwoLeaseStopsAsync(svc, device, clock);
            using var __ = answer;
            var canceled = new CancellationTokenSource();

            var plan = PlanMoveAsync(svc, move, canceled.Token);
            await Task.Delay(300); // the move's own checks; it waits for the stop by then
            await canceled.CancelAsync();
            await Assert.ThatAsync(() => plan.WaitAsync(Limit), Throws.InstanceOf<OperationCanceledException>());
            canceled.Dispose();
            answer.Set();
            await checking.WaitAsync(Limit);
            await Task.Delay(300);

            Assert.That(device.Parks + device.Homes + device.Slews, Is.Zero);
            Assert.That(device.TrackingOn, Is.False);
        }

        // The AbortSlew of a Stop Mount hangs on the link, and the user presses Resume, GoTo, Park or Find Home meanwhile: the
        // stop reaches the mount first, and no second one follows, also when the mount never took it.
        [Test]
        public async Task A_move_asked_for_after_a_stop_waits_for_the_AbortSlew_on_its_way(
                [Values("goto", "park", "home", "plan's goto")] string move, [Values] bool taken) {
            using var device = new FakeTelescopeDevice();
            var (svc, clock) = await ConnectedAsync(device);
            using var _ = svc;
            var order = Record(device);
            using var answer = new ManualResetEventSlim();
            device.OnAbort = () => {
                answer.Wait(Limit);
                order.Enqueue("abort");
                if (!taken) {
                    throw new TimeoutException("no answer");
                }
            };
            var stop = svc.AbortSlewAsync(CancellationToken.None);
            await WaitForAsync(() => device.Aborts == 1, "no stop");

            var plan = await AskForAsync(svc, move);
            await Task.Delay(300);
            answer.Set();
            if (taken) {
                await stop.WaitAsync(Limit);
            } else {
                await Assert.ThatAsync(() => stop.WaitAsync(Limit), Throws.InstanceOf<TimeoutException>());
            }
            await WaitForAsync(() => device.Parks + device.Homes + device.Slews == 1, "the move never went out");
            await WaitForAsync(() => svc.OwedAbortDue is null, "the newer move stands in for the lost stop");
            for (var i = 0; i < 5; i++) {
                clock.Advance(TimeSpan.FromSeconds(2));
                svc.CheckLeases();
            }

            Assert.That(string.Join(" ", order), Is.EqualTo("abort " + move.Split(' ')[^1]));
            await svc.DisconnectAsync(null, CancellationToken.None); // ends the plan's wait for the mount to arrive
            if (plan is not null) {
                await Assert.ThatAsync(() => plan.WaitAsync(Limit), Throws.InstanceOf<SequenceEntityFailedException>());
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
