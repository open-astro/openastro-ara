import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:openastroara/screens/simple/companion_portrait_shell.dart' show kSideBarWidth;
import 'package:openastroara/screens/simple/simple_plan_panel.dart' show SimpleRunSheet;
import 'package:openastroara/screens/simple/simple_guide_graph.dart';
import 'package:openastroara/screens/simple/simple_message_pills.dart';
import 'package:openastroara/screens/simple/simple_preflight.dart';
import 'package:openastroara/screens/simple/simple_rig_prompts.dart';
import 'package:openastroara/screens/simple/simple_shell.dart';
import 'package:openastroara/state/imaging/capture_progress_state.dart';
import 'package:openastroara/state/simple_messages_state.dart';
import 'package:openastroara/theme/ara_metrics.dart';
import 'package:openastroara/widgets/emergency_stop_button.dart';

import 'fake_rig.dart';
import 'looks.dart';
import 'way_in.dart';

const _question = "Choose your camera's cooling fan so it runs with the cooler.";
final _line = find.byKey(const Key('simple-messages-folded'));
// Sideways the search is a row of it.
final _sheet = find.byType(SimpleRunSheet);
final _choose = find.text('Choose').hitTestable();

/// Phones, upright and sideways: an iPhone SE and a 16 Pro Max.
const _phones = [Size(375, 667), Size(667, 375), Size(440, 956), Size(956, 440)];

var _answers = 0;

SimpleMessagesNotifier _messages(ProviderContainer shell) =>
    shell.read(simpleMessagesProvider.notifier);

int _ask(ProviderContainer shell) => _messages(shell).show(
  SimpleMessageKind.question,
  _question,
  actions: [
    SimpleMessageAction('Not now', () {}),
    SimpleMessageAction('Choose', () => _answers++),
  ],
);

/// The phone's main screen, with no message but those a test shows.
Future<ProviderContainer> _phone(
  WidgetTester tester, {
  Size? size,
  bool rigSetup = false,
  bool guiding = false,
}) async {
  final shell = await showLook(
    tester,
    Look.phone,
    // Guiding has a status line; a guider that is off has none, and leaves the
    // Rig setup sheet something to say.
    FakeRig({
      if (!guiding)
        '/api/v1/equipment/guider': {
          'device_id': 'd',
          'state': 'disconnected',
          'name': 'G',
        },
    }),
    size: size,
    rigSetup: rigSetup,
    socket: RigLink().call,
  );
  for (final m in shell.read(simpleMessagesProvider)) {
    _messages(shell).dismiss(m.id);
  }
  await settle(tester);
  return shell;
}

Future<void> _go(WidgetTester tester, String section) =>
    tapInPhoneMenu(tester, 'companion-section-$section');

Future<void> _openPlan(WidgetTester tester) async {
  await _go(tester, 'plan');
  if (_sheet.evaluate().isEmpty) {
    await tester.tap(find.byKey(const Key('simple-settings')));
    await settle(tester);
  }
  expect(_sheet, findsOneWidget);
}

