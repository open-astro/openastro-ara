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
using Microsoft.Extensions.Logging;
using Microsoft.Extensions.Logging.Abstractions;
using OpenAstroAra.Server.Contracts;
using OpenAstroAra.Server.Contracts.WsEvents;
using System.Collections.Concurrent;
using System.Text.Json;

namespace OpenAstroAra.Server.Services;

/// <summary>
/// §28-backed <see cref="IFrameRepository"/>. Read path queries SQLite;
/// the mutating Bulk* operations still return placeholder
/// <c>Accepted</c> responses — a follow-up sub-PR makes them actually
/// mutate rows. Preview + thumbnail still return the 1×1 PNG placeholder
/// until §65 stretch pipeline lands. <c>OpenDownloadAsync</c> returns
/// null until §72 FITS storage lands.
///
/// Seeding: on first init, if the <c>frames</c> table is empty, three
/// fixture rows are inserted with the same Guids the placeholder repo
/// used so existing CI smoke gate probes + UI manual testing continue
/// to find the sample session + sample frames.
/// </summary>
public sealed partial class SqliteFrameRepository : IFrameRepository {
    private static readonly Guid SampleSessionId =
        Guid.Parse("11111111-1111-1111-1111-111111111111");

    private static readonly Guid[] SampleFrameIds = new[] {
        Guid.Parse("22222222-2222-2222-2222-222222222221"),
        Guid.Parse("22222222-2222-2222-2222-222222222222"),
        Guid.Parse("22222222-2222-2222-2222-222222222223"),
    };

    // 1×1 JPEG, used until §65 stretch pipeline produces real previews.
    private const string PlaceholderJpegBase64 =
        "/9j/4AAQSkZJRgABAQAASABIAAD/2wBDAAgGBgcGBQgHBwcJCQgKDBQNDAsLDBkSEw8UHRofHh0a" +
        "HBwgJC4nICIsIxwcKDcpLDAxNDQ0Hyc5PTgyPC4zNDL/2wBDAQkJCQwLDBgNDRgyIRwhMjIyMjIy" +
        "MjIyMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjL/wAARCABAAEADASIA" +
        "AhEBAxEB/8QAFQABAQAAAAAAAAAAAAAAAAAAAAr/xAAUEAEAAAAAAAAAAAAAAAAAAAAA/8QAFAEB" +
        "AAAAAAAAAAAAAAAAAAAAAP/EABQRAQAAAAAAAAAAAAAAAAAAAAD/2gAMAwEAAhEDEQA/AKgAAAAA" +
        "AAAAA//Z";

    private static readonly byte[] PlaceholderJpegBytes =
        Convert.FromBase64String(PlaceholderJpegBase64);

    private readonly IAraDatabase _db;
    private readonly IProfileStore _profile;
    private readonly IWsBroadcaster? _ws;
    private readonly ILogger<SqliteFrameRepository> _logger;

    private readonly Func<IEnumerable<string>> _captureRoots;

    // #2077 — the refused paths already warned about in this process. A stale row (catalogued under an
    // earlier save directory) is refused on every gallery view; it warns once and repeats go to Debug.
    private readonly ConcurrentDictionary<(string FilePath, string Reason), byte> _refusalsNoted = new();

    /// <summary>#2077 — how many distinct refused paths are remembered, so memory stays bounded. A moved
    /// save directory strands every frame written under it (a season of captures, not two rows), so
    /// the cap is generous. Internal and settable so tests can lower it.</summary>
    internal int RefusalsNotedCap { get; set; } = 4096;

    /// <summary>#2077 — past <see cref="RefusalsNotedCap"/>, a refusal warns at most once per this
    /// interval and the rest go to Debug. Warning on every refusal there would bring the per-view
    /// flood back for a catalogue with more stale rows than the cap. Internal and settable for tests.</summary>
    internal TimeSpan RefusalsPastCapWarnInterval { get; set; } = TimeSpan.FromMinutes(1);

    // Environment.TickCount64 (ms) at or after which the next past-cap refusal may warn.
    private long _nextPastCapWarnMs = long.MinValue;

    public SqliteFrameRepository(IAraDatabase db, IProfileStore profile, IWsBroadcaster? ws = null, ILogger<SqliteFrameRepository>? logger = null,
            Func<IEnumerable<string>>? captureRoots = null) {
        _db = db;
        _profile = profile;
        _ws = ws;
        _logger = logger ?? NullLogger<SqliteFrameRepository>.Instance;
        // #1194 — default: the profile's save directory (read live) and the §29 store mount. Program.cs
        // adds the profile-dir fallback CameraService writes to when the save directory is unavailable.
        _captureRoots = captureRoots ?? (() => new[] { _profile.GetStorageSettings().SaveDirectory, StoreMountProbe.MountPoint });
    }

    /// <summary>
    /// #1194 — a catalogued <c>file_path</c> is trusted only when it sits under one of the capture
    /// roots the daemon itself writes to. Every read, download, export and delete goes through here,
    /// so a corrupted or tampered row cannot make the daemon serve or delete an arbitrary file.
    /// Returns the normalized path (symlinks on the file itself resolved and re-checked) or null,
    /// which callers treat exactly like a missing file. Non-existent files are null too, so the
    /// old <c>IsNullOrEmpty || !File.Exists</c> checks collapse into this one call.
    /// </summary>
    internal string? ConfinedExistingPath(string? filePath) => ConfinedPath(filePath, mustExist: true);

    /// <summary>Whether a download of this catalogued path would succeed: the same confinement the
    /// download endpoint applies, for callers that hand frames out (the backup stream's queue). Quiet:
    /// a queue asked every 15 s must not write the "Frame file refused" warning per poll; the caller
    /// says once what it left out.</summary>
    public bool IsServableFile(string? filePath) => ConfinedPath(filePath, mustExist: true, log: false) is not null;

    /// <summary>The confinement check alone (<paramref name="mustExist"/> false): a FITS the user
    /// already removed by hand still has sidecars (previews, thumbnail, histogram cache) beside it
    /// that a delete-from-disk must sweep, so the delete path confines the catalogued path but does
    /// not require the FITS itself to be present. A missing file cannot be a symlink, so the
    /// link check is skipped for it.</summary>
    internal string? ConfinedPath(string? filePath, bool mustExist, bool log = true) {
        if (string.IsNullOrWhiteSpace(filePath)) {
            return null;
        }
        string full;
        try {
            full = Path.GetFullPath(filePath);
        } catch (Exception ex) when (ex is ArgumentException or NotSupportedException or PathTooLongException) {
            if (log) { NoteRefused(filePath, "not a valid path"); }
            return null;
        }
        if (!IsUnderCaptureRoot(full)) {
            if (log) { NoteRefused(filePath, "outside the capture roots"); }
            return null;
        }
        if (!File.Exists(full)) {
            return mustExist ? null : full;
        }
        try {
            // A symlink planted inside a root must not reach outside it either.
            if (File.ResolveLinkTarget(full, returnFinalTarget: true) is { } target && !IsUnderCaptureRoot(target.FullName)) {
                if (log) { NoteRefused(filePath, "a link that leaves the capture roots"); }
                return null;
            }
        } catch (IOException) {
            // Broken link / vanished mid-check: treat as missing.
            return null;
        } catch (UnauthorizedAccessException) {
            return null;
        }
        return full;
    }

    private bool IsUnderCaptureRoot(string fullPath) {
        IEnumerable<string> roots;
        try {
            roots = _captureRoots();
        } catch (Exception ex) when (ex is InvalidOperationException or IOException) {
            return false;
        }
        // Roots are compared as configured, not resolved: a save directory that is itself a symlink
        // (~/Pictures → an external disk) matches rows written through that same path, which is how
        // CameraService writes them. A row holding the resolved target instead would be refused;
        // the daemon never writes such a row, so that stays a documented edge rather than a second
        // resolution pass on every read.
        var sep = Path.DirectorySeparatorChar;
        foreach (var root in roots) {
            if (string.IsNullOrWhiteSpace(root)) {
                continue;
            }
            string fullRoot;
            try {
                fullRoot = Path.GetFullPath(root).TrimEnd(sep, Path.AltDirectorySeparatorChar) + sep;
            } catch (Exception ex) when (ex is ArgumentException or NotSupportedException or PathTooLongException) {
                continue;
            }
            if (fullPath.StartsWith(fullRoot, PathComparison)) {
                return true;
            }
        }
        return false;
    }

    // Linux stores are case-sensitive; macOS/Windows dev boxes are not. Compare the way the OS does.
    private static readonly StringComparison PathComparison =
        OperatingSystem.IsLinux() ? StringComparison.Ordinal : StringComparison.OrdinalIgnoreCase;

    /// <summary>#2077 — the first refusal of a path warns; repeats of it log at Debug, so one stale row
    /// does not write a warning on every thumbnail, preview and histogram request. Past
    /// <see cref="RefusalsNotedCap"/> distinct paths nothing more is recorded, and a refusal warns at
    /// most once per <see cref="RefusalsPastCapWarnInterval"/> (the rest at Debug), so the log stays
    /// bounded however many stale rows the catalogue holds.</summary>
    private void NoteRefused(string filePath, string reason) {
        var key = (filePath, reason);
        if (_refusalsNoted.ContainsKey(key)) {
            LogPathRefusedAgain(filePath, reason);
            return;
        }
        if (_refusalsNoted.Count < RefusalsNotedCap) {
            if (_refusalsNoted.TryAdd(key, 0)) {
                LogPathRefused(filePath, reason);
            } else {
                // Another request recorded the same path first and has warned for it.
                LogPathRefusedAgain(filePath, reason);
            }
            return;
        }
        var now = Environment.TickCount64;
        var next = Interlocked.Read(ref _nextPastCapWarnMs);
        if (now >= next && Interlocked.CompareExchange(ref _nextPastCapWarnMs,
                now + (long)RefusalsPastCapWarnInterval.TotalMilliseconds, next) == next) {
            LogPathRefusedPastCap(filePath, reason, RefusalsNotedCap);
        } else {
            LogPathRefusedQuietly(filePath, reason);
        }
    }

    [LoggerMessage(Level = LogLevel.Warning, Message = "Frame file refused: catalogued path '{FilePath}' is {Reason}; serving/deleting it was skipped (#1194). A frame catalogued under an earlier save directory stays refused; repeats of this path are logged at Debug")]
    private partial void LogPathRefused(string filePath, string reason);

    [LoggerMessage(Level = LogLevel.Debug, Message = "Frame file refused again: catalogued path '{FilePath}' is {Reason} (#1194)")]
    private partial void LogPathRefusedAgain(string filePath, string reason);

    [LoggerMessage(Level = LogLevel.Warning, Message = "Frame file refused: catalogued path '{FilePath}' is {Reason}; serving/deleting it was skipped (#1194). More than {Cap} distinct paths have been refused, so further refusals are logged at Debug and this warning repeats at most once a minute")]
    private partial void LogPathRefusedPastCap(string filePath, string reason, int cap);

    [LoggerMessage(Level = LogLevel.Debug, Message = "Frame file refused (warning rate-limited): catalogued path '{FilePath}' is {Reason} (#1194)")]
    private partial void LogPathRefusedQuietly(string filePath, string reason);

