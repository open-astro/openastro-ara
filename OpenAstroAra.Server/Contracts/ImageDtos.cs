#region "copyright"

/*
    Copyright (c) 2026 Open Astro and the OpenAstro Ara contributors

    This file is part of OpenAstro Ara (forked from N.I.N.A.).

    This Source Code Form is subject to the terms of the Mozilla Public
    License, v. 2.0. If a copy of the MPL was not distributed with this
    file, You can obtain one at http://mozilla.org/MPL/2.0/.
*/

#endregion "copyright"

namespace OpenAstroAra.Server.Contracts;

// ────────────────────────────────────────────────────────────────────────────
// PORT_PLAYBOOK.md §10.8 + §40 (image library) + §65 (stretching) + §72 (FITS)
// ────────────────────────────────────────────────────────────────────────────

/// <summary>Frame type per FITS IMAGETYP. Mirrors NINA's FrameType enum.</summary>
public enum FrameType {
    Light,
    Dark,
    Flat,
    Bias,
    DarkFlat,
    Snapshot
}

/// <summary>Per-frame composite quality score breakdown (§50.10).</summary>
public sealed record QualityScoreBreakdownDto(
    double Composite,
    double HfrComponent,
    double StarCountComponent,
    double EccentricityComponent,
    double GuidingRmsComponent,
    double SnrComponent,
    string? Explanation);

/// <summary>Image frame — fully detailed (single GET).</summary>
public sealed record FrameDto(
    Guid Id,
    Guid SessionId,
    string TargetName,
    FrameType FrameType,
    string? FilterName,
    // §28 widening: REAL seconds (sub-second bias/darks) + nullable gain (a
    // camera that doesn't report gain records null, not a -1 sentinel).
    double ExposureSeconds,
    int? Gain,
    int? Offset,
    // Null = the camera reported no CCD temperature (no more 0.0 sentinel);
    // legacy rows may still hold an ambiguous 0.0 — see the §39 COALESCE note.
    double? TemperatureC,
    DateTimeOffset CapturedUtc,
    string FilePath,
    long FileSizeBytes,
    int Width,
    int Height,
    int BitDepth,
    double? Hfr,
    int? StarCount,
    double? Eccentricity,
    double? GuidingRmsArcsec,
    double? SnrEstimate,
    QualityScoreBreakdownDto? QualityScore,
    int Rating,
    IReadOnlyList<string> Tags,
    // §38: focuser step position at capture (for the §50.4 focus-vs-temperature
    // view). Optional + last so existing constructions stay source-compatible.
    int? FocuserPosition = null,
    // #1140 P2 — the frame's sky background: the 5th-percentile ADU (what the Integration Budget
    // calibration fits against; a nebula lifts the median, not the darkest 5 %) and the median ADU
    // beside it. Null until the post-capture analysis (or a histogram read) has measured them.
    double? BackgroundAdu = null,
    double? MedianAdu = null,
    // #1140 P2 — the binning at capture (null for rows older than the column).
    int? Bin = null,
    // The rotator's mechanical angle at capture (null = no rotator connected), so matching
    // flats can turn the camera back to where the lights were taken.
    double? RotatorMechanicalDeg = null,
    // The cooler set-point the frame was taken at (null = cooler off or no cooler), so matching
    // flats can cool to the lights' temperature.
    double? CoolerSetpointC = null,
    // Sky Album (#1517): the mount's J2000 pointing (null when the frame was taken in another
    // epoch or with no mount), arcsec per stored pixel, and whether Ara captured it (false for a
    // foreign frame the drive scan catalogued; null for an older row not yet probed, and the
    // startup backfill probes only light rows, so an older flat or dark stays null).
    double? RaDeg = null,
    double? DecDeg = null,
    double? PixelScaleArcsec = null,
    bool? CapturedByAra = null,
    // #1757 — the main camera that took the frame: its name (the FITS INSTRUME value) and the driver's
    // unique id. Null for a frame catalogued before the columns, or a foreign frame the scan found.
    string? CameraName = null,
    string? CameraId = null,
    // The Guiding step: how the guider held the star during this light frame, the direction its stars are
    // stretched, and whether either is far above the night's own median. Null for other frame types and for a
    // light taken with nothing guided and no star shape measured.
    FrameGuidingDto? Guiding = null);

