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
using OpenAstroAra.Server.Contracts.Refusals;
using OpenAstroAra.Server.Services;
using System;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Test {

    /// <summary>
    /// Sim-free unit coverage for <see cref="RotatorService"/> — the fifth real device service
    /// (control action: Move to an angle). Mirrors the prior suites; the live happy path lives in
    /// the <c>[Category("Integration")]</c> companion test.
    /// </summary>
    [TestFixture]
    public class RotatorServiceTest {

        [Test]
        public async Task GetAsync_is_null_before_any_device_is_selected() {
            using var svc = new RotatorService();
            Assert.That(await svc.GetAsync(CancellationToken.None), Is.Null);
        }

        [Test]
        public async Task ConnectAsync_to_an_unreachable_device_ends_in_Error() {
            using var svc = new RotatorService();
            var dead = new DiscoveredDeviceDto(
                "unit-test-uid", "Unreachable Rotator", DeviceType.Rotator,
                "127.0.0.1", "127.0.0.1", 1, 0, false);
            await svc.ConnectAsync(new ConnectRequestDto(dead), null, CancellationToken.None);
            var dto = await PollUntilNotConnectingAsync(svc);
            Assert.That(dto, Is.Not.Null);
            Assert.That(dto!.State, Is.EqualTo(EquipmentConnectionState.Error));
        }

        [Test]
        public async Task DisconnectAsync_after_a_failed_connect_returns_to_Disconnected() {
            using var svc = new RotatorService();
            var dead = new DiscoveredDeviceDto("uid", "U", DeviceType.Rotator, "127.0.0.1", "127.0.0.1", 1, 0, false);
            await svc.ConnectAsync(new ConnectRequestDto(dead), null, CancellationToken.None);
            await PollUntilNotConnectingAsync(svc);
            await svc.DisconnectAsync(null, CancellationToken.None);
            var dto = await svc.GetAsync(CancellationToken.None);
            Assert.That(dto!.State, Is.EqualTo(EquipmentConnectionState.Disconnected));
        }

        [Test]
        public async Task ForgetAsync_with_no_device_retained_returns_false() {
            using var svc = new RotatorService();
            Assert.That(await svc.ForgetAsync(CancellationToken.None), Is.False);
        }

        [Test]
        public async Task ForgetAsync_after_a_disconnect_drops_the_retained_device() {
            using var svc = new RotatorService();
            var dead = new DiscoveredDeviceDto("uid", "U", DeviceType.Rotator, "127.0.0.1", "127.0.0.1", 1, 0, false);
            await svc.ConnectAsync(new ConnectRequestDto(dead), null, CancellationToken.None);
            await PollUntilNotConnectingAsync(svc);
            await svc.DisconnectAsync(null, CancellationToken.None);
            Assert.That(await svc.GetAsync(CancellationToken.None), Is.Not.Null, "retained after disconnect");

            Assert.That(await svc.ForgetAsync(CancellationToken.None), Is.True);

            // The card's Remove: the status GET reads 404 again, as before any device was selected.
            Assert.That(await svc.GetAsync(CancellationToken.None), Is.Null);
        }

        [Test]
        public async Task ForgetAsync_from_Error_drops_the_device_without_a_disconnect() {
            using var svc = new RotatorService();
            var dead = new DiscoveredDeviceDto("uid", "U", DeviceType.Rotator, "127.0.0.1", "127.0.0.1", 1, 0, false);
            await svc.ConnectAsync(new ConnectRequestDto(dead), null, CancellationToken.None);
            var dto = await PollUntilNotConnectingAsync(svc);
            Assert.That(dto!.State, Is.EqualTo(EquipmentConnectionState.Error));

            Assert.That(await svc.ForgetAsync(CancellationToken.None), Is.True);
            Assert.That(await svc.GetAsync(CancellationToken.None), Is.Null);
        }

        [Test]
        public async Task ForgetAsync_while_connecting_throws_InvalidOperation() {
            using var svc = new RotatorService();
            var dead = new DiscoveredDeviceDto("uid", "U", DeviceType.Rotator, "127.0.0.1", "127.0.0.1", 1, 0, false);
            await svc.ConnectAsync(new ConnectRequestDto(dead), null, CancellationToken.None);
            // ConnectAsync sets Connecting synchronously; the live states refuse a removal (→ 409).
            await Assert.ThrowsAsync<InvalidOperationException>(() => svc.ForgetAsync(CancellationToken.None));
            await PollUntilNotConnectingAsync(svc);
        }

        [Test]
        public void MoveAsync_when_not_connected_is_refused() {
            using var svc = new RotatorService();
            var refusal = Assert.Throws<RefusalException>(
                () => { _ = svc.MoveAsync(new RotatorMoveRequestDto(90), null, CancellationToken.None); });
            Assert.That(refusal!.Cause, Is.EqualTo(RefusalCatalog.RotatorNotConnected));
        }

        [Test]
        public void MoveAsync_with_out_of_range_angle_throws_ArgumentOutOfRange() {
            using var svc = new RotatorService();
            Assert.Throws<ArgumentOutOfRangeException>(
                () => { _ = svc.MoveAsync(new RotatorMoveRequestDto(360), null, CancellationToken.None); });
            Assert.Throws<ArgumentOutOfRangeException>(
                () => { _ = svc.MoveAsync(new RotatorMoveRequestDto(-1), null, CancellationToken.None); });
        }

        [Test]
        public void IsAngleOutOfRange_enforces_zero_to_360() {
            Assert.That(RotatorService.IsAngleOutOfRange(0), Is.False);
            Assert.That(RotatorService.IsAngleOutOfRange(359.9), Is.False);
            Assert.That(RotatorService.IsAngleOutOfRange(360), Is.True, "360 wraps to 0; not a valid target");
            Assert.That(RotatorService.IsAngleOutOfRange(-0.1), Is.True);
            Assert.That(RotatorService.IsAngleOutOfRange(400), Is.True);
        }

        [Test]
        public void ConnectAsync_after_Dispose_throws_ObjectDisposedException() {
            var svc = new RotatorService();
            svc.Dispose();
            var dead = new DiscoveredDeviceDto("uid", "D", DeviceType.Rotator, "127.0.0.1", "127.0.0.1", 1, 0, false);
            Assert.Throws<ObjectDisposedException>(
                () => { _ = svc.ConnectAsync(new ConnectRequestDto(dead), null, CancellationToken.None); });
        }

        [Test]
        public void DisconnectAsync_after_Dispose_throws_ObjectDisposedException() {
            var svc = new RotatorService();
            svc.Dispose();
            Assert.Throws<ObjectDisposedException>(
                () => { _ = svc.DisconnectAsync(null, CancellationToken.None); });
        }

        [Test]
        public async Task GetAsync_after_Dispose_throws_ObjectDisposedException() {
            var svc = new RotatorService();
            svc.Dispose();
            await Assert.ThrowsAsync<ObjectDisposedException>(() => svc.GetAsync(CancellationToken.None));
        }

        [Test]
        public void MoveAsync_after_Dispose_throws_ObjectDisposedException() {
            var svc = new RotatorService();
            svc.Dispose();
            // 360 is out of range, but the dispose check runs first, so ObjectDisposedException wins
            // over ArgumentOutOfRangeException (ordering aligned with the other services).
            Assert.Throws<ObjectDisposedException>(
                () => { _ = svc.MoveAsync(new RotatorMoveRequestDto(360), null, CancellationToken.None); });
        }

        [Test]
        public async Task HaltAsync_when_not_connected_is_refused() {
            using var svc = new RotatorService();
            var refusal = await Assert.ThrowsAsync<RefusalException>(() => svc.HaltAsync(null, CancellationToken.None));
            Assert.That(refusal!.Cause, Is.EqualTo(RefusalCatalog.RotatorNotConnected));
        }

        [Test]
        public async Task HaltAsync_after_Dispose_throws_ObjectDisposedException() {
            var svc = new RotatorService();
            svc.Dispose();
            await Assert.ThrowsAsync<ObjectDisposedException>(() => svc.HaltAsync(null, CancellationToken.None));
        }

        private static async Task<RotatorDto?> PollUntilNotConnectingAsync(RotatorService svc) {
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
