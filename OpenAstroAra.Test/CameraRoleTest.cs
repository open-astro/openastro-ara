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
using OpenAstroAra.Core.Model;
using OpenAstroAra.Sequencer.Connections;
using OpenAstroAra.Sequencer.SequenceItem.Camera;
using OpenAstroAra.Server.Contracts;
using OpenAstroAra.Server.Services;
using System;
using System.Collections.Generic;
using System.Linq;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Test {

    /// <summary>ADR 0023 (#1545): the Sequencer's camera is <see cref="ICameraRole"/>. What the camera did not say is unknown,
    /// and a cooling step that was not done fails with the reason.</summary>
    [TestFixture]
    public class CameraRoleTest {

        private static readonly ConnectRequestDto Bench = new(new DiscoveredDeviceDto(
            "Camera-1", "Bench Camera", DeviceType.Camera, "127.0.0.1", "127.0.0.1", 11111, 0, false));

        private sealed class FaultSink : IEquipmentFaultSink {
            private int _count;
            public int Count => Volatile.Read(ref _count);
            public void Publish(EquipmentFaultEvent fault) => Interlocked.Increment(ref _count);
        }

        private static async Task WaitForAsync(Func<bool> condition, string what) {
            var deadline = DateTime.UtcNow + TimeSpan.FromSeconds(10);
            while (!condition()) {
                Assert.That(DateTime.UtcNow, Is.LessThan(deadline), $"timed out waiting for {what}");
                await Task.Delay(5);
            }
        }

        private static CameraService Service(FakeCameraDevice camera, IEquipmentFaultSink? faults = null) => new(faults: faults) {
            RefreshPeriod = TimeSpan.FromMilliseconds(20),
            DeviceFactory = _ => camera,
            CoolingDelay = (_, ct) => ct.IsCancellationRequested ? Task.FromCanceled(ct) : Task.CompletedTask,
        };

        private static async Task<CameraService> ConnectedAsync(FakeCameraDevice camera, IEquipmentFaultSink? faults = null) {
            var svc = Service(camera, faults);
            await svc.ConnectAsync(Bench, null, CancellationToken.None);
            await WaitForAsync(() => svc.IsCleanlyConnected, "the camera's first clean read");
            return svc;
        }

        private static Task Run(OpenAstroAra.Sequencer.SequenceItem.SequenceItem step) =>
            step.Execute(new Progress<ApplicationStatus>(), CancellationToken.None);

        [Test]
        public async Task A_sequencer_built_without_a_camera_refuses_its_steps() {
            var factory = HeadlessSequencerFactory.WithDefaults();
            foreach (var step in new OpenAstroAra.Sequencer.SequenceItem.SequenceItem[] {
                    factory.GetItem<CoolCamera>()!, factory.GetItem<WarmCamera>()!, factory.GetItem<SetReadoutMode>()!, factory.GetItem<DewHeater>()! }) {
                Assert.That(((OpenAstroAra.Sequencer.Validations.IValidatable)step).Validate(), Is.False, step.GetType().Name);
                var ex = await Assert.ThrowsAsync<EquipmentRefusedException>(() => Run(step), step.GetType().Name);
                Assert.That(ex!.Cause, Is.EqualTo(EquipmentRefusalCause.NotSupported), step.GetType().Name);
            }
        }

        [Test]
        public void A_camera_that_is_not_connected_says_nothing_even_after_the_daemon_stopped() {
            var svc = new CameraService();
            Assert.That(svc.GetReading(), Is.EqualTo(default(CameraReading)));
            svc.Dispose();
            Assert.That(svc.GetReading(), Is.EqualTo(default(CameraReading)));
        }

        [Test]
        public async Task What_the_camera_has_not_said_yet_is_unknown() {
            using var camera = new FakeCameraDevice();
            using var release = new ManualResetEventSlim(false);
            camera.OnStatusRead = () => release.Wait(TimeSpan.FromSeconds(10));
            using var svc = Service(camera);
            try {
                await svc.ConnectAsync(Bench, null, CancellationToken.None);
                await WaitForAsync(() => svc.GetReading().Connected, "the connect");

                Assert.That(svc.GetReading(), Is.EqualTo(new CameraReading(true)));
            } finally {
                release.Set();
            }
            await WaitForAsync(() => svc.GetReading() is { CanSetTemperature: true, ReadoutModes: 1 }, "the camera's answers");
        }

        // Neither step runs yet, as before, but the reason is no longer that the camera cannot do it.
        [Test]
        public void A_cooling_step_does_not_say_that_a_camera_cannot_cool_before_the_camera_said_so() {
            var camera = Mock.Of<ICameraRole>(c => c.GetReading() == new CameraReading(true, null, null, false));
            var cool = new CoolCamera(camera);
            var warm = new WarmCamera(camera);

            Assert.That((cool.Validate(), warm.Validate()), Is.EqualTo((false, false)));
            Assert.That(cool.Issues.Concat(warm.Issues), Has.Exactly(2).Items.And.All.Contain("has not said yet"));
        }

        [Test]
        public async Task A_cooling_step_without_a_camera_is_refused_and_says_why() {
            using var svc = new CameraService();
            foreach (var (run, message) in new (Func<Task>, string)[] {
                    (() => Run(new CoolCamera(svc) { Temperature = -10 }), "The camera was not cooled: the camera is not connected."),
                    (() => svc.StartCoolingAsync(-10, CancellationToken.None), "The cooler was not started: the camera is not connected."),
                    (() => Run(new WarmCamera(svc)), "The camera was not warmed up: the camera is not connected.") }) {
                var ex = await Assert.ThrowsAsync<EquipmentRefusedException>(() => run(), message);
                Assert.That(ex!.Cause, Is.EqualTo(EquipmentRefusalCause.NotConnected), message);
                Assert.That(ex.Message, Is.EqualTo(message));
            }
        }

        // That is no refusal: the write was sent. The user sees what the camera answered, not only "could not reach the temperature".
        [Test]
        public async Task A_cooler_write_that_the_camera_rejects_fails_the_step_with_the_reason() {
            using var camera = new FakeCameraDevice { OnCoolerWrite = _ => throw new InvalidOperationException("driver says no") };
            using var svc = await ConnectedAsync(camera);
            foreach (var (run, start) in new (Func<Task>, string)[] {
                    (() => Run(new CoolCamera(svc) { Temperature = -10 }), "The camera was not cooled: "),
                    (() => svc.StartCoolingAsync(-10, CancellationToken.None), "The cooler was not started: "),
                    (() => Run(new WarmCamera(svc)), "The camera was not warmed up: ") }) {
                var ex = await Assert.ThrowsAsync<SequenceEntityFailedException>(() => run(), start);
                Assert.That(ex!.Message, Does.StartWith(start + "the camera rejected the cooler write"));
            }
        }

        // Starting a cool to another target would fight the step that regulates.
        [Test]
        public async Task A_cool_is_not_started_while_another_cooling_step_runs() {
            using var camera = new FakeCameraDevice { SensorC = 20 };
            var faults = new FaultSink();
            using var svc = await ConnectedAsync(camera, faults);
            var waiting = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
            using var stop = new CancellationTokenSource();
            svc.CoolingDelay = (_, ct) => { waiting.TrySetResult(); return Task.Delay(Timeout.Infinite, ct); };
            var cooling = svc.CoolAsync(-10, TimeSpan.Zero, null, stop.Token);
            await waiting.Task.WaitAsync(TimeSpan.FromSeconds(10));
            var writes = camera.CoolerWrites.Count;

            var ex = await Assert.ThrowsAsync<EquipmentRefusedException>(() => svc.StartCoolingAsync(-20, CancellationToken.None));

            Assert.That(ex!.Cause, Is.EqualTo(EquipmentRefusalCause.Busy));
            Assert.That(camera.CoolerWrites, Has.Count.EqualTo(writes));
            Assert.That(faults.Count, Is.Zero, "a refusal is no device fault");
            await stop.CancelAsync();
            await Assert.CatchAsync<OperationCanceledException>(() => cooling);
        }

        [TestCase(double.NaN)]
        [TestCase(double.NegativeInfinity)]
        public async Task A_temperature_that_is_no_number_is_unknown(double said) {
            using var camera = new FakeCameraDevice { SensorC = said, PowerPct = said, SetCCDTemperature = said, Cooling = true };
            using var svc = await ConnectedAsync(camera);

            var runtime = (await svc.GetAsync(CancellationToken.None))!.Runtime;

            Assert.That((runtime.CcdTemperature, runtime.CoolerPowerPct, runtime.CoolerSetpointC), Is.EqualTo(((double?)null, (double?)null, (double?)null)));
        }

        // Minus infinity is below every target: the step counted the sensor as cold.
        [Test]
        public async Task A_sensor_that_says_no_temperature_never_counts_as_cold() {
            using var camera = new FakeCameraDevice { SensorC = double.NegativeInfinity };
            using var svc = await ConnectedAsync(camera);

            var ex = await Assert.ThrowsAsync<SequenceEntityFailedException>(() => Run(new CoolCamera(svc) { Temperature = -10 }));

            Assert.That(ex!.Message, Does.Contain("could not reach -10 °C (sensor at an unknown temperature"));
        }
    }
}