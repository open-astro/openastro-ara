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
    /// A held arrow and an owed stop on the same axis: the pad sends its move again every 300 ms, and after a stop, from
    /// wherever it came, those asks start nothing (the press they belong to is over), while Ara goes on sending the stops the
    /// mount is owed. Only a new press moves the mount, and it replaces them.
    /// </summary>
    public partial class TelescopeOwedStopTest {

        private const int HoldLeaseMs = 1000;
        private static readonly TimeSpan Renewal = TimeSpan.FromMilliseconds(300);

        private static Task AskAsync(TelescopeService svc, int axis, double rate = 1.0) => svc.MoveAxisAsync(axis, rate, HoldLeaseMs, CancellationToken.None);

        private static async Task AssertRefusedAsync(TelescopeService svc, int axis, string because) =>
            await Assert.ThatAsync(() => AskAsync(svc, axis), Throws.InvalidOperationException.With.Message.Contains("is not restarted"), because);

        private static Task LetGoAsync(TelescopeService svc, int axis) => svc.MoveAxisAsync(axis, 0, null, CancellationToken.None);

        private static EmergencyStopService EmergencyStop(TelescopeService svc, RigOccupancy? occupancy = null) => new(telescope: svc, occupancy: occupancy);

        /// <summary>Every MoveAxis, GoTo, park, Home and abort in the order the mount got them: "0:1" is axis 0 at 1°/s.</summary>
        private static ConcurrentQueue<string> Record(FakeTelescopeDevice device) {
            var order = new ConcurrentQueue<string>();
            device.OnMoveAxis = (axis, rate) => order.Enqueue($"{axis}:{rate}");
            (device.OnPark, device.OnFindHome, device.OnSlew, device.OnAbort) =
                (() => order.Enqueue("park"), () => order.Enqueue("home"), (_, _) => order.Enqueue("goto"), () => order.Enqueue("abort"));
            return order;
        }

        /// <summary>The next start on <paramref name="axis"/> hangs until the test sets <c>Answer</c>; then the mount takes it.</summary>
        private static (Task Sent, ManualResetEventSlim Answer) HangStart(FakeTelescopeDevice device, int axis) {
            var sent = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
            var answer = new ManualResetEventSlim();
            device.OnMoveAxis = (a, rate) => {
                if (a == axis && rate != 0 && sent.TrySetResult()) {
                    answer.Wait(Limit);
                }
            };
            return (sent.Task, answer);
        }

        // Both rules on one press: the link holds the arrow's start back, a stop overtakes it, the pad goes on asking. The asks
        // are refused, and the start, once it lands, is stopped.
        [Test]
        public async Task After_a_stop_a_held_arrow_is_refused_and_its_start_that_lands_late_is_stopped(
                [Values("stop mount", "emergency stop", "park", "home", "goto")] string stop, [Values(0, 1)] int axis) {
            using var device = new FakeTelescopeDevice { ReportsArrival = true };
            var (svc, clock) = await ConnectedAsync(device);
            using var _ = svc;
            var (sent, answer) = HangStart(device, axis);
            using var __ = answer;
            var start = svc.MoveAxisAsync(axis, 1.0, HoldLeaseMs, CancellationToken.None);
            await sent.WaitAsync(Limit);

            switch (stop) {
                case "stop mount": await SendAsync(svc, device, "abort"); break;
                case "emergency stop": await EmergencyStop(svc).ExecuteAsync(); break;
                default: await SendAsync(svc, device, stop); break;
            }
            for (var i = 0; i < 5; i++) {
                clock.Advance(Renewal);
                await AssertRefusedAsync(svc, axis, "the arrow was not let go");
            }
            var stops = device.MoveAxisStops;
            answer.Set();
            await start.WaitAsync(Limit);
            clock.Advance(Renewal);
            await AssertRefusedAsync(svc, axis, "nor once the late start landed");
            svc.CheckLeases();

            Assert.That(device.MoveAxisStarts, Is.EqualTo(1), "only the press itself");
            Assert.That(device.MoveAxisStops, Is.EqualTo(stops + 1), "the motor runs since the start landed");
            Assert.That(svc.Lease.Any, Is.False, "and is owed nothing more");
        }

        // The first answer takes longer than a lease, and so do the asks behind it (an app that waits for each answer). The
        // person never let go, so a stop meanwhile holds. Once the press is over, a lease after the answer, a new one moves.
        [Test]
        public async Task A_press_lasts_until_its_start_is_answered_and_a_lease_longer() {
            using var device = new FakeTelescopeDevice();
            var (svc, clock) = await ConnectedAsync(device);
            using var _ = svc;
            var (sent, answer) = HangStart(device, 0);
            using var __ = answer;
            var start = svc.MoveAxisAsync(0, 1.0, HoldLeaseMs, CancellationToken.None);
            await sent.WaitAsync(Limit);
            await SendAsync(svc, device, "abort");

            clock.Advance(TimeSpan.FromSeconds(3));
            await AssertRefusedAsync(svc, 0, "its start has no answer yet");
            clock.Advance(TimeSpan.FromSeconds(3));
            answer.Set();
            await start.WaitAsync(Limit);
            clock.Advance(TimeSpan.FromMilliseconds(HoldLeaseMs - 1));
            await AssertRefusedAsync(svc, 0, "a lease after the answer");
            Assert.That(device.MoveAxisStarts, Is.EqualTo(1));

            clock.Advance(TimeSpan.FromMilliseconds(HoldLeaseMs));
            await AskAsync(svc, 0);
            Assert.That(device.MoveAxisStarts, Is.EqualTo(2), "a whole lease without an ask: a new press");
        }

        // Emergency Stop counts its stop before it reaches the mount, and the arrow's start lands in between: nothing was sent
        // that could stop it, so it is stopped as it lands.
        [Test]
        public async Task A_start_that_lands_right_after_a_stop_was_counted_is_stopped_at_once([Values(0, 1)] int axis, [Values(null, HoldLeaseMs)] int? leaseMs) {
            using var device = new FakeTelescopeDevice();
            var (svc, _) = await ConnectedAsync(device);
            using var __ = svc;
            device.OnMoveAxis = (_, rate) => {
                if (rate != 0) {
                    svc.FenceMotion(MountStopReasons.EmergencyStop);
                }
            };

            await svc.MoveAxisAsync(axis, 1.0, leaseMs, CancellationToken.None);

            Assert.That((device.MoveAxisStarts, device.MoveAxisStops), Is.EqualTo((1, 1)));
            Assert.That(svc.Lease.Any, Is.False);
        }

        // A healthy hold: its asks only extend the lease. A stop that the other axis is owed goes out again and again beside it.
        [Test]
        public async Task A_held_arrow_is_no_owed_stop_and_settles_none_on_the_other_axis([Values(0, 1)] int held) {
            using var device = new FakeTelescopeDevice();
            var (svc, clock) = await ConnectedAsync(device);
            using var _ = svc;
            var other = 1 - held;
            await AskAsync(svc, other);
            var failures = 3;
            device.OnMoveAxis = (_, rate) => {
                if (rate == 0 && failures-- > 0) {
                    throw new TimeoutException("no answer");
                }
            };
            await Assert.ThatAsync(() => LetGoAsync(svc, other), Throws.InstanceOf<TimeoutException>());
            var order = new ConcurrentQueue<string>();
            var fails = device.OnMoveAxis;
            device.OnMoveAxis = (axis, rate) => {
                order.Enqueue($"{axis}:{rate}");
                fails(axis, rate);
            };

            for (var i = 0; i < 40; i++) {
                await AskAsync(svc, held);
                clock.Advance(Renewal);
                svc.CheckLeases();
            }

            Assert.That(string.Join(" ", order), Is.EqualTo($"{held}:1 {other}:0 {other}:0 {other}:0"),
                "one start, no stop for the held axis, and the other's until it was taken");
        }

        // The stop itself was lost. The arrow is still held, and its refused asks must not pass for a newer start: that would
        // settle the stop, and the motor would run on.
        [Test]
        public async Task The_refused_asks_of_a_held_arrow_do_not_cancel_the_stop_it_is_owed([Values] bool emergencyStop, [Values(0, 1)] int axis) {
            using var device = new FakeTelescopeDevice();
            var (svc, clock) = await ConnectedAsync(device);
            using var _ = svc;
            await AskAsync(svc, axis);
            device.OnAbort = () => throw new TimeoutException("no answer");
            var failures = 2;
            device.OnMoveAxis = (_, rate) => {
                if (rate == 0 && failures-- > 0) {
                    throw new TimeoutException("no answer");
                }
            };
            if (emergencyStop) {
                Assert.That((await EmergencyStop(svc).ExecuteAsync()).FailedRungs, Has.Count.EqualTo(1));
            } else {
                await Assert.ThatAsync(() => svc.AbortSlewAsync(CancellationToken.None), Throws.InstanceOf<TimeoutException>());
            }

            for (var i = 0; i < 30; i++) {
                clock.Advance(Renewal);
                await AssertRefusedAsync(svc, axis, "held since before the stop");
                svc.CheckLeases();
            }

            Assert.That((device.MoveAxisStarts, device.MoveAxisStops), Is.EqualTo((1, 3)), "sent until the third was taken, and not again");
        }

        // The person lets go and presses anew while the stop is still owed, or hangs on its way: the mount moves, and what is
        // left of the old stop does not end that move.
        [Test]
        public async Task A_new_press_moves_the_mount_while_the_old_stop_is_owed_or_on_its_way(
                [Values] bool onItsWay, [Values] bool taken, [Values(0, 1)] int axis) {
            using var device = new FakeTelescopeDevice();
            var (svc, clock) = await ConnectedAsync(device);
            using var _ = svc;
            await AskAsync(svc, axis);
            device.OnAbort = () => throw new TimeoutException("no answer");
            device.OnMoveAxis = (_, _) => throw new TimeoutException("no answer");
            await Assert.ThatAsync(() => svc.AbortSlewAsync(CancellationToken.None), Throws.InstanceOf<TimeoutException>());
            await Assert.ThatAsync(() => LetGoAsync(svc, axis), Throws.InstanceOf<TimeoutException>());
            (device.OnAbort, device.OnMoveAxis) = (null, null);
            using var answer = new ManualResetEventSlim();
            var checking = Task.CompletedTask;
            if (onItsWay) {
                var sent = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
                device.OnMoveAxis = (_, rate) => {
                    if (rate == 0 && sent.TrySetResult()) {
                        answer.Wait(Limit);
                        if (!taken) {
                            throw new TimeoutException("no answer");
                        }
                    }
                };
                clock.Advance(TimeSpan.FromSeconds(2));
                checking = Task.Run(svc.CheckLeases);
                await sent.Task.WaitAsync(Limit);
            }

            var (starts, stops) = (device.MoveAxisStarts, device.MoveAxisStops);
            await AskAsync(svc, axis).WaitAsync(Limit);
            Assert.That(device.MoveAxisStarts, Is.EqualTo(starts + 1), "the new press waits for nothing");
            answer.Set();
            await checking.WaitAsync(Limit);
            for (var i = 0; i < 20; i++) {
                clock.Advance(Renewal);
                await AskAsync(svc, axis);
                svc.CheckLeases();
            }

            Assert.That(device.MoveAxisStops, Is.EqualTo(stops), "no stop behind the new press");
            // A stop that was taken while the press was under way may have reached the mount after it, and ended it: the next ask
            // goes to the mount, once. Else the arrow would be held over a motor that stands still.
            Assert.That(device.MoveAxisStarts, Is.EqualTo(starts + (onItsWay && taken ? 2 : 1)));
            clock.Advance(TimeSpan.FromSeconds(1.1));
            svc.CheckLeases();
            Assert.That(device.MoveAxisStops, Is.EqualTo(stops + 1), "its own lease stops it");
        }

        // The second abort behind a GoTo is still owed when the person presses an arrow: it must go out, for the GoTo, and it
        // ends the arrow's motor too. But it belongs to the older stop: the next ask of the new press moves the mount again.
        [Test]
        public async Task An_older_stops_second_abort_does_not_end_a_new_press() {
            using var device = new FakeTelescopeDevice();
            var (svc, clock) = await ConnectedAsync(device);
            using var _ = svc;
            await RaceAStopWhoseSecondAbortFailsAsync(svc, device, "goto", new TimeoutException("no answer"));
            device.OnAbort = null;
            await AskAsync(svc, 0);
            clock.Advance(TimeSpan.FromSeconds(0.9));
            await AskAsync(svc, 0);
            clock.Advance(TimeSpan.FromSeconds(0.9));
            var order = Record(device);

            svc.CheckLeases();
            await AskAsync(svc, 0);

            Assert.That(string.Join(" ", order), Is.EqualTo("abort 0:1"));
        }

        // A GoTo, a park or a Find Home stops the motor first. An arrow that is held must not start it again beside the move:
        // the safety park's, a person's own, and those of a plan and of End Night, which count no stop.
        [Test]
        public async Task A_held_arrow_does_not_start_its_motor_again_beside_a_move(
                [Values("safety park", "home", "goto", "plan's goto", "end night's home", "end night's park")] string move) {
            using var device = new FakeTelescopeDevice { ReportsArrival = true };
            var (svc, clock) = await ConnectedAsync(device);
            using var _ = svc;
            await AskAsync(svc, 0);
            await AskAsync(svc, 1);
            var order = Record(device);
            var ladder = new ShutdownLadder(telescope: svc);

            var ending = move switch {
                "end night's home" => Task.Run(ladder.FindHomeAsync),
                "end night's park" => Task.Run(ladder.RestMountAsync),
                _ => await AskForAsync(svc, move == "safety park" ? "park" : move) ?? Task.CompletedTask,
            };
            var last = move.Contains("goto", StringComparison.Ordinal) ? "goto" : move.Contains("park", StringComparison.Ordinal) ? "park" : "home";
            await WaitForAsync(() => order.Contains(last), "the move never went out");
            for (var i = 0; i < 5; i++) {
                clock.Advance(Renewal);
                await AssertRefusedAsync(svc, 0, "the motor was stopped for the move");
                await AssertRefusedAsync(svc, 1, "the motor was stopped for the move");
                svc.CheckLeases();
            }
            var sent = string.Join(" ", order);
            await LetGoAsync(svc, 0);
            await AskAsync(svc, 0);
            await svc.DisconnectAsync(null, CancellationToken.None); // ends a wait for the mount to arrive
            await WaitForAsync(() => device.Disposed, "the disconnect never ended");
            await ending.WaitAsync(Limit).ConfigureAwait(ConfigureAwaitOptions.SuppressThrowing);

            Assert.That(sent, Is.EqualTo("0:0 1:0 " + last));
            Assert.That(string.Join(" ", order), Is.EqualTo(sent + " 0:0 0:1 abort"), "a new press is the person's own");
        }

        // ── Emergency Stop, with every mover on the real mount service ───────────────────────

        // The motor start of a Polar Align turn is on its way on a slow link; the run is told, and the motor is stopped as it lands.
        [Test]
        public async Task Emergency_Stop_in_a_turn_of_a_routine_stops_the_start_that_lands_after_it([Values] bool renewal) {
            using var device = new FakeTelescopeDevice();
            var (svc, clock) = await ConnectedAsync(device);
            using var _ = svc;
            var epoch = svc.AbortEpoch;
            if (renewal) {
                await svc.MoveAxisAsync(0, 1.0, 3000, epoch, CancellationToken.None);
                clock.Advance(TimeSpan.FromSeconds(3.1)); // a late renewal, which asks the mount
            }
            var (sent, answer) = HangStart(device, 0);
            using var __ = answer;
            var turn = svc.MoveAxisAsync(0, 1.0, 3000, epoch, CancellationToken.None);
            await sent.WaitAsync(Limit);

            var result = await EmergencyStop(svc).ExecuteAsync();
            var stops = device.MoveAxisStops;
            answer.Set();

            await Assert.ThatAsync(() => turn, Throws.InvalidOperationException.With.Message.Contains("the axis is stopped again"));
            await Assert.ThatAsync(() => svc.MoveAxisAsync(0, 1.0, 3000, epoch, CancellationToken.None), Throws.InvalidOperationException);
            Assert.That(result.MountStopped, Is.True);
            Assert.That((device.Aborts, device.MoveAxisStops), Is.EqualTo((1, stops + 1)));
            Assert.That(svc.Lease.Any, Is.False);
        }

        // End Night's park or Home, or a GoTo, is on its way when Emergency Stop is pressed, and an arrow is held besides.
        [Test]
        public async Task Emergency_Stop_ends_a_move_on_its_way_and_the_held_arrow([Values("end night's park", "end night's home", "goto")] string move) {
            using var device = new FakeTelescopeDevice();
            var (svc, clock) = await ConnectedAsync(device);
            using var _ = svc;
            await AskAsync(svc, 1);
            using var reached = new ManualResetEventSlim();
            using var answer = new ManualResetEventSlim();
            void Hold() {
                reached.Set();
                answer.Wait(Limit);
            }
            (device.OnPark, device.OnFindHome, device.OnSlew) = (Hold, Hold, (_, _) => Hold());
            var ladder = new ShutdownLadder(telescope: svc);
            var moving = move switch {
                "end night's park" => Task.Run(ladder.RestMountAsync),
                "end night's home" => Task.Run(ladder.FindHomeAsync),
                _ => await AskForAsync(svc, "goto") ?? Task.CompletedTask,
            };
            await WaitForAsync(() => reached.IsSet, "the move never went out");

            var result = await EmergencyStop(svc).ExecuteAsync();
            var aborts = device.Aborts;
            answer.Set();
            await WaitForAsync(() => device.Aborts > aborts, "the mount moves on after the stop");
            for (var i = 0; i < 5; i++) {
                clock.Advance(Renewal);
                await AssertRefusedAsync(svc, 1, "the arrow was not let go");
                svc.CheckLeases();
            }

            Assert.That(result.MountStopped, Is.True);
            Assert.That((aborts, device.Aborts, device.MoveAxisStarts), Is.EqualTo((1, 2, 1)));
            Assert.That(device.TrackingOn, Is.False, "as Emergency Stop left it");
            await svc.DisconnectAsync(null, CancellationToken.None); // ends the ladder's wait for the mount to arrive
            await moving.WaitAsync(Limit);
        }

        // End Night goes from one step to the next: a step that Emergency Stop overtook before it went out is not sent.
        [Test]
        public async Task Emergency_Stop_drops_End_Nights_park_that_still_waits_for_a_motors_stop() {
            using var device = new FakeTelescopeDevice { TrackingOn = false };
            var (svc, clock) = await ConnectedAsync(device);
            using var _ = svc;
            var (checking, answer, _) = await HangTheFirstOfTwoLeaseStopsAsync(svc, device, clock);
            using var __ = answer;

            var ladder = new ShutdownLadder(telescope: svc);
            var emergency = EmergencyStop(svc);
            var rest = Task.Run(ladder.RestMountAsync);
            await Task.Delay(300); // its own checks; it waits for the stop by then
            var stop = Task.Run(emergency.ExecuteAsync);
            await WaitForAsync(() => device.Aborts == 1, "the stop waits for nothing");
            answer.Set();
            await Task.WhenAll(checking, stop, rest).WaitAsync(Limit);

            Assert.That(device.Parks, Is.Zero, "the park undid the stop");
            Assert.That(device.TrackingOn, Is.False);
        }

        // ── a disconnect, and another mount ──────────────────────────────────────────────────

        // The disconnect stops the motors. The mount is back seconds later, the arrow still held: it stays stopped.
        [Test]
        public async Task A_held_arrow_stays_stopped_over_a_disconnect_and_a_reconnect([Values(0, 1)] int axis) {
            using var device = new FakeTelescopeDevice();
            var (svc, clock) = await ConnectedAsync(device);
            using var _ = svc;
            await AskAsync(svc, axis);

            await svc.DisconnectAsync(null, CancellationToken.None);
            for (var i = 0; i < 10; i++) {
                clock.Advance(Renewal);
                await Assert.ThatAsync(() => AskAsync(svc, axis), Throws.InvalidOperationException.With.Message.Contains("not connected"));
            }
            await ConnectAsync(svc);
            await WaitForAsync(() => svc.GetAsync(CancellationToken.None).Result?.Capabilities?.MoveAxisRateBandsDegPerSec is { Count: > 0 }, "never back");
            for (var i = 0; i < 5; i++) {
                clock.Advance(Renewal);
                await AssertRefusedAsync(svc, axis, "the arrow was not let go");
            }
            Assert.That(device.MoveAxisStarts, Is.EqualTo(1));

            await LetGoAsync(svc, axis);
            await AskAsync(svc, axis);
            Assert.That(device.MoveAxisStarts, Is.EqualTo(2), "a new press moves it");
        }

        private static async Task ConnectMountAsync(TelescopeService svc, string id) {
            await svc.ConnectAsync(new ConnectRequestDto(new DiscoveredDeviceDto(id, "Mount " + id, DeviceType.Telescope, id, "127.0.0.1", 1, 0, false)), null, CancellationToken.None);
            await WaitForAsync(() => svc.GetAsync(CancellationToken.None).Result is { State: EquipmentConnectionState.Connected, Capabilities.MoveAxisRateBandsDegPerSec.Count: > 0 } now
                && now.DeviceId == id, "never ready");
        }

        private static async Task<(TelescopeService Svc, ManualMountClock Clock)> TwoMountsAsync(FakeTelescopeDevice a, FakeTelescopeDevice b) {
            var clock = new ManualMountClock();
            var svc = new TelescopeService {
                DeviceFactory = record => record.UniqueId == "a" ? a : b, LeaseClock = clock, LeaseCheckInterval = Timeout.InfiniteTimeSpan,
                RefreshPeriod = TimeSpan.FromMilliseconds(50),
            };
            await ConnectMountAsync(svc, "a");
            return (svc, clock);
        }

        // A start is on its way to mount A when the user connects mount B and moves that one: A's start is stopped on A, as
        // often as it takes, and B, which gets no stop for it, moves on.
        [Test]
        public async Task A_late_stop_goes_to_the_mount_it_is_owed_to_and_never_to_another_connected_since(
                [Values] bool disconnectedFirst, [Values(0, 2)] int failures, [Values] bool answered) {
            using var a = new FakeTelescopeDevice();
            using var b = new FakeTelescopeDevice();
            var (svc, clock) = await TwoMountsAsync(a, b);
            using var _ = svc;
            var (sent, answer) = HangNextStart(a, answered);
            using var __ = answer;
            var start = svc.MoveAxisAsync(0, 1.0, HoldLeaseMs, CancellationToken.None);
            await sent.WaitAsync(Limit);
            if (disconnectedFirst) {
                await svc.DisconnectAsync(null, CancellationToken.None);
            }
            await ConnectMountAsync(svc, "b");
            await AskAsync(svc, 0);
            var left = failures;
            a.OnMoveAxis = (_, rate) => {
                if (rate == 0 && left-- > 0) {
                    throw new TimeoutException("no answer");
                }
            };

            answer.Set();
            if (answered) {
                await start.WaitAsync(Limit);
            } else {
                await Assert.ThatAsync(() => start, Throws.InstanceOf<TimeoutException>());
            }
            for (var i = 0; i < 20; i++) {
                clock.Advance(Renewal);
                await AskAsync(svc, 0);
                svc.CheckLeases();
            }

            Assert.That((a.MoveAxisStarts, a.MoveAxisStops), Is.EqualTo((1, failures + 1)), "until A took one");
            Assert.That((b.MoveAxisStarts, b.MoveAxisStops, b.Aborts), Is.EqualTo((1, 0, 0)), "B never moved for A");
        }

        // A does not answer any more: its stop waits for A, not for the next mount.
        [Test]
        public async Task A_stop_that_mount_A_is_still_owed_goes_out_when_A_is_back() {
            using var a = new FakeTelescopeDevice();
            using var b = new FakeTelescopeDevice();
            var (svc, clock) = await TwoMountsAsync(a, b);
            using var _ = svc;
            var (sent, answer) = HangNextStart(a, answered: true);
            using var __ = answer;
            var start = svc.MoveAxisAsync(0, 1.0, HoldLeaseMs, CancellationToken.None);
            await sent.WaitAsync(Limit);
            await ConnectMountAsync(svc, "b");
            a.OnMoveAxis = (_, _) => throw new TimeoutException("no answer");
            answer.Set();
            await start.WaitAsync(Limit);
            for (var i = 0; i < 30; i++) {
                clock.Advance(TimeSpan.FromSeconds(2));
                svc.CheckLeases();
            }
            Assert.That(b.MoveAxisStops, Is.Zero);
            a.OnMoveAxis = null;
            var stops = a.MoveAxisStops;
            svc.CheckLeases();
            Assert.That(a.MoveAxisStops, Is.EqualTo(stops), "somebody else may have A by now");

            await ConnectMountAsync(svc, "a");
            svc.CheckLeases();

            Assert.That((a.MoveAxisStops, b.MoveAxisStops), Is.EqualTo((stops + 1, 0)));
        }

        // The same for the second abort behind a GoTo that A got after its stop: it waits for A, also when an arrow's start on A
        // ended late and its stop still goes there.
        [Test]
        public async Task The_second_abort_behind_mount_As_GoTo_waits_for_A_and_never_goes_to_B([Values] bool disconnectedFirst, [Values] bool latePress) {
            using var a = new FakeTelescopeDevice();
            using var b = new FakeTelescopeDevice();
            var (svc, clock) = await TwoMountsAsync(a, b);
            using var _ = svc;
            await WaitForAsync(() => svc.PositionUnverifiedReasonAsync(CancellationToken.None).Result is null, "the position is never trusted");
            var (pressed, pressAnswer) = HangNextStart(a, answered: true);
            using var __ = pressAnswer;
            var press = latePress ? svc.MoveAxisAsync(0, 1.0, HoldLeaseMs, CancellationToken.None) : Task.CompletedTask;
            if (latePress) {
                await pressed.WaitAsync(Limit);
            }
            using var answer = new ManualResetEventSlim();
            a.OnSlew = (_, _) => answer.Wait(Limit);
            await svc.SlewAsync(new SlewRequestDto(6.0, 40.0), null, CancellationToken.None);
            await WaitForAsync(() => a.Slews == 1, "no GoTo");
            await svc.AbortSlewAsync(CancellationToken.None);
            if (disconnectedFirst) {
                await svc.DisconnectAsync(null, CancellationToken.None);
            }
            await ConnectMountAsync(svc, "b");
            pressAnswer.Set();
            await press.WaitAsync(Limit);
            var (aborts, stops) = (a.Aborts, a.MoveAxisStops);
            answer.Set();
            for (var i = 0; i < 5; i++) {
                await Task.Delay(50);
                clock.Advance(TimeSpan.FromSeconds(2));
                svc.CheckLeases();
            }

            Assert.That((b.Aborts, b.MoveAxisStops), Is.EqualTo((0, 0)), "B has nothing to stop");
            Assert.That((a.Aborts, a.MoveAxisStops), Is.EqualTo((aborts, stops)), "A is not Ara's mount now");
            await ConnectMountAsync(svc, "a");
            svc.CheckLeases();
            await WaitForAsync(() => svc.OwedAbortDue is null, "never sent");
            Assert.That(a.Aborts, Is.EqualTo(aborts + 1), "A is stopped once it is back");
        }
    }
}
