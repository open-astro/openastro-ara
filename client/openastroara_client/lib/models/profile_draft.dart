import 'guider_pick.dart';
import 'switch_device.dart' show CoolingFan;

/// Mutable working copy of a profile being built by the §37 wizard.
/// Every field is nullable / has a default — the wizard can be exited at any
/// stage and ARA fills missing fields with the defaults documented in §37.8.
///
/// Per-screen form widgets land in Phase 12b follow-ups; this class is the
/// canonical bag of state the shell hands them.
class ProfileDraft {
  // Stage 1 — Profile basics
  String? profileName;
  String? siteName;
  double? latitudeDeg;
  double? longitudeDeg;
  double? altitudeMeters;
  String? timezone;

  // Stage 2 — Equipment discovery
  String? alpacaBridgeAddress;

  // Whether step 2's last probe saw a device on AlpacaBridge, so the review
  // page only says so when it did. For this wizard session: a draft kept for
  // later is applied to a bridge nobody has looked for yet, so it is not saved.
  bool alpacaBridgeFound = false;

  // Per-device slots (Stage 2 + 3). Null = "— None" per §37.2.
  final EquipmentSlots equipment = EquipmentSlots();

  // Stage 3 per-device specifics
  final TelescopeSettings telescope = TelescopeSettings();
  final CameraSettings camera = CameraSettings();
  final FilterWheelSettings filterWheel = FilterWheelSettings();
  final FocuserSettings focuser = FocuserSettings();
  final MountSettings mount = MountSettings();
  final RotatorSettings rotator = RotatorSettings();
  final GuiderSettings guider = GuiderSettings();

  // Stage 4 — Imaging tools
  final PlateSolveSettings plateSolve = PlateSolveSettings();
  final AutofocusSettings autofocus = AutofocusSettings();
  final FileSavingSettings fileSaving = FileSavingSettings();
  final ImagingDefaults imagingDefaults = ImagingDefaults();

  // Stage 5 — Safety + site
  final SafetyPolicies safety = SafetyPolicies();
  final SitePreferences site = SitePreferences();

  // §37.5 — whether the Site step has seeded its safe starter numbers THIS
  // wizard session: rebuilds on back/forward must not re-seed over an
  // explicit blank.
  bool sitePrefsSeeded = false;

  // Per-screen "skipped" flags so the profile knows to surface "Default —
  // please review in Settings" markers per §37.8.
  final Set<int> skippedScreens = <int>{};

  // #1700 — the camera's cooling fan. Null = not touched: Save keeps the base
  // profile's choice (the wizard's new profile clones it).
  CoolingFan? coolingFan;

  /// §37 clear-field affordance — [ClearableField] keys the user explicitly
  /// reset. The wizard's new profile CLONES the active one, and the mappers
  /// treat a blank field as "keep the cloned value" — so without this, an old
  /// rig's ASTAP path or save directory silently survives into the new
  /// profile with no way to shed it. A key here makes the mapper write the
  /// section DEFAULT instead of keeping the clone; typing into the field
  /// again removes the key (the typed value wins).
  final Set<String> clearedFields = <String>{};

  // §76.2 — whether the "Your equipment" screen has already auto-assigned
  // discovered devices THIS wizard session: re-entering the screen (Back /
  // review Edit) must not re-assign over a slot the user explicitly cleared.
  bool equipmentAutoAssigned = false;

  // §76.2 — friendly display names for assigned devices, keyed by uniqueId.
  // Lives on the draft (not screen-local state) so re-entering the screen
  // shows "Pegasus UPB" rather than the raw id (review r2): the screen widget
  // is recreated on every visit, the draft persists for the session.
  final Map<String, String> deviceNames = <String, String>{};

  // The Alpaca endpoints ("host:port/N", one per host spelling the daemon
  // reported) behind an assigned device, keyed by uniqueId. The Guiding step
  // compares them with the Guide Camera pick: one camera cannot do both jobs.
  final Map<String, List<String>> deviceEndpoints = <String, List<String>>{};

