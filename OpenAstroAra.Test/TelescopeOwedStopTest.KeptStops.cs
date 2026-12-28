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

        /// <summary>The user connects the mount, and it does not answer.</summary>
        private static async Task FailToConnectAsync(TelescopeService svc, FakeTelescopeDevice device) {
            device.Trace = call => { if (call == "connect") { throw new TimeoutException("no answer"); } };
            await ConnectAsync(svc);
            await WaitForAsync(() => StateOf(svc) == EquipmentConnectionState.Error, "the connect never failed");
            device.Trace = null;
        }

        // ── a removal that is refused, and a disconnect ──────────────────────────────────────

        // The app offers Remove on a card that is out of date. The refusal changes nothing at all: a held arrow goes on and its
        // lease still runs out, and what the mount is owed still goes out.
        [TestCase("a held arrow")]
        [TestCase("a stop owed to a mount that connects again")]
        [TestCase("a lost Stop Mount")]
        public async Task A_refused_removal_leaves_the_lease_and_the_owed_stops_alone(string what) {
            using var device = new FakeTelescopeDevice();
            var (svc, clock) = await ConnectedAsync(device);
            using var _ = svc;
            using var back = new ManualResetEventSlim();
            switch (what) {
                case "a held arrow":
                    await AskAsync(svc, 0);
                    break;
                case "a lost Stop Mount":
                    await LoseAStopWhileItMovesAsync(svc, device, "goto", "abort");
                    break;
                default:
                    await AskAsync(svc, 0);
                    device.Answers = false;
                    await WaitForAsync(() => StateOf(svc) == EquipmentConnectionState.Error, "the mount never dropped off");
                    device.Answers = true;
                    device.Trace = call => { if (call == "connect") { back.Wait(Limit); } };
                    await ConnectAsync(svc);
                    break;
            }

            await Assert.ThatAsync(() => svc.ForgetAsync(CancellationToken.None), Throws.InvalidOperationException);
            back.Set();
            await ConnectedAgainAsync(svc);
            device.OnAbort = null;
            var aborts = device.Aborts;
            if (what == "a held arrow") {
                await Assert.ThatAsync(() => AskAsync(svc, 0), Throws.Nothing);
            }
            clock.Advance(TimeSpan.FromSeconds(2));
            svc.CheckLeases();

            Assert.That((device.MoveAxisStops, device.Aborts - aborts), Is.EqualTo(what == "a lost Stop Mount" ? (0, 1) : (1, 0)));
        }

        // The link is bad: the motor's stop is lost, and so is the AbortSlew of the disconnect that the user tries next. The
        // motor may run on: its stop goes to the driver for a while, or to the mount once it is connected again.
        [Test]
        public async Task A_motors_stop_that_was_never_taken_outlives_the_users_disconnect(
                [Values("the release", "the lease", "Stop Mount")] string lost, [Values] bool linkIsBackAtOnce) {
            using var device = new FakeTelescopeDevice();
            var (svc, clock) = await ConnectedAsync(device);
            using var _ = svc;
            await AskAsync(svc, 0);
            LoseEveryStop(device);
            switch (lost) {
                case "the release":
                    await Assert.ThatAsync(() => LetGoAsync(svc, 0), Throws.InstanceOf<TimeoutException>());
                    break;
                case "Stop Mount":
                    await Assert.ThatAsync(() => svc.AbortSlewAsync(CancellationToken.None), Throws.InstanceOf<TimeoutException>());
                    break;
                default:
                    clock.Advance(TimeSpan.FromSeconds(1.1));
                    svc.CheckLeases();
                    break;
            }

            await svc.DisconnectAsync(null, CancellationToken.None);
            await WaitForAsync(() => device.Disposed, "the disconnect never ended");
            if (!linkIsBackAtOnce) {
                clock.Advance(TimeSpan.FromSeconds(60)); // somebody else may have the mount by now
            }
            (device.OnMoveAxis, device.OnAbort) = (null, null);
            var (stops, aborts) = (device.MoveAxisStops, device.Aborts);
            clock.Advance(TimeSpan.FromSeconds(2));
            svc.CheckLeases();
            Assert.That(device.MoveAxisStops, Is.EqualTo(linkIsBackAtOnce ? stops + 1 : stops));

            await ConnectAsync(svc);
            await ConnectedAgainAsync(svc);
            svc.CheckLeases();
            clock.Advance(TimeSpan.FromSeconds(60));
            svc.CheckLeases();
            Assert.That((device.MoveAxisStops, device.Aborts), Is.EqualTo((stops + 1, aborts)), "it gets its stop, once");
        }

        // A Stop Mount in the middle of a GoTo, lost like the disconnect's own AbortSlew: it goes out once the mount is back.
        // A GoTo that the user sends then takes its place, and is not stopped by it.
        [Test]
        public async Task A_lost_Stop_Mount_outlives_the_users_disconnect_and_stops_no_later_GoTo([Values] bool newGoTo, [Values] bool aConnectFails) {
            using var device = new FakeTelescopeDevice();
            var (svc, clock) = await ConnectedAsync(device);
            using var _ = svc;
            await LoseAStopWhileItMovesAsync(svc, device, "goto", "abort");
            await svc.DisconnectAsync(null, CancellationToken.None);
            await WaitForAsync(() => device.Disposed, "the disconnect never ended");
            clock.Advance(TimeSpan.FromSeconds(60));
            if (aConnectFails) {
                await FailToConnectAsync(svc, device);
            }
            var order = Record(device);

            await ConnectAsync(svc);
            await ConnectedAgainAsync(svc);
            if (newGoTo) {
                await WaitForAsync(() => svc.PositionUnverifiedReasonAsync(CancellationToken.None).Result is null, "the position is never trusted");
                await svc.SlewAsync(new SlewRequestDto(7.0, 40.0), null, CancellationToken.None);
                await WaitForAsync(() => device.Slews == 2, "no GoTo");
            }
            for (var i = 0; i < 10; i++) {
                svc.CheckLeases();
                clock.Advance(TimeSpan.FromSeconds(2));
            }

            Assert.That(string.Join(" ", order), Is.EqualTo(newGoTo ? "goto" : "abort"), "a newer GoTo stands in for it");
        }

        // Not for good: minutes after the user let go of the mount, whatever moves it then is somebody's newer move. A connect that
        // fails meanwhile takes nothing back.
        [Test]
        public async Task A_stop_owed_to_a_mount_the_user_let_go_of_long_ago_is_not_sent([Values] bool motor, [Values] bool removed, [Values] bool aConnectFails) {
            using var device = new FakeTelescopeDevice();
            var (svc, clock) = await ConnectedAsync(device);
            using var _ = svc;
            if (motor) {
                await AskAsync(svc, 0);
                LoseEveryStop(device);
                await Assert.ThatAsync(() => LetGoAsync(svc, 0), Throws.InstanceOf<TimeoutException>());
            } else {
                await LoseAStopWhileItMovesAsync(svc, device, "goto", "abort");
            }
            await svc.DisconnectAsync(null, CancellationToken.None);
            await WaitForAsync(() => device.Disposed, "the disconnect never ended");
            clock.Advance(TimeSpan.FromMinutes(3));
            if (aConnectFails) {
                await FailToConnectAsync(svc, device);
            }
            await svc.DisconnectAsync(null, CancellationToken.None); // once more: nothing new
            if (removed) {
                Assert.That(await svc.ForgetAsync(CancellationToken.None), Is.True);
            }
            clock.Advance(TimeSpan.FromMinutes(3));
            var order = Record(device);

            await ConnectAsync(svc);
            await ConnectedAgainAsync(svc);
            for (var i = 0; i < 10; i++) {
                svc.CheckLeases();
                clock.Advance(TimeSpan.FromSeconds(2));
            }

            Assert.That(order, Is.Empty);
        }

        // The disconnect's own AbortSlew hangs on the link while the user connects again and sends a GoTo.
        [Test]
        public async Task A_GoTo_after_a_new_connect_waits_for_the_AbortSlew_of_the_disconnect_before_it() {
            using var device = new FakeTelescopeDevice();
            var (svc, _) = await ConnectedAsync(device);
            using var __ = svc;
            using var answer = new ManualResetEventSlim();
            device.OnAbort = () => answer.Wait(Limit);
            await svc.DisconnectAsync(null, CancellationToken.None);
            await WaitForAsync(() => device.Aborts == 1, "the mount is stopped before it is let go");

            await ConnectAsync(svc);
            await ConnectedAgainAsync(svc);
            await WaitForAsync(() => svc.PositionUnverifiedReasonAsync(CancellationToken.None).Result is null, "the position is never trusted");
            await svc.SlewAsync(new SlewRequestDto(7.0, 40.0), null, CancellationToken.None);
            await Task.Delay(300);
            var early = device.Slews;
            answer.Set();
            await WaitForAsync(() => device.Slews == 1, "no GoTo");

            Assert.That(early, Is.Zero, "the stop on its way would end it");
        }

        // ── a lost Stop Mount, and a mount that only seems to stand ──────────────────────────

        // "Does not slew" is no proof by itself: a driver may say so before a slew starts, in the pause between the two parts of a
        // Find Home, for as long as it answers with the position it connected with, or always.
        [Test]
        public async Task A_lost_stop_stays_owed_to_a_mount_that_only_seems_to_stand(
                [Values("the slew has not begun", "a pause of Find Home", "it moves and does not say so", "it connected just now")] string seems) {
            using var device = new FakeTelescopeDevice();
            var (svc, clock) = await ConnectedAsync(device);
            using var _ = svc;
            if (seems != "it connected just now") {
                clock.Advance(TimeSpan.FromMinutes(1));
            }
            if (seems == "the slew has not begun") {
                await SendAsync(svc, device, "goto");
                device.OnAbort = () => throw new TimeoutException("no answer");
                await Assert.ThatAsync(() => svc.AbortSlewAsync(CancellationToken.None), Throws.InstanceOf<TimeoutException>());
            } else {
                await LoseAStopWhileItMovesAsync(svc, device, seems == "a pause of Find Home" ? "home" : "goto", "abort");
            }

            device.IsSlewing = false;
            if (seems == "it moves and does not say so") {
                for (var i = 0; i < 15; i++) {
                    device.Dec += 0.2;
                    await WatchForAsync(device, clock, 2);
                }
            } else {
                await WatchForAsync(device, clock, seems == "it connected just now" ? 30 : 10);
            }
            device.OnAbort = null;
            device.IsSlewing = true;
            var aborts = device.Aborts;
            svc.CheckLeases();

            Assert.That(device.Aborts, Is.EqualTo(aborts + 1), "it moves on, and is stopped");
        }

        // Each slewing reading starts the count again; a reading that fails takes nothing back.
        [Test]
        public async Task A_lost_stop_is_forgotten_only_after_the_mount_stood_for_a_while_without_a_break([Values] bool aReadingFails) {
            using var device = new FakeTelescopeDevice();
            var (svc, clock) = await ConnectedAsync(device);
            using var _ = svc;
            clock.Advance(TimeSpan.FromMinutes(1));
            await LoseAStopWhileItMovesAsync(svc, device, "goto", "abort");
            device.IsSlewing = false;
            await WatchForAsync(device, clock, 8);
            if (aReadingFails) {
                device.SlewingReadFails = true;
                await WatchForAsync(device, clock, 2);
                device.SlewingReadFails = false;
            } else {
                device.IsSlewing = true;
                await WatchForAsync(device, clock, 2);
                device.IsSlewing = false;
            }

            await WatchForAsync(device, clock, 6);
            Assert.That(svc.OwedAbortDue is null, Is.EqualTo(aReadingFails), "16 s in all, 6 s since it slewed");
            await WatchForAsync(device, clock, 10);
            Assert.That(svc.OwedAbortDue, Is.Null, "it stands");
        }

        // The user presses Stop Mount again because the first one hangs, or disconnects: the mount took that AbortSlew, so nothing is
        // owed for the first one, which fails later.
        [Test]
        public async Task A_stop_that_fails_after_the_mount_took_a_newer_one_is_not_sent_again([Values] bool disconnected) {
            using var device = new FakeTelescopeDevice();
            var (svc, clock) = await ConnectedAsync(device);
            using var _ = svc;
            device.IsSlewing = true;
            await SendAsync(svc, device, "goto");
            using var hangs = new ManualResetEventSlim();
            using var answer = new ManualResetEventSlim();
            device.OnAbort = () => {
                device.OnAbort = null;
                hangs.Set();
                answer.Wait(Limit);
                throw new TimeoutException("no answer");
            };
            var first = svc.AbortSlewAsync(CancellationToken.None);
            await WaitForAsync(() => hangs.IsSet, "no stop");

            if (disconnected) {
                await svc.DisconnectAsync(null, CancellationToken.None);
                await WaitForAsync(() => device.Disposed, "the disconnect never ended");
            } else {
                await svc.AbortSlewAsync(CancellationToken.None).WaitAsync(Limit);
            }
            answer.Set();
            await Assert.ThatAsync(() => first.WaitAsync(Limit), Throws.InstanceOf<TimeoutException>());
            await ConnectAsync(svc);
            await ConnectedAgainAsync(svc);
            clock.Advance(TimeSpan.FromSeconds(2));
            svc.CheckLeases();

            Assert.That(device.Aborts, Is.EqualTo(2));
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

        // The user disconnects, or the link drops, while a move still turns tracking on. After a disconnect it would go out right behind
        // that one's AbortSlew, and the mount would move with nobody there to stop it. A park for a mount that only dropped off still
        // goes out, also while Ara connects the mount anew: it may be a safety reaction's.
        [Test]
        public async Task A_disconnect_drops_a_move_that_waits_and_a_lost_connection_does_not(
                [Values("goto", "park", "plan's goto")] string move, [Values("disconnect", "slow disconnect", "lost", "lost and connected anew")] string end) {
            var lost = end.StartsWith("lost", StringComparison.Ordinal);
            using var device = new FakeTelescopeDevice { TrackingOn = false };
            var log = new WarningLog();
            var (svc, _) = await ConnectedAsync(device, log: log);
            using var __ = svc;
            using var reached = new ManualResetEventSlim();
            using var answer = new ManualResetEventSlim();
            using var connect = new ManualResetEventSlim();
            device.OnTrackingWrite = on => {
                if (on) {
                    reached.Set();
                    answer.Wait(Limit);
                }
            };
            device.OnAbort = () => {
                answer.Set(); // the move waits for this stop now
                Thread.Sleep(200);
            };
            device.Trace = call => {
                if (call == "connect") {
                    connect.Wait(Limit);
                } else if (end == "slow disconnect") {
                    Thread.Sleep(300);
                }
            };

            var plan = await AskForAsync(svc, move);
            await WaitForAsync(() => reached.IsSet, "tracking was never turned on");
            if (lost) {
                device.Answers = false;
                await WaitForAsync(() => StateOf(svc) == EquipmentConnectionState.Error, "the mount never dropped off");
                if (end == "lost") {
                    answer.Set();
                } else {
                    await ConnectAsync(svc); // its teardown of the old connection stops the mount first
                }
                await WaitForAsync(() => device.Slews + device.Parks == 1, "the move never went out");
                connect.Set();
            } else {
                await svc.DisconnectAsync(null, CancellationToken.None);
                await WaitForAsync(() => device.Disposed, "the disconnect never ended");
            }
            if (plan is not null) {
                await Assert.ThatAsync(() => plan.WaitAsync(Limit), Throws.InstanceOf<SequenceEntityFailedException>().And.Not.InstanceOf<MountStoppedException>());
            }
            await Task.Delay(300);

            Assert.That(device.Slews + device.Parks, Is.EqualTo(lost ? 1 : 0));
            if (!lost) {
                Assert.That(device.TrackingOn, Is.False, "nor does it turn tracking on for a move that is not sent");
                Assert.That(log.Lines.Count(l => l.Contains("dropped: the mount was disconnected", StringComparison.Ordinal)), Is.EqualTo(plan is null ? 1 : 0));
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

        private sealed class FaultLog : IEquipmentFaultSink {
            public ConcurrentQueue<EquipmentFaultKind> Kinds { get; } = new();
            public void Publish(EquipmentFaultEvent fault) => Kinds.Enqueue(fault.Kind);
        }

        // The driver takes no stop of a motor, for hours: it goes out again and again, and is said once. Ara still sees that the mount
        // does not track any more.
        [Test]
        public async Task A_stop_that_the_driver_never_takes_hides_no_loss_of_tracking([Values] bool startTaken) {
            using var device = new FakeTelescopeDevice();
            var (log, faults) = (new WarningLog(), new FaultLog());
            var (svc, clock) = await ConnectedAsync(device, log: log, faults: faults);
            using var _ = svc;
            device.OnMoveAxis = (_, rate) => {
                if (rate == 0 || !startTaken) {
                    throw new ASCOM.DriverException("The mount did not answer");
                }
            };
            await Assert.ThatAsync(() => AskAsync(svc, 0), startTaken ? Throws.Nothing : Throws.InstanceOf<ASCOM.DriverException>());
            await Assert.ThatAsync(() => LetGoAsync(svc, 0), Throws.InstanceOf<ASCOM.DriverException>());

            device.TrackingOn = false;
            var stops = device.MoveAxisStops;
            for (var i = 0; i < 10; i++) {
                await WatchForAsync(device, clock, 2);
                svc.CheckLeases();
            }

            Assert.That(device.MoveAxisStops, Is.EqualTo(stops + 10), "it is sent until the mount takes one");
            Assert.That(faults.Kinds, Is.EqualTo(new[] { EquipmentFaultKind.TrackingLost }));
            Assert.That(log.Lines.Count(l => l.Contains("the stop is sent again", StringComparison.Ordinal)), Is.EqualTo(1));
            Assert.That(log.Lines.Count(l => l.Contains("but that failed", StringComparison.Ordinal)), Is.EqualTo(startTaken ? 0 : 1));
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
