#region "copyright"

/*
    Copyright (c) 2026 Open Astro and the OpenAstro Ara contributors

    This file is part of OpenAstro Ara (forked from N.I.N.A.).

    This Source Code Form is subject to the terms of the Mozilla Public
    License, v. 2.0. If a copy of the MPL was not distributed with this
    file, You can obtain one at http://mozilla.org/MPL/2.0/.
*/

#endregion "copyright"

using Microsoft.Extensions.Logging;
using Moq;
using NUnit.Framework;
using OpenAstroAra.Equipment.Interfaces;
using OpenAstroAra.Core.Model;
using OpenAstroAra.Equipment.Equipment.MyTelescope;
using OpenAstroAra.Equipment.Interfaces.Mediator;
using OpenAstroAra.Sequencer.SequenceItem.Telescope;
using OpenAstroAra.Server.Contracts;
using OpenAstroAra.Server.Services;
using OpenAstroAra.TestHarness.Alpaca;
using System;
using System.Collections.Concurrent;
using System.Diagnostics;
using System.Linq;
using System.Threading;
using System.Threading.Tasks;
using DeviceType = OpenAstroAra.Server.Contracts.DeviceType;

namespace OpenAstroAra.Test {

    /// <summary>Rig night 2026-12-15: after a 4 s mount dropout Ara reconnected while the bridge still answered its
    /// latched fault. The tracking rates were read once, the read threw, the empty list was kept for the session, and
    /// Set Tracking then failed with "Tracking mode not supported by the mount".</summary>
    [TestFixture]
    [Category("IO")] // loopback scripted Alpaca device
    public class TelescopeCapabilityRereadTest {

        private const string NightFault = "iOptron mount communications compromised: no valid reply to the state poll (3 consecutive failures)";
        private static readonly TimeSpan Tick = TimeSpan.FromMilliseconds(50);
        private static readonly string[] MappedNames = ["Sidereal", "Lunar", "Solar", "King"];
        private static readonly string[] LunarAndSolar = ["Lunar", "Solar"];

        private static DiscoveredDeviceDto Device(ScriptedAlpacaDevice box) => new(
            UniqueId: "mount-under-test", Name: "Bench mount", Type: DeviceType.Telescope,
            HostName: box.BaseUri.Host, IpAddress: box.BaseUri.Host, IpPort: box.BaseUri.Port,
            AlpacaDeviceNumber: 0, UseHttps: false);

        private static Func<string, string?> Mount(Func<string> position, Func<string> rates, Func<string>? canSetTracking = null) => path =>
            path.EndsWith("/slewing", StringComparison.Ordinal) ? "false"
            : path.EndsWith("/tracking", StringComparison.Ordinal) ? "true"
            : path.EndsWith("/atpark", StringComparison.Ordinal) ? "false"
            : path.EndsWith("/athome", StringComparison.Ordinal) ? "false"
            : path.EndsWith("/supportedactions", StringComparison.Ordinal) ? "[]"
            : path.EndsWith("/alignmentmode", StringComparison.Ordinal) ? "2"
            : path.EndsWith("/axisrates", StringComparison.Ordinal) ? "[{\"Minimum\":0,\"Maximum\":4}]"
            : path.EndsWith("/focallength", StringComparison.Ordinal) ? ScriptedAlpacaDevice.NotImplemented("FocalLength")
            : path.EndsWith("/aperturediameter", StringComparison.Ordinal) ? ScriptedAlpacaDevice.NotImplemented("ApertureDiameter")
            : path.EndsWith("/cansettracking", StringComparison.Ordinal) ? canSetTracking?.Invoke() ?? "true"
            : path.EndsWith("/trackingrates", StringComparison.Ordinal) ? rates()
            : path.EndsWith("/trackingrate", StringComparison.Ordinal) ? "0"
            : path.EndsWith("/rightascension", StringComparison.Ordinal) ? position()
            : path.EndsWith("/declination", StringComparison.Ordinal) ? position()
            : null;

        private static async Task WaitForAsync(Func<bool> condition, string failure) {
            var sw = Stopwatch.StartNew();
            while (sw.Elapsed < TimeSpan.FromSeconds(15)) {
                if (condition()) {
                    return;
                }
                await Task.Delay(20);
            }
            Assert.Fail(failure);
        }

        private static TelescopeDto? Dto(TelescopeService svc) => svc.GetAsync(CancellationToken.None).Result;

        private static TelescopeInfo Info(TelescopeService svc) => ((ITelescopeMediator)svc).GetInfo();

        private static int RateReads(ScriptedAlpacaDevice box) => box.Gets.Count(p => p.EndsWith("/trackingrates", StringComparison.Ordinal));

        private static int PositionReads(ScriptedAlpacaDevice box) => box.Gets.Count(p => p.EndsWith("/rightascension", StringComparison.Ordinal));

