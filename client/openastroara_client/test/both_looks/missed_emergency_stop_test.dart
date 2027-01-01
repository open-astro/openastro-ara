import 'package:flutter_test/flutter_test.dart';
import 'package:openastroara/state/alarm/safety_alarm_state.dart';

import 'fake_rig.dart';
import 'looks.dart';

/// #2467 — an Emergency Stop from the time the app had no link is told, and
/// does not ring as a new one.
void main() {
  setUpAll(prepareLooks);

  for (final look in Look.values) {
    testWidgets(
      '${look.title}: an Emergency Stop the app missed is a message with its time and no alarm, and a live one still rings',
      (tester) async {
        final link = RigLink();
        final shell = await showLook(tester, look, FakeRig(), socket: link.call);
        link.drop();
        await tester.pump(const Duration(seconds: 15));
        link.comeBack(
          missed: ['safety.unsafe', 'safety.emergency_stop', 'safety.safe'],
        );
        await tester.pump(const Duration(seconds: 40));
        await settle(tester);
        final message = find.textContaining(RegExp(r'^Emergency Stop, .*\d\d:\d\d: '));
        expect(message.hitTestable(), findsOneWidget);
        expect(find.text('SAFETY ALERT'), findsNothing);
        await tester.pump(const Duration(minutes: 10));
        await settle(tester);
        expect(message.hitTestable(), findsOneWidget, reason: 'until it is closed');

        link.send('safety.emergency_stop');
        await settle(tester);
        expect(find.text('SAFETY ALERT').hitTestable(), findsOneWidget);
        await tester.pump(const Duration(seconds: 6));
        expect(shell.read(safetyAlarmProvider).ringing, isTrue);
        await closeLook(tester, shell);
      },
    );
  }
}
