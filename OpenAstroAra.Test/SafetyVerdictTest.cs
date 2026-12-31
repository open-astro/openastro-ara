#region "copyright"

/*
    Copyright (c) 2026 - present Open Astro contributors

    This Source Code Form is subject to the terms of the Mozilla Public
    License, v. 2.0. If a copy of the MPL was not distributed with this
    file, You can obtain one at http://mozilla.org/MPL/2.0/.
*/

#endregion "copyright"

using Moq;
using NUnit.Framework;
using OpenAstroAra.Server.Contracts;
using OpenAstroAra.Server.Contracts.WsEvents;
using OpenAstroAra.Server.Services;
using OpenAstroAra.TestHarness.Alpaca;
using OpenAstroAra.TestHarness.Polling;
using System;
using System.Collections.Generic;
using System.Linq;
using System.Text.Json;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Test {

    /// <summary>#2467 — <see cref="SafetyReactionService.GetVerdictAsync"/>: what an app that was away reads.</summary>
    [TestFixture]
    public class SafetyVerdictTest {

        private static readonly string[] MonitorUnsafe = ["safety monitor reports unsafe"];
        private static readonly string[] MonitorLost = ["safety monitor reported unsafe and gives no reading now"];
        private static readonly string[] Wind = ["wind 54 km/h over the 36 km/h limit"];
        private static readonly string[] WindLost = ["wind sensor was over its limit and gives no reading now"];
        private static readonly string[] WindNotRead = ["wind sensor gives no reading"];

        private SafetyMonitorDto? monitor;
        private ObservingConditionsDto? station;
        private bool limitsOn;
        private Mock<IEquipmentSelectionStore> remembered = null!;
        private Mock<ITelescopeService> telescope = null!;
        private Mock<IProfileStore> profiles = null!;
        // What the station says it does not have. By default it measures the wind speed alone.
        private string[] lacking = null!;
        private List<JsonElement> unsafeEvents = null!;
        private SafetyReactionService service = null!;

        [SetUp]
        public void SetUp() {
            monitor = null;
            station = null;
            limitsOn = true;
            lacking = ["WindGust", "Humidity", "DewPoint"];
            var monitorService = new Mock<ISafetyMonitorService>();
            monitorService.Setup(m => m.GetAsync(It.IsAny<CancellationToken>())).ReturnsAsync(() => monitor);
            var weather = new Mock<IObservingConditionsService>();
            weather.Setup(w => w.GetAsync(It.IsAny<CancellationToken>())).ReturnsAsync(() => station);
            weather.Setup(w => w.Lacks(It.IsAny<string>())).Returns((string sensor) => lacking.Contains(sensor));
            profiles = new Mock<IProfileStore>();
            profiles.Setup(p => p.GetSafetyPolicies()).Returns(() => new SafetyPoliciesDto(
                OnUnsafe: "pause_and_park", AutoResumeWhenSafe: false, ResumeDelayMin: 1,
                MeridianFlipAuto: true, MeridianPauseMin: 2, MeridianRecenter: true, MeridianRecalGuider: false,
                OnAltitudeLimit: "pause", ParkIfNoMoreTargets: true, OnGuiderLost: "pause",
                GuiderRetryTimeoutSec: 60, SkipTargetIfRecoveryFails: false,
                WeatherTriggersEnabled: limitsOn, MaxWindKmh: 36, MaxHumidityPct: 85, MinDewDeltaC: 2.0));
            remembered = new Mock<IEquipmentSelectionStore>();
            Remember();
            telescope = new Mock<ITelescopeService>();
            unsafeEvents = [];
            var ws = new Mock<IWsBroadcaster>();
            ws.Setup(w => w.PublishAsync(WsEventCatalog.SafetyUnsafe, It.IsAny<JsonElement>(), It.IsAny<CancellationToken>()))
                .Callback<WsEvent, JsonElement, CancellationToken>((_, payload, _) => unsafeEvents.Add(payload.Clone()))
                .Returns(Task.CompletedTask);
            service = new SafetyReactionService(monitorService.Object, weather.Object, profiles.Object,
                telescope: telescope.Object, ws: ws.Object, remembered: remembered.Object);
        }

        [TearDown]
        public void TearDown() => service.Dispose();

        private void Remember(params DeviceType[] types) =>
            remembered.Setup(r => r.ReadRememberedAsync(It.IsAny<CancellationToken>())).ReturnsAsync(new RememberedEquipmentDto(
                null, Array.ConvertAll(types, t => new DiscoveredDeviceDto("d", "Device", t, "", "", 0, 0, false))));

        private static SafetyMonitorDto Monitor(bool safe, EquipmentConnectionState state = EquipmentConnectionState.Connected) =>
            new("sm1", "Cloudwatcher", state, safe, "2026-01-01T00:00:00Z");

        private static ObservingConditionsDto Station(double? windMs, EquipmentConnectionState state = EquipmentConnectionState.Connected) =>
            new("w1", "Weather", state, null, null, null, null, null, windMs, null, null, null, Safe: false, CapturedAt: "2026-01-01T00:00:00Z");

        private async Task<SafetyVerdictDto> PollAndRead() {
            await service.TickAsync();
            return await service.GetVerdictAsync(CancellationToken.None);
        }

        private async Task ExpectAsync(SafetyVerdictState state, string because) =>
            Assert.That((await PollAndRead()).State, Is.EqualTo(state), because);

        [Test]
        public async Task An_unsafe_monitor_and_a_broken_limit_are_told_with_the_reason_and_the_time() {
            monitor = Monitor(safe: false);
            var before = DateTimeOffset.UtcNow;
            var first = await PollAndRead();
            Assert.That(first.State, Is.EqualTo(SafetyVerdictState.Unsafe));
            Assert.That(first.Reasons, Is.EqualTo(MonitorUnsafe));
            Assert.That(first.Since, Is.InRange(before, DateTimeOffset.UtcNow));
            Assert.That(unsafeEvents[0].GetProperty("since").GetDateTimeOffset(), Is.EqualTo(first.Since), "the event names the same spell");

            monitor = Monitor(safe: true);
            station = Station(windMs: 15);
            var onlyWind = await PollAndRead();
            Assert.That(onlyWind.State, Is.EqualTo(SafetyVerdictState.Unsafe), "a limit alone makes it unsafe");
            Assert.That(onlyWind.Reasons, Is.EqualTo(Wind));
            Assert.That(onlyWind.Since, Is.EqualTo(first.Since), "it was not safe in between");
        }

        [Test]
        public async Task A_new_change_to_unsafe_has_a_new_time() {
            monitor = Monitor(safe: false);
            var first = await PollAndRead();
            monitor = Monitor(safe: true);
            await ExpectAsync(SafetyVerdictState.Safe, "the monitor reads safe");
            monitor = Monitor(safe: false);
            Assert.That((await PollAndRead()).Since, Is.GreaterThan(first.Since!));
        }

        [Test]
        public async Task A_source_that_is_lost_after_unsafe_keeps_the_verdict_and_says_so() {
            monitor = Monitor(safe: false);
            station = Station(windMs: 15);
            var first = await PollAndRead();
            monitor = Monitor(safe: false, EquipmentConnectionState.Error);
            station = Station(windMs: null);
            var lost = await PollAndRead();
            Assert.That(lost.State, Is.EqualTo(SafetyVerdictState.Unsafe));
            Assert.That(lost.Reasons, Is.EqualTo((string[])[.. MonitorLost, .. WindLost]));
            Assert.That(lost.Since, Is.EqualTo(first.Since));
        }

        [Test]
        public async Task Safe_needs_every_source_that_watches() {
            monitor = Monitor(safe: true);
            await ExpectAsync(SafetyVerdictState.Safe, "no station, and none is remembered");
            station = Station(windMs: null, EquipmentConnectionState.Error);
            await ExpectAsync(SafetyVerdictState.Unknown, "the station does not answer");
            station = Station(windMs: 1);
            await ExpectAsync(SafetyVerdictState.Safe, "both read safe");
            monitor = Monitor(safe: false, EquipmentConnectionState.Error);
            await ExpectAsync(SafetyVerdictState.Unknown, "the monitor does not answer");
        }

        [Test]
        public async Task A_station_that_lacks_the_sensors_of_the_limits_does_not_watch() {
            monitor = Monitor(safe: true);
            lacking = ["WindSpeed", .. lacking];
            station = Station(windMs: null) with { SkyQualityMagArcsec2 = 21 };
            await ExpectAsync(SafetyVerdictState.Safe, "the monitor alone watches");
            monitor = null;
            await ExpectAsync(SafetyVerdictState.NotWatched, "a sky meter is no weather limit");
        }

        [Test]
        public async Task A_sensor_of_a_limit_that_fails_or_was_not_read_yet_is_not_known_and_is_named() {
            monitor = Monitor(safe: true);
            station = Station(windMs: null);
            Assert.That((await PollAndRead()).Reasons, Is.EqualTo(WindNotRead));
            await ExpectAsync(SafetyVerdictState.Unknown, "the wind sensor gives nothing, and the station does not lack it");
            station = Station(windMs: 1);
            await ExpectAsync(SafetyVerdictState.Safe, "the limits of the sensors it lacks do not count");
            lacking = ["WindGust", "DewPoint"];
            await ExpectAsync(SafetyVerdictState.Unknown, "the wind is fine and the humidity sensor fails");
            station = Station(windMs: 15);
            var unsafeWind = await PollAndRead();
            Assert.That(unsafeWind.State, Is.EqualTo(SafetyVerdictState.Unsafe), "a number over its limit counts, whatever the others do");
            Assert.That(unsafeWind.Reasons, Is.EqualTo(Wind));
        }

        [TestCase(false, TestName = "{m}(the humidity sensor is lacking)")]
        [TestCase(true, TestName = "{m}(the humidity sensor answers)")]
        public async Task A_restart_with_a_failing_wind_sensor_does_not_read_safe(bool humidityAnswers) {
            await using var device = ScriptedAlpacaDevice.Start(path => path.Split('/')[^1] switch {
                "temperature" => "12.5",
                "pressure" => "1010",
                "humidity" when humidityAnswers => "40",
                "windspeed" => ScriptedAlpacaDevice.Error(0x402, "Value not set"),
                "humidity" or "dewpoint" or "windgust" => ScriptedAlpacaDevice.NotImplemented("no such sensor"),
                _ => null,
            });
            using var weather = new ObservingConditionsService { RefreshPeriod = TimeSpan.FromMilliseconds(20) };
            await weather.ConnectAsync(new ConnectRequestDto(new DiscoveredDeviceDto(
                "w1", "Weather", DeviceType.ObservingConditions, "127.0.0.1", "127.0.0.1", device.BaseUri.Port, 0, false)), null, CancellationToken.None);
            await Poll.UntilAsync(() => weather.IsCleanlyConnected, TimeSpan.FromSeconds(10), "the first read of the station");
            var monitorService = new Mock<ISafetyMonitorService>();
            monitorService.Setup(m => m.GetAsync(It.IsAny<CancellationToken>())).ReturnsAsync(Monitor(safe: true));
            using var restarted = new SafetyReactionService(monitorService.Object, weather, profiles.Object);

            await restarted.TickAsync();
            var verdict = await restarted.GetVerdictAsync(CancellationToken.None);
            Assert.That(verdict.State, Is.EqualTo(SafetyVerdictState.Unknown));
            Assert.That(verdict.Reasons, Is.EqualTo(WindNotRead));
        }

        [Test]
        public async Task The_verdict_stays_unsafe_until_the_reaction_ends() {
            var park = new TaskCompletionSource<OperationAcceptedDto>();
            telescope.Setup(t => t.ParkAsync(It.IsAny<ParkRequestDto>(), It.IsAny<string?>(), It.IsAny<CancellationToken>())).Returns(park.Task);
            monitor = Monitor(safe: false);
            var reaction = service.TickAsync();
            var first = await service.GetVerdictAsync(CancellationToken.None);
            foreach (var (reads, state) in new[] {
                (true, EquipmentConnectionState.Connected), (false, EquipmentConnectionState.Connected),
                (false, EquipmentConnectionState.Disconnected), (true, EquipmentConnectionState.Connected),
            }) {
                monitor = Monitor(reads, state);
                var during = await PollAndRead();
                Assert.That(during.State, Is.EqualTo(SafetyVerdictState.Unsafe), "no event has said that it is over");
                Assert.That(during.Since, Is.EqualTo(first.Since), "no event has named another spell");
                Assert.That(during.Reasons, Is.EqualTo(MonitorUnsafe));
            }
            Assert.That(reaction.IsCompleted, Is.False);
            park.SetResult(null!);
            await reaction;
            Assert.That((await service.GetVerdictAsync(CancellationToken.None)).State, Is.EqualTo(SafetyVerdictState.Safe));

            monitor = Monitor(safe: false);
            var next = await PollAndRead();
            Assert.That(next.Since, Is.GreaterThan(first.Since!));
            Assert.That(unsafeEvents, Has.Count.EqualTo(2), "each spell has its event");
        }

        [Test]
        public async Task A_remembered_source_that_is_not_back_after_a_restart_is_not_known() {
            Assert.That((await service.GetVerdictAsync(CancellationToken.None)).State, Is.EqualTo(SafetyVerdictState.Unknown), "no poll yet");
            Remember(DeviceType.SafetyMonitor, DeviceType.ObservingConditions);
            await ExpectAsync(SafetyVerdictState.Unknown, "both are still to come");
            monitor = Monitor(safe: true);
            await ExpectAsync(SafetyVerdictState.Unknown, "the station is still to come");
            limitsOn = false;
            await ExpectAsync(SafetyVerdictState.Safe, "the station does not count without the limits");
        }

        [Test]
        public async Task A_list_of_remembered_devices_that_cannot_be_read_is_not_known() {
            remembered.Setup(r => r.ReadRememberedAsync(It.IsAny<CancellationToken>())).ThrowsAsync(new RememberedEquipmentUnreadableException());
            await ExpectAsync(SafetyVerdictState.Unknown, "nobody can tell whether a monitor is still to come");
        }

        [Test]
        public async Task Nothing_watches_once_the_person_took_the_sources_away() {
            Remember(DeviceType.SafetyMonitor, DeviceType.ObservingConditions);
            monitor = Monitor(safe: false);
            station = Station(windMs: 15);
            var first = await PollAndRead();
            monitor = Monitor(safe: false, EquipmentConnectionState.Disconnected);
            limitsOn = false;
            await ExpectAsync(SafetyVerdictState.NotWatched, "disconnected, and the limits are off");
            monitor = Monitor(safe: false);
            Assert.That((await PollAndRead()).Since, Is.GreaterThan(first.Since!), "connected again and unsafe: a new spell");
        }

        [Test]
        public async Task Reading_the_verdict_starts_no_reaction() {
            monitor = Monitor(safe: false);
            await service.GetVerdictAsync(CancellationToken.None);
            Assert.That(unsafeEvents, Is.Empty);
            telescope.VerifyNoOtherCalls();

            await service.TickAsync();
            telescope.Invocations.Clear();
            for (var i = 0; i < 3; i++) {
                await service.GetVerdictAsync(CancellationToken.None);
            }
            Assert.That(unsafeEvents, Has.Count.EqualTo(1), "from the poll alone");
            telescope.VerifyNoOtherCalls();
        }
    }
}
