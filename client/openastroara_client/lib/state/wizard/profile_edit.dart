import 'package:collection/collection.dart';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../models/discovered_device.dart';
import '../../models/guider_pick.dart';
import '../../models/profile_draft.dart' show CoolerWarmupMode, FilterDef, ProfileDraft;
import '../../models/server.dart';
import '../../models/switch_device.dart' show CoolingFan;
import '../../screens/wizard/wizard_facts_apply.dart' show inferFilterType;
import '../../screens/wizard/wizard_review_values.dart';
import '../../screens/wizard/wizard_save.dart';
import '../../services/profile_api.dart';
import '../../services/profile_gear_api.dart';
import '../settings/autofocus_settings_state.dart';
import '../settings/camera_electronics_state.dart';
import '../settings/equipment_connection_state.dart';
import '../settings/filter_set_state.dart';
import '../settings/imaging_defaults_state.dart';
import '../settings/optics_settings_state.dart';
import '../settings/phd2_settings_state.dart';
import '../settings/plate_solve_settings_state.dart';
import '../settings/rig_setup_state.dart';
import '../settings/safety_policies_state.dart';
import '../settings/site_settings_state.dart';
import '../settings/storage_settings_state.dart';
import 'equipment_slots.dart';

/// Editing a saved profile in the setup wizard.
///
/// The rule: what the user did not touch does not change. So the draft starts
/// from the saved values ([_fields], one line a field), and Save compares: what
/// the draft says now against what it said before anyone touched it. Only the
/// keys that differ go into the rig's own copy of a section, and a section with
/// none is not written. Whatever a mapper does on its own (a rounding, a
/// guess, a default) is on both sides and cancels out.

/// Builds the devices client of a rig; a test puts its own here.
final profileGearApiFactoryProvider =
    Provider<ProfileGearApi Function(AraServer)>((_) => ProfileGearApi.new);

/// The parts of a profile the wizard shows, in the order Save writes them.
/// Safety goes before optics: an optics write clears the first-flip state in
/// safety on the rig, which moves the safety tag (§58.8).
enum ProfileSection {
  site,
  safety,
  optics,
  imaging,
  electronics,
  filters,
  plateSolve,
  autofocus,
  storage,
  guider,
  coolingFan,

  /// Not on a rig with older software: such an edit goes without it.
  rigSetup,
}

/// The rig's copy of one section as the rig sent it, and the tag a write of it
/// must carry.
typedef SavedSection = ({Map<String, dynamic> json, String? etag});

/// How one section is read, written and changed by the draft.
class _Spec<T> {
  const _Spec(
    this.route, {
    required this.toJson,
    required this.fromJson,
    required this.apply,
  });

  final String route;
  final Map<String, dynamic> Function(T) toJson;
  final T Function(Map<String, dynamic>) fromJson;
  final T Function(T saved, ProfileDraft d, ProfileEditSession s) apply;

  Future<SavedSection> load(ProfileApi api) async =>
      _saved(await api.getSectionJson(route, check: fromJson));

  Future<SavedSection> write(
    ProfileApi api,
    Map<String, dynamic> json,
    String? ifMatch,
  ) async => _saved(
    await api.putSectionJson(route, json, check: fromJson, ifMatch: ifMatch),
  );

  Map<String, dynamic> changedBy(
    Map<String, dynamic> json,
    ProfileDraft d,
    ProfileEditSession s,
  ) => toJson(apply(fromJson(json), d, s));

  /// [json] as the client writes it, to compare with what the draft makes.
  Map<String, dynamic> typed(Map<String, dynamic> json) =>
      toJson(fromJson(json));

  static SavedSection _saved(
    ({Map<String, dynamic> value, String? etag}) r,
  ) => (json: r.value, etag: r.etag);
}

