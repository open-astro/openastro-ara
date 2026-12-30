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
using OpenAstroAra.Core.Enums;
using OpenAstroAra.Server.Contracts;
using OpenAstroAra.Server.Services;
using OpenAstroAra.TestHarness.Guider;
using System;
using System.Collections.Generic;
using System.Linq;
using System.Text.Json.Nodes;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Test {

    /// <summary>
    /// #1871 — what a dropped guide camera ended, once it is back. The live view starts again by itself unless someone
    /// stopped it or another activity took the camera; guiding a person started stays off, and Ara says so; a plan gets
    /// its guiding back once, also when the main camera hung on the same USB hub. The guider's events are in the order of
    /// its API contract.
    /// </summary>
    public partial class GuiderLinkLostGuidingTest {

        private const string GuidingOffTitle = "Guiding is off";

        private static string? AfterDrop(Rig rig) => rig.Service.GetAsync(CancellationToken.None).Result?.Runtime.AfterCameraDrop;

        private static string? GuiderState(Rig rig) => rig.Service.GetAsync(CancellationToken.None).Result?.Runtime.State;

        // The guider itself says that it loops: a picture came. The service says looping from the request on.
        private static bool Pictures(Rig rig) => rig.Service.ConnectedGuiderOrNull()?.State == "Looping";

        /// <summary>The guider with a camera that can be unplugged: it loops, guides and stops as it is asked, and says so.</summary>
        private sealed class PluggedGuider {
            public readonly FakeGuider Fake;
            private int _out;
            private int _frame;
            private string _state = "Stopped";
            public int LoopsRefused; // how many of the next loop requests it refuses
            public TaskCompletionSource? HoldLoop; // a loop request waits for it before its answer
            public bool SilentLoop; // it takes a loop request, and says "Stopped" until its first picture, which does not come yet

            public PluggedGuider(FakeGuider fake) {
                Fake = fake;
                fake.OnRpc("get_app_state", _ => JsonValue.Create(Volatile.Read(ref _state)));
                fake.OnRpc("loop", request => {
                    HoldLoop?.Task.GetAwaiter().GetResult();
                    if (CameraOut || Interlocked.Decrement(ref LoopsRefused) >= 0) {
                        throw new InvalidOperationException("could not start looping");
                    }
                    if (!SilentLoop) {
                        Volatile.Write(ref _state, "Looping");
                        _ = Task.Run(PicturesAsync);
                    }
                    return JsonValue.Create(0);
                });
                fake.OnRpc("stop_capture", request => {
                    Volatile.Write(ref _state, "Stopped");
                    _ = Task.Run(() => fake.BroadcastAsync(PhdEvents.LoopingExposuresStopped()));
                    return JsonValue.Create(0);
                });
                fake.OnRpc("capture_single_frame", request => {
                    var ok = !CameraOut;
                    _ = Task.Run(() => fake.BroadcastAsync(SingleFrameComplete(success: ok)));
                    return JsonValue.Create(0);
                });
            }

            public bool CameraOut { get => Volatile.Read(ref _out) != 0; set => Volatile.Write(ref _out, value ? 1 : 0); }

            public int Asked(string method) => Fake.ReceivedMethods.Count(m => m == method);

            public async Task PicturesAsync() {
                await Fake.BroadcastAsync(PhdEvents.LoopingExposures(Interlocked.Increment(ref _frame))).ConfigureAwait(false);
                await Fake.BroadcastAsync(PhdEvents.LoopingExposures(Interlocked.Increment(ref _frame))).ConfigureAwait(false);
            }

            /// <summary>The cable is out: the quick reconnect fails, and whatever ran stops.</summary>
            public async Task UnplugAsync(bool guiding = false) {
                CameraOut = true;
                await Fake.BroadcastAsync(PhdEvents.EquipmentDisconnected(reason: UnpluggedReason)).ConfigureAwait(false);
                await Fake.BroadcastAsync(PhdEvents.EquipmentReconnectFailed()).ConfigureAwait(false);
                Volatile.Write(ref _state, "Stopped");
                if (guiding) {
                    await Fake.BroadcastAsync(PhdEvents.GuidingStopped()).ConfigureAwait(false);
                }
                await Fake.BroadcastAsync(PhdEvents.LoopingExposuresStopped()).ConfigureAwait(false);
                await Fake.BroadcastAsync(new JsonObject { ["Event"] = "LockPositionLost", ["Timestamp"] = 0.0, ["Host"] = "fake-guider", ["Inst"] = 1 }).ConfigureAwait(false);
            }

            /// <summary>The cable is in again: the guider's slow retry has the camera, and starts no capture.</summary>
            public Task PlugInAsync() {
                CameraOut = false;
                return Fake.BroadcastAsync(PhdEvents.EquipmentReconnected());
            }
        }

        // No plan. The live view was started in the app and shows pictures.
        private static async Task<(PluggedGuider Guider, GuiderLiveService Live)> LiveViewAsync(Rig rig) {
            NoRun(rig);
            var guider = new PluggedGuider(await ConnectedFakeAsync(rig, guiding: false).ConfigureAwait(false));
            var live = new GuiderLiveService(rig.Service, Mock.Of<IPolarAlignFrameFetcher>());
            await live.LoopAsync(CancellationToken.None).ConfigureAwait(false);
            Assert.That(await WaitUntilAsync(() => Pictures(rig)).ConfigureAwait(false), Is.True, "precondition: it loops");
            return (guider, live);
        }

        private static void NoRun(Rig rig) {
            rig.Sequencer.SetupGet(s => s.HasUnfinishedRun).Returns(false);
            rig.Sequencer.Setup(s => s.PauseActiveRunsAsync(It.IsAny<CancellationToken>())).ReturnsAsync(Array.Empty<Guid>());
            rig.Sequencer.Setup(s => s.PauseActiveRunsAsync(true, It.IsAny<CancellationToken>())).ReturnsAsync(Array.Empty<Guid>());
            rig.Sequencer.Setup(s => s.PauseActiveRunsAsync(false, true, It.IsAny<CancellationToken>())).ReturnsAsync(Array.Empty<Guid>());
        }

        private static Task<bool> DropSeenAsync(Rig rig, int drops = 1) =>
            WaitUntilAsync(() => CameraFaults(rig) == drops && CameraLost(rig) is not null && GuiderState(rig) == "stopped");

        private static Task<bool> DropOverAsync(Rig rig, int drops = 1) =>
            WaitUntilAsync(() => { lock (rig.Recovered) { return rig.Recovered.Count(f => f.Details == "equipment_disconnected") == drops; } });

        [Test]
        public async Task A_live_view_starts_again_by_itself_when_its_camera_is_back() {
            using var rig = new Rig();
            var (guider, _) = await LiveViewAsync(rig).ConfigureAwait(false);
            await using var fake = guider.Fake;

            await guider.UnplugAsync().ConfigureAwait(false);
            Assert.That(await DropSeenAsync(rig).ConfigureAwait(false), Is.True, "precondition: the drop was seen");
            Assert.That(AfterDrop(rig), Is.EqualTo("live_view_waits"), "the app can say that it comes back by itself");
            await guider.PlugInAsync().ConfigureAwait(false);

            Assert.That(await WaitUntilAsync(() => Pictures(rig)).ConfigureAwait(false), Is.True, "the live view stayed off");
            Assert.That((guider.Asked("loop"), guider.Asked("guide"), CameraFaults(rig)), Is.EqualTo((2, 0, 1)), "one drop, one restart, and no guiding");
            Assert.That((AfterDrop(rig), CameraLost(rig)), Is.EqualTo(((string?)null, (string?)null)));
            Assert.That(rig.Service.Custody.Holder, Is.EqualTo(CameraUse.LiveView));
        }

        [Test]
        public async Task A_live_view_the_guider_itself_kept_on_is_not_started_twice() {
            // Its quick reconnect worked: the loop goes on, and "reconnected" comes after the first good picture.
            using var rig = new Rig();
            var (guider, _) = await LiveViewAsync(rig).ConfigureAwait(false);
            await using var fake = guider.Fake;

            guider.CameraOut = true; // Ara's own check frame does not end the drop here
            await fake.BroadcastAsync(PhdEvents.EquipmentDisconnected(reason: UnpluggedReason)).ConfigureAwait(false);
            await guider.PicturesAsync().ConfigureAwait(false);
            Assert.That(await DropOverAsync(rig).ConfigureAwait(false), Is.True, "precondition: its pictures end the drop");
            guider.CameraOut = false;
            await fake.BroadcastAsync(PhdEvents.EquipmentReconnected()).ConfigureAwait(false);

            Assert.That(await WaitUntilAsync(() => AfterDrop(rig) is null).ConfigureAwait(false), Is.True);
            Assert.That((guider.Asked("loop"), GuiderState(rig)), Is.EqualTo((1, "looping")));
        }

        [TestCase("live view stop")]
        [TestCase("guider stop")] // the Guide screen's Stop, and Emergency Stop
        [TestCase("guider stop, guider away")]
        [TestCase("guiding")]
        [TestCase("guide focus")]
        [TestCase("disconnect")]
        public async Task A_live_view_stopped_or_replaced_while_its_camera_is_away_stays_off(string what) {
            using var rig = new Rig();
            var (guider, live) = await LiveViewAsync(rig).ConfigureAwait(false);
            await using var fake = guider.Fake;
            await guider.UnplugAsync().ConfigureAwait(false);
            Assert.That(await DropSeenAsync(rig).ConfigureAwait(false), Is.True, "precondition: the drop was seen");
            Assert.That(AfterDrop(rig), Is.EqualTo("live_view_waits"), "precondition: it waits");

            switch (what) {
                case "live view stop":
                    await live.StopAsync(CancellationToken.None).ConfigureAwait(false);
                    break;
                case "guider stop":
                    await rig.Service.StopGuidingAsync(null, CancellationToken.None).ConfigureAwait(false);
                    break;
                case "guider stop, guider away":
                    rig.Service.IsLocalGuiderHostDecision = async (_, ct) => { await Task.Delay(300, ct).ConfigureAwait(false); return false; };
                    fake.SetOnConnectEvents(PhdEvents.Version(subver: "openastroara-fake"), PhdEvents.AppState("Stopped"));
                    fake.DropConnections();
                    Assert.That(await WaitUntilAsync(() => rig.Service.ConnectedGuiderOrNull() is null).ConfigureAwait(false), Is.True, "precondition: the guider is away");
                    await rig.Service.StopGuidingAsync(null, CancellationToken.None).ConfigureAwait(false);
                    break;
                case "guiding":
                    await rig.Service.Custody.TakeForGuidingAsync(rig.Service, CancellationToken.None).ConfigureAwait(false);
                    break;
                case "guide focus":
                    fake.OnRpc("set_pa_session", request => new JsonObject { ["active"] = (bool?)request["params"]?["active"] ?? true });
                    await rig.Service.Custody.TakeAsync(CameraUse.GuideFocus, rig.Service, _ => Task.CompletedTask, CancellationToken.None).ConfigureAwait(false);
                    break;
                default:
                    await rig.Service.DisconnectAsync(null, CancellationToken.None).ConfigureAwait(false);
                    await rig.Service.ConnectAsync(new GuiderConnectRequestDto("127.0.0.1", fake.Port), null, CancellationToken.None).ConfigureAwait(false);
                    break;
            }
            Assert.That(await WaitUntilAsync(() => rig.Service.ConnectedGuiderOrNull() is not null && AfterDrop(rig) is null).ConfigureAwait(false), Is.True, "it still says it waits");
            await guider.PlugInAsync().ConfigureAwait(false);
            if (what != "disconnect") { // which let the fault go
                Assert.That(await DropOverAsync(rig).ConfigureAwait(false), Is.True, "precondition: the camera is back");
            }

            await Task.Delay(500).ConfigureAwait(false); // room for a restart that must not come
            Assert.That((guider.Asked("loop"), GuiderState(rig)), Is.EqualTo((1, "stopped")), "nobody wants the live view any more");
            Assert.That(rig.Service.Custody.Holder, Is.EqualTo(what == "guide focus" ? CameraUse.GuideFocus : (CameraUse?)null));
        }

        [Test]
        public async Task A_check_frame_that_the_lost_link_took_with_it_does_not_hold_up_the_next_check() {
            using var rig = new Rig();
            var (guider, _) = await LiveViewAsync(rig).ConfigureAwait(false);
            await using var fake = guider.Fake;
            // The guider takes the request, and the link goes down before the frame is there.
            var asked = 0;
            fake.OnRpc("capture_single_frame", _ => {
                Interlocked.Increment(ref asked);
                return JsonValue.Create(0);
            });
            await guider.UnplugAsync().ConfigureAwait(false);
            Assert.That(await WaitUntilAsync(() => Volatile.Read(ref asked) == 1).ConfigureAwait(false), Is.True, "precondition: a check frame is on its way");
            Assert.That(await DropSeenAsync(rig).ConfigureAwait(false), Is.True, "precondition: the drop was seen");

            fake.OnRpc("capture_single_frame", request => {
                var ok = !guider.CameraOut;
                _ = Task.Run(() => fake.BroadcastAsync(SingleFrameComplete(success: ok)));
                return JsonValue.Create(0);
            });
            rig.Service.IsLocalGuiderHostDecision = async (_, ct) => { await Task.Delay(300, ct).ConfigureAwait(false); return false; };
            fake.SetOnConnectEvents(PhdEvents.Version(subver: "openastroara-fake"), PhdEvents.AppState("Stopped"));
            fake.DropConnections();
            Assert.That(await WaitUntilAsync(() => rig.Service.ConnectedGuiderOrNull() is null).ConfigureAwait(false), Is.True, "precondition: the guider is away");
            Assert.That(await WaitUntilAsync(() => rig.Service.ConnectedGuiderOrNull() is not null).ConfigureAwait(false), Is.True, "precondition: the guider is back");
            await guider.PlugInAsync().ConfigureAwait(false);

            // The time for one check frame is 31 s.
            Assert.That(await WaitUntilAsync(() => CameraLost(rig) is null, timeoutMs: 15_000).ConfigureAwait(false), Is.True, "the camera is back, and Ara does not see it");
        }

        [Test]
        public async Task A_live_view_does_not_start_again_into_a_guide_dark_build() {
            using var rig = new Rig();
            var (guider, _) = await LiveViewAsync(rig).ConfigureAwait(false);
            await using var fake = guider.Fake;
            await guider.UnplugAsync().ConfigureAwait(false);
            Assert.That(await DropSeenAsync(rig).ConfigureAwait(false), Is.True, "precondition: the drop was seen");
            using var build = rig.Service.ClaimDarkBuild();
            await guider.PlugInAsync().ConfigureAwait(false);

            Assert.That(await WaitUntilAsync(() => AfterDrop(rig) is null).ConfigureAwait(false), Is.True, "it still says it waits");
            await Task.Delay(500).ConfigureAwait(false); // room for a restart that must not come
            Assert.That(guider.Asked("loop"), Is.EqualTo(1), "the darks are spoiled");
            Assert.That(rig.Service.Custody.Holder, Is.Null, "the live view is over");
        }

        [TestCase("live view stop", "stop_capture")]
        [TestCase("guider stop", "stop_capture")]
        [TestCase("guiding", "guide")]
        public async Task A_stop_or_a_guiding_start_during_the_restart_of_the_live_view_reaches_the_guider_after_it(string what, string method) {
            using var rig = new Rig();
            var (guider, live) = await LiveViewAsync(rig).ConfigureAwait(false);
            await using var fake = guider.Fake;
            await guider.UnplugAsync().ConfigureAwait(false);
            Assert.That(await DropSeenAsync(rig).ConfigureAwait(false), Is.True, "precondition: the drop was seen");
            var hold = guider.HoldLoop = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
            await guider.PlugInAsync().ConfigureAwait(false);
            Assert.That(await WaitUntilAsync(() => guider.Asked("loop") == 2).ConfigureAwait(false), Is.True, "precondition: the restart is under way");

            var asked = what switch {
                "live view stop" => live.StopAsync(CancellationToken.None),
                "guider stop" => rig.Service.StopGuidingAsync(null, CancellationToken.None),
                _ => rig.Service.StartGuidingAsync(null, CancellationToken.None),
            };
            await Task.Delay(300).ConfigureAwait(false); // room for a request that does not wait for the restart
            Assert.That(guider.Asked(method), Is.Zero, "it overtook the restart, which then undoes it");
            hold.SetResult();
            await asked.ConfigureAwait(false);

            Assert.That(await WaitUntilAsync(() => guider.Asked(method) > 0).ConfigureAwait(false), Is.True);
            Assert.That(fake.ReceivedMethods.Where(m => m is "loop" || m == method).Last(), Is.EqualTo(method), "the person's word is the last one");
            if (method == "stop_capture") {
                Assert.That(await WaitUntilAsync(() => GuiderState(rig) == "stopped").ConfigureAwait(false), Is.True, "it still loops");
            }
        }

        [Test]
        public async Task A_live_view_comes_back_once_after_its_guider_restarted_while_the_camera_was_away() {
            using var rig = new Rig();
            var (guider, _) = await LiveViewAsync(rig).ConfigureAwait(false);
            await using var fake = guider.Fake;
            await guider.UnplugAsync().ConfigureAwait(false);
            Assert.That(await DropSeenAsync(rig).ConfigureAwait(false), Is.True, "precondition: the drop was seen");

            await DropAndReconnectStoppedAsync(rig, fake).ConfigureAwait(false);
            Assert.That((AfterDrop(rig), guider.Asked("loop")), Is.EqualTo(("live_view_waits", 1)), "the new guider has no camera either");
            await guider.PlugInAsync().ConfigureAwait(false);

            Assert.That(await WaitUntilAsync(() => guider.Asked("loop") == 2 && AfterDrop(rig) is null).ConfigureAwait(false), Is.True, "the live view stayed off");
            Assert.That(CameraFaults(rig), Is.EqualTo(1), "one drop is one fault");
        }

        [Test]
        public async Task A_live_view_whose_camera_drops_again_before_its_first_picture_comes_back_after_the_second_drop_too() {
            using var rig = new Rig();
            var (guider, _) = await LiveViewAsync(rig).ConfigureAwait(false);
            await using var fake = guider.Fake;
            await guider.UnplugAsync().ConfigureAwait(false);
            Assert.That(await DropSeenAsync(rig).ConfigureAwait(false), Is.True, "precondition: the drop was seen");
            guider.SilentLoop = true;
            await guider.PlugInAsync().ConfigureAwait(false);
            Assert.That(await WaitUntilAsync(() => guider.Asked("loop") == 2 && AfterDrop(rig) is null).ConfigureAwait(false), Is.True, "precondition: the first restart");

            await guider.UnplugAsync().ConfigureAwait(false);
            Assert.That(await DropSeenAsync(rig, drops: 2).ConfigureAwait(false), Is.True, "precondition: the second drop");
            Assert.That(AfterDrop(rig), Is.EqualTo("live_view_waits"));
            guider.SilentLoop = false;
            await guider.PlugInAsync().ConfigureAwait(false);

            Assert.That(await WaitUntilAsync(() => Pictures(rig)).ConfigureAwait(false), Is.True, "the live view stayed off");
            Assert.That((guider.Asked("loop"), CameraFaults(rig)), Is.EqualTo((3, 2)), "each drop is one fault with one restart");
        }

        [TestCase(1, true)]
        [TestCase(9, false)]
        public async Task A_restart_of_the_live_view_that_is_refused_is_tried_again_and_told_only_when_ara_gives_up(int refusals, bool comesBack) {
            using var turn = await NotifierTurn.TakeAsync().ConfigureAwait(false); // Notifier.Use is process-global
            using var rig = new Rig();
            rig.Service.LiveViewRestartWaits = [TimeSpan.Zero, TimeSpan.FromMilliseconds(50), TimeSpan.FromMilliseconds(50)];
            var (guider, _) = await LiveViewAsync(rig).ConfigureAwait(false);
            await using var fake = guider.Fake;
            var sink = new RecordingSink();
            var previous = OpenAstroAra.Core.Utility.Notification.Notifier.Current;
            OpenAstroAra.Core.Utility.Notification.Notifier.Use(sink);
            try {
                await guider.UnplugAsync().ConfigureAwait(false);
                Assert.That(await DropSeenAsync(rig).ConfigureAwait(false), Is.True, "precondition: the drop was seen");
                guider.LoopsRefused = refusals;
                await guider.PlugInAsync().ConfigureAwait(false);

                Assert.That(await WaitUntilAsync(() => guider.Asked("loop") == (comesBack ? 3 : 4) && AfterDrop(rig) is null
                    && rig.Service.Custody.Holder == (comesBack ? CameraUse.LiveView : null)).ConfigureAwait(false), Is.True);
                Assert.That(sink.Messages.Count(m => m.Contains("could not start looping", StringComparison.Ordinal)), Is.EqualTo(comesBack ? 0 : 1));
            } finally {
                OpenAstroAra.Core.Utility.Notification.Notifier.Use(previous);
            }
        }

        [Test]
        public async Task Guiding_a_person_started_stays_off_after_a_camera_drop_and_ara_says_so_until_someone_guides() {
            using var rig = new Rig();
            NoRun(rig);
            var guider = new PluggedGuider(await ConnectedFakeAsync(rig, guiding: true).ConfigureAwait(false));
            await using var fake = guider.Fake;

            await guider.UnplugAsync(guiding: true).ConfigureAwait(false);
            Assert.That(await DropSeenAsync(rig).ConfigureAwait(false), Is.True, "precondition: the drop was seen");
            Assert.That(AfterDrop(rig), Is.EqualTo("guiding_ended"));
            await guider.PlugInAsync().ConfigureAwait(false);

            Assert.That(await WaitUntilAsync(() => rig.Titled(GuidingOffTitle) == 1).ConfigureAwait(false), Is.True, "it ended without a word");
            Assert.That((AfterDrop(rig), CameraLost(rig)), Is.EqualTo(("guiding_ended", (string?)null)), "the app says it as long as nobody guides");
            Assert.That((guider.Asked("guide"), guider.Asked("loop"), rig.Restarts()), Is.EqualTo((0, 0, 0)), "nothing moves the mount by itself");

            await rig.OnRestart!(0.02).ConfigureAwait(false); // the person starts guiding
            Assert.That(await WaitUntilAsync(() => AfterDrop(rig) is null).ConfigureAwait(false), Is.True);
        }

        [Test]
        public async Task Guiding_a_person_stopped_while_the_camera_is_away_is_not_missed() {
            using var rig = new Rig();
            NoRun(rig);
            var guider = new PluggedGuider(await ConnectedFakeAsync(rig, guiding: true).ConfigureAwait(false));
            await using var fake = guider.Fake;
            await guider.UnplugAsync(guiding: true).ConfigureAwait(false);
            Assert.That(await DropSeenAsync(rig).ConfigureAwait(false), Is.True, "precondition: the drop was seen");

            await rig.Service.StopGuidingAsync(null, CancellationToken.None).ConfigureAwait(false);
            Assert.That(await WaitUntilAsync(() => AfterDrop(rig) is null).ConfigureAwait(false), Is.True);
            await guider.PlugInAsync().ConfigureAwait(false);
            Assert.That(await DropOverAsync(rig).ConfigureAwait(false), Is.True, "precondition: the camera is back");

            await Task.Delay(300).ConfigureAwait(false);
            Assert.That((rig.Titled(GuidingOffTitle), guider.Asked("guide")), Is.EqualTo((0, 0)));
        }

        [TestCase(false)]
        [TestCase(true)] // beside a plan the person paused
        public async Task Guiding_of_the_Guiding_step_that_a_camera_drop_ended_is_not_the_person_s_to_start(bool besidePlan) {
            using var rig = new Rig();
            NoRun(rig);
            rig.Sequencer.SetupGet(s => s.HasUnfinishedRun).Returns(besidePlan);
            var step = true;
            rig.Service.Occupancy = () => HeldBy.Mount(RigOccupancy.GuidingStep, () => Volatile.Read(ref step));
            var guider = new PluggedGuider(await ConnectedFakeAsync(rig, guiding: true).ConfigureAwait(false));
            await using var fake = guider.Fake;

            await guider.UnplugAsync(guiding: true).ConfigureAwait(false);
            Assert.That(await DropSeenAsync(rig).ConfigureAwait(false), Is.True, "precondition: the drop was seen");
            Volatile.Write(ref step, false); // it ends with "Run the step again once it is back"
            Assert.That(await WaitUntilAsync(() => rig.Titled("Guide camera dropped") == 1).ConfigureAwait(false), Is.True, "precondition: no plan was paused for it");
            Assert.That(AfterDrop(rig), Is.Null);
            await guider.PlugInAsync().ConfigureAwait(false);
            Assert.That(await DropOverAsync(rig).ConfigureAwait(false), Is.True, "precondition: the camera is back");

            await Task.Delay(300).ConfigureAwait(false); // room for a notice that must not come
            Assert.That((rig.Titled(GuidingOffTitle), AfterDrop(rig), guider.Asked("guide")), Is.EqualTo((0, (string?)null, 0)));
        }

        [TestCase(false)]
        [TestCase(true)] // it was asked for and showed no picture yet
        public async Task The_loop_of_the_Guiding_step_does_not_come_back_as_a_live_view(bool noPictureYet) {
            using var rig = new Rig();
            NoRun(rig);
            var step = true;
            rig.Service.Occupancy = () => HeldBy.Mount(RigOccupancy.GuidingStep, () => Volatile.Read(ref step));
            var guider = new PluggedGuider(await ConnectedFakeAsync(rig, guiding: false).ConfigureAwait(false)) { SilentLoop = noPictureYet };
            await using var fake = guider.Fake;
            await new GuiderLiveService(rig.Service, Mock.Of<IPolarAlignFrameFetcher>()).LoopAsync(CancellationToken.None).ConfigureAwait(false);
            Assert.That(await WaitUntilAsync(() => noPictureYet || Pictures(rig)).ConfigureAwait(false), Is.True, "precondition: it loops");

            for (var drop = 1; drop <= 2; drop++) { // the second one after the step has ended
                await guider.UnplugAsync().ConfigureAwait(false);
                Assert.That(await DropSeenAsync(rig, drop).ConfigureAwait(false), Is.True, "precondition: the drop was seen");
                Assert.That(AfterDrop(rig), Is.Null);
                Volatile.Write(ref step, false);
                await guider.PlugInAsync().ConfigureAwait(false);
                Assert.That(await DropOverAsync(rig, drop).ConfigureAwait(false), Is.True, "precondition: the camera is back");
            }

            await Task.Delay(300).ConfigureAwait(false); // room for a restart that must not come
            Assert.That(guider.Asked("loop"), Is.EqualTo(1), "no person had the live view on");
        }

        [TestCase(false)]
        [TestCase(true)] // it was asked for and showed no picture yet
        public async Task The_loop_of_the_Guiding_step_that_a_camera_drop_ended_keeps_the_camera_from_nobody(bool noPictureYet) {
            using var rig = new Rig();
            NoRun(rig);
            rig.Service.Occupancy = () => HeldBy.Mount(RigOccupancy.GuidingStep);
            var guider = new PluggedGuider(await ConnectedFakeAsync(rig, guiding: false).ConfigureAwait(false)) { SilentLoop = noPictureYet };
            await using var fake = guider.Fake;
            fake.OnRpc("set_pa_session", request => new JsonObject { ["active"] = (bool?)request["params"]?["active"] ?? true });
            await new GuiderLiveService(rig.Service, Mock.Of<IPolarAlignFrameFetcher>()).LoopAsync(CancellationToken.None).ConfigureAwait(false);
            Assert.That(await WaitUntilAsync(() => noPictureYet || Pictures(rig)).ConfigureAwait(false), Is.True, "precondition: it loops");
            Assert.That(rig.Service.Custody.Holder, Is.EqualTo(CameraUse.LiveView), "precondition: it holds the camera");

            await guider.UnplugAsync().ConfigureAwait(false);
            Assert.That(await DropSeenAsync(rig).ConfigureAwait(false), Is.True, "precondition: the drop was seen");
            Assert.That(await WaitUntilAsync(() => rig.Service.Custody.Holder is null).ConfigureAwait(false), Is.True, "nothing loops, and nobody can end it");
            await guider.PlugInAsync().ConfigureAwait(false);
            Assert.That(await DropOverAsync(rig).ConfigureAwait(false), Is.True, "precondition: the camera is back");

            var darks = await ((IGuideCapture)rig.Service).TakeCameraIfFreeAsync(CameraUse.GuideDarks, _ => Task.CompletedTask, CancellationToken.None).ConfigureAwait(false);
            await darks.ReleaseAsync().ConfigureAwait(false);
        }

        [Test]
        public async Task A_live_view_reads_looping_from_its_request_on_not_only_from_its_first_picture() {
            using var rig = new Rig();
            NoRun(rig);
            var guider = new PluggedGuider(await ConnectedFakeAsync(rig, guiding: false).ConfigureAwait(false)) { SilentLoop = true };
            await using var fake = guider.Fake;
            var live = new GuiderLiveService(rig.Service, Mock.Of<IPolarAlignFrameFetcher>());

            await live.LoopAsync(CancellationToken.None).ConfigureAwait(false);
            Assert.That(rig.Service.ConnectedGuiderOrNull()?.State, Is.Not.EqualTo("Looping"), "precondition: the guider itself does not say so yet");
            Assert.That(GuiderState(rig), Is.EqualTo("looping"), "the app offers Start for a camera that loops");
            var view = await live.GetAsync(CancellationToken.None).ConfigureAwait(false);
            Assert.That((view.AppState, view.HasFrame), Is.EqualTo(("Looping", false)));

            await live.StopAsync(CancellationToken.None).ConfigureAwait(false);
            Assert.That((GuiderState(rig), guider.Asked("stop_capture")), Is.EqualTo(("stopped", 1)), "a Stop before the first picture");
        }

        [Test]
        public async Task A_live_view_that_starts_again_reads_as_waiting_or_looping_all_the_while() {
            using var rig = new Rig();
            var (guider, _) = await LiveViewAsync(rig).ConfigureAwait(false);
            await using var fake = guider.Fake;
            await guider.UnplugAsync().ConfigureAwait(false);
            Assert.That(await DropSeenAsync(rig).ConfigureAwait(false), Is.True, "precondition: the drop was seen");
            guider.SilentLoop = true;
            var hold = guider.HoldLoop = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
            await guider.PlugInAsync().ConfigureAwait(false);

            Assert.That(await WaitUntilAsync(() => guider.Asked("loop") == 2).ConfigureAwait(false), Is.True, "precondition: the restart is under way");
            Assert.That((AfterDrop(rig), GuiderState(rig)), Is.EqualTo(((string?)null, "looping")), "while the guider answers");
            hold.SetResult();
            await Task.Delay(300).ConfigureAwait(false); // the answer is in, and no picture yet
            Assert.That((AfterDrop(rig), GuiderState(rig)), Is.EqualTo(((string?)null, "looping")), "until the first picture");
        }

        [Test]
        public async Task A_live_view_that_the_guider_ends_before_its_first_picture_is_over() {
            using var rig = new Rig();
            NoRun(rig);
            var guider = new PluggedGuider(await ConnectedFakeAsync(rig, guiding: false).ConfigureAwait(false)) { SilentLoop = true };
            await using var fake = guider.Fake;
            await new GuiderLiveService(rig.Service, Mock.Of<IPolarAlignFrameFetcher>()).LoopAsync(CancellationToken.None).ConfigureAwait(false);
            Assert.That(GuiderState(rig), Is.EqualTo("looping"), "precondition: it is on");

            await fake.BroadcastAsync(PhdEvents.LoopingExposuresStopped()).ConfigureAwait(false); // an exposure that failed

            Assert.That(await WaitUntilAsync(() => GuiderState(rig) == "stopped" && rig.Service.Custody.Holder is null).ConfigureAwait(false), Is.True);
        }

        [TestCase(false)]
        [TestCase(true)] // it was asked for and showed no picture yet
        public async Task A_live_view_is_over_when_its_guider_restarts(bool noPictureYet) {
            using var rig = new Rig();
            NoRun(rig);
            var guider = new PluggedGuider(await ConnectedFakeAsync(rig, guiding: false).ConfigureAwait(false)) { SilentLoop = noPictureYet };
            await using var fake = guider.Fake;
            await new GuiderLiveService(rig.Service, Mock.Of<IPolarAlignFrameFetcher>()).LoopAsync(CancellationToken.None).ConfigureAwait(false);
            Assert.That(await WaitUntilAsync(() => noPictureYet || Pictures(rig)).ConfigureAwait(false), Is.True, "precondition: it loops");
            Assert.That(rig.Service.Custody.Holder, Is.EqualTo(CameraUse.LiveView), "precondition: it holds the camera");

            await DropAndReconnectStoppedAsync(rig, fake).ConfigureAwait(false);

            Assert.That(await WaitUntilAsync(() => rig.Service.Custody.Holder is null).ConfigureAwait(false), Is.True, "nothing loops, and nobody can end it");
        }

        [Test]
        public async Task A_live_view_goes_on_when_only_the_link_to_its_guider_was_lost() {
            using var rig = new Rig();
            var (guider, _) = await LiveViewAsync(rig).ConfigureAwait(false);
            await using var fake = guider.Fake;
            var before = rig.Service.ConnectedGuiderOrNull();
            fake.SetOnConnectEvents(PhdEvents.Version(subver: "openastroara-fake"), PhdEvents.AppState("Looping"));
            var asked = guider.Asked("get_app_state");
            fake.DropConnections();

            Assert.That(await WaitUntilAsync(() => rig.Service.ConnectedGuiderOrNull() is { } now && !ReferenceEquals(now, before) && guider.Asked("get_app_state") > asked)
                .ConfigureAwait(false), Is.True, "precondition: the link is back");
            await Task.Delay(300).ConfigureAwait(false); // room for an end that must not come
            Assert.That((rig.Service.Custody.Holder, GuiderState(rig)), Is.EqualTo(((CameraUse?)CameraUse.LiveView, "looping")));
        }

        [Test]
        public async Task The_late_end_of_an_earlier_loop_does_not_end_the_live_view_asked_for_since() {
            // The guider answers a Stop at once, and says that its loop ended when the exposure has ended.
            using var rig = new Rig();
            NoRun(rig);
            var guider = new PluggedGuider(await ConnectedFakeAsync(rig, guiding: false).ConfigureAwait(false)) {
                HoldLoop = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously),
            };
            await using var fake = guider.Fake;
            var asked = new GuiderLiveService(rig.Service, Mock.Of<IPolarAlignFrameFetcher>()).LoopAsync(CancellationToken.None);
            Assert.That(await WaitUntilAsync(() => guider.Asked("loop") == 1).ConfigureAwait(false), Is.True, "precondition: the request is under way");
            var ended = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
            rig.Service.ConnectedGuiderOrNull()!.LoopStopped += (_, _) => ended.TrySetResult(); // after the service's own handler

            await fake.BroadcastAsync(PhdEvents.LoopingExposuresStopped()).ConfigureAwait(false);
            await ended.Task.WaitAsync(TimeSpan.FromSeconds(10)).ConfigureAwait(false);
            guider.HoldLoop.SetResult();
            await asked.ConfigureAwait(false);

            Assert.That(await WaitUntilAsync(() => Pictures(rig)).ConfigureAwait(false), Is.True, "precondition: it loops");
            Assert.That(rig.Service.Custody.Holder, Is.EqualTo(CameraUse.LiveView), "it loops without an owner, and does not come back after a camera drop");
        }

        [Test]
        public async Task Guiding_lost_with_the_camera_is_not_asked_for_while_the_Guiding_step_runs() {
            using var rig = new Rig();
            NoRun(rig);
            var guider = new PluggedGuider(await ConnectedFakeAsync(rig, guiding: true).ConfigureAwait(false));
            await using var fake = guider.Fake;
            await guider.UnplugAsync(guiding: true).ConfigureAwait(false);
            Assert.That(await WaitUntilAsync(() => CameraFaults(rig) == 1 && AfterDrop(rig) == "guiding_ended").ConfigureAwait(false), Is.True, "precondition: the drop was seen");

            rig.Service.Occupancy = () => HeldBy.Mount(RigOccupancy.GuidingStep); // it starts its own guiding
            await guider.PlugInAsync().ConfigureAwait(false);

            Assert.That(await WaitUntilAsync(() => CameraLost(rig) is null && AfterDrop(rig) is null).ConfigureAwait(false), Is.True, "it still asks for guiding");
            Assert.That(rig.Titled(GuidingOffTitle), Is.Zero);
        }

        [Test]
        public async Task Guiding_beside_a_plan_the_user_paused_is_not_lost_without_a_word() {
            using var rig = new Rig();
            NoRun(rig);
            rig.Sequencer.SetupGet(s => s.HasUnfinishedRun).Returns(true); // paused by the user: the reaction pauses nothing
            var guider = new PluggedGuider(await ConnectedFakeAsync(rig, guiding: true).ConfigureAwait(false));
            await using var fake = guider.Fake;

            await guider.UnplugAsync(guiding: true).ConfigureAwait(false);
            Assert.That(await WaitUntilAsync(() => AfterDrop(rig) == "guiding_ended").ConfigureAwait(false), Is.True);
            await guider.PlugInAsync().ConfigureAwait(false);

            Assert.That(await WaitUntilAsync(() => rig.Titled(GuidingOffTitle) == 1).ConfigureAwait(false), Is.True, "it ended without a word");
            Assert.That(rig.Restarts(), Is.Zero);
        }

        // A plan that is paused by whoever pauses it first, and goes on once.
        private static Func<bool> StatefulPlan(Rig rig) {
            var paused = 0;
            var ended = 0;
            IReadOnlyList<Guid> Pause() => Volatile.Read(ref ended) == 0 && Interlocked.Exchange(ref paused, 1) == 0 ? [rig.RunId] : [];
            rig.Sequencer.SetupGet(s => s.HasUnfinishedRun).Returns(() => Volatile.Read(ref ended) == 0);
            rig.Sequencer.Setup(s => s.PauseActiveRunsAsync(It.IsAny<CancellationToken>())).ReturnsAsync(Pause);
            rig.Sequencer.Setup(s => s.PauseActiveRunsAsync(true, It.IsAny<CancellationToken>())).ReturnsAsync(Pause);
            rig.Sequencer.Setup(s => s.PauseActiveRunsAsync(false, true, It.IsAny<CancellationToken>())).ReturnsAsync(Pause);
            rig.Sequencer.Setup(s => s.DaemonPausedRunsAsync(It.IsAny<IReadOnlyCollection<Guid>>(), It.IsAny<CancellationToken>()))
                .ReturnsAsync((IReadOnlyCollection<Guid> ids, CancellationToken _) =>
                    Volatile.Read(ref paused) != 0 && Volatile.Read(ref ended) == 0 ? ids.ToList() : []);
            rig.Sequencer.Setup(s => s.ResumeRunsAsync(It.IsAny<IReadOnlyCollection<Guid>>(), It.IsAny<CancellationToken>()))
                .ReturnsAsync((IReadOnlyCollection<Guid> ids, CancellationToken _) => {
                    if (Volatile.Read(ref ended) != 0 || Interlocked.Exchange(ref paused, 0) == 0) {
                        return 0;
                    }
                    lock (rig.Steps) { rig.Steps.Add("resume"); }
                    return ids.Count;
                });
            rig.Sequencer.Setup(s => s.AbortActiveRunsAsync(It.IsAny<CancellationToken>()))
                .ReturnsAsync(() => 1 - Interlocked.Exchange(ref ended, 1));
            return () => Volatile.Read(ref paused) != 0;
        }

        [Test]
        public async Task A_plan_that_ends_while_the_guide_camera_is_away_starts_no_guiding_when_it_is_back() {
            using var rig = new Rig();
            var paused = StatefulPlan(rig);
            var guider = new PluggedGuider(await ConnectedFakeAsync(rig, guiding: true).ConfigureAwait(false));
            await using var fake = guider.Fake;
            await guider.UnplugAsync(guiding: true).ConfigureAwait(false);
            Assert.That(await WaitUntilAsync(() => paused() && rig.Titled(CameraDroppedPaused) == 1).ConfigureAwait(false), Is.True, "precondition: the plan waits");

            await rig.Sequencer.Object.AbortActiveRunsAsync(CancellationToken.None).ConfigureAwait(false); // the person's Stop
            await guider.PlugInAsync().ConfigureAwait(false);
            Assert.That(await DropOverAsync(rig).ConfigureAwait(false), Is.True, "precondition: the camera is back");
            await rig.Reaction.WhenIdleAsync().WaitAsync(TimeSpan.FromSeconds(30)).ConfigureAwait(false);

            await Task.Delay(300).ConfigureAwait(false);
            Assert.That((rig.Restarts(), guider.Asked("guide"), guider.Asked("loop"), rig.Resumed()), Is.EqualTo((0, 0, 0, 0)), "nothing starts after a stop");
            Assert.That((rig.Titled(GuidingOffTitle), AfterDrop(rig)), Is.EqualTo((0, (string?)null)), "the plan's guiding ended with the plan");
        }

        [Test]
        public async Task Two_guide_camera_drops_within_a_minute_give_a_plan_its_guiding_back_and_resume_it_once() {
            using var rig = new Rig();
            var paused = StatefulPlan(rig);
            var guider = new PluggedGuider(await ConnectedFakeAsync(rig, guiding: true).ConfigureAwait(false));
            await using var fake = guider.Fake;
            var guides = rig.OnRestart!;
            var second = 0;
            rig.OnRestart = async distance => {
                if (Interlocked.Exchange(ref second, 1) == 0) {
                    await guider.UnplugAsync(guiding: true).ConfigureAwait(false); // again, while guiding comes back
                    return;
                }
                await guides(distance).ConfigureAwait(false);
            };

            await guider.UnplugAsync(guiding: true).ConfigureAwait(false);
            Assert.That(await WaitUntilAsync(paused).ConfigureAwait(false), Is.True, "precondition: the plan waits");
            await guider.PlugInAsync().ConfigureAwait(false);
            Assert.That(await WaitUntilAsync(() => CameraFaults(rig) == 2).ConfigureAwait(false), Is.True, "precondition: the second drop");
            Assert.That(rig.Resumed(), Is.Zero, "the plan went on without its camera");
            await guider.PlugInAsync().ConfigureAwait(false);

            Assert.That(await WaitUntilAsync(() => rig.Resumed() > 0).ConfigureAwait(false), Is.True, "the plan never went on");
            await rig.Reaction.WhenIdleAsync().WaitAsync(TimeSpan.FromSeconds(30)).ConfigureAwait(false);
            lock (rig.Steps) {
                Assert.That(rig.Steps, Is.EqualTo(RestartRestartResume));
            }
            Assert.That(rig.Titled(GuidingOffTitle), Is.Zero);
        }

        private static IEquipmentReconnector MainCamera(Func<EquipmentConnectionState> state) {
            var reconnector = new Mock<IEquipmentReconnector>();
            reconnector.Setup(r => r.IsCleanlyConnected(It.IsAny<DeviceType>())).Returns(true);
            reconnector.Setup(r => r.RecoverAsync(DeviceType.Camera, It.IsAny<CancellationToken>())).ReturnsAsync(new ReconnectOutcome(1, 1));
            reconnector.Setup(r => r.GetConnectionStateAsync(DeviceType.Camera, It.IsAny<CancellationToken>())).ReturnsAsync(() => state());
            return reconnector.Object;
        }

        private static Task<bool> UnplugMainAsync(Rig rig) {
            rig.Hub.Publish(new EquipmentFaultEvent(DeviceType.Camera, "cam", "Main camera", EquipmentFaultKind.Disconnected, "unplugged", DateTimeOffset.UtcNow));
            return WaitUntilAsync(() => rig.Reaction.HasEpisode(DeviceType.Camera));
        }

        [Test]
        public async Task A_plan_whose_main_camera_the_user_let_go_does_not_go_on_when_only_the_guide_camera_is_back() {
            using var rig = new Rig(MainCamera(() => EquipmentConnectionState.Disconnected));
            rig.Reaction.DelayShaper = _ => TimeSpan.FromMilliseconds(20);
            var paused = StatefulPlan(rig);
            var guider = new PluggedGuider(await ConnectedFakeAsync(rig, guiding: true).ConfigureAwait(false));
            await using var fake = guider.Fake;
            await guider.UnplugAsync(guiding: true).ConfigureAwait(false);
            Assert.That(await WaitUntilAsync(paused).ConfigureAwait(false), Is.True, "precondition: the plan waits");
            await UnplugMainAsync(rig).ConfigureAwait(false);
            Assert.That(await WaitUntilAsync(() => !rig.Reaction.HasEpisode(DeviceType.Camera)).ConfigureAwait(false), Is.True, "precondition: Ara gave the main camera up");

            await guider.PlugInAsync().ConfigureAwait(false);
            Assert.That(await DropOverAsync(rig).ConfigureAwait(false), Is.True, "precondition: the guide camera is back");
            await rig.Reaction.WhenIdleAsync().WaitAsync(TimeSpan.FromSeconds(30)).ConfigureAwait(false);

            Assert.That((rig.Resumed(), paused()), Is.EqualTo((0, true)), "it waits for the user's Resume");
            NotificationDto last;
            lock (rig.Notifications) { last = rig.Notifications.Last(n => n.RelatedEntityId == NotificationConditions.Fault(DeviceType.Guider)); }
            Assert.That((last.Severity, last.Title), Is.EqualTo((NotificationSeverity.Warning, "Guide camera back, sequence still paused")),
                "the last word still promises that the plan goes on by itself");
            Assert.That(last.Message, Does.Contain("Press Resume"));
        }

        [TestCase("main", "main")]
        [TestCase("main", "guide")]
        [TestCase("guide", "main")]
        [TestCase("guide", "guide")]
        public async Task Both_cameras_of_one_usb_hub_hold_the_plan_until_both_are_back_and_guiding_first(string lostFirst, string backFirst) {
            var mainBack = 0;
            using var rig = new Rig(MainCamera(() => Volatile.Read(ref mainBack) != 0 ? EquipmentConnectionState.Connected : EquipmentConnectionState.Error));
            rig.Reaction.DelayShaper = _ => TimeSpan.FromMilliseconds(20);
            var paused = StatefulPlan(rig);
            var guider = new PluggedGuider(await ConnectedFakeAsync(rig, guiding: true).ConfigureAwait(false));
            await using var fake = guider.Fake;
            int Lost(DeviceType type) { lock (rig.Faults) { return rig.Faults.Count(f => f.DeviceType == type); } }

            if (lostFirst == "main") {
                await UnplugMainAsync(rig).ConfigureAwait(false);
                Assert.That(await WaitUntilAsync(paused).ConfigureAwait(false), Is.True, "precondition: the plan waits");
                await guider.UnplugAsync(guiding: true).ConfigureAwait(false);
            } else {
                await guider.UnplugAsync(guiding: true).ConfigureAwait(false);
                Assert.That(await WaitUntilAsync(paused).ConfigureAwait(false), Is.True, "precondition: the plan waits");
                await UnplugMainAsync(rig).ConfigureAwait(false);
            }
            Assert.That(await WaitUntilAsync(() => rig.Titled(CameraDroppedPaused) == 1 && rig.Titled("Camera lost — recovering") == 1).ConfigureAwait(false), Is.True,
                "each camera is told once, and the plan is known to wait for it");

            if (backFirst == "main") {
                Volatile.Write(ref mainBack, 1);
                Assert.That(await WaitUntilAsync(() => !rig.Reaction.HasEpisode(DeviceType.Camera)).ConfigureAwait(false), Is.True);
            } else {
                await guider.PlugInAsync().ConfigureAwait(false);
                Assert.That(await WaitUntilAsync(() => !rig.Reaction.HasEpisode(DeviceType.Guider)).ConfigureAwait(false), Is.True);
            }
            Assert.That((rig.Resumed(), paused()), Is.EqualTo((0, true)), "the plan went on with one camera");
            Assert.That(await WaitUntilAsync(() => {
                lock (rig.Notifications) {
                    return rig.Notifications.Count(n => n.Message.EndsWith("until the rest of the equipment is back, and then goes on by itself.", StringComparison.Ordinal)) == 1;
                }
            }).ConfigureAwait(false), Is.True, "a camera that is back while the plan waits for the other says so");
            Volatile.Write(ref mainBack, 1);
            if (guider.CameraOut) {
                await guider.PlugInAsync().ConfigureAwait(false);
            }

            Assert.That(await WaitUntilAsync(() => rig.Resumed() > 0).ConfigureAwait(false), Is.True, "the plan never went on");
            await rig.Reaction.WhenIdleAsync().WaitAsync(TimeSpan.FromSeconds(30)).ConfigureAwait(false);
            lock (rig.Steps) {
                Assert.That(rig.Steps, Is.EqualTo(RestartThenResume), "one restart of guiding, then one resume");
            }
            Assert.That((Lost(DeviceType.Guider), Lost(DeviceType.Camera), rig.Titled(GuidingOffTitle)), Is.EqualTo((1, 1, 0)));
        }
    }
}
