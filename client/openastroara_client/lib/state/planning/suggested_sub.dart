import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../models/sky_model_calibration.dart';
import '../../services/optimal_sub_api.dart' show OptimalSubResult;
import '../../util/optimal_sub.dart'
    show PlannedSubLimit, SkyState, defaultQuantumEfficiency, plannedSub;
import '../../util/optimal_sub_local.dart';
import '../settings/camera_electronics_state.dart';
import '../settings/filter_set_state.dart';
import '../settings/imaging_defaults_state.dart';
import '../settings/loaded_section.dart';
import '../settings/optics_settings_state.dart';
import '../settings/site_settings_state.dart';
import '../ws/ws_providers.dart' show serverLinkUpProvider;
import 'planning_prefs_state.dart';
import 'sky_model_calibration_state.dart';

/// Whether a sub is outside the useful range for its filter and sky.
enum SubLengthFit { tooShort, tooLong }

/// The sub length a plan starts at for one filter (#1532): the recommended one
/// inside Ara's limits, or the default exposure where the setup lacks what the
/// recommendation needs.
@immutable
class SuggestedSub {
  const SuggestedSub._(
    this.seconds, {
    this.limit,
    this.missing,
    this.result,
    this._cameraLoaded = true,
    this._defaultLoaded = true,
  });

  final double seconds;

  /// What moved [seconds] away from the recommended length; null for nothing.
  final PlannedSubLimit? limit;

  /// Why there is no recommendation and [seconds] is the default exposure;
  /// null with a recommendation.
  final LocalOptimalSubUnavailable? missing;

  /// The figures behind the recommendation; null without one.
  final OptimalSubResult? result;

  /// False: the rig's camera figures are not loaded.
  final bool _cameraLoaded;

  /// False: the default exposure is not known either, and [seconds] only stands
  /// in for it.
  final bool _defaultLoaded;

  bool get recommended => missing == null;

  /// Whether [used] is the default exposure, taken for want of a
  /// recommendation.
  bool isFallback(double used) =>
      missing != null && _defaultLoaded && used == seconds;

  /// Whether the recommendation is for a typical camera, because the user has
  /// not entered the read noise of theirs (no camera reports it). False while
  /// the rig's copy is not loaded: it may be there.
  bool get typicalCamera => _cameraLoaded && _assumes('read_noise_e');

  bool _assumes(String field) =>
      result?.assumedDefaults?.contains(field) ?? false;

  /// How [used] stands to the useful range, from the read-noise floor to the
  /// saturation ceiling. A length Ara's own limits gave is never outside it;
  /// null inside the range and without a recommendation. A read noise or a full
  /// well that is only assumed calls no length too short or too long: with the
  /// camera's own figure it may be right. With an assumed efficiency a length is
  /// too short only when it is so for the best sensor there can be.
  SubLengthFit? fitOf(double used) {
    final r = result;
    if (r == null) return null;
    // The floor falls as the efficiency rises, and none is over 1.
    final floor = _assumes('quantum_efficiency')
        ? r.floorSec * defaultQuantumEfficiency
        : r.floorSec;
    if (used < math.min(floor, seconds)) {
      return _assumes('read_noise_e') ? null : SubLengthFit.tooShort;
    }
    if (used > math.max(r.ceilingSec, seconds)) {
      return _assumes('full_well_e') ? null : SubLengthFit.tooLong;
    }
    return null;
  }
}

/// All a sub length is worked out from: the rig's copies (or the offline
/// cache's), never an unsaved edit. The one resolver every screen and every
/// run asks, so they agree on the number.
@immutable
class SuggestedSubInputs {
  const SuggestedSubInputs({
    this.optics,
    this.electronics,
    this.site,
    this.filterSet,
    this.imaging,
    this.noiseTolerancePct = 5.0,
    this.calibration,
  });

  final OpticsSettings? optics;
  final CameraElectronics? electronics;
  final SiteSettings? site;
  final FilterSetSettings? filterSet;
  final ImagingDefaults? imaging;
  final double noiseTolerancePct;
  final SkyModelCalibration? calibration;

  /// Whether a step that names no filter has a known one all the same: the rig
  /// has only one, or none to name.
  bool get oneFilter => switch (filterSet) {
    null => false,
    final set => set.filters.length <= 1,
  };

