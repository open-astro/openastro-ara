import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../models/autofocus_run.dart';
import '../../models/collimation_verdict.dart';
import '../../models/ws_event.dart';
import '../equipment/focuser_state.dart';
import '../ws/ws_providers.dart';

/// `autofocus.*` WS event tokens (mirror `WsEventCatalog` on the server).
abstract final class AutofocusWsEvents {
  static const started = 'autofocus.started';
  static const shotComplete = 'autofocus.shot_complete';
  static const fallbackClassic = 'autofocus.fallback_classic';
  static const stepComplete = 'autofocus.step_complete';
  static const curveFit = 'autofocus.curve_fit';
  static const completed = 'autofocus.completed';
  static const failed = 'autofocus.failed';
  static const collimationVerdict = 'autofocus.collimation_verdict';

  static bool isAutofocus(String type) => type.startsWith('autofocus.');
}

/// What the Smart Focus pane's main-telescope card renders: the daemon's run
/// record, the rendered frame that goes with it, and the client-side bits
/// (a start/cancel in flight, the last request error).
class AutofocusLive {
  final AutofocusRun run;
  final Uint8List? frame;
  final int frameSeq;
  final bool busy;

  /// The last status check failed. The next good one clears it.
  final Object? readError;

  /// Start or Cancel did not get through. It stays until the next command, or
  /// until a run has started or ended since: the checks go on by themselves and
  /// say nothing about it (#2491).
  final Object? actionError;

  Object? get error => actionError ?? readError;

  /// True once a run has completed in this app session — the OAG gate for the
  /// guide-camera card. A failed/cancelled run does not count.
  final bool focusedThisSession;

  /// True after the first run snapshot of this session has been applied.
  final bool hydrated;

  /// The user marked the scope in focus ([AutofocusLiveNotifier.markFocusedManually])
  /// since the latest run began: a failed run no longer clears Simple Mode's
  /// Focus tick (#1911).
  final bool manualMarkSinceRun;

  /// When the first snapshot showed an already-complete run, its start time:
  /// that run is from an earlier app session and never sets
  /// [focusedThisSession]. Ara keeps its last run until it restarts.
  final DateTime? staleRunStartedUtc;

  /// §59.10 / #1139 — the collimation verdict the last sweep produced, if any
  /// (obstructed scopes only; cleared when a new run starts). Live-only: the
  /// daemon broadcasts it, it is not part of the run record.
  final CollimationVerdict? collimation;

  const AutofocusLive({
    this.run = AutofocusRun.idle,
    this.frame,
    this.frameSeq = 0,
    this.busy = false,
    this.readError,
    this.actionError,
    this.focusedThisSession = false,
    this.hydrated = false,
    this.manualMarkSinceRun = false,
    this.staleRunStartedUtc,
    this.collimation,
  });

  static const idle = AutofocusLive();

  AutofocusLive copyWith({
    AutofocusRun? run,
    Uint8List? frame,
    int? frameSeq,
    bool? busy,
    Object? readError,
    bool clearReadError = false,
    Object? actionError,
    bool clearActionError = false,
    bool clearFrame = false,
    bool? focusedThisSession,
    bool? hydrated,
    bool? manualMarkSinceRun,
    DateTime? staleRunStartedUtc,
    CollimationVerdict? collimation,
    bool clearCollimation = false,
  }) => AutofocusLive(
    run: run ?? this.run,
    frame: clearFrame ? null : (frame ?? this.frame),
    frameSeq: clearFrame ? 0 : (frameSeq ?? this.frameSeq),
    busy: busy ?? this.busy,
    readError: clearReadError ? null : (readError ?? this.readError),
    actionError: clearActionError ? null : (actionError ?? this.actionError),
    focusedThisSession: focusedThisSession ?? this.focusedThisSession,
    hydrated: hydrated ?? this.hydrated,
    manualMarkSinceRun: manualMarkSinceRun ?? this.manualMarkSinceRun,
    staleRunStartedUtc: staleRunStartedUtc ?? this.staleRunStartedUtc,
    collimation: clearCollimation ? null : (collimation ?? this.collimation),
  );
}

/// Pure: fold a run snapshot into the live view (frame handled separately).
/// A run counts toward [AutofocusLive.focusedThisSession] only if it was not
/// already complete on this session's first snapshot. Exposed for unit tests.
AutofocusLive applyRunSnapshot(AutofocusLive current, AutofocusRun run) {
  final staleFromEarlierSession = current.hydrated
      ? current.staleRunStartedUtc != null && _runIdentity(run) == current.staleRunStartedUtc
      : run.isComplete;
  return current.copyWith(
    run: run,
    focusedThisSession: current.focusedThisSession || (run.isComplete && !staleFromEarlierSession),
    hydrated: true,
    // A new run (another start time) ends the manual mark of the one before;
    // the first snapshot only learns which run is the latest.
    manualMarkSinceRun:
        current.manualMarkSinceRun &&
        (!current.hydrated || _runIdentity(run) == _runIdentity(current.run)),
    staleRunStartedUtc: !current.hydrated && run.isComplete ? _runIdentity(run) : null,
    // A new run drops the previous run's picture until its own arrives.
    clearFrame: run.isRunning && !run.hasFrame,
  );
}

