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
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Test {

    /// <summary>GET /server/busy: Rig Occupancy first, then what no routine holds, and a mount that only tracks last.</summary>
    [TestFixture]
    public class RigBusyTest {

        /// <summary>An idle rig over fakes; each test makes one thing busy.</summary>
        internal sealed class Rig {
            public readonly RigOccupancy Occupancy;
            public readonly Mock<ICameraService> Camera = new();
            public readonly Mock<IGuideCameraPort> Guider = new();
            public readonly Mock<ITelescopeService> Telescope = new();
            public readonly Mock<IServerUpdateService> Update = new();
            public bool CalibrationBuild;
            public readonly Mock<IStorageDeviceService> Storage = new();

            public Rig(RigOccupancy? occupancy = null) {
                Occupancy = occupancy ?? new();
                Camera.Setup(c => c.IsFreeToCapture(It.IsAny<object>())).Returns(true);
                Mount("idle");
            }

            public void Mount(string? state) => Telescope.SetupGet(t => t.MotionReading).Returns(new MountMotionReading(state, Unknown: false));

            public RigBusy Check(ITelescopeService? mount = null) =>
                new(Occupancy, Camera.Object, Guider.Object, () => CalibrationBuild, mount ?? Telescope.Object, Update.Object, Storage.Object);

            public ServerBusyDto Read(ITelescopeService? mount = null) => Check(mount).Read();
        }

        private static readonly ServerBusyDto Idle = new(false, null);

        private static ServerBusyDto Busy(string reason) => new(true, reason);

        [TestCase("idle")]
        [TestCase("parked")]
        public void An_idle_rig_is_not_busy(string mount) {
            var rig = new Rig();
            rig.Mount(mount);
            rig.Guider.SetupGet(g => g.AppState).Returns("Looping"); // the guide camera's preview is not guiding
            Assert.That(rig.Read(), Is.EqualTo(Idle));
        }

        [Test]
        public void A_rig_with_no_mount_and_no_guider_is_not_busy() {
            var rig = new Rig();
            rig.Mount(null);
            Assert.That(rig.Read(), Is.EqualTo(Idle));
        }

        [Test]
        public void A_running_routine_gives_the_reason_it_registered() {
            var rig = new Rig();
            var center = new Mock<ICenteringService>();
            var bahtinov = new Mock<IBahtinovFocusService>();
            rig.Occupancy.RegisterCenter(() => center.Object).RegisterBahtinov(() => bahtinov.Object)
                .Register("a routine with no reason of its own", RigHolding.Disk, () => true);
            Assert.That(rig.Read(), Is.EqualTo(Busy("other")));
            bahtinov.SetupGet(b => b.IsActive).Returns(true);
            Assert.That(rig.Read(), Is.EqualTo(Busy("exposure")));
            center.SetupGet(c => c.IsCentering).Returns(true);
            Assert.That(rig.Read(), Is.EqualTo(Busy("slew")));
        }

        [Test]
        public void A_run_is_a_plan_and_polar_alignment_is_polar_align() {
            var rig = new Rig();
            var runs = new ActiveRunSessionRegistry();
            var polar = new Mock<IPolarAlignService>();
            polar.SetupGet(p => p.IsActive).Returns(true);
            rig.Occupancy.RegisterSession(runs, () => null).RegisterPolarAlign(() => polar.Object);
            Assert.That(rig.Read(), Is.EqualTo(Busy("polar-align")));
            runs.Enter(Guid.NewGuid());
            Assert.That(rig.Read(), Is.EqualTo(Busy("plan")));
        }

        [Test]
        public void One_exposure_is_busy() {
            var rig = new Rig();
            rig.Camera.Setup(c => c.IsFreeToCapture(It.IsAny<object>())).Returns(false);
            Assert.That(rig.Read(), Is.EqualTo(Busy("exposure")));
        }

        [Test]
        public void A_frame_still_being_saved_is_busy() {
            var rig = new Rig();
            rig.Camera.SetupGet(c => c.HasPendingFrameSaves).Returns(true);
            Assert.That(rig.Read(), Is.EqualTo(Busy("exposure")));
        }

        [TestCase("Guiding", "guiding")]
        [TestCase("Paused", "guiding")]
        [TestCase("LostLock", "guiding")]
        [TestCase("Calibrating", "calibration")]
        public void A_guider_that_guides_or_calibrates_is_busy(string appState, string reason) {
            var rig = new Rig();
            rig.Mount("tracking"); // a guided mount tracks: the guider names the reason
            rig.Guider.SetupGet(g => g.AppState).Returns(appState);
            Assert.That(rig.Read(), Is.EqualTo(Busy(reason)));
        }

        // The calibration screens start these on the guider: no routine holds them, and the guider reads "Stopped" meanwhile.
        [Test]
        public void A_dark_library_or_a_defect_map_that_is_built_is_a_calibration() {
            var rig = new Rig { CalibrationBuild = true };
            rig.Guider.SetupGet(g => g.AppState).Returns("Stopped");
            Assert.That(rig.Read(), Is.EqualTo(Busy("calibration")));
        }

        [Test]
        public void A_slewing_mount_is_busy() {
            var rig = new Rig();
            rig.Mount("slewing");
            Assert.That(rig.Read(), Is.EqualTo(Busy("slew")));
        }

        // The mount service keeps "not slewing" and "not tracking" for a read that failed, so its state says idle: over the real
        // service and a mount that answers everything else.
        [TestCase("Slewing")]
        [TestCase("Tracking")]
        public async Task A_connected_mount_whose_slewing_or_tracking_cannot_be_read_is_busy(string read) {
            var rig = new Rig();
            using var mount = await FakeMountRig.ConnectAsync(configure: f => f.TrackingOn = false);
            Assert.That(rig.Read(mount.Service), Is.EqualTo(Idle), "it stands still");

            mount.Fake.SlewingReadFails = read == "Slewing";
            mount.Fake.TrackingReadThrows = read == "Tracking" ? new TimeoutException("Tracking read timed out") : null;
            await FakeMountRig.WaitForAsync(() => rig.Read(mount.Service).Busy, "the failed read to count");
            Assert.That(rig.Read(mount.Service), Is.EqualTo(Busy("other")));
            var status = await mount.Service.GetAsync(CancellationToken.None);
            Assert.That((status!.State, status.Runtime.State), Is.EqualTo((EquipmentConnectionState.Connected, "idle")), "the mount's status says what it said before");

            mount.Fake.SlewingReadFails = false;
            mount.Fake.TrackingReadThrows = null;
            await FakeMountRig.WaitForAsync(() => !rig.Read(mount.Service).Busy, "the next good read to end it");
        }

        // It would hold up updates for as long as that mount is used.
        [Test]
        public async Task A_mount_whose_driver_has_no_slewing_or_tracking_read_is_not_busy() {
            using var mount = await FakeMountRig.ConnectAsync(configure: f => {
                f.SlewingScript = () => throw new ASCOM.NotImplementedException("Slewing");
                f.TrackingReadThrows = new ASCOM.NotImplementedException("Tracking");
            });
            Assert.That(new Rig().Read(mount.Service), Is.EqualTo(Idle));
        }

        [Test]
        public async Task A_mount_is_busy_from_its_connect_to_its_first_read_and_free_once_it_is_disconnected() {
            var rig = new Rig();
            using var firstRead = new ManualResetEventSlim(false);
            using var svc = new TelescopeService { DeviceFactory = _ => new FakeTelescopeDevice { TrackingOn = false, HoldReads = firstRead } };
            await svc.ConnectAsync(new ConnectRequestDto(new DiscoveredDeviceDto("mount-1", "Bench Mount", DeviceType.Telescope,
                "127.0.0.1", "127.0.0.1", 11111, 0, false)), null, CancellationToken.None);
            try {
                await FakeMountRig.WaitForAsync(() => svc.GetAsync(CancellationToken.None).Result?.State == EquipmentConnectionState.Connected, "the connect");
                Assert.That(rig.Read(svc), Is.EqualTo(Busy("other")), "nothing is read yet");
            } finally {
                firstRead.Set();
            }
            await FakeMountRig.WaitForAsync(() => !rig.Read(svc).Busy, "the first read");
            await svc.DisconnectAsync(null, CancellationToken.None);
            Assert.That(rig.Read(svc), Is.EqualTo(Idle), "a mount that is not connected is not busy");
        }

        [Test]
        public void A_package_install_is_busy() {
            var rig = new Rig();
            rig.Update.SetupGet(u => u.IsApplying).Returns(true);
            Assert.That(rig.Read(), Is.EqualTo(Busy("other")));
        }

        [Test]
        public void A_storage_helper_is_busy() {
            var rig = new Rig();
            rig.Storage.SetupGet(s => s.IsHelperRunning).Returns(true);
            Assert.That(rig.Read(), Is.EqualTo(Busy("other")));
        }

        // ADR 0025 rule 8 — a tracking mount is busy for this answer only: the register, which every other busy question
        // asks, still says the rig is free.
        [Test]
        public void A_mount_that_only_tracks_is_busy_here_and_free_for_every_other_question() {
            var rig = new Rig();
            rig.Mount("tracking");
            Assert.That(rig.Read(), Is.EqualTo(Busy("tracking")));
            Assert.That(rig.Occupancy.Holder(), Is.Null);
        }

        // It does not end by itself, and the mount tracks on for the seconds that the daemon is away.
        [Test]
        public void A_mount_that_only_tracks_does_not_hold_a_restart() {
            var rig = new Rig();
            rig.Mount("tracking");
            Assert.That(rig.Check().HoldsRestart(), Is.False);
        }

        [Test]
        public void A_tracking_mount_whose_slewing_cannot_be_read_holds_a_restart() {
            var rig = new Rig();
            rig.Telescope.SetupGet(t => t.MotionReading).Returns(new MountMotionReading("tracking", Unknown: true));
            Assert.That(rig.Check().HoldsRestart(), Is.True);
        }

        [Test]
        public void A_reading_that_throws_is_busy_and_not_an_error() {
            var routine = new Rig();
            routine.Occupancy.Register("broken", RigHolding.Disk, () => throw new InvalidOperationException("no answer"));
            var mount = new Rig();
            mount.Telescope.SetupGet(t => t.MotionReading).Throws(new TimeoutException());
            var update = new Rig();
            update.Update.SetupGet(u => u.IsApplying).Throws(new UnauthorizedAccessException());
            foreach (var rig in new[] { routine, mount, update }) {
                Assert.That(rig.Read(), Is.EqualTo(Busy("other")));
            }
        }
    }
}
