import 'dart:math' as math;

import 'package:flutter/foundation.dart' show visibleForTesting;

import '../services/bundled_catalogs.dart' show isStarType;
import '../services/dso_catalog_service.dart';
import '../services/tonight_sky_api.dart';
import '../state/settings/camera_electronics_state.dart';
import '../state/settings/filter_set_state.dart';
import '../state/settings/optics_settings_state.dart';
import '../state/settings/site_settings_state.dart';
import 'filter_advice.dart';
import 'dedupe_catalog.dart' show separationArcmin;
import 'imaging_regions.dart';
import 'integration_budget.dart';
import 'optimal_sub.dart';
import 'sky_tonight.dart';
import 'starter_tonight_catalog.dart';
import 'star_model.dart' as stars;

export 'starter_tonight_catalog.dart' show starterTonightCatalog;

/// THE Tonight's Sky ranker (PORT_DECISIONS 2026-07-15 — planning compute
/// lives in the client): a faithful Dart port of the removed daemon
/// `TonightSkyService` (self-contained Meeus math, no ephemeris dependency).
/// Runs unconditionally, connected or not, over the mirrored openngc-dso
/// catalog (dso_catalog_state.dart) — or the daemon's old 20-object starter
/// list as the never-connected last resort.
///
/// Includes the NEXTGEN §1/§3.1 advisory stack (filter advice, optimal-sub
/// figures, star-detectability tags) via the client-side ports in
/// filter_advice.dart / optimal_sub.dart / star_model.dart, fed by the cached
/// filter set + camera electronics. The §36 custom terrain horizon is now
/// honored when the caller passes its points (hydrated per server since the
/// planning-settings bootstrap): visibility gates on the interpolated skyline
/// altitude at the object's azimuth instead of one flat number, so a low
/// eastern horizon FINDS more objects and a tall western treeline correctly
/// drops them. Flat default-horizon altitude gates when no polygon is given.

// ── Design rationale (condensed from the retired TONIGHT_SKY design doc) ──
// * Advise, don't dictate. Nothing with a dark window tonight is hidden: low,
//   short targets sort to the bottom WITH their reason tags. The only drops
//   are "never up tonight" and star rows (they ride in the mirror for search).
// * Inclusion gate: listed iff the object has a non-empty dark window in the
//   ±12 h span — not "above the horizon right now" — so not-yet-risen targets
//   show. MaxAltitudeDeg < horizon is a cheap pre-filter before the scan.
// * Score = Σ weight·q clamped to 0–100, each component emitting a
//   "(+N)" reason so the UI can explain why 90 vs why 40. Framing fit
//   dominates: it is the equipment-aware part (a galaxy at 448 mm is small,
//   Orion at 3000 mm overflows).
// * Missing surface brightness scores neutral, except DrkN (floor — darker
//   than the sky by definition). Photogenic multipliers OCl ×0.85, GCl ×0.95,
//   DrkN ×0.6 keep ~2,100 size-only LDN/Barnard rows from flooding the list.
// * Magnitude-less nebula rows take a photogenic tier from the curated
//   imaging regions (3 ×1.0, 2 ×0.9, 1 ×0.7; unlisted emission ×0.5, unlisted
//   PN/RfN/SNR floor at tier 1); an anchored Sharpless row is replaced by
//   its NGC/IC twin or region, never listed beside it.
// * vdB rows carry the illuminating STAR's V-Mag, not the nebula's: the
//   loader drops it so they rank as photometry-less reflection nebulae.
// * Filter reality: emission target with no narrowband glass ×0.85 (×0.75
//   under Bortle ≥ 5); narrowband in the set ×1.05; continuum untouched.
// * RemainingHours = max(0, windowEnd − max(now, windowStart)), always
//   ≤ IntegrationHours.
// * Enums go on the wire all-lowercase (§60.6: toosmall/good/toobig).
// * Moon (#1176): a post-sum multiplier like the filter factor, never a sixth
//   weight. 1 − maxPenalty × illuminated × moonUpFraction × proximity, with
//   maxPenalty 20% (10% when the filter set holds narrowband glass) and
//   proximity falling linearly from 1 at 0° to 0 at 60° from the target.
// * Optional magnitude floor (off by default): drops targets with a
//   catalogued magnitude fainter than the floor; magnitude-less rows stay.

// ── Score weights / thresholds (ported from the removed daemon
//    TonightSkyService) ─────────────────────────────────────────────
const double _framingWeight = 35.0;
const double _hoursWeight = 25.0;
const double _altitudeWeight = 20.0;
const double _surfaceBrightnessWeight = 12.0;
const double _magnitudeWeight = 8.0;
// §36.8 framing tiers (framing review, 2026-07-17): ratio = object major axis
// ÷ short FOV side. "Fills frame" is reserved for targets that genuinely
// dominate (≥40%); 15–40% is an honest "good fit" (full-ish points, ramping);
// under 15% the rig is mismatched and the score should say so. 0.15 and 0.40
// are the maintainer's settled values (#1176), not parked.
const double _framingTooSmallRatio = 0.15;
const double _framingFillsRatio = 0.40;
const double _framingTooBigRatio = 0.80;
// Q at the bottom of the good-fit ramp (ratio == tooSmall boundary).
const double _framingGoodFitFloorQ = 0.70;
const double _framingFloorQ = 0.15;
// #1176 moon factor: max score cut, halved when the filter set has narrowband
// glass (it cuts through moonlight); proximity reaches 0 at this separation.
const double _moonMaxPenalty = 0.20;
const double _moonMaxPenaltyNarrowband = 0.10;
const double _moonFullSeparationDeg = 60.0;
const double _hoursSaturationHours = 6.0;
const double _sbContrastSpanMag = 4.0;
const double _sbFloorQ = 0.15;
const double _magFaintFloor = 12.0;
// Photogenic-type multipliers (post-sum, advisory-sized — see the adjustment
// block). Dark nebulae get the steepest: with no photometry at all they'd
// otherwise tie the best emission targets on geometry alone.
const double _darkNebulaFactor = 0.6;
// Emission rows with no photometry and no curated tier — see
// imaging_regions.photogenicTier.
const double _unknownFieldFactor = 0.5;


