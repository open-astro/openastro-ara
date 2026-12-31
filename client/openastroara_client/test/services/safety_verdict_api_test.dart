import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:openastroara/models/safety_verdict.dart';
import 'package:openastroara/models/server.dart';
import 'package:openastroara/services/safety_verdict_api.dart';

import '../both_looks/fake_rig.dart';

const _verdict = '/api/v1/safety/verdict';
const _monitor = '/api/v1/equipment/safetymonitor';

/// What the app reads from a rig that answers [answers].
Future<SafetyVerdict?> _read(Map<String, Object?> answers) {
  final rig = FakeRig();
  rig.answers
    ..remove(_verdict)
    ..addAll(answers);
  return HttpOverrides.runWithHttpOverrides(
    () =>
        SafetyVerdictApi(const AraServer(hostname: 'rig.test', port: 5555))
            .read(),
    rig,
  );
}

Map<String, Object?> _says(String state, {required bool safe}) => {
  _monitor: {'device_id': 'd', 'name': 'Cloud', 'state': state, 'safe': safe},
};

void main() {
  test('the verdict is read as the rig words it', () async {
    final unsafe = await _read({
      _verdict: {
        'state': 'unsafe',
        'reasons': ['rain'],
        'since': '2026-12-15T02:14:00+00:00',
      },
    });
    expect(unsafe!.state, SafetyVerdictState.unsafe);
    expect(unsafe.reasons, ['rain']);
    expect(unsafe.since, DateTime.utc(2026, 12, 15, 2, 14));
    for (final (word, state) in [
      ('safe', SafetyVerdictState.safe),
      ('notwatched', SafetyVerdictState.notWatched),
      ('unknown', SafetyVerdictState.unknown),
      ('a later word', SafetyVerdictState.unknown),
    ]) {
      expect(
        (await _read({
          _verdict: {'state': word},
        }))!.state,
        state,
        reason: word,
      );
    }
  });

  test('an older rig has its safety monitor alone: it can start an alarm and never end one', () async {
    final unsafe = await _read(_says('connected', safe: false));
    expect(unsafe!.state, SafetyVerdictState.unsafe);
    expect(unsafe.reasons, ['safety monitor reports unsafe']);
    expect(await _read(_says('connected', safe: true)), isNull);
    expect(
      await _read(_says('error', safe: false)),
      isNull,
      reason: 'it reads nothing',
    );
  });

  test('an answer that is no verdict is a failed read', () async {
    await expectLater(_read({_verdict: 'a proxy page'}), throwsA(anything));
  });
}
