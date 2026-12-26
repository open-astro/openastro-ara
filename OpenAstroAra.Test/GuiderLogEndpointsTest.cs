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
using Microsoft.AspNetCore.Hosting;
using Microsoft.Extensions.DependencyInjection;
using NUnit.Framework;
using OpenAstroAra.Server.Endpoints;
using OpenAstroAra.Server.Services;
using System;
using System.IO;
using System.IO.Compression;
using System.Linq;
using System.Net;
using System.Net.Http;
using System.Net.Http.Json;
using System.Text.Json;
using System.Threading.Tasks;

namespace OpenAstroAra.Test {

    /// <summary>#1874 — <c>/equipment/guider/logs</c> through real HTTP: the list, one log with and without gzip,
    /// and names that lead nowhere.</summary>
    [TestFixture]
    [Category("IO")] // #1265 — loopback HTTP: not part of the quick unit run
    public class GuiderLogEndpointsTest {

        private const string Log = "PHD2_GuideLog_2026-10-04_003122.txt";
        private const string Logs = "/api/v1/equipment/guider/logs";
        private static readonly string Text = string.Concat(Enumerable.Repeat("1,8.408,\"Mount\",5.061,-4.064\n", 2000));

        private string _root = null!;
        private string _dir = null!;
        private WebApplication _app = null!;
        private HttpClient _http = null!;

        [SetUp]
        public async Task SetUp() {
            _root = Path.Combine(Path.GetTempPath(), "ara-guide-logs-" + Path.GetRandomFileName());
            _dir = Path.Combine(_root, "PHD2");
            Directory.CreateDirectory(_dir);
            await File.WriteAllTextAsync(Path.Combine(_dir, Log), Text).ConfigureAwait(false);
            await File.WriteAllTextAsync(Path.Combine(_root, "secret.txt"), "secret").ConfigureAwait(false);
            var builder = WebApplication.CreateSlimBuilder();
            builder.WebHost.UseUrls("http://127.0.0.1:0");
            builder.Services.AddSingleton(new GuiderLogService(_dir));
            _app = builder.Build();
            _app.MapGuiderLogEndpoints();
            await _app.StartAsync().ConfigureAwait(false);
            // A plain client unpacks nothing: the tests see the answer as it is on the wire.
            _http = new HttpClient { BaseAddress = new Uri(_app.Urls.First()) };
        }

        [TearDown]
        public async Task TearDown() {
            _http.Dispose();
            await _app.DisposeAsync().ConfigureAwait(false);
            if (!OperatingSystem.IsWindows()) {
                File.SetUnixFileMode(_dir, UnixFileMode.UserRead | UnixFileMode.UserWrite | UnixFileMode.UserExecute);
            }
            Directory.Delete(_root, recursive: true);
        }

        private async Task<HttpResponseMessage> GetAsync(string path, string? encoding = null) {
            using var request = new HttpRequestMessage(HttpMethod.Get, new Uri(path, UriKind.Relative));
            if (encoding is not null) {
                request.Headers.TryAddWithoutValidation("Accept-Encoding", encoding);
            }
            return await _http.SendAsync(request).ConfigureAwait(false);
        }

        [Test]
        public async Task The_list_names_each_log_with_its_size() {
            using var response = await GetAsync(Logs).ConfigureAwait(false);

            Assert.That(response.StatusCode, Is.EqualTo(HttpStatusCode.OK));
            var logs = await response.Content.ReadFromJsonAsync<JsonElement>().ConfigureAwait(false);
            Assert.That(logs.GetArrayLength(), Is.EqualTo(1));
            Assert.That(logs[0].GetProperty("name").GetString(), Is.EqualTo(Log));
            Assert.That(logs[0].GetProperty("sizeBytes").GetInt64(), Is.EqualTo(Text.Length));
        }

        [TestCase("gzip, deflate")]
        [TestCase("br;q=1.0, gzip;q=0.5")]
        public async Task A_log_is_packed_for_a_client_that_takes_gzip(string encoding) {
            using var response = await GetAsync(Logs + "/" + Log, encoding).ConfigureAwait(false);

            Assert.That(response.StatusCode, Is.EqualTo(HttpStatusCode.OK));
            Assert.That(response.Content.Headers.ContentEncoding, Does.Contain("gzip"));
            var packed = await response.Content.ReadAsByteArrayAsync().ConfigureAwait(false);
            Assert.That(packed, Has.Length.LessThan(Text.Length / 4));
            await using var zip = new GZipStream(new MemoryStream(packed), CompressionMode.Decompress);
            using var reader = new StreamReader(zip);
            Assert.That(await reader.ReadToEndAsync().ConfigureAwait(false), Is.EqualTo(Text));
        }

        [TestCase(null)]
        [TestCase("gzip;q=0, br")]
        public async Task A_log_is_plain_text_for_any_other_client(string? encoding) {
            using var response = await GetAsync(Logs + "/" + Log, encoding).ConfigureAwait(false);

            Assert.That(response.StatusCode, Is.EqualTo(HttpStatusCode.OK));
            Assert.That(response.Content.Headers.ContentEncoding, Is.Empty);
            Assert.That(response.Content.Headers.ContentType?.MediaType, Is.EqualTo("text/plain"));
            Assert.That(await response.Content.ReadAsStringAsync().ConfigureAwait(false), Is.EqualTo(Text));
        }

        [TestCase("PHD2_GuideLog_2026-01-01_000000.txt")]
        [TestCase("..%2Fsecret.txt")]
        [TestCase("..%5Csecret.txt")]
        [TestCase("%2Fetc%2Fpasswd")]
        [TestCase("../secret.txt")]
        public async Task A_name_that_is_not_listed_is_not_found(string name) {
            using var response = await GetAsync(Logs + "/" + name).ConfigureAwait(false);

            Assert.That(response.StatusCode, Is.EqualTo(HttpStatusCode.NotFound));
            Assert.That(await response.Content.ReadAsStringAsync().ConfigureAwait(false), Does.Not.Contain("secret"));
        }

        [Test]
        [Platform(Exclude = "Win")]
        public async Task A_folder_that_cannot_be_read_says_so() {
            if (Environment.UserName == "root") {
                Assert.Ignore("root reads every folder");
            }
            File.SetUnixFileMode(_dir, UnixFileMode.None);

            foreach (var path in new[] { Logs, Logs + "/" + Log }) {
                using var response = await GetAsync(path).ConfigureAwait(false);

                Assert.That(response.StatusCode, Is.EqualTo(HttpStatusCode.InternalServerError), path);
                var problem = await response.Content.ReadFromJsonAsync<JsonElement>().ConfigureAwait(false);
                Assert.That(problem.GetProperty("type").GetString(), Is.EqualTo("https://openastro.net/errors/guide-logs-unreadable"));
            }
        }
    }
}
