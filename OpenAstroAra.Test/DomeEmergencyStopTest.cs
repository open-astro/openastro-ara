#region "copyright"

/*
    Copyright (c) 2026 - present Open Astro contributors

    This Source Code Form is subject to the terms of the Mozilla Public
    License, v. 2.0. If a copy of the MPL was not distributed with this
    file, You can obtain one at http://mozilla.org/MPL/2.0/.
*/

#endregion "copyright"

using Moq;
using NUnit.Framework;
using OpenAstroAra.Sequencer;
using OpenAstroAra.Sequencer.Connections;
using OpenAstroAra.Sequencer.Container;
using OpenAstroAra.Sequencer.SequenceItem.Dome;
using OpenAstroAra.Sequencer.Serialization;
using OpenAstroAra.Server.Contracts;
using OpenAstroAra.Server.Services;
using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Linq;
using System.Text.Json;
using System.Threading;
using System.Threading.Tasks;
using AscomShutter = ASCOM.Common.DeviceInterfaces.ShutterState;

namespace OpenAstroAra.Test {

    /// <summary>
    /// #2500 — Emergency Stop and the dome: a dome that turns and a shutter that opens stop, a shutter that closes finishes.
    /// The emergency stop and the dome service are real; the driver is a stand-in with one stop for both, as ASCOM has.
    /// </summary>
    [TestFixture]
    public class DomeEmergencyStopTest {

        private static readonly ConnectRequestDto Bench = new(new DiscoveredDeviceDto(
            "Dome-1", "Bench Dome", DeviceType.Dome, "127.0.0.1", "127.0.0.1", 11111, 0, false));
        private static readonly string[] Stop = ["stop"];
        private static readonly string[] Close = ["close"];
        private static readonly string[] TurnThenStop = ["turn", "stop"];
        private static readonly string[] TurnStopClose = ["turn", "stop", "close"];
        private static readonly string[] OpenThenStop = ["open", "stop"];
        private static readonly string[] StopThenClose = ["stop", "close"];
        private static readonly string[] CloseThenStop = ["close", "stop"];
        private static readonly string[] CloseStopClose = ["close", "stop", "close"];
        private static readonly string[] StopTurnStop = ["stop", "turn", "stop"];
        private static readonly string[] StopDome = ["stop_dome"];
        private static readonly string[] CloseShutterFailed = ["close_dome_shutter"];
        private static readonly string[] ShutterNotKnown = ["read_dome_shutter"];
        private static readonly string[] RoofLeftOpen = ["roof_left_open"];
        private static readonly string[] MountThenDome = ["mount", "stop"];

        /// <summary>A dome whose moves go on until the test, or a stop, ends them. Only the commands to it are written down.</summary>
        private sealed class MovingDome : FakeDeviceAdapter, IDomeDevice {
            private readonly Lock _lock = new();
            private readonly List<string> _commands = [];
            private AscomShutter _shutter = AscomShutter.Open;
            private bool _turns;
            private double _azimuth = 359; // it passes north on its way
            public Action<string> OnCommand { get; set; } = _ => { };
            /// <summary>Not null = what the driver answers for the shutter, whatever it does.</summary>
            public Func<AscomShutter>? ShutterSays { get; set; }
            public Func<double>? AzimuthSays { get; set; }
            /// <summary>As ASCOM words it: Slewing is true while any part of the dome moves.</summary>
            public volatile bool SlewingCountsTheShutter;
            public volatile bool HasShutter = true;
            /// <summary>False = a roll-off roof.</summary>
            public volatile bool CanTurn = true;

            public IReadOnlyList<string> Commands { get { lock (_lock) { return [.. _commands]; } } }
            public AscomShutter Shutter { get { lock (_lock) { return _shutter; } } set { lock (_lock) { _shutter = value; } } }
            public bool Turns { get { lock (_lock) { return _turns; } } set { lock (_lock) { _turns = value; } } }

            private void Take(string command, Action effect) {
                lock (_lock) {
                    _commands.Add(command);
                }
                OnCommand(command);
                lock (_lock) {
                    effect();
                }
            }

