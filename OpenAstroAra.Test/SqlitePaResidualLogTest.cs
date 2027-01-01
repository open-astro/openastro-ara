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
using OpenAstroAra.Server.Services;
using System;
using System.IO;
using System.Linq;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Test {

    /// <summary>#1311 — the night's polar-alignment residuals, and the Polar Align result they are
    /// compared with.</summary>
    [TestFixture]
    [Category("IO")] // #1265 — real disk, loopback HTTP or a simulator: not part of the quick unit run
    public class SqlitePaResidualLogTest {

        private string profileDir = null!;
        private SqliteAraDatabase db = null!;

        [SetUp]
        public async Task SetUp() {
            profileDir = Path.Combine(Path.GetTempPath(), $"oara-pa-residual-{Guid.NewGuid():N}");
            Directory.CreateDirectory(profileDir);
            db = new SqliteAraDatabase(profileDir, logger: null);
            await db.InitializeAsync(CancellationToken.None);
        }

        [TearDown]
        public void TearDown() {
            try {
                Directory.Delete(profileDir, recursive: true);
            } catch (IOException) {
            } catch (UnauthorizedAccessException) {
            }
        }

        private async Task<Guid> InsertSessionAsync() {
            var id = Guid.NewGuid();
            await using var conn = db.OpenConnection();
            await using var cmd = conn.CreateCommand();
            cmd.CommandText = "INSERT INTO sessions (id, started_at) VALUES ($id, $now);";
            cmd.Parameters.AddWithValue("$id", id.ToString());
            cmd.Parameters.AddWithValue("$now", DateTimeOffset.UtcNow.ToString("O"));
            await cmd.ExecuteNonQueryAsync();
            return id;
        }

        private static PaResidualDto Done(DateTimeOffset completed, Guid? session, double error = 0.8) => new(
            Id: Guid.NewGuid(), Status: "done", StartedUtc: completed.AddMinutes(-6), CompletedUtc: completed,
            SampleSeconds: 300, TargetSeconds: 300, Frames: 118, DriftArcsecPerMin: -error / PaResidualEstimator.ArcminPerArcsecPerMin,
            PaErrorMinArcmin: error, UncertaintyArcmin: 0.2, Reliable: true, HourAngleHours: -1.25, DecDeg: 44.2,
            AlignErrorArcmin: 0.68, AlignEndedUtc: completed.AddMinutes(-40), SessionId: session, AboveAlign: false, AlignSigmaArcmin: 0.31);

        [Test]
        public async Task A_logged_residual_reads_back_newest_first_and_by_session() {
            var log = new SqlitePaResidualLog(db);
            var session = await InsertSessionAsync();
            var t0 = new DateTimeOffset(2026, 10, 8, 21, 0, 0, TimeSpan.Zero);
            var first = Done(t0, session, error: 0.8);
            var second = Done(t0.AddHours(3), session: null, error: 1.4) with {
                HourAngleHours = null, DecDeg = null, AlignErrorArcmin = null, AlignEndedUtc = null, AlignSigmaArcmin = null, AboveAlign = null, Reliable = false,
            };
            await log.InsertAsync(first, CancellationToken.None);
            await log.InsertAsync(second, CancellationToken.None);

            var all = await log.ListAsync(sessionId: null, limit: 20, CancellationToken.None);
            Assert.That(all, Has.Count.EqualTo(2));
            Assert.That(all[0].Id, Is.EqualTo(second.Id), "newest first");
            Assert.That(all[0].Reliable, Is.False);
            Assert.That(all[0].AlignErrorArcmin, Is.Null);
            Assert.That(all[0].AlignSigmaArcmin, Is.Null);
            Assert.That(all[1], Is.EqualTo(first with { TargetSeconds = first.SampleSeconds }), "every field round-trips");

            var bySession = await log.ListAsync(session, limit: 20, CancellationToken.None);
            Assert.That(bySession, Has.Count.EqualTo(1));
            Assert.That(bySession[0].Id, Is.EqualTo(first.Id));
        }

        [Test]
        public async Task A_logged_residual_keeps_dec_pulses_unanswered() {
            // #2072 — a listed backlash row is worded as the live one was.
            var log = new SqlitePaResidualLog(db);
            var t0 = new DateTimeOffset(2026, 11, 22, 5, 1, 0, TimeSpan.Zero);
            var backlash = Done(t0, null, error: 45.6) with { Reliable = false, DecPulsesUnanswered = true };
            var plain = Done(t0.AddHours(1), null);
            await log.InsertAsync(backlash, CancellationToken.None);
            await log.InsertAsync(plain, CancellationToken.None);

            var all = await log.ListAsync(sessionId: null, limit: 20, CancellationToken.None);
            Assert.That(all.Single(r => r.Id == backlash.Id).DecPulsesUnanswered, Is.True);
            Assert.That(all.Single(r => r.Id == plain.Id).DecPulsesUnanswered, Is.False);
        }

        [Test]
        public async Task A_logged_residual_keeps_the_above_align_verdict() {
            // #2103 — a listed row carries the daemon's own verdict: true, false, or none.
            var log = new SqlitePaResidualLog(db);
            var t0 = new DateTimeOffset(2026, 11, 22, 5, 1, 0, TimeSpan.Zero);
            var above = Done(t0, null, error: 16.5) with { Reliable = false, AboveAlign = true };
            var within = Done(t0.AddHours(1), null) with { AboveAlign = false };
            var none = Done(t0.AddHours(2), null) with { AlignErrorArcmin = null, AlignEndedUtc = null, AlignSigmaArcmin = null, AboveAlign = null };
            await log.InsertAsync(above, CancellationToken.None);
            await log.InsertAsync(within, CancellationToken.None);
            await log.InsertAsync(none, CancellationToken.None);

            var all = await log.ListAsync(sessionId: null, limit: 20, CancellationToken.None);
            Assert.That(all.Single(r => r.Id == above.Id).AboveAlign, Is.True);
            Assert.That(all.Single(r => r.Id == within.Id).AboveAlign, Is.False);
            Assert.That(all.Single(r => r.Id == none.Id).AboveAlign, Is.Null, "no Polar Align result to compare with");
        }

        [Test]
        public async Task A_database_from_before_the_verdict_column_reads_none_and_keeps_its_rows() {
            // #2103 — an upgrade adds the column: an old row stays, without a verdict, and a new row keeps its own.
            var log = new SqlitePaResidualLog(db);
            var t0 = new DateTimeOffset(2026, 11, 22, 5, 1, 0, TimeSpan.Zero);
            var old = Done(t0, null, error: 16.5) with { AboveAlign = true };
            await log.InsertAsync(old, CancellationToken.None);
            await using (var conn = db.OpenConnection()) {
                await using var cmd = conn.CreateCommand();
                cmd.CommandText = "ALTER TABLE pa_residuals DROP COLUMN above_align;";
                await cmd.ExecuteNonQueryAsync();
            }

            await db.InitializeAsync(CancellationToken.None);

            var kept = (await log.ListAsync(sessionId: null, limit: 20, CancellationToken.None)).Single();
            Assert.That(kept, Is.EqualTo(old with { AboveAlign = null }), "the old row, without a verdict");
            var after = Done(t0.AddHours(1), null, error: 16.5) with { AboveAlign = true };
            await log.InsertAsync(after, CancellationToken.None);
            Assert.That((await log.ListAsync(sessionId: null, limit: 1, CancellationToken.None)).Single().AboveAlign, Is.True);
        }

        [Test]
        public async Task A_row_from_before_the_pulses_were_left_out_is_never_rated_and_keeps_its_figure() {
            // #2524 — its figure counted Dec pulses as drift (48.6′ for a true 18′), and it was stored as reliable.
            var log = new SqlitePaResidualLog(db);
            var t0 = new DateTimeOffset(2026, 12, 31, 2, 8, 0, TimeSpan.Zero);
            var old = Done(t0, null, error: 48.6) with { Reliable = true, AboveAlign = true };
            await log.InsertAsync(old, CancellationToken.None);
            await using (var conn = db.OpenConnection()) {
                await using var cmd = conn.CreateCommand();
                cmd.CommandText = "ALTER TABLE pa_residuals DROP COLUMN without_dec_pulses;";
                await cmd.ExecuteNonQueryAsync();
            }

            await db.InitializeAsync(CancellationToken.None);

            var kept = (await log.ListAsync(sessionId: null, limit: 20, CancellationToken.None)).Single();
            Assert.That(kept, Is.EqualTo(old with { Reliable = false, AboveAlign = null, DecPulsesUnanswered = true }));
            var after = Done(t0.AddHours(1), null);
            await log.InsertAsync(after, CancellationToken.None);
            Assert.That((await log.ListAsync(sessionId: null, limit: 1, CancellationToken.None)).Single(), Is.EqualTo(after), "a new row keeps its rating");
        }

        [Test]
        public async Task Only_a_finished_measurement_is_logged() {
            var log = new SqlitePaResidualLog(db);
            var measuring = Done(DateTimeOffset.UtcNow, null) with { Status = "measuring" };
            await Assert.ThatAsync(() => log.InsertAsync(measuring, CancellationToken.None), Throws.ArgumentException);
        }

        [Test]
        public async Task The_latest_measured_polar_alignment_is_tonights_last_result() {
            var log = new SqlitePolarAlignmentLog(db);
            var t0 = new DateTimeOffset(2026, 10, 8, 20, 0, 0, TimeSpan.Zero);
            await log.InsertAsync(new PolarAlignmentRecord(t0.AddDays(-1), t0.AddDays(-1).AddMinutes(5), 0.4, 0.3, 0.2, 5, "complete"), CancellationToken.None);
            await log.InsertAsync(new PolarAlignmentRecord(t0, t0.AddMinutes(4), 0.9, 0.5, 0.7, 6, "aborted"), CancellationToken.None);
            await log.InsertAsync(new PolarAlignmentRecord(t0.AddMinutes(10), t0.AddMinutes(11), null, null, null, 0, "failed"), CancellationToken.None);

            var latest = await log.GetLatestMeasuredAsync(t0.AddHours(-12), CancellationToken.None);
            Assert.That(latest?.FinalErrorArcmin, Is.EqualTo(0.9), "the stopped-while-adjusting run, not the failed seed after it");
            Assert.That(latest!.EndedAt, Is.EqualTo(t0.AddMinutes(4)));
            Assert.That(await log.GetLatestMeasuredAsync(t0.AddHours(1), CancellationToken.None), Is.Null, "nothing tonight after that");
        }

        [Test]
        public async Task A_repeat_test_counts_as_the_latest_measured_polar_alignment() {
            var log = new SqlitePolarAlignmentLog(db);
            var t0 = new DateTimeOffset(2026, 12, 31, 1, 0, 0, TimeSpan.Zero);
            await log.InsertAsync(new PolarAlignmentRecord(t0, t0.AddMinutes(4), 19.4, 1.6, 19.3, 1, "checked", FinalSigmaArcmin: 13.0), CancellationToken.None);
            await log.InsertAsync(new PolarAlignmentRecord(t0.AddMinutes(5), t0.AddMinutes(8), 4.5, 4.1, 2.0, 3, PolarAlignService.PrecisionOutcome,
                FinalSigmaArcmin: 0.1, PrecisionCount: 3, PrecisionSpreadArcmin: 0.05), CancellationToken.None);

            var latest = await log.GetLatestMeasuredAsync(t0.AddHours(-1), CancellationToken.None);

            Assert.That((latest?.FinalErrorArcmin, latest?.FinalSigmaArcmin), Is.EqualTo(((double?)4.5, (double?)0.1)));
        }

        [Test]
        public async Task The_polar_alignment_row_keeps_the_Polar_Aligners_move_count() {
            var log = new SqlitePolarAlignmentLog(db);
            var t0 = new DateTimeOffset(2026, 11, 16, 20, 0, 0, TimeSpan.Zero);
            await log.InsertAsync(new PolarAlignmentRecord(t0, t0.AddMinutes(4), 0.6, 0.4, 0.4, 9, "complete", AlignerMoves: 7), CancellationToken.None);

            var latest = await log.GetLatestMeasuredAsync(t0.AddHours(-1), CancellationToken.None);

            Assert.That(latest?.AlignerMoves, Is.EqualTo(7));
        }

        [Test]
        public async Task The_polar_alignment_row_keeps_its_final_sigma_and_a_row_without_one_reads_none() {
            var log = new SqlitePolarAlignmentLog(db);
            var t0 = new DateTimeOffset(2026, 11, 20, 20, 0, 0, TimeSpan.Zero);
            await log.InsertAsync(new PolarAlignmentRecord(t0, t0.AddMinutes(4), 0.2, 0.1, 0.1, 9, "complete", FinalSigmaArcmin: 1.1), CancellationToken.None);
            Assert.That((await log.GetLatestMeasuredAsync(t0.AddHours(-1), CancellationToken.None))?.FinalSigmaArcmin, Is.EqualTo(1.1));

            await log.InsertAsync(new PolarAlignmentRecord(t0.AddMinutes(5), t0.AddMinutes(9), 0.4, 0.3, 0.2, 3, "complete"), CancellationToken.None);
            Assert.That((await log.GetLatestMeasuredAsync(t0.AddHours(-1), CancellationToken.None))?.FinalSigmaArcmin, Is.Null);
        }

        // The column was named corrector_moves for one day on master (2026-11-16).
        [Test]
        public async Task A_database_with_the_columns_first_name_keeps_its_move_counts() {
            var log = new SqlitePolarAlignmentLog(db);
            var t0 = new DateTimeOffset(2026, 11, 16, 20, 0, 0, TimeSpan.Zero);
            await log.InsertAsync(new PolarAlignmentRecord(t0, t0.AddMinutes(4), 0.6, 0.4, 0.4, 9, "complete", AlignerMoves: 7), CancellationToken.None);
            await using (var conn = db.OpenConnection()) {
                await using var cmd = conn.CreateCommand();
                cmd.CommandText = "ALTER TABLE polar_alignments RENAME COLUMN aligner_moves TO corrector_moves;";
                await cmd.ExecuteNonQueryAsync();
            }

            await db.InitializeAsync(CancellationToken.None);

            Assert.That((await log.GetLatestMeasuredAsync(t0.AddHours(-1), CancellationToken.None))?.AlignerMoves, Is.EqualTo(7));
        }
    }
}
