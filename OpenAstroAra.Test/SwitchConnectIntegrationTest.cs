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
using OpenAstroAra.Sequencer.SequenceItem.Switch;
using OpenAstroAra.Server.Contracts;
using OpenAstroAra.Server.Services;
using System;
using System.Linq;
using System.Net.Http;
using System.Threading;
using System.Threading.Tasks;
using DeviceType = OpenAstroAra.Server.Contracts.DeviceType;

namespace OpenAstroAra.Test {

    /// <summary>
    /// §14e — live integration test for <see cref="SwitchService"/>, the first device with a
    /// control action. Discovers a Switch from a running ASCOM OmniSim, connects, reads its ports,
    /// writes a writable port via <see cref="SwitchService.SetValueAsync"/>, and verifies the
    /// cached value reflects the write. Runs in the <c>alpaca-sim-integration</c> CI job. #1134 — a
    /// real switch powers real gear (the ASIAIR's 12 V ports), so on real gear only the read-only case
    /// runs unless <c>ARA_ALPACA_ALLOW_MOTION=1</c>; the write cases then put the port back.
    /// </summary>
    [TestFixture]
    [Category("Integration")]
    public class SwitchConnectIntegrationTest : OmniSimIntegrationFixture {

        protected override string DeviceName => "Switch";

        /// <summary>#1134 — the case that runs on every switch: connect, read the ports, a repeat
        /// connect stays connected, disconnect. No output is written.</summary>
        [Test]
        public async Task Connect_reads_ports_without_writing_then_disconnects() {
            var device = await DiscoverAsync().ConfigureAwait(false);
            Assert.That(device, Is.Not.Null, "no Switch found (OmniSim discovery or ARA_ALPACA_URL)");

            using var svc = new SwitchService();
            var n = device!.UniqueId;
            await svc.ConnectAsync(new ConnectRequestDto(device!), idempotencyKey: null, CancellationToken.None).ConfigureAwait(false);
            var connected = await PollUntilAsync(svc, n, s => s != EquipmentConnectionState.Connecting).ConfigureAwait(false);
            Assert.That(connected!.State, Is.EqualTo(EquipmentConnectionState.Connected));
            try {
                Assert.That(connected.Ports, Is.Not.Empty, "the Switch should expose ports");
                Assert.That(connected.Ports.Select(p => p.Id), Is.Unique, "each port has its own id");
                await svc.ConnectAsync(new ConnectRequestDto(device!), idempotencyKey: null, CancellationToken.None).ConfigureAwait(false);
                var stillConnected = await svc.GetAsync(n, CancellationToken.None).ConfigureAwait(false);
                Assert.That(stillConnected!.State, Is.EqualTo(EquipmentConnectionState.Connected),
                    "a repeat connect to the same connected device must stay Connected");
                Assert.That((await svc.GetAsync(n, CancellationToken.None).ConfigureAwait(false))!.Ports, Is.Not.Empty, "and still lists its ports");
            } finally {
                await svc.DisconnectAsync(n, null, CancellationToken.None).ConfigureAwait(false);
            }
            var disconnected = await PollUntilAsync(svc, n, s => s == EquipmentConnectionState.Disconnected).ConfigureAwait(false);
            Assert.That(disconnected!.State, Is.EqualTo(EquipmentConnectionState.Disconnected));
        }

        [Test]
        public async Task Connect_reads_ports_writes_one_then_disconnects() {
            RequireMotionOptIn("writes a switch output (it may power gear off)");
            var device = await DiscoverAsync().ConfigureAwait(false);
            Assert.That(device, Is.Not.Null, "no Switch device discovered from the running OmniSim");

            using var svc = new SwitchService();

            var n = device!.UniqueId;
            await svc.ConnectAsync(new ConnectRequestDto(device!), idempotencyKey: null, CancellationToken.None).ConfigureAwait(false);
            var connected = await PollUntilAsync(svc, n, s => s != EquipmentConnectionState.Connecting).ConfigureAwait(false);
            Assert.That(connected, Is.Not.Null, "connection never left the Connecting state");
            Assert.That(connected!.State, Is.EqualTo(EquipmentConnectionState.Connected));
            Assert.That(connected.Ports, Is.Not.Empty, "the simulated Switch should expose ports");

            // Idempotency (§60.5): a repeat connect to the same connected device is a no-op accept.
            await svc.ConnectAsync(new ConnectRequestDto(device!), idempotencyKey: null, CancellationToken.None).ConfigureAwait(false);
            var stillConnected = await svc.GetAsync(n, CancellationToken.None).ConfigureAwait(false);
            Assert.That(stillConnected!.State, Is.EqualTo(EquipmentConnectionState.Connected),
                "a repeat connect to the same connected device must stay Connected");

            // Find a writable port and flip it between its min and max, then confirm the read-back.
            var writable = connected.Ports.FirstOrDefault(p => p.CanWrite && p.Max > p.Min);
            if (writable is not null) {
                var target = Math.Abs(writable.Value - writable.Max) < double.Epsilon ? writable.Min : writable.Max;
                try {
                    await svc.SetValueAsync(n, new SwitchValueRequestDto(writable.Id, target), CancellationToken.None).ConfigureAwait(false);

                    var updated = await PollUntilPortAsync(svc, n, writable.Id, target).ConfigureAwait(false);
                    Assert.That(updated, Is.Not.Null, "port never reflected the written value");
                    Assert.That(updated!.Value, Is.EqualTo(target).Within(1e-6),
                        "the cached port value should reflect the SetValue write");
                } finally {
                    if (OnRealGear) {
                        await svc.SetValueAsync(n, new SwitchValueRequestDto(writable.Id, writable.Value), CancellationToken.None).ConfigureAwait(false);
                    }
                }
            } else {
                Assert.Warn("no writable port on the simulated Switch — write path not exercised");
            }

            await svc.DisconnectAsync(n, null, CancellationToken.None).ConfigureAwait(false);
            var disconnected = await PollUntilAsync(svc, n, s => s == EquipmentConnectionState.Disconnected).ConfigureAwait(false);
            Assert.That(disconnected!.State, Is.EqualTo(EquipmentConnectionState.Disconnected));
        }

