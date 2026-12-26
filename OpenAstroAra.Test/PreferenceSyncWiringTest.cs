#region "copyright"

/*
    Copyright (c) 2026 Open Astro and the OpenAstro Ara contributors

    This file is part of OpenAstro Ara (forked from N.I.N.A.).

    This Source Code Form is subject to the terms of the Mozilla Public
    License, v. 2.0. If a copy of the MPL was not distributed with this
    file, You can obtain one at http://mozilla.org/MPL/2.0/.
*/

#endregion "copyright"

using Microsoft.AspNetCore.Builder;
using Microsoft.AspNetCore.Server.Kestrel.Transport.Sockets;
using Microsoft.Extensions.DependencyInjection;
using NUnit.Framework;
using OpenAstroAra.Server;
using OpenAstroAra.Server.Services;
using OpenAstroAra.TestHarness.Net;
using System;
using System.IO;
using System.Linq;
using System.Net;
using System.Net.Http;
using System.Net.Http.Json;
using System.Text;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Test {

    /// <summary>#1644 — the daemon's REAL composition root, started on a loopback port: a
    /// <c>PUT /api/v1/profile/site</c> reaches the broadcaster as <c>profile.updated</c> (the group's
    /// <c>AddEndpointFilter</c> in ProfileEndpoints), and a <c>PATCH /api/v1/client-settings</c> as
    /// <c>client_settings.updated</c> (the broadcaster Program.cs hands to <c>ClientSettingsService</c>).
    /// The unit tests call <c>PublishUpdatedAfterWrite</c> and build the service with their own fake,
    /// so they stay green if either wiring is deleted.</summary>
    [TestFixture]
    [Category("IO")]
    // Same isolation as CompositionRootSmokeTest (process-wide profile dir, port and Serilog logger).
    [NonParallelizable]
    public class PreferenceSyncWiringTest {

        private string profileDir = null!;
        private string? previousProfileDir;
        private string? previousPort;
        private HeldPort port = null!;
        private WebApplication app = null!;
        private HttpClient http = null!;

        [OneTimeSetUp]
        public async Task StartTheDaemon() {
            profileDir = Path.Combine(Path.GetTempPath(), $"oara-prefsync-{Guid.NewGuid():N}");
            Directory.CreateDirectory(profileDir);
            previousProfileDir = Environment.GetEnvironmentVariable("OPENASTROARA_PROFILE_DIR");
            previousPort = Environment.GetEnvironmentVariable("OPENASTROARA_PORT");
            Environment.SetEnvironmentVariable("OPENASTROARA_PROFILE_DIR", profileDir);
            port = new HeldPort();
            Environment.SetEnvironmentVariable("OPENASTROARA_PORT", port.Port.ToString(System.Globalization.CultureInfo.InvariantCulture));
            app = Program.BuildApp([], services => {
                TestHostSeams.Replace(services);
                // The daemon listens on the port that is held for it, so nobody can take it in between.
                services.Configure<SocketTransportOptions>(o => o.CreateBoundListenSocket = _ => port.Bind());
            });
            await app.StartAsync();
            http = new HttpClient { BaseAddress = new Uri($"http://127.0.0.1:{port.Port}") };
        }

        [OneTimeTearDown]
        public async Task StopTheDaemon() {
            http?.Dispose();
            OpenAstroAra.Core.Utility.Notification.Notifier.Use(null);
            await app.StopAsync();
            await app.DisposeAsync();
            port.Dispose();
            await Serilog.Log.CloseAndFlushAsync();
            Environment.SetEnvironmentVariable("OPENASTROARA_PROFILE_DIR", previousProfileDir);
            Environment.SetEnvironmentVariable("OPENASTROARA_PORT", previousPort);
            Microsoft.Data.Sqlite.SqliteConnection.ClearAllPools();
            try {
                Directory.Delete(profileDir, recursive: true);
            } catch (IOException) {
            } catch (UnauthorizedAccessException) {
            }
        }

        [Test]
        public async Task A_site_save_over_HTTP_reaches_the_broadcaster_as_profile_updated() {
            // The section PUT sends the tag of the copy it loaded (ADR 0015: no If-Match is a 428).
            using var get = await http.GetAsync(new Uri("/api/v1/profile/site", UriKind.Relative));
            var etag = get.Headers.ETag!.ToString();
            var seen = await Collect(() => {
                var put = new HttpRequestMessage(HttpMethod.Put, new Uri("/api/v1/profile/site", UriKind.Relative)) {
                    Content = new StringContent("{}", Encoding.UTF8, "application/json"),
                };
                put.Headers.TryAddWithoutValidation("If-Match", etag);
                return http.SendAsync(put);
            }, "profile.updated");
            Assert.That(seen, Does.Contain("\"section\":\"site\""));
        }

        /// <summary>#1807 — <c>PublishDaemonProfileWrites</c> in Program.cs: a section the daemon writes itself,
        /// outside the profile routes (here the store write time sync makes), reaches the broadcaster too.</summary>
        [Test]
        public async Task A_daemon_site_write_reaches_the_broadcaster_as_profile_updated() {
            var store = app.Services.GetRequiredService<IProfileStore>();
            var seen = await Collect(() => {
                store.PutSiteSettings(store.GetSiteSettings() with { LatitudeDeg = 38.85, LongitudeDeg = -77.04 });
                return Task.FromResult(new HttpResponseMessage(HttpStatusCode.OK));
            }, "profile.updated");
            Assert.That(seen, Does.Contain("\"section\":\"site\""));
        }

        [Test]
        public async Task A_client_settings_patch_over_HTTP_reaches_the_broadcaster_as_client_settings_updated() {
            var seen = await Collect(() => http.PatchAsync(new Uri("/api/v1/client-settings", UriKind.Relative),
                new StringContent("{\"settings\":{\"k\":1}}", Encoding.UTF8, "application/json")), "client_settings.updated");
            Assert.That(seen, Does.Contain("updated_utc"));
        }

        /// <summary>ADR 0022 — the RefusalHandler registration in Program.cs: a Check on a fresh profile (optics unset,
        /// checked before the camera) leaves the real pipeline as a 422 problem+json with a declared <c>reason</c>.
        /// The unit tests call the middleware directly, so they stay green if its registration is deleted.</summary>
        [Test]
        public async Task A_pointing_refusal_over_HTTP_answers_a_problem_with_a_declared_reason() {
            using var content = new StringContent("{}", Encoding.UTF8, "application/json");
            using var response = await http.PostAsync(new Uri("/api/v1/platesolve/verify-position", UriKind.Relative), content);
            var body = await response.Content.ReadAsStringAsync();
            Assert.That((int)response.StatusCode, Is.EqualTo(422), body);
            Assert.That(response.Content.Headers.ContentType?.MediaType, Is.EqualTo("application/problem+json"));
            using var json = System.Text.Json.JsonDocument.Parse(body);
            var reason = json.RootElement.GetProperty("reason").GetString();
            Assert.That(reason, Is.EqualTo("optics-not-set"));
            Assert.That(OpenAstroAra.Server.Contracts.Refusals.RefusalCatalog.All.Select(c => c.Token), Does.Contain(reason));
        }

        /// <summary>#1847 — a moved refusal over the real pipeline: the declared <c>reason</c>, and a human
        /// <c>title</c> where a token was.</summary>
        [Test]
        public async Task A_target_skip_with_no_target_in_hand_answers_its_reason_and_a_human_title_over_HTTP() {
            using var response = await http.PostAsync(new Uri($"/api/v1/sequences/{Guid.NewGuid()}/skip-target", UriKind.Relative), null);
            var body = await response.Content.ReadAsStringAsync();
            Assert.That((int)response.StatusCode, Is.EqualTo(409), body);
            Assert.That(response.Content.Headers.ContentType?.MediaType, Is.EqualTo("application/problem+json"));
            using var json = System.Text.Json.JsonDocument.Parse(body);
            Assert.That(json.RootElement.GetProperty("reason").GetString(), Is.EqualTo("no-target-in-hand"));
            Assert.That(json.RootElement.GetProperty("title").GetString(), Is.EqualTo("The plan is not on a target"));
        }

        /// <summary>#1847 — the filter wheel and the focus routines on a rig where nothing is connected and nothing runs, over
        /// the real pipeline.</summary>
        [TestCase("equipment/filterwheel/change", "filter-wheel-not-connected", "No filter wheel is connected")]
        [TestCase("equipment/filterwheel/installed", "not-manual-filter-wheel", "The manual filter wheel is not in use")]
        [TestCase("equipment/filterwheel/swap/cancel", "not-manual-filter-wheel", "The manual filter wheel is not in use")]
        [TestCase("equipment/filterwheel/offsets/calibration/cancel", "offset-calibration-not-running", "No focus offset calibration is running")]
        [TestCase("equipment/filterwheel/offsets/calibration/save", "offset-calibration-no-results", "No finished focus offset calibration")]
        [TestCase("equipment/filterwheel/offsets/calibration/discard", "offset-calibration-no-results", "No finished focus offset calibration")]
        [TestCase("autofocus/cancel", "autofocus-not-running", "No autofocus is running")]
        public async Task A_filter_wheel_or_focus_command_with_nothing_to_act_on_answers_its_reason_and_a_human_title_over_HTTP(string path, string reason, string title) {
            using var content = path.EndsWith("/change", StringComparison.Ordinal) || path.EndsWith("/installed", StringComparison.Ordinal)
                ? JsonContent.Create(new { position = 0 }) : null;
            using var response = await http.PostAsync(new Uri($"/api/v1/{path}", UriKind.Relative), content);
            var body = await response.Content.ReadAsStringAsync();
            Assert.That((int)response.StatusCode, Is.EqualTo(409), body);
            using var json = System.Text.Json.JsonDocument.Parse(body);
            Assert.That(json.RootElement.TryGetProperty("reason", out var said) ? said.GetString() : null, Is.EqualTo(reason), body);
            Assert.That(json.RootElement.GetProperty("title").GetString(), Is.EqualTo(title));
        }

        /// <summary>The rig setup over HTTP: snake_case fields, the section's ETag rule, and a 400 with a sentence.</summary>
        [Test]
        public async Task The_rig_setup_is_saved_over_HTTP_with_the_tag_of_the_copy_it_was_made_from() {
            var uri = new Uri("/api/v1/profile/rig-setup", UriKind.Relative);
            using var get = await http.GetAsync(uri);
            async Task<(int Status, string Body)> Put(string body, string? tag) {
                using var put = new HttpRequestMessage(HttpMethod.Put, uri) { Content = new StringContent(body, Encoding.UTF8, "application/json") };
                if (tag is not null) {
                    put.Headers.TryAddWithoutValidation("If-Match", tag);
                }
                using var answer = await http.SendAsync(put);
                return ((int)answer.StatusCode, await answer.Content.ReadAsStringAsync());
            }
            const string saved = "{\"slew_settle_seconds\":7,\"rotator_min_angle_deg\":-170,\"rotator_max_angle_deg\":170,\"alpaca_bridge_address\":\"bridge:6801\"}";
            var tag = get.Headers.ETag!.ToString();
            Assert.That((await Put(saved, null)).Status, Is.EqualTo(428));
            var refused = await Put("{\"rotator_min_angle_deg\":0}", tag);
            Assert.That(refused.Status, Is.EqualTo(400));
            Assert.That(refused.Body, Does.Contain("or neither"));
            Assert.That(await Put(saved, tag), Is.EqualTo((200, saved)));
            Assert.That((await Put("{}", tag)).Status, Is.EqualTo(412));
            Assert.That(await http.GetStringAsync(uri), Is.EqualTo(saved));
            Assert.That((await Put("{}", "*")).Status, Is.EqualTo(200), "a field left out is cleared");
            Assert.That(app.Services.GetRequiredService<IProfileStore>().GetRigSetup(), Is.EqualTo(new OpenAstroAra.Server.Contracts.RigSetupDto()));
        }

        [Test]
        public async Task The_remembered_devices_are_listed_over_HTTP() {
            using var json = System.Text.Json.JsonDocument.Parse(
                await http.GetStringAsync(new Uri("/api/v1/equipment/remembered", UriKind.Relative)));
            Assert.That(json.RootElement.TryGetProperty("profile_id", out _), Is.True);
            Assert.That(json.RootElement.GetProperty("devices").GetArrayLength(), Is.Zero);
        }

        /// <summary>Only the refusal: a good address would start a search on the real network.</summary>
        [Test]
        public async Task A_discovery_with_a_bad_bridge_address_is_a_400() {
            using var answer = await http.GetAsync(new Uri("/api/v1/equipment/discover/camera?bridge=bridge:99999", UriKind.Relative));
            Assert.That((int)answer.StatusCode, Is.EqualTo(400));
            Assert.That(await answer.Content.ReadAsStringAsync(), Does.Contain("is not an AlpacaBridge address"));
        }

        /// <summary>Subscribes on the calling thread before the request starts, sends the request, and
        /// returns the payload of the first event of <paramref name="type"/> (empty when none arrives
        /// within 10 s). ReadAllAsync registers the subscriber at call time, so an event published
        /// synchronously by the request is never missed, however late the reader task starts.</summary>
        private async Task<string> Collect(Func<Task<HttpResponseMessage>> request, string type) {
            var ws = app.Services.GetRequiredService<IWsEventChannel>();
            using var cts = new CancellationTokenSource(TimeSpan.FromSeconds(10));
            var found = new TaskCompletionSource<string>();
            var stream = ws.ReadAllAsync(cts.Token);
            var reader = Task.Run(async () => {
                try {
                    await foreach (var e in stream) {
                        if (e.Type == type) {
                            found.TrySetResult(e.Payload.GetRawText());
                            return;
                        }
                    }
                } catch (OperationCanceledException) {
                }
                found.TrySetResult("");
            });
            using var response = await request();
            Assert.That(response.IsSuccessStatusCode, Is.True, await response.Content.ReadAsStringAsync());
            var payload = await found.Task;
            await cts.CancelAsync();
            await reader;
            Assert.That(payload, Is.Not.Empty, $"no {type} event reached the broadcaster");
            return payload;
        }
    }
}