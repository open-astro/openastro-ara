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
using OpenAstroAra.PlateSolving.Solvers;
using System;
using System.IO;

namespace OpenAstroAra.Test {

    /// <summary>
    /// #1121 — which ASTAP star databases sit in the <c>-d</c> directory, and which one the daemon
    /// names with <c>-D</c> when there is more than one (so ASTAP does not pick on its own).
    /// </summary>
    [TestFixture]
    [Category("IO")] // #1265 — real disk, loopback HTTP or a simulator: not part of the quick unit run
    public class AstapStarDatabaseTest {

        private static readonly string[] D80AndW08 = { "d80", "w08" };
        private static readonly string[] H18Only = { "h18" };

        private string dir = null!;

        [SetUp]
        public void SetUp() {
            dir = Path.Combine(Path.GetTempPath(), "ara-astap-db-" + Guid.NewGuid().ToString("N"));
            Directory.CreateDirectory(dir);
            AstapStarDatabase.InvalidateCache();
        }

        [TearDown]
        public void TearDown() => Directory.Delete(dir, recursive: true);

        private static string? Pick(double fovDeg, params string[] installed) => AstapStarDatabase.Select(installed, fovDeg);

        private void Touch(string name) => File.WriteAllBytes(Path.Combine(dir, name), new byte[] { 1 });

        [Test]
        public void Databases_are_read_from_the_file_name_prefixes() {
            Touch("d80_0101.1476");
            Touch("d80_0102.1476");
            Touch("W08_0101.001");
            Touch("README.txt");
            Touch("notes_0101.txt");

            Assert.That(AstapStarDatabase.Databases(dir), Is.EqualTo(D80AndW08));
            Assert.That(AstapStarDatabase.CountFiles(dir), Is.EqualTo(5));
        }

        // #1215 — an interrupted download that left one orphan tile next to a complete database
        // used to count as installed, and a narrow field then got "-D h18" and ASTAP exit 33.
        [Test]
        public void A_database_with_a_single_tile_is_partial_unless_it_is_a_single_file_layout() {
            Touch("d80_0101.1476");
            Touch("d80_0102.1476");
            Touch("h18_0101.1476"); // one tile of a many-tile database
            Touch("w08_0101.001");  // ASTAP's single-file layout

            Assert.That(AstapStarDatabase.Databases(dir), Is.EqualTo(D80AndW08), "h18 is not offered");
            Assert.That(AstapStarDatabase.PartialDatabases(dir), Is.EqualTo(H18Only));
            Assert.That(AstapStarDatabase.Select(AstapStarDatabase.Databases(dir), 0.1), Is.EqualTo("d80"),
                "a narrow field falls back to the complete database, never the orphan tile");
            Assert.That(AstapStarDatabase.CountFiles(dir), Is.EqualTo(4), "the file count still says what is on disk");
        }

        // #1215 — one scan per directory state: the cache is keyed on the directory's last-write
        // time, which every file add or remove bumps.
        [Test]
        public void The_scan_is_cached_until_the_directory_changes() {
            Touch("d80_0101.1476");
            Touch("d80_0102.1476");
            Directory.SetLastWriteTimeUtc(dir, DateTime.UtcNow.AddMinutes(-1)); // only the scan of a directory at rest is kept
            var first = AstapStarDatabase.Scan(dir);
            Assert.That(ReferenceEquals(AstapStarDatabase.Scan(dir), first), Is.True, "same directory state → the cached scan instance");

            // A new file bumps the directory's mtime; force it in case the filesystem's resolution is coarse.
            Touch("h18_0101.1476");
            Directory.SetLastWriteTimeUtc(dir, DateTime.UtcNow.AddSeconds(5));
            var second = AstapStarDatabase.Scan(dir);
            Assert.That(ReferenceEquals(second, first), Is.False, "a changed directory is re-scanned");
            Assert.That(second.Partial, Is.EqualTo(H18Only));
            Assert.That(second.FileCount, Is.EqualTo(3));
        }