/// <summary>One light frame's guiding, measured while it was exposed (arcseconds; RMS around the frame's mean, as
/// PHD2 measures it), and its stars' stretch.</summary>
/// <param name="StartedUnsettled">The exposure began before guiding had settled after a dither. Null until the
/// settle path records it.</param>
/// <param name="ElongationAngleDeg">The stars' common long axis in the picture, degrees [0, 180) from the image's
/// x axis towards its rows (downwards); null when the stars do not share one.</param>
/// <param name="ElongationAxis">That axis on the sky: "ra", "dec" or "between"; null while the picture's orientation
/// on the sky is unknown (no plate solve near this frame).</param>
/// <param name="RmsHigh">Total guiding RMS above both 1.5 × the night's median and its median + 3 × MAD.</param>
/// <param name="ElongationHigh">Star eccentricity above the night's median by the same rule.</param>
public sealed record FrameGuidingDto(
    double? RaRmsArcsec,
    double? DecRmsArcsec,
    double? TotalRmsArcsec,
    double? PeakArcsec,
    bool? StartedUnsettled,
    double? ElongationAngleDeg,
    string? ElongationAxis,
    bool RmsHigh,
    bool ElongationHigh,
    double? NightMedianRmsArcsec,
    double? NightMedianEccentricity);

/// <summary>List item used by /api/v1/frames (paginated). Excludes the heavy quality breakdown.</summary>
public sealed record FrameListItemDto(
    Guid Id,
    Guid SessionId,
    string TargetName,
    FrameType FrameType,
    string? FilterName,
    double ExposureSeconds,
    DateTimeOffset CapturedUtc,
    double? Hfr,
    int? StarCount,
    double? CompositeQualityScore,
    int Rating,
    // §44 — when this frame was confirmed stored on the backup-stream target
    // (null = not yet mirrored), and WHICH target: sync is per-desktop (a
    // takeover re-queues everything for the new target), so a client must
    // compare SyncTarget against its own hostname before rendering the frame
    // as protected. Optional + last so existing constructions stay
    // source-compatible.
    DateTimeOffset? SyncedAt = null,
    string? SyncTarget = null,
    // #1140 P2 — what the calibration fit reads per frame without a detail GET each.
    int? Gain = null,
    double? BackgroundAdu = null,
    double? MedianAdu = null,
    int? Bin = null);

/// <summary>POST /api/v1/frames/{id}/preview body. Stretch knobs per §65.</summary>
/// <summary>
/// §12c.2 — the frame's RAW 16-bit statistics (pre-stretch: the preview's
/// screen stretch hides everything these numbers show). 128 bins over the
/// full ADU range for the plot; exact mean/SD/median/MAD plus min/max with
/// their pixel counts — a NINA-style Statistics readout. Stars/Hfr ride
/// along from the catalog's analysis columns (null until analysis lands);
/// Gain/Offset/BitDepth from the capture record.
/// </summary>
public sealed record FrameHistogramDto(
    IReadOnlyList<long> Bins,
    int MinAdu,
    long MinCount,
    int MaxAdu,
    long MaxCount,
    double MeanAdu,
    double StdDev,
    double Median,
    double Mad,
    double LowClipFraction,
    double HighClipFraction,
    int Width = 0,
    int Height = 0,
    int BitDepth = 0,
    int? Stars = null,
    double? Hfr = null,
    int? Gain = null,
    int? Offset = null,
    // #1723 — stars rejected as saturated; null for a frame analysed before the column existed.
    int? ClippedStars = null);

public sealed record FramePreviewRequestDto(
    string StretchPalette,
    double? BlackPoint,
    double? MidtonePoint,
    double? WhitePoint,
    int? MaxDimensionPx,
    bool ApplyDebayer);

/// <summary>Session — full detail.</summary>
public sealed record SessionDto(
    Guid Id,
    string Name,
    string TargetName,
    DateTimeOffset SessionStartUtc,
    DateTimeOffset? SessionEndUtc,
    int TotalFrames,
    int LightFrames,
    int CalibrationFrames,
    IReadOnlyList<string> FiltersUsed,
    string? ProfileId,
    string? StretchPaletteUsed);

/// <summary>POST /api/v1/sessions/{id}/resume-target body per §40.</summary>
public sealed record ResumeTargetRequestDto(
    bool RecreateSequence,
    Guid? OverrideSequenceId);

/// <summary>POST /api/v1/sessions/{id}/resume-target result (§40.6): the runnable §38
/// sequence to continue the target with. <c>Origin</c> says where it came from —
/// "original-sequence" (the session's recorded sequence body, re-persisted),
/// "synthesized-from-catalog" (per-filter capture plan rebuilt from the session's
/// lights), or "override" (the caller's own sequence id, echoed back).</summary>
public sealed record ResumeTargetResultDto(
    Guid SessionId,
    Guid SequenceId,
    string SequenceName,
    string Origin);

/// <summary>POST /api/v1/sessions/{id}/restretch body per §65.</summary>
public sealed record SessionRestretchRequestDto(
    string StretchPalette,
    double? BlackPoint,
    double? MidtonePoint,
    double? WhitePoint,
    bool ApplyToAllFrames);

/// <summary>POST /api/v1/frames/bulk/rate body per §40.8.</summary>
public sealed record BulkRateRequestDto(
    IReadOnlyList<Guid> FrameIds,
    int Rating);

/// <summary>POST /api/v1/frames/bulk/tag body per §40.8.</summary>
public sealed record BulkTagRequestDto(
    IReadOnlyList<Guid> FrameIds,
    IReadOnlyList<string> AddTags,
    IReadOnlyList<string> RemoveTags);

/// <summary>POST /api/v1/frames/bulk/move body per §40.8 — reassign frames to
/// another session (fixing e.g. recovered orphans filed under a recovery
/// session, or §14e manual snapshots that belong with a real run).</summary>
public sealed record BulkMoveRequestDto(
    IReadOnlyList<Guid> FrameIds,
    Guid TargetSessionId);

/// <summary>POST /api/v1/frames/bulk/export body per §39.10/§40.8 — download a
/// tarball of the selected frames' FITS files for external post-processing.</summary>
public sealed record BulkExportRequestDto(
    IReadOnlyList<Guid> FrameIds);

/// <summary>POST /api/v1/frames/bulk/delete body per §40.8. A delete always removes the FITS
/// and its sidecars from disk: a catalog-only delete left the file behind and the §28.8 startup
/// orphan scan put it back in the library. <c>DeleteFromDisk</c> is deprecated and ignored
/// (#1437); it stays so older clients that send it keep working.</summary>
public sealed record BulkDeleteRequestDto(
    IReadOnlyList<Guid> FrameIds,
    bool DeleteFromDisk = true);

/// <summary>HFR drift analysis result per §40.7 / §51.</summary>
public sealed record HfrAnalysisDto(
    Guid SessionId,
    int FrameCount,
    double MeanHfr,
    double StandardDeviation,
    double TrendSlopePerHour,
    string Trend,
    IReadOnlyList<HfrTimeSeriesPointDto> TimeSeries);

public sealed record HfrTimeSeriesPointDto(
    DateTimeOffset Timestamp,
    double Hfr,
    int? StarCount,
    Guid FrameId);

/// <summary>Backup stream subscription handle per §44.</summary>
public sealed record BackupStreamStatusDto(
    bool Enabled,
    string? ActiveTarget,
    int PendingCount,
    int SyncedCount,
    long QueueSizeBytes);

/// <summary>POST /backup-stream/claim body — the desktop WILMA identifies itself by hostname (§44.3 single-target).</summary>
public sealed record BackupStreamClaimRequestDto(string Hostname);

/// <summary>Claim outcome — the stored active-target hostname (original casing preserved
/// on idempotent re-claims). No slot token: per the §67 trusted-LAN posture the surface is
/// hostname-identified like the rest of the API, and a capability-looking Guid that nothing
/// enforced would be worse than none (#734 review). A 409 (another target active) carries
/// the holder's hostname in the problem detail instead.</summary>
public sealed record BackupStreamClaimResultDto(
    string ActiveTarget);

/// <summary>One pending frame in the §44.5 queue (oldest first). Sha256 is computed lazily and cached on first serve.
/// RelativePath is the frame's §29-templated path relative to the store root (forward slashes), so the
/// desktop mirror can reproduce the same human-readable layout; null when the frame lives outside the
/// current save directory (drive since swapped) — the client then falls back to id-based names.</summary>
public sealed record BackupStreamQueueEntryDto(
    Guid Id,
    string? Sha256,
    long SizeBytes,
    DateTimeOffset CapturedAt,
    Guid SessionId,
    string? RelativePath);

/// <summary>POST /backup-stream/ack body — §44.5: WILMA confirms it stored + sha-verified the frame.</summary>
public sealed record BackupStreamAckRequestDto(
    Guid FrameId,
    bool Sha256Verified);