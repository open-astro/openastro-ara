import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:openastroara/state/plan_edit_lost_state.dart';

import 'fake_rig.dart';
import 'looks.dart';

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
}
