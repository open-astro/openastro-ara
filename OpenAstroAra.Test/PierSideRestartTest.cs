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
using OpenAstroAra.Core.Enums;
using OpenAstroAra.Equipment.Equipment.MyTelescope;
using OpenAstroAra.Equipment.Interfaces.Mediator;
using OpenAstroAra.Profile.Interfaces;
using OpenAstroAra.Server.Contracts;
using OpenAstroAra.Server.Services;
using OpenAstroAra.TestHarness.Alpaca;
using OpenAstroAra.TestHarness.Polling;
using System;
using System.Globalization;
using System.IO;
using System.Linq;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Test {

    /// <summary>
    /// #2355 — a mount whose driver works the pier side out from the hour angle was held across the meridian, and Ara's server
    /// restarts. The mount is still on the west side, unless something else may have happened to it.
    /// </summary>
    [TestFixture]
    [Category("IO")] // loopback HTTP and a file
    [Category("bench")] // loopback-only, runs in the default job too
    public class PierSideRestartTest {

        private static readonly DateTimeOffset Meridian = new(2026, 3, 20, 5, 0, 0, TimeSpan.Zero);
        private static readonly double TargetRa = SiteAstrometry.LocalSiderealTimeDeg(Meridian, 0) / 15.0;

        private string _dir = null!;
        private OpenAstroAra.Profile.Profile _profile = null!;
        private ScriptedAlpacaDevice _box = null!;
        private Mount _mount = null!;
        private PierSide? _namesItsSide; // set: the driver reads the side from the mount, not from the hour angle
        private DateTimeOffset _now;
        private string _deviceId = null!;

        private sealed record Mount(double RaHours, double DecDeg = 30, bool Slewing = false);

        [SetUp]
        public void SetUp() {
            _dir = Directory.CreateTempSubdirectory("ara-2355-").FullName;
            _profile = new OpenAstroAra.Profile.Profile();
            _profile.AstrometrySettings.Longitude = 0;
            _mount = new Mount(TargetRa);
            _namesItsSide = null;
            _now = Meridian - TimeSpan.FromMinutes(10);
            _deviceId = "mount-1";
            _box = ScriptedAlpacaDevice.Start(path => path.Split('/').Last() switch {
                "equatorialsystem" => "1",
                "slewing" => _mount.Slewing ? "true" : "false",
                "tracking" => "true",
                "atpark" or "athome" => "false",
                "rightascension" => _mount.RaHours.ToString(CultureInfo.InvariantCulture),
                "declination" => _mount.DecDeg.ToString(CultureInfo.InvariantCulture),
                "sideofpier" => (_namesItsSide ?? (HourAngle() < 0 ? PierSide.pierWest : PierSide.pierEast)) == PierSide.pierWest ? "1" : "0",
                _ => null,
            });
        }

        [TearDown]
        public async Task TearDown() {
            await _box.DisposeAsync().ConfigureAwait(false);
            _profile.Dispose();
            Directory.Delete(_dir, recursive: true);
        }

        private double HourAngle() => Math.IEEERemainder(SiteAstrometry.LocalSiderealTimeDeg(_now, 0) / 15.0 - _mount.RaHours, 24);

        // Ara's server starts, connects the mount and reads it.
        private async Task<TelescopeService> StartTheServerAsync(TimeSpan? readEvery = null) {
            var profile = new Mock<IProfileService>();
            profile.SetupGet(p => p.ActiveProfile).Returns(_profile);
            var service = new TelescopeService(profileService: profile.Object) {
                UtcNow = () => _now,
                RefreshPeriod = readEvery ?? TimeSpan.FromMilliseconds(50),
                PierSideStore = new FilePierSideStore(_dir),
            };
            await ConnectAsync(service, readAgain: readEvery is null).ConfigureAwait(false);
            return service;
        }

        private async Task ConnectAsync(TelescopeService service, bool readAgain = true) {
            var device = new DiscoveredDeviceDto(UniqueId: _deviceId, Name: "Bench mount", Type: DeviceType.Telescope, HostName: _box.BaseUri.Host,
                IpAddress: _box.BaseUri.Host, IpPort: _box.BaseUri.Port, AlpacaDeviceNumber: 0, UseHttps: false);
            await service.ConnectAsync(new ConnectRequestDto(device), null, CancellationToken.None).ConfigureAwait(false);
            await Poll.UntilAsync(() => service.GetInfo() is { Connected: true, Coordinates: not null }, TimeSpan.FromSeconds(15), "the mount to connect").ConfigureAwait(false);
            if (readAgain) {
                await ReadAgainAsync().ConfigureAwait(false);
            }
        }

        // Two more reads began, so one of them began after the call and is over, with what it writes.
        private async Task ReadAgainAsync() {
            int Reads() => _box.Gets.Count(g => g.EndsWith("/rightascension", StringComparison.Ordinal));
            var before = Reads();
            await Poll.UntilAsync(() => Reads() >= before + 3, TimeSpan.FromSeconds(15), "the mount to be read again").ConfigureAwait(false);
        }

        private async Task SeenBeforeTheMeridianAsync() {
            using var service = await StartTheServerAsync().ConfigureAwait(false);
            Assert.That(service.GetInfo().SideOfPier, Is.EqualTo(PierSide.pierWest));
        }

        [TestCase(false)]
        [TestCase(true)]
        public async Task A_mount_held_across_the_meridian_keeps_its_side_over_a_restart(bool stoodStillFirst) {
            using (var service = await StartTheServerAsync().ConfigureAwait(false)) {
                _now = Meridian + TimeSpan.FromMinutes(20);
                await ReadAgainAsync().ConfigureAwait(false);
                if (stoodStillFirst) { // tracking off: its right ascension runs on with the sky
                    for (var i = 0; i < 10; i++) {
                        StandStillFor(TimeSpan.FromMinutes(1));
                        await ReadAgainAsync().ConfigureAwait(false);
                    }
                }
            }
            _now += TimeSpan.FromMinutes(60); // it tracks (again)

            using var restarted = await StartTheServerAsync().ConfigureAwait(false);

            Assert.That(restarted.DriverSideOfPier, Is.EqualTo(PierSide.pierEast));
            var info = restarted.GetInfo();
            Assert.That((info.SideOfPier, info.SideBeforeMeridian), Is.EqualTo((PierSide.pierWest, (PierSide?)PierSide.pierWest)));
        }

        // The place in the file must not be an old one: a mount that tracks keeps its right ascension, but not its hour angle.
        [Test]
        public async Task A_mount_that_stopped_at_its_own_limit_while_Ara_was_off_keeps_its_side() {
            using (var service = await StartTheServerAsync().ConfigureAwait(false)) {
                for (var i = 0; i < 4; i++) { // until 10 minutes past the meridian
                    _now += TimeSpan.FromMinutes(5);
                    await ReadAgainAsync().ConfigureAwait(false);
                }
            }
            _now += TimeSpan.FromMinutes(2);
            StandStillFor(TimeSpan.FromMinutes(48));

            using var restarted = await StartTheServerAsync().ConfigureAwait(false);

            Assert.That(restarted.GetInfo().SideOfPier, Is.EqualTo(PierSide.pierWest));
        }

        [TestCase(1, ExpectedResult = PierSide.pierWest)]
        [TestCase(24, ExpectedResult = PierSide.pierEast)]
        public async Task<PierSide> A_reconnect_keeps_the_side_for_the_same_night_only(int hours) {
            using var service = await StartTheServerAsync().ConfigureAwait(false);
            await service.DisconnectAsync(null, CancellationToken.None).ConfigureAwait(false);
            await Poll.UntilAsync(() => !service.GetInfo().Connected, TimeSpan.FromSeconds(15), "the mount to disconnect").ConfigureAwait(false);
            _now = Meridian + TimeSpan.FromHours(hours); // the target is past the meridian both times: the driver says "east"

            await ConnectAsync(service).ConfigureAwait(false);

            return service.GetInfo().SideOfPier;
        }

        // A driver that says "west" well past the meridian reads the side from the mount. A few minutes past it, the clock of an
        // hour-angle driver can be late.
        [TestCase(20, ExpectedResult = PierSide.pierEast)]
        [TestCase(10, ExpectedResult = PierSide.pierWest)]
        public async Task<PierSide> A_driver_that_said_west_well_past_the_meridian_is_believed_after_a_restart(int minutesPast) {
            _namesItsSide = PierSide.pierWest;
            using (var service = await StartTheServerAsync().ConfigureAwait(false)) {
                _now = Meridian + TimeSpan.FromMinutes(minutesPast);
                await ReadAgainAsync().ConfigureAwait(false);
            }
            _namesItsSide = PierSide.pierEast; // a person flipped it by hand, at the same target
            _now += TimeSpan.FromMinutes(5);

            using var restarted = await StartTheServerAsync().ConfigureAwait(false);

            return restarted.GetInfo().SideOfPier;
        }

        private void StandStillFor(TimeSpan time) {
            var before = HourAngle();
            _now += time;
            _mount = _mount with { RaHours = _mount.RaHours + HourAngle() - before };
        }

        // Whatever may have moved the mount while nobody looked: no side is made up, so no flip comes from it.
        [TestCase("nothing", ExpectedResult = PierSide.pierWest)]
        [TestCase("another right ascension", ExpectedResult = PierSide.pierEast)]
        [TestCase("another declination", ExpectedResult = PierSide.pierEast)]
        [TestCase("another mount", ExpectedResult = PierSide.pierEast)]
        [TestCase("a slew", ExpectedResult = PierSide.pierEast)]
        [TestCase("the next night", ExpectedResult = PierSide.pierEast)]
        [TestCase("a clock that went back", ExpectedResult = PierSide.pierEast)]
        [TestCase("an unreadable file", ExpectedResult = PierSide.pierEast)]
        public async Task<PierSide> After_a_restart_the_drivers_word_counts_when_the_mount_may_have_moved(string what) {
            await SeenBeforeTheMeridianAsync().ConfigureAwait(false);
            _now = Meridian + TimeSpan.FromMinutes(20);
            switch (what) {
                case "another right ascension":
                    _mount = _mount with { RaHours = TargetRa - 0.2 };
                    break;
                case "another declination":
                    _mount = _mount with { DecDeg = 33 };
                    break;
                case "another mount":
                    _deviceId = "mount-2";
                    break;
                case "a slew":
                    _mount = _mount with { Slewing = true };
                    break;
                case "the next night":
                    _now += TimeSpan.FromHours(24);
                    break;
                case "a clock that went back":
                    _now = Meridian + TimeSpan.FromMinutes(20) - TimeSpan.FromDays(3);
                    break;
                case "an unreadable file":
                    await File.WriteAllTextAsync(Path.Combine(_dir, FilePierSideStore.FileName), "{").ConfigureAwait(false);
                    break;
            }
            using var restarted = await StartTheServerAsync().ConfigureAwait(false);
            return restarted.GetInfo().SideOfPier;
        }

        [Test]
        public async Task A_mount_that_slewed_before_the_restart_is_not_held_to_its_old_side() {
            using (var service = await StartTheServerAsync().ConfigureAwait(false)) {
                _now = Meridian + TimeSpan.FromMinutes(20);
                _mount = _mount with { Slewing = true }; // the flip
                await ReadAgainAsync().ConfigureAwait(false);
                _mount = _mount with { Slewing = false };
                await ReadAgainAsync().ConfigureAwait(false);
            }

            using var restarted = await StartTheServerAsync().ConfigureAwait(false);

            Assert.That(restarted.GetInfo().SideOfPier, Is.EqualTo(PierSide.pierEast));
        }

        // Its flip can end between two reads, on the same target. A server that stops right then must not say "west" when it is back.
        [Test]
        public async Task A_go_to_that_no_read_saw_is_in_the_file_when_it_ends() {
            await SeenBeforeTheMeridianAsync().ConfigureAwait(false);
            _now = Meridian + TimeSpan.FromMinutes(20);
            using var service = await StartTheServerAsync(readEvery: TimeSpan.FromHours(1)).ConfigureAwait(false);
            Assert.That((service.GetInfo().SideOfPier, new FilePierSideStore(_dir).Read()?.SideBeforeMeridian), Is.EqualTo((PierSide.pierWest, (PierSide?)PierSide.pierWest)));

            var target = new Coordinates(_mount.RaHours, _mount.DecDeg, Epoch.JNOW, Coordinates.RAType.Hours);
            Assert.That(await service.SlewToCoordinatesAsync(target, MoveAsker.Session, CancellationToken.None).ConfigureAwait(false), Is.True);

            Assert.That(new FilePierSideStore(_dir).Read(), Is.Null);
        }

        // Ara saw the mount go to a target past the meridian, so nobody has to be asked about it, also after a restart. Not when the
        // mount may have moved while Ara was off.
        [TestCase(false, ExpectedResult = false)]
        [TestCase(true, ExpectedResult = true)]
        public async Task<bool> A_go_to_past_the_meridian_is_remembered_over_a_restart(bool movedWhileOff) {
            _now = Meridian + TimeSpan.FromMinutes(20);
            using (var service = await StartTheServerAsync().ConfigureAwait(false)) {
                Assert.That(service.GetInfo().SideInDoubt, Is.True, "first seen past the meridian");
                var target = new Coordinates(_mount.RaHours, _mount.DecDeg, Epoch.JNOW, Coordinates.RAType.Hours);
                Assert.That(await service.SlewToCoordinatesAsync(target, MoveAsker.Session, CancellationToken.None).ConfigureAwait(false), Is.True);
                await ReadAgainAsync().ConfigureAwait(false);
                Assert.That(service.GetInfo().SideInDoubt, Is.False);
            }
            _now += TimeSpan.FromMinutes(30);
            if (movedWhileOff) {
                _mount = _mount with { RaHours = TargetRa - 0.2 };
            }

            using var restarted = await StartTheServerAsync().ConfigureAwait(false);

            Assert.That(restarted.GetInfo().SideBeforeMeridian, Is.Null, "it says nothing about the side before the meridian");
            return restarted.GetInfo().SideInDoubt;
        }

        // A plan with no go-to, started past the meridian on a mount that may have moved, or that Ara never saw. 150 minutes: past the
        // hour in which NINA still makes a late flip. No "Stop before meridian" is set, and the mount is stopped all the same.
        [TestCase("known", 20)]
        [TestCase("known", 150)]
        [TestCase("not reported", 20)]
        [TestCase("switched off", 150)]
        [TestCase("right", 150)]
        public async Task A_plan_on_a_mount_whose_side_nobody_knows_asks_first_and_flips_after_Resume_before_its_first_frame(string pierSide, double minutes) {
            await using var night = await NightAfterARestartAsync(minutes, PierSide.pierWest, pierSide, unreadable: true).ConfigureAwait(false);

            await night.StartAsync().ConfigureAwait(false);
            var asks = await night.WaitForStateAsync(SequenceRunState.PausedAwaitingUser).ConfigureAwait(false);
            await night.MeridianWatchTickAsync().ConfigureAwait(false);

            Assert.That((night.Frames.Count, night.Mount.GoTos.Count, night.Mount.Tracking, night.Guiding), Is.EqualTo((0, 0, false, false)), night.TimelineText);
            Assert.That(asks.CurrentInstructionDescription, Does.Contain("press Resume"));

            await night.Sequencer.ResumeAsync(night.SequenceId, null, null, CancellationToken.None).ConfigureAwait(false);
            await night.WaitForStateAsync(SequenceRunState.Completed).ConfigureAwait(false);

            Assert.That(night.Mount.GoTos, Has.Count.EqualTo(1), night.TimelineText);
            Assert.That(night.Frames, Has.Count.EqualTo(2));
            Assert.That(night.Frames.Select(f => (f.MechanicalSide, f.Tracking, f.Guiding)), Is.All.EqualTo((PierSide.pierEast, true, true)), night.TimelineText);
            Assert.That(night.Mount.AtPark, Is.False);
        }

        // The person's Resume can come before the watch looked at the mount, and the mount can be on the right side already.
        [TestCase(PierSide.pierWest)]
        [TestCase(PierSide.pierEast)]
        public async Task A_Resume_that_comes_before_the_mount_was_stopped_flips_too(PierSide side) {
            await using var night = await NightAfterARestartAsync(20, side, unreadable: true).ConfigureAwait(false);
            await night.StartAsync().ConfigureAwait(false);
            await night.WaitForStateAsync(SequenceRunState.PausedAwaitingUser).ConfigureAwait(false);

            await night.Sequencer.ResumeAsync(night.SequenceId, null, null, CancellationToken.None).ConfigureAwait(false);
            await night.WaitForStateAsync(SequenceRunState.Completed).ConfigureAwait(false);

            Assert.That(night.Mount.GoTos, Has.Count.EqualTo(1), night.TimelineText);
            Assert.That(night.Frames.Select(f => f.MechanicalSide), Is.All.EqualTo(PierSide.pierEast), night.TimelineText);
            Assert.That(night.Notifications.Select(n => n.Title), Has.None.EqualTo(FlipNightRig.FailedTitle));
        }

        // The person's own go-to puts the mount on the right side: nothing is left to flip.
        [Test]
        public async Task A_person_who_sends_the_mount_to_the_target_before_Resume_gets_no_flip_after_it() {
            await using var night = await NightAfterARestartAsync(20, PierSide.pierWest, unreadable: true).ConfigureAwait(false);
            await night.StartAsync().ConfigureAwait(false);
            await night.WaitForStateAsync(SequenceRunState.PausedAwaitingUser).ConfigureAwait(false);
            var target = new Coordinates(FlipNightRig.TargetRaHours, FlipNightRig.TargetDecDeg, Epoch.JNOW, Coordinates.RAType.Hours);
            Assert.That(await night.Telescope.SlewToCoordinatesAsync(target, MoveAsker.Session, CancellationToken.None).ConfigureAwait(false), Is.True);

            await night.Sequencer.ResumeAsync(night.SequenceId, null, null, CancellationToken.None).ConfigureAwait(false);
            await night.WaitForStateAsync(SequenceRunState.Completed).ConfigureAwait(false);

            Assert.That(night.Mount.GoTos, Has.Count.EqualTo(1), "the person's own. " + night.TimelineText);
            Assert.That(night.Timeline, Has.None.EqualTo("recentre"), night.TimelineText);
            Assert.That(night.Frames.Select(f => f.MechanicalSide), Is.All.EqualTo(PierSide.pierEast), night.TimelineText);
        }

        [Test]
        public void A_side_that_could_not_be_removed_from_the_file_is_removed_later() {
            var store = new FilePierSideStore(_dir);
            store.Store(new PierSideSeen("mount-1", PierSide.pierWest, PierSide.pierWest, TargetRa, -0.1, 30, _now));
            var path = Path.Combine(_dir, FilePierSideStore.FileName);
            File.Move(path, path + ".aside");
            Directory.CreateDirectory(path); // the file cannot be deleted now

            store.Store(null);
            Assert.That(PierSideWatch.IsOutOfDate(store.Read(), null), Is.True, "the next read of the mount tries again");

            Directory.Delete(path);
            File.Move(path + ".aside", path);
            store.Store(null);
            Assert.That((File.Exists(path), store.Read()), Is.EqualTo((false, (PierSideSeen?)null)));
        }

        // A plan with no go-to, started by the person after the restart, on a mount that Ara saw before the meridian.
        // 150 minutes: past the hour in which NINA still makes a late flip.
        [TestCase("known", 20)]
        [TestCase("known", 150)]
        [TestCase("not reported", 150)]
        [TestCase("switched off", 150)]
        public async Task A_plan_with_no_go_to_that_starts_past_the_meridian_after_a_restart_flips_before_its_first_frame(string pierSide, double minutes) {
            await using var night = await NightAfterARestartAsync(minutes, PierSide.pierWest, pierSide).ConfigureAwait(false);
            Assert.That(night.Mount.GoTos, Is.Empty, "the restart alone moves nothing");

            await night.StartAsync().ConfigureAwait(false);
            await night.WaitForStateAsync(SequenceRunState.Completed).ConfigureAwait(false);

            Assert.That(night.Mount.GoTos, Has.Count.EqualTo(1), night.TimelineText);
            Assert.That(night.Frames.Select(f => f.MechanicalSide), Is.All.EqualTo(PierSide.pierEast), night.TimelineText);
        }

        // Ara cannot see such a flip: the mount is on the same target. It keeps the old side, also against a driver that names the
        // right one, until the plan's flip routine, which runs for nothing.
        [TestCase(false)]
        [TestCase(true)]
        public async Task A_mount_that_a_person_flipped_while_Ara_was_off_runs_the_flip_routine_once_and_stays_on_its_side(bool driverNamesTheRightSide) {
            await using var night = await NightAfterARestartAsync(20, PierSide.pierEast, driverNamesTheRightSide ? "right" : "known").ConfigureAwait(false);

            await night.StartAsync().ConfigureAwait(false);
            await night.WaitForStateAsync(SequenceRunState.Completed).ConfigureAwait(false);

            Assert.That(night.Mount.GoTos, Has.Count.EqualTo(1), "to where the mount points already. " + night.TimelineText);
            Assert.That(night.Frames.Select(f => (f.MechanicalSide, f.Side)), Is.All.EqualTo((PierSide.pierEast, PierSide.pierEast)), night.TimelineText);
            Assert.That(night.Mount.AtPark, Is.False);
        }

        // Ara saw the mount on its target 10 minutes before the meridian; its server is back that long after it.
        private async Task<FlipNightRig> NightAfterARestartAsync(double minutes, PierSide side, string pierSide = "known", bool unreadable = false) {
            var mount = pierSide switch {
                "not reported" => FakeGemBehaviour.Unknown,
                "right" => FakeGemBehaviour.Physical,
                _ => FakeGemBehaviour.HourAngle,
            };
            var plan = new FlipNightPlan(mount, TimeSpan.FromMinutes(-10)) {
                Frames = 2, UseSideOfPier = pierSide != "switched off", PierSideStore = new FilePierSideStore(_dir),
            };
            var before = await FlipNightRig.ConnectAsync(plan).ConfigureAwait(false);
            await Poll.UntilAsync(() => File.Exists(Path.Combine(_dir, FilePierSideStore.FileName)), TimeSpan.FromSeconds(10), "the side to be kept").ConfigureAwait(false);
            await before.DisposeAsync().ConfigureAwait(false);
            if (unreadable) {
                await File.WriteAllTextAsync(Path.Combine(_dir, FilePierSideStore.FileName), "{").ConfigureAwait(false);
            }
            plan = plan with { StartsAt = TimeSpan.FromMinutes(minutes), MountStartsOn = side, PierSideStore = new FilePierSideStore(_dir), ReadsTheMountInTheBackground = unreadable };
            return await FlipNightRig.ConnectAsync(plan).ConfigureAwait(false);
        }
    }
}