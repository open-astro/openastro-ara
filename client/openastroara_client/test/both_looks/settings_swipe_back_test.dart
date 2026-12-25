import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:openastroara/features/feature_list.dart';
import 'package:openastroara/screens/settings/settings_shell.dart';
import 'package:openastroara/widgets/settings/editable_field.dart';

import 'fake_rig.dart';
import 'looks.dart';
import 'way_in.dart';

const _all = Way([
  'tip:Settings',
  '#simple-all-settings',
], shows: 'Unattended running');

// In a file of its own: the app's theme takes the platform of its first test.
void main() {
  setUpAll(prepareLooks);

  testWidgets(
    'on an iPad a swipe from the edge goes back until something is typed',
    (tester) async {
      final container = await showLook(
        tester,
        Look.simple,
        FakeRig({'/api/v1/server/internal-state': <String, Object?>{}}),
        platform: TargetPlatform.iOS,
      );
      Future<void> swipe() async {
        final finger = await tester.startGesture(const Offset(3, 450));
        for (final far in [30.0, 900.0]) {
          await finger.moveBy(Offset(far, 0));
          await tester.pump();
        }
        await finger.up();
        await settle(tester);
      }

      final field = find.descendant(
        of: find.widgetWithText(EditableNumberRow, 'Resume delay (min)'),
        matching: find.byType(EditableText),
      );
      Future<void> type(String text) async {
        await tester.tap(field);
        await tester.enterText(field, text);
        await tester.pump();
      }

      expect(await follow(tester, Look.simple, _all), isNull);
      await tester.tap(find.text('When to stop').first);
      await settle(tester);
      await type('10'); // the cursor is in it, and nothing changed
      await swipe();
      expect(find.byType(SettingsShell), findsNothing);

      await tester.tap(find.byKey(const Key('simple-all-settings')));
      await settle(tester);
      await type('77');
      await swipe();
      expect(find.byType(SettingsShell), findsOneWidget);
      await tester.tap(find.byTooltip('Back').hitTestable().last);
      await settle(tester);
      expect(
        find.text('Your changes in Settings are not saved.'),
        findsOneWidget,
      );
      await closeLook(tester, container);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.iOS),
  );
}
