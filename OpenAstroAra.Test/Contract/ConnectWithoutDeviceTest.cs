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
using System;
using System.Net;
using System.Net.Http;
using System.Text;
using System.Threading.Tasks;

namespace OpenAstroAra.Test.Contract {

    /// <summary>A connect request that names no device was an unhandled exception and a bare 500 (rig log,
    /// 2026-12-21): every device class answers it with a 400 problem that says what is missing.</summary>
    [TestFixture]
    [Category("IO")]
    [NonParallelizable] // AraHost sets process-wide state (profile dir, Serilog, Notifier)
    public class ConnectWithoutDeviceTest {

        private static readonly string[] Classes = {
            "camera", "telescope", "focuser", "filterwheel", "rotator", "dome", "switch",
            "observingconditions", "safetymonitor", "flatdevice",
        };

        [Test]
        public async Task Every_device_class_answers_a_connect_without_a_device_with_a_400_problem() {
            using var host = new AraHost();
            using var client = host.CreateClient();
            foreach (var device in Classes) {
                using var body = new StringContent("{}", Encoding.UTF8, "application/json");
                using var response = await client.PostAsync(new Uri($"/api/v1/equipment/{device}/connect", UriKind.Relative), body);

                Assert.That(response.StatusCode, Is.EqualTo(HttpStatusCode.BadRequest), device);
                Assert.That(response.Content.Headers.ContentType?.MediaType, Is.EqualTo("application/problem+json"), device);
                Assert.That(await response.Content.ReadAsStringAsync(), Does.Contain("errors/no-device"), device);
            }
        }
    }
}
