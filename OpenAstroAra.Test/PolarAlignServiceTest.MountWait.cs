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
using System.Linq;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Test {

    /// <summary>
    /// #2067 — a mount that connected a moment ago. Its driver may answer with the position it connected with for 30 s, each time as
    /// if it had just read it, and a lost stop is not seen in that time. So the run waits before it moves such a mount.
    /// </summary>
    public partial class PolarAlignServiceTest {

        private static readonly TimeSpan OldPositionFor = TimeSpan.FromSeconds(30);

        private static readonly bool[] ToldAndTakenBack = [true, false];

        /// <summary>What the stage events said of the wait, one entry for each change.</summary>
        private static bool[] MountWaits(WsRecorder ws) {
            var said = ws.Events.Where(e => e.Type == WsEventCatalog.PolarAlignStage).Select(e => e.Payload.GetProperty("waiting_for_mount").GetBoolean()).ToArray();
            return said.Where((waits, i) => waits != (i > 0 && said[i - 1])).ToArray();
        }

        [TestCase(true)]
        [TestCase(false)]
        public async Task A_lost_stop_on_a_mount_that_connected_a_second_ago_is_seen_before_the_next_photo(bool stamped) {
            var mount = PolledGemAt(-4.0);
            mount.StampsReadings = stamped;
            mount.OnePositionAfterConnect = OldPositionFor;
            mount.ConnectedFor = TimeSpan.FromSeconds(1);
            mount.StopsIgnoredInTurn = _ => 1;
            var ws = new WsRecorder();
            var (svc, frames) = NewTurnStopService(mount, ws);
            using var _ = svc;

            await FineRunToAdjustingAsync(svc).ConfigureAwait(false);
            mount.StampsReadings = false; // the exit runs in real time, in which the fake's clock stands still
            await StopQuicklyAsync(svc).ConfigureAwait(false);

            Assert.That(frames.Frames.Select(f => f.Moving), Has.All.False, "no photo while it turned. " + mount.Describe());
            Assert.That(RaTurns(mount)[0].StartedAt, Is.GreaterThan(OldPositionFor), mount.Describe());
            Assert.That(MountWaits(ws), Is.EqualTo(ToldAndTakenBack), "the clients are told, once");
        }

        [Test]
        public async Task A_mount_that_connected_long_enough_ago_is_not_waited_for() {
            var mount = PolledGemAt(-4.0);
            mount.ConnectedFor = PolarAlignService.MovesMountConnectedFor;
            var ws = new WsRecorder();
            var (svc, _) = NewTurnStopService(mount, ws);
            using var __ = svc;

            await FineRunToAdjustingAsync(svc).ConfigureAwait(false);
            await StopQuicklyAsync(svc).ConfigureAwait(false);

            Assert.That(MountWaits(ws), Is.Empty);
            Assert.That(RaTurns(mount)[0].StartedAt, Is.LessThan(TimeSpan.FromSeconds(5)), mount.Describe());
        }

        [TestCase(0, TestName = "{m}(before the run)")]
        [TestCase(1, TestName = "{m}(between two turns)")]
        public async Task A_Stop_ends_the_wait_for_a_mount_that_just_connected_and_nothing_moves(int turns) {
            var mount = PolledGemAt(-4.0);
            var clock = (ManualMountClock)mount.Clock;
            var ws = new WsRecorder();
            var (svc, frames) = NewTurnStopService(mount, ws);
            using var _ = svc;
            svc.RunUnwindGrace = Timeout.InfiniteTimeSpan; // a wait that does not hear the Stop never ends: the clock stands
            if (turns == 0) {
                mount.ConnectedFor = TimeSpan.FromSeconds(1);
                clock.AutoAdvance = false;
            } else {
                frames.OnFrame = n => {
                    if (n == turns + 1) {
                        mount.Reconnect();
                        clock.AutoAdvance = false;
                    }
                };
            }

            await svc.StartAsync(null, CancellationToken.None).ConfigureAwait(false);
            await ws.WhenAsync(_ => MountWaits(ws).LastOrDefault()).WaitAsync(SignalTimeout).ConfigureAwait(false);
            Assert.That((await svc.GetStatusAsync(CancellationToken.None).ConfigureAwait(false)).WaitingForMount, Is.True);
            await StopQuicklyAsync(svc).WaitAsync(SignalTimeout).ConfigureAwait(false);

            var status = await svc.GetStatusAsync(CancellationToken.None).ConfigureAwait(false);
            Assert.That((status.State, status.WaitingForMount), Is.EqualTo(("stopped", false)));
            Assert.That(RaTurns(mount), Has.Length.EqualTo(turns), mount.Describe());
        }

        [Test]
        public async Task A_mount_that_connects_again_between_two_turns_is_waited_for_before_the_next_one() {
            var mount = PolledGemAt(-4.0);
            mount.OnePositionAfterConnect = OldPositionFor;
            mount.StopsIgnoredInTurn = _ => 1;
            var ws = new WsRecorder();
            var (svc, frames) = NewTurnStopService(mount, ws);
            using var _ = svc;
            TimeSpan? back = null;
            frames.OnFrame = n => {
                if (n == 2) {
                    mount.Reconnect();
                    back = mount.Now;
                }
            };

            await FineRunToAdjustingAsync(svc).ConfigureAwait(false);
            await StopQuicklyAsync(svc).ConfigureAwait(false);

            Assert.That(RaTurns(mount)[1].StartedAt - back!.Value, Is.GreaterThan(OldPositionFor), mount.Describe());
            Assert.That(frames.Frames.Select(f => f.Moving), Has.All.False, "no photo while it turned. " + mount.Describe());
        }

        // The link comes back while Ara turns tracking on for the turn: the wait before that was for the old connection.
        [Test]
        public async Task A_mount_that_connects_again_right_before_a_turn_is_waited_for_once_more() {
            var mount = PolledGemAt(-4.0);
            var ws = new WsRecorder();
            var (svc, frames) = NewTurnStopService(mount, ws);
            using var _ = svc;
            TimeSpan? back = null;
            frames.OnFrame = n => {
                if (n == 2) {
                    mount.SetTrackingEnabled(false);
                    mount.OnTrackingWrite = on => {
                        if (on && back is null) {
                            mount.Reconnect();
                            back = mount.Now;
                        }
                    };
                }
            };

            await FineRunToAdjustingAsync(svc).ConfigureAwait(false);
            await StopQuicklyAsync(svc).ConfigureAwait(false);

            Assert.That(RaTurns(mount)[1].StartedAt - back!.Value, Is.GreaterThan(OldPositionFor), mount.Describe());
        }

        [Test]
        public async Task A_mount_that_just_connected_is_not_sent_Home_before_its_position_can_be_believed() {
            var mount = GemAtHome();
            mount.ConnectedFor = TimeSpan.FromSeconds(1); // at Home and tracking: it still measures after the wait
            var ws = new WsRecorder();
            using var svc = NewHomeService(mount, ws);
            await FineRunToAdjustingAsync(svc).ConfigureAwait(false);
            mount.Reconnect();
            var back = mount.Now;
            var mark = Mark(svc);

            await svc.CompleteAsync(null, CancellationToken.None).ConfigureAwait(false);
            var status = await PollStateAsync(svc, mark, "checked", "failed").ConfigureAwait(false);

            Assert.That(status.State, Is.EqualTo("checked"), ErrorReason(ws) + " " + mount.Describe());
            Assert.That(mount.Motions.First(m => m.Kind == MotionKind.FindHome).StartedAt - back, Is.GreaterThan(OldPositionFor), mount.Describe());
        }

        // The start read the position the driver connected with. Somebody had moved the mount after that.
        [TestCase(PolarAlignStartModes.Here)]
        [TestCase(PolarAlignStartModes.Home)]
        public async Task A_mount_that_is_not_where_the_start_saw_it_is_not_turned(string mode) {
            var here = mode == PolarAlignStartModes.Here;
            var clock = ClockFromNow();
            var mount = here ? GemHere(-2.0, 30.0, clock) : GemAtHome(clock);
            mount.SetTrackingEnabled(here);
            mount.OnePositionAfterConnect = OldPositionFor;
            mount.ConnectedFor = TimeSpan.Zero;
            if (here) {
                await mount.MoveAxisAsync(0, -2.0, leaseMs: 5000, CancellationToken.None).ConfigureAwait(false);
                clock.Advance(TimeSpan.FromSeconds(1.5));
                await mount.MoveAxisAsync(0, 0, leaseMs: null, CancellationToken.None).ConfigureAwait(false);
            } else {
                mount.AtHomeAnswer = _ => Task.FromResult<bool?>(false);
            }
            var motions = mount.Motions.Count;
            var ws = new WsRecorder();
            using var svc = NewHereService(mount, ws, TenDegreeStore());

            await svc.StartFromAsync(mode, null, CancellationToken.None).ConfigureAwait(false);
            await PollStateAsync(svc, 0, "adjusting", "failed").ConfigureAwait(false);

            Assert.That(ErrorReason(ws), Is.EqualTo(PolarAlignService.MountMoved), mount.Describe());
            Assert.That(mount.Motions, Has.Count.EqualTo(motions), "no turn from a place that was not checked. " + mount.Describe());
        }

        /// <summary>A mount at Home connects, and somebody turns it 40° off Home on the arrow pad right after. Its driver and the
        /// daemon's status still say Home at <paramref name="startAt"/> seconds. Returns it, and its camera's fake.</summary>
        private static async Task<(FakeGemMount Mount, FakeGuideCapture Camera)> TurnedOffHomeSinceItConnectedAsync(double startAt, double cameraTakes, double statusLags) {
            var clock = ClockFromNow();
            var mount = GemAtHome(clock);
            mount.SetTrackingEnabled(false);
            (mount.OnePositionAfterConnect, mount.StatusLagsBy) = (OldPositionFor, TimeSpan.FromSeconds(statusLags));
            mount.ConnectedFor = TimeSpan.Zero;
            await mount.MoveAxisAsync(0, 40.0, leaseMs: 5000, CancellationToken.None).ConfigureAwait(false);
            clock.Advance(TimeSpan.FromSeconds(1.0));
            await mount.MoveAxisAsync(0, 0, leaseMs: null, CancellationToken.None).ConfigureAwait(false);
            clock.Advance(TimeSpan.FromSeconds(startAt - 1.0));
            var camera = NewFake();
            camera.OnStopLoop = () => clock.Advance(TimeSpan.FromSeconds(cameraTakes));
            return (mount, camera);
        }

        // The status that a start is judged by still says Home, and by the run's first look the connection is old enough.
        [TestCase(29.0, 7.0, 0.0, false, true, TestName = "{m}(the camera takes 7 s)")]
        [TestCase(36.0, 0.0, 8.0, false, true, TestName = "{m}(the status lags)")]
        [TestCase(34.0, 0.0, 8.0, false, true, TestName = "{m}(the status lags, and the run waits)")]
        [TestCase(36.0, 0.0, 8.0, true, true, TestName = "{m}(the status lags, and the mount tracks)")]
        [TestCase(36.0, 0.0, 8.0, false, false, TestName = "{m}(the status lags, and the driver does not say)")]
        public async Task A_mount_that_left_Home_before_a_start_that_still_saw_it_there_is_not_turned(double startAt, double cameraTakes, double statusLags, bool tracks, bool saysHome) {
            var (mount, camera) = await TurnedOffHomeSinceItConnectedAsync(startAt, cameraTakes, statusLags).ConfigureAwait(false);
            mount.SetTrackingEnabled(tracks);
            if (!saysHome) {
                mount.AtHomeAnswer = _ => Task.FromResult<bool?>(null);
            }
            var motions = mount.Motions.Count;
            var ws = new WsRecorder();
            mount.EventCount = () => ws.Events.Count;
            using var svc = NewServiceOn(camera, new GemCamera(mount) { ConeDeg = 0.5 }, mount, ws, NewStore());

            await RunToAdjustingOrFailedAsync(svc, PolarAlignStartModes.Home).ConfigureAwait(false);

            Assert.That(ErrorReason(ws), Is.EqualTo(PolarAlignService.MountMoved), mount.Describe());
            Assert.That(mount.Motions, Has.Count.EqualTo(motions), mount.Describe());
            Assert.That(mount.MaxTruePhiDeg, Is.LessThan(45.0), mount.Describe());
        }

        // Its position says that it stands where the start saw it at Home, also when the first two readings of it fail.
        [TestCase(true)]
        [TestCase(false)]
        public async Task A_mount_at_Home_that_tracks_or_does_not_say_it_is_there_still_measures(bool tracks) {
            var mount = GemAtHome(ClockFromNow());
            mount.SetTrackingEnabled(tracks);
            mount.FreshReadsFail = 2;
            mount.AtHomeAnswer = _ => Task.FromResult<bool?>(tracks ? false : null);
            var ws = new WsRecorder();
            using var svc = NewHomeService(mount, ws);

            Assert.That(await RunToAdjustingOrFailedAsync(svc, PolarAlignStartModes.Home).ConfigureAwait(false), Is.EqualTo("adjusting"), ErrorReason(ws) + " " + mount.Describe());
            await svc.StopAsync(null, CancellationToken.None).ConfigureAwait(false);
        }

        /// <summary>A mount that connects again after the second photo, while its driver reads as <paramref name="answers"/> says from
        /// the first reading after the wait on: the reading's number (from 1).</summary>
        private static (PolarAlignService Svc, FakeGemMount Mount, WsRecorder Ws) ConnectsAgainBetweenTwoTurns(Action<FakeGemMount, int> answers) {
            var mount = PolledGemAt(-4.0);
            var ws = new WsRecorder();
            var (svc, frames) = NewTurnStopService(mount, ws);
            TimeSpan? back = null;
            var reading = 0;
            mount.OnFreshRead = _ => {
                if (back is { } at && mount.Now - at >= PolarAlignService.MovesMountConnectedFor) {
                    answers(mount, ++reading);
                }
            };
            frames.OnFrame = n => {
                if (n == 2) {
                    mount.Reconnect();
                    back = mount.Now;
                }
            };
            return (svc, mount, ws);
        }

        // Hour angle and Dec still say that it stands where it stood.
        [TestCase(1, TestName = "{m}(once)")]
        [TestCase(int.MaxValue, TestName = "{m}(never again)")]
        public async Task A_mount_that_does_not_tell_its_pier_side_after_the_wait_is_not_called_moved(int readings) {
            var (svc, mount, ws) = ConnectsAgainBetweenTwoTurns((m, n) => m.PierSource = n <= readings ? PierSideSource.Unknown : PierSideSource.HourAngleModel);
            using var _ = svc;

            Assert.That(await RunToAdjustingOrFailedAsync(svc, null).ConfigureAwait(false), Is.EqualTo("adjusting"), ErrorReason(ws) + " " + mount.Describe());
            await StopQuicklyAsync(svc).ConfigureAwait(false);
            Assert.That(RaTurns(mount), Has.Length.EqualTo(2), mount.Describe());
        }

        [TestCase(0, TestName = "{m}(told at once)")]
        [TestCase(2, TestName = "{m}(told by the third reading)")]
        public async Task A_mount_that_is_on_the_other_pier_side_after_the_wait_is_not_turned(int readingsWithout) {
            var (svc, mount, ws) = ConnectsAgainBetweenTwoTurns((m, n) => m.PierSource = n <= readingsWithout ? PierSideSource.Unknown : PierSideSource.Opposite);
            using var _ = svc;

            await RunToAdjustingOrFailedAsync(svc, null).ConfigureAwait(false);

            Assert.That(ErrorReason(ws), Is.EqualTo(PolarAlignService.MountMoved), mount.Describe());
            Assert.That(RaTurns(mount), Has.Length.EqualTo(1), mount.Describe());
        }

        // Nobody touched it: the driver only gives no position for a while.
        [TestCase(20, "adjusting", 2)]
        [TestCase(40, "failed", 1)]
        public async Task A_mount_that_gives_no_position_after_the_wait_is_asked_for_a_while(int readings, string state, int turns) {
            var (svc, mount, ws) = ConnectsAgainBetweenTwoTurns((m, n) => m.FreshReadsFail = n <= readings ? 1 : 0);
            using var _ = svc;

            Assert.That(await RunToAdjustingOrFailedAsync(svc, null).ConfigureAwait(false), Is.EqualTo(state), ErrorReason(ws) + " " + mount.Describe());
            mount.OnFreshRead = null;
            mount.FreshReadsFail = 0;
            await StopQuicklyAsync(svc).ConfigureAwait(false);
            Assert.That(RaTurns(mount), Has.Length.EqualTo(turns), mount.Describe());
        }

        // The mount connects again after a photo, and somebody turns it while Ara waits for its position.
        [Test]
        public async Task A_mount_that_was_moved_while_a_turn_waited_for_it_is_not_turned() {
            var mount = PolledGemAt(-4.0);
            mount.OnePositionAfterConnect = OldPositionFor;
            var ws = new WsRecorder();
            var (svc, frames) = NewTurnStopService(mount, ws);
            using var _ = svc;
            frames.OnFrame = n => {
                if (n == 2) {
                    mount.Reconnect();
                    mount.MoveAxisAsync(0, 20.0, leaseMs: 1000, CancellationToken.None).GetAwaiter().GetResult(); // its lease ends it
                }
            };

            await RunToAdjustingOrFailedAsync(svc, null).ConfigureAwait(false);

            Assert.That(ErrorReason(ws), Is.EqualTo(PolarAlignService.MountMoved), mount.Describe());
            Assert.That(RaTurns(mount), Has.Length.EqualTo(2), "the first turn and the pad's. " + mount.Describe());
        }

        // The mount connects again while the run adjusts, and somebody turns it from its place in the west to the other side. The
        // driver still says the west as the user taps Measure again, and tells the truth when the run comes to turn it back.
        [Test]
        public async Task Measure_again_on_a_mount_that_was_moved_after_it_connected_does_not_turn_it() {
            var clock = ClockFromNow();
            var mount = GemHere(-2.0, 30.0, clock);
            mount.OnePositionAfterConnect = OldPositionFor;
            var ws = new WsRecorder();
            using var svc = NewHereService(mount, ws, TenDegreeStore());
            Assert.That(await RunToAdjustingOrFailedAsync(svc, PolarAlignStartModes.Here).ConfigureAwait(false), Is.EqualTo("adjusting"), ErrorReason(ws) + " " + mount.Describe());
            mount.Reconnect();
            await mount.MoveAxisAsync(0, 60.0, leaseMs: 5000, CancellationToken.None).ConfigureAwait(false);
            clock.Advance(TimeSpan.FromSeconds(1.0));
            await mount.MoveAxisAsync(0, 0, leaseMs: null, CancellationToken.None).ConfigureAwait(false);
            var motions = mount.Motions.Count;
            var mark = Mark(svc);

            await svc.MeasureAgainAsync(null, CancellationToken.None).ConfigureAwait(false);
            clock.Advance(PolarAlignService.MovesMountConnectedFor); // the connection is old enough before the run asks
            await ws.WhenAsync(events => events.Skip(mark).Any(e => e.Type == WsEventCatalog.PolarAlignError)).WaitAsync(SignalTimeout).ConfigureAwait(false);

            Assert.That(ErrorReason(ws), Is.EqualTo(PolarAlignService.NotSafeHere), mount.Describe());
            Assert.That(mount.Motions, Has.Count.EqualTo(motions), mount.Describe());
        }

        [Test]
        public async Task A_Stop_does_not_wait_for_a_reading_of_the_mount_that_hangs() {
            var mount = GemAtHome();
            mount.ConnectedFor = TimeSpan.FromSeconds(1);
            var hang = mount.HangReads = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
            var ws = new WsRecorder();
            using var svc = NewHomeService(mount, ws);
            svc.RunUnwindGrace = Timeout.InfiniteTimeSpan; // a run that waits for its reading never ends
            await svc.StartAsync(null, CancellationToken.None).ConfigureAwait(false);
            await mount.ReadHung.Task.WaitAsync(SignalTimeout).ConfigureAwait(false);
            (mount.HangReads, mount.ConnectedFor) = (null, TimeSpan.FromMinutes(5)); // the readings after it answer

            try {
                await StopQuicklyAsync(svc).WaitAsync(SignalTimeout).ConfigureAwait(false);
            } finally {
                hang.TrySetResult();
            }

            Assert.That((await svc.GetStatusAsync(CancellationToken.None).ConfigureAwait(false)).State, Is.EqualTo("stopped"));
            Assert.That(mount.Motions, Is.Empty, mount.Describe());
        }

        [Test]
        public async Task A_mount_that_connects_again_and_again_ends_the_run_and_nothing_moves() {
            var mount = PolledGemAt(-4.0);
            mount.ConnectedForOver = () => TimeSpan.FromSeconds(5);
            var ws = new WsRecorder();
            var (svc, _) = NewTurnStopService(mount, ws);
            using var __ = svc;

            await svc.StartAsync(null, CancellationToken.None).ConfigureAwait(false);
            var error = await WaitForEventAsync(ws, WsEventCatalog.PolarAlignError).ConfigureAwait(false);

            Assert.That(error.GetProperty("cause").GetString(), Is.EqualTo("mount_reconnecting"), "the app words the end from it");
            Assert.That(error.GetProperty("message").GetString(), Does.StartWith(PolarAlignService.MountReconnectingMessage));
            Assert.That(mount.Motions, Is.Empty, mount.Describe());
            Assert.That(mount.Now, Is.InRange(PolarAlignService.MaxMountWait, PolarAlignService.MaxMountWait + TimeSpan.FromSeconds(5)));
        }

        // The link drops as a turn ends and comes back as a new connection. The mount loses the turn's stop and the exit's first
        // ones, and its driver answers with the position it connected with: the exit cannot see that the motor runs on.
        [Test]
        public async Task The_exit_sends_all_its_stops_to_a_mount_that_connected_again_in_the_middle_of_a_turn() {
            var mount = PolledGemAt(-4.0);
            mount.OnePositionAfterConnect = OldPositionFor;
            (mount.DropLinkAtNextStop, mount.LinkBackIsANewSession) = (TimeSpan.FromSeconds(0.4), true);
            mount.StopsIgnoredInTurn = _ => 2;
            mount.AbortIgnored = 1;
            mount.SlewingFalseAfter = TimeSpan.Zero; // AlpacaBridge drops Slewing as soon as the stop went out
            var ws = new WsRecorder();
            var (svc, _) = NewTurnStopService(mount, ws);
            using var __ = svc;
            (svc.StopVerifyPoll, svc.StopVerifyStillFor, svc.StopVerifyNotBefore) = (TimeSpan.FromMilliseconds(1), TimeSpan.Zero, TimeSpan.Zero);
            svc.StopResendAfter = TimeSpan.FromMilliseconds(50);
            svc.StopVerifyWindow = TimeSpan.FromSeconds(10); // real time, however busy the machine

            await svc.StartAsync(null, CancellationToken.None).ConfigureAwait(false);
            var error = await WaitForEventAsync(ws, WsEventCatalog.PolarAlignError).ConfigureAwait(false);

            Assert.That(error.GetProperty("cause").GetString(), Is.EqualTo("connection_lost"), mount.Describe());
            Assert.That(mount.IsMoving, Is.False, mount.Describe());
            Assert.That(RaTurns(mount).Single().End, Is.EqualTo(MotionEnd.Aborted), mount.Describe());
        }
    }
}
