import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:openastroara/models/sequence/imaging_run_body.dart';
import 'package:openastroara/screens/simple/simple_plan_panel.dart' show SimpleRunTracker;
import 'package:openastroara/screens/simple/simple_plan_sideways.dart' show SideFoot;
import 'package:openastroara/screens/simple/simple_queue_screen.dart' show simpleQueueSheetProvider;
import 'package:openastroara/screens/simple/simple_shell.dart' show SimplePanel;
import 'package:openastroara/state/app_shell_state.dart';
import 'package:openastroara/state/guider/guide_step_state.dart';
import 'package:openastroara/state/settings/settings_nav.dart';
import 'package:openastroara/state/simple_messages_state.dart';
import 'package:openastroara/state/simple_run_state.dart';
import 'package:openastroara/widgets/emergency_stop_button.dart';
import 'package:openastroara/widgets/imaging/frame_viewer.dart';

import 'fake_rig.dart';
import 'looks.dart';
import 'way_in.dart';

/// Simple's one layout on a tablet and a computer: the phone's, at a size that
/// can be read. Sideways a panel takes a corner of the picture; upright
/// everything stands in one column.

const _wide = [Size(1180, 820), Size(1470, 890), Size(2560, 1440)];
const _high = [Size(820, 1180), Size(1024, 1366), Size(1080, 1920)];
const _phone = Size(390, 844);
const _stopRoute = '/api/v1/server/emergency-stop';

String _at(Size s) => '${s.width.toInt()}x${s.height.toInt()}';
Finder _key(String key) => find.byKey(Key(key));
final _stop = find.byType(EmergencyStopButton).hitTestable();
final _sheets = _key('phone-sheet').hitTestable();

class _OneTarget extends SimpleRunNotifier {
  @override
  SimpleRun build() {
    super.build();
    return const SimpleRun(
      sequenceId: 'night',
      targets: [
        SimpleTarget(
          name: 'Orion Nebula',
          tag: 'M42',
          raDeg: 83.8,
          decDeg: -5.39,
          steps: [
            FilterPlanStep(filterName: 'L', exposureSeconds: 120, frameCount: 60),
          ],
        ),
      ],
    );
  }

  @override
  Future<void> readFromRig({bool openWaiting = true}) async {}
}

