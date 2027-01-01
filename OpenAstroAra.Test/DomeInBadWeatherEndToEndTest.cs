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
using OpenAstroAra.Astrometry;
using OpenAstroAra.Core.Model;
using OpenAstroAra.Core.Model.Equipment;
using OpenAstroAra.Equipment.Interfaces;
using OpenAstroAra.Equipment.Interfaces.Mediator;
using OpenAstroAra.PlateSolving;
using OpenAstroAra.PlateSolving.Interfaces;
using OpenAstroAra.Sequencer.Connections;
using OpenAstroAra.Sequencer.Container;
using OpenAstroAra.Sequencer.Interfaces;
using OpenAstroAra.Sequencer.SequenceItem;
using OpenAstroAra.Sequencer.SequenceItem.Utility;
using OpenAstroAra.Sequencer.Serialization;
using OpenAstroAra.Sequencer.Utility;
using OpenAstroAra.Server.Contracts;
using OpenAstroAra.Server.Contracts.Refusals;
using OpenAstroAra.Server.Contracts.WsEvents;
using OpenAstroAra.Server.Services;
using System;
using System.Collections.Generic;
using System.Linq;
using System.Text.Json;
using System.Threading;
using System.Threading.Tasks;
using AscomShutter = ASCOM.Common.DeviceInterfaces.ShutterState;

namespace OpenAstroAra.Test {

    /// <summary>#1901 — bad weather, good weather and the person's Resume on a rig with a dome, end to end: the reaction, the
    /// sequencer with its run, the mount service and the dome service are real. The two drivers (<see cref="ParkingMount"/>,
    /// <see cref="SlowDome"/>), the monitor and the plate solver are stand-ins.</summary>
    [TestFixture]
    [NonParallelizable] // the dome service publishes through the process-global Notifier, and FrameInHand holds static state
    public partial class DomeInBadWeatherEndToEndTest {

        private static readonly SequenceStartRequestDto StartReq = new(DryRun: false, StartFromInstructionIndex: null, ContinueOnRecoverableErrors: false);
        private static readonly string[] ClosedOnTheParkedMount = ["close, mount parked"];
        private static readonly string[] ClosedTwiceOnTheParkedMount = ["close, mount parked", "close, mount parked"];

        /// <summary>A step no pause can stop: the pause lands when it ends.</summary>
        private sealed class FrameInHand : SequenceItem {
            internal static TaskCompletionSource Ends = new();
            internal static FrameInHand? Running;
            public FrameInHand() { }
            private FrameInHand(FrameInHand cloneMe) : base(cloneMe) { }
            public override Task Execute(IProgress<ApplicationStatus> progress, CancellationToken token) {
                Running = this;
                return Ends.Task;
            }
            public override object Clone() => new FrameInHand(this);
        }

        /// <summary>A light: with one still to come the plan needs a mount that tracks.</summary>
        internal class Light : SequenceItem, IExposureItem {
            public Light() { }
            protected Light(Light cloneMe) : base(cloneMe) { }
            public double ExposureTime { get; set; }
            public int Gain { get; set; }
            public int Offset { get; set; }
            public string ImageType { get; set; } = "LIGHT";
            public BinningMode Binning { get; set; } = new(1, 1);
            public override Task Execute(IProgress<ApplicationStatus> progress, CancellationToken token) => Task.CompletedTask;
            public override object Clone() => new Light(this);
        }

        private RealMountAndDome gear = null!;
        private DomeRigForSafety rig = null!;
        private SequencerService sequencer = null!;
        private Guid id;
        private int centred;
        private Coordinates? centredOn;
        private readonly List<NotificationDto> told = new();

        [SetUp]
        public async Task SetUp() {
            gear = await RealMountAndDome.ConnectAsync();
            rig = new DomeRigForSafety();
            (centred, centredOn, id) = (0, null, Guid.NewGuid());
            told.Clear();
            FrameInHand.Ends = new(TaskCreationOptions.RunContinuationsAsynchronously);
        }

        [TearDown]
        public async Task TearDown() {
            FrameInHand.Ends.TrySetResult();
            await sequencer.AbortAsync(id, null, CancellationToken.None);
            rig.Dispose();
            gear.Dispose();
        }

