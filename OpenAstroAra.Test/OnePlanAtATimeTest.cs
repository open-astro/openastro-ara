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
using OpenAstroAra.Sequencer.Container;
using OpenAstroAra.Sequencer.SequenceItem.Utility;
using OpenAstroAra.Sequencer.Serialization;
using OpenAstroAra.Server.Contracts;
using OpenAstroAra.Server.Contracts.Refusals;
using OpenAstroAra.Server.Contracts.WsEvents;
using OpenAstroAra.Server.Endpoints;
using OpenAstroAra.Server.Services;
using System;
using System.Collections.Concurrent;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Text.Json;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Test {

    /// <summary>
    /// #1185 — one plan at a time. Two plans share the mount, the camera, the filter wheel and the guider, and Start only
    /// asked whether THIS plan ran: a second one, picked in the Load dialog, ran beside the first. Start of another plan is
    /// now the <c>another-plan-running</c> refusal until the run is over.
    /// </summary>
    [TestFixture]
    public class OnePlanAtATimeTest {

        private static readonly SequenceStartRequestDto Request =
            new(DryRun: false, StartFromInstructionIndex: null, ContinueOnRecoverableErrors: false);

        private static readonly CancellationToken None = CancellationToken.None;

        private readonly Guid _m31 = Guid.NewGuid();
        private readonly Guid _m42 = Guid.NewGuid();

        /// <summary>A daemon with its plans; every plan waits for an hour unless it is told otherwise.</summary>
        private sealed class Rig {
            private static readonly int[] AnHour = [3600];
            private readonly Dictionary<Guid, (string Name, JsonElement Body)> _plans = [];
            public Mock<ISequenceService> Store { get; } = new();
            public Mock<ICameraService> Camera { get; } = new();
            public Mock<ICalibrationService> Calibration { get; } = new();
            public ConcurrentQueue<(string Type, string? Sequence)> Events { get; } = new();
            public ConcurrentQueue<NotificationDto> Told { get; } = new();
            public ActiveRunSessionRegistry Sessions { get; } = new();
            public ActiveSequenceCheckpoint? Checkpoint { get; init; }
            public string CaptureDefault { get; init; } = "never";

            public Rig() {
                Store.Setup(s => s.GetAsync(It.IsAny<Guid>(), It.IsAny<CancellationToken>()))
                    .Returns((Guid id, CancellationToken _) => Task.FromResult(_plans.TryGetValue(id, out var plan) ? Dto(id, plan) : null));
                Camera.Setup(c => c.FinishPendingSavesAsync()).ReturnsAsync(0);
            }

            private static SequenceDto Dto(Guid id, (string Name, JsonElement Body) plan) =>
                new(id, plan.Name, null, DateTimeOffset.UnixEpoch, DateTimeOffset.UnixEpoch, plan.Body, null);

            public Rig With(Guid id, string name, params int[] waits) {
                var root = new SequentialContainer { Name = name };
                foreach (var seconds in waits is [] ? AnHour : waits) {
                    root.Items.Add(new WaitForTimeSpan { Time = seconds });
                }
                using var doc = JsonDocument.Parse(new SequenceJsonConverter(HeadlessSequencerFactory.WithDefaults()).Serialize(root));
                _plans[id] = (name, doc.RootElement.Clone());
                return this;
            }

            public SequencerService Daemon() {
                var ws = new Mock<IWsBroadcaster>();
                ws.Setup(w => w.PublishAsync(It.IsAny<WsEvent>(), It.IsAny<JsonElement>(), It.IsAny<CancellationToken>()))
                    .Callback((WsEvent type, JsonElement payload, CancellationToken _) => Events.Enqueue((type,
                        payload.TryGetProperty("sequence_id", out var id) ? id.GetString() : null)))
                    .Returns(Task.CompletedTask);
                var notifications = new Mock<INotificationService>();
                notifications.Setup(n => n.CreateAsync(It.IsAny<NotificationDto>(), It.IsAny<CancellationToken>()))
                    .Callback((NotificationDto n, CancellationToken _) => Told.Enqueue(n)).Returns(Task.CompletedTask);
                var frames = new Mock<IFrameRepository>();
                frames.Setup(f => f.CreateRunSessionAsync(It.IsAny<CancellationToken>())).ReturnsAsync(Guid.NewGuid());
                frames.Setup(f => f.EndSessionAsync(It.IsAny<Guid>(), It.IsAny<CancellationToken>())).Returns(Task.CompletedTask);
                var profile = new Mock<IProfileStore>();
                profile.Setup(p => p.GetSafetyPolicies()).Returns(new SafetyPoliciesDto(
                    OnUnsafe: "pause_and_park", AutoResumeWhenSafe: true, ResumeDelayMin: 10,
                    MeridianFlipAuto: true, MeridianPauseMin: 2, MeridianRecenter: true, MeridianRecalGuider: false,
                    OnAltitudeLimit: "pause", ParkIfNoMoreTargets: true, OnGuiderLost: "pause_and_retry",
                    GuiderRetryTimeoutSec: 60, SkipTargetIfRecoveryFails: false, CalibrationCaptureDefault: CaptureDefault));
                return new SequencerService(new SequenceBodyDeserializer(HeadlessSequencerFactory.WithDefaults()), ws.Object,
                    () => Store.Object, Checkpoint, frames: frames.Object, profileStore: profile.Object,
                    calibrationResolver: () => Calibration.Object, notifications: notifications.Object, runSessions: Sessions,
                    cameraResolver: () => Camera.Object);
            }
        }

        private Rig TwoPlans() => new Rig().With(_m31, "M 31").With(_m42, "M 42");

        private static async Task<bool> SoonAsync(Func<Task<bool>> holds) {
            for (var i = 0; i < 500; i++) { // up to 10 s
                if (await holds()) {
                    return true;
                }
                await Task.Delay(20);
            }
            return false;
        }

        private static async Task ReadsAsync(SequencerService daemon, Guid id, SequenceRunState state) =>
            Assert.That(await SoonAsync(async () => (await daemon.GetRunStateAsync(id, None))?.State == state), Is.True, $"the run reads {state}");

        private static async Task<RefusalException> RefusedAsync(SequencerService daemon, Guid id) {
            var refusal = await Assert.ThrowsAsync<RefusalException>(() => daemon.StartAsync(id, Request, null, None));
            Assert.That(refusal!.Cause, Is.EqualTo(RefusalCatalog.AnotherPlanRunning));
            Assert.That(await daemon.GetRunStateAsync(id, None), Is.Null, "the refused plan has no run");
            return refusal;
        }

        private static Task<OperationAcceptedDto> StopAsync(SequencerService daemon, Guid id) => daemon.StopAsync(id, null, None);

        [Test]
        public async Task A_second_plan_is_refused_by_the_name_of_the_first_while_that_one_runs() {
            var daemon = TwoPlans().Daemon();
            await daemon.StartAsync(_m31, Request, null, None);
            await ReadsAsync(daemon, _m31, SequenceRunState.Running);

            var refusal = await RefusedAsync(daemon, _m42);

            Assert.That(refusal.Parameters["running_sequence_id"], Is.EqualTo(_m31.ToString()));
            Assert.That(refusal.Parameters["running_sequence_name"], Is.EqualTo("M 31"));
            Assert.That(refusal.Parameters["running_state"], Is.EqualTo("running"));
            Assert.That(refusal.Message, Does.Contain("\"M 31\"").And.Contain("Stop it first"));
            Assert.That((await daemon.GetRunStateAsync(_m31, None))!.State, Is.EqualTo(SequenceRunState.Running), "the first goes on");
            await StopAsync(daemon, _m31);
        }

        [Test]
        public async Task A_paused_run_still_holds_the_rig() {
            var daemon = new Rig().With(_m31, "M 31", 1, 3600).With(_m42, "M 42").Daemon();
            await daemon.StartAsync(_m31, Request, null, None);
            await ReadsAsync(daemon, _m31, SequenceRunState.Running);
            await daemon.PauseAsync(_m31, afterFrame: true, null, None);
            await ReadsAsync(daemon, _m31, SequenceRunState.Paused);

            Assert.That((await RefusedAsync(daemon, _m42)).Parameters["running_state"], Is.EqualTo("paused"));

            await StopAsync(daemon, _m31);
        }

        [Test]
        public async Task A_run_that_waits_for_the_user_still_holds_the_rig() {
            var daemon = new Rig().With(_m31, "M 31", 1, 3600).With(_m42, "M 42").Daemon();
            await daemon.StartAsync(_m31, Request, null, None);
            await ReadsAsync(daemon, _m31, SequenceRunState.Running);
            await daemon.HoldRunsForUserAsync([_m31], "tracking_lost", "The mount stopped tracking.", None);
            await ReadsAsync(daemon, _m31, SequenceRunState.PausedAwaitingUser);

            Assert.That((await RefusedAsync(daemon, _m42)).Parameters["running_state"], Is.EqualTo("pausedawaitinguser"));

            await StopAsync(daemon, _m31);
        }

        [Test]
        public async Task A_run_that_is_only_starting_holds_the_rig() {
            // The plan is still being read when the second Start comes in.
            var rig = TwoPlans();
            var plan = (await rig.Store.Object.GetAsync(_m31, None))!;
            var read = new TaskCompletionSource<SequenceDto?>(TaskCreationOptions.RunContinuationsAsynchronously);
            var reads = 0;
            rig.Store.Setup(s => s.GetAsync(_m31, It.IsAny<CancellationToken>()))
                .Returns(() => Interlocked.Increment(ref reads) == 2 ? read.Task : Task.FromResult<SequenceDto?>(plan)); // 1: is it a calibration plan?
            var daemon = rig.Daemon();
            await daemon.StartAsync(_m31, Request, null, None);
            // The read that waits is the run's own; the refusal reads the plan's name after it.
            Assert.That(await SoonAsync(() => Task.FromResult(Volatile.Read(ref reads) == 2)), Is.True, "the run reads its plan");

            Assert.That((await RefusedAsync(daemon, _m42)).Parameters["running_state"], Is.EqualTo("starting"));

            read.SetResult(plan);
            await ReadsAsync(daemon, _m31, SequenceRunState.Running);
            await StopAsync(daemon, _m31);
        }

        [Test]
        public async Task A_run_that_is_still_stopping_says_wait_and_not_stop_it() {
            var rig = TwoPlans();
            var saves = new TaskCompletionSource<int>(TaskCreationOptions.RunContinuationsAsynchronously);
            rig.Camera.Setup(c => c.FinishPendingSavesAsync()).Returns(saves.Task);
            var daemon = rig.Daemon();
            await daemon.StartAsync(_m31, Request, null, None);
            await ReadsAsync(daemon, _m31, SequenceRunState.Running);
            await daemon.AbortAsync(_m31, null, None);

            var refusal = await RefusedAsync(daemon, _m42);

            Assert.That(refusal.Parameters["running_state"], Is.EqualTo("aborting"));
            Assert.That(refusal.Message, Does.Contain("still stopping").And.Not.Contain("Stop it first"));
            saves.SetResult(0);
            await ReadsAsync(daemon, _m31, SequenceRunState.Stopped);
            await daemon.StartAsync(_m42, Request, null, None);
            await ReadsAsync(daemon, _m42, SequenceRunState.Running);
            await StopAsync(daemon, _m42);
        }

        [Test]
        public async Task Of_plans_started_at_the_same_moment_exactly_one_runs() {
            const int plans = 8;
            for (var round = 0; round < 200; round++) {
                var rig = new Rig();
                var ids = Enumerable.Range(0, plans).Select(_ => Guid.NewGuid()).ToArray();
                foreach (var id in ids) {
                    rig.With(id, id.ToString());
                }
                var daemon = rig.Daemon();
                using var together = new Barrier(plans);
                var started = 0;
                var refused = 0;
                await Task.WhenAll(ids.Select(id => Task.Factory.StartNew(() => {
                    together.SignalAndWait();
                    try {
                        daemon.StartAsync(id, Request, null, None).GetAwaiter().GetResult();
                        Interlocked.Increment(ref started);
                    } catch (RefusalException e) when (e.Cause == RefusalCatalog.AnotherPlanRunning) {
                        Interlocked.Increment(ref refused);
                    }
                }, None, TaskCreationOptions.LongRunning, TaskScheduler.Default)));

                var live = await daemon.UnfinishedRunIdsAsync(None);
                foreach (var id in live) {
                    await StopAsync(daemon, id);
                }
                Assert.That((started, refused, live.Count), Is.EqualTo((1, plans - 1, 1)), $"round {round}: one starts, the others are refused");
            }
        }

        [Test]
        public async Task Start_again_on_the_plan_that_runs_is_answered_and_starts_nothing() {
            var daemon = TwoPlans().Daemon();
            await daemon.StartAsync(_m31, Request, null, None);
            var run = (await daemon.GetRunStateAsync(_m31, None))!.RunId;

            var again = await daemon.StartAsync(_m31, Request, "start-7f3a", None);

            Assert.That(again.IdempotencyKey, Is.EqualTo("start-7f3a"));
            Assert.That((await daemon.GetRunStateAsync(_m31, None))!.RunId, Is.EqualTo(run), "the same run");
            await StopAsync(daemon, _m31);
        }

        [Test]
        public async Task An_ended_run_frees_the_rig_for_another_plan_and_for_itself() {
            var daemon = new Rig().With(_m31, "M 31", 0).With(_m42, "M 42").Daemon();
            await daemon.StartAsync(_m31, Request, null, None);
            await ReadsAsync(daemon, _m31, SequenceRunState.Completed);
            var first = (await daemon.GetRunStateAsync(_m31, None))!.RunId;

            await daemon.StartAsync(_m42, Request, null, None);
            await ReadsAsync(daemon, _m42, SequenceRunState.Running);
            await StopAsync(daemon, _m42);
            await daemon.StartAsync(_m31, Request, null, None);

            Assert.That((await daemon.GetRunStateAsync(_m31, None))!.RunId, Is.Not.EqualTo(first), "a new run of the first plan");
        }

        private static GeneratedFlatSequenceDto Flats(Guid id) =>
            new(Guid.NewGuid(), id, "Flats of tonight", 30, [new GeneratedFlatStepDto("Ha", 30, null, null)]);

        [Test]
        public async Task The_end_of_night_flats_start_after_the_run_that_asked_for_them() {
            var flats = Guid.NewGuid();
            var rig = new Rig { CaptureDefault = "panel_at_end" }.With(_m31, "M 31", 0).With(flats, "Flats of tonight");
            rig.Calibration.Setup(c => c.GenerateMatchingFlatsAsync(It.IsAny<Guid>(), It.IsAny<MatchingFlatsRequestDto>(), It.IsAny<string?>(), It.IsAny<CancellationToken>()))
                .ReturnsAsync(Flats(flats));
            var daemon = rig.Daemon();

            await daemon.StartAsync(_m31, Request, null, None);

            await ReadsAsync(daemon, flats, SequenceRunState.Running);
            Assert.That(await SoonAsync(() => Task.FromResult(rig.Told.Any(n => n.Title == "End-of-session flats started"))), Is.True);
            await StopAsync(daemon, flats);
        }

        [Test]
        public async Task Flats_that_find_another_plan_running_say_that_and_not_that_they_failed() {
            // The person started the next plan while the rig still worked out the flats of the last one.
            var flats = Guid.NewGuid();
            var rig = new Rig { CaptureDefault = "panel_at_end" }.With(_m31, "M 31", 0).With(_m42, "M 42").With(flats, "Flats of tonight");
            SequencerService? daemon = null;
            rig.Calibration.Setup(c => c.GenerateMatchingFlatsAsync(It.IsAny<Guid>(), It.IsAny<MatchingFlatsRequestDto>(), It.IsAny<string?>(), It.IsAny<CancellationToken>()))
                .Returns(async () => {
                    await daemon!.StartAsync(_m42, Request, null, None);
                    return Flats(flats);
                });
            daemon = rig.Daemon();

            await daemon.StartAsync(_m31, Request, null, None);

            Assert.That(await SoonAsync(() => Task.FromResult(!rig.Told.IsEmpty)), Is.True, "the person hears of it");
            await Task.Delay(100);
            Assert.That(string.Join(", ", rig.Told.Select(n => n.Title)), Is.EqualTo("Flats canceled: another plan is running"), "once, and no word of a failure");
            Assert.That(await daemon.GetRunStateAsync(flats, None), Is.Null);
            await StopAsync(daemon, _m42);
        }

        [Test]
        public async Task A_plan_that_never_finishes_stopping_gives_the_rig_back_after_a_while() {
            var rig = TwoPlans();
            var saves = new TaskCompletionSource<int>(TaskCreationOptions.RunContinuationsAsynchronously);
            rig.Camera.Setup(c => c.FinishPendingSavesAsync()).Returns(saves.Task); // the last step never lets go
            var daemon = rig.Daemon();
            daemon.StoppedRunSavesWait = TimeSpan.FromHours(1);
            daemon.LastStepLimit = TimeSpan.FromSeconds(1);
            await daemon.StartAsync(_m31, Request, null, None);
            await ReadsAsync(daemon, _m31, SequenceRunState.Running);
            await daemon.AbortAsync(_m31, null, None);
            await RefusedAsync(daemon, _m42);

            await ReadsAsync(daemon, _m31, SequenceRunState.Stopped);
            await daemon.StartAsync(_m42, Request, null, None);
            await ReadsAsync(daemon, _m42, SequenceRunState.Running);

            Assert.That(await SoonAsync(() => Task.FromResult(!rig.Told.IsEmpty)), Is.True, "the person hears of it");
            Assert.That(string.Join(", ", rig.Told.Select(n => n.Title)), Is.EqualTo("A plan did not stop as it should"));
            // The step lets go at last: the run was already reported as over, and is not reported again.
            saves.SetResult(0);
            await Task.Delay(300);
            Assert.That(string.Join(", ", rig.Events.Where(e => e.Sequence == _m31.ToString()).Select(e => e.Type).Where(t => t is "sequence.aborted" or "sequence.stopped")),
                Is.EqualTo("sequence.aborted"));
            Assert.That((await daemon.GetRunStateAsync(_m42, None))!.State, Is.EqualTo(SequenceRunState.Running));
            await StopAsync(daemon, _m42);
        }

        [Test]
        public async Task A_plan_that_never_finishes_stopping_no_longer_holds_the_mount() {
            // A person's Home and Park are refused while a plan holds the mount, and here no plan is left to stop.
            var rig = TwoPlans();
            var saves = new TaskCompletionSource<int>(TaskCreationOptions.RunContinuationsAsynchronously);
            rig.Camera.Setup(c => c.FinishPendingSavesAsync()).Returns(saves.Task);
            var daemon = rig.Daemon();
            daemon.StoppedRunSavesWait = TimeSpan.FromHours(1);
            daemon.LastStepLimit = TimeSpan.FromSeconds(1);
            var occupancy = new RigOccupancy().RegisterSession(rig.Sessions, () => daemon);
            await daemon.StartAsync(_m31, Request, null, None);
            Assert.That(await SoonAsync(() => Task.FromResult(rig.Sessions.HasAny)), Is.True, "the run opens its session");
            await daemon.AbortAsync(_m31, null, None);
            Assert.That(occupancy.Holder(RigHolding.Mount), Is.EqualTo(RigOccupancy.Session), "it still stops");

            await ReadsAsync(daemon, _m31, SequenceRunState.Stopped);

            Assert.That(await SoonAsync(() => Task.FromResult(occupancy.Holder(RigHolding.Mount) is null)), Is.True, "the mount is free");
            saves.SetResult(0);
        }

        /// <summary>The daemon's own shutdown: it returns when the workers of its runs have ended. A stopped run reads
        /// Stopped at once, and its worker can still write the checkpoint after that.</summary>
        private static Task ShutDownAsync(SequencerService daemon) => ((IHostedService)daemon).StopAsync(None);

        [Test]
        [Category("IO")]
        public async Task After_a_restart_of_the_daemon_the_interrupted_plan_and_any_other_start() {
            var dir = Path.Combine(Path.GetTempPath(), $"oara-one-plan-{Guid.NewGuid():N}");
            Directory.CreateDirectory(dir);
            var daemons = new List<SequencerService>();
            try {
                foreach (var next in new[] { _m31, _m42 }) {
                    var checkpoint = new ActiveSequenceCheckpoint(dir);
                    var rig = new Rig { Checkpoint = checkpoint }.With(_m31, "M 31").With(_m42, "M 42");
                    var before = rig.Daemon();
                    daemons.Add(before);
                    await before.StartAsync(_m31, Request, null, None);
                    await ReadsAsync(before, _m31, SequenceRunState.Running);
                    Assert.That(await SoonAsync(() => Task.FromResult(checkpoint.Exists())), Is.True);

                    var after = rig.Daemon(); // the daemon died in the middle of the run, and its checkpoint is still there
                    daemons.Add(after);
                    await after.StartAsync(next, Request, null, None);

                    await ReadsAsync(after, next, SequenceRunState.Running);
                    await ShutDownAsync(after);
                    await ShutDownAsync(before);
                }
            } finally {
                await Task.WhenAll(daemons.Select(ShutDownAsync)); // also when a check above failed
                Directory.Delete(dir, recursive: true);
            }
        }

        [Test]
        public async Task The_start_route_names_the_running_plan_before_it_asks_for_the_mount_to_go_home() {
            // The mount's position turned unverified during the first run. "Press Home" would move the mount under it.
            var daemon = TwoPlans().Daemon();
            await daemon.StartAsync(_m31, Request, null, None);

            var refusal = await Assert.ThrowsAsync<RefusalException>(() => PressStartAsync(daemon, _m42));
            Assert.That(refusal!.Cause, Is.EqualTo(RefusalCatalog.AnotherPlanRunning));

            await StopAsync(daemon, _m31);
            refusal = await Assert.ThrowsAsync<RefusalException>(() => PressStartAsync(daemon, _m42));
            Assert.That(refusal!.Cause, Is.EqualTo(RefusalCatalog.MountPositionUnverified), "with the rig free the mount's own refusal is back");
        }

        private readonly Guid _flats = Guid.NewGuid();

        /// <summary>A daemon whose night is over: Ara has started the flats for it by itself, and they run for an hour.</summary>
        private async Task<(Rig Rig, SequencerService Daemon)> OwnFlatsRunAsync(string choice) {
            var rig = TwoPlans().With(_flats, "Flats of tonight", 1, 3600);
            rig.Calibration.Setup(c => c.GenerateMatchingFlatsAsync(It.IsAny<Guid>(), It.IsAny<MatchingFlatsRequestDto>(), It.IsAny<string?>(), It.IsAny<CancellationToken>()))
                .ReturnsAsync(Flats(_flats));
            var daemon = rig.Daemon();
            await daemon.ExecuteAutoFlatsAsync(Guid.NewGuid(), Guid.NewGuid(), choice);
            await ReadsAsync(daemon, _flats, SequenceRunState.Running);
            rig.Told.Clear(); // that they started
            return (rig, daemon);
        }

        [TestCase("sky_at_twilight", false)]
        [TestCase("sky_at_twilight", true)]
        [TestCase("panel_at_end", false)]
        [TestCase("panel_at_end", true)]
        public async Task Flats_that_Ara_started_give_way_to_the_plan_of_a_person(string choice, bool paused) {
            var (rig, daemon) = await OwnFlatsRunAsync(choice);
            if (paused) {
                await daemon.PauseAsync(_flats, afterFrame: true, null, None);
                await ReadsAsync(daemon, _flats, SequenceRunState.Paused);
            }

            await daemon.StartAsync(_m42, Request, null, None);

            await ReadsAsync(daemon, _m42, SequenceRunState.Running);
            Assert.That((await daemon.GetRunStateAsync(_flats, None))!.State, Is.EqualTo(SequenceRunState.Stopped));
            Assert.That(string.Join(", ", rig.Told.Select(n => n.RelatedEntityId)), Is.EqualTo("flats.sky_other_plan"));
            await StopAsync(daemon, _m42);
        }

        [Test]
        public async Task Only_flats_that_Ara_started_say_that_they_give_way() {
            var (_, daemon) = await OwnFlatsRunAsync("panel_at_end");
            await daemon.StartAsync(_flats, Request, null, None); // they run already: this starts nothing
            var own = (await daemon.GetRunStateAsync(_flats, None))!.GivesWay;
            await StopAsync(daemon, _flats);
            await daemon.StartAsync(_flats, Request, null, None); // the same ones, started by a person

            var persons = (await daemon.GetRunStateAsync(_flats, None))!.GivesWay;
            await RefusedAsync(daemon, _m42);

            Assert.That((own, persons), Is.EqualTo((true, false)));
            await StopAsync(daemon, _flats);
        }

        [Test]
        public async Task Of_flats_that_Ara_starts_and_a_plan_at_the_same_moment_the_plan_runs() {
            for (var round = 0; round < 100; round++) {
                var rig = TwoPlans().With(_flats, "Flats of tonight");
                rig.Calibration.Setup(c => c.GenerateMatchingFlatsAsync(It.IsAny<Guid>(), It.IsAny<MatchingFlatsRequestDto>(), It.IsAny<string?>(), It.IsAny<CancellationToken>()))
                    .ReturnsAsync(Flats(_flats));
                var daemon = rig.Daemon();
                using var together = new Barrier(2);
                await Task.WhenAll(
                    Task.Run(() => { together.SignalAndWait(); return daemon.ExecuteAutoFlatsAsync(Guid.NewGuid(), Guid.NewGuid(), "panel_at_end"); }),
                    Task.Run(() => { together.SignalAndWait(); return daemon.StartAsync(_m42, Request, null, None); }));
                await ReadsAsync(daemon, _m42, SequenceRunState.Running);

                var live = await daemon.UnfinishedRunIdsAsync(None);
                await StopAsync(daemon, _m42);
                await StopAsync(daemon, _flats);
                Assert.That(live, Is.EqualTo(new[] { _m42 }), $"round {round}");
            }
        }

        [Test]
        public async Task Flats_that_wait_do_not_let_a_plan_start_on_an_unverified_mount() {
            var (_, daemon) = await OwnFlatsRunAsync("sky_at_twilight");

            var refusal = await Assert.ThrowsAsync<RefusalException>(() => PressStartAsync(daemon, _m42));

            Assert.That(refusal!.Cause, Is.EqualTo(RefusalCatalog.MountPositionUnverified));
            Assert.That((await daemon.GetRunStateAsync(_flats, None))!.State, Is.EqualTo(SequenceRunState.Running), "nothing started, so the flats go on");
            await StopAsync(daemon, _flats);
        }

        [TestCase(false)]
        [TestCase(true)]
        public async Task A_plan_started_right_after_a_Stop_waits_for_the_last_step_and_says_so(bool theSamePlan) {
            var rig = TwoPlans();
            var saves = new TaskCompletionSource<int>(TaskCreationOptions.RunContinuationsAsynchronously);
            rig.Camera.Setup(c => c.FinishPendingSavesAsync()).Returns(saves.Task);
            var daemon = rig.Daemon();
            await daemon.StartAsync(_m31, Request, null, None);
            await ReadsAsync(daemon, _m31, SequenceRunState.Running);
            var next = theSamePlan ? _m31 : _m42;

            await StopAsync(daemon, _m31);
            Assert.That((await daemon.GetRunStateAsync(_m31, None))!.State, Is.EqualTo(SequenceRunState.Stopped), "Stop itself does not wait");
            await daemon.StartAsync(next, Request, null, None);

            Assert.That(await SoonAsync(async () => (await daemon.GetRunStateAsync(next, None))!.CurrentInstructionDescription is not null), Is.True);
            await Task.Delay(200);
            var waits = (await daemon.GetRunStateAsync(next, None))!;
            Assert.That((waits.State, waits.CurrentInstructionDescription), Is.EqualTo((SequenceRunState.Starting, "Waiting for the last step of the stopped plan to end")));
            saves.SetResult(0);
            await ReadsAsync(daemon, next, SequenceRunState.Running);
            await StopAsync(daemon, next);
        }

        [Test]
        public async Task A_plan_gives_up_when_the_last_step_of_the_stopped_plan_does_not_end_and_says_why() {
            var rig = TwoPlans();
            var saves = new TaskCompletionSource<int>(TaskCreationOptions.RunContinuationsAsynchronously);
            rig.Camera.Setup(c => c.FinishPendingSavesAsync()).Returns(saves.Task);
            var daemon = rig.Daemon();
            daemon.RigWaitLimit = TimeSpan.FromMilliseconds(500);
            await daemon.StartAsync(_m31, Request, null, None);
            await ReadsAsync(daemon, _m31, SequenceRunState.Running);
            await StopAsync(daemon, _m31);

            await daemon.StartAsync(_m42, Request, null, None);

            await ReadsAsync(daemon, _m42, SequenceRunState.Failed);
            var ended = (await daemon.GetRunStateAsync(_m42, None))!;
            Assert.That((ended.ReasonCode, ended.ReasonText),
                Is.EqualTo(("rig_not_free", "The plan did not start: the last step of the stopped plan did not end in time. Wait a moment, then start the plan again.")));
            Assert.That(string.Join(", ", rig.Events.Where(e => e.Sequence == _m42.ToString()).Select(e => e.Type)), Does.Not.Contain("sequence.started"), "no step of it has run");
            saves.SetResult(0);
        }

        [Test]
        public async Task A_stopped_plan_whose_last_step_never_ends_is_not_waited_for_for_ever() {
            var rig = TwoPlans();
            var saves = new TaskCompletionSource<int>(TaskCreationOptions.RunContinuationsAsynchronously);
            rig.Camera.Setup(c => c.FinishPendingSavesAsync()).Returns(saves.Task);
            var daemon = rig.Daemon();
            daemon.StoppedRunSavesWait = TimeSpan.FromHours(1);
            daemon.LastStepLimit = TimeSpan.FromSeconds(1);
            await daemon.StartAsync(_m31, Request, null, None);
            Assert.That(await SoonAsync(() => Task.FromResult(rig.Sessions.HasAny)), Is.True, "the run opens its session");
            await StopAsync(daemon, _m31);
            Assert.That(rig.Sessions.HasAny, Is.True, "its last step still holds the mount");

            Assert.That(await SoonAsync(() => Task.FromResult(!rig.Told.IsEmpty)), Is.True, "the person hears of it");
            Assert.That((rig.Told.Single().Title, rig.Sessions.HasAny), Is.EqualTo(("A plan did not stop as it should", false)));
            Assert.That(rig.Told.Single().Message, Does.EndWith("Check the mount and the camera before you start another plan."));
            daemon.RigWaitLimit = TimeSpan.FromMilliseconds(200);
            await daemon.StartAsync(_m42, Request, null, None);
            await ReadsAsync(daemon, _m42, SequenceRunState.Running);
            saves.SetResult(0);
            await Task.Delay(300);
            Assert.That(rig.Events.Count(e => e.Sequence == _m31.ToString() && e.Type == "sequence.stopped"), Is.EqualTo(1), "reported as over once");
            await StopAsync(daemon, _m42);
        }

        [Test]
        public async Task A_plan_that_waits_already_begins_when_Ara_gives_up_on_the_stopped_one() {
            var rig = TwoPlans();
            var saves = new TaskCompletionSource<int>(TaskCreationOptions.RunContinuationsAsynchronously);
            rig.Camera.Setup(c => c.FinishPendingSavesAsync()).Returns(saves.Task);
            var daemon = rig.Daemon();
            daemon.StoppedRunSavesWait = TimeSpan.FromHours(1);
            daemon.LastStepLimit = TimeSpan.FromSeconds(2);
            await daemon.StartAsync(_m31, Request, null, None);
            await ReadsAsync(daemon, _m31, SequenceRunState.Running);
            await StopAsync(daemon, _m31);

            await daemon.StartAsync(_m42, Request, null, None);
            Assert.That(await SoonAsync(async () => (await daemon.GetRunStateAsync(_m42, None))!.CurrentInstructionDescription is not null), Is.True, "it waits");
            Assert.That(rig.Told, Is.Empty, "precondition: Ara has not given up yet");

            await ReadsAsync(daemon, _m42, SequenceRunState.Running);
            Assert.That(await SoonAsync(() => Task.FromResult(!rig.Told.IsEmpty)), Is.True, "the person hears of it");
            Assert.That(rig.Told.Single().Message, Does.EndWith("The next plan starts now. Check the mount and the camera."));
            Assert.That(saves.Task.IsCompleted, Is.False, "the last step has not ended");
            saves.SetResult(0);
            await StopAsync(daemon, _m42);
        }

        /// <summary>The start route, on a mount whose position is unverified, for a plan that moves it.</summary>
        private static async Task PressStartAsync(SequencerService daemon, Guid id) {
            var mount = new Mock<ITelescopeService>();
            mount.Setup(m => m.PositionUnverifiedRefusalAsync(It.IsAny<CancellationToken>()))
                .ReturnsAsync(TelescopeService.PositionUnverifiedRefusal("at_home_on_connect", canFindHome: true));
            var sequencer = new Mock<ISequencerService>();
            sequencer.Setup(s => s.StartBeginsNothing(It.IsAny<Guid>())).Returns((Guid id) => daemon.StartBeginsNothing(id));
            sequencer.Setup(s => s.PlanMovesMountAsync(It.IsAny<Guid>(), It.IsAny<CancellationToken>())).ReturnsAsync(true);
            sequencer.Setup(s => s.StartAsync(It.IsAny<Guid>(), It.IsAny<SequenceStartRequestDto>(), It.IsAny<string?>(), It.IsAny<CancellationToken>()))
                .Returns((Guid id, SequenceStartRequestDto r, string? key, CancellationToken ct) => daemon.StartAsync(id, r, key, ct));
            await SequenceEndpoints.StartSequenceAsync(id, Request, null, sequencer.Object,
                new Mock<IBahtinovFocusService>().Object, new Mock<ICameraService>().Object, None, telescope: mount.Object);
        }
    }
}
