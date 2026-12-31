import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:openastroara/screens/app_shell.dart';
import 'package:openastroara/screens/full_ui_pages.dart';
import 'package:openastroara/screens/simple/simple_shell.dart';
import 'package:openastroara/state/simple_messages_state.dart';
import 'package:openastroara/widgets/emergency_stop_button.dart';

import 'fake_rig.dart';
import 'looks.dart';

/// An Emergency Stop that failed, or left a step undone, says so until the
/// person closes it, in both looks (#2491).

const _route = '/api/v1/server/emergency-stop';

final _stop = find.byType(EmergencyStopButton).hitTestable();
final _again = find.text('Send again').hitTestable();

const _allFailed = {
  'failed_rungs': [
    'abort_runs',
    'abort_exposure',
    'stop_guide_focus',
    'stop_bahtinov',
    'cancel_autofocus',
    'stop_polar_align',
    'stop_guiding',
    'stop_mount',
    'halt_rotator',
    'flat_panel_light_off',
    'cooler_off',
  ],
};

/// How a stop fails: its name, what the rig does, and what the message says.
final _failures = <(String, void Function(FakeRig), String)>[
  (
    'failed',
    (rig) => rig.refuse[_route] = (503, 'busy'),
    'EMERGENCY STOP FAILED',
  ),
  (
    'left a step undone',
    (rig) => rig.replies[_route] = {
      'failed_rungs': ['stop_mount'],
    },
    'MOUNT STOP FAILED',
  ),
];

void _healthy(FakeRig rig) {
  rig.refuse.remove(_route);
  rig.replies[_route] = {'mount_stopped': true, 'failed_rungs': <String>[]};
}

int _sent(FakeRig rig) => rig.told.where((p) => p == _route).length;

Future<void> _hold(WidgetTester tester) async {
  final press = await tester.startGesture(tester.getCenter(_stop));
  await tester.pump(const Duration(milliseconds: 2100));
  await press.up();
  await settle(tester);
}

Future<void> _press(WidgetTester tester, Finder what) async {
  await tester.tap(what);
  await settle(tester);
}

