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
import 'package:openastroara/state/launch_gate_state.dart';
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
  bool restart = false,
  List<String>? can = const ['shut_down', 'restart'],
}) {
  final ids = [
    'abort_run',
    'stop_tracking',
    'warm_cooler',
    restart ? 'host_restart' : 'host_poweroff',
  ];
  final at = step == null ? -1 : ids.indexOf(step);
  return {
    'state': state,
    'run_id': run,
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
  };
}

/// The rig's answers: [now] is what its status says.
class _Rig implements EndNightApi {
  Map<String, dynamic> now = _status('idle', run: null, cancellable: false);
  Object? fails;
  Completer<void>? holds;
  final sent = <String>[];
  var _run = 0;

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
    required bool restart,
  }) {
    sent.add('start ${mount.name}${restart ? ' restart' : ''}');
    if (fails == null) {
      now = _status('running', run: 'r${++_run}', step: 'abort_run', restart: restart);
    }
    return _answer();
  }

  @override
  Future<EndNightStatus> cancel() {
    sent.add('cancel');
    now = {...now, 'cancel_requested': true};
    return _answer();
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
    unawaited(shutdown.start(mount: ShutdownMount.leave, restart: restart));
    settle();
    final last = restart ? 'host_restart' : 'host_poweroff';
    rig.now = _status(
      'running',
      run: run,
      step: last,
      cancellable: false,
      restart: restart,
    );
    hear('running', run: run, step: last, stepState: 'running', cancellable: false);
  }

  void end() {
    container.dispose();
    async.flushTimers();
  }
}

void _night(String name, void Function(_Night) body) => test(
  name,
  () => fakeAsync((async) {
    final night = _Night(async);
    body(night);
    night.end();
  }),
);

void main() {
  _night('opening the window sends nothing', (n) {
    n.shutdown.show();
    n.settle();
    expect(n.state.open, isTrue);
    expect(n.state.stage, ShutdownStage.ask);
    expect(n.state.status!.hostActions, {'shut_down', 'restart'});
    expect(n.rig.sent, isEmpty);
  });

  _night('a start names the mount choice, and the steps follow the events', (n) {
    n.shutdown.show();
    unawaited(n.shutdown.start(mount: ShutdownMount.leave, restart: false));
    n.settle();
    expect(n.rig.sent, ['start leave']);
    expect(n.state.stage, ShutdownStage.steps);
    n.hear('running', step: 'abort_run', stepState: 'done');
    n.hear('running', step: 'stop_tracking', stepState: 'running');
    expect(n.state.status!.stateOf('abort_run'), EndNightStepState.done);
    expect(n.state.status!.stateOf('stop_tracking'), EndNightStepState.running);
  });

  _night('closing the window does not stop it, and it opens again when the computer goes down', (n) {
    n.shutdown.show();
    unawaited(n.shutdown.start(mount: ShutdownMount.leave, restart: false));
    n.settle();
    n.shutdown.hide();
    expect(n.state.open, isFalse);
    expect(n.state.rigLeaves, isTrue);
    expect(n.rig.sent, ['start leave']);
    n.hear('running', step: 'host_poweroff', stepState: 'running', cancellable: false);
    expect(n.state.open, isTrue);
    expect(n.state.stage, ShutdownStage.goingDown);
  });

  _night('one that another device started is followed, without a window', (n) {
    n.rig.now = _status('running', step: 'warm_cooler');
    n.hear('running', step: 'warm_cooler', stepState: 'running');
    expect(n.state.stage, ShutdownStage.steps);
    expect(n.state.open, isFalse);
  });

  _night('a link that comes back shows where the rig is by then', (n) {
    n.shutdown.show();
    unawaited(n.shutdown.start(mount: ShutdownMount.leave, restart: false));
    n.settle();
    n.link(false);
    n.async.elapse(const Duration(minutes: 10));
    expect(n.state.stage, ShutdownStage.steps, reason: 'the rig goes on by itself');
    n.rig.now = _status('running', step: 'warm_cooler');
    n.link(true);
    expect(n.state.status!.stateOf('warm_cooler'), EndNightStepState.running);
  });

  _night('a link lost in the middle of the steps never ends in "safe"', (n) {
    n.shutdown.show();
    unawaited(n.shutdown.start(mount: ShutdownMount.leave, restart: false));
    n.settle();
    n.link(false);
    n.async.elapse(kShutdownUnheard - const Duration(minutes: 1));
    expect(n.state.stage, ShutdownStage.steps);
    n.async.elapse(const Duration(minutes: 2));
    expect(n.state.rigLeaves, isFalse, reason: 'a lost link counts as one again');
  });

  _night('the power may go only after the rig was off the network for long enough', (n) {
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
  });

  _night('a rig that still answers after two minutes did not shut down', (n) {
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
  });

  _night('a dead event link is no rig that still answers: it is asked, and then waited for', (n) {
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
  });

  _night('a rig that missed one answer and then answers did not shut down', (n) {
    n.goDown();
    n.rig.fails = DioException(requestOptions: RequestOptions());
    n.async.elapse(kShutdownStillUp + const Duration(seconds: 1));
    expect(n.state.stage, ShutdownStage.gone);
    n.rig.fails = null;
    n.async.elapse(const Duration(seconds: 4));
    expect(n.state.stage, ShutdownStage.notDown);
  });

  _night('an error the rig answers with is an answer: it is not gone', (n) {
    n.goDown();
    final asked = RequestOptions();
    n.rig.fails = DioException(
      requestOptions: asked,
      response: Response(requestOptions: asked, statusCode: 500),
    );
    n.async.elapse(kShutdownStillUp + kShutdownHaltWait * 2);
    expect(n.state.stage, ShutdownStage.goingDown);
  });

  _night('a restart over a dead event link is back once the rig answers', (n) {
    n.goDown(restart: true);
    n.rig.fails = DioException(requestOptions: RequestOptions());
    n.async.elapse(kShutdownStillUp + const Duration(seconds: 30));
    expect(n.state.stage, ShutdownStage.gone);
    n.rig
      ..fails = null
      ..now = _status('idle', run: null, cancellable: false);
    n.async.elapse(const Duration(seconds: 4));
    expect(n.state.stage, ShutdownStage.back);
  });

  _night('back in front, the app asks the rig at once', (n) {
    n.goDown();
    n.rig.fails = DioException(requestOptions: RequestOptions());
    n.shutdown.resumed();
    n.settle();
    expect(n.state.stage, ShutdownStage.gone);
  });

  _night('a read that failed is no news once the next one is answered', (n) {
    n.shutdown.show();
    unawaited(n.shutdown.start(mount: ShutdownMount.leave, restart: false));
    n.settle();
    n.rig.fails = DioException(requestOptions: RequestOptions());
    n.shutdown.resumed();
    n.settle();
    expect(n.state.error, isNotNull);
    n.rig.fails = null;
    n.async.elapse(const Duration(seconds: 4));
    expect(n.state.stage, ShutdownStage.steps);
    expect(n.state.error, isNull);
  });

  _night('another rig at the address since the last answer is never told to start', (n) {
    n.shutdown.show();
    n.settle();
    n.link(false);
    n.rig
      ..now = _status('idle', run: null, cancellable: false, can: null)
      ..holds = Completer();
    n.link(true); // its first answer is still on its way
    unawaited(n.shutdown.start(mount: ShutdownMount.leave, restart: false));
    n.settle();
    n.rig.holds!.complete();
    n.settle();
    expect(n.rig.sent, isEmpty);
    expect(n.state.status!.hostActions, isNull, reason: 'the window now says why');
  });

  _night('nothing is started on an old answer while the rig gives no new one', (n) {
    n.shutdown.show();
    n.settle();
    n.link(false);
    n.rig.fails = DioException(requestOptions: RequestOptions());
    n.link(true);
    unawaited(n.shutdown.start(mount: ShutdownMount.leave, restart: false));
    n.settle();
    expect(n.rig.sent, isEmpty);
    expect(n.state.error, isNotNull);
  });

  _night('a rig that did not go down is never "safe", also when its link is lost later', (n) {
    n.goDown();
    n.async.elapse(kShutdownStillUp + const Duration(seconds: 1));
    n.link(false);
    n.async.elapse(const Duration(minutes: 10));
    expect(n.state.stage, ShutdownStage.notDown);
  });

  _night('a link that another device took over is no rig that went away', (n) {
    n.goDown();
    n.takenOver = true;
    n.container.invalidate(wsConnectionStateProvider);
    n.settle();
    n.link(false);
    n.async.elapse(const Duration(minutes: 10));
    expect(n.state.stage, ShutdownStage.steps);
  });

  _night('a lost link of a moment does not start the two minutes anew', (n) {
    n.goDown();
    n.link(false);
    n.async.elapse(const Duration(seconds: 20));
    n.link(true);
    expect(n.state.stage, ShutdownStage.goingDown);
    expect(n.state.open, isTrue);
    n.async.elapse(kShutdownStillUp - const Duration(seconds: 19));
    expect(n.state.stage, ShutdownStage.notDown);
  });

  _night('a rig that comes back before or after "safe" did not shut down', (n) {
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
  });

  _night('closed after "safe", the next night begins as always', (n) {
    n.goDown();
    n.link(false);
    n.async.elapse(kShutdownHaltWait * 2);
    n.shutdown.hide();
    expect(n.state.rigLeaves, isFalse);
    n.rig.now = _status('idle', run: null, cancellable: false);
    n.link(true);
    expect(n.state.stage, ShutdownStage.ask);
    expect(n.state.open, isFalse);
  });

  _night('a restart ends with the rig back, and never with "safe"', (n) {
    n.goDown(restart: true);
    expect(n.rig.sent, ['start leave restart']);
    n.link(false);
    n.async.elapse(kShutdownHaltWait * 2);
    expect(n.state.stage, ShutdownStage.gone);
    n.rig.now = _status('idle', run: null, cancellable: false);
    n.link(true);
    expect(n.state.stage, ShutdownStage.back);
    expect(n.state.rigLeaves, isFalse);
  });

  _night('a restart that takes too long says so, and still hears the rig', (n) {
    n.goDown(restart: true);
    n.link(false);
    n.async.elapse(kShutdownRestartWait + const Duration(seconds: 1));
    expect(n.state.stage, ShutdownStage.overdue);
    n.rig.now = _status('idle', run: null, cancellable: false);
    n.link(true);
    expect(n.state.stage, ShutdownStage.back);
  });

  _night('a rig that is back but does not answer its first question is asked again', (n) {
    n.goDown(restart: true);
    n.link(false);
    n.rig.now = _status('idle', run: null, cancellable: false);
    n.rig.fails = StateError('not yet');
    n.link(true);
    expect(n.state.stage, ShutdownStage.gone);
    n.rig.fails = null;
    n.async.elapse(const Duration(seconds: 4));
    expect(n.state.stage, ShutdownStage.back);
  });

  _night('a shutdown the rig ended by itself is told, also with the window closed', (n) {
    n.shutdown.show();
    unawaited(n.shutdown.start(mount: ShutdownMount.home, restart: false));
    n.settle();
    n.shutdown.hide();
    n.hear('running', step: 'stop_tracking', stepState: 'failed');
    n.hear('stopped', cancellable: false);
    expect(n.state.stage, ShutdownStage.stopped);
    expect(n.state.open, isTrue);
  });

  _night('a computer that refuses the last step stays on, and is not "going down"', (n) {
    n.goDown();
    n.hear('running', step: 'host_poweroff', stepState: 'failed', cancellable: false);
    n.hear('stopped', cancellable: false);
    expect(n.state.stage, ShutdownStage.stopped);
    n.async.elapse(const Duration(minutes: 5));
    expect(n.state.stage, ShutdownStage.stopped);
  });

  _night('a cancel is said to whoever looks, and needs no window otherwise', (n) {
    n.shutdown.show();
    unawaited(n.shutdown.start(mount: ShutdownMount.leave, restart: false));
    n.settle();
    unawaited(n.shutdown.cancel());
    n.settle();
    expect(n.rig.sent.last, 'cancel');
    expect(n.state.status!.cancelRequested, isTrue);
    n.hear('cancelled', cancellable: false);
    expect(n.state.stage, ShutdownStage.cancelled);
    n.shutdown.hide();

    unawaited(n.shutdown.start(mount: ShutdownMount.leave, restart: false));
    n.settle();
    expect(n.state.stage, ShutdownStage.steps, reason: 'a new start is a new one');
  });

  _night('a cancel with the window closed leaves no window behind', (n) {
    n.rig.now = _status('running', step: 'warm_cooler');
    n.hear('running', step: 'warm_cooler', stepState: 'running');
    n.hear('cancelled', cancellable: false);
    expect(n.state.stage, ShutdownStage.ask);
    expect(n.state.open, isFalse);
  });

  _night('a start that the rig refuses says why, and shows the one that runs', (n) {
    n.shutdown.show();
    n.settle();
    n.rig.fails = DioException(requestOptions: RequestOptions());
    unawaited(n.shutdown.start(mount: ShutdownMount.leave, restart: false));
    n.settle();
    expect(n.state.error, isA<DioException>());
    expect(n.state.sending, isFalse);
    expect(n.state.stage, ShutdownStage.ask);

    n.rig.holds = Completer();
    n.rig.fails = const Refusal(
      cause: RefusalCause.endNightInProgress,
      reason: 'end-night-in-progress',
      detail: null,
    );
    unawaited(n.shutdown.start(mount: ShutdownMount.leave, restart: false));
    n.settle();
    n.rig.holds!.complete();
    n.rig.now = _status('running', step: 'warm_cooler');
    Future(() => n.rig.fails = null);
    n.async.elapse(const Duration(seconds: 4));
    expect(n.state.stage, ShutdownStage.steps);
  });

  _night('an event during a read is not undone by the older answer', (n) {
    n.shutdown.show();
    unawaited(n.shutdown.start(mount: ShutdownMount.leave, restart: false));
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
  });

  _night('the full UI does not go back to the profile screen while the rig leaves', (n) {
    n.container.read(profileGatePassedProvider.notifier).pass();
    n.container.listen(rigUnreachableReturnProvider, (_, _) {});
    n.goDown();
    n.link(false);
    n.async.elapse(const Duration(minutes: 3));
    expect(n.container.read(profileGatePassedProvider), isTrue);
    // Done with it: the lost link counts again.
    n.shutdown.hide();
    n.settle();
    n.async.elapse(rigUnreachableGrace + const Duration(seconds: 1));
    expect(n.container.read(profileGatePassedProvider), isFalse);
  });

  group('the rig\'s answer', () {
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
