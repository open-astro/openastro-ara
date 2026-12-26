import 'dart:async';

import 'package:dio/dio.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openastroara/models/end_night.dart';
import 'package:openastroara/models/ws_event.dart';
import 'package:openastroara/services/end_night_api.dart';
import 'package:openastroara/services/refusal.dart';
import 'package:openastroara/services/ws_event_stream.dart';
import 'package:openastroara/state/shutdown_state.dart';
import 'package:openastroara/state/simple_mode_state.dart';
import 'package:openastroara/state/ws/ws_providers.dart';

class _Link extends Notifier<bool> {
  @override
  bool build() => true;
  void set(bool up) => state = up;
}

final _link = NotifierProvider<_Link, bool>(_Link.new);

Map<String, dynamic> _status(
  String state, {
  String? run = 'r1',
  String? step,
  String stepState = 'running',
  bool cancellable = true,
  ShutdownThen then = ShutdownThen.shutDown,
  List<String>? can = const ['shut_down', 'restart'],
  int? warmMinutes,
}) {
  final ids = [
    'abort_run',
    'stop_tracking',
    'warm_cooler',
    then == ShutdownThen.restart ? 'host_restart' : 'host_poweroff',
  ];
  final at = step == null ? -1 : ids.indexOf(step);
  return {
    'state': state,
    'run_id': run,
    'shut_down_host': run != null && then == ShutdownThen.shutDown,
    'cancellable': cancellable,
    'cancel_requested': false,
    'steps': [
      if (run != null)
        for (final (i, id) in ids.indexed)
          {
            'id': id,
            'state': i < at
                ? 'done'
                : i == at
                ? stepState
                : 'pending',
          },
    ],
    'host_actions': ?can,
    'warm_minutes_left': ?warmMinutes,
  };
}

/// The rig's answers: [now] is what its status says.
class _Rig implements EndNightApi {
  Map<String, dynamic> now = _status('idle', run: null, cancellable: false);
  Object? fails;
  Refusal? refuses;
  Completer<void>? holds;

  /// The answer to a start or a cancel is lost, and the app gives up on it
  /// after this long. With [unheard] the rig did not even get it.
  Duration? lost;
  var unheard = false;

  /// What its status says right after it took a start: it was that quick.
  Map<String, dynamic>? ends;

  /// The answer to a start is this late; what the rig did meanwhile is heard.
  Completer<void>? answersLate;
  final sent = <String>[];
  var _run = 0;

  Future<EndNightStatus> _answerWrite() {
    if (refuses != null) return Future.error(refuses!);
    if (answersLate case final late?) {
      final said = EndNightStatus.fromJson(now);
      return late.future.then((_) => said);
    }
    final lost = this.lost;
    if (lost == null) return _answer();
    return Future.delayed(
      lost,
      () => throw DioException(requestOptions: RequestOptions()),
    );
  }

  Future<EndNightStatus> _answer() async {
    final said = EndNightStatus.fromJson(now);
    if (holds != null) await holds!.future;
    if (fails != null) throw fails!;
    return said;
  }

  @override
  Future<EndNightStatus> status() => _answer();
  @override
  Future<EndNightStatus> start({
    required ShutdownMount mount,
    required ShutdownThen then,
  }) {
    sent.add('start ${mount.name}${then == ShutdownThen.shutDown ? '' : ' ${then.name}'}');
    if (fails == null && refuses == null && !unheard) {
      now = ends ?? _status('running', run: 'r${++_run}', step: 'abort_run', then: then);
    }
    return _answerWrite();
  }

  @override
  Future<EndNightStatus> cancel() {
    sent.add('cancel');
    now = {...now, 'cancel_requested': true};
    return _answerWrite();
  }

  @override
  void close() {}
}

class _Night {
  _Night(this.async) {
    container.listen(shutdownProvider, (_, _) {});
    container.listen(wsConnectionStateProvider, (_, _) {});
    settle();
  }

