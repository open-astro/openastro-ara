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
using System;
using System.Collections.Generic;
using System.Globalization;
using System.Net.Http;
using System.Text.Json;
using System.Threading.Tasks;

namespace OpenAstroAra.Test {

    /// <summary>
    /// #1589 — the fake mount's own behaviour, read over plain Alpaca HTTP with no daemon code in
    /// between: the whole-flip tests (<see cref="MeridianFlipEndToEndTest"/>) are only as good as it.
    /// </summary>
    [TestFixture]
    [Category("IO")] // loopback HTTP: not part of the quick unit run
    [Category("bench")] // loopback-only, runs in the default job too
    public class FakeFlippingGemMountTest {

        private const double LongitudeDeg = -105.0;
        private const double DecDeg = 30.0;
        private static readonly DateTimeOffset Meridian = new(2026, 3, 20, 5, 0, 0, TimeSpan.Zero);
        private static readonly double TargetRaHours = SiteAstrometry.LocalSiderealTimeDeg(Meridian, LongitudeDeg) / 15.0;

        // One sidereal second of hour angle per 0.99727 s of clock: close enough to compare within a second.
        private static readonly TimeSpan Second = TimeSpan.FromSeconds(1);
        // Seven minutes of clock are a second more of hour angle.
        private static readonly TimeSpan TwoSeconds = TimeSpan.FromSeconds(2);

        private static readonly string[] TrackingOffThenOn = { "tracking=false", "tracking=true" };
        private static readonly string[] OnlyMoveAxis = { "moveaxis" };
        private static readonly string[] OnlyTrackingRate = { "trackingrate" };
        private static readonly int[] SiderealOnly = { 0 };
        private static readonly string[] PierSideWriteRefusedThenTaken = { "sideofpier=0 (refused)", "sideofpier=0" };
        private static readonly string[] RefusalsThenAGoTo = {
            "tracking=false", "goto (refused)", "park", "goto (refused)", "tracking=true (refused)", "unpark", "tracking=true", "goto",
        };

        private FakeNightClock _clock = null!;
        private HttpClient _http = null!;

        [SetUp]
        public void SetUp() {
            _http = new HttpClient();
        }

        [TearDown]
        public void TearDown() {
            _http.Dispose();
        }

        /// <summary>A mount tracking the target, with the night standing still at this time from the meridian.</summary>
        private FakeFlippingGemMount MountAt(FakeGemBehaviour behaviour, TimeSpan fromMeridian, TimeSpan? ownFlipLimit = null,
                bool? canSetPierSide = null, TimeSpan? pointingError = null) {
            _clock = new FakeNightClock(Meridian + fromMeridian);
            return new FakeFlippingGemMount(behaviour, () => _clock.Now, LongitudeDeg, TargetRaHours, DecDeg,
                ownFlipLimit: ownFlipLimit, canSetPierSide: canSetPierSide, pointingError: pointingError);
        }

        private async Task<JsonElement> GetAsync(FakeFlippingGemMount mount, string name) {
            var json = await _http.GetStringAsync(new Uri(mount.BaseUri, "api/v1/telescope/0/" + name));
            using var doc = JsonDocument.Parse(json);
            Assert.That(doc.RootElement.GetProperty("ErrorNumber").GetInt32(), Is.Zero, $"GET {name}: {json}");
            return doc.RootElement.GetProperty("Value").Clone();
        }

        /// <summary>The Alpaca error number the mount answered: 0 = taken.</summary>
        private async Task<int> PutAsync(FakeFlippingGemMount mount, string name, params (string Key, string Value)[] form) {
            var fields = new List<KeyValuePair<string, string>>();
            foreach (var (key, value) in form) {
                fields.Add(new(key, value));
            }
            fields.Add(new("ClientID", "1"));
            using var content = new FormUrlEncodedContent(fields);
            using var response = await _http.PutAsync(new Uri(mount.BaseUri, "api/v1/telescope/0/" + name), content);
            using var doc = JsonDocument.Parse(await response.Content.ReadAsStringAsync());
            return doc.RootElement.GetProperty("ErrorNumber").GetInt32();
        }

