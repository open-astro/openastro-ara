import 'dart:convert';

import 'package:dio/dio.dart';

import '../models/sequence/sequence_summary.dart' show SequenceRunState;
import 'mount_pose_reason.dart';

/// The causes the daemon declares for a refusal (ADR 0022): the `reason` of a
/// 409 or 422 problem. The list must equal the `RefusalReason` schema in
/// `openapi.yaml` (`refusal_openapi_drift_test.dart`).
enum RefusalCause {
  noCamera('no-camera'),
  cameraBusy('camera-busy'),
  gateStuck('gate-stuck'),
  centerInProgress('center-in-progress'),
  opticsNotSet('optics-not-set'),
  solverNotSet('solver-not-set'),
  captureSettingsUnsupported('capture-settings-unsupported'),
  storageUnavailable('storage-unavailable'),
  belowHorizonLimit('below-horizon-limit'),
  endNightInProgress('end-night-in-progress'),
  anotherPlanRunning('another-plan-running'),
  mountPositionUnverified('mount-position-unverified'),
  counterweightLimit('counterweight-limit'),
  polarAlignMountParked('polar-align-mount-parked'),
  polarAlignNotHome('polar-align-not-home'),
  polarAlignNotSafeHere('polar-align-not-safe-here'),
  polarAlignMovingMount('polar-align-moving-mount'),
  polarAlignMountBusy('polar-align-mount-busy'),
  firstFlipNotCompleted('first-flip-not-completed'),
  mountClockNotVerified('mount-clock-not-verified'),
  aboveClearanceLimit('above-clearance-limit'),
  poseCheckNotNeeded('pose-check-not-needed'),
  poseSyncNotOffered('pose-sync-not-offered'),
  mountNotConnected('mount-not-connected'),
  hostActionUnavailable('host-action-unavailable'),
  hostBusy('host-busy'),
  rotatorOutOfRange('rotator-out-of-range'),
  rotatorAngleUnreadable('rotator-angle-unreadable'),
  rotatorNotConnected('rotator-not-connected'),
  flatPanelNotConnected('flat-panel-not-connected'),
  domeNotConnected('dome-not-connected'),
  focuserCannotStop('focuser-cannot-stop'),
  flatCoverCannotStop('flat-cover-cannot-stop'),
  storageFull('storage-full'),
  bahtinovFocusActive('bahtinov-focus-active'),
  noTargetInHand('no-target-in-hand'),
  cameraTurnNotAsked('camera-turn-not-asked'),
  frameCatalogUnavailable('frame-catalog-unavailable'),
  offsetCalibrationActive('offset-calibration-active'),
  anotherRoutineRunning('another-routine-running'),
  focuserNotConnected('focuser-not-connected'),
  filterWheelNotConnected('filter-wheel-not-connected'),
  offsetCalibrationManualWheel('offset-calibration-manual-wheel'),
  offsetCalibrationRelativeFocuser('offset-calibration-relative-focuser'),
  offsetCalibrationNoFilter('offset-calibration-no-filter'),
  offsetCalibrationNotRunning('offset-calibration-not-running'),
  offsetCalibrationNoResults('offset-calibration-no-results'),
  autofocusNotRunning('autofocus-not-running'),
  notManualFilterWheel('not-manual-filter-wheel'),
  manualWheelNoFilters('manual-wheel-no-filters'),
  guideCameraInUse('guide-camera-in-use'),
  domeNotOpen('dome-not-open'),
  guideBinningUnknown('guide-binning-unknown'),
  mountFrameUnknown('mount-frame-unknown');

  const RefusalCause(this.token);

  /// The wire spelling of the cause.
  final String token;

  /// The cause for [token]; null for one this app does not know.
  static RefusalCause? fromToken(String? token) {
    for (final c in values) {
      if (c.token == token) return c;
    }
    return null;
  }
}

/// The rig declining a request for a reason the user can fix (ADR 0022),
/// decoded once, in the API layer. [cause] is null for a `reason` this app
/// does not know and for an answer with none (an older daemon); [detail] is the
/// daemon's English sentence and shows only then.
class Refusal implements Exception {
  const Refusal({
    required this.cause,
    required this.reason,
    required this.detail,
    this.parameters = const {},
    this.status,
    this.title,
  });

  final RefusalCause? cause;
  final String? reason;
  final String? detail;

