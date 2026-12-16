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
using OpenAstroAra.Profile;
using OpenAstroAra.Profile.Interfaces;
using OpenAstroAra.Server;
using OpenAstroAra.Server.Contracts;
using OpenAstroAra.Server.Services;
using System.Text.Json;

namespace OpenAstroAra.Test {

    /// <summary>#1138 — ProfileStoreMapper.ApplyMeridian: the store's meridian policies mirrored onto the NINA-side profile for legacy readers.</summary>
    [TestFixture]
    public class StoreBackedProfileServiceMeridianTest {

        private static SafetyPoliciesDto Safety(string refocus) =>
            new(OnUnsafe: "pause_and_park", AutoResumeWhenSafe: true, ResumeDelayMin: 10,
                MeridianFlipAuto: true, MeridianPauseMin: 7, MeridianRecenter: false,
                MeridianRecalGuider: true, OnAltitudeLimit: "skip_target",
                ParkIfNoMoreTargets: true, OnGuiderLost: "pause_and_retry",
                GuiderRetryTimeoutSec: 60, SkipTargetIfRecoveryFails: true,
                MeridianRefocus: refocus);

        private static (IProfile Profile, Mock<IMeridianFlipSettings> Meridian) Profile() {
            var meridian = new Mock<IMeridianFlipSettings>();
            meridian.SetupAllProperties();
            var profile = new Mock<IProfile>();
            profile.SetupGet(p => p.MeridianFlipSettings).Returns(meridian.Object);
            return (profile.Object, meridian);
        }

        [TestCase(true)]
        [TestCase(false)]
        public void AutoFlip_mirrors_the_auto_flip_policy(bool auto) {
            var (profile, meridian) = Profile();
            ProfileStoreMapper.ApplyMeridian(Safety("never") with { MeridianFlipAuto = auto }, profile);
            Assert.That(meridian.Object.AutoFlip, Is.EqualTo(auto));
        }

        [TestCase("never", false)]
        [TestCase("if_temp_drifted", true)]
        [TestCase("always", true)]
        [TestCase("garbage", true)]
        public void AutoFocusAfterFlip_mirrors_the_refocus_policy(string refocus, bool expected) {
            var (profile, meridian) = Profile();
            ProfileStoreMapper.ApplyMeridian(Safety(refocus), profile);
            Assert.That(meridian.Object.AutoFocusAfterFlip, Is.EqualTo(expected));
            Assert.That(meridian.Object.PauseTimeBeforeMeridian, Is.EqualTo(7));
            Assert.That(meridian.Object.Recenter, Is.False);
        }

        // ─── #1589 — "Use telescope side of pier" (NINA's UseSideOfPier) ───

        /// <summary>A profile over NINA's real flip settings (side of pier on, as NINA ships it).</summary>
        private static (IProfile Profile, MeridianFlipSettings Meridian) RealProfile() {
            var meridian = new MeridianFlipSettings();
            var profile = new Mock<IProfile>();
            profile.SetupGet(p => p.MeridianFlipSettings).Returns(meridian);
            return (profile.Object, meridian);
        }

        [TestCase(true)]
        [TestCase(false)]
        public void UseSideOfPier_mirrors_the_side_of_pier_policy(bool use) {
            var (profile, meridian) = RealProfile();
            meridian.UseSideOfPier = !use; // start from the other value, so each way has to be written
            ProfileStoreMapper.ApplyMeridian(Safety("never") with { MeridianUseSideOfPier = use }, profile);
            Assert.That(meridian.UseSideOfPier, Is.EqualTo(use));
        }

        [Test]
        public void Side_of_pier_is_on_by_default_and_a_stored_row_without_the_key_reads_on() {
            Assert.That(Safety("never").MeridianUseSideOfPier, Is.True, "a record built without it");
            Assert.That(ProfileSections.SafetyPolicies.Default!.MeridianUseSideOfPier, Is.True, "a new profile");

            // A profile.json row, a PUT body or a share file from before the switch: the same JSON minus the key.
            var json = JsonSerializer.Serialize(Safety("never") with { MeridianUseSideOfPier = false }, AraJsonSerializerContext.Default.SafetyPoliciesDto);
            Assert.That(json, Does.Contain("\"meridian_use_side_of_pier\":false"), "the wire name, and off is written");
            var older = json.Replace(",\"meridian_use_side_of_pier\":false", string.Empty, System.StringComparison.Ordinal);
            Assert.That(older, Does.Not.Contain("side_of_pier"), "the key is gone from the older row");
            var read = JsonSerializer.Deserialize(older, AraJsonSerializerContext.Default.SafetyPoliciesDto)!;
            Assert.That(read.MeridianUseSideOfPier, Is.True, "missing means on");

            // And on is what reaches NINA's settings from that row.
            var (profile, meridian) = RealProfile();
            meridian.UseSideOfPier = false;
            ProfileStoreMapper.ApplyMeridian(read, profile);
            Assert.That(meridian.UseSideOfPier, Is.True);
        }

        [Test]
        public void A_saved_side_of_pier_switch_reaches_the_live_profile_and_reads_back_from_the_store() {
            var store = new InMemoryProfileStore();
            using var service = new StoreBackedProfileService(store);
            Assert.That(store.GetSafetyPolicies().MeridianUseSideOfPier, Is.True, "a fresh store has it on");
            Assert.That(service.ActiveProfile.MeridianFlipSettings.UseSideOfPier, Is.True);

            store.PutSafetyPolicies(store.GetSafetyPolicies() with { MeridianUseSideOfPier = false });
            Assert.That(store.GetSafetyPolicies().MeridianUseSideOfPier, Is.False, "the section keeps it");
            Assert.That(service.ActiveProfile.MeridianFlipSettings.UseSideOfPier, Is.False, "a save applies at once, no restart");

            store.PutSafetyPolicies(store.GetSafetyPolicies() with { MeridianUseSideOfPier = true });
            Assert.That(service.ActiveProfile.MeridianFlipSettings.UseSideOfPier, Is.True);
        }

        // #2044 Testing Decision 6 — Simple Mode's "At the meridian" lands as minutes after and a window end 5 min later,
        // beside the stop before the meridian, which is its own choice and never 0 (#1589); the real NINA settings take them.
        [TestCase(10, 0, 5)]
        [TestCase(5, 0, 5)]
        [TestCase(5, 5, 10)]
        public void Minutes_after_meridian_and_its_max_reach_the_flip_settings(int pause, int after, int max) {
            var settings = new OpenAstroAra.Profile.MeridianFlipSettings();
            var profile = new Mock<IProfile>();
            profile.SetupGet(p => p.MeridianFlipSettings).Returns(settings);
            ProfileStoreMapper.ApplyMeridian(Safety("never") with {
                MeridianPauseMin = pause, MinutesAfterMeridian = after, MaxMinutesAfterMeridian = max,
            }, profile.Object);
            Assert.That(settings.PauseTimeBeforeMeridian, Is.EqualTo(pause));
            Assert.That(settings.MinutesAfterMeridian, Is.EqualTo(after));
            Assert.That(settings.MaxMinutesAfterMeridian, Is.EqualTo(max));
        }
    }
}
