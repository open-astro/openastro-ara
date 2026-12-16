import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:openastroara/features/feature_list.dart';
import 'package:openastroara/state/app_locale_state.dart';
import 'package:openastroara/state/settings/settings_nav.dart';

import 'fake_rig.dart';
import 'looks.dart';
import 'way_in.dart';

const _all = Way([
  'tip:Settings',
  '#simple-all-settings',
], shows: 'Unattended running');

void main() {
  setUpAll(prepareLooks);

  const pt = Locale('pt', 'BR');
  for (final (title, size, text, locale, answers) in [
    ('a phone', const Size(390, 844), 1.0, null, true),
    ('a small phone with large text', const Size(360, 640), 1.5, null, true),
    ('a phone in Portuguese', const Size(390, 844), 1.0, pt, true),
    ('a phone held sideways', const Size(844, 390), 1.0, null, true),
    (
      'a small phone held sideways with large text',
      const Size(740, 360),
      1.5,
      pt,
      true,
    ),
    (
      'a small phone held sideways while the rig does not answer',
      const Size(740, 360),
      1.5,
      pt,
      false,
    ),
  ]) {
    testWidgets('every settings page fits $title', (tester) async {
      final rig = FakeRig({
        '/api/v1/server/internal-state': <String, Object?>{},
      });
      if (!answers) {
        rig.answers.removeWhere((path, _) => path.contains('/profile/'));
      }
      final container = await showLook(tester, Look.phone, rig);
      expect(await follow(tester, Look.phone, _all), isNull);
      tester.view.physicalSize = size;
      tester.platformDispatcher.textScaleFactorTestValue = text;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      container.read(appLocaleProvider.notifier).set(locale);
      await settle(tester);

      final wrong = <String>{};
      final report = FlutterError.onError;
      for (final page in [for (final g in simpleSettingsGroups) ...g.panels]) {
        FlutterError.onError = (d) {
          if (!'${d.exception}'.contains('overflowed')) return report?.call(d);
          final where = RegExp(r'lib/[\w/]+\.dart:\d+').firstMatch('$d')?[0];
          wrong.add('${page.id}: ${d.exception} ($where)');
        };
        container
            .read(selectedSettingsPanelProvider.notifier)
            .select(page.id);
        await settle(tester);
        // Down to its end, so every row is drawn.
        final list = find.byType(Scrollable).hitTestable();
        for (final s in tester.stateList<ScrollableState>(list).toList()) {
          while (s.mounted &&
              s.position.axis == Axis.vertical &&
              s.position.extentAfter > 0) {
            s.position.jumpTo(
              (s.position.pixels + 200).clamp(0, s.position.maxScrollExtent),
            );
            await tester.pump();
          }
        }
      }
      FlutterError.onError = report;
      expect(wrong, isEmpty);
      await closeLook(tester, container);
    });
  }
}
