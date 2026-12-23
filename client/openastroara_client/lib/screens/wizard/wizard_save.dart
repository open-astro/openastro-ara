import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

// The draft declares its own `ImagingDefaults` / `PlateSolveSettings` /
// `AutofocusSettings` bags; we map onto the profile *section* types from the
// settings-state files, so hide the draft's to disambiguate (the draft
// sub-objects are still reached via `d.<field>`).
import '../../models/profile_draft.dart'
    hide ImagingDefaults, PlateSolveSettings, AutofocusSettings, SafetyPolicies;
import '../../services/profile_api.dart';
import '../../state/profile_management_state.dart';
import '../../util/guide_optics.dart';
import '../../util/host_port.dart';
import '../../state/imaging/exposure_state.dart' show FrameKind;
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

/// §37 wizard Save. Maps the wizard's [ProfileDraft] onto Ara's profile
/// sections and persists it as a new active profile.
///
/// The draft → section mappers are pure (base section + draft → new section)
/// so they're unit-testable without a server: each only overrides the fields
/// the wizard actually collected, leaving the freshly-created profile's
/// defaults for everything else (and for the screens 11–18 not built yet).

/// The name Save gives the profile: a blank one still needs a name.
String wizardProfileName(ProfileDraft d) =>
    _typed(d.profileName) ?? 'Untitled profile';

/// What the user typed, trimmed; null when blank (null keeps the base).
String? _typed(String? v) {
  final t = v?.trim() ?? '';
  return t.isEmpty ? null : t;
}

/// The draft's choices in the sections' own terms, null when the user chose
/// nothing (null keeps the base). Only the choices that need translating are
/// here, for the mappers below and the review page alike; the rest pass through
/// both as the draft holds them.
extension WizardChoices on ProfileDraft {
  String? get chosenSiteName => _typed(siteName);
  String? get chosenTimeZone => _typed(timezone);
  TwilightDefinition? get chosenTwilight => switch (site.twilight) {
    TwilightOption.civil => TwilightDefinition.civil,
    TwilightOption.nautical => TwilightDefinition.nautical,
    TwilightOption.astronomical => TwilightDefinition.astronomical,
    null => null,
  };

  double? get chosenReadNoiseE => _positive(camera.readNoiseE);

  /// A fraction, as the section stores it (the draft holds the typed percent).
  double? get chosenPeakQe {
    final qe = _positive(camera.qePeakPct);
    return qe != null && qe <= 100 ? qe / 100.0 : null;
  }

  double? get chosenFocalLengthMm => _positive(telescope.focalLengthMm);
  double? get chosenApertureMm => _positive(telescope.apertureMm);
  double? get chosenReducerFactor => _positive(telescope.reducerFactor);
  double? get chosenPixelSizeUm => _positive(camera.pixelSizeMicrons);

  // The draft models warmup as an enum; the section flag is a bool. Never
  // null: Save always writes it.
  bool get chosenWarmup => camera.warmupMode != CoolerWarmupMode.off;
  FrameKind? get chosenFrameKind => switch (imagingDefaults.frameType) {
    FrameType.light => FrameKind.light,
    FrameType.dark => FrameKind.dark,
    FrameType.bias => FrameKind.bias,
    FrameType.flat => FrameKind.flat,
    null => null,
  };

  /// Blank = reset to the daemon's own solver.
  String? get chosenSolverPath =>
      clearedFields.contains(ClearableField.astapBinaryPath)
      ? ''
      : plateSolve.astapBinaryPath;

  /// Blank = reset to the daemon's own folder.
  String? get chosenStarDatabasePath =>
      clearedFields.contains(ClearableField.starDatabasePath)
      ? ''
      : plateSolve.starDatabasePath;

