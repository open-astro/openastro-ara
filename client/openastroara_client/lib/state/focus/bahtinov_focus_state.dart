import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../models/bahtinov_focus.dart';
import '../../models/equipment_device_status.dart';
import '../../models/server.dart';
import '../../services/bahtinov_focus_api.dart';
import '../equipment/focuser_state.dart';
import '../saved_server_state.dart';
import 'autofocus_live_state.dart';

/// How the main telescope is focused on Setup → Smart Focus (#1299).
enum MainFocusMethod { autofocus, bahtinov }

/// The user's pick for this app session; null until they pick, when the card
/// follows the rig: autofocus with a focuser connected, Bahtinov without.
class MainFocusMethodNotifier extends Notifier<MainFocusMethod?> {
  @override
  MainFocusMethod? build() => null;

  void pick(MainFocusMethod method) => state = method;
}

final mainFocusMethodProvider =
    NotifierProvider<MainFocusMethodNotifier, MainFocusMethod?>(MainFocusMethodNotifier.new);

/// What the Bahtinov card renders: the readout's status, the latest frame, a
/// start/stop in flight, the last request error, and whether the user has
/// confirmed the mask is off since the last start.
class BahtinovFocusLive {
  final BahtinovFocusStatus status;
  final Uint8List? frame;
  final int frameSeq;
  /// The fitted lines for [frame] — the overlay of the sample the frame
  /// belongs to, null when it is a whole frame (nothing measured).
  final BahtinovOverlay? overlay;
  final bool busy;

  /// The last status check failed. The next good one clears it.
  final Object? readError;

  /// Start, Stop or a picked star did not get through. It stays until the next
  /// command, or until the readout has started or ended since: the checks go on
  /// by themselves and say nothing about it (#2491).
  final Object? actionError;

  Object? get error => actionError ?? readError;

  final bool finished;

  const BahtinovFocusLive({
    this.status = BahtinovFocusStatus.idle,
    this.frame,
    this.frameSeq = 0,
    this.overlay,
    this.busy = false,
    this.readError,
    this.actionError,
    this.finished = false,
  });

  static const idle = BahtinovFocusLive();

  BahtinovFocusLive copyWith({
    BahtinovFocusStatus? status,
    Uint8List? frame,
    int? frameSeq,
    BahtinovOverlay? overlay,
    bool? busy,
    Object? readError,
    bool clearReadError = false,
    Object? actionError,
    bool? finished,
    bool clearActionError = false,
    bool clearFrame = false,
  }) =>
      BahtinovFocusLive(
        status: status ?? this.status,
        frame: clearFrame ? null : (frame ?? this.frame),
        frameSeq: clearFrame ? 0 : (frameSeq ?? this.frameSeq),
        overlay: clearFrame ? null : (overlay ?? this.overlay),
        busy: busy ?? this.busy,
        readError: clearReadError ? null : (readError ?? this.readError),
        actionError: clearActionError ? null : (actionError ?? this.actionError),
        finished: finished ?? this.finished,
      );
}

/// Builds a [BahtinovFocusClient] for a server. Overridable in tests.
final bahtinovFocusApiFactoryProvider =
    Provider<BahtinovFocusClient Function(AraServer)>((ref) => BahtinovFocusApi.new);

/// Client bound to the active server, or null when none.
final bahtinovFocusApiProvider = Provider<BahtinovFocusClient?>((ref) {
  final server = ref.watch(activeServerProvider);
  if (server == null) return null;
  final api = ref.watch(bahtinovFocusApiFactoryProvider)(server);
  ref.onDispose(api.close);
  return api;
});

/// Drives the Bahtinov readout the way [GuideFocusNotifier] drives the guide
/// loop: POST start, poll status + frame on a short timer while active, POST
/// stop. The status is re-read once on build so a readout left running by
/// another client shows up. NOT autoDispose — a stopped readout's last frame
/// stays visible.
class BahtinovFocusNotifier extends Notifier<BahtinovFocusLive> {
  Timer? _timer;
  int _generation = 0;
  int _consecutiveErrors = 0;
  static const _pollInterval = Duration(milliseconds: 500);
  static const _idlePollInterval = Duration(seconds: 5);

  @override
  BahtinovFocusLive build() {
    _generation++;
    _timer?.cancel();
    _timer = null;
    ref.onDispose(() => _timer?.cancel());
    final api = ref.watch(bahtinovFocusApiProvider);
    if (api == null) return BahtinovFocusLive.idle;
    Future<void>.microtask(refresh);
    return BahtinovFocusLive.idle;
  }

