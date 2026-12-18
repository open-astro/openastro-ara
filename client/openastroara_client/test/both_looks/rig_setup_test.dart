import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'fake_rig.dart';
import 'looks.dart';

/// Gap 2 of ADR 0027 in the real app: Standard opens its Rig setup window by
/// itself while the rig still lacks something, as Simple opens its sheet.
void main() {
  setUpAll(prepareLooks);

  testWidgets(
    'Standard opens the Rig setup window by itself in the app, with its fixes',
    (tester) async {
      // A guider that is not connected: its calibration cannot be checked yet.
      final rig = FakeRig({
        '/api/v1/equipment/guider': {
          'device_id': 'd',
          'state': 'disconnected',
          'name': 'G',
        },
      });
      final shell = await showLook(tester, Look.full, rig, rigSetup: true);
      expect(find.byKey(const Key('rig-setup-window')), findsOneWidget);
      expect(find.text('Open the guider'), findsOneWidget);
      await tester.tap(find.byKey(const Key('rig-setup-not-now')));
      await settle(tester);
      expect(find.byKey(const Key('rig-setup-window')), findsNothing);
      await closeLook(tester, shell);
    },
  );
}
