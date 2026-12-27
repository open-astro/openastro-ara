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
using OpenAstroAra.Server.Services;
using OpenAstroAra.Test.PolarAlign;
using System;
using PierSide = OpenAstroAra.Core.Enums.PierSide;

namespace OpenAstroAra.Test {

    /// <summary>The proof that a mount stands still on its way Home: only readings that follow the sky while the mount does
    /// not move, for long enough.</summary>
    [TestFixture]
    public class PolarAlignHomeWatchTest {

        private static readonly DateTimeOffset T0 = new(2026, 11, 24, 6, 0, 0, TimeSpan.Zero);

        /// <summary>A reading <paramref name="seconds"/> on, of a mount whose axes stand at these angles by then. A mount that
        /// does not track rises in right ascension with the sky.</summary>
        private static MountReading At(double seconds, double haDeg = 90.0, double decDeg = 60.0, bool? slewing = true, double readOfSeconds = 0.0, long session = 1) =>
            new((200.0 - haDeg + ((seconds - readOfSeconds) * GemGeometry.SiderealDegPerSecond)) / 15.0, decDeg, slewing, PierSide.pierEast, T0.AddSeconds(seconds), session);

        /// <summary>When the watch says that the mount stands still, reading every 1.5 s for two minutes; null when it never does.</summary>
        private static double? StallSeenAfter(Func<double, MountReading?> read) {
            var watch = new PolarAlignHomeWatch();
            for (var t = 1.5; t <= 120.0; t += 1.5) {
                if (watch.Stalled(read(t))) {
                    return t;
                }
            }
            return null;
        }

        [Test]
        public void A_mount_that_never_moves_is_told_within_fifteen_seconds_whatever_it_says_about_slewing([Values(true, false, null)] bool? slewing) =>
            Assert.That(StallSeenAfter(t => At(t, slewing: slewing)), Is.InRange(12.0, 15.0));

        [Test]
        public void A_mount_that_jams_on_the_way_is_told_from_where_it_jammed() =>
            Assert.That(StallSeenAfter(t => At(t, haDeg: 30.0 + (3.0 * Math.Min(t, 20.0)))), Is.InRange(32.0, 35.0));

        [Test]
        public void A_mount_that_moves_one_axis_only_slowly_or_not_is_never_told([Values(0.01, 0.1, 4.0)] double degPerSec, [Values] bool dec) =>
            Assert.That(StallSeenAfter(t => dec ? At(t, decDeg: -90.0 + (degPerSec * t)) : At(t, haDeg: degPerSec * t)), Is.Null);

        [Test]
        public void A_pause_between_the_two_parts_of_Find_Home_with_Slewing_false_is_not_a_stall() =>
            Assert.That(StallSeenAfter(t => {
                var moved = t < 20.0 ? t : t < 29.0 ? 20.0 : t - 9.0;
                return At(t, haDeg: moved, decDeg: 30.0 + (0.5 * moved), slewing: t is < 20.0 or > 29.0);
            }), Is.Null);

        [Test]
        public void Readings_that_repeat_themselves_or_are_missing_prove_nothing() {
            var first = At(0.0);
            Assert.That(StallSeenAfter(t => first with { ReadAtUtc = T0.AddSeconds(t) }), Is.Null, "a driver that answers the same for ever, or a mount that tracks");
            Assert.That(StallSeenAfter(_ => null), Is.Null, "no reading at all");
            Assert.That(StallSeenAfter(t => At(t, session: (long)(t / 6.0))), Is.Null, "a mount that keeps reconnecting");
        }

        [Test]
        public void A_driver_whose_cache_is_two_seconds_old_and_a_read_that_fails_do_not_hide_a_stall() =>
            Assert.That(StallSeenAfter(t => (int)(t / 1.5) % 4 == 0 ? null : At(t, readOfSeconds: (t * 0.7) % 2.0)), Is.InRange(12.0, 18.0));
    }
}