            public AscomShutter ShutterStatus => ShutterSays?.Invoke() ?? Shutter;
            public bool Slewing {
                get {
                    ThrowIfReadFails();
                    return Turns || (SlewingCountsTheShutter && Shutter is AscomShutter.Opening or AscomShutter.Closing);
                }
            }
            public double Azimuth {
                get {
                    if (AzimuthSays is { } says) {
                        return says();
                    }
                    lock (_lock) {
                        return _azimuth = _turns ? (_azimuth + 0.4) % 360 : _azimuth;
                    }
                }
            }
            public void SlewToAzimuth(double azimuth) => Take("turn", () => _turns = true);
            public void Park() => Take("park", () => _turns = true);
            public void FindHome() => Take("home", () => _turns = true);
            public void OpenShutter() => Take("open", () => _shutter = AscomShutter.Opening);
            public void CloseShutter() => Take("close", () => _shutter = AscomShutter.Closing);
            public void AbortSlew() => Take("stop", () => (_turns, _shutter) = (false, _shutter is AscomShutter.Opening or AscomShutter.Closing ? AscomShutter.Error : _shutter));
            public void SetPark() { }
            public void SyncToAzimuth(double azimuth) { }
            public bool AtHome => false;
            public bool AtPark => false;
            public bool CanSetShutter => HasShutter;
            /// <summary>It fails when it is asked what it can do.</summary>
            public volatile bool KeepsAbilitiesSecret;
            public bool CanSetAzimuth => KeepsAbilitiesSecret ? throw new InvalidOperationException("no answer") : CanTurn;
            public bool CanSyncAzimuth => false;
            public bool CanPark => true;
            public bool CanFindHome => true;
            public bool CanSetPark => false;
        }

        private MovingDome driver = null!;
        private DomeService dome = null!;
        private List<NotificationDto> told = null!;
        private Func<Task<bool?>> mountParked = null!;

        [SetUp]
        public void SetUp() {
            driver = new MovingDome();
            told = [];
            mountParked = () => Task.FromResult<bool?>(false);
        }

        [TearDown]
        public void TearDown() {
            dome?.Dispose();
            dome = null!;
            driver.Dispose();
        }

        private static Task UntilAsync(Func<bool> condition, string what) => DomeRigForSafety.UntilAsync(condition, what);

        // The read limit is long: only the tests about a driver that hangs may reach it.
        private async Task ConnectAsync(double readLimitMs = 5_000, double orderCountsMs = 0, double closesWithinMs = 60_000) {
            dome = new DomeService {
                RefreshPeriod = TimeSpan.FromMilliseconds(20),
                DeviceFactory = _ => driver,
                CommandPolicy = DomeService.DomePolicy with { PollInterval = TimeSpan.FromMilliseconds(5) },
                StopReadLimit = TimeSpan.FromMilliseconds(readLimitMs),
                AzimuthWatch = TimeSpan.FromMilliseconds(200),
                CloseBeginsLimit = TimeSpan.FromMilliseconds(200),
                StopPollInterval = TimeSpan.FromMilliseconds(10),
                OrderCountsFor = TimeSpan.FromMilliseconds(orderCountsMs),
                ShutterClosesLimit = TimeSpan.FromMilliseconds(closesWithinMs),
            };
            await dome.ConnectAsync(Bench, null, CancellationToken.None);
            await UntilAsync(() => dome.IsCleanlyConnected, "the dome's first clean read");
        }

        private Task ReadsAsync(DomeShutter shutter) => UntilAsync(() => dome.GetReading().Shutter == shutter, "the dome to read " + shutter);

