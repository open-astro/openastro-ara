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
using OpenAstroAra.Server.Contracts;
using OpenAstroAra.Server.Services;
using System;

namespace OpenAstroAra.Test {

    /// <summary>#1134 — a driver that works its pier side out from the hour angle says "east" when the target crosses
    /// the meridian, although the mount did not move.</summary>
    [TestFixture]
    public class PierSideWatchTest {

        private const string Mount = "mount-1";
        private const double Ra = 6.0;

        private static PierSide Read(PierSideWatch watch, string mount, PierSide reported, double ra, double hourAngle, bool slewing, double seconds = 0) =>
            watch.Observe(mount, reported, new PierSideSeen(mount, reported, reported, ra, hourAngle, 30, DateTimeOffset.UnixEpoch.AddSeconds(seconds)), slewing);

        private static PierSideWatch SeenWestBeforeTheMeridian() {
            var watch = new PierSideWatch();
            Assert.That(Read(watch, Mount, PierSide.pierWest, Ra, -0.1, slewing: false), Is.EqualTo(PierSide.pierWest));
            return watch;
        }

        [Test]
        public void A_side_that_turns_with_the_hour_angle_alone_is_not_a_flip() {
            var watch = SeenWestBeforeTheMeridian();
            Assert.That(Read(watch, Mount, PierSide.pierEast, Ra, 0.1, slewing: false), Is.EqualTo(PierSide.pierWest));
            Assert.That(Read(watch, Mount, PierSide.pierEast, Ra, 3.0, slewing: false), Is.EqualTo(PierSide.pierWest),
                "hours later, after a long pause with no read between");
        }

        [Test]
        public void A_mount_that_stands_still_across_the_meridian_wait_keeps_its_side() {
            var watch = SeenWestBeforeTheMeridian();
            // Tracking off: the hour angle stays and the right ascension runs on, for hours if need be.
            Assert.That(Read(watch, Mount, PierSide.pierEast, Ra + 0.5, -0.05, slewing: false), Is.EqualTo(PierSide.pierWest));
        }

        [TestCase(-5, Description = "the time sync set the computer's clock back")]
        [TestCase(2, Description = "the mount's site or clock is wrong: its driver is late with its east")]
        public void A_mount_that_is_watched_keeps_its_side(double seconds) {
            var watch = SeenWestBeforeTheMeridian();
            Read(watch, Mount, PierSide.pierWest, Ra, 0.5, slewing: false);
            Assert.That(Read(watch, Mount, PierSide.pierEast, Ra, 0.5, slewing: false, seconds), Is.EqualTo(PierSide.pierWest));
        }

        [Test]
        public void After_a_slew_the_drivers_word_counts_again() {
            var watch = SeenWestBeforeTheMeridian();
            Read(watch, Mount, PierSide.pierEast, Ra, 0.1, slewing: true);
            Assert.That(Read(watch, Mount, PierSide.pierEast, Ra, 0.1, slewing: false), Is.EqualTo(PierSide.pierEast));
        }

        [Test]
        public void After_a_go_to_that_ended_between_two_reads_the_drivers_word_counts_again() {
            var watch = SeenWestBeforeTheMeridian();
            watch.NoteMoved();
            Assert.That(Read(watch, Mount, PierSide.pierEast, Ra, 0.1, slewing: false), Is.EqualTo(PierSide.pierEast));
        }

        [Test]
        public void A_mount_that_was_moved_by_hand_is_not_held_to_its_old_side() {
            var watch = SeenWestBeforeTheMeridian();
            Assert.That(Read(watch, Mount, PierSide.pierEast, Ra - 2.0, 1.9, slewing: false), Is.EqualTo(PierSide.pierEast));
        }

        [Test]
        public void Another_mount_starts_with_its_own_word() {
            var watch = SeenWestBeforeTheMeridian();
            Assert.That(Read(watch, "mount-2", PierSide.pierEast, Ra, 0.1, slewing: false), Is.EqualTo(PierSide.pierEast));
        }

        [Test]
        public void A_mount_first_seen_past_the_meridian_keeps_its_own_word() {
            var watch = new PierSideWatch();
            Assert.That(Read(watch, Mount, PierSide.pierWest, Ra, 0.1, slewing: false), Is.EqualTo(PierSide.pierWest));
            Assert.That(Read(watch, Mount, PierSide.pierEast, Ra, 0.2, slewing: false), Is.EqualTo(PierSide.pierEast));
        }

