import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../models/profile_draft.dart' show MeridianFlipBehavior, ProfileDraft;
import '../../state/imaging/exposure_state.dart' show FrameKind;
import '../../state/profile_management_state.dart';
import '../../state/settings/autofocus_settings_state.dart';
import '../../state/settings/camera_electronics_state.dart';
import '../../state/settings/filter_set_state.dart';
import '../../state/settings/imaging_defaults_state.dart';
import '../../state/settings/optics_settings_state.dart';
import '../../state/settings/phd2_settings_state.dart';
import '../../state/settings/plate_solve_settings_state.dart';
import '../../state/settings/rig_setup_state.dart';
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

  /// Null: the rig's software is too old to have it.
  RigSetup? rigSetup,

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
    (safety, guider, horizon, rigSetup),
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
      readRigSetup(api),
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
    rigSetup: rigSetup?.value,
    horizonMeasured: horizon.value.isNotEmpty,
  );
}, retry: (_, _) => null);

/// What the review page shows. [ReviewValues.saved] is what Save will write:
/// the rig's settings through Save's own mappers. [ReviewValues.chosen] is all
/// there is without them: the user's choices, and null for the rest.
class ReviewValues {
  ReviewValues.saved(WizardBase base, ProfileDraft d)
    : this.of((
        site: applyDraftToSite(base.site, d),
        optics: applyDraftToOptics(base.optics, d),
        imaging: applyDraftToImaging(base.imaging, d),
        electronics: applyDraftToCameraElectronics(base.electronics, d),
        filters: applyDraftToFilterSet(base.filters, d),
        plateSolve: applyDraftToPlateSolve(base.plateSolve, d),
        autofocus: applyDraftToAutofocus(base.autofocus, d),
        storage: applyDraftToStorage(base.storage, d),
        safety: applyDraftToSafety(base.safety, d),
        guider: applyDraftToPhd2(base.guider, d, baseOptics: base.optics),
        rigSetup: switch (base.rigSetup) {
          final saved? => applyDraftToRigSetup(saved, d),
          null => null,
        },
        horizonMeasured: base.horizonMeasured,
      ));

  /// These very values: an edit has its changes in them already.
  ReviewValues.of(WizardBase v)
    : siteName = v.site.siteName,
      latitudeDeg = v.site.latitudeDeg,
      longitudeDeg = v.site.longitudeDeg,
      elevationM = v.site.elevationM,
      timeZone = v.site.timeZone,
      ownHorizon = v.site.useCustomHorizon && v.horizonMeasured,
      horizonDeg = v.site.defaultHorizonAltitudeDeg,
      twilight = v.site.twilightDefinition,
      telescopeName = v.optics.telescopeName,
      focalLengthMm = v.optics.focalLengthMm,
      apertureMm = v.optics.apertureMm,
      reducerFactor = v.optics.reducerFactor,
      pixelSizeUm = v.optics.pixelSizeUm,
      coolerTargetC = v.imaging.coolerTargetC,
      warmup = v.imaging.warmupAtSessionEnd,
      gain = v.imaging.defaultGain,
      offset = v.imaging.defaultOffset,
      bin = v.imaging.defaultBin,
      exposure = v.imaging.defaultExposure,
      frameKind = v.imaging.defaultFrameKind,
      readNoiseE = v.electronics.readNoiseE,
      peakQe = v.electronics.quantumEfficiencyPeak,
      filterNames = [for (final f in v.filters.filters) f.name],
      solverEngine = v.plateSolve.engine,
      solverPath = v.plateSolve.pathOrEndpoint,
      starDatabasePath = v.plateSolve.indexDownloadPath,
      searchRadiusDeg = v.plateSolve.searchRadiusDeg,
      downsample = v.plateSolve.downsampleFactor,
      focusExposureSec = v.autofocus.exposureSeconds,
      focusSteps = v.autofocus.steps,
      focusStepSize = v.autofocus.stepSize,
      focusStepSizeAuto = v.autofocus.stepSizeAuto,
      focusAfterFilterChange = v.autofocus.runAfterFilterChange,
      backlashIn = v.autofocus.backlashInSteps,
      backlashOut = v.autofocus.backlashOutSteps,
      saveDirectory = v.storage.saveDirectory,
      fileFormat = v.storage.fileFormat,
      compression = v.storage.compression,
      filenameTemplate = v.storage.filenameTemplate,
      onUnsafe = v.safety.onUnsafe,
      autoResume = v.safety.autoResumeWhenSafe,
      resumeDelayMin = v.safety.resumeDelayMin,
      flip = meridianFlipOf(v.safety),
      stopBeforeMeridianMin = v.safety.stopBeforeMeridianMin,
      rigSetup = v.rigSetup,
      guiderAddress = address(v.guider.host, v.guider.port);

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
      flip = d.mount.meridianFlip,
      stopBeforeMeridianMin = null,
      rigSetup = applyDraftToRigSetup(const RigSetup(), d),
      guiderAddress = switch (parseHostPort(d.guider.hostPort)) {
        (host: null, port: null) => null,
        (:final host, :final port) => address(host ?? '', port),
      };

  /// `host:port`, with an IPv6 address in the brackets its port needs.
  static String address(String host, int? port) {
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
  final MeridianFlipBehavior? flip;
  final int? stopBeforeMeridianMin;

  /// Null: the rig is too old to have it. Without the rig's values a null in
  /// it is one the user did not choose.
  final RigSetup? rigSetup;
  final String? guiderAddress;
}
