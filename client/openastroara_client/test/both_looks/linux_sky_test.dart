import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:openastroara/screens/simple/companion_portrait_shell.dart';
import 'package:openastroara/state/settings/settings_nav.dart';
import 'package:openastroara/state/simple_messages_state.dart';
import 'package:openastroara/state/simple_mode_state.dart';
import 'package:openastroara/state/simple_preflight_state.dart';
import 'package:openastroara/state/sky_atlas/planetarium_selection_state.dart';
import 'package:openastroara/state/sky_atlas/sky_page_state.dart';
import 'package:openastroara/widgets/emergency_stop_button.dart';
import 'package:openastroara/widgets/sky_atlas/linux_planetarium_overlay.dart';

import 'fake_rig.dart';
import 'looks.dart';

/// The native window Linux draws the sky in, above everything Flutter paints.
class _SkyWindow {
  _SkyWindow(WidgetTester tester) {
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('org.openastro.openastroara/planetarium'),
      (call) async {
        final a = call.arguments as Map;
        if (call.method == 'setVisible') _visible = a['visible'] as bool;
        if (call.method == 'setBounds') {
          _bounds = Rect.fromLTWH(a['x'], a['y'], a['width'], a['height']);
        }
        return null;
      },
    );
  }

  var _visible = false;
  Rect? _bounds;

  /// Where it covers the app; null while it is hidden.
  Rect? get over => _visible ? _bounds : null;
}

const _sky = LinuxPlanetariumOverlay();

/// Nothing to press or to read is under the sky.
void _expectClear(WidgetTester tester, Rect sky, String at) {
  final controls = [
    find.byType(EmergencyStopButton),
    find.byKey(const Key('switch-look')),
    find.byKey(const Key('simple-frosted-surface')),
    find.byWidgetPredicate((w) => w is InkResponse && w.onTap != null),
  ];
  for (final control in controls) {
    expect(control, findsWidgets, reason: at);
    for (final e in control.evaluate()) {
      final box = e.renderObject! as RenderBox;
      final rect = box.localToGlobal(Offset.zero) & box.size;
      expect(sky.overlaps(rect), isFalse, reason: '$at: $sky over ${e.widget} $rect');
    }
  }
}

const _m1 = PlanetariumSelection(
  name: 'Crab Nebula', kind: 'Nebula', raHours: 5.5, decDeg: 22, raJ2000Hours: 5.47, decJ2000Deg: 21.98,
  altDeg: 37, maxAltDeg: 71, designations: ['NAME Crab Nebula', 'M 1']);

