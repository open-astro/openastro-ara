import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'loaded_section.dart';

import '../../models/guider_pick.dart';
import '../../services/profile_api.dart';
import '../guider/guider_choice_state.dart' show applyGuiderPick;

/// §63 OpenAstro Guider settings. Backed by the daemon's `GET`/`PUT
/// /api/v1/profile/phd2` section through the section module
/// (loaded_section.dart): the rig's copy, loaded before it is saved. The §35 meridian-flip
/// re-cal-guider policy lives in `safetyPoliciesProvider` (crosses the
/// §35/§63 boundary, belongs with the rest of meridian behavior).

/// The guide exposures the guider offers (its `get_exposure_durations`,
/// PHD2's standard list), ms. The Tune Guiding picker is built from this so a
/// chosen value is always one the guider accepts; 0 = "leave the guider's own".
const List<int> guideExposureChoicesMs = [
  10, 20, 50, 100, 200, 500, 1000, 1500, 2000, 2500, 3000, 3500, 4000, 4500,
  5000, 6000, 7000, 8000, 9000, 10000, 15000, 30000,
];

/// Human label for a guide exposure in ms ("0.5 s", "2 s", "10 s"); 0 is
/// "Unset" (the guider keeps its own duration). Kept short: the picker column
/// in the Tune Guiding dialog is narrow.
String formatGuideExposure(int ms) {
  if (ms <= 0) return 'Unset';
  final s = ms / 1000;
  return s == s.roundToDouble() ? '${s.round()} s' : '$s s';
}

class Phd2Settings {
  // Connection.
  final String host;
  final int port;
  final String phd2Profile;

  // Dithering.
  final bool ditherEnabled;
  final int ditherEveryNFrames;
  final double ditherPixels;
  final double settlePixels;
  final int settleTimeSec;
  final int settleTimeoutSec;

  // Calibration.
  final bool forceCalibrationEachSession;

  // §63.19 guide setup type: 'guide_scope' (separate guide scope, focal
  // length user-entered) or 'oag' (off-axis guider — the guide focal length
  // is DERIVED from the main optics: focal_length_mm × reducer_factor).
  final String guiderSetupType;

  // §63.5 guider-engine config (pushed to the guider daemon on connect).
  final int guideFocalLength; // mm, 0 = unset
  final double guidePixelSize; // µm, 0 = unset
  final double raAggressiveness; // 0..1
  final double decAggressiveness; // 0..1
  final double minimumMove; // px, RA (historical name — one value for both axes before #1156)
  final double decMinimumMove; // px, Dec (#1156)
  final String decGuideMode; // auto | north | south | off

  // §63.17 guider equipment selection — pushed to the daemon inside the §63.5
  // disconnected window. Values are the daemon's own choice strings, verbatim
  // from GET /equipment/guider/choices; "" / 0 = unset (not pushed, the daemon
  // keeps its own selection).
  final String guiderCamera;
  final String guiderCameraId;
  // #1308 — the Alpaca UniqueID behind an "Alpaca Camera [host:port/N]" pick
  // ("" = unset). The daemon re-resolves N from it before a push, so an
  // AlpacaBridge renumber cannot hand the guider the imaging camera.
  final String guiderCameraAlpacaUniqueId;
  final String guiderMount;
  final String guiderAuxMount;
  final String guiderRotator;
  final String guiderAlpacaHost;
  final int guiderAlpacaPort; // 0 = unset

  // §76.2 — the user's guide exposure RANGE (ms): one choice, two consumers
  // (dark-library coverage + guiding bounds). Defaults match the guider
  // daemon's own 1.0–6.0 s.
  final int guideExposureMinMs;
  final int guideExposureMaxMs;

  // The guide exposure itself (ms), sent with the guider's runtime-safe
  // `set_exposure` — it takes effect on the next guide frame while guiding
  // continues. 0 = unset (the guider keeps its own duration). Edited from
  // Imaging → Guiding → Tune Guiding.
  final int guideExposureMs;

  // Guide camera gain, percent of the camera's range (0..100), sent with the
  // guider's `set_camera_gain` once its camera is connected. 50 by default:
  // the guider's own 95% buries stars in read noise on many guide cameras.
  final int guideCameraGain;