/// Rank the starter catalog for [site] + [optics] at [atUtc], mirroring the
/// daemon's inclusion gate (a non-star object is listed iff it has a
/// non-empty dark window in ±12 h; star rows — `WR*`, `*`, `**` — are never
/// ranked, they ride in the mirror for the search) and 0–100 score. Returns
/// highest-worth first, capped at [limit]; id breaks exact ties.
List<TonightSkyObject> computeTonightSkyLocal({
  required SiteSettings site,
  // ADR 0015: null when the section is not loaded (no FOV, no sub advice).
  required OpticsSettings? optics,
  required DateTime atUtc,
  FilterSetSettings filterSet = const FilterSetSettings(filters: []),
  CameraElectronics? electronics,
  List<PlanningDso>? catalog,

  /// §36 custom terrain skyline as (azimuthDeg, altitudeDeg) vertices —
  /// visibility gates on the interpolated altitude at the object's azimuth
  /// when non-empty AND the site has `useCustomHorizon` on. Null/empty (or
  /// the toggle off) falls back to the flat [SiteSettings.defaultHorizonAltitudeDeg].
  List<(double, double)>? customHorizon,
  int mosaicTilesX = 1,
  int mosaicTilesY = 1,
  int limit = 10,

  /// #1140 — the Glover noise-tolerance knob (percent of stack noise the
  /// read noise may add; 5 is the classic figure). A client-local planning
  /// preference, so the ranker takes it as an input.
  double noiseTolerancePct = 5.0,

  /// #1140 P2 — the rig's sky-model calibration by filter-kind wire token
  /// (`SkyModelCalibration.appliedK`); a kind not in the map uses 1.0. Plain
  /// data so it crosses into the ranking isolate.
  Map<String, double> skyCalibrationK = const {},

  /// #1176 — hide targets with a catalogued magnitude fainter than this;
  /// null = off. Magnitude-less targets always stay.
  double? magnitudeFloor,

  /// Tonight's Best: score for the rest of tonight. The hours that count are
  /// those above [kRankMinAltDeg] from now to dawn, not the whole night's, and
  /// a target with less than an hour of them left falls back.
  bool restOfNight = false,
}) {
  // The curated imaging-regions layer (realistic extents + evocative names for
  // the famous complexes, plus region-scale fields with no catalog anchor)
  // rides on top of whichever catalog is in play — see imaging_regions.dart.
  final objects = applyImagingRegions(
    (catalog == null || catalog.isEmpty) ? starterTonightCatalog : catalog,
  );
  final at = atUtc.toUtc();
  final skyline =
      (site.useCustomHorizon &&
          customHorizon != null &&
          customHorizon.isNotEmpty)
      ? _HorizonSkyline(customHorizon)
      : null;
  // With a skyline, the FLAT pre-filter bar is its lowest vertex (an object
  // that never clears even the lowest terrain can be dropped early); the real
  // per-azimuth check happens in the sample loop.
  final horizon = skyline?.minAltitudeDeg ?? site.defaultHorizonAltitudeDeg;
  final lat = site.latitudeDeg;
  final lon = site.longitudeDeg;
  final lst0 = localSiderealTimeDeg(at, lon);
  final fov = _fovArcmin(optics, mosaicTilesX, mosaicTilesY);
  final span = restOfNight ? restOfNightSpan(site, at) : null;

  final (anchor, sampleUtc, sampleLstDeg, sunIsDown) = nightSampleGrid(site, at);
  final sampleCount = sampleUtc.length;
  final darkIndices = [
    for (var i = 0; i < sampleCount; i++)
      if (sunIsDown[i]) i,
  ];
  final darkTimes = List<DateTime>.unmodifiable(
    darkIndices.map((i) => sampleUtc[i]),
  );
  final altitudeSines = List<double>.filled(sampleCount, 0);
  final sinHorizon = math.sin(deg2rad(horizon));

  // Moon grid (feeds the post-sum moon factor, #1176, and the chip). "Up"
  // uses the TRUE horizon: moonlight washes the sky whenever
  // the moon is up at all.
  final moonRaDeg = List<double>.filled(sampleCount, 0);
  final moonDecDeg = List<double>.filled(sampleCount, 0);
  final moonUp = List<bool>.filled(sampleCount, false);
  for (var i = 0; i < sampleCount; i++) {
    final m = moonEquatorialDeg(sampleUtc[i]);
    moonRaDeg[i] = m.$1;
    moonDecDeg[i] = m.$2;
    moonUp[i] =
        altitudeFromHourAngleDeg(m.$2, lat, mod360(sampleLstDeg[i] - m.$1)) >
        0.0;
  }
  // Illumination at the anchor (tonight's midnight when planning by day) so
  // the advisory matches the night being scored, not the daytime moment.
  final moonIlluminationPct = (moonIlluminatedFraction(anchor) * 100.0)
      .roundToDouble();

  // NEXTGEN §1/§3.1 advisory inputs — mirrors the server's Rank preamble.
  // Advice degrades gracefully: empty filter set → no advice; unset
  // electronics/aperture → no optimal-sub figure (deliberately NO Tier-0
  // fallback here, matching the tonight list's stricter contract).
  final exposureConfigured =
      electronics != null &&
      optics != null &&
      electronics.readNoiseE > 0 &&
      electronics.fullWellE > 0 &&
      optics.apertureMm > 0 &&
      optics.focalLengthMm > 0 &&
      optics.pixelSizeUm > 0 &&
      optics.reducerFactor > 0;
  final sky = SkyState(
    bortleClass: site.bortleClass,
    sqmMagPerArcsec2: site.sqmMagPerArcsec2,
  );
  final skyMag = sky.skyMag;
  // Per-approach memo: (rounded floor for display, unrounded recommendation,
  // the assembled input for the star-count tag, the sub a plan takes).
  final electronicsLoaded = electronics, opticsLoaded = optics;
  final adviceMemo =
      <TonightFilterAdvice, (double?, double, OptimalSubInput?, double?)>{};
  (double?, double, OptimalSubInput?, double?) adviceFor(
    TonightFilterAdvice approach,
  ) {
    return adviceMemo.putIfAbsent(approach, () {
      final filter = representativeFilter(filterSet, approach);
      if (!exposureConfigured || filter == null) return (null, 0, null, null);
      // Both loaded: exposureConfigured checks them.
      final electronics = electronicsLoaded!, optics = opticsLoaded!;
      final input = OptimalSubInput(
        readNoiseE: electronics.readNoiseE,
        fullWellE: electronics.fullWellE,
        electronsPerAdu: math.max(0, electronics.electronsPerAdu),
        pixelSizeUm: optics.pixelSizeUm,
        apertureMm: optics.apertureMm,
        focalLengthMm: optics.focalLengthMm,
        reducerFactor: optics.reducerFactor,
        quantumEfficiency: electronics.quantumEfficiencyPeak > 0
            ? electronics.quantumEfficiencyPeak
            : defaultQuantumEfficiency,
        skyMagPerArcsec2: skyMag,
        filterBandwidthNm: effectiveBandwidthNm(filter),
        noiseTolerancePct: noiseTolerancePct,
        skyCalibrationK: skyCalibrationK[filter.kind.wire] ?? 1.0,
      );
      final result = computeOptimalSub(input);
      return (
        result.recommendedSec.roundToDouble(),
        result.recommendedSec,
        input,
        plannedSub(
          recommendedSec: result.recommendedSec,
          ceilingSec: result.ceilingSec,
        ).seconds,
      );
    });
  }

  // §3.1 star-detectability tag inputs: SINGLE-FRAME field (registration is
  // per sub) + the profile-snapshot seeing. Advisory-degrading throughout.
  final singleFrame = _fovArcmin(optics);
  final singleFrameFovDeg2 = singleFrame.$1 / 60.0 * (singleFrame.$2 / 60.0);
  final seeingArcsec = site.typicalSeeingArcsec;
  final starTagAvailable =
      exposureConfigured &&
      singleFrameFovDeg2.isFinite &&
      singleFrameFovDeg2 > 0 &&
      seeingArcsec.isFinite &&
      seeingArcsec > 0;
  final mLimMemo = <TonightFilterAdvice, double?>{};
  double? registrationMLimFor(TonightFilterAdvice approach) {
    return mLimMemo.putIfAbsent(approach, () {
      final (_, recommendedSec, input, _) = adviceFor(approach);
      if (!starTagAvailable || input == null || recommendedSec <= 0) {
        return null;
      }
      return stars.limitingMagnitude(
        input,
        recommendedSec,
        seeingArcsec,
        snrThreshold: stars.registrationSnr,
      );
    });
  }

  final scored = <(double, TonightSkyObject)>[];
  final up = List<bool>.filled(sampleCount, false);
  for (final o in objects) {
    // Stars are culled before they reach the planning catalog (planningCull),
    // but the daemon mirror rows bypass that cull — a server-side package the
    // bundle does not know is appended uncut — so the gate is repeated here
    // for that path. A star has no field to frame; "size unknown" would score
    // it neutral, ahead of honestly-small galaxies (review #1105).
    if (isStarType(o.type)) continue;
    if (magnitudeFloor != null &&
        o.magnitude != null &&
        o.magnitude! > magnitudeFloor) {
      continue;
    }
    // Pre-filter: never clears the horizon at upper culmination → never up.
    final peakAltDeg = maxAltitudeDeg(o.decDeg, lat);
    if (peakAltDeg < horizon) continue;

    final target = TargetPosition(o.raDeg, o.decDeg, site);
    for (var i = 0; i < sampleCount; i++) {
      final hDeg = sampleLstDeg[i] - o.raDeg;
      final hRad = deg2rad(hDeg);
      final cosH = math.cos(hRad);
      final sinAlt = target.altitudeSine(cosH);
      altitudeSines[i] = sinAlt;
      if (skyline == null) {
        up[i] = sinAlt >= sinHorizon && sunIsDown[i];
      } else if (!sunIsDown[i] || sinAlt < skyline.sinMinAltitude) {
        up[i] = false; // below even the lowest terrain — no azimuth needed
      } else {
        final azDeg = target.azimuthDeg(hRad, cosH);
        final altDeg = altitudeDegreesFromSine(sinAlt);
        up[i] = altDeg >= skyline.altitudeAt(azDeg);
      }
    }

    final run = _longestRun(up);
    if (run.$1 < 0) continue; // no dark window tonight (the star skip above is the other drop)

    final windowStart = sampleUtc[run.$1];
    // Each up-sample stands for its whole 5-min slot; the exclusive upper
    // bound is one step past the last up-sample (a single-sample window must
    // not report 0 h).
    final windowEnd = sampleUtc[run.$2].add(
      const Duration(minutes: skySampleStepMinutes),
    );
    final integrationHours = windowEnd.difference(windowStart).inMinutes / 60.0;
    final remainStart = at.isAfter(windowStart) ? at : windowStart;
    final remainingHours = math.max(
      0.0,
      windowEnd.difference(remainStart).inMinutes / 60.0,
    );

    // Transit nearest atUtc: hour angle reaches 0 at the sidereal rate.
    final h0 = mod360(lst0 - o.raDeg);
    final transitUtc = nearestTransitUtc(at, h0);

    final altNow = altitudeFromHourAngleDeg(o.decDeg, lat, h0);
    final hoursLeft = span == null
        ? null
        : hoursAboveInSpan(
            span,
            o.raDeg,
            o.decDeg,
            site,
            floorDeg: kRankMinAltDeg,
          );
    final (score, framing, reasons, hoursScore) = _scoreObject(
      o,
      fov.$1,
      fov.$2,
      peakAltDeg,
      integrationHours,
      sky,
      hoursLeft: hoursLeft,
    );

    // Moon context over THIS window (separation at the midpoint).
    var moonUpCount = 0;
    for (var i = run.$1; i <= run.$2; i++) {
      if (moonUp[i]) moonUpCount++;
    }
    final moonUpFraction = moonUpCount / (run.$2 - run.$1 + 1);
    final mid = (run.$1 + run.$2) ~/ 2;
    final moonSeparationDeg = angularSeparationDeg(
      o.raDeg,
      o.decDeg,
      moonRaDeg[mid],
      moonDecDeg[mid],
    );
    final moonAltMidDeg = altitudeFromHourAngleDeg(
      moonDecDeg[mid],
      lat,
      mod360(sampleLstDeg[mid] - moonRaDeg[mid]),
    );

    // NEXTGEN §1 filter advice + §3.1 star tag — same zero-point reason
    // pattern as the server: visible in the "Why?" breakdown, never a score
    // input.
    TonightFilterAdvice? advice;
    String? adviceReason;
    double? optimalSubS;
    double? plannedSubS;
    final adviceLines = <String>[];
    final advised = adviseFilter(classifyEmission(o.type), filterSet, sky);
    if (advised != null) {
      advice = advised.$1;
      adviceReason = advised.$2;
      optimalSubS = adviceFor(advised.$1).$1;
      plannedSubS = adviceFor(advised.$1).$4;
      adviceLines.add('${_adviceTag(advised.$1)} recommended (+0)');
      final mLim = registrationMLimFor(advised.$1);
      final subS = optimalSubS;
      if (mLim != null && subS != null) {
        final galLat = stars.galacticLatitudeDeg(o.raDeg, o.decDeg);
        final starsPerSub =
            stars.cumulativeStarsPerDeg2(mLim, galLat) * singleFrameFovDeg2;
        if (starsPerSub < stars.minRegistrationStars) {
          adviceLines.add(
            '~${starsPerSub.toStringAsFixed(0)} stars/sub at '
            '${_shortNum(subS)} s — thin for registration (+0)',
          );
        }
      }
    }

    // §36.8 framing review round 2 — two gentle multiplicative adjustments so
    // the ordering matches how imagers actually pick targets:
    //  * Photogenic-type factor: sparse OPEN clusters rarely make compelling
    //    images next to nebulae/galaxies — modest discount (globulars less
    //    so). Advisory-sized on purpose: they stay listed, just ranked down.
    //  * Filter-capability factor: an emission-line target with narrowband
    //    (or duo/tri) glass in the wheel is MORE shootable than the raw score
    //    says (light pollution / moon resilience); the same target with a
    //    broadband-only filter set is less so.
    var adjusted = score;
    final hasNarrowband = filterSet.filters.any(
      (f) =>
          f.kind == FilterKind.ha ||
          f.kind == FilterKind.oiii ||
          f.kind == FilterKind.sii ||
          f.kind == FilterKind.duo ||
          f.kind == FilterKind.tri,
    );
    final adjustReasons = <String>[];
    if (o.type == 'OCl') {
      adjusted *= 0.85;
      adjustReasons.add(
        'open cluster — usually better visual than imaging '
        'targets (−15%)',
      );
    } else if (o.type == 'GCl') {
      adjusted *= 0.95;
      adjustReasons.add('globular cluster (−5%)');
    } else if (o.type == 'DrkN') {
      // ~2,100 LDN + Barnard rows carry a size and nothing else, so every one
      // that transits high scored a flat 90 and the 30-slot list was nothing
      // but dark nebulae. They're real (dark-site, long broadband) targets,
      // so they stay listed — just below anything with actual photometry.
      adjusted *= _darkNebulaFactor;
      adjustReasons.add(
        'dark nebula — a silhouette target that needs a dark sky and long '
        'broadband integration (−40%)',
      );
    } else if (_isTieredType(o.type) &&
        o.magnitude == null &&
        o.surfaceBrightness == null) {
      // Nebula rows with NO photometry, whatever catalog they came from:
      // the Sharpless package (313 rows) carries none at all, and OpenNGC
      // has magnitude-less nebulae too. A faint smudge that is mostly stars
      // scored a flat 90 on size alone — "there is nothing there to image
      // but stars". A curated tier (or membership in the curated regions
      // layer) says which of them imagers actually frame; the rest are
      // discounted hard. PN / RfN / SNR rows (all 86 Abell planetaries, the
      // vdB reflection nebulae, OpenNGC's photometry-less remnants) used to
      // skip this block and keep the 0.5 neutral on BOTH terms — ranking
      // above fields with real photometry. They are real but faint,
      // specialist targets, so unlisted ones take the tier-1 floor rather
      // than the emission "unknown field" discount (#1141).
      switch (photogenicTierOf(o.id) ?? _typeFloorTier(o.type)) {
        case 3:
          adjustReasons.add('a showpiece imaging field (+0)');
        case 2:
          adjusted *= 0.9;
          adjustReasons.add('a good imaging field (−10%)');
        case 1:
          adjusted *= 0.7;
          adjustReasons.add('a faint, specialist field (−30%)');
        default:
          adjusted *= _unknownFieldFactor;
          adjustReasons.add(
            'no photometry and not a known imaging field — often just a '
            'faint glow among stars (−50%)',
          );
      }
    }
    if (classifyEmission(o.type) == EmissionClass.emissionLine) {
      if (hasNarrowband) {
        adjusted *= 1.05;
        adjustReasons.add('emission target + narrowband in your wheel (+5%)');
      } else {
        // No narrowband glass — an EMPTY filter set counts too (a bare OSC
        // or DSLR; before, it was silently scored as if it had Hα). Under a
        // bright sky the gap widens: unfiltered emission through Bortle 5+
        // is the hardest thing a broadband camera can be pointed at.
        final bright = sky.bortle >= brightSkyBortle;
        adjusted *= bright ? 0.75 : 0.85;
        adjustReasons.add(
          filterSet.filters.isEmpty
              ? 'emission target with no narrowband filter (OSC/broadband'
                    '${bright ? ', ${sky.label} sky) (−25%)' : ') (−15%)'}'
              : 'emission target but no narrowband filter in your set'
                    '${bright ? ' under a ${sky.label} sky (−25%)' : ' (−15%)'}',
        );
      }
    }
    if (hoursLeft != null && hoursLeft < 1) {
      adjusted *= hoursLeft;
      adjustReasons.add(
        hoursLeft <= 0
            ? 'not above ${kRankMinAltDeg.round()}° for the rest of tonight '
                  '(−100%)'
            : 'under an hour left tonight '
                  '(−${((1 - hoursLeft) * 100).round()}%)',
      );
    }
    // #1176 moon factor, applied with the other post-sum multipliers.
    final moonFactor = tonightMoonFactor(
      illuminatedFraction: moonIlluminationPct / 100.0,
      moonUpFraction: moonUpFraction,
      separationDeg: moonSeparationDeg,
      narrowband: hasNarrowband,
    );
    adjusted *= moonFactor;
    final moonCutPct = ((1.0 - moonFactor) * 100.0).round();
    final finalScore = adjusted.clamp(0.0, 100.0);

    // §Integration Budget P3 - the tiered "how many hours from YOUR sky"
    // line for the advised approach (INTEGRATION_BUDGET; validated
    // against the Texas NGC 6188 campaign). Needs the advised approach's
    // flux input AND a catalog surface brightness; degrades to null.
    String? integrationBudgetLine;
    double? budgetFullHours;
    IntegrationBudget? budgetRecord;
    if (advised != null && o.surfaceBrightness != null) {
      final budgetInput = adviceFor(advised.$1).$3;
      if (budgetInput != null) {
        final budget = computeIntegrationBudget(
          input: budgetInput,
          surfaceBrightnessMagArcsec2: o.surfaceBrightness!,
          peakAltitudeDeg: peakAltDeg,
          moonIlluminatedFraction: moonIlluminationPct / 100.0,
          moonAltitudeDeg: moonAltMidDeg,
          moonSeparationDeg: moonSeparationDeg,
        );
        budgetFullHours = budget.full.practical ? budget.full.hours : null;
        budgetRecord = budget;
        integrationBudgetLine = budget.moonBrighteningMag >= 0.3
            ? '${budget.display} (tonight\'s moon costs '
                  '${budget.moonBrighteningMag.toStringAsFixed(1)} mag)'
            : budget.display;
      }
    }

    final allReasons = [
      ...reasons,
      ...adjustReasons,
      ...adviceLines,
      if (moonUpFraction > 0)
        'moon ${moonSeparationDeg.toStringAsFixed(0)}° away, '
            '${moonIlluminationPct.toStringAsFixed(0)}% lit '
            '(${moonCutPct > 0 ? '−$moonCutPct%' : '+0'})'
      else
        'moonless window (+0)',
      // §37.5 soft-warning altitude — advisory only, mirrors the daemon.
      if (site.softWarningAltitudeDeg > 0 &&
          peakAltDeg < site.softWarningAltitudeDeg)
        'stays below your ${site.softWarningAltitudeDeg.toStringAsFixed(0)}° '
            'soft-altitude mark (+0)',
      // Make the offline provenance visible in the "Why?" breakdown.
      'offline ranking — starter catalog, cached site (+0)',
    ];

    scored.add((
      finalScore,
      TonightSkyObject(
        id: o.id,
        name: o.name,
        type: o.type,
        aliases: o.aliases,
        magnitude: o.magnitude,
        raDeg: o.raDeg,
        decDeg: o.decDeg,
        altitudeDeg: double.parse(altNow.toStringAsFixed(1)),
        maxAltitudeDeg: double.parse(peakAltDeg.toStringAsFixed(1)),
        sizeMajArcmin: o.sizeMajArcmin,
        sizeMinArcmin: o.sizeMinArcmin,
        posAngleDeg: o.posAngleDeg,
        surfaceBrightness: o.surfaceBrightness,
        windowStartUtc: windowStart,
        windowEndUtc: windowEnd,
        transitUtc: transitUtc,
        integrationHours: double.parse(integrationHours.toStringAsFixed(2)),
        remainingHours: double.parse(remainingHours.toStringAsFixed(2)),
        hoursLeft: hoursLeft ?? 0,
        track: TargetTrack.fromAltitudeSamples(
          target,
          darkTimes,
          darkIndices.map((i) => altitudeSines[i]),
          slotWidth: const Duration(minutes: skySampleStepMinutes),
        ),
        framing: framing,
        score: double.parse(finalScore.toStringAsFixed(1)),
        // The multiplicative adjustments scale the whole score, so the
        // hours-free remainder scales by the same finalScore/score ratio.
        integrationBudget: integrationBudgetLine,
        budgetFullHours: budgetFullHours,
        budget: budgetRecord,
        hoursFreeScore: score > 0
            ? double.parse(
                (finalScore * (score - hoursScore) / score).toStringAsFixed(1),
              )
            : 0,
        scoreReasons: allReasons,
        filterAdvice: advice,
        adviceReason: adviceReason,
        optimalSubS: optimalSubS,
        plannedSubS: plannedSubS,
        moonSeparationDeg: double.parse(moonSeparationDeg.toStringAsFixed(1)),
        moonIlluminationPct: moonIlluminationPct,
        moonUpFraction: double.parse(moonUpFraction.toStringAsFixed(2)),
      ),
    ));
  }

  scored.sort((a, b) {
    final c = b.$1.compareTo(a.$1);
    return c != 0 ? c : a.$2.id.compareTo(b.$2.id);
  });
  final capped = limit > 0 && scored.length > limit
      ? scored.sublist(0, limit)
      : scored;
  return [for (final s in capped) s.$2];
}