  Future<void> refresh() async {
    final api = ref.read(bahtinovFocusApiProvider);
    if (api == null) return;
    final gen = _generation;
    try {
      final status = await api.status();
      if (!ref.mounted || gen != _generation) return;
      _consecutiveErrors = 0;
      state = state.copyWith(
        status: status,
        clearReadError: true,
        clearActionError: status.active != state.status.active,
      );
      // Against the frame's own sample, not the latest one: a sample whose
      // picture failed to render would otherwise re-fetch the same old frame
      // on every poll until a render succeeded.
      if (status.hasFrame && status.frameSeq != state.frameSeq) {
        final frame = await api.fetchFrame();
        if (!ref.mounted || gen != _generation) return;
        if (frame != null) {
          // The lines belong to one sample: draw them only over that sample's
          // crop. A frame that raced ahead of the status shows bare until the
          // next poll brings its sample.
          final latest = status.latest;
          state = BahtinovFocusLive(
            status: state.status,
            frame: frame.bytes,
            frameSeq: frame.seq,
            overlay: latest != null && latest.seq == frame.seq ? latest.overlay : null,
            busy: state.busy,
            readError: state.readError,
            actionError: state.actionError,
            finished: state.finished,
          );
        }
      }
    } catch (e) {
      if (!ref.mounted || gen != _generation) return;
      _consecutiveErrors++;
      state = state.copyWith(readError: e);
    }
    _schedule();
  }

  void _schedule() {
    _timer?.cancel();
    final base = state.status.active ? _pollInterval : _idlePollInterval;
    final delay = _consecutiveErrors == 0
        ? base
        : Duration(milliseconds: (base.inMilliseconds * (1 << _consecutiveErrors.clamp(1, 4))).clamp(500, 5000));
    _timer = Timer(delay, () => unawaited(refresh()));
  }

  /// Its page opens: what was refused the last time is old news.
  void pageOpened() => state = state.copyWith(clearActionError: true);

  /// [exposureSec] null: the readout runs at the profile's autofocus exposure.
  Future<void> start({double? exposureSec}) async {
    final api = ref.read(bahtinovFocusApiProvider);
    if (api == null || state.busy) return;
    // A Bahtinov session keeps the card on Bahtinov after it stops, so the
    // result (and the mask-off confirmation) stays in view even with a
    // focuser connected, where the card would otherwise default to autofocus.
    ref.read(mainFocusMethodProvider.notifier).pick(MainFocusMethod.bahtinov);
    state = state.copyWith(busy: true, finished: false, clearActionError: true, clearFrame: true);
    try {
      await api.start(exposureSec: exposureSec);
      if (!ref.mounted) return;
      _consecutiveErrors = 0;
      state = state.copyWith(busy: false);
      await refresh();
    } catch (e) {
      if (!ref.mounted) return;
      state = state.copyWith(busy: false, actionError: e);
    }
  }

  Future<void> stop() async {
    final api = ref.read(bahtinovFocusApiProvider);
    if (api == null || state.busy) return;
    state = state.copyWith(busy: true, clearActionError: true);
    _timer?.cancel();
    try {
      await api.stop();
    } catch (e) {
      if (!ref.mounted) return;
      state = state.copyWith(actionError: e);
    }
    if (!ref.mounted) return;
    state = state.copyWith(busy: false);
    await refresh();
  }

  /// The user tapped a star on the picture: lock the readout on it. The next
  /// poll brings the crop around it.
  Future<void> pick(int x, int y) async {
    final api = ref.read(bahtinovFocusApiProvider);
    if (api == null) return;
    try {
      await api.pick(x: x, y: y);
      if (!ref.mounted) return;
      state = state.copyWith(clearActionError: true);
      await refresh();
    } catch (e) {
      if (!ref.mounted) return;
      state = state.copyWith(actionError: e);
    }
  }

  /// Back to the whole frame and the brightest star.
  Future<void> clearPick() async {
    final api = ref.read(bahtinovFocusApiProvider);
    if (api == null) return;
    try {
      await api.clearPick();
      if (!ref.mounted) return;
      state = state.copyWith(clearActionError: true);
      await refresh();
    } catch (e) {
      if (!ref.mounted) return;
      state = state.copyWith(actionError: e);
    }
  }

  /// The user confirmed the mask is off: stop the readout if it still runs,
  /// and count the main telescope as focused when the steadied reading (the
  /// median of the last measured frames, as the headline shows) sat inside the
  /// focus zone.
  Future<void> finish() async {
    // The last MEASURED frames decide: by the time the user presses Finish the
    // mask may already be off, and those frames show no spikes. The median, not
    // the last frame alone, so one seeing-jittered frame neither grants nor
    // denies focus.
    final focused = state.status.lastSteady?.withinZone == true;
    if (state.status.active) {
      await stop();
      if (!ref.mounted) return;
    }
    if (focused) {
      ref.read(autofocusLiveProvider.notifier).markFocusedManually();
    }
    state = state.copyWith(finished: true);
  }
}

final bahtinovFocusProvider =
    NotifierProvider<BahtinovFocusNotifier, BahtinovFocusLive>(BahtinovFocusNotifier.new);

/// The method both presentations show for the main telescope: a readout
/// already running shows itself (another client, a reconnect), else the
/// user's pick, else autofocus with a focuser to drive and the mask without.
final effectiveFocusMethodProvider = Provider<MainFocusMethod>((ref) {
  if (ref.watch(bahtinovFocusProvider.select((s) => s.status.active))) return MainFocusMethod.bahtinov;
  final connected = ref.watch(
    focuserProvider.select((f) => f.asData?.value?.connectionState == EquipmentConnectionState.connected),
  );
  return ref.watch(mainFocusMethodProvider) ?? (connected ? MainFocusMethod.autofocus : MainFocusMethod.bahtinov);
});
