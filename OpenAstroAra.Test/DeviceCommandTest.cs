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
using NUnit.Framework;
using OpenAstroAra.Core.Model;
using OpenAstroAra.Server.Contracts;
using OpenAstroAra.Server.Services;
using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Linq;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Test {

    /// <summary>ADR 0011 (#1808) — the command module on its own: the hard timeout, the settle poll, the
    /// verdicts and the fault publish, driven with stub delegates (no device class).</summary>
    [TestFixture]
    public class DeviceCommandTest {

        private static readonly DiscoveredDeviceDto Device = new(
            UniqueId: "dev-1", Name: "Bench Rotator", Type: DeviceType.Rotator,
            HostName: "127.0.0.1", IpAddress: "127.0.0.1", IpPort: 11111, AlpacaDeviceNumber: 0, UseHttps: false);

        private sealed class FaultSink : IEquipmentFaultSink {
            private readonly List<EquipmentFaultEvent> _faults = new();
            public void Publish(EquipmentFaultEvent fault) { lock (_faults) { _faults.Add(fault); } }
            public List<EquipmentFaultEvent> Faults { get { lock (_faults) { return _faults.ToList(); } } }
        }

        private sealed class CapturingLogger : ILogger {
            private readonly List<(LogLevel Level, string Text)> _entries = new();
            public List<(LogLevel Level, string Text)> Entries { get { lock (_entries) { return _entries.ToList(); } } }
            public IDisposable? BeginScope<TState>(TState state) where TState : notnull => null;
            public bool IsEnabled(LogLevel logLevel) => true;
            public void Log<TState>(LogLevel logLevel, EventId eventId, TState state, Exception? exception, Func<TState, Exception?, string> formatter) {
                lock (_entries) { _entries.Add((logLevel, formatter(state, exception))); }
            }
        }

        private static readonly TimeSpan Soon = TimeSpan.FromSeconds(10);

        private FaultSink _faults = null!;
        private CapturingLogger _log = null!;

        [SetUp]
        public async Task SetUp() {
            _faults = new FaultSink();
            _log = new CapturingLogger();
        }

        // A test about the hard timeout sets a short one. The others make calls that return at once, and a short one can
        // run out on a busy machine before such a call has even started.
        private static DeviceCommandPolicy Policy(bool optional = false, int unreadable = 0, int maxPolls = 20, int hardMs = 10_000) =>
            new(DeviceType.Rotator, TimeSpan.FromMilliseconds(hardMs), TimeSpan.FromMilliseconds(1), maxPolls, optional, unreadable);

        private Task Run(DeviceCommandPolicy policy, Action call, Func<bool?>? terminal = null, bool live = true, bool current = true,
                Action? dispatched = null, Func<bool>? rests = null, CancellationToken ct = default) {
            var command = new DeviceCommand(policy, _faults, _log);
            return command.RunAsync(new DeviceCommandRequest("rotator move to 90°", call, () => live, () => current ? Device : null,
                terminal, dispatched, Rests: rests), ct);
        }

        private static async Task WaitForAsync(Func<bool> condition, string what) {
            var deadline = DateTime.UtcNow + TimeSpan.FromSeconds(10);
            while (!condition()) {
                if (DateTime.UtcNow > deadline) {
                    Assert.Fail($"timed out waiting for {what}");
                }
                await Task.Delay(5);
            }
        }

        [Test]
        public async Task A_call_that_never_returns_fails_at_the_hard_timeout_with_one_StallTimeout_and_the_abandoned_call_is_observed() {
            // The handler is process-wide: count only this call's exception, not a stray task from another test.
            const string Marker = "late abandoned call (#1808)";
            var unobserved = 0;
            void OnUnobserved(object? s, UnobservedTaskExceptionEventArgs e) {
                if (e.Exception.InnerExceptions.Any(x => x.Message.Contains(Marker, StringComparison.Ordinal))) {
                    Interlocked.Increment(ref unobserved);
                }
            }
            TaskScheduler.UnobservedTaskException += OnUnobserved;
            using var release = new ManualResetEventSlim(false);
            try {
                var back = false;
                var sw = Stopwatch.StartNew();
                var ex = await Assert.ThrowsAsync<SequenceEntityFailedException>(() =>
                    Run(Policy(hardMs: 50), () => { release.Wait(TimeSpan.FromSeconds(60)); Volatile.Write(ref back, true); throw new InvalidOperationException(Marker); }));
                Assert.That(sw.Elapsed, Is.LessThan(TimeSpan.FromSeconds(30)), "the limit is 50 ms; the rest is room for a busy machine");
                Assert.That(Volatile.Read(ref back), Is.False, "the command does not wait for the call to come back");
                Assert.That(ex!.Message, Does.Contain("did not complete within"));
                var fault = _faults.Faults.Single();
                Assert.That((fault.DeviceType, fault.Kind), Is.EqualTo((DeviceType.Rotator, EquipmentFaultKind.StallTimeout)));
                // The abandoned call fails later: it is observed (Debug log), never an unobserved task.
                release.Set();
                await WaitForAsync(() => _log.Entries.Any(e => e.Level == LogLevel.Debug && e.Text.Contains("abandoned", StringComparison.Ordinal)), "the abandoned call's log");
                GC.Collect();
                GC.WaitForPendingFinalizers();
                Assert.That(unobserved, Is.Zero);
            } finally {
                release.Set();
                TaskScheduler.UnobservedTaskException -= OnUnobserved;
            }
        }

        // #1185 — the device goes on after a canceled command; a plan that starts waits for its end.
        [TestCase("at rest")]
        [TestCase("refused")]
        [TestCase("unreadable")]
        public async Task What_a_canceled_command_left_moving_is_over_when_the_device_rests_refused_it_or_cannot_be_read(string how) {
            var left = new LeftMoves();
            LeftMoves.Enter(left);
            using var cancel = new CancellationTokenSource();
            using var answer = new ManualResetEventSlim();
            var ended = false;
            var command = Run(Policy(maxPolls: 100_000, hardMs: 10_000), () => {
                answer.Wait();
                if (how == "refused") {
                    throw new InvalidOperationException("refused");
                }
            }, terminal: () => !Volatile.Read(ref ended) ? false : how == "unreadable" ? null : true, ct: cancel.Token);
            await cancel.CancelAsync();
            await Assert.CatchAsync<OperationCanceledException>(() => command);

            var over = left.EndAsync(CancellationToken.None);
            await Task.Delay(100);
            var beforeTheAnswer = over.IsCompleted;
            if (how != "refused") {
                answer.Set();
                await Task.Delay(100);
            }
            var beforeTheEnd = over.IsCompleted;
            Volatile.Write(ref ended, true);
            answer.Set();
            await over.WaitAsync(TimeSpan.FromSeconds(10));

            Assert.That((beforeTheAnswer, beforeTheEnd, _faults.Faults.Count), Is.EqualTo((false, false, 0)));
        }

        // A filter wheel that a person sent to another filter since. Its first reads may be from before it started to turn.
        [Test]
        public async Task What_a_canceled_command_left_moving_is_over_too_when_the_device_rests_somewhere_else() {
            var left = new LeftMoves();
            LeftMoves.Enter(left);
            using var cancel = new CancellationTokenSource();
            var reads = new Queue<bool>([true, true, false, true, true, true, true, true]);
            var command = Run(Policy(maxPolls: 100_000, hardMs: 10_000), () => { }, terminal: () => false, ct: cancel.Token, rests: reads.Dequeue);
            await cancel.CancelAsync();
            await Assert.CatchAsync<OperationCanceledException>(() => command);

            await left.EndAsync(CancellationToken.None).WaitAsync(TimeSpan.FromSeconds(10));

            Assert.That(reads, Has.Count.EqualTo(2), "over at the third still read in a row");
        }

        /// <summary>A device whose left move is stopped: who owns it, what its reads say, and the stops it got. Its clock goes
        /// on by <see cref="LookEvery"/> with each look at it and not otherwise, so a slow machine changes no count.</summary>
        private sealed class LeftMoving {
            public static readonly TimeSpan NotBefore = TimeSpan.FromMilliseconds(150);
            private static readonly TimeSpan LookEvery = TimeSpan.FromMilliseconds(50);
            private readonly DeviceHealthTrackerTest.ManualClock _clock = new();
            /// <summary>On the device's clock, since the first stop.</summary>
            public TimeSpan Elapsed => _clock.GetElapsedTime(0);
            public volatile bool CallIsOpen;
            public volatile bool Taken;
            public volatile bool NewerOnItsWay;
            public bool Gone;
            public bool EndedByItself;
            public Func<int, (double X, double Y)?> Place = _ => (10, 20); // by the number of stops so far
            public volatile int Stops;
            public volatile bool ReadForAnEarlierStop;
            private DateTimeOffset _stopUtc;

            private Task<bool> StopAsync() {
                _stopUtc = DateTimeOffset.UtcNow;
                Stops++;
                return Task.FromResult(!EndedByItself);
            }

            public DeviceCommandStop Stop() => new(
                HasDevice: () => !Gone,
                Turn: isDue => {
                    var callIsOver = !CallIsOpen; // read once: the test changes it meanwhile
                    return new DeviceCommandStopTurn(Taken, callIsOver, isDue(callIsOver) && !NewerOnItsWay ? StopAsync : null);
                },
                Place: (after, _) => {
                    ReadForAnEarlierStop |= after < _stopUtc;
                    _clock.Advance(LookEvery);
                    return Task.FromResult(Place(Stops));
                },
                HasMoved: (a, b) => a != b, Clock: _clock,
                Poll: TimeSpan.FromMilliseconds(5), StillFor: TimeSpan.FromMilliseconds(10), NotBefore: NotBefore, Sends: 3);
        }

        /// <summary>Lets go of a command to <paramref name="device"/>, as the flats do, and begins the wait of the plan after them.</summary>
        private async Task<Task> EndLeftAsync(LeftMoving device, CancellationToken limit = default) {
            var left = new LeftMoves();
            LeftMoves.Enter(left);
            using var cancel = new CancellationTokenSource();
            var command = new DeviceCommand(Policy(maxPolls: 100_000), _faults, _log).RunAsync(new DeviceCommandRequest(
                "telescope.slew", () => { }, () => true, () => Device, Terminal: () => false, LeftStop: _ => device.Stop()), cancel.Token);
            await cancel.CancelAsync();
            await Assert.CatchAsync<OperationCanceledException>(() => command);
            return left.EndAsync(limit);
        }

        [TestCase(1)]
        [TestCase(3)] // two stops were lost
        public async Task A_device_left_moving_gets_a_stop_until_it_stands_still(int stopsItNeeds) {
            var moves = 0.0;
            var device = new LeftMoving { Place = stops => stops < stopsItNeeds ? (++moves, 20) : (10, 20) };

            await (await EndLeftAsync(device)).WaitAsync(TimeSpan.FromSeconds(10));

            Assert.That((device.Stops, device.ReadForAnEarlierStop, _faults.Faults.Count), Is.EqualTo((stopsItNeeds, false, 0)));
            Assert.That(device.Elapsed, Is.GreaterThanOrEqualTo(LeftMoving.NotBefore * stopsItNeeds), "never at rest, nor stopped again, this soon after a stop");
        }

        [TestCase("somebody has moved it since", 0)]
        [TestCase("there is no device", 0)]
        [TestCase("it had ended by itself", 1)]
        public async Task A_left_move_that_is_not_the_flats_any_more_is_over_at_once(string why, int asked) {
            var device = new LeftMoving { Place = _ => null };
            device.Taken = why == "somebody has moved it since";
            device.Gone = why == "there is no device";
            device.EndedByItself = why == "it had ended by itself";

            await (await EndLeftAsync(device)).WaitAsync(TimeSpan.FromSeconds(10));

            Assert.That(device.Stops, Is.EqualTo(asked));
        }

        // A device that stands still may still take the command, and the first stop may have reached it before.
        [Test]
        public async Task A_left_move_whose_call_is_open_is_not_over_and_gets_one_more_stop_when_the_call_is_back() {
            var device = new LeftMoving { CallIsOpen = true };
            var over = await EndLeftAsync(device);
            await WaitForAsync(() => device.Elapsed >= LeftMoving.NotBefore * 2, "looks at the device past the time of a second stop");
            var early = (over.IsCompleted, device.Stops);

            device.CallIsOpen = false;
            await over.WaitAsync(TimeSpan.FromSeconds(10));

            Assert.That((early, device.Stops), Is.EqualTo(((false, 1), 2)));
        }

        // Rule 6: a read that fails or cannot be trusted is never "at rest". Only the limit ends the wait.
        [Test]
        public async Task A_device_left_moving_that_cannot_be_read_gets_its_stops_and_is_never_at_rest() {
            // The limit comes long after the time of a fourth stop, or of an end.
            using var limit = new CancellationTokenSource();
            var device = new LeftMoving();
            device.Place = _ => {
                if (device.Elapsed >= LeftMoving.NotBefore * 6) {
                    limit.Cancel();
                }
                return null;
            };
            var over = await EndLeftAsync(device, limit.Token);

            await Assert.CatchAsync<OperationCanceledException>(() => over.WaitAsync(TimeSpan.FromMinutes(1)));

            Assert.That(device.Stops, Is.EqualTo(3));
        }

        [Test]
        public async Task A_device_left_moving_gets_no_stop_while_a_newer_command_is_on_its_way() {
            var device = new LeftMoving { NewerOnItsWay = true };
            var over = await EndLeftAsync(device);
            await Task.Delay(200);
            var early = over.IsCompleted;

            device.Taken = true; // the device took it
            await over.WaitAsync(TimeSpan.FromSeconds(10));

            Assert.That((early, device.Stops), Is.EqualTo((false, 0)));
        }

        [TestCase("canceled", false)]
        [TestCase("refused", false)]
        [TestCase("not settled", false)]
        [TestCase("done", true)]
        public async Task A_command_whose_left_move_is_stopped_is_noted_however_it_ended(string how, bool there) {
            var left = new LeftMoves();
            LeftMoves.Enter(left);
            using var cancel = new CancellationTokenSource();
            bool? told = null;
            Task Command(bool leaves) => new DeviceCommand(Policy(maxPolls: how == "canceled" ? 100_000 : 3), _faults, _log).RunAsync(new DeviceCommandRequest(
                "telescope.slew", () => { if (how == "refused") { throw new InvalidOperationException("refused"); } }, () => true, () => Device,
                Terminal: () => how == "done", LeftStop: done => { told = done; return leaves ? new LeftMoving().Stop() : null; }), cancel.Token);
            cancel.CancelAfter(how == "canceled" ? 30 : 10_000);

            await Command(leaves: false).ConfigureAwait(ConfigureAwaitOptions.SuppressThrowing);
            var nothingLeft = left.HasMountMove;
            await Command(leaves: true).ConfigureAwait(ConfigureAwaitOptions.SuppressThrowing);

            Assert.That((told, nothingLeft, left.HasMountMove), Is.EqualTo(((bool?)there, false, true)));
        }

        [Test]
        public async Task A_motion_flag_that_stays_true_past_the_bound_is_one_StallTimeout() {
            var ex = await Assert.ThrowsAsync<SequenceEntityFailedException>(() => Run(Policy(maxPolls: 5), () => { }, terminal: () => false));
            Assert.That(ex!.Message, Does.Contain("was not confirmed settled within"));
            Assert.That(_faults.Faults.Single().Kind, Is.EqualTo(EquipmentFaultKind.StallTimeout));
        }

        [Test]
        public async Task A_settled_read_ends_the_command_with_no_fault() {
            var reads = 0;
            var dispatched = 0;
            await Run(Policy(), () => { }, terminal: () => ++reads >= 3, dispatched: () => dispatched++);
            Assert.That((reads, dispatched, _faults.Faults.Count), Is.EqualTo((3, 1, 0)));
        }

        [Test]
        public async Task A_command_with_no_terminal_condition_ends_when_the_call_returns() {
            var called = 0;
            await Run(Policy(), () => called++, terminal: null);
            Assert.That(called, Is.EqualTo(1));
            Assert.That(_faults.Faults, Is.Empty);
        }

        [Test]
        public async Task A_required_flag_never_settles_on_unreadable_reads() {
            var reads = 0;
            await Assert.ThrowsAsync<SequenceEntityFailedException>(() =>
                Run(Policy(optional: false, unreadable: 5, maxPolls: 12), () => { }, terminal: () => { reads++; return null; }));
            Assert.That(reads, Is.EqualTo(12), "every poll read, none ended the wait");
            Assert.That(_faults.Faults.Single().Kind, Is.EqualTo(EquipmentFaultKind.StallTimeout));
        }

        [Test]
        public async Task An_optional_flag_settles_after_N_unreadable_reads_in_a_row() {
            var reads = 0;
            await Run(Policy(optional: true, unreadable: 5, maxPolls: 50), () => { }, terminal: () => { reads++; return null; });
            Assert.That(reads, Is.EqualTo(5));
        }

        [Test]
        public async Task A_flaky_optional_flag_does_not_settle_early() {
            var reads = 0;
            // unreadable, moving, unreadable, moving ...: the streak never reaches 5.
            await Assert.ThrowsAsync<SequenceEntityFailedException>(() =>
                Run(Policy(optional: true, unreadable: 5, maxPolls: 20), () => { }, terminal: () => ++reads % 2 == 1 ? null : false));
            Assert.That(reads, Is.EqualTo(20));
        }

        [Test]
        public async Task A_call_that_throws_is_an_OpError_with_the_device_text() {
            var ex = await Assert.ThrowsAsync<SequenceEntityFailedException>(() =>
                Run(Policy(), () => throw new InvalidOperationException("driver says no")));
            Assert.That(ex!.Message, Is.EqualTo("rotator move to 90° failed: driver says no"));
            var fault = _faults.Faults.Single();
            Assert.That((fault.Kind, fault.Details), Is.EqualTo((EquipmentFaultKind.OpError, ex.Message)));
        }

        [Test]
        public async Task A_sequencer_cancel_propagates_with_no_fault() {
            using var release = new ManualResetEventSlim(false);
            using var cts = new CancellationTokenSource();
            try {
                var run = Run(Policy(hardMs: 5000), () => release.Wait(TimeSpan.FromSeconds(10)), ct: cts.Token);
                cts.CancelAfter(30);
                await Assert.CatchAsync<OperationCanceledException>(() => run);
                Assert.That(_faults.Faults, Is.Empty);
            } finally {
                release.Set();
            }
        }

        [Test]
        public async Task A_cancel_during_the_settle_wait_propagates_with_no_fault() {
            using var cts = new CancellationTokenSource();
            var run = Run(Policy(maxPolls: 1000), () => { }, terminal: () => false, ct: cts.Token);
            cts.CancelAfter(30);
            await Assert.CatchAsync<OperationCanceledException>(() => run);
            Assert.That(_faults.Faults, Is.Empty);
        }

        [Test]
        public async Task A_device_that_is_gone_mid_wait_fails_the_command_but_publishes_nothing() {
            var reads = 0;
            var ex = await Assert.ThrowsAsync<SequenceEntityFailedException>(() =>
                Run(Policy(), () => { }, terminal: () => { reads++; return false; }, live: false, current: false));
            Assert.That(ex!.Message, Does.Contain("was not confirmed settled"));
            Assert.That(reads, Is.Zero, "a gone device is not polled");
            Assert.That(_faults.Faults, Is.Empty);
        }

        [Test]
        public async Task A_policy_that_opts_out_of_publishing_fails_the_command_with_no_fault() {
            var policy = Policy(maxPolls: 3) with { PublishFaults = false };
            await Assert.ThrowsAsync<SequenceEntityFailedException>(() => Run(policy, () => throw new InvalidOperationException("x")));
            Assert.That(_faults.Faults, Is.Empty);
        }

        [TestCase(true)]
        [TestCase(false)]
        public async Task What_runs_after_the_settle_can_fail_the_command_and_says_whether_it_is_a_fault(bool fault) {
            var settled = false;
            var command = new DeviceCommand(Policy(), _faults, _log);
            var ex = await Assert.ThrowsAsync<SequenceEntityFailedException>(() => command.RunAsync(new DeviceCommandRequest(
                "rotator move to 90°", () => { }, () => true, () => Device, Terminal: () => settled = true,
                Settled: () => throw new InvalidOperationException(settled ? "after" : "before"), FaultWhen: _ => fault), CancellationToken.None));
            Assert.That(ex!.Message, Does.Contain("after"));
            Assert.That(_faults.Faults, Has.Count.EqualTo(fault ? 1 : 0));
        }

        [Test]
        public async Task A_stall_that_is_not_the_devices_fault_publishes_nothing() {
            Exception? asked = null;
            var command = new DeviceCommand(Policy(maxPolls: 3), _faults, _log);
            await Assert.ThrowsAsync<SequenceEntityFailedException>(() => command.RunAsync(new DeviceCommandRequest(
                "rotator move to 90°", () => { }, () => true, () => Device, Terminal: () => false,
                FaultWhen: ex => { asked = ex; return false; }), CancellationToken.None));
            Assert.That(asked, Is.TypeOf<TimeoutException>());
            Assert.That(_faults.Faults, Is.Empty);
        }

        /// <summary>A device that is watched: where it is, whether it moves, and what the module did to it.</summary>
        private sealed class Watched {
            public Func<double?> Position = () => 0;
            public Func<bool?> Moving = () => true;
            public volatile bool Over;
            public int StopFailures;
            public int Reads;
            private readonly List<string> _done = new();
            public string Done { get { lock (_done) { return string.Join(", ", _done); } } }
            private void Note(string what) { lock (_done) { _done.Add(what); } }
            // The watch's own limit is far longer than any wait of a test: a watch that misses the end must not pass by running out.
            public DeviceCommandWatch Watch(int unreadableMs = 10_000) => new(
                IsOver: () => Over, Position: () => { Interlocked.Increment(ref Reads); return Position(); },
                Objection: at => at > 10 ? $"{at} is too far" : null, IsMoving: () => Moving(),
                HasMoved: (before, now) => before != now, CurrentDevice: () => Device, UnreadableReason: "no position",
                UnreadableLimit: TimeSpan.FromMilliseconds(unreadableMs), Limit: Soon * 60,
                Stopping: reason => Note(reason),
                Stop: () => { Note("stop"); if (Interlocked.Decrement(ref StopFailures) >= 0) { throw new InvalidOperationException("no answer"); } },
                Stopped: () => Note("stopped"));
        }

        // A watch that should have ended reads the device no more: these are the reads it makes after that point.
        private static Task MoreReadsAsync(Watched device, int count) {
            var goal = Volatile.Read(ref device.Reads) + count;
            return WaitForAsync(() => Volatile.Read(ref device.Reads) >= goal, "the watch to go on");
        }

        [TestCase(0, "20 is too far, stop, stopped")]
        [TestCase(1, "20 is too far, stop, stop, stopped")] // a lost stop is sent again
        public async Task A_device_that_leaves_its_way_is_stopped_although_nobody_waits(int stopFailures, string done) {
            var device = new Watched { Position = () => 20, StopFailures = stopFailures };
            _ = new DeviceCommand(Policy(), _faults, _log).CallWatched(() => { }, device.Watch());
            await WaitForAsync(() => _faults.Faults.Count == 1, "the fault");
            Assert.That(device.Done, Is.EqualTo(done));
            Assert.That((_faults.Faults[0].Kind, _faults.Faults[0].Details), Is.EqualTo((EquipmentFaultKind.OpError, "20 is too far")));
        }

        [Test]
        public async Task A_device_that_moves_and_does_not_say_where_it_is_is_stopped() {
            var device = new Watched { Position = () => null };
            _ = new DeviceCommand(Policy(), _faults, _log).CallWatched(() => { }, device.Watch(unreadableMs: 20));
            await WaitForAsync(() => _faults.Faults.Count == 1, "the fault");
            Assert.That(device.Done, Is.EqualTo("no position, stop, stopped"));
        }

        [Test]
        public async Task A_watch_that_is_over_leaves_the_device_alone() {
            var device = new Watched();
            // It ends while the position is read: that read says nothing about this command.
            device.Position = () => { device.Over = true; return 20; };
            await new DeviceCommand(Policy(), _faults, _log).CallWatched(() => { }, device.Watch()).WaitAsync(Soon);
            Assert.That((device.Done, _faults.Faults.Count), Is.EqualTo(("", 0)));
        }

        [Test]
        public async Task A_watch_goes_on_until_the_call_is_back_and_the_device_rests() {
            using var release = new ManualResetEventSlim(false);
            var device = new Watched { Moving = () => false };
            var call = Task.Run(() => new DeviceCommand(Policy(), _faults, _log).CallWatched(() => release.Wait(TimeSpan.FromSeconds(10)), device.Watch()));
            await MoreReadsAsync(device, 10); // it stands still at each of them, but the call is not back yet
            release.Set();
            await call.WaitAsync(Soon); // the call, then the watch
            Assert.That(device.Done, Is.Empty);
        }

        [TestCase(true, true)]
        [TestCase(false, false)] // rule 6: an unreadable flag is not "at rest"
        public async Task A_device_without_a_motion_flag_rests_when_its_position_stays(bool optional, bool ends) {
            var device = new Watched { Moving = () => null };
            var watch = new DeviceCommand(Policy(optional: optional, unreadable: 5), _faults, _log).CallWatched(() => { }, device.Watch(unreadableMs: 20));
            if (!ends) {
                await WaitForAsync(() => Volatile.Read(ref device.Reads) > 0, "the first read");
                await Task.Delay(30); // the position has stayed for longer than the limit now
                await MoreReadsAsync(device, 3);
                device.Over = true;
            }
            await watch.WaitAsync(Soon);
        }
    }
}
