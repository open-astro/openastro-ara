import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:openastroara/screens/simple/phone_sheet.dart' show PhoneSheetHeader;
import 'package:openastroara/screens/simple/simple_guide_graph.dart';
import 'package:openastroara/screens/simple/simple_preflight.dart';
import 'package:openastroara/state/alarm/local_emergency_stop_state.dart';
import 'package:openastroara/state/app_shell_state.dart';
import 'package:openastroara/state/guider/guide_step_state.dart';
import 'package:openastroara/state/imaging/capture_progress_state.dart';
import 'package:openastroara/state/settings/settings_nav.dart';
import 'package:openastroara/state/simple_messages_state.dart';
import 'package:openastroara/widgets/emergency_stop_button.dart';

import 'fake_rig.dart';
import 'looks.dart';
import 'way_in.dart';

/// The frame of the main screen on a phone held sideways (design of
/// 2026-12-23): the banner, the bar with STOP, one status line, and where a
/// message stands beside or in an open panel.

const _side = Size(844, 390);
const _upright = Size(390, 844);

/// An iPhone SE, a small Android, an iPhone 14 and a 16 Pro Max.
const _phones = [Size(667, 375), Size(800, 360), _side, Size(956, 440)];

const _question = "Choose your camera's cooling fan so it runs with the cooler.";

String _at(Size s) => '${s.width.toInt()}x${s.height.toInt()}';
Finder _key(String key) => find.byKey(Key(key));

final _gear = find.byTooltip('Settings');
final _stop = find.byType(EmergencyStopButton).hitTestable();
final _close = find.byTooltip('Close').hitTestable();
final _line = _key('simple-messages-folded').hitTestable();

Future<ProviderContainer> _phone(
  WidgetTester tester, {
  Size size = _side,
  FakeRig? rig,
  RigLink? link,
  bool rigSetup = false,
  Look look = Look.phone,
}) async {
  final shell = await showLook(
    tester,
    look,
    rig ?? FakeRig(),
    size: size,
    rigSetup: rigSetup,
    socket: (link ?? RigLink()).call,
  );
  for (final m in shell.read(simpleMessagesProvider)) {
    shell.read(simpleMessagesProvider.notifier).dismiss(m.id);
  }
  await settle(tester);
  return shell;
}

Future<void> _tap(WidgetTester tester, Finder what) async {
  await tester.tap(what.hitTestable().first);
  await settle(tester);
}

Future<void> _turn(WidgetTester tester, Size size) async {
  tester.view.physicalSize = size;
  await settle(tester);
  await settle(tester);
}

Future<void> _keyboard(WidgetTester tester, [double height = 196]) async {
  tester.view.viewInsets = FakeViewPadding(bottom: height);
  addTearDown(tester.view.resetViewInsets);
  await settle(tester);
}

void _warn(ProviderContainer shell) =>
    shell.read(simpleMessagesProvider.notifier).show(
      SimpleMessageKind.warning,
      'The disk is almost full',
      detail: '12 GB left, about 2 hours',
      actions: [SimpleMessageAction('Look', () {})],
    );

/// Opens what [name] says: a mode, a device's window or a banner button.
Future<void> _open(
  WidgetTester tester,
  ProviderContainer shell,
  String name,
) async {
  switch (name) {
    case 'settings':
      await _tap(tester, _gear);
    case 'bell':
      await _tap(tester, _key('simple-bell'));
    case 'gear':
      await _tap(tester, _key('simple-gear-button'));
    case 'info':
      await tapInPhoneMenu(tester, 'simple-info');
    case 'camera' || 'mount':
      shell.read(selectedSettingsPanelProvider.notifier).select('eq.$name');
      shell.read(selectedTabIndexProvider.notifier).select(kOptionsTabIndex);
      await settle(tester);
    default:
      await tapInPhoneMenu(tester, 'companion-section-$name');
  }
  await settle(tester);
}

void _whole(WidgetTester tester, Finder text, String reason) {
  final words = tester.renderObject<RenderParagraph>(
    find.descendant(of: text, matching: find.byType(RichText)).first,
  );
  expect(words.didExceedMaxLines, isFalse, reason: reason);
}