        private async Task StartAsync(bool withFrame = false, bool withDome = true, bool aimed = false, bool withLight = false, (DeepSkyObjectContainer Plan, int WaitsAt)? nested = null) {
            var factory = nested is not null ? HeadlessSequencerFactory.WithDefaults(telescopeMediator: NestedBlocks.Mount(_ => { })) : HeadlessSequencerFactory.WithDefaults();
            factory.Items.Add(new FrameInHand());
            factory.Items.Add(new Light());
            var target = new DeepSkyObjectContainer(new HeadlessProfileService()) { Name = "M31" };
            if (aimed) {
                target.Target.InputCoordinates = new InputCoordinates(new Coordinates(Angle.ByDegree(10.7), Angle.ByDegree(41.3), Epoch.J2000));
            }
            target.Items.Add(withFrame ? new FrameInHand() : new WaitForTimeSpan { Time = 2 });
            target.Items.Add(withLight ? new Light() : new Annotation { Name = "after the pause" });
            var root = new SequentialContainer { Name = "Night" };
            root.Items.Add(nested?.Plan ?? target);
            using var body = JsonDocument.Parse(new SequenceJsonConverter(factory).Serialize(root));
            var plan = body.RootElement.Clone();
            var store = new Mock<ISequenceService>();
            store.Setup(s => s.GetAsync(It.IsAny<Guid>(), It.IsAny<CancellationToken>())).ReturnsAsync((Guid asked, CancellationToken _) =>
                new SequenceDto(asked, "Night", null, DateTimeOffset.UnixEpoch, DateTimeOffset.UnixEpoch, plan, null));
            var notifications = new Mock<INotificationService>();
            notifications.Setup(n => n.CreateAsync(It.IsAny<NotificationDto>(), It.IsAny<CancellationToken>()))
                .Callback<NotificationDto, CancellationToken>((n, _) => { lock (told) { told.Add(n); } }).Returns(Task.CompletedTask);
            var centring = new Mock<ICenteringService>();
            centring.Setup(c => c.CenterOnTarget(It.IsAny<Coordinates>(), It.IsAny<CenterOptions>(), It.IsAny<IProgress<PlateSolveProgress>?>(),
                It.IsAny<IProgress<ApplicationStatus>?>(), It.IsAny<CancellationToken>())).ReturnsAsync((Coordinates place, CenterOptions _, IProgress<PlateSolveProgress>? _,
                    IProgress<ApplicationStatus>? _, CancellationToken _) => {
                    centredOn = place;
                    Interlocked.Increment(ref centred);
                    return new PlateSolveResult { Success = true };
                });
            var apps = new Mock<IWsBroadcaster>();
            apps.Setup(a => a.PublishAsync(It.IsAny<WsEvent>(), It.IsAny<JsonElement>(), It.IsAny<CancellationToken>()))
                .Callback<WsEvent, JsonElement, CancellationToken>((sent, _, _) => AppsAreTold(sent.Token)).Returns(Task.CompletedTask);
            sequencer = new SequencerService(new SequenceBodyDeserializer(factory), apps.Object, sequencesResolver: () => store.Object, notifications: notifications.Object,
                centeringResolver: () => centring.Object, telescopeResolver: () => gear.Mount.Service, telescopeServiceResolver: () => gear.Mount.Service,
                safetyReactionResolver: () => rig.Safety) {
                MountStopPollInterval = TimeSpan.FromMilliseconds(10),
                PauseLandsPollInterval = TimeSpan.FromMilliseconds(10),
            };
            rig.Restart(sequencer: () => sequencer, dome: withDome ? () => gear.Dome : () => null, telescope: gear.Mount.Service, faults: () => faults);
            await sequencer.StartAsync(id, StartReq, null, CancellationToken.None);
            await UntilAsync(s => s?.State == SequenceRunState.Running && s.CurrentInstructionIndex == (nested?.WaitsAt ?? 0), "the first step");
        }

        private async Task UntilAsync(Func<SequenceRunStateDto?, bool> reached, string what) {
            for (var i = 0; i < 500; i++) {
                if (reached(await sequencer.GetRunStateAsync(id, CancellationToken.None))) {
                    return;
                }
                await Task.Delay(20);
            }
            Assert.Fail("timed out waiting for " + what + ", state " + (await StateAsync()));
        }

        private async Task<SequenceRunState?> StateAsync() => (await sequencer.GetRunStateAsync(id, CancellationToken.None))?.State;
        private Task PausedAsync() => UntilAsync(s => s?.State == SequenceRunState.Paused, "the pause");
        private Task CompletedAsync() => UntilAsync(s => s?.State == SequenceRunState.Completed, "the run to go on to its end");
        private Task ResumeAsync() => sequencer.ResumeAsync(id, null, null, CancellationToken.None);

        private async Task<RefusalException> RefusedAsync() => (await Assert.ThrowsAsync<RefusalException>(ResumeAsync))!;

        private async Task ItRainsAsync() {
            await rig.CloseForTheWeatherAsync();
            await PausedAsync();
        }

        private async Task ItIsSafeAgainAsync() {
            await rig.WeatherAsync(safe: true);
            await rig.ToldAsync(SafetyReactionService.OpenTheDomeTitle);
        }

        private void NothingMoved(string because) {
            Assert.That(gear.Driver.Moves, Is.EqualTo((0, 0)), "no unpark and no tracking: " + because);
            Assert.That(gear.Driver.Parked, Is.True, because);
        }

        [Test]
        public async Task Rain_closes_the_dome_on_the_parked_mount_and_the_person_opens_it_and_resumes_the_plan() {
            await StartAsync(aimed: true);
            await ItRainsAsync();
            Assert.That(gear.Shutter.Commands, Is.EqualTo(ClosedOnTheParkedMount));
            Assert.That(gear.Reads, Is.EqualTo(DomeShutter.Closed));

            await ItIsSafeAgainAsync();
            NothingMoved("the dome is closed");
            Assert.That(await StateAsync(), Is.EqualTo(SequenceRunState.Paused));

            var refused = await RefusedAsync();
            Assert.That((refused.Cause, refused.Message), Is.EqualTo((RefusalCatalog.DomeNotOpen, "The dome is closed. Open it, then press Resume.")));
            Assert.That(refused.Parameters!["dome"], Is.EqualTo("closed"));
            await DomeRigForSafety.AWhileAsync();
            NothingMoved("the Resume was refused");
            Assert.That(await StateAsync(), Is.EqualTo(SequenceRunState.Paused));

            await gear.ByHandAsync(AscomShutter.Open, DomeShutter.Open);
            await ResumeAsync();
            await ResumeAsync(); // a second tap
            await CompletedAsync();
            Assert.That(gear.Driver.Moves, Is.EqualTo((1, 1)), "unparked and tracking again, once");
            Assert.That(centred, Is.EqualTo(1), "and back on the target before the next frame");
            Assert.That(rig.Notices[^1].Severity, Is.EqualTo(NotificationSeverity.Info), "\"open the dome\" is over");
            Assert.That(gear.Shutter.Commands, Is.EqualTo(ClosedOnTheParkedMount), "Ara opened nothing");
        }

