import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../models/guide_darks.dart';
import '../../models/server.dart';
import '../../services/guide_darks_api.dart';
import '../saved_server_state.dart';
import '../ws/ws_providers.dart';

/// Builds a [GuideDarksClient] for a server. Overridable in tests.
final guideDarksApiFactoryProvider =
    Provider<GuideDarksClient Function(AraServer)>((ref) => GuideDarksApi.new);

final guideDarksApiProvider = Provider<GuideDarksClient?>((ref) {
  final server = ref.watch(activeServerProvider);
  if (server == null) return null;
  final api = ref.watch(guideDarksApiFactoryProvider)(server);
  ref.onDispose(api.close);
  return api;
});

/// What the guide darks views show: the daemon's view, an action in flight
/// and what went wrong.
class GuideDarksState {
  final GuideDarks darks;
  final bool loaded;
  final bool busy;

  /// The last read failed. The next good one clears it.
  final Object? readError;

  /// Build, Continue or Stop did not get through. It stays until the next of
  /// them, or until the build is somewhere else ([_sameStage]): the reads go on
  /// every second and say nothing about it.
  final Object? actionError;

  Object? get error => actionError ?? readError;

  /// Stop was pressed and the build still runs.
  final bool stopAsked;

  /// How the build stops ([GuideDarks.stopping]), from the press on; null when
  /// it goes on.
  String? get stopping => darks.stopping ?? (stopAsked ? 'soon' : null);

  /// A server from before guide darks: only the guider's own dark library
  /// build is there.
  bool get unsupported =>
      readError is GuideDarksUnsupported || actionError is GuideDarksUnsupported;

  const GuideDarksState({
    this.darks = GuideDarks.empty,
    this.loaded = false,
    this.busy = false,
    this.readError,
    this.actionError,
    this.stopAsked = false,
  });

  GuideDarksState copyWith({
    GuideDarks? darks,
    bool? loaded,
    bool? busy,
    Object? readError,
    bool clearReadError = false,
    Object? actionError,
    bool clearActionError = false,
    bool? stopAsked,
  }) => GuideDarksState(
    darks: darks ?? this.darks,
    loaded: loaded ?? this.loaded,
    busy: busy ?? this.busy,
    readError: clearReadError ? null : (readError ?? this.readError),
    actionError: clearActionError ? null : (actionError ?? this.actionError),
    stopAsked: stopAsked ?? this.stopAsked,
  );
}

/// Polls guide darks every second while a build runs or waits for the cap,
/// every 30 s otherwise, and runs Build / Continue / Stop, re-reading after
/// each.
class GuideDarksNotifier extends Notifier<GuideDarksState> {
  Timer? _timer;
  int _generation = 0;
  static const activePollInterval = Duration(seconds: 1);
  static const idlePollInterval = Duration(seconds: 30);

  @override
  GuideDarksState build() {
    _generation++;
    _timer?.cancel();
    _timer = null;
    ref.onDispose(() => _timer?.cancel());
    final api = ref.watch(guideDarksApiProvider);
    if (api == null) return const GuideDarksState();
    // #2502 — a build can have begun or ended while the link was down.
    ref.listen(serverLinkUpProvider, (wasUp, up) {
      if (up && wasUp == false) unawaited(refresh());
    });
    Future<void>.microtask(refresh);
    return const GuideDarksState();
  }

  static bool _sameStage(GuideDarks a, GuideDarks b) =>
      a.isRunning == b.isRunning && a.waitingForCap == b.waitingForCap;

  /// The build is opened: what went wrong the last time is old news.
  Future<void> open() {
    state = state.copyWith(clearActionError: true);
    return refresh();
  }

  Future<void> refresh() async {
    final api = ref.read(guideDarksApiProvider);
    if (api == null) return;
    final gen = ++_generation; // only the last one asked for may answer
    try {
      final darks = await api.get();
      if (!ref.mounted || gen != _generation) return;
      state = state.copyWith(
        darks: darks,
        loaded: true,
        clearReadError: true,
        clearActionError: !_sameStage(darks, state.darks),
        stopAsked: state.stopAsked && darks.isRunning,
      );
    } catch (e) {
      if (!ref.mounted || gen != _generation) return;
      state = state.copyWith(loaded: true, readError: e);
    }
    _schedule();
  }

  void _schedule() {
    _timer?.cancel();
    final d = state.darks;
    _timer = Timer(
      d.isRunning || d.waitingForCap ? activePollInterval : idlePollInterval,
      () => unawaited(refresh()),
    );
  }

  Future<void> _act(
    Future<GuideDarks?> Function(GuideDarksClient api) op,
  ) async {
    final api = ref.read(guideDarksApiProvider);
    if (api == null || state.busy) return;
    _generation++;
    _timer?.cancel();
    state = state.copyWith(busy: true, clearActionError: true);
    try {
      final darks = await op(api);
      if (!ref.mounted) return;
      state = state.copyWith(busy: false, darks: darks);
      await refresh();
    } catch (e) {
      if (!ref.mounted) return;
      state = state.copyWith(busy: false, actionError: e);
      _schedule();
    }
  }

  Future<void> startBuild([GuideDarksChoice? choice]) =>
      _act((api) => api.build(choice));

  Future<void> continueBuild() => _act((api) => api.continueBuild());

  /// Stop the build. The page says so at once and goes on reading: a guider
  /// that finishes its frames first takes a while to stop.
  Future<void> stop() async {
    final api = ref.read(guideDarksApiProvider);
    if (api == null || state.busy || state.stopAsked) return;
    state = state.copyWith(stopAsked: true, clearActionError: true);
    try {
      await api.stop();
    } on DioException catch (e) {
      if (!ref.mounted) return;
      // An older server answers only once the build has ended: it did get the
      // stop, and the next reads tell the rest.
      if (e.type != DioExceptionType.receiveTimeout) {
        state = state.copyWith(stopAsked: false, actionError: e);
        return;
      }
    } catch (e) {
      if (!ref.mounted) return;
      state = state.copyWith(stopAsked: false, actionError: e);
      return;
    }
    if (!ref.mounted) return;
    // A read from before the stop must not come after this one.
    _generation++;
    await refresh();
  }
}

final guideDarksProvider =
    NotifierProvider.autoDispose<GuideDarksNotifier, GuideDarksState>(
      GuideDarksNotifier.new,
    );