    /// <summary>
    /// Populate the catalog with fixture rows if the frames table is
    /// empty. Idempotent — re-running on a populated catalog is a no-op.
    /// Called from Program.cs after IAraDatabase.InitializeAsync.
    /// </summary>
    public async Task EnsureSeededAsync(CancellationToken ct) {
        await using var conn = _db.OpenConnection();
        await using var checkCmd = conn.CreateCommand();
        checkCmd.CommandText = "SELECT COUNT(*) FROM frames;";
        var count = (long)(await checkCmd.ExecuteScalarAsync(ct) ?? 0L);
        if (count > 0) return;

        // Sample session first so the frames' FK constraint is satisfied.
        await using (var sessionCmd = conn.CreateCommand()) {
            sessionCmd.CommandText = """
                INSERT OR IGNORE INTO sessions
                    (id, profile_id, sequence_json, started_at, ended_at,
                     recovery_needed, last_completed_instruction_id,
                     current_target_id, frame_count)
                VALUES
                    ($id, NULL, NULL, $started, $ended, 0, NULL, NULL, 0); -- InsertFrameAsync bumps it to 3
                """;
            sessionCmd.Parameters.AddWithValue("$id", SampleSessionId.ToString());
            sessionCmd.Parameters.AddWithValue("$started",
                new DateTimeOffset(2026, 5, 30, 3, 0, 0, TimeSpan.Zero).ToString("O"));
            sessionCmd.Parameters.AddWithValue("$ended",
                new DateTimeOffset(2026, 5, 30, 4, 30, 0, TimeSpan.Zero).ToString("O"));
            await sessionCmd.ExecuteNonQueryAsync(ct);
        }

        // Three fixture frames: two Lights + one Dark, all in the sample
        // session. Same Guids the prior placeholder used so existing CI
        // smoke probes + WILMA manual tests find the same fixtures.
        var qualityScore = new QualityScoreBreakdownDto(
            Composite: 0.87,
            HfrComponent: 0.92,
            StarCountComponent: 0.84,
            EccentricityComponent: 0.78,
            GuidingRmsComponent: 0.88,
            SnrComponent: 0.91,
            Explanation: "Good seeing + low RMS; HFR comfortably under target.");
        var qualityJson = JsonSerializer.Serialize(
            qualityScore, AraJsonSerializerContext.Default.QualityScoreBreakdownDto);

        await InsertFrameAsync(conn, new FrameDto(
            Id: SampleFrameIds[0],
            SessionId: SampleSessionId,
            TargetName: "M31",
            FrameType: FrameType.Light,
            FilterName: "L",
            ExposureSeconds: 180,
            Gain: 100,
            Offset: 50,
            TemperatureC: -10.0,
            CapturedUtc: new DateTimeOffset(2026, 5, 30, 3, 14, 0, TimeSpan.Zero),
            FilePath: "/media/openastroara/M31/2026-05-30/light_180s_L_001.fits",
            FileSizeBytes: 33_554_432,
            Width: 4144, Height: 2822, BitDepth: 16,
            Hfr: 1.85, StarCount: 412, Eccentricity: 0.32,
            GuidingRmsArcsec: 0.74, SnrEstimate: 45.2,
            QualityScore: qualityScore,
            Rating: 4,
            Tags: SampleTags),
            ct);

        await InsertFrameAsync(conn, new FrameDto(
            Id: SampleFrameIds[1],
            SessionId: SampleSessionId,
            TargetName: "M31",
            FrameType: FrameType.Light,
            FilterName: "R",
            ExposureSeconds: 180,
            Gain: 100,
            Offset: 50,
            TemperatureC: -10.0,
            CapturedUtc: new DateTimeOffset(2026, 5, 30, 3, 17, 30, TimeSpan.Zero),
            FilePath: "/media/openastroara/M31/2026-05-30/light_180s_R_002.fits",
            FileSizeBytes: 33_554_432,
            Width: 4144, Height: 2822, BitDepth: 16,
            Hfr: 2.10, StarCount: 388, Eccentricity: 0.41,
            GuidingRmsArcsec: 0.82, SnrEstimate: 38.5,
            QualityScore: null,
            Rating: 3,
            Tags: Array.Empty<string>()),
            ct);

        await InsertFrameAsync(conn, new FrameDto(
            Id: SampleFrameIds[2],
            SessionId: SampleSessionId,
            TargetName: "Dark library",
            FrameType: FrameType.Dark,
            FilterName: null,
            ExposureSeconds: 180,
            Gain: 100,
            Offset: 50,
            TemperatureC: -10.0,
            CapturedUtc: new DateTimeOffset(2026, 5, 30, 4, 0, 0, TimeSpan.Zero),
            FilePath: "/media/openastroara/darks/2026-05/dark_180s_001.fits",
            FileSizeBytes: 33_554_432,
            Width: 4144, Height: 2822, BitDepth: 16,
            Hfr: null, StarCount: null, Eccentricity: null,
            GuidingRmsArcsec: null, SnrEstimate: null,
            QualityScore: null,
            Rating: 0,
            Tags: Array.Empty<string>()),
            ct);

        LogSeededFrames();
    }

    /// <summary>
    /// Remove the fixture session + frames if a PREVIOUS build left them
    /// behind. Builds before #923 ran <see cref="EnsureSeededAsync"/>
    /// unconditionally, so every real install seeded the demo M31 session
    /// into the user's own catalog — Stats then reported a night they never
    /// had. Deletion matches ONLY the fixed sentinel GUIDs the seeder mints
    /// (real frames carry random v4 ids), so real data can never match.
    /// Idempotent and single-digit-ms; runs on every boot where sample
    /// seeding is disabled.
    /// </summary>
    public async Task ScrubSampleDataAsync(CancellationToken ct) {
        await using var conn = _db.OpenConnection();
        await using var frames = conn.CreateCommand();
        frames.CommandText =
            "DELETE FROM frames WHERE id IN ($f1, $f2, $f3) AND session_id = $sid;";
        frames.Parameters.AddWithValue("$f1", SampleFrameIds[0].ToString());
        frames.Parameters.AddWithValue("$f2", SampleFrameIds[1].ToString());
        frames.Parameters.AddWithValue("$f3", SampleFrameIds[2].ToString());
        frames.Parameters.AddWithValue("$sid", SampleSessionId.ToString());
        var removed = await frames.ExecuteNonQueryAsync(ct).ConfigureAwait(false);

        // The FK points frames → sessions, so the session goes second — and
        // only once it owns no frames at all (a user could conceivably have
        // moved real frames into the demo session via bulk-move; leave it
        // alone in that case rather than orphan them).
        await using var session = conn.CreateCommand();
        session.CommandText = """
            DELETE FROM sessions WHERE id = $sid
              AND NOT EXISTS (SELECT 1 FROM frames WHERE session_id = $sid);
            """;
        session.Parameters.AddWithValue("$sid", SampleSessionId.ToString());
        removed += await session.ExecuteNonQueryAsync(ct).ConfigureAwait(false);
        if (removed > 0) LogScrubbedSampleData(removed);
    }

    /// <inheritdoc />
    public async Task InsertAsync(FrameDto frame, CancellationToken ct) {
        ArgumentNullException.ThrowIfNull(frame);
        await using var conn = _db.OpenConnection();
        await InsertFrameAsync(conn, frame, ct).ConfigureAwait(false);
        await PublishFrameCompleteAsync(frame, ct).ConfigureAwait(false);
    }

    /// <inheritdoc />
    public Task UpdateAnalysisAsync(Guid frameId, double hfr, int starCount, CancellationToken ct) =>
        UpdateAnalysisAsync(frameId, hfr, starCount, eccentricity: null, ct);

    /// <inheritdoc />
    public async Task UpdateAnalysisAsync(Guid frameId, double hfr, int starCount, double? eccentricity, CancellationToken ct) {
        await using var conn = _db.OpenConnection();
        var cmd = conn.CreateCommand();
        // #1264 — eccentricity is written only when measured; a null keeps whatever the row holds.
        cmd.CommandText = "UPDATE frames SET hfr = $hfr, star_count = $star_count, eccentricity = COALESCE($ecc, eccentricity) WHERE id = $id";
        cmd.Parameters.AddWithValue("$hfr", hfr);
        cmd.Parameters.AddWithValue("$star_count", starCount);
        cmd.Parameters.AddWithValue("$ecc", eccentricity is double e && !double.IsNaN(e) ? e : DBNull.Value);
        cmd.Parameters.AddWithValue("$id", frameId.ToString("D"));
        var updated = await cmd.ExecuteNonQueryAsync(ct).ConfigureAwait(false);
        if (updated == 0) {
            // The frame vanished between capture and analysis (user delete) — nothing to report.
            return;
        }
        await PublishFrameAnalyzedAsync(frameId, hfr, starCount, ct).ConfigureAwait(false);
    }

    /// <inheritdoc />
    public async Task UpdateStarClippingAsync(Guid frameId, int starCount, int clippedStars, CancellationToken ct) {
        await using var conn = _db.OpenConnection();
        var cmd = conn.CreateCommand();
        cmd.CommandText = "UPDATE frames SET star_count = $star_count, clipped_stars = $clipped WHERE id = $id";
        cmd.Parameters.AddWithValue("$star_count", starCount);
        cmd.Parameters.AddWithValue("$clipped", clippedStars);
        cmd.Parameters.AddWithValue("$id", frameId.ToString("D"));
        await cmd.ExecuteNonQueryAsync(ct).ConfigureAwait(false);
    }

    /// <inheritdoc />
    public async Task UpdateFrameGuidingAsync(Guid frameId, GuidingFrameStats? guiding, bool? startedUnsettled, double? skyNorthImageDeg, CancellationToken ct) {
        await using var conn = _db.OpenConnection();
        var cmd = conn.CreateCommand();
        cmd.CommandText = """
            UPDATE frames SET guiding_rms_arcsec = $total, guiding_rms_ra_arcsec = $ra, guiding_rms_dec_arcsec = $dec,
                guiding_peak_arcsec = $peak, guiding_started_unsettled = $unsettled, sky_north_image_deg = $north
            WHERE id = $id
            """;
        cmd.Parameters.AddWithValue("$total", DbValue(guiding?.TotalRmsArcsec));
        cmd.Parameters.AddWithValue("$ra", DbValue(guiding?.RaRmsArcsec));
        cmd.Parameters.AddWithValue("$dec", DbValue(guiding?.DecRmsArcsec));
        cmd.Parameters.AddWithValue("$peak", DbValue(guiding?.PeakArcsec));
        cmd.Parameters.AddWithValue("$unsettled", startedUnsettled is bool u ? (u ? 1 : 0) : DBNull.Value);
        cmd.Parameters.AddWithValue("$north", DbValue(skyNorthImageDeg));
        cmd.Parameters.AddWithValue("$id", frameId.ToString("D"));
        await cmd.ExecuteNonQueryAsync(ct).ConfigureAwait(false);
    }

    /// <inheritdoc />
    public async Task UpdateStarElongationAsync(Guid frameId, double elongationAngleDeg, CancellationToken ct) {
        if (!double.IsFinite(elongationAngleDeg)) {
            return;
        }
        await using var conn = _db.OpenConnection();
        var cmd = conn.CreateCommand();
        cmd.CommandText = "UPDATE frames SET star_elongation_deg = $deg WHERE id = $id";
        cmd.Parameters.AddWithValue("$deg", elongationAngleDeg);
        cmd.Parameters.AddWithValue("$id", frameId.ToString("D"));
        await cmd.ExecuteNonQueryAsync(ct).ConfigureAwait(false);
    }

    /// <inheritdoc />
    public async Task<IReadOnlyList<FrameGuidingRow>> ListLightGuidingAsync(DateTimeOffset fromUtc, DateTimeOffset toUtc, Guid? sessionId, CancellationToken ct) {
        await using var conn = _db.OpenConnection();
        await using var cmd = conn.CreateCommand();
        cmd.CommandText = """
            SELECT id, session_id, captured_utc, target_name, guiding_rms_ra_arcsec, guiding_rms_dec_arcsec,
                   guiding_rms_arcsec, guiding_peak_arcsec, guiding_started_unsettled, eccentricity,
                   star_elongation_deg, sky_north_image_deg
            FROM frames
            WHERE frame_type = 'light' AND captured_utc >= $from AND captured_utc <= $to
              AND ($session IS NULL OR session_id = $session)
            ORDER BY captured_utc ASC;
            """;
        // captured_utc is stored as round-trip ISO-8601 with its offset; Ara writes UTC, so text order is time order.
        cmd.Parameters.AddWithValue("$from", fromUtc.ToUniversalTime().ToString("O", System.Globalization.CultureInfo.InvariantCulture));
        cmd.Parameters.AddWithValue("$to", toUtc.ToUniversalTime().ToString("O", System.Globalization.CultureInfo.InvariantCulture));
        cmd.Parameters.AddWithValue("$session", sessionId is Guid sid ? sid.ToString() : DBNull.Value);
        var rows = new List<FrameGuidingRow>();
        await using var reader = await cmd.ExecuteReaderAsync(ct).ConfigureAwait(false);
        while (await reader.ReadAsync(ct).ConfigureAwait(false)) {
            var d = new double?[12];
            foreach (var i in new[] { 4, 5, 6, 7, 9, 10, 11 }) {
                d[i] = await reader.IsDBNullAsync(i, ct).ConfigureAwait(false) ? null : reader.GetDouble(i);
            }
            bool? unsettled = await reader.IsDBNullAsync(8, ct).ConfigureAwait(false) ? null : reader.GetInt32(8) != 0;
            rows.Add(new FrameGuidingRow(
                Id: Guid.Parse(reader.GetString(0)),
                SessionId: Guid.Parse(reader.GetString(1)),
                CapturedUtc: DateTimeOffset.Parse(reader.GetString(2), System.Globalization.CultureInfo.InvariantCulture),
                TargetName: reader.GetString(3),
                RaRmsArcsec: d[4],
                DecRmsArcsec: d[5],
                TotalRmsArcsec: d[6],
                PeakArcsec: d[7],
                StartedUnsettled: unsettled,
                Eccentricity: d[9],
                ElongationAngleDeg: d[10],
                SkyNorthImageDeg: d[11]));
        }
        return rows;
    }

    // §59.5 frame.analyzed — the post-capture star analysis landed; live listeners (library
    // strips showing the HFR badge) refresh the row without polling.
    private async Task PublishFrameAnalyzedAsync(Guid frameId, double hfr, int starCount, CancellationToken ct) {
        if (_ws is null) return;
        try {
            // Rounded through its text: Math.Round gives another last digit on some ties, and the wire keeps the old one.
            var invariant = System.Globalization.CultureInfo.InvariantCulture;
            var rounded = double.Parse(hfr.ToString("0.####", invariant), invariant);
            var payload = new FrameAnalyzedPayload(frameId.ToString(), rounded, starCount);
            await _ws.PublishAsync(WsEventCatalog.FrameAnalyzed,
                JsonSerializer.SerializeToElement(payload, AraJsonSerializerContext.Default.FrameAnalyzedPayload), ct).ConfigureAwait(false);
        } catch (Exception ex) when (ex is not OperationCanceledException) {
            LogFrameEventFailed(ex);
        }
    }