        private Task<int> GoToAsync(FakeFlippingGemMount mount, double raHours) => PutAsync(mount, "slewtocoordinatesasync",
            ("RightAscension", raHours.ToString("R", CultureInfo.InvariantCulture)),
            ("Declination", DecDeg.ToString("R", CultureInfo.InvariantCulture)));

        /// <summary>Reads Slewing until it answers false; returns how many reads answered true.</summary>
        private async Task<int> ReadSlewingUntilDoneAsync(FakeFlippingGemMount mount) {
            var slewing = 0;
            while ((await GetAsync(mount, "slewing")).GetBoolean()) {
                slewing++;
                Assert.That(slewing, Is.LessThan(50), "the slew never ended");
            }
            return slewing;
        }

        private async Task<PierSide> ReadSideAsync(FakeFlippingGemMount mount) =>
            (await GetAsync(mount, "sideofpier")).GetInt32() switch {
                0 => PierSide.pierEast,
                1 => PierSide.pierWest,
                _ => PierSide.pierUnknown,
            };

        [Test]
        public async Task FakeFlippingGemMount_reads_its_commands_from_the_PUT_body() {
            await using var mount = MountAt(FakeGemBehaviour.Physical, TimeSpan.FromMinutes(-10));

            Assert.That(await PutAsync(mount, "tracking", ("Tracking", "False")), Is.Zero);
            Assert.That((await GetAsync(mount, "tracking")).GetBoolean(), Is.False, "the next read follows the write");
            Assert.That(await PutAsync(mount, "tracking", ("Tracking", "True")), Is.Zero);
            Assert.That((await GetAsync(mount, "tracking")).GetBoolean(), Is.True);

            Assert.That(mount.Commands, Is.EqualTo(TrackingOffThenOn));
        }

        [Test]
        public async Task FakeFlippingGemMount_leaves_connect_time_housekeeping_out_of_its_commands() {
            await using var mount = MountAt(FakeGemBehaviour.Physical, TimeSpan.FromMinutes(-10));

            Assert.That(await PutAsync(mount, "connected", ("Connected", "True")), Is.Zero);
            Assert.That(await PutAsync(mount, "sitelatitude", ("SiteLatitude", "40")), Is.Zero);
            Assert.That(await PutAsync(mount, "moveaxis", ("Axis", "0"), ("Rate", "1")), Is.Zero);

            Assert.That(mount.Commands, Is.EqualTo(OnlyMoveAxis), "a motion command the fake does not model still shows");
        }

        [Test]
        public async Task FakeFlippingGemMount_slews_for_a_few_reads_then_is_on_the_target() {
            await using var mount = MountAt(FakeGemBehaviour.Physical, TimeSpan.FromMinutes(-30));
            var elsewhere = TargetRaHours + 1.0;

            Assert.That(await GoToAsync(mount, elsewhere), Is.Zero);
            Assert.That((await GetAsync(mount, "rightascension")).GetDouble(), Is.EqualTo(TargetRaHours).Within(1e-9),
                "the position holds while the mount slews");
            Assert.That(await ReadSlewingUntilDoneAsync(mount), Is.EqualTo(FakeFlippingGemMount.SlewReads));

            Assert.That((await GetAsync(mount, "rightascension")).GetDouble(), Is.EqualTo(elsewhere).Within(1e-9));
            Assert.That((await GetAsync(mount, "targetrightascension")).GetDouble(), Is.EqualTo(elsewhere).Within(1e-9));
            Assert.That(mount.GoTos, Has.Count.EqualTo(1));
            Assert.That(mount.GoTos[0].TargetPastMeridian, Is.EqualTo(TimeSpan.FromMinutes(-90)).Within(TimeSpan.FromSeconds(20)));
        }

