#region "copyright"

/*
    Copyright (c) 2026 Open Astro and the OpenAstro Ara contributors

    This file is part of OpenAstro Ara (forked from N.I.N.A.).

    This Source Code Form is subject to the terms of the Mozilla Public
    License, v. 2.0. If a copy of the MPL was not distributed with this
    file, You can obtain one at http://mozilla.org/MPL/2.0/.
*/

#endregion "copyright"

using System;
using System.Globalization;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Server.Services;

/// <summary>One finished §45.13 polar-alignment routine. <c>Outcome</c> is
/// <c>complete</c> | <c>checked</c> | <c>aborted</c> | <c>failed</c> | <c>precision</c> (a repeat test: the errors are its
/// means, <c>FinalSigmaArcmin</c> the stated 1σ, <c>PrecisionSpreadArcmin</c> the measured spread of its
/// <c>PrecisionCount</c> measurements); error fields are null when the routine never reached the adjusting state (e.g. a
/// failed seed).</summary>
public sealed record PolarAlignmentRecord(
    DateTimeOffset StartedAt,
    DateTimeOffset EndedAt,
    double? FinalErrorArcmin,
    double? FinalAltErrorArcmin,
    double? FinalAzErrorArcmin,
    int Iterations,
    string Outcome,
    // #1971 — moves the Polar Aligner made in this run; 0 = the person turned the bolts.
    int AlignerMoves = 0,
    // #2072 — the 1σ of FinalErrorArcmin (the fit the readout rested on); null on an older row or with no readout.
    double? FinalSigmaArcmin = null,
    int? PrecisionCount = null,
    double? PrecisionSpreadArcmin = null);

/// <summary>§45.13 — append-only log of polar-alignment routines, one row per run.</summary>
public interface IPolarAlignmentLog {
    Task InsertAsync(PolarAlignmentRecord record, CancellationToken ct);

    /// <summary>#1311 — the newest routine that ended at or after <paramref name="since"/> with a
    /// measured error (complete, checked by the three-point stage, a repeat test, or stopped by the user once
    /// adjusting), or null.</summary>
    Task<PolarAlignmentRecord?> GetLatestMeasuredAsync(DateTimeOffset since, CancellationToken ct);

    /// <summary>The newest repeat test (outcome <c>precision</c>), of any session; null when none was stored.</summary>
    Task<PolarAlignmentRecord?> GetLatestPrecisionAsync(CancellationToken ct) => Task.FromResult<PolarAlignmentRecord?>(null);
}

/// <summary>SQLite-backed <see cref="IPolarAlignmentLog"/> over the <c>polar_alignments</c> table.</summary>
public sealed class SqlitePolarAlignmentLog : IPolarAlignmentLog {
    private readonly IAraDatabase _db;

    public SqlitePolarAlignmentLog(IAraDatabase db) => _db = db;

    public async Task InsertAsync(PolarAlignmentRecord record, CancellationToken ct) {
        ArgumentNullException.ThrowIfNull(record);
        await using var conn = _db.OpenConnection();
        await using var cmd = conn.CreateCommand();
        cmd.CommandText = """
            INSERT INTO polar_alignments
                (id, session_id, started_at, ended_at, final_error_arcmin,
                 final_alt_error_arcmin, final_az_error_arcmin, iterations, outcome, notes, aligner_moves, final_sigma_arcmin,
                 precision_count, precision_spread_arcmin)
            VALUES ($id, NULL, $started, $ended, $err, $alt, $az, $iterations, $outcome, NULL, $moves, $sigma, $pcount, $pspread);
            """;
        cmd.Parameters.AddWithValue("$id", Guid.NewGuid().ToString());
        cmd.Parameters.AddWithValue("$started", record.StartedAt.UtcDateTime.ToString("O"));
        cmd.Parameters.AddWithValue("$ended", record.EndedAt.UtcDateTime.ToString("O"));
        cmd.Parameters.AddWithValue("$err", ToDb(record.FinalErrorArcmin));
        cmd.Parameters.AddWithValue("$alt", ToDb(record.FinalAltErrorArcmin));
        cmd.Parameters.AddWithValue("$az", ToDb(record.FinalAzErrorArcmin));
        cmd.Parameters.AddWithValue("$iterations", record.Iterations);
        cmd.Parameters.AddWithValue("$outcome", record.Outcome);
        cmd.Parameters.AddWithValue("$moves", record.AlignerMoves);
        cmd.Parameters.AddWithValue("$sigma", ToDb(record.FinalSigmaArcmin));
        cmd.Parameters.AddWithValue("$pcount", record.PrecisionCount.HasValue ? record.PrecisionCount.Value : DBNull.Value);
        cmd.Parameters.AddWithValue("$pspread", ToDb(record.PrecisionSpreadArcmin));
        await cmd.ExecuteNonQueryAsync(ct);
    }

