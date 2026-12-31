import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:openastroara/screens/app_shell.dart';
import 'package:openastroara/screens/simple/companion_portrait_shell.dart';
import 'package:openastroara/screens/simple/simple_message_pills.dart';
import 'package:openastroara/state/launch_gate_state.dart';
import 'package:openastroara/state/settings/settings_nav.dart';
import 'package:openastroara/state/shutdown_state.dart';
import 'package:openastroara/state/simple_messages_state.dart';
import 'package:openastroara/state/simple_mode_state.dart';
import 'package:openastroara/state/simple_preflight_state.dart';
import 'package:openastroara/state/sky_atlas/planetarium_selection_state.dart';
import 'package:openastroara/state/sky_atlas/sky_atlas_state.dart';
import 'package:openastroara/state/sky_atlas/sky_page_state.dart';
import 'package:openastroara/widgets/emergency_stop_button.dart';
import 'package:openastroara/widgets/sky_atlas/linux_planetarium_overlay.dart';
import 'package:openastroara/widgets/sky_atlas/tonight_sky_panel.dart';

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
          final to = Rect.fromLTWH(a['x'], a['y'], a['width'], a['height']);
          if (to != _bounds) moves.add(to);
          _bounds = to;
        }
        return null;
      },
    );
  }

  var _visible = false;
  Rect? _bounds;

  /// Every place it went to, in order.
  final moves = <Rect>[];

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

/// Standard Mode's Planning tab, with the sky in its own window.
Future<ProviderContainer> _planning(
  WidgetTester tester, {
  FakeRig? rig,
  RigLink? link,
  Size? size,
  double text = 1,
}) async {
  final was = SkyPageNotifier.ownWindow;
  SkyPageNotifier.ownWindow = true;
  addTearDown(() => SkyPageNotifier.ownWindow = was);
  tester.platformDispatcher.textScaleFactorTestValue = text;
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
  final c = await showLook(
    tester,
    Look.full,
    rig ?? FakeRig(),
    socket: (link ?? RigLink()).call,
    tab: kPlanningTabIndex,
    size: size,
    platform: TargetPlatform.linux,
  );
  c.read(profileGatePassedProvider.notifier).pass();
  await settle(tester);
  return c;
}

/// The sky takes back the room that a message or a banner had after a moment.
Future<void> _roomBack(WidgetTester tester) async {
  await settle(tester);
  await tester.pump(const Duration(seconds: 1));
  await settle(tester);
}

/// All of [what] is over the sky, or beside it, and the sky still shows.
void _expectSkyBeside(WidgetTester tester, _SkyWindow window, Finder what) {
  final at = tester.getRect(what);
  expect(window.over, isNotNull, reason: '$what: there is room for a sky');
  expect(window.over!.overlaps(at), isFalse, reason: '${window.over} over $what $at');
  expect(window.over!.width, greaterThan(300));
  expect(window.over!.height, greaterThan(150));
}

