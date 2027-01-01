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
using OpenAstroAra.Equipment.Equipment.MyGuider.PHD2;
using OpenAstroAra.Server.Contracts;
using OpenAstroAra.Server.Services;
using OpenAstroAra.TestHarness.Guider;
using System;
using System.Collections.Concurrent;
using System.Linq;
using System.Text.Json.Nodes;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Test {

    /// <summary>
    /// #1364 item 1 — the live guide-camera view against the bench's <see cref="FakeGuider"/>: the
    /// real <see cref="GuiderService"/> / <c>PHD2Guider</c> over the loopback PHD2 wire protocol, so the
    /// RPC payloads and the connected read path are pinned, not only the disconnected contract.
    /// </summary>
    [TestFixture]
    [Category("IO")] // #1265 — loopback sockets: not part of the quick unit run
    [Category("bench")]
    public class GuiderLiveFakeIntegrationTest {

        private static readonly string[] NorthThenAuto = ["North", "Auto"];

        private sealed class NoFrames : IPolarAlignFrameFetcher {
            public Task FetchAsync(string host, int rpcPort, string filename, string destinationPath, CancellationToken ct) => Task.CompletedTask;
            public Task<byte[]> FetchLiveFrameJpegAsync(string host, int rpcPort, CancellationToken ct) => throw new System.Net.Http.HttpRequestException("404");
        }

        /// <summary>A guider whose HTTP side is wedged: the fetcher's own 20 s HttpClient timeout surfaces
        /// as a TaskCanceledException while the request's token is still live.</summary>
        private sealed class TimingOutFrames : IPolarAlignFrameFetcher {
            public Task FetchAsync(string host, int rpcPort, string filename, string destinationPath, CancellationToken ct) => Task.CompletedTask;
            public Task<byte[]> FetchLiveFrameJpegAsync(string host, int rpcPort, CancellationToken ct) => throw new TaskCanceledException("HttpClient.Timeout");
        }

        private static async Task<(FakeGuider Fake, GuiderService Svc)> ConnectedAsync(Action<FakeGuider>? setup = null,
                InMemoryProfileStore? store = null, StoreBackedProfileService? profiles = null, Func<Guid?>? activeProfile = null) {
            var fake = FakeGuider.Start();
            fake.SetOnConnectEvents(PhdEvents.Version(subver: "openastroara-fake"), PhdEvents.AppState("Stopped"));
            fake.OnRpc("get_pixel_scale", JsonValue.Create(1.5));
            fake.OnRpc("get_profile", _ => new JsonObject { ["id"] = 1, ["name"] = "My Equipment" });
            fake.OnRpc("get_profiles", _ => new JsonArray(new JsonObject { ["id"] = 1, ["name"] = "My Equipment" }));
            fake.OnRpc("create_profile", _ => new JsonObject { ["id"] = 5, ["name"] = "Ara", ["selected"] = true });
            fake.OnRpc("get_connected", JsonValue.Create(true));
            setup?.Invoke(fake);
            var svc = new GuiderService(profiles is null ? new HeadlessProfileService() : profiles,
                new GuiderRecoveryCoordinator(Mock.Of<IGuiderProcessSupervisor>(), Mock.Of<INotificationService>(),
                    Mock.Of<IDiagnosticsService>(), NullLogger<GuiderRecoveryCoordinator>.Instance),
                NullLogger<GuiderService>.Instance, Mock.Of<IGuiderProcessSupervisor>(), profileStore: store, activeProfileIdResolver: activeProfile);
            await svc.ConnectAsync(new GuiderConnectRequestDto("127.0.0.1", fake.Port), idempotencyKey: null, CancellationToken.None)
                .ConfigureAwait(false);
            Assert.That(await WaitUntilAsync(() => svc.ConnectedGuiderOrNull()?.PixelScale > 0).ConfigureAwait(false), Is.True, "precondition: connected");
            return (fake, svc);
        }

        private static void LiveRpcs(FakeGuider fake) {
            fake.OnRpc("get_camera_frame_size", _ => new JsonArray(1280, 960));
            fake.OnRpc("get_lock_position", _ => new JsonArray(640.123, 480.456));
            fake.OnRpc("get_search_region", JsonValue.Create(15));
            fake.OnRpc("get_guider_options", _ => new JsonObject { ["multistar_enabled"] = true, ["FastRecenter"] = true });
            fake.OnRpc("get_star_centroids", _ => new JsonArray(
                new JsonObject { ["x"] = 640.12345, ["y"] = 480.45678, ["snr"] = 42.0, ["mass"] = 12000.0, ["hfd"] = 2.1 },
                new JsonObject { ["x"] = 100.009, ["y"] = 200.0, ["snr"] = 11.0 },
                new JsonObject { ["y"] = 5.0 })); // no x: dropped
        }

        [Test]
        public async Task On_connect_unset_guide_optics_are_read_and_kept_in_the_profile() {
            // The rig: the profile leaves the guide focal length and pixel size at 0; the guider's camera
            // reports 3.75 µm over AlpacaBridge and the guider works at 1.5″/px here, so the guide scope is
            // 206.265 × 3.75 / 1.5 = 515.66 mm, kept as 516 (whole mm, as the profile holds it). Both are kept in the profile, which polar alignment reads.
            var store = new InMemoryProfileStore();
            using var profiles = new StoreBackedProfileService(store);
            var (fake, svc) = await ConnectedAsync(f => {
                f.OnRpc("get_current_equipment", _ => new JsonObject {
                    ["camera"] = new JsonObject { ["name"] = "Alpaca Camera [127.0.0.1:6800/0] - ZWO ASI120MM Mini (ZWO ASI Camera Driver)", ["connected"] = true },
                });
                f.OnRpc("get_alpaca_camera_pixelsize", _ => new JsonObject { ["pixel_size"] = 3.75 });
            }, store, profiles).ConfigureAwait(false);
            await using var _ = fake;
            using var __ = svc;
            Assert.That(await WaitUntilAsync(() => store.GetPhd2Settings().GuideFocalLength > 0).ConfigureAwait(false), Is.True,
                "the optics were kept");
            var phd2 = store.GetPhd2Settings();
            Assert.That(phd2.GuidePixelSize, Is.EqualTo(3.75).Within(1e-9));
            Assert.That(phd2.GuideFocalLength, Is.EqualTo(516));
        }

        [Test]
        public async Task A_binned_guide_camera_still_gives_the_scopes_focal_length() {
            // PR #1486 review: the guider's pixel scale includes its binning. Binned 2x, the same 516 mm
            // scope works at 3.0″/px, and dividing by the unbinned 3.75 µm alone gave 258 mm.
            var store = new InMemoryProfileStore();
            using var profiles = new StoreBackedProfileService(store);
            var (fake, svc) = await ConnectedAsync(f => {
                f.OnRpc("get_pixel_scale", JsonValue.Create(3.0));
                f.OnRpc("get_camera_binning", JsonValue.Create(2));
                f.OnRpc("get_current_equipment", _ => new JsonObject {
                    ["camera"] = new JsonObject { ["name"] = "Alpaca Camera [127.0.0.1:6800/0] - ZWO ASI174MM Mini (ZWO ASI Camera Driver)", ["connected"] = true },
                });
                f.OnRpc("get_alpaca_camera_pixelsize", _ => new JsonObject { ["pixel_size"] = 3.75 });
            }, store, profiles).ConfigureAwait(false);
            await using var _ = fake;
            using var __ = svc;
            Assert.That(await WaitUntilAsync(() => store.GetPhd2Settings().GuideFocalLength > 0).ConfigureAwait(false), Is.True,
                "the optics were kept");
            Assert.That(store.GetPhd2Settings().GuideFocalLength, Is.EqualTo(516),
                "TryGetGuideOpticsAsync unbins the scale, so polar alignment's own fallback gets it right too");
        }

        [Test]
        public async Task Guide_optics_already_in_the_profile_are_left_as_they_are() {
            var store = new InMemoryProfileStore();
            store.PutPhd2Settings(store.GetPhd2Settings() with { GuideFocalLength = 240, GuidePixelSize = 2.9 });
            using var profiles = new StoreBackedProfileService(store);
            var (fake, svc) = await ConnectedAsync(f => {
                f.OnRpc("get_current_equipment", _ => new JsonObject {
                    ["camera"] = new JsonObject { ["name"] = "Alpaca Camera [127.0.0.1:6800/0] - X", ["connected"] = true },
                });
                f.OnRpc("get_alpaca_camera_pixelsize", _ => new JsonObject { ["pixel_size"] = 3.75 });
            }, store, profiles).ConfigureAwait(false);
            await using var _ = fake;
            using var __ = svc;
            await Task.Delay(300).ConfigureAwait(false);
            var phd2 = store.GetPhd2Settings();
            Assert.That((phd2.GuideFocalLength, phd2.GuidePixelSize), Is.EqualTo((240, 2.9)));
        }

        [Test]
        public async Task The_guide_camera_name_comes_from_the_guiders_current_equipment() {
            var (fake, svc) = await ConnectedAsync(f => f.OnRpc("get_current_equipment", _ => new JsonObject {
                ["camera"] = new JsonObject { ["name"] = "ZWO ASI120MM Mini", ["connected"] = true },
            })).ConfigureAwait(false);
            await using var _ = fake;
            using var __ = svc;
            Assert.That(await svc.TryGetGuideCameraNameAsync(CancellationToken.None).ConfigureAwait(false), Is.EqualTo("ZWO ASI120MM Mini"));
        }

        [Test]
        public async Task A_guide_camera_the_guider_has_not_opened_has_no_name() {
            var (fake, svc) = await ConnectedAsync(f => f.OnRpc("get_current_equipment", _ => new JsonObject {
                ["camera"] = new JsonObject { ["name"] = "ZWO ASI120MM Mini", ["connected"] = false },
            })).ConfigureAwait(false);
            await using var _ = fake;
            using var __ = svc;
            Assert.That(await svc.TryGetGuideCameraNameAsync(CancellationToken.None).ConfigureAwait(false), Is.Null);
        }

        [Test]
        public async Task The_connected_view_reads_every_field_and_rounds_the_positions() {
            var (fake, svc) = await ConnectedAsync(LiveRpcs).ConfigureAwait(false);
            await using var _ = fake;
            using var __ = svc;
            await fake.BroadcastAsync(PhdEvents.AppState("Looping")).ConfigureAwait(false);
            var step = PhdEvents.GuideStep(0.1, -0.2);
            step["SNR"] = 38.5;
            step["StarMass"] = 11500.0;
            await fake.BroadcastAsync(step).ConfigureAwait(false);
            Assert.That(await WaitUntilAsync(() => svc.LatestStarStats.Snr is not null).ConfigureAwait(false), Is.True,
                "the guide step's SNR and mass feed the view");
            // GuideStep folds the guider into Guiding: the star stats are reported while it guides.
            Assert.That(await WaitUntilAsync(() => svc.ConnectedGuiderOrNull()?.AppState?.State == "Guiding").ConfigureAwait(false), Is.True);

            var view = await new GuiderLiveService(svc, new NoFrames()).GetAsync(CancellationToken.None).ConfigureAwait(false);

            Assert.That(view.Connected, Is.True);
            Assert.That(view.AppState, Is.EqualTo("Guiding"));
            Assert.That(view.HasFrame, Is.True, "anything but Stopped has a picture");
            Assert.That((view.FrameWidth, view.FrameHeight), Is.EqualTo((1280, 960)));
            Assert.That((view.LockX, view.LockY), Is.EqualTo((640.12, 480.46)));
            Assert.That(view.SearchRegion, Is.EqualTo(15));
            Assert.That(view.MultiStarEnabled, Is.True);
            Assert.That(view.Snr, Is.EqualTo(38.5));
            Assert.That(view.StarMass, Is.EqualTo(11500));
            Assert.That(view.Stars.Select(s => (s.X, s.Y)), Is.EqualTo(new[] { (640.12, 480.46), (100.01, 200.0) }),
                "rounded to 0.01 px; a centroid without x is dropped");
            Assert.That(view.Stars[0].Hfd, Is.EqualTo(2.1));

            // Looping again: the last guide frame's stats no longer describe anything.
            await fake.BroadcastAsync(PhdEvents.AppState("Looping")).ConfigureAwait(false);
            Assert.That(await WaitUntilAsync(() => svc.ConnectedGuiderOrNull()?.AppState?.State == "Looping").ConfigureAwait(false), Is.True);
            var looping = await new GuiderLiveService(svc, new NoFrames()).GetAsync(CancellationToken.None).ConfigureAwait(false);
            Assert.That((looping.Snr, looping.StarMass), Is.EqualTo(((double?)null, (double?)null)));
        }

        [Test]
        public async Task A_star_chosen_while_looping_reads_selected_with_its_own_snr_until_the_star_is_lost_or_deselected() {
            // #1364 tap item (2026-10-18): the client's lock box moved but the status stayed "Looping" and
            // no SNR showed, because every LoopingExposures frame overwrote the state and the SNR was
            // gated on Guiding.
            var (fake, svc) = await ConnectedAsync(LiveRpcs).ConfigureAwait(false);
            await using var _ = fake;
            using var __ = svc;
            await fake.BroadcastAsync(PhdEvents.AppState("Looping")).ConfigureAwait(false);
            await fake.BroadcastAsync(new JsonObject { ["Event"] = "StarSelected", ["X"] = 640.1, ["Y"] = 480.5 }).ConfigureAwait(false);
            Assert.That(await WaitUntilAsync(() => svc.ConnectedGuiderOrNull()?.AppState?.State == "Selected").ConfigureAwait(false), Is.True);
            await fake.BroadcastAsync(new JsonObject { ["Event"] = "LoopingExposures", ["Frame"] = 12 }).ConfigureAwait(false);
            await Task.Delay(100).ConfigureAwait(false);
            Assert.That(svc.ConnectedGuiderOrNull()?.AppState?.State, Is.EqualTo("Selected"), "the next frame keeps the chosen star");

            var view = await new GuiderLiveService(svc, new NoFrames()).GetAsync(CancellationToken.None).ConfigureAwait(false);
            Assert.That(view.AppState, Is.EqualTo("Selected"));
            Assert.That((view.Snr, view.StarMass), Is.EqualTo(((double?)42.0, (double?)12000.0)), "the centroid under the lock position");

            await fake.BroadcastAsync(new JsonObject { ["Event"] = "StarLost", ["Status"] = "low SNR" }).ConfigureAwait(false);
            Assert.That(await WaitUntilAsync(() => svc.ConnectedGuiderOrNull()?.AppState?.State == "LostLock").ConfigureAwait(false), Is.True);
            await fake.BroadcastAsync(new JsonObject { ["Event"] = "LoopingExposures", ["Frame"] = 13 }).ConfigureAwait(false);
            Assert.That(await WaitUntilAsync(() => svc.ConnectedGuiderOrNull()?.AppState?.State == "Looping").ConfigureAwait(false), Is.True, "lost: plain looping again");

            await fake.BroadcastAsync(new JsonObject { ["Event"] = "StarSelected", ["X"] = 640.1, ["Y"] = 480.5 }).ConfigureAwait(false);
            Assert.That(await WaitUntilAsync(() => svc.ConnectedGuiderOrNull()?.AppState?.State == "Selected").ConfigureAwait(false), Is.True);
            fake.OnRpc("deselect_star", JsonValue.Create(0));
            await svc.ConnectedGuiderOrNull()!.DeselectStarAsync(CancellationToken.None).ConfigureAwait(false);
            Assert.That(svc.ConnectedGuiderOrNull()?.AppState?.State, Is.EqualTo("Looping"), "deselect sends no event; the state follows the RPC");
            await fake.BroadcastAsync(new JsonObject { ["Event"] = "LoopingExposures", ["Frame"] = 14 }).ConfigureAwait(false);
            await Task.Delay(100).ConfigureAwait(false);
            Assert.That(svc.ConnectedGuiderOrNull()?.AppState?.State, Is.EqualTo("Looping"), "the flag is cleared too: the next frame stays Looping");

            // A StarSelected mid-guiding (PHD2 re-picks on a dither) does not turn a guided run into "star selected".
            await fake.BroadcastAsync(PhdEvents.GuideStep(0.1, -0.2)).ConfigureAwait(false);
            Assert.That(await WaitUntilAsync(() => svc.ConnectedGuiderOrNull()?.AppState?.State == "Guiding").ConfigureAwait(false), Is.True);
            await fake.BroadcastAsync(new JsonObject { ["Event"] = "StarSelected", ["X"] = 640.1, ["Y"] = 480.5 }).ConfigureAwait(false);
            await Task.Delay(100).ConfigureAwait(false);
            Assert.That(svc.ConnectedGuiderOrNull()?.AppState?.State, Is.EqualTo("Guiding"), "StarSelected only applies from a looping state");
        }

        [Test]
        public async Task The_selected_flag_follows_an_app_state_of_selected_a_stopped_loop_and_a_guide_step() {
            // Review bot: the three transitions the description names, each pinned by the next
            // LoopingExposures frame, which is the only event that reads the flag.
            var (fake, svc) = await ConnectedAsync(LiveRpcs).ConfigureAwait(false);
            await using var _ = fake;
            using var __ = svc;
            string? State() => svc.ConnectedGuiderOrNull()?.AppState?.State;
            async Task LoopFrame(int n) => await fake.BroadcastAsync(new JsonObject { ["Event"] = "LoopingExposures", ["Frame"] = n }).ConfigureAwait(false);

            // Connected while the guider already loops with a star chosen: the first word is AppState Selected.
            await fake.BroadcastAsync(PhdEvents.AppState("Selected")).ConfigureAwait(false);
            Assert.That(await WaitUntilAsync(() => State() == "Selected").ConfigureAwait(false), Is.True);
            await LoopFrame(1);
            await Task.Delay(100).ConfigureAwait(false);
            Assert.That(State(), Is.EqualTo("Selected"), "an AppState of Selected sets the flag");

            // The loop stops and starts again: the chosen star is gone with it.
            await fake.BroadcastAsync(new JsonObject { ["Event"] = "LoopingExposuresStopped" }).ConfigureAwait(false);
            Assert.That(await WaitUntilAsync(() => State() == "Stopped").ConfigureAwait(false), Is.True);
            await LoopFrame(2);
            Assert.That(await WaitUntilAsync(() => State() == "Looping").ConfigureAwait(false), Is.True, "LoopingExposuresStopped clears the flag");

            // Chosen again, then guiding: a guide step ends the looping-with-a-star phase.
            await fake.BroadcastAsync(new JsonObject { ["Event"] = "StarSelected", ["X"] = 640.1, ["Y"] = 480.5 }).ConfigureAwait(false);
            Assert.That(await WaitUntilAsync(() => State() == "Selected").ConfigureAwait(false), Is.True);
            await fake.BroadcastAsync(PhdEvents.GuideStep(0.1, -0.2)).ConfigureAwait(false);
            Assert.That(await WaitUntilAsync(() => State() == "Guiding").ConfigureAwait(false), Is.True);
            await LoopFrame(3);
            Assert.That(await WaitUntilAsync(() => State() == "Looping").ConfigureAwait(false), Is.True, "a guide step clears the flag: a later loop frame is plain looping");

            // A deselect on the guider's own page: LockPositionLost and no StarLost.
            await fake.BroadcastAsync(new JsonObject { ["Event"] = "StarSelected", ["X"] = 640.1, ["Y"] = 480.5 }).ConfigureAwait(false);
            Assert.That(await WaitUntilAsync(() => State() == "Selected").ConfigureAwait(false), Is.True);
            await fake.BroadcastAsync(new JsonObject { ["Event"] = "LockPositionLost" }).ConfigureAwait(false);
            Assert.That(await WaitUntilAsync(() => State() == "LostLock").ConfigureAwait(false), Is.True);
            await LoopFrame(4);
            Assert.That(await WaitUntilAsync(() => State() == "Looping").ConfigureAwait(false), Is.True, "LockPositionLost clears the flag");
        }

        [Test]
        public async Task Multi_star_falls_back_to_the_profile_setup_when_guider_options_lack_it() {
            // openastro-guider 2.1.0's get_guider_options has no multistar_enabled; the flag is in
            // get_profile_setup. Without the fallback the dialog's Multi-star chip never showed.
            var (fake, svc) = await ConnectedAsync(f => {
                LiveRpcs(f);
                f.OnRpc("get_guider_options", _ => new JsonObject { ["FastRecenter"] = true, ["TolerateJumps"] = false });
                f.OnRpc("get_profile_setup", _ => new JsonObject { ["multistar_enabled"] = true, ["dither_scale"] = 1.0 });
            }).ConfigureAwait(false);
            await using var _ = fake;
            using var __ = svc;
            await fake.BroadcastAsync(PhdEvents.AppState("Looping")).ConfigureAwait(false);
            var view = await new GuiderLiveService(svc, new NoFrames()).GetAsync(CancellationToken.None).ConfigureAwait(false);
            Assert.That(view.MultiStarEnabled, Is.True);

            fake.OnRpc("get_profile_setup", _ => new JsonObject { ["dither_scale"] = 1.0 });
            var unknown = await new GuiderLiveService(svc, new NoFrames()).GetAsync(CancellationToken.None).ConfigureAwait(false);
            Assert.That(unknown.MultiStarEnabled, Is.Null, "neither answer carries it: unknown, never a guess");
        }

        private sealed class RecordingSink : OpenAstroAra.Core.Utility.Notification.INotifierSink {
            public readonly ConcurrentQueue<string> Messages = new();
            public void Notify(bool isError, string? header, string message) => Messages.Enqueue(message);
        }

        [Test]
        public async Task Refused_live_reads_raise_no_notification() {
            using var turn = await NotifierTurn.TakeAsync().ConfigureAwait(false); // Notifier.Use is process-global
            var (fake, svc) = await ConnectedAsync(f => {
                f.OnRpc("get_camera_frame_size", _ => throw new InvalidOperationException("camera not connected (live view)"));
                f.OnRpc("get_star_centroids", _ => throw new InvalidOperationException("no image available (live view)"));
                f.OnRpc("get_lock_position", _ => throw new InvalidOperationException("no lock position (live view)"));
                f.OnRpc("get_search_region", _ => throw new InvalidOperationException("no search region (live view)"));
                f.OnRpc("get_guider_options", _ => throw new InvalidOperationException("no options (live view)"));
            }).ConfigureAwait(false);
            await using var _ = fake;
            using var __ = svc;
            var sink = new RecordingSink();
            var previous = OpenAstroAra.Core.Utility.Notification.Notifier.Current;
            OpenAstroAra.Core.Utility.Notification.Notifier.Use(sink);
            try {
                var view = await new GuiderLiveService(svc, new NoFrames()).GetAsync(CancellationToken.None).ConfigureAwait(false);
                Assert.That(view.Connected, Is.True);
                Assert.That((view.FrameWidth, view.LockX, view.SearchRegion, view.MultiStarEnabled), Is.EqualTo(((int?)null, (double?)null, (int?)null, (bool?)null)));
                Assert.That(sink.Messages.Where(m => m.Contains("(live view)", StringComparison.Ordinal)), Is.Empty,
                    "an expected refusal while the dialog polls must not post an inbox Error");
            } finally {
                OpenAstroAra.Core.Utility.Notification.Notifier.Use(previous);
            }
        }

        [Test]
        public async Task The_calibration_view_reads_the_stored_calibration_and_judges_it() {
            // #1364 item 2 — get_calibration_data over the wire: rates px/s, angles degrees.
            var (fake, svc) = await ConnectedAsync(f => f.OnRpc("get_calibration_data", _ => new JsonObject {
                ["calibrated"] = true, ["xAngle"] = 172.4, ["yAngle"] = 84.1, ["xRate"] = 12.1, ["yRate"] = 11.6,
                ["xParity"] = "+", ["yParity"] = "-", ["declination"] = 44.2,
            })).ConfigureAwait(false);
            await using var _ = fake;
            using var __ = svc;
            var view = await new GuiderLiveService(svc, new NoFrames()).GetCalibrationAsync(CancellationToken.None).ConfigureAwait(false);
            Assert.That(view.Connected, Is.True);
            Assert.That(view.RunState, Is.EqualTo("none"), "no calibration ran this session");
            Assert.That(view.Data, Is.Not.Null);
            Assert.That(view.Data!.Calibrated, Is.True);
            Assert.That((view.Data.XAngleDeg, view.Data.YAngleDeg, view.Data.DeclinationDeg), Is.EqualTo(((double?)172.4, (double?)84.1, (double?)44.2)));
            Assert.That(view.Data.OrthogonalityErrorDeg, Is.EqualTo(1.7));
            Assert.That(view.Verdict, Is.EqualTo("good"));
        }

        private static readonly string[] ExposureAndMinMoveRa = ["exposure", "min_move_ra"];

        [Test]
        public async Task Guiding_assistant_start_status_apply_over_the_wire_and_refusals() {
            // #1364 item 4 — openastro-guider #83's four methods through the daemon.
            var received = new ConcurrentQueue<(string Method, JsonNode? Params)>();
            var refuseStart = false;
            var (fake, svc) = await ConnectedAsync(f => {
                f.OnRpc("guiding_assistant_start", req => {
                    received.Enqueue(("start", req["params"]?.DeepClone()));
                    if (refuseStart) {
                        throw new InvalidOperationException("no star selected - start looping and select a star first");
                    }
                    return new JsonObject { ["state"] = "measuring", ["duration_s"] = 90, ["measure_backlash"] = true, ["elapsed_s"] = 0.0, ["samples"] = 0, ["pixel_scale"] = 3.9 };
                });
                f.OnRpc("guiding_assistant_get_status", _ => new JsonObject {
                    ["state"] = "done", ["duration_s"] = 90, ["measure_backlash"] = true, ["elapsed_s"] = 91.0, ["samples"] = 45, ["pixel_scale"] = 3.9,
                    ["ra_drift_px_min"] = 0.5, ["dec_drift_px_min"] = -0.8, ["ra_rms_px"] = 0.3, ["dec_rms_px"] = 0.2, ["high_freq_rms_px"] = 0.15,
                    ["polar_align_error_arcmin"] = 3.1, ["polar_align_error_is_lower_bound"] = true,
                    ["recommendations"] = new JsonObject { ["min_move_ra_px"] = 0.15, ["min_move_dec_px"] = 0.15, ["min_move_seeing_based"] = true, ["exposure_s"] = 2.0, ["exposure_max_s"] = 3.0, ["messages"] = new JsonArray() },
                });
                f.OnRpc("guiding_assistant_stop", _ => new JsonObject { ["state"] = "done", ["elapsed_s"] = 30.0, ["samples"] = 15 });
                f.OnRpc("guiding_assistant_apply", req => {
                    received.Enqueue(("apply", req["params"]?.DeepClone()));
                    return new JsonObject { ["applied"] = new JsonArray("exposure", "min_move_ra") };
                });
            }).ConfigureAwait(false);
            await using var _ = fake;
            using var __ = svc;
            var live = new GuiderLiveService(svc, new NoFrames());

            var started = await live.StartGuidingAssistantAsync(90, measureBacklash: true, CancellationToken.None).ConfigureAwait(false);
            Assert.That((started.Connected, started.State, started.DurationSec, started.MeasureBacklash), Is.EqualTo((true, "measuring", 90.0, true)));
            Assert.That(received.TryDequeue(out var start), Is.True);
            Assert.That(start.Params!.ToJsonString(), Is.EqualTo("{\"duration_s\":90.0,\"measure_backlash\":true}"), "named params, the guider's snake_case");

            var status = await live.GetGuidingAssistantAsync(CancellationToken.None).ConfigureAwait(false);
            Assert.That((status.State, status.Samples, status.PolarAlignErrorArcmin, status.PolarAlignErrorIsLowerBound), Is.EqualTo(("done", 45, 3.1, true)));
            Assert.That(status.Recommendations?.ExposureSec, Is.EqualTo(2.0));

            var stopped = await live.StopGuidingAssistantAsync(CancellationToken.None).ConfigureAwait(false);
            Assert.That((stopped.State, stopped.Samples), Is.EqualTo(("done", 15)));

            var applied = await live.ApplyGuidingAssistantAsync(ExposureAndMinMoveRa, CancellationToken.None).ConfigureAwait(false);
            Assert.That(applied, Is.EqualTo(ExposureAndMinMoveRa));
            Assert.That(received.TryDequeue(out var apply), Is.True);
            Assert.That(apply.Params!.ToJsonString(), Is.EqualTo("{\"which\":[\"exposure\",\"min_move_ra\"]}"));

            // The default duration is the guider's: no duration_s on the wire.
            await live.StartGuidingAssistantAsync(null, measureBacklash: false, CancellationToken.None).ConfigureAwait(false);
            Assert.That(received.TryDequeue(out var defaults), Is.True);
            Assert.That(defaults.Params!.ToJsonString(), Is.EqualTo("{\"measure_backlash\":false}"));

            refuseStart = true;
            var refused = await OpenAstroAra.Server.Endpoints.EquipmentEndpoints.GuiderLiveResultAsync(
                () => live.StartGuidingAssistantAsync(null, false, CancellationToken.None)).ConfigureAwait(false);
            Assert.That((refused as Microsoft.AspNetCore.Http.IStatusCodeHttpResult)?.StatusCode, Is.EqualTo(422), "the guider's refusal, in its words");
            var badDuration = await OpenAstroAra.Server.Endpoints.EquipmentEndpoints.GuiderLiveResultAsync(
                () => live.StartGuidingAssistantAsync(5, false, CancellationToken.None)).ConfigureAwait(false);
            Assert.That((badDuration as Microsoft.AspNetCore.Http.IStatusCodeHttpResult)?.StatusCode, Is.EqualTo(400));
            var emptyApply = await OpenAstroAra.Server.Endpoints.EquipmentEndpoints.GuiderLiveResultAsync(
                () => live.ApplyGuidingAssistantAsync(Array.Empty<string>(), CancellationToken.None)).ConfigureAwait(false);
            Assert.That((emptyApply as Microsoft.AspNetCore.Http.IStatusCodeHttpResult)?.StatusCode, Is.EqualTo(400));
        }

        private static readonly string[] DecSetters = { "set_dec_guide_mode", "set_backlash_comp", "set_dither_settings" };
        private static readonly string[] JustDecMode = { "dec_guide_mode" };
        private static readonly string[] DecModeAndRaOnlyDither = { "dec_guide_mode", "dither_ra_only" };
        private static readonly string[] EveryRecommendation = { "exposure", "min_move_ra", "min_move_dec", "dec_backlash", "dec_guide_mode", "dec_algorithm" };

        [Test]
        public async Task An_apply_writes_the_guiders_new_values_into_aras_profile() {
            // #1448 — Apply set North in the guider's profile while Ara kept showing Auto; Ara's next push
            // (Auto was never sent) left North in place and South drift went uncorrected. The values are
            // read back from the guider, so the exposure is the duration it picked, not the recommended range.
            var store = new InMemoryProfileStore();
            store.PutGuiderAdvancedSettings(new GuiderAdvancedSettingsDto(MaxRaDurationMs: 2500));
            using var profiles = new StoreBackedProfileService(store);
            var (fake, svc) = await ConnectedAsync(f => {
                f.OnRpc("guiding_assistant_apply", _ => new JsonObject { ["applied"] = new JsonArray(EveryRecommendation.Select(n => (JsonNode)n).ToArray()) });
                f.OnRpc("get_exposure", JsonValue.Create(2000));
                f.OnRpc("get_algo", req => req["params"]?["axis"]?.GetValue<string>() == "dec" ? JsonValue.Create("Resist Switch") : JsonValue.Create("Hysteresis"));
                f.OnRpc("get_algo_param", req => req["params"]?["axis"]?.GetValue<string>() == "ra" ? JsonValue.Create(0.18) : JsonValue.Create(0.32));
                f.OnRpc("get_dec_guide_mode", JsonValue.Create("North"));
                f.OnRpc("get_backlash_comp", _ => new JsonObject { ["Enabled"] = true, ["PulseWidth"] = 1200, ["Floor"] = 20, ["Ceiling"] = 2400 });
            }, store, profiles).ConfigureAwait(false);
            await using var _ = fake;
            using var __ = svc;
            var live = new GuiderLiveService(svc, new NoFrames());

            var applied = await live.ApplyGuidingAssistantAsync(EveryRecommendation, CancellationToken.None).ConfigureAwait(false);

            Assert.That(applied, Is.EqualTo(EveryRecommendation));
            var phd2 = store.GetPhd2Settings();
            Assert.That((phd2.GuideExposureMs, phd2.MinimumMove, phd2.DecMinimumMove, phd2.DecGuideMode), Is.EqualTo((2000, 0.18, (double?)0.32, "north")));
            var advanced = store.GetGuiderAdvancedSettings();
            Assert.That((advanced.DecAlgorithm, advanced.BacklashEnabled, advanced.BacklashPulseMs, advanced.BacklashFloorMs, advanced.BacklashCeilingMs),
                Is.EqualTo(("Resist Switch", (bool?)true, (int?)1200, (int?)20, (int?)2400)));
            Assert.That(advanced.MaxRaDurationMs, Is.EqualTo(2500), "settings Apply did not touch are kept");
        }

        [Test]
        public async Task An_apply_with_RA_only_dither_sets_it_in_the_guider_and_keeps_it_in_the_profile() {
            // Rig night 2026-12-18: the assistant suggested North for a large Dec backlash. With a one-way Dec mode a
            // dither the "wrong" way cannot be guided back, so Apply also turns on RA-only dither (PHD2's own advice).
            var store = new InMemoryProfileStore();
            using var profiles = new StoreBackedProfileService(store);
            var raOnly = new List<bool>();
            var sentToGuider = new List<string>();
            var (fake, svc) = await ConnectedAsync(f => {
                f.OnRpc("guiding_assistant_apply", req => {
                    lock (sentToGuider) { sentToGuider.AddRange(req["params"]!["which"]!.AsArray().Select(n => n!.GetValue<string>())); }
                    return new JsonObject { ["applied"] = new JsonArray("dec_guide_mode") };
                });
                f.OnRpc("get_dec_guide_mode", JsonValue.Create("North"));
            }, store, profiles).ConfigureAwait(false);
            await using var _ = fake;
            // The fake's port in the profile too: Apply's write-back re-reads the guider settings from the store.
            store.PutPhd2Settings(store.GetPhd2Settings() with { Host = "127.0.0.1", Port = fake.Port });
            fake.OnRpc("set_dither_settings", req => {
                lock (raOnly) { raOnly.Add(req["params"]!["RaOnly"]!.GetValue<bool>()); }
                return JsonValue.Create(0);
            });
            using var __ = svc;
            var live = new GuiderLiveService(svc, new NoFrames());

            var applied = await live.ApplyGuidingAssistantAsync(DecModeAndRaOnlyDither, CancellationToken.None).ConfigureAwait(false);

            Assert.That(applied, Is.EqualTo(DecModeAndRaOnlyDither));
            Assert.That(sentToGuider, Is.EqualTo(JustDecMode), "the guider is asked only for its own suggestions");
            Assert.That(raOnly, Is.EqualTo(new List<bool> { true }), "set_dither_settings RaOnly");
            Assert.That(store.GetGuiderAdvancedSettings().DitherRaOnly, Is.True, "kept for every later push");
            Assert.That(profiles.ActiveProfile.GuiderSettings.DitherRAOnly, Is.True, "and every dither Ara sends asks for RA only");
            Assert.That(store.GetPhd2Settings().DecGuideMode, Is.EqualTo("north"));
        }

        [Test]
        public async Task The_Guiding_steps_Dec_mode_is_Aras_also_when_the_guider_then_refuses_the_dither() {
            var store = new InMemoryProfileStore();
            using var profiles = new StoreBackedProfileService(store);
            var (fake, svc) = await ConnectedAsync(f => {
                store.PutPhd2Settings(store.GetPhd2Settings() with { Host = "127.0.0.1", Port = f.Port });
                f.OnRpc("guiding_assistant_apply", _ => new JsonObject { ["applied"] = new JsonArray("dec_guide_mode") });
                f.OnRpc("get_dec_guide_mode", JsonValue.Create("North"));
            }, store, profiles).ConfigureAwait(false);
            await using var _ = fake;
            using var __ = svc;
            fake.OnRpc("set_dither_settings", _ => throw new InvalidOperationException("no"));
            var step = new GuidingTuneRig(svc, new GuiderLiveService(svc, new NoFrames()), Mock.Of<ITelescopeService>(), store);

            await Assert.ThatAsync(() => step.ApplyAssistantAsync(DecModeAndRaOnlyDither, CancellationToken.None), Throws.Exception).ConfigureAwait(false);

            Assert.That((store.GetPhd2Settings().DecGuideMode, store.GetPhd2Settings().DecGuideModeSetBy), Is.EqualTo(("north", "ara")));
        }

        [Test]
        public async Task A_Stop_while_the_guider_takes_the_results_still_writes_them_into_the_profile() {
            var store = new InMemoryProfileStore();
            using var profiles = new StoreBackedProfileService(store);
            using var stop = new CancellationTokenSource();
            var (fake, svc) = await ConnectedAsync(f => {
                store.PutPhd2Settings(store.GetPhd2Settings() with { Host = "127.0.0.1", Port = f.Port });
                f.OnRpc("guiding_assistant_apply", _ => {
                    stop.Cancel();
                    return new JsonObject { ["applied"] = new JsonArray("dec_guide_mode") };
                });
                f.OnRpc("get_dec_guide_mode", _ => JsonValue.Create("North"));
                f.OnRpc("set_dither_settings", _ => JsonValue.Create(0));
            }, store, profiles).ConfigureAwait(false);
            await using var _ = fake;
            using var __ = svc;
            var step = new GuidingTuneRig(svc, new GuiderLiveService(svc, new NoFrames()), Mock.Of<ITelescopeService>(), store);

            await step.ApplyAssistantAsync(DecModeAndRaOnlyDither, stop.Token).ConfigureAwait(false);

            Assert.That((store.GetPhd2Settings().DecGuideMode, store.GetPhd2Settings().DecGuideModeSetBy), Is.EqualTo(("north", "ara")));
            Assert.That((store.GetGuiderAdvancedSettings().DitherRaOnly, store.GetGuiderAdvancedSettings().DitherRaOnlySetBy), Is.EqualTo(((bool?)true, "ara")));
        }

        /// <summary>#2518 — Ara takes North back between the connect's own push and "Connected".</summary>
        private static async Task<(List<string> Modes, string? Told, int ProfileLooks, string? OutOfStep)> ResetWhileConnectingAsync(bool switchProfile, bool camerasGoAway = false) {
            var store = new InMemoryProfileStore();
            using var profiles = new StoreBackedProfileService(store);
            var modes = new List<string>();
            var profile = Guid.NewGuid();
            var reset = 0;
            var (fake, svc) = await ConnectedAsync(f => {
                store.PutPhd2Settings(store.GetPhd2Settings() with { Host = "127.0.0.1", Port = f.Port, DecGuideMode = "north", DecGuideModeSetBy = SettingSetBy.Ara });
                f.OnRpc("set_dec_guide_mode", req => {
                    lock (modes) { modes.Add(req["params"]!["mode"]!.GetValue<string>()); }
                    return JsonValue.Create(0);
                });
                bool Away() => camerasGoAway && Volatile.Read(ref reset) == 1;
                f.OnRpc("get_connected", _ => !Away());
                f.OnRpc("set_connected", _ => Away() ? throw new InvalidOperationException("no camera") : JsonValue.Create(0));
                f.OnRpc("get_pixel_scale", _ => {
                    bool pushed;
                    lock (modes) { pushed = modes.Count > 0; }
                    if (pushed && Interlocked.Exchange(ref reset, 1) == 0) {
                        OneWayDecMode.TakeBack(store);
                        profile = switchProfile ? Guid.NewGuid() : profile;
                    }
                    return JsonValue.Create(1.5);
                });
            }, store, profiles, () => profile).ConfigureAwait(false);
            await using var _ = fake;
            using var __ = svc;
            Assert.That(store.GetPhd2Settings().DecGuideMode, Is.EqualTo("auto"), "precondition: reset while it connected");
            Assert.That(await WaitUntilAsync(() => svc.ReconcileStarts > 0).ConfigureAwait(false), Is.True);
            await svc.ReconcileTask.ConfigureAwait(false);
            await Task.Delay(300).ConfigureAwait(false); // the last step of the connect
            var outOfStep = svc.OutOfStepReason;
            fake.OnRpc("set_dec_guide_mode", _ => throw new InvalidOperationException("no mount"));
            var told = await svc.PushResetDecTuningAsync(CancellationToken.None).ConfigureAwait(false);
            await svc.DisconnectAsync(null, CancellationToken.None).ConfigureAwait(false);
            Assert.That(await svc.PushResetDecTuningAsync(CancellationToken.None).ConfigureAwait(false), Is.EqualTo(GuiderService.DecTuningOnConnect));
            lock (modes) { return (modes.ToList(), told, fake.ReceivedMethods.Count(m => m == "get_profiles"), outOfStep); }
        }

        [Test]
        public async Task A_Dec_mode_reset_while_the_guider_connects_reaches_it_once_it_is_connected() {
            var (modes, told, _, _) = await ResetWhileConnectingAsync(switchProfile: false).ConfigureAwait(false);
            Assert.That(modes, Is.EqualTo(NorthThenAuto));
            Assert.That(told, Is.EqualTo(GuiderService.DecTuningNotTaken), "a guider that refuses it later is told to the person");
        }

        [Test]
        public async Task A_profile_picked_while_the_guider_connects_is_sent_whole_after_its_own_guider_profile_is_selected() {
            var (_, _, looksAlone, _) = await ResetWhileConnectingAsync(switchProfile: false).ConfigureAwait(false);
            var (modes, _, looks, outOfStep) = await ResetWhileConnectingAsync(switchProfile: true).ConfigureAwait(false);
            Assert.That(modes, Is.EqualTo(NorthThenAuto), "the switch's own push found the guider not connected");
            Assert.That(looks, Is.GreaterThan(looksAlone), "the guider's profiles are looked through again for this profile's own");
            Assert.That(outOfStep, Is.Null);
        }

        [Test]
        public async Task A_guider_that_did_not_take_the_profile_picked_while_it_connected_stays_out_of_step() {
            var (_, _, _, outOfStep) = await ResetWhileConnectingAsync(switchProfile: true, camerasGoAway: true).ConfigureAwait(false);
            Assert.That(outOfStep, Is.Not.Null, "guiding would use the profile before");
        }

        /// <summary>#2518 — a flip takes North back while a push of the settings is on its way: the guider ends on Auto.</summary>
        [TestCase("set_exposure")] // the push is before its Dec mode
        [TestCase("set_dec_guide_mode")] // its Dec mode is on its way
        public async Task A_Dec_mode_taken_back_during_a_push_is_the_last_one_the_guider_gets(string during) {
            var store = new InMemoryProfileStore();
            using var profiles = new StoreBackedProfileService(store);
            var (fake, svc) = await ConnectedAsync(f => store.PutPhd2Settings(store.GetPhd2Settings() with {
                Host = "127.0.0.1", Port = f.Port, GuideExposureMs = 1000, DecGuideMode = "north", DecGuideModeSetBy = SettingSetBy.Ara,
            }), store, profiles).ConfigureAwait(false);
            await using var _ = fake;
            using var __ = svc;
            await WaitUntilAsync(() => svc.ReconcileStarts > 0).ConfigureAwait(false);
            await svc.ReconcileTask.ConfigureAwait(false);
            var modes = new List<string>();
            var flip = Task.CompletedTask;
            var once = 0;
            void Flip(string method) {
                if (method != during || Interlocked.Exchange(ref once, 1) != 0) {
                    return;
                }
                flip = Task.Run(async () => {
                    OneWayDecMode.TakeBack(store);
                    await svc.SendDecGuideModeAsync(CancellationToken.None).ConfigureAwait(false);
                });
                flip.Wait(TimeSpan.FromSeconds(1)); // the guider is slow with this one; its next answers are not
            }
            fake.OnRpc("set_exposure", _ => { Flip("set_exposure"); return JsonValue.Create(0); });
            fake.OnRpc("set_dec_guide_mode", req => {
                Flip("set_dec_guide_mode");
                lock (modes) { modes.Add(req["params"]!["mode"]!.GetValue<string>()); }
                return JsonValue.Create(0);
            });

            await svc.PushGuiderTuningAsync(null, CancellationToken.None).ConfigureAwait(false);
            await flip.ConfigureAwait(false);

            lock (modes) { Assert.That((modes[^1], modes.Count), Is.EqualTo(("Auto", 2)), string.Join(",", modes)); }
            store.PutPhd2Settings(store.GetPhd2Settings() with { DecGuideMode = "south", DecGuideModeSetBy = SettingSetBy.Person });
            await svc.SendDecGuideModeAsync(CancellationToken.None).ConfigureAwait(false);
            lock (modes) { Assert.That(modes[^1], Is.EqualTo("South"), "one that the person saved just before the send is the one that goes"); }
        }

        [Test]
        public async Task A_connected_guider_gets_Auto_and_no_backlash_compensation_and_no_RA_only_dither_with_another_mount() {
            var store = new InMemoryProfileStore();
            using var profiles = new StoreBackedProfileService(store);
            var (fake, svc) = await ConnectedAsync(f => store.PutPhd2Settings(store.GetPhd2Settings() with { Host = "127.0.0.1", Port = f.Port }), store, profiles).ConfigureAwait(false);
            await using var _ = fake;
            using var __ = svc;
            svc.RequireConnectedGuider().AdvancedSettings = () => GuiderAdvancedSettingsMapping.ToEngine(store.GetGuiderAdvancedSettings()); // as Program wires it
            using var identity = new EquipmentIdentityReconciler(store, Mock.Of<IAlpacaManagementClient>(), _ => null,
                pushGuiderTuning: svc.PushResetDecTuningAsync);
            await identity.ObserveAsync(GearSlot.Telescope, new("Celestron CGX", "CGX_1"), CancellationToken.None).ConfigureAwait(false);
            store.PutPhd2Settings(store.GetPhd2Settings() with { DecGuideMode = "north", DecGuideModeSetBy = SettingSetBy.Person });
            store.PutGuiderAdvancedSettings(store.GetGuiderAdvancedSettings() with { BacklashEnabled = true, BacklashPulseMs = 420, DitherRaOnly = true });
            var sent = new System.Collections.Concurrent.ConcurrentDictionary<string, string>();
            foreach (var method in DecSetters) {
                fake.OnRpc(method, req => { sent[method] = req["params"]!.ToJsonString(); return JsonValue.Create(0); });
            }

            await identity.ObserveAsync(GearSlot.Telescope, new("ZWO AM5", "AM5_1"), CancellationToken.None).ConfigureAwait(false);

            Assert.That(sent["set_dec_guide_mode"], Does.Contain("\"Auto\""));
            Assert.That(sent["set_backlash_comp"], Does.Contain("\"Enabled\":false"));
            Assert.That(sent["set_dither_settings"], Does.Contain("\"RaOnly\":false"));
        }

        [Test]
        public async Task Auto_picked_by_the_person_later_reaches_the_guider_and_stays() {
            var store = new InMemoryProfileStore();
            using var profiles = new StoreBackedProfileService(store);
            var modes = new List<string>();
            var (fake, svc) = await ConnectedAsync(f => {
                store.PutPhd2Settings(store.GetPhd2Settings() with { Host = "127.0.0.1", Port = f.Port, DecGuideMode = "north", DecGuideModeSetBy = SettingSetBy.Ara });
                f.OnRpc("set_dec_guide_mode", req => {
                    lock (modes) { modes.Add(req["params"]!["mode"]!.GetValue<string>()); }
                    return JsonValue.Create(0);
                });
            }, store, profiles).ConfigureAwait(false);
            await using var _ = fake;
            using var __ = svc;
            store.PutPhd2Settings(store.GetPhd2Settings() with { DecGuideMode = "auto", DecGuideModeSetBy = SettingSetBy.Person });

            await svc.PushGuiderTuningAsync(null, CancellationToken.None).ConfigureAwait(false);

            lock (modes) { Assert.That(modes, Is.EqualTo(NorthThenAuto)); }
            Assert.That(OneWayDecMode.TakeBack(store), Is.Null, "a flip or a good backlash test has nothing to take back");
            Assert.That((store.GetPhd2Settings().DecGuideMode, store.GetPhd2Settings().DecGuideModeSetBy), Is.EqualTo(("auto", "person")));
        }

        [Test]
        public async Task An_apply_whose_read_back_fails_still_reports_what_the_guider_applied() {
            // The guider already holds the values; a getter it refuses leaves Ara's profile as it was.
            var store = new InMemoryProfileStore();
            using var profiles = new StoreBackedProfileService(store);
            var (fake, svc) = await ConnectedAsync(f => {
                f.OnRpc("guiding_assistant_apply", _ => new JsonObject { ["applied"] = new JsonArray("dec_guide_mode") });
                f.OnRpc("get_dec_guide_mode", _ => throw new InvalidOperationException("no mount"));
            }, store, profiles).ConfigureAwait(false);
            await using var _ = fake;
            using var __ = svc;
            var live = new GuiderLiveService(svc, new NoFrames());

            var applied = await live.ApplyGuidingAssistantAsync(JustDecMode, CancellationToken.None).ConfigureAwait(false);

            Assert.That(applied, Is.EqualTo(JustDecMode));
            Assert.That(store.GetPhd2Settings().DecGuideMode, Is.EqualTo("auto"));
        }

        [Test]
        public async Task An_apply_reply_with_bare_names_still_yields_the_applied_list() {
            // openastro-guider 2.1.0 answers guiding_assistant_apply with {"applied":[exposure,min_move_ra]}
            // (bare names, invalid JSON). Before the repair in SendMessage this surfaced as "Unable to get
            // response from phd2" although the guider had applied every value (2026-10-18, four presses).
            var (fake, svc) = await ConnectedAsync(f => {
                f.OnRawRpc("guiding_assistant_apply", id => "{\"jsonrpc\":\"2.0\",\"result\":{\"applied\":[exposure,min_move_ra]},\"id\":" + id + "}");
            }).ConfigureAwait(false);
            await using var _ = fake;
            using var __ = svc;
            var live = new GuiderLiveService(svc, new NoFrames());

            var applied = await live.ApplyGuidingAssistantAsync(ExposureAndMinMoveRa, CancellationToken.None).ConfigureAwait(false);

            Assert.That(applied, Is.EqualTo(ExposureAndMinMoveRa), "the names the guider applied, parsed after quoting them");
        }

        [Test]
        public async Task Guiding_assistant_on_a_guider_without_the_method_reads_disconnected_and_stays_quiet() {
            using var turn = await NotifierTurn.TakeAsync().ConfigureAwait(false); // Notifier.Use is process-global
            var sink = new RecordingSink();
            var previous = OpenAstroAra.Core.Utility.Notification.Notifier.Current;
            OpenAstroAra.Core.Utility.Notification.Notifier.Use(sink);
            try {
                var (fake, svc) = await ConnectedAsync(f =>
                    f.OnRpc("guiding_assistant_get_status", _ => throw new InvalidOperationException("method not found"))).ConfigureAwait(false);
                await using var _ = fake;
                using var __ = svc;
                var status = await new GuiderLiveService(svc, new NoFrames()).GetGuidingAssistantAsync(CancellationToken.None).ConfigureAwait(false);
                Assert.That(status.Connected, Is.False, "an older guider build has no assistant");
                Assert.That(status.State, Is.EqualTo("idle"));
                // Not Is.Empty: the sink is process-global and the bench job runs fixtures in parallel,
                // so another test's notification (a dither out of range) can land here. What must be
                // absent is OUR refusal, which notifyOnError:false keeps out of the inbox.
                Assert.That(sink.Messages, Has.None.Contains("method not found"), "a polled read never raises an inbox error");
            } finally {
                OpenAstroAra.Core.Utility.Notification.Notifier.Use(previous);
            }
        }

        [Test]
        public async Task Clear_calibration_sends_mount_and_a_refusal_is_422() {
            var received = new ConcurrentQueue<JsonNode?>();
            var refuse = false;
            var (fake, svc) = await ConnectedAsync(f => f.OnRpc("clear_calibration", req => {
                if (refuse) {
                    throw new InvalidOperationException("mount not defined");
                }
                received.Enqueue(req["params"]?.DeepClone());
                return JsonValue.Create(0);
            })).ConfigureAwait(false);
            await using var _ = fake;
            using var __ = svc;
            var live = new GuiderLiveService(svc, new NoFrames());
            // A finished run on the plot, then Clear: the run starts over with the calibration.
            var guider = svc.ConnectedGuiderOrNull()!;
            await fake.BroadcastAsync(new JsonObject { ["Event"] = "StartCalibration", ["Timestamp"] = 0.0, ["Host"] = "fake", ["Inst"] = 1 }).ConfigureAwait(false);
            await fake.BroadcastAsync(new JsonObject {
                ["Event"] = "Calibrating", ["Timestamp"] = 0.0, ["Host"] = "fake", ["Inst"] = 1,
                ["dir"] = "West", ["step"] = 1, ["dist"] = 1.2, ["dx"] = -1.2, ["dy"] = 0.1,
            }).ConfigureAwait(false);
            await fake.BroadcastAsync(new JsonObject { ["Event"] = "CalibrationComplete", ["Timestamp"] = 0.0, ["Host"] = "fake", ["Inst"] = 1 }).ConfigureAwait(false);
            Assert.That(await WaitUntilAsync(() => guider.CalibrationRun.State == "complete").ConfigureAwait(false), Is.True, "precondition");
            var ok = await OpenAstroAra.Server.Endpoints.EquipmentEndpoints.GuiderLiveActionAsync(
                () => live.ClearCalibrationAsync(CancellationToken.None)).ConfigureAwait(false);
            Assert.That((ok as Microsoft.AspNetCore.Http.IStatusCodeHttpResult)?.StatusCode, Is.EqualTo(204));
            Assert.That(received.TryDequeue(out var sent), Is.True, "clear_calibration reached the guider");
            Assert.That(sent!.ToJsonString(), Is.EqualTo("[\"Mount\"]"), "the mount's calibration, not the AO's");
            Assert.That(guider.CalibrationRun.State, Is.EqualTo("none"), "a successful clear resets the run");
            Assert.That(guider.CalibrationRun.Steps, Is.Empty);

            refuse = true;
            var refused = await OpenAstroAra.Server.Endpoints.EquipmentEndpoints.GuiderLiveActionAsync(
                () => live.ClearCalibrationAsync(CancellationToken.None)).ConfigureAwait(false);
            Assert.That((refused as Microsoft.AspNetCore.Http.IStatusCodeHttpResult)?.StatusCode, Is.EqualTo(422));
        }

        private static readonly int[] OnlyStepTwo = [2];

        [Test]
        public async Task Steps_without_dx_dy_are_left_off_the_plot() {
            var (fake, svc) = await ConnectedAsync().ConfigureAwait(false);
            await using var _ = fake;
            using var __ = svc;
            var guider = svc.ConnectedGuiderOrNull()!;
            await fake.BroadcastAsync(new JsonObject { ["Event"] = "StartCalibration", ["Timestamp"] = 0.0, ["Host"] = "fake", ["Inst"] = 1 }).ConfigureAwait(false);
            await fake.BroadcastAsync(new JsonObject {
                ["Event"] = "Calibrating", ["Timestamp"] = 0.0, ["Host"] = "fake", ["Inst"] = 1, ["dir"] = "West", ["step"] = 1, ["dist"] = 1.0,
            }).ConfigureAwait(false);
            await fake.BroadcastAsync(new JsonObject {
                ["Event"] = "Calibrating", ["Timestamp"] = 0.0, ["Host"] = "fake", ["Inst"] = 1, ["dir"] = "West", ["step"] = 2, ["dist"] = 2.0, ["dx"] = -2.0, ["dy"] = 0.2,
            }).ConfigureAwait(false);
            Assert.That(await WaitUntilAsync(() => guider.CalibrationRun.Steps.Count == 2).ConfigureAwait(false), Is.True, "precondition");
            var view = await new GuiderLiveService(svc, new NoFrames()).GetCalibrationAsync(CancellationToken.None).ConfigureAwait(false);
            Assert.That(view.Steps.Select(s => s.Step), Is.EqualTo(OnlyStepTwo), "the step the guider sent no offset for is not drawn at the origin");
        }

        [Test]
        public async Task A_calibration_run_cut_by_a_link_drop_ends_failed() {
            var (fake, svc) = await ConnectedAsync().ConfigureAwait(false);
            await using var _ = fake;
            using var __ = svc;
            var guider = svc.ConnectedGuiderOrNull()!;
            await fake.BroadcastAsync(new JsonObject { ["Event"] = "StartCalibration", ["Timestamp"] = 0.0, ["Host"] = "fake", ["Inst"] = 1 }).ConfigureAwait(false);
            await fake.BroadcastAsync(new JsonObject {
                ["Event"] = "Calibrating", ["Timestamp"] = 0.0, ["Host"] = "fake", ["Inst"] = 1,
                ["dir"] = "West", ["step"] = 4, ["dist"] = 5.2, ["dx"] = -5.0, ["dy"] = -1.1,
            }).ConfigureAwait(false);
            Assert.That(await WaitUntilAsync(() => guider.CalibrationRun.Steps.Count == 1).ConfigureAwait(false), Is.True, "precondition: a running calibration");
            Assert.That(guider.CalibrationRun.State, Is.EqualTo("running"));

            Assert.That(fake.DropConnections(), Is.GreaterThan(0));
            Assert.That(await WaitUntilAsync(() => guider.CalibrationRun.State != "running").ConfigureAwait(false), Is.True,
                "the guider sends no CalibrationFailed when the link drops");
            Assert.That(guider.CalibrationRun.State, Is.EqualTo("failed"));
            Assert.That(guider.CalibrationRun.Error, Does.Contain("connection lost"));
            Assert.That(guider.CalibrationRun.Steps, Has.Count.EqualTo(1), "the steps stay for review");
        }

        private static readonly int[] OnlyMax = [400];

        [Test]
        public async Task The_history_reads_the_guiders_graph_over_the_wire() {
            // #1364 item 5 — get_guide_history with max_points, mapped to guider.step-shaped steps.
            var asked = new System.Collections.Concurrent.ConcurrentQueue<int>();
            var now = DateTimeOffset.UtcNow.ToUnixTimeMilliseconds();
            var (fake, svc) = await ConnectedAsync(f => f.OnRpc("get_guide_history", req => {
                asked.Enqueue(req["params"]?["max_points"]?.GetValue<int>() ?? -1);
                return new JsonObject {
                    ["pixel_scale"] = 2.0,
                    ["points"] = new JsonArray(
                        new JsonObject { ["t"] = now - 4000, ["ra"] = 0.5, ["dec"] = -0.25, ["ra_dur"] = 100, ["ra_dir"] = "E", ["dec_dur"] = 0, ["dec_dir"] = "", ["snr"] = 30.0, ["mass"] = 9000.0 },
                        new JsonObject { ["t"] = now - 2000, ["ra"] = -0.1, ["dec"] = 0.2, ["ra_dur"] = 0, ["ra_dir"] = "", ["dec_dur"] = 80, ["dec_dir"] = "S", ["snr"] = 31.0, ["mass"] = 9100.0 }),
                };
            })).ConfigureAwait(false);
            await using var _ = fake;
            using var __ = svc;
            var history = await new GuiderLiveService(svc, new NoFrames()).GetHistoryAsync(1000, CancellationToken.None).ConfigureAwait(false);
            Assert.That(asked, Is.EqualTo(OnlyMax), "max_points is clamped to the guider's 1..400");
            Assert.That(history.Connected, Is.True);
            Assert.That(history.Steps, Has.Count.EqualTo(2));
            Assert.That(history.Steps[0].AgeSec, Is.EqualTo(4).Within(1.0), "oldest first, aged on the daemon's clock");
            Assert.That(history.Steps[0].RaDurationMs, Is.EqualTo(-100), "East is negative");
            Assert.That(history.Steps[1].DecDurationMs, Is.EqualTo(-80), "South is negative");
            Assert.That(history.Steps[0].RaArcsec, Is.EqualTo(1.0));
        }

        [Test]
        public async Task A_refused_history_read_raises_no_notification() {
            using var turn = await NotifierTurn.TakeAsync().ConfigureAwait(false); // Notifier.Use is process-global
            var (fake, svc) = await ConnectedAsync(f =>
                f.OnRpc("get_guide_history", _ => throw new InvalidOperationException("graph data not available (history)"))).ConfigureAwait(false);
            await using var _ = fake;
            using var __ = svc;
            var sink = new RecordingSink();
            var previous = OpenAstroAra.Core.Utility.Notification.Notifier.Current;
            OpenAstroAra.Core.Utility.Notification.Notifier.Use(sink);
            try {
                var history = await new GuiderLiveService(svc, new NoFrames()).GetHistoryAsync(400, CancellationToken.None).ConfigureAwait(false);
                Assert.That(history.Connected, Is.True);
                Assert.That(history.Steps, Is.Empty);
                Assert.That(sink.Messages.Where(m => m.Contains("(history)", StringComparison.Ordinal)), Is.Empty,
                    "a guider that is not guiding yet has no graph: every client connect must not post an inbox Error");
            } finally {
                OpenAstroAra.Core.Utility.Notification.Notifier.Use(previous);
            }
        }

        [Test]
        public async Task An_unreadable_guide_camera_pixel_size_raises_no_notification() {
            using var turn = await NotifierTurn.TakeAsync().ConfigureAwait(false); // Notifier.Use is process-global
            // The rig, 2026-12-24: AlpacaBridge was updated and restarted, which closed the guide camera. Each
            // connect to the guider then asked for its pixel size and posted a critical "Equipment error".
            var (fake, svc) = await ConnectedAsync(f => f.OnRpc("get_alpaca_camera_pixelsize",
                _ => throw new InvalidOperationException("failed to query camera pixel size"))).ConfigureAwait(false);
            await using var _ = fake;
            using var __ = svc;
            var sink = new RecordingSink();
            var previous = OpenAstroAra.Core.Utility.Notification.Notifier.Current;
            OpenAstroAra.Core.Utility.Notification.Notifier.Use(sink);
            try {
                var dto = await svc.GetAlpacaCameraPixelSizeAsync("127.0.0.1", 6800, 1, CancellationToken.None).ConfigureAwait(false);
                Assert.That(dto.PixelSize, Is.Null, "precondition: the guider refused the read");
                Assert.That(sink.Messages, Has.None.Contains("pixel size"));
            } finally {
                OpenAstroAra.Core.Utility.Notification.Notifier.Use(previous);
            }
        }

        [Test]
        public async Task A_refused_calibration_read_raises_no_notification() {
            using var turn = await NotifierTurn.TakeAsync().ConfigureAwait(false); // Notifier.Use is process-global
            var (fake, svc) = await ConnectedAsync(f =>
                f.OnRpc("get_calibration_data", _ => throw new InvalidOperationException("mount not defined (calibration view)"))).ConfigureAwait(false);
            await using var _ = fake;
            using var __ = svc;
            var sink = new RecordingSink();
            var previous = OpenAstroAra.Core.Utility.Notification.Notifier.Current;
            OpenAstroAra.Core.Utility.Notification.Notifier.Use(sink);
            try {
                var view = await new GuiderLiveService(svc, new NoFrames()).GetCalibrationAsync(CancellationToken.None).ConfigureAwait(false);
                Assert.That(view.Data, Is.Null);
                Assert.That(view.Verdict, Is.EqualTo("redo"));
                Assert.That(sink.Messages.Where(m => m.Contains("(calibration view)", StringComparison.Ordinal)), Is.Empty,
                    "the dialog polls this every second: a refusal must not post an inbox Error");
            } finally {
                OpenAstroAra.Core.Utility.Notification.Notifier.Use(previous);
            }
        }

        [Test]
        public async Task A_refused_read_leaves_its_field_null_and_the_rest_answers() {
            var (fake, svc) = await ConnectedAsync(f => {
                LiveRpcs(f);
                f.OnRpc("get_camera_frame_size", _ => throw new InvalidOperationException("camera not connected"));
                f.OnRpc("get_star_centroids", _ => throw new InvalidOperationException("no image available"));
            }).ConfigureAwait(false);
            await using var _ = fake;
            using var __ = svc;
            var view = await new GuiderLiveService(svc, new NoFrames()).GetAsync(CancellationToken.None).ConfigureAwait(false);
            Assert.That(view.Connected, Is.True);
            Assert.That(view.FrameWidth, Is.Null);
            Assert.That(view.Stars, Is.Empty);
            Assert.That(view.SearchRegion, Is.EqualTo(15), "the other reads still answer");
            Assert.That(view.LockX, Is.EqualTo(640.12));
            Assert.That(view.HasFrame, Is.False, "Stopped has no picture");
            Assert.That(view.Snr, Is.Null, "no guide step yet");
        }

        [Test]
        public async Task Select_sends_the_positional_lock_with_snap_and_refuses_off_frame() {
            var received = new ConcurrentQueue<JsonNode?>();
            var (fake, svc) = await ConnectedAsync(f => {
                LiveRpcs(f);
                f.OnRpc("set_lock_position", req => { received.Enqueue(req["params"]?.DeepClone()); return JsonValue.Create(0); });
            }).ConfigureAwait(false);
            await using var _ = fake;
            using var __ = svc;
            var live = new GuiderLiveService(svc, new NoFrames());

            await live.SelectStarAsync(320.5, 240.25, CancellationToken.None).ConfigureAwait(false);
            Assert.That(received.TryDequeue(out var p), Is.True);
            Assert.That(p!.ToJsonString(), Is.EqualTo("[320.5,240.25,false]"), "[x, y, exact=false]: the guider snaps to the nearest star");

            await Assert.ThatAsync(async () => await live.SelectStarAsync(1280, 10, CancellationToken.None).ConfigureAwait(false),
                Throws.TypeOf<ArgumentOutOfRangeException>(), "outside the 1280×960 frame the guider reports");
            await Assert.ThatAsync(async () => await live.SelectStarAsync(10, 960.5, CancellationToken.None).ConfigureAwait(false),
                Throws.TypeOf<ArgumentOutOfRangeException>());
            Assert.That(received, Is.Empty, "an off-frame tap never reaches the guider");
        }

        [Test]
        public async Task A_zero_frame_size_is_unknown_so_select_is_not_refused_as_off_frame() {
            // #1730: a guider with no camera frame yet answers [0, 0]; that is "can't say", not a 0×0 frame.
            var received = new ConcurrentQueue<JsonNode?>();
            var (fake, svc) = await ConnectedAsync(f => {
                LiveRpcs(f);
                f.OnRpc("get_camera_frame_size", _ => new JsonArray(0, 0));
                f.OnRpc("set_lock_position", req => { received.Enqueue(req["params"]?.DeepClone()); return JsonValue.Create(0); });
            }).ConfigureAwait(false);
            await using var _ = fake;
            using var __ = svc;
            var live = new GuiderLiveService(svc, new NoFrames());

            await live.SelectStarAsync(320.5, 240.25, CancellationToken.None).ConfigureAwait(false);

            Assert.That(received, Has.Count.EqualTo(1));
        }

        [Test]
        public async Task Select_a_guider_refusal_is_a_GuiderRpcException() {
            var (fake, svc) = await ConnectedAsync(f => {
                LiveRpcs(f);
                f.OnRpc("set_lock_position", _ => throw new InvalidOperationException("could not set lock position"));
            }).ConfigureAwait(false);
            await using var _ = fake;
            using var __ = svc;
            await Assert.ThatAsync(async () => await new GuiderLiveService(svc, new NoFrames()).SelectStarAsync(10, 10, CancellationToken.None).ConfigureAwait(false),
                Throws.TypeOf<GuiderRpcException>());
        }

        [Test]
        public async Task FindStar_answers_the_lock_position_and_422_when_the_guider_has_no_image() {
            var hasImage = false;
            var (fake, svc) = await ConnectedAsync(f => {
                LiveRpcs(f);
                f.OnRpc("find_star", _ => hasImage
                    ? new JsonArray(640.5, 480.25)
                    : throw new InvalidOperationException("no image - start looping first"));
            }).ConfigureAwait(false);
            await using var _ = fake;
            using var __ = svc;
            var live = new GuiderLiveService(svc, new NoFrames());

            var refused = await OpenAstroAra.Server.Endpoints.EquipmentEndpoints.GuiderLiveResultAsync(
                () => live.FindStarAsync(CancellationToken.None)).ConfigureAwait(false);
            Assert.That((refused as Microsoft.AspNetCore.Http.IStatusCodeHttpResult)?.StatusCode, Is.EqualTo(422), "no frame yet: the guider's refusal");

            hasImage = true;
            var ok = await OpenAstroAra.Server.Endpoints.EquipmentEndpoints.GuiderLiveResultAsync(
                () => live.FindStarAsync(CancellationToken.None)).ConfigureAwait(false);
            Assert.That((ok as Microsoft.AspNetCore.Http.IStatusCodeHttpResult)?.StatusCode, Is.EqualTo(200));
            var body = (ok as Microsoft.AspNetCore.Http.IValueHttpResult)?.Value as GuiderLiveLockDto;
            Assert.That(body, Is.EqualTo(new GuiderLiveLockDto(640.5, 480.25)));
        }

        [Test]
        public async Task Loop_connects_the_guider_equipment_first() {
            var connected = false;
            var (fake, svc) = await ConnectedAsync().ConfigureAwait(false);
            await using var _ = fake;
            using var __ = svc;
            fake.OnRpc("get_connected", _ => JsonValue.Create(connected));
            fake.OnRpc("set_connected", _ => { connected = true; return JsonValue.Create(0); });
            var before = fake.ReceivedMethods.Count;

            await new GuiderLiveService(svc, new NoFrames()).LoopAsync(CancellationToken.None).ConfigureAwait(false);

            var calls = fake.ReceivedMethods.Skip(before).ToList();
            Assert.That(calls, Does.Contain("set_connected"));
            Assert.That(calls.IndexOf("set_connected"), Is.LessThan(calls.IndexOf("loop")), "equipment first, then loop");
        }

        [TestCase("Guiding")]
        [TestCase("Calibrating")]
        [TestCase("Paused")]
        [TestCase("LostLock")]
        public async Task Loop_is_refused_while_the_guider_is_busy_and_sends_nothing(string state) {
            // ADR 0016: a live view opened from a phone must not take the camera from Guiding.
            var (fake, svc) = await ConnectedAsync().ConfigureAwait(false);
            await using var _ = fake;
            using var __ = svc;
            await fake.BroadcastAsync(PhdEvents.AppState(state)).ConfigureAwait(false);
            Assert.That(await WaitUntilAsync(() => svc.ConnectedGuiderOrNull()?.AppState?.State == state).ConfigureAwait(false), Is.True);
            var before = fake.ReceivedMethods.Count;

            var ex = await Assert.ThrowsAsync<InvalidOperationException>(async () =>
                await new GuiderLiveService(svc, new NoFrames()).LoopAsync(CancellationToken.None).ConfigureAwait(false));

            Assert.That(ex!.Message, Does.Contain(state).IgnoreCase.And.Contain("stop guiding"));
            Assert.That(fake.ReceivedMethods.Skip(before), Does.Not.Contain("loop"));
            Assert.That(svc.Custody.Holder, Is.Null);
        }

        [Test]
        public async Task Loop_holds_the_camera_until_Stop_gives_it_back() {
            var (fake, svc) = await ConnectedAsync().ConfigureAwait(false);
            await using var _ = fake;
            using var __ = svc;
            fake.OnRpc("loop", JsonValue.Create(0));
            fake.OnRpc("stop_capture", JsonValue.Create(0));
            var live = new GuiderLiveService(svc, new NoFrames());

            await live.LoopAsync(CancellationToken.None).ConfigureAwait(false);
            Assert.That(svc.Custody.Holder, Is.EqualTo(CameraUse.LiveView));

            await live.StopAsync(CancellationToken.None).ConfigureAwait(false);
            Assert.That(svc.Custody.Holder, Is.Null);
        }

        [Test]
        public async Task Loop_says_so_when_the_guider_cannot_connect_its_equipment() {
            var (fake, svc) = await ConnectedAsync().ConfigureAwait(false);
            await using var _ = fake;
            using var __ = svc;
            fake.OnRpc("get_connected", JsonValue.Create(false));
            fake.OnRpc("set_connected", _ => throw new InvalidOperationException("No iOptron mount found"));
            var before = fake.ReceivedMethods.Count;
            var ex = await Assert.ThrowsAsync<GuiderRpcException>(async () =>
                await new GuiderLiveService(svc, new NoFrames()).LoopAsync(CancellationToken.None).ConfigureAwait(false));
            Assert.That(ex!.Message, Does.Contain("could not connect its camera and mount"));
            Assert.That(fake.ReceivedMethods.Skip(before), Does.Not.Contain("loop"), "no loop without equipment");
        }

        [Test]
        public async Task A_wedged_guider_http_side_is_no_picture_not_a_500() {
            var (fake, svc) = await ConnectedAsync().ConfigureAwait(false);
            await using var _ = fake;
            using var __ = svc;
            Assert.That(await new GuiderLiveService(svc, new TimingOutFrames()).GetFrameJpegAsync(CancellationToken.None).ConfigureAwait(false),
                Is.Null);
            Assert.That(await new GuiderLiveService(svc, new NoFrames()).GetFrameJpegAsync(CancellationToken.None).ConfigureAwait(false),
                Is.Null);
        }

        [Test]
        public async Task The_star_stats_start_empty_on_each_connect() {
            var (fake, svc) = await ConnectedAsync().ConfigureAwait(false);
            await using var _ = fake;
            using var __ = svc;
            var step = PhdEvents.GuideStep(0.1, -0.2);
            step["SNR"] = 30.0;
            step["StarMass"] = 9000.0;
            await fake.BroadcastAsync(step).ConfigureAwait(false);
            Assert.That(await WaitUntilAsync(() => svc.LatestStarStats.Snr == 30.0).ConfigureAwait(false), Is.True);

            await svc.DisconnectAsync(idempotencyKey: null, CancellationToken.None).ConfigureAwait(false);
            Assert.That(await WaitUntilAsync(() => svc.ConnectedGuiderOrNull() is null).ConfigureAwait(false), Is.True, "disconnected");
            await svc.ConnectAsync(new GuiderConnectRequestDto("127.0.0.1", fake.Port), idempotencyKey: null, CancellationToken.None)
                .ConfigureAwait(false);
            Assert.That(await WaitUntilAsync(() => svc.ConnectedGuiderOrNull() is not null).ConfigureAwait(false), Is.True, "reconnected");
            Assert.That(svc.LatestStarStats.Snr, Is.Null, "a new session does not show the last session's star");
            Assert.That(svc.LatestStarStats.Mass, Is.Null);
        }

        private static async Task<bool> WaitUntilAsync(Func<bool> condition) {
            using var cts = new CancellationTokenSource(TimeSpan.FromSeconds(10));
            while (!cts.IsCancellationRequested) {
                if (condition()) {
                    return true;
                }
                try {
                    await Task.Delay(50, cts.Token).ConfigureAwait(false);
                } catch (OperationCanceledException) {
                    break;
                }
            }
            return condition();
        }
    }
}
