import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:openastroara/screens/simple/simple_rig_setup_sheet.dart';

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

  // A guider with no calibration, and the fake rig's telescope is not set.
  FakeRig bareRig() => FakeRig({
    '/api/v1/equipment/guider/live/calibration': {
      'connected': true,
      'run_state': 'idle',
      'verdict': 'redo',
    },
  });

  for (final look in [Look.simple, Look.phone]) {
    testWidgets('${look.title} opens the Rig setup sheet by itself', (
      tester,
    ) async {
      final shell = await showLook(
        tester,
        look,
        bareRig(),
        rigSetup: true,
        socket: RigLink().call,
      );
      expect(find.byKey(const Key('simple-rig-setup')), findsOneWidget);
      await closeLook(tester, shell);
    });
  }

  testWidgets('turning the phone keeps the Rig setup host', (tester) async {
    final shell = await showLook(tester, Look.phone, bareRig());
    final host = tester.state(find.byType(SimpleRigSetupHost));
    for (final size in [const Size(844, 390), Look.phone.size]) {
      tester.view.physicalSize = size;
      await settle(tester);
      expect(
        tester.state(find.byType(SimpleRigSetupHost)),
        same(host),
        reason: '$size',
      );
    }
    await closeLook(tester, shell);
  });
}
