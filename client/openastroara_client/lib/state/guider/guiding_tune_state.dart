import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../models/guiding_tune.dart';
import '../../models/server.dart';
import '../../services/guiding_tune_api.dart';
import '../saved_server_state.dart';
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
  final Object? error;
  const GuidingTuneState({
    this.tune = GuidingTune.empty,
    this.loaded = false,
    this.busy = false,
    this.error,
  });

  GuidingTuneState copyWith({
    GuidingTune? tune,
    bool? loaded,
    bool? busy,
    Object? error,
    bool clearError = false,
  }) => GuidingTuneState(
    tune: tune ?? this.tune,
    loaded: loaded ?? this.loaded,
    busy: busy ?? this.busy,
    error: clearError ? null : (error ?? this.error),
  );
}

/// Polls the step every second while a part runs and every 10 s otherwise
/// (autoDispose: leaving the card stops it), and runs Start / Stop / Apply /
/// Not now, re-reading after each.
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
      state = state.copyWith(tune: tune, loaded: true, clearError: true);
    } catch (e) {
      if (!ref.mounted || gen != _generation) return;
      state = state.copyWith(loaded: true, error: e);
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
    state = state.copyWith(busy: true, clearError: true);
    try {
      await op(api);
      if (!ref.mounted) return;
      state = state.copyWith(busy: false);
      await refresh();
    } catch (e) {
      if (!ref.mounted) return;
      state = state.copyWith(busy: false, error: e);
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

  Future<void> stop() => _act((api) => api.stop());

  /// Apply the ticked suggestions (the assistant's Apply and its write-back,
  /// #1448), then close the step.
  Future<void> apply(List<String> which) => _act((api) async {
    final assistant = ref.read(guidingAssistantApiProvider);
    if (assistant != null && which.isNotEmpty) {
      final marks = ref.read(guidingAssistantAppliedProvider.notifier);
      final server = ref.read(activeServerProvider);
      marks.set(await assistant.apply(which), writtenTo: server);
    }
    await api.finish();
  });

  /// Not now: keep the settings, close the step.
  Future<void> notNow() => _act((api) => api.finish());
}

final guidingTuneProvider =
    NotifierProvider.autoDispose<GuidingTuneNotifier, GuidingTuneState>(
      GuidingTuneNotifier.new,
    );
