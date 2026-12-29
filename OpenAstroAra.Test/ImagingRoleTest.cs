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
using OpenAstroAra.Equipment.Model;
using OpenAstroAra.Sequencer.Connections;
using OpenAstroAra.Sequencer.SequenceItem.Imaging;
using OpenAstroAra.Server.Contracts;
using OpenAstroAra.Server.Services;
using System;
using System.IO;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Test {

    /// <summary>#1545 / ADR 0023 — how the Sequencer takes a frame (<see cref="IImagingRole"/>): a frame that was not taken says why,
    /// as a refusal when no exposure can be stored and as a failed step when this one failed.</summary>
    [TestFixture]
    [Category("IO")] // #1265 — a real folder
    public class ImagingRoleTest {

        private static readonly DiscoveredDeviceDto Device = new("cam-1", "Bench Camera", DeviceType.Camera, "127.0.0.1", "127.0.0.1", 11111, 0, false);

        private string _dir = null!;

        [SetUp]
        public void SetUp() => _dir = Directory.CreateTempSubdirectory("imaging-role-").FullName;

        [TearDown]
        public void TearDown() => Directory.Delete(_dir, recursive: true);

        private static async Task ConnectAsync(CameraService svc) {
            await svc.ConnectAsync(new ConnectRequestDto(Device), null, CancellationToken.None);
            await FakeMountRig.WaitForAsync(() => svc.GetReading().Connected, "the camera's connection");
        }

        private static Task CaptureAsync(CameraService svc) =>
            svc.CaptureImage(new CaptureSequence { ExposureTime = 0.01, ImageType = "BIAS" }, CancellationToken.None, null, "M42");

        [Test]
        public async Task A_frame_that_no_catalog_can_take_is_refused_before_the_shutter_opens() {
            using var camera = new FakeCameraDevice { HoldsImage = true };
            using var svc = new CameraService(fallbackFramesDir: _dir) { DeviceFactory = _ => camera };
            await ConnectAsync(svc);

            var ex = await Assert.ThrowsAsync<EquipmentRefusedException>(() => CaptureAsync(svc));

            Assert.That((ex!.Cause, camera.Exposures), Is.EqualTo((EquipmentRefusalCause.NotSupported, 0)));
        }

        [Test]
        public async Task A_capture_that_fails_on_a_full_disk_fails_the_step_and_does_not_ask_for_the_camera() {
            var store = new InMemoryProfileStore();
            // A threshold above every real disk: the disk counts as full.
            store.PutStorageSettings(store.GetStorageSettings() with { SaveDirectory = _dir, MinFreeDiskWarnGb = 2_000_000, MinFreeDiskCriticalGb = 1_000_000 });
            store.PutSafetyPolicies(store.GetSafetyPolicies() with { OnDiskSpaceCritical = "abort" });
            using var camera = new FakeCameraDevice { HoldsImage = true };
            using var svc = new CameraService(frames: Mock.Of<IFrameRepository>(), fallbackFramesDir: _dir, profileStore: store) {
                DeviceFactory = _ => camera,
                StoreMountedProbe = () => null,
            };
            await ConnectAsync(svc);

            var ex = await Assert.ThrowsAsync<SequenceEntityFailedException>(() => CaptureAsync(svc));

            Assert.That(ex!.Message, Does.StartWith("capture of 'M42' failed"));
            Assert.That(camera.Exposures, Is.Zero);
        }

        [Test]
        public async Task A_sequencer_built_without_imaging_refuses_the_exposure() {
            var step = HeadlessSequencerFactory.WithDefaults().GetItem<TakeExposure>()!;
            step.ExposureTime = 1;

            var ex = await Assert.ThrowsAsync<EquipmentRefusedException>(() => step.Execute(new Progress<ApplicationStatus>(), CancellationToken.None));

            Assert.That((ex!.Cause, step.ExposureCount), Is.EqualTo((EquipmentRefusalCause.NotSupported, 0)));
        }
    }
}