import 'package:flutter/rendering.dart'
    show RenderCustomPaint, RenderObject, RenderParagraph, debugOnProfilePaint;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:openastroara/state/app_locale_state.dart';
import 'package:openastroara/state/app_shell_state.dart';
import 'package:openastroara/state/settings/settings_nav.dart';
import 'package:openastroara/state/sky_atlas/sky_atlas_state.dart';
import 'package:openastroara/state/sky_atlas/tonight_sky_state.dart';
import 'package:openastroara/state/sky_atlas/tonights_best_list_state.dart';
import 'package:openastroara/util/sky_tonight.dart' show CompassPoint;
import 'package:openastroara/util/tonight_sky_local.dart';
import 'package:openastroara/widgets/sky_atlas/night_curve.dart';

import '../support/settings_values.dart';
import 'fake_rig.dart';
import 'looks.dart';
import 'way_in.dart';

/// Late on a December evening where the fake rig stands.
final _now = DateTime.utc(2026, 12, 26, 3, 40);

/// The whole night of a real ranking, each target with its way over the sky.
final _ranked = tonightsBestProvider.overrideWith(
  (ref) async => computeTonightSkyLocal(
    site: const TestSiteSettings(latitudeDeg: 41, longitudeDeg: -74),
    optics: null,
    atUtc: _now,
    limit: 30,
    restOfNight: true,
  ),
);

/// Tonight's Best with [_ranked] in it.
Future<ProviderContainer> _list(
  WidgetTester tester,
  Look look, {
  Size? size,
}) async {
  final c = await showLook(
    tester,
    look,
    FakeRig(),
    size: size,
    clock: () => _now,
    overrides: [_ranked],
  );
  if (look == Look.full) {
    c.read(selectedTabIndexProvider.notifier).select(kPlanningTabIndex);
    await settle(tester);
    c.read(skyAtlasModeProvider.notifier).set(SkyAtlasMode.tonightsSky);
  } else {
    await tapInPhoneMenu(tester, 'companion-section-best');
  }
  await settle(tester);
  await settle(tester);
  return c;
}