        private EmergencyStopService Build(IDomePort? port, Action<string>? log = null, ISequencerService? sequencer = null, RigOccupancy? occupancy = null) {
            var mount = new Mock<ITelescopeService>();
            mount.Setup(t => t.GetAsync(It.IsAny<CancellationToken>()))
                .ReturnsAsync(new TelescopeDto("t1", "Mount", EquipmentConnectionState.Connected, null, null!));
            mount.Setup(t => t.AbortSlewAsync(It.IsAny<CancellationToken>())).Callback(() => log?.Invoke("mount")).Returns(Task.CompletedTask);
            mount.Setup(t => t.ReadParkedNowAsync(It.IsAny<CancellationToken>())).Returns(() => mountParked());
            var camera = new Mock<ICameraService>();
            camera.Setup(c => c.GetAsync(It.IsAny<CancellationToken>()))
                .ReturnsAsync(new CameraDto("c1", "Cam", EquipmentConnectionState.Connected, null, null!));
            camera.Setup(c => c.AbortExposureAsync(It.IsAny<CancellationToken>())).Callback(() => log?.Invoke("camera")).Returns(Task.CompletedTask);
            var notifications = new Mock<INotificationService>();
            var mine = told; // the end of a test ends its dome, and that watch still has its word to say
            notifications.Setup(n => n.CreateAsync(It.IsAny<NotificationDto>(), It.IsAny<CancellationToken>()))
                .Callback<NotificationDto, CancellationToken>((n, _) => { lock (mine) { mine.Add(n); } }).Returns(Task.CompletedTask);
            return new EmergencyStopService(camera.Object, () => sequencer, telescope: mount.Object, notifications: notifications.Object,
                occupancy: occupancy, dome: port) { RungTimeout = TimeSpan.FromMinutes(1) };
        }

        private Task<EmergencyStopResultDto> StopAsync() => Build(dome).ExecuteAsync();

        // ─── what stops ───

        [Test]
        public async Task A_dome_that_turns_is_stopped([Values(AscomShutter.Open, AscomShutter.Closed)] AscomShutter shutter) {
            driver.Shutter = shutter;
            await ConnectAsync();
            await dome.SlewAsync(new DomeSlewRequestDto(120), null, CancellationToken.None);
            await UntilAsync(() => driver.Turns, "the dome to turn");

            var result = await StopAsync();

            Assert.That(driver.Commands, Is.EqualTo(TurnThenStop));
            Assert.That((result.DomeStopped, result.DomeShutterCloses), Is.EqualTo((true, false)));
            Assert.That(result.FailedRungs, Is.Empty);
        }

        [Test]
        public async Task A_shutter_that_opens_is_stopped() {
            driver.Shutter = AscomShutter.Closed;
            await ConnectAsync();
            await dome.OpenShutterAsync(null, CancellationToken.None);
            await UntilAsync(() => driver.Shutter == AscomShutter.Opening, "the shutter to open");

            var result = await StopAsync();

            Assert.That(driver.Commands, Is.EqualTo(OpenThenStop));
            Assert.That((result.DomeStopped, result.DomeShutterCloses), Is.EqualTo((true, false)));
            Assert.That(result.FailedRungs, Is.Empty);
        }

        [TestCase(AscomShutter.Open)]
        [TestCase(AscomShutter.Closed)]
        public async Task A_dome_that_rests_gets_no_command(AscomShutter shutter) {
            driver.Shutter = shutter;
            await ConnectAsync();

            var result = await StopAsync();

            Assert.That(driver.Commands, Is.Empty);
            Assert.That((result.DomeStopped, result.DomeShutterCloses), Is.EqualTo((false, false)));
            Assert.That(result.FailedRungs, Is.Empty);
        }

        // A driver can report the old state for a moment after a command.
        [Test]
        public async Task A_dome_just_told_to_turn_is_stopped_although_it_does_not_say_yet_that_it_turns() {
            await ConnectAsync(orderCountsMs: 60_000);
            await dome.SlewAsync(new DomeSlewRequestDto(120), null, CancellationToken.None);
            await UntilAsync(() => driver.Turns, "the dome to turn");
            driver.Turns = false;

            await StopAsync();

            Assert.That(driver.Commands, Is.EqualTo(TurnThenStop));
        }

        // ─── what finishes ───

