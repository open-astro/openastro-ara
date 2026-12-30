/// Client mirror of the daemon's `GET /api/v1/equipment/guider` descriptor
/// (`GuiderDto` + nested `GuiderStateDto`). Wire format is snake_case with
/// lowercased enum tokens (the daemon serializes `EquipmentConnectionState`
/// via `LowerCaseNamingPolicy`).
library;

import 'package:flutter/foundation.dart' show mapEquals;

import '../l10n/l10n.dart';

import 'pa_residual.dart';

/// Link state of the guider device itself (mirrors the server
/// `EquipmentConnectionState`). `unknown` is a client-only fallback for an
/// unrecognised token so a new server value never throws.
enum GuiderConnectionState { disconnected, connecting, connected, error, waiting, unknown }

GuiderConnectionState _connectionFromWire(String? token, {required bool waiting}) {
  switch (token) {
    case 'disconnected':
      return GuiderConnectionState.disconnected;
    case 'connecting' || 'error' when waiting:
      return GuiderConnectionState.waiting;
    case 'connecting':
      return GuiderConnectionState.connecting;
    case 'connected':
      return GuiderConnectionState.connected;
    case 'error':
      return GuiderConnectionState.error;
    default:
      return GuiderConnectionState.unknown;
  }
}

/// Guiding runtime phase (the nested `GuiderStateDto.state`). Distinct from the
/// link state: a guider can be `connected` while runtime is `stopped`.
enum GuiderRuntimeState {
  stopped,
  /// #1364 — exposures looping with no star chosen (the guide camera is busy).
  looping,
  /// #1364 — looping with a star chosen, not guiding yet.
  starSelected,
  calibrating,
  guiding,
  /// #1364 — guiding, settling after a dither or a start.
  settling,
  paused,
  starLost,
  dithering,
  /// The Guiding Assistant is measuring drift or Dec backlash: PHD2 reports
  /// "Guiding" for the whole run, but nothing is being corrected.
  assistant,
  unknown,
}

/// #1364 item 6 — the one wording of a guider phase, used by the guiding
/// strip, the guider dialog and the Run tab alike.
String guiderRuntimeText(AppLocalizations l, GuiderRuntimeState state) => switch (state) {
      GuiderRuntimeState.stopped => l.guiderStateNotGuiding,
      GuiderRuntimeState.looping => l.guiderStateLooping,
      GuiderRuntimeState.starSelected => l.guiderStateStarSelected,
      GuiderRuntimeState.calibrating => l.guiderStateCalibrating,
      GuiderRuntimeState.guiding => l.guiderStateGuiding,
      GuiderRuntimeState.settling => l.guiderStateSettling,
      GuiderRuntimeState.paused => l.guiderStatePaused,
      GuiderRuntimeState.starLost => l.guiderStateStarLost,
      GuiderRuntimeState.dithering => l.guiderStateDithering,
      GuiderRuntimeState.assistant => l.guiderStateAssistant,
      GuiderRuntimeState.unknown => l.guiderStateUnknown,
    };

GuiderRuntimeState _runtimeFromWire(String? token) {
  switch (token) {
    case 'stopped':
      return GuiderRuntimeState.stopped;
    case 'calibrating':
      return GuiderRuntimeState.calibrating;
    case 'guiding':
      return GuiderRuntimeState.guiding;
    case 'paused':
      return GuiderRuntimeState.paused;
    case 'star_lost':
      return GuiderRuntimeState.starLost;
    case 'dithering':
      return GuiderRuntimeState.dithering;
    case 'looping':
      return GuiderRuntimeState.looping;
    case 'star_selected':
      return GuiderRuntimeState.starSelected;
    case 'settling':
      return GuiderRuntimeState.settling;
    case 'assistant':
      return GuiderRuntimeState.assistant;
    default:
      return GuiderRuntimeState.unknown;
  }
}

/// #1871 — why the guide camera is gone, in the one wording of every screen;
/// null while the guider has its camera. [next] is the sentence after it: what
/// happens once the camera is back is not the same everywhere, so only the
/// screen knows it.
String? guideCameraLostText(AppLocalizations l, GuiderStatus? status, {String? next}) {
  if (status == null || !status.cameraGone) return null;
  final why = guideCameraLostWhy(l, status.guideCameraLost);
  return next == null ? why : '$why $next';
}

