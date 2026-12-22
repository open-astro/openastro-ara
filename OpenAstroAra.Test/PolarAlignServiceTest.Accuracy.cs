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
using OpenAstroAra.Server.Contracts;
using OpenAstroAra.Server.Contracts.WsEvents;
using OpenAstroAra.Server.Services;
using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Test {

    /// <summary>
    /// Polar Align's accuracy fixes through the routine: a point retaken until it has its solves, the run's spread on the
    /// status, the repeat test, and the drift cross-check beside the result.
    /// </summary>
    public partial class PolarAlignServiceTest {

        /// <summary>Answers where the bench mount points, except for the frames it names, which do not solve.</summary>
        private sealed class FailingFramesSolver : IPolarAlignFrameSolver, IMountSky {
            public Func<(double RaDeg, double DecDeg)>? Sky { get; set; }
            public HashSet<string> Fail { get; } = new(StringComparer.Ordinal);
            public List<string> Frames { get; } = new();
            public Task<PolarAlignSolveOutcome> SolveAsync(string fitsPath, int binning, double? hintRa, double? hintDec, CancellationToken ct) {
                var frame = Path.GetFileNameWithoutExtension(fitsPath);
                lock (Frames) {
                    Frames.Add(frame);
                }
                return Task.FromResult(Fail.Contains(frame) || Sky is null
                    ? new PolarAlignSolveOutcome(false, 0, 0)
                    : new PolarAlignSolveOutcome(true, Sky().RaDeg, PoleMountDecDeg));
            }
        }

        private static readonly string[] SixSeedAFrames = { "seed-a-1", "seed-a-2", "seed-a-3", "seed-a-4", "seed-a-5", "seed-a-6" };

        [Test]
        public async Task A_point_whose_solves_fail_is_retaken_until_it_has_its_three_good_solves() {
            var solver = new FailingFramesSolver();
            // Three failures after one solve: before, the point stood on that one solve (2026-12-16, check-3).
            solver.Fail.UnionWith(["seed-a-2", "seed-a-3", "seed-a-4"]);
            var logger = new CapturingLogger();
            using var svc = NewService(NewFake(), solver, NewPoleMount(), store: StoreWith(s => s with { FramesPerPoint = 3 }), logger: logger);

            await svc.StartAsync(null, CancellationToken.None).ConfigureAwait(false);
            var status = await PollStateAsync(svc, "adjusting", "failed").ConfigureAwait(false);
            await svc.StopAsync(null, CancellationToken.None).ConfigureAwait(false);

            Assert.That(status.State, Is.EqualTo("adjusting"));
            List<string> frames;
            lock (solver.Frames) {
                frames = solver.Frames.Where(f => f.StartsWith("seed-a-", StringComparison.Ordinal)).ToList();
            }
            Assert.That(frames, Is.EqualTo(SixSeedAFrames),
                "three failed frames, retaken until three solved");
            Assert.That(logger.Entries.Any(e => e.EventId == 4574 && e.Message.Contains("seed-a: 3 solves averaged (3 failed)", StringComparison.Ordinal)),
                Is.True);
        }

        [Test]
        public async Task A_point_with_one_good_solve_of_six_is_retaken_and_still_short_the_run_stops_and_says_why() {
            var solver = new FailingFramesSolver();
            solver.Fail.UnionWith(Enumerable.Range(2, 11).Select(i => "seed-a-" + i)); // seed-a-1 alone solves, retake none
            var ws = new WsRecorder();
            using var svc = NewService(NewFake(), solver, NewPoleMount(), ws, store: StoreWith(s => s with { FramesPerPoint = 3 }));

            await svc.StartAsync(null, CancellationToken.None).ConfigureAwait(false);
            var status = await PollStateAsync(svc, "adjusting", "failed").ConfigureAwait(false);
            var error = await WaitForEventAsync(ws, WsEventCatalog.PolarAlignError).ConfigureAwait(false);

            Assert.That(status.State, Is.EqualTo("failed"));
            Assert.That(error.GetProperty("reason").GetString(), Is.EqualTo("seed_solve_failed"));
            Assert.That(error.GetProperty("message").GetString(), Does.Contain("seed-a point solved only 1 of 6 frames, twice"));
            lock (solver.Frames) {
                Assert.That(solver.Frames, Does.Contain("seed-a-6").And.Contain("seed-a-7"), "six tries, then the point once more");
            }
        }

        [Test]
        public async Task The_status_shows_the_spread_the_run_turns_and_the_live_readouts_noise_and_steadiness() {
            var ws = new WsRecorder();
            using var svc = NewService(NewFake(), new MountFollowingSolver(), NewPoleMount(), ws, store: NewStore());

            await svc.StartAsync(null, CancellationToken.None).ConfigureAwait(false);
            await PollStateAsync(svc, "adjusting", "failed").ConfigureAwait(false);
            // Enough live readings for a steady readout (the bench solver answers the same place each time).
            await ws.WhenAsync(events => events.Count(e => e.Type == WsEventCatalog.PolarAlignProgress) > PolarAlignLiveSmoother.SteadySamples + 1)
                .WaitAsync(SignalTimeout).ConfigureAwait(false);
            var status = await svc.GetStatusAsync(CancellationToken.None).ConfigureAwait(false);
            await svc.StopAsync(null, CancellationToken.None).ConfigureAwait(false);

            Assert.That((status.TurnSpreadDeg, status.TurnSpreadNote), Is.EqualTo(((double?)60.0, (string?)null)));
            Assert.That(status.LiveSamples, Is.GreaterThanOrEqualTo(PolarAlignLiveSmoother.SteadySamples));
            Assert.That(status.Steady, Is.True);
            // Its first readings carry the noise assumed until the readings show their own.
            Assert.That(status.LiveSigmaArcmin, Is.GreaterThan(0.0).And.LessThanOrEqualTo(PolarAlignLiveSmoother.SteadySigmaArcmin));
            Assert.That(status.CurrentSigmaArcmin, Is.Not.Null, "the error is never shown without its ±");
            var progress = ws.Events.Last(e => e.Type == WsEventCatalog.PolarAlignProgress).Payload;
            Assert.That(progress.GetProperty("steady").GetBoolean(), Is.True);
            Assert.That(progress.GetProperty("live_samples").GetInt32(), Is.GreaterThanOrEqualTo(PolarAlignLiveSmoother.SteadySamples));
            var started = ws.Events.First(e => e.Type == WsEventCatalog.PolarAlignStarted).Payload;
            Assert.That((started.GetProperty("mode").GetString(), started.GetProperty("turn_spread_deg").GetDouble()), Is.EqualTo(("align", 60.0)));
        }

        [Test]
        public async Task A_repeat_test_measures_count_times_without_adjusting_and_stores_its_spread() {
            var log = new RecordingLog();
            var ws = new WsRecorder();
            var solver = new ScatterSolver();
            using var svc = NewService(NewFake(), solver, NewPoleMount(), ws, store: NewStore(), log: log);

            Assert.That(() => svc.StartPrecisionAsync(9, null, CancellationToken.None), Throws.TypeOf<ArgumentOutOfRangeException>());
            await svc.StartPrecisionAsync(2, null, CancellationToken.None).ConfigureAwait(false);
            var status = await PollStateAsync(svc, "checked", "failed").ConfigureAwait(false);

            Assert.That(status.State, Is.EqualTo("checked"));
            Assert.That(ws.Events.Any(e => e.Type == WsEventCatalog.PolarAlignProgress), Is.False, "no live adjust loop");
            Assert.That(solver.Answers.Any(a => a.Frame.StartsWith("seed-", StringComparison.Ordinal)), Is.False, "no align measurement");
            Assert.That(solver.Answers.Count(a => a.Frame == "check-1-1"), Is.EqualTo(2), "the verify measurement twice");
            var p = status.Precision!;
            Assert.That((p.Count, p.Done, p.Measurements.Count, p.FinishedUtc.HasValue), Is.EqualTo((2, 2, 2, true)));
            Assert.That(p.SpreadTotalArcmin, Is.Not.Null);
            Assert.That(p.StatedSigmaArcmin, Is.Not.Null);
            var checkedEvent = await WaitForEventAsync(ws, WsEventCatalog.PolarAlignChecked).ConfigureAwait(false);
            Assert.That(checkedEvent.GetProperty("precision").GetProperty("done").GetInt32(), Is.EqualTo(2));
            var row = log.Rows.Single(r => r.Outcome == PolarAlignService.PrecisionOutcome);
            Assert.That((row.PrecisionCount, row.PrecisionSpreadArcmin, row.FinalErrorArcmin), Is.EqualTo(((int?)2, p.SpreadTotalArcmin, p.MeanTotalArcmin)));
            Assert.That(status.LastPrecision?.SpreadTotalArcmin, Is.EqualTo(p.SpreadTotalArcmin), "kept for the next test's comparison");
        }

        [Test]
        public async Task The_status_shows_the_last_ten_minute_drift_beside_the_Polar_Align_result() {
            var store = NewStore();
            store.PutCalibrationState(store.GetCalibrationState() with {
                GuidingAssistant = new GuidingTuneRecordDto(DateTimeOffset.UtcNow, "rig", DecDeg: 0.4,
                    DriftPolarErrorArcmin: 2.4, DriftPolarLowerBound: true, DriftSeconds: 600, DriftAtUtc: DateTimeOffset.UtcNow),
            });
            using var svc = NewService(NewFake(), new ScriptedSolver(), NewPoleMount(), store: store);

            var drift = (await svc.GetStatusAsync(CancellationToken.None).ConfigureAwait(false)).DriftCheck;

            Assert.That(drift, Is.Not.Null);
            Assert.That((drift!.ErrorArcmin, drift.LowerBound, drift.Rough, drift.DecDeg, drift.Agreement), Is.EqualTo((2.4, true, true, (double?)0.4, (string?)null)));
        }
    }
}