  // Explicitly-reset Storage fields take the wizard's stock value (see
  // applyDraftToPlateSolve); the section itself has no client default (ADR 0015).
  String? get chosenSaveDirectory =>
      clearedFields.contains(ClearableField.saveDirectory)
      ? wizardStockSaveDirectory
      : fileSaving.saveDirectory;
  String? get chosenFilenameTemplate =>
      clearedFields.contains(ClearableField.filenameTemplate)
      ? wizardStockFilenameTemplate
      : fileSaving.filenameTemplate;
  StorageFileFormat? get chosenFileFormat => switch (fileSaving.format) {
    ImageFormat.fits => StorageFileFormat.fits,
    ImageFormat.xisf => StorageFileFormat.xisf,
    null => null,
  };
  StorageCompression? get chosenCompression => switch (fileSaving.compress) {
    true => StorageCompression.zstd,
    false => StorageCompression.off,
    null => null,
  };

  UnsafeAction? get chosenUnsafeAction => switch (safety.onUnsafe) {
    UnsafeConditionAction.pauseAndPark => UnsafeAction.pauseAndPark,
    UnsafeConditionAction.parkOnly => UnsafeAction.parkOnly,
    UnsafeConditionAction.abortAndPark => UnsafeAction.abortAndPark,
    UnsafeConditionAction.ignore => UnsafeAction.ignore,
    null => null,
  };

  /// Null: nothing typed, or nothing a rig could use.
  String? get chosenBridgeAddress {
    final typed = _typed(alpacaBridgeAddress);
    return bridgeAddressAllowed(typed) ? typed : null;
  }

  int? get chosenSettleSeconds {
    final s = mount.settleTimeAfterSlew?.inSeconds;
    return s != null && settleSecondsAllowed(s) ? s : null;
  }

  /// Both limits, or null for none or a pair the rig refuses.
  ({double min, double max})? get chosenRotatorLimits =>
      switch ((rotator.minAngleDeg, rotator.maxAngleDeg)) {
        (final min?, final max?) when rotatorLimitsProblem(min, max) == null =>
          (min: min, max: max),
        _ => null,
      };
}

/// The wizard's word for what the safety section holds.
MeridianFlipBehavior meridianFlipOf(SafetyPolicies s) => s.meridianFlipAuto
    ? MeridianFlipBehavior.auto
    : s.stopBeforeMeridianMin > 0
    ? MeridianFlipBehavior.prompt
    : MeridianFlipBehavior.never;

/// How long before the meridian the mount stops when the profile has no time
/// of its own: as long as before an automatic flip.
const _stopBeforeMeridianMin = 5;

/// 0 and below mean "not known" in the sections; null keeps the base.
double? _positive(double? v) => v != null && v > 0 ? v : null;

SiteSettings applyDraftToSite(SiteSettings base, ProfileDraft d) {
  // copyWith uses `?? base.field`, so a null override (an unset draft field, or a
  // blanked string) preserves the base value.
  return base.copyWith(
    siteName: d.chosenSiteName,
    latitudeDeg: d.latitudeDeg,
    longitudeDeg: d.longitudeDeg,
    elevationM: d.altitudeMeters,
    timeZone: d.chosenTimeZone,
    // Screen 16 — horizon floor + twilight + runtime cap (null keeps the base).
    defaultHorizonAltitudeDeg: d.site.hardMinAltitudeDeg,
    maxSequenceRuntimeMin: d.site.maxSequenceRuntimeMin,
    softWarningAltitudeDeg: d.site.softWarningAltitudeDeg,
    bortleClass: d.site.bortleClass,
    sqmMagPerArcsec2: d.site.sqmMagPerArcsec2,
    twilightDefinition: d.chosenTwilight,
  );
}

/// NEXTGEN §4 — the wizard's two user-owned electronics fields. Preserve-on-null
/// like every mapper here, which also keeps the ASCOM-auto-captured fields
/// (sensor name, full well, e-/ADU, gain) exactly as the camera connect wrote
/// them; QE converts from the entered percent to the stored fraction.
CameraElectronics applyDraftToCameraElectronics(
  CameraElectronics base,
  ProfileDraft d,
) {
  return base.copyWith(
    readNoiseE: d.chosenReadNoiseE,
    quantumEfficiencyPeak: d.chosenPeakQe,
  );
}