    // §60.9 frame.complete — catalogued in WsEventCatalog since Phase 7 but
    // never emitted until the WS-refresh slice: every frame landing through
    // the capture path (this method; the §28.8 rescan emits recovered_orphan
    // separately) notifies live listeners (WILMA calibration coverage,
    // library strips) so they refresh without polling.
    private async Task PublishFrameCompleteAsync(FrameDto frame, CancellationToken ct) {
        if (_ws is null) return;
        try {
            var payload = new FrameCompletePayload(frame.Id.ToString(), frame.SessionId.ToString(), frame.FrameType.ToString().ToLowerInvariant(), frame.FilterName);
            await _ws.PublishAsync(WsEventCatalog.FrameComplete,
                JsonSerializer.SerializeToElement(payload, AraJsonSerializerContext.Default.FrameCompletePayload), ct).ConfigureAwait(false);
        } catch (Exception ex) when (ex is not OperationCanceledException) {
            // Broadcasting is best-effort — a WS hiccup must not fail the catalog insert.
            LogFrameEventFailed(ex);
        }
    }

    [LoggerMessage(Level = LogLevel.Warning, Message = "frame.complete broadcast failed")]
    private partial void LogFrameEventFailed(Exception ex);

    // Lazily-created "manual capture" session for REST-initiated exposures. All callers share ONE
    // creation task, so no caller can observe the id before the INSERT committed (the sessions FK
    // on frames is enforced — PRAGMA foreign_keys=ON). A failed creation resets so the next call
    // retries.
    private Task<Guid>? _manualSessionTask;
    private readonly object _manualSessionGate = new();

    /// <inheritdoc />
    public Task<Guid> EnsureManualCaptureSessionAsync(CancellationToken ct) {
        Task<Guid> task;
        lock (_manualSessionGate) {
            _manualSessionTask ??= CreateManualCaptureSessionAsync();
            task = _manualSessionTask;
        }
        // Honor the caller's token for the WAIT (the shared creation itself is not cancellable —
        // a second caller must not have its session yanked by the first caller's timeout).
        return task.WaitAsync(ct);
    }

    /// <inheritdoc />
    public async Task<Guid> CreateRunSessionAsync(CancellationToken ct) {
        var sid = Guid.NewGuid();
        await using var conn = _db.OpenConnection();
        await using var cmd = conn.CreateCommand();
        cmd.CommandText = """
            INSERT INTO sessions
                (id, profile_id, sequence_json, started_at, ended_at,
                 recovery_needed, last_completed_instruction_id,
                 current_target_id, frame_count)
            VALUES
                ($id, NULL, NULL, $now, NULL, 0, NULL, NULL, 0);
            """;
        cmd.Parameters.AddWithValue("$id", sid.ToString());
        cmd.Parameters.AddWithValue("$now", DateTimeOffset.UtcNow.ToString("O"));
        await cmd.ExecuteNonQueryAsync(ct).ConfigureAwait(false);
        return sid;
    }

    /// <inheritdoc />
    public async Task EndSessionAsync(Guid sessionId, CancellationToken ct) {
        await using var conn = _db.OpenConnection();
        await using var cmd = conn.CreateCommand();
        // ended_at IS NULL keeps this idempotent — a retry can't move the end time.
        cmd.CommandText = "UPDATE sessions SET ended_at = $now WHERE id = $id AND ended_at IS NULL;";
        cmd.Parameters.AddWithValue("$id", sessionId.ToString());
        cmd.Parameters.AddWithValue("$now", DateTimeOffset.UtcNow.ToString("O"));
        await cmd.ExecuteNonQueryAsync(ct).ConfigureAwait(false);
    }

    private async Task<Guid> CreateManualCaptureSessionAsync() {
        try {
            var sid = Guid.NewGuid();
            await using var conn = _db.OpenConnection();
            await using var cmd = conn.CreateCommand();
            cmd.CommandText = """
                INSERT INTO sessions
                    (id, profile_id, sequence_json, started_at, ended_at,
                     recovery_needed, last_completed_instruction_id,
                     current_target_id, frame_count)
                VALUES
                    ($id, NULL, NULL, $now, NULL, 0, NULL, NULL, 0);
                """;
            cmd.Parameters.AddWithValue("$id", sid.ToString());
            cmd.Parameters.AddWithValue("$now", DateTimeOffset.UtcNow.ToString("O"));
            await cmd.ExecuteNonQueryAsync(CancellationToken.None).ConfigureAwait(false);
            return sid;
        } catch {
            lock (_manualSessionGate) {
                _manualSessionTask = null; // retry on the next call
            }
            throw;
        }
    }

    private static async Task InsertFrameAsync(SqliteConnection conn, FrameDto f, CancellationToken ct) {
        await using var cmd = conn.CreateCommand();
        cmd.CommandText = """
            INSERT INTO frames
                (id, session_id, target_name, frame_type, filter_name,
                 exposure_seconds, gain, "offset", temperature_c, captured_utc,
                 file_path, file_size_bytes, width, height, bit_depth,
                 hfr, star_count, eccentricity, guiding_rms_arcsec, snr_estimate,
                 quality_score_json, rating, tags_json, focuser_position,
                 background_adu, median_adu, bin, rotator_mechanical_deg, cooler_setpoint_c,
                 ra_deg, dec_deg, pixel_scale_arcsec, captured_by_ara, updated_utc, pointing_probed_utc,
                 camera_name, camera_id)
            VALUES
                ($id, $session_id, $target_name, $frame_type, $filter_name,
                 $exposure_seconds, $gain, $offset, $temperature_c, $captured_utc,
                 $file_path, $file_size_bytes, $width, $height, $bit_depth,
                 $hfr, $star_count, $eccentricity, $guiding_rms_arcsec, $snr_estimate,
                 $quality_score_json, $rating, $tags_json, $focuser_position,
                 $background_adu, $median_adu, $bin, $rotator_mechanical_deg, $cooler_setpoint_c,
                 $ra_deg, $dec_deg, $pixel_scale_arcsec, $captured_by_ara, $updated_utc, $probed_utc,
                 $camera_name, $camera_id);
            """;
        cmd.Parameters.AddWithValue("$id", f.Id.ToString());
        cmd.Parameters.AddWithValue("$session_id", f.SessionId.ToString());
        cmd.Parameters.AddWithValue("$target_name", f.TargetName);
        cmd.Parameters.AddWithValue("$frame_type", FrameTypeToString(f.FrameType));
        cmd.Parameters.AddWithValue("$filter_name", (object?)f.FilterName ?? DBNull.Value);
        cmd.Parameters.AddWithValue("$exposure_seconds", f.ExposureSeconds);
        cmd.Parameters.AddWithValue("$gain", DbValue(f.Gain));
        cmd.Parameters.AddWithValue("$offset", DbValue(f.Offset));
        cmd.Parameters.AddWithValue("$temperature_c", DbValue(f.TemperatureC));
        cmd.Parameters.AddWithValue("$captured_utc", f.CapturedUtc.ToString("O"));
        cmd.Parameters.AddWithValue("$file_path", f.FilePath);
        cmd.Parameters.AddWithValue("$file_size_bytes", f.FileSizeBytes);
        cmd.Parameters.AddWithValue("$width", f.Width);
        cmd.Parameters.AddWithValue("$height", f.Height);
        cmd.Parameters.AddWithValue("$bit_depth", f.BitDepth);
        cmd.Parameters.AddWithValue("$hfr", DbValue(f.Hfr));
        cmd.Parameters.AddWithValue("$star_count", DbValue(f.StarCount));
        cmd.Parameters.AddWithValue("$eccentricity", DbValue(f.Eccentricity));
        cmd.Parameters.AddWithValue("$guiding_rms_arcsec", DbValue(f.GuidingRmsArcsec));
        cmd.Parameters.AddWithValue("$snr_estimate", DbValue(f.SnrEstimate));
        cmd.Parameters.AddWithValue("$quality_score_json", f.QualityScore is null
            ? DBNull.Value
            : JsonSerializer.Serialize(f.QualityScore, AraJsonSerializerContext.Default.QualityScoreBreakdownDto));
        cmd.Parameters.AddWithValue("$rating", f.Rating);
        cmd.Parameters.AddWithValue("$tags_json",
            JsonSerializer.Serialize(f.Tags, AraJsonSerializerContext.Default.IReadOnlyListString));
        cmd.Parameters.AddWithValue("$focuser_position", DbValue(f.FocuserPosition));
        cmd.Parameters.AddWithValue("$background_adu", DbValue(f.BackgroundAdu));
        cmd.Parameters.AddWithValue("$median_adu", DbValue(f.MedianAdu));
        cmd.Parameters.AddWithValue("$bin", DbValue(f.Bin));
        cmd.Parameters.AddWithValue("$rotator_mechanical_deg", DbValue(f.RotatorMechanicalDeg));
        cmd.Parameters.AddWithValue("$cooler_setpoint_c", DbValue(f.CoolerSetpointC));
        cmd.Parameters.AddWithValue("$ra_deg", DbValue(f.RaDeg));
        cmd.Parameters.AddWithValue("$dec_deg", DbValue(f.DecDeg));
        cmd.Parameters.AddWithValue("$pixel_scale_arcsec", DbValue(f.PixelScaleArcsec));
        cmd.Parameters.AddWithValue("$captured_by_ara", f.CapturedByAra is bool ara ? (ara ? 1 : 0) : DBNull.Value);
        cmd.Parameters.AddWithValue("$camera_name", (object?)f.CameraName ?? DBNull.Value);
        cmd.Parameters.AddWithValue("$camera_id", (object?)f.CameraId ?? DBNull.Value);
        var now = DateTimeOffset.UtcNow.ToString("O", System.Globalization.CultureInfo.InvariantCulture);
        cmd.Parameters.AddWithValue("$updated_utc", now);
        // A frame Ara captured already holds exact values; its header is a lossy copy (OBJCTRA rounded
        // to whole seconds, XPIXSZ from the requested bin), so the startup backfill must not re-read it.
        cmd.Parameters.AddWithValue("$probed_utc", f.CapturedByAra == true ? now : DBNull.Value);
        await cmd.ExecuteNonQueryAsync(ct);
        // The session's running count (it stayed 0 for every session until now).
        await using var bump = conn.CreateCommand();
        bump.CommandText = "UPDATE sessions SET frame_count = frame_count + 1 WHERE id = $session_id;";
        bump.Parameters.AddWithValue("$session_id", f.SessionId.ToString());
        await bump.ExecuteNonQueryAsync(ct);
    }

    /// <inheritdoc />
    public async Task<int> CountSessionFramesAsync(Guid sessionId, CancellationToken ct) {
        await using var conn = _db.OpenConnection();
        await using var cmd = conn.CreateCommand();
        cmd.CommandText = "SELECT COUNT(*) FROM frames WHERE session_id = $session_id;";
        cmd.Parameters.AddWithValue("$session_id", sessionId.ToString());
        var n = await cmd.ExecuteScalarAsync(ct);
        return n is long l ? (int)l : 0;
    }

