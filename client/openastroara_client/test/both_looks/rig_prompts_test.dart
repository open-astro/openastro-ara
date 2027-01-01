import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:openastroara/services/guider_api.dart' show GuideStartFailed;
import 'package:openastroara/state/app_shell_state.dart';
import 'package:openastroara/state/guider/guider_state.dart';
import 'package:openastroara/state/plan_edit_lost_state.dart';

import 'fake_rig.dart';
import 'looks.dart';
import 'way_in.dart';

/// What the rig warns of or asks right now
/// reaches both looks, in the form each has for it.
void main() {
  setUpAll(prepareLooks);

  for (final look in Look.values) {
    testWidgets('${look.title}: dew is told over any page, and goes when it clears', (tester) async {
      final link = RigLink();
      final shell = await showLook(tester, look, FakeRig(), socket: link.call);
      final told = find.textContaining('Dew may be forming');
      expect(told, findsNothing);
      link.send('diagnostics.issue_detected', {
        'event_type': 'dew_formation',
        'severity': 'yellow',
        'description': 'Dew',
      });
      await settle(tester);
      expect(told, findsOneWidget);
      expect(find.byType(AlertDialog), look == Look.full ? findsOneWidget : findsNothing);
      expect(find.text('Switches').hitTestable(), findsWidgets);
      link.send('diagnostics.cleared', {'event_type': 'dew_formation'});
      await settle(tester);
      expect(told, findsNothing);
      await closeLook(tester, shell);
    });

    testWidgets('${look.title}: an edit another device closed is told', (tester) async {
      final shell = await showLook(tester, look, FakeRig());
      shell.read(planEditLostProvider.notifier).lost('M42');
      await settle(tester);
      expect(find.textContaining('M42 is no longer on the list'), findsOneWidget);
      expect(find.byType(AlertDialog), look == Look.full ? findsOneWidget : findsNothing);
      await closeLook(tester, shell);
    });
  }

  FakeRig waitingRig() => FakeRig({
    '/api/v1/sequences/run/state': {
      'sequence_id': 'run',
      'state': 'pausedawaitinguser',
      'current_instruction_description': 'Put the lens cap on.',
    },
  });
  const waits = {'sequence_id': 'run', 'state': 'pausedawaitinguser'};

  testWidgets('Full: a plan that waits asks on the Live tab, though another sequence is open', (tester) async {
    final link = RigLink();
    final rig = waitingRig();
    final shell = await showLook(tester, Look.full, rig, socket: link.call);
    await tester.tap(find.text('Live').first);
    await settle(tester);
    link.send('sequence.paused', waits);
    await settle(tester);
    expect(find.textContaining('Put the lens cap on.'), findsOneWidget);
    await tester.tap(find.text('Resume').hitTestable());
    await settle(tester);
    await tester.tap(find.text('Just resume'));
    await settle(tester);
    expect(rig.told, contains('/api/v1/sequences/run/resume'));
    link.send('sequence.resumed', {'sequence_id': 'run', 'state': 'running'});
    await settle(tester);
    expect(find.byType(AlertDialog), findsNothing);
    await closeLook(tester, shell);
  });

  testWidgets('Simple: a waiting run that is not the Plan asks in a pill too', (tester) async {
    final link = RigLink();
    final rig = waitingRig();
    final shell = await showLook(tester, Look.simple, rig, socket: link.call);
    link.send('sequence.paused', waits);
    await settle(tester);
    expect(find.text('Put the lens cap on.'), findsOneWidget);
    await tester.tap(find.text('Resume').hitTestable());
    await settle(tester);
    expect(rig.told, contains('/api/v1/sequences/run/resume'));
    link.send('sequence.resumed', {'sequence_id': 'run', 'state': 'running'});
    await settle(tester);
    expect(find.text('Put the lens cap on.'), findsNothing);
    await closeLook(tester, shell);
  });

  /// A wheel turned by hand that holds L, or [current], and waits for [pending].
  Map<String, Object?> wheel({int? pending, int current = 0}) => {
    'device_id': 'w',
    'state': 'connected',
    'name': 'Manual filter wheel',
    'manual': true,
    'slots': [
      for (final (i, n) in ['L', 'Ha'].indexed) {'position': i, 'name': n},
    ],
    'runtime': {
      'state': pending == null ? 'idle' : 'awaiting_user',
      'current_slot': current,
      'pending_slot': pending,
    },
  };
  const wheelPath = '/api/v1/equipment/filterwheel';
  final install = find.textContaining('Install the Ha filter');
  final isIn = find.text('Ha is in').hitTestable();

  /// The rig wants Ha while the app is open; an answer that is refused, one
  /// that never arrives in a dropped link's time, and one that works.
  Future<void> swapByHand(WidgetTester tester, Look look, {Size? size}) async {
    final link = RigLink();
    final rig = FakeRig({wheelPath: wheel()});
    final shell = await showLook(tester, look, rig, socket: link.call, size: size);
    expect(install, findsNothing);
    rig.answers[wheelPath] = wheel(pending: 1);
    link.send('equipment.filter_wheel.manual_swap', {
      'device_type': 'filterwheel',
      'pending_slot': 1,
      'pending_name': 'Ha',
      'current_slot': 0,
      'current_name': 'L',
    });
    await settle(tester);
    expect(install, findsOneWidget);
    expect(find.byType(AlertDialog), look == Look.full ? findsOneWidget : findsNothing);
    expect(rig.told.where((path) => path.startsWith(wheelPath)), isEmpty);

    rig.refuse['$wheelPath/installed'] = (409, 'The filter wheel is busy.');
    await tester.tap(isIn);
    await settle(tester);
    expect(find.textContaining('The filter wheel is busy.'), findsOneWidget);
    expect(install, findsOneWidget, reason: 'the run still waits for it');
    expect(isIn, findsOneWidget);

    link.drop();
    await tester.pump(const Duration(seconds: 1));
    link.comeBack();
    await tester.pump(const Duration(seconds: 15));
    await settle(tester);
    expect(install, findsOneWidget);

    rig.refuse.clear();
    rig.told.clear();
    rig.answers[wheelPath] = wheel(current: 1);
    await tester.tap(isIn);
    await settle(tester);
    expect(rig.told, contains('$wheelPath/installed'));
    expect(rig.sent['$wheelPath/installed'], {'position': 1});
    expect(install, findsNothing);
    await closeLook(tester, shell);
  }

  testWidgets('Full: a filter to swap by hand is asked in a window until it is in', (tester) async {
    await swapByHand(tester, Look.full);
  });
  testWidgets('Simple: a filter to swap by hand is asked in a pill until it is in', (tester) async {
    await swapByHand(tester, Look.simple);
  });
  testWidgets('Simple on an upright phone: a filter to swap by hand is asked in a pill until it is in', (tester) async {
    await swapByHand(tester, Look.phone);
  });
  testWidgets('Simple on a sideways phone: a filter to swap by hand is asked in a pill until it is in', (tester) async {
    await swapByHand(tester, Look.phone, size: const Size(844, 390));
  });

  for (final look in Look.values) {
    testWidgets('${look.title}: a hand swap that already waits when the app starts is asked', (tester) async {
      final shell = await showLook(tester, look, FakeRig({wheelPath: wheel(pending: 1)}));
      expect(install, findsOneWidget);
      await closeLook(tester, shell);
    });
  }

  for (final look in [Look.simple, Look.phone]) {
    testWidgets('${look.title}: on Monitor a missed Emergency Stop waits behind the filter question', (tester) async {
      final link = RigLink();
      final rig = FakeRig({wheelPath: wheel(pending: 1)});
      final shell = await showLook(tester, look, rig, socket: link.call);
      link.drop();
      await tester.pump(const Duration(seconds: 15));
      link.comeBack(missed: ['safety.emergency_stop']);
      await tester.pump(const Duration(seconds: 40));
      await settle(tester);
      await openPhoneMenu(tester);
      await tester.tap(find.text('Monitor').hitTestable());
      await settle(tester);
      Finder onMonitor(Finder f) => find.descendant(of: find.byKey(const Key('simple-monitor')), matching: f);
      final stop = onMonitor(find.textContaining('pressed while this app had no link'));
      expect(onMonitor(install), findsOneWidget);
      expect(stop, findsNothing);

      rig.answers[wheelPath] = wheel(current: 1);
      await tester.tap(onMonitor(isIn));
      await settle(tester);
      expect(onMonitor(install), findsNothing);
      expect(stop, findsOneWidget);
      await tester.pump(const Duration(minutes: 10));
      await settle(tester);
      expect(stop, findsOneWidget, reason: 'until the person closes it');
      await closeLook(tester, shell);
    });
  }

  for (final look in Look.values) {
    testWidgets('${look.title}: a hand swap put away with Later is asked again when the filter is wanted again', (tester) async {
      final link = RigLink();
      final shell = await showLook(tester, look, FakeRig({wheelPath: wheel(pending: 1)}), socket: link.call);
      await tester.tap(find.text('Later').hitTestable());
      await settle(tester);
      expect(install, findsNothing);
      link.send('equipment.filter_wheel.manual_swap', {
        'device_type': 'filterwheel',
        'pending_slot': 1,
        'pending_name': 'Ha',
        'current_slot': 0,
        'current_name': 'L',
        'asked_again': true,
      });
      await settle(tester);
      expect(install, findsOneWidget);
      await closeLook(tester, shell);
    });
  }

  const failed = GuideStartFailed('star did not move enough');
  final notStarted = find.textContaining("Guiding didn't start: star did not move enough.");

  testWidgets('Full: a guider start that failed late is told on the Setup tab', (tester) async {
    final shell = await showLook(tester, Look.full, FakeRig(), tab: 1);
    expect(shell.read(visitedTabsProvider), {1}, reason: 'the Live tab was never open');
    shell.read(guideStartLateFailureProvider.notifier).report(failed);
    await settle(tester);
    expect(find.descendant(of: find.byType(AlertDialog), matching: notStarted), findsOneWidget);
    await tester.tap(find.text('Close'));
    await settle(tester);
    expect(notStarted, findsNothing);
    await closeLook(tester, shell);
  });

  testWidgets('Full: a late guider failure goes on the Setup tab when the rig guides again', (tester) async {
    const guiderPath = '/api/v1/equipment/guider';
    Map<String, Object?> guider(String runtime) => {
      'device_id': 'g',
      'state': 'connected',
      'name': 'Guider',
      'runtime': {'state': runtime},
    };
    final rig = FakeRig({guiderPath: guider('calibrating')});
    final shell = await showLook(tester, Look.full, rig, tab: 1);
    expect(shell.read(visitedTabsProvider), {1}, reason: 'nothing else reads the guider');
    shell.read(guideStartLateFailureProvider.notifier).report(failed);
    rig.answers[guiderPath] = guider('stopped');
    await tester.pump(const Duration(seconds: 3));
    await settle(tester);
    expect(notStarted, findsOneWidget);
    rig.answers[guiderPath] = guider('guiding'); // the plan started it
    await tester.pump(const Duration(seconds: 11));
    await settle(tester);
    expect(notStarted, findsNothing);
    await closeLook(tester, shell);
  });

  testWidgets('Full: a guider start that failed late is told once on the Live tab too', (tester) async {
    final shell = await showLook(tester, Look.full, FakeRig(), tab: 3);
    expect(find.byKey(const Key('guide-toggle-button')), findsOneWidget);
    shell.read(guideStartLateFailureProvider.notifier).report(failed);
    await settle(tester);
    expect(notStarted, findsOneWidget);
    await closeLook(tester, shell);
  });

  for (final look in [Look.simple, Look.phone]) {
    testWidgets('${look.title}: a guider start that failed late is told once, in a pill', (tester) async {
      final shell = await showLook(tester, look, FakeRig());
      shell.read(guideStartLateFailureProvider.notifier).report(failed);
      await settle(tester);
      expect(notStarted, findsOneWidget);
      expect(find.byType(AlertDialog), findsNothing);
      await closeLook(tester, shell);
    });
  }
}
