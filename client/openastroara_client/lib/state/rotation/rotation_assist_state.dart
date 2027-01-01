import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/l10n.dart';
import '../../models/rotation_assist.dart';
import '../../models/server.dart';
import '../../services/rotation_assist_api.dart';
import '../equipment/live_reading.dart';
import '../equipment/missed_reads.dart';
import '../saved_server_state.dart';
import '../ws/ws_providers.dart' show serverLinkUpProvider;

/// What the rotation card renders: the readout's status, a start/stop in
/// flight and the last request error.
class RotationAssistLive {
  final RotationAssistStatus status;
  final Uint8List? frame;
  final int frameSeq;
  final bool busy;

  /// The last status check failed. The next good one clears it.
  final Object? readError;

  /// So many checks failed in a row that [status] is old.
  final bool silent;

  /// Start, Done or Stop did not get through. It stays until the next command,
  /// or until the readout has started or ended since: the checks go on by
  /// themselves and say nothing about it (#2491).
  final Object? actionError;

  Object? get error => actionError ?? readError;

  const RotationAssistLive({
    this.status = RotationAssistStatus.idle,
    this.frame,
    this.frameSeq = 0,
    this.busy = false,
    this.readError,
    this.silent = false,
    this.actionError,
  });

  static const idle = RotationAssistLive();

  /// The readout for a run that asks for [angleDeg] (#2344): the rig keeps the
  /// last one, and what that measured against another angle says nothing here.
  RotationAssistLive forAngle(double angleDeg) => status.measures(angleDeg)
      ? this
      : RotationAssistLive(
          status: status.withoutReading(),
          busy: busy,
          readError: readError,
          silent: silent,
          actionError: actionError,
        );

  RotationAssistLive copyWith({
    RotationAssistStatus? status,
    Uint8List? frame,
    int? frameSeq,
    bool? busy,
    Object? readError,
    bool? silent,
    bool clearReadError = false,
    Object? actionError,
    bool clearActionError = false,
    bool clearFrame = false,
  }) => RotationAssistLive(
    status: status ?? this.status,
    frame: clearFrame ? null : (frame ?? this.frame),
    frameSeq: clearFrame ? 0 : (frameSeq ?? this.frameSeq),
    busy: busy ?? this.busy,
    readError: clearReadError ? null : (readError ?? this.readError),
    silent: silent ?? this.silent,
    actionError: clearActionError ? null : (actionError ?? this.actionError),
  );
}

/// Builds a [RotationAssistClient] for a server. Overridable in tests.
final rotationAssistApiFactoryProvider =
    Provider<RotationAssistClient Function(AraServer)>(
      (ref) => RotationAssistApi.new,
    );

/// Client bound to the active server, or null when none.
final rotationAssistApiProvider = Provider<RotationAssistClient?>((ref) {
  final server = ref.watch(activeServerProvider);
  if (server == null) return null;
  final api = ref.watch(rotationAssistApiFactoryProvider)(server);
  ref.onDispose(api.close);
  return api;
});

/// Follows the daemon's by-hand rotation readout: polled on a short timer
/// while a readout runs (the Plan screen's Rotate camera panel starts it),
/// slowly otherwise so a readout started elsewhere shows up within seconds.
class RotationAssistNotifier extends Notifier<RotationAssistLive> {
  Timer? _timer;
  int _generation = 0;
  final _missed = MissedReads();

  /// The start of a loop asked for on this device that nobody ended yet.
  Future<void>? _loop;
  static const _pollInterval = Duration(seconds: 1);
  static const _idlePollInterval = Duration(seconds: 4);
  static const _silentPollInterval = Duration(seconds: 8);

  @override
  RotationAssistLive build() {
    _generation++;
    _missed.clear();
    _loop = null;
    _timer?.cancel();
    _timer = null;
    ref.onDispose(() => _timer?.cancel());
    final api = ref.watch(rotationAssistApiProvider);
    if (api == null) return RotationAssistLive.idle;
    Future<void>.microtask(refresh);
    return RotationAssistLive.idle;
  }

  Future<void> refresh() async {
    final api = ref.read(rotationAssistApiProvider);
    if (api == null) return;
    final gen = _generation;
    try {
      final status = await api.status();
      if (!ref.mounted || gen != _generation) return;
      _missed.clear();
      state = state.copyWith(
        status: status,
        silent: false,
        clearReadError: true,
        clearActionError: status.busy != state.status.busy,
      );
      if (status.hasFrame && status.frameSeq != state.frameSeq) {
        final frame = await api.fetchFrame();
        if (!ref.mounted || gen != _generation) return;
        if (frame != null) {
          state = state.copyWith(frame: frame.bytes, frameSeq: frame.seq);
        }
      }
    } catch (e) {
      if (!ref.mounted || gen != _generation) return;
      state = state.copyWith(
        readError: e,
        silent: _missed.missed(
          known: state.status != RotationAssistStatus.idle,
        ),
      );
    }
    _schedule();
  }

