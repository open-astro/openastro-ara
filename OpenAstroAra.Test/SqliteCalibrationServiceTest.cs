#region "copyright"

/*
    Copyright (c) 2026 Open Astro and the OpenAstro Ara contributors

    This file is part of OpenAstro Ara (forked from N.I.N.A.).

    This Source Code Form is subject to the terms of the Mozilla Public
    License, v. 2.0. If a copy of the MPL was not distributed with this
    file, You can obtain one at http://mozilla.org/MPL/2.0/.
*/

#endregion "copyright"

using Microsoft.Data.Sqlite;
using NUnit.Framework;
using OpenAstroAra.Core.Enums;
using OpenAstroAra.Equipment.Interfaces;
using OpenAstroAra.Sequencer.Conditions;
using OpenAstroAra.Sequencer.Container;
using OpenAstroAra.Sequencer.SequenceItem;
using OpenAstroAra.Sequencer.SequenceItem.Camera;
using OpenAstroAra.Sequencer.SequenceItem.FilterWheel;
using OpenAstroAra.Sequencer.SequenceItem.FlatDevice;
using OpenAstroAra.Sequencer.SequenceItem.Focuser;
using OpenAstroAra.Sequencer.SequenceItem.Imaging;
using OpenAstroAra.Sequencer.SequenceItem.Rotator;
using OpenAstroAra.Sequencer.SequenceItem.Telescope;
using OpenAstroAra.Sequencer.SequenceItem.Utility;
using OpenAstroAra.Sequencer.Serialization;
using OpenAstroAra.Sequencer.Utility;
using OpenAstroAra.Server.Contracts;
using OpenAstroAra.Server.Services;
using System;
using System.Collections.Generic;
using System.Globalization;
using System.IO;
using System.Linq;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Test {

    /// <summary>
    /// §39 — <see cref="SqliteCalibrationService"/> over a real temp SQLite catalog. Verifies session derivation
    /// from LIGHT frames, the per-filter summary, the flats-by-filter / darks-by-(exposure,gain) matching rules,
    /// and the generated matching-flats plan.
    /// </summary>
    [TestFixture]
    [Category("IO")] // #1265 — real disk, loopback HTTP or a simulator: not part of the quick unit run
    public class SqliteCalibrationServiceTest {

        private string _dir = string.Empty;
        private SqliteAraDatabase _db = null!;
        private SqliteCalibrationService _svc = null!;
        private static readonly Guid Session = Guid.Parse("33333333-3333-3333-3333-333333333331");

        [SetUp]
        public async Task SetUp() {
            _dir = Path.Combine(Path.GetTempPath(), $"oara-cal-{Guid.NewGuid():N}");
            Directory.CreateDirectory(_dir);
            _db = new SqliteAraDatabase(_dir, logger: null);
            await _db.InitializeAsync(CancellationToken.None);
            _svc = new SqliteCalibrationService(_db);
            await InsertSessionAsync(Session);
        }

        [TearDown]
        public void TearDown() {
            // SqliteAraDatabase isn't IDisposable (each OpenConnection() returns a fresh caller-owned
            // connection), but Microsoft.Data.Sqlite pools the underlying file handle — release it so the temp
            // dir actually deletes on Windows rather than silently hitting the swallowed IOException.
            SqliteConnection.ClearAllPools();
            try { Directory.Delete(_dir, recursive: true); } catch (IOException) { } catch (UnauthorizedAccessException) { }
        }

        [Test]
        public async Task Session_is_derived_from_light_frames_with_a_per_filter_summary() {
            await InsertFrameAsync(Session, "light", "Ha", 300, 100, "M42");
            await InsertFrameAsync(Session, "light", "Ha", 300, 100, "M42");
            await InsertFrameAsync(Session, "light", "OIII", 600, 100, "M42");

            var dto = await _svc.GetSessionAsync(Session, CancellationToken.None);

            Assert.That(dto, Is.Not.Null);
            Assert.That(dto!.LightFrameCount, Is.EqualTo(3));
            Assert.That(dto.TargetName, Is.EqualTo("M42"));
            Assert.That(dto.FiltersUsed.Count, Is.EqualTo(2));
            var ha = dto.FiltersUsed.Single(f => f.FilterName == "Ha");
            Assert.That(ha.LightFrameCount, Is.EqualTo(2));
            Assert.That(ha.MeanExposureSeconds, Is.EqualTo(300));
            var oiii = dto.FiltersUsed.Single(f => f.FilterName == "OIII");
            Assert.That(oiii.LightFrameCount, Is.EqualTo(1));
        }

        [Test]
        public async Task A_session_is_marked_manual_capture_only_when_every_light_is_a_manual_capture() {
            var run = Guid.Parse("33333333-3333-3333-3333-333333333342");
            var mixed = Guid.Parse("33333333-3333-3333-3333-333333333343");
            await InsertSessionAsync(run);
            await InsertSessionAsync(mixed);
            await InsertFrameAsync(Session, "light", "L", 5, 100, CameraService.ManualCaptureTarget);
            await InsertFrameAsync(Session, "light", "L", 5, 100, CameraService.ManualCaptureTarget);
            await InsertFrameAsync(run, "light", "Ha", 300, 100, "M42");
            await InsertFrameAsync(mixed, "light", "L", 5, 100, CameraService.ManualCaptureTarget);
            await InsertFrameAsync(mixed, "light", "Ha", 300, 100, "M42");

            var listed = (await _svc.ListSessionsAsync(10, null, CancellationToken.None)).Items.ToDictionary(s => s.Id, s => s.ManualCapture);
            Assert.That(listed[Session], Is.True, "only manual-capture lights");
            Assert.That(listed[run], Is.False, "a run session");
            Assert.That(listed[mixed], Is.False, "mixed");
            Assert.That((await _svc.GetSessionAsync(Session, CancellationToken.None))!.ManualCapture, Is.True);
            Assert.That((await _svc.GetSessionAsync(mixed, CancellationToken.None))!.ManualCapture, Is.False);
        }

        [Test]
        public async Task ListSessions_paginates_over_the_cursor() {
            var s2 = Guid.Parse("33333333-3333-3333-3333-333333333332");
            var s3 = Guid.Parse("33333333-3333-3333-3333-333333333333");
            await InsertSessionAsync(s2);
            await InsertSessionAsync(s3);
            await InsertFrameAsync(Session, "light", "Ha", 300, 100, "M42");
            await InsertFrameAsync(s2, "light", "Ha", 300, 100, "M81");
            await InsertFrameAsync(s3, "light", "Ha", 300, 100, "M101");

            var page1 = await _svc.ListSessionsAsync(2, null, CancellationToken.None);
            Assert.That(page1.Items.Count, Is.EqualTo(2));
            Assert.That(page1.HasMore, Is.True);
            Assert.That(page1.NextCursor, Is.Not.Null);

            var page2 = await _svc.ListSessionsAsync(2, page1.NextCursor, CancellationToken.None);
            Assert.That(page2.Items.Count, Is.EqualTo(1));
            Assert.That(page2.HasMore, Is.False);

            // The two pages together cover all three sessions with no overlap.
            var ids = page1.Items.Concat(page2.Items).Select(s => s.Id).ToHashSet();
            Assert.That(ids, Is.EquivalentTo(new[] { Session, s2, s3 }));
        }

        [Test]
        public async Task ListSessions_keyset_cursor_is_stable_when_a_newer_session_lands_mid_pagination() {
            // The pre-keyset integer-OFFSET cursor shifted the window when a new session arrived between
            // pages (duplicating the page boundary). The keyset cursor anchors on the last row's
            // (started, session_id), so a newer arrival can't disturb page 2.
            var s2 = Guid.Parse("44444444-4444-4444-4444-444444444442");
            var s3 = Guid.Parse("44444444-4444-4444-4444-444444444443");
            await InsertSessionAsync(s2);
            await InsertSessionAsync(s3);
            var t0 = new DateTimeOffset(2026, 7, 10, 1, 0, 0, TimeSpan.Zero);
            await InsertFrameAsync(Session, "light", "Ha", 300, 100, "M42", capturedUtc: t0);
            await InsertFrameAsync(s2, "light", "Ha", 300, 100, "M81", capturedUtc: t0.AddHours(1));
            await InsertFrameAsync(s3, "light", "Ha", 300, 100, "M101", capturedUtc: t0.AddHours(2));

            var page1 = await _svc.ListSessionsAsync(2, null, CancellationToken.None);
            Assert.That(page1.Items.Select(i => i.Id), Is.EqualTo(new[] { s3, s2 }), "newest first");

            // A brand-new session lands AFTER page 1 was served.
            var s4 = Guid.Parse("44444444-4444-4444-4444-444444444444");
            await InsertSessionAsync(s4);
            await InsertFrameAsync(s4, "light", "Ha", 300, 100, "NGC7000", capturedUtc: t0.AddHours(3));

            var page2 = await _svc.ListSessionsAsync(2, page1.NextCursor, CancellationToken.None);
            Assert.That(page2.Items.Select(i => i.Id), Is.EqualTo(new[] { Session }),
                "page 2 continues from the anchor — no duplicate of page 1, no skip, no bleed-in of the newcomer");
            Assert.That(page2.HasMore, Is.False);
        }

        [Test]
        public async Task ListSessions_does_not_duplicate_or_skip_sessions_with_identical_start_times() {
            // Equal MIN(captured_utc) across sessions — the session_id tiebreaker must keep the page
            // boundary deterministic (the pre-keyset ORDER BY had no tiebreaker at all).
            var t = new DateTimeOffset(2026, 7, 10, 2, 0, 0, TimeSpan.Zero);
            var ids = new List<Guid> { Session };
            for (var i = 2; i <= 5; i++) {
                var sid = Guid.Parse($"55555555-5555-5555-5555-55555555555{i}");
                ids.Add(sid);
                await InsertSessionAsync(sid);
            }
            foreach (var sid in ids) {
                await InsertFrameAsync(sid, "light", "Ha", 300, 100, "M42", capturedUtc: t);
            }

            var seen = new List<Guid>();
            string? cursor = null;
            do {
                var page = await _svc.ListSessionsAsync(2, cursor, CancellationToken.None);
                seen.AddRange(page.Items.Select(i => i.Id));
                cursor = page.NextCursor;
            } while (cursor is not null);

            Assert.That(seen, Is.Unique, "no session appears on two pages despite the timestamp tie");
            Assert.That(seen, Is.EquivalentTo(ids), "every session appears exactly once");
        }

        [Test]
        public async Task ListSessions_still_accepts_a_legacy_integer_cursor() {
            // A client mid-pagination across the keyset upgrade still holds an integer cursor from the old
            // response shape — it must keep paging (via the legacy OFFSET path), not 500 or restart.
            var s2 = Guid.Parse("66666666-6666-6666-6666-666666666662");
            await InsertSessionAsync(s2);
            var t0 = new DateTimeOffset(2026, 7, 10, 3, 0, 0, TimeSpan.Zero);
            await InsertFrameAsync(Session, "light", "Ha", 300, 100, "M42", capturedUtc: t0);
            await InsertFrameAsync(s2, "light", "Ha", 300, 100, "M81", capturedUtc: t0.AddHours(1));

            var legacy = await _svc.ListSessionsAsync(1, "1", CancellationToken.None);
            Assert.That(legacy.Items.Select(i => i.Id), Is.EqualTo(new[] { Session }),
                "offset 1 skips the newest session, exactly the old semantics");
            // And the NEW cursor it hands out is keyset-format, migrating the client forward.
            var page1 = await _svc.ListSessionsAsync(1, null, CancellationToken.None);
            Assert.That(page1.NextCursor, Does.StartWith("k2:"));
        }

        [Test]
        public async Task ListSessions_attributes_fields_per_session_across_a_batched_page() {
            // #825 r1 — the batched page assembly is new SQL, so pin the FIELD attribution with two
            // sessions of deliberately different shape on ONE page: coverage, filters, target, and
            // profile id must each land on their own session, never leak from a page neighbor.
            var covered = Guid.Parse("77777777-7777-7777-7777-777777777771");
            var uncovered = Guid.Parse("77777777-7777-7777-7777-777777777772");
            await InsertSessionAsync(covered, profileId: "profile-covered");
            await InsertSessionAsync(uncovered); // NULL profile id
            var t0 = new DateTimeOffset(2026, 7, 10, 4, 0, 0, TimeSpan.Zero);
            // 'covered': two Ha lights at 300s/g100 with a matching flat + dark in the shared library.
            await InsertFrameAsync(covered, "light", "Ha", 300, 100, "M42", capturedUtc: t0);
            await InsertFrameAsync(covered, "light", "Ha", 300, 100, "M42", capturedUtc: t0.AddMinutes(5));
            await InsertFrameAsync(covered, "flat", "Ha", 1, 100, "FLAT", capturedUtc: t0.AddMinutes(6));
            await InsertFrameAsync(covered, "dark", null, 300, 100, "DARK", capturedUtc: t0.AddMinutes(7));
            // 'uncovered': one OIII light at 600s/g200 — no OIII flat, no 600s/g200 dark anywhere.
            await InsertFrameAsync(uncovered, "light", "OIII", 600, 200, "M101", capturedUtc: t0.AddHours(1));

            var page = await _svc.ListSessionsAsync(10, null, CancellationToken.None);
            // The fixture's SetUp session has no lights, so exactly these two are listed, newest first.
            Assert.That(page.Items.Select(i => i.Id), Is.EqualTo(new[] { uncovered, covered }));

            var u = page.Items[0];
            Assert.That(u.TargetName, Is.EqualTo("M101"));
            Assert.That(u.LightFrameCount, Is.EqualTo(1));
            Assert.That(u.FiltersUsed.Single().FilterName, Is.EqualTo("OIII"));
            Assert.That(u.FiltersUsed.Single().MeanExposureSeconds, Is.EqualTo(600));
            Assert.That(u.MatchingFlatsAvailable, Is.False, "the neighbor's Ha flat must not cover an OIII light");
            Assert.That(u.MatchingDarksAvailable, Is.False, "the neighbor's 300s/g100 dark must not cover a 600s/g200 light");
            Assert.That(u.ProfileId, Is.Null);

            var c = page.Items[1];
            Assert.That(c.TargetName, Is.EqualTo("M42"));
            Assert.That(c.LightFrameCount, Is.EqualTo(2));
            Assert.That(c.FiltersUsed.Single().FilterName, Is.EqualTo("Ha"));
            Assert.That(c.FiltersUsed.Single().LightFrameCount, Is.EqualTo(2));
            Assert.That(c.MatchingFlatsAvailable, Is.True);
            Assert.That(c.MatchingDarksAvailable, Is.True);
            Assert.That(c.ProfileId, Is.EqualTo("profile-covered"));

            // The batched page must agree field-for-field with the singular GetSessionAsync path.
            var single = await _svc.GetSessionAsync(uncovered, CancellationToken.None);
            Assert.That(single, Is.EqualTo(u) | Is.EqualTo(u with { FiltersUsed = single!.FiltersUsed }),
                "batched and singular assembly agree (FiltersUsed compared by content above)");
        }

        [Test]
        public async Task GenerateMatchingFlats_leaves_the_target_automatic_unless_overridden() {
            await InsertFrameAsync(Session, "light", "Ha", 300, 100, "M42");
            var plan = await _svc.GenerateMatchingFlatsAsync(
                Session, new MatchingFlatsRequestDto(null, null, GenerateOnly: true), idempotencyKey: null, CancellationToken.None);
            Assert.That(plan.Steps.Single().TargetAdu, Is.Null, "panel flats aim at a share of the camera's range at run time");
            var overridden = await _svc.GenerateMatchingFlatsAsync(
                Session, new MatchingFlatsRequestDto(null, 21000, GenerateOnly: true), idempotencyKey: null, CancellationToken.None);
            Assert.That(overridden.Steps.Single().TargetAdu, Is.EqualTo(21000));
        }

        [Test]
        public async Task Flat_training_round_trips_and_a_new_solution_replaces_the_old() {
            var store = new FlatTrainingStore(_db);
            Assert.That(await store.GetAsync("Ha", 100, 50, 1, CancellationToken.None), Is.Null);

            await store.PutAsync("Ha", 100, 50, 1, new FlatTraining(4.2, 180, 32500, 32767.5), CancellationToken.None);
            await store.PutAsync("Ha", 100, 50, 1, new FlatTraining(3.9, 190, 32800, 32767.5), CancellationToken.None);
            await store.PutAsync("", 100, 50, 1, new FlatTraining(1.5, null, 32000, 32767.5), CancellationToken.None);

            Assert.That(await store.GetAsync("Ha", 100, 50, 1, CancellationToken.None), Is.EqualTo(new FlatTraining(3.9, 190, 32800, 32767.5)));
            Assert.That(await store.GetAsync("", 100, 50, 1, CancellationToken.None), Is.EqualTo(new FlatTraining(1.5, null, 32000, 32767.5)),
                "no wheel and no dimmable panel still remember the exposure");
            Assert.That(await store.GetAsync("Ha", 200, 50, 1, CancellationToken.None), Is.Null, "another gain is another solution");
        }

        // Flats belong to the optical train, not the night: reused while the filter and the camera's
        // rotator angle are unchanged, retaken when the camera turned.
        [Test]
        public async Task Flats_cover_a_filter_only_at_the_lights_rotator_angle() {
            await InsertSessionAsync(FlatsSession);
            await InsertFrameAsync(Session, "light", "Ha", 300, 100, "M42", rotatorDeg: 120);
            await InsertFrameAsync(Session, "light", "OIII", 300, 100, "M42", rotatorDeg: 120);
            var earlier = DateTimeOffset.UtcNow.AddDays(-3);
            await InsertFrameAsync(FlatsSession, "flat", "Ha", 1, 100, "Flats", rotatorDeg: 120.3, capturedUtc: earlier);
            await InsertFrameAsync(FlatsSession, "flat", "OIII", 1, 100, "Flats", rotatorDeg: 34.8);

            var session = await _svc.GetSessionAsync(Session, CancellationToken.None);
            var ha = session!.FiltersUsed.Single(f => f.FilterName == "Ha");
            var oiii = session.FiltersUsed.Single(f => f.FilterName == "OIII");
            Assert.That(ha.MatchingFlatFrames, Is.EqualTo(1), "a flat from another night at the same angle still counts");
            Assert.That(ha.MatchingFlatsNewestUtc, Is.EqualTo(earlier).Within(TimeSpan.FromSeconds(1)));
            Assert.That(ha.FlatsNote, Is.Null);
            Assert.That(oiii.MatchingFlatFrames, Is.Zero, "the camera was turned since those flats");
            Assert.That(oiii.FlatsNote, Does.Contain("34.8°").And.Contain("120°"));
            Assert.That(session.MatchingFlatsAvailable, Is.False);

            var page = await _svc.ListSessionsAsync(10, null, CancellationToken.None);
            Assert.That(page.Items.Single().FiltersUsed, Is.EqualTo(session.FiltersUsed), "list and single agree");
        }

        [Test]
        public async Task Lights_from_before_angles_were_recorded_take_flats_shot_since_with_a_note() {
            await InsertSessionAsync(FlatsSession);
            // The 2026-10-16 North America nights: lights with no rotator angle, flats taken later at 34.8°.
            await InsertFrameAsync(Session, "light", "Ha", 60, 100, "NA");
            await InsertFrameAsync(FlatsSession, "flat", "Ha", 1, 100, "Flats", rotatorDeg: 34.8);

            var ha = (await _svc.GetSessionAsync(Session, CancellationToken.None))!.FiltersUsed.Single();
            Assert.That(ha.MatchingFlatFrames, Is.EqualTo(1));
            Assert.That(ha.FlatsNote, Does.Contain("assumes the camera wasn't rotated"));
        }

        [Test]
        public async Task A_rotator_angle_across_zero_is_the_same_angle() {
            await InsertSessionAsync(FlatsSession);
            await InsertFrameAsync(Session, "light", "Ha", 60, 100, "NA", rotatorDeg: 359.8);
            await InsertFrameAsync(FlatsSession, "flat", "Ha", 1, 100, "Flats", rotatorDeg: 0.3);
            Assert.That((await _svc.GetSessionAsync(Session, CancellationToken.None))!.MatchingFlatsAvailable, Is.True);
        }

        // The session a flats run catalogues its frames under (no lights, so not a calibration session).
        private static readonly Guid FlatsSession = Guid.Parse("33333333-3333-3333-3333-3333333333f1");
        private static readonly string[] OnlyOiii = ["OIII"];
        private static readonly string[] HaAndOiii = ["Ha", "OIII"];

        [Test]
        public async Task Matching_flats_shoot_only_the_filters_still_missing_unless_asked_for_all() {
            await InsertSessionAsync(FlatsSession);
            var store = new FileSequenceService(_dir);
            var svc = new SqliteCalibrationService(_db, store);
            await InsertFrameAsync(Session, "light", "Ha", 300, 100, "NA", rotatorDeg: 34.8);
            await InsertFrameAsync(Session, "light", "OIII", 300, 100, "NA", rotatorDeg: 34.8);
            await InsertFrameAsync(FlatsSession, "flat", "Ha", 1, 100, "Flats", rotatorDeg: 34.8);

            var missing = await svc.GenerateMatchingFlatsAsync(Session,
                new MatchingFlatsRequestDto(null, null, GenerateOnly: false), idempotencyKey: null, CancellationToken.None);
            Assert.That(missing.Steps.Select(s => s.FilterName).ToList(), Is.EqualTo(OnlyOiii));

            var all = await svc.GenerateMatchingFlatsAsync(Session,
                new MatchingFlatsRequestDto(null, null, GenerateOnly: true, IncludeCoveredFilters: true), idempotencyKey: null, CancellationToken.None);
            Assert.That(all.Steps.Select(s => s.FilterName).ToList(), Is.EquivalentTo(HaAndOiii));

            await InsertFrameAsync(FlatsSession, "flat", "OIII", 1, 100, "Flats", rotatorDeg: 34.8);
            var none = await svc.GenerateMatchingFlatsAsync(Session,
                new MatchingFlatsRequestDto(null, null, GenerateOnly: false), idempotencyKey: null, CancellationToken.None);
            Assert.That(none.Steps, Is.Empty);
            Assert.That(none.GeneratedSequenceId, Is.Null, "nothing to shoot, nothing stored");
            Assert.That(none.TotalFlatFrames, Is.Zero);
        }

        [Test]
        public async Task Bias_covers_lights_with_the_same_gain_offset_and_binning() {
            await InsertSessionAsync(FlatsSession);
            await InsertFrameAsync(Session, "light", "Ha", 300, 100, "NA", offset: 50);
            await InsertFrameAsync(Session, "light", "OIII", 300, 100, "NA", offset: 50, bin: 2);
            Assert.That((await _svc.GetSessionAsync(Session, CancellationToken.None))!.MatchingBiasAvailable, Is.False);

            // Wrong offset, then only the 1×1 combination: still not covered.
            await InsertFrameAsync(FlatsSession, "bias", null, 0, 100, "Bias", offset: 0);
            await InsertFrameAsync(FlatsSession, "bias", null, 0, 100, "Bias", offset: 50, bin: 1);
            Assert.That((await _svc.GetSessionAsync(Session, CancellationToken.None))!.MatchingBiasAvailable, Is.False);
            var page = await _svc.ListSessionsAsync(10, null, CancellationToken.None);
            Assert.That(page.Items.Single(i => i.Id == Session).MatchingBiasAvailable, Is.False);

            await InsertFrameAsync(FlatsSession, "bias", null, 0, 100, "Bias", offset: 50, bin: 2);
            Assert.That((await _svc.GetSessionAsync(Session, CancellationToken.None))!.MatchingBiasAvailable, Is.True);
            page = await _svc.ListSessionsAsync(10, null, CancellationToken.None);
            Assert.That(page.Items.Single(i => i.Id == Session).MatchingBiasAvailable, Is.True,
                "the batched list agrees with the single-session read");
        }

        // #1757 — darks, bias and flats belong to the camera that took them.
        private async Task SeedCalibrationFramesAsync(string? camera) {
            await InsertSessionAsync(FlatsSession);
            await InsertFrameAsync(FlatsSession, "dark", null, 300, 100, "DARK", offset: 50, camera: camera);
            await InsertFrameAsync(FlatsSession, "bias", null, 0, 100, "BIAS", offset: 50, camera: camera);
            await InsertFrameAsync(FlatsSession, "flat", "Ha", 1, 100, "FLAT", offset: 50, camera: camera);
        }

        [Test]
        public async Task Coverage_ignores_another_cameras_darks_bias_and_flats() {
            await InsertFrameAsync(Session, "light", "Ha", 300, 100, "M42", offset: 50, camera: "A");
            await SeedCalibrationFramesAsync("B");

            var session = (await _svc.GetSessionAsync(Session, CancellationToken.None))!;
            var listed = (await _svc.ListSessionsAsync(10, null, CancellationToken.None)).Items.Single(s => s.Id == Session);
            var plan = await _svc.GenerateMatchingFlatsAsync(Session,
                new MatchingFlatsRequestDto(null, null, GenerateOnly: true, IncludeBias: true, IncludeDarks: true),
                idempotencyKey: null, CancellationToken.None);

            Assert.That(session.Camera, Is.EqualTo("A"), "the lights' camera");
            Assert.That((session.MatchingDarksAvailable, session.MatchingBiasAvailable, session.MatchingFlatsAvailable),
                Is.EqualTo((false, false, false)), "camera B's frames don't calibrate camera A's lights");
            Assert.That((listed.Camera, listed.MatchingDarksAvailable, listed.MatchingBiasAvailable, listed.MatchingFlatsAvailable),
                Is.EqualTo(("A", false, false, false)), "the batched list agrees");
            Assert.That((plan.TotalDarkFrames > 0, plan.TotalBiasFrames > 0, plan.Steps.Count), Is.EqualTo((true, true, 1)),
                "the generator shoots them again for camera A");
        }

        [Test]
        public async Task Legacy_camera_less_frames_count_for_any_camera() {
            var legacyLights = Guid.Parse("33333333-3333-3333-3333-333333333351");
            await InsertSessionAsync(legacyLights);
            await InsertFrameAsync(Session, "light", "Ha", 300, 100, "M42", offset: 50, camera: "A");
            await InsertFrameAsync(legacyLights, "light", "Ha", 120, 100, "M42", offset: 50, camera: null);
            await SeedCalibrationFramesAsync(null);

            var session = (await _svc.GetSessionAsync(Session, CancellationToken.None))!;
            Assert.That((session.MatchingDarksAvailable, session.MatchingBiasAvailable, session.MatchingFlatsAvailable),
                Is.EqualTo((true, true, true)), "legacy darks, bias and flats count for camera A");

            await InsertFrameAsync(FlatsSession, "dark", null, 120, 100, "DARK", offset: 50, camera: "B"); // only camera B shot 120 s darks
            var legacy = (await _svc.ListSessionsAsync(10, null, CancellationToken.None)).Items.Single(s => s.Id == legacyLights);
            Assert.That((legacy.Camera, legacy.MatchingDarksAvailable), Is.EqualTo(((string?)null, true)), "legacy lights match any camera too");
        }

        [Test]
        public async Task Matching_flats_with_bias_add_a_set_per_missing_combination_after_the_flats() {
            await InsertSessionAsync(FlatsSession);
            var store = new FileSequenceService(_dir);
            var svc = new SqliteCalibrationService(_db, store);
            await InsertFrameAsync(Session, "light", "Ha", 300, 100, "NA", offset: 50);
            await InsertFrameAsync(Session, "light", "Ha", 300, 100, "NA", offset: 50, bin: 2);
            await InsertFrameAsync(FlatsSession, "bias", null, 0, 100, "Bias", offset: 50, bin: 1);

            var plan = await svc.GenerateMatchingFlatsAsync(Session,
                new MatchingFlatsRequestDto(null, null, GenerateOnly: false, IncludeBias: true, BiasFrameCount: 7),
                idempotencyKey: null, CancellationToken.None);
            Assert.That(plan.TotalBiasFrames, Is.EqualTo(7), "only the uncovered 2×2 combination is shot");

            var stored = await store.GetAsync(plan.GeneratedSequenceId!.Value, CancellationToken.None);
            var profile = new HeadlessProfileService();
            profile.ActiveProfile.FilterWheelSettings.FilterWheelFilters.Add(new OpenAstroAra.Core.Model.Equipment.FilterInfo("Ha", 0, 0));
            var root = new SequenceJsonConverter(HeadlessSequencerFactory.WithDefaults(profileService: profile)).Deserialize(stored!.Body.GetRawText());
            var blocks = root.GetItemsSnapshot().OfType<SequentialContainer>().ToList();
            Assert.That(blocks[0].GetItemsSnapshot().OfType<FlatPanelFlats>(), Is.Not.Empty, "flats first");
            var bias = blocks[^1];
            Assert.That(bias.GetConditionsSnapshot().OfType<LoopCondition>().Single().Iterations, Is.EqualTo(7));
            var exposure = bias.GetItemsSnapshot().OfType<TakeExposure>().Single();
            Assert.That(exposure.ImageType, Is.EqualTo("BIAS"));
            Assert.That(exposure.Gain, Is.EqualTo(100));
            Assert.That(exposure.Offset, Is.EqualTo(50));
            Assert.That(exposure.Binning.X, Is.EqualTo(2));
            Assert.That(exposure.ExposureTime, Is.GreaterThan(0), "TakeExposure rejects a zero exposure");
        }

        [Test]
        public async Task Bias_on_file_is_shot_again_only_when_asked() {
            await InsertSessionAsync(FlatsSession);
            await InsertFrameAsync(Session, "light", "Ha", 180, 100, "M42", offset: 50, bin: 1);
            await InsertFrameAsync(FlatsSession, "bias", null, 0, 100, "Bias", offset: 50, bin: 1);
            async Task<int?> BiasFramesAsync(bool again) => (await _svc.GenerateMatchingFlatsAsync(Session,
                new MatchingFlatsRequestDto(null, null, GenerateOnly: true, IncludeBias: true, BiasFrameCount: 7, IncludeCoveredBias: again),
                idempotencyKey: null, CancellationToken.None)).TotalBiasFrames;
            Assert.That(await BiasFramesAsync(again: false), Is.Zero);
            Assert.That(await BiasFramesAsync(again: true), Is.EqualTo(7));
        }

        private static readonly string[] BiasThenDark = ["BIAS", "DARK"];

        [Test]
        public async Task Darks_follow_the_lens_cap_pause_at_the_lights_exposure_gain_and_offset() {
            await InsertSessionAsync(FlatsSession);
            var store = new FileSequenceService(_dir);
            var svc = new SqliteCalibrationService(_db, store);
            await InsertFrameAsync(Session, "light", "Ha", 60, 100, "NA", offset: 50, rotatorDeg: 34.8);
            await InsertFrameAsync(Session, "light", "Ha", 120, 100, "NA", offset: 50, rotatorDeg: 34.8);
            await InsertFrameAsync(FlatsSession, "flat", "Ha", 1, 100, "Flats", rotatorDeg: 34.8);
            await InsertFrameAsync(FlatsSession, "dark", null, 120, 100, "Darks"); // 120 s already covered

            var plan = await svc.GenerateMatchingFlatsAsync(Session,
                new MatchingFlatsRequestDto(null, null, GenerateOnly: false,
                    IncludeBias: true, IncludeDarks: true, DarkFrameCount: 4, PauseForLensCap: true),
                idempotencyKey: null, CancellationToken.None);
            Assert.That(plan.Steps, Is.Empty, "flats already covered");
            Assert.That(plan.TotalDarkFrames, Is.EqualTo(4), "only the 60 s darks are missing");

            var stored = await store.GetAsync(plan.GeneratedSequenceId!.Value, CancellationToken.None);
            var root = new SequenceJsonConverter(HeadlessSequencerFactory.WithDefaults()).Deserialize(stored!.Body.GetRawText());
            var items = root.GetItemsSnapshot().ToList();
            var cover = items.FindIndex(i => i is OpenFlatPanelCover);
            var wait = items.FindIndex(i => i is WaitForUser);
            Assert.That(cover, Is.GreaterThanOrEqualTo(0));
            Assert.That(wait, Is.EqualTo(cover + 1), "the pause comes right after the cover opens");
            Assert.That(((WaitForUser)items[wait]).Text, Does.Contain("lens cap"));
            var blocks = items.Skip(wait + 1).OfType<SequentialContainer>().ToList();
            Assert.That(blocks.Select(b => b.GetItemsSnapshot().OfType<TakeExposure>().Single().ImageType),
                Is.EqualTo(BiasThenDark), "bias, then darks, both after the pause");
            var dark = blocks[1];
            Assert.That(dark.GetConditionsSnapshot().OfType<LoopCondition>().Single().Iterations, Is.EqualTo(4));
            var take = dark.GetItemsSnapshot().OfType<TakeExposure>().Single();
            Assert.That(take.ExposureTime, Is.EqualTo(60));
            Assert.That(take.Gain, Is.EqualTo(100));
            Assert.That(take.Offset, Is.EqualTo(50));
        }

        [Test]
        public async Task Sky_flats_always_pause_for_the_lens_cap_before_bias_and_darks() {
            var store = new FileSequenceService(_dir);
            var svc = new SqliteCalibrationService(_db, store);
            await InsertFrameAsync(Session, "light", "Ha", 60, 100, "M42", offset: 50, rotatorDeg: 34.8);

            // #1435: nothing covers the optics after twilight flats, so the darks would be sky frames.
            var plan = await svc.GenerateMatchingFlatsAsync(Session,
                new MatchingFlatsRequestDto(null, null, GenerateOnly: false, Flavor: "sky",
                    IncludeBias: true, IncludeDarks: true, PauseForLensCap: false),
                idempotencyKey: null, CancellationToken.None);
            Assert.That(plan.Steps, Is.Not.Empty);
            Assert.That(plan.TotalDarkFrames, Is.GreaterThan(0));

            var stored = await store.GetAsync(plan.GeneratedSequenceId!.Value, CancellationToken.None);
            var root = new SequenceJsonConverter(HeadlessSequencerFactory.WithDefaults()).Deserialize(stored!.Body.GetRawText());
            var items = root.GetItemsSnapshot().ToList();
            var wait = items.FindIndex(i => i is WaitForUser);
            Assert.That(wait, Is.GreaterThanOrEqualTo(0), "the lens-cap pause is forced on");
            Assert.That(((WaitForUser)items[wait]).Text, Does.Contain("lens cap").And.Not.Contain("flat panel"),
                "no panel on a sky-flats rig");
            var lastSkyFlats = items.FindLastIndex(i => i is SequentialContainer c && c.GetItemsSnapshot().OfType<SkyFlats>().Any());
            var firstBias = items.FindIndex(i => i is SequentialContainer c && c.GetItemsSnapshot().OfType<TakeExposure>().Any());
            Assert.That(lastSkyFlats, Is.LessThan(wait), "the pause follows the sky flats");
            Assert.That(firstBias, Is.GreaterThan(wait), "bias and darks wait for the cap");
        }

        [Test]
        public async Task Flats_can_be_left_out_for_a_bias_and_darks_run() {
            var store = new FileSequenceService(_dir);
            var svc = new SqliteCalibrationService(_db, store);
            await InsertFrameAsync(Session, "light", "Ha", 60, 100, "M42", offset: 50, rotatorDeg: 34.8);

            var plan = await svc.GenerateMatchingFlatsAsync(Session,
                new MatchingFlatsRequestDto(null, null, GenerateOnly: false, Flavor: "sky",
                    IncludeFlats: false, IncludeBias: true, IncludeDarks: true, PauseForLensCap: true),
                idempotencyKey: null, CancellationToken.None);
            Assert.That(plan.Steps, Is.Empty, "the lights need flats, but the user left them out");
            Assert.That(plan.TotalBiasFrames, Is.GreaterThan(0));
            Assert.That(plan.TotalDarkFrames, Is.GreaterThan(0));

            var stored = await store.GetAsync(plan.GeneratedSequenceId!.Value, CancellationToken.None);
            Assert.That(stored!.Name, Is.EqualTo("Bias & darks — M42"));
            Assert.That(stored.Body.GetRawText(), Does.Not.Contain("SlewScopeToAltAz").And.Not.Contain("WaitForSunAltitude")
                .And.Not.Contain("FlatPanelFlats"), "no flats means no twilight wait and no slew");
        }

        [Test]
        public async Task Each_dark_set_runs_at_the_set_point_its_lights_ran_at() {
            var store = new FileSequenceService(_dir);
            var svc = new SqliteCalibrationService(_db, store);
            await InsertFrameAsync(Session, "light", "Ha", 300, 100, "M42", temperatureC: -10, coolerSetpointC: -10);
            await InsertFrameAsync(Session, "light", "Ha", 300, 100, "M42", temperatureC: -20, coolerSetpointC: -20);
            await InsertFrameAsync(Session, "light", "Ha", 60, 100, "M42", temperatureC: 18); // taken warm

            // Cooling for the flats is off: the darks still have to match their lights.
            var plan = await svc.GenerateMatchingFlatsAsync(Session,
                new MatchingFlatsRequestDto(null, null, GenerateOnly: false, CoolCamera: false, IncludeFlats: false, IncludeDarks: true),
                idempotencyKey: null, CancellationToken.None);
            var stored = await store.GetAsync(plan.GeneratedSequenceId!.Value, CancellationToken.None);
            var root = new SequenceJsonConverter(HeadlessSequencerFactory.WithDefaults()).Deserialize(stored!.Body.GetRawText());

            var order = root.GetItemsSnapshot().Select(i => i switch {
                CoolCamera c => $"cool {c.Temperature}",
                WarmCamera => "warm",
                SequentialContainer b => $"dark {b.GetItemsSnapshot().OfType<TakeExposure>().Single().ExposureTime}",
                _ => i.GetType().Name,
            }).ToList();
            Assert.That(order, Is.EqualTo(DarksBySetPoint));
        }

        private static readonly string[] DarksBySetPoint = ["cool -20", "dark 300", "cool -10", "dark 300", "cool 18", "dark 60"];

        [Test]
        public async Task Darks_that_cooled_the_camera_end_with_the_profiles_warm_up() {
            var store = new FileSequenceService(_dir);
            var profile = new InMemoryProfileStore();
            profile.PutImagingDefaults(profile.GetImagingDefaults() with { WarmupAtSessionEnd = true });
            var svc = new SqliteCalibrationService(_db, store, profile);
            await InsertFrameAsync(Session, "light", "Ha", 300, 100, "M42", temperatureC: -10, coolerSetpointC: -10);

            // Cooling for the flats unticked: only the darks cool the camera.
            var plan = await svc.GenerateMatchingFlatsAsync(Session,
                new MatchingFlatsRequestDto(null, null, GenerateOnly: false, CoolCamera: false, IncludeFlats: false, IncludeDarks: true),
                idempotencyKey: null, CancellationToken.None);
            var stored = await store.GetAsync(plan.GeneratedSequenceId!.Value, CancellationToken.None);
            var root = new SequenceJsonConverter(HeadlessSequencerFactory.WithDefaults()).Deserialize(stored!.Body.GetRawText());
            Assert.That(root.GetItemsSnapshot().Last(), Is.InstanceOf<WarmCamera>(),
                "the camera isn't left regulating at the darks' temperature");
        }

        [Test]
        public async Task Darks_for_lights_from_before_set_points_were_recorded_run_at_their_temperature() {
            // Catalogued before cooler_setpoint_c existed: -10 °C lights with no set-point on record.
            var store = new FileSequenceService(_dir);
            var svc = new SqliteCalibrationService(_db, store);
            await InsertFrameAsync(Session, "light", "Ha", 300, 100, "M42", temperatureC: -10.2);

            var plan = await svc.GenerateMatchingFlatsAsync(Session,
                new MatchingFlatsRequestDto(null, null, GenerateOnly: false, CoolCamera: true, CoolToTemperatureC: -10, IncludeDarks: true),
                idempotencyKey: null, CancellationToken.None);
            var stored = await store.GetAsync(plan.GeneratedSequenceId!.Value, CancellationToken.None);
            var root = new SequenceJsonConverter(HeadlessSequencerFactory.WithDefaults()).Deserialize(stored!.Body.GetRawText());
            var items = root.GetItemsSnapshot().ToList();

            Assert.That(items.OfType<WarmCamera>(), Is.Empty, "never warmed up before the darks");
            Assert.That(items.OfType<CoolCamera>().Select(c => c.Temperature), Is.EqualTo(OnlyMinusTen),
                "the flats' -10 °C cooling already matches the lights; no second step");
            var darkBlock = items.OfType<SequentialContainer>().Last();
            Assert.That(darkBlock.GetItemsSnapshot().OfType<TakeExposure>().Single().ImageType, Is.EqualTo("DARK"));
        }

        private static readonly double[] OnlyMinusTen = [-10];

        [Test]
        public async Task A_camera_that_cannot_cool_gets_no_cooling_step_before_its_darks() {
            var store = new FileSequenceService(_dir);
            var svc = new SqliteCalibrationService(_db, store, cameraCanCool: () => false);
            await InsertFrameAsync(Session, "light", "L", 30, 100, "M42", temperatureC: 21);

            var plan = await svc.GenerateMatchingFlatsAsync(Session,
                new MatchingFlatsRequestDto(null, null, GenerateOnly: false, IncludeFlats: false, IncludeDarks: true),
                idempotencyKey: null, CancellationToken.None);
            var stored = await store.GetAsync(plan.GeneratedSequenceId!.Value, CancellationToken.None);
            Assert.That(stored!.Body.GetRawText(), Does.Not.Contain("CoolCamera"),
                "an uncooled camera would refuse it and show a failed step");

            // Not connected (unknown): the darks still regulate to the lights' temperature.
            var unknown = new SqliteCalibrationService(_db, store, cameraCanCool: () => null);
            var plan2 = await unknown.GenerateMatchingFlatsAsync(Session,
                new MatchingFlatsRequestDto(null, null, GenerateOnly: false, IncludeFlats: false, IncludeDarks: true),
                idempotencyKey: null, CancellationToken.None);
            var stored2 = await store.GetAsync(plan2.GeneratedSequenceId!.Value, CancellationToken.None);
            Assert.That(stored2!.Body.GetRawText(), Does.Contain("CoolCamera"));
        }

        [Test]
        public async Task A_multi_target_session_files_its_calibration_under_the_main_target() {
            var store = new FileSequenceService(_dir);
            var svc = new SqliteCalibrationService(_db, store);
            await InsertFrameAsync(Session, "light", "Ha", 300, 100, "M42");
            for (var n = 0; n < 3; n++) {
                await InsertFrameAsync(Session, "light", "Ha", 300, 100, "Orion Nebula");
            }

            var plan = await svc.GenerateMatchingFlatsAsync(Session,
                new MatchingFlatsRequestDto(null, null, GenerateOnly: false, IncludeBias: true),
                idempotencyKey: null, CancellationToken.None);
            var stored = await store.GetAsync(plan.GeneratedSequenceId!.Value, CancellationToken.None);
            var root = new SequenceJsonConverter(HeadlessSequencerFactory.WithDefaults()).Deserialize(stored!.Body.GetRawText());
            var steps = root.GetItemsSnapshot().OfType<SequentialContainer>().SelectMany(b => b.GetItemsSnapshot()).ToList();
            Assert.That(steps.OfType<FlatPanelFlats>().Select(f => f.CalibrationTarget)
                    .Concat(steps.OfType<TakeExposure>().Select(e => e.CalibrationTarget)),
                Is.Not.Empty.And.All.EqualTo("Orion Nebula"), "the target with most lights, not the alphabetically first");
        }

        [Test]
        public async Task A_rig_without_a_rotator_gets_the_flats_it_asks_for_each_night() {
            await InsertSessionAsync(FlatsSession);
            var svc = new SqliteCalibrationService(_db);
            // No rotator: neither the lights nor last night's flats recorded an angle.
            await InsertFrameAsync(Session, "light", "L", 120, 100, "M42");
            await InsertFrameAsync(FlatsSession, "flat", "L", 1, 100, "Flats");

            var summary = (await svc.GetSessionAsync(Session, CancellationToken.None))!.FiltersUsed.Single();
            Assert.That(summary.MatchingFlatFrames, Is.EqualTo(1));
            Assert.That(summary.FlatsVerified, Is.False, "nothing to compare the angle against");

            var dialog = await svc.GenerateMatchingFlatsAsync(Session,
                new MatchingFlatsRequestDto(null, null, GenerateOnly: true), idempotencyKey: null, CancellationToken.None);
            Assert.That(dialog.Steps, Is.Empty, "the dialog still offers the assumed match as covered (with its caveat)");

            var auto = await svc.GenerateMatchingFlatsAsync(Session,
                new MatchingFlatsRequestDto(null, null, GenerateOnly: true, ReshootAssumedCoverage: true),
                idempotencyKey: null, CancellationToken.None);
            Assert.That(auto.Steps.Select(s => s.FilterName), Is.EqualTo(OnlyL),
                "end-of-night flats the user asked for are shot, not skipped on an assumption");
        }

        [Test]
        public async Task Flats_verified_at_the_lights_angle_are_skipped_even_on_the_auto_path() {
            await InsertSessionAsync(FlatsSession);
            var svc = new SqliteCalibrationService(_db);
            await InsertFrameAsync(Session, "light", "L", 120, 100, "M42", rotatorDeg: 34.8);
            await InsertFrameAsync(FlatsSession, "flat", "L", 1, 100, "Flats", rotatorDeg: 34.8);

            Assert.That((await svc.GetSessionAsync(Session, CancellationToken.None))!.FiltersUsed.Single().FlatsVerified, Is.True);
            var auto = await svc.GenerateMatchingFlatsAsync(Session,
                new MatchingFlatsRequestDto(null, null, GenerateOnly: true, ReshootAssumedCoverage: true),
                idempotencyKey: null, CancellationToken.None);
            Assert.That(auto.Steps, Is.Empty);
        }

        private static readonly string[] OnlyL = ["L"];

        [Test]
        public async Task Calibration_frames_file_under_the_lights_target_and_night() {
            var store = new FileSequenceService(_dir);
            var svc = new SqliteCalibrationService(_db, store);
            await InsertFrameAsync(Session, "light", "Ha", 60, 100, "North America Nebula", offset: 50);

            var plan = await svc.GenerateMatchingFlatsAsync(Session,
                new MatchingFlatsRequestDto(null, null, GenerateOnly: false, IncludeBias: true, IncludeDarks: true),
                idempotencyKey: null, CancellationToken.None);
            var session = await svc.GetSessionAsync(Session, CancellationToken.None);
            var night = DateOnly.FromDateTime(session!.SessionStartUtc.ToLocalTime().AddHours(-12).DateTime)
                .ToString("yyyy-MM-dd", CultureInfo.InvariantCulture);

            var stored = await store.GetAsync(plan.GeneratedSequenceId!.Value, CancellationToken.None);
            var root = new SequenceJsonConverter(HeadlessSequencerFactory.WithDefaults()).Deserialize(stored!.Body.GetRawText());
            var blocks = root.GetItemsSnapshot().OfType<SequentialContainer>().ToList();
            var flats = blocks.SelectMany(b => b.GetItemsSnapshot()).OfType<FlatPanelFlats>().ToList();
            var exposures = blocks.SelectMany(b => b.GetItemsSnapshot()).OfType<TakeExposure>().ToList();
            Assert.That(flats, Is.Not.Empty);
            Assert.That(exposures.Select(e => e.ImageType), Is.EquivalentTo(BiasThenDark));
            Assert.That(flats.Select(f => f.CalibrationTarget).Concat(exposures.Select(e => e.CalibrationTarget)),
                Is.All.EqualTo("North America Nebula"), "{target}/{night}/Flat, Dark and Bias sit next to the lights");
            Assert.That(flats.Select(f => f.CalibrationNight).Concat(exposures.Select(e => e.CalibrationNight)),
                Is.All.EqualTo(night));
        }

        [Test]
        public async Task No_lens_cap_pause_unless_asked() {
            var store = new FileSequenceService(_dir);
            var svc = new SqliteCalibrationService(_db, store);
            await InsertFrameAsync(Session, "light", "Ha", 60, 100, "NA");

            var plan = await svc.GenerateMatchingFlatsAsync(Session,
                new MatchingFlatsRequestDto(null, null, GenerateOnly: false, IncludeDarks: true),
                idempotencyKey: null, CancellationToken.None);
            Assert.That(plan.TotalDarkFrames, Is.EqualTo(SqliteCalibrationService.DefaultDarkFrames));
            var stored = await store.GetAsync(plan.GeneratedSequenceId!.Value, CancellationToken.None);
            Assert.That(stored!.Body.GetRawText(), Does.Not.Contain("WaitForUser").And.Not.Contain("OpenFlatPanelCover"));
        }

        [Test]
        public async Task Bias_alone_is_stored_when_every_filter_already_has_flats() {
            await InsertSessionAsync(FlatsSession);
            var store = new FileSequenceService(_dir);
            var svc = new SqliteCalibrationService(_db, store);
            await InsertFrameAsync(Session, "light", "Ha", 300, 100, "NA", rotatorDeg: 34.8);
            await InsertFrameAsync(FlatsSession, "flat", "Ha", 1, 100, "Flats", rotatorDeg: 34.8);

            var plan = await svc.GenerateMatchingFlatsAsync(Session,
                new MatchingFlatsRequestDto(null, null, GenerateOnly: false, IncludeBias: true),
                idempotencyKey: null, CancellationToken.None);
            Assert.That(plan.Steps, Is.Empty);
            Assert.That(plan.TotalBiasFrames, Is.EqualTo(SqliteCalibrationService.DefaultBiasFrames));
            Assert.That(plan.GeneratedSequenceId, Is.Not.Null, "bias still to shoot, so the run is stored");

            var without = await svc.GenerateMatchingFlatsAsync(Session,
                new MatchingFlatsRequestDto(null, null, GenerateOnly: false), idempotencyKey: null, CancellationToken.None);
            Assert.That(without.TotalBiasFrames, Is.Zero, "bias only when asked");
            Assert.That(without.GeneratedSequenceId, Is.Null);
        }

        [Test]
        public async Task GetSession_returns_null_for_a_session_with_no_light_frames() {
            await InsertFrameAsync(Session, "dark", null, 300, 100, "M42"); // darks only — not a calibration session
            var dto = await _svc.GetSessionAsync(Session, CancellationToken.None);
            Assert.That(dto, Is.Null);
        }

        [Test]
        public async Task MatchingFlatsAvailable_is_true_only_when_every_light_filter_has_a_flat() {
            await InsertFrameAsync(Session, "light", "Ha", 300, 100, "M42");
            await InsertFrameAsync(Session, "light", "OIII", 300, 100, "M42");
            await InsertFrameAsync(Session, "flat", "Ha", 2, 100, "FLAT");

            // Only Ha has a flat → OIII uncovered.
            var before = await _svc.GetSessionAsync(Session, CancellationToken.None);
            Assert.That(before!.MatchingFlatsAvailable, Is.False);

            await InsertFrameAsync(Session, "flat", "OIII", 2, 100, "FLAT");
            var after = await _svc.GetSessionAsync(Session, CancellationToken.None);
            Assert.That(after!.MatchingFlatsAvailable, Is.True);
        }

        [Test]
        public async Task MatchingDarksAvailable_matches_on_exposure_and_gain() {
            await InsertFrameAsync(Session, "light", "Ha", 300, 100, "M42");

            await InsertFrameAsync(Session, "dark", null, 300, 50, "DARK"); // wrong gain
            var wrongGain = await _svc.GetSessionAsync(Session, CancellationToken.None);
            Assert.That(wrongGain!.MatchingDarksAvailable, Is.False);

            await InsertFrameAsync(Session, "dark", null, 300, 100, "DARK"); // matches exp + gain (same -10°C default)
            var matched = await _svc.GetSessionAsync(Session, CancellationToken.None);
            Assert.That(matched!.MatchingDarksAvailable, Is.True);
        }

        [Test]
        public async Task MatchingDarksAvailable_requires_temperature_match() {
            await InsertFrameAsync(Session, "light", "Ha", 300, 100, "M42", temperatureC: -10.0);

            // Right exposure + gain but a dark shot 15°C warmer is not a valid calibration match.
            await InsertFrameAsync(Session, "dark", null, 300, 100, "DARK", temperatureC: 5.0);
            var wrongTemp = await _svc.GetSessionAsync(Session, CancellationToken.None);
            Assert.That(wrongTemp!.MatchingDarksAvailable, Is.False);

            await InsertFrameAsync(Session, "dark", null, 300, 100, "DARK", temperatureC: -10.0);
            var matched = await _svc.GetSessionAsync(Session, CancellationToken.None);
            Assert.That(matched!.MatchingDarksAvailable, Is.True);
        }

        [Test]
        public async Task MatchingDarksAvailable_buckets_temperature_to_the_nearest_degree() {
            // A cooled camera regulating to ~-10°C records small fluctuations; lights and darks within the same
            // whole-degree bucket still match.
            await InsertFrameAsync(Session, "light", "Ha", 300, 100, "M42", temperatureC: -10.2);
            await InsertFrameAsync(Session, "dark", null, 300, 100, "DARK", temperatureC: -9.8);
            var matched = await _svc.GetSessionAsync(Session, CancellationToken.None);
            Assert.That(matched!.MatchingDarksAvailable, Is.True);
        }

        [Test]
        public async Task Uncooled_null_temperature_matches_across_generations() {
            // Sentinel pass: new uncooled frames record NULL; legacy rows may hold 0.0.
            // COALESCE bucketing keeps both generations matching each other.
            await InsertNullTempFrameAsync(Session, "light", "Ha", 300, 100, "M42");
            await InsertFrameAsync(Session, "dark", null, 300, 100, "DARK", temperatureC: 0.0); // legacy sentinel dark
            var matched = await _svc.GetSessionAsync(Session, CancellationToken.None);
            Assert.That(matched!.MatchingDarksAvailable, Is.True,
                "a NULL-temp light buckets with a legacy 0.0 dark (documented uncooled semantics)");
        }

        private async Task InsertNullTempFrameAsync(Guid sessionId, string frameType, string? filter, double exposureSeconds, int gain, string target) {
            await using var conn = _db.OpenConnection();
            await using var cmd = conn.CreateCommand();
            cmd.CommandText = """
                INSERT INTO frames (id, session_id, target_name, frame_type, filter_name,
                    exposure_seconds, gain, temperature_c, captured_utc, file_path,
                    file_size_bytes, width, height, bit_depth)
                VALUES ($id, $sid, $target, $type, $filter, $exp, $gain, NULL, $utc,
                    $path, 1000, 16, 16, 16);
                """;
            cmd.Parameters.AddWithValue("$id", Guid.NewGuid().ToString());
            cmd.Parameters.AddWithValue("$sid", sessionId.ToString());
            cmd.Parameters.AddWithValue("$target", target);
            cmd.Parameters.AddWithValue("$type", frameType);
            cmd.Parameters.AddWithValue("$filter", (object?)filter ?? DBNull.Value);
            cmd.Parameters.AddWithValue("$exp", exposureSeconds);
            cmd.Parameters.AddWithValue("$gain", gain);
            cmd.Parameters.AddWithValue("$utc", DateTimeOffset.UtcNow.ToString("O", CultureInfo.InvariantCulture));
            cmd.Parameters.AddWithValue("$path", $"/tmp/{Guid.NewGuid():N}.fits");
            await cmd.ExecuteNonQueryAsync(CancellationToken.None);
        }

        [Test]
        public async Task MatchingDarksAvailable_matches_uncooled_sentinel_temperature() {
            // temperature_c is NOT NULL; an uncooled camera records the 0.0 sentinel on both lights and darks,
            // so they bucket-match. A cooled light (-10°C) is not covered by that uncooled (0.0) dark.
            await InsertFrameAsync(Session, "light", "Ha", 300, 100, "M42", temperatureC: 0.0);
            await InsertFrameAsync(Session, "dark", null, 300, 100, "DARK", temperatureC: 0.0);
            var matched = await _svc.GetSessionAsync(Session, CancellationToken.None);
            Assert.That(matched!.MatchingDarksAvailable, Is.True);

            var cooled = Guid.Parse("33333333-3333-3333-3333-3333333339c0");
            await InsertSessionAsync(cooled);
            await InsertFrameAsync(cooled, "light", "Ha", 300, 100, "M42", temperatureC: -10.0);
            var uncoveredCooled = await _svc.GetSessionAsync(cooled, CancellationToken.None);
            Assert.That(uncoveredCooled!.MatchingDarksAvailable, Is.False);
        }

        [Test]
        public async Task GenerateMatchingFlats_produces_one_step_per_light_filter() {
            await InsertFrameAsync(Session, "light", "Ha", 300, 100, "M42");
            await InsertFrameAsync(Session, "light", "OIII", 300, 100, "M42");

            var plan = await _svc.GenerateMatchingFlatsAsync(
                Session, new MatchingFlatsRequestDto(OverrideFrameCount: 30, OverrideTargetAdu: 25000, GenerateOnly: true),
                idempotencyKey: null, CancellationToken.None);

            Assert.That(plan.Steps.Count, Is.EqualTo(2));
            Assert.That(plan.Steps.All(s => s.FrameCount == 30), Is.True);
            Assert.That(plan.Steps.All(s => s.TargetAdu == 25000), Is.True);
            Assert.That(plan.TotalFlatFrames, Is.EqualTo(60));
            Assert.That(plan.SourceSessionId, Is.EqualTo(Session));
        }

        [Test]
        public async Task GenerateMatchingFlats_defaults_to_20_frames_when_not_overridden() {
            await InsertFrameAsync(Session, "light", "Ha", 300, 100, "M42");
            var plan = await _svc.GenerateMatchingFlatsAsync(
                Session, new MatchingFlatsRequestDto(null, null, GenerateOnly: true), idempotencyKey: null, CancellationToken.None);
            Assert.That(plan.Steps.Single().FrameCount, Is.EqualTo(20));
        }

        // ── §39.5 persisted runnable sequence ──────────────────────────────────

        [Test]
        public async Task GenerateMatchingFlats_persists_a_runnable_sequence() {
            var store = new FileSequenceService(_dir);
            var svc = new SqliteCalibrationService(_db, store);
            await InsertFrameAsync(Session, "light", "Ha", 300, 100, "M42", offset: 10, focuserPosition: 5230);
            await InsertFrameAsync(Session, "light", "OIII", 300, 100, "M42");

            var plan = await svc.GenerateMatchingFlatsAsync(
                Session, new MatchingFlatsRequestDto(OverrideFrameCount: 5, OverrideTargetAdu: null, GenerateOnly: false),
                idempotencyKey: null, CancellationToken.None);

            Assert.That(plan.GeneratedSequenceId, Is.Not.Null, "persisting mode must return the stored sequence id");
            var stored = await store.GetAsync(plan.GeneratedSequenceId!.Value, CancellationToken.None);
            Assert.That(stored, Is.Not.Null, "the sequence must be retrievable from the §38 store");
            Assert.That(stored!.Name, Is.EqualTo("Flats — M42"));
            Assert.That(stored.TemplateOrigin, Is.EqualTo("calibration:matching-flats"));

            var (valid, reason) = SequenceSchemaValidator.Validate(stored.Body);
            Assert.That(valid, Is.True, $"generated body must pass §38.5 validation: {reason}");

            // The decisive proof: the stored body deserializes through the REAL sequencer factory
            // into typed, executable instructions. The profile carries the wheel's filter list —
            // SwitchFilter resolves its recorded name against the ACTIVE profile on deserialize
            // (by design: the body stores the name, the daemon resolves it at load time).
            var profile = new HeadlessProfileService();
            profile.ActiveProfile.FilterWheelSettings.FilterWheelFilters.Add(new OpenAstroAra.Core.Model.Equipment.FilterInfo("Ha", 0, 0));
            profile.ActiveProfile.FilterWheelSettings.FilterWheelFilters.Add(new OpenAstroAra.Core.Model.Equipment.FilterInfo("OIII", 0, 1));
            var factory = HeadlessSequencerFactory.WithDefaults(profileService: profile);
            var root = new SequenceJsonConverter(factory).Deserialize(stored.Body.GetRawText());
            Assert.That(root, Is.Not.Null);
            var blocks = root.GetItemsSnapshot().OfType<SequentialContainer>().ToList();
            Assert.That(blocks.Count, Is.EqualTo(2), "one looped container per light filter");

            var ha = blocks[0];
            // §48.3: FlatPanelFlats captures its own FrameCount, so the block carries no loop.
            Assert.That(ha.GetConditionsSnapshot().OfType<LoopCondition>(), Is.Empty,
                "the auto-exposure flat set needs no LoopCondition wrapper");
            var haItems = ha.GetItemsSnapshot();
            var switchFilter = haItems.OfType<SwitchFilter>().Single();
            Assert.That(switchFilter.Filter?.Name, Is.EqualTo("Ha"));
            var focus = haItems.OfType<MoveFocuserAbsolute>().Single();
            Assert.That(focus.Position, Is.EqualTo(5230), "per-filter focus from the session's lights is replayed");
            var flats = haItems.OfType<FlatPanelFlats>().Single();
            Assert.That(flats.FrameCount, Is.EqualTo(5));
            Assert.That(flats.Gain, Is.EqualTo(100), "flats replay the lights' gain");
            Assert.That(flats.Offset, Is.EqualTo(10), "flats replay the lights' offset");

            // The OIII lights carried no offset/focuser → no focuser step; defaults untouched.
            var oiiiItems = blocks[1].GetItemsSnapshot();
            Assert.That(oiiiItems.OfType<MoveFocuserAbsolute>(), Is.Empty);
            Assert.That(oiiiItems.OfType<FlatPanelFlats>().Single().Offset, Is.EqualTo(-1),
                "no recorded offset → FlatPanelFlats keeps its camera-default sentinel");
        }

        [Test]
        public async Task GenerateMatchingFlats_reads_the_flat_panel_policy_and_appends_the_park() {
            var store = new FileSequenceService(_dir);
            var profile = new InMemoryProfileStore();
            profile.PutSafetyPolicies(profile.GetSafetyPolicies() with {
                FlatTargetPercent = 40,
                FlatTargetAduTolerancePct = 3,
                FlatFramesPerFilter = 12,
                PostFlatParkMount = true,
            });
            var svc = new SqliteCalibrationService(_db, store, profile);
            await InsertFrameAsync(Session, "light", "Ha", 300, 100, "M42");

            var plan = await svc.GenerateMatchingFlatsAsync(
                Session, new MatchingFlatsRequestDto(null, null, GenerateOnly: false),
                idempotencyKey: null, CancellationToken.None);

            Assert.That(plan.Steps.Single().FrameCount, Is.EqualTo(12));
            Assert.That(plan.Steps.Single().TargetAdu, Is.Null);

            var stored = await store.GetAsync(plan.GeneratedSequenceId!.Value, CancellationToken.None);
            var profileSvc = new HeadlessProfileService();
            profileSvc.ActiveProfile.FilterWheelSettings.FilterWheelFilters.Add(new OpenAstroAra.Core.Model.Equipment.FilterInfo("Ha", 0, 0));
            var factory = HeadlessSequencerFactory.WithDefaults(profileService: profileSvc);
            var root = new SequenceJsonConverter(factory).Deserialize(stored!.Body.GetRawText());
            var block = root.GetItemsSnapshot().OfType<SequentialContainer>().Single();
            var flats = block.GetItemsSnapshot().OfType<FlatPanelFlats>().Single();
            Assert.That(flats.TargetAdu, Is.EqualTo(0), "automatic: no absolute level");
            Assert.That(flats.TargetPercent, Is.EqualTo(40), "the profile's share of the camera's range is enforced");
            Assert.That(flats.TargetAduTolerancePct, Is.EqualTo(3));
            Assert.That(flats.FrameCount, Is.EqualTo(12));
            Assert.That(root.GetItemsSnapshot().OfType<ParkScope>().Count(), Is.EqualTo(1),
                "post_flat_park_mount appends the park as the final root step");
        }

        [Test]
        public async Task GenerateSkyFlats_wraps_the_set_in_a_twilight_gate_and_a_slew() {
            var store = new FileSequenceService(_dir);
            var profile = new InMemoryProfileStore();
            profile.PutSafetyPolicies(profile.GetSafetyPolicies() with {
                SkyFlatTargetAdu = 22000,
                SkyFlatFramesPerFilter = 18,
                SkyFlatTargetAzimuth = 100,
                SkyFlatTargetAltitude = 70,
                SkyFlatStopAtMaxAdu = 48000,
                SkyFlatStopAtMinAdu = 6000,
                SkyFlatSunAltitude = -8,
            });
            var svc = new SqliteCalibrationService(_db, store, profile);
            await InsertFrameAsync(Session, "light", "Ha", 300, 100, "M42", offset: 12, focuserPosition: 4100);

            var plan = await svc.GenerateMatchingFlatsAsync(
                Session, new MatchingFlatsRequestDto(null, null, GenerateOnly: false, Flavor: "sky"),
                idempotencyKey: null, CancellationToken.None);

            Assert.That(plan.GeneratedSequenceName, Is.EqualTo("Sky flats — M42"));
            Assert.That(plan.Steps.Single().FrameCount, Is.EqualTo(18));
            Assert.That(plan.Steps.Single().TargetAdu, Is.EqualTo(22000));

            var stored = await store.GetAsync(plan.GeneratedSequenceId!.Value, CancellationToken.None);
            Assert.That(stored!.Name, Is.EqualTo("Sky flats — M42"));
            var (valid, reason) = SequenceSchemaValidator.Validate(stored.Body);
            Assert.That(valid, Is.True, $"generated sky body must pass §38.5 validation: {reason}");

            // The twilight gate is asserted on the raw body: WaitForSunAltitude.Clone() eagerly
            // computes the sun altitude through the NOVAS native ephemeris, which isn't present in
            // a headless unit-test host — the generator (which only serializes) must not depend on
            // it, and neither should this test. The gate's shape is verified in the JSON directly.
            using var doc = System.Text.Json.JsonDocument.Parse(stored.Body.GetRawText());
            var bodyItems = doc.RootElement.GetProperty("Items").EnumerateArray().ToList();
            // The first wait keeps the run still while the sun is up (its own test below); this one is the twilight gate.
            var waitNode = bodyItems.Last(i => i.GetProperty("$type").GetString()!.Contains("WaitForSunAltitude", StringComparison.Ordinal));
            var waitData = waitNode.GetProperty("Data");
            Assert.That(waitData.GetProperty("Offset").GetDouble(), Is.EqualTo(-8), "the twilight sun altitude gate is enforced");
            Assert.That(waitData.GetProperty("Comparator").GetInt32(), Is.EqualTo((int)ComparisonOperator.LessThan),
                "LessThan waits until the sun rises through the offset (morning twilight)");

            // The rest of the envelope [SlewScopeToAltAz → per-filter SkyFlats block] is
            // NOVAS-independent, so the decisive proof — deserialization through the real factory
            // into typed, executable instructions — still runs.
            var profileSvc = new HeadlessProfileService();
            profileSvc.ActiveProfile.FilterWheelSettings.FilterWheelFilters.Add(new OpenAstroAra.Core.Model.Equipment.FilterInfo("Ha", 0, 0));
            var factory = HeadlessSequencerFactory.WithDefaults(profileService: profileSvc);
            var root = new SequenceJsonConverter(factory).Deserialize(stored.Body.GetRawText());
            var rootItems = root.GetItemsSnapshot();

            var slew = rootItems.OfType<SlewScopeToAltAz>().Single();
            Assert.That(slew.Coordinates.AzDegrees, Is.EqualTo(100));
            Assert.That(slew.Coordinates.AltDegrees, Is.EqualTo(70));

            var block = rootItems.OfType<SequentialContainer>().Single();
            var flats = block.GetItemsSnapshot().OfType<SkyFlats>().Single();
            Assert.That(flats.TargetAdu, Is.EqualTo(22000));
            Assert.That(flats.FrameCount, Is.EqualTo(18));
            Assert.That(flats.StopAtMaxAdu, Is.EqualTo(48000));
            Assert.That(flats.StopAtMinAdu, Is.EqualTo(6000));
            Assert.That(flats.Gain, Is.EqualTo(100), "sky flats replay the lights' gain");
            Assert.That(flats.Offset, Is.EqualTo(12), "sky flats replay the lights' offset");
            Assert.That(block.GetItemsSnapshot().OfType<MoveFocuserAbsolute>().Single().Position, Is.EqualTo(4100));
        }

        // The flats replay the lights' optical train: each filter's block turns the rotator back to
        // the lights' mechanical angle, and the run cools to the lights' set-point first (then warms
        // up after, as the profile's imaging run does).
        [Test]
        public async Task GenerateMatchingFlats_rotates_back_and_cools_to_the_lights_setpoint() {
            var store = new FileSequenceService(_dir);
            var profile = new InMemoryProfileStore();
            profile.PutImagingDefaults(profile.GetImagingDefaults() with { WarmupAtSessionEnd = true });
            var svc = new SqliteCalibrationService(_db, store, profile);
            for (var i = 0; i < 3; i++) {
                await InsertFrameAsync(Session, "light", "Ha", 300, 100, "M42", rotatorDeg: 212.53, coolerSetpointC: -10);
            }
            // A minority frame at another angle/set-point loses the vote.
            await InsertFrameAsync(Session, "light", "Ha", 300, 100, "M42", rotatorDeg: 30, coolerSetpointC: -5);
            await InsertFrameAsync(Session, "light", "OIII", 300, 100, "M42", rotatorDeg: 212.5, coolerSetpointC: -10);

            var session = await svc.GetSessionAsync(Session, CancellationToken.None);
            Assert.That(session!.CoolerSetpointC, Is.EqualTo(-10), "the session reports what its flats cool to");

            var plan = await svc.GenerateMatchingFlatsAsync(
                Session, new MatchingFlatsRequestDto(null, null, GenerateOnly: false), idempotencyKey: null, CancellationToken.None);
            var root = Deserialize((await store.GetAsync(plan.GeneratedSequenceId!.Value, CancellationToken.None))!, "Ha", "OIII");
            var items = root.GetItemsSnapshot();

            var cool = items.First() as CoolCamera;
            Assert.That(cool, Is.Not.Null, "cooling is the first step, before any flat");
            Assert.That(cool!.Temperature, Is.EqualTo(-10));
            // Indoors the cooler may not reach a set-point the cold night made easy: a stall must not
            // cost the flats, so the step keeps the default continue-on-error.
            Assert.That(cool.ErrorBehavior, Is.EqualTo(InstructionErrorBehavior.ContinueOnError));
            Assert.That(items.Last(), Is.InstanceOf<WarmCamera>(), "the profile's warm-up at session end follows the flats");

            var blocks = items.OfType<SequentialContainer>().ToList();
            Assert.That(blocks[0].GetItemsSnapshot().OfType<MoveRotatorMechanical>().Single().MechanicalPosition,
                Is.EqualTo(212.5f).Within(0.01f), "the modal angle, rounded to 0.1°");
            Assert.That(blocks[1].GetItemsSnapshot().OfType<MoveRotatorMechanical>().Single().MechanicalPosition,
                Is.EqualTo(212.5f).Within(0.01f));
        }

        [Test]
        public async Task GenerateMatchingFlats_leaves_the_cooler_alone_for_warm_lights_unless_asked() {
            var store = new FileSequenceService(_dir);
            var profile = new InMemoryProfileStore();
            profile.PutImagingDefaults(profile.GetImagingDefaults() with { CoolerTargetC = -15 });
            var svc = new SqliteCalibrationService(_db, store, profile);
            await InsertFrameAsync(Session, "light", "Ha", 300, 100, "M42");

            async Task<ICollection<ISequenceItem>> ItemsFor(MatchingFlatsRequestDto request) {
                var plan = await svc.GenerateMatchingFlatsAsync(Session, request, idempotencyKey: null, CancellationToken.None);
                return Deserialize((await store.GetAsync(plan.GeneratedSequenceId!.Value, CancellationToken.None))!, "Ha").GetItemsSnapshot();
            }

            var auto = await ItemsFor(new MatchingFlatsRequestDto(null, null, GenerateOnly: false));
            Assert.That(auto.OfType<CoolCamera>(), Is.Empty, "lights taken warm → no cooling step");
            Assert.That(auto.OfType<SequentialContainer>().Single().GetItemsSnapshot().OfType<MoveRotatorMechanical>(), Is.Empty,
                "no rotator on the lights → no rotate step");

            var asked = await ItemsFor(new MatchingFlatsRequestDto(null, null, GenerateOnly: false, CoolCamera: true));
            Assert.That(asked.OfType<CoolCamera>().Single().Temperature, Is.EqualTo(-15), "falls back to the profile's cooler target");
            Assert.That(asked.OfType<WarmCamera>(), Is.Empty, "warm-up follows the profile (off here)");

            var explicitTemp = await ItemsFor(new MatchingFlatsRequestDto(null, null, GenerateOnly: false, CoolToTemperatureC: -7));
            Assert.That(explicitTemp.OfType<CoolCamera>().Single().Temperature, Is.EqualTo(-7));
        }

        [Test]
        public async Task GenerateMatchingFlats_can_skip_cooling_for_cooled_lights() {
            var store = new FileSequenceService(_dir);
            var svc = new SqliteCalibrationService(_db, store);
            await InsertFrameAsync(Session, "light", "Ha", 300, 100, "M42", coolerSetpointC: -10);

            var plan = await svc.GenerateMatchingFlatsAsync(
                Session, new MatchingFlatsRequestDto(null, null, GenerateOnly: false, CoolCamera: false), idempotencyKey: null, CancellationToken.None);
            var root = Deserialize((await store.GetAsync(plan.GeneratedSequenceId!.Value, CancellationToken.None))!, "Ha");
            Assert.That(root.GetItemsSnapshot().OfType<CoolCamera>(), Is.Empty);
        }

        [Test]
        public async Task GenerateSkyFlats_cools_before_the_twilight_wait_and_rotates_per_filter() {
            var store = new FileSequenceService(_dir);
            var svc = new SqliteCalibrationService(_db, store);
            await InsertFrameAsync(Session, "light", "Ha", 300, 100, "M42", rotatorDeg: 90, coolerSetpointC: -20);

            var plan = await svc.GenerateMatchingFlatsAsync(
                Session, new MatchingFlatsRequestDto(null, null, GenerateOnly: false, Flavor: "sky"), idempotencyKey: null, CancellationToken.None);
            var stored = await store.GetAsync(plan.GeneratedSequenceId!.Value, CancellationToken.None);
            // Raw body: WaitForSunAltitude needs the NOVAS natives to deserialize (see the sky test above).
            using var doc = System.Text.Json.JsonDocument.Parse(stored!.Body.GetRawText());
            var types = doc.RootElement.GetProperty("Items").EnumerateArray()
                .Select(i => i.GetProperty("$type").GetString()!).ToList();
            Assert.That(types[3], Does.Contain("CoolCamera"));
            Assert.That(types[4], Does.Contain("WaitForSunAltitude"));
            var block = doc.RootElement.GetProperty("Items").EnumerateArray().Single(i => i.TryGetProperty("Items", out _));
            var rotate = block.GetProperty("Items").EnumerateArray()
                .Single(i => i.GetProperty("$type").GetString()!.Contains("MoveRotatorMechanical", StringComparison.Ordinal));
            Assert.That(rotate.GetProperty("MechanicalPosition").GetDouble(), Is.EqualTo(90));
        }

        // #1185: the slew is real now. A run started by day used to pass the twilight wait at once (the sun is above it), so
        // the telescope would have turned in daylight, and the camera would have been kept cold for hours.
        [Test]
        public async Task Sky_flats_started_by_day_wait_for_the_sun_to_set_before_they_cool_or_move() {
            var items = await SkyFlatItemsAsync();

            var wait = items.FindIndex(i => i.Type.Contains("WaitForSunAltitude", StringComparison.Ordinal));
            var data = items[wait].Node.GetProperty("Data");
            Assert.That(data.GetProperty("Comparator").GetInt32(), Is.EqualTo((int)ComparisonOperator.GreaterThan), "waits while the sun is higher");
            Assert.That(data.GetProperty("Offset").GetDouble(), Is.Zero, "0 is the horizon itself");
            Assert.That(items.FindIndex(i => i.Type.Contains("CoolCamera", StringComparison.Ordinal)), Is.EqualTo(wait + 1));
            Assert.That(items.FindIndex(i => i.Type.Contains("SlewScopeToAltAz", StringComparison.Ordinal)), Is.GreaterThan(wait + 1));
        }

        // The go-to refuses while the sun is up, so a wait that ends after sunrise would lose the morning's flats.
        [TestCase(-9, -9)]
        [TestCase(-1, -1)]
        [TestCase(-0.5, -1)]
        [TestCase(0, -1)]
        [TestCase(5, -1)]
        public async Task The_sky_flats_wait_for_the_morning_ends_before_sunrise_whatever_the_setting(double setting, double waitsFor) {
            var profile = new InMemoryProfileStore();
            profile.PutSafetyPolicies(profile.GetSafetyPolicies() with { SkyFlatSunAltitude = setting });

            var items = await SkyFlatItemsAsync(profile);

            var data = items.Last(i => i.Type.Contains("WaitForSunAltitude", StringComparison.Ordinal)).Node.GetProperty("Data");
            Assert.That(data.GetProperty("Offset").GetDouble(), Is.EqualTo(waitsFor));
        }

        // As NINA's flat wizard: the stars trail out of the flats, and a mount nobody watches does not track on to the meridian.
        [Test]
        public async Task Sky_flats_stop_guiding_and_tracking_before_they_wait_and_tracking_again_after_the_slew() {
            var items = await SkyFlatItemsAsync();

            Assert.That(items[0].Type, Does.Contain("StopGuiding"), "a guider with no star at twilight must not hold the flats");
            Assert.That(items[1].Type, Does.Contain("SetTracking"), "the wait can be a whole day");
            Assert.That(items[1].Node.GetProperty("TrackingMode").GetInt32(), Is.EqualTo((int)TrackingMode.Stopped));
            Assert.That(items[2].Type, Does.Contain("WaitForSunAltitude"));
            var slew = items.FindIndex(i => i.Type.Contains("SlewScopeToAltAz", StringComparison.Ordinal));
            Assert.That(items[slew + 1].Type, Does.Contain("SetTracking"));
            Assert.That(items[slew + 1].Node.GetProperty("TrackingMode").GetInt32(), Is.EqualTo((int)TrackingMode.Stopped));
            Assert.That(items.FindIndex(i => i.Node.TryGetProperty("Items", out _)), Is.EqualTo(slew + 2), "the first set of flats");
        }

        private async Task<List<(string Type, System.Text.Json.JsonElement Node)>> SkyFlatItemsAsync(IProfileStore? profile = null) {
            var store = new FileSequenceService(_dir);
            await InsertFrameAsync(Session, "light", "Ha", 300, 100, "M42", coolerSetpointC: -20);
            var plan = await new SqliteCalibrationService(_db, store, profile).GenerateMatchingFlatsAsync(
                Session, new MatchingFlatsRequestDto(null, null, GenerateOnly: false, Flavor: "sky"), idempotencyKey: null, CancellationToken.None);
            var stored = await store.GetAsync(plan.GeneratedSequenceId!.Value, CancellationToken.None);
            return stored!.Body.GetProperty("Items").EnumerateArray().Select(i => (i.GetProperty("$type").GetString()!, i.Clone())).ToList();
        }

        [Test]
        public async Task ListSessions_reports_each_sessions_cooler_setpoint() {
            var warm = Guid.Parse("33333333-3333-3333-3333-333333333332");
            await InsertSessionAsync(warm);
            await InsertFrameAsync(Session, "light", "Ha", 300, 100, "M42", coolerSetpointC: -10);
            await InsertFrameAsync(warm, "light", "Ha", 300, 100, "M31");

            var page = await _svc.ListSessionsAsync(10, null, CancellationToken.None);
            Assert.That(page.Items.Single(s => s.Id == Session).CoolerSetpointC, Is.EqualTo(-10));
            Assert.That(page.Items.Single(s => s.Id == warm).CoolerSetpointC, Is.Null);
        }

        private static ISequenceContainer Deserialize(SequenceDto stored, params string[] filters) {
            var profile = new HeadlessProfileService();
            for (var i = 0; i < filters.Length; i++) {
                profile.ActiveProfile.FilterWheelSettings.FilterWheelFilters.Add(new OpenAstroAra.Core.Model.Equipment.FilterInfo(filters[i], 0, (short)i));
            }
            var factory = HeadlessSequencerFactory.WithDefaults(profileService: profile);
            return new SequenceJsonConverter(factory).Deserialize(stored.Body.GetRawText());
        }

        // A park nobody asked for swung a bench mount toward the desk next to it: the user's
        // answer for this run wins over the profile, and a fresh profile never parks.
        [Test]
        public async Task GenerateMatchingFlats_parks_only_when_this_run_asks() {
            var store = new FileSequenceService(_dir);
            var profile = new InMemoryProfileStore();
            var svc = new SqliteCalibrationService(_db, store, profile);
            await InsertFrameAsync(Session, "light", "Ha", 300, 100, "M42");

            async Task<int> Parks(bool? parkMountAfter) {
                var plan = await svc.GenerateMatchingFlatsAsync(Session,
                    new MatchingFlatsRequestDto(null, null, GenerateOnly: false, ParkMountAfter: parkMountAfter),
                    idempotencyKey: null, CancellationToken.None);
                return Deserialize((await store.GetAsync(plan.GeneratedSequenceId!.Value, CancellationToken.None))!, "Ha")
                    .GetItemsSnapshot().OfType<ParkScope>().Count();
            }

            Assert.That(profile.GetSafetyPolicies().PostFlatParkMount, Is.False, "mount motion is opt-in by default");
            Assert.That(await Parks(null), Is.Zero);
            Assert.That(await Parks(true), Is.EqualTo(1));

            profile.PutSafetyPolicies(profile.GetSafetyPolicies() with { PostFlatParkMount = true });
            Assert.That(await Parks(false), Is.Zero, "the dialog's unticked box beats the end-of-night setting");
            Assert.That(await Parks(null), Is.EqualTo(1), "end-of-night auto flats follow the setting");
        }

        [Test]
        public async Task GenerateMatchingFlats_without_a_profile_store_omits_the_park() {
            var store = new FileSequenceService(_dir);
            var svc = new SqliteCalibrationService(_db, store);
            await InsertFrameAsync(Session, "light", "Ha", 300, 100, "M42");

            var plan = await svc.GenerateMatchingFlatsAsync(
                Session, new MatchingFlatsRequestDto(null, null, GenerateOnly: false), idempotencyKey: null, CancellationToken.None);

            var stored = await store.GetAsync(plan.GeneratedSequenceId!.Value, CancellationToken.None);
            var profileSvc = new HeadlessProfileService();
            profileSvc.ActiveProfile.FilterWheelSettings.FilterWheelFilters.Add(new OpenAstroAra.Core.Model.Equipment.FilterInfo("Ha", 0, 0));
            var factory = HeadlessSequencerFactory.WithDefaults(profileService: profileSvc);
            var root = new SequenceJsonConverter(factory).Deserialize(stored!.Body.GetRawText());
            Assert.That(root.GetItemsSnapshot().OfType<ParkScope>(), Is.Empty);
        }

        [Test]
        public async Task GenerateOnly_returns_the_plan_without_persisting() {
            var store = new FileSequenceService(_dir);
            var svc = new SqliteCalibrationService(_db, store);
            await InsertFrameAsync(Session, "light", "Ha", 300, 100, "M42");

            var plan = await svc.GenerateMatchingFlatsAsync(
                Session, new MatchingFlatsRequestDto(null, null, GenerateOnly: true), idempotencyKey: null, CancellationToken.None);

            Assert.That(plan.GeneratedSequenceId, Is.Null);
            var list = await store.ListAsync(50, null, CancellationToken.None);
            Assert.That(list.Items, Is.Empty, "GenerateOnly must not write to the sequence store");
        }

        [Test]
        public async Task A_filterless_session_generates_a_block_without_a_SwitchFilter() {
            var store = new FileSequenceService(_dir);
            var svc = new SqliteCalibrationService(_db, store);
            await InsertFrameAsync(Session, "light", null, 300, 100, "Moon");

            var plan = await svc.GenerateMatchingFlatsAsync(
                Session, new MatchingFlatsRequestDto(null, null, GenerateOnly: false), idempotencyKey: null, CancellationToken.None);

            var stored = await store.GetAsync(plan.GeneratedSequenceId!.Value, CancellationToken.None);
            var factory = HeadlessSequencerFactory.WithDefaults();
            var root = new SequenceJsonConverter(factory).Deserialize(stored!.Body.GetRawText());
            var block = root.GetItemsSnapshot().OfType<SequentialContainer>().Single();
            Assert.That(block.GetItemsSnapshot().OfType<SwitchFilter>(), Is.Empty,
                "no filter wheel in the session → no SwitchFilter step");
            Assert.That(block.GetItemsSnapshot().OfType<FlatPanelFlats>().Count(), Is.EqualTo(1));
        }

        // ── helpers ────────────────────────────────────────────────────────────

        private async Task InsertSessionAsync(Guid id, string? profileId = null) {
            await using var conn = _db.OpenConnection();
            await using var cmd = conn.CreateCommand();
            cmd.CommandText = """
                INSERT INTO sessions (id, profile_id, sequence_json, started_at, ended_at,
                    recovery_needed, last_completed_instruction_id, current_target_id, frame_count)
                VALUES ($id, $pid, NULL, $t, $t, 0, NULL, NULL, 0);
                """;
            cmd.Parameters.AddWithValue("$pid", (object?)profileId ?? DBNull.Value);
            cmd.Parameters.AddWithValue("$id", id.ToString());
            cmd.Parameters.AddWithValue("$t", DateTimeOffset.UtcNow.ToString("O", CultureInfo.InvariantCulture));
            await cmd.ExecuteNonQueryAsync(CancellationToken.None);
        }

        private async Task InsertFrameAsync(Guid sessionId, string frameType, string? filter, int exposureSeconds, int gain, string target, double temperatureC = -10.0, int? offset = null, int? focuserPosition = null, DateTimeOffset? capturedUtc = null, double? rotatorDeg = null, double? coolerSetpointC = null, int? bin = null, string? camera = null) {
            await using var conn = _db.OpenConnection();
            await using var cmd = conn.CreateCommand();
            cmd.CommandText = """
                INSERT INTO frames (id, session_id, target_name, frame_type, filter_name,
                    exposure_seconds, gain, "offset", focuser_position, temperature_c, captured_utc, file_path,
                    file_size_bytes, width, height, bit_depth, rotator_mechanical_deg, cooler_setpoint_c, bin, camera_name)
                VALUES ($id, $sid, $target, $type, $filter, $exp, $gain, $offset, $focus, $temp, $utc,
                    $path, 1000, 16, 16, 16, $rot, $setpoint, $bin, $camera);
                """;
            cmd.Parameters.AddWithValue("$camera", (object?)camera ?? DBNull.Value);
            cmd.Parameters.AddWithValue("$bin", bin is null ? DBNull.Value : bin.Value);
            cmd.Parameters.AddWithValue("$rot", rotatorDeg is null ? DBNull.Value : rotatorDeg.Value);
            cmd.Parameters.AddWithValue("$setpoint", coolerSetpointC is null ? DBNull.Value : coolerSetpointC.Value);
            cmd.Parameters.AddWithValue("$offset", offset is null ? DBNull.Value : offset.Value);
            cmd.Parameters.AddWithValue("$focus", focuserPosition is null ? DBNull.Value : focuserPosition.Value);
            cmd.Parameters.AddWithValue("$id", Guid.NewGuid().ToString());
            cmd.Parameters.AddWithValue("$sid", sessionId.ToString());
            cmd.Parameters.AddWithValue("$target", target);
            cmd.Parameters.AddWithValue("$type", frameType);
            cmd.Parameters.AddWithValue("$filter", (object?)filter ?? DBNull.Value);
            cmd.Parameters.AddWithValue("$exp", exposureSeconds);
            cmd.Parameters.AddWithValue("$gain", gain);
            cmd.Parameters.AddWithValue("$temp", temperatureC);
            cmd.Parameters.AddWithValue("$utc", (capturedUtc ?? DateTimeOffset.UtcNow).ToString("O", CultureInfo.InvariantCulture));
            cmd.Parameters.AddWithValue("$path", $"/tmp/{Guid.NewGuid():N}.fits");
            await cmd.ExecuteNonQueryAsync(CancellationToken.None);
        }
    }
}
