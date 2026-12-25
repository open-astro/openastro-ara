import 'dart:math' as math;

import '../services/optimal_sub_api.dart' as api show OptimalSubResult;
import '../state/settings/camera_electronics_state.dart';
import '../state/settings/filter_set_state.dart';
import '../state/settings/optics_settings_state.dart';
import '../state/settings/site_settings_state.dart';
import 'optimal_sub.dart';
import 'star_model.dart' as star_model;

/// NEXTGEN §2/§3/§5 — the CLIENT-side Optimal-Sub resolver, replacing
/// `GET /planning/optimal-sub` per the 2026-07-15 PORT_DECISIONS call. Same
/// merge semantics as the daemon's `OptimalSubOverrides`, sourced from the
/// live (or offline-seeded) settings notifiers instead of the profile store:
///
/// - Filter passband: the named planning filter (case-insensitive, else the
///   one filter of the label's recognised kind, so 'Hα' finds 'Ha') → its
///   bandwidth or kind default; unknown name fails with the SAME actionable
///   message the daemon used; no name → broadband default, tagged assumed.
/// - Electronics: profile value → Tier-0 default, tagged assumed.
/// - Imaging-train geometry: NO honest default — fails with setup guidance.
/// - Sky: the site's Bortle through the one shared sky model.
/// - §3.1 star context (when a target position is supplied): sensor dims
///   (advisory-degrading) + profile seeing (Tier-0 2.5″, tagged).
sealed class LocalOptimalSubOutcome {
  const LocalOptimalSubOutcome();
}

/// A fixable-configuration story — mirrors the daemon's 400 detail strings so
/// the advisor's "Open optics / Open filter set" routing keeps working.
class LocalOptimalSubUnavailable extends LocalOptimalSubOutcome {
  /// What is missing, for a screen that says it in its own words.
  final OptimalSubGap gap;
  final String message;
  const LocalOptimalSubUnavailable(this.gap, this.message);
}

/// What keeps the sub length from being worked out: the site, the optics or the
/// filter set are not loaded, the filter is not in the filter set, or the
/// imaging train has not all its numbers.
enum OptimalSubGap { notLoaded, filter, optics }

class LocalOptimalSubSuccess extends LocalOptimalSubOutcome {
  final api.OptimalSubResult result;
  const LocalOptimalSubSuccess(this.result);
}

const double _maxReducerFactor = 10.0; // TonightSkyOverrides.MaxReducerFactor