  final FakeAsync async;
  final rig = _Rig();
  var takenOver = false;
  final _events = StreamController<WsEvent>.broadcast();
  late final container = ProviderContainer(
    overrides: [
      endNightApiProvider.overrideWithValue(rig),
      serverLinkUpProvider.overrideWith((ref) => ref.watch(_link)),
      wsEventsProvider.overrideWith((ref) => _events.stream),
      wsConnectionStateProvider.overrideWith(
        (ref) => Stream.value(
          takenOver ? WsConnectionState.takenOver : WsConnectionState.connected,
        ),
      ),
      simpleModeActiveProvider.overrideWithValue(false),
    ],
  );

  ShutdownState get state => container.read(shutdownProvider);
  ShutdownNotifier get shutdown => container.read(shutdownProvider.notifier);

  void settle() => async.elapse(const Duration(milliseconds: 10));

  void link(bool up) {
    container.read(_link.notifier).set(up);
    settle();
  }

  void hear(
    String state, {
    String run = 'r1',
    String? step,
    String? stepState,
    bool cancellable = true,
  }) {
    _events.add(
      WsEvent(
        type: 'end_night.progress',
        ts: DateTime.utc(2026),
        seq: 1,
        payload: {
          'run_id': run,
          'state': state,
          'step': step,
          'step_state': stepState,
          'detail': null,
          'cancellable': cancellable,
        },
      ),
    );
    settle();
  }

  /// Through the steps to the point where nothing calls the computer back.
  void goDown({bool restart = false, String run = 'r1'}) {
    shutdown.show();
    settle();
    final then = restart ? ShutdownThen.restart : ShutdownThen.shutDown;
    unawaited(shutdown.start(mount: ShutdownMount.leave, then: then));
    settle();
    final last = restart ? 'host_restart' : 'host_poweroff';
    rig.now = _status(
      'running',
      run: run,
      step: last,
      cancellable: false,
      then: then,
    );
    hear('running', run: run, step: last, stepState: 'running', cancellable: false);
  }

  void end() {
    container.dispose();
    async.flushTimers();
  }
}

void Function() _night(void Function(_Night) body) =>
    () => fakeAsync((async) {
      final night = _Night(async);
      body(night);
      night.end();
    });