    public async Task<CursorPage<FrameListItemDto>> ListAsync(int limit, string? cursor, Guid? sessionId, string? targetName, CancellationToken ct) {
        // v0.0.1 cursor pagination: offset-based encoded as base-10 int.
        // Real keyset pagination over captured_utc lands when the catalog
        // gets large enough to matter (§60.2 leaves the cursor opaque).
        var offset = 0;
        if (!string.IsNullOrEmpty(cursor) && int.TryParse(cursor, out var parsed) && parsed >= 0) {
            offset = parsed;
        }
        var pageSize = Math.Clamp(limit, 1, 200);

        await using var conn = _db.OpenConnection();
        await using var cmd = conn.CreateCommand();
        var sql = """
            SELECT id, session_id, target_name, frame_type, filter_name,
                   exposure_seconds, captured_utc, hfr, star_count,
                   quality_score_json, rating, synced_at, sync_target,
                   gain, background_adu, median_adu, bin
            FROM frames
            WHERE 1=1
            """;
        if (sessionId is Guid sid) {
            sql += " AND session_id = $session_id";
            cmd.Parameters.AddWithValue("$session_id", sid.ToString());
        }
        if (!string.IsNullOrEmpty(targetName)) {
            sql += " AND target_name = $target_name COLLATE NOCASE";
            cmd.Parameters.AddWithValue("$target_name", targetName);
        }
        // pageSize + 1 so we know whether there's another page without a
        // separate COUNT query.
        sql += " ORDER BY captured_utc ASC LIMIT $limit OFFSET $offset;";
        cmd.CommandText = sql;
        cmd.Parameters.AddWithValue("$limit", pageSize + 1);
        cmd.Parameters.AddWithValue("$offset", offset);

        var items = new List<FrameListItemDto>(pageSize);
        await using var reader = await cmd.ExecuteReaderAsync(ct);
        // Count check BEFORE the read — the reversed order consumed the LIMIT
        // pageSize+1 sentinel row inside the loop, so the has-more read below
        // always came up empty and every page reported has_more=false.
        while (items.Count < pageSize && await reader.ReadAsync(ct)) {
            double? composite = null;
            if (!await reader.IsDBNullAsync(9, ct)) {
                try {
                    var qs = JsonSerializer.Deserialize(
                        reader.GetString(9), AraJsonSerializerContext.Default.QualityScoreBreakdownDto);
                    composite = qs?.Composite;
                } catch (JsonException) { /* corrupt JSON → null composite */ }
            }
            items.Add(new FrameListItemDto(
                Id: Guid.Parse(reader.GetString(0)),
                SessionId: Guid.Parse(reader.GetString(1)),
                TargetName: reader.GetString(2),
                FrameType: ParseFrameType(reader.GetString(3)),
                FilterName: await reader.IsDBNullAsync(4, ct) ? null : reader.GetString(4),
                ExposureSeconds: reader.GetDouble(5),
                CapturedUtc: DateTimeOffset.Parse(reader.GetString(6)),
                Hfr: await reader.IsDBNullAsync(7, ct) ? null : reader.GetDouble(7),
                StarCount: await reader.IsDBNullAsync(8, ct) ? null : reader.GetInt32(8),
                CompositeQualityScore: composite,
                Rating: reader.GetInt32(10),
                SyncedAt: await reader.IsDBNullAsync(11, ct)
                    ? null
                    : DateTimeOffset.Parse(reader.GetString(11)),
                SyncTarget: await reader.IsDBNullAsync(12, ct) ? null : reader.GetString(12),
                Gain: await reader.IsDBNullAsync(13, ct) ? null : reader.GetInt32(13),
                BackgroundAdu: await reader.IsDBNullAsync(14, ct) ? null : reader.GetDouble(14),
                MedianAdu: await reader.IsDBNullAsync(15, ct) ? null : reader.GetDouble(15),
                Bin: await reader.IsDBNullAsync(16, ct) ? null : reader.GetInt32(16)));
        }
        var hasMore = await reader.ReadAsync(ct);  // the pageSize+1 row
        var nextCursor = hasMore ? (offset + pageSize).ToString() : null;
        return new CursorPage<FrameListItemDto>(items, NextCursor: nextCursor, HasMore: hasMore);
    }

    /// <inheritdoc />
    public async Task<FrameDto?> GetNewestAsync(CancellationToken ct) {
        await using var conn = _db.OpenConnection();
        await using var cmd = conn.CreateCommand();
        cmd.CommandText = "SELECT id FROM frames ORDER BY captured_utc DESC LIMIT 1;";
        return await cmd.ExecuteScalarAsync(ct) is string id ? await GetAsync(Guid.Parse(id), ct) : null;
    }

    public async Task<FrameDto?> GetAsync(Guid id, CancellationToken ct) {
        await using var conn = _db.OpenConnection();
        await using var cmd = conn.CreateCommand();
        cmd.CommandText = """
            SELECT id, session_id, target_name, frame_type, filter_name,
                   exposure_seconds, gain, "offset", temperature_c, captured_utc,
                   file_path, file_size_bytes, width, height, bit_depth,
                   hfr, star_count, eccentricity, guiding_rms_arcsec, snr_estimate,
                   quality_score_json, rating, tags_json, focuser_position,
                   background_adu, median_adu, bin, rotator_mechanical_deg, cooler_setpoint_c,
                   ra_deg, dec_deg, pixel_scale_arcsec, captured_by_ara, camera_name, camera_id
            FROM frames WHERE id = $id LIMIT 1;
            """;
        cmd.Parameters.AddWithValue("$id", id.ToString());
        await using var reader = await cmd.ExecuteReaderAsync(ct);
        if (!await reader.ReadAsync(ct)) return null;

        QualityScoreBreakdownDto? quality = null;
        if (!await reader.IsDBNullAsync(20, ct)) {
            try {
                quality = JsonSerializer.Deserialize(
                    reader.GetString(20), AraJsonSerializerContext.Default.QualityScoreBreakdownDto);
            } catch (JsonException) { /* corrupt JSON → null */ }
        }
        IReadOnlyList<string> tags = Array.Empty<string>();
        try {
            tags = JsonSerializer.Deserialize(
                reader.GetString(22), AraJsonSerializerContext.Default.IReadOnlyListString)
                ?? Array.Empty<string>();
        } catch (JsonException) { /* corrupt tags → empty */ }

        var frame = new FrameDto(
            Id: Guid.Parse(reader.GetString(0)),
            SessionId: Guid.Parse(reader.GetString(1)),
            TargetName: reader.GetString(2),
            FrameType: ParseFrameType(reader.GetString(3)),
            FilterName: await reader.IsDBNullAsync(4, ct) ? null : reader.GetString(4),
            ExposureSeconds: reader.GetDouble(5),
            Gain: await reader.IsDBNullAsync(6, ct) ? null : reader.GetInt32(6),
            Offset: await reader.IsDBNullAsync(7, ct) ? null : reader.GetInt32(7),
            TemperatureC: await reader.IsDBNullAsync(8, ct) ? null : reader.GetDouble(8),
            CapturedUtc: DateTimeOffset.Parse(reader.GetString(9)),
            FilePath: reader.GetString(10),
            FileSizeBytes: reader.GetInt64(11),
            Width: reader.GetInt32(12),
            Height: reader.GetInt32(13),
            BitDepth: reader.GetInt32(14),
            Hfr: await reader.IsDBNullAsync(15, ct) ? null : reader.GetDouble(15),
            StarCount: await reader.IsDBNullAsync(16, ct) ? null : reader.GetInt32(16),
            Eccentricity: await reader.IsDBNullAsync(17, ct) ? null : reader.GetDouble(17),
            GuidingRmsArcsec: await reader.IsDBNullAsync(18, ct) ? null : reader.GetDouble(18),
            SnrEstimate: await reader.IsDBNullAsync(19, ct) ? null : reader.GetDouble(19),
            QualityScore: quality,
            Rating: reader.GetInt32(21),
            Tags: tags,
            FocuserPosition: await reader.IsDBNullAsync(23, ct) ? null : reader.GetInt32(23),
            BackgroundAdu: await reader.IsDBNullAsync(24, ct) ? null : reader.GetDouble(24),
            MedianAdu: await reader.IsDBNullAsync(25, ct) ? null : reader.GetDouble(25),
            Bin: await reader.IsDBNullAsync(26, ct) ? null : reader.GetInt32(26),
            RotatorMechanicalDeg: await reader.IsDBNullAsync(27, ct) ? null : reader.GetDouble(27),
            CoolerSetpointC: await reader.IsDBNullAsync(28, ct) ? null : reader.GetDouble(28),
            RaDeg: await reader.IsDBNullAsync(29, ct) ? null : reader.GetDouble(29),
            DecDeg: await reader.IsDBNullAsync(30, ct) ? null : reader.GetDouble(30),
            PixelScaleArcsec: await reader.IsDBNullAsync(31, ct) ? null : reader.GetDouble(31),
            CapturedByAra: await reader.IsDBNullAsync(32, ct) ? null : reader.GetInt32(32) != 0,
            CameraName: await reader.IsDBNullAsync(33, ct) ? null : reader.GetString(33),
            CameraId: await reader.IsDBNullAsync(34, ct) ? null : reader.GetString(34));
        return frame.FrameType == FrameType.Light ? frame with { Guiding = await GuidingGradeAsync(frame, ct) } : frame;
    }

    // The frame's guiding grade against the rest of its night: the same session, within 12 hours of it.
    private async Task<FrameGuidingDto?> GuidingGradeAsync(FrameDto frame, CancellationToken ct) {
        var night = await ListLightGuidingAsync(frame.CapturedUtc - FrameGuidingGrade.NightWindow,
            frame.CapturedUtc + FrameGuidingGrade.NightWindow, frame.SessionId, ct).ConfigureAwait(false);
        var row = night.FirstOrDefault(r => r.Id == frame.Id);
        return row is null ? null : FrameGuidingGrade.Build(row, night);
    }

    /// <inheritdoc />
    public async Task UpdateBackgroundAsync(Guid frameId, double backgroundAdu, double medianAdu, CancellationToken ct) {
        if (double.IsNaN(backgroundAdu) || double.IsNaN(medianAdu)) {
            return; // an empty frame measured nothing; never write NaN into the catalog
        }
        await using var conn = _db.OpenConnection();
        await using var cmd = conn.CreateCommand();
        cmd.CommandText = "UPDATE frames SET background_adu = $bg, median_adu = $med WHERE id = $id";
        cmd.Parameters.AddWithValue("$bg", backgroundAdu);
        cmd.Parameters.AddWithValue("$med", medianAdu);
        cmd.Parameters.AddWithValue("$id", frameId.ToString("D"));
        await cmd.ExecuteNonQueryAsync(ct).ConfigureAwait(false);
    }

    public async Task<(byte[] Bytes, string ContentType, OpenAstroAra.Stretch.StretchParams? AppliedManual)?> GetPreviewAsync(Guid id, FramePreviewRequestDto request, CancellationToken ct) {
        var (catalogued, frameType) = await GetPathAndTypeAsync(id, ct);
        var filePath = ConfinedExistingPath(catalogued);
        if (filePath is null) {
            return (PlaceholderJpegBytes, "image/jpeg", null);
        }

        var stretchDefaults = _profile.GetStretchDefaults();
        var algorithm = ResolveAlgorithm(request.StretchPalette, frameType, stretchDefaults.LightDefault);
        var stretchParams = BuildParams(request, algorithm, stretchDefaults);

        // §65.9 auto-seed: a manual request with NO knobs takes its bp/mp/wp
        // from the image's own STF statistics instead of the static profile
        // seeds — absolute-range seeds (bp 0.02) clip linear astro data, whose
        // signal lives almost entirely below 2% of full scale, to black. The
        // derivation needs the pixels, so this path's cache check moves inside
        // the render gate. The applied knobs return to the caller so the
        // client can sync its sliders to what was actually rendered.
        var autoSeedManual =
            algorithm == OpenAstroAra.Stretch.StretchAlgorithm.Manual
            && request.BlackPoint is null && request.MidtonePoint is null
            && request.WhitePoint is null;
        var appliedManual = algorithm == OpenAstroAra.Stretch.StretchAlgorithm.Manual
            ? stretchParams : (OpenAstroAra.Stretch.StretchParams?)null;

        // §65.4 variant cache: look for an existing JPEG on disk before
        // re-running the stretch + encode. Cache key includes the algorithm
        // ID + a hash of the manual stretch params (rounded to 3 decimal
        // places so rapid slider drags don't blow the cache).
        string? cachePath = null;
        if (!autoSeedManual) {
            cachePath = ComputeCacheKey(filePath, algorithm, stretchParams);
            if (TryServeFromCache(cachePath) is byte[] cached) {
                // Touch atime so the LRU sweep keeps the most-recently-served
                // variants warm.
                try { File.SetLastAccessTimeUtc(cachePath, DateTime.UtcNow); } catch (Exception ex) when (ex is IOException or UnauthorizedAccessException) { /* ignore */ }
                return (cached, "image/jpeg", appliedManual);
            }
        }

        // §65.9 auto-seed: the STF derivation needs the pixels before the
        // cache key exists, so this rare path renders inline under the gate
        // instead of joining the single-flight map.
        if (autoSeedManual) {
            await Renders.WaitAsync(preview: true, ct).ConfigureAwait(false);
            byte[] seeded;
            try {
                var (pixels, width, height, bayerPat, _) = LoadFramePixels(filePath);
                WarmHistogramCache(filePath, pixels);
                stretchParams = OpenAstroAra.Stretch.Stretcher.DeriveStfParams(pixels);
                appliedManual = stretchParams;
                cachePath = ComputeCacheKey(filePath, algorithm, stretchParams);
                if (TryServeFromCache(cachePath) is byte[] seededHit) {
                    return (seededHit, "image/jpeg", appliedManual);
                }
                if (OpenAstroAra.Stretch.Debayer.TryParse(bayerPat, out var seedPattern)) {
                    var (rgb, ow, oh) = DebayerAndStretch(pixels, width, height, seedPattern, algorithm, stretchParams);
                    seeded = OpenAstroAra.Stretch.JpegEncoder.EncodeColor(rgb, ow, oh, maxDim: PreviewMaxDim);
                } else {
                    var stride = OpenAstroAra.Stretch.Decimator.StrideFor(width, height, PreviewMaxDim);
                    var (dp, dw, dh) = OpenAstroAra.Stretch.Decimator.Decimate(pixels, width, height, stride);
                    var stretched = OpenAstroAra.Stretch.Stretcher.Apply(algorithm, dp, stretchParams);
                    seeded = OpenAstroAra.Stretch.JpegEncoder.EncodeGray(stretched, dw, dh, maxDim: PreviewMaxDim);
                }
                // Write the cache BEFORE releasing the gate: a same-variant
                // caller acquiring the freed slot must find the file and skip
                // its own decode (review #932 finding 2).
                TryWriteCache(cachePath, seeded);
                EvictVariantsIfNeeded(filePath);
            } finally {
                Renders.Release();
            }
            return (seeded, "image/jpeg", appliedManual);
        }

        // Single-flight per variant: the capture-time pre-warm and the
        // client's own fetch land within the same second — one render, both
        // callers get its bytes. (Also collapses rapid stretch-slider drags.)
        var render = _renders.GetOrAdd(cachePath!,
            _ => new Lazy<Task<byte[]>>(() => Task.Run(() => RenderPreview(filePath, algorithm, stretchParams, cachePath!))));
        try {
            return (await render.Value.ConfigureAwait(false), "image/jpeg", appliedManual);
        } finally {
            _renders.TryRemove(cachePath!, out _);
        }
    }

