import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../models/guiding_tune.dart';
import '../../models/server.dart';
import '../../services/guiding_tune_api.dart';
import '../saved_server_state.dart';
import '../stop_state.dart';
import 'guiding_assistant_state.dart';

/// Builds a [GuidingTuneClient] for a server. Overridable in tests.
final guidingTuneApiFactoryProvider =
    Provider<GuidingTuneClient Function(AraServer)>(
      (ref) => GuidingTuneApi.new,
    );

final guidingTuneApiProvider = Provider<GuidingTuneClient?>((ref) {
  final server = ref.watch(activeServerProvider);
  if (server == null) return null;
  final api = ref.watch(guidingTuneApiFactoryProvider)(server);
  ref.onDispose(api.close);
  return api;
});

/// What the Guiding step's card shows: the daemon's view, an action in flight
/// and the last error.
class GuidingTuneState {
  final GuidingTune tune;
  final bool loaded;
  final bool busy;

  /// The last status check failed. The next good one clears it.
  final Object? readError;

  /// Start or Undo did not get through. It stays until the next command, or
  /// until the step has started or ended since: the checks go on by themselves
  /// and say nothing about it (#2491).
  final Object? actionError;

  Object? get error => actionError ?? readError;

  const GuidingTuneState({
    this.tune = GuidingTune.empty,
    this.loaded = false,
    this.busy = false,
    this.readError,
    this.actionError,
  });

  GuidingTuneState copyWith({
    GuidingTune? tune,
    bool? loaded,
    bool? busy,
    Object? readError,
    bool clearReadError = false,
    Object? actionError,
    bool clearActionError = false,
  }) => GuidingTuneState(
    tune: tune ?? this.tune,
    loaded: loaded ?? this.loaded,
    busy: busy ?? this.busy,
    readError: clearReadError ? null : (readError ?? this.readError),
    actionError: clearActionError ? null : (actionError ?? this.actionError),
  );
}

/// Polls the step every second while a part runs and every 10 s otherwise
/// (autoDispose: leaving the card stops it), and runs Start / Stop / Undo,
/// re-reading after each.
class GuidingTuneNotifier extends Notifier<GuidingTuneState> {
  Timer? _timer;
  int _generation = 0;
  static const runningPollInterval = Duration(seconds: 1);
  static const idlePollInterval = Duration(seconds: 10);

  @override
  GuidingTuneState build() {
    _generation++;
    _timer?.cancel();
    _timer = null;
    ref.onDispose(() => _timer?.cancel());
    final api = ref.watch(guidingTuneApiProvider);
    if (api == null) return const GuidingTuneState();
    Future<void>.microtask(refresh);
    return const GuidingTuneState();
  }

  Future<void> refresh() async {
    final api = ref.read(guidingTuneApiProvider);
    if (api == null) return;
    final gen = _generation;
    try {
      final tune = await api.get();
      if (!ref.mounted || gen != _generation) return;
      state = state.copyWith(
        tune: tune,
        loaded: true,
        clearReadError: true,
        clearActionError: tune.isRunning != state.tune.isRunning,
      );
    } catch (e) {
      if (!ref.mounted || gen != _generation) return;
      state = state.copyWith(loaded: true, readError: e);
    }
    _schedule();
  }

  void _schedule() {
    _timer?.cancel();
    _timer = Timer(
      state.tune.isRunning ? runningPollInterval : idlePollInterval,
      () => unawaited(refresh()),
    );
  }

  Future<void> _act(Future<void> Function(GuidingTuneClient api) op) async {
    final api = ref.read(guidingTuneApiProvider);
    if (api == null || state.busy) return;
    _generation++;
    _timer?.cancel();
    state = state.copyWith(busy: true, clearActionError: true);
    try {
      await op(api);
      if (!ref.mounted) return;
      state = state.copyWith(busy: false);
      await refresh();
    } catch (e) {
      if (!ref.mounted) return;
      state = state.copyWith(busy: false, actionError: e);
      _schedule();
    }
  }

  /// Start the step. Call only after the person pressed "Move the mount".
  /// [assistant]: auto, always (Run assistant) or skip (Calibrate again).
  Future<void> start({String assistant = 'auto'}) => _act((api) async {
    ref.read(guidingAssistantAppliedProvider.notifier).clear();
    final tune = await api.start(assistant: assistant);
    if (ref.mounted) state = state.copyWith(tune: tune);
  });

  /// Waits for no other command: the mount may be moving.
  Future<void> stop() async {
    await ref.read(stopProvider.notifier).guidingStep();
    if (ref.mounted) await refresh();
  }

  /// Put back the guider settings the last run applied on its own.
  Future<void> undo() => _act((api) async {
    final tune = await api.undo();
    if (ref.mounted) state = state.copyWith(tune: tune);
  });
}

final guidingTuneProvider =
    NotifierProvider.autoDispose<GuidingTuneNotifier, GuidingTuneState>(
      GuidingTuneNotifier.new,
    );