        [TestCase("opening", SafetyReactionService.DomeNotFullyOpenLine)]
        [TestCase("closing", SafetyReactionService.DomeNotFullyOpenLine)]
        [TestCase("error", SafetyReactionService.DomeNotFullyOpenLine)]
        [TestCase("out of reach", SafetyReactionService.DomeNotSeenLine)]
        public async Task Resume_is_refused_under_a_dome_that_does_not_read_fully_open(string dome, string line) {
            await StartAsync();
            await ItRainsAsync();
            await ItIsSafeAgainAsync();
            switch (dome) {
                case "opening": await gear.ByHandAsync(AscomShutter.Opening, DomeShutter.Opening); break;
                case "closing": await gear.ByHandAsync(AscomShutter.Closing, DomeShutter.Closing); break;
                case "error": await gear.ByHandAsync(AscomShutter.Error, DomeShutter.Error); break;
                default:
                    gear.Shutter.Goes();
                    await gear.DomeReadsAsync(null);
                    break;
            }

            var refused = await RefusedAsync();
            Assert.That(refused.Message, Is.EqualTo(line));
            Assert.That(refused.Parameters!["dome"], Is.EqualTo(dome == "out of reach" ? "not_seen" : "not_fully_open"));
            await DomeRigForSafety.AWhileAsync();

            NothingMoved(dome);
            Assert.That(await StateAsync(), Is.EqualTo(SequenceRunState.Paused));
        }

        [Test]
        public async Task A_Resume_in_the_rain_behind_a_closed_dome_does_not_ask_to_open_it() {
            await StartAsync();
            await ItRainsAsync();

            var refused = await RefusedAsync();
            Assert.That((refused.Cause, refused.Message), Is.EqualTo((RefusalCatalog.DomeNotOpen, "It is still unsafe. When it is safe again, open the dome and press Resume.")));
            Assert.That(refused.Parameters!["dome"], Is.EqualTo("still_unsafe"));
            NothingMoved("it rains");
            Assert.That(await StateAsync(), Is.EqualTo(SequenceRunState.Paused));
        }

        // A station and no monitor: nothing can read "safe" after the person disconnected the station with the silent sensor.
        [Test]
        public async Task A_silent_station_the_person_disconnected_leaves_the_dome_and_the_Resume_to_them([Values] bool autoResume) {
            rig.AutoResume = autoResume;
            await StartAsync();
            await rig.WeatherAsync(safe: null);
            await rig.StationAsync(Humidity(95));
            await rig.ToldAsync(SafetyReactionService.DomeClosedTitle);
            await PausedAsync();
            for (var i = 0; i < 5; i++) {
                await rig.StationAsync(Humidity(null));
            }
            Assert.That((await RefusedAsync()).Message, Is.EqualTo(SafetyReactionService.StillUnsafeLine), "Ara still waits for the sensor");

            for (var i = 0; i < 5; i++) {
                await rig.StationAsync(Humidity(null, EquipmentConnectionState.Disconnected));
            }
            await rig.ToldAsync(SafetyReactionService.NothingWatchesTitle);
            Assert.That(rig.Notices[^1].Message, Does.Contain("Ara does not know the weather").And.Contain(SafetyReactionService.DomeClosedLine).And.Not.Contain("safe again"));
            Assert.That((await RefusedAsync()).Message, Is.EqualTo(SafetyReactionService.DomeClosedLine));
            NothingMoved("the dome is closed");

            await gear.ByHandAsync(AscomShutter.Open, DomeShutter.Open);
            await ResumeAsync();
            await CompletedAsync();
            Assert.That(gear.Driver.Moves, Is.EqualTo((1, 1)));
        }

        // The person disconnects a source that still reads unsafe: nothing goes on by itself, their Resume does, and a source
        // that comes back in the rain is heard.
        [Test]
        public async Task With_every_source_disconnected_the_persons_Resume_goes_on_and_the_next_rain_closes_the_dome_again() {
            await StartAsync();
            await ItRainsAsync();
            rig.MonitorLost = true;
            await rig.WeatherAsync(safe: null);
            Assert.That((await RefusedAsync()).Message, Is.EqualTo(SafetyReactionService.StillUnsafeLine), "a lost monitor is no word of the person");
            rig.MonitorLost = false;
            await rig.WeatherAsync(safe: null);
            await gear.ByHandAsync(AscomShutter.Open, DomeShutter.Open);
            await DomeRigForSafety.AWhileAsync();
            NothingMoved("nobody pressed Resume");

            await ResumeAsync();
            await CompletedAsync();
            Assert.That(gear.Driver.Moves, Is.EqualTo((1, 1)));
            Assert.That(rig.Safety.IsHoldingRig, Is.False);

            await rig.WeatherAsync(safe: false);
            await DomeRigForSafety.UntilAsync(() => gear.Shutter.Commands.Count == 2, "the dome to close again");
            Assert.That(gear.Shutter.Commands, Is.EqualTo(ClosedTwiceOnTheParkedMount));
        }

