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
using OpenAstroAra.Core.Model;
using OpenAstroAra.Core.Model.Equipment;
using OpenAstroAra.Sequencer.Connections;
using OpenAstroAra.Sequencer.SequenceItem.FilterWheel;
using OpenAstroAra.Server.Contracts;
using OpenAstroAra.Server.Services;
using System;
using System.IO;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Test {

    /// <summary>
    /// #1545 / ADR 0023 — the filter wheel as the Sequencer sees it (<see cref="IFilterWheelRole"/>) and as the daemon's own code
    /// sees it (<see cref="IFilterWheelPort"/>): a filter that is not known is unknown, and a change that did not go out is refused.
    /// </summary>
    [TestFixture]
    public class FilterWheelRoleTest {

        private static readonly DiscoveredDeviceDto Device = new("wheel-1", "Bench Wheel", DeviceType.FilterWheel, "127.0.0.1", "127.0.0.1", 11111, 0, false);

        private static async Task<FilterWheelService> ConnectAsync(FakeFilterWheelDevice device) {
            var wheel = new FilterWheelService { DeviceFactory = _ => device, RefreshPeriod = TimeSpan.FromMilliseconds(20) };
            await wheel.ConnectAsync(new ConnectRequestDto(Device), null, CancellationToken.None);
            await FakeMountRig.WaitForAsync(() => wheel.GetReading().Filter is not null, "the wheel's filter");
            return wheel;
        }

        [Test]
        public async Task A_wheel_that_is_not_connected_has_no_filter_even_after_the_daemon_stopped() {
            using var never = new FilterWheelService();
            Assert.That((never.GetReading(), never.GetInstalledFilter()), Is.EqualTo((default(FilterWheelReading), (string?)null)));

            using var device = new FakeFilterWheelDevice();
            var wheel = await ConnectAsync(device);
            Assert.That((wheel.GetReading().Connected, wheel.GetInstalledFilter()), Is.EqualTo((true, "R")), "the wheel stands at position 1");
            wheel.Dispose();

            Assert.That((wheel.GetReading(), wheel.GetInstalledFilter()), Is.EqualTo((default(FilterWheelReading), (string?)null)));
        }

        [Test]
        public async Task A_wheel_may_come_back_when_it_was_lost_but_not_when_the_person_let_it_go() {
            using var device = new FakeFilterWheelDevice();
            using var wheel = await ConnectAsync(device);
            await wheel.DisconnectAsync(null, CancellationToken.None);
            Assert.That(wheel.GetReading(), Is.EqualTo(default(FilterWheelReading)));

            using var lost = new FilterWheelService { DeviceFactory = _ => throw new InvalidOperationException("not there") };
            await lost.ConnectAsync(new ConnectRequestDto(Device), null, CancellationToken.None);
            await FakeMountRig.WaitForAsync(() => lost.GetAsync(CancellationToken.None).Result?.State == EquipmentConnectionState.Error, "the failed connect");
            Assert.That(lost.GetReading(), Is.EqualTo(new FilterWheelReading(false, null, MayComeBack: true)));
        }

        [Test]
        public async Task A_wheel_that_turns_is_connected_and_has_no_filter() {
            using var device = new FakeFilterWheelDevice();
            using var wheel = await ConnectAsync(device);

            device.PositionScript = () => -1; // ASCOM: between two filters

            await FakeMountRig.WaitForAsync(() => wheel.GetReading().Filter is null, "the turn to be read");
            Assert.That((wheel.GetReading().Connected, wheel.GetInstalledFilter()), Is.EqualTo((true, (string?)null)));
        }

        // The frames of that time would carry the name of a filter that a person is just taking out.
        [Test]
        public async Task Nobody_knows_the_filter_in_the_light_path_while_a_person_is_asked_to_change_it() {
            var dir = Directory.CreateTempSubdirectory("fw-role-").FullName;
            try {
                var store = new InMemoryProfileStore();
                store.PutFilterWheelLabels(new FilterWheelLabelsDto(["L", "R"]));
                using var alpaca = new FilterWheelService();
                using var manual = new ManualFilterWheelService(profileStore: store, profileService: new HeadlessProfileService(), profileDir: dir);
                using var router = new FilterWheelRouter(alpaca, manual);
                await router.ConnectAsync(new ConnectRequestDto(ManualFilterWheelService.Descriptor), null, CancellationToken.None);
                await manual.ReportInstalledAsync(0, CancellationToken.None);
                Assert.That(router.GetInstalledFilter(), Is.EqualTo("L"));

                var change = router.ChangeFilter(new FilterInfo("R", 0, 1), token: CancellationToken.None);

                Assert.That(router.GetInstalledFilter(), Is.Null);
                Assert.That(router.GetReading().Filter?.Name, Is.EqualTo("L"), "a trigger still knows which filter it was");
                await manual.ReportInstalledAsync(1, CancellationToken.None);
                await change.WaitAsync(TimeSpan.FromSeconds(10));
                Assert.That(router.GetInstalledFilter(), Is.EqualTo("R"));
            } finally {
                Directory.Delete(dir, recursive: true);
            }
        }

        [Test]
        public async Task A_filter_change_on_a_wheel_that_is_not_connected_is_refused() {
            using var wheel = new FilterWheelService();
            foreach (var disposed in new[] { false, true }) {
                if (disposed) {
                    wheel.Dispose();
                }
                var ex = await Assert.ThrowsAsync<EquipmentRefusedException>(() => wheel.ChangeFilter(new FilterInfo(" ", 0, 1), token: CancellationToken.None));
                Assert.That(ex!.Cause, Is.EqualTo(EquipmentRefusalCause.NotConnected));
                Assert.That(ex.Message, Is.EqualTo("The filter did not change to position 2: the filter wheel is not connected."));
            }
        }

        // The stand-in from before said that the filter was in place.
        [Test]
        public async Task A_sequencer_built_without_a_filter_wheel_refuses_its_step() {
            var profile = new HeadlessProfileService();
            var step = HeadlessSequencerFactory.WithDefaults(profileService: profile).GetItem<SwitchFilter>()!;
            step.Filter = new FilterInfo("R", 0, 1);
            profile.ActiveProfile.FilterWheelSettings.FilterWheelFilters.Add(step.Filter);

            Assert.That(step.Validate(), Is.False);
            var ex = await Assert.ThrowsAsync<EquipmentRefusedException>(() => step.Execute(new Progress<ApplicationStatus>(), CancellationToken.None));
            Assert.That(ex!.Cause, Is.EqualTo(EquipmentRefusalCause.NotSupported));
        }
    }
}