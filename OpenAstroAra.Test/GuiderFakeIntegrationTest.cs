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
using OpenAstroAra.Equipment.Interfaces.Mediator;
using OpenAstroAra.Profile;
using OpenAstroAra.Sequencer.Connections;
using OpenAstroAra.Server.Contracts;
using OpenAstroAra.Server.Services;
using OpenAstroAra.TestHarness.Guider;
using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Text.Json.Nodes;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Test {

    /// <summary>
    /// bench-3: the first end-to-end virtual-observatory scenario — the REAL §63
    /// <see cref="GuiderService"/> / <c>PHD2Guider</c> driven against the bench's
    /// <see cref="FakeGuider"/> over the loopback PHD2 wire protocol, no C++ daemon.
    ///
    /// Proves the connect path the §63 deployment exercises: the daemon connects to an
    /// already-running guider on localhost (no GUI process launch — the bench surfaced
    /// that the inherited NINA-desktop <c>StartPHD2Process</c> blocked this, now retired),
    /// opens the event-stream connection, reaches <c>Connected</c>, and reflects the live
    /// event stream (guiding state, GuideStep RMS) into its status — all the guider-path
    /// fixes the bench surfaced (#403 lifecycle, #404 read-driven listener, #405 SendMessage
    /// timeout) are exercised end-to-end here.
    /// </summary>
    [TestFixture]
    [Category("IO")] // #1265 — real disk, loopback HTTP or a simulator: not part of the quick unit run
    [Category("bench")] // §42.2 virtual-observatory bench — selected by bench/ (TestCategory=bench)
    public class GuiderFakeIntegrationTest {

        private static GuiderRecoveryCoordinator NewRecovery() =>
            new(Mock.Of<IGuiderProcessSupervisor>(),
                Mock.Of<INotificationService>(),
                Mock.Of<IDiagnosticsService>(),
                NullLogger<GuiderRecoveryCoordinator>.Instance);

        [Test]
        public async Task The_real_client_connects_to_the_fake_and_speaks_the_phd2_handshake() {
            await using var fake = FakeGuider.Start();
            fake.SetOnConnectEvents(PhdEvents.Version(subver: "openastroara-fake"), PhdEvents.AppState("Stopped"));
            fake.OnRpc("get_pixel_scale", JsonValue.Create(1.5));
            using var svc = new GuiderService(new HeadlessProfileService(), NewRecovery(),
                NullLogger<GuiderService>.Instance, Mock.Of<IGuiderProcessSupervisor>());

            // Connect to the already-listening fake on localhost — no process launch. The
            // background connect opens the event-stream connection and runs the §63.4/.5 RPC
            // handshake (get_profile(s), set_*, get_pixel_scale, …) against the fake.
            await svc.ConnectAsync(new GuiderConnectRequestDto("127.0.0.1", fake.Port), idempotencyKey: null, CancellationToken.None)
                .ConfigureAwait(false);

            // The real client drove the PHD2 JSON-RPC handshake through the fake. get_version
            // always lands first and the profile query follows it, so wait for that query itself:
            // waiting on "any method" raced it on a slow runner.
            var spoke = await WaitUntilAsync(() => fake.ReceivedMethods.Any(
                m => m.StartsWith("get_profile", StringComparison.OrdinalIgnoreCase))).ConfigureAwait(false);
            Assert.That(spoke, Is.True, "the real guider client never queried the fake guider's profiles");
            Assert.That(fake.ReceivedMethods, Does.Contain("get_profile").IgnoreCase
                .Or.Contain("get_profiles").IgnoreCase,
                "the connect handshake should query the guider's profiles");
            // svc is `using`-scoped — its Dispose tears the connection down; no explicit disconnect needed.
        }

        [Test]
        public async Task An_empty_connect_body_keeps_the_profiles_remote_host_and_port() {
            // A remote-PHD2 profile (SBC at :8080) must survive a bodyless POST /connect:
            // the old non-null DTO defaults overwrote the profile with localhost:4400 and
            // silently repointed every later reconnect/recovery at the wrong machine.
            var profiles = new HeadlessProfileService();
            profiles.ActiveProfile.GuiderSettings.PHD2ServerHost = "sbc.local";
            profiles.ActiveProfile.GuiderSettings.PHD2ServerPort = 8080;
            using var svc = new GuiderService(profiles, NewRecovery(),
                NullLogger<GuiderService>.Instance, Mock.Of<IGuiderProcessSupervisor>());

            await svc.ConnectAsync(new GuiderConnectRequestDto(), idempotencyKey: null, CancellationToken.None)
                .ConfigureAwait(false);

            Assert.That(profiles.ActiveProfile.GuiderSettings.PHD2ServerHost, Is.EqualTo("sbc.local"),
                "null request host must not clobber the profile's remote host");
            Assert.That(profiles.ActiveProfile.GuiderSettings.PHD2ServerPort, Is.EqualTo(8080));
        }

        /// <summary>Records what the service publishes; the publish is fire-and-forget, so tests poll.</summary>
        private sealed class RecordingBroadcaster : IWsBroadcaster {
            private readonly List<(string Type, System.Text.Json.JsonElement Payload)> _events = new();
            public long CurrentSequence => Of(null).Count;
            public Task PublishAsync(OpenAstroAra.Server.Contracts.WsEvents.WsEvent eventType, System.Text.Json.JsonElement payload, CancellationToken ct) {
                lock (_events) {
                    _events.Add((eventType, payload.Clone()));
                }
                return Task.CompletedTask;
            }
            public List<System.Text.Json.JsonElement> Of(string? type) {
                lock (_events) {
                    return _events.Where(e => type is null || e.Type == type).Select(e => e.Payload).ToList();
                }
            }
        }

        [Test]
        public async Task A_connected_guider_relays_guide_steps_and_markers_to_the_ws_stream() {
            // §63.18 — the Live tab's guide graph is drawn from these two events only.
            await using var fake = FakeGuider.Start();
            fake.SetOnConnectEvents(PhdEvents.Version(subver: "openastroara-fake"), PhdEvents.AppState("Stopped"));
            fake.OnRpc("get_pixel_scale", JsonValue.Create(1.5));
            // The connect handshake reads the pixel scale only after the profile step succeeds.
            fake.OnRpc("get_profile", _ => new JsonObject { ["id"] = 1, ["name"] = "My Equipment" });
            fake.OnRpc("get_profiles", _ => new JsonArray(new JsonObject { ["id"] = 1, ["name"] = "My Equipment" }));
            fake.OnRpc("create_profile", _ => new JsonObject { ["id"] = 5, ["name"] = "Ara", ["selected"] = true });
            fake.OnRpc("get_connected", JsonValue.Create(true)); // the fake's default (0) is not a bool
            var ws = new RecordingBroadcaster();
            using var svc = new GuiderService(new HeadlessProfileService(), NewRecovery(),
                NullLogger<GuiderService>.Instance, Mock.Of<IGuiderProcessSupervisor>(), ws: ws);
            await svc.ConnectAsync(new GuiderConnectRequestDto("127.0.0.1", fake.Port), idempotencyKey: null, CancellationToken.None)
                .ConfigureAwait(false);
            Assert.That(await WaitUntilAsync(() => svc.ConnectedGuiderOrNull()?.PixelScale > 0).ConfigureAwait(false), Is.True,
                "precondition: the guider's pixel scale was read on connect");

            await fake.BroadcastAsync(PhdEvents.GuideStep(0.4, -0.2)).ConfigureAwait(false);
            await fake.BroadcastAsync(PhdEvents.GuidingDithered(2.0, -1.0)).ConfigureAwait(false);
            Assert.That(await WaitUntilAsync(() => ws.Of("guider.step").Count == 1 && ws.Of("guider.event").Count == 1)
                .ConfigureAwait(false), Is.True, "one guider.step and one guider.event were relayed");

            var step = ws.Of("guider.step").Single();
            // RA is negated on the wire (PhdEventGuideStep's NINA convention; the client's log replay does the same).
            Assert.That(step.GetProperty("ra_raw_px").GetDouble(), Is.EqualTo(-0.4));
            Assert.That(step.GetProperty("dec_raw_px").GetDouble(), Is.EqualTo(-0.2));
            Assert.That(step.GetProperty("ra_arcsec").GetDouble(), Is.EqualTo(-0.4 * 1.5).Within(1e-9),
                "arcsec from the guider's own pixel scale");
            Assert.That(step.GetProperty("pixel_scale_arcsec").GetDouble(), Is.EqualTo(1.5));
            var marker = ws.Of("guider.event").Single();
            Assert.That(marker.GetProperty("kind").GetString(), Is.EqualTo("dithered"));
            Assert.That(marker.GetProperty("dx_px").GetDouble(), Is.EqualTo(2.0));
        }

        private static async Task<(FakeGuider Fake, GuiderService Svc)> ConnectedServiceAsync() {
            var fake = FakeGuider.Start();
            fake.SetOnConnectEvents(PhdEvents.Version(subver: "openastroara-fake"), PhdEvents.AppState("Stopped"));
            fake.OnRpc("get_pixel_scale", JsonValue.Create(1.5));
            fake.OnRpc("get_profile", _ => new JsonObject { ["id"] = 1, ["name"] = "My Equipment" });
            fake.OnRpc("get_profiles", _ => new JsonArray(new JsonObject { ["id"] = 1, ["name"] = "My Equipment" }));
            fake.OnRpc("create_profile", _ => new JsonObject { ["id"] = 5, ["name"] = "Ara", ["selected"] = true });
            fake.OnRpc("get_connected", JsonValue.Create(true));
            var svc = new GuiderService(new HeadlessProfileService(), NewRecovery(),
                NullLogger<GuiderService>.Instance, Mock.Of<IGuiderProcessSupervisor>());
            await svc.ConnectAsync(new GuiderConnectRequestDto("127.0.0.1", fake.Port), idempotencyKey: null, CancellationToken.None)
                .ConfigureAwait(false);
            Assert.That(await WaitUntilAsync(() => svc.ConnectedGuiderOrNull()?.PixelScale > 0).ConfigureAwait(false), Is.True,
                "precondition: the guider connected");
            return (fake, svc);
        }

        [Test]
        public async Task GetInfo_counts_only_a_guiding_session_as_guiding() {
            var (fake, svc) = await ConnectedServiceAsync().ConfigureAwait(false);
            await using var _ = fake;
            using var __ = svc;
            Assert.That(svc.GetStatus().Guiding, Is.False, "stopped is not guiding");

            await fake.BroadcastAsync(PhdEvents.AppState("Guiding")).ConfigureAwait(false);
            Assert.That(await WaitUntilAsync(() => svc.GetStatus().Guiding == true).ConfigureAwait(false), Is.True, "a flip must stop and resume this session");

            await fake.BroadcastAsync(PhdEvents.AppState("Looping")).ConfigureAwait(false);
            Assert.That(await WaitUntilAsync(() => svc.GetStatus().Guiding == false).ConfigureAwait(false), Is.True, "looping is not a guiding session");
        }

        [Test]
        public async Task The_guider_state_lists_the_guider_profiles_for_the_profile_picker() {
            var (fake, svc) = await ConnectedServiceAsync().ConfigureAwait(false);
            await using var _ = fake;
            using var __ = svc;
            var profiles = (await svc.GetAsync(CancellationToken.None).ConfigureAwait(false))!.Runtime.Profiles;
            Assert.That(profiles, Is.Not.Null);
            Assert.That(profiles!.Select(p => (p.Id, p.Name)), Does.Contain((1, "My Equipment")),
                "the daemon's get_profiles list reaches the client, id + name");
        }

        [Test]
        public async Task Reading_the_guider_state_while_the_profile_list_is_rebuilt_never_throws() {
            // The guider rebuilds AvailableProfiles (Clear + Add) on its own thread during a connect or a
            // profile switch; a GET polling at that moment must not enumerate the live collection.
            // A guard on GuiderService reading ProfilesSnapshot: pointed back at the live collection, this
            // fails with a torn read (ArgumentOutOfRange / "Collection was modified").
            var (fake, svc) = await ConnectedServiceAsync().ConfigureAwait(false);
            await using var _ = fake;
            using var __ = svc;
            var guider = svc.ConnectedGuiderOrNull()!;
            using var stop = new CancellationTokenSource();
            var churn = Task.Run(() => {
                while (!stop.IsCancellationRequested) {
                    guider.AvailableProfiles.Clear();
                    for (var i = 0; i < 50; i++) {
                        guider.AvailableProfiles.Add(new Phd2Profile { Id = i, Name = "p" + i });
                    }
                }
            });
            try {
                for (var i = 0; i < 5000; i++) {
                    await svc.GetAsync(CancellationToken.None).ConfigureAwait(false); // throws on a torn read
                }
            } finally {
                await stop.CancelAsync().ConfigureAwait(false);
                await churn.ConfigureAwait(false);
            }
        }

        [Test]
        public async Task The_guider_state_carries_the_calibration_leg_until_calibration_ends() {
            var (fake, svc) = await ConnectedServiceAsync().ConfigureAwait(false);
            await using var _ = fake;
            using var __ = svc;
            await fake.BroadcastAsync(PhdEvents.StartCalibration()).ConfigureAwait(false);
            var calibrating = new JsonObject {
                ["Event"] = "Calibrating", ["Timestamp"] = 1.0, ["Host"] = "fake", ["Inst"] = 1,
                ["Mount"] = "Mount", ["dir"] = "North", ["step"] = 7, ["dist"] = 11.94, ["dx"] = -4.7, ["dy"] = 13.4,
                ["pos"] = new JsonArray(512.0, 384.0), ["State"] = "North",
            };
            await fake.BroadcastAsync(calibrating).ConfigureAwait(false);
            Assert.That(await WaitUntilAsync(() => svc.GetAsync(CancellationToken.None).Result?.Runtime.CalibrationStep == 7)
                .ConfigureAwait(false), Is.True, "the step reached the guider state");
            var runtime = (await svc.GetAsync(CancellationToken.None).ConfigureAwait(false))!.Runtime;
            Assert.That(runtime.State, Is.EqualTo("calibrating"));
            Assert.That(runtime.CalibrationDirection, Is.EqualTo("North"));
            Assert.That(runtime.CalibrationDistancePx, Is.EqualTo(11.9), "rounded to 0.1 px");

            // The guider reporting another state without a CalibrationComplete this client saw (it
            // finished while the link was down): the leg is not reported outside calibrating.
            await fake.BroadcastAsync(PhdEvents.AppState("Guiding")).ConfigureAwait(false);
            Assert.That(await WaitUntilAsync(() => svc.GetAsync(CancellationToken.None).Result?.Runtime.CalibrationStep is null)
                .ConfigureAwait(false), Is.True, "no leg outside calibrating");
            Assert.That((await svc.GetAsync(CancellationToken.None).ConfigureAwait(false))!.Runtime.State, Is.EqualTo("guiding"));

            await fake.BroadcastAsync(PhdEvents.CalibrationComplete()).ConfigureAwait(false);
            Assert.That(await WaitUntilAsync(() => svc.GetAsync(CancellationToken.None).Result?.Runtime.CalibrationStep is null)
                .ConfigureAwait(false), Is.True, "CalibrationComplete clears the leg");
            runtime = (await svc.GetAsync(CancellationToken.None).ConfigureAwait(false))!.Runtime;
            Assert.That((runtime.CalibrationDirection, runtime.CalibrationDistancePx), Is.EqualTo(((string?)null, (double?)null)));
        }

        private static JsonObject CalibratingStep(string dir, int step, double dist) => new() {
            ["Event"] = "Calibrating", ["Timestamp"] = 1.0, ["Host"] = "fake", ["Inst"] = 1,
            ["Mount"] = "Mount", ["dir"] = dir, ["step"] = step, ["dist"] = dist, ["State"] = dir,
        };

        [Test]
        public async Task The_guider_state_carries_the_calibration_target_from_the_guiders_profile_setup() {
            var (fake, svc) = await ConnectedServiceAsync().ConfigureAwait(false);
            await using var _ = fake;
            using var __ = svc;
            fake.OnRpc("get_profile_setup", _ => new JsonObject { ["multistar_enabled"] = true, ["calibration_distance"] = 25 });
            await fake.BroadcastAsync(PhdEvents.StartCalibration()).ConfigureAwait(false);
            await fake.BroadcastAsync(CalibratingStep("West", 3, 11.94)).ConfigureAwait(false);
            Assert.That(await WaitUntilAsync(() => svc.GetAsync(CancellationToken.None).Result?.Runtime.CalibrationTargetPx == 25)
                .ConfigureAwait(false), Is.True, "the target reached the guider state during the leg");
            Assert.That((await svc.GetAsync(CancellationToken.None).ConfigureAwait(false))!.Runtime.CalibrationStep, Is.EqualTo(3));

            await fake.BroadcastAsync(CalibratingStep("East", 4, 2.0)).ConfigureAwait(false);
            Assert.That(await WaitUntilAsync(() => svc.GetAsync(CancellationToken.None).Result?.Runtime.CalibrationStep == 4)
                .ConfigureAwait(false), Is.True);
            Assert.That((await svc.GetAsync(CancellationToken.None).ConfigureAwait(false))!.Runtime.CalibrationTargetPx, Is.EqualTo(25), "every leg of the run carries the target");
            Assert.That(fake.ReceivedMethods.Count(m => m == "get_profile_setup"), Is.EqualTo(1), "read once per run, not per step or poll");

            await fake.BroadcastAsync(PhdEvents.CalibrationComplete()).ConfigureAwait(false);
            Assert.That(await WaitUntilAsync(() => svc.GetAsync(CancellationToken.None).Result?.Runtime.CalibrationTargetPx is null)
                .ConfigureAwait(false), Is.True, "CalibrationComplete clears the target");
        }

        [Test]
        public async Task A_dropped_link_mid_calibration_clears_the_calibration_target() {
            await using var fake = FakeGuider.Start();
            fake.SetOnConnectEvents(PhdEvents.Version(subver: "openastroara-fake"), PhdEvents.AppState("Stopped"));
            fake.OnRpc("get_pixel_scale", JsonValue.Create(1.5));
            fake.OnRpc("get_profile_setup", _ => new JsonObject { ["calibration_distance"] = 25 });
            var profiles = new HeadlessProfileService();
            profiles.ActiveProfile.GuiderSettings.PHD2ServerHost = "127.0.0.1";
            profiles.ActiveProfile.GuiderSettings.PHD2ServerPort = fake.Port;
            using var guider = new PHD2Guider(profiles);
            using (var cts = new CancellationTokenSource(TimeSpan.FromSeconds(60))) {
                Assert.That(await guider.Connect(cts.Token).ConfigureAwait(false), Is.True, "precondition: connected");
            }
            await fake.BroadcastAsync(PhdEvents.StartCalibration()).ConfigureAwait(false);
            await fake.BroadcastAsync(CalibratingStep("East", 3, 4.2)).ConfigureAwait(false);
            Assert.That(await WaitUntilAsync(() => guider.CalibrationTargetPx == 25).ConfigureAwait(false), Is.True,
                "precondition: the target is known");

            fake.DropConnections();
            Assert.That(await WaitUntilAsync(() => !guider.Connected).ConfigureAwait(false), Is.True, "the drop was seen");
            Assert.That(guider.CalibrationTargetPx, Is.Null, "the target went with the link");
        }

        [Test]
        public async Task A_guider_with_no_calibration_distance_or_a_refused_read_leaves_the_target_null_and_the_leg_shows() {
            foreach (var refuse in new[] { false, true }) {
                var (fake, svc) = await ConnectedServiceAsync().ConfigureAwait(false);
                await using var _ = fake;
                using var __ = svc;
                if (refuse) {
                    fake.OnRpc("get_profile_setup", _ => throw new InvalidOperationException("refused"));
                } else {
                    fake.OnRpc("get_profile_setup", _ => new JsonObject { ["multistar_enabled"] = true });
                }
                await fake.BroadcastAsync(PhdEvents.StartCalibration()).ConfigureAwait(false);
                await fake.BroadcastAsync(CalibratingStep("North", 7, 11.94)).ConfigureAwait(false);
                Assert.That(await WaitUntilAsync(() => svc.GetAsync(CancellationToken.None).Result?.Runtime.CalibrationStep == 7)
                    .ConfigureAwait(false), Is.True, $"the leg shows (refused: {refuse})");
                Assert.That(await WaitUntilAsync(() => fake.ReceivedMethods.Contains("get_profile_setup")).ConfigureAwait(false), Is.True,
                    "the read was attempted");
                var runtime = (await svc.GetAsync(CancellationToken.None).ConfigureAwait(false))!.Runtime;
                Assert.That(runtime.CalibrationTargetPx, Is.Null, $"no target (refused: {refuse})");
                Assert.That(runtime.CalibrationDistancePx, Is.EqualTo(11.9));
            }
        }

        [Test]
        public async Task A_dropped_link_mid_calibration_clears_the_calibration_leg() {
            // Review of #1365: only calibration events cleared the leg, so a link that dropped mid-
            // calibration left a stale leg on the guider for the reconnect to report.
            await using var fake = FakeGuider.Start();
            fake.SetOnConnectEvents(PhdEvents.Version(subver: "openastroara-fake"), PhdEvents.AppState("Stopped"));
            fake.OnRpc("get_pixel_scale", JsonValue.Create(1.5));
            var profiles = new HeadlessProfileService();
            profiles.ActiveProfile.GuiderSettings.PHD2ServerHost = "127.0.0.1";
            profiles.ActiveProfile.GuiderSettings.PHD2ServerPort = fake.Port;
            using var guider = new PHD2Guider(profiles);
            using (var cts = new CancellationTokenSource(TimeSpan.FromSeconds(60))) {
                Assert.That(await guider.Connect(cts.Token).ConfigureAwait(false), Is.True, "precondition: connected");
            }
            await fake.BroadcastAsync(new JsonObject {
                ["Event"] = "Calibrating", ["Timestamp"] = 1.0, ["Host"] = "fake", ["Inst"] = 1,
                ["Mount"] = "Mount", ["dir"] = "East", ["step"] = 3, ["dist"] = 4.2,
            }).ConfigureAwait(false);
            Assert.That(await WaitUntilAsync(() => guider.Calibration is not null).ConfigureAwait(false), Is.True,
                "precondition: calibrating");

            fake.DropConnections();
            Assert.That(await WaitUntilAsync(() => !guider.Connected).ConfigureAwait(false), Is.True, "the drop was seen");
            Assert.That(guider.Calibration, Is.Null, "the leg went with the link");
        }

        [Test]
        public async Task An_open_polar_alignment_is_ended_and_its_lease_released_before_guiding() {
            var (fake, svc) = await ConnectedServiceAsync().ConfigureAwait(false);
            await using var _ = fake;
            using var __ = svc;
            fake.OnRpc("get_pa_session", _ => new JsonObject { ["active"] = true, ["expires_in_s"] = 300 });
            fake.OnRpc("set_pa_session", _ => new JsonObject { ["active"] = false });
            var order = new List<string>();
            // The open alignment: a holder of the camera whose stop is "end the alignment".
            Task OpenAlignmentAsync() => svc.Custody.TakeAsync(CameraUse.PolarAlign, svc, _ => {
                lock (order) {
                    order.Add("end-polar-align");
                }
                return Task.CompletedTask;
            }, CancellationToken.None);
            await OpenAlignmentAsync().ConfigureAwait(false);
            var releasesBefore = fake.ReceivedMethods.Count(m => m == "set_pa_session");

            await svc.Custody.TakeForGuidingAsync(svc, CancellationToken.None).ConfigureAwait(false);

            Assert.That(order, Is.EqualTo(new List<string> { "end-polar-align" }), "the alignment is ended first");
            Assert.That(fake.ReceivedMethods.Count(m => m == "set_pa_session"), Is.GreaterThan(releasesBefore), "then the guider's lease is released");

            // Guide pressed by hand (the REST start) takes the same path: end, then release, then guide.
            await OpenAlignmentAsync().ConfigureAwait(false);
            releasesBefore = fake.ReceivedMethods.Count(m => m == "set_pa_session");
            await svc.StartGuidingAsync(idempotencyKey: null, CancellationToken.None).ConfigureAwait(false);
            Assert.That(await WaitUntilAsync(() => order.Count == 2
                    && fake.ReceivedMethods.Count(m => m == "set_pa_session") > releasesBefore).ConfigureAwait(false), Is.True,
                "the manual Guide ended the alignment and released the lease");
        }

        [Test]
        public async Task A_stale_lease_is_released_before_guiding_and_never_stops_the_start() {
            // 2026-10-03: a live-focus loop that died with a daemon restart left the guider's lease standing
            // with nothing holding it, and every guide request after that was refused.
            var (fake, svc) = await ConnectedServiceAsync().ConfigureAwait(false);
            await using var _ = fake;
            using var __ = svc;
            fake.OnRpc("get_pa_session", _ => new JsonObject { ["active"] = true, ["expires_in_s"] = 300 });
            fake.OnRpc("set_pa_session", _ => new JsonObject { ["active"] = false });

            await svc.Custody.TakeForGuidingAsync(svc, CancellationToken.None).ConfigureAwait(false);

            Assert.That(fake.ReceivedMethods, Does.Contain("get_pa_session"));
            Assert.That(fake.ReceivedMethods, Does.Contain("set_pa_session"), "no holder here: the reported lease is stale and released");
        }

        private sealed class RecordingPaResidualLog : IPaResidualLog {
            public List<PaResidualDto> Rows { get; } = new();
            public Task InsertAsync(PaResidualDto result, CancellationToken ct) {
                lock (Rows) {
                    Rows.Add(result);
                }
                return Task.CompletedTask;
            }
            public Task<IReadOnlyList<PaResidualDto>> ListAsync(Guid? sessionId, int limit, CancellationToken ct) =>
                Task.FromResult<IReadOnlyList<PaResidualDto>>(Rows);
        }

        // #1311 — the fake guider set up for a polar-alignment-residual run: connected with a pixel
        // scale, the calibration's Dec rate on get_calibration_data unless withCalibration is false.
        private const double PaRatePxPerSec = 4.0, PaScale = 1.5;

        private sealed class PaRig : IAsyncDisposable {
            public required FakeGuider Fake { get; init; }
            public required GuiderService Svc { get; init; }
            public required RecordingBroadcaster Ws { get; init; }
            public RecordingPaResidualLog Log { get; } = new();

            public List<System.Text.Json.JsonElement> Events => Ws.Of("guider.pa_residual");
            public List<string?> Statuses => Events.Select(e => e.GetProperty("status").GetString()).ToList();

            // Guided frames from `firstFrame` on: the guider corrects 70 % of a steady Dec drift, PHD2's
            // way (a positive offset gets a South pulse). Frames are 2 s apart on the guider's clock.
            // raGrowthPx > 0: RA walks off by that much a frame with every RA pulse at the 2500 ms maximum
            // (a mount that is not tracking), for the first raRunawayFrames frames; then RA is back on the star.
            public async Task GuideAsync(int firstFrame, int frames, double driftPxPerSec = 0.05, double raGrowthPx = 0,
                    int raRunawayFrames = int.MaxValue, double decGrowthPx = 0) {
                var star = 0.0;
                for (var frame = firstFrame; frame < firstFrame + frames; frame++) {
                    var runaway = (raGrowthPx > 0 || decGrowthPx > 0) && frame - firstFrame < raRunawayFrames;
                    var ra = runaway ? raGrowthPx * (frame - firstFrame + 1) : 0;
                    if (decGrowthPx > 0 && runaway) {
                        await Fake.BroadcastAsync(PhdEvents.GuideStep(0, decGrowthPx * (frame - firstFrame + 1), frame: frame,
                            decDurationMs: 2500, decDirection: "South")).ConfigureAwait(false);
                        continue;
                    }
                    var pulseMs = 0.7 * Math.Abs(star) / (PaRatePxPerSec / 1000.0);
                    var direction = star > 0 ? "South" : "North";
                    await Fake.BroadcastAsync(PhdEvents.GuideStep(ra, star, frame: frame, decDurationMs: pulseMs, decDirection: direction,
                        raDurationMs: runaway ? 2500 : 0, raDirection: runaway ? "West" : null)).ConfigureAwait(false);
                    star += (direction == "South" ? -pulseMs : pulseMs) * PaRatePxPerSec / 1000.0 + driftPxPerSec * 2.0;
                }
            }

            public async ValueTask DisposeAsync() {
                Svc.Dispose();
                await Fake.DisposeAsync().ConfigureAwait(false);
            }
        }

        private static async Task<PaRig> StartPaRigAsync(bool withCalibration = true, bool lockShift = false, bool aoConnected = false, bool? mountTracking = null) {
            var fake = FakeGuider.Start();
            fake.SetOnConnectEvents(PhdEvents.Version(subver: "openastroara-fake"), PhdEvents.AppState("Stopped"));
            fake.OnRpc("get_pixel_scale", JsonValue.Create(PaScale));
            fake.OnRpc("get_profile", _ => new JsonObject { ["id"] = 1, ["name"] = "My Equipment" });
            fake.OnRpc("get_profiles", _ => new JsonArray(new JsonObject { ["id"] = 1, ["name"] = "My Equipment" }));
            fake.OnRpc("create_profile", _ => new JsonObject { ["id"] = 5, ["name"] = "Ara", ["selected"] = true });
            fake.OnRpc("get_connected", JsonValue.Create(true));
            if (withCalibration) {
                fake.OnRpc("get_calibration_data", _ => new JsonObject {
                    ["xAngle"] = -114.5, ["xRate"] = 3.2, ["xParity"] = "+",
                    ["yAngle"] = -24.5, ["yRate"] = PaRatePxPerSec, ["yParity"] = "+",
                });
            }
            if (lockShift) {
                fake.OnRpc("get_lock_shift_params", _ => new JsonObject {
                    ["enabled"] = true, ["rate"] = new JsonArray(12.0, -3.0), ["units"] = "arcsec/hr", ["axes"] = "RA/Dec",
                });
            }
            fake.OnRpc("get_current_equipment", _ => new JsonObject {
                ["camera"] = new JsonObject { ["name"] = "ZWO ASI120MM Mini", ["connected"] = true },
                ["mount"] = new JsonObject { ["name"] = "On Camera", ["connected"] = true },
                ["AO"] = aoConnected ? new JsonObject { ["name"] = "SX AO", ["connected"] = true } : null,
            });
            var ws = new RecordingBroadcaster();
            var svc = new GuiderService(new HeadlessProfileService(), NewRecovery(),
                NullLogger<GuiderService>.Instance, Mock.Of<IGuiderProcessSupervisor>(), ws: ws) {
                MountPointing = () => (41.5, -0.75),
                MountTracking = () => mountTracking,
                // Frames 2 s apart on the guider's clock, not the test's.
                PaResidualStepTime = step => step.Frame * 2.0,
            };
            var rig = new PaRig { Fake = fake, Svc = svc, Ws = ws };
            svc.PaResidualLog = rig.Log;
            svc.UsePaResidualTracker(new PaResidualTracker(targetSeconds: 30, minSeconds: 10, progressEverySeconds: 10));
            await svc.ConnectAsync(new GuiderConnectRequestDto("127.0.0.1", fake.Port), idempotencyKey: null, CancellationToken.None)
                .ConfigureAwait(false);
            Assert.That(await WaitUntilAsync(() => svc.ConnectedGuiderOrNull()?.PixelScale > 0).ConfigureAwait(false), Is.True,
                "precondition: the guider's pixel scale was read on connect");
            return rig;
        }

        [Test]
        public async Task The_guiding_assistant_is_not_a_guided_run_no_pa_residual_and_the_state_reads_assistant() {
            // Rig night 2026-10-18, 22:03: PHD2 says "Guiding" for the whole assistant run (corrections off),
            // so a PA residual began on uncorrected drift and the strip read "Guiding".
            await using var rig = await StartPaRigAsync().ConfigureAwait(false);
            rig.Fake.OnRpc("guiding_assistant_start", _ => new JsonObject { ["state"] = "measuring", ["duration_s"] = 60, ["measure_backlash"] = true });
            rig.Fake.OnRpc("guiding_assistant_stop", _ => new JsonObject { ["state"] = "done" });
            rig.Fake.OnRpc("get_app_state", JsonValue.Create("Guiding"));

            await rig.Svc.RequireConnectedGuider().StartGuidingAssistantAsync(60, measureBacklash: true, CancellationToken.None).ConfigureAwait(false);
            await rig.Fake.BroadcastAsync(PhdEvents.AppState("Guiding")).ConfigureAwait(false);
            await rig.Fake.BroadcastAsync(PhdEvents.StartGuiding()).ConfigureAwait(false);
            await rig.GuideAsync(firstFrame: 1, frames: 20).ConfigureAwait(false);
            Assert.That(await WaitUntilAsync(() => rig.Svc.GetAsync(CancellationToken.None).Result?.Runtime.State == "assistant").ConfigureAwait(false),
                Is.True, "the state on the wire is the assistant, not guiding");
            await Task.Delay(300).ConfigureAwait(false);
            Assert.That(rig.Events, Is.Empty, "no PA residual from the assistant's uncorrected drift");

            // The assistant ends on its own (the dialog may be closed, nothing polls get_status): the
            // guider's Done event alone clears the flag, and a real guided run afterwards measures as before.
            await rig.Fake.BroadcastAsync(new JsonObject { ["Event"] = "GuidingAssistantDone", ["state"] = "done" }).ConfigureAwait(false);
            Assert.That(await WaitUntilAsync(() => !rig.Svc.RequireConnectedGuider().GuidingAssistantActive).ConfigureAwait(false), Is.True, "Done clears the run flag without an RPC");
            await rig.Fake.BroadcastAsync(PhdEvents.GuidingStopped()).ConfigureAwait(false);
            await rig.Fake.BroadcastAsync(PhdEvents.StartGuiding()).ConfigureAwait(false);
            await rig.GuideAsync(firstFrame: 1, frames: 20).ConfigureAwait(false);
            Assert.That(await WaitUntilAsync(() => rig.Statuses.Contains("done")).ConfigureAwait(false), Is.True, "the guided run's residual was published");
            Assert.That((await rig.Svc.GetAsync(CancellationToken.None).ConfigureAwait(false))!.Runtime.State, Is.EqualTo("guiding"));
        }

        [Test]
        public async Task A_guided_run_reports_the_polar_alignment_residual_from_its_dec_drift() {
            // #1311 — end to end through the real PHD2Guider: guiding starts, the guider corrects a steady
            // Dec drift, and the daemon rebuilds that drift from the offsets plus the pulses (the
            // calibration's Dec rate from get_calibration_data), publishes it and logs it.
            // 0.05 px/s × 60 × 1.5″/px = 4.5″/min → 17.1′.
            await using var rig = await StartPaRigAsync().ConfigureAwait(false);
            var session = Guid.NewGuid();
            rig.Svc.ActiveRunSession = () => session;

            await rig.Fake.BroadcastAsync(PhdEvents.StartGuiding()).ConfigureAwait(false);
            await rig.GuideAsync(firstFrame: 1, frames: 20).ConfigureAwait(false);

            Assert.That(await WaitUntilAsync(() => rig.Statuses.Contains("done")).ConfigureAwait(false), Is.True,
                "the run's residual was published");
            Assert.That(rig.Statuses[0], Is.EqualTo("measuring"), "guiding started → measuring");
            var done = rig.Events.Single(e => e.GetProperty("status").GetString() == "done");
            Assert.That(done.GetProperty("drift_arcsec_per_min").GetDouble(), Is.EqualTo(4.5).Within(1e-6));
            Assert.That(done.GetProperty("pa_error_min_arcmin").GetDouble(),
                Is.EqualTo(4.5 * PaResidualEstimator.ArcminPerArcsecPerMin).Within(1e-5));
            Assert.That(done.GetProperty("reliable").GetBoolean(), Is.True);
            Assert.That(done.GetProperty("hour_angle_hours").GetDouble(), Is.EqualTo(-0.75));
            Assert.That(done.GetProperty("session_id").GetGuid(), Is.EqualTo(session));

            Assert.That(await WaitUntilAsync(() => rig.Log.Rows.Count == 1).ConfigureAwait(false), Is.True, "logged once");
            var status = await rig.Svc.GetAsync(CancellationToken.None).ConfigureAwait(false);
            Assert.That(status!.Runtime.PaResidual?.Status, Is.EqualTo("done"), "a reconnecting client reads it from GET");
            Assert.That(rig.Fake.ReceivedMethods, Does.Contain("get_calibration_data"));
        }

        // #2072 — a settle's recovery: the star pulled onto the lock position, every Dec pulse South.
        private static async Task SettleRecoveryAsync(PaRig rig, int firstFrame, int frames) {
            for (var frame = firstFrame; frame < firstFrame + frames; frame++) {
                await rig.Fake.BroadcastAsync(PhdEvents.GuideStep(0, 4.0, frame: frame, decDurationMs: 2000, decDirection: "South"))
                    .ConfigureAwait(false);
            }
        }

        private static async Task AssertMeasuredTheCleanDriftOnlyAsync(PaRig rig) {
            Assert.That(await WaitUntilAsync(() => rig.Statuses.Contains("done")).ConfigureAwait(false), Is.True,
                "the run's residual was published");
            var done = rig.Events.Single(e => e.GetProperty("status").GetString() == "done");
            Assert.That(done.GetProperty("drift_arcsec_per_min").GetDouble(), Is.EqualTo(4.5).Within(1e-6),
                "the settle's one-sided Dec pulses are not drift");
        }

        [Test]
        public async Task A_start_settle_recovery_through_the_guider_is_left_out_of_the_pa_residual() {
            // #2072 — PHD2 order for a guide with settle: StartGuiding, SettleBegin, then the settle's frames, SettleDone.
            await using var rig = await StartPaRigAsync().ConfigureAwait(false);

            await rig.Fake.BroadcastAsync(PhdEvents.StartGuiding()).ConfigureAwait(false);
            await rig.Fake.BroadcastAsync(PhdEvents.SettleBegin()).ConfigureAwait(false);
            await SettleRecoveryAsync(rig, firstFrame: 1, frames: 10).ConfigureAwait(false);
            await rig.Fake.BroadcastAsync(PhdEvents.SettleDone()).ConfigureAwait(false);
            await rig.GuideAsync(firstFrame: 11, frames: 20).ConfigureAwait(false);

            await AssertMeasuredTheCleanDriftOnlyAsync(rig).ConfigureAwait(false);
        }

        [Test]
        public async Task The_rig_order_guiding_restart_then_dither_measures_only_the_settled_frames() {
            // Rig night 2026-11-22: a re-center slew stopped guiding; the Dither restarted it (its settle), then dithered.
            await using var rig = await StartPaRigAsync().ConfigureAwait(false);

            await rig.Fake.BroadcastAsync(PhdEvents.GuidingStopped()).ConfigureAwait(false);
            await rig.Fake.BroadcastAsync(PhdEvents.StartGuiding()).ConfigureAwait(false);
            await rig.Fake.BroadcastAsync(PhdEvents.SettleBegin()).ConfigureAwait(false);
            await SettleRecoveryAsync(rig, firstFrame: 1, frames: 10).ConfigureAwait(false);
            await rig.Fake.BroadcastAsync(PhdEvents.SettleDone()).ConfigureAwait(false);
            await rig.GuideAsync(firstFrame: 11, frames: 8).ConfigureAwait(false);
            await rig.Fake.BroadcastAsync(PhdEvents.GuidingDithered(2.5, -1.0)).ConfigureAwait(false);
            await rig.Fake.BroadcastAsync(PhdEvents.SettleBegin()).ConfigureAwait(false);
            await SettleRecoveryAsync(rig, firstFrame: 19, frames: 5).ConfigureAwait(false);
            await rig.Fake.BroadcastAsync(PhdEvents.SettleDone()).ConfigureAwait(false);
            await rig.GuideAsync(firstFrame: 24, frames: 20).ConfigureAwait(false);

            await AssertMeasuredTheCleanDriftOnlyAsync(rig).ConfigureAwait(false);
        }

        [Test]
        public async Task A_run_whose_RA_runs_away_is_not_a_polar_alignment_measurement() {
            // The mount is not tracking: RA walks off 0.25 px a frame and every RA pulse sits at the 2500 ms
            // maximum without catching it, while the Dec drift is the #1311 test's. Not a PA signal.
            await using var rig = await StartPaRigAsync().ConfigureAwait(false);

            await rig.Fake.BroadcastAsync(PhdEvents.StartGuiding()).ConfigureAwait(false);
            await rig.GuideAsync(firstFrame: 1, frames: 20, raGrowthPx: 0.25).ConfigureAwait(false);

            Assert.That(await WaitUntilAsync(() => rig.Statuses.Contains("unavailable")).ConfigureAwait(false), Is.True);
            await Task.Delay(300).ConfigureAwait(false);
            Assert.That(rig.Statuses, Does.Not.Contain("done"));
            Assert.That(rig.Events.Last().GetProperty("reason").GetString(), Is.EqualTo("guiding_not_holding"));
            Assert.That(rig.Log.Rows, Is.Empty);
        }

        [Test]
        public async Task A_run_whose_Dec_runs_away_is_not_a_polar_alignment_measurement() {
            await using var rig = await StartPaRigAsync().ConfigureAwait(false);

            await rig.Fake.BroadcastAsync(PhdEvents.StartGuiding()).ConfigureAwait(false);
            await rig.GuideAsync(firstFrame: 1, frames: 20, decGrowthPx: 0.5).ConfigureAwait(false);

            Assert.That(await WaitUntilAsync(() => rig.Statuses.Contains("unavailable")).ConfigureAwait(false), Is.True);
            await Task.Delay(300).ConfigureAwait(false);
            Assert.That(rig.Statuses, Does.Not.Contain("done"));
            Assert.That(rig.Events.Last().GetProperty("reason").GetString(), Is.EqualTo("guiding_not_holding"));
            Assert.That(rig.Log.Rows, Is.Empty);
        }

        [Test]
        public async Task A_short_pulse_limited_burst_that_recovers_is_still_measured() {
            await using var rig = await StartPaRigAsync().ConfigureAwait(false);

            await rig.Fake.BroadcastAsync(PhdEvents.StartGuiding()).ConfigureAwait(false);
            await rig.GuideAsync(firstFrame: 1, frames: 20, raGrowthPx: 0.25, raRunawayFrames: 5).ConfigureAwait(false);

            Assert.That(await WaitUntilAsync(() => rig.Statuses.Contains("done")).ConfigureAwait(false), Is.True,
                "five limited frames that recover are a gust, not a runaway");
            Assert.That(rig.Statuses, Does.Not.Contain("unavailable"));
            Assert.That(await WaitUntilAsync(() => rig.Log.Rows.Count == 1).ConfigureAwait(false), Is.True);
        }

        [Test]
        public async Task A_settle_that_failed_during_the_run_makes_it_unavailable() {
            await using var rig = await StartPaRigAsync().ConfigureAwait(false);

            await rig.Fake.BroadcastAsync(PhdEvents.StartGuiding()).ConfigureAwait(false);
            await rig.GuideAsync(firstFrame: 1, frames: 3).ConfigureAwait(false);
            await rig.Fake.BroadcastAsync(PhdEvents.SettleDone(status: 1, error: "timed-out waiting for guider to settle")).ConfigureAwait(false);
            await rig.GuideAsync(firstFrame: 4, frames: 20).ConfigureAwait(false);

            Assert.That(await WaitUntilAsync(() => rig.Statuses.Contains("unavailable")).ConfigureAwait(false), Is.True);
            await Task.Delay(300).ConfigureAwait(false);
            Assert.That(rig.Statuses, Does.Not.Contain("done"));
            Assert.That(rig.Events.Last().GetProperty("reason").GetString(), Is.EqualTo("settle_failed"));
            Assert.That(rig.Log.Rows, Is.Empty);
        }

        [Test]
        public async Task A_lost_star_during_a_settle_makes_the_run_unavailable_as_a_failed_settle() {
            await using var rig = await StartPaRigAsync().ConfigureAwait(false);

            await rig.Fake.BroadcastAsync(PhdEvents.StartGuiding()).ConfigureAwait(false);
            await rig.GuideAsync(firstFrame: 1, frames: 3).ConfigureAwait(false);
            await rig.Fake.BroadcastAsync(PhdEvents.SettleDone(status: 1, error: "lost the star")).ConfigureAwait(false);
            await rig.GuideAsync(firstFrame: 4, frames: 20).ConfigureAwait(false);

            Assert.That(await WaitUntilAsync(() => rig.Statuses.Contains("unavailable")).ConfigureAwait(false), Is.True);
            await Task.Delay(300).ConfigureAwait(false);
            Assert.That(rig.Statuses, Does.Not.Contain("done"));
            Assert.That(rig.Events.Last().GetProperty("reason").GetString(), Is.EqualTo("settle_failed"));
        }

        [Test]
        public async Task A_stopped_capturing_settle_does_not_make_the_run_unavailable() {
            await using var rig = await StartPaRigAsync().ConfigureAwait(false);

            await rig.Fake.BroadcastAsync(PhdEvents.StartGuiding()).ConfigureAwait(false);
            await rig.GuideAsync(firstFrame: 1, frames: 3).ConfigureAwait(false);
            await rig.Fake.BroadcastAsync(PhdEvents.SettleDone(status: 1, error: "Stopped capturing")).ConfigureAwait(false);
            await rig.GuideAsync(firstFrame: 4, frames: 20).ConfigureAwait(false);

            Assert.That(await WaitUntilAsync(() => rig.Statuses.Contains("done")).ConfigureAwait(false), Is.True);
            Assert.That(rig.Statuses, Does.Not.Contain("unavailable"));
        }

        [Test]
        public async Task A_run_that_began_with_the_mount_not_tracking_keeps_that_reason_when_RA_runs_away() {
            await using var rig = await StartPaRigAsync(mountTracking: false).ConfigureAwait(false);

            await rig.Fake.BroadcastAsync(PhdEvents.StartGuiding()).ConfigureAwait(false);
            await rig.GuideAsync(firstFrame: 1, frames: 30, raGrowthPx: 0.25).ConfigureAwait(false);

            Assert.That(await WaitUntilAsync(() => rig.Statuses.Contains("unavailable")).ConfigureAwait(false), Is.True);
            await Task.Delay(300).ConfigureAwait(false);
            Assert.That(rig.Events.Last().GetProperty("reason").GetString(), Is.EqualTo("mount_not_tracking"));
            Assert.That(rig.Statuses.Count(s => s == "unavailable"), Is.EqualTo(1));
        }

        [Test]
        public async Task A_mount_that_is_not_tracking_when_the_run_starts_makes_it_unavailable() {
            await using var rig = await StartPaRigAsync(mountTracking: false).ConfigureAwait(false);

            await rig.Fake.BroadcastAsync(PhdEvents.StartGuiding()).ConfigureAwait(false);
            await rig.GuideAsync(firstFrame: 1, frames: 20).ConfigureAwait(false);

            Assert.That(await WaitUntilAsync(() => rig.Statuses.Contains("unavailable")).ConfigureAwait(false), Is.True);
            await Task.Delay(300).ConfigureAwait(false);
            Assert.That(rig.Statuses, Does.Not.Contain("done"));
            Assert.That(rig.Events.Last().GetProperty("reason").GetString(), Is.EqualTo("mount_not_tracking"));
            Assert.That(rig.Log.Rows, Is.Empty);
        }

        [Test]
        public async Task Lock_shift_makes_the_run_unavailable_and_it_stays_so_when_guiding_stops_early() {
            await using var rig = await StartPaRigAsync(lockShift: true).ConfigureAwait(false);
            Assert.That(await WaitUntilAsync(() => rig.Svc.RequireConnectedGuider().ShiftEnabled).ConfigureAwait(false), Is.True,
                "precondition: the connect read the lock-shift parameters");

            await rig.Fake.BroadcastAsync(PhdEvents.StartGuiding()).ConfigureAwait(false);
            await rig.GuideAsync(firstFrame: 1, frames: 3).ConfigureAwait(false);
            await rig.Fake.BroadcastAsync(PhdEvents.GuidingStopped()).ConfigureAwait(false);

            Assert.That(await WaitUntilAsync(() => rig.Events.Count >= 1).ConfigureAwait(false), Is.True);
            await Task.Delay(300).ConfigureAwait(false);
            Assert.That(rig.Statuses, Has.Count.EqualTo(1).And.All.EqualTo("unavailable"), "no measuring, no idle after the early stop");
            Assert.That(rig.Events[0].GetProperty("reason").GetString(), Is.EqualTo("lock_shift"));
            Assert.That(rig.Fake.ReceivedMethods, Does.Not.Contain("get_calibration_data"));
            Assert.That(rig.Log.Rows, Is.Empty);
        }

        [Test]
        public async Task An_adaptive_optics_unit_makes_the_run_unavailable() {
            await using var rig = await StartPaRigAsync(aoConnected: true).ConfigureAwait(false);

            await rig.Fake.BroadcastAsync(PhdEvents.StartGuiding()).ConfigureAwait(false);
            Assert.That(await WaitUntilAsync(() => rig.Statuses.Contains("unavailable")).ConfigureAwait(false), Is.True);
            await rig.GuideAsync(firstFrame: 1, frames: 20).ConfigureAwait(false);
            await Task.Delay(300).ConfigureAwait(false);

            Assert.That(rig.Statuses, Does.Not.Contain("done"), "AO steps are not mount pulses");
            Assert.That(rig.Events.Last().GetProperty("reason").GetString(), Is.EqualTo("ao"));
            Assert.That(rig.Log.Rows, Is.Empty);
        }

        [Test]
        public async Task Without_calibration_data_the_run_ends_unavailable() {
            await using var rig = await StartPaRigAsync(withCalibration: false).ConfigureAwait(false);

            await rig.Fake.BroadcastAsync(PhdEvents.StartGuiding()).ConfigureAwait(false);
            await rig.GuideAsync(firstFrame: 1, frames: 20).ConfigureAwait(false);

            Assert.That(await WaitUntilAsync(() => rig.Statuses.Contains("unavailable")).ConfigureAwait(false), Is.True);
            Assert.That(rig.Events.Last().GetProperty("reason").GetString(), Is.EqualTo("no_calibration"));
            Assert.That(rig.Log.Rows, Is.Empty);
        }

        [Test]
        public async Task Guiding_stopped_early_shows_idle_then_the_previous_result() {
            await using var rig = await StartPaRigAsync().ConfigureAwait(false);

            // No earlier result: the dropped measurement clears the readout.
            await rig.Fake.BroadcastAsync(PhdEvents.StartGuiding()).ConfigureAwait(false);
            await rig.GuideAsync(firstFrame: 1, frames: 2).ConfigureAwait(false);
            await rig.Fake.BroadcastAsync(PhdEvents.GuidingStopped()).ConfigureAwait(false);
            Assert.That(await WaitUntilAsync(() => rig.Statuses.Contains("idle")).ConfigureAwait(false), Is.True);
            Assert.That((await rig.Svc.GetAsync(CancellationToken.None).ConfigureAwait(false))!.Runtime.PaResidual, Is.Null);

            // A full run, then one stopped early: the full run's result is shown again.
            await rig.Fake.BroadcastAsync(PhdEvents.StartGuiding()).ConfigureAwait(false);
            await rig.GuideAsync(firstFrame: 100, frames: 20).ConfigureAwait(false);
            Assert.That(await WaitUntilAsync(() => rig.Statuses.Contains("done")).ConfigureAwait(false), Is.True);
            var doneId = rig.Events.Single(e => e.GetProperty("status").GetString() == "done").GetProperty("id").GetGuid();
            await rig.Fake.BroadcastAsync(PhdEvents.GuidingStopped()).ConfigureAwait(false);
            await rig.Fake.BroadcastAsync(PhdEvents.StartGuiding()).ConfigureAwait(false);
            await rig.GuideAsync(firstFrame: 200, frames: 2).ConfigureAwait(false);
            await rig.Fake.BroadcastAsync(PhdEvents.GuidingStopped()).ConfigureAwait(false);

            Assert.That(await WaitUntilAsync(() => rig.Events.Count(e => e.GetProperty("status").GetString() == "done") == 2)
                .ConfigureAwait(false), Is.True, "the earlier result is republished");
            Assert.That(rig.Events.Last().GetProperty("id").GetGuid(), Is.EqualTo(doneId));
            var runtime = (await rig.Svc.GetAsync(CancellationToken.None).ConfigureAwait(false))!.Runtime;
            Assert.That(runtime.PaResidual?.Id, Is.EqualTo(doneId));
        }

        [Test]
        public async Task A_connect_naming_a_DIFFERENT_target_reconnects_instead_of_no_op() {
            // The wizard's Test connection while the daemon is still linked to the OLD
            // profile's guider: an idempotent no-op accept here would false-positive
            // ('connected' status + the NEW host in the UI message). A different target
            // must tear down the live session and dial the new host:port.
            await using var fakeA = FakeGuider.Start();
            fakeA.SetOnConnectEvents(PhdEvents.Version(subver: "a"), PhdEvents.AppState("Stopped"));
            await using var fakeB = FakeGuider.Start();
            fakeB.SetOnConnectEvents(PhdEvents.Version(subver: "b"), PhdEvents.AppState("Stopped"));
            var profiles = new HeadlessProfileService();
            using var svc = new GuiderService(profiles, NewRecovery(),
                NullLogger<GuiderService>.Instance, Mock.Of<IGuiderProcessSupervisor>());

            await svc.ConnectAsync(new GuiderConnectRequestDto("127.0.0.1", fakeA.Port),
                idempotencyKey: null, CancellationToken.None).ConfigureAwait(false);
            var spokeA = await WaitUntilAsync(() => fakeA.ReceivedMethods.Count > 0).ConfigureAwait(false);
            Assert.That(spokeA, Is.True, "precondition: the first target must be dialed");

            await svc.ConnectAsync(new GuiderConnectRequestDto("127.0.0.1", fakeB.Port),
                idempotencyKey: null, CancellationToken.None).ConfigureAwait(false);

            var spokeB = await WaitUntilAsync(() => fakeB.ReceivedMethods.Count > 0).ConfigureAwait(false);
            Assert.That(spokeB, Is.True, "a NEW target must actually be dialed, not no-op'd");
            Assert.That(profiles.ActiveProfile.GuiderSettings.PHD2ServerPort, Is.EqualTo(fakeB.Port));
        }

        [Test]
        public async Task A_repeat_connect_to_the_SAME_target_stays_an_idempotent_no_op() {
            await using var fake = FakeGuider.Start();
            fake.SetOnConnectEvents(PhdEvents.Version(subver: "x"), PhdEvents.AppState("Stopped"));
            var profiles = new HeadlessProfileService();
            using var svc = new GuiderService(profiles, NewRecovery(),
                NullLogger<GuiderService>.Instance, Mock.Of<IGuiderProcessSupervisor>());

            await svc.ConnectAsync(new GuiderConnectRequestDto("127.0.0.1", fake.Port),
                idempotencyKey: null, CancellationToken.None).ConfigureAwait(false);
            await WaitUntilAsync(() => fake.ReceivedMethods.Count > 0).ConfigureAwait(false);
            var methodsAfterFirst = fake.ReceivedMethods.Count;

            // Same explicit target + a blank-body repeat: both no-ops (§60.5).
            await svc.ConnectAsync(new GuiderConnectRequestDto("127.0.0.1", fake.Port),
                idempotencyKey: null, CancellationToken.None).ConfigureAwait(false);
            await svc.ConnectAsync(new GuiderConnectRequestDto(),
                idempotencyKey: null, CancellationToken.None).ConfigureAwait(false);

            await Task.Delay(300).ConfigureAwait(false);
            Assert.That(fake.ConnectionCount, Is.EqualTo(1),
                "same-target repeats must not tear down the live session");
            Assert.That(fake.ReceivedMethods.Count, Is.GreaterThanOrEqualTo(methodsAfterFirst));
        }

        [Test]
        public async Task An_explicit_connect_body_still_rewrites_the_profiles_target() {
            var profiles = new HeadlessProfileService();
            using var svc = new GuiderService(profiles, NewRecovery(),
                NullLogger<GuiderService>.Instance, Mock.Of<IGuiderProcessSupervisor>());

            await svc.ConnectAsync(new GuiderConnectRequestDto("sbc.local", 8080),
                idempotencyKey: null, CancellationToken.None).ConfigureAwait(false);

            Assert.That(profiles.ActiveProfile.GuiderSettings.PHD2ServerHost, Is.EqualTo("sbc.local"));
            Assert.That(profiles.ActiveProfile.GuiderSettings.PHD2ServerPort, Is.EqualTo(8080));
        }

        [Test]
        public async Task The_connect_handshake_queries_get_version_for_fork_identification() {
            // §63.9: the real client must run the synchronous get_version handshake on connect so it can
            // tell openastro-guider from stock PHD2 (and read overlap_support). The fake serves the fork
            // result; here we assert the RPC is actually issued end-to-end through the real PHD2Guider.
            await using var fake = FakeGuider.Start();
            fake.SetOnConnectEvents(PhdEvents.Version(subver: "openastroara-fake"), PhdEvents.AppState("Stopped"));
            fake.OnRpc("get_version", _ => new JsonObject {
                ["version"] = "2.6.11dev5",
                ["phd_version"] = "2.6.11",
                ["phd_subver"] = "dev5",
                ["msg_version"] = 1,
                ["overlap_support"] = true,
                ["fork"] = "openastro-guider",
            });
            using var svc = new GuiderService(new HeadlessProfileService(), NewRecovery(),
                NullLogger<GuiderService>.Instance, Mock.Of<IGuiderProcessSupervisor>());

            await svc.ConnectAsync(new GuiderConnectRequestDto("127.0.0.1", fake.Port), idempotencyKey: null, CancellationToken.None)
                .ConfigureAwait(false);

            var asked = await WaitUntilAsync(() => System.Linq.Enumerable.Contains(fake.ReceivedMethods, "get_version")).ConfigureAwait(false);
            Assert.That(asked, Is.True, "the §63.9 connect handshake must call get_version for fork identification");
        }

        [Test]
        public async Task Twin_profile_is_named_after_the_repository_profile_not_the_legacy_store() {
            // §63.4 — the Equipment layer's legacy store is always named "Default"; the twin must
            // carry the MULTI-PROFILE repository's active name (what the user called their rig).
            await using var fake = FakeGuider.Start();
            fake.SetOnConnectEvents(PhdEvents.Version(subver: "openastroara-fake"), PhdEvents.AppState("Stopped"));
            string? createdName = null;
            fake.OnRpc("get_profile", _ => new JsonObject { ["id"] = 1, ["name"] = "My Equipment" });
            fake.OnRpc("get_profiles", _ => new JsonArray(new JsonObject { ["id"] = 1, ["name"] = "My Equipment" }));
            fake.OnRpc("create_profile", req => {
                createdName = req["params"]?["name"]?.GetValue<string>();
                return new JsonObject { ["id"] = 5, ["name"] = createdName, ["selected"] = true };
            });
            var araId = Guid.NewGuid();
            using var svc = new GuiderService(new HeadlessProfileService(), NewRecovery(),
                NullLogger<GuiderService>.Instance, Mock.Of<IGuiderProcessSupervisor>(),
                araProfileResolver: () => (araId, "RC91 - Backyard"));
            await svc.ConnectAsync(new GuiderConnectRequestDto("127.0.0.1", fake.Port), idempotencyKey: null, CancellationToken.None)
                .ConfigureAwait(false);
            Assert.That(await PollAsync(svc, d => d.State == EquipmentConnectionState.Connected).ConfigureAwait(false),
                Is.Not.Null, "the guider never reached Connected against the fake");
            Assert.That(await WaitUntilAsync(() => createdName != null).ConfigureAwait(false), Is.True,
                "connect never created the twin profile");
            Assert.That(createdName, Is.EqualTo("RC91 - Backyard"),
                "the twin carries the repository profile's display name, not the legacy 'Default'");
        }

        [Test]
        public async Task A_profile_switch_push_flips_the_daemon_to_the_new_profiles_twin() {
            // §63.4 — POST /profiles/{id}/select fires a guider push; the push's ensure step
            // must land the daemon on the NEW profile's twin (create it here), not keep
            // pushing into the old one.
            await using var fake = FakeGuider.Start();
            fake.SetOnConnectEvents(PhdEvents.Version(subver: "openastroara-fake"), PhdEvents.AppState("Stopped"));
            fake.OnRpc("get_connected", JsonValue.Create(true));
            var created = new List<string?>();
            var selected = new List<string?>();
            var daemonProfiles = new List<(int Id, string Name)> { (1, "Rig A") };
            fake.OnRpc("get_profile", _ => new JsonObject { ["id"] = 1, ["name"] = "Rig A" });
            fake.OnRpc("get_profiles", _ => {
                var arr = new JsonArray();
                foreach (var (pid, name) in daemonProfiles) {
                    arr.Add(new JsonObject { ["id"] = pid, ["name"] = name });
                }
                return arr;
            });
            fake.OnRpc("create_profile", req => {
                var name = req["params"]?["name"]?.GetValue<string>();
                created.Add(name);
                daemonProfiles.Add((daemonProfiles.Count + 1, name ?? ""));
                return new JsonObject { ["id"] = daemonProfiles.Count, ["name"] = name, ["selected"] = true };
            });
            fake.OnRpc("set_profile_by_name", req => {
                selected.Add(req["params"]?["name"]?.GetValue<string>());
                return JsonValue.Create(0);
            });

            var activeAra = (Id: Guid.NewGuid(), Name: "Rig A");
            using var svc = new GuiderService(new HeadlessProfileService(), NewRecovery(),
                NullLogger<GuiderService>.Instance, Mock.Of<IGuiderProcessSupervisor>(),
                araProfileResolver: () => (activeAra.Id, activeAra.Name));
            await svc.ConnectAsync(new GuiderConnectRequestDto("127.0.0.1", fake.Port), idempotencyKey: null, CancellationToken.None)
                .ConfigureAwait(false);
            Assert.That(await PollAsync(svc, d => d.State == EquipmentConnectionState.Connected).ConfigureAwait(false),
                Is.Not.Null);
            await WaitUntilAsync(() => selected.Count > 0 || created.Count > 0).ConfigureAwait(false);
            created.Clear();
            selected.Clear();

            // The ARA-side profile switch (what /profiles/{id}/select performs) then a push.
            activeAra = (Guid.NewGuid(), "Rig B");
            await svc.PushGuiderProfileAsync(idempotencyKey: null, CancellationToken.None).ConfigureAwait(false);

            Assert.That(created, Does.Contain("Rig B"),
                "the push's ensure step must create the NEW profile's twin on the daemon");
        }

        [Test]
        public async Task The_guiders_own_answer_corrects_a_state_no_event_updated() {
            // Rig, 2026-11-04: a stop while settling with the star lost made PHD2 send only SettleDone, no
            // AppState or LoopingExposuresStopped, so the daemon said star_lost for good while PHD2's own
            // get_app_state (pinged every few seconds) said Stopped.
            await using var fake = FakeGuider.Start();
            fake.SetOnConnectEvents(PhdEvents.Version(subver: "openastroara-fake"), PhdEvents.AppState("LostLock"));
            fake.OnRpc("get_app_state", JsonValue.Create("Stopped"));
            using var svc = new GuiderService(new HeadlessProfileService(), NewRecovery(),
                NullLogger<GuiderService>.Instance, Mock.Of<IGuiderProcessSupervisor>());
            await svc.ConnectAsync(new GuiderConnectRequestDto("127.0.0.1", fake.Port), idempotencyKey: null, CancellationToken.None)
                .ConfigureAwait(false);
            Assert.That(await PollAsync(svc, d => d.Runtime?.State == "star_lost").ConfigureAwait(false), Is.Not.Null,
                "precondition: the event said the star was lost");

            Assert.That(await svc.RequireConnectedGuider().PingAsync().ConfigureAwait(false), Is.True);

            Assert.That(await PollAsync(svc, d => d.Runtime?.State == "stopped").ConfigureAwait(false), Is.Not.Null,
                "the guider's own Stopped wins over the stale star_lost");
        }

        [TestCase("Looping")]
        [TestCase("Selected")]
        [TestCase("Paused")] // ALP-5018: a paused guider refused Stop and Emergency Stop too
        public async Task Stop_stops_a_guider_looping_on_a_star_or_paused_not_only_one_guiding(string appState) {
            // iPad, 2026-11-04: Stop in Guide mode (and Emergency Stop, which calls the same stop) did nothing
            // while the guide routine was still looping or had picked its star, or while the guider was paused
            // (ALP-5018): StopGuiding skips every state but Guiding, Calibrating and LostLock.
            await using var fake = FakeGuider.Start();
            fake.SetOnConnectEvents(PhdEvents.Version(subver: "openastroara-fake"), PhdEvents.AppState(appState));
            fake.OnRpc("get_app_state", JsonValue.Create(appState));
            using var svc = new GuiderService(new HeadlessProfileService(), NewRecovery(),
                NullLogger<GuiderService>.Instance, Mock.Of<IGuiderProcessSupervisor>());
            await svc.ConnectAsync(new GuiderConnectRequestDto("127.0.0.1", fake.Port), idempotencyKey: null, CancellationToken.None)
                .ConfigureAwait(false);
            Assert.That(await PollAsync(svc, d => d.State == EquipmentConnectionState.Connected).ConfigureAwait(false), Is.Not.Null,
                "precondition: connected");

            await svc.StopGuidingAsync(idempotencyKey: null, CancellationToken.None).ConfigureAwait(false);

            Assert.That(await WaitUntilAsync(() => fake.ReceivedMethods.Contains("stop_capture")).ConfigureAwait(false), Is.True,
                $"Stop sent the guider stop_capture while it was {appState}");
        }

        [Test]
        public async Task Reaches_Connected_and_reflects_live_guiding_events() {
            await using var fake = FakeGuider.Start();
            fake.SetOnConnectEvents(PhdEvents.Version(subver: "openastroara-fake"), PhdEvents.AppState("Stopped"));
            using var svc = new GuiderService(new HeadlessProfileService(), NewRecovery(),
                NullLogger<GuiderService>.Instance, Mock.Of<IGuiderProcessSupervisor>());

            await svc.ConnectAsync(new GuiderConnectRequestDto("127.0.0.1", fake.Port), idempotencyKey: null, CancellationToken.None)
                .ConfigureAwait(false);

            var connected = await PollAsync(svc, d => d.State == EquipmentConnectionState.Connected).ConfigureAwait(false);
            Assert.That(connected, Is.Not.Null, "the service never reached Connected against the fake guider");

            // Guiding state propagates from a live AppState event over the listener connection.
            // The fake sends the raw PHD2 token "Guiding"; GuiderService.MapGuidingState normalizes
            // it to the lowercase §63.2 DTO token "guiding", which is what we assert here.
            // Runtime is null-guarded: it can briefly lag the Connected transition before the
            // first status snapshot populates it, and the predicate should poll-on rather than throw.
            await fake.BroadcastAsync(PhdEvents.AppState("Guiding")).ConfigureAwait(false);
            Assert.That(await PollAsync(svc, d => d.Runtime?.State == "guiding").ConfigureAwait(false), Is.Not.Null,
                "an AppState=Guiding event did not reach the runtime state");

            // RMS accumulates from GuideStep events.
            for (var i = 0; i < 5; i++) {
                var sign = i % 2 == 0 ? 1 : -1; // RMS around the mean: a swing, not a steady offset
                await fake.BroadcastAsync(PhdEvents.GuideStep(raDistanceRaw: sign * 0.4, decDistanceRaw: -sign * 0.4)).ConfigureAwait(false);
            }
            Assert.That(await PollAsync(svc, d => d.Runtime?.RmsTotal is > 0).ConfigureAwait(false), Is.Not.Null,
                "GuideStep events did not accumulate into a non-zero RMS");

            await svc.DisconnectAsync(idempotencyKey: null, CancellationToken.None).ConfigureAwait(false);
            // Disconnect drops the guider session — GetAsync goes back to null (no device), the same
            // contract as before connect (see GuiderServiceTest.GetAsync_returns_null_before_connect).
            var after = await svc.GetAsync(CancellationToken.None).ConfigureAwait(false);
            Assert.That(after, Is.Null, "disconnect should drop the guider so GetAsync returns null");
        }

        private static readonly string[] ExpectedChoiceCameras = ["Alpaca Camera", "Simulator"];
        private static readonly string[] ExpectedChoiceMounts = ["On-camera"];
        private static readonly string[] ExpectedDiscoveredServers = ["192.168.1.154:6800"];

        [Test]
        public async Task Equipment_choices_and_alpaca_discovery_round_trip_through_the_fake() {
            await using var fake = FakeGuider.Start();
            fake.SetOnConnectEvents(PhdEvents.Version(subver: "openastroara-fake"), PhdEvents.AppState("Stopped"));
            // §63.17 — per-slot choices as the daemon serializes them, including the caps "AO" key and an
            // omitted rotator slot (a build without rotator support) which must map to an empty list.
            fake.OnRpc("get_equipment_choices", _ => new JsonObject {
                ["camera"] = new JsonArray("Alpaca Camera", "Simulator"),
                ["mount"] = new JsonArray("On-camera"),
                ["aux_mount"] = new JsonArray(),
                ["AO"] = new JsonArray(),
            });
            fake.OnRpc("discover_alpaca_servers", _ => new JsonArray("192.168.1.154:6800"));
            using var svc = new GuiderService(new HeadlessProfileService(), NewRecovery(),
                NullLogger<GuiderService>.Instance, Mock.Of<IGuiderProcessSupervisor>());

            await svc.ConnectAsync(new GuiderConnectRequestDto("127.0.0.1", fake.Port), idempotencyKey: null, CancellationToken.None)
                .ConfigureAwait(false);
            Assert.That(await PollAsync(svc, d => d.State == EquipmentConnectionState.Connected).ConfigureAwait(false), Is.Not.Null,
                "the service never reached Connected against the fake guider");

            var choices = await svc.GetEquipmentChoicesAsync(CancellationToken.None).ConfigureAwait(false);
            Assert.That(choices, Is.Not.Null, "a connected guider should answer the choices read");
            Assert.That(choices!.Cameras, Is.EqualTo(ExpectedChoiceCameras));
            Assert.That(choices.Mounts, Is.EqualTo(ExpectedChoiceMounts));
            Assert.That(choices.Rotators, Is.Empty, "an omitted slot maps to an empty list, not null");

            var discovery = await svc.DiscoverAlpacaServersAsync(new DiscoverAlpacaServersRequestDto(), CancellationToken.None)
                .ConfigureAwait(false);
            Assert.That(discovery.Servers, Is.EqualTo(ExpectedDiscoveredServers));
            Assert.That(fake.ReceivedMethods, Does.Contain("discover_alpaca_servers"));
        }

        [Test]
        public async Task Alpaca_camera_pixel_size_reads_through_the_fake_with_params() {
            await using var fake = FakeGuider.Start();
            fake.SetOnConnectEvents(PhdEvents.Version(subver: "openastroara-fake"), PhdEvents.AppState("Stopped"));
            JsonNode? seenParams = null;
            // §63.20 — the daemon reads pixelsizex/y from the Alpaca driver and answers {pixel_size, ...}.
            fake.OnRpc("get_alpaca_camera_pixelsize", req => {
                seenParams = req["params"]?.DeepClone();
                return new JsonObject { ["pixel_size"] = 2.9 };
            });
            using var svc = new GuiderService(new HeadlessProfileService(), NewRecovery(),
                NullLogger<GuiderService>.Instance, Mock.Of<IGuiderProcessSupervisor>());
            await svc.ConnectAsync(new GuiderConnectRequestDto("127.0.0.1", fake.Port), idempotencyKey: null, CancellationToken.None)
                .ConfigureAwait(false);
            Assert.That(await PollAsync(svc, d => d.State == EquipmentConnectionState.Connected).ConfigureAwait(false), Is.Not.Null);

            var dto = await svc.GetAlpacaCameraPixelSizeAsync("rc91.lan", 6800, 1, CancellationToken.None)
                .ConfigureAwait(false);
            Assert.That(dto.Connected, Is.True);
            Assert.That(dto.PixelSize, Is.EqualTo(2.9).Within(1e-9));
            Assert.That(seenParams?["host"]?.GetValue<string>(), Is.EqualTo("rc91.lan"));
            Assert.That(seenParams?["port"]?.GetValue<int>(), Is.EqualTo(6800));
            Assert.That(seenParams?["device_number"]?.GetValue<int>(), Is.EqualTo(1));
        }

        [Test]
        public async Task Alpaca_camera_pixel_size_read_failure_is_a_null_not_an_error() {
            await using var fake = FakeGuider.Start();
            fake.SetOnConnectEvents(PhdEvents.Version(subver: "openastroara-fake"), PhdEvents.AppState("Stopped"));
            fake.OnRpc("get_alpaca_camera_pixelsize", _ => throw new InvalidOperationException("simulated daemon rejection"));
            using var svc = new GuiderService(new HeadlessProfileService(), NewRecovery(),
                NullLogger<GuiderService>.Instance, Mock.Of<IGuiderProcessSupervisor>());
            await svc.ConnectAsync(new GuiderConnectRequestDto("127.0.0.1", fake.Port), idempotencyKey: null, CancellationToken.None)
                .ConfigureAwait(false);
            Assert.That(await PollAsync(svc, d => d.State == EquipmentConnectionState.Connected).ConfigureAwait(false), Is.Not.Null);

            var dto = await svc.GetAlpacaCameraPixelSizeAsync(null, null, null, CancellationToken.None)
                .ConfigureAwait(false);
            Assert.That(dto.Connected, Is.True, "the guider link is up even though the read failed");
            Assert.That(dto.PixelSize, Is.Null, "best-effort assist: failure maps to null, never a throw");
        }

        [Test]
        public async Task Profile_push_sends_the_equipment_selections_to_the_fake() {
            await using var fake = FakeGuider.Start();
            fake.SetOnConnectEvents(PhdEvents.Version(subver: "openastroara-fake"), PhdEvents.AppState("Stopped"));
            // The real daemon answers get_connected with a boolean; FakeGuider's generic default (result 0)
            // would make EnsurePHD2EquipmentConnected's bool cast throw.
            fake.OnRpc("get_connected", JsonValue.Create(true));
            var profiles = new HeadlessProfileService();
            var settings = profiles.ActiveProfile.GuiderSettings;
            settings.GuiderCamera = "Alpaca Camera";
            settings.GuiderMount = "On-camera";
            settings.GuiderRotator = "Alpaca Rotator";
            settings.GuiderSetupType = GuiderSettings.OagSetupType; // a rotator only reaches the guider on an OAG
            settings.GuiderAlpacaHost = "192.168.1.20";
            settings.GuiderAlpacaPort = 11111;
            using var svc = new GuiderService(profiles, NewRecovery(),
                NullLogger<GuiderService>.Instance, Mock.Of<IGuiderProcessSupervisor>());

            await svc.ConnectAsync(new GuiderConnectRequestDto("127.0.0.1", fake.Port), idempotencyKey: null, CancellationToken.None)
                .ConfigureAwait(false);
            Assert.That(await PollAsync(svc, d => d.State == EquipmentConnectionState.Connected).ConfigureAwait(false), Is.Not.Null,
                "the service never reached Connected against the fake guider");

            // §63.17 — the on-demand push drives the selection setters over the wire (the connect path
            // already pushed once; the explicit push must send them again).
            var before = fake.ReceivedMethods.Count(m => m == "set_selected_camera");
            var accepted = await svc.PushGuiderProfileAsync("push-1", CancellationToken.None).ConfigureAwait(false);
            Assert.That(accepted.OperationType, Is.EqualTo("guider.profile.push"));
            Assert.That(fake.ReceivedMethods.Count(m => m == "set_selected_camera"), Is.GreaterThan(before),
                "the push should re-send set_selected_camera");
            Assert.That(fake.ReceivedMethods, Does.Contain("set_selected_mount"));
            Assert.That(fake.ReceivedMethods, Does.Contain("set_selected_rotator"));
            Assert.That(fake.ReceivedMethods, Does.Contain("set_alpaca_server"));
            Assert.That(fake.ReceivedMethods, Does.Not.Contain("set_selected_aux_mount"),
                "an unset selection must not be pushed");
        }

        [Test]
        public async Task Profile_push_sends_the_camera_gain_after_the_equipment_reconnects() {
            // Settings → Guider → Save runs the full push: selections in a disconnected window, then a
            // reconnect. The gain must follow the reconnect (the daemon refuses it from a camera that is
            // off) and be reported in guider.profile_pushed.
            await using var fake = FakeGuider.Start();
            fake.SetOnConnectEvents(PhdEvents.Version(subver: "openastroara-fake"), PhdEvents.AppState("Stopped"));
            fake.OnRpc("get_profile", _ => new JsonObject { ["id"] = 1, ["name"] = "My Equipment" });
            fake.OnRpc("get_profiles", _ => new JsonArray(new JsonObject { ["id"] = 1, ["name"] = "My Equipment" }));
            fake.OnRpc("create_profile", _ => new JsonObject { ["id"] = 5, ["name"] = "Ara", ["selected"] = true });
            var connected = false;
            fake.OnRpc("get_connected", _ => JsonValue.Create(connected));
            fake.OnRpc("set_connected", req => { connected = (bool?)req["params"]?[0] ?? connected; return JsonValue.Create(0); });
            var gains = new System.Collections.Concurrent.ConcurrentQueue<(int Gain, bool Connected)>();
            fake.OnRpc("set_camera_gain", req => {
                gains.Enqueue(((int?)req["params"]?[0] ?? -1, connected));
                return JsonValue.Create(0);
            });
            var events = new System.Collections.Concurrent.ConcurrentQueue<(string Type, System.Text.Json.JsonElement Payload)>();
            var ws = new Mock<IWsBroadcaster>();
            ws.Setup(w => w.PublishAsync(It.IsAny<OpenAstroAra.Server.Contracts.WsEvents.WsEvent>(), It.IsAny<System.Text.Json.JsonElement>(), It.IsAny<CancellationToken>()))
                .Callback<OpenAstroAra.Server.Contracts.WsEvents.WsEvent, System.Text.Json.JsonElement, CancellationToken>((t, p, _) => events.Enqueue((t, p.Clone())))
                .Returns(Task.CompletedTask);
            var profiles = new HeadlessProfileService();
            var settings = profiles.ActiveProfile.GuiderSettings;
            settings.GuiderCamera = "Alpaca Camera [192.168.1.20:11111/0]"; // a selection opens the disconnect window
            settings.GuideCameraGain = 35;
            using var svc = new GuiderService(profiles, NewRecovery(),
                NullLogger<GuiderService>.Instance, Mock.Of<IGuiderProcessSupervisor>(), ws.Object);
            await svc.ConnectAsync(new GuiderConnectRequestDto("127.0.0.1", fake.Port), idempotencyKey: null, CancellationToken.None)
                .ConfigureAwait(false);
            Assert.That(await PollAsync(svc, d => d.State == EquipmentConnectionState.Connected).ConfigureAwait(false), Is.Not.Null,
                "the service never reached Connected against the fake guider"); // the gain goes out a moment before that
            Assert.That(await WaitUntilAsync(() => !gains.IsEmpty).ConfigureAwait(false), Is.True,
                "precondition: the connect pushed the gain");
            gains.Clear();
            events.Clear();
            var disconnectsBefore = fake.ReceivedMethods.Count(m => m == "set_connected");

            await svc.PushGuiderProfileAsync("push-gain", CancellationToken.None).ConfigureAwait(false);

            Assert.That(fake.ReceivedMethods.Count(m => m == "set_connected"), Is.GreaterThan(disconnectsBefore),
                "precondition: the full push opened the disconnect window");
            Assert.That(gains, Is.EqualTo(new[] { (35, true) }), "one gain push, sent with the camera reconnected");
            var pushed = events.Where(e => e.Type == "guider.profile_pushed").ToList();
            Assert.That(pushed, Has.Count.EqualTo(1));
            Assert.That(pushed[0].Payload.GetProperty("methods").EnumerateArray().Select(m => m.GetString()),
                Does.Contain("set_camera_gain"));
        }

        [Test]
        public async Task Profile_push_refuses_a_bare_alpaca_selection_and_sends_none_of_it_to_the_guider() {
            // #1306 — the field case: bare "Alpaca Camera"/"Alpaca Mount" with no stored host/port. The
            // push must throw the typed refusal (→ 422) and send none of the selection, rather than leave the
            // guider on localhost:0. The twin still follows (#1665).
            await using var fake = FakeGuider.Start();
            fake.SetOnConnectEvents(PhdEvents.Version(subver: "openastroara-fake"), PhdEvents.AppState("Stopped"));
            fake.OnRpc("get_connected", JsonValue.Create(true));
            var profiles = new HeadlessProfileService();
            using var svc = new GuiderService(profiles, NewRecovery(),
                NullLogger<GuiderService>.Instance, Mock.Of<IGuiderProcessSupervisor>());
            await svc.ConnectAsync(new GuiderConnectRequestDto("127.0.0.1", fake.Port), idempotencyKey: null, CancellationToken.None)
                .ConfigureAwait(false);
            Assert.That(await PollAsync(svc, d => d.State == EquipmentConnectionState.Connected).ConfigureAwait(false), Is.Not.Null,
                "the service never reached Connected against the fake guider");

            // Select AFTER connect so the connect-path push (unchanged, best-effort) is not what is measured.
            var settings = profiles.ActiveProfile.GuiderSettings;
            settings.GuiderCamera = "Alpaca Camera";
            settings.GuiderMount = "Alpaca Mount";
            settings.GuiderAlpacaHost = "";
            settings.GuiderAlpacaPort = 0;
            var before = fake.ReceivedMethods.Count;

            var ex = await Assert.ThrowsAsync<GuiderSelectionInvalidException>(
                () => svc.PushGuiderProfileAsync("push-bare", CancellationToken.None)).ConfigureAwait(false);
            Assert.That(ex!.Message, Does.Contain("guide camera 'Alpaca Camera'"));
            // #1665 — the twin still follows, but no refused selection is sent.
            Assert.That(fake.ReceivedMethods.Skip(before), Does.Not.Contain("set_selected_camera"));
        }

        [Test]
        public async Task Profile_push_refuses_a_guide_camera_that_moved_to_another_number() {
            // #1308 — the stored "Alpaca Camera [127.0.0.1:6800/1]" is pinned to the Mini's UniqueID; after
            // an AlpacaBridge restart camera/1 is the imaging camera. The push must refuse before any RPC.
            await using var fake = FakeGuider.Start();
            fake.SetOnConnectEvents(PhdEvents.Version(subver: "openastroara-fake"), PhdEvents.AppState("Stopped"));
            fake.OnRpc("get_connected", JsonValue.Create(true));
            var alpaca = new Mock<IAlpacaManagementClient>();
            alpaca.Setup(a => a.GetConfiguredDevicesAsync("127.0.0.1", 6800, It.IsAny<CancellationToken>()))
                .ReturnsAsync(new Dictionary<string, AlpacaConfiguredDevice> {
                    ["camera/0"] = new("ZWO ASI120MM Mini", "ZWO_0"),
                    ["camera/1"] = new("ZWO ASI533MC Pro", "ZWO_SN_0c190e111d020900"),
                });
            var profiles = new HeadlessProfileService();
            using var svc = new GuiderService(profiles, NewRecovery(),
                NullLogger<GuiderService>.Instance, Mock.Of<IGuiderProcessSupervisor>(), alpaca: alpaca.Object);
            await svc.ConnectAsync(new GuiderConnectRequestDto("127.0.0.1", fake.Port), idempotencyKey: null, CancellationToken.None)
                .ConfigureAwait(false);
            Assert.That(await PollAsync(svc, d => d.State == EquipmentConnectionState.Connected).ConfigureAwait(false), Is.Not.Null);
            var settings = profiles.ActiveProfile.GuiderSettings;
            settings.GuiderCamera = "Alpaca Camera [127.0.0.1:6800/1]";
            settings.GuiderCameraAlpacaUniqueId = "ZWO_0";
            var before = fake.ReceivedMethods.Count;

            var ex = await Assert.ThrowsAsync<GuiderSelectionInvalidException>(
                () => svc.PushGuiderProfileAsync("push-moved", CancellationToken.None)).ConfigureAwait(false);

            Assert.That(ex!.Message, Does.Contain("has moved").And.Contain("now camera/0"));
            Assert.That(fake.ReceivedMethods.Skip(before), Does.Not.Contain("set_selected_camera"), "the refused selection is not sent");

            // Same server, camera still where it was → the push goes through.
            alpaca.Setup(a => a.GetConfiguredDevicesAsync("127.0.0.1", 6800, It.IsAny<CancellationToken>()))
                .ReturnsAsync(new Dictionary<string, AlpacaConfiguredDevice> {
                    ["camera/0"] = new("ZWO ASI533MC Pro", "ZWO_SN_0c190e111d020900"),
                    ["camera/1"] = new("ZWO ASI120MM Mini", "ZWO_0"),
                });
            var accepted = await svc.PushGuiderProfileAsync("push-ok", CancellationToken.None).ConfigureAwait(false);
            Assert.That(accepted.OperationType, Is.EqualTo("guider.profile.push"));
            Assert.That(fake.ReceivedMethods.Skip(before), Does.Contain("set_selected_camera"));
        }

        [Test]
        public async Task Profile_switch_follow_still_pushes_a_bare_alpaca_selection() {
            // #1306 review r2 — the §63.4 profile-switch follow passes refuseUnservedSelection: false, so a
            // profile saved before the rule (bare "Alpaca Camera", no host/port) still gets its twin and
            // tuning; the guider's own Alpaca server is left as it is.
            await using var fake = FakeGuider.Start();
            fake.SetOnConnectEvents(PhdEvents.Version(subver: "openastroara-fake"), PhdEvents.AppState("Stopped"));
            fake.OnRpc("get_connected", JsonValue.Create(true));
            var profiles = new HeadlessProfileService();
            using var svc = new GuiderService(profiles, NewRecovery(),
                NullLogger<GuiderService>.Instance, Mock.Of<IGuiderProcessSupervisor>());
            await svc.ConnectAsync(new GuiderConnectRequestDto("127.0.0.1", fake.Port), idempotencyKey: null, CancellationToken.None)
                .ConfigureAwait(false);
            Assert.That(await PollAsync(svc, d => d.State == EquipmentConnectionState.Connected).ConfigureAwait(false), Is.Not.Null);
            var settings = profiles.ActiveProfile.GuiderSettings;
            settings.GuiderCamera = "Alpaca Camera";
            settings.GuiderAlpacaHost = "";
            settings.GuiderAlpacaPort = 0;
            var before = fake.ReceivedMethods.Count(m => m == "set_selected_camera");

            var accepted = await svc.PushGuiderProfileAsync(null, CancellationToken.None, refuseUnservedSelection: false).ConfigureAwait(false);

            Assert.That(accepted.OperationType, Is.EqualTo("guider.profile.push"));
            Assert.That(fake.ReceivedMethods.Count(m => m == "set_selected_camera"), Is.GreaterThan(before),
                "the follow path still pushes the selection");
            Assert.That(fake.ReceivedMethods, Does.Not.Contain("set_alpaca_server"),
                "no server is known, so the guider's own stays");
        }

        [Test]
        public async Task Profile_push_surfaces_a_failed_equipment_reconnect_as_a_typed_rpc_error() {
            await using var fake = FakeGuider.Start();
            fake.SetOnConnectEvents(PhdEvents.Version(subver: "openastroara-fake"), PhdEvents.AppState("Stopped"));
            // The realistic §63.17 failure: a just-pushed selection the daemon can't connect. get_connected
            // answers false, then set_connected fails → EnsurePHD2EquipmentConnected returns false → the push
            // must NOT read as success (reviewer-caught bug on #879: 202 while equipment was left off).
            fake.OnRpc("get_connected", JsonValue.Create(false));
            fake.OnRpc("set_connected", _ => throw new InvalidOperationException("simulated: equipment failed to connect"));
            var profiles = new HeadlessProfileService();
            profiles.ActiveProfile.GuiderSettings.GuiderCamera = "Bogus Camera";
            using var svc = new GuiderService(profiles, NewRecovery(),
                NullLogger<GuiderService>.Instance, Mock.Of<IGuiderProcessSupervisor>());

            await svc.ConnectAsync(new GuiderConnectRequestDto("127.0.0.1", fake.Port), idempotencyKey: null, CancellationToken.None)
                .ConfigureAwait(false);
            Assert.That(await PollAsync(svc, d => d.State == EquipmentConnectionState.Connected).ConfigureAwait(false), Is.Not.Null,
                "the service never reached Connected against the fake guider");

            await Assert.ThrowsAsync<GuiderRpcException>(
                () => svc.PushGuiderProfileAsync("push-fail", CancellationToken.None),
                "a push whose equipment reconnect fails must surface, not return 202");
        }

        [Test]
        public async Task Camera_change_push_emits_the_dark_library_invalidated_event() {
            await using var fake = FakeGuider.Start();
            fake.SetOnConnectEvents(PhdEvents.Version(subver: "openastroara-fake"), PhdEvents.AppState("Stopped"));
            fake.OnRpc("get_connected", JsonValue.Create(true));
            // A dark library exists → an actual camera change should invalidate it.
            fake.OnRpc("get_calibration_files_status", _ => new JsonObject { ["profile_id"] = 1, ["dark_library_exists"] = true });
            var events = new System.Collections.Concurrent.ConcurrentQueue<string>();
            var ws = new Mock<IWsBroadcaster>();
            ws.Setup(w => w.PublishAsync(It.IsAny<OpenAstroAra.Server.Contracts.WsEvents.WsEvent>(), It.IsAny<System.Text.Json.JsonElement>(), It.IsAny<CancellationToken>()))
                .Callback<OpenAstroAra.Server.Contracts.WsEvents.WsEvent, System.Text.Json.JsonElement, CancellationToken>((t, _, _) => events.Enqueue(t))
                .Returns(Task.CompletedTask);
            var profiles = new HeadlessProfileService();
            profiles.ActiveProfile.GuiderSettings.GuiderCamera = "Cam A";
            using var svc = new GuiderService(profiles, NewRecovery(),
                NullLogger<GuiderService>.Instance, Mock.Of<IGuiderProcessSupervisor>(), ws.Object);

            await svc.ConnectAsync(new GuiderConnectRequestDto("127.0.0.1", fake.Port), idempotencyKey: null, CancellationToken.None)
                .ConfigureAwait(false);
            Assert.That(await PollAsync(svc, d => d.State == EquipmentConnectionState.Connected).ConfigureAwait(false), Is.Not.Null,
                "the service never reached Connected against the fake guider");

            // First push establishes the baseline — no invalidation (no prior push to differ from).
            await svc.PushGuiderProfileAsync(null, CancellationToken.None).ConfigureAwait(false);
            Assert.That(events, Does.Not.Contain("guider.dark_library.invalidated"),
                "the baseline-establishing first push must not invalidate");

            // Change the camera and push again — NOW the darks belong to the old camera.
            profiles.ActiveProfile.GuiderSettings.GuiderCamera = "Cam B";
            await svc.PushGuiderProfileAsync(null, CancellationToken.None).ConfigureAwait(false);
            Assert.That(events, Does.Contain("guider.profile_pushed"));
            Assert.That(events, Does.Contain("guider.dark_library.invalidated"),
                "a camera-changing push with an existing dark library must emit the invalidation");
        }

        [Test]
        public async Task Ara_tunes_guiding_keeps_the_guide_exposure_when_no_guide_darks_match_the_new_one() {
            await using var fake = FakeGuider.Start();
            fake.SetOnConnectEvents(PhdEvents.Version(subver: "openastroara-fake"), PhdEvents.AppState("Guiding"));
            fake.OnRpc("get_connected", JsonValue.Create(true));
            var profiles = new HeadlessProfileService();
            profiles.ActiveProfile.GuiderSettings.GuideExposureMs = 1000;
            using var svc = new GuiderService(profiles, NewRecovery(),
                NullLogger<GuiderService>.Instance, Mock.Of<IGuiderProcessSupervisor>(), Mock.Of<IWsBroadcaster>());
            var asked = new List<(int Binning, int ExposureMs)>();
            var allow = false;
            svc.GuideSwitchAllowed = (binning, exposureMs, _) => {
                asked.Add((binning, exposureMs));
                return Task.FromResult(allow);
            };
            await svc.ConnectAsync(new GuiderConnectRequestDto("127.0.0.1", fake.Port), idempotencyKey: null, CancellationToken.None)
                .ConfigureAwait(false);
            Assert.That(await PollAsync(svc, d => d.State == EquipmentConnectionState.Connected).ConfigureAwait(false), Is.Not.Null);
            IGuidingTuningRig rig = svc;
            var before = fake.ReceivedMethods.Count;

            var refused = await rig.ApplyAsync(new GuidingTuningValues(0.7, 0.7, 2000), CancellationToken.None).ConfigureAwait(false);
            var sentRefused = fake.ReceivedMethods.Skip(before).ToList();
            await rig.ApplyAsync(new GuidingTuningValues(0.6, 0.7, 1000), CancellationToken.None).ConfigureAwait(false);
            var beforeAllowed = fake.ReceivedMethods.Count;
            allow = true;
            await rig.ApplyAsync(new GuidingTuningValues(0.7, 0.7, 2000), CancellationToken.None).ConfigureAwait(false);

            Assert.That(refused, Is.False, "no matching darks: the exposure stays");
            Assert.That(sentRefused, Has.None.Matches<string>(m => m is "set_exposure" or "set_algo_param"), "nothing is changed in the guider");
            Assert.That(asked, Is.EqualTo(new[] { (1, 2000), (1, 2000) }), "only an exposure change asks the darks");
            Assert.That(fake.ReceivedMethods.Skip(beforeAllowed), Does.Contain("set_exposure"), "matching darks: the exposure moves");
        }

        [Test]
        public async Task Tuning_push_sends_only_runtime_safe_rpcs_and_reports_scope_tuning() {
            // The 07:09 incident: Tune Guiding's Apply ran the FULL push, whose stop_capture +
            // set_connected(false) window stopped guiding mid-run. The tuning push must never open it.
            await using var fake = FakeGuider.Start();
            fake.SetOnConnectEvents(PhdEvents.Version(subver: "openastroara-fake"), PhdEvents.AppState("Stopped"));
            fake.OnRpc("get_connected", JsonValue.Create(true));
            var events = new System.Collections.Concurrent.ConcurrentQueue<(string Type, System.Text.Json.JsonElement Payload)>();
            var ws = new Mock<IWsBroadcaster>();
            ws.Setup(w => w.PublishAsync(It.IsAny<OpenAstroAra.Server.Contracts.WsEvents.WsEvent>(), It.IsAny<System.Text.Json.JsonElement>(), It.IsAny<CancellationToken>()))
                .Callback<OpenAstroAra.Server.Contracts.WsEvents.WsEvent, System.Text.Json.JsonElement, CancellationToken>((t, p, _) => events.Enqueue((t, p.Clone())))
                .Returns(Task.CompletedTask);
            var profiles = new HeadlessProfileService();
            profiles.ActiveProfile.GuiderSettings.GuiderCamera = "Cam A";
            profiles.ActiveProfile.GuiderSettings.RAAggressiveness = 0.8;
            profiles.ActiveProfile.GuiderSettings.GuideExposureMs = 500;
            using var svc = new GuiderService(profiles, NewRecovery(),
                NullLogger<GuiderService>.Instance, Mock.Of<IGuiderProcessSupervisor>(), ws.Object);
            await svc.ConnectAsync(new GuiderConnectRequestDto("127.0.0.1", fake.Port), idempotencyKey: null, CancellationToken.None)
                .ConfigureAwait(false);
            Assert.That(await PollAsync(svc, d => d.State == EquipmentConnectionState.Connected).ConfigureAwait(false), Is.Not.Null,
                "the service never reached Connected against the fake guider");
            var before = fake.ReceivedMethods.Count; // the connect handshake's own RPCs are not under test
            events.Clear();

            await svc.PushGuiderTuningAsync(null, CancellationToken.None).ConfigureAwait(false);

            var sent = fake.ReceivedMethods.Skip(before).ToList();
            Assert.That(sent, Does.Contain("set_exposure"));
            Assert.That(sent, Does.Contain("set_algo_param"));
            Assert.That(sent, Does.Contain("set_camera_gain"), "a gain change in Tune Guiding must reach the guider");
            Assert.That(sent.Where(m => m is "set_connected" or "stop_capture" or "set_profile_setup" or "set_profile"
                    || m.StartsWith("set_selected", StringComparison.Ordinal)),
                Is.Empty, "a tuning push must never open the equipment disconnect window");
            var pushed = events.Where(e => e.Type == "guider.profile_pushed").ToList();
            Assert.That(pushed, Has.Count.EqualTo(1));
            Assert.That(pushed[0].Payload.GetProperty("scope").GetString(), Is.EqualTo("tuning"));
        }

        [Test]
        public async Task Connect_sends_the_profile_camera_gain_once_the_equipment_is_connected() {
            // 2026-10-17: a fresh guider runs its stock 95% gain (ASI290MM at 570 of 600) and guide focus found
            // no stars in pure read noise. The daemon refuses set_camera_gain until the camera is connected, so
            // the gain must follow the equipment connect, never ride the disconnected window.
            await using var fake = FakeGuider.Start();
            fake.SetOnConnectEvents(PhdEvents.Version(subver: "openastroara-fake"), PhdEvents.AppState("Stopped"));
            // The gain belongs to Ara's profile twin, so the profile step must succeed first.
            fake.OnRpc("get_profile", _ => new JsonObject { ["id"] = 1, ["name"] = "My Equipment" });
            fake.OnRpc("get_profiles", _ => new JsonArray(new JsonObject { ["id"] = 1, ["name"] = "My Equipment" }));
            fake.OnRpc("create_profile", _ => new JsonObject { ["id"] = 5, ["name"] = "Ara", ["selected"] = true });
            var connected = false;
            fake.OnRpc("get_connected", _ => JsonValue.Create(connected));
            fake.OnRpc("set_connected", req => { connected = (bool?)req["params"]?[0] ?? connected; return JsonValue.Create(0); });
            var gains = new System.Collections.Concurrent.ConcurrentQueue<(int Gain, bool Connected)>();
            fake.OnRpc("set_camera_gain", req => {
                gains.Enqueue(((int?)req["params"]?[0] ?? -1, connected));
                return JsonValue.Create(0);
            });
            var profiles = new HeadlessProfileService();
            profiles.ActiveProfile.GuiderSettings.GuideCameraGain = 140; // clamped to the daemon's 0..100
            using var svc = new GuiderService(profiles, NewRecovery(),
                NullLogger<GuiderService>.Instance, Mock.Of<IGuiderProcessSupervisor>());

            await svc.ConnectAsync(new GuiderConnectRequestDto("127.0.0.1", fake.Port), idempotencyKey: null, CancellationToken.None)
                .ConfigureAwait(false);
            Assert.That(await PollAsync(svc, d => d.State == EquipmentConnectionState.Connected).ConfigureAwait(false), Is.Not.Null,
                "the service never reached Connected against the fake guider");
            Assert.That(await WaitUntilAsync(() => !gains.IsEmpty).ConfigureAwait(false), Is.True,
                "the connect never sent set_camera_gain");
            Assert.That(gains, Is.EqualTo(new[] { (100, true) }), "one gain push, clamped, sent with the camera connected");
        }

        [Test]
        public async Task Delete_calibration_files_round_trips_through_the_fake() {
            await using var fake = FakeGuider.Start();
            fake.SetOnConnectEvents(PhdEvents.Version(subver: "openastroara-fake"), PhdEvents.AppState("Stopped"));
            // The RPC answers the calibration-files status object (same as get_calibration_files_status).
            fake.OnRpc("delete_calibration_files", req => {
                // §63.17 — flags arrive as explicit named booleans.
                Assert.That((bool?)req["params"]?["delete_dark_library"], Is.True);
                Assert.That((bool?)req["params"]?["delete_defect_map"], Is.False);
                return new JsonObject { ["profile_id"] = 1, ["dark_library_exists"] = false, ["defect_map_exists"] = true };
            });
            using var svc = new GuiderService(new HeadlessProfileService(), NewRecovery(),
                NullLogger<GuiderService>.Instance, Mock.Of<IGuiderProcessSupervisor>());

            await svc.ConnectAsync(new GuiderConnectRequestDto("127.0.0.1", fake.Port), idempotencyKey: null, CancellationToken.None)
                .ConfigureAwait(false);
            Assert.That(await PollAsync(svc, d => d.State == EquipmentConnectionState.Connected).ConfigureAwait(false), Is.Not.Null,
                "the service never reached Connected against the fake guider");

            var status = await svc.DeleteCalibrationFilesAsync(true, false, CancellationToken.None).ConfigureAwait(false);
            Assert.That(status.DarkLibraryExists, Is.False);
            Assert.That(status.DefectMapExists, Is.True, "the kept defect map must survive a darks-only delete");
            Assert.That(fake.ReceivedMethods, Does.Contain("delete_calibration_files"));
        }

        [Test]
        public async Task Reflects_star_lost_when_the_guide_star_is_lost() {
            await using var fake = FakeGuider.Start();
            fake.SetOnConnectEvents(PhdEvents.Version(subver: "openastroara-fake"), PhdEvents.AppState("Stopped"));
            using var svc = new GuiderService(new HeadlessProfileService(), NewRecovery(),
                NullLogger<GuiderService>.Instance, Mock.Of<IGuiderProcessSupervisor>());

            await svc.ConnectAsync(new GuiderConnectRequestDto("127.0.0.1", fake.Port), idempotencyKey: null, CancellationToken.None)
                .ConfigureAwait(false);
            Assert.That(await PollAsync(svc, d => d.State == EquipmentConnectionState.Connected).ConfigureAwait(false), Is.Not.Null,
                "the service never reached Connected against the fake guider");

            await fake.BroadcastAsync(PhdEvents.AppState("Guiding")).ConfigureAwait(false);
            Assert.That(await PollAsync(svc, d => d.Runtime?.State == "guiding").ConfigureAwait(false), Is.Not.Null,
                "an AppState=Guiding event did not reach the runtime state");

            // §42.2 in-band fault: the guider loses the star mid-guiding. PHD2 emits a StarLost
            // event, which PHD2Guider folds into AppState=LostLock → the §63.2 "star_lost" token.
            // The session stays Connected (it's a guiding-quality fault, not a link drop).
            await fake.BroadcastAsync(PhdEvents.StarLost()).ConfigureAwait(false);
            Assert.That(await PollAsync(svc, d => d.Runtime?.State == "star_lost").ConfigureAwait(false), Is.Not.Null,
                "a StarLost event did not surface as the star_lost runtime state");
            var afterLost = await svc.GetAsync(CancellationToken.None).ConfigureAwait(false);
            Assert.That(afterLost?.State, Is.EqualTo(EquipmentConnectionState.Connected),
                "a lost star is a guiding fault, not a disconnect — the link should stay Connected");
        }

        [Test]
        public async Task Looping_a_selected_star_and_settling_reach_their_own_runtime_states() {
            // #1364 item 6 — these used to read "stopped" (looping, star selected) or "guiding" (settling).
            await using var fake = FakeGuider.Start();
            fake.SetOnConnectEvents(PhdEvents.Version(subver: "openastroara-fake"), PhdEvents.AppState("Stopped"));
            using var svc = new GuiderService(new HeadlessProfileService(), NewRecovery(),
                NullLogger<GuiderService>.Instance, Mock.Of<IGuiderProcessSupervisor>());
            await svc.ConnectAsync(new GuiderConnectRequestDto("127.0.0.1", fake.Port), idempotencyKey: null, CancellationToken.None)
                .ConfigureAwait(false);
            Assert.That(await PollAsync(svc, d => d.State == EquipmentConnectionState.Connected).ConfigureAwait(false), Is.Not.Null);

            await fake.BroadcastAsync(PhdEvents.AppState("Looping")).ConfigureAwait(false);
            Assert.That(await PollAsync(svc, d => d.Runtime?.State == "looping").ConfigureAwait(false), Is.Not.Null, "Looping");
            await fake.BroadcastAsync(PhdEvents.AppState("Selected")).ConfigureAwait(false);
            Assert.That(await PollAsync(svc, d => d.Runtime?.State == "star_selected").ConfigureAwait(false), Is.Not.Null, "Selected");
            await fake.BroadcastAsync(PhdEvents.AppState("Guiding")).ConfigureAwait(false);
            Assert.That(await PollAsync(svc, d => d.Runtime?.State == "guiding").ConfigureAwait(false), Is.Not.Null, "Guiding");
            await fake.BroadcastAsync(PhdEvents.Settling(1.2, 3, 10)).ConfigureAwait(false);
            Assert.That(await PollAsync(svc, d => d.Runtime?.State == "settling").ConfigureAwait(false), Is.Not.Null,
                "a Settling event while guiding reads settling");
            await fake.BroadcastAsync(PhdEvents.SettleDone()).ConfigureAwait(false);
            Assert.That(await PollAsync(svc, d => d.Runtime?.State == "guiding").ConfigureAwait(false), Is.Not.Null,
                "SettleDone returns to guiding");
        }

        [Test]
        public async Task Drops_to_Error_when_the_guider_link_dies_mid_session() {
            await using var fake = FakeGuider.Start();
            fake.SetOnConnectEvents(PhdEvents.Version(subver: "openastroara-fake"), PhdEvents.AppState("Stopped"));
            using var svc = new GuiderService(new HeadlessProfileService(), NewRecovery(),
                NullLogger<GuiderService>.Instance, Mock.Of<IGuiderProcessSupervisor>());

            await svc.ConnectAsync(new GuiderConnectRequestDto("127.0.0.1", fake.Port), idempotencyKey: null, CancellationToken.None)
                .ConfigureAwait(false);
            Assert.That(await PollAsync(svc, d => d.State == EquipmentConnectionState.Connected).ConfigureAwait(false), Is.Not.Null,
                "the service never reached Connected against the fake guider");
            // Connect leaves exactly the persistent event-stream connection open (per-call RPC
            // connections close after their reply); wait for it to settle before dropping. Assert
            // the wait so a slow CI box fails here ("nothing to drop") rather than later at the
            // drop-count assert with a misleading message.
            Assert.That(await WaitUntilAsync(() => fake.ConnectionCount >= 1).ConfigureAwait(false), Is.True,
                "the persistent event-stream connection never settled, so there was nothing to drop");

            // §42.2 link fault: the guider daemon drops the socket mid-session. PHD2Guider's
            // listener sees EOF and raises PHD2ConnectionLost; GuiderService.OnConnectionLost moves
            // the session to Error and kicks off §63.3 recovery (its outcome — Unsupervised off a
            // systemd host — is unit-covered by GuiderRecoveryCoordinatorTest, not re-asserted here).
            Assert.That(fake.DropConnections(), Is.GreaterThan(0), "expected at least one live connection to drop");
            Assert.That(await PollAsync(svc, d => d.State == EquipmentConnectionState.Error).ConfigureAwait(false), Is.Not.Null,
                "a dropped guider link did not surface as the Error state");
        }

        // The sink the guider publishes into: records what the shared reaction would receive.
        private sealed class RecordingSink : IEquipmentFaultSink {
            public readonly List<EquipmentFaultEvent> Published = new();
            public readonly List<EquipmentFaultEvent> Recovered = new();
            public void Publish(EquipmentFaultEvent fault) { lock (Published) { Published.Add(fault); } }
            void IEquipmentFaultSink.Recovered(EquipmentFaultEvent fault) { lock (Published) { Recovered.Add(fault); } }
            public int PublishedCount() { lock (Published) { return Published.Count; } }
            public int RecoveredCount() { lock (Published) { return Recovered.Count; } }
        }

        private static async Task<(FakeGuider Fake, GuiderService Svc, RecordingSink Sink)> ConnectWithSinkAsync() {
            var fake = FakeGuider.Start();
            fake.SetOnConnectEvents(PhdEvents.Version(subver: "openastroara-fake"), PhdEvents.AppState("Stopped"));
            var sink = new RecordingSink();
            var svc = new GuiderService(new HeadlessProfileService(), NewRecovery(),
                NullLogger<GuiderService>.Instance, Mock.Of<IGuiderProcessSupervisor>(),
                ws: null, profileStore: null, sequencerResolver: null,
                notifications: Mock.Of<INotificationService>(), faultSink: sink);
            await svc.ConnectAsync(new GuiderConnectRequestDto("127.0.0.1", fake.Port), idempotencyKey: null, CancellationToken.None)
                .ConfigureAwait(false);
            Assert.That(await PollAsync(svc, d => d.State == EquipmentConnectionState.Connected).ConfigureAwait(false), Is.Not.Null,
                "the service never reached Connected against the fake guider");
            return (fake, svc, sink);
        }

        [Test]
        public async Task A_mid_session_link_drop_publishes_one_link_down_fault_to_the_sink() {
            // §42.2 / C1: the guider daemon drops the socket mid-session; the fault enters the hub's sink
            // as Guider/Disconnected with details link_down (the shared reaction runs on_guider_lost).
            var (fake, svc, sink) = await ConnectWithSinkAsync().ConfigureAwait(false);
            await using var _ = fake;
            using var __ = svc;
            Assert.That(await WaitUntilAsync(() => fake.ConnectionCount >= 1).ConfigureAwait(false), Is.True,
                "the persistent event-stream connection never settled, so there was nothing to drop");
            Assert.That(sink.PublishedCount(), Is.Zero, "a healthy connect publishes no fault");

            Assert.That(fake.DropConnections(), Is.GreaterThan(0), "expected at least one live connection to drop");
            Assert.That(await PollUntilAsync(() => sink.PublishedCount() == 1).ConfigureAwait(false), Is.True,
                "the link drop never reached the fault sink");
            EquipmentFaultEvent fault;
            lock (sink.Published) { fault = sink.Published[0]; }
            Assert.That(fault.DeviceType, Is.EqualTo(DeviceType.Guider));
            Assert.That(fault.Kind, Is.EqualTo(EquipmentFaultKind.Disconnected));
            Assert.That(fault.Details, Is.EqualTo("link_down"));
            Assert.That(fault.DeviceName, Is.EqualTo("PHD2"));
            Assert.That(await PollAsync(svc, d => d.State == EquipmentConnectionState.Error).ConfigureAwait(false), Is.Not.Null,
                "a dropped guider link must still surface as Error");
        }

        [Test]
        public async Task A_camera_drop_publishes_one_fault_stays_connected_and_its_guide_frames_recover_that_fault() {
            // §42.2 (openastro-guider #57) + #1191 + #1241: EquipmentDisconnected publishes one
            // equipment_disconnected fault and the session stays Connected; a repeat drop while it is open adds
            // nothing; #2169 — EquipmentReconnected is only a hint, and the first guide step after it reports
            // Recovered for THAT fault (the hub resolves its row); a drop after the recovery is a new fault with its own row.
            var (fake, svc, sink) = await ConnectWithSinkAsync().ConfigureAwait(false);
            await using var _ = fake;
            using var __ = svc;

            await fake.BroadcastAsync(PhdEvents.EquipmentDisconnected()).ConfigureAwait(false);
            Assert.That(await PollUntilAsync(() => sink.PublishedCount() == 1).ConfigureAwait(false), Is.True,
                "the camera drop never reached the fault sink");
            EquipmentFaultEvent first;
            lock (sink.Published) { first = sink.Published[0]; }
            Assert.That(first.DeviceType, Is.EqualTo(DeviceType.Guider));
            Assert.That(first.Kind, Is.EqualTo(EquipmentFaultKind.Disconnected));
            Assert.That(first.Details, Is.EqualTo("equipment_disconnected"));
            Assert.That((await svc.GetAsync(CancellationToken.None).ConfigureAwait(false))?.State,
                Is.EqualTo(EquipmentConnectionState.Connected),
                "a device fault is a guiding-degraded condition, not a link drop — the session must stay Connected");

            await fake.BroadcastAsync(PhdEvents.EquipmentDisconnected()).ConfigureAwait(false);
            await fake.BroadcastAsync(PhdEvents.EquipmentReconnected()).ConfigureAwait(false);
            await fake.BroadcastAsync(PhdEvents.GuideStep(0.1, 0.1)).ConfigureAwait(false);
            Assert.That(await PollUntilAsync(() => sink.RecoveredCount() == 1).ConfigureAwait(false), Is.True,
                "the guide frames after the camera reconnect never reported Recovered");
            lock (sink.Published) {
                Assert.That(sink.Published, Has.Count.EqualTo(1), "a repeat drop while the first fault is open adds no second fault");
                Assert.That(sink.Recovered[0], Is.SameAs(first), "Recovered names the fault the drop published (natural key)");
            }

            await fake.BroadcastAsync(PhdEvents.EquipmentDisconnected()).ConfigureAwait(false);
            await fake.BroadcastAsync(PhdEvents.EquipmentReconnected()).ConfigureAwait(false);
            await fake.BroadcastAsync(PhdEvents.GuideStep(0.1, 0.1)).ConfigureAwait(false);
            Assert.That(await PollUntilAsync(() => sink.RecoveredCount() == 2).ConfigureAwait(false), Is.True);
            lock (sink.Published) {
                Assert.That(sink.Published, Has.Count.EqualTo(2), "#1241: a drop after the recovery is a new fault with its own row");
                Assert.That(sink.Published[1], Is.Not.SameAs(first));
                Assert.That(sink.Recovered[1], Is.SameAs(sink.Published[1]));
            }
        }

        [Test]
        public async Task A_non_camera_equipment_disconnect_publishes_no_fault() {
            // Only the guide CAMERA is a guiding fault. A future/other device_type (rotator/aux) must not
            // publish one.
            var (fake, svc, sink) = await ConnectWithSinkAsync().ConfigureAwait(false);
            await using var _ = fake;
            using var __ = svc;

            await fake.BroadcastAsync(PhdEvents.EquipmentDisconnected(deviceType: "rotator")).ConfigureAwait(false);
            await Task.Delay(200).ConfigureAwait(false);
            // Checked before the camera drop: a leaked rotator fault would take the one-fault latch and hide itself.
            Assert.That(sink.PublishedCount(), Is.EqualTo(0), "a non-camera device_type must not publish a guiding fault");
            // A camera drop afterwards SHOULD publish — proving the rotator event was filtered, not that the
            // pipeline is simply dead.
            await fake.BroadcastAsync(PhdEvents.EquipmentDisconnected(deviceType: "camera")).ConfigureAwait(false);
            Assert.That(await PollUntilAsync(() => sink.PublishedCount() >= 1).ConfigureAwait(false), Is.True);
            await Task.Delay(200).ConfigureAwait(false);
            Assert.That(sink.PublishedCount(), Is.EqualTo(1), "a non-camera device_type must not publish a guiding fault");
        }

        [Test]
        public async Task A_link_down_after_a_camera_fault_still_publishes_its_own_fault() {
            // Safety-critical: a camera drop leaves the link Connected, so a genuine link death that follows
            // must publish its own link_down fault — the shared reaction decides what to do with it.
            var (fake, svc, sink) = await ConnectWithSinkAsync().ConfigureAwait(false);
            await using var _ = fake;
            using var __ = svc;

            await fake.BroadcastAsync(PhdEvents.EquipmentDisconnected()).ConfigureAwait(false);
            Assert.That(await PollUntilAsync(() => sink.PublishedCount() == 1).ConfigureAwait(false), Is.True);
            Assert.That(await WaitUntilAsync(() => fake.ConnectionCount >= 1).ConfigureAwait(false), Is.True,
                "the persistent event-stream connection never settled");

            Assert.That(fake.DropConnections(), Is.GreaterThan(0), "expected a live connection to drop");
            Assert.That(await PollUntilAsync(() => sink.PublishedCount() == 2).ConfigureAwait(false), Is.True,
                "the link-down must publish its own fault, not be swallowed by the open camera fault");
            lock (sink.Published) { Assert.That(sink.Published[1].Details, Is.EqualTo("link_down")); }
        }

        [Test]
        public void The_guider_fault_action_event_is_retired_from_the_ws_catalog() {
            // C4: guider faults use equipment.fault / equipment.fault_action_taken; nothing emits the old event.
            Assert.That(OpenAstroAra.Server.Contracts.WsEvents.WsEventCatalog.All.Select(e => e.Token),
                Does.Not.Contain("guider.fault_action_taken"));
        }

        private static SafetyPoliciesDto GuiderLostPolicy(string onGuiderLost) => new(
            OnUnsafe: "pause_and_park", AutoResumeWhenSafe: true, ResumeDelayMin: 10,
            MeridianFlipAuto: true, MeridianPauseMin: 2, MeridianRecenter: true, MeridianRecalGuider: false,
            OnAltitudeLimit: "pause", ParkIfNoMoreTargets: true, OnGuiderLost: onGuiderLost,
            GuiderRetryTimeoutSec: 60, SkipTargetIfRecoveryFails: false);

        private static async Task<bool> PollUntilAsync(Func<bool> condition, int timeoutMs = 15000) {
            var sw = System.Diagnostics.Stopwatch.StartNew();
            while (!condition() && sw.ElapsedMilliseconds < timeoutMs) {
                await Task.Delay(50).ConfigureAwait(false);
            }
            return condition();
        }

        private static readonly string[] RigAMk2 = { "Rig A mk2" };
        private static readonly bool[] ReleaseThenReconnect = { false, true };
        private static readonly bool[] OkThenFailed = { true, false };

        // ── #1156 — twin clone / rename ─────────────────────────────────────────────────────────

        /// <summary>A fake daemon holding a live profile list the create/rename RPCs mutate.</summary>
        private sealed class ProfileDaemon {
            public readonly List<(int Id, string Name)> Profiles = new() { (1, "Rig A") };
            public int SelectedId = 1;
            public readonly List<JsonObject> Created = new();
            public readonly List<JsonObject> Renamed = new();
            public readonly List<JsonObject> Deleted = new();
            public readonly List<bool> SetConnected = new();
            /// <summary>Every RPC method name in arrival order — for ordering assertions.</summary>
            public readonly List<string> Calls = new();
            public bool EquipmentConnected = true;
            /// <summary>Set to make delete_profile refuse with this text whatever the state.</summary>
            public string? DeleteRefusal;

            public ProfileDaemon(FakeGuider fake) {
                fake.SetOnConnectEvents(PhdEvents.Version(subver: "openastroara-fake"), PhdEvents.AppState("Stopped"));
                // Idle by default (the fake's bare default is 0, which reads as "busy"); tests that
                // need a guiding daemon override get_app_state themselves.
                fake.OnRpc("get_app_state", JsonValue.Create("Stopped"));
                fake.OnRpc("get_connected", _ => JsonValue.Create(EquipmentConnected));
                fake.OnRpc("set_connected", req => {
                    Calls.Add("set_connected");
                    var on = req["params"]?[0]?.GetValue<bool>() ?? false;
                    SetConnected.Add(on);
                    EquipmentConnected = on;
                    return JsonValue.Create(0);
                });
                fake.OnRpc("get_profile", _ => {
                    var sel = Profiles.FirstOrDefault(p => p.Id == SelectedId);
                    return new JsonObject { ["id"] = sel.Id, ["name"] = sel.Name ?? string.Empty };
                });
                fake.OnRpc("get_profiles", _ => {
                    var arr = new JsonArray();
                    foreach (var (pid, name) in Profiles) {
                        arr.Add(new JsonObject { ["id"] = pid, ["name"] = name });
                    }
                    return arr;
                });
                fake.OnRpc("create_profile", req => {
                    Calls.Add("create_profile");
                    var p = req["params"]!.AsObject();
                    Created.Add((JsonObject)p.DeepClone());
                    var id = Profiles.Count == 0 ? 1 : Profiles.Max(x => x.Id) + 1; // the selected twin may just have been deleted
                    Profiles.Add((id, p["name"]!.GetValue<string>()));
                    if (p["select"]?.GetValue<bool>() ?? true) {
                        SelectedId = id;
                    }
                    return new JsonObject { ["id"] = id, ["name"] = p["name"]!.GetValue<string>(), ["selected"] = SelectedId == id };
                });
                fake.OnRpc("delete_profile", req => {
                    Calls.Add("delete_profile");
                    var p = req["params"]!.AsObject();
                    Deleted.Add((JsonObject)p.DeepClone());
                    // The real daemon (event_server.cpp delete_profile): refused while ANY equipment is
                    // connected; the selected profile may go once it is released, the daemon then
                    // falls back to another profile.
                    if (DeleteRefusal is not null) {
                        throw new InvalidOperationException(DeleteRefusal);
                    }
                    if (EquipmentConnected) {
                        throw new InvalidOperationException("cannot delete profile while equipment is connected");
                    }
                    var name = p["name"]!.GetValue<string>();
                    var i = Profiles.FindIndex(x => string.Equals(x.Name, name, StringComparison.OrdinalIgnoreCase));
                    if (i < 0) {
                        throw new InvalidOperationException("profile not found");
                    }
                    var (id, _) = Profiles[i];
                    Profiles.RemoveAt(i);
                    if (SelectedId == id) {
                        SelectedId = Profiles.Count > 0 ? Profiles[0].Id : 0;
                    }
                    return new JsonObject { ["deleted_id"] = id, ["deleted_name"] = name };
                });
                fake.OnRpc("rename_profile", req => {
                    var p = req["params"]!.AsObject();
                    Renamed.Add((JsonObject)p.DeepClone());
                    var id = p["id"]!.GetValue<int>();
                    var i = Profiles.FindIndex(x => x.Id == id);
                    Profiles[i] = (id, p["new_name"]!.GetValue<string>());
                    return JsonValue.Create(0);
                });
            }
        }

        private static async Task<GuiderService> ConnectedAgainstAsync(FakeGuider fake, string araName, RecordingBroadcaster? ws = null) {
            var svc = new GuiderService(new HeadlessProfileService(), NewRecovery(),
                NullLogger<GuiderService>.Instance, Mock.Of<IGuiderProcessSupervisor>(), ws: ws,
                araProfileResolver: () => (Guid.NewGuid(), araName));
            await svc.ConnectAsync(new GuiderConnectRequestDto("127.0.0.1", fake.Port), idempotencyKey: null, CancellationToken.None)
                .ConfigureAwait(false);
            Assert.That(await PollAsync(svc, d => d.State == EquipmentConnectionState.Connected).ConfigureAwait(false),
                Is.Not.Null, "the guider never reached Connected against the fake");
            return svc;
        }

        [Test]
        public async Task A_guider_profile_that_turns_out_to_exist_is_selected() {
            // The guider's list came back without it, so Ara asks to create it and the guider refuses.
            await using var fake = FakeGuider.Start();
            _ = new ProfileDaemon(fake); // selected: Rig A
            var selected = new System.Collections.Concurrent.ConcurrentQueue<string?>();
            fake.OnRawRpc("create_profile", id => RpcError(id, -32602, "profile name already exists"));
            fake.OnRpc("set_profile_by_name", req => {
                selected.Enqueue(req["params"]?["name"]?.GetValue<string>());
                return JsonValue.Create(0);
            });

            using var svc = await ConnectedAgainstAsync(fake, "Rig B").ConfigureAwait(false);

            Assert.That(await WaitUntilAsync(() => !selected.IsEmpty).ConfigureAwait(false), Is.True,
                "the guider stayed on another profile, and the settings would be pushed into it");
            Assert.That(selected.First(), Is.EqualTo("Rig B"));
        }

        [Test]
        public async Task Duplicating_an_ara_profile_clones_its_twin_with_copy_from_and_without_selecting_it() {
            await using var fake = FakeGuider.Start();
            var daemon = new ProfileDaemon(fake);
            using var svc = await ConnectedAgainstAsync(fake, "Rig A").ConfigureAwait(false);
            daemon.Created.Clear();

            var ok = await svc.TryCloneAraGuiderProfileAsync("Rig A", "Rig A copy", CancellationToken.None).ConfigureAwait(false);

            Assert.That(ok, Is.True);
            Assert.That(daemon.Created, Has.Count.EqualTo(1));
            var created = daemon.Created[0];
            Assert.That(created["name"]!.GetValue<string>(), Is.EqualTo("Rig A copy"));
            Assert.That(created["copy_from"]!.GetValue<string>(), Is.EqualTo("Rig A"),
                "the copy carries the source twin's calibration, algorithms and dark library");
            Assert.That(created["select"]!.GetValue<bool>(), Is.False,
                "the daemon's selected twin must keep tracking the CONNECTED ARA profile");
            Assert.That(daemon.SelectedId, Is.EqualTo(1));
        }

        [Test]
        public async Task A_clone_whose_target_twin_already_exists_or_whose_source_is_missing_is_skipped() {
            await using var fake = FakeGuider.Start();
            var daemon = new ProfileDaemon(fake);
            daemon.Profiles.Add((2, "Rig B"));
            using var svc = await ConnectedAgainstAsync(fake, "Rig A").ConfigureAwait(false);
            daemon.Created.Clear();

            Assert.That(await svc.TryCloneAraGuiderProfileAsync("Rig A", "rig b", CancellationToken.None).ConfigureAwait(false), Is.False,
                "the daemon's name check is case-insensitive, so this would be refused — skip without an RPC");
            Assert.That(await svc.TryCloneAraGuiderProfileAsync("Ghost", "Rig C", CancellationToken.None).ConfigureAwait(false), Is.False,
                "no source twin → nothing to copy; the next connect creates a blank one");
            Assert.That(await svc.TryCloneAraGuiderProfileAsync("Rig A", "Rig A", CancellationToken.None).ConfigureAwait(false), Is.False,
                "identical display names share a twin by design");
            Assert.That(daemon.Created, Is.Empty);
        }

        [Test]
        public async Task Renaming_an_unselected_twin_renames_it_in_place_without_touching_the_equipment() {
            await using var fake = FakeGuider.Start();
            var daemon = new ProfileDaemon(fake);
            daemon.Profiles.Add((2, "Old Rig"));
            using var svc = await ConnectedAgainstAsync(fake, "Rig A").ConfigureAwait(false);
            daemon.SetConnected.Clear();

            var ok = await svc.TryRenameAraGuiderProfileAsync("Old Rig", Guid.NewGuid(), "New Rig", CancellationToken.None).ConfigureAwait(false);

            Assert.That(ok, Is.True);
            Assert.That(daemon.Renamed, Has.Count.EqualTo(1));
            Assert.That(daemon.Renamed[0]["id"]!.GetValue<int>(), Is.EqualTo(2), "rename_profile addresses the twin by its daemon id");
            Assert.That(daemon.Renamed[0]["new_name"]!.GetValue<string>(), Is.EqualTo("New Rig"));
            Assert.That(daemon.SetConnected, Is.Empty, "an unselected profile renames without an equipment window");
            Assert.That(daemon.Profiles, Does.Contain((2, "New Rig")));
        }

        [Test]
        public async Task Renaming_the_selected_twin_releases_the_equipment_renames_and_reconnects() {
            await using var fake = FakeGuider.Start();
            var daemon = new ProfileDaemon(fake);
            using var svc = await ConnectedAgainstAsync(fake, "Rig A").ConfigureAwait(false);
            daemon.SetConnected.Clear();

            var ok = await svc.TryRenameAraGuiderProfileAsync("Rig A", Guid.NewGuid(), "Rig A mk2", CancellationToken.None).ConfigureAwait(false);

            Assert.That(ok, Is.True);
            Assert.That(daemon.Renamed.Select(r => r["new_name"]!.GetValue<string>()), Is.EqualTo(RigAMk2));
            Assert.That(daemon.SetConnected, Is.EqualTo(ReleaseThenReconnect),
                "the daemon refuses to rename its selected profile while equipment is connected: release, rename, reconnect");
            Assert.That(daemon.EquipmentConnected, Is.True);
        }

        [Test]
        public async Task A_rename_whose_old_twin_is_missing_tries_the_legacy_name_then_gives_up() {
            await using var fake = FakeGuider.Start();
            var daemon = new ProfileDaemon(fake);
            var id = Guid.NewGuid();
            daemon.Profiles.Add((7, PHD2Guider.AraGuiderProfileName("Old Rig", id)));
            using var svc = await ConnectedAgainstAsync(fake, "Rig A").ConfigureAwait(false);

            Assert.That(await svc.TryRenameAraGuiderProfileAsync("Old Rig", id, "New Rig", CancellationToken.None).ConfigureAwait(false), Is.True,
                "a pre-migration daemon still holds the ara-<slug>-<id8> twin — that one is renamed");
            Assert.That(daemon.Renamed.Single()["id"]!.GetValue<int>(), Is.EqualTo(7));
            Assert.That(await svc.TryRenameAraGuiderProfileAsync("Nobody", Guid.NewGuid(), "Anyone", CancellationToken.None).ConfigureAwait(false), Is.False);
        }

        [Test]
        public async Task Profile_clone_and_rename_hooks_are_quiet_noops_when_no_guider_is_connected() {
            using var svc = new GuiderService(new HeadlessProfileService(), NewRecovery(),
                NullLogger<GuiderService>.Instance, Mock.Of<IGuiderProcessSupervisor>());
            Assert.That(await svc.TryCloneAraGuiderProfileAsync("A", "B", CancellationToken.None).ConfigureAwait(false), Is.False);
            Assert.That(await svc.TryRenameAraGuiderProfileAsync("A", Guid.NewGuid(), "B", CancellationToken.None).ConfigureAwait(false), Is.False);
        }

        // ── §63.4 — twin delete on ARA profile delete ────────────────────────────────────────────

        private static readonly bool[] ReleaseThenReconnect2 = { false, true };
        private static readonly string[] OnlyRigA = { "Rig A" };
        private static readonly string[] OnlyRigB = { "Rig B" };
        private static readonly string[] RigAAndB = { "Rig A", "Rig B" };
        private static readonly string[] DeleteThenCreate = { "delete_profile", "create_profile" };

        private sealed class TempTwinStore : IDisposable {
            public readonly string Dir = Path.Combine(Path.GetTempPath(), "ara-twin-q-" + Path.GetRandomFileName());
            public readonly FileGuiderTwinDeleteStore Store;
            public TempTwinStore() {
                Directory.CreateDirectory(Dir);
                Store = new FileGuiderTwinDeleteStore(Dir);
            }
            public void Dispose() {
                try { Directory.Delete(Dir, recursive: true); } catch (IOException) { }
            }
        }

        private static GuiderService NewTwinService(IGuiderTwinDeleteStore? store, Func<(Guid Id, string? Name)?> araProfile,
                IReadOnlyList<(Guid Id, string? Name)>? liveProfiles = null) =>
            new(new HeadlessProfileService(), NewRecovery(), NullLogger<GuiderService>.Instance, Mock.Of<IGuiderProcessSupervisor>(),
                araProfileResolver: araProfile, twinDeleteQueue: store,
                araProfilesResolver: () => liveProfiles ?? Array.Empty<(Guid, string?)>());

        private static async Task ConnectAsync(GuiderService svc, FakeGuider fake) {
            await svc.ConnectAsync(new GuiderConnectRequestDto("127.0.0.1", fake.Port), idempotencyKey: null, CancellationToken.None)
                .ConfigureAwait(false);
            Assert.That(await PollAsync(svc, d => d.State == EquipmentConnectionState.Connected).ConfigureAwait(false),
                Is.Not.Null, "the guider never reached Connected against the fake");
        }

        [Test]
        public async Task Deleting_an_idle_twin_releases_the_equipment_deletes_both_names_and_reconnects() {
            await using var fake = FakeGuider.Start();
            var daemon = new ProfileDaemon(fake);
            var id = Guid.NewGuid();
            daemon.Profiles.Add((2, "Old Rig"));
            daemon.Profiles.Add((3, PHD2Guider.AraGuiderProfileName("Old Rig", id)));
            using var svc = await ConnectedAgainstAsync(fake, "Rig A").ConfigureAwait(false);
            daemon.SetConnected.Clear();

            var outcome = await svc.DeleteAraGuiderProfileAsync("Old Rig", id, deleteDarkFiles: true, CancellationToken.None).ConfigureAwait(false);

            Assert.That(outcome.Status, Is.EqualTo(GuiderTwinDeleteStatus.Deleted));
            Assert.That(daemon.SetConnected, Is.EqualTo(ReleaseThenReconnect2),
                "the daemon refuses delete_profile while any equipment is connected: release, delete, reconnect");
            Assert.That(daemon.Deleted.Select(d => d["name"]!.GetValue<string>()), Is.EquivalentTo(new[] { "Old Rig", PHD2Guider.AraGuiderProfileName("Old Rig", id) }),
                "the display-name twin and the legacy ara-<slug>-<id8> twin both go");
            Assert.That(daemon.Deleted.All(d => d["delete_dark_files"]!.GetValue<bool>()), Is.True, "§63.4: the dark library goes with it");
            Assert.That(daemon.Profiles.Select(p => p.Name), Is.EqualTo(OnlyRigA));
            Assert.That(daemon.EquipmentConnected, Is.True);
        }

        [Test]
        public async Task The_dark_library_is_kept_when_the_caller_says_so() {
            await using var fake = FakeGuider.Start();
            var daemon = new ProfileDaemon(fake);
            daemon.Profiles.Add((2, "Old Rig"));
            using var svc = await ConnectedAgainstAsync(fake, "Rig A").ConfigureAwait(false);

            var outcome = await svc.DeleteAraGuiderProfileAsync("Old Rig", Guid.NewGuid(), deleteDarkFiles: false, CancellationToken.None).ConfigureAwait(false);

            Assert.That(outcome.Status, Is.EqualTo(GuiderTwinDeleteStatus.Deleted));
            Assert.That(daemon.Deleted.Single()["delete_dark_files"]!.GetValue<bool>(), Is.False);
        }

        [Test]
        public async Task A_twin_that_is_not_on_the_daemon_reports_not_found_without_touching_the_equipment() {
            await using var fake = FakeGuider.Start();
            var daemon = new ProfileDaemon(fake);
            using var svc = await ConnectedAgainstAsync(fake, "Rig A").ConfigureAwait(false);
            daemon.SetConnected.Clear();

            var outcome = await svc.DeleteAraGuiderProfileAsync("Ghost rig", Guid.NewGuid(), deleteDarkFiles: true, CancellationToken.None).ConfigureAwait(false);

            Assert.That(outcome.Status, Is.EqualTo(GuiderTwinDeleteStatus.NotFound));
            Assert.That(daemon.SetConnected, Is.Empty);
            Assert.That(daemon.Deleted, Is.Empty);
        }

        [Test]
        public async Task A_delete_while_guiding_is_queued_and_the_equipment_is_left_alone() {
            await using var fake = FakeGuider.Start();
            var daemon = new ProfileDaemon(fake);
            daemon.Profiles.Add((2, "Old Rig"));
            using var q = new TempTwinStore();
            using var svc = NewTwinService(q.Store, () => (Guid.NewGuid(), "Rig A"));
            await ConnectAsync(svc, fake).ConfigureAwait(false);
            fake.OnRpc("get_app_state", JsonValue.Create("Guiding"));
            daemon.SetConnected.Clear();
            var id = Guid.NewGuid();

            var outcome = await svc.DeleteAraGuiderProfileAsync("Old Rig", id, deleteDarkFiles: true, CancellationToken.None).ConfigureAwait(false);

            Assert.That(outcome.Status, Is.EqualTo(GuiderTwinDeleteStatus.Queued));
            Assert.That(outcome.Reason, Does.Contain("guiding"));
            Assert.That(daemon.SetConnected, Is.Empty, "a guided run is never interrupted for a profile delete");
            Assert.That(daemon.Deleted, Is.Empty);
            var pending = q.Store.List();
            Assert.That(pending, Has.Count.EqualTo(1));
            Assert.That(pending[0].AraProfileId, Is.EqualTo(id));
            Assert.That(pending[0].TwinNames, Does.Contain("Old Rig"));
        }

        [Test]
        public async Task An_unanswered_app_state_reads_as_busy_for_a_delete() {
            // IsIdleAppState(null) is true for the rename path; a delete must not release the
            // equipment of a guider whose state it could not read.
            await using var fake = FakeGuider.Start();
            var daemon = new ProfileDaemon(fake);
            daemon.Profiles.Add((2, "Old Rig"));
            using var q = new TempTwinStore();
            using var svc = NewTwinService(q.Store, () => (Guid.NewGuid(), "Rig A"));
            await ConnectAsync(svc, fake).ConfigureAwait(false);
            fake.OnRpc("get_app_state", _ => throw new InvalidOperationException("no app state for you"));
            daemon.SetConnected.Clear();

            var outcome = await svc.DeleteAraGuiderProfileAsync("Old Rig", Guid.NewGuid(), true, CancellationToken.None).ConfigureAwait(false);

            Assert.That(outcome.Status, Is.EqualTo(GuiderTwinDeleteStatus.Queued));
            Assert.That(daemon.SetConnected, Is.Empty);
            Assert.That(daemon.Deleted, Is.Empty);
        }

        [Test]
        public async Task A_delete_whose_bound_ran_out_is_queued_not_lost() {
            // The endpoint hands the service a 15 s token; past it the delete must still happen later.
            await using var fake = FakeGuider.Start();
            var daemon = new ProfileDaemon(fake);
            daemon.Profiles.Add((2, "Old Rig"));
            using var q = new TempTwinStore();
            using var svc = NewTwinService(q.Store, () => (Guid.NewGuid(), "Rig A"));
            await ConnectAsync(svc, fake).ConfigureAwait(false);
            daemon.SetConnected.Clear();
            using var expired = new CancellationTokenSource();
            await expired.CancelAsync().ConfigureAwait(false);
            var id = Guid.NewGuid();

            var outcome = await svc.DeleteAraGuiderProfileAsync("Old Rig", id, true, expired.Token).ConfigureAwait(false);

            Assert.That(outcome.Status, Is.EqualTo(GuiderTwinDeleteStatus.Queued));
            Assert.That(outcome.Reason, Does.Contain("did not answer in time"));
            Assert.That(q.Store.List().Single().AraProfileId, Is.EqualTo(id));
            Assert.That(daemon.SetConnected, Is.Empty);
        }

        /// <summary>A store that counts the calls that take its lock.</summary>
        private sealed class CountingTwinStore : IGuiderTwinDeleteStore {
            private readonly List<PendingGuiderTwinDelete> _items = new();
            public int ListCalls;
            public int PendingCount => _items.Count;
            public IReadOnlyList<PendingGuiderTwinDelete> List() { ListCalls++; return _items.ToArray(); }
            public void Add(PendingGuiderTwinDelete entry) => _items.Add(entry);
            public void Remove(Guid araProfileId) => _items.RemoveAll(e => e.AraProfileId == araProfileId);
        }

        [Test]
        public async Task The_ping_tick_never_takes_the_store_lock_while_the_guider_is_held_or_busy() {
            // Add/Remove write the file under the store's lock; a ping tick that waited on it would stall
            // hang detection behind SD-card I/O. The tick's pre-check must be lock-free.
            await using var fake = FakeGuider.Start();
            var daemon = new ProfileDaemon(fake);
            var store = new CountingTwinStore();
            var oldId = Guid.NewGuid();
            store.Add(new PendingGuiderTwinDelete(oldId, "Old Rig", GuiderService.TwinNames("Old Rig", oldId), true, DateTimeOffset.UtcNow));
            using var svc = NewTwinService(store, () => (Guid.NewGuid(), "Rig A"));
            svc.ActiveRunSession = () => Guid.NewGuid();
            await ConnectAsync(svc, fake).ConfigureAwait(false);
            daemon.Profiles.Add((2, "Old Rig")); // the connect drain took the first copy; re-arm
            store.Add(new PendingGuiderTwinDelete(oldId, "Old Rig", GuiderService.TwinNames("Old Rig", oldId), true, DateTimeOffset.UtcNow));
            store.ListCalls = 0;

            for (var i = 0; i < 5; i++) {
                svc.StartIdleTwinDrainIfDue(svc.ConnectedGuiderOrNull()!);
            }

            Assert.That(store.ListCalls, Is.Zero, "under a run the tick decides from the cached state and the count, never the list");
            Assert.That(store.PendingCount, Is.EqualTo(1));
        }

        [Test]
        public async Task A_delete_with_no_guider_connected_is_queued() {
            using var q = new TempTwinStore();
            using var svc = NewTwinService(q.Store, () => (Guid.NewGuid(), "Rig A"));

            var outcome = await svc.DeleteAraGuiderProfileAsync("Old Rig", Guid.NewGuid(), deleteDarkFiles: true, CancellationToken.None).ConfigureAwait(false);

            Assert.That(outcome.Status, Is.EqualTo(GuiderTwinDeleteStatus.Queued));
            Assert.That(q.Store.List(), Has.Count.EqualTo(1));
        }

        [Test]
        public async Task A_queued_delete_drains_on_the_next_connect_before_the_twin_is_ensured() {
            await using var fake = FakeGuider.Start();
            var daemon = new ProfileDaemon(fake);
            daemon.Profiles.Add((2, "Old Rig"));
            using var q = new TempTwinStore();
            var oldId = Guid.NewGuid();
            q.Store.Add(new PendingGuiderTwinDelete(oldId, "Old Rig", GuiderService.TwinNames("Old Rig", oldId), true, DateTimeOffset.UtcNow));
            // The active ARA profile has no twin yet, so the connect's ensure CREATES one — after the drain.
            using var svc = NewTwinService(q.Store, () => (Guid.NewGuid(), "Rig B"));

            await ConnectAsync(svc, fake).ConfigureAwait(false);

            Assert.That(daemon.Profiles.Select(p => p.Name), Is.EquivalentTo(RigAAndB), "Old Rig is gone, Rig B was created");
            Assert.That(q.Store.List(), Is.Empty, "the drained entry leaves the queue");
            Assert.That(daemon.Calls.IndexOf("delete_profile"), Is.LessThan(daemon.Calls.IndexOf("create_profile")),
                "the queued delete runs before the connect's twin ensure");
            Assert.That(daemon.EquipmentConnected, Is.True, "the connect's own set_connected step reconnects");
        }

        [Test]
        public async Task A_queued_name_that_a_live_profile_maps_to_again_is_dropped_not_deleted() {
            await using var fake = FakeGuider.Start();
            var daemon = new ProfileDaemon(fake);
            using var q = new TempTwinStore();
            var oldId = Guid.NewGuid();
            q.Store.Add(new PendingGuiderTwinDelete(oldId, "Rig A", GuiderService.TwinNames("Rig A", oldId), true, DateTimeOffset.UtcNow));
            var live = new List<(Guid, string?)> { (Guid.NewGuid(), "rig a") }; // recreated since, case differs
            using var svc = NewTwinService(q.Store, () => (live[0].Item1, live[0].Item2), live);

            await ConnectAsync(svc, fake).ConfigureAwait(false);

            Assert.That(daemon.Deleted, Is.Empty, "the recreated profile's twin must survive");
            Assert.That(daemon.Profiles.Select(p => p.Name), Does.Contain("Rig A"));
            Assert.That(q.Store.List(), Is.Empty, "the stale entry is dropped");
        }

        [Test]
        public async Task A_queued_delete_runs_once_the_guider_goes_idle() {
            await using var fake = FakeGuider.Start();
            var daemon = new ProfileDaemon(fake);
            daemon.Profiles.Add((2, "Old Rig"));
            using var q = new TempTwinStore();
            using var svc = NewTwinService(q.Store, () => (Guid.NewGuid(), "Rig A"));
            svc.PingIntervalIdle = TimeSpan.FromMilliseconds(30);
            svc.PingIntervalGuiding = TimeSpan.FromMilliseconds(30);
            await ConnectAsync(svc, fake).ConfigureAwait(false);
            fake.OnRpc("get_app_state", JsonValue.Create("Guiding"));
            Assert.That((await svc.DeleteAraGuiderProfileAsync("Old Rig", Guid.NewGuid(), true, CancellationToken.None).ConfigureAwait(false)).Status,
                Is.EqualTo(GuiderTwinDeleteStatus.Queued));
            Assert.That(daemon.Deleted, Is.Empty);

            fake.OnRpc("get_app_state", JsonValue.Create("Stopped"));

            var deadline = DateTime.UtcNow.AddSeconds(10);
            while (q.Store.List().Count > 0 && DateTime.UtcNow < deadline) {
                await Task.Delay(25).ConfigureAwait(false);
            }
            Assert.That(q.Store.List(), Is.Empty, "the idle ping tick drains the queue");
            Assert.That(daemon.Profiles.Select(p => p.Name), Is.EqualTo(OnlyRigA));
            Assert.That(daemon.EquipmentConnected, Is.True);
        }

        [Test]
        public async Task The_idle_drain_waits_while_an_imaging_run_or_a_polar_alignment_holds_the_guider() {
            // A sequence stops guiding for an autofocus, a slew or a flip and the guider reads Stopped;
            // releasing the guider's equipment then would fail the run's next Start Guiding.
            await using var fake = FakeGuider.Start();
            var daemon = new ProfileDaemon(fake);
            daemon.Profiles.Add((2, "Old Rig"));
            using var q = new TempTwinStore();
            using var svc = NewTwinService(q.Store, () => (Guid.NewGuid(), "Rig A"));
            svc.PingIntervalIdle = TimeSpan.FromMilliseconds(30);
            svc.PingIntervalGuiding = TimeSpan.FromMilliseconds(30);
            Guid? session = Guid.NewGuid();
            svc.ActiveRunSession = () => session;
            var oldId = Guid.NewGuid();
            q.Store.Add(new PendingGuiderTwinDelete(oldId, "Old Rig", GuiderService.TwinNames("Old Rig", oldId), true, DateTimeOffset.UtcNow));
            await ConnectAsync(svc, fake).ConfigureAwait(false);
            // The connect drain is deliberate (the connect re-selects anyway), so re-queue after it.
            q.Store.Add(new PendingGuiderTwinDelete(oldId, "Old Rig", GuiderService.TwinNames("Old Rig", oldId), true, DateTimeOffset.UtcNow));
            daemon.Profiles.Add((2, "Old Rig"));
            daemon.Deleted.Clear();

            await Task.Delay(400).ConfigureAwait(false); // a dozen idle ticks
            Assert.That(daemon.Deleted, Is.Empty, "no release/delete/reconnect under a running imaging session");
            Assert.That(q.Store.List(), Has.Count.EqualTo(1));

            session = null;
            var deadline = DateTime.UtcNow.AddSeconds(10);
            while (q.Store.List().Count > 0 && DateTime.UtcNow < deadline) {
                await Task.Delay(25).ConfigureAwait(false);
            }
            Assert.That(q.Store.List(), Is.Empty, "the run ended: the next idle tick drains");
            Assert.That(daemon.Deleted, Has.Count.EqualTo(1));
        }

        [Test]
        public async Task A_rest_delete_under_an_imaging_run_is_queued_and_the_preview_says_so() {
            // Same reason as the idle drain: the run stops guiding for an autofocus and the guider reads
            // Stopped, but its equipment is still the run's.
            await using var fake = FakeGuider.Start();
            var daemon = new ProfileDaemon(fake);
            daemon.Profiles.Add((2, "Old Rig"));
            using var q = new TempTwinStore();
            using var svc = NewTwinService(q.Store, () => (Guid.NewGuid(), "Rig A"));
            svc.ActiveRunSession = () => Guid.NewGuid();
            await ConnectAsync(svc, fake).ConfigureAwait(false);
            daemon.SetConnected.Clear();

            var preview = await svc.DescribeAraGuiderTwinAsync("Old Rig", Guid.NewGuid(), CancellationToken.None).ConfigureAwait(false);
            Assert.That(preview.CanDeleteNow, Is.False);
            Assert.That(preview.Reason, Does.Contain("run"));

            var outcome = await svc.DeleteAraGuiderProfileAsync("Old Rig", Guid.NewGuid(), true, CancellationToken.None).ConfigureAwait(false);
            Assert.That(outcome.Status, Is.EqualTo(GuiderTwinDeleteStatus.Queued));
            Assert.That(outcome.Reason, Does.Contain("run"));

            // ...and an unreadable app state is "not now" for the preview too, as it is for the delete.
            svc.ActiveRunSession = () => null;
            fake.OnRpc("get_app_state", _ => throw new InvalidOperationException("no app state"));
            var unknown = await svc.DescribeAraGuiderTwinAsync("Old Rig", Guid.NewGuid(), CancellationToken.None).ConfigureAwait(false);
            Assert.That(unknown.Exists, Is.True);
            Assert.That(unknown.CanDeleteNow, Is.False);
            Assert.That(daemon.SetConnected, Is.Empty, "the run's equipment is never released");
            Assert.That(daemon.Deleted, Is.Empty);
            Assert.That(q.Store.List(), Has.Count.EqualTo(1));
        }

        [Test]
        public async Task A_rest_delete_while_guide_focus_holds_the_camera_is_queued_and_the_preview_says_so() {
            // ADR 0016: custody, not only a polar alignment, keeps the twin. The guider reads Stopped
            // between focus frames, but the camera is still the focus loop's.
            await using var fake = FakeGuider.Start();
            var daemon = new ProfileDaemon(fake);
            daemon.Profiles.Add((2, "Old Rig"));
            fake.OnRpc("set_pa_session", _ => new JsonObject { ["active"] = true });
            using var q = new TempTwinStore();
            using var svc = NewTwinService(q.Store, () => (Guid.NewGuid(), "Rig A"));
            await ConnectAsync(svc, fake).ConfigureAwait(false);
            await svc.Custody.TakeAsync(CameraUse.GuideFocus, svc, _ => Task.CompletedTask, CancellationToken.None).ConfigureAwait(false);
            daemon.SetConnected.Clear();

            var preview = await svc.DescribeAraGuiderTwinAsync("Old Rig", Guid.NewGuid(), CancellationToken.None).ConfigureAwait(false);
            Assert.That(preview.CanDeleteNow, Is.False);
            Assert.That(preview.Reason, Does.Contain("focus loop"));

            var outcome = await svc.DeleteAraGuiderProfileAsync("Old Rig", Guid.NewGuid(), true, CancellationToken.None).ConfigureAwait(false);
            Assert.That(outcome.Status, Is.EqualTo(GuiderTwinDeleteStatus.Queued));
            Assert.That(outcome.Reason, Does.Contain("focus loop"));
            Assert.That(daemon.SetConnected, Is.Empty, "the focus loop's equipment is never released");
            Assert.That(daemon.Deleted, Is.Empty);
        }

        [Test]
        public async Task A_queued_delete_of_a_shared_twin_still_deletes_it_on_the_next_connect() {
            // Two ARA profiles named "Rig" share one twin; the user deleted one with the box ticked
            // while no guider was connected. The immediate path would have deleted the twin, so the
            // queued one must too — the survivor's next connect recreates a blank twin, as documented.
            await using var fake = FakeGuider.Start();
            var daemon = new ProfileDaemon(fake);
            daemon.Profiles.Add((2, "Rig"));
            using var q = new TempTwinStore();
            var survivor = (Guid.NewGuid(), (string?)"Rig");
            using var svc = NewTwinService(q.Store, () => (Guid.NewGuid(), "Rig A"), new List<(Guid, string?)> { survivor });

            var outcome = await svc.DeleteAraGuiderProfileAsync("Rig", Guid.NewGuid(), true, CancellationToken.None).ConfigureAwait(false);
            Assert.That(outcome.Status, Is.EqualTo(GuiderTwinDeleteStatus.Queued));
            Assert.That(q.Store.List().Single().Shared, Is.True, "the entry remembers the twin was shared when queued");

            await ConnectAsync(svc, fake).ConfigureAwait(false);

            Assert.That(daemon.Deleted.Select(d => d["name"]!.GetValue<string>()), Does.Contain("Rig"));
            Assert.That(q.Store.List(), Is.Empty);
        }

        [Test]
        public async Task Deleting_the_selected_twin_re_ensures_the_active_profiles_twin_before_reconnecting() {
            await using var fake = FakeGuider.Start();
            var daemon = new ProfileDaemon(fake);
            var active = "Rig A";
            using var svc = NewTwinService(null, () => (Guid.NewGuid(), active));
            await ConnectAsync(svc, fake).ConfigureAwait(false);
            // The ARA side already deleted "Rig A" and activated "Rig B".
            active = "Rig B";
            daemon.SetConnected.Clear();
            daemon.Calls.Clear();

            var outcome = await svc.DeleteAraGuiderProfileAsync("Rig A", Guid.NewGuid(), true, CancellationToken.None).ConfigureAwait(false);

            Assert.That(outcome.Status, Is.EqualTo(GuiderTwinDeleteStatus.Deleted));
            Assert.That(daemon.Profiles.Select(p => p.Name), Is.EqualTo(OnlyRigB), "the selected twin went; the active profile's twin was created");
            Assert.That(daemon.SelectedId, Is.EqualTo(daemon.Profiles[0].Id), "the daemon sits on the active ARA profile's twin, not a leftover");
            // The ensure sends its own (idempotent) set_connected false before create_profile.
            Assert.That(daemon.Calls.Where(c => c != "set_connected"), Is.EqualTo(DeleteThenCreate));
            Assert.That(daemon.Calls[0], Is.EqualTo("set_connected"), "the equipment is released before the delete");
            Assert.That(daemon.Calls[^1], Is.EqualTo("set_connected"), "...and reconnected after the new twin is in place");
            Assert.That(daemon.EquipmentConnected, Is.True);
        }

        [Test]
        public async Task A_daemon_refusal_reports_failed_with_the_daemons_text_and_reconnects() {
            await using var fake = FakeGuider.Start();
            var daemon = new ProfileDaemon(fake);
            daemon.Profiles.Add((2, "Old Rig"));
            daemon.DeleteRefusal = "profile is locked";
            using var svc = await ConnectedAgainstAsync(fake, "Rig A").ConfigureAwait(false);

            var outcome = await svc.DeleteAraGuiderProfileAsync("Old Rig", Guid.NewGuid(), true, CancellationToken.None).ConfigureAwait(false);

            Assert.That(outcome.Status, Is.EqualTo(GuiderTwinDeleteStatus.Failed));
            Assert.That(outcome.Reason, Does.Contain("profile is locked"));
            Assert.That(daemon.EquipmentConnected, Is.True, "the equipment was only released for the delete");
        }

        [Test]
        public async Task The_twin_preview_reports_presence_selection_and_whether_a_delete_can_run_now() {
            await using var fake = FakeGuider.Start();
            var daemon = new ProfileDaemon(fake);
            daemon.Profiles.Add((2, "Old Rig"));
            using var svc = await ConnectedAgainstAsync(fake, "Rig A").ConfigureAwait(false);

            var old = await svc.DescribeAraGuiderTwinAsync("Old Rig", Guid.NewGuid(), CancellationToken.None).ConfigureAwait(false);
            Assert.That(old, Is.EqualTo(new GuiderTwinStatus(true, false, true, null)));
            var selected = await svc.DescribeAraGuiderTwinAsync("Rig A", Guid.NewGuid(), CancellationToken.None).ConfigureAwait(false);
            Assert.That(selected.SelectedOnDaemon, Is.True);
            var ghost = await svc.DescribeAraGuiderTwinAsync("Ghost", Guid.NewGuid(), CancellationToken.None).ConfigureAwait(false);
            Assert.That(ghost.Exists, Is.False);

            fake.OnRpc("get_app_state", JsonValue.Create("Calibrating"));
            var busy = await svc.DescribeAraGuiderTwinAsync("Old Rig", Guid.NewGuid(), CancellationToken.None).ConfigureAwait(false);
            Assert.That(busy.CanDeleteNow, Is.False);
            Assert.That(busy.Reason, Does.Contain("calibrating"));

            using var offline = NewTwinService(null, () => (Guid.NewGuid(), "Rig A"));
            var unknown = await offline.DescribeAraGuiderTwinAsync("Old Rig", Guid.NewGuid(), CancellationToken.None).ConfigureAwait(false);
            Assert.That(unknown.Exists, Is.Null);
            Assert.That(unknown.CanDeleteNow, Is.False);
        }

        // ── #1156 — terminal status behind the guider 202s ──────────────────────────────────────

        private static System.Text.Json.JsonElement? Single(RecordingBroadcaster ws, string type) {
            var list = ws.Of(type);
            return list.Count == 1 ? list[0] : null;
        }

        [Test]
        public async Task A_refused_rest_dither_ends_in_failed_terminal_events_carrying_the_202s_operation_id() {
            // The guider is Stopped, so PHD2Guider.Dither refuses (not guiding) and returns false
            // — which used to vanish. Both terminal events now say so, bound to the 202.
            await using var fake = FakeGuider.Start();
            _ = new ProfileDaemon(fake);
            fake.OnRpc("get_app_state", JsonValue.Create("Stopped"));
            var ws = new RecordingBroadcaster();
            using var svc = await ConnectedAgainstAsync(fake, "Rig A", ws).ConfigureAwait(false);

            var accepted = await svc.DitherAsync(3.0, idempotencyKey: null, CancellationToken.None).ConfigureAwait(false);

            Assert.That(await WaitUntilAsync(() => ws.Of("guider.operation_complete").Count == 1 && ws.Of("guider.dither_complete").Count == 1).ConfigureAwait(false),
                Is.True, "both terminal events must follow the refused dither");
            var op = Single(ws, "guider.operation_complete")!.Value;
            Assert.That(op.GetProperty("operation_id").GetString(), Is.EqualTo(accepted.OperationId.ToString()));
            Assert.That(op.GetProperty("operation").GetString(), Is.EqualTo("guider.dither"));
            Assert.That(op.GetProperty("ok").GetBoolean(), Is.False);
            Assert.That(op.GetProperty("error").GetString(), Is.EqualTo("refused"), "a false return is a refusal, as the contract says");
            var dither = Single(ws, "guider.dither_complete")!.Value;
            Assert.That(dither.GetProperty("ok").GetBoolean(), Is.False);
            Assert.That(dither.GetProperty("error").GetString(), Is.EqualTo("refused"));
            Assert.That(dither.GetProperty("operation_id").GetString(), Is.EqualTo(accepted.OperationId.ToString()));
        }

        [Test]
        public async Task A_refused_dither_after_a_failed_settle_does_not_inherit_the_old_settle_error() {
            // r1 finding: the previous dither's SettleDone error was read back as this dither's verdict.
            await using var fake = FakeGuider.Start();
            _ = new ProfileDaemon(fake);
            var appState = "Guiding";
            fake.OnRpc("get_app_state", _ => JsonValue.Create(appState));
            var dithers = 0;
            fake.OnRpc("dither", _ => { Interlocked.Increment(ref dithers); return JsonValue.Create(0); });
            var ws = new RecordingBroadcaster();
            using var svc = await ConnectedAgainstAsync(fake, "Rig A", ws).ConfigureAwait(false);
            await fake.BroadcastAsync(PhdEvents.AppState("Guiding")).ConfigureAwait(false);

            await svc.DitherAsync(2.0, idempotencyKey: null, CancellationToken.None).ConfigureAwait(false);
            Assert.That(await WaitUntilAsync(() => dithers == 1).ConfigureAwait(false), Is.True);
            await fake.BroadcastAsync(PhdEvents.SettleDone(status: 1, error: "lost the star")).ConfigureAwait(false);
            Assert.That(await WaitUntilAsync(() => ws.Of("guider.dither_complete").Count == 1).ConfigureAwait(false), Is.True);
            Assert.That(ws.Of("guider.dither_complete")[0].GetProperty("error").GetString(), Is.EqualTo("lost the star"));

            appState = "LostLock";
            // The lost-star wait is a separate test; here the star stays lost, so keep the wait short.
            var saved = PHD2Guider.LostStarDitherWait;
            PHD2Guider.LostStarDitherWait = TimeSpan.FromSeconds(1);
            try {
                await svc.DitherAsync(2.0, idempotencyKey: null, CancellationToken.None).ConfigureAwait(false);
                Assert.That(await WaitUntilAsync(() => ws.Of("guider.dither_complete").Count == 2).ConfigureAwait(false), Is.True);
            } finally {
                PHD2Guider.LostStarDitherWait = saved;
            }
            Assert.That(dithers, Is.EqualTo(1), "the second dither was refused before any RPC");
            var refused = ws.Of("guider.dither_complete")[1];
            Assert.That(refused.GetProperty("ok").GetBoolean(), Is.False);
            Assert.That(refused.GetProperty("error").GetString(), Is.EqualTo("refused"), "not the stale 'lost the star'");
        }

        [TestCase(false)]
        [TestCase(true)]
        public async Task A_dither_asked_while_a_guide_start_still_settles_goes_out_once_that_is_over(bool stoppedMeanwhile) {
            using var turn = await NotifierTurn.TakeAsync().ConfigureAwait(false); // Notifier.Use is process-global
            // #1871 — a dither by the API right after a guide start: the guider refuses it while the start's request is
            // open. That was a critical "Equipment error"; nothing is wrong, and the dither only has to wait.
            await using var fake = FakeGuider.Start();
            _ = new ProfileDaemon(fake);
            var appState = "Guiding";
            fake.OnRpc("get_app_state", _ => JsonValue.Create(Volatile.Read(ref appState)));
            var open = 1;
            var dithers = 0;
            fake.OnRpc("dither", _ => {
                Interlocked.Increment(ref dithers);
                return Volatile.Read(ref open) == 0 ? JsonValue.Create(0)
                    : throw new InvalidOperationException("Cannot initiate dither while guide is in progress");
            });
            var ws = new RecordingBroadcaster();
            using var svc = await ConnectedAgainstAsync(fake, "Rig A", ws).ConfigureAwait(false);
            await fake.BroadcastAsync(PhdEvents.AppState("Guiding")).ConfigureAwait(false);
            var sink = new NoticeSink();
            var previous = OpenAstroAra.Core.Utility.Notification.Notifier.Current;
            OpenAstroAra.Core.Utility.Notification.Notifier.Use(sink);
            try {
                await svc.DitherAsync(2.0, idempotencyKey: null, CancellationToken.None).ConfigureAwait(false);
                Assert.That(await WaitUntilAsync(() => dithers == 1).ConfigureAwait(false), Is.True);
                Assert.That(ws.Of("guider.dither_complete"), Is.Empty, "it waits");

                Volatile.Write(ref open, 0);
                if (stoppedMeanwhile) {
                    Volatile.Write(ref appState, "Stopped");
                }
                // The start's own end, with an error: it is not the dither's verdict.
                await fake.BroadcastAsync(PhdEvents.SettleDone(status: 1, error: "timed-out waiting for guider to settle")).ConfigureAwait(false);
                if (!stoppedMeanwhile) {
                    Assert.That(await WaitUntilAsync(() => dithers == 2).ConfigureAwait(false), Is.True, "the dither never went out");
                    await fake.BroadcastAsync(PhdEvents.SettleDone()).ConfigureAwait(false);
                }

                Assert.That(await WaitUntilAsync(() => ws.Of("guider.dither_complete").Count == 1).ConfigureAwait(false), Is.True);
                Assert.That(ws.Of("guider.dither_complete")[0].GetProperty("ok").GetBoolean(), Is.EqualTo(!stoppedMeanwhile));
                Assert.That(dithers, Is.EqualTo(stoppedMeanwhile ? 1 : 2), "no dither after a stop");
                Assert.That(sink.Messages, Has.None.Contains("Cannot initiate"), "a wait is not the user's problem");
            } finally {
                OpenAstroAra.Core.Utility.Notification.Notifier.Use(previous);
            }
        }

        private sealed class NoticeSink : OpenAstroAra.Core.Utility.Notification.INotifierSink {
            public readonly System.Collections.Concurrent.ConcurrentQueue<string> Messages = new();
            public void Notify(bool isError, string? header, string message) => Messages.Enqueue(message);
        }

        [Test]
        public async Task A_dither_waits_for_a_briefly_lost_star_and_goes_ahead_when_it_is_back() {
            // 2026-10-18 21:54: "No star found" on two frames, the dither was refused at once and the run
            // parked awaiting the user although the guider had its star back three seconds later.
            await using var fake = FakeGuider.Start();
            _ = new ProfileDaemon(fake);
            var appState = "LostLock";
            fake.OnRpc("get_app_state", _ => JsonValue.Create(appState));
            var dithers = 0;
            fake.OnRpc("dither", _ => { Interlocked.Increment(ref dithers); return JsonValue.Create(0); });
            var ws = new RecordingBroadcaster();
            using var svc = await ConnectedAgainstAsync(fake, "Rig A", ws).ConfigureAwait(false);
            var saved = PHD2Guider.LostStarDitherWait;
            PHD2Guider.LostStarDitherWait = TimeSpan.FromSeconds(10);
            try {
                await svc.DitherAsync(2.0, idempotencyKey: null, CancellationToken.None).ConfigureAwait(false);
                await Task.Delay(1200).ConfigureAwait(false);
                Assert.That(dithers, Is.EqualTo(0), "no dither while the star is lost");
                appState = "Guiding";
                Assert.That(await WaitUntilAsync(() => dithers == 1).ConfigureAwait(false), Is.True, "the dither went ahead once the star was back");
            } finally {
                PHD2Guider.LostStarDitherWait = saved;
            }
        }

        [Test]
        public async Task A_dither_on_a_calibrating_or_paused_guider_is_refused_with_that_reason() {
            // The sequencer restarts guiding only on a plain refusal; these two name themselves so the
            // run parks on them instead of sending `guide` over a calibration or a deliberate pause.
            await using var fake = FakeGuider.Start();
            _ = new ProfileDaemon(fake);
            var appState = "Calibrating";
            fake.OnRpc("get_app_state", _ => JsonValue.Create(appState));
            var ws = new RecordingBroadcaster();
            using var svc = await ConnectedAgainstAsync(fake, "Rig A", ws).ConfigureAwait(false);

            await svc.DitherAsync(2.0, idempotencyKey: null, CancellationToken.None).ConfigureAwait(false);
            Assert.That(await WaitUntilAsync(() => ws.Of("guider.dither_complete").Count == 1).ConfigureAwait(false), Is.True);
            Assert.That(ws.Of("guider.dither_complete")[0].GetProperty("error").GetString(), Is.EqualTo("the guider is calibrating"));

            appState = "Paused";
            await svc.DitherAsync(2.0, idempotencyKey: null, CancellationToken.None).ConfigureAwait(false);
            Assert.That(await WaitUntilAsync(() => ws.Of("guider.dither_complete").Count == 2).ConfigureAwait(false), Is.True);
            Assert.That(ws.Of("guider.dither_complete")[1].GetProperty("error").GetString(), Is.EqualTo("the guider is paused"));
        }

        [Test]
        public async Task A_dither_whose_star_stays_lost_is_refused_after_the_wait() {
            await using var fake = FakeGuider.Start();
            _ = new ProfileDaemon(fake);
            fake.OnRpc("get_app_state", JsonValue.Create("LostLock"));
            var dithers = 0;
            fake.OnRpc("dither", _ => { Interlocked.Increment(ref dithers); return JsonValue.Create(0); });
            var ws = new RecordingBroadcaster();
            using var svc = await ConnectedAgainstAsync(fake, "Rig A", ws).ConfigureAwait(false);
            var saved = PHD2Guider.LostStarDitherWait;
            PHD2Guider.LostStarDitherWait = TimeSpan.FromSeconds(1.5);
            try {
                await svc.DitherAsync(2.0, idempotencyKey: null, CancellationToken.None).ConfigureAwait(false);
                Assert.That(await WaitUntilAsync(() => ws.Of("guider.dither_complete").Count == 1).ConfigureAwait(false), Is.True);
                Assert.That(dithers, Is.EqualTo(0));
                Assert.That(ws.Of("guider.dither_complete")[0].GetProperty("error").GetString(), Is.EqualTo("refused"));
            } finally {
                PHD2Guider.LostStarDitherWait = saved;
            }
        }

        [Test]
        public async Task Renaming_the_selected_twin_while_guiding_is_skipped_so_the_run_keeps_its_guider() {
            // r1 finding: releasing the equipment for the rename sends stop_capture — a Settings
            // rename of the active profile must not kill a guided run.
            await using var fake = FakeGuider.Start();
            var daemon = new ProfileDaemon(fake);
            fake.OnRpc("get_app_state", JsonValue.Create("Guiding"));
            using var svc = await ConnectedAgainstAsync(fake, "Rig A").ConfigureAwait(false);
            await fake.BroadcastAsync(PhdEvents.AppState("Guiding")).ConfigureAwait(false);
            daemon.SetConnected.Clear();

            var ok = await svc.TryRenameAraGuiderProfileAsync("Rig A", Guid.NewGuid(), "Rig A mk2", CancellationToken.None).ConfigureAwait(false);

            Assert.That(ok, Is.False, "skipped, not done — the operator renames again once guiding has stopped");
            Assert.That(daemon.Renamed, Is.Empty);
            Assert.That(daemon.SetConnected, Is.Empty, "no stop_capture / set_connected false while guiding");
            Assert.That(daemon.Profiles, Does.Contain((1, "Rig A")), "the twin keeps its name");
        }

        [Test]
        public void Only_a_stopped_guider_may_lose_its_equipment_for_a_rename() {
            Assert.That(PHD2Guider.IsIdleAppState("Stopped"), Is.True);
            Assert.That(PHD2Guider.IsIdleAppState(null), Is.True, "an unreported state is not a reason to refuse");
            foreach (var busy in new[] { "Looping", "Selected", "Calibrating", "Guiding", "LostLock", "Paused" }) {
                Assert.That(PHD2Guider.IsIdleAppState(busy), Is.False, busy);
            }
        }

        [Test]
        public void Twins_match_case_insensitively_like_the_daemon() {
            Assert.That(GuiderService.SameTwin("Rig A", "rig a"), Is.True);
            Assert.That(GuiderService.SameTwin("Rig A", "Rig B"), Is.False);
        }

        [Test]
        public async Task A_rest_dither_that_settles_reports_ok_and_a_settle_error_reports_the_daemons_text() {
            await using var fake = FakeGuider.Start();
            _ = new ProfileDaemon(fake);
            fake.OnRpc("get_app_state", JsonValue.Create("Guiding"));
            var dithers = 0;
            fake.OnRpc("dither", _ => { Interlocked.Increment(ref dithers); return JsonValue.Create(0); });
            var ws = new RecordingBroadcaster();
            using var svc = await ConnectedAgainstAsync(fake, "Rig A", ws).ConfigureAwait(false);
            await fake.BroadcastAsync(PhdEvents.AppState("Guiding")).ConfigureAwait(false);

            var first = await svc.DitherAsync(2.0, idempotencyKey: null, CancellationToken.None).ConfigureAwait(false);
            Assert.That(await WaitUntilAsync(() => dithers == 1).ConfigureAwait(false), Is.True, "the dither RPC was sent");
            await fake.BroadcastAsync(PhdEvents.SettleDone(status: 0)).ConfigureAwait(false);
            Assert.That(await WaitUntilAsync(() => ws.Of("guider.dither_complete").Count == 1).ConfigureAwait(false), Is.True);
            var ok = ws.Of("guider.dither_complete")[0];
            Assert.That(ok.GetProperty("ok").GetBoolean(), Is.True, "a clean SettleDone is the success case");
            Assert.That(ok.TryGetProperty("error", out _), Is.False);
            Assert.That(ok.GetProperty("operation_id").GetString(), Is.EqualTo(first.OperationId.ToString()));

            var second = await svc.DitherAsync(2.0, idempotencyKey: null, CancellationToken.None).ConfigureAwait(false);
            Assert.That(await WaitUntilAsync(() => dithers == 2).ConfigureAwait(false), Is.True);
            await fake.BroadcastAsync(PhdEvents.SettleDone(status: 1, error: "timed-out waiting for guider to settle")).ConfigureAwait(false);
            Assert.That(await WaitUntilAsync(() => ws.Of("guider.dither_complete").Count == 2).ConfigureAwait(false), Is.True);
            var failed = ws.Of("guider.dither_complete")[1];
            Assert.That(failed.GetProperty("ok").GetBoolean(), Is.False,
                "Dither() returned true (the RPC was sent) — the settle verdict is what the client needs");
            Assert.That(failed.GetProperty("error").GetString(), Is.EqualTo("timed-out waiting for guider to settle"));
            Assert.That(failed.GetProperty("operation_id").GetString(), Is.EqualTo(second.OperationId.ToString()));
            var ops = ws.Of("guider.operation_complete");
            Assert.That(ops.Select(o => o.GetProperty("ok").GetBoolean()), Is.EqualTo(OkThenFailed));
        }

        // ── the sequencer's dither (IGuiderRole.DitherAsync) and how it ended ──

        private static Task SettleWhenSentAsync(FakeGuider fake, Func<int> dithers, int n, JsonObject settleDone) =>
            Task.Run(async () => {
                await WaitUntilAsync(() => dithers() >= n).ConfigureAwait(false);
                await fake.BroadcastAsync(settleDone).ConfigureAwait(false);
            });

        [Test]
        public async Task A_sequencer_dither_that_settles_has_no_verdict_and_a_settle_timeout_is_the_verdict() {
            await using var fake = FakeGuider.Start();
            _ = new ProfileDaemon(fake);
            fake.OnRpc("get_app_state", JsonValue.Create("Guiding"));
            var dithers = 0;
            fake.OnRpc("dither", _ => { Interlocked.Increment(ref dithers); return JsonValue.Create(0); });
            var ws = new RecordingBroadcaster();
            using var svc = await ConnectedAgainstAsync(fake, "Rig A", ws).ConfigureAwait(false);
            await fake.BroadcastAsync(PhdEvents.AppState("Guiding")).ConfigureAwait(false);

            var settle = SettleWhenSentAsync(fake, () => dithers, 1, PhdEvents.SettleDone(status: 0));
            var settled = await svc.DitherAsync(CancellationToken.None).ConfigureAwait(false);
            await settle.ConfigureAwait(false);
            Assert.That(settled.SettleError, Is.Null, "settled: no verdict for the Dither instruction to act on");

            settle = SettleWhenSentAsync(fake, () => dithers, 2, PhdEvents.SettleDone(status: 1, error: "timed-out waiting for guider to settle"));
            var timedOut = await svc.DitherAsync(CancellationToken.None).ConfigureAwait(false);
            await settle.ConfigureAwait(false);
            Assert.That(timedOut.SettleError, Is.EqualTo("timed-out waiting for guider to settle"));
            Assert.That(await WaitUntilAsync(() => ws.Of("guider.dither_complete").Count == 2).ConfigureAwait(false), Is.True);
            Assert.That(ws.Of("guider.dither_complete")[1].GetProperty("error").GetString(), Is.EqualTo("timed-out waiting for guider to settle"));
        }

        [Test]
        public async Task A_dither_the_guider_rejects_carries_its_reason_and_a_disconnected_guider_says_that() {
            await using var fake = FakeGuider.Start();
            _ = new ProfileDaemon(fake);
            fake.OnRpc("get_app_state", JsonValue.Create("Guiding"));
            // A result factory that throws is answered as a JSON-RPC error with that message.
            fake.OnRpc("dither", _ => throw new InvalidOperationException("dither amount out of range"));
            var ws = new RecordingBroadcaster();
            using var svc = await ConnectedAgainstAsync(fake, "Rig A", ws).ConfigureAwait(false);
            await fake.BroadcastAsync(PhdEvents.AppState("Guiding")).ConfigureAwait(false);

            var rejected = await svc.DitherAsync(CancellationToken.None).Refusal().ConfigureAwait(false);
            Assert.That(rejected, Is.Not.Null.And.Not.InstanceOf<EquipmentRefusedException>());
            Assert.That(rejected!.Message, Does.Contain("dither amount out of range"), "the guider's own reason, not a bare 'refused'");
            Assert.That(await WaitUntilAsync(() => ws.Of("guider.dither_complete").Count == 1).ConfigureAwait(false), Is.True);
            Assert.That(ws.Of("guider.dither_complete")[0].GetProperty("error").GetString(), Does.Contain("dither amount out of range"));

            // The guider drops before the retry: the verdict must not be the previous one (round 5 finding).
            await svc.DisconnectAsync(idempotencyKey: null, CancellationToken.None).ConfigureAwait(false);
            Assert.That(await WaitUntilAsync(() => svc.GetAsync(CancellationToken.None).Result?.State != EquipmentConnectionState.Connected).ConfigureAwait(false), Is.True);
            await Assert.ThatAsync(() => svc.DitherAsync(CancellationToken.None), Throws.InstanceOf<EquipmentRefusedException>()
                .With.Property(nameof(EquipmentRefusedException.Cause)).EqualTo(EquipmentRefusalCause.NotConnected)
                .And.Message.EqualTo("the guider is not connected"), "never the stale reason");
        }

        [Test]
        public async Task A_rest_stop_with_nothing_running_is_reported_as_refused() {
            await using var fake = FakeGuider.Start();
            _ = new ProfileDaemon(fake);
            fake.OnRpc("get_app_state", JsonValue.Create("Stopped"));
            var ws = new RecordingBroadcaster();
            using var svc = await ConnectedAgainstAsync(fake, "Rig A", ws).ConfigureAwait(false);

            var accepted = await svc.StopGuidingAsync(idempotencyKey: null, CancellationToken.None).ConfigureAwait(false);

            Assert.That(await WaitUntilAsync(() => ws.Of("guider.operation_complete").Count == 1).ConfigureAwait(false), Is.True);
            var op = ws.Of("guider.operation_complete")[0];
            Assert.That(op.GetProperty("operation").GetString(), Is.EqualTo("guider.stop"));
            Assert.That(op.GetProperty("operation_id").GetString(), Is.EqualTo(accepted.OperationId.ToString()));
            Assert.That(op.GetProperty("ok").GetBoolean(), Is.False, "PHD2Guider.StopGuiding returns false when already idle");
            Assert.That(op.GetProperty("error").GetString(), Is.EqualTo("refused"));
            Assert.That(ws.Of("guider.dither_complete"), Is.Empty, "only a dither publishes dither_complete");
        }

        [Test]
        public async Task A_rest_start_the_guider_gives_up_on_ends_at_once_with_the_guiders_reason() {
            // #1664 — the guider stopped capturing (its Guide Camera was not connected) and said so in a
            // SettleDone; the start waited out the 30 s star timeout and reported a bare "refused".
            await using var fake = FakeGuider.Start();
            _ = new ProfileDaemon(fake);
            var ws = new RecordingBroadcaster();
            using var svc = await ConnectedAgainstAsync(fake, "Rig A", ws).ConfigureAwait(false);

            var accepted = await svc.StartGuidingAsync(idempotencyKey: null, CancellationToken.None).ConfigureAwait(false);
            Assert.That(await WaitUntilAsync(() => fake.ReceivedMethods.Contains("guide")).ConfigureAwait(false), Is.True);
            await fake.BroadcastAsync(PhdEvents.SettleDone(status: 1, error: "Stopped capturing")).ConfigureAwait(false);

            Assert.That(await WaitUntilAsync(() => ws.Of("guider.operation_complete").Count == 1).ConfigureAwait(false), Is.True,
                "the start ends well inside the 30 s guide-star timeout");
            var op = ws.Of("guider.operation_complete")[0];
            Assert.That(op.GetProperty("operation").GetString(), Is.EqualTo("guider.start"));
            Assert.That(op.GetProperty("operation_id").GetString(), Is.EqualTo(accepted.OperationId.ToString()));
            Assert.That(op.GetProperty("ok").GetBoolean(), Is.False);
            Assert.That(op.GetProperty("error").GetString(), Does.Contain("Stopped capturing"));
        }

        [Test]
        public async Task A_start_connects_the_guiders_equipment_first_instead_of_being_refused() {
            // #1875 — the 2026-11-13 night: three pauses on the guider's own "all equipment must be connected
            // first", started on the fourth Resume. The start now connects the equipment itself.
            await using var fake = FakeGuider.Start();
            var daemon = new ProfileDaemon(fake) { EquipmentConnected = false };
            var guiding = 0;
            fake.OnRpc("get_app_state", _ => JsonValue.Create(Volatile.Read(ref guiding) == 0 ? "Stopped" : "Guiding"));
            fake.OnRpc("get_calibrated", JsonValue.Create(true));
            fake.OnRpc("get_lock_position", new JsonArray(100.0, 100.0));
            fake.OnRawRpc("guide", id => {
                if (!daemon.EquipmentConnected) { return RpcError(id, 1, "all equipment must be connected first"); }
                Volatile.Write(ref guiding, 1);
                return RpcOk(id);
            });
            using var svc = CalibratedTonightService(Mock.Of<IDiagnosticsService>());
            await ConnectToAsync(svc, fake).ConfigureAwait(false);
            daemon.EquipmentConnected = false; // the connect handshake may have connected it; the guider drops it again
            daemon.SetConnected.Clear();

            var ok = await SettlingAsync(fake, svc.StartGuidingAsync(false, new Progress<OpenAstroAra.Core.Model.ApplicationStatus>(), CancellationToken.None).Guides()).ConfigureAwait(false);

            Assert.That(ok, Is.True, "guiding started on the first attempt");
            Assert.That(daemon.SetConnected, Is.EqualTo(new List<bool> { true }), "the start asked the guider to connect its equipment");
        }

        [Test]
        public async Task A_run_paused_on_the_guiders_unconnected_equipment_says_so_plainly() {
            // #1875 review — the guider refuses "guide" with an RPC error: the start returns false and nothing
            // throws, so the plain reason has to come from the guider's last start error, not an exception.
            await using var fake = FakeGuider.Start();
            _ = new ProfileDaemon(fake);
            fake.OnRpc("get_calibrated", JsonValue.Create(true));
            fake.OnRpc("get_lock_position", new JsonArray(100.0, 100.0));
            fake.OnRawRpc("guide", id => RpcError(id, 1, "all equipment must be connected first"));
            using var svc = CalibratedTonightService(Mock.Of<IDiagnosticsService>());
            await ConnectToAsync(svc, fake).ConfigureAwait(false);
            var gate = new OpenAstroAra.Sequencer.Utility.PauseGate();
            var item = new OpenAstroAra.Sequencer.SequenceItem.Guider.StartGuiding(svc);
            item.AttachNewParent(new OpenAstroAra.Sequencer.Container.SequenceRootContainer { PauseGate = gate });
            string? status = null;
            using var cts = new CancellationTokenSource();

            var execute = item.Execute(new SyncProgress(s => status = s.Status), cts.Token);

            Assert.That(await WaitUntilAsync(() => gate.IsPauseRequested).ConfigureAwait(false), Is.True, "the run paused");
            Assert.That(status, Does.Contain("the guider's camera or mount is not connected"));
            await cts.CancelAsync().ConfigureAwait(false);
            await Assert.CatchAsync<OperationCanceledException>(() => execute.WaitAsync(TimeSpan.FromSeconds(10))).ConfigureAwait(false);
        }

        [Test]
        public async Task Two_overlapping_starts_send_the_guider_one_guide_request() {
            // #1589 field report — two starts at once shared one armed flag and one error, so the second start's
            // failure was reported against the first. The second start now waits for the first and finds the
            // guider guiding.
            await using var fake = FakeGuider.Start();
            _ = new ProfileDaemon(fake);
            var armed = 0;
            var guiding = 0;
            var stoppedAnswers = 0;
            fake.OnRpc("get_app_state", _ => {
                if (Volatile.Read(ref guiding) != 0) { return JsonValue.Create("Guiding"); }
                if (Volatile.Read(ref armed) != 0) {
                    // Hold the first start here until a second one arrives (or 1.5 s pass), so two starts overlap.
                    Interlocked.Increment(ref stoppedAnswers);
                    var until = DateTime.UtcNow.AddSeconds(1.5);
                    while (Volatile.Read(ref stoppedAnswers) < 2 && DateTime.UtcNow < until) { Thread.Sleep(20); }
                }
                return JsonValue.Create("Stopped");
            });
            fake.OnRpc("get_calibrated", JsonValue.Create(true));
            fake.OnRpc("get_lock_position", new JsonArray(100.0, 100.0));
            fake.OnRpc("guide", _ => { Volatile.Write(ref guiding, 1); return JsonValue.Create(0); });
            using var svc = CalibratedTonightService(Mock.Of<IDiagnosticsService>());
            await ConnectToAsync(svc, fake).ConfigureAwait(false);
            Volatile.Write(ref armed, 1);

            var first = svc.StartGuidingAsync(false, new Progress<OpenAstroAra.Core.Model.ApplicationStatus>(), CancellationToken.None).Guides();
            var second = svc.StartGuidingAsync(false, new Progress<OpenAstroAra.Core.Model.ApplicationStatus>(), CancellationToken.None).Guides();
            var both = Task.WhenAll(first, second);
            var deadline = DateTime.UtcNow.AddSeconds(30);
            while (!both.IsCompleted && DateTime.UtcNow < deadline) {
                await fake.BroadcastAsync(PhdEvents.SettleDone()).ConfigureAwait(false);
                await Task.Delay(100).ConfigureAwait(false);
            }

            Assert.That(both.IsCompleted, Is.True, "both starts ended");
            Assert.That(await first.ConfigureAwait(false), Is.True);
            Assert.That(await second.ConfigureAwait(false), Is.True, "the second start found the guider guiding");
            Assert.That(fake.ReceivedMethods.Count(m => m == "guide"), Is.EqualTo(1), "one guide request, not one per start");
        }

        /// <summary>Reports on the caller's thread, so the status is set before the pause is requested.</summary>
        private sealed class SyncProgress(Action<OpenAstroAra.Core.Model.ApplicationStatus> report) : IProgress<OpenAstroAra.Core.Model.ApplicationStatus> {
            public void Report(OpenAstroAra.Core.Model.ApplicationStatus value) => report(value);
        }

        [Test]
        public async Task A_rest_start_that_began_guiding_succeeds_when_its_settle_times_out() {
            // #1664 review — once guiding has begun, a settle-timeout SettleDone (the guider still guiding) is
            // the settle verdict, not a failed start; only errors before guiding began end the start.
            await using var fake = FakeGuider.Start();
            _ = new ProfileDaemon(fake);
            var guiding = 0;
            var stateAnswersGuiding = 0;
            fake.OnRpc("get_app_state", _ => {
                if (Volatile.Read(ref guiding) == 0) { return JsonValue.Create("Stopped"); }
                Interlocked.Increment(ref stateAnswersGuiding);
                return JsonValue.Create("Guiding");
            });
            fake.OnRpc("get_calibrated", JsonValue.Create(true));
            fake.OnRpc("get_lock_position", new JsonArray(100.0, 100.0));
            fake.OnRpc("guide", _ => { Volatile.Write(ref guiding, 1); return JsonValue.Create(0); });
            var ws = new RecordingBroadcaster();
            using var svc = await ConnectedAgainstAsync(fake, "Rig A", ws).ConfigureAwait(false);

            await svc.StartGuidingAsync(idempotencyKey: null, CancellationToken.None).ConfigureAwait(false);
            Assert.That(await WaitUntilAsync(() => stateAnswersGuiding > 0).ConfigureAwait(false), Is.True, "the start saw the guider guiding");
            await Task.Delay(500).ConfigureAwait(false); // let the start pass its guiding-has-begun point
            var timedOut = PhdEvents.SettleDone(status: 1, error: "timed-out waiting for guider to settle");
            for (var i = 0; i < 50 && ws.Of("guider.operation_complete").Count == 0; i++) {
                await fake.BroadcastAsync(timedOut).ConfigureAwait(false);
                await Task.Delay(100).ConfigureAwait(false);
            }

            Assert.That(await WaitUntilAsync(() => ws.Of("guider.operation_complete").Count == 1).ConfigureAwait(false), Is.True);
            var op = ws.Of("guider.operation_complete")[0];
            Assert.That(op.GetProperty("operation").GetString(), Is.EqualTo("guider.start"));
            Assert.That(op.GetProperty("ok").GetBoolean(), Is.True, "guiding began; the settle timeout does not fail the start");
        }

        private static GuiderService CalibratedTonightService(IDiagnosticsService diagnostics) =>
            new(new HeadlessProfileService(), NewRecovery(), NullLogger<GuiderService>.Instance, Mock.Of<IGuiderProcessSupervisor>(),
                diagnostics: diagnostics, araProfileResolver: () => (Guid.NewGuid(), "Rig A"));

        private static async Task ConnectToAsync(GuiderService svc, FakeGuider fake) {
            await svc.ConnectAsync(new GuiderConnectRequestDto("127.0.0.1", fake.Port), idempotencyKey: null, CancellationToken.None).ConfigureAwait(false);
            Assert.That(await PollAsync(svc, d => d.State == EquipmentConnectionState.Connected).ConfigureAwait(false), Is.Not.Null);
        }

        private static string RpcError(string id, int code, string message) =>
            "{\"jsonrpc\":\"2.0\",\"error\":{\"code\":" + code + ",\"message\":\"" + message + "\"},\"id\":" + id + "}";

        private static string RpcOk(string id) => "{\"jsonrpc\":\"2.0\",\"result\":0,\"id\":" + id + "}";

        private const string CalibrationFailed = "guider.calibration.failed";

        // A start waits out the settle after guiding begins; the fake never settles on its own.
        private static async Task<bool> SettlingAsync(FakeGuider fake, Task<bool> start) {
            while (!start.IsCompleted) {
                await fake.BroadcastAsync(PhdEvents.SettleDone()).ConfigureAwait(false);
                await Task.Delay(200).ConfigureAwait(false);
            }
            return await start.ConfigureAwait(false);
        }

        [Test]
        public async Task The_nights_first_start_recalibrates_the_next_does_not_and_a_new_night_does_again() {
            await using var fake = FakeGuider.Start();
            _ = new ProfileDaemon(fake);
            var guiding = 0;
            var recalibrate = new List<bool>();
            fake.OnRpc("get_app_state", _ => JsonValue.Create(Volatile.Read(ref guiding) == 0 ? "Stopped" : "Guiding"));
            fake.OnRpc("get_calibrated", JsonValue.Create(true));
            fake.OnRpc("get_lock_position", new JsonArray(100.0, 100.0));
            fake.OnRpc("guide", p => {
                lock (recalibrate) { recalibrate.Add(p["params"]?["recalibrate"]?.GetValue<bool>() ?? false); }
                Volatile.Write(ref guiding, 1);
                return JsonValue.Create(0);
            });
            var diagnostics = new Mock<IDiagnosticsService>();
            using var svc = CalibratedTonightService(diagnostics.Object);
            await ConnectToAsync(svc, fake).ConfigureAwait(false);
            var now = new DateTimeOffset(2026, 11, 10, 22, 0, 0, TimeSpan.Zero);
            svc.CalibrationNightClock = () => now;
            var noProgress = new Progress<OpenAstroAra.Core.Model.ApplicationStatus>();

            Assert.That(await SettlingAsync(fake, svc.StartGuidingCalibratedTonightAsync(noProgress, CancellationToken.None).Guides()).ConfigureAwait(false), Is.True);
            Volatile.Write(ref guiding, 0);
            Assert.That(await SettlingAsync(fake, svc.StartGuidingCalibratedTonightAsync(noProgress, CancellationToken.None).Guides()).ConfigureAwait(false), Is.True);
            Volatile.Write(ref guiding, 0);
            now = now.AddDays(1);
            Assert.That(await SettlingAsync(fake, svc.StartGuidingCalibratedTonightAsync(noProgress, CancellationToken.None).Guides()).ConfigureAwait(false), Is.True);

            Assert.That(string.Join(",", recalibrate), Is.EqualTo("True,False,True"));
            diagnostics.Verify(d => d.ClearOpenEventsByTypeAsync(CalibrationFailed, It.IsAny<DateTimeOffset>(), It.IsAny<CancellationToken>()), Times.Exactly(2));
        }

        [Test]
        public async Task A_calibration_from_the_other_pier_side_is_never_reused() {
            // #1589 field report (2026-12-12): a park and return put the mount on the East side with a West
            // calibration; the guider flipped it with "Meridian flip reverses Dec" off and Dec ran away.
            await using var fake = FakeGuider.Start();
            _ = new ProfileDaemon(fake);
            var guiding = 0;
            var recalibrate = new List<bool>();
            fake.OnRpc("get_app_state", _ => JsonValue.Create(Volatile.Read(ref guiding) == 0 ? "Stopped" : "Guiding"));
            fake.OnRpc("get_calibrated", JsonValue.Create(true));
            fake.OnRpc("get_calibration_data", new JsonObject { ["calibrated"] = true, ["pierSide"] = "West" });
            fake.OnRpc("get_lock_position", new JsonArray(100.0, 100.0));
            fake.OnRpc("guide", p => {
                lock (recalibrate) { recalibrate.Add(p["params"]?["recalibrate"]?.GetValue<bool>() ?? false); }
                Volatile.Write(ref guiding, 1);
                return JsonValue.Create(0);
            });
            using var svc = CalibratedTonightService(Mock.Of<IDiagnosticsService>());
            await ConnectToAsync(svc, fake).ConfigureAwait(false);
            var mountSide = "West";
            svc.MountPierSide = () => mountSide;
            var noProgress = new Progress<OpenAstroAra.Core.Model.ApplicationStatus>();

            Assert.That(await SettlingAsync(fake, svc.StartGuidingAsync(false, noProgress, CancellationToken.None).Guides()).ConfigureAwait(false), Is.True);
            Volatile.Write(ref guiding, 0);
            mountSide = "East";
            Assert.That(await SettlingAsync(fake, svc.StartGuidingAsync(false, noProgress, CancellationToken.None).Guides()).ConfigureAwait(false), Is.True);

            Assert.That(string.Join(",", recalibrate), Is.EqualTo("False,True"),
                "the same side reuses the calibration; the other side calibrates again");
        }

        [Test]
        public async Task The_nights_later_start_on_the_other_pier_side_calibrates_again() {
            // #1589 field report: "calibrate each night" reused the night's West calibration on the East side.
            await using var fake = FakeGuider.Start();
            _ = new ProfileDaemon(fake);
            var guiding = 0;
            var recalibrate = new List<bool>();
            fake.OnRpc("get_app_state", _ => JsonValue.Create(Volatile.Read(ref guiding) == 0 ? "Stopped" : "Guiding"));
            fake.OnRpc("get_calibrated", JsonValue.Create(true));
            fake.OnRpc("get_calibration_data", new JsonObject { ["calibrated"] = true, ["pierSide"] = "West" });
            fake.OnRpc("get_lock_position", new JsonArray(100.0, 100.0));
            fake.OnRpc("guide", p => {
                lock (recalibrate) { recalibrate.Add(p["params"]?["recalibrate"]?.GetValue<bool>() ?? false); }
                Volatile.Write(ref guiding, 1);
                return JsonValue.Create(0);
            });
            using var svc = CalibratedTonightService(Mock.Of<IDiagnosticsService>());
            await ConnectToAsync(svc, fake).ConfigureAwait(false);
            var now = new DateTimeOffset(2026, 12, 12, 22, 0, 0, TimeSpan.Zero);
            svc.CalibrationNightClock = () => now;
            var mountSide = "West";
            svc.MountPierSide = () => mountSide;
            var noProgress = new Progress<OpenAstroAra.Core.Model.ApplicationStatus>();

            Assert.That(await SettlingAsync(fake, svc.StartGuidingCalibratedTonightAsync(noProgress, CancellationToken.None).Guides()).ConfigureAwait(false), Is.True);
            Volatile.Write(ref guiding, 0);
            mountSide = "East";
            Assert.That(await SettlingAsync(fake, svc.StartGuidingCalibratedTonightAsync(noProgress, CancellationToken.None).Guides()).ConfigureAwait(false), Is.True);

            Assert.That(string.Join(",", recalibrate), Is.EqualTo("True,True"), "the night's first start, then the other side");
        }

        private static GuiderService StoreBackedService(IProfileStore store) =>
            new(new HeadlessProfileService(), NewRecovery(), NullLogger<GuiderService>.Instance, Mock.Of<IGuiderProcessSupervisor>(),
                profileStore: store, diagnostics: Mock.Of<IDiagnosticsService>(), araProfileResolver: () => (Guid.NewGuid(), "Rig A"));

        /// <summary>A fake guider that records each guide request's recalibrate flag and reports the given pier side.</summary>
        private static (FakeGuider Fake, List<bool> Recalibrate, Action Stop) RecordingGuider(string calibrationSide = "West") {
            var fake = FakeGuider.Start();
            _ = new ProfileDaemon(fake);
            var guiding = 0;
            var recalibrate = new List<bool>();
            fake.OnRpc("get_app_state", _ => JsonValue.Create(Volatile.Read(ref guiding) == 0 ? "Stopped" : "Guiding"));
            fake.OnRpc("get_calibrated", JsonValue.Create(true));
            fake.OnRpc("get_calibration_data", new JsonObject { ["calibrated"] = true, ["pierSide"] = calibrationSide });
            fake.OnRpc("get_lock_position", new JsonArray(100.0, 100.0));
            fake.OnRpc("guide", p => {
                lock (recalibrate) { recalibrate.Add(p["params"]?["recalibrate"]?.GetValue<bool>() ?? false); }
                Volatile.Write(ref guiding, 1);
                return JsonValue.Create(0);
            });
            return (fake, recalibrate, () => Volatile.Write(ref guiding, 0));
        }

        [Test]
        public async Task A_calibration_from_the_other_pier_side_is_reused_once_the_flip_Dec_direction_is_known() {
            // The Checklist's Guiding step (2026-12-18): a flip taught Ara whether it reverses Dec, so the guider
            // flips the calibration itself and the other side's calibration is reused.
            var (fake, recalibrate, _) = RecordingGuider();
            await using var _fake = fake;
            var store = new InMemoryProfileStore();
            store.PutGuiderAdvancedSettings(store.GetGuiderAdvancedSettings() with { CalFlipRequiresDecFlip = true });
            using var svc = StoreBackedService(store);
            await ConnectToAsync(svc, fake).ConfigureAwait(false);
            svc.MountPierSide = () => "East";
            var noProgress = new Progress<OpenAstroAra.Core.Model.ApplicationStatus>();

            Assert.That(await SettlingAsync(fake, svc.StartGuidingAsync(false, noProgress, CancellationToken.None).Guides()).ConfigureAwait(false), Is.True);

            Assert.That(string.Join(",", recalibrate), Is.EqualTo("False"), "the West calibration is reused on the East side");
        }

        [Test]
        public async Task Tonights_calibration_is_reused_by_every_target_and_survives_a_daemon_restart() {
            var (fake, recalibrate, stop) = RecordingGuider();
            await using var _fake = fake;
            var store = new InMemoryProfileStore();
            store.PutPhd2Settings(store.GetPhd2Settings() with { GuiderCamera = "ZWO ASI220MM Mini" });
            var now = new DateTimeOffset(2026, 12, 18, 4, 0, 0, TimeSpan.Zero);
            var noProgress = new Progress<OpenAstroAra.Core.Model.ApplicationStatus>();
            using (var first = StoreBackedService(store)) {
                await ConnectToAsync(first, fake).ConfigureAwait(false);
                first.CalibrationNightClock = () => now;
                first.MountPierSide = () => "West";
                Assert.That(await SettlingAsync(fake, first.StartGuidingCalibratedTonightAsync(noProgress, CancellationToken.None).Guides()).ConfigureAwait(false), Is.True);
                stop();
                Assert.That(await SettlingAsync(fake, first.StartGuidingCalibratedTonightAsync(noProgress, CancellationToken.None).Guides()).ConfigureAwait(false), Is.True);
                stop();
            }
            using var restarted = StoreBackedService(store);
            await ConnectToAsync(restarted, fake).ConfigureAwait(false);
            restarted.CalibrationNightClock = () => now.AddHours(2);
            restarted.MountPierSide = () => "West";
            Assert.That(await SettlingAsync(fake, restarted.StartGuidingCalibratedTonightAsync(noProgress, CancellationToken.None).Guides()).ConfigureAwait(false), Is.True);

            Assert.That(string.Join(",", recalibrate), Is.EqualTo("True,False,False"), "one calibration for the night, kept across the restart");
        }

        [Test]
        public async Task Tonights_calibration_is_not_reused_after_the_guide_camera_changed() {
            var (fake, recalibrate, stop) = RecordingGuider();
            await using var _fake = fake;
            var store = new InMemoryProfileStore();
            store.PutPhd2Settings(store.GetPhd2Settings() with { GuiderCamera = "ZWO ASI220MM Mini" });
            using var svc = StoreBackedService(store);
            await ConnectToAsync(svc, fake).ConfigureAwait(false);
            var now = new DateTimeOffset(2026, 12, 18, 4, 0, 0, TimeSpan.Zero);
            svc.CalibrationNightClock = () => now;
            svc.MountPierSide = () => "West";
            var noProgress = new Progress<OpenAstroAra.Core.Model.ApplicationStatus>();

            Assert.That(await SettlingAsync(fake, svc.StartGuidingCalibratedTonightAsync(noProgress, CancellationToken.None).Guides()).ConfigureAwait(false), Is.True);
            stop();
            store.PutPhd2Settings(store.GetPhd2Settings() with { GuiderCamera = "QHY5III585M" });
            Assert.That(await SettlingAsync(fake, svc.StartGuidingAsync(false, noProgress, CancellationToken.None).Guides()).ConfigureAwait(false), Is.True);

            Assert.That(string.Join(",", recalibrate), Is.EqualTo("True,True"), "a new guide camera calibrates again");
        }

        [Test]
        public async Task A_restart_by_a_dither_or_a_recovery_keeps_the_same_rule_as_a_runs_start() {
            // Dither, guiding restore, star-lost recovery and a slew's resume call StartGuiding(false): tonight's
            // calibration is reused there too, and a changed guide camera calibrates again there too.
            var (fake, recalibrate, stop) = RecordingGuider();
            await using var _fake = fake;
            var store = new InMemoryProfileStore();
            store.PutPhd2Settings(store.GetPhd2Settings() with { GuiderCamera = "ZWO ASI220MM Mini" });
            using var svc = StoreBackedService(store);
            await ConnectToAsync(svc, fake).ConfigureAwait(false);
            var now = new DateTimeOffset(2026, 12, 18, 4, 0, 0, TimeSpan.Zero);
            svc.CalibrationNightClock = () => now;
            svc.MountPierSide = () => "West";
            var noProgress = new Progress<OpenAstroAra.Core.Model.ApplicationStatus>();

            Assert.That(await SettlingAsync(fake, svc.StartGuidingCalibratedTonightAsync(noProgress, CancellationToken.None).Guides()).ConfigureAwait(false), Is.True);
            stop();
            Assert.That(await SettlingAsync(fake, svc.StartGuidingAsync(false, noProgress, CancellationToken.None).Guides()).ConfigureAwait(false), Is.True);
            stop();
            store.PutPhd2Settings(store.GetPhd2Settings() with { GuiderCamera = "QHY5III585M" });
            Assert.That(await SettlingAsync(fake, svc.StartGuidingAsync(false, noProgress, CancellationToken.None).Guides()).ConfigureAwait(false), Is.True);

            Assert.That(string.Join(",", recalibrate), Is.EqualTo("True,False,True"));
        }

        [Test]
        public async Task An_off_axis_guiders_rotator_that_turned_calibrates_again() {
            var (fake, recalibrate, stop) = RecordingGuider();
            await using var _fake = fake;
            var store = new InMemoryProfileStore();
            store.PutPhd2Settings(store.GetPhd2Settings() with { GuiderCamera = "ZWO ASI220MM Mini", GuiderSetupType = "oag" });
            using var svc = StoreBackedService(store);
            await ConnectToAsync(svc, fake).ConfigureAwait(false);
            var now = new DateTimeOffset(2026, 12, 18, 4, 0, 0, TimeSpan.Zero);
            svc.CalibrationNightClock = () => now;
            svc.MountPierSide = () => "West";
            double rotator = 10;
            svc.RotatorMechanicalDeg = () => rotator;
            var noProgress = new Progress<OpenAstroAra.Core.Model.ApplicationStatus>();

            Assert.That(await SettlingAsync(fake, svc.StartGuidingCalibratedTonightAsync(noProgress, CancellationToken.None).Guides()).ConfigureAwait(false), Is.True);
            stop();
            rotator = 10.5;
            Assert.That(await SettlingAsync(fake, svc.StartGuidingCalibratedTonightAsync(noProgress, CancellationToken.None).Guides()).ConfigureAwait(false), Is.True);
            stop();
            rotator = 40;
            Assert.That(await SettlingAsync(fake, svc.StartGuidingCalibratedTonightAsync(noProgress, CancellationToken.None).Guides()).ConfigureAwait(false), Is.True);

            Assert.That(string.Join(",", recalibrate), Is.EqualTo("True,False,True"), "half a degree is the same framing; 30° calibrates again");
        }

        [TestCase("oag", 35.0, "True,True,False", "turned by hand: the guide camera turned with it")]
        [TestCase("oag", 2.6, "True,False,False", "nobody turned it")]
        [TestCase("oag", 182.3, "True,False,False", "the mount flipped, the camera did not turn")]
        [TestCase("oag", null, "True,True,False", "asked for, and nobody looked: it may have been turned")]
        [TestCase("guide_scope", 35.0, "True,False,False", "a guide scope stays where it is")]
        public async Task A_camera_turned_by_hand_calibrates_an_off_axis_guider_again(string setup, double? seen, string expected, string why) {
            Assert.That(await CalibrationsAroundATurnAsync(setup, seen, calibratesEachNight: true).ConfigureAwait(false),
                Is.EqualTo(expected), $"the plan's Start Guiding: {why}");
            Assert.That(await CalibrationsAroundATurnAsync(setup, seen, calibratesEachNight: false).ConfigureAwait(false),
                Is.EqualTo(expected), $"the restart after the turn: {why}");
        }

        /// <summary>Whether the guider calibrated, for one start before a run asks for the camera to be turned from 2° and two after.</summary>
        private static async Task<string> CalibrationsAroundATurnAsync(string setup, double? seen, bool calibratesEachNight) {
            var (fake, recalibrate, stop) = RecordingGuider();
            await using var _fake = fake;
            var store = new InMemoryProfileStore();
            store.PutPhd2Settings(store.GetPhd2Settings() with { GuiderCamera = "ZWO ASI220MM Mini", GuiderSetupType = setup });
            using var svc = StoreBackedService(store);
            await ConnectToAsync(svc, fake).ConfigureAwait(false);
            var now = new DateTimeOffset(2026, 12, 18, 4, 0, 0, TimeSpan.Zero);
            svc.CalibrationNightClock = () => now;
            svc.MountPierSide = () => "West";
            var noProgress = new Progress<OpenAstroAra.Core.Model.ApplicationStatus>();

            svc.CameraAngleSeen(2, 41, false);
            Assert.That(await SettlingAsync(fake, svc.StartGuidingCalibratedTonightAsync(noProgress, CancellationToken.None).Guides()).ConfigureAwait(false), Is.True);
            stop();
            svc.CameraTurnAsked(2);
            if (seen is { } angle) {
                svc.CameraAngleSeen(angle, 41, false);
            }
            for (var start = 0; start < 2; start++) {
                Assert.That(await SettlingAsync(fake, calibratesEachNight
                    ? svc.StartGuidingCalibratedTonightAsync(noProgress, CancellationToken.None).Guides()
                    : svc.StartGuidingAsync(false, noProgress, CancellationToken.None).Guides()).ConfigureAwait(false), Is.True);
                stop();
            }
            return string.Join(",", recalibrate);
        }

        [TestCase(92.0, "True,True", "turned after that calibration")]
        [TestCase(2.6, "True,False", "nobody turned it")]
        public async Task A_calibration_while_a_run_waits_for_the_camera_does_not_answer_its_question(double seen, string expected, string why) {
            var (fake, recalibrate, stop) = RecordingGuider();
            await using var _fake = fake;
            var store = new InMemoryProfileStore();
            store.PutPhd2Settings(store.GetPhd2Settings() with { GuiderCamera = "ZWO ASI220MM Mini", GuiderSetupType = "oag" });
            using var svc = StoreBackedService(store);
            await ConnectToAsync(svc, fake).ConfigureAwait(false);
            svc.MountPierSide = () => "West";
            var waits = true;
            svc.RunWaitsForTheCamera = () => waits;
            var noProgress = new Progress<OpenAstroAra.Core.Model.ApplicationStatus>();

            svc.CameraAngleSeen(2, 41, false);
            svc.CameraTurnAsked(2);
            Assert.That(await SettlingAsync(fake, svc.StartGuidingAsync(false, noProgress, CancellationToken.None).Guides()).ConfigureAwait(false), Is.True, "Guide on the panel");
            stop();
            waits = false; // Resume
            svc.CameraAngleSeen(seen, 41, false);
            Assert.That(await SettlingAsync(fake, svc.StartGuidingAsync(false, noProgress, CancellationToken.None).Guides()).ConfigureAwait(false), Is.True);

            Assert.That(string.Join(",", recalibrate), Is.EqualTo(expected), why);
        }

        [TestCase(true)]
        [TestCase(false)]
        public async Task After_a_turn_between_two_plans_the_next_start_calibrates_also_when_the_guider_still_guides(bool guides) {
            // #2361 — nobody asked for the turn: the camera only stands at another angle in the next plate solve.
            var (fake, recalibrate, stop) = RecordingGuider();
            await using var _fake = fake;
            fake.OnRpc("stop_capture", _ => {
                stop();
                return JsonValue.Create(0);
            });
            var store = new InMemoryProfileStore();
            store.PutPhd2Settings(store.GetPhd2Settings() with { GuiderCamera = "ZWO ASI220MM Mini", GuiderSetupType = "oag" });
            using var svc = StoreBackedService(store);
            await ConnectToAsync(svc, fake).ConfigureAwait(false);
            svc.MountPierSide = () => "West";

            svc.CameraAngleSeen(2, 41, false);
            Assert.That(await SettlingAsync(fake, svc.StartGuidingCalibratedTonightAsync(NoStatus, CancellationToken.None).Guides()).ConfigureAwait(false), Is.True);
            if (!guides) {
                stop();
            }
            svc.CameraAngleSeen(40, 41, false);
            Assert.That(await SettlingAsync(fake, svc.StartGuidingAsync(false, NoStatus, CancellationToken.None).Guides()).ConfigureAwait(false), Is.True);

            Assert.That(string.Join(",", recalibrate), Is.EqualTo("True,True"), "not only noted as calibrated at the new angle");
            Assert.That(svc.CalibrationTonightStale(), Is.Null);
        }

        [TestCase("the plan's step", true, "True")]
        [TestCase("the flip", true, "True")]
        [TestCase("the plan's step", false, "True,True")]
        [TestCase("the flip", false, "True,True")]
        public async Task A_guider_that_guides_is_left_alone_only_on_a_calibration_of_tonight(string who, bool sameNight, string commands) {
            // #2361 — a run that was paused while the guider calibrated asks for a new calibration again after Resume.
            var (fake, recalibrate, stop) = RecordingGuider();
            await using var _fake = fake;
            fake.OnRpc("stop_capture", _ => {
                stop();
                return JsonValue.Create(0);
            });
            using var svc = StoreBackedService(new InMemoryProfileStore());
            await ConnectToAsync(svc, fake).ConfigureAwait(false);
            svc.MountPierSide = () => "West";
            Assert.That(await SettlingAsync(fake, svc.StartGuidingCalibratedTonightAsync(NoStatus, CancellationToken.None).Guides()).ConfigureAwait(false), Is.True);
            var before = svc.CalibrationTonight();
            svc.CalibrationNightClock = () => DateTimeOffset.UtcNow.AddDays(sameNight ? 0 : 1);

            Assert.That(await SettlingAsync(fake, who == "the flip"
                ? svc.RecalibrateAndGuideAsync(NoStatus, CancellationToken.None).Guides()
                : svc.StartGuidingAsync(true, NoStatus, CancellationToken.None).Guides()).ConfigureAwait(false), Is.True);

            Assert.That(string.Join(",", recalibrate), Is.EqualTo(commands));
            if (sameNight) {
                Assert.That(svc.CalibrationTonight(), Is.EqualTo(before), "not noted as a new one");
            }
        }

        [TestCase(false)]
        [TestCase(true)]
        public async Task A_calibration_that_Ara_only_saw_complete_is_kept_in_the_profile_once_the_guider_guides(bool forced) {
            // #2361 — a guider without a calibration makes one at a plain start. After a restart Ara has to know its angle.
            var (fake, _, _) = RecordingGuider();
            await using var _fake = fake;
            var store = new InMemoryProfileStore();
            store.PutPhd2Settings(store.GetPhd2Settings() with { GuiderCamera = "ZWO ASI220MM Mini", GuiderSetupType = "oag" });
            using var svc = StoreBackedService(store);
            await ConnectToAsync(svc, fake).ConfigureAwait(false);
            svc.MountPierSide = () => "West";
            svc.CameraAngleSeen(2, 41, false);

            await fake.BroadcastAsync(PhdEvents.CalibrationComplete()).ConfigureAwait(false);
            Assert.That(await WaitUntilAsync(() => svc.CalibrationTonight() is not null).ConfigureAwait(false), Is.True);
            Assert.That(store.GetCalibrationState().GuiderCalibration, Is.Null, "no profile write in the middle of a start");
            Assert.That(await SettlingAsync(fake, svc.StartGuidingAsync(forced, NoStatus, CancellationToken.None).Guides()).ConfigureAwait(false), Is.True);

            Assert.That(store.GetCalibrationState().GuiderCalibration?.CameraAngle?.PositionAngleDeg, Is.EqualTo(2));
        }

        [Test]
        public async Task After_a_turn_by_hand_no_earlier_calibration_of_an_off_axis_guider_is_used() {
            // Not one of another night, and not after the new calibration failed.
            await using var fake = FakeGuider.Start();
            _ = new ProfileDaemon(fake);
            fake.OnRpc("get_app_state", JsonValue.Create("Stopped"));
            fake.OnRpc("get_calibrated", JsonValue.Create(true));
            fake.OnRpc("get_calibration_data", new JsonObject { ["calibrated"] = true, ["pierSide"] = "West" });
            fake.OnRpc("get_lock_position", new JsonArray(100.0, 100.0));
            fake.OnRpc("restore_calibration", JsonValue.Create(true));
            fake.OnRawRpc("guide", id => RpcError(id, 1, "calibration failed"));
            var store = new InMemoryProfileStore();
            store.PutPhd2Settings(store.GetPhd2Settings() with { GuiderCamera = "ZWO ASI220MM Mini", GuiderSetupType = "oag" });
            using var svc = StoreBackedService(store);
            await ConnectToAsync(svc, fake).ConfigureAwait(false);
            svc.MountPierSide = () => "West";
            var noProgress = new Progress<OpenAstroAra.Core.Model.ApplicationStatus>();
            svc.CameraTurnAsked(2);
            svc.CameraAngleSeen(35, 41, false);

            Assert.That(svc.CalibrationTonight(), Is.Null);
            Assert.That(svc.CalibrationTonightStale(), Is.EqualTo("camera"));
            Assert.That(await svc.StartGuidingCalibratedTonightAsync(noProgress, CancellationToken.None).Guides().ConfigureAwait(false), Is.False);
            Assert.That(await svc.StartGuidingAsync(false, noProgress, CancellationToken.None).Guides().ConfigureAwait(false), Is.False);

            Assert.That(fake.ReceivedMethods, Does.Not.Contain("restore_calibration"), "it is wrong by the angle of the turn");
            Assert.That(svc.CalibrationTonightStale(), Is.EqualTo("camera"), "still, for the next start");
        }

        /// <summary>#2360 — a guider that calibrated tonight, on a rig where that calibration then stopped fitting.
        /// <paramref name="guide"/> answers every guide request after that: null = it guides.</summary>
        private static async Task<(FakeGuider Fake, GuiderService Svc, List<bool> Recalibrate, Mock<IDiagnosticsService> Diagnostics)> OutdatedCalibrationAsync(
                string? reason, Func<FakeGuider, GuiderService, string?> guide) {
            var fake = FakeGuider.Start();
            _ = new ProfileDaemon(fake);
            var recalibrate = new List<bool>();
            var guiding = 0;
            GuiderService? svc = null;
            var answers = false;
            fake.OnRpc("get_app_state", _ => JsonValue.Create(Volatile.Read(ref guiding) == 0 ? "Stopped" : "Guiding"));
            fake.OnRpc("get_calibrated", JsonValue.Create(true));
            fake.OnRpc("get_calibration_data", new JsonObject { ["calibrated"] = true, ["pierSide"] = "West" });
            fake.OnRpc("get_lock_position", new JsonArray(100.0, 100.0));
            fake.OnRpc("restore_calibration", JsonValue.Create(true));
            fake.OnRpc("guide", p => {
                recalibrate.Add(p["params"]?["recalibrate"]?.GetValue<bool>() ?? false);
                if (Volatile.Read(ref answers) && guide(fake, svc!) is { } refusal) {
                    throw new InvalidOperationException(refusal);
                }
                Volatile.Write(ref guiding, 1);
                return JsonValue.Create(0);
            });
            var store = new InMemoryProfileStore();
            store.PutPhd2Settings(store.GetPhd2Settings() with { GuiderCamera = "ZWO ASI220MM Mini", GuiderSetupType = "oag" });
            var diagnostics = new Mock<IDiagnosticsService>();
            svc = new GuiderService(new HeadlessProfileService(), NewRecovery(), NullLogger<GuiderService>.Instance, Mock.Of<IGuiderProcessSupervisor>(),
                profileStore: store, diagnostics: diagnostics.Object, araProfileResolver: () => (Guid.NewGuid(), "Rig A"));
            await ConnectToAsync(svc, fake).ConfigureAwait(false);
            svc.MountPierSide = () => "West";
            double rotator = 10;
            svc.RotatorMechanicalDeg = () => rotator;
            Assert.That(await SettlingAsync(fake, svc.StartGuidingCalibratedTonightAsync(NoStatus, CancellationToken.None).Guides()).ConfigureAwait(false), Is.True, "tonight's calibration");
            Volatile.Write(ref guiding, 0);
            recalibrate.Clear();
            diagnostics.Invocations.Clear();
            switch (reason) {
                case "rotator":
                    rotator = 40;
                    break;
                case "rig":
                    store.PutPhd2Settings(store.GetPhd2Settings() with { GuideFocalLength = store.GetPhd2Settings().GuideFocalLength + 100 });
                    break;
                case "camera":
                    svc.CameraTurnAsked(2);
                    svc.CameraAngleSeen(35, 41, false);
                    break;
            }
            Assert.That(svc.CalibrationTonightStale(), Is.EqualTo(reason));
            Volatile.Write(ref answers, true);
            return (fake, svc, recalibrate, diagnostics);
        }

        private static readonly IProgress<OpenAstroAra.Core.Model.ApplicationStatus> NoStatus = new Progress<OpenAstroAra.Core.Model.ApplicationStatus>();

        // (why tonight's calibration no longer fits, after a meridian flip, the reason in words)
        [TestCase("rotator", false, "the rotator turned")]
        [TestCase("rotator", true, "the rotator turned")]
        [TestCase("rig", false, "the guide camera, the guide scope or the mount was changed")]
        [TestCase("rig", true, "the guide camera, the guide scope or the mount was changed")]
        [TestCase("camera", false, "the camera was turned, or may have been")]
        [TestCase("camera", true, "the camera was turned, or may have been")]
        public async Task When_the_new_calibration_fails_one_that_no_longer_fits_is_not_put_back(string reason, bool afterAFlip, string words) {
            // #2360 — no star was found, so the guider never got to erase the calibration it holds.
            var (fake, svc, recalibrate, diagnostics) = await OutdatedCalibrationAsync(reason, (_, _) => "failed to find a suitable guide star").ConfigureAwait(false);
            await using var _fake = fake;
            using var _svc = svc;

            var why = await (afterAFlip ? svc.RecalibrateAndGuideAsync(NoStatus, CancellationToken.None)
                : svc.StartGuidingCalibratedTonightAsync(NoStatus, CancellationToken.None)).Refusal().ConfigureAwait(false);

            Assert.That(fake.ReceivedMethods, Does.Not.Contain("restore_calibration"));
            Assert.That(string.Join(",", recalibrate), Is.EqualTo(afterAFlip ? "True,True" : "True"),
                "a flip has nobody who asks a second time; the plan's Start Guiding does that itself");
            Assert.That(fake.ReceivedMethods, Has.Member("clear_calibration"), "the guider does not keep it for a later start");
            Assert.That(svc.CalibrationTonightStale(), Is.EqualTo(reason), "the next start calibrates too");
            Assert.That(svc.WhyCalibrationNoLongerFits, Is.EqualTo(words));
            Assert.That((why as GuidingNotStartedException)?.Reason, Is.EqualTo("failed to find a suitable guide star"));
            diagnostics.Verify(d => d.ClearOpenEventsByTypeAsync(CalibrationFailed, It.IsAny<DateTimeOffset>(), It.IsAny<CancellationToken>()), Times.AtLeastOnce,
                "\"it is guiding on its earlier calibration\" is not true any more");
            diagnostics.Verify(d => d.CreateEventAsync(It.IsAny<DiagnosticEventDto>(), It.IsAny<string?>(), It.IsAny<bool>(), It.IsAny<CancellationToken>()), Times.Never);
        }

        [Test]
        public async Task After_a_flip_a_calibration_that_still_fits_is_put_back_when_the_new_one_fails() {
            var refused = 0;
            var (fake, svc, recalibrate, _) = await OutdatedCalibrationAsync(null,
                (_, _) => Interlocked.Increment(ref refused) == 1 ? "failed to find a suitable guide star" : null).ConfigureAwait(false);
            await using var _fake = fake;
            using var _svc = svc;

            Assert.That(await SettlingAsync(fake, svc.RecalibrateAndGuideAsync(NoStatus, CancellationToken.None).Guides()).ConfigureAwait(false), Is.True);

            Assert.That(string.Join(",", recalibrate), Is.EqualTo("True,False"));
            Assert.That(fake.ReceivedMethods, Has.Member("restore_calibration").And.No.Member("clear_calibration"));
            Assert.That(svc.WhyCalibrationNoLongerFits, Is.Null);
        }

        [Test]
        public async Task After_a_flip_a_new_calibration_is_asked_for_a_second_time_when_the_earlier_one_no_longer_fits() {
            var refused = 0;
            var (fake, svc, recalibrate, _) = await OutdatedCalibrationAsync("rotator",
                (_, _) => Interlocked.Increment(ref refused) == 1 ? "all equipment must be connected first" : null).ConfigureAwait(false);
            await using var _fake = fake;
            using var _svc = svc;

            Assert.That(await SettlingAsync(fake, svc.RecalibrateAndGuideAsync(NoStatus, CancellationToken.None).Guides()).ConfigureAwait(false), Is.True);

            Assert.That(string.Join(",", recalibrate), Is.EqualTo("True,True"));
            Assert.That(svc.CalibrationTonightStale(), Is.Null, "tonight's calibration is the new one");
        }

        [Test]
        public async Task A_new_calibration_that_worked_is_kept_when_only_the_start_after_it_failed() {
            var asked = 0;
            var (fake, svc, recalibrate, _) = await OutdatedCalibrationAsync("rotator", (guider, service) => {
                if (Interlocked.Increment(ref asked) > 1) {
                    return null;
                }
                _ = guider.BroadcastAsync(PhdEvents.CalibrationComplete());
                SpinWait.SpinUntil(() => service.CalibrationTonightStale() is null, TimeSpan.FromSeconds(10));
                return "the guide star was lost";
            }).ConfigureAwait(false);
            await using var _fake = fake;
            using var _svc = svc;

            Assert.That(await SettlingAsync(fake, svc.RecalibrateAndGuideAsync(NoStatus, CancellationToken.None).Guides()).ConfigureAwait(false), Is.True);

            Assert.That(string.Join(",", recalibrate), Is.EqualTo("True,False"), "minutes of calibrating are not thrown away");
            Assert.That(fake.ReceivedMethods, Has.No.Member("clear_calibration").And.No.Member("restore_calibration"));
        }

        [Test]
        public async Task Guiding_that_somebody_else_started_keeps_its_calibration_when_the_start_fails() {
            var (fake, svc, _, _) = await OutdatedCalibrationAsync("rotator", (guider, service) => {
                _ = guider.BroadcastAsync(PhdEvents.AppState("Guiding"));
                SpinWait.SpinUntil(() => service.GetStatus().Guiding == true, TimeSpan.FromSeconds(10));
                return "refused";
            }).ConfigureAwait(false);
            await using var _fake = fake;
            using var _svc = svc;

            Assert.That(await svc.StartGuidingCalibratedTonightAsync(NoStatus, CancellationToken.None).Guides().ConfigureAwait(false), Is.False);

            Assert.That(fake.ReceivedMethods, Has.No.Member("clear_calibration"), "a guider that guides without one drives the mount by nothing");
        }

        [Test]
        public async Task A_failed_calibration_on_the_other_pier_side_does_not_fall_back_to_the_old_one() {
            // #1589 field report — the earlier calibration is the one that ran away; guiding on it is worse than
            // pausing the run, so the start fails and the run's Start Guiding pauses with the guider's reason.
            await using var fake = FakeGuider.Start();
            _ = new ProfileDaemon(fake);
            fake.OnRpc("get_app_state", JsonValue.Create("Stopped"));
            fake.OnRpc("get_calibrated", JsonValue.Create(true));
            fake.OnRpc("get_calibration_data", new JsonObject { ["calibrated"] = true, ["pierSide"] = "West" });
            fake.OnRpc("get_lock_position", new JsonArray(100.0, 100.0));
            fake.OnRpc("restore_calibration", JsonValue.Create(true));
            fake.OnRawRpc("guide", id => RpcError(id, 1, "calibration failed"));
            using var svc = CalibratedTonightService(Mock.Of<IDiagnosticsService>());
            await ConnectToAsync(svc, fake).ConfigureAwait(false);
            svc.MountPierSide = () => "East";
            var now = new DateTimeOffset(2026, 12, 12, 22, 0, 0, TimeSpan.Zero);
            svc.CalibrationNightClock = () => now;
            var noProgress = new Progress<OpenAstroAra.Core.Model.ApplicationStatus>();

            var why = await svc.StartGuidingAsync(false, noProgress, CancellationToken.None).Refusal().ConfigureAwait(false);

            Assert.That(fake.ReceivedMethods, Does.Not.Contain("restore_calibration"), "the other side's calibration is not put back");
            Assert.That((why as GuidingNotStartedException)?.Reason, Is.EqualTo("calibration failed"));
        }

        // #1134 — a driver that works its pier side out from the hour angle, on a mount held past the meridian: the guider asks
        // the driver, so it would turn a West calibration over, and keeps the one made there as East.
        [TestCase(null)]
        [TestCase(true)]
        public async Task No_calibration_is_reused_while_the_driver_names_the_wrong_pier_side_nor_the_one_made_then(bool? flipReversesDec) {
            var (fake, recalibrate, stop) = RecordingGuider();
            await using var _fake = fake;
            var store = new InMemoryProfileStore();
            store.PutGuiderAdvancedSettings(store.GetGuiderAdvancedSettings() with { CalFlipRequiresDecFlip = flipReversesDec });
            using var svc = StoreBackedService(store);
            await ConnectToAsync(svc, fake).ConfigureAwait(false);
            var (mountSide, driverSide) = ("West", "East");
            svc.MountPierSide = () => mountSide;
            svc.DriverPierSide = () => driverSide;
            var now = new DateTimeOffset(2026, 12, 18, 4, 0, 0, TimeSpan.Zero);
            svc.CalibrationNightClock = () => now;
            async Task StartAsync() {
                stop();
                Assert.That(await SettlingAsync(fake, svc.StartGuidingAsync(false, new Progress<OpenAstroAra.Core.Model.ApplicationStatus>(), CancellationToken.None).Guides()).ConfigureAwait(false), Is.True);
            }
            async Task CalibratedAsync() {
                now = now.AddMinutes(1);
                fake.OnRpc("get_calibration_data", new JsonObject { ["calibrated"] = true, ["pierSide"] = driverSide });
                await fake.BroadcastAsync(PhdEvents.CalibrationComplete()).ConfigureAwait(false);
                Assert.That(await WaitUntilAsync(() => svc.CalibrationTonight()?.AtUtc == now).ConfigureAwait(false), Is.True, "Ara saw the calibration complete");
            }

            await StartAsync().ConfigureAwait(false);
            await CalibratedAsync().ConfigureAwait(false);
            mountSide = "East"; // the late flip
            await StartAsync().ConfigureAwait(false);
            await CalibratedAsync().ConfigureAwait(false);
            await StartAsync().ConfigureAwait(false);

            Assert.That(string.Join(",", recalibrate), Is.EqualTo("True,True,False"), "held, after the flip, and from then on the new one");
        }

        [TestCase(false, "True")]
        [TestCase(true, "True,True")]
        public async Task A_guider_that_guides_on_a_calibration_made_beside_the_wrong_side_is_left_alone_until_the_flip(bool flipped, string commands) {
            // #2361 — a run that was paused while the guider calibrated asks again after Resume.
            var (fake, recalibrate, stop) = RecordingGuider();
            await using var _fake = fake;
            fake.OnRpc("stop_capture", _ => {
                stop();
                return JsonValue.Create(0);
            });
            using var svc = StoreBackedService(new InMemoryProfileStore());
            await ConnectToAsync(svc, fake).ConfigureAwait(false);
            var mountSide = "West";
            svc.MountPierSide = () => mountSide;
            svc.DriverPierSide = () => "East";
            var now = new DateTimeOffset(2026, 12, 18, 4, 0, 0, TimeSpan.Zero);
            svc.CalibrationNightClock = () => now;
            Assert.That(await SettlingAsync(fake, svc.StartGuidingAsync(false, NoStatus, CancellationToken.None).Guides()).ConfigureAwait(false), Is.True);
            now = now.AddMinutes(1);
            await fake.BroadcastAsync(PhdEvents.CalibrationComplete()).ConfigureAwait(false);
            Assert.That(await WaitUntilAsync(() => svc.CalibrationTonight()?.AtUtc == now).ConfigureAwait(false), Is.True, "Ara saw the calibration complete");
            now = now.AddMinutes(1);
            if (flipped) {
                mountSide = "East";
            }

            Assert.That(await SettlingAsync(fake, svc.StartGuidingAsync(false, NoStatus, CancellationToken.None).Guides()).ConfigureAwait(false), Is.True);

            Assert.That(string.Join(",", recalibrate), Is.EqualTo(commands));
            Assert.That(svc.CalibrationTonight()?.AtUtc, Is.EqualTo(flipped ? now : now.AddMinutes(-1)), "noted as a new one only when it is one");
        }

        [Test]
        public async Task A_failed_calibration_does_not_fall_back_while_the_driver_names_the_wrong_pier_side() {
            await using var fake = FakeGuider.Start();
            _ = new ProfileDaemon(fake);
            fake.OnRpc("get_app_state", JsonValue.Create("Stopped"));
            fake.OnRpc("get_calibrated", JsonValue.Create(true));
            fake.OnRpc("get_lock_position", new JsonArray(100.0, 100.0));
            fake.OnRpc("restore_calibration", JsonValue.Create(true));
            fake.OnRawRpc("guide", id => RpcError(id, 1, "calibration failed"));
            using var svc = CalibratedTonightService(Mock.Of<IDiagnosticsService>());
            await ConnectToAsync(svc, fake).ConfigureAwait(false);
            svc.MountPierSide = () => "West";
            svc.DriverPierSide = () => "East";

            Assert.That(await svc.RecalibrateAndGuideAsync(new Progress<OpenAstroAra.Core.Model.ApplicationStatus>(), CancellationToken.None).Guides().ConfigureAwait(false), Is.False);

            Assert.That(fake.ReceivedMethods, Does.Not.Contain("restore_calibration"), "the guider would guide the wrong way on it");
        }

        [Test]
        public async Task Any_calibration_that_completes_clears_the_calibration_warning() {
            // #1716: Simple Mode's Recalibrate now calibrates through the guider's own start.
            await using var fake = FakeGuider.Start();
            _ = new ProfileDaemon(fake);
            var diagnostics = new Mock<IDiagnosticsService>();
            using var svc = CalibratedTonightService(diagnostics.Object);
            await ConnectToAsync(svc, fake).ConfigureAwait(false);

            await fake.BroadcastAsync(PhdEvents.CalibrationComplete()).ConfigureAwait(false);

            var cleared = await WaitUntilAsync(() => diagnostics.Invocations.Any(i =>
                i.Method.Name == nameof(IDiagnosticsService.ClearOpenEventsByTypeAsync) && (string?)i.Arguments[0] == CalibrationFailed)).ConfigureAwait(false);
            Assert.That(cleared, Is.True);
        }

        [Test]
        public async Task A_failed_recalibration_goes_on_with_the_restored_calibration_and_warns() {
            await using var fake = FakeGuider.Start();
            _ = new ProfileDaemon(fake);
            var guides = 0;
            var guiding = 0;
            fake.OnRpc("get_app_state", _ => JsonValue.Create(Volatile.Read(ref guiding) == 0 ? "Stopped" : "Guiding"));
            fake.OnRpc("get_calibrated", JsonValue.Create(true));
            fake.OnRpc("get_lock_position", new JsonArray(100.0, 100.0));
            fake.OnRpc("restore_calibration", JsonValue.Create(true));
            fake.OnRawRpc("guide", id => {
                if (Interlocked.Increment(ref guides) == 1) { return RpcError(id, 1, "calibration failed"); }
                Volatile.Write(ref guiding, 1);
                return RpcOk(id);
            });
            var diagnostics = new Mock<IDiagnosticsService>();
            using var svc = CalibratedTonightService(diagnostics.Object);
            await ConnectToAsync(svc, fake).ConfigureAwait(false);

            var ok = await SettlingAsync(fake, svc.RecalibrateAndGuideAsync(new Progress<OpenAstroAra.Core.Model.ApplicationStatus>(), CancellationToken.None).Guides()).ConfigureAwait(false);

            Assert.That(ok, Is.True);
            Assert.That(guides, Is.EqualTo(2));
            Assert.That(fake.ReceivedMethods, Has.Member("restore_calibration"));
            diagnostics.Verify(d => d.CreateEventAsync(
                It.Is<DiagnosticEventDto>(e => e.EventType == CalibrationFailed && e.Severity == DiagnosticHealth.Yellow),
                It.IsAny<string?>(), It.IsAny<bool>(), It.IsAny<CancellationToken>()), Times.Once);
        }

        [TestCase(true, TestName = "With_nothing_saved_a_failed_recalibration_reports_failure")]
        [TestCase(false, TestName = "A_guider_without_the_restore_call_reports_failure")]
        public async Task No_earlier_calibration_means_the_start_fails_and_nothing_is_warned(bool guiderKnowsRestore) {
            await using var fake = FakeGuider.Start();
            _ = new ProfileDaemon(fake);
            var guides = 0;
            fake.OnRpc("get_app_state", _ => JsonValue.Create("Stopped"));
            fake.OnRawRpc("guide", id => { Interlocked.Increment(ref guides); return RpcError(id, 1, "calibration failed"); });
            if (guiderKnowsRestore) {
                fake.OnRpc("restore_calibration", JsonValue.Create(false));
            } else {
                fake.OnRawRpc("restore_calibration", id => RpcError(id, -32601, "method not found"));
            }
            var diagnostics = new Mock<IDiagnosticsService>();
            using var svc = CalibratedTonightService(diagnostics.Object);
            await ConnectToAsync(svc, fake).ConfigureAwait(false);

            var ok = await svc.RecalibrateAndGuideAsync(new Progress<OpenAstroAra.Core.Model.ApplicationStatus>(), CancellationToken.None).Guides().ConfigureAwait(false);

            Assert.That(ok, Is.False);
            Assert.That(guides, Is.EqualTo(1));
            diagnostics.Verify(d => d.CreateEventAsync(It.IsAny<DiagnosticEventDto>(), It.IsAny<string?>(), It.IsAny<bool>(), It.IsAny<CancellationToken>()), Times.Never);
        }

        [TestCase("camera has no gain control", true)]
        [TestCase("Camera has no gain control.", true)]
        [TestCase("camera not connected", false)]
        [TestCase(null, false)]
        public void A_camera_with_no_gain_control_is_routine_and_any_other_refusal_is_not(string? message, bool routine) {
            Assert.That(OpenAstroAra.Equipment.Equipment.MyGuider.PHD2.PHD2Guider.CameraHasNoGainControl(message), Is.EqualTo(routine));
        }

        [Test]
        public async Task A_rest_start_retries_after_its_own_stop_capture_answers_with_a_settle_error() {
            // #1664 review — the retry stops the guider; PHD2 answers stop_capture with a SettleDone
            // "Stopped capturing". That is our own stop, not the guider giving up: the retry must go on.
            await using var fake = FakeGuider.Start();
            _ = new ProfileDaemon(fake);
            var guides = 0;
            var stopped = 0;
            // Like a real guider: LostLock after the first guide, Stopped once stop_capture has been received.
            fake.OnRpc("get_app_state", _ => JsonValue.Create(Volatile.Read(ref guides) == 0 || Volatile.Read(ref stopped) == 1 ? "Stopped" : "LostLock"));
            fake.OnRpc("get_calibrated", JsonValue.Create(true));
            fake.OnRpc("get_lock_position", new JsonArray(100.0, 100.0));
            fake.OnRpc("guide", _ => { Interlocked.Increment(ref guides); return JsonValue.Create(0); });
            fake.OnRpc("stop_capture", req => {
                Volatile.Write(ref stopped, 1);
                _ = fake.BroadcastAsync(PhdEvents.SettleDone(status: 1, error: "Stopped capturing"));
                return JsonValue.Create(0);
            });
            var profile = new HeadlessProfileService();
            profile.ActiveProfile.GuiderSettings.AutoRetryStartGuiding = true;
            profile.ActiveProfile.GuiderSettings.AutoRetryStartGuidingTimeoutSeconds = 1;
            using var svc = new GuiderService(profile, NewRecovery(),
                NullLogger<GuiderService>.Instance, Mock.Of<IGuiderProcessSupervisor>(), ws: new RecordingBroadcaster(),
                araProfileResolver: () => (Guid.NewGuid(), "Rig A"));
            await svc.ConnectAsync(new GuiderConnectRequestDto("127.0.0.1", fake.Port), idempotencyKey: null, CancellationToken.None)
                .ConfigureAwait(false);
            Assert.That(await PollAsync(svc, d => d.State == EquipmentConnectionState.Connected).ConfigureAwait(false), Is.Not.Null);

            await svc.StartGuidingAsync(idempotencyKey: null, CancellationToken.None).ConfigureAwait(false);

            Assert.That(await WaitUntilAsync(() => Volatile.Read(ref guides) >= 2, TimeSpan.FromSeconds(20)).ConfigureAwait(false), Is.True,
                "a second guide RPC went out: the retry survived its own stop_capture");
        }

        [TestCase("cannot guide while calibrating", "cannot guide while calibrating")]
        [TestCase("", "refused")]
        public async Task A_rest_start_the_guider_refuses_carries_its_reason_or_refused(string message, string expected) {
            await using var fake = FakeGuider.Start();
            _ = new ProfileDaemon(fake);
            fake.OnRawRpc("guide", id =>
                "{\"jsonrpc\":\"2.0\",\"error\":{\"code\":1,\"message\":" + JsonValue.Create(message).ToJsonString() + "},\"id\":" + id + "}");
            var ws = new RecordingBroadcaster();
            using var svc = await ConnectedAgainstAsync(fake, "Rig A", ws).ConfigureAwait(false);

            await svc.StartGuidingAsync(idempotencyKey: null, CancellationToken.None).ConfigureAwait(false);

            Assert.That(await WaitUntilAsync(() => ws.Of("guider.operation_complete").Count == 1).ConfigureAwait(false), Is.True);
            var op = ws.Of("guider.operation_complete")[0];
            Assert.That(op.GetProperty("ok").GetBoolean(), Is.False);
            Assert.That(op.GetProperty("error").GetString(), Is.EqualTo(expected));
        }

        [Test]
        public async Task A_sequencer_dither_aborted_mid_settle_is_reported_cancelled_not_ok() {
            // #1351 r1 note: WaitForSettling swallows the cancellation with no settle verdict — the terminal event must not call that a settled dither.
            await using var fake = FakeGuider.Start();
            _ = new ProfileDaemon(fake);
            fake.OnRpc("get_app_state", JsonValue.Create("Guiding"));
            var dithers = 0;
            fake.OnRpc("dither", _ => { Interlocked.Increment(ref dithers); return JsonValue.Create(0); });
            var ws = new RecordingBroadcaster();
            using var svc = await ConnectedAgainstAsync(fake, "Rig A", ws).ConfigureAwait(false);
            await fake.BroadcastAsync(PhdEvents.AppState("Guiding")).ConfigureAwait(false);

            using var abort = new CancellationTokenSource();
            var ditherTask = svc.DitherAsync(abort.Token);
            Assert.That(await WaitUntilAsync(() => dithers == 1).ConfigureAwait(false), Is.True);
            await abort.CancelAsync().ConfigureAwait(false); // the sequence is aborted while the guider is still settling
            await Assert.ThatAsync(() => ditherTask, Throws.InstanceOf<OperationCanceledException>());
            Assert.That(await WaitUntilAsync(() => ws.Of("guider.dither_complete").Count == 1).ConfigureAwait(false), Is.True);
            var e = ws.Of("guider.dither_complete")[0];
            Assert.That(e.GetProperty("ok").GetBoolean(), Is.False);
            Assert.That(e.GetProperty("error").GetString(), Is.EqualTo("cancelled"));
        }

        [Test]
        public async Task A_sequencer_dither_publishes_dither_complete_without_an_operation_id() {
            await using var fake = FakeGuider.Start();
            _ = new ProfileDaemon(fake);
            fake.OnRpc("get_app_state", JsonValue.Create("Guiding"));
            var dithers = 0;
            fake.OnRpc("dither", _ => { Interlocked.Increment(ref dithers); return JsonValue.Create(0); });
            var ws = new RecordingBroadcaster();
            using var svc = await ConnectedAgainstAsync(fake, "Rig A", ws).ConfigureAwait(false);
            await fake.BroadcastAsync(PhdEvents.AppState("Guiding")).ConfigureAwait(false);

            var ditherTask = svc.DitherAsync(CancellationToken.None);
            Assert.That(await WaitUntilAsync(() => dithers == 1).ConfigureAwait(false), Is.True);
            await fake.BroadcastAsync(PhdEvents.SettleDone(status: 0)).ConfigureAwait(false);
            Assert.That((await ditherTask.ConfigureAwait(false)).SettleError, Is.Null);
            Assert.That(await WaitUntilAsync(() => ws.Of("guider.dither_complete").Count == 1).ConfigureAwait(false), Is.True);
            var e = ws.Of("guider.dither_complete")[0];
            Assert.That(e.GetProperty("ok").GetBoolean(), Is.True);
            Assert.That(e.TryGetProperty("operation_id", out _), Is.False, "nothing was accepted over REST");
            Assert.That(ws.Of("guider.operation_complete"), Is.Empty, "operation_complete is the REST 202's terminal event only");
        }

        private static async Task<GuiderService> ConnectedWithProfileAsync(FakeGuider fake, HeadlessProfileService profile, RecordingBroadcaster ws) {
            var svc = new GuiderService(profile, NewRecovery(),
                NullLogger<GuiderService>.Instance, Mock.Of<IGuiderProcessSupervisor>(), ws: ws,
                araProfileResolver: () => (Guid.NewGuid(), "Rig A"));
            await svc.ConnectAsync(new GuiderConnectRequestDto("127.0.0.1", fake.Port), idempotencyKey: null, CancellationToken.None)
                .ConfigureAwait(false);
            Assert.That(await PollAsync(svc, d => d.State == EquipmentConnectionState.Connected).ConfigureAwait(false),
                Is.Not.Null, "the guider never reached Connected against the fake");
            return svc;
        }

        [Test]
        public async Task A_dither_sends_the_main_pixel_amount_and_arcsec_settle_as_guide_pixels() {
            await using var fake = FakeGuider.Start();
            _ = new ProfileDaemon(fake);
            fake.OnRpc("get_pixel_scale", JsonValue.Create(4.0)); // guide camera 4″/px
            fake.OnRpc("get_app_state", JsonValue.Create("Guiding"));
            JsonObject? dither = null;
            fake.OnRpc("dither", req => { dither = req; return JsonValue.Create(0); });
            var profile = new HeadlessProfileService();
            profile.ActiveProfile.CameraSettings.PixelSize = 3.76;
            profile.ActiveProfile.TelescopeSettings.FocalLength = 775.5; // main camera 1.0″/px
            profile.ActiveProfile.GuiderSettings.DitherMainPx = 8;
            profile.ActiveProfile.GuiderSettings.SettleArcsec = 2.0;
            var ws = new RecordingBroadcaster();
            using var svc = await ConnectedWithProfileAsync(fake, profile, ws).ConfigureAwait(false);
            await fake.BroadcastAsync(PhdEvents.AppState("Guiding")).ConfigureAwait(false);

            var task = svc.DitherAsync(CancellationToken.None);
            Assert.That(await WaitUntilAsync(() => dither is not null).ConfigureAwait(false), Is.True);
            await fake.BroadcastAsync(PhdEvents.SettleDone(status: 0)).ConfigureAwait(false);
            Assert.That((await task.ConfigureAwait(false)).SettleError, Is.Null);

            var p = dither!["params"]!;
            Assert.That(p["amount"]!.GetValue<double>(), Is.EqualTo(2.0).Within(0.01), "8 main px × 1.0″ ÷ 4.0″ = 2 guide px");
            Assert.That(p["settle"]!["pixels"]!.GetValue<double>(), Is.EqualTo(0.5).Within(1e-6), "2″ ÷ 4″/px");
        }

        private static async Task<(GuiderService Svc, RecordingBroadcaster Ws)> TimedOutDitherAsync(FakeGuider fake, HeadlessProfileService profile) {
            _ = new ProfileDaemon(fake);
            fake.OnRpc("get_app_state", JsonValue.Create("Guiding"));
            var dithers = 0;
            fake.OnRpc("dither", _ => { Interlocked.Increment(ref dithers); return JsonValue.Create(0); });
            profile.ActiveProfile.GuiderSettings.SettleTimeout = 2;
            profile.ActiveProfile.GuiderSettings.SettleTime = 0;
            profile.ActiveProfile.GuiderSettings.SettleArcsec = 1.5; // the fake reports no scale: 1.5 guide px
            var ws = new RecordingBroadcaster();
            var svc = await ConnectedWithProfileAsync(fake, profile, ws).ConfigureAwait(false);
            await fake.BroadcastAsync(PhdEvents.AppState("Guiding")).ConfigureAwait(false);
            Assert.That(await WaitUntilAsync(() => svc.RequireConnectedGuider().AppState?.State == "Guiding").ConfigureAwait(false), Is.True);
            return (svc, ws);
        }

        [Test]
        public async Task A_settle_timeout_waits_once_more_and_a_late_settle_is_a_settled_dither() {
            await using var fake = FakeGuider.Start();
            var (svc, ws) = await TimedOutDitherAsync(fake, new HeadlessProfileService()).ConfigureAwait(false);
            using var _svc = svc;
            var task = svc.DitherAsync(CancellationToken.None);
            await Task.Delay(300).ConfigureAwait(false);
            await fake.BroadcastAsync(PhdEvents.SettleDone(status: 1, error: "timed-out waiting for guider to settle")).ConfigureAwait(false);
            await Task.Delay(300).ConfigureAwait(false);
            Assert.That(task.IsCompleted, Is.False, "the second wait is running");
            await fake.BroadcastAsync(PhdEvents.GuideStep(0.3, 0.2)).ConfigureAwait(false); // inside 1.5 px

            Assert.That(await task.ConfigureAwait(false), Is.EqualTo(new DitherResult()), "settled in the second wait");
        }

        [Test]
        public async Task A_dither_still_unsettled_after_the_second_wait_marks_the_frame_started_unsettled() {
            await using var fake = FakeGuider.Start();
            var (svc, ws) = await TimedOutDitherAsync(fake, new HeadlessProfileService()).ConfigureAwait(false);
            using var _svc = svc;
            var task = svc.DitherAsync(CancellationToken.None);
            await Task.Delay(300).ConfigureAwait(false);
            await fake.BroadcastAsync(PhdEvents.SettleDone(status: 1, error: "timed-out waiting for guider to settle")).ConfigureAwait(false);
            await fake.BroadcastAsync(PhdEvents.GuideStep(4.0, 3.0)).ConfigureAwait(false); // 5 px off: not settled
            var started = DateTime.UtcNow;

            var dither = await task.ConfigureAwait(false);
            Assert.That(DateTime.UtcNow - started, Is.GreaterThan(TimeSpan.FromSeconds(1)), "it waited one more settle timeout");
            Assert.That(dither, Is.EqualTo(new DitherResult("timed-out waiting for guider to settle", StartsUnsettled: true)));
            Assert.That(svc.TakeStartedUnsettled(), Is.True, "the next light is marked");
            Assert.That(svc.TakeStartedUnsettled(), Is.False, "only that one");
        }

        private const string RefusedSlot = "guide camera 'Alpaca Camera'";

        private static void SelectBareAlpaca(OpenAstroAra.Profile.Interfaces.IGuiderSettings settings) {
            settings.GuiderCamera = "Alpaca Camera";
            settings.GuiderMount = "Alpaca Mount";
            settings.GuiderAlpacaHost = "";
            settings.GuiderAlpacaPort = 0;
        }

        private static void SelectNothing(OpenAstroAra.Profile.Interfaces.IGuiderSettings settings) {
            settings.GuiderCamera = "";
            settings.GuiderMount = "";
        }

        /// <summary>#1665 — connected as "Rig A"; the active profile is then "Rig B", whose push is refused.</summary>
        private static async Task<(GuiderService Svc, OpenAstroAra.Profile.Interfaces.IGuiderSettings Settings)> OutOfStepAgainstAsync(
                FakeGuider fake, RecordingBroadcaster? ws = null) {
            var active = "Rig A";
            var id = Guid.NewGuid();
            var profiles = new HeadlessProfileService();
            var svc = new GuiderService(profiles, NewRecovery(),
                NullLogger<GuiderService>.Instance, Mock.Of<IGuiderProcessSupervisor>(), ws: ws,
                araProfileResolver: () => (id, active));
            await svc.ConnectAsync(new GuiderConnectRequestDto("127.0.0.1", fake.Port), idempotencyKey: null, CancellationToken.None)
                .ConfigureAwait(false);
            Assert.That(await PollAsync(svc, d => d.State == EquipmentConnectionState.Connected).ConfigureAwait(false),
                Is.Not.Null, "the guider never reached Connected against the fake");
            active = "Rig B";
            var settings = profiles.ActiveProfile.GuiderSettings;
            SelectBareAlpaca(settings);
            await Assert.ThatAsync(() => svc.PushGuiderProfileAsync(null, CancellationToken.None),
                Throws.TypeOf<GuiderSelectionInvalidException>()).ConfigureAwait(false);
            return (svc, settings);
        }

        private static async Task ReconnectAsync(GuiderService svc, FakeGuider fake) {
            await svc.DisconnectAsync(null, CancellationToken.None).ConfigureAwait(false);
            await svc.ConnectAsync(new GuiderConnectRequestDto("127.0.0.1", fake.Port), idempotencyKey: null, CancellationToken.None)
                .ConfigureAwait(false);
            Assert.That(await PollAsync(svc, d => d.State == EquipmentConnectionState.Connected).ConfigureAwait(false), Is.Not.Null);
        }

        private static async Task AssertStartReachesTheGuiderAsync(GuiderService svc, FakeGuider fake) {
            await svc.StartGuidingAsync(idempotencyKey: null, CancellationToken.None).ConfigureAwait(false);
            Assert.That(await WaitUntilAsync(() => fake.ReceivedMethods.Contains("guide")).ConfigureAwait(false), Is.True);
            await fake.BroadcastAsync(PhdEvents.SettleDone(status: 1, error: "Stopped capturing")).ConfigureAwait(false);
        }

        [Test]
        public async Task A_refused_push_still_selects_the_active_profiles_twin_and_sends_no_equipment_selection() {
            await using var fake = FakeGuider.Start();
            var daemon = new ProfileDaemon(fake);

            var (svc, _) = await OutOfStepAgainstAsync(fake).ConfigureAwait(false);
            using (svc) {
                Assert.That(daemon.Profiles.Single(p => p.Id == daemon.SelectedId).Name, Is.EqualTo("Rig B"),
                    "calibration and darks must not land in the previous profile's twin");
                Assert.That(fake.ReceivedMethods, Has.No.Member("set_selected_camera"));
            }
        }

        [Test]
        public async Task After_a_refused_push_a_rest_start_fails_with_the_reason_and_sends_no_guide_rpc() {
            await using var fake = FakeGuider.Start();
            _ = new ProfileDaemon(fake);
            var ws = new RecordingBroadcaster();

            var (svc, _) = await OutOfStepAgainstAsync(fake, ws).ConfigureAwait(false);
            using (svc) {
                await svc.StartGuidingAsync(idempotencyKey: null, CancellationToken.None).ConfigureAwait(false);

                Assert.That(await WaitUntilAsync(() => ws.Of("guider.operation_complete").Count == 1, TimeSpan.FromSeconds(3)).ConfigureAwait(false), Is.True);
                var op = ws.Of("guider.operation_complete")[0];
                Assert.That(op.GetProperty("ok").GetBoolean(), Is.False);
                Assert.That(op.GetProperty("error").GetString(), Does.Contain(RefusedSlot));
                Assert.That(fake.ReceivedMethods, Has.No.Member("guide"));
            }
        }

        [Test]
        public async Task After_a_refused_push_a_runs_start_guiding_throws_the_reason_and_sends_no_guide_rpc() {
            await using var fake = FakeGuider.Start();
            _ = new ProfileDaemon(fake);

            var (svc, _) = await OutOfStepAgainstAsync(fake).ConfigureAwait(false);
            using (svc) {
                using var bound = new CancellationTokenSource(TimeSpan.FromSeconds(3));
                await Assert.ThatAsync(() => svc.StartGuidingAsync(false, null!, bound.Token),
                    Throws.InstanceOf<EquipmentRefusedException>().With.Message.Contain(RefusedSlot)).ConfigureAwait(false);
                Assert.That(fake.ReceivedMethods, Has.No.Member("guide"));
            }
        }

        [Test]
        public async Task After_a_refused_push_the_dark_library_build_is_409_with_the_reason_and_sends_no_build_rpc() {
            await using var fake = FakeGuider.Start();
            _ = new ProfileDaemon(fake);

            var (svc, _) = await OutOfStepAgainstAsync(fake).ConfigureAwait(false);
            using (svc) {
                using var darks = DarksOnGuider.Service(svc);
                var result = await OpenAstroAra.Server.Endpoints.EquipmentEndpoints.BuildDarkLibraryAsync(new BuildDarkLibraryRequestDto(), null, darks, CancellationToken.None).ConfigureAwait(false);

                var problem = result as Microsoft.AspNetCore.Http.HttpResults.ProblemHttpResult;
                Assert.That(problem?.StatusCode, Is.EqualTo(409));
                Assert.That(problem!.ProblemDetails.Detail, Does.Contain(RefusedSlot));
                Assert.That(fake.ReceivedMethods, Has.No.Member("build_dark_library"));
            }
        }

        [Test]
        public async Task After_a_refused_push_the_defect_map_build_is_409_with_the_reason() {
            await using var fake = FakeGuider.Start();
            _ = new ProfileDaemon(fake);

            var (svc, _) = await OutOfStepAgainstAsync(fake).ConfigureAwait(false);
            using (svc) {
                var result = await OpenAstroAra.Server.Endpoints.EquipmentEndpoints.BuildDefectMapDarksAsync(new BuildDefectMapDarksRequestDto(), null, svc, CancellationToken.None).ConfigureAwait(false);

                var problem = result as Microsoft.AspNetCore.Http.HttpResults.ProblemHttpResult;
                Assert.That(problem?.StatusCode, Is.EqualTo(409));
                Assert.That(problem!.ProblemDetails.Detail, Does.Contain(RefusedSlot));
            }
        }

        [Test]
        public async Task After_a_refused_push_the_guide_camera_focus_loop_refuses_with_the_reason() {
            await using var fake = FakeGuider.Start();
            _ = new ProfileDaemon(fake);

            var (svc, _) = await OutOfStepAgainstAsync(fake).ConfigureAwait(false);
            using (svc) {
                using var focus = new GuideFocusService(svc, Mock.Of<IPolarAlignFrameFetcher>(), decoder: Mock.Of<IGuideFrameDecoder>());

                await Assert.ThatAsync(() => focus.StartAsync(new GuideFocusStartRequestDto(), CancellationToken.None),
                    Throws.InstanceOf<InvalidOperationException>().With.Message.Contain(RefusedSlot)).ConfigureAwait(false);
            }
        }

        [Test]
        public async Task A_guide_camera_focus_start_takes_the_camera_from_a_polar_alignment_that_holds_it() {
            // ADR 0016: the newer setup activity takes the camera (guide focus used to refuse while polar
            // alignment held it); the alignment is stopped through its hand-over callback, then the focus loop leases.
            await using var fake = FakeGuider.Start();
            _ = new ProfileDaemon(fake);
            fake.OnRpc("get_app_state", JsonValue.Create("Stopped"));
            fake.OnRpc("set_pa_session", _ => new JsonObject { ["active"] = true, ["expires_in_s"] = 600 });
            using var svc = await ConnectedAgainstAsync(fake, "Rig A").ConfigureAwait(false);
            var alignmentStopped = 0;
            await svc.Custody.TakeAsync(CameraUse.PolarAlign, svc, by => { alignmentStopped++; return Task.CompletedTask; }, CancellationToken.None).ConfigureAwait(false);
            using var focus = new GuideFocusService(svc, Mock.Of<IPolarAlignFrameFetcher>(), decoder: Mock.Of<IGuideFrameDecoder>());

            await focus.StartAsync(new GuideFocusStartRequestDto(0.1), CancellationToken.None).ConfigureAwait(false);

            Assert.That(alignmentStopped, Is.EqualTo(1));
            Assert.That(svc.Custody.Holder, Is.EqualTo(CameraUse.GuideFocus));
            await focus.StopAsync().ConfigureAwait(false);
            Assert.That(svc.Custody.Holder, Is.Null, "Stop gives the camera back");
        }

        [Test]
        public async Task A_guide_camera_focus_start_waits_for_an_earlier_capture_before_its_first_one() {
            // #1711: the same lease and capture call as polar align — a focus start while the guider is still
            // exposing an earlier frame must not send its own capture_single_frame into the guider's refusal.
            await using var fake = FakeGuider.Start();
            _ = new ProfileDaemon(fake);
            fake.OnRpc("get_app_state", JsonValue.Create("Stopped"));
            fake.OnRpc("set_pa_session", _ => new JsonObject { ["active"] = true, ["expires_in_s"] = 600 });
            var active = 0;
            var refused = 0;
            fake.OnRpc("capture_single_frame", req => {
                if (Interlocked.Exchange(ref active, 1) == 1) {
                    Interlocked.Increment(ref refused);
                    throw new InvalidOperationException("cannot capture single frame when capture is currently active");
                }
                _ = Task.Run(async () => {
                    await Task.Delay(800).ConfigureAwait(false);
                    Volatile.Write(ref active, 0);
                    await fake.BroadcastAsync(new JsonObject {
                        ["Event"] = "SingleFrameComplete", ["Timestamp"] = 0.0, ["Host"] = "g",
                        ["Inst"] = 1, ["Success"] = false, ["Error"] = "no camera",
                    }).ConfigureAwait(false);
                });
                return JsonValue.Create(0);
            });
            using var svc = await ConnectedAgainstAsync(fake, "Rig A").ConfigureAwait(false);
            await svc.RequireConnectedGuider().CaptureSolverFrameAsync(100, null, null, null, null, true, CancellationToken.None).ConfigureAwait(false);
            using var focus = new GuideFocusService(svc, Mock.Of<IPolarAlignFrameFetcher>(), decoder: Mock.Of<IGuideFrameDecoder>());

            await focus.StartAsync(new GuideFocusStartRequestDto(0.1), CancellationToken.None).ConfigureAwait(false);
            await Task.Delay(300).ConfigureAwait(false);
            await focus.StopAsync().ConfigureAwait(false);

            Assert.That(Volatile.Read(ref refused), Is.Zero, "the loop's first capture went out while the guider was still exposing");
        }

        [Test]
        public async Task A_refused_push_shows_its_reason_in_the_runtime_snapshot_until_a_push_succeeds() {
            await using var fake = FakeGuider.Start();
            _ = new ProfileDaemon(fake);

            var (svc, settings) = await OutOfStepAgainstAsync(fake).ConfigureAwait(false);
            using (svc) {
                Assert.That((await svc.GetAsync(CancellationToken.None).ConfigureAwait(false))!.Runtime.OutOfStepReason, Does.Contain(RefusedSlot));

                SelectNothing(settings);
                await svc.PushGuiderProfileAsync(null, CancellationToken.None).ConfigureAwait(false);

                Assert.That((await svc.GetAsync(CancellationToken.None).ConfigureAwait(false))!.Runtime.OutOfStepReason, Is.Null);
                await AssertStartReachesTheGuiderAsync(svc, fake).ConfigureAwait(false);
            }
        }

        [Test]
        public async Task A_push_that_fails_marks_the_guider_out_of_step_and_a_start_sends_no_guide_rpc() {
            await using var fake = FakeGuider.Start();
            fake.SetOnConnectEvents(PhdEvents.Version(subver: "openastroara-fake"), PhdEvents.AppState("Stopped"));
            fake.OnRpc("get_connected", JsonValue.Create(false));
            fake.OnRpc("set_connected", _ => throw new InvalidOperationException("simulated: equipment failed to connect"));
            var ws = new RecordingBroadcaster();
            var profiles = new HeadlessProfileService();
            profiles.ActiveProfile.GuiderSettings.GuiderCamera = "Bogus Camera";
            using var svc = new GuiderService(profiles, NewRecovery(),
                NullLogger<GuiderService>.Instance, Mock.Of<IGuiderProcessSupervisor>(), ws: ws);
            await svc.ConnectAsync(new GuiderConnectRequestDto("127.0.0.1", fake.Port), idempotencyKey: null, CancellationToken.None)
                .ConfigureAwait(false);
            Assert.That(await PollAsync(svc, d => d.State == EquipmentConnectionState.Connected).ConfigureAwait(false), Is.Not.Null);

            await Assert.ThatAsync(() => svc.PushGuiderProfileAsync(null, CancellationToken.None),
                Throws.TypeOf<GuiderRpcException>()).ConfigureAwait(false);

            Assert.That((await svc.GetAsync(CancellationToken.None).ConfigureAwait(false))!.Runtime.OutOfStepReason, Does.Contain("could not connect"));
            await svc.StartGuidingAsync(idempotencyKey: null, CancellationToken.None).ConfigureAwait(false);
            Assert.That(await WaitUntilAsync(() => ws.Of("guider.operation_complete").Count == 1, TimeSpan.FromSeconds(3)).ConfigureAwait(false), Is.True);
            Assert.That(fake.ReceivedMethods, Has.No.Member("guide"));
        }

        [Test]
        public async Task An_unchecked_select_push_does_not_clear_the_out_of_step_state_of_a_bad_selection() {
            await using var fake = FakeGuider.Start();
            _ = new ProfileDaemon(fake);

            var (svc, _) = await OutOfStepAgainstAsync(fake).ConfigureAwait(false);
            using (svc) {
                await svc.PushGuiderProfileAsync(null, CancellationToken.None, refuseUnservedSelection: false).ConfigureAwait(false);

                Assert.That((await svc.GetAsync(CancellationToken.None).ConfigureAwait(false))!.Runtime.OutOfStepReason, Does.Contain(RefusedSlot));
            }
        }

        [Test]
        public async Task An_unchecked_select_push_of_a_good_selection_clears_the_out_of_step_state() {
            await using var fake = FakeGuider.Start();
            _ = new ProfileDaemon(fake);

            var (svc, settings) = await OutOfStepAgainstAsync(fake).ConfigureAwait(false);
            using (svc) {
                SelectNothing(settings);
                await svc.PushGuiderProfileAsync(null, CancellationToken.None, refuseUnservedSelection: false).ConfigureAwait(false);

                Assert.That((await svc.GetAsync(CancellationToken.None).ConfigureAwait(false))!.Runtime.OutOfStepReason, Is.Null);
            }
        }

        [Test]
        public async Task A_reconnect_with_a_good_selection_clears_the_out_of_step_state() {
            await using var fake = FakeGuider.Start();
            _ = new ProfileDaemon(fake);

            var (svc, settings) = await OutOfStepAgainstAsync(fake).ConfigureAwait(false);
            using (svc) {
                SelectNothing(settings);
                await ReconnectAsync(svc, fake).ConfigureAwait(false);

                Assert.That((await svc.GetAsync(CancellationToken.None).ConfigureAwait(false))!.Runtime.OutOfStepReason, Is.Null);
                await AssertStartReachesTheGuiderAsync(svc, fake).ConfigureAwait(false);
            }
        }

        [Test]
        public async Task A_reconnect_with_a_still_bad_selection_stays_out_of_step() {
            await using var fake = FakeGuider.Start();
            _ = new ProfileDaemon(fake);

            var (svc, _) = await OutOfStepAgainstAsync(fake).ConfigureAwait(false);
            using (svc) {
                await ReconnectAsync(svc, fake).ConfigureAwait(false);

                Assert.That(await PollAsync(svc, d => d.Runtime.OutOfStepReason is not null).ConfigureAwait(false), Is.Not.Null,
                    "the connect-time push sends the selection unchecked, so the connect has to judge it");
            }
        }


        // The live RMS is measured around the mean (as PHD2 does): the errors swing ±raPx so the RMS reads raPx.
        private static async Task GuideStepsAsync(FakeGuider fake, int count, double raPx, double decPx = 0) {
            for (var i = 0; i < count; i++) {
                var sign = i % 2 == 0 ? 1 : -1;
                await fake.BroadcastAsync(PhdEvents.GuideStep(raDistanceRaw: sign * raPx, decDistanceRaw: sign * decPx)).ConfigureAwait(false);
            }
        }

        [Test]
        public async Task Rms_leaves_out_the_frames_taken_while_the_guider_settles() {
            // #1749: 2.99″ in Simple Mode against 0.72″ on the Full UI strip, from dither settling frames.
            var (fake, svc) = await ConnectedServiceAsync().ConfigureAwait(false);
            await using var _f = fake;
            using var _s = svc;
            await fake.BroadcastAsync(PhdEvents.AppState("Guiding")).ConfigureAwait(false);
            await GuideStepsAsync(fake, 20, raPx: 0.4).ConfigureAwait(false);
            await fake.BroadcastAsync(PhdEvents.Settling(1.2, 3, 10)).ConfigureAwait(false);
            await GuideStepsAsync(fake, 5, raPx: 5).ConfigureAwait(false);
            await fake.BroadcastAsync(PhdEvents.SettleDone()).ConfigureAwait(false);
            await GuideStepsAsync(fake, 1, raPx: 0.4).ConfigureAwait(false);

            var dto = await PollAsync(svc, d => d.Runtime?.State == "guiding" && d.Runtime.RmsTotal is not null).ConfigureAwait(false);
            await Task.Delay(300).ConfigureAwait(false); // the listener has drained the burst
            dto = await svc.GetAsync(CancellationToken.None).ConfigureAwait(false);

            Assert.That(dto!.Runtime.RmsTotal, Is.EqualTo(0.4).Within(0.01), "settling frames do not count");
            Assert.That(dto.Runtime.RmsRa, Is.EqualTo(0.4).Within(0.01), "RA follows the same frames");
            Assert.That(dto.Runtime.RmsDec, Is.EqualTo(0).Within(0.01), "Dec follows the same frames");
            Assert.That(dto.Runtime.RmsTotalArcsec, Is.EqualTo(0.6).Within(0.02), "the arcsecond figure too (1.5″/px)");
        }

        [Test]
        public async Task Rms_counts_frames_again_after_settle_done() {
            var (fake, svc) = await ConnectedServiceAsync().ConfigureAwait(false);
            await using var _f = fake;
            using var _s = svc;
            await fake.BroadcastAsync(PhdEvents.AppState("Guiding")).ConfigureAwait(false);
            await fake.BroadcastAsync(PhdEvents.Settling(1.2, 3, 10)).ConfigureAwait(false);
            await GuideStepsAsync(fake, 3, raPx: 9).ConfigureAwait(false);
            await fake.BroadcastAsync(PhdEvents.SettleDone()).ConfigureAwait(false);
            await GuideStepsAsync(fake, 4, raPx: 2).ConfigureAwait(false);

            var dto = await PollAsync(svc, d => d.Runtime?.RmsTotal is double r && Math.Abs(r - 2) < 0.01).ConfigureAwait(false);
            Assert.That(dto, Is.Not.Null, "a frame after SettleDone is real guiding and counts");
        }

        // #1731 — the newest Polar Align result in the comparison window, at a fixed total error.
        private sealed class FixedAlignLog(double errorArcmin) : IPolarAlignmentLog {
            public Task InsertAsync(PolarAlignmentRecord record, CancellationToken ct) => Task.CompletedTask;
            public Task<PolarAlignmentRecord?> GetLatestMeasuredAsync(DateTimeOffset since, CancellationToken ct) =>
                Task.FromResult<PolarAlignmentRecord?>(new PolarAlignmentRecord(since, since, errorArcmin, null, null, 3, "checked"));
        }

        private static async Task<System.Text.Json.JsonElement> DoneAsync(PaRig rig) {
            Assert.That(await WaitUntilAsync(() => rig.Statuses.Contains("done")).ConfigureAwait(false), Is.True, string.Join(",", rig.Statuses));
            return rig.Events.Single(e => e.GetProperty("status").GetString() == "done");
        }

        [Test]
        public async Task A_residual_far_above_the_recent_polar_align_result_is_published_unreliable() {
            // #1731: a lower bound cannot exceed the total error the three-point check just measured.
            // The steady drift reads 17.1′ (see the run above) against a 0.9′ Polar Align.
            await using var rig = await StartPaRigAsync().ConfigureAwait(false);
            rig.Svc.PolarAlignmentLog = new FixedAlignLog(0.9);
            await rig.Fake.BroadcastAsync(PhdEvents.StartGuiding()).ConfigureAwait(false);
            await rig.GuideAsync(firstFrame: 1, frames: 20).ConfigureAwait(false);

            var done = await DoneAsync(rig).ConfigureAwait(false);
            Assert.That(done.GetProperty("pa_error_min_arcmin").GetDouble(), Is.EqualTo(17.1).Within(0.1), "the value is still published");
            Assert.That(done.GetProperty("reliable").GetBoolean(), Is.False);
            Assert.That(done.GetProperty("above_align").GetBoolean(), Is.True, "#2072 the daemon says the two disagree");
            Assert.That(await WaitUntilAsync(() => rig.Log.Rows.Count == 1).ConfigureAwait(false), Is.True);
            Assert.That(rig.Log.Rows[0].Reliable, Is.False, "history matches the strip");
        }

        [Test]
        public async Task Dec_pulses_the_star_does_not_answer_publish_an_unreliable_residual_with_no_verdict_against_polar_align() {
            // #2072 — every Dec pulse South while the star creeps North of the lock position: the figure is the pulses
            // (backlash), so it is not reliable and says nothing about the alignment.
            await using var rig = await StartPaRigAsync().ConfigureAwait(false);
            rig.Svc.PolarAlignmentLog = new FixedAlignLog(0.9);
            await rig.Fake.BroadcastAsync(PhdEvents.StartGuiding()).ConfigureAwait(false);
            for (var frame = 1; frame <= 20; frame++) {
                await rig.Fake.BroadcastAsync(PhdEvents.GuideStep(0, 0.02 * frame, frame: frame, decDurationMs: 30, decDirection: "South"))
                    .ConfigureAwait(false);
            }

            var done = await DoneAsync(rig).ConfigureAwait(false);
            Assert.That(done.GetProperty("reliable").GetBoolean(), Is.False);
            Assert.That(done.TryGetProperty("above_align", out var above) ? above.ValueKind : System.Text.Json.JsonValueKind.Null,
                Is.EqualTo(System.Text.Json.JsonValueKind.Null), "no disagrees verdict");
        }

        [Test]
        public async Task The_published_residual_carries_dec_pulses_unanswered_exactly_when_the_fit_says_so() {
            // #2072 — the client words the backlash case from this field, so it must follow the fit both ways.
            await using (var honest = await StartPaRigAsync().ConfigureAwait(false)) {
                await honest.Fake.BroadcastAsync(PhdEvents.StartGuiding()).ConfigureAwait(false);
                await honest.GuideAsync(firstFrame: 1, frames: 20).ConfigureAwait(false);
                var done = await DoneAsync(honest).ConfigureAwait(false);
                Assert.That(done.GetProperty("dec_pulses_unanswered").GetBoolean(), Is.False, "real drift held by the guider");
                Assert.That(honest.Events[0].GetProperty("dec_pulses_unanswered").GetBoolean(), Is.False, "always sent, measuring too");
            }
            await using var backlash = await StartPaRigAsync().ConfigureAwait(false);
            await backlash.Fake.BroadcastAsync(PhdEvents.StartGuiding()).ConfigureAwait(false);
            for (var frame = 1; frame <= 20; frame++) {
                await backlash.Fake.BroadcastAsync(PhdEvents.GuideStep(0, 0.02 * frame, frame: frame, decDurationMs: 30, decDirection: "South"))
                    .ConfigureAwait(false);
            }
            var unanswered = await DoneAsync(backlash).ConfigureAwait(false);
            Assert.That(unanswered.GetProperty("dec_pulses_unanswered").GetBoolean(), Is.True);
            Assert.That(await WaitUntilAsync(() => backlash.Log.Rows.Count == 1).ConfigureAwait(false), Is.True);
            Assert.That(backlash.Log.Rows[0].DecPulsesUnanswered, Is.True, "the logged row says so too");
        }

        [Test]
        public async Task A_residual_within_the_recent_polar_align_result_stays_reliable() {
            await using var rig = await StartPaRigAsync().ConfigureAwait(false);
            rig.Svc.PolarAlignmentLog = new FixedAlignLog(15.5); // 17.1′ is inside 15.5′ + the 2′ margin
            await rig.Fake.BroadcastAsync(PhdEvents.StartGuiding()).ConfigureAwait(false);
            await rig.GuideAsync(firstFrame: 1, frames: 20).ConfigureAwait(false);

            var done = await DoneAsync(rig).ConfigureAwait(false);
            Assert.That(done.GetProperty("reliable").GetBoolean(), Is.True);
            Assert.That(done.GetProperty("above_align").GetBoolean(), Is.False);
            Assert.That(done.GetProperty("align_error_arcmin").GetDouble(), Is.EqualTo(15.5));
        }

        [Test]
        public async Task Pulses_the_mount_did_not_execute_read_as_an_unreliable_residual_beside_a_small_polar_align() {
            // #1731: ≥45′ reported against a 0.9′ three-point check, from small Dec pulses eaten by lost motion.
            // Under closed-loop guiding the lost share cannot be measured, so the check against Polar Align decides.
            await using var rig = await StartPaRigAsync().ConfigureAwait(false);
            rig.Svc.PolarAlignmentLog = new FixedAlignLog(0.9);
            await rig.Fake.BroadcastAsync(PhdEvents.StartGuiding()).ConfigureAwait(false);
            for (var frame = 1; frame <= 40; frame++) {
                var pulseMs = 75 + Math.Sin(frame * 1.7) * 40; // ~0.3 px South, none of it reaching the star
                await rig.Fake.BroadcastAsync(PhdEvents.GuideStep(0, 0, frame: frame, decDurationMs: pulseMs, decDirection: "South")).ConfigureAwait(false);
            }

            var done = await DoneAsync(rig).ConfigureAwait(false);
            Assert.That(done.GetProperty("reliable").GetBoolean(), Is.False);
        }

        private static async Task<GuiderDto?> PollAsync(GuiderService svc, Func<GuiderDto, bool> predicate) {
            using var cts = new CancellationTokenSource(TimeSpan.FromSeconds(15));
            try {
                while (!cts.IsCancellationRequested) {
                    var dto = await svc.GetAsync(cts.Token).ConfigureAwait(false);
                    if (dto is not null && predicate(dto)) {
                        return dto;
                    }
                    await Task.Delay(100, cts.Token).ConfigureAwait(false);
                }
            } catch (OperationCanceledException ex) when (ex.CancellationToken == cts.Token) {
                // Our own 15s deadline elapsed — fall through and let the caller's assertion report
                // the miss. A cancellation from a *different* token (e.g. a service-internal
                // disconnect race) is not swallowed here; it surfaces as the real failure cause.
            }
            return null;
        }

        private static async Task<bool> WaitUntilAsync(Func<bool> condition, TimeSpan? timeout = null) {
            using var cts = new CancellationTokenSource(timeout ?? TimeSpan.FromSeconds(10));
            while (!cts.IsCancellationRequested) {
                if (condition()) {
                    return true;
                }
                try {
                    await Task.Delay(100, cts.Token).ConfigureAwait(false);
                } catch (OperationCanceledException) {
                    break;
                }
            }
            return condition();
        }
    }
}