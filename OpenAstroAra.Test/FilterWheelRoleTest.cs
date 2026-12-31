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
using System.Linq;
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

        /// <summary>A wheel of four slots that goes where it is told; the person's names for them are in the profile.</summary>
        private static async Task<(FilterWheelService Wheel, InMemoryProfileStore Store)> ConnectNamedAsync(FakeFilterWheelDevice device, params string[] labels) {
            var at = (short)Array.IndexOf(device.Names, "L");
            device.PositionScript = () => at;
            device.OnSetPosition = p => at = p;
            var store = new InMemoryProfileStore();
            store.PutFilterWheelLabels(new FilterWheelLabelsDto(labels));
            store.PutFilterWheelPolicy(new FilterWheelPolicyDto(HomeOnFirstConnect: false));
            var profile = new HeadlessProfileService();
            profile.ActiveProfile.FilterWheelSettings.FilterWheelFilters.Add(new FilterInfo("R", 0, 0)); // from another wheel
            var wheel = new FilterWheelService(profileService: profile, profileStore: store) { DeviceFactory = _ => device, RefreshPeriod = TimeSpan.FromMilliseconds(20) };
            await wheel.ConnectAsync(new ConnectRequestDto(Device), null, CancellationToken.None);
            await FakeMountRig.WaitForAsync(() => wheel.GetInstalledFilter() == "L", "the wheel's own names");
            return (wheel, store);
        }

        /// <summary>#2450 — the wheel says "L", "R ", nothing, "R"; the person named the third slot Ha.</summary>
        [TestCase("R", (short)-1, 1)]
        [TestCase("R", (short)0, 1)]
        [TestCase("R", (short)3, 3)]
        [TestCase("L", (short)2, 0)]
        [TestCase("Ha", (short)-1, 2)]
        [TestCase("Ha ", (short)0, 0)]
        [TestCase("Ha ", (short)2, 2)]
        [TestCase("Ha ", (short)9, 2)]
        [TestCase("OIII", (short)1, 1)]
        [TestCase("", (short)3, 3)]
        [TestCase("OIII", (short)-1, null)]
        [TestCase("OIII", (short)4, null)]
        public async Task A_wheel_finds_a_filter_by_the_name_of_its_slot_and_else_by_the_position(string name, short position, int? expected) {
            using var device = new FakeFilterWheelDevice { Names = ["L", "R ", "", "R"], FocusOffsets = [0, 0, 0, 0] };
            var (wheel, _) = await ConnectNamedAsync(device, "L", "Red", "Ha", "R");
            using var _wheel = wheel;

            var change = wheel.ChangeFilter(new FilterInfo(name, 0, position));

            if (expected is null) {
                Assert.That((await Assert.ThrowsAsync<EquipmentRefusedException>(() => change))!.Cause, Is.EqualTo(EquipmentRefusalCause.NotSupported));
            } else {
                await change;
                Assert.That(device.Position, Is.EqualTo(expected));
                Assert.That(wheel.GetInstalledFilter(), Is.EqualTo(expected switch { 0 => "L", 2 => "Ha", _ => "R" }));
            }
        }

        /// <summary>#2450 — each name that a slot can have from the wheel and from the person, for a plan that asks for Ha by name and
        /// position, by name, by position, and by neither. "asked": the slot is the filter asked for. "none": refused. Else the
        /// wheel uses the slot and says that it is another one.</summary>
        [TestCase("Ha", "Ha", "asked", "asked", "asked", "none")]
        [TestCase("Ha", "Red", "asked", "asked", "asked", "none")]
        [TestCase("Ha", "", "asked", "asked", "asked", "none")]
        [TestCase("", "Ha", "asked", "asked", "asked", "none")]
        [TestCase("Red", "Red", "other: Red", "none", "asked", "none")]
        [TestCase("Red", "Ha", "other: Red", "none", "asked", "none")]
        [TestCase("Red", "", "other: Red", "none", "asked", "none")]
        [TestCase("", "Red", "other: Red", "none", "asked", "none")]
        [TestCase("", "", "other: ", "none", "asked", "none")]
        public async Task A_wheel_says_when_the_filter_that_it_uses_is_another_one(string own, string label, string both, string byName, string byPosition, string neither) {
            using var device = new FakeFilterWheelDevice { Names = ["L", own] };
            var (wheel, _) = await ConnectNamedAsync(device, "L", label);
            using var _wheel = wheel;

            async Task<string> Ask(string name, short position) {
                await wheel.ChangeFilter(new FilterInfo("L", 0, 0));
                try {
                    var other = await wheel.ChangeFilter(new FilterInfo(name, 0, position));
                    Assert.That((device.Position, wheel.GetInstalledFilter()), Is.EqualTo(((short)1, own.Length > 0 ? own : label)));
                    return other is null ? "asked" : $"other: {other.Name}";
                } catch (EquipmentRefusedException ex) when (ex.Cause == EquipmentRefusalCause.NotSupported) {
                    return "none";
                }
            }

            Assert.That((await Ask("Ha", 1), await Ask("Ha", -1), await Ask("", 1), await Ask("", -1)), Is.EqualTo((both, byName, byPosition, neither)));
        }

        /// <summary>#2450 — the labels that a new profile has, and nobody typed: L is slot 0 there, and slot 1 of this wheel.</summary>
        [TestCase("L", 1)]
        [TestCase("R", 2)]
        [TestCase("B", 4)]
        public async Task A_name_from_Settings_never_takes_the_place_of_a_name_that_the_wheel_gives(string name, int expected) {
            using var device = new FakeFilterWheelDevice { Names = ["", "L", "R", "", "B"], FocusOffsets = [0, 0, 0, 0, 0] };
            var (wheel, store) = await ConnectNamedAsync(device, [.. FilterWheelLabelsDto.Default.Labels]);
            using var _wheel = wheel;

            Assert.That(await wheel.ChangeFilter(new FilterInfo(name, 0, -1)), Is.Null);

            Assert.That(((int)device.Position, wheel.GetInstalledFilter()), Is.EqualTo((expected, name)));
            await FakeMountRig.WaitForAsync(() => store.GetFilterWheelLabels().Labels.Count == 5, "the labels from the wheel");
            Assert.That(string.Join("|", store.GetFilterWheelLabels().Labels), Is.EqualTo("|L|R||B"), "nor in the app when the wheel is away");
        }

        /// <summary>#2450 — a wheel that names only L, with the names that a new profile has. Only a plan with no position gets the slot
        /// by such a name: with a position it is the slot from before, and the person hears of the other name.</summary>
        [TestCase("OIII", (short)4, 4, "Hα")]
        [TestCase("SII", (short)5, 5, "OIII")]
        [TestCase("R", (short)3, 3, "B")]
        [TestCase("SII", (short)7, 7, "")]
        [TestCase("R", (short)1, 1, null)]
        [TestCase("OIII", (short)-1, 5, null)]
        [TestCase("OIII", (short)8, 5, null)]
        public async Task A_name_from_Settings_does_not_overrule_the_position_that_the_plan_gives(string name, short position, int expected, string? other) {
            using var device = new FakeFilterWheelDevice { Names = ["L", "", "", "", "", "", "", ""], FocusOffsets = new int[8] };
            var (wheel, _) = await ConnectNamedAsync(device, [.. FilterWheelLabelsDto.Default.Labels]);
            using var _wheel = wheel;

            var told = await wheel.ChangeFilter(new FilterInfo(name, 0, position));

            Assert.That(((int)device.Position, told?.Name), Is.EqualTo((expected, other)));
        }

        /// <summary>#2450 — each wheel of three slots, with each set of names from Settings, for each plan. A plan gets the slot that it
        /// got before there were names from Settings, and those only help a plan that had none. Two differences: of two slots that
        /// the wheel names alike, the plan's position wins, and a plan that gives no name means its position, not the first slot
        /// with no name. The wheel says so when it goes by the position to a filter with another name, or with none.</summary>
        [Test]
        public void Each_plan_gets_the_slot_that_it_got_before_and_names_from_Settings_only_help_the_others() {
            string[] names = ["", "L", "R"];
            var threes = (from a in names from b in names from c in names select new[] { a, b, c }).ToList();
            var plans = (from name in names from position in Enumerable.Range(-1, 5) select new FilterInfo(name, 0, (short)position)).ToList();
            Assert.Multiple(() => {
                foreach (var own in threes) {
                    foreach (var labels in threes) {
                        string[] shown = [.. own.Select((n, i) => n.Length > 0 ? n : own.Contains(labels[i]) ? "" : labels[i])];
                        foreach (var plan in plans) {
                            var at = plan.Position is >= 0 and < 3 ? plan.Position : -1;
                            var before = Array.IndexOf(own, plan.Name) is >= 0 and var named ? named : at;
                            var expected = plan.Name.Length == 0 || (at >= 0 && own[at] == plan.Name) ? at
                                : before >= 0 ? before : Array.IndexOf(shown, plan.Name);
                            var told = expected >= 0 && plan.Name.Length > 0 && shown[expected] != plan.Name ? shown[expected] : null;

                            var found = FilterWheelService.FindSlot([.. own.Select((n, i) => new FilterSlotDto(i, n, 0))], labels, plan);

                            Assert.That((found?.Position ?? -1, found is null ? null : AskedFilter.Other(found, plan)?.Name), Is.EqualTo((expected, told)),
                                $"wheel {string.Join("|", own)}, Settings {string.Join("|", labels)}, plan {plan.Name} at {plan.Position}");
                        }
                    }
                }
            });
        }

        [Test]
        public async Task A_name_that_the_person_gives_a_slot_while_the_wheel_is_connected_counts_at_once() {
            using var device = new FakeFilterWheelDevice { Names = ["L", ""] };
            var (wheel, store) = await ConnectNamedAsync(device, "L", "Ha");
            using var _wheel = wheel;
            await wheel.ChangeFilter(new FilterInfo("Ha", 0, -1));

            store.PutFilterWheelLabels(new FilterWheelLabelsDto(["Lum", "OIII"]));

            Assert.That(wheel.GetInstalledFilter(), Is.EqualTo("OIII"), "the frames of now");
            Assert.That(string.Join(", ", (await wheel.GetAsync(CancellationToken.None))!.Slots.Select(s => s.Name)), Is.EqualTo("L, OIII"), "the wheel's own name stays");
            await Assert.ThrowsAsync<EquipmentRefusedException>(() => wheel.ChangeFilter(new FilterInfo("Ha", 0, -1)));
            await wheel.ChangeFilter(new FilterInfo("L", 0, -1));
            await wheel.ChangeFilter(new FilterInfo("OIII", 0, -1));
            Assert.That(device.Position, Is.EqualTo(1));
        }

        [Test]
        public async Task A_name_that_the_person_erases_while_the_wheel_is_connected_is_gone_everywhere() {
            using var device = new FakeFilterWheelDevice { Names = ["L", ""] };
            var (wheel, store) = await ConnectNamedAsync(device, "L", "Ha");
            using var _wheel = wheel;
            await wheel.ChangeFilter(new FilterInfo("Ha", 0, -1));

            store.PutFilterWheelLabels(new FilterWheelLabelsDto(["L", ""]));

            Assert.That(wheel.GetInstalledFilter(), Is.Empty, "a plan that asks for Ha does not find it, so the wheel must not say Ha");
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