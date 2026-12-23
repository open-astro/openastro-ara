import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'fake_rig.dart';
import 'looks.dart';

const _check = '/api/v1/preflight/today';

void main() {
  setUpAll(prepareLooks);

  for (final look in [Look.simple, Look.phone]) {
    testWidgets('${look.title}: the check before bed is read anew each time it opens', (
      tester,
    ) async {
      final rig = FakeRig();
      final c = await showLook(tester, look, rig);
      await tester.tap(find.byTooltip('Settings').first);
      await settle(tester);
      if (look == Look.phone) {
        await tester.tap(find.byKey(const Key('simple-menu-nav-Rig')));
        await settle(tester);
      }
      for (var opened = 1; opened <= 2; opened++) {
        final link = find.byKey(const Key('simple-pre-sleep'));
        await tester.ensureVisible(link);
        await settle(tester);
        final before = rig.asked.where((p) => p == _check).length;
        await tester.tap(link);
        await settle(tester);
        expect(find.byType(AlertDialog), findsNothing);
        expect(find.text('Before you sleep'), findsWidgets);
        expect(
          rig.asked.where((p) => p == _check).length,
          greaterThan(before),
          reason: 'opened $opened',
        );
        await tester.pageBack();
        await settle(tester);
      }
      await closeLook(tester, c);
    });
  }
}
