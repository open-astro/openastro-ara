import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/end_night.dart';
import '../models/ws_event_types.dart';
import '../services/end_night_api.dart';
import '../services/refusal.dart';
import '../services/ws_event_stream.dart' show WsConnectionState;
import 'ws/ws_providers.dart';

/// How long the rig must be off the network before its computer counts as
/// halted. Ara's service is among the first to end; systemd then gives every
/// other one up to 90 s before it cuts them off.
const kShutdownHaltWait = Duration(seconds: 90);

/// The rig still answers this long after it said it goes down: it did not.
const kShutdownStillUp = Duration(minutes: 2);

/// A restart that takes longer than this needs a look.
const kShutdownRestartWait = Duration(minutes: 5);

/// The longest the rig takes for its steps (a warm-up ends after 30 min), after
/// a link that was lost in the middle of them.
const kShutdownUnheard = Duration(minutes: 45);

enum ShutdownStage {
  /// Nothing goes on: the window asks.
  ask,

  /// The rig takes its steps. The link may be down meanwhile: the rig goes on.
  steps,

  /// A person, or an Emergency Stop, ended it.
  cancelled,

  /// The rig ended it: the mount was not at rest, or the computer refused.
  stopped,

  /// Every step ran, and the computer stays on as chosen.
  done,

  /// The computer goes down; the rig still answers.
  goingDown,

  /// The rig is off the network. Too early to say that its computer is off.
  gone,

  /// Off the network for [kShutdownHaltWait]: the power may go.
  safe,

  /// Restarted, and connected again.
  back,

  /// Restarting for longer than [kShutdownRestartWait].
  overdue,

  /// It still answers, or it came back when it should be off.
  notDown,
}

class ShutdownState {
  const ShutdownState({
    this.stage = ShutdownStage.ask,
    this.open = false,
    this.then = ShutdownThen.shutDown,
    this.status,
    this.cameBack = false,
    this.sending = false,
    this.error,
  });

  final ShutdownStage stage;

  /// The window shows.
  final bool open;

  /// How what goes on ends for the rig's computer.
  final ShutdownThen then;

  /// The rig's own account as last read. Another rig may be at the address by
  /// now: [ShutdownNotifier.start] reads it anew.
  final EndNightStatus? status;

  /// [ShutdownStage.notDown]: it was gone and is on again, not still on.
  /// [ShutdownStage.stopped]: it started anew, so nobody knows how far it got.
  final bool cameBack;

  /// A start or a cancel is on its way.
  final bool sending;

  /// Why the last start, cancel or read failed.
  final Object? error;

  bool get restart => then == ShutdownThen.restart;
  bool get keepsOn => then == ShutdownThen.keepOn;

  /// The rig is going away, or away, because someone asked for it: a lost link
  /// is no news, and nobody is sent back to the profile screen for it.
  bool get rigLeaves => goesOn && !keepsOn;

  /// It began and is not over: the button is lit.
  bool get goesOn => switch (stage) {
    ShutdownStage.steps ||
    ShutdownStage.goingDown ||
    ShutdownStage.gone ||
    ShutdownStage.safe ||
    ShutdownStage.overdue => true,
    _ => false,
  };

  ShutdownState copyWith({
    ShutdownStage? stage,
    bool? open,
    ShutdownThen? then,
    EndNightStatus? status,
    bool? cameBack,
    bool? sending,
    Object? error,
  }) => ShutdownState(
    stage: stage ?? this.stage,
    open: open ?? this.open,
    then: then ?? this.then,
    status: status ?? this.status,
    cameBack: cameBack ?? this.cameBack,
    sending: sending ?? this.sending,
    // Left out, the last failure is over.
    error: error,
  );
}

/// Shutting down or restarting the rig's computer (#1901), in either look: one
/// state for the button, the window and everything that must not cry wolf while
/// the rig goes away. Alive as long as the app, so a closed window, a page, the
/// other look or a lost link change nothing about it.
class ShutdownNotifier extends Notifier<ShutdownState> {
  /// What the present stage waits for, if anything.
  Timer? _timer;
  Timer? _retry;

  /// Counts the events heard, so a slower read does not undo them.
  var _heard = 0;

  /// Only the last read may answer.
  var _reads = 0;

  /// Runs while a rig that goes down may still answer. Over: one that answers
  /// did not go down.
  Timer? _upTooLong;

  /// The failure that [read] wrote down, over with its next answer.
  Object? _readError;

  /// Set while a start or a cancel has had no answer: whether a status shows
  /// that the rig took it all the same. Then it did not fail.
  bool Function(EndNightStatus)? _unheard;

  /// The run whose end was read and closed: it is not news again.
  String? _closed;