/// NEXTGEN §4 — the wizard's screen-6 filters become the planning filter set
/// (feeds the emission-aware Tonight's Sky advice + the per-filter Optimal Sub
/// advisor). Each named filter's kind is guessed from its label via the SAME
/// inference the Settings panel's "seed from wheel labels" button uses, so the
/// two entry paths agree; the user can refine kinds later in Settings →
/// Imaging → Filter set. An empty/unnamed draft list preserves the base —
/// until this mapper, the wizard's filter entries were saved nowhere at all.
FilterSetSettings applyDraftToFilterSet(
  FilterSetSettings base,
  ProfileDraft d,
) {
  // Dedupe case-insensitively (keep-first), mirroring the daemon's PUT
  // validation and the Settings notifier's addFilter/seedFromWheelLabels —
  // duplicate wheel labels (multiple unset slots, case variants) must degrade
  // to one planning filter, not 400 the ENTIRE wizard save.
  final seen = <String>{};
  final named = <(String, FilterDef)>[
    for (final f in d.filterWheel.filters)
      if ((f.name?.trim().isNotEmpty ?? false) &&
          seen.add(f.name!.trim().toLowerCase()))
        (f.name!.trim(), f),
  ];
  if (named.isEmpty) return base;
  return FilterSetSettings(
    filters: [
      for (final (name, def) in named)
        PlanningFilter(
          // Kind by the same name heuristic as the Settings seed ("Ha 6nm" → Hα,
          // "Red" → r); an oddly-named filter's kind is directly editable in
          // Settings → Imaging → Filter set.
          name: name,
          kind: FilterSetNotifier.guessKind(name),
          // The screen's explicit bandwidth entry (the "3nm/6nm/12nm" printed
          // on the filter) — the number the Optimal-Sub math runs on. 0 (unset)
          // falls back to the kind's default passband.
          bandwidthNm: (def.bandwidthNm != null && def.bandwidthNm! > 0)
              ? def.bandwidthNm!
              : 0,
        ),
    ],
  );
}

OpticsSettings applyDraftToOptics(OpticsSettings base, ProfileDraft d) {
  final sw = d.camera.sensorWidthPx;
  final sh = d.camera.sensorHeightPx;
  return base.copyWith(
    focalLengthMm: d.chosenFocalLengthMm,
    // NEXTGEN §4: the telescope screen has always asked for the aperture; the
    // optics section can now store it (it feeds the Optimal-Sub sky-flux term).
    apertureMm: d.chosenApertureMm,
    pixelSizeUm: d.chosenPixelSizeUm,
    // §36.10 — the reducer the telescope step collected and the sensor size the
    // camera reported; null keeps the base value (the daemon also fills the
    // sensor on first connect).
    reducerFactor: d.chosenReducerFactor,
    sensorWidthPx: (sw != null && sw > 0) ? sw : null,
    sensorHeightPx: (sh != null && sh > 0) ? sh : null,
  );
}

ImagingDefaults applyDraftToImaging(ImagingDefaults base, ProfileDraft d) {
  final c = d.camera;
  final i = d.imagingDefaults; // screen 14
  return base.copyWith(
    coolerTargetC: c.coolingTargetC,
    coolerRampRatePerMin: c.coolerRampRateCPerMin,
    warmupAtSessionEnd: d.chosenWarmup,
    defaultGain: c.defaultGain,
    defaultOffset: c.defaultOffset,
    defaultBin: c.defaultBin,
    // Screen 14 — default exposure + frame kind (null keeps the base).
    defaultExposure: i.exposure,
    defaultFrameKind: d.chosenFrameKind,
  );
}

/// §36.10 — new wizard profiles clone the active profile, so an untouched
/// reducer field must show (and Save must keep) that profile's reducer, not
/// 1×. Seeding the draft once makes the equipment helper, the review row, the
/// recommendation and Save read the same number. Returns the seeded value, or
/// null when the draft already had one or there is no rig to read (offline:
/// the draft stays null and Save keeps whatever the profile has).
Future<double?> seedReducerFromBaseProfile(
  WidgetRef ref,
  ProfileDraft draft,
) async {
  if (draft.telescope.reducerFactor != null) return null;
  final api = ref.read(profileApiProvider);
  if (api == null) return null;
  try {
    final base = (await api.getOptics()).reducerFactor;
    if (base <= 0 || draft.telescope.reducerFactor != null) return null;
    draft.telescope.reducerFactor = base;
    return base;
  } catch (_) {
    return null;
  }
}

