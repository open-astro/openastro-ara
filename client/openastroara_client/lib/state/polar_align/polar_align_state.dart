import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../models/polar_align.dart';
import '../../models/server.dart';
import '../../models/ws_event.dart';
import '../../models/ws_event_types.dart';
import '../../services/polar_align_api.dart';
import '../../services/ws_event_stream.dart' show WsConnectionState;
import '../saved_server_state.dart';
import '../ws/ws_providers.dart';

/// §45 `polar_align.*` WS event tokens (mirrors `WsEventCatalog` on the server).
abstract final class PolarAlignWsEvents {
  static const started = 'polar_align.started';
  static const stopped = 'polar_align.stopped';
  static const progress = 'polar_align.progress';
  static const frameStarted = 'polar_align.frame_started';
  static const frameComplete = 'polar_align.frame_complete';
  static const paused = 'polar_align.paused';
  static const error = 'polar_align.error';
  static const stage = 'polar_align.stage';
  static const checked = 'polar_align.checked';
  static const correction = WsEventTypes.polarAlignCorrection;
}

/// Live routine view folded from the `polar_align.*` WS stream — what the
/// bullseye panel renders between (or instead of) status polls. [phase] tracks
/// the server state strings ([PolarAlignStates]); error fields are null until
/// the first solved live iteration.
class PolarAlignLive {
  final String phase;
  final int iteration;
  final double? altErrorArcmin;
  final double? azErrorArcmin;
  final double? totalErrorArcmin;

  /// #2072 the 1σ of [totalErrorArcmin] (arcmin): the fit the readout rests
  /// on. Null with no readout and from an older daemon.
  final double? totalSigmaArcmin;

  /// The 1σ of [altErrorArcmin] and [azErrorArcmin]; null when not said.
  final double? altSigmaArcmin;
  final double? azSigmaArcmin;

  /// `red` | `yellow` | `green` from the last progress event.
  final String? zone;

  /// Consecutive failed solves from the last `frame_complete` (0 after a good
  /// solve) — drives the §45.11 "no solve — check sky" retry counter.
  final int consecutiveSolveFailures;

  /// Machine-readable reason + message from a fatal `polar_align.error`.
  final String? errorReason;
  final String? errorMessage;

  /// #2107 what stopped the mount when [errorReason] is
  /// `slew_aborted_externally` (the event's `stopped_by`: `user_request`,
  /// `emergency_stop`, `pad_stop`, `fault_reaction`, …); null when the daemon
  /// did not say. The card words the end from it in the app's language.
  final String? errorStoppedBy;

  /// #2066 the run could not confirm its stop after the error (the event's
  /// `stop_unconfirmed`): the mount may still move. The card that words the
  /// end itself adds the cut-power warning the daemon's message carries.
  final bool errorStopUnconfirmed;

  /// #2067 which of the causes of [errorReason] ended the run (the event's
  /// `cause`: `kept_turning`, `connection_lost`, …); null when the daemon did
  /// not say. The card words the end from it in the app's language.
  final String? errorCause;

  /// The frame being captured/solved right now: when this client saw its
  /// `frame_started` and its exposure. Null between frames.
  final DateTime? frameStartedAt;
  final double? frameExposureSeconds;

  /// The most recent finished frame (timings + solved pointing).
  final PolarAlignFrameInfo? lastFrame;

  /// [PolarAlignStages]; null before the first run.
  final String? stage;

  /// The measurement's point being taken (1–3), from the seed frame's id;
  /// null when the rig has not said.
  final int? measuringPoint;

  /// Verify stage: solves done so far.
  final int checkSolvesDone;

  /// Verify stage: solves the daemon takes (`check_solves_total`); 3 unless it says otherwise.
  final int checkSolvesTotal;

  /// The verify verdict: known from the last `homing` on, before `checked`.
  final PolarAlignCheckResult? checkResult;

  /// The user left the result with Done: the screen is Ready again. A new
  /// run, or a result this one did not show, clears it.
  final bool resultDismissed;

