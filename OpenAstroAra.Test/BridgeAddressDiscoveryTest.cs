#region "copyright"

/*
    Copyright (c) 2026 Open Astro and the OpenAstro Ara contributors

    This file is part of OpenAstro Ara (forked from N.I.N.A.).

    This Source Code Form is subject to the terms of the Mozilla Public
    License, v. 2.0. If a copy of the MPL was not distributed with this
    file, You can obtain one at http://mozilla.org/MPL/2.0/.
*/

#endregion "copyright"

using Moq;
using NUnit.Framework;
using OpenAstroAra.Server.Contracts;
using OpenAstroAra.Server.Services;
using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Net.Http;
using System.Text.Json;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Test {

    /// <summary>A typed AlpacaBridge address: the devices of that bridge are found although the network search does not
    /// reach it, and a bad or silent address changes nothing.</summary>
    [TestFixture]
    public class BridgeAddressDiscoveryTest {

        [TestCase("bridge", "bridge", 6800)]
        [TestCase(" 192.168.1.50 ", "192.168.1.50", 6800)]
        [TestCase("192.168.1.50:11111", "192.168.1.50", 11111)]
        [TestCase("rig.local:80", "rig.local", 80)]
        [TestCase("[fe80::1]:6801", "fe80::1", 6801)]
        [TestCase("[::1]", "::1", 6800)]
        [TestCase("fe80::1", "fe80::1", 6800)]
        public void An_address_is_a_host_with_or_without_a_port(string typed, string host, int port) {
            Assert.That(AlpacaBridgeAddress.TryParse(typed, out var h, out var p), Is.True);
            Assert.That((h, p), Is.EqualTo((host, port)));
        }

        [TestCase("")]
        [TestCase(":6800")]
        [TestCase("bridge:")]
        [TestCase("bridge:0")]
        [TestCase("bridge:65536")]
        [TestCase("bridge:x")]
        [TestCase("http://bridge:6800")]
        [TestCase("bridge/path")]
        [TestCase("user@bridge")]
        [TestCase("two words")]
        [TestCase("[bridge]:6800")]
        public void Anything_else_is_not_an_address(string typed) {
            Assert.That(AlpacaBridgeAddress.TryParse(typed, out _, out _), Is.False);
            Assert.That(AlpacaBridgeAddress.Error(typed), Is.Not.Null);
        }

        // The app checks an address while it is typed and must not allow one the rig then refuses: its rig_setup_state_test
        // reads the same file.
        [Test]
        public void The_app_and_the_rig_allow_the_same_addresses() {
            var dir = new DirectoryInfo(AppContext.BaseDirectory);
            while (dir is not null && !File.Exists(Path.Combine(dir.FullName, "OpenAstroAra.sln"))) {
                dir = dir.Parent;
            }
            using var cases = JsonDocument.Parse(File.ReadAllText(Path.Combine(dir!.FullName, "OpenAstroAra.Test", "bridge-addresses.json")));
            foreach (var (name, allowed) in new[] { ("allowed", true), ("refused", false) }) {
                foreach (var address in cases.RootElement.GetProperty(name).EnumerateArray().Select(a => a.GetString()!)) {
                    Assert.That(AlpacaBridgeAddress.TryParse(address, out _, out _), Is.EqualTo(allowed), $"\"{address}\"");
                }
            }
        }

        private sealed class Search(params DiscoveredDeviceDto[] found) : IEquipmentDiscoveryService {
            public Exception? Fails;
            public Task<IReadOnlyList<DiscoveredDeviceDto>> DiscoverAsync(DeviceType type, bool forceRefresh, CancellationToken ct) =>
                Fails is null ? Task.FromResult<IReadOnlyList<DiscoveredDeviceDto>>(found) : Task.FromException<IReadOnlyList<DiscoveredDeviceDto>>(Fails);
        }

        private static DiscoveredDeviceDto Found(string id, string host = "10.0.0.9", int number = 0) =>
            new(id, "Found " + id, DeviceType.Camera, host, host, 6800, number, false);

        private static readonly Dictionary<string, AlpacaConfiguredDevice> OnTheBridge = new() {
            ["camera/0"] = new("ZWO ASI2600MM", "cam-a"),
            ["camera/1"] = new("ZWO ASI290MM", "cam-b"),
            ["telescope/0"] = new("HAE29C", "mount"),
            ["covercalibrator/0"] = new("Flat panel", "flat"),
        };

        private static Mock<IAlpacaManagementClient> Bridge(Dictionary<string, AlpacaConfiguredDevice>? devices = null) {
            var alpaca = new Mock<IAlpacaManagementClient>();
            alpaca.Setup(a => a.GetConfiguredDevicesAsync(It.IsAny<string>(), It.IsAny<int>(), It.IsAny<CancellationToken>()))
                .ReturnsAsync(devices ?? OnTheBridge);
            return alpaca;
        }

        private static readonly string[] SearchedThenAdded = ["cam-a", "cam-b"];

        [Test]
        public async Task The_profiles_bridge_adds_the_devices_the_search_did_not_find() {
            var alpaca = Bridge();
            var discovery = new BridgeAddressDiscoveryService(new Search(Found("cam-a")), alpaca.Object, () => "192.168.1.50:7000");

            var cameras = await discovery.DiscoverAsync(DeviceType.Camera, false, CancellationToken.None);

            Assert.That(cameras.Select(d => d.UniqueId), Is.EqualTo(SearchedThenAdded));
            Assert.That(cameras[0].IpAddress, Is.EqualTo("10.0.0.9"), "the search's own answer stays");
            Assert.That(cameras[1], Is.EqualTo(new DiscoveredDeviceDto("cam-b", "ZWO ASI290MM", DeviceType.Camera,
                "192.168.1.50", "192.168.1.50", 7000, 1, false)));
            alpaca.Verify(a => a.GetConfiguredDevicesAsync("192.168.1.50", 7000, It.IsAny<CancellationToken>()), Times.Once);
        }

        [Test]
        public async Task A_flat_panel_is_found_under_both_of_its_names() {
            var discovery = new BridgeAddressDiscoveryService(new Search(), Bridge().Object, () => "bridge");
            var flat = await discovery.DiscoverAsync(DeviceType.FlatDevice, false, CancellationToken.None);
            Assert.That(flat.Single().UniqueId, Is.EqualTo("flat"));
        }

        [Test]
        public async Task The_address_the_caller_names_wins_over_the_profiles() {
            var alpaca = Bridge();
            var discovery = new ManualDeviceDiscoveryService(
                new BridgeAddressDiscoveryService(new Search(), alpaca.Object, () => "stored"));
            await discovery.DiscoverAsync(DeviceType.Camera, false, "typed:7001", CancellationToken.None);
            alpaca.Verify(a => a.GetConfiguredDevicesAsync("typed", 7001, It.IsAny<CancellationToken>()), Times.Once);
            alpaca.VerifyNoOtherCalls();
        }

        [Test]
        public async Task Without_an_address_only_the_search_runs() {
            var alpaca = Bridge();
            var discovery = new BridgeAddressDiscoveryService(new Search(Found("cam-a")), alpaca.Object, () => null);
            Assert.That(await discovery.DiscoverAsync(DeviceType.Camera, false, CancellationToken.None), Has.Count.EqualTo(1));
            alpaca.VerifyNoOtherCalls();
        }

        [Test]
        public async Task A_bridge_that_does_not_answer_leaves_the_search_as_it_is() {
            var discovery = new BridgeAddressDiscoveryService(new Search(Found("cam-a")), Bridge([]).Object, () => "gone");
            Assert.That((await discovery.DiscoverAsync(DeviceType.Camera, false, CancellationToken.None)).Single().UniqueId, Is.EqualTo("cam-a"));
        }

        [Test]
        public async Task A_search_that_fails_does_not_hide_the_bridges_devices() {
            var search = new Search { Fails = new HttpRequestException("network is unreachable") };
            var discovery = new BridgeAddressDiscoveryService(search, Bridge().Object, () => "bridge");
            Assert.That(await discovery.DiscoverAsync(DeviceType.Camera, false, CancellationToken.None), Has.Count.EqualTo(2));
            Assert.That(() => discovery.DiscoverAsync(DeviceType.Dome, false, CancellationToken.None), Throws.TypeOf<HttpRequestException>(),
                "with nothing from the bridge the failure is still the answer");
        }

        [Test]
        public async Task An_IPv6_bridge_is_dialled_with_its_brackets() {
            var discovery = new BridgeAddressDiscoveryService(new Search(), Bridge().Object, () => "[fd00::5]:6800");
            Assert.That((await discovery.DiscoverAsync(DeviceType.Telescope, false, CancellationToken.None)).Single().IpAddress, Is.EqualTo("[fd00::5]"));
        }
    }
}