void main() {
  setUpAll(prepareLooks);

  for (final (what, fails, words) in _failures) {
    testWidgets(
      'Standard: a stop that $what says so for as long as it takes, and Send again sends one more stop',
      (tester) async {
        final rig = FakeRig();
        final shell = await showLook(tester, Look.full, rig);
        fails(rig);
        await _hold(tester);
        await tester.pump(const Duration(minutes: 10));
        await settle(tester);
        expect(find.textContaining(words).hitTestable(), findsOneWidget);
        _healthy(rig);
        await _press(tester, _again);
        expect(_sent(rig), 2);
        expect(find.textContaining(words), findsNothing);
        expect(_again, findsNothing);
        await closeLook(tester, shell);
      },
    );

    testWidgets('Standard: the message of a stop that $what closes on its ×', (
      tester,
    ) async {
      final rig = FakeRig();
      final shell = await showLook(tester, Look.full, rig);
      fails(rig);
      await _hold(tester);
      await _press(tester, find.byTooltip('Dismiss').hitTestable());
      expect(find.textContaining(words), findsNothing);
      expect(_sent(rig), 1, reason: 'closing sends nothing');
      await closeLook(tester, shell);
    });

    for (final (from, to, tip) in const [
      (Look.simple, AppShell, 'Switch look: Standard'),
      (Look.full, SimpleShell, 'Switch look: Simple'),
    ]) {
      testWidgets(
        '${from.title}: after Switch look a stop that $what still says so, and Send again works',
        (tester) async {
          final rig = FakeRig();
          final shell = await showLook(tester, from, rig, launch: true);
          fails(rig);
          await _hold(tester);
          await _press(tester, find.byTooltip(tip).hitTestable());
          expect(find.byType(to), findsOneWidget);
          await tester.pump(const Duration(minutes: 1));
          await settle(tester);
          expect(find.textContaining(words).hitTestable(), findsOneWidget);
          _healthy(rig);
          await _press(tester, _again);
          expect(_sent(rig), 2);
          expect(find.textContaining(words), findsNothing);
          await closeLook(tester, shell);
        },
      );
    }
  }

  testWidgets(
    'Standard: a newer message and a stop that failed show at the same time, and the newer one goes in its own time',
    (tester) async {
      final rig = FakeRig();
      final shell = await showLook(tester, Look.full, rig);
      _failures.first.$2(rig);
      void say(String words) =>
          userNotifier(tester.element(find.byType(AppShell)))(words);
      final failed = find
          .textContaining('EMERGENCY STOP FAILED')
          .hitTestable();
      say('Frame saved');
      await settle(tester);
      await _hold(tester);
      expect(failed, findsOneWidget, reason: 'it does not wait its turn');
      await tester.pump(const Duration(seconds: 5));
      await settle(tester);
      say('Plan saved');
      await settle(tester);
      expect(find.text('Plan saved').hitTestable(), findsOneWidget);
      expect(failed, findsOneWidget);
      await tester.pump(const Duration(seconds: 5));
      await settle(tester);
      expect(find.text('Plan saved'), findsNothing);
      expect(failed, findsOneWidget);
      await closeLook(tester, shell);
    },
  );

  testWidgets('Standard: Monitor says once that a stop failed', (tester) async {
    final rig = FakeRig();
    final shell = await showLook(tester, Look.full, rig);
    _failures.first.$2(rig);
    await _hold(tester);
    openFullMonitor(tester.element(find.byType(AppShell)));
    await settle(tester);
    expect(
      find.textContaining('EMERGENCY STOP FAILED').hitTestable(),
      findsOneWidget,
    );
    expect(_again, findsOneWidget);
    await closeLook(tester, shell);
  });

  testWidgets("Standard: Simple Mode's own waiting messages stay in Simple Mode", (
    tester,
  ) async {
    final shell = await showLook(tester, Look.full, FakeRig());
    shell
        .read(simpleMessagesProvider.notifier)
        .show(SimpleMessageKind.warning, 'The clock is wrong', sticky: true);
    await settle(tester);
    expect(find.text('The clock is wrong'), findsNothing);
    await closeLook(tester, shell);
  });

  for (final look in [Look.full, Look.simple]) {
    for (final (where, size, platform, text) in const [
      ('a small window', Size(1100, 600), TargetPlatform.linux, 1.0),
      ('a small window at 2x text', Size(1100, 600), TargetPlatform.linux, 2.0),
      ('a tablet', Size(1180, 820), TargetPlatform.iOS, 1.0),
      ('a tablet at 2x text', Size(1180, 820), TargetPlatform.iOS, 2.0),
    ]) {
      testWidgets(
        '${look.title}: the longest message of a failed stop leaves Emergency Stop free on $where',
        apartFromEquipmentChips((tester) async {
          tester.platformDispatcher.textScaleFactorTestValue = text;
          addTearDown(
            tester.platformDispatcher.clearTextScaleFactorTestValue,
          );
          final rig = FakeRig();
          final shell = await showLook(
            tester,
            look,
            rig,
            size: size,
            platform: platform,
          );
          final before = tester.getRect(_stop);
          rig.replies[_route] = _allFailed;
          await _hold(tester);
          userNotifier(tester.element(find.byType(Scaffold).first))(
            "Couldn't save the plan",
            error: true,
          );
          await settle(tester);
          expect(find.textContaining('CHECK THE RIG'), findsOneWidget);
          expect(find.byTooltip('Dismiss').hitTestable(), findsWidgets);
          if (look == Look.simple) {
            // The card scrolls.
            await tester.ensureVisible(find.text('Send again'));
            await settle(tester);
          }
          expect(_again, findsOneWidget);
          expect(tester.getRect(_stop), before, reason: 'it stays in place');
          for (final at in [
            before.center,
            before.topLeft + const Offset(12, 3),
            before.topRight + const Offset(-12, 3),
          ]) {
            final hit = tester.hitTestOnBinding(at);
            final button = tester.renderObject(_stop);
            expect(
              hit.path.any((e) => e.target == button),
              isTrue,
              reason: 'something lies over Emergency Stop at $at',
            );
          }
          await _hold(tester);
          expect(_sent(rig), 2);
          await closeLook(tester, shell);
        }),
      );
    }
  }
}
