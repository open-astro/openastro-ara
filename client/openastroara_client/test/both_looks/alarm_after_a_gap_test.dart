import 'package:flutter/widgets.dart' show AppLifecycleState;
import 'package:flutter_test/flutter_test.dart';
import 'package:openastroara/state/alarm/safety_alarm_state.dart';

import 'fake_rig.dart';
import 'looks.dart';

const _verdict = '/api/v1/safety/verdict';
const _wind = 'wind 54 km/h over the 36 km/h limit';
const _unsafe = {
  'state': 'unsafe',
  'reasons': [_wind],
  'since': '2026-12-15T02:14:00Z',
};
const _planRuns = {
  '/api/v1/sequences': {
    'items': [
      {'id': 's1', 'name': 'Night', 'current_run_state': 'paused'},
    ],
    'has_more': false,
  },
};

/// #2467 — the safety alarm follows what the rig says when the app was away.
void main() {
  setUpAll(prepareLooks);

  for (final look in Look.values) {
    testWidgets(
      '${look.title}: opening the app on an unsafe rig shows the alarm with its reason and time, and it rings for a plan',
      (tester) async {
        final shell = await showLook(
          tester,
          look,
          FakeRig({_verdict: _unsafe, ..._planRuns}),
          socket: RigLink().call,
        );
        expect(find.text('SAFETY ALERT').hitTestable(), findsOneWidget);
        expect(find.textContaining(_wind).hitTestable(), findsOneWidget);
        expect(
          find.textContaining('Unsafe since').hitTestable(),
          findsOneWidget,
        );
        await tester.pump(const Duration(seconds: 6));
        expect(shell.read(safetyAlarmProvider).ringing, isTrue);
        await closeLook(tester, shell);
      },
    );

    testWidgets(
      '${look.title}: with no plan the alarm shows without its tone, and says nothing of one',
      (tester) async {
        final shell = await showLook(
          tester,
          look,
          FakeRig({_verdict: _unsafe}),
          socket: RigLink().call,
        );
        expect(find.text('SAFETY ALERT').hitTestable(), findsOneWidget);
        expect(find.text('Silence it before it sounds'), findsNothing);
        expect(find.textContaining('This phone sounds'), findsNothing);
        await tester.pump(const Duration(seconds: 10));
        expect(shell.read(safetyAlarmProvider).ringing, isFalse);
        await closeLook(tester, shell);
      },
    );

    testWidgets(
      '${look.title}: a gap with no replay starts the alarm that was missed, and ends the one that is over',
      (tester) async {
        final link = RigLink();
        final rig = FakeRig();
        final shell = await showLook(tester, look, rig, socket: link.call);
        Future<void> gap() async {
          link.drop();
          await tester.pump(const Duration(seconds: 2));
          link.comeBack();
          await tester.pump(const Duration(seconds: 40));
          await settle(tester);
        }

        expect(find.text('SAFETY ALERT'), findsNothing);
        rig.answers[_verdict] = _unsafe;
        await gap();
        expect(find.text('SAFETY ALERT').hitTestable(), findsOneWidget);
        expect(shell.read(safetyAlarmProvider).ringing, isTrue);

        rig.answers[_verdict] = {'state': 'safe', 'reasons': <String>[]};
        await gap();
        expect(find.text('SAFETY ALERT'), findsNothing);
        await closeLook(tester, shell);
      },
    );

    testWidgets('${look.title}: coming back to the app reads the rig again', (
      tester,
    ) async {
      final rig = FakeRig();
      final shell = await showLook(tester, look, rig, socket: RigLink().call);
      rig.answers[_verdict] = _unsafe;
      for (final state in [
        AppLifecycleState.inactive,
        AppLifecycleState.hidden,
        AppLifecycleState.paused,
        AppLifecycleState.hidden,
        AppLifecycleState.inactive,
        AppLifecycleState.resumed,
      ]) {
        tester.binding.handleAppLifecycleStateChanged(state);
      }
      await settle(tester);
      expect(find.text('SAFETY ALERT').hitTestable(), findsOneWidget);
      await closeLook(tester, shell);
    });
  }
}