        // Ara moves nothing by itself then, so the person's Resume brings the mount out of its park, also without a dome.
        [Test]
        public async Task Without_a_dome_the_persons_Resume_unparks_the_mount_when_nothing_watches_the_weather() {
            await StartAsync(withDome: false);
            await rig.WeatherAsync(safe: false);
            await DomeRigForSafety.UntilAsync(() => ((ITelescopeMediator)gear.Mount.Service).GetInfo().AtPark, "the mount to read parked");
            await PausedAsync();
            await rig.WeatherAsync(safe: null);
            await rig.ToldAsync(SafetyReactionService.NothingWatchesTitle);
            await DomeRigForSafety.AWhileAsync();
            NothingMoved("nobody pressed Resume");

            await ResumeAsync();
            await CompletedAsync();
            Assert.That(gear.Driver.Moves, Is.EqualTo((1, 1)));
        }

        // The person resumed the plan that was left to them, and a full disk pauses it: the next weather does not own that pause.
        [Test]
        public async Task A_plan_the_person_took_on_and_something_else_paused_is_not_resumed_after_the_next_bad_weather() {
            await StartAsync(withDome: false, aimed: true);
            await rig.WeatherAsync(safe: false);
            await DomeRigForSafety.UntilAsync(() => ((ITelescopeMediator)gear.Mount.Service).GetInfo().AtPark, "the mount to read parked");
            await PausedAsync();
            await rig.WeatherAsync(safe: null);
            await rig.ToldAsync(SafetyReactionService.NothingWatchesTitle);
            await ResumeAsync();
            await DomeRigForSafety.UntilAsync(() => Volatile.Read(ref centred) == 1, "the plan to go on");

            await sequencer.PauseActiveRunsAsync(CancellationToken.None);
            await PausedAsync();
            await rig.WeatherAsync(safe: false);
            await rig.WeatherAsync(safe: true);
            await DomeRigForSafety.AWhileAsync();

            Assert.That(gear.Driver.Moves, Is.EqualTo((1, 1)), "the person's Resume alone moved the mount");
            Assert.That(await StateAsync(), Is.EqualTo(SequenceRunState.Paused));
        }

        private static ObservingConditionsDto Humidity(double? percent, EquipmentConnectionState state = EquipmentConnectionState.Connected) =>
            new("ws", "Station", state, 12, percent, 1, null, null, 2, 3, null, null, false, string.Empty);

        [Test]
        public async Task A_dome_the_person_disconnected_is_theirs_and_does_not_hold_their_Resume() {
            await StartAsync();
            await ItRainsAsync();
            await gear.Dome.DisconnectAsync(null, CancellationToken.None);
            await ItIsSafeAgainAsync();
            NothingMoved("Ara does not go on by itself without the dome it saw");

            await ResumeAsync();
            await CompletedAsync();
            Assert.That(gear.Driver.Moves, Is.EqualTo((1, 1)));
        }

        // Rule: Ara never opens the dome. Every way on, in one night.
        [Test]
        public async Task No_open_command_ever_reaches_the_dome() {
            await StartAsync();
            await ItRainsAsync();
            await ItIsSafeAgainAsync();
            await RefusedAsync();

            // The dome goes, comes back closed, and it is safe all the time.
            gear.Shutter.Goes();
            await gear.DomeReadsAsync(null);
            await rig.WeatherAsync(safe: true);
            await RefusedAsync();
            await gear.ConnectTheDomeAsync();
            await rig.WeatherAsync(safe: true);
            await RefusedAsync();

            // Emergency Stop, more rain, and safe again.
            rig.EmergencyStop();
            await rig.WeatherAsync(safe: true);
            await rig.WeatherAsync(safe: false);
            await DomeRigForSafety.AWhileAsync();
            await rig.WeatherAsync(safe: null);
            await rig.WeatherAsync(safe: true);
            await DomeRigForSafety.AWhileAsync();
            await sequencer.ResumeRunsAsync([id], CancellationToken.None); // what another reaction does
            await DomeRigForSafety.AWhileAsync();
            NothingMoved("the dome was closed all the time");

            // The person opens it, and the plan goes on by itself after a short shower.
            await gear.ByHandAsync(AscomShutter.Open, DomeShutter.Open);
            await rig.WeatherAsync(safe: false);
            await DomeRigForSafety.UntilAsync(() => gear.Shutter.Commands.Count == 2, "the dome to close again");
            await gear.ByHandAsync(AscomShutter.Open, DomeShutter.Open);
            await rig.WeatherAsync(safe: true);
            await CompletedAsync();

            Assert.That(gear.Shutter.Commands, Is.EqualTo(ClosedTwiceOnTheParkedMount), "no \"open\"");
        }

        [Test]
        public async Task The_release_by_another_reaction_leaves_the_plan_paused_behind_a_closed_dome() {
            await StartAsync();
            await ItRainsAsync();

            Assert.That(await sequencer.ResumeRunsAsync([id], CancellationToken.None), Is.Zero);
            Assert.That(await sequencer.ResumeRunsAsync([id], bySafety: true, CancellationToken.None), Is.Zero);
            Assert.That(await StateAsync(), Is.EqualTo(SequenceRunState.Paused));

            await gear.ByHandAsync(AscomShutter.Open, DomeShutter.Open);
            Assert.That(await sequencer.ResumeRunsAsync([id], CancellationToken.None), Is.Zero, "#2368: the sky is unsafe, and the mount parked");
            Assert.That(await sequencer.ResumeRunsAsync([id], bySafety: true, CancellationToken.None), Is.EqualTo(1), "it is still the weather reaction's");
        }