Future<ProviderContainer> _open(WidgetTester tester, Look look) async {
  final c = await showLook(tester, look, FakeRig());
  if (look == Look.full) {
    c.read(selectedTabIndexProvider.notifier).select(kPlanningTabIndex);
    await settle(tester);
    c.read(skyAtlasModeProvider.notifier).set(SkyAtlasMode.tonightsSky);
    await settle(tester);
    await tester.tap(find.byKey(const Key('best-controls-toggle')));
  } else {
    await tapInPhoneMenu(tester, 'companion-section-best');
    await tester.tap(find.byKey(const Key('best-sort')));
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
            final reason = '$locale $id';
            final room = tester.getRect(chip);
            expect(room.height, greaterThanOrEqualTo(44), reason: reason);
            expect(
              room.right,
              lessThanOrEqualTo(look.size.width),
              reason: reason,
            );
            // A row of the phone's sheet says under its name what it sorts by.
            final said = find.descendant(
              of: chip,
              matching: find.byType(Text),
            );
            expect(said, findsNWidgets(look == Look.phone ? 2 : 1));
            for (final text in said.evaluate()) {
              final words = find.byElementPredicate((e) => e == text);
              final box = tester.renderObject<RenderParagraph>(words);
              final drawn = tester.getRect(words);
              expect(
                drawn.height,
                closeTo(box.size.height, 0.01),
                reason: reason,
              );
              // A row may go over lines, but never through a word.
              expect(
                box.size.width,
                greaterThanOrEqualTo(
                  (look == Look.phone
                          ? box.getMinIntrinsicWidth(double.infinity)
                          : box.getMaxIntrinsicWidth(double.infinity)) -
                      0.01,
                ),
                reason: reason,
              );
              expect(box.didExceedMaxLines, isFalse, reason: reason);
              expect(
                drawn.left,
                greaterThanOrEqualTo(room.left),
                reason: reason,
              );
              expect(
                drawn.right,
                lessThanOrEqualTo(room.right),
                reason: reason,
              );
            }
          }
        }
        await tester.tap(find.byKey(const Key('best-sort-altitude')));
        await settle(tester);
        expect(c.read(tonightsBestChoicesProvider).sort, BestSort.altitudeNow);
        await closeLook(tester, c);
      },
    );
  }

  for (final (look, size, scale) in [
    (Look.phone, null, 1.0),
    (Look.phone, null, 2.0),
    (Look.phone, const Size(844, 390), 1.0),
    (Look.phone, const Size(667, 375), 2.0),
    (Look.simple, null, 1.0),
    (Look.full, null, 1.0),
  ]) {
    final where =
        '${look.title}${size == null ? '' : ' at ${size.width.round()} x ${size.height.round()}'}'
        ', ${scale}x text';

    testWidgets('$where: every direction is whole, big enough for a finger, and filters the list', (
      tester,
    ) async {
      tester.platformDispatcher.textScaleFactorTestValue = scale;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final c = await _list(tester, look, size: size);
      final all = c.read(tonightsBestListProvider).value!.length;
      final open = find.byKey(
        Key(look == Look.full ? 'best-controls-toggle' : 'best-filter'),
      );
      await tester.ensureVisible(open);
      await settle(tester);
      await tester.tap(open);
      await settle(tester);
      for (final locale in [const Locale('en'), const Locale('pt', 'BR')]) {
        c.read(appLocaleProvider.notifier).set(locale);
        await settle(tester);
        for (final d in CompassPoint.values) {
          final chip = find.byKey(Key('best-direction-${d.name}'));
          final reason = '$locale ${d.name}';
          await tester.ensureVisible(chip);
          await tester.pump();
          expect(chip.hitTestable(), findsOneWidget, reason: reason);
          final room = tester.getRect(chip);
          expect(room.height, greaterThanOrEqualTo(44), reason: reason);
          expect(room.width, greaterThanOrEqualTo(44), reason: reason);
          final words = find.descendant(
            of: chip,
            matching: find.byType(RichText),
          );
          expect(
            tester.renderObject<RenderParagraph>(words).didExceedMaxLines,
            isFalse,
            reason: reason,
          );
          expect(tester.getSize(words).width, lessThan(room.width), reason: reason);
        }
        final north = tester
            .getSemantics(find.byKey(const Key('best-direction-n')))
            .label;
        expect(
          north,
          locale.languageCode == 'pt' ? 'Direção\nnorte' : 'Direction\nnorth',
        );
      }
      final north = find.byKey(const Key('best-direction-n'));
      await tester.ensureVisible(north);
      await tester.pump();
      await tester.tap(north);
      await settle(tester);
      expect(c.read(tonightsBestChoicesProvider).directions, {CompassPoint.n});
      final kept = c.read(tonightsBestListProvider).value!;
      expect(kept.length, inExclusiveRange(0, all));
      // The phone's bar counts it, and its list says which.
      if (look != Look.full) {
        expect(
          find.descendant(of: open, matching: find.text('Filtrar · 1')),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: find.byKey(const Key('best-rows')),
            matching: find.textContaining(RegExp(r'(^| · )N$')),
          ),
          findsOneWidget,
        );
      }
      expect(tester.takeException(), isNull);
      await closeLook(tester, c);
    });

    testWidgets('$where: every row in view draws its height curve, whole', (
      tester,
    ) async {
      tester.platformDispatcher.textScaleFactorTestValue = scale;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final c = await _list(tester, look, size: size);
      final rows = c.read(tonightsBestListProvider).value!;
      final first = find.byKey(Key('best-curve-${rows.first.object.id}'));
      expect(first, findsOneWidget);
      expect(
        tester.getSemantics(first).label,
        contains('Highest tonight at '),
      );
      expect(tester.getSize(first).width, greaterThanOrEqualTo(72));
      expect(tester.getSize(first).height, greaterThanOrEqualTo(20));
      expect(
        tester.getRect(first).right,
        lessThanOrEqualTo(tester.view.physicalSize.width),
      );
      // Standard builds the rows in view only.
      if (look != Look.full) {
        expect(find.byType(NightCurve), findsNWidgets(rows.length));
      }
      expect(tester.takeException(), isNull);
      await closeLook(tester, c);
    });
  }

  testWidgets('scrolling the list paints no height curve again', (tester) async {
    final c = await _list(tester, Look.phone);
    var painted = 0;
    debugOnProfilePaint = (RenderObject o) {
      if (o is RenderCustomPaint && o.painter is NightCurvePainter) painted++;
    };
    addTearDown(() => debugOnProfilePaint = null);
    final list = find.byKey(const Key('best-list'));
    final before = tester.getTopLeft(find.byType(NightCurve).first).dy;
    final finger = await tester.startGesture(tester.getCenter(list));
    for (var i = 0; i < 10; i++) {
      await finger.moveBy(const Offset(0, -30));
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(tester.getTopLeft(find.byType(NightCurve).first).dy, lessThan(before - 200));
    expect(painted, 0);
    await finger.up();
    debugOnProfilePaint = null;
    await closeLook(tester, c);
  });
}