        [Test]
        public async Task A_shutter_closed_by_hand_finishes([Values] bool fromTheApp, [Values] bool slewingCountsTheShutter) {
            driver.SlewingCountsTheShutter = slewingCountsTheShutter;
            await ConnectAsync();
            if (fromTheApp) {
                await dome.CloseShutterAsync(null, CancellationToken.None);
                await UntilAsync(() => driver.Shutter == AscomShutter.Closing, "the shutter to close");
            } else {
                driver.Shutter = AscomShutter.Closing; // a wall switch
            }

            var result = await StopAsync();

            Assert.That(driver.Commands, Is.EqualTo(fromTheApp ? Close : []), "no stop");
            Assert.That(driver.Shutter, Is.EqualTo(AscomShutter.Closing));
            Assert.That((result.DomeStopped, result.DomeShutterCloses), Is.EqualTo((false, true)));
            Assert.That(result.FailedRungs, Is.Empty);
        }

        [Test]
        public async Task A_shutter_that_a_plan_closes_finishes_when_the_stop_aborts_the_plan() {
            await ConnectAsync();
            var factory = HeadlessSequencerFactory.WithDefaults(dome: dome);
            var root = new SequentialContainer { Name = "Night" };
            root.Items.Add(new CloseDomeShutter(dome));
            using var body = JsonDocument.Parse(new SequenceJsonConverter(factory).Serialize(root));
            var plan = body.RootElement.Clone();
            var store = new Mock<ISequenceService>();
            store.Setup(s => s.GetAsync(It.IsAny<Guid>(), It.IsAny<CancellationToken>())).ReturnsAsync((Guid asked, CancellationToken _) =>
                new SequenceDto(asked, "Night", null, DateTimeOffset.UnixEpoch, DateTimeOffset.UnixEpoch, plan, null));
            var sequencer = new SequencerService(new SequenceBodyDeserializer(factory), new Mock<IWsBroadcaster>().Object, sequencesResolver: () => store.Object);
            var id = Guid.NewGuid();
            await sequencer.StartAsync(id, new SequenceStartRequestDto(DryRun: false, StartFromInstructionIndex: null, ContinueOnRecoverableErrors: false), null, CancellationToken.None);
            await UntilAsync(() => driver.Shutter == AscomShutter.Closing, "the plan to close the shutter");

            var result = await Build(dome, sequencer: sequencer).ExecuteAsync();
            var sw = Stopwatch.StartNew();
            while ((await sequencer.GetRunStateAsync(id, CancellationToken.None))?.State != SequenceRunState.Stopped) {
                Assert.That(sw.Elapsed, Is.LessThan(TimeSpan.FromSeconds(10)), "timed out waiting for the end of the plan");
                await Task.Delay(10);
            }

            Assert.That(result.RunsAborted, Is.EqualTo(1));
            Assert.That(driver.Commands, Is.EqualTo(Close), "the abort of the plan sends no stop either");
            Assert.That(driver.Shutter, Is.EqualTo(AscomShutter.Closing));
            Assert.That(result.DomeShutterCloses, Is.True);
        }

        [Test]
        public async Task A_shutter_that_bad_weather_closes_finishes() {
            await ConnectAsync();
            using var rig = new DomeRigForSafety();
            rig.Restart(dome: () => dome);
            await rig.WeatherAsync(safe: false);
            await UntilAsync(() => driver.Shutter == AscomShutter.Closing, "the weather to close the shutter");

            rig.EmergencyStop();
            var result = await StopAsync();
            await DomeRigForSafety.AWhileAsync();
            Assert.That(driver.Shutter, Is.EqualTo(AscomShutter.Closing));
            driver.Shutter = AscomShutter.Closed;
            await rig.ToldAsync(SafetyReactionService.DomeClosedTitle);

            Assert.That(driver.Commands, Is.EqualTo(Close));
            Assert.That(result.DomeShutterCloses, Is.True);
        }

        // ─── the dome turns while its shutter closes ───