  // The guider profile picked in Settings (the daemon's profile id); 0 =
  // Automatic, the guider profile named after the Ara profile. Sent as null when 0.
  final int guiderProfileId;

  // No defaults: the daemon's normalizer is the one owner (ADR 0012, ADR
  // 0015 rule 3), so a value is the rig's copy or the offline cache's.
  const Phd2Settings({
    required this.host,
    required this.port,
    required this.phd2Profile,
    required this.ditherEnabled,
    required this.ditherEveryNFrames,
    required this.ditherPixels,
    required this.settlePixels,
    required this.settleTimeSec,
    required this.settleTimeoutSec,
    required this.forceCalibrationEachSession,
    required this.guiderSetupType,
    required this.guideFocalLength,
    required this.guidePixelSize,
    required this.raAggressiveness,
    required this.decAggressiveness,
    required this.minimumMove,
    required this.decMinimumMove,
    required this.decGuideMode,
    required this.guiderCamera,
    required this.guiderCameraId,
    required this.guiderCameraAlpacaUniqueId,
    required this.guiderMount,
    required this.guiderAuxMount,
    required this.guiderRotator,
    required this.guiderAlpacaHost,
    required this.guiderAlpacaPort,
    required this.guideExposureMinMs,
    required this.guideExposureMaxMs,
    required this.guideExposureMs,
    required this.guideCameraGain,
    required this.guiderProfileId,
  });

  Phd2Settings copyWith({
    String? host,
    int? port,
    String? phd2Profile,
    bool? ditherEnabled,
    int? ditherEveryNFrames,
    double? ditherPixels,
    double? settlePixels,
    int? settleTimeSec,
    int? settleTimeoutSec,
    bool? forceCalibrationEachSession,
    String? guiderSetupType,
    int? guideFocalLength,
    double? guidePixelSize,
    double? raAggressiveness,
    double? decAggressiveness,
    double? minimumMove,
    double? decMinimumMove,
    String? decGuideMode,
    String? guiderCamera,
    String? guiderCameraId,
    String? guiderCameraAlpacaUniqueId,
    String? guiderMount,
    String? guiderAuxMount,
    String? guiderRotator,
    String? guiderAlpacaHost,
    int? guiderAlpacaPort,
    int? guideExposureMinMs,
    int? guideExposureMaxMs,
    int? guideExposureMs,
    int? guideCameraGain,
    int? guiderProfileId,
  }) =>
      Phd2Settings(
        host: host ?? this.host,
        port: port ?? this.port,
        phd2Profile: phd2Profile ?? this.phd2Profile,
        ditherEnabled: ditherEnabled ?? this.ditherEnabled,
        ditherEveryNFrames: ditherEveryNFrames ?? this.ditherEveryNFrames,
        ditherPixels: ditherPixels ?? this.ditherPixels,
        settlePixels: settlePixels ?? this.settlePixels,
        settleTimeSec: settleTimeSec ?? this.settleTimeSec,
        settleTimeoutSec: settleTimeoutSec ?? this.settleTimeoutSec,
        forceCalibrationEachSession:
            forceCalibrationEachSession ?? this.forceCalibrationEachSession,
        guiderSetupType: guiderSetupType ?? this.guiderSetupType,
        guideFocalLength: guideFocalLength ?? this.guideFocalLength,
        guidePixelSize: guidePixelSize ?? this.guidePixelSize,
        raAggressiveness: raAggressiveness ?? this.raAggressiveness,
        decAggressiveness: decAggressiveness ?? this.decAggressiveness,
        minimumMove: minimumMove ?? this.minimumMove,
        decMinimumMove: decMinimumMove ?? this.decMinimumMove,
        decGuideMode: decGuideMode ?? this.decGuideMode,
        guiderCamera: guiderCamera ?? this.guiderCamera,
        guiderCameraId: guiderCameraId ?? this.guiderCameraId,
        guiderCameraAlpacaUniqueId:
            guiderCameraAlpacaUniqueId ?? this.guiderCameraAlpacaUniqueId,
        guiderMount: guiderMount ?? this.guiderMount,
        guiderAuxMount: guiderAuxMount ?? this.guiderAuxMount,
        guiderRotator: guiderRotator ?? this.guiderRotator,
        guiderAlpacaHost: guiderAlpacaHost ?? this.guiderAlpacaHost,
        guiderAlpacaPort: guiderAlpacaPort ?? this.guiderAlpacaPort,
        guideExposureMinMs: guideExposureMinMs ?? this.guideExposureMinMs,
        guideExposureMaxMs: guideExposureMaxMs ?? this.guideExposureMaxMs,
        guideExposureMs: guideExposureMs ?? this.guideExposureMs,
        guideCameraGain: guideCameraGain ?? this.guideCameraGain,
        guiderProfileId: guiderProfileId ?? this.guiderProfileId,
      );
}

