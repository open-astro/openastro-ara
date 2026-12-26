import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:openastroara/models/sky_model_calibration.dart';
import 'package:openastroara/state/planning/sky_model_calibration_state.dart';
import 'package:openastroara/state/planning/suggested_sub.dart';
import 'package:openastroara/state/settings/camera_electronics_state.dart';
import 'package:openastroara/state/settings/filter_set_state.dart';
import 'package:openastroara/state/settings/imaging_defaults_state.dart';
import 'package:openastroara/state/settings/loaded_section.dart';
import 'package:openastroara/state/settings/optics_settings_state.dart';
import 'package:openastroara/state/settings/site_settings_state.dart';

import 'settings_values.dart';

/// A 91 mm f/4.9 refractor and a 1.5 e- camera, so a sub length can be worked
/// out. Under [subSite] the read-noise floor of a 100 nm filter is about 9 s
/// and that of a 7 nm one about 2 min.
const subOptics = TestOpticsSettings(
  focalLengthMm: 447,
  sensorWidthPx: 6248,
  sensorHeightPx: 4176,
  pixelSizeUm: 3.76,
  apertureMm: 91,
);
const subElectronics = TestCameraElectronics(
  readNoiseE: 1.5,
  fullWellE: 50000,
  electronsPerAdu: 0.8,
  quantumEfficiencyPeak: 0.8,
);
const subSite = TestSiteSettings(bortleClass: 6);
const subFilters = FilterSetSettings(
  filters: [
    PlanningFilter(name: 'L', kind: FilterKind.l, bandwidthNm: 100),
    PlanningFilter(name: 'Ha', kind: FilterKind.ha, bandwidthNm: 7),
  ],
);

SuggestedSubInputs subInputs({
  OpticsSettings? optics = subOptics,
  CameraElectronics? electronics = subElectronics,
  SiteSettings? site = subSite,
  FilterSetSettings? filterSet = subFilters,
  ImagingDefaults? imaging = const TestImagingDefaults(),
}) => SuggestedSubInputs(
  optics: optics,
  electronics: electronics,
  site: site,
  filterSet: filterSet,
  imaging: imaging,
);

/// What a sub length is worked out from as the rig's copies from the start (no
/// load, no HTTP). The filter set and the imaging defaults are the test's own.
List<Override> subLengthRig({
  OpticsSettings optics = subOptics,
  CameraElectronics electronics = subElectronics,
  SiteSettings site = subSite,
}) => [
  opticsSettingsProvider.overrideWith(() => _Optics(optics)),
  cameraElectronicsProvider.overrideWith(() => _Electronics(electronics)),
  siteSettingsProvider.overrideWith(() => _Site(site)),
  skyModelCalibrationProvider.overrideWith(_NoSkyModel.new),
];

LoadedSection<T> _rig<T>(T value) =>
    LoadedSection(value: value, source: SectionSource.rig, etag: '"v1"');

class _Optics extends OpticsSettingsNotifier {
  _Optics(this.initial);
  final OpticsSettings initial;
  @override
  LoadedSection<OpticsSettings> build() => _rig(initial);
}

class _Electronics extends CameraElectronicsNotifier {
  _Electronics(this.initial);
  final CameraElectronics initial;
  @override
  LoadedSection<CameraElectronics> build() => _rig(initial);
}

class _Site extends SiteSettingsNotifier {
  _Site(this.initial);
  final SiteSettings initial;
  @override
  LoadedSection<SiteSettings> build() => _rig(initial);
}

class _NoSkyModel extends SkyModelCalibrationNotifier {
  @override
  Future<SkyModelCalibration?> build() async => null;
}