/// The mount said Home as it connected.
FakeRig _homeRig() => FakeRig({
  '/api/v1/equipment/telescope': {
    'device_id': 'd', 'state': 'connected', 'name': 'Mount',
    'capabilities': {'can_find_home': true, 'can_park': true, 'can_slew': true},
    'runtime': {
      'state': 'idle', 'tracking': false, 'at_home': true, 'parked': false,
      'right_ascension_hours': 5.5, 'declination_degrees': 89.9,
      'position_unverified': true, 'position_unverified_reason': 'at_home_on_connect',
    },
  },
});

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
    (const Size(1200, 1920), 1.0),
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
        platform: TargetPlatform.linux,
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
      expect(find.byKey(const Key('simple-menu-veil')), findsNothing);
      if (window.over case final sky?) _expectClear(tester, sky, 'Settings');
      await tester.tap(find.byKey(const Key('phone-sheet-close')));
      c.read(simpleMessagesProvider.notifier).dismiss(message);
      await settle(tester);
      _expectClear(tester, window.over!, 'back again');

      await tester.tap(find.byKey(const Key('simple-sky')));
      await settle(tester);
      expect(window.over, isNull);
      await closeLook(tester, c);
    });
  }

  for (final size in const [Size(1280, 900), Size(900, 900), Size(1200, 1920)]) {
    testWidgets('on Linux the page hears of the controls from the edges of its own window, at $size', (
      tester,
    ) async {
      final was = SkyPageNotifier.ownWindow;
      SkyPageNotifier.ownWindow = true;
      addTearDown(() => SkyPageNotifier.ownWindow = was);
      final window = _SkyWindow(tester);
      final c = await showLook(tester, Look.simple, FakeRig(), sky: _sky, tab: kPlanningTabIndex, size: size, platform: TargetPlatform.linux);
      final page = c.read(skyPageProvider.notifier);
      await settle(tester);
      await tester.tap(find.byKey(const Key('simple-sky')));
      await settle(tester);
      Map<String, Object?> told() {
        final told = page.told('cover')!;
        // The window has no control over it, so nothing in it needs more room
        // than its own edge.
        for (final edge in ['foot', 'left', 'right', 'top']) {
          expect(told[edge], inInclusiveRange(8, 24), reason: edge);
        }
        return told;
      }

      final before = window.over!;
      expect(told()['quiet'], isFalse);

      c.read(planetariumSelectionProvider.notifier).set(_m1);
      await settle(tester);
      await settle(tester);
      expect(window.over, isNot(before), reason: 'it leaves the card of the object free');
      _expectClear(tester, window.over!, 'an object');
      final now = told();
      expect((now['pick'], now['pickHigh'], now['filled'], now['quiet']), (0, 0, 0, true));

      // Another place for the window alone: the page hears at once.
      page.standsAt(Offset.zero & size, size);
      expect(page.told('cover')!['right'], greaterThan(kSideBarWidth));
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

  for (final (size, text) in [
    (const Size(1600, 1000), 1.0),
    (const Size(1600, 1000), 2.0),
    (const Size(1100, 600), 1.0),
  ]) {
    testWidgets('on Linux in Standard Mode Stop Mount is in full view over the sky and works, at $size with text x$text', apartFromEquipmentChips((
      tester,
    ) async {
      final window = _SkyWindow(tester);
      final (rig, link) = (FakeRig(), RigLink());
      final c = await _planning(tester, rig: rig, link: link, size: size, text: text);
      final whole = window.over!;
      link.send('telescope.slew_started', const {'target_ra_hours': 5.5, 'target_dec_degrees': 22.0});
      await settle(tester);
      _expectSkyBeside(tester, window, find.byKey(const Key('stop_mount_banner')));
      await tester.tap(find.byKey(const Key('stop_mount_button')).hitTestable());
      await settle(tester);
      expect(rig.told, contains('/api/v1/equipment/telescope/abort'));
      link.send('telescope.slew_complete');
      await _roomBack(tester);
      expect(window.over, whole);
      await closeLook(tester, c);
    }));

    testWidgets('on Linux in Standard Mode a message is in full view over the sky, at $size with text x$text', apartFromEquipmentChips((
      tester,
    ) async {
      final window = _SkyWindow(tester);
      final c = await _planning(tester, size: size, text: text);
      final whole = window.over!;
      final say = userNotifier(tester.element(find.byType(AppShell)));
      say('Saved.');
      await settle(tester);
      _expectSkyBeside(tester, window, find.byType(SnackBar).last);
      await tester.pump(const Duration(seconds: 6));
      await _roomBack(tester);
      expect(find.byType(SnackBar), findsNothing);
      expect(window.over, whole);
      say('The mount did not answer.', error: true);
      await settle(tester);
      _expectSkyBeside(tester, window, find.byType(SnackBar).last);
      await closeLook(tester, c);
    }));
  }

  for (final (look, size) in [
    for (final look in [Look.full, Look.simple])
      for (final size in const [Size(1280, 900), Size(1100, 600)]) (look, size),
  ]) {
    testWidgets('on Linux the question "Is it at Home?" and its Yes are in full view over the sky: ${look.title} at $size', (
      tester,
    ) async {
      final window = _SkyWindow(tester);
      final ProviderContainer c;
      if (look == Look.full) {
        c = await _planning(tester, rig: _homeRig(), size: size);
      } else {
        c = await showLook(tester, look, _homeRig(), sky: _sky, tab: kPlanningTabIndex, size: size, platform: TargetPlatform.linux);
        await settle(tester);
        await tester.tap(find.byKey(const Key('simple-sky')));
        await settle(tester);
      }
      _expectSkyBeside(tester, window, find.byKey(const Key('home-connect-banner')));
      final asked = window.over!;
      await tester.tap(find.byKey(const Key('home-connect-not-sure')).hitTestable());
      await _roomBack(tester);
      expect(window.over!.height, greaterThan(asked.height), reason: 'the room is its own again');
      await closeLook(tester, c);
    });
  }

  testWidgets('on Linux in Standard Mode the sky moves once for messages one after another, and once back', (
    tester,
  ) async {
    final window = _SkyWindow(tester);
    final c = await _planning(tester);
    final whole = window.over!;
    window.moves.clear();
    final say = userNotifier(tester.element(find.byType(AppShell)));
    say('Saved.');
    say('Saved again.');
    await tester.pump();
    while (find.byType(SnackBar).evaluate().isNotEmpty) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(window.moves, hasLength(1));
    await _roomBack(tester);
    expect(window.moves, hasLength(2));
    expect(window.moves.last, whole);
    await closeLook(tester, c);
  });

  testWidgets('on Linux in Standard Mode the sky gives way to the Connect card', (
    tester,
  ) async {
    final window = _SkyWindow(tester);
    final link = RigLink();
    final c = await _planning(tester, link: link);
    final whole = window.over!;
    final card = find.byKey(const Key('simple-rig-card'));
    link.drop();
    await settle(tester);
    expect(card.hitTestable(), findsOneWidget);
    expect(window.over, isNull, reason: 'the page under the card waits, the sky too');
    link.comeBack();
    for (var i = 0; i < 8 && card.evaluate().isNotEmpty; i++) {
      await tester.pump(const Duration(seconds: 1));
      await settle(tester);
    }
    await _roomBack(tester);
    expect(card, findsNothing);
    expect(window.over, whole);
    await closeLook(tester, c);
  });

  testWidgets('on Linux in Standard Mode the sky is beside the bar the Connect card folds into', (
    tester,
  ) async {
    final window = _SkyWindow(tester);
    final c = await _planning(tester);
    final card = find.byKey(const Key('simple-rig-card'));
    c.read(offlineModeProvider.notifier).enter();
    await settle(tester);
    expect(card.hitTestable(), findsOneWidget);
    expect(window.over, isNull);
    await tester.tap(find.byKey(const Key('simple-rig-card-close')));
    await _roomBack(tester);
    _expectSkyBeside(tester, window, find.byKey(const Key('rig-link-cover-bar')));
    await closeLook(tester, c);
  });

  testWidgets('on Linux in Standard Mode the sky leaves room for a stop that failed, and for the panel beside it', (
    tester,
  ) async {
    final window = _SkyWindow(tester);
    final c = await _planning(tester);
    final whole = window.over!;
    final strip = c.read(simpleMessagesProvider.notifier).show(
      SimpleMessageKind.error,
      'EMERGENCY STOP FAILED',
      bothLooks: true,
    );
    await _roomBack(tester);
    _expectSkyBeside(tester, window, find.byType(StandardWaitingMessages).hitTestable());
    c.read(simpleMessagesProvider.notifier).dismiss(strip);
    await _roomBack(tester);
    expect(window.over, whole);

    c.read(skyAtlasModeProvider.notifier).toggle();
    await _roomBack(tester);
    _expectSkyBeside(tester, window, find.byType(TonightSkyPanel));
    c.read(skyAtlasModeProvider.notifier).toggle();
    await _roomBack(tester);
    expect(window.over, whole);
    await closeLook(tester, c);
  });

  testWidgets('on Linux in Standard Mode no sky is over a window, a menu, the flip alert or Shut down', (
    tester,
  ) async {
    final window = _SkyWindow(tester);
    final link = RigLink();
    final c = await _planning(tester, link: link);
    final whole = window.over!;
    final shell = tester.element(find.byType(AppShell));

    unawaited(showDialog<void>(context: shell, builder: (_) => const Text('A window')));
    await settle(tester);
    expect(window.over, isNull, reason: 'a window');
    Navigator.of(shell).pop();
    await settle(tester);
    expect(window.over, whole);

    unawaited(showMenu<void>(context: shell, position: RelativeRect.fill, items: const [PopupMenuItem(child: Text('A menu'))]));
    await settle(tester);
    expect(window.over, isNull, reason: 'a menu');
    Navigator.of(shell).pop();
    await settle(tester);
    expect(window.over, whole);

    final shutdown = c.read(shutdownProvider.notifier);
    shutdown.show();
    await settle(tester);
    expect(c.read(shutdownProvider).open, isTrue);
    expect(window.over, isNull, reason: 'Shut down');
    shutdown.hide();
    await settle(tester);
    expect(window.over, whole);

    link.send('sequence.progress', const {
      'sequence_id': 'seq-1',
      'run_id': 'run-1',
      'state': 'running',
      'reason_code': 'meridian',
      'meridian_wait_seconds_left': 636,
      'meridian_flip_unconfirmed': true,
    });
    await settle(tester);
    expect(find.byKey(const Key('flip-alert')), findsOneWidget);
    expect(window.over, isNull, reason: 'the flip alert');
    await closeLook(tester, c);
  });

  testWidgets('on Linux the sky comes back after a window that closed by itself, not while another is open', (
    tester,
  ) async {
    final window = _SkyWindow(tester);
    final c = await _planning(tester);
    final whole = window.over!;
    final nav = Navigator.of(tester.element(find.byType(AppShell)));
    DialogRoute<void> open(String words) {
      final route = DialogRoute<void>(context: nav.context, builder: (_) => Text(words));
      unawaited(nav.push(route));
      return route;
    }

    final (first, second) = (open('One'), open('Two'));
    await settle(tester);
    expect(window.over, isNull);
    nav.removeRoute(first);
    await settle(tester);
    expect(window.over, isNull, reason: 'the other is open');
    nav.removeRoute(second);
    await settle(tester);
    expect(window.over, whole);
    await closeLook(tester, c);
  });
}