/// §63.19 — the guide-setup type the wizard should ACT on: the draft's pick
/// when the user touched the dropdown, else the base profile's value (new
/// wizard profiles clone the active profile, so an untouched dropdown means
/// "keep what the base says", not "guide scope"). Shared by ScreenGuider's
/// display branch and [applyDraftToPhd2] so the UI and the save can never
/// resolve to different modes.
String resolveGuiderSetupType(String? draftSetupType, String baseSetupType) =>
    Phd2SettingsNotifier.normalizeGuiderSetupType(
      draftSetupType ?? baseSetupType,
    );

Phd2Settings applyDraftToPhd2(
  Phd2Settings base,
  ProfileDraft d, {
  OpticsSettings? baseOptics,
}) {
  final g = d.guider;
  // §63.19 — with an OAG the guide focal length is derived from the main
  // optics: the telescope screen's focal length × the reducer factor the
  // telescope step collected (falling back to the base profile's optics, then
  // 1.0, when the user left it untouched). 0/unset telescope focal length maps
  // to null = keep the base value.
  final setupType = g.setupType == null
      ? null
      : Phd2SettingsNotifier.normalizeGuiderSetupType(g.setupType!);
  final effectiveType = resolveGuiderSetupType(
    g.setupType,
    base.guiderSetupType,
  );
  int? focalLength;
  if (effectiveType == 'oag') {
    final reducer = effectiveOagReducerFactor(
      d.telescope.reducerFactor ?? baseOptics?.reducerFactor,
    );
    final derived = derivedOagGuideFocalLength(
      d.telescope.focalLengthMm ?? 0,
      reducer,
    );
    focalLength = derived == 0 ? null : derived;
  } else {
    // Leaving an OAG: its derived value is the main scope's, not this guide scope's (#1715).
    focalLength =
        g.guideFocalLengthMm ?? (base.guiderSetupType == 'oag' ? 0 : null);
  }
  // parseHostPort handles IPv6 literals/bare hosts/`:port`; null parts keep the
  // base (profile) values so a blank field never clobbers a configured target.
  final parsed = parseHostPort(g.hostPort);
  final host = parsed.host ?? base.host;
  final port = parsed.port ?? base.port;
  return base.copyWith(
    host: host,
    port: port,
    ditherMainPx: g.ditherMainPx,
    settleArcsec: g.settleArcsec,
    settleTimeSec: g.settleDuration.inSeconds,
    // §63.17 — null (untouched picker) keeps the base profile's selection.
    guiderCamera: g.guiderPick?.camera,
    // #1308 — a picked camera brings its own UniqueID (or none): the base
    // profile's names the camera it replaced.
    guiderCameraAlpacaUniqueId: g.guiderPick?.uniqueId,
    guiderMount: g.guiderMount,
    guiderAuxMount: g.guiderAuxMount,
    guiderRotator: g.guiderRotator,
    // A camera picked on another Alpaca server retargets the daemon's Alpaca
    // config (same rule as the §63.17 setup wizard's Apply); null keeps the base.
    guiderAlpacaHost: g.guiderPick?.host,
    guiderAlpacaPort: g.guiderPick?.port,
    // §63.19 — null keeps the base for anything the user left untouched.
    guiderSetupType: setupType,
    guideFocalLength: focalLength,
    guidePixelSize: g.guidePixelSizeUm,
    // §76.2 — the wizard's chosen exposure range persists in the profile so a
    // later darks rebuild covers the same range guiding runs in.
    guideExposureMinMs: g.darkMinExposureMs,
    guideExposureMaxMs: g.darkMaxExposureMs,
  );
}