        [Test]
        public void A_file_that_lands_in_the_same_clock_tick_as_a_scan_is_seen() {
            var tick = new DateTime(2026, 12, 25, 4, 0, 0, DateTimeKind.Utc);
            Directory.SetLastWriteTimeUtc(dir, tick);
            Assert.That(AstapStarDatabase.Scan(dir, tick.AddMilliseconds(1)).FileCount, Is.Zero);

            Touch("d80_0101.1476");
            Directory.SetLastWriteTimeUtc(dir, tick); // the file system's clock had not moved on yet

            Assert.That(AstapStarDatabase.Scan(dir, tick.AddMilliseconds(2)).FileCount, Is.EqualTo(1));
            Assert.That(AstapStarDatabase.Scan(dir, tick.AddMinutes(1)).FileCount, Is.EqualTo(1), "nor does the first scan come back later");
        }

        [Test]
        public void Missing_or_unset_directory_has_no_databases() {
            Assert.That(AstapStarDatabase.Databases("/nonexistent/ara-" + Guid.NewGuid().ToString("N")), Is.Empty);
            Assert.That(AstapStarDatabase.Databases(null), Is.Empty);
            Assert.That(AstapStarDatabase.CountFiles(null), Is.Zero);
        }

        [Test]
        public void Effective_location_needs_files() {
            Assert.That(AstapStarDatabase.EffectiveLocation(dir), Is.Null);
            Touch("d80_0101.1476");
            Assert.That(AstapStarDatabase.EffectiveLocation(" " + dir + " "), Is.EqualTo(dir));
            Assert.That(AstapStarDatabase.EffectiveLocation(""), Is.Null);
        }

        [Test]
        public void One_database_is_never_named() {
            Assert.That(Pick(2.0, "d80"), Is.Null);
            Assert.That(Pick(2.0), Is.Null);
        }

        [TestCase(2.0, "d80")]        // general band: D05/D20/D50 first, none installed here → D80
        [TestCase(0.25, "d80")]       // narrow band: D80 first
        [TestCase(6.0, "d80")]
        [TestCase(0.1, "d80")]        // below the floor the deepest still goes first (H18 is obsolete upstream)
        [TestCase(15.0, "g05")]       // #1136 — above 6°: G05, as ASTAP itself auto-selects
        [TestCase(30.0, "w08")]       // above 20°: the shallowest database
        [TestCase(45.0, "w08")]
        [TestCase(double.NaN, "d80")] // unknown field: the general-purpose pick
        [TestCase(0.0, "d80")]
        public void Field_of_view_picks_among_several(double fovDeg, string expected) {
            Assert.That(Pick(fovDeg, "w08", "h18", "d80", "g05"), Is.EqualTo(expected));
        }

        [Test]
        public void Each_band_falls_back_down_its_own_order() {
            Assert.That(Pick(2.0, "d20", "d50"), Is.EqualTo("d20"), "general band: the smallest that covers it");
            Assert.That(Pick(0.7, "d20", "d50"), Is.EqualTo("d50"), "sub-degree band: D50 first");
            Assert.That(Pick(3.0, "d05", "d80"), Is.EqualTo("d05"));
            Assert.That(Pick(2.0, "w08", "g05"), Is.EqualTo("g05"));
            Assert.That(Pick(45.0, "w08", "d05"), Is.EqualTo("w08"));
            Assert.That(Pick(45.0, "d05", "d80"), Is.EqualTo("d05"));
            Assert.That(Pick(0.1, "d50", "d80"), Is.EqualTo("d80"));
        }

        [TestCase(45.0, "w08", "all-sky")]
        [TestCase(15.0, "g05", "wide")]
        [TestCase(6.0, "d05", "general")]
        [TestCase(3.6, "d05", "general")]   // RedCat 51 + APS-C
        [TestCase(1.0, "d05", "general")]
        [TestCase(0.7, "d50", "sub-degree")]
        [TestCase(0.3, "d80", "narrow")]
        [TestCase(0.15, "d80", "narrow")]
        [TestCase(0.05, null, "too narrow")] // C14 + ASI120MM
        [TestCase(0.0, null, "unknown")]
        [TestCase(double.NaN, null, "unknown")]
        public void The_ladder_picks_the_smallest_database_that_covers_the_field(double fovDeg, string? expected, string band) {
            Assert.That(AstapStarDatabase.RecommendedFor(fovDeg), Is.EqualTo(expected));
            Assert.That(AstapStarDatabase.BandFor(fovDeg), Is.EqualTo(band));
        }

        [Test]
        public void Unknown_abbreviations_rank_after_known_ones_alphabetically() {
            Assert.That(Pick(2.0, "z99", "w08"), Is.EqualTo("w08"));
            Assert.That(Pick(2.0, "z99", "x12"), Is.EqualTo("x12"));
        }
    }
}