    public async Task<PolarAlignmentRecord?> GetLatestPrecisionAsync(CancellationToken ct) {
        await using var conn = _db.OpenConnection();
        await using var cmd = conn.CreateCommand();
        cmd.CommandText = """
            SELECT started_at, ended_at, final_error_arcmin, final_alt_error_arcmin, final_az_error_arcmin,
                   iterations, outcome, aligner_moves, final_sigma_arcmin, precision_count, precision_spread_arcmin
            FROM polar_alignments
            WHERE outcome = 'precision' AND final_error_arcmin IS NOT NULL
            ORDER BY ended_at DESC
            LIMIT 1;
            """;
        await using var reader = await cmd.ExecuteReaderAsync(ct);
        if (!await reader.ReadAsync(ct)) {
            return null;
        }
        return new PolarAlignmentRecord(
            ParseIso(reader.GetString(0)),
            ParseIso(reader.GetString(1)),
            reader.GetDouble(2),
            await reader.IsDBNullAsync(3, ct) ? null : reader.GetDouble(3),
            await reader.IsDBNullAsync(4, ct) ? null : reader.GetDouble(4),
            reader.GetInt32(5),
            reader.GetString(6),
            await reader.IsDBNullAsync(7, ct) ? 0 : reader.GetInt32(7),
            await reader.IsDBNullAsync(8, ct) ? null : reader.GetDouble(8),
            await reader.IsDBNullAsync(9, ct) ? null : reader.GetInt32(9),
            await reader.IsDBNullAsync(10, ct) ? null : reader.GetDouble(10));
    }

    public async Task<PolarAlignmentRecord?> GetLatestMeasuredAsync(DateTimeOffset since, CancellationToken ct) {
        await using var conn = _db.OpenConnection();
        await using var cmd = conn.CreateCommand();
        cmd.CommandText = """
            SELECT started_at, ended_at, final_error_arcmin, final_alt_error_arcmin, final_az_error_arcmin,
                   iterations, outcome, aligner_moves, final_sigma_arcmin
            FROM polar_alignments
            WHERE final_error_arcmin IS NOT NULL AND outcome IN ('complete', 'aborted', 'checked', 'precision') AND ended_at >= $since
            ORDER BY ended_at DESC
            LIMIT 1;
            """;
        cmd.Parameters.AddWithValue("$since", since.UtcDateTime.ToString("O", CultureInfo.InvariantCulture));
        await using var reader = await cmd.ExecuteReaderAsync(ct);
        if (!await reader.ReadAsync(ct)) {
            return null;
        }
        return new PolarAlignmentRecord(
            ParseIso(reader.GetString(0)),
            ParseIso(reader.GetString(1)),
            reader.GetDouble(2),
            await reader.IsDBNullAsync(3, ct) ? null : reader.GetDouble(3),
            await reader.IsDBNullAsync(4, ct) ? null : reader.GetDouble(4),
            reader.GetInt32(5),
            reader.GetString(6),
            await reader.IsDBNullAsync(7, ct) ? 0 : reader.GetInt32(7),
            await reader.IsDBNullAsync(8, ct) ? null : reader.GetDouble(8));
    }

    private static DateTimeOffset ParseIso(string value) =>
        DateTimeOffset.Parse(value, CultureInfo.InvariantCulture, DateTimeStyles.AssumeUniversal | DateTimeStyles.AdjustToUniversal);

    private static object ToDb(double? value) => value.HasValue ? value.Value : DBNull.Value;
}
