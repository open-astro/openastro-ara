import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/l10n.dart';
import '../../models/guider_calibration_view.dart';
import '../../models/guider_live.dart';
import '../../models/server.dart';
import '../../services/guider_live_api.dart';
import '../../util/friendly_error.dart';
import '../equipment/live_reading.dart';
import '../equipment/missed_reads.dart';
import '../saved_server_state.dart';
import '../ws/ws_providers.dart' show serverLinkUpProvider;
import 'guider_state.dart';

/// Builds a [GuiderLiveClient] for a server. Overridable in tests.
final guiderLiveApiFactoryProvider =
    Provider<GuiderLiveClient Function(AraServer)>((ref) => GuiderLiveApi.new);

/// [GuiderLiveClient] bound to the active server, or null when none.
final guiderLiveApiProvider = Provider<GuiderLiveClient?>((ref) {
  final server = ref.watch(activeServerProvider);
  if (server == null) return null;
  final api = ref.watch(guiderLiveApiFactoryProvider)(server);
  ref.onDispose(api.close);
  return api;
});

/// What the guide-camera panel shows: the daemon's view, the latest picture,
/// an in-flight action, and the last error.
class GuiderLiveState {
  final GuiderLive live;
  final Uint8List? frame;
  final GuiderCalibrationView calibration;
  final bool busy;

  /// The last status check failed. The next good one clears it.
  final Object? readError;

  /// The status checks failed too often: [live] is old.
  final bool silent;

  /// A button of the guide camera did not get through. It stays until the next
  /// command, or until the guider begins to guide: the checks go on by
  /// themselves and say nothing about it (#2491).
  final Object? actionError;

  Object? get error => actionError ?? readError;

  /// [error] came from Find star: it reads as "Couldn't find a star: …".
  final bool findStarFailed;
  const GuiderLiveState({
    this.live = GuiderLive.disconnected,
    this.frame,
    this.calibration = GuiderCalibrationView.disconnected,
    this.busy = false,
    this.readError,
    this.silent = false,
    this.actionError,
    this.findStarFailed = false,
  });

  GuiderLiveState copyWith({
    GuiderLive? live,
    Uint8List? frame,
    GuiderCalibrationView? calibration,
    bool? busy,
    Object? readError,
    bool? silent,
    bool clearReadError = false,
    Object? actionError,
    bool findStarFailed = false,
    bool clearActionError = false,
    bool clearFrame = false,
  }) => GuiderLiveState(
    live: live ?? this.live,
    frame: clearFrame ? null : (frame ?? this.frame),
    calibration: calibration ?? this.calibration,
    busy: busy ?? this.busy,
    readError: clearReadError ? null : (readError ?? this.readError),
    silent: silent ?? this.silent,
    actionError: clearActionError ? null : (actionError ?? this.actionError),
    findStarFailed: clearActionError ? false : (actionError != null ? findStarFailed : this.findStarFailed),
  );
}

/// [s]'s failure in words (#1699); null without one.
String? guiderLiveFailure(AppLocalizations l, GuiderLiveState s) {
  final error = s.error;
  if (error == null) return null;
  final why = failureReason(l, error);
  return s.findStarFailed ? l.guideFindStarFailed(why) : why;
}

/// Polls the live view and its picture about once a second while the panel is
/// open (autoDispose: closing the panel stops the polling), and runs the
/// loop / stop / select / deselect actions, re-reading right after each.
class GuiderLiveNotifier extends Notifier<GuiderLiveState> {
  Timer? _timer;
  int _generation = 0;
  final _missed = MissedReads();
  static const pollInterval = Duration(milliseconds: 1000);
  static const idlePollInterval = Duration(seconds: 3);

  @override
  GuiderLiveState build() {
    _generation++;
    _timer?.cancel();
    _timer = null;
    _missed.clear();
    ref.onDispose(() => _timer?.cancel());
    final api = ref.watch(guiderLiveApiProvider);
    if (api == null) return const GuiderLiveState();
    Future<void>.microtask(refresh);
    return const GuiderLiveState();
  }

