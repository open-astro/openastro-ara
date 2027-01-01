#region "copyright"

/*
    Copyright (c) 2026 Open Astro and the OpenAstro Ara contributors

    This file is part of OpenAstro Ara (forked from N.I.N.A.).

    This Source Code Form is subject to the terms of the Mozilla Public
    License, v. 2.0. If a copy of the MPL was not distributed with this
    file, You can obtain one at http://mozilla.org/MPL/2.0/.
*/

#endregion "copyright"

using Microsoft.Extensions.Hosting;
using Moq;
using NUnit.Framework;
using OpenAstroAra.Core.Enums;
using OpenAstroAra.Core.Model;
using OpenAstroAra.Sequencer.Conditions;
using OpenAstroAra.Sequencer.Connections;
using OpenAstroAra.Sequencer.Container;
using OpenAstroAra.Sequencer.Interfaces;
using OpenAstroAra.Sequencer.SequenceItem;
using OpenAstroAra.Sequencer.SequenceItem.Utility;
using OpenAstroAra.Sequencer.Serialization;
using OpenAstroAra.Server.Contracts;
using OpenAstroAra.Server.Contracts.Refusals;
using OpenAstroAra.Server.Services;
using OpenAstroAra.TestHarness.Polling;
using System;
using System.Collections.Generic;
using System.Linq;
using System.Text.Json;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Test {

    /// <summary>
    /// §38 — verifies the real <see cref="SequencerService"/> actually EXECUTES
    /// a deserialized sequence body through NINA's inherited sequencer (the first
    /// time a sequence runs, vs. the prior placeholder's mock <c>Task.Delay</c>
    /// loop). No-equipment instructions (Annotation, WaitForTimeSpan) run for
    /// real against the headless stub set.
    /// </summary>
    [TestFixture]
    public partial class SequencerServiceTest {

        private static readonly SequenceStartRequestDto StartReq = new(DryRun: false, StartFromInstructionIndex: null, ContinueOnRecoverableErrors: false);

        /// <summary>Serialize a SequentialContainer (populated by <paramref name="populate"/>) to a body JsonElement.</summary>
        private static JsonElement BuildBody(Action<SequentialContainer>? populate = null,
                HeadlessSequencerFactory? factory = null) {
            factory ??= HeadlessSequencerFactory.WithDefaults();
            var converter = new SequenceJsonConverter(factory);
            var root = new SequentialContainer { Name = "Test sequence" };
            populate?.Invoke(root);
            var json = converter.Serialize(root);
            using var doc = JsonDocument.Parse(json);
            return doc.RootElement.Clone();
        }

        private static SequencerService BuildService(Guid id, JsonElement? body, IWsBroadcaster? ws = null,
                IFrameRepository? frames = null, HeadlessSequencerFactory? factory = null,
                UnattendedShutdownService? unattendedShutdown = null,
                IProfileStore? profileStore = null, ICalibrationService? calibration = null,
                INotificationService? notifications = null, string? templateOrigin = null, ICameraService? camera = null,
                IPolarAlignService? polarAlign = null, ITelescopeService? telescope = null, (Guid Id, JsonElement Body)? otherPlan = null) {
            factory ??= HeadlessSequencerFactory.WithDefaults();
            var deserializer = new SequenceBodyDeserializer(factory);
            var fake = new FakeSequenceService(id, body, templateOrigin, otherPlan);
            var told = ws is null ? null : new RunEventLog(ws);
            var svc = new SequencerService(deserializer, ws: told, sequencesResolver: () => fake, checkpoint: null,
                frames: frames, unattendedShutdown: unattendedShutdown,
                profileStore: profileStore, calibrationResolver: () => calibration, notifications: notifications,
                cameraResolver: () => camera, polarAlignResolver: () => polarAlign, telescopeServiceResolver: () => telescope);
            if (told is not null) {
                EventLogs.Add(svc, told);
            }
            return svc;
        }

        /// <summary>The event log of each service whose test looks at the events, for the waits below.</summary>
        private static readonly System.Runtime.CompilerServices.ConditionalWeakTable<SequencerService, RunEventLog> EventLogs = new();

        private static Task ToldAsync(SequencerService svc, Guid id) =>
            EventLogs.TryGetValue(svc, out var told) ? told.ToldAsync(svc, id) : Task.CompletedTask;

        [Test]
        public async Task A_run_started_over_an_open_polar_align_ends_that_routine_before_its_first_instruction() {
            var id = Guid.NewGuid();
            var polar = new Mock<IPolarAlignService>();
            polar.SetupGet(p => p.IsActive).Returns(true);
            SequenceRunState? stateAtStop = null;
            SequencerService? svc = null;
            polar.Setup(p => p.StopForSequenceAsync(It.IsAny<CancellationToken>()))
                .Returns(async () => {
                    stateAtStop = (await svc!.GetRunStateAsync(id, CancellationToken.None))?.State;
                    return PlaceholderEquipmentHelpers.Accepted("polar-align.stop", null);
                });
            svc = BuildService(id, BuildBody(c => c.Items.Add(new WaitForTimeSpan { Time = 0 })), polarAlign: polar.Object);

            await svc.StartAsync(id, StartReq, null, CancellationToken.None);
            Assert.That((await WaitForTerminalAsync(svc, id))!.State, Is.EqualTo(SequenceRunState.Completed));

            polar.Verify(p => p.StopForSequenceAsync(It.IsAny<CancellationToken>()), Times.Once);
            Assert.That(stateAtStop, Is.Not.EqualTo(SequenceRunState.Running), "stopped before the first instruction runs");
        }

        [Test]
        public async Task The_status_line_says_that_a_light_waits_for_the_cooler_and_then_that_it_is_taken() {
            var imaging = new Mock<OpenAstroAra.Sequencer.Connections.IImagingRole>();
            var release = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
            var exposure = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
            const string waiting = "Waiting for the camera to cool to -10 °C again";
            var asks = 0;
            imaging.Setup(m => m.WaitForColdSensor("LIGHT", It.IsAny<CancellationToken>(), It.IsAny<IProgress<ApplicationStatus>?>()))
                .Returns(async (string _, CancellationToken _, IProgress<ApplicationStatus>? progress) => {
                    var first = ++asks == 1;
                    progress!.Report(new ApplicationStatus { Source = CameraService.ColdSensorWaitSource, Status = first ? waiting : string.Empty });
                    if (first) {
                        await release.Task;
                    }
                    return first;
                });
            imaging.Setup(m => m.CaptureImage(It.IsAny<OpenAstroAra.Equipment.Model.CaptureSequence>(), It.IsAny<CancellationToken>(), It.IsAny<IProgress<ApplicationStatus>?>(), It.IsAny<string>()))
                .Returns(exposure.Task);
            var camera = new Mock<OpenAstroAra.Sequencer.Connections.ICameraRole>();
            camera.Setup(c => c.GetReading()).Returns(new OpenAstroAra.Sequencer.Connections.CameraReading(true));
            var factory = HeadlessSequencerFactory.WithDefaults(camera: camera.Object, imaging: imaging.Object);
            var id = Guid.NewGuid();
            var svc = BuildService(id, BuildBody(c => c.Items.Add(
                new OpenAstroAra.Sequencer.SequenceItem.Imaging.TakeExposure(camera.Object, imaging.Object) { ExposureTime = 300 }), factory), factory: factory);
            async Task<string?> LineAsync(string expected) {
                string? line = null;
                for (var i = 0; i < 250 && line != expected; i++) {
                    await Task.Delay(20);
                    line = (await svc.GetRunStateAsync(id, CancellationToken.None))?.CurrentInstructionDescription;
                }
                return line;
            }

            await svc.StartAsync(id, StartReq, null, CancellationToken.None);
            Assert.That(await LineAsync(waiting), Is.EqualTo(waiting));
            await Task.Delay(1200); // the live-status poll reads the running item once a second
            Assert.That((await svc.GetRunStateAsync(id, CancellationToken.None))!.CurrentInstructionDescription, Is.EqualTo(waiting), "and keeps saying it");

            release.SetResult();
            Assert.That(await LineAsync("Exposure 300 s LIGHT"), Is.EqualTo("Exposure 300 s LIGHT"));
            exposure.SetResult();
            Assert.That((await WaitForTerminalAsync(svc, id))!.State, Is.EqualTo(SequenceRunState.Completed));
        }

        [Test]
        public async Task A_run_started_with_no_polar_align_open_leaves_the_routine_alone() {
            var id = Guid.NewGuid();
            var polar = new Mock<IPolarAlignService>();
            polar.SetupGet(p => p.IsActive).Returns(false);
            var svc = BuildService(id, BuildBody(c => c.Items.Add(new WaitForTimeSpan { Time = 0 })), polarAlign: polar.Object);

            await svc.StartAsync(id, StartReq, null, CancellationToken.None);
            await WaitForTerminalAsync(svc, id);

            polar.Verify(p => p.StopForSequenceAsync(It.IsAny<CancellationToken>()), Times.Never);
        }

        [Test]
        public async Task A_run_reports_its_end_only_after_its_last_frames_are_saved() {
            // Background frame saves: the run's last frames are still being written when the engine
            // returns; sequence.complete (and the session end) wait for them.
            var id = Guid.NewGuid();
            var ws = new RecordingWsBroadcaster();
            var saves = new TaskCompletionSource<int>(TaskCreationOptions.RunContinuationsAsynchronously);
            var camera = new Mock<ICameraService>();
            camera.Setup(c => c.FinishPendingSavesAsync()).Returns(saves.Task);
            var svc = BuildService(id, BuildBody(c => c.Items.Add(new WaitForTimeSpan { Time = 0 })), ws: ws, camera: camera.Object);

            await svc.StartAsync(id, StartReq, null, CancellationToken.None);
            for (var i = 0; i < 250 && camera.Invocations.Count == 0; i++) {
                await Task.Delay(20);
            }
            camera.Verify(c => c.FinishPendingSavesAsync(), Times.Once);
            await Task.Delay(300);
            Assert.That(ws.Events, Does.Not.Contain("sequence.complete"), "the run waits for its frames");

            saves.SetResult(0);
            await WaitForEventAsync(ws, "sequence.complete");
            Assert.That((await WaitForTerminalAsync(svc, id))!.State, Is.EqualTo(SequenceRunState.Completed));
        }

        [Test]
        public async Task A_stalled_drive_does_not_keep_a_run_from_ending() {
            var id = Guid.NewGuid();
            var ws = new RecordingWsBroadcaster();
            var camera = new Mock<ICameraService>();
            camera.Setup(c => c.FinishPendingSavesAsync()).Returns(new TaskCompletionSource<int>().Task); // never lands
            var svc = BuildService(id, BuildBody(c => c.Items.Add(new WaitForTimeSpan { Time = 0 })), ws: ws, camera: camera.Object);
            svc.PendingSavesWait = TimeSpan.FromMilliseconds(200);

            await svc.StartAsync(id, StartReq, null, CancellationToken.None);
            await WaitForEventAsync(ws, "sequence.complete");
            Assert.That((await WaitForTerminalAsync(svc, id))!.State, Is.EqualTo(SequenceRunState.Completed));
        }

        [Test]
        public async Task A_stopped_run_waits_only_briefly_for_its_last_frames() {
            // Stop, Abort or daemon shutdown: the drain is short so shutdown fits systemd's stop timeout.
            var id = Guid.NewGuid();
            var ws = new RecordingWsBroadcaster();
            var camera = new Mock<ICameraService>();
            camera.Setup(c => c.FinishPendingSavesAsync()).Returns(new TaskCompletionSource<int>().Task); // never lands
            var svc = BuildService(id, BuildBody(c => c.Items.Add(new WaitForTimeSpan { Time = 30 })), ws: ws, camera: camera.Object);
            svc.PendingSavesWait = TimeSpan.FromMinutes(10);
            svc.StoppedRunSavesWait = TimeSpan.FromMilliseconds(200);

            await svc.StartAsync(id, StartReq, null, CancellationToken.None);
            await WaitForStateAsync(svc, id, SequenceRunState.Running);
            await svc.AbortAsync(id, null, CancellationToken.None);
            Assert.That((await WaitForTerminalAsync(svc, id))!.State, Is.EqualTo(SequenceRunState.Stopped));
        }

        [Test]
        public async Task Frames_dropped_after_the_run_stopped_waiting_are_still_reported() {
            var id = Guid.NewGuid();
            var ws = new RecordingWsBroadcaster();
            var finishing = new TaskCompletionSource<int>(TaskCreationOptions.RunContinuationsAsynchronously);
            var camera = new Mock<ICameraService>();
            camera.Setup(c => c.FinishPendingSavesAsync()).Returns(finishing.Task);
            var notifications = new Mock<INotificationService>();
            var svc = BuildService(id, BuildBody(c => c.Items.Add(new WaitForTimeSpan { Time = 0 })), ws: ws,
                notifications: notifications.Object, camera: camera.Object);
            svc.PendingSavesWait = TimeSpan.FromMilliseconds(200);

            await svc.StartAsync(id, StartReq, null, CancellationToken.None);
            await WaitForEventAsync(ws, "sequence.complete");
            finishing.SetResult(1); // the stalled drive finally gave up on one frame
            for (var i = 0; i < 100 && notifications.Invocations.Count == 0; i++) {
                await Task.Delay(20);
            }
            notifications.Verify(n => n.CreateAsync(It.Is<NotificationDto>(d => d.Title == "A frame couldn't be saved"), It.IsAny<CancellationToken>()), Times.Once);
        }

        [Test]
        public async Task Frames_dropped_at_the_end_of_a_run_are_reported_to_the_user() {
            var id = Guid.NewGuid();
            var ws = new RecordingWsBroadcaster();
            var camera = new Mock<ICameraService>();
            camera.Setup(c => c.FinishPendingSavesAsync()).ReturnsAsync(2);
            var notifications = new Mock<INotificationService>();
            var svc = BuildService(id, BuildBody(c => c.Items.Add(new WaitForTimeSpan { Time = 0 })), ws: ws,
                notifications: notifications.Object, camera: camera.Object);

            await svc.StartAsync(id, StartReq, null, CancellationToken.None);
            await WaitForEventAsync(ws, "sequence.complete");
            notifications.Verify(n => n.CreateAsync(It.Is<NotificationDto>(d =>
                d.Severity == NotificationSeverity.Warning && d.Title == "2 frames couldn't be saved"), It.IsAny<CancellationToken>()), Times.Once);
        }

        private static Mock<IProfileStore> ProfileWithCaptureDefault(string token) {
            var store = new Mock<IProfileStore>();
            store.Setup(p => p.GetSafetyPolicies()).Returns(new SafetyPoliciesDto(
                OnUnsafe: "pause_and_park", AutoResumeWhenSafe: true, ResumeDelayMin: 10,
                MeridianFlipAuto: true, MeridianPauseMin: 2, MeridianRecenter: true, MeridianRecalGuider: false,
                OnAltitudeLimit: "pause", ParkIfNoMoreTargets: true, OnGuiderLost: "pause_and_retry",
                GuiderRetryTimeoutSec: 60, SkipTargetIfRecoveryFails: false,
                CalibrationCaptureDefault: token));
            return store;
        }

        private static async Task WaitForEventAsync(RecordingWsBroadcaster ws, string type) {
            for (var i = 0; i < 100; i++) {
                if (ws.Events.Contains(type)) return;
                await Task.Delay(50);
            }
            Assert.That(ws.Events, Does.Contain(type));
        }

        private static async Task<SequenceRunStateDto?> WaitForTerminalAsync(SequencerService svc, Guid id) {
            for (var i = 0; i < 250; i++) { // up to ~5s
                var s = await svc.GetRunStateAsync(id, CancellationToken.None);
                if (s is not null && s.State is SequenceRunState.Completed or SequenceRunState.Failed or SequenceRunState.Stopped) {
                    await ToldAsync(svc, id);
                    return s;
                }
                await Task.Delay(20);
            }
            return await svc.GetRunStateAsync(id, CancellationToken.None);
        }

        private static async Task WaitForStateAsync(SequencerService svc, Guid id, SequenceRunState target) {
            SequenceRunStateDto? s = null;
            for (var i = 0; i < 250; i++) { // up to ~5s
                s = await svc.GetRunStateAsync(id, CancellationToken.None);
                if (s is not null && s.State == target) {
                    await ToldAsync(svc, id);
                    return;
                }
                await Task.Delay(20);
            }
            // #1244 — a missed transition fails here, where it happened, not three asserts later.
            Assert.Fail($"run never reached {target} (last seen {s?.State.ToString() ?? "no run"})");
        }

        /// <summary>#1244 — Running is reported before instruction 0 has started, and "before
        /// instruction 0" is itself a §38 boundary: a pause requested that early suspends with
        /// nothing completed. The pause tests want the first instruction IN FLIGHT, so they wait
        /// for the live status to report it as the running leaf (polled every
        /// <see cref="SequencerService.LiveStatusPollInterval"/>) before pausing.</summary>
        private static async Task WaitForInstructionInFlightAsync(SequencerService svc, Guid id, int index) {
            SequenceRunStateDto? s = null;
            for (var i = 0; i < 250; i++) { // up to ~5s
                s = await svc.GetRunStateAsync(id, CancellationToken.None);
                if (s is { State: SequenceRunState.Running } && s.CurrentInstructionIndex == index) return;
                await Task.Delay(20);
            }
            Assert.Fail($"instruction {index} never went in flight (state {s?.State.ToString() ?? "no run"}, index {s?.CurrentInstructionIndex?.ToString(System.Globalization.CultureInfo.InvariantCulture) ?? "null"})");
        }

        [Test]
        public async Task Active_run_ids_name_a_running_or_paused_run_and_nothing_once_it_ends() {
            var id = Guid.NewGuid();
            var svc = BuildService(id, BuildBody(c => {
                c.Items.Add(new WaitForTimeSpan { Time = 2 });
            }));
            Assert.That(await svc.ActiveRunIdsAsync(CancellationToken.None), Is.Empty, "nothing started yet");

            await svc.StartAsync(id, StartReq, null, CancellationToken.None);
            await WaitForInstructionInFlightAsync(svc, id, 0);
            Assert.That(await svc.ActiveRunIdsAsync(CancellationToken.None), Is.EqualTo(new[] { id }));

            await svc.PauseAsync(id, null, CancellationToken.None);
            Assert.That(await svc.ActiveRunIdsAsync(CancellationToken.None), Is.EqualTo(new[] { id }), "a paused run is still a run in progress");

            await svc.ResumeAsync(id, null, null, CancellationToken.None);
            await WaitForTerminalAsync(svc, id);
            Assert.That(await svc.ActiveRunIdsAsync(CancellationToken.None), Is.Empty, "a finished run is retained for its state but is not active");
        }

        [Test]
        public async Task Unfinished_run_ids_name_a_running_or_paused_run_until_it_is_terminal() {
            var id = Guid.NewGuid();
            var svc = BuildService(id, BuildBody(c => {
                c.Items.Add(new WaitForTimeSpan { Time = 2 });
            }));
            Assert.That(await svc.UnfinishedRunIdsAsync(CancellationToken.None), Is.Empty, "nothing started yet");

            await svc.StartAsync(id, StartReq, null, CancellationToken.None);
            await WaitForInstructionInFlightAsync(svc, id, 0);
            await svc.PauseAsync(id, null, CancellationToken.None);
            Assert.That(await svc.UnfinishedRunIdsAsync(CancellationToken.None), Is.EqualTo(new[] { id }), "a paused run holds a restart");

            await svc.ResumeAsync(id, null, null, CancellationToken.None);
            await WaitForTerminalAsync(svc, id);
            Assert.That(await svc.UnfinishedRunIdsAsync(CancellationToken.None), Is.Empty);
        }

        [Test]
        public async Task Unfinished_run_ids_name_an_aborting_run_until_it_is_terminal() {
            // The run stays Aborting while its last frames drain; a restart must wait for that too.
            var id = Guid.NewGuid();
            var saves = new TaskCompletionSource<int>(TaskCreationOptions.RunContinuationsAsynchronously);
            var camera = new Mock<ICameraService>();
            camera.Setup(c => c.FinishPendingSavesAsync()).Returns(saves.Task);
            var svc = BuildService(id, BuildBody(c => c.Items.Add(new WaitForTimeSpan { Time = 30 })), camera: camera.Object);
            svc.StoppedRunSavesWait = TimeSpan.FromMinutes(10);

            await svc.StartAsync(id, StartReq, null, CancellationToken.None);
            await WaitForStateAsync(svc, id, SequenceRunState.Running);
            await svc.AbortAsync(id, null, CancellationToken.None);
            for (var i = 0; i < 250 && camera.Invocations.Count == 0; i++) {
                await Task.Delay(20);
            }
            camera.Verify(c => c.FinishPendingSavesAsync(), Times.Once);
            Assert.That(await svc.ActiveRunIdsAsync(CancellationToken.None), Is.Empty, "the run is Aborting");
            Assert.That(await svc.UnfinishedRunIdsAsync(CancellationToken.None), Is.EqualTo(new[] { id }), "an aborting run holds a restart");
            Assert.That(svc.HasUnfinishedRun, Is.True, "#2141 — the Session's reading on the register counts it too");

            saves.SetResult(0);
            await WaitForTerminalAsync(svc, id);
            Assert.That(await svc.UnfinishedRunIdsAsync(CancellationToken.None), Is.Empty);
            Assert.That(svc.HasUnfinishedRun, Is.False);
        }

        [Test]
        public async Task Progress_frames_carry_the_current_instructions_description() {
            // Rig night 2026-10-18: the camera cooled for 4.7 min and the Run tab read "Run started"
            // throughout, because the description was only on GET /state, which the client re-reads
            // on lifecycle events alone. A step that reports no frames must still describe itself.
            var id = Guid.NewGuid();
            var ws = new RecordingWsBroadcaster();
            var svc = BuildService(id, BuildBody(c => {
                c.Items.Add(new WaitForTimeSpan { Time = 2 });
            }), ws: ws);

            await svc.StartAsync(id, StartReq, null, CancellationToken.None);
            await WaitForTerminalAsync(svc, id);

            var progress = ws.Records.Where(e => e.Type == "sequence.progress").ToList();
            Assert.That(progress, Is.Not.Empty, "the live-status poll publishes while the wait runs");
            var described = progress.Where(e => e.Payload.TryGetProperty("current_instruction_description", out var d)
                                                && d.ValueKind == JsonValueKind.String && d.GetString()!.Length > 0).ToList();
            Assert.That(described, Is.Not.Empty, "the running wait is described on the wire, not only on GET /state");
            Assert.That(progress.All(e => e.Payload.TryGetProperty("frames_captured", out _)), Is.True, "the frames filed ride every frame");
            Assert.That(progress.All(e => e.Payload.TryGetProperty("current_target_name", out _)), Is.True, "the target rides every frame (null before a target)");
        }

        [Test]
        public async Task Progress_frames_carry_the_plans_own_count_and_the_block_it_runs() {
            // #1875 — a client re-reads the plan route when either changes, so both ride every frame:
            // the plan's loop counts summed (not the session's frames, 0 here) and the entry holding
            // the running leaf, which keeps a target-less block (Flats) named.
            var id = Guid.NewGuid();
            var ws = new RecordingWsBroadcaster();
            var svc = BuildService(id, BuildBody(c => {
                var block = new SequentialContainer { Name = "Block A" };
                // The first loop is done at once; the second runs ~3 s, so the 1 s live-status poll
                // publishes frames while it runs, with one loop counted.
                foreach (var (row, seconds) in new[] { ("L Imaging", 0), ("R Imaging", 3) }) {
                    var loop = new SequentialContainer { Name = row };
                    loop.Add(new LoopCondition { Iterations = 1 });
                    loop.Add(new WaitForTimeSpan { Time = seconds });
                    block.Add(loop);
                }
                c.Add(block);
            }), ws: ws);

            await svc.StartAsync(id, StartReq, null, CancellationToken.None);
            await WaitForTerminalAsync(svc, id);

            var progress = ws.Records.Where(e => e.Type == "sequence.progress").ToList();
            Assert.That(progress.All(e => e.Payload.TryGetProperty("plan_frames_done", out _) && e.Payload.TryGetProperty("current_block_name", out _)),
                Is.True, "both scalars ride every frame");
            Assert.That(progress.Any(e => e.Payload.GetProperty("current_block_name").GetString() == "Block A"
                                          && e.Payload.GetProperty("plan_frames_done").GetInt32() == 1), Is.True,
                "mid-run: the block holding the running leaf is named, and the first loop's completed iteration is counted (frames_captured is 0)");
            Assert.That((await svc.GetRunStateAsync(id, CancellationToken.None))!.PlanFramesDone, Is.EqualTo(2), "a finished run keeps its last counts");
        }

        [Test]
        public async Task Progress_frames_carry_how_far_the_current_instruction_has_got() {
            // A step that reports a fraction (cooling, a wait, autofocus) shows a bar in Simple Mode's
            // status pill; the wait reports elapsed / total through CoreUtil.Wait.
            var id = Guid.NewGuid();
            var ws = new RecordingWsBroadcaster();
            var svc = BuildService(id, BuildBody(c => {
                c.Items.Add(new WaitForTimeSpan { Time = 2 });
            }), ws: ws);

            await svc.StartAsync(id, StartReq, null, CancellationToken.None);
            await WaitForTerminalAsync(svc, id);

            var fractions = ws.Records.Where(e => e.Type == "sequence.progress")
                .Select(e => e.Payload.TryGetProperty("current_instruction_progress", out var p) && p.ValueKind == JsonValueKind.Number
                    ? p.GetDouble() : (double?)null)
                .Where(f => f is not null).Select(f => f!.Value).ToList();
            Assert.That(fractions, Is.Not.Empty, "the wait's fraction rides the progress frames");
            Assert.That(fractions, Has.All.InRange(0.0, 1.0));
        }

        [Test]
        public void A_progress_report_gives_a_fraction_only_when_the_instruction_reports_one() {
            Assert.That(SequencerService.ProgressOf(new ApplicationStatus { Progress = 0.4 }), Is.EqualTo(0.4).Within(1e-9));
            Assert.That(SequencerService.ProgressOf(new ApplicationStatus { Progress = 30, MaxProgress = 60 }), Is.EqualTo(0.5).Within(1e-9));
            Assert.That(SequencerService.ProgressOf(new ApplicationStatus { Progress = 1.7 }), Is.EqualTo(1.0), "clamped");
            Assert.That(SequencerService.ProgressOf(new ApplicationStatus { Status = "Slewing" }), Is.Null, "no fraction reported");
        }

        [Test]
        public async Task Run_state_and_progress_frames_carry_the_sequencers_estimated_seconds() {
            // #1068 — the wiring, not the estimator: the DTO and the WS payloads must actually
            // carry the numbers (delete the EstimatedSeconds() calls and this fails).
            var id = Guid.NewGuid();
            var ws = new RecordingWsBroadcaster();
            var svc = BuildService(id, BuildBody(c => {
                c.Items.Add(new Annotation { Name = "note" }); // no own estimate -> nominal 15 s
                c.Items.Add(new WaitForTimeSpan { Time = 0 });
            }), ws: ws);

            await svc.StartAsync(id, StartReq, null, CancellationToken.None);
            var state = await WaitForTerminalAsync(svc, id);

            Assert.That(state, Is.Not.Null);
            Assert.That(state!.EstimatedTotalSeconds, Is.Not.Null.And.GreaterThan(0), "the DTO carries the sequencer's total");
            Assert.That(state.EstimatedRemainingSeconds, Is.EqualTo(0), "a completed run has nothing left");
            var frames = ws.Records.Where(e => e.Type == "sequence.progress" || e.Type == "sequence.complete").ToList();
            Assert.That(frames, Is.Not.Empty);
            Assert.That(frames.All(e => e.Payload.TryGetProperty("estimated_total_seconds", out _)
                                        && e.Payload.TryGetProperty("estimated_remaining_seconds", out _)),
                Is.True, "every run-lifecycle frame carries both estimate fields");
            Assert.That(frames.Last().Payload.GetProperty("estimated_remaining_seconds").GetDouble(), Is.EqualTo(0));
            // The worker's finally releases the tree (SetRoot(null)) after the terminal state is
            // observable; the retained estimate must survive that. Give the finally time to run.
            await Task.Delay(500);
            var later = await svc.GetRunStateAsync(id, CancellationToken.None);
            Assert.That(later!.EstimatedTotalSeconds, Is.EqualTo(state.EstimatedTotalSeconds),
                "the final estimate is retained after the run tree is released");
        }

        [Test]
        public async Task The_estimate_cache_is_refreshed_by_leaf_status_changes_not_only_by_its_ttl() {
            // #1080 — with the TTL pushed out to an hour, the tree-version bump in UpdateProgress
            // is the only thing that can refresh the cached pair: the progress frames must still
            // count down as leaves finish (dropping the bump makes every frame report the initial
            // remaining figure), and the terminal frame must reach 0 through the State setter's bump.
            var id = Guid.NewGuid();
            var ws = new RecordingWsBroadcaster();
            var svc = BuildService(id, BuildBody(c => {
                // Four 0.5 s waits: CoreUtil.Wait reports every 100 ms, so even a loaded runner
                // whose CoalescingAsyncPublisher collapses most reports still publishes at least
                // one frame after the first leaf finishes.
                c.Items.Add(new WaitForTimeSpan { Time = 0.5 });
                c.Items.Add(new WaitForTimeSpan { Time = 0.5 });
                c.Items.Add(new WaitForTimeSpan { Time = 0.5 });
                c.Items.Add(new WaitForTimeSpan { Time = 0.5 });
            }), ws: ws);
            svc.EstimateCacheTtlMsForTests = 3_600_000;

            await svc.StartAsync(id, StartReq, null, CancellationToken.None);
            var state = await WaitForTerminalAsync(svc, id);
            Assert.That(state, Is.Not.Null);

            var progress = ws.Records
                .Where(e => e.Type == "sequence.progress")
                .Select(e => e.Payload.GetProperty("estimated_remaining_seconds").GetDouble())
                .ToList();
            Assert.That(progress, Is.Not.Empty);
            Assert.That(progress, Is.Ordered.Descending, "a cached estimate never goes back up");
            // The terminal frame is refreshed by the State setter's bump regardless, so the mid-run
            // countdown is asserted on the progress frames alone: without the UpdateProgress bump
            // every one of them reports the initial 2 s.
            Assert.That(progress.Distinct().Count(), Is.GreaterThanOrEqualTo(2), "progress frames counted down as leaves finished, not served from the cache for the whole TTL");
            var complete = ws.Records.Single(e => e.Type == "sequence.complete");
            Assert.That(complete.Payload.GetProperty("estimated_remaining_seconds").GetDouble(), Is.EqualTo(0), "the terminal frame walks fresh");
        }

        [Test]
        public async Task A_failed_instruction_emits_one_instruction_failed_event_before_the_terminal() {
            var id = Guid.NewGuid();
            var ws = new RecordingWsBroadcaster();
            // ExternalScript with a nonexistent command fails its leaf (SequenceEntityFailedException
            // -> FAILED) while the default ContinueOnError behavior lets the run finish.
            var svc = BuildService(id, BuildBody(c => {
                c.Items.Add(new Annotation { Name = "before" });
                c.Items.Add(new ExternalScript { Name = "Broken script", Script = "/definitely/not/a/real/command-xyz" });
                c.Items.Add(new Annotation { Name = "after" });
            }), ws: ws);

            await svc.StartAsync(id, StartReq, null, CancellationToken.None);
            var state = await WaitForTerminalAsync(svc, id);

            Assert.That(state, Is.Not.Null);
            Assert.That(state!.State, Is.EqualTo(SequenceRunState.Completed),
                "ContinueOnError: one failed instruction does not fail the run");
            var records = ws.Records.ToList();
            var failed = records.Where(e => e.Type == "sequence.instruction_failed").ToList();
            Assert.That(failed, Has.Count.EqualTo(1), "exactly one event per failed leaf, no duplicates from tick + final scans");
            Assert.That(failed[0].Payload.GetProperty("failed_instruction_index").GetInt32(), Is.EqualTo(1));
            // #1068 — the failure frame carries the estimate fields too (delete them in
            // EmitInstructionFailedAsync and this fails).
            Assert.That(failed[0].Payload.TryGetProperty("estimated_total_seconds", out _), Is.True);
            Assert.That(failed[0].Payload.TryGetProperty("estimated_remaining_seconds", out _), Is.True);
            // The headless factory maps the unregistered ExternalScript to UnknownSequenceItem,
            // whose Name is the original serialized type token — a realistic FAILED leaf (an
            // imported sequence carrying an instruction this daemon doesn't know).
            Assert.That(failed[0].Payload.GetProperty("failed_instruction_name").GetString(), Does.Contain("ExternalScript"));
            var types = records.Select(e => e.Type).ToList();
            Assert.That(types.IndexOf("sequence.instruction_failed"), Is.LessThan(types.IndexOf("sequence.complete")),
                "the instruction failure is published before the run's terminal event");
        }

        [Test]
        public async Task A_looped_instruction_that_fails_every_iteration_reports_each_failure() {
            var id = Guid.NewGuid();
            var ws = new RecordingWsBroadcaster();
            // A repeat-2 container around a failing leaf: the loop resets the leaf
            // (FAILED -> CREATED) and re-runs it, and BOTH failures must reach the feed.
            var svc = BuildService(id, BuildBody(c => {
                var loop = new SequentialContainer { Name = "repeat" };
                loop.Conditions.Add(new OpenAstroAra.Sequencer.Conditions.LoopCondition { Iterations = 2 });
                loop.Items.Add(new ExternalScript { Name = "Broken script", Script = "/definitely/not/a/real/command-xyz" });
                c.Items.Add(loop);
            }), ws: ws);

            await svc.StartAsync(id, StartReq, null, CancellationToken.None);
            await WaitForTerminalAsync(svc, id);

            var failed = ws.Records.Where(e => e.Type == "sequence.instruction_failed").ToList();
            Assert.That(failed, Has.Count.EqualTo(2), "one event per failure OCCURRENCE, not per leaf per run");
            Assert.That(failed.Select(e => e.Payload.GetProperty("failed_instruction_index").GetInt32()),
                Is.All.EqualTo(0), "same leaf both times");
        }

        [Test]
        public async Task A_retried_instruction_that_exhausts_its_attempts_reports_one_failure() {
            var id = Guid.NewGuid();
            var ws = new RecordingWsBroadcaster();
            // Attempts = 2: both attempts throw inside Execute(), so the per-attempt
            // FailureEvent raises arrive with the leaf still RUNNING (not occurrences —
            // a retry may yet succeed). Only the exhausted-attempts FAILED transition
            // is an occurrence, and the engine raises exactly once for it.
            var factory = HeadlessSequencerFactory.WithDefaults();
            factory.Items.Add(new AlwaysThrowingItem());
            var svc = BuildService(id, BuildBody(c => {
                c.Items.Add(new AlwaysThrowingItem { Name = "Flaky hardware", Attempts = 2 });
            }, factory), ws: ws, factory: factory);

            await svc.StartAsync(id, StartReq, null, CancellationToken.None);
            var state = await WaitForTerminalAsync(svc, id);

            Assert.That(state!.State, Is.EqualTo(SequenceRunState.Completed),
                "ContinueOnError: the exhausted instruction does not fail the run");
            var failed = ws.Records.Where(e => e.Type == "sequence.instruction_failed").ToList();
            Assert.That(failed, Has.Count.EqualTo(1),
                "one occurrence: N failed attempts collapse into the single FAILED transition");
            Assert.That(failed[0].Payload.GetProperty("failed_instruction_index").GetInt32(), Is.EqualTo(0));
        }

        [Test]
        public async Task A_failed_leaf_in_a_parallel_container_reports_exactly_once() {
            var id = Guid.NewGuid();
            var ws = new RecordingWsBroadcaster();
            // ParallelStrategy runs both leaves concurrently — the round-3 review
            // scenario where a dual reporting channel (status scan + failure event)
            // could double-report the failing leaf while its sibling still ticks.
            // The single raise-per-FAILED-transition channel emits exactly once.
            var svc = BuildService(id, BuildBody(c => {
                var par = new ParallelContainer { Name = "parallel" };
                par.Items.Add(new WaitForTimeSpan { Time = 1 });
                par.Items.Add(new ExternalScript { Name = "Broken script", Script = "/definitely/not/a/real/command-xyz" });
                c.Items.Add(par);
            }), ws: ws);

            await svc.StartAsync(id, StartReq, null, CancellationToken.None);
            await WaitForTerminalAsync(svc, id);

            var failed = ws.Records.Where(e => e.Type == "sequence.instruction_failed").ToList();
            Assert.That(failed, Has.Count.EqualTo(1), "exactly one event for the one failed leaf");
            Assert.That(failed[0].Payload.GetProperty("failed_instruction_index").GetInt32(), Is.EqualTo(1),
                "the failing leaf, not its concurrently-running sibling");
        }

        [Test]
        public async Task A_clean_run_emits_no_instruction_failed_events() {
            var id = Guid.NewGuid();
            var ws = new RecordingWsBroadcaster();
            var svc = BuildService(id, BuildBody(c => {
                c.Items.Add(new Annotation { Name = "note" });
                c.Items.Add(new WaitForTimeSpan { Time = 0 });
            }), ws: ws);

            await svc.StartAsync(id, StartReq, null, CancellationToken.None);
            await WaitForTerminalAsync(svc, id);

            Assert.That(ws.Events, Does.Not.Contain("sequence.instruction_failed"));
        }

        [Test]
        public async Task Runs_empty_sequence_to_completion() {
            var id = Guid.NewGuid();
            var svc = BuildService(id, BuildBody());
            await svc.StartAsync(id, StartReq, null, CancellationToken.None);
            var state = await WaitForTerminalAsync(svc, id);
            Assert.That(state, Is.Not.Null);
            Assert.That(state!.State, Is.EqualTo(SequenceRunState.Completed));
        }

        [Test]
        public async Task Runs_sequence_with_no_equipment_instructions_to_completion() {
            var id = Guid.NewGuid();
            var svc = BuildService(id, BuildBody(c => {
                c.Items.Add(new Annotation { Name = "note" });
                c.Items.Add(new WaitForTimeSpan { Time = 0 });
            }));
            await svc.StartAsync(id, StartReq, null, CancellationToken.None);
            var state = await WaitForTerminalAsync(svc, id);
            Assert.That(state!.State, Is.EqualTo(SequenceRunState.Completed));
        }

        [Test]
        public void CountTerminalLeaves_counts_disabled_as_done() {
            // A DISABLED leaf never runs (SequentialStrategy only picks CREATED), so
            // it stays DISABLED — it must count as "done" or a successful run with a
            // disabled instruction would report instructions_completed < instructions_total.
            var leaves = new List<ISequenceItem> {
                new Annotation { Status = SequenceEntityStatus.FINISHED },
                new Annotation { Status = SequenceEntityStatus.DISABLED },
                new Annotation { Status = SequenceEntityStatus.SKIPPED },
                new Annotation { Status = SequenceEntityStatus.CREATED },
                new Annotation { Status = SequenceEntityStatus.RUNNING },
            };
            // FINISHED + DISABLED + SKIPPED = 3 done; CREATED + RUNNING are not.
            Assert.That(SequencerService.CountTerminalLeaves(leaves), Is.EqualTo(3));
            Assert.That(SequencerService.RunningLeafIndex(leaves), Is.EqualTo(4));
        }

        [Test]
        public async Task Completed_run_reports_all_instructions_done() {
            var id = Guid.NewGuid();
            var svc = BuildService(id, BuildBody(c => {
                c.Items.Add(new Annotation { Name = "a" });
                c.Items.Add(new WaitForTimeSpan { Time = 0 });
                c.Items.Add(new Annotation { Name = "b" });
            }));
            await svc.StartAsync(id, StartReq, null, CancellationToken.None);
            var state = await WaitForTerminalAsync(svc, id);
            Assert.That(state!.State, Is.EqualTo(SequenceRunState.Completed));
            Assert.That(state.InstructionsTotal, Is.EqualTo(3), "3 leaf instructions");
            Assert.That(state.InstructionsCompleted, Is.EqualTo(3), "all completed");
            Assert.That(state.CurrentInstructionIndex, Is.Null, "nothing running at completion");
        }

        [Test]
        public async Task Run_owns_a_capture_session_from_before_execution_to_terminal() {
            // §40/§50 — the run opens its own catalog session, executes inside its
            // ambient scope (probed at each WS emit: terminal events fire inside
            // the scope, session.ended after it), and ends it on completion.
            var id = Guid.NewGuid();
            var sid = Guid.NewGuid();
            var frames = new Mock<IFrameRepository>();
            frames.Setup(f => f.CreateRunSessionAsync(It.IsAny<CancellationToken>())).ReturnsAsync(sid);
            var scopeAtEvent = new System.Collections.Concurrent.ConcurrentDictionary<string, Guid?>();
            var ws = new Mock<IWsBroadcaster>();
            ws.Setup(b => b.PublishAsync(It.IsAny<OpenAstroAra.Server.Contracts.WsEvents.WsEvent>(), It.IsAny<JsonElement>(), It.IsAny<CancellationToken>()))
              .Returns<OpenAstroAra.Server.Contracts.WsEvents.WsEvent, JsonElement, CancellationToken>((type, _, _) => {
                  scopeAtEvent.TryAdd(type, CaptureSessionScope.Current);
                  return Task.CompletedTask;
              });

            var svc = BuildService(id, BuildBody(c => c.Items.Add(new Annotation { Name = "note" })),
                ws: ws.Object, frames: frames.Object);
            await svc.StartAsync(id, StartReq, null, CancellationToken.None);
            var state = await WaitForTerminalAsync(svc, id);
            Assert.That(state!.State, Is.EqualTo(SequenceRunState.Completed));
            for (var i = 0; i < 250 && !scopeAtEvent.ContainsKey("session.ended"); i++) { // up to ~5s
                await Task.Delay(20); // the session ends after the run's own last event
            }

            frames.Verify(f => f.CreateRunSessionAsync(It.IsAny<CancellationToken>()), Times.Once);
            frames.Verify(f => f.EndSessionAsync(sid, It.IsAny<CancellationToken>()), Times.Once);
            Assert.That(scopeAtEvent.Keys, Does.Contain("session.started"));
            Assert.That(scopeAtEvent.Keys, Does.Contain("session.ended"));
            Assert.That(scopeAtEvent["sequence.complete"], Is.EqualTo(sid),
                "execution (and its terminal emit) runs inside the run's session scope");
            Assert.That(scopeAtEvent["session.ended"], Is.Null,
                "the scope is exited before the session is closed");
            Assert.That(CaptureSessionScope.Current, Is.Null, "nothing leaks to the test flow");
        }

        [Test]
        public async Task A_run_that_is_over_reports_every_frame_it_filed() {
            // The last frame is filed after the live status was last read: a run of three frames reported two.
            var id = Guid.NewGuid();
            var sid = Guid.NewGuid();
            var frames = new Mock<IFrameRepository>();
            frames.Setup(f => f.CreateRunSessionAsync(It.IsAny<CancellationToken>())).ReturnsAsync(sid);
            frames.Setup(f => f.CountSessionFramesAsync(sid, It.IsAny<CancellationToken>())).ReturnsAsync(3);

            var svc = BuildService(id, BuildBody(c => c.Items.Add(new Annotation { Name = "note" })), frames: frames.Object);
            await svc.StartAsync(id, StartReq, null, CancellationToken.None);

            Assert.That((await WaitForTerminalAsync(svc, id))!.FramesCaptured, Is.EqualTo(3));
        }

        [Test]
        public async Task Catalog_failure_never_blocks_the_run() {
            var id = Guid.NewGuid();
            var frames = new Mock<IFrameRepository>();
            frames.Setup(f => f.CreateRunSessionAsync(It.IsAny<CancellationToken>()))
                .ThrowsAsync(new InvalidOperationException("catalog db locked"));

            var svc = BuildService(id, BuildBody(c => c.Items.Add(new Annotation { Name = "note" })),
                frames: frames.Object);
            await svc.StartAsync(id, StartReq, null, CancellationToken.None);
            var state = await WaitForTerminalAsync(svc, id);

            Assert.That(state!.State, Is.EqualTo(SequenceRunState.Completed),
                "a sessions-table fault must not fail imaging");
            frames.Verify(f => f.EndSessionAsync(It.IsAny<Guid>(), It.IsAny<CancellationToken>()), Times.Never,
                "no session was opened, none may be ended");
        }

        [Test]
        public async Task Missing_body_fails_the_run() {
            var id = Guid.NewGuid();
            var svc = BuildService(id, body: null);
            await svc.StartAsync(id, StartReq, null, CancellationToken.None);
            // Body load + the Failed transition happen on the worker now, so wait
            // for the terminal state rather than reading immediately.
            var state = await WaitForTerminalAsync(svc, id);
            Assert.That(state!.State, Is.EqualTo(SequenceRunState.Failed));
        }

        [Test]
        public async Task GetRunState_is_null_before_any_start() {
            var id = Guid.NewGuid();
            var svc = BuildService(id, BuildBody());
            Assert.That(await svc.GetRunStateAsync(id, CancellationToken.None), Is.Null);
        }

        [Test]
        public async Task Concurrent_starts_yield_a_single_coherent_run() {
            // Fire many simultaneous starts for the same id. The atomic slot
            // reservation must let exactly one win; the run resolves to a single
            // coherent terminal state with no exception/corruption from the race.
            var id = Guid.NewGuid();
            var svc = BuildService(id, BuildBody());
            var starts = Enumerable.Range(0, 8)
                .Select(_ => svc.StartAsync(id, StartReq, null, CancellationToken.None))
                .ToArray();
            await Task.WhenAll(starts);
            var state = await WaitForTerminalAsync(svc, id);
            Assert.That(state!.State, Is.EqualTo(SequenceRunState.Completed));
        }

        [Test]
        public async Task Second_start_while_running_is_idempotent_same_run() {
            // A second start for an already-running id must NOT spawn a second
            // worker — the run id stays the same (the atomic reservation keeps the
            // live run).
            var id = Guid.NewGuid();
            var svc = BuildService(id, BuildBody(c => c.Items.Add(new WaitForTimeSpan { Time = 30 })));
            await svc.StartAsync(id, StartReq, null, CancellationToken.None);
            await WaitForStateAsync(svc, id, SequenceRunState.Running);
            var firstRunId = (await svc.GetRunStateAsync(id, CancellationToken.None))!.RunId;
            await svc.StartAsync(id, StartReq, null, CancellationToken.None);
            var secondRunId = (await svc.GetRunStateAsync(id, CancellationToken.None))!.RunId;
            Assert.That(secondRunId, Is.EqualTo(firstRunId));
            await svc.AbortAsync(id, null, CancellationToken.None); // clean up the long run
        }

        [Test]
        public async Task Skip_current_skips_the_running_item_and_advances() {
            // §38 — the only item is a 30s wait; skipping the current item cancels it so the run
            // completes well within that wait (proving SkipCurrentRunningItems reaches the run).
            var id = Guid.NewGuid();
            var svc = BuildService(id, BuildBody(c => c.Items.Add(new WaitForTimeSpan { Time = 30 })));
            await svc.StartAsync(id, StartReq, null, CancellationToken.None);
            await WaitForStateAsync(svc, id, SequenceRunState.Running);

            // Poll-skip until the run terminates rather than sleeping a fixed interval and
            // skipping once: until the 30s wait leaf has registered as a running item, skip
            // is a harmless no-op, so retrying absorbs scheduler starvation on a busy CI host
            // without ever waiting out the full 30s wait. Each skip is idempotent (no-op on a
            // terminal run), so over-calling is safe.
            SequenceRunStateDto? state = null;
            for (var i = 0; i < 250; i++) { // up to ~5s
                await svc.SkipAsync(id, null, CancellationToken.None);
                state = await svc.GetRunStateAsync(id, CancellationToken.None);
                if (state is not null && state.State is SequenceRunState.Completed or SequenceRunState.Failed or SequenceRunState.Stopped) {
                    break;
                }
                await Task.Delay(20);
            }
            Assert.That(state!.State, Is.EqualTo(SequenceRunState.Completed),
                "skipping the running 30s wait should let the run finish promptly");
        }

        [Test]
        public async Task Skip_on_unknown_run_is_an_accepted_noop() {
            var id = Guid.NewGuid();
            var svc = BuildService(id, BuildBody());
            Assert.That(await svc.SkipAsync(id, null, CancellationToken.None), Is.Not.Null);
        }

        [Test]
        public async Task Max_runtime_cap_stops_a_run_gracefully_with_a_notification() {
            // §37.5 — the runtime-cap watchdog: a run past the profile's ceiling is
            // stopped via the user-stop path (terminal state Stopped, not Failed)
            // and posts one Warning notification. The test seams shrink the
            // minutes-scale cap to milliseconds.
            var id = Guid.NewGuid();
            var profile = new Mock<IProfileStore>();
            profile.Setup(p => p.GetSiteSettings()).Returns(new SiteSettingsDto(
                SiteName: "s", LatitudeDeg: 0, LongitudeDeg: 0, ElevationM: 0, TimeZone: "UTC",
                UseCustomHorizon: false, DefaultHorizonAltitudeDeg: 0, BortleClass: 4,
                TypicalSeeingArcsec: 2, TwilightDefinition: "astronomical",
                MaxSequenceRuntimeMin: 1));
            var notifications = new Mock<INotificationService>();
            var svc = BuildService(id, BuildBody(c => c.Items.Add(new WaitForTimeSpan { Time = 30 })),
                profileStore: profile.Object, notifications: notifications.Object);
            svc.RuntimeCapPollInterval = TimeSpan.FromMilliseconds(50);
            svc.RuntimeCapOverrideForTests = TimeSpan.FromMilliseconds(100);

            await svc.StartAsync(id, StartReq, null, CancellationToken.None);
            var state = await WaitForTerminalAsync(svc, id);

            Assert.That(state!.State, Is.EqualTo(SequenceRunState.Stopped),
                "a capped run stops gracefully — never Failed");
            notifications.Verify(n => n.CreateAsync(
                It.Is<NotificationDto>(d => d.Title.Contains("max runtime")),
                It.IsAny<CancellationToken>()), Times.Once);
        }

        [Test]
        public async Task No_cap_means_the_watchdog_never_touches_the_run() {
            // Cap 0 (the default) = no limit: the watchdog ticks but never stops
            // anything, and a short run completes normally.
            var id = Guid.NewGuid();
            var profile = new Mock<IProfileStore>();
            profile.Setup(p => p.GetSiteSettings()).Returns(new SiteSettingsDto(
                SiteName: "s", LatitudeDeg: 0, LongitudeDeg: 0, ElevationM: 0, TimeZone: "UTC",
                UseCustomHorizon: false, DefaultHorizonAltitudeDeg: 0, BortleClass: 4,
                TypicalSeeingArcsec: 2, TwilightDefinition: "astronomical"));
            var notifications = new Mock<INotificationService>();
            var svc = BuildService(id, BuildBody(c => c.Items.Add(new Annotation { Name = "quick" })),
                profileStore: profile.Object, notifications: notifications.Object);
            svc.RuntimeCapPollInterval = TimeSpan.FromMilliseconds(20);

            await svc.StartAsync(id, StartReq, null, CancellationToken.None);
            var state = await WaitForTerminalAsync(svc, id);

            Assert.That(state!.State, Is.EqualTo(SequenceRunState.Completed));
            notifications.Verify(n => n.CreateAsync(It.IsAny<NotificationDto>(), It.IsAny<CancellationToken>()),
                Times.Never);
        }

        [Test]
        public async Task Host_shutdown_stops_live_runs() {
            // On daemon shutdown (IHostedService.StopAsync), in-flight runs must be
            // cancelled rather than abandoned mid-execution.
            var id = Guid.NewGuid();
            var svc = BuildService(id, BuildBody(c => c.Items.Add(new WaitForTimeSpan { Time = 30 })));
            await svc.StartAsync(id, StartReq, null, CancellationToken.None);
            await WaitForStateAsync(svc, id, SequenceRunState.Running);
            await ((IHostedService)svc).StopAsync(CancellationToken.None);
            var state = await WaitForTerminalAsync(svc, id);
            Assert.That(state!.State, Is.EqualTo(SequenceRunState.Stopped));
        }

        [Test]
        public async Task Abort_during_run_stops_the_sequence() {
            // A long wait keeps the run in Running long enough to abort it; the
            // run must end as Stopped (not mis-reported Completed — guards the
            // abort-state-vs-worker race).
            var id = Guid.NewGuid();
            var svc = BuildService(id, BuildBody(c => c.Items.Add(new WaitForTimeSpan { Time = 30 })));
            await svc.StartAsync(id, StartReq, null, CancellationToken.None);
            await WaitForStateAsync(svc, id, SequenceRunState.Running); // deterministic, not a fixed sleep
            await svc.AbortAsync(id, null, CancellationToken.None);
            var state = await WaitForTerminalAsync(svc, id);
            Assert.That(state!.State, Is.EqualTo(SequenceRunState.Stopped));
        }

        [Test]
        public async Task AbortActiveRunsAsync_halts_the_running_sequence_and_counts_only_real_aborts() {
            // §29 hard-stop path: a running sequence is aborted and counted once; a re-entrant call (the disk
            // oscillating back to Critical) finds it already Aborting/terminal and counts nothing.
            var id = Guid.NewGuid();
            var svc = BuildService(id, BuildBody(c => c.Items.Add(new WaitForTimeSpan { Time = 30 })));
            await svc.StartAsync(id, StartReq, null, CancellationToken.None);
            await WaitForStateAsync(svc, id, SequenceRunState.Running);

            var aborted = await svc.AbortActiveRunsAsync(CancellationToken.None);
            Assert.That(aborted, Is.EqualTo(1));

            var second = await svc.AbortActiveRunsAsync(CancellationToken.None);
            Assert.That(second, Is.EqualTo(0), "an already-aborting/terminal run is not re-counted");

            var state = await WaitForTerminalAsync(svc, id);
            Assert.That(state!.State, Is.EqualTo(SequenceRunState.Stopped));
        }

        [Test]
        public async Task Completed_run_emits_started_then_complete_WS_events() {
            var id = Guid.NewGuid();
            var ws = new RecordingWsBroadcaster();
            var svc = BuildService(id, BuildBody(), ws);
            await svc.StartAsync(id, StartReq, null, CancellationToken.None);
            await WaitForTerminalAsync(svc, id);
            Assert.That(ws.Events, Does.Contain("sequence.started"));
            Assert.That(ws.Events, Does.Contain("sequence.complete"));
            Assert.That(ws.Events, Does.Not.Contain("sequence.aborted"));
            Assert.That(ws.Events, Does.Not.Contain("sequence.stopped"));
        }

        // A plan queued before dark starts with a wait that can be hours long.
        private static WaitForTime WaitAnHour() {
            var wait = (WaitForTime)HeadlessSequencerFactory.WithDefaults().Items.OfType<WaitForTime>().First().Clone();
            var at = DateTime.Now.AddHours(1);
            wait.Hours = at.Hour;
            wait.Minutes = at.Minute;
            return wait;
        }

        [Test]
        public async Task Pause_lands_during_a_long_wait_for_a_time_and_resume_goes_back_to_waiting() {
            var id = Guid.NewGuid();
            var ws = new RecordingWsBroadcaster();
            var svc = BuildService(id, BuildBody(c => {
                c.Items.Add(WaitAnHour());
                c.Items.Add(new Annotation { Name = "after-the-wait" });
            }), ws);
            await svc.StartAsync(id, StartReq, null, CancellationToken.None);
            await WaitForInstructionInFlightAsync(svc, id, 0);

            await svc.PauseAsync(id, null, CancellationToken.None);
            await WaitForStateAsync(svc, id, SequenceRunState.Paused);
            Assert.That(ws.Events, Does.Contain("sequence.paused"));

            Assert.That(svc.LastUserResumeUtc, Is.Null);
            await svc.ResumeAsync(id, null, null, CancellationToken.None);
            Assert.That(svc.LastUserResumeUtc, Is.EqualTo(DateTimeOffset.UtcNow).Within(TimeSpan.FromSeconds(10)), "the fault counter starts afresh from here");
            await WaitForStateAsync(svc, id, SequenceRunState.Running);
            await Task.Delay(300);
            var state = await svc.GetRunStateAsync(id, CancellationToken.None);
            Assert.That(state!.State, Is.EqualTo(SequenceRunState.Running), "still waiting for its time");
            Assert.That(state.InstructionsCompleted, Is.Zero, "the wait did not end because of the pause");

            await svc.AbortAsync(id, null, CancellationToken.None);
        }

        private static (SequencerService Service, Guid Id, Mock<OpenAstroAra.Sequencer.Connections.IImagingRole> Imaging, TaskCompletionSource Frame) ExposingRun(
                IWsBroadcaster? ws = null, double exposureSeconds = 1, Mock<OpenAstroAra.Equipment.Interfaces.Mediator.ITelescopeMediator>? flipTelescope = null) {
            var camera = new Mock<OpenAstroAra.Sequencer.Connections.ICameraRole>();
            camera.Setup(c => c.GetReading()).Returns(new OpenAstroAra.Sequencer.Connections.CameraReading(true));
            var frame = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
            var imaging = new Mock<OpenAstroAra.Sequencer.Connections.IImagingRole>();
            imaging.Setup(m => m.CaptureImage(It.IsAny<OpenAstroAra.Equipment.Model.CaptureSequence>(), It.IsAny<CancellationToken>(),
                    It.IsAny<IProgress<OpenAstroAra.Core.Model.ApplicationStatus>>(), It.IsAny<string>())).Returns(frame.Task);
            var factory = HeadlessSequencerFactory.WithDefaults(camera: camera.Object, imaging: imaging.Object, telescopeMediator: flipTelescope?.Object);
            var id = Guid.NewGuid();
            var exposure = (OpenAstroAra.Sequencer.SequenceItem.Imaging.TakeExposure)factory.Items
                .OfType<OpenAstroAra.Sequencer.SequenceItem.Imaging.TakeExposure>().First().Clone();
            exposure.ExposureTime = exposureSeconds;
            var svc = BuildService(id, BuildBody(c => {
                if (flipTelescope is not null) {
                    c.Triggers.Add(new OpenAstroAra.Sequencer.Trigger.MeridianFlip.MeridianFlipTrigger(new HeadlessProfileService(), flipTelescope.Object,
                        new Mock<OpenAstroAra.Sequencer.Trigger.MeridianFlip.IMeridianFlipExecutor>().Object));
                    c.Items.Add((ISequenceItem)exposure.Clone()); // the run outlasts the flip, the next item does not
                }
                c.Items.Add(exposure);
                c.Items.Add(new Annotation { Name = "never reached" });
            }, factory), ws: ws, factory: factory);
            return (svc, id, imaging, frame);
        }

        [Test]
        public async Task Progress_frames_carry_the_flip_and_stop_after_frame() {
            var ws = new RecordingWsBroadcaster();
            var (svc, id, imaging, frame) = ExposingRun(ws, exposureSeconds: 3600, flipTelescope: TelescopeWithFlipIn(2));
            await svc.StartAsync(id, StartReq, null, CancellationToken.None);
            await WaitForInstructionInFlightAsync(svc, id, 0);

            await svc.StopAfterFrameAsync(id, null, CancellationToken.None);
            // A camera reports while it exposes, and that report carries the armed stop. Land the frame only once
            // its progress frame is out: a report posted after the frame can reach the pool after the run seals its
            // progress (#648) and is dropped, and then no frame carries the flag.
            for (var i = 0; i < 500 && !imaging.Invocations.Any(v => v.Method.Name == "CaptureImage"); i++) {
                await Task.Delay(10);
            }
            var camera = (IProgress<ApplicationStatus>)imaging.Invocations.Last(v => v.Method.Name == "CaptureImage").Arguments[2]!;
            camera.Report(new ApplicationStatus { Status = "Exposing" });
            for (var i = 0; i < 500 && !ws.Records.Any(e => e.Type == "sequence.progress" && e.Payload.GetProperty("stop_after_frame").GetBoolean()); i++) {
                await Task.Delay(10);
            }
            frame.SetResult();
            await WaitForTerminalAsync(svc, id);

            var progress = ws.Records.Where(e => e.Type == "sequence.progress").Select(e => e.Payload).ToList();
            Assert.That(progress.Any(p => p.GetProperty("stop_after_frame").GetBoolean()), Is.True, "the armed stop reaches the wire");
            var flip = progress.Select(p => p.GetProperty("meridian_flip")).First(f => f.ValueKind == JsonValueKind.Object);
            Assert.That(flip.GetProperty("state").GetString(), Is.EqualTo(MeridianFlipStates.DueAt));
            Assert.That(flip.GetProperty("expected_utc").ValueKind, Is.EqualTo(JsonValueKind.String));
            Assert.That(flip.TryGetProperty("target", out _), Is.True);
        }

        [Test]
        public async Task Stop_after_frame_files_the_exposure_then_ends_stopped() {
            var (svc, id, _, frame) = ExposingRun();
            await svc.StartAsync(id, StartReq, null, CancellationToken.None);
            await WaitForInstructionInFlightAsync(svc, id, 0);

            await svc.StopAfterFrameAsync(id, null, CancellationToken.None);
            await Task.Delay(200);
            var during = await svc.GetRunStateAsync(id, CancellationToken.None);
            Assert.That(during!.State, Is.EqualTo(SequenceRunState.Running), "the exposure in progress is not lost");
            Assert.That(during.StopAfterFrame, Is.True);

            frame.SetResult();
            var done = await WaitForTerminalAsync(svc, id);
            Assert.That(done!.State, Is.EqualTo(SequenceRunState.Stopped));
            Assert.That(done.InstructionsCompleted, Is.EqualTo(1), "the frame finished and the next instruction never ran");
        }

        /// <summary>The camera service aborts a cancelled exposure and saves nothing (CameraService.TryAbortQuietly).</summary>
        private static void AbortableCapture(Mock<OpenAstroAra.Sequencer.Connections.IImagingRole> imaging,
                TaskCompletionSource frame) =>
            imaging.Setup(m => m.CaptureImage(It.IsAny<OpenAstroAra.Equipment.Model.CaptureSequence>(), It.IsAny<CancellationToken>(),
                    It.IsAny<IProgress<OpenAstroAra.Core.Model.ApplicationStatus>>(), It.IsAny<string>()))
                .Returns((OpenAstroAra.Equipment.Model.CaptureSequence _, CancellationToken token, IProgress<OpenAstroAra.Core.Model.ApplicationStatus> _, string _) =>
                    frame.Task.WaitAsync(token));

        private static async Task<CancellationToken> CaptureTokenAsync(Mock<OpenAstroAra.Sequencer.Connections.IImagingRole> imaging, int calls = 1) {
            for (var i = 0; i < 500 && imaging.Invocations.Count(v => v.Method.Name == "CaptureImage") < calls; i++) {
                await Task.Delay(10);
            }
            Assert.That(imaging.Invocations.Count(v => v.Method.Name == "CaptureImage"), Is.GreaterThanOrEqualTo(calls), "the camera was asked for the frame");
            return (CancellationToken)imaging.Invocations.Last(v => v.Method.Name == "CaptureImage").Arguments[1]!;
        }

        [Test]
        public async Task A_user_pause_stops_the_frame_in_progress_and_resume_takes_it_again() {
            // #2172 — Pause during a long light stops the camera at once; the frame is not counted, and Resume takes it again.
            var (svc, id, imaging, frame) = ExposingRun(exposureSeconds: 299);
            AbortableCapture(imaging, frame);
            await svc.StartAsync(id, StartReq, null, CancellationToken.None);
            await WaitForInstructionInFlightAsync(svc, id, 0);
            var capture = await CaptureTokenAsync(imaging);

            await svc.PauseAsync(id, null, CancellationToken.None);

            Assert.That(capture.IsCancellationRequested, Is.True, "the exposure in progress is stopped, not left to run its 299 s");
            Assert.That((svc.PauseInterruptsFrame(id), svc.PauseInterruptsEveryExposure(id)), Is.EqualTo((true, true)));
            await WaitForStateAsync(svc, id, SequenceRunState.Paused);
            var paused = await svc.GetRunStateAsync(id, CancellationToken.None);
            Assert.That(paused!.InstructionsCompleted, Is.Zero, "the stopped frame is not counted");

            await svc.ResumeAsync(id, new SequenceResumeRequestDto(Recenter: false, Refocus: false), null, CancellationToken.None);
            await CaptureTokenAsync(imaging, calls: 2);
            frame.SetResult();
            var done = await WaitForTerminalAsync(svc, id);
            Assert.That(done!.State, Is.EqualTo(SequenceRunState.Completed));
            Assert.That(imaging.Invocations.Count(v => v.Method.Name == "CaptureImage"), Is.EqualTo(2), "taken again once");
            Assert.That(done.InstructionsCompleted, Is.EqualTo(2), "the frame counted once, then the note after it");
        }

        [Test]
        public async Task Pause_after_frame_lets_the_frame_finish_then_pauses() {
            // #2172 — "Pause after this frame": the exposure in progress is filed and counted, then the run holds.
            var (svc, id, imaging, frame) = ExposingRun(exposureSeconds: 299);
            await svc.StartAsync(id, StartReq, null, CancellationToken.None);
            await WaitForInstructionInFlightAsync(svc, id, 0);
            var capture = await CaptureTokenAsync(imaging);

            await svc.PauseAsync(id, afterFrame: true, null, CancellationToken.None);
            await Task.Delay(200);
            var during = await svc.GetRunStateAsync(id, CancellationToken.None);
            Assert.That((during!.State, capture.IsCancellationRequested), Is.EqualTo((SequenceRunState.Running, false)), "the exposure in progress is not lost");

            frame.SetResult();
            await WaitForStateAsync(svc, id, SequenceRunState.Paused);
            var paused = await svc.GetRunStateAsync(id, CancellationToken.None);
            Assert.That(paused!.InstructionsCompleted, Is.EqualTo(1), "the frame was filed before the pause");
            await svc.AbortAsync(id, null, CancellationToken.None);
            await WaitForTerminalAsync(svc, id);
        }

        [Test]
        public async Task A_pause_now_overrides_a_pending_stop_after_frame_and_holds_the_run() {
            // #2172 — Stop after frame is waiting on the exposure, then the person presses Pause: the frame stops
            // and the run holds Paused instead of ending.
            var (svc, id, imaging, frame) = ExposingRun(exposureSeconds: 299);
            AbortableCapture(imaging, frame);
            await svc.StartAsync(id, StartReq, null, CancellationToken.None);
            await WaitForInstructionInFlightAsync(svc, id, 0);
            await CaptureTokenAsync(imaging);

            await svc.StopAfterFrameAsync(id, null, CancellationToken.None);
            await svc.PauseAsync(id, null, CancellationToken.None);

            await WaitForStateAsync(svc, id, SequenceRunState.Paused);
            var paused = await svc.GetRunStateAsync(id, CancellationToken.None);
            Assert.That(paused!.StopAfterFrame, Is.False, "the stop after frame gave way to the pause");
            await svc.AbortAsync(id, null, CancellationToken.None);
            await WaitForTerminalAsync(svc, id);
        }

        [Test]
        public async Task Stop_after_frame_with_no_exposure_in_progress_stops_now() {
            var id = Guid.NewGuid();
            var svc = BuildService(id, BuildBody(c => c.Items.Add(new WaitForTimeSpan { Time = 60 })));
            await svc.StartAsync(id, StartReq, null, CancellationToken.None);
            await WaitForInstructionInFlightAsync(svc, id, 0);

            await svc.StopAfterFrameAsync(id, null, CancellationToken.None);

            Assert.That((await WaitForTerminalAsync(svc, id))!.State, Is.EqualTo(SequenceRunState.Stopped));
        }

        [Test]
        public async Task A_pause_stops_the_wait_in_progress_and_resume_runs_it_again_then_completes() {
            // §38 pause, since 2026-11-11: a user's pause stops the instruction in
            // progress (a 2 s wait here; only a frame or a flip finishes first), the
            // run suspends, reports Paused and emits sequence.paused. Resume runs the
            // wait again, emits sequence.resumed, and the run completes.
            var id = Guid.NewGuid();
            var ws = new RecordingWsBroadcaster();
            var svc = BuildService(id, BuildBody(c => {
                c.Items.Add(new WaitForTimeSpan { Time = 2 });
                c.Items.Add(new Annotation { Name = "after-pause" });
            }), ws);
            await svc.StartAsync(id, StartReq, null, CancellationToken.None);
            await WaitForInstructionInFlightAsync(svc, id, 0); // #1244 — the 2 s wait must be running before the pause

            await svc.PauseAsync(id, null, CancellationToken.None);
            // Paused is reported only when the engine actually suspends, never on
            // the mere request.
            await WaitForStateAsync(svc, id, SequenceRunState.Paused);
            var paused = await svc.GetRunStateAsync(id, CancellationToken.None);
            Assert.That(paused!.State, Is.EqualTo(SequenceRunState.Paused));
            Assert.That(paused.InstructionsCompleted, Is.Zero, "the pause stopped the wait; it did not run it out");
            Assert.That(ws.Events, Does.Contain("sequence.paused"));

            // Suspended means suspended: the run must still be Paused after a beat.
            await Task.Delay(200);
            Assert.That((await svc.GetRunStateAsync(id, CancellationToken.None))!.State, Is.EqualTo(SequenceRunState.Paused));

            await svc.ResumeAsync(id, null, null, CancellationToken.None);
            var state = await WaitForTerminalAsync(svc, id);
            Assert.That(state!.State, Is.EqualTo(SequenceRunState.Completed));
            Assert.That(state.InstructionsCompleted, Is.EqualTo(2), "the wait ran again, then the instruction after it");
            Assert.That(ws.Events, Does.Contain("sequence.resumed"));
        }

        [Test]
        public async Task Start_with_ask_default_emits_the_auto_flats_prompt() {
            var id = Guid.NewGuid();
            var ws = new RecordingWsBroadcaster();
            var svc = BuildService(id, BuildBody(c => c.Items.Add(new Annotation { Name = "one" })), ws,
                profileStore: ProfileWithCaptureDefault("ask").Object);
            await svc.StartAsync(id, StartReq, null, CancellationToken.None);
            await WaitForEventAsync(ws, "sequence.auto_flats_prompt");
        }

        [TestCase("calibration:matching-flats")]
        [TestCase("calibration:dark-library")]
        public async Task A_generated_calibration_run_never_asks_to_capture_calibration(string origin) {
            // Retaking flats for an earlier night: the flats run itself has no lights to calibrate.
            var id = Guid.NewGuid();
            var ws = new RecordingWsBroadcaster();
            var svc = BuildService(id, BuildBody(c => c.Items.Add(new Annotation { Name = "one" })), ws,
                profileStore: ProfileWithCaptureDefault("ask").Object, templateOrigin: origin);
            await svc.StartAsync(id, StartReq, null, CancellationToken.None);
            await WaitForTerminalAsync(svc, id);
            await Task.Delay(200); // the announcement rides a background task
            Assert.That(ws.Events, Does.Contain("sequence.complete"));
            Assert.That(ws.Events, Does.Not.Contain("sequence.auto_flats_prompt"));
            Assert.That(ws.Events, Does.Not.Contain("sequence.auto_flats_decided"));
        }

        [Test]
        public async Task Profile_panel_at_end_generates_and_starts_flats_after_completion() {
            // §48.1 end-to-end: the profile default auto-decides (Decided event,
            // source=profile), the run completes with its catalog session, and
            // the §39.5 generator is invoked + the flats run is kicked off.
            var id = Guid.NewGuid();
            var sessionId = Guid.NewGuid();
            var ws = new RecordingWsBroadcaster();
            var frames = new Mock<IFrameRepository>();
            frames.Setup(f => f.CreateRunSessionAsync(It.IsAny<CancellationToken>())).ReturnsAsync(sessionId);
            frames.Setup(f => f.EndSessionAsync(It.IsAny<Guid>(), It.IsAny<CancellationToken>())).Returns(Task.CompletedTask);
            var calibration = new Mock<ICalibrationService>();
            var generated = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
            calibration.Setup(c => c.GenerateMatchingFlatsAsync(sessionId, It.IsAny<MatchingFlatsRequestDto>(), It.IsAny<string?>(), It.IsAny<CancellationToken>()))
                .Callback(() => generated.TrySetResult())
                .ReturnsAsync(new GeneratedFlatSequenceDto(sessionId, Guid.NewGuid(), "Flats — tonight", 30,
                    Array.Empty<GeneratedFlatStepDto>()));
            var notifications = new Mock<INotificationService>();
            notifications.Setup(n => n.CreateAsync(It.IsAny<NotificationDto>(), It.IsAny<CancellationToken>())).Returns(Task.CompletedTask);
            var svc = BuildService(id, BuildBody(c => c.Items.Add(new Annotation { Name = "one" })), ws,
                frames: frames.Object, profileStore: ProfileWithCaptureDefault("panel_at_end").Object,
                calibration: calibration.Object, notifications: notifications.Object);

            await svc.StartAsync(id, StartReq, null, CancellationToken.None);
            await WaitForTerminalAsync(svc, id);

            Assert.That(await Task.WhenAny(generated.Task, Task.Delay(TimeSpan.FromSeconds(10))), Is.SameAs(generated.Task),
                "completion of a panel_at_end run must invoke the §39.5 generator with the run's session");
            calibration.Verify(c => c.GenerateMatchingFlatsAsync(sessionId,
                It.Is<MatchingFlatsRequestDto>(r => r.ReshootAssumedCoverage), It.IsAny<string?>(), It.IsAny<CancellationToken>()),
                Times.Once, "flats the user asked for tonight skip only filters verified at the lights' angle");
            await WaitForEventAsync(ws, "sequence.auto_flats_decided");
            Assert.That(ws.Events, Does.Not.Contain("sequence.auto_flats_prompt"), "a profile default never prompts");
        }

        private static readonly GeneratedFlatStepDto[] OneFilterToShoot = [new("Ha", 30, null, null)];

        [TestCase(false, true, TestName = "Every filter covered: the user hears flats are already covered")]
        [TestCase(true, false, TestName = "No sequence stored for another reason: no covered-flats notice")]
        public async Task The_covered_flats_notice_only_says_what_is_true(bool planHasSteps, bool expectNotice) {
            var id = Guid.NewGuid();
            var sessionId = Guid.NewGuid();
            var frames = new Mock<IFrameRepository>();
            frames.Setup(f => f.CreateRunSessionAsync(It.IsAny<CancellationToken>())).ReturnsAsync(sessionId);
            frames.Setup(f => f.EndSessionAsync(It.IsAny<Guid>(), It.IsAny<CancellationToken>())).Returns(Task.CompletedTask);
            var calibration = new Mock<ICalibrationService>();
            var generated = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
            // No stored sequence either way: a covered plan has no steps, an unwired store has steps but no id.
            calibration.Setup(c => c.GenerateMatchingFlatsAsync(sessionId, It.IsAny<MatchingFlatsRequestDto>(), It.IsAny<string?>(), It.IsAny<CancellationToken>()))
                .Callback(() => generated.TrySetResult())
                .ReturnsAsync(new GeneratedFlatSequenceDto(sessionId, null, "Flats — tonight", planHasSteps ? 30 : 0,
                    planHasSteps ? OneFilterToShoot : Array.Empty<GeneratedFlatStepDto>()));
            var noticed = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
            var notifications = new Mock<INotificationService>();
            notifications.Setup(n => n.CreateAsync(It.IsAny<NotificationDto>(), It.IsAny<CancellationToken>())).Returns(Task.CompletedTask);
            notifications.Setup(n => n.CreateAsync(It.Is<NotificationDto>(d => d.Title == "Tonight's flats are already covered"), It.IsAny<CancellationToken>()))
                .Callback(() => noticed.TrySetResult()).Returns(Task.CompletedTask);
            var svc = BuildService(id, BuildBody(c => c.Items.Add(new Annotation { Name = "one" })), new RecordingWsBroadcaster(),
                frames: frames.Object, profileStore: ProfileWithCaptureDefault("panel_at_end").Object,
                calibration: calibration.Object, notifications: notifications.Object);

            await svc.StartAsync(id, StartReq, null, CancellationToken.None);
            await WaitForTerminalAsync(svc, id);
            Assert.That(await Task.WhenAny(generated.Task, Task.Delay(TimeSpan.FromSeconds(10))), Is.SameAs(generated.Task));
            // The notice rides the same background task, after the plan.
            await Task.WhenAny(noticed.Task, Task.Delay(expectNotice ? TimeSpan.FromSeconds(10) : TimeSpan.FromMilliseconds(200)));

            notifications.Verify(n => n.CreateAsync(It.Is<NotificationDto>(d => d.Title == "Tonight's flats are already covered"), It.IsAny<CancellationToken>()),
                expectNotice ? Times.Once() : Times.Never());
        }

        // What the daemon hears of its sky flats after a night: the notices it posts, and the plan it asked for.
        private sealed class SkyFlatsAfterARun {
            public Guid FlatsId { get; } = Guid.NewGuid();
            /// <summary>Another plan of the user, stored beside the flats.</summary>
            public Guid OtherPlanId { get; } = Guid.NewGuid();
            public SequencerService Service { get; }
            private readonly RecordingWsBroadcaster _ws = new();
            private readonly Guid _sessionId = Guid.NewGuid();
            private readonly List<NotificationDto> _said = [];
            private readonly List<MatchingFlatsRequestDto> _asked = [];

            /// <param name="site">Null: no site is set.</param>
            public SkyFlatsAfterARun((double Latitude, double Longitude)? site, double sunSetting = -9, int frames = 30, JsonElement? body = null, HeadlessSequencerFactory? factory = null, double otherPlanSeconds = 3600,
                    JsonElement? otherPlan = null, UnattendedShutdownService? unattended = null) {
                var profile = ProfileWithCaptureDefault("sky_at_twilight");
                var policies = profile.Object.GetSafetyPolicies() with { SkyFlatSunAltitude = sunSetting };
                profile.Setup(p => p.GetSafetyPolicies()).Returns(policies);
                if (site is { } at) {
                    profile.Setup(p => p.GetSiteSettings()).Returns(new SiteSettingsDto("site", at.Latitude, at.Longitude, 0, "UTC", false, 20, 4, 2.0, "astronomical"));
                }
                var calibration = new Mock<ICalibrationService>();
                calibration.Setup(c => c.GenerateMatchingFlatsAsync(_sessionId, It.IsAny<MatchingFlatsRequestDto>(), It.IsAny<string?>(), It.IsAny<CancellationToken>()))
                    .ReturnsAsync((Guid _, MatchingFlatsRequestDto request, string? _, CancellationToken _) => {
                        _asked.Add(request);
                        return new GeneratedFlatSequenceDto(_sessionId, request.GenerateOnly || frames == 0 ? null : FlatsId, "Flats — tonight", frames, frames == 0 ? [] : OneFilterToShoot);
                    });
                var notifications = new Mock<INotificationService>();
                notifications.Setup(n => n.CreateAsync(It.IsAny<NotificationDto>(), It.IsAny<CancellationToken>()))
                    .Callback<NotificationDto, CancellationToken>((n, _) => { lock (_said) { _said.Add(n); } }).Returns(Task.CompletedTask);
                Service = BuildService(FlatsId, body ?? BuildBody(c => c.Items.Add(new Annotation { Name = "one" })), _ws,
                    profileStore: profile.Object, calibration: calibration.Object, notifications: notifications.Object, factory: factory, unattendedShutdown: unattended,
                    otherPlan: (OtherPlanId, otherPlan ?? BuildBody(c => c.Items.Add(new WaitForTimeSpan { Time = otherPlanSeconds }))));
            }

            public Task TheNightEnds(DateTimeOffset? at = null) => Service.ExecuteAutoFlatsAsync(Guid.NewGuid(), _sessionId, "sky_at_twilight", at);
            public NotificationDto[] Said { get { lock (_said) { return [.. _said]; } } }
            public MatchingFlatsRequestDto Asked => _asked.Single();
            /// <summary>When the flats and the other plan began and ended, in order.</summary>
            public string Told => string.Join(", ", _ws.Records.Where(r => r.Type is "sequence.started" or "sequence.stopped" or "sequence.complete")
                .Select(r => (r.Payload.GetProperty("sequence_id").GetString() == FlatsId.ToString() ? "flats " : "plan ") + r.Type["sequence.".Length..]));
        }

        [TestCase(-5, false, "is running — the telescope moves")]
        [TestCase(-5, true, "waits for the next dawn, then the telescope moves")]
        [TestCase(-20, false, "waits for the next dawn, then the telescope moves")]
        [TestCase(null, false, "waits for the next dawn, then the telescope moves")]
        [TestCase(-0.92, false, "is running — the telescope moves", 5)]
        public async Task The_sky_flats_notice_says_when_the_telescope_will_move_and_that_a_parked_mount_holds_it(double? sunAltitude, bool evening, string when, double sunSetting = -9) {
            var night = new SkyFlatsAfterARun(sunAltitude is { } altitude ? SkyFlatsPlanTest.WhereTheSunIsAt(altitude, evening) : null, sunSetting);

            await night.TheNightEnds();
            await WaitForTerminalAsync(night.Service, night.FlatsId);

            Assert.That(night.Said.Single().Title, Is.EqualTo("Twilight sky flats armed"));
            Assert.That(night.Said.Single().Message, Does.Contain(when + " to the sky-flat position").And.Contain("does not unpark"));
        }

        // The owner's rule: the mount never moves by itself later, when nobody expects it. These flats once waited for the evening.
        [Test]
        public async Task A_night_that_ends_by_day_starts_no_sky_flats_and_says_that_it_is_too_late() {
            var night = new SkyFlatsAfterARun(SkyFlatsPlanTest.WhereTheSunIsAt(20));

            await night.TheNightEnds();

            var notice = night.Said.Single();
            var run = await night.Service.GetRunStateAsync(night.FlatsId, CancellationToken.None);
            Assert.Multiple(() => {
                Assert.That(notice.Title, Is.EqualTo("Too late for twilight flats this morning"));
                Assert.That(notice.Message, Does.Contain("the telescope did not move").And.Contain("from Calibration in the evening"));
                Assert.That((notice.RelatedEntityType, notice.RelatedEntityId), Is.EqualTo(("condition", "flats.sky_too_late")));
                Assert.That(notice.Severity, Is.EqualTo(NotificationSeverity.Warning), "Simple shows nothing less");
                Assert.That(night.Asked.GenerateOnly, Is.True, "no plan is stored that will not run");
                Assert.That(run, Is.Null);
            });
        }

        [Test]
        public async Task A_night_that_ends_by_day_with_all_its_flats_on_file_says_only_that() {
            var night = new SkyFlatsAfterARun(SkyFlatsPlanTest.WhereTheSunIsAt(20), frames: 0);

            await night.TheNightEnds();

            Assert.That(night.Said.Single().Title, Is.EqualTo("Tonight's flats are already covered"));
        }

        [Test]
        public async Task A_polar_night_starts_no_sky_flats_that_would_wait_for_weeks() {
            var night = new SkyFlatsAfterARun((80, 0));

            await night.TheNightEnds(new DateTimeOffset(2026, 12, 21, 6, 0, 0, TimeSpan.Zero));

            Assert.That(night.Said.Single().RelatedEntityId, Is.EqualTo("flats.sky_no_dawn"));
            Assert.That(await night.Service.GetRunStateAsync(night.FlatsId, CancellationToken.None), Is.Null);
        }

        // Longitude 0, so 00:00 UTC is the middle of the night.
        [TestCase(40, "2026-12-21T03:00Z", -9, ExpectedResult = "Ahead", TestName = "The next dawn: in the dark it is ahead")]
        [TestCase(40, "2026-12-21T06:50Z", -9, ExpectedResult = "Now", TestName = "The next dawn: it is now")]
        [TestCase(40, "2026-12-21T17:00Z", -9, ExpectedResult = "Ahead", TestName = "The next dawn: at dusk it is ahead")]
        [TestCase(40, "2026-12-21T09:00Z", -9, ExpectedResult = "SunIsUp", TestName = "The next dawn: over by day")]
        [TestCase(60, "2026-06-21T23:00Z", -9, ExpectedResult = "Ahead", TestName = "The next dawn: ahead before the middle of a night that stays bright")]
        [TestCase(60, "2026-06-21T01:00Z", -9, ExpectedResult = "Now", TestName = "The next dawn: now after the middle of a night that stays bright")]
        [TestCase(70, "2026-06-21T00:00Z", -9, ExpectedResult = "SunIsUp", TestName = "The next dawn: none under the midnight sun")]
        [TestCase(70, "2026-12-21T02:00Z", -9, ExpectedResult = "Ahead", TestName = "The next dawn: a polar night bright enough at noon has one")]
        [TestCase(80, "2026-12-21T02:00Z", -9, ExpectedResult = "None", TestName = "The next dawn: a dark polar night has none")]
        public string The_next_dawn(double latitude, string at, double fromSun) =>
            SequencerService.FindNextDawn(DateTimeOffset.Parse(at, System.Globalization.CultureInfo.InvariantCulture), latitude, 0, fromSun).ToString();

        // The end of the night saw the dawn; by the time the plan looks, the sun is up (a long cooling, or Resume at breakfast).
        [Test]
        public async Task Sky_flats_that_Ara_started_and_that_met_the_sun_end_with_one_notice_and_no_failed_step() {
            TelescopeAltAzSlewTest.RequireAstrometryNatives();
            var profile = new HeadlessProfileService();
            (profile.ActiveProfile.AstrometrySettings.Latitude, profile.ActiveProfile.AstrometrySettings.Longitude) = SkyFlatsPlanTest.WhereTheSunIsAt(20);
            var mount = new Mock<OpenAstroAra.Equipment.Interfaces.Mediator.ITelescopeMediator>();
            mount.Setup(m => m.GetInfo()).Returns(new OpenAstroAra.Equipment.Equipment.MyTelescope.TelescopeInfo { Connected = true, TrackingModes = { OpenAstroAra.Equipment.Interfaces.TrackingMode.Stopped } });
            mount.Setup(m => m.SetTrackingMode(It.IsAny<OpenAstroAra.Equipment.Interfaces.TrackingMode>())).Returns(true);
            var night = new SkyFlatsAfterARun(SkyFlatsPlanTest.WhereTheSunIsAt(-5), factory: HeadlessSequencerFactory.WithDefaults(profileService: profile, telescopeMediator: mount.Object),
                body: CalibrationSequenceBuilder.BuildSkyFlatsBody("Sky flats", [new SkyFlatStepSpec(null, 3, 25000, 10, 50000, 5000, null, null, null)], new SkyFlatEnvelope(-9, 90, 75)));

            await night.TheNightEnds();
            var end = await WaitForTerminalAsync(night.Service, night.FlatsId);

            Assert.Multiple(() => {
                Assert.That(end!.State, Is.EqualTo(SequenceRunState.Completed));
                Assert.That(end.ReasonText, Does.StartWith("Too late for twilight flats this morning."));
                Assert.That(night.Said.Count(n => n.RelatedEntityId == "flats.sky_too_late"), Is.EqualTo(1));
            });
        }

        // A short run ends at dusk, its flats wait all night, and the user starts the main plan: at dawn the flats would turn the
        // telescope away from it.
        [Test]
        public async Task A_plan_that_starts_ends_the_sky_flats_that_Ara_started_before_its_own_first_step() {
            var factory = HeadlessSequencerFactory.WithDefaults();
            factory.Items.Add(new SlowToStopItem());
            var night = new SkyFlatsAfterARun(SkyFlatsPlanTest.WhereTheSunIsAt(-5, evening: true), factory: factory,
                body: BuildBody(c => c.Items.Add(new SlowToStopItem()), factory), otherPlanSeconds: 0);
            await night.TheNightEnds();
            await WaitForInstructionInFlightAsync(night.Service, night.FlatsId, 0);

            await night.Service.StartAsync(night.OtherPlanId, StartReq, null, CancellationToken.None);
            await WaitForTerminalAsync(night.Service, night.OtherPlanId);

            Assert.That(night.Told, Is.EqualTo("flats started, flats stopped, plan started, plan complete"), "the flats let go of the mount and the camera first");
            Assert.That(night.Said.Length, Is.EqualTo(2), "the flats are armed, then canceled");
            Assert.That(night.Said[1].Title, Is.EqualTo("Flats canceled: another plan is running"));
        }

        // Two plans run, and the first one ends: its flats would stop the guiding and the tracking of the other at once.
        [Test]
        public async Task A_night_that_ends_while_another_plan_runs_starts_no_sky_flats_and_says_so() {
            var night = new SkyFlatsAfterARun(SkyFlatsPlanTest.WhereTheSunIsAt(-5));
            await night.Service.StartAsync(night.OtherPlanId, StartReq, null, CancellationToken.None);
            await WaitForStateAsync(night.Service, night.OtherPlanId, SequenceRunState.Running);

            await night.TheNightEnds();

            var notice = night.Said.Single();
            var run = await night.Service.GetRunStateAsync(night.FlatsId, CancellationToken.None);
            var other = await night.Service.GetRunStateAsync(night.OtherPlanId, CancellationToken.None);
            await night.Service.AbortAsync(night.OtherPlanId, null, CancellationToken.None);
            Assert.Multiple(() => {
                Assert.That(run, Is.Null);
                Assert.That(other!.State, Is.EqualTo(SequenceRunState.Running));
                Assert.That(notice.Title, Is.EqualTo("Flats canceled: another plan is running"));
                Assert.That(notice.Message, Is.EqualTo("You can start them from Calibration when the other plan is over."));
                Assert.That((notice.RelatedEntityType, notice.RelatedEntityId), Is.EqualTo(("condition", "flats.sky_other_plan")));
                Assert.That(notice.Severity, Is.EqualTo(NotificationSeverity.Warning), "Simple shows nothing less");
            });
        }

        [Test]
        public async Task A_plan_that_starts_does_not_end_flats_that_a_person_started() {
            var night = new SkyFlatsAfterARun(SkyFlatsPlanTest.WhereTheSunIsAt(-5), body: BuildBody(c => c.Items.Add(new WaitForTimeSpan { Time = 3600 })), otherPlanSeconds: 0);
            await night.Service.StartAsync(night.FlatsId, StartReq, null, CancellationToken.None);
            await WaitForStateAsync(night.Service, night.FlatsId, SequenceRunState.Running);

            var refusal = await Assert.ThrowsAsync<RefusalException>(() => night.Service.StartAsync(night.OtherPlanId, StartReq, null, CancellationToken.None));
            Assert.That(refusal!.Cause, Is.EqualTo(RefusalCatalog.AnotherPlanRunning));

            var flats = await night.Service.GetRunStateAsync(night.FlatsId, CancellationToken.None);
            await night.Service.AbortAsync(night.FlatsId, null, CancellationToken.None);
            Assert.That(flats!.State, Is.EqualTo(SequenceRunState.Running));
            Assert.That(night.Said, Is.Empty);
        }

        [Test]
        public async Task An_aborted_run_never_triggers_end_of_session_flats() {
            var id = Guid.NewGuid();
            var sessionId = Guid.NewGuid();
            var frames = new Mock<IFrameRepository>();
            frames.Setup(f => f.CreateRunSessionAsync(It.IsAny<CancellationToken>())).ReturnsAsync(sessionId);
            frames.Setup(f => f.EndSessionAsync(It.IsAny<Guid>(), It.IsAny<CancellationToken>())).Returns(Task.CompletedTask);
            var calibration = new Mock<ICalibrationService>();
            var svc = BuildService(id, BuildBody(c => c.Items.Add(new WaitForTimeSpan { Time = 3600 })),
                new RecordingWsBroadcaster(), frames: frames.Object,
                profileStore: ProfileWithCaptureDefault("panel_at_end").Object, calibration: calibration.Object);

            await svc.StartAsync(id, StartReq, null, CancellationToken.None);
            await WaitForStateAsync(svc, id, SequenceRunState.Running);
            await svc.AbortAsync(id, null, CancellationToken.None);
            await WaitForTerminalAsync(svc, id);
            await Task.Delay(200);

            calibration.Verify(c => c.GenerateMatchingFlatsAsync(It.IsAny<Guid>(), It.IsAny<MatchingFlatsRequestDto>(), It.IsAny<string?>(), It.IsAny<CancellationToken>()),
                Times.Never, "the user ended the night on their own terms — no auto-flats");
        }

        [Test]
        public async Task ProvideDecision_records_the_choice_and_remember_persists_the_profile() {
            var id = Guid.NewGuid();
            var ws = new RecordingWsBroadcaster();
            var store = ProfileWithCaptureDefault("ask");
            SafetyPoliciesDto? persisted = null;
            store.Setup(p => p.PutSafetyPolicies(It.IsAny<SafetyPoliciesDto>()))
                .Callback<SafetyPoliciesDto>(p => persisted = p);
            var svc = BuildService(id, BuildBody(c => c.Items.Add(new WaitForTimeSpan { Time = 3600 })), ws,
                profileStore: store.Object);
            await svc.StartAsync(id, StartReq, null, CancellationToken.None);
            await WaitForStateAsync(svc, id, SequenceRunState.Running);

            await svc.ProvideDecisionAsync(id, new AutoFlatsDecisionRequestDto("panel_at_end", Remember: true), null, CancellationToken.None);
            await WaitForEventAsync(ws, "sequence.auto_flats_decided");
            Assert.That(persisted?.CalibrationCaptureDefault, Is.EqualTo("panel_at_end"));

            await Assert.ThrowsAsync<ArgumentException>(() =>
                svc.ProvideDecisionAsync(id, new AutoFlatsDecisionRequestDto("do_a_barrel_roll", Remember: false), null, CancellationToken.None));

            await svc.AbortAsync(id, null, CancellationToken.None);
            await WaitForTerminalAsync(svc, id);
        }

        // #2344 — a watch that stopped the mount looks again after each of these: the plan's go-to turns tracking on.
        [Test]
        public async Task A_start_a_persons_Resume_and_a_resume_by_Ara_each_count_as_a_run_set_going() {
            var id = Guid.NewGuid();
            var ws = new RecordingWsBroadcaster();
            var svc = BuildService(id, BuildBody(c => c.Items.Add(WaitAnHour())), ws);
            // Resume sends this event before it opens the gate. A stop of the watch at that moment is lost with the gate, so
            // the Resume may not be counted yet.
            var countedAtResumed = new List<long>();
            ws.OnPublish = type => {
                if (type == "sequence.resumed") {
                    countedAtResumed.Add(svc.RunsSetGoing);
                }
            };
            Assert.That(svc.RunsSetGoing, Is.Zero);
            await svc.StartAsync(id, StartReq, null, CancellationToken.None);
            await WaitForInstructionInFlightAsync(svc, id, 0);
            Assert.That(svc.RunsSetGoing, Is.EqualTo(1), "a start");

            var paused = await svc.PauseActiveRunsAsync(CancellationToken.None);
            await WaitForStateAsync(svc, id, SequenceRunState.Paused);
            Assert.That(svc.RunsSetGoing, Is.EqualTo(1), "a pause is none");
            await svc.ResumeRunsAsync(paused, CancellationToken.None);
            Assert.That(svc.RunsSetGoing, Is.EqualTo(2), "a resume by Ara");

            await svc.PauseAsync(id, null, CancellationToken.None);
            await WaitForStateAsync(svc, id, SequenceRunState.Paused);
            await svc.ResumeAsync(id, null, null, CancellationToken.None);
            Assert.That(svc.RunsSetGoing, Is.EqualTo(3), "a person's Resume");
            Assert.That(countedAtResumed, Is.EqualTo(new long[] { 1, 2 }), "each resume counts after its gate opened");

            await svc.AbortAsync(id, null, CancellationToken.None);
            await WaitForTerminalAsync(svc, id);
            await svc.ResumeAsync(id, null, null, CancellationToken.None);
            Assert.That(svc.RunsSetGoing, Is.EqualTo(3), "a Resume of a run that ended sets nothing going");
            svc.NoteRecenterEnded();
            Assert.That(svc.RunsSetGoing, Is.EqualTo(4), "a re-center turned tracking on");
        }

        [Test]
        public async Task PauseActiveRunsAsync_pauses_the_running_run_and_ResumeRunsAsync_releases_it() {
            // §35 safety bulk pause/resume: PauseActiveRunsAsync arms the gate on the
            // running run and reports its id; ResumeRunsAsync releases exactly that
            // run (same boundary semantics as the user pause above).
            var id = Guid.NewGuid();
            var ws = new RecordingWsBroadcaster();
            var svc = BuildService(id, BuildBody(c => {
                c.Items.Add(new WaitForTimeSpan { Time = 2 });
                c.Items.Add(new Annotation { Name = "after-safety-pause" });
            }), ws);
            await svc.StartAsync(id, StartReq, null, CancellationToken.None);
            await WaitForInstructionInFlightAsync(svc, id, 0); // #1244 — the 2 s wait must be running before the pause

            var pausedIds = await svc.PauseActiveRunsAsync(CancellationToken.None);
            Assert.That(pausedIds, Is.EquivalentTo(new[] { id }));
            await WaitForStateAsync(svc, id, SequenceRunState.Paused);

            // A second bulk pause finds nothing to arm — the run is already Paused,
            // so the safety engine can never "adopt" a pause it didn't create.
            Assert.That(await svc.PauseActiveRunsAsync(CancellationToken.None), Is.Empty);

            var resumed = await svc.ResumeRunsAsync(pausedIds, CancellationToken.None);
            Assert.That(resumed, Is.EqualTo(1));
            var state = await WaitForTerminalAsync(svc, id);
            Assert.That(state!.State, Is.EqualTo(SequenceRunState.Completed));
            Assert.That(ws.Events, Does.Contain("sequence.resumed"));
        }

        [Test]
        public async Task DaemonPausedRunsAsync_counts_a_pending_daemon_pause_and_a_landed_one_but_not_a_released_run() {
            // A plain daemon pause lets an exposure finish. Release the fake camera
            // only after checking pause ownership during the pending state.
            var (svc, id, _, frame) = ExposingRun();
            await svc.StartAsync(id, StartReq, null, CancellationToken.None);
            await WaitForInstructionInFlightAsync(svc, id, 0);

            var paused = await svc.PauseActiveRunsAsync(CancellationToken.None);
            Assert.That(paused, Is.EquivalentTo(new[] { id }));
            Assert.That((await svc.GetRunStateAsync(id, CancellationToken.None))!.State, Is.EqualTo(SequenceRunState.Running), "the exposure holds the boundary");
            Assert.That(await svc.DaemonPausedRunsAsync(paused, CancellationToken.None), Is.EquivalentTo(new[] { id }), "a pending daemon pause is held");

            frame.SetResult();
            await WaitForStateAsync(svc, id, SequenceRunState.Paused);
            Assert.That(await svc.DaemonPausedRunsAsync(paused, CancellationToken.None), Is.EquivalentTo(new[] { id }), "a landed daemon pause is held");
            Assert.That(await svc.DaemonPausedRunsAsync(new[] { Guid.NewGuid() }, CancellationToken.None), Is.Empty, "an unknown run is not");

            Assert.That(await svc.ResumeRunsAsync(paused, CancellationToken.None), Is.EqualTo(1));
            Assert.That(await svc.DaemonPausedRunsAsync(paused, CancellationToken.None), Is.Empty, "a resumed run is nobody's pause");
            var state = await WaitForTerminalAsync(svc, id);
            Assert.That(state!.State, Is.EqualTo(SequenceRunState.Completed));
        }

        [Test]
        public async Task Only_an_adoptable_pause_stops_the_frame_in_progress() {
            // The star-lost pause (adoptable) stops a light on a lost star; a safety or user pause lets it finish.
            // The wait never elapses (600 s) and each pause gets its own run, so no timing or resume race decides the result.
            async Task<(SequencerService Svc, Guid Id)> StartRunAsync() {
                var id = Guid.NewGuid();
                var svc = BuildService(id, BuildBody(c => {
                    c.Items.Add(new WaitForTimeSpan { Time = 600 });
                }), new RecordingWsBroadcaster());
                await svc.StartAsync(id, StartReq, null, CancellationToken.None);
                await WaitForInstructionInFlightAsync(svc, id, 0);
                return (svc, id);
            }

            var (plain, plainId) = await StartRunAsync();
            await plain.PauseActiveRunsAsync(CancellationToken.None);
            Assert.That(plain.PauseInterruptsFrame(plainId), Is.False, "a plain daemon pause lets the frame finish");
            await plain.StopAsync(plainId, null, CancellationToken.None);
            await WaitForTerminalAsync(plain, plainId);

            var (star, starId) = await StartRunAsync();
            await star.PauseActiveRunsAsync(adoptable: true, CancellationToken.None);
            Assert.That(star.PauseInterruptsFrame(starId), Is.True, "the star-lost pause stops the frame");
            await star.StopAsync(starId, null, CancellationToken.None);
            await WaitForTerminalAsync(star, starId);
        }

        [Test]
        public async Task A_guided_link_loss_pause_stops_the_frame_but_no_later_daemon_pause_adopts_it() {
            // #2169 — the guider asks for the frame stop without the star-lost watch's adoptable custody.
            var id = Guid.NewGuid();
            var svc = BuildService(id, BuildBody(c => {
                c.Items.Add(new WaitForTimeSpan { Time = 600 });
            }), new RecordingWsBroadcaster());
            await svc.StartAsync(id, StartReq, null, CancellationToken.None);
            await WaitForInstructionInFlightAsync(svc, id, 0);

            Assert.That(await svc.PauseActiveRunsAsync(adoptable: false, interruptFrames: true, CancellationToken.None), Is.EquivalentTo(new[] { id }));
            Assert.That(svc.PauseInterruptsFrame(id), Is.True, "the guided link-loss pause stops the frame");
            await WaitForStateAsync(svc, id, SequenceRunState.Paused);
            Assert.That(await svc.PauseActiveRunsAsync(CancellationToken.None), Is.Empty, "the pause is not adoptable");

            await svc.StopAsync(id, null, CancellationToken.None);
            await WaitForTerminalAsync(svc, id);
        }

        [Test]
        public async Task A_guided_link_loss_pause_cancels_the_light_capture_in_progress() {
            // #2169 review — through the service to a real TakeExposure: the light's capture is cancelled at once.
            var (svc, id, imaging, _) = ExposingRun(exposureSeconds: 300);
            await svc.StartAsync(id, StartReq, null, CancellationToken.None);
            await WaitForInstructionInFlightAsync(svc, id, 0);
            for (var i = 0; i < 500 && !imaging.Invocations.Any(v => v.Method.Name == "CaptureImage"); i++) {
                await Task.Delay(10);
            }
            var capture = (CancellationToken)imaging.Invocations.Last(v => v.Method.Name == "CaptureImage").Arguments[1]!;
            Assert.That(capture.IsCancellationRequested, Is.False, "precondition: the light is exposing");

            await svc.PauseActiveRunsAsync(adoptable: false, interruptFrames: true, CancellationToken.None);

            Assert.That(capture.IsCancellationRequested, Is.True, "the light's capture is cancelled, not left to finish unguided");
            await svc.AbortAsync(id, null, CancellationToken.None);
            await WaitForTerminalAsync(svc, id);
        }

        // ── 2026-12-03 rig: a mount that stopped tracking holds the run for the user ──

        private const string TrackingText = "The mount stopped tracking. Check the mount, then press Resume.";

        private static async Task<(SequencerService Svc, Guid Id, RecordingWsBroadcaster Ws)> LongWaitRunAsync(ITelescopeService? telescope = null,
                bool lightAfter = false) {
            var id = Guid.NewGuid();
            var ws = new RecordingWsBroadcaster();
            var factory = HeadlessSequencerFactory.WithDefaults();
            var svc = BuildService(id, BuildBody(c => {
                c.Items.Add(new WaitForTimeSpan { Time = 600 });
                if (lightAfter) {
                    c.Items.Add(factory.GetItem<OpenAstroAra.Sequencer.SequenceItem.Imaging.TakeExposure>()); // a LIGHT frame ahead
                }
            }, factory), ws, telescope: telescope, factory: factory);
            await svc.StartAsync(id, StartReq, null, CancellationToken.None);
            await WaitForInstructionInFlightAsync(svc, id, 0);
            return (svc, id, ws);
        }

        private static async Task<(SequencerService Svc, Guid Id, RecordingWsBroadcaster Ws)> TrackingHeldRunAsync(ITelescopeService? telescope = null) {
            var (svc, id, ws) = await LongWaitRunAsync(telescope);
            var paused = await svc.PauseActiveRunsAsync(adoptable: false, interruptFrames: true, CancellationToken.None);
            await WaitForStateAsync(svc, id, SequenceRunState.Paused);
            Assert.That(await svc.HoldRunsForUserAsync(paused, SequencerService.TrackingLostReasonCode, TrackingText, CancellationToken.None),
                Is.EqualTo(1));
            return (svc, id, ws);
        }

        [Test]
        public async Task HoldRunsForUserAsync_holds_a_daemon_paused_run_awaiting_the_user_with_its_reason() {
            var (svc, id, ws) = await TrackingHeldRunAsync();

            var state = await svc.GetRunStateAsync(id, CancellationToken.None);
            Assert.That(state!.State, Is.EqualTo(SequenceRunState.PausedAwaitingUser), "only the user's Resume may go on");
            Assert.That(state.ReasonCode, Is.EqualTo("tracking_lost"));
            Assert.That(state.ReasonText, Is.EqualTo(TrackingText));
            for (var i = 0; i < 100 && !ws.Records.Any(r => r.Type == "sequence.paused" && ReasonCodeOf(r.Payload) == "tracking_lost"); i++) {
                await Task.Delay(20);
            }
            Assert.That(ws.Records.Any(r => r.Type == "sequence.paused" && ReasonCodeOf(r.Payload) == "tracking_lost"), Is.True,
                "the client's alarm rings on this frame");
            Assert.That(await svc.ResumeRunsAsync(new[] { id }, CancellationToken.None), Is.Zero, "no daemon resume releases it");

            await svc.StopAsync(id, null, CancellationToken.None);
            await WaitForTerminalAsync(svc, id);
        }

        [Test]
        public async Task A_run_held_for_a_stopped_cooler_goes_on_at_the_users_Resume_without_the_reason() {
            var (svc, id, _) = await LongWaitRunAsync();
            var paused = await svc.PauseActiveRunsAsync(adoptable: false, interruptFrames: true, CancellationToken.None);
            await WaitForStateAsync(svc, id, SequenceRunState.Paused);
            await svc.HoldRunsForUserAsync(paused, SequencerService.CoolerStoppedReasonCode, CameraService.CoolerStoppedText, CancellationToken.None);
            var held = await svc.GetRunStateAsync(id, CancellationToken.None);
            Assert.That((held!.State, held.ReasonCode), Is.EqualTo((SequenceRunState.PausedAwaitingUser, "cooler_stopped")));

            await svc.ResumeAsync(id, null, null, CancellationToken.None);

            await WaitForStateAsync(svc, id, SequenceRunState.Running);
            Assert.That((await svc.GetRunStateAsync(id, CancellationToken.None))!.ReasonCode, Is.Null);
            await svc.StopAsync(id, null, CancellationToken.None);
            await WaitForTerminalAsync(svc, id);
        }

        private static string? ReasonCodeOf(JsonElement payload) =>
            payload.TryGetProperty("reason_code", out var code) && code.ValueKind == JsonValueKind.String ? code.GetString() : null;

        [Test]
        public async Task HoldRunsForUserAsync_leaves_a_run_the_user_paused_alone() {
            var (svc, id, _) = await LongWaitRunAsync();
            await svc.PauseAsync(id, null, CancellationToken.None);
            await WaitForStateAsync(svc, id, SequenceRunState.Paused);

            Assert.That(await svc.HoldRunsForUserAsync(new[] { id }, SequencerService.TrackingLostReasonCode, TrackingText, CancellationToken.None),
                Is.Zero);

            var state = await svc.GetRunStateAsync(id, CancellationToken.None);
            Assert.That(state!.State, Is.EqualTo(SequenceRunState.Paused), "the user owns this pause");
            Assert.That(state.ReasonCode, Is.Null);
            await svc.StopAsync(id, null, CancellationToken.None);
            await WaitForTerminalAsync(svc, id);
        }

        [Test]
        public async Task Resume_after_a_tracking_hold_clears_the_reason_and_turns_tracking_on_first() {
            var telescope = new Mock<ITelescopeService>();
            SequencerService? svcRef = null;
            var idRef = Guid.Empty;
            SequenceRunState? stateAtTrackingOn = null;
            telescope.Setup(t => t.SetTrackingAsync(true, It.IsAny<CancellationToken>()))
                .Callback(() => stateAtTrackingOn = svcRef!.GetRunStateAsync(idRef, CancellationToken.None).Result!.State)
                .Returns(Task.CompletedTask);
            var (svc, id, _) = await TrackingHeldRunAsync(telescope.Object);
            (svcRef, idRef) = (svc, id);

            await svc.ResumeAsync(id, null, null, CancellationToken.None);

            telescope.Verify(t => t.SetTrackingAsync(true, It.IsAny<CancellationToken>()), Times.Once);
            Assert.That(stateAtTrackingOn, Is.EqualTo(SequenceRunState.PausedAwaitingUser), "tracking is on before the run goes on");
            var state = await svc.GetRunStateAsync(id, CancellationToken.None);
            Assert.That(state!.State, Is.EqualTo(SequenceRunState.Running));
            Assert.That(state.ReasonCode, Is.Null);
            Assert.That(state.ReasonText, Is.Null);
            await svc.StopAsync(id, null, CancellationToken.None);
            await WaitForTerminalAsync(svc, id);
        }

        [Test]
        public async Task PauseRunsAsync_pauses_only_the_runs_it_is_given() {
            // 2026-12-03 review — a tracking stop pauses only the runs that need tracking, never a darks run.
            var (svc, id, _) = await LongWaitRunAsync();

            Assert.That(await svc.PauseRunsAsync(new[] { Guid.NewGuid() }, interruptFrames: true, CancellationToken.None), Is.Empty);
            await Task.Delay(100);
            Assert.That((await svc.GetRunStateAsync(id, CancellationToken.None))!.State, Is.EqualTo(SequenceRunState.Running),
                "a run not named goes on");

            Assert.That(await svc.PauseRunsAsync(new[] { id }, interruptFrames: true, CancellationToken.None), Is.EqualTo(new[] { id }));
            await WaitForStateAsync(svc, id, SequenceRunState.Paused);
            await svc.StopAsync(id, null, CancellationToken.None);
            await WaitForTerminalAsync(svc, id);
        }

        [Test]
        public async Task A_user_resume_rearms_the_tracking_watch() {
            var telescope = new Mock<ITelescopeService>();
            var (svc, id, _) = await LongWaitRunAsync(telescope.Object, lightAfter: true);
            await svc.PauseAsync(id, null, CancellationToken.None);
            await WaitForStateAsync(svc, id, SequenceRunState.Paused);

            await svc.ResumeAsync(id, null, null, CancellationToken.None);

            telescope.Verify(t => t.RearmTrackingWatch(), Times.Once, "a mount still stopped after the Resume is caught again");
            telescope.Verify(t => t.SetTrackingAsync(It.IsAny<bool>(), It.IsAny<CancellationToken>()), Times.Never,
                "an ordinary Resume leaves tracking alone");
            await svc.StopAsync(id, null, CancellationToken.None);
            await WaitForTerminalAsync(svc, id);
        }

        [Test]
        public async Task A_tracking_watch_that_cannot_be_rearmed_never_keeps_the_run_paused() {
            var telescope = new Mock<ITelescopeService>();
            telescope.Setup(t => t.RearmTrackingWatch()).Throws(new InvalidOperationException("mount service fault"));
            var (svc, id, _) = await LongWaitRunAsync(telescope.Object, lightAfter: true);
            await svc.PauseAsync(id, null, CancellationToken.None);
            await WaitForStateAsync(svc, id, SequenceRunState.Paused);

            await svc.ResumeAsync(id, null, null, CancellationToken.None);

            await WaitForStateAsync(svc, id, SequenceRunState.Running);
            await svc.StopAsync(id, null, CancellationToken.None);
            await WaitForTerminalAsync(svc, id);
        }

        [Test]
        public async Task A_resume_of_a_run_that_needs_no_tracking_does_not_rearm_the_tracking_watch() {
            // 2026-12-04 review — a darks run's tracking stop was only a notification; re-arming on each Resume
            // would post it again after every pause.
            var telescope = new Mock<ITelescopeService>();
            var (svc, id, _) = await LongWaitRunAsync(telescope.Object);
            await svc.PauseAsync(id, null, CancellationToken.None);
            await WaitForStateAsync(svc, id, SequenceRunState.Paused);

            await svc.ResumeAsync(id, null, null, CancellationToken.None);

            telescope.Verify(t => t.RearmTrackingWatch(), Times.Never);
            await svc.StopAsync(id, null, CancellationToken.None);
            await WaitForTerminalAsync(svc, id);
        }

        [Test]
        public async Task A_tracking_hold_during_a_meridian_wait_keeps_its_reason_over_the_flip_reports_until_the_user_resumes() {
            // 2026-12-03 + #1589 — the mount stops tracking at its own limit while the flip waits to pass the meridian.
            // The hold lands at the next boundary, after the flip: the flip's wait and closing reports must not take
            // the tracking_lost reason (and the client's safety alarm) away, and the user's Resume turns tracking on.
            var coords = new OpenAstroAra.Astrometry.Coordinates(
                OpenAstroAra.Astrometry.Angle.ByHours(5), OpenAstroAra.Astrometry.Angle.ByDegree(20),
                OpenAstroAra.Astrometry.Epoch.J2000);
            var mediator = new Mock<OpenAstroAra.Equipment.Interfaces.Mediator.ITelescopeMediator>();
            mediator.Setup(t => t.GetCurrentPosition()).Returns(coords);
            mediator.Setup(t => t.GetInfo()).Returns(new OpenAstroAra.Equipment.Equipment.MyTelescope.TelescopeInfo {
                Connected = true, TrackingEnabled = true, TimeToMeridianFlip = 0, Coordinates = coords,
            });
            var waiting = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
            var release = new TaskCompletionSource();
            var executor = new Mock<OpenAstroAra.Sequencer.Trigger.MeridianFlip.IMeridianFlipExecutor>();
            executor
                .Setup(x => x.MeridianFlip(It.IsAny<OpenAstroAra.Astrometry.Coordinates>(), It.IsAny<TimeSpan>(),
                    It.IsAny<IProgress<OpenAstroAra.Core.Model.ApplicationStatus>>(), It.IsAny<CancellationToken>()))
                .Returns(async (OpenAstroAra.Astrometry.Coordinates _, TimeSpan _, IProgress<OpenAstroAra.Core.Model.ApplicationStatus> p, CancellationToken _) => {
                    p.Report(new OpenAstroAra.Core.Model.ApplicationStatus { Source = MeridianFlipExecutor.WaitSource, Status = "Passing meridian — 00:10:00" });
                    waiting.TrySetResult();
                    await release.Task;
                    p.Report(new OpenAstroAra.Core.Model.ApplicationStatus { Source = MeridianFlipExecutor.WaitSource, Status = "Passing meridian — 00:00:01" });
                    p.Report(new OpenAstroAra.Core.Model.ApplicationStatus { Source = "MeridianFlip", Status = string.Empty });
                    return true;
                });
            var profile = new HeadlessProfileService();
            profile.ActiveProfile.MeridianFlipSettings.UseSideOfPier = false;
            var factory = HeadlessSequencerFactory.WithDefaults(
                telescopeMediator: mediator.Object, profileService: profile, meridianFlipExecutor: executor.Object);
            var telescope = new Mock<ITelescopeService>();
            var id = Guid.NewGuid();
            var svc = BuildService(id, BuildBody(c => {
                c.Triggers.Add(new OpenAstroAra.Sequencer.Trigger.MeridianFlip.MeridianFlipTrigger(
                    profile, mediator.Object, executor.Object));
                c.Items.Add(new Annotation { Name = "after the flip" });
            }, factory), factory: factory, telescope: telescope.Object);

            await svc.StartAsync(id, StartReq, null, CancellationToken.None);
            await waiting.Task.WaitAsync(TimeSpan.FromSeconds(10));
            Assert.That(await svc.HoldRunsForUserAsync(new[] { id }, SequencerService.TrackingLostReasonCode, TrackingText, CancellationToken.None),
                Is.EqualTo(1), "precondition: the run is Running inside the flip");
            release.SetResult();

            await WaitForStateAsync(svc, id, SequenceRunState.PausedAwaitingUser);
            var held = await svc.GetRunStateAsync(id, CancellationToken.None);
            Assert.That(held!.State, Is.EqualTo(SequenceRunState.PausedAwaitingUser));
            Assert.That(held.ReasonCode, Is.EqualTo("tracking_lost"), "the flip's reports do not take the hold's reason");
            Assert.That(held.ReasonText, Is.EqualTo(TrackingText));

            await svc.ResumeAsync(id, null, null, CancellationToken.None);

            telescope.Verify(t => t.SetTrackingAsync(true, It.IsAny<CancellationToken>()), Times.Once, "the Resume turns tracking on");
            telescope.Verify(t => t.RearmTrackingWatch(), Times.Once);
            var done = await WaitForTerminalAsync(svc, id);
            Assert.That(done!.State, Is.EqualTo(SequenceRunState.Completed));
            Assert.That(done.ReasonCode, Is.Null);
        }

        [Test]
        public async Task DaemonPausedRunsAsync_drops_a_run_the_user_re_paused_or_stopped() {
            var id = Guid.NewGuid();
            var svc = BuildService(id, BuildBody(c => {
                c.Items.Add(new WaitForTimeSpan { Time = 2 });
                c.Items.Add(new Annotation { Name = "after" });
            }), new RecordingWsBroadcaster());
            await svc.StartAsync(id, StartReq, null, CancellationToken.None);
            await WaitForInstructionInFlightAsync(svc, id, 0);
            var paused = await svc.PauseActiveRunsAsync(adoptable: true, CancellationToken.None);
            await WaitForStateAsync(svc, id, SequenceRunState.Paused);

            await svc.PauseAsync(id, null, CancellationToken.None); // the user takes the pause over
            Assert.That(await svc.DaemonPausedRunsAsync(paused, CancellationToken.None), Is.Empty, "a user pause is never the daemon's to release");

            await svc.StopAsync(id, null, CancellationToken.None);
            await WaitForTerminalAsync(svc, id);
            Assert.That(await svc.DaemonPausedRunsAsync(paused, CancellationToken.None), Is.Empty, "a stopped run is not held");
        }

        [Test]
        public async Task An_adoptable_daemon_pause_is_reported_by_the_next_daemon_pause_so_its_auto_resume_covers_it() {
            // §42.2 — the star-lost watch pauses adoptably: if safety goes unsafe before the star is back,
            // safety's bulk pause must report the run among its own ids, or auto-resume-when-safe would
            // leave it parked behind a release that can never come (a parked, stopped guider sends no
            // guide step). A plain daemon pause keeps the old rule (never adopted — see the test above).
            var id = Guid.NewGuid();
            var ws = new RecordingWsBroadcaster();
            var svc = BuildService(id, BuildBody(c => {
                c.Items.Add(new WaitForTimeSpan { Time = 2 });
                c.Items.Add(new Annotation { Name = "after-star-lost-pause" });
            }), ws);
            await svc.StartAsync(id, StartReq, null, CancellationToken.None);
            await WaitForInstructionInFlightAsync(svc, id, 0);

            var starLost = await svc.PauseActiveRunsAsync(adoptable: true, CancellationToken.None);
            Assert.That(starLost, Is.EquivalentTo(new[] { id }));
            await WaitForStateAsync(svc, id, SequenceRunState.Paused);

            var safety = await svc.PauseActiveRunsAsync(CancellationToken.None);
            Assert.That(safety, Is.EquivalentTo(new[] { id }), "the later daemon pause adopts the star-lost pause");

            Assert.That(await svc.ResumeRunsAsync(safety, CancellationToken.None), Is.EqualTo(1));
            Assert.That(await svc.PauseActiveRunsAsync(CancellationToken.None), Is.Not.Empty.And.Not.Null,
                "after the release the run is Running again and a fresh pause arms it");
            await svc.ResumeRunsAsync(new[] { id }, CancellationToken.None);
            var state = await WaitForTerminalAsync(svc, id);
            Assert.That(state!.State, Is.EqualTo(SequenceRunState.Completed));
        }

        [Test]
        public async Task A_users_pause_after_an_adoptable_one_is_neither_adopted_nor_released_by_a_daemon() {
            // Review r2: adoptable pause → user Resume → user Pause → the next bulk pause must report
            // nothing, and a daemon resume (safety's auto-resume, the star-lost watch) must not release
            // the user's pause. Only the user's own Resume does.
            var id = Guid.NewGuid();
            var ws = new RecordingWsBroadcaster();
            var svc = BuildService(id, BuildBody(c => {
                c.Items.Add(new WaitForTimeSpan { Time = 2 });
                c.Items.Add(new WaitForTimeSpan { Time = 2 });
                c.Items.Add(new Annotation { Name = "after-user-pause" });
            }), ws);
            await svc.StartAsync(id, StartReq, null, CancellationToken.None);
            await WaitForInstructionInFlightAsync(svc, id, 0);

            Assert.That(await svc.PauseActiveRunsAsync(adoptable: true, CancellationToken.None), Is.EquivalentTo(new[] { id }));
            await WaitForStateAsync(svc, id, SequenceRunState.Paused);
            await svc.ResumeAsync(id, null, null, CancellationToken.None); // the user resumes while the star is still lost
            await WaitForStateAsync(svc, id, SequenceRunState.Running);
            await svc.PauseAsync(id, null, CancellationToken.None);         // and later pauses for reasons of their own
            await WaitForStateAsync(svc, id, SequenceRunState.Paused);

            Assert.That(await svc.PauseActiveRunsAsync(CancellationToken.None), Is.Empty, "a user's pause is never adopted");
            Assert.That(await svc.ResumeRunsAsync(new[] { id }, CancellationToken.None), Is.Zero, "a daemon resume never releases a user's pause");
            Assert.That((await svc.GetRunStateAsync(id, CancellationToken.None))!.State, Is.EqualTo(SequenceRunState.Paused));

            await svc.ResumeAsync(id, null, null, CancellationToken.None);
            var state = await WaitForTerminalAsync(svc, id);
            Assert.That(state!.State, Is.EqualTo(SequenceRunState.Completed));
        }

        [Test]
        public async Task A_daemon_resume_ends_adoptability_so_a_following_user_pause_stays_the_users() {
            // Review r2 note: ResumeRunsAsync clears the custody flags — pinned here (a fresh daemon pause
            // would otherwise hide a missing reset).
            var id = Guid.NewGuid();
            var ws = new RecordingWsBroadcaster();
            var svc = BuildService(id, BuildBody(c => {
                c.Items.Add(new WaitForTimeSpan { Time = 2 });
                c.Items.Add(new WaitForTimeSpan { Time = 2 });
                c.Items.Add(new Annotation { Name = "after" });
            }), ws);
            await svc.StartAsync(id, StartReq, null, CancellationToken.None);
            await WaitForInstructionInFlightAsync(svc, id, 0);

            var starLost = await svc.PauseActiveRunsAsync(adoptable: true, CancellationToken.None);
            await WaitForStateAsync(svc, id, SequenceRunState.Paused);
            Assert.That(await svc.ResumeRunsAsync(starLost, CancellationToken.None), Is.EqualTo(1));
            await WaitForStateAsync(svc, id, SequenceRunState.Running);
            await svc.PauseAsync(id, null, CancellationToken.None);
            await WaitForStateAsync(svc, id, SequenceRunState.Paused);

            Assert.That(await svc.PauseActiveRunsAsync(CancellationToken.None), Is.Empty, "custody ended with the daemon release; the user's pause is theirs");
            await svc.ResumeAsync(id, null, null, CancellationToken.None);
            Assert.That((await WaitForTerminalAsync(svc, id))!.State, Is.EqualTo(SequenceRunState.Completed));
        }

        [Test]
        public async Task SkipActiveRunsAsync_advances_a_running_run_past_its_current_instruction() {
            // §42.2 skip_target: the bulk skip cancels the currently-running items
            // (here a long wait) so the engine advances — the run completes early
            // instead of sitting out the full wait.
            var id = Guid.NewGuid();
            var ws = new RecordingWsBroadcaster();
            var svc = BuildService(id, BuildBody(c => {
                c.Items.Add(new WaitForTimeSpan { Time = 3600 });
                c.Items.Add(new Annotation { Name = "after-skip" });
            }), ws);
            await svc.StartAsync(id, StartReq, null, CancellationToken.None);
            // One skip only, so the wait must be there to be skipped. The run reads Running before its first
            // step starts, and the step reads RUNNING before the root holds it as a running item. Its own
            // progress comes from inside the wait, after both.
            await Poll.UntilAsync(async () => (await svc.GetRunStateAsync(id, CancellationToken.None))?.CurrentInstructionProgress is not null,
                TimeSpan.FromSeconds(10), "the hour-long wait to report its progress", TimeSpan.FromMilliseconds(20));

            var skipped = await svc.SkipActiveRunsAsync(CancellationToken.None);
            Assert.That(skipped, Is.EqualTo(1));
            var state = await WaitForTerminalAsync(svc, id);
            Assert.That(state!.State, Is.EqualTo(SequenceRunState.Completed),
                "the hour-long wait was skipped, so the run finishes promptly");
        }

        [Test]
        public async Task A_run_whose_only_target_is_skipped_ends_with_a_reason() {
            // #1596 — a target whose condition is already false is skipped by the root, nothing is
            // imaged, and the run used to end as plain "completed" with nothing saying why.
            var id = Guid.NewGuid();
            var svc = BuildService(id, BuildBody(c => {
                var target = new DeepSkyObjectContainer(new HeadlessProfileService()) { Name = "M31" };
                target.Target.TargetName = "M31";
                target.Conditions.Add(new OpenAstroAra.Sequencer.Conditions.LoopCondition { Iterations = 0 });
                target.Items.Add(new Annotation { Name = "image" });
                c.Items.Add(target);
            }));
            await svc.StartAsync(id, StartReq, null, CancellationToken.None);
            var state = await WaitForTerminalAsync(svc, id);
            Assert.That(state!.State, Is.EqualTo(SequenceRunState.Completed));
            Assert.That(state.ReasonCode, Is.EqualTo("target_skipped"));
            Assert.That(state.ReasonText, Does.Contain("M31"));
        }

        // ── a failed step says why (2026-12-03: a refused go-to skipped the only target and the run read "Completed") ──

        private const string UnverifiedRefusal = "Mount position unverified: the mount reported Home as soon as it connected, "
            + "which a mount without absolute encoders also does after a power loss wherever it points. "
            + "The way out is Home: press Home, and the position is trusted again once the mount is seen to move and then reports Home.";

        [Test]
        public async Task A_run_whose_go_to_is_refused_ends_with_the_refusal_as_its_reason() {
            // The rig's run: the target's go-to is refused for an unverified mount position, the error behaviour
            // skips to the end, nothing is left, and the run ended "Completed" with no reason at all.
            var id = Guid.NewGuid();
            var mount = new Mock<OpenAstroAra.Equipment.Interfaces.Mediator.ITelescopeMediator>();
            mount.Setup(m => m.GetInfo()).Returns(new OpenAstroAra.Equipment.Equipment.MyTelescope.TelescopeInfo { Connected = true, AtPark = false });
            mount.Setup(m => m.SlewToCoordinatesAsync(It.IsAny<OpenAstroAra.Astrometry.Coordinates>(), It.IsAny<OpenAstroAra.Equipment.Interfaces.Mediator.MoveAsker>(), It.IsAny<CancellationToken>()))
                .ThrowsAsync(new SequenceEntityFailedException(UnverifiedRefusal));
            var guider = Mock.Of<OpenAstroAra.Sequencer.Connections.IGuiderRole>();
            var factory = HeadlessSequencerFactory.WithDefaults(telescopeMediator: mount.Object, guider: guider);
            var svc = BuildService(id, BuildBody(c => {
                var target = new DeepSkyObjectContainer(new HeadlessProfileService()) { Name = "M51" };
                target.Target.TargetName = "M51";
                target.Target.InputCoordinates = new OpenAstroAra.Astrometry.InputCoordinates { RAHours = 13, DecDegrees = 47 };
                target.Items.Add(new OpenAstroAra.Sequencer.SequenceItem.Telescope.SlewScopeToRaDec(mount.Object, guider) {
                    Center = false,
                    Attempts = 1,
                    ErrorBehavior = OpenAstroAra.Sequencer.Utility.InstructionErrorBehavior.SkipToSequenceEndInstructions,
                });
                target.Items.Add(new Annotation { Name = "image" });
                c.Items.Add(target);
            }, factory), factory: factory);

            await svc.StartAsync(id, StartReq, null, CancellationToken.None);
            var state = await WaitForTerminalAsync(svc, id);

            Assert.That(state!.State, Is.EqualTo(SequenceRunState.Completed), "the engine still ends the run as NINA does");
            Assert.That(state.ReasonCode, Is.EqualTo("instruction_failed"), "a run with a failed step does not read as a clean Completed");
            Assert.That(state.ReasonText, Does.Contain("M51"), "the target the step failed in");
            Assert.That(state.ReasonText, Does.Contain("press Home"), "the refusal's own words, with the way out");
        }

        [Test]
        public async Task A_failed_instruction_posts_one_error_notification_with_its_reason() {
            // The same step failing twice in a loop is one notification, not one per pass.
            var id = Guid.NewGuid();
            var notifications = new Mock<INotificationService>();
            var factory = HeadlessSequencerFactory.WithDefaults();
            factory.Items.Add(new AlwaysThrowingItem());
            var svc = BuildService(id, BuildBody(c => {
                var loop = new SequentialContainer { Name = "repeat" };
                loop.Conditions.Add(new OpenAstroAra.Sequencer.Conditions.LoopCondition { Iterations = 2 });
                loop.Items.Add(new AlwaysThrowingItem { Name = "Flaky hardware" });
                c.Items.Add(loop);
            }, factory), factory: factory, notifications: notifications.Object);

            await svc.StartAsync(id, StartReq, null, CancellationToken.None);
            var state = await WaitForTerminalAsync(svc, id);

            notifications.Verify(n => n.CreateAsync(It.Is<NotificationDto>(d =>
                d.Severity == NotificationSeverity.Error
                && d.Category == NotificationCategory.Sequence
                && d.Title == "A plan step failed"
                && d.Message.Contains("deliberate test failure")
                && d.RelatedEntityType == "sequence"
                && d.RelatedEntityId == id.ToString()), It.IsAny<CancellationToken>()), Times.Once);
            Assert.That(state!.ReasonText, Does.EndWith("2 steps failed in all."), "the end state counts every failure");
        }

        [Test]
        public void A_target_block_that_never_ran_is_named_in_the_skip_reason() {
            // Simple Mode writes a target as a plain container carrying an AboveHorizonCondition, not a DSO container.
            var root = new SequentialContainer { Name = "root" };
            var block = SimpleTargetBlock("M51");
            block.Items.Add(new Annotation { Name = "image" });
            root.Items.Add(block);

            var reason = SequencerService.SkippedTargetsReason(root);

            Assert.That(reason?.Code, Is.EqualTo("target_skipped"));
            Assert.That(reason?.Text, Does.Contain("M51"));
        }

        [Test]
        public void A_failed_step_names_the_target_block_it_ran_in() {
            var root = new SequentialContainer { Name = "root" };
            var block = SimpleTargetBlock("M51");
            var slew = new Annotation { Name = "Slew" };
            block.Add(slew); // Add, not Items.Add: it sets the step's parent, as a loaded plan's are
            root.Add(block);

            var text = SequencerService.FailureText(slew, new SequenceEntityFailedException(UnverifiedRefusal));

            Assert.That(text, Does.StartWith("A step failed in M51: Mount position unverified"));
        }

        [Test]
        public void A_plan_with_a_disabled_go_to_does_not_move_the_mount() {
            var root = new SequentialContainer { Name = "root" };
            var slew = new OpenAstroAra.Sequencer.SequenceItem.Telescope.SlewScopeToRaDec(
                Mock.Of<OpenAstroAra.Equipment.Interfaces.Mediator.ITelescopeMediator>(), Mock.Of<OpenAstroAra.Sequencer.Connections.IGuiderRole>()) {
                Status = SequenceEntityStatus.DISABLED,
            };
            var block = new SequentialContainer { Name = "M51" };
            block.Items.Add(slew);
            block.Items.Add(new Annotation { Name = "image" });
            root.Items.Add(block);

            Assert.That(SequencerService.MovesMount(root), Is.False, "a disabled step never runs");
        }

        [Test]
        public void A_meridian_flip_trigger_moves_the_mount() {
            var root = new SequentialContainer { Name = "root" };
            var block = new SequentialContainer { Name = "M51" };
            block.Items.Add(new Annotation { Name = "image" });
            block.Add(new OpenAstroAra.Sequencer.Trigger.MeridianFlip.MeridianFlipTrigger(new HeadlessProfileService(),
                Mock.Of<OpenAstroAra.Equipment.Interfaces.Mediator.ITelescopeMediator>(),
                Mock.Of<OpenAstroAra.Sequencer.Trigger.MeridianFlip.IMeridianFlipExecutor>()));
            root.Items.Add(block);

            Assert.That(SequencerService.MovesMount(root), Is.True, "a flip slews the mount");
        }

        [Test]
        public async Task A_stored_plan_with_a_go_to_moves_the_mount() {
            var id = Guid.NewGuid();
            var factory = HeadlessSequencerFactory.WithDefaults();
            var svc = BuildService(id, BuildBody(c => {
                var block = new SequentialContainer { Name = "M51" };
                block.Items.Add(factory.GetItem<OpenAstroAra.Sequencer.SequenceItem.Telescope.SlewScopeToRaDec>());
                c.Items.Add(block);
            }, factory), factory: factory);

            Assert.That(await svc.PlanMovesMountAsync(id, CancellationToken.None), Is.True);
        }

        [Test]
        public async Task A_failed_trigger_is_the_run_s_reason_and_posts_a_notification() {
            // An autofocus or re-centre trigger that fails mid-run raises its failure with the trigger as the entity,
            // not a step of the plan: the run still has to say why, not end as a clean "Completed".
            var id = Guid.NewGuid();
            var notifications = new Mock<INotificationService>();
            var factory = HeadlessSequencerFactory.WithDefaults();
            factory.Triggers.Add(new ThrowingTrigger());
            var svc = BuildService(id, BuildBody(c => {
                var target = new DeepSkyObjectContainer(new HeadlessProfileService()) { Name = "M51" };
                target.Target.TargetName = "M51";
                target.Add(new ThrowingTrigger());
                target.Add(new Annotation { Name = "image" });
                c.Items.Add(target);
            }, factory), factory: factory, notifications: notifications.Object);

            await svc.StartAsync(id, StartReq, null, CancellationToken.None);
            var state = await WaitForTerminalAsync(svc, id);

            Assert.That(state!.State, Is.EqualTo(SequenceRunState.Completed));
            Assert.That(state.ReasonCode, Is.EqualTo("instruction_failed"));
            Assert.That(state.ReasonText, Is.EqualTo("A step failed in M51 (Throwing trigger): deliberate trigger failure"));
            notifications.Verify(n => n.CreateAsync(It.Is<NotificationDto>(d =>
                d.Severity == NotificationSeverity.Error
                && d.Title == "A plan step failed"
                && d.Message.Contains("deliberate trigger failure")), It.IsAny<CancellationToken>()), Times.Once);
        }

        [Test]
        public async Task A_trigger_whose_own_step_fails_names_that_step_in_the_run_s_reason() {
            // An autofocus trigger runs its steps in its own runner and does not throw itself: the runner's
            // FAILED step is what fails the trigger, and the user reads that step's name, not a type name.
            var id = Guid.NewGuid();
            var factory = HeadlessSequencerFactory.WithDefaults();
            factory.Triggers.Add(new RunnerStepFailsTrigger());
            factory.Items.Add(new FailingRunnerStep { Name = "Focus run" });
            var svc = BuildService(id, BuildBody(c => {
                var target = new DeepSkyObjectContainer(new HeadlessProfileService()) { Name = "M51" };
                target.Target.TargetName = "M51";
                target.Add(new RunnerStepFailsTrigger());
                target.Add(new Annotation { Name = "image" });
                c.Items.Add(target);
            }, factory), factory: factory);

            await svc.StartAsync(id, StartReq, null, CancellationToken.None);
            var state = await WaitForTerminalAsync(svc, id);

            Assert.That(state!.ReasonCode, Is.EqualTo("instruction_failed"));
            Assert.That(state.ReasonText, Does.EndWith(": Focus run failed"));
            Assert.That(state.ReasonText, Does.Not.Contain(nameof(FailingRunnerStep)));
        }

        [Test]
        public async Task A_run_the_engine_fails_says_the_error_as_its_reason() {
            var id = Guid.NewGuid();
            var factory = HeadlessSequencerFactory.WithDefaults();
            factory.Items.Add(new ThrowsOnStartItem());
            var svc = BuildService(id, BuildBody(c => c.Items.Add(new ThrowsOnStartItem { Name = "broken" }), factory),
                factory: factory);

            await svc.StartAsync(id, StartReq, null, CancellationToken.None);
            var state = await WaitForTerminalAsync(svc, id);

            Assert.That(state!.State, Is.EqualTo(SequenceRunState.Failed));
            Assert.That(state.ReasonCode, Is.EqualTo("run_failed"));
            Assert.That(state.ReasonText, Does.Contain("deliberate start failure"));
        }

        [Test]
        public async Task A_plan_that_does_not_load_fails_with_a_reason() {
            var id = Guid.NewGuid();
            var svc = BuildService(id, body: null);

            await svc.StartAsync(id, StartReq, null, CancellationToken.None);
            var state = await WaitForTerminalAsync(svc, id);

            Assert.That(state!.State, Is.EqualTo(SequenceRunState.Failed));
            Assert.That(state.ReasonCode, Is.EqualTo("run_failed"));
            Assert.That(state.ReasonText, Does.Contain("could not be loaded"));
        }

        /// <summary>A target block as Simple Mode writes it: a container named for the target, with an
        /// AboveHorizonCondition holding its coordinates.</summary>
        private static SequentialContainer SimpleTargetBlock(string name) {
            var block = new SequentialContainer { Name = name };
            var profile = new Mock<OpenAstroAra.Profile.Interfaces.IProfileService>();
            profile.SetupGet(p => p.ActiveProfile.AstrometrySettings.Latitude).Returns(-33.856784);
            profile.SetupGet(p => p.ActiveProfile.AstrometrySettings.Longitude).Returns(151.215297);
            profile.SetupGet(p => p.ActiveProfile.AstrometrySettings.Elevation).Returns(42);
            block.Conditions.Add(new OpenAstroAra.Sequencer.Conditions.AboveHorizonCondition(profile.Object));
            return block;
        }

        [Test]
        public async Task A_meridian_wait_sets_the_run_reason_while_it_lasts_and_clears_it_after() {
            var coords = new OpenAstroAra.Astrometry.Coordinates(
                OpenAstroAra.Astrometry.Angle.ByHours(5), OpenAstroAra.Astrometry.Angle.ByDegree(20),
                OpenAstroAra.Astrometry.Epoch.J2000);
            var telescope = new Mock<OpenAstroAra.Equipment.Interfaces.Mediator.ITelescopeMediator>();
            telescope.Setup(t => t.GetCurrentPosition()).Returns(coords);
            telescope.Setup(t => t.GetInfo()).Returns(new OpenAstroAra.Equipment.Equipment.MyTelescope.TelescopeInfo {
                Connected = true, TrackingEnabled = true, TimeToMeridianFlip = 0, Coordinates = coords,
            });
            var release = new TaskCompletionSource();
            var executor = new Mock<OpenAstroAra.Sequencer.Trigger.MeridianFlip.IMeridianFlipExecutor>();
            executor
                .Setup(x => x.MeridianFlip(It.IsAny<OpenAstroAra.Astrometry.Coordinates>(), It.IsAny<TimeSpan>(),
                    It.IsAny<IProgress<OpenAstroAra.Core.Model.ApplicationStatus>>(), It.IsAny<CancellationToken>()))
                .Returns(async (OpenAstroAra.Astrometry.Coordinates _, TimeSpan _, IProgress<OpenAstroAra.Core.Model.ApplicationStatus> p, CancellationToken _) => {
                    p.Report(new OpenAstroAra.Core.Model.ApplicationStatus { Source = MeridianFlipExecutor.WaitSource, Status = "Passing meridian — 00:10:00" });
                    await release.Task;
                    p.Report(new OpenAstroAra.Core.Model.ApplicationStatus { Source = "MeridianFlip", Status = string.Empty });
                    return true;
                });
            var profile = new HeadlessProfileService();
            profile.ActiveProfile.MeridianFlipSettings.UseSideOfPier = false;
            var factory = HeadlessSequencerFactory.WithDefaults(
                telescopeMediator: telescope.Object, profileService: profile, meridianFlipExecutor: executor.Object);
            var id = Guid.NewGuid();
            var svc = BuildService(id, BuildBody(c => {
                c.Triggers.Add(new OpenAstroAra.Sequencer.Trigger.MeridianFlip.MeridianFlipTrigger(
                    profile, telescope.Object, executor.Object));
                c.Items.Add(new Annotation { Name = "after the flip" });
            }, factory), factory: factory);

            await svc.StartAsync(id, StartReq, null, CancellationToken.None);
            SequenceRunStateDto? during = null;
            for (var i = 0; i < 250 && during?.ReasonCode is null; i++) {
                during = await svc.GetRunStateAsync(id, CancellationToken.None);
                await Task.Delay(20);
            }
            Assert.That(during!.ReasonCode, Is.EqualTo("meridian"));
            Assert.That(during.ReasonText, Does.Contain("Passing meridian"));

            release.SetResult();
            var done = await WaitForTerminalAsync(svc, id);
            Assert.That(done!.State, Is.EqualTo(SequenceRunState.Completed));
            Assert.That(done.ReasonCode, Is.Null, "the wait is over, so is its reason");
        }

        [Test]
        public async Task The_run_state_carries_the_flip_during_a_run_and_not_after() {
            var coords = new OpenAstroAra.Astrometry.Coordinates(
                OpenAstroAra.Astrometry.Angle.ByHours(5), OpenAstroAra.Astrometry.Angle.ByDegree(20),
                OpenAstroAra.Astrometry.Epoch.J2000);
            var telescope = new Mock<OpenAstroAra.Equipment.Interfaces.Mediator.ITelescopeMediator>();
            telescope.Setup(t => t.GetCurrentPosition()).Returns(coords);
            telescope.Setup(t => t.GetInfo()).Returns(new OpenAstroAra.Equipment.Equipment.MyTelescope.TelescopeInfo {
                Connected = true, TrackingEnabled = true, TimeToMeridianFlip = 0, Coordinates = coords,
            });
            var release = new TaskCompletionSource<bool>();
            var executor = new Mock<OpenAstroAra.Sequencer.Trigger.MeridianFlip.IMeridianFlipExecutor>();
            executor.Setup(x => x.MeridianFlip(It.IsAny<OpenAstroAra.Astrometry.Coordinates>(), It.IsAny<TimeSpan>(),
                    It.IsAny<IProgress<OpenAstroAra.Core.Model.ApplicationStatus>>(), It.IsAny<CancellationToken>()))
                .Returns(release.Task);
            var profile = new HeadlessProfileService();
            profile.ActiveProfile.MeridianFlipSettings.UseSideOfPier = false;
            var factory = HeadlessSequencerFactory.WithDefaults(
                telescopeMediator: telescope.Object, profileService: profile, meridianFlipExecutor: executor.Object);
            var id = Guid.NewGuid();
            var svc = BuildService(id, BuildBody(c => {
                c.Triggers.Add(new OpenAstroAra.Sequencer.Trigger.MeridianFlip.MeridianFlipTrigger(
                    profile, telescope.Object, executor.Object));
                c.Items.Add(new Annotation { Name = "after the flip" });
            }, factory), factory: factory);

            await svc.StartAsync(id, StartReq, null, CancellationToken.None);
            SequenceRunStateDto? during = null;
            for (var i = 0; i < 250 && during?.MeridianFlip?.State != MeridianFlipStates.Flipping; i++) {
                during = await svc.GetRunStateAsync(id, CancellationToken.None);
                await Task.Delay(20);
            }
            Assert.That(during!.MeridianFlip?.State, Is.EqualTo(MeridianFlipStates.Flipping));

            release.SetResult(true);
            var done = await WaitForTerminalAsync(svc, id);
            Assert.That(done!.MeridianFlip, Is.Null);
        }

        private static OpenAstroAra.Sequencer.Trigger.MeridianFlip.MeridianFlipTrigger DueFlipTrigger(double hoursToFlip) =>
            new(new HeadlessProfileService(), TelescopeWithFlipIn(hoursToFlip).Object,
                new Mock<OpenAstroAra.Sequencer.Trigger.MeridianFlip.IMeridianFlipExecutor>().Object);

        private static Mock<OpenAstroAra.Equipment.Interfaces.Mediator.ITelescopeMediator> TelescopeWithFlipIn(double hoursToFlip) {
            var coords = new OpenAstroAra.Astrometry.Coordinates(
                OpenAstroAra.Astrometry.Angle.ByHours(5), OpenAstroAra.Astrometry.Angle.ByDegree(20),
                OpenAstroAra.Astrometry.Epoch.J2000);
            var telescope = new Mock<OpenAstroAra.Equipment.Interfaces.Mediator.ITelescopeMediator>();
            telescope.Setup(t => t.GetInfo()).Returns(new OpenAstroAra.Equipment.Equipment.MyTelescope.TelescopeInfo {
                Connected = true, TrackingEnabled = true, TimeToMeridianFlip = hoursToFlip, Coordinates = coords,
            });
            return telescope;
        }

        private static readonly DateTimeOffset FlipStatusNow = new(2026, 11, 9, 10, 0, 0, TimeSpan.Zero);

        [Test]
        public void Flip_status_without_a_trigger_says_auto_flip_is_off() {
            var status = SequencerService.FlipStatus(new SequentialContainer(), "M 31", 3600, FlipStatusNow);
            Assert.That(status, Is.EqualTo(new MeridianFlipStatusDto(null, MeridianFlipStates.AutoFlipOff, "M 31")));
        }

        [Test]
        public void Flip_status_names_the_target_and_the_time() {
            var top = new SequentialContainer();
            top.Triggers.Add(DueFlipTrigger(2));
            var status = SequencerService.FlipStatus(top, "M 31", 4 * 3600, FlipStatusNow);
            Assert.That(status.State, Is.EqualTo(MeridianFlipStates.DueAt));
            Assert.That(status.Target, Is.EqualTo("M 31"));
            Assert.That(status.ExpectedUtc, Is.Not.Null);
        }

        [Test]
        public void Flip_status_past_the_end_of_the_run_is_none_tonight() {
            var top = new SequentialContainer();
            top.Triggers.Add(DueFlipTrigger(2));
            var status = SequencerService.FlipStatus(top, "M 31", 3600, FlipStatusNow);
            Assert.That(status.State, Is.EqualTo(MeridianFlipStates.NoneTonight));
            Assert.That(status.ExpectedUtc, Is.Null);
        }

        [Test]
        public void Flip_status_reads_the_running_loops_trigger() {
            var finished = new SequentialContainer();
            finished.Triggers.Add(DueFlipTrigger(2));
            var running = new SequentialContainer();
            running.Triggers.Add(DueFlipTrigger(double.NaN));
            var top = new SequentialContainer();
            top.Items.Add(finished);
            top.Items.Add(running);
            running.Status = SequenceEntityStatus.RUNNING;
            Assert.That(SequencerService.FlipStatus(top, null, null, FlipStatusNow).State, Is.EqualTo(MeridianFlipStates.NoneTonight));
        }

        [Test]
        public void Flip_status_finds_a_trigger_inside_a_target_block() {
            var block = new SequentialContainer();
            block.Triggers.Add(DueFlipTrigger(2));
            var top = new SequentialContainer();
            top.Items.Add(block);
            Assert.That(SequencerService.FlipStatus(top, null, null, FlipStatusNow).State, Is.EqualTo(MeridianFlipStates.DueAt));

            // A target with several filters: the trigger is on the group that holds the filter loops, one
            // level further down, and is found before the group starts and while one of its loops runs.
            var loop = new SequentialContainer();
            var group = new SequentialContainer();
            group.Triggers.Add(DueFlipTrigger(2));
            group.Items.Add(loop);
            var target = new SequentialContainer();
            target.Items.Add(group);
            var queue = new SequentialContainer();
            queue.Items.Add(target);
            Assert.That(SequencerService.FlipStatus(queue, null, null, FlipStatusNow).State, Is.EqualTo(MeridianFlipStates.DueAt));
            target.Status = group.Status = loop.Status = SequenceEntityStatus.RUNNING;
            Assert.That(SequencerService.FlipStatus(queue, null, null, FlipStatusNow).State, Is.EqualTo(MeridianFlipStates.DueAt));
        }

        [Test]
        public async Task The_meridian_reason_ends_when_the_flip_itself_starts() {
            var coords = new OpenAstroAra.Astrometry.Coordinates(
                OpenAstroAra.Astrometry.Angle.ByHours(5), OpenAstroAra.Astrometry.Angle.ByDegree(20),
                OpenAstroAra.Astrometry.Epoch.J2000);
            var telescope = new Mock<OpenAstroAra.Equipment.Interfaces.Mediator.ITelescopeMediator>();
            telescope.Setup(t => t.GetCurrentPosition()).Returns(coords);
            telescope.Setup(t => t.GetInfo()).Returns(new OpenAstroAra.Equipment.Equipment.MyTelescope.TelescopeInfo {
                Connected = true, TrackingEnabled = true, TimeToMeridianFlip = 0, Coordinates = coords,
            });
            var release = new TaskCompletionSource();
            var executor = new Mock<OpenAstroAra.Sequencer.Trigger.MeridianFlip.IMeridianFlipExecutor>();
            executor
                .Setup(x => x.MeridianFlip(It.IsAny<OpenAstroAra.Astrometry.Coordinates>(), It.IsAny<TimeSpan>(),
                    It.IsAny<IProgress<OpenAstroAra.Core.Model.ApplicationStatus>>(), It.IsAny<CancellationToken>()))
                .Returns(async (OpenAstroAra.Astrometry.Coordinates _, TimeSpan _, IProgress<OpenAstroAra.Core.Model.ApplicationStatus> p, CancellationToken _) => {
                    p.Report(new OpenAstroAra.Core.Model.ApplicationStatus { Source = MeridianFlipExecutor.WaitSource, Status = "Passing meridian — 00:10:00" });
                    await Task.Delay(300, CancellationToken.None);
                    p.Report(new OpenAstroAra.Core.Model.ApplicationStatus { Source = "MeridianFlip", Status = "Flipping scope" });
                    await release.Task;
                    p.Report(new OpenAstroAra.Core.Model.ApplicationStatus { Source = "MeridianFlip", Status = string.Empty });
                    return true;
                });
            var profile = new HeadlessProfileService();
            profile.ActiveProfile.MeridianFlipSettings.UseSideOfPier = false;
            var factory = HeadlessSequencerFactory.WithDefaults(
                telescopeMediator: telescope.Object, profileService: profile, meridianFlipExecutor: executor.Object);
            var id = Guid.NewGuid();
            var svc = BuildService(id, BuildBody(c => {
                c.Triggers.Add(new OpenAstroAra.Sequencer.Trigger.MeridianFlip.MeridianFlipTrigger(
                    profile, telescope.Object, executor.Object));
                c.Items.Add(new Annotation { Name = "after the flip" });
            }, factory), factory: factory);

            await svc.StartAsync(id, StartReq, null, CancellationToken.None);
            SequenceRunStateDto? s = null;
            for (var i = 0; i < 250 && s?.ReasonCode is null; i++) {
                s = await svc.GetRunStateAsync(id, CancellationToken.None);
                await Task.Delay(5);
            }
            Assert.That(s!.ReasonCode, Is.EqualTo("meridian"), "the wait is a reason");
            for (var i = 0; i < 250 && s?.CurrentInstructionDescription != "Flipping scope"; i++) {
                s = await svc.GetRunStateAsync(id, CancellationToken.None);
                await Task.Delay(10);
            }
            Assert.That(s!.CurrentInstructionDescription, Is.EqualTo("Flipping scope"));
            Assert.That(s.ReasonCode, Is.Null, "the flip proper is progress, not a reason");
            release.SetResult();
            await WaitForTerminalAsync(svc, id);
        }

        /// <summary>#1747 — a run whose only trigger is a meridian flip run by <paramref name="flip"/>.</summary>
        private static (SequencerService Svc, Guid Id) FlipRun(
                Func<IProgress<OpenAstroAra.Core.Model.ApplicationStatus>, CancellationToken, Task<bool>> flip, IWsBroadcaster? ws = null) {
            var coords = new OpenAstroAra.Astrometry.Coordinates(
                OpenAstroAra.Astrometry.Angle.ByHours(5), OpenAstroAra.Astrometry.Angle.ByDegree(20),
                OpenAstroAra.Astrometry.Epoch.J2000);
            var telescope = new Mock<OpenAstroAra.Equipment.Interfaces.Mediator.ITelescopeMediator>();
            telescope.Setup(t => t.GetCurrentPosition()).Returns(coords);
            telescope.Setup(t => t.GetInfo()).Returns(new OpenAstroAra.Equipment.Equipment.MyTelescope.TelescopeInfo {
                Connected = true, TrackingEnabled = true, TimeToMeridianFlip = 0, Coordinates = coords,
            });
            var executor = new Mock<OpenAstroAra.Sequencer.Trigger.MeridianFlip.IMeridianFlipExecutor>();
            executor
                .Setup(x => x.MeridianFlip(It.IsAny<OpenAstroAra.Astrometry.Coordinates>(), It.IsAny<TimeSpan>(),
                    It.IsAny<IProgress<OpenAstroAra.Core.Model.ApplicationStatus>>(), It.IsAny<CancellationToken>()))
                .Returns((OpenAstroAra.Astrometry.Coordinates _, TimeSpan _, IProgress<OpenAstroAra.Core.Model.ApplicationStatus> p, CancellationToken t) => flip(p, t));
            var profile = new HeadlessProfileService();
            profile.ActiveProfile.MeridianFlipSettings.UseSideOfPier = false;
            var factory = HeadlessSequencerFactory.WithDefaults(
                telescopeMediator: telescope.Object, profileService: profile, meridianFlipExecutor: executor.Object);
            var id = Guid.NewGuid();
            var svc = BuildService(id, BuildBody(c => {
                c.Triggers.Add(new OpenAstroAra.Sequencer.Trigger.MeridianFlip.MeridianFlipTrigger(
                    profile, telescope.Object, executor.Object));
                c.Items.Add(new Annotation { Name = "after the flip" });
            }, factory), ws: ws, factory: factory);
            return (svc, id);
        }

        private static async Task<SequenceRunStateDto> PollUntil(SequencerService svc, Guid id, Func<SequenceRunStateDto?, bool> done) {
            SequenceRunStateDto? s = null;
            for (var i = 0; i < 250 && !done(s); i++) {
                s = await svc.GetRunStateAsync(id, CancellationToken.None);
                await Task.Delay(10);
            }
            return s!;
        }

        [Test]
        public async Task The_meridian_wait_reports_its_seconds_left_until_the_flip_starts_and_not_after_the_run() {
            var release = new TaskCompletionSource();
            var flipping = new TaskCompletionSource();
            var (svc, id) = FlipRun(async (p, _) => {
                p.Report(new MeridianFlipExecutor.WaitStatus {
                    Source = MeridianFlipExecutor.WaitSource, Status = "Passing meridian — 00:04:32", SecondsLeft = 272,
                });
                await flipping.Task;
                p.Report(new OpenAstroAra.Core.Model.ApplicationStatus { Source = "MeridianFlip", Status = "Flipping scope" });
                await release.Task;
                p.Report(new OpenAstroAra.Core.Model.ApplicationStatus { Source = "MeridianFlip", Status = string.Empty });
                return true;
            });

            await svc.StartAsync(id, StartReq, null, CancellationToken.None);
            var waiting = await PollUntil(svc, id, s => s?.ReasonCode is not null);
            Assert.That((waiting.ReasonCode, waiting.MeridianWaitSecondsLeft), Is.EqualTo(("meridian", (int?)272)));

            flipping.SetResult();
            var flip = await PollUntil(svc, id, s => s?.CurrentInstructionDescription == "Flipping scope");
            Assert.That(flip.MeridianWaitSecondsLeft, Is.Null, "the flip proper has no wait left");

            release.SetResult();
            var done = await WaitForTerminalAsync(svc, id);
            Assert.That(done!.MeridianWaitSecondsLeft, Is.Null);
        }

        private static MeridianFlipExecutor.WaitStatus UnconfirmedWait(string status, int secondsLeft) =>
            new() { Source = MeridianFlipExecutor.WaitSource, Status = status, SecondsLeft = secondsLeft, Unconfirmed = true };

        [Test]
        public async Task An_unconfirmed_flip_is_flagged_from_its_notice_until_the_mount_moves() {
            // The first flip of 2026-12-15: 10 min 36 s from the alert to the mount's move. A client that connects in
            // between missed the alert and reads this.
            var ws = new RecordingWsBroadcaster();
            var waiting = new TaskCompletionSource();
            var flipping = new TaskCompletionSource();
            var release = new TaskCompletionSource();
            var (svc, id) = FlipRun(async (p, _) => {
                p.Report(UnconfirmedWait("Meridian flip — not confirmed yet, the mount moves in 10:36", 636));
                await waiting.Task;
                p.Report(UnconfirmedWait("Passing meridian — 00:09:35", 576));
                await flipping.Task;
                p.Report(new OpenAstroAra.Core.Model.ApplicationStatus { Source = "MeridianFlip", Status = "Flipping scope" });
                await release.Task;
                return true;
            }, ws);

            await svc.StartAsync(id, StartReq, null, CancellationToken.None);
            var notice = await PollUntil(svc, id, s => s?.ReasonCode is not null);
            Assert.That((notice.MeridianWaitSecondsLeft, notice.MeridianFlipUnconfirmed), Is.EqualTo(((int?)636, true)));
            waiting.SetResult();
            var wait = await PollUntil(svc, id, s => s?.MeridianWaitSecondsLeft == 576);
            Assert.That(wait.MeridianFlipUnconfirmed, Is.True);
            bool Sent(string text, bool flag) => ws.Records.Any(e => e.Type == "sequence.progress"
                && e.Payload.GetProperty("current_instruction_description").GetString()?.StartsWith(text, StringComparison.Ordinal) == true
                && e.Payload.GetProperty("meridian_flip_unconfirmed").GetBoolean() == flag);
            await Poll.UntilAsync(() => Task.FromResult(Sent("Passing meridian", true)), TimeSpan.FromSeconds(5), "the frame of the wait", TimeSpan.FromMilliseconds(10));

            flipping.SetResult();
            var flip = await PollUntil(svc, id, s => s?.CurrentInstructionDescription == "Flipping scope");
            Assert.That(flip.MeridianFlipUnconfirmed, Is.False, "the mount moves now");
            await Poll.UntilAsync(() => Task.FromResult(Sent("Flipping scope", false)), TimeSpan.FromSeconds(5), "the frame of the flip", TimeSpan.FromMilliseconds(10));
            release.SetResult();
            Assert.That((await WaitForTerminalAsync(svc, id))!.MeridianFlipUnconfirmed, Is.False);
        }

        [Test]
        public async Task A_run_stopped_before_an_unconfirmed_flip_keeps_no_flag_even_when_a_late_report_lands() {
            IProgress<OpenAstroAra.Core.Model.ApplicationStatus>? late = null;
            var (svc, id) = FlipRun(async (p, token) => {
                late = p;
                p.Report(UnconfirmedWait("Passing meridian — 00:09:35", 576));
                await Task.Delay(Timeout.Infinite, token);
                return true;
            });
            await svc.StartAsync(id, StartReq, null, CancellationToken.None);
            await PollUntil(svc, id, s => s?.MeridianFlipUnconfirmed == true);

            await svc.StopAsync(id, null, CancellationToken.None);
            await WaitForTerminalAsync(svc, id);
            late!.Report(UnconfirmedWait("Passing meridian — 00:09:34", 575));
            await Task.Delay(200);

            Assert.That((await svc.GetRunStateAsync(id, CancellationToken.None))!.MeridianFlipUnconfirmed, Is.False);
        }

        [Test]
        public async Task The_unconfirmed_flip_flag_stays_up_under_a_tracking_hold() {
            // The hold keeps the status reason (SetMeridianReason), but the mount will still be flipped after it.
            var flipping = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
            var held = new TaskCompletionSource();
            var (svc, id) = FlipRun(async (p, token) => {
                flipping.TrySetResult();
                await held.Task;
                p.Report(UnconfirmedWait("Passing meridian — 00:09:35", 576));
                await Task.Delay(Timeout.Infinite, token);
                return true;
            });
            await svc.StartAsync(id, StartReq, null, CancellationToken.None);
            // Inside the flip, not only Running: a hold before it pauses the run at its first step, and no flip starts.
            await flipping.Task.WaitAsync(TimeSpan.FromSeconds(10));
            await svc.HoldRunsForUserAsync(new[] { id }, SequencerService.TrackingLostReasonCode, "The mount stopped tracking.", CancellationToken.None);
            held.SetResult();

            var s = await PollUntil(svc, id, r => r?.MeridianFlipUnconfirmed == true);
            Assert.That((s.ReasonCode, s.MeridianFlipUnconfirmed), Is.EqualTo((SequencerService.TrackingLostReasonCode, true)));
            await svc.AbortAsync(id, null, CancellationToken.None);
        }

        [Test]
        public async Task Progress_frames_carry_the_meridian_wait_and_clear_it_at_the_flip() {
            // The client re-reads the run state only on lifecycle events, and the wait starts mid-run.
            var ws = new RecordingWsBroadcaster();
            var flipping = new TaskCompletionSource();
            var flipFrameSeen = new TaskCompletionSource();
            var (svc, id) = FlipRun(async (p, _) => {
                p.Report(new MeridianFlipExecutor.WaitStatus {
                    Source = MeridianFlipExecutor.WaitSource, Status = "Passing meridian — 00:04:32", SecondsLeft = 272,
                });
                await flipping.Task;
                p.Report(new OpenAstroAra.Core.Model.ApplicationStatus { Source = "MeridianFlip", Status = "Flipping scope" });
                // Hold the flip until the frame is out, or the run can end first.
                await flipFrameSeen.Task;
                return true;
            }, ws);

            await svc.StartAsync(id, StartReq, null, CancellationToken.None);
            bool Sent(string field, string value) => ws.Records.Any(e => e.Type == "sequence.progress"
                && e.Payload.TryGetProperty(field, out var v) && v.GetString() == value);
            // The wait's frame first, then the flip: a frame says what is so when it is sent, and one sent late says "flipping".
            await Poll.UntilAsync(() => Task.FromResult(Sent("reason_code", "meridian")), TimeSpan.FromSeconds(30),
                "a frame that tells of the meridian wait", TimeSpan.FromMilliseconds(10));
            flipping.SetResult();
            await Poll.UntilAsync(() => Task.FromResult(Sent("current_instruction_description", "Flipping scope")), TimeSpan.FromSeconds(30),
                "a frame that tells of the flip", TimeSpan.FromMilliseconds(10));
            flipFrameSeen.SetResult();
            await WaitForTerminalAsync(svc, id);

            var progress = ws.Records.Where(e => e.Type == "sequence.progress").Select(e => e.Payload).ToList();
            var waiting = progress.First(p => p.TryGetProperty("reason_code", out var c) && c.GetString() == "meridian");
            Assert.That(waiting.GetProperty("reason_text").GetString(), Does.StartWith("Passing meridian"));
            Assert.That(waiting.GetProperty("meridian_wait_seconds_left").GetInt32(), Is.EqualTo(272));
            var flip = progress.Last(p => p.TryGetProperty("current_instruction_description", out var d) && d.GetString() == "Flipping scope");
            Assert.That(flip.GetProperty("reason_code").ValueKind, Is.EqualTo(JsonValueKind.Null), "the flip proper clears the wait");
            Assert.That(flip.GetProperty("meridian_wait_seconds_left").ValueKind, Is.EqualTo(JsonValueKind.Null));
        }

        [Test]
        public async Task Entering_Paused_replaces_the_last_steps_countdown_text() {
            // #1784 — a pause that lands right after a step (here the flip's settle countdown) must not keep that
            // step's last text as the run's description.
            SequencerService? holder = null;
            var id = Guid.Empty;
            var (svc, runId) = FlipRun(async (p, _) => {
                p.Report(new OpenAstroAra.Core.Model.ApplicationStatus { Source = "MeridianFlip", Status = "Settling — 00:00:05" });
                await holder!.PauseAsync(id, null, CancellationToken.None);
                return true;
            });
            holder = svc;
            id = runId;

            await svc.StartAsync(id, StartReq, null, CancellationToken.None);
            await WaitForStateAsync(svc, id, SequenceRunState.Paused);

            var state = await svc.GetRunStateAsync(id, CancellationToken.None);
            Assert.That(state!.CurrentInstructionDescription, Is.EqualTo(SequencerService.PausedDescription));

            await svc.ResumeAsync(id, null, null, CancellationToken.None);
            state = await svc.GetRunStateAsync(id, CancellationToken.None);
            Assert.That(state!.CurrentInstructionDescription, Is.EqualTo(SequencerService.ResumedDescription),
                "Resume replaces \"Paused\" at once");

            await WaitForTerminalAsync(svc, id);
        }

        [Test]
        public async Task A_plans_wait_for_user_prompt_stays_the_description_while_paused_awaiting_the_user() {
            // #1784 must not eat the instruction: the step's own text ("... press Resume") is what tells the user what to do.
            const string prompt = "Put the lens cap on the scope, then press Resume";
            var id = Guid.NewGuid();
            var svc = BuildService(id, BuildBody(c => {
                c.Items.Add(new WaitForUser { Text = prompt });
                c.Items.Add(new Annotation { Name = "after" });
            }));

            await svc.StartAsync(id, StartReq, null, CancellationToken.None);
            await WaitForStateAsync(svc, id, SequenceRunState.PausedAwaitingUser);
            var state = await PollUntil(svc, id, s => s?.CurrentInstructionDescription == prompt);

            Assert.That(state.CurrentInstructionDescription, Is.EqualTo(prompt));
            await svc.ResumeAsync(id, null, null, CancellationToken.None);
            await WaitForTerminalAsync(svc, id);
        }

        [Test]
        public async Task A_step_failure_pause_awaiting_the_user_keeps_the_text_the_step_reported() {
            // The StartGuiding / Dither shape: report the failure and the fix, then pause for the user.
            const string failure = "Guiding did not start (no star) — check the guider, then press Resume to try again";
            var id = Guid.NewGuid();
            var factory = HeadlessSequencerFactory.WithDefaults();
            factory.Items.Add(new ReportsThenAwaitsUserItem());
            var svc = BuildService(id, BuildBody(c => c.Items.Add(new ReportsThenAwaitsUserItem()), factory), factory: factory);

            await svc.StartAsync(id, StartReq, null, CancellationToken.None);
            await WaitForStateAsync(svc, id, SequenceRunState.PausedAwaitingUser);
            var state = await PollUntil(svc, id, s => s?.CurrentInstructionDescription == failure);

            Assert.That(state.CurrentInstructionDescription, Is.EqualTo(failure));
            await svc.AbortAsync(id, null, CancellationToken.None);
        }

        [Test]
        public async Task A_parallel_branchs_press_resume_text_shows_when_it_escalates_a_users_pause() {
            // #1784 review: the user pauses a parallel run; another branch, still finishing, fails and asks for the
            // user. Its "... press Resume" report lands while the run is still Paused and must survive the escalation.
            const string failure = "Dither failed — check the guider, then press Resume to try again";
            var id = Guid.NewGuid();
            var factory = HeadlessSequencerFactory.WithDefaults();
            factory.Items.Add(new FailsAfterTheUsersPauseItem());
            FailsAfterTheUsersPauseItem.Paused = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
            FailsAfterTheUsersPauseItem.Started = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
            var svc = BuildService(id, BuildBody(c => {
                var par = new ParallelContainer { Name = "parallel" };
                var waiting = new SequentialContainer { Name = "waiting" };
                waiting.Add(new WaitForTimeSpan { Time = 30 });
                par.Add(waiting);
                par.Add(new FailsAfterTheUsersPauseItem());
                c.Items.Add(par);
            }, factory), factory: factory);

            await svc.StartAsync(id, StartReq, null, CancellationToken.None);
            // The parallel container holds its branches at the gate, so pause only once this branch is running.
            await FailsAfterTheUsersPauseItem.Started.Task.WaitAsync(TimeSpan.FromSeconds(5));
            await svc.PauseAsync(id, null, CancellationToken.None);
            await WaitForStateAsync(svc, id, SequenceRunState.Paused);
            FailsAfterTheUsersPauseItem.Paused.SetResult();
            await WaitForStateAsync(svc, id, SequenceRunState.PausedAwaitingUser);
            var state = await PollUntil(svc, id, s => s?.CurrentInstructionDescription == failure);

            Assert.That(state.CurrentInstructionDescription, Is.EqualTo(failure));
            await svc.AbortAsync(id, null, CancellationToken.None);
        }

        [Test]
        public async Task A_refused_flip_reports_meridian_refused_with_no_seconds_left() {
            var (svc, id) = FlipRun((p, _) => {
                p.Report(new OpenAstroAra.Core.Model.ApplicationStatus {
                    Source = MeridianFlipExecutor.RefusedSource, Status = "Flip refused: the target is too low.",
                });
                return Task.FromResult(false);
            });

            await svc.StartAsync(id, StartReq, null, CancellationToken.None);
            var refused = await PollUntil(svc, id, s => s?.ReasonCode is not null);
            Assert.That(refused.ReasonCode, Is.EqualTo("meridian_refused"));
            Assert.That(refused.ReasonText, Does.StartWith("Flip refused:"));
            Assert.That(refused.MeridianWaitSecondsLeft, Is.Null);

            await svc.StopAsync(id, null, CancellationToken.None);
            await WaitForTerminalAsync(svc, id);
        }

        [Test]
        public async Task A_stopped_run_does_not_keep_its_meridian_reason() {
            var coords = new OpenAstroAra.Astrometry.Coordinates(
                OpenAstroAra.Astrometry.Angle.ByHours(5), OpenAstroAra.Astrometry.Angle.ByDegree(20),
                OpenAstroAra.Astrometry.Epoch.J2000);
            var telescope = new Mock<OpenAstroAra.Equipment.Interfaces.Mediator.ITelescopeMediator>();
            telescope.Setup(t => t.GetCurrentPosition()).Returns(coords);
            telescope.Setup(t => t.GetInfo()).Returns(new OpenAstroAra.Equipment.Equipment.MyTelescope.TelescopeInfo {
                Connected = true, TrackingEnabled = true, TimeToMeridianFlip = 0, Coordinates = coords,
            });
            var executor = new Mock<OpenAstroAra.Sequencer.Trigger.MeridianFlip.IMeridianFlipExecutor>();
            executor
                .Setup(x => x.MeridianFlip(It.IsAny<OpenAstroAra.Astrometry.Coordinates>(), It.IsAny<TimeSpan>(),
                    It.IsAny<IProgress<OpenAstroAra.Core.Model.ApplicationStatus>>(), It.IsAny<CancellationToken>()))
                .Returns(async (OpenAstroAra.Astrometry.Coordinates _, TimeSpan _, IProgress<OpenAstroAra.Core.Model.ApplicationStatus> p, CancellationToken t) => {
                    p.Report(new OpenAstroAra.Core.Model.ApplicationStatus { Source = MeridianFlipExecutor.WaitSource, Status = "Passing meridian — 00:10:00" });
                    await Task.Delay(Timeout.Infinite, t); // cancelled mid-wait, no closing report
                    return true;
                });
            var profile = new HeadlessProfileService();
            profile.ActiveProfile.MeridianFlipSettings.UseSideOfPier = false;
            var factory = HeadlessSequencerFactory.WithDefaults(
                telescopeMediator: telescope.Object, profileService: profile, meridianFlipExecutor: executor.Object);
            var id = Guid.NewGuid();
            var svc = BuildService(id, BuildBody(c => {
                c.Triggers.Add(new OpenAstroAra.Sequencer.Trigger.MeridianFlip.MeridianFlipTrigger(
                    profile, telescope.Object, executor.Object));
                c.Items.Add(new Annotation { Name = "after the flip" });
            }, factory), factory: factory);

            await svc.StartAsync(id, StartReq, null, CancellationToken.None);
            SequenceRunStateDto? during = null;
            for (var i = 0; i < 250 && during?.ReasonCode is null; i++) {
                during = await svc.GetRunStateAsync(id, CancellationToken.None);
                await Task.Delay(20);
            }
            Assert.That(during!.ReasonCode, Is.EqualTo("meridian"));

            await svc.StopAsync(id, null, CancellationToken.None);
            var done = await WaitForTerminalAsync(svc, id);
            Assert.That(done!.State, Is.EqualTo(SequenceRunState.Stopped));
            Assert.That(done.ReasonCode, Is.Null);
            Assert.That(done.ReasonText, Is.Null);
        }

        [Test]
        public async Task A_late_meridian_report_after_the_run_ended_leaves_no_reason() {
            // #1596 review — Progress<T> posts to the pool, so a queued wait report can land after the terminal clear.
            var coords = new OpenAstroAra.Astrometry.Coordinates(
                OpenAstroAra.Astrometry.Angle.ByHours(5), OpenAstroAra.Astrometry.Angle.ByDegree(20),
                OpenAstroAra.Astrometry.Epoch.J2000);
            var telescope = new Mock<OpenAstroAra.Equipment.Interfaces.Mediator.ITelescopeMediator>();
            telescope.Setup(t => t.GetCurrentPosition()).Returns(coords);
            telescope.Setup(t => t.GetInfo()).Returns(new OpenAstroAra.Equipment.Equipment.MyTelescope.TelescopeInfo {
                Connected = true, TrackingEnabled = true, TimeToMeridianFlip = 0, Coordinates = coords,
            });
            IProgress<OpenAstroAra.Core.Model.ApplicationStatus>? captured = null;
            var executor = new Mock<OpenAstroAra.Sequencer.Trigger.MeridianFlip.IMeridianFlipExecutor>();
            executor
                .Setup(x => x.MeridianFlip(It.IsAny<OpenAstroAra.Astrometry.Coordinates>(), It.IsAny<TimeSpan>(),
                    It.IsAny<IProgress<OpenAstroAra.Core.Model.ApplicationStatus>>(), It.IsAny<CancellationToken>()))
                .Returns(async (OpenAstroAra.Astrometry.Coordinates _, TimeSpan _, IProgress<OpenAstroAra.Core.Model.ApplicationStatus> p, CancellationToken t) => {
                    captured = p;
                    p.Report(new OpenAstroAra.Core.Model.ApplicationStatus { Source = MeridianFlipExecutor.WaitSource, Status = "Passing meridian — 00:10:00" });
                    await Task.Delay(Timeout.Infinite, t);
                    return true;
                });
            var profile = new HeadlessProfileService();
            profile.ActiveProfile.MeridianFlipSettings.UseSideOfPier = false;
            var factory = HeadlessSequencerFactory.WithDefaults(
                telescopeMediator: telescope.Object, profileService: profile, meridianFlipExecutor: executor.Object);
            var id = Guid.NewGuid();
            var svc = BuildService(id, BuildBody(c => {
                c.Triggers.Add(new OpenAstroAra.Sequencer.Trigger.MeridianFlip.MeridianFlipTrigger(
                    profile, telescope.Object, executor.Object));
                c.Items.Add(new Annotation { Name = "after the flip" });
            }, factory), factory: factory);

            await svc.StartAsync(id, StartReq, null, CancellationToken.None);
            SequenceRunStateDto? during = null;
            for (var i = 0; i < 250 && during?.ReasonCode is null; i++) {
                during = await svc.GetRunStateAsync(id, CancellationToken.None);
                await Task.Delay(20);
            }
            await svc.StopAsync(id, null, CancellationToken.None);
            var done = await WaitForTerminalAsync(svc, id);
            Assert.That(done!.State, Is.EqualTo(SequenceRunState.Stopped));

            captured!.Report(new OpenAstroAra.Core.Model.ApplicationStatus { Source = MeridianFlipExecutor.WaitSource, Status = "Passing meridian — 00:09:59" });
            await Task.Delay(300);

            var after = await svc.GetRunStateAsync(id, CancellationToken.None);
            Assert.That(after!.ReasonCode, Is.Null, "a run that ended is not waiting on the meridian");
            Assert.That(after.ReasonText, Is.Null);
        }

        [Test]
        public async Task Failed_meridian_flip_pauses_the_run_awaiting_user_and_resume_reattempts_the_flip() {
            // §58.12 END-TO-END through the real engine: a MeridianFlipTrigger whose
            // executor fails arms the pause gate as AwaitingUser → the run suspends
            // BEFORE the next instruction (imaging must not continue on a rig in
            // safe rest) and reports PausedAwaitingUser. The user's explicit resume
            // releases it; the trigger re-fires at the next boundary, this time the
            // flip succeeds, and the run completes.
            var coords = new OpenAstroAra.Astrometry.Coordinates(
                OpenAstroAra.Astrometry.Angle.ByHours(5), OpenAstroAra.Astrometry.Angle.ByDegree(20),
                OpenAstroAra.Astrometry.Epoch.J2000);
            var telescope = new Mock<OpenAstroAra.Equipment.Interfaces.Mediator.ITelescopeMediator>();
            telescope.Setup(t => t.GetCurrentPosition()).Returns(coords);
            telescope.Setup(t => t.GetInfo()).Returns(new OpenAstroAra.Equipment.Equipment.MyTelescope.TelescopeInfo {
                Connected = true,
                TrackingEnabled = true,
                TimeToMeridianFlip = 0, // the flip window has arrived at the very first boundary
                Coordinates = coords,
            });
            var flipSucceeds = false;
            var executor = new Mock<OpenAstroAra.Sequencer.Trigger.MeridianFlip.IMeridianFlipExecutor>();
            executor
                .Setup(x => x.MeridianFlip(It.IsAny<OpenAstroAra.Astrometry.Coordinates>(), It.IsAny<TimeSpan>(),
                    It.IsAny<IProgress<OpenAstroAra.Core.Model.ApplicationStatus>>(), It.IsAny<CancellationToken>()))
                .Returns(() => Task.FromResult(flipSucceeds));
            // A real profile (not a loose mock — other prototypes read it during
            // construction) with side-of-pier off so ShouldTrigger is purely time-based.
            var profile = new HeadlessProfileService();
            profile.ActiveProfile.MeridianFlipSettings.UseSideOfPier = false;
            var factory = HeadlessSequencerFactory.WithDefaults(
                telescopeMediator: telescope.Object, profileService: profile,
                meridianFlipExecutor: executor.Object);

            var id = Guid.NewGuid();
            var ws = new RecordingWsBroadcaster();
            var svc = BuildService(id, BuildBody(c => {
                c.Triggers.Add(new OpenAstroAra.Sequencer.Trigger.MeridianFlip.MeridianFlipTrigger(
                    profile, telescope.Object, executor.Object));
                c.Items.Add(new Annotation { Name = "first" });
                c.Items.Add(new Annotation { Name = "second" });
            }, factory), ws, factory: factory);

            await svc.StartAsync(id, StartReq, null, CancellationToken.None);
            await WaitForStateAsync(svc, id, SequenceRunState.PausedAwaitingUser);
            var paused = await svc.GetRunStateAsync(id, CancellationToken.None);
            Assert.That(paused!.State, Is.EqualTo(SequenceRunState.PausedAwaitingUser));
            Assert.That(paused.InstructionsCompleted, Is.EqualTo(0),
                "the suspension lands BEFORE the instruction that follows the failed flip");
            Assert.That(ws.Events, Does.Contain("sequence.paused"));

            // Suspended means suspended — nothing advances while the user is away.
            await Task.Delay(200);
            Assert.That((await svc.GetRunStateAsync(id, CancellationToken.None))!.State,
                Is.EqualTo(SequenceRunState.PausedAwaitingUser));

            // §35 guard: the safety engine's automated bulk resume must never
            // settle a debt owed to the user — the run stays PausedAwaitingUser.
            Assert.That(await svc.ResumeRunsAsync(new[] { id }, CancellationToken.None), Is.EqualTo(0));
            Assert.That((await svc.GetRunStateAsync(id, CancellationToken.None))!.State,
                Is.EqualTo(SequenceRunState.PausedAwaitingUser));

            // The user sorts the rig out and resumes: the trigger re-fires at the
            // next boundary and this time the flip goes through.
            flipSucceeds = true;
            await svc.ResumeAsync(id, null, null, CancellationToken.None);
            var state = await WaitForTerminalAsync(svc, id);
            Assert.That(state!.State, Is.EqualTo(SequenceRunState.Completed));
            Assert.That(state.InstructionsCompleted, Is.EqualTo(2), "both instructions ran after resume");
            Assert.That(ws.Events, Does.Contain("sequence.resumed"));
            executor.Verify(x => x.MeridianFlip(It.IsAny<OpenAstroAra.Astrometry.Coordinates>(), It.IsAny<TimeSpan>(),
                It.IsAny<IProgress<OpenAstroAra.Core.Model.ApplicationStatus>>(), It.IsAny<CancellationToken>()),
                Times.AtLeast(2), "the flip was re-attempted after resume");
        }

        [Test]
        public async Task Awaiting_user_pause_arms_the_unattended_shutdown_countdown_and_resume_cancels_it() {
            // §58.12 integration: the engine entering PausedAwaitingUser starts
            // the countdown; the user's explicit resume (the "user came back"
            // signal) cancels it. Countdown wait is left at real minutes so the
            // ladder can never fire inside this test.
            var coords = new OpenAstroAra.Astrometry.Coordinates(
                OpenAstroAra.Astrometry.Angle.ByHours(5), OpenAstroAra.Astrometry.Angle.ByDegree(20),
                OpenAstroAra.Astrometry.Epoch.J2000);
            var telescope = new Mock<OpenAstroAra.Equipment.Interfaces.Mediator.ITelescopeMediator>();
            telescope.Setup(t => t.GetCurrentPosition()).Returns(coords);
            telescope.Setup(t => t.GetInfo()).Returns(new OpenAstroAra.Equipment.Equipment.MyTelescope.TelescopeInfo {
                Connected = true, TrackingEnabled = true, TimeToMeridianFlip = 0, Coordinates = coords,
            });
            var flipSucceeds = false;
            var executor = new Mock<OpenAstroAra.Sequencer.Trigger.MeridianFlip.IMeridianFlipExecutor>();
            executor
                .Setup(x => x.MeridianFlip(It.IsAny<OpenAstroAra.Astrometry.Coordinates>(), It.IsAny<TimeSpan>(),
                    It.IsAny<IProgress<OpenAstroAra.Core.Model.ApplicationStatus>>(), It.IsAny<CancellationToken>()))
                .Returns(() => Task.FromResult(flipSucceeds));
            var profile = new HeadlessProfileService();
            profile.ActiveProfile.MeridianFlipSettings.UseSideOfPier = false;
            var factory = HeadlessSequencerFactory.WithDefaults(
                telescopeMediator: telescope.Object, profileService: profile,
                meridianFlipExecutor: executor.Object);

            // Default profile policy (no IProfileStore) = shutdown enabled, 10 min.
            using var shutdown = new UnattendedShutdownService();
            var id = Guid.NewGuid();
            var svc = BuildService(id, BuildBody(c => {
                c.Triggers.Add(new OpenAstroAra.Sequencer.Trigger.MeridianFlip.MeridianFlipTrigger(
                    profile, telescope.Object, executor.Object));
                c.Items.Add(new Annotation { Name = "first" });
            }, factory), factory: factory, unattendedShutdown: shutdown);

            await svc.StartAsync(id, StartReq, null, CancellationToken.None);
            await WaitForStateAsync(svc, id, SequenceRunState.PausedAwaitingUser);
            Assert.That(shutdown.IsCountingDown, Is.True,
                "entering PausedAwaitingUser must start the §58.12 clock");

            flipSucceeds = true;
            await svc.ResumeAsync(id, null, null, CancellationToken.None);
            Assert.That(shutdown.IsCountingDown, Is.False,
                "the explicit resume IS the user coming back — countdown cancelled");
            var state = await WaitForTerminalAsync(svc, id);
            Assert.That(state!.State, Is.EqualTo(SequenceRunState.Completed));
        }

        [Test]
        public async Task A_wait_for_user_step_pauses_the_run_without_starting_the_unattended_shutdown_countdown() {
            // #1712: a plan's own prompt (swap the filter, take off the lens cap) is not a failure.
            using var shutdown = new UnattendedShutdownService();
            var id = Guid.NewGuid();
            var svc = BuildService(id, BuildBody(c => {
                c.Items.Add(new WaitForUser { Text = "Switch to the Ha filter" });
                c.Items.Add(new Annotation { Name = "after" });
            }), unattendedShutdown: shutdown);

            await svc.StartAsync(id, StartReq, null, CancellationToken.None);
            await WaitForStateAsync(svc, id, SequenceRunState.PausedAwaitingUser);

            Assert.That(shutdown.IsCountingDown, Is.False, "a prompt the plan asked for must not arm the shutdown");
            var run = await svc.GetRunStateAsync(id, CancellationToken.None);
            Assert.That(svc.WaitsBecauseOfFailure(id, run!.RunId), Is.False, "and a sign of the person starts nothing for it (#2409)");
            await svc.ResumeAsync(id, null, null, CancellationToken.None);
            await WaitForTerminalAsync(svc, id);
        }

        [Test]
        public async Task A_failure_during_a_plans_own_prompt_starts_the_unattended_shutdown_countdown() {
            // #1712 review: the prompt holds the run in PausedAwaitingUser with no clock, so a parallel
            // branch failing then finds no state change left to make.
            using var shutdown = new UnattendedShutdownService();
            var id = Guid.NewGuid();
            var factory = HeadlessSequencerFactory.WithDefaults();
            factory.Items.Add(new FailsDuringThePromptItem());
            var svc = BuildService(id, BuildBody(c => {
                var par = new ParallelContainer { Name = "parallel" };
                var prompted = new SequentialContainer { Name = "prompted" };
                prompted.Add(new WaitForUser { Text = "Switch to the Ha filter" });
                prompted.Add(new Annotation { Name = "after the prompt" });
                par.Add(prompted);
                par.Add(new FailsDuringThePromptItem());
                c.Items.Add(par);
            }, factory), factory: factory, unattendedShutdown: shutdown);

            await svc.StartAsync(id, StartReq, null, CancellationToken.None);
            await WaitForStateAsync(svc, id, SequenceRunState.PausedAwaitingUser);
            for (var i = 0; i < 100 && !shutdown.IsCountingDown; i++) {
                await Task.Delay(20);
            }

            Assert.That(shutdown.IsCountingDown, Is.True, "a real failure needs the clock, prompt or no prompt");
            await svc.AbortAsync(id, null, CancellationToken.None);
        }

        [Test]
        public async Task Abort_wins_over_a_pause_awaiting_user() {
            // §58.12: abort must win over an awaiting-user suspension exactly as it
            // does over an ordinary pause — the run ends Stopped, never wedged.
            var coords = new OpenAstroAra.Astrometry.Coordinates(
                OpenAstroAra.Astrometry.Angle.ByHours(5), OpenAstroAra.Astrometry.Angle.ByDegree(20),
                OpenAstroAra.Astrometry.Epoch.J2000);
            var telescope = new Mock<OpenAstroAra.Equipment.Interfaces.Mediator.ITelescopeMediator>();
            telescope.Setup(t => t.GetCurrentPosition()).Returns(coords);
            telescope.Setup(t => t.GetInfo()).Returns(new OpenAstroAra.Equipment.Equipment.MyTelescope.TelescopeInfo {
                Connected = true, TrackingEnabled = true, TimeToMeridianFlip = 0, Coordinates = coords,
            });
            var executor = new Mock<OpenAstroAra.Sequencer.Trigger.MeridianFlip.IMeridianFlipExecutor>();
            executor
                .Setup(x => x.MeridianFlip(It.IsAny<OpenAstroAra.Astrometry.Coordinates>(), It.IsAny<TimeSpan>(),
                    It.IsAny<IProgress<OpenAstroAra.Core.Model.ApplicationStatus>>(), It.IsAny<CancellationToken>()))
                .ReturnsAsync(false);
            var profile = new HeadlessProfileService();
            profile.ActiveProfile.MeridianFlipSettings.UseSideOfPier = false;
            var factory = HeadlessSequencerFactory.WithDefaults(
                telescopeMediator: telescope.Object, profileService: profile,
                meridianFlipExecutor: executor.Object);

            var id = Guid.NewGuid();
            var ws = new RecordingWsBroadcaster();
            var svc = BuildService(id, BuildBody(c => {
                c.Triggers.Add(new OpenAstroAra.Sequencer.Trigger.MeridianFlip.MeridianFlipTrigger(
                    profile, telescope.Object, executor.Object));
                c.Items.Add(new Annotation { Name = "never-reached" });
            }, factory), ws, factory: factory);

            await svc.StartAsync(id, StartReq, null, CancellationToken.None);
            await WaitForStateAsync(svc, id, SequenceRunState.PausedAwaitingUser);

            await svc.AbortAsync(id, null, CancellationToken.None);
            var state = await WaitForTerminalAsync(svc, id);
            Assert.That(state!.State, Is.EqualTo(SequenceRunState.Stopped));
            Assert.That(ws.Events, Does.Contain("sequence.aborted"));
        }

        [Test]
        public async Task Abort_wins_over_an_active_pause() {
            // Abort while suspended at the gate must cancel the wait and end the
            // run as Stopped (aborted event) — never leave it wedged in Paused.
            var id = Guid.NewGuid();
            var ws = new RecordingWsBroadcaster();
            var svc = BuildService(id, BuildBody(c => {
                c.Items.Add(new WaitForTimeSpan { Time = 2 });
                c.Items.Add(new WaitForTimeSpan { Time = 30 });
            }), ws);
            await svc.StartAsync(id, StartReq, null, CancellationToken.None);
            await WaitForInstructionInFlightAsync(svc, id, 0); // #1244 — the 2 s wait must be running before the pause
            await svc.PauseAsync(id, null, CancellationToken.None);
            await WaitForStateAsync(svc, id, SequenceRunState.Paused);

            await svc.AbortAsync(id, null, CancellationToken.None);
            var state = await WaitForTerminalAsync(svc, id);
            Assert.That(state!.State, Is.EqualTo(SequenceRunState.Stopped));
            Assert.That(ws.Events, Does.Contain("sequence.aborted"));
        }

        [Test]
        public async Task Pause_racing_completion_is_a_harmless_accepted_noop() {
            // A pause request that never reaches another instruction boundary
            // (the run completes first) must not wedge or mislabel the run.
            var id = Guid.NewGuid();
            var svc = BuildService(id, BuildBody(c => c.Items.Add(new Annotation { Name = "only" })));
            await svc.StartAsync(id, StartReq, null, CancellationToken.None);
            await svc.PauseAsync(id, null, CancellationToken.None);
            var state = await WaitForTerminalAsync(svc, id);
            Assert.That(state!.State, Is.EqualTo(SequenceRunState.Completed).Or.EqualTo(SequenceRunState.Paused));
            if (state.State == SequenceRunState.Paused) {
                // The request landed before the last boundary — resume finishes it.
                await svc.ResumeAsync(id, null, null, CancellationToken.None);
                state = await WaitForTerminalAsync(svc, id);
                Assert.That(state!.State, Is.EqualTo(SequenceRunState.Completed));
            }
        }

        [Test]
        public async Task Pause_and_resume_on_unknown_or_finished_runs_are_accepted_noops() {
            var id = Guid.NewGuid();
            var svc = BuildService(id, BuildBody());
            // Unknown run — accepted, nothing to do.
            Assert.That(await svc.PauseAsync(id, null, CancellationToken.None), Is.Not.Null);
            Assert.That(await svc.ResumeAsync(id, null, null, CancellationToken.None), Is.Not.Null);
            // Finished run — still accepted no-ops.
            await svc.StartAsync(id, StartReq, null, CancellationToken.None);
            await WaitForTerminalAsync(svc, id);
            Assert.That(await svc.PauseAsync(id, null, CancellationToken.None), Is.Not.Null);
            Assert.That(await svc.ResumeAsync(id, null, null, CancellationToken.None), Is.Not.Null);
            Assert.That((await svc.GetRunStateAsync(id, CancellationToken.None))!.State, Is.EqualTo(SequenceRunState.Completed));
        }

        [Test]
        public async Task Host_shutdown_stops_a_paused_run() {
            // Daemon shutdown must not hang on a suspended gate — the cancelled
            // token aborts the wait and the run ends Stopped.
            var id = Guid.NewGuid();
            var svc = BuildService(id, BuildBody(c => {
                c.Items.Add(new WaitForTimeSpan { Time = 2 });
                c.Items.Add(new WaitForTimeSpan { Time = 30 });
            }));
            await svc.StartAsync(id, StartReq, null, CancellationToken.None);
            await WaitForInstructionInFlightAsync(svc, id, 0); // #1244 — the 2 s wait must be running before the pause
            await svc.PauseAsync(id, null, CancellationToken.None);
            await WaitForStateAsync(svc, id, SequenceRunState.Paused);
            await ((IHostedService)svc).StopAsync(CancellationToken.None);
            var state = await WaitForTerminalAsync(svc, id);
            Assert.That(state!.State, Is.EqualTo(SequenceRunState.Stopped));
        }

        [Test]
        public async Task Abort_during_body_load_reports_stopped_not_failed() {
            // GetAsync blocks (honoring the token) so abort lands while the body is
            // still loading; the run must end Stopped, not Failed.
            var id = Guid.NewGuid();
            var factory = HeadlessSequencerFactory.WithDefaults();
            var deserializer = new SequenceBodyDeserializer(factory);
            var fake = new DelayedSequenceService(id, BuildBody());
            var svc = new SequencerService(deserializer, ws: null, sequencesResolver: () => fake, checkpoint: null);
            await svc.StartAsync(id, StartReq, null, CancellationToken.None);
            // The run is registered synchronously by StartAsync, and the cancelled
            // token makes the blocking GetAsync throw whenever the worker reaches it
            // — so aborting now is deterministic, no fixed sleep needed to hit a window.
            Assert.That(await svc.GetRunStateAsync(id, CancellationToken.None), Is.Not.Null);
            await svc.AbortAsync(id, null, CancellationToken.None);
            var state = await WaitForTerminalAsync(svc, id);
            Assert.That(state!.State, Is.EqualTo(SequenceRunState.Stopped));
        }

        /// <summary>ISequenceService whose GetAsync blocks (honoring the token) to exercise abort-during-load.</summary>
        private sealed class DelayedSequenceService : ISequenceService {
            private readonly Guid _id;
            private readonly JsonElement _body;
            public DelayedSequenceService(Guid id, JsonElement body) { _id = id; _body = body; }

            public async Task<SequenceDto?> GetAsync(Guid id, CancellationToken ct) {
                await Task.Delay(TimeSpan.FromSeconds(30), ct); // cancelled by abort -> OperationCanceledException
                if (id != _id) return null;
                return new SequenceDto(id, "Test", null, DateTimeOffset.UnixEpoch, DateTimeOffset.UnixEpoch, _body, null);
            }

            public Task<CursorPage<SequenceListItemDto>> ListAsync(int limit, string? cursor, CancellationToken ct) => throw new NotSupportedException();
            public Task<SequenceDto> CreateAsync(SequenceCreateRequestDto request, string? idempotencyKey, CancellationToken ct) => throw new NotSupportedException();
            public Task<SequenceUpdateResult> UpdateAsync(Guid id, SequenceUpdateRequestDto request, CancellationToken ct) => throw new NotSupportedException();
            public Task<SequenceDeleteResult> DeleteAsync(Guid id, CancellationToken ct) => throw new NotSupportedException();
            public Task<SequenceShareDto?> ShareExportAsync(Guid id, CancellationToken ct) => throw new NotSupportedException();
            public Task<SequenceDto?> ReplaceRunBodyAsync(Guid id, JsonElement body, CancellationToken ct) => throw new NotSupportedException();
        }

        /// <summary>Records the event types published, to assert the WS lifecycle.</summary>
        private sealed class RecordingWsBroadcaster : IWsBroadcaster {
            private readonly System.Collections.Concurrent.ConcurrentQueue<string> _events = new();
            private readonly System.Collections.Concurrent.ConcurrentQueue<(string Type, JsonElement Payload)> _records = new();
            public System.Collections.Generic.IReadOnlyCollection<string> Events => _events;
            // Ordered (type, payload) pairs for tests that assert payload fields, not just types.
            public System.Collections.Generic.IReadOnlyCollection<(string Type, JsonElement Payload)> Records => _records;
            public long CurrentSequence => _events.Count;
            public Action<string>? OnPublish { get; set; }
            public Task PublishAsync(OpenAstroAra.Server.Contracts.WsEvents.WsEvent eventType, JsonElement payload, CancellationToken ct) {
                _events.Enqueue(eventType);
                _records.Enqueue((eventType, payload));
                OnPublish?.Invoke(eventType);
                return Task.CompletedTask;
            }
        }

        /// <summary>Minimal ISequenceService whose GetAsync returns the test body; the rest are unused.</summary>
        private sealed class FakeSequenceService : ISequenceService {
            private readonly Guid _id;
            private readonly JsonElement? _body;
            private readonly string? _templateOrigin;
            private readonly (Guid Id, JsonElement Body)? _otherPlan;
            public FakeSequenceService(Guid id, JsonElement? body, string? templateOrigin = null, (Guid Id, JsonElement Body)? otherPlan = null) {
                _id = id;
                _body = body;
                _templateOrigin = templateOrigin;
                _otherPlan = otherPlan;
            }

            public Task<SequenceDto?> GetAsync(Guid id, CancellationToken ct) {
                if ((id == _id ? _body : id == _otherPlan?.Id ? _otherPlan?.Body : null) is not { } body) return Task.FromResult<SequenceDto?>(null);
                return Task.FromResult<SequenceDto?>(new SequenceDto(
                    Id: id, Name: "Test", Description: null,
                    CreatedUtc: DateTimeOffset.UnixEpoch, ModifiedUtc: DateTimeOffset.UnixEpoch,
                    Body: body, TemplateOrigin: _templateOrigin));
            }

            public Task<CursorPage<SequenceListItemDto>> ListAsync(int limit, string? cursor, CancellationToken ct) => throw new NotSupportedException();
            public Task<SequenceDto> CreateAsync(SequenceCreateRequestDto request, string? idempotencyKey, CancellationToken ct) => throw new NotSupportedException();
            public Task<SequenceUpdateResult> UpdateAsync(Guid id, SequenceUpdateRequestDto request, CancellationToken ct) => throw new NotSupportedException();
            public Task<SequenceDeleteResult> DeleteAsync(Guid id, CancellationToken ct) => throw new NotSupportedException();
            public Task<SequenceShareDto?> ShareExportAsync(Guid id, CancellationToken ct) => throw new NotSupportedException();

            // §38.9 — the live-edit persistence path. Records the replaced body so
            // live-edit tests can assert the persisted plan matches the edited tree.
            public JsonElement? ReplacedBody { get; private set; }
            public Task<SequenceDto?> ReplaceRunBodyAsync(Guid id, JsonElement body, CancellationToken ct) {
                if (id != _id) return Task.FromResult<SequenceDto?>(null);
                ReplacedBody = body;
                return Task.FromResult<SequenceDto?>(new SequenceDto(
                    Id: id, Name: "Test", Description: null,
                    CreatedUtc: DateTimeOffset.UnixEpoch, ModifiedUtc: DateTimeOffset.UnixEpoch,
                    Body: body, TemplateOrigin: null));
            }
        }

        /// <summary>
        /// A leaf whose every Execute() attempt throws — exercises the retry loop's
        /// exhausted-attempts FAILED transition (registered into the headless factory
        /// so the JSON body round-trips to the real type instead of UnknownSequenceItem,
        /// whose failure path is validation, not execution).
        /// </summary>
        [Newtonsoft.Json.JsonObject(Newtonsoft.Json.MemberSerialization.OptIn)]
        private sealed class FailsDuringThePromptItem : OpenAstroAra.Sequencer.SequenceItem.SequenceItem {

            public FailsDuringThePromptItem() { }

            private FailsDuringThePromptItem(FailsDuringThePromptItem cloneMe) : base(cloneMe) { }

            public override async Task Execute(IProgress<OpenAstroAra.Core.Model.ApplicationStatus> progress, CancellationToken token) {
                await Task.Delay(600, token); // the prompt's branch has suspended by now
                var gate = OpenAstroAra.Sequencer.Utility.ItemUtility.GetPauseGate(Parent)!;
                gate.RequestPause(OpenAstroAra.Sequencer.Utility.PauseKind.AwaitingUser);
                await gate.WaitWhilePausedAsync(token);
            }

            public override object Clone() => new FailsDuringThePromptItem(this);
        }

        [Newtonsoft.Json.JsonObject(Newtonsoft.Json.MemberSerialization.OptIn)]
        private sealed class ReportsThenAwaitsUserItem : OpenAstroAra.Sequencer.SequenceItem.SequenceItem {

            public ReportsThenAwaitsUserItem() { }

            private ReportsThenAwaitsUserItem(ReportsThenAwaitsUserItem cloneMe) : base(cloneMe) { }

            public override async Task Execute(IProgress<OpenAstroAra.Core.Model.ApplicationStatus> progress, CancellationToken token) {
                progress.Report(new OpenAstroAra.Core.Model.ApplicationStatus {
                    Status = "Guiding did not start (no star) — check the guider, then press Resume to try again"
                });
                var gate = OpenAstroAra.Sequencer.Utility.ItemUtility.GetPauseGate(Parent)!;
                gate.RequestPause(OpenAstroAra.Sequencer.Utility.PauseKind.AwaitingUser);
                await gate.WaitWhilePausedAsync(token);
            }

            public override object Clone() => new ReportsThenAwaitsUserItem(this);
        }

        [Newtonsoft.Json.JsonObject(Newtonsoft.Json.MemberSerialization.OptIn)]
        private sealed class FailsAfterTheUsersPauseItem : OpenAstroAra.Sequencer.SequenceItem.SequenceItem {

            internal static TaskCompletionSource Paused = new();
            internal static TaskCompletionSource Started = new();

            public FailsAfterTheUsersPauseItem() { }

            private FailsAfterTheUsersPauseItem(FailsAfterTheUsersPauseItem cloneMe) : base(cloneMe) { }

            public override async Task Execute(IProgress<OpenAstroAra.Core.Model.ApplicationStatus> progress, CancellationToken token) {
                Started.TrySetResult();
                await Paused.Task.WaitAsync(token); // still finishing its frame when the user's pause lands
                progress.Report(new OpenAstroAra.Core.Model.ApplicationStatus {
                    Status = "Dither failed — check the guider, then press Resume to try again"
                });
                await Task.Delay(300, token); // the pool-posted report lands while the run is still Paused
                var gate = OpenAstroAra.Sequencer.Utility.ItemUtility.GetPauseGate(Parent)!;
                gate.RequestPause(OpenAstroAra.Sequencer.Utility.PauseKind.AwaitingUser);
                await gate.WaitWhilePausedAsync(token);
            }

            public override object Clone() => new FailsAfterTheUsersPauseItem(this);
        }

        /// <summary>A step that needs a moment to end after a Stop, as a mount that is turning does.</summary>
        [Newtonsoft.Json.JsonObject(Newtonsoft.Json.MemberSerialization.OptIn)]
        private sealed class SlowToStopItem : OpenAstroAra.Sequencer.SequenceItem.SequenceItem {
            public SlowToStopItem() { }

            private SlowToStopItem(SlowToStopItem cloneMe) : base(cloneMe) { }

            public override async Task Execute(IProgress<ApplicationStatus> progress, CancellationToken token) {
                try {
                    await Task.Delay(Timeout.Infinite, token);
                } finally {
                    await Task.Delay(400, CancellationToken.None);
                }
            }

            public override object Clone() => new SlowToStopItem(this);
        }

        private sealed class AlwaysThrowingItem : OpenAstroAra.Sequencer.SequenceItem.SequenceItem {

            public AlwaysThrowingItem() { }

            private AlwaysThrowingItem(AlwaysThrowingItem cloneMe) : base(cloneMe) { }

            public override Task Execute(IProgress<OpenAstroAra.Core.Model.ApplicationStatus> progress, CancellationToken token) =>
                throw new InvalidOperationException("deliberate test failure");

            public override object Clone() => new AlwaysThrowingItem(this);
        }

        /// <summary>A trigger that fires before the first step and fails (an autofocus that could not focus).</summary>
        private sealed class ThrowingTrigger : OpenAstroAra.Sequencer.Trigger.SequenceTrigger {
            public override bool ShouldTrigger(ISequenceItem? previousItem, ISequenceItem? nextItem) =>
                Status != SequenceEntityStatus.FAILED;

            public override Task Execute(ISequenceContainer context, IProgress<ApplicationStatus> progress, CancellationToken token) =>
                throw new InvalidOperationException("deliberate trigger failure");

            public override object Clone() => new ThrowingTrigger();
        }

        /// <summary>A trigger shaped like the autofocus triggers: its work is a step in its own runner, and
        /// that step fails without the trigger's Execute throwing.</summary>
        private sealed class RunnerStepFailsTrigger : OpenAstroAra.Sequencer.Trigger.SequenceTrigger {
            public RunnerStepFailsTrigger() {
                TriggerRunner.Add(new FailingRunnerStep { Name = "Focus run" });
            }

            public override bool ShouldTrigger(ISequenceItem? previousItem, ISequenceItem? nextItem) =>
                Status != SequenceEntityStatus.FAILED;

            public override Task Execute(ISequenceContainer context, IProgress<ApplicationStatus> progress, CancellationToken token) =>
                TriggerRunner.Run(progress, token);

            public override object Clone() => new RunnerStepFailsTrigger();
        }

        private sealed class FailingRunnerStep : OpenAstroAra.Sequencer.SequenceItem.SequenceItem {
            public FailingRunnerStep() { }

            private FailingRunnerStep(FailingRunnerStep cloneMe) : base(cloneMe) { }

            public override Task Execute(IProgress<ApplicationStatus> progress, CancellationToken token) =>
                throw new InvalidOperationException("deliberate step failure");

            public override object Clone() => new FailingRunnerStep(this) { Name = Name };
        }

        /// <summary>A step whose start-of-run hook throws: the engine itself fails the run.</summary>
        private sealed class ThrowsOnStartItem : OpenAstroAra.Sequencer.SequenceItem.SequenceItem {
            public ThrowsOnStartItem() { }

            private ThrowsOnStartItem(ThrowsOnStartItem cloneMe) : base(cloneMe) { }

            public override void Initialize() => throw new InvalidOperationException("deliberate start failure");

            public override Task Execute(IProgress<ApplicationStatus> progress, CancellationToken token) => Task.CompletedTask;

            public override object Clone() => new ThrowsOnStartItem(this);
        }
    }
}