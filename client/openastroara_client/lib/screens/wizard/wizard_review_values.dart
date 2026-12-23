import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../models/profile_draft.dart' show ProfileDraft;
import '../../state/imaging/exposure_state.dart' show FrameKind;
import '../../state/profile_management_state.dart';
import '../../state/settings/autofocus_settings_state.dart';
import '../../state/settings/camera_electronics_state.dart';
import '../../state/settings/filter_set_state.dart';
import '../../state/settings/imaging_defaults_state.dart';
import '../../state/settings/optics_settings_state.dart';
import '../../state/settings/phd2_settings_state.dart';
import '../../state/settings/plate_solve_settings_state.dart';
import '../../state/settings/safety_policies_state.dart';
import '../../state/settings/site_settings_state.dart';
import '../../state/settings/storage_settings_state.dart';
import '../../util/host_port.dart';
import 'wizard_save.dart';

/// The rig's live settings, which a new profile starts as a copy of.
typedef WizardBase = ({
  SiteSettings site,
  OpticsSettings optics,
  ImagingDefaults imaging,
  CameraElectronics electronics,
  FilterSetSettings filters,
  PlateSolveSettings plateSolve,
  AutofocusSettings autofocus,
  StorageSettings storage,
  SafetyPolicies safety,
  Phd2Settings guider,

  /// The measured horizon has points; without them the rig uses the flat one.
  bool horizonMeasured,
});

/// Read for the review page alone, afresh on each visit (the settings
/// notifiers may hold edits nobody saved). Null: no rig. A failed read stays
/// failed until the user tries again: no retry behind the page's back.
final wizardBaseProvider = FutureProvider.autoDispose<WizardBase?>((ref) async {
  final api = ref.watch(profileApiProvider);
  if (api == null) return null;
  final (
    site,
    optics,
    imaging,
    electronics,
    filters,
    plateSolve,
    autofocus,
    storage,
    (safety, guider, horizon),
  ) = await (
    api.getSiteSection(),
    api.getOpticsSection(),
    api.getImagingDefaultsSection(),
    api.getCameraElectronicsSection(),
    api.getFilterSetSection(),
    api.getPlateSolveSection(),
    api.getAutofocusSection(),
    api.getStorageSection(),
    // One entry: a record holds nine futures at most.
    (
      api.getSafetySection(),
      api.getPhd2Section(),
      api.getCustomHorizonSection(),
    ).wait,
  ).wait;
  return (
    site: site.value,
    optics: optics.value,
    imaging: imaging.value,
    electronics: electronics.value,
    filters: filters.value,
    plateSolve: plateSolve.value,
    autofocus: autofocus.value,
    storage: storage.value,
    safety: safety.value,
    guider: guider.value,
    horizonMeasured: horizon.value.isNotEmpty,
  );
}, retry: (_, _) => null);

/// What the review page shows. [ReviewValues.saved] is what Save will write:
/// the rig's settings through Save's own mappers. [ReviewValues.chosen] is all
/// there is without them: the user's choices, and null for the rest.
class ReviewValues {
  ReviewValues.saved(WizardBase base, ProfileDraft d)
    : this._saved(
        applyDraftToSite(base.site, d),
        applyDraftToOptics(base.optics, d),
        applyDraftToImaging(base.imaging, d),
        applyDraftToCameraElectronics(base.electronics, d),
        applyDraftToFilterSet(base.filters, d),
        applyDraftToPlateSolve(base.plateSolve, d),
        applyDraftToAutofocus(base.autofocus, d),
        applyDraftToStorage(base.storage, d),
        applyDraftToSafety(base.safety, d),
        applyDraftToPhd2(base.guider, d, baseOptics: base.optics),
        base.horizonMeasured,
      );

  ReviewValues._saved(
    SiteSettings site,
    OpticsSettings optics,
    ImagingDefaults imaging,
    CameraElectronics electronics,
    FilterSetSettings filters,
    PlateSolveSettings solve,
    AutofocusSettings focus,
    StorageSettings storage,
    SafetyPolicies safety,
    Phd2Settings guider,
    bool horizonMeasured,
  ) : siteName = site.siteName,
      latitudeDeg = site.latitudeDeg,
      longitudeDeg = site.longitudeDeg,
      elevationM = site.elevationM,
      timeZone = site.timeZone,
      ownHorizon = site.useCustomHorizon && horizonMeasured,
      horizonDeg = site.defaultHorizonAltitudeDeg,
      twilight = site.twilightDefinition,
      telescopeName = optics.telescopeName,
      focalLengthMm = optics.focalLengthMm,
      apertureMm = optics.apertureMm,
      reducerFactor = optics.reducerFactor,
      pixelSizeUm = optics.pixelSizeUm,
      coolerTargetC = imaging.coolerTargetC,
      warmup = imaging.warmupAtSessionEnd,
      gain = imaging.defaultGain,
      offset = imaging.defaultOffset,
      bin = imaging.defaultBin,
      exposure = imaging.defaultExposure,
      frameKind = imaging.defaultFrameKind,
      readNoiseE = electronics.readNoiseE,
      peakQe = electronics.quantumEfficiencyPeak,
      filterNames = [for (final f in filters.filters) f.name],
      solverEngine = solve.engine,
      solverPath = solve.pathOrEndpoint,
      starDatabasePath = solve.indexDownloadPath,
      searchRadiusDeg = solve.searchRadiusDeg,
      downsample = solve.downsampleFactor,
      focusExposureSec = focus.exposureSeconds,
      focusSteps = focus.steps,
      focusStepSize = focus.stepSize,
      focusStepSizeAuto = focus.stepSizeAuto,
      focusAfterFilterChange = focus.runAfterFilterChange,
      backlashIn = focus.backlashInSteps,
      backlashOut = focus.backlashOutSteps,
      saveDirectory = storage.saveDirectory,
      fileFormat = storage.fileFormat,
      compression = storage.compression,
      filenameTemplate = storage.filenameTemplate,
      onUnsafe = safety.onUnsafe,
      autoResume = safety.autoResumeWhenSafe,
      resumeDelayMin = safety.resumeDelayMin,
      guiderAddress = _address(guider.host, guider.port);

