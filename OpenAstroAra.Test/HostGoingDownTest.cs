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
using OpenAstroAra.Server.Contracts;
using OpenAstroAra.Server.Contracts.WsEvents;
using OpenAstroAra.Server.Services;
using OpenAstroAra.Test.PolarAlign;
using System;
using System.Collections.Generic;
using System.Text.Json;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Test {

    /// <summary>#1901 — the one answer to "is this computer going down?", and the fault hub that holds lost devices back
    /// while it is. Its other readers are tested in their own fixtures.</summary>
    [TestFixture]
    public class HostGoingDownTest {

        private static readonly EquipmentFaultEvent MountLost = new(DeviceType.Telescope, "mount-1", "Bench Mount",
            EquipmentFaultKind.Disconnected, "stopped answering", new DateTimeOffset(2026, 12, 17, 4, 0, 0, TimeSpan.Zero));

        [Test]
        public async Task A_wait_goes_on_once_the_shutdown_is_called_off() {
            using var host = new HostGoingDown();
            Assert.That(host.IsGoingDown, Is.False);
            Assert.That(host.WaitWhileGoingDownAsync(CancellationToken.None).IsCompleted, Is.True, "nothing to wait for while the host stays up");

            host.Commit();
            var wait = host.WaitWhileGoingDownAsync(CancellationToken.None);
            Assert.That(host.IsGoingDown, Is.True);
            Assert.That(wait.IsCompleted, Is.False);

            host.CallOff();
            Assert.That(host.IsGoingDown, Is.False);
            await wait.WaitAsync(TimeSpan.FromSeconds(10));
        }

        [Test]
        public void A_computer_that_is_still_up_after_the_limit_is_not_going_down() {
            var clock = new ManualMountClock();
            using var host = new HostGoingDown(clock);
            var calledOff = 0;
            host.CalledOff += (_, _) => calledOff++;

            host.Commit();
            clock.Advance(HostGoingDown.Limit - TimeSpan.FromSeconds(1));
            Assert.That(host.IsGoingDown, Is.True);

            clock.Advance(TimeSpan.FromSeconds(1));
            Assert.That(host.IsGoingDown, Is.False, "systemd took the power off and nothing came of it");
            Assert.That(calledOff, Is.EqualTo(1));
        }

        [Test]
        public async Task A_stopping_daemon_stays_quiet_to_its_end() {
            var clock = new ManualMountClock();
            using var stopping = new CancellationTokenSource();
            using var host = new HostGoingDown(clock, stopping.Token);
            await stopping.CancelAsync();
            using var ended = new CancellationTokenSource();
            var wait = host.WaitWhileGoingDownAsync(ended.Token);

            host.Commit();
            clock.Advance(HostGoingDown.Limit);
            Assert.That(host.IsGoingDown, Is.True, "a stop is never taken back");
            Assert.That(wait.IsCompleted, Is.False);

            await ended.CancelAsync();
            await Assert.ThatAsync(() => wait, Throws.InstanceOf<OperationCanceledException>(), "the waiter's own stop ends it");
        }

        private static async Task UntilAsync(Func<bool> condition, string what) {
            var deadline = DateTime.UtcNow + TimeSpan.FromSeconds(10);
            while (!condition()) {
                Assert.That(DateTime.UtcNow, Is.LessThan(deadline), $"timed out waiting for {what}");
                await Task.Delay(2);
            }
        }

        private static (EquipmentFaultHub Hub, List<string> Events, Mock<IFaultLogService> Log, List<EquipmentFaultEvent> Heard) BuildHub(HostGoingDown host) {
            var events = new List<string>();
            var ws = new Mock<IWsBroadcaster>();
            ws.Setup(w => w.PublishAsync(It.IsAny<WsEvent>(), It.IsAny<JsonElement>(), It.IsAny<CancellationToken>()))
                .Callback<WsEvent, JsonElement, CancellationToken>((e, _, _) => events.Add(e.Token)).Returns(Task.CompletedTask);
            var log = new Mock<IFaultLogService>();
            var hub = new EquipmentFaultHub(ws.Object, logger: null, log.Object, host);
            var heard = new List<EquipmentFaultEvent>();
            hub.Subscribe(heard.Add);
            return (hub, events, log, heard);
        }

        [Test]
        public void A_device_lost_while_the_host_goes_down_is_a_fault_only_if_the_host_stays_up() {
            using var host = new HostGoingDown();
            var (hub, events, log, heard) = BuildHub(host);

            host.Commit();
            hub.Publish(MountLost);
            Assert.Multiple(() => {
                Assert.That(heard, Is.Empty, "no reaction: no reconnect ladder, no park");
                Assert.That(events, Is.Empty, "no alert");
                log.Verify(l => l.RecordFaultAsync(It.IsAny<EquipmentFaultEvent>(), It.IsAny<CancellationToken>()), Times.Never);
            });

            host.CallOff();
            Assert.Multiple(() => {
                Assert.That(heard, Is.EqualTo(new[] { MountLost }), "the device is really lost");
                Assert.That(events, Is.EqualTo(new[] { WsEventCatalog.EquipmentFault.Token }));
                log.Verify(l => l.RecordFaultAsync(MountLost, It.IsAny<CancellationToken>()), Times.Once);
            });
        }

        /// <summary>Hands everything on to the hub and says when a fault has arrived there.</summary>
        private sealed class TellingSink(IEquipmentFaultSink hub) : IEquipmentFaultSink {
            private int _arrived;
            public bool FaultArrived => Volatile.Read(ref _arrived) > 0;
            public void Publish(EquipmentFaultEvent fault) {
                hub.Publish(fault);
                Interlocked.Increment(ref _arrived);
            }
            public void Recovered(EquipmentFaultEvent fault) => hub.Recovered(fault);
            public void LossIsOver(DeviceType type, string? deviceId) => hub.LossIsOver(type, deviceId);
        }

        // A replay would start the reaction to a loss that is over: with the abort and park policy, a park out of nowhere.
        [TestCase("connects it again")]
        [TestCase("connects another mount")]
        [TestCase("disconnects it")]
        public async Task A_lost_mount_that_the_person_dealt_with_before_the_shutdown_was_called_off_is_no_fault(string what) {
            using var host = new HostGoingDown();
            var (hub, events, _, heard) = BuildHub(host);
            var devices = new List<FakeTelescopeDevice>();
            var sink = new TellingSink(hub);
            using var mount = new TelescopeService(faults: sink) {
                DeviceFactory = _ => { var device = new FakeTelescopeDevice(); devices.Add(device); return device; },
                RefreshPeriod = TimeSpan.FromMilliseconds(5),
            };
            EquipmentConnectionState? State() => mount.GetAsync(CancellationToken.None).Result?.State;
            var record = new DiscoveredDeviceDto("mount-1", "Bench Mount", DeviceType.Telescope, "localhost", "127.0.0.1", 11111, 0, false);
            await mount.ConnectAsync(new ConnectRequestDto(record), null, CancellationToken.None);
            await UntilAsync(() => State() == EquipmentConnectionState.Connected, "the mount");

            host.Commit();
            devices[0].Answers = false;
            // The state says so first, the fault follows: what the person does comes after both.
            await UntilAsync(() => State() == EquipmentConnectionState.Error && sink.FaultArrived, "the loss");
            switch (what) {
                case "connects it again":
                    await mount.ConnectAsync(new ConnectRequestDto(record), null, CancellationToken.None);
                    break;
                case "connects another mount":
                    await mount.ConnectAsync(new ConnectRequestDto(record with { UniqueId = "mount-2" }), null, CancellationToken.None);
                    break;
                case "disconnects it":
                    await mount.DisconnectAsync(null, CancellationToken.None);
                    break;
            }
            await UntilAsync(() => State() == (what == "disconnects it" ? EquipmentConnectionState.Disconnected : EquipmentConnectionState.Connected), what);
            host.CallOff();

            Assert.That(heard, Is.Empty, "no reconnect ladder, no park");
            Assert.That(events, Is.Empty, "nobody heard that it was gone");
        }

        [Test]
        public void One_switch_that_is_back_does_not_hide_the_loss_of_another() {
            using var host = new HostGoingDown();
            var (hub, _, _, heard) = BuildHub(host);
            var lost = MountLost with { DeviceType = DeviceType.Switch, DeviceId = "box-1" };
            host.Commit();
            hub.Publish(lost);
            hub.LossIsOver(DeviceType.Switch, "box-2");
            host.CallOff();

            Assert.That(heard, Is.EqualTo(new[] { lost }));
        }

        [Test]
        public void A_device_that_came_back_before_the_shutdown_was_called_off_is_no_fault() {
            using var host = new HostGoingDown();
            var (hub, events, _, heard) = BuildHub(host);

            host.Commit();
            hub.Publish(MountLost);
            hub.Recovered(MountLost);
            host.CallOff();

            Assert.That(heard, Is.Empty);
            Assert.That(events, Is.Empty, "nobody heard that it was gone");
        }
    }
}
