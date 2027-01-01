#region "copyright"

/*
    Copyright (c) 2026 Open Astro and the OpenAstro Ara contributors

    This file is part of OpenAstro Ara.

    This Source Code Form is subject to the terms of the Mozilla Public
    License, v. 2.0. If a copy of the MPL was not distributed with this
    file, You can obtain one at http://mozilla.org/MPL/2.0/.
*/

#endregion "copyright"

using ASCOM.Common.DeviceInterfaces;
using Moq;
using NUnit.Framework;
using OpenAstroAra.Server.Contracts;
using OpenAstroAra.Server.Contracts.Refusals;
using OpenAstroAra.Server.Services;
using System;
using System.Collections.Concurrent;
using System.Collections.Generic;
using System.Linq;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Test {

    /// <summary>
    /// #2500 — the stop of the focuser and of the flat panel's cover, from its own button and from Emergency Stop. The
    /// services are real; the drivers are stand-ins whose moves go on until a test, or a stop, ends them.
    /// </summary>
    [TestFixture]
    public class FocuserAndCoverStopTest {

        private static readonly string[] MoveThenHalt = ["move", "halt"];
        private static readonly string[] Halt = ["halt"];
        private static readonly string[] HaltMoveHalt = ["halt", "move", "halt"];
        private static readonly string[] HaltThenAbort = ["halt", FocuserService.AbortCalibrationAction];
        private static readonly string[] OpenThenHalt = ["open", "halt"];
        private static readonly string[] HaltThenLightOff = ["open", "halt", "light off"];
        private static readonly string[] HaltOpen = ["open", "halt", "open"];
        private static readonly string[] OpenHaltHalt = ["open", "halt", "halt"];
        private static readonly string[] FocuserFailed = ["halt_focuser"];
        private static readonly string[] CoverFailed = ["halt_flat_cover"];
        private static readonly string[] BothFailed = ["halt_focuser", "halt_flat_cover"];

        /// <summary>What a driver was told, in order. <see cref="OnTake"/> runs inside a command, before it has its effect.</summary>
        private sealed class Told {
            private readonly ConcurrentQueue<string> _commands = new();
            public volatile Action<string>? OnTake;
            public string[] Commands => [.. _commands];
            public void Take(string command) { _commands.Enqueue(command); OnTake?.Invoke(command); }
        }

        private sealed class MovingFocuser : FakeDeviceAdapter, IFocuserDevice {
            public readonly Told Told = new();
            public volatile bool Moves;
            public volatile bool Calibrates;
            /// <summary>Runs inside a read of the position, which every move begins with.</summary>
            public volatile Action? OnPosition;
            public bool IsMoving => Moves;
            public int Position { get { ThrowIfReadFails(); OnPosition?.Invoke(); return 500; } }
            public double Temperature => 8;
            public bool TempComp { get; set; }
            public int MaxStep => 1000;
            public double StepSize => 5;
            public bool TempCompAvailable => false;
            public bool Absolute => true;
            public void Move(int position) { Told.Take("move"); Moves = true; }
            public void Halt() { Told.Take("halt"); Moves = false; }
            public IList<string> SupportedActions => [FocuserService.CalibrateAction, FocuserService.CalibrationStatusAction];
            public string Action(string actionName, string actionParameters) {
                if (actionName == FocuserService.CalibrationStatusAction) {
                    return Calibrates ? "Calibrating" : "NotCalibrated";
                }
                Told.Take(actionName);
                Calibrates = false;
                return string.Empty;
            }
        }

        private sealed class MovingCover : FakeDeviceAdapter, IFlatDeviceDevice {
            public readonly Told Told = new();
            private int _cover = (int)CoverStatus.Closed;
            public CoverStatus Cover { get => (CoverStatus)Volatile.Read(ref _cover); set => Volatile.Write(ref _cover, (int)value); }
            /// <summary>Not null = what it answers for the cover, whatever that does.</summary>
            public volatile Func<CoverStatus>? CoverSays;
            public CoverStatus CoverState { get { ThrowIfReadFails(); return CoverSays?.Invoke() ?? Cover; } }
            public CalibratorStatus CalibratorState => CalibratorStatus.Off;
            public int Brightness => 0;
            public int MaxBrightness => 255;
            public void OpenCover() { Told.Take("open"); Cover = CoverStatus.Moving; }
            public void CloseCover() { Told.Take("close"); Cover = CoverStatus.Moving; }
            public void HaltCover() { Told.Take("halt"); Cover = CoverStatus.Unknown; }
            public void CalibratorOn(int brightness) => Told.Take("light on");
            public void CalibratorOff() => Told.Take("light off");
        }

        private MovingFocuser motor = null!;
        private MovingCover lid = null!;
        private FocuserService focuser = null!;
        private FlatDeviceService panel = null!;

        [SetUp]
        public async Task SetUp() {
            motor = new MovingFocuser();
            lid = new MovingCover();
            focuser = new FocuserService { DeviceFactory = _ => motor, RefreshPeriod = TimeSpan.FromMilliseconds(20) };
            panel = new FlatDeviceService { DeviceFactory = _ => lid, RefreshPeriod = TimeSpan.FromMilliseconds(20) };
            await focuser.ConnectAsync(Device(DeviceType.Focuser), null, CancellationToken.None);
            await panel.ConnectAsync(Device(DeviceType.FlatDevice), null, CancellationToken.None);
            await UntilAsync(() => focuser.HasCleanReadSinceConnect && panel.HasCleanReadSinceConnect, "the first reads");
        }

        [TearDown]
        public void TearDown() {
            focuser.Dispose();
            panel.Dispose();
            motor.Dispose();
            lid.Dispose();
        }

        private static ConnectRequestDto Device(DeviceType type) =>
            new(new DiscoveredDeviceDto("bench-" + type, "Bench", type, "127.0.0.1", "127.0.0.1", 11111, 0, false));

        private static Task UntilAsync(Func<bool> condition, string what) => DomeRigForSafety.UntilAsync(condition, what);

        private FocuserDto Focuser => focuser.GetAsync(CancellationToken.None).Result!;
        private FlatDeviceStateDto Panel => panel.GetAsync(CancellationToken.None).Result!.Runtime;

        private EmergencyStopService Build(Action<string>? log = null, RigOccupancy? occupancy = null) {
            var mount = new Mock<ITelescopeService>();
            mount.Setup(t => t.GetAsync(It.IsAny<CancellationToken>()))
                .ReturnsAsync(new TelescopeDto("t1", "Mount", EquipmentConnectionState.Connected, null, null!));
            mount.Setup(t => t.AbortSlewAsync(It.IsAny<CancellationToken>())).Callback(() => log?.Invoke("mount")).Returns(Task.CompletedTask);
            var camera = new Mock<ICameraService>();
            camera.Setup(c => c.GetAsync(It.IsAny<CancellationToken>()))
                .ReturnsAsync(new CameraDto("c1", "Cam", EquipmentConnectionState.Connected, null, null!));
            camera.Setup(c => c.AbortExposureAsync(It.IsAny<CancellationToken>())).Callback(() => log?.Invoke("camera")).Returns(Task.CompletedTask);
            return new EmergencyStopService(camera.Object, () => null, telescope: mount.Object, flatDevice: panel,
                occupancy: occupancy, focuser: focuser) { RungTimeout = TimeSpan.FromMinutes(1) };
        }

        // The panel's light goes off in every stop: that is another step.
        private string[] CoverCommands => [.. lid.Told.Commands.Where(c => c != "light off")];

        private Task<OperationAcceptedDto> MoveFocuserAsync() => focuser.MoveAsync(new FocuserMoveRequestDto(700), null, CancellationToken.None);
        private Task<OperationAcceptedDto> CoverAsync(bool open, bool? light = null) => panel.ApplyFlatPanelAsync(new FlatPanelRequestDto(OpenCover: open, LightOn: light), null, CancellationToken.None);

        // ─── Emergency Stop ───

        [Test]
        public async Task A_focuser_that_moves_is_stopped_where_it_is() {
            await MoveFocuserAsync();
            await UntilAsync(() => Focuser.Runtime.State == "moving", "the focuser to move");

            var result = await Build().ExecuteAsync();

            Assert.That(motor.Told.Commands, Is.EqualTo(MoveThenHalt));
            Assert.That((result.FocuserStopped, result.FlatCoverStopped), Is.EqualTo((true, false)));
            Assert.That(result.FailedRungs, Is.Empty);
        }

        [Test]
        public async Task A_cover_that_moves_is_stopped_where_it_is([Values] bool open) {
            lid.Cover = open ? CoverStatus.Closed : CoverStatus.Open;
            await CoverAsync(open);
            await UntilAsync(() => lid.Cover == CoverStatus.Moving, "the cover to move");

            var result = await Build().ExecuteAsync();

            Assert.That(CoverCommands[1..], Is.EqualTo(Halt));
            Assert.That((result.FocuserStopped, result.FlatCoverStopped), Is.EqualTo((false, true)));
            Assert.That(result.FailedRungs, Is.Empty);
        }

        [TestCase(CoverStatus.Open)]
        [TestCase(CoverStatus.Closed)]
        [TestCase(CoverStatus.NotPresent)]
        public async Task A_cover_that_rests_gets_no_command(CoverStatus cover) {
            lid.Cover = cover;

            var result = await Build().ExecuteAsync();

            Assert.That(CoverCommands, Is.Empty);
            Assert.That(result.FlatCoverStopped, Is.False);
            Assert.That(result.FailedRungs, Is.Empty);
        }

        // A driver can report the old state for a moment after a command.
        [Test]
        public async Task A_cover_just_told_to_move_is_stopped_although_it_does_not_say_yet_that_it_moves() {
            lid.CoverSays = () => CoverStatus.Closed;
            await CoverAsync(open: true);
            await UntilAsync(() => lid.Cover == CoverStatus.Moving, "the cover to move");

            var result = await Build().ExecuteAsync();

            Assert.That(CoverCommands, Is.EqualTo(OpenThenHalt));
            Assert.That(result.FlatCoverStopped, Is.True);
        }

        [Test]
        public async Task A_device_that_cannot_be_stopped_is_no_failed_step_and_says_so_from_then_on() {
            motor.Moves = true;
            lid.Cover = CoverStatus.Moving;
            await UntilAsync(() => Focuser.Runtime.State == "moving", "the focuser to move");
            Assert.That((Focuser.Capabilities!.CanHalt, Panel.CoverCanStop), Is.EqualTo((true, true)), "nobody knows it yet");
            motor.Told.OnTake = lid.Told.OnTake = command => { if (command == "halt") { throw new ASCOM.NotImplementedException("Halt"); } };

            var result = await Build().ExecuteAsync();

            Assert.That((result.FocuserStopped, result.FlatCoverStopped), Is.EqualTo((false, false)));
            Assert.That(result.FailedRungs, Is.Empty);
            await DomeRigForSafety.AWhileAsync(); // many reads later too
            Assert.That((Focuser.Capabilities!.CanHalt, Panel.CoverCanStop), Is.EqualTo((false, false)));
            var focuserSays = await Assert.ThrowsAsync<RefusalException>(() => focuser.HaltAsync(null, CancellationToken.None));
            var coverSays = await Assert.ThrowsAsync<RefusalException>(() => panel.HaltCoverAsync(null, CancellationToken.None));
            Assert.That((focuserSays!.Cause, coverSays!.Cause), Is.EqualTo((RefusalCatalog.FocuserCannotStop, RefusalCatalog.FlatCoverCannotStop)));
        }

        [Test]
        public async Task A_stop_that_the_driver_refuses_is_a_failed_step_only_while_the_device_moves([Values] bool moves) {
            motor.Moves = moves;
            lid.Cover = moves ? CoverStatus.Moving : CoverStatus.Unknown;
            await UntilAsync(() => (Focuser.Runtime.State == "moving") == moves, "the focuser's state");
            motor.Told.OnTake = lid.Told.OnTake = command => { if (command == "halt") { throw new InvalidOperationException("no answer"); } };

            var result = await Build().ExecuteAsync();

            Assert.That(result.FailedRungs, Is.EqualTo(moves ? BothFailed : []));
            Assert.That((result.MountStopped, result.FocuserStopped, result.FlatCoverStopped), Is.EqualTo((true, false, false)));
        }

        [Test]
        public async Task Devices_that_are_not_connected_are_no_failed_step() {
            await focuser.DisconnectAsync(null, CancellationToken.None);
            await panel.DisconnectAsync(null, CancellationToken.None);
            await UntilAsync(() => Focuser.State == EquipmentConnectionState.Disconnected
                && panel.GetAsync(CancellationToken.None).Result!.State == EquipmentConnectionState.Disconnected, "the disconnects");
            motor.Moves = true;
            lid.Cover = CoverStatus.Moving;

            var result = await Build().ExecuteAsync();

            Assert.That(motor.Told.Commands.Concat(lid.Told.Commands), Is.Empty);
            Assert.That((result.FocuserStopped, result.FlatCoverStopped), Is.EqualTo((false, false)));
            Assert.That(result.FailedRungs, Is.Empty);
        }

        [Test]
        public async Task The_mount_gets_its_stop_before_the_focuser_and_the_cover() {
            motor.Moves = true;
            lid.Cover = CoverStatus.Moving;
            var log = new ConcurrentQueue<string>();
            motor.Told.OnTake = lid.Told.OnTake = log.Enqueue;

            await Build(log.Enqueue).ExecuteAsync();

            Assert.That(log.First(), Is.EqualTo("mount"));
            Assert.That(log.Count(line => line == "halt"), Is.EqualTo(2));
        }

        [TestCase("focuser")]
        [TestCase("cover")]
        public async Task A_driver_that_hangs_in_its_stop_holds_no_other_step_back(string device) {
            motor.Moves = true;
            lid.Cover = CoverStatus.Moving;
            using var answers = new ManualResetEventSlim();
            void Hang(string command) { if (command == "halt") { answers.Wait(TimeSpan.FromSeconds(30)); } }
            (device == "focuser" ? motor.Told : lid.Told).OnTake = Hang;
            var last = 0;
            try {
                var running = Build(step => { if (step == "camera") { Volatile.Write(ref last, 1); } }).ExecuteAsync();
                await UntilAsync(() => Volatile.Read(ref last) == 1 && (device == "focuser" ? lid.Told : motor.Told).Commands.Contains("halt"),
                    "the exposure's abort and the other device's stop");
                Assert.That(running.IsCompleted, Is.False, "the driver still hangs");
                answers.Set();
                var result = await running.WaitAsync(TimeSpan.FromSeconds(30));

                Assert.That((result.MountStopped, result.ExposureAborted), Is.EqualTo((true, true)));
            } finally {
                answers.Set();
            }
        }

        [TestCase("focuser")]
        [TestCase("cover")]
        public async Task A_driver_that_never_answers_is_named(string device) {
            motor.Moves = true;
            lid.Cover = CoverStatus.Moving;
            using var answers = new ManualResetEventSlim();
            (device == "focuser" ? motor.Told : lid.Told).OnTake = command => { if (command == "halt") { answers.Wait(TimeSpan.FromSeconds(30)); } };
            var stop = Build();
            stop.RungTimeoutFor = rung => rung == (device == "focuser" ? "halt focuser" : "halt flat cover") ? TimeSpan.FromMilliseconds(100) : TimeSpan.FromMinutes(1);
            try {
                var result = await stop.ExecuteAsync().WaitAsync(TimeSpan.FromSeconds(20));

                Assert.That(result.FailedRungs, Is.EqualTo(device == "focuser" ? FocuserFailed : CoverFailed));
                Assert.That((result.MountStopped, result.ExposureAborted), Is.EqualTo((true, true)));
            } finally {
                answers.Set();
            }
        }

        // Autofocus can send the focuser off until its own stop lands.
        [Test]
        public async Task A_move_that_a_routine_sent_after_the_first_stop_is_stopped_too() {
            motor.Moves = true;
            await UntilAsync(() => Focuser.Runtime.State == "moving", "the focuser to move");
            var runs = true;
            var occupancy = new RigOccupancy().Register("autofocus", RigHolding.Focuser, () => runs, async (_, _) => {
                await UntilAsync(() => motor.Told.Commands.Length == 1 && !motor.Moves, "the first stop");
                motor.Move(600);
                runs = false;
            });

            var result = await Build(occupancy: occupancy).ExecuteAsync();

            Assert.That(motor.Told.Commands, Is.EqualTo(HaltMoveHalt));
            Assert.That(motor.Moves, Is.False);
            Assert.That(result.FocuserStopped, Is.True);
        }

        // ─── the device's own stop ───

        [Test]
        public async Task A_focuser_move_asked_for_before_a_stop_is_not_sent_after_it([Values] bool plan) {
            using var read = new ManualResetEventSlim();
            var reads = 0;
            motor.OnPosition = () => {
                if (motor.Told.Commands.Length == 0) {
                    Interlocked.Increment(ref reads);
                    read.Wait(TimeSpan.FromSeconds(10));
                }
            };
            await UntilAsync(() => Volatile.Read(ref reads) == 1, "the watch to hang in its read");
            var move = plan ? focuser.MoveToAsync(700, CancellationToken.None) : MoveFocuserAsync();
            await UntilAsync(() => Volatile.Read(ref reads) == 2, "the move to read where it starts");

            await focuser.HaltAsync(null, CancellationToken.None);
            read.Set();
            await move.WaitAsync(TimeSpan.FromSeconds(10)); // a plan goes on
            await DomeRigForSafety.AWhileAsync();

            Assert.That(motor.Told.Commands, Is.EqualTo(Halt));
        }

        [Test]
        public async Task A_focuser_move_that_reaches_the_driver_after_the_stop_is_stopped_again() {
            using var send = new ManualResetEventSlim();
            motor.Told.OnTake = command => { if (command == "move") { send.Wait(TimeSpan.FromSeconds(10)); } };
            await MoveFocuserAsync();
            await UntilAsync(() => motor.Told.Commands.Length == 1, "the move to be out");

            await focuser.HaltAsync(null, CancellationToken.None);
            send.Set();
            await UntilAsync(() => motor.Told.Commands.Length == 3, "the second stop");

            Assert.That(motor.Told.Commands[1..], Is.All.EqualTo("halt"));
            await UntilAsync(() => !motor.Moves, "the focuser to stand still");
        }

        [Test]
        public async Task A_run_that_was_aborted_sends_no_focuser_move() {
            using var aborted = new CancellationTokenSource();
            await aborted.CancelAsync();

            await Assert.CatchAsync<OperationCanceledException>(() => focuser.MoveToAsync(700, aborted.Token));
            await DomeRigForSafety.AWhileAsync();

            Assert.That(motor.Told.Commands, Is.Empty);
        }

        [Test]
        public async Task The_travel_calibration_of_the_focuser_is_ended_by_a_stop([Values] bool hasHalt) {
            (motor.Moves, motor.Calibrates) = (true, true);
            await UntilAsync(() => Focuser.Runtime.Calibration == "calibrating", "the calibration to show");
            motor.Told.OnTake = command => { if (command == "halt" && !hasHalt) { throw new ASCOM.NotImplementedException("Halt"); } };

            var result = await Build().ExecuteAsync();

            Assert.That(motor.Told.Commands, Is.EqualTo(HaltThenAbort));
            Assert.That(result.FocuserStopped, Is.True);
            Assert.That(result.FailedRungs, Is.Empty);
        }

        [Test]
        public async Task A_stopped_cover_is_neither_open_nor_closed_until_it_is_told_to_move_again() {
            await CoverAsync(open: true);
            await UntilAsync(() => Panel.State == "cover_moving", "the cover to move");
            Assert.That(Panel.CoverStopped, Is.False);

            await panel.HaltCoverAsync(null, CancellationToken.None);
            await UntilAsync(() => Panel.CoverStopped, "the stopped cover");
            Assert.That((lid.Cover, Panel.CoverOpen), Is.EqualTo((CoverStatus.Unknown, false)));

            await CoverAsync(open: true);
            await UntilAsync(() => Panel.State == "cover_moving", "the cover to move again");
            Assert.That(Panel.CoverStopped, Is.False);
            lid.Cover = CoverStatus.Unknown; // it lost its place by itself: nobody stopped it
            await UntilAsync(() => Panel.State != "cover_moving", "the next read");
            Assert.That(Panel.CoverStopped, Is.False);
            Assert.That(lid.Told.Commands, Is.EqualTo(HaltOpen));
        }

        [Test]
        public async Task A_cover_command_that_reaches_the_driver_after_the_stop_is_stopped_again() {
            using var send = new ManualResetEventSlim();
            lid.Told.OnTake = command => { if (command == "open") { send.Wait(TimeSpan.FromSeconds(10)); } };
            await CoverAsync(open: true);
            await UntilAsync(() => lid.Told.Commands.Length == 1, "the command to be out");

            await panel.HaltCoverAsync(null, CancellationToken.None);
            send.Set();
            await UntilAsync(() => lid.Told.Commands.Length == 3 && lid.Cover == CoverStatus.Unknown, "the second stop");

            Assert.That(lid.Told.Commands, Is.EqualTo(OpenHaltHalt));
        }

        // The request asked for the light once the cover had moved.
        [Test]
        public async Task The_light_that_waits_for_a_cover_stays_off_after_a_stop_and_may_still_go_out([Values] bool lightOn) {
            await CoverAsync(open: true, light: lightOn);
            await UntilAsync(() => lid.Cover == CoverStatus.Moving, "the cover to move");

            await panel.HaltCoverAsync(null, CancellationToken.None);
            await Task.Delay(600); // the wait for the cover looks every 200 ms

            Assert.That(lid.Told.Commands, Is.EqualTo(lightOn ? OpenThenHalt : HaltThenLightOff));
        }
    }
}
