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
using OpenAstroAra.Server.Contracts;
using OpenAstroAra.Server.Services;
using System;
using System.Collections.Generic;
using System.Linq;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Test {

    [TestFixture]
    public class RigOccupancyTest {

        [Test]
        public void A_routine_answers_only_for_what_it_holds() {
            var aligning = true;
            var occupancy = new RigOccupancy()
                .Register("polar alignment", RigHolding.Mount | RigHolding.GuideCamera, () => aligning);

            Assert.That(occupancy.Holder(RigHolding.Disk), Is.Null, "polar alignment writes no frames");
            Assert.That(occupancy.Holder(RigHolding.Mount), Is.EqualTo("polar alignment"));
            Assert.That(occupancy.Holder(), Is.EqualTo("polar alignment"));
            aligning = false;
            Assert.That(occupancy.Holder(), Is.Null, "a routine that ended answers nothing");
        }

        [Test]
        public void The_session_holds_the_rig_for_a_run_with_no_catalog_session() {
            var runs = new ActiveRunSessionRegistry();
            var sequencer = new Mock<ISequencerService>();
            var occupancy = new RigOccupancy().RegisterSession(runs, () => sequencer.Object);
            Assert.That(occupancy.Holder(), Is.Null, "nothing runs");

            sequencer.SetupGet(s => s.HasUnfinishedRun).Returns(true);
            Assert.That(occupancy.Holder(RigHolding.Disk), Is.EqualTo(RigOccupancy.Session), "the run is on with no catalog session");

            sequencer.SetupGet(s => s.HasUnfinishedRun).Returns(false);
            var session = Guid.NewGuid();
            runs.Enter(session);
            Assert.That(occupancy.Holder(RigHolding.Mount), Is.EqualTo(RigOccupancy.Session), "an open catalog session counts");
            runs.Exit(session);
            Assert.That(occupancy.Holder(), Is.Null);
        }

        private static readonly string[] MountHolderFirst = { "centering", "camera loop" };

        // #2142 — a stop ladder asks the register: every running routine that holds what must be free and has a stop,
        // the mount's holders first; a routine that does not hold it, or has ended, is left alone.
        [Test]
        public async Task A_stop_ends_the_running_holders_mount_first_and_leaves_the_rest_alone() {
            var stopped = new List<string>();
            var loopRuns = true;
            var centerRuns = true;
            var occupancy = new RigOccupancy()
                .Register("camera loop", RigHolding.MainCamera, () => loopRuns, (_, _) => { stopped.Add("camera loop"); loopRuns = false; return Task.CompletedTask; })
                .Register("centering", RigHolding.Mount | RigHolding.MainCamera, () => centerRuns, (_, _) => { stopped.Add("centering"); centerRuns = false; return Task.CompletedTask; })
                .Register("disk writer", RigHolding.Disk, () => true, (_, _) => { stopped.Add("disk writer"); return Task.CompletedTask; })
                .Register("ended", RigHolding.Any, () => false, (_, _) => { stopped.Add("ended"); return Task.CompletedTask; });

            var stops = await occupancy.StopAsync(RigHolding.Mount | RigHolding.MainCamera, MountStopReasons.EmergencyStop, TimeSpan.FromSeconds(5));

            Assert.Multiple(() => {
                Assert.That(stopped, Is.EqualTo(MountHolderFirst));
                Assert.That(stops.Select(s => s.Name), Is.EqualTo(MountHolderFirst));
                Assert.That(stops.All(s => s.Stopped), Is.True);
            });
        }

        private static readonly (string, bool)[] HungDeafOther = { ("hung", false), ("deaf", false), ("other", true) };

        // #2142 — a routine whose stop never returns, or throws, is reported; the next one still stops.
        [Test]
        public async Task A_routine_that_does_not_stop_is_reported_and_the_next_one_still_stops() {
            var otherRuns = true;
            // The bound runs out for the hung stop alone: the clock moves once the ladder waits for that one, and then
            // stands, however long this machine takes to start the next two.
            var clock = new PolarAlign.ManualMountClock();
            var bound = TimeSpan.FromMilliseconds(100);
            var occupancy = new RigOccupancy { Clock = clock }
                .Register("hung", RigHolding.Mount, () => true, async (_, _) => {
                    while (clock.PendingTimers == 0) {
                        await Task.Delay(1, CancellationToken.None);
                    }
                    clock.Advance(bound);
                    await new TaskCompletionSource().Task;
                })
                .Register("deaf", RigHolding.Mount, () => true, (_, _) => throw new InvalidOperationException("driver refused"), failedRung: "stop_deaf")
                .Register("other", RigHolding.Mount, () => otherRuns, (_, _) => { otherRuns = false; return Task.CompletedTask; });

            var stops = await occupancy.StopAsync(RigHolding.Mount, MountStopReasons.SafetyPark, bound)
                .WaitAsync(TimeSpan.FromSeconds(10));

            Assert.Multiple(() => {
                Assert.That(stops.Select(s => (s.Name, s.Stopped)), Is.EqualTo(HungDeafOther));
                Assert.That(stops[0].Fault, Is.InstanceOf<TimeoutException>());
                Assert.That(stops[0].FailedRung, Is.EqualTo("stop_hung"));
                Assert.That(stops[1].FailedRung, Is.EqualTo("stop_deaf"));
                Assert.That(stops[1].Fault, Is.InstanceOf<InvalidOperationException>());
            });
        }

        // #2142 — the Session registers no stop: a ladder ends or pauses runs in its own step, so a safety park that asks
        // for the mount does not abort the run it should pause.
        [Test]
        public async Task The_session_is_not_stopped_through_the_register() {
            var sequencer = new Mock<ISequencerService>();
            sequencer.SetupGet(s => s.HasUnfinishedRun).Returns(true);
            var occupancy = new RigOccupancy().RegisterSession(new ActiveRunSessionRegistry(), () => sequencer.Object);

            var stops = await occupancy.StopAsync(RigHolding.Any, MountStopReasons.SafetyPark, TimeSpan.FromSeconds(1));

            Assert.That(stops, Is.Empty);
            sequencer.Verify(s => s.AbortActiveRunsAsync(It.IsAny<CancellationToken>()), Times.Never);
            sequencer.Verify(s => s.PauseActiveRunsAsync(It.IsAny<CancellationToken>()), Times.Never);
        }

        // #2142 — the Polar Align Routine's stop is its takeover, named for the ladder, and the takeover's return confirms it.
        [Test]
        public async Task Polar_alignment_stops_by_its_takeover_and_is_confirmed_by_its_return() {
            var runs = true;
            var polar = new Mock<IPolarAlignService>();
            polar.SetupGet(p => p.IsActive).Returns(() => runs);
            polar.Setup(p => p.StopForTakeoverAsync(MountStopReasons.Shutdown, It.IsAny<CancellationToken>()))
                .Callback(() => runs = false).ReturnsAsync(new OpenAstroAra.Server.Contracts.OperationAcceptedDto(Guid.NewGuid(), "polar-align.stop", DateTimeOffset.UtcNow, null));
            var occupancy = new RigOccupancy().RegisterPolarAlign(() => polar.Object);

            var stops = await occupancy.StopAsync(RigHolding.Mount, MountStopReasons.Shutdown, TimeSpan.FromSeconds(1));

            Assert.That(runs, Is.False, "the takeover ended the run");
            polar.Verify(p => p.StopAsync(It.IsAny<string?>(), It.IsAny<CancellationToken>()), Times.Never, "not the Stop that confirms its own mount stop");
            Assert.That(stops.Single(), Is.EqualTo(new RoutineStop("polar alignment",
                RigHolding.Mount | RigHolding.MainCamera | RigHolding.GuideCamera, true, "stop_polar_align", null)));
        }

        /// <summary>#2143 — one routine registered by its helper over a fake, or over a fake rig (End Night and filter-offset calibration are
        /// real services: their fixtures cover them): its name, what it holds, how to make it run,
        /// and whether its stop reached it.</summary>
        private sealed record Routine(string Name, RigHolding Holds, string FailedRung, Func<RigOccupancy, Action, Func<bool>> Arrange);

        private static IEnumerable<string> RoutineNames() => Routines().Select(r => r.Name);

        private static IEnumerable<Routine> Routines() {
            yield return new Routine("autofocus", RigHolding.MainCamera | RigHolding.Focuser, "cancel_autofocus", (occupancy, ended) => {
                var tracker = new AutofocusRunTracker();
                var run = new CancellationTokenSource();
                tracker.Begin("classic", 100, 5, null, null, run);
                run.Token.Register(() => { tracker.Cancel(100); ended(); });
                occupancy.RegisterAutofocus(() => tracker);
                return () => tracker.IsRunning;
            });
            yield return new Routine("the Bahtinov focus readout", RigHolding.MainCamera, "stop_bahtinov", (occupancy, ended) => {
                var runs = true;
                var bahtinov = new Mock<IBahtinovFocusService>();
                bahtinov.SetupGet(b => b.IsActive).Returns(() => runs);
                bahtinov.Setup(b => b.StopAsync()).Callback(() => { runs = false; ended(); }).Returns(Task.CompletedTask);
                occupancy.RegisterBahtinov(() => bahtinov.Object);
                return () => runs;
            });
            yield return new Routine("guide-camera focus", RigHolding.GuideCamera, "stop_guide_focus", (occupancy, ended) => {
                var runs = true;
                var focus = new Mock<IGuideFocusService>();
                focus.SetupGet(f => f.IsActive).Returns(() => runs);
                focus.Setup(f => f.StopAsync()).Callback(() => { runs = false; ended(); }).Returns(Task.CompletedTask);
                occupancy.RegisterGuideFocus(() => focus.Object);
                return () => runs;
            });
            yield return new Routine("the rotation readout", RigHolding.MainCamera, "stop_rotation_assist", (occupancy, ended) => {
                var runs = true;
                var rotation = new Mock<IRotationAssistService>();
                rotation.SetupGet(r => r.IsBusy).Returns(() => runs);
                rotation.Setup(r => r.StopAsync()).Callback(() => { runs = false; ended(); }).Returns(Task.CompletedTask);
                occupancy.RegisterRotationAssist(() => rotation.Object);
                return () => runs;
            });
            yield return new Routine("the mount position check", RigHolding.MainCamera | RigHolding.GuideCamera, "stop_position_check", (occupancy, ended) => {
                var runs = true;
                var check = new Mock<IPoseSolveCheckService>();
                check.SetupGet(c => c.IsChecking).Returns(() => runs);
                check.Setup(c => c.StopAsync(It.IsAny<CancellationToken>())).Callback(() => { runs = false; ended(); }).Returns(Task.CompletedTask);
                occupancy.RegisterPoseSolveCheck(() => check.Object);
                return () => runs;
            });
            yield return new Routine("Live View", RigHolding.MainCamera, "stop_live_view", (occupancy, ended) => {
                var runs = true;
                var camera = new Mock<ICameraService>();
                camera.Setup(c => c.GetLiveViewStatus()).Returns(() => LiveViewStatus(runs));
                camera.Setup(c => c.StopLiveViewAsync()).Callback(() => { runs = false; ended(); }).Returns(Task.CompletedTask);
                occupancy.RegisterLiveView(() => camera.Object);
                return () => runs;
            });
            yield return new Routine(RigOccupancy.GuidingStep, RigHolding.Mount | RigHolding.GuideCamera, "stop_guiding_step", (occupancy, ended) => {
                var rig = new Mock<IGuidingTuneRig>();
                rig.Setup(r => r.PickSpot(It.IsAny<DateTimeOffset>())).Returns((new GuidingTuneSpotDto(5.5, 3, 58, 170), null));
                rig.Setup(r => r.SlewAsync(5.5, 3, It.IsAny<CancellationToken>(), It.IsAny<CancellationToken>())).Returns(async (double _, double _, CancellationToken ct, CancellationToken _) => {
                    try {
                        await Task.Delay(Timeout.Infinite, ct);
                    } finally {
                        ended();
                    }
                });
                var step = new GuidingTuneService(rig.Object, store: null);
                step.Start(new GuidingTuneStartRequestDto(MoveConfirmed: true));
                occupancy.RegisterGuidingStep(() => step);
                return () => step.IsRunning;
            });
            yield return new Routine("a disk-to-disk copy", RigHolding.Disk, "stop_storage_copy", (occupancy, ended) => {
                var runs = true;
                var copy = new Mock<IStorageCopyService>();
                copy.SetupGet(c => c.IsRunning).Returns(() => runs);
                copy.Setup(c => c.Cancel()).Callback(() => { runs = false; ended(); }).Returns(true);
                occupancy.RegisterStorageCopy(() => copy.Object);
                return () => runs;
            });
        }

        /// <summary>A guide-dark rig whose test frame never comes; <paramref name="opened"/> runs when the cover is opened again.</summary>
        private static Mock<IGuideDarksRig> DarksRig(string cover, Action opened) {
            var rig = new Mock<IGuideDarksRig>();
            rig.Setup(r => r.GuiderConnected()).Returns(true);
            rig.Setup(r => r.CoverKind()).Returns(cover);
            rig.Setup(r => r.ClaimBuild(It.IsAny<bool>())).Returns(Mock.Of<IDisposable>());
            rig.Setup(r => r.CoverOpenAsync(It.IsAny<CancellationToken>())).ReturnsAsync(true);
            rig.Setup(r => r.SetCoverAsync(false, It.IsAny<CancellationToken>())).ReturnsAsync(true);
            rig.Setup(r => r.FactsAsync(It.IsAny<CancellationToken>())).ReturnsAsync(new GuideDarksFacts(1, [], Library: null, KeepsCopies: false));
            rig.Setup(r => r.SetCoverAsync(true, It.IsAny<CancellationToken>())).Callback(opened).ReturnsAsync(true);
            rig.Setup(r => r.LightSampleAsync(It.IsAny<int>(), It.IsAny<int>(), It.IsAny<CancellationToken>()))
                .Returns(async (int _, int _, CancellationToken ct) => { await Task.Delay(Timeout.Infinite, ct); return new GuideCameraFrames().Pair(); });
            return rig;
        }

        // A build that waits for the person's cap uses no camera, and it may wait for hours.
        [Test]
        public async Task Guide_darks_hold_the_guide_camera_only_once_the_cap_is_on() {
            using var darks = new GuideDarksService(DarksRig(cover: "ask", () => { }).Object, store: null);
            var occupancy = new RigOccupancy().RegisterGuideDarks(() => darks);
            Assert.That((await darks.StartAsync(null, CancellationToken.None)).State, Is.EqualTo(GuideDarksService.WaitingCap));
            Assert.That(occupancy.Holder(), Is.Null, "it only waits for the cap");
            darks.Continue();
            Assert.That(occupancy.Holder(), Is.EqualTo("the guide dark build"));
            await darks.StopAsync();
            Assert.That(occupancy.Holder(), Is.Null);
        }

        // A build that failed still opens the cover it closed: it holds the rig until then.
        [Test]
        public async Task Guide_darks_that_failed_hold_the_guide_camera_until_the_cover_is_open_again() {
            var coverOpens = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
            var coverMoves = new TaskCompletionSource<bool>(TaskCreationOptions.RunContinuationsAsynchronously);
            var rig = DarksRig(cover: "device", () => { });
            rig.Setup(r => r.LightSampleAsync(It.IsAny<int>(), It.IsAny<int>(), It.IsAny<CancellationToken>())).ThrowsAsync(new InvalidOperationException("no frame"));
            rig.Setup(r => r.SetCoverAsync(true, It.IsAny<CancellationToken>())).Callback(() => coverOpens.TrySetResult()).Returns(coverMoves.Task);
            using var darks = new GuideDarksService(rig.Object, store: null);
            var occupancy = new RigOccupancy().RegisterGuideDarks(() => darks);
            await darks.StartAsync(null, CancellationToken.None);
            await coverOpens.Task.WaitAsync(TimeSpan.FromSeconds(10));

            Assert.That(occupancy.Holder(), Is.EqualTo("the guide dark build"), "the cover still moves");
            coverMoves.SetResult(true);
            await darks.RunTask.WaitAsync(TimeSpan.FromSeconds(10));
            Assert.That(occupancy.Holder(), Is.Null);
        }

        // ADR 0025 rule 7 — a guider up to 3.1.0 has no cancel for the library it shoots (BuildAsync ignores its token, as with
        // that one), and the cover opens after that. So no ladder stops the build or waits for it; it still counts as running.
        [Test]
        public async Task No_stop_ladder_waits_for_a_guide_dark_build_that_the_guider_cannot_cancel() {
            var shooting = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
            var library = new TaskCompletionSource<GuideDarksBuilt>(TaskCreationOptions.RunContinuationsAsynchronously);
            var coverOpened = false;
            var rig = DarksRig(cover: "device", () => coverOpened = true);
            rig.Setup(r => r.LightSampleAsync(It.IsAny<int>(), It.IsAny<int>(), It.IsAny<CancellationToken>())).ReturnsAsync(FakeGuideDarksRig.SmallCamera.Pair());
            rig.Setup(r => r.SetBinningAsync(It.IsAny<int>(), It.IsAny<CancellationToken>(), It.IsAny<bool>())).ReturnsAsync((int binning, CancellationToken _, bool _) => binning);
            rig.Setup(r => r.BuildAsync(It.IsAny<GuideDarksCall>(), It.IsAny<Action<GuideDarksFrame>>(), It.IsAny<CancellationToken>()))
                .Callback(() => shooting.TrySetResult()).Returns(library.Task);
            using var darks = new GuideDarksService(rig.Object, store: null);
            var occupancy = new RigOccupancy().RegisterGuideDarks(() => darks);
            await darks.StartAsync(null, CancellationToken.None);
            await shooting.Task.WaitAsync(TimeSpan.FromSeconds(10));

            // Both far inside one stop's bound: 10 s in Emergency Stop, 60 s in the shutdown ladder.
            var stopped = await new EmergencyStopService(occupancy: occupancy).ExecuteAsync().WaitAsync(TimeSpan.FromSeconds(5));
            Assert.That(stopped.FailedRungs, Is.Empty, "nothing failed: the build is not stopped, by design");
            await new ShutdownLadder(occupancy: occupancy).EndRoutinesFirstAsync().WaitAsync(TimeSpan.FromSeconds(5));
            Assert.That(occupancy.BusyReason(), Is.EqualTo(RigBusyReasons.Calibration), "the build goes on");
            Assert.That(coverOpened, Is.False);

            // The build's own Stop: the library being shot finishes on the guider, then the cover opens, then the call returns.
            var stop = darks.StopAsync();
            Assert.That((stop.IsCompleted, coverOpened), Is.EqualTo((false, false)), "it waits for the library being shot");
            library.SetResult(new GuideDarksBuilt("/darks/library.fit", 1, []));
            await stop.WaitAsync(TimeSpan.FromSeconds(10));
            Assert.That(coverOpened, Is.True);
            Assert.That(occupancy.Holder(), Is.Null);
        }

        private static OpenAstroAra.Server.Contracts.LiveViewStatusDto LiveViewStatus(bool active) =>
            new(active, 1, 0, null, null, null, null, null);

        // #2143 — each remaining routine: the busy questions that care about what it holds name it, the others do not, and
        // a ladder that frees what it holds stops it through its own stop and reports it stopped.
        [TestCaseSource(nameof(RoutineNames))]
        public async Task A_registered_routine_answers_for_its_holding_and_a_ladder_stops_it(string name) {
            var routine = Routines().Single(r => r.Name == name);
            var occupancy = new RigOccupancy();
            var stopReached = false;
            var isRunning = routine.Arrange(occupancy, () => stopReached = true);
            Assert.That(isRunning(), Is.True, "the routine runs");

            Assert.Multiple(() => {
                foreach (var holding in new[] { RigHolding.Mount, RigHolding.MainCamera, RigHolding.GuideCamera, RigHolding.Focuser, RigHolding.Disk }) {
                    Assert.That(occupancy.Holder(holding), Is.EqualTo((routine.Holds & holding) != 0 ? routine.Name : null), holding.ToString());
                }
            });

            var stops = await occupancy.StopAsync(routine.Holds, MountStopReasons.EmergencyStop, TimeSpan.FromSeconds(5));

            Assert.Multiple(() => {
                Assert.That(stopReached, Is.True, "its own stop was called");
                Assert.That(stops.Single(), Is.EqualTo(new RoutineStop(routine.Name, routine.Holds, true, routine.FailedRung, null)));
                Assert.That(isRunning(), Is.False, "it ended");
            });
        }
    }
}