  /// #1971 the Polar Aligner's run; null without one Ara drives, before its
  /// first measurement, and once the routine ends.
  final PolarAlignerRun? correction;

  /// #2072 a caution on the live readout ([PolarAlignReadoutCautions]) from
  /// the last progress event; null when the readout is sound.
  final String? readoutCaution;

  /// #2082 the run's camera ([PolarAlignCameras]) from `started` or the
  /// status; null before a run or from an older daemon.
  final String? camera;

  /// #2082 a point of the measurement stayed scattered over 3″ after its
  /// retake (from each progress event and the status).
  final bool measurementNoisy;

  /// #2519 the guide scope or the camera moved while the measurement turned the
  /// mount: the numbers are rough and get no rating and no zone colour.
  final bool measurementCameraMoves;

  /// #2083 this stage's first readout (the seed's), for NINA's large- and
  /// huge-error warnings; null before it and after a hydrate into another phase.
  final double? initialErrorArcmin;

  /// P3 readings in the smoothed live readout (0 before the first); null when
  /// the rig does not say (an older daemon).
  final int? liveSamples;

  /// P3 the smoothed live readout has settled: the knobs are still and the
  /// readings agree.
  final bool steady;

  /// False only while the readout is one out-of-line reading that the next
  /// photo has not confirmed yet.
  final bool readingConfirmed;

  /// In Single, whether the rig waited for a tap when the status was read.
  /// Null when no status said so, and from the next event on: a photo this app
  /// did not see begin ends with one.
  final bool? waitingForCapture;

  /// The mount connected a moment ago: the run waits before it moves it.
  final bool waitingForMount;

  /// P1 the spread this run measures with, and the daemon's sentence when it
  /// cut it below the setting.
  final double? turnSpreadDeg;
  final String? turnSpreadNote;

  /// P4 this run is a repeat test (`started.mode` = `precision`).
  final bool precisionRun;

  /// P4 the repeat test's progress and result; null outside one.
  final PolarAlignPrecision? precision;

  /// P4 the newest stored repeat test (from the status).
  final PolarAlignPrecisionSummary? lastPrecision;

  /// P5 the last 10-minute Guiding Assistant drift result (from the status).
  final PolarAlignDriftCheck? driftCheck;

  const PolarAlignLive({
    this.phase = PolarAlignStates.idle,
    this.iteration = 0,
    this.altErrorArcmin,
    this.azErrorArcmin,
    this.totalErrorArcmin,
    this.totalSigmaArcmin,
    this.altSigmaArcmin,
    this.azSigmaArcmin,
    this.zone,
    this.consecutiveSolveFailures = 0,
    this.errorReason,
    this.errorMessage,
    this.errorStoppedBy,
    this.errorStopUnconfirmed = false,
    this.errorCause,
    this.frameStartedAt,
    this.frameExposureSeconds,
    this.lastFrame,
    this.stage,
    this.measuringPoint,
    this.checkSolvesDone = 0,
    this.checkSolvesTotal = 3,
    this.checkResult,
    this.resultDismissed = false,
    this.correction,
    this.readoutCaution,
    this.camera,
    this.measurementNoisy = false,
    this.measurementCameraMoves = false,
    this.initialErrorArcmin,
    this.liveSamples,
    this.steady = false,
    this.readingConfirmed = true,
    this.waitingForCapture,
    this.waitingForMount = false,
    this.turnSpreadDeg,
    this.turnSpreadNote,
    this.precisionRun = false,
    this.precision,
    this.lastPrecision,
    this.driftCheck,
  });

  /// #2082 the run shoots the main camera (the profile's `polar_align.camera`):
  /// the guider has no picture of it to show.
  bool get usesMainCamera => camera == PolarAlignCameras.main;

  /// #2519 the run's numbers are too rough to call the mount aligned: the guide
  /// scope or the camera moved while the mount turned.
  bool get rough => measurementCameraMoves || (checkResult?.cameraMoves ?? false);

