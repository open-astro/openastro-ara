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
using OpenAstroAra.Core.Enums;
using OpenAstroAra.Server.Services;

namespace OpenAstroAra.Test {

    /// <summary>#1134 — a driver that works its pier side out from the hour angle says "east" when the target crosses
    /// the meridian, although the mount did not move.</summary>
    [TestFixture]
    public class PierSideWatchTest {

        private const string Mount = "mount-1";
        private const double Ra = 6.0;

        private static PierSideWatch SeenWestBeforeTheMeridian() {
            var watch = new PierSideWatch();
            Assert.That(watch.Observe(Mount, PierSide.pierWest, Ra, -0.1, slewing: false), Is.EqualTo(PierSide.pierWest));
            return watch;
        }

        [Test]
        public void A_side_that_turns_with_the_hour_angle_alone_is_not_a_flip() {
            var watch = SeenWestBeforeTheMeridian();
            Assert.That(watch.Observe(Mount, PierSide.pierEast, Ra, 0.1, slewing: false), Is.EqualTo(PierSide.pierWest));
            Assert.That(watch.Observe(Mount, PierSide.pierEast, Ra, 3.0, slewing: false), Is.EqualTo(PierSide.pierWest),
                "hours later, after a long pause with no read between");
        }

        [Test]
        public void A_mount_that_stands_still_across_the_meridian_wait_keeps_its_side() {
            var watch = SeenWestBeforeTheMeridian();
            // Tracking off: the hour angle stays and the right ascension runs on, for hours if need be.
            Assert.That(watch.Observe(Mount, PierSide.pierEast, Ra + 0.5, -0.05, slewing: false), Is.EqualTo(PierSide.pierWest));
        }

        [Test]
        public void After_a_slew_the_drivers_word_counts_again() {
            var watch = SeenWestBeforeTheMeridian();
            watch.Observe(Mount, PierSide.pierEast, Ra, 0.1, slewing: true);
            Assert.That(watch.Observe(Mount, PierSide.pierEast, Ra, 0.1, slewing: false), Is.EqualTo(PierSide.pierEast));
        }

        [Test]
        public void After_a_go_to_that_ended_between_two_reads_the_drivers_word_counts_again() {
            var watch = SeenWestBeforeTheMeridian();
            watch.NoteMoved();
            Assert.That(watch.Observe(Mount, PierSide.pierEast, Ra, 0.1, slewing: false), Is.EqualTo(PierSide.pierEast));
        }

        [Test]
        public void A_mount_that_was_moved_by_hand_is_not_held_to_its_old_side() {
            var watch = SeenWestBeforeTheMeridian();
            Assert.That(watch.Observe(Mount, PierSide.pierEast, Ra - 2.0, 1.9, slewing: false), Is.EqualTo(PierSide.pierEast));
        }

        [Test]
        public void Another_mount_starts_with_its_own_word() {
            var watch = SeenWestBeforeTheMeridian();
            Assert.That(watch.Observe("mount-2", PierSide.pierEast, Ra, 0.1, slewing: false), Is.EqualTo(PierSide.pierEast));
        }

        [Test]
        public void A_mount_first_seen_past_the_meridian_keeps_its_own_word() {
            var watch = new PierSideWatch();
            Assert.That(watch.Observe(Mount, PierSide.pierWest, Ra, 0.1, slewing: false), Is.EqualTo(PierSide.pierWest));
            Assert.That(watch.Observe(Mount, PierSide.pierEast, Ra, 0.2, slewing: false), Is.EqualTo(PierSide.pierEast));
        }

        [Test]
        public void An_unknown_side_is_never_made_up() {
            var watch = SeenWestBeforeTheMeridian();
            Assert.That(watch.Observe(Mount, PierSide.pierUnknown, Ra, 0.1, slewing: false), Is.EqualTo(PierSide.pierUnknown));
        }
    }
}