        /// <summary>#1545 — the same <see cref="SwitchService"/> also serves the Sequencer: a Set Switch Value step finds
        /// its port by its place among the writable ones, checks the range and writes the live device.</summary>
        [Test]
        public async Task A_set_switch_value_step_drives_the_live_device() {
            RequireMotionOptIn("writes a switch output (it may power gear off)");
            var device = await DiscoverAsync().ConfigureAwait(false);
            Assert.That(device, Is.Not.Null, "no Switch device discovered from the running OmniSim");

            using var svc = new SwitchService();
            var n = device!.UniqueId;
            await svc.ConnectAsync(new ConnectRequestDto(device!), idempotencyKey: null, CancellationToken.None).ConfigureAwait(false);
            var connected = await PollUntilAsync(svc, n, s => s != EquipmentConnectionState.Connecting).ConfigureAwait(false);
            Assert.That(connected!.State, Is.EqualTo(EquipmentConnectionState.Connected));
            Assert.That(connected.Ports, Is.Not.Empty);

            try {
                var writable = connected.Ports.Where(p => p.CanWrite).ToList();
                var index = writable.FindIndex(p => p.Max > p.Min);
                if (index < 0) {
                    Assert.Warn("no writable port with a usable range on the simulated Switch — the step was not exercised");
                    return;
                }
                var port = writable[index];
                var newValue = Math.Abs(port.Value - port.Max) < double.Epsilon ? port.Min : port.Max;
                var step = new SetSwitchValue(svc) { SwitchIndex = (short)index, Value = newValue };
                Assert.That(step.Validate(), Is.True, string.Join(", ", step.Issues));
                try {
                    await step.Execute(new Progress<ApplicationStatus>(), CancellationToken.None).ConfigureAwait(false);

                    var updated = await PollUntilPortAsync(svc, n, port.Id, newValue).ConfigureAwait(false);
                    Assert.That(updated!.Value, Is.EqualTo(newValue).Within(1e-6), "the step's write should show in the port list");
                } finally {
                    if (OnRealGear) {
                        await svc.SetPortAsync(-1, (short)index, port.Value, CancellationToken.None).ConfigureAwait(false);
                    }
                }
            } finally {
                await svc.DisconnectAsync(n, null, CancellationToken.None).ConfigureAwait(false);
            }
            var disconnected = await PollUntilAsync(svc, n, s => s == EquipmentConnectionState.Disconnected).ConfigureAwait(false);
            Assert.That(disconnected!.State, Is.EqualTo(EquipmentConnectionState.Disconnected));
        }

        private static async Task<SwitchDto?> PollUntilAsync(SwitchService svc, string deviceId, Func<EquipmentConnectionState, bool> predicate) {
            for (var i = 0; i < 50; i++) {
                var dto = await svc.GetAsync(deviceId, CancellationToken.None).ConfigureAwait(false);
                if (dto is not null && predicate(dto.State)) {
                    return dto;
                }
                await Task.Delay(TimeSpan.FromMilliseconds(200)).ConfigureAwait(false);
            }
            return await svc.GetAsync(deviceId, CancellationToken.None).ConfigureAwait(false);
        }

        private static async Task<SwitchPortDto?> PollUntilPortAsync(SwitchService svc, string deviceId, int portId, double target) {
            for (var i = 0; i < 40; i++) {
                var dto = await svc.GetAsync(deviceId, CancellationToken.None).ConfigureAwait(false);
                var port = dto?.Ports.FirstOrDefault(p => p.Id == portId);
                if (port is not null && Math.Abs(port.Value - target) < 1e-6) {
                    return port;
                }
                await Task.Delay(TimeSpan.FromMilliseconds(200)).ConfigureAwait(false);
            }
            var final = await svc.GetAsync(deviceId, CancellationToken.None).ConfigureAwait(false);
            return final?.Ports.FirstOrDefault(p => p.Id == portId);
        }
    }
}