  Future<void> refresh() async {
    final api = ref.read(guiderLiveApiProvider);
    if (api == null) return;
    // The newest read alone counts: an action's own can overlap the timer's.
    final gen = ++_generation;
    try {
      final live = await api.getLive();
      if (!ref.mounted || gen != _generation) return;
      Uint8List? frame;
      if (live.hasFrame) {
        frame = await api.getFrame();
        if (!ref.mounted || gen != _generation) return;
      }
      // The calibration column is secondary: a failed read keeps the last
      // one rather than throwing away this poll's picture and state.
      GuiderCalibrationView? calibration;
      try {
        calibration = await api.getCalibration();
      } catch (_) {
        calibration = null;
      }
      if (!ref.mounted || gen != _generation) return;
      _missed.clear();
      state = state.copyWith(
        silent: false,
        live: live,
        frame: frame,
        calibration: calibration,
        clearFrame: !live.hasFrame && frame == null,
        clearReadError: true,
        // Not by any other change: Find star starts the loop itself.
        clearActionError: live.isGuidingNow && !state.live.isGuidingNow,
      );
    } catch (e) {
      if (!ref.mounted || gen != _generation) return;
      state = state.copyWith(
        readError: e,
        silent: _missed.missed(known: state.live.connected),
      );
    }
    _schedule();
  }

  void _schedule() {
    _timer?.cancel();
    final delay = state.live.isActive ? pollInterval : idlePollInterval;
    _timer = Timer(delay, () => unawaited(refresh()));
  }

  // An action's re-read can overlap a timer-driven refresh(): the older one
  // ends there, so exactly one poll chain survives.
  Future<void> _act(
    Future<void> Function(GuiderLiveClient api) op, {
    bool findingStar = false,
  }) async {
    final api = ref.read(guiderLiveApiProvider);
    if (api == null || state.busy) return;
    state = state.copyWith(busy: true, clearActionError: true);
    try {
      await op(api);
      if (!ref.mounted) return;
      state = state.copyWith(busy: false);
      await refresh();
    } catch (e) {
      if (!ref.mounted) return;
      state = state.copyWith(
        busy: false,
        actionError: e,
        findStarFailed: findingStar,
      );
    }
  }

  Future<void> loop() => _loopAct((api) => api.loop());
  Future<void> stop() => _loopAct((api) => api.stop());

  /// The guider's status is read at once too: Simple shows the loop and its
  /// Stop from it, and its own poll of an idle guider comes every 10 s.
  Future<void> _loopAct(Future<void> Function(GuiderLiveClient api) op) async {
    await _act(op);
    if (!ref.mounted) return;
    // The client itself, so that a read under way does not swallow this one.
    await ref
        .read(guiderStatusProvider.notifier)
        .refresh(ref.read(guiderApiProvider));
  }

  /// Guide on the locked star (or the guider's own pick) — through the
  /// guider's start, the same as the strip's Guide button.
  Future<void> guide() =>
      _act((_) => ref.read(guiderStatusProvider.notifier).startGuiding());
  Future<void> selectStar(double x, double y) =>
      _act((api) => api.selectStar(x, y));

  /// Guiding Assistant's Find star: loop if the guider is not, wait for a
  /// picture, then let the guider pick its best star (the daemon's find_star).
  Future<void> findStar() => _act((api) async {
    if (!state.live.isLooping) await api.loop();
    // The guider has no image until its first exposure ends; find_star refuses
    // before that. shortcut: waits at most ~15 s, then lets the guider say why.
    for (var i = 0; i < 15 && await api.getFrame() == null; i++) {
      await Future<void>.delayed(const Duration(seconds: 1));
    }
    await api.findStar();
  }, findingStar: true);

  Future<void> deselectStar() => _act((api) => api.deselectStar());
  Future<void> clearCalibration() => _act((api) => api.clearCalibration());
}

final guiderLiveProvider =
    NotifierProvider.autoDispose<GuiderLiveNotifier, GuiderLiveState>(
      GuiderLiveNotifier.new,
    );

/// Why the guide camera's picture and what the guider said are old; null while
/// they are of now. Old, they offer no command but Stop.
final guiderLiveOldProvider = Provider.autoDispose<OldReading?>(
  (ref) => oldReading(
    linkUp: ref.watch(serverLinkUpProvider),
    readFailed: ref.watch(guiderLiveProvider.select((s) => s.silent)),
    waiting: false,
  ),
);