/// #1871 — the guide camera on the guider's own pages: why it is gone, and what
/// becomes of the live view or the guiding it ended. Guiding a person started
/// stays named once the camera is back, until they guide again: Ara does not
/// move the mount by itself. Null with nothing to say.
String? guideCameraNote(AppLocalizations l, GuiderStatus? status) {
  if (status == null || !status.isConnected) return null;
  if (status.cameraGone) {
    return guideCameraLostText(l, status, next: switch (status.afterCameraDrop) {
      'live_view_waits' => l.guideCameraLostLiveViewWaits,
      'guiding_ended' => l.guideCameraLostGuidingEnded,
      _ => null,
    });
  }
  return status.afterCameraDrop == 'guiding_ended' && !status.stopEndsPhase
      ? l.guideCameraBackGuidingEnded
      : null;
}

/// The sentence for the daemon's token; one this app does not know reads as the
/// plain "disconnected".
String guideCameraLostWhy(AppLocalizations l, String? token) => switch (token) {
  'not_connected' => l.guideCameraLostNotConnected,
  'no_pictures' => l.guideCameraLostNoPictures,
  'bridge_silent' => l.guideCameraLostBridgeSilent,
  'keeps_dropping' => l.guideCameraLostKeepsDropping,
  _ => l.guideCameraLostUnknown,
};

/// The first words of the rig's reason when guiding did not start and the guide
/// camera sees only black, and what the guider itself said after them (#2438).
const _capQuestion =
    'Is the cap still on the guide scope? The guide camera sees only black.';
const _guiderSaid = 'The guider said: ';

/// #2438 — whether [reason], why guiding did not start, asks about the cap.
bool asksAboutTheCap(String? reason) => reason?.startsWith(_capQuestion) ?? false;

/// Why guiding did not start: the rig's words, with the question about the cap
/// in the app's language.
String guideStartReason(AppLocalizations l, String reason) {
  if (!asksAboutTheCap(reason)) return reason;
  final rest = reason.substring(_capQuestion.length).trim();
  return [
    l.capStillOn,
    if (rest.startsWith(_guiderSaid))
      l.capGuiderSaid(rest.substring(_guiderSaid.length))
    else if (rest.isNotEmpty)
      rest,
  ].join(' ');
}

/// Snapshot of the guider's link + runtime state, with the latest guiding RMS
/// (total/RA/Dec, arcsec) and the active OpenAstro Guider profile name when connected.
class GuiderStatus {
  /// Daemon device id; `null` when the descriptor omitted it (distinguishable
  /// from an explicitly-empty id).
  final String? deviceId;
  final String name;
  final GuiderConnectionState connectionState;
  final GuiderRuntimeState runtimeState;
  /// Windowed RMS in guide-camera PIXELS (`rms_total` / `rms_ra` / `rms_dec`).
  final double? rmsTotal;
  final double? rmsRa;
  final double? rmsDec;
  /// The same window in arcsec (`rms_*_arcsec`), present once the guider has
  /// reported a pixel scale. Parsed for completeness: the Live tab's guiding
  /// strip computes its own figures from `guider.step`, not from these.
  final double? rmsTotalArcsec;
  final double? rmsRaArcsec;
  final double? rmsDecArcsec;
  final String? currentProfile;
  /// #1311 — the polar alignment residual from guiding (`runtime.pa_residual`),
  /// so a client that (re)connects mid-run shows it before the next WS event.
  final PaResidual? paResidual;
  /// While calibrating: the leg under way (`West`, `East`, `North`, `South`…),
  /// its step and the star's distance from the leg's start in guide pixels
  /// (`runtime.calibration_*`). Null otherwise.
  final String? calibrationDirection;
  final int? calibrationStep;
  final double? calibrationDistancePx;
  /// The distance the guider is set to move on each leg, in guide pixels
  /// (`runtime.calibration_target_px`); null when it reports none (#1895).
  final double? calibrationTargetPx;

  /// Why the guider does not hold the active profile's guider settings, and
  /// how to fix it; null when it does or that is not known yet (#1665).
  final String? outOfStepReason;
  /// #1871 — the guider runs without its camera (`runtime.guide_camera_lost`):
  /// why, as the daemon's token; null while it has it.
  final String? guideCameraLost;
  /// #1871 — what a dropped guide camera ended (`runtime.after_camera_drop`):
  /// `live_view_waits` or `guiding_ended`; null for neither.
  final String? afterCameraDrop;
  /// #2438 — the cap from the guide darks (`runtime.guide_scope_cap`):
  /// `take_off` while Ara asks to take it off, `still_on` when guiding did not
  /// start and the guide camera sees only black; null for no cap.
  final String? guideScopeCap;
  /// The guider's profiles, id → name (`runtime.profiles`), for the Settings
  /// profile picker. Empty until a guider has connected.
  final Map<int, String> profiles;