/// §37.4 screen 11 — map the draft's ASTAP paths + search tuning onto the
/// plate-solve section. The screen stores trimmed-or-null values, so every field
/// passes straight through: copyWith treats null as "keep", so a blank/untouched
/// field preserves the base profile's value. A path the user explicitly RESET
/// ([ClearableField] in [ProfileDraft.clearedFields]) writes it blank instead,
/// which the daemon reads as its own default (the bundled solver and its
/// database, ADR 0015 rule 3) — the new profile clones the active one, so
/// keep-on-blank alone would trap an old rig's path with no way to shed it.
PlateSolveSettings applyDraftToPlateSolve(
  PlateSolveSettings base,
  ProfileDraft d,
) {
  final ps = d.plateSolve;
  return base.copyWith(
    pathOrEndpoint: d.chosenSolverPath,
    indexDownloadPath: d.chosenStarDatabasePath,
    // Search radius is deliberately NOT derived (§76.1): it reflects mount
    // pointing uncertainty, not optics — image scale says nothing about how
    // far off a goto lands, so the §37.8 default stands.
    searchRadiusDeg: ps.searchRadiusDeg,
    // §76.1 derived-never-asked: the wizard has no plate-solve screen and no
    // longer seeds a downsample either — the section default 0 means the
    // daemon derives it from the pixel scale of each frame it solves (#1136),
    // which also follows a later optics edit. A cloned profile's hand-tuned
    // value survives through copyWith (null keeps the base).
    downsampleFactor: ps.downsampleFactor,
  );
}

/// The autofocus step size of a fresh profile: the daemon's section default
/// (ProfileSections.Autofocus), which the client compares with and never writes.
const _freshProfileStepSize = 50;

/// §37.4 screen 12 — map the draft's autofocus subset onto the profile's
/// autofocus section. Every field is nullable, so copyWith's `??` keeps the base
/// for anything the user left blank/untouched.
AutofocusSettings applyDraftToAutofocus(
  AutofocusSettings base,
  ProfileDraft d,
) {
  final af = d.autofocus;
  return base.copyWith(
    exposureSeconds: af.exposureSeconds,
    steps: af.steps,
    // §76 S5 — with no autofocus screen, an unset step size is seeded from
    // the focuser's read step size + the optics' focal ratio when both are
    // known — but only when the base is still at the section default: a
    // cloned profile's hand-tuned step size survives (null keeps the base).
    stepSize:
        af.stepSize ??
        (base.stepSize == _freshProfileStepSize
            ? derivedAutofocusStepSize(
                focuserStepUm: d.focuser.stepSizeMicrons,
                focalLengthMm: d.telescope.focalLengthMm,
                apertureMm: d.telescope.apertureMm,
              )
            : null),
    runAfterFilterChange: af.runAfterFilterChange,
    // §59.4 — the draft carries the wire string (null = untouched, keep base).
    telescopeType: af.telescopeType == null
        ? null
        : telescopeTypeFromWire(af.telescopeType),
    // #1541 — the focuser screen's backlash rides in the autofocus section; the daemon applies it on reversals.
    backlashInSteps: d.focuser.backlashInSteps,
    backlashOutSteps: d.focuser.backlashOutSteps,
  );
}

/// §76 S5 — seed the autofocus step size (focuser steps per AF point) from
/// the critical-focus zone: CFZ ≈ 2.2 µm × f-ratio² (the standard visual
/// approximation), one AF step ≈ half the CFZ so the V-curve samples it.
/// Needs the focuser's µm/step (often unreported — e.g. ZWO EAF) and the
/// optics; null (keep base default) when either is missing. Clamped to
/// [5, 500] so a degenerate train can't produce a useless 1-step or a
/// hardware-grinding multi-thousand-step seed.
int? derivedAutofocusStepSize({
  double? focuserStepUm,
  double? focalLengthMm,
  double? apertureMm,
}) {
  if (focuserStepUm == null || focuserStepUm <= 0) return null;
  if (focalLengthMm == null || focalLengthMm <= 0) return null;
  if (apertureMm == null || apertureMm <= 0) return null;
  final fRatio = focalLengthMm / apertureMm;
  final cfzUm = 2.2 * fRatio * fRatio;
  final steps = (cfzUm / 2 / focuserStepUm).round();
  // .toInt() for explicitness: int.clamp(int, int) IS statically int since
  // Dart 2.17 (the SDK special-cases it), but spelling it out spares every
  // future reader the num-vs-int double-take (review r3).
  return steps.clamp(5, 500).toInt();
}

