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
using Microsoft.Extensions.Logging.Abstractions;
using NUnit.Framework;
using OpenAstroAra.Server.Contracts;
using OpenAstroAra.Server.Services;
using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Linq;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Test {

    /// <summary>ADR 0011 — the device lifecycle module against a fake device: the #1539 desired
    /// connection state, recovery, the #1246 clean-read gate and the read-health threshold.</summary>
    [TestFixture]
    public class DeviceLifecycleTest {

        private static readonly DiscoveredDeviceDto Device = new(
            UniqueId: "dev-1", Name: "Bench Device", Type: DeviceType.Rotator,
            HostName: "127.0.0.1", IpAddress: "127.0.0.1", IpPort: 11111, AlpacaDeviceNumber: 0, UseHttps: false);

        private sealed class FaultSink : IEquipmentFaultSink {
            private readonly List<EquipmentFaultEvent> _faults = new();
            public Action? OnPublish;
            public void Publish(EquipmentFaultEvent fault) { OnPublish?.Invoke(); lock (_faults) { _faults.Add(fault); } }
            public List<EquipmentFaultEvent> Faults { get { lock (_faults) { return _faults.ToList(); } } }
        }

        private readonly List<FakeDeviceAdapter> _devices = new();
        private FaultSink _faults = null!;
        private bool _readsFailOnConnect;

        [SetUp]
        public void SetUp() {
            _devices.Clear();
            _faults = new FaultSink();
            _readsFailOnConnect = false;
        }

        private FakeDeviceAdapter Current { get { lock (_devices) { return _devices[^1]; } } }

        private DeviceLifecycle<FakeDeviceAdapter> Build(int failedReadThreshold = DeviceHealthTracker.DefaultThreshold, TimeProvider? clock = null, bool regularTicks = false, ILogger? logger = null) {
            var lifecycle = new DeviceLifecycle<FakeDeviceAdapter>(this, DeviceType.Rotator, "rotator",
                _ => { var d = new FakeDeviceAdapter { ReadFails = _readsFailOnConnect }; lock (_devices) { _devices.Add(d); } return d; },
                d => new DeviceRead(d.ReadFails ? "CAA not responding" : null, CommitLocked: () => { }),
                resetSessionLocked: () => { }, failedReadThreshold, logger ?? NullLogger.Instance, events: null, _faults, clock: clock);
            if (!regularTicks) {
                lifecycle.RefreshPeriod = TimeSpan.FromMilliseconds(20);
            }
            return lifecycle;
        }

        private static async Task WaitForAsync(Func<bool> condition, string what) {
            var deadline = DateTime.UtcNow + TimeSpan.FromSeconds(10);
            while (!condition()) {
                if (DateTime.UtcNow > deadline) {
                    Assert.Fail($"timed out waiting for {what}");
                }
                await Task.Delay(10);
            }
        }

        private static Task ConnectedAsync(DeviceLifecycle<FakeDeviceAdapter> l) =>
            WaitForAsync(() => l.State == EquipmentConnectionState.Connected, "the connect");

        [Test]
        public async Task The_desired_connection_follows_the_users_connect_disconnect_and_forget() {
            using var l = Build();
            Assert.That(l.Desired, Is.Null, "nothing selected yet");
            await l.ConnectAsync(Device, null);
            Assert.That(l.Desired, Is.EqualTo(DesiredConnection.ConnectedByUser));
            await ConnectedAsync(l);
            await l.DisconnectAsync(null);
            Assert.That(l.Desired, Is.EqualTo(DesiredConnection.DisconnectedByUser));
            Assert.That(await l.ForgetAsync(), Is.True);
            Assert.That(l.Desired, Is.Null, "a removed device has no desired state");
        }

        [Test]
        public async Task A_trip_marks_the_device_faulted_and_recovery_reconnects_it() {
            using var l = Build();
            await l.ConnectAsync(Device, null);
            await ConnectedAsync(l);
            Current.Answers = false;
            await WaitForAsync(() => l.State == EquipmentConnectionState.Error, "the §42.3 trip");
            Assert.That(l.Desired, Is.EqualTo(DesiredConnection.Faulted));
            Assert.That(_faults.Faults.Single().Kind, Is.EqualTo(EquipmentFaultKind.Disconnected));

            Assert.That(l.TryRecover(Device), Is.True);
            await ConnectedAsync(l);
            Assert.That(l.Desired, Is.EqualTo(DesiredConnection.ConnectedByUser), "a recovered device is wanted connected again");
            lock (_devices) { Assert.That(_devices, Has.Count.EqualTo(2), "recovery built a fresh device"); }
        }

        private sealed class OnLostLine(Action act) : ILogger {
            public IDisposable? BeginScope<TState>(TState state) where TState : notnull => null;
            public bool IsEnabled(LogLevel logLevel) => true;
            public void Log<TState>(LogLevel logLevel, EventId eventId, TState state, Exception? exception, Func<TState, Exception?, string> formatter) {
                if (formatter(state, exception).Contains("stopped answering", StringComparison.Ordinal)) {
                    act();
                }
            }
        }

        [Test]
        public async Task A_loss_is_told_before_the_device_can_be_connected_again() {
            DeviceLifecycle<FakeDeviceAdapter> l = null!;
            // The daemon writes its log line right after the loss is set; a reconnect that is that quick used to come first.
            using var built = l = Build(logger: new OnLostLine(() => {
                Assert.That(l.TryRecover(Device), Is.True);
                Assert.That(SpinWait.SpinUntil(() => l.State == EquipmentConnectionState.Connected, TimeSpan.FromSeconds(10)), Is.True);
            }));
            EquipmentConnectionState? whenTold = null;
            _faults.OnPublish = () => whenTold = l.State;
            await l.ConnectAsync(Device, null);
            await ConnectedAsync(l);
            Current.Answers = false;
            await WaitForAsync(() => _faults.Faults.Count > 0, "the loss");

            Assert.That(whenTold, Is.EqualTo(EquipmentConnectionState.Error), "a late loss sets off its reaction over a device that is connected again");
            await WaitForAsync(() => { lock (_devices) { return _devices.Count == 2; } }, "the reconnect");
        }

        [Test]
        public async Task Recovery_refuses_a_device_the_user_disconnected() {
            using var l = Build();
            await l.ConnectAsync(Device, null);
            await ConnectedAsync(l);
            await l.DisconnectAsync(null);

            Assert.That(l.TryRecover(Device), Is.False);
            Assert.That(l.State, Is.EqualTo(EquipmentConnectionState.Disconnected));
            lock (_devices) { Assert.That(_devices, Has.Count.EqualTo(1), "no connect was dispatched"); }
        }

        [Test]
        public async Task The_clean_read_gate_opens_on_the_first_clean_essential_read() {
            using var l = Build();
            _readsFailOnConnect = true;
            await l.ConnectAsync(Device, null);
            await ConnectedAsync(l);
            await Task.Delay(100); // several ticks
            Assert.That(l.HasCleanReadSinceConnect, Is.False, "Connected, but the essential read fails");
            Current.ReadFails = false;
            await WaitForAsync(() => l.HasCleanReadSinceConnect, "the first clean read");
        }

        [Test]
        public async Task A_failed_read_threshold_of_one_degrades_on_the_first_failed_read() {
            using var l = Build(failedReadThreshold: 1);
            await l.ConnectAsync(Device, null);
            await ConnectedAsync(l);
            Current.ReadFails = true;
            await WaitForAsync(() => _faults.Faults.Count > 0, "the degraded fault");
            var fault = _faults.Faults.Single();
            Assert.That(fault.Kind, Is.EqualTo(EquipmentFaultKind.Degraded));
            Assert.That(fault.Details, Does.Contain("failed 1 ticks in a row"), "degraded on the first failed read, not the third");
        }

        [Test]
        public async Task Extra_refreshes_do_not_degrade_a_device_before_its_regular_ticks_would() {
            // Rig night 2026-12-21: refreshes came faster around a slew, so 3 failed reads fell inside 1 s.
            var clock = new DeviceHealthTrackerTest.ManualClock();
            using var l = Build(clock: clock, regularTicks: true); // the clock stands still until the test moves it
            await l.ConnectAsync(Device, null);
            await WaitForAsync(() => l.HasCleanReadSinceConnect, "the seed read");
            Current.ReadFails = true;
            for (var i = 0; i < 10; i++) {
                l.RequestRefresh();
            }
            Assert.That(_faults.Faults, Is.Empty, "ten failed reads at one moment are no outage yet");

            clock.Advance(TimeSpan.FromSeconds(4)); // where the third regular tick of a real outage falls
            l.RequestRefresh();
            await WaitForAsync(() => _faults.Faults.Count > 0, "the degraded fault");
            Assert.That(_faults.Faults.Single().Kind, Is.EqualTo(EquipmentFaultKind.Degraded));
        }

        [Test]
        public async Task A_refresh_asked_for_at_the_moment_another_one_ends_reads_the_device() {
            // A command writes to the device and asks for a refresh while a regular one ends: the value of the write must come,
            // however the two meet. Each round lets them meet a little later than the one before. A busy machine gets through
            // fewer rounds, not a longer test: on free cores a lost request shows within the first few hundred.
            const int rounds = 20_000;
            var most = TimeSpan.FromSeconds(2);
            var soon = TimeSpan.FromSeconds(10);
            int device = 0, shown = 0, lost = 0;
            using var l = new DeviceLifecycle<FakeDeviceAdapter>(this, DeviceType.Rotator, "rotator", _ => new FakeDeviceAdapter(),
                _ => { var value = Volatile.Read(ref device); return new DeviceRead(null, CommitLocked: () => Volatile.Write(ref shown, value)); },
                resetSessionLocked: () => { }, DeviceHealthTracker.DefaultThreshold, NullLogger.Instance, events: null, _faults);
            l.RefreshPeriod = TimeSpan.FromHours(1); // no regular tick may put a lost one right
            await l.ConnectAsync(Device, null);
            await WaitForAsync(() => l.HasCleanReadSinceConnect, "the seed read");

            using var meet = new Barrier(2);
            using var over = new CancellationTokenSource();
            var regular = Task.Factory.StartNew(() => {
                try {
                    while (true) {
                        meet.SignalAndWait(over.Token);
                        l.Refresh();
                    }
                } catch (OperationCanceledException) {
                    // the last round was played
                }
            }, CancellationToken.None, TaskCreationOptions.LongRunning, TaskScheduler.Default);
            var command = Task.Factory.StartNew(() => {
                try {
                    var clock = Stopwatch.StartNew();
                    for (var round = 1; round <= rounds && clock.Elapsed < most && lost == 0; round++) {
                        if (!meet.SignalAndWait(soon)) {
                            throw new TimeoutException("the regular refresh did not come");
                        }
                        Thread.SpinWait(round % 64);
                        Volatile.Write(ref device, round);
                        l.RequestRefresh();
                        // The refresh that was there first may be the one that reads it, on its own thread.
                        if (!SpinWait.SpinUntil(() => Volatile.Read(ref shown) == round, soon)) {
                            lost = round;
                        }
                    }
                } finally {
                    over.Cancel();
                }
            }, CancellationToken.None, TaskCreationOptions.LongRunning, TaskScheduler.Default);
            await Task.WhenAll(regular, command);

            Assert.That(lost, Is.Zero, "the round after which the device kept the value from before the command");
        }

        [Test]
        public async Task A_rotator_serves_its_capabilities_as_soon_as_it_reads_connected() {
            // Review of #1761: the seed refresh can be skipped or stuck behind a tick in flight, so
            // capabilities that only a refresh commits can lag the Connected state and details_ready.
            // Here every essential read is held, so no refresh completes.
            using var hold = new ManualResetEventSlim(false);
            using var rotator = new FakeRotatorDevice { HoldReads = hold };
            using var svc = new RotatorService { DeviceFactory = _ => rotator };
            try {
                await svc.ConnectAsync(new ConnectRequestDto(Device), null, CancellationToken.None);
                await WaitForAsync(() => svc.GetAsync(CancellationToken.None).Result?.State == EquipmentConnectionState.Connected, "the connect");
                var dto = await svc.GetAsync(CancellationToken.None);
                Assert.That(dto?.Capabilities, Is.EqualTo(new RotatorCapabilitiesDto(true, 0.1f)));
            } finally {
                hold.Set();
            }
        }

        [Test]
        public async Task A_dome_whose_Slewing_read_keeps_failing_is_degraded() {
            using var dome = new FakeDomeDevice(); // the service disposes it too; a second Dispose is harmless
            using var svc = new DomeService(faults: _faults) {
                RefreshPeriod = TimeSpan.FromMilliseconds(20),
                DeviceFactory = _ => dome,
            };
            await svc.ConnectAsync(new ConnectRequestDto(Device with { Type = DeviceType.Dome }), null, CancellationToken.None);
            await WaitForAsync(() => svc.GetAsync(CancellationToken.None).Result?.State == EquipmentConnectionState.Connected, "the connect");
            dome.ReadFails = true;
            await WaitForAsync(() => _faults.Faults.Count > 0, "the degraded fault");
            var fault = _faults.Faults.Single();
            Assert.That((fault.DeviceType, fault.Kind), Is.EqualTo((DeviceType.Dome, EquipmentFaultKind.Degraded)));
            Assert.That(fault.Details, Does.Contain("CAA not responding"));
        }
    }
}