final Map<ProfileSection, _Spec<Object?>> _specs = {
  ProfileSection.site: _Spec<SiteSettings>(
    'site',
    toJson: ProfileApi.siteSettingsToJson,
    fromJson: ProfileApi.siteSettingsFromJson,
    apply: (v, d, _) => applyDraftToSite(v, d),
  ),
  ProfileSection.safety: _Spec<SafetyPolicies>(
    'safety',
    toJson: ProfileApi.safetyPoliciesToJson,
    fromJson: ProfileApi.safetyPoliciesFromJson,
    apply: (v, d, _) => applyDraftToSafety(v, d),
  ),
  ProfileSection.optics: _Spec<OpticsSettings>(
    'optics',
    toJson: ProfileApi.opticsToJson,
    fromJson: ProfileApi.opticsFromJson,
    apply: (v, d, _) => applyDraftToOptics(v, d),
  ),
  ProfileSection.imaging: _Spec<ImagingDefaults>(
    'imaging-defaults',
    toJson: ProfileApi.imagingDefaultsToJson,
    fromJson: ProfileApi.imagingDefaultsFromJson,
    apply: (v, d, _) => applyDraftToImaging(v, d),
  ),
  ProfileSection.electronics: _Spec<CameraElectronics>(
    'camera-electronics',
    toJson: ProfileApi.cameraElectronicsToJson,
    fromJson: ProfileApi.cameraElectronicsFromJson,
    apply: (v, d, _) => applyDraftToCameraElectronics(v, d),
  ),
  ProfileSection.filters: _Spec<FilterSetSettings>(
    'filter-set',
    toJson: ProfileApi.filterSetToJson,
    fromJson: ProfileApi.filterSetFromJson,
    apply: (v, d, _) => _editedFilters(v, d),
  ),
  ProfileSection.plateSolve: _Spec<PlateSolveSettings>(
    'plate-solve',
    toJson: ProfileApi.plateSolveSettingsToJson,
    fromJson: ProfileApi.plateSolveSettingsFromJson,
    apply: (v, d, _) => applyDraftToPlateSolve(v, d),
  ),
  ProfileSection.autofocus: _Spec<AutofocusSettings>(
    'autofocus',
    toJson: ProfileApi.autofocusSettingsToJson,
    fromJson: ProfileApi.autofocusSettingsFromJson,
    apply: (v, d, _) => applyDraftToAutofocus(v, d),
  ),
  ProfileSection.storage: _Spec<StorageSettings>(
    'storage',
    toJson: ProfileApi.storageSettingsToJson,
    fromJson: ProfileApi.storageSettingsFromJson,
    apply: (v, d, _) => applyDraftToStorage(v, d),
  ),
  ProfileSection.guider: _Spec<Phd2Settings>(
    'phd2',
    toJson: ProfileApi.phd2SettingsToJson,
    fromJson: ProfileApi.phd2SettingsFromJson,
    apply: (v, d, s) => applyDraftToPhd2(v, d, baseOptics: s.saved.optics),
  ),
  ProfileSection.coolingFan: _Spec<CoolingFan>(
    'cooling-fan',
    toJson: (v) => v.toJson(),
    fromJson: ProfileApi.coolingFanFromJson,
    apply: (v, d, _) => d.coolingFan ?? v,
  ),
  ProfileSection.rigSetup: _Spec<RigSetup>(
    'rig-setup',
    toJson: ProfileApi.rigSetupToJson,
    fromJson: ProfileApi.rigSetupFromJson,
    apply: (v, d, _) => applyDraftToRigSetup(v, d),
  ),
};

/// The filter list as typed. A name the profile already has keeps its kind and
/// its bandwidth, which the wizard does not show; only a new name is guessed.
FilterSetSettings _editedFilters(FilterSetSettings saved, ProfileDraft d) {
  String key(String name) => name.trim().toLowerCase();
  final known = {for (final f in saved.filters) key(f.name): f};
  final seen = <String>{};
  return FilterSetSettings(
    filters: [
      for (final f in d.filterWheel.filters)
        if (f.name?.trim() case final name?
            when name.isNotEmpty && seen.add(key(name)))
          PlanningFilter(
            name: name,
            kind: known[key(name)]?.kind ?? FilterSetNotifier.guessKind(name),
            bandwidthNm:
                f.bandwidthNm ?? known[key(name)]?.bandwidthNm ?? 0,
          ),
    ],
  );
}

/// One saved value the wizard can show and change: a line in [_fields].
class _Field {
  const _Field(
    this.section,
    this.key,
    this.fill, {
    this.isBlank,
    this.savesBlank = false,
    this.blank,
  });

  final ProfileSection section;

  /// Its key in the section's JSON.
  final String key;

  /// Puts the saved section's value into the draft.
  final void Function(ProfileDraft d, Map<String, dynamic> saved) fill;

  /// The user emptied its input. Null: it cannot be emptied, or has none.
  final bool Function(ProfileDraft d)? isBlank;

  /// An emptied input is a choice and is saved as [blank]. Otherwise the saved
  /// value comes back when the user leaves the step.
  final bool savesBlank;
  final Object? blank;
}

double? _known(Object? v) => v is num && v > 0 ? v.toDouble() : null;
double _num(Object? v) => (v as num).toDouble();
int? _notNegative(Object? v) => v is num && v >= 0 ? v.toInt() : null;
String? _text(Object? v) =>
    v is String && v.trim().isNotEmpty ? v.trim() : null;

