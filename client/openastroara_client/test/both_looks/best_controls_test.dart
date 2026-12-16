import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:openastroara/screens/simple/simple_best_screen.dart';
import 'package:openastroara/screens/simple/simple_shell.dart';
import 'package:openastroara/state/app_locale_state.dart';
import 'package:openastroara/state/app_shell_state.dart';
import 'package:openastroara/state/settings/settings_nav.dart';
import 'package:openastroara/state/sky_atlas/sky_atlas_state.dart';
import 'package:openastroara/state/sky_atlas/tonights_best_list_state.dart';

import 'fake_rig.dart';
import 'looks.dart';

Future<ProviderContainer> _open(WidgetTester tester, Look look) async {
  final c = await showLook(tester, look, FakeRig());
  if (look == Look.full) {
    c.read(selectedTabIndexProvider.notifier).select(kPlanningTabIndex);
    await settle(tester);
    c.read(skyAtlasModeProvider.notifier).set(SkyAtlasMode.tonightsSky);
    await settle(tester);
    await tester.tap(find.byKey(const Key('best-controls-toggle')));
  } else {
    unawaited(
      Navigator.of(tester.element(find.byType(SimpleShell))).push(
        MaterialPageRoute<void>(
          builder: (_) => TonightsBestScreen(onBack: () {}, onImage: (_) {}),
        ),
      ),
    );
  }
  await settle(tester);
  await settle(tester);
  return c;
}

void main() {
  setUpAll(prepareLooks);

  for (final (look, scale) in [
    (Look.phone, 1.0),
    (Look.phone, 2.0),
    (Look.full, 1.0),
  ]) {
    testWidgets(
      '${look.title}: every way to sort is whole and as big as the rest, at ${scale}x text',
      (tester) async {
        tester.platformDispatcher.textScaleFactorTestValue = scale;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        final c = await _open(tester, look);
        for (final locale in [const Locale('en'), const Locale('pt', 'BR')]) {
          c.read(appLocaleProvider.notifier).set(locale);
          await settle(tester);
          for (final id in ['score', 'hours', 'transit', 'altitude']) {
            final chip = find.byKey(Key('best-sort-$id'));
            await tester.ensureVisible(chip);
            await tester.pump();
            expect(chip.hitTestable(), findsOneWidget);
            final words = find.descendant(
              of: chip,
              matching: find.byType(Text),
            );
            final box = tester.renderObject<RenderBox>(words);
            final drawn = tester.getRect(words);
            final reason = '$locale $id';
            expect(
              drawn.height,
              closeTo(box.size.height, 0.01),
              reason: reason,
            );
            expect(
              box.size.width,
              greaterThanOrEqualTo(
                box.getMaxIntrinsicWidth(double.infinity) - 0.01,
              ),
              reason: reason,
            );
            final room = tester.getRect(chip);
            expect(room.height, greaterThanOrEqualTo(44), reason: reason);
            expect(drawn.left, greaterThanOrEqualTo(room.left), reason: reason);
            expect(drawn.right, lessThanOrEqualTo(room.right), reason: reason);
            expect(
              room.right,
              lessThanOrEqualTo(look.size.width),
              reason: reason,
            );
          }
        }
        await tester.tap(find.byKey(const Key('best-sort-altitude')));
        await settle(tester);
        expect(c.read(tonightsBestChoicesProvider).sort, BestSort.altitudeNow);
        await closeLook(tester, c);
      },
    );
  }
}
