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
using OpenAstroAra.Core.Model;
using OpenAstroAra.Core.Model.Equipment;
using OpenAstroAra.Sequencer.Connections;
using OpenAstroAra.Server.Contracts;
using OpenAstroAra.Server.Services;
using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Linq;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Test {

    /// <summary>ADR 0011 (#1808) - the Sequencer's filter changes go through the command module, against the
    /// fake adapter with millisecond timeouts.</summary>
    [TestFixture]
    public class FilterWheelCommandTest {

        private static readonly DiscoveredDeviceDto Device = new(
            UniqueId: "filterwheel-1", Name: "Bench Wheel", Type: DeviceType.FilterWheel,
            HostName: "127.0.0.1", IpAddress: "127.0.0.1", IpPort: 11111, AlpacaDeviceNumber: 0, UseHttps: false);

        private sealed class FaultSink : IEquipmentFaultSink {
            private readonly List<EquipmentFaultEvent> _faults = new();
            public void Publish(EquipmentFaultEvent fault) { lock (_faults) { _faults.Add(fault); } }
            public List<EquipmentFaultEvent> Faults { get { lock (_faults) { return _faults.ToList(); } } }
        }

        private FaultSink _faults = null!;

        [SetUp]
        public void SetUp() => _faults = new FaultSink();

        // Built from the production declaration, so the device type and the required-flag rule under test
        // are the FilterWheel's own; only the timings shrink to milliseconds.
        // A test about a call that never returns sets a short hard timeout. The others make calls that return at once, and a
        // short one can run out on a busy machine before such a call has even started.
        private static DeviceCommandPolicy Policy(int maxPolls = 40, double hardTimeoutMs = 10_000, double pollMs = 1) =>
            FilterWheelService.ChangePolicy with {
                HardTimeout = TimeSpan.FromMilliseconds(hardTimeoutMs),
                PollInterval = TimeSpan.FromMilliseconds(pollMs),
                MaxPolls = maxPolls,
            };

        [Test]
        public void The_filter_wheel_policy_keeps_todays_timeouts_and_required_motion_flag() {
            Assert.That(FilterWheelService.ChangePolicy, Is.EqualTo(new DeviceCommandPolicy(DeviceType.FilterWheel,
                TimeSpan.FromMinutes(1), TimeSpan.FromMilliseconds(100), 600,
                MotionFlagOptional: false, UnreadableReadsBeforeSettled: 0, PublishFaults: true)));
        }

        private async Task<FilterWheelService> ConnectedAsync(FakeFilterWheelDevice wheel, DeviceCommandPolicy policy) {
            var svc = new FilterWheelService(faults: _faults) { DeviceFactory = _ => wheel, CommandPolicy = policy };
            await svc.ConnectAsync(new ConnectRequestDto(Device), null, CancellationToken.None);
            var deadline = DateTime.UtcNow + TimeSpan.FromSeconds(10);
            // The filters come a moment after the connection. A change sent before them waits for them, and a disconnect in that
            // wait ends it as a change that was never sent.
            while (await svc.GetAsync(CancellationToken.None) is not { State: EquipmentConnectionState.Connected, Slots.Count: > 0 }) {
                Assert.That(DateTime.UtcNow, Is.LessThan(deadline), "timed out waiting for the connect");
                await Task.Delay(5);
            }
            return svc;
        }

        // Starts a change on a wheel that stays where it is, and returns in the middle of the wait for it: the wheel has the
        // change and its position was read three times since (the service's own regular reading can be one of them).
        private static async Task<Task> ChangeUnderWayAsync(FilterWheelService svc, FakeFilterWheelDevice wheel, CancellationToken ct = default) {
            var waiting = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
            var reads = int.MinValue;
            wheel.OnSetPosition = _ => Volatile.Write(ref reads, 0);
            wheel.PositionScript = () => {
                if (Interlocked.Increment(ref reads) == 3) { waiting.SetResult(); }
                return 1;
            };
            var change = Run(svc, ct);
            await waiting.Task.WaitAsync(TimeSpan.FromSeconds(10), CancellationToken.None);
            return change;
        }

        // The wheel reads position 1 until a test scripts it, so slot 0 is a real change.
        private static Task<FilterInfo?> Run(FilterWheelService svc, CancellationToken ct = default) =>
            svc.ChangeFilter(new FilterInfo("L", 0, 0), token: ct);

        [Test]
        public async Task A_filter_wheel_Position_write_that_never_returns_fails_with_one_StallTimeout_and_the_abandoned_call_is_observed() {
            // The handler is process-wide: count only this call's exception, not a stray task from another test.
            const string Marker = "late abandoned filter change (#1808)";
            var unobserved = 0;
            void OnUnobserved(object? s, UnobservedTaskExceptionEventArgs e) {
                if (e.Exception.InnerExceptions.Any(x => x.Message.Contains(Marker, StringComparison.Ordinal))) {
                    Interlocked.Increment(ref unobserved);
                }
            }
            TaskScheduler.UnobservedTaskException += OnUnobserved;
            using var release = new ManualResetEventSlim(false);
            using var thrown = new ManualResetEventSlim(false);
            using var device = new FakeFilterWheelDevice();
            using var svc = await ConnectedAsync(device, Policy(hardTimeoutMs: 100));
            device.OnSetPosition = _ => { release.Wait(TimeSpan.FromSeconds(10)); thrown.Set(); throw new InvalidOperationException(Marker); };
            try {
                await Assert.ThrowsAsync<SequenceEntityFailedException>(() => Run(svc));
                Assert.That(_faults.Faults.Single().Kind, Is.EqualTo(EquipmentFaultKind.StallTimeout));
                // The abandoned call faults after the verdict; it must be observed, never an unobserved task.
                release.Set();
                Assert.That(thrown.Wait(TimeSpan.FromSeconds(10)), Is.True, "the abandoned call never faulted");
                await Task.Delay(100);
                GC.Collect();
                GC.WaitForPendingFinalizers();
                Assert.That(unobserved, Is.Zero);
                Assert.That(_faults.Faults, Has.Count.EqualTo(1));
            } finally {
                release.Set();
                TaskScheduler.UnobservedTaskException -= OnUnobserved;
            }
        }

        [Test]
        public async Task A_wheel_that_never_reaches_the_target_is_one_StallTimeout_at_the_bound() {
            using var wheel = new FakeFilterWheelDevice();
            using var svc = await ConnectedAsync(wheel, Policy(maxPolls: 10));
            var ex = await Assert.ThrowsAsync<SequenceEntityFailedException>(() => Run(svc));
            Assert.That(ex!.Message, Does.Contain("filter change to position 0 was not confirmed settled within the"));
            Assert.That(_faults.Faults.Single().Kind, Is.EqualTo(EquipmentFaultKind.StallTimeout));
        }

        [Test]
        public async Task A_Position_read_that_throws_keeps_polling_and_fails_at_the_bound() {
            using var wheel = new FakeFilterWheelDevice();
            using var svc = await ConnectedAsync(wheel, Policy(maxPolls: 10));
            wheel.PositionScript = () => throw new InvalidOperationException("no position");
            var ex = await Assert.ThrowsAsync<SequenceEntityFailedException>(() => Run(svc));
            Assert.That(ex!.Message, Does.Contain("was not confirmed settled"));
            Assert.That(_faults.Faults.Single().Kind, Is.EqualTo(EquipmentFaultKind.StallTimeout));
        }

        [Test]
        public async Task A_good_read_equal_to_the_target_after_unreadable_ones_finishes_with_no_fault() {
            var reads = 0;
            using var wheel = new FakeFilterWheelDevice();
            using var svc = await ConnectedAsync(wheel, Policy());
            wheel.PositionScript = () => Interlocked.Increment(ref reads) <= 8 ? throw new InvalidOperationException("blip") : (short)0;
            await Run(svc);
            Assert.That(svc.GetReading().Filter?.Position, Is.EqualTo(0));
            Assert.That(_faults.Faults, Is.Empty);
        }

        [Test]
        public async Task A_Position_write_that_throws_is_one_OpError_with_the_device_text() {
            using var wheel = new FakeFilterWheelDevice { OnSetPosition = _ => throw new InvalidOperationException("driver says no") };
            using var svc = await ConnectedAsync(wheel, Policy());
            var ex = await Assert.ThrowsAsync<SequenceEntityFailedException>(() => Run(svc));
            Assert.That(ex!.Message, Is.EqualTo("filter change to position 0 failed: driver says no"));
            Assert.That(_faults.Faults.Single().Kind, Is.EqualTo(EquipmentFaultKind.OpError));
        }

        [Test]
        public async Task A_wheel_that_does_not_answer_after_a_failed_change_is_lost_at_once() {
            using var wheel = new FakeFilterWheelDevice();
            using var svc = await ConnectedAsync(wheel, Policy());
            wheel.OnSetPosition = _ => { wheel.Answers = false; throw new InvalidOperationException("gone"); };
            await Assert.ThrowsAsync<EquipmentRefusedException>(() => Run(svc));
            Assert.That(svc.GetReading(), Is.EqualTo(new FilterWheelReading(false, null, MayComeBack: true)));
            Assert.That(_faults.Faults.Select(f => f.Kind), Is.EqualTo(new[] { EquipmentFaultKind.OpError, EquipmentFaultKind.Disconnected }));
        }

        [Test]
        public async Task A_change_whose_wheel_was_connected_again_before_it_failed_is_refused_as_not_connected() {
            using var release = new ManualResetEventSlim();
            using var wheel = new FakeFilterWheelDevice { OnSetPosition = _ => { release.Wait(TimeSpan.FromSeconds(10)); throw new InvalidOperationException("timed out"); } };
            using var again = new FakeFilterWheelDevice();
            var next = wheel;
            using var svc = new FilterWheelService(faults: _faults) { DeviceFactory = _ => next, CommandPolicy = Policy(), RefreshPeriod = TimeSpan.FromMilliseconds(20) };
            await svc.ConnectAsync(new ConnectRequestDto(Device), null, CancellationToken.None);
            await FakeMountRig.WaitForAsync(() => svc.GetReading().Filter is not null, "the wheel's filter");
            next = again;
            var refused = await Assert.ThrowsAsync<EquipmentRefusedException>(async () => {
                var change = Run(svc);
                wheel.Answers = false;
                await FakeMountRig.WaitForAsync(() => svc.GetReading().MayComeBack, "the loss");
                svc.TryRecover(Device);
                await FakeMountRig.WaitForAsync(() => svc.GetReading().Filter is not null, "the wheel again");
                release.Set();
                await change;
            });
            Assert.That(refused!.Cause, Is.EqualTo(EquipmentRefusalCause.NotConnected));
            Assert.That(svc.GetReading().Connected, Is.True, "the new connection is not touched");
        }

        [TestCase(true)]
        [TestCase(false)]
        public async Task A_wheel_that_keeps_the_question_open_is_lost_at_the_limit_and_a_cancel_ends_the_question(bool cancel) {
            using var never = new SemaphoreSlim(0);
            using var wheel = new FakeFilterWheelDevice { ProbePermits = never };
            using var svc = await ConnectedAsync(wheel, Policy());
            svc.AnswerLimit = cancel ? TimeSpan.FromMinutes(1) : TimeSpan.FromMilliseconds(100);
            wheel.OnSetPosition = _ => { wheel.Answers = false; throw new InvalidOperationException("gone"); };
            var began = Stopwatch.StartNew();
            if (cancel) {
                using var stop = new CancellationTokenSource(TimeSpan.FromMilliseconds(300));
                await Assert.ThrowsAsync<TaskCanceledException>(() => Run(svc, stop.Token));
            } else {
                await Assert.ThrowsAsync<EquipmentRefusedException>(() => Run(svc));
            }
            Assert.That(began.Elapsed, Is.LessThan(TimeSpan.FromSeconds(5)), "the wheel itself answers after 10 s");
            Assert.That(svc.GetReading().Connected, Is.EqualTo(cancel));
            never.Release(10);
        }

        /// <summary>#2450 — a person turned the wheel right before the step: Ara still has the position from before that.</summary>
        [Test]
        public async Task A_wheel_that_refuses_a_position_while_it_turns_gets_it_once_more_when_it_rests() {
            using var wheel = new FakeFilterWheelDevice();
            using var svc = await ConnectedAsync(wheel, Policy(maxPolls: 2000));
            var (sent, reads, slot) = (0, 0, (short)-1);
            wheel.PositionScript = () => ++reads == 4 ? slot = 1 : slot; // it rests at the fourth look
            wheel.OnSetPosition = to => {
                sent++;
                slot = slot < 0 ? throw new InvalidOperationException("the wheel is moving") : to;
            };

            await Run(svc, CancellationToken.None).WaitAsync(TimeSpan.FromSeconds(20));

            Assert.That((sent, (int)slot), Is.EqualTo((2, 0)));
            Assert.That(_faults.Faults, Is.Empty);
        }

        /// <summary>#2450 — what ends the wait for a wheel that refuses a position while it turns: the limit, a Stop, a loss. It is
        /// not asked again meanwhile.</summary>
        [TestCase("limit")]
        [TestCase("stop")]
        [TestCase("loss")]
        public async Task A_wheel_that_refuses_a_position_while_it_turns_is_asked_again_only_when_it_rests(string end) {
            using var wheel = new FakeFilterWheelDevice();
            using var svc = await ConnectedAsync(wheel, Policy(maxPolls: end == "limit" ? 10 : 100_000));
            var (sent, reads) = (0, 0);
            wheel.OnSetPosition = _ => {
                Interlocked.Increment(ref sent);
                throw new InvalidOperationException("the wheel is moving");
            };
            wheel.PositionScript = () => { Interlocked.Increment(ref reads); return -1; };
            var ex = await Assert.CatchAsync<Exception>(async () => {
                using var stop = new CancellationTokenSource();
                var change = Run(svc, stop.Token);
                if (end != "limit") {
                    await FakeMountRig.WaitForAsync(() => Volatile.Read(ref reads) > 3, "the wait");
                }
                if (end == "stop") {
                    await stop.CancelAsync();
                } else if (end == "loss") {
                    (wheel.Answers, wheel.ReadFails) = (false, true);
                }
                await change.WaitAsync(TimeSpan.FromSeconds(20), CancellationToken.None);
            });

            Assert.That(ex, end == "stop" ? Is.InstanceOf<OperationCanceledException>()
                : end == "loss" ? Is.InstanceOf<EquipmentRefusedException>() : Is.InstanceOf<SequenceEntityFailedException>());
            if (end == "limit") {
                Assert.That(_faults.Faults.Single().Kind, Is.EqualTo(EquipmentFaultKind.StallTimeout));
            }
            Assert.That(sent, Is.EqualTo(1));
        }

        [Test]
        public async Task A_sequencer_cancel_during_the_wait_propagates_with_no_fault() {
            using var wheel = new FakeFilterWheelDevice();
            using var svc = await ConnectedAsync(wheel, Policy(maxPolls: 2000));
            await Assert.ThrowsAsync<TaskCanceledException>(async () => {
                using var cts = new CancellationTokenSource();
                var change = await ChangeUnderWayAsync(svc, wheel, cts.Token);
                await cts.CancelAsync();
                await change;
            });
            Assert.That(_faults.Faults, Is.Empty);
        }

        [Test]
        public async Task A_disconnect_mid_wait_fails_the_change_with_no_fault() {
            using var wheel = new FakeFilterWheelDevice();
            using var svc = await ConnectedAsync(wheel, Policy(maxPolls: 2000));
            await Assert.ThrowsAsync<EquipmentRefusedException>(async () => {
                var change = await ChangeUnderWayAsync(svc, wheel);
                await svc.DisconnectAsync(null, CancellationToken.None);
                await change;
            });
            Assert.That(_faults.Faults, Is.Empty);
        }
    }
}
