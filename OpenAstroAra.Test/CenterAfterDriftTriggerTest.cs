#region "copyright"

/*
    Copyright (c) 2026 Open Astro and the OpenAstro Ara contributors

    This file is part of OpenAstro Ara (forked from N.I.N.A.).

    This Source Code Form is subject to the terms of the Mozilla Public
    License, v. 2.0. If a copy of the MPL was not distributed with this
    file, You can obtain one at http://mozilla.org/MPL/2.0/.
*/

#endregion "copyright"

using Moq;
using NUnit.Framework;
using OpenAstroAra.Astrometry;
using OpenAstroAra.Core.Model;
using OpenAstroAra.Sequencer.Connections;
using OpenAstroAra.Sequencer.Container;
using OpenAstroAra.Sequencer.Interfaces;
using OpenAstroAra.Sequencer.SequenceItem;
using OpenAstroAra.Sequencer.SequenceItem.Imaging;
using OpenAstroAra.Sequencer.SequenceItem.Platesolving;
using OpenAstroAra.Sequencer.Serialization;
using OpenAstroAra.Sequencer.Trigger.Platesolving;
using OpenAstroAra.Server.Contracts;
using OpenAstroAra.Server.Services;
using OpenAstroAra.PlateSolving;
using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Linq;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Test {

    /// <summary>#1195 — NINA's Center After Drift, re-ported on the saved-light solve feed.</summary>
    [TestFixture]
    [Parallelizable(ParallelScope.All)]
    public class CenterAfterDriftTriggerTest {

        private static readonly Coordinates Target = new(Angle.ByHours(5.5), Angle.ByDegree(-5.4), Epoch.J2000);

        /// <summary>A feed whose solves are scripted per frame id: a coordinate, or null for "did not solve".</summary>
        private sealed class ScriptedSolveFeed : IFrameSolveFeed {
            private long _seq;
            private readonly Dictionary<Guid, Coordinates?> _solves = new();
            public SavedLight? LatestLight { get; private set; }
            public List<Guid> SolveRequests { get; } = new();

            public Guid Save(Coordinates? solvesTo) {
                var id = Guid.NewGuid();
                _solves[id] = solvesTo;
                LatestLight = new SavedLight(id, ++_seq, DateTimeOffset.UtcNow);
                return id;
            }

            public Task<Coordinates?> SolveFrameAsync(Guid frameId, CancellationToken ct) {
                SolveRequests.Add(frameId);
                return Task.FromResult(_solves.TryGetValue(frameId, out var c) ? c : null);
            }
        }

        private static Coordinates OffsetBy(double arcMinutesDec) =>
            new(Angle.ByDegree(Target.RADegrees), Angle.ByDegree(Target.Dec + arcMinutesDec / 60.0), Epoch.J2000);

        private static TakeExposure Light() =>
            new(new Mock<ICameraRole>().Object, new Mock<IImagingRole>().Object) { ImageType = "LIGHT", ExposureTime = 60 };

        private static TakeExposure Snapshot() =>
            new(new Mock<ICameraRole>().Object, new Mock<IImagingRole>().Object) { ImageType = "SNAPSHOT", ExposureTime = 2 };

        private static CenterAfterDriftTrigger Trigger(IFrameSolveFeed? feed, ICenteringExecutor? executor = null, double distance = 10, int after = 1) {
            var trigger = new CenterAfterDriftTrigger(feed, executor) {
                DistanceArcMinutes = distance,
                AfterExposures = after,
                Coordinates = new InputCoordinates(Target),
            };
            trigger.SequenceBlockInitialize();
            return trigger;
        }

        private static async Task SettleAsync(CenterAfterDriftTrigger trigger) {
            var sw = Stopwatch.StartNew();
            while (trigger.SolveInFlight && sw.Elapsed < TimeSpan.FromSeconds(10)) {
                await Task.Delay(5);
            }
            Assert.That(trigger.SolveInFlight, Is.False, "the background solve did not finish");
        }

        [Test]
        public void Defaults_match_nina() {
            var t = new CenterAfterDriftTrigger();
            Assert.That(t.DistanceArcMinutes, Is.EqualTo(10));
            Assert.That(t.AfterExposures, Is.EqualTo(1));
            Assert.That(t.Coordinates, Is.Not.Null);
        }

        [Test]
        public void Clone_carries_the_fields_and_an_own_coordinates_instance() {
            var t = Trigger(null, distance: 3.5, after: 4);
            var clone = (CenterAfterDriftTrigger)t.Clone();
            Assert.That(clone.DistanceArcMinutes, Is.EqualTo(3.5));
            Assert.That(clone.AfterExposures, Is.EqualTo(4));
            Assert.That(clone.Coordinates.Coordinates.RADegrees, Is.EqualTo(Target.RADegrees).Within(1e-9));
            Assert.That(ReferenceEquals(clone.Coordinates, t.Coordinates), Is.False);
            Assert.That(clone.TriggerRunner, Is.Not.Null);
        }

        [Test]
        public void Bad_imports_keep_sane_values() {
            var t = new CenterAfterDriftTrigger { DistanceArcMinutes = 0, AfterExposures = -3 };
            Assert.That(t.DistanceArcMinutes, Is.EqualTo(10), "a non-positive distance keeps the previous value (NINA parity)");
            Assert.That(t.AfterExposures, Is.EqualTo(1), "the cadence floors at one");
        }

        [Test]
        public async Task A_light_within_the_threshold_does_not_trigger() {
            var feed = new ScriptedSolveFeed();
            var t = Trigger(feed);
            feed.Save(OffsetBy(2));

            Assert.That(t.ShouldTrigger(Light(), Light()), Is.False, "the solve has not landed yet");
            await SettleAsync(t);
            Assert.That(t.LastDistanceArcMinutes, Is.EqualTo(2).Within(0.05));
            Assert.That(t.ShouldTrigger(null, Light()), Is.False);
        }

        [Test]
        public async Task A_light_past_the_threshold_triggers_before_the_next_light_only() {
            var feed = new ScriptedSolveFeed();
            var t = Trigger(feed);
            feed.Save(OffsetBy(12));

            t.ShouldTrigger(Light(), Light());
            await SettleAsync(t);
            Assert.That(t.LastDistanceArcMinutes, Is.EqualTo(12).Within(0.05));
            Assert.That(t.ShouldTrigger(null, Snapshot()), Is.False, "only a LIGHT is preceded by a re-centre");
            Assert.That(t.ShouldTrigger(null, Light()), Is.True);
        }

        [Test]
        public async Task Only_every_nth_light_is_solved() {
            var feed = new ScriptedSolveFeed();
            var t = Trigger(feed, after: 3);
            var first = feed.Save(OffsetBy(12));
            t.ShouldTrigger(Light(), Light());
            var second = feed.Save(OffsetBy(12));
            t.ShouldTrigger(Light(), Light());
            await SettleAsync(t);
            Assert.That(feed.SolveRequests, Is.Empty, "two lights at a cadence of three: nothing solved yet");
            var third = feed.Save(OffsetBy(12));
            t.ShouldTrigger(Light(), Light());
            await SettleAsync(t);
            Assert.That(feed.SolveRequests, Is.EqualTo(new[] { third }), "the third light is the one solved");
            Assert.That(first, Is.Not.EqualTo(second));
        }

        [Test]
        public async Task The_same_saved_frame_is_counted_once() {
            var feed = new ScriptedSolveFeed();
            var t = Trigger(feed, after: 2);
            feed.Save(OffsetBy(12));
            t.ShouldTrigger(Light(), Light());
            t.ShouldTrigger(Light(), Snapshot()); // same LatestLight: not a second light
            await SettleAsync(t);
            Assert.That(feed.SolveRequests, Is.Empty);
        }

        [Test]
        public async Task Lights_saved_before_the_block_started_are_ignored() {
            var feed = new ScriptedSolveFeed();
            feed.Save(OffsetBy(30)); // the previous target's last light
            var t = Trigger(feed); // SequenceBlockInitialize runs here, after the save
            Assert.That(t.ShouldTrigger(Light(), Light()), Is.False);
            await SettleAsync(t);
            Assert.That(feed.SolveRequests, Is.Empty);
        }

        [Test]
        public async Task A_frame_that_does_not_solve_keeps_the_trigger_quiet() {
            var feed = new ScriptedSolveFeed();
            var t = Trigger(feed);
            feed.Save(null);
            t.ShouldTrigger(Light(), Light());
            await SettleAsync(t);
            Assert.That(t.LastDistanceArcMinutes, Is.EqualTo(0));
            Assert.That(t.ShouldTrigger(null, Light()), Is.False);
        }

        [Test]
        public async Task Execute_recentres_on_the_target_and_clears_the_measurement() {
            var feed = new ScriptedSolveFeed();
            var executor = new Mock<ICenteringExecutor>();
            Coordinates? seen = null;
            executor.Setup(e => e.CenterAsync(It.IsAny<Coordinates>(), It.IsAny<IProgress<ApplicationStatus>>(), It.IsAny<CancellationToken>()))
                .Callback<Coordinates, IProgress<ApplicationStatus>, CancellationToken>((c, _, _) => seen = c)
                .ReturnsAsync(CenteringResult.Ok);
            var t = Trigger(feed, executor.Object);
            feed.Save(OffsetBy(15));
            t.ShouldTrigger(Light(), Light());
            await SettleAsync(t);
            Assert.That(t.ShouldTrigger(null, Light()), Is.True);

            await t.Execute(new SequentialContainer(), new Progress<ApplicationStatus>(), CancellationToken.None);

            Assert.That(seen, Is.Not.Null);
            Assert.That(seen!.RADegrees, Is.EqualTo(Target.RADegrees).Within(1e-6));
            Assert.That(seen.Dec, Is.EqualTo(Target.Dec).Within(1e-6));
            Assert.That(t.LastDistanceArcMinutes, Is.EqualTo(0));
            Assert.That(t.ShouldTrigger(null, Light()), Is.False, "the stale measurement is gone until the next solve");
        }

        [Test]
        public async Task Execute_without_an_executor_fails_loudly() {
            var t = Trigger(new ScriptedSolveFeed(), executor: null);
            await Assert.ThrowsAsync<SequenceEntityFailedException>(
                () => t.Execute(new SequentialContainer(), new Progress<ApplicationStatus>(), CancellationToken.None));
        }

        [Test]
        public async Task A_centre_that_does_not_converge_fails_the_trigger() {
            var executor = new Mock<ICenteringExecutor>();
            executor.Setup(e => e.CenterAsync(It.IsAny<Coordinates>(), It.IsAny<IProgress<ApplicationStatus>>(), It.IsAny<CancellationToken>()))
                .ReturnsAsync(CenteringResult.Failed(CenteringStep.Centre));
            var t = Trigger(new ScriptedSolveFeed(), executor.Object);
            await Assert.ThrowsAsync<CenteringFailedException>(
                () => t.Execute(new SequentialContainer(), new Progress<ApplicationStatus>(), CancellationToken.None));
        }

        [Test]
        public async Task A_recentre_that_fails_twice_pauses_the_run_and_Resume_tries_again() {
            var tries = 0;
            var executor = new Mock<ICenteringExecutor>();
            executor.Setup(e => e.CenterAsync(It.IsAny<Coordinates>(), It.IsAny<IProgress<ApplicationStatus>>(), It.IsAny<CancellationToken>()))
                .ReturnsAsync(() => ++tries > 2 ? CenteringResult.Ok : CenteringResult.Failed(CenteringStep.Centre));
            var gate = new OpenAstroAra.Sequencer.Utility.PauseGate();
            var root = new SequenceRootContainer { PauseGate = gate };
            var block = new SequentialContainer();
            root.Add(block);
            var t = Trigger(new ScriptedSolveFeed(), executor.Object);

            var recentre = t.Execute(block, new Progress<ApplicationStatus>(), CancellationToken.None);
            var sw = Stopwatch.StartNew();
            while (!gate.IsPauseRequested && !recentre.IsCompleted && sw.Elapsed < TimeSpan.FromSeconds(10)) {
                await Task.Delay(5);
            }
            Assert.That(gate.IsPauseRequested, Is.True, "the next light must wait");
            Assert.That(tries, Is.EqualTo(2));
            gate.Resume();
            await recentre.WaitAsync(TimeSpan.FromSeconds(10));

            Assert.That(tries, Is.EqualTo(3));
        }

        [Test]
        public async Task A_recentre_that_failed_is_still_due_when_a_pause_ends_the_trigger() {
            using var pause = new CancellationTokenSource();
            var tries = 0;
            var executor = new Mock<ICenteringExecutor>();
            executor.Setup(e => e.CenterAsync(It.IsAny<Coordinates>(), It.IsAny<IProgress<ApplicationStatus>>(), It.IsAny<CancellationToken>()))
                .Returns(async () => {
                    if (++tries == 1) {
                        return CenteringResult.Failed(CenteringStep.Centre);
                    }
                    await pause.CancelAsync(); // the user pauses during the second try
                    throw new OperationCanceledException(pause.Token);
                });
            var root = new SequenceRootContainer { PauseGate = new OpenAstroAra.Sequencer.Utility.PauseGate() };
            var block = new SequentialContainer();
            root.Add(block);
            var feed = new ScriptedSolveFeed();
            var t = Trigger(feed, executor.Object);
            feed.Save(OffsetBy(15));
            t.ShouldTrigger(Light(), Light());
            await SettleAsync(t);

            await Assert.ThatAsync(() => t.Execute(block, new Progress<ApplicationStatus>(), pause.Token), Throws.InstanceOf<OperationCanceledException>());

            Assert.That(t.ShouldTrigger(null, Light()), Is.True, "the next light would be taken off the target");
        }

        [TestCase(true)]
        [TestCase(false)]
        public async Task A_recentre_refused_under_the_horizon_ends_the_target_or_pauses_a_run_with_none(bool isTarget) {
            var executor = new Mock<ICenteringExecutor>();
            executor.Setup(e => e.CenterAsync(It.IsAny<Coordinates>(), It.IsAny<IProgress<ApplicationStatus>>(), It.IsAny<CancellationToken>()))
                .ThrowsAsync(new TargetBelowHorizonException("too low"));
            var gate = new OpenAstroAra.Sequencer.Utility.PauseGate();
            var root = new SequenceRootContainer { PauseGate = gate };
            var block = new Mock<SequentialContainer> { CallBase = true };
            if (isTarget) {
                block.As<IDeepSkyObjectContainer>();
            }
            root.Add(block.Object);
            var t = Trigger(new ScriptedSolveFeed(), executor.Object);
            using var stop = new CancellationTokenSource();

            var recentre = t.Execute(block.Object, new Progress<ApplicationStatus>(), stop.Token);
            var sw = Stopwatch.StartNew();
            while (!gate.IsPauseRequested && !recentre.IsCompleted && sw.Elapsed < TimeSpan.FromSeconds(10)) {
                await Task.Delay(5);
            }

            Assert.That(gate.IsPauseRequested, Is.EqualTo(!isTarget));
            block.Verify(b => b.Interrupt(), Times.Exactly(isTarget ? 1 : 0));
            await stop.CancelAsync();
            await Assert.ThatAsync(() => recentre, isTarget ? Throws.TypeOf<TargetBelowHorizonException>() : Throws.InstanceOf<OperationCanceledException>());
        }

        [Test]
        public async Task Without_a_place_the_recentre_fails_and_moves_nothing() {
            // Not a matter for Validate: the trigger can hang on the plan, and the place comes from the block that runs (#2501).
            var executor = new Mock<ICenteringExecutor>();
            var t = new CenterAfterDriftTrigger(null, executor.Object) { Coordinates = null! };

            Assert.That(t.Validate(), Is.True);
            await Assert.ThatAsync(() => t.Execute(new SequentialContainer(), new Progress<ApplicationStatus>(), CancellationToken.None),
                Throws.TypeOf<SequenceEntityFailedException>().With.Message.Contains("no target coordinates"));
            executor.VerifyNoOtherCalls();
        }

        [Test]
        public void Teardown_discards_a_solve_that_lands_late() {
            var feed = new ScriptedSolveFeed();
            var t = Trigger(feed);
            feed.Save(OffsetBy(20));
            t.ShouldTrigger(Light(), Light());
            t.SequenceBlockTeardown();
            // A late result for the torn-down block must not survive into the next one.
            SpinWait.SpinUntil(() => !t.SolveInFlight, TimeSpan.FromSeconds(10));
            Assert.That(t.LastDistanceArcMinutes, Is.EqualTo(0));
        }

        [Test]
        public void A_solve_that_lands_while_its_block_ends_never_leaves_its_drift_behind() {
            // The solve and the end of the block race: over many rounds they meet at every step of each other.
            for (var round = 0; round < 20_000; round++) {
                var feed = new ScriptedSolveFeed();
                var t = Trigger(feed);
                feed.Save(OffsetBy(20));
                t.ShouldTrigger(Light(), Light());
                Thread.SpinWait(round % 500);
                t.SequenceBlockTeardown();
                SpinWait.SpinUntil(() => !t.SolveInFlight, TimeSpan.FromSeconds(10));
                Assert.That(t.LastDistanceArcMinutes, Is.EqualTo(0), $"round {round}");
            }
        }

        [Test]
        public async Task A_solve_that_lands_while_the_next_block_starts_is_not_that_blocks_drift() {
            var solve = new TaskCompletionSource<Coordinates?>();
            var latest = new SavedLight(Guid.NewGuid(), 0, DateTimeOffset.UtcNow);
            Action? onLatestRead = null;
            var feed = new Mock<IFrameSolveFeed>();
            feed.SetupGet(f => f.LatestLight).Returns(() => { onLatestRead?.Invoke(); return latest; });
            feed.Setup(f => f.SolveFrameAsync(It.IsAny<Guid>(), It.IsAny<CancellationToken>())).Returns(solve.Task);
            var t = Trigger(feed.Object);
            latest = new SavedLight(Guid.NewGuid(), 1, DateTimeOffset.UtcNow);
            t.ShouldTrigger(Light(), Light());
            Assert.That(t.SolveInFlight, Is.True);

            // The next block's start reads the newest light: the old block's solve lands in the middle of it.
            onLatestRead = () => {
                solve.TrySetResult(OffsetBy(20));
                SpinWait.SpinUntil(() => !t.SolveInFlight, TimeSpan.FromSeconds(10));
            };
            t.SequenceBlockInitialize();
            onLatestRead = null;
            await SettleAsync(t);

            Assert.That(t.LastDistanceArcMinutes, Is.EqualTo(0));
            Assert.That(t.ShouldTrigger(null, Light()), Is.False, "no re-centre for the block before");
        }

        [Test]
        public async Task A_solve_of_the_frame_taken_before_the_recentre_is_discarded() {
            // AfterExposures = 1: the boundary that fires also starts a solve of the light just saved —
            // a frame taken BEFORE the re-centre. Landing after Execute it must not re-arm the trigger.
            var gate = new TaskCompletionSource<Coordinates?>(TaskCreationOptions.RunContinuationsAsynchronously);
            var feed = new Mock<IFrameSolveFeed>();
            var seq = 0L;
            var latest = (SavedLight?)null;
            feed.SetupGet(f => f.LatestLight).Returns(() => latest);
            var calls = 0;
            feed.Setup(f => f.SolveFrameAsync(It.IsAny<Guid>(), It.IsAny<CancellationToken>()))
                .Returns(() => ++calls == 1 ? Task.FromResult<Coordinates?>(OffsetBy(15)) : gate.Task);
            var executor = new Mock<ICenteringExecutor>();
            executor.Setup(e => e.CenterAsync(It.IsAny<Coordinates>(), It.IsAny<IProgress<ApplicationStatus>>(), It.IsAny<CancellationToken>())).ReturnsAsync(CenteringResult.Ok);
            var t = Trigger(feed.Object, executor.Object);

            latest = new SavedLight(Guid.NewGuid(), ++seq, DateTimeOffset.UtcNow);
            t.ShouldTrigger(Light(), Light());
            await SettleAsync(t);
            latest = new SavedLight(Guid.NewGuid(), ++seq, DateTimeOffset.UtcNow);
            Assert.That(t.ShouldTrigger(Light(), Light()), Is.True, "drift measured, and the pre-re-centre frame's solve is now in flight");
            await t.Execute(new SequentialContainer(), new Progress<ApplicationStatus>(), CancellationToken.None);
            gate.SetResult(OffsetBy(15)); // the slow solve lands after the re-centre
            await SettleAsync(t);

            Assert.That(t.LastDistanceArcMinutes, Is.EqualTo(0), "a stale solve must not write the old drift back");
            Assert.That(t.ShouldTrigger(null, Light()), Is.False);
        }

        // ── factory + import ──

        [Test]
        public void WithDefaults_registers_the_trigger() {
            var factory = HeadlessSequencerFactory.WithDefaults();
            Assert.That(factory.Triggers.Select(x => x.GetType().Name), Does.Contain(nameof(CenterAfterDriftTrigger)));
        }

        [Test]
        public void A_nina_export_resolves_the_trigger_with_its_fields() {
            const string json = """
            {
              "$type": "NINA.Sequencer.Container.SequentialContainer, NINA.Sequencer",
              "Strategy": { "$type": "NINA.Sequencer.Container.ExecutionStrategy.SequentialStrategy, NINA.Sequencer" },
              "Items": [], "Conditions": [],
              "Triggers": [
                {
                  "$type": "NINA.Sequencer.Trigger.Platesolving.CenterAfterDriftTrigger, NINA.Sequencer",
                  "Coordinates": {
                    "$type": "NINA.Astrometry.InputCoordinates, NINA.Astrometry",
                    "RAHours": 5, "RAMinutes": 30, "RASeconds": 0.0,
                    "NegativeDec": true, "DecDegrees": -5, "DecMinutes": 24, "DecSeconds": 0.0
                  },
                  "DistanceArcMinutes": 7.5,
                  "AfterExposures": 3,
                  "TriggerRunner": {
                    "$type": "NINA.Sequencer.Container.SequentialContainer, NINA.Sequencer",
                    "Strategy": { "$type": "NINA.Sequencer.Container.ExecutionStrategy.SequentialStrategy, NINA.Sequencer" },
                    "Items": [], "Conditions": [], "Triggers": []
                  }
                }
              ]
            }
            """;
            var converter = new SequenceJsonConverter(HeadlessSequencerFactory.WithDefaults());
            var root = converter.Deserialize(json);
            var trigger = ((OpenAstroAra.Sequencer.Trigger.ITriggerable)root).GetTriggersSnapshot().OfType<CenterAfterDriftTrigger>().SingleOrDefault();
            Assert.That(trigger, Is.Not.Null, "the trigger must resolve to its ported type, not UnknownSequenceTrigger");
            Assert.That(trigger!.DistanceArcMinutes, Is.EqualTo(7.5));
            Assert.That(trigger.AfterExposures, Is.EqualTo(3));
            Assert.That(trigger.Coordinates.Coordinates.RADegrees, Is.EqualTo(82.5).Within(1e-6));
            Assert.That(trigger.Coordinates.Coordinates.Dec, Is.EqualTo(-5.4).Within(1e-6));
        }

        // ── the daemon-side feed ──

        private static FrameDto Frame(Guid id, string path) => new(
            Id: id, SessionId: Guid.NewGuid(), TargetName: "M42", FrameType: FrameType.Light,
            FilterName: null, ExposureSeconds: 60, Gain: 100, Offset: 10, TemperatureC: null,
            CapturedUtc: DateTimeOffset.UtcNow, FilePath: path, FileSizeBytes: 4, Width: 4, Height: 4, BitDepth: 16,
            Hfr: null, StarCount: null, Eccentricity: null, GuidingRmsArcsec: null, SnrEstimate: null,
            QualityScore: null, Rating: 0, Tags: []);

        [Test]
        public void Saving_a_light_advances_the_sequence() {
            using var feed = new FrameSolveFeed();
            Assert.That(feed.LatestLight, Is.Null);
            var a = Guid.NewGuid();
            var b = Guid.NewGuid();
            feed.RecordLightSaved(a);
            feed.RecordLightSaved(b);
            Assert.That(feed.LatestLight!.FrameId, Is.EqualTo(b));
            Assert.That(feed.LatestLight.Sequence, Is.EqualTo(2));
        }

        [Test]
        public async Task Solving_reads_the_catalogued_file_and_returns_the_solved_centre() {
            var id = Guid.NewGuid();
            var frames = new Mock<IFrameRepository>();
            frames.Setup(f => f.GetAsync(id, It.IsAny<CancellationToken>())).ReturnsAsync(Frame(id, "/captures/m42.fits"));
            var solver = new Mock<IPlateSolveService>();
            solver.Setup(s => s.SolveImage(It.IsAny<OpenAstroAra.Image.Interfaces.IImageData>(), It.IsAny<Coordinates?>(), null, It.IsAny<CancellationToken>()))
                .ReturnsAsync(new PlateSolveResult { Success = true, Coordinates = Target });
            using var feed = new FrameSolveFeed(frames.Object, solver.Object, profileService: new HeadlessProfileService()) {
                PixelLoader = (path, _) => {
                    Assert.That(path, Is.EqualTo("/captures/m42.fits"));
                    return Task.FromResult((new ushort[16], 4, 4, 1));
                },
            };

            var solved = await feed.SolveFrameAsync(id, CancellationToken.None);

            Assert.That(solved, Is.Not.Null);
            Assert.That(solved!.RADegrees, Is.EqualTo(Target.RADegrees).Within(1e-9));
        }

        [Test]
        public async Task A_light_recorded_before_its_save_lands_is_solved_only_once_it_is_saved() {
            // Sequence frames are saved in the background: the camera records the light at hand-off so
            // the trigger sees it in capture order, and the solve waits for the catalog row.
            var id = Guid.NewGuid();
            var frames = new Mock<IFrameRepository>();
            frames.Setup(f => f.GetAsync(id, It.IsAny<CancellationToken>())).ReturnsAsync(Frame(id, "/captures/m42.fits"));
            var solver = new Mock<IPlateSolveService>();
            solver.Setup(s => s.SolveImage(It.IsAny<OpenAstroAra.Image.Interfaces.IImageData>(), It.IsAny<Coordinates?>(), null, It.IsAny<CancellationToken>()))
                .ReturnsAsync(new PlateSolveResult { Success = true, Coordinates = Target });
            using var feed = new FrameSolveFeed(frames.Object, solver.Object, profileService: new HeadlessProfileService()) {
                PixelLoader = (_, _) => Task.FromResult((new ushort[16], 4, 4, 1)),
            };
            var saved = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);

            feed.RecordLightSaved(id, saved.Task);
            Assert.That(feed.LatestLight!.FrameId, Is.EqualTo(id), "recorded at once");
            var solving = feed.SolveFrameAsync(id, CancellationToken.None);
            await Task.Delay(200);
            Assert.That(solving.IsCompleted, Is.False);
            frames.Verify(f => f.GetAsync(id, It.IsAny<CancellationToken>()), Times.Never, "no catalog read before the save lands");

            saved.SetResult();
            Assert.That(await solving, Is.Not.Null);
        }

        [Test]
        public async Task A_light_that_is_never_saved_is_reported_unsolved() {
            var id = Guid.NewGuid();
            var frames = new Mock<IFrameRepository>();
            using var feed = new FrameSolveFeed(frames.Object, new Mock<IPlateSolveService>().Object, profileService: new HeadlessProfileService());
            var saved = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
            feed.RecordLightSaved(id, saved.Task);

            var solving = feed.SolveFrameAsync(id, CancellationToken.None);
            saved.SetException(new System.IO.IOException("the drive is gone"));

            Assert.That(await solving, Is.Null);
            frames.Verify(f => f.GetAsync(It.IsAny<Guid>(), It.IsAny<CancellationToken>()), Times.Never);
        }

        [Test]
        public async Task The_frames_fits_binning_reaches_the_solver() {
            // #1136 bot round 3 — the feed built an empty ImageMetaData, so a 2x2 light solved at half
            // its true scale; the loader now carries XBINNING and the image must say 2.
            var id = Guid.NewGuid();
            var frames = new Mock<IFrameRepository>();
            frames.Setup(f => f.GetAsync(id, It.IsAny<CancellationToken>())).ReturnsAsync(Frame(id, "/captures/binned.fits"));
            OpenAstroAra.Image.Interfaces.IImageData? seen = null;
            var solver = new Mock<IPlateSolveService>();
            solver.Setup(s => s.SolveImage(It.IsAny<OpenAstroAra.Image.Interfaces.IImageData>(), It.IsAny<Coordinates?>(), null, It.IsAny<CancellationToken>()))
                .Callback<OpenAstroAra.Image.Interfaces.IImageData, Coordinates?, IProgress<OpenAstroAra.Core.Model.ApplicationStatus>?, CancellationToken>((img, _, _, _) => seen = img)
                .ReturnsAsync(new PlateSolveResult { Success = true, Coordinates = Target });
            using var feed = new FrameSolveFeed(frames.Object, solver.Object, profileService: new HeadlessProfileService()) {
                PixelLoader = (_, _) => Task.FromResult((new ushort[16], 4, 4, 2)),
            };

            await feed.SolveFrameAsync(id, CancellationToken.None);

            Assert.That(seen, Is.Not.Null);
            Assert.That(seen!.MetaData.Camera.BinX, Is.EqualTo(2));
            Assert.That(PlateSolveService.BinningOf(seen), Is.EqualTo(2));
        }

        [Test]
        public async Task A_failed_solve_or_a_missing_frame_reads_as_null() {
            var id = Guid.NewGuid();
            var frames = new Mock<IFrameRepository>();
            frames.Setup(f => f.GetAsync(id, It.IsAny<CancellationToken>())).ReturnsAsync(Frame(id, "/captures/m42.fits"));
            var solver = new Mock<IPlateSolveService>();
            solver.Setup(s => s.SolveImage(It.IsAny<OpenAstroAra.Image.Interfaces.IImageData>(), It.IsAny<Coordinates?>(), null, It.IsAny<CancellationToken>()))
                .ReturnsAsync(new PlateSolveResult { Success = false });
            using var feed = new FrameSolveFeed(frames.Object, solver.Object, profileService: new HeadlessProfileService()) {
                PixelLoader = (_, _) => Task.FromResult((new ushort[16], 4, 4, 1)),
            };

            Assert.That(await feed.SolveFrameAsync(id, CancellationToken.None), Is.Null, "solver said no");
            Assert.That(await feed.SolveFrameAsync(Guid.NewGuid(), CancellationToken.None), Is.Null, "unknown frame");

            using var unwired = new FrameSolveFeed();
            Assert.That(await unwired.SolveFrameAsync(id, CancellationToken.None), Is.Null, "no repository/solver wired");
        }

        [Test]
        public async Task A_loader_fault_reads_as_null_not_an_exception() {
            var id = Guid.NewGuid();
            var frames = new Mock<IFrameRepository>();
            frames.Setup(f => f.GetAsync(id, It.IsAny<CancellationToken>())).ReturnsAsync(Frame(id, "/captures/gone.fits"));
            using var feed = new FrameSolveFeed(frames.Object, new Mock<IPlateSolveService>().Object, profileService: new HeadlessProfileService()) {
                PixelLoader = (_, _) => throw new System.IO.FileNotFoundException(),
            };
            Assert.That(await feed.SolveFrameAsync(id, CancellationToken.None), Is.Null);
        }
    }
}