  /// The sub for [filterName] on a target; without a position the stars are
  /// left out of it. No name is the filter that is on the camera: for a new
  /// plan the set's first, as a rig that cannot change filters has its own
  /// there. For a step already [inSequence] it is not known on a rig with
  /// several ([oneFilter]): a broadband one then, named in the result's assumed
  /// defaults.
  SuggestedSub of({
    String filterName = '',
    double? raDeg,
    double? decDeg,
    bool inSequence = false,
  }) {
    final outcome = resolveOptimalSubLocal(
      optics: optics,
      electronics: electronics,
      site: site,
      filterSet: filterSet,
      filterName: filterName.isNotEmpty
          ? filterName
          : inSequence && !oneFilter
          ? null
          : filterSet?.filters.firstOrNull?.name,
      raDeg: raDeg,
      decDeg: decDeg,
      noiseTolerancePct: noiseTolerancePct,
      skyCalibrationK: calibration?.appliedK ?? const {},
    );
    switch (outcome) {
      case LocalOptimalSubUnavailable():
        return SuggestedSub._(
          defaultSeconds ?? 60,
          missing: outcome,
          defaultLoaded: defaultSeconds != null,
        );
      case LocalOptimalSubSuccess(:final result):
        final sub = plannedSub(
          recommendedSec: result.recommendedSec,
          ceilingSec: result.ceilingSec,
        );
        return SuggestedSub._(
          sub.seconds,
          limit: sub.limit,
          result: result,
          cameraLoaded: electronics != null,
        );
    }
  }

  /// The sky the lengths are for, as the user entered it; null while the rig's
  /// copy is not loaded.
  SkyState? get sky => switch (site) {
    null => null,
    final s => SkyState(
      bortleClass: s.bortleClass,
      sqmMagPerArcsec2: s.sqmMagPerArcsec2,
    ),
  };

  /// The default exposure; null while the rig's copy is not loaded.
  double? get defaultSeconds {
    final d = imaging?.defaultExposure;
    return d == null || d <= Duration.zero
        ? null
        : d.inMilliseconds / Duration.millisecondsPerSecond;
  }

  // The settings have no == of their own: the same loaded copies make the same
  // inputs, so a page that only edits its fields wakes nobody.
  @override
  bool operator ==(Object other) =>
      other is SuggestedSubInputs &&
      identical(optics, other.optics) &&
      identical(electronics, other.electronics) &&
      identical(site, other.site) &&
      identical(filterSet, other.filterSet) &&
      identical(imaging, other.imaging) &&
      noiseTolerancePct == other.noiseTolerancePct &&
      identical(calibration, other.calibration);

  @override
  int get hashCode => Object.hash(
    identityHashCode(optics),
    identityHashCode(electronics),
    identityHashCode(site),
    identityHashCode(filterSet),
    identityHashCode(imaging),
    noiseTolerancePct,
    identityHashCode(calibration),
  );
}

final suggestedSubInputsProvider = Provider<SuggestedSubInputs>((ref) {
  ref.watch(opticsSettingsProvider);
  ref.watch(cameraElectronicsProvider);
  ref.watch(siteSettingsProvider);
  ref.watch(filterSetProvider);
  ref.watch(imagingDefaultsProvider);
  return SuggestedSubInputs(
    optics: ref.read(opticsSettingsProvider.notifier).saved,
    electronics: ref.read(cameraElectronicsProvider.notifier).saved,
    site: ref.read(siteSettingsProvider.notifier).saved,
    filterSet: ref.read(filterSetProvider.notifier).saved,
    imaging: ref.read(imagingDefaultsProvider.notifier).saved,
    noiseTolerancePct: ref.watch(
      planningPrefsProvider.select((p) => p.noiseTolerancePct),
    ),
    calibration: ref.watch(skyModelCalibrationProvider).value,
  );
});

/// Reads from the rig what [suggestedSubInputsProvider] works from and is not
/// in yet, but for the filter set and the imaging defaults ([loadPlanSettings]
/// has them too). A section that is in stays as it is: the live sync keeps it
/// fresh, and a new site object ranks the whole sky again. A rig that does not
/// answer leaves them out.
Future<void> loadSuggestedSubInputs(ProviderContainer container) => Future.wait([
  container.read(opticsSettingsProvider.notifier).rigCopy(),
  container.read(cameraElectronicsProvider.notifier).rigCopy(),
  container.read(siteSettingsProvider.notifier).rigCopy(),
  container.read(skyModelCalibrationProvider.future),
]);

/// [loadSuggestedSubInputs], with the filter set and the imaging defaults: all
/// that [suggestedSubInputsProvider] works from.
Future<void> loadPlanSettings(ProviderContainer container) => Future.wait([
  container.read(imagingDefaultsProvider.notifier).rigCopy(),
  container.read(filterSetProvider.notifier).rigCopy(),
  loadSuggestedSubInputs(container),
]);

/// [loadPlanSettings] for a screen that says something about a sequence's subs
/// and is there without a plan being made (the Run tab): nothing else has read
/// those settings then. It has a value once they are in, or once the rig did
/// not answer. Again when the link comes back, and when another rig or profile
/// put them back to not loaded.
final planSettingsReadProvider = FutureProvider.autoDispose<void>((ref) async {
  ref.watch(serverLinkUpProvider);
  // The other sections load themselves again after a reset.
  void again(LoadedSection<Object?>? was, LoadedSection<Object?> now) {
    if (now.source == SectionSource.notLoaded &&
        was?.source != SectionSource.notLoaded) {
      ref.invalidateSelf();
    }
  }

  ref.listen(filterSetProvider, again);
  ref.listen(cameraElectronicsProvider, again);
  await loadPlanSettings(ref.container);
});
