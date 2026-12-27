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
using Moq;
using NUnit.Framework;
using OpenAstroAra.Astrometry;
using OpenAstroAra.Core.Model;
using OpenAstroAra.Core.Model.Equipment;
using OpenAstroAra.Equipment.Equipment.MyCamera;
using OpenAstroAra.Equipment.Equipment.MyFilterWheel;
using OpenAstroAra.Equipment.Equipment.MyTelescope;
using OpenAstroAra.Equipment.Interfaces.Mediator;
using OpenAstroAra.Equipment.Model;
using OpenAstroAra.Image.Interfaces;
using OpenAstroAra.Sequencer.Container;
using OpenAstroAra.Server;
using OpenAstroAra.Server.Contracts;
using OpenAstroAra.Server.Endpoints;
using OpenAstroAra.Server.Services;
using System;
using System.Collections.Concurrent;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Net;
using System.Net.Http;
using System.Text;
using System.Text.Json;
using System.Text.Json.Nodes;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Test {

    /// <summary>
    /// What the client uploads for a NINA file is what this daemon stores, reads and runs.
    /// <c>fixtures/nina-import/</c> holds the client importer's own output for its NINA sample files; the client's
    /// <c>test/util/nina_import_upload_test.dart</c> holds the importer to the same files, so neither side can change
    /// its sequence format alone. Real Kestrel over loopback.
    /// </summary>
    [TestFixture]
    [Category("IO")] // loopback HTTP, like SequenceTemplateInstantiateEndpointTest
    public class NinaImportUploadTest {

        /// <summary>The nodes in each file that this daemon has no engine class for, by class or own name: the client warns
        /// about each of them.</summary>
        private static readonly Dictionary<string, string[]> Placeholders = new() {
            ["area_containers"] = [],
            ["connector_plugin"] = ["ReconnectOnDownloadFailure"],
            ["shared_values"] = [],
            ["smart_exposure"] = [],
            ["target_block"] = [],
            ["unsupported"] = ["ExampleInstruction", "Conditional", "", "LoopWhileExample"],
        };

        private static IEnumerable<string> Files => Placeholders.Keys;

        private string profileDir = null!;
        private FileSequenceService sequences = null!;
        private WebApplication app = null!;
        private HttpClient http = null!;

        [SetUp]
        public async Task StartHost() {
            profileDir = Path.Combine(Path.GetTempPath(), "ara-nina-up-" + Guid.NewGuid().ToString("N"));
            sequences = new FileSequenceService(profileDir);
            var builder = WebApplication.CreateSlimBuilder();
            builder.WebHost.UseUrls("http://127.0.0.1:0");
            builder.Services.ConfigureHttpJsonOptions(opts => {
                opts.SerializerOptions.TypeInfoResolverChain.Insert(0, AraJsonSerializerContext.Default);
                opts.SerializerOptions.PropertyNamingPolicy = JsonNamingPolicy.SnakeCaseLower;
            });
            builder.Services.AddSingleton<ISequenceService>(sequences);
            // The group maps every sequence route; endpoint construction needs each route's services resolvable.
            builder.Services.AddSingleton(Mock.Of<ISequenceTemplateService>());
            builder.Services.AddSingleton(Mock.Of<ISequencerService>());
            builder.Services.AddSingleton(Mock.Of<IBahtinovFocusService>());
            builder.Services.AddSingleton(Mock.Of<ICameraService>());
            builder.Services.AddSingleton(Mock.Of<IEquipmentIdentityReconciler>());
            builder.Services.AddSingleton(Mock.Of<ITelescopeService>());
            builder.Services.AddSingleton(Mock.Of<IAutoFlatsService>());
            builder.Services.AddSingleton(_ => new GuideDarksService(new FakeGuideDarksRig(), store: null));
            app = builder.Build();
            app.MapSequenceEndpoints();
            await app.StartAsync();
            http = new HttpClient { BaseAddress = new Uri(app.Urls.First()), Timeout = TimeSpan.FromMinutes(1) };
        }

        [TearDown]
        public async Task StopHost() {
            http.Dispose();
            await app.StopAsync();
            await app.DisposeAsync();
            Directory.Delete(profileDir, recursive: true);
        }

        private static string Uploaded(string file) =>
            File.ReadAllText(SequenceV2Spec.RepoFile($"OpenAstroAra.Test/fixtures/nina-import/{file}.json"));

        /// <summary>Sends <paramref name="body"/> as the client does; the id of the stored sequence.</summary>
        private async Task<Guid> UploadAsync(string body) {
            using var content = new StringContent($$"""{ "name": "Imported", "body": {{body}} }""", Encoding.UTF8, "application/json");
            using var created = await http.PostAsync(new Uri("/api/v1/sequences", UriKind.Relative), content);
            var answer = await created.Content.ReadAsStringAsync();
            Assert.That(created.StatusCode, Is.EqualTo(HttpStatusCode.Created), answer);
            using var doc = JsonDocument.Parse(answer);
            return doc.RootElement.GetProperty("id").GetGuid();
        }

        private static void RequireAstrometryNatives() {
            try {
                _ = new Coordinates(Angle.ByHours(6.0), Angle.ByDegree(45.0), Epoch.J2000).Transform(Epoch.JNOW);
            } catch (Exception e) when (e is DllNotFoundException or BadImageFormatException) {
                Assert.Ignore("SOFA/NOVAS natives not present/loadable — install a C compiler (cc) and build again; dotnet build stages them.");
            }
        }

        /// <summary>The names of the nodes under <paramref name="node"/> the engine could not build; what is inside one is
        /// skipped with it.</summary>
        private static IEnumerable<string> Unknown(object node) {
            if (node.GetType().Name.StartsWith("Unknown", StringComparison.Ordinal)) {
                yield return ((OpenAstroAra.Sequencer.ISequenceEntity)node).Name.Split(',')[0].Split('.')[^1];
                yield break;
            }
            var below = node switch {
                SequenceContainer c => c.Items.Concat<object>(c.Conditions).Concat(c.Triggers),
                OpenAstroAra.Sequencer.Trigger.SequenceTrigger t => t.TriggerRunner?.Items ?? [],
                _ => [],
            };
            foreach (var child in below) {
                foreach (var name in Unknown(child)) yield return name;
            }
        }

        [TestCaseSource(nameof(Files))]
        public async Task An_imported_NINA_file_is_stored_saved_again_and_read_by_the_engine(string file) {
            RequireAstrometryNatives();
            var id = await UploadAsync(Uploaded(file));

            using var saved = new StringContent($$"""{ "body": {{Uploaded(file)}} }""", Encoding.UTF8, "application/json");
            using var patched = await http.PatchAsync(new Uri($"/api/v1/sequences/{id}", UriKind.Relative), saved);
            Assert.That(patched.StatusCode, Is.EqualTo(HttpStatusCode.OK), "the editor's Save");

            var stored = await sequences.GetAsync(id, CancellationToken.None);
            var read = new SequenceBodyDeserializer(HeadlessSequencerFactory.WithDefaults()).TryDeserialize(stored!.Body, out var root, out var error);
            Assert.That(read, Is.True, error);
            Assert.That(root!.Items, Is.Not.Empty);
            Assert.That(Unknown(root), Is.EquivalentTo(Placeholders[file]));
        }

        [Test]
        public async Task An_imported_NINA_file_runs_from_its_start_area_to_its_end_area() {
            RequireAstrometryNatives();
            Assert.That(await RunAsync(Uploaded("area_containers")),
                Is.EqualTo("cool to -10, unpark, slew to 05:35:17 -05° 23' 28\", 60 s 1x1 LIGHT of M42, warm, park, Completed"));
        }

        [Test]
        public async Task An_imported_target_keeps_the_filters_and_binning_it_shared_with_a_target_the_user_deletes() {
            RequireAstrometryNatives();
            var body = JsonNode.Parse(Uploaded("shared_values"))!;
            const string second = "filter Ha, 240 s 2x2 LIGHT of M33, filter L, 30 s 1x1 LIGHT of M33, park, Completed";
            Assert.That(await RunAsync(body.ToJsonString()),
                Is.EqualTo("filter Ha, 300 s 2x2 LIGHT of M31, filter L, 60 s 1x1 LIGHT of M31, " + second));

            body["Items"]!["$values"]![1]!["Items"]!["$values"]!.AsArray().RemoveAt(0);
            Assert.That(await RunAsync(body.ToJsonString()), Is.EqualTo(second));
        }

        /// <summary>Uploads <paramref name="body"/> and runs it with simulated gear: what the gear was told, and how the run
        /// ended.</summary>
        private async Task<string> RunAsync(string body) {
            var done = new ConcurrentQueue<string>();
            var camera = new Mock<ICameraMediator>();
            camera.Setup(c => c.GetInfo()).Returns(new CameraInfo { Connected = true, CanSetTemperature = true });
            camera.Setup(c => c.StartCooling(It.IsAny<double>(), It.IsAny<CancellationToken>()))
                .Callback((double temperature, CancellationToken _) => done.Enqueue($"cool to {temperature}")).ReturnsAsync(true);
            camera.Setup(c => c.WarmCamera(It.IsAny<TimeSpan>(), It.IsAny<IProgress<ApplicationStatus>>(), It.IsAny<CancellationToken>()))
                .Callback(() => done.Enqueue("warm")).ReturnsAsync(true);
            var mount = new Mock<ITelescopeMediator>();
            mount.Setup(m => m.GetInfo()).Returns(new TelescopeInfo { Connected = true });
            mount.Setup(m => m.UnparkTelescope(It.IsAny<IProgress<ApplicationStatus>>(), It.IsAny<CancellationToken>()))
                .Callback(() => done.Enqueue("unpark")).ReturnsAsync(true);
            mount.Setup(m => m.SlewToCoordinatesAsync(It.IsAny<Coordinates>(), It.IsAny<MoveAsker>(), It.IsAny<CancellationToken>()))
                .Callback((Coordinates to, MoveAsker _, CancellationToken _) => done.Enqueue($"slew to {to.RAString} {to.DecString}")).ReturnsAsync(true);
            mount.Setup(m => m.ParkTelescope(It.IsAny<IProgress<ApplicationStatus>>(), It.IsAny<MoveAsker>(), It.IsAny<CancellationToken>()))
                .Callback(() => done.Enqueue("park")).ReturnsAsync(true);
            var wheel = new Mock<IFilterWheelMediator>();
            wheel.Setup(w => w.GetInfo()).Returns(new FilterWheelInfo { Connected = true });
            wheel.Setup(w => w.ChangeFilter(It.IsAny<FilterInfo>(), It.IsAny<IProgress<ApplicationStatus>>(), It.IsAny<CancellationToken>()))
                .Callback((FilterInfo to, IProgress<ApplicationStatus>? _, CancellationToken _) => done.Enqueue($"filter {to.Name}"))
                .ReturnsAsync((FilterInfo to, IProgress<ApplicationStatus>? _, CancellationToken _) => to);
            var profile = new HeadlessProfileService();
            string[] slots = ["L", "R", "Ha"];
            foreach (var (slot, name) in slots.Index()) {
                profile.ActiveProfile.FilterWheelSettings.FilterWheelFilters.Add(new FilterInfo(name, 0, (short)slot));
            }
            var imaging = new Mock<IImagingMediator>();
            imaging.Setup(i => i.CaptureImage(It.IsAny<CaptureSequence>(), It.IsAny<CancellationToken>(), It.IsAny<IProgress<ApplicationStatus>>(), It.IsAny<string>()))
                .Callback((CaptureSequence shot, CancellationToken _, IProgress<ApplicationStatus>? _, string target) =>
                    done.Enqueue($"{shot.ExposureTime} s {shot.Binning.X}x{shot.Binning.Y} {shot.ImageType} of {target}"))
                .ReturnsAsync(Mock.Of<IExposureData>());
            var factory = HeadlessSequencerFactory.WithDefaults(cameraMediator: camera.Object, telescopeMediator: mount.Object,
                filterWheelMediator: wheel.Object, imagingMediator: imaging.Object, profileService: profile);
            var id = await UploadAsync(body);
            var sequencer = new SequencerService(new SequenceBodyDeserializer(factory), sequencesResolver: () => sequences);

            await sequencer.StartAsync(id, new SequenceStartRequestDto(DryRun: false, StartFromInstructionIndex: null, ContinueOnRecoverableErrors: false), null, CancellationToken.None);
            SequenceRunStateDto? run = null;
            for (var i = 0; i < 500 && (run is null || !SequencerService.IsTerminal(run.State)); i++) {
                await Task.Delay(20);
                run = await sequencer.GetRunStateAsync(id, CancellationToken.None);
            }
            return string.Join(", ", done.Append($"{run?.State}"));
        }
    }
}
