#region "copyright"

/*
    Copyright (c) 2026 Open Astro and the OpenAstro Ara contributors

    This file is part of OpenAstro Ara (forked from N.I.N.A.).

    This Source Code Form is subject to the terms of the Mozilla Public
    License, v. 2.0. If a copy of the MPL was not distributed with this
    file, You can obtain one at http://mozilla.org/MPL/2.0/.
*/

#endregion "copyright"

using Microsoft.Extensions.DependencyInjection;
using NUnit.Framework;
using OpenAstroAra.Server.Services;
using OpenAstroAra.Test.Contract;
using System;
using System.Net.Http;
using System.Text;
using System.Text.Json;
using System.Threading.Tasks;

namespace OpenAstroAra.Test {

    /// <summary>#2366 — what a device's command routes answer over the real host when the device cannot take the command:
    /// not connected is a declared refusal (ADR 0022), a value out of range a 400 without a <c>reason</c>, and a daemon that
    /// shuts down neither of the two.</summary>
    [TestFixture]
    [Category("IO")]
    [NonParallelizable] // AraHost sets process-wide state (profile dir, Serilog, Notifier)
    public class DeviceCommandAnswersTest {

        private AraHost host = null!;
        private HttpClient http = null!;

        [OneTimeSetUp]
        public void StartTheDaemon() {
            host = new AraHost();
            http = host.CreateClient();
        }

        [OneTimeTearDown]
        public void StopTheDaemon() {
            http.Dispose();
            host.Dispose();
        }

        private static async Task<(int Status, string Body)> PostAsync(HttpClient client, string command, string? json) {
            using var content = json is null ? null : new StringContent(json, Encoding.UTF8, "application/json");
            using var response = await client.PostAsync(new Uri($"/api/v1/equipment/{command}", UriKind.Relative), content);
            return ((int)response.StatusCode, await response.Content.ReadAsStringAsync());
        }

        [TestCase("rotator/move", """{"target_angle_deg":90}""", "rotator-not-connected", "No rotator is connected")]
        [TestCase("rotator/reverse", """{"reverse":true}""", "rotator-not-connected", "No rotator is connected")]
        [TestCase("rotator/sync", """{"sky_angle_deg":90}""", "rotator-not-connected", "No rotator is connected")]
        [TestCase("rotator/halt", null, "rotator-not-connected", "No rotator is connected")]
        [TestCase("flatdevice/apply", """{"light_on":true}""", "flat-panel-not-connected", "No flat panel is connected")]
        [TestCase("dome/slew", """{"target_azimuth_deg":90}""", "dome-not-connected", "No dome is connected")]
        [TestCase("dome/sync", """{"target_azimuth_deg":90}""", "dome-not-connected", "No dome is connected")]
        [TestCase("dome/follow", """{"enabled":true}""", "dome-not-connected", "No dome is connected")]
        [TestCase("dome/park", null, "dome-not-connected", "No dome is connected")]
        [TestCase("dome/findhome", null, "dome-not-connected", "No dome is connected")]
        [TestCase("dome/abort", null, "dome-not-connected", "No dome is connected")]
        [TestCase("dome/setpark", null, "dome-not-connected", "No dome is connected")]
        [TestCase("dome/shutter/open", null, "dome-not-connected", "No dome is connected")]
        [TestCase("dome/shutter/close", null, "dome-not-connected", "No dome is connected")]
        public async Task A_command_to_a_device_that_is_not_connected_answers_its_reason_and_a_human_title(
                string command, string? json, string reason, string title) {
            var (status, body) = await PostAsync(http, command, json);

            Assert.That(status, Is.EqualTo(409), body);
            using var problem = JsonDocument.Parse(body);
            Assert.That(problem.RootElement.TryGetProperty("reason", out var said) ? said.GetString() : null, Is.EqualTo(reason), body);
            Assert.That(problem.RootElement.GetProperty("title").GetString(), Is.EqualTo(title));
        }

        [TestCase("rotator/move", """{"target_angle_deg":360}""")]
        [TestCase("rotator/move", """{"target_angle_deg":-1,"use_sky_angle":true}""")]
        [TestCase("rotator/sync", """{"sky_angle_deg":360}""")]
        [TestCase("rotator/sync", """{"sky_angle_deg":-1}""")]
        [TestCase("flatdevice/apply", """{"brightness":-1}""")]
        [TestCase("dome/slew", """{"target_azimuth_deg":360}""")]
        [TestCase("dome/slew", """{"target_azimuth_deg":-1}""")]
        [TestCase("dome/sync", """{"target_azimuth_deg":360}""")]
        [TestCase("dome/sync", """{"target_azimuth_deg":-1}""")]
        [TestCase("filterwheel/change", """{"position":-1}""")]
        public async Task A_value_out_of_range_is_a_400_without_a_reason(string command, string json) {
            var (status, body) = await PostAsync(http, command, json);

            Assert.That(status, Is.EqualTo(400), body);
            using var problem = JsonDocument.Parse(body);
            Assert.That(problem.RootElement.TryGetProperty("reason", out _), Is.False, body);
        }

        /// <summary>The test server hands on what no route and no handler answered; Kestrel makes the 500 of it.</summary>
        [Test]
        public async Task A_command_while_the_daemon_shuts_down_stays_a_fault() {
            using var stopping = new AraHost();
            using var client = stopping.CreateClient();
            stopping.Services.GetRequiredService<RotatorService>().Dispose();
            ((IDisposable)stopping.Services.GetRequiredService<IFlatDeviceService>()).Dispose();
            stopping.Services.GetRequiredService<DomeService>().Dispose();

            foreach (var (command, json) in new (string, string?)[] {
                ("rotator/move", """{"target_angle_deg":360}"""),
                ("rotator/reverse", """{"reverse":true}"""),
                ("rotator/sync", """{"sky_angle_deg":360}"""),
                ("rotator/halt", null),
                ("flatdevice/apply", """{"brightness":-1}"""),
                ("dome/slew", """{"target_azimuth_deg":360}"""),
                ("dome/sync", """{"target_azimuth_deg":360}"""),
                ("dome/park", null),
                ("dome/findhome", null),
                ("dome/abort", null),
                ("dome/setpark", null),
                ("dome/shutter/open", null),
                ("dome/shutter/close", null),
            }) {
                await Assert.ThrowsAsync<ObjectDisposedException>(() => PostAsync(client, command, json), command);
            }
        }
    }
}