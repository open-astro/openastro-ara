import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:openastroara/features/feature_list.dart';
import 'package:openastroara/screens/wizard/screens/screen_data_and_review.dart';
import 'package:openastroara/state/app_locale_state.dart';
import 'package:openastroara/state/wizard_state.dart';

import '../support/fake_section_rig.dart' show rigDefaults;
import '../support/review_page.dart';
import 'fake_rig.dart';
import 'looks.dart';
import 'way_in.dart';

/// Every look opens the one set-up wizard; its last page says what the new
/// profile will hold.
void main() {
  setUpAll(prepareLooks);

  Way into(Look look) => look == Look.full
      ? const Way(['Run profile wizard'], shows: 'Stage 1 — Welcome')
      : const Way([
          'tip:Settings',
          '#simple-all-settings',
          'Run wizard again',
          'Open wizard',
        ], shows: 'Stage 1 — Welcome');

  for (final look in Look.values) {
    testWidgets('the set-up review shows the real values in ${look.title}', (
      tester,
    ) async {
      final c = await showLook(tester, look, FakeRig());
      expect(await follow(tester, look, into(look)), isNull);
      c.read(wizardControllerProvider.notifier).jumpTo(5);
      await settle(tester);

      final page = readReview(tester);
      expect(page['Connection'], {
        'AlpacaBridge': 'Ara will look for it when it connects',
      });
      expect(page['Plate solving'], containsPair('Solver', 'Built in'));
      expect(page['Autofocus'], containsPair('Step size', 'Automatic'));
      expect(page['File saving'], containsPair('Folder', '/media/openastroara'));
      expect(page['Imaging defaults'], containsPair('Exposure', '5 s'));
      expect(page['Profile basics'], containsPair('Latitude', '41°'));
      expect(find.textContaining('Not set'), findsNothing);
      expect(stopInReach(), isTrue);
      expect(tester.takeException(), isNull);
      await closeLook(tester, c);
    });

    testWidgets('the set-up review still flags a missing location in '
        '${look.title}', (tester) async {
      final c = await showLook(
        tester,
        look,
        FakeRig({'/api/v1/profile/site': rigDefaults['site']}),
      );
      expect(await follow(tester, look, into(look)), isNull);
      c.read(wizardControllerProvider.notifier).jumpTo(5);
      await settle(tester);
      expect(readReview(tester)['Profile basics']!['Latitude'], 'Not set');
      expect(find.textContaining('Not set'), findsNWidgets(2));
      await closeLook(tester, c);
    });
  }

  for (final (width, text) in [(320.0, 1.0), (320.0, 2.0), (390.0, 2.0)]) {
    testWidgets('the set-up review fits a ${width.round()} px phone at text '
        'size $text', (tester) async {
      final c = await showLook(tester, Look.phone, FakeRig());
      expect(await follow(tester, Look.phone, into(Look.phone)), isNull);
      c.read(wizardControllerProvider.notifier).jumpTo(5);
      await settle(tester);

      final cut = <String>{};
      final report = FlutterError.onError;
      FlutterError.onError = (d) {
        if (!'${d.exception}'.contains('overflowed')) return report?.call(d);
        cut.add('$d');
      };
      tester.view.physicalSize = Size(width, 844);
      tester.platformDispatcher.textScaleFactorTestValue = text;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      for (final locale in [null, const Locale('pt', 'BR')]) {
        c.read(appLocaleProvider.notifier).set(locale);
        await settle(tester);
        for (final line in tester.widgetList<Text>(
          find.descendant(
            of: find.byType(ScreenReview),
            matching: find.byType(Text),
          ),
        )) {
          final at = tester.getRect(find.byWidget(line));
          expect(at.left, greaterThanOrEqualTo(0), reason: line.data);
          expect(at.right, lessThanOrEqualTo(width), reason: line.data);
        }
        final save = tester.getRect(find.byType(FilledButton).last);
        expect(save.right, lessThanOrEqualTo(width));
      }
      FlutterError.onError = report;
      expect(cut, isEmpty);
      await closeLook(tester, c);
    });
  }
}