/// ADR 0015 — a value only once the rig has answered. Loads itself: Simple
/// Mode's guider rows, the Live tab's guiding strip and the planners read it
/// with no Settings panel open first. The daemon's own writes (the guide
/// camera's pixel size and train on connect, a Guiding Assistant Apply) reach
/// it as `profile.updated`.
class Phd2SettingsNotifier extends SelfLoadingSection<Phd2Settings> {
  /// Writes a Guide Camera pick (ADR 0013 rule 4): see [applyGuiderPick].
  void applyPick(GuiderPick pick) => edit((c) => applyGuiderPick(c, pick));

  void setHost(String s) {
    final v = s.trim();
    if (v.isEmpty) return;
    edit((c) => c.copyWith(host: v));
  }

  void setPort(int v) {
    // Privileged ports (<1024) and dynamic (>65535) rejected. OpenAstro Guider default
    // is 4400; non-default deployments may rebind to other unprivileged
    // ports.
    if (v < 1024 || v > 65535) return;
    edit((c) => c.copyWith(port: v));
  }

  /// The guider profile to select on connect; 0 = Automatic.
  void setGuiderProfileId(int v) {
    if (v < 0) return;
    edit((c) => c.copyWith(guiderProfileId: v));
  }

  void setDitherEnabled(bool v) => edit((c) => c.copyWith(ditherEnabled: v));

  void setDitherEveryNFrames(int v) {
    if (v < 1) return;
    edit((c) => c.copyWith(ditherEveryNFrames: v));
  }

  void setDitherPixels(double v) {
    if (v < 0) return;
    edit((c) => c.copyWith(ditherPixels: v));
  }

  void setSettlePixels(double v) {
    if (v < 0) return;
    edit((c) => c.copyWith(settlePixels: v));
  }

  void setSettleTimeSec(int v) {
    if (v < 0) return;
    edit((c) => c.copyWith(settleTimeSec: v));
  }

  void setSettleTimeoutSec(int v) {
    if (v < 1) return;
    edit((c) => c.copyWith(settleTimeoutSec: v));
  }

  void setForceCalibrationEachSession(bool v) =>
      edit((c) => c.copyWith(forceCalibrationEachSession: v));

  // §63.5 — guider-engine config. Ranges mirror the server's ApplyPhd2 normalization
  // (aggressiveness ∈ [0,1], non-negative focal/pixel/min-move, dec-mode in the known set).
  static const decGuideModes = ['auto', 'north', 'south', 'off'];

  // §63.19 guide setup type. Unknown tokens (older daemons, hand-edited
  // profiles) coerce to 'guide_scope' — the historical behavior where the
  // guide focal length is user-entered.
  static const guiderSetupTypes = ['guide_scope', 'oag'];

  static String normalizeGuiderSetupType(String s) {
    final v = s.trim().toLowerCase();
    return guiderSetupTypes.contains(v) ? v : 'guide_scope';
  }

  /// §63.19 — the guide train also decides whether the guider gets a rotator:
  /// PHD2 turns its calibration by every move of the rotator it is given,
  /// which is right when the guide camera rides behind it (OAG) and wrong
  /// for a separate guide scope. Leaving the OAG train drops the rotator
  /// (the daemon clears it at the write boundary as well). It also drops the
  /// guide focal length: under an OAG that value is derived from the main
  /// scope, and a guide scope would keep it as if it were its own (#1715).
  void setGuiderSetupType(String v) {
    final norm = normalizeGuiderSetupType(v);
    edit((c) => c.copyWith(
      guiderSetupType: norm,
      guiderRotator: norm == 'oag' ? c.guiderRotator : '',
      guideFocalLength: c.guiderSetupType == 'oag' && norm != 'oag' ? 0 : null,
    ));
  }