/// Saved value -> draft, one line a field. To make the wizard edit another
/// value, add its line here (and the mapper that writes it in wizard_save).
final List<_Field> _fields = [
  // Step 1.
  _Field(ProfileSection.site, 'site_name', (d, s) => d.siteName = _text(s['site_name']), isBlank: (d) => d.siteName == null, savesBlank: true, blank: ''),
  _Field(ProfileSection.site, 'latitude_deg', (d, s) => d.latitudeDeg = _num(s['latitude_deg']), isBlank: (d) => d.latitudeDeg == null),
  _Field(ProfileSection.site, 'longitude_deg', (d, s) => d.longitudeDeg = _num(s['longitude_deg']), isBlank: (d) => d.longitudeDeg == null),
  _Field(ProfileSection.site, 'elevation_m', (d, s) => d.altitudeMeters = _num(s['elevation_m']), isBlank: (d) => d.altitudeMeters == null),
  _Field(ProfileSection.site, 'time_zone', (d, s) => d.timezone = _text(s['time_zone']), isBlank: (d) => d.timezone == null),
  _Field(ProfileSection.site, 'bortle_class', (d, s) => d.site.bortleClass = _num(s['bortle_class']).toInt(), isBlank: (d) => d.site.bortleClass == null),
  _Field(ProfileSection.site, 'sqm_mag_per_arcsec2', (d, s) => d.site.sqmMagPerArcsec2 = _num(s['sqm_mag_per_arcsec2']), isBlank: (d) => d.site.sqmMagPerArcsec2 == null),
  // Step 2.
  _Field(ProfileSection.rigSetup, 'alpaca_bridge_address', (d, s) => d.alpacaBridgeAddress = _text(s['alpaca_bridge_address']), isBlank: (d) => d.alpacaBridgeAddress == null, savesBlank: true),
  // Step 3.
  _Field(ProfileSection.optics, 'focal_length_mm', (d, s) => d.telescope.focalLengthMm = _known(s['focal_length_mm']), isBlank: (d) => d.chosenFocalLengthMm == null, savesBlank: true, blank: 0),
  _Field(ProfileSection.optics, 'aperture_mm', (d, s) => d.telescope.apertureMm = _known(s['aperture_mm']), isBlank: (d) => d.chosenApertureMm == null, savesBlank: true, blank: 0),
  _Field(ProfileSection.optics, 'reducer_factor', (d, s) => d.telescope.reducerFactor = _num(s['reducer_factor'])),
  _Field(ProfileSection.optics, 'pixel_size_um', (d, s) => d.camera.pixelSizeMicrons = _known(s['pixel_size_um']), isBlank: (d) => d.chosenPixelSizeUm == null, savesBlank: true, blank: 0),
  _Field(ProfileSection.optics, 'sensor_width_px', (d, s) => d.camera.sensorWidthPx = _known(s['sensor_width_px'])?.toInt()),
  _Field(ProfileSection.optics, 'sensor_height_px', (d, s) => d.camera.sensorHeightPx = _known(s['sensor_height_px'])?.toInt()),
  _Field(ProfileSection.imaging, 'cooler_target_c', (d, s) => d.camera.coolingTargetC = _num(s['cooler_target_c']), isBlank: (d) => d.camera.coolingTargetC == null),
  _Field(ProfileSection.imaging, 'warmup_at_session_end', (d, s) => d.camera.warmupMode = s['warmup_at_session_end'] == true ? CoolerWarmupMode.ramp : CoolerWarmupMode.off),
  _Field(ProfileSection.imaging, 'gain', (d, s) => d.camera.defaultGain = _notNegative(s['gain']), isBlank: (d) => d.camera.defaultGain == null),
  _Field(ProfileSection.imaging, 'offset', (d, s) => d.camera.defaultOffset = _notNegative(s['offset']), isBlank: (d) => d.camera.defaultOffset == null),
  _Field(ProfileSection.electronics, 'read_noise_e', (d, s) => d.camera.readNoiseE = _known(s['read_noise_e']), isBlank: (d) => d.chosenReadNoiseE == null, savesBlank: true, blank: 0),
  // A fraction there, a percent here (0.57 must not show as 56.99999999999999).
  _Field(ProfileSection.electronics, 'quantum_efficiency_peak', (d, s) => d.camera.qePeakPct = _percent(_known(s['quantum_efficiency_peak'])), isBlank: (d) => _known(d.camera.qePeakPct) == null, savesBlank: true, blank: 0),
  _Field(ProfileSection.filters, 'filters', _fillFilters),
  _Field(ProfileSection.autofocus, 'backlash_in_steps', (d, s) => d.focuser.backlashInSteps = _notNegative(s['backlash_in_steps']), isBlank: (d) => d.focuser.backlashInSteps == null, savesBlank: true, blank: 0),
  _Field(ProfileSection.autofocus, 'backlash_out_steps', (d, s) => d.focuser.backlashOutSteps = _notNegative(s['backlash_out_steps']), isBlank: (d) => d.focuser.backlashOutSteps == null, savesBlank: true, blank: 0),
  // The choice is this key and stop_before_meridian_min together.
  _Field(ProfileSection.safety, 'meridian_flip_auto', (d, s) => d.mount.meridianFlip = meridianFlipOf(ProfileApi.safetyPoliciesFromJson(s))),
  _Field(ProfileSection.rigSetup, 'slew_settle_seconds', (d, s) => d.mount.settleTimeAfterSlew = switch (s['slew_settle_seconds']) {
    final num n => Duration(seconds: n.toInt()),
    _ => null,
  }, isBlank: (d) => d.mount.settleTimeAfterSlew == null, savesBlank: true),
  _Field(ProfileSection.rigSetup, 'rotator_min_angle_deg', (d, s) => d.rotator.minAngleDeg = (s['rotator_min_angle_deg'] as num?)?.toDouble(), isBlank: (d) => d.rotator.minAngleDeg == null, savesBlank: true),
  _Field(ProfileSection.rigSetup, 'rotator_max_angle_deg', (d, s) => d.rotator.maxAngleDeg = (s['rotator_max_angle_deg'] as num?)?.toDouble(), isBlank: (d) => d.rotator.maxAngleDeg == null, savesBlank: true),
  // Step 4. host and port share one input.
  _Field(ProfileSection.guider, 'host', (d, s) => d.guider.hostPort = ReviewValues.address(s['host'] as String, (s['port'] as num).toInt())),
  _Field(ProfileSection.guider, 'dither_main_px', (d, s) => d.guider.ditherMainPx = _num(s['dither_main_px'])),
  _Field(ProfileSection.guider, 'settle_arcsec', (d, s) => d.guider.settleArcsec = _num(s['settle_arcsec'])),
  _Field(ProfileSection.guider, 'settle_time_sec', (d, s) => d.guider.settleDuration = Duration(seconds: (s['settle_time_sec'] as num).toInt())),
  _Field(ProfileSection.guider, 'guider_camera', _fillGuideCamera, isBlank: (d) => d.guider.guiderPick == null),
  _Field(ProfileSection.guider, 'guider_mount', (d, s) => d.guider.guiderMount = s['guider_mount'] as String?),
  _Field(ProfileSection.guider, 'guider_aux_mount', (d, s) => d.guider.guiderAuxMount = s['guider_aux_mount'] as String?),
  _Field(ProfileSection.guider, 'guider_rotator', (d, s) => d.guider.guiderRotator = s['guider_rotator'] as String?),
  _Field(ProfileSection.guider, 'guider_setup_type', (d, s) => d.guider.setupType = s['guider_setup_type'] as String?),
  // An off-axis guider's focal length follows from the main optics.
  _Field(ProfileSection.guider, 'guide_focal_length', (d, s) => d.guider.guideFocalLengthMm = s['guider_setup_type'] == 'oag' ? null : _known(s['guide_focal_length'])?.toInt(), isBlank: (d) => d.guider.setupType != 'oag' && d.guider.guideFocalLengthMm == null, savesBlank: true, blank: 0),
  _Field(ProfileSection.guider, 'guide_pixel_size', (d, s) => d.guider.guidePixelSizeUm = _known(s['guide_pixel_size']), isBlank: (d) => d.guider.guidePixelSizeUm == null, savesBlank: true, blank: 0),
  _Field(ProfileSection.guider, 'guide_exposure_min_ms', (d, s) => d.guider.darkMinExposureMs = (s['guide_exposure_min_ms'] as num).toInt()),
  _Field(ProfileSection.guider, 'guide_exposure_max_ms', (d, s) => d.guider.darkMaxExposureMs = (s['guide_exposure_max_ms'] as num).toInt()),
];

