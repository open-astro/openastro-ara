import 'dart:async';
import 'dart:math' show Random;

import 'package:fake_async/fake_async.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openastroara/models/safety_verdict.dart';
import 'package:openastroara/models/server.dart';
import 'package:openastroara/models/sequence/sequence_summary.dart';
import 'package:openastroara/models/ws_event.dart';
import 'package:openastroara/services/safety_verdict_api.dart';
import 'package:openastroara/state/alarm/flip_alert_state.dart';
import 'package:openastroara/state/alarm/local_emergency_stop_state.dart';
import 'package:openastroara/state/alarm/safety_alarm_state.dart';
import 'package:openastroara/state/rig_prompts_state.dart';
import 'package:openastroara/state/saved_server_state.dart';

import '../../support/flip_alert_rig.dart';

class _Verdict implements SafetyVerdictClient {
  SafetyVerdict? answer = const SafetyVerdict(SafetyVerdictState.safe);
  Object? error;
  int reads = 0;

  /// The next answer is held until this completes, when set.
  Completer<void>? gate;

  @override
  Future<SafetyVerdict?> read() async {
    reads++;
    final (now, fails) = (answer, error);
    await gate?.future;
    if (fails != null) throw fails;
    return now;
  }

  @override
  void close() {}
}

/// The rig that the app is on.
class _Server extends Notifier<AraServer?> {
  @override
  AraServer? build() => const AraServer(hostname: 'pier.local', port: 5555, uuid: 'a');
  void set(AraServer? server) => state = server;
}

final _server = NotifierProvider(_Server.new);
const _sameRig = AraServer(hostname: '10.0.0.7', port: 5555, uuid: 'a');
const _otherRig = AraServer(hostname: '10.0.0.8', port: 5555, uuid: 'b');

const _safe = SafetyVerdict(SafetyVerdictState.safe);
const _unknown = SafetyVerdict(SafetyVerdictState.unknown);
SafetyVerdict _unsafe([
  int hour = 2,
  String why = 'wind 54 km/h over the 36 km/h limit',
]) => SafetyVerdict(
  SafetyVerdictState.unsafe,
  reasons: [why],
  since: DateTime.utc(2026, 12, 15, hour),
);

/// The payload of a `safety.unsafe` for the spell that began at [hour].
Map<String, dynamic> _rain(int hour) => {
  'reasons': ['rain'],
  'since': DateTime.utc(2026, 12, 15, hour).toIso8601String(),
};

/// The module on its own, with no device to ask.
class _Prompts extends RigPromptsNotifier {
  @override
  List<RigPrompt> build() => const [];
}

typedef _Rig = ({
  FakeAsync async,
  FlipRig rig,
  _Verdict verdict,
  ProviderContainer c,
});

extension on _Rig {
  SafetyAlarmState get alarm => c.read(safetyAlarmProvider);
  SafetyAlarmController get controller => c.read(safetyAlarmProvider.notifier);

  /// What the person is told of the stops this app missed, by their time.
  List<DateTime> get missedStops => [
    for (final p in c.read(rigPromptsProvider))
      if (p.kind == RigPromptKind.emergencyStopMissed) p.at!,
  ];

  void settle() {
    for (var i = 0; i < 4; i++) {
      async.elapse(Duration.zero);
    }
  }

  void send(
    String type, {
    Map<String, dynamic> payload = const {},
    bool replayed = false,
  }) {
    rig.send(type, payload, replayed);
    settle();
  }

  /// A live `safety.unsafe` that began at [hour], ringing.
  void ringsLive([int hour = 2]) {
    send('safety.unsafe', payload: _rain(hour));
    async.elapse(const Duration(seconds: 5));
    expect(alarm.ringing, isTrue);
  }

  /// The app comes back on a link that is dead and does not know it yet.
  void readsOnReturn(SafetyVerdict answer) {
    verdict.answer = answer;
    unawaited(controller.readFromRig());
    settle();
  }

  void drop() {
    rig.link(c, false);
    settle();
  }

  void comeBack() {
    rig.link(c, true);
    settle();
  }

  void gap() {
    drop();
    comeBack();
  }

  void moveTo(AraServer server) {
    drop();
    c.read(_server.notifier).set(null);
    settle();
    c.read(_server.notifier).set(server);
    comeBack();
  }
}

