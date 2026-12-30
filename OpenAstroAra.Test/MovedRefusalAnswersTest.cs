#region "copyright"

/*
    Copyright (c) 2026 Open Astro and the OpenAstro Ara contributors

    This file is part of OpenAstro Ara (forked from N.I.N.A.).

    This Source Code Form is subject to the terms of the Mozilla Public
    License, v. 2.0. If a copy of the MPL was not distributed with this
    file, You can obtain one at http://mozilla.org/MPL/2.0/.
*/

#endregion "copyright"

using Microsoft.AspNetCore.Http;
using Microsoft.Extensions.DependencyInjection;
using Moq;
using NUnit.Framework;
using OpenAstroAra.Sequencer.SequenceItem.Autofocus;
using OpenAstroAra.Server;
using OpenAstroAra.Server.Contracts;
using OpenAstroAra.Server.Endpoints;
using OpenAstroAra.Server.Services;
using System;
using System.IO;
using System.Text.Json;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Test {

    /// <summary>
    /// #1847 — sequence start, Take One and autofocus answered a refusal with a token as the problem's <c>title</c>, and the
    /// Bahtinov readout with no cause at all; so did the filter wheel, the camera connect and the cancel of a focus routine. Now the cause is the <c>reason</c> and the title is a human one (ADR 0022
    /// rule 3). Asserts the wire of the real endpoint bodies, through the one refusal handler.
    /// </summary>
    [TestFixture]
    public class MovedRefusalAnswersTest {

        private static readonly SequenceStartRequestDto Start =
            new(DryRun: false, StartFromInstructionIndex: null, ContinueOnRecoverableErrors: false);

        private static IBahtinovFocusService Readout(bool active) {
            var readout = new Mock<IBahtinovFocusService>();
            readout.SetupGet(r => r.IsActive).Returns(active);
            return readout.Object;
        }

        /// <summary>A camera whose storage drive is not there, or is there and full.</summary>
        private static CameraService Camera(bool full) {
            var store = new InMemoryProfileStore();
            store.PutStorageSettings(store.GetStorageSettings() with {
                SaveDirectory = full ? Path.GetTempPath() : "/media/openastroara",
                // ~1 EiB: every real volume reads critically full.
                MinFreeDiskWarnGb = 2_000_000,
                MinFreeDiskCriticalGb = 1_000_000,
            });
            store.PutSafetyPolicies(store.GetSafetyPolicies() with { OnDiskSpaceCritical = "abort" });
            return new CameraService(profileStore: store) { StoreMountedProbe = () => full ? null : false };
        }

        private static async Task<JsonElement> AnswerAsync(Func<Task<IResult>> endpoint) {
            var services = new ServiceCollection().AddLogging();
            services.ConfigureHttpJsonOptions(o => {
                o.SerializerOptions.TypeInfoResolverChain.Insert(0, AraJsonSerializerContext.Default);
                o.SerializerOptions.PropertyNamingPolicy = JsonNamingPolicy.SnakeCaseLower;
            });
            await using var provider = services.BuildServiceProvider();
            var http = new DefaultHttpContext { RequestServices = provider, Response = { Body = new MemoryStream() } };
            await RefusalHandler.Middleware(http, async h => await (await endpoint()).ExecuteAsync(h));
            Assert.That(http.Response.StatusCode, Is.EqualTo(StatusCodes.Status409Conflict));
            http.Response.Body.Position = 0;
            using var doc = await JsonDocument.ParseAsync(http.Response.Body);
            return doc.RootElement.Clone();
        }

        private static void AssertWire(JsonElement body, string reason, string title, string detail) {
            Assert.Multiple(() => {
                Assert.That(body.GetProperty("reason").GetString(), Is.EqualTo(reason));
                Assert.That(body.GetProperty("title").GetString(), Is.EqualTo(title), "a human title, never a token");
                Assert.That(body.GetProperty("detail").GetString(), Does.StartWith(detail), "the sentence an older app shows");
            });
        }

        [TestCase(false, "storage-unavailable", "The storage disk is missing", "No storage disk")]
        [TestCase(true, "storage-full", "The storage disk is full", "The storage disk is full")]
        public async Task A_run_start_and_Take_One_with_nowhere_to_save_answer_the_cause_with_a_human_title(bool full, string reason, string title, string detail) {
            using var camera = Camera(full);
            var start = await AnswerAsync(() => SequenceEndpoints.StartSequenceAsync(Guid.NewGuid(), Start, null,
                new Mock<ISequencerService>(MockBehavior.Strict).Object, Readout(active: false), camera, CancellationToken.None));
            var takeOne = await AnswerAsync(() => EquipmentEndpoints.StartExposureAsync(
                new ExposureRequestDto(1.0, Gain: null), null, camera, CancellationToken.None));

            AssertWire(start, reason, title, detail);
            AssertWire(takeOne, reason, title, detail);
            Assert.That(start.TryGetProperty("free_gb", out _), Is.EqualTo(full), "only a full disk says how much is free");
        }

        [Test]
        public async Task A_run_start_and_an_autofocus_through_the_mask_answer_the_cause_with_a_human_title() {
            var start = await AnswerAsync(() => SequenceEndpoints.StartSequenceAsync(Guid.NewGuid(), Start, null,
                new Mock<ISequencerService>(MockBehavior.Strict).Object, Readout(active: true), new Mock<ICameraService>().Object, CancellationToken.None));
            var autofocus = await AnswerAsync(() => Task.FromResult(EquipmentEndpoints.RunAutofocus(new Mock<IAutofocusExecutor>().Object,
                new Mock<IBatchJobService>(MockBehavior.Strict).Object, new InMemoryProfileStore(), new AutofocusRunTracker(), Readout(active: true))));

            AssertWire(start, "bahtinov-focus-active", "The Bahtinov focus readout is running", "The Bahtinov focus readout is running.");
            AssertWire(autofocus, "bahtinov-focus-active", "The Bahtinov focus readout is running", "The Bahtinov focus readout is running.");
        }

        [Test]
        public async Task A_Bahtinov_start_beside_another_routine_answers_the_cause_and_names_the_routine() {
            using var readout = new BahtinovFocusService(new Mock<IAnalysisFrameSource>().Object, () => null, () => new RunningRoutine("Live View", "live_view"));
            var start = await AnswerAsync(() => BahtinovFocusEndpoints.StartAsync(new BahtinovFocusStartRequestDto(), readout, offsets: null, CancellationToken.None));

            AssertWire(start, "another-routine-running", "Another routine is running", "the camera is busy: Live View is running");
            Assert.That(start.GetProperty("routine").GetString(), Is.EqualTo("live_view"));
        }

        /// <summary>A manual wheel with <paramref name="labels"/> behind the router, connected or not.</summary>
        private static async Task<JsonElement> ManualWheelAnswerAsync(string[] labels, bool connected, Func<FilterWheelRouter, Task<IResult>> endpoint) {
            var store = new InMemoryProfileStore();
            store.PutFilterWheelLabels(new FilterWheelLabelsDto(labels));
            using var alpaca = new FilterWheelService();
            using var manual = new ManualFilterWheelService(profileStore: store);
            using var router = new FilterWheelRouter(alpaca, manual);
            await router.ConnectAsync(new ConnectRequestDto(ManualFilterWheelService.Descriptor), null, CancellationToken.None);
            if (!connected) {
                await router.DisconnectAsync(null, CancellationToken.None);
            }
            return await AnswerAsync(() => endpoint(router));
        }

        [TestCase(false, "filter-wheel-not-connected", "No filter wheel is connected", "filter wheel is not connected")]
        [TestCase(true, "manual-wheel-no-filters", "The manual filter wheel has no filters", "the manual filter wheel has no filters")]
        public async Task A_manual_wheel_that_is_away_or_has_no_filters_answers_the_cause_to_a_change_and_a_report(bool connected, string reason, string title, string detail) {
            string[] labels = connected ? ["", ""] : ["L", "Ha"];
            var change = await ManualWheelAnswerAsync(labels, connected,
                router => EquipmentEndpoints.CommandWithValueAsync(() => router.ChangeFilterAsync(new FilterChangeRequestDto(0), null, CancellationToken.None)));
            var report = await ManualWheelAnswerAsync(labels, connected,
                router => EquipmentEndpoints.ReportFilterInstalledAsync(new FilterInstalledRequestDto(0), router, CancellationToken.None));

            AssertWire(change, reason, title, detail);
            AssertWire(report, reason, title, detail);
        }

        [Test]
        public async Task The_guiders_own_camera_as_the_main_camera_answers_the_cause_and_is_not_connected_unless_forced() {
            var store = new InMemoryProfileStore();
            store.PutPhd2Settings(store.GetPhd2Settings() with { GuiderCamera = "Alpaca Camera [rig.example:6800/1]" });
            var guider = new Mock<IGuiderService>();
            guider.Setup(g => g.GetAsync(It.IsAny<CancellationToken>()))
                .ReturnsAsync(new GuiderDto("phd2", "PHD2", EquipmentConnectionState.Connected, new GuiderStateDto("stopped", null, null, null, null)));
            var camera = new Mock<ICameraService>();
            var request = new ConnectRequestDto(new DiscoveredDeviceDto("cam-1", "Mini", DeviceType.Camera, "rig.example", "rig.example", 6800, 1, false));
            Task<IResult> Connect(bool? force) => EquipmentEndpoints.ConnectCameraAsync(request, null, force, camera.Object,
                new Mock<IEquipmentSelectionStore>().Object, guider.Object, store, CancellationToken.None);

            AssertWire(await AnswerAsync(() => Connect(force: null)), "guide-camera-in-use", "The guider is using that camera", "'Mini' is the guider's camera");
            camera.Verify(c => c.ConnectAsync(It.IsAny<ConnectRequestDto>(), It.IsAny<string?>(), It.IsAny<CancellationToken>()), Times.Never);

            await Connect(force: true);
            camera.Verify(c => c.ConnectAsync(It.IsAny<ConnectRequestDto>(), It.IsAny<string?>(), It.IsAny<CancellationToken>()), Times.Once);
        }
    }
}