/// Whether a person would take two ranked rows for one target: one common name
/// in one spot of the sky. The catalog keeps NGC 2238 and NGC 2239 as rows of
/// their own, and both are the Rosette Nebula.
bool isSameTarget(TonightSkyObject a, TonightSkyObject b) =>
    a.name == b.name &&
    separationArcmin(a.raDeg, a.decDeg, b.raDeg, b.decDeg) <= 60;

/// [ranked] for a list to show or plan from: each target once, as its first
/// row. The ranking itself keeps every row, so a lookup by designation still
/// gets that row's own place.
List<TonightSkyObject> oneRowPerTarget(Iterable<TonightSkyObject> ranked) {
  final out = <TonightSkyObject>[];
  for (final o in ranked) {
    if (!out.any((kept) => isSameTarget(kept, o))) out.add(o);
  }
  return out;
}

/// #1176 moon multiplier: 1 − maxPenalty × lit × moonUpFraction × proximity;
/// proximity = clamp((60 − separation) / 60, 0, 1).
@visibleForTesting
double tonightMoonFactor({
  required double illuminatedFraction,
  required double moonUpFraction,
  required double separationDeg,
  required bool narrowband,
}) {
  final proximity =
      ((_moonFullSeparationDeg - separationDeg) / _moonFullSeparationDeg).clamp(
        0.0,
        1.0,
      );
  return 1.0 -
      (narrowband ? _moonMaxPenaltyNarrowband : _moonMaxPenalty) *
          illuminatedFraction *
          moonUpFraction *
          proximity;
}

