import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:openastroara/widgets/emergency_stop_button.dart';

import 'fake_rig.dart';
import 'looks.dart';

const _abort = '/api/v1/equipment/telescope/abort';

/// A mount that moves can be stopped, and one that rests is not asked to stop,
/// also when the app cannot read what is in the rig's slew events.
void main() {
  setUpAll(prepareLooks);

  for (final look in Look.values) {
    testWidgets('${look.title}: a slew event that cannot be read still opens and ends the stop of a moving mount', (tester) async {
      final link = RigLink();
      final rig = FakeRig();
      final shell = await showLook(tester, look, rig, socket: link.call);
      // Standard's button over every tab; Simple has its own Stop, always out.
      final button = find.byKey(const ValueKey('stop_mount_button')).hitTestable();
      Future<int> stops() async {
        rig.told.clear();
        await tester.sendKeyEvent(LogicalKeyboardKey.space);
        await settle(tester);
        return rig.told.where((p) => p == _abort).length;
      }

      expect(await stops(), 0, reason: 'nothing moves');
      for (final broken in [
        const <String, Object?>{},
        const {'target_ra_hours': '9.92', 'final_ra_hours': true, 'duration_seconds': 'long'},
      ]) {
        link.send('telescope.slew_started', broken);
        await settle(tester);
        expect(button, look == Look.full ? findsOneWidget : findsNothing);
        expect(find.byType(EmergencyStopButton).hitTestable(), findsOneWidget);
        expect(await stops(), 1, reason: 'Space stops it');
        link.send('telescope.slew_complete', broken);
        await settle(tester);
        expect(button, findsNothing);
        expect(await stops(), 0, reason: 'nothing moves any more');
      }
      await closeLook(tester, shell);
    });
  }
}
