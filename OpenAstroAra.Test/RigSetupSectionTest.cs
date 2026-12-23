#region "copyright"

/*
    Copyright (c) 2026 Open Astro and the OpenAstro Ara contributors

    This file is part of OpenAstro Ara (forked from N.I.N.A.).

    This Source Code Form is subject to the terms of the Mozilla Public
    License, v. 2.0. If a copy of the MPL was not distributed with this
    file, You can obtain one at http://mozilla.org/MPL/2.0/.
*/

#endregion "copyright"

using Microsoft.AspNetCore.Http;
using Microsoft.AspNetCore.Http.HttpResults;
using NUnit.Framework;
using OpenAstroAra.Server;
using OpenAstroAra.Server.Contracts;
using OpenAstroAra.Server.Endpoints;
using OpenAstroAra.Server.Services;
using System.IO;
using System.Text.Json;
using System.Text.Json.Nodes;

namespace OpenAstroAra.Test {

    /// <summary>The profile's rig setup: the settle after a slew, the rotator limits and the AlpacaBridge address. All
    /// optional; not set is what the rig did before they existed.</summary>
    [TestFixture]
    [Category("IO")] // real disk
    public class RigSetupSectionTest {

        private string _dir = null!;

        [SetUp]
        public void SetUp() {
            _dir = Path.Combine(Path.GetTempPath(), "ara-rigsetup-" + Path.GetRandomFileName());
            Directory.CreateDirectory(_dir);
        }

        [TearDown]
        public void TearDown() => Directory.Delete(_dir, recursive: true);

        private static readonly RigSetupDto Full = new(12, -170.5, 170.5, "192.168.1.50:6800");

        [Test]
        public void A_profile_file_from_before_the_section_reads_as_nothing_set() {
            new FileProfileStore(_dir).PutRigSetup(Full);
            var path = Path.Combine(_dir, "profile.json");
            var file = JsonNode.Parse(File.ReadAllText(path))!.AsObject();
            Assert.That(file.Remove("rig_setup"), Is.True, "the section is in the file under this name");
            File.WriteAllText(path, file.ToJsonString());
            Assert.That(new FileProfileStore(_dir).GetRigSetup(), Is.EqualTo(new RigSetupDto()));
        }

        [Test]
        public void The_rig_setup_follows_the_profile_through_select_and_restart() {
            var store = new FileProfileStore(_dir);
            using var live = new StoreBackedProfileService(store);
            Assert.That(live.ActiveProfile.TelescopeSettings.SettleTime, Is.EqualTo(5), "Ara's own default");
            store.PutRigSetup(Full);
            var saved = ProfileStoreSnapshot.Capture(store);
            Assert.That(live.ActiveProfile.TelescopeSettings.SettleTime, Is.EqualTo(12));

            // A profile without the section is selected, then this one again.
            ProfileStoreSnapshot.Apply(store, saved with { RigSetup = null });
            Assert.That(store.GetRigSetup(), Is.EqualTo(new RigSetupDto()));
            Assert.That(live.ActiveProfile.TelescopeSettings.SettleTime, Is.EqualTo(5), "not the other profile's wait");
            ProfileStoreSnapshot.Apply(store, saved);
            Assert.That(live.ActiveProfile.TelescopeSettings.SettleTime, Is.EqualTo(12));
            Assert.That(new FileProfileStore(_dir).GetRigSetup(), Is.EqualTo(Full));
        }

        [Test]
        public void A_settle_of_zero_is_no_wait_and_not_the_default() {
            var store = new InMemoryProfileStore();
            using var live = new StoreBackedProfileService(store);
            store.PutRigSetup(new RigSetupDto(SlewSettleSeconds: 0));
            Assert.That(live.ActiveProfile.TelescopeSettings.SettleTime, Is.Zero);
        }

        [TestCase(-1, null, null, null)]
        [TestCase(121, null, null, null)]
        [TestCase(null, 10.0, null, null)]
        [TestCase(null, 0.0, 360.0, null)]
        [TestCase(null, null, null, "http://bridge:6800")]
        [TestCase(null, null, null, "bridge:99999")]
        public void A_value_the_rig_cannot_obey_is_refused_and_a_loaded_one_reads_as_not_set(int? settle, double? min, double? max, string? address) {
            var store = new InMemoryProfileStore();
            store.PutRigSetup(Full);
            var bad = new RigSetupDto(settle, min, max, address);

            var answer = ProfileEndpoints.PutRigSetup(bad, store);

            Assert.That((answer as IStatusCodeHttpResult)?.StatusCode, Is.EqualTo(400));
            Assert.That(store.GetRigSetup(), Is.EqualTo(Full));
            Assert.That(RigSetupValidator.Heal(bad), Is.EqualTo(new RigSetupDto()));
        }

        [Test]
        public void A_put_answers_what_was_stored_and_null_clears() {
            var store = new InMemoryProfileStore();
            var put = (Ok<RigSetupDto>)ProfileEndpoints.PutRigSetup(Full with { AlpacaBridgeAddress = "  bridge.local  " }, store);
            Assert.That(put.Value, Is.EqualTo(Full with { AlpacaBridgeAddress = "bridge.local" }));
            Assert.That(store.GetRigSetup(), Is.EqualTo(put.Value));
            ProfileEndpoints.PutRigSetup(new RigSetupDto(AlpacaBridgeAddress: "   "), store);
            Assert.That(store.GetRigSetup(), Is.EqualTo(new RigSetupDto()));
        }

        [Test]
        public void The_wire_names_every_field_also_when_nothing_is_set() {
            Assert.That(JsonSerializer.Serialize(new RigSetupDto(), AraJsonSerializerContext.Default.RigSetupDto), Is.EqualTo(
                "{\"slew_settle_seconds\":null,\"rotator_min_angle_deg\":null,\"rotator_max_angle_deg\":null,\"alpaca_bridge_address\":null}"));
        }
    }
}