  /// More than the knobs moved: the run's numbers count no more, on any screen
  /// and after the run's end too.
  bool get spoiled => readoutCaution == PolarAlignReadoutCautions.mountShifted;

  /// [spoiled] in a run that goes on: only Measure again brings good numbers.
  bool get shifted => spoiled && (phase == PolarAlignStates.adjusting || phase == PolarAlignStates.paused);

  /// True between a frame's `frame_started` and its `frame_complete`.
  bool get frameInProgress => frameStartedAt != null;

  /// True while the server runs any part of the routine.
  bool get isActive => PolarAlignStates.isActive(phase);

  PolarAlignLive copyWith({
    String? phase,
    int? iteration,
    double? altErrorArcmin,
    double? azErrorArcmin,
    double? totalErrorArcmin,
    double? totalSigmaArcmin,
    bool clearSigma = false,
    double? altSigmaArcmin,
    double? azSigmaArcmin,
    String? zone,
    bool clearZone = false,
    int? consecutiveSolveFailures,
    String? errorReason,
    String? errorMessage,
    String? errorStoppedBy,
    bool clearErrorStoppedBy = false,
    bool? errorStopUnconfirmed,
    String? errorCause,
    bool clearErrorCause = false,
    DateTime? frameStartedAt,
    double? frameExposureSeconds,
    PolarAlignFrameInfo? lastFrame,
    bool clearFrameInProgress = false,
    bool clearReadout = false,
    String? stage,
    int? measuringPoint,
    int? checkSolvesDone,
    int? checkSolvesTotal,
    PolarAlignCheckResult? checkResult,
    bool? resultDismissed,
    PolarAlignerRun? correction,
    bool clearCorrection = false,
    String? readoutCaution,
    bool clearReadoutCaution = false,
    bool? measurementNoisy,
    bool? measurementCameraMoves,
    double? initialErrorArcmin,
    int? liveSamples,
    bool clearLiveSamples = false,
    bool? steady,
    bool? readingConfirmed,
    bool clearWaitingForCapture = false,
    bool? waitingForMount,
    double? turnSpreadDeg,
    String? turnSpreadNote,
    PolarAlignPrecision? precision,
  }) =>
      PolarAlignLive(
        phase: phase ?? this.phase,
        iteration: iteration ?? this.iteration,
        altErrorArcmin: clearReadout ? null : altErrorArcmin ?? this.altErrorArcmin,
        azErrorArcmin: clearReadout ? null : azErrorArcmin ?? this.azErrorArcmin,
        totalErrorArcmin: clearReadout ? null : totalErrorArcmin ?? this.totalErrorArcmin,
        totalSigmaArcmin: clearReadout || clearSigma ? null : totalSigmaArcmin ?? this.totalSigmaArcmin,
        altSigmaArcmin: clearReadout || clearSigma ? null : altSigmaArcmin ?? this.altSigmaArcmin,
        azSigmaArcmin: clearReadout || clearSigma ? null : azSigmaArcmin ?? this.azSigmaArcmin,
        zone: clearReadout || clearZone ? null : zone ?? this.zone,
        consecutiveSolveFailures:
            consecutiveSolveFailures ?? this.consecutiveSolveFailures,
        errorReason: errorReason ?? this.errorReason,
        errorMessage: errorMessage ?? this.errorMessage,
        errorStoppedBy: clearErrorStoppedBy
            ? null
            : errorStoppedBy ?? this.errorStoppedBy,
        errorStopUnconfirmed: errorStopUnconfirmed ?? this.errorStopUnconfirmed,
        errorCause: clearErrorCause ? null : errorCause ?? this.errorCause,
        frameStartedAt: clearFrameInProgress
            ? null
            : frameStartedAt ?? this.frameStartedAt,
        frameExposureSeconds: clearFrameInProgress
            ? null
            : frameExposureSeconds ?? this.frameExposureSeconds,
        lastFrame: lastFrame ?? this.lastFrame,
        stage: stage ?? this.stage,
        // Measure again turns the mount back before its first point.
        measuringPoint: clearReadout ? null : measuringPoint ?? this.measuringPoint,
        checkSolvesDone: checkSolvesDone ?? this.checkSolvesDone,
        checkSolvesTotal: checkSolvesTotal ?? this.checkSolvesTotal,
        checkResult: checkResult ?? this.checkResult,
        resultDismissed: resultDismissed ?? this.resultDismissed,
        correction: clearCorrection ? null : correction ?? this.correction,
        // The readout's own caution goes with it.
        readoutCaution: clearReadout || clearReadoutCaution ? null : readoutCaution ?? this.readoutCaution,
        camera: camera,
        measurementNoisy: clearReadout ? false : measurementNoisy ?? this.measurementNoisy,
        measurementCameraMoves: clearReadout ? false : measurementCameraMoves ?? this.measurementCameraMoves,
        // A new stage's readout starts afresh: so does its first readout.
        initialErrorArcmin: clearReadout ? null : initialErrorArcmin ?? this.initialErrorArcmin,
        liveSamples: clearReadout || clearLiveSamples ? null : liveSamples ?? this.liveSamples,
        steady: clearReadout ? false : steady ?? this.steady,
        readingConfirmed: clearReadout || (readingConfirmed ?? this.readingConfirmed),
        waitingForCapture: clearWaitingForCapture ? null : waitingForCapture,
        waitingForMount: waitingForMount ?? this.waitingForMount,
        turnSpreadDeg: turnSpreadDeg ?? this.turnSpreadDeg,
        turnSpreadNote: turnSpreadNote ?? this.turnSpreadNote,
        precisionRun: precisionRun,
        precision: precision ?? this.precision,
        lastPrecision: lastPrecision,
        driftCheck: driftCheck,
      );

