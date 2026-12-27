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
using OpenAstroAra.Server.Services;
using System;
using System.Collections.Generic;
using System.Linq;
using System.Net.Http;
using System.Text.Json;
using System.Threading.Tasks;

namespace OpenAstroAra.Test.Contract {

    /// <summary>#1134 — the gear that <see cref="LiveGuiderContractTest"/> guides on, without the guider: the live
    /// fixture runs only by hand, so this says here that its sky still moves as a mount does.</summary>
    [TestFixture]
    [Category("IO")] // loopback socket against the fake gear
    public class FakeGuidedGearTest {

        private static async Task<JsonElement> PutAsync(HttpClient http, string path, params (string Key, string Value)[] form) {
            using var content = new FormUrlEncodedContent(form.Select(f => KeyValuePair.Create(f.Key, f.Value)));
            using var response = await http.PutAsync(new Uri(path, UriKind.Relative), content);
            using var doc = JsonDocument.Parse(await response.Content.ReadAsStringAsync());
            return doc.RootElement.Clone();
        }

        // Where the brightest star (320, 240) is, from the light around it; null when it is dark there.
        private static async Task<(double X, double Y)?> StarAsync(HttpClient http) {
            var (pixels, width, _) = AlpacaImageBytes.Decode(await http.GetByteArrayAsync(new Uri("camera/0/imagearray", UriKind.Relative)));
            double sum = 0, sumX = 0, sumY = 0;
            for (var y = 200; y < 280; y++) {
                for (var x = 280; x < 360; x++) {
                    var light = Math.Max(0, pixels[y * width + x] - 1000);
                    (sum, sumX, sumY) = (sum + light, sumX + light * x, sumY + light * y);
                }
            }
            return sum == 0 ? null : (sumX / sum, sumY / sum);
        }

        [Test]
        public async Task FakeGuidedGear_moves_its_stars_with_a_guide_pulse_and_shows_none_when_capped_or_unplugged() {
            using var gear = new FakeGuidedGear();
            using var http = new HttpClient { BaseAddress = new Uri($"http://127.0.0.1:{gear.Port}/api/v1/") };

            var before = await StarAsync(http);
            await PutAsync(http, "telescope/0/pulseguide", ("Direction", "3"), ("Duration", "2000")); // west
            var after = await StarAsync(http);
            Assert.That(before!.Value.X, Is.EqualTo(320).Within(0.5));
            Assert.That(after!.Value.X - before.Value.X, Is.EqualTo(15.5).Within(0.5), "2 s at 15\"/s on 1.93\"/px");
            Assert.That(after.Value.Y - before.Value.Y, Is.Zero.Within(0.5), "RA and Dec are square to each other");

            gear.Capped = true;
            Assert.That(await StarAsync(http), Is.Null);

            gear.Unplug(true);
            var refused = await PutAsync(http, "camera/0/startexposure", ("Duration", "1"), ("Light", "true"));
            Assert.That(refused.GetProperty("ErrorNumber").GetInt32(), Is.EqualTo(1031), "not connected");
        }

        [Test]
        public async Task FakeGuidedGear_records_which_exposures_ran_to_their_end() {
            using var gear = new FakeGuidedGear();
            using var http = new HttpClient { BaseAddress = new Uri($"http://127.0.0.1:{gear.Port}/api/v1/") };

            await PutAsync(http, "camera/1/startexposure", ("Duration", "60"), ("Light", "true"));
            await PutAsync(http, "camera/1/abortexposure");
            await PutAsync(http, "camera/1/startexposure", ("Duration", "0.01"), ("Light", "true"));
            await Task.Delay(50);

            Assert.That(gear.Exposures(FakeGuidedGear.MainCamera).Select(e => (e.Seconds, e.Aborted, e.Complete)),
                Is.EqualTo(new[] { (60.0, true, false), (0.01, false, true) }));
            Assert.That(gear.Exposures(FakeGuidedGear.GuideCamera), Is.Empty);
        }
    }
}
