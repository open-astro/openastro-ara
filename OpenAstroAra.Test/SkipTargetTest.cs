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
using OpenAstroAra.Sequencer.Container;
using OpenAstroAra.Sequencer.Serialization;
using OpenAstroAra.Sequencer.SequenceItem.Utility;
using OpenAstroAra.Server.Contracts;
using OpenAstroAra.Server.Services;
using System;
using System.Linq;
using System.Text.Json;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Test {

    /// <summary>"Skip this target": the whole target ends, every frame loop of it, and the plan goes on
    /// with the next one. Skip current ends only the step in hand, so the loop takes its next frame of the
    /// same target; and a paused run has no step in hand at all.</summary>
    [TestFixture]
    public class SkipTargetTest {

        private static readonly SequenceStartRequestDto StartReq = new(DryRun: false, StartFromInstructionIndex: null, ContinueOnRecoverableErrors: false);

        private static HeadlessSequencerFactory Factory() => HeadlessSequencerFactory.WithDefaults(profileService: new HeadlessProfileService());

        /// <summary>A block whose loop waits instead of exposing: 100 "frames" of a minute.</summary>
        private static SequentialContainer Loop() {
            var loop = new SequentialContainer { Name = "L Imaging" };
            loop.Add(new LoopCondition { Iterations = 100 });
            loop.Add(new WaitForTimeSpan { Time = 60 });
            return loop;
        }

        private static DeepSkyObjectContainer Target(string name) {
            var dso = new DeepSkyObjectContainer(new HeadlessProfileService()) { Name = name };
            dso.Target.TargetName = name;
            dso.Add(Loop());
            return dso;
        }

        private static SequentialContainer Block(string name) {
            var block = new SequentialContainer { Name = name };
            block.Add(Loop());
            return block;
        }

        private sealed class OneSequence(Guid id, JsonElement body) : ISequenceService {
            public Task<SequenceDto?> GetAsync(Guid asked, CancellationToken ct) => Task.FromResult<SequenceDto?>(asked == id
                ? new SequenceDto(id, "Night", null, DateTimeOffset.UnixEpoch, DateTimeOffset.UnixEpoch, body, null) : null);
            public Task<SequenceDto?> ReplaceRunBodyAsync(Guid asked, JsonElement b, CancellationToken ct) => GetAsync(asked, ct);
            public Task<CursorPage<SequenceListItemDto>> ListAsync(int limit, string? cursor, CancellationToken ct) => throw new NotSupportedException();
            public Task<SequenceDto> CreateAsync(SequenceCreateRequestDto request, string? idempotencyKey, CancellationToken ct) => throw new NotSupportedException();
            public Task<SequenceUpdateResult> UpdateAsync(Guid asked, SequenceUpdateRequestDto request, CancellationToken ct) => throw new NotSupportedException();
            public Task<SequenceDeleteResult> DeleteAsync(Guid asked, CancellationToken ct) => throw new NotSupportedException();
            public Task<SequenceShareDto?> ShareExportAsync(Guid asked, CancellationToken ct) => throw new NotSupportedException();
        }

        private static async Task<(SequencerService Svc, Guid Id)> Running(params SequentialContainer[] entries) {
            var root = new SequentialContainer { Name = "Night" };
            foreach (var e in entries) {
                root.Add(e);
            }
            using var doc = JsonDocument.Parse(new SequenceJsonConverter(Factory()).Serialize(root));
            var id = Guid.NewGuid();
            var store = new OneSequence(id, doc.RootElement.Clone());
            var svc = new SequencerService(new SequenceBodyDeserializer(Factory()), ws: null, sequencesResolver: () => store, checkpoint: null);
            await svc.StartAsync(id, StartReq, null, CancellationToken.None);
            return (svc, id);
        }

        private static async Task<SequenceRunStateDto?> When(SequencerService svc, Guid id, Func<SequenceRunStateDto, bool> reached) {
            SequenceRunStateDto? s = null;
            for (var i = 0; i < 250; i++) {
                s = await svc.GetRunStateAsync(id, CancellationToken.None);
                if (s is not null && reached(s)) return s;
                await Task.Delay(20);
            }
            return s;
        }

        [Test]
        public async Task Skip_target_ends_every_frame_of_the_target_and_the_next_one_runs() {
            var (svc, id) = await Running(Target("M31"), Target("M42"));
            await When(svc, id, s => s.CurrentBlockName == "M31");

            Assert.That(await svc.SkipTargetAsync(id, null, CancellationToken.None), Is.Not.Null);

            var now = await When(svc, id, s => s.CurrentBlockName == "M42");
            Assert.That(now?.CurrentBlockName, Is.EqualTo("M42"));
            Assert.That(now?.State, Is.EqualTo(SequenceRunState.Running));
            await svc.AbortAsync(id, null, CancellationToken.None);
        }

        [Test]
        public async Task Skip_target_on_a_paused_run_waits_for_Resume_and_goes_on_with_the_next() {
            // After a mount stop the run is paused: no step is in hand, and nothing may move before Resume.
            var (svc, id) = await Running(Target("M31"), Target("M42"));
            await When(svc, id, s => s.CurrentBlockName == "M31");
            await svc.PauseAsync(id, null, CancellationToken.None);
            var paused = await When(svc, id, s => s.State == SequenceRunState.Paused);
            Assert.That(paused?.CurrentBlockName, Is.EqualTo("M31"), "the app offers Skip this target only while it knows the target");

            Assert.That(await svc.SkipTargetAsync(id, null, CancellationToken.None), Is.Not.Null);
            await Task.Delay(200);
            var held = await svc.GetRunStateAsync(id, CancellationToken.None);
            Assert.That(held?.State, Is.EqualTo(SequenceRunState.Paused), "skipping does not resume");
            Assert.That(held?.CurrentBlockName, Is.Null, "nothing runs before Resume");

            await svc.ResumeAsync(id, new SequenceResumeRequestDto(Recenter: false, Refocus: false), null, CancellationToken.None);
            var now = await When(svc, id, s => s.CurrentBlockName is not null);
            Assert.That(now?.CurrentBlockName, Is.EqualTo("M42"));
            await svc.AbortAsync(id, null, CancellationToken.None);
        }

        // An imported N.I.N.A. plan holds its targets in an area container, which runs on after the skip.
        [Test]
        public async Task A_paused_plan_names_no_block_when_there_is_no_target_to_skip() {
            var targets = new SequentialContainer { Name = "Targets" };
            targets.Add(Target("M31"));
            targets.Add(Target("M42"));
            var (svc, id) = await Running(targets);
            await When(svc, id, s => s.CurrentBlockName == "Targets");
            await svc.PauseAsync(id, null, CancellationToken.None);
            Assert.That((await When(svc, id, s => s.State == SequenceRunState.Paused))?.CurrentBlockName, Is.EqualTo("Targets"));

            await svc.SkipTargetAsync(id, null, CancellationToken.None);

            Assert.That((await When(svc, id, s => s.CurrentBlockName is null))?.CurrentBlockName, Is.Null, "a second skip has nothing to end");
            await svc.AbortAsync(id, null, CancellationToken.None);
        }

        [Test]
        public async Task Skip_target_ends_a_block_that_has_no_target() {
            var (svc, id) = await Running(Block("Flats"), Target("M42"));
            await When(svc, id, s => s.CurrentBlockName == "Flats");
            await svc.SkipTargetAsync(id, null, CancellationToken.None);
            Assert.That((await When(svc, id, s => s.CurrentBlockName == "M42"))?.CurrentBlockName, Is.EqualTo("M42"));
            await svc.AbortAsync(id, null, CancellationToken.None);
        }

        [Test]
        public async Task Skip_target_is_refused_when_no_run_is_active() {
            var (svc, id) = await Running(Target("M31"));
            await When(svc, id, s => s.CurrentBlockName == "M31");
            await svc.AbortAsync(id, null, CancellationToken.None);
            await When(svc, id, s => s.State is SequenceRunState.Stopped or SequenceRunState.Failed or SequenceRunState.Completed);
            Assert.That(await svc.SkipTargetAsync(id, null, CancellationToken.None), Is.Null);
            Assert.That(await svc.SkipTargetAsync(Guid.NewGuid(), null, CancellationToken.None), Is.Null);
        }

        [Test]
        public async Task The_guiding_lost_action_skips_the_whole_target() {
            var (svc, id) = await Running(Target("M31"), Target("M42"));
            await When(svc, id, s => s.CurrentBlockName == "M31");
            Assert.That(await svc.SkipActiveRunsAsync(CancellationToken.None), Is.EqualTo(1));
            Assert.That((await When(svc, id, s => s.CurrentBlockName == "M42"))?.CurrentBlockName, Is.EqualTo("M42"));
            await svc.AbortAsync(id, null, CancellationToken.None);
        }

        [Test]
        public async Task The_guiding_lost_action_leaves_the_flats_and_calibration_blocks_alone([Values("Flats", "Calibration")] string name) {
            // The flats need no guiding: a guide star lost behind the closed panel must not cost them.
            var (svc, id) = await Running(Block(name), Target("M42"));
            await When(svc, id, s => s.CurrentBlockName == name);

            Assert.That(await svc.SkipActiveRunsAsync(CancellationToken.None), Is.Zero);
            await Task.Delay(200);

            var now = await svc.GetRunStateAsync(id, CancellationToken.None);
            Assert.That(now?.CurrentBlockName, Is.EqualTo(name));
            Assert.That(now?.InstructionsCompleted, Is.Zero, "not even the step in hand is skipped");
            await svc.AbortAsync(id, null, CancellationToken.None);
        }
    }
}
