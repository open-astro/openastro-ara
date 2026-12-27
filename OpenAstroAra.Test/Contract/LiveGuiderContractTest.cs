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
using NUnit.Framework.Interfaces;
using OpenAstroAra.Sequencer;
using OpenAstroAra.Sequencer.Container;
using OpenAstroAra.Sequencer.SequenceItem;
using OpenAstroAra.Sequencer.SequenceItem.Guider;
using OpenAstroAra.Sequencer.SequenceItem.Imaging;
using OpenAstroAra.Sequencer.Serialization;
using OpenAstroAra.Server.Services;
using OpenAstroAra.TestHarness.Polling;
using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.Linq;
using System.Net;
using System.Net.Http;
using System.Net.Http.Json;
using System.Text.Json;
using System.Text.Json.Nodes;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Test.Contract {

    /// <summary>#1134 — Ara against the real guider program (openastro-guider), driven only through Ara's own HTTP API.
    /// The program runs in a home folder and on ports of its own (<see cref="GuiderProcess"/>); its guide camera and mount,
    /// and Ara's main camera, are simulated (<see cref="FakeGuidedGear"/>). It is calibrated and guides for real, on
    /// simulated stars, so this proves the two programs together and nothing about a sky, a mount or systemd.
    /// Skipped unless <see cref="GuiderProcess.BinVar"/> names the program (docs/RUNNING.md).</summary>
    [TestFixture]
    [Category("Contract")]
    [NonParallelizable] // BuildApp sets process-wide state (profile dir, Serilog, Notifier)
    public class LiveGuiderContractTest {
        private const string GuiderApi = "/api/v1/equipment/guider";
        private const string LostTitle = "Guiding lost — sequence paused";
        private const string RestoredTitle = "Guiding restored — sequence resumed";
        private const double FrameSeconds = 8;

        private readonly string frames = Path.Combine(Path.GetTempPath(), $"oara-live-guider-frames-{Guid.NewGuid():N}");
        private GuiderProcess? guider;
        private FakeGuidedGear? gear;
        private AraHost? ara;
        private HttpClient http = null!;
        private Guid run;               // the run of this test, empty when it has none
        private DateTimeOffset testBegan;

        [OneTimeSetUp]
        public async Task StartGuiderAndAra() {
            guider = GuiderProcess.FromEnvironment(Environment.GetEnvironmentVariable);
            if (guider is null) {
                Assert.Ignore($"no guider program named in {GuiderProcess.BinVar}");
            }
            gear = new FakeGuidedGear();
            await guider.StartAndWaitAsync();
            Directory.CreateDirectory(frames);
            ara = new AraHost(guider);
            http = ara.CreateClient();
            var profile = ara.Services.GetRequiredService<IProfileStore>();
            profile.PutStorageSettings(profile.GetStorageSettings() with { SaveDirectory = frames, MinFreeDiskWarnGb = 2, MinFreeDiskCriticalGb = 1 });
            profile.PutPhd2Settings(profile.GetPhd2Settings() with {
                Host = GuiderProcess.Host,
                Port = guider.Port,
                GuiderCamera = $"Alpaca Camera [{GuiderProcess.Host}:{gear.Port}/{FakeGuidedGear.GuideCamera}]",
                GuiderCameraAlpacaUniqueId = "sim-guide-camera",
                GuiderMount = $"Alpaca Mount [{GuiderProcess.Host}:{gear.Port}/0]",
                GuiderAlpacaHost = GuiderProcess.Host,
                GuiderAlpacaPort = gear.Port,
                GuideFocalLength = FakeGuidedGear.GuideFocalLengthMm,
                GuidePixelSize = FakeGuidedGear.GuidePixelMicrons,
                GuideExposureMs = 500,
                GuideExposureMinMs = 500,
                GuideExposureMaxMs = 1000,
                SettleArcsec = 3,
                SettleTimeSec = 3,
                SettleTimeoutSec = 60,
            });
            await PostAsync("/api/v1/equipment/camera/connect", new {
                device = new {
                    unique_id = "sim-main-camera", name = "Simulated main camera", type = "camera", host_name = GuiderProcess.Host,
                    ip_address = GuiderProcess.Host, ip_port = gear.Port, alpaca_device_number = FakeGuidedGear.MainCamera, use_https = false,
                },
            });
            await UntilAsync(async () => Text(await GetAsync("/api/v1/equipment/camera"), "state") == "connected", 30, "the main camera to connect");
        }

        [OneTimeTearDown]
        public void StopAraAndGuider() {
            // Each on its own: whatever fails, the guider does not stay behind.
            try {
                http?.Dispose();
                ara?.Dispose();
            } finally {
                guider?.Dispose();
                gear?.Dispose();
                if (Directory.Exists(frames)) {
                    Directory.Delete(frames, recursive: true);
                }
            }
        }

        [SetUp]
        public async Task GuiderIsUpAndConnected() {
            testBegan = DateTimeOffset.UtcNow;
            run = Guid.Empty;
            guider!.ComesBack = true;
            gear!.Unplug(false);
            gear.Capped = false;
            await guider.StartAndWaitAsync();
            await ConnectAsync();
            await UntilAsync(async () => await GuidingAsync() == "stopped", 20, "the guider to be at rest");
        }

        [TearDown]
        public async Task EndTheRunAndStopGuiding() {
            if (TestContext.CurrentContext.Result.Outcome.Status == TestStatus.Failed) {
                await TestContext.Out.WriteLineAsync($"--- alerts ---{Environment.NewLine}{string.Join(Environment.NewLine, await AlertsAsync())}");
                await TestContext.Out.WriteLineAsync($"--- main camera ---{Environment.NewLine}{string.Join(Environment.NewLine, gear!.Exposures(FakeGuidedGear.MainCamera))}");
                await TestContext.Out.WriteLineAsync(guider!.LogTail());
            }
            if (run != Guid.Empty) {
                await http.PostAsync(new Uri($"/api/v1/sequences/{run}/abort", UriKind.Relative), null);
            }
            await http.PostAsync(new Uri($"{GuiderApi}/stop", UriKind.Relative), null);
        }

        // ── Ara's API ──

        private async Task<JsonElement> GetAsync(string path) {
            using var response = await http.GetAsync(new Uri(path, UriKind.Relative));
            if (response.StatusCode == HttpStatusCode.NotFound) {
                return default;
            }
            var body = await response.Content.ReadAsStringAsync();
            Assert.That(response.IsSuccessStatusCode, Is.True, $"GET {path}: {(int)response.StatusCode} {body}");
            using var doc = JsonDocument.Parse(body);
            return doc.RootElement.Clone();
        }

        private async Task<JsonElement> PostAsync(string path, object? body = null) {
            using var content = body is null ? null : JsonContent.Create(body);
            using var response = await http.PostAsync(new Uri(path, UriKind.Relative), content);
            var answer = await response.Content.ReadAsStringAsync();
            Assert.That(response.IsSuccessStatusCode, Is.True, $"POST {path}: {(int)response.StatusCode} {answer}");
            if (answer.Length == 0) {
                return default;
            }
            using var doc = JsonDocument.Parse(answer);
            return doc.RootElement.Clone();
        }

        private static string? Text(JsonElement element, params string[] names) {
            foreach (var name in names) {
                if (element.ValueKind != JsonValueKind.Object || !element.TryGetProperty(name, out element)) {
                    return null;
                }
            }
            return element.ValueKind == JsonValueKind.Null ? null : element.ToString();
        }

        private static Task UntilAsync(Func<Task<bool>> reached, int seconds, string what) =>
            Poll.UntilAsync(reached, TimeSpan.FromSeconds(seconds), what, cancellationToken: TestContext.CurrentContext.CancellationToken);

        private async Task<string?> LinkAsync() => Text(await GetAsync(GuiderApi), "state");

        private async Task<string?> GuidingAsync() => Text(await GetAsync(GuiderApi), "runtime", "state");

        private async Task<string?> RunStateAsync() => Text(await GetAsync($"/api/v1/sequences/{run}/state"), "state");

        private async Task ConnectAsync() {
            if (await LinkAsync() != "connected") {
                await PostAsync($"{GuiderApi}/connect", new { host = GuiderProcess.Host, port = guider!.Port });
            }
            await UntilAsync(async () => await LinkAsync() == "connected", 40, "Ara to connect to the guider");
        }

        // From a cold guider: loop, find a star, calibrate (the first test that guides), guide.
        private async Task GuideAsync() {
            await PostAsync($"{GuiderApi}/start");
            await GuidingIsSettledAsync(120);
        }

        // "guiding" for 2 s on end: the guider says "guiding" for a moment before the first "settling".
        private async Task GuidingIsSettledAsync(int seconds) {
            var since = Stopwatch.StartNew();
            await UntilAsync(async () => {
                if (await GuidingAsync() != "guiding") {
                    since.Restart();
                }
                return since.Elapsed > TimeSpan.FromSeconds(2);
            }, seconds, "the guider to guide and to settle");
        }

        // What Ara told the person since this test began, oldest first.
        private async Task<IReadOnlyList<string>> AlertsAsync() {
            var page = await GetAsync("/api/v1/notifications?limit=100");
            var items = page.ValueKind == JsonValueKind.Array ? page : page.GetProperty("items");
            return items.EnumerateArray()
                .Where(n => n.GetProperty("posted_utc").GetDateTimeOffset() >= testBegan)
                .OrderBy(n => n.GetProperty("posted_utc").GetDateTimeOffset())
                .Select(n => $"{Text(n, "title")} | {Text(n, "message")}").ToArray();
        }

        private async Task<bool> ToldAsync(string title) => (await AlertsAsync()).Any(a => a.StartsWith(title + " | ", StringComparison.Ordinal));

        // A plan as the app stores one: start guiding, then the frames.
        private async Task StartPlanAsync(int frameCount) {
            var factory = ara!.Services.GetRequiredService<ISequencerFactory>();
            var root = new SequentialContainer { Name = "Guided plan" };
            root.Items.Add((ISequenceItem)factory.Items.OfType<StartGuiding>().First().Clone());
            for (var i = 0; i < frameCount; i++) {
                var frame = (TakeExposure)factory.Items.OfType<TakeExposure>().First().Clone();
                frame.ExposureTime = FrameSeconds;
                root.Items.Add(frame);
            }
            var body = JsonNode.Parse(new SequenceJsonConverter(factory).Serialize(root))!.AsObject();
            body["schemaVersion"] = SequenceSchemaValidator.SchemaVersion;
            var created = await PostAsync("/api/v1/sequences", new { name = "Guided plan", description = (string?)null, body, template_origin = (string?)null });
            run = created.GetProperty("id").GetGuid();
            await PostAsync($"/api/v1/sequences/{run}/start", new { dry_run = false, start_from_instruction_index = (int?)null, continue_on_recoverable_errors = false });
        }

        private SimulatedExposure[] MainFrames(int before) => gear!.Exposures(FakeGuidedGear.MainCamera).Skip(before).ToArray();

        private SimulatedExposure? RunningFrame(int before) => MainFrames(before).LastOrDefault(e => e is { Ended: null, Aborted: false });

        // Every complete frame had the guide camera taking frames through it, with no gap of more than 3 s.
        private void AssertGuidedThroughout(IEnumerable<SimulatedExposure> complete) {
            var guide = gear!.Exposures(FakeGuidedGear.GuideCamera).Where(e => e.Complete).Select(e => e.Ended!.Value).ToArray();
            foreach (var frame in complete) {
                var seen = guide.Where(t => t >= frame.Started && t <= frame.Ended).Prepend(frame.Started).Append(frame.Ended!.Value).ToArray();
                Assert.That(seen.Zip(seen.Skip(1), (a, b) => (b - a).TotalSeconds).Max(), Is.LessThan(3), $"guide frames all through {frame}");
            }
        }

        // ── The cases ──

        [Test]
        [CancelAfter(60_000)]
        public async Task Ara_connects_to_the_guider_and_shows_its_gear() {
            Assert.That(await GuidingAsync(), Is.EqualTo("stopped"));
            Assert.That(Text(await GetAsync($"{GuiderApi}/live"), "connected"), Is.EqualTo("True"));
            var choices = await GetAsync($"{GuiderApi}/choices");
            Assert.That(choices.GetProperty("choices").GetProperty("cameras").EnumerateArray().Select(c => c.GetString()),
                Has.Some.Contains($"{gear!.Port}/{FakeGuidedGear.GuideCamera}"), "the guider has the camera that Ara's profile names");
            Assert.That(await AlertsAsync(), Is.Empty);
        }

        [Test]
        [CancelAfter(180_000)]
        public async Task A_dark_library_is_built_and_loaded() {
            gear!.Capped = true;
            await PostAsync($"{GuiderApi}/darklibrary/build", new { frame_count = 2, min_exposure_ms = 500, max_exposure_ms = 1000, clear_existing = true, load_after = true });
            await UntilAsync(async () => Text(await GetAsync($"{GuiderApi}/darklibrary/status"), "status", "dark_library_loaded") == "True", 150, "the dark library to be loaded");
            var status = (await GetAsync($"{GuiderApi}/darklibrary/status")).GetProperty("status");
            Assert.That(status.GetProperty("dark_library_compatible").GetBoolean(), Is.True);
            Assert.That(status.GetProperty("dark_count_loaded").GetInt32(), Is.GreaterThanOrEqualTo(2));
            Assert.That(status.GetProperty("dark_min_exposure_seconds_loaded").GetDouble(), Is.EqualTo(0.5).Within(0.01));
        }

        [Test]
        [CancelAfter(240_000)]
        public async Task It_loops_finds_a_star_calibrates_and_guides() {
            await PostAsync($"{GuiderApi}/live/calibration/clear"); // an earlier test may have calibrated
            await PostAsync($"{GuiderApi}/live/loop");
            // "star_selected" when an earlier test left its star chosen.
            await UntilAsync(async () => await GuidingAsync() is "looping" or "star_selected", 30, "the guider to loop");
            var star = await PostAsync($"{GuiderApi}/live/find_star");
            Assert.That(star.GetProperty("x").GetDouble(), Is.InRange(1, 639));
            Assert.That((await GetAsync($"{GuiderApi}/live")).GetProperty("has_frame").GetBoolean(), Is.True);
            Assert.That(Text(await GetAsync($"{GuiderApi}/live/calibration"), "data", "calibrated"), Is.Not.EqualTo("True"), "no calibration yet");

            await GuideAsync();

            var calibration = await GetAsync($"{GuiderApi}/live/calibration");
            Assert.That(Text(calibration, "data", "calibrated"), Is.EqualTo("True"), calibration.ToString());
            Assert.That(Text(calibration, "verdict"), Is.EqualTo("good"), calibration.ToString());
            var pulses = gear!.Pulses;
            await UntilAsync(async () => Text(await GetAsync(GuiderApi), "runtime", "rms_total_arcsec") is not null && gear.Pulses > pulses, 40, "guide corrections and their RMS");
            Assert.That((await GetAsync(GuiderApi)).GetProperty("runtime").GetProperty("rms_total_arcsec").GetDouble(), Is.LessThan(2));
        }

        [Test]
        [CancelAfter(240_000)]
        public async Task A_dither_moves_the_star_and_guiding_settles_again() {
            await GuideAsync();
            var before = await GetAsync($"{GuiderApi}/live");
            await PostAsync($"{GuiderApi}/dither?pixels=4");
            await UntilAsync(async () => {
                var live = await GetAsync($"{GuiderApi}/live");
                return Math.Abs(live.GetProperty("lock_x").GetDouble() - before.GetProperty("lock_x").GetDouble())
                    + Math.Abs(live.GetProperty("lock_y").GetDouble() - before.GetProperty("lock_y").GetDouble()) > 0.2;
            }, 20, "the lock position to move");
            await GuidingIsSettledAsync(40);
            Assert.That(await AlertsAsync(), Is.Empty);
        }

        [Test]
        [CancelAfter(240_000)]
        public async Task The_guide_exposure_can_be_changed_while_it_guides() {
            await GuideAsync();
            Assert.That(gear!.Exposures(FakeGuidedGear.GuideCamera)[^1].Seconds, Is.EqualTo(0.5).Within(0.01));
            var profile = ara!.Services.GetRequiredService<IProfileStore>();
            try {
                profile.PutPhd2Settings(profile.GetPhd2Settings() with { GuideExposureMs = 1000 });
                await PostAsync($"{GuiderApi}/profile/push?scope=tuning");
                await UntilAsync(() => Task.FromResult(gear.Exposures(FakeGuidedGear.GuideCamera)[^1].Seconds is > 0.99 and < 1.01), 20, "guide exposures of 1 s");
                await Task.Delay(TimeSpan.FromSeconds(5));
                Assert.That(await GuidingAsync(), Is.EqualTo("guiding"), "guiding goes on through the change");
            } finally {
                profile.PutPhd2Settings(profile.GetPhd2Settings() with { GuideExposureMs = 500 });
                await PostAsync($"{GuiderApi}/profile/push?scope=tuning");
            }
        }

        [TestCase(true, TestName = "{m}(killed)")]
        [TestCase(false, TestName = "{m}(stopped_cleanly)")]
        [CancelAfter(300_000)]
        public async Task A_guider_lost_in_a_frame_pauses_the_run_and_comes_back_and_the_frame_is_taken_again(bool killed) {
            const int planned = 3;
            var before = gear!.Exposures(FakeGuidedGear.MainCamera).Count;
            var asked = guider!.Asked;
            await StartPlanAsync(planned);
            await UntilAsync(() => Task.FromResult(MainFrames(before).Length == 2 && RunningFrame(before) is not null), 150, "the second frame to start");
            await Task.Delay(TimeSpan.FromSeconds(2));

            if (killed) {
                await guider.KillAsync();
            } else {
                Assert.That(await guider.StopAsync(), Is.Zero, "the guider ends cleanly on SIGTERM");
            }

            await UntilAsync(async () => await RunStateAsync() == "paused", 15, "the run to pause");
            await UntilAsync(() => ToldAsync(LostTitle), 10, "the person to be told");
            Assert.That(MainFrames(before), Has.Length.EqualTo(2));
            Assert.That(MainFrames(before)[1].Aborted, Is.True, "the frame in progress is stopped, not finished unguided");

            await UntilAsync(async () => await RunStateAsync() == "running", 150, "the run to go on");
            Assert.That(await GuidingAsync(), Is.EqualTo("guiding"), "the run goes on only when it is guided");
            Assert.That(guider.Asked - asked, killed ? Is.Zero : Is.GreaterThan(0), "a killed guider comes back by itself; Ara starts one that was stopped");

            await UntilAsync(async () => await RunStateAsync() == "completed", 90, "the run to end");
            await UntilAsync(() => ToldAsync(RestoredTitle), 10, "the person to be told that guiding is back");
            var complete = MainFrames(before).Where(e => e.Complete).ToArray();
            Assert.That(complete, Has.Length.EqualTo(planned), "every planned frame, the stopped one taken again");
            AssertGuidedThroughout(complete);
            Assert.That(Text(await GetAsync($"/api/v1/sequences/{run}/state"), "frames_captured"), Is.EqualTo("3"), "the stopped frame is not counted");
        }

        [Test]
        [CancelAfter(400_000)]
        public async Task With_a_guider_that_stays_away_the_run_waits_and_goes_on_guided_once_the_user_connects_and_resumes() {
            const int planned = 2;
            var before = gear!.Exposures(FakeGuidedGear.MainCamera).Count;
            await StartPlanAsync(planned);
            await UntilAsync(() => Task.FromResult(RunningFrame(before) is not null), 150, "the first frame to start");

            guider!.ComesBack = false;
            await guider.KillAsync();
            await UntilAsync(async () => await RunStateAsync() == "paused", 15, "the run to pause");
            var frameCount = MainFrames(before).Length;
            await Task.Delay(TimeSpan.FromSeconds(20));
            Assert.That(await RunStateAsync(), Is.EqualTo("paused"));
            Assert.That(MainFrames(before), Has.Length.EqualTo(frameCount), "no unguided frame");

            guider.ComesBack = true; // the person starts it, connects it in Ara and presses Resume
            await guider.StartAndWaitAsync();
            await ConnectAsync();
            await PostAsync($"/api/v1/sequences/{run}/resume");
            await UntilAsync(async () => await RunStateAsync() == "completed", 200, "the run to end");
            var complete = MainFrames(before).Where(e => e.Complete).ToArray();
            Assert.That(complete, Has.Length.EqualTo(planned));
            AssertGuidedThroughout(complete);
        }

        [Test]
        [CancelAfter(300_000)]
        public async Task A_guide_camera_unplugged_in_a_frame_pauses_the_run_and_the_frame_is_taken_again() {
            const int planned = 2;
            var before = gear!.Exposures(FakeGuidedGear.MainCamera).Count;
            await StartPlanAsync(planned);
            await UntilAsync(() => Task.FromResult(RunningFrame(before) is not null), 150, "the first frame to start");

            gear.Unplug(true);
            await UntilAsync(async () => await RunStateAsync() == "paused", 60, "the run to pause");
            await UntilAsync(() => ToldAsync("Guide camera dropped — sequence paused"), 10, "the person to be told");
            Assert.That(MainFrames(before)[0].Aborted, Is.True, "the frame in progress is stopped, not finished unguided");
            await Task.Delay(TimeSpan.FromSeconds(5));
            gear.Unplug(false);

            await UntilAsync(async () => await RunStateAsync() == "completed", 200, "the run to go on and end");
            var complete = MainFrames(before).Where(e => e.Complete).ToArray();
            Assert.That(complete, Has.Length.EqualTo(planned), "every planned frame, the stopped one taken again");
            AssertGuidedThroughout(complete);
            Assert.That(await ToldAsync("Guide camera back — sequence resumed"), Is.True);
        }
    }
}
