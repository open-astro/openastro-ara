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
using OpenAstroAra.Sequencer.Connections;
using OpenAstroAra.Server.Services;
using System;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Test {

    /// <summary>The rotator as the Sequencer (<see cref="IRotatorRole"/>) and the Server's own code
    /// (<see cref="IRotatorFraming"/>) see it: what it says, and that a command that did not happen is an error (ADR 0023).</summary>
    [TestFixture]
    public class RotatorRoleTest {

        [TestCase(false)]
        [TestCase(true)] // a running plan may still ask while the daemon stops
        public void Without_a_rotator_the_reading_is_not_connected(bool disposed) {
            using var svc = new RotatorService();
            if (disposed) {
                svc.Dispose();
            }
            Assert.That(svc.IsConnected, Is.False);
            Assert.That(svc.GetReading(), Is.EqualTo(new RotatorReading(Connected: false, IsMoving: false, MechanicalDeg: null)));
        }

        [Test]
        public async Task The_reading_has_the_mechanical_angle_and_not_the_one_on_the_sky() {
            // The dust turns with the camera: flats go back to this angle.
            using var rotator = new SimRotatorDevice(212.5, skyOffsetDeg: 30);
            using var svc = await RotatorLimitsTest.ConnectAsync(rotator, new InMemoryProfileStore());
            await svc.MoveToMechanicalAsync(212.5f, CancellationToken.None); // an end of a move is a read
            Assert.That(svc.GetReading(), Is.EqualTo(new RotatorReading(Connected: true, IsMoving: false, MechanicalDeg: 212.5)));
        }

        [Test]
        public async Task An_angle_that_cannot_be_read_is_unknown_and_not_zero() {
            using var rotator = new SimRotatorDevice(40) { MechanicalFails = true };
            using var svc = await RotatorLimitsTest.ConnectAsync(rotator, new InMemoryProfileStore());
            await svc.MoveToMechanicalAsync(90, CancellationToken.None);
            Assert.That(svc.GetReading(), Is.EqualTo(new RotatorReading(Connected: true, IsMoving: false, MechanicalDeg: null)));
        }

        [Test]
        public async Task A_command_to_a_rotator_that_is_not_connected_is_refused() {
            using var svc = new RotatorService();
            foreach (var command in new Func<Task>[] {
                () => svc.MoveToMechanicalAsync(123f, CancellationToken.None),
                () => svc.TurnToFramingAsync(45f, CancellationToken.None),
                () => { svc.Sync(180f); return Task.CompletedTask; },
            }) {
                var ex = await Assert.ThrowsAsync<EquipmentRefusedException>(() => command());
                Assert.That(ex!.Cause, Is.EqualTo(EquipmentRefusalCause.NotConnected));
            }
        }
    }
}