/// A run's identity across snapshots: its start time (a run with none, which
/// Ara does not send for a finished run, still matches itself).
DateTime _runIdentity(AutofocusRun run) => run.startedUtc ?? run.completedUtc ?? DateTime.utc(0);

/// Drives the main-telescope card. The daemon's record is the source of truth:
/// every `autofocus.*` event is a change notification that triggers a REST
/// re-read (plus a 2 s poll while a run is in progress, in case the stream
/// skipped), and the frame is fetched whenever its sequence moves. NOT
/// autoDispose — a finished run stays visible when the user comes back.
class AutofocusLiveNotifier extends Notifier<AutofocusLive> {
  Timer? _poll;
  Timer? _debounce;
  bool _refreshing = false;
  int _generation = 0;
  static const _pollInterval = Duration(seconds: 2);
  static const _debounceDelay = Duration(milliseconds: 150);

  @override
  AutofocusLive build() {
    _generation++;
    _poll?.cancel();
    _poll = null;
    _debounce?.cancel();
    _debounce = null;
    ref.onDispose(() {
      _poll?.cancel();
      _debounce?.cancel();
    });
    final api = ref.watch(autofocusApiProvider);
    if (api == null) return AutofocusLive.idle;
    final stream = ref.watch(wsEventStreamProvider);
    if (stream != null) {
      ref.listen(wsEventsProvider, (prev, next) {
        final event = next.asData?.value;
        if (event != null && AutofocusWsEvents.isAutofocus(event.type)) {
          _onEvent(event);
        }
      });
    }
    // Hydrate once the server is known; the pane also calls refresh() on open.
    Future<void>.microtask(refresh);
    return AutofocusLive.idle;
  }

  void _onEvent(WsEvent event) {
    // §59.10 — the verdict rides the stream only; fold it straight in. A new
    // run clears the previous one so a refractor's run never shows last
    // night's SCT verdict.
    if (event.type == AutofocusWsEvents.collimationVerdict) {
      final verdict = CollimationVerdict.fromPayload(event.payload, at: event.ts);
      if (verdict != null) state = state.copyWith(collimation: verdict);
      return;
    }
    if (event.type == AutofocusWsEvents.started) {
      state = state.copyWith(clearCollimation: true);
    }
    // Coalesce a burst (step_complete + curve_fit + completed) into one read.
    _debounce?.cancel();
    _debounce = Timer(_debounceDelay, () => unawaited(refresh()));
  }

  /// Re-read the run record (and the frame when its sequence moved).
  Future<void> refresh() async {
    if (_refreshing) return;
    final api = ref.read(autofocusApiProvider);
    if (api == null) return;
    final gen = _generation;
    _refreshing = true;
    try {
      final run = await api.state();
      if (!ref.mounted || gen != _generation) return;
      state = applyRunSnapshot(state, run).copyWith(
        clearReadError: true,
        clearActionError: run.isRunning != state.run.isRunning,
      );
      if (run.hasFrame && run.frameSeq != state.frameSeq) {
        final frame = await api.fetchFrame();
        if (!ref.mounted || gen != _generation) return;
        if (frame != null) {
          state = state.copyWith(frame: frame.bytes, frameSeq: run.frameSeq);
        }
      }
      _armPoll(run.isRunning);
    } catch (e) {
      if (!ref.mounted || gen != _generation) return;
      state = state.copyWith(readError: e);
      _armPoll(state.run.isRunning);
    } finally {
      _refreshing = false;
    }
  }

  void _armPoll(bool running) {
    _poll?.cancel();
    _poll = null;
    if (!running) return;
    _poll = Timer(_pollInterval, () => unawaited(refresh()));
  }

  /// Its page opens: what was refused the last time is old news.
  void pageOpened() => state = state.copyWith(clearActionError: true);

  /// Start a run (the focuser endpoint's job). The record flips to `running`
  /// on the next refresh.
  Future<void> start() async {
    final api = ref.read(autofocusApiProvider);
    if (api == null || state.busy) return;
    state = state.copyWith(busy: true, clearActionError: true);
    try {
      await api.start();
      if (!ref.mounted) return;
      state = state.copyWith(busy: false);
      await refresh();
    } catch (e) {
      if (!ref.mounted) return;
      state = state.copyWith(busy: false, actionError: e);
    }
  }

  /// Cancel the run in progress (whoever started it).
  Future<void> cancel() async {
    final api = ref.read(autofocusApiProvider);
    if (api == null || state.busy) return;
    state = state.copyWith(busy: true, clearActionError: true);
    try {
      await api.cancel();
      if (!ref.mounted) return;
      state = state.copyWith(busy: false);
      await refresh();
    } catch (e) {
      if (!ref.mounted) return;
      state = state.copyWith(busy: false, actionError: e);
    }
  }

  /// The user says the main telescope is already in focus (manual focus, or a
  /// run from an earlier app session) — satisfies the OAG gate.
  void markFocusedManually() {
    state = state.copyWith(focusedThisSession: true, manualMarkSinceRun: true);
  }
}

final autofocusLiveProvider =
    NotifierProvider<AutofocusLiveNotifier, AutofocusLive>(
        AutofocusLiveNotifier.new);