    private readonly System.Collections.Concurrent.ConcurrentDictionary<string, Lazy<Task<byte[]>>> _renders = new(StringComparer.Ordinal);

    private byte[] RenderPreview(string filePath, OpenAstroAra.Stretch.StretchAlgorithm algorithm, OpenAstroAra.Stretch.StretchParams? stretchParams, string cachePath) {
        // Renders are CPU- and memory-bound full-FITS decodes; a burst of
        // distinct variants must queue here, not run all at once on a Pi.
        Renders.Wait(preview: true);
        byte[] jpeg;
        try {
            var (pixels, width, height, bayerPat, _) = LoadFramePixels(filePath);
            // Free ride: the raw pixels are in hand, so the histogram cache warms
            // with the first (capture-time pre-warmed) preview render.
            WarmHistogramCache(filePath, pixels);
            if (OpenAstroAra.Stretch.Debayer.TryParse(bayerPat, out var pattern)) {
                // Superpixel debayer already halves the resolution before stretch.
                var (rgb, ow, oh) = DebayerAndStretch(pixels, width, height, pattern, algorithm, stretchParams);
                jpeg = OpenAstroAra.Stretch.JpegEncoder.EncodeColor(rgb, ow, oh, maxDim: PreviewMaxDim);
            } else {
                // Mono: box-average down to the preview size BEFORE the stretch —
                // stretching 26 MP only for the encoder to discard most of it is
                // where a Pi spends its preview minute.
                var stride = OpenAstroAra.Stretch.Decimator.StrideFor(width, height, PreviewMaxDim);
                var (dp, dw, dh) = OpenAstroAra.Stretch.Decimator.Decimate(pixels, width, height, stride);
                var stretched = OpenAstroAra.Stretch.Stretcher.Apply(algorithm, dp, stretchParams);
                jpeg = OpenAstroAra.Stretch.JpegEncoder.EncodeGray(stretched, dw, dh, maxDim: PreviewMaxDim);
            }
            // Cache lands before the gate frees so the next same-variant
            // caller serves from disk instead of re-decoding (review #932).
            TryWriteCache(cachePath, jpeg);
            EvictVariantsIfNeeded(filePath);
        } finally {
            Renders.Release();
        }
        return jpeg;
    }

    public async Task<(byte[] Bytes, string ContentType)?> GetThumbnailAsync(Guid id, CancellationToken ct) {
        var (catalogued, frameType) = await GetPathAndTypeAsync(id, ct);
        var filePath = ConfinedExistingPath(catalogued);
        if (filePath is null) {
            return (PlaceholderJpegBytes, "image/jpeg");
        }
        // §65.4 names thumbnails <stem>.thumb.jpg beside the FITS and the
        // eviction sweep deliberately spares them — but nothing ever wrote
        // one, so every request re-decoded the full FITS (~seconds per tile
        // on a Pi, and a thumbnail grid queues hundreds). Serve the sidecar
        // when present and write it after the first render.
        var dir = Path.GetDirectoryName(filePath) ?? "";
        var stem = Path.GetFileNameWithoutExtension(filePath);
        var thumbPath = Path.Combine(dir, $"{stem}.thumb.jpg");
        if (TryServeFromCache(thumbPath) is byte[] cached) {
            return (cached, "image/jpeg");
        }
        await Renders.WaitAsync(preview: false, ct).ConfigureAwait(false);
        byte[] jpeg;
        try {
            if (TryServeFromCache(thumbPath) is byte[] raced) {
                return (raced, "image/jpeg");
            }
            var (pixels, width, height, bayerPat, _) = LoadFramePixels(filePath);
            // Thumbnail: §65.4 always uses the default stretch (re-stretch on
            // thumbnails is not supported in v0.0.1). Per-frame-type override
            // still applies — calibration frames get linear.
            var stretchDefaults = _profile.GetStretchDefaults();
            var algorithm = ResolveAlgorithm(null, frameType, stretchDefaults.LightDefault);
            if (OpenAstroAra.Stretch.Debayer.TryParse(bayerPat, out var pattern)) {
                var (rgb, ow, oh) = DebayerAndStretch(pixels, width, height, pattern, algorithm, null);
                jpeg = OpenAstroAra.Stretch.JpegEncoder.EncodeColorThumbnail(rgb, ow, oh);
            } else {
                jpeg = RenderMonoThumbnail(pixels, width, height, algorithm);
            }
            // Sidecar lands before the gate frees — same-tile callers queued
            // on the gate must hit the cache re-check, not re-decode (review
            // #932 finding 2).
            TryWriteCache(thumbPath, jpeg);
        } finally {
            Renders.Release();
        }
        return (jpeg, "image/jpeg");
    }

    /// <summary>Mono thumbnail: box-average down at the preview's own stride first, so the
    /// tile looks like the preview. Stretching all 26 MP for a 320 px tile made a cold
    /// thumbnail three times slower than the full preview (4.4 s vs 1.5 s on a CM4), and a
    /// grid of them queued for minutes. A frame already within the preview size is used
    /// as is (no copy).</summary>
    internal static byte[] RenderMonoThumbnail(ushort[] pixels, int width, int height,
            OpenAstroAra.Stretch.StretchAlgorithm algorithm) {
        var stride = OpenAstroAra.Stretch.Decimator.StrideFor(width, height, PreviewMaxDim);
        if (stride > 1) {
            (pixels, width, height) = OpenAstroAra.Stretch.Decimator.Decimate(pixels, width, height, stride);
        }
        var stretched = OpenAstroAra.Stretch.Stretcher.Apply(algorithm, pixels);
        return OpenAstroAra.Stretch.JpegEncoder.EncodeThumbnail(stretched, width, height);
    }

    public async Task<OpenAstroAra.Image.Interfaces.IImageData?> LoadImageDataAsync(
            Guid id, OpenAstroAra.Profile.Interfaces.IProfileService profileService, CancellationToken ct) {
        // §18.I — reuse the proven preview FITS read path, then wrap the raw 16-bit pixels as IImageData for
        // the plate-solver. The real profileService is passed in (the CLI solver writes a temp FITS via the
        // image's SaveToDisk, which reads the profile for the file pattern). #1147: the headless detector
        // and circle annotator are wired so DetectStars(annotateImage: true) on this image works; solving
        // itself never calls them. FITS frames are 16-bit; isBayered preserves the CFA flag, and the
        // metadata carries the pattern so an OSC frame renders as luminance, not the CFA checkerboard.
        var (catalogued, _) = await GetPathAndTypeAsync(id, ct);
        var filePath = ConfinedExistingPath(catalogued);
        if (filePath is null) {
            return null;
        }
        // A corrupt/truncated FITS lets LoadFramePixels throw → 500, consistent with GetPreviewAsync/
        // GetThumbnailAsync on the same file (a malformed catalogued frame is an exceptional, not user-input, case).
        var (pixels, width, height, bayerPat, binning) = LoadFramePixels(filePath);
        var metaData = new OpenAstroAra.Image.ImageData.ImageMetaData();
        // Through Debayer.TryParse, not Enum.TryParse: a FITS string card comes back quoted and padded
        // ("'RGGB    '") and some cameras write it lowercase; both must still name the mosaic.
        metaData.Camera.SensorType = SensorTypeFromBayerPat(bayerPat);
        // #1136 — XBINNING sets the solve scale (pixel size × bin); without it every catalogued frame
        // solved as 1×1, and a 2×2 light would have taught the profile half its focal length.
        metaData.Camera.BinX = binning;
        metaData.Camera.BinY = binning;
        return new OpenAstroAra.Image.ImageData.BaseImageData(
            pixels, width, height, bitDepth: 16, isBayered: !string.IsNullOrEmpty(bayerPat),
            metaData, profileService,
            OpenAstroAra.Image.ImageAnalysis.HeadlessStarDetection.Instance,
            OpenAstroAra.Image.ImageAnalysis.CircleStarAnnotator.Instance);
    }

    /// <summary>#1147 — the FITS <c>BAYERPAT</c> card as the image pipeline's sensor type; Monochrome when
    /// absent or not one of the four Bayer mosaics (the render then keeps the raw frame, never a guess).</summary>
    internal static OpenAstroAra.Core.Enums.SensorType SensorTypeFromBayerPat(string? bayerPat) {
        if (!OpenAstroAra.Stretch.Debayer.TryParse(bayerPat, out var pattern)) {
            return OpenAstroAra.Core.Enums.SensorType.Monochrome;
        }
        return pattern switch {
            OpenAstroAra.Stretch.BayerPattern.RGGB => OpenAstroAra.Core.Enums.SensorType.RGGB,
            OpenAstroAra.Stretch.BayerPattern.BGGR => OpenAstroAra.Core.Enums.SensorType.BGGR,
            OpenAstroAra.Stretch.BayerPattern.GRBG => OpenAstroAra.Core.Enums.SensorType.GRBG,
            OpenAstroAra.Stretch.BayerPattern.GBRG => OpenAstroAra.Core.Enums.SensorType.GBRG,
            _ => OpenAstroAra.Core.Enums.SensorType.Monochrome,
        };
    }

    public async Task<(double RaDegrees, double DecDegrees)?> TryReadTargetCoordinatesAsync(Guid id, CancellationToken ct) {
        // §18.I — a header-only read (no pixel decode) of the frame's stored pointing. OBJCTRA/OBJCTDEC are
        // written by the capture path as FITS "H M S" / "D M S" strings from the MOUNT's position at readout
        // (CameraService.WritePointingHeaders), J2000 unless EQUINOX says otherwise (a rig without the
        // astrometry natives stamps the mount's own epoch — ≤~0.4° off today, well inside the default search
        // radius, so this reader deliberately ignores EQUINOX). AstroUtil.HMSToDegrees/DMSToDegrees invert
        // those formats; a frame taken with no mount connected (or one that predates #1091) lacks the cards.
        var (catalogued, _) = await GetPathAndTypeAsync(id, ct);
        var filePath = ConfinedExistingPath(catalogued);
        if (filePath is null) {
            return null;
        }
        // The whole read is best-effort: a header hint is optional, so an open/read fault (a corrupt
        // card or XISF header, or a TOCTOU delete between the File.Exists check and Open) must degrade to a
        // blind solve — never surface as a 500 (unlike LoadImageDataAsync, where a corrupt frame IS the
        // exceptional case). #1148: FITS or XISF, by extension.
        try {
            var headers = FrameFileReader.ReadHeaders(filePath);
            headers.TryGetValue("OBJCTRA", out var raHms);
            headers.TryGetValue("OBJCTDEC", out var decDms);
            return ParseTargetCoordinates(raHms, decDms);
        } catch (Exception ex) when (FrameFileReader.IsReadFault(ex)) {
            return null;
        }
    }

    /// <summary>
    /// §18.I — parse a frame's OBJCTRA/OBJCTDEC FITS cards ("H M S" / "D M S", nominally J2000) into (RA°, Dec°), or
    /// null when they aren't a usable pointing. The digit guard is load-bearing: <c>AstroUtil.DMSToDegrees</c>
    /// returns 0 rather than throwing when its regex finds no numbers, so a blank/"N/A"/garbage card would
    /// otherwise resolve to a bogus (0h, 0°) hint instead of falling through to a blind solve. A parsed value
    /// outside a sane sky range is likewise rejected.
    /// </summary>
    internal static (double RaDegrees, double DecDegrees)? ParseTargetCoordinates(string? raHms, string? decDms) {
        if (string.IsNullOrEmpty(raHms) || string.IsNullOrEmpty(decDms)
            || !raHms.Any(char.IsDigit) || !decDms.Any(char.IsDigit)) {
            return null;
        }
        try {
            var raDeg = OpenAstroAra.Astrometry.AstroUtil.HMSToDegrees(raHms);
            var decDeg = OpenAstroAra.Astrometry.AstroUtil.DMSToDegrees(decDms);
            if (raDeg is < 0 or >= 360 || decDeg is < -90 or > 90) {
                return null;
            }
            return (raDeg, decDeg);
        } catch (FormatException) {
            return null;
        }
    }