double? _percent(double? fraction) => fraction == null
    ? null
    : double.parse((fraction * 100).toStringAsFixed(6));

void _fillFilters(ProfileDraft d, Map<String, dynamic> saved) =>
    d.filterWheel.filters
      ..clear()
      ..addAll([
        for (final f in (saved['filters'] as List).cast<Map>())
          FilterDef()
            ..name = f['name'] as String
            ..type = inferFilterType(f['name'] as String)
            ..bandwidthNm = _known(f['bandwidth_nm']),
      ]);

void _fillGuideCamera(ProfileDraft d, Map<String, dynamic> saved) {
  final camera = _text(saved['guider_camera']);
  d.guider.guiderPick = camera == null
      ? null
      : GuiderPick(
          camera: saved['guider_camera'] as String,
          uniqueId: saved['guider_camera_alpaca_unique_id'] as String,
          host: _text(saved['guider_alpaca_host']),
          port: _known(saved['guider_alpaca_port'])?.toInt(),
        );
}

/// What the guider itself holds of the guider section: a change of one of
/// these is pushed to it. The rest (dither, settling, its address) Ara uses.
const _guiderKeys = {
  'guider_camera',
  'guider_camera_alpaca_unique_id',
  'guider_mount',
  'guider_aux_mount',
  'guider_rotator',
  'guider_alpaca_host',
  'guider_alpaca_port',
  'guider_setup_type',
  'guide_focal_length',
  'guide_pixel_size',
  'guide_exposure_min_ms',
  'guide_exposure_max_ms',
};

/// What decides which star database the rig needs.
const _viewKeys = {
  'focal_length_mm',
  'reducer_factor',
  'pixel_size_um',
  'guider_camera',
  'guider_setup_type',
  'guide_focal_length',
  'guide_pixel_size',
};

/// The devices an edit changes; empty where the user changed none.
typedef GearChanges = ({
  List<DiscoveredDevice> connect,
  List<EquipmentDeviceType> forget,
  List<String> removeSwitches,
  bool noSwitchLeft,
});

/// What Save would do now.
class ProfileEditPlan {
  const ProfileEditPlan({
    required this.changed,
    required this.newName,
    required this.gear,
  });

  /// The keys the user changed, by section. A section that is not here is not
  /// written.
  final Map<ProfileSection, Set<String>> changed;
  final String? newName;
  final GearChanges gear;

  bool get changesGear =>
      gear.connect.isNotEmpty ||
      gear.forget.isNotEmpty ||
      gear.removeSwitches.isNotEmpty;

  bool get isEmpty => changed.isEmpty && newName == null && !changesGear;

  bool get pushesGuider =>
      changed[ProfileSection.guider]?.any(_guiderKeys.contains) ?? false;

  /// The optics or a camera changed, so the rig may need another star database.
  bool get changesView =>
      gear.connect.any((d) => d.deviceType == EquipmentDeviceType.camera) ||
      changed.values.any((keys) => keys.any(_viewKeys.contains));
}

