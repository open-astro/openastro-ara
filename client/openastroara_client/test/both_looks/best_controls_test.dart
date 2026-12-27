import 'package:flutter/rendering.dart'
    show RenderCustomPaint, RenderObject, RenderParagraph, debugOnProfilePaint;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:openastroara/l10n/app_localizations.dart';
import 'package:openastroara/services/tonight_sky_api.dart';
import 'package:openastroara/state/app_locale_state.dart';
import 'package:openastroara/state/app_shell_state.dart';
import 'package:openastroara/state/settings/settings_nav.dart';
import 'package:openastroara/state/sky_atlas/sky_atlas_state.dart';
import 'package:openastroara/state/sky_atlas/tonight_sky_state.dart';
import 'package:openastroara/state/sky_atlas/tonights_best_list_state.dart';
import 'package:openastroara/util/sky_tonight.dart' show CompassPoint;
import 'package:openastroara/util/tonight_sky_local.dart';
import 'package:openastroara/widgets/sky_atlas/best_controls.dart';
import 'package:openastroara/widgets/sky_atlas/night_curve.dart';

import '../support/settings_values.dart';
import 'fake_rig.dart';
import 'looks.dart';
import 'way_in.dart';

/// Late on a December evening where the fake rig stands.
final _now = DateTime.utc(2026, 12, 26, 3, 40);

/// The whole night of a real ranking, each target with its way over the sky.
List<TonightSkyObject> _rank(int limit) => computeTonightSkyLocal(
  site: const TestSiteSettings(latitudeDeg: 41, longitudeDeg: -74),
  optics: null,
  atUtc: _now,
  limit: limit,
  restOfNight: true,
);

/// Standard's equipment chips run over in the top bar at large text, on every
/// tab: their overflow alone is let go.
WidgetTesterCallback _apartFromEquipmentChips(WidgetTesterCallback body) =>
    (tester) async {
      final report = FlutterError.onError;
      FlutterError.onError = (d) {
        if (!d.toString().contains('equipment_chip.dart')) report?.call(d);
      };
      try {
        await body(tester);
      } finally {
        FlutterError.onError = report;
      }
    };

/// Tonight's Best with [_rank]'s targets in it, or with [wholeSky] and, once a
/// direction is picked, [inDirections].
Future<ProviderContainer> _list(
  WidgetTester tester,
  Look look, {
  Size? size,
  List<TonightSkyObject>? wholeSky,
  List<TonightSkyObject>? inDirections,
}) async {
  final c = await showLook(
    tester,
    look,
    FakeRig(),
    size: size,
    clock: () => _now,
    overrides: [
      tonightsBestProvider.overrideWith((ref) async => wholeSky ?? _rank(30)),
      // The app's own ranks in an isolate, which the fake clock never ends.
      tonightsBestInDirectionsProvider.overrideWith(
        (ref) async =>
            inDirections ??
            bestInDirections(
              _rank(0),
              ref.watch(tonightsBestShownChoicesProvider),
              _now,
            ),
      ),
    ],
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
    (Look.full, null, 1.5),
    (Look.full, null, 2.0),
  ]) {
    final where =
        '${look.title}${size == null ? '' : ' at ${size.width.round()} x ${size.height.round()}'}'
        ', ${scale}x text';

    testWidgets('$where: every direction is whole, big enough for a finger, and filters the list', _apartFromEquipmentChips((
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
      // It is dark, so Up now is on by itself.
      expect(
        find.text('Fica ali por uma hora ou mais a partir de agora.'),
        findsOneWidget,
      );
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
    }));

    testWidgets('$where: every row in view draws its height curve, whole', _apartFromEquipmentChips((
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
    }));
  }

  // The whole sky's best 30 may hold nothing on the side that was picked: what
  // the page says must come from the best of that side.
  for (final look in [Look.phone, Look.full]) {
    testWidgets('${look.title}: with nothing up yet on the picked side, the page says when the next one is', (
      tester,
    ) async {
      const east = BestChoices(
        show: BestShow.upNow,
        directions: {CompassPoint.e},
      );
      final all = _rank(0);
      final later = [
        for (final o in all)
          if (standsIn(o, east, _now) &&
              windowStateFor(o, _now) == TonightWindowState.upcoming)
            o,
      ];
      expect(later, isNotEmpty);
      final c = await _list(
        tester,
        look,
        wholeSky: [
          for (final o in all)
            if (!standsIn(o, east, _now)) o,
        ].take(30).toList(),
        inDirections: later,
      );
      c.read(tonightsBestChoicesProvider.notifier).toggleDirection(CompassPoint.e);
      await settle(tester);
      await settle(tester);
      expect(c.read(tonightsBestListProvider).value, isEmpty);
      final l10n = lookupAppLocalizations(const Locale('en'));
      expect(find.textContaining(l10n.bestNotUpTitle), findsOneWidget);
      expect(find.textContaining(l10n.bestNoMatchBody), findsNothing);
      await closeLook(tester, c);
    });
  }

  testWidgets('Standard counts the Targets of the picked side, not of the whole sky', (
    tester,
  ) async {
    const south = BestChoices(
      show: BestShow.upNow,
      directions: {CompassPoint.s},
    );
    final there = bestInDirections(_rank(0), south, _now).take(7).toList();
    final c = await _list(tester, Look.full, inDirections: there);
    c.read(tonightsBestChoicesProvider.notifier).toggleDirection(CompassPoint.s);
    await settle(tester);
    await settle(tester);
    final l10n = lookupAppLocalizations(const Locale('en'));
    final shown = c.read(tonightsBestListProvider).value!.length;
    expect(shown, greaterThan(0));
    expect(
      find.textContaining(l10n.bestCount(shown, oneRowPerTarget(there).length)),
      findsOneWidget,
    );
    await closeLook(tester, c);
  });

  test('the words under the directions name the hours that count', () {
    final l10n = lookupAppLocalizations(const Locale('en'));
    String note(BestShow show, {bool hours = false}) => bestDirectionNote(
      l10n,
      BestChoices(
        show: show,
        windowFromMin: hours ? 1200 : null,
        windowToMin: hours ? 60 : null,
      ),
    );
    const start = 'Stands there for an hour or more';
    expect(note(BestShow.allNight), '$start of the whole night.');
    expect(note(BestShow.upNow), '$start from now on.');
    expect(note(BestShow.allNight, hours: true), '$start in your imaging hours.');
    expect(
      note(BestShow.upNow, hours: true),
      '$start from now on, in your imaging hours.',
    );
  });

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
