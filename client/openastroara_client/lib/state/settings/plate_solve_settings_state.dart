import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'loaded_section.dart';

import '../../services/profile_api.dart';

/// §37.10 Plate Solving settings. Phase 12h.6i wires the daemon round-
/// trip via [ProfileApi] (`/api/v1/profile/plate-solve`). Local state is
/// the source of truth between syncs.

enum PlateSolveEngine { astap, astrometryNet, platesolve2 }

/// #1589 — the longest wait between plate-solve tries the rig takes, in
/// seconds (10 minutes).
const kMaxRetryDelaySec = 600;

class PlateSolveSettings {
  final PlateSolveEngine engine;
  final String pathOrEndpoint;
  final String indexDownloadPath;
  final double searchRadiusDeg;
  final int downsampleFactor;
  final int timeoutSeconds;
  final bool useBlindFallback;
  final bool centerAfterSlew;
  final bool syncToCoordinates;
  final int maxIterations;
  final double convergenceToleranceArcsec;

  /// #1589 — seconds to wait before trying a failed solve again; 0 = at once.
  final int retryDelaySec;

  // No defaults: the daemon's normalizer is the one owner (ADR 0012, ADR
  // 0015 rule 3), so a value is the rig's copy or the offline cache's.
  const PlateSolveSettings({
    required this.engine,
    required this.pathOrEndpoint,
    required this.indexDownloadPath,
    required this.searchRadiusDeg,
    required this.downsampleFactor,
    required this.timeoutSeconds,
    required this.useBlindFallback,
    required this.centerAfterSlew,
    required this.syncToCoordinates,
    required this.maxIterations,
    required this.convergenceToleranceArcsec,
    required this.retryDelaySec,
  });

  PlateSolveSettings copyWith({
    PlateSolveEngine? engine,
    String? pathOrEndpoint,
    String? indexDownloadPath,
    double? searchRadiusDeg,
    int? downsampleFactor,
    int? timeoutSeconds,
    bool? useBlindFallback,
    bool? centerAfterSlew,
    bool? syncToCoordinates,
    int? maxIterations,
    double? convergenceToleranceArcsec,
    int? retryDelaySec,
  }) =>
      PlateSolveSettings(
        engine: engine ?? this.engine,
        pathOrEndpoint: pathOrEndpoint ?? this.pathOrEndpoint,
        indexDownloadPath: indexDownloadPath ?? this.indexDownloadPath,
        searchRadiusDeg: searchRadiusDeg ?? this.searchRadiusDeg,
        downsampleFactor: downsampleFactor ?? this.downsampleFactor,
        timeoutSeconds: timeoutSeconds ?? this.timeoutSeconds,
        useBlindFallback: useBlindFallback ?? this.useBlindFallback,
        centerAfterSlew: centerAfterSlew ?? this.centerAfterSlew,
        syncToCoordinates: syncToCoordinates ?? this.syncToCoordinates,
        maxIterations: maxIterations ?? this.maxIterations,
        convergenceToleranceArcsec:
            convergenceToleranceArcsec ?? this.convergenceToleranceArcsec,
        retryDelaySec: retryDelaySec ?? this.retryDelaySec,
      );
}

class PlateSolveSettingsNotifier extends SectionNotifier<PlateSolveSettings> {
  void setEngine(PlateSolveEngine e) => edit((c) => c.copyWith(engine: e));

  void setPathOrEndpoint(String s) {
    final v = s.trim();
    if (v.isEmpty) return;
    edit((c) => c.copyWith(pathOrEndpoint: v));
  }

  void setIndexDownloadPath(String s) {
    final v = s.trim();
    if (v.isEmpty) return;
    edit((c) => c.copyWith(indexDownloadPath: v));
  }

  void setSearchRadiusDeg(double v) {
    // 0° wouldn't search anything; 180° is the full sphere from any
    // pointing. Reject out-of-range (per the convention used by every
    // other settings notifier — display-sync snaps the field back).
    if (v <= 0 || v > 180) return;
    edit((c) => c.copyWith(searchRadiusDeg: v));
  }

  void setDownsampleFactor(int v) {
    // 0 = automatic (the daemon picks it from the pixel scale, #1136);
    // 1 = no downsampling; 8 is the practical upper limit before the
    // image is too coarse for star detection. Reject out-of-range.
    if (v < 0 || v > 8) return;
    edit((c) => c.copyWith(downsampleFactor: v));
  }

  void setTimeoutSeconds(int v) {
    if (v <= 0) return;
    edit((c) => c.copyWith(timeoutSeconds: v));
  }

  void setUseBlindFallback(bool v) =>
      edit((c) => c.copyWith(useBlindFallback: v));
  void setCenterAfterSlew(bool v) =>
      edit((c) => c.copyWith(centerAfterSlew: v));
  void setSyncToCoordinates(bool v) =>
      edit((c) => c.copyWith(syncToCoordinates: v));

  void setMaxIterations(int v) {
    if (v < 1) return;
    edit((c) => c.copyWith(maxIterations: v));
  }

  /// #1589 — 0 to [kMaxRetryDelaySec] seconds, the rig's own limit.
  void setRetryDelaySec(int v) {
    if (v < 0) return;
    if (v > kMaxRetryDelaySec) return;
    edit((c) => c.copyWith(retryDelaySec: v));
  }

  void setConvergenceToleranceArcsec(double v) {
    if (v <= 0) return;
    edit((c) => c.copyWith(convergenceToleranceArcsec: v));
  }

  @override
  Future<Tagged<PlateSolveSettings>> fetch(ProfileApi api) =>
      api.getPlateSolveSection();

  @override
  Object? wire(PlateSolveSettings value) => ProfileApi.plateSolveSettingsToJson(value);

  @override
  Future<Tagged<PlateSolveSettings>> send(
    ProfileApi api,
    PlateSolveSettings value,
    String? etag,
  ) => api.putPlateSolveSection(value, ifMatch: etag);
}

final plateSolveSettingsProvider =
    NotifierProvider<
      PlateSolveSettingsNotifier,
      LoadedSection<PlateSolveSettings>
    >(PlateSolveSettingsNotifier.new);