        [Test]
        public async Task FakeFlippingGemMount_Physical_changes_side_only_on_a_goto_past_its_own_flip_limit() {
            // The mount's own limit is 2 minutes past the meridian.
            await using var mount = MountAt(FakeGemBehaviour.Physical, TimeSpan.FromMinutes(-5), ownFlipLimit: TimeSpan.FromMinutes(2));
            Assert.That(await ReadSideAsync(mount), Is.EqualTo(PierSide.pierWest));

            // Tracking through the meridian changes nothing by itself.
            _clock.Advance(TimeSpan.FromMinutes(6));
            Assert.That(await ReadSideAsync(mount), Is.EqualTo(PierSide.pierWest), "1 minute past, no GoTo");

            // A GoTo before the mount's own limit leaves it on its side.
            Assert.That(await GoToAsync(mount, TargetRaHours), Is.Zero);
            await ReadSlewingUntilDoneAsync(mount);
            Assert.That(await ReadSideAsync(mount), Is.EqualTo(PierSide.pierWest), "a GoTo 1 minute past is before the limit");

            // Past the limit a GoTo flips it.
            _clock.Advance(TimeSpan.FromMinutes(2));
            Assert.That(await ReadSideAsync(mount), Is.EqualTo(PierSide.pierWest), "3 minutes past, no GoTo yet");
            Assert.That(await GoToAsync(mount, TargetRaHours), Is.Zero);
            Assert.That(await ReadSideAsync(mount), Is.EqualTo(PierSide.pierWest), "the side changes when the slew ends");
            await ReadSlewingUntilDoneAsync(mount);
            Assert.That(await ReadSideAsync(mount), Is.EqualTo(PierSide.pierEast));

            Assert.That(mount.GoTos[1].SideBefore, Is.EqualTo(PierSide.pierWest));
            Assert.That(mount.GoTos[1].TargetPastMeridian, Is.EqualTo(TimeSpan.FromMinutes(3)).Within(Second));
        }

        [Test]
        public async Task FakeFlippingGemMount_Physical_takes_the_pier_side_write_only_where_a_goto_would_flip() {
            await using var mount = MountAt(FakeGemBehaviour.Physical, TimeSpan.FromMinutes(-5));

            Assert.That(await PutAsync(mount, "sideofpier", ("SideOfPier", "0")), Is.Not.Zero, "east of the meridian the east side is out of reach");
            Assert.That(await ReadSideAsync(mount), Is.EqualTo(PierSide.pierWest));

            _clock.Advance(TimeSpan.FromMinutes(6));
            Assert.That(await PutAsync(mount, "sideofpier", ("SideOfPier", "0")), Is.Zero);
            Assert.That(await ReadSlewingUntilDoneAsync(mount), Is.EqualTo(FakeFlippingGemMount.SlewReads), "the write starts a slew");
            Assert.That(await ReadSideAsync(mount), Is.EqualTo(PierSide.pierEast));

            Assert.That(mount.Commands, Is.EqualTo(PierSideWriteRefusedThenTaken));
            Assert.That(mount.GoTos, Is.Empty);
        }

        [Test]
        public async Task FakeFlippingGemMount_HourAngle_reports_the_side_from_the_hour_angle_at_every_read() {
            await using var mount = MountAt(FakeGemBehaviour.HourAngle, TimeSpan.FromSeconds(-2));
            Assert.That((await GetAsync(mount, "cansetpierside")).GetBoolean(), Is.False);
            Assert.That(await ReadSideAsync(mount), Is.EqualTo(PierSide.pierWest), "2 s before the meridian");

            _clock.Advance(TimeSpan.FromSeconds(4));

            Assert.That(await ReadSideAsync(mount), Is.EqualTo(PierSide.pierEast), "2 s past it, with no command at all");
            Assert.That(mount.Commands, Is.Empty);
        }

