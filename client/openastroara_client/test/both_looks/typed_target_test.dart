import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:openastroara/features/feature_list.dart';
import 'package:openastroara/screens/simple/simple_plan_panel.dart';
import 'package:openastroara/screens/simple/simple_shell.dart';
import 'package:openastroara/state/app_locale_state.dart';
import 'package:openastroara/state/sky_atlas/planetarium_selection_state.dart';
import 'package:openastroara/state/sky_atlas/sky_atlas_state.dart';
import 'package:openastroara/widgets/emergency_stop_button.dart';

import 'fake_rig.dart';
import 'looks.dart';
import 'way_in.dart';

const _form = Way([
  '#simple-search-button',
  'type:10 30 00 +20 00 00',
  '#simple-search-coordinates',
], shows: '#custom-target-preview');

void main() {
  setUpAll(prepareLooks);

  testWidgets('a position that cannot be read says which half, whole on a phone', (tester) async {
    final c = await showLook(tester, Look.phone, FakeRig());
    expect(await follow(tester, Look.phone, _form), isNull);
    await tester.enterText(find.byKey(const Key('custom-target-ra')), '25h');
    await tester.enterText(find.byKey(const Key('custom-target-dec')), '-95');
    for (final (locale, ra, dec) in [
      (const Locale('en'), "Can't read this RA", "Can't read this Dec"),
      (const Locale('pt', 'BR'), 'Não dá para ler esta AR', 'Não dá para ler esta Dec'),
    ]) {
      c.read(appLocaleProvider.notifier).set(locale);
      await settle(tester);
      for (final says in [ra, dec]) {
        final line = tester.renderObject<RenderParagraph>(find.text(says));
        expect(line.didExceedMaxLines, isFalse, reason: says);
      }
    }
    await closeLook(tester, c);
  });

  for (final (held, size, keyboard) in [
    ('sideways', const Size(844, 390), 200.0),
    ('upright', const Size(390, 844), 300.0),
  ]) {
    testWidgets('the field being typed in stays over the keyboard of a phone held $held', (tester) async {
      final c = await showLook(tester, Look.phone, FakeRig());
      tester.view.physicalSize = size;
      await settle(tester);
      expect(await follow(tester, Look.phone, _form), isNull);
      for (final field in ['name', 'ra', 'dec']) {
        final box = find.byKey(Key('custom-target-$field'));
        // Going to the next field with the keyboard up, as a person does.
        await tester.showKeyboard(box);
        tester.view.viewInsets = FakeViewPadding(bottom: keyboard);
        await settle(tester);
        expect(box.hitTestable(), findsOneWidget, reason: field);
        final at = tester.getRect(box);
        final sheet = tester.getRect(find.byType(SimpleRunSheet));
        expect(at.top, greaterThanOrEqualTo(sheet.top), reason: '$field $at in $sheet');
        expect(at.bottom, lessThanOrEqualTo(sheet.bottom), reason: field);
        expect(sheet.bottom, lessThanOrEqualTo(size.height - keyboard), reason: field);
        expect(stopInReach(), isTrue);
        expect(
          tester.getRect(find.byType(EmergencyStopButton).hitTestable()).overlaps(sheet),
          isFalse,
        );
      }
      // The keyboard goes, and the sheet is back in its place.
      tester.view.viewInsets = FakeViewPadding.zero;
      await settle(tester);
      expect(
        tester.getRect(find.byType(SimpleRunSheet)).top,
        greaterThan(kSimpleInset + kSimpleBarHeight),
      );
      await closeLook(tester, c);
    });
  }

  for (final look in [Look.simple, Look.phone]) {
    testWidgets("${look.title}: coordinates typed in the search become the plan's target", (tester) async {
      final c = await showLook(tester, look, FakeRig());
      expect(
        await follow(
          tester,
          look,
          _form,
        ),
        isNull,
      );
      // The name of an object that is somewhere else.
      await tester.enterText(find.byKey(const Key('custom-target-name')), 'M 31');
      await tester.pump();
      final use = find.byKey(const Key('simple-run-coordinates-use'));
      await tester.ensureVisible(use);
      await tester.pump();
      await tester.tap(use);
      await settle(tester);
      final target = c.read(planetariumSelectionProvider)!;
      expect(target.name, 'M 31');
      expect(target.raJ2000Hours, closeTo(10.5, 1e-9));
      expect(target.decJ2000Deg, closeTo(20, 1e-9));
      expect(find.byKey(const Key('simple-run-target-card')), findsOneWidget);
      expect(find.byKey(const Key('custom-target-ra')), findsNothing);
      final sky = c.read(planetariumCommandProvider)!;
      expect(sky['type'], 'goto');
      expect(sky['ra'], closeTo(157.5, 1e-9));
      expect(sky['place'], isTrue);
      await closeLook(tester, c);
    });
  }

  for (final look in [Look.simple, Look.phone]) {
    testWidgets('${look.title}: no button takes the target picked before while the coordinates form is open', (tester) async {
      final rig = FakeRig();
      final c = await showLook(tester, look, rig);
      c.read(planetariumSelectionProvider.notifier).set(
        const PlanetariumSelection(
          name: 'M31',
          kind: 'Galaxy',
          raHours: 0.73,
          decDeg: 41.4,
          raJ2000Hours: 0.71,
          decJ2000Deg: 41.27,
          altDeg: 62.4,
          maxAltDeg: 74.2,
        ),
      );
      await settle(tester);
      expect(await follow(tester, look, _form), isNull);
      for (final id in ['simple-run-queue', 'simple-run-start']) {
        final button = tester.widget<ButtonStyleButton>(find.byKey(Key(id)));
        expect(button.onPressed, isNull, reason: id);
      }
      await tester.tap(find.byKey(const Key('simple-shutter')).hitTestable().first);
      await settle(tester);
      expect(rig.told.where((t) => t.contains('/sequences')), isEmpty);
      expect(c.read(simpleRunProvider).targets, isEmpty);

      // The form closed, they take the target again, with the sheet closed too.
      final cancel = find.byKey(const Key('simple-run-coordinates-cancel'));
      await tester.ensureVisible(cancel);
      await tester.pump();
      await tester.tap(cancel);
      await settle(tester);
      for (final id in ['simple-run-queue', 'simple-run-start']) {
        final button = tester.widget<ButtonStyleButton>(find.byKey(Key(id)));
        expect(button.onPressed, isNotNull, reason: id);
      }
      await closeLook(tester, c);
    });
  }

  testWidgets('a plan sheet closed with the form open gives the shutter its target back', (tester) async {
    final c = await showLook(tester, Look.simple, FakeRig());
    expect(await follow(tester, Look.simple, _form), isNull);
    expect(c.read(simpleCoordinatesFormProvider), isNotNull);
    await tester.tap(find.byKey(const Key('simple-settings')).hitTestable());
    await settle(tester);
    expect(find.byType(SimpleRunSheet), findsNothing);
    expect(c.read(simpleCoordinatesFormProvider), isNull);
    await closeLook(tester, c);
  });
}