// ── Scoring (port of ScoreObject) ──────────────────────────────────────────

(double, TonightFraming, List<String>, double) _scoreObject(
  PlanningDso o,
  double fovWidthArcmin,
  double fovHeightArcmin,
  double peakAltDeg,
  double integrationHours,
  SkyState sky, {
  double? hoursLeft,
}) {
  final reasons = <String>[];

  // 1. Framing fit (dominant) — full parity with the daemon now that the
  //    cached catalog carries sizes; the starter list (no sizes) stays Unknown.
  final framing = _classifyFraming(
    o.sizeMajArcmin,
    fovWidthArcmin,
    fovHeightArcmin,
  );
  double framingQ;
  String framingTag;
  if (framing == TonightFraming.unknown) {
    framingQ = 0.5; // neutral — no size to judge
    framingTag = 'size unknown';
  } else {
    final ratio = o.sizeMajArcmin! / math.min(fovWidthArcmin, fovHeightArcmin);
    switch (framing) {
      case TonightFraming.good:
        framingQ = 1.0;
        framingTag = 'fills the frame';
      case TonightFraming.goodFit:
        // Ramp 0.70 → 1.0 across the 15–40% band: a clear, worthwhile target
        // that would still benefit from a longer focal length.
        framingQ =
            _framingGoodFitFloorQ +
            (1.0 - _framingGoodFitFloorQ) *
                (ratio - _framingTooSmallRatio) /
                (_framingFillsRatio - _framingTooSmallRatio);
        framingTag = 'good fit in frame';
      case TonightFraming.tooSmall:
        // Ramp toward the good-fit floor as the object approaches 15%.
        framingQ = math.max(
          _framingFloorQ,
          _framingGoodFitFloorQ * ratio / _framingTooSmallRatio,
        );
        framingTag = 'small in frame';
      default: // tooBig
        framingQ = math.max(_framingFloorQ, _framingTooBigRatio / ratio);
        framingTag = 'overflows the frame';
    }
  }
  final framingScore = _framingWeight * framingQ;
  reasons.add('$framingTag (+${framingScore.toStringAsFixed(0)})');

  // 2. Integration hours — linear ramp saturating at 6 h.
  final h = hoursLeft ?? integrationHours;
  final hoursScore = _hoursWeight * (h / _hoursSaturationHours).clamp(0.0, 1.0);
  final hoursLabel = h == h.roundToDouble()
      ? h.toStringAsFixed(0)
      : h.toStringAsFixed(1);
  reasons.add(
    '$hoursLabel h '
    '${hoursLeft == null ? 'dark window' : 'left above ${kRankMinAltDeg.round()}° tonight'} '
    '(+${hoursScore.toStringAsFixed(0)})',
  );

  // 3. Peak altitude — sin(peak alt) tracks 1/airmass.
  final altScore =
      _altitudeWeight * math.max(0.0, math.sin(deg2rad(peakAltDeg)));
  reasons.add(
    'peak ${peakAltDeg.toStringAsFixed(0)}° (+${altScore.toStringAsFixed(0)})',
  );

  // 4. Surface brightness vs the Bortle sky — penalised, never zeroed.
  double sbQ;
  String sbTag;
  final sb = o.surfaceBrightness;
  if (sb != null) {
    final contrastMag = sky.skyMag - sb;
    sbQ = ((contrastMag + _sbContrastSpanMag) / _sbContrastSpanMag).clamp(
      _sbFloorQ,
      1.0,
    );
    sbTag = contrastMag >= 0
        ? 'bright for ${sky.label} sky'
        : 'faint for ${sky.label} sky';
  } else if (o.type == 'DrkN') {
    // A dark nebula is a silhouette: by definition darker than the sky behind
    // it, so "unknown" must not read as average. The LDN/Barnard rows carry
    // only a size — scored neutral here they tie the brightest HII regions.
    sbQ = _sbFloorQ;
    sbTag = 'dark nebula — no surface brightness, a silhouette on the sky';
  } else {
    sbQ = 0.5;
    sbTag = 'surface brightness unknown';
  }
  final sbScore = _surfaceBrightnessWeight * sbQ;
  reasons.add('$sbTag (+${sbScore.toStringAsFixed(0)})');

  // 5. Integrated magnitude — brighter nudged up, saturating at mag 12.
  // Objects with NO magnitude (dark nebulae, HII regions) score neutral here —
  // their worth was already judged by size/surface brightness above, and a
  // missing number must not read as "faintest possible".
  final m = o.magnitude;
  final magQ = m == null
      ? 0.5
      : ((_magFaintFloor - m) / _magFaintFloor).clamp(0.0, 1.0);
  final magScore = _magnitudeWeight * magQ;
  if (m == null) {
    reasons.add('no integrated magnitude (+${magScore.toStringAsFixed(0)})');
  } else {
    final magLabel = m == m.roundToDouble()
        ? m.toStringAsFixed(0)
        : m.toStringAsFixed(1);
    reasons.add('mag $magLabel (+${magScore.toStringAsFixed(0)})');
  }

  final score = (framingScore + hoursScore + altScore + sbScore + magScore)
      .clamp(0.0, 100.0);
  return (score, framing, reasons, hoursScore);
}