        [Test]
        public async Task A_dome_that_turns_while_its_shutter_closes_is_stopped_and_the_shutter_closes_again() {
            await ConnectAsync();
            (driver.Shutter, driver.Turns) = (AscomShutter.Closing, true);

            var result = await StopAsync();

            Assert.That(driver.Commands, Is.EqualTo(StopThenClose));
            Assert.That((driver.Turns, driver.Shutter), Is.EqualTo((false, AscomShutter.Closing)));
            Assert.That((result.DomeStopped, result.DomeShutterCloses), Is.EqualTo((true, true)));
            Assert.That(result.FailedRungs, Is.Empty);

            driver.Shutter = AscomShutter.Closed;
            await DomeRigForSafety.AWhileAsync();
            Assert.That(told.Select(n => n.Title), Has.None.EqualTo(EmergencyStopService.ShutterNotClosedTitle));
        }

        // A heavy dome needs a moment to begin its turn.
        [Test]
        public async Task A_dome_just_told_to_turn_that_has_not_moved_yet_is_stopped_while_its_shutter_closes_and_the_shutter_closes_again() {
            await ConnectAsync(orderCountsMs: 60_000);
            await dome.SlewAsync(new DomeSlewRequestDto(120), null, CancellationToken.None);
            await UntilAsync(() => driver.Turns, "the dome to turn");
            (driver.Turns, driver.Shutter) = (false, AscomShutter.Closing);

            var result = await StopAsync();

            Assert.That(driver.Commands, Is.EqualTo(TurnStopClose));
            Assert.That((result.DomeStopped, result.DomeShutterCloses), Is.EqualTo((true, true)));
        }

        [Test]
        public async Task A_dome_that_turns_when_its_shutter_was_just_told_to_close_gets_the_close_again() {
            await ConnectAsync(orderCountsMs: 60_000);
            await dome.CloseShutterAsync(null, CancellationToken.None);
            await UntilAsync(() => driver.Shutter == AscomShutter.Closing, "the shutter to close");
            var stopped = false;
            driver.ShutterSays = () => stopped ? driver.Shutter : AscomShutter.Open; // it does not say yet that it closes
            driver.OnCommand = command => stopped |= command == "stop";
            driver.Turns = true;

            var result = await StopAsync();

            Assert.That(driver.Commands, Is.EqualTo(CloseStopClose));
            Assert.That(result.DomeShutterCloses, Is.True);
        }

        [Test]
        public async Task The_close_is_sent_again_also_when_the_stop_failed([Values] bool closeFailsToo) {
            await ConnectAsync();
            (driver.Shutter, driver.Turns) = (AscomShutter.Closing, true);
            driver.OnCommand = command => {
                if (command == "stop" || closeFailsToo) {
                    throw new InvalidOperationException("no answer");
                }
            };

            var result = await StopAsync();

            Assert.That(driver.Commands, Is.EqualTo(StopThenClose));
            Assert.That(result.FailedRungs, Is.EqualTo(closeFailsToo ? [.. StopDome, .. CloseShutterFailed] : StopDome));
            Assert.That((result.DomeStopped, result.DomeShutterCloses), Is.EqualTo((false, !closeFailsToo)));
        }

        [Test]
        public async Task A_shutter_that_does_not_close_again_is_named() {
            await ConnectAsync();
            (driver.Shutter, driver.Turns) = (AscomShutter.Closing, true);
            driver.OnCommand = command => {
                if (command == "close") {
                    driver.ShutterSays = () => AscomShutter.Error; // it takes the command and stands still
                }
            };

            var result = await StopAsync();

            Assert.That(driver.Commands, Is.EqualTo(StopThenClose), "one close, no more");
            Assert.That(result.FailedRungs, Is.EqualTo(CloseShutterFailed));
            Assert.That((result.DomeStopped, result.DomeShutterCloses), Is.EqualTo((true, false)));
        }

        [Test]
        public async Task A_shutter_that_begins_to_close_again_and_never_reports_closed_raises_an_alert() {
            await ConnectAsync(closesWithinMs: 100);
            (driver.Shutter, driver.Turns) = (AscomShutter.Closing, true);

            await StopAsync();
            await UntilAsync(() => { lock (told) { return told.Any(n => n.Title == EmergencyStopService.ShutterNotClosedTitle); } }, "the alert");

            Assert.That(told[^1].Severity, Is.EqualTo(NotificationSeverity.Critical));
            Assert.That(driver.Commands, Is.EqualTo(StopThenClose), "nothing more is sent");
        }