        // Darks behind the closed dome, a device fault, the person's own Pause: not the weather's.
        [Test]
        public async Task A_run_the_weather_did_not_pause_resumes_behind_the_closed_dome_as_before([Values] bool startedLater) {
            if (startedLater) {
                await StartAsync();
                await ItRainsAsync();
                await sequencer.AbortAsync(id, null, CancellationToken.None);
                await UntilAsync(s => s?.State == SequenceRunState.Stopped, "the stop");
                await sequencer.StartAsync(id, StartReq, null, CancellationToken.None);
                await UntilAsync(s => s is { State: SequenceRunState.Running, CurrentInstructionIndex: 0 }, "the darks");
                await sequencer.PauseAsync(id, null, CancellationToken.None);
                await PausedAsync();
            } else {
                await StartAsync();
                await sequencer.PauseAsync(id, null, CancellationToken.None);
                await PausedAsync();
                await rig.CloseForTheWeatherAsync();
            }
            await rig.WeatherAsync(safe: true);

            await ResumeAsync();
            await CompletedAsync();
            Assert.That(gear.Driver.Moves, Is.EqualTo((0, 0)), "Ara does not unpark for it");
        }

        [Test]
        public async Task Without_a_dome_the_persons_Resume_is_as_before() {
            rig.AutoResume = false;
            await StartAsync(withDome: false);
            await rig.WeatherAsync(safe: false);
            await DomeRigForSafety.UntilAsync(() => ((ITelescopeMediator)gear.Mount.Service).GetInfo().AtPark, "the mount to read parked");
            await PausedAsync();
            await rig.WeatherAsync(safe: true);

            await ResumeAsync();
            await CompletedAsync();
            Assert.That(gear.Driver.Moves, Is.EqualTo((0, 0)));
        }

        // Still unsafe under an open dome: the person's word counts, as before, and no roof closes on the plan's next move.
        [Test]
        public async Task A_Resume_in_the_rain_goes_on_and_ends_the_closing_that_still_waited() {
            await StartAsync();
            gear.Mount.Fake.AtParkScript = () => false;
            await rig.WeatherAsync(safe: false);
            await PausedAsync();

            await ResumeAsync();
            await rig.ToldAsync(SafetyReactionService.DomeStillOpenTitle);
            await CompletedAsync();
            gear.Mount.Fake.AtParkScript = () => gear.Driver.Parked;
            await DomeRigForSafety.AWhileAsync();

            Assert.That(gear.Shutter.Commands, Is.Empty);
            Assert.That(rig.Notices.Single(n => n.Title == SafetyReactionService.DomeStillOpenTitle).Message, Does.Contain("You resumed the plan"));
            Assert.That(gear.Driver.Moves, Is.EqualTo((0, 0)));
        }

        // The rain's park made the flip fail, so the plan stays on hold after the tap: the dome closes all the same.
        [Test]
        public async Task A_Resume_in_the_rain_that_leaves_the_plan_on_hold_does_not_leave_the_dome_open() {
            await StartAsync(withFrame: true);
            gear.Mount.Fake.AtParkScript = () => false;
            await rig.WeatherAsync(safe: false);
            var flip = new Mock<IMeridianFlipTrigger>();
            flip.Setup(f => f.FlipOwed).Returns(true);
            flip.Setup(f => f.Forecast(It.IsAny<DateTimeOffset>())).Returns(new MeridianFlipForecast(MeridianFlipStates.NoneTonight, null));
            var target = (DeepSkyObjectContainer)FrameInHand.Running!.Parent!;
            target.Target.InputCoordinates = new InputCoordinates(new Coordinates(Angle.ByDegree(10.7), Angle.ByDegree(41.3), Epoch.J2000));
            flip.Setup(f => f.Parent).Returns(target);
            target.Triggers.Add(flip.Object);
            ItemUtility.GetPauseGate(target)!.RequestPause(PauseKind.AwaitingUser);
            FrameInHand.Ends.SetResult();
            await UntilAsync(s => s?.State == SequenceRunState.PausedAwaitingUser, "the hold after the failed flip");

            await ResumeAsync();
            Assert.That(await StateAsync(), Is.EqualTo(SequenceRunState.PausedAwaitingUser), "it stays on hold");
            gear.Mount.Fake.AtParkScript = () => gear.Driver.Parked;
            await rig.ToldAsync(SafetyReactionService.DomeClosedTitle);

            Assert.That(gear.Shutter.Commands, Is.EqualTo(ClosedOnTheParkedMount));
            Assert.That(rig.Titles, Has.None.EqualTo(SafetyReactionService.DomeStillOpenTitle));
        }

        // Safe again, and an automatic resume still counts down: the tap goes first, and brings the mount back.
        [Test]
        public async Task A_Resume_before_the_automatic_one_unparks_the_mount_too() {
            await StartAsync();
            await ItRainsAsync();
            await gear.ByHandAsync(AscomShutter.Open, DomeShutter.Open);
            rig.Safety.ResumeDelayFromMinutes = _ => TimeSpan.FromHours(1);
            await rig.WeatherAsync(safe: true);

            await ResumeAsync();
            await CompletedAsync();
            Assert.That(gear.Driver.Moves, Is.EqualTo((1, 1)));
        }