  // Server id of the profile this draft was persisted as, set on the first
  // successful create during Save. A retry after a mid-save failure re-uses it
  // (re-applying the sections) instead of orphaning a new profile each attempt.
  String? savedProfileId;

  // The name that profile has on the server: a later Save under another name
  // renames it.
  String? savedProfileName;
}

/// Canonical [ProfileDraft.clearedFields] keys — the fields where a stale
/// cloned value is actively harmful (wrong solver paths on a new rig, frames
/// landing in the old rig's directory, the old rotator's limits). One key per clearable field so
/// the screens and the wizard_save mappers can't drift on spelling.
abstract final class ClearableField {
  static const String astapBinaryPath = 'plateSolve.astapBinaryPath';
  static const String starDatabasePath = 'plateSolve.starDatabasePath';
  static const String saveDirectory = 'fileSaving.saveDirectory';
  static const String filenameTemplate = 'fileSaving.filenameTemplate';
  static const String alpacaBridgeAddress = 'alpacaBridgeAddress';
  static const String settleTimeAfterSlew = 'mount.settleTimeAfterSlew';
  static const String rotatorLimits = 'rotator.limits';
}

class EquipmentSlots {
  String? cameraDeviceId;
  String? filterWheelDeviceId;
  String? focuserDeviceId;
  String? mountDeviceId;
  String? rotatorDeviceId;
  String? domeDeviceId;
  String? observingConditionsDeviceId;

  /// A rig can carry several switch hubs (power box, dew controller, relay
  /// board) — §6.4 multi-switch is wired daemon-side, so the wizard assigns
  /// them all, not just a default.
  final List<String> switchDeviceIds = [];
  String? safetyMonitorDeviceId;
  String? flatPanelDeviceId;
}

class TelescopeSettings {
  String? name;
  double? focalLengthMm;
  double? apertureMm;
  // Reducer or Barlow factor on the imaging train: 1.0 = none, 0.63 for a
  // Celestron reducer, 2.0 for a 2× Barlow. Null = untouched (keeps the base
  // profile's value; a fresh profile then reads 1.0). It scales the effective
  // focal length and so the field of view, the plate-solve scale, the OAG guide
  // focal length and which star database the rig needs (§36.10).
  double? reducerFactor;
  // Focal ratio derived from focalLengthMm / apertureMm when both set.

  double get effectiveReducer =>
      (reducerFactor != null && reducerFactor! > 0) ? reducerFactor! : 1.0;

  double? get effectiveFocalLengthMm =>
      focalLengthMm == null ? null : focalLengthMm! * effectiveReducer;
}

class CameraSettings {
  double? coolingTargetC;
  double? coolerRampRateCPerMin;
  CoolerWarmupMode warmupMode = CoolerWarmupMode.off;
  int? defaultGain;
  int? defaultOffset;
  int? defaultBin;
  double? pixelSizeMicrons;
  // Sensor size in pixels, from the camera's Alpaca driver (the equipment
  // step's read facts); null until a camera has reported. With the pixel size
  // and the telescope's effective focal length this gives the field of view.
  int? sensorWidthPx;
  int? sensorHeightPx;
  // NEXTGEN §4 — the two electronics values ASCOM never reports (spec-sheet
  // numbers), so a fresh setup ends exposure-planning-ready without a Settings
  // detour. QE is entered as a percent (0–100); the profile stores a fraction.
  double? readNoiseE;
  double? qePeakPct;
}

enum CoolerWarmupMode { off, ramp, immediate }

class FilterWheelSettings {
  final List<FilterDef> filters = <FilterDef>[];
}

class FilterDef {
  String? name;
  FilterType? type;

  /// The filter's passband WIDTH in nm (the "3nm / 6nm / 12nm" printed on
  /// narrowband filters — NOT the line center). This is the number the
  /// Optimal-Sub (Glover) math needs; without it, narrowband exposure
  /// suggestions fall back to a generic 7 nm.
  double? bandwidthNm;
  int? focusOffsetSteps;
}

