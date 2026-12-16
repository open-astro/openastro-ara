import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:openastroara/features/feature_list.dart';
import 'package:openastroara/models/polar_align.dart';
import 'package:openastroara/screens/app_shell.dart';
import 'package:openastroara/screens/simple/simple_shell.dart';
import 'package:openastroara/state/focus/bahtinov_focus_state.dart';
import 'package:openastroara/state/polar_align/polar_align_state.dart';
import 'package:openastroara/state/simple_mode_state.dart';
import 'package:openastroara/state/simple_preflight_state.dart';

import 'fake_rig.dart';
import 'looks.dart';
import 'way_in.dart';

const _polar = '/api/v1/equipment/polaralign';
final _button = find.byKey(const Key('switch-look'));

Future<void> _press(WidgetTester tester, Finder what) async {
  await tester.tap(what);
  await settle(tester);
}

/// The answer [words], on the dialog in Full and on the pill in Simple.
Future<void> _answer(WidgetTester tester, String words) =>
    _press(tester, find.text(words).hitTestable());

void _shows(Look look) {
  expect(
    find.byType(SimpleShell),
    look == Look.full ? findsNothing : findsOneWidget,
  );
  expect(
    find.byType(AppShell),
    look == Look.full ? findsOneWidget : findsNothing,
  );
}

/// A rig whose last mask focus measured stars and was never finished.
FakeRig _maskOn() => FakeRig({
  '/api/v1/bahtinov-focus/state': {
    'active': false,
    'state': 'stopped',
    'latest': {'seq': 1, 'detected': true, 'offset_px': 0.1},
  },
});

void main() {
  setUpAll(prepareLooks);

  testWidgets('one button, in the same spot, goes to the other look and back', (
    tester,
  ) async {
    final rig = FakeRig();
    final container = await showLook(tester, Look.full, rig, launch: true);
    _shows(Look.full);
    for (final (tooltip, next) in [
      ('Switch look: Simple Mode', Look.simple),
      ('Switch look: Full UI', Look.full),
    ]) {
      expect(find.byTooltip(tooltip), findsOneWidget);
      double x(Finder f) => tester.getCenter(f).dx;
      expect(
        x(_button),
        allOf(
          greaterThan(x(find.byTooltip(RegExp('^Night mode')))),
          lessThan(x(find.byTooltip('Settings'))),
        ),
      );
      await _press(tester, _button);
      _shows(next);
    }
    expect(rig.told, isNot(contains('$_polar/stop')));
    await closeLook(tester, container);
  });

  for (final (look, search, other) in [
    (Look.full, RegExp('^Search'), Look.simple),
    (Look.simple, RegExp('^Search'), Look.full),
  ]) {
    testWidgets('${look.title}: search finds the switch and goes', (
      tester,
    ) async {
      final container = await showLook(tester, look, FakeRig(), launch: true);
      await _press(tester, find.byTooltip(search).first);
      await tester.enterText(find.byType(TextField).last, 'switch look');
      await settle(tester);
      await _press(
        tester,
        find.text(
          look == Look.full
              ? 'Switch look: Simple Mode'
              : 'Switch look: Full UI',
        ),
      );
      _shows(other);
      await closeLook(tester, container);
    });
  }

  testWidgets('search on a settings page of Simple Mode goes to the full UI', (
    tester,
  ) async {
    final container = await showLook(
      tester,
      Look.simple,
      FakeRig(),
      launch: true,
    );
    const settings = Way([
      'tip:Settings',
      '#simple-all-settings',
    ], shows: 'Unattended running');
    expect(await follow(tester, Look.simple, settings), isNull);
    await _press(tester, find.textContaining('Search settings').hitTestable());
    await tester.enterText(find.byType(TextField).last, 'switch look');
    await settle(tester);
    await _press(tester, find.text('Switch look: Full UI'));
    await settle(tester);
    _shows(Look.full);
    await closeLook(tester, container);
  });

  testWidgets('a polar alignment that Preflight started: asks, then stops it', (
    tester,
  ) async {
    final rig = FakeRig();
    final container = await showLook(tester, Look.simple, rig, launch: true);
    final preflight = container.read(simplePreflightProvider.notifier);
    container
        .read(simpleShowingProvider.notifier)
        .pick(SimpleModeScreen.preflight);
    for (
      var i = 0;
      i < 4 &&
          container.read(simplePreflightProvider) !=
              SimplePreflightStep.polarAlign;
      i++
    ) {
      preflight.next();
    }
    await settle(tester);
    container
        .read(polarAlignLiveProvider.notifier)
        .hydrateFromStatus(
          const PolarAlignStatus(state: PolarAlignStates.seeding),
        );
    await settle(tester);

    await _press(tester, _button);
    expect(
      find.textContaining('Switching stops the polar alignment').hitTestable(),
      findsOneWidget,
    );
    _shows(Look.simple);
    await _answer(tester, 'Stay');
    _shows(Look.simple);
    expect(rig.told, isNot(contains('$_polar/stop')));

    await _press(tester, _button);
    await _answer(tester, 'Stop it and switch');
    _shows(Look.full);
    expect(rig.told, contains('$_polar/stop'));
    await closeLook(tester, container);
  });

  testWidgets('a polar alignment started by hand carries on, unasked', (
    tester,
  ) async {
    final rig = FakeRig();
    final container = await showLook(tester, Look.simple, rig, launch: true);
    container
        .read(polarAlignLiveProvider.notifier)
        .hydrateFromStatus(
          const PolarAlignStatus(state: PolarAlignStates.seeding),
        );
    await settle(tester);
    await _press(tester, _button);
    _shows(Look.full);
    expect(rig.told, isNot(contains('$_polar/stop')));
    await closeLook(tester, container);
  });

  for (final (look, other) in [
    (Look.full, Look.simple),
    (Look.simple, Look.full),
  ]) {
    testWidgets('${look.title}: a Bahtinov mask still on is asked about first', (
      tester,
    ) async {
      final container = await showLook(tester, look, _maskOn(), launch: true);
      container.listen(bahtinovFocusProvider, (_, _) {});
      await settle(tester);
      final question = find.textContaining('Take the Bahtinov mask off').hitTestable();
      await _press(tester, _button);
      expect(question, findsOneWidget);
      await _answer(tester, 'Stay');
      expect(question, findsNothing);
      _shows(look);

      await _press(tester, _button);
      await _answer(tester, 'Switch anyway');
      _shows(other);
      expect(container.read(bahtinovFocusProvider).finished, isFalse);

      await _press(tester, _button);
      await _answer(tester, 'Mask removed');
      _shows(look);
      await _press(tester, _button); // off: nothing left to ask
      expect(question, findsNothing);
      _shows(other);
      await closeLook(tester, container);
    });
  }

  testWidgets('a phone has no switch', (tester) async {
    final container = await showLook(tester, Look.phone, FakeRig());
    expect(_button, findsNothing);
    expect(container.read(simpleModeActiveProvider), isTrue);
    await closeLook(tester, container);
  });
}