/// The solver the daemon ships and the star-database folder it makes: what a
/// blank path means there (`SolverPathMigration`). Only to recognise them on
/// the review page, never written; wizard_save_test.dart pins them.
const bundledSolverPath = '/opt/openastroara/astap_cli';
const bundledStarDatabasePath = '/var/lib/astap';

/// The wizard's reset-to-stock values for the two clearable Storage fields. The PUT body has no way to
/// say "leave it to the daemon", so these repeat the daemon's own defaults
/// (`ProfileSnapshotNormalizer.BuildDefaults`); wizard_save_test.dart pins the two together.
const wizardStockSaveDirectory = '/media/openastroara';
const wizardStockFilenameTemplate =
    r'$$TARGETNAME$$\\$$DATEMINUS12$$\\$$IMAGETYPE$$\\$$DATETIME$$_$$FILTER$$_$$EXPOSURETIME$$s';

/// §37.4 screen 13 — map the draft's file-saving choices onto the profile's
/// storage section. The screen stores trimmed-or-null strings (null keeps base);
/// the format/compression enums translate from the draft's wizard model
/// (compress true → Zstandard, false → Off; it only affects XISF, #1148).
StorageSettings applyDraftToStorage(StorageSettings base, ProfileDraft d) {
  return base.copyWith(
    saveDirectory: d.chosenSaveDirectory,
    filenameTemplate: d.chosenFilenameTemplate,
    fileFormat: d.chosenFileFormat,
    compression: d.chosenCompression,
  );
}

/// §37.5 screen 15 — map the draft's compact safety choices onto the safety
/// section. Every field is nullable (null keeps base). The §35.1 weather
/// thresholds map through since their enforcement landed; per-trigger actions
/// stay deferred (PORT_DECISIONS 2026-07-07) and alarm knobs are device-local.
SafetyPolicies applyDraftToSafety(SafetyPolicies base, ProfileDraft d) {
  final s = d.safety;
  final flip = d.mount.meridianFlip;
  return base.copyWith(
    meridianFlipAuto: flip == null ? null : flip == MeridianFlipBehavior.auto,
    // With the flip on, the rig leaves this time alone.
    stopBeforeMeridianMin: switch (flip) {
      MeridianFlipBehavior.prompt when base.stopBeforeMeridianMin <= 0 =>
        _stopBeforeMeridianMin,
      MeridianFlipBehavior.never => 0,
      _ => null,
    },
    onUnsafe: d.chosenUnsafeAction,
    autoResumeWhenSafe: s.autoResumeWhenSafe,
    resumeDelayMin: s.resumeDelayMin,
    weatherTriggersEnabled: s.weatherTriggersEnabled,
    maxWindKmh: s.maxWindKmh,
    maxHumidityPct: s.maxHumidityPct,
    minDewDeltaC: s.minDewDeltaC,
    unattendedShutdownEnabled: s.unattendedShutdownEnabled,
    unattendedShutdownWaitMinutes: s.unattendedShutdownWaitMin,
  );
}

/// The settle time, the rotator limits and the AlpacaBridge address. Here null
/// is a value (none), so an emptied field is told apart from an untouched one
/// by [ProfileDraft.clearedFields]. What the rig would refuse is left out: the
/// steps do not let it through, but a draft kept on this device may hold it.
RigSetup applyDraftToRigSetup(RigSetup base, ProfileDraft d) {
  bool cleared(String field) => d.clearedFields.contains(field);
  var next = base;
  if (d.chosenSettleSeconds case final seconds?) {
    next = next.withSettle(seconds);
  } else if (cleared(ClearableField.settleTimeAfterSlew)) {
    next = next.withSettle(null);
  }
  if (d.chosenRotatorLimits case (:final min, :final max)) {
    next = next.withRotator(min, max);
  } else if (cleared(ClearableField.rotatorLimits)) {
    next = next.withRotator(null, null);
  }
  if (d.chosenBridgeAddress case final address?) {
    next = next.withBridge(address);
  } else if (cleared(ClearableField.alpacaBridgeAddress)) {
    next = next.withBridge(null);
  }
  return next;
}