        // Slewing and an azimuth that cannot be read: the dome may turn. A stop would hold the shutter open, so none is sent.
        [Test]
        public async Task A_closing_shutter_finishes_when_nobody_can_say_whether_the_dome_turns() {
            await ConnectAsync();
            (driver.Shutter, driver.Turns) = (AscomShutter.Closing, true);
            driver.AzimuthSays = () => throw new InvalidOperationException("no answer");

            var result = await StopAsync();

            Assert.That(driver.Commands, Is.Empty);
            Assert.That(result.DomeShutterCloses, Is.True);
            Assert.That(result.FailedRungs, Is.EqualTo(StopDome), "the person has to look at the dome");
        }

        // ─── a roof ───

        private async Task ConnectClosingRoofAsync(double readLimitMs = 5_000, bool slewingCountsTheRoof = true) {
            driver.CanTurn = false;
            driver.SlewingCountsTheShutter = slewingCountsTheRoof;
            await ConnectAsync(readLimitMs);
            driver.Shutter = AscomShutter.Closing;
        }

        [Test]
        public async Task A_closing_roof_finishes_over_a_parked_mount() {
            await ConnectClosingRoofAsync();
            mountParked = () => Task.FromResult<bool?>(true);

            var result = await StopAsync();

            Assert.That(driver.Commands, Is.Empty);
            Assert.That(driver.Shutter, Is.EqualTo(AscomShutter.Closing));
            Assert.That((result.DomeStopped, result.DomeShutterCloses), Is.EqualTo((false, true)));
            Assert.That(result.FailedRungs, Is.Empty);
        }

        // Some drivers do not count the roof in Slewing: it moves although they say that nothing does.
        [Test]
        public async Task A_closing_roof_stops_when_the_mount_is_not_known_to_be_parked(
                [Values("not parked", "not known", "no answer", "a fault")] string mount, [Values] bool slewingCountsTheRoof) {
            await ConnectClosingRoofAsync(readLimitMs: mount == "no answer" ? 300 : 5_000, slewingCountsTheRoof);
            var never = new TaskCompletionSource<bool?>();
            mountParked = () => mount switch {
                "not parked" => Task.FromResult<bool?>(false),
                "not known" => Task.FromResult<bool?>(null),
                "no answer" => never.Task,
                _ => throw new InvalidOperationException("the mount"),
            };

            var result = await StopAsync();

            Assert.That(driver.Commands, Is.EqualTo(Stop), "the stop, and no close after it");
            Assert.That((result.DomeStopped, result.DomeShutterCloses), Is.EqualTo((true, false)));
            Assert.That(result.FailedRungs, Is.EqualTo(RoofLeftOpen), "the person has to close it");
            Assert.That(told[^1].Message, Does.Contain("the closing roof stays part way open"));
        }

        // As right after the connect. A roof has no azimuth.
        [TestCase(false)]
        [TestCase(true)]
        public async Task A_closing_roof_that_has_not_said_yet_that_it_cannot_turn_stops_too(bool turnsOutADome) {
            driver.KeepsAbilitiesSecret = true;
            if (!turnsOutADome) {
                driver.AzimuthSays = () => throw new ASCOM.NotImplementedException("Azimuth");
            }
            await ConnectClosingRoofAsync();

            var result = await StopAsync();

            Assert.That(driver.Commands, Is.EqualTo(turnsOutADome ? [] : Stop));
            Assert.That(result.FailedRungs, Is.EqualTo(turnsOutADome ? [] : RoofLeftOpen));
        }