  /// This view, read from the status, with what the status does not carry
  /// taken from [was], the same phase as the events told it.
  PolarAlignLive keepingEventsOf(PolarAlignLive was) => copyWith(
        iteration: was.iteration,
        initialErrorArcmin: was.initialErrorArcmin,
        readingConfirmed: was.readingConfirmed,
        consecutiveSolveFailures: lastFrame?.solved == false ? was.consecutiveSolveFailures : null,
        errorReason: was.errorReason,
        errorMessage: was.errorMessage,
        errorStoppedBy: was.errorStoppedBy,
        errorStopUnconfirmed: was.errorStopUnconfirmed,
        errorCause: was.errorCause,
      );

  /// This view, read from the status, with the photo [was] is taking.
  PolarAlignLive keepingPhotoOf(PolarAlignLive was) => copyWith(
        frameStartedAt: was.frameStartedAt,
        frameExposureSeconds: was.frameExposureSeconds,
        measuringPoint: was.measuringPoint,
      );
}

double? _num(Map<String, dynamic> payload, String key) =>
    (payload[key] as num?)?.toDouble();

String? _str(Map<String, dynamic> payload, String key) =>
    payload[key] is String ? payload[key] as String : null;

/// The measurement point a frame belongs to, from its id (`seed-a…`,
/// `seed-b…`, `seed-c…`): 1 to 3, or null for any other frame.
int? polarMeasuringPoint(String? frameId) {
  if (frameId == null || !frameId.startsWith('seed-') || frameId.length < 6) return null;
  final point = 'abc'.indexOf(frameId[5]);
  return point < 0 ? null : point + 1;
}