  @override
  ShutdownState build() {
    ref.onDispose(() {
      _timer?.cancel();
      _retry?.cancel();
      _upTooLong?.cancel();
    });
    // Another rig: nothing here is about it.
    ref.watch(endNightApiProvider);
    _upTooLong?.cancel();
    _upTooLong = null;
    ref.listen(wsEventsProvider, (_, next) {
      final event = next.asData?.value;
      if (event?.type != WsEventTypes.endNightProgress) return;
      _hear(EndNightProgressPayload.fromJson(event!.payload));
    });
    ref.listen(serverLinkUpProvider, (_, up) {
      up ? unawaited(read()) : _linkLost();
    });
    if (ref.read(serverLinkUpProvider)) scheduleMicrotask(read);
    return const ShutdownState();
  }

  /// Opens the window on whatever goes on now.
  void show() {
    state = state.copyWith(open: true);
    if (state.stage == ShutdownStage.ask) unawaited(read());
  }

  /// Closes the window. What goes on goes on; what is over is done with.
  void hide() {
    if (state.goesOn &&
        state.stage != ShutdownStage.safe &&
        state.stage != ShutdownStage.overdue) {
      state = state.copyWith(open: false);
    } else {
      _forget();
    }
  }

  void _forget() {
    _timer?.cancel();
    _upTooLong?.cancel();
    _upTooLong = null;
    // What was only looked at may still start.
    if (state.stage != ShutdownStage.ask) _closed = state.status?.runId;
    state = ShutdownState(status: state.status);
  }

  /// The app is in front again. Its event link may have died unnoticed, with
  /// the rig or without it: only an answer tells.
  void resumed() {
    if ((state.open || state.goesOn) && ref.read(serverLinkUpProvider)) {
      unawaited(read());
    }
  }

  /// Asks the rig what goes on and what its computer can do.
  Future<void> read() async {
    _retry?.cancel();
    if (!ref.mounted) return;
    final api = ref.read(endNightApiProvider);
    if (api == null) return;
    final mine = ++_reads;
    try {
      EndNightStatus status;
      int heard;
      do {
        heard = _heard;
        status = await api.status();
        if (!ref.mounted || mine != _reads) return;
      } while (heard != _heard);
      if (identical(state.error, _readError)) state = state.copyWith();
      _take(status);
    } catch (e) {
      if (!ref.mounted || mine != _reads) return;
      final answered = e is DioException && e.response != null;
      switch (state.stage) {
        // The event link says nothing yet, but nobody answers any more.
        case ShutdownStage.goingDown when !answered:
          _gone();
        // No news from a rig that is away.
        case ShutdownStage.goingDown ||
            ShutdownStage.gone ||
            ShutdownStage.safe ||
            ShutdownStage.overdue:
          break;
        case _:
          // Why the start or the cancel failed says more.
          state = state.copyWith(error: state.error ?? (_readError = e));
      }
      // Somebody waits for the answer.
      if ((state.open || state.goesOn) && ref.read(serverLinkUpProvider)) {
        _retry = Timer(const Duration(seconds: 3), read);
      }
    }
  }

  /// Asks first what is at the address now, however fresh [state] looks: an
  /// older rig would take the start and move the mount unasked.
  Future<void> start({
    required ShutdownMount mount,
    required ShutdownThen then,
  }) {
    var asked = false;
    String? before;
    return _send((api) async {
      final now = await api.status();
      if (!now.choices.contains(then)) return now;
      before = now.runId;
      asked = true;
      return await api.start(mount: mount, then: then);
      // Not whether it runs: a rig with little to do may be done already.
    }, took: (s) => asked && s.runId != null && s.runId != before);
  }

  /// Takes effect at the rig's next step. Nothing calls the computer back once
  /// it goes down.
  Future<void> cancel() =>
      _send((api) => api.cancel(), took: (s) => s.cancelRequested);

  Future<void> _send(
    Future<EndNightStatus> Function(EndNightApi) call, {
    required bool Function(EndNightStatus) took,
  }) async {
    final api = ref.read(endNightApiProvider);
    if (api == null || state.sending) return;
    state = state.copyWith(sending: true);
    final heard = _heard;
    try {
      final answer = await call(api);
      if (!ref.mounted || ref.read(endNightApiProvider) != api) return;
      state = state.copyWith(sending: false);
      if (heard == _heard) {
        _take(answer);
      } else {
        // The rig was faster: its events say more than this answer. It may be
        // done already, and nobody here saw it begin.
        if (state.stage == ShutdownStage.ask) _unheard = took;
        unawaited(read());
      }
    } catch (e) {
      if (!ref.mounted || ref.read(endNightApiProvider) != api) return;
      _unheard = e is Refusal ? null : took;
      final known = state.status;
      // Its events may have been faster than the end of the wait.
      final taken = known != null && (_unheard?.call(known) ?? false);
      state = state.copyWith(sending: false, error: taken ? null : e);
      // Someone else started it: show that one. And a rig that gave no answer
      // may have taken it: only its status tells.
      if (e is! Refusal || e.cause == RefusalCause.endNightInProgress) {
        unawaited(read());
      }
    }
  }

  void _hear(EndNightProgressPayload event) {
    _heard++;
    final known = state.status;
    if (known?.runId != event.runId) {
      unawaited(read());
      return;
    }
    _take(known!.heard(event));
    // A change of the action itself: the status alone says that it is a cancel
    // somebody asked for.
    if (event.step == null && event.state == 'running') unawaited(read());
  }