        [Test]
        public async Task An_opening_roof_stops_over_a_parked_mount_too() {
            await ConnectClosingRoofAsync();
            driver.Shutter = AscomShutter.Opening;
            mountParked = () => Task.FromResult<bool?>(true);

            var result = await StopAsync();

            Assert.That(driver.Commands, Is.EqualTo(Stop));
            Assert.That(result.FailedRungs, Is.Empty);
        }

        [Test]
        public async Task A_closing_roof_that_does_not_take_the_stop_is_named_as_that() {
            await ConnectClosingRoofAsync();
            driver.OnCommand = _ => throw new InvalidOperationException("no answer");

            var result = await StopAsync();

            Assert.That(driver.Commands, Is.EqualTo(Stop));
            Assert.That((result.DomeStopped, result.DomeShutterCloses), Is.EqualTo((false, false)));
            Assert.That(result.FailedRungs, Is.EqualTo(StopDome));
        }

        [Test]
        public async Task A_roof_that_was_closed_before_the_stop_landed_is_not_said_to_be_open() {
            await ConnectClosingRoofAsync();
            driver.OnCommand = _ => driver.Shutter = AscomShutter.Closed;

            var result = await StopAsync();

            Assert.That(driver.Commands, Is.EqualTo(Stop));
            Assert.That(result.FailedRungs, Is.Empty);
        }

        // After a routine that holds the mount the dome is looked at again, and finds the roof part way.
        [Test]
        public async Task A_roof_left_open_is_named_once_when_the_dome_is_looked_at_again() {
            await ConnectClosingRoofAsync();
            var runs = true;
            var occupancy = new RigOccupancy().Register("Center", RigHolding.Mount, () => runs, (_, _) => {
                runs = false;
                return Task.CompletedTask;
            });

            var result = await Build(dome, occupancy: occupancy).ExecuteAsync();

            Assert.That(driver.Commands, Is.EqualTo(Stop));
            Assert.That(result.FailedRungs, Is.EqualTo(RoofLeftOpen));
        }

        // ─── a shutter that cannot be read ───

        [TestCase(AscomShutter.Closing, DomeShutter.Closing, false)]
        [TestCase(AscomShutter.Opening, DomeShutter.Opening, true)]
        public async Task A_shutter_that_cannot_be_read_counts_as_it_was_last_known(AscomShutter last, DomeShutter reads, bool stops) {
            driver.Shutter = last;
            await ConnectAsync();
            await ReadsAsync(reads);
            driver.ShutterSays = () => throw new InvalidOperationException("no answer");
            await ReadsAsync(DomeShutter.Unknown);

            var result = await StopAsync();

            Assert.That(driver.Commands, Is.EqualTo(stops ? Stop : []));
            Assert.That((result.DomeStopped, result.DomeShutterCloses), Is.EqualTo((stops, !stops)));
            Assert.That(result.FailedRungs, Is.Empty);
        }

        [Test]
        public async Task A_shutter_that_never_said_how_it_stands_stops_the_dome_and_may_be_open() {
            driver.ShutterSays = () => throw new InvalidOperationException("no answer");
            await ConnectAsync();

            var result = await StopAsync();

            Assert.That(driver.Commands, Is.EqualTo(Stop));
            Assert.That(result.DomeStopped, Is.True);
            Assert.That(result.FailedRungs, Is.EqualTo(ShutterNotKnown));
        }

        [Test]
        public async Task A_dome_without_a_shutter_is_not_said_to_be_open() {
            driver.HasShutter = false;
            driver.ShutterSays = () => throw new InvalidOperationException("there is none");
            await ConnectAsync();
            driver.Turns = true;

            var result = await StopAsync();

            Assert.That(driver.Commands, Is.EqualTo(Stop));
            Assert.That(result.FailedRungs, Is.Empty);
        }

        // ─── the other steps ───

        [Test]
        public async Task A_rig_without_a_dome_or_with_one_that_is_not_connected_names_no_dome([Values] bool chosen) {
            if (chosen) {
                await ConnectAsync();
                await dome.DisconnectAsync(null, CancellationToken.None);
                await UntilAsync(() => !dome.GetStatus().Connected, "the disconnect");
            }

            var result = await Build(chosen ? dome : null).ExecuteAsync();

            Assert.That(driver.Commands, Is.Empty);
            Assert.That((result.DomeStopped, result.DomeShutterCloses), Is.EqualTo((false, false)));
            Assert.That(result.FailedRungs, Is.Empty);
            Assert.That(result.MountStopped, Is.True);
        }

