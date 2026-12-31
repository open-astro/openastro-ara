import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:openastroara/features/feature_list.dart';
import 'package:openastroara/state/sequencer/sequence_list_state.dart';

import 'fake_rig.dart';
import 'looks.dart';
import 'way_in.dart';

/// A rig with a plan running that the user has not opened: another one was
/// made since. Only the rig's own list says that it runs.
FakeRig _busyRig([Map<String, Object?> changes = const {}]) => FakeRig({
  '/api/v1/sequences': {
    'items': [
      {'id': 'new', 'name': 'Tomorrow', 'created_utc': '2026-01-02T00:00:00Z'},
      {
        'id': 'run',
        'name': 'Horsehead',
        'created_utc': '2026-01-01T00:00:00Z',
        'current_run_state': 'running',
      },
    ],
    'has_more': false,
  },
  ...changes,
});

Finder _ask(String question) => find.widgetWithText(AlertDialog, question);

/// Presses [button] on the page [way] opens in Full: the rig hears nothing
/// until [anyway], and then hears [path] once.
Future<void> _asks(
  WidgetTester tester, {
  required Way way,
  required List<String> press,
  required String question,
  required String anyway,
  required String path,
}) async {
  final rig = _busyRig();
  final container = await showLook(tester, Look.full, rig);
  container.read(selectedSequenceIdProvider.notifier).select('new');
  await settle(tester);
  expect(
    await follow(tester, Look.full, Way([...way.presses], shows: way.shows)),
    isNull,
  );
  expect(
    await follow(tester, Look.full, Way(press, shows: question)),
    isNull,
  );
  expect(_ask(question), findsOneWidget);
  final route = '/api/v1/equipment/$path';
  expect(rig.told, isNot(contains(route)));

  await tester.tap(find.widgetWithText(TextButton, 'Cancel'));
  await settle(tester);
  expect(_ask(question), findsNothing);
  expect(rig.told, isNot(contains(route)), reason: 'Cancel sends nothing');

  expect(
    await follow(tester, Look.full, Way(press, shows: question)),
    isNull,
  );
  await tester.tap(find.widgetWithText(FilledButton, anyway));
  await settle(tester);
  expect(rig.told.where((p) => p == route), hasLength(1));
  await closeLook(tester, container);
}

/// Simple's window asks in place, also about a plan that is not open.
Future<void> _asksInSimple(
  WidgetTester tester, {
  required String device,
  required String press,
  required String question,
  required String anyway,
  required String path,
  bool upright = false,
}) async {
  final rig = _busyRig();
  final container = await showLook(
    tester,
    Look.simple,
    rig,
    size: upright ? const Size(820, 1180) : null,
  );
  container.read(selectedSequenceIdProvider.notifier).select('new');
  await settle(tester);
  expect(
    await follow(
      tester,
      Look.simple,
      Way([
        'tip:Settings',
        // Upright the list names every device at once.
        if (!upright) '#simple-menu-nav-Devices',
        '#simple-menu-nav-$device',
        press,
      ], shows: question),
    ),
    isNull,
  );
  final route = '/api/v1/equipment/$path';
  expect(rig.told, isNot(contains(route)));
  await tester.tap(find.text(anyway));
  await settle(tester);
  expect(rig.told.where((p) => p == route), hasLength(1));
  await closeLook(tester, container);
}

Map<String, Object?> _runs(String state) => {
  'items': [
    {
      'id': 'run',
      'name': 'Horsehead',
      'created_utc': '2026-01-01T00:00:00Z',
      'current_run_state': state,
    },
    {'id': 'new', 'name': 'Tomorrow', 'created_utc': '2026-01-02T00:00:00Z'},
  ],
  'has_more': false,
};

/// Opens the mount's page, where nothing but a plan keeps the arrows off.
Future<(ProviderContainer, FakeRig, RigLink)> _atTheMount(
  WidgetTester tester,
  Look look, {
  required Object? sequences,
}) async {
  final rig = FakeRig({
    '/api/v1/sequences': sequences,
    '/api/v1/equipment/guider': {
      'device_id': 'd',
      'state': 'connected',
      'name': 'OpenAstro Guider',
      'runtime': {'state': 'idle'},
    },
  });
  if (sequences == null) rig.answers.remove('/api/v1/sequences');
  final link = RigLink();
  final container = await showLook(tester, look, rig, socket: link.call);
  container.read(selectedSequenceIdProvider.notifier).select('new');
  await settle(tester);
  expect(
    await follow(
      tester,
      look,
      look == Look.full
          ? const Way(['tip:Mount'], shows: '#mount_pad_hint')
          : Way([
              'tip:Settings',
              // A phone's list names every device at once.
              if (look != Look.phone) '#simple-menu-nav-Devices',
              '#simple-menu-nav-Mount',
            ], shows: '#simple-mount-pad-n'),
    ),
    isNull,
  );
  return (container, rig, link);
}

