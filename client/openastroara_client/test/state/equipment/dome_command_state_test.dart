import 'package:fake_async/fake_async.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openastroara/models/discovered_device.dart';
import 'package:openastroara/models/dome_status.dart';
import 'package:openastroara/models/equipment_device_status.dart';
import 'package:openastroara/models/sequence/sequence_summary.dart';
import 'package:openastroara/models/ws_event.dart';
import 'package:openastroara/services/equipment_device_api.dart';
import 'package:openastroara/state/equipment/device_command_state.dart';
import 'package:openastroara/state/equipment/dome_command_state.dart';
import 'package:openastroara/state/equipment/dome_shutter_state.dart';
import 'package:openastroara/state/equipment/dome_state.dart';
import 'package:openastroara/state/sequencer/sequence_list_state.dart';
import 'package:openastroara/state/ws/ws_providers.dart';

DomeStatus _dome({
  String runtime = 'idle',
  double? azimuth = 212,
  bool open = false,
  bool parked = false,
  bool home = false,
  EquipmentConnectionState state = EquipmentConnectionState.connected,
}) => DomeStatus(
  deviceId: 'dome',
  name: 'ScopeDome',
  connectionState: state,
  capabilities: null,
  runtimeState: runtime,
  azimuthDeg: azimuth,
  shutterOpen: open,
  atHome: home,
  parked: parked,
);

/// A dome the test moves by hand; [answer] is what every command returns.
class _Dome extends DomeNotifier {
  _Dome(this.start);
  final DomeStatus start;
  final sent = <String>[];
  bool answer = true;
  Object? error;

  /// What a refresh reads; null reads nothing new.
  DomeStatus? onRefresh;
  Duration refreshTakes = Duration.zero;

  @override
  Future<DomeStatus?> build() async => start;

  Future<bool> _call(String name) async {
    sent.add(name);
    if (error case final e?) throw e;
    return answer;
  }

  @override
  Future<bool> openShutter() => _call('open');
  @override
  Future<bool> closeShutter() => _call('close');
  @override
  Future<bool> park() => _call('park');
  @override
  Future<bool> findHome() => _call('home');
  @override
  Future<bool> slew(double targetAzimuthDeg) => _call('slew $targetAzimuthDeg');
  @override
  Future<bool> abortSlew() => _call('abort');

  @override
  Future<void> refresh([client]) async {
    if (refreshTakes > Duration.zero) await Future<void>.delayed(refreshTakes);
    if (onRefresh case final s?) state = AsyncData(s);
  }

  void report(DomeStatus? s) => state = AsyncData(s);
}

/// A rig that takes its time over a move: the real dome notifier runs over it.
class _SlowRig implements EquipmentDeviceClient<DomeStatus> {
  _SlowRig(FakeAsync async) {
    c = ProviderContainer(
      overrides: [
        domeApiProvider.overrideWithValue(this),
        wsEventsProvider.overrideWith((ref) => const Stream<WsEvent>.empty()),
        sequenceRunStateProvider.overrideWith(() => _Run(false)),
      ],
    );
    addTearDown(c.dispose);
    c.listen(domeProvider, (_, _) {});
    c.listen(domeCommandProvider, (_, _) {});
    async.flushMicrotasks();
  }

  late final ProviderContainer c;
  Duration answerTakes = Duration.zero;
  Duration readTakes = Duration.zero;
  Object? error;
  DomeStatus reads = _dome();
  final got = <String>[];

  /// What the one who asked was told.
  final told = <Object?>[];

  DeviceCommand<DomeTarget> get now => c.read(domeCommandProvider);

  void askPark() => c
      .read(domeCommandProvider.notifier)
      .request(
        DomeTarget.park,
        onSent: () => told.add('sent'),
        onRefused: (refusal, error) => told.add((refusal, error)),
      );

  @override
  Future<DomeStatus?> getStatus() async {
    final s = reads; // as it stood when the read was asked for
    if (readTakes > Duration.zero) await Future<void>.delayed(readTakes);
    return s;
  }

  @override
  Future<void> command(String subpath, [Map<String, dynamic>? body]) async {
    got.add(subpath);
    if (subpath == 'abort') return;
    await Future<void>.delayed(answerTakes);
    if (error case final e?) throw e;
  }

  @override
  Future<void> connect(DiscoveredDevice device) async {}
  @override
  Future<void> disconnect() async {}
  @override
  Future<void> forget() async {}
  @override
  void close() {}
}