void main() {
  setUpAll(prepareLooks);
  setUp(() => _answers = 0);

  testWidgets('the time a result has left goes on after it was folded and opened again (#2491)', (tester) async {
    final shell = await _phone(tester);
    _messages(shell).show(SimpleMessageKind.result, 'Frame saved');
    await settle(tester);
    double left() => tester
        .widget<FractionallySizedBox>(
          find.byKey(const Key('simple-message-time-left')),
        )
        .widthFactor!;
    await tester.pump(const Duration(seconds: 4));
    final before = left();
    expect(before, lessThan(0.6));
    await _openPlan(tester);
    expect(find.byKey(const Key('simple-message-time-left')), findsNothing);
    await tester.tap(_line);
    await settle(tester);
    expect(left(), lessThan(before));
    await closeLook(tester, shell);
  });

  for (final size in _phones) {
    final at = '${size.width.toInt()}x${size.height.toInt()}';

    testWidgets('on a phone ($at) an open panel folds the messages into one line: above it, sideways in its header', (tester) async {
      final shell = await _phone(tester, size: size);
      _ask(shell);
      await settle(tester);
      expect(_choose, findsOneWidget, reason: 'nothing open: whole');
      await _openPlan(tester);
      expect(_choose, findsNothing);
      final panel = tester.getRect(find.ancestor(of: _sheet, matching: find.byType(SimplePanel)).first);
      final line = tester.getRect(_line.hitTestable());
      if (size.width > size.height) {
        final close = tester.getRect(find.byTooltip('Close').hitTestable());
        expect(panel.contains(line.topLeft) && line.right <= close.left, isTrue, reason: '$line in $panel, x at $close');
        expect(tester.getRect(_sheet).top, greaterThanOrEqualTo(line.bottom));
      } else {
        expect(line.overlaps(panel), isFalse);
      }
      expect(find.descendant(of: _line, matching: find.text(_question)), findsOneWidget);

      await tester.tap(_line);
      await settle(tester);
      expect(_choose, findsOneWidget, reason: 'opened, over the panel');
      await tester.tap(_choose);
      await settle(tester);
      expect(_answers, 1);
      expect(_sheet, findsOneWidget, reason: 'the panel stays open');
      await closeLook(tester, shell);
    });

    testWidgets('on a phone ($at) a page folds the messages into one line over its bar, clear of Stop', (tester) async {
      final shell = await _phone(tester, size: size);
      _ask(shell);
      await settle(tester);
      await _go(tester, 'best');
      expect(find.byKey(const Key('best-screen')), findsOneWidget);
      final stop = tester.getRect(find.byType(EmergencyStopButton).hitTestable());
      final line = tester.getRect(_line.hitTestable());
      expect(line.overlaps(stop), isFalse);
      if (size.width < size.height) {
        final menu = tester.getRect(find.byKey(const Key('companion-menu-button')).hitTestable());
        expect(line.bottom, lessThanOrEqualTo(menu.top), reason: 'the bar stays in reach');
        expect(line.width, greaterThan(size.width - 48), reason: 'the whole row');
      } else {
        expect(line.center.dy, closeTo(stop.center.dy, 8), reason: 'level with Stop');
      }

      await tester.tap(_line);
      await settle(tester);
      expect(tester.getRect(_choose).overlaps(stop), isFalse);
      await tester.tap(_choose);
      await settle(tester);
      expect(_answers, 1);
      await closeLook(tester, shell);
    });
  }

  testWidgets('on a phone a question raised while a panel is open shows whole, and folds away again', (tester) async {
    final shell = await _phone(tester);
    await _openPlan(tester);
    _ask(shell);
    await settle(tester);
    expect(_choose, findsOneWidget);
    await tester.tap(find.text('Show fewer'));
    await settle(tester);
    expect(_choose, findsNothing);
    expect(_line.hitTestable(), findsOneWidget);
    await closeLook(tester, shell);
  });

  testWidgets('on a phone a result stays in the folded line', (tester) async {
    final shell = await _phone(tester);
    await _openPlan(tester);
    _ask(shell);
    await settle(tester);
    await tester.tap(find.text('Show fewer'));
    _messages(shell).show(SimpleMessageKind.result, 'M42 added');
    await settle(tester);
    expect(find.descendant(of: _line, matching: find.text('M42 added')), findsOneWidget);
    expect(find.descendant(of: _line, matching: find.text('+1')), findsOneWidget);
    expect(_choose, findsNothing);
    await closeLook(tester, shell);
  });

  testWidgets('on a phone a window over the messages hides them, and a new error shows over it', (tester) async {
    final shell = await _phone(tester);
    _ask(shell);
    await settle(tester);
    await tester.tap(find.byKey(const Key('simple-search-button')));
    await settle(tester);
    expect(_choose, findsNothing);
    expect(_line, findsNothing);
    _messages(shell).show(SimpleMessageKind.error, 'Something failed');
    await settle(tester);
    expect(find.textContaining('Something failed').hitTestable(), findsOneWidget);
    await tester.pump(kSimpleErrorLife);
    await settle(tester);
    expect(find.textContaining('Something failed'), findsNothing);
    expect(_choose, findsNothing, reason: 'folded away again');
    await closeLook(tester, shell);
  });

  testWidgets('on a phone nothing opens over the Rig setup sheet, which came by itself', (tester) async {
    final shell = await _phone(tester, rigSetup: true);
    expect(find.byKey(const Key('simple-rig-setup')), findsOneWidget);
    _ask(shell);
    await settle(tester);
    expect(_line.hitTestable(), findsOneWidget);
    expect(_choose, findsNothing);
    await closeLook(tester, shell);
  });

  testWidgets('on a phone an error folded away still fades', (tester) async {
    final shell = await _phone(tester);
    await _openPlan(tester);
    _messages(shell).show(SimpleMessageKind.error, 'Something failed');
    await settle(tester);
    // Its time runs on through the fold, not from the start again.
    await tester.pump(kSimpleErrorLife - const Duration(seconds: 3));
    await tester.tap(find.text('Show fewer'));
    await settle(tester);
    expect(_line, findsOneWidget);
    await tester.pump(const Duration(seconds: 3));
    await settle(tester);
    expect(_line, findsNothing);
    await closeLook(tester, shell);
  });

  testWidgets('on a phone the status line stays over an open panel, with the count of messages at its end', (tester) async {
    final shell = await _phone(tester, guiding: true);
    _ask(shell);
    await _openPlan(tester);
    expect(find.byKey(const Key('simple-status-pill')).hitTestable(), findsOneWidget);
    expect(find.descendant(of: _line, matching: find.text('+1')), findsOneWidget);
    expect(find.textContaining('cooling fan'), findsNothing);
    final panel = tester.getRect(find.ancestor(of: _sheet, matching: find.byType(SimplePanel)).first);
    expect(tester.getRect(_line.hitTestable()).overlaps(panel), isFalse);
    await tester.tap(_line);
    await settle(tester);
    expect(_choose, findsOneWidget);
    await closeLook(tester, shell);
  });

  testWidgets('on a phone a window opened from a message shows over it', (tester) async {
    final shell = await _phone(tester);
    await _openPlan(tester);
    _messages(shell).show(SimpleMessageKind.warning, 'Cooler not responding', origin: SimpleStatusOrigin.camera);
    await settle(tester);
    await tester.tap(find.textContaining('Cooler not responding'));
    await settle(tester);
    expect(find.byKey(const Key('simple-device-camera')), findsOneWidget);
    expect(find.textContaining('Cooler not responding'), findsNothing);
    await closeLook(tester, shell);
  });

  testWidgets('on a phone a refusal stays in the folded line, and opens where a window has its place', (tester) async {
    final shell = await _phone(tester, guiding: true);
    await _openPlan(tester);
    _messages(shell).show(SimpleMessageKind.refused, 'Pick a target first');
    await settle(tester);
    expect(
      find.descendant(of: _line, matching: find.text('Pick a target first')),
      findsOneWidget,
      reason: 'its words, not only a count beside the status line',
    );
    await tester.tap(find.byKey(const Key('simple-search-button')));
    await settle(tester);
    _messages(shell).show(SimpleMessageKind.refused, 'No disk to eject');
    await settle(tester);
    expect(_line, findsNothing);
    expect(find.textContaining('No disk to eject').hitTestable(), findsOneWidget);
    await closeLook(tester, shell);
  });

  for (final size in _phones) {
    testWidgets('on a phone (${size.width.toInt()}x${size.height.toInt()}) a result shows over open Settings, then goes by itself', (tester) async {
      final shell = await _phone(tester, size: size);
      await tester.tap(find.byIcon(Icons.settings_outlined).hitTestable());
      await settle(tester);
      expect(find.byKey(const Key('simple-menu')), findsOneWidget);
      _messages(shell).show(SimpleMessageKind.result, 'Safe to unplug the drive');
      await settle(tester);
      expect(find.textContaining('Safe to unplug the drive').hitTestable(), findsOneWidget);
      await tester.pump(kSimpleResultLife);
      await settle(tester);
      expect(find.textContaining('Safe to unplug the drive'), findsNothing);
      expect(find.byKey(const Key('simple-menu')), findsOneWidget);
      await closeLook(tester, shell);
    });
  }

  testWidgets('on a phone a question asked again opens again, and an urgent one opens over the Rig setup sheet', (tester) async {
    final shell = await _phone(tester, rigSetup: true);
    final id = _ask(shell);
    await settle(tester);
    expect(_choose, findsNothing);
    _messages(shell).raise(id);
    await settle(tester);
    expect(_choose, findsOneWidget);
    await tester.tap(find.text('Show fewer'));
    await settle(tester);
    expect(_choose, findsNothing);
    _messages(shell).show(SimpleMessageKind.question, 'Allow the other device?', urgent: true);
    await settle(tester);
    expect(find.textContaining('Allow the other device?').hitTestable(), findsOneWidget);
    expect(_choose, findsOneWidget);
    await closeLook(tester, shell);
  });

  testWidgets('on a phone a message folded away on a page stays folded on the main screen', (tester) async {
    // Sideways: the panel stays open under the page, so messages still fold.
    final shell = await _phone(tester, size: const Size(914, 411));
    await _openPlan(tester);
    await _go(tester, 'best');
    _ask(shell);
    await settle(tester);
    expect(_choose, findsOneWidget);
    await tester.tap(find.text('Show fewer'));
    await settle(tester);
    await tester.tap(find.byTooltip('Back').hitTestable());
    await settle(tester);
    await settle(tester);
    expect(find.byKey(const Key('best-screen')), findsNothing);
    expect(_line.hitTestable(), findsOneWidget);
    expect(_choose, findsNothing);
    await closeLook(tester, shell);
  });

  testWidgets('on a phone a status line that starts and ends while folded leaves no blank row', (tester) async {
    final shell = await _phone(tester);
    _ask(shell);
    await _openPlan(tester);
    final camera = shell.read(captureProgressProvider.notifier);
    camera.beginExposing(const Duration(seconds: 5));
    await settle(tester);
    expect(tester.takeException(), isNull);
    expect(find.byKey(const Key('simple-status-pill')).hitTestable(), findsOneWidget);
    camera.reset();
    await tester.pump(const Duration(seconds: 2));
    await settle(tester);
    expect(find.byKey(const Key('simple-status-pill'), skipOffstage: false), findsNothing);
    expect(find.descendant(of: _line, matching: find.text(_question)), findsOneWidget);
    await closeLook(tester, shell);
  });

  testWidgets('on a phone a second status line that ends while folded is gone when the card opens', (tester) async {
    final shell = await _phone(tester, guiding: true);
    final pills = find.byKey(const Key('simple-status-pill'), skipOffstage: false);
    expect(pills, findsOneWidget);
    final camera = shell.read(captureProgressProvider.notifier);
    camera.beginExposing(const Duration(seconds: 5));
    await settle(tester);
    expect(pills, findsNWidgets(2));
    await _openPlan(tester);
    expect(pills, findsOneWidget);
    expect(find.byKey(const Key('simple-status-pill')).hitTestable(), findsOneWidget, reason: 'no message: the line itself');
    camera.reset();
    await tester.pump(const Duration(seconds: 2));
    await tester.tap(find.byKey(const Key('simple-settings')));
    await settle(tester);
    expect(_sheet, findsNothing);
    expect(pills, findsOneWidget);
    await closeLook(tester, shell);
  });

  testWidgets('on a phone the guiding graph leaves the messages a line', (tester) async {
    final shell = await _phone(tester, guiding: true);
    _ask(shell);
    await settle(tester);
    shell.read(simpleGuideGraphShownProvider.notifier).toggle();
    await settle(tester);
    final graph = tester.getRect(find.byType(SimpleGuideGraphPanel));
    expect(tester.getRect(_line.hitTestable()).overlaps(graph), isFalse);
    await closeLook(tester, shell);
  });

  for (final size in _phones.take(2)) {
    testWidgets('on a phone (${size.width.toInt()} wide) in Preflight the folded line stays clear of the step', (tester) async {
      final shell = await _phone(tester, size: size);
      _ask(shell);
      shell.read(simplePreflightProvider.notifier).start();
      await settle(tester);
      await settle(tester);
      if (_line.hitTestable().evaluate().isEmpty) {
        await tester.tap(find.text('Show fewer').hitTestable());
        await settle(tester);
      }
      final line = tester.getRect(_line.hitTestable());
      // Sideways the step's header has both: the line, then the steps.
      if (size.width < size.height) {
        final panel = tester.getRect(find.byType(SimplePanel).hitTestable().last);
        expect(line.overlaps(panel), isFalse);
      } else {
        expect(line.overlaps(tester.getRect(find.byTooltip('Close').hitTestable())), isFalse);
      }
      expect(line.overlaps(tester.getRect(find.byType(SimplePreflightStrip))), isFalse);
      await closeLook(tester, shell);
    });
  }

  for (final size in [..._phones, const Size(411, 914)]) {
    final at = '${size.width.toInt()}x${size.height.toInt()}';
    testWidgets('on a phone ($at) the Preflight steps stay inside the screen and off the bar, at every step', (tester) async {
      final shell = await _phone(tester, size: size);
      shell.read(simplePreflightProvider.notifier).start();
      await settle(tester);
      for (var i = 0; i < SimplePreflightStep.values.length; i++) {
        await settle(tester);
        final steps = tester.getRect(find.byKey(const Key('preflight-strip')));
        expect(steps.left, greaterThanOrEqualTo(kSimpleInset), reason: 'step $i: $steps');
        expect(steps.right, lessThanOrEqualTo(size.width - kSimpleInset), reason: 'step $i: $steps');
        if (size.width > size.height) {
          expect(steps.right, lessThan(size.width - 2 * AraSpace.s8 - kSideBarWidth), reason: 'step $i: $steps');
          expect(steps.top, greaterThan(kSideBarWidth / 2), reason: 'under the banner; step $i: $steps');
        }
        shell.read(simplePreflightProvider.notifier).next();
      }
      await closeLook(tester, shell);
    });
  }

  testWidgets('on a phone sideways a question over the keyboard can be answered', (tester) async {
    final shell = await _phone(tester, size: const Size(667, 375));
    await tester.tap(find.byKey(const Key('simple-search-button')));
    await settle(tester);
    tester.view.viewInsets = FakeViewPadding(bottom: 200 * tester.view.devicePixelRatio);
    addTearDown(tester.view.resetViewInsets);
    await settle(tester);
    _ask(shell);
    // A newer one pushes it down, out of the room the keyboard leaves.
    _messages(shell).show(SimpleMessageKind.warning, 'Dew may be forming on the lens');
    await settle(tester);
    final fewer = find.text('Show fewer');
    await tester.ensureVisible(fewer);
    await tester.pump();
    expect(tester.getRect(fewer).bottom, lessThanOrEqualTo(175), reason: 'scrolls to its end');
    final choose = find.text('Choose');
    await tester.ensureVisible(choose);
    await tester.pump();
    expect(tester.getRect(choose).bottom, lessThanOrEqualTo(175));
    await tester.tap(choose);
    await settle(tester);
    expect(_answers, 1);
    await closeLook(tester, shell);
  });

  testWidgets('on a phone at 2x text an opened message on a page has its width, above Stop', (tester) async {
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final shell = await _phone(tester, size: const Size(375, 667));
    await _go(tester, 'best');
    _messages(shell).show(SimpleMessageKind.error, 'Something failed');
    await settle(tester);
    final words = find.textContaining('Something failed').hitTestable();
    expect(words, findsOneWidget);
    expect(tester.getSize(find.byType(SimpleMessagePills).last).width, greaterThan(300));
    expect(
      tester.getRect(find.byType(SimpleMessagePills).last).overlaps(
        tester.getRect(find.byType(EmergencyStopButton).hitTestable()),
      ),
      isFalse,
    );
    await closeLook(tester, shell);
  });

  testWidgets('on a phone over a dialog the folded line is at the top, clear of its buttons', (tester) async {
    final shell = await _phone(tester);
    _ask(shell);
    await _go(tester, 'best');
    final page = tester.element(find.byKey(const Key('best-screen')));
    unawaited(showModalBottomSheet<void>(context: page, builder: (_) => const SizedBox(height: 150, child: Text('Help'))));
    await settle(tester);
    expect(tester.getRect(_line.hitTestable()).bottom, lessThan(tester.getRect(find.text('Help')).top));
    expect(tester.getRect(_line.hitTestable()).top, lessThan(60));
    Navigator.of(page).pop();
    await settle(tester);
    await settle(tester);
    expect(tester.getRect(_line.hitTestable()).top, greaterThan(400));
    await closeLook(tester, shell);
  });

  testWidgets('on a phone Devices on a warning over Settings shows Devices, and does not close Settings', (tester) async {
    final shell = await _phone(tester);
    await tester.tap(find.byIcon(Icons.settings_outlined).hitTestable());
    await settle(tester);
    expect(find.byKey(const Key('simple-menu')), findsOneWidget);
    final devices = find.byKey(const Key('simple-gear'));
    expect(devices, findsNothing);
    tester.widget<SimpleRigPrompts>(find.byType(SimpleRigPrompts)).onDevices();
    await settle(tester);
    expect(find.byKey(const Key('simple-menu')), findsOneWidget);
    expect(devices, findsOneWidget);
    await closeLook(tester, shell);
  });

  testWidgets('on a phone a picture alone on screen shows the messages whole, Rig setup sheet or not', (tester) async {
    final shell = await _phone(tester, rigSetup: true);
    expect(find.byKey(const Key('simple-rig-setup')), findsOneWidget);
    await tester.tapAt(tester.getRect(find.byKey(const Key('simple-rig-setup'))).topLeft - const Offset(0, 20));
    await settle(tester);
    expect(find.byKey(const Key('simple-rig-setup')).hitTestable(), findsNothing);
    _ask(shell);
    await settle(tester);
    expect(_choose, findsOneWidget);
    await closeLook(tester, shell);
  });

  testWidgets('on a desktop an open panel leaves the messages whole', (tester) async {
    final shell = await showLook(tester, Look.simple, FakeRig(), socket: RigLink().call);
    _ask(shell);
    await settle(tester);
    await _go(tester, 'plan');
    expect(_sheet, findsOneWidget);
    expect(_line, findsNothing);
    expect(_choose, findsOneWidget);
    await closeLook(tester, shell);
  });
}
