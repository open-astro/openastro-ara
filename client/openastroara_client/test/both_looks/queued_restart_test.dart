import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:openastroara/features/feature_list.dart';

import 'fake_rig.dart';
import 'looks.dart';
import 'way_in.dart';

void main() {
  setUpAll(prepareLooks);

  final feature = features.firstWhere(
    (f) => f.name == 'Live server log and server restart',
  );

  for (final look in Look.values) {
    testWidgets('${look.title}: a restart that waits shows, and Cancel ends it', (
      tester,
    ) async {
      final rig = FakeRig({
        '/api/v1/server/state': {
          'pending_restart': {
            'reason': 'operator_requested',
            'requested_utc': '2026-12-25T21:00:00Z',
            'planned_at_utc': null,
            'restart_on_idle': true,
          },
        },
      });
      final link = RigLink();
      final shell = await showLook(tester, look, rig, socket: link.call);
      final way = switch (look) {
        Look.simple => feature.simple,
        Look.phone => feature.phone,
        Look.full => feature.full,
      };
      expect(await follow(tester, look, way as Way), isNull);
      final waits = find.text('Restarts when the rig is idle');
      expect(waits, findsOneWidget);

      final cancel = find
          .ancestor(of: waits, matching: find.byType(Row))
          .first;
      await tester.tap(
        find.descendant(of: cancel, matching: find.text('Cancel')),
      );
      await settle(tester);

      expect(rig.told, contains('/api/v1/server/restart-on-idle'));
      expect(waits, findsNothing);
      expect(find.text('Restart when idle'), findsOneWidget);

      // Another device asks for one.
      link.send('server.restart_pending');
      await settle(tester);
      expect(waits, findsOneWidget);
      await closeLook(tester, shell);
    });
  }
}