  /// True when the guide camera turns with the imaging rotator — the only
  /// train where a guider rotator selection belongs.
  static bool usesGuideCameraRotator(String setupType) =>
      normalizeGuiderSetupType(setupType) == 'oag';

  void setGuideFocalLength(int v) {
    if (v < 0) return;
    edit((c) => c.copyWith(guideFocalLength: v));
  }

  void setGuidePixelSize(double v) {
    if (v < 0) return;
    edit((c) => c.copyWith(guidePixelSize: v));
  }

  void setRaAggressiveness(double v) {
    if (v < 0 || v > 1) return;
    edit((c) => c.copyWith(raAggressiveness: v));
  }

  void setDecAggressiveness(double v) {
    if (v < 0 || v > 1) return;
    edit((c) => c.copyWith(decAggressiveness: v));
  }

  void setMinimumMove(double v) {
    if (v < 0) return;
    edit((c) => c.copyWith(minimumMove: v));
  }

  void setDecMinimumMove(double v) {
    if (v < 0) return;
    edit((c) => c.copyWith(decMinimumMove: v));
  }

  void setDecGuideMode(String v) {
    final m = v.trim().toLowerCase();
    if (!decGuideModes.contains(m)) return;
    edit((c) => c.copyWith(decGuideMode: m));
  }

  /// Guide exposure in ms; 0 = unset (leave the guider's own). Negative is
  /// rejected, mirroring the server's floor.
  void setGuideExposureMs(int v) {
    if (v < 0) return;
    edit((c) => c.copyWith(guideExposureMs: v));
  }

  /// Guide camera gain, 0..100 % of the camera's range (the guider's own
  /// scale); anything outside is rejected, mirroring the server's 400.
  void setGuideCameraGain(int v) {
    if (v < 0 || v > 100) return;
    edit((c) => c.copyWith(guideCameraGain: v));
  }

  // §63.17 — guider equipment selection. "" / 0 mean unset (the daemon keeps
  // its own selection), so empty values are ACCEPTED here — trimming only.

  void setGuiderCamera(String s) =>
      edit((c) => c.copyWith(guiderCamera: s.trim()));

  void setGuiderCameraId(String s) =>
      edit((c) => c.copyWith(guiderCameraId: s.trim()));

  void setGuiderCameraAlpacaUniqueId(String s) =>
      edit((c) => c.copyWith(guiderCameraAlpacaUniqueId: s.trim()));

  void setGuiderMount(String s) => edit((c) => c.copyWith(guiderMount: s.trim()));

  void setGuiderAuxMount(String s) =>
      edit((c) => c.copyWith(guiderAuxMount: s.trim()));

  void setGuiderRotator(String s) =>
      edit((c) => c.copyWith(guiderRotator: s.trim()));

  void setGuiderAlpacaHost(String s) =>
      edit((c) => c.copyWith(guiderAlpacaHost: s.trim()));

  void setGuiderAlpacaPort(int v) {
    // 0 = unset; otherwise any valid TCP port (Alpaca commonly uses 11111 but
    // simulators bind wherever).
    if (v < 0 || v > 65535) return;
    edit((c) => c.copyWith(guiderAlpacaPort: v));
  }

  @override
  Future<Tagged<Phd2Settings>> fetch(ProfileApi api) => api.getPhd2Section();

  @override
  Object? wire(Phd2Settings value) => ProfileApi.phd2SettingsToJson(value);

  @override
  Future<Tagged<Phd2Settings>> send(
    ProfileApi api,
    Phd2Settings value,
    String? etag,
  ) => api.putPhd2Section(value, ifMatch: etag);
}

final phd2SettingsProvider =
    NotifierProvider<Phd2SettingsNotifier, LoadedSection<Phd2Settings>>(
      Phd2SettingsNotifier.new,
    );
