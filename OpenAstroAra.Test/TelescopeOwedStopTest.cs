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
using System.Diagnostics;
using System.Linq;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Test {

    /// <summary>
    /// #2067 — a motor command that gets no answer, on the telescope service with a mount whose answers the test holds back.
    /// The axis is stopped for a start nobody heard back from, and a stop the mount did not take is sent again until one is
    /// taken; neither ever stops a move that was sent later.
    /// </summary>
    [TestFixture]
    public class TelescopeOwedStopTest {

        private static readonly TimeSpan Limit = TimeSpan.FromSeconds(15);

        private static async Task WaitForAsync(Func<bool> condition, string because) {
            var watch = Stopwatch.StartNew();
            while (!condition()) {
                Assert.That(watch.Elapsed, Is.LessThan(Limit), because);
                await Task.Delay(5);
            }
        }

        private static Task<OperationAcceptedDto> ConnectAsync(TelescopeService svc) => svc.ConnectAsync(new ConnectRequestDto(
            new DiscoveredDeviceDto("fake", "Fake mount", DeviceType.Telescope, "fake", "127.0.0.1", 1, 0, false)), null, CancellationToken.None);

        private static async Task<(TelescopeService Svc, ManualMountClock Clock)> ConnectedAsync(FakeTelescopeDevice device, int refreshMs = 50) {
            var clock = new ManualMountClock();
            var svc = new TelescopeService {
                DeviceFactory = _ => device, LeaseClock = clock, LeaseCheckInterval = Timeout.InfiniteTimeSpan, RefreshPeriod = TimeSpan.FromMilliseconds(refreshMs),
            };
            await ConnectAsync(svc);
            await WaitForAsync(() => svc.GetAsync(CancellationToken.None).Result?.Capabilities?.MoveAxisRateBandsDegPerSec is { Count: > 0 }, "never ready");
            await WaitForAsync(() => svc.PositionUnverifiedReasonAsync(CancellationToken.None).Result is null, "the position is never trusted");
            return (svc, clock);
        }

        /// <summary>The next start on the RA axis hangs: <c>Sent</c> completes as it reaches the driver, and it fails with no
        /// answer (as the Alpaca client's time limit does) once the test ends <c>Answer</c>.</summary>
        private static (Task Sent, ManualResetEventSlim Answer) HangNextStart(FakeTelescopeDevice device) {
            var sent = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
            var answer = new ManualResetEventSlim();
            device.OnMoveAxis = (axis, rate) => {
                if (axis == 0 && rate != 0) {
                    device.OnMoveAxis = null;
                    sent.TrySetResult();
                    answer.Wait(Limit);
                    throw new TimeoutException("no answer");
                }
            };
            return (sent.Task, answer);
        }

        /// <summary>Runs <paramref name="what"/> and waits until it reached the driver.</summary>
        private static async Task SendAsync(TelescopeService svc, FakeTelescopeDevice device, string what) {
            switch (what) {
                case "stop":
                    await svc.MoveAxisAsync(0, 0, null, CancellationToken.None);
                    break;
                case "abort":
                    await svc.AbortSlewAsync(CancellationToken.None);
                    break;
                case "polar align's stop":
                    await svc.AbortSlewAsync(MountStopReasons.PolarAlign, CancellationToken.None);
                    break;
                case "start":
                    await svc.MoveAxisAsync(0, -1.0, null, CancellationToken.None);
                    break;
                case "goto":
                    await svc.SlewAsync(new SlewRequestDto(6.0, 40.0), null, CancellationToken.None);
                    await WaitForAsync(() => device.Slews == 1, "no GoTo");
                    break;
                case "park":
                    await svc.ParkAsync(new ParkRequestDto(), null, CancellationToken.None);
                    await WaitForAsync(() => device.Parks == 1, "no park");
                    break;
                case "home":
                    await svc.FindHomeAsync(null, CancellationToken.None);
                    await WaitForAsync(() => device.Homes == 1, "no Find Home");
                    break;
                default:
                    throw new ArgumentOutOfRangeException(nameof(what), what, "unknown");
            }
        }

        // ── a start with no answer ───────────────────────────────────────────────────────────

        [TestCase("stop")]
        [TestCase("abort")]
        [TestCase("polar align's stop")]
        [TestCase("start")]
        [TestCase("goto")]
        [TestCase("park")]
        [TestCase("home")]
        public async Task A_start_that_fails_with_no_answer_after_a_later_command_stops_nothing(string later) {
            using var device = new FakeTelescopeDevice();
            var (svc, clock) = await ConnectedAsync(device);
            using var _ = svc;
            var (sent, answer) = HangNextStart(device);
            using var __ = answer;
            var start = svc.MoveAxisAsync(0, 1.0, 3000, svc.AbortEpoch, CancellationToken.None);
            await sent.WaitAsync(Limit);

            await SendAsync(svc, device, later);
            var stops = device.MoveAxisStops;
            answer.Set();
            await Assert.ThatAsync(() => start, Throws.InstanceOf<TimeoutException>());
            for (var i = 0; i < 5; i++) {
                clock.Advance(TimeSpan.FromSeconds(3));
                svc.CheckLeases();
            }

            Assert.That(device.MoveAxisStops, Is.EqualTo(stops), "a MoveAxis 0 now would land on " + later);
        }

        // The start is answered at last, after a stop that ended it and a park: stopping the axis again would stop the park.
        [Test]
        public async Task A_start_that_is_answered_after_a_stop_and_a_newer_move_does_not_stop_that_move() {
            using var device = new FakeTelescopeDevice();
            var (svc, clock) = await ConnectedAsync(device);
            using var _ = svc;
            var sent = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
            using var answer = new ManualResetEventSlim();
            device.OnMoveAxis = (_, rate) => {
                if (rate != 0) {
                    sent.TrySetResult();
                    answer.Wait(Limit);
                }
            };
            var start = svc.MoveAxisAsync(0, 1.0, 3000, svc.AbortEpoch, CancellationToken.None);
            await sent.Task.WaitAsync(Limit);

            await SendAsync(svc, device, "park");
            answer.Set();
            await Assert.ThatAsync(() => start, Throws.InvalidOperationException);
            clock.Advance(TimeSpan.FromSeconds(10));
            svc.CheckLeases();

            Assert.That(device.MoveAxisStops, Is.Zero);
        }

        // ── a stop the mount did not take ────────────────────────────────────────────────────

        // The link drops under a pad move: its lease runs out, and each stop fails. One is sent until the mount takes it.
        [TestCase(false)]
        [TestCase(true)]
        public async Task A_lease_stop_the_mount_did_not_take_is_sent_again_until_it_takes_one(bool driverError) {
            using var device = new FakeTelescopeDevice();
            var (svc, clock) = await ConnectedAsync(device);
            using var _ = svc;
            await svc.MoveAxisAsync(0, 1.0, 1000, CancellationToken.None);
            var failures = 3;
            device.OnMoveAxis = (_, rate) => {
                if (rate == 0 && failures-- > 0) {
                    throw driverError ? new ASCOM.DriverException("Mount communications compromised") : new TimeoutException("no answer");
                }
            };

            clock.Advance(TimeSpan.FromSeconds(1.1));
            svc.CheckLeases();
            Assert.That(device.MoveAxisStops, Is.EqualTo(1));
            for (var again = 2; again <= 4; again++) {
                clock.Advance(TimeSpan.FromSeconds(0.9));
                svc.CheckLeases();
                Assert.That(device.MoveAxisStops, Is.EqualTo(again - 1), "not at once");
                clock.Advance(TimeSpan.FromSeconds(1.1));
                svc.CheckLeases();
                Assert.That(device.MoveAxisStops, Is.EqualTo(again), "2 s later at most");
            }
            clock.Advance(TimeSpan.FromSeconds(60));
            svc.CheckLeases();

            Assert.That(device.MoveAxisStops, Is.EqualTo(4), "the fourth was taken: nothing is owed any more");
        }

        // The user lets go of the pad, or presses Stop Mount, and that stop fails: it ended the lease, so nothing else would
        // stop the motor.
        [TestCase("stop")]
        [TestCase("abort")]
        public async Task A_stop_the_mount_did_not_take_is_owed_to_a_running_axis(string stop) {
            using var device = new FakeTelescopeDevice();
            var (svc, clock) = await ConnectedAsync(device);
            using var _ = svc;
            await svc.MoveAxisAsync(0, 1.0, 1000, CancellationToken.None);
            device.OnMoveAxis = (_, _) => throw new TimeoutException("no answer");
            device.OnAbort = () => throw new TimeoutException("no answer");

            await Assert.ThatAsync(() => SendAsync(svc, device, stop), Throws.InstanceOf<TimeoutException>());
            device.OnMoveAxis = null;
            var stops = device.MoveAxisStops;
            clock.Advance(TimeSpan.FromSeconds(2));
            svc.CheckLeases();
            clock.Advance(TimeSpan.FromSeconds(60));
            svc.CheckLeases();

            Assert.That(device.MoveAxisStops, Is.EqualTo(stops + 1), "sent again once, and taken");
        }

        [Test]
        public async Task A_stop_that_fails_on_an_axis_nothing_started_is_not_sent_again() {
            using var device = new FakeTelescopeDevice();
            var (svc, clock) = await ConnectedAsync(device);
            using var _ = svc;
            device.OnMoveAxis = (_, _) => throw new ASCOM.NotImplementedException("MoveAxis");

            await Assert.ThatAsync(() => svc.MoveAxisAsync(1, 0, null, CancellationToken.None), Throws.Exception);
            clock.Advance(TimeSpan.FromSeconds(60));
            svc.CheckLeases();

            Assert.That(device.MoveAxisStops, Is.EqualTo(1), "nothing turns there");
        }

        [TestCase("start")]
        [TestCase("goto")]
        [TestCase("park")]
        [TestCase("home")]
        public async Task An_owed_stop_is_dropped_once_a_newer_command_went_out(string later) {
            using var device = new FakeTelescopeDevice();
            var (svc, clock) = await ConnectedAsync(device);
            using var _ = svc;
            await svc.MoveAxisAsync(0, 1.0, 1000, CancellationToken.None);
            device.OnMoveAxis = (_, _) => throw new TimeoutException("no answer");
            clock.Advance(TimeSpan.FromSeconds(1.1));
            svc.CheckLeases();
            device.OnMoveAxis = null;

            await SendAsync(svc, device, later);
            var stops = device.MoveAxisStops;
            clock.Advance(TimeSpan.FromSeconds(60));
            svc.CheckLeases();

            Assert.That(device.MoveAxisStops, Is.EqualTo(stops), "a MoveAxis 0 now would stop the " + later);
        }

        // The mount refused the move, so the motor still runs: the refusal does not replace the stop.
        [TestCase("goto")]
        [TestCase("start")]
        public async Task An_owed_stop_outlives_a_move_the_mount_refused(string refused) {
            using var device = new FakeTelescopeDevice();
            var (svc, clock) = await ConnectedAsync(device);
            using var _ = svc;
            await svc.MoveAxisAsync(0, 1.0, 1000, CancellationToken.None);
            device.OnMoveAxis = (_, _) => throw new TimeoutException("no answer");
            clock.Advance(TimeSpan.FromSeconds(1.1));
            svc.CheckLeases();
            static void Refuse() => throw new ASCOM.DriverException("Mount communications compromised");
            device.OnMoveAxis = (_, rate) => { if (rate != 0) { Refuse(); } };
            device.OnSlew = (_, _) => Refuse();

            if (refused == "goto") {
                await SendAsync(svc, device, refused);
            } else {
                await Assert.ThatAsync(() => SendAsync(svc, device, refused), Throws.InstanceOf<ASCOM.DriverException>());
            }
            var stops = device.MoveAxisStops;
            await WaitForAsync(() => {
                clock.Advance(TimeSpan.FromSeconds(2));
                svc.CheckLeases();
                return device.MoveAxisStops > stops;
            }, "the stop was forgotten");
        }

        // The mount is parked (from its hand controller, say): it refuses every MoveAxis, and nothing turns.
        [Test]
        public async Task A_stop_a_parked_mount_refuses_is_not_sent_again() {
            using var device = new FakeTelescopeDevice();
            var (svc, clock) = await ConnectedAsync(device);
            using var _ = svc;
            await svc.MoveAxisAsync(0, 1.0, 1000, CancellationToken.None);
            device.OnMoveAxis = (_, _) => throw new ASCOM.ParkedException("parked");
            for (var i = 0; i < 4; i++) {
                clock.Advance(TimeSpan.FromSeconds(2));
                svc.CheckLeases();
            }

            Assert.That(device.MoveAxisStops, Is.EqualTo(1));
        }

        // Stop Mount lands while the start is on its way, and the mount answers the start after it: the motor may run. The
        // service's own second stop fails, so it is owed.
        [Test]
        public async Task The_second_stop_of_a_start_that_raced_Stop_Mount_is_sent_again_until_the_mount_takes_it() {
            using var device = new FakeTelescopeDevice();
            var (svc, clock) = await ConnectedAsync(device);
            using var _ = svc;
            var failures = 1;
            device.OnMoveAxis = (_, rate) => {
                if (rate != 0) {
                    svc.AbortSlewAsync(CancellationToken.None).GetAwaiter().GetResult();
                } else if (failures-- > 0) {
                    throw new TimeoutException("no answer");
                }
            };

            await Assert.ThatAsync(() => svc.MoveAxisAsync(0, 1.0, 3000, svc.AbortEpoch, CancellationToken.None), Throws.Exception);
            Assert.That(device.MoveAxisStops, Is.EqualTo(1));
            clock.Advance(TimeSpan.FromSeconds(2));
            svc.CheckLeases();
            clock.Advance(TimeSpan.FromSeconds(60));
            svc.CheckLeases();

            Assert.That(device.MoveAxisStops, Is.EqualTo(2), "sent again, and taken");
        }

        // The owed stop hangs on the link while the user sends a GoTo, or Polar Align its next turn: the move goes out behind
        // it, never ahead of it.
        [TestCase(true)]
        [TestCase(false)]
        public async Task A_move_waits_for_an_owed_stop_that_is_on_its_way(bool isGoto) {
            using var device = new FakeTelescopeDevice();
            var (svc, clock) = await ConnectedAsync(device);
            using var _ = svc;
            await svc.MoveAxisAsync(0, 1.0, 1000, CancellationToken.None);
            var sent = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
            using var answer = new ManualResetEventSlim();
            device.OnMoveAxis = (_, rate) => {
                if (rate == 0) {
                    sent.TrySetResult();
                    answer.Wait(Limit);
                }
            };
            var starts = device.MoveAxisStarts;
            int Moves() => device.Slews + device.MoveAxisStarts - starts;
            clock.Advance(TimeSpan.FromSeconds(1.1));
            var stopping = Task.Run(svc.CheckLeases);
            await sent.Task.WaitAsync(Limit);

            Task move = isGoto ? svc.SlewAsync(new SlewRequestDto(6.0, 40.0), null, CancellationToken.None)
                : svc.MoveAxisAsync(0, 2.0, 1000, svc.AbortEpoch, CancellationToken.None);
            await Task.Delay(300);
            var early = Moves();
            answer.Set();
            await stopping.WaitAsync(Limit);
            await move.WaitAsync(Limit);
            await WaitForAsync(() => Moves() == 1, "no move");

            Assert.That(early, Is.Zero, "the old stop could still land on the move");
        }

        // A lease that runs out while the mount is gone is not used up: the stop goes out once the mount is back.
        [Test]
        public async Task A_lease_that_runs_out_while_the_mount_is_gone_stops_the_axis_once_it_is_back() {
            using var device = new FakeTelescopeDevice();
            var (svc, clock) = await ConnectedAsync(device);
            using var _ = svc;
            await svc.MoveAxisAsync(0, 1.0, 1000, CancellationToken.None);
            device.Answers = false;
            await WaitForAsync(() => svc.GetAsync(CancellationToken.None).Result?.State != EquipmentConnectionState.Connected, "the mount never dropped off");
            clock.Advance(TimeSpan.FromSeconds(5));
            svc.CheckLeases();
            Assert.That(device.MoveAxisStops, Is.Zero, "nothing to send it to");

            device.Answers = true;
            await ConnectAsync(svc);
            await WaitForAsync(() => svc.GetAsync(CancellationToken.None).Result?.State == EquipmentConnectionState.Connected, "never back");
            svc.CheckLeases();

            Assert.That(device.MoveAxisStops, Is.EqualTo(1));
        }

        // Each read of the mount is slow: the command's answer does not wait for the refresh of the daemon's own state, or a
        // healthy turn on a slow link would run into its time limit.
        [Test]
        public async Task A_motor_command_is_answered_before_the_read_back_of_the_mounts_state() {
            using var device = new FakeTelescopeDevice();
            var (svc, _) = await ConnectedAsync(device, refreshMs: 60_000); // the command's own refresh is the only one
            using var __ = svc;
            using var reads = new ManualResetEventSlim();
            device.HoldReads = reads;
            try {
                await svc.MoveAxisAsync(0, 1.0, 1000, CancellationToken.None).WaitAsync(TimeSpan.FromSeconds(3));
            } finally {
                reads.Set();
            }

            Assert.That(device.MoveAxisStarts, Is.EqualTo(1));
        }
    }
}