void main() {
  setUpAll(prepareLooks);

  for (final (size, text) in [
    (const Size(1280, 900), 1.0),
    (const Size(1280, 900), 2.0),
    (const Size(1000, 620), 1.0),
    (const Size(800, 600), 1.0),
    (const Size(900, 900), 1.0),
    (const Size(820, 1180), 1.0),
  ]) {
    testWidgets('on Linux the Sky Map leaves every control of Simple Mode in view, at $size with text x$text', (
      tester,
    ) async {
      final window = _SkyWindow(tester);
      tester.platformDispatcher.textScaleFactorTestValue = text;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final c = await showLook(
        tester,
        Look.simple,
        FakeRig(),
        sky: _sky,
        tab: kPlanningTabIndex,
        size: size,
      );
      await settle(tester);
      expect(window.over, isNull, reason: 'a frame shows');
      await tester.tap(find.byKey(const Key('simple-sky')));
      await settle(tester);
      _expectClear(tester, window.over!, 'opened');
      expect(window.over!.width, greaterThan(size.width * 0.4));
      expect(window.over!.height, greaterThan(size.height * 0.4));

      final message = c
          .read(simpleMessagesProvider.notifier)
          .show(SimpleMessageKind.error, 'The mount did not answer.');
      await settle(tester);
      expect(find.text('The mount did not answer.'), findsOneWidget);
      if (window.over case final sky?) _expectClear(tester, sky, 'a message');

      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyK);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await settle(tester);
      expect(find.byKey(const Key('simple-search-field')), findsOneWidget);
      if (window.over case final sky?) _expectClear(tester, sky, 'search');

      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.comma);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await settle(tester);
      final veil = find.byKey(const Key('simple-menu-veil'));
      if (size.height > size.width) {
        expect(window.over, isNull, reason: 'Settings dims all of it');
        await tester.tapAt(tester.getTopLeft(veil) + const Offset(2, 2));
      } else {
        expect(veil, findsNothing);
        if (window.over case final sky?) _expectClear(tester, sky, 'Settings');
        await tester.tap(find.byKey(const Key('phone-sheet-close')));
      }
      c.read(simpleMessagesProvider.notifier).dismiss(message);
      await settle(tester);
      _expectClear(tester, window.over!, 'back again');

      await tester.tap(find.byKey(const Key('simple-sky')));
      await settle(tester);
      expect(window.over, isNull);
      await closeLook(tester, c);
    });
  }

  for (final size in const [Size(1280, 900), Size(900, 900), Size(820, 1180)]) {
    testWidgets('on Linux the page hears of the controls from the edges of its own window, at $size', (
      tester,
    ) async {
      final was = SkyPageNotifier.ownWindow;
      SkyPageNotifier.ownWindow = true;
      addTearDown(() => SkyPageNotifier.ownWindow = was);
      final window = _SkyWindow(tester);
      final c = await showLook(tester, Look.simple, FakeRig(), sky: _sky, tab: kPlanningTabIndex, size: size);
      final page = c.read(skyPageProvider.notifier);
      await settle(tester);
      await tester.tap(find.byKey(const Key('simple-sky')));
      await settle(tester);
      final sideways = size.width >= size.height;
      Map<String, Object?> told() {
        final told = page.told('cover')!;
        // The window has no control over it, so nothing in it needs more room
        // than its own edge.
        for (final edge in ['foot', if (sideways) ...['left', 'right', 'top']]) {
          expect(told[edge], inInclusiveRange(8, 24), reason: edge);
        }
        if (!sideways) {
          // Its buttons start at 88 px, and `px` more.
          expect(88 + (told['px']! as double), inInclusiveRange(8, 24));
          // Its sheets stand in the app's column.
          final sky = window.over!, deck = tester.getRect(find.byType(CompanionDeck));
          expect(sky.left + (told['left']! as double), 90);
          expect(sky.right - (told['right']! as double), 730);
          expect(sky.bottom - (told['foot']! as double), lessThan(deck.top));
        }
        return told;
      }

      final before = window.over!;
      expect(told().containsKey('top'), sideways);
      if (sideways) expect(told()['quiet'], isFalse);

      c.read(planetariumSelectionProvider.notifier).set(_m1);
      await settle(tester);
      await settle(tester);
      expect(window.over, isNot(before), reason: 'it leaves the card of the object free');
      _expectClear(tester, window.over!, 'an object');
      if (sideways) {
        final now = told();
        expect((now['pick'], now['pickHigh'], now['filled'], now['quiet']), (0, 0, 0, true));
      } else {
        told();
      }

      // Another place for the window alone: the page hears at once.
      page.standsAt(Offset.zero & size, size);
      final whole = page.told('cover')!;
      if (sideways) {
        expect(whole['right'], greaterThan(kSideBarWidth));
      } else {
        expect(whole['px'], greaterThanOrEqualTo(0));
        expect(whole['foot'], greaterThan(76));
      }
      await closeLook(tester, c);
    });
  }

  testWidgets('on Linux Switch look from Planning opens the Sky Map with its sky', (
    tester,
  ) async {
    final window = _SkyWindow(tester);
    final c = await showLook(
      tester,
      Look.full,
      FakeRig(),
      sky: _sky,
      tab: kPlanningTabIndex,
    );
    await settle(tester);
    final look = find.byKey(const Key('switch-look')).hitTestable();
    await tester.tap(look);
    await settle(tester);
    expect(c.read(simpleModeActiveProvider), isTrue);
    _expectClear(tester, window.over!, 'after the switch');
    await closeLook(tester, c);
    expect(window.over, isNull);
  });

  testWidgets('on Linux a restart opens Simple Mode without the Sky Map', (
    tester,
  ) async {
    final places = <String, Object?>{
      'simple': {'screen': 'focus', 'sky': true},
    };
    final c = await showLook(
      tester,
      Look.simple,
      FakeRig(),
      launch: true,
      places: places,
      frame: false,
    );
    expect(c.read(simpleShowingProvider), SimpleModeScreen.focus);
    final planetarium = find.byKey(const Key('simple-planetarium'));
    await tester.pump(const Duration(seconds: 4));
    expect(planetarium, findsNothing, reason: 'offstage');
    await closeLook(tester, c);
  });
}
