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
using OpenAstroAra.Equipment.Equipment.MyRotator;
using OpenAstroAra.Server.Contracts;
using OpenAstroAra.Server.Services;
using System;
using System.Collections.Generic;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Test {

    /// <summary>A command that comes while a refresh is under way: that refresh may have read the device before the
    /// command, so the service asks for one more after it. Without it the app shows the old state until the next regular
    /// tick. The focuser's position has its own tests in <see cref="FocuserBacklashServiceTest"/>.</summary>
    [TestFixture]
    public class RefreshAfterCommandTest {

        private static readonly TimeSpan NoTick = TimeSpan.FromHours(1);

        private sealed class FaultSink : IEquipmentFaultSink {
            public readonly TaskCompletionSource Published = new(TaskCreationOptions.RunContinuationsAsynchronously);
            public void Publish(EquipmentFaultEvent fault) => Published.TrySetResult();
        }

        /// <summary>A service over a fake device. <see cref="Send"/> ends when the command is over, with the refresh it
        /// asked for.</summary>
        private sealed class Rig : IDisposable {
            public required IDisposable Service { get; init; }
            public required FakeDeviceAdapter Device { get; init; }
            public required Func<ConnectRequestDto, Task> Connect { get; init; }
            public required Func<CancellationToken, Task> Send { get; init; }
            public void Dispose() => Service.Dispose();
        }

        private static readonly Dictionary<string, Func<Rig>> Commands = new() {
            ["rotator move"] = () => Rotator(new FakeRotatorDevice(), (svc, device, ct) => InBackground(end => device.OnMove = _ => end.Mark(),
                () => svc.MoveAsync(new RotatorMoveRequestDto(20, false), null, ct), ct)),
            ["rotator reverse"] = () => Rotator(new FakeRotatorDevice(), (svc, device, ct) => InBackground(end => device.OnCommand = end.Mark,
                () => svc.SetReverseAsync(new RotatorReverseRequestDto(true), null, ct), ct)),
            ["rotator sync"] = () => Rotator(new FakeRotatorDevice(), (svc, device, ct) => InBackground(end => device.OnCommand = end.Mark,
                () => svc.SyncAsync(new RotatorSyncRequestDto(20), null, ct), ct)),
            ["rotator stop"] = () => Rotator(new FakeRotatorDevice(), (svc, _, ct) => svc.HaltAsync(null, ct)),
            ["rotator move in a plan"] = () => Rotator(new FakeRotatorDevice(), (svc, _, ct) => svc.MoveMechanical(20, ct)),
            ["rotator sync in a plan"] = () => Rotator(new FakeRotatorDevice(), (svc, _, _) => {
                svc.Sync(20);
                return Task.CompletedTask;
            }),
            ["rotator move in a plan, with limits"] = () => Rotator(new SimRotatorDevice(10), (svc, _, ct) => svc.MoveMechanical(20, ct), Limits(-90, 90)),
            ["rotator move, with limits"] = () => Rotator(new SimRotatorDevice(10), async (svc, _, ct) => {
                await svc.MoveAsync(new RotatorMoveRequestDto(20, false), null, ct);
                await svc.BackgroundMove.WaitAsync(ct);
            }, Limits(-90, 90)),
            // The driver turns the other way round, so Ara stops it; the fault is the last thing it does about that.
            ["rotator stopped by Ara"] = () => {
                var faults = new FaultSink();
                return Rotator(new SimRotatorDevice(170) { StopsAt180 = true, DegreesPerTick = 0.2 }, async (svc, _, ct) => {
                    await Assert.ThrowsAsync<RotatorRangeException>(() => svc.MoveMechanical(190, ct));
                    await faults.Published.Task.WaitAsync(ct);
                }, Limits(90, 270), faults);
            },
            ["filter wheel change"] = () => FilterWheel((svc, device, ct) => InBackground(end => device.OnSetPosition = _ => end.Mark(),
                () => svc.ChangeFilterAsync(new FilterChangeRequestDto(0), null, ct), ct)),
            ["filter wheel home"] = () => FilterWheel((svc, device, _) => {
                svc.HomeInBackground(device, svc.HomeTokenForTest().Generation);
                return Task.CompletedTask;
            }),
            ["dome slew"] = () => Dome((svc, device, ct) => InBackground(end => device.OnCommand = end.Mark,
                () => svc.SlewAsync(new DomeSlewRequestDto(90), null, ct), ct)),
            ["dome stop"] = () => Dome((svc, _, ct) => svc.AbortSlewAsync(null, ct)),
            ["dome sync"] = () => Dome((svc, _, ct) => svc.SyncToAzimuthAsync(new DomeSlewRequestDto(90), null, ct)),
            ["flat panel cover"] = () => FlatPanel((svc, device, ct) => InBackground(end => device.OnCommand = end.Mark,
                () => svc.ApplyFlatPanelAsync(new FlatPanelRequestDto(OpenCover: true), null, ct), ct)),
            ["switch value"] = () => Switch((svc, _, ct) => svc.SetValueAsync("dev-1", new SwitchValueRequestDto(0, 0), ct)),
            ["focuser temperature compensation"] = () => Focuser((svc, _, _) => {
                svc.ToggleTempComp(true);
                return Task.CompletedTask;
            }),
        };

        public static IEnumerable<string> CommandNames => Commands.Keys;

        [TestCaseSource(nameof(CommandNames))]
        [CancelAfter(30_000)]
        public async Task A_command_sent_while_a_refresh_is_under_way_gets_one_more_after_it(string command, CancellationToken ct) {
            using var hold = new ManualResetEventSlim(false);
            using var rig = Commands[command]();
            rig.Device.HoldReads = hold;
            await rig.Connect(new ConnectRequestDto(new DiscoveredDeviceDto("dev-1", "Bench device", DeviceType.Rotator, "127.0.0.1", "127.0.0.1", 1, 0, false)));
            await WaitForAsync(() => rig.Device.Reads == 1, "the first refresh of the connection", ct);
            rig.Device.HoldReads = null; // only that one waits

            await rig.Send(ct);
            var reads = rig.Device.Reads;
            hold.Set();

            await WaitForAsync(() => rig.Device.Reads > reads, "one more refresh", ct);
        }

        private static async Task WaitForAsync(Func<bool> condition, string what, CancellationToken ct) {
            var deadline = DateTime.UtcNow + TimeSpan.FromSeconds(10);
            while (!condition()) {
                Assert.That(DateTime.UtcNow, Is.LessThan(deadline), $"timed out waiting for {what}");
                await Task.Delay(5, ct);
            }
        }

        // A command that is answered at once and done in the background: over when its background task is.
        private static async Task InBackground(Action<BackgroundTaskEnd> hook, Func<Task> send, CancellationToken ct) {
            var end = new BackgroundTaskEnd();
            hook(end);
            await send();
            await end.Ended.WaitAsync(ct);
        }

        private static InMemoryProfileStore Limits(double min, double max) {
            var store = new InMemoryProfileStore();
            store.PutRigSetup(new RigSetupDto(RotatorMinAngleDeg: min, RotatorMaxAngleDeg: max));
            return store;
        }

        private static Rig Rotator<T>(T device, Func<RotatorService, T, CancellationToken, Task> send, IProfileStore? profiles = null,
                IEquipmentFaultSink? faults = null) where T : FakeDeviceAdapter, IRotatorDevice {
            var svc = new RotatorService(faults: faults, profiles: profiles) {
                RefreshPeriod = NoTick, DeviceFactory = _ => device,
                CommandPolicy = RotatorService.MovePolicy with { PollInterval = TimeSpan.FromMilliseconds(1), MaxPolls = 5000 },
            };
            return new Rig { Service = svc, Device = device, Connect = d => svc.ConnectAsync(d, null, CancellationToken.None), Send = ct => send(svc, device, ct) };
        }

        private static Rig FilterWheel(Func<FilterWheelService, FakeFilterWheelDevice, CancellationToken, Task> send) {
            var device = new FakeFilterWheelDevice();
            var svc = new FilterWheelService { RefreshPeriod = NoTick, DeviceFactory = _ => device };
            svc.ClaimFirstConnectHome("dev-1"); // the home of a first connect would refresh too
            return new Rig { Service = svc, Device = device, Connect = d => svc.ConnectAsync(d, null, CancellationToken.None), Send = ct => send(svc, device, ct) };
        }

        private static Rig Dome(Func<DomeService, FakeDomeDevice, CancellationToken, Task> send) {
            var device = new FakeDomeDevice();
            var svc = new DomeService { RefreshPeriod = NoTick, DeviceFactory = _ => device };
            return new Rig { Service = svc, Device = device, Connect = d => svc.ConnectAsync(d, null, CancellationToken.None), Send = ct => send(svc, device, ct) };
        }

        private static Rig FlatPanel(Func<FlatDeviceService, FakeFlatDevice, CancellationToken, Task> send) {
            var device = new FakeFlatDevice();
            var svc = new FlatDeviceService { RefreshPeriod = NoTick, DeviceFactory = _ => device };
            return new Rig { Service = svc, Device = device, Connect = d => svc.ConnectAsync(d, null, CancellationToken.None), Send = ct => send(svc, device, ct) };
        }

        private static Rig Switch(Func<SwitchService, FakeSwitchDevice, CancellationToken, Task> send) {
            var device = new FakeSwitchDevice();
            var svc = new SwitchService { RefreshPeriod = NoTick, DeviceFactory = _ => device };
            return new Rig { Service = svc, Device = device, Connect = d => svc.ConnectAsync(d, null, CancellationToken.None), Send = ct => send(svc, device, ct) };
        }

        private static Rig Focuser(Func<FocuserService, FakeFocuserDevice, CancellationToken, Task> send) {
            var device = new FakeFocuserDevice();
            var svc = new FocuserService { RefreshPeriod = NoTick, DeviceFactory = _ => device };
            return new Rig { Service = svc, Device = device, Connect = d => svc.ConnectAsync(d, null, CancellationToken.None), Send = ct => send(svc, device, ct) };
        }
    }
}
