import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openastroara/features/feature_list.dart';
import 'package:openastroara/models/sequence/imaging_run_body.dart';
import 'package:openastroara/models/server.dart';
import 'package:openastroara/state/saved_server_state.dart';
import 'package:openastroara/state/simple_mode_state.dart';
import 'package:openastroara/state/simple_run_state.dart';

import 'fake_rig.dart';
import 'looks.dart';
import 'way_in.dart';

/// A rig that keeps a list of the night nobody has started, made on another
/// device.
FakeRig _rigWithList() {
  final body = buildImagingRunBody(
    raDeg: 10.7,
    decDeg: 41.3,
    targetName: 'M31',
    exposureSeconds: 120,
    frameCount: 30,
  );
  final item = {
    'id': 'night',
    'name': 'M31',
    'description': kSimpleQueueDescription,
    'created_utc': DateTime.now().toUtc().toIso8601String(),
    'modified_utc': DateTime.now().toUtc().toIso8601String(),
  };
  return FakeRig({
    '/api/v1/sequences': {
      'items': [item],
      'has_more': false,
    },
    '/api/v1/sequences/night': {...item, 'body': body},
  });
}

void main() {
  setUpAll(prepareLooks);

  // Upright the plan squares show it; sideways it is in Plan, below. The
  // feature list names this case as it is written.
  const look = Look.phone;
  testWidgets('${look.title}: the list of the night is there when it opens', (
    tester,
  ) async {
    final container = await showLook(tester, look, _rigWithList());
    expect(
      await follow(tester, look, const Way([], shows: '0 / 30')),
      isNull,
    );
    await closeLook(tester, container);
  });

  testWidgets('Simple: Plan has the list of the night and its frames, one tap away', (
    tester,
  ) async {
    final container = await showLook(tester, Look.simple, _rigWithList());
    expect(
      await follow(
        tester,
        Look.simple,
        const Way([
          'section:plan',
          '#simple-run-queue-open',
        ], shows: 'M31'),
      ),
      isNull,
    );
    final row = find.byKey(const Key('simple-run-edit-0'));
    expect(
      find.descendant(of: row, matching: find.text('M31')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: row, matching: find.textContaining('30 × 120 s')),
      findsOneWidget,
    );
    await closeLook(tester, container);
  });

  testWidgets('another rig chosen in the full UI has none of the first rig\'s list', (
    tester,
  ) async {
    final c = await showLook(
      tester,
      Look.simple,
      _rigWithList(),
      launch: false,
      sky: const SizedBox(),
    );
    await settle(tester);
    expect(c.read(simpleRunProvider).targets.single.name, 'M31');
    await c.read(simpleModeProvider.notifier).set(false);
    await settle(tester);
    HttpOverrides.global = FakeRig();
    // ignore: invalid_use_of_protected_member
    c.read(savedServersProvider.notifier).state = const AsyncData([
      AraServer(hostname: 'other.test', port: 5555),
    ]);
    await settle(tester);
    expect(c.read(simpleRunProvider).targets, isEmpty);
    await closeLook(tester, c);
  });
}