enum FilterType { broadband, narrowband, clear, luminance }

class FocuserSettings {
  double? stepSizeMicrons;
  int? backlashInSteps;
  int? backlashOutSteps;
  bool temperatureCompensationEnabled = false;
  double? temperatureCompensationSlope;
}

class MountSettings {
  String? name;
  double? slewRateDegPerSec;
  // Null = not touched: Save keeps what the rig has.
  MeridianFlipBehavior? meridianFlip;
  Duration? settleTimeAfterSlew;
}

/// What the mount does at the meridian. [prompt] stops it before, pauses the
/// plan and alerts; [never] neither flips nor stops.
enum MeridianFlipBehavior { auto, prompt, never }

class RotatorSettings {
  // The limits, both or neither.
  double? minAngleDeg;
  double? maxAngleDeg;
  double? stepDeg;
  // Null: the rotator has not said.
  bool? reverse;
}

class GuiderSettings {
  String hostPort = 'localhost:4400';
  // §63.17 — guide-camera selection (a daemon choice string, verbatim from
  // GET /equipment/guider/choices). Null = untouched, keeps the base profile's
  // value on Save (like the other nullable draft fields).
  // #1861 — the pick carries the camera, its Alpaca UniqueID and the server
  // endpoint together. Null = untouched camera: keeps the base profile's
  // camera, UniqueID and server.
  GuiderPick? guiderPick;
  String? get guiderCamera => guiderPick?.camera;
  // A bare camera name (a restored draft, tests): no UniqueID known, and the
  // endpoint is the one the name itself carries.
  set guiderCamera(String? v) {
    if (v == null) {
      guiderPick = null;
      return;
    }
    final e = parseAlpacaChoiceEndpoint(v);
    guiderPick = GuiderPick(camera: v, host: e?.host, port: e?.port);
  }

  // §63.17 — mount / aux-mount / rotator selections (daemon choice strings,
  // same format as guiderCamera). Null = untouched, keeps the base profile's
  // value on Save; empty string = explicit "keep the guider's current pick".
  String? guiderMount;
  String? guiderAuxMount;
  String? guiderRotator;
  // §63.19 — guide setup type ('guide_scope' | 'oag') + the guide-scope
  // optics. Null = untouched, keeps the base profile's value on Save. With
  // 'oag' the guide focal length is DERIVED from the telescope screen's
  // focal length at save time, so guideFocalLengthMm only applies to
  // 'guide_scope'; the pixel size is the guide camera's own either way.
  String? setupType;
  int? guideFocalLengthMm;
  double? guidePixelSizeUm;
  double ditherMainPx = 5.0;
  double settleArcsec = 1.5;
  Duration settleDuration = const Duration(seconds: 10);

  // §76.2 screen 4 — the user's guide exposure range (Joey: mount-dependent —
  // an iOptron guides best at 0.5–2 s, slower mounts want longer). ONE choice,
  // TWO consumers: the dark-library build coverage AND the guider's exposure
  // bounds, so they can never disagree. Defaults = OpenAstro Guider's own
  // (1.0–6.0 s).
  int darkMinExposureMs = 1000;
  int darkMaxExposureMs = 6000;

  /// "Build dark library now" toggle — on Finish, S4 kicks the build over the
  /// range above. Default ON (wizard time = capped-scope time).
  bool buildDarksOnFinish = true;

  /// Frames per exposure step for the darks build (advanced; guider default).
  int darkFrameCount = 5;
}

class PlateSolveSettings {
  String? astapBinaryPath;
  String? starDatabasePath;
  // Nullable so a blank/untouched field preserves the base profile's value on
  // Save (the wizard draft starts fresh; null = "not set by the user"). The
  // screen shows 30 / 2 as defaults but only writes on user input.
  double? searchRadiusDeg;
  int? downsampleFactor;
  // §36.10 — the ASTAP database(s) the fifth screen recommended for this rig
  // (one per camera whose field is known, not yet installed) and whether to
  // download them on the rig after Save (default yes). Empty = nothing to
  // fetch (field unknown, too narrow to solve, or already installed).
  List<String> solverDatabasePackageIds = const [];
  bool downloadSolverDatabase = true;
}