    private async Task<(string? FilePath, FrameType FrameType)> GetPathAndTypeAsync(Guid id, CancellationToken ct) {
        await using var conn = _db.OpenConnection();
        await using var cmd = conn.CreateCommand();
        cmd.CommandText = "SELECT file_path, frame_type FROM frames WHERE id = $id LIMIT 1;";
        cmd.Parameters.AddWithValue("$id", id.ToString());
        await using var reader = await cmd.ExecuteReaderAsync(ct);
        if (!await reader.ReadAsync(ct)) return (null, FrameType.Light);
        return (reader.GetString(0), ParseFrameType(reader.GetString(1)));
    }

    // #1148 — every library-frame pixel read (preview, thumbnail, histogram, solve) goes through the
    // reader seam, so an XISF frame renders and solves exactly like a FITS one.
    private static (ushort[] Pixels, int Width, int Height, string? BayerPattern, int Binning) LoadFramePixels(string filePath) {
        var frame = FrameFileReader.Read(filePath);
        var bayer = frame.Headers.TryGetValue("BAYERPAT", out var bp) ? bp : null;
        return (frame.Pixels, frame.Width, frame.Height, bayer, BinningFromHeaders(frame.Headers));
    }

    /// <summary>The frame's <c>XBINNING</c> card as an integer, 1 when absent or unparsable (a frame
    /// with no card is read as native; the capture path always writes one).</summary>
    internal static int BinningFromHeaders(IReadOnlyDictionary<string, string> headers) {
        if (headers.TryGetValue("XBINNING", out var raw)
                && int.TryParse(raw.Trim().Trim('\''), System.Globalization.NumberStyles.Integer, System.Globalization.CultureInfo.InvariantCulture, out var bin)
                && bin > 0) {
            return bin;
        }
        return 1;
    }

    // §65 OSC color — the mosaic→RGB preview recipe lives in Debayer.SuperPixelStretched, shared
    // with the §64 Live View render (see the helper's doc for the manual-stretch WB caveat).
    private static (byte[] Rgb, int Width, int Height) DebayerAndStretch(
        ushort[] mosaic, int width, int height, OpenAstroAra.Stretch.BayerPattern pattern,
        OpenAstroAra.Stretch.StretchAlgorithm algorithm, OpenAstroAra.Stretch.StretchParams? stretchParams) =>
        OpenAstroAra.Stretch.Debayer.SuperPixelStretched(mosaic, width, height, pattern, algorithm, stretchParams);

    /// <summary>
    /// §65.2 defaults policy: frame-type auto-override beats request
    /// palette beats profile default. Calibration frames (Dark/Bias/Flat)
    /// always render `linear`. Light frames use the request palette if
    /// provided, otherwise the profile's `light_default`.
    /// </summary>
    private static OpenAstroAra.Stretch.StretchAlgorithm ResolveAlgorithm(string? requested, FrameType frameType, string profileLightDefault) {
        if (frameType is FrameType.Dark or FrameType.Bias or FrameType.Flat or FrameType.DarkFlat) {
            return OpenAstroAra.Stretch.StretchAlgorithm.Linear;
        }
        return ParseAlgorithm(requested) ?? ParseAlgorithm(profileLightDefault) ?? OpenAstroAra.Stretch.StretchAlgorithm.AutoStf;
    }

    private static OpenAstroAra.Stretch.StretchAlgorithm? ParseAlgorithm(string? value) =>
        value?.ToLowerInvariant() switch {
            "auto_stf" => OpenAstroAra.Stretch.StretchAlgorithm.AutoStf,
            "linear" => OpenAstroAra.Stretch.StretchAlgorithm.Linear,
            "log" => OpenAstroAra.Stretch.StretchAlgorithm.Log,
            "asinh" => OpenAstroAra.Stretch.StretchAlgorithm.Asinh,
            "sqrt" => OpenAstroAra.Stretch.StretchAlgorithm.Sqrt,
            "equalized" => OpenAstroAra.Stretch.StretchAlgorithm.Equalized,
            "manual" => OpenAstroAra.Stretch.StretchAlgorithm.Manual,
            _ => null,
        };

    private static OpenAstroAra.Stretch.StretchParams BuildParams(
            FramePreviewRequestDto request,
            OpenAstroAra.Stretch.StretchAlgorithm algorithm,
            StretchDefaultsDto profileDefaults) {
        // Manual + asinh + linear thread per-profile defaults through when
        // the request doesn't override; auto_stf + log + sqrt + equalized
        // don't consume these parameters.
        var manualSeeds = profileDefaults.ManualDefaultParams;
        return new OpenAstroAra.Stretch.StretchParams(
            Blackpoint: request.BlackPoint ?? manualSeeds.Blackpoint,
            Midpoint: request.MidtonePoint ?? manualSeeds.Midpoint,
            Whitepoint: request.WhitePoint ?? manualSeeds.Whitepoint,
            Beta: profileDefaults.AsinhDefaultBeta,
            LinearClipLow: profileDefaults.LinearClipPercentilesLow,
            LinearClipHigh: profileDefaults.LinearClipPercentilesHigh);
    }

    public async Task<(Stream FitsStream, string FileName)?> OpenDownloadAsync(Guid id, CancellationToken ct) {
        // §72: serve the captured FITS bytes from the path stored in the
        // catalog. Two failure modes both map to 404 at the endpoint:
        //   - Frame id not in the catalog
        //   - File missing on disk (deleted out-of-band, drive not mounted,
        //     or just never written yet for the seeded sample frames)
        await using var conn = _db.OpenConnection();
        await using var cmd = conn.CreateCommand();
        cmd.CommandText = "SELECT file_path FROM frames WHERE id = $id LIMIT 1;";
        cmd.Parameters.AddWithValue("$id", id.ToString());
        var filePath = ConfinedExistingPath((string?)(await cmd.ExecuteScalarAsync(ct)));
        if (filePath is null) {
            return null;
        }
        // FileStream owned by the response pipeline — ASP.NET Core
        // disposes it when the response finishes sending.
        var stream = new FileStream(
            filePath,
            FileMode.Open,
            FileAccess.Read,
            FileShare.Read,
            bufferSize: 81920,
            useAsync: true);
        return (stream, Path.GetFileName(filePath));
    }

    // Bulk ops now actually mutate the catalog. Execution is synchronous
    // (sub-ms for typical batches up to a few hundred frames); the 202
    // OperationAccepted shape is preserved so future async-job-queue
    // refactors (real workers with WS event emission) stay wire-compat.
    // Idempotency-Key dedup at the persistence layer is a separate concern
    // (lands when the §60.5 in-memory dedup cache PR lands).

    public async Task<OperationAcceptedDto> BulkRateAsync(BulkRateRequestDto request, string? idempotencyKey, CancellationToken ct) {
        if (request.FrameIds.Count > 0) {
            await using var conn = _db.OpenConnection();
            await using var tx = (SqliteTransaction)await conn.BeginTransactionAsync(ct);
            await using var cmd = conn.CreateCommand();
            cmd.Transaction = tx;
            cmd.CommandText = "UPDATE frames SET rating = $rating WHERE id = $id;";
            var ratingParam = cmd.Parameters.Add("$rating", Microsoft.Data.Sqlite.SqliteType.Integer);
            var idParam = cmd.Parameters.Add("$id", Microsoft.Data.Sqlite.SqliteType.Text);
            ratingParam.Value = request.Rating;
            foreach (var frameId in request.FrameIds) {
                idParam.Value = frameId.ToString();
                await cmd.ExecuteNonQueryAsync(ct);
            }
            await tx.CommitAsync(ct);
        }
        return PlaceholderEquipmentHelpers.Accepted("frames.bulk-rate", idempotencyKey);
    }

    public async Task<OperationAcceptedDto> BulkTagAsync(BulkTagRequestDto request, string? idempotencyKey, CancellationToken ct) {
        if (request.FrameIds.Count > 0 && (request.AddTags.Count > 0 || request.RemoveTags.Count > 0)) {
            await using var conn = _db.OpenConnection();
            await using var tx = (SqliteTransaction)await conn.BeginTransactionAsync(ct);

            // Tags is a JSON-blob column; SQLite has no set ops on JSON
            // arrays in v3.x portably, so read-merge-write per row. Set
            // ordering preserved as insertion order via LinkedHashSet via
            // List + Contains check.
            foreach (var frameId in request.FrameIds) {
                IReadOnlyList<string> current = await ReadTagsAsync(conn, tx, frameId, ct);
                var merged = new List<string>(current);
                foreach (var rem in request.RemoveTags) {
                    merged.RemoveAll(t => string.Equals(t, rem, StringComparison.OrdinalIgnoreCase));
                }
                foreach (var add in request.AddTags) {
                    if (!merged.Any(t => string.Equals(t, add, StringComparison.OrdinalIgnoreCase))) {
                        merged.Add(add);
                    }
                }
                await WriteTagsAsync(conn, tx, frameId, merged, ct);
            }
            await tx.CommitAsync(ct);
        }
        return PlaceholderEquipmentHelpers.Accepted("frames.bulk-tag", idempotencyKey);
    }

    public async Task<OperationAcceptedDto> BulkMoveAsync(BulkMoveRequestDto request, string? idempotencyKey, CancellationToken ct) {
        if (request.FrameIds.Count > 0) {
            await using var conn = _db.OpenConnection();
            await using var tx = (SqliteTransaction)await conn.BeginTransactionAsync(ct);
            // The target session must exist — silently filing frames under a
            // nonexistent id would orphan them from every session view.
            await using (var probe = conn.CreateCommand()) {
                probe.Transaction = tx;
                probe.CommandText = "SELECT 1 FROM sessions WHERE id = $sid LIMIT 1;";
                probe.Parameters.AddWithValue("$sid", request.TargetSessionId.ToString());
                if (await probe.ExecuteScalarAsync(ct) is null) {
                    throw new ArgumentException($"Target session {request.TargetSessionId:D} does not exist.", nameof(request));
                }
            }
            await using var cmd = conn.CreateCommand();
            cmd.Transaction = tx;
            cmd.CommandText = "UPDATE frames SET session_id = $sid WHERE id = $id;";
            cmd.Parameters.AddWithValue("$sid", request.TargetSessionId.ToString());
            var idParam = cmd.Parameters.Add("$id", Microsoft.Data.Sqlite.SqliteType.Text);
            foreach (var frameId in request.FrameIds) {
                idParam.Value = frameId.ToString();
                await cmd.ExecuteNonQueryAsync(ct);
            }
            await RecountSessionFramesAsync(conn, tx, ct);
            await tx.CommitAsync(ct);
        }
        return PlaceholderEquipmentHelpers.Accepted("frames.bulk-move", idempotencyKey);
    }

    /// <summary>A move or delete changes which sessions own which frames; the running
    /// <c>sessions.frame_count</c> that <see cref="InsertFrameAsync"/> bumps is recomputed from the
    /// rows so it cannot drift (the same <c>COUNT(*)</c> the capture rescan writes).</summary>
    private static async Task RecountSessionFramesAsync(SqliteConnection conn, SqliteTransaction tx, CancellationToken ct) {
        await using var cmd = conn.CreateCommand();
        cmd.Transaction = tx;
        cmd.CommandText = "UPDATE sessions SET frame_count = (SELECT COUNT(*) FROM frames WHERE frames.session_id = sessions.id);";
        await cmd.ExecuteNonQueryAsync(ct);
    }

    [System.Diagnostics.CodeAnalysis.SuppressMessage("Security", "CA2100:Review SQL queries for security vulnerabilities",
        Justification = "The composed fragment is only '$id0,$id1,...' parameter placeholders generated from the chunk COUNT; every value is bound. No user input reaches the command text.")]
    public async Task<FrameExportPrep?> PrepareExportAsync(BulkExportRequestDto request, CancellationToken ct) {
        if (request.FrameIds.Count == 0) return null;

        // Path resolution in bound-parameter-safe chunks (SQLite's parameter
        // limit would throw on very large selections otherwise), mapped back
        // to request order so entry naming stays deterministic.
        const int ChunkSize = 500;
        var byId = new Dictionary<Guid, string>();
        await using (var conn = _db.OpenConnection()) {
            for (var offset = 0; offset < request.FrameIds.Count; offset += ChunkSize) {
                var chunk = request.FrameIds.Skip(offset).Take(ChunkSize).ToList();
                await using var cmd = conn.CreateCommand();
                var parts = new List<string>(chunk.Count);
                for (var i = 0; i < chunk.Count; i++) {
                    parts.Add($"$id{i}");
                    cmd.Parameters.AddWithValue($"$id{i}", chunk[i].ToString());
                }
                cmd.CommandText = $"SELECT id, file_path FROM frames WHERE id IN ({string.Join(',', parts)});";
                await using var reader = await cmd.ExecuteReaderAsync(ct);
                while (await reader.ReadAsync(ct)) {
                    if (Guid.TryParse(reader.GetString(0), out var id) && !await reader.IsDBNullAsync(1, ct)) {
                        byId[id] = reader.GetString(1);
                    }
                }
            }
        }

        // Plan entries for files present NOW (no handles opened here — see
        // FrameExportPrep: the endpoint opens one at a time while streaming).
        var entries = new List<(string Path, string EntryName)>();
        var seenNames = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
        foreach (var frameId in request.FrameIds) {
            if (!byId.TryGetValue(frameId, out var catalogued) || ConfinedExistingPath(catalogued) is not { } path) continue;
            var name = Path.GetFileName(path);
            if (!seenNames.Add(name)) {
                // Suffix until genuinely unique — a single rename can itself
                // collide (frame_1/frame/frame), silently clobbering on extract.
                var stem = Path.GetFileNameWithoutExtension(name);
                var ext = Path.GetExtension(name);
                var suffix = 1;
                string candidate;
                do {
                    candidate = $"{stem}_{suffix++}{ext}";
                } while (!seenNames.Add(candidate));
                name = candidate;
            }
            entries.Add((path, name));
        }
        if (entries.Count == 0) return null;
        return new FrameExportPrep(entries, $"openastroara-frames-{DateTime.UtcNow:yyyyMMdd-HHmmss}.tar");
    }

