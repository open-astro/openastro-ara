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
using OpenAstroAra.Sequencer.Conditions;
using OpenAstroAra.Sequencer.Connections;
using OpenAstroAra.Sequencer.Container;
using OpenAstroAra.Sequencer.SequenceItem.Imaging;
using OpenAstroAra.Sequencer.SequenceItem.Utility;
using OpenAstroAra.Sequencer.Serialization;
using OpenAstroAra.Server.Contracts;
using OpenAstroAra.Server.Contracts.WsEvents;
using OpenAstroAra.Server.Services;
using System;
using System.Collections.Generic;
using System.Linq;
using System.Text.Json;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Test {

    /// <summary>
    /// §38.9 — live mid-run sequence editing. Verifies the safety envelope
    /// (pending-only, after-current-only, teardown refusal), that an accepted
    /// add actually EXECUTES in the same run, that removes prevent execution,
    /// that progress totals re-base, and that the persisted body tracks the
    /// edited tree.
    /// </summary>
    [TestFixture]
    public class SequencerLiveEditTest {

        private static readonly SequenceStartRequestDto StartReq = new(DryRun: false, StartFromInstructionIndex: null, ContinueOnRecoverableErrors: false);

        private static JsonElement Serialize(SequentialContainer container) {
            var converter = new SequenceJsonConverter(HeadlessSequencerFactory.WithDefaults());
            using var doc = JsonDocument.Parse(converter.Serialize(container));
            return doc.RootElement.Clone();
        }

        private static JsonElement BuildBody(Action<SequentialContainer>? populate = null) {
            var root = new SequentialContainer { Name = "Live-edit test sequence" };
            populate?.Invoke(root);
            return Serialize(root);
        }

        /// <summary>A container fragment holding one annotation — the "target block" shape §38.9 adds.</summary>
        private static JsonElement Fragment(string name) {
            var block = new SequentialContainer { Name = name };
            block.Items.Add(new Annotation { Name = $"{name}-note" });
            return Serialize(block);
        }

        private static (SequencerService Svc, RecordingSequenceStore Store) BuildService(Guid id, JsonElement body, IWsBroadcaster? ws = null) {
            var factory = HeadlessSequencerFactory.WithDefaults();
            var store = new RecordingSequenceStore(id, body);
            var svc = new SequencerService(new SequenceBodyDeserializer(factory), ws: ws, sequencesResolver: () => store, checkpoint: null);
            return (svc, store);
        }

        /// <summary>Records (type, payload) so the live-edit frame's fields can be asserted.</summary>
        private sealed class RecordingWsBroadcaster : IWsBroadcaster {
            private readonly System.Collections.Concurrent.ConcurrentQueue<(string Type, JsonElement Payload)> _records = new();
            public System.Collections.Generic.IReadOnlyCollection<(string Type, JsonElement Payload)> Records => _records;
            public long CurrentSequence => _records.Count;
            public Task PublishAsync(OpenAstroAra.Server.Contracts.WsEvents.WsEvent eventType, JsonElement payload, CancellationToken ct) {
                _records.Enqueue((eventType, payload));
                return Task.CompletedTask;
            }
        }

        /// <summary>Waits until the plan's wait step runs. The run reads Running before its first step starts,
        /// and an edit in between may still touch every step; the step's progress comes from inside it.</summary>
        private static async Task WaitForRunningAsync(SequencerService svc, Guid id) {
            SequenceRunStateDto? s = null;
            for (var i = 0; i < 250; i++) {
                s = await svc.GetRunStateAsync(id, CancellationToken.None);
                if (s is { State: SequenceRunState.Running, CurrentInstructionProgress: not null }) return;
                await Task.Delay(20);
            }
            Assert.Fail($"the wait step never ran (state {s?.State.ToString() ?? "no run"})");
        }

        private static async Task<SequenceRunStateDto?> WaitForTerminalAsync(SequencerService svc, Guid id) {
            for (var i = 0; i < 500; i++) { // up to ~10s — slow-leaf tests hold the run open ~2s
                var s = await svc.GetRunStateAsync(id, CancellationToken.None);
                if (s is not null && s.State is SequenceRunState.Completed or SequenceRunState.Failed or SequenceRunState.Stopped) {
                    return s;
                }
                await Task.Delay(20);
            }
            return await svc.GetRunStateAsync(id, CancellationToken.None);
        }

        [Test]
        public async Task The_run_items_changed_frame_carries_the_estimated_seconds() {
            // #1068 — the live-edit frame publishes the sequencer's estimate alongside the rebased
            // totals (delete the two lines in EmitRunItemsChangedAsync and this fails).
            var id = Guid.NewGuid();
            var ws = new RecordingWsBroadcaster();
            var (svc, _) = BuildService(id, BuildBody(c => {
                c.Items.Add(new WaitForTimeSpan { Time = 2 });
            }), ws);
            await svc.StartAsync(id, StartReq, null, CancellationToken.None);
            await WaitForRunningAsync(svc, id);

            var result = await svc.AddRunItemAsync(id,
                new SequenceRunItemAddRequestDto(ParentPath: [], Index: null, Item: Fragment("late-target")),
                null, CancellationToken.None);
            Assert.That(result.Outcome, Is.EqualTo(SequenceLiveEditOutcome.Applied), result.Reason);

            var frame = ws.Records.LastOrDefault(r => r.Type == WsEventCatalog.SequenceRunItemsChanged);
            Assert.That(frame.Type, Is.EqualTo(WsEventCatalog.SequenceRunItemsChanged.Token), "the edit published its frame");
            Assert.That(frame.Payload.GetProperty("estimated_total_seconds").GetDouble(), Is.GreaterThan(0),
                "the appended block joins the sequencer's total");
            Assert.That(frame.Payload.GetProperty("estimated_remaining_seconds").GetDouble(), Is.GreaterThan(0));
            await WaitForTerminalAsync(svc, id);
        }

        [Test]
        public async Task Appended_block_joins_the_live_run_executes_and_rebases_totals() {
            var id = Guid.NewGuid();
            var (svc, store) = BuildService(id, BuildBody(c => {
                c.Items.Add(new WaitForTimeSpan { Time = 2 });
            }));
            await svc.StartAsync(id, StartReq, null, CancellationToken.None);
            await WaitForRunningAsync(svc, id);

            var before = await svc.GetRunStateAsync(id, CancellationToken.None);
            var result = await svc.AddRunItemAsync(id,
                new SequenceRunItemAddRequestDto(ParentPath: [], Index: null, Item: Fragment("late-target")),
                null, CancellationToken.None);

            Assert.That(result.Outcome, Is.EqualTo(SequenceLiveEditOutcome.Applied), result.Reason);
            Assert.That(result.Sequence, Is.Not.Null, "the updated stored dto rides the Applied result");
            Assert.That(store.ReplacedBody, Is.Not.Null, "the edit persisted the re-serialized live tree");
            Assert.That(store.ReplacedBody!.Value.GetRawText(), Does.Contain("late-target"));
            Assert.That(store.ReplacedBody!.Value.GetProperty("schemaVersion").GetString(),
                Is.EqualTo("openastroara-sequence-v1"), "the ARA schema marker is re-added on serialize");

            var after = await svc.GetRunStateAsync(id, CancellationToken.None);
            Assert.That(after!.InstructionsTotal, Is.GreaterThan(before!.InstructionsTotal),
                "the progress denominator re-bases onto the edited plan");

            var terminal = await WaitForTerminalAsync(svc, id);
            Assert.That(terminal!.State, Is.EqualTo(SequenceRunState.Completed));
            Assert.That(terminal.InstructionsCompleted, Is.EqualTo(after.InstructionsTotal),
                "the appended leaf executed as part of the same run");
        }

        [Test]
        public async Task Removed_pending_item_never_executes() {
            var id = Guid.NewGuid();
            // The pending ExternalScript would FAIL if executed — its absence from
            // the failure feed proves the removal actually prevented execution.
            var (svc, store) = BuildService(id, BuildBody(c => {
                c.Items.Add(new WaitForTimeSpan { Time = 2 });
                c.Items.Add(new ExternalScript { Name = "Poison", Script = "/definitely/not/a/real/command-xyz" });
            }));
            await svc.StartAsync(id, StartReq, null, CancellationToken.None);
            await WaitForRunningAsync(svc, id);

            var result = await svc.RemoveRunItemAsync(id,
                new SequenceRunItemRemoveRequestDto(Path: [1]), null, CancellationToken.None);

            Assert.That(result.Outcome, Is.EqualTo(SequenceLiveEditOutcome.Applied), result.Reason);
            Assert.That(store.ReplacedBody!.Value.GetRawText(), Does.Not.Contain("command-xyz"));

            var terminal = await WaitForTerminalAsync(svc, id);
            Assert.That(terminal!.State, Is.EqualTo(SequenceRunState.Completed));
            Assert.That(terminal.InstructionsTotal, Is.EqualTo(1), "only the slow leaf remains");
        }

        [Test]
        public async Task The_running_item_is_not_removable() {
            var id = Guid.NewGuid();
            var (svc, _) = BuildService(id, BuildBody(c => {
                c.Items.Add(new WaitForTimeSpan { Time = 2 });
                c.Items.Add(new Annotation { Name = "later" });
            }));
            await svc.StartAsync(id, StartReq, null, CancellationToken.None);
            await WaitForRunningAsync(svc, id);

            var result = await svc.RemoveRunItemAsync(id,
                new SequenceRunItemRemoveRequestDto(Path: [0]), null, CancellationToken.None);

            Assert.That(result.Outcome, Is.EqualTo(SequenceLiveEditOutcome.ItemAlreadyStarted));
            await WaitForTerminalAsync(svc, id);
        }

        [Test]
        public async Task Inserting_at_or_before_the_running_position_is_refused() {
            var id = Guid.NewGuid();
            var (svc, _) = BuildService(id, BuildBody(c => {
                c.Items.Add(new WaitForTimeSpan { Time = 2 });
                c.Items.Add(new Annotation { Name = "later" });
            }));
            await svc.StartAsync(id, StartReq, null, CancellationToken.None);
            await WaitForRunningAsync(svc, id);

            var result = await svc.AddRunItemAsync(id,
                new SequenceRunItemAddRequestDto(ParentPath: [], Index: 0, Item: Fragment("queue-jumper")),
                null, CancellationToken.None);

            Assert.That(result.Outcome, Is.EqualTo(SequenceLiveEditOutcome.InvalidPath));
            await WaitForTerminalAsync(svc, id);
        }

        [Test]
        public async Task Pending_items_reorder_but_not_above_the_running_floor() {
            var id = Guid.NewGuid();
            var (svc, store) = BuildService(id, BuildBody(c => {
                c.Items.Add(new WaitForTimeSpan { Time = 2 });
                // Named CONTAINERS as the reorder markers — container names serialize
                // into the body (bare item names don't), so the persisted order is assertable.
                c.Items.Add(new SequentialContainer { Name = "alpha" });
                c.Items.Add(new SequentialContainer { Name = "beta" });
            }));
            await svc.StartAsync(id, StartReq, null, CancellationToken.None);
            await WaitForRunningAsync(svc, id);

            var above = await svc.MoveRunItemAsync(id,
                new SequenceRunItemMoveRequestDto(Path: [2], NewIndex: 0), null, CancellationToken.None);
            Assert.That(above.Outcome, Is.EqualTo(SequenceLiveEditOutcome.InvalidPath),
                "the slot of the running item is locked");

            var legal = await svc.MoveRunItemAsync(id,
                new SequenceRunItemMoveRequestDto(Path: [2], NewIndex: 1), null, CancellationToken.None);
            Assert.That(legal.Outcome, Is.EqualTo(SequenceLiveEditOutcome.Applied), legal.Reason);

            var raw = store.ReplacedBody!.Value.GetRawText();
            Assert.That(raw.IndexOf("beta", StringComparison.Ordinal),
                Is.LessThan(raw.IndexOf("alpha", StringComparison.Ordinal)),
                "the persisted body reflects the new order");
            await WaitForTerminalAsync(svc, id);
        }

        [Test]
        public async Task A_move_refreshes_the_cached_estimate_even_though_no_count_changed() {
            // #1155 — with the TTL pushed out to an hour, only a tree-version bump refreshes the cached
            // ETA pair. A move changes no count (UpdateProgress sees nothing), so without NoteTreeChanged
            // the run state kept serving the figure cached at start; a fresh walk credits the running
            // wait's elapsed time, so the remaining figure must have moved.
            var id = Guid.NewGuid();
            var (svc, _) = BuildService(id, BuildBody(c => {
                // 8 s: the move below lands well inside the wait even on a slow runner.
                c.Items.Add(new WaitForTimeSpan { Time = 8 });
                c.Items.Add(new SequentialContainer { Name = "alpha" });
                c.Items.Add(new SequentialContainer { Name = "beta" });
            }));
            svc.EstimateCacheTtlMsForTests = 3_600_000;
            await svc.StartAsync(id, StartReq, null, CancellationToken.None);
            await WaitForRunningAsync(svc, id);
            var before = (await svc.GetRunStateAsync(id, CancellationToken.None))!.EstimatedRemainingSeconds!.Value;
            await Task.Delay(800);

            var moved = await svc.MoveRunItemAsync(id,
                new SequenceRunItemMoveRequestDto(Path: [2], NewIndex: 1), null, CancellationToken.None);
            Assert.That(moved.Outcome, Is.EqualTo(SequenceLiveEditOutcome.Applied), moved.Reason);

            var after = (await svc.GetRunStateAsync(id, CancellationToken.None))!.EstimatedRemainingSeconds!.Value;
            Assert.That(after, Is.LessThan(before), "the move invalidated the hour-long cache: a fresh walk credits the elapsed wait");
            await WaitForTerminalAsync(svc, id);
        }

        [Test]
        public async Task Edits_after_the_run_ends_are_refused() {
            var id = Guid.NewGuid();
            var (svc, _) = BuildService(id, BuildBody(c => {
                c.Items.Add(new Annotation { Name = "quick" });
            }));
            await svc.StartAsync(id, StartReq, null, CancellationToken.None);
            var terminal = await WaitForTerminalAsync(svc, id);
            Assert.That(terminal!.State, Is.EqualTo(SequenceRunState.Completed));

            var result = await svc.AddRunItemAsync(id,
                new SequenceRunItemAddRequestDto(ParentPath: [], Index: null, Item: Fragment("too-late")),
                null, CancellationToken.None);
            Assert.That(result.Outcome, Is.EqualTo(SequenceLiveEditOutcome.NoActiveRun));
        }

        [Test]
        public async Task A_malformed_fragment_is_refused_without_touching_the_run() {
            var id = Guid.NewGuid();
            var (svc, store) = BuildService(id, BuildBody(c => {
                c.Items.Add(new WaitForTimeSpan { Time = 2 });
            }));
            await svc.StartAsync(id, StartReq, null, CancellationToken.None);
            await WaitForRunningAsync(svc, id);

            using var notAnObject = JsonDocument.Parse("42");
            var result = await svc.AddRunItemAsync(id,
                new SequenceRunItemAddRequestDto(ParentPath: [], Index: null, Item: notAnObject.RootElement.Clone()),
                null, CancellationToken.None);

            Assert.That(result.Outcome, Is.EqualTo(SequenceLiveEditOutcome.InvalidItem));
            Assert.That(store.ReplacedBody, Is.Null, "nothing persisted for a refused edit");
            await WaitForTerminalAsync(svc, id);
        }

        [Test]
        public async Task A_bad_path_is_refused_with_InvalidPath() {
            var id = Guid.NewGuid();
            var (svc, _) = BuildService(id, BuildBody(c => {
                c.Items.Add(new WaitForTimeSpan { Time = 2 });
            }));
            await svc.StartAsync(id, StartReq, null, CancellationToken.None);
            await WaitForRunningAsync(svc, id);

            var result = await svc.RemoveRunItemAsync(id,
                new SequenceRunItemRemoveRequestDto(Path: [7]), null, CancellationToken.None);
            Assert.That(result.Outcome, Is.EqualTo(SequenceLiveEditOutcome.InvalidPath));
            await WaitForTerminalAsync(svc, id);
        }

        [Test]
        public async Task A_retried_add_with_the_same_idempotency_key_applies_once() {
            var id = Guid.NewGuid();
            var (svc, _) = BuildService(id, BuildBody(c => {
                c.Items.Add(new WaitForTimeSpan { Time = 2 });
            }));
            await svc.StartAsync(id, StartReq, null, CancellationToken.None);
            await WaitForRunningAsync(svc, id);

            var request = new SequenceRunItemAddRequestDto(ParentPath: [], Index: null, Item: Fragment("retried-target"));
            var first = await svc.AddRunItemAsync(id, request, "retry-key-1", CancellationToken.None);
            var totalAfterFirst = (await svc.GetRunStateAsync(id, CancellationToken.None))!.InstructionsTotal;
            var second = await svc.AddRunItemAsync(id, request, "retry-key-1", CancellationToken.None);

            Assert.That(first.Outcome, Is.EqualTo(SequenceLiveEditOutcome.Applied), first.Reason);
            Assert.That(second.Outcome, Is.EqualTo(SequenceLiveEditOutcome.Applied), "the replay reports the original outcome");
            Assert.That((await svc.GetRunStateAsync(id, CancellationToken.None))!.InstructionsTotal,
                Is.EqualTo(totalAfterFirst), "the retry must not double-insert");
            await WaitForTerminalAsync(svc, id);
        }

        [Test]
        public async Task An_item_removed_during_a_pause_does_not_execute_on_resume() {
            // Review #871 r3 — the strategy picks `next` BEFORE awaiting the
            // pause gate, so a live remove during the pause detaches an item the
            // loop still holds. The strategy's resume re-validation must re-pick
            // instead of running the deleted (would-fail) item.
            var id = Guid.NewGuid();
            var ws = new RecordingWs();
            var factory = HeadlessSequencerFactory.WithDefaults();
            var deserializer = new SequenceBodyDeserializer(factory);
            var store = new RecordingSequenceStore(id, BuildBody(c => {
                c.Items.Add(new WaitForTimeSpan { Time = 1 });
                c.Items.Add(new ExternalScript { Name = "Poison", Script = "/definitely/not/a/real/command-xyz" });
                c.Items.Add(new Annotation { Name = "after" });
            }));
            var svc = new SequencerService(deserializer, ws: ws, sequencesResolver: () => store, checkpoint: null);

            await svc.StartAsync(id, StartReq, null, CancellationToken.None);
            await WaitForRunningAsync(svc, id);
            // Arm the pause during the slow leaf; the engine suspends at the
            // boundary AFTER it — with the poison item already picked as `next`.
            await svc.PauseAsync(id, null, CancellationToken.None);
            for (var i = 0; i < 250; i++) {
                var s = await svc.GetRunStateAsync(id, CancellationToken.None);
                if (s?.State == SequenceRunState.Paused) break;
                await Task.Delay(20);
            }
            Assert.That((await svc.GetRunStateAsync(id, CancellationToken.None))!.State,
                Is.EqualTo(SequenceRunState.Paused), "the engine must actually suspend first");

            var removed = await svc.RemoveRunItemAsync(id,
                new SequenceRunItemRemoveRequestDto(Path: [1]), null, CancellationToken.None);
            Assert.That(removed.Outcome, Is.EqualTo(SequenceLiveEditOutcome.Applied), removed.Reason);

            await svc.ResumeAsync(id, null, null, CancellationToken.None);
            var terminal = await WaitForTerminalAsync(svc, id);
            Assert.That(terminal!.State, Is.EqualTo(SequenceRunState.Completed));
            Assert.That(ws.Events, Does.Not.Contain("sequence.instruction_failed"),
                "the removed poison item must not have executed after resume");
            Assert.That(terminal.InstructionsTotal, Is.EqualTo(2), "slow leaf + annotation remain");
        }

        [Test]
        public async Task Appending_into_a_finished_sub_container_is_refused() {
            var id = Guid.NewGuid();
            // Block A (an annotation) completes immediately; the slow leaf then
            // holds the run open. A's strategy loop has exited — an accepted
            // append into it would sit CREATED forever, so it must refuse.
            var (svc, store) = BuildService(id, BuildBody(c => {
                var blockA = new SequentialContainer { Name = "block-a" };
                blockA.Items.Add(new Annotation { Name = "quick" });
                c.Items.Add(blockA);
                c.Items.Add(new WaitForTimeSpan { Time = 2 });
            }));
            await svc.StartAsync(id, StartReq, null, CancellationToken.None);
            await WaitForRunningAsync(svc, id);
            // Ensure block A has fully finished (its leaf is terminal) before editing.
            for (var i = 0; i < 100; i++) {
                var s = await svc.GetRunStateAsync(id, CancellationToken.None);
                if ((s?.InstructionsCompleted ?? 0) >= 1) break;
                await Task.Delay(20);
            }

            var result = await svc.AddRunItemAsync(id,
                new SequenceRunItemAddRequestDto(ParentPath: [0], Index: null, Item: Fragment("too-late-block")),
                null, CancellationToken.None);

            Assert.That(result.Outcome, Is.EqualTo(SequenceLiveEditOutcome.ItemAlreadyStarted));
            Assert.That(store.ReplacedBody, Is.Null);
            var terminal = await WaitForTerminalAsync(svc, id);
            Assert.That(terminal!.State, Is.EqualTo(SequenceRunState.Completed));
        }

        [Test]
        public async Task A_fragment_whose_lifecycle_hook_throws_is_rolled_back_and_refused() {
            var id = Guid.NewGuid();
            var factory = HeadlessSequencerFactory.WithDefaults();
            factory.Containers.Add(new ThrowingInitContainer());
            var converter = new SequenceJsonConverter(factory);
            // The fragment CONTAINER's own hook throws (children only initialize
            // when their block executes, so the container is the surface the
            // live-add's hook call touches).
            using var fragmentDoc = JsonDocument.Parse(
                converter.Serialize(new ThrowingInitContainer { Name = "poisoned-block" }));

            var store = new RecordingSequenceStore(id, BuildBodyWith(factory, c => {
                c.Items.Add(new WaitForTimeSpan { Time = 2 });
            }));
            var svc = new SequencerService(new SequenceBodyDeserializer(factory),
                ws: null, sequencesResolver: () => store, checkpoint: null);
            await svc.StartAsync(id, StartReq, null, CancellationToken.None);
            await WaitForRunningAsync(svc, id);
            var totalBefore = (await svc.GetRunStateAsync(id, CancellationToken.None))!.InstructionsTotal;

            var result = await svc.AddRunItemAsync(id,
                new SequenceRunItemAddRequestDto(ParentPath: [], Index: null, Item: fragmentDoc.RootElement.Clone()),
                null, CancellationToken.None);

            Assert.That(result.Outcome, Is.EqualTo(SequenceLiveEditOutcome.InvalidItem),
                "a throwing lifecycle hook must refuse cleanly, not fault the request");
            Assert.That(store.ReplacedBody, Is.Null, "nothing persisted for the rolled-back splice");
            var after = await svc.GetRunStateAsync(id, CancellationToken.None);
            Assert.That(after!.InstructionsTotal, Is.EqualTo(totalBefore),
                "the splice was rolled back — plan shape unchanged");
            var terminal = await WaitForTerminalAsync(svc, id);
            Assert.That(terminal!.State, Is.EqualTo(SequenceRunState.Completed));
        }

        [Test]
        public async Task A_persist_failure_reports_PersistFailed() {
            var id = Guid.NewGuid();
            var (svc, store) = BuildService(id, BuildBody(c => {
                c.Items.Add(new WaitForTimeSpan { Time = 2 });
            }));
            store.FailReplacements = true;
            await svc.StartAsync(id, StartReq, null, CancellationToken.None);
            await WaitForRunningAsync(svc, id);

            var result = await svc.AddRunItemAsync(id,
                new SequenceRunItemAddRequestDto(ParentPath: [], Index: null, Item: Fragment("unsaved")),
                null, CancellationToken.None);
            Assert.That(result.Outcome, Is.EqualTo(SequenceLiveEditOutcome.PersistFailed));
            await WaitForTerminalAsync(svc, id);
        }

        // ── #2168 — field edits on the live run (NINA: later steps use the new values) ──────────

        /// <summary>A TakeExposure prototype on mocks that records every frame's settings. The first
        /// frame waits for <see cref="ReleaseFirst"/>, so a test can edit or pause mid-frame.</summary>
        private sealed class ExposureRig {
            public readonly System.Collections.Concurrent.ConcurrentQueue<(double Time, int Gain)> Frames = new();
            public readonly TaskCompletionSource FirstStarted = new(TaskCreationOptions.RunContinuationsAsynchronously);
            public readonly TaskCompletionSource ReleaseFirst = new(TaskCreationOptions.RunContinuationsAsynchronously);
            public readonly HeadlessSequencerFactory Factory;
            public volatile bool CameraConnected = true;

            public ExposureRig(OpenAstroAra.Profile.Interfaces.IProfileService? profile = null,
                    IFilterWheelRole? wheel = null) {
                var connections = new Moq.Mock<IEquipmentConnections>();
                connections.Setup(c => c.IsKnown(EquipmentRole.FilterWheel)).Returns(wheel is not null);
                Factory = HeadlessSequencerFactory.WithDefaults(filterWheel: wheel, profileService: profile, equipmentConnections: connections.Object);
                var camera = new Moq.Mock<OpenAstroAra.Sequencer.Connections.ICameraRole>();
                camera.Setup(c => c.GetReading()).Returns(() => new OpenAstroAra.Sequencer.Connections.CameraReading(CameraConnected));
                var imaging = new Moq.Mock<OpenAstroAra.Sequencer.Connections.IImagingRole>();
                imaging.Setup(m => m.CaptureImage(Moq.It.IsAny<OpenAstroAra.Equipment.Model.CaptureSequence>(), Moq.It.IsAny<CancellationToken>(),
                        Moq.It.IsAny<IProgress<OpenAstroAra.Core.Model.ApplicationStatus>?>(), Moq.It.IsAny<string>()))
                    .Returns(async (OpenAstroAra.Equipment.Model.CaptureSequence s, CancellationToken _, IProgress<OpenAstroAra.Core.Model.ApplicationStatus>? _, string _) => {
                        var first = Frames.IsEmpty;
                        Frames.Enqueue((s.ExposureTime, s.Gain));
                        if (first) {
                            FirstStarted.TrySetResult();
                            await ReleaseFirst.Task;
                        }
                    });
                var stock = Factory.Items.OfType<TakeExposure>().ToList();
                foreach (var s in stock) Factory.Items.Remove(s);
                Factory.Items.Add(new TakeExposure(camera.Object, imaging.Object));
            }

            /// <summary>Body: one "Imaging" block looping <paramref name="iterations"/> × a 5 s frame,
            /// then whatever <paramref name="after"/> adds to the top.</summary>
            public JsonElement Body(int iterations, Action<SequentialContainer>? after = null) => BuildBodyWith(Factory, root => {
                var block = new SequentialContainer { Name = "Imaging" };
                block.Add(new LoopCondition { Iterations = iterations });
                var exposure = (TakeExposure)Factory.Items.OfType<TakeExposure>().First().Clone();
                exposure.ExposureTime = 5;
                block.Add(exposure);
                root.Add(block);
                after?.Invoke(root);
            });

            public (SequencerService Svc, RecordingSequenceStore Store) Service(Guid id, int iterations, Action<SequentialContainer>? after = null) {
                var store = new RecordingSequenceStore(id, Body(iterations, after));
                var svc = new SequencerService(new SequenceBodyDeserializer(Factory), ws: null, sequencesResolver: () => store, checkpoint: null);
                return (svc, store);
            }
        }

        private static readonly double[] FiveThen180Twice = [5.0, 180.0, 180.0];
        private static readonly double[] FiveThen180 = [5.0, 180.0];

        private static SequenceRunFieldChangeDto ExposureField(string key, object value) =>
            new(Path: [0, 0], Target: "item", Index: null, Key: key, Value: JsonSerializer.SerializeToElement(value));

        private static SequenceRunFieldsRequestDto Fields(params SequenceRunFieldChangeDto[] changes) => new(changes);

        private static async Task WaitForStateAsync(SequencerService svc, Guid id, SequenceRunState state) {
            for (var i = 0; i < 250; i++) {
                if ((await svc.GetRunStateAsync(id, CancellationToken.None))?.State == state) return;
                await Task.Delay(20);
            }
            Assert.Fail($"run never reached {state}");
        }

        /// <summary>Pause after this frame, armed during frame 1; the frame finishes and the run parks at
        /// the boundary. A plain Pause would stop frame 1 and take it again on Resume (#2172).</summary>
        private static async Task PauseAfterFirstFrameAsync(SequencerService svc, Guid id, ExposureRig rig) {
            await svc.StartAsync(id, StartReq, null, CancellationToken.None);
            await rig.FirstStarted.Task.WaitAsync(TimeSpan.FromSeconds(5));
            await svc.PauseAsync(id, afterFrame: true, null, CancellationToken.None);
            rig.ReleaseFirst.TrySetResult();
            await WaitForStateAsync(svc, id, SequenceRunState.Paused);
        }

        [Test]
        public async Task Changed_exposure_time_while_paused_is_used_by_later_frames() {
            // The rig, 2026-11-21: paused Imaging ×60 at 5 s, set 180 s, resumed — frames stayed 5 s.
            var id = Guid.NewGuid();
            var rig = new ExposureRig();
            var (svc, _) = rig.Service(id, iterations: 3);
            await PauseAfterFirstFrameAsync(svc, id, rig);

            var result = await svc.SetRunFieldsAsync(id, Fields(ExposureField("ExposureTime", 180.0)), null, CancellationToken.None);
            Assert.That(result.Outcome, Is.EqualTo(SequenceLiveEditOutcome.Applied), result.Reason);

            await svc.ResumeAsync(id, null, null, CancellationToken.None);
            var terminal = await WaitForTerminalAsync(svc, id);
            Assert.That(terminal!.State, Is.EqualTo(SequenceRunState.Completed));
            Assert.That(rig.Frames.Select(f => f.Time), Is.EqualTo(FiveThen180Twice),
                "the finished frame stays 5 s, the loop's later frames use 180 s, and the loop still runs 3 times");
        }

        [Test]
        public async Task Changed_exposure_time_while_running_spares_the_frame_in_hand() {
            var id = Guid.NewGuid();
            var rig = new ExposureRig();
            var (svc, _) = rig.Service(id, iterations: 2);
            await svc.StartAsync(id, StartReq, null, CancellationToken.None);
            await rig.FirstStarted.Task.WaitAsync(TimeSpan.FromSeconds(5));

            var result = await svc.SetRunFieldsAsync(id, Fields(ExposureField("ExposureTime", 180.0)), null, CancellationToken.None);
            Assert.That(result.Outcome, Is.EqualTo(SequenceLiveEditOutcome.Applied), result.Reason);
            rig.ReleaseFirst.TrySetResult();

            await WaitForTerminalAsync(svc, id);
            Assert.That(rig.Frames.Select(f => f.Time), Is.EqualTo(FiveThen180));
        }

        [Test]
        public async Task Loop_iterations_edit_extends_the_running_loop() {
            var id = Guid.NewGuid();
            var rig = new ExposureRig();
            var (svc, _) = rig.Service(id, iterations: 2);
            await PauseAfterFirstFrameAsync(svc, id, rig);

            var result = await svc.SetRunFieldsAsync(id, Fields(new SequenceRunFieldChangeDto(
                Path: [0], Target: "condition", Index: 0, Key: "Iterations", Value: JsonSerializer.SerializeToElement(4))),
                null, CancellationToken.None);
            Assert.That(result.Outcome, Is.EqualTo(SequenceLiveEditOutcome.Applied), result.Reason);

            await svc.ResumeAsync(id, null, null, CancellationToken.None);
            await WaitForTerminalAsync(svc, id);
            Assert.That(rig.Frames, Has.Count.EqualTo(4), "the loop's finished frame counts toward the new total of 4");
        }

        [Test]
        public async Task Field_edit_is_persisted_to_the_stored_body() {
            var id = Guid.NewGuid();
            var rig = new ExposureRig();
            var (svc, store) = rig.Service(id, iterations: 3);
            await PauseAfterFirstFrameAsync(svc, id, rig);

            var result = await svc.SetRunFieldsAsync(id, Fields(ExposureField("ExposureTime", 180.0)), null, CancellationToken.None);
            Assert.That(result.Outcome, Is.EqualTo(SequenceLiveEditOutcome.Applied), result.Reason);

            var raw = store.ReplacedBody!.Value.GetRawText();
            Assert.That(raw, Does.Contain("\"ExposureTime\":180"), "the stored file matches the running plan");
            Assert.That(raw, Does.Contain("\"ExposureCount\":1"), "the run's own frame count is kept, not reset");
            await svc.StopAsync(id, null, CancellationToken.None);
            await WaitForTerminalAsync(svc, id);
        }

        [Test]
        public async Task Invalid_value_is_refused_and_rolled_back() {
            var id = Guid.NewGuid();
            var rig = new ExposureRig();
            var (svc, store) = rig.Service(id, iterations: 2);
            await PauseAfterFirstFrameAsync(svc, id, rig);

            // All or nothing: the good gain change rides with the bad exposure and is undone too.
            var result = await svc.SetRunFieldsAsync(id, Fields(ExposureField("Gain", 100), ExposureField("ExposureTime", 0.0)),
                null, CancellationToken.None);
            Assert.That(result.Outcome, Is.EqualTo(SequenceLiveEditOutcome.InvalidItem));
            Assert.That(result.Reason, Does.Contain("ExposureTime"));
            Assert.That(store.ReplacedBody, Is.Null, "nothing persisted for a refused edit");

            await svc.ResumeAsync(id, null, null, CancellationToken.None);
            await WaitForTerminalAsync(svc, id);
            Assert.That(rig.Frames, Is.EqualTo(new[] { (5.0, -1), (5.0, -1) }), "both old values came back");
        }

        [Test]
        public async Task A_problem_already_there_does_not_refuse_the_edit() {
            // The camera dropped during the pause: TakeExposure already fails Validate, and that is
            // not the edit's fault. The new exposure time is still taken.
            var id = Guid.NewGuid();
            var rig = new ExposureRig();
            var (svc, store) = rig.Service(id, iterations: 2);
            await PauseAfterFirstFrameAsync(svc, id, rig);
            rig.CameraConnected = false;

            var result = await svc.SetRunFieldsAsync(id, Fields(ExposureField("ExposureTime", 180.0)), null, CancellationToken.None);
            Assert.That(result.Outcome, Is.EqualTo(SequenceLiveEditOutcome.Applied), result.Reason);
            Assert.That(store.ReplacedBody!.Value.GetRawText(), Does.Contain("\"ExposureTime\":180"));
            await svc.StopAsync(id, null, CancellationToken.None);
            await WaitForTerminalAsync(svc, id);
        }

        [Test]
        public async Task Filter_change_asks_for_the_filter_that_was_sent_also_after_the_profile_names_its_own_anew() {
            // NINA lets a pending Switch Filter change mid-run. The client sends a copy of the filter, and the wheel finds
            // it. The profile's own Ha gets another name when the person renames the slot in Settings (#2450).
            var profile = new HeadlessProfileService();
            var filters = profile.ActiveProfile.FilterWheelSettings.FilterWheelFilters;
            filters.Add(new OpenAstroAra.Core.Model.Equipment.FilterInfo("L", 0, 0));
            filters.Add(new OpenAstroAra.Core.Model.Equipment.FilterInfo("Ha", 0, 4));
            var wheel = new Moq.Mock<IFilterWheelRole>();
            wheel.Setup(w => w.GetReading()).Returns(new FilterWheelReading(true, null));
            var changedTo = new System.Collections.Concurrent.ConcurrentQueue<OpenAstroAra.Core.Model.Equipment.FilterInfo>();
            wheel.Setup(w => w.ChangeFilter(Moq.It.IsAny<OpenAstroAra.Core.Model.Equipment.FilterInfo>(),
                    Moq.It.IsAny<IProgress<OpenAstroAra.Core.Model.ApplicationStatus>?>(), Moq.It.IsAny<CancellationToken>()))
                .Returns((OpenAstroAra.Core.Model.Equipment.FilterInfo f, IProgress<OpenAstroAra.Core.Model.ApplicationStatus>? _, CancellationToken _) => {
                    changedTo.Enqueue(f);
                    return Task.FromResult<OpenAstroAra.Core.Model.Equipment.FilterInfo?>(null);
                });
            var id = Guid.NewGuid();
            var rig = new ExposureRig(profile, wheel.Object);
            var (svc, _) = rig.Service(id, iterations: 1, after: root => {
                var sw = (OpenAstroAra.Sequencer.SequenceItem.FilterWheel.SwitchFilter)rig.Factory.Items
                    .OfType<OpenAstroAra.Sequencer.SequenceItem.FilterWheel.SwitchFilter>().First().Clone();
                sw.Filter = filters[0];
                root.Add(sw);
            });
            await PauseAfterFirstFrameAsync(svc, id, rig);

            var sent = JsonSerializer.SerializeToElement(new Dictionary<string, object> {
                ["$type"] = "OpenAstroAra.Core.Model.Equipment.FilterInfo, OpenAstroAra.Core",
                ["_name"] = "Ha", ["_focusOffset"] = 0, ["_position"] = 4,
            });
            var result = await svc.SetRunFieldsAsync(id, Fields(new SequenceRunFieldChangeDto(
                Path: [1], Target: "item", Index: null, Key: "Filter", Value: sent)), null, CancellationToken.None);
            Assert.That(result.Outcome, Is.EqualTo(SequenceLiveEditOutcome.Applied), result.Reason);
            filters[1].Name = "OIII";

            await svc.ResumeAsync(id, null, null, CancellationToken.None);
            await WaitForTerminalAsync(svc, id);
            Assert.That(changedTo.Select(f => (f.Name, f.Position)), Is.EqualTo(new[] { ("Ha", (short)4) }));
        }

        /// <summary>#2450: an import from the wheel changes the profile's filters under this lock. A read in the middle of it can throw,
        /// and the plan kept half of the edit.</summary>
        [Test]
        public async Task A_filter_change_waits_while_the_filters_of_the_wheel_are_imported() {
            var profile = new HeadlessProfileService();
            var filters = profile.ActiveProfile.FilterWheelSettings.FilterWheelFilters;
            filters.Add(new OpenAstroAra.Core.Model.Equipment.FilterInfo("L", 0, 0));
            filters.Add(new OpenAstroAra.Core.Model.Equipment.FilterInfo("Ha", 0, 4));
            var id = Guid.NewGuid();
            var rig = new ExposureRig(profile);
            var (svc, store) = rig.Service(id, iterations: 1, after: root => {
                var sw = (OpenAstroAra.Sequencer.SequenceItem.FilterWheel.SwitchFilter)rig.Factory.Items
                    .OfType<OpenAstroAra.Sequencer.SequenceItem.FilterWheel.SwitchFilter>().First().Clone();
                sw.Filter = filters[0];
                root.Add(sw);
            });
            await PauseAfterFirstFrameAsync(svc, id, rig);
            var change = Fields(new SequenceRunFieldChangeDto(Path: [1], Target: "item", Index: null, Key: "Filter",
                Value: JsonSerializer.SerializeToElement(new Dictionary<string, object> { ["_name"] = "Ha", ["_position"] = 4 })));

            Task<SequenceLiveEditResult> edit;
            lock (FilterWheelService.ProfileFiltersLock) {
                edit = Task.Run(() => svc.SetRunFieldsAsync(id, change, null, CancellationToken.None));
                Assert.That(((IAsyncResult)edit).AsyncWaitHandle.WaitOne(TimeSpan.FromSeconds(2)), Is.False, "the edit read the list during an import");
            }

            var result = await edit.WaitAsync(TimeSpan.FromSeconds(10));
            Assert.That(result.Outcome, Is.EqualTo(SequenceLiveEditOutcome.Applied), result.Reason);
            Assert.That(store.ReplacedBody!.Value.GetRawText().Replace(" ", "", StringComparison.Ordinal), Does.Contain("\"_name\":\"Ha\""));
            await svc.StopAsync(id, null, CancellationToken.None);
            await WaitForTerminalAsync(svc, id);
        }

        [Test]
        public async Task Filter_the_wheel_does_not_have_is_refused() {
            var profile = new HeadlessProfileService();
            var filters = profile.ActiveProfile.FilterWheelSettings.FilterWheelFilters;
            filters.Add(new OpenAstroAra.Core.Model.Equipment.FilterInfo("L", 0, 0));
            var id = Guid.NewGuid();
            var rig = new ExposureRig(profile);
            var (svc, store) = rig.Service(id, iterations: 1, after: root => {
                var sw = (OpenAstroAra.Sequencer.SequenceItem.FilterWheel.SwitchFilter)rig.Factory.Items
                    .OfType<OpenAstroAra.Sequencer.SequenceItem.FilterWheel.SwitchFilter>().First().Clone();
                sw.Filter = filters[0];
                root.Add(sw);
            });
            await PauseAfterFirstFrameAsync(svc, id, rig);

            var sent = JsonSerializer.SerializeToElement(new Dictionary<string, object> { ["_name"] = "OIII", ["_position"] = 7 });
            var result = await svc.SetRunFieldsAsync(id, Fields(new SequenceRunFieldChangeDto(
                Path: [1], Target: "item", Index: null, Key: "Filter", Value: sent)), null, CancellationToken.None);
            Assert.That(result.Outcome, Is.EqualTo(SequenceLiveEditOutcome.InvalidItem));
            Assert.That(result.Reason, Does.Contain("OIII isn't one of the filter wheel's filters"));
            Assert.That(store.ReplacedBody, Is.Null);
            await svc.StopAsync(id, null, CancellationToken.None);
            await WaitForTerminalAsync(svc, id);
        }

        /// <summary>#2450: the plan asks for a filter that the profile does not have. Neither a refused change of it nor a change of
        /// something else may lose it: the step would be skipped, and the frames after it would go through the old filter.</summary>
        [TestCase(true)]
        [TestCase(false)]
        public async Task An_edit_keeps_the_filter_that_the_profile_does_not_have_and_the_plan_pauses_there(bool refused) {
            var profile = new HeadlessProfileService();
            profile.ActiveProfile.FilterWheelSettings.FilterWheelFilters.Add(new OpenAstroAra.Core.Model.Equipment.FilterInfo("L", 0, 0));
            var wheel = new Moq.Mock<IFilterWheelRole>();
            wheel.Setup(w => w.GetReading()).Returns(new FilterWheelReading(true, null));
            wheel.Setup(w => w.ChangeFilter(Moq.It.Is<OpenAstroAra.Core.Model.Equipment.FilterInfo>(f => f.Name == "Ha"),
                    Moq.It.IsAny<IProgress<OpenAstroAra.Core.Model.ApplicationStatus>?>(), Moq.It.IsAny<CancellationToken>()))
                .Returns(Task.FromException<OpenAstroAra.Core.Model.Equipment.FilterInfo?>(new EquipmentRefusedException(EquipmentRefusalCause.NotSupported, "The wheel has no Ha.")));
            var id = Guid.NewGuid();
            var rig = new ExposureRig(profile, wheel.Object);
            var (svc, store) = rig.Service(id, iterations: 1, after: root => {
                var sw = (OpenAstroAra.Sequencer.SequenceItem.FilterWheel.SwitchFilter)rig.Factory.Items
                    .OfType<OpenAstroAra.Sequencer.SequenceItem.FilterWheel.SwitchFilter>().First().Clone();
                sw.Filter = new OpenAstroAra.Core.Model.Equipment.FilterInfo("Ha", 0, -1);
                root.Add(sw);
            });
            await PauseAfterFirstFrameAsync(svc, id, rig);

            var change = refused
                ? new SequenceRunFieldChangeDto(Path: [1], Target: "item", Index: null, Key: "Filter",
                    Value: JsonSerializer.SerializeToElement(new Dictionary<string, object> { ["_name"] = "OIII", ["_position"] = 7 }))
                : ExposureField("ExposureTime", 180.0);
            var result = await svc.SetRunFieldsAsync(id, Fields(change), null, CancellationToken.None);
            Assert.That(result.Outcome, Is.EqualTo(refused ? SequenceLiveEditOutcome.InvalidItem : SequenceLiveEditOutcome.Applied), result.Reason);
            if (refused) {
                await svc.ResumeAsync(id, null, null, CancellationToken.None);
            } else {
                await svc.StopAsync(id, null, CancellationToken.None);
                await WaitForTerminalAsync(svc, id);
                var saved = new RecordingSequenceStore(id, store.ReplacedBody!.Value);
                svc = new SequencerService(new SequenceBodyDeserializer(rig.Factory), ws: null, sequencesResolver: () => saved, checkpoint: null);
                await svc.StartAsync(id, StartReq, null, CancellationToken.None);
            }

            await WaitForStateAsync(svc, id, SequenceRunState.PausedAwaitingUser);
            await svc.StopAsync(id, null, CancellationToken.None);
            await WaitForTerminalAsync(svc, id);
        }

        [Test]
        public async Task Field_edit_against_an_older_copy_is_refused() {
            // Positions come from the client's copy. Once someone else adds, removes or moves an
            // item, [0, 0] may be a different item, so nothing is changed until the client reloads.
            var id = Guid.NewGuid();
            var rig = new ExposureRig();
            var (svc, store) = rig.Service(id, iterations: 3);
            await PauseAfterFirstFrameAsync(svc, id, rig);
            var read = store.Modified;
            var other = await svc.AddRunItemAsync(id, new SequenceRunItemAddRequestDto(ParentPath: [], Index: null,
                Item: Fragment("added elsewhere")), null, CancellationToken.None);
            Assert.That(other.Outcome, Is.EqualTo(SequenceLiveEditOutcome.Applied), other.Reason);
            var stale = store.ReplacedBody;

            var refused = await svc.SetRunFieldsAsync(id, new SequenceRunFieldsRequestDto(
                [ExposureField("ExposureTime", 180.0)], BaseModifiedUtc: read), null, CancellationToken.None);
            Assert.That(refused.Outcome, Is.EqualTo(SequenceLiveEditOutcome.PlanChanged));
            Assert.That(store.ReplacedBody, Is.EqualTo(stale), "nothing persisted");

            var fresh = await svc.SetRunFieldsAsync(id, new SequenceRunFieldsRequestDto(
                [ExposureField("ExposureTime", 180.0)], BaseModifiedUtc: store.Modified), null, CancellationToken.None);
            Assert.That(fresh.Outcome, Is.EqualTo(SequenceLiveEditOutcome.Applied), fresh.Reason);
            await svc.StopAsync(id, null, CancellationToken.None);
            await WaitForTerminalAsync(svc, id);
        }

        [Test]
        public async Task Run_counter_fields_are_refused() {
            var id = Guid.NewGuid();
            var rig = new ExposureRig();
            var (svc, store) = rig.Service(id, iterations: 2);
            await PauseAfterFirstFrameAsync(svc, id, rig);

            var count = await svc.SetRunFieldsAsync(id, Fields(ExposureField("ExposureCount", 0)), null, CancellationToken.None);
            var done = await svc.SetRunFieldsAsync(id, Fields(new SequenceRunFieldChangeDto(
                Path: [0], Target: "condition", Index: 0, Key: "CompletedIterations", Value: JsonSerializer.SerializeToElement(0))),
                null, CancellationToken.None);

            Assert.That(count.Outcome, Is.EqualTo(SequenceLiveEditOutcome.InvalidItem));
            Assert.That(count.Reason, Does.Contain("can't be changed while the run is going"));
            Assert.That(done.Outcome, Is.EqualTo(SequenceLiveEditOutcome.InvalidItem));
            Assert.That(store.ReplacedBody, Is.Null);
            await svc.ResumeAsync(id, null, null, CancellationToken.None);
            await WaitForTerminalAsync(svc, id);
            Assert.That(rig.Frames, Has.Count.EqualTo(2), "the loop's count was not reset");
        }

        [Test]
        public async Task Field_edit_on_a_terminal_run_is_refused() {
            var id = Guid.NewGuid();
            var (svc, _) = BuildService(id, BuildBody(c => c.Items.Add(new Annotation { Name = "quick" })));
            await svc.StartAsync(id, StartReq, null, CancellationToken.None);
            await WaitForTerminalAsync(svc, id);

            var result = await svc.SetRunFieldsAsync(id, Fields(new SequenceRunFieldChangeDto(
                Path: [], Target: "item", Index: null, Key: "Name", Value: JsonSerializer.SerializeToElement("late"))),
                null, CancellationToken.None);
            Assert.That(result.Outcome, Is.EqualTo(SequenceLiveEditOutcome.NoActiveRun));
        }

        /// <summary>Serialize with a specific factory (for bodies referencing custom test items).</summary>
        private static JsonElement BuildBodyWith(
                HeadlessSequencerFactory factory, Action<SequentialContainer> populate) {
            var converter = new SequenceJsonConverter(factory);
            var root = new SequentialContainer { Name = "Live-edit test sequence" };
            populate(root);
            using var doc = JsonDocument.Parse(converter.Serialize(root));
            return doc.RootElement.Clone();
        }

        /// <summary>Minimal WS recorder — event types only, for absence assertions.</summary>
        private sealed class RecordingWs : IWsBroadcaster {
            private readonly System.Collections.Concurrent.ConcurrentQueue<string> _events = new();
            public IReadOnlyCollection<string> Events => _events;
            public long CurrentSequence => _events.Count;
            public Task PublishAsync(OpenAstroAra.Server.Contracts.WsEvents.WsEvent eventType, JsonElement payload, CancellationToken ct) {
                _events.Enqueue(eventType);
                return Task.CompletedTask;
            }
        }

        /// <summary>A container whose block-initialize hook throws — exercises the §38.9 splice rollback.</summary>
        private sealed class ThrowingInitContainer : SequentialContainer {
            public override void SequenceBlockInitialize() =>
                throw new InvalidOperationException("deliberate init failure");
            public override object Clone() => new ThrowingInitContainer { Name = Name };
        }

        /// <summary>ISequenceService fake that serves the body and records live-edit replacements.</summary>
        private sealed class RecordingSequenceStore : ISequenceService {
            private readonly Guid _id;
            private readonly JsonElement _body;
            public RecordingSequenceStore(Guid id, JsonElement body) { _id = id; _body = body; }

            public JsonElement? ReplacedBody { get; private set; }
            public bool FailReplacements { get; set; }
            /// <summary>The stored record's modified time; every accepted live edit moves it on a second.</summary>
            public DateTimeOffset Modified { get; set; } = DateTimeOffset.UnixEpoch;

            public Task<SequenceDto?> GetAsync(Guid id, CancellationToken ct) {
                if (id != _id) return Task.FromResult<SequenceDto?>(null);
                return Task.FromResult<SequenceDto?>(new SequenceDto(
                    Id: id, Name: "Test", Description: null,
                    CreatedUtc: DateTimeOffset.UnixEpoch, ModifiedUtc: Modified,
                    Body: ReplacedBody ?? _body, TemplateOrigin: null));
            }

            public Task<SequenceDto?> ReplaceRunBodyAsync(Guid id, JsonElement body, CancellationToken ct) {
                if (id != _id || FailReplacements) return Task.FromResult<SequenceDto?>(null);
                ReplacedBody = body;
                Modified = Modified.AddSeconds(1);
                return Task.FromResult<SequenceDto?>(new SequenceDto(
                    Id: id, Name: "Test", Description: null,
                    CreatedUtc: DateTimeOffset.UnixEpoch, ModifiedUtc: Modified,
                    Body: body, TemplateOrigin: null));
            }

            public Task<CursorPage<SequenceListItemDto>> ListAsync(int limit, string? cursor, CancellationToken ct) => throw new NotSupportedException();
            public Task<SequenceDto> CreateAsync(SequenceCreateRequestDto request, string? idempotencyKey, CancellationToken ct) => throw new NotSupportedException();
            public Task<SequenceUpdateResult> UpdateAsync(Guid id, SequenceUpdateRequestDto request, CancellationToken ct) => throw new NotSupportedException();
            public Task<SequenceDeleteResult> DeleteAsync(Guid id, CancellationToken ct) => throw new NotSupportedException();
            public Task<SequenceShareDto?> ShareExportAsync(Guid id, CancellationToken ct) => throw new NotSupportedException();
        }
    }
}