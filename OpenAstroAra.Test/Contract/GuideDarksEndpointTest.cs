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
using System;
using System.Net;
using System.Net.Http;
using System.Text;
using System.Text.Json;
using System.Threading.Tasks;

namespace OpenAstroAra.Test.Contract {

    /// <summary>#2321 — the guide-dark routes over the real host: an older app sends no body, a newer one its choice, and the
    /// answer names the choices.</summary>
    [TestFixture]
    [Category("IO")] // #1265 — boots the real host: not part of the quick unit run
    [NonParallelizable] // AraHost sets process-wide state (profile dir, Serilog, Notifier)
    public class GuideDarksEndpointTest {

        private static readonly Uri Build = new("/api/v1/equipment/guider/guide-darks/build", UriKind.Relative);

        [Test]
        public async Task The_build_takes_a_choice_or_no_body_and_the_state_offers_the_choices() {
            using var host = new AraHost();
            using var http = host.CreateClient();

            var state = JsonDocument.Parse(await http.GetStringAsync(new Uri("/api/v1/equipment/guider/guide-darks", UriKind.Relative))).RootElement;
            Assert.That(state.GetProperty("state").GetString(), Is.EqualTo("idle"));
            Assert.That(state.GetProperty("choices").GetProperty("exposures_ms").GetArrayLength(), Is.GreaterThan(5));
            Assert.That(state.GetProperty("choices").GetProperty("one_binning").GetBoolean(), Is.False);

            // No guider is connected: both requests are read, then refused for that.
            using (var none = await http.PostAsync(Build, content: null)) {
                Assert.That(none.StatusCode, Is.EqualTo(HttpStatusCode.Conflict), await none.Content.ReadAsStringAsync());
            }
            using var choice = new StringContent("""{"min_exposure_ms":1000,"max_exposure_ms":2000,"binnings":[2]}""", Encoding.UTF8, "application/json");
            using var chosen = await http.PostAsync(Build, choice);
            Assert.That(chosen.StatusCode, Is.EqualTo(HttpStatusCode.Conflict), await chosen.Content.ReadAsStringAsync());
        }

        // #2438
        [Test]
        public async Task The_person_can_say_that_the_cap_is_off() {
            using var host = new AraHost();
            using var http = host.CreateClient();
            var cap = host.Services.GetRequiredService<GuideScopeCap>();
            cap.PutOn(null);
            Assert.That(cap.Token, Is.EqualTo("take_off"));

            using var answer = await http.PostAsync(new Uri("/api/v1/equipment/guider/guide-darks/cap-off", UriKind.Relative), content: null);

            Assert.That(answer.StatusCode, Is.EqualTo(HttpStatusCode.NoContent));
            Assert.That(cap.Token, Is.Null);
        }
    }
}
