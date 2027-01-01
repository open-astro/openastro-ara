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
using OpenAstroAra.Core.Model.Equipment;
using OpenAstroAra.Core.Utility;
using OpenAstroAra.Equipment.Interfaces;
using OpenAstroAra.Equipment.Interfaces.Mediator;
using OpenAstroAra.Equipment.Model;
using OpenAstroAra.Image.Interfaces;
using OpenAstroAra.PlateSolving;
using OpenAstroAra.PlateSolving.Interfaces;
using OpenAstroAra.Server.Contracts;
using OpenAstroAra.Server.Services;
using System;
using System.IO;
using System.Linq;
using System.Threading;
using System.Threading.Tasks;
using DeviceType = OpenAstroAra.Server.Contracts.DeviceType;

namespace OpenAstroAra.Test {

    /// <summary>#2450 — a plate solve puts back the slot that it read. Only the plan's filter step looks for a filter by its name.</summary>
    [TestFixture]
    public class PlateSolveFilterSlotTest {

        private static ConnectRequestDto Wheel(string id) => new(new DiscoveredDeviceDto(id, id, DeviceType.FilterWheel, "127.0.0.1", "127.0.0.1", 11111, 0, false));

        /// <summary>The wheel does not name its last slot. The profile still has the name from the wheel before, Ha, and this wheel
        /// gives that name to another slot.</summary>
        [Test]
        public async Task A_plate_solve_leaves_the_wheel_on_a_slot_whose_old_name_another_slot_has_now([Values] bool wheelBeforeWasManual, [Values] bool centerWithFilter) {
            var dir = Directory.CreateTempSubdirectory("solve-slot-").FullName;
            try {
                var profile = new HeadlessProfileService();
                var store = new InMemoryProfileStore();
                store.PutFilterWheelPolicy(new FilterWheelPolicyDto(HomeOnFirstConnect: false));
                store.PutFilterWheelLabels(new FilterWheelLabelsDto(["L", "R", "G", "Ha"]));
                short at = 0;
                FakeFilterWheelDevice Device(params string[] names) =>
                    new() { Names = names, FocusOffsets = new int[names.Length], PositionScript = () => at, OnSetPosition = p => at = p };
                using var before = Device("L", "R", "G", "Ha");
                using var now = Device("L", "Ha", "OIII", "");
                var device = before;
                using var alpaca = new FilterWheelService(profileService: profile, profileStore: store) { DeviceFactory = _ => device, RefreshPeriod = TimeSpan.FromMilliseconds(20) };
                using var manual = new ManualFilterWheelService(profileStore: store, profileService: profile, profileDir: dir);
                using var router = new FilterWheelRouter(alpaca, manual);
                string? NameInProfile(int slot) {
                    lock (FilterWheelService.ProfileFiltersLock) {
                        return profile.ActiveProfile.FilterWheelSettings.FilterWheelFilters.FirstOrDefault(f => f.Position == slot)?.Name;
                    }
                }
                await router.ConnectAsync(wheelBeforeWasManual ? new ConnectRequestDto(ManualFilterWheelService.Descriptor) : Wheel("before"), null, CancellationToken.None);
                await FakeMountRig.WaitForAsync(() => NameInProfile(3) == "Ha", "the filters of the wheel before");
                await router.DisconnectAsync(null, CancellationToken.None);
                device = now;
                await router.ConnectAsync(Wheel("now"), null, CancellationToken.None);
                await FakeMountRig.WaitForAsync(() => NameInProfile(1) == "Ha", "the filters of the wheel of now");
                await router.ChangeFilter(new FilterInfo("SII", 0, 3));
                Assert.That((at, router.GetReading().Filter?.Name), Is.EqualTo(((short)3, "Ha")));

                if (centerWithFilter) {
                    await CenterAsync(router, router.GetReading().Filter!, () => Assert.That(at, Is.EqualTo(3), "the filter of the solve"));
                } else {
                    await CaptureAsync(router);
                }

                Assert.That(at, Is.EqualTo(3));
            } finally {
                Directory.Delete(dir, recursive: true);
            }
        }

        private static Task<PlateSolveResult> CaptureAsync(IPlateSolveFilterWheel wheel) {
            var camera = new Mock<IPlateSolveCamera>();
            camera.Setup(c => c.CaptureAndPrepareImage(It.IsAny<CaptureSequence>(), It.IsAny<PrepareImageParameters>(), It.IsAny<CancellationToken>(), It.IsAny<IProgress<ApplicationStatus>?>()))
                .ReturnsAsync(Mock.Of<IRenderedImage>());
            var images = new Mock<IImageSolver>();
            images.Setup(s => s.Solve(It.IsAny<IImageData>(), It.IsAny<PlateSolveParameter>(), It.IsAny<IProgress<ApplicationStatus>>(), It.IsAny<CancellationToken>()))
                .ReturnsAsync(new PlateSolveResult { Success = true });
            return new CaptureSolver(Mock.Of<IPlateSolver>(), Mock.Of<IPlateSolver>(), camera.Object, wheel) { ImageSolver = images.Object }
                .Solve(new CaptureSequence(), new CaptureSolverParameter { FocalLength = 448, PixelSize = 3.76, Binning = 1, Attempts = 1 }, null, null, CancellationToken.None);
        }

        private static Task<PlateSolveResult> CenterAsync(IPlateSolveFilterWheel wheel, FilterInfo filter, Action atSolve) {
            var frames = new Mock<ICaptureSolver>();
            frames.Setup(c => c.Solve(It.IsAny<CaptureSequence>(), It.IsAny<CaptureSolverParameter>(), It.IsAny<IProgress<PlateSolveProgress>?>(), It.IsAny<IProgress<ApplicationStatus>?>(), It.IsAny<CancellationToken>()))
                .Callback(atSolve).ReturnsAsync(new PlateSolveResult { Success = false });
            return new CenteringSolver(Mock.Of<IPlateSolver>(), Mock.Of<IPlateSolver>(), Mock.Of<IPlateSolveCamera>(), Mock.Of<IPlateSolveMount>(), wheel, Mock.Of<IPlateSolveDome>(), Mock.Of<IDomeFollower>()) { CaptureSolver = frames.Object }
                .Center(new CaptureSequence { FilterType = filter }, new CenterSolveParameter { Asker = MoveAsker.Center, Coordinates = new(6.0, 45.0, Epoch.J2000, Coordinates.RAType.Hours), Threshold = 1.0, Attempts = 1 }, null, null, CancellationToken.None);
        }
    }
}