void main() {
  setUpAll(prepareLooks);

  testWidgets('sideways the guiding line has its trace, and joins what else is under way', (tester) async {
    final shell = await _phone(tester);
    final now = DateTime.now();
    for (var i = 0; i < 9; i++) {
      shell.read(guideStepsProvider.notifier).add(GuideStep(
        at: now.add(Duration(seconds: i)),
        raPx: i.isEven ? .4 : -.4,
        decPx: .2,
        raArcsec: .4,
        decArcsec: .2,
        pixelScaleArcsec: 1,
      ));
    }
    await settle(tester);
    expect(_key('simple-guide-trace').hitTestable(), findsOneWidget);
    expect(find.textContaining('Guiding').hitTestable(), findsOneWidget, reason: 'said once');
    final camera = shell.read(captureProgressProvider.notifier)..beginExposing(const Duration(seconds: 60));
    await settle(tester);
    final frame = tester.getRect(find.textContaining('Taking a frame').hitTestable());
    final guiding = tester.getRect(find.textContaining('Guiding').hitTestable());
    expect(guiding.left, greaterThan(frame.right));
    expect(guiding.center.dy, closeTo(frame.center.dy, 4), reason: 'one line');
    await _tap(tester, _key('simple-guide-bar'));
    expect(find.byType(SimpleGuideGraphPanel).hitTestable(), findsOneWidget);
    camera.reset();
    await closeLook(tester, shell);
  });

  for (final size in _phones) {
    testWidgets('sideways (${_at(size)}) the histogram keeps its whole name beside the status line', (tester) async {
      final shell = await _phone(tester, size: size);
      final name = find.text('Histogram').hitTestable();
      expect(name, findsOneWidget);
      _whole(tester, name, _at(size));
      expect(
        tester.getRect(_key('simple-histogram')).overlaps(tester.getRect(_key('simple-guide-bar'))),
        isFalse,
      );
      await closeLook(tester, shell);
    });

    testWidgets('sideways (${_at(size)}) a panel that takes the row has the message in its header', (tester) async {
      final shell = await _phone(tester, size: size);
      _warn(shell);
      await settle(tester);
      for (final (name, title) in [
        ('settings', 'Settings'),
        // A wider phone has room beside these two, or for their columns.
        if (size.width < 700) ('mount', 'Mount') else ('plan', 'Plan'),
      ]) {
        await _open(tester, shell, name);
        final said = find.text('The disk is almost full').hitTestable();
        final line = tester.getRect(said.evaluate().isEmpty ? _line : said);
        final x = tester.getRect(_close);
        // Not the menu button of the same name.
        final words = tester.getRect(
          find.descendant(of: find.byType(PhoneSheetHeader), matching: find.text(title)).hitTestable().first,
        );
        expect(line.left, greaterThanOrEqualTo(words.right), reason: name);
        for (final end in [line.right, if (said.evaluate().isNotEmpty) tester.getRect(find.byTooltip('Dismiss').hitTestable()).right]) {
          expect(end, lessThanOrEqualTo(x.left), reason: name);
        }
        expect(line.center.dy, closeTo(x.center.dy, 12), reason: name);
        await _tap(tester, _close);
      }
      await closeLook(tester, shell);
    });
  }

  testWidgets('sideways a message stands beside a panel that leaves room, never over it', (tester) async {
    for (final size in _phones) {
      final shell = await _phone(tester, size: size);
      _warn(shell);
      await settle(tester);
      for (final name in ['focus', 'polarAlign', 'guide', 'mount', 'gear', 'info', 'bell']) {
        if (name == 'gear' && _key('simple-gear-button').evaluate().isEmpty) continue;
        await _open(tester, shell, name);
        final x = tester.getRect(_close.first);
        final words = find.text('The disk is almost full').hitTestable();
        if (words.evaluate().isNotEmpty) {
          _whole(tester, words, '$name at ${_at(size)}');
          expect(tester.getRect(words).overlaps(x), isFalse, reason: '$name at ${_at(size)}');
        } else {
          expect(_line, findsOneWidget, reason: '$name at ${_at(size)}');
        }
        expect(_stop, findsOneWidget);
        await _tap(tester, _close);
      }
      await closeLook(tester, shell);
    }
  });

  testWidgets("sideways Preflight's header has the count of messages before its steps, and the x free", (tester) async {
    final shell = await _phone(tester);
    _warn(shell);
    await settle(tester);
    await _open(tester, shell, 'preflight');
    final line = tester.getRect(_line);
    final steps = tester.getRect(find.byType(SimplePreflightStrip));
    expect(line.right, lessThanOrEqualTo(steps.left));
    expect(steps.right, lessThanOrEqualTo(tester.getRect(_close).left));
    // Opened it leaves them free too.
    await _tap(tester, _line);
    final words = tester.getRect(find.text('The disk is almost full').hitTestable());
    expect(words.top, greaterThanOrEqualTo(steps.bottom));
    await closeLook(tester, shell);
  });

  testWidgets('sideways a question can be answered over every panel', (tester) async {
    for (final size in [_phones.first, _side]) {
      final shell = await _phone(tester, size: size);
      var answers = 0, want = 0;
      for (final name in ['settings', 'mount', 'camera', if (size == _side) ...['plan', 'preflight'], 'focus', 'guide', 'bell', 'gear']) {
        await _open(tester, shell, name);
        shell.read(simpleMessagesProvider.notifier).show(
          SimpleMessageKind.question,
          _question,
          actions: [SimpleMessageAction('Not now', () {}), SimpleMessageAction('Choose', () => answers++)],
        );
        await settle(tester);
        final yes = find.text('Choose').hitTestable();
        if (yes.evaluate().isEmpty) await _tap(tester, _line);
        expect(find.text('Not now').hitTestable(), findsOneWidget, reason: '$name at ${_at(size)}');
        final at = tester.getRect(yes);
        expect(_close, findsOneWidget, reason: 'the x of $name is free under it');
        final title = find.descendant(of: find.byType(PhoneSheetHeader), matching: find.byKey(const Key('phone-sheet-title')));
        expect(
          tester.getRect(find.text(_question).hitTestable()).overlaps(tester.getRect(title.hitTestable())),
          isFalse,
          reason: 'the name of $name is free over it',
        );
        expect(at.bottom, lessThan(size.height), reason: '$name at ${_at(size)}');
        expect(at.overlaps(tester.getRect(_stop)), isFalse, reason: name);
        await _tap(tester, yes);
        expect(answers, ++want, reason: '$name at ${_at(size)}');
        expect(_close, findsOneWidget, reason: '$name stays open');
        await _tap(tester, _close);
      }
      await closeLook(tester, shell);
    }
  });

  testWidgets('sideways a banner button over a panel closes with a second press, and what was typed is still there', (tester) async {
    final shell = await _phone(tester);
    await _open(tester, shell, 'plan');
    await _tap(tester, find.text('Find a target'));
    await tester.enterText(_key('simple-run-search'), 'M 31');
    await settle(tester);
    for (final button in [_gear, _key('simple-bell'), _key('simple-gear-button'), _key('simple-ara-mark')]) {
      await _tap(tester, button);
      expect(_key('simple-run-search').hitTestable(), findsNothing, reason: '$button');
      await _tap(tester, button);
      expect(_key('simple-run-search').hitTestable(), findsOneWidget, reason: '$button');
      expect(find.text('M 31').hitTestable(), findsOneWidget, reason: '$button');
    }
    // Its x does the same.
    await _tap(tester, _gear);
    await _tap(tester, _close);
    expect(find.text('M 31').hitTestable(), findsOneWidget);
    await closeLook(tester, shell);
  });

  testWidgets('sideways Settings has its sections beside the one that is open, and turning keeps it', (tester) async {
    final shell = await _phone(tester);
    await _tap(tester, _gear);
    final list = tester.getRect(_key('simple-menu-list'));
    expect(tester.getRect(find.text('Site and time').hitTestable()).left, greaterThan(list.right));
    await _tap(tester, _key('simple-menu-nav-Camera'));
    expect(_key('simple-menu-nav-Rig').hitTestable(), findsOneWidget, reason: 'the list stays');
    final cooler = find.text('Sensor temperature').hitTestable();
    expect(tester.getRect(cooler).left, greaterThan(list.right));
    await _turn(tester, _upright);
    expect(cooler, findsOneWidget);
    await _turn(tester, _side);
    expect(cooler, findsOneWidget);
    expect(_key('simple-menu-list').hitTestable(), findsOneWidget);
    await closeLook(tester, shell);
  });

  testWidgets('sideways a row of Settings opens in place', (tester) async {
    final shell = await _phone(tester);
    await _tap(tester, _gear);
    final site = find.text('Site and time');
    double next() => tester.getTopLeft(find.text('Storage and health', skipOffstage: false)).dy;
    final before = next();
    await _tap(tester, site);
    final opened = next();
    expect(opened, greaterThan(before + 44), reason: 'what it holds is under it');
    await _tap(tester, site);
    expect(next(), lessThanOrEqualTo(before));
    await closeLook(tester, shell);
  });

  for (final size in _phones) {
    testWidgets('sideways (${_at(size)}) search lies over the banner, with STOP whole over the keyboard', (tester) async {
      final shell = await _phone(tester, size: size);
      await _tap(tester, _key('simple-search-button'));
      await _keyboard(tester);
      await tester.enterText(_key('simple-search-field'), 'focus');
      await settle(tester);
      final free = size.height - 196;
      final field = tester.getRect(_key('simple-search-field'));
      final panel = tester.getRect(_key('simple-search'));
      final stop = tester.getRect(_stop);
      expect(field.top, lessThan(52), reason: "in the banner's place");
      expect(panel.bottom - field.bottom, greaterThan(60), reason: 'room for a result');
      expect(panel.bottom, lessThanOrEqualTo(free));
      expect(stop.bottom, lessThanOrEqualTo(free));
      expect(stop.top, greaterThanOrEqualTo(0));
      expect(stop.size.shortestSide, greaterThanOrEqualTo(44));
      expect(stop.overlaps(panel), isFalse);
      expect(tester.takeException(), isNull);
      await _tap(tester, _key('simple-search-close'));
      expect(_key('simple-search-field'), findsNothing);
      await closeLook(tester, shell);
    });
  }

  testWidgets('sideways the card of a lost rig has the row to itself, and a message waits in one line over it', (tester) async {
    for (final size in _phones) {
      final link = RigLink();
      final shell = await _phone(tester, size: size, link: link);
      link.drop();
      await settle(tester);
      await tester.pump(const Duration(seconds: 3));
      await settle(tester);
      final card = _key('simple-rig-card');
      expect(card.hitTestable(), findsOneWidget, reason: _at(size));
      expect(find.textContaining('Guiding').hitTestable(), findsNothing, reason: _at(size));
      expect(tester.getRect(card).overlaps(tester.getRect(_stop)), isFalse);
      expect(tester.getRect(card).bottom, lessThanOrEqualTo(size.height));
      _warn(shell);
      await settle(tester);
      final said = find.text('The disk is almost full').hitTestable();
      expect(tester.getRect(said).overlaps(tester.getRect(card)), isFalse, reason: _at(size));
      expect(tester.takeException(), isNull);
      await closeLook(tester, shell);
    }
  });

  testWidgets('sideways the Rig setup sheet stands under the banner, its Not now in view', (tester) async {
    for (final size in _phones) {
      final shell = await _phone(
        tester,
        size: size,
        rigSetup: true,
        rig: FakeRig({
          '/api/v1/equipment/guider/live/calibration': {
            'connected': true,
            'run_state': 'idle',
            'verdict': 'redo',
          },
        }),
      );
      final sheet = _key('simple-rig-setup');
      expect(sheet, findsOneWidget, reason: _at(size));
      expect(tester.getRect(sheet).top, greaterThan(tester.getRect(_key('simple-bell')).bottom));
      expect(tester.getRect(sheet).overlaps(tester.getRect(_stop)), isFalse);
      await _tap(tester, _key('simple-rig-setup-not-now'));
      expect(sheet, findsNothing);
      await closeLook(tester, shell);
    }
  });

  testWidgets('sideways the full picture has STOP and its hint, and a tap brings the rest back', (tester) async {
    final shell = await _phone(tester);
    await _tap(tester, _key('simple-frame'));
    expect(_stop, findsOneWidget);
    expect(find.textContaining('Tap the picture'), findsOneWidget);
    expect(find.textContaining('Guiding').hitTestable(), findsNothing);
    expect(_key('simple-bell').hitTestable(), findsNothing);
    await tester.tapAt(const Offset(400, 200));
    await settle(tester);
    expect(_key('simple-guide-bar').hitTestable(), findsOneWidget);
    expect(_key('simple-bell').hitTestable(), findsOneWidget);
    await closeLook(tester, shell);
  });

  // #1911 — the button says STOP is held; these words say that it is on its way.
  for (final (size, text) in [for (final s in _phones) (s, 1.0), (_side, 2.0)]) {
    final where = '${_at(size)}${text == 1 ? '' : ' at text ${text}x'}';
    testWidgets('sideways ($where) a stop on its way is said whole over every mode', (tester) async {
      tester.platformDispatcher.textScaleFactorTestValue = text;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final shell = await _phone(tester, size: size);
      final stops = shell.read(emergencyStopInFlightProvider.notifier);
      final said = find.textContaining('Stopping the mount and the camera').hitTestable();
      for (final waiting in [false, true]) {
        if (waiting) _warn(shell);
        await settle(tester);
        for (final name in ['the graph', 'plan', 'guide', 'preflight', 'focus', 'polarAlign', 'the menu']) {
          final reason = '$name${waiting ? ' and a message that waits' : ''}';
          switch (name) {
            case 'the graph':
              if (_close.evaluate().isNotEmpty) await _tap(tester, _close);
              await _tap(tester, find.textContaining('Guiding'));
            case 'the menu':
              await openPhoneMenu(tester);
            default:
              await _open(tester, shell, name);
          }
          stops.begin();
          await settle(tester);
          expect(tester.takeException(), isNull, reason: reason);
          expect(said, findsOneWidget, reason: reason);
          _whole(tester, said, reason);
          expect(_stop, findsOneWidget, reason: reason);
          if (name != 'the menu') expect(_close, findsWidgets, reason: reason);
          if (name == 'the graph' && text == 1) {
            final graph = tester.getRect(find.text('Frames shown').hitTestable());
            expect(tester.getRect(said).bottom, lessThan(graph.top), reason: reason);
            expect(tester.getRect(said).bottom, lessThanOrEqualTo(tester.getRect(_close).top), reason: reason);
          }
          stops.end();
          await settle(tester);
          expect(said, findsNothing, reason: reason);
          if (name == 'the menu') await _tap(tester, _key('companion-menu-button'));
        }
      }
      await closeLook(tester, shell);
    });
  }

  for (final (look, size) in const [(Look.phone, _side), (Look.simple, Size(1280, 900))]) {
    testWidgets('sideways (${_at(size)}) the full picture says that a stop is on its way', (tester) async {
      final shell = await _phone(tester, size: size, look: look);
      await _tap(tester, _key('simple-frame'));
      expect(_key('simple-bell').hitTestable(), findsNothing);
      final stops = shell.read(emergencyStopInFlightProvider.notifier)..begin();
      await settle(tester);
      final said = find.textContaining('Stopping the mount and the camera').hitTestable();
      expect(said, findsOneWidget);
      expect(find.textContaining('Guiding').hitTestable(), findsNothing, reason: 'nothing else comes with it');
      stops.end();
      await settle(tester);
      expect(said, findsNothing);
      await closeLook(tester, shell);
    });
  }

  for (final size in [_phones.first, _side]) {
    testWidgets("sideways (${_at(size)}) at text 2.0x a failed stop's words have the card's width, Send again under them", (tester) async {
      final platform = tester.platformDispatcher
        ..textScaleFactorTestValue = 2
        ..localesTestValue = const [Locale('pt', 'BR')];
      addTearDown(platform.clearTextScaleFactorTestValue);
      addTearDown(platform.clearLocalesTestValue);
      final shell = await _phone(tester, size: size);
      var sent = 0;
      shell.read(simpleMessagesProvider.notifier).show(
        SimpleMessageKind.error,
        'VERIFIQUE O SETUP: FALHA AO PARAR A MONTAGEM — verifique manualmente.',
        sticky: true,
        actions: [SimpleMessageAction('Enviar de novo', () => sent++)],
      );
      await settle(tester);
      expect(tester.takeException(), isNull);
      final words = tester.getRect(find.textContaining('FALHA AO PARAR'));
      final again = find.text('Enviar de novo');
      expect(words.width, greaterThan(200));
      expect(tester.getRect(again).top, greaterThanOrEqualTo(words.bottom));
      await tester.ensureVisible(again);
      await _tap(tester, again);
      expect(sent, 1);
      await closeLook(tester, shell);
    });
  }

  testWidgets('sideways the shutdown window stands beside the bar, with one STOP in reach in its own place', (tester) async {
    for (final size in _phones) {
      final shell = await _phone(tester, size: size);
      // Round corners and a camera in the glass, as most have.
      if (size.width > 800) tester.view.padding = const FakeViewPadding(left: 47, right: 47, bottom: 21);
      addTearDown(tester.view.resetPadding);
      await settle(tester);
      final before = tester.getRect(_stop);
      await _tap(tester, _key('shutdown-button'));
      final window = tester.getRect(_key('shutdown-window'));
      expect(_stop, findsOneWidget, reason: _at(size));
      expect(tester.getRect(_stop), before, reason: _at(size));
      expect(window.right, lessThan(before.left));
      expect(window.top, greaterThanOrEqualTo(tester.getRect(_key('simple-bell')).bottom));
      for (final key in ['shutdown-go', 'shutdown-mount-0', 'shutdown-mount-2']) {
        final at = tester.getRect(_key(key).hitTestable());
        expect(at.height, greaterThanOrEqualTo(44), reason: key);
        expect(window.contains(at.topLeft) && window.contains(at.bottomRight), isTrue, reason: key);
      }
      expect(tester.takeException(), isNull);
      // Turned, it is still there.
      tester.view.resetPadding();
      await _turn(tester, size.flipped);
      expect(_key('shutdown-window'), findsOneWidget);
      await _turn(tester, size);
      await tester.pump(const Duration(seconds: 1));
      await _tap(tester, find.descendant(of: _key('shutdown-window'), matching: find.bySemanticsLabel('Close')));
      expect(_key('shutdown-window'), findsNothing);
      await closeLook(tester, shell);
    }
  });

  for (final text in [1.3, 2.0]) {
    testWidgets('sideways at text ${text}x the frame and its panels fit', (tester) async {
      tester.platformDispatcher.textScaleFactorTestValue = text;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final shell = await _phone(tester);
      _warn(shell);
      shell.read(captureProgressProvider.notifier).beginExposing(const Duration(seconds: 60));
      await settle(tester);
      expect(tester.takeException(), isNull);
      for (final name in ['settings', 'bell', 'gear', 'camera', 'info']) {
        await _open(tester, shell, name);
        expect(tester.takeException(), isNull, reason: name);
        expect(_stop, findsOneWidget, reason: name);
        await _tap(tester, _close);
      }
      await _tap(tester, _key('shutdown-button'));
      expect(tester.takeException(), isNull, reason: 'shutdown');
      expect(_key('shutdown-go').hitTestable(), findsOneWidget);
      expect(_stop, findsOneWidget);
      shell.read(captureProgressProvider.notifier).reset();
      await closeLook(tester, shell);
    });
  }


  testWidgets('sideways the question whether the mount is at Home leaves the bar and STOP free', (tester) async {
    for (final size in _phones) {
      final shell = await _phone(tester, size: size, rig: FakeRig({
        '/api/v1/equipment/telescope': {
          'device_id': 'd', 'state': 'connected', 'name': 'Mount',
          'capabilities': {'can_find_home': true, 'can_park': true, 'can_slew': true},
          'runtime': {
            'state': 'idle', 'tracking': false, 'at_home': true, 'parked': false,
            'right_ascension_hours': 5.5, 'declination_degrees': 89.9,
            'position_unverified': true, 'position_unverified_reason': 'at_home_on_connect',
          },
        },
      }));
      final asks = _key('home-connect-banner');
      expect(asks.hitTestable(), findsOneWidget, reason: _at(size));
      final at = tester.getRect(asks);
      for (final key in ['companion-menu-button', 'simple-sky', 'simple-shutter']) {
        expect(at.overlaps(tester.getRect(_key(key).hitTestable())), isFalse, reason: '$key at ${_at(size)}');
      }
      expect(at.overlaps(tester.getRect(_stop)), isFalse, reason: _at(size));
      expect(find.byKey(const Key('home-connect-yes')).hitTestable(), findsOneWidget);
      expect(tester.takeException(), isNull);
      await closeLook(tester, shell);
    }
  });
}
