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
using System.Threading.Tasks;

namespace OpenAstroAra.Test.Contract {

    /// <summary>GET /server/busy over the real host. AlpacaBridge's update helper is a shell script: it looks for the exact
    /// text <c>"busy":false</c> in the body, so the bytes are the contract, not the parsed JSON.</summary>
    [TestFixture]
    [Category("IO")] // #1265 — boots the real host: not part of the quick unit run
    [NonParallelizable] // AraHost sets process-wide state (profile dir, Serilog, Notifier)
    public class ServerBusyEndpointTest {

        [Test]
        public async Task The_body_is_the_exact_text_the_update_helper_looks_for_and_is_never_cached() {
            using var host = new AraHost();
            using var http = host.CreateClient();
            var runs = host.Services.GetRequiredService<ActiveRunSessionRegistry>();

            async Task<string> BodyAsync() {
                using var res = await http.GetAsync(new Uri("/api/v1/server/busy", UriKind.Relative));
                Assert.That(res.StatusCode, Is.EqualTo(HttpStatusCode.OK));
                Assert.That(res.Headers.CacheControl?.NoStore, Is.True, "no-store");
                return await res.Content.ReadAsStringAsync();
            }

            Assert.That(await BodyAsync(), Is.EqualTo("""{"busy":false,"reason":null}"""));
            var run = Guid.NewGuid();
            runs.Enter(run);
            Assert.That(await BodyAsync(), Is.EqualTo("""{"busy":true,"reason":"plan"}"""));
            runs.Exit(run);
            Assert.That(await BodyAsync(), Is.EqualTo("""{"busy":false,"reason":null}"""));
        }
    }
}
