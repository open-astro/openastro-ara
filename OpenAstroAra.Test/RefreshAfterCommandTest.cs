#region "copyright"

/*
    Copyright (c) 2026 Open Astro and the OpenAstro Ara contributors

    This file is part of OpenAstro Ara (forked from N.I.N.A.).

    This Source Code Form is subject to the terms of the Mozilla Public
    License, v. 2.0. If a copy of the MPL was not distributed with this
    file, You can obtain one at http://mozilla.org/MPL/2.0/.
*/

#endregion "copyright"

using ASCOM.Common.DeviceInterfaces;
using NUnit.Framework;
using OpenAstroAra.Core.Model;
using OpenAstroAra.Core.Model.Equipment;
using OpenAstroAra.Equipment.Equipment.MyRotator;
using OpenAstroAra.Sequencer.SequenceItem;
using OpenAstroAra.Sequencer.SequenceItem.Dome;
using OpenAstroAra.Sequencer.Connections;
using OpenAstroAra.Server.Contracts;
using OpenAstroAra.Server.Services;
using System;
using System.Collections.Generic;
using System.Linq;
using System.Text.Json;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Test {

    /// <summary>A command that comes while a refresh is under way: that refresh may have read the device before the
    /// command, so the service asks for one more after it. Without it the app shows the old state until the next regular
    /// tick. A command of a plan goes further: the plan looks as soon as it is done, so the service then shows what the
    /// command did, whatever a refresh from before it says. The focuser's position has its own tests in
    /// <see cref="FocuserBacklashServiceTest"/>.</summary>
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
            ["rotator move in a plan"] = () => Rotator(new FakeRotatorDevice(), (svc, _, ct) => svc.MoveToMechanicalAsync(20, ct)),
            ["rotator sync in a plan"] = () => Rotator(new FakeRotatorDevice(), (svc, _, ct) => svc.SyncSkyAsync(20, ct)),
            ["rotator move in a plan, with limits"] = () => Rotator(new SimRotatorDevice(10), (svc, _, ct) => svc.MoveToMechanicalAsync(20, ct), Limits(-90, 90)),
            ["rotator move, with limits"] = () => Rotator(new SimRotatorDevice(10), async (svc, _, ct) => {
                await svc.MoveAsync(new RotatorMoveRequestDto(20, false), null, ct);
                await svc.BackgroundMove.WaitAsync(ct);
            }, Limits(-90, 90)),
            // The driver turns the other way round, so Ara stops it; the fault is the last thing it does about that.
            ["rotator stopped by Ara"] = () => {
                var faults = new FaultSink();
                return Rotator(new SimRotatorDevice(170) { StopsAt180 = true, DegreesPerTick = 0.2 }, async (svc, _, ct) => {
                    await Assert.ThrowsAsync<RotatorRangeException>(() => svc.MoveToMechanicalAsync(190, ct));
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
            ["focuser stop"] = () => Focuser((svc, _, ct) => svc.HaltAsync(null, ct)),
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

        /// <summary>A dome that does at once what it is told. The last read of a pass (AtPark) can be held: the pass then has
        /// the old state of everything.</summary>
        private sealed class SimDome : FakeDeviceAdapter, IDomeDevice {
            private volatile bool _atHome, _atPark;
            private volatile ShutterState _shutterTarget;
            private double _azimuth = 10;
            private int _shutterReadsLeft = int.MaxValue;
            public volatile ShutterState Shutter = ShutterState.Closed;
            /// <summary>A shutter command only starts it; <see cref="Arrive"/> ends it.</summary>
            public volatile bool Slow;
            /// <summary>After the next shutter command, its state can be read this many times; then every read fails.</summary>
            public int? ShutterReadsAfterCommand;
            public volatile bool Turning;
            public bool Slewing => Turning;
            public double Azimuth => Volatile.Read(ref _azimuth);
            public ShutterState ShutterStatus =>
                Interlocked.Decrement(ref _shutterReadsLeft) >= 0 ? Shutter : throw new InvalidOperationException("no answer");
            public bool AtHome => _atHome;
            public bool AtPark { get { var parked = _atPark; ThrowIfReadFails(); return parked; } }
            public bool CanSetShutter => true;
            public bool CanSetAzimuth => true;
            public bool CanSyncAzimuth => true;
            public bool CanPark => true;
            public bool CanFindHome => true;
            public bool CanSetPark => true;
            public Action? OnSlew;
            public void SlewToAzimuth(double azimuth) { OnSlew?.Invoke(); Volatile.Write(ref _azimuth, azimuth); }
            public void SyncToAzimuth(double azimuth) => Volatile.Write(ref _azimuth, azimuth);
            public void Park() => _atPark = true;
            public void SetPark() { }
            public void FindHome() => _atHome = true;
            public void OpenShutter() => MoveShutter(ShutterState.Open);
            public void CloseShutter() => MoveShutter(ShutterState.Closed);
            public void AbortSlew() => Turning = false;
            public void Arrive() => Shutter = _shutterTarget;
            private void MoveShutter(ShutterState to) {
                _shutterTarget = to;
                Shutter = !Slow ? to : to == ShutterState.Open ? ShutterState.Opening : ShutterState.Closing;
                Volatile.Write(ref _shutterReadsLeft, ShutterReadsAfterCommand ?? int.MaxValue);
            }
        }

        /// <summary>A filter wheel that turns at once, or while <see cref="Turning"/> is set. A held read has its answer
        /// already.</summary>
        private sealed class SimFilterWheel : FakeDeviceAdapter, IFilterWheelDevice {
            private int _position = 1;
            public volatile Action? OnSetPosition;
            public volatile bool Turning;
            /// <summary>When set, only a read of this thread can be held: a change that waits for the wheel reads it too.</summary>
            public volatile int HeldThread;
            public short Position {
                get {
                    var position = Turning ? (short)-1 : (short)Volatile.Read(ref _position);
                    if (HeldThread == 0 || HeldThread == Environment.CurrentManagedThreadId) {
                        ThrowIfReadFails();
                    }
                    return position;
                }
                set { OnSetPosition?.Invoke(); Volatile.Write(ref _position, value); }
            }
            /// <summary>Where it stands, or is on its way to.</summary>
            public int Target => Volatile.Read(ref _position);
            public string[] Names => ["L", "R"];
            public int[] FocusOffsets => [0, 0];
        }

        /// <summary>Holds the next read of a device: it has its answer and goes on only after <see cref="Dispose"/>.</summary>
        private sealed class HeldRead : IDisposable {
            private readonly ManualResetEventSlim _go = new(false);
            private readonly FakeDeviceAdapter _device;
            private readonly int _before;
            public HeldRead(FakeDeviceAdapter device) {
                _device = device;
                _before = device.Reads;
                device.HoldReads = _go;
            }
            public bool Taken => _device.Reads > _before;
            public async Task TakenAsync(CancellationToken ct) {
                await WaitForAsync(() => Taken, "the read to hold", ct);
                _device.HoldReads = null; // only that one waits
            }
            public void Dispose() {
                _go.Set();
                _go.Dispose();
            }
        }

        /// <summary>Counts the connections whose first refresh is over.</summary>
        private sealed class Connections : IWsBroadcaster {
            private int _ready;
            public long CurrentSequence => 0;
            public Task PublishAsync(OpenAstroAra.Server.Contracts.WsEvents.WsEvent eventType, JsonElement payload, CancellationToken ct) {
                if (payload.TryGetProperty("details_ready", out _)) {
                    Interlocked.Increment(ref _ready);
                }
                return Task.CompletedTask;
            }
            public async Task ConnectAsync(Func<ConnectRequestDto, string?, CancellationToken, Task> connect) {
                var before = Volatile.Read(ref _ready);
                await connect(BenchDevice, null, CancellationToken.None);
                await WaitForAsync(() => Volatile.Read(ref _ready) > before, "the connection", CancellationToken.None);
            }
        }

        /// <summary>A service with one command of a plan. <see cref="Refresh"/> is a command that changes nothing and
        /// ends with the refresh it asked for. <see cref="Newer"/> is a command from the app that the plan does not know of.
        /// <see cref="Shown"/> is what a plan sees.</summary>
        private sealed class PlanRig : IDisposable {
            public required IDisposable Service { get; init; }
            public required FakeDeviceAdapter Device { get; init; }
            public required Func<Task> Connect { get; init; }
            public required Func<Task> Disconnect { get; init; }
            public required Func<Task> Refresh { get; init; }
            public required Func<CancellationToken, Task> Send { get; init; }
            public required Func<CancellationToken, Task> Newer { get; init; }
            /// <summary>True: the next command only starts the device. False: it arrives.</summary>
            public required Action<bool> Slow { get; init; }
            /// <summary>The device has the plan's command.</summary>
            public required Func<bool> Sent { get; init; }
            /// <summary>Asks for one more refresh while the plan's command is on its way, and leaves that command alone.</summary>
            public required Func<Task> RefreshMidway { get; init; }
            public required Func<string> Shown { get; init; }
            /// <summary>Shown after the plan's command, after the newer one, and by a connection that has read nothing yet.</summary>
            public required (string Plan, string Newer, string Unread) Expected { get; init; }
            public void Dispose() => Service.Dispose();

            /// <summary>Sends off the test's thread, so that a held read of the command cannot stop the test.</summary>
            public Task Start(CancellationToken ct) => Task.Run(() => Send(ct), CancellationToken.None);

            /// <summary>Connects and starts one more refresh, which is held with the old state.</summary>
            public async Task<(HeldRead Hold, Task Refresh)> WithRefreshUnderWayAsync(CancellationToken ct) {
                await Connect();
                var hold = new HeldRead(Device);
                var refresh = Task.Run(Refresh, CancellationToken.None); // a refresh runs on its caller's thread: not on the test's
                await hold.TakenAsync(ct);
                return (hold, refresh);
            }
        }

        private static readonly Dictionary<string, Func<PlanRig>> PlanCommands = new() {
            ["dome: open the shutter"] = () => PlanDome((svc, ct) => svc.OpenShutterAsync(ct), "Open 10"),
            ["dome: close the shutter"] = () => PlanDome((svc, ct) => svc.CloseShutterAsync(ct), "Closed 10", ShutterState.Open),
            ["dome: slew"] = () => PlanDome((svc, ct) => svc.SlewToAzimuthAsync(50, ct), "Closed 50"),
            ["dome: follow the mount"] = () => PlanDome((svc, ct) => svc.FollowSlewAsync(50, ct), "Closed 50"),
            ["dome: park"] = () => PlanDome((svc, ct) => svc.ParkAsync(ct), "Closed 10 parked"),
            ["dome: find home"] = () => PlanDome((svc, ct) => svc.FindHomeAsync(ct), "Closed 10 home"),
            ["filter wheel: change"] = () => PlanFilterWheel(),
            ["rotator: mechanical angle"] = () => PlanRotator((svc, ct) => svc.MoveToMechanicalAsync(20, ct)),
            ["rotator: sky angle"] = () => PlanRotator((svc, ct) => svc.TurnToFramingAsync(10, ct)),
            ["rotator: with limits"] = () => PlanRotator((svc, ct) => svc.MoveToMechanicalAsync(20, ct), Limits(-90, 90)),
        };

        public static IEnumerable<string> PlanCommandNames => PlanCommands.Keys;

        [TestCaseSource(nameof(PlanCommandNames))]
        [CancelAfter(30_000)]
        public async Task A_plan_sees_what_its_command_did_as_soon_as_it_is_done(string command, CancellationToken ct) {
            using var rig = PlanCommands[command]();
            var (old, refresh) = await rig.WithRefreshUnderWayAsync(ct);
            using (old) {
                await rig.Send(ct);

                Assert.That(rig.Shown(), Is.EqualTo(rig.Expected.Plan), "the refresh under way still holds the old state");
            }
            await refresh;
        }

        [TestCaseSource(nameof(PlanCommandNames))]
        [CancelAfter(30_000)]
        public async Task A_refresh_from_before_a_plan_command_does_not_bring_the_old_state_back(string command, CancellationToken ct) {
            using var rig = PlanCommands[command]();
            var (old, refresh) = await rig.WithRefreshUnderWayAsync(ct);
            await rig.Send(ct);
            // The old refresh ends now. One more after it, if the service asked for one, must not hide what the old one did.
            using (var next = new HeldRead(rig.Device)) {
                old.Dispose();
                await WaitForAsync(() => refresh.IsCompleted || next.Taken, "the end of the old refresh", ct);

                Assert.That(rig.Shown(), Is.EqualTo(rig.Expected.Plan));
            }
            await refresh;
        }

        [TestCase("dome: open the shutter")]
        [TestCase("filter wheel: change")]
        [TestCase("rotator: mechanical angle")]
        [CancelAfter(30_000)]
        public async Task A_refresh_from_the_middle_of_a_plan_command_does_not_undo_its_end(string command, CancellationToken ct) {
            using var rig = PlanCommands[command]();
            var (old, refresh) = await rig.WithRefreshUnderWayAsync(ct); // the command itself refreshes nothing meanwhile
            rig.Slow(true);
            var plan = rig.Start(ct);
            await WaitForAsync(rig.Sent, "the plan's command", ct);
            await rig.RefreshMidway();
            using var middle = new HeldRead(rig.Device);
            old.Dispose();
            await middle.TakenAsync(ct); // it has read the device as moving
            rig.Slow(false);
            await plan;

            using (var next = new HeldRead(rig.Device)) {
                middle.Dispose();
                await WaitForAsync(() => refresh.IsCompleted || next.Taken, "the end of the refresh", ct);

                Assert.That(rig.Shown(), Is.EqualTo(rig.Expected.Plan));
            }
            await refresh;
        }

        private static readonly Dictionary<string, Func<PlanRig>> NewerCommands = new() {
            ["dome slew"] = () => PlanDome((svc, ct) => svc.OpenShutterAsync(ct), "Open 10"),
            ["dome sync"] = () => PlanDome((svc, ct) => svc.OpenShutterAsync(ct), "Open 10",
                newer: (svc, ct) => svc.SyncToAzimuthAsync(new DomeSlewRequestDto(90), null, ct)),
            ["dome stop"] = () => PlanDome((svc, ct) => svc.OpenShutterAsync(ct), "Open 10 slewing", turning: true,
                newer: (svc, ct) => svc.AbortSlewAsync(null, ct), newerEnd: "Open 10"),
            ["filter wheel change"] = () => PlanFilterWheel(),
            ["rotator move"] = () => PlanRotator((svc, ct) => svc.MoveToMechanicalAsync(20, ct)),
            ["rotator move, with limits"] = () => PlanRotator((svc, ct) => svc.MoveToMechanicalAsync(20, ct), Limits(-90, 90)),
        };

        public static IEnumerable<string> NewerCommandNames => NewerCommands.Keys;

        [TestCaseSource(nameof(NewerCommandNames))]
        [CancelAfter(30_000)]
        public async Task The_end_of_a_plan_command_does_not_hide_a_newer_command(string newer, CancellationToken ct) {
            using var rig = NewerCommands[newer]();
            var (old, refresh) = await rig.WithRefreshUnderWayAsync(ct);
            // The plan's command is done and reads what it did, when a newer command comes. That one is shown first.
            using var end = new HeldRead(rig.Device);
            var plan = rig.Start(ct);
            await end.TakenAsync(ct);
            await rig.Newer(ct);
            old.Dispose();
            await refresh;
            Assert.That(rig.Shown(), Is.EqualTo(rig.Expected.Newer), "the refresh after the newer command");

            using (var next = new HeldRead(rig.Device)) {
                end.Dispose();
                await WaitForAsync(() => plan.IsCompleted || next.Taken, "the end of the plan's command", ct);

                Assert.That(rig.Shown(), Is.EqualTo(rig.Expected.Newer));
            }
            await plan;
        }

        [TestCase("dome: open the shutter")]
        [TestCase("filter wheel: change")]
        [TestCase("rotator: mechanical angle")]
        [CancelAfter(30_000)]
        public async Task The_end_of_a_plan_command_is_not_shown_on_a_new_connection(string command, CancellationToken ct) {
            using var rig = PlanCommands[command]();
            var (old, refresh) = await rig.WithRefreshUnderWayAsync(ct); // so that nothing is read on the new connection
            using var end = new HeldRead(rig.Device);
            var plan = rig.Start(ct);
            await end.TakenAsync(ct);
            await rig.Disconnect();
            await rig.Connect();

            end.Dispose();
            await plan;

            Assert.That(rig.Shown(), Is.EqualTo(rig.Expected.Unread));
            old.Dispose();
            await refresh;
        }

        [TestCase(true)]
        [TestCase(false)]
        [CancelAfter(30_000)]
        public async Task The_shutter_step_of_a_plan_succeeds_while_a_refresh_is_under_way(bool open, CancellationToken ct) {
            using var rig = PlanDome((svc, token) => ShutterStep(svc, open).Execute(new Progress<ApplicationStatus>(), token),
                open ? "Open 10" : "Closed 10", open ? ShutterState.Closed : ShutterState.Open);
            var (old, refresh) = await rig.WithRefreshUnderWayAsync(ct);
            using (old) {
                await Assert.ThatAsync(() => rig.Send(ct), Throws.Nothing);
            }
            await refresh;
        }

        [TestCase(true)]
        [TestCase(false)]
        [CancelAfter(30_000)]
        public async Task The_shutter_step_of_a_plan_succeeds_when_the_read_after_it_is_lost(bool open, CancellationToken ct) {
            using var rig = PlanDome((svc, token) => ShutterStep(svc, open).Execute(new Progress<ApplicationStatus>(), token),
                open ? "Open 10" : "Closed 10", open ? ShutterState.Closed : ShutterState.Open);
            ((SimDome)rig.Device).ShutterReadsAfterCommand = 1; // the one that sees it done
            var (old, refresh) = await rig.WithRefreshUnderWayAsync(ct);
            using (old) {
                await Assert.ThatAsync(() => rig.Send(ct), Throws.Nothing);
            }
            await refresh;
        }

        [Test]
        [CancelAfter(30_000)]
        public async Task The_shutter_step_of_a_plan_succeeds_when_the_dome_is_turned_as_it_ends(CancellationToken ct) {
            using var rig = PlanDome((svc, token) => ShutterStep(svc, open: true).Execute(new Progress<ApplicationStatus>(), token), "Open 10");
            var (old, refresh) = await rig.WithRefreshUnderWayAsync(ct);
            using (old) {
                using var end = new HeldRead(rig.Device);
                var step = rig.Start(ct);
                await end.TakenAsync(ct);
                await rig.Newer(ct); // the app turns the dome
                end.Dispose();

                await Assert.ThatAsync(() => step, Throws.Nothing);
                Assert.That(rig.Shown(), Is.EqualTo("Open 90"));
            }
            await refresh;
        }

        [Test]
        [CancelAfter(30_000)]
        public async Task The_dome_capabilities_read_before_a_plan_command_are_kept(CancellationToken ct) {
            var device = new SimDome();
            using var svc = DomeOver(device);
            using var first = new HeldRead(device);
            await svc.ConnectAsync(BenchDevice, null, ct);
            await first.TakenAsync(ct);
            await svc.OpenShutterAsync(ct);
            Assert.That(svc.GetStatus().CanSetShutter, Is.Null, "not read yet");

            first.Dispose();

            await WaitForAsync(() => svc.GetStatus().CanSetShutter == true, "the capabilities", ct);
        }

        [Test]
        [CancelAfter(30_000)]
        public async Task The_filter_names_read_before_a_change_are_kept(CancellationToken ct) {
            using var rig = PlanFilterWheel();
            using var first = new HeldRead(rig.Device);
            var connect = rig.Connect();
            await first.TakenAsync(ct);
            await rig.Newer(ct); // from the app: a change of a plan waits for the names

            using (var next = new HeldRead(rig.Device)) {
                first.Dispose();
                await next.TakenAsync(ct); // the next refresh, which has not read the names yet

                var wheel = await ((FilterWheelService)rig.Service).GetAsync(ct);
                Assert.That(string.Join(" ", wheel!.Slots.Select(s => s.Name)), Is.EqualTo("L R"));
            }
            await connect;
        }

        [Test]
        [CancelAfter(30_000)]
        public async Task A_rotator_angle_that_cannot_be_read_after_a_plan_move_is_not_the_old_one(CancellationToken ct) {
            using var rig = PlanRotator((svc, token) => svc.MoveToMechanicalAsync(20, token));
            var (old, refresh) = await rig.WithRefreshUnderWayAsync(ct);
            using (old) {
                ((SimRotatorDevice)rig.Device).LostReads = 1; // the one at the end of the move
                await rig.Send(ct);

                Assert.That(rig.Shown(), Is.EqualTo("unknown"), "and not 10");
            }
            await refresh;
            await WaitForAsync(() => rig.Shown() == rig.Expected.Plan, "the angle of the next refresh", ct);
        }

        // The angle from before the sync is one of another frame: a turn from it would end anywhere.
        [Test]
        [CancelAfter(30_000)]
        public async Task A_rotator_turn_after_a_sync_never_starts_from_the_angle_before_it(CancellationToken ct) {
            using var rig = PlanRotator((svc, token) => svc.SyncSkyAsync(100, token));
            var device = (SimRotatorDevice)rig.Device;
            var (old, refresh) = await rig.WithRefreshUnderWayAsync(ct);
            using (old) {
                device.ReadFails = true; // the sky angle, from here on
                await rig.Send(ct);

                var ex = await Assert.ThrowsAsync<EquipmentRefusedException>(() => ((RotatorService)rig.Service).TurnToFramingAsync(10, ct));
                Assert.That(ex!.Cause, Is.EqualTo(EquipmentRefusalCause.NotKnown));
                Assert.That(device.Calls, Has.None.StartsWith("sky"));
            }
            await refresh;
        }

        [Test]
        [CancelAfter(30_000)]
        public async Task A_frame_taken_right_after_a_filter_change_of_a_plan_carries_the_new_filter(CancellationToken ct) {
            using var rig = PlanFilterWheel();
            using var camera = new CameraService(filterWheel: () => (FilterWheelService)rig.Service);
            var (old, refresh) = await rig.WithRefreshUnderWayAsync(ct);
            await rig.Send(ct);

            old.Dispose();
            await refresh;

            Assert.That(camera.WithInstalledFilter(new ExposureRequestDto(300, Gain: null)).FilterName, Is.EqualTo("L"));
        }

        private static SequenceItem ShutterStep(DomeService svc, bool open) => open ? new OpenDomeShutter(svc) : new CloseDomeShutter(svc);

        private static readonly ConnectRequestDto BenchDevice =
            new(new DiscoveredDeviceDto("dev-1", "Bench device", DeviceType.Dome, "127.0.0.1", "127.0.0.1", 1, 0, false));

        private static DomeService DomeOver(SimDome device, Connections? connections = null) {
            var built = 0;
            return new DomeService(events: connections is null ? null : new EquipmentEventPublisher(connections)) {
                RefreshPeriod = NoTick, DeviceFactory = _ => built++ == 0 ? device : new SimDome(),
                CommandPolicy = DomeService.DomePolicy with { PollInterval = TimeSpan.FromMilliseconds(1) },
            };
        }

        private static PlanRig PlanDome(Func<DomeService, CancellationToken, Task> send, string end, ShutterState shutter = ShutterState.Closed,
                bool turning = false, Func<DomeService, CancellationToken, Task>? newer = null, string newerEnd = "Open 90") {
            var device = new SimDome { Shutter = shutter, Turning = turning };
            var connections = new Connections();
            var svc = DomeOver(device, connections);
            return new PlanRig {
                Service = svc, Device = device,
                Connect = () => connections.ConnectAsync(svc.ConnectAsync),
                Disconnect = () => svc.DisconnectAsync(null, CancellationToken.None),
                Refresh = () => svc.SyncToAzimuthAsync(new DomeSlewRequestDto(10), null, CancellationToken.None),
                Send = ct => send(svc, ct),
                Newer = ct => newer is not null ? newer(svc, ct)
                    : InBackground(end => device.OnSlew = end.Mark, () => svc.SlewAsync(new DomeSlewRequestDto(90), null, ct), ct),
                Slow = slow => {
                    device.Slow = slow;
                    if (!slow) { device.Arrive(); }
                },
                Sent = () => device.Shutter == ShutterState.Opening,
                RefreshMidway = () => svc.SyncToAzimuthAsync(new DomeSlewRequestDto(10), null, CancellationToken.None),
                Shown = () => {
                    var i = svc.GetStatus();
                    var rests = svc.GetAsync(CancellationToken.None).Result!.Runtime;
                    return $"{i.Shutter} {i.AzimuthDeg}{(i.Slewing == true ? " slewing" : "")}{(rests.AtHome ? " home" : "")}{(rests.Parked ? " parked" : "")}";
                },
                Expected = (end, newerEnd, "Unknown "),
            };
        }

        private static PlanRig PlanFilterWheel() {
            var device = new SimFilterWheel();
            var built = 0;
            var connections = new Connections();
            var svc = new FilterWheelService(events: new EquipmentEventPublisher(connections)) {
                RefreshPeriod = NoTick, DeviceFactory = _ => built++ == 0 ? device : new SimFilterWheel(),
                CommandPolicy = FilterWheelService.ChangePolicy with { PollInterval = TimeSpan.FromMilliseconds(1) },
            };
            svc.ClaimFirstConnectHome("dev-1"); // the home of a first connect would turn it too
            var refreshThread = 0;
            Task ToR(CancellationToken ct) => InBackground(end => device.OnSetPosition = () => {
                refreshThread = Environment.CurrentManagedThreadId; // the change asks for its refresh on this thread
                end.Mark();
            }, () => svc.ChangeFilterAsync(new FilterChangeRequestDto(1), null, ct), ct);
            return new PlanRig {
                Service = svc, Device = device,
                Connect = () => connections.ConnectAsync(svc.ConnectAsync),
                Disconnect = () => svc.DisconnectAsync(null, CancellationToken.None),
                Refresh = () => ToR(CancellationToken.None),
                Send = ct => {
                    device.OnSetPosition = null;
                    return svc.ChangeFilter(new FilterInfo("L", 0, 0), token: ct);
                },
                Newer = ToR,
                Slow = slow => {
                    device.HeldThread = slow ? refreshThread : 0;
                    device.Turning = slow;
                },
                Sent = () => device.Target == 0,
                RefreshMidway = () => {
                    svc.HomeInBackground(device, svc.HomeTokenForTest().Generation); // to L too
                    return Task.CompletedTask;
                },
                // The name comes from the slots, which a new connection has not read either.
                Shown = () => $"{svc.GetInfo().SelectedFilter?.Name} {svc.GetAsync(CancellationToken.None).Result?.Runtime.CurrentSlot}",
                Expected = ("L 0", "R 1", " "),
            };
        }

        private static PlanRig PlanRotator(Func<RotatorService, CancellationToken, Task> send, IProfileStore? profiles = null) {
            var device = new SimRotatorDevice(10);
            var built = 0;
            var connections = new Connections();
            var svc = new RotatorService(events: new EquipmentEventPublisher(connections), profiles: profiles) {
                RefreshPeriod = NoTick, DeviceFactory = _ => built++ == 0 ? device : new SimRotatorDevice(10),
                CommandPolicy = RotatorService.MovePolicy with { PollInterval = TimeSpan.FromMilliseconds(1), MaxPolls = 5000 },
            };
            return new PlanRig {
                Service = svc, Device = device,
                Connect = () => connections.ConnectAsync(svc.ConnectAsync),
                Disconnect = () => svc.DisconnectAsync(null, CancellationToken.None),
                Refresh = () => svc.HaltAsync(null, CancellationToken.None),
                Send = ct => {
                    device.OnMove = null;
                    return send(svc, ct);
                },
                Newer = async ct => {
                    var move = new RotatorMoveRequestDto(30, false);
                    if (profiles is null) {
                        await InBackground(end => device.OnMove = _ => end.Mark(), () => svc.MoveAsync(move, null, ct), ct);
                    } else {
                        await svc.MoveAsync(move, null, ct);
                        await svc.BackgroundMove.WaitAsync(ct);
                    }
                },
                Slow = slow => device.Moving = slow,
                Sent = () => device.Mechanical == 20,
                RefreshMidway = () => svc.HaltAsync(null, CancellationToken.None),
                Shown = () => $"{svc.GetMechanicalAngle()?.ToString(System.Globalization.CultureInfo.InvariantCulture) ?? "unknown"}{(svc.GetAsync(CancellationToken.None).Result?.Runtime.State == "moving" ? " moving" : "")}",
                Expected = ("20", "30", "unknown"),
            };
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