/// #2467 — events are missed while the app is away. The alarm then follows the
/// rig's own verdict, and no answer changes nothing.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  void run(
    void Function(_Rig r) body, {
    SafetyVerdict? verdict = _safe,
    void Function(FlipRig rig)? before,
  }) => fakeAsync((async) {
    final rig = FlipRig();
    before?.call(rig);
    final api = _Verdict()..answer = verdict;
    final c = ProviderContainer(
      overrides: [
        ...rig.overrides,
        rigPromptsProvider.overrideWith(_Prompts.new),
        safetyVerdictApiProvider.overrideWithValue(api),
        activeServerProvider.overrideWith((ref) => ref.watch(_server)),
      ],
    );
    c.listen(safetyAlarmProvider, (_, _) {});
    c.read(safetyAlarmProvider.notifier).playerFactory = () => rig.player;
    final r = (async: async, rig: rig, verdict: api, c: c);
    r.settle();
    body(r);
    c.dispose();
    r.settle();
  });

  for (final (what, state, rings) in [
    ('a paused plan rings', SequenceRunState.paused, true),
    ('a finished plan stays silent', SequenceRunState.completed, false),
  ]) {
    test(
      'a start on an unsafe rig shows the alarm at once, and with $what',
      () {
        run(
          verdict: _unsafe(),
          before: (rig) => rig.sequences.items = [
            SequenceListItem(id: 's1', currentRunState: state),
          ],
          (r) {
            expect(r.alarm.pending, isTrue);
            expect(r.alarm.reason, contains('wind'));
            expect(r.alarm.since, DateTime.utc(2026, 12, 15, 2));
            r.async.elapse(const Duration(seconds: 4));
            expect(r.rig.player.calls, isEmpty, reason: 'the usual delay');
            r.async.elapse(const Duration(minutes: 1));
            expect(r.alarm.ringing, rings);
            expect(r.rig.player.calls, hasLength(rings ? 1 : 0));
            expect(r.alarm.showing, isTrue);
          },
        );
      },
    );
  }

  test('the alarm shows before the rig has listed its plans', () {
    late final Completer<void> gate;
    run(
      verdict: _unsafe(),
      before: (rig) => rig.sequences
        ..items = const [
          SequenceListItem(id: 's1', currentRunState: SequenceRunState.running),
        ]
        ..listGate = gate = Completer<void>(),
      (r) {
        expect((r.alarm.pending, r.alarm.quiet), (true, true));
        gate.complete();
        r.settle();
        expect((r.alarm.pending, r.alarm.quiet), (true, false));
      },
    );
  });

  test('a silent alarm gets its tone from a gap, and from a stop on another device', () {
    for (final louder in [
      (_Rig r) => r.gap(),
      (_Rig r) => r.send('safety.emergency_stop'),
    ]) {
      run(verdict: _unsafe(), (r) {
        r.async.elapse(const Duration(minutes: 1));
        expect(r.alarm.ringing, isFalse);
        louder(r);
        r.async.elapse(const Duration(seconds: 5));
        expect(r.alarm.ringing, isTrue);
      });
    }
  });

  test('a gap rings for unsafe weather that began in it, with no plan too', () {
    run((r) {
      r.drop();
      r.verdict.answer = _unsafe();
      r.comeBack();
      r.async.elapse(const Duration(seconds: 5));
      expect(r.alarm.ringing, isTrue);
    });
  });

  for (final state in [
    SafetyVerdictState.safe,
    SafetyVerdictState.notWatched,
  ]) {
    test('a gap ends a weather alarm when the rig reads ${state.name}', () {
      run((r) {
        r.ringsLive();
        r.drop();
        r.verdict.answer = SafetyVerdict(state);
        expect(r.alarm.ringing, isTrue, reason: 'no answer yet');
        r.comeBack();
        expect(r.alarm.showing, isFalse);
        expect(r.rig.player.ringing, isFalse);
      });
    });
  }

  test('a read that fails or is not known silences nothing, and is asked again until it is', () {
    run((r) {
      r.ringsLive();
      r.drop();
      r.verdict.error = StateError('no answer');
      r.comeBack();
      r.async.elapse(const Duration(minutes: 5));
      expect(r.alarm.ringing, isTrue);
      r.verdict
        ..error = null
        ..answer = _unknown;
      r.async.elapse(const Duration(minutes: 5));
      expect(r.alarm.ringing, isTrue);
      r.verdict.answer = _safe;
      r.async.elapse(kSafetyVerdictRetry);
      r.settle();
      expect(r.alarm.showing, isFalse);
      final reads = r.verdict.reads;
      r.async.elapse(const Duration(minutes: 5));
      expect(r.verdict.reads, reads, reason: 'answered');
    });
  });

  test('a start whose first read fails still raises the alarm', () {
    run((r) {
      r.drop();
      r.verdict.error = StateError('no answer');
      r.comeBack();
      r.verdict
        ..error = null
        ..answer = _unsafe();
      r.async.elapse(kSafetyVerdictRetry);
      r.settle();
      expect(r.alarm.showing, isTrue);
    });
  });

  test(
    'a rig that is not known is not asked on while no weather alarm stands',
    () {
      run(verdict: _unknown, (r) {
        r.async.elapse(const Duration(minutes: 5));
        expect(r.verdict.reads, 1);
      });
    },
  );

  test('an older rig that cannot say ends no alarm', () {
    run(verdict: null, (r) {
      r.ringsLive();
      r.gap();
      expect(r.alarm.ringing, isTrue);
    });
  });

  test('silenced weather stays silent over a gap in the same spell, and a new spell rings', () {
    run((r) {
      r.ringsLive(2);
      r.controller.silence();
      r.verdict.answer = _unsafe(2);
      r.gap();
      r.async.elapse(const Duration(minutes: 1));
      expect(r.alarm.showing, isFalse);
      r.verdict.answer = _unsafe(4);
      r.gap();
      r.async.elapse(const Duration(seconds: 5));
      expect(r.alarm.ringing, isTrue);
    });
  });

  test('safe weather ends neither an emergency stop nor a tracking stop', () {
    for (final (type, payload) in [
      ('safety.emergency_stop', const <String, dynamic>{}),
      (
        'sequence.paused',
        const {'sequence_id': 's1', 'reason_code': 'tracking_lost'},
      ),
    ]) {
      run((r) {
        r.ringsLive();
        r.send(type, payload: payload);
        r.gap();
        expect(r.alarm.ringing, isTrue, reason: type);
      });
    }
  });

  test('a live event is newer than a read on its way', () {
    run((r) {
      r.drop();
      final gate = r.verdict.gate = Completer<void>();
      r.comeBack();
      r.ringsLive();
      gate.complete();
      r.settle();
      expect(r.alarm.ringing, isTrue, reason: 'the read said safe before that');
    });
  });

  test('the answer of an earlier link is dropped', () {
    run((r) {
      r.ringsLive();
      r.drop();
      final gate = r.verdict.gate = Completer<void>();
      r.comeBack();
      r.drop();
      r.verdict
        ..gate = null
        ..answer = _unsafe();
      r.comeBack();
      gate.complete();
      r.settle();
      expect(r.alarm.ringing, isTrue);
    });
  });

  test('events sent again count until the rig has answered, and not after', () {
    run((r) {
      r.drop();
      final gate = r.verdict.gate = Completer<void>();
      r.comeBack();
      r.send('safety.unsafe', replayed: true);
      expect(r.alarm.showing, isTrue, reason: 'nobody knows better yet');
      gate.complete();
      r.settle();
      expect(r.alarm.showing, isFalse, reason: 'it is safe again');
      r.verdict.gate = Completer<void>();
      r.send('safety.unsafe', replayed: true);
      expect(r.alarm.showing, isFalse, reason: 'the rig is asked, and the event alone says nothing');
      r.verdict.gate = null;

      r.verdict.answer = _unsafe();
      r.gap();
      r.send('safety.safe', replayed: true);
      expect(r.alarm.showing, isTrue);
      r.send('safety.safe');
      expect(r.alarm.showing, isFalse, reason: 'live');
    });
  });

  test('an event that is sent again after the answer has the rig asked again', () {
    run((r) {
      r.gap();
      expect(r.alarm.showing, isFalse);
      // The rig turned unsafe after its answer and before its replay.
      r.verdict.answer = _unsafe();
      r.send('safety.unsafe', payload: _rain(2), replayed: true);
      r.async.elapse(const Duration(seconds: 5));
      expect(r.alarm.ringing, isTrue);
      expect(r.alarm.reason, contains('wind'), reason: 'the answer decides, not the event');

      r.verdict.answer = _safe;
      r.send('safety.safe', replayed: true);
      expect(r.alarm.showing, isFalse);
    });
  });

  test('an event sent again is newer than an answer on its way', () {
    run((r) {
      r.drop();
      final gate = r.verdict.gate = Completer<void>();
      r.comeBack();
      r.verdict.answer = _unsafe();
      r.send('safety.unsafe', payload: _rain(2), replayed: true);
      gate.complete();
      r.async.elapse(const Duration(seconds: 5));
      expect(r.alarm.ringing, isTrue, reason: 'the first answer was safe');
    });
  });

  test('silence is for the weather of one rig, at any of its addresses', () {
    run((r) {
      const unsafe = SafetyVerdict(SafetyVerdictState.unsafe);
      r.readsOnReturn(unsafe);
      r.controller.silence();
      r.moveTo(_sameRig);
      expect(r.alarm.showing, isFalse, reason: 'the same rig');
      r.moveTo(_otherRig);
      expect(r.alarm.showing, isTrue);
    });
  });

  test('an event sent again is not compared with the weather of another rig', () {
    run((r) {
      r.ringsLive(5);
      r.send('safety.safe');
      // An older rig, whose clock is behind, gives no answer.
      r.verdict.answer = null;
      r.moveTo(_otherRig);
      r.send('safety.unsafe', payload: _rain(4), replayed: true);
      expect(r.alarm.showing, isTrue);
    });
  });

  test('silenced weather stays silent when its event is sent again, and a new event rings', () {
    run((r) {
      r.readsOnReturn(_unsafe(2));
      expect(r.alarm.showing, isTrue);
      r.controller.silence();
      r.drop();
      r.verdict.gate = Completer<void>();
      r.comeBack();
      r.send('safety.unsafe', payload: _rain(2), replayed: true);
      r.async.elapse(const Duration(minutes: 1));
      expect(r.alarm.showing, isFalse);
      r.ringsLive(4);
    });
  });

  test('silenced weather of an older rig, which sends no time, stays silent when its event is sent again', () {
    run(verdict: null, (r) {
      r.send('safety.unsafe');
      expect(r.alarm.showing, isTrue);
      r.controller.silence();
      r.gap();
      r.send('safety.unsafe', replayed: true);
      expect(r.alarm.showing, isFalse);
      r.verdict.answer = const SafetyVerdict(SafetyVerdictState.unsafe);
      r.gap();
      expect(r.alarm.showing, isFalse, reason: 'the monitor alone names no spell');
    });
  });

  test('an older rig, whose answer names no time, is still heard when it sends events again', () {
    const unsafe = SafetyVerdict(SafetyVerdictState.unsafe);
    run(verdict: null, (r) {
      r.ringsLive(2);
      r.verdict.answer = unsafe;
      r.gap();
      r.verdict.answer = null; // its monitor is safe, which says nothing of the rest
      r.send('safety.safe', replayed: true);
      expect(r.alarm.showing, isFalse, reason: 'it is over');

      r.verdict.answer = unsafe;
      r.ringsLive(3);
      r.controller.silence();
      r.gap();
      expect(r.alarm.showing, isFalse);
      r.send('safety.safe', replayed: true);
      r.send('safety.unsafe', replayed: true);
      expect(r.alarm.showing, isTrue, reason: 'a new spell');
    });
  });

  test('an event sent again that is older than the alarm neither ends nor renames it', () {
    run((r) {
      // The spell began after the 02:44 of the rig's events.
      r.readsOnReturn(_unsafe(29));
      r.drop();
      r.verdict.gate = Completer<void>();
      r.comeBack();
      r.send('safety.unsafe', payload: _rain(2), replayed: true);
      r.send('safety.safe', replayed: true);
      expect(r.alarm.showing, isTrue);
      expect(r.alarm.reason, contains('wind'));
      expect(r.alarm.since, DateTime.utc(2026, 12, 15, 29));
    });
  });

  test('a new spell found by a read shows its own reason and time', () {
    run((r) {
      r.ringsLive(2);
      r.drop();
      r.verdict.answer = _unsafe(5);
      r.comeBack();
      expect(r.alarm.reason, 'wind 54 km/h over the 36 km/h limit');
      expect(r.alarm.since, DateTime.utc(2026, 12, 15, 5));
      expect(r.rig.player.calls, hasLength(1), reason: 'it rings on');
    });
  });

  for (final (what, type, payload, words) in [
    (
      'an emergency stop',
      'safety.emergency_stop',
      const <String, dynamic>{},
      kEmergencyStopReason,
    ),
    (
      'a tracking stop',
      'sequence.paused',
      const {'sequence_id': 's1', 'reason_code': 'tracking_lost'},
      kTrackingLostReason,
    ),
  ]) {
    test('unsafe weather found by a read joins $what, and leaves with safe weather', () {
      run((r) {
        r.send(type, payload: payload);
        for (final why in ['wind', 'humidity']) {
          r.verdict.answer = _unsafe(5, why);
          r.gap();
          expect(r.alarm.reason, '$words — plus: $why');
          expect(r.alarm.since, DateTime.utc(2026, 12, 15, 5));
        }
        r.verdict.answer = _safe;
        r.gap();
        expect(r.alarm.showing, isTrue);
        expect((r.alarm.reason, r.alarm.since), (words, null));
      });
    });
  }

  test('a silent alarm does not mute the flip alert', () {
    run(verdict: _unsafe(), (r) {
      r.c.listen(flipAlertProvider, (_, _) {});
      r.c.read(safetyAlarmProvider.notifier).playerFactory =
          RecordingPlayer.new;
      r.settle();
      r.rig.frame();
      r.async.elapse(const Duration(minutes: 1));
      expect(r.alarm.quiet, isTrue);
      expect(r.c.read(flipAlertProvider), isNotNull);
      expect(r.rig.player.ringing, isTrue);
    });
  });

  test('a silent alarm gets its tone when a plan starts', () {
    run(verdict: _unsafe(), (r) {
      r.async.elapse(const Duration(minutes: 1));
      expect(r.alarm.quiet, isTrue);
      r.send('sequence.started', payload: const {'sequence_id': 's1'});
      r.async.elapse(const Duration(seconds: 5));
      expect(r.alarm.ringing, isTrue);
    });
  });

  test('an answer that is not known tells why the alarm stands, once', () {
    run((r) {
      r.ringsLive();
      r.verdict.answer = const SafetyVerdict(
        SafetyVerdictState.unknown,
        reasons: ['wind sensor gives no reading'],
      );
      r.gap();
      r.async.elapse(const Duration(minutes: 1));
      expect(r.alarm.ringing, isTrue);
      expect(r.alarm.reason, 'rain; wind sensor gives no reading');
      r.verdict.answer = _unsafe();
      r.async.elapse(kSafetyVerdictRetry);
      r.settle();
      expect(r.alarm.reason, 'wind 54 km/h over the 36 km/h limit');
    });
  });

  test('an emergency stop sent again is told with its time and rings nothing', () {
    void stop(_Rig r) => r.send('safety.emergency_stop', replayed: true);
    for (final (order, reconnect) in [
      ('before the read', (_Rig r) {
        stop(r);
        r.comeBack();
      }),
      ('during the read', (_Rig r) {
        final gate = r.verdict.gate = Completer<void>();
        r.comeBack();
        stop(r);
        gate.complete();
      }),
      ('after the read', (_Rig r) {
        r.comeBack();
        stop(r);
      }),
      ('with a stop pressed here meanwhile, which can be another one', (_Rig r) {
        r.c.read(localEmergencyStopProvider.notifier).pressed();
        r.comeBack();
        stop(r);
      }),
    ]) {
      run((r) {
        r.drop();
        reconnect(r);
        r.async.elapse(const Duration(minutes: 5));
        expect(r.alarm.showing, isFalse, reason: order);
        expect(r.rig.player.calls, isEmpty, reason: order);
        expect(r.missedStops, [DateTime.utc(2026, 12, 16, 2, 44)], reason: order);
      });
    }
  });

  test('an emergency stop rings until Silence, whatever the weather does', () {
    for (final (what, weather) in [
      ('live', (_Rig r) => r.send('safety.safe')),
      ('sent again', (_Rig r) {
        r.drop();
        r.verdict.gate = Completer<void>();
        r.comeBack();
        r.send('safety.safe', replayed: true);
      }),
      ('read', (_Rig r) => r.gap()),
    ]) {
      run((r) {
        r.ringsLive();
        r.send('safety.emergency_stop');
        weather(r);
        r.async.elapse(const Duration(minutes: 5));
        expect(r.alarm.ringing, isTrue, reason: what);
        expect(r.missedStops, isEmpty, reason: 'this one rang');
        r.controller.silence();
        r.gap();
        r.async.elapse(const Duration(minutes: 5));
        expect(r.alarm.showing, isFalse, reason: what);
      });
    }
  });

  test('an emergency stop alarm is of one rig, at any of its addresses', () {
    run((r) {
      r.send('safety.emergency_stop');
      r.async.elapse(const Duration(seconds: 5));
      r.moveTo(_sameRig);
      expect(r.alarm.ringing, isTrue, reason: 'nobody has seen it');
      r.moveTo(_otherRig);
      expect(r.alarm.showing, isFalse);

      r.send('safety.emergency_stop');
      expect(r.alarm.showing, isTrue, reason: 'the other rig has its own');
      r.controller.silence();
      r.moveTo(_sameRig);
      r.async.elapse(const Duration(minutes: 5));
      expect(r.alarm.showing, isFalse);
    });
  });

  // The rig's clock starts anywhere and jumps at a restart; the app's runs on.
  test('in any order, each emergency stop rings when it is live and is told when it was missed', () {
    for (var seed = 0; seed < 300; seed++) {
      final random = Random(seed);
      final log = <String>[];
      run((r) {
        var rigTime = DateTime.utc(2026, 12, 15, random.nextInt(24));
        var up = true;
        var unsafe = false;
        // An older rig names no start of the weather.
        final older = random.nextBool();
        var here = _sameRig;
        final gap = <WsEvent>[];
        // What must be true.
        var rings = false;
        final told = <DateTime>[];

        void emit(String type, [Map<String, dynamic> payload = const {}]) {
          final event = WsEvent(
            type: type,
            ts: rigTime,
            seq: 0,
            payload: payload,
            replayed: !up,
          );
          up ? r.rig.events.add(event) : gap.add(event);
          r.settle();
        }

        void link(bool now) {
          if (now == up) return;
          up = now;
          if (!now) return r.drop();
          final gate = random.nextBool() ? Completer<void>() : null;
          r.verdict.gate = gate;
          r.verdict.error = random.nextInt(4) == 0 ? StateError('no') : null;
          final early = random.nextBool();
          if (!early) r.comeBack();
          for (final event in gap) {
            r.rig.events.add(event);
            r.settle();
            if (event.type == 'safety.emergency_stop') told.add(event.ts);
          }
          gap.clear();
          if (early) r.comeBack();
          r.verdict.gate = null;
          gate?.complete();
          r.settle();
          r.verdict.error = null;
        }

        for (var step = 0; step < 20; step++) {
          final wait = Duration(seconds: 1 + random.nextInt(15));
          rigTime = rigTime.add(wait);
          r.async.elapse(wait);
          final what = random.nextInt(8);
          log.add('$what');
          switch (what) {
            case 0:
              emit('safety.emergency_stop');
              rings |= up;
            case 1:
              unsafe = !unsafe;
              r.verdict.answer = unsafe
                  ? SafetyVerdict(SafetyVerdictState.unsafe, since: older ? null : rigTime)
                  : _safe;
              emit(
                unsafe ? 'safety.unsafe' : 'safety.safe',
                unsafe && !older ? {'since': rigTime.toIso8601String()} : const {},
              );
            case 2:
              link(!up);
            case 3:
              unawaited(r.controller.readFromRig());
              r.settle();
            case 4:
              r.controller.silence();
              rings = false;
            case 5: // The daemon restarts: what was missed is not sent again.
              link(false);
              gap.clear();
              rigTime = rigTime.subtract(Duration(hours: random.nextInt(3)));
              link(true);
            case 6:
              final prompts = r.c.read(rigPromptsProvider);
              if (prompts.isEmpty) break;
              r.c.read(rigPromptsProvider.notifier).close(prompts.first);
              told.removeAt(0);
            case 7: // The app moves to another rig, or finds this one elsewhere.
              link(false);
              gap.clear();
              final next = [_sameRig, _otherRig][random.nextInt(2)];
              rings &= next == here;
              here = next;
              r.moveTo(next);
              up = true;
          }
          expect(
            r.alarm.showing && r.alarm.reason.contains(kEmergencyStopReason),
            rings,
            reason: 'seed $seed: $log',
          );
          expect(r.missedStops, told, reason: 'seed $seed: $log');
        }
      });
    }
  });
}