        [Test]
        public async Task The_mount_gets_its_stop_before_the_dome() {
            await ConnectAsync();
            driver.Turns = true;
            var log = new List<string>();
            void Note(string what) { lock (log) { log.Add(what); } }
            driver.OnCommand = Note;

            await Build(dome, Note).ExecuteAsync();

            Assert.That(log.Where(line => line != "camera"), Is.EqualTo(MountThenDome));
        }

        [TestCase("the stop")]
        [TestCase("the reads")]
        public async Task A_dome_driver_that_hangs_holds_no_other_step_back(string what) {
            await ConnectAsync(readLimitMs: 50);
            driver.Turns = true;
            using var answers = new ManualResetEventSlim();
            void Hang() => answers.Wait(TimeSpan.FromSeconds(30));
            if (what == "the reads") {
                driver.ShutterSays = () => { Hang(); return AscomShutter.Open; };
            }
            driver.OnCommand = _ => Hang();
            var last = 0;
            var stop = Build(dome, step => { if (step == "camera") { Volatile.Write(ref last, 1); } });
            try {
                var running = stop.ExecuteAsync();
                await UntilAsync(() => Volatile.Read(ref last) == 1, "the exposure's abort, behind the mount's stop");
                Assert.That(running.IsCompleted, Is.False, "the dome still hangs");
                answers.Set();
                var result = await running.WaitAsync(TimeSpan.FromSeconds(30));

                Assert.That((result.MountStopped, result.ExposureAborted, result.DomeStopped), Is.EqualTo((true, true, true)));
            } finally {
                answers.Set();
            }
        }

        [Test]
        public async Task A_dome_driver_that_never_answers_is_named() {
            await ConnectAsync();
            driver.Turns = true;
            using var answers = new ManualResetEventSlim();
            driver.OnCommand = _ => answers.Wait(TimeSpan.FromSeconds(30));
            var stop = Build(dome);
            stop.RungTimeoutFor = rung => rung == "stop dome (first)" ? TimeSpan.FromMilliseconds(100) : TimeSpan.FromMinutes(1);
            try {
                var result = await stop.ExecuteAsync().WaitAsync(TimeSpan.FromSeconds(20));

                Assert.That(result.FailedRungs, Is.EqualTo(StopDome));
                Assert.That((result.MountStopped, result.ExposureAborted, result.DomeStopped), Is.EqualTo((true, true, false)));
            } finally {
                answers.Set();
            }
        }

        // Center turns the dome with the mount: it can do that until its own stop lands.
        [Test]
        public async Task A_turn_that_a_routine_sent_after_the_first_stop_is_stopped_too() {
            await ConnectAsync();
            driver.Turns = true;
            var runs = true;
            var occupancy = new RigOccupancy().Register("Center", RigHolding.Mount, () => runs, async (_, _) => {
                await UntilAsync(() => driver.Commands.Count == 1 && !driver.Turns, "the first stop");
                driver.SlewToAzimuth(90);
                runs = false;
            });

            var result = await Build(dome, occupancy: occupancy).ExecuteAsync();

            Assert.That(driver.Commands, Is.EqualTo(StopTurnStop));
            Assert.That(driver.Turns, Is.False);
            Assert.That(result.DomeStopped, Is.True);
        }

        [Test]
        public async Task The_domes_own_stop_still_stops_a_closing_shutter() {
            await ConnectAsync();
            await dome.CloseShutterAsync(null, CancellationToken.None);
            await UntilAsync(() => driver.Shutter == AscomShutter.Closing, "the shutter to close");

            await dome.AbortSlewAsync(null, CancellationToken.None);

            Assert.That(driver.Commands, Is.EqualTo(CloseThenStop));
        }
    }
}