        private static SetTracking Step(TelescopeService svc, TrackingMode mode) => new(svc) { TrackingMode = mode };

        private sealed class Lines : ILogger<TelescopeService> {
            public ConcurrentQueue<string> All { get; } = new();
            public IDisposable? BeginScope<TState>(TState state) where TState : notnull => null;
            public bool IsEnabled(LogLevel logLevel) => true;
            public void Log<TState>(LogLevel logLevel, EventId eventId, TState state, Exception? exception, Func<TState, Exception?, string> formatter) =>
                All.Enqueue(formatter(state, exception));
            public int Count(string text) => All.Count(l => l.Contains(text, StringComparison.Ordinal));
        }

        [Test]
        public async Task A_reconnect_onto_a_still_latched_bridge_gets_its_tracking_rates_once_the_bridge_answers() {
            var position = "6.0";
            var rates = "[0,1,2,3,4]";
            var canSet = "true";
            await using var box = ScriptedAlpacaDevice.Start(Mount(() => Volatile.Read(ref position), () => Volatile.Read(ref rates), () => Volatile.Read(ref canSet)));
            using var svc = new TelescopeService { RefreshPeriod = Tick };
            await svc.ConnectAsync(new ConnectRequestDto(Device(box)), null, CancellationToken.None);
            await WaitForAsync(() => Dto(svc)?.Capabilities?.SupportedSiderealRates.Count == 5, "the healthy mount never listed its five rates");

            // The dropout: every read answers the bridge's latched fault, and the tick trips the mount to Error.
            var latched = ScriptedAlpacaDevice.Error(NightFault);
            Volatile.Write(ref rates, latched);
            Volatile.Write(ref canSet, latched);
            Volatile.Write(ref position, latched);
            await WaitForAsync(() => Dto(svc)?.State == EquipmentConnectionState.Error, "the latched fault never tripped the mount");

            // The ladder's reconnect while the bridge is still latched: the first reads all fail.
            await svc.ConnectAsync(new ConnectRequestDto(Device(box)), null, CancellationToken.None);
            await WaitForAsync(() => Dto(svc)?.Capabilities is not null, "never reconnected");
            Assert.That(Step(svc, TrackingMode.Sidereal).Validate(), Is.False, "nothing is known about the mount yet");
            var step = Step(svc, TrackingMode.Sidereal);
            step.Validate();
            Assert.That(step.Issues.Single(), Does.Contain("could not read from the mount").And.Not.Contain("not supported"));

            Volatile.Write(ref rates, "[0,1,2,3,4]");
            Volatile.Write(ref canSet, "true");
            Volatile.Write(ref position, "6.0");
            await WaitForAsync(() => Dto(svc)?.Capabilities?.SupportedSiderealRates.Count == 5, "the rates stayed empty until the next connect");
            Assert.That(Dto(svc)!.Capabilities!.SupportedSiderealRates.Take(4), Is.EqualTo(MappedNames));
            Assert.That(Dto(svc)!.Capabilities!.CanSetTracking, Is.True, "the other abilities come from the same read");
            Assert.That(Step(svc, TrackingMode.Sidereal).Validate(), Is.True);
        }

        [Test]
        public async Task A_tracking_rates_read_that_throws_once_fills_in_without_a_reconnect_and_is_logged_once() {
            var reads = 0;
            await using var box = ScriptedAlpacaDevice.Start(Mount(() => "6.0",
                () => Interlocked.Increment(ref reads) <= 2 ? ScriptedAlpacaDevice.Error("serial port busy") : "[0,1,2]"));
            var log = new Lines();
            using var svc = new TelescopeService(log) { RefreshPeriod = Tick };
            await svc.ConnectAsync(new ConnectRequestDto(Device(box)), null, CancellationToken.None);
            await WaitForAsync(() => Dto(svc)?.Capabilities?.SupportedSiderealRates.Count == 3, "the rates were never read again");
            Assert.That(log.Count("serial port busy"), Is.EqualTo(1), "the reason is logged once, not once per try");

            // Answered: the abilities are settled and are not read again on every tick.
            var settled = RateReads(box);
            var since = PositionReads(box);
            await WaitForAsync(() => PositionReads(box) >= since + 4, "the ticks stopped");
            Assert.That(RateReads(box), Is.EqualTo(settled));
        }

