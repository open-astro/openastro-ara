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
using OpenAstroAra.Fits;
using OpenAstroAra.Server.Contracts;
using OpenAstroAra.Server.Services;
using OpenAstroAra.TestHarness.Guider;
using System;
using System.Collections.Concurrent;
using System.IO;
using System.Text.Json.Nodes;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Test {

    /// <summary>The two test frames of a guide dark build (#2318), over a guider link: the guider's noise reduction spreads
    /// each hot pixel into the shape of a star, so it is off for them, and the person's choice is back after them.</summary>
    [TestFixture]
    [Category("IO")] // #1265: a loopback socket
    public class GuideDarksTestFramesTest {

        private static readonly string[] OffTwoFramesBack = { "None", "capture", "capture", "3x3 Median" };
        private static readonly string[] OffOneFrameBack = { "None", "capture", "3x3 Median" };
        private static readonly string[] BackAtTheThirdTry = { "None", "capture", "capture", "3x3 Median", "3x3 Median", "3x3 Median" };
        private static readonly string[] SavedMeanwhile = { "None", "capture", "capture", "2x2 Mean" };
        private static readonly string[] TwoFrames = { "capture", "capture" };

        private readonly ConcurrentQueue<string> _calls = new();
        private readonly InMemoryProfileStore _store = new();
        private JsonNode? _noiseReduction;
        private string _frames = "good";
        private int _refuseBack;

        [Test]
        public async Task The_guiders_noise_reduction_is_off_for_the_test_frames_and_back_after_them() {
            _noiseReduction = "3x3 Median";
            var frames = await TakeAsync().ConfigureAwait(false);

            Assert.That(_calls, Is.EqualTo(OffTwoFramesBack));
            Assert.That((frames.Width, frames.Height, frames.EightBit), Is.EqualTo((4, 2, true)));
        }

        [TestCase("bad")]
        [TestCase("stop")]
        public async Task It_is_back_after_a_frame_that_failed_and_after_a_stop(string frames) {
            _noiseReduction = "3x3 Median";
            _frames = frames;

            await Assert.ThatAsync(TakeAsync, Throws.InstanceOf(frames == "stop" ? typeof(OperationCanceledException) : typeof(InvalidOperationException)))
                .ConfigureAwait(false);

            Assert.That(_calls, Is.EqualTo(OffOneFrameBack));
        }

        [Test]
        public async Task A_guider_that_does_not_take_it_back_at_once_is_asked_again() {
            _noiseReduction = "3x3 Median";
            _refuseBack = 2;
            await TakeAsync().ConfigureAwait(false);

            Assert.That(_calls, Is.EqualTo(BackAtTheThirdTry));
        }

        [Test]
        public async Task The_choice_saved_in_the_profile_is_the_one_that_comes_back() {
            _noiseReduction = "3x3 Median";
            _store.PutGuiderAdvancedSettings(new GuiderAdvancedSettingsDto(NoiseReduction: "2x2 Mean"));
            await TakeAsync().ConfigureAwait(false);

            Assert.That(_calls, Is.EqualTo(SavedMeanwhile));
        }

        [TestCase("None")]
        [TestCase(null)]
        public async Task A_guider_with_no_filter_or_that_does_not_say_is_left_alone(string? noiseReduction) {
            _noiseReduction = noiseReduction;
            await TakeAsync().ConfigureAwait(false);

            Assert.That(_calls, Is.EqualTo(TwoFrames));
        }

        [TestCase(8, true)]
        [TestCase(16, false)]
        [TestCase(null, false)]
        public void The_frame_says_whether_the_camera_sends_8_bits(int? bits, bool expected) {
            var path = Path.Combine(Path.GetTempPath(), "ara-guide-darks-test-" + Guid.NewGuid().ToString("N") + ".fits");
            try {
                using (var fits = FitsImage.Create(path, 4, 2, FitsBitDepth.UnsignedShort)) {
                    fits.WriteImageData(new ushort[8]);
                    if (bits is { } b) {
                        fits.SetHeader("CAMBPP", b, "Camera resolution, bits per pixel");
                    }
                    fits.Complete();
                }
                Assert.That(new CfitsioGuideFrameDecoder().IsEightBit(path), Is.EqualTo(expected));
            } finally {
                File.Delete(path);
            }
        }

        [SetUp]
        public void SetUp() {
            _calls.Clear();
            _store.PutGuiderAdvancedSettings(new GuiderAdvancedSettingsDto());
            _frames = "good";
            _refuseBack = 0;
        }

        private async Task<GuideDarksTestFrames> TakeAsync() {
            await using var fake = FakeGuider.Start();
            fake.SetOnConnectEvents(PhdEvents.Version(subver: "openastroara-fake"), PhdEvents.AppState("Stopped"));
            fake.OnRpc("get_pixel_scale", JsonValue.Create(1.5));
            fake.OnRpc("set_pa_session", req => new JsonObject { ["active"] = req["params"]?["active"]?.GetValue<bool>() ?? false });
            if (_noiseReduction is not null) {
                fake.OnRpc("get_noise_reduction", _ => _noiseReduction.DeepClone());
            }
            using var guider = new GuiderService(new HeadlessProfileService(),
                new GuiderRecoveryCoordinator(Mock.Of<IGuiderProcessSupervisor>(), Mock.Of<INotificationService>(),
                    Mock.Of<IDiagnosticsService>(), NullLogger<GuiderRecoveryCoordinator>.Instance),
                NullLogger<GuiderService>.Instance, Mock.Of<IGuiderProcessSupervisor>(), profileStore: _store) {
                NoiseReductionRetryDelay = TimeSpan.Zero,
            };
            await guider.ConnectAsync(new GuiderConnectRequestDto("127.0.0.1", fake.Port), idempotencyKey: null, CancellationToken.None).ConfigureAwait(false);
            using var limit = new CancellationTokenSource(TimeSpan.FromSeconds(20));
            while (!(guider.ConnectedGuiderOrNull()?.PixelScale > 0)) {
                await Task.Delay(20, limit.Token).ConfigureAwait(false);
            }
            using var stop = new CancellationTokenSource();
            fake.OnRpc("set_noise_reduction", req => {
                var method = req["params"]!["method"]!.GetValue<string>();
                _calls.Enqueue(method);
                return method != "None" && _refuseBack-- > 0 ? throw new InvalidOperationException("busy") : JsonValue.Create(0);
            });
            fake.OnRpc("capture_single_frame", req => {
                _calls.Enqueue("capture");
                if (_frames == "stop") {
                    stop.Cancel();
                }
                return JsonValue.Create(0);
            });
            var decoder = new Mock<IGuideFrameDecoder>();
            decoder.Setup(d => d.Decode(It.IsAny<string>())).Returns((new ushort[8], 4, 2));
            decoder.Setup(d => d.IsEightBit(It.IsAny<string>())).Returns(true);
            var rig = new GuideDarksRig(guider, Mock.Of<IPolarAlignFrameFetcher>(), decoder.Object, Mock.Of<IFlatDeviceService>(), _store);
            var taking = rig.LightSampleAsync(10, 20, stop.Token);
            // The end of the frame, said again and again: once could come before the guider's answer to the request.
            while (!taking.IsCompleted) {
                if (_frames != "stop" && !_calls.IsEmpty) {
                    await fake.BroadcastAsync(new JsonObject {
                        ["Event"] = "SingleFrameComplete", ["Timestamp"] = 0.0, ["Host"] = "g", ["Inst"] = 1,
                        ["Success"] = _frames == "good", ["Error"] = "no frame", ["Path"] = "/var/lib/openastro-guider/a.fit", ["Filename"] = "a.fit",
                    }).ConfigureAwait(false);
                }
                await Task.Delay(20, limit.Token).ConfigureAwait(false);
            }
            return await taking.ConfigureAwait(false);
        }
    }
}