/// Presses the arrow up: the moves that the rig hears.
Future<int> _nudge(WidgetTester tester, Look look, FakeRig rig) async {
  rig.told.clear();
  final arrow = look == Look.full
      ? find.byIcon(Icons.north)
      : find.byKey(const Key('simple-mount-pad-n'));
  final press = await tester.startGesture(tester.getCenter(arrow));
  await tester.pump(const Duration(milliseconds: 400));
  await press.up();
  await settle(tester);
  return rig.told.where((p) => p.endsWith('telescope/moveaxis')).length;
}

void main() {
  setUpAll(prepareLooks);

  testWidgets('a phone that comes back to the app asks what runs', (
    tester,
  ) async {
    final (container, rig, _) = await _atTheMount(
      tester,
      Look.phone,
      sequences: _runs('completed'),
    );
    rig.answers['/api/v1/sequences'] = _runs('running');
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await settle(tester);
    expect(await _nudge(tester, Look.phone, rig), 0);
    expect(find.text('Pause the plan to move the mount'), findsOneWidget);
    await closeLook(tester, container);
  });

  for (final look in [Look.simple, Look.full]) {
    testWidgets('${look.title}: the arrows learn what ran while the link was '
        'down', (tester) async {
      final (container, rig, link) = await _atTheMount(
        tester,
        look,
        sequences: _runs('completed'),
      );
      expect(await _nudge(tester, look, rig), isPositive);

      Future<void> blink(String now) async {
        link.drop();
        await settle(tester);
        // Simple takes the arrows away once the mount slowed down.
        if (find.byKey(const Key('simple-mount-pad-n')).evaluate().isNotEmpty ||
            look == Look.full) {
          expect(await _nudge(tester, look, rig), 0);
          expect(find.text('Checking for a running plan'), findsOneWidget);
        }
        rig.answers['/api/v1/sequences'] = _runs(now);
        link.comeBack();
        await tester.pump(const Duration(seconds: 2));
        await settle(tester);
      }

      await blink('running');
      expect(await _nudge(tester, look, rig), 0);
      expect(find.text('Pause the plan to move the mount'), findsOneWidget);
      await blink('completed');
      expect(await _nudge(tester, look, rig), isPositive);
      await closeLook(tester, container);
    });

    testWidgets('${look.title}: the arrows wait for a rig that cannot say '
        'whether a plan runs', (tester) async {
      final (container, rig, _) = await _atTheMount(
        tester,
        look,
        sequences: null,
      );
      expect(find.text('Checking for a running plan'), findsOneWidget);
      expect(await _nudge(tester, look, rig), 0);

      rig.answers['/api/v1/sequences'] = _runs('completed');
      await tester.pump(kRigRunsRetry);
      await settle(tester);
      expect(find.text('Checking for a running plan'), findsNothing);
      expect(await _nudge(tester, look, rig), isPositive);
      await closeLook(tester, container);
    });
  }

  testWidgets('Full: the rotator asks first while any plan runs on the rig', (
    tester,
  ) async {
    await _asks(
      tester,
      way: const Way(['tip:Rotator'], shows: 'Angle (°)'),
      press: ['Move'],
      question: 'A plan is running. Rotate anyway?',
      anyway: 'Rotate anyway',
      path: 'rotator/move',
    );
  });

  testWidgets('Full: Stop halts a turning rotator at once, plan or not', (
    tester,
  ) async {
    final rig = _busyRig({
      '/api/v1/equipment/rotator': {
        ...rigAnswers()['/api/v1/equipment/rotator']! as Map<String, Object?>,
        'runtime': {
          'state': 'moving',
          'sky_angle_deg': 10.0,
          'mechanical_angle_deg': 10.0,
          'reverse': false,
        },
      },
    });
    final container = await showLook(tester, Look.full, rig);
    expect(
      await follow(
        tester,
        Look.full,
        const Way(['tip:Rotator'], shows: 'Angle (°)'),
      ),
      isNull,
    );
    await tester.tap(find.widgetWithText(OutlinedButton, 'Stop'));
    await settle(tester);
    expect(find.byType(AlertDialog), findsNothing);
    expect(rig.told, contains('/api/v1/equipment/rotator/halt'));
    await closeLook(tester, container);
  });

  testWidgets('Full: the filter list in Settings asks first during a plan', (
    tester,
  ) async {
    await _asks(
      tester,
      way: const Way(['tip:Filter Wheel'], shows: 'Current filter'),
      press: ['Ha'],
      question: 'A plan is running. Change the filter anyway?',
      anyway: 'Change anyway',
      path: 'filterwheel/change',
    );
  });

  for (final (button, path) in [
    ('Close shutter', 'shutter/close'),
    ('Open shutter', 'shutter/open'),
    ('Park', 'park'),
    ('Find home', 'findhome'),
    ('Slew', 'slew'),
  ]) {
    testWidgets('Full: the dome asks first during a plan: $button', (
      tester,
    ) async {
      await _asks(
        tester,
        way: const Way(['tip:Dome'], shows: 'Azimuth (°)'),
        press: [button],
        question: 'A plan is running. Change the dome anyway?',
        anyway: 'Change anyway',
        path: 'dome/$path',
      );
    });
  }

  testWidgets('Simple: the dome asks about a plan that is not open', (
    tester,
  ) async {
    await _asksInSimple(
      tester,
      device: 'Dome',
      press: '#simple-dome-home',
      question: 'A plan is running. Change the dome anyway?',
      anyway: 'Change anyway',
      path: 'dome/findhome',
    );
  });

  for (final control in ['Close', 'flat-light-switch', 'brightness']) {
    testWidgets('Full: the flat panel asks first during a plan: $control', (
      tester,
    ) async {
      final rig = _busyRig();
      final container = await showLook(tester, Look.full, rig);
      container.read(selectedSequenceIdProvider.notifier).select('new');
      await settle(tester);
      expect(
        await follow(
          tester,
          Look.full,
          const Way(['tip:Flat Panel'], shows: '#flat-light-switch'),
        ),
        isNull,
      );
      final target = switch (control) {
        'Close' => find.text('Close'),
        'brightness' => find.byType(Slider),
        _ => find.byKey(Key(control)),
      };
      const question = 'A plan is running. Change the flat panel anyway?';
      await tester.tap(target);
      await settle(tester);
      expect(_ask(question), findsOneWidget);
      expect(rig.told, isEmpty);

      await tester.tap(find.widgetWithText(TextButton, 'Cancel'));
      await settle(tester);
      expect(rig.told, isEmpty);
      if (control == 'brightness') {
        expect(tester.widget<Slider>(target).value, 0, reason: 'it goes back');
      }

      await tester.tap(target);
      await settle(tester);
      await tester.tap(find.widgetWithText(FilledButton, 'Change anyway'));
      await settle(tester);
      expect(rig.told, ['/api/v1/equipment/flatdevice/apply']);
      await closeLook(tester, container);
    });
  }

  testWidgets('Simple: the flat panel asks about a plan that is not open', (
    tester,
  ) async {
    await _asksInSimple(
      tester,
      device: 'Flat panel',
      press: '#simple-flat-light-on',
      question: 'A plan is running. Change the flat panel anyway?',
      anyway: 'Change anyway',
      path: 'flatdevice/apply',
    );
  });

  for (final (button, move, question, anyway, path) in [
    (
      'Park',
      'park',
      'A plan is running. Park the mount anyway?',
      'Park anyway',
      'telescope/park',
    ),
    (
      'Home',
      'home',
      'A plan is running. Send the mount home anyway?',
      'Home anyway',
      'telescope/home',
    ),
  ]) {
    testWidgets('Full: the mount asks before $move during a plan', (
      tester,
    ) async {
      await _asks(
        tester,
        way: const Way(['tip:Mount'], shows: '#mount_find_home'),
        press: [button],
        question: question,
        anyway: anyway,
        path: path,
      );
    });

    testWidgets('Full: search asks before $move during a plan', (tester) async {
      await _asks(
        tester,
        way: const Way([], shows: 'tip:Mount'),
        press: [
          'tip:Search',
          'type:${move == 'park' ? 'park the mount' : 'home position'}',
          move == 'park' ? 'Park the mount' : "Find the mount's home position",
        ],
        question: question,
        anyway: anyway,
        path: path,
      );
    });

    for (final (upright, shape) in [(false, 'Simple'), (true, 'Simple upright')]) {
      testWidgets('$shape: the mount asks before $move in a plan not open', (tester) async {
        await _asksInSimple(
          tester,
          device: 'Mount',
          press: move == 'park'
              ? '#simple-mount-park-parked'
              : '#simple-mount-pad-home',
          question: question,
          anyway: anyway,
          path: path,
          upright: upright,
        );
      });
    }
  }
}