        [Test]
        public async Task Rates_that_never_answer_still_allow_Sidereal_and_the_retries_stop() {
            await using var box = ScriptedAlpacaDevice.Start(Mount(() => "6.0", () => ScriptedAlpacaDevice.Error("not today")));
            using var svc = new TelescopeService { RefreshPeriod = Tick, CapabilityRereadWindow = TimeSpan.FromMilliseconds(300) };
            await svc.ConnectAsync(new ConnectRequestDto(Device(box)), null, CancellationToken.None);
            await WaitForAsync(() => RateReads(box) >= 2, "the read was never tried again");
            Assert.That(Step(svc, TrackingMode.Sidereal).Validate(), Is.True, "every mount that can track does so at the sidereal rate");

            // Another rate stays refused, and the reason says the read failed, not that the mount lacks it.
            var lunar = Step(svc, TrackingMode.Lunar);
            Assert.That(lunar.Validate(), Is.False);
            Assert.That(lunar.Issues.Single(), Does.Contain("could not read from the mount").And.Not.Contain("not supported"));

            await Task.Delay(600); // past the window: the last try may still be on the wire before this
            var after = RateReads(box);
            var since = PositionReads(box);
            await WaitForAsync(() => PositionReads(box) >= since + 4, "the ticks stopped");
            Assert.That(RateReads(box), Is.EqualTo(after), "a driver that never answers is not polled for ever");
        }

        [Test]
        public async Task A_mount_that_lists_only_Lunar_and_Solar_still_refuses_Sidereal() {
            await using var box = ScriptedAlpacaDevice.Start(Mount(() => "6.0", () => "[1,2]"));
            using var svc = new TelescopeService { RefreshPeriod = Tick };
            await svc.ConnectAsync(new ConnectRequestDto(Device(box)), null, CancellationToken.None);
            await WaitForAsync(() => Dto(svc)?.Capabilities?.SupportedSiderealRates.Count == 2, "the rates were never read");
            var step = Step(svc, TrackingMode.Sidereal);
            Assert.That(step.Validate(), Is.False);
            Assert.That(step.Issues.Single(), Does.Contain("not supported"));
            Assert.That(Info(svc).TrackingModesUnread, Is.False);
        }

        [Test]
        public async Task Reading_one_mounts_rates_loses_nothing_while_another_list_is_being_walked() {
            // The bad order behind "the rates were never read": the Alpaca client keeps the place of every walk in one
            // field for the process, so a walk that starts while another is half way moves the other one's place.
            await using var box = ScriptedAlpacaDevice.Start(Mount(() => "6.0", () => "[1,2]"));
            using var other = AlpacaTelescopeDevice.Create(Device(box));
            using var mount = AlpacaTelescopeDevice.Create(Device(box));
            var half = other.TrackingRates.GetEnumerator();
            Assert.That(half.MoveNext(), Is.True);

            Assert.That(TelescopeService.TrackingRateNames(mount.TrackingRates), Is.EqualTo(LunarAndSolar));

            Assert.That(half.MoveNext(), Is.True, "the other walk is still half way");
            Assert.That(half.Current?.ToString(), Is.EqualTo("Solar"));
        }

        [TestCase(TrackingMode.Sidereal, true)]
        [TestCase(TrackingMode.Lunar, false)]
        public async Task A_mount_that_has_no_tracking_rate_to_set_can_still_be_told_to_track(TrackingMode mode, bool works) {
            var mount = Mount(() => "6.0", () => "[0,1]");
            await using var box = ScriptedAlpacaDevice.Start(mount,
                path => path.EndsWith("/trackingrate", StringComparison.Ordinal) ? ScriptedAlpacaDevice.NotImplemented("TrackingRate") : null);
            using var svc = new TelescopeService { RefreshPeriod = Tick };
            await svc.ConnectAsync(new ConnectRequestDto(Device(box)), null, CancellationToken.None);
            await WaitForAsync(() => Dto(svc)?.Capabilities?.SupportedSiderealRates.Count == 2, "the rates were never read");

            Assert.That(((ITelescopeMediator)svc).SetTrackingMode(mode), Is.EqualTo(works));
            Assert.That(box.Puts.Count(p => p.Path.EndsWith("/tracking", StringComparison.Ordinal)), Is.EqualTo(works ? 1 : 0));
        }

        [Test]
        public async Task A_tracking_command_the_mount_refuses_fails_the_step() {
            var info = new TelescopeInfo { Connected = true };
            info.TrackingModes.Add(TrackingMode.Sidereal);
            var mount = new Mock<ITelescopeMediator>();
            mount.Setup(m => m.GetInfo()).Returns(info);
            mount.Setup(m => m.SetTrackingMode(TrackingMode.Sidereal)).Returns(false);
            var step = new SetTracking(mount.Object) { TrackingMode = TrackingMode.Sidereal };
            await Assert.ThrowsAsync<SequenceEntityFailedException>(() => step.Execute(null!, CancellationToken.None));

            mount.Setup(m => m.SetTrackingMode(TrackingMode.Sidereal)).Returns(true);
            await Assert.DoesNotThrowAsync(() => step.Execute(null!, CancellationToken.None));
        }
    }
}