class AutofocusSettings {
  // Wizard-collected subset of the profile's autofocus section. All nullable so a
  // blank/untouched field preserves the base profile's value on Save (null =
  // "not set by the user"), matching the other §37.4 screens. These map 1:1 onto
  // the AutofocusSettings *section* DTO (see wizard_save.applyDraftToAutofocus).
  int? exposureSeconds;
  int? steps;
  int? stepSize;
  bool? runAfterFilterChange;
  // §59.4/§59.14 — the §59.13 wire string (`refractor|sct|mak|rc|newtonian|other`);
  // kept as a string here so this bag stays import-free, converted to the settings
  // enum in wizard_save.applyDraftToAutofocus.
  String? telescopeType;
}

class FileSavingSettings {
  // All nullable so a blank/untouched field preserves the base profile's value on
  // Save (null = "not set"), mapped onto the profile's storage section in
  // wizard_save.applyDraftToStorage. [compress] maps onto the section's
  // compression (true → Zstandard, false → Off); like the section, it applies
  // only to XISF — FITS is always written uncompressed (#1148).
  String? saveDirectory;
  ImageFormat? format;
  bool? compress;
  String? filenameTemplate;
}

enum ImageFormat { fits, xisf }

class ImagingDefaults {
  // Screen 14's subset. Nullable so a blank/untouched field keeps the base on
  // Save. Gain/offset/bin + cooling are collected on the Camera screen (5) and
  // mapped from `d.camera`, so they're intentionally not duplicated here.
  Duration? exposure;
  FrameType? frameType;
}

enum FrameType { light, dark, bias, flat }

class SafetyPolicies {
  // Wizard subset that maps onto the profile's safety section: the general
  // unsafe-conditions reaction + auto-resume behaviour, plus the §35.1
  // weather thresholds now that their enforcement landed (a breach reacts via
  // the same on_unsafe policy — per-trigger actions stay deferred by design,
  // PORT_DECISIONS 2026-07-07). All nullable (null keeps base). Alarm
  // sound/delay are device-local knobs (Settings → Notifications), not
  // profile fields, so the wizard doesn't carry them.
  UnsafeConditionAction? onUnsafe;
  bool? autoResumeWhenSafe;
  int? resumeDelayMin;
  bool? weatherTriggersEnabled;
  int? maxWindKmh;
  int? maxHumidityPct;
  double? minDewDeltaC;
  // §58.12 — the "when something's wrong and I'm not here" countdown
  // (playbook screen 15's client-offline auto-abort): whether the unattended
  // graceful shutdown runs, and how many minutes of unattended silence arm it.
  bool? unattendedShutdownEnabled;
  int? unattendedShutdownWaitMin;
}

/// Mirrors the safety section's `UnsafeAction` (mapped in wizard_save) — what to
/// do when the safety monitor reports conditions are unsafe.
enum UnsafeConditionAction { pauseAndPark, parkOnly, abortAndPark, ignore }

class SitePreferences {
  // Wizard subset that maps onto the profile's site section. Nullable (null keeps
  // base). The horizon altitude is the hard floor below which targets aren't
  // observed. §37.5: the max-sequence-runtime cap landed with its sequencer
  // consumer (0 = no limit); a soft-warning altitude stays deferred (see
  // the P1–P5 issue backlog).
  double? hardMinAltitudeDeg;
  TwilightOption? twilight;
  int? maxSequenceRuntimeMin;
  double? softWarningAltitudeDeg;
  // Sky darkness (null keeps base). SQM 0 = not measured (Bortle-derived).
  int? bortleClass;
  double? sqmMagPerArcsec2;
}

/// Mirrors the site section's `TwilightDefinition` (mapped in wizard_save) — how
/// dark it must be before imaging starts/ends.
enum TwilightOption { civil, nautical, astronomical }