        [Test]
        public async Task FakeFlippingGemMount_HourAngle_keeps_a_mechanical_side_that_only_a_goto_past_its_own_limit_changes() {
            // The mount's own limit is 2 minutes past the meridian.
            await using var mount = MountAt(FakeGemBehaviour.HourAngle, TimeSpan.FromMinutes(-5), ownFlipLimit: TimeSpan.FromMinutes(2));
            Assert.That(mount.MechanicalSide, Is.EqualTo(PierSide.pierWest));

            // One minute past the meridian the mount says east; it has not moved.
            _clock.Advance(TimeSpan.FromMinutes(6));
            Assert.That(await ReadSideAsync(mount), Is.EqualTo(PierSide.pierEast));
            Assert.That(mount.MechanicalSide, Is.EqualTo(PierSide.pierWest), "the clock alone flips nothing");

            // A GoTo before the mount's own limit: still says east, still is west.
            Assert.That(await GoToAsync(mount, TargetRaHours), Is.Zero);
            await ReadSlewingUntilDoneAsync(mount);
            Assert.That(await ReadSideAsync(mount), Is.EqualTo(PierSide.pierEast));
            Assert.That(mount.MechanicalSide, Is.EqualTo(PierSide.pierWest), "a GoTo 1 minute past is before the limit");

            // Past the limit a GoTo really flips it.
            _clock.Advance(TimeSpan.FromMinutes(2));
            Assert.That(await GoToAsync(mount, TargetRaHours), Is.Zero);
            await ReadSlewingUntilDoneAsync(mount);
            Assert.That(mount.MechanicalSide, Is.EqualTo(PierSide.pierEast));
        }

        [Test]
        public async Task FakeFlippingGemMount_MisreportsSide_flips_and_keeps_answering_the_side_it_started_on() {
            await using var mount = MountAt(FakeGemBehaviour.MisreportsSide, TimeSpan.FromMinutes(7));

            Assert.That(await GoToAsync(mount, TargetRaHours), Is.Zero);
            await ReadSlewingUntilDoneAsync(mount);

            Assert.That(mount.MechanicalSide, Is.EqualTo(PierSide.pierEast), "the mount did flip");
            Assert.That(await ReadSideAsync(mount), Is.EqualTo(PierSide.pierWest), "and the driver still says west");
        }

        [Test]
        public async Task FakeFlippingGemMount_with_a_pointing_error_lands_that_far_east_of_its_goto_target() {
            await using var mount = MountAt(FakeGemBehaviour.Physical, TimeSpan.FromMinutes(-30), pointingError: TimeSpan.FromMinutes(2));

            Assert.That(await GoToAsync(mount, TargetRaHours + 1.0), Is.Zero);
            await ReadSlewingUntilDoneAsync(mount);

            var landed = (await GetAsync(mount, "rightascension")).GetDouble();
            Assert.That(TimeSpan.FromHours(landed - (TargetRaHours + 1.0)), Is.EqualTo(TimeSpan.FromMinutes(2)).Within(TimeSpan.FromMilliseconds(1)));
            Assert.That((await GetAsync(mount, "targetrightascension")).GetDouble(), Is.EqualTo(TargetRaHours + 1.0).Within(1e-9),
                "the target it was given is unchanged");
        }