TonightFraming _classifyFraming(
  double? sizeMajArcmin,
  double fovWidthArcmin,
  double fovHeightArcmin,
) {
  if (sizeMajArcmin == null ||
      sizeMajArcmin <= 0 ||
      fovWidthArcmin.isNaN ||
      fovHeightArcmin.isNaN) {
    return TonightFraming.unknown;
  }
  final minFov = math.min(fovWidthArcmin, fovHeightArcmin);
  if (minFov <= 0) return TonightFraming.unknown;
  final ratio = sizeMajArcmin / minFov;
  if (ratio < _framingTooSmallRatio) return TonightFraming.tooSmall;
  if (ratio > _framingTooBigRatio) return TonightFraming.tooBig;
  return ratio >= _framingFillsRatio
      ? TonightFraming.good
      : TonightFraming.goodFit;
}

/// The single-frame FOV (width, height arcmin) of the configured optical
/// train, or null when the train isn't configured enough to know. Public
/// for the framing overlays drawn on target previews. Null too while the
/// optics are not loaded ([optics] null).
(double, double)? opticsFovArcmin(OpticsSettings? optics) {
  final (w, h) = _fovArcmin(optics);
  return w.isNaN || h.isNaN ? null : (w, h);
}

/// FOV (arcmin) of the optical train, enlarged by the mosaic tile count per
/// axis; (NaN, NaN) when unconfigured or not loaded.
(double, double) _fovArcmin(
  OpticsSettings? optics, [
  int mosaicTilesX = 1,
  int mosaicTilesY = 1,
]) {
  if (optics == null) return (double.nan, double.nan);
  final effectiveFocalMm = optics.focalLengthMm * optics.reducerFactor;
  if (effectiveFocalMm <= 0 ||
      optics.pixelSizeUm <= 0 ||
      optics.sensorWidthPx <= 0 ||
      optics.sensorHeightPx <= 0) {
    return (double.nan, double.nan);
  }
  final pixelScaleArcsec = 206.265 * optics.pixelSizeUm / effectiveFocalMm;
  return (
    optics.sensorWidthPx * pixelScaleArcsec / 60.0 * math.max(1, mosaicTilesX),
    optics.sensorHeightPx * pixelScaleArcsec / 60.0 * math.max(1, mosaicTilesY),
  );
}