        // Safe again before the mount reached its park: it gets there first, and then it leaves it for the plan.
        [Test]
        public async Task A_Resume_while_the_mount_still_goes_to_its_park_unparks_it_after_that() {
            await StartAsync();
            gear.Driver.ParkTakesMs = 2000;
            rig.Safety.ResumeDelayFromMinutes = _ => TimeSpan.FromHours(1);
            await rig.WeatherAsync(safe: false);
            await PausedAsync();
            await rig.WeatherAsync(safe: true);
            await DomeRigForSafety.UntilAsync(() => ((ITelescopeMediator)gear.Mount.Service).GetInfo().Slewing, "the mount to move");

            await ResumeAsync();
            await CompletedAsync();
            Assert.That(gear.Driver.Moves, Is.EqualTo((1, 1)));
            Assert.That(gear.Driver.Parked, Is.False, "the plan does not go on with a mount in its park");
        }

        [Test]
        public async Task A_mount_that_does_not_unpark_leaves_the_plan_paused_with_the_reason_and_Resume_works_again() {
            await StartAsync();
            await ItRainsAsync();
            await ItIsSafeAgainAsync();
            await gear.ByHandAsync(AscomShutter.Open, DomeShutter.Open);
            gear.Mount.Fake.OnCommand = () => throw new InvalidOperationException("the brake is on");

            await ResumeAsync();
            await UntilAsync(s => s?.State == SequenceRunState.PausedAwaitingUser, "the run to wait again");
            lock (told) {
                Assert.That(told[^1].Severity, Is.EqualTo(NotificationSeverity.Critical));
                Assert.That(told[^1].Message, Does.Contain("The mount is still parked").And.Contain("press Resume"));
            }

            gear.Driver.Attach(gear.Mount.Fake);
            await ResumeAsync();
            await CompletedAsync();
            Assert.That(gear.Driver.Moves, Is.EqualTo((1, 1)));
        }

        [Test]
        public async Task A_dome_somebody_closes_while_the_mount_unparks_for_the_person_sends_it_back_to_its_park() {
            await StartAsync();
            await ItRainsAsync();
            await ItIsSafeAgainAsync();
            await gear.ByHandAsync(AscomShutter.Open, DomeShutter.Open);
            gear.Driver.OnUnpark = () => {
                gear.Shutter.ByHand(AscomShutter.Closing);
                SpinWait.SpinUntil(() => gear.Reads == DomeShutter.Closing, TimeSpan.FromSeconds(5));
            };

            await ResumeAsync();
            await UntilAsync(s => s?.State == SequenceRunState.PausedAwaitingUser, "the run to wait again");

            Assert.That(gear.Driver.Parked, Is.True);
            Assert.That(gear.Driver.Moves, Is.EqualTo((1, 0)), "no tracking");
            await RefusedAsync();
        }

        [Test]
        public async Task Rain_while_the_mount_unparks_for_the_person_pauses_the_plan_for_the_weather_again() {
            await StartAsync();
            await ItRainsAsync();
            await ItIsSafeAgainAsync();
            await gear.ByHandAsync(AscomShutter.Open, DomeShutter.Open);
            gear.Driver.StaysParked = true; // the unpark is still waited for
            await ResumeAsync();
            await DomeRigForSafety.UntilAsync(() => gear.Driver.Moves.Unparks == 1, "the unpark");

            await rig.WeatherAsync(safe: false);
            await DomeRigForSafety.UntilAsync(() => gear.Shutter.Commands.Count == 2, "the dome to close again");
            await PausedAsync();

            Assert.That(gear.Shutter.Commands, Is.EqualTo(ClosedTwiceOnTheParkedMount));
            await gear.DomeReadsAsync(DomeShutter.Closed);
            await RefusedAsync();
        }

        [Test]
        public async Task A_stop_while_the_mount_unparks_ends_the_run() {
            await StartAsync();
            await ItRainsAsync();
            await ItIsSafeAgainAsync();
            await gear.ByHandAsync(AscomShutter.Open, DomeShutter.Open);
            gear.Driver.StaysParked = true;
            await ResumeAsync();
            await DomeRigForSafety.UntilAsync(() => gear.Driver.Moves.Unparks == 1, "the unpark");

            await sequencer.AbortAsync(id, null, CancellationToken.None);
            await UntilAsync(s => s?.State == SequenceRunState.Stopped, "the stop");
            gear.Driver.IsUnparked(); // too late: nobody waits for it any more
            await DomeRigForSafety.AWhileAsync();

            Assert.That(gear.Driver.Moves, Is.EqualTo((1, 0)), "no tracking for a run that ended");
            lock (told) {
                Assert.That(told, Is.Empty, "a stop is no fault");
            }
        }

        // #2067 — as POST /telescope/abort does it.
        private Task PressStopMountAsync() => MountStopHandler.ExecuteAsync(() => gear.Mount.Service.AbortSlewAsync(CancellationToken.None),
            () => sequencer.HoldRunsAfterMountStopAsync(CancellationToken.None), gear.Mount.Service.HoldPlanMovesWhileRunsAreTold);

