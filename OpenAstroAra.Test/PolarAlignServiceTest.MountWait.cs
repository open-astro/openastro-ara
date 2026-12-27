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

        [Test]
        public async Task A_mount_that_connects_again_and_again_ends_the_run_and_nothing_moves() {
            var mount = PolledGemAt(-4.0);
            mount.ConnectedForOver = () => TimeSpan.FromSeconds(5);
            var ws = new WsRecorder();
            var (svc, _) = NewTurnStopService(mount, ws);
            using var __ = svc;

            await svc.StartAsync(null, CancellationToken.None).ConfigureAwait(false);
            var error = await WaitForEventAsync(ws, WsEventCatalog.PolarAlignError).ConfigureAwait(false);

            Assert.That(error.GetProperty("cause").GetString(), Is.EqualTo("mount_not_answering"), "the app words the end from it");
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