        [Test]
        public async Task FakeFlippingGemMount_with_tracking_off_holds_its_hour_angle_and_drifts_in_right_ascension() {
            await using var mount = MountAt(FakeGemBehaviour.HourAngle, TimeSpan.FromSeconds(-30));
            await PutAsync(mount, "tracking", ("Tracking", "False"));

            _clock.Advance(TimeSpan.FromMinutes(10));

            Assert.That(mount.PastMeridian, Is.EqualTo(TimeSpan.FromSeconds(-30)).Within(Second), "a stopped mount keeps its hour angle");
            Assert.That(await ReadSideAsync(mount), Is.EqualTo(PierSide.pierWest), "so its side stays west while the target crosses");
            var drift = (await GetAsync(mount, "rightascension")).GetDouble() - TargetRaHours;
            Assert.That(TimeSpan.FromHours(drift), Is.EqualTo(TimeSpan.FromMinutes(10)).Within(TimeSpan.FromSeconds(3)), "the sky moved on");

            // Tracking again keeps the right ascension it drifted to; a GoTo back to the target lands past the meridian.
            await PutAsync(mount, "tracking", ("Tracking", "True"));
            Assert.That(await GoToAsync(mount, TargetRaHours), Is.Zero);
            await ReadSlewingUntilDoneAsync(mount);
            Assert.That(await ReadSideAsync(mount), Is.EqualTo(PierSide.pierEast));
            Assert.That(mount.PastMeridian, Is.EqualTo(TimeSpan.FromMinutes(9.5)).Within(TimeSpan.FromSeconds(3)));
        }

        [Test]
        public async Task FakeFlippingGemMount_NeverSwaps_goes_to_the_target_and_stays_on_its_side() {
            await using var mount = MountAt(FakeGemBehaviour.NeverSwaps, TimeSpan.FromMinutes(7));

            Assert.That(await GoToAsync(mount, TargetRaHours), Is.Zero);
            Assert.That(await ReadSlewingUntilDoneAsync(mount), Is.EqualTo(FakeFlippingGemMount.SlewReads));

            Assert.That(await ReadSideAsync(mount), Is.EqualTo(PierSide.pierWest));
            Assert.That(mount.MechanicalSide, Is.EqualTo(PierSide.pierWest), "it says west because it is west");
        }

        [Test]
        public async Task FakeFlippingGemMount_NeverArrives_slews_until_it_is_told_to_stop() {
            await using var mount = MountAt(FakeGemBehaviour.NeverArrives, TimeSpan.FromMinutes(7));

            Assert.That(await GoToAsync(mount, TargetRaHours + 1.0), Is.Zero);
            for (var i = 0; i < 20; i++) {
                Assert.That((await GetAsync(mount, "slewing")).GetBoolean(), Is.True);
            }
            Assert.That((await GetAsync(mount, "rightascension")).GetDouble(), Is.EqualTo(TargetRaHours).Within(1e-9), "it never moves");

            Assert.That(await PutAsync(mount, "abortslew"), Is.Zero);
            Assert.That((await GetAsync(mount, "slewing")).GetBoolean(), Is.False);
        }

        [Test]
        public async Task FakeFlippingGemMount_that_looks_for_home_slews_and_gives_no_position() {
            await using var mount = MountAt(FakeGemBehaviour.Physical, TimeSpan.FromMinutes(7));
            mount.SlewsLookForHome = true;
            Assert.That(await ReadSideAsync(mount), Is.EqualTo(PierSide.pierWest), "it looks only when it slews");

            Assert.That(await GoToAsync(mount, TargetRaHours), Is.Zero);
            for (var i = 0; i < 2 * FakeFlippingGemMount.SlewReads; i++) {
                Assert.That((await GetAsync(mount, "slewing")).GetBoolean(), Is.True);
            }
            foreach (var read in new[] { "rightascension", "declination", "sideofpier" }) {
                using var answer = JsonDocument.Parse(await _http.GetStringAsync(new Uri(mount.BaseUri, "api/v1/telescope/0/" + read)));
                Assert.That(answer.RootElement.GetProperty("ErrorNumber").GetInt32(), Is.Not.Zero, read);
            }

            mount.SlewsLookForHome = false;
            await ReadSlewingUntilDoneAsync(mount);
            Assert.That(await ReadSideAsync(mount), Is.EqualTo(PierSide.pierEast));
        }