        // #2067 — safe again, and Ara brings the plan back by itself. The person stopped the mount before that, while it unparks, or
        // while it re-centers: Ara moves it no more, does not park it, and the plan waits for their Resume.
        [Test]
        public async Task After_Stop_Mount_the_automatic_resume_moves_nothing_and_the_plan_waits_for_Resume(
                [Values("before", "just before the unpark, direction pad", "unpark", "unpark, and the dome closes", "recenter",
                    "recenter, direction pad")] string moment, // a stop on the direction pad is counted, and pauses no plan
                [Values(300, 1000)] int abortTakesMs) {
            await StartAsync(withDome: false, aimed: true);
            gear.Mount.Fake.OnAbort = () => Thread.Sleep(abortTakesMs);
            var centring = new Mock<ICenteringService>();
            centring.Setup(c => c.CenterOnTarget(It.IsAny<Coordinates>(), It.IsAny<CenterOptions>(), It.IsAny<IProgress<PlateSolveProgress>?>(),
                It.IsAny<IProgress<ApplicationStatus>?>(), It.IsAny<CancellationToken>())).Returns(async () => {
                    if (moment == "recenter") {
                        await PressStopMountAsync();
                    } else if (moment == "recenter, direction pad") {
                        gear.Mount.Service.FenceMotion(MountStopReasons.PadStop);
                    }
                    return new PlateSolveResult { Success = true };
                });
            var stopAtTheNextLook = false;
            var domeClosed = false;
            await gear.ByHandAsync(AscomShutter.Closed, DomeShutter.Closed);
            rig.Restart(sequencer: () => {
                if (stopAtTheNextLook) {
                    stopAtTheNextLook = false;
                    gear.Mount.Service.FenceMotion(MountStopReasons.PadStop);
                }
                return sequencer;
            }, dome: () => domeClosed ? gear.Dome : null, telescope: gear.Mount.Service, centering: () => centring.Object);
            await rig.WeatherAsync(safe: false);
            await DomeRigForSafety.UntilAsync(() => ((ITelescopeMediator)gear.Mount.Service).GetInfo().AtPark, "the mount to read parked");
            await PausedAsync();
            if (moment == "before") {
                await PressStopMountAsync();
            } else if (moment.StartsWith("unpark", StringComparison.Ordinal)) {
                gear.Driver.OnUnpark = () => {
                    _ = PressStopMountAsync();
                    domeClosed = moment != "unpark";
                };
            }
            stopAtTheNextLook = moment.StartsWith("just before", StringComparison.Ordinal);

            await rig.WeatherAsync(safe: true);
            await rig.ToldAsync("Safe again — the plan stays paused");
            await DomeRigForSafety.AWhileAsync();

            Assert.That(await StateAsync(), Is.EqualTo(SequenceRunState.Paused));
            Assert.That(gear.Driver.Moves, Is.EqualTo(moment[..3] switch { "bef" or "jus" => (0, 0), "unp" => (1, 0), _ => (1, 1) }));
            Assert.That(gear.Mount.Fake.Parks, Is.EqualTo(1), "only the weather's own park");
            Assert.That(rig.Titles, Has.None.EqualTo("Safe again — sequence resumed"));
        }

        // #2067 — no clock, whose end would park the mount: the person is there.
        [Test]
        public async Task Stop_Mount_while_the_mount_unparks_for_the_persons_Resume_leaves_it_and_the_plan_waits(
                [Values] bool onTheDirectionPad, [Values(300, 1000)] int abortTakesMs) {
            await StartAsync();
            gear.Mount.Fake.OnAbort = () => Thread.Sleep(abortTakesMs);
            await ItRainsAsync();
            await ItIsSafeAgainAsync();
            await gear.ByHandAsync(AscomShutter.Open, DomeShutter.Open);
            gear.Driver.StaysParked = true;
            await ResumeAsync();
            await DomeRigForSafety.UntilAsync(() => gear.Driver.Moves.Unparks == 1, "the unpark");

            if (onTheDirectionPad) {
                gear.Mount.Service.FenceMotion(MountStopReasons.PadStop); // counted, and pauses no plan
            } else {
                await PressStopMountAsync();
            }
            await UntilAsync(s => s?.State is SequenceRunState.Paused or SequenceRunState.PausedAwaitingUser, "the run to wait");
            await DomeRigForSafety.AWhileAsync();

            Assert.That(sequencer.WaitsAfterMountStop(id), Is.True);
            Assert.That(gear.Driver.Moves, Is.EqualTo((1, 0)));
            Assert.That(gear.Mount.Fake.Parks, Is.EqualTo(1), "only the weather's own park");
        }

        /// <summary>#2406 — Ara stopped the tracking before the meridian while the plan waited for the person. Their Resume turns it on
        /// again, and it rains before the mount is seen to track. The flip is always due, and says when it was asked.</summary>
        private async Task<Mock<IMeridianFlipTrigger>> ItRainsDuringTheResumeAfterAMeridianStopAsync(bool closes) {
            await StartAsync(withFrame: true, withLight: true, aimed: true);
            var flip = new Mock<IMeridianFlipTrigger>();
            flip.Setup(f => f.Forecast(It.IsAny<DateTimeOffset>())).Returns(new MeridianFlipForecast(MeridianFlipStates.NoneTonight, null));
            flip.Setup(f => f.FlipDueBefore(It.IsAny<ISequenceItem?>())).Returns(true);
            var target = (DeepSkyObjectContainer)FrameInHand.Running!.Parent!;
            flip.Setup(f => f.Parent).Returns(target);
            target.Triggers.Add(flip.Object);
            await sequencer.PauseAsync(id, null, CancellationToken.None);
            FrameInHand.Ends.SetResult();
            await PausedAsync();
            Assert.That(await sequencer.StopTrackingWhileAPersonIsAwaitedAsync(() => ((ITelescopeMediator)gear.Mount.Service).SetTrackingEnabled(false), CancellationToken.None), Is.True);
            gear.Mount.Fake.OnTrackingWrite = _ => gear.Mount.Fake.TrackingOn = false; // it does not track yet
            await ResumeAsync();
            await UntilAsync(s => s?.State == SequenceRunState.Running, "the Resume");
            if (closes) {
                await ItRainsAsync();
                return flip;
            }
            gear.Mount.Fake.AtParkScript = () => false;
            await rig.WeatherAsync(safe: false);
            await PausedAsync();
            return flip;
        }