Future<ProviderContainer> _open(
  WidgetTester tester,
  Size size, {
  FakeRig? rig,
  bool plan = false,
  bool setup = false,
  double text = 1,
  TargetPlatform? platform,
}) async {
  tester.platformDispatcher.textScaleFactorTestValue = text;
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
  final shell = await showLook(
    tester,
    size == _phone ? Look.phone : Look.simple,
    rig ??
        FakeRig({
          '/api/v1/autofocus/state': {'state': 'idle'},
          '/api/v1/equipment/polaralign/status': {'state': 'idle'},
        }),
    size: size,
    platform: platform,
    rigSetup: setup,
    socket: RigLink().call,
    overrides: [if (plan) simpleRunProvider.overrideWith(_OneTarget.new)],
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

Future<void> _mode(WidgetTester tester, String mode) async {
  await tapInPhoneMenu(tester, 'companion-section-$mode');
  await settle(tester);
  if (_sheets.evaluate().isEmpty) await _tap(tester, _key('simple-settings'));
}

Future<void> _window(WidgetTester tester, ProviderContainer shell, String device) async {
  shell.read(selectedSettingsPanelProvider.notifier).select('eq.$device');
  shell.read(selectedTabIndexProvider.notifier).select(kOptionsTabIndex);
  await settle(tester);
  await settle(tester);
}

Future<void> _escape(WidgetTester tester) async {
  await tester.sendKeyEvent(LogicalKeyboardKey.escape);
  await settle(tester);
}

/// The names of the panels that can be seen.
List<String?> _titles() => [
  for (final e in _key('phone-sheet-title').hitTestable().evaluate())
    (e.widget as Text).data,
];

void main() {
  setUpAll(prepareLooks);

  for (final size in _wide) {
    testWidgets('sideways (${_at(size)}) a panel takes a corner of the picture, no wider or higher than it needs', (tester) async {
      final shell = await _open(tester, size);
      final bar = tester.getRect(_key('companion-side-bar'));
      for (final (mode, width, height) in [
        ('focus', 332, 380),
        ('polarAlign', 332, 380),
        ('guide', 780, 460),
        ('plan', 780, 380),
      ]) {
        await _mode(tester, mode);
        final sheet = tester.getRect(_sheets);
        expect(sheet.width, lessThanOrEqualTo(width), reason: mode);
        expect(sheet.height, lessThanOrEqualTo(height), reason: mode);
        expect(sheet.right, closeTo(bar.left - 8, 1), reason: mode);
        expect(sheet.bottom, closeTo(bar.bottom, 1), reason: mode);
      }
      await _tap(tester, _key('companion-menu-button'));
      final menu = tester.getRect(_key('companion-menu'));
      expect(menu.width, lessThanOrEqualTo(780));
      expect(menu.right, closeTo(bar.left - 8, 1), reason: 'beside its button');
      await _tap(tester, find.byTooltip('Settings'));
      final settings = tester.getRect(_sheets);
      expect(settings.width, lessThanOrEqualTo(780));
      expect(settings.right, closeTo(bar.left - 8, 1));
      expect(settings.top, lessThan(80), reason: 'under its button');
      await _tap(tester, _key('simple-search-button'));
      final search = tester.getRect(_key('simple-search'));
      expect(search.width, lessThanOrEqualTo(780));
      expect(search.top, greaterThan(tester.getRect(_key('simple-bell')).bottom), reason: 'the banner stays');
      expect(tester.takeException(), isNull);
      await closeLook(tester, shell);
    });
  }

  testWidgets('sideways the sheets over Plan have more height than its rows', (tester) async {
    final shell = await _open(tester, _wide[1]);
    await _mode(tester, 'plan');
    final rows = tester.getRect(_sheets).height;
    await _tap(tester, _key('simple-run-find'));
    expect(tester.getRect(_sheets).height, greaterThan(rows + 80));
    await closeLook(tester, shell);
  });

  for (final (size, text) in [(_wide[1], 1.35), (_wide[1], 1.6), (_wide[2], 2.0)]) {
    testWidgets('sideways (${_at(size)}) at $text times the text every row of Plan shows, and it holds still under a sheet', (tester) async {
      final shell = await _open(tester, size, plan: true, text: text);
      await _mode(tester, 'plan');
      final sheet = tester.getRect(_sheets);
      final foot = tester.getRect(find.byType(SideFoot));
      expect(sheet.top, greaterThan(100), reason: 'the picture stays visible');
      for (final row in [
        for (final label in ['Seconds', 'Frames', 'Gain', 'Other lengths']) find.text(label),
        _key('simple-run-queue-open'),
        _key('simple-run-options'),
      ]) {
        expect(row.hitTestable(), findsOneWidget);
        expect(tester.getRect(row).bottom, lessThan(foot.top));
      }
      await _tap(tester, _key('simple-run-options'));
      expect(find.text('Plan options').hitTestable(), findsOneWidget);
      expect(tester.getRect(_sheets).height, closeTo(sheet.height, 1), reason: 'Plan holds still under it');
      expect(tester.takeException(), isNull);
      await closeLook(tester, shell);
    });
  }

  testWidgets('sideways in the smallest window a message does not break up beside Plan and the guiding graph', (tester) async {
    final shell = await _open(tester, const Size(1100, 600));
    shell.read(guideStepsProvider.notifier).add(GuideStep(
      at: DateTime.now(),
      raPx: .4,
      decPx: .2,
      raArcsec: .4,
      decArcsec: .2,
      pixelScaleArcsec: 1,
    ));
    shell.read(simpleMessagesProvider.notifier).show(
      SimpleMessageKind.warning,
      'The disk is almost full',
      detail: '12 GB left, about 2 hours',
      actions: [SimpleMessageAction('Look', () {})],
    );
    await settle(tester);
    await _tap(tester, _key('simple-guide-bar'));
    Rect said() {
      final at = tester.getRect(find.text('12 GB left, about 2 hours').hitTestable());
      expect(at.height, lessThan(24), reason: 'one line');
      return at;
    }

    expect(said().bottom, lessThan(tester.getRect(_sheets).top), reason: 'over the graph');
    await _mode(tester, 'plan');
    expect(tester.getRect(_sheets).contains(said().center), isTrue, reason: "in Plan's header");
    await closeLook(tester, shell);
  });

  testWidgets('sideways in a wide window a message stays whole beside Plan and the guiding graph', (tester) async {
    final shell = await _open(tester, _wide[1]);
    shell.read(guideStepsProvider.notifier).add(GuideStep(
      at: DateTime.now(),
      raPx: .4,
      decPx: .2,
      raArcsec: .4,
      decArcsec: .2,
      pixelScaleArcsec: 1,
    ));
    shell.read(simpleMessagesProvider.notifier).show(
      SimpleMessageKind.warning,
      'The disk is almost full',
      detail: '12 GB left, about 2 hours',
      actions: [SimpleMessageAction('Look', () {})],
    );
    await settle(tester);
    final said = find.text('12 GB left, about 2 hours').hitTestable();
    void beside(Rect panel, String what) {
      expect(_key('simple-messages-folded'), findsNothing, reason: what);
      expect(said, findsOneWidget, reason: what);
      expect(find.text('Look').hitTestable(), findsOneWidget, reason: what);
      expect(tester.getRect(said).overlaps(panel), isFalse, reason: what);
    }

    await _tap(tester, _key('simple-guide-bar'));
    beside(tester.getRect(_sheets), 'the graph');
    expect(tester.getRect(_sheets).width, lessThanOrEqualTo(780));
    await _mode(tester, 'plan');
    beside(tester.getRect(_sheets), 'Plan');
    await closeLook(tester, shell);
  });

  testWidgets('sideways the picture keeps its place under a panel in the corner of a high window', (tester) async {
    final shell = await _open(tester, _wide[1]);
    final picture = tester.getRect(find.byType(FrameViewer));
    await _mode(tester, 'preview');
    expect(tester.getRect(find.byType(FrameViewer)), picture);
    await closeLook(tester, shell);
  });

  for (final size in [..._high, _phone]) {
    testWidgets('upright (${_at(size)}) everything stands in one column', (tester) async {
      final shell = await _open(tester, size);
      final column = tester.getRect(_key('companion-deck'));
      final width = size == _phone ? 358.0 : 640.0;
      // The deck's own padding.
      expect(column.width + 16, closeTo(width, 1));
      expect(column.center.dx, size.width / 2);
      void inColumn(Finder what, String name) {
        final at = tester.getRect(what);
        expect(at.left, closeTo((size.width - width) / 2, 2), reason: name);
        expect(at.right, closeTo((size.width + width) / 2, 2), reason: name);
      }

      expect(
        tester.getRect(_key('simple-guide-bar')).left,
        greaterThanOrEqualTo((size.width - width) / 2),
      );
      expect(
        tester.getRect(_key('simple-histogram')).right,
        lessThanOrEqualTo((size.width + width) / 2),
      );
      for (final mode in ['focus', 'guide', 'plan', 'preflight']) {
        await _mode(tester, mode);
        inColumn(_sheets, mode);
      }
      await _window(tester, shell, 'mount');
      inColumn(_sheets, 'mount');
      await _tap(tester, find.byTooltip('Settings'));
      inColumn(_sheets, 'settings');
      await _tap(tester, _key('simple-search-button'));
      inColumn(_key('simple-search'), 'search');
      await _tap(tester, _key('companion-menu-button'));
      inColumn(_key('companion-menu'), 'menu');
      expect(tester.takeException(), isNull);
      await closeLook(tester, shell);
    });
  }

  for (final size in [_high[1], _high[2]]) {
    testWidgets('upright (${_at(size)}) the Rig setup sheet is as wide as the column', (tester) async {
      final shell = await _open(tester, size, setup: true, rig: FakeRig({
        '/api/v1/equipment/guider/live/calibration': {'connected': true, 'run_state': 'idle', 'verdict': 'redo'},
      }));
      final deck = tester.getRect(_key('companion-deck'));
      final card = tester.getRect(
        find.ancestor(of: _key('simple-rig-setup'), matching: find.byType(SimplePanel)).first,
      );
      expect(card.left, closeTo(deck.left - 8, 1));
      expect(card.right, closeTo(deck.right + 8, 1));
      await closeLook(tester, shell);
    });
  }

  testWidgets('upright on a tablet STOP can be held while Settings is open', (tester) async {
    final rig = FakeRig();
    final shell = await _open(tester, _high[1], rig: rig);
    await _tap(tester, find.byTooltip('Settings'));
    expect(_key('simple-menu-veil'), findsOneWidget);
    expect(_stop, findsOneWidget);
    final finger = await tester.startGesture(tester.getCenter(_stop));
    for (var i = 0; i < 25; i++) {
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(rig.told, contains(_stopRoute));
    await finger.up();
    await closeLook(tester, shell);
  });

  for (final size in [_phone, _high[1]]) {
    testWidgets('upright (${_at(size)}) the plan squares wait under a sheet, the menu and Info', (tester) async {
      final shell = await _open(tester, size, plan: true);
      final squares = find.byType(SimpleRunTracker);
      expect(squares, findsOneWidget);
      await _tap(tester, _key('simple-settings'));
      expect(_titles(), ['Preview']);
      expect(squares, findsNothing);
      await _tap(tester, _key('phone-sheet-close'));
      expect(squares, findsOneWidget);
      await _tap(tester, _key('companion-menu-button'));
      expect(squares, findsNothing);
      await tapInPhoneMenu(tester, 'simple-info');
      expect(find.text('Solve frame').hitTestable(), findsOneWidget);
      expect(squares, findsNothing);
      await closeLook(tester, shell);
    });
  }

  for (final mode in ['plan', 'preflight']) {
    testWidgets('a word typed in the search of $mode stays in view as the window turns', (tester) async {
      final shell = await _open(tester, const Size(880, 900), platform: TargetPlatform.iOS);
      await _mode(tester, mode);
      final field = _key('simple-run-search');
      await tester.enterText(field, 'orion');
      await settle(tester);
      for (final size in const [Size(900, 880), Size(880, 900), Size(900, 880)]) {
        tester.view.physicalSize = size;
        await settle(tester);
        await settle(tester);
        expect(field.hitTestable(), findsOneWidget, reason: _at(size));
        final typed = tester.widget<TextField>(field);
        expect(typed.controller!.text, 'orion', reason: _at(size));
        expect(typed.focusNode!.hasFocus, isTrue, reason: _at(size));
      }
      await closeLook(tester, shell);
    });
  }

  for (final size in [_wide[1], _high[1]]) {
    testWidgets('(${_at(size)}) Escape closes the sheet in front, and only that', (tester) async {
      final shell = await _open(tester, size);
      await _mode(tester, 'focus');
      expect(_titles(), ['Focus']);
      await _tap(tester, _key('simple-bell'));
      expect(_titles(), isNot(contains('Focus')));
      await _escape(tester);
      // Sideways the bell only covered it.
      expect(_titles(), size.width > size.height ? ['Focus'] : isEmpty);
      if (_titles().isNotEmpty) await _escape(tester);
      expect(_titles(), isEmpty);
      await _tap(tester, find.byTooltip('Settings'));
      await _escape(tester);
      expect(_titles(), isEmpty);
      await _window(tester, shell, 'focuser');
      expect(_titles(), ['Focuser']);
      await _escape(tester);
      expect(_titles(), isEmpty);
      for (final open in ['simple-info', 'simple-guide-bar']) {
        open == 'simple-info'
            ? await tapInPhoneMenu(tester, open)
            : await _tap(tester, _key(open));
        expect(find.byTooltip('Close').hitTestable(), findsOneWidget, reason: open);
        await _escape(tester);
        expect(find.byTooltip('Close').hitTestable(), findsNothing, reason: open);
      }
      // Nothing is open: it does nothing.
      await _escape(tester);
      expect(_stop, findsOneWidget);
      await closeLook(tester, shell);
    });
  }

  testWidgets('Escape ends the typing in a field of a sheet first, and closes the search at once', (tester) async {
    final shell = await _open(tester, _wide[1]);
    await _mode(tester, 'plan');
    await _tap(tester, _key('simple-run-find'));
    await tester.enterText(_key('simple-run-search'), 'orion');
    await settle(tester);
    await _escape(tester);
    expect(_titles(), ['Plan']);
    expect(tester.widget<TextField>(_key('simple-run-search')).focusNode!.hasFocus, isFalse);
    await _escape(tester);
    // The small sheet first, then Plan.
    expect(_key('simple-run-search').hitTestable(), findsNothing);
    expect(_titles(), ['Plan']);
    await _escape(tester);
    expect(_titles(), isEmpty);
    await _tap(tester, _key('simple-search-button'));
    await tester.enterText(_key('simple-search-field'), 'focus');
    await _escape(tester);
    expect(_key('simple-search-field'), findsNothing);
    await closeLook(tester, shell);
  });

  testWidgets('Escape closes a small sheet over Plan before Plan', (tester) async {
    final shell = await _open(tester, _wide[1], plan: true);
    await _mode(tester, 'plan');
    for (final way in ['queue-open', 'options', 'filters', 'coordinates']) {
      await _tap(tester, _key('simple-run-$way'));
      expect(_key('side-over-close').hitTestable(), findsOneWidget, reason: way);
      // What it covers is not in front of it.
      await _tap(tester, _key('simple-bell'));
      await _escape(tester);
      expect(_key('side-over-close').hitTestable(), findsOneWidget, reason: way);
      await _escape(tester);
      if (way == 'coordinates' && _key('side-over-close').evaluate().isNotEmpty) await _escape(tester);
      expect(_key('side-over-close'), findsNothing, reason: way);
      expect(_titles(), ['Plan'], reason: way);
    }
    await _escape(tester);
    expect(_titles(), isEmpty);
    await closeLook(tester, shell);
  });

  for (final size in [_wide[1], _high[1]]) {
    testWidgets('(${_at(size)}) Escape closes a form in the place of Plan before Plan', (tester) async {
      final shell = await _open(tester, size);
      for (final (way, form) in [
        ('simple-run-coordinates', 'simple-run-coordinates-use'),
        ('simple-night-plan-open', 'simple-night-plan-cancel'),
      ]) {
        await _mode(tester, 'plan');
        await _tap(tester, _key(way));
        expect(_key(form), findsOneWidget, reason: way);
        for (var i = 0; i < 2 && _key(form).evaluate().isNotEmpty; i++) {
          await _escape(tester);
        }
        expect(_key(form), findsNothing, reason: way);
        expect(_titles(), ['Plan'], reason: way);
        await _escape(tester);
        expect(_titles(), isEmpty, reason: way);
      }
      await closeLook(tester, shell);
    });
  }

  testWidgets('Escape asks before it closes an edit with a change', (tester) async {
    final shell = await _open(tester, _wide[1], plan: true);
    String? editing() => shell.read(simpleQueueSheetProvider).editing;
    await _mode(tester, 'plan');
    await _tap(tester, _key('simple-run-queue-open'));
    await _tap(tester, _key('simple-run-queue-edit'));
    await _tap(tester, _key('simple-run-edit-0'));
    expect(editing(), 'Orion Nebula');
    await _tap(tester, _key('simple-run-exposure-0-300'));
    await _escape(tester);
    expect(editing(), 'Orion Nebula');
    await _tap(tester, find.text('Discard'));
    expect(editing(), isNull);
    expect(_titles(), isEmpty);
    await closeLook(tester, shell);
  });
}