  ReviewValues.chosen(ProfileDraft d)
    : siteName = d.chosenSiteName,
      latitudeDeg = d.latitudeDeg,
      longitudeDeg = d.longitudeDeg,
      elevationM = d.altitudeMeters,
      timeZone = d.chosenTimeZone,
      ownHorizon = null,
      horizonDeg = d.site.hardMinAltitudeDeg,
      twilight = d.chosenTwilight,
      telescopeName = null,
      focalLengthMm = d.chosenFocalLengthMm,
      apertureMm = d.chosenApertureMm,
      reducerFactor = d.chosenReducerFactor,
      pixelSizeUm = d.chosenPixelSizeUm,
      coolerTargetC = d.camera.coolingTargetC,
      warmup = d.chosenWarmup,
      gain = d.camera.defaultGain,
      offset = d.camera.defaultOffset,
      bin = d.camera.defaultBin,
      exposure = d.imagingDefaults.exposure,
      frameKind = d.chosenFrameKind,
      readNoiseE = d.chosenReadNoiseE,
      peakQe = d.chosenPeakQe,
      filterNames = _chosenFilters(d),
      solverEngine = null,
      solverPath = d.chosenSolverPath,
      starDatabasePath = d.chosenStarDatabasePath,
      searchRadiusDeg = d.plateSolve.searchRadiusDeg,
      downsample = d.plateSolve.downsampleFactor,
      focusExposureSec = d.autofocus.exposureSeconds,
      focusSteps = d.autofocus.steps,
      focusStepSize = d.autofocus.stepSize,
      // The rig's own switch; a step size counts only while it is off.
      focusStepSizeAuto = null,
      focusAfterFilterChange = d.autofocus.runAfterFilterChange,
      backlashIn = d.focuser.backlashInSteps,
      backlashOut = d.focuser.backlashOutSteps,
      saveDirectory = d.chosenSaveDirectory,
      fileFormat = d.chosenFileFormat,
      compression = d.chosenCompression,
      filenameTemplate = d.chosenFilenameTemplate,
      onUnsafe = d.chosenUnsafeAction,
      autoResume = d.safety.autoResumeWhenSafe,
      resumeDelayMin = d.safety.resumeDelayMin,
      guiderAddress = switch (parseHostPort(d.guider.hostPort)) {
        (host: null, port: null) => null,
        (:final host, :final port) => _address(host ?? '', port),
      };

  /// `host:port`, with an IPv6 address in the brackets its port needs.
  static String _address(String host, int? port) {
    if (port == null) return host;
    final bare = host.contains(':') && !host.startsWith('[');
    return bare ? '[$host]:$port' : '$host:$port';
  }

  static List<String>? _chosenFilters(ProfileDraft d) {
    final f = applyDraftToFilterSet(const FilterSetSettings(), d).filters;
    return f.isEmpty ? null : [for (final x in f) x.name];
  }

  final String? siteName;
  final double? latitudeDeg;
  final double? longitudeDeg;
  final double? elevationM;
  final String? timeZone;

  /// The site uses its measured horizon, not the flat [horizonDeg].
  final bool? ownHorizon;
  final double? horizonDeg;
  final TwilightDefinition? twilight;
  final String? telescopeName;
  final double? focalLengthMm;
  final double? apertureMm;
  final double? reducerFactor;
  final double? pixelSizeUm;
  final double? coolerTargetC;
  final bool? warmup;
  final int? gain;
  final int? offset;
  final int? bin;
  final Duration? exposure;
  final FrameKind? frameKind;
  final double? readNoiseE;

  /// A fraction (0 to 1).
  final double? peakQe;
  final List<String>? filterNames;
  final PlateSolveEngine? solverEngine;
  final String? solverPath;
  final String? starDatabasePath;
  final double? searchRadiusDeg;
  final int? downsample;
  final int? focusExposureSec;
  final int? focusSteps;
  final int? focusStepSize;
  final bool? focusStepSizeAuto;
  final bool? focusAfterFilterChange;
  final int? backlashIn;
  final int? backlashOut;
  final String? saveDirectory;
  final StorageFileFormat? fileFormat;
  final StorageCompression? compression;
  final String? filenameTemplate;
  final UnsafeAction? onUnsafe;
  final bool? autoResume;
  final int? resumeDelayMin;
  final String? guiderAddress;
}
