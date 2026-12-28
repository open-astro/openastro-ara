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
using OpenAstroAra.Astrometry;
using OpenAstroAra.Core.Model;
using OpenAstroAra.PlateSolving;
using OpenAstroAra.Sequencer.Connections;
using OpenAstroAra.Sequencer.SequenceItem.Rotator;
using OpenAstroAra.Server.Contracts;
using OpenAstroAra.Server.Services;
using System;
using System.Collections.Concurrent;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Test {

    /// <summary>
    /// #1545, ADR 0023: the live <see cref="RotatorService"/> over a fake device, as the Sequencer's step and the daemon's own
    /// routines use it. An angle that the rotator does not say is never taken for a number, and a sync that it did not take
    /// is not reported as done. The moves themselves are in <see cref="RotatorCommandTest"/> and <see cref="RotatorLimitsTest"/>.
    /// </summary>
    [TestFixture]
    public class RotatorRoleTest {

        private static readonly IProgress<ApplicationStatus> NoProgress = new Progress<ApplicationStatus>();

        private sealed class FaultSink : IEquipmentFaultSink {
            public ConcurrentQueue<EquipmentFaultEvent> Faults { get; } = new();
            public void Publish(EquipmentFaultEvent fault) => Faults.Enqueue(fault);
        }

        private static async Task<RotatorService> ConnectAsync(IRotatorDevice rotator, IEquipmentFaultSink? faults = null) {
            var svc = new RotatorService(faults: faults) { DeviceFactory = _ => rotator };
            await svc.ConnectAsync(new ConnectRequestDto(new DiscoveredDeviceDto(
                "rot-1", "Bench rotator", DeviceType.Rotator, "127.0.0.1", "127.0.0.1", 11111, 0, false)), null, CancellationToken.None);
            await WaitForAsync(() => svc.IsCleanlyConnected);
            return svc;
        }

        private static async Task WaitForAsync(Func<bool> condition) {
            var deadline = DateTime.UtcNow + TimeSpan.FromSeconds(10);
            while (!condition()) {
                Assert.That(DateTime.UtcNow, Is.LessThan(deadline), "timed out waiting for the rotator");
                await Task.Delay(5);
            }
        }

        [Test]
        public void A_rotator_that_is_not_connected_has_no_angle_even_after_the_daemon_stopped() {
            var svc = new RotatorService();
            Assert.That((svc.IsConnected, svc.GetMechanicalAngle()), Is.EqualTo((false, (double?)null)));
            svc.Dispose();
            Assert.That((svc.IsConnected, svc.GetMechanicalAngle()), Is.EqualTo((false, (double?)null)), "a plan may still ask while the daemon stops");
        }

        [Test]
        public async Task A_command_to_a_rotator_that_is_not_connected_is_refused() {
            using var svc = new RotatorService();
            foreach (var command in new Func<Task>[] {
                () => svc.MoveToMechanicalAsync(123, CancellationToken.None),
                () => svc.TurnToFramingAsync(45, CancellationToken.None),
                () => svc.SyncSkyAsync(180, CancellationToken.None),
                () => new MoveRotatorMechanical(svc) { MechanicalPosition = 90 }.Execute(NoProgress, CancellationToken.None),
            }) {
                var ex = await Assert.ThrowsAsync<EquipmentRefusedException>(() => command());
                Assert.That(ex!.Cause, Is.EqualTo(EquipmentRefusalCause.NotConnected));
            }
        }

        [Test]
        public async Task A_sequencer_built_without_a_rotator_refuses_its_step() {
            var step = HeadlessSequencerFactory.WithDefaults().GetItem<MoveRotatorMechanical>();
            Assert.That(step, Is.Not.Null);
            Assert.That(step!.Validate(), Is.False);
            var ex = await Assert.ThrowsAsync<EquipmentRefusedException>(() => step.Execute(NoProgress, CancellationToken.None));
            Assert.That(ex!.Cause, Is.EqualTo(EquipmentRefusalCause.NotSupported));
        }

        [Test]
        public async Task The_angle_is_the_mechanical_one() {
            using var device = new SimRotatorDevice(212.5, skyOffsetDeg: 30);
            using var rotator = await ConnectAsync(device);
            Assert.That(rotator.GetMechanicalAngle(), Is.EqualTo(212.5), "not the sky angle: the dust turns with the camera");
        }

        // Taken for a number, the angle went into the picture's record, tonight's calibration and the stored solve angle.
        [TestCase(true)]
        [TestCase(false)]
        public async Task An_angle_that_the_rotator_does_not_say_is_unknown(bool throws) {
            using var silent = new SimRotatorDevice(212.5) { MechanicalFails = true };
            using var nan = new FakeRotatorDevice { StandsAt = float.NaN };
            using var rotator = await ConnectAsync(throws ? silent : nan);
            using var camera = new CameraService(rotator: () => rotator);

            Assert.That(rotator.IsConnected, Is.True);
            Assert.That(rotator.GetMechanicalAngle(), Is.Null);
            Assert.That((await rotator.GetAsync(CancellationToken.None))?.Runtime.MechanicalAngleDeg, Is.Null);
            Assert.That(camera.ReadRotatorMechanical(), Is.Null, "no angle in the picture's record");
        }

        [Test]
        public async Task A_picture_records_the_rotators_angle_and_a_fault_there_does_not_lose_the_picture() {
            using var device = new SimRotatorDevice(212.5);
            using var rotator = await ConnectAsync(device);
            using var camera = new CameraService(rotator: () => rotator);
            Assert.That(camera.ReadRotatorMechanical(), Is.EqualTo(212.5));

            var broken = new Mock<IRotatorPort>();
            broken.Setup(r => r.GetMechanicalAngle()).Throws(new InvalidOperationException("no answer"));
            using var other = new CameraService(rotator: () => broken.Object);
            Assert.That(other.ReadRotatorMechanical(), Is.Null);
        }

        [Test]
        public async Task A_turn_from_an_angle_that_is_no_number_is_refused() {
            var moves = 0;
            using var device = new FakeRotatorDevice { StandsAt = float.NaN, OnMove = _ => Interlocked.Increment(ref moves) };
            using var rotator = await ConnectAsync(device);

            var ex = await Assert.ThrowsAsync<EquipmentRefusedException>(() => rotator.TurnToFramingAsync(45, CancellationToken.None));

            Assert.That(ex!.Cause, Is.EqualTo(EquipmentRefusalCause.NotKnown));
            Assert.That(moves, Is.Zero);
        }

        [Test]
        public async Task A_sync_sets_the_angle_on_the_sky_and_turns_nothing() {
            using var device = new SimRotatorDevice(20);
            using var rotator = await ConnectAsync(device);

            await rotator.SyncSkyAsync(-80, CancellationToken.None);

            Assert.That(device.Position, Is.EqualTo(280).Within(0.01));
            Assert.That((device.Mechanical, device.Calls.Length), Is.EqualTo((20.0, 0)));
        }

        /// <summary>Why a sync was not taken: the device's answers to IsMoving and to Sync.</summary>
        private static FakeRotatorDevice Refusing(string how) => how switch {
            "turning" => new() { IsMovingScript = () => true },
            "silent" => new() { IsMovingScript = () => throw new InvalidOperationException("no answer") },
            "no Sync" => new() { OnCommand = () => throw new ASCOM.NotImplementedException("Sync") },
            _ => throw new ArgumentOutOfRangeException(nameof(how)),
        };

        [TestCase("turning", EquipmentRefusalCause.Busy)]
        [TestCase("silent", EquipmentRefusalCause.NotKnown)]
        [TestCase("no Sync", EquipmentRefusalCause.NotSupported)]
        public async Task A_sync_that_the_rotator_cannot_take_is_refused(string how, EquipmentRefusalCause cause) {
            var faults = new FaultSink();
            using var device = Refusing(how);
            var syncs = 0;
            var answer = device.OnCommand;
            device.OnCommand = () => { Interlocked.Increment(ref syncs); answer?.Invoke(); };
            using var rotator = await ConnectAsync(device, faults);

            var ex = await Assert.ThrowsAsync<EquipmentRefusedException>(() => rotator.SyncSkyAsync(80, CancellationToken.None));

            Assert.That(ex!.Cause, Is.EqualTo(cause));
            Assert.That(syncs, Is.EqualTo(how == "no Sync" ? 1 : 0));
            Assert.That(faults.Faults, Is.Empty);
        }

        [Test]
        public async Task A_rotator_without_IsMoving_still_takes_a_sync() {
            var syncs = 0;
            using var device = new FakeRotatorDevice {
                IsMovingScript = () => throw new ASCOM.NotImplementedException("IsMoving"), OnCommand = () => Interlocked.Increment(ref syncs),
            };
            using var rotator = await ConnectAsync(device);

            await rotator.SyncSkyAsync(80, CancellationToken.None);

            Assert.That(syncs, Is.EqualTo(1));
        }

        // The driver's error was dropped, and Check told the user that the rotator had been corrected.
        [Test]
        public async Task Verify_Position_does_not_report_a_sync_that_the_rotator_failed() {
            var faults = new FaultSink();
            using var device = new FakeRotatorDevice { OnCommand = () => throw new InvalidOperationException("driver says no") };
            using var rotator = await ConnectAsync(device, faults);
            var solved = new PlateSolveResult {
                Success = true, Coordinates = new Coordinates(Angle.ByHours(1), Angle.ByDegree(2), Epoch.J2000), PositionAngle = 87.4,
            };

            Assert.That(await VerifyPositionService.SyncRotatorAsync(solved, rotator, CancellationToken.None), Is.Null);

            var ex = await Assert.ThrowsAsync<SequenceEntityFailedException>(() => rotator.SyncSkyAsync(87.4f, CancellationToken.None));
            Assert.That(ex!.Message, Is.EqualTo("rotator sync to 87.4° failed: driver says no"));
            Assert.That(faults.Faults, Is.Empty, "nothing depends on the sync, so nobody is alarmed");
        }
    }
}