/// Longest contiguous run of true, inclusive (start, end); (−1, −1) if none.
(int, int) _longestRun(List<bool> flags) {
  var bestStart = -1, bestEnd = -1, curStart = -1;
  for (var i = 0; i < flags.length; i++) {
    if (flags[i] && curStart < 0) curStart = i;
    final runEnds = curStart >= 0 && (!flags[i] || i == flags.length - 1);
    if (runEnds) {
      final curEnd = flags[i] ? i : i - 1;
      if (bestStart < 0 || curEnd - curStart > bestEnd - bestStart) {
        bestStart = curStart;
        bestEnd = curEnd;
      }
      curStart = -1;
    }
  }
  return (bestStart, bestEnd);
}

/// §36 custom terrain skyline: sorted (azimuth, altitude) vertices with
/// wrap-around linear interpolation (the daemon interpolates the same way).
class _HorizonSkyline {
  final List<(double, double)> _sorted;
  final double minAltitudeDeg;
  final double sinMinAltitude;

  _HorizonSkyline(List<(double, double)> vertices)
    : _sorted = vertices.map((v) => (mod360(v.$1), v.$2)).toList()
        ..sort((a, b) => a.$1.compareTo(b.$1)),
      minAltitudeDeg = vertices
          .map((v) => v.$2)
          .reduce((a, b) => a < b ? a : b),
      sinMinAltitude = math.sin(
        deg2rad(vertices.map((v) => v.$2).reduce((a, b) => a < b ? a : b)),
      );

