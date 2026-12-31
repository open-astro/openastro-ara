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
using OpenAstroAra.Core.Model.Equipment;
using OpenAstroAra.Server.Contracts;
using OpenAstroAra.Server.Services;
using System.Collections.Generic;

namespace OpenAstroAra.Test {

    /// <summary>How the filters of the wheel and those of the profile come together (<see cref="FilterWheelService"/>): the
    /// import on connect, the mirrored slot labels and the filter a position stands for. Over made-up slots, with no wheel.</summary>
    [TestFixture]
    public class FilterWheelProfileFiltersTest {

        private static List<FilterSlotDto> SampleSlots() => new() {
            new FilterSlotDto(Position: 0, Name: "L", FocusOffset: 0),
            new FilterSlotDto(Position: 1, Name: "R", FocusOffset: 10),
            new FilterSlotDto(Position: 2, Name: "G", FocusOffset: 20),
        };

        [Test]
        public void SyncProfileFilters_populates_an_empty_profile_from_the_device() {
            var profile = new List<FilterInfo>();
            FilterWheelService.SyncProfileFilters(profile, SampleSlots());

            Assert.That(profile, Has.Count.EqualTo(3));
            Assert.That(profile[0].Name, Is.EqualTo("L"));
            Assert.That(profile[1].FocusOffset, Is.EqualTo(10));
            Assert.That(profile[2].Position, Is.EqualTo((short)2));
        }

        [Test]
        public void SyncProfileFilters_keeps_user_edited_settings_but_takes_the_device_name() {
            var userEdited = new FilterInfo("Luminance (custom)", 5, 0) { AutoFocusExposureTime = 3.5 };
            var profile = new List<FilterInfo> { userEdited };
            FilterWheelService.SyncProfileFilters(profile, SampleSlots());

            Assert.That(profile, Has.Count.EqualTo(3));
            Assert.That(profile, Does.Contain(userEdited),
                "an existing profile entry at a still-valid position keeps its settings");
            Assert.That(userEdited.AutoFocusExposureTime, Is.EqualTo(3.5));
            Assert.That(userEdited.FocusOffset, Is.EqualTo(5));
            Assert.That(userEdited.Name, Is.EqualTo("L"), "the wheel's (Alpaca) name is the truth");
        }

        [Test]
        public void SyncProfileFilters_keeps_the_profile_name_for_an_unnamed_device_slot() {
            var named = new FilterInfo("Ha", 0, 0);
            var profile = new List<FilterInfo> { named };
            FilterWheelService.SyncProfileFilters(profile, new List<FilterSlotDto> {
                new(Position: 0, Name: "  ", FocusOffset: 0),
            });
            Assert.That(named.Name, Is.EqualTo("Ha"));
        }

        [Test]
        public void SlotLabels_follow_the_device_slots_within_the_labels_limits() {
            Assert.That(FilterWheelService.SlotLabels(SampleSlots()), Is.EqualTo(new List<string> { "L", "R", "G" }));
            Assert.That(FilterWheelService.SlotLabels(new List<FilterSlotDto>()), Is.Null);

            var many = new List<FilterSlotDto>();
            for (var i = 0; i < 40; i++) {
                many.Add(new FilterSlotDto(Position: i, Name: i == 0 ? new string('x', 80) : $" Filter {i + 1} ", FocusOffset: 0));
            }
            var labels = FilterWheelService.SlotLabels(many)!;
            Assert.That(labels, Has.Count.EqualTo(32));
            Assert.That(labels[0], Has.Length.EqualTo(64));
            Assert.That(labels[1], Is.EqualTo("Filter 2"));
        }

        [Test]
        public void MirrorSlotLabels_writes_the_wheel_names_over_the_default_labels() {
            var store = new InMemoryProfileStore();
            using var svc = new FilterWheelService(profileStore: store);
            var wheel = new List<FilterSlotDto> {
                new(Position: 0, Name: "Luminance", FocusOffset: 0),
                new(Position: 1, Name: "Ha", FocusOffset: 0),
            };
            svc.MirrorSlotLabels(wheel);
            Assert.That(store.GetFilterWheelLabels().Labels, Is.EqualTo(new List<string> { "Luminance", "Ha" }));
        }