/// Pure fold of one WS event into the live routine view. Returns null when the
/// event is not a `polar_align.*` event (no state write). [now] stamps a
/// `frame_started` (injectable for tests). Exposed for unit tests.
PolarAlignLive? foldPolarAlignEvent(PolarAlignLive current, WsEvent event,
    {DateTime Function() now = DateTime.now}) {
  switch (event.type) {
    case PolarAlignWsEvents.started:
      // A fresh routine: drop everything from the previous run.
      return PolarAlignLive(
        phase: event.payload['state'] is String
            ? event.payload['state'] as String
            : PolarAlignStates.seeding,
        stage: event.payload['stage'] is String
            ? event.payload['stage'] as String
            : PolarAlignStages.align,
        camera: _str(event.payload, 'camera'),
        turnSpreadDeg: _num(event.payload, 'turn_spread_deg'),
        turnSpreadNote: _str(event.payload, 'turn_spread_note'),
        precisionRun: event.payload['mode'] == 'precision',
        // What the status said about earlier sessions still stands.
        lastPrecision: current.lastPrecision,
        driftCheck: current.driftCheck,
      );
    case PolarAlignWsEvents.stopped:
      // The run's end clears the correction without an event of its own.
      return current.copyWith(
          phase: PolarAlignStates.stopped,
          clearFrameInProgress: true,
          clearCorrection: true);
    case PolarAlignWsEvents.paused:
      return current.copyWith(phase: PolarAlignStates.paused);
    case PolarAlignWsEvents.stage:
      final nextStage = event.payload['stage'] is String
          ? event.payload['stage'] as String
          : current.stage;
      // The verify verdict, once the rig has it: the mount is still on its
      // way Home, and the screen shows the verdict already.
      final verdict = event.payload['check_result'];
      final result = verdict is Map<String, dynamic> ? PolarAlignCheckResult.fromJson(verdict) : null;
      return current.copyWith(
        stage: nextStage,
        waitingForMount: event.payload['waiting_for_mount'] == true,
        phase: event.payload['state'] is String
            ? event.payload['state'] as String
            : current.phase,
        checkSolvesDone:
            (event.payload['check_solves_done'] as num?)?.toInt() ?? 0,
        checkSolvesTotal:
            (event.payload['check_solves_total'] as num?)?.toInt() ?? current.checkSolvesTotal,
        checkResult: result,
        altErrorArcmin: result?.altErrorArcmin,
        azErrorArcmin: result?.azErrorArcmin,
        totalErrorArcmin: result?.totalErrorArcmin,
        totalSigmaArcmin: result?.totalSigmaArcmin,
        altSigmaArcmin: result?.altSigmaArcmin,
        azSigmaArcmin: result?.azSigmaArcmin,
        clearSigma: result != null && result.totalSigmaArcmin == null,
        zone: polarAlignZone(result?.totalErrorArcmin),
        // The check measured afresh: a caution was the live readout's.
        clearReadoutCaution: result != null,
        clearFrameInProgress: true,
        // A new stage measures afresh: the adjust loop's readout (and its
        // green) must not stand for the verify stage before its verdict. Nor
        // must it stand while Measure again takes the first stage afresh.
        clearReadout: result == null &&
            (nextStage != current.stage ||
                (nextStage == PolarAlignStages.align &&
                    event.payload['state'] != PolarAlignStates.adjusting)),
        precision: PolarAlignPrecision.tryParse(event.payload['precision']),
        turnSpreadDeg: _num(event.payload, 'turn_spread_deg'),
        turnSpreadNote: _str(event.payload, 'turn_spread_note'),
      );
    case PolarAlignWsEvents.checked:
      return current.copyWith(
        phase: PolarAlignStates.checked,
        checkSolvesDone: current.checkSolvesTotal,
        checkResult: PolarAlignCheckResult.fromJson(event.payload),
        altErrorArcmin: _num(event.payload, 'altitude_error_arcmin'),
        azErrorArcmin: _num(event.payload, 'azimuth_error_arcmin'),
        totalErrorArcmin: _num(event.payload, 'total_error_arcmin'),
        totalSigmaArcmin: _num(event.payload, 'total_sigma_arcmin'),
        altSigmaArcmin: _num(event.payload, 'altitude_sigma_arcmin'),
        azSigmaArcmin: _num(event.payload, 'azimuth_sigma_arcmin'),
        // #2072 review — each readout says its σ afresh: one without (an older
        // daemon) shows none rather than an earlier fit's.
        clearSigma: _num(event.payload, 'total_sigma_arcmin') == null,
        zone: polarAlignZone(_num(event.payload, 'total_error_arcmin')),
        clearReadoutCaution: true,
        clearFrameInProgress: true,
        precision: PolarAlignPrecision.tryParse(event.payload['precision']),
      );
    case PolarAlignWsEvents.progress:
      final iteration = (event.payload['iteration'] as num?)?.toInt();
      return current.copyWith(
        phase: PolarAlignStates.adjusting,
        // Iteration 0 is the seed's readout: the error the stage started from.
        initialErrorArcmin: iteration == 0 ? _num(event.payload, 'total_error_arcmin') : null,
        stage: event.payload['stage'] is String
            ? event.payload['stage'] as String
            : current.stage,
        iteration: iteration ?? current.iteration,
        altErrorArcmin: _num(event.payload, 'altitude_error_arcmin'),
        azErrorArcmin: _num(event.payload, 'azimuth_error_arcmin'),
        totalErrorArcmin: _num(event.payload, 'total_error_arcmin'),
        totalSigmaArcmin: _num(event.payload, 'total_sigma_arcmin'),
        altSigmaArcmin: _num(event.payload, 'altitude_sigma_arcmin'),
        azSigmaArcmin: _num(event.payload, 'azimuth_sigma_arcmin'),
        // #2072 review — each readout says its σ afresh: one without (an older
        // daemon) shows none rather than an earlier fit's.
        clearSigma: _num(event.payload, 'total_sigma_arcmin') == null,
        zone: event.payload['zone'] is String ? event.payload['zone'] as String : current.zone,
        // A number that counts no more has no zone, so an earlier green does not stay.
        clearZone: _str(event.payload, 'readout_caution') == PolarAlignReadoutCautions.mountShifted,
        consecutiveSolveFailures: 0,
        // Every progress event says the readout's caution afresh (absent = sound).
        readoutCaution: _str(event.payload, 'readout_caution'),
        clearReadoutCaution: _str(event.payload, 'readout_caution') == null,
        measurementNoisy: event.payload['measurement_noisy'] == true,
        measurementCameraMoves: event.payload['measurement_camera_moves'] == true,
        liveSamples: (event.payload['live_samples'] as num?)?.toInt(),
        clearLiveSamples: event.payload['live_samples'] == null,
        steady: event.payload['steady'] == true,
        readingConfirmed: event.payload['reading_confirmed'] != false,
      );
    case PolarAlignWsEvents.frameStarted:
      return current.copyWith(
        frameStartedAt: now(),
        frameExposureSeconds: _num(event.payload, 'exposure_seconds'),
        measuringPoint: polarMeasuringPoint(_str(event.payload, 'frame_id')),
      );
    case PolarAlignWsEvents.frameComplete:
      final failures =
          (event.payload['consecutive_solve_failures'] as num?)?.toInt() ?? 0;
      final frame = PolarAlignFrameInfo.fromJson(event.payload);
      return current.copyWith(
        consecutiveSolveFailures: failures,
        lastFrame: frame,
        // A photo that did not solve is often a knob being turned: the number
        // on screen is the one from before it.
        steady: frame.solved ? null : false,
        clearFrameInProgress: true,
      );
    case PolarAlignWsEvents.error:
      return current.copyWith(
        phase: PolarAlignStates.failed,
        clearFrameInProgress: true,
        clearCorrection: true,
        errorReason: event.payload['reason'] is String
            ? event.payload['reason'] as String
            : 'internal_error',
        errorMessage: event.payload['message'] is String
            ? event.payload['message'] as String
            : null,
        // Each error says its own: a stop's name never carries over to the next.
        errorStoppedBy: _str(event.payload, 'stopped_by'),
        clearErrorStoppedBy: _str(event.payload, 'stopped_by') == null,
        errorStopUnconfirmed: event.payload['stop_unconfirmed'] == true,
        errorCause: _str(event.payload, 'cause'),
        clearErrorCause: _str(event.payload, 'cause') == null,
      );
    case PolarAlignWsEvents.correction:
      final run = PolarAlignerRun.tryParse(event.payload);
      return run == null ? null : current.copyWith(correction: run);
    default:
      return null;
  }
}