  /// Interpolated skyline altitude at [azDeg] (0–360, wrapping north).
  double altitudeAt(double azDeg) {
    final az = mod360(azDeg);
    if (_sorted.length == 1) return _sorted.first.$2;
    // Find the bracketing pair (wrapping past 360° back to the first vertex).
    for (var i = 0; i < _sorted.length; i++) {
      final a = _sorted[i];
      final b = _sorted[(i + 1) % _sorted.length];
      final spanEnd = i + 1 == _sorted.length ? b.$1 + 360.0 : b.$1;
      final target = az < a.$1 && i + 1 == _sorted.length ? az + 360.0 : az;
      if (target >= a.$1 && target <= spanEnd) {
        final span = spanEnd - a.$1;
        if (span <= 0) return a.$2;
        final t = (target - a.$1) / span;
        return a.$2 + (b.$2 - a.$2) * t;
      }
    }
    return _sorted.first.$2; // unreachable with a well-formed polygon
  }
}

String _adviceTag(TonightFilterAdvice approach) => switch (approach) {
  TonightFilterAdvice.narrowband => 'narrowband',
  TonightFilterAdvice.duoband => 'OSC + dual-band',
  TonightFilterAdvice.broadband => 'broadband',
};

String _shortNum(double v) =>
    v == v.roundToDouble() ? v.toStringAsFixed(0) : v.toStringAsFixed(1);

/// Types whose photometry-less rows are tiered (see the adjust block): the
/// nebulae, and OpenNGC's "Other", mostly a few stars once taken for an object.
bool _isTieredType(String type) => const {
  'HII', 'EmN', 'Neb', 'Cl+N', 'PN', 'RfN', 'SNR', 'Other', //
}.contains(type);

/// Tier for an unlisted photometry-less row of [type]: faint planetaries,
/// reflection nebulae and remnants are specialist targets (tier 1); an
/// unlisted emission region is "mostly stars" and keeps the hard discount.
int? _typeFloorTier(String type) => switch (type) {
  'PN' || 'RfN' || 'SNR' => 1,
  _ => null,
};