    public async Task<OperationAcceptedDto> BulkDeleteAsync(BulkDeleteRequestDto request, string? idempotencyKey, CancellationToken ct) {
        if (request.FrameIds.Count > 0) {
            // Collect file paths BEFORE the rows go — after the delete there's
            // nothing left to resolve them from. The files always go (#1437):
            // request.DeleteFromDisk is ignored, because a FITS left on disk is
            // re-catalogued by the startup orphan scan and the frame comes back.
            var paths = new List<string>();
            await using var conn = _db.OpenConnection();
            await using (var tx = (SqliteTransaction)await conn.BeginTransactionAsync(ct)) {
                await using (var pathCmd = conn.CreateCommand()) {
                    pathCmd.Transaction = tx;
                    pathCmd.CommandText = "SELECT file_path FROM frames WHERE id = $id LIMIT 1;";
                    var pathParam = pathCmd.Parameters.Add("$id", Microsoft.Data.Sqlite.SqliteType.Text);
                    foreach (var frameId in request.FrameIds) {
                        pathParam.Value = frameId.ToString();
                        if (await pathCmd.ExecuteScalarAsync(ct) is string path && path.Length > 0) {
                            paths.Add(path);
                        }
                    }
                }
                await using var cmd = conn.CreateCommand();
                cmd.Transaction = tx;
                cmd.CommandText = "DELETE FROM frames WHERE id = $id;";
                var idParam = cmd.Parameters.Add("$id", Microsoft.Data.Sqlite.SqliteType.Text);
                foreach (var frameId in request.FrameIds) {
                    idParam.Value = frameId.ToString();
                    await cmd.ExecuteNonQueryAsync(ct);
                }
                await RecountSessionFramesAsync(conn, tx, ct);
                await tx.CommitAsync(ct);
            }

            // Disk deletion is best-effort AFTER the catalog commit: a frame the
            // user asked to remove must leave the catalog even if its file is on
            // a detached volume. FITS + the §65.4 sidecars (default/variant
            // previews, thumbnail) all go; locked/missing files are skipped.
            foreach (var fitsPath in paths) {
                // #1194 — a row pointing outside the capture roots deletes nothing (and its sidecars
                // are enumerated from the confined path, so they stay inside the roots too). The FITS
                // itself may already be gone (removed over SMB/Finder): its sidecars still go.
                if (ConfinedPath(fitsPath, mustExist: false) is { } confined) {
                    DeleteFrameFilesBestEffort(confined);
                }
            }
        }
        return PlaceholderEquipmentHelpers.Accepted("frames.bulk-delete", idempotencyKey);
    }

    private static void DeleteFrameFilesBestEffort(string fitsPath) {
        try { File.Delete(fitsPath); } catch (Exception ex) when (ex is IOException or UnauthorizedAccessException or DirectoryNotFoundException) { /* skip */ }
        var dir = Path.GetDirectoryName(fitsPath);
        if (string.IsNullOrEmpty(dir)) return;
        var stem = Path.GetFileNameWithoutExtension(fitsPath);
        try {
            // <stem>.preview.jpg (default), <stem>.preview.<stretch>[.<hash>].jpg
            // (variants), <stem>.thumb.jpg (thumbnail) and <stem>.hist.v<n>.json
            // (histogram cache, any version) — same naming the §65.4 cache
            // helpers use above. The histogram cache was missed until 2026-10-21
            // and piled up beside deleted frames.
            foreach (var sidecar in Directory.EnumerateFiles(dir, $"{stem}.preview*.jpg")
                         .Concat(Directory.EnumerateFiles(dir, $"{stem}.thumb.jpg"))
                         .Concat(Directory.EnumerateFiles(dir, $"{stem}.hist.v*.json"))) {
                try { File.Delete(sidecar); } catch (Exception ex) when (ex is IOException or UnauthorizedAccessException) { /* skip locked */ }
            }
        } catch (DirectoryNotFoundException) { /* volume detached — nothing to delete */
        } catch (UnauthorizedAccessException) { /* read-only mount */ }
    }

    private static async Task<IReadOnlyList<string>> ReadTagsAsync(
            SqliteConnection conn, SqliteTransaction tx, Guid frameId, CancellationToken ct) {
        await using var cmd = conn.CreateCommand();
        cmd.Transaction = tx;
        cmd.CommandText = "SELECT tags_json FROM frames WHERE id = $id LIMIT 1;";
        cmd.Parameters.AddWithValue("$id", frameId.ToString());
        var result = await cmd.ExecuteScalarAsync(ct);
        if (result is null || result is DBNull) return Array.Empty<string>();
        try {
            return JsonSerializer.Deserialize(
                (string)result, AraJsonSerializerContext.Default.IReadOnlyListString)
                ?? Array.Empty<string>();
        } catch (JsonException) {
            return Array.Empty<string>();
        }
    }

    private static async Task WriteTagsAsync(
            SqliteConnection conn, SqliteTransaction tx, Guid frameId,
            IReadOnlyList<string> tags, CancellationToken ct) {
        await using var cmd = conn.CreateCommand();
        cmd.Transaction = tx;
        cmd.CommandText = "UPDATE frames SET tags_json = $tags WHERE id = $id;";
        cmd.Parameters.AddWithValue("$tags",
            JsonSerializer.Serialize(tags, AraJsonSerializerContext.Default.IReadOnlyListString));
        cmd.Parameters.AddWithValue("$id", frameId.ToString());
        await cmd.ExecuteNonQueryAsync(ct);
    }

    public async Task<bool> DeletePreviewVariantsAsync(Guid id, CancellationToken ct) {
        var (catalogued, _) = await GetPathAndTypeAsync(id, ct);
        if (string.IsNullOrEmpty(catalogued)) return false;
        // #1194 — the variants are enumerated from the catalogued path's directory, so that path
        // must sit under a capture root; the FITS itself may be gone (storage rotated), hence
        // mustExist: false. A refused row reports "nothing to delete" and logs the refusal.
        var filePath = ConfinedPath(catalogued, mustExist: false);
        if (filePath is null) return true;
        // Frame exists in the catalog; missing FITS on disk doesn't make
        // this 404 (user may have rotated storage). Variants live next to
        // the FITS via the §65.4 cache-key pattern.
        var dir = Path.GetDirectoryName(filePath);
        if (string.IsNullOrEmpty(dir)) return true;
        var stem = Path.GetFileNameWithoutExtension(filePath);
        var pattern = $"{stem}.preview.*.jpg";
        try {
            foreach (var variant in Directory.EnumerateFiles(dir, pattern)) {
                try { File.Delete(variant); } catch (Exception ex) when (ex is IOException or UnauthorizedAccessException) { /* skip locked */ }
            }
        } catch (DirectoryNotFoundException) { /* nothing to delete */ } catch (UnauthorizedAccessException) { /* read-only mount */ }
        return true;
    }

    // §65.4 cache cap. Six alt-stretch variants per frame plus the default
    // = seven total. Settings → Image Processing → Preview Cache will expose
    // this knob (range 1-20) in a future sub-PR; for now it's a const.
    private const int MaxVariantsPerFrame = 6;

    // §65 preview payload cap. The full preview is a viewer aid, not the full-res download, so
    // cap its longest edge — a 60 MP OSC frame would otherwise debayer to a ~15 MP JPEG. 2048 px
    // keeps it crisp on any display while bounding payload/encode time; the FITS + the eventual
    // full-res export are unaffected. (Settings → Image Processing could expose this later.)
    // 4096 admits the ASI2600-class superpixel output (6248/2 = 3124) whole —
    // the honest detail ceiling for a color sensor's preview. Mono decimates
    // to a 2× stride at this cap (3124px) instead of 4×. Costs more stretch +
    // encode time and a bigger JPEG than the old 2048; the capture-time
    // pre-warm hides the render, the transfer rides a LAN.
    private const int PreviewMaxDim = 4096;

    // Bounds concurrent full-FITS decodes across previews + thumbnails. Each
    // render pins a full frame's pixels and pegs a core; the library grid can
    // request dozens of tiles at once, which on a Pi queued minutes of work
    // and starved every other request. Two in flight overlaps I/O with CPU
    // while keeping the box responsive. A freed slot goes to a waiting preview
    // before any thumbnail, so an opened frame never queues behind the grid.
    // Static and process-lifetime.
    private static readonly RenderGate Renders = new(2);

    // §29 storage-pressure threshold. When the captures volume free space
    // drops below this, the §65.4 variant-eviction path nukes all alt-
    // stretch variants for the current frame (NOT defaults, NOT FITS, NOT
    // thumbnails). 1 GB is the v0.0.1 fixed value; §29.4 settings panel
    // exposes it as a tunable in a future sub-PR.
    private const long StoragePressureBytes = 1L * 1024L * 1024L * 1024L;

    private static string ComputeCacheKey(string fitsPath, OpenAstroAra.Stretch.StretchAlgorithm algorithm,
            OpenAstroAra.Stretch.StretchParams parameters) {
        var stretchId = algorithm switch {
            OpenAstroAra.Stretch.StretchAlgorithm.AutoStf => "auto_stf",
            OpenAstroAra.Stretch.StretchAlgorithm.Linear => "linear",
            OpenAstroAra.Stretch.StretchAlgorithm.Log => "log",
            OpenAstroAra.Stretch.StretchAlgorithm.Asinh => "asinh",
            OpenAstroAra.Stretch.StretchAlgorithm.Sqrt => "sqrt",
            OpenAstroAra.Stretch.StretchAlgorithm.Equalized => "equalized",
            OpenAstroAra.Stretch.StretchAlgorithm.Manual => "manual",
            _ => "default",
        };
        var dir = Path.GetDirectoryName(fitsPath) ?? "";
        var stem = Path.GetFileNameWithoutExtension(fitsPath);
        // Manual stretch params hash so slider drags coalesce in the cache
        // (§65.4 rounds to 3 decimal places to bound entry count).
        // PreviewMaxDim is part of the key: bumping the render cap (2048→4096)
        // must re-render, not serve stale lower-resolution variants forever.
        if (algorithm == OpenAstroAra.Stretch.StretchAlgorithm.Manual) {
            var bp = Math.Round(parameters.Blackpoint, 3);
            var mp = Math.Round(parameters.Midpoint, 3);
            var wp = Math.Round(parameters.Whitepoint, 3);
            var hash = $"{bp:F3}_{mp:F3}_{wp:F3}".Replace('.', 'p');
            return Path.Combine(dir, $"{stem}.preview.{stretchId}.{PreviewMaxDim}.{hash}.jpg");
        }
        return Path.Combine(dir, $"{stem}.preview.{stretchId}.{PreviewMaxDim}.jpg");
    }

