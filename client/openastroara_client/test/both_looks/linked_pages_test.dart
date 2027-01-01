import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:openastroara/features/feature_list.dart';
import 'package:openastroara/state/app_locale_state.dart';

import 'fake_rig.dart';
import 'looks.dart';
import 'way_in.dart';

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

  for (final look in Look.values) {
    testWidgets('${look.title}: the check before bed is in Brazilian Portuguese', (
      tester,
    ) async {
      final shell = await showLook(
        tester,
        look,
        FakeRig({
          _check: {
            'generated_utc': '2026-07-18T04:00:00Z',
            'items': <Object>[],
            'unattended_window_source': 'sun',
            'all_good': true,
          },
        }),
      );
      final check = features.singleWhere((f) => f.name == 'Before you sleep check');
      final way = switch (look) {
        Look.simple => check.simple,
        Look.phone => check.phone,
        Look.full => check.full,
      };
      expect(await follow(tester, look, way as Way), isNull);
      // The way in is written in English, so the language changes on the page.
      shell.read(appLocaleProvider.notifier).set(const Locale('pt', 'BR'));
      await settle(tester);
      for (final line in [
        'Sequência desta noite — verificação pré-voo',
        'Horas sem supervisão: escuridão astronômica (o sol decide)',
        'Aparelho do alarme: nenhum cliente conectado',
        'Eu sei — vou dormir',
      ]) {
        expect(find.text(line), findsOneWidget);
      }
      await closeLook(tester, shell);
    });
  }
}
