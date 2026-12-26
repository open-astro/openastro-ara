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

    /// <summary>#1545 — the camera steps that reach a plan only through a NINA import (Set Readout Mode, Dew Heater
    /// and Set USB Limit), on the real camera and switch services over fake devices.</summary>
    [TestFixture]
    public class ImportedCameraStepsTest {

        private static readonly DiscoveredDeviceDto Cam = new(
            UniqueId: "ZWO_SN_A1", Name: "Bench Camera", Type: DeviceType.Camera,
            HostName: "127.0.0.1", IpAddress: "127.0.0.1", IpPort: 11111, AlpacaDeviceNumber: 0, UseHttps: false);

        private sealed class FaultSink : IEquipmentFaultSink {
            private readonly List<EquipmentFaultEvent> _faults = new();
            public void Publish(EquipmentFaultEvent fault) { lock (_faults) { _faults.Add(fault); } }
            public List<EquipmentFaultEvent> Faults { get { lock (_faults) { return _faults.ToList(); } } }
        }

        private FaultSink _faults = null!;

        [SetUp]
        public void SetUp() => _faults = new FaultSink();

        private static async Task WaitForAsync(Func<bool> condition, string what) {
            var deadline = DateTime.UtcNow + TimeSpan.FromSeconds(10);
            while (!condition()) {
                Assert.That(DateTime.UtcNow, Is.LessThan(deadline), $"timed out waiting for {what}");
                await Task.Delay(5);
            }
        }

        private async Task<CameraService> ConnectedAsync(FakeCameraDevice camera, SwitchService? switches = null, IProfileStore? profiles = null) {
            var svc = new CameraService(frames: Mock.Of<IFrameRepository>(), profileStore: profiles, faults: _faults, dewHeater: () => switches) {
                RefreshPeriod = TimeSpan.FromMilliseconds(20),
                DeviceFactory = _ => camera,
            };
            await svc.ConnectAsync(new ConnectRequestDto(Cam), null, CancellationToken.None);
            // The settle a Connect Equipment step waits for: the first clean read, which also reads the capabilities.
            await WaitForAsync(() => svc.IsCleanlyConnected, "the camera's first clean read");
            return svc;
        }

        private static Task Run(OpenAstroAra.Sequencer.SequenceItem.SequenceItem step) =>
            step.Execute(new Progress<ApplicationStatus>(), CancellationToken.None);

        private static FakeCameraDevice ThreeModes() => new() { Modes = ["Photographic", "High Gain", "Extended Full Well"] };

        [Test]
        public async Task Set_readout_mode_passes_its_check_and_sets_the_cameras_mode() {
            using var camera = ThreeModes();
            using var svc = await ConnectedAsync(camera);
            var step = new SetReadoutMode(svc) { Mode = 1 };

            Assert.That(step.Validate(), Is.True, string.Join(", ", step.Issues));
            await Run(step);

            Assert.That(camera.ReadoutModeWrites, Is.EqualTo(new short[] { 1 }));
        }

        [Test]
        public async Task A_readout_mode_the_camera_does_not_have_is_refused_and_not_sent() {
            using var camera = ThreeModes();
            using var svc = await ConnectedAsync(camera);
            var step = new SetReadoutMode(svc) { Mode = 5 };

            Assert.That(step.Validate(), Is.False);
            Assert.That(step.Issues.Single(), Does.Contain("between 0 and 2"));
            var ex = await Assert.ThrowsAsync<EquipmentRefusedException>(() => Run(step));
            Assert.That(ex!.Cause, Is.EqualTo(EquipmentRefusalCause.NotSupported));
            Assert.That(ex.Message, Does.Contain("no readout mode 5"));
            Assert.That(camera.ReadoutModeWrites, Is.Empty);
            Assert.That(_faults.Faults, Is.Empty, "a refusal is no device fault");
        }

        // NINA gives a camera without the list one mode, number 0, and a plan that names it runs.
        [Test]
        public async Task A_camera_without_a_list_of_modes_has_mode_0_only() {
            using var camera = new FakeCameraDevice { Modes = null };
            using var svc = await ConnectedAsync(camera);
            var only = new SetReadoutMode(svc) { Mode = 0 };

            Assert.That(only.Validate(), Is.True, string.Join(", ", only.Issues));
            await Run(only);
            var ex = await Assert.ThrowsAsync<EquipmentRefusedException>(() => Run(new SetReadoutMode(svc) { Mode = 1 }));

            Assert.That(ex!.Cause, Is.EqualTo(EquipmentRefusalCause.NotSupported));
            Assert.That(camera.ReadoutModeWrites, Is.Empty);
        }

        // No camera has such a mode, with or without a list.
        [Test]
        public async Task A_negative_readout_mode_never_passes_the_check() {
            foreach (var modes in new string[]?[] { null, ["Photographic", "High Gain"] }) {
                using var camera = new FakeCameraDevice { Modes = modes };
                using var svc = await ConnectedAsync(camera);
                var step = new SetReadoutMode(svc) { Mode = -1 };

                Assert.That(step.Validate(), Is.False);
                Assert.That(step.Issues.Single(), Does.EndWith($"between 0 and {(modes?.Length ?? 1) - 1}"));
            }
        }

        [Test]
        public async Task A_readout_mode_the_driver_fails_to_set_fails_the_step_with_one_fault() {
            using var camera = ThreeModes();
            using var svc = await ConnectedAsync(camera);
            camera.OnReadoutModeWrite = _ => throw new InvalidOperationException("driver says no");

            var ex = await Assert.ThrowsAsync<SequenceEntityFailedException>(() => Run(new SetReadoutMode(svc) { Mode = 1 }));

            Assert.That(ex!.Message, Does.Contain("driver says no"));
            var fault = _faults.Faults.Single();
            Assert.That(fault.Kind, Is.EqualTo(EquipmentFaultKind.OpError));
            Assert.That(fault.DeviceType, Is.EqualTo(DeviceType.Camera));
        }

        // NINA writes the mode between exposures; a Take One may still run when the plan reaches the step.
        [Test]
        public async Task Set_readout_mode_waits_for_a_running_exposure() {
            using var camera = ThreeModes();
            using var svc = await ConnectedAsync(camera);
            var stopped = false;
            bool? writtenAfterTheStop = null;
            camera.OnReadoutModeWrite = _ => writtenAfterTheStop = Volatile.Read(ref stopped);
            await svc.StartExposureAsync(new ExposureRequestDto(1.0, Gain: null), null, CancellationToken.None);
            await WaitForAsync(() => camera.Exposures == 1, "the exposure");

            var step = Run(new SetReadoutMode(svc) { Mode = 1 });
            await Task.Delay(100); // a write that does not wait lands here
            Volatile.Write(ref stopped, true);
            await svc.AbortExposureAsync(CancellationToken.None);
            await step.WaitAsync(TimeSpan.FromSeconds(10));

            Assert.That(writtenAfterTheStop, Is.True);
        }

        // The electronics belong to the mode, so they are read again. Until then a plan's next step (Cool Camera)
        // and a frame still being saved (its Bayer pattern) need the camera's capabilities.
        [Test]
        public async Task After_a_new_readout_mode_the_camera_keeps_its_capabilities_until_they_are_read_again() {
            using var camera = ThreeModes();
            using var svc = await ConnectedAsync(camera);
            using var reading = new ManualResetEventSlim(false);
            using var release = new ManualResetEventSlim(false);
            camera.OnStatusRead = () => { reading.Set(); release.Wait(TimeSpan.FromSeconds(10)); };
            try {
                Assert.That(reading.Wait(TimeSpan.FromSeconds(10)), Is.True, "no status read");
                await Run(new SetReadoutMode(svc) { Mode = 1 }); // the read in flight holds up the next one

                Assert.That(svc.GetInfo().CanSetTemperature, Is.True);
                Assert.That(svc.GetInfo().ReadoutModes.Count(), Is.EqualTo(3));
            } finally {
                release.Set();
            }
            await WaitForAsync(() => svc.GetAsync(CancellationToken.None).Result?.Capabilities?.ElectronsPerAdu == 2, "the new mode's electronics");
        }

        // The same as after a mode change by hand: exposure advice and the frame size come from the profile.
        [Test]
        public async Task After_a_new_readout_mode_the_profile_holds_the_new_modes_electronics_and_sensor_size() {
            var profiles = new InMemoryProfileStore();
            using var camera = ThreeModes();
            using var svc = await ConnectedAsync(camera, profiles: profiles);
            await WaitForAsync(() => profiles.GetCameraElectronics().ElectronsPerAdu == 1, "the first mode's electronics");
            camera.OnReadoutModeWrite = _ => camera.CameraXSize = 50;

            await Run(new SetReadoutMode(svc) { Mode = 1 });

            await WaitForAsync(() => profiles.GetCameraElectronics().ElectronsPerAdu == 2, "the new mode's electronics");
            Assert.That(profiles.GetOpticsSettings().SensorWidthPx, Is.EqualTo(50));
        }

        // ── Dew Heater ───────────────────────────────────────────────────────────────────────────

        private static readonly DiscoveredDeviceDto HeaterSwitch = new(
            UniqueId: "ZWO_DEW_SN_A1", Name: "Bench Heater", Type: DeviceType.Switch,
            HostName: "127.0.0.1", IpAddress: "127.0.0.1", IpPort: 11111, AlpacaDeviceNumber: 0, UseHttps: false);

        private async Task<SwitchService> ConnectedAsync(FakeSwitchDevice device, DiscoveredDeviceDto? record = null, IProfileStore? profiles = null) {
            var svc = new SwitchService(faults: _faults, profileStore: profiles) { DeviceFactory = _ => device };
            record ??= HeaterSwitch;
            await svc.ConnectAsync(new ConnectRequestDto(record), null, CancellationToken.None);
            // Not IsCleanlyConnected: with several switches it is also true while this one still connects.
            await WaitForAsync(() => svc.HasCleanReadSinceConnect(record.UniqueId), "the switch's first clean read");
            return svc;
        }

        private static FakeSwitchDevice Heater(bool canWrite = true) => new() { Heater = (0, 100, canWrite) };

        [Test]
        public async Task The_dew_heater_step_sets_the_cameras_own_heater_to_its_highest_and_its_lowest() {
            using var heater = Heater();
            var writes = new List<(short Port, double Value)>();
            heater.OnSet = (port, value) => writes.Add((port, value));
            using var switches = await ConnectedAsync(heater);
            using var camera = new FakeCameraDevice();
            using var svc = await ConnectedAsync(camera, switches);
            var on = new DewHeater(svc) { OnOff = true };

            Assert.That(on.Validate(), Is.True, string.Join(", ", on.Issues));
            await Run(on);
            await Run(new DewHeater(svc) { OnOff = false });

            Assert.That(writes, Is.EqualTo(new[] { ((short)1, 100.0), ((short)1, 0.0) }));
        }

        [Test]
        public async Task Without_a_heater_for_this_camera_the_dew_heater_step_is_refused_and_says_what_to_do() {
            using var otherCamerasHeater = Heater();
            var writes = 0;
            otherCamerasHeater.OnSet = (_, _) => Interlocked.Increment(ref writes);
            using var switches = await ConnectedAsync(otherCamerasHeater, HeaterSwitch with { UniqueId = "ZWO_DEW_SN_B2" });
            using var camera = new FakeCameraDevice();
            using var svc = await ConnectedAsync(camera, switches);
            var step = new DewHeater(svc) { OnOff = true };

            Assert.That(step.Validate(), Is.False);
            Assert.That(step.Issues.Single(), Does.Contain("connect its heater switch"));
            var ex = await Assert.ThrowsAsync<EquipmentRefusedException>(() => Run(step));
            Assert.That(ex!.Cause, Is.EqualTo(EquipmentRefusalCause.NotSupported));
            Assert.That(ex.Message, Is.EqualTo(step.Issues.Single()));
            Assert.That(writes, Is.Zero);
        }

        [Test]
        public async Task A_heater_that_cannot_be_set_does_not_count_as_a_heater() {
            using var heater = Heater(canWrite: false);
            using var switches = await ConnectedAsync(heater);
            using var camera = new FakeCameraDevice();
            using var svc = await ConnectedAsync(camera, switches);
            Assert.That(new DewHeater(svc) { OnOff = true }.Validate(), Is.False);
        }

        [Test]
        public async Task A_heater_that_fails_to_switch_fails_the_step_with_one_fault_of_its_switch() {
            using var heater = Heater();
            using var switches = await ConnectedAsync(heater);
            using var camera = new FakeCameraDevice();
            using var svc = await ConnectedAsync(camera, switches);
            heater.OnSet = (_, _) => throw new InvalidOperationException("driver says no");

            var ex = await Assert.ThrowsAsync<SequenceEntityFailedException>(() => Run(new DewHeater(svc) { OnOff = true }));

            Assert.That(ex!.Message, Does.Contain("driver says no"));
            Assert.That(_faults.Faults.Single().DeviceId, Is.EqualTo(HeaterSwitch.UniqueId));
        }

        // The fan-off interlock (#1076) covers every write to a switch. No camera state here, so it is not known to be off.
        [Test]
        public async Task A_heater_port_that_is_also_the_cooling_fan_is_not_switched_off_while_the_camera_may_cool() {
            using var heater = Heater();
            var writes = 0;
            heater.OnSet = (_, _) => Interlocked.Increment(ref writes);
            var profiles = new Mock<IProfileStore>();
            profiles.Setup(p => p.GetCoolingFan()).Returns(new CoolingFanDto(HeaterSwitch.UniqueId, 1));
            using var switches = await ConnectedAsync(heater, profiles: profiles.Object);
            using var camera = new FakeCameraDevice();
            using var svc = await ConnectedAsync(camera, switches);

            var ex = await Assert.ThrowsAsync<EquipmentRefusedException>(() => Run(new DewHeater(svc) { OnOff = false }));

            Assert.That(ex!.Cause, Is.EqualTo(EquipmentRefusalCause.Busy));
            Assert.That(writes, Is.Zero);
        }

        // ── No camera, and the USB limit ─────────────────────────────────────────────────────────

        [Test]
        public async Task Without_a_camera_the_readout_mode_and_the_heater_are_refused_as_not_connected() {
            using var svc = new CameraService();
            foreach (var step in new OpenAstroAra.Sequencer.SequenceItem.SequenceItem[] { new SetReadoutMode(svc), new DewHeater(svc) }) {
                var ex = await Assert.ThrowsAsync<EquipmentRefusedException>(() => Run(step));
                Assert.That(ex!.Cause, Is.EqualTo(EquipmentRefusalCause.NotConnected), step.ToString());
            }
        }

        [Test]
        public async Task Set_usb_limit_is_always_refused_and_says_why() {
            var step = new SetUSBLimit { USBLimit = 40 };

            Assert.That(step.Validate(), Is.False);
            Assert.That(step.Issues.Single(), Does.Contain("Alpaca has no such setting"));
            var ex = await Assert.ThrowsAsync<EquipmentRefusedException>(() => Run(step));
            Assert.That(ex!.Cause, Is.EqualTo(EquipmentRefusalCause.NotSupported));
            Assert.That(ex.Message, Is.EqualTo(step.Issues.Single()));
        }
    }
}