    public async Task<FrameHistogramDto?> GetHistogramAsync(Guid id, CancellationToken ct) {
        var (catalogued, _) = await GetPathAndTypeAsync(id, ct);
        var filePath = ConfinedExistingPath(catalogued);
        if (filePath is null) {
            return null;
        }
        FrameHistogramDto? histogram = null;
        var cachePath = HistogramCachePath(filePath);
        if (TryServeFromCache(cachePath) is byte[] cached) {
            try {
                histogram = System.Text.Json.JsonSerializer.Deserialize(cached,
                    AraJsonSerializerContext.Default.FrameHistogramDto);
            } catch (System.Text.Json.JsonException) {
                // Corrupt cache entry — fall through and recompute.
            }
        }
        ushort[]? pixels = null;
        if (histogram is null) {
            (pixels, _, _, _, _) = LoadFramePixels(filePath);
            histogram = ComputeHistogram(pixels);
            TryWriteCache(cachePath, System.Text.Json.JsonSerializer.SerializeToUtf8Bytes(
                histogram, AraJsonSerializerContext.Default.FrameHistogramDto));
        }
        // Catalog columns merge fresh at serve time (never cached): analysis
        // lands asynchronously, so Stars/Hfr can appear after the pixel
        // stats were computed.
        await using var conn = _db.OpenConnection();
        await using var cmd = conn.CreateCommand();
        cmd.CommandText = """
            SELECT width, height, bit_depth, star_count, hfr, gain, "offset", background_adu, clipped_stars
            FROM frames WHERE id = $id LIMIT 1;
            """;
        cmd.Parameters.AddWithValue("$id", id.ToString());
        var backgroundMissing = false;
        await using (var reader = await cmd.ExecuteReaderAsync(ct)) {
            if (await reader.ReadAsync(ct)) {
                histogram = histogram with {
                    Width = reader.GetInt32(0),
                    Height = reader.GetInt32(1),
                    BitDepth = reader.GetInt32(2),
                    Stars = await reader.IsDBNullAsync(3, ct) ? null : reader.GetInt32(3),
                    Hfr = await reader.IsDBNullAsync(4, ct) ? null : reader.GetDouble(4),
                    Gain = await reader.IsDBNullAsync(5, ct) ? null : reader.GetInt32(5),
                    Offset = await reader.IsDBNullAsync(6, ct) ? null : reader.GetInt32(6),
                    ClippedStars = await reader.IsDBNullAsync(8, ct) ? null : reader.GetInt32(8),
                };
                backgroundMissing = await reader.IsDBNullAsync(7, ct);
            }
        }
        if (backgroundMissing) {
            await BackfillBackgroundAsync(id, filePath, pixels, ct).ConfigureAwait(false);
        }
        return histogram;
    }

    /// <summary>#1140 P2 — a frame the capture worker never measured (scan-ingested, captured before
    /// the column, or its histogram was cached before this build) gets its sky background the first
    /// time its histogram is read. Best effort: the histogram is the request; a catalog write that
    /// fails (a locked database) must not fail it. COALESCE keeps a value a worker wrote meanwhile.</summary>
    [LoggerMessage(Level = LogLevel.Debug, Message = "Sky-background back-fill for frame {FrameId} failed; the histogram is still served.")]
    private partial void LogBackgroundBackfillFailed(Exception ex, Guid frameId);

    // One back-fill attempt per frame per process: a frame whose measurement stays null (an empty
    // image measures NaN; a locked catalog refuses the write) must not reload its whole FITS on
    // every histogram read.
    private readonly System.Collections.Concurrent.ConcurrentDictionary<Guid, byte> _backfillTried = new();

    [System.Diagnostics.CodeAnalysis.SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "Best-effort enrichment on a read path: any fault is logged and the histogram is still served.")]
    private async Task BackfillBackgroundAsync(Guid id, string filePath, ushort[]? pixels, CancellationToken ct) {
        if (!_backfillTried.TryAdd(id, 0)) {
            return;
        }
        try {
            pixels ??= LoadFramePixels(filePath).Pixels;
            var (p05, median) = FrameBackground.Measure(pixels);
            if (double.IsNaN(p05)) {
                return;
            }
            await using var conn = _db.OpenConnection();
            await using var cmd = conn.CreateCommand();
            cmd.CommandText = "UPDATE frames SET background_adu = COALESCE(background_adu, $bg), median_adu = COALESCE(median_adu, $med) WHERE id = $id";
            cmd.Parameters.AddWithValue("$bg", p05);
            cmd.Parameters.AddWithValue("$med", median);
            cmd.Parameters.AddWithValue("$id", id.ToString());
            await cmd.ExecuteNonQueryAsync(ct).ConfigureAwait(false);
        } catch (Exception ex) when (ex is not OperationCanceledException) {
            LogBackgroundBackfillFailed(ex, id);
        }
    }

    private static string HistogramCachePath(string fitsPath) {
        var dir = Path.GetDirectoryName(fitsPath) ?? "";
        var stem = Path.GetFileNameWithoutExtension(fitsPath);
        // v2: exact SD/median/MAD + min/max counts joined the payload.
        return Path.Combine(dir, $"{stem}.hist.v2.json");
    }

    private static void WarmHistogramCache(string fitsPath, ushort[] pixels) {
        var cachePath = HistogramCachePath(fitsPath);
        if (File.Exists(cachePath)) {
            return;
        }
        TryWriteCache(cachePath, System.Text.Json.JsonSerializer.SerializeToUtf8Bytes(
            ComputeHistogram(pixels), AraJsonSerializerContext.Default.FrameHistogramDto));
    }

    /// <summary>128 bins over the 16-bit range (bin = ADU >> 9) for the plot,
    /// plus NINA-grade statistics computed exactly from a full-resolution
    /// count array (256 KB, one pass): mean/SD, true median and MAD, min/max
    /// with their pixel counts. Clip fractions count TRUE rail values (0 and
    /// 65535) — the whole bottom bin is 512 ADU wide and would flag every
    /// normal bias-level dark as "clipped". Internal for tests.</summary>
    internal static FrameHistogramDto ComputeHistogram(ushort[] pixels) {
        var bins = new long[128];
        if (pixels.Length == 0) {
            return new FrameHistogramDto(bins, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0);
        }
        var counts = new long[65536];
        var min = int.MaxValue;
        var max = 0;
        long sum = 0;
        double sumSq = 0;
        foreach (var p in pixels) {
            counts[p]++;
            if (p < min) min = p;
            if (p > max) max = p;
            sum += p;
            sumSq += (double)p * p;
        }
        for (var v = 0; v < 65536; v++) {
            bins[v >> 9] += counts[v];
        }
        var n = (long)pixels.Length;
        var mean = sum / (double)n;
        var variance = Math.Max(0, sumSq / n - mean * mean);
        var median = QuantileFromCounts(counts, n, (n + 1) / 2);
        // MAD: median of |x - median| — walk outward from the median value,
        // accumulating counts symmetrically until half the pixels are inside.
        var mad = MadFromCounts(counts, n, (int)median);
        var total = (double)n;
        return new FrameHistogramDto(
            Bins: bins,
            MinAdu: min,
            MinCount: counts[min],
            MaxAdu: max,
            MaxCount: counts[max],
            MeanAdu: mean,
            StdDev: Math.Sqrt(variance),
            Median: median,
            Mad: mad,
            LowClipFraction: counts[0] / total,
            HighClipFraction: max == ushort.MaxValue ? counts[ushort.MaxValue] / total : 0);
    }

    private static double QuantileFromCounts(long[] counts, long n, long target) {
        long seen = 0;
        for (var v = 0; v < counts.Length; v++) {
            seen += counts[v];
            if (seen >= target) {
                return v;
            }
        }
        return 0;
    }

    private static double MadFromCounts(long[] counts, long n, int median) {
        var target = (n + 1) / 2;
        long inside = counts[median];
        if (inside >= target) {
            return 0;
        }
        for (var d = 1; d < counts.Length; d++) {
            var lo = median - d;
            var hi = median + d;
            if (lo >= 0) inside += counts[lo];
            if (hi < counts.Length) inside += counts[hi];
            if (inside >= target) {
                return d;
            }
            if (lo < 0 && hi >= counts.Length) {
                break;
            }
        }
        return 0;
    }

    private static byte[]? TryServeFromCache(string cachePath) {
        if (!File.Exists(cachePath)) return null;
        try {
            return File.ReadAllBytes(cachePath);
        } catch (IOException) {
            return null;
        }
    }

    private static void TryWriteCache(string cachePath, byte[] bytes) {
        try {
            // Atomic write per §28.7 — temp + rename so a concurrent reader
            // never sees a partial JPEG.
            var tmp = cachePath + ".tmp";
            File.WriteAllBytes(tmp, bytes);
            File.Move(tmp, cachePath, overwrite: true);
        } catch (IOException) {
            // Cache write best-effort; serving the bytes inline is what
            // matters. Storage pressure / read-only mounts shouldn't
            // 500 the request.
        }
    }

    private void EvictVariantsIfNeeded(string fitsPath) {
        var dir = Path.GetDirectoryName(fitsPath);
        if (string.IsNullOrEmpty(dir)) return;

        // §65.4 storage-pressure check. If the captures volume is below the
        // §29 critical threshold, evict ALL alt-stretch variants for this
        // frame — not just past the per-frame cap. They're recoverable
        // cache; FITS + defaults + thumbnails are not.
        var aggressiveEviction = IsUnderStoragePressure(dir);

        var stem = Path.GetFileNameWithoutExtension(fitsPath);
        var pattern = $"{stem}.preview.*.jpg";
        try {
            var variants = Directory.EnumerateFiles(dir, pattern)
                // Default stretch is the un-suffixed "preview.jpg" (legacy
                // path); explicit stretch variants always have a .preview.<id>.
                // Both compete for the same per-frame budget — but per §65.4
                // thumbnails are excluded (named .thumb.jpg). Our naming
                // above always includes .preview. so all matches are
                // variant entries.
                .Select(p => new FileInfo(p))
                .OrderByDescending(fi => fi.LastAccessTimeUtc)
                .ToList();

            // Storage pressure: keep nothing. LRU cap: keep top N.
            var keep = aggressiveEviction ? 0 : MaxVariantsPerFrame;
            if (variants.Count <= keep) return;
            foreach (var stale in variants.Skip(keep)) {
                try {
                    stale.Delete();
                    EmitVariantEvictedAsync(fitsPath, stale.Name,
                        reason: aggressiveEviction ? "storage_pressure" : "lru_eviction");
                } catch (Exception ex) when (ex is IOException or UnauthorizedAccessException) { /* ignore */ }
            }
        } catch (DirectoryNotFoundException) { /* nothing to evict */ } catch (UnauthorizedAccessException) { /* read-only mount; skip */ }
    }

    private static bool IsUnderStoragePressure(string dir) {
        try {
            var root = Path.GetPathRoot(Path.GetFullPath(dir));
            if (string.IsNullOrEmpty(root)) return false;
            var info = new DriveInfo(root);
            return info.IsReady && info.AvailableFreeSpace < StoragePressureBytes;
        } catch (ArgumentException) {
            return false;
        } catch (IOException) {
            return false;
        } catch (UnauthorizedAccessException) {
            return false;
        }
    }

    private void EmitVariantEvictedAsync(string fitsPath, string variantFileName, string reason) {
        if (_ws is null) return;
        var stretchId = ExtractStretchIdFromVariantName(variantFileName);
        // Fire-and-forget; WS publish failure mustn't abort cache management.
        _ = Task.Run(async () => {
            try {
                var payload = new FramePreviewVariantEvictedPayload(fitsPath, stretchId, reason);
                await _ws.PublishAsync(WsEventCatalog.FramePreviewVariantEvicted,
                    JsonSerializer.SerializeToElement(payload, AraJsonSerializerContext.Default.FramePreviewVariantEvictedPayload), CancellationToken.None);
            } catch (Exception ex) when (ex is System.Text.Json.JsonException or IOException or InvalidOperationException or ObjectDisposedException) { /* swallow */ }
        });
    }

    private static string ExtractStretchIdFromVariantName(string fileName) {
        // <stem>.preview.<stretch-id>.jpg → return <stretch-id>
        // <stem>.preview.manual.<hash>.jpg → return "manual"
        var parts = fileName.Split('.');
        // … some files have extra dots in the stem; locate the "preview"
        // segment and take the next one as the stretch id.
        for (var i = 0; i < parts.Length - 1; i++) {
            if (parts[i].Equals("preview", StringComparison.OrdinalIgnoreCase)) {
                return parts[i + 1];
            }
        }
        return "unknown";
    }

    // Frame type ↔ string. The enum is JSON-serialized as lowercase via
    // the global JsonStringEnumConverter, but we don't have a JSON
    // round-trip available cheaply inside ADO.NET reader code — duplicate
    // the mapping here so the DB column stays human-readable.
    private static string FrameTypeToString(FrameType t) => t switch {
        FrameType.Light => "light",
        FrameType.Dark => "dark",
        FrameType.Flat => "flat",
        FrameType.Bias => "bias",
        FrameType.DarkFlat => "darkflat",
        _ => t.ToString().ToLowerInvariant(),
    };

    private static FrameType ParseFrameType(string s) => s.ToLowerInvariant() switch {
        "light" => FrameType.Light,
        "dark" => FrameType.Dark,
        "flat" => FrameType.Flat,
        "bias" => FrameType.Bias,
        "darkflat" => FrameType.DarkFlat,
        _ => Enum.TryParse<FrameType>(s, ignoreCase: true, out var ft) ? ft : FrameType.Light,
    };

    private static readonly string[] SampleTags = { "good-seeing" };

    // Boxes a nullable value type for an ADO.NET parameter, mapping null to DBNull.
    // (A direct '(object?)value ?? DBNull.Value' trips CA1508, which does not model
    // Nullable<T> boxing returning null.)
    private static object DbValue<T>(T? value) where T : struct =>
        value.HasValue ? value.Value : DBNull.Value;

    [LoggerMessage(Level = LogLevel.Information, Message = "Seeded sample session + 3 sample frames into catalog")]
    private partial void LogSeededFrames();

    [LoggerMessage(Level = LogLevel.Information, Message = "Scrubbed {Rows} demo fixture row(s) left behind by a pre-#923 build")]
    private partial void LogScrubbedSampleData(int rows);
}