  const GuiderStatus({
    this.deviceId,
    required this.name,
    required this.connectionState,
    required this.runtimeState,
    this.rmsTotal,
    this.rmsRa,
    this.rmsDec,
    this.rmsTotalArcsec,
    this.rmsRaArcsec,
    this.rmsDecArcsec,
    this.currentProfile,
    this.paResidual,
    this.calibrationDirection,
    this.calibrationStep,
    this.calibrationDistancePx,
    this.calibrationTargetPx,
    this.outOfStepReason,
    this.guideCameraLost,
    this.afterCameraDrop,
    this.guideScopeCap,
    this.profiles = const {},
  });

  /// "North step 7 · 11.9 of 25 px" while a calibration leg is reported, "North
  /// step 7 · 11.9 px" when the guider reports no target; null otherwise.
  String? calibrationText(AppLocalizations l) {
    final dir = calibrationDirection;
    if (dir == null || dir.isEmpty) return null;
    final moved = switch (calibrationDistancePx) {
      final px? => l.decimal(px, 1),
      null => null,
    };
    final target = calibrationTargetPx;
    final parts = [
      calibrationStep == null ? dir : l.guiderStateCalibrationStep(dir, '$calibrationStep'),
      if (moved != null)
        target == null
            ? '$moved px'
            : l.guiderStateCalibrationDistanceOf(
                moved,
                l.decimal(target, target % 1 == 0 ? 0 : 1),
              ),
    ];
    return parts.join(' · ');
  }

  /// The phase, or that the guide camera is gone: without it there is no phase.
  String phaseText(AppLocalizations l) =>
      cameraGone ? l.guiderStateCameraGone : guiderRuntimeText(l, runtimeState);

  /// "Calibrating · North step 7 · 11.9 of 25 px", "Guiding", "Not connected".
  String runtimeSummary(AppLocalizations l) {
    if (!isConnected) return l.guiderStateNotConnected;
    final base = phaseText(l);
    final leg = runtimeState == GuiderRuntimeState.calibrating && !cameraGone ? calibrationText(l) : null;
    return leg == null ? base : '$base · $leg';
  }

  bool get isConnected => connectionState == GuiderConnectionState.connected;

  /// The guider is there and its camera is not (#1871).
  bool get cameraGone => isConnected && guideCameraLost != null;

  /// Ara asks about the cap from the guide darks (#2438).
  bool get asksAboutCap => isConnected && guideScopeCap != null;

  /// Guiding did not start, perhaps because the cap is still on (#2438).
  bool get asksIfCapIsOn => isConnected && guideScopeCap == 'still_on';

  /// The live view is on and starts again when the camera is back: a Stop ends
  /// it as it ends a running one (#1871).
  bool get liveViewWaits => isConnected && afterCameraDrop == 'live_view_waits';

  /// Correcting the mount now, or about to be back at it (a dither's settle):
  /// the RMS means something, and Preflight's Guide step is done.
  bool get isCorrecting =>
      isConnected &&
      const {
        GuiderRuntimeState.guiding,
        GuiderRuntimeState.settling,
        GuiderRuntimeState.dithering,
      }.contains(runtimeState);

  /// Doing anything at all (looping, a star picked or lost, calibrating,
  /// guiding, the assistant): Simple Mode's shutter square stops it.
  bool get isBusy =>
      isConnected &&
      !const {GuiderRuntimeState.stopped, GuiderRuntimeState.unknown}.contains(runtimeState);

  /// A phase a "Stop guiding" ends; in every other one (stopped, looping, a
  /// star picked or lost) the way forward is "Guide".
  bool get stopEndsPhase =>
      isConnected &&
      const {
        GuiderRuntimeState.calibrating,
        GuiderRuntimeState.guiding,
        GuiderRuntimeState.settling,
        GuiderRuntimeState.dithering,
        GuiderRuntimeState.paused,
      }.contains(runtimeState);