/// A section not loaded (null) reads as unset, never as a client default
/// (ADR 0015): [electronics] as the unset sensor (the Tier-0 figures, tagged
/// assumed), [optics] as the incomplete train; with no [site] there is no sky
/// to plan against, and with no [filterSet] nothing known of a named filter, so
/// no figure.
LocalOptimalSubOutcome resolveOptimalSubLocal({
  required OpticsSettings? optics,
  required CameraElectronics? electronics,
  required SiteSettings? site,
  required FilterSetSettings? filterSet,
  String? filterName,
  double? raDeg,
  double? decDeg,
  // #1140 — the Glover noise-tolerance knob; see planningPrefsProvider.
  double noiseTolerancePct = 5.0,
  // #1140 P2 — the rig's sky-model calibration by filter-kind wire token
  // (`SkyModelCalibration.appliedK`); the matched filter's kind picks the k.
  Map<String, double> skyCalibrationK = const {},
}) {
  if (site == null) {
    return const LocalOptimalSubUnavailable(OptimalSubGap.notLoaded,
        'The site is not loaded from your rig — connect to the rig, or plan '
        'from a cached profile.');
  }
  final assumed = <String>[];

  // ── Filter passband: named profile filter → broadband default ────────────
  double bandwidth;
  var k = 1.0;
  final name = filterName?.trim();
  if (name != null && name.isNotEmpty) {
    if (filterSet == null) {
      return const LocalOptimalSubUnavailable(OptimalSubGap.notLoaded,
          'The filter set is not loaded from your rig — connect to the rig, or '
          'plan from a cached profile.');
    }
    final match = filterSet.lookup(name);
    if (match == null) {
      final known = filterSet.filters.isNotEmpty
          ? filterSet.filters.map((f) => "'${f.name}'").join(', ')
          : '(none configured)';
      return LocalOptimalSubUnavailable(OptimalSubGap.filter,
          "Unknown filter '$name' — configured planning filters: $known. "
          'Add it in Settings → Filter set.');
    }
    bandwidth = match.bandwidthNm > 0
        ? match.bandwidthNm
        : match.kind.defaultBandwidthNm;
    k = skyCalibrationK[match.kind.wire] ?? 1.0;
  } else {
    bandwidth = defaultBroadbandBandwidthNm;
    assumed.add('filter_bandwidth_nm');
  }

  // ── Electronics: profile (0/-1 = unset) → Tier-0 default, tagged ─────────
  double readNoise;
  if (electronics != null && electronics.readNoiseE > 0) {
    readNoise = electronics.readNoiseE;
  } else {
    readNoise = defaultReadNoiseE;
    assumed.add('read_noise_e');
  }
  double fullWell;
  if (electronics != null && electronics.fullWellE > 0) {
    fullWell = electronics.fullWellE;
  } else {
    fullWell = defaultFullWellE;
    assumed.add('full_well_e');
  }
  final ePerAdu = math.max(0.0, electronics?.electronsPerAdu ?? 0);
  double qe;
  if (electronics != null && electronics.quantumEfficiencyPeak > 0) {
    qe = electronics.quantumEfficiencyPeak;
  } else {
    qe = defaultQuantumEfficiency;
    assumed.add('quantum_efficiency');
  }

  // ── Imaging-train geometry: NO honest default ─────────────────────────────
  if (optics == null ||
      !(optics.apertureMm.isFinite &&
      optics.apertureMm > 0 &&
      optics.focalLengthMm.isFinite &&
      optics.focalLengthMm > 0 &&
      optics.pixelSizeUm.isFinite &&
      optics.pixelSizeUm > 0)) {
    return LocalOptimalSubUnavailable(
        optics == null ? OptimalSubGap.notLoaded : OptimalSubGap.optics,
        'The imaging train is incomplete — aperture, focal length and pixel '
        'size have no honest defaults. Set them up in Settings → Optics '
        '(including the aperture field).');
  }
  if (!(optics.reducerFactor.isFinite &&
      optics.reducerFactor > 0 &&
      optics.reducerFactor <= _maxReducerFactor)) {
    return LocalOptimalSubUnavailable(OptimalSubGap.optics,
        'The reducer factor (${optics.reducerFactor}) is out of range — set '
        'it in Settings → Optics to a value in (0, $_maxReducerFactor].');
  }

  final input = OptimalSubInput(
    readNoiseE: readNoise,
    fullWellE: fullWell,
    electronsPerAdu: ePerAdu,
    pixelSizeUm: optics.pixelSizeUm,
    apertureMm: optics.apertureMm,
    focalLengthMm: optics.focalLengthMm,
    reducerFactor: optics.reducerFactor,
    quantumEfficiency: qe,
    noiseTolerancePct: noiseTolerancePct,
    skyMagPerArcsec2: effectiveSkyMag(
      bortleClass: site.bortleClass,
      sqmMagPerArcsec2: site.sqmMagPerArcsec2,
    ),
    filterBandwidthNm: bandwidth,
    skyCalibrationK: k,
  );

  var window = computeOptimalSub(input);
  String? starReason;

  // ── §3.1 star-field context (only when a target was supplied) ────────────
  if (raDeg != null && decDeg != null) {
    if (optics.sensorWidthPx < 1 || optics.sensorHeightPx < 1) {
      // Advisory rider degrades; the Glover window still flows.
      starReason = 'Star-count advice needs your sensor dimensions (no '
          'honest default) — set them in Settings → Optics.';
    } else {
      double seeing;
      if (site.typicalSeeingArcsec > 0 && site.typicalSeeingArcsec.isFinite) {
        seeing = site.typicalSeeingArcsec;
      } else {
        seeing = 2.5;
        assumed.add('seeing_arcsec');
      }
      final scale = 206.265 *
          optics.pixelSizeUm /
          (optics.focalLengthMm * optics.reducerFactor);
      final fovDeg2 = (optics.sensorWidthPx * scale / 3600.0) *
          (optics.sensorHeightPx * scale / 3600.0);
      window = star_model.augmentWithStarFloor(
          window, input, seeing, raDeg, decDeg, fovDeg2);
      starReason = window.starReason;
    }
  }

  return LocalOptimalSubSuccess(api.OptimalSubResult(
    skyFluxEPerSecPerPx: window.skyFluxEPerSecPerPx,
    floorSec: window.floorSec,
    ceilingSec: window.ceilingSec,
    viable: window.viable,
    limitingBound: switch (window.limitingBound) {
      OptimalSubBound.readNoiseFloor => 'readnoisefloor',
      OptimalSubBound.saturationCeiling => 'saturationceiling',
      OptimalSubBound.starFloor => 'starfloor',
    },
    recommendedSec: window.recommendedSec,
    assumedDefaults: assumed.isEmpty ? null : assumed,
    starFloorSec: window.starFloorSec,
    starsDetectedPerSub: window.starsDetectedPerSub,
    starsRegistrationPerSub: window.starsRegistrationPerSub,
    starReason: starReason,
  ));
}
