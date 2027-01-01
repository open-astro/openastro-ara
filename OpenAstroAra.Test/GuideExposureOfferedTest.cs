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
using OpenAstroAra.Server.Contracts;
using OpenAstroAra.Server.Services;
using OpenAstroAra.TestHarness.Guider;
using System;
using System.Collections.Concurrent;
using System.Linq;
using System.Text.Json.Nodes;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Test {

    /// <summary>#2321 — the guider takes only the guide exposures it lists, and keeps the one it had for any other.</summary>
    [TestFixture]
    [Category("IO")] // #1265 — loopback TCP: not part of the quick unit run
    public class GuideExposureOfferedTest {

        private static readonly int[] Listed = [100, 200, 500, 1000, 2000];
        private static readonly int[] OfferedAndNot = [2000, 250];
        private static readonly string[] ToldOnce = ["The guider has no 0.25 s guide exposure. Ara uses 0.2 s."];

        /// <summary>A guider that takes an exposure only from its list, connected with <paramref name="exposureMs"/> in the profile.</summary>
        private sealed class Bench : IAsyncDisposable {
            public readonly FakeGuider Fake = FakeGuider.Start();
            public readonly InMemoryProfileStore Store = new();
            public readonly ConcurrentQueue<NotificationDto> Told = new();
            public StoreBackedProfileService Profiles = null!;
            public GuiderService Svc = null!;
            public volatile int Exposure = 1500;
            /// <summary>The guider refuses every exposure, as while it takes darks.</summary>
            public volatile bool Busy;

            public static async Task<Bench> StartAsync(int exposureMs) {
                var b = new Bench();
                b.Store.PutPhd2Settings(b.Store.GetPhd2Settings() with { Host = "127.0.0.1", Port = b.Fake.Port, GuideExposureMs = exposureMs });
                b.Profiles = new StoreBackedProfileService(b.Store);
                b.Fake.SetOnConnectEvents(PhdEvents.Version(subver: "openastroara-fake"), PhdEvents.AppState("Stopped"));
                b.Fake.OnRpc("get_pixel_scale", 1.5);
                b.Fake.OnRpc("get_profile", _ => new JsonObject { ["id"] = 1, ["name"] = "My Equipment" });
                b.Fake.OnRpc("get_profiles", _ => new JsonArray(new JsonObject { ["id"] = 1, ["name"] = "My Equipment" }));
                b.Fake.OnRpc("create_profile", _ => new JsonObject { ["id"] = 5, ["name"] = "Ara", ["selected"] = true });
                b.Fake.OnRpc("get_connected", true);
                b.Fake.OnRpc("get_camera_binning", 1);
                b.Fake.OnRpc("get_exposure_durations", _ => new JsonArray([.. Listed.Select(ms => (JsonNode)ms)]));
                var asked = 0;
                b.Fake.OnAnyRequest(r => asked = (string?)r["method"] == "set_exposure" ? r["params"]!.AsArray()[0]!.GetValue<int>() : asked);
                b.Fake.OnRawRpc("set_exposure", id => {
                    if (b.Busy || !Listed.Contains(asked)) {
                        return $"{{\"jsonrpc\":\"2.0\",\"error\":{{\"code\":1,\"message\":\"could not set exposure duration\"}},\"id\":{id}}}";
                    }
                    b.Exposure = asked;
                    return $"{{\"jsonrpc\":\"2.0\",\"result\":0,\"id\":{id}}}";
                });
                var inbox = new Mock<INotificationService>();
                inbox.Setup(n => n.CreateAsync(It.IsAny<NotificationDto>(), It.IsAny<CancellationToken>()))
                    .Callback<NotificationDto, CancellationToken>((n, _) => b.Told.Enqueue(n)).Returns(Task.CompletedTask);
                b.Svc = new GuiderService(b.Profiles, GuiderServiceTest.NewRecovery(), NullLogger<GuiderService>.Instance,
                    Mock.Of<IGuiderProcessSupervisor>(), profileStore: b.Store, notifications: inbox.Object);
                await b.Svc.ConnectAsync(new GuiderConnectRequestDto("127.0.0.1", b.Fake.Port), idempotencyKey: null, CancellationToken.None);
                var until = DateTimeOffset.UtcNow + TimeSpan.FromSeconds(20);
                while ((await b.Svc.GetAsync(CancellationToken.None))?.State != EquipmentConnectionState.Connected) {
                    Assert.That(DateTimeOffset.UtcNow, Is.LessThan(until), "the guider never connected");
                    await Task.Delay(50);
                }
                return b;
            }

            public async ValueTask DisposeAsync() {
                Svc?.Dispose();
                Profiles?.Dispose();
                await Fake.DisposeAsync();
            }
        }

        [Test]
        public async Task An_exposure_the_guider_does_not_offer_becomes_the_closest_one_and_the_person_hears_it() {
            await using var b = await Bench.StartAsync(exposureMs: 250);
            Assert.That(b.Exposure, Is.EqualTo(200));
            Assert.That(b.Store.GetPhd2Settings().GuideExposureMs, Is.EqualTo(200), "the profile says what the guider uses");
            Assert.That(b.Told.Select(n => n.Message), Is.EqualTo(ToldOnce));
            var told = b.Told.Single();
            Assert.That((told.RelatedEntityType, told.RelatedEntityId, told.Payload?.GetRawText()),
                Is.EqualTo(("condition", "guider.exposure_replaced", """{"asked_ms":250,"used_ms":200}""")), "the app says it in its own language");

            // #2518 — the new exposure in the profile is sent once more after the connect; that push does not take the reason away.
            Assert.That(() => b.Svc.ReconcileStarts, Is.GreaterThan(0).After(20_000, 50), "the steps after the connect ran");
            Assert.That(b.Fake.ReceivedMethods.Count(m => m == "set_exposure"), Is.EqualTo(3), "asked, closest, and once more");
            Assert.That(b.Svc.RequireConnectedGuider().LastPushNotApplied.Single(n => n.Setting == "Exposure").Reason, Is.EqualTo("The Guider has no 0.25 s exposure. Ara uses 0.2 s."));

            // Halfway between two: the longer one keeps more stars.
            b.Store.PutPhd2Settings(b.Store.GetPhd2Settings() with { GuideExposureMs = 350 });
            await b.Svc.PushGuiderTuningAsync(null, CancellationToken.None);
            Assert.That((b.Exposure, b.Store.GetPhd2Settings().GuideExposureMs, b.Told.Count), Is.EqualTo((500, 500, 2)));
            Assert.That(b.Svc.RequireConnectedGuider().LastPushNotApplied.Single(n => n.Setting == "Exposure").Reason, Is.EqualTo("The Guider has no 0.35 s exposure. Ara uses 0.5 s."));

            await b.Svc.PushGuiderTuningAsync(null, CancellationToken.None);
            Assert.That(b.Told, Has.Count.EqualTo(2), "it is said once");
            Assert.That(b.Svc.RequireConnectedGuider().LastPushNotApplied.Where(n => n.Setting == "Exposure"), Is.Empty);
        }

        [Test]
        public async Task An_offered_exposure_refused_for_another_reason_stays_in_the_profile() {
            await using var b = await Bench.StartAsync(exposureMs: 1000);
            Assert.That(b.Exposure, Is.EqualTo(1000));
            b.Busy = true;
            foreach (var ms in OfferedAndNot) {
                b.Store.PutPhd2Settings(b.Store.GetPhd2Settings() with { GuideExposureMs = ms });
                await b.Svc.PushGuiderTuningAsync(null, CancellationToken.None);
                Assert.That((b.Exposure, b.Store.GetPhd2Settings().GuideExposureMs), Is.EqualTo((1000, ms)));
                Assert.That(b.Svc.RequireConnectedGuider().LastPushNotApplied.Single(n => n.Setting == "Exposure").Reason, Is.EqualTo("could not set exposure duration"));
            }
            Assert.That(b.Told, Is.Empty);
        }

        [Test]
        public async Task Ara_tunes_guiding_tries_no_other_exposure_than_the_one_it_judges() {
            await using var b = await Bench.StartAsync(exposureMs: 1000);
            IGuidingTuningRig rig = b.Svc;
            Assert.That(await rig.ApplyAsync(new GuidingTuningValues(0.7, 0.7, 4000), CancellationToken.None), Is.False);
            Assert.That((b.Exposure, b.Store.GetPhd2Settings().GuideExposureMs, b.Told.Count), Is.EqualTo((1000, 1000, 0)));
        }
    }
}