/// An open edit of one profile: the rig's copy as it was read, and the draft
/// the wizard's steps change.
class ProfileEditSession {
  ProfileEditSession({
    required this.profileId,
    required this.profileName,
    required Map<ProfileSection, SavedSection> sections,
    required this.gear,
    this.horizonMeasured = false,
  }) : _sections = {...sections} {
    draft
      ..profileName = profileName
      ..savedProfileId = profileId
      ..savedProfileName = profileName
      // Nothing is picked, seeded, photographed or downloaded by itself here.
      ..equipmentAutoAssigned = true
      ..sitePrefsSeeded = true
      ..guider.buildDarksOnFinish = false
      ..plateSolve.downloadSolverDatabase = false;
    for (final f in _fields) {
      if (_sections[f.section] case final saved?) f.fill(draft, saved.json);
    }
    for (final d in gear ?? const <DiscoveredDevice>[]) {
      final id = slotId(d);
      if (d.deviceType == EquipmentDeviceType.switchDevice) {
        draft.equipment.switchDeviceIds.add(id);
      } else {
        draft.equipment.assign(d.deviceType, id);
      }
      _name(d);
    }
    for (final s in _sections.keys) {
      _untouched[s] = _view(s);
    }
  }

  final String profileId;

  /// The name on the rig.
  String profileName;

  /// The devices the profile remembers, switched off ones too. Null: the rig
  /// could not say, so an edit leaves them alone.
  final List<DiscoveredDevice>? gear;
  final bool horizonMeasured;

  final draft = ProfileDraft();

  /// The user ticked or unticked the star database themselves.
  bool databaseChosen = false;

  /// The guider still has to hear of a change that is saved.
  bool guiderToTell = false;

  /// A Save put a part of the changes on the rig and then stopped, so what
  /// follows a Save (the guider, the settings pages) is still to come.
  bool _landedSome = false;

  /// A new name whose answer never came: the rig may have it.
  String? _nameSent;

  /// The rig may hold more of this edit than [plan] can see: a write that got
  /// no answer, or a Save that stopped halfway. Only another Save settles it,
  /// also when every value is back to what it was.
  bool get unfinished =>
      _landedSome ||
      _nameSent != null ||
      _unanswered.isNotEmpty ||
      guiderToTell;

  final Map<ProfileSection, SavedSection> _sections;

  /// What the draft made of each section before anyone touched it.
  final Map<ProfileSection, Map<String, dynamic>> _untouched = {};

  /// Writes whose answer never came: they may have reached the rig.
  final Map<ProfileSection, ({Map<String, dynamic> body, Map<String, dynamic> view})>
  _unanswered = {};

  final Map<String, DiscoveredDevice> _picked = {};

  /// Another device, or the same one at another address: the profile
  /// remembers a device with its address, so the rig has to hear of both.
  static bool _moved(DiscoveredDevice a, DiscoveredDevice b) =>
      slotId(a) != slotId(b) ||
      a.hostName != b.hostName ||
      a.ipAddress != b.ipAddress ||
      a.ipPort != b.ipPort ||
      a.alpacaDeviceNumber != b.alpacaDeviceNumber ||
      a.useHttps != b.useHttps;

  /// The id a device fills its slot with.
  static String slotId(DiscoveredDevice d) => d.uniqueId.isNotEmpty
      ? d.uniqueId
      : (d.alpacaEndpoints.firstOrNull ?? d.name);

  static bool _same(Object? a, Object? b) =>
      const DeepCollectionEquality().equals(a, b);

  void _name(DiscoveredDevice d) {
    draft.deviceNames[slotId(d)] = d.name;
    draft.deviceEndpoints[slotId(d)] = d.alpacaEndpoints;
  }

  /// The profile has [name] on the rig.
  void _named(String name) {
    _nameSent = null;
    profileName = name;
    draft.savedProfileName = name;
  }

  /// The user chose [device] for the [type] slot, or none.
  void pick(EquipmentDeviceType type, DiscoveredDevice? device) {
    if (device != null) {
      _picked[slotId(device)] = device;
      _name(device);
    }
    final id = device == null ? null : slotId(device);
    if (type == EquipmentDeviceType.switchDevice) {
      if (id != null && !draft.equipment.switchDeviceIds.contains(id)) {
        draft.equipment.switchDeviceIds.add(id);
      }
      return;
    }
    draft.equipment.assign(type, id);
    if (type == EquipmentDeviceType.camera) {
      // The saved sensor is the saved camera's. The rig reads the new one's.
      if (id == _savedDevice(type)) {
        for (final f in _fields) {
          if (f.key.startsWith('sensor_')) {
            f.fill(draft, _sections[f.section]!.json);
          }
        }
      } else {
        draft.camera
          ..sensorWidthPx = null
          ..sensorHeightPx = null;
      }
    }
  }

  String? _savedDevice(EquipmentDeviceType type) {
    final d = gear?.where((d) => d.deviceType == type).lastOrNull;
    return d == null ? null : slotId(d);
  }

  /// The guide camera and the main camera are the saved ones.
  bool get camerasUntouched =>
      guideCameraUntouched &&
      draft.equipment.cameraDeviceId ==
          _savedDevice(EquipmentDeviceType.camera);

  bool get guideCameraUntouched =>
      (draft.guider.guiderCamera ?? '') == saved.guider.guiderCamera;

  /// The guide mount the guiding step filled in for a newly picked guide
  /// camera. Null: the mount is the saved one or the user's own pick.
  String? guideMountFilled;

  /// The new guide camera's pixel size, while it is still read off its driver.
  /// Save and the star database wait for it.
  Future<void>? guideCameraRead;