/// Builds a [PolarAlignClient] for a server. Overridable in tests.
final polarAlignApiFactoryProvider =
    Provider<PolarAlignClient Function(AraServer)>((ref) => PolarAlignApi.new);

/// [PolarAlignClient] bound to the active server, or `null` when none is saved.
final polarAlignApiProvider = Provider<PolarAlignClient?>((ref) {
  final server = ref.watch(activeServerProvider);
  if (server == null) return null;
  final api = ref.watch(polarAlignApiFactoryProvider)(server);
  ref.onDispose(api.close);
  return api;
});

/// Live routine view for the active server, folded from `polar_align.*` WS
/// events. NOT autoDispose: a paused/failed routine must still be visible when
/// the user navigates back to the Imaging tab. A server switch resets it (the
/// stream provider rebuilds).
class PolarAlignLiveNotifier extends Notifier<PolarAlignLive> {
  /// Status reads before a busy event stream is taken to know better.
  static const _maxReads = 3;

  /// Counts changes to the phase or the numbers: a status asked for before one
  /// is older than what is on screen. The events of a single photo do not
  /// count, as they say neither.
  int _changes = 0;

  /// Counts the events of single photos.
  int _photos = 0;

  @override
  PolarAlignLive build() {
    final stream = ref.watch(wsEventStreamProvider);
    if (stream == null) return const PolarAlignLive();
    ref.listen(wsEventsProvider, (prev, next) {
      final event = next.asData?.value;
      if (event == null) return;
      final folded = foldPolarAlignEvent(state, event);
      if (folded == null) return;
      final aboutOnePhoto = event.type == PolarAlignWsEvents.frameStarted ||
          event.type == PolarAlignWsEvents.frameComplete;
      if (aboutOnePhoto) _photos++;
      if (!aboutOnePhoto || folded.steady != state.steady) _changes++;
      state = folded.copyWith(clearWaitingForCapture: true);
    });
    // The rig may have restarted, or finished the run, while nobody told us.
    ref.listen(wsConnectionStateProvider, (prev, next) {
      if (next.value == WsConnectionState.connected &&
          prev?.value != null &&
          prev?.value != WsConnectionState.connected) {
        unawaited(hydrate());
      }
    });
    return const PolarAlignLive();
  }

