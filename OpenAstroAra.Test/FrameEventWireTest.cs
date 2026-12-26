#region "copyright"

/*
    Copyright (c) 2026 Open Astro and the OpenAstro Ara contributors

    This file is part of OpenAstro Ara (forked from N.I.N.A.).

    This Source Code Form is subject to the terms of the Mozilla Public
    License, v. 2.0. If a copy of the MPL was not distributed with this
    file, You can obtain one at http://mozilla.org/MPL/2.0/.
*/

#endregion "copyright"

using Microsoft.Data.Sqlite;
using NUnit.Framework;
using OpenAstroAra.Server;
using OpenAstroAra.Server.Contracts;
using OpenAstroAra.Server.Contracts.WsEvents;
using OpenAstroAra.Server.Services;
using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Globalization;
using System.IO;
using System.Linq;
using System.Text;
using System.Text.Json;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Test {

    /// <summary>
    /// ADR 0014 — the three <c>frame.*</c> events leave the daemon as the same bytes as before their payloads had
    /// records. The <c>Old*</c> methods are the string templates the repository used until then; each test sends an
    /// event through the repository and compares the whole frame the WebSocket would send with the old one.
    /// </summary>
    [TestFixture]
    [Category("IO")] // a real SQLite catalog, and a real FITS for the preview
    public class FrameEventWireTest {

        private static readonly Guid Session = Guid.Parse("A1B2C3D4-0001-4000-8000-00000000000F");
        private static readonly Guid FrameId = Guid.Parse("0B9D3C0E-5A41-4C1E-9F0A-6D2F7C1A8E55");

        private static readonly string[] FrameEvents = { "frame.complete", "frame.analyzed", "frame.preview.variant.evicted" };

        private static readonly string[] FramePayloads = { "FrameCompletePayload", "FrameAnalyzedPayload", "FramePreviewVariantEvictedPayload" };

        private static readonly string[] PinnedPayloads = {
            "{\"frame_id\":\"0b9d3c0e-5a41-4c1e-9f0a-6d2f7c1a8e55\",\"session_id\":\"a1b2c3d4-0001-4000-8000-00000000000f\",\"frame_type\":\"light\",\"filter_name\":null}",
            "{\"frame_id\":\"0b9d3c0e-5a41-4c1e-9f0a-6d2f7c1a8e55\",\"hfr\":2.3457,\"star_count\":128}",
        };

        private string _dir = null!;
        private Recorder _ws = null!;
        private SqliteFrameRepository _repo = null!;

        private sealed class Recorder : IWsBroadcaster {
            private readonly List<(string Type, JsonElement Payload)> _events = new();
            public long CurrentSequence => 0;
            public (string Type, JsonElement Payload)[] Snapshot() { lock (_events) { return _events.ToArray(); } }
            public Task PublishAsync(WsEvent eventType, JsonElement payload, CancellationToken ct) {
                lock (_events) { _events.Add((eventType.Token, payload)); }
                return Task.CompletedTask;
            }
        }

        [SetUp]
        public async Task SetUp() {
            _dir = Path.Combine(Path.GetTempPath(), $"oara-frame-events-{Guid.NewGuid():N}");
            Directory.CreateDirectory(_dir);
            var db = new SqliteAraDatabase(_dir, logger: null);
            await db.InitializeAsync(CancellationToken.None);
            _ws = new Recorder();
            _repo = new SqliteFrameRepository(db, new InMemoryProfileStore(), _ws, captureRoots: () => new[] { _dir });
            await using var conn = db.OpenConnection();
            await using var cmd = conn.CreateCommand();
            cmd.CommandText = "INSERT INTO sessions (id, started_at) VALUES ($id, $t);";
            cmd.Parameters.AddWithValue("$id", Session.ToString());
            cmd.Parameters.AddWithValue("$t", DateTimeOffset.UnixEpoch.ToString("O", CultureInfo.InvariantCulture));
            await cmd.ExecuteNonQueryAsync(CancellationToken.None);
        }

        [TearDown]
        public void TearDown() {
            SqliteConnection.ClearAllPools();
            try { Directory.Delete(_dir, recursive: true); } catch (IOException) { } catch (UnauthorizedAccessException) { }
        }

        [System.Diagnostics.CodeAnalysis.SuppressMessage("Globalization", "CA1308:Normalize strings to uppercase",
            Justification = "As the old template did: the wire has frame types in lower case.")]
        private static string OldComplete(FrameDto frame) {
            var filter = frame.FilterName is null
                ? "null"
                : JsonSerializer.Serialize(frame.FilterName, AraJsonSerializerContext.Default.String);
            return $"{{\"frame_id\":\"{frame.Id:D}\",\"session_id\":\"{frame.SessionId:D}\",\"frame_type\":\"{frame.FrameType.ToString().ToLowerInvariant()}\",\"filter_name\":{filter}}}";
        }

        private static string OldAnalyzed(Guid frameId, double hfr, int starCount) {
            var rounded = hfr.ToString("0.####", CultureInfo.InvariantCulture);
            return $"{{\"frame_id\":\"{frameId:D}\",\"hfr\":{rounded},\"star_count\":{starCount}}}";
        }

        private static string OldEvicted(string fitsPath, string stretchId, string reason) {
            var path = fitsPath.Replace("\\", "\\\\", StringComparison.Ordinal).Replace("\"", "\\\"", StringComparison.Ordinal);
            return $"{{\"frame_path\":\"{path}\",\"stretch_id\":\"{stretchId}\",\"reason\":\"{reason}\"}}";
        }

        /// <summary>The bytes WebSocketEndpoints sends, with a fixed time and number.</summary>
        private static string Wire(string type, JsonElement payload) => Encoding.UTF8.GetString(JsonSerializer.SerializeToUtf8Bytes(
            new WsEventEnvelopeDto(type, DateTimeOffset.UnixEpoch, 7, payload), AraJsonSerializerContext.Default.WsEventEnvelopeDto));

        private static string Wire(string type, string oldPayload) {
            using var doc = JsonDocument.Parse(oldPayload);
            return Wire(type, doc.RootElement);
        }

        private string[] Sent() => _ws.Snapshot().Select(e => Wire(e.Type, e.Payload)).ToArray();

        [Test]
        public async Task Frame_complete_is_the_same_bytes_for_every_filter_name_and_frame_type() {
            var frames = new List<FrameDto>();
            foreach (var filter in new[] { null, "", "Ha", "7\" \\ <Ha> & O'III + 3nm", "Hα é \t\u2028 \U0001F52D" }) {
                frames.Add(Frame(Guid.NewGuid(), Path.Combine(_dir, "a.fits")) with { FilterName = filter });
            }
            foreach (var type in Enum.GetValues<FrameType>()) {
                frames.Add(Frame(Guid.NewGuid(), Path.Combine(_dir, "a.fits")) with { FrameType = type });
            }

            foreach (var frame in frames) { await _repo.InsertAsync(frame, CancellationToken.None); }

            Assert.That(Sent(), Is.EqualTo(frames.Select(f => Wire("frame.complete", OldComplete(f)))));
        }

        [Test]
        public async Task Frame_analyzed_is_the_same_bytes_for_every_hfr() {
            await _repo.InsertAsync(Frame(FrameId, Path.Combine(_dir, "a.fits")), CancellationToken.None);
            // Ties at the fifth decimal are where another way to round gives another last digit.
            var hfrs = new List<double> { 0, 2, 2.5, 100, 12345.6789, 0.0001, 0.00004, 0.00005, 1.00005, 2.00005, 2.34565, 1.99995, 9.99999, 2.3456789 };
            for (var i = 0; i < 400; i++) { hfrs.Add((i * 137 + 0.5) / 10000); }

            foreach (var hfr in hfrs) { await _repo.UpdateAnalysisAsync(FrameId, hfr, 128, CancellationToken.None); }

            Assert.That(Sent().Skip(1), Is.EqualTo(hfrs.Select(h => Wire("frame.analyzed", OldAnalyzed(FrameId, h, 128)))));
        }

        [Test]
        public async Task An_hfr_that_is_not_a_number_is_stored_and_sends_nothing() {
            await _repo.InsertAsync(Frame(FrameId, Path.Combine(_dir, "a.fits")), CancellationToken.None);

            await _repo.UpdateAnalysisAsync(FrameId, double.PositiveInfinity, 3, CancellationToken.None);

            Assert.That(_ws.Snapshot().Select(e => e.Type), Is.EqualTo(FrameEvents.Take(1)), "only the insert's own event");
            Assert.That((await _repo.GetAsync(FrameId, CancellationToken.None))!.StarCount, Is.EqualTo(3));
        }

        [Test]
        public async Task A_dropped_preview_is_the_same_bytes_for_a_path_with_quotes_and_accents() {
            // Windows allows no quote in a file name; its paths bring the backslashes.
            var fits = Path.Combine(_dir, OperatingSystem.IsWindows() ? "M31 é 'x'.fits" : "M31 é 'x' \"y\" \\z.fits");
            await _repo.InsertAsync(Frame(FrameId, fits), CancellationToken.None);
            var plain = Path.Combine(_dir, "plain.fits");
            using (var image = OpenAstroAra.Fits.FitsImage.Create(plain, 4, 4, OpenAstroAra.Fits.FitsBitDepth.UnsignedShort)) {
                image.WriteImageData(new ushort[16]);
                image.Complete();
            }
            File.Move(plain, fits);
            // Seven old variants: the render makes the eighth, and six are kept.
            var stem = Path.Combine(_dir, Path.GetFileNameWithoutExtension(fits));
            for (var i = 0; i < 7; i++) {
                var variant = i == 0 ? $"{stem}.preview.manual.0abc.jpg" : $"{stem}.preview.old{i}.jpg";
                await File.WriteAllTextAsync(variant, "x");
                File.SetLastAccessTimeUtc(variant, new DateTime(2026, 1, 1 + i, 0, 0, 0, DateTimeKind.Utc));
            }

            await _repo.GetPreviewAsync(FrameId, new FramePreviewRequestDto("linear", null, null, null, null, ApplyDebayer: false), CancellationToken.None);

            var wait = Stopwatch.StartNew(); // the event is sent after the preview is served
            while (_ws.Snapshot().Length < 3 && wait.Elapsed < TimeSpan.FromSeconds(10)) { await Task.Delay(10); }
            Assert.That(Sent().Skip(1), Is.EquivalentTo(new[] {
                Wire("frame.preview.variant.evicted", OldEvicted(fits, "manual", "lru_eviction")),
                Wire("frame.preview.variant.evicted", OldEvicted(fits, "old1", "lru_eviction")),
            }));
        }

        [Test]
        public async Task The_frame_payloads_are_these_bytes() {
            await _repo.InsertAsync(Frame(FrameId, Path.Combine(_dir, "a.fits")) with { FilterName = null }, CancellationToken.None);
            await _repo.UpdateAnalysisAsync(FrameId, 2.34567, 128, CancellationToken.None);

            Assert.That(_ws.Snapshot().Select(e => e.Payload.GetRawText()), Is.EqualTo(PinnedPayloads));
        }

        [Test]
        public void Every_frame_event_has_a_declared_payload_record() {
            Assert.That(FrameEvents.Select(t => WsEventCatalog.Payloads.GetValueOrDefault(t)?.Name), Is.EqualTo(FramePayloads));
        }

        private static FrameDto Frame(Guid id, string path) => new(
            Id: id, SessionId: Session, TargetName: "M31", FrameType: FrameType.Light, FilterName: "Ha",
            ExposureSeconds: 300, Gain: 100, Offset: 10, TemperatureC: -10.0, CapturedUtc: DateTimeOffset.UnixEpoch,
            FilePath: path, FileSizeBytes: 1000, Width: 4, Height: 4, BitDepth: 16, Hfr: null, StarCount: null,
            Eccentricity: null, GuidingRmsArcsec: null, SnrEstimate: null, QualityScore: null, Rating: 0,
            Tags: Array.Empty<string>(), FocuserPosition: null);
    }
}