  /// The guiding step was filled in for a guide camera that is not picked any
  /// more: its pixel size goes, and a mount Ara chose for it.
  void leaveGuideCamera() {
    draft.guider.guidePixelSizeUm = null;
    if (guideMountFilled != null &&
        draft.guider.guiderMount == guideMountFilled) {
      restore(const {'guider_mount'});
    }
    guideMountFilled = null;
  }

  /// Back to the saved guide camera, with its pixel size and its mount.
  void restoreGuideCamera() {
    leaveGuideCamera();
    restore(const {'guider_camera', 'guide_pixel_size'});
  }

  /// The guider values [keys] are the saved ones again.
  void restore(Set<String> keys) {
    for (final f in _fields) {
      if (f.section == ProfileSection.guider && keys.contains(f.key)) {
        f.fill(draft, _sections[f.section]!.json);
      }
    }
  }

  /// A step was left: an input that needs a value and was emptied has its saved
  /// one again, so the review page and the step say the same.
  void restoreBlanks() {
    for (final f in _fields) {
      if (!f.savesBlank && (f.isBlank?.call(draft) ?? false)) {
        f.fill(draft, _sections[f.section]!.json);
      }
    }
    draft.profileName ??= profileName;
  }

  /// [section] as the draft has it now.
  Map<String, dynamic> _view(ProfileSection section) {
    final json = _specs[section]!.changedBy(
      _sections[section]!.json,
      draft,
      this,
    );
    return {
      ...json,
      for (final f in _fields)
        if (f.section == section && f.savesBlank && f.isBlank!(draft))
          f.key: f.blank,
    };
  }

  /// The rig's copy of [section] with the user's changes in it.
  Map<String, dynamic> _result(ProfileSection section) {
    final now = _view(section);
    final before = _untouched[section]!;
    return {
      ..._sections[section]!.json,
      for (final k in now.keys)
        if (!_same(now[k], before[k])) k: now[k],
    };
  }

  /// The values on the rig now, as far as this edit knows.
  WizardBase get saved => _typed((s) => _sections[s]!.json);

  /// The values the profile has once this edit is saved.
  WizardBase get result => _typed(_result);

  WizardBase _typed(Map<String, dynamic> Function(ProfileSection) json) => (
    site: ProfileApi.siteSettingsFromJson(json(ProfileSection.site)),
    optics: ProfileApi.opticsFromJson(json(ProfileSection.optics)),
    imaging: ProfileApi.imagingDefaultsFromJson(json(ProfileSection.imaging)),
    electronics: ProfileApi.cameraElectronicsFromJson(
      json(ProfileSection.electronics),
    ),
    filters: ProfileApi.filterSetFromJson(json(ProfileSection.filters)),
    plateSolve: ProfileApi.plateSolveSettingsFromJson(
      json(ProfileSection.plateSolve),
    ),
    autofocus: ProfileApi.autofocusSettingsFromJson(
      json(ProfileSection.autofocus),
    ),
    storage: ProfileApi.storageSettingsFromJson(json(ProfileSection.storage)),
    safety: ProfileApi.safetyPoliciesFromJson(json(ProfileSection.safety)),
    guider: ProfileApi.phd2SettingsFromJson(json(ProfileSection.guider)),
    rigSetup: _sections.containsKey(ProfileSection.rigSetup)
        ? ProfileApi.rigSetupFromJson(json(ProfileSection.rigSetup))
        : null,
    horizonMeasured: horizonMeasured,
  );

  CoolingFan get coolingFan =>
      draft.coolingFan ??
      CoolingFan.fromJson(_sections[ProfileSection.coolingFan]!.json);

  ProfileEditPlan plan() {
    final changed = <ProfileSection, Set<String>>{};
    for (final s in _sections.keys) {
      final now = _view(s);
      final keys = {
        for (final k in now.keys)
          if (!_same(now[k], _untouched[s]![k])) k,
      };
      if (keys.isNotEmpty) changed[s] = keys;
    }
    final name = draft.profileName?.trim() ?? '';
    return ProfileEditPlan(
      changed: changed,
      newName: name.isEmpty || name == profileName ? null : name,
      gear: _gearChanges(),
    );
  }

  GearChanges _gearChanges() {
    final slots = draft.equipment;
    final known = gear;
    final connect = <DiscoveredDevice>[];
    final forget = <EquipmentDeviceType>[];
    var removed = const <String>[];
    if (known != null) {
      for (final type in EquipmentDeviceType.values) {
        if (type == EquipmentDeviceType.switchDevice) continue; // a list, below
        final had = known.where((d) => d.deviceType == type).lastOrNull;
        final id = slots.of(type);
        if (id == null) {
          if (had != null) forget.add(type);
        } else if (_picked[id] case final device?
            when had == null || _moved(device, had)) {
          connect.add(device);
        }
      }
      final had = {
        for (final d in known)
          if (d.deviceType == EquipmentDeviceType.switchDevice) slotId(d): d,
      };
      removed = [
        for (final id in had.keys)
          if (!slots.switchDeviceIds.contains(id)) id,
      ];
      for (final id in slots.switchDeviceIds) {
        final before = had[id];
        if (_picked[id] case final device?
            when before == null || _moved(device, before)) {
          connect.add(device);
        }
      }
    }
    return (
      connect: connect,
      forget: forget,
      removeSwitches: removed,
      noSwitchLeft: slots.switchDeviceIds.isEmpty,
    );
  }