  /// Read the live view from REST: when a panel opens, when the event link
  /// comes back and when a phone app returns to the front, as events may have
  /// been missed. Best effort; the view still follows the events. An answer
  /// that events overtook is asked for again rather than shown. Returns the
  /// last snapshot.
  Future<PolarAlignStatus?> hydrate() async {
    PolarAlignStatus? status;
    for (var read = 0; read < _maxReads; read++) {
      final api = ref.read(polarAlignApiProvider);
      if (api == null) return null;
      final asked = _changes;
      final photos = _photos;
      try {
        status = await api.getStatus();
      } catch (_) {
        return null;
      }
      if (!ref.mounted || status == null) return status;
      // Another rig was picked meanwhile: this answer is not about it.
      if (!identical(api, ref.read(polarAlignApiProvider))) continue;
      if (_changes == asked) {
        hydrateFromStatus(status, photoIsNewer: _photos != photos);
        return status;
      }
    }
    return status;
  }

  /// Hydrate [state] from a REST status snapshot. A result the user already
  /// left with Done stays left, and in an unchanged phase what only the events
  /// say stays too. So does a photo being taken, which the status does not
  /// mention, until the status shows that it is over. With [photoIsNewer] one
  /// began or ended after the status was asked for, which then cannot tell.
  void hydrateFromStatus(PolarAlignStatus status, {bool photoIsNewer = false}) {
    _changes++;
    final was = state;
    var next = liveFromStatus(status);
    if (next.phase == was.phase) next = next.keepingEventsOf(was);
    if (photoIsNewer) next = next.copyWith(clearWaitingForCapture: true);
    final photoGoesOn = photoIsNewer
        ? next.isActive
        : next.phase == was.phase &&
            // The rig forgets its last frame when a measurement begins.
            (next.lastFrame == null || next.lastFrame?.frameId == was.lastFrame?.frameId) &&
            status.waitingForCapture != true;
    if (was.frameInProgress && photoGoesOn) next = next.keepingPhotoOf(was);
    final same = was.resultDismissed &&
        next.phase == PolarAlignStates.checked &&
        next.checkResult?.totalErrorArcmin == was.checkResult?.totalErrorArcmin;
    state = same ? next.copyWith(resultDismissed: true) : next;
  }