        // #2356 — with no side to go by, only the time says that a mount crossed the meridian without its flip.
        [TestCase(PierSide.pierUnknown)]
        [TestCase(PierSide.pierEast)]
        [TestCase(PierSide.pierWest)]
        public void A_mount_that_only_followed_the_sky_since_before_the_meridian_is_known_until_it_moves(PierSide reported) {
            var watch = new PierSideWatch();
            Assert.That(watch.SideBeforeMeridian, Is.Null);
            Read(watch, Mount, reported, Ra, -0.1, slewing: false);
            Read(watch, Mount, PierSide.pierUnknown, Ra, 0.4, slewing: false);
            Assert.That(watch.SideBeforeMeridian, Is.EqualTo(reported));

            Read(watch, Mount, reported, Ra, 0.4, slewing: true);
            Read(watch, Mount, reported, Ra, 0.4, slewing: false);
            Assert.That(watch.SideBeforeMeridian, Is.Null, "a go-to past the meridian");
        }

        [Test]
        public void One_lost_read_before_the_meridian_does_not_hide_the_side() {
            var watch = new PierSideWatch();
            foreach (var side in new[] { PierSide.pierUnknown, PierSide.pierEast, PierSide.pierUnknown }) {
                Read(watch, Mount, side, Ra, -0.1, slewing: false);
            }
            Assert.That(watch.SideBeforeMeridian, Is.EqualTo(PierSide.pierEast));
        }

        [Test]
        public void A_mount_with_no_side_that_was_moved_by_hand_was_not_seen_there() {
            var watch = new PierSideWatch();
            Read(watch, Mount, PierSide.pierUnknown, Ra, -0.1, slewing: false);
            Read(watch, Mount, PierSide.pierUnknown, Ra - 2.0, 1.9, slewing: false);
            Assert.That(watch.SideBeforeMeridian, Is.Null);
        }

        // #2355 — what Ara saw past the meridian: whether anyone can say on which side the mount is.
        [TestCase("first seen past the meridian", ExpectedResult = true)]
        [TestCase("first seen before it", ExpectedResult = false)]
        [TestCase("a slew that a read saw", ExpectedResult = false)]
        [TestCase("a go-to between two reads", ExpectedResult = false)]
        [TestCase("moved between two reads in a row", ExpectedResult = false)]
        [TestCase("moved while nobody looked", ExpectedResult = true)]
        [TestCase("the next night", ExpectedResult = true)]
        [TestCase("another mount", ExpectedResult = true)]
        [TestCase("another mount after a slew", ExpectedResult = true)]
        [TestCase("flipped while nobody looked, by a driver that said west well past the meridian", ExpectedResult = false)]
        public bool The_side_is_in_doubt_when_Ara_did_not_see_how_the_mount_got_past_the_meridian(string what) {
            var watch = new PierSideWatch();
            var later = 5.0;
            var (mount, ra) = (Mount, Ra);
            if (what != "first seen past the meridian") {
                Read(watch, Mount, PierSide.pierWest, Ra, -0.1, slewing: false);
            }
            switch (what) {
                case "a slew that a read saw": Read(watch, Mount, PierSide.pierEast, Ra, 0.5, slewing: true); break;
                case "a go-to between two reads": watch.NoteMoved(); break;
                case "moved between two reads in a row": ra = Ra - 2; break;
                case "moved while nobody looked": (ra, later) = (Ra - 2, 600); break;
                case "the next night": later = 24 * 3600; break;
                case "another mount": mount = "mount-2"; break;
                case "another mount after a slew":
                    Read(watch, Mount, PierSide.pierEast, Ra, 0.5, slewing: true);
                    mount = "mount-2";
                    break;
                case "flipped while nobody looked, by a driver that said west well past the meridian":
                    Read(watch, Mount, PierSide.pierWest, Ra, 0.4, slewing: false, seconds: 1);
                    later = 600;
                    break;
            }
            Read(watch, mount, PierSide.pierEast, ra, 0.5, slewing: false, later);
            Read(watch, mount, PierSide.pierEast, ra, 0.5, slewing: false, later + 2);
            return watch.SideInDoubt;
        }

        [Test]
        public void An_unknown_side_is_never_made_up() {
            var watch = SeenWestBeforeTheMeridian();
            Assert.That(Read(watch, Mount, PierSide.pierUnknown, Ra, 0.1, slewing: false), Is.EqualTo(PierSide.pierUnknown));
        }
    }
}