/// Writes the rig setup when the user changed it. A rig too old to have the
/// section keeps working as it did.
Future<void> _saveRigSetup(ProfileApi api, ProfileDraft d) async {
  const probe = RigSetup();
  final touched =
      applyDraftToRigSetup(probe, d) != probe ||
      d.clearedFields.any(
        const {
          ClearableField.settleTimeAfterSlew,
          ClearableField.rotatorLimits,
          ClearableField.alpacaBridgeAddress,
        }.contains,
      );
  if (!touched) return;
  final loaded = await readRigSetup(api);
  if (loaded == null) return;
  final next = applyDraftToRigSetup(loaded.value, d);
  if (next == loaded.value) return;
  await api.putRigSetupSection(next, ifMatch: loaded.etag);
}

/// Create a new active profile from the wizard draft and layer the configured
/// sections on top. Throws on transport failure — the caller surfaces it.
///
/// Pass the **live** draft (not a copy): a successful create stamps its id onto
/// `d.savedProfileId`, which a retry after a mid-save failure reads to re-use the
/// same profile instead of orphaning a new one.
Future<void> saveWizardProfile(ProfileApi api, ProfileDraft d) async {
  final name = wizardProfileName(d);
  // Create the profile exactly once. If a prior Save got as far as creating it
  // but failed applying a section, the profile already exists (and is active);
  // a retry re-applies the sections onto it rather than orphaning a new profile
  // each attempt.
  if (d.savedProfileId == null) {
    // createProfile throws on an empty/garbled id, so savedProfileId is always a
    // real id here — a retry then re-uses it rather than orphaning a new profile.
    final meta = await api.createProfile(name);
    d
      ..savedProfileId = meta.id
      ..savedProfileName = name;
  }
  // The user went back and gave the profile another name after that attempt.
  final renameError = d.savedProfileName == null || d.savedProfileName == name
      ? null
      : await _trySave(() async {
          await api.renameProfile(d.savedProfileId!, name);
          d.savedProfileName = name;
        });

  // Each section is a GET-overlay-PUT against the active profile; run them
  // concurrently rather than serially (safety alone waits for optics, below).
  // Collect every failure (rather than letting Future.wait drop all but
  // the first) so a partial save reports exactly which sections didn't apply.
  // ADR 0015 — each PUT sends the `ETag` of the copy its GET loaded; the rig
  // refuses a section PUT without one (428) and one over a newer copy (412),
  // and either counts as a section that did not apply. So a section whose copy
  // another section's PUT changes on the rig is read only after that PUT. The
  // one such link: an optics write that changes the optics clears the
  // first-flip state in safety (§58.8, `FileProfileStore.WithOptics` /
  // `ProfileSections.WithoutFirstFlip`), which moves the safety tag, so the
  // safety GET waits for the optics PUT. Every other section PUT writes only
  // its own section, and the caller (_saveAndExit) runs this under a
  // non-dismissible spinner that blocks a second Save.
  final opticsSaved = _trySave(
    () => _overlay(api.getOpticsSection, api.putOpticsSection,
        (base) => applyDraftToOptics(base, d)),
  );
  final errors = [renameError, ...await Future.wait([
    _trySave(
      () => _overlay(api.getSiteSection, api.putSiteSection,
          (base) => applyDraftToSite(base, d)),
    ),
    opticsSaved,
    _trySave(
      () => _overlay(api.getImagingDefaultsSection,
          api.putImagingDefaultsSection, (base) => applyDraftToImaging(base, d)),
    ),
    // §63.19 — the OAG derivation needs the base optics reducer factor only
    // when the draft has none (§36.10: a set draft reducer wins), so reading
    // it concurrently with the optics-section save above is race-free either
    // way.
    _trySave(() async {
      final baseOptics = await api.getOptics();
      await _overlay(api.getPhd2Section, api.putPhd2Section,
          (base) => applyDraftToPhd2(base, d, baseOptics: baseOptics));
    }),
    _trySave(
      () => _overlay(api.getPlateSolveSection, api.putPlateSolveSection,
          (base) => applyDraftToPlateSolve(base, d)),
    ),
    _trySave(
      () => _overlay(api.getAutofocusSection, api.putAutofocusSection,
          (base) => applyDraftToAutofocus(base, d)),
    ),
    _trySave(
      () => _overlay(api.getCameraElectronicsSection,
          api.putCameraElectronicsSection,
          (base) => applyDraftToCameraElectronics(base, d)),
    ),
    _trySave(
      () => _overlay(api.getFilterSetSection, api.putFilterSetSection,
          (base) => applyDraftToFilterSet(base, d)),
    ),
    _trySave(
      () => _overlay(api.getStorageSection, api.putStorageSection,
          (base) => applyDraftToStorage(base, d)),
    ),
    // After the optics PUT, landed or not (see above); _trySave never throws.
    opticsSaved.then(
      (_) => _trySave(
        () => _overlay(api.getSafetySection, api.putSafetySection,
            (base) => applyDraftToSafety(base, d)),
      ),
    ),
    _trySave(() => _saveRigSetup(api, d)),
    // The fan replaces the section whole; the GET is for its tag.
    if (d.coolingFan case final fan?)
      _trySave(
        () => _overlay(api.getCoolingFanSection, api.putCoolingFanSection,
            (_) => fan),
      ),
  ])].whereType<Object>().toList();
  if (errors.isNotEmpty) {
    // #1137 — every FAILED section died in transit (no response at all): the
    // daemon stopped answering, it did not refuse anything. The shell keeps the
    // draft on this device and replays it (onto this server, with the profile
    // already created) later; the replay re-applies all sections, so the ones
    // that did land are simply written again.
    if (errors.every((e) => e is DioException && e.response == null)) {
      throw ProfileSaveTransportFailure(errors.length);
    }
    throw ProfileSaveFailure(errors);
  }
}