  /// Done on the result: the screen goes back to Ready. The result stays in
  /// the view (the Setup checklist reads it); nothing is sent to the rig.
  void dismissResult() {
    if (state.phase == PolarAlignStates.checked) {
      state = state.copyWith(resultDismissed: true);
    }
  }
}

/// Rebuild the live view from a REST snapshot — a full replacement, NOT a
/// copyWith: the resync exists precisely because the WS stream missed events,
/// so every field the snapshot doesn't carry (error reason, retry
/// streak, iteration) must reset rather than survive from a previous run.
/// [PolarAlignLive.keepingEventsOf] puts them back within one phase.
/// Pure — unit-tested.
PolarAlignLive liveFromStatus(PolarAlignStatus status) => PolarAlignLive(
      phase: status.state,
      altErrorArcmin: status.altitudeAdjustmentArcmin,
      azErrorArcmin: status.azimuthAdjustmentArcmin,
      totalErrorArcmin: status.currentErrorArcmin,
      totalSigmaArcmin: status.currentSigmaArcmin,
      altSigmaArcmin: status.altitudeSigmaArcmin,
      azSigmaArcmin: status.azimuthSigmaArcmin,
      zone: polarAlignZone(status.currentErrorArcmin),
      lastFrame: status.lastFrame,
      stage: status.stage,
      measuringPoint: status.state == PolarAlignStates.seeding ? polarMeasuringPoint(status.lastFrameId) : null,
      checkSolvesDone: status.checkSolvesDone,
      checkSolvesTotal: status.checkSolvesTotal,
      checkResult: status.checkResult,
      correction: status.correction,
      readoutCaution: status.readoutCaution,
      camera: status.camera,
      measurementNoisy: status.measurementNoisy,
      measurementCameraMoves: status.measurementCameraMoves,
      liveSamples: status.liveSamples,
      steady: status.steady,
      waitingForCapture: status.waitingForCapture,
      waitingForMount: status.waitingForMount,
      turnSpreadDeg: status.turnSpreadDeg,
      turnSpreadNote: status.turnSpreadNote,
      precisionRun: status.precision != null,
      precision: status.precision,
      lastPrecision: status.lastPrecision,
      driftCheck: status.driftCheck,
    );

/// The zone for a total error, by the daemon's own rule (PolarAlignService
/// PublishProgressAsync) — the REST snapshot carries the error but not the zone.
String? polarAlignZone(double? totalArcmin) => totalArcmin == null
    ? null
    : totalArcmin < 10.0
        ? 'green'
        : totalArcmin < 60.0
            ? 'yellow'
            : 'red';

final polarAlignLiveProvider =
    NotifierProvider<PolarAlignLiveNotifier, PolarAlignLive>(
        PolarAlignLiveNotifier.new);

/// The total error of Polar Align's last check (arc-minutes): the live view's,
/// or asked of the rig, as the app may not have opened Polar Align since it
/// started. Null when there is none or it cannot be read.
final lastPolarCheckProvider = FutureProvider.autoDispose<double?>((ref) async {
  final live = ref.watch(polarAlignLiveProvider.select((l) => l.checkResult?.totalErrorArcmin));
  if (live != null) return live;
  try {
    return (await ref.watch(polarAlignApiProvider)?.getStatus())?.checkResult?.totalErrorArcmin;
  } catch (_) {
    return null;
  }
});
