#region "copyright"

/*
    Copyright (c) 2026 Open Astro and the OpenAstro Ara contributors

    This file is part of OpenAstro Ara (forked from N.I.N.A.).

    This Source Code Form is subject to the terms of the Mozilla Public
    License, v. 2.0. If a copy of the MPL was not distributed with this
    file, You can obtain one at http://mozilla.org/MPL/2.0/.
*/

#endregion "copyright"

using Microsoft.AspNetCore.Http;
using Microsoft.AspNetCore.Http.HttpResults;
using Moq;
using NUnit.Framework;
using OpenAstroAra.Core.Model;
using OpenAstroAra.Equipment.Equipment.MyTelescope;
using OpenAstroAra.Equipment.Interfaces.Mediator;
using OpenAstroAra.Sequencer.Connections;
using OpenAstroAra.Server.Contracts;
using OpenAstroAra.Server.Contracts.Refusals;
using OpenAstroAra.Server.Contracts.WsEvents;
using OpenAstroAra.Server.Endpoints;
using OpenAstroAra.Server.Services;
using System;
using System.Collections.Generic;
using System.Linq;
using System.Text.Json;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Test {

    /// <summary>
    /// #1901 — <see cref="EndNightService"/> over fake devices and a fake poweroff starter: the order of the
    /// device calls, when the host poweroff is asked for, cancel at a step boundary, no cancel once the
    /// poweroff started, the refusal of a second start, and a step that fails while the next safe step runs.
    /// </summary>
    [TestFixture]
    public class EndNightServiceTest {

        /// <summary>Records the poweroff request in the shared call log; <see cref="Gate"/> holds it open.</summary>
        private sealed class FakePoweroffStarter(List<string> calls) : IHostPoweroffStarter {
            public bool IsInstalled { get; set; } = true;
            public TaskCompletionSource<bool>? Gate { get; set; }
            public HostPoweroffResult Result { get; set; } = new(true, string.Empty);
            public Action? OnStart { get; set; }
            public Task<HostPoweroffResult> StartAsync(CancellationToken ct) {
                lock (calls) calls.Add("poweroff");
                OnStart?.Invoke();
                return Gate is null ? Task.FromResult(Result) : Gate.Task.ContinueWith(_ => Result, TaskScheduler.Default);
            }
        }

        /// <summary>Records the restart request in the shared call log.</summary>
        private sealed class FakeRestartStarter(List<string> calls) : IHostRestartStarter {
            public bool IsInstalled { get; set; } = true;
            public HostPoweroffResult Result { get; set; } = new(true, string.Empty);
            public Action? OnStart { get; set; }
            public Task<HostPoweroffResult> StartAsync(CancellationToken ct) {
                lock (calls) calls.Add("restart");
                OnStart?.Invoke();
                return Task.FromResult(Result);
            }
        }

        private static readonly string[] DocumentedOrder = [
            "abort-run", "stop-guiding", "find-home", "park",
            "disconnect-filter-wheel", "disconnect-focuser", "disconnect-rotator", "disconnect-flat-panel",
            "cooler-off", "disconnect-camera", "notify", "poweroff",
        ];

        private List<string> calls = null!;
        private Mock<IProfileStore> profiles = null!;
        private Mock<ISequencerService> sequencer = null!;
        private Mock<IGuiderRole> guider = null!;
        private Mock<ITelescopeMediator> telescope = null!;
        private Mock<ICameraService> camera = null!;
        private Mock<IFilterWheelService> filterWheel = null!;
        private Mock<IFocuserService> focuser = null!;
        private Mock<IRotatorService> rotator = null!;
        private Mock<IFlatDeviceService> flatDevice = null!;
        private Mock<INotificationService> notifications = null!;
        private Mock<IWsBroadcaster> ws = null!;
        private FakePoweroffStarter poweroff = null!;
        private FakeRestartStarter restart = null!;
        // What the mount itself answers: see ITelescopeService.TrackingOffTicks and TrackingConfirmedTicks.
        private Func<int> offTicks = null!;
        private Func<int> onTicks = null!;
        private long emergencyStops;
        private HostGoingDown goingDown = null!;
        // An update or a drive helper at work on the host.
        private Func<bool> hostBusy = null!;
        private List<NotificationDto> posted = null!;
        private List<JsonElement> progress = null!;
        private List<EndNightService> created = null!;

        private static OperationAcceptedDto Accepted(string op) => new(Guid.NewGuid(), op, DateTimeOffset.UtcNow, null);

        private void Log(string call) { lock (calls) calls.Add(call); }

        private List<string> Calls() { lock (calls) return calls.ToList(); }

        private static TelescopeInfo Mount(bool canPark = true, bool atPark = false, bool canFindHome = true) => new() {
            Connected = true, CanPark = canPark, AtPark = atPark, CanFindHome = canFindHome, TrackingEnabled = true,
        };

        [SetUp]
        public void SetUp() {
            calls = new List<string>();
            created = new List<EndNightService>();
            profiles = new Mock<IProfileStore>();
            profiles.Setup(p => p.GetImagingDefaults()).Returns(new ImagingDefaultsDto(
                ExposureSeconds: 60, Gain: 100, Offset: 10, Bin: 1, FrameKind: "light",
                CoolerTargetC: -10, CoolerRampCPerMin: 5, WarmupAtSessionEnd: false));

            sequencer = new Mock<ISequencerService>();
            sequencer.Setup(s => s.AbortActiveRunsAsync(It.IsAny<CancellationToken>()))
                .Callback(() => Log("abort-run")).ReturnsAsync(1);
            sequencer.Setup(s => s.UnfinishedRunIdsAsync(It.IsAny<CancellationToken>()))
                .ReturnsAsync(Array.Empty<Guid>());

            guider = new Mock<IGuiderRole>();
            guider.Setup(g => g.GetReading()).Returns(new GuiderReading(true));
            guider.Setup(g => g.StopGuidingAsync(It.IsAny<CancellationToken>()))
                .Callback(() => Log("stop-guiding")).ReturnsAsync(true);

            telescope = new Mock<ITelescopeMediator>();
            telescope.Setup(t => t.GetInfo()).Returns(() => {
                var mount = Mount();
                mount.TrackingEnabled = !Calls().Contains("tracking-off");
                return mount;
            });
            telescope.Setup(t => t.FindHome(It.IsAny<IProgress<ApplicationStatus>>(), It.IsAny<MoveAsker>(), It.IsAny<CancellationToken>()))
                .Callback(() => Log("find-home")).ReturnsAsync(true);
            telescope.Setup(t => t.ParkTelescope(It.IsAny<IProgress<ApplicationStatus>>(), It.IsAny<MoveAsker>(), It.IsAny<CancellationToken>()))
                .Callback(() => Log("park")).ReturnsAsync(true);
            telescope.Setup(t => t.SetTrackingEnabled(false))
                .Callback(() => Log("tracking-off")).Returns(true);

            camera = new Mock<ICameraService>();
            camera.Setup(c => c.GetAsync(It.IsAny<CancellationToken>()))
                .ReturnsAsync(new CameraDto("cam-1", "Test Cam", EquipmentConnectionState.Connected, null,
                    new CameraStateDto("idle", -10, 80, true, null)));
            camera.Setup(c => c.SetCoolerAsync(It.IsAny<bool>(), It.IsAny<double?>(), It.IsAny<CancellationToken>()))
                .Callback<bool, double?, CancellationToken>((on, _, _) => { if (!on) Log("cooler-off"); })
                .Returns(Task.CompletedTask);
            camera.Setup(c => c.DisconnectAsync(It.IsAny<string?>(), It.IsAny<CancellationToken>()))
                .Callback(() => Log("disconnect-camera")).ReturnsAsync(Accepted("camera.disconnect"));

            filterWheel = new Mock<IFilterWheelService>();
            filterWheel.Setup(f => f.DisconnectAsync(It.IsAny<string?>(), It.IsAny<CancellationToken>()))
                .Callback(() => Log("disconnect-filter-wheel")).ReturnsAsync(Accepted("filterwheel.disconnect"));
            focuser = new Mock<IFocuserService>();
            focuser.Setup(f => f.DisconnectAsync(It.IsAny<string?>(), It.IsAny<CancellationToken>()))
                .Callback(() => Log("disconnect-focuser")).ReturnsAsync(Accepted("focuser.disconnect"));
            rotator = new Mock<IRotatorService>();
            rotator.Setup(f => f.DisconnectAsync(It.IsAny<string?>(), It.IsAny<CancellationToken>()))
                .Callback(() => Log("disconnect-rotator")).ReturnsAsync(Accepted("rotator.disconnect"));
            flatDevice = new Mock<IFlatDeviceService>();
            flatDevice.Setup(f => f.DisconnectAsync(It.IsAny<string?>(), It.IsAny<CancellationToken>()))
                .Callback(() => Log("disconnect-flat-panel")).ReturnsAsync(Accepted("flatpanel.disconnect"));

            posted = new List<NotificationDto>();
            notifications = new Mock<INotificationService>();
            notifications.Setup(n => n.CreateAsync(It.IsAny<NotificationDto>(), It.IsAny<CancellationToken>()))
                .Callback<NotificationDto, CancellationToken>((n, _) => { lock (posted) posted.Add(n); Log("notify"); })
                .Returns(Task.CompletedTask);

            progress = new List<JsonElement>();
            ws = new Mock<IWsBroadcaster>();
            ws.Setup(w => w.PublishAsync(It.IsAny<WsEvent>(), It.IsAny<JsonElement>(), It.IsAny<CancellationToken>()))
                .Callback<WsEvent, JsonElement, CancellationToken>((e, p, _) => {
                    Assert.That(e.Token, Is.EqualTo("end_night.progress"));
                    lock (progress) progress.Add(p.Clone());
                }).Returns(Task.CompletedTask);

            poweroff = new FakePoweroffStarter(calls);
            restart = new FakeRestartStarter(calls);
            offTicks = () => Calls().Contains("tracking-off") ? 1 : 0;
            onTicks = () => 0;
            emergencyStops = 0;
            hostBusy = () => false;
            goingDown = new HostGoingDown();
            var service = telescope.As<ITelescopeService>();
            service.Setup(t => t.TrackingOffTicks).Returns(() => offTicks());
            service.Setup(t => t.TrackingConfirmedTicks).Returns(() => onTicks());
            service.Setup(t => t.AbortSlewAsync(MountStopReasons.Shutdown, It.IsAny<CancellationToken>()))
                .Callback(() => Log("abort-slew")).Returns(Task.CompletedTask);
        }

        [TearDown]
        public void TearDown() {
            foreach (var sut in created) sut.Dispose();
            goingDown.Dispose();
        }

        private EndNightService CreateSUT(double warmTimeScale = 6000, RigOccupancy? occupancy = null, UnattendedShutdownService? unattended = null) {
            // #2143 — composed like Program.cs: End Night's ladder leaves End Night alone.
            var ladder = new ShutdownLadder(profiles.Object, guider.Object, telescope.Object, camera.Object,
                filterWheel.Object, focuser.Object, rotator.Object, flatDevice.Object, occupancy: occupancy, routine: RigOccupancy.EndNight) {
                WarmTimeScale = warmTimeScale, // 6000: 1 "minute" = 10 ms
                WarmHardCap = TimeSpan.FromSeconds(5),
                ParkTimeout = TimeSpan.FromSeconds(2),
                FindHomeTimeout = TimeSpan.FromSeconds(2),
                TrackingOffTimeout = TimeSpan.FromMilliseconds(400),
                TrackingOffPoll = TimeSpan.FromMilliseconds(5),
            };
            var sut = new EndNightService(ladder, poweroff, () => sequencer.Object, notifications.Object, ws.Object,
                restart: restart, emergencyStops: () => Interlocked.Read(ref emergencyStops), hostBusy: () => hostBusy(), goingDown: goingDown, unattended: unattended) {
                AbortWait = TimeSpan.FromSeconds(2),
                AbortPoll = TimeSpan.FromMilliseconds(10),
            };
            created.Add(sut);
            return sut;
        }

        private static async Task FinishedAsync(EndNightService sut) {
            await sut.Worker!.WaitAsync(TimeSpan.FromSeconds(10));
        }

        private static async Task WaitUntilAsync(Func<bool> condition, string reason) {
            for (var i = 0; i < 250; i++) { // up to ~5s
                if (condition()) return;
                await Task.Delay(20);
            }
            Assert.That(condition(), Is.True, reason);
        }

        private static string StepState(EndNightStatusDto status, string id) => status.Steps.Single(s => s.Id == id).State;

        [Test]
        public async Task The_steps_run_in_the_documented_order_and_the_host_poweroff_is_last() {
            var sut = CreateSUT();
            sut.Start(shutDownHost: true);
            await FinishedAsync(sut);

            Assert.That(Calls(), Is.EqualTo(DocumentedOrder));
            var status = sut.GetStatus();
            Assert.That(status.State, Is.EqualTo(EndNightStates.Complete));
            Assert.That(status.Steps.Select(s => s.State), Is.All.EqualTo(EndNightStepStates.Done));
            Assert.That(status.Steps.Select(s => s.Id), Is.EqualTo(EndNightStepIds.All));
        }

        // #2409 — any other command starts the countdown of a run that still waits again. End Night puts the rig to bed itself.
        [Test]
        public async Task End_Night_ends_the_countdown_of_the_unattended_shutdown_for_good() {
            var (sequence, run) = (Guid.NewGuid(), Guid.NewGuid());
            sequencer.Setup(s => s.WaitsBecauseOfFailure(sequence, run)).Returns(true); // the abort did not reach the run yet
            using var unattended = new UnattendedShutdownService(sequencerResolver: () => sequencer.Object);
            unattended.NotifyRunPausedAwaitingUser(sequence, run);
            Assert.That(unattended.IsCountingDown, Is.True, "precondition");
            var sut = CreateSUT(unattended: unattended);

            sut.Start(shutDownHost: false);

            Assert.That(unattended.IsCountingDown, Is.False);
            await FinishedAsync(sut);
        }

        [Test]
        public async Task The_run_is_aborted_and_over_before_guiding_stops() {
            var polls = 0;
            var running = new List<Guid> { Guid.NewGuid() };
            sequencer.Setup(s => s.UnfinishedRunIdsAsync(It.IsAny<CancellationToken>()))
                .ReturnsAsync(() => {
                    Log("poll-run");
                    return ++polls < 3 ? running : new List<Guid>();
                });
            var sut = CreateSUT();
            sut.Start(shutDownHost: false);
            await FinishedAsync(sut);

            var order = Calls();
            Assert.That(order.IndexOf("abort-run"), Is.EqualTo(0));
            Assert.That(order.Count(c => c == "poll-run"), Is.EqualTo(3), "waits until the run, and so its Session, is over");
            Assert.That(order.IndexOf("stop-guiding"), Is.GreaterThan(order.LastIndexOf("poll-run")));
        }

        [Test]
        public async Task The_run_that_does_not_finish_aborting_is_reported_as_a_failed_step() {
            sequencer.Setup(s => s.UnfinishedRunIdsAsync(It.IsAny<CancellationToken>()))
                .ReturnsAsync(new List<Guid> { Guid.NewGuid() });
            var sut = CreateSUT();
            sut.AbortWait = TimeSpan.FromMilliseconds(50);
            sut.Start(shutDownHost: false);
            await FinishedAsync(sut);

            Assert.That(StepState(sut.GetStatus(), EndNightStepIds.AbortRun), Is.EqualTo(EndNightStepStates.Failed));
            Assert.That(Calls(), Does.Contain("stop-guiding"), "End Night goes on with the next safe step");
            Assert.That(posted.Single().Severity, Is.EqualTo(NotificationSeverity.Warning));
        }

        [Test]
        public async Task A_mount_that_cannot_find_home_is_parked_without_the_find_home_call() {
            telescope.Setup(t => t.GetInfo()).Returns(Mount(canFindHome: false));
            var sut = CreateSUT();
            sut.Start(shutDownHost: true);
            await FinishedAsync(sut);

            Assert.That(Calls(), Does.Not.Contain("find-home"));
            Assert.That(Calls(), Does.Contain("park"));
            Assert.That(StepState(sut.GetStatus(), EndNightStepIds.FindHome), Is.EqualTo(EndNightStepStates.Skipped));
            Assert.That(Calls(), Does.Contain("poweroff"));
        }

        [Test]
        public async Task A_mount_that_cannot_park_has_its_tracking_stopped_and_the_host_still_powers_off() {
            telescope.Setup(t => t.GetInfo()).Returns(Mount(canPark: false, canFindHome: false));
            var sut = CreateSUT();
            sut.Start(shutDownHost: true);
            await FinishedAsync(sut);

            Assert.That(Calls(), Does.Contain("tracking-off"));
            Assert.That(Calls(), Does.Not.Contain("park"));
            Assert.That(Calls().Last(), Is.EqualTo("poweroff"));
        }

        [Test]
        public async Task The_host_stays_on_when_the_mount_ended_neither_parked_nor_tracking_off() {
            telescope.Setup(t => t.ParkTelescope(It.IsAny<IProgress<ApplicationStatus>>(), It.IsAny<MoveAsker>(), It.IsAny<CancellationToken>()))
                .ReturnsAsync(false);
            telescope.Setup(t => t.SetTrackingEnabled(false)).Returns(false);
            var sut = CreateSUT();
            sut.Start(shutDownHost: true);
            await FinishedAsync(sut);

            Assert.That(Calls(), Does.Not.Contain("poweroff"));
            var step = sut.GetStatus().Steps.Single(s => s.Id == EndNightStepIds.HostPoweroff);
            Assert.That(step.State, Is.EqualTo(EndNightStepStates.Skipped));
            Assert.That(step.Detail, Does.Contain("mount did not end parked"));
        }

        [Test]
        public async Task The_host_stays_on_when_the_user_did_not_choose_the_shutdown() {
            var sut = CreateSUT();
            sut.Start(shutDownHost: false);
            await FinishedAsync(sut);

            Assert.That(Calls(), Does.Not.Contain("poweroff"));
            Assert.That(Calls(), Does.Contain("park"));
            Assert.That(StepState(sut.GetStatus(), EndNightStepIds.HostPoweroff), Is.EqualTo(EndNightStepStates.Skipped));
            Assert.That(sut.GetStatus().State, Is.EqualTo(EndNightStates.Complete));
        }

        // #2143 — End Night is a Rig Occupancy routine, and its ladder stops every routine first: never End Night itself.
        [Test]
        public async Task End_Night_in_the_register_is_not_stopped_by_its_own_ladder() {
            EndNightService? sut = null;
            var occupancy = new RigOccupancy().RegisterEndNight(() => sut);
            sut = CreateSUT(occupancy: occupancy);

            sut.Start(shutDownHost: true);
            await FinishedAsync(sut);

            Assert.That(Calls(), Is.EqualTo(DocumentedOrder));
            Assert.That(sut.GetStatus().State, Is.EqualTo(EndNightStates.Complete));
        }

        // #2143 — Emergency Stop ends End Night at its next step: the park it had started does not lead to more moves.
        [Test]
        public async Task Emergency_Stop_ends_End_Night_at_its_next_step() {
            var parking = new TaskCompletionSource<bool>(TaskCreationOptions.RunContinuationsAsynchronously);
            telescope.Setup(t => t.ParkTelescope(It.IsAny<IProgress<ApplicationStatus>>(), It.IsAny<MoveAsker>(), It.IsAny<CancellationToken>()))
                .Returns(async () => { Log("park"); await parking.Task; return true; });
            EndNightService? sut = null;
            var occupancy = new RigOccupancy().RegisterEndNight(() => sut);
            sut = CreateSUT(occupancy: occupancy);
            sut.Start(shutDownHost: true);
            await WaitUntilAsync(() => Calls().Contains("park"), "the park step is in flight");
            Assert.That(occupancy.Holder(RigHolding.Mount), Is.EqualTo(RigOccupancy.EndNight), "End Night holds the mount");

            var stop = new EmergencyStopService(occupancy: occupancy).ExecuteAsync();
            await WaitUntilAsync(() => sut.GetStatus().CancelRequested, "Emergency Stop cancelled End Night");
            parking.SetResult(true);
            var result = await stop.WaitAsync(TimeSpan.FromSeconds(10));
            await FinishedAsync(sut);

            Assert.Multiple(() => {
                Assert.That(result.FailedRungs, Is.Empty);
                Assert.That(sut.GetStatus().State, Is.EqualTo(EndNightStates.Cancelled));
                Assert.That(Calls(), Does.Not.Contain("poweroff"));
            });
        }

        [Test]
        public async Task A_cancel_during_a_step_stops_at_the_next_boundary_and_leaves_the_rig_as_it_is() {
            var parking = new TaskCompletionSource<bool>(TaskCreationOptions.RunContinuationsAsynchronously);
            telescope.Setup(t => t.ParkTelescope(It.IsAny<IProgress<ApplicationStatus>>(), It.IsAny<MoveAsker>(), It.IsAny<CancellationToken>()))
                .Returns(async () => { Log("park"); await parking.Task; return true; });
            var sut = CreateSUT();
            sut.Start(shutDownHost: true);
            await WaitUntilAsync(() => Calls().Contains("park"), "the park step is in flight");

            var cancelled = sut.Cancel();
            Assert.That(cancelled.CancelRequested, Is.True);
            parking.SetResult(true);
            await FinishedAsync(sut);

            Assert.That(Calls(), Does.Not.Contain("disconnect-filter-wheel"));
            Assert.That(Calls(), Does.Not.Contain("disconnect-camera"));
            Assert.That(Calls(), Does.Not.Contain("poweroff"));
            var status = sut.GetStatus();
            Assert.That(status.State, Is.EqualTo(EndNightStates.Cancelled));
            Assert.That(StepState(status, EndNightStepIds.ParkMount), Is.EqualTo(EndNightStepStates.Done), "the in-flight step finished");
            Assert.That(StepState(status, EndNightStepIds.DisconnectDevices), Is.EqualTo(EndNightStepStates.Skipped));
        }

        [Test]
        public async Task A_cancel_during_the_warm_up_leaves_the_cooler_on_and_the_camera_connected() {
            var setCoolerCalls = 0;
            camera.Setup(c => c.SetCoolerAsync(It.IsAny<bool>(), It.IsAny<double?>(), It.IsAny<CancellationToken>()))
                .Callback<bool, double?, CancellationToken>((on, _, _) => { if (on) Interlocked.Increment(ref setCoolerCalls); else Log("cooler-off"); })
                .Returns(Task.CompletedTask);
            var sut = CreateSUT(warmTimeScale: 1); // one real minute between ramp steps, so the cancel lands inside one
            sut.Start(shutDownHost: true);
            await WaitUntilAsync(() => Volatile.Read(ref setCoolerCalls) >= 1, "the ramp started");
            sut.Cancel();
            await FinishedAsync(sut);

            Assert.That(Calls(), Does.Not.Contain("cooler-off"));
            Assert.That(Calls(), Does.Not.Contain("disconnect-camera"));
            Assert.That(Calls(), Does.Not.Contain("poweroff"));
            Assert.That(sut.GetStatus().State, Is.EqualTo(EndNightStates.Cancelled));
        }

        [Test]
        public async Task Nothing_cancels_the_run_once_the_host_poweroff_has_started() {
            poweroff.Gate = new TaskCompletionSource<bool>(TaskCreationOptions.RunContinuationsAsynchronously);
            var sut = CreateSUT();
            sut.Start(shutDownHost: true);
            await WaitUntilAsync(() => Calls().Contains("poweroff"), "the poweroff started");

            Assert.That(sut.GetStatus().Cancellable, Is.False);
            var answer = sut.Cancel();
            Assert.That(answer.CancelRequested, Is.False);
            Assert.That(answer.Cancellable, Is.False);
            poweroff.Gate.SetResult(true);
            await FinishedAsync(sut);

            Assert.That(sut.GetStatus().State, Is.EqualTo(EndNightStates.Complete));
            Assert.That(StepState(sut.GetStatus(), EndNightStepIds.HostPoweroff), Is.EqualTo(EndNightStepStates.Done));
        }

        [Test]
        public async Task A_second_start_while_one_runs_is_refused_with_the_declared_cause() {
            var parking = new TaskCompletionSource<bool>(TaskCreationOptions.RunContinuationsAsynchronously);
            telescope.Setup(t => t.ParkTelescope(It.IsAny<IProgress<ApplicationStatus>>(), It.IsAny<MoveAsker>(), It.IsAny<CancellationToken>()))
                .Returns(async () => { Log("park"); await parking.Task; return true; });
            var sut = CreateSUT();
            sut.Start(shutDownHost: true);
            await WaitUntilAsync(() => Calls().Contains("park"), "the run is in flight");

            var refusal = Assert.Throws<RefusalException>(() => sut.Start(shutDownHost: true));
            Assert.That(refusal!.Cause, Is.EqualTo(RefusalCatalog.EndNightInProgress));
            parking.SetResult(true);
            await FinishedAsync(sut);
            Assert.That(Calls().Count(c => c == "abort-run"), Is.EqualTo(1), "the refused start ran nothing");

            Assert.DoesNotThrow(() => sut.Start(shutDownHost: false), "a finished action can be started again");
            await FinishedAsync(sut);
        }

        [Test]
        public async Task A_step_that_fails_is_reported_and_the_next_safe_step_still_runs() {
            guider.Setup(g => g.StopGuidingAsync(It.IsAny<CancellationToken>())).ThrowsAsync(new InvalidOperationException("guider is gone"));
            focuser.Setup(f => f.DisconnectAsync(It.IsAny<string?>(), It.IsAny<CancellationToken>())).ThrowsAsync(new InvalidOperationException("focuser is gone"));
            var sut = CreateSUT();
            sut.Start(shutDownHost: true);
            await FinishedAsync(sut);

            var status = sut.GetStatus();
            Assert.That(StepState(status, EndNightStepIds.StopGuiding), Is.EqualTo(EndNightStepStates.Failed));
            Assert.That(StepState(status, EndNightStepIds.DisconnectDevices), Is.EqualTo(EndNightStepStates.Failed));
            Assert.That(Calls(), Does.Contain("park"));
            Assert.That(Calls(), Does.Contain("disconnect-rotator"), "the devices after the failing one are still disconnected");
            Assert.That(Calls(), Does.Contain("disconnect-camera"));
            Assert.That(Calls().Last(), Is.EqualTo("poweroff"), "the mount is parked, so the chosen poweroff goes ahead");
            Assert.That(posted.Single().Severity, Is.EqualTo(NotificationSeverity.Warning));
            Assert.That(posted.Single().Message, Does.Contain("Guider stop FAILED").And.Contain("Focuser disconnect FAILED"));
        }

        [Test]
        public async Task The_camera_stays_connected_when_the_warm_up_failed() {
            camera.Setup(c => c.GetAsync(It.IsAny<CancellationToken>())).ThrowsAsync(new InvalidOperationException("camera is gone"));
            var sut = CreateSUT();
            sut.Start(shutDownHost: true);
            await FinishedAsync(sut);

            var status = sut.GetStatus();
            Assert.That(StepState(status, EndNightStepIds.WarmCooler), Is.EqualTo(EndNightStepStates.Failed));
            Assert.That(StepState(status, EndNightStepIds.DisconnectCamera), Is.EqualTo(EndNightStepStates.Skipped));
            Assert.That(Calls(), Does.Not.Contain("disconnect-camera"));
            Assert.That(Calls(), Does.Contain("notify"));
        }

        [Test]
        public async Task A_poweroff_the_system_refuses_is_reported_as_a_failed_step() {
            poweroff.Result = new HostPoweroffResult(false, "polkit said no");
            var sut = CreateSUT();
            sut.Start(shutDownHost: true);
            await FinishedAsync(sut);

            var step = sut.GetStatus().Steps.Single(s => s.Id == EndNightStepIds.HostPoweroff);
            Assert.That(step.State, Is.EqualTo(EndNightStepStates.Failed));
            Assert.That(step.Detail, Does.Contain("polkit said no"));
        }

        [TestCase(false)]
        [TestCase(true)]
        public async Task A_device_lost_once_the_host_is_asked_to_go_down_is_expected(bool restartHost) {
            bool? before = null, during = null;
            telescope.Setup(t => t.SetTrackingEnabled(false)).Callback(() => { Log("tracking-off"); before = goingDown.IsGoingDown; }).Returns(true);
            poweroff.OnStart = restart.OnStart = () => during = goingDown.IsGoingDown;
            var sut = CreateSUT();
            sut.Start(shutDownHost: true, EndNightMountChoices.Leave, restartHost);
            await FinishedAsync(sut);

            Assert.That(before, Is.False, "until then a lost device is a fault, with a warm-up of many minutes to go");
            Assert.That(during, Is.True);
            Assert.That(goingDown.IsGoingDown, Is.True, "systemd stops the bridge and the guider next");
        }

        [TestCase(false)]
        [TestCase(true)]
        public async Task A_power_step_that_fails_brings_normal_fault_handling_back(bool throws) {
            poweroff.Result = new HostPoweroffResult(false, "polkit said no");
            poweroff.OnStart = () => { if (throws) throw new InvalidOperationException("no systemctl"); };
            var calledOff = 0;
            goingDown.CalledOff += (_, _) => calledOff++;
            var sut = CreateSUT();
            sut.Start(shutDownHost: true);
            await FinishedAsync(sut);

            Assert.That(StepState(sut.GetStatus(), EndNightStepIds.HostPoweroff), Is.EqualTo(EndNightStepStates.Failed));
            Assert.That(goingDown.IsGoingDown, Is.False, "the daemon lives on");
            Assert.That(calledOff, Is.EqualTo(1), "what was lost meanwhile is looked at now");
        }

        [Test]
        public async Task Progress_goes_out_as_end_night_progress_events_from_start_to_finish() {
            var sut = CreateSUT();
            sut.Start(shutDownHost: true);
            await FinishedAsync(sut);

            List<JsonElement> events;
            lock (progress) events = progress.ToList();
            Assert.That(events.First().GetProperty("state").GetString(), Is.EqualTo(EndNightStates.Running));
            Assert.That(events.First().GetProperty("step").ValueKind, Is.EqualTo(JsonValueKind.Null));
            var park = events.Where(e => e.GetProperty("step").GetString() == EndNightStepIds.ParkMount)
                .Select(e => e.GetProperty("step_state").GetString()).ToList();
            Assert.That(park, Is.EqualTo(new[] { EndNightStepStates.Running, EndNightStepStates.Done }));
            Assert.That(events.Last().GetProperty("state").GetString(), Is.EqualTo(EndNightStates.Complete));
            Assert.That(events.Last().GetProperty("cancellable").GetBoolean(), Is.False);
        }

        // ─── the app's Shut down and Restart: the mount does only what the person chose (#1901) ───

        private static readonly string[] MountCalls = ["find-home", "park"];

        private async Task<EndNightStatusDto> RunAsync(string mount, bool restartHost = false) {
            var sut = CreateSUT();
            sut.Start(shutDownHost: true, mount, restartHost);
            await FinishedAsync(sut);
            return sut.GetStatus();
        }

        [Test]
        public async Task Leave_moves_the_mount_not_at_all_and_tracking_is_off_before_the_warm_up_and_the_power_off() {
            var status = await RunAsync(EndNightMountChoices.Leave);

            Assert.Multiple(() => {
                Assert.That(Calls().Intersect(MountCalls), Is.Empty);
                Assert.That(Calls().IndexOf("tracking-off"), Is.InRange(0, Calls().IndexOf("cooler-off")));
                Assert.That(Calls().Last(), Is.EqualTo("poweroff"));
                Assert.That(status.State, Is.EqualTo(EndNightStates.Complete));
                Assert.That(status.Mount, Is.EqualTo("leave"));
                Assert.That(status.Steps.Select(s => s.Id), Is.EqualTo(EndNightStepIds.For("leave", restartHost: false)));
                Assert.That(status.Steps.Select(s => s.State), Is.All.EqualTo(EndNightStepStates.Done));
            });
        }

        [Test]
        public async Task With_the_host_kept_on_and_the_mount_left_the_rig_is_put_to_bed_and_no_power_step_is_sent() {
            var sut = CreateSUT();
            sut.Start(shutDownHost: false, EndNightMountChoices.Leave);
            await FinishedAsync(sut);
            var status = sut.GetStatus();

            Assert.Multiple(() => {
                Assert.That(Calls().Intersect(MountCalls), Is.Empty);
                Assert.That(Calls().IndexOf("tracking-off"), Is.InRange(0, Calls().IndexOf("cooler-off")));
                Assert.That(Calls(), Does.Contain("disconnect-camera").And.Not.Contain("poweroff").And.Not.Contain("restart"));
                Assert.That(status.State, Is.EqualTo(EndNightStates.Complete));
                Assert.That(status.ShutDownHost, Is.False);
                Assert.That(StepState(status, EndNightStepIds.HostPoweroff), Is.EqualTo(EndNightStepStates.Skipped));
                Assert.That(posted.Single().Title, Is.EqualTo("End Night finished"));
                Assert.That(goingDown.IsGoingDown, Is.False, "a device lost now is still a fault");
            });
        }

        // The host was to stay on anyway: that it does is not the news.
        [Test]
        public async Task With_the_host_kept_on_a_mount_that_is_not_at_rest_is_the_news_of_the_notice() {
            offTicks = () => 0; // the driver took the write; no read of "not tracking" ever follows
            var sut = CreateSUT();
            sut.Start(shutDownHost: false, EndNightMountChoices.Leave);
            await FinishedAsync(sut);

            Assert.That(sut.GetStatus().State, Is.EqualTo(EndNightStates.Stopped));
            Assert.That(posted.Single().Severity, Is.EqualTo(NotificationSeverity.Critical));
            Assert.That(posted.Single().Title, Is.EqualTo("End Night stopped before its last step"));
        }

        [TestCase("home", "find-home", "park")]
        [TestCase("park", "park", "find-home")]
        public async Task A_chosen_move_is_the_only_one_and_tracking_goes_off_after_it(string choice, string move, string other) {
            var status = await RunAsync(choice);

            Assert.Multiple(() => {
                Assert.That(Calls().Count(c => c == move), Is.EqualTo(1));
                Assert.That(Calls(), Does.Not.Contain(other));
                Assert.That(Calls().IndexOf("tracking-off"), Is.GreaterThan(Calls().IndexOf(move)));
                Assert.That(Calls().Last(), Is.EqualTo("poweroff"));
                Assert.That(status.State, Is.EqualTo(EndNightStates.Complete));
            });
        }

        [Test]
        public async Task A_parked_mount_is_left_parked_also_when_Home_was_chosen() {
            telescope.Setup(t => t.GetInfo()).Returns(() => {
                var mount = Mount(atPark: true);
                mount.TrackingEnabled = false;
                return mount;
            });
            var status = await RunAsync(EndNightMountChoices.Home);

            Assert.Multiple(() => {
                Assert.That(Calls().Intersect(MountCalls), Is.Empty);
                Assert.That(Calls(), Does.Not.Contain("tracking-off"), "a parked mount may refuse the write");
                Assert.That(Calls().Last(), Is.EqualTo("poweroff"));
                Assert.That(status.State, Is.EqualTo(EndNightStates.Complete));
            });
        }

        [TestCase("home")]
        [TestCase("park")]
        public async Task A_chosen_move_that_fails_stops_the_shutdown_with_tracking_off_and_the_host_on(string choice) {
            telescope.Setup(t => t.FindHome(It.IsAny<IProgress<ApplicationStatus>>(), It.IsAny<MoveAsker>(), It.IsAny<CancellationToken>()))
                .ThrowsAsync(new InvalidOperationException("the mount refused"));
            telescope.Setup(t => t.ParkTelescope(It.IsAny<IProgress<ApplicationStatus>>(), It.IsAny<MoveAsker>(), It.IsAny<CancellationToken>()))
                .ReturnsAsync(false);
            var status = await RunAsync(choice);

            Assert.Multiple(() => {
                Assert.That(Calls(), Does.Contain("tracking-off"));
                Assert.That(Calls(), Does.Not.Contain("cooler-off").And.Not.Contain("poweroff").And.Not.Contain("disconnect-focuser"));
                Assert.That(status.State, Is.EqualTo(EndNightStates.Stopped));
                Assert.That(StepState(status, EndNightStepIds.HostPoweroff), Is.EqualTo(EndNightStepStates.Skipped));
                Assert.That(posted.Single().Severity, Is.EqualTo(NotificationSeverity.Critical), "the person may have walked away");
                Assert.That(posted.Single().Title, Is.EqualTo("The rig's computer stays on"));
            });
        }

        [TestCase("home")]
        [TestCase("park")]
        public async Task A_move_the_mount_cannot_make_fails_and_is_never_swapped_for_another(string choice) {
            telescope.Setup(t => t.GetInfo()).Returns(Mount(canPark: false, canFindHome: false));
            var status = await RunAsync(choice);

            Assert.Multiple(() => {
                Assert.That(Calls().Intersect(MountCalls), Is.Empty);
                Assert.That(status.State, Is.EqualTo(EndNightStates.Stopped));
                Assert.That(Calls(), Does.Not.Contain("poweroff"));
            });
        }

        [Test]
        public async Task Tracking_that_is_not_confirmed_off_stops_the_shutdown_although_the_write_was_accepted() {
            offTicks = () => 0; // the driver took the write; no read of "not tracking" ever follows
            var status = await RunAsync(EndNightMountChoices.Leave);

            Assert.Multiple(() => {
                Assert.That(Calls(), Does.Contain("tracking-off").And.Not.Contain("cooler-off").And.Not.Contain("poweroff"));
                Assert.That(StepState(status, EndNightStepIds.StopTracking), Is.EqualTo(EndNightStepStates.Failed));
                Assert.That(status.State, Is.EqualTo(EndNightStates.Stopped));
                Assert.That(posted.Single().Severity, Is.EqualTo(NotificationSeverity.Critical));
            });
        }

        [Test]
        public async Task A_mount_that_reads_tracking_again_is_told_again() {
            int Writes() => Calls().Count(c => c == "tracking-off");
            onTicks = () => Writes() == 1 ? 1 : 0;
            offTicks = () => Writes() >= 2 ? 1 : 0;
            var status = await RunAsync(EndNightMountChoices.Leave);

            Assert.That(Writes(), Is.EqualTo(2));
            Assert.That(status.State, Is.EqualTo(EndNightStates.Complete));
        }

        [Test]
        public async Task A_slew_under_way_is_aborted_when_the_mount_is_left_where_it_is() {
            telescope.Setup(t => t.GetInfo()).Returns(() => {
                var mount = Mount();
                mount.Slewing = !Calls().Contains("abort-slew");
                mount.TrackingEnabled = !Calls().Contains("tracking-off");
                return mount;
            });
            var status = await RunAsync(EndNightMountChoices.Leave);

            Assert.That(Calls().IndexOf("abort-slew"), Is.InRange(0, Calls().IndexOf("tracking-off")));
            Assert.That(status.State, Is.EqualTo(EndNightStates.Complete));
        }

        [TestCase(EquipmentConnectionState.Disconnected, EndNightStates.Complete)]
        [TestCase(EquipmentConnectionState.Error, EndNightStates.Stopped)]
        [TestCase(EquipmentConnectionState.Connecting, EndNightStates.Stopped)]
        public async Task With_no_mount_connected_the_host_goes_down_only_when_the_mount_was_not_lost(EquipmentConnectionState state, string ends) {
            telescope.Setup(t => t.GetInfo()).Returns(new TelescopeInfo { Connected = false });
            telescope.As<ITelescopeService>().Setup(t => t.GetAsync(It.IsAny<CancellationToken>()))
                .ReturnsAsync(new TelescopeDto("m", "Mount", state, null, null!));
            var status = await RunAsync(EndNightMountChoices.Leave);

            Assert.That(status.State, Is.EqualTo(ends));
            Assert.That(Calls().Contains("poweroff"), Is.EqualTo(ends == EndNightStates.Complete));
        }

        [Test]
        public async Task A_mount_that_tracks_again_after_the_warm_up_is_stopped_again_before_the_power_goes() {
            telescope.Setup(t => t.GetInfo()).Returns(() => {
                var mount = Mount();
                // Off once, back on during the warm-up (a plan that did not end), off again at the second write.
                mount.TrackingEnabled = Calls().Count(c => c == "tracking-off") != 2;
                return mount;
            });
            var status = await RunAsync(EndNightMountChoices.Leave);

            Assert.That(Calls().LastIndexOf("tracking-off"), Is.GreaterThan(Calls().IndexOf("notify")));
            Assert.That(Calls().Last(), Is.EqualTo("poweroff"));
            Assert.That(status.State, Is.EqualTo(EndNightStates.Complete));
        }

        // Another app can start a move in the minutes of the warm-up: tracking may read off while the mount slews.
        [Test]
        public async Task A_mount_that_moves_again_after_the_warm_up_is_stopped_before_the_power_goes() {
            telescope.Setup(t => t.GetInfo()).Returns(() => {
                var mount = Mount();
                mount.TrackingEnabled = !Calls().Contains("tracking-off");
                mount.Slewing = Calls().Contains("notify") && !Calls().Contains("abort-slew");
                return mount;
            });
            var status = await RunAsync(EndNightMountChoices.Leave);

            Assert.That(Calls().IndexOf("abort-slew"), Is.GreaterThan(Calls().IndexOf("notify")));
            Assert.That(Calls().Last(), Is.EqualTo("poweroff"));
            Assert.That(status.State, Is.EqualTo(EndNightStates.Complete));
        }

        // With a mount, the mount's own step ends them; with none, nothing else does.
        [Test]
        public async Task A_focus_loop_ends_before_the_devices_go_also_with_no_mount_connected() {
            telescope.Setup(t => t.GetInfo()).Returns(new TelescopeInfo { Connected = false });
            var focusLoop = new Mock<IGuideFocusService>();
            focusLoop.Setup(f => f.IsActive).Returns(() => !Calls().Contains("stop-focus-loop"));
            focusLoop.Setup(f => f.StopAsync()).Callback(() => Log("stop-focus-loop")).Returns(Task.CompletedTask);
            var sut = CreateSUT(occupancy: new RigOccupancy().RegisterGuideFocus(() => focusLoop.Object));
            sut.Start(shutDownHost: true, EndNightMountChoices.Leave);
            await FinishedAsync(sut);

            Assert.That(Calls().IndexOf("stop-focus-loop"), Is.InRange(0, Calls().IndexOf("disconnect-filter-wheel")));
            Assert.That(Calls().Last(), Is.EqualTo("poweroff"));
        }

        [Test]
        public async Task A_plan_started_during_the_warm_up_keeps_the_host_on() {
            sequencer.Setup(s => s.UnfinishedRunIdsAsync(It.IsAny<CancellationToken>()))
                .ReturnsAsync(() => Calls().Contains("cooler-off") ? [Guid.NewGuid()] : []);
            var status = await RunAsync(EndNightMountChoices.Leave);

            Assert.That(Calls(), Does.Not.Contain("poweroff"));
            Assert.That(status.State, Is.EqualTo(EndNightStates.Stopped));
        }

        [Test]
        public async Task A_run_that_never_ends_does_not_keep_the_host_on() {
            var stuck = Guid.NewGuid();
            sequencer.Setup(s => s.UnfinishedRunIdsAsync(It.IsAny<CancellationToken>())).ReturnsAsync([stuck]);
            var sut = CreateSUT();
            sut.AbortWait = TimeSpan.FromMilliseconds(50);
            sut.Start(shutDownHost: true, EndNightMountChoices.Leave);
            await FinishedAsync(sut);

            Assert.That(Calls().Last(), Is.EqualTo("poweroff"));
        }

        [Test]
        public async Task Restart_takes_the_same_steps_without_the_warm_up_and_restarts_in_place_of_shutting_down() {
            var status = await RunAsync(EndNightMountChoices.Leave, restartHost: true);

            Assert.Multiple(() => {
                Assert.That(Calls(), Does.Contain("tracking-off").And.Not.Contain("poweroff").And.Not.Contain("cooler-off"));
                Assert.That(StepState(status, EndNightStepIds.WarmCooler), Is.EqualTo(EndNightStepStates.Skipped));
                Assert.That(Calls().Last(), Is.EqualTo("restart"));
                Assert.That(status.RestartHost, Is.True);
                Assert.That(status.ShutDownHost, Is.False);
                Assert.That(status.Steps[^1], Is.EqualTo(new EndNightStepDto(EndNightStepIds.HostRestart, EndNightStepStates.Done, "The Pi is restarting.")));
            });
        }

        [Test]
        public async Task A_host_that_refuses_to_go_down_says_so_again_after_the_summary() {
            poweroff.Result = new HostPoweroffResult(false, "polkit said no");
            var status = await RunAsync(EndNightMountChoices.Leave);

            Assert.That(status.State, Is.EqualTo(EndNightStates.Stopped));
            Assert.That(posted.Last().Severity, Is.EqualTo(NotificationSeverity.Critical));
            Assert.That(posted.Last().Message, Does.Contain("polkit said no"));
        }

        [Test]
        public void A_start_the_host_has_no_helper_for_is_refused_before_anything_runs() {
            poweroff.IsInstalled = false;
            restart.IsInstalled = false;
            var sut = CreateSUT();

            Assert.Multiple(() => {
                Assert.That(sut.GetStatus().HostActions, Is.Empty);
                Assert.That(Assert.Throws<RefusalException>(() => sut.Start(true, EndNightMountChoices.Leave))!.Cause,
                    Is.EqualTo(RefusalCatalog.HostActionUnavailable));
                Assert.That(Assert.Throws<RefusalException>(() => sut.Start(true, null, restartHost: true))!.Cause,
                    Is.EqualTo(RefusalCatalog.HostActionUnavailable));
                Assert.That(sut.GetStatus().State, Is.EqualTo(EndNightStates.Idle));
                Assert.That(Calls(), Is.Empty);
            });
        }

        [Test]
        public async Task A_start_during_an_update_or_a_drive_format_is_refused_before_anything_runs() {
            hostBusy = () => true;
            var sut = CreateSUT();
            foreach (var restartHost in new[] { false, true }) {
                Assert.That(Assert.Throws<RefusalException>(() => sut.Start(true, EndNightMountChoices.Leave, restartHost))!.Cause,
                    Is.EqualTo(RefusalCatalog.HostBusy));
            }
            Assert.That(Calls(), Is.Empty);

            sut.Start(shutDownHost: true);
            await FinishedAsync(sut);
            Assert.That(Calls().Last(), Is.EqualTo("poweroff"), "a bare start does what it always did");
        }

        [Test]
        public async Task An_update_or_a_format_started_during_the_warm_up_keeps_the_host_on() {
            hostBusy = () => Calls().Contains("cooler-off");
            var status = await RunAsync(EndNightMountChoices.Leave);

            Assert.That(Calls(), Does.Not.Contain("poweroff"));
            Assert.That(status.State, Is.EqualTo(EndNightStates.Stopped));
            Assert.That(posted.Last().Severity, Is.EqualTo(NotificationSeverity.Critical));
        }

        // Its tracking was confirmed off before, and a person may cut its power while the camera warms.
        [Test]
        public async Task A_mount_lost_after_its_tracking_was_confirmed_off_does_not_keep_the_host_on() {
            telescope.Setup(t => t.GetInfo()).Returns(() => {
                var mount = Mount();
                mount.TrackingEnabled = !Calls().Contains("tracking-off");
                mount.Connected = !Calls().Contains("cooler-off");
                return mount;
            });
            telescope.As<ITelescopeService>().Setup(t => t.GetAsync(It.IsAny<CancellationToken>()))
                .ReturnsAsync(new TelescopeDto("m", "Mount", EquipmentConnectionState.Error, null, null!));
            var status = await RunAsync(EndNightMountChoices.Leave);

            Assert.That(Calls().Last(), Is.EqualTo("poweroff"));
            Assert.That(status.State, Is.EqualTo(EndNightStates.Complete));
        }

        [Test]
        public async Task A_warm_up_cut_short_reads_as_failed_and_the_camera_with_its_cooler_off_is_disconnected() {
            camera.Setup(c => c.SetCoolerAsync(true, It.IsAny<double?>(), It.IsAny<CancellationToken>()))
                .ThrowsAsync(new InvalidOperationException("the cooling fan could not be started"));
            var status = await RunAsync(EndNightMountChoices.Leave);

            Assert.That(StepState(status, EndNightStepIds.WarmCooler), Is.EqualTo(EndNightStepStates.Failed));
            Assert.That(Calls(), Does.Contain("cooler-off").And.Contain("disconnect-camera"));
            Assert.That(posted.Single().Severity, Is.EqualTo(NotificationSeverity.Warning));
        }

        // It may be cold still, and nothing warms it now: "not needed" would be wrong.
        [TestCase(EquipmentConnectionState.Error)]
        [TestCase(EquipmentConnectionState.Connecting)]
        public async Task A_camera_Ara_lost_contact_with_is_told_as_not_warmed_up_and_the_host_goes_down(EquipmentConnectionState state) {
            camera.Setup(c => c.GetAsync(It.IsAny<CancellationToken>()))
                .ReturnsAsync(new CameraDto("cam-1", "Test Cam", state, null, new CameraStateDto("idle", null, null, false, null)));
            var status = await RunAsync(EndNightMountChoices.Leave);

            Assert.Multiple(() => {
                Assert.That(StepState(status, EndNightStepIds.WarmCooler), Is.EqualTo(EndNightStepStates.Failed));
                Assert.That(posted.Single().Severity, Is.EqualTo(NotificationSeverity.Warning));
                Assert.That(posted.Single().Message, Does.Contain("may still be cold"));
                Assert.That(Calls().Last(), Is.EqualTo("poweroff"));
            });
        }

        // The summary said already that the computer shuts down now.
        [Test]
        public async Task A_last_step_that_breaks_is_told_as_a_computer_that_stays_on() {
            hostBusy = () => Calls().Contains("notify") ? throw new InvalidOperationException("the look at the host broke") : false;
            var status = await RunAsync(EndNightMountChoices.Leave);

            Assert.Multiple(() => {
                Assert.That(Calls(), Does.Not.Contain("poweroff"));
                Assert.That(StepState(status, EndNightStepIds.HostPoweroff), Is.EqualTo(EndNightStepStates.Failed));
                Assert.That(status.State, Is.EqualTo(EndNightStates.Stopped));
                Assert.That(posted.Last().Severity, Is.EqualTo(NotificationSeverity.Critical));
                Assert.That(posted.Last().Title, Is.EqualTo("The rig's computer stays on"));
            });
        }

        [Test]
        public async Task A_cancel_during_the_last_look_at_the_rig_still_keeps_the_host_on() {
            var sut = CreateSUT();
            var asked = false;
            sequencer.Setup(s => s.UnfinishedRunIdsAsync(It.IsAny<CancellationToken>())).ReturnsAsync(() => {
                if (Calls().Contains("notify")) asked = sut.Cancel().CancelRequested;
                return [];
            });
            sut.Start(shutDownHost: true, EndNightMountChoices.Leave);
            await FinishedAsync(sut);

            Assert.Multiple(() => {
                Assert.That(asked, Is.True, "the last step had begun, and the host was not asked yet");
                Assert.That(Calls(), Does.Not.Contain("poweroff"));
                Assert.That(sut.GetStatus().State, Is.EqualTo(EndNightStates.Cancelled));
            });
        }

        [Test]
        public void The_status_names_what_this_host_can_do() {
            restart.IsInstalled = false;
            Assert.That(CreateSUT().GetStatus().HostActions, Is.EqualTo(OnlyShutDown));
        }

        private static readonly string[] OnlyShutDown = [EndNightHostActions.ShutDown];

        // The ladder of Emergency Stop reaches End Night after the device rungs, and a hung driver holds each for 10 s.
        [Test]
        public async Task An_Emergency_Stop_ends_it_before_the_power_off_although_its_ladder_is_not_there_yet() {
            var parking = new TaskCompletionSource<bool>(TaskCreationOptions.RunContinuationsAsynchronously);
            telescope.Setup(t => t.ParkTelescope(It.IsAny<IProgress<ApplicationStatus>>(), It.IsAny<MoveAsker>(), It.IsAny<CancellationToken>()))
                .Returns(async () => { Log("park"); await parking.Task; return true; });
            var sut = CreateSUT();
            sut.Start(shutDownHost: true, EndNightMountChoices.Park);
            await WaitUntilAsync(() => Calls().Contains("park"), "the park step is in flight");

            Interlocked.Increment(ref emergencyStops);
            parking.SetResult(true);
            await FinishedAsync(sut);

            Assert.That(sut.GetStatus().State, Is.EqualTo(EndNightStates.Cancelled));
            Assert.That(Calls(), Does.Not.Contain("tracking-off").And.Not.Contain("poweroff"));
        }

        // Nobody asked for this end, and the person may have walked away from a computer they think is going off.
        [Test]
        public async Task A_safety_park_that_ends_it_is_told_and_a_persons_cancel_is_not() {
            foreach (var (by, ends) in new[] { (MountStopReasons.SafetyPark, EndNightStates.Stopped), (MountStopReasons.EmergencyStop, EndNightStates.Cancelled) }) {
                calls.Clear();
                posted.Clear();
                var parking = new TaskCompletionSource<bool>(TaskCreationOptions.RunContinuationsAsynchronously);
                telescope.Setup(t => t.ParkTelescope(It.IsAny<IProgress<ApplicationStatus>>(), It.IsAny<MoveAsker>(), It.IsAny<CancellationToken>()))
                    .Returns(async () => { Log("park"); await parking.Task; return true; });
                EndNightService? sut = null;
                var occupancy = new RigOccupancy().RegisterEndNight(() => sut);
                sut = CreateSUT(occupancy: occupancy);
                sut.Start(shutDownHost: true, EndNightMountChoices.Park);
                await WaitUntilAsync(() => Calls().Contains("park"), "the park step is in flight");

                var stop = occupancy.StopAsync(RigHolding.Mount, by, TimeSpan.FromSeconds(5));
                await WaitUntilAsync(() => sut.GetStatus().CancelRequested, "the ladder ends it");
                parking.SetResult(true);
                await stop;
                await FinishedAsync(sut);

                Assert.That(sut.GetStatus().State, Is.EqualTo(ends), by);
                Assert.That(posted.Count(n => n.Severity == NotificationSeverity.Critical), Is.EqualTo(ends == EndNightStates.Stopped ? 1 : 0), by);
                Assert.That(Calls(), Does.Not.Contain("poweroff"), by);
            }
        }

        [Test]
        public async Task Emergency_Stop_counts_itself_before_its_first_rung() {
            var sut = new EmergencyStopService(sequencerResolver: () => sequencer.Object);
            long atFirstRung = 0;
            sequencer.Setup(s => s.AbortActiveRunsAsync(It.IsAny<CancellationToken>()))
                .Callback(() => atFirstRung = sut.StopCount).ReturnsAsync(0);
            await sut.ExecuteAsync();
            Assert.That(atFirstRung, Is.EqualTo(1));
        }

        [Test]
        public async Task A_cancel_while_tracking_goes_off_is_taken_at_once() {
            offTicks = () => 0;
            var sut = CreateSUT();
            sut.Start(shutDownHost: true, EndNightMountChoices.Leave);
            await WaitUntilAsync(() => Calls().Contains("tracking-off"), "tracking is going off");
            sut.Cancel();
            await FinishedAsync(sut);

            Assert.That(sut.GetStatus().State, Is.EqualTo(EndNightStates.Cancelled));
            Assert.That(StepState(sut.GetStatus(), EndNightStepIds.StopTracking), Is.EqualTo(EndNightStepStates.Skipped), "not waited out until it failed");
            Assert.That(posted, Is.Empty);
        }

        [Test]
        public async Task The_power_step_says_it_can_no_longer_be_cancelled_before_the_host_is_asked() {
            poweroff.Gate = new TaskCompletionSource<bool>(TaskCreationOptions.RunContinuationsAsynchronously);
            var sut = CreateSUT();
            sut.Start(shutDownHost: true, EndNightMountChoices.Leave);
            await WaitUntilAsync(() => Calls().Contains("poweroff"), "the poweroff started");
            JsonElement last;
            lock (progress) last = progress.Last();

            // The host goes down now: no later event is sure to arrive.
            Assert.That(last.GetProperty("step").GetString(), Is.EqualTo(EndNightStepIds.HostPoweroff));
            Assert.That(last.GetProperty("cancellable").GetBoolean(), Is.False);
            poweroff.Gate.SetResult(true);
            await FinishedAsync(sut);
        }

        // ─── the warm-up on a night colder than its +10 °C target (#1901) ───

        /// <summary>A cooled camera, warmed 1 °C a minute, whose reading follows from the last set-point (null before the
        /// first). The list fills with the set-points it was given.</summary>
        private List<double> WarmingCamera(Func<double?, CameraDto?> read, double rampCPerMin = 1) {
            profiles.Setup(p => p.GetImagingDefaults()).Returns(new ImagingDefaultsDto(
                ExposureSeconds: 60, Gain: 100, Offset: 10, Bin: 1, FrameKind: "light",
                CoolerTargetC: -10, CoolerRampCPerMin: rampCPerMin, WarmupAtSessionEnd: false));
            var setpoints = new List<double>();
            camera.Setup(c => c.SetCoolerAsync(true, It.IsAny<double?>(), It.IsAny<CancellationToken>()))
                .Callback<bool, double?, CancellationToken>((_, target, _) => setpoints.Add(target!.Value))
                .Returns(Task.CompletedTask);
            camera.Setup(c => c.GetAsync(It.IsAny<CancellationToken>()))
                .ReturnsAsync(() => read(setpoints.Count == 0 ? null : setpoints[^1]));
            return setpoints;
        }

        private static CameraDto Reading(double? temperature, double? power, EquipmentConnectionState state = EquipmentConnectionState.Connected) =>
            new("cam-1", "Test Cam", state, null, new CameraStateDto("idle", temperature, power, true, null));

        [Test]
        public async Task The_warm_up_ends_when_the_sensor_stops_at_the_outside_temperature() {
            var setpoints = WarmingCamera(setpoint => setpoint > -2 ? Reading(-2, 0) : Reading(setpoint ?? -10, 40));
            var status = await RunAsync(EndNightMountChoices.Leave);

            Assert.Multiple(() => {
                Assert.That(setpoints[^1], Is.EqualTo(0), "two minutes past the -2 °C it stopped at, and not on to +10 °C");
                Assert.That(Calls(), Does.Contain("cooler-off").And.Contain("disconnect-camera"));
                var warm = status.Steps.Single(s => s.Id == EndNightStepIds.WarmCooler);
                Assert.That(warm.State, Is.EqualTo(EndNightStepStates.Done));
                Assert.That(warm.Detail, Is.EqualTo("Cooler warmed from -10°C to -2°C, as warm as the night is, and switched off."));
            });
        }

        [Test]
        public async Task A_night_just_below_freezing_reads_0_and_not_minus_0() {
            WarmingCamera(setpoint => setpoint > -0.3 ? Reading(-0.3, 0) : Reading(setpoint ?? -10, 40));
            var status = await RunAsync(EndNightMountChoices.Leave);

            Assert.That(status.Steps.Single(s => s.Id == EndNightStepIds.WarmCooler).Detail,
                Is.EqualTo("Cooler warmed from -10°C to 0°C, as warm as the night is, and switched off."));
        }

        [Test]
        public async Task A_sensor_that_lags_while_the_cooler_still_works_is_warmed_to_the_end() {
            var setpoints = WarmingCamera(_ => Reading(-10, 80));
            var status = await RunAsync(EndNightMountChoices.Leave);

            Assert.That(setpoints[^1], Is.EqualTo(ShutdownLadder.WarmTargetC));
            Assert.That(StepState(status, EndNightStepIds.WarmCooler), Is.EqualTo(EndNightStepStates.Done));
        }

        [TestCase(-0.3)]
        [TestCase(0.2)]
        public async Task A_cooler_that_reports_no_power_while_the_sensor_still_moves_is_warmed_to_the_end(double perLook) {
            // Some drivers read 0 % while the cooler still works: this sensor gets colder, or creeps up behind the ramp.
            var sensor = -10.0;
            var setpoints = WarmingCamera(_ => Reading(sensor += perLook, 0));
            await RunAsync(EndNightMountChoices.Leave);

            Assert.That(setpoints[^1], Is.EqualTo(ShutdownLadder.WarmTargetC), "a sensor that still moves is not at the outside temperature");
        }

        [Test]
        public async Task A_camera_that_gives_no_power_reading_ends_the_warm_up_only_after_the_sensor_stood_still() {
            // It stands still at first, then warms 3 °C behind the set-point all the way up to the -2 °C outside.
            var setpoints = WarmingCamera(setpoint => Reading(setpoint is double sp ? Math.Clamp(sp - 3, -10, -2) : -10, null));
            await RunAsync(EndNightMountChoices.Leave);

            Assert.That(setpoints[^1], Is.EqualTo(3), "-2 °C came at the set-point 1 °C; two minutes without a change follow");
            Assert.That(Calls(), Does.Contain("cooler-off"));
        }

        [Test]
        public async Task A_sensor_that_never_got_warmer_is_no_sign_of_a_cold_night_without_a_power_reading() {
            var setpoints = WarmingCamera(_ => Reading(-10, null));
            await RunAsync(EndNightMountChoices.Leave);

            Assert.That(setpoints[^1], Is.EqualTo(ShutdownLadder.WarmTargetC), "it may be a cold sensor that has not begun to warm");
        }

        [TestCase(null)]
        [TestCase(0.4)]
        public async Task A_slow_ramp_that_the_sensor_follows_is_warmed_to_the_end(double? power) {
            // 0.2 °C a minute never makes 0.5 °C in two minutes, so this sensor seems to stand still while it warms as told.
            var setpoints = WarmingCamera(setpoint => Reading(setpoint ?? 0, power), rampCPerMin: 0.2);
            await RunAsync(EndNightMountChoices.Leave);

            Assert.That(setpoints[^1], Is.EqualTo(ShutdownLadder.WarmTargetC).Within(0.01), "the set-point is never 2 °C ahead of this sensor, so the cooler still sets its pace");
        }

        [TestCase(-12)]
        [TestCase(-11.6)] // reads as -12 °C too
        [TestCase(-13)]
        public async Task A_camera_that_is_as_warm_as_the_night_from_the_start_does_not_say_that_it_warmed(double later) {
            WarmingCamera(setpoint => Reading(setpoint is null ? -12 : later, 0));
            var status = await RunAsync(EndNightMountChoices.Leave);

            var warm = status.Steps.Single(s => s.Id == EndNightStepIds.WarmCooler);
            Assert.That(warm.State, Is.EqualTo(EndNightStepStates.Done));
            Assert.That(warm.Detail, Is.EqualTo($"The camera was already as warm as the night ({later:F0}°C), and its cooler was switched off."));
        }

        [TestCase("throws")]
        [TestCase("no camera")]
        [TestCase("no temperature")]
        [TestCase("no contact")]
        public async Task A_camera_read_that_fails_does_not_end_the_warm_up(string fault) {
            var setpoints = WarmingCamera(setpoint => (setpoint is null ? "" : fault) switch {
                "throws" => throw new InvalidOperationException("the camera did not answer"),
                "no camera" => null,
                "no temperature" => Reading(null, null),
                "no contact" => Reading(-10, 0, EquipmentConnectionState.Error),
                _ => Reading(-10, 0),
            });
            var status = await RunAsync(EndNightMountChoices.Leave);

            Assert.That(setpoints[^1], Is.EqualTo(ShutdownLadder.WarmTargetC));
            Assert.That(StepState(status, EndNightStepIds.WarmCooler), Is.EqualTo(EndNightStepStates.Done));
        }

        // The status that a client reads on each event about the action itself, while the camera warms and after it.
        private List<int?> MinutesLeftAtEvents(Func<EndNightService> sut) {
            var left = new List<int?>();
            ws.Setup(w => w.PublishAsync(It.IsAny<WsEvent>(), It.IsAny<JsonElement>(), It.IsAny<CancellationToken>()))
                .Callback<WsEvent, JsonElement, CancellationToken>((_, p, _) => {
                    if (p.GetProperty("step").ValueKind == JsonValueKind.Null) lock (left) left.Add(sut().GetStatus().WarmMinutesLeft);
                }).Returns(Task.CompletedTask);
            return left;
        }

        [Test]
        public async Task The_status_says_how_long_the_warm_up_still_takes() {
            var sut = CreateSUT(); // from -10 °C to +10 °C in four steps of 5 °C
            var left = MinutesLeftAtEvents(() => sut);
            Assert.That(sut.GetStatus().WarmMinutesLeft, Is.Null);
            sut.Start(shutDownHost: true, EndNightMountChoices.Leave);
            await FinishedAsync(sut);

            Assert.That(left, Is.EqualTo(new int?[] { null, 3, 2, 1, null }), "the start, one event a minute of the warm-up, the end");
            Assert.That(sut.GetStatus().WarmMinutesLeft, Is.Null);
        }

        [Test]
        public async Task The_time_left_is_never_longer_than_the_warm_up_may_take() {
            profiles.Setup(p => p.GetImagingDefaults()).Returns(new ImagingDefaultsDto(
                ExposureSeconds: 60, Gain: 100, Offset: 10, Bin: 1, FrameKind: "light",
                CoolerTargetC: -10, CoolerRampCPerMin: 0.1, WarmupAtSessionEnd: false));
            var sut = CreateSUT(warmTimeScale: 60); // the cap of 5 s is 5 minutes then, and the ramp would take 200
            sut.Start(shutDownHost: true, EndNightMountChoices.Leave);
            await WaitUntilAsync(() => sut.GetStatus().WarmMinutesLeft is not null, "the warm-up began");
            var first = sut.GetStatus().WarmMinutesLeft;
            sut.Cancel();
            await FinishedAsync(sut);

            Assert.That(first, Is.InRange(1, 5));
            Assert.That(sut.GetStatus().WarmMinutesLeft, Is.Null, "a cancelled warm-up takes no more time");
        }

        // ─── the endpoint wiring ───

        [Test]
        public async Task The_start_endpoint_answers_202_with_the_status_and_the_status_read_matches() {
            var sut = CreateSUT();
            var result = EndNightEndpoints.Start(null, sut);

            Assert.That(result, Is.InstanceOf<Accepted<EndNightStatusDto>>());
            var accepted = (Accepted<EndNightStatusDto>)result;
            Assert.That(accepted.Location, Is.EqualTo("/api/v1/end-night/status"));
            Assert.That(accepted.Value!.State, Is.EqualTo(EndNightStates.Running));
            Assert.That(accepted.Value.ShutDownHost, Is.True, "a bare POST keeps the default: shut the host down");
            await FinishedAsync(sut);
            Assert.That(Calls(), Does.Contain("poweroff"));

            var again = (Accepted<EndNightStatusDto>)EndNightEndpoints.Start(new EndNightStartRequestDto(ShutDownHost: false), sut);
            Assert.That(again.Value!.ShutDownHost, Is.False);
            await FinishedAsync(sut);
        }

        [Test]
        public async Task The_start_endpoint_passes_the_mount_choice_and_the_restart_and_refuses_an_unknown_choice() {
            var sut = CreateSUT();
            var unknown = EndNightEndpoints.Start(new EndNightStartRequestDto(Mount: "stow"), sut);
            Assert.That(((ProblemHttpResult)unknown).StatusCode, Is.EqualTo(400));
            Assert.That(sut.GetStatus().State, Is.EqualTo(EndNightStates.Idle), "an unknown choice is never today's Home and park");

            var accepted = (Accepted<EndNightStatusDto>)EndNightEndpoints.Start(new EndNightStartRequestDto(Mount: "leave", RestartHost: true), sut);
            Assert.That(accepted.Value!.Mount, Is.EqualTo("leave"));
            Assert.That(accepted.Value.RestartHost, Is.True);
            await FinishedAsync(sut);
            Assert.That(Calls().Last(), Is.EqualTo("restart"));
        }

        [Test]
        public void The_status_before_any_start_is_idle_with_no_steps() {
            var status = CreateSUT().GetStatus();
            Assert.That(status.State, Is.EqualTo(EndNightStates.Idle));
            Assert.That(status.Steps, Is.Empty);
            Assert.That(status.Cancellable, Is.False);
        }
    }
}