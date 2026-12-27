/// §40 live library wire models (`/api/v1/sessions` + `/api/v1/frames`),
/// snake_case per the daemon convention. These are the wire-truth models the
/// Image Library renders in 12f.2; the richer demo models in `frame.dart`
/// remain for the Stats dashboard until §50 live-wiring.
library;

import '../guiding/frame_guiding.dart';

class LibrarySession {
  final String id;
  final String targetName;
  final DateTime sessionStartUtc;
  final DateTime? sessionEndUtc;
  final int totalFrames;
  final int lightFrames;
  final int calibrationFrames;
  final List<String> filtersUsed;

  const LibrarySession({
    required this.id,
    required this.targetName,
    required this.sessionStartUtc,
    required this.sessionEndUtc,
    required this.totalFrames,
    required this.lightFrames,
    required this.calibrationFrames,
    required this.filtersUsed,
  });

  factory LibrarySession.fromJson(Map<String, dynamic> json) {
    return LibrarySession(
      id: (json['id'] as String?) ?? '',
      targetName: (json['target_name'] as String?) ?? '(unknown)',
      sessionStartUtc:
          DateTime.tryParse(json['session_start_utc'] as String? ?? '') ??
              DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
      sessionEndUtc:
          DateTime.tryParse(json['session_end_utc'] as String? ?? ''),
      totalFrames: (json['total_frames'] as num?)?.toInt() ?? 0,
      lightFrames: (json['light_frames'] as num?)?.toInt() ?? 0,
      calibrationFrames: (json['calibration_frames'] as num?)?.toInt() ?? 0,
      filtersUsed: ((json['filters_used'] as List?) ?? const [])
          .whereType<String>()
          .toList(growable: false),
    );
  }
}

/// Every file of one session: what "Delete all files" asks about. [targets] are
/// the targets of its light frames, more than one after a night on several or
/// on a mosaic; an unnamed one is ''.
typedef SessionFiles = ({List<String> ids, Set<String> targets});

class LibraryFrameItem {
  final String id;
  final String frameType; // light | dark | flat | bias (wire enum, lowercase)
  final String? filterName;
  final double exposureSeconds;
  final DateTime capturedUtc;
  final double? hfr;
  final int? starCount;
  final int rating;

  /// §44 — when the backup stream confirmed this frame stored on [syncTarget];
  /// null = not mirrored yet (or no stream configured). Sync is PER-DESKTOP
  /// (a takeover re-queues everything for the new target), so callers must
  /// compare [syncTarget] against this machine's hostname — see
  /// [frameSyncedForThisDesktop].
  final DateTime? syncedAt;
  final String? syncTarget;

  const LibraryFrameItem({
    required this.id,
    required this.frameType,
    required this.filterName,
    required this.exposureSeconds,
    required this.capturedUtc,
    required this.hfr,
    required this.starCount,
    required this.rating,
    this.syncedAt,
    this.syncTarget,
  });

  factory LibraryFrameItem.fromJson(Map<String, dynamic> json) {
    return LibraryFrameItem(
      id: (json['id'] as String?) ?? '',
      frameType: (json['frame_type'] as String?) ?? 'light',
      filterName: json['filter_name'] as String?,
      exposureSeconds: (json['exposure_seconds'] as num?)?.toDouble() ?? 0,
      capturedUtc: DateTime.tryParse(json['captured_utc'] as String? ?? '') ??
          DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
      hfr: (json['hfr'] as num?)?.toDouble(),
      starCount: (json['star_count'] as num?)?.toInt(),
      syncedAt: DateTime.tryParse(json['synced_at'] as String? ?? ''),
      syncTarget: json['sync_target'] as String?,
      rating: (json['rating'] as num?)?.toInt() ?? 0,
    );
  }
}

/// Full frame detail (`GET /api/v1/frames/{id}`) — the fields the list DTO
/// doesn't carry, for the viewer's metadata strip and tag editor.
class LibraryFrameDetail {
  final String id;
  final int? gain;
  final int? offset;
  // Nullable-ready: the wire is NOT NULL today (an uncooled camera records the
  // 0.0 sentinel — the same anti-pattern §28 removed for gain; the server-side
  // widening pass is tracked in the P1–P5 issue backlog). When it lands, null renders as
  // unknown here with no client change.
  final double? temperatureC;
  final int? focuserPosition;
  final int width;
  final int height;
  final List<String> tags;

  /// A light's guiding while it was exposed and its stars' stretch; null for
  /// other frames and lights with nothing measured.
  final FrameGuiding? guiding;

  const LibraryFrameDetail({
    required this.id,
    required this.gain,
    required this.offset,
    required this.temperatureC,
    required this.focuserPosition,
    required this.width,
    required this.height,
    required this.tags,
    this.guiding,
  });

  factory LibraryFrameDetail.fromJson(Map<String, dynamic> json) {
    return LibraryFrameDetail(
      id: (json['id'] as String?) ?? '',
      gain: (json['gain'] as num?)?.toInt(),
      offset: (json['offset'] as num?)?.toInt(),
      temperatureC: (json['temperature_c'] as num?)?.toDouble(),
      focuserPosition: (json['focuser_position'] as num?)?.toInt(),
      width: (json['width'] as num?)?.toInt() ?? 0,
      height: (json['height'] as num?)?.toInt() ?? 0,
      tags: ((json['tags'] as List?) ?? const [])
          .whereType<String>()
          .toList(growable: false),
      guiding: FrameGuiding.fromJson(json['guiding']),
    );
  }
}

/// §44 tri-state badge input: null = no backup stream configured (no badge —
/// absence must not read as "unprotected"); true only when the frame was
/// confirmed stored on THIS desktop. Sync is per-target: a frame mirrored to
/// another desktop is still pending here (the daemon re-queues it for this
/// hostname), so a bare synced_at must never render as protected. Hostname
/// comparison is case-insensitive to match the daemon's idempotent-reclaim
/// semantics.
bool? frameSyncedForThisDesktop(
  LibraryFrameItem frame, {
  required bool backupConfigured,
  required String hostname,
}) {
  if (!backupConfigured) return null;
  return frame.syncedAt != null &&
      frame.syncTarget != null &&
      frame.syncTarget!.toLowerCase() == hostname.toLowerCase();
}