/// Shutter times kept in memory, not on disk.
class _Times extends DomeShutterTimesService {
  final times = <String, double>{};
  @override
  Future<Map<String, double>> load() async => {};
  @override
  Future<void> save(Map<String, double> next) async => times.addAll(next);
}

class _Run extends SequenceRunStateNotifier {
  _Run(this.running, {this.fails = false});
  final bool running;
  final bool fails;
  @override
  Future<SequenceRunStateInfo?> build() async {
    if (fails) throw StateError('run state unreadable');
    return running
        ? const SequenceRunStateInfo(
            runId: 'r',
            state: SequenceRunState.running,
          )
        : null;
  }
}

/// A rig with one dome and, listening to the module, one window.
class _Rig {
  _Rig(
    FakeAsync async, {
    DomeStatus? dome,
    bool planRunning = false,
    bool runReadFails = false,
  }) : dome = _Dome(dome ?? _dome()) {
    c = ProviderContainer(
      overrides: [
        domeProvider.overrideWith(() => this.dome),
        domeShutterTimesServiceProvider.overrideWithValue(times),
        sequenceRunStateProvider.overrideWith(
          () => _Run(planRunning, fails: runReadFails),
        ),
      ],
    );
    addTearDown(c.dispose);
    c.listen(domeProvider, (_, _) {});
    window = c.listen(domeCommandProvider, (_, _) {});
    async.flushMicrotasks();
  }

  final _Dome dome;
  final times = _Times();
  late final ProviderContainer c;
  late final ProviderSubscription<DeviceCommand<DomeTarget>> window;

  DomeCommandNotifier get cmd => c.read(domeCommandProvider.notifier);
  DeviceCommand<DomeTarget> get now => c.read(domeCommandProvider);
}