  void _schedule() {
    _timer?.cancel();
    final delay = state.silent
        ? _silentPollInterval
        : state.status.busy
        ? _pollInterval
        : _idlePollInterval;
    _timer = Timer(delay, () => unawaited(refresh()));
  }

  /// Its page opens: what was refused the last time is old news.
  void pageOpened() => state = state.copyWith(clearActionError: true);

  /// Start (or, in single mode, take one more frame of) the readout toward
  /// [positionAngleDeg]. The frame is kept: toward the same target the daemon
  /// keeps the history too, so the picture only changes when a new solve lands.
  Future<void> start({
    required double positionAngleDeg,
    double? exposureSeconds,
    String mode = RotationAssistModes.loop,
    int? binning,
  }) {
    final api = ref.read(rotationAssistApiProvider);
    if (api == null || state.busy) return Future.value();
    final started = _start(api, positionAngleDeg, exposureSeconds, mode, binning);
    _loop = mode == RotationAssistModes.loop ? started : null;
    return started;
  }

  Future<void> _start(
    RotationAssistClient api,
    double positionAngleDeg,
    double? exposureSeconds,
    String mode,
    int? binning,
  ) async {
    state = state.copyWith(busy: true, clearActionError: true);
    try {
      await api.start(
        positionAngleDeg: positionAngleDeg,
        exposureSeconds: exposureSeconds,
        mode: mode,
        binning: binning,
      );
      if (!ref.mounted) return;
      state = state.copyWith(busy: false);
      await refresh();
    } catch (e) {
      if (!ref.mounted) return;
      state = state.copyWith(busy: false, actionError: e);
    }
  }

  /// Done: the daemon stops the loop and checks the framing with one 1×1
  /// frame at the full plate-solve exposure; the status ends `confirmed`
  /// (approved) or `not_confirmed`.
  Future<void> confirm() async {
    final api = ref.read(rotationAssistApiProvider);
    if (api == null || state.busy) return;
    _loop = null; // the check stops it, and finishes on its own
    state = state.copyWith(busy: true, clearActionError: true);
    try {
      await api.confirm();
      if (!ref.mounted) return;
      state = state.copyWith(busy: false);
      await refresh();
    } catch (e) {
      if (!ref.mounted) return;
      state = state.copyWith(busy: false, actionError: e);
    }
  }

  /// Ends the loop started on this device, one still starting too, where
  /// nothing shows it any more. A loop another device runs goes on.
  Future<void> stopOwnLoop() async {
    final started = _loop;
    if (started == null) return;
    _loop = null;
    await started;
    await stop();
  }

  Future<void> stop() async {
    if (!ref.mounted) return;
    final api = ref.read(rotationAssistApiProvider);
    if (api == null || state.busy) return;
    _loop = null;
    state = state.copyWith(busy: true, clearActionError: true);
    try {
      await api.stop();
      if (!ref.mounted) return;
      state = state.copyWith(busy: false);
      await refresh();
    } catch (e) {
      if (!ref.mounted) return;
      state = state.copyWith(busy: false, actionError: e);
    }
  }
}

final rotationAssistProvider =
    NotifierProvider<RotationAssistNotifier, RotationAssistLive>(
      RotationAssistNotifier.new,
    );

/// Why what the readout said last is old; null while it is of now. Old, it gives
/// no advice, and of its commands only Stop stays.
final rotationAssistOldProvider = Provider.autoDispose<OldReading?>(
  (ref) => oldReading(
    linkUp: ref.watch(serverLinkUpProvider),
    readFailed: ref.watch(rotationAssistProvider.select((s) => s.silent)),
    waiting: false,
  ),
);

/// The planetarium `scopeBox` command for the readout's latest solve — where
/// the camera actually points and how it is turned, as a field the page draws
/// beside the planned framing box — or the `clear` command when no readout is
/// running / nothing has solved. Field size = frame pixels × solved pixel
/// scale. Pure — unit-tested.
Map<String, Object?> scopeBoxCommandFor(RotationAssistStatus status) {
  final latest = status.latest;
  if (!status.active ||
      latest == null ||
      latest.frameWidth <= 0 ||
      latest.frameHeight <= 0 ||
      latest.pixelScaleArcsec <= 0) {
    return const {'type': 'scopeBox', 'clear': true};
  }
  return {
    'type': 'scopeBox',
    'ra': latest.raDeg,
    'dec': latest.decDeg,
    'paDeg': latest.solvedPositionAngleDeg,
    'fovWDeg': latest.frameWidth * latest.pixelScaleArcsec / 3600,
    'fovHDeg': latest.frameHeight * latest.pixelScaleArcsec / 3600,
  };
}

/// What to do with the camera next, read from the delta trend. The app cannot
/// know which way "clockwise" turns the sky on this optical train (mirror
/// flips), so — like the guide-camera focus card — the advice is relative to
/// the user's last move: a move that shrank the delta is the right way, one
/// that grew it is the wrong way. Pure — unit-tested.
enum RotateAdvice {
  wait,
  onTarget,
  makeAMove,
  keepGoing,
  goBack,
  noSolve,
  confirming,
  confirmed,
  notConfirmed,
}

