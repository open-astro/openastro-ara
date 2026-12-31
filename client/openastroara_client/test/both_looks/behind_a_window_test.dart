import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:openastroara/screens/simple/simple_guide_graph.dart'
    show simpleGuideGraphShownProvider;
import 'package:openastroara/state/app_shell_state.dart';
import 'package:openastroara/state/settings/settings_nav.dart'
    show kOptionsTabIndex, selectedSettingsPanelProvider;
import 'package:openastroara/state/simple_preflight_state.dart'
    show simplePreflightProvider;
import 'package:openastroara/widgets/emergency_stop_button.dart';

import 'fake_rig.dart';
import 'looks.dart';

Finder _key(String key) => find.byKey(Key(key));

typedef _Control = (String, Finder, {bool tab, bool heard});

/// What stands around the picture. The guiding strip has never been on Tab's
/// way, and the status lines are no single button.
final _controls = <_Control>[
  ('the Ara mark', _key('simple-ara-mark'), tab: true, heard: true),
  ('the bell', _key('simple-bell'), tab: true, heard: true),
  ('Search', _key('simple-search-button'), tab: true, heard: true),
  ('the status', _key('simple-status-pill'), tab: true, heard: false),
  ('guiding', _key('simple-guide-bar'), tab: false, heard: true),
  ('the menu', _key('companion-menu-button'), tab: true, heard: true),
  ('Sky Map', _key('simple-sky'), tab: true, heard: true),
  ('the shutter', _key('simple-shutter'), tab: true, heard: true),
  ('the chip', _key('simple-settings'), tab: true, heard: true),
  ('Stop', find.byType(EmergencyStopButton), tab: true, heard: true),
];

/// Opens each window; the last one is under nothing.
final _windows =
    <String, Future<void> Function(WidgetTester, ProviderContainer)>{
      'Settings': (tester, _) => _settings(tester),
      'a device window': (tester, shell) async {
        // As a tap on the camera's dot.
        shell.read(selectedSettingsPanelProvider.notifier).select('eq.camera');
        shell.read(selectedTabIndexProvider.notifier).select(kOptionsTabIndex);
      },
      'the menu': (tester, _) => tester.tap(_key('companion-menu-button')),
      'the messages': (tester, _) => tester.tap(_key('simple-bell')),
      'Ara': (tester, _) => tester.tap(_key('simple-ara-mark')),
      'the gear list': (tester, _) => tester.tap(_key('simple-gear-button')),
      'Search': (tester, _) => tester.tap(_key('simple-search-button')),
      "the mode's panel": (tester, _) => tester.tap(_key('simple-settings')),
    };

Future<void> _settings(WidgetTester tester) async {
  await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
  await tester.sendKeyEvent(LogicalKeyboardKey.comma);
  await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
}

FocusNode? get _focus => FocusManager.instance.primaryFocus;

bool _focusIn(Finder of) {
  final at = _focus?.context as Element?;
  if (at == null) return false;
  final wanted = of.evaluate().toSet();
  var found = wanted.contains(at);
  at.visitAncestorElements((e) => !(found = found || wanted.contains(e)));
  return found;
}

Future<void> _tabTo(WidgetTester tester, Finder to) async {
  for (var i = 0; i < 160 && !_focusIn(to); i++) {
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
  }
  expect(_focusIn(to), isTrue);
}

/// Whether a screen reader can press what stands at [place].
bool _heardAt(Rect place) {
  for (final node in find.semantics.byPredicate((_) => true).evaluate()) {
    final data = node.getSemanticsData();
    if (data.flagsCollection.isHidden || !data.hasAction(SemanticsAction.tap)) {
      continue;
    }
    var rect = node.rect;
    for (SemanticsNode? n = node; n != null; n = n.parent) {
      final by = n.transform;
      if (by != null) rect = MatrixUtils.transformRect(by, rect);
    }
    if ((rect.center - place.center).distance < 1.5 &&
        (rect.width - place.width).abs() < 9) {
      return true;
    }
  }
  return false;
}

/// Checks that Tab and a screen reader find of [controls] what the pointer can
/// press beside [window], no more and no less, and says what that is.
Future<Set<String>> _asThePointer(
  WidgetTester tester,
  List<_Control> controls,
  String window,
) async {
  final pressed = {
    for (final (name, at, tab: _, heard: _) in controls)
      if (at.hitTestable().evaluate().isNotEmpty) name,
  };
  expect(
    {
      for (final (name, at, tab: _, :heard) in controls)
        if (heard && at.evaluate().isNotEmpty && _heardAt(tester.getRect(at)))
          name,
    },
    {
      for (final (name, _, tab: _, :heard) in controls)
        if (heard && pressed.contains(name)) name,
    },
    reason: 'a screen reader beside $window',
  );
  final tabbed = <String>{};
  for (var i = 0; i < 80; i++) {
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump(const Duration(milliseconds: 50));
    tabbed.addAll([
      for (final (name, at, :tab, heard: _) in controls)
        if (tab && _focusIn(at)) name,
    ]);
  }
  expect(tabbed, {
    for (final (name, _, :tab, heard: _) in controls)
      if (tab && pressed.contains(name)) name,
  }, reason: 'Tab beside $window');
  return pressed;
}

