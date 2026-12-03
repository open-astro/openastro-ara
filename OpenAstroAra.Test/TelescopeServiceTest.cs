#region "copyright"

/*
    Copyright (c) 2026 Open Astro and the OpenAstro Ara contributors

    This file is part of OpenAstro Ara (forked from N.I.N.A.).

    This Source Code Form is subject to the terms of the Mozilla Public
    License, v. 2.0. If a copy of the MPL was not distributed with this
    file, You can obtain one at http://mozilla.org/MPL/2.0/.
*/

#endregion "copyright"

using NUnit.Framework;
using OpenAstroAra.Server.Contracts;
using OpenAstroAra.Server.Services;
using System;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Test {

    /// <summary>
    /// Sim-free unit coverage for <see cref="TelescopeService"/> — the ninth real device service
    /// (control actions: slew/sync, park/unpark, set-tracking, abort-slew). Mirrors the prior suites;
    /// the live happy path lives in the <c>[Category("Integration")]</c> companion test.
    /// </summary>
    [TestFixture]
    public class TelescopeServiceTest {

        // 2026-12-03 — where a mount that stopped tracking points, east (negative) or west of the meridian.
        [Test]
        public void HourAngleHours_is_sidereal_time_minus_the_JNow_right_ascension() {
            var east = new OpenAstroAra.Astrometry.Coordinates(OpenAstroAra.Astrometry.Angle.ByHours(7),
                OpenAstroAra.Astrometry.Angle.ByDegree(20), OpenAstroAra.Astrometry.Epoch.JNOW);
            Assert.That(TelescopeService.HourAngleHours(east, 6.0), Is.EqualTo(-1.0).Within(1e-9), "an hour east of the meridian");

            var acrossZero = new OpenAstroAra.Astrometry.Coordinates(OpenAstroAra.Astrometry.Angle.ByHours(23.5),
                OpenAstroAra.Astrometry.Angle.ByDegree(20), OpenAstroAra.Astrometry.Epoch.JNOW);
            Assert.That(TelescopeService.HourAngleHours(acrossZero, 0.5), Is.EqualTo(1.0).Within(1e-9), "wrapped to -12..12 h");

            Assert.That(TelescopeService.HourAngleHours(null, 6.0), Is.Null, "no position, no hour angle");
        }

        [Test]
        public async Task ForgetAsync_with_no_device_retained_returns_false() {
            using var svc = new TelescopeService();
            Assert.That(await svc.ForgetAsync(CancellationToken.None), Is.False);
        }

        [Test]
        public async Task ForgetAsync_after_a_disconnect_drops_the_retained_device() {
            using var svc = new TelescopeService();
            var dead = new DiscoveredDeviceDto("uid", "U", DeviceType.Telescope, "127.0.0.1", "127.0.0.1", 1, 0, false);
            await svc.ConnectAsync(new ConnectRequestDto(dead), null, CancellationToken.None);
            // Disconnect supersedes the in-flight connect (generation bump), so no settle poll is needed.
            await svc.DisconnectAsync(null, CancellationToken.None);
            var retained = await svc.GetAsync(CancellationToken.None);
            Assert.That(retained, Is.Not.Null, "retained after disconnect");
            Assert.That(retained!.State, Is.EqualTo(EquipmentConnectionState.Disconnected));

            Assert.That(await svc.ForgetAsync(CancellationToken.None), Is.True);

            // The card's Remove: the status GET reads 404 again, as before any device was selected.
            Assert.That(await svc.GetAsync(CancellationToken.None), Is.Null);
        }

        [Test]
        public async Task ForgetAsync_while_connecting_throws_InvalidOperation() {
            using var svc = new TelescopeService();
            var dead = new DiscoveredDeviceDto("uid", "U", DeviceType.Telescope, "127.0.0.1", "127.0.0.1", 1, 0, false);
            await svc.ConnectAsync(new ConnectRequestDto(dead), null, CancellationToken.None);
            // ConnectAsync sets Connecting synchronously; the live states refuse a removal (→ 409).
            await Assert.ThrowsAsync<InvalidOperationException>(() => svc.ForgetAsync(CancellationToken.None));
            await svc.DisconnectAsync(null, CancellationToken.None); // supersede the dead connect before dispose
        }

        [Test]
        public async Task GetAsync_is_null_before_any_device_is_selected() {
            using var svc = new TelescopeService();
            Assert.That(await svc.GetAsync(CancellationToken.None), Is.Null);
        }

        [Test]
        public async Task ConnectAsync_to_an_unreachable_device_ends_in_Error() {
            using var svc = new TelescopeService();
            var dead = new DiscoveredDeviceDto(
                "unit-test-uid", "Unreachable Mount", DeviceType.Telescope,
                "127.0.0.1", "127.0.0.1", 1, 0, false);
            await svc.ConnectAsync(new ConnectRequestDto(dead), null, CancellationToken.None);
            var dto = await PollUntilNotConnectingAsync(svc);
            Assert.That(dto, Is.Not.Null);
            Assert.That(dto!.State, Is.EqualTo(EquipmentConnectionState.Error));
        }

        [Test]
        public async Task Connection_lifecycle_publishes_the_equipment_events() {
            // §60.9 — SetState is the choke point: Connecting → (Error on the
            // unreachable device) → Disconnected each publish, with the notable
            // states also emitting their alias event; a same-state re-set does not.
            var broadcaster = new RecordingWsBroadcaster();
            using var svc = new TelescopeService(
                events: new EquipmentEventPublisher(broadcaster));
            var dead = new DiscoveredDeviceDto(
                "uid-evt", "Unreachable Mount", DeviceType.Telescope, "127.0.0.1", "127.0.0.1", 1, 0, false);

            await svc.ConnectAsync(new ConnectRequestDto(dead), null, CancellationToken.None);
            Assert.That(broadcaster.Snapshot(), Is.EqualTo(ConnectingOnly),
                "Connecting has no alias event");

            await PollUntilNotConnectingAsync(svc);
            Assert.That(broadcaster.Snapshot(), Is.EqualTo(ThroughError),
                "the unreachable device ends in Error + its alias");

            await svc.DisconnectAsync(null, CancellationToken.None);
            var afterDisconnect = broadcaster.Snapshot();
            Assert.That(afterDisconnect, Is.EqualTo(ThroughDisconnect));

            // Dedupe guard: a second disconnect is a same-state re-set → silent.
            await svc.DisconnectAsync(null, CancellationToken.None);
            Assert.That(broadcaster.Snapshot(), Is.EqualTo(afterDisconnect));
        }

        private static readonly string[] ConnectingOnly = { "equipment.state_changed" };
        private static readonly string[] ThroughError = {
            "equipment.state_changed",
            "equipment.state_changed", "equipment.connection_failed",
        };
        private static readonly string[] ThroughDisconnect = {
            "equipment.state_changed",
            "equipment.state_changed", "equipment.connection_failed",
            "equipment.state_changed", "equipment.disconnected",
        };

        private sealed class RecordingWsBroadcaster : IWsBroadcaster {
            private readonly System.Collections.Generic.List<string> _events = new();
            public long CurrentSequence => _events.Count;
            public string[] Snapshot() { lock (_events) { return _events.ToArray(); } }
            public Task PublishAsync(OpenAstroAra.Server.Contracts.WsEvents.WsEvent eventType, System.Text.Json.JsonElement payload, CancellationToken ct) {
                lock (_events) { _events.Add(eventType); }
                return Task.CompletedTask;
            }
        }

        [Test]
        public async Task DisconnectAsync_after_a_failed_connect_returns_to_Disconnected() {
            using var svc = new TelescopeService();
            var dead = new DiscoveredDeviceDto("uid", "U", DeviceType.Telescope, "127.0.0.1", "127.0.0.1", 1, 0, false);
            await svc.ConnectAsync(new ConnectRequestDto(dead), null, CancellationToken.None);
            await PollUntilNotConnectingAsync(svc);
            await svc.DisconnectAsync(null, CancellationToken.None);
            var dto = await svc.GetAsync(CancellationToken.None);
            Assert.That(dto!.State, Is.EqualTo(EquipmentConnectionState.Disconnected));
        }

        [Test]
        public void SlewAsync_when_not_connected_throws_InvalidOperation() {
            using var svc = new TelescopeService();
            Assert.Throws<InvalidOperationException>(
                () => { _ = svc.SlewAsync(new SlewRequestDto(12.0, 45.0), null, CancellationToken.None); });
        }

        [Test]
        public void SlewAsync_with_out_of_range_coordinates_throws_ArgumentOutOfRange() {
            using var svc = new TelescopeService();
            // Range is validated before the connected check, so these fire without a sim.
            Assert.Throws<ArgumentOutOfRangeException>(
                () => { _ = svc.SlewAsync(new SlewRequestDto(24.0, 0.0), null, CancellationToken.None); }, "RA 24h wraps");
            Assert.Throws<ArgumentOutOfRangeException>(
                () => { _ = svc.SlewAsync(new SlewRequestDto(-0.1, 0.0), null, CancellationToken.None); });
            Assert.Throws<ArgumentOutOfRangeException>(
                () => { _ = svc.SlewAsync(new SlewRequestDto(0.0, 90.1), null, CancellationToken.None); });
            Assert.Throws<ArgumentOutOfRangeException>(
                () => { _ = svc.SlewAsync(new SlewRequestDto(0.0, -90.1), null, CancellationToken.None); });
        }

        [Test]
        public void ParkAsync_when_not_connected_throws_InvalidOperation() {
            using var svc = new TelescopeService();
            Assert.Throws<InvalidOperationException>(
                () => { _ = svc.ParkAsync(new ParkRequestDto(), null, CancellationToken.None); });
        }

        [Test]
        public void UnparkAsync_when_not_connected_throws_InvalidOperation() {
            using var svc = new TelescopeService();
            Assert.Throws<InvalidOperationException>(
                () => { _ = svc.UnparkAsync(null, CancellationToken.None); });
        }

        [Test]
        public void FindHomeAsync_when_not_connected_throws_InvalidOperation() {
            using var svc = new TelescopeService();
            Assert.Throws<InvalidOperationException>(
                () => { _ = svc.FindHomeAsync(null, CancellationToken.None); });
        }

        [Test]
        public async Task MoveAxisAsync_when_not_connected_throws_InvalidOperation() {
            using var svc = new TelescopeService();
            await Assert.ThrowsAsync<InvalidOperationException>(
                () => svc.MoveAxisAsync(0, 1.5, null, CancellationToken.None));
        }

        [Test]
        public async Task SetTrackingAsync_when_not_connected_throws_InvalidOperation() {
            using var svc = new TelescopeService();
            await Assert.ThrowsAsync<InvalidOperationException>(() => svc.SetTrackingAsync(true, CancellationToken.None));
        }

        [Test]
        public async Task AbortSlewAsync_when_not_connected_throws_InvalidOperation() {
            using var svc = new TelescopeService();
            await Assert.ThrowsAsync<InvalidOperationException>(() => svc.AbortSlewAsync(CancellationToken.None));
        }

        [Test]
        public void IsCoordinateOutOfRange_enforces_ra_0_to_24_and_dec_minus90_to_90() {
            Assert.That(TelescopeService.IsCoordinateOutOfRange(0, 0), Is.False);
            Assert.That(TelescopeService.IsCoordinateOutOfRange(23.999, 89.9), Is.False);
            Assert.That(TelescopeService.IsCoordinateOutOfRange(0, 90), Is.False, "+90 (north pole) is valid");
            Assert.That(TelescopeService.IsCoordinateOutOfRange(0, -90), Is.False, "-90 (south pole) is valid");
            Assert.That(TelescopeService.IsCoordinateOutOfRange(24, 0), Is.True, "24h wraps to 0");
            Assert.That(TelescopeService.IsCoordinateOutOfRange(-0.01, 0), Is.True);
            Assert.That(TelescopeService.IsCoordinateOutOfRange(0, 90.01), Is.True);
            Assert.That(TelescopeService.IsCoordinateOutOfRange(0, -90.01), Is.True);
        }

        [Test]
        public void IsCoordinateOutOfRange_refuses_non_finite_values() {
            // #2075 — every ordered comparison with NaN is false, so NaN used to pass as in range.
            Assert.That(TelescopeService.IsCoordinateOutOfRange(double.NaN, 0), Is.True);
            Assert.That(TelescopeService.IsCoordinateOutOfRange(0, double.NaN), Is.True);
            Assert.That(TelescopeService.IsCoordinateOutOfRange(double.PositiveInfinity, 0), Is.True);
            Assert.That(TelescopeService.IsCoordinateOutOfRange(0, double.NegativeInfinity), Is.True);
        }

        [Test]
        public void ConnectAsync_after_Dispose_throws_ObjectDisposedException() {
            var svc = new TelescopeService();
            svc.Dispose();
            var dead = new DiscoveredDeviceDto("uid", "D", DeviceType.Telescope, "127.0.0.1", "127.0.0.1", 1, 0, false);
            Assert.Throws<ObjectDisposedException>(
                () => { _ = svc.ConnectAsync(new ConnectRequestDto(dead), null, CancellationToken.None); });
        }

        [Test]
        public void DisconnectAsync_after_Dispose_throws_ObjectDisposedException() {
            var svc = new TelescopeService();
            svc.Dispose();
            Assert.Throws<ObjectDisposedException>(
                () => { _ = svc.DisconnectAsync(null, CancellationToken.None); });
        }

        [Test]
        public async Task GetAsync_after_Dispose_throws_ObjectDisposedException() {
            var svc = new TelescopeService();
            svc.Dispose();
            await Assert.ThrowsAsync<ObjectDisposedException>(() => svc.GetAsync(CancellationToken.None));
        }

        [Test]
        public void SlewAsync_after_Dispose_throws_ObjectDisposedException() {
            var svc = new TelescopeService();
            svc.Dispose();
            // Out-of-range coordinates, but the dispose check runs first, so ObjectDisposedException
            // wins over ArgumentOutOfRangeException (ordering aligned with the other services).
            Assert.Throws<ObjectDisposedException>(
                () => { _ = svc.SlewAsync(new SlewRequestDto(24.0, 0.0), null, CancellationToken.None); });
        }

        [Test]
        public void ParkAsync_after_Dispose_throws_ObjectDisposedException() {
            var svc = new TelescopeService();
            svc.Dispose();
            Assert.Throws<ObjectDisposedException>(
                () => { _ = svc.ParkAsync(new ParkRequestDto(), null, CancellationToken.None); });
        }

        [Test]
        public void UnparkAsync_after_Dispose_throws_ObjectDisposedException() {
            var svc = new TelescopeService();
            svc.Dispose();
            Assert.Throws<ObjectDisposedException>(
                () => { _ = svc.UnparkAsync(null, CancellationToken.None); });
        }

        [Test]
        public async Task SetTrackingAsync_after_Dispose_throws_ObjectDisposedException() {
            var svc = new TelescopeService();
            svc.Dispose();
            await Assert.ThrowsAsync<ObjectDisposedException>(() => svc.SetTrackingAsync(false, CancellationToken.None));
        }

        [Test]
        public async Task AbortSlewAsync_after_Dispose_throws_ObjectDisposedException() {
            var svc = new TelescopeService();
            svc.Dispose();
            await Assert.ThrowsAsync<ObjectDisposedException>(() => svc.AbortSlewAsync(CancellationToken.None));
        }

        private static async Task<TelescopeDto?> PollUntilNotConnectingAsync(TelescopeService svc) {
            for (var i = 0; i < 150; i++) {
                var dto = await svc.GetAsync(CancellationToken.None);
                if (dto is not null && dto.State != EquipmentConnectionState.Connecting) {
                    return dto;
                }
                await Task.Delay(TimeSpan.FromMilliseconds(100));
            }
            return await svc.GetAsync(CancellationToken.None);
        }
    }
}