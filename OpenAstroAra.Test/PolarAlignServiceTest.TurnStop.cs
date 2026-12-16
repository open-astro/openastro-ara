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
using OpenAstroAra.Server.Contracts.WsEvents;
using OpenAstroAra.Server.Services;
using OpenAstroAra.Test.PolarAlign;
using System;
using System.Collections.Concurrent;
using System.Linq;
using System.Text.Json;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Test {

    /// <summary>
    /// #2067 — a turn ends when the mount is seen standing still, as NINA waits while the mount reports Slewing: the stop is
    /// sent again while it is not, a stop that hangs or is lost has a backup, a late or failed reading is read again, and a
    /// mount that turns on (or is never seen still) ends the run with no frame taken. On the fake GEM, at the daemon's own
    /// turn-stop timings; the clock is the one the turns move, so the waits take no real time.
    /// </summary>
    public partial class PolarAlignServiceTest {

        /// <summary>Solves where the tube really points, and records what the mount did when each frame was solved.</summary>
        private sealed class FrameWatchSolver(FakeGemMount mount) : IPolarAlignFrameSolver {
            public ConcurrentQueue<(TimeSpan At, bool Moving, int Turns)> Frames { get; } = new();
            /// <summary>Called with the number of the frame (1 = the first point's) before it is solved.</summary>
            public Action<int>? OnFrame { get; set; }

            public Task<PolarAlignSolveOutcome> SolveAsync(string fitsPath, int binning, double? hintRaDegJnow, double? hintDecDegJnow, CancellationToken ct) {
                OnFrame?.Invoke(Frames.Count + 1);
                Frames.Enqueue((mount.Now, mount.IsMoving, RaTurns(mount).Length));
                var (ra, dec) = mount.TrueSky;
                return Task.FromResult(new PolarAlignSolveOutcome(true, ra, dec));
            }
        }

        /// <summary>The routine on the fake at the daemon's 3°/s and its turn-stop timings, with NINA's 10° steps. Its
        /// exit's window is cut to 1 s: that one runs in real time.</summary>
        private static (PolarAlignService Svc, FrameWatchSolver Frames) NewTurnStopService(FakeGemMount mount, WsRecorder ws,
                Microsoft.Extensions.Logging.ILogger<PolarAlignService>? logger = null) {
            mount.EventCount = () => ws.Events.Count;
            var frames = new FrameWatchSolver(mount);
            var svc = NewServiceOn(NewFake(), frames, mount, ws, TenDegreeStore(), logger: logger);
            UseTheContractsStopTimings(svc);
            svc.AxisSettle = TimeSpan.FromSeconds(2.5);
            svc.StopVerifyWindow = TimeSpan.FromSeconds(1);
            return (svc, frames);
        }

        /// <summary>The end Stop of a run that measured: back to the bench's quick confirmation.</summary>
        private static async Task StopQuicklyAsync(PolarAlignService svc) {
            svc.StopVerifyPoll = TimeSpan.FromMilliseconds(1);
            svc.StopVerifyStillFor = TimeSpan.Zero;
            svc.StopVerifyNotBefore = TimeSpan.Zero;
            await svc.StopAsync(null, CancellationToken.None).ConfigureAwait(false);
        }

        private static StopEntry[] RaStops(FakeGemMount mount) =>
            mount.Stops.Where(s => s.Kind == StopKind.AxisStop && s.Axis == 0).ToArray();

        // ── a mount that stands still ────────────────────────────────────────────────────────

        // The second case is a mount whose driver never reports Slewing while a motor runs (ASCOM leaves room for it, and
        // AlpacaBridge drops it as soon as the stop went out): its position says the same.
        [TestCase(true)]
        [TestCase(false)]
        public async Task A_mount_that_stops_at_once_waits_no_longer_after_a_turn_than_its_settle(bool reportsSlewing) {
            var mount = PolledGemAt(-4.0);
            mount.SlewingFalseAfter = reportsSlewing ? null : TimeSpan.Zero;
            var ws = new WsRecorder();
            var (svc, frames) = NewTurnStopService(mount, ws);
            using var _ = svc;

            await FineRunToAdjustingAsync(svc).ConfigureAwait(false);
            var stops = RaStops(mount).Length;
            await StopQuicklyAsync(svc).ConfigureAwait(false);

            var turns = RaTurns(mount);
            Assert.That(turns, Has.Length.EqualTo(2), mount.Describe());
            foreach (var turn in turns) {
                var frame = frames.Frames.First(f => f.Turns == turn.Index + 1);
                Assert.That(frame.Moving, Is.False);
                Assert.That((frame.At - turn.EndedAt!.Value).TotalSeconds, Is.InRange(2.5, 2.8), "the 2.5 s settle, with the check inside it");
            }
            Assert.That(stops, Is.EqualTo(2), "one stop a turn");
        }

        // ── a stop that is lost, fails or hangs ──────────────────────────────────────────────

        [TestCase(true, false)]
        [TestCase(false, false)]
        [TestCase(true, true)]
        public async Task A_turns_stop_that_is_lost_is_sent_again_and_no_frame_is_taken_while_the_mount_turns(bool reportsSlewing, bool refused) {
            var mount = PolledGemAt(-4.0);
            mount.SlewingFalseAfter = reportsSlewing ? null : TimeSpan.Zero;
            if (refused) {
                mount.AxisStopsFail = 1; // the driver answers the stop with an error
            } else {
                mount.MoveAxisStopIgnored = 1; // the stop is answered, and the motor runs on
            }
            var ws = new WsRecorder();
            var (svc, frames) = NewTurnStopService(mount, ws);
            using var _ = svc;

            await FineRunToAdjustingAsync(svc).ConfigureAwait(false);
            await StopQuicklyAsync(svc).ConfigureAwait(false);

            Assert.That(ws.Count(WsEventCatalog.PolarAlignError), Is.Zero);
            Assert.That(frames.Frames.Select(f => f.Moving), Has.All.False, "a frame was taken while the mount turned. " + mount.Describe());
            var turns = RaTurns(mount);
            Assert.That(turns, Has.Length.EqualTo(2), mount.Describe());
            Assert.That(turns.Select(t => t.End), Has.All.EqualTo(MotionEnd.Stopped), "the second stop ended the first turn");
            Assert.That(Math.Abs(turns[0].TrueDeltaHaDeg), Is.InRange(15.0, 18.0), "stopped about 2 s late, at 3°/s");
            Assert.That(Math.Abs(turns[1].TrueDeltaHaDeg), Is.EqualTo(10.0).Within(TrueTurnToleranceDeg));
            mount.AssertEndedStopped(tracking: false);
        }

        [Test]
        public async Task A_turns_stop_that_hangs_is_sent_again_after_its_time_limit_and_never_lands_on_the_next_turn() {
            var mount = PolledGemAt(-4.0);
            var clock = (ManualMountClock)mount.Clock;
            var stuck = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
            mount.HangNextStop = stuck;
            var ws = new WsRecorder();
            var (svc, frames) = NewTurnStopService(mount, ws);
            using var _ = svc;
            svc.StopCommandTimeout = TimeSpan.FromMilliseconds(100); // real time: the hung stop's limit
            Task? waiting = null;
            frames.OnFrame = n => {
                if (n == 2) {
                    clock.AutoAdvance = false; // from the second point on, the next wait on the clock is held
                    waiting = clock.TimerSet.Task;
                }
            };

            await svc.StartAsync(null, CancellationToken.None).ConfigureAwait(false);
            await mount.StopHung.Task.WaitAsync(SignalTimeout).ConfigureAwait(false);
            await ws.WhenCountAsync(WsEventCatalog.PolarAlignFrameComplete, 2).WaitAsync(SignalTimeout).ConfigureAwait(false);
            await waiting!.WaitAsync(SignalTimeout).ConfigureAwait(false);

            var first = RaTurns(mount).Single();
            Assert.That(first.End, Is.EqualTo(MotionEnd.Stopped), "a second stop ended the turn while the first one hung. " + mount.Describe());
            Assert.That(frames.Frames.Select(f => f.Moving), Has.All.False);
            Assert.That(svc.IsMovingMount, Is.False, "the second turn waits for the hung stop: it would stop that turn's motor");

            stuck.TrySetResult(); // the hung stop reaches the mount at last
            clock.AutoAdvance = true;
            clock.Advance(TimeSpan.Zero);
            Assert.That((await PollStateAsync(svc, "adjusting", "failed").ConfigureAwait(false)).State, Is.EqualTo("adjusting"));
            await StopQuicklyAsync(svc).ConfigureAwait(false);

            Assert.That(RaTurns(mount), Has.Length.EqualTo(2));
            Assert.That(Math.Abs(RaTurns(mount)[1].TrueDeltaHaDeg), Is.EqualTo(10.0).Within(TrueTurnToleranceDeg), "the whole second turn. " + mount.Describe());
        }

        // ── readings that are late or fail ───────────────────────────────────────────────────

        // Why Polar Align failed 15 of 15 rig runs on 2026-11-24: one late or failed reading ended a run. Here it is read again.
        [Test]
        public async Task A_reading_that_fails_every_other_time_after_a_turn_does_not_fail_the_run() {
            var mount = PolledGemAt(-4.0);
            var reads = 0;
            mount.OnFreshRead = _ => mount.FreshReadsFail = Interlocked.Increment(ref reads) % 2;
            var ws = new WsRecorder();
            var (svc, frames) = NewTurnStopService(mount, ws);
            using var _ = svc;

            await FineRunToAdjustingAsync(svc).ConfigureAwait(false);
            mount.OnFreshRead = null;
            mount.FreshReadsFail = 0;
            await StopQuicklyAsync(svc).ConfigureAwait(false);

            Assert.That(ws.Count(WsEventCatalog.PolarAlignError), Is.Zero);
            Assert.That(frames.Frames.Select(f => f.Moving), Has.All.False);
            Assert.That(RaTurns(mount).Select(t => t.TrueDeltaHaDeg), Is.EqualTo(TwoTurnsEast).Within(TrueTurnToleranceDeg), mount.Describe());
        }

        [Test]
        public async Task A_still_mount_whose_readings_come_seconds_apart_is_not_taken_for_one_that_turns() {
            // A mount that does not track again at once after a MoveAxis: stood still, its RA grows with the sky, 0.05° in 12 s. After the first turn
            // the readings fail, but for those of one second (too short to confirm) and those from 17.7 s on (just before a stop is due again).
            var mount = PolledGemAt(-4.0);
            mount.OnFreshRead = _ => {
                var first = RaTurns(mount).FirstOrDefault(t => t.EndedAt is not null);
                var since = first is null ? -1.0 : (mount.Now - first.EndedAt!.Value).TotalSeconds;
                if (first is not null && RaTurns(mount).Length == 1 && mount.Tracking) {
                    mount.SetTrackingEnabled(false);
                }
                mount.FreshReadsFail = first is null || RaTurns(mount).Length > 1 || since is >= 4.0 and < 5.0 or >= 17.7 ? 0 : 1;
            };
            var ws = new WsRecorder();
            var (svc, frames) = NewTurnStopService(mount, ws);
            using var _ = svc;

            await FineRunToAdjustingAsync(svc).ConfigureAwait(false);
            mount.OnFreshRead = null;
            mount.FreshReadsFail = 0;
            await StopQuicklyAsync(svc).ConfigureAwait(false);

            var settled = frames.Frames.First(f => f.Turns == 1).At - RaTurns(mount)[0].EndedAt!.Value;
            Assert.That(settled.TotalSeconds, Is.LessThan(19.0), "the first good reading after the gap confirms it");
        }

        [Test]
        public async Task Readings_that_each_take_longer_than_a_stop_may_take_still_confirm_a_turn() {
            // In real time, the daemon's timings twenty times as fast: every reading takes 4 s of them, the longest stall seen
            // on the rig, past the 3 s a stop command gets.
            var mount = GemAt(-4.0, 85.0, lstHours: 20.0);
            mount.SlowReads = TimeSpan.FromMilliseconds(200);
            var ws = new WsRecorder();
            using var svc = NewGemService(mount, ws);
            Assert.That(svc.TurnReadTimeout, Is.GreaterThan(TimeSpan.FromSeconds(4)));
            Assert.That(svc.TurnStopWindow, Is.GreaterThanOrEqualTo(TimeSpan.FromSeconds(20)));
            svc.StopCommandTimeout = TimeSpan.FromMilliseconds(150);
            svc.TurnReadTimeout = TimeSpan.FromSeconds(10); // a loaded test machine must not make the reading later than it is
            svc.StopVerifyStillFor = TimeSpan.FromMilliseconds(75);
            svc.StopVerifyNotBefore = TimeSpan.FromMilliseconds(100);

            await FineRunToAdjustingAsync(svc).ConfigureAwait(false);
            mount.SlowReads = TimeSpan.Zero;
            await svc.StopAsync(null, CancellationToken.None).ConfigureAwait(false);

            Assert.That(ws.Count(WsEventCatalog.PolarAlignError), Is.Zero);
            Assert.That(RaTurns(mount), Has.Length.EqualTo(2));
        }

        [Test]
        public async Task A_turns_stop_is_sent_again_while_a_reading_hangs() {
            // The stop is lost and the first reading after it hangs: the next stop does not wait for that reading.
            var mount = GemAt(-4.0, 85.0, lstHours: 20.0);
            mount.MoveAxisStopIgnored = 1;
            var hang = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
            mount.HangReads = hang;
            var ws = new WsRecorder();
            using var svc = NewGemService(mount, ws);
            svc.StopResendAfter = TimeSpan.FromMilliseconds(100);

            await svc.StartAsync(null, CancellationToken.None).ConfigureAwait(false);
            await mount.ReadHung.Task.WaitAsync(SignalTimeout).ConfigureAwait(false);
            var deadline = DateTime.UtcNow + TimeSpan.FromSeconds(4); // the reading's own limit is 6 s
            while (mount.IsMoving && DateTime.UtcNow < deadline) {
                await Task.Delay(10).ConfigureAwait(false);
            }

            Assert.That(mount.IsMoving, Is.False, "the second stop went out with the reading still on its way. " + mount.Describe());
            mount.HangReads = null;
            hang.TrySetResult();
            await svc.StopAsync(null, CancellationToken.None).ConfigureAwait(false);
        }

        // ── a mount that is not seen still ───────────────────────────────────────────────────

        // MoveAxis 0 does nothing on this mount, AbortSlew does: the turn's check gives up after three stops, and the run's
        // own exit, which sends AbortSlew, stops it.
        [TestCase(true)]
        [TestCase(false)]
        public async Task A_mount_that_turns_on_after_three_stops_ends_the_run_with_no_frame_and_is_stopped_by_the_exit(bool reportsSlewing) {
            var mount = PolledGemAt(-4.0);
            mount.SlewingFalseAfter = reportsSlewing ? null : TimeSpan.Zero;
            mount.MoveAxisStopIgnored = int.MaxValue;
            var ws = new WsRecorder();
            var (svc, frames) = NewTurnStopService(mount, ws);
            using var _ = svc;
            svc.StopVerifyStillFor = TimeSpan.FromSeconds(1.5);
            svc.StopVerifyWindow = TimeSpan.FromSeconds(8); // the exit confirms its stop in real time

            await svc.StartAsync(null, CancellationToken.None).ConfigureAwait(false);
            var error = await WaitForEventAsync(ws, WsEventCatalog.PolarAlignError).ConfigureAwait(false);

            Assert.That(error.GetProperty("reason").GetString(), Is.EqualTo("slew_failed"));
            Assert.That(error.GetProperty("message").GetString(), Does.Contain("kept turning").And.Not.Contain("Cut the mount's power"));
            Assert.That(error.TryGetProperty("stop_unconfirmed", out JsonElement _), Is.False, "the exit confirmed its stop");
            Assert.That(frames.Frames, Has.Count.EqualTo(1), "no frame after the turn");
            var turn = RaTurns(mount).Single();
            Assert.That(turn.End, Is.EqualTo(MotionEnd.Aborted), mount.Describe());
            var abort = mount.Stops.First(s => s.Kind == StopKind.Abort);
            Assert.That(RaStops(mount).Count(s => s.Index < abort.Index), Is.EqualTo(PolarAlignService.StopSends), "then the exit's AbortSlew");
            Assert.That(Math.Abs(turn.TrueDeltaHaDeg), Is.LessThan(10.0 + (3.0 * 7.0)), "given up within 7 s");
            mount.AssertEndedStopped(tracking: false);
        }

        [Test]
        public async Task A_mount_no_stop_stops_after_a_turn_ends_the_run_as_mount_did_not_stop_with_the_plain_sentence() {
            var mount = PolledGemAt(-4.0);
            mount.MoveAxisStopIgnored = int.MaxValue;
            mount.AbortIgnored = int.MaxValue;
            var ws = new WsRecorder();
            var (svc, frames) = NewTurnStopService(mount, ws);
            using var _ = svc;

            await svc.StartAsync(null, CancellationToken.None).ConfigureAwait(false);
            var error = await WaitForEventAsync(ws, WsEventCatalog.PolarAlignError).ConfigureAwait(false);

            Assert.That(error.GetProperty("reason").GetString(), Is.EqualTo(PolarAlignService.MountDidNotStop));
            Assert.That(error.GetProperty("message").GetString(), Is.EqualTo(PolarAlignService.CutPowerSentence));
            Assert.That(ws.Count(WsEventCatalog.PolarAlignError), Is.EqualTo(1), "told once");
            Assert.That(frames.Frames, Has.Count.EqualTo(1), "no frame after the turn");
            Assert.That(mount.PositionUnverifiedReason, Is.Not.Null, "the position is unverified: no GoTo, Park or next run");
        }

        [Test]
        public async Task A_mount_that_gives_no_reading_after_a_turn_ends_the_run_at_the_window_with_no_frame() {
            var mount = PolledGemAt(-4.0);
            mount.FreshReadsFail = int.MaxValue;
            var ws = new WsRecorder();
            var (svc, frames) = NewTurnStopService(mount, ws);
            using var _ = svc;

            await svc.StartAsync(null, CancellationToken.None).ConfigureAwait(false);
            var error = await WaitForEventAsync(ws, WsEventCatalog.PolarAlignError).ConfigureAwait(false);

            Assert.That(error.GetProperty("reason").GetString(), Is.EqualTo(PolarAlignService.MountDidNotStop));
            Assert.That(frames.Frames, Has.Count.EqualTo(1), "no frame after the turn");
            var turn = RaTurns(mount).Single();
            var stops = mount.Stops.Where(s => s.Kind == StopKind.AxisStop && s.Axis == 0).TakeWhile(s => s.At < turn.EndedAt + svc.TurnStopWindow).ToArray();
            Assert.That(stops, Has.Length.InRange(8, 11), "sent again about every 2 s for the 20 s window. " + mount.Describe());
            Assert.That(mount.Now - turn.EndedAt!.Value, Is.InRange(svc.TurnStopWindow, svc.TurnStopWindow + TimeSpan.FromSeconds(1)));
        }

        [Test]
        public async Task A_Stop_while_a_turn_waits_for_the_mount_to_stand_still_ends_the_run_as_stopped() {
            var mount = PolledGemAt(-4.0);
            var clock = (ManualMountClock)mount.Clock;
            mount.FreshReadsFail = int.MaxValue;
            Task? waiting = null;
            mount.OnFreshRead = _ => {
                if (waiting is null) {
                    clock.AutoAdvance = false;
                    waiting = clock.TimerSet.Task;
                }
            };
            var ws = new WsRecorder();
            var (svc, frames) = NewTurnStopService(mount, ws);
            using var _ = svc;
            await svc.StartAsync(null, CancellationToken.None).ConfigureAwait(false);
            await mount.FirstMove.Task.WaitAsync(SignalTimeout).ConfigureAwait(false);
            Assert.That(() => waiting?.IsCompleted, Is.True.After(5000, 10), "the turn waits for a reading");
            Assert.That(svc.IsMovingMount, Is.True, "the turn is not over until the mount is seen still");

            mount.FreshReadsFail = 0;
            await StopQuicklyAsync(svc).ConfigureAwait(false);

            Assert.That((await svc.GetStatusAsync(CancellationToken.None).ConfigureAwait(false)).State, Is.EqualTo("stopped"));
            Assert.That(ws.Count(WsEventCatalog.PolarAlignError), Is.Zero);
            Assert.That(frames.Frames, Has.Count.EqualTo(1), "no frame after the turn");
            mount.AssertEndedStopped(tracking: false);
        }

        [Test]
        public async Task Stop_Mount_while_a_turn_waits_for_the_mount_to_stand_still_ends_the_run_at_once() {
            var mount = PolledGemAt(-4.0);
            mount.FreshReadsFail = int.MaxValue;
            var pressed = 0;
            mount.OnFreshRead = _ => {
                if (!mount.IsMoving && RaTurns(mount).Length == 1 && Interlocked.Exchange(ref pressed, 1) == 0) {
                    mount.AbortSlewAsync("user_request", CancellationToken.None).GetAwaiter().GetResult();
                }
            };
            var ws = new WsRecorder();
            var (svc, frames) = NewTurnStopService(mount, ws);
            using var _ = svc;

            await svc.StartAsync(null, CancellationToken.None).ConfigureAwait(false);
            var error = await WaitForEventAsync(ws, WsEventCatalog.PolarAlignError).ConfigureAwait(false);

            Assert.That(error.GetProperty("reason").GetString(), Is.EqualTo("slew_aborted_externally"));
            Assert.That(mount.Now - RaTurns(mount).Single().EndedAt!.Value, Is.LessThan(TimeSpan.FromSeconds(2)), "not after the 20 s window");
            Assert.That(frames.Frames, Has.Count.EqualTo(1), "no frame after the turn");
        }

        // ── the log ──────────────────────────────────────────────────────────────────────────

        [Test]
        public async Task A_turn_logs_how_long_each_motor_command_and_the_wait_for_the_mount_took() {
            var mount = PolledGemAt(-4.0);
            var logger = new CapturingLogger();
            var ws = new WsRecorder();
            var (svc, _) = NewTurnStopService(mount, ws, logger);
            using var __ = svc;

            await FineRunToAdjustingAsync(svc).ConfigureAwait(false);

            var lines = logger.Entries.Select(e => e.Message).ToArray();
            var firstTurn = lines.SkipWhile(l => !l.Contains("RA motor turn of 10.0°", StringComparison.Ordinal))
                .TakeWhile(l => !l.Contains("\"seed-b\"", StringComparison.Ordinal) && !l.Contains("seed-b", StringComparison.Ordinal)).ToArray();
            var all = string.Join("\n", firstTurn);
            Assert.That(firstTurn, Has.Some.Match(@"motor start took \d+\.\d\d s"), all);
            Assert.That(firstTurn, Has.Some.Match(@"motor lease renewal took \d+\.\d\d s"), all);
            Assert.That(firstTurn, Has.Some.Match(@"MoveAxis primary 0 took \d+\.\d\d s"), all);
            Assert.That(firstTurn, Has.Some.Match(@"stood still 2\.\d s after the stop \(1 stop sends\)"), all);
            await StopQuicklyAsync(svc).ConfigureAwait(false);
        }
    }
}