void main() {
  setUpAll(prepareLooks);

  for (final (device, look, size) in [
    ('a phone held upright', Look.phone, const Size(390, 844)),
    ('a phone held sideways', Look.phone, const Size(844, 390)),
    ('a tablet held upright', Look.simple, const Size(820, 1180)),
    ('a computer', Look.simple, const Size(1280, 900)),
  ]) {
    testWidgets(
      'Simple Mode on $device: Tab and a screen reader find what the pointer can press beside a window, and nothing under it (#2465)',
      (tester) async {
        final semantics = tester.ensureSemantics();
        final shell = await showLook(tester, look, FakeRig(), size: size);
        for (final MapEntry(key: window, value: open) in _windows.entries) {
          // On a computer every device has its place in the bar.
          if (window == 'the gear list' && size.width > 1000) continue;
          await open(tester, shell);
          await settle(tester);

          final pressed = await _asThePointer(tester, _controls, window);
          expect(pressed, contains('Stop'), reason: window);

          await tester.sendKeyEvent(LogicalKeyboardKey.escape);
          await settle(tester);
        }
        semantics.dispose();
        await closeLook(tester, shell);
      },
    );

    testWidgets(
      'Simple Mode on $device: Tab and a screen reader find the Rig setup sheet only where no window is over it (#2465)',
      (tester) async {
        final semantics = tester.ensureSemantics();
        final shell = await showLook(
          tester,
          look,
          FakeRig({
            '/api/v1/equipment/guider/live/calibration': {
              'connected': true,
              'run_state': 'idle',
              'verdict': 'redo',
            },
          }),
          size: size,
          rigSetup: true,
        );
        const sheet = 'the Rig setup sheet';
        final controls = <_Control>[
          _controls.last,
          (sheet, _key('simple-rig-setup-not-now'), tab: true, heard: true),
        ];
        final setup = _key('simple-rig-setup-not-now');
        await _tabTo(tester, setup);
        final alone = await _asThePointer(tester, controls, sheet);
        expect(alone, {sheet, 'Stop'});
        for (final MapEntry(key: window, value: open) in _windows.entries) {
          // On a computer every device has its place in the bar.
          if (window == 'the gear list' && size.width > 1000) continue;
          await _tabTo(tester, setup);
          await open(tester, shell);
          await settle(tester);
          final pressed = await _asThePointer(tester, controls, window);
          expect(pressed, contains('Stop'), reason: window);
          if (window == 'Settings') expect(pressed, {'Stop'});
          await tester.sendKeyEvent(LogicalKeyboardKey.escape);
          await settle(tester);
        }
        semantics.dispose();
        await closeLook(tester, shell);
      },
    );

    testWidgets(
      'Simple Mode on $device: Escape closes a window and the keyboard is back where it was (#2465)',
      (tester) async {
        final shell = await showLook(tester, look, FakeRig(), size: size);
        final sky = _key('simple-sky');
        final settings = _key('simple-menu');
        await _tabTo(tester, sky);
        await _settings(tester);
        await settle(tester);
        expect(settings, findsOneWidget);
        // From a control of the window, too.
        await _tabTo(tester, settings);
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await settle(tester);
        expect(settings, findsNothing);
        expect(_focusIn(sky), isTrue);

        // By its own cross, with Enter.
        await _settings(tester);
        await settle(tester);
        await _tabTo(tester, _key('phone-sheet-close'));
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await settle(tester);
        expect(settings, findsNothing);
        expect(_focusIn(sky), isTrue);
        await closeLook(tester, shell);
      },
    );
  }

  for (final (what, control, windows, show)
      in <(String, String, List<String>, void Function(ProviderContainer))>[
        (
          'the guiding graph',
          'simple-guide-graph-clear',
          ['a device window', "the mode's panel"],
          (shell) =>
              shell.read(simpleGuideGraphShownProvider.notifier).set(true),
        ),
        (
          'the steps of Preflight',
          'preflight-skip',
          ['Settings', 'the menu'],
          (shell) => shell.read(simplePreflightProvider.notifier).start(),
        ),
      ]) {
    testWidgets(
      'Simple Mode on a phone held upright: Tab and a screen reader do not find $what under a window (#2465)',
      (tester) async {
        final semantics = tester.ensureSemantics();
        final shell = await showLook(tester, Look.phone, FakeRig());
        show(shell);
        await settle(tester);
        final at = <_Control>[(what, _key(control), tab: true, heard: true)];
        await _tabTo(tester, _key(control));
        expect(await _asThePointer(tester, at, 'nothing'), {what});
        for (final window in windows) {
          await _windows[window]!(tester, shell);
          await settle(tester);
          expect(
            await _asThePointer(tester, at, window),
            isEmpty,
            reason: window,
          );
          await tester.sendKeyEvent(LogicalKeyboardKey.escape);
          await settle(tester);
        }
        semantics.dispose();
        await closeLook(tester, shell);
      },
    );
  }

  testWidgets(
    'Simple Mode: a key pressed as Settings opens over the bar presses nothing else (#2465)',
    (tester) async {
      final rig = FakeRig();
      final shell = await showLook(tester, Look.phone, rig);
      await _tabTo(tester, _key('simple-bell'));
      await _tabTo(tester, _key('simple-shutter'));
      await _settings(tester);
      await settle(tester);
      // The page itself has it, no button: it would go on to the shutdown.
      expect(
        find.descendant(
          of: find.byWidget(_focus!.context!.widget),
          matching: _key('simple-shutter'),
        ),
        findsOneWidget,
      );
      rig.told.clear();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await settle(tester);
      expect(_key('simple-menu'), findsOneWidget);
      expect(_key('simple-notices'), findsNothing);
      expect(rig.told, isEmpty);
      await closeLook(tester, shell);
    },
  );
}