/// The loop exposure to suggest for a binning: a bin of b collects b² times
/// the light per pixel, so the full plate-solve exposure divided by b², never
/// under 0.2 s and never over the full exposure. Pure — unit-tested.
double suggestedLoopExposure(double fullExposureSeconds, int binning) {
  if (!(fullExposureSeconds > 0)) return 0;
  final b = binning.clamp(1, 16);
  final s = fullExposureSeconds / (b * b);
  final floor = fullExposureSeconds < 0.2 ? fullExposureSeconds : 0.2;
  return s.clamp(floor, fullExposureSeconds);
}

class RotationHint {
  final RotateAdvice advice;
  final String title;
  final String detail;
  const RotationHint(this.advice, this.title, this.detail);
}

/// A change smaller than this between two solves is solver jitter, not a move.
const double rotationMoveThresholdDeg = 0.4;

/// So many frames in a row that did not solve end the advice of the last one
/// that did (#2502). One is a turn made during the exposure.
const int rotationUnsolvedLimit = 2;

RotationHint rotationHint(RotationAssistStatus status, AppLocalizations l) {
  final latest = status.latest;
  // The Done check outranks the loop's advice: its verdict comes from the
  // full-resolution frame.
  if (status.confirming) {
    return RotationHint(
      RotateAdvice.confirming,
      l.rotateHintChecking,
      l.rotateHintCheckingDetail,
    );
  }
  if (status.state == RotationAssistStates.confirmed &&
      status.confirmation != null) {
    return RotationHint(
      RotateAdvice.confirmed,
      l.rotateHintApproved,
      l.rotateHintApprovedDetail(
        l.decimal(status.confirmation!.solvedPositionAngleDeg, 1),
        l.decimal(status.toleranceDeg, 1),
      ),
    );
  }
  if (status.state == RotationAssistStates.notConfirmed &&
      status.confirmation != null) {
    final off = status.confirmation!.deltaDeg;
    return RotationHint(
      RotateAdvice.notConfirmed,
      l.rotateHintNotQuite,
      l.rotateHintNotQuiteDetail(l.decimal(off.abs(), 1)),
    );
  }
  if (status.state == RotationAssistStates.error && status.cameraLost) {
    return RotationHint(
      RotateAdvice.noSolve,
      l.rotateHintNoCamera,
      status.error ?? l.rotateHintNoCameraDetail,
    );
  }
  if (status.state == RotationAssistStates.error) {
    return RotationHint(
      RotateAdvice.noSolve,
      l.rotateHintNoSolve,
      l.rotateHintNoSolveDetail,
    );
  }
  // The rig keeps the count after a stop, when no frame comes any more.
  if (status.active && status.consecutiveFailures >= rotationUnsolvedLimit) {
    return RotationHint(
      RotateAdvice.noSolve,
      l.rotateHintNoSolve,
      l.rotateHintUnsolvedDetail(status.consecutiveFailures),
    );
  }
  if (latest == null) {
    return RotationHint(
      RotateAdvice.wait,
      l.rotateHintSolving,
      l.rotateHintSolvingDetail,
    );
  }
  final size = '${l.decimal(latest.deltaDeg.abs(), 1)}°';
  if (status.withinTolerance || latest.deltaDeg.abs() <= status.toleranceDeg) {
    return RotationHint(
      RotateAdvice.onTarget,
      l.rotateHintOnTarget,
      l.rotateHintOnTargetDetail,
    );
  }
  // The user's last move: the newest earlier sample whose delta differs by
  // more than jitter from the latest.
  final recent = status.recent;
  RotationAssistSample? before;
  for (var i = recent.length - 1; i >= 0; i--) {
    final s = recent[i];
    if (s.seq >= latest.seq) continue;
    if ((s.deltaDeg - latest.deltaDeg).abs() >= rotationMoveThresholdDeg) {
      before = s;
      break;
    }
  }
  if (before == null) {
    return RotationHint(
      RotateAdvice.makeAMove,
      l.rotateHintMove,
      l.rotateHintMoveDetail(size),
    );
  }
  // A sign flip means the turn went PAST the target: the remaining delta is
  // smaller, but the way back is the other way.
  final passed = (latest.deltaDeg > 0) != (before.deltaDeg > 0);
  if (passed) {
    return RotationHint(
      RotateAdvice.goBack,
      l.rotateHintBack,
      l.rotateHintPastDetail(size),
    );
  }
  if (latest.deltaDeg.abs() < before.deltaDeg.abs()) {
    return RotationHint(
      RotateAdvice.keepGoing,
      l.rotateHintKeep,
      l.rotateHintKeepDetail(size),
    );
  }
  return RotationHint(
    RotateAdvice.goBack,
    l.rotateHintBack,
    l.rotateHintWrongWayDetail(size),
  );
}