/// One wizard section write: GET the rig's copy with its `ETag`, overlay the
/// draft, PUT it back with that tag as `If-Match` (ADR 0015).
Future<void> _overlay<T>(
  Future<({T value, String? etag})> Function() get,
  Future<Object?> Function(T value, {String? ifMatch}) put,
  T Function(T base) apply,
) async {
  final loaded = await get();
  await put(apply(loaded.value), ifMatch: loaded.etag);
}

/// Every section PUT that FAILED did so without a response from the daemon
/// (Wi-Fi gone, daemon down, a timeout) and none was rejected — sections that
/// landed before the link dropped are fine. The wizard treats it like saving
/// with no server: keep the draft locally and replay it on reconnect (the
/// replay re-applies every section, idempotently).
class ProfileSaveTransportFailure implements Exception {
  final int sections;
  const ProfileSaveTransportFailure(this.sections);
  @override
  String toString() =>
      'The rig stopped answering while saving $sections profile section(s).';
}

/// Some profile sections did not apply; [errors] holds each one's failure.
class ProfileSaveFailure implements Exception {
  final List<Object> errors;
  const ProfileSaveFailure(this.errors);
  @override
  String toString() =>
      'Failed to save ${errors.length} profile section(s): '
      '${errors.map((e) => e.toString()).join('; ')}';
}

/// Runs a section save and captures its error (null = success) so a concurrent
/// batch can report every failure instead of only the first.
Future<Object?> _trySave(Future<void> Function() body) async {
  try {
    await body();
    return null;
  } catch (e, st) {
    // Log the full error + stack now; the aggregated Exception the caller throws
    // only carries the joined messages, so this keeps each section's trace.
    debugPrint('[wizard] profile section save failed: $e\n$st');
    return e;
  }
}