        [Test]
        public async Task FakeFlippingGemMount_Unknown_answers_no_pier_side() {
            await using var mount = MountAt(FakeGemBehaviour.Unknown, TimeSpan.FromMinutes(7));

            Assert.That((await GetAsync(mount, "sideofpier")).GetInt32(), Is.EqualTo(-1));
            Assert.That(await GoToAsync(mount, TargetRaHours), Is.Zero);
            await ReadSlewingUntilDoneAsync(mount);
            Assert.That(mount.SideOfPier, Is.EqualTo(PierSide.pierUnknown));
            Assert.That(mount.MechanicalSide, Is.EqualTo(PierSide.pierEast), "it flipped all the same");
        }

        [Test]
        public async Task FakeFlippingGemMount_refuses_a_goto_while_parked_or_not_tracking() {
            await using var mount = MountAt(FakeGemBehaviour.Physical, TimeSpan.FromMinutes(7));

            await PutAsync(mount, "tracking", ("Tracking", "False"));
            Assert.That(await GoToAsync(mount, TargetRaHours), Is.Not.Zero, "ASCOM: no GoTo with tracking off");

            Assert.That(await PutAsync(mount, "park"), Is.Zero);
            Assert.That((await GetAsync(mount, "atpark")).GetBoolean(), Is.True);
            Assert.That(await GoToAsync(mount, TargetRaHours), Is.Not.Zero);
            Assert.That(await PutAsync(mount, "tracking", ("Tracking", "True")), Is.Not.Zero, "a parked mount does not track");

            Assert.That(await PutAsync(mount, "unpark"), Is.Zero);
            Assert.That(await PutAsync(mount, "tracking", ("Tracking", "True")), Is.Zero);
            Assert.That(await GoToAsync(mount, TargetRaHours), Is.Zero);

            Assert.That(mount.GoTos, Has.Count.EqualTo(1), "only the GoTo it took");
            Assert.That(mount.Commands, Is.EqualTo(RefusalsThenAGoTo));
        }

        [Test]
        public async Task FakeFlippingGemMount_that_starts_parked_stands_where_it_was_put_until_it_is_unparked_and_told_to_track() {
            _clock = new FakeNightClock(Meridian + TimeSpan.FromMinutes(7));
            await using var mount = new FakeFlippingGemMount(FakeGemBehaviour.Physical, () => _clock.Now, LongitudeDeg, TargetRaHours, DecDeg,
                starts: FakeGemStart.Parked);

            Assert.That((await GetAsync(mount, "atpark")).GetBoolean(), Is.True);
            Assert.That((await GetAsync(mount, "athome")).GetBoolean(), Is.False);
            Assert.That((await GetAsync(mount, "tracking")).GetBoolean(), Is.False);
            Assert.That(mount.PastMeridian, Is.EqualTo(TimeSpan.FromMinutes(7)).Within(TwoSeconds), "where it was put");

            // It stands still: ten minutes on it has the same hour angle, and its right ascension moved on.
            _clock.Advance(TimeSpan.FromMinutes(10));
            Assert.That(mount.PastMeridian, Is.EqualTo(TimeSpan.FromMinutes(7)).Within(TwoSeconds));
            Assert.That(await GoToAsync(mount, TargetRaHours), Is.Not.Zero, "a parked mount takes no GoTo");

            Assert.That(await PutAsync(mount, "unpark"), Is.Zero);
            Assert.That(await PutAsync(mount, "tracking", ("Tracking", "True")), Is.Zero);
            Assert.That((await GetAsync(mount, "atpark")).GetBoolean(), Is.False);
            _clock.Advance(TimeSpan.FromMinutes(1));
            Assert.That(mount.PastMeridian, Is.EqualTo(TimeSpan.FromMinutes(8)).Within(TwoSeconds), "it follows the sky from where it stood");
        }