void main() {
  test('a park with no plan running is sent at once and lands when the dome reads parked', () {
    fakeAsync((async) {
      final rig = _Rig(async);
      rig.cmd.request(DomeTarget.park);
      async.flushMicrotasks();
      expect(rig.dome.sent, ['park']);
      expect(rig.now.inFlight, DomeTarget.park);
      rig.dome.report(_dome(runtime: 'slewing', azimuth: 100));
      expect(rig.now.phase, DeviceCommandPhase.moving);
      rig.dome.report(_dome(runtime: 'parked', azimuth: 0, parked: true));
      expect(rig.now.phase, DeviceCommandPhase.landed);
      expect(rig.now.refusal, isNull);
    });
  });

  for (final (target, sent, before, there) in [
    (DomeTarget.open, 'open', _dome(), _dome(open: true)),
    (DomeTarget.close, 'close', _dome(open: true), _dome()),
    (DomeTarget.park, 'park', _dome(), _dome(parked: true)),
    (DomeTarget.home, 'home', _dome(), _dome(home: true)),
    (const DomeTarget.turn(1), 'slew 1.0', _dome(), _dome(azimuth: 359.5)),
  ]) {
    test('a fast dome that no read sees moving lands: $sent', () {
      fakeAsync((async) {
        final rig = _Rig(async, dome: before);
        rig.cmd.request(target);
        async.flushMicrotasks();
        expect(rig.dome.sent, [sent]);
        expect(rig.now.phase, DeviceCommandPhase.moving);
        rig.dome.report(there);
        expect(rig.now.phase, DeviceCommandPhase.landed);
      });
    });
  }

  test('while a plan runs a move asks first and sends nothing', () {
    fakeAsync((async) {
      final rig = _Rig(async, planRunning: true);
      rig.cmd.request(DomeTarget.open);
      async.flushMicrotasks();
      expect(rig.now.phase, DeviceCommandPhase.asking);
      expect(rig.dome.sent, isEmpty);
      rig.cmd.cancel();
      async.elapse(const Duration(seconds: 5));
      expect(rig.now.phase, DeviceCommandPhase.idle);
      expect(rig.dome.sent, isEmpty);
    });
  });

  test('Change anyway sends exactly the azimuth asked', () {
    fakeAsync((async) {
      final rig = _Rig(async, planRunning: true);
      rig.cmd.request(const DomeTarget.turn(75));
      async.flushMicrotasks();
      rig.cmd.confirm();
      async.flushMicrotasks();
      expect(rig.dome.sent, ['slew 75.0']);
    });
  });

  test('a run state that cannot be read asks', () {
    fakeAsync((async) {
      final rig = _Rig(async, runReadFails: true);
      rig.cmd.request(DomeTarget.home);
      async.flushMicrotasks();
      expect(rig.now.phase, DeviceCommandPhase.asking);
      expect(rig.dome.sent, isEmpty);
    });
  });

  test(
    'a dome never seen moving fails after 3 s, and the one who asked hears so',
    () {
      fakeAsync((async) {
        final rig = _Rig(async);
        final told = <(DeviceCommandRefusal, Object?)>[];
        rig.cmd.request(
          DomeTarget.park,
          onRefused: (refusal, error) => told.add((refusal, error)),
        );
        async.elapse(const Duration(milliseconds: 2900));
        expect(rig.now.phase, DeviceCommandPhase.moving);
        async.elapse(const Duration(milliseconds: 200));
        expect(rig.now.phase, DeviceCommandPhase.idle);
        expect(told, [(DeviceCommandRefusal.didntMove, null)]);
      });
    },
  );

  test('a shutter still on its way at the 3 s check has not closed: the transit reads closed too', () {
    fakeAsync((async) {
      final rig = _Rig(async, dome: _dome(open: true));
      rig.cmd.request(DomeTarget.close);
      async.elapse(const Duration(milliseconds: 2900));
      // The check's own read is what sees it, not a poll before it.
      rig.dome
        ..refreshTakes = const Duration(milliseconds: 50)
        ..onRefresh = _dome(runtime: 'shutter_moving');
      async.elapse(const Duration(milliseconds: 200));
      expect(rig.now.phase, DeviceCommandPhase.moving);
    });
  });

  test('a dome seen turning gets 300 s', () {
    fakeAsync((async) {
      final rig = _Rig(async);
      rig.cmd.request(DomeTarget.home);
      async.flushMicrotasks();
      rig.dome.report(_dome(runtime: 'slewing', azimuth: 100));
      async.elapse(const Duration(seconds: 302));
      expect(rig.now.phase, DeviceCommandPhase.moving);
      async.elapse(const Duration(seconds: 2));
      expect(rig.now.refusal, DeviceCommandRefusal.didntMove);
    });
  });

  test(
    'a turn that stops away from its azimuth ends with no refusal, not landed',
    () {
      fakeAsync((async) {
        final rig = _Rig(async);
        rig.cmd.request(const DomeTarget.turn(90));
        async.flushMicrotasks();
        rig.dome.report(_dome(runtime: 'slewing', azimuth: 100));
        rig.dome.report(_dome(azimuth: 93));
        expect(rig.now.phase, DeviceCommandPhase.idle);
        expect(rig.now.refusal, isNull);
      });
    },
  );

  test('a Stop ends the move with no question and no refusal', () {
    fakeAsync((async) {
      final rig = _Rig(async, planRunning: true);
      rig.cmd.request(DomeTarget.park);
      async.flushMicrotasks();
      rig.cmd.confirm();
      async.flushMicrotasks();
      rig.dome.abortSlew();
      rig.cmd.stopped();
      async.elapse(const Duration(seconds: 10));
      expect(rig.dome.sent, ['park', 'abort']);
      expect(rig.now.phase, DeviceCommandPhase.idle);
      expect(rig.now.refusal, isNull);
    });
  });

  test(
    'the move survives the window closing: it lands with nobody watching',
    () {
      fakeAsync((async) {
        final rig = _Rig(async);
        rig.cmd.request(DomeTarget.park);
        async.flushMicrotasks();
        rig.window.close();
        // Seen only because the module reads the dome again by itself.
        rig.dome.onRefresh = _dome(runtime: 'slewing', azimuth: 100);
        async.elapse(const Duration(seconds: 30));
        rig.dome.onRefresh = _dome(runtime: 'parked', parked: true);
        async.elapse(const Duration(seconds: 2));
        expect(rig.now.phase, DeviceCommandPhase.landed);
        expect(async.pendingTimers, isEmpty);
      });
    },
  );

  test('a dome that never moves says so after the window closed too', () {
    fakeAsync((async) {
      final rig = _Rig(async);
      final told = <DeviceCommandRefusal>[];
      rig.cmd.request(
        DomeTarget.park,
        onRefused: (refusal, _) => told.add(refusal),
      );
      async.flushMicrotasks();
      rig.window.close();
      async.elapse(const Duration(milliseconds: 3100));
      expect(told, [DeviceCommandRefusal.didntMove]);
    });
  });

  test('a dropped move is busy, a failed one carries its error, and neither counts as sent', () {
    fakeAsync((async) {
      final rig = _Rig(async);
      final told = <(DeviceCommandRefusal, Object?)>[];
      var sent = 0;
      void ask() => rig.cmd.request(
        DomeTarget.home,
        onSent: () => sent++,
        onRefused: (refusal, error) => told.add((refusal, error)),
      );
      rig.dome.answer = false;
      ask();
      async.flushMicrotasks();
      final jammed = StateError('jammed');
      rig.dome.error = jammed;
      ask();
      async.flushMicrotasks();
      expect(told, [
        (DeviceCommandRefusal.busy, null),
        (DeviceCommandRefusal.failed, jammed),
      ]);
      expect(sent, 0);
      rig.dome
        ..answer = true
        ..error = null;
      ask();
      async.flushMicrotasks();
      expect(sent, 1);
    });
  });

  test('a rig that does not answer is what is said, not that the dome stood still', () {
    fakeAsync((async) {
      final silent = StateError('the rig did not answer');
      final rig = _SlowRig(async)
        ..answerTakes = const Duration(seconds: 5)
        ..error = silent
        ..askPark();
      async.elapse(const Duration(milliseconds: 4900));
      expect(rig.now.inFlight, DomeTarget.park);
      async.elapse(const Duration(seconds: 10));
      expect(rig.told, [(DeviceCommandRefusal.failed, silent)]);
    });
  });

  test('a dome that turns before its rig answers after 4 s is followed until it parks', () {
    fakeAsync((async) {
      final rig = _SlowRig(async)
        ..answerTakes = const Duration(seconds: 4)
        ..askPark();
      async.flushMicrotasks();
      rig.reads = _dome(runtime: 'slewing', azimuth: 100);
      async.elapse(const Duration(seconds: 30));
      expect(rig.now.inFlight, DomeTarget.park);
      rig.reads = _dome(runtime: 'parked', azimuth: 0, parked: true);
      async.elapse(const Duration(seconds: 2));
      expect(rig.now.phase, DeviceCommandPhase.landed);
      expect(rig.told, ['sent']);
    });
  });

  test('the 3 s to start moving run from the answer, not from the tap', () {
    fakeAsync((async) {
      final rig = _SlowRig(async)
        ..answerTakes = const Duration(seconds: 4)
        ..askPark();
      async.elapse(const Duration(milliseconds: 6900));
      expect(rig.now.inFlight, DomeTarget.park);
      async.elapse(const Duration(milliseconds: 200));
      expect(rig.told, ['sent', (DeviceCommandRefusal.didntMove, null)]);
    });
  });

  test('on a slow link the 3 s check goes by a new reading, not by one asked for before the dome turned', () {
    for (final takes in const [300, 1000, 1600, 2000, 4000]) {
      fakeAsync((async) {
        final rig = _SlowRig(async)
          ..readTakes = Duration(milliseconds: takes)
          ..askPark();
        async.elapse(const Duration(milliseconds: 500));
        rig.reads = _dome(runtime: 'slewing', azimuth: 100);
        async.elapse(const Duration(seconds: 60));
        expect(rig.told, ['sent'], reason: 'reads take $takes ms');
        expect(rig.now.inFlight, DomeTarget.park);
        rig.reads = _dome(runtime: 'parked', azimuth: 0, parked: true);
        async.elapse(const Duration(seconds: 20));
        expect(rig.now.phase, DeviceCommandPhase.landed);
      });
    }
  });

  test('Stop reaches the rig while the move or its re-read is still out', () {
    for (final tapped in const [200, 600]) {
      fakeAsync((async) {
        final rig = _SlowRig(async)
          ..answerTakes = const Duration(milliseconds: 400)
          ..readTakes = const Duration(milliseconds: 400)
          ..askPark();
        async.elapse(Duration(milliseconds: tapped));
        bool? stopped;
        rig.c.read(domeProvider.notifier).abortSlew().then((s) => stopped = s);
        async.flushMicrotasks();
        expect(rig.got, ['park', 'abort'], reason: 'at $tapped ms');
        expect(stopped, isTrue);
      });
    }
  });

  test('a Stop reads the dome again at once', () {
    fakeAsync((async) {
      final rig = _SlowRig(async);
      rig.reads = _dome(azimuth: 190);
      rig.c.read(domeProvider.notifier).abortSlew();
      async.flushMicrotasks();
      expect(rig.c.read(domeProvider).value?.azimuthDeg, 190);
    });
  });

  test('the answer of a move that was stopped says nothing', () {
    for (final error in [null, StateError('the rig did not answer')]) {
      fakeAsync((async) {
        final rig = _SlowRig(async)
          ..answerTakes = const Duration(seconds: 1)
          ..error = error
          ..askPark();
        async.elapse(const Duration(milliseconds: 200));
        rig.c.read(domeCommandProvider.notifier).stopped();
        async.elapse(const Duration(seconds: 10));
        expect(rig.told, isEmpty, reason: 'answered with $error');
        expect(rig.now.phase, DeviceCommandPhase.idle);
      });
    }
  });

  test('a 3 s check that reads the dome past a Stop does not judge the next move', () {
    fakeAsync((async) {
      final rig = _Rig(async);
      rig.dome.refreshTakes = const Duration(seconds: 1);
      rig.cmd.request(DomeTarget.park);
      async.elapse(const Duration(milliseconds: 3100));
      rig.cmd.stopped();
      rig.cmd.request(DomeTarget.home);
      async.elapse(const Duration(milliseconds: 1500));
      expect(rig.now.inFlight, DomeTarget.home);
    });
  });

  test('a dome that goes away ends the move with nothing to say', () {
    fakeAsync((async) {
      final rig = _Rig(async);
      rig.cmd.request(DomeTarget.park);
      async.flushMicrotasks();
      rig.dome.report(_dome(state: EquipmentConnectionState.disconnected));
      expect(rig.now.phase, DeviceCommandPhase.idle);
      expect(rig.now.refusal, isNull);
    });
  });

  test(
    'a close that ends in a fault has not landed, though it reads closed',
    () {
      fakeAsync((async) {
        final rig = _Rig(async, dome: _dome(open: true));
        rig.cmd.request(DomeTarget.close);
        async.flushMicrotasks();
        rig.dome.report(_dome(runtime: 'shutter_moving'));
        rig.dome.report(_dome(runtime: 'error'));
        expect(rig.now.phase, DeviceCommandPhase.idle);
        expect(rig.now.refusal, isNull, reason: 'the fault is what shows');
      });
    },
  );

  test('a close that faults at once fails after 3 s', () {
    fakeAsync((async) {
      final rig = _Rig(async, dome: _dome(open: true));
      rig.cmd.request(DomeTarget.close);
      async.flushMicrotasks();
      rig.dome.report(_dome(runtime: 'error'));
      async.elapse(const Duration(milliseconds: 3100));
      expect(rig.now.refusal, DeviceCommandRefusal.didntMove);
    });
  });

  test('closing a faulted shutter to clear the fault is followed until it reads closed', () {
    fakeAsync((async) {
      final rig = _Rig(async, dome: _dome(runtime: 'error'));
      rig.cmd.request(DomeTarget.close);
      async.flushMicrotasks();
      // A poll that still reads the old fault.
      rig.dome.report(_dome(runtime: 'error', azimuth: 212.05));
      expect(rig.now.phase, DeviceCommandPhase.moving);
      rig.dome.report(_dome());
      expect(rig.now.phase, DeviceCommandPhase.landed);
    });
  });

  test('a faulted shutter hides that the dome turns: its azimuth shows it', () {
    fakeAsync((async) {
      final rig = _Rig(async, dome: _dome(runtime: 'error'));
      rig.cmd.request(DomeTarget.park);
      async.flushMicrotasks();
      rig.dome.report(_dome(runtime: 'error', azimuth: 190));
      async.elapse(const Duration(seconds: 60));
      expect(rig.now.phase, DeviceCommandPhase.moving);
      rig.dome.report(_dome(runtime: 'error', azimuth: 0, parked: true));
      expect(rig.now.phase, DeviceCommandPhase.landed);
    });
  });

  test("an open that is taken starts the shutter's clock; one that is refused does not", () {
    for (final refused in [false, true]) {
      fakeAsync((async) {
        final rig = _Rig(async)..dome.answer = !refused;
        rig.c.listen(domeShutterProvider, (_, _) {});
        async.flushMicrotasks();
        rig.cmd.request(DomeTarget.open);
        async.elapse(const Duration(seconds: 1));
        rig.dome.report(_dome(runtime: 'shutter_moving'));
        async.elapse(const Duration(seconds: 20));
        rig.dome.report(_dome(open: true));
        async.flushMicrotasks();
        expect(
          rig.times.times.keys,
          refused ? isEmpty : ['dome'],
          reason: refused ? 'somebody else moved it' : 'timed from the tap',
        );
      }, initialTime: DateTime(2026));
    }
  });
}