  /// The problem's extensions other than `reason` (`missing`, `job_id`, `altitude_deg`, `limit_deg`,
  /// `position_unverified_reason`, `home_is_sensor_search`, `hour_angle_hours`, `counterweight_angle_deg`, `direction`, `offset_deg`,
  /// `target_deg`, `min_deg`, `max_deg`, `free_gb`, `routine`).
  final Map<String, Object?> parameters;
  final int? status;

  /// The problem's own title: a sentence, or from a rig from before the reasons
  /// (ADR 0022) a token instead of one.
  final String? title;

  static const _problemFields = {
    'type',
    'title',
    'status',
    'detail',
    'error',
    'instance',
    'reason',
    'traceId',
  };

  /// The Refusal a 409 or 422 problem answer carries; null for any other
  /// failure (a transport error, a 5xx, a 404), which stays the caller's.
  static Refusal? fromDio(DioException e) {
    final status = e.response?.statusCode;
    if (status != 409 && status != 422) return null;
    var body = e.response?.data;
    if (body is String) {
      try {
        body = jsonDecode(body);
      } on FormatException {
        return null;
      }
    }
    if (body is! Map) return null;
    final reason = body['reason'];
    // A refused plan edit has no problem body, only its sentence.
    final detail = body['detail'] ?? body['error'];
    final title = body['title'];
    return Refusal(
      cause: reason is String ? RefusalCause.fromToken(reason) : null,
      reason: reason is String ? reason : null,
      detail: detail is String && detail.isNotEmpty ? detail : null,
      parameters: {
        for (final f in body.entries)
          if (f.key is String && !_problemFields.contains(f.key))
            f.key as String: f.value,
      },
      status: status,
      title: title is String ? title : null,
    );
  }

  /// [error] as a Refusal, whichever call it came from: decoded by its API
  /// file, or still the raw 409 or 422; null for anything else.
  static Refusal? of(Object? error) => switch (error) {
    final Refusal r => r,
    final DioException e => fromDio(e),
    _ => null,
  };

  /// Item L — [error] as the mount-position-unverified refusal (decoded from
  /// a raw 409 too); null for anything else.
  static Refusal? mountPoseOf(Object? error) {
    final r = of(error);
    return r?.cause == RefusalCause.mountPositionUnverified ? r : null;
  }

  /// The rig has nowhere to save the frames, so the Storage page is the way out:
  /// the drive is missing or full. A rig from before the reasons says it only
  /// in the title, for both.
  bool get nowhereToSave =>
      cause == RefusalCause.storageUnavailable ||
      cause == RefusalCause.storageFull ||
      title == 'store_unavailable';

  /// Why the mount's position is unverified, for a
  /// [RefusalCause.mountPositionUnverified]; null otherwise.
  MountPoseReason? get mountPoseReason =>
      cause == RefusalCause.mountPositionUnverified
      ? MountPoseReason.fromToken(parameters['position_unverified_reason']) ??
            MountPoseReason.poseJumpInSession
      : null;

  /// The driver says its Home is a real home-sensor search (#2173).
  bool get homeIsSensorSearch => parameters['home_is_sensor_search'] == true;

  /// #1185 — [error] as the refusal of a Start because another plan is not over
  /// (decoded from a raw 409 too); null for anything else.
  static Refusal? anotherPlanOf(Object? error) {
    final r = of(error);
    return r?.cause == RefusalCause.anotherPlanRunning ? r : null;
  }

  /// The same refusal, made here for a rig from before it: the plan [id] is in
  /// [state].
  static Refusal anotherPlan(String id, String? name, SequenceRunState state) =>
      Refusal(
        cause: RefusalCause.anotherPlanRunning,
        reason: RefusalCause.anotherPlanRunning.token,
        detail: null,
        parameters: {
          'running_sequence_id': id,
          'running_sequence_name': name,
          'running_state': state.name.toLowerCase(),
        },
      );

  /// The plan that is not over yet, for a [RefusalCause.anotherPlanRunning];
  /// null otherwise.
  String? get runningPlanId => _ofRunningPlan('running_sequence_id');

  /// Its name; null too when the rig could not say it.
  String? get runningPlanName => _ofRunningPlan('running_sequence_name');

  /// It was stopped already, and its last step has not ended.
  bool get runningPlanStops => _ofRunningPlan('running_state') == 'aborting';

  String? _ofRunningPlan(String parameter) => switch (parameters[parameter]) {
    final String s
        when cause == RefusalCause.anotherPlanRunning && s.isNotEmpty =>
      s,
    _ => null,
  };

  @override
  String toString() => detail ?? reason ?? 'Refusal';
}