        [Test]
        public async Task FakeFlippingGemMount_that_starts_at_home_reports_home_until_it_is_told_to_track() {
            _clock = new FakeNightClock(Meridian + TimeSpan.FromMinutes(7));
            await using var mount = new FakeFlippingGemMount(FakeGemBehaviour.Physical, () => _clock.Now, LongitudeDeg, TargetRaHours, DecDeg,
                starts: FakeGemStart.AtHome);

            Assert.That((await GetAsync(mount, "athome")).GetBoolean(), Is.True);
            Assert.That((await GetAsync(mount, "atpark")).GetBoolean(), Is.False);
            Assert.That((await GetAsync(mount, "tracking")).GetBoolean(), Is.False);
            Assert.That(mount.PastMeridian, Is.EqualTo(TimeSpan.FromMinutes(7)).Within(TwoSeconds), "where it was put");
            Assert.That(await GoToAsync(mount, TargetRaHours), Is.Not.Zero, "no GoTo with tracking off");
            Assert.That(await PutAsync(mount, "unpark"), Is.Zero);
            Assert.That(mount.AtHome, Is.True, "an unpark moves nothing");

            Assert.That(await PutAsync(mount, "tracking", ("Tracking", "True")), Is.Zero);
            Assert.That((await GetAsync(mount, "athome")).GetBoolean(), Is.False, "a mount that tracks is not at Home");
            Assert.That(mount.AtHome, Is.False);
            Assert.That(await GoToAsync(mount, TargetRaHours), Is.Zero);
        }

        [Test]
        public async Task FakeFlippingGemMount_lists_its_tracking_rates_only_when_built_to() {
            await using var plain = MountAt(FakeGemBehaviour.Physical, TimeSpan.FromMinutes(-30));
            Assert.That((await GetAsync(plain, "trackingrates")).ValueKind, Is.EqualTo(JsonValueKind.True), "like every capability it does not model");

            await using var lists = new FakeFlippingGemMount(FakeGemBehaviour.Physical, () => _clock.Now, LongitudeDeg, TargetRaHours, DecDeg,
                listsTrackingRates: true);
            var rates = await GetAsync(lists, "trackingrates");
            Assert.That(rates.ValueKind, Is.EqualTo(JsonValueKind.Array));
            Assert.That(rates.EnumerateArray().Select(rate => rate.GetInt32()), Is.EqualTo(SiderealOnly));
            Assert.That((await GetAsync(lists, "trackingrate")).GetInt32(), Is.Zero);
            Assert.That(await PutAsync(lists, "trackingrate", ("TrackingRate", "0")), Is.Zero);
            Assert.That(lists.Commands, Is.EqualTo(OnlyTrackingRate), "a rate write is on record by its Alpaca name");
        }

        [Test]
        public async Task FakeNightClock_stands_still_until_it_is_run() {
            var clock = new FakeNightClock(Meridian);
            await Task.Delay(30);
            Assert.That(clock.Now, Is.EqualTo(Meridian), "the night waits for the test");

            clock.Advance(TimeSpan.FromMinutes(3));
            Assert.That(clock.Now, Is.EqualTo(Meridian + TimeSpan.FromMinutes(3)));

            clock.Run();
            await Task.Delay(30);
            Assert.That(clock.Now, Is.GreaterThan(Meridian + TimeSpan.FromMinutes(3)), "from Run on it follows real time");
            Assert.That(clock.Now, Is.LessThan(Meridian + TimeSpan.FromMinutes(4)));
            Assert.That(() => clock.AdvanceTo(Meridian), Throws.TypeOf<ArgumentOutOfRangeException>());
        }

        [Test]
        public async Task FakeNightClock_stands_still_again_once_it_is_stopped() {
            var clock = new FakeNightClock(Meridian);
            clock.Run();
            await Task.Delay(30);

            clock.Stop();
            var stoppedAt = clock.Now;
            await Task.Delay(30);

            Assert.That(stoppedAt, Is.GreaterThan(Meridian), "it kept the time it ran");
            Assert.That(clock.Now, Is.EqualTo(stoppedAt), "and stands still from there");
            Assert.That(clock.Running, Is.False);
            clock.Advance(TimeSpan.FromMinutes(1));
            Assert.That(clock.Now, Is.EqualTo(stoppedAt + TimeSpan.FromMinutes(1)));
        }
    }
}