  /// Parse a `GuiderDto` frame. The nested `runtime` object is optional/defensive
  /// — a malformed or absent runtime degrades to [GuiderRuntimeState.unknown]
  /// rather than throwing, since the link state is the primary signal.
  factory GuiderStatus.fromJson(Map<String, dynamic> json) {
    final runtime = json['runtime'];
    final runtimeMap = runtime is Map<String, dynamic> ? runtime : const <String, dynamic>{};
    return GuiderStatus(
      deviceId: _str(json['device_id']),
      // The guider daemon self-reports its upstream product name ("PHD2");
      // the client brands it OpenAstro Guider everywhere (Joey's ruling), so
      // normalize once here rather than at every display site.
      name: _brandName(_str(json['name'])),
      connectionState: _connectionFromWire(
        _str(json['state']),
        waiting: json['waiting_for_device'] == true,
      ),
      runtimeState: _runtimeFromWire(_str(runtimeMap['state'])),
      rmsTotal: _asDouble(runtimeMap['rms_total']),
      rmsRa: _asDouble(runtimeMap['rms_ra']),
      rmsDec: _asDouble(runtimeMap['rms_dec']),
      rmsTotalArcsec: _asDouble(runtimeMap['rms_total_arcsec']),
      rmsRaArcsec: _asDouble(runtimeMap['rms_ra_arcsec']),
      rmsDecArcsec: _asDouble(runtimeMap['rms_dec_arcsec']),
      currentProfile: _str(runtimeMap['current_profile']),
      paResidual: PaResidual.fromJson(runtimeMap['pa_residual']),
      calibrationDirection: _str(runtimeMap['calibration_direction']),
      calibrationStep: (runtimeMap['calibration_step'] as num?)?.toInt(),
      calibrationDistancePx: _asDouble(runtimeMap['calibration_distance_px']),
      calibrationTargetPx: _asDouble(runtimeMap['calibration_target_px']),
      outOfStepReason: _str(runtimeMap['out_of_step_reason']),
      guideCameraLost: _str(runtimeMap['guide_camera_lost']),
      afterCameraDrop: _str(runtimeMap['after_camera_drop']),
      guideScopeCap: _str(runtimeMap['guide_scope_cap']),
      profiles: _profiles(runtimeMap['profiles']),
    );
  }

  // Type-guarded extractors so a wrong-typed field (e.g. a number where a string
  // is expected) degrades to null rather than throwing — the factory tolerates
  // any malformed value, not only nulls.
  static String? _str(dynamic v) => v is String ? v : null;

  static Map<int, String> _profiles(dynamic v) => {
        if (v is List)
          for (final p in v)
            if (p is Map && p['id'] is num && p['name'] is String)
              (p['id'] as num).toInt(): p['name'] as String,
      };

  static String _brandName(String? raw) {
    if (raw == null || raw.isEmpty) return 'Guider';
    // Word-boundary so a fork name embedding "phd2" mid-token isn't spliced.
    return raw.replaceAll(
        RegExp(r'\bphd2\b', caseSensitive: false), 'OpenAstro Guider');
  }

  static double? _asDouble(dynamic v) {
    final d = v is num
        ? v.toDouble()
        : v is String
            ? num.tryParse(v)?.toDouble()
            : null;
    // Filter NaN/Infinity (incl. from "NaN"/"Infinity" strings) — a non-finite
    // RMS is meaningless and would break value equality (NaN != NaN → churn).
    return (d != null && d.isFinite) ? d : null;
  }

  // Value equality so an unchanged poll result doesn't churn Riverpod listeners
  // (each parse builds a fresh object). Matches the manual ==/hashCode pattern
  // used by the project's other models.
  @override
  bool operator ==(Object other) =>
      other is GuiderStatus &&
      other.deviceId == deviceId &&
      other.name == name &&
      other.connectionState == connectionState &&
      other.runtimeState == runtimeState &&
      other.rmsTotal == rmsTotal &&
      other.rmsRa == rmsRa &&
      other.rmsDec == rmsDec &&
      other.rmsTotalArcsec == rmsTotalArcsec &&
      other.rmsRaArcsec == rmsRaArcsec &&
      other.rmsDecArcsec == rmsDecArcsec &&
      other.currentProfile == currentProfile &&
      other.paResidual == paResidual &&
      other.outOfStepReason == outOfStepReason &&
      other.guideCameraLost == guideCameraLost &&
      other.afterCameraDrop == afterCameraDrop &&
      other.guideScopeCap == guideScopeCap &&
      mapEquals(other.profiles, profiles);

  @override
  int get hashCode => Object.hash(deviceId, name, connectionState, runtimeState,
      rmsTotal, rmsRa, rmsDec, rmsTotalArcsec, rmsRaArcsec, rmsDecArcsec,
      currentProfile, paResidual, outOfStepReason, guideCameraLost, afterCameraDrop, guideScopeCap, Object.hashAll(profiles.entries.map((e) => Object.hash(e.key, e.value))));
}