  /// The rig holds [copy] now, and in it what the draft made of [section]
  /// when [view] was taken. A change made since stays a change. What this edit
  /// did not send and the rig changed (a minimum move that follows the guide
  /// optics, the first flip) comes from the rig.
  void _landed(
    ProfileSection section,
    SavedSection copy, {
    required Map<String, dynamic> view,
  }) {
    final typed = _specs[section]!.typed;
    final old = typed(_sections[section]!.json);
    final now = typed(copy.json);
    final untouched = _untouched[section]!;
    bool rigs(String key) =>
        !_fields.any((f) => f.section == section && f.key == key) &&
        _same(view[key], untouched[key]) &&
        !_same(now[key], old[key]);
    _unanswered.remove(section);
    _sections[section] = copy;
    _untouched[section] = {
      for (final k in view.keys) k: rigs(k) ? now[k] : view[k],
    };
  }

  /// What the rig sets itself in a guider write
  /// (`GuidingDefaults.FollowGuideOptics`, `NormalizeGuideTrain`).
  static const _rigSetsInGuider = {
    'minimum_move',
    'dec_minimum_move',
    'guider_rotator',
  };

  /// [copy] is what a write of [section] without an answer left on the rig.
  bool _isOurs(ProfileSection section, SavedSection copy) {
    final sent = _unanswered[section];
    if (sent == null) return false;
    return {...sent.body.keys, ...copy.json.keys}.every(
      (k) =>
          _same(copy.json[k], sent.body[k]) ||
          (section == ProfileSection.guider && _rigSetsInGuider.contains(k)),
    );
  }
}

/// Reads [profileId] for an edit. The section routes know only the active
/// profile, so it must be active still once they are read.
Future<ProfileEditSession> loadProfileEdit(
  ProfileApi api,
  ProfileGearApi gear, {
  required String profileId,
}) async {
  Future<List<DiscoveredDevice>?> devices() async {
    try {
      final r = await gear.remembered();
      return r.profileId == profileId ? r.devices : null;
    } catch (e) {
      // An older rig has no such list. The rest can still be edited.
      debugPrint('[edit] the profile\'s devices could not be read: $e');
      return null;
    }
  }

  final horizon = api.getCustomHorizonSection();
  final known = devices();
  Future<SavedSection?> load(ProfileSection s) async {
    try {
      return await _specs[s]!.load(api);
    } on DioException catch (e) {
      if (s == ProfileSection.rigSetup && rigIsTooOldForSetup(e)) return null;
      rethrow;
    }
  }

  final loads = [for (final s in ProfileSection.values) load(s)];
  // All together: when the rig goes off, the first to fail speaks for the rest.
  await Future.wait<Object?>([...loads, horizon]);
  final sections = await Future.wait(loads);
  final measured = (await horizon).value.isNotEmpty;
  final remembered = await known;
  for (final (i, s) in sections.indexed) {
    // A rig from before section versions: no Save could ever land.
    if (s != null && s.etag == null) {
      throw SectionVersionMissingException(ProfileSection.values[i].name);
    }
  }
  final list = await api.listProfiles();
  final profile = list.active;
  if (profile == null || profile.id != profileId) {
    throw const ProfileEditFailure(ProfileEditProblem.notActive);
  }
  return ProfileEditSession(
    profileId: profileId,
    profileName: profile.name,
    sections: {
      for (final (i, s) in sections.indexed) ProfileSection.values[i]: ?s,
    },
    gear: remembered,
    horizonMeasured: measured,
  );
}

enum ProfileEditProblem {
  /// The rig did not answer.
  noAnswer,

  /// Another profile is active on the rig now.
  notActive,

  /// A plan or guiding uses the settings right now.
  busy,

  /// The rig's copy is newer than the one this edit started from.
  changedElsewhere,

  /// The rig said no; the cause has its reason.
  refused,
}

/// Save stopped. [savedSome]: a part of the changes is on the rig already.
class ProfileEditFailure implements Exception {
  const ProfileEditFailure(this.problem, {this.cause, this.savedSome = false});

  final ProfileEditProblem problem;
  final Object? cause;
  final bool savedSome;

  @override
  String toString() => 'Profile edit not saved: $problem ($cause)';
}