        private async Task ResumeLeavesTheParkAsync(Mock<IMeridianFlipTrigger> flip) {
            var centredAtTheFlip = -1;
            flip.Setup(f => f.Run(It.IsAny<ISequenceContainer>(), It.IsAny<IProgress<ApplicationStatus>>(), It.IsAny<CancellationToken>()))
                .Callback(() => centredAtTheFlip = Volatile.Read(ref centred)).Returns(Task.CompletedTask);
            gear.Driver.Attach(gear.Mount.Fake);

            await ResumeAsync();
            await CompletedAsync();

            Assert.That(gear.Driver.Moves, Is.EqualTo((1, 1)), "unparked and tracking again, once");
            Assert.That(centred, Is.EqualTo(1), "and back on the target before the next frame");
            Assert.That(centredAtTheFlip, Is.EqualTo(1), "the flip is asked there, before any other step");
        }

        // The way on is out of the park, not another try to turn tracking on.
        [Test]
        public async Task Rain_during_the_Resume_after_a_stop_before_the_meridian_leaves_a_plan_that_the_next_Resume_takes_out_of_the_park() {
            var flip = await ItRainsDuringTheResumeAfterAMeridianStopAsync(closes: true);
            await ItIsSafeAgainAsync();
            await gear.ByHandAsync(AscomShutter.Open, DomeShutter.Open);

            await ResumeLeavesTheParkAsync(flip);
        }

        // The person presses Resume in the rain, before the mount reads parked: that try finds no tracking. It is still the weather's
        // park that the mount is in when it is safe again.
        [Test]
        public async Task A_Resume_in_the_rain_that_found_no_tracking_does_not_lose_the_way_out_of_the_park() {
            var flip = await ItRainsDuringTheResumeAfterAMeridianStopAsync(closes: false);
            sequencer.TrackingConfirmTimeout = TimeSpan.FromMilliseconds(100);
            await ResumeAsync();
            await UntilAsync(s => s?.State == SequenceRunState.PausedAwaitingUser, "the hold");
            gear.Mount.Fake.AtParkScript = () => gear.Driver.Parked;
            await DomeRigForSafety.UntilAsync(() => ((ITelescopeMediator)gear.Mount.Service).GetInfo().AtPark, "the mount to read parked");
            await rig.WeatherAsync(safe: true);

            await ResumeLeavesTheParkAsync(flip);
        }

        // A long frame outlasts the shower: the mount leaves its park only when the frame has ended.
        [Test]
        public async Task A_Resume_while_the_last_frame_still_runs_waits_for_its_end_before_the_mount_moves() {
            await StartAsync(withFrame: true);
            await rig.CloseForTheWeatherAsync();
            await ItIsSafeAgainAsync();
            await gear.ByHandAsync(AscomShutter.Open, DomeShutter.Open);

            await ResumeAsync();
            await DomeRigForSafety.AWhileAsync();
            NothingMoved("the frame still runs");

            FrameInHand.Ends.SetResult();
            await CompletedAsync();
            Assert.That(gear.Driver.Moves, Is.EqualTo((1, 1)));
        }

        [Test]
        public async Task Rain_or_a_closed_dome_before_the_last_frame_ends_keeps_the_mount_in_its_park([Values] bool rain) {
            await StartAsync(withFrame: true);
            await rig.CloseForTheWeatherAsync();
            await ItIsSafeAgainAsync();
            await gear.ByHandAsync(AscomShutter.Open, DomeShutter.Open);
            await ResumeAsync();

            if (rain) {
                await rig.WeatherAsync(safe: false);
                await DomeRigForSafety.UntilAsync(() => gear.Shutter.Commands.Count == 2, "the dome to close again");
            } else {
                await gear.ByHandAsync(AscomShutter.Closed, DomeShutter.Closed);
            }
            FrameInHand.Ends.SetResult();
            await UntilAsync(s => s?.State is SequenceRunState.Paused or SequenceRunState.PausedAwaitingUser, "the pause");
            await DomeRigForSafety.AWhileAsync();

            NothingMoved("the dome is closed");
            Assert.That(await StateAsync(), Is.EqualTo(rain ? SequenceRunState.Paused : SequenceRunState.PausedAwaitingUser));
            await gear.DomeReadsAsync(DomeShutter.Closed);
            await RefusedAsync();
        }

        // The dome closes on this answer: a mount at its park position that still moves is not parked, and no answer is no.
        [Test]
        public async Task ReadParkedNow_is_true_only_for_a_mount_at_rest_in_its_park() {
            await StartAsync();
            bool? parked = false;
            var slewing = false;
            gear.Mount.Fake.AtParkScript = () => parked ?? throw new InvalidOperationException("no answer");
            gear.Mount.Fake.SlewingScript = () => slewing;
            using var none = new TelescopeService();
            Task<bool?> ReadsAsync() => gear.Mount.Service.ReadParkedNowAsync(CancellationToken.None);

            Assert.That(await ReadsAsync(), Is.False);
            parked = true;
            Assert.That(await ReadsAsync(), Is.True, "read now, not from the last refresh");
            slewing = true;
            Assert.That(await ReadsAsync(), Is.False, "at the position, still moving");
            slewing = false;
            parked = null;
            Assert.That(await ReadsAsync(), Is.Null, "the mount does not answer");
            Assert.That(await none.ReadParkedNowAsync(CancellationToken.None), Is.Null, "no mount");
        }
    }
}
