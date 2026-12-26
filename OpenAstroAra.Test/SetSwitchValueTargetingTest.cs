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
using Newtonsoft.Json;
using NUnit.Framework;
using OpenAstroAra.Sequencer.Connections;
using OpenAstroAra.Sequencer.SequenceItem.Switch;

namespace OpenAstroAra.Test {

    /// <summary>
    /// §10.6 Switch multi-instance PR3 — the <c>SetSwitchValue</c> instruction's device selector:
    /// the JSON contract (absent property → -1 primary, so every pre-PR3 / NINA-imported sequence
    /// keeps its behaviour), the clamp and Clone fidelity. Which port it then writes to is in
    /// <see cref="SetSwitchValueStepTest"/>.
    /// </summary>
    [TestFixture]
    public class SetSwitchValueTargetingTest {

        private static SetSwitchValue Step() => new(Mock.Of<ISwitchRole>());

        [Test]
        public void Defaults_to_the_primary_device_and_clamps_below_minus_one() {
            var item = Step();
            Assert.That(item.AlpacaDeviceNumber, Is.EqualTo(-1), "the pre-PR3-compatible default");
            item.AlpacaDeviceNumber = -7;
            Assert.That(item.AlpacaDeviceNumber, Is.EqualTo(-1), "below -1 normalizes to -1");
            item.AlpacaDeviceNumber = 3;
            Assert.That(item.AlpacaDeviceNumber, Is.EqualTo(3));
        }

        [Test]
        public void Clone_carries_the_device_selector() {
            var item = new SetSwitchValue(Mock.Of<ISwitchRole>()) {
                SwitchIndex = 2, Value = 55, AlpacaDeviceNumber = 4,
            };
            var clone = (SetSwitchValue)item.Clone();
            Assert.That(clone.AlpacaDeviceNumber, Is.EqualTo(4));
            Assert.That(clone.SwitchIndex, Is.EqualTo((short)2));
            Assert.That(clone.Value, Is.EqualTo(55));
        }

        [Test]
        public void Json_without_the_property_deserializes_to_primary() {
            // Every pre-PR3 ARA sequence and every NINA import carries no AlpacaDeviceNumber —
            // populating such JSON must leave the default -1 (the old single-target behaviour).
            var item = new SetSwitchValue(Mock.Of<ISwitchRole>()) { AlpacaDeviceNumber = 5 };
            JsonConvert.PopulateObject(/*lang=json*/ """{"SwitchIndex": 1, "Value": 42.0}""", item);
            Assert.That(item.AlpacaDeviceNumber, Is.EqualTo(5),
                "an absent property must not touch the value at all");

            var fresh = Step();
            JsonConvert.PopulateObject(/*lang=json*/ """{"SwitchIndex": 1, "Value": 42.0}""", fresh);
            Assert.That(fresh.AlpacaDeviceNumber, Is.EqualTo(-1));
        }

        [Test]
        public void Json_round_trips_the_device_selector() {
            var item = new SetSwitchValue(Mock.Of<ISwitchRole>()) {
                SwitchIndex = 1, Value = 42, AlpacaDeviceNumber = 2,
            };
            var json = JsonConvert.SerializeObject(item);
            Assert.That(json, Does.Contain("\"AlpacaDeviceNumber\":2"));

            var rehydrated = Step();
            JsonConvert.PopulateObject(json, rehydrated);
            Assert.That(rehydrated.AlpacaDeviceNumber, Is.EqualTo(2));
            Assert.That(rehydrated.SwitchIndex, Is.EqualTo((short)1));
            Assert.That(rehydrated.Value, Is.EqualTo(42));
        }
    }
}