/// Writes the changes of [s] into its profile: only what changed, each over the
/// copy it was made on. Looks at everything first, so an edit that cannot be
/// saved writes nothing. Safe to call again after a failure: what landed is
/// not sent twice.
Future<void> saveProfileEdit(
  ProfileApi api,
  ProfileEditSession s, {
  required Future<bool> Function() rigBusy,
}) async {
  Never stop(ProfileEditProblem problem, [Object? cause]) =>
      throw ProfileEditFailure(problem, cause: cause, savedSome: s._landedSome);
  Future<String> nameOfActive() async {
    final active = (await api.listProfiles()).active;
    if (active == null || active.id != s.profileId) {
      stop(ProfileEditProblem.notActive);
    }
    return active.name;
  }

  try {
    final name = await nameOfActive();
    if (name == s.profileName) {
      s._nameSent = null;
    } else if (name == s._nameSent) {
      s._named(name);
      s._landedSome = true;
    } else if (s.plan().newName case final wanted? when wanted != name) {
      stop(ProfileEditProblem.changedElsewhere);
    } else {
      // Renamed on another device, and not here.
      s._named(name);
      s.draft.profileName = name;
    }
    if (await rigBusy()) stop(ProfileEditProblem.busy);

    final sections = s.plan().changed.keys.toList();
    final rig = await Future.wait([
      for (final k in {...sections, ...s._unanswered.keys})
        _specs[k]!.load(api).then((copy) => (k, copy)),
    ]);
    // Optics first: a write of it that landed has moved the safety tag.
    int rank(ProfileSection k) => k == ProfileSection.optics ? 0 : 1;
    rig.sort((a, b) => rank(a.$1).compareTo(rank(b.$1)));
    for (final (k, copy) in rig) {
      if (copy.etag == s._sections[k]!.etag) {
        s._unanswered.remove(k);
        continue;
      }
      // Newer than ours: our own write whose answer was lost, or the same
      // values from somebody else. Anything else is not ours to overwrite.
      if (s._isOurs(k, copy)) {
        s._landed(k, copy, view: s._unanswered[k]!.view);
        s._landedSome = true;
        if (k == ProfileSection.guider) s.guiderToTell = true;
        if (k == ProfileSection.optics) await _followFirstFlip(api, s);
      } else if (ProfileEditSession._same(copy.json, s._result(k))) {
        s._landed(k, copy, view: s._view(k));
      } else {
        stop(ProfileEditProblem.changedElsewhere);
      }
    }

    for (final k in ProfileSection.values) {
      final plan = s.plan();
      if (!plan.changed.containsKey(k)) continue;
      final body = s._result(k);
      final view = s._view(k);
      final SavedSection answer;
      try {
        answer = await _specs[k]!.write(api, body, s._sections[k]!.etag);
      } catch (e) {
        // No answer, or one nobody can read: it may have landed.
        if (e is! DioException || e.response == null) {
          s._unanswered[k] = (body: body, view: view);
        }
        rethrow;
      }
      s._landed(k, answer, view: view);
      s._landedSome = true;
      if (k == ProfileSection.guider && plan.pushesGuider) {
        s.guiderToTell = true;
      }
      if (k == ProfileSection.optics) await _followFirstFlip(api, s);
    }

    if (s.plan().newName case final name?) {
      s._nameSent = name;
      try {
        await api.renameProfile(s.profileId, name);
      } on DioException catch (e) {
        if (e.response != null) s._nameSent = null;
        rethrow;
      }
      s._named(name);
      s._landedSome = true;
    }
    // The devices come next, and they too go to the active profile.
    if (s._landedSome || s.plan().changesGear) await nameOfActive();
    s._landedSome = false;
  } on ProfileEditFailure {
    rethrow;
  } on DioException catch (e) {
    final code = e.response?.statusCode;
    if (code == null) stop(ProfileEditProblem.noAnswer, e);
    if (code == 412) stop(ProfileEditProblem.changedElsewhere, e);
    stop(ProfileEditProblem.refused, e);
  } catch (e) {
    stop(ProfileEditProblem.refused, e);
  }
}

/// An optics write clears the first-flip state in safety on the rig (§58.8), so
/// the safety copy has a new tag. Take it over, but only when nothing else in
/// it moved: that would be somebody else's change.
Future<void> _followFirstFlip(ProfileApi api, ProfileEditSession s) async {
  Map<String, dynamic> rest(Map<String, dynamic> json) => {
    for (final e in json.entries)
      if (!e.key.startsWith('first_flip_')) e.key: e.value,
  };
  try {
    final now = await _specs[ProfileSection.safety]!.load(api);
    final ours = s._sections[ProfileSection.safety]!;
    if (ProfileEditSession._same(rest(now.json), rest(ours.json))) {
      s._landed(
        ProfileSection.safety,
        now,
        view: s._untouched[ProfileSection.safety]!,
      );
    }
  } catch (e) {
    // The old tag stays: a later safety write is refused, never forced.
    debugPrint('[edit] the safety copy could not be read again: $e');
  }
}

/// Hands the changed devices to the rig, and only those. Returns what did not
/// work, a device name and its error each; the settings are saved by then.
Future<List<({String device, Object error})>> applyGearChanges(
  ProfileGearApi api,
  ProfileEditSession s,
  GearChanges changes,
) async {
  final failed = <({String device, Object error})>[];
  Future<void> tell(String device, Future<void> Function() act) async {
    try {
      await act();
    } catch (e) {
      debugPrint('[edit] $device: $e');
      failed.add((device: device, error: e));
    }
  }

  String nameOf(EquipmentDeviceType type) =>
      s.gear!.where((d) => d.deviceType == type).lastOrNull?.name ?? type.name;
  for (final type in changes.forget) {
    await tell(nameOf(type), () => api.forget(type));
  }
  for (final (i, id) in changes.removeSwitches.indexed) {
    await tell(
      s.gear!.firstWhere((d) => ProfileEditSession.slotId(d) == id).name,
      () => api.removeSwitch(
        id,
        wasLast:
            changes.noSwitchLeft && i == changes.removeSwitches.length - 1,
      ),
    );
  }
  for (final d in changes.connect) {
    await tell(d.name, () => api.connect(d));
  }
  return failed;
}
