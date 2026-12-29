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
using OpenAstroAra.Test.PolarAlign;
using System;
using System.Collections.Concurrent;
using System.Diagnostics;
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
        // A driver that puts no time on its answers may serve an old one: the mount must be seen still for 4.5 s.
        [TestCase(true, true, 2.5)]
        [TestCase(false, true, 2.5)]
        [TestCase(true, false, 4.5)]
        public async Task A_mount_that_stops_at_once_waits_no_longer_after_a_turn_than_its_settle(bool reportsSlewing, bool stamped, double seconds) {
            var mount = PolledGemAt(-4.0);
            mount.StampsReadings = stamped;
            mount.SlewingFalseAfter = reportsSlewing ? null : TimeSpan.Zero;
            var ws = new WsRecorder();
            var (svc, frames) = NewTurnStopService(mount, ws);
            using var _ = svc;

            await FineRunToAdjustingAsync(svc).ConfigureAwait(false);
            var stops = RaStops(mount).Length;
            mount.StampsReadings = false; // the exit runs in real time, in which the fake's clock stands still
            await StopQuicklyAsync(svc).ConfigureAwait(false);

            var turns = RaTurns(mount);
            Assert.That(turns, Has.Length.EqualTo(2), mount.Describe());
            foreach (var turn in turns) {
                var frame = frames.Frames.First(f => f.Turns == turn.Index + 1);
                Assert.That(frame.Moving, Is.False);
                Assert.That((frame.At - turn.EndedAt!.Value).TotalSeconds, Is.InRange(seconds, seconds + 0.3), "the 2.5 s settle, with the check inside it, or the longer check");
            }
            Assert.That(stops, Is.EqualTo(2), "one stop a turn");
        }

        [TestCase(250)]
        [TestCase(900)]
        public async Task A_driver_that_serves_its_last_poll_with_a_time_stamp_confirms_a_turn_inside_the_settle(int pollMs) {
            // AlpacaBridge polls the mount every 0.25 s (older versions keep a state for 1 s) and serves that state, stamped,
            // whenever it is asked.
            var mount = PolledGemAt(-4.0);
            mount.DriverCache = TimeSpan.FromMilliseconds(pollMs);
            mount.StampsReadings = true;
            var ws = new WsRecorder();
            var (svc, frames) = NewTurnStopService(mount, ws);
            using var _ = svc;

            await FineRunToAdjustingAsync(svc).ConfigureAwait(false);
            var stops = RaStops(mount).Length;
            mount.StampsReadings = false; // the exit runs in real time, in which the fake's clock stands still
            await StopQuicklyAsync(svc).ConfigureAwait(false);

            foreach (var turn in RaTurns(mount)) {
                Assert.That((frames.Frames.First(f => f.Turns == turn.Index + 1).At - turn.EndedAt!.Value).TotalSeconds, Is.InRange(2.5, 2.8));
            }
            Assert.That(stops, Is.EqualTo(2), "one stop a turn");
        }

        // ── a driver that serves an old state while its link stalls ──────────────────────────

        // The link to the mount stalls for 4 s (the longest seen on the rig) just as the turn's stop goes out, and that stop
        // never gets through: the driver goes on serving the state it sampled last, at one place, not slewing. With a time
        // stamp on it the two readings are seen to be one sample. Without one, only readings further apart than such a stall
        // say that the mount stands.
        [TestCase(false, true)]
        [TestCase(false, false)]
        [TestCase(true, true)]
        [TestCase(true, false)]
        public async Task An_old_reading_served_while_the_link_stalls_is_not_taken_for_a_mount_that_stands_still(bool refused, bool stamped) {
            var mount = PolledGemAt(-4.0);
            mount.SlewingFalseAfter = TimeSpan.Zero;
            mount.StampsReadings = stamped;
            mount.StallReadingsAtNextStop = TimeSpan.FromSeconds(4);
            if (refused) {
                mount.AxisStopsFail = 1;
            } else {
                mount.MoveAxisStopIgnored = 1;
            }
            var ws = new WsRecorder();
            var (svc, frames) = NewTurnStopService(mount, ws);
            using var _ = svc;

            await FineRunToAdjustingAsync(svc).ConfigureAwait(false);
            mount.StampsReadings = false; // the exit runs in real time, in which the fake's clock stands still
            await StopQuicklyAsync(svc).ConfigureAwait(false);

            Assert.That(ws.Count(WsEventCatalog.PolarAlignError), Is.Zero, "a stall does not end the run");
            Assert.That(frames.Frames.Select(f => f.Moving), Has.All.False, "a frame was taken while the mount turned. " + mount.Describe());
            var turns = RaTurns(mount);
            Assert.That(turns, Has.Length.EqualTo(2), "the second turn did not start on top of the running motor. " + mount.Describe());
            Assert.That(Math.Abs(turns[0].TrueDeltaHaDeg), refused ? Is.InRange(15.0, 18.0) : Is.InRange(21.0, 26.0),
                refused ? "the second stop went out 2 s later, in the middle of the stall" : "the second stop went out once the readings after the stall showed the mount turning");
        }

        [Test]
        public async Task A_driver_that_never_samples_the_mount_again_after_a_turn_ends_the_run_with_no_frame() {
            var mount = PolledGemAt(-4.0);
            mount.StampsReadings = true;
            mount.StallReadingsAtNextStop = TimeSpan.FromHours(1);
            mount.SlewingFalseAfter = TimeSpan.Zero;
            var ws = new WsRecorder();
            var (svc, frames) = NewTurnStopService(mount, ws);
            using var _ = svc;

            await svc.StartAsync(null, CancellationToken.None).ConfigureAwait(false);
            var error = await WaitForEventAsync(ws, WsEventCatalog.PolarAlignError).ConfigureAwait(false);

            Assert.That(error.GetProperty("reason").GetString(), Is.EqualTo(PolarAlignService.MountDidNotStop), "the exit trusts that sample no more than the turn did");
            Assert.That(frames.Frames, Has.Count.EqualTo(1), "no frame after the turn");
        }

        [Test]
        public async Task A_drivers_clock_that_is_set_back_after_a_turn_does_not_end_the_run() {
            var mount = PolledGemAt(-4.0);
            mount.StampsReadings = true;
            var reads = 0;
            mount.OnFreshRead = _ => {
                if (RaTurns(mount).FirstOrDefault()?.EndedAt is not null && Interlocked.Increment(ref reads) == 4) {
                    mount.DriverClockOffset = TimeSpan.FromHours(-1); // a time sync on the box
                }
            };
            var ws = new WsRecorder();
            var (svc, frames) = NewTurnStopService(mount, ws);
            using var _ = svc;

            await FineRunToAdjustingAsync(svc).ConfigureAwait(false);
            mount.StampsReadings = false; // the exit runs in real time, in which the fake's clock stands still
            await StopQuicklyAsync(svc).ConfigureAwait(false);

            Assert.That(ws.Count(WsEventCatalog.PolarAlignError), Is.Zero);
            var first = RaTurns(mount)[0];
            Assert.That((frames.Frames.First(f => f.Turns == 1).At - first.EndedAt!.Value).TotalSeconds, Is.LessThan(5.0), "the still time starts again on the new clock");
        }

        [Test]
        public async Task The_still_time_is_counted_between_the_mounts_samples_and_not_between_the_answers() {
            // A link that falls further and further behind: each answer holds a newer sample, but newer by a tenth of the
            // time since the last answer only.
            var mount = PolledGemAt(-4.0);
            mount.StampsReadings = true;
            mount.OnFreshRead = _ => {
                if (RaTurns(mount).FirstOrDefault()?.EndedAt is { } ended && RaTurns(mount).Length == 1) {
                    mount.DriverClockOffset = (mount.Now - ended) * -0.9;
                }
            };
            var ws = new WsRecorder();
            var (svc, frames) = NewTurnStopService(mount, ws);
            using var _ = svc;

            await FineRunToAdjustingAsync(svc).ConfigureAwait(false);
            mount.StampsReadings = false; // the exit runs in real time, in which the fake's clock stands still
            await StopQuicklyAsync(svc).ConfigureAwait(false);

            var settled = frames.Frames.First(f => f.Turns == 1).At - RaTurns(mount)[0].EndedAt!.Value;
            Assert.That(settled.TotalSeconds, Is.InRange(14.5, 18.0), "1.5 s between the samples is 15 s between the answers");
        }

        [RetryAfterAStall]
        [Test]
        public async Task A_Stop_is_not_confirmed_on_one_old_sample_served_again_and_again() {
            // In real time: the run's exit confirms its stop on the same rule.
            var mount = GemAt(-4.0, 85.0, lstHours: 20.0);
            mount.StampsReadings = true;
            mount.SlewingFalseAfter = TimeSpan.Zero;
            mount.MoveAxisStopIgnored = int.MaxValue;
            mount.AbortIgnored = int.MaxValue;
            var ws = new WsRecorder();
            using var svc = NewGemService(mount, ws, NewStore(), benchMotors: false);
            svc.StopVerifyStillFor = TimeSpan.FromMilliseconds(50);
            await svc.StartAsync(null, CancellationToken.None).ConfigureAwait(false);
            await mount.FirstMove.Task.WaitAsync(SignalTimeout).ConfigureAwait(false);
            mount.StallReadingsAtNextStop = TimeSpan.FromHours(1);

            await svc.StopAsync(null, CancellationToken.None).ConfigureAwait(false);

            Assert.That(mount.IsMoving, Is.True, "the motor runs on");
            Assert.That(ws.Count(WsEventCatalog.PolarAlignStopped), Is.Zero);
            Assert.That((await WaitForEventAsync(ws, WsEventCatalog.PolarAlignError).ConfigureAwait(false)).GetProperty("reason").GetString(),
                Is.EqualTo(PolarAlignService.MountDidNotStop));
        }

        // ── Slewing that does not go false ───────────────────────────────────────────────────

        [Test]
        public async Task A_mount_at_one_place_that_still_says_Slewing_is_waited_for() {
            var mount = PolledGemAt(-4.0);
            mount.StampsReadings = true;
            mount.OnFreshRead = _ => {
                var first = RaTurns(mount).FirstOrDefault();
                mount.SlewingStuck = first?.EndedAt is { } ended && RaTurns(mount).Length == 1 && mount.Now - ended < TimeSpan.FromSeconds(3);
            };
            var ws = new WsRecorder();
            var (svc, frames) = NewTurnStopService(mount, ws);
            using var _ = svc;

            await FineRunToAdjustingAsync(svc).ConfigureAwait(false);
            mount.StampsReadings = false; // the exit runs in real time, in which the fake's clock stands still
            mount.OnFreshRead = null;
            await StopQuicklyAsync(svc).ConfigureAwait(false);

            var settled = frames.Frames.First(f => f.Turns == 1).At - RaTurns(mount)[0].EndedAt!.Value;
            Assert.That(settled.TotalSeconds, Is.InRange(4.5, 5.5), "1.5 s still after Slewing went false at 3 s");
        }

        [Test]
        public async Task A_mount_that_reports_Slewing_while_it_tracks_counts_as_still_once_its_place_has_not_changed_for_6_s() {
            var mount = PolledGemAt(-4.0);
            mount.SlewingWhileTracking = true;
            var logger = new CapturingLogger();
            var ws = new WsRecorder();
            var (svc, frames) = NewTurnStopService(mount, ws, logger);
            using var _ = svc;

            await FineRunToAdjustingAsync(svc).ConfigureAwait(false);
            await StopQuicklyAsync(svc).ConfigureAwait(false);

            Assert.That(ws.Count(WsEventCatalog.PolarAlignError), Is.Zero);
            Assert.That(frames.Frames.Select(f => f.Moving), Has.All.False);
            var settled = frames.Frames.First(f => f.Turns == 1).At - RaTurns(mount)[0].EndedAt!.Value;
            Assert.That(settled.TotalSeconds, Is.InRange(6.0, 8.6), "longer than the 4 s stalls seen");
            Assert.That(logger.Warnings, Has.Some.Contains("still reports Slewing"), string.Join("\n", logger.Warnings));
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
            Assert.That(Math.Abs(first.TrueDeltaHaDeg), Is.LessThan(11.0), "sent again after one poll, not 2 s later");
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

        // On the fake's clock the wait for the late stop passes at once: the stop never comes back inside it.
        [TestCase(false)]
        [TestCase(true)]
        public async Task A_stop_that_never_comes_back_ends_the_run_before_the_mount_is_moved_again(bool atDone) {
            var mount = PolledGemAt(-4.0);
            var stuck = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
            var ws = new WsRecorder();
            var (svc, frames) = NewTurnStopService(mount, ws);
            using var _ = svc;
            svc.StopCommandTimeout = TimeSpan.FromMilliseconds(100);
            svc.StopVerifyWindow = TimeSpan.FromMilliseconds(500);
            svc.TurnStopWindow = TimeSpan.FromSeconds(6); // the exit waits for the stop too, in real time
            if (atDone) {
                // The second turn's stop hangs: the next move is Done's Find Home.
                frames.OnFrame = n => mount.HangNextStop = n == 2 ? stuck : mount.HangNextStop;
                await FineRunToAdjustingAsync(svc).ConfigureAwait(false);
                mount.CanFindHome = true;
                svc.StopVerifyPoll = TimeSpan.FromMilliseconds(1);
                svc.StopVerifyStillFor = TimeSpan.Zero;
                svc.StopVerifyNotBefore = TimeSpan.Zero;
                await svc.CompleteAsync(null, CancellationToken.None).ConfigureAwait(false);
            } else {
                mount.HangNextStop = stuck;
                await svc.StartAsync(null, CancellationToken.None).ConfigureAwait(false);
            }
            var error = await WaitForEventAsync(ws, WsEventCatalog.PolarAlignError).ConfigureAwait(false);
            var moves = mount.Motions.Count;
            stuck.TrySetResult();

            Assert.That(error.GetProperty("reason").GetString(), Is.EqualTo("slew_failed"));
            if (atDone) {
                // Find Home never went out: that the mount refused it would not be true.
                Assert.That(error.GetProperty("message").GetString(), Does.StartWith(PolarAlignService.MountNotAnsweringMessage));
                Assert.That(error.GetProperty("cause").GetString(), Is.EqualTo("mount_not_answering"), "the app words the end from it");
            }
            Assert.That(moves, Is.EqualTo(atDone ? 2 : 1), "nothing moved after the turn whose stop hung. " + mount.Describe());
        }

        [Test]
        public async Task A_stop_the_mount_never_got_because_its_link_dropped_goes_out_as_soon_as_it_is_back() {
            var mount = PolledGemAt(-4.0);
            mount.DropLinkAtNextStop = TimeSpan.FromSeconds(0.4); // the motor's lease would stop the axis 0.7 s after the turn
            var ws = new WsRecorder();
            var (svc, frames) = NewTurnStopService(mount, ws);
            using var _ = svc;

            await FineRunToAdjustingAsync(svc).ConfigureAwait(false);
            await StopQuicklyAsync(svc).ConfigureAwait(false);

            Assert.That(frames.Frames.Select(f => f.Moving), Has.All.False);
            var first = RaTurns(mount)[0];
            Assert.That(first.End, Is.EqualTo(MotionEnd.Stopped), "the turn's own stop, not the lease's. " + mount.Describe());
            Assert.That(Math.Abs(first.TrueDeltaHaDeg), Is.InRange(11.0, 12.1), "0.4 to 0.7 s late at 3°/s");
        }

        // The motor ran all through the outage, or nobody can say what it did: the mount is not where the turn should have
        // ended, and the next turn from there is not safe. A long outage counts, a new connection, and a stop taken that late.
        [TestCase("long outage")]
        [TestCase("new connection")]
        [TestCase("stop taken late")]
        public async Task A_connection_lost_as_a_turn_ends_ends_the_run(string fault) {
            var mount = PolledGemAt(-4.0);
            var ws = new WsRecorder();
            var (svc, _) = NewTurnStopService(mount, ws);
            using var __ = svc;
            // The exit confirms its stop in real time. At the daemon's timings it would need 4.8 s of a window; at the bench's a
            // machine that stands still for seconds meanwhile takes nothing from it. The turn's own waits are on the mount's clock.
            (svc.StopVerifyPoll, svc.StopVerifyStillFor, svc.StopVerifyNotBefore) = (TimeSpan.FromMilliseconds(1), TimeSpan.Zero, TimeSpan.Zero);
            svc.StopVerifyWindow = TimeSpan.FromSeconds(10);
            switch (fault) {
                case "long outage":
                    mount.DropLinkAtNextStop = TimeSpan.FromSeconds(1.2);
                    svc.StopReachWindow = TimeSpan.FromSeconds(1); // the exit waits for the mount too, in real time, and it stays away
                    break;
                case "new connection":
                    (mount.DropLinkAtNextStop, mount.LinkBackIsANewSession) = (TimeSpan.FromSeconds(0.4), true);
                    break;
                default:
                    mount.RaStopAnswer = n => n == 1 ? Task.Delay(TimeSpan.FromSeconds(9), mount.Clock) : Task.CompletedTask;
                    break;
            }

            await svc.StartAsync(null, CancellationToken.None).ConfigureAwait(false);
            var error = await WaitForEventAsync(ws, WsEventCatalog.PolarAlignError).ConfigureAwait(false);

            Assert.That(RaTurns(mount), Has.Length.EqualTo(1), "no new turn from there. " + mount.Describe());
            if (fault == "long outage") {
                Assert.That(error.GetProperty("reason").GetString(), Is.EqualTo(PolarAlignService.MountDidNotStop));
            } else {
                Assert.That(error.GetProperty("reason").GetString(), Is.EqualTo("slew_failed"));
                Assert.That(error.GetProperty("message").GetString(), Does.Contain("connection was lost"));
                Assert.That(error.GetProperty("cause").GetString(), Is.EqualTo("connection_lost"), "the app words the end from it");
                Assert.That(mount.Stops.Any(s => s.Kind == StopKind.Abort), "the run's exit stops the mount");
            }
        }

        [Test]
        public async Task A_mount_that_pauses_for_less_than_the_still_time_and_turns_on_is_not_taken_for_still() {
            // The stop is lost; the mount pauses from 1.2 s to 2.4 s after it (across the 2 s at which a still mount is
            // confirmed), then turns on.
            var mount = PolledGemAt(-4.0);
            mount.SlewingFalseAfter = TimeSpan.Zero;
            mount.MoveAxisStopIgnored = 1;
            mount.PauseAfterIgnoredStop = (TimeSpan.FromSeconds(1.2), TimeSpan.FromSeconds(2.4));
            var ws = new WsRecorder();
            var (svc, frames) = NewTurnStopService(mount, ws);
            using var _ = svc;

            await FineRunToAdjustingAsync(svc).ConfigureAwait(false);
            await StopQuicklyAsync(svc).ConfigureAwait(false);

            Assert.That(frames.Frames.Select(f => f.Moving), Has.All.False, mount.Describe());
            Assert.That(RaTurns(mount), Has.Length.EqualTo(2), mount.Describe());
        }

        // ── what comes after the run ─────────────────────────────────────────────────────────

        // The turn's stop hangs on its way to the mount. Emergency Stop or the safety park takes the mount: the park it sends
        // next must not meet that stop. Once the wait is over the late stop is named in the log.
        [TestCase(true)]
        [TestCase(false)]
        public async Task A_takeover_answers_once_the_runs_hung_stop_has_landed_or_at_its_bound_with_the_stop_named(bool lands) {
            var mount = PolledGemAt(-4.0);
            var stuck = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
            mount.HangNextStop = stuck;
            var logger = new CapturingLogger();
            var ws = new WsRecorder();
            var (svc, _) = NewTurnStopService(mount, ws, logger);
            using var __ = svc;
            svc.StopCommandTimeout = TimeSpan.FromMilliseconds(100);
            svc.TakeoverStopBound = lands ? TimeSpan.FromSeconds(9) : TimeSpan.FromSeconds(1);
            await svc.StartAsync(null, CancellationToken.None).ConfigureAwait(false);
            await mount.StopHung.Task.WaitAsync(SignalTimeout).ConfigureAwait(false);

            var takeover = svc.StopForTakeoverAsync("safety_park", CancellationToken.None);
            if (lands) {
                await Task.Delay(TimeSpan.FromMilliseconds(700)).ConfigureAwait(false);
                Assert.That(takeover.IsCompleted, Is.False, "the old stop is still on its way: a park sent now could meet it");
                stuck.TrySetResult();
            }
            await takeover.WaitAsync(TimeSpan.FromSeconds(5)).ConfigureAwait(false);

            Assert.That(logger.Warnings.Any(w => w.Contains("MoveAxis primary 0 is still on its way", StringComparison.Ordinal)), Is.EqualTo(!lands),
                string.Join("\n", logger.Warnings));
            stuck.TrySetResult();
        }

        [Test]
        public async Task A_turn_whose_second_stop_hangs_as_a_takeover_fences_the_run_sends_and_reads_nothing_more() {
            var mount = PolledGemAt(-4.0);
            mount.MoveAxisStopIgnored = 1;
            var stuck = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
            var hung = 0;
            mount.OnFreshRead = _ => {
                if (RaStops(mount).Length == 1 && Interlocked.Exchange(ref hung, 1) == 0) {
                    mount.HangNextStop = stuck;
                }
                if (mount.StopHung.Task.IsCompleted) {
                    ((ManualMountClock)mount.Clock).AutoAdvance = false; // the turn waits for its next reading
                }
            };
            var ws = new WsRecorder();
            var (svc, frames) = NewTurnStopService(mount, ws);
            using var _ = svc;
            svc.StopCommandTimeout = TimeSpan.FromSeconds(30); // the stop stays on its way
            svc.RunUnwindGrace = TimeSpan.FromSeconds(2.5);
            svc.TakeoverStopBound = TimeSpan.FromMilliseconds(500);
            await svc.StartAsync(null, CancellationToken.None).ConfigureAwait(false);
            await mount.StopHung.Task.WaitAsync(SignalTimeout).ConfigureAwait(false);

            await svc.StopForTakeoverAsync("safety_park", CancellationToken.None).WaitAsync(TimeSpan.FromSeconds(10)).ConfigureAwait(false);
            var stops = mount.Stops.Count;
            var reads = 0;
            mount.OnFreshRead = _ => Interlocked.Increment(ref reads);
            stuck.TrySetResult();
            var clock = (ManualMountClock)mount.Clock;
            clock.AutoAdvance = true; // a turn that still waits for its next reading would ask for it now
            clock.Advance(TimeSpan.Zero);
            await Task.Delay(TimeSpan.FromMilliseconds(500)).ConfigureAwait(false);

            Assert.That(mount.Stops, Has.Count.EqualTo(stops + 1), "the stuck stop itself, and no other. " + mount.Describe());
            Assert.That(reads, Is.Zero, "the fenced run leaves the mount alone");
            Assert.That(frames.Frames, Has.Count.EqualTo(1));
        }

        [RetryAfterAStall]
        [Test]
        public async Task A_Stop_answers_once_the_runs_hung_stop_has_landed() {
            // In real time. The user's next GoTo comes after the Stop: the old stop must not land on it.
            var mount = GemAt(-4.0, 85.0, lstHours: 20.0);
            var stuck = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
            mount.HangNextStop = stuck;
            var ws = new WsRecorder();
            using var svc = NewGemService(mount, ws);
            svc.StopCommandTimeout = TimeSpan.FromMilliseconds(100);
            svc.StopVerifyWindow = TimeSpan.FromSeconds(8);
            await svc.StartAsync(null, CancellationToken.None).ConfigureAwait(false);
            await mount.StopHung.Task.WaitAsync(SignalTimeout).ConfigureAwait(false);

            var stop = svc.StopAsync(null, CancellationToken.None);
            await Task.Delay(TimeSpan.FromMilliseconds(700)).ConfigureAwait(false);
            var early = stop.IsCompleted;
            stuck.TrySetResult();
            await stop.WaitAsync(TimeSpan.FromSeconds(5)).ConfigureAwait(false);

            Assert.That(early, Is.False, "the old stop was still on its way to the mount");
            Assert.That(ws.Count(WsEventCatalog.PolarAlignStopped), Is.EqualTo(1));
        }

        // The mount stands, but no stop of the RA axis is ever answered: no reason to have its power cut. The log names the stop.
        [RetryAfterAStall]
        [Test]
        public async Task A_mount_that_stands_while_a_stop_gets_no_answer_is_told_as_stopped_at_the_end_of_the_window() {
            var mount = GemAt(-4.0, 85.0, lstHours: 20.0);
            var ws = new WsRecorder();
            using var svc = NewGemService(mount, ws);
            await FineRunToAdjustingAsync(svc).ConfigureAwait(false);
            UseTheDaemonsLimits(svc, faster: 10);
            var never = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
            mount.RaStopAnswer = _ => never.Task;
            var from = mount.Now;

            var watch = Stopwatch.StartNew();
            await svc.StopAsync(null, CancellationToken.None).ConfigureAwait(false);
            var took = watch.Elapsed;
            never.TrySetResult();

            Assert.That(ws.Count(WsEventCatalog.PolarAlignError), Is.Zero);
            Assert.That(ws.Count(WsEventCatalog.PolarAlignStopped), Is.EqualTo(1));
            Assert.That(took, Is.GreaterThan(svc.StopVerifyWindow), "that stop could land on the next move");
            Assert.That(mount.Stops.Count(s => s is { Kind: StopKind.AxisStop, Axis: 1 } && s.At >= from), Is.LessThanOrEqualTo(3),
                "no more stops once the mount was seen still");
        }

        // A driver that refuses every stop: a mount that has stood at one place for 6 s is told as stopped, and not before.
        [RetryAfterAStall]
        [Test]
        public async Task A_mount_that_refuses_every_stop_is_told_as_stopped_only_once_it_stood_for_6_s() {
            var mount = GemAt(-4.0, 85.0, lstHours: 20.0);
            var ws = new WsRecorder();
            using var svc = NewGemService(mount, ws);
            await FineRunToAdjustingAsync(svc).ConfigureAwait(false);
            UseTheDaemonsLimits(svc, faster: 10);
            mount.RefusesAxisStops = true;
            mount.RefuseAbort = _ => true;

            var watch = Stopwatch.StartNew();
            await svc.StopAsync(null, CancellationToken.None).ConfigureAwait(false);
            var took = watch.Elapsed;

            Assert.That(ws.Count(WsEventCatalog.PolarAlignError), Is.Zero);
            Assert.That(ws.Count(WsEventCatalog.PolarAlignStopped), Is.EqualTo(1));
            Assert.That(took, Is.GreaterThan(svc.TurnSamePlaceFor));
        }

        // ── a motor start with no answer ─────────────────────────────────────────────────────

        // The mount takes the start and its answer never comes: the motor runs, and the telescope service holds no lease for
        // it yet. The daemon's limit is past the 4 s stalls seen and past the telescope client's own.
        [RetryAfterAStall]
        [Test]
        public async Task A_motor_start_with_no_answer_is_stopped_and_ends_the_run_and_no_new_turn_starts_while_it_is_on_its_way() {
            var mount = GemAt(-4.0, 85.0, lstHours: 20.0);
            var unanswered = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
            mount.HangNextStartsAnswer = unanswered;
            var ws = new WsRecorder();
            using var svc = NewDaemonRateGemService(mount, ws);
            Assert.That(svc.MotorCommandTimeout, Is.InRange(TimeSpan.FromSeconds(AlpacaTelescopeDevice.MotionTimeoutSeconds + 1), TimeSpan.FromSeconds(10)));
            svc.MotorCommandTimeout = TimeSpan.FromMilliseconds(200);
            svc.TurnStopWindow = TimeSpan.FromMilliseconds(500);

            await svc.StartAsync(null, CancellationToken.None).ConfigureAwait(false);
            await mount.StartHung.Task.WaitAsync(SignalTimeout).ConfigureAwait(false);
            var error = await WaitForEventAsync(ws, WsEventCatalog.PolarAlignError).ConfigureAwait(false);

            Assert.That(mount.IsMoving, Is.False, mount.Describe());
            Assert.That(error.GetProperty("reason").GetString(), Is.EqualTo("slew_failed"));
            Assert.That(error.GetProperty("message").GetString(), Is.EqualTo(PolarAlignService.MotorNoAnswerMessage));
            Assert.That(error.GetProperty("cause").GetString(), Is.EqualTo("motor_no_answer"), "the app words the end from it");
            Assert.That(Math.Abs(RaTurns(mount).Single().TrueDeltaHaDeg), Is.LessThan(5.0), "stopped soon after the limit");

            var mark = ws.Events.Count;
            await svc.StartAsync(null, CancellationToken.None).ConfigureAwait(false);
            await ws.WhenAsync(events => events.Skip(mark).Any(e => e.Type == WsEventCatalog.PolarAlignError)).WaitAsync(SignalTimeout).ConfigureAwait(false);
            Assert.That(RaTurns(mount), Has.Length.EqualTo(1), "the old command could still reach the mount. " + mount.Describe());
            unanswered.TrySetResult();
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

        [RetryAfterAStall]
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

        /// <summary>Every limit of the daemon ten times as fast, for a run in real time on a link where every answer of the mount
        /// takes <paramref name="seconds"/>, with a driver that answers from the mount (<paramref name="polls"/> 0) or from the
        /// state it polled up to <paramref name="polls"/> seconds ago, with its time stamp (seconds of the daemon's).</summary>
        private static void UseASlowLink(FakeGemMount mount, PolarAlignService svc, double seconds, double polls) {
            UseTheDaemonsLimits(svc, faster: 10);
            mount.SlowReads = TimeSpan.FromSeconds(seconds / 10);
            mount.SlowStopAnswers = TimeSpan.FromSeconds(seconds / 10);
            mount.StampsReadings = polls > 0;
            mount.DriverCache = TimeSpan.FromSeconds(polls / 10);
        }

        /// <summary>Of the fresh readings for which <paramref name="counts"/> holds, the one numbered <paramref name="first"/>
        /// (from 1) and the next ones, <paramref name="failures"/> in all, fail. Returns how many were asked for.</summary>
        private static Func<int> FailReadings(FakeGemMount mount, int first, int failures, Func<bool> counts) {
            var reads = 0;
            mount.OnFreshRead = _ => {
                if (counts()) {
                    mount.FreshReadsFail = Interlocked.Increment(ref reads) is var n && n >= first && n < first + failures ? 1 : 0;
                }
            };
            return () => Volatile.Read(ref reads);
        }

        // In real time. Every stop and every reading is answered late (seconds of the daemon's timings, here ten times as fast),
        // and one or two readings after the turn fail: the mount stands, so the run goes on.
        [RetryAfterAStall]
        [TestCase(3.5, 0, 1, 1)]
        [TestCase(3.5, 0, 2, 1)]
        [TestCase(3.5, 0, 2, 2)]
        [TestCase(5.0, 0, 1, 1)]
        [TestCase(5.0, 0, 2, 1)]
        [TestCase(5.0, 0, 3, 1)]
        [TestCase(3.5, 1, 2, 1)]
        [TestCase(3.5, 4, 2, 1)]
        [TestCase(5.0, 1, 2, 1)]
        [TestCase(5.0, 4, 2, 1)]
        public async Task A_run_where_every_answer_is_seconds_late_and_a_reading_fails_still_measures(double seconds, double polls, int first, int failures) {
            var mount = GemAt(-4.0, 85.0, lstHours: 20.0);
            var ws = new WsRecorder();
            using var svc = NewGemService(mount, ws);
            UseASlowLink(mount, svc, seconds, polls);
            var reads = FailReadings(mount, first, failures, () => !mount.IsMoving && RaTurns(mount).Length == 1);

            await FineRunToAdjustingAsync(svc).ConfigureAwait(false);

            Assert.That(ws.Count(WsEventCatalog.PolarAlignError), Is.Zero);
            Assert.That(reads(), Is.GreaterThanOrEqualTo(2), "readings were asked for after the turn");
            Assert.That(RaTurns(mount), Has.Length.EqualTo(2));
            mount.SlowReads = TimeSpan.Zero;
            mount.SlowStopAnswers = TimeSpan.Zero;
            await svc.StopAsync(null, CancellationToken.None).ConfigureAwait(false);
        }

        // The same link as the user presses Stop, in a turn or while adjusting: the mount did stop, so nobody is told to cut its
        // power.
        [RetryAfterAStall]
        [TestCase(true, 2.0, 0, 1, 1)]
        [TestCase(true, 2.5, 0, 1, 2)]
        [TestCase(true, 3.5, 0, 1, 1)]
        [TestCase(true, 3.5, 0, 2, 1)]
        [TestCase(true, 3.5, 0, 2, 2)]
        [TestCase(true, 5.0, 0, 1, 1)]
        [TestCase(true, 2.0, 1, 1, 1)]
        [TestCase(true, 3.5, 4, 1, 1)]
        [TestCase(true, 5.0, 1, 1, 1)]
        [TestCase(false, 2.0, 0, 1, 1)]
        [TestCase(false, 3.5, 0, 1, 1)]
        [TestCase(false, 5.0, 0, 1, 1)]
        [TestCase(false, 2.0, 1, 1, 1)]
        [TestCase(false, 2.0, 4, 1, 1)]
        [TestCase(false, 3.5, 1, 1, 1)]
        [TestCase(false, 3.5, 4, 1, 1)]
        [TestCase(false, 5.0, 1, 1, 1)]
        [TestCase(false, 5.0, 4, 1, 1)]
        public async Task A_Stop_where_every_answer_is_seconds_late_and_a_reading_fails_is_confirmed(bool inATurn, double seconds, double polls, int first, int failures) {
            var mount = GemAt(-4.0, 85.0, lstHours: 20.0);
            var ws = new WsRecorder();
            using var svc = NewGemService(mount, ws, inATurn ? NewStore() : null, benchMotors: !inATurn);
            if (inATurn) {
                await svc.StartAsync(null, CancellationToken.None).ConfigureAwait(false);
                await mount.FirstMove.Task.WaitAsync(SignalTimeout).ConfigureAwait(false);
            } else {
                await FineRunToAdjustingAsync(svc).ConfigureAwait(false);
            }
            UseASlowLink(mount, svc, seconds, polls);
            FailReadings(mount, first, failures, () => true);

            await svc.StopAsync(null, CancellationToken.None).ConfigureAwait(false);

            Assert.That(ws.Count(WsEventCatalog.PolarAlignError), Is.Zero, "the stop was confirmed");
            Assert.That(ws.Count(WsEventCatalog.PolarAlignStopped), Is.EqualTo(1));
            Assert.That(mount.IsMoving, Is.False);
        }

        // AlpacaBridge before 7.0 reads the mount several times for one state: with 1 s for each reply of the mount that takes 8 to
        // 10 s, while a stop takes far less. Each reading still counts, after both turns and at the Stop.
        [RetryAfterAStall]
        [Test]
        public async Task Readings_that_take_9_s_confirm_both_turns_and_the_Stop() {
            var mount = GemAt(-4.0, 85.0, lstHours: 20.0);
            var ws = new WsRecorder();
            using var svc = NewGemService(mount, ws);
            UseASlowLink(mount, svc, seconds: 2.5, polls: 0);
            mount.SlowReads = TimeSpan.FromSeconds(0.9);
            mount.StampsReadings = true;

            await FineRunToAdjustingAsync(svc).ConfigureAwait(false);
            await svc.StopAsync(null, CancellationToken.None).ConfigureAwait(false);

            Assert.That(ws.Count(WsEventCatalog.PolarAlignError), Is.Zero);
            Assert.That(ws.Count(WsEventCatalog.PolarAlignStopped), Is.EqualTo(1));
            Assert.That(RaTurns(mount), Has.Length.EqualTo(2));
        }

        // The check of the run's exit takes longer than the grace Stop gives the run to unwind. Stop waits for it, and starts none
        // of its own: the stops of one would hold the other up, and nobody could tell which of two answers is right.
        [RetryAfterAStall]
        [TestCase(true)]
        [TestCase(false)]
        public async Task Stop_waits_for_the_check_of_the_runs_exit_and_starts_no_second_one(bool stops) {
            var mount = GemAt(-4.0, 85.0, lstHours: 20.0);
            var ws = new WsRecorder();
            using var svc = NewGemService(mount, ws);
            await FineRunToAdjustingAsync(svc).ConfigureAwait(false);
            UseASlowLink(mount, svc, 3.5, 0);
            svc.RunUnwindGrace = TimeSpan.FromMilliseconds(200);
            if (!stops) {
                mount.FreshReadsFail = int.MaxValue; // nobody can see whether the mount stands
            }
            var from = mount.Now;
            var trackingWrites = mount.TrackingWriteCount;

            var watch = Stopwatch.StartNew();
            await svc.StopAsync(null, CancellationToken.None).ConfigureAwait(false);
            var took = watch.Elapsed;
            await Task.Delay(300).ConfigureAwait(false);

            Assert.That(mount.Stops.Count(s => s is { Kind: StopKind.AxisStop, Axis: 1 } && s.At >= from), stops ? Is.EqualTo(2) : Is.InRange(3, 4),
                "Stop's own round, and the exit's: one, or while nobody sees the mount the two or three that fit in one window");
            Assert.That(mount.TrackingWriteCount - trackingWrites, Is.EqualTo(1), "the exit's own: the run was not given up on");
            Assert.That(took, Is.GreaterThan(svc.RunUnwindGrace * 2));
            Assert.That(took, Is.LessThan(svc.EndWorstCase));
            var errors = ws.Events.Where(e => e.Type == WsEventCatalog.PolarAlignError).Select(e => e.Payload.GetProperty("reason").GetString());
            Assert.That(errors, stops ? Is.Empty : Is.EqualTo(new[] { PolarAlignService.MountDidNotStop }), "the exit's answer, told once");
            Assert.That(ws.Count(WsEventCatalog.PolarAlignStopped), Is.EqualTo(stops ? 1 : 0));
        }

        // The check at Done is a step of the run: it makes way for a Stop, whose check ends the run, well inside the grace.
        [RetryAfterAStall]
        [Test]
        public async Task A_Stop_while_Done_checks_its_stop_ends_that_check_and_is_confirmed_by_the_next() {
            var mount = GemAt(-4.0, 85.0, lstHours: 20.0);
            var ws = new WsRecorder();
            using var svc = NewGemService(mount, ws);
            await FineRunToAdjustingAsync(svc).ConfigureAwait(false);
            svc.StopVerifyWindow = TimeSpan.FromSeconds(60);
            svc.RunUnwindGrace = TimeSpan.FromSeconds(60);
            mount.FreshReadsFail = int.MaxValue;
            var from = mount.Now;
            int Rounds() => mount.Stops.Count(s => s is { Kind: StopKind.AxisStop, Axis: 1 } && s.At >= from);
            async Task RoundsReachAsync(int rounds, string because) {
                var watch = Stopwatch.StartNew();
                while (Rounds() < rounds) {
                    Assert.That(watch.Elapsed, Is.LessThan(SignalTimeout), because);
                    await Task.Delay(10).ConfigureAwait(false);
                }
            }
            await svc.CompleteAsync(null, CancellationToken.None).ConfigureAwait(false);
            await RoundsReachAsync(1, "Done stops the mount");

            var stop = svc.StopAsync(null, CancellationToken.None);
            await RoundsReachAsync(3, "Stop's own round, then the one of the check that ends the run");
            mount.FreshReadsFail = 0;
            await stop.WaitAsync(SignalTimeout).ConfigureAwait(false);

            Assert.That(Rounds(), Is.EqualTo(3));
            Assert.That(ws.Count(WsEventCatalog.PolarAlignError), Is.Zero);
            Assert.That(ws.Count(WsEventCatalog.PolarAlignStopped), Is.EqualTo(1));
        }

        // A mount that runs on while its driver says it does not slew: told well before the window ends, after three rounds.
        [RetryAfterAStall]
        [TestCase(0)]
        [TestCase(1)]
        [TestCase(4)]
        public async Task A_mount_that_turns_on_after_a_Stop_is_reported_whatever_its_driver_says(double polls) {
            var mount = GemAt(-4.0, 85.0, lstHours: 20.0);
            var ws = new WsRecorder();
            using var svc = NewGemService(mount, ws, NewStore(), benchMotors: false);
            await svc.StartAsync(null, CancellationToken.None).ConfigureAwait(false);
            await mount.FirstMove.Task.WaitAsync(SignalTimeout).ConfigureAwait(false);
            UseASlowLink(mount, svc, 0.1, polls);
            mount.SlewingFalseAfter = TimeSpan.Zero;
            mount.AbortIgnored = int.MaxValue;
            mount.MoveAxisStopIgnored = int.MaxValue;
            if (polls <= 1) {
                svc.StopVerifyWindow *= 10; // 20 s of real time, so that a busy test machine does not count for the window
            }

            var watch = Stopwatch.StartNew();
            await svc.StopAsync(null, CancellationToken.None).ConfigureAwait(false);
            var took = watch.Elapsed;

            Assert.That(ws.Events.Where(e => e.Type == WsEventCatalog.PolarAlignError).Select(e => e.Payload.GetProperty("reason").GetString()),
                Is.EqualTo(new[] { PolarAlignService.MountDidNotStop }));
            Assert.That(ws.Count(WsEventCatalog.PolarAlignStopped), Is.Zero);
            if (polls <= 1) {
                Assert.That(took, Is.LessThan(svc.StopVerifyWindow), "three rounds and two readings tell");
            }
        }

        // Something else moved the mount while the user adjusted, its driver says not slewing, and it heeds only an AbortSlew. The
        // first round sends none, as the run started no motion; the next one does.
        [RetryAfterAStall]
        [Test]
        public async Task A_stop_that_is_sent_again_is_an_AbortSlew_too_whatever_the_driver_says_of_Slewing() {
            var mount = GemAt(-4.0, 85.0, lstHours: 20.0);
            var ws = new WsRecorder();
            using var svc = NewGemService(mount, ws);
            await FineRunToAdjustingAsync(svc).ConfigureAwait(false);
            UseASlowLink(mount, svc, 0, 0);
            mount.SlewingFalseAfter = TimeSpan.Zero;
            mount.MoveAxisStopIgnored = int.MaxValue;
            mount.MoveAxis(OpenAstroAra.Core.Enums.TelescopeAxes.Primary, 3.0);

            await svc.StopAsync(null, CancellationToken.None).ConfigureAwait(false);

            Assert.That(mount.IsMoving, Is.False, mount.Describe());
            Assert.That(ws.Count(WsEventCatalog.PolarAlignError), Is.Zero);
        }

        // The first stop is answered 7 s late, and the readings fail for 20 s more: 27 s after the turn, 20 s after the stop.
        [Test]
        public async Task The_time_the_first_stop_took_does_not_count_in_the_wait_for_a_still_mount() {
            var mount = PolledGemAt(-4.0);
            var clock = (ManualMountClock)mount.Clock;
            mount.RaStopAnswer = number => {
                if (number == 1) {
                    clock.Advance(TimeSpan.FromSeconds(7));
                }
                return Task.CompletedTask;
            };
            mount.OnFreshRead = _ => {
                var first = RaTurns(mount).FirstOrDefault(t => t.EndedAt is not null);
                mount.FreshReadsFail = first is not null && mount.Now - first.EndedAt!.Value < TimeSpan.FromSeconds(27) ? 1 : 0;
            };
            var ws = new WsRecorder();
            var (svc, _) = NewTurnStopService(mount, ws);
            using var __ = svc;

            await FineRunToAdjustingAsync(svc).ConfigureAwait(false);
            mount.OnFreshRead = null;
            mount.FreshReadsFail = 0;
            await StopQuicklyAsync(svc).ConfigureAwait(false);

            Assert.That(ws.Count(WsEventCatalog.PolarAlignError), Is.Zero);
        }

        [Test]
        public async Task A_reading_is_asked_for_while_a_turns_second_stop_is_on_its_way() {
            var mount = PolledGemAt(-4.0);
            var answers = new TaskCompletionSource(); // both answers are in before the reading is: continuations run at once
            var secondStop = 0L;
            var waited = TimeSpan.MaxValue;
            mount.RaStopAnswer = number => {
                if (number == 2) {
                    Interlocked.Exchange(ref secondStop, Stopwatch.GetTimestamp());
                }
                return number <= 2 ? answers.Task : Task.CompletedTask;
            };
            mount.OnFreshRead = _ => {
                if (Interlocked.Read(ref secondStop) is var sent and not 0 && !answers.Task.IsCompleted) {
                    waited = Stopwatch.GetElapsedTime(sent);
                    answers.TrySetResult();
                }
            };
            var ws = new WsRecorder();
            var (svc, _) = NewTurnStopService(mount, ws);
            using var __ = svc;
            svc.StopCommandTimeout = TimeSpan.FromSeconds(2); // real time: what each of the two stops takes

            await FineRunToAdjustingAsync(svc).ConfigureAwait(false);
            mount.OnFreshRead = null;
            await StopQuicklyAsync(svc).ConfigureAwait(false);

            Assert.That(waited, Is.LessThan(TimeSpan.FromSeconds(1.5)), "the reading waited for the stop's time limit");
        }

        // ── a stop that was taken is not sent again for nothing ──────────────────────────────

        // One failed reading says nothing. Two in a row leave only the driver's word that the mount stopped.
        [TestCase(1)]
        [TestCase(8)]
        public async Task A_stop_the_mount_took_is_sent_again_while_no_reading_comes_in_but_not_for_one_that_failed(int failures) {
            var mount = PolledGemAt(-4.0);
            FailReadings(mount, first: 1, failures, () => !mount.IsMoving && RaTurns(mount).Length == 1);
            var ws = new WsRecorder();
            var (svc, _) = NewTurnStopService(mount, ws);
            using var __ = svc;

            await FineRunToAdjustingAsync(svc).ConfigureAwait(false);
            var turns = RaTurns(mount);
            var stops = RaStops(mount).Count(s => s.At < turns[1].StartedAt);
            mount.OnFreshRead = null;
            await StopQuicklyAsync(svc).ConfigureAwait(false);

            Assert.That(stops, Is.EqualTo(failures == 1 ? 1 : 2), "8 readings 250 ms apart: until the next round is due. " + mount.Describe());
        }

        /// <summary>What the check of a stop is left with after the user pressed Stop.</summary>
        public enum Readings { Good, AllFail, OldSample }

        // In real time, ten times as fast. The driver takes the first stops and says so, but the mount does not carry them out.
        // Where no new reading says that it moves on, the next stop has to go out all the same: it is the one that stops the mount.
        [RetryAfterAStall]
        [Test]
        public async Task A_mount_that_obeys_only_a_later_stop_is_stopped_whatever_the_readings_say(
                [Values] Readings readings, [Values(0.0, 2.0)] double seconds) {
            var mount = GemAt(-4.0, 85.0, lstHours: 20.0);
            var ws = new WsRecorder();
            using var svc = await InFirstGemTurnAsync(mount, ws).ConfigureAwait(false);
            UseASlowLink(mount, svc, seconds, polls: readings == Readings.OldSample ? 1 : 0);
            mount.MoveAxisStopIgnored = int.MaxValue;
            mount.AbortIgnored = 2;
            svc.StopVerifyWindow *= 10; // 20 s of real time, so that a busy test machine does not count for the window
            if (readings == Readings.AllFail) {
                mount.FreshReadsFail = int.MaxValue;
            } else if (readings == Readings.OldSample) {
                mount.StallReadingsAtNextStop = TimeSpan.FromHours(1);
            }
            var pressed = mount.Now;

            await svc.StopAsync(null, CancellationToken.None).ConfigureAwait(false);

            Assert.That(mount.IsMoving, Is.False, mount.Describe());
            var took = (RaTurns(mount).Single().EndedAt!.Value - pressed).TotalSeconds * 10;
            Assert.That(took, Is.LessThan(100.0), "seconds of the daemon's from Stop until the mount stands; about 4 to 10 on an idle machine");
        }

        // The cache of the daemon is from before the last turn and the last write: on a slow link one refresh takes that long.
        [RetryAfterAStall]
        [TestCase(true)]
        [TestCase(false)]
        public async Task A_run_goes_on_when_the_daemons_cache_lags_behind_the_mount(bool trackingAtStart) {
            var mount = GemAt(-4.0, 85.0, lstHours: 20.0, tracking: trackingAtStart);
            mount.DaemonCacheLags = true;
            var ws = new WsRecorder();
            using var svc = NewGemService(mount, ws);

            await FineRunToAdjustingAsync(svc).ConfigureAwait(false);
            await ws.WhenCountAsync(WsEventCatalog.PolarAlignProgress, 3).WaitAsync(SignalTimeout).ConfigureAwait(false);

            Assert.That(ws.Count(WsEventCatalog.PolarAlignError), Is.Zero, "the live frames too");
            await svc.StopAsync(null, CancellationToken.None).ConfigureAwait(false);
        }

        // The first stop was taken and answered late; the second, sent meanwhile, never got an answer: the link gave up on it,
        // and the mount's side may still carry it out. A newer stop has to be answered before the mount is moved again.
        [TestCase(true)]
        [TestCase(false)]
        public async Task A_stop_the_link_gave_up_on_is_followed_by_one_that_is_answered_before_the_next_turn(bool answers) {
            var mount = PolledGemAt(-4.0);
            var late = new TaskCompletionSource(); // its answer is in before the second stop's fault: continuations run at once
            mount.RaStopAnswer = number => {
                if (number == 1) {
                    return late.Task;
                }
                if (number == 2) {
                    late.TrySetResult();
                    return Task.FromException(new TimeoutException("no answer"));
                }
                return answers || number > 200 ? Task.CompletedTask : Task.FromException(new TimeoutException("no answer"));
            };
            var ws = new WsRecorder();
            var (svc, frames) = NewTurnStopService(mount, ws);
            using var _ = svc;
            svc.StopCommandTimeout = TimeSpan.FromMilliseconds(100);

            await svc.StartAsync(null, CancellationToken.None).ConfigureAwait(false);
            var state = (await PollStateAsync(svc, "adjusting", "failed").ConfigureAwait(false)).State;
            mount.RaStopAnswer = null;

            Assert.That(state, Is.EqualTo(answers ? "adjusting" : "failed"));
            Assert.That(RaTurns(mount), Has.Length.EqualTo(answers ? 2 : 1), mount.Describe());
            if (answers) {
                var second = RaTurns(mount)[1];
                var before = RaStops(mount).Where(s => s.At <= second.StartedAt).ToArray();
                Assert.That(before, Has.Length.EqualTo(3), "a third stop, answered, before the second turn");
                Assert.That(before[2].At, Is.GreaterThanOrEqualTo(frames.Frames.First(f => f.Turns == 1).At), "once the next move is due");
            } else {
                var error = await WaitForEventAsync(ws, WsEventCatalog.PolarAlignError).ConfigureAwait(false);
                Assert.That(error.GetProperty("message").GetString(), Does.StartWith(PolarAlignService.MountNotAnsweringMessage));
                Assert.That(error.GetProperty("cause").GetString(), Is.EqualTo("mount_not_answering"), "the app words the end from it");
            }
            await StopQuicklyAsync(svc).ConfigureAwait(false);
        }

        [RetryAfterAStall]
        [Test]
        public async Task A_turns_stop_is_sent_again_while_a_reading_hangs() {
            // The mount refuses the stop and the first reading after it hangs: the next stop does not wait for that reading.
            var mount = GemAt(-4.0, 85.0, lstHours: 20.0);
            mount.AxisStopsFail = 1;
            var hang = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
            mount.HangReads = hang;
            var ws = new WsRecorder();
            using var svc = NewGemService(mount, ws);
            svc.StopResendAfter = TimeSpan.FromMilliseconds(100);

            await svc.StartAsync(null, CancellationToken.None).ConfigureAwait(false);
            await mount.ReadHung.Task.WaitAsync(SignalTimeout).ConfigureAwait(false);
            var deadline = DateTime.UtcNow + TimeSpan.FromSeconds(4); // the reading's own limit is 12 s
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
            svc.StopVerifyWindow = TimeSpan.FromSeconds(15); // the exit confirms its stop in real time, however busy the machine

            await svc.StartAsync(null, CancellationToken.None).ConfigureAwait(false);
            var error = await WaitForEventAsync(ws, WsEventCatalog.PolarAlignError).ConfigureAwait(false);

            Assert.That(error.GetProperty("reason").GetString(), Is.EqualTo("slew_failed"));
            Assert.That(error.GetProperty("message").GetString(), Does.Contain("kept turning").And.Not.Contain("Cut the mount's power"));
            Assert.That(error.GetProperty("cause").GetString(), Is.EqualTo("kept_turning"), "the app words the end from it");
            Assert.That(error.TryGetProperty("stop_unconfirmed", out JsonElement _), Is.False, "the exit confirmed its stop");
            Assert.That(frames.Frames, Has.Count.EqualTo(1), "no frame after the turn");
            var turn = RaTurns(mount).Single();
            Assert.That(turn.End, Is.EqualTo(MotionEnd.Aborted), mount.Describe());
            var abort = mount.Stops.First(s => s.Kind == StopKind.Abort);
            Assert.That(RaStops(mount).Count(s => s.Index < abort.Index), Is.EqualTo(PolarAlignService.StopSends), "then the exit's AbortSlew");
            Assert.That(Math.Abs(turn.TrueDeltaHaDeg), Is.LessThan(10.0 + (3.0 * 7.0)), "given up within 7 s");
            mount.AssertEndedStopped(tracking: false);
        }

        // A driver that reads its mount once a second (AlpacaBridge's iOptron) may show only one new position in the 2 s between
        // two stops. A fourth stop would start the count again, and so on until the window ends, with the motor running.
        [TestCase(0.9)]
        [TestCase(1.0)]
        [TestCase(1.2)]
        [TestCase(1.5)]
        public async Task A_mount_that_turns_on_is_given_up_after_three_stops_also_when_its_driver_reads_it_slowly(double polls) {
            var mount = PolledGemAt(-4.0);
            mount.DriverCache = TimeSpan.FromSeconds(polls);
            mount.StampsReadings = true;
            mount.SlewingFalseAfter = TimeSpan.Zero;
            mount.MoveAxisStopIgnored = int.MaxValue;
            var ws = new WsRecorder();
            var (svc, _) = NewTurnStopService(mount, ws);
            using var __ = svc;
            svc.StopVerifyStillFor = TimeSpan.FromSeconds(1.5);

            await svc.StartAsync(null, CancellationToken.None).ConfigureAwait(false);
            await WaitForEventAsync(ws, WsEventCatalog.PolarAlignError).ConfigureAwait(false);

            // The exit's own check proves nothing here: it runs in real time, in which this mount's clock and its stamps stand.
            var turn = RaTurns(mount).Single();
            var abort = mount.Stops.First(s => s.Kind == StopKind.Abort);
            Assert.That(RaStops(mount).Count(s => s.Index < abort.Index), Is.EqualTo(PolarAlignService.StopSends), mount.Describe());
            Assert.That(Math.Abs(turn.TrueDeltaHaDeg), Is.LessThan(10.0 + (3.0 * 9.0)), "given up within 9 s");
        }

        // ── every way that turns the mount ───────────────────────────────────────────────────

        /// <summary>A run from here on a mount that ignores stops as <paramref name="ignored"/> says, through
        /// <paramref name="way"/>: only its measurement, then the check of Done (a fourth point: three turns back), or Measure
        /// again (two turns back, two out); or a repeat test of three measurements (the last two turns bring the mount back).
        /// Until the run is over, or adjusts after its last turn.</summary>
        private static async Task<(FakeGemMount Mount, FrameWatchSolver Frames, WsRecorder Ws)> TurnFromHereAsync(string way, Func<int, int> ignored) {
            var mount = GemHere(-2.0, 30.0, ClockFromNow());
            mount.StopsIgnoredInTurn = ignored;
            var ws = new WsRecorder();
            var (svc, frames) = NewTurnStopService(mount, ws);
            using var _ = svc;
            svc.StopVerifyStillFor = TimeSpan.FromSeconds(1.5);
            svc.StopVerifyWindow = TimeSpan.FromSeconds(15); // the exit of a run that failed confirms its stop in real time, however busy the machine
            if (way == "repeat test") {
                await svc.StartPrecisionFromAsync(3, PolarAlignStartModes.Here, null, CancellationToken.None).ConfigureAwait(false);
                await PollStateAsync(svc, 0, "checked", "failed").ConfigureAwait(false);
                return (mount, frames, ws);
            }
            await svc.StartFromAsync(PolarAlignStartModes.Here, null, CancellationToken.None).ConfigureAwait(false);
            if ((await PollStateAsync(svc, 0, "adjusting", "failed").ConfigureAwait(false)).State == "failed") {
                return (mount, frames, ws);
            }
            if (way == "measure again") {
                await svc.MeasureAgainAsync(null, CancellationToken.None).ConfigureAwait(false);
                await ws.WhenAsync(events => events.Count(e => e.Type == WsEventCatalog.PolarAlignProgress && e.Payload.GetProperty("iteration").GetInt32() == 0) == 2
                    || events.Any(e => e.Type == WsEventCatalog.PolarAlignError)).WaitAsync(SignalTimeout).ConfigureAwait(false);
            }
            if (way == "check") {
                (svc.StopVerifyPoll, svc.StopVerifyStillFor, svc.StopVerifyNotBefore) = (TimeSpan.FromMilliseconds(1), TimeSpan.Zero, TimeSpan.Zero);
                var mark = Mark(svc);
                await svc.CompleteAsync(null, CancellationToken.None).ConfigureAwait(false);
                await PollStateAsync(svc, mark, "checked", "failed").ConfigureAwait(false);
            } else if (ws.Count(WsEventCatalog.PolarAlignError) == 0) {
                await StopQuicklyAsync(svc).ConfigureAwait(false);
            }
            return (mount, frames, ws);
        }

        [TestCase("start from here", 2)]
        [TestCase("check", 5)]
        [TestCase("measure again", 6)]
        [TestCase("repeat test", 8)]
        public async Task The_stop_of_each_turn_is_sent_again_when_it_is_lost_in_every_way_that_turns_the_mount(string way, int turns) {
            var (mount, frames, ws) = await TurnFromHereAsync(way, _ => 1).ConfigureAwait(false);

            Assert.That(ws.Count(WsEventCatalog.PolarAlignError), Is.Zero, ErrorReason(ws) + " " + mount.Describe());
            var ran = RaTurns(mount);
            Assert.That(ran, Has.Length.EqualTo(turns), mount.Describe());
            Assert.That(ran.Select(t => t.End), Has.All.EqualTo(MotionEnd.Stopped), "each by its second stop, not by the next turn. " + mount.Describe());
            Assert.That(ran.Select(t => t.SentWhileSlewing), Has.All.False, "each turn starts on a mount that stands");
            Assert.That(RaStops(mount).Count(s => !s.Honoured), Is.EqualTo(turns), "the first stop of every turn was lost");
            Assert.That(frames.Frames.Select(f => f.Moving), Has.All.False, "no photo while it turned");
        }

        // The mount takes no MoveAxis 0 in the turn named: the run ends there, with no turn after it.
        [TestCase("start from here", 1)]
        [TestCase("start from here", 2)]
        [TestCase("check", 3)]
        [TestCase("measure again", 3)]
        [TestCase("measure again", 4)]
        [TestCase("repeat test", 7)]
        [TestCase("repeat test", 8)]
        public async Task A_turn_that_does_not_stop_ends_the_run_in_every_way_that_turns_the_mount(string way, int turn) {
            var (mount, frames, ws) = await TurnFromHereAsync(way, n => n == turn ? int.MaxValue : 0).ConfigureAwait(false);

            Assert.That(ErrorReason(ws), Is.EqualTo("slew_failed"), mount.Describe());
            Assert.That(RaTurns(mount), Has.Length.EqualTo(turn), "no turn after it. " + mount.Describe());
            Assert.That(RaTurns(mount)[^1].End, Is.EqualTo(MotionEnd.Aborted), "the run's exit stopped it");
            Assert.That(frames.Frames.Select(f => f.Moving), Has.All.False, "no photo while it turned");
            Assert.That(mount.IsMoving, Is.False);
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
            Assert.That(error.TryGetProperty("cause", out JsonElement _), Is.False, "the reason says it all");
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
            Assert.That(RaStops(mount).Count(s => s.At < turn.EndedAt + svc.TurnStopWindow), Is.GreaterThanOrEqualTo(PolarAlignService.StopSends),
                "nobody can see whether the mount carried it out. " + mount.Describe());
            Assert.That(mount.Now - turn.EndedAt!.Value, Is.InRange(svc.TurnStopWindow, svc.TurnStopWindow + TimeSpan.FromSeconds(1)));
        }

        // The readings come back with the exit's AbortSlew: the exit confirms its stop, and the run ends for what the turn saw.
        [Test]
        public async Task A_mount_seen_again_only_by_the_runs_exit_ends_the_run_as_not_seen_still() {
            var mount = PolledGemAt(-4.0);
            mount.FreshReadsFail = int.MaxValue;
            mount.RefuseAbort = _ => {
                mount.FreshReadsFail = 0;
                return false;
            };
            var ws = new WsRecorder();
            var (svc, frames) = NewTurnStopService(mount, ws);
            using var _ = svc;
            svc.StopVerifyStillFor = TimeSpan.FromSeconds(1.5);
            svc.StopVerifyWindow = TimeSpan.FromSeconds(15); // the exit confirms its stop in real time, however busy the machine

            await svc.StartAsync(null, CancellationToken.None).ConfigureAwait(false);
            var error = await WaitForEventAsync(ws, WsEventCatalog.PolarAlignError).ConfigureAwait(false);

            Assert.That(error.GetProperty("reason").GetString(), Is.EqualTo("slew_failed"));
            Assert.That(error.GetProperty("cause").GetString(), Is.EqualTo("not_seen_still"), "the app words the end from it");
            Assert.That(error.GetProperty("message").GetString(), Is.EqualTo(PolarAlignService.TurnNotSeenStillMessage));
            Assert.That(frames.Frames, Has.Count.EqualTo(1), "no frame after the turn");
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
            mount.StampsReadings = true;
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
            mount.StampsReadings = false; // the exit runs in real time, in which the fake's clock stands still
            await StopQuicklyAsync(svc).ConfigureAwait(false);
        }
    }
}