        [Test]
        public void MirrorSlotLabels_keeps_the_profile_label_for_an_unnamed_device_slot() {
            var store = new InMemoryProfileStore();
            store.PutFilterWheelLabels(new FilterWheelLabelsDto(new List<string> { "L", "Ha", "OIII" }));
            using var svc = new FilterWheelService(profileStore: store);
            svc.MirrorSlotLabels(new List<FilterSlotDto> {
                new(Position: 0, Name: "Lum", FocusOffset: 0),
                new(Position: 1, Name: "  ", FocusOffset: 0),
                new(Position: 2, Name: "OIII", FocusOffset: 0),
                new(Position: 3, Name: "", FocusOffset: 0),
            });
            Assert.That(store.GetFilterWheelLabels().Labels, Is.EqualTo(new List<string> { "Lum", "Ha", "OIII", "" }),
                "a slot the wheel leaves unnamed keeps the profile's label; one with no label stays blank");
        }

        [Test]
        public void SyncProfileFilters_removes_entries_beyond_the_device_slot_count() {
            var profile = new List<FilterInfo> {
                new FilterInfo("L", 0, 0),
                new FilterInfo("Stale slot 7", 0, 7),
            };
            FilterWheelService.SyncProfileFilters(profile, SampleSlots());

            Assert.That(profile, Has.Count.EqualTo(3));
            Assert.That(profile.ConvertAll(f => f.Name), Does.Not.Contain("Stale slot 7"));
        }

        /// <summary>#2450 — slots: L, R, (unnamed), R. The profile names the unnamed one Ha, and still has R in slot 0 from another wheel.</summary>
        [TestCase("R", (short)-1, (short)1)]
        [TestCase("R", (short)0, (short)1)]
        [TestCase("R", (short)3, (short)3)]
        [TestCase("L", (short)2, (short)0)]
        [TestCase("Ha", (short)-1, (short)2)]
        [TestCase("OIII", (short)1, (short)1)]
        [TestCase("", (short)3, (short)3)]
        [TestCase("OIII", (short)-1, null)]
        [TestCase("OIII", (short)4, null)]
        public void PositionOf_finds_a_filter_by_its_name_and_then_by_its_position(string name, short position, short? expected) {
            var slots = new List<FilterSlotDto> { new(0, "L", 0), new(1, "R", 0), new(2, "", 0), new(3, "R", 0) };
            var profile = new List<FilterInfo> { new("R", 0, 0), new("Ha", 0, 2), new("Old", 0, 9) };
            Assert.That(FilterWheelService.PositionOf(new FilterInfo(name, 0, position), FilterWheelService.NamesOf(slots, profile)), Is.EqualTo(expected));
        }

        [Test]
        public void ResolveFilter_prefers_the_profile_entry_over_the_device_slot() {
            var profileFilter = new FilterInfo("Lum (custom)", 5, 0);
            var resolved = FilterWheelService.ResolveFilter(
                new List<FilterInfo> { profileFilter }, SampleSlots(), position: 0);
            Assert.That(resolved, Is.SameAs(profileFilter));
        }

        [Test]
        public void ResolveFilter_falls_back_to_the_device_slot_then_null() {
            var fromSlot = FilterWheelService.ResolveFilter(null, SampleSlots(), position: 1);
            Assert.That(fromSlot, Is.Not.Null);
            Assert.That(fromSlot!.Name, Is.EqualTo("R"));
            Assert.That(fromSlot.Position, Is.EqualTo((short)1));

            Assert.That(FilterWheelService.ResolveFilter(null, SampleSlots(), position: 9), Is.Null);
            Assert.That(FilterWheelService.ResolveFilter(null, null, position: 0), Is.Null);
        }
    }
}
