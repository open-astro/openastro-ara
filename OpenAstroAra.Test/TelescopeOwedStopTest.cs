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
    public partial class TelescopeOwedStopTest {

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

        private static async Task<(TelescopeService Svc, ManualMountClock Clock)> ConnectedAsync(FakeTelescopeDevice device, int refreshMs = 50,
                WarningLog? log = null, IEquipmentFaultSink? faults = null) {
            var clock = new ManualMountClock();
            var svc = new TelescopeService(log, faults: faults) {
                DeviceFactory = _ => device, LeaseClock = clock, LeaseCheckInterval = Timeout.InfiniteTimeSpan, RefreshPeriod = TimeSpan.FromMilliseconds(refreshMs),
                SessionClock = clock,
            };
            await ConnectAsync(svc);
            await WaitForAsync(() => svc.GetAsync(CancellationToken.None).Result?.Capabilities?.MoveAxisRateBandsDegPerSec is { Count: > 0 }, "never ready");
            await WaitForAsync(() => svc.PositionUnverifiedReasonAsync(CancellationToken.None).Result is null, "the position is never trusted");
            return (svc, clock);
        }

        /// <summary>The next start on the RA axis hangs: <c>Sent</c> completes as it reaches the driver. Once the test ends
        /// <c>Answer</c> it fails with no answer (a connection that broke), or is <paramref name="answered"/>.</summary>
        private static (Task Sent, ManualResetEventSlim Answer) HangNextStart(FakeTelescopeDevice device, bool answered = false) {
            var sent = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
            var answer = new ManualResetEventSlim();
            device.OnMoveAxis = (axis, rate) => {
                if (axis == 0 && rate != 0) {
                    device.OnMoveAxis = null;
                    sent.TrySetResult();
                    answer.Wait(Limit);
                    if (!answered) {
                        throw new TimeoutException("no answer");
                    }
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

        // ── a start whose answer is late, or never comes ─────────────────────────────────────

        // AlpacaBridge carries a start out when the link lets it, 12 s later or more, whatever came after it: the stop that
        // overtook it stopped nothing. Only the start's own end says the motor may run, so the axis is stopped again then.
        [Test]
        public async Task A_start_that_ends_after_a_stop_is_stopped_again(
                [Values("stop", "abort", "polar align's stop", "lease")] string stop, [Values] bool answered, [Values] bool routine) {
            using var device = new FakeTelescopeDevice();
            var (svc, clock) = await ConnectedAsync(device);
            using var _ = svc;
            var (sent, answer) = HangNextStart(device, answered);
            using var __ = answer;
            var start = svc.MoveAxisAsync(0, 1.0, 3000, routine ? svc.AbortEpoch : null, CancellationToken.None);
            await sent.WaitAsync(Limit);

            if (stop == "lease") {
                clock.Advance(TimeSpan.FromSeconds(10.9));
                svc.CheckLeases();
                Assert.That(device.MoveAxisStops, Is.Zero, "a stalled link may answer in time");
                clock.Advance(TimeSpan.FromSeconds(0.2));
                svc.CheckLeases();
                Assert.That(device.MoveAxisStops, Is.EqualTo(1), "nobody heard from the start for 8 s and its lease");
            } else {
                await SendAsync(svc, device, stop);
            }
            var stops = device.MoveAxisStops;
            answer.Set();
            if (!answered) {
                await Assert.ThatAsync(() => start, Throws.InstanceOf<TimeoutException>());
            } else if (routine && stop is not ("lease" or "stop")) {
                await Assert.ThatAsync(() => start, Throws.InvalidOperationException);
            } else {
                await start;
            }

            Assert.That(device.MoveAxisStops, Is.EqualTo(stops + 1), "the motor runs since the start landed");
            clock.Advance(TimeSpan.FromSeconds(60));
            svc.CheckLeases();
            Assert.That(device.MoveAxisStops, Is.EqualTo(stops + 1), "taken: once is enough");
        }

        // Until the first start of a held pad is answered, each renewal goes out as a start too: the stalled link delivers them
        // in any order, and each one that lands behind the release is stopped.
        [Test]
        public async Task Every_start_that_lands_behind_the_stop_is_stopped_again([Values(true, false)] bool newestFirst) {
            using var device = new FakeTelescopeDevice();
            var (svc, _) = await ConnectedAsync(device);
            using var __ = svc;
            var (firstSent, first) = HangNextStart(device, answered: true);
            using var ___ = first;
            var one = svc.MoveAxisAsync(0, 1.0, 1000, CancellationToken.None);
            await firstSent.WaitAsync(Limit);
            var (secondSent, second) = HangNextStart(device, answered: true);
            using var ____ = second;
            var two = svc.MoveAxisAsync(0, 1.0, 1000, CancellationToken.None);
            await secondSent.WaitAsync(Limit);
            await SendAsync(svc, device, "stop");

            foreach (var (answer, start) in newestFirst ? new[] { (second, two), (first, one) } : [(first, one), (second, two)]) {
                var stops = device.MoveAxisStops;
                answer.Set();
                await start.WaitAsync(Limit);
                Assert.That(device.MoveAxisStops, Is.EqualTo(stops + 1), "the motor runs again");
            }
        }

        // A press that a stop overtook has nothing else to stop it when it lands, least of all one with no lease (an older app):
        // a newer press stands in for it only when the mount takes that one, a GoTo never.
        [Test]
        public async Task A_start_behind_a_stop_is_stopped_again_though_a_newer_move_was_refused(
                [Values(null, 1000)] int? leaseMs, [Values("stop", "abort")] string stop, [Values] bool isGoto, [Values] bool landsFirst) {
            using var device = new FakeTelescopeDevice();
            var (svc, clock) = await ConnectedAsync(device);
            using var _ = svc;
            var (sent, answer) = HangNextStart(device, answered: true);
            using var __ = answer;
            var start = svc.MoveAxisAsync(0, 1.0, leaseMs, CancellationToken.None);
            await sent.WaitAsync(Limit);
            await SendAsync(svc, device, stop);
            using var reached = new ManualResetEventSlim();
            using var refuse = new ManualResetEventSlim();
            void Refuse() {
                reached.Set();
                refuse.Wait(Limit);
                throw new ASCOM.DriverException("Motion superseded before dispatch");
            }
            device.OnMoveAxis = (_, rate) => { if (rate != 0) { Refuse(); } };
            device.OnSlew = (_, _) => Refuse();
            Task newer = isGoto ? svc.SlewAsync(new SlewRequestDto(6.0, 40.0), null, CancellationToken.None)
                : svc.MoveAxisAsync(0, -1.0, null, CancellationToken.None);
            await WaitForAsync(() => reached.IsSet, "the newer move never went out");
            var stops = device.MoveAxisStops;

            async Task LandAsync() {
                answer.Set();
                await start.WaitAsync(Limit);
            }
            if (landsFirst) {
                await LandAsync();
                Assert.That(device.MoveAxisStops, Is.EqualTo(isGoto ? stops + 1 : stops), "the mount may take the newer press yet");
            }
            refuse.Set();
            await newer.WaitAsync(Limit);
            if (!landsFirst) {
                await LandAsync();
            }
            await WaitForAsync(() => {
                clock.Advance(TimeSpan.FromSeconds(2));
                svc.CheckLeases();
                return device.MoveAxisStops > stops;
            }, "nothing else stops that motor");
            clock.Advance(TimeSpan.FromSeconds(60));
            svc.CheckLeases();

            Assert.That(device.MoveAxisStops, Is.EqualTo(stops + 1), "taken: once is enough");
        }

        [Test]
        public async Task A_start_that_fails_with_no_answer_after_a_newer_start_stops_nothing() {
            using var device = new FakeTelescopeDevice();
            var (svc, clock) = await ConnectedAsync(device);
            using var _ = svc;
            var (sent, answer) = HangNextStart(device);
            using var __ = answer;
            var start = svc.MoveAxisAsync(0, 1.0, 3000, svc.AbortEpoch, CancellationToken.None);
            await sent.WaitAsync(Limit);

            await SendAsync(svc, device, "start");
            var stops = device.MoveAxisStops;
            answer.Set();
            await Assert.ThatAsync(() => start, Throws.InstanceOf<TimeoutException>());
            for (var i = 0; i < 5; i++) {
                clock.Advance(TimeSpan.FromSeconds(3));
                svc.CheckLeases();
            }

            Assert.That(device.MoveAxisStops, Is.EqualTo(stops), "a MoveAxis 0 now would land on the newer press");
        }

        // A pad press, or Polar Align's motor start, reaches the mount after a GoTo, a park or a Find Home was taken. On some
        // mounts (iOptron) both go on side by side, and a MoveAxis 0 ends the motor only: the axis is stopped, at once.
        [Test]
        public async Task A_start_that_ends_after_a_GoTo_a_park_or_a_Find_Home_is_stopped_at_once(
                [Values("goto", "park", "home")] string move, [Values(null, "stop", "abort")] string? first,
                [Values] bool answered, [Values(null, 3000)] int? leaseMs) {
            using var device = new FakeTelescopeDevice();
            var (svc, clock) = await ConnectedAsync(device);
            using var _ = svc;
            var (sent, answer) = HangNextStart(device, answered);
            using var __ = answer;
            var start = svc.MoveAxisAsync(0, 1.0, leaseMs, CancellationToken.None);
            await sent.WaitAsync(Limit);
            if (first is not null) {
                await SendAsync(svc, device, first);
            }
            await SendAsync(svc, device, move);
            var stops = device.MoveAxisStops;

            answer.Set();
            if (answered) {
                await start;
            } else {
                await Assert.ThatAsync(() => start, Throws.InstanceOf<TimeoutException>());
            }

            Assert.That(device.MoveAxisStops, Is.EqualTo(stops + 1), "the motor runs on under the " + move);
            clock.Advance(TimeSpan.FromSeconds(60));
            svc.CheckLeases();
            Assert.That(device.MoveAxisStops, Is.EqualTo(stops + 1), "taken: once is enough");
        }

        // The safety park takes the mount from Polar Align while its motor start hangs on the link: Polar Align is told that the
        // axis is stopped again, and it is.
        [Test]
        public async Task A_routines_start_that_is_answered_after_a_park_is_stopped_as_it_is_told() {
            using var device = new FakeTelescopeDevice();
            var (svc, _) = await ConnectedAsync(device);
            using var __ = svc;
            var (sent, answer) = HangNextStart(device, answered: true);
            using var ___ = answer;
            var start = svc.MoveAxisAsync(0, 1.0, 3000, svc.AbortEpoch, CancellationToken.None);
            await sent.WaitAsync(Limit);
            await SendAsync(svc, device, "park");
            var stops = device.MoveAxisStops;

            answer.Set();

            await Assert.ThatAsync(() => start, Throws.InvalidOperationException.With.Message.Contains("the axis is stopped again"));
            Assert.That(device.MoveAxisStops, Is.EqualTo(stops + 1));
        }

        // The user disconnects the mount while a pad press hangs on the link: the disconnect's AbortSlew is ahead of it, and no
        // reconnect may follow. The driver that takes the start then takes its stop.
        [Test]
        public async Task A_start_that_ends_after_the_user_disconnected_is_stopped_at_once(
                [Values] bool answered, [Values(null, 1000)] int? leaseMs, [Values] bool released) {
            using var device = new FakeTelescopeDevice();
            var (svc, clock) = await ConnectedAsync(device);
            using var _ = svc;
            var (sent, answer) = HangNextStart(device, answered);
            using var __ = answer;
            var start = svc.MoveAxisAsync(0, 1.0, leaseMs, CancellationToken.None);
            await sent.WaitAsync(Limit);
            if (released) {
                await SendAsync(svc, device, "stop");
            }
            await svc.DisconnectAsync(null, CancellationToken.None);
            await WaitForAsync(() => device.Disposed, "the disconnect never ended");
            var stops = device.MoveAxisStops;

            answer.Set();
            if (answered) {
                await start;
            } else {
                await Assert.ThatAsync(() => start, Throws.InstanceOf<TimeoutException>());
            }

            Assert.That(device.MoveAxisStops, Is.EqualTo(stops + 1), "the motor runs on with nobody to stop it");
            clock.Advance(TimeSpan.FromSeconds(60));
            svc.CheckLeases();
            Assert.That(device.MoveAxisStops, Is.EqualTo(stops + 1), "taken: once is enough");
        }

        // That stop may be lost as any other: it is sent again, for half a minute. After that somebody else may have the mount,
        // and the next connection sends what is still owed.
        [TestCase(3)]
        [TestCase(int.MaxValue)]
        public async Task A_lost_stop_of_a_start_that_ends_after_the_disconnect_is_sent_again_for_a_while(int failures) {
            using var device = new FakeTelescopeDevice();
            var log = new WarningLog();
            var (svc, clock) = await ConnectedAsync(device, log: log);
            using var _ = svc;
            var (sent, answer) = HangNextStart(device, answered: true);
            using var __ = answer;
            var start = svc.MoveAxisAsync(0, 1.0, null, CancellationToken.None);
            await sent.WaitAsync(Limit);
            await svc.DisconnectAsync(null, CancellationToken.None);
            await WaitForAsync(() => device.Disposed, "the disconnect never ended");
            device.OnMoveAxis = (_, rate) => {
                if (rate == 0 && failures-- > 0) {
                    throw new TimeoutException("no answer");
                }
            };

            answer.Set();
            await start;
            Assert.That(device.MoveAxisStops, Is.EqualTo(1));
            var taken = failures < 10;
            for (var i = 0; i < 30; i++) {
                clock.Advance(TimeSpan.FromSeconds(2));
                svc.CheckLeases();
            }

            Assert.That(device.MoveAxisStops, taken ? Is.EqualTo(4) : Is.InRange(10, 20));
            Assert.That(log.Lines.Count(l => l.Contains("the stop is sent again", StringComparison.Ordinal)), Is.EqualTo(1), "said once");
            Assert.That(log.Lines.Count(l => l.Contains("once the mount is connected again", StringComparison.Ordinal)), Is.EqualTo(taken ? 0 : 1));

            device.OnMoveAxis = null;
            var stops = device.MoveAxisStops;
            await ConnectAsync(svc);
            await WaitForAsync(() => svc.GetAsync(CancellationToken.None).Result?.State == EquipmentConnectionState.Connected, "never back");
            svc.CheckLeases();
            Assert.That(device.MoveAxisStops, Is.EqualTo(taken ? stops : stops + 1));
        }

        private sealed class WarningLog : Microsoft.Extensions.Logging.ILogger<TelescopeService> {
            public ConcurrentQueue<string> Lines { get; } = new();
            public IDisposable? BeginScope<TState>(TState state) where TState : notnull => null;
            public bool IsEnabled(Microsoft.Extensions.Logging.LogLevel logLevel) => true;
            /// <summary>A line that holds this cannot be written: the log throws.</summary>
            public string? Broken { get; set; }
            public void Log<TState>(Microsoft.Extensions.Logging.LogLevel logLevel, Microsoft.Extensions.Logging.EventId eventId,
                    TState state, Exception? exception, Func<TState, Exception?, string> formatter) {
                var line = formatter(state, exception);
                Lines.Enqueue(line);
                if (Broken is { } broken && line.Contains(broken, StringComparison.Ordinal)) {
                    throw new System.IO.IOException("the disk is full");
                }
            }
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

        // Each refresh asks the mount whether it is there, and three misses drop the connection: the retries of a stop in a
        // short outage must not use them up, or the mount is gone (and its position unverified) when the link is back.
        [Test]
        public async Task A_stop_that_failed_does_not_ask_whether_the_mount_is_still_there() {
            using var device = new FakeTelescopeDevice();
            var (svc, clock) = await ConnectedAsync(device, refreshMs: 60_000); // only a refresh that something asks for
            using var _ = svc;
            await svc.MoveAxisAsync(0, 1.0, 1000, CancellationToken.None);
            await Task.Delay(200); // the start's own read-back
            device.Answers = false;
            device.OnMoveAxis = (_, _) => throw new TimeoutException("no answer");

            for (var i = 0; i < 5; i++) {
                clock.Advance(TimeSpan.FromSeconds(2));
                svc.CheckLeases();
                await Task.Delay(50);
            }
            var misses = device.FailedProbes;
            (device.Answers, device.OnMoveAxis) = (true, null);
            clock.Advance(TimeSpan.FromSeconds(2));
            svc.CheckLeases();

            Assert.That(misses, Is.Zero);
            Assert.That(device.MoveAxisStops, Is.EqualTo(6), "taken as soon as the link is back");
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

        // The stop that goes out before the move gets no answer either: the motor may run on under the move.
        [TestCase("goto")]
        [TestCase("park")]
        [TestCase("home")]
        public async Task An_owed_stop_outlives_a_move_the_mount_took(string move) {
            using var device = new FakeTelescopeDevice();
            var (svc, clock) = await ConnectedAsync(device);
            using var _ = svc;
            await svc.MoveAxisAsync(0, 1.0, 1000, CancellationToken.None);
            device.OnMoveAxis = (_, _) => throw new TimeoutException("no answer");
            await SendAsync(svc, device, move);
            Assert.That(device.MoveAxisStops, Is.EqualTo(1), "before the move");
            device.OnMoveAxis = null;

            await WaitForAsync(() => {
                clock.Advance(TimeSpan.FromSeconds(2));
                svc.CheckLeases();
                return device.MoveAxisStops > 1;
            }, "the stop was forgotten");
            clock.Advance(TimeSpan.FromSeconds(60));
            svc.CheckLeases();

            Assert.That(device.MoveAxisStops, Is.EqualTo(2), "taken: once is enough");
        }

        [Test]
        public async Task An_owed_stop_is_dropped_once_a_newer_start_went_out() {
            using var device = new FakeTelescopeDevice();
            var (svc, clock) = await ConnectedAsync(device);
            using var _ = svc;
            await svc.MoveAxisAsync(0, 1.0, 1000, CancellationToken.None);
            device.OnMoveAxis = (_, _) => throw new TimeoutException("no answer");
            clock.Advance(TimeSpan.FromSeconds(1.1));
            svc.CheckLeases();
            device.OnMoveAxis = null;

            await SendAsync(svc, device, "start");
            var stops = device.MoveAxisStops;
            clock.Advance(TimeSpan.FromSeconds(60));
            svc.CheckLeases();

            Assert.That(device.MoveAxisStops, Is.EqualTo(stops), "a MoveAxis 0 now would stop the newer press");
        }

        // A GoTo does not end a motor's own move on every mount (an iOptron goes on with both), and the user may never have let
        // go of the pad, or its stop was lost: the motor is stopped first. First, as some drivers drop a move for a later stop.
        [Test]
        public async Task A_motor_that_may_run_is_stopped_before_a_move_goes_out(
                [Values("goto", "park", "home")] string move, [Values(null, 1000)] int? leaseMs, [Values] bool stopLost) {
            using var device = new FakeTelescopeDevice { TrackingOn = false };
            var (svc, clock) = await ConnectedAsync(device);
            using var _ = svc;
            await svc.MoveAxisAsync(0, 1.0, leaseMs, CancellationToken.None);
            if (stopLost) {
                device.OnMoveAxis = (_, _) => throw new TimeoutException("no answer");
                await Assert.ThatAsync(() => SendAsync(svc, device, "stop"), Throws.InstanceOf<TimeoutException>());
            }
            var order = new ConcurrentQueue<string>();
            device.OnMoveAxis = (axis, rate) => order.Enqueue($"axis {axis} at {rate}");
            device.OnTrackingWrite = on => order.Enqueue("tracking " + on);
            (device.OnPark, device.OnFindHome, device.OnSlew) = (() => order.Enqueue(move), () => order.Enqueue(move), (_, _) => order.Enqueue(move));

            await SendAsync(svc, device, move);
            await WaitForAsync(() => order.Contains(move), "no move");
            clock.Advance(TimeSpan.FromSeconds(60));
            svc.CheckLeases();

            Assert.That(order, Is.EqualTo(move == "home" ? new[] { "axis 0 at 0", move } : ["axis 0 at 0", "tracking True", move]));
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
            device.OnMoveAxis = (_, _) => Refuse(); // also the stop that goes out before a GoTo
            device.OnSlew = (_, _) => Refuse();

            if (refused == "goto") {
                await SendAsync(svc, device, refused);
            } else {
                await Assert.ThatAsync(() => SendAsync(svc, device, refused), Throws.InstanceOf<ASCOM.DriverException>());
            }
            device.OnMoveAxis = null;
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

        // The user drags the pad to another speed and the driver replaced that command before it reached the mount: the motor
        // runs on as before, and so does what was to stop it (its lease, or the stop it is owed).
        [TestCase(false)]
        [TestCase(true)]
        public async Task A_start_the_driver_superseded_leaves_the_axis_its_lease_or_its_owed_stop(bool stopOwed) {
            using var device = new FakeTelescopeDevice();
            var (svc, clock) = await ConnectedAsync(device);
            using var _ = svc;
            await svc.MoveAxisAsync(0, 1.0, 1000, CancellationToken.None);
            if (stopOwed) {
                device.OnMoveAxis = (_, _) => throw new TimeoutException("no answer");
                clock.Advance(TimeSpan.FromSeconds(1.1));
                svc.CheckLeases();
            }
            device.OnMoveAxis = (_, rate) => {
                if (rate != 0) {
                    throw new ASCOM.DriverException("Motion superseded before dispatch");
                }
            };
            var stops = device.MoveAxisStops;

            await svc.MoveAxisAsync(0, 2.0, 1000, CancellationToken.None);
            clock.Advance(TimeSpan.FromSeconds(2));
            svc.CheckLeases();
            clock.Advance(TimeSpan.FromSeconds(60));
            svc.CheckLeases();

            Assert.That(device.MoveAxisStops, Is.EqualTo(stops + 1), "stopped, and once");
        }

        /// <summary>Both axes turn and both leases ran out: the RA axis's stop is on its way and hangs until the test sets
        /// <c>Answer</c>. <c>Sent</c> holds what went out to the Dec axis from here on.</summary>
        private static async Task<(Task Checking, ManualResetEventSlim Answer, ConcurrentQueue<double> Sent)> HangTheFirstOfTwoLeaseStopsAsync(
                TelescopeService svc, FakeTelescopeDevice device, ManualMountClock clock, bool stopFails = false) {
            await svc.MoveAxisAsync(0, 1.0, 1000, CancellationToken.None);
            await svc.MoveAxisAsync(1, 1.0, 1000, CancellationToken.None);
            var hung = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
            var answer = new ManualResetEventSlim();
            var sent = new ConcurrentQueue<double>();
            device.OnMoveAxis = (axis, rate) => {
                if (axis == 1) {
                    sent.Enqueue(rate);
                } else if (rate == 0 && hung.TrySetResult()) {
                    answer.Wait(Limit);
                    if (stopFails) {
                        throw new TimeoutException("no answer");
                    }
                }
            };
            clock.Advance(TimeSpan.FromSeconds(1.1));
            var checking = Task.Run(svc.CheckLeases);
            await hung.Task.WaitAsync(Limit);
            return (checking, answer, sent);
        }

        [Test]
        public async Task A_lease_stop_that_waits_behind_the_other_axiss_is_not_sent_once_the_pad_moves_its_axis_again() {
            using var device = new FakeTelescopeDevice();
            var (svc, clock) = await ConnectedAsync(device);
            using var _ = svc;
            var (checking, answer, sent) = await HangTheFirstOfTwoLeaseStopsAsync(svc, device, clock);
            using var __ = answer;

            await svc.MoveAxisAsync(1, 2.0, 1000, CancellationToken.None);
            answer.Set();
            await checking.WaitAsync(Limit);
            Assert.That(string.Join(" ", sent), Is.EqualTo("2"), "the old stop would end the new press");

            clock.Advance(TimeSpan.FromSeconds(1.1));
            svc.CheckLeases();
            Assert.That(string.Join(" ", sent), Is.EqualTo("2 0"), "the new press has its own lease");
        }

        [Test]
        public async Task A_park_waits_for_the_lease_stops_on_their_way_and_none_lands_on_it() {
            using var device = new FakeTelescopeDevice();
            var (svc, clock) = await ConnectedAsync(device);
            using var _ = svc;
            var (checking, answer, _) = await HangTheFirstOfTwoLeaseStopsAsync(svc, device, clock);
            using var __ = answer;
            var stopsAtPark = -1;
            device.OnPark = () => stopsAtPark = device.MoveAxisStops;

            await svc.ParkAsync(new ParkRequestDto(), null, CancellationToken.None);
            await Task.Delay(300); // the park's own checks; it waits for the stop by then
            Assert.That(device.Parks, Is.Zero, "the stop on its way goes first");
            answer.Set();
            await checking.WaitAsync(Limit);
            await WaitForAsync(() => stopsAtPark >= 0, "no park");
            clock.Advance(TimeSpan.FromSeconds(10));
            svc.CheckLeases();

            Assert.That(device.MoveAxisStops, Is.EqualTo(stopsAtPark), "a stop after the park would end it");
        }

        // A lease's stop fails, or waits its turn, while a newer move is on its way, and the mount refuses that move: the motor
        // still runs, and the stop is still owed.
        [TestCase(0)]
        [TestCase(1)]
        public async Task A_lease_stop_that_gave_way_to_a_move_the_mount_refused_is_sent_after_all(int axis) {
            using var device = new FakeTelescopeDevice();
            var (svc, clock) = await ConnectedAsync(device);
            using var _ = svc;
            var (checking, answer, _) = await HangTheFirstOfTwoLeaseStopsAsync(svc, device, clock, stopFails: true);
            using var __ = answer;
            var hook = device.OnMoveAxis;
            device.OnMoveAxis = (_, _) => throw new ASCOM.DriverException("Mount communications compromised");
            await Assert.ThatAsync(() => svc.MoveAxisAsync(axis, 2.0, 1000, CancellationToken.None), Throws.InstanceOf<ASCOM.DriverException>());
            device.OnMoveAxis = hook;
            answer.Set();
            await checking.WaitAsync(Limit);
            var stopped = new ConcurrentQueue<int>();
            device.OnMoveAxis = (a, rate) => {
                if (rate == 0) {
                    stopped.Enqueue(a);
                }
            };

            for (var i = 0; i < 3; i++) {
                clock.Advance(TimeSpan.FromSeconds(2));
                svc.CheckLeases();
            }

            Assert.That(stopped, Has.Member(axis), "nothing else stops that motor");
            Assert.That(stopped, Is.Unique, "each is taken once");
        }

        // The user sends a move while an owed stop hangs on the link, and presses Stop Mount while that move waits behind it.
        [TestCase("park")]
        [TestCase("home")]
        [TestCase("goto")]
        [TestCase("plan's goto")]
        [TestCase("plan's park")]
        [TestCase("plan's home")]
        public async Task A_Stop_Mount_pressed_while_a_move_waits_for_a_lease_stop_drops_the_move(string move) {
            using var device = new FakeTelescopeDevice { TrackingOn = false };
            var (svc, clock) = await ConnectedAsync(device);
            using var _ = svc;
            var (checking, answer, _) = await HangTheFirstOfTwoLeaseStopsAsync(svc, device, clock);
            using var __ = answer;

            var plan = await AskForAsync(svc, move);
            await Task.Delay(400); // the move's own checks; it waits for the stop by then
            Assert.That(device.Parks + device.Homes + device.Slews, Is.Zero, "the stop on its way goes first");
            await svc.AbortSlewAsync(CancellationToken.None);
            answer.Set();
            await checking.WaitAsync(Limit);
            if (plan is not null) {
                await Assert.ThatAsync(() => plan.WaitAsync(Limit), Throws.InstanceOf<MountStoppedException>(), "the plan's step fails: the mount was stopped");
            }
            await Task.Delay(300);

            Assert.That(device.Parks + device.Homes + device.Slews, Is.Zero, "the mount was stopped after the move was sent");
            Assert.That(device.Aborts, Is.EqualTo(1));
            Assert.That(device.TrackingOn, Is.False, "tracking is as the stop left it");
        }

        /// <summary>Asks for a move the user's way; a plan's own is returned, still under way.</summary>
        private static async Task<Task?> AskForAsync(TelescopeService svc, string move) {
            switch (move) {
                case "park": await svc.ParkAsync(new ParkRequestDto(), null, CancellationToken.None); return null;
                case "home": await svc.FindHomeAsync(null, CancellationToken.None); return null;
                case "goto": await svc.SlewAsync(new SlewRequestDto(6.0, 40.0), null, CancellationToken.None); return null;
                case "plan's park": return svc.ParkTelescope(new Progress<ApplicationStatus>(), MoveAsker.Session, CancellationToken.None);
                case "plan's home": return svc.FindHome(new Progress<ApplicationStatus>(), MoveAsker.Session, CancellationToken.None);
                default: return svc.SlewToCoordinatesAsync(new Coordinates(Angle.ByHours(6.0), Angle.ByDegree(40.0), Epoch.JNOW), MoveAsker.Session, CancellationToken.None);
            }
        }

        // A GoTo and a park turn tracking on first. On a slow link that read and that write take seconds, and the user presses
        // Stop Mount meanwhile: the move must not follow the stop, and tracking stays as the stop left it.
        [Test]
        public async Task A_Stop_Mount_pressed_while_a_move_turns_tracking_on_drops_the_move(
                [Values("goto", "park", "plan's goto", "plan's park")] string move, [Values] bool onTheWrite) {
            using var device = new FakeTelescopeDevice { TrackingOn = false };
            var (svc, _) = await ConnectedAsync(device, refreshMs: 60_000); // no read of the refresh in between
            using var __ = svc;
            using var reached = new ManualResetEventSlim();
            using var answer = new ManualResetEventSlim();
            void Hold() {
                reached.Set();
                answer.Wait(Limit);
            }
            if (onTheWrite) {
                device.OnTrackingWrite = on => { if (on) { Hold(); } };
            } else {
                device.OnRead = what => { if (what == "tracking" && !reached.IsSet) { Hold(); } };
            }

            var plan = await AskForAsync(svc, move);
            await WaitForAsync(() => reached.IsSet, "tracking was never asked for");
            var stop = svc.AbortSlewAsync(CancellationToken.None);
            await WaitForAsync(() => device.Aborts == 1, "the stop waits for nothing");
            answer.Set();
            await stop.WaitAsync(Limit);
            if (plan is not null) {
                await Assert.ThatAsync(() => plan.WaitAsync(Limit), Throws.InstanceOf<MountStoppedException>(), "the plan's step fails: the mount was stopped");
            }
            await Task.Delay(300);

            Assert.That(device.Parks + device.Slews, Is.Zero, "the move undid the stop");
            Assert.That(device.TrackingOn, Is.False, "tracking is as the stop left it");
        }

        // The move is on its way to the mount when the stop overtakes it: the mount takes the stop first, and would then move. So it
        // may when the move gets no answer.
        [Test]
        public async Task A_stop_that_overtakes_a_move_on_its_way_is_sent_again_after_it(
                [Values("goto", "park", "home", "plan's goto", "plan's park", "plan's home")] string move, [Values] bool answered) {
            using var device = new FakeTelescopeDevice();
            var (svc, _) = await ConnectedAsync(device);
            using var __ = svc;
            using var reached = new ManualResetEventSlim();
            using var answer = new ManualResetEventSlim();
            void Hold() {
                reached.Set();
                answer.Wait(Limit);
                if (!answered) {
                    throw new TimeoutException("no answer");
                }
            }
            (device.OnPark, device.OnFindHome, device.OnSlew) = (Hold, Hold, (_, _) => Hold());

            var plan = await AskForAsync(svc, move);
            await WaitForAsync(() => reached.IsSet, "the move never went out");
            await svc.AbortSlewAsync(CancellationToken.None).WaitAsync(Limit);
            var before = device.Aborts;
            answer.Set();
            await WaitForAsync(() => device.Aborts > before, "the mount moves on after the stop");
            await Task.Delay(200);

            Assert.That((before, device.Aborts), Is.EqualTo((1, 2)), "once more, after the move");
            await svc.DisconnectAsync(null, CancellationToken.None);
            if (plan is not null) {
                await Assert.ThatAsync(() => plan.WaitAsync(Limit), Throws.InstanceOf<SequenceEntityFailedException>());
            }
        }

        // The same, but the user sent a GoTo after that stop: the second stop would end the newer move.
        [Test]
        public async Task A_park_that_a_stop_overtook_does_not_stop_the_GoTo_sent_after_that_stop() {
            using var device = new FakeTelescopeDevice();
            var (svc, _) = await ConnectedAsync(device);
            using var __ = svc;
            using var answer = new ManualResetEventSlim();
            device.OnPark = () => answer.Wait(Limit);

            await svc.ParkAsync(new ParkRequestDto(), null, CancellationToken.None);
            await WaitForAsync(() => device.Parks == 1, "no park");
            await svc.AbortSlewAsync(CancellationToken.None).WaitAsync(Limit);
            await svc.SlewAsync(new SlewRequestDto(6.0, 40.0), null, CancellationToken.None);
            await WaitForAsync(() => device.Slews == 1, "no GoTo");
            answer.Set();
            await Task.Delay(300);

            Assert.That(device.Aborts, Is.EqualTo(1));
        }

        // The user presses Stop Mount while a GoTo is on its way, then Park, and the park fails: the mount moves on after the
        // stop. The GoTo is stopped again, whichever of the two is answered first. While the park may still be taken, it waits.
        [Test]
        public async Task A_GoTo_a_stop_overtook_is_stopped_again_when_the_park_after_that_stop_fails(
                [Values("park", "home")] string move, [Values] bool moveFailsFirst) {
            using var device = new FakeTelescopeDevice();
            var (svc, _) = await ConnectedAsync(device);
            using var __ = svc;
            using var gotoAnswer = new ManualResetEventSlim();
            using var reached = new ManualResetEventSlim();
            using var moveAnswer = new ManualResetEventSlim();
            device.OnSlew = (_, _) => gotoAnswer.Wait(Limit);
            void Fail() {
                reached.Set();
                moveAnswer.Wait(Limit);
                throw new ASCOM.DriverException("Mount communications compromised");
            }
            (device.OnPark, device.OnFindHome) = (Fail, Fail);

            await svc.SlewAsync(new SlewRequestDto(6.0, 40.0), null, CancellationToken.None);
            await WaitForAsync(() => device.Slews == 1, "no GoTo");
            await svc.AbortSlewAsync(CancellationToken.None).WaitAsync(Limit);
            await AskForAsync(svc, move);
            await WaitForAsync(() => reached.IsSet, "the move never went out");
            (moveFailsFirst ? moveAnswer : gotoAnswer).Set();
            await Task.Delay(200);
            var early = device.Aborts;
            (moveFailsFirst ? gotoAnswer : moveAnswer).Set();

            await WaitForAsync(() => device.Aborts == 2, "the GoTo runs on after the stop");
            Assert.That(early, Is.EqualTo(1), "the other move could still be taken");
        }

        /// <summary>A GoTo, park or Find Home that Stop Mount overtook has landed, and the second abort behind it failed
        /// (<paramref name="answer"/>), as every further one does until the test clears <c>OnAbort</c>.</summary>
        private static async Task RaceAStopWhoseSecondAbortFailsAsync(TelescopeService svc, FakeTelescopeDevice device, string move, Exception answer) {
            using var reached = new ManualResetEventSlim();
            using var landed = new ManualResetEventSlim();
            void Hold() {
                reached.Set();
                landed.Wait(Limit);
            }
            (device.OnPark, device.OnFindHome, device.OnSlew) = (Hold, Hold, (_, _) => Hold());
            await AskForAsync(svc, move);
            await WaitForAsync(() => reached.IsSet, "the move never went out");
            await svc.AbortSlewAsync(CancellationToken.None).WaitAsync(Limit);
            device.OnAbort = () => throw answer;
            landed.Set();
            await WaitForAsync(() => device.Aborts == 2, "no second abort");
            (device.OnPark, device.OnFindHome, device.OnSlew) = (null, null, null);
            await WaitForAsync(() => svc.OwedAbortDue != DateTimeOffset.MaxValue, "the second abort never ended");
        }

        [Test]
        public async Task A_second_abort_the_mount_did_not_take_is_sent_again_until_it_takes_one(
                [Values("goto", "park", "home")] string move, [Values] bool refused) {
            using var device = new FakeTelescopeDevice();
            var (svc, clock) = await ConnectedAsync(device);
            using var _ = svc;
            await RaceAStopWhoseSecondAbortFailsAsync(svc, device, move,
                refused ? new ASCOM.DriverException("Mount communications compromised") : new TimeoutException("no answer"));

            for (var again = 3; again <= 4; again++) {
                clock.Advance(TimeSpan.FromSeconds(0.9));
                svc.CheckLeases();
                Assert.That(device.Aborts, Is.EqualTo(again - 1), "not at once");
                clock.Advance(TimeSpan.FromSeconds(1.1));
                svc.CheckLeases();
                Assert.That(device.Aborts, Is.EqualTo(again), "2 s later at most");
            }
            device.OnAbort = null;
            clock.Advance(TimeSpan.FromSeconds(2));
            svc.CheckLeases();
            clock.Advance(TimeSpan.FromSeconds(60));
            svc.CheckLeases();

            Assert.That(device.Aborts, Is.EqualTo(5), "the fifth was taken: nothing is owed any more");
        }

        // Whatever goes wrong as that abort is sent again, here the log: a move that waits for it goes out, and not only after the bound.
        [Test]
        public async Task An_owed_abort_that_breaks_off_holds_no_later_move_up() {
            using var device = new FakeTelescopeDevice();
            var log = new WarningLog();
            var (svc, clock) = await ConnectedAsync(device, log: log);
            using var _ = svc;
            svc.ReAbortWaitBound = TimeSpan.FromMinutes(10);
            await RaceAStopWhoseSecondAbortFailsAsync(svc, device, "goto", new TimeoutException("no answer"));
            device.OnAbort = null;
            log.Broken = "is aborted again";
            clock.Advance(TimeSpan.FromSeconds(2));
            Assert.Throws<System.IO.IOException>(svc.CheckLeases);
            log.Broken = null;

            await svc.SlewAsync(new SlewRequestDto(7.0, 40.0), null, CancellationToken.None);

            await WaitForAsync(() => device.Slews == 2, "the GoTo waits for an abort that is over");
        }

        [TestCase("a newer GoTo")]
        [TestCase("Stop Mount")]
        [TestCase("a parked mount")]
        [TestCase("a disconnect")]
        public async Task An_owed_second_abort_is_dropped_once_something_settled_it(string by) {
            using var device = new FakeTelescopeDevice();
            var (svc, clock) = await ConnectedAsync(device);
            using var _ = svc;
            await RaceAStopWhoseSecondAbortFailsAsync(svc, device, "goto", new TimeoutException("no answer"));
            device.OnAbort = null;

            switch (by) {
                case "a newer GoTo":
                    await svc.SlewAsync(new SlewRequestDto(7.0, 40.0), null, CancellationToken.None);
                    await WaitForAsync(() => device.Slews == 2 && svc.OwedAbortDue is null, "no GoTo");
                    break;
                case "Stop Mount":
                    await svc.AbortSlewAsync(CancellationToken.None);
                    break;
                case "a parked mount":
                    device.OnAbort = () => throw new ASCOM.ParkedException("parked");
                    clock.Advance(TimeSpan.FromSeconds(2));
                    svc.CheckLeases();
                    break;
                default:
                    await svc.DisconnectAsync(null, CancellationToken.None);
                    await ConnectAsync(svc);
                    await WaitForAsync(() => svc.GetAsync(CancellationToken.None).Result?.State == EquipmentConnectionState.Connected, "never back");
                    break;
            }
            var aborts = device.Aborts;
            clock.Advance(TimeSpan.FromSeconds(60));
            svc.CheckLeases();

            Assert.That(device.Aborts, Is.EqualTo(aborts), "an AbortSlew now would stop what came after");
        }

        /// <summary>The mount slews, parks or looks for Home, Ara has read that it moves, and the user's stop gets no answer.</summary>
        private static async Task LoseAStopWhileItMovesAsync(TelescopeService svc, FakeTelescopeDevice device, string move, string stop) {
            device.IsSlewing = true;
            await SendAsync(svc, device, move);
            await WaitForAsync(() => svc.GetAsync(CancellationToken.None).Result?.Runtime?.State == "slewing", "never seen moving");
            device.OnAbort = () => throw new TimeoutException("no answer");
            await Assert.ThatAsync(() => SendAsync(svc, device, stop), Throws.InstanceOf<TimeoutException>(), "the user is told");
        }

        // The user (or Emergency Stop, or a safety reaction) stops a mount that moves by itself, and that stop is lost: it is sent
        // again, with nobody at the phone, until the mount takes one.
        [Test]
        public async Task A_stop_that_is_lost_while_the_mount_slews_parks_or_finds_Home_is_sent_again_until_it_takes_one(
                [Values("goto", "park", "home")] string move) {
            using var device = new FakeTelescopeDevice();
            var (svc, clock) = await ConnectedAsync(device);
            using var _ = svc;
            await LoseAStopWhileItMovesAsync(svc, device, move, "abort");
            var counted = svc.AbortEpoch;

            for (var again = 2; again <= 3; again++) {
                clock.Advance(TimeSpan.FromSeconds(0.9));
                svc.CheckLeases();
                Assert.That(device.Aborts, Is.EqualTo(again - 1), "not at once");
                clock.Advance(TimeSpan.FromSeconds(1.1));
                svc.CheckLeases();
                Assert.That(device.Aborts, Is.EqualTo(again), "2 s later at most");
            }
            device.OnAbort = null;
            clock.Advance(TimeSpan.FromSeconds(2));
            svc.CheckLeases();
            clock.Advance(TimeSpan.FromSeconds(60));
            svc.CheckLeases();

            Assert.That(device.Aborts, Is.EqualTo(4), "the fourth was taken: nothing is owed any more");
            Assert.That(svc.AbortEpoch, Is.EqualTo(counted), "it is one stop");
        }

        // The link fails several times in a row: the stop of an arrow's motor, then the user's Stop of the move that went out
        // after it. MoveAxis 0 ends that motor and not the move on most mounts, so both stops are sent again, and neither waits
        // for the mount to take the other. A GoTo that got no answer may run too.
        [Test]
        public async Task A_lost_stop_of_a_move_and_the_stop_a_motor_is_owed_are_both_sent_again(
                [Values("goto", "goto with no answer", "park", "home")] string move) {
            using var device = new FakeTelescopeDevice();
            var (svc, clock) = await ConnectedAsync(device);
            using var _ = svc;
            await AskAsync(svc, 0);
            device.OnMoveAxis = (_, _) => throw new TimeoutException("no answer");
            if (move == "goto with no answer") {
                device.OnSlew = (_, _) => throw new TimeoutException("no answer");
            }
            await LoseAStopWhileItMovesAsync(svc, device, move.Split(' ')[0], "abort");
            var motorStops = device.MoveAxisStops;

            clock.Advance(TimeSpan.FromSeconds(2));
            svc.CheckLeases();
            Assert.That(device.Aborts, Is.EqualTo(2), "the move is stopped again");
            Assert.That(device.MoveAxisStops, Is.EqualTo(motorStops + 1), "and so is the motor, though the mount did not take the AbortSlew");

            device.OnMoveAxis = null;
            clock.Advance(TimeSpan.FromSeconds(2));
            svc.CheckLeases();
            Assert.That(svc.Lease.Any, Is.False, "the motor's stop was taken");
            Assert.That(device.Aborts, Is.EqualTo(3), "the move still runs");

            device.OnAbort = null;
            clock.Advance(TimeSpan.FromSeconds(2));
            svc.CheckLeases();
            clock.Advance(TimeSpan.FromSeconds(60));
            svc.CheckLeases();
            Assert.That(device.Aborts, Is.EqualTo(4), "the fourth was taken: nothing is owed any more");
            Assert.That(device.MoveAxisStops, Is.EqualTo(motorStops + 2));
        }

        // The user presses an arrow while the repeated AbortSlew hangs: that press is newer than the motor's stop the AbortSlew
        // failed to be, so no MoveAxis 0 goes out behind it.
        [Test]
        public async Task A_press_while_a_lost_stop_goes_out_again_is_not_ended_by_the_motors_older_stop() {
            using var device = new FakeTelescopeDevice();
            var (svc, clock) = await ConnectedAsync(device);
            using var _ = svc;
            await AskAsync(svc, 0);
            device.OnMoveAxis = (_, _) => throw new TimeoutException("no answer");
            await LoseAStopWhileItMovesAsync(svc, device, "goto", "abort");
            using var answer = new ManualResetEventSlim();
            device.OnAbort = () => {
                answer.Wait(Limit);
                throw new TimeoutException("no answer");
            };
            clock.Advance(TimeSpan.FromSeconds(2));
            var checking = Task.Run(svc.CheckLeases);
            await WaitForAsync(() => device.Aborts == 2, "not sent again");

            device.OnMoveAxis = null;
            await LetGoAsync(svc, 0);
            await AskAsync(svc, 0);
            var stops = device.MoveAxisStops;
            answer.Set();
            await checking.WaitAsync(Limit);

            Assert.That(device.MoveAxisStops, Is.EqualTo(stops));
            Assert.That(svc.OwedAbortDue, Is.Not.Null, "the GoTo's own stop is still owed");
        }

        // Sent only while it is wanted: an AbortSlew that lands later can end the tracking or the move that came after it.
        [TestCase("the mount stands")]
        [TestCase("a newer GoTo")]
        [TestCase("a parked mount")]
        [TestCase("polar align's stop")]
        public async Task A_lost_stop_is_not_sent_again_once_it_is_not_wanted(string by) {
            using var device = new FakeTelescopeDevice();
            var (svc, clock) = await ConnectedAsync(device);
            using var _ = svc;
            // Polar Align watches the mount itself, and sends its own stop again.
            await LoseAStopWhileItMovesAsync(svc, device, "park", by == "polar align's stop" ? by : "abort");
            Assert.That(svc.OwedAbortDue is null, Is.EqualTo(by == "polar align's stop"), "what is owed");
            device.OnAbort = null;

            switch (by) {
                case "the mount stands":
                    device.IsSlewing = false;
                    clock.Advance(TimeSpan.FromMinutes(1)); // since the connect
                    await WatchForAsync(device, clock, 16);
                    Assert.That(svc.OwedAbortDue, Is.Null, "still owed to a mount that stands");
                    break;
                case "a newer GoTo":
                    await svc.SlewAsync(new SlewRequestDto(7.0, 40.0), null, CancellationToken.None);
                    await WaitForAsync(() => device.Slews == 1 && svc.OwedAbortDue is null, "no GoTo");
                    break;
                case "a parked mount":
                    device.OnAbort = () => throw new ASCOM.ParkedException("parked");
                    clock.Advance(TimeSpan.FromSeconds(2));
                    svc.CheckLeases();
                    break;
            }
            var aborts = device.Aborts;
            clock.Advance(TimeSpan.FromSeconds(60));
            svc.CheckLeases();

            Assert.That(device.Aborts, Is.EqualTo(aborts));
        }

        // The stop hangs for longer than a park waits for it, and the mount takes the park: the stop that then fails is the older one.
        [Test]
        public async Task A_stop_that_fails_after_a_newer_move_was_taken_is_not_sent_again() {
            using var device = new FakeTelescopeDevice { IsSlewing = true };
            var (svc, clock) = await ConnectedAsync(device);
            using var _ = svc;
            svc.ReAbortWaitBound = TimeSpan.FromMilliseconds(100);
            using var answer = new ManualResetEventSlim();
            device.OnAbort = () => {
                answer.Wait(Limit);
                throw new TimeoutException("no answer");
            };

            var stop = svc.AbortSlewAsync(CancellationToken.None);
            await WaitForAsync(() => device.Aborts == 1, "no stop");
            await SendAsync(svc, device, "park");
            answer.Set();
            await Assert.ThatAsync(() => stop.WaitAsync(Limit), Throws.InstanceOf<TimeoutException>());
            device.OnAbort = null;
            clock.Advance(TimeSpan.FromSeconds(60));
            svc.CheckLeases();

            Assert.That(device.Aborts, Is.EqualTo(1), "it would stop the park");
        }

        // Nobody else stops the stalled slew when the watchdog's stop is lost.
        [Test]
        public async Task The_watchdogs_stop_is_sent_again_until_the_mount_takes_it() {
            using var device = new FakeTelescopeDevice();
            var (svc, clock) = await ConnectedAsync(device);
            using var _ = svc;
            device.OnAbort = () => throw new TimeoutException("no answer");

            svc.StopSlew();
            await WaitForAsync(() => device.Aborts == 1 && svc.OwedAbortDue != DateTimeOffset.MaxValue, "no stop");
            device.OnAbort = null;
            clock.Advance(TimeSpan.FromSeconds(2));
            svc.CheckLeases();
            clock.Advance(TimeSpan.FromSeconds(60));
            svc.CheckLeases();

            Assert.That(device.Aborts, Is.EqualTo(2), "sent again once, and taken");
            Assert.That(svc.AbortEpoch, Is.EqualTo(1), "one stop");
        }

        // The flip watchdog stops a stalled slew without waiting, and its park follows at once: that stop is older than the park.
        // It neither drops the park nor lands on it.
        [Test]
        public async Task The_watchdogs_stop_goes_out_before_the_park_that_follows_it_and_does_not_drop_it() {
            using var device = new FakeTelescopeDevice { ReportsArrival = true };
            var (svc, _) = await ConnectedAsync(device);
            using var __ = svc;
            using var answer = new ManualResetEventSlim();
            device.OnAbort = () => answer.Wait(Limit);

            svc.StopSlew();
            var counted = svc.AbortEpoch;
            var park = svc.ParkTelescope(new Progress<ApplicationStatus>(), MoveAsker.MeridianFlip, CancellationToken.None);
            await Task.Delay(300);
            var early = device.Parks;
            answer.Set();

            Assert.That(await park.WaitAsync(Limit), Is.True);
            Assert.That(counted, Is.EqualTo(1), "counted before StopSlew returns");
            Assert.That(early, Is.Zero, "the stop on its way goes first");
            Assert.That((device.Aborts, device.Parks), Is.EqualTo((1, 1)));
        }

        // The move never reached the mount, or nobody can say whether it did: the motor may still run, and its stop is still owed.
        [Test]
        public async Task An_owed_stop_outlives_a_move_that_failed(
                [Values("park", "home", "goto")] string move, [Values("refused connection", "no answer")] string fault) {
            using var device = new FakeTelescopeDevice();
            var (svc, clock) = await ConnectedAsync(device);
            using var _ = svc;
            await svc.MoveAxisAsync(0, 1.0, 1000, CancellationToken.None);
            device.OnMoveAxis = (_, _) => throw new TimeoutException("no answer");
            clock.Advance(TimeSpan.FromSeconds(1.1));
            svc.CheckLeases();
            Exception failure = fault == "no answer" ? new TimeoutException(fault)
                : new System.Net.Sockets.SocketException((int)System.Net.Sockets.SocketError.ConnectionRefused);
            (device.ParkThrows, device.FindHomeThrows, device.OnSlew) = (failure, failure, (_, _) => throw failure);

            await SendAsync(svc, device, move); // the stop that goes out before it is not taken either
            device.OnMoveAxis = null;
            var stops = device.MoveAxisStops;
            await WaitForAsync(() => {
                clock.Advance(TimeSpan.FromSeconds(2));
                svc.CheckLeases();
                return device.MoveAxisStops > stops;
            }, "the stop was forgotten");
            clock.Advance(TimeSpan.FromSeconds(60));
            svc.CheckLeases();

            Assert.That(device.MoveAxisStops, Is.EqualTo(stops + 1), "sent once, and taken");
        }

        // The daemon's cache still says what it read at the connect; Polar Align waits for what it just told the mount.
        [Test]
        public async Task ReadTrackingNow_asks_the_driver_and_not_the_cache() {
            using var device = new FakeTelescopeDevice();
            var (svc, _) = await ConnectedAsync(device, refreshMs: 60_000);
            using var __ = svc;
            (device.TrackingOn, device.IsSlewing) = (false, true);

            Assert.That(svc.GetInfo().TrackingEnabled, Is.True, "the cache");
            Assert.That(await svc.ReadTrackingNowAsync(CancellationToken.None).WaitAsync(Limit), Is.EqualTo(((bool?)false, (bool?)true)));
            device.SlewingReadFails = true;
            Assert.That(await svc.ReadTrackingNowAsync(CancellationToken.None).WaitAsync(Limit), Is.EqualTo(((bool?)false, (bool?)null)), "a failed read is unknown");
        }

        [Test]
        public async Task ReadAtHomeNow_asks_the_driver_and_not_the_cache() {
            using var device = new FakeTelescopeDevice();
            var (svc, _) = await ConnectedAsync(device, refreshMs: 60_000);
            using var __ = svc;
            device.ReportsAtHome = true;

            Assert.That(svc.GetInfo().AtHome, Is.False, "the cache");
            Assert.That(await svc.ReadAtHomeNowAsync(CancellationToken.None).WaitAsync(Limit), Is.True);
            device.AtHomeReadFails = true;
            Assert.That(await svc.ReadAtHomeNowAsync(CancellationToken.None).WaitAsync(Limit), Is.Null, "a failed read is unknown");
        }

        [Test]
        public async Task ConnectedFor_counts_from_the_newest_connect_and_is_null_without_a_mount() {
            using var device = new FakeTelescopeDevice();
            var (svc, clock) = await ConnectedAsync(device);
            using var __ = svc;
            clock.Advance(TimeSpan.FromSeconds(40));
            Assert.That(svc.ConnectedFor, Is.EqualTo(TimeSpan.FromSeconds(40)));

            await svc.DisconnectAsync(null, CancellationToken.None);
            await WaitForAsync(() => svc.ConnectedFor is null, "still connected");
            clock.Advance(TimeSpan.FromSeconds(5));
            await ConnectAsync(svc);
            await WaitForAsync(() => svc.ConnectedFor is not null, "never connected again");
            clock.Advance(TimeSpan.FromSeconds(3));

            Assert.That(svc.ConnectedFor, Is.EqualTo(TimeSpan.FromSeconds(3)), "a new connection");
        }

        // A driver with no DeviceState is asked for each property by itself. On a slow link four answers one after the other
        // would take longer than Polar Align gives one reading, so they are asked for together.
        [Test]
        public async Task ReadNow_asks_for_the_separate_properties_at_the_same_time() {
            using var device = new FakeTelescopeDevice();
            var (svc, _) = await ConnectedAsync(device, refreshMs: 60_000); // no read of the refresh in between
            using var __ = svc;
            using var all = new CountdownEvent(4);
            var alone = new ConcurrentQueue<string>();
            device.OnRead = what => {
                if (!all.IsSet) {
                    all.Signal();
                }
                if (alone.IsEmpty && !all.Wait(TimeSpan.FromSeconds(10))) { // once only, so a failure is told within Limit
                    alone.Enqueue(what);
                }
            };

            // Each read holds a pool thread here. In the full run other tests hold them too, so the reads need more to start on.
            ThreadPool.GetMinThreads(out var workers, out var ports);
            ThreadPool.SetMinThreads(Math.Max(workers, 100), ports);
            MountReading? now;
            try {
                now = await svc.ReadNowAsync(CancellationToken.None).WaitAsync(Limit);
            } finally {
                ThreadPool.SetMinThreads(workers, ports);
                device.OnRead = null;
            }

            Assert.That(alone, Is.Empty, "answered before the others were asked for");
            Assert.That(now, Is.Not.Null);
            Assert.That((now!.RaHours, now.DecDegrees, now.Slewing), Is.EqualTo((device.Ra, device.Dec, (bool?)false)));
        }
    }
}