  void _take(EndNightStatus status) {
    final was = state;
    final sameRun = status.runId == was.status?.runId;
    final taken = _unheard?.call(status) ?? false;
    if (taken) _unheard = null;
    state = was.copyWith(status: status, error: taken ? null : was.error);
    if (status.runId != null && status.runId == _closed) return;
    // The rig's own service answers on until the host ends it.
    if (status.hostGoesDown) {
      if (was.stage == ShutdownStage.notDown && sameRun) return;
      if (_upTooLong?.isActive == false) {
        _go(ShutdownStage.notDown);
        return;
      }
      if (was.stage == ShutdownStage.goingDown) return;
      _go(ShutdownStage.goingDown, then: status.then);
      // Kept from before a link that was lost for a moment only. Over, it
      // proves nothing by itself: a dead event link can go unnoticed.
      _upTooLong ??= Timer(kShutdownStillUp, () {
        if (state.stage == ShutdownStage.goingDown) unawaited(read());
      });
      return;
    }
    if (status.isRunning) {
      _go(ShutdownStage.steps, then: status.then, open: was.open);
      return;
    }
    switch (was.stage) {
      // Over before anyone here heard that it began.
      case ShutdownStage.ask when taken && status.hostStaysOnUnasked:
        _go(ShutdownStage.stopped, then: status.then);
      case ShutdownStage.ask when taken && status.state == 'cancelled':
        _go(ShutdownStage.cancelled, then: status.then);
      case ShutdownStage.ask when taken && status.then == ShutdownThen.keepOn:
        _go(ShutdownStage.done, then: status.then);
      case ShutdownStage.steps when sameRun && status.state == 'cancelled':
        // Only for whoever looks: an Emergency Stop has words of its own.
        was.open ? _go(ShutdownStage.cancelled) : _forget();
      case ShutdownStage.steps when sameRun && status.hostStaysOnUnasked:
        _go(ShutdownStage.stopped);
      case ShutdownStage.steps when sameRun && was.keepsOn:
        _go(ShutdownStage.done);
      case ShutdownStage.steps when sameRun:
        _forget();
      case ShutdownStage.steps when was.keepsOn:
        _go(ShutdownStage.stopped, cameBack: true);
      case ShutdownStage.goingDown || ShutdownStage.gone when sameRun:
        _go(ShutdownStage.stopped);
      // Also from the steps: the link can go before the last one was heard of.
      case ShutdownStage.steps ||
              ShutdownStage.gone ||
              ShutdownStage.goingDown ||
              ShutdownStage.overdue
          when was.restart:
        _go(ShutdownStage.back);
      case ShutdownStage.notDown when was.restart && !was.cameBack && !sameRun:
        _go(ShutdownStage.back);
      // The rig started anew: it knows nothing of what went on.
      case ShutdownStage.steps ||
          ShutdownStage.goingDown ||
          ShutdownStage.gone ||
          ShutdownStage.safe:
        _go(ShutdownStage.notDown, cameBack: true);
      case _:
        break;
    }
  }

  void _linkLost() {
    // Another device took the link over: that says nothing about the rig.
    if (state.stage == ShutdownStage.goingDown &&
        ref.read(wsConnectionStateProvider).value ==
            WsConnectionState.takenOver) {
      _go(ShutdownStage.steps);
    }
    switch (state.stage) {
      case ShutdownStage.steps:
        // The rig goes on alone, and nobody here will hear how it ends: after
        // the longest warm-up the lost link counts like any other. With the
        // computer on it does so from the start, and the rig tells the end once
        // it answers again.
        if (!state.keepsOn) _after(kShutdownUnheard, _forget);
      // Not from "did not shut down": a computer that hung may hang on, and
      // that link can be lost for another reason.
      case ShutdownStage.goingDown:
        _gone();
      case _:
        break;
    }
  }

  void _gone() {
    _go(ShutdownStage.gone);
    state.restart
        ? _after(kShutdownRestartWait, () => _go(ShutdownStage.overdue))
        : _after(kShutdownHaltWait, () => _go(ShutdownStage.safe));
  }

  void _after(Duration wait, void Function() then) {
    _timer?.cancel();
    _timer = Timer(wait, then);
  }

  /// Every stage but the steps is news, so the window opens for it.
  void _go(
    ShutdownStage stage, {
    ShutdownThen? then,
    bool open = true,
    bool cameBack = false,
  }) {
    _timer?.cancel();
    if (stage != ShutdownStage.goingDown && stage != ShutdownStage.gone) {
      _upTooLong?.cancel();
      _upTooLong = null;
    }
    state = state.copyWith(
      stage: stage,
      then: then,
      open: open,
      cameBack: cameBack,
      error: stage == ShutdownStage.steps ? state.error : null,
    );
  }
}

final shutdownProvider = NotifierProvider<ShutdownNotifier, ShutdownState>(
  ShutdownNotifier.new,
);
