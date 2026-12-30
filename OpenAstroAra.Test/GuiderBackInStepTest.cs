#region "copyright"

/*
    Copyright (c) 2026 Open Astro and the OpenAstro Ara contributors

    This file is part of OpenAstro Ara (forked from N.I.N.A.).

    This Source Code Form is subject to the terms of the Mozilla Public
    License, v. 2.0. If a copy of the MPL was not distributed with this
    file, You can obtain one at http://mozilla.org/MPL/2.0/.
*/

#endregion "copyright"

using Microsoft.Extensions.Logging.Abstractions;
using Moq;
using NUnit.Framework;
using OpenAstroAra.Core.Model;
using OpenAstroAra.Equipment.Equipment.MyGuider.PHD2;
using OpenAstroAra.Sequencer.Connections;
using OpenAstroAra.Profile;
using OpenAstroAra.Profile.Interfaces;
using OpenAstroAra.Server.Contracts;
using OpenAstroAra.Server.Services;
using OpenAstroAra.TestHarness.Guider;
using System;
using System.Collections.Concurrent;
using System.Collections.Generic;
using System.Diagnostics;
using System.Linq;
using System.Text.Json.Nodes;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Test {

    /// <summary>
    /// #2439 — Apply pressed while the guide camera was off USB left the guider "out of step" (#1665), and that stayed when
    /// the camera was back: every start of guiding was refused until the computer was restarted. Ara sends the settings again
    /// when the camera is back and before it refuses a start. A wrong selection still needs the person.
    /// </summary>
    [TestFixture]
    [Category("IO")] // loopback sockets against the fake guider
    public class GuiderBackInStepTest {

        private const string CameraA = "Alpaca Camera [bridge.local:11111/0]";
        private const string CameraB = "Alpaca Camera [bridge.local:11111/1]";

        /// <summary>A guider with two profiles whose camera can be off USB. It records its calls in order.</summary>
        private sealed class Rig : IAsyncDisposable {
            public readonly FakeGuider Fake = FakeGuider.Start();
            public readonly ConcurrentQueue<string> Calls = new();
            public readonly IGuiderSettings Settings;
            public readonly GuiderService Svc;
            public bool CameraAway { get; set; }
            public bool MountAway { get; set; }
            public bool Connected { get; set; } = true;
            public bool RefusesCamera { get; set; }
            public bool RefusesTwin { get; set; }
            public string HeldCamera { get; set; } = CameraA;
            public string State { get; set; } = PhdStopped;
            public string ActiveProfile { get; set; } = "Rig A";
            public string SelectedTwin { get; set; } = "Rig A";
            /// <summary>Runs inside each set_connected(true).</summary>
            public Action? OnConnecting { get; set; }

            public Rig() {
                Fake.SetOnConnectEvents(PhdEvents.Version(subver: "openastroara-fake"), PhdEvents.AppState(PhdStopped));
                Fake.OnRpc("get_pixel_scale", JsonValue.Create(1.5));
                Fake.OnRpc("get_app_state", _ => JsonValue.Create(State));
                Fake.OnRpc("get_profile", _ => Twin(SelectedTwin));
                Fake.OnRpc("get_profiles", _ => new JsonArray(Twin("Rig A"), Twin("Rig B")));
                Fake.OnRpc("set_profile_by_name", req => {
                    if (RefusesTwin) {
                        throw new InvalidOperationException("cannot change the profile now");
                    }
                    SelectedTwin = (string)req["params"]!["name"]!;
                    Calls.Enqueue("select " + SelectedTwin);
                    return JsonValue.Create(0);
                });
                Fake.OnRpc("get_connected", _ => JsonValue.Create(Connected && !CameraAway));
                Fake.OnRpc("set_connected", req => {
                    var on = (bool?)req["params"]?[0] ?? false;
                    Calls.Enqueue(on ? "connect" : "disconnect");
                    if (on) {
                        OnConnecting?.Invoke();
                        if (CameraAway || MountAway) {
                            throw new InvalidOperationException($"equipment failed to connect: {(CameraAway ? "camera" : "mount")} (No ZWO cameras detected (Alpaca 1280))");
                        }
                    }
                    Connected = on;
                    return JsonValue.Create(0);
                });
                Fake.OnRpc("get_selected_camera", _ => JsonValue.Create(HeldCamera));
                Fake.OnRpc("get_selected_rotator", JsonValue.Create("None"));
                Fake.OnRpc("get_alpaca_server", _ => new JsonObject {
                    ["host"] = "bridge.local", ["port"] = 11111, ["camera_device"] = HeldCamera == CameraB ? 1 : 0, ["telescope_device"] = 0, ["rotator_device"] = 0,
                });
                Fake.OnRpc("set_selected_camera", req => {
                    if (RefusesCamera) {
                        throw new InvalidOperationException("no such camera");
                    }
                    HeldCamera = (string)req["params"]!["camera"]!;
                    Calls.Enqueue("camera " + HeldCamera);
                    return JsonValue.Create(0);
                });
                Fake.OnRpc("stop_capture", _ => { Calls.Enqueue("stop"); return JsonValue.Create(0); });
                Fake.OnRpc("set_dec_guide_mode", _ => { Calls.Enqueue(Pushed); return JsonValue.Create(0); });
                Fake.OnRpc("set_pa_session", _ => new JsonObject { ["active"] = true, ["expires_in_s"] = 600 });
                Fake.OnRpc("loop", _ => { Calls.Enqueue("loop"); return JsonValue.Create(0); });
                Fake.OnRpc("guide", req => {
                    Calls.Enqueue("guide");
                    // Ends the start: only that it was asked for counts.
                    _ = Task.Run(() => Fake.BroadcastAsync(PhdEvents.SettleDone(status: 1, error: "Stopped capturing")));
                    return JsonValue.Create(0);
                });

                var profiles = new HeadlessProfileService();
                Settings = profiles.ActiveProfile.GuiderSettings;
                Settings.GuiderCamera = CameraA;
                var sequencer = new Mock<ISequencerService>();
                sequencer.Setup(s => s.PauseActiveRunsAsync(It.IsAny<CancellationToken>())).ReturnsAsync(Array.Empty<Guid>());
                Svc = new GuiderService(profiles,
                    new GuiderRecoveryCoordinator(Mock.Of<IGuiderProcessSupervisor>(), Mock.Of<INotificationService>(), Mock.Of<IDiagnosticsService>(),
                        NullLogger<GuiderRecoveryCoordinator>.Instance),
                    NullLogger<GuiderService>.Instance, Mock.Of<IGuiderProcessSupervisor>(),
                    sequencerResolver: () => sequencer.Object,
                    faultSink: Mock.Of<IEquipmentFaultSink>(),
                    activeProfileIdResolver: () => Id(ActiveProfile),
                    araProfileResolver: () => (Id(ActiveProfile), ActiveProfile));
            }

            private static Guid Id(string profile) => profile == "Rig A" ? new Guid(1, 0, 0, new byte[8]) : new Guid(2, 0, 0, new byte[8]);

            private static JsonObject Twin(string name) => new() { ["id"] = name == "Rig A" ? 1 : 2, ["name"] = name };

            public string? OutOfStep => Svc.GetAsync(CancellationToken.None).Result?.Runtime.OutOfStepReason;

            public int Count(string call) => Calls.Count(c => c == call);

            public async ValueTask DisposeAsync() {
                Svc.Dispose();
                await Fake.DisposeAsync().ConfigureAwait(false);
            }
        }

        private const string PhdStopped = "Stopped";
        private const string Pushed = "push";

        private static async Task Until(Func<bool> condition, string what) {
            var clock = Stopwatch.StartNew();
            while (!condition()) {
                Assert.That(clock.Elapsed, Is.LessThan(TimeSpan.FromSeconds(15)), "waited for " + what);
                await Task.Delay(20).ConfigureAwait(false);
            }
        }

        private static async Task<Rig> ConnectedAsync() {
            var rig = new Rig();
            await rig.Svc.ConnectAsync(new GuiderConnectRequestDto("127.0.0.1", rig.Fake.Port), idempotencyKey: null, CancellationToken.None).ConfigureAwait(false);
            await Until(() => rig.Svc.GetReading().Connected && rig.Svc.ReconcileStarts > 0 && rig.Svc.ReconcileTask.IsCompleted, "the guider to connect").ConfigureAwait(false);
            return rig;
        }

        /// <summary>Apply was pressed while the camera was off USB: the push failed.</summary>
        private static async Task<Rig> AppliedWithoutCameraAsync() {
            var rig = await ConnectedAsync().ConfigureAwait(false);
            await ApplyWithoutCameraAsync(rig).ConfigureAwait(false);
            return rig;
        }

        private static async Task ApplyWithoutCameraAsync(Rig rig) {
            rig.CameraAway = true;
            rig.Connected = false;
            await Assert.ThatAsync(() => rig.Svc.PushGuiderProfileAsync(null, CancellationToken.None), Throws.TypeOf<GuiderRpcException>()).ConfigureAwait(false);
            Assert.That(rig.OutOfStep, Is.Not.Null, "precondition: out of step");
            rig.Calls.Clear();
        }

        private static async Task StartQuietlyAsync(Rig rig, CancellationToken ct = default) {
            try {
                await rig.Svc.StartGuidingAsync(false, null!, ct).ConfigureAwait(false);
            } catch (SequenceEntityFailedException) {
                // the fake ends each start it takes
            }
        }

        [Test]
        public async Task A_start_of_guiding_sends_the_settings_again_and_guides_once_the_camera_is_back() {
            await using var rig = await AppliedWithoutCameraAsync().ConfigureAwait(false);
            rig.CameraAway = false; // and the guider says no word about it

            await StartQuietlyAsync(rig).ConfigureAwait(false);

            Assert.That((rig.Count(Pushed), rig.Count("guide"), rig.OutOfStep), Is.EqualTo((1, 1, (string?)null)), string.Join(", ", rig.Calls));
        }

        [Test]
        public async Task The_camera_that_comes_back_sends_the_settings_again_by_itself() {
            await using var rig = await AppliedWithoutCameraAsync().ConfigureAwait(false);
            rig.CameraAway = false;

            await rig.Fake.BroadcastAsync(PhdEvents.EquipmentReconnected()).ConfigureAwait(false);

            await Until(() => rig.OutOfStep is null, "the mark to go").ConfigureAwait(false);
            Assert.That((rig.Count(Pushed), rig.Count("guide")), Is.EqualTo((1, 0)), "nothing starts guiding by itself");
        }

        [Test]
        public async Task What_a_person_reads_after_a_push_without_the_camera_says_what_is_wrong_and_what_to_do() {
            await using var rig = await AppliedWithoutCameraAsync().ConfigureAwait(false);

            Assert.That(rig.OutOfStep, Does.Contain("could not connect").And.Contain("cable").And.Contain("Apply"));
            Assert.That(rig.OutOfStep, Does.Not.Contain("_connected").And.Not.Contain("code -1").And.Not.Contain("daemon"));
        }

        [Test]
        public async Task After_a_drop_the_settings_go_only_once_a_real_picture_came() {
            // Rig check 2026-11-21 (#2169): the guider can say "camera back" while the camera is still unplugged.
            await using var rig = await AppliedWithoutCameraAsync().ConfigureAwait(false);
            rig.Svc.GuideCameraRetryBackoff = [TimeSpan.FromMinutes(10)];
            await rig.Fake.BroadcastAsync(PhdEvents.EquipmentDisconnected()).ConfigureAwait(false);
            await Until(() => CameraLost(rig) is not null, "the drop").ConfigureAwait(false);
            var asked = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
            rig.Fake.OnRpc("capture_single_frame", _ => { asked.TrySetResult(); return JsonValue.Create(0); });
            rig.CameraAway = false;

            await rig.Fake.BroadcastAsync(PhdEvents.EquipmentReconnected()).ConfigureAwait(false);
            await asked.Task.WaitAsync(TimeSpan.FromSeconds(15)).ConfigureAwait(false);
            await Task.Delay(300).ConfigureAwait(false);
            Assert.That(rig.Count(Pushed), Is.Zero, "the guider's word alone is no camera");

            await rig.Fake.BroadcastAsync(PictureTaken()).ConfigureAwait(false);
            await Until(() => rig.OutOfStep is null, "the mark to go").ConfigureAwait(false);
            Assert.That(rig.Count(Pushed), Is.EqualTo(1));
        }

        [Test]
        public async Task A_live_view_that_waits_for_the_camera_starts_after_the_settings_went() {
            await using var rig = await ConnectedAsync().ConfigureAwait(false);
            rig.Svc.GuideCameraRetryBackoff = [TimeSpan.FromMinutes(10)];
            await rig.Svc.LoopLiveViewAsync(CancellationToken.None).ConfigureAwait(false);
            await rig.Fake.BroadcastAsync(PhdEvents.EquipmentDisconnected()).ConfigureAwait(false);
            await Until(() => rig.Svc.LiveViewWaits, "the live view to wait").ConfigureAwait(false);
            await ApplyWithoutCameraAsync(rig).ConfigureAwait(false);
            rig.CameraAway = false;

            await rig.Fake.BroadcastAsync(PictureTaken()).ConfigureAwait(false);

            await Until(() => rig.Count("loop") == 1, "the live view").ConfigureAwait(false);
            Assert.That(rig.Calls.Where(c => c is Pushed or "loop"), Is.EqualTo(SettingsThenLoop), string.Join(", ", rig.Calls));
        }

        private static readonly string[] SettingsThenLoop = [Pushed, "loop"];

        [Test]
        public async Task A_wrong_selection_is_not_sent_again_by_a_camera_that_comes_back_or_by_a_start() {
            await using var rig = await ConnectedAsync().ConfigureAwait(false);
            rig.Settings.GuiderCamera = "Alpaca Camera"; // names no server
            await Assert.ThatAsync(() => rig.Svc.PushGuiderProfileAsync(null, CancellationToken.None), Throws.TypeOf<GuiderSelectionInvalidException>()).ConfigureAwait(false);
            var reason = rig.OutOfStep;
            var pushesBegun = rig.Fake.ReceivedMethods.Count(m => m == "get_profiles"); // the first thing that a push asks
            rig.Calls.Clear();

            await rig.Fake.BroadcastAsync(PhdEvents.EquipmentReconnected()).ConfigureAwait(false);
            await Task.Delay(500).ConfigureAwait(false);
            await StartRefusedAsync(rig).ConfigureAwait(false);

            Assert.That(rig.OutOfStep, Is.Not.Null.And.EqualTo(reason));
            Assert.That(rig.Calls, Is.Empty);
            Assert.That(rig.Fake.ReceivedMethods.Count(m => m == "get_profiles"), Is.EqualTo(pushesBegun), "a push was begun");
        }

        [Test]
        public async Task A_selection_that_went_wrong_after_the_failed_push_is_refused_and_no_longer_tried() {
            await using var rig = await AppliedWithoutCameraAsync().ConfigureAwait(false);
            rig.CameraAway = false;
            rig.Settings.GuiderCamera = "Alpaca Camera";

            await StartRefusedAsync(rig).ConfigureAwait(false);

            Assert.That(rig.OutOfStep, Does.Contain("names an Alpaca driver but no server"));
            Assert.That(rig.Count(Pushed), Is.Zero);
        }

        [TestCase("Guiding")]
        [TestCase("Calibrating")]
        [TestCase("Paused")]
        [TestCase("LostLock")]
        [TestCase("Looping")]
        [TestCase("polar alignment")]
        [TestCase("dark build")]
        [TestCase("Guiding step")]
        [TestCase("run")]
        public async Task The_camera_that_comes_back_sends_nothing_while_the_guider_is_in_use(string use) {
            await using var rig = await AppliedWithoutCameraAsync().ConfigureAwait(false);
            rig.Svc.PushAgainSecondLook = TimeSpan.Zero;
            using var _ = await UseAsync(rig, use).ConfigureAwait(false);
            rig.CameraAway = false;

            await rig.Fake.BroadcastAsync(PhdEvents.EquipmentReconnected()).ConfigureAwait(false);
            await Task.Delay(700).ConfigureAwait(false);

            Assert.That(rig.Calls, Is.Empty);
            Assert.That(rig.OutOfStep, Is.Not.Null);
        }

        [TestCase("Guiding")]
        [TestCase("polar alignment")]
        [TestCase("dark build")]
        public async Task A_start_sends_nothing_while_something_else_uses_the_guider(string use) {
            await using var rig = await AppliedWithoutCameraAsync().ConfigureAwait(false);
            using var _ = await UseAsync(rig, use).ConfigureAwait(false);
            rig.CameraAway = false;

            await StartRefusedAsync(rig).ConfigureAwait(false);

            Assert.That(rig.Calls, Is.Empty);
        }

        [Test]
        public async Task A_guider_that_still_ends_its_picture_is_looked_at_once_more() {
            await using var rig = await AppliedWithoutCameraAsync().ConfigureAwait(false);
            rig.Svc.PushAgainSecondLook = TimeSpan.FromMilliseconds(100);
            var asked = 0;
            rig.Fake.OnRpc("get_app_state", _ => JsonValue.Create(Interlocked.Increment(ref asked) == 1 ? "Looping" : PhdStopped));
            rig.CameraAway = false;

            await rig.Fake.BroadcastAsync(PhdEvents.EquipmentReconnected()).ConfigureAwait(false);

            await Until(() => rig.OutOfStep is null, "the mark to go").ConfigureAwait(false);
        }

        [Test]
        public async Task With_the_mount_away_the_guiders_echo_of_the_push_does_not_make_ara_push_for_ever() {
            await using var rig = await AppliedWithoutCameraAsync().ConfigureAwait(false);
            rig.CameraAway = false;
            rig.MountAway = true;
            // Each push connects the camera, which the guider reports, and then fails on the mount.
            rig.OnConnecting = () => _ = Task.Run(async () => {
                await Task.Delay(150).ConfigureAwait(false); // after the push has failed
                await rig.Fake.BroadcastAsync(PhdEvents.EquipmentReconnected()).ConfigureAwait(false);
            });

            await rig.Fake.BroadcastAsync(PhdEvents.EquipmentReconnected()).ConfigureAwait(false);
            await Until(() => rig.Count("connect") > 0, "the push").ConfigureAwait(false);
            await Task.Delay(1000).ConfigureAwait(false);

            Assert.That((rig.Count("connect"), rig.OutOfStep is null), Is.EqualTo((1, false)));
        }

        [Test]
        public async Task A_start_beside_the_push_for_the_camera_waits_for_it_and_sends_no_second_one() {
            await using var rig = await AppliedWithoutCameraAsync().ConfigureAwait(false);
            rig.CameraAway = false;
            using var go = new ManualResetEventSlim();
            rig.OnConnecting = () => go.Wait(TimeSpan.FromSeconds(10));
            await rig.Fake.BroadcastAsync(PhdEvents.EquipmentReconnected()).ConfigureAwait(false);
            await Until(() => rig.Count("connect") == 1, "the push").ConfigureAwait(false);

            var start = StartQuietlyAsync(rig);
            await Task.Delay(300).ConfigureAwait(false);
            Assert.That(rig.Count("guide"), Is.Zero, "the settings are still under way");
            go.Set();
            await start.ConfigureAwait(false);

            Assert.That((rig.Count(Pushed), rig.Count("guide")), Is.EqualTo((1, 1)));
        }

        [Test]
        public async Task A_stop_while_a_start_waits_for_the_settings_ends_the_start() {
            await using var rig = await AppliedWithoutCameraAsync().ConfigureAwait(false);
            rig.CameraAway = false;
            using var go = new ManualResetEventSlim();
            rig.OnConnecting = () => go.Wait(TimeSpan.FromSeconds(10));
            var start = StartQuietlyAsync(rig);
            await Until(() => rig.Count("connect") == 1, "the push").ConfigureAwait(false);
            Assert.That(rig.Svc.IsStartingGuiding, Is.True, "a Resume waits for it, and a stop of the mount ends it");
            var ended = rig.Svc.RequireConnectedGuider().StartsEnded;

            await rig.Svc.StopGuidingAsync(idempotencyKey: null, CancellationToken.None).ConfigureAwait(false);
            await Until(() => rig.Svc.RequireConnectedGuider().StartsEnded > ended, "the stop").ConfigureAwait(false);
            go.Set();
            await start.ConfigureAwait(false);

            Assert.That((rig.Count("guide"), rig.OutOfStep), Is.EqualTo((0, (string?)null)), "the settings went, and guiding stays off");
        }

        [Test]
        public async Task A_plans_stop_of_guiding_ends_a_start_that_waits_for_the_settings() {
            await using var rig = await AppliedWithoutCameraAsync().ConfigureAwait(false);
            rig.CameraAway = false;
            using var go = new ManualResetEventSlim();
            rig.OnConnecting = () => go.Wait(TimeSpan.FromSeconds(10));
            var start = StartQuietlyAsync(rig);
            await Until(() => rig.Count("connect") == 1, "the push").ConfigureAwait(false);

            await rig.Svc.StopGuidingAsync(CancellationToken.None).ConfigureAwait(false);
            go.Set();
            await start.ConfigureAwait(false);

            Assert.That(rig.Count("guide"), Is.Zero);
        }

        [Test]
        public async Task A_cancelled_start_returns_at_once_and_the_push_still_ends_well() {
            await using var rig = await AppliedWithoutCameraAsync().ConfigureAwait(false);
            rig.CameraAway = false;
            using var go = new ManualResetEventSlim();
            rig.OnConnecting = () => go.Wait(TimeSpan.FromSeconds(10));
            using var cts = new CancellationTokenSource();
            var start = rig.Svc.StartGuidingAsync(false, null!, cts.Token);
            await Until(() => rig.Count("connect") == 1, "the push").ConfigureAwait(false);

            await cts.CancelAsync().ConfigureAwait(false);
            await Assert.ThatAsync(() => start.WaitAsync(TimeSpan.FromSeconds(3)), Throws.InstanceOf<OperationCanceledException>()).ConfigureAwait(false);
            go.Set();

            await Until(() => rig.OutOfStep is null, "the push to end").ConfigureAwait(false);
            Assert.That(rig.Count("guide"), Is.Zero);
        }

        [Test]
        public async Task A_profile_switched_meanwhile_is_the_one_that_is_sent() {
            await using var rig = await AppliedWithoutCameraAsync().ConfigureAwait(false);
            rig.CameraAway = false;
            rig.ActiveProfile = "Rig B";
            rig.Settings.GuiderCamera = CameraB;

            await StartQuietlyAsync(rig).ConfigureAwait(false);

            Assert.That((rig.SelectedTwin, rig.HeldCamera, rig.Count("guide")), Is.EqualTo(("Rig B", CameraB, 1)));
        }

        [Test]
        public async Task A_profile_switched_during_the_push_is_not_taken_for_the_one_that_was_sent() {
            await using var rig = await AppliedWithoutCameraAsync().ConfigureAwait(false);
            rig.CameraAway = false;
            rig.OnConnecting = () => rig.ActiveProfile = "Rig B";

            await StartRefusedAsync(rig).ConfigureAwait(false);

            Assert.That((rig.SelectedTwin, rig.Count("guide")), Is.EqualTo(("Rig A", 0)));
        }

        [Test]
        public async Task A_guider_that_keeps_another_profiles_camera_stays_out_of_step() {
            await using var rig = await AppliedWithoutCameraAsync().ConfigureAwait(false);
            rig.CameraAway = false;
            rig.Settings.GuiderCamera = CameraB;
            rig.RefusesCamera = true;

            await StartRefusedAsync(rig).ConfigureAwait(false);

            Assert.That(rig.OutOfStep, Does.StartWith("The Guider did not take this profile's settings."));
        }

        [Test]
        public async Task A_guider_that_keeps_another_profile_selected_stays_out_of_step_and_gets_no_settings() {
            await using var rig = await AppliedWithoutCameraAsync().ConfigureAwait(false);
            rig.CameraAway = false;
            rig.ActiveProfile = "Rig B";
            rig.RefusesTwin = true;

            await StartRefusedAsync(rig).ConfigureAwait(false);

            Assert.That(rig.Count(Pushed), Is.Zero, "they would land in the other profile");
        }

        [Test]
        public async Task A_push_that_fails_after_its_guider_was_let_go_says_nothing_about_the_next_connection() {
            await using var rig = await ConnectedAsync().ConfigureAwait(false);
            rig.CameraAway = true;
            rig.Connected = false;
            var connecting = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
            using var letGo = new ManualResetEventSlim();
            rig.OnConnecting = () => {
                connecting.TrySetResult();
                letGo.Wait(TimeSpan.FromSeconds(15));
            };
            var push = rig.Svc.PushGuiderProfileAsync(null, CancellationToken.None);
            await connecting.Task.WaitAsync(TimeSpan.FromSeconds(15)).ConfigureAwait(false);

            await rig.Svc.DisconnectAsync(null, CancellationToken.None).ConfigureAwait(false);
            letGo.Set();
            await Assert.ThatAsync(() => push, Throws.Exception).ConfigureAwait(false);

            Assert.That(rig.Svc.OutOfStepReason, Is.Null, "the push was for the connection before");
            rig.OnConnecting = null;
            rig.CameraAway = false;
            await rig.Svc.ConnectAsync(new GuiderConnectRequestDto("127.0.0.1", rig.Fake.Port), idempotencyKey: null, CancellationToken.None).ConfigureAwait(false);
            await Until(() => rig.Svc.GetReading().Connected && rig.Svc.ReconcileTask.IsCompleted, "the guider to connect again").ConfigureAwait(false);
            var pushes = rig.Count(Pushed);
            await StartQuietlyAsync(rig).ConfigureAwait(false);
            Assert.That((rig.OutOfStep, rig.Count("guide"), rig.Count(Pushed)), Is.EqualTo(((string?)null, 1, pushes)), "it guides, and no push is owed");
        }

        private static async Task StartRefusedAsync(Rig rig) {
            await Assert.ThatAsync(() => rig.Svc.StartGuidingAsync(false, null!, CancellationToken.None), Throws.InstanceOf<EquipmentRefusedException>()).ConfigureAwait(false);
            Assert.That(rig.Count("guide"), Is.Zero);
        }

        private static string? CameraLost(Rig rig) => rig.Svc.GetAsync(CancellationToken.None).Result?.Runtime.GuideCameraLost;

        private static JsonObject PictureTaken() => new() {
            ["Event"] = "SingleFrameComplete", ["Timestamp"] = 0.0, ["Host"] = "fake-guider", ["Inst"] = 1, ["Success"] = true,
        };

        /// <summary>Put the guider in use, by its own state or by a routine; what it returns ends a routine's hold.</summary>
        private static async Task<IDisposable?> UseAsync(Rig rig, string use) {
            switch (use) {
                case "polar alignment":
                    await rig.Svc.Custody.TakeAsync(CameraUse.PolarAlign, rig.Svc, _ => Task.CompletedTask, CancellationToken.None).ConfigureAwait(false);
                    break;
                case "dark build":
                    return rig.Svc.ClaimDarkBuild();
                case "Guiding step":
                    rig.Svc.Occupancy = () => HeldBy.Mount(RigOccupancy.GuidingStep);
                    break;
                case "run":
                    rig.Svc.ActiveRunSession = () => Guid.NewGuid();
                    break;
                default:
                    rig.State = use;
                    break;
            }
            return null;
        }
    }
}
