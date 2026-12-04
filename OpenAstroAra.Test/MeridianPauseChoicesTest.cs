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
using OpenAstroAra.Server.Contracts;
using OpenAstroAra.Server.Endpoints;
using OpenAstroAra.Server.Services;
using System;
using System.IO;

namespace OpenAstroAra.Test {

    /// <summary>
    /// #1589 — "Stop before meridian" (<c>meridian_pause_min</c>) is one of 5, 10, 15, 20 or 30 minutes. A stored
    /// value off that list snaps up to the next choice on load; the safety PUT refuses anything off it.
    /// </summary>
    [TestFixture]
    public class MeridianPauseChoicesTest {

        private static SafetyPoliciesDto Safety(int pauseMin) =>
            ProfileSections.SafetyPolicies.Default! with { MeridianPauseMin = pauseMin };

        [TestCase(0, 5)]
        [TestCase(3, 5)]
        [TestCase(7, 10)]
        [TestCase(12, 15)]
        [TestCase(25, 30)]
        [TestCase(45, 30)]
        public void A_stored_pause_off_the_list_heals_up_to_the_next_choice(int stored, int healed) {
            Assert.That(ProfileSections.HealSafetyPolicies(Safety(stored)).MeridianPauseMin, Is.EqualTo(healed));
        }

        [TestCase(5)]
        [TestCase(10)]
        [TestCase(15)]
        [TestCase(20)]
        [TestCase(30)]
        public void A_stored_pause_on_the_list_is_left_alone(int stored) {
            Assert.That(ProfileSections.HealSafetyPolicies(Safety(stored)).MeridianPauseMin, Is.EqualTo(stored));
        }

        [TestCase(5)]
        [TestCase(10)]
        [TestCase(15)]
        [TestCase(20)]
        [TestCase(30)]
        public void The_safety_PUT_accepts_every_pause_choice(int pause) {
            Assert.That(ProfileEndpoints.MeridianPauseRangeError(Safety(pause)), Is.Null);
        }

        [TestCase(0)]
        [TestCase(4)]
        [TestCase(7)]
        [TestCase(31)]
        public void The_safety_PUT_refuses_a_pause_off_the_list(int pause) {
            Assert.That(ProfileEndpoints.MeridianPauseRangeError(Safety(pause)), Does.Contain("meridian_pause_min"));
        }

        [Test]
        [Category("IO")] // #1265 — a profile.json in a temp dir
        public void A_profile_file_holding_a_pause_of_0_loads_as_5_and_reaches_the_flip_settings() {
            var dir = Path.Combine(Path.GetTempPath(), "ara-meridian-pause-" + Path.GetRandomFileName());
            Directory.CreateDirectory(dir);
            try {
                // The functional update writes the value as given (no heal), as an older daemon did.
                new FileProfileStore(dir).UpdateSafetyPolicies(current => current with { MeridianPauseMin = 0 });

                var reopened = new FileProfileStore(dir);
                Assert.That(reopened.GetSafetyPolicies().MeridianPauseMin, Is.EqualTo(5), "the load heals 0 to the smallest choice");
                using var profiles = new StoreBackedProfileService(reopened);
                Assert.That(profiles.ActiveProfile.MeridianFlipSettings.PauseTimeBeforeMeridian, Is.EqualTo(5),
                    "the flip trigger reads the healed pause");
            } finally {
                try { Directory.Delete(dir, recursive: true); } catch (IOException) { }
                catch (UnauthorizedAccessException) { }
            }
        }
    }
}
