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
using OpenAstroAra.Core.Utility.Notification;
using OpenAstroAra.Equipment.Equipment.MyGuider.PHD2;
using OpenAstroAra.Server;
using OpenAstroAra.Server.Contracts;
using OpenAstroAra.Server.Endpoints;
using OpenAstroAra.Server.Services;
using OpenAstroAra.TestHarness.Guider;
using System;
using System.Collections.Concurrent;
using System.IO;
using System.Linq;
using System.Text.Json;
using System.Text.Json.Nodes;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Test {

    /// <summary>#2321 — a guide dark build over a real guider connection: how it is stopped on a guider that knows
    /// <c>cancel_dark_build</c> and on one that does not, and what holds the guide camera meanwhile.</summary>
    [TestFixture]
    [Category("IO")] // #1265 — loopback TCP: not part of the quick unit run
    public class GuideDarksOnGuiderTest {

        private static readonly int[] Offered = [500, 1000, 2000];
        private static readonly int[] OnlyOne = [1];
        private static readonly int[] OnlyTwo = [2];
        private static readonly string[] OnlyBinOne = ["bin1"];
        private static readonly string[] StopThenTwoFrames = ["stop", "frame", "frame"];
        private static readonly TimeSpan Patience = TimeSpan.FromSeconds(20);

        /// <summary>A guider whose build ends when the test says so.</summary>
        private sealed class Bench : IAsyncDisposable {
            public readonly FakeGuider Fake = FakeGuider.Start();
            public readonly ConcurrentQueue<JsonObject> Builds = new();
            public readonly SemaphoreSlim BuildBegan = new(0);
            public readonly SemaphoreSlim EndBuild = new(0);
            public readonly InMemoryProfileStore Store = new();
            public readonly ConcurrentQueue<string> Events = new();
            public volatile bool Cancelled;
            public volatile int Exposure = 1000;
            public string LibraryPath = "/no-such-folder/PHD2_dark_lib_1.fit";
            public GuiderService Guider = null!;
            public GuideDarksService Darks = null!;

            public static async Task<Bench> StartAsync(bool knowsCancel, string? libraryPath = null) {
                var b = new Bench();
                b.LibraryPath = libraryPath ?? b.LibraryPath;
                b.Fake.SetOnConnectEvents(PhdEvents.Version(subver: "openastroara-fake"), PhdEvents.AppState("Stopped"));
                b.Fake.OnRpc("get_exposure_durations", new JsonArray(500, 1000, 2000));
                b.Fake.OnRpc("get_camera_binning", 1);
                b.Fake.OnRpc("get_exposure", _ => b.Exposure);
                b.Fake.OnRpc("set_exposure", p => { b.Exposure = p["params"]!.AsArray()[0]!.GetValue<int>(); return 0; });
                b.Fake.OnRpc("get_dark_build_progress", _ => new JsonObject { ["active"] = b.Builds.Count > b.Ended });
                JsonObject Status(JsonObject _) => new() {
                    ["profile_id"] = 1, ["dark_library_path"] = b.LibraryPath, ["dark_library_exists"] = true, ["dark_library_compatible"] = true,
                    ["dark_library_loaded"] = true, ["dark_count_loaded"] = 3,
                    ["dark_min_exposure_seconds_loaded"] = 0.5, ["dark_max_exposure_seconds_loaded"] = 2.0,
                };
                b.Fake.OnRpc("get_calibration_files_status", Status);
                b.Fake.OnRpc("set_dark_library_enabled", Status);
                b.Fake.OnRpc("cancel_dark_build", _ => {
                    if (!knowsCancel) {
                        throw new InvalidOperationException("method not found");
                    }
                    var running = b.Builds.Count > b.Ended;
                    if (running) {
                        b.Cancelled = true;
                        b.EndBuild.Release();
                    }
                    return new JsonObject { ["cancelling"] = running };
                });
                b.Fake.OnRpc("build_dark_library", request => {
                    b.Builds.Enqueue((JsonObject)request["params"]!.DeepClone());
                    b.BuildBegan.Release();
                    b.EndBuild.Wait(Patience);
                    if (File.Exists(b.LibraryPath) && !b.Cancelled) {
                        File.WriteAllText(b.LibraryPath, "new darks"); // also when nobody listens any more
                    }
                    b.Ended++;
                    if (b.Cancelled) {
                        throw new InvalidOperationException(PHD2Guider.DarkBuildCancelledText);
                    }
                    return new JsonObject {
                        ["profile_id"] = 1, ["dark_library_path"] = b.LibraryPath, ["frame_count"] = 5, ["exposure_count"] = 1, ["exposures_ms"] = new JsonArray(1000),
                    };
                });
                await b.StartAraAsync();
                return b;
            }

            /// <summary>Ara starts and connects to the guider; also a second time, after <see cref="EndAraAsync"/>.</summary>
            public async Task StartAraAsync() {
                var b = this;
                var ws = new Mock<IWsBroadcaster>();
                ws.Setup(w => w.PublishAsync(It.IsAny<OpenAstroAra.Server.Contracts.WsEvents.WsEvent>(), It.IsAny<JsonElement>(), It.IsAny<CancellationToken>()))
                    .Callback((OpenAstroAra.Server.Contracts.WsEvents.WsEvent type, JsonElement _, CancellationToken _) => b.Events.Enqueue(type.Token))
                    .Returns(Task.CompletedTask);
                b.Guider = new GuiderService(new HeadlessProfileService(), GuiderServiceTest.NewRecovery(), NullLogger<GuiderService>.Instance,
                    Mock.Of<IGuiderProcessSupervisor>(), ws.Object, b.Store);
                await b.Guider.ConnectAsync(new GuiderConnectRequestDto("127.0.0.1", b.Fake.Port), idempotencyKey: null, CancellationToken.None);
                var until = DateTimeOffset.UtcNow + Patience;
                while ((await b.Guider.GetAsync(CancellationToken.None))?.State != EquipmentConnectionState.Connected) {
                    Assert.That(DateTimeOffset.UtcNow, Is.LessThan(until), "the guider never connected");
                    await Task.Delay(50);
                }
                b.Darks = DarksOnGuider.Service(b.Guider, b.Store);
            }

            /// <summary>Ara is gone, and the guider goes on with what it does.</summary>
            public async Task EndAraAsync() {
                Fake.DropConnections();
                Guider.Dispose(); // first: Ara must not end the build on its way out
                var run = Darks.RunTask;
                Darks.Dispose();
                await run.WaitAsync(Patience);
            }

            public volatile int Ended;

            public async Task BuildingAsync(GuideDarksBuildRequestDto? request = null) {
                await Darks.StartAsync(request, CancellationToken.None);
                Darks.Continue();
                Assert.That(await BuildBegan.WaitAsync(Patience), Is.True, "the guider was never asked to build");
            }

            public async ValueTask DisposeAsync() {
                EndBuild.Release(100);
                Darks?.Dispose();
                Guider?.Dispose();
                await Fake.DisposeAsync();
                BuildBegan.Dispose();
                EndBuild.Dispose();
            }
        }

        [Test]
        public async Task Stop_cancels_the_build_on_a_guider_that_can() {
            await using var b = await Bench.StartAsync(knowsCancel: true);
            await b.BuildingAsync();
            Assert.That((await b.Darks.GetAsync(CancellationToken.None)).Stopping, Is.Null);

            await b.Darks.StopAsync().WaitAsync(Patience);

            Assert.That((await b.Darks.GetAsync(CancellationToken.None)).State, Is.EqualTo(GuideDarksService.Stopped));
            Assert.That(b.Cancelled, Is.True);
            Assert.That(b.Builds.Single()["min_exposure_ms"]!.GetValue<int>(), Is.EqualTo(500), "one call for the whole range");
            Assert.That(b.Events.Last(), Is.EqualTo("guider.dark_library.failed"));
            Assert.That(b.Store.GetCalibrationState().GuideDarks, Is.Null);
            Assert.That(b.Guider.DarkBuildRunning, Is.False);
        }

        [Test]
        public async Task Stop_ends_the_build_after_the_exposure_on_an_older_guider() {
            await using var b = await Bench.StartAsync(knowsCancel: false);
            // Darks of the same camera on the record: each exposure joins them.
            b.Store.PutCalibrationState(b.Store.GetCalibrationState() with {
                GuideDarks = new GuideDarksRecordDto(GuideDarksRules.CameraKey(b.Store.GetPhd2Settings()), b.Store.GetPhd2Settings().GuideCameraGain, null,
                    [new GuideDarkSetDto(1, 500, 2000, DateTimeOffset.UtcNow)]),
            });
            await b.BuildingAsync();
            var stop = b.Darks.StopAsync();
            Assert.That((await b.Darks.GetAsync(CancellationToken.None)).Stopping, Is.EqualTo("after_frame_set"));

            b.EndBuild.Release();
            await stop.WaitAsync(Patience);

            Assert.That((await b.Darks.GetAsync(CancellationToken.None)).State, Is.EqualTo(GuideDarksService.Stopped));
            var only = b.Builds.Single();
            Assert.That((only["min_exposure_ms"]!.GetValue<int>(), only["max_exposure_ms"]!.GetValue<int>(), only["clear_existing"]!.GetValue<bool>()),
                Is.EqualTo((500, 500, false)));
        }

        [Test]
        public async Task The_guide_camera_belongs_to_the_build_until_it_ends() {
            await using var b = await Bench.StartAsync(knowsCancel: true);
            await b.BuildingAsync();

            await Assert.ThatAsync(() => b.Guider.StartGuidingAsync(null, CancellationToken.None), GuideDarksBuildTest.Refuses("guide_darks"));
            IGuideCapture capture = b.Guider;
            await Assert.ThatAsync(() => capture.TakeCameraAsync(CameraUse.LiveView, _ => Task.CompletedTask, CancellationToken.None), GuideDarksBuildTest.Refuses("guide_darks"));
            await Assert.ThatAsync(() => b.Guider.BuildDefectMapDarksAsync(new BuildDefectMapDarksRequestDto(2000, 10), null, CancellationToken.None),
                Throws.InstanceOf<CalibrationBuildInProgressException>());
            await b.Darks.StopAsync().WaitAsync(Patience);
            await (await capture.TakeCameraAsync(CameraUse.LiveView, _ => Task.CompletedTask, CancellationToken.None)).ReleaseAsync();
        }

        [Test]
        public async Task The_build_read_names_the_build_that_runs_and_a_put_back_is_none() {
            await using var b = await Bench.StartAsync(knowsCancel: true);
            IGuiderService guider = b.Guider;
            Assert.That(guider.CalibrationBuildNow, Is.EqualTo(CalibrationBuilds.None));
            using (b.Guider.ClaimDarkBuild(puttingBack: true)) {
                Assert.That(guider.CalibrationBuildNow, Is.EqualTo(CalibrationBuilds.None));
            }
            await b.BuildingAsync();
            Assert.That(guider.CalibrationBuildNow, Is.EqualTo(CalibrationBuilds.DarkLibrary));
            await b.Darks.StopAsync().WaitAsync(Patience);
            Assert.That(guider.CalibrationBuildNow, Is.EqualTo(CalibrationBuilds.None));

            using var end = new SemaphoreSlim(0);
            b.Fake.OnRpc("build_defect_map_darks", _ => {
                end.Wait(Patience);
                throw new InvalidOperationException("the camera is gone");
            });
            await guider.BuildDefectMapDarksAsync(new BuildDefectMapDarksRequestDto(2000, 10), null, CancellationToken.None);
            Assert.That(guider.CalibrationBuildNow, Is.EqualTo(CalibrationBuilds.DefectMap));
            Assert.That(JsonSerializer.Serialize(EquipmentEndpoints.CalibrationBuildAsked(guider).Value,
                AraJsonSerializerContext.Default.CalibrationBuildDto), Is.EqualTo("{\"running\":\"defect_map\"}"));
            end.Release();
            await Assert.ThatAsync(() => Task.Run(() => SpinWait.SpinUntil(() => guider.CalibrationBuildNow == CalibrationBuilds.None, Patience)), Is.True);
        }

        [Test]
        public async Task The_guide_camera_is_kept_during_a_put_back_in_words_that_name_no_build() {
            await using var b = await Bench.StartAsync(knowsCancel: true);
            IGuideCapture capture = b.Guider;
            using (b.Guider.ClaimDarkBuild(puttingBack: true)) {
                await Assert.ThatAsync(() => b.Guider.StartGuidingAsync(null, CancellationToken.None), GuideDarksBuildTest.Refuses("guide_darks_put_back"));
                await Assert.ThatAsync(() => capture.TakeCameraAsync(CameraUse.LiveView, _ => Task.CompletedTask, CancellationToken.None), GuideDarksBuildTest.Refuses("guide_darks_put_back"));
                await Assert.ThatAsync(() => EquipmentEndpoints.BuildDefectMapDarksAsync(new BuildDefectMapDarksRequestDto(2000, 10), null, b.Guider, CancellationToken.None),
                    GuideDarksBuildTest.Refuses("guide_darks_put_back"));
            }
            await (await capture.TakeCameraAsync(CameraUse.LiveView, _ => Task.CompletedTask, CancellationToken.None)).ReleaseAsync();
        }

        [Test]
        public async Task The_guide_exposure_the_guider_had_is_set_again() {
            await using var b = await Bench.StartAsync(knowsCancel: true);
            await b.BuildingAsync();
            b.Exposure = 2000; // a guider that leaves the last dark's exposure behind
            b.EndBuild.Release();
            await b.Darks.RunTask.WaitAsync(Patience);
            Assert.That((await b.Darks.GetAsync(CancellationToken.None)).State, Is.EqualTo(GuideDarksService.Done));
            Assert.That(b.Exposure, Is.EqualTo(1000));
        }

        [Test]
        public async Task The_guiders_darks_and_exposures_are_read_from_it() {
            await using var b = await Bench.StartAsync(knowsCancel: true);
            var dto = await b.Darks.GetAsync(CancellationToken.None);
            Assert.That(dto.Choices!.ExposuresMs, Is.EqualTo(Offered));
            Assert.That(dto.Loaded, Is.EqualTo(new GuideDarksLoadedDto(3, 500, 2000)));
            Assert.That(dto.Choices.OneBinning, Is.True, "Ara cannot write in the guider's folder");
        }

        [Test]
        public async Task A_binnings_darks_are_kept_beside_the_guiders_file_where_Ara_may_write() {
            var folder = Directory.CreateTempSubdirectory("ara-darks-").FullName;
            try {
                var library = Path.Combine(folder, "PHD2_dark_lib_1.fit");
                await File.WriteAllTextAsync(library, "darks of 1x1");
                await using var b = await Bench.StartAsync(knowsCancel: true, library);
                Assert.That((await b.Darks.GetAsync(CancellationToken.None)).Choices!.OneBinning, Is.False);
                Assert.That(Directory.GetFiles(folder), Has.Length.EqualTo(1), "the try leaves nothing");

                var rig = new GuideDarksRig(b.Guider, Mock.Of<IPolarAlignFrameFetcher>(), Mock.Of<IGuideFrameDecoder>(), Mock.Of<IFlatDeviceService>(), b.Store);
                Assert.That(await rig.CopyAsync(library, GuideDarksRules.GuiderFile, "bin1"), Is.True);
                await File.WriteAllTextAsync(Path.Combine(folder, "PHD2_dark_lib_10_ara_bin2.fit"), "of another profile");
                Assert.That(rig.Copies(library), Is.EqualTo(OnlyBinOne));
                File.Delete(Path.Combine(folder, "PHD2_dark_lib_10_ara_bin2.fit"));
                await File.WriteAllTextAsync(library, "other darks");
                Assert.That(await rig.CopyAsync(library, "bin1", GuideDarksRules.GuiderFile), Is.True);
                Assert.That(await File.ReadAllTextAsync(library), Is.EqualTo("darks of 1x1"));
                Assert.That(await rig.CopyAsync(library, "bin2", GuideDarksRules.GuiderFile), Is.False, "there is no such copy");
                await rig.RemoveCopyAsync(library, "bin1");
                Assert.That(Directory.GetFiles(folder), Is.EqualTo(new[] { library }));
            } finally {
                Directory.Delete(folder, recursive: true);
            }
        }

        // Ara or the computer can end in the middle of a copy.
        [Test]
        public async Task A_copy_has_its_name_only_once_it_is_whole() {
            var folder = Directory.CreateTempSubdirectory("ara-darks-").FullName;
            try {
                var library = Path.Combine(folder, "PHD2_dark_lib_1.fit");
                await File.WriteAllTextAsync(library, "new darks");
                await using var b = await Bench.StartAsync(knowsCancel: true, library);
                var rig = new GuideDarksRig(b.Guider, Mock.Of<IPolarAlignFrameFetcher>(), Mock.Of<IGuideFrameDecoder>(), Mock.Of<IFlatDeviceService>(), b.Store);
                await File.WriteAllTextAsync(GuideDarksRig.UnfinishedCopy(library), "half a co");
                Assert.That(rig.Copies(library), Is.Empty, "half a copy is no copy");

                // Whoever has the earlier copy open goes on reading all of it: the new one is another file.
                var copy = GuideDarksRig.CopyPath(library, "bin1");
                await File.WriteAllTextAsync(copy, "old darks");
                using (var earlier = new StreamReader(new FileStream(copy, FileMode.Open, FileAccess.Read, FileShare.ReadWrite | FileShare.Delete))) {
                    Assert.That(await rig.CopyAsync(library, GuideDarksRules.GuiderFile, "bin1"), Is.True);
                    Assert.That(await earlier.ReadToEndAsync(), Is.EqualTo("old darks"));
                }
                Assert.That(await File.ReadAllTextAsync(copy), Is.EqualTo("new darks"));
                Assert.That(Directory.GetFiles(folder), Is.EquivalentTo(new[] { library, copy }), "the half copy is gone");

                Directory.CreateDirectory(Path.Combine(GuideDarksRig.CopyPath(library, "bin2"), "in the way"));
                Assert.That(await rig.CopyAsync(library, GuideDarksRules.GuiderFile, "bin2"), Is.False);
                Assert.That(Directory.GetFiles(folder), Is.EquivalentTo(new[] { library, copy }), "nor does one stay after a fault");
            } finally {
                Directory.Delete(folder, recursive: true);
            }
        }

        // What Ara does next hangs on it: a guider that refused is not asked again, one that is gone is.
        [Test]
        public async Task A_refused_binning_does_not_read_as_no_answer() {
            await using var b = await Bench.StartAsync(knowsCancel: true);
            b.Fake.OnRpc("get_connected", true);
            b.Fake.OnRawRpc("set_profile_setup", id => $"{{\"jsonrpc\":\"2.0\",\"error\":{{\"code\":1,\"message\":\"not now\"}},\"id\":{id}}}");
            await Assert.ThatAsync(() => b.Guider.SetGuideCameraBinningAsync(2, CancellationToken.None),
                Throws.InstanceOf<GuiderRpcException>().With.Property(nameof(GuiderRpcException.Code)).EqualTo(1)
                    .And.Property(nameof(GuiderRpcException.RpcMethod)).EqualTo(PHD2Guider.ProfileSetupSetter).And.Message.Contains("not now"));
            b.Fake.OnRawRpc("set_profile_setup", _ => { b.Fake.DropConnections(); return "{}"; });
            await Assert.ThatAsync(() => b.Guider.SetGuideCameraBinningAsync(2, CancellationToken.None),
                Throws.InstanceOf<GuiderRpcException>().With.Property(nameof(GuiderRpcException.Code)).EqualTo(PHD2Guider.NoAnswerCode));
        }

        // The guider takes the binning only with its equipment off.
        [Test]
        public async Task A_guider_that_keeps_its_equipment_on_did_not_refuse_the_binning() {
            await using var b = await Bench.StartAsync(knowsCancel: true);
            b.Fake.OnRpc("get_connected", true);
            b.Fake.OnRawRpc("set_connected", Error(1, "cannot disconnect now"));
            b.Fake.OnRawRpc("set_profile_setup", Error(1, "cannot change setup profile settings while equipment is connected"));
            await Assert.ThatAsync(() => b.Guider.SetGuideCameraBinningAsync(2, CancellationToken.None),
                Throws.InstanceOf<GuiderRpcException>().With.Property(nameof(GuiderRpcException.RpcMethod)).EqualTo("set_connected")
                    .And.Message.Contains("cannot disconnect now"));
        }

        // Each question goes over its own connection, so one answer can be lost while the link stays up.
        [TestCase("disconnect")]
        [TestCase("set_profile_setup")]
        [TestCase("get_connected")]
        [TestCase("connect")]
        [TestCase("connect", true)]
        [TestCase("get_camera_binning")]
        public async Task One_lost_answer_does_not_read_as_a_refused_binning(string lost, bool alsoRefused = false) {
            await using var b = await Bench.StartAsync(knowsCancel: true);
            var (connected, binning) = (true, 1);
            var losing = true;
            var on = false;
            b.Fake.OnAnyRequest(r => on = (string?)r["method"] == "set_connected" ? r["params"]!.AsArray()[0]!.GetValue<bool>() : on);
            void Answer(string method, Func<string> result) => b.Fake.OnRawRpc(method, id => {
                if (losing && lost == (method != "set_connected" ? method : on ? "connect" : "disconnect")) {
                    return "{"; // cut off, and the guider never got the question
                }
                if (method == "set_connected") {
                    connected = on;
                }
                return $"{{\"jsonrpc\":\"2.0\",{result()},\"id\":{id}}}";
            });
            Answer("set_connected", () => "\"result\":0");
            Answer("get_connected", () => $"\"result\":{(connected ? "true" : "false")}");
            Answer("get_camera_binning", () => $"\"result\":{binning}");
            Answer("set_profile_setup", () => {
                // openastro-guider refuses it while its equipment is connected
                if (connected || (losing && alsoRefused)) {
                    return "\"error\":{\"code\":1,\"message\":\"cannot change setup profile settings while equipment is connected\"}";
                }
                binning = 2;
                return "\"result\":0";
            });
            await Assert.ThatAsync(() => b.Guider.SetGuideCameraBinningAsync(2, CancellationToken.None),
                Throws.InstanceOf<GuiderRpcException>().With.Property(nameof(GuiderRpcException.Code)).EqualTo(PHD2Guider.NoAnswerCode));
            losing = false;
            Assert.That(await b.Guider.SetGuideCameraBinningAsync(2, CancellationToken.None), Is.EqualTo(2));
            Assert.That(connected, Is.True);
        }

        [Test]
        public async Task A_binning_the_guider_did_not_say_is_not_taken_for_one_by_one() {
            await using var b = await Bench.StartAsync(knowsCancel: true);
            b.Fake.OnRawRpc("get_camera_binning", _ => "{");
            await Assert.ThatAsync(() => b.Guider.GuideDarksFactsAsync(CancellationToken.None),
                Throws.InstanceOf<GuiderRpcException>().With.Property(nameof(GuiderRpcException.Code)).EqualTo(PHD2Guider.NoAnswerCode));
        }

        private static Func<string, string> Error(int code, string message) =>
            id => $"{{\"jsonrpc\":\"2.0\",\"error\":{{\"code\":{code},\"message\":\"{message}\"}},\"id\":{id}}}";

        // openastro-guider answers so while its camera is off. The camera can come back at 2×2 while the build waits for the cap.
        [Test]
        public async Task A_guider_whose_camera_is_not_connected_gets_no_build() {
            await using var b = await Bench.StartAsync(knowsCancel: true);
            b.Fake.OnRawRpc("get_camera_binning", Error(1, "camera not connected"));
            await Assert.ThatAsync(() => b.Darks.StartAsync(null, CancellationToken.None), GuideDarksBuildTest.RefusesForTheBinning());
            await Assert.ThatAsync(() => b.Darks.BuildLibraryAsync(new BuildDarkLibraryRequestDto(), null, CancellationToken.None), GuideDarksBuildTest.RefusesForTheBinning());
            Assert.That((await b.Darks.GetAsync(CancellationToken.None)).Choices!.ExposuresMs, Is.EqualTo(Offered), "the rest of what it says still counts");
        }

        [Test]
        public async Task A_guider_without_the_binning_command_still_gets_a_build_at_one_by_one() {
            await using var b = await Bench.StartAsync(knowsCancel: true);
            b.Fake.OnRawRpc("get_camera_binning", Error(-32601, "method not found"));
            Assert.That((await b.Darks.StartAsync(null, CancellationToken.None)).Binnings, Is.EqualTo(OnlyOne));
        }

        [Test]
        public async Task A_camera_that_is_gone_after_the_change_does_not_read_as_one_that_cannot_bin() {
            await using var b = await Bench.StartAsync(knowsCancel: true);
            b.Fake.OnRpc("get_connected", true);
            b.Fake.OnRawRpc("get_camera_binning", Error(1, "camera not connected"));
            await Assert.ThatAsync(() => b.Guider.SetGuideCameraBinningAsync(2, CancellationToken.None),
                Throws.InstanceOf<GuiderRpcException>().With.Property(nameof(GuiderRpcException.Code)).EqualTo(PHD2Guider.NoAnswerCode));
        }

        // The guider goes on with a build whose link dropped, and writes its file at the end of it.
        [Test]
        public async Task A_link_lost_in_a_build_does_not_cost_the_darks_from_before() {
            var folder = Directory.CreateTempSubdirectory("ara-darks-").FullName;
            try {
                var library = Path.Combine(folder, "PHD2_dark_lib_1.fit");
                await File.WriteAllTextAsync(library, "old darks");
                await using var b = await Bench.StartAsync(knowsCancel: false, library);
                await b.Darks.StartAsync(new GuideDarksBuildRequestDto(Binnings: OnlyOne), CancellationToken.None);
                b.Darks.Continue();
                Assert.That(await b.BuildBegan.WaitAsync(Patience), Is.True);
                b.EndBuild.Release();
                Assert.That(await b.BuildBegan.WaitAsync(Patience), Is.True, "the second exposure");
                Assert.That(await File.ReadAllTextAsync(library), Is.EqualTo("new darks"));
                b.Fake.DropConnections();
                await b.Darks.RunTask.WaitAsync(Patience);
                var dto = await b.Darks.GetAsync(CancellationToken.None);
                Assert.That((dto.State, dto.MessageReason), Is.EqualTo((GuideDarksService.Failed, "darks_not_back")));
                Assert.That(Directory.GetFiles(folder), Has.Length.EqualTo(2), "the copy stays");

                b.EndBuild.Release();
                await b.Guider.ConnectAsync(new GuiderConnectRequestDto("127.0.0.1", b.Fake.Port), idempotencyKey: null, CancellationToken.None);
                var until = DateTimeOffset.UtcNow + Patience;
                while (Directory.GetFiles(folder).Length > 1) {
                    Assert.That(DateTimeOffset.UtcNow, Is.LessThan(until), "the darks never came back");
                    await Task.Delay(50);
                }
                Assert.That(await File.ReadAllTextAsync(library), Is.EqualTo("old darks"));
            } finally {
                Directory.Delete(folder, recursive: true);
            }
        }

        // The guider is a service of its own: it goes on with the build, and writes its file at the end of it.
        [TestCase(true)]
        [TestCase(false)]
        public async Task Ara_that_starts_again_during_a_build_brings_the_darks_from_before_back(bool knowsCancel) {
            var folder = Directory.CreateTempSubdirectory("ara-darks-").FullName;
            try {
                var library = Path.Combine(folder, "PHD2_dark_lib_1.fit");
                await File.WriteAllTextAsync(library, "old darks");
                await using var b = await Bench.StartAsync(knowsCancel, library);
                var onlyOne = new GuideDarksBuildRequestDto(Binnings: OnlyOne);
                await b.BuildingAsync(onlyOne);
                await b.EndAraAsync();
                await b.StartAraAsync();
                Assert.That((await b.Darks.GetAsync(CancellationToken.None)).State, Is.EqualTo(GuideDarksService.Idle));

                // The person builds again at once.
                await b.Darks.StartAsync(onlyOne, CancellationToken.None);
                b.Darks.Continue();
                if (knowsCancel) {
                    Assert.That(await b.BuildBegan.WaitAsync(Patience), Is.True, "the build from before is ended, and the new one begins");
                    Assert.That(await File.ReadAllTextAsync(library), Is.EqualTo("old darks"));
                    b.Cancelled = false;
                    b.EndBuild.Release();
                    await b.Darks.RunTask.WaitAsync(Patience);
                    Assert.That((await b.Darks.GetAsync(CancellationToken.None)).State, Is.EqualTo(GuideDarksService.Done));
                    Assert.That(await File.ReadAllTextAsync(library), Is.EqualTo("new darks"));
                    return;
                }
                await b.Darks.RunTask.WaitAsync(Patience);
                Assert.That((await b.Darks.GetAsync(CancellationToken.None)).MessageReason, Is.EqualTo("earlier_build"));
                b.EndBuild.Release();
                var until = DateTimeOffset.UtcNow + Patience;
                while (Directory.GetFiles(folder).Length > 1) {
                    Assert.That(DateTimeOffset.UtcNow, Is.LessThan(until), "the darks never came back");
                    await Task.Delay(50);
                }
                Assert.That(await File.ReadAllTextAsync(library), Is.EqualTo("old darks"));
            } finally {
                Directory.Delete(folder, recursive: true);
            }
        }

        private static readonly bool[] FirstInTheBuild = [false, true, true];

        private sealed class RecordingSink : INotifierSink {
            public readonly ConcurrentQueue<string> Messages = new();
            public void Notify(bool isError, string? header, string message) => Messages.Enqueue(message);
        }

        // A guide camera switched off for the night: a try each minute must not fill the list of notifications.
        [Test]
        [NonParallelizable] // Notifier.Use is process-global
        public async Task A_guide_camera_that_stays_away_after_a_build_is_told_once() {
            await using var b = await Bench.StartAsync(knowsCancel: true);
            b.Darks.Dispose();
            b.Darks = DarksOnGuider.Service(b.Guider, b.Store, cameraRetry: TimeSpan.FromMilliseconds(100));
            var (binning, connected, on, away, tries) = (1, true, true, false, 0);
            var noBuild = new ConcurrentQueue<bool>();
            static string Answer(string id, int result) => $"{{\"jsonrpc\":\"2.0\",\"result\":{result},\"id\":{id}}}";
            b.Fake.OnRpc("get_connected", _ => connected);
            b.Fake.OnAnyRequest(r => on = (string?)r["method"] == "set_connected" ? r["params"]!.AsArray()[0]!.GetValue<bool>() : on);
            b.Fake.OnRawRpc("set_connected", id => {
                if (on && away) {
                    noBuild.Enqueue(b.Guider.DarksPutBackRunning);
                    Interlocked.Increment(ref tries);
                    return Error(1, "equipment failed to connect: camera (not found)")(id);
                }
                connected = on;
                return Answer(id, 0);
            });
            b.Fake.OnRpc("set_profile_setup", request => { binning = request["params"]!["camera_binning"]!.GetValue<int>(); return 0; });
            b.Fake.OnRawRpc("get_camera_binning", id => connected ? Answer(id, binning) : Error(1, "camera not connected")(id));
            var sink = new RecordingSink();
            var previous = Notifier.Current;
            Notifier.Use(sink);
            try {
                await b.BuildingAsync(new GuideDarksBuildRequestDto(Binnings: OnlyTwo));
                Assert.That((binning, sink.Messages.Count), Is.EqualTo((2, 0)));
                away = true;
                await b.Darks.StopAsync();
                var until = DateTimeOffset.UtcNow + Patience;
                while (Volatile.Read(ref tries) < 4) {
                    Assert.That(DateTimeOffset.UtcNow, Is.LessThan(until), "Ara stopped trying");
                    await Task.Delay(20);
                }
                Assert.That(sink.Messages.Count(m => m.Contains("camera (not found)", StringComparison.Ordinal)), Is.EqualTo(1));
                Assert.That(sink.Messages, Is.Unique, "Ara's own words for it too");
                Assert.That(noBuild.Take(3), Is.EqualTo(FirstInTheBuild), "a start of guiding is told what Ara does then");

                away = false;
                while (!connected || b.Darks.IsRunning) {
                    Assert.That(DateTimeOffset.UtcNow, Is.LessThan(until), "the camera was never connected again");
                    await Task.Delay(20);
                }
                Assert.That(binning, Is.EqualTo(1));
            } finally {
                Notifier.Use(previous);
            }
        }

        // Between two guided parts or frames the guider itself reads as free.
        [Test]
        public async Task The_guider_is_not_free_while_a_setup_activity_has_the_guide_camera() {
            await using var b = await Bench.StartAsync(knowsCancel: true);
            b.Fake.OnRpc("set_pa_session", _ => new JsonObject { ["active"] = true });
            Assert.That(await b.Guider.NoDarkBuildOnGuiderAsync(CancellationToken.None), Is.True);
            IGuideCapture capture = b.Guider;
            var claim = await capture.TakeCameraAsync(CameraUse.GuideFocus, _ => Task.CompletedTask, CancellationToken.None);
            Assert.That(await b.Guider.NoDarkBuildOnGuiderAsync(CancellationToken.None), Is.False);
            await claim.ReleaseAsync();
            Assert.That(await b.Guider.NoDarkBuildOnGuiderAsync(CancellationToken.None), Is.True);
        }

        // #2438 — a start of guiding that failed may leave the guider looping, and then it takes no single frame.
        [Test]
        public async Task The_light_check_stops_a_guide_camera_that_only_loops_before_its_first_frame() {
            await using var b = await Bench.StartAsync(knowsCancel: true);
            var looping = 1;
            var calls = new ConcurrentQueue<string>();
            b.Fake.OnRpc("set_pa_session", _ => new JsonObject { ["active"] = true });
            b.Fake.OnRpc("get_app_state", _ => Volatile.Read(ref looping) == 1 ? "Looping" : "Stopped");
            b.Fake.OnRpc("stop_capture", request => {
                calls.Enqueue("stop");
                Volatile.Write(ref looping, 0);
                _ = Task.Run(() => b.Fake.BroadcastAsync(PhdEvents.LoopingExposuresStopped()));
                return 0;
            });
            b.Fake.OnRpc("capture_single_frame", request => {
                calls.Enqueue("frame");
                if (Volatile.Read(ref looping) == 1) {
                    throw new InvalidOperationException("cannot capture single frame when capture is currently active");
                }
                _ = Task.Run(() => b.Fake.BroadcastAsync(new JsonObject {
                    ["Event"] = "SingleFrameComplete", ["Timestamp"] = 0.0, ["Host"] = "g", ["Inst"] = 1, ["Success"] = true,
                    ["Path"] = "/fake/guider/frame.fits", ["Filename"] = "frame.fits",
                }));
                return 0;
            });
            await b.Fake.BroadcastAsync(PhdEvents.AppState("Looping"));
            var decoder = new Mock<IGuideFrameDecoder>();
            decoder.Setup(d => d.Decode(It.IsAny<string>())).Returns((new ushort[] { 1, 2, 3, 4 }, 2, 2));
            var rig = new GuideDarksRig(b.Guider, Mock.Of<IPolarAlignFrameFetcher>(), decoder.Object, Mock.Of<IFlatDeviceService>(), b.Store);

            var frames = await rig.LightSampleAsync(100, 1000, CancellationToken.None).WaitAsync(Patience);

            Assert.That(frames.Width, Is.EqualTo(2));
            Assert.That(calls, Is.EqualTo(StopThenTwoFrames));
        }

        [TestCase("cover_open", true, true)]
        [TestCase("cover_closed", false, false)]
        [TestCase("light_on", false, false)]
        [TestCase("cover_closed", false, true, true, Description = "a stop left it part way (#2500)")]
        public async Task The_covers_place_is_read_once_it_stands_still(string state, bool open, bool said, bool stopped = false) {
            await using var b = await Bench.StartAsync(knowsCancel: true);
            var flat = new Mock<IFlatDeviceService>();
            var reads = 0;
            flat.Setup(f => f.GetAsync(It.IsAny<CancellationToken>())).ReturnsAsync(() => new FlatDeviceDto("cover-1", "Cover", EquipmentConnectionState.Connected,
                ++reads == 1 ? new FlatDeviceStateDto("cover_moving", false, false, 0) : new FlatDeviceStateDto(state, open, state == "light_on", 0, CoverStopped: stopped)));
            var rig = new GuideDarksRig(b.Guider, Mock.Of<IPolarAlignFrameFetcher>(), Mock.Of<IGuideFrameDecoder>(), flat.Object, b.Store);
            Assert.That(await rig.CoverOpenAsync(CancellationToken.None), Is.EqualTo(said));
            Assert.That(reads, Is.EqualTo(2));
        }

        // #2500 — a cover that closes for the darks, and a person stops it.
        [Test]
        public async Task A_cover_that_was_stopped_part_way_counts_as_not_closed_and_the_build_does_not_open_it() {
            await using var b = await Bench.StartAsync(knowsCancel: true);
            var flat = new Mock<IFlatDeviceService>();
            var reads = 0;
            flat.Setup(f => f.GetAsync(It.IsAny<CancellationToken>())).ReturnsAsync(() => new FlatDeviceDto("cover-1", "Cover", EquipmentConnectionState.Connected,
                ++reads == 1 ? new FlatDeviceStateDto("cover_moving", false, false, 0) : new FlatDeviceStateDto("cover_closed", false, false, 0, CoverStopped: true)));
            var rig = new GuideDarksRig(b.Guider, Mock.Of<IPolarAlignFrameFetcher>(), Mock.Of<IGuideFrameDecoder>(), flat.Object, b.Store);

            Assert.That(await rig.SetCoverAsync(open: false, CancellationToken.None).WaitAsync(TimeSpan.FromSeconds(10)), Is.False);
            Assert.That(await rig.SetCoverAsync(open: true, CancellationToken.None).WaitAsync(TimeSpan.FromSeconds(10)), Is.False);

            flat.Verify(f => f.ApplyFlatPanelAsync(It.IsAny<FlatPanelRequestDto>(), It.IsAny<string?>(), It.IsAny<CancellationToken>()), Times.Once);
        }

        // The guider's fields are in seconds; guiders before 3.0.0 put milliseconds in them.
        [TestCase(0.5, 4.0, "3.1.0", 0.5)]
        [TestCase(1.0, 120.0, "3.0.0", 1.0)]
        [TestCase(500.0, 4000.0, "2.2.0", 0.5)]
        [TestCase(10.0, 50.0, "2.2.0", 0.01, Description = "none of 100 ms or more")]
        [TestCase(0.5, 4.0, "2.2.0", 0.5, Description = "a test build from between the two")]
        [TestCase(500.0, 4000.0, "2.6.11dev5", 0.5)]
        [TestCase(500.0, 4000.0, null, 0.5)]
        [TestCase(0.5, 15.0, null, 0.5)]
        [TestCase(null, null, "3.1.0", null)]
        public void A_loaded_darks_exposure_reads_right_from_both_kinds_of_guider(double? value, double? longest, string? version, double? seconds) {
            Assert.That(GuiderService.LoadedExposureSeconds(value, longest, version), Is.EqualTo(seconds));
        }

        [Test]
        public async Task Every_page_gets_the_loaded_darks_in_seconds_from_an_older_guider() {
            await using var b = await Bench.StartAsync(knowsCancel: false);
            JsonObject Status(JsonObject _) => new() {
                ["profile_id"] = 1, ["dark_library_exists"] = true, ["dark_library_loaded"] = true, ["dark_count_loaded"] = 3,
                ["dark_min_exposure_seconds_loaded"] = 500, ["dark_max_exposure_seconds_loaded"] = 2000,
            };
            b.Fake.OnRpc("get_calibration_files_status", Status);
            b.Fake.OnRpc("set_dark_library_enabled", Status);
            var read = await b.Guider.GetCalibrationFilesStatusAsync(CancellationToken.None);
            var set = await b.Guider.SetDarkLibraryEnabledAsync(enabled: true, CancellationToken.None);
            foreach (var status in new[] { read!, set }) {
                Assert.That((status.DarkMinExposureSecondsLoaded, status.DarkMaxExposureSecondsLoaded), Is.EqualTo((0.5, 2.0)));
            }
            Assert.That((await b.Darks.GetAsync(CancellationToken.None)).Loaded, Is.EqualTo(new GuideDarksLoadedDto(3, 500, 2000)));
        }

        // Asked at every read of the darks: a try each time writes a file each time. The folder in the way fails any try.
        [Test]
        public async Task Whether_Ara_can_keep_copies_is_tried_once_until_a_copy_fails() {
            var folder = Directory.CreateTempSubdirectory("ara-darks-").FullName;
            try {
                var library = Path.Combine(folder, "PHD2_dark_lib_1.fit");
                await using var b = await Bench.StartAsync(knowsCancel: true, library);
                var rig = new GuideDarksRig(b.Guider, Mock.Of<IPolarAlignFrameFetcher>(), Mock.Of<IGuideFrameDecoder>(), Mock.Of<IFlatDeviceService>(), b.Store);
                async Task<bool> KeepsAsync() => (await rig.FactsAsync(CancellationToken.None))!.KeepsCopies;
                var inTheWay = GuideDarksRig.CopyPath(library, "try");

                Assert.That(await KeepsAsync(), Is.True);
                Directory.CreateDirectory(inTheWay);
                Assert.That(await KeepsAsync(), Is.True, "not tried again");

                await File.WriteAllTextAsync(library, "darks");
                Assert.That(await KeepsAsync(), Is.False, "the guider's own file is there now, and has to take a copy too");
                Directory.Delete(inTheWay);
                Assert.That(await KeepsAsync(), Is.True, "a no is not kept");

                Directory.CreateDirectory(inTheWay);
                Assert.That(await KeepsAsync(), Is.True);
                Directory.CreateDirectory(Path.Combine(GuideDarksRig.CopyPath(library, "bin2"), "in the way"));
                Assert.That(await rig.CopyAsync(library, GuideDarksRules.GuiderFile, "bin2"), Is.False);
                Assert.That(await KeepsAsync(), Is.False, "tried again after a copy that failed");
            } finally {
                Directory.Delete(folder, recursive: true);
            }
        }

        // Taken for 1×1, a guide camera at 2×2 gets an exposure without darks, or half its focal length.
        [Test]
        public async Task A_guider_that_does_not_say_its_binning_is_not_taken_for_one_by_one() {
            await using var b = await Bench.StartAsync(knowsCancel: true);
            b.Fake.OnRpc("get_pixel_scale", 3.0);
            b.Fake.OnRpc("get_alpaca_camera_pixelsize", _ => new JsonObject { ["pixel_size"] = 3.75 });
            await b.Guider.RequireConnectedGuider().SetPixelScale();
            b.Store.PutPhd2Settings(b.Store.GetPhd2Settings() with { GuidePixelSize = 3.75, GuideFocalLength = 516 });
            var asked = new ConcurrentQueue<(int, int)>();
            b.Guider.GuideSwitchAllowed = (binning, ms, _) => {
                asked.Enqueue((binning, ms));
                return Task.FromResult(true);
            };
            IGuidingTuningRig tuner = b.Guider;
            var step = new GuidingTuneRig(b.Guider, Mock.Of<IGuiderLiveService>(), Mock.Of<ITelescopeService>(), b.Store);

            b.Fake.OnRawRpc("get_camera_binning", Error(1, "camera not connected"));
            Assert.That(await tuner.ApplyAsync(new GuidingTuningValues(0.7, 0.7, 2000), CancellationToken.None), Is.False);
            Assert.That((asked.Count, b.Exposure), Is.EqualTo((0, 1000)), "the exposure stays");
            Assert.That(await b.Guider.TryGetGuideOpticsAsync(CancellationToken.None), Is.Null);
            Assert.That(await step.ReadGuideOpticsAsync(CancellationToken.None), Is.Null);

            b.Fake.OnRawRpc("get_camera_binning", id => $"{{\"jsonrpc\":\"2.0\",\"result\":2,\"id\":{id}}}");
            Assert.That(await tuner.ApplyAsync(new GuidingTuningValues(0.7, 0.7, 2000), CancellationToken.None), Is.True);
            Assert.That((asked.Single(), b.Exposure), Is.EqualTo(((2, 2000), 2000)));
            Assert.That(await b.Guider.TryGetGuideOpticsAsync(CancellationToken.None), Is.EqualTo((3.75, 1.5)));
            Assert.That((await step.ReadGuideOpticsAsync(CancellationToken.None))!.Binning, Is.EqualTo(2));
        }
    }
}
