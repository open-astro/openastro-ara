#region "copyright"

/*
    Copyright (c) 2026 Open Astro and the OpenAstro Ara contributors

    This file is part of OpenAstro Ara (forked from N.I.N.A.).

    This Source Code Form is subject to the terms of the Mozilla Public
    License, v. 2.0. If a copy of the MPL was not distributed with this
    file, You can obtain one at http://mozilla.org/MPL/2.0/.
*/

#endregion "copyright"

using Moq;
using NUnit.Framework;
using OpenAstroAra.Core.Enums;
using OpenAstroAra.Core.Model;
using OpenAstroAra.Sequencer.Connections;
using OpenAstroAra.Sequencer.Container;
using OpenAstroAra.Sequencer.SequenceItem.Switch;
using OpenAstroAra.Server.Contracts;
using OpenAstroAra.Server.Services;
using System;
using System.Collections.Concurrent;
using System.Collections.Generic;
using System.Linq;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Test {

    /// <summary>#1545 — the Set Switch Value step on the real switch service over fake switches: it writes to the port
    /// that it names, or it fails and says why. A port can carry power to the gear, so it never writes to another one.</summary>
    [TestFixture]
    public class SetSwitchValueStepTest {

        private sealed record Port(double Max = 1, bool CanWrite = true);

        private sealed class Hub(params Port[] ports) : FakeDeviceAdapter, ISwitchDevice {
            private readonly ConcurrentDictionary<short, double> _values = new();
            /// <summary>The ports whose value cannot be read now.</summary>
            public ConcurrentDictionary<short, bool> Unreadable { get; } = new();
            /// <summary>Every write that reached the switch, in order.</summary>
            public ConcurrentQueue<(short Port, double Value)> Writes { get; } = new();
            /// <summary>Runs after the switch took a write (throw: the answer is lost).</summary>
            public volatile Action? AfterWrite;

            public short MaxSwitch { get { ThrowIfReadFails(); return (short)ports.Length; } }
            public string GetSwitchName(short id) => $"Port {id}";
            public string GetSwitchDescription(short id) => "";
            public double GetSwitchValue(short id) =>
                Unreadable.ContainsKey(id) ? throw new InvalidOperationException("no value") : _values.GetValueOrDefault(id);
            public double MinSwitchValue(short id) => 0;
            public double MaxSwitchValue(short id) => ports[id].Max;
            public double SwitchStep(short id) => 1;
            public bool CanWrite(short id) => ports[id].CanWrite;
            public void SetSwitchValue(short id, double value) {
                Writes.Enqueue((id, value));
                _values[id] = value;
                AfterWrite?.Invoke();
            }
            public IList<string> SupportedActions => [];
            public string Action(string actionName, string actionParameters) => throw new ASCOM.NotImplementedException(actionName);
        }

        private const string Power = "Power Box";
        private const string Relays = "Relay Box";

        private readonly Dictionary<string, Hub> _hubs = new();
        private SwitchService _switches = null!;

        [SetUp]
        public void SetUp() {
            _hubs.Clear();
            _switches = Service();
        }

        [TearDown]
        public void TearDown() {
            _switches.Dispose();
            foreach (var hub in _hubs.Values) {
                hub.Dispose();
            }
        }

        private SwitchService Service(IProfileStore? profiles = null, Func<ICameraService?>? camera = null) =>
            new(profileStore: profiles, cameraProbe: camera) {
                DeviceFactory = d => _hubs[d.UniqueId],
                RefreshPeriod = TimeSpan.FromMilliseconds(20),
                ReadbackSettleWindow = TimeSpan.FromMilliseconds(1),
            };

        private static DiscoveredDeviceDto Record(string name, int number) => new(
            UniqueId: name, Name: name, Type: DeviceType.Switch, HostName: "127.0.0.1", IpAddress: "127.0.0.1",
            // Two switches with one number are on two servers.
            IpPort: name == Power ? 11111 : 11112, AlpacaDeviceNumber: number, UseHttps: false);

        private async Task<Hub> ConnectedAsync(string name, int number, params Port[] ports) {
            var hub = _hubs[name] = new Hub(ports);
            await DialAsync(name, number);
            await WaitForAsync(() => _switches.HasCleanReadSinceConnect(name), $"the first clean read of {name}");
            return hub;
        }

        private Task<OperationAcceptedDto> DialAsync(string name, int number) =>
            _switches.ConnectAsync(new ConnectRequestDto(Record(name, number)), null, CancellationToken.None);

        private bool IsConnected(string name) =>
            _switches.GetAsync(name, CancellationToken.None).Result?.State == EquipmentConnectionState.Connected;

        // The link to the switch dies, and Ara notices.
        private void DropOff(string name) {
            _hubs[name].Answers = false;
            Assert.That(SpinWait.SpinUntil(() => !IsConnected(name), TimeSpan.FromSeconds(10)), Is.True, $"{name} is still connected");
        }

        private static async Task WaitForAsync(Func<bool> condition, string what) {
            var deadline = DateTime.UtcNow + TimeSpan.FromSeconds(10);
            while (!condition()) {
                Assert.That(DateTime.UtcNow, Is.LessThan(deadline), $"timed out waiting for {what}");
                await Task.Delay(5);
            }
        }

        // A value that is read after this call comes from a refresh that began after it.
        private static Task FreshReadsAsync(Hub hub, int reads = 2) {
            var before = hub.Reads;
            return WaitForAsync(() => hub.Reads >= before + reads, "the next reads");
        }

        private static async Task<EquipmentRefusedException> RefusedAsync(SetSwitchValue step) =>
            (await Assert.ThrowsAsync<EquipmentRefusedException>(() => step.Execute(new Progress<ApplicationStatus>(), CancellationToken.None)))!;

        /// <summary>Runs the step as a plan does, and gives the reason that the plan reports, or null.</summary>
        private static async Task<string?> RunInAPlanAsync(SetSwitchValue step) {
            var root = new SequenceRootContainer();
            string? reason = null;
            root.FailureEvent += (_, failure) => {
                if (step.Status == SequenceEntityStatus.FAILED) {
                    reason = failure.Exception.Message;
                }
                return Task.CompletedTask;
            };
            root.Add(step);
            await step.Run(new Progress<ApplicationStatus>(), CancellationToken.None);
            return reason;
        }

        // ── The switch is not there ──────────────────────────────────────────────────────────────

        [Test]
        public async Task A_step_whose_switch_drops_off_while_it_runs_fails_and_says_so() {
            var hub = await ConnectedAsync(Power, 0, new Port());
            hub.AfterWrite = () => { DropOff(Power); throw new InvalidOperationException("no answer"); };
            var step = new SetSwitchValue(_switches) { Value = 1, Attempts = 2 };

            var reason = await RunInAPlanAsync(step);

            Assert.That(step.Status, Is.EqualTo(SequenceEntityStatus.FAILED));
            Assert.That(reason, Is.EqualTo("Switch 'Power Box' is not connected."));
            Assert.That(hub.Writes, Has.Count.EqualTo(1));
        }

        [Test]
        public async Task A_step_without_its_switch_fails_its_check_in_the_words_of_the_refusal() {
            foreach (var (number, reason) in new[] { (-1, "No switch is connected."), (4, "Switch number 4 is not connected.") }) {
                var step = new SetSwitchValue(_switches) { AlpacaDeviceNumber = number };

                var refusal = await RefusedAsync(step);

                Assert.That(refusal.Cause, Is.EqualTo(EquipmentRefusalCause.NotConnected));
                Assert.That(refusal.Message, Is.EqualTo(reason));
                Assert.That(step.Validate(), Is.False);
                Assert.That(step.Issues, Is.EqualTo(new[] { reason }));
            }
        }

        [Test]
        public async Task A_step_after_the_daemon_began_to_stop_is_refused_as_not_connected() {
            var hub = await ConnectedAsync(Power, 0, new Port());
            _switches.Dispose();

            var refusal = await RefusedAsync(new SetSwitchValue(_switches));

            Assert.That(refusal.Cause, Is.EqualTo(EquipmentRefusalCause.NotConnected));
            Assert.That(hub.Writes, Is.Empty);
        }

        // ── Never another switch ─────────────────────────────────────────────────────────────────

        [Test]
        public async Task A_step_for_the_first_switch_does_not_go_to_the_second_when_the_first_dropped_off() {
            await ConnectedAsync(Power, 0, new Port());
            var relays = await ConnectedAsync(Relays, 3, new Port());
            DropOff(Power);
            var step = new SetSwitchValue(_switches) { Value = 1 };

            var refusal = await RefusedAsync(step);

            Assert.That(refusal.Cause, Is.EqualTo(EquipmentRefusalCause.NotConnected));
            Assert.That(refusal.Message, Does.StartWith("The first switch, 'Power Box', is not connected."));
            Assert.That(step.Validate(), Is.False);
            Assert.That(relays.Writes, Is.Empty);
        }

        [Test]
        public async Task A_step_for_a_number_that_two_switches_have_is_refused_also_when_one_dropped_off() {
            await ConnectedAsync(Power, 0, new Port());
            var relays = await ConnectedAsync(Relays, 0, new Port());
            DropOff(Power);

            var refusal = await RefusedAsync(new SetSwitchValue(_switches) { AlpacaDeviceNumber = 0, Value = 1 });

            Assert.That(refusal.Cause, Is.EqualTo(EquipmentRefusalCause.NotKnown));
            Assert.That(refusal.Message, Does.Contain("'Power Box' and 'Relay Box'"));
            Assert.That(relays.Writes, Is.Empty);
        }

        [Test]
        public async Task The_check_uses_the_range_of_the_switch_that_the_step_names() {
            await ConnectedAsync(Power, 0, new Port(Max: 1));
            var dimmers = await ConnectedAsync(Relays, 3, new Port(Max: 1), new Port(Max: 255));
            // The order in which a saved plan is read: the value first, the switch last.
            var step = new SetSwitchValue(_switches) { Value = 200 };
            step.SwitchIndex = 1;
            step.AlpacaDeviceNumber = 3;

            Assert.That(await RunInAPlanAsync(step), Is.Null);
            Assert.That(dimmers.Writes, Is.EqualTo(new[] { ((short)1, 200.0) }));

            step.Value = 300;
            Assert.That(step.Validate(), Is.False);
            Assert.That(step.Issues.Single(), Does.Contain("255"));
        }

        // ── Never another port ───────────────────────────────────────────────────────────────────

        [Test]
        public async Task A_step_counts_the_writable_ports_only() {
            var hub = await ConnectedAsync(Power, 0, new Port(), new Port(CanWrite: false), new Port());

            Assert.That(await RunInAPlanAsync(new SetSwitchValue(_switches) { SwitchIndex = 1, Value = 1 }), Is.Null);

            Assert.That(hub.Writes, Is.EqualTo(new[] { ((short)2, 1.0) }));
        }

        [Test]
        public async Task A_port_past_the_last_one_fails_the_step_and_says_how_many_there_are() {
            var hub = await ConnectedAsync(Power, 0, new Port(), new Port(CanWrite: false), new Port());
            var step = new SetSwitchValue(_switches) { SwitchIndex = 2, Value = 1 };

            var refusal = await RefusedAsync(step);

            Assert.That(refusal.Cause, Is.EqualTo(EquipmentRefusalCause.NotSupported));
            Assert.That(refusal.Message, Is.EqualTo("Switch 'Power Box' has no writable port #2. Its writable ports are #0 to #1."));
            Assert.That(step.Validate(), Is.False);
            Assert.That(step.Issues, Is.EqualTo(new[] { refusal.Message }));
            Assert.That(hub.Writes, Is.Empty);
        }

        [Test]
        public async Task A_switch_with_sensors_only_has_no_port_to_set() {
            await ConnectedAsync(Power, 0, new Port(CanWrite: false));

            var refusal = await RefusedAsync(new SetSwitchValue(_switches));

            Assert.That(refusal.Cause, Is.EqualTo(EquipmentRefusalCause.NotSupported));
            Assert.That(refusal.Message, Is.EqualTo("Switch 'Power Box' has no writable port."));
        }

        [Test]
        public async Task A_port_that_fails_to_read_keeps_its_place() {
            var hub = await ConnectedAsync(Power, 0, new Port(), new Port(), new Port());
            hub.Unreadable[1] = true;
            await FreshReadsAsync(hub);

            Assert.That(await RunInAPlanAsync(new SetSwitchValue(_switches) { SwitchIndex = 1, Value = 1 }), Is.Null);
            Assert.That(await RunInAPlanAsync(new SetSwitchValue(_switches) { SwitchIndex = 2, Value = 1 }), Is.Null);

            Assert.That(hub.Writes, Is.EqualTo(new[] { ((short)1, 1.0), ((short)2, 1.0) }));
        }

        [Test]
        public async Task A_port_that_was_never_read_makes_the_ports_after_it_unsure_but_not_the_ones_before_it() {
            var hub = _hubs[Power] = new Hub(new Port(), new Port(), new Port());
            hub.Unreadable[1] = true;
            await DialAsync(Power, 0);
            await WaitForAsync(() => _switches.HasCleanReadSinceConnect(Power), "the first clean read");

            foreach (short index in new short[] { 1, 2 }) {
                var refusal = await RefusedAsync(new SetSwitchValue(_switches) { SwitchIndex = index, Value = 1 });
                Assert.That(refusal.Cause, Is.EqualTo(EquipmentRefusalCause.NotKnown));
                Assert.That(refusal.Message, Does.StartWith("Ara cannot read port 1 of switch 'Power Box'"));
            }
            Assert.That(await RunInAPlanAsync(new SetSwitchValue(_switches) { Value = 1 }), Is.Null);

            Assert.That(hub.Writes, Is.EqualTo(new[] { ((short)0, 1.0) }));
        }

        // The step editor shows the names of this list and saves the place that the list gives.
        [Test]
        public async Task The_port_list_gives_each_port_the_place_that_the_step_writes_to() {
            var hub = await ConnectedAsync(Power, 0, new Port(), new Port(CanWrite: false), new Port(), new Port());
            hub.Unreadable[2] = true;
            await FreshReadsAsync(hub);

            var ports = (await _switches.GetAsync(Power, CancellationToken.None))!.Ports;
            Assert.That(ports.Select(p => (p.Id, p.WritableIndex)), Is.EqualTo(new (int, int?)[] { (0, 0), (1, null), (3, 2) }));

            foreach (var port in ports.Where(p => p.WritableIndex is not null)) {
                hub.Writes.Clear();
                Assert.That(await RunInAPlanAsync(new SetSwitchValue(_switches) { SwitchIndex = (short)port.WritableIndex!, Value = 1 }), Is.Null);
                Assert.That(hub.Writes, Is.EqualTo(new[] { ((short)port.Id, 1.0) }));
            }
        }

        [Test]
        public async Task The_port_list_gives_no_place_to_a_port_whose_place_is_not_sure() {
            var hub = _hubs[Power] = new Hub(new Port(), new Port(), new Port());
            hub.Unreadable[1] = true;
            await DialAsync(Power, 0);
            await WaitForAsync(() => _switches.HasCleanReadSinceConnect(Power), "the first clean read");

            var ports = (await _switches.GetAsync(Power, CancellationToken.None))!.Ports;

            Assert.That(ports.Select(p => (p.Id, p.WritableIndex)), Is.EqualTo(new (int, int?)[] { (0, 0), (2, null) }));
        }

        // An unplugged temperature probe on a power box: its port never has a value.
        [Test]
        public async Task A_sensor_that_was_never_read_makes_no_port_unsure() {
            var hub = _hubs[Power] = new Hub(new Port(CanWrite: false), new Port());
            hub.Unreadable[0] = true;
            await DialAsync(Power, 0);
            await WaitForAsync(() => _switches.HasCleanReadSinceConnect(Power), "the first clean read");

            Assert.That(await RunInAPlanAsync(new SetSwitchValue(_switches) { Value = 1 }), Is.Null);

            Assert.That(hub.Writes, Is.EqualTo(new[] { ((short)1, 1.0) }));
        }

        [Test]
        public async Task A_step_that_was_checked_before_the_ports_were_read_passes_once_they_are() {
            var hub = _hubs[Power] = new Hub(new Port());
            using var release = new ManualResetEventSlim(false);
            hub.HoldReads = release;
            await DialAsync(Power, 0);
            await WaitForAsync(() => IsConnected(Power), "the connect");
            var step = new SetSwitchValue(_switches) { Value = 1 };
            try {
                Assert.That(step.Validate(), Is.False);
                Assert.That((await RefusedAsync(step)).Message, Is.EqualTo("Ara has not read the ports of switch 'Power Box' yet."));
            } finally {
                hub.HoldReads = null;
                release.Set();
            }
            await WaitForAsync(() => _switches.HasCleanReadSinceConnect(Power), "the first clean read");

            Assert.That(await RunInAPlanAsync(step), Is.Null);
            Assert.That(hub.Writes, Has.Count.EqualTo(1));
        }

        // ── The write itself ─────────────────────────────────────────────────────────────────────

        // The answer to a write can get lost after the switch took it. The read-back watch (§42.4) then still knew the
        // value from before, saw another one, and wrote the old one again by itself.
        [Test]
        public async Task A_failed_write_that_worked_after_all_is_not_undone() {
            var hub = await ConnectedAsync(Power, 0, new Port());
            Assert.That(await RunInAPlanAsync(new SetSwitchValue(_switches) { Value = 0 }), Is.Null);
            hub.AfterWrite = () => throw new InvalidOperationException("no answer");

            var reason = await RunInAPlanAsync(new SetSwitchValue(_switches) { Value = 1 });
            await FreshReadsAsync(hub, 12); // the watch acts after three reads

            Assert.That(reason, Does.Contain("no answer"));
            Assert.That(hub.Writes, Is.EqualTo(new[] { ((short)0, 0.0), ((short)0, 1.0) }));
        }

        [Test]
        public async Task A_failed_write_from_the_app_that_worked_after_all_is_not_undone() {
            var hub = await ConnectedAsync(Power, 0, new Port());
            Task Set(double value) => _switches.SetValueAsync(Power, new SwitchValueRequestDto(PortId: 0, Value: value), CancellationToken.None);
            await Set(0);
            hub.AfterWrite = () => throw new InvalidOperationException("no answer");

            await Assert.ThatAsync(() => Set(1), Throws.Exception);
            await FreshReadsAsync(hub, 12); // the watch acts after three reads

            Assert.That(hub.Writes, Is.EqualTo(new[] { ((short)0, 0.0), ((short)0, 1.0) }));
        }

        [Test]
        public async Task A_switch_that_drops_off_while_the_camera_is_asked_about_the_fan_is_not_written() {
            _switches.Dispose();
            var profiles = new InMemoryProfileStore();
            profiles.PutCoolingFan(new CoolingFanDto(Power, 0));
            var dropsOff = false;
            var camera = new Mock<ICameraService>();
            camera.Setup(c => c.GetAsync(It.IsAny<CancellationToken>())).Returns(() => {
                if (Volatile.Read(ref dropsOff)) {
                    DropOff(Power);
                }
                return Task.FromResult<CameraDto?>(null); // no camera: the fan may stop
            });
            _switches = Service(profiles, () => camera.Object);
            var hub = await ConnectedAsync(Power, 0, new Port());
            var step = new SetSwitchValue(_switches) { Value = 0 };
            Volatile.Write(ref dropsOff, true);

            var refusal = await RefusedAsync(step);

            Assert.That(refusal.Cause, Is.EqualTo(EquipmentRefusalCause.NotConnected));
            Assert.That(hub.Writes, Is.Empty);
        }

        [Test]
        public async Task A_plan_built_without_switches_refuses_the_step() {
            var step = HeadlessSequencerFactory.WithDefaults().GetItem<SetSwitchValue>();

            var refusal = await RefusedAsync(step);

            Assert.That(refusal.Cause, Is.EqualTo(EquipmentRefusalCause.NotSupported));
            Assert.That(step.Validate(), Is.False);
        }
    }
}