void main() {
  test('opening the window sends nothing', _night((n) {
    n.shutdown.show();
    n.settle();
    expect(n.state.open, isTrue);
    expect(n.state.stage, ShutdownStage.ask);
    expect(n.state.status!.hostActions, {'shut_down', 'restart'});
    expect(n.rig.sent, isEmpty);
  }));

  test('a start names the mount choice, and the steps follow the events', _night((n) {
    n.shutdown.show();
    unawaited(n.shutdown.start(mount: ShutdownMount.leave, then: ShutdownThen.shutDown));
    n.settle();
    expect(n.rig.sent, ['start leave']);
    expect(n.state.stage, ShutdownStage.steps);
    n.hear('running', step: 'abort_run', stepState: 'done');
    n.hear('running', step: 'stop_tracking', stepState: 'running');
    expect(n.state.status!.stateOf('abort_run'), EndNightStepState.done);
    expect(n.state.status!.stateOf('stop_tracking'), EndNightStepState.running);
  }));

  test('closing the window does not stop it, and it opens again when the computer goes down', _night((n) {
    n.shutdown.show();
    unawaited(n.shutdown.start(mount: ShutdownMount.leave, then: ShutdownThen.shutDown));
    n.settle();
    n.shutdown.hide();
    expect(n.state.open, isFalse);
    expect(n.state.rigLeaves, isTrue);
    expect(n.rig.sent, ['start leave']);
    n.hear('running', step: 'host_poweroff', stepState: 'running', cancellable: false);
    expect(n.state.open, isTrue);
    expect(n.state.stage, ShutdownStage.goingDown);
  }));

  test('the minutes of the warm-up come with the status, and an event without them does not lose them', _night((n) {
    n.shutdown.show();
    unawaited(n.shutdown.start(mount: ShutdownMount.leave, then: ShutdownThen.shutDown));
    n.settle();
    n.hear('running', step: 'warm_cooler', stepState: 'running');
    expect(n.state.status!.warmMinutesLeft, isNull);
    n.rig.now = _status('running', step: 'warm_cooler', warmMinutes: 12);
    n.hear('running');
    expect(n.state.status!.warmMinutesLeft, 12);
    n.hear('running', step: 'warm_cooler', stepState: 'running');
    expect(n.state.status!.warmMinutesLeft, 12);
  }));

  test('one that another device started is followed, without a window', _night((n) {
    n.rig.now = _status('running', step: 'warm_cooler');
    n.hear('running', step: 'warm_cooler', stepState: 'running');
    expect(n.state.stage, ShutdownStage.steps);
    expect(n.state.open, isFalse);
  }));

  test('a link that comes back shows where the rig is by then', _night((n) {
    n.shutdown.show();
    unawaited(n.shutdown.start(mount: ShutdownMount.leave, then: ShutdownThen.shutDown));
    n.settle();
    n.link(false);
    n.async.elapse(const Duration(minutes: 10));
    expect(n.state.stage, ShutdownStage.steps, reason: 'the rig goes on by itself');
    n.rig.now = _status('running', step: 'warm_cooler');
    n.link(true);
    expect(n.state.status!.stateOf('warm_cooler'), EndNightStepState.running);
  }));

  test('a link lost in the middle of the steps never ends in "safe"', _night((n) {
    n.shutdown.show();
    unawaited(n.shutdown.start(mount: ShutdownMount.leave, then: ShutdownThen.shutDown));
    n.settle();
    n.link(false);
    n.async.elapse(kShutdownUnheard - const Duration(minutes: 1));
    expect(n.state.stage, ShutdownStage.steps);
    n.async.elapse(const Duration(minutes: 2));
    expect(n.state.rigLeaves, isFalse, reason: 'a lost link counts as one again');
  }));

  test('the power may go only after the rig was off the network for long enough', _night((n) {
    n.goDown();
    n.async.elapse(const Duration(seconds: 5));
    expect(n.state.stage, ShutdownStage.goingDown);
    n.link(false);
    expect(n.state.stage, ShutdownStage.gone);
    n.async.elapse(kShutdownHaltWait - const Duration(seconds: 1));
    expect(n.state.stage, ShutdownStage.gone);
    n.async.elapse(const Duration(seconds: 2));
    expect(n.state.stage, ShutdownStage.safe);
    expect(n.state.open, isTrue);
  }));

  test('a rig that still answers after two minutes did not shut down', _night((n) {
    n.goDown();
    n.rig.now = _status('complete', step: 'host_poweroff', stepState: 'done', cancellable: false);
    n.hear('complete', cancellable: false);
    n.async.elapse(kShutdownStillUp + const Duration(seconds: 1));
    expect(n.state.stage, ShutdownStage.notDown);
    expect(n.state.cameBack, isFalse);
    // Closed, it is not news again, and a new start is open.
    n.shutdown.hide();
    n.shutdown.show();
    n.settle();
    expect(n.state.stage, ShutdownStage.ask);
  }));

  test('a dead event link is no rig that still answers: it is asked, and then waited for', _night((n) {
    n.goDown();
    n.rig.fails = DioException(requestOptions: RequestOptions());
    n.async.elapse(kShutdownStillUp + const Duration(seconds: 1));
    expect(n.state.stage, ShutdownStage.gone);
    expect(n.state.error, isNull, reason: 'a rig that is off need not answer');
    n.async.elapse(kShutdownHaltWait - const Duration(seconds: 3));
    expect(n.state.stage, ShutdownStage.gone);
    n.async.elapse(const Duration(seconds: 5));
    expect(n.state.stage, ShutdownStage.safe);
    n.link(false);
    expect(n.state.stage, ShutdownStage.safe);
  }));

  test('a rig that missed one answer and then answers did not shut down', _night((n) {
    n.goDown();
    n.rig.fails = DioException(requestOptions: RequestOptions());
    n.async.elapse(kShutdownStillUp + const Duration(seconds: 1));
    expect(n.state.stage, ShutdownStage.gone);
    n.rig.fails = null;
    n.async.elapse(const Duration(seconds: 4));
    expect(n.state.stage, ShutdownStage.notDown);
  }));

  test('an error the rig answers with is an answer: it is not gone', _night((n) {
    n.goDown();
    final asked = RequestOptions();
    n.rig.fails = DioException(
      requestOptions: asked,
      response: Response(requestOptions: asked, statusCode: 500),
    );
    n.async.elapse(kShutdownStillUp + kShutdownHaltWait * 2);
    expect(n.state.stage, ShutdownStage.goingDown);
  }));

  test('a restart over a dead event link is back once the rig answers', _night((n) {
    n.goDown(restart: true);
    n.rig.fails = DioException(requestOptions: RequestOptions());
    n.async.elapse(kShutdownStillUp + const Duration(seconds: 30));
    expect(n.state.stage, ShutdownStage.gone);
    n.rig
      ..fails = null
      ..now = _status('idle', run: null, cancellable: false);
    n.async.elapse(const Duration(seconds: 4));
    expect(n.state.stage, ShutdownStage.back);
  }));

  test('back in front, the app asks the rig at once', _night((n) {
    n.goDown();
    n.rig.fails = DioException(requestOptions: RequestOptions());
    n.shutdown.resumed();
    n.settle();
    expect(n.state.stage, ShutdownStage.gone);
  }));

  test('a read that failed is no news once the next one is answered', _night((n) {
    n.shutdown.show();
    unawaited(n.shutdown.start(mount: ShutdownMount.leave, then: ShutdownThen.shutDown));
    n.settle();
    n.rig.fails = DioException(requestOptions: RequestOptions());
    n.shutdown.resumed();
    n.settle();
    expect(n.state.error, isNotNull);
    n.rig.fails = null;
    n.async.elapse(const Duration(seconds: 4));
    expect(n.state.stage, ShutdownStage.steps);
    expect(n.state.error, isNull);
  }));

  test('another rig at the address since the last answer is never told to start', _night((n) {
    n.shutdown.show();
    n.settle();
    n.link(false);
    n.rig
      ..now = _status('idle', run: null, cancellable: false, can: null)
      ..holds = Completer();
    n.link(true); // its first answer is still on its way
    unawaited(n.shutdown.start(mount: ShutdownMount.leave, then: ShutdownThen.shutDown));
    n.settle();
    n.rig.holds!.complete();
    n.settle();
    expect(n.rig.sent, isEmpty);
    expect(n.state.status!.hostActions, isNull, reason: 'the window now says why');
  }));

  test('nothing is started on an old answer while the rig gives no new one', _night((n) {
    n.shutdown.show();
    n.settle();
    n.link(false);
    n.rig.fails = DioException(requestOptions: RequestOptions());
    n.link(true);
    unawaited(n.shutdown.start(mount: ShutdownMount.leave, then: ShutdownThen.shutDown));
    n.settle();
    expect(n.rig.sent, isEmpty);
    expect(n.state.error, isNotNull);
  }));

  test('a rig that did not go down is never "safe", also when its link is lost later', _night((n) {
    n.goDown();
    n.async.elapse(kShutdownStillUp + const Duration(seconds: 1));
    n.link(false);
    n.async.elapse(const Duration(minutes: 10));
    expect(n.state.stage, ShutdownStage.notDown);
  }));

  test('a link that another device took over is no rig that went away', _night((n) {
    n.goDown();
    n.takenOver = true;
    n.container.invalidate(wsConnectionStateProvider);
    n.settle();
    n.link(false);
    n.async.elapse(const Duration(minutes: 10));
    expect(n.state.stage, ShutdownStage.steps);
  }));

  test('a lost link of a moment does not start the two minutes anew', _night((n) {
    n.goDown();
    n.link(false);
    n.async.elapse(const Duration(seconds: 20));
    n.link(true);
    expect(n.state.stage, ShutdownStage.goingDown);
    expect(n.state.open, isTrue);
    n.async.elapse(kShutdownStillUp - const Duration(seconds: 19));
    expect(n.state.stage, ShutdownStage.notDown);
  }));

  test('a rig that comes back before or after "safe" did not shut down', _night((n) {
    n.goDown();
    n.link(false);
    n.async.elapse(const Duration(seconds: 40));
    n.rig.now = _status('idle', run: null, cancellable: false);
    n.link(true);
    expect(n.state.stage, ShutdownStage.notDown);
    expect(n.state.cameBack, isTrue);
    n.shutdown.hide();

    n.goDown(run: 'r2');
    n.link(false);
    n.async.elapse(kShutdownHaltWait * 2);
    expect(n.state.stage, ShutdownStage.safe);
    n.rig.now = _status('idle', run: null, cancellable: false);
    n.link(true);
    expect(n.state.stage, ShutdownStage.notDown);
  }));

  test('closed after "safe", the next night begins as always', _night((n) {
    n.goDown();
    n.link(false);
    n.async.elapse(kShutdownHaltWait * 2);
    n.shutdown.hide();
    expect(n.state.rigLeaves, isFalse);
    n.rig.now = _status('idle', run: null, cancellable: false);
    n.link(true);
    expect(n.state.stage, ShutdownStage.ask);
    expect(n.state.open, isFalse);
  }));

  test('a restart ends with the rig back, and never with "safe"', _night((n) {
    n.goDown(restart: true);
    expect(n.rig.sent, ['start leave restart']);
    n.link(false);
    n.async.elapse(kShutdownHaltWait * 2);
    expect(n.state.stage, ShutdownStage.gone);
    n.rig.now = _status('idle', run: null, cancellable: false);
    n.link(true);
    expect(n.state.stage, ShutdownStage.back);
    expect(n.state.rigLeaves, isFalse);
  }));

  test('a restart whose last step was never heard of still ends with the rig back', _night((n) {
    unawaited(n.shutdown.start(mount: ShutdownMount.leave, then: ShutdownThen.restart));
    n.settle();
    expect(n.state.stage, ShutdownStage.steps);
    n.link(false);
    n.async.elapse(const Duration(seconds: 50));
    n.rig.now = _status('idle', run: null, cancellable: false);
    n.link(true);
    expect(n.state.stage, ShutdownStage.back);
  }));

  test('a restart that takes too long says so, and still hears the rig', _night((n) {
    n.goDown(restart: true);
    n.link(false);
    n.async.elapse(kShutdownRestartWait + const Duration(seconds: 1));
    expect(n.state.stage, ShutdownStage.overdue);
    n.rig.now = _status('idle', run: null, cancellable: false);
    n.link(true);
    expect(n.state.stage, ShutdownStage.back);
  }));

  test('a rig that is back but does not answer its first question is asked again', _night((n) {
    n.goDown(restart: true);
    n.link(false);
    n.rig.now = _status('idle', run: null, cancellable: false);
    n.rig.fails = StateError('not yet');
    n.link(true);
    expect(n.state.stage, ShutdownStage.gone);
    n.rig.fails = null;
    n.async.elapse(const Duration(seconds: 4));
    expect(n.state.stage, ShutdownStage.back);
  }));

  test('a shutdown the rig ended by itself is told, also with the window closed', _night((n) {
    n.shutdown.show();
    unawaited(n.shutdown.start(mount: ShutdownMount.home, then: ShutdownThen.shutDown));
    n.settle();
    n.shutdown.hide();
    n.hear('running', step: 'stop_tracking', stepState: 'failed');
    n.hear('stopped', cancellable: false);
    expect(n.state.stage, ShutdownStage.stopped);
    expect(n.state.open, isTrue);
  }));

  test('a computer that refuses the last step stays on, and is not "going down"', _night((n) {
    n.goDown();
    n.hear('running', step: 'host_poweroff', stepState: 'failed', cancellable: false);
    n.hear('stopped', cancellable: false);
    expect(n.state.stage, ShutdownStage.stopped);
    n.async.elapse(const Duration(minutes: 5));
    expect(n.state.stage, ShutdownStage.stopped);
  }));

  test('a cancel is said to whoever looks, and needs no window otherwise', _night((n) {
    n.shutdown.show();
    unawaited(n.shutdown.start(mount: ShutdownMount.leave, then: ShutdownThen.shutDown));
    n.settle();
    unawaited(n.shutdown.cancel());
    n.settle();
    expect(n.rig.sent.last, 'cancel');
    expect(n.state.status!.cancelRequested, isTrue);
    n.hear('cancelled', cancellable: false);
    expect(n.state.stage, ShutdownStage.cancelled);
    n.shutdown.hide();

    unawaited(n.shutdown.start(mount: ShutdownMount.leave, then: ShutdownThen.shutDown));
    n.settle();
    expect(n.state.stage, ShutdownStage.steps, reason: 'a new start is a new one');
  }));

  test('a cancel with the window closed leaves no window behind', _night((n) {
    n.rig.now = _status('running', step: 'warm_cooler');
    n.hear('running', step: 'warm_cooler', stepState: 'running');
    n.hear('cancelled', cancellable: false);
    expect(n.state.stage, ShutdownStage.ask);
    expect(n.state.open, isFalse);
  }));

  test('a start that the rig refuses says why, and shows the one that runs', _night((n) {
    n.shutdown.show();
    n.settle();
    n.rig.fails = DioException(requestOptions: RequestOptions());
    unawaited(n.shutdown.start(mount: ShutdownMount.leave, then: ShutdownThen.shutDown));
    n.settle();
    expect(n.state.error, isA<DioException>());
    expect(n.state.sending, isFalse);
    expect(n.state.stage, ShutdownStage.ask);

    // The rig answers again, and someone else started one meanwhile.
    n.rig.fails = null;
    n.async.elapse(const Duration(seconds: 4));
    n.rig
      ..now = _status('running', step: 'warm_cooler')
      ..refuses = const Refusal(
        cause: RefusalCause.endNightInProgress,
        reason: 'end-night-in-progress',
        detail: null,
      );
    unawaited(n.shutdown.start(mount: ShutdownMount.leave, then: ShutdownThen.shutDown));
    n.settle();
    expect(n.state.stage, ShutdownStage.steps);
    expect(n.state.error, isA<Refusal>());
  }));

  test('a start that the rig took is no failure, although its answer was lost', _night((n) {
    n.shutdown.show();
    n.settle();
    n.rig.lost = Duration.zero;
    unawaited(n.shutdown.start(mount: ShutdownMount.leave, then: ShutdownThen.shutDown));
    n.settle();
    expect(n.state.stage, ShutdownStage.steps, reason: 'the rig is asked at once');
    expect(n.state.error, isNull);
  }));

  test('a start that the rig took is no failure, also when its events come long before the app gives up', _night((n) {
    n.shutdown.show();
    n.settle();
    n.rig.lost = const Duration(seconds: 10);
    unawaited(n.shutdown.start(mount: ShutdownMount.leave, then: ShutdownThen.shutDown));
    n.settle();
    n.hear('running', step: 'abort_run', stepState: 'running');
    expect(n.state.stage, ShutdownStage.steps);
    n.rig.fails = DioException(requestOptions: RequestOptions());
    final seen = <Object?>[];
    n.container.listen(shutdownProvider, (_, s) => seen.add(s.error));
    n.async.elapse(const Duration(milliseconds: 9995));
    expect(n.state.sending, isFalse);
    expect(seen.first, isNull, reason: 'the events said it already');
  }));

  test('a start that the rig had done before the app gave up on its answer is no failure', _night((n) {
    n.shutdown.show();
    n.settle();
    n.rig
      ..lost = const Duration(seconds: 10)
      ..ends = _status('complete', step: 'host_poweroff', stepState: 'done', cancellable: false);
    unawaited(n.shutdown.start(mount: ShutdownMount.leave, then: ShutdownThen.shutDown));
    n.settle();
    n.hear('complete', step: 'host_poweroff', stepState: 'done');
    n.settle();
    expect(n.state.stage, ShutdownStage.goingDown);
    n.async.elapse(const Duration(seconds: 11));
    expect(n.state.sending, isFalse);
    expect(n.state.error, isNull);
  }));

  test('a start that the rig took and ended before anyone heard of it is told as stopped', _night((n) {
    n.shutdown.show();
    n.settle();
    n.rig
      ..lost = Duration.zero
      ..ends = _status('stopped', step: 'stop_tracking', stepState: 'failed', cancellable: false);
    unawaited(n.shutdown.start(mount: ShutdownMount.leave, then: ShutdownThen.shutDown));
    n.settle();
    expect(n.state.stage, ShutdownStage.stopped);
    expect(n.state.error, isNull);
  }));

  test('a start that never reached the rig says so until the person goes on', _night((n) {
    n.rig.now = _status('cancelled', run: 'r0', step: 'warm_cooler', cancellable: false); // an older one
    n.shutdown.show();
    n.settle();
    n.rig
      ..lost = Duration.zero
      ..unheard = true;
    unawaited(n.shutdown.start(mount: ShutdownMount.leave, then: ShutdownThen.shutDown));
    n.async.elapse(const Duration(seconds: 10));
    expect(n.state.stage, ShutdownStage.ask);
    expect(n.state.error, isA<DioException>());
  }));

  test('a cancel that the rig took is no failure, although its answer was lost', _night((n) {
    for (final lost in const [Duration.zero, Duration(seconds: 10)]) {
      n.rig.lost = null;
      n.shutdown.show();
      unawaited(n.shutdown.start(mount: ShutdownMount.leave, then: ShutdownThen.shutDown));
      n.settle();
      n.rig.lost = lost;
      unawaited(n.shutdown.cancel());
      n.settle();
      // What the rig sends when somebody asks for a cancel.
      n.hear('running', run: n.state.status!.runId!);
      expect(n.state.status!.cancelRequested, isTrue);
      n.async.elapse(lost);
      expect(n.state.sending, isFalse);
      expect(n.state.error, isNull);
      n.hear('cancelled', run: n.state.status!.runId!, cancellable: false);
      n.shutdown.hide();
    }
  }));

  test('two presses send one start', _night((n) {
    n.shutdown.show();
    n.settle();
    unawaited(n.shutdown.start(mount: ShutdownMount.leave, then: ShutdownThen.shutDown));
    unawaited(n.shutdown.start(mount: ShutdownMount.leave, then: ShutdownThen.shutDown));
    n.settle();
    expect(n.rig.sent, ['start leave']);
  }));

  test('an event during a read is not undone by the older answer', _night((n) {
    n.shutdown.show();
    unawaited(n.shutdown.start(mount: ShutdownMount.leave, then: ShutdownThen.shutDown));
    n.settle();
    n.rig.holds = Completer();
    unawaited(n.shutdown.read()); // answers "abort_run runs"
    n.settle();
    n.rig.now = _status('running', step: 'warm_cooler');
    n.hear('running', step: 'warm_cooler', stepState: 'running');
    n.rig.holds!.complete();
    n.rig.holds = null;
    n.settle();
    expect(n.state.status!.stateOf('warm_cooler'), EndNightStepState.running);
  }));

  group('with the computer kept on', () {
    /// Started from the window, up to the warm-up.
    void begin(_Night n) {
      n.shutdown.show();
      n.settle();
      unawaited(n.shutdown.start(mount: ShutdownMount.leave, then: ShutdownThen.keepOn));
      n.settle();
      n.rig.now = _status('running', step: 'warm_cooler', then: ShutdownThen.keepOn);
      n.hear('running', step: 'warm_cooler', stepState: 'running');
    }

    Map<String, dynamic> finished() => _status(
      'complete', step: 'host_poweroff', stepState: 'skipped',
      cancellable: false, then: ShutdownThen.keepOn,
    );

    test('a night that ends with the computer on says so, and is not closed silently', () {
      for (final close in [false, true]) {
        _night((n) {
          begin(n);
          expect(n.rig.sent, ['start leave keepOn']);
          expect(n.state.stage, ShutdownStage.steps);
          if (close) n.shutdown.hide();
          expect(n.state.goesOn, isTrue, reason: 'the button is lit');
          n.rig.now = finished();
          n.hear('running', step: 'host_poweroff', stepState: 'skipped');
          n.hear('complete', cancellable: false);
          expect(n.state.stage, ShutdownStage.done);
          expect(n.state.open, isTrue);
          expect(n.state.goesOn, isFalse);
          // Closed, it is not news again, and the computer can still be shut down.
          n.shutdown.hide();
          n.shutdown.show();
          n.settle();
          expect(n.state.stage, ShutdownStage.ask);
        })();
      }
    });

    test('a rig that keeps its computer on is never told as gone, safe or not down', _night((n) {
      begin(n);
      final seen = <ShutdownStage>{};
      n.container.listen(shutdownProvider, (_, s) => seen.add(s.stage));
      expect(n.state.rigLeaves, isFalse, reason: 'a lost link is a fault here');
      n.link(false);
      n.async.elapse(kShutdownUnheard * 2);
      n.rig.now = finished();
      n.link(true);
      expect(n.state.stage, ShutdownStage.done, reason: 'also hours later');
      n.link(false);
      n.async.elapse(kShutdownHaltWait * 2);
      n.link(true);
      n.async.elapse(kShutdownStillUp * 2);
      expect(n.state.stage, ShutdownStage.done);
      expect(seen.difference({ShutdownStage.steps, ShutdownStage.done}), isEmpty);
    }));

    test('one that is done before the start is answered still says so', _night((n) {
      n.shutdown.show();
      n.settle();
      final answer = n.rig.answersLate = Completer();
      unawaited(n.shutdown.start(mount: ShutdownMount.leave, then: ShutdownThen.keepOn));
      n.settle();
      n.rig.now = finished();
      n.hear('complete', cancellable: false);
      answer.complete();
      n.settle();
      expect(n.state.stage, ShutdownStage.done);
      expect(n.state.error, isNull);
    }));

    test('one that the rig ended by itself is told as stopped, not as done', _night((n) {
      begin(n);
      n.shutdown.hide();
      n.hear('running', step: 'stop_tracking', stepState: 'failed');
      n.hear('stopped', cancellable: false);
      expect(n.state.stage, ShutdownStage.stopped);
      expect(n.state.cameBack, isFalse);
      expect(n.state.open, isTrue);
    }));

    test('a rig that started anew in the middle does not count as done', _night((n) {
      begin(n);
      n.link(false);
      n.rig.now = _status('idle', run: null, cancellable: false);
      n.link(true);
      expect(n.state.stage, ShutdownStage.stopped);
      expect(n.state.cameBack, isTrue);
    }));

    test('an older rig is not started, a rig without helpers is', _night((n) {
      n.rig.now = _status('idle', run: null, cancellable: false, can: null);
      unawaited(n.shutdown.start(mount: ShutdownMount.leave, then: ShutdownThen.keepOn));
      n.settle();
      expect(n.rig.sent, isEmpty);
      n.rig.now = _status('idle', run: null, cancellable: false, can: const []);
      unawaited(n.shutdown.start(mount: ShutdownMount.leave, then: ShutdownThen.shutDown));
      n.settle();
      expect(n.rig.sent, isEmpty);
      unawaited(n.shutdown.start(mount: ShutdownMount.leave, then: ShutdownThen.keepOn));
      n.settle();
      expect(n.rig.sent, ['start leave keepOn']);
    }));
  });

  group('the rig\'s answer', () {
    test('how a run ends for the computer, also from a rig that does not say', () {
      EndNightStatus of(Map<String, dynamic> json) => EndNightStatus.fromJson(json);
      for (final then in ShutdownThen.values) {
        expect(of(_status('running', then: then)).then, then);
      }
      expect(of(_status('running')..remove('shut_down_host')).then, ShutdownThen.shutDown);
      expect(of(_status('idle', run: null)).then, ShutdownThen.shutDown, reason: 'nothing ran yet');
    });

    test('an older daemon has no host_actions', () {
      expect(EndNightStatus.fromJson(_status('idle', can: null)).hostActions, isNull);
      expect(EndNightStatus.fromJson(_status('idle', can: const [])).hostActions, isEmpty);
    });

    test('the computer goes down from the moment a cancel is no longer taken', () {
      EndNightStatus at(String state, String stepState, {required bool cancellable}) =>
          EndNightStatus.fromJson(
            _status('running', step: 'host_poweroff', stepState: stepState, cancellable: cancellable),
          );
      expect(at('running', 'running', cancellable: true).hostGoesDown, isFalse);
      expect(at('running', 'running', cancellable: false).hostGoesDown, isTrue);
      expect(at('complete', 'done', cancellable: false).hostGoesDown, isTrue);
      expect(at('stopped', 'failed', cancellable: false).hostGoesDown, isFalse);
    });
  });
}
