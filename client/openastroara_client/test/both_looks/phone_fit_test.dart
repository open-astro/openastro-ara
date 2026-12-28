import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:openastroara/models/sequence/imaging_run_body.dart' show FilterPlanStep;
import 'package:openastroara/screens/album/sky_album_screen.dart';
import 'package:openastroara/screens/library/image_library_screen.dart';
import 'package:openastroara/screens/simple/simple_monitor_screen.dart';
import 'package:openastroara/screens/simple/simple_shell.dart';
import 'package:openastroara/screens/stats/stats_dashboard_screen.dart';
import 'package:openastroara/state/simple_messages_state.dart';
import 'package:openastroara/state/sky_atlas/plan_framing_state.dart';
import 'package:openastroara/state/sky_atlas/planetarium_selection_state.dart';
import 'package:openastroara/screens/simple/simple_plan_panel.dart' show SimpleRunSheet, SimpleRunTracker;
import 'package:openastroara/screens/simple/simple_plan_sideways.dart' show SideChoice;
import 'package:openastroara/screens/simple/simple_preview_panel.dart' show simpleInfoShownProvider;
import 'package:openastroara/screens/simple/simple_status_card.dart';
import 'package:openastroara/state/guider/guide_step_state.dart';
import 'package:openastroara/state/guider/guider_state.dart';
import 'package:openastroara/state/imaging/capture_progress_state.dart';
import 'package:openastroara/state/simple_run_state.dart';
import 'package:openastroara/state/simple_preflight_state.dart';
import 'package:openastroara/state/sky_atlas/sky_goto_state.dart';
import 'package:openastroara/state/sky_atlas/sky_page_state.dart';
import 'package:openastroara/theme/ara_metrics.dart';
import 'package:openastroara/widgets/adaptive_refresh.dart';
import 'package:openastroara/widgets/emergency_stop_button.dart';
import 'package:openastroara/widgets/stats/stat_kpi.dart';

import 'fake_rig.dart';
import 'looks.dart';
import 'way_in.dart';

/// What a phone has room for (Pixel tour, 2026-12-22): a field being typed in
/// stays in sight over the keyboard, and sideways a window, Info and the sky's
/// pick stand between the rails.

const _oneTarget = SimpleRun(
  sequenceId: 'q',
  targets: [SimpleTarget(name: 'M31', steps: [FilterPlanStep(filterName: 'L', exposureSeconds: 60, frameCount: 9)])],
);

const _small = [Size(375, 667), Size(667, 375)];

String _at(Size s) => '${s.width.toInt()}x${s.height.toInt()}';

Future<ProviderContainer> _phone(WidgetTester tester, Size size, {RigLink? link}) => showLook(
  tester,
  Look.phone,
  FakeRig(),
  size: size,
  socket: (link ?? RigLink()).call,
);

/// Presses the first of [ways] that is on screen: the deck's, then the rail's.
Future<void> _press(WidgetTester tester, List<Finder> ways) async {
  final button = ways.firstWhere((f) => f.evaluate().isNotEmpty).first;
  await tester.ensureVisible(button);
  await tester.pump();
  await tester.tap(button);
  await settle(tester);
}

/// The keyboard comes up; the y it leaves free.
Future<double> _type(WidgetTester tester, Size size) async {
  final keyboard = size.height > size.width ? 260.0 : 200.0;
  tester.view.viewInsets = FakeViewPadding(bottom: keyboard);
  addTearDown(tester.view.resetViewInsets);
  await settle(tester);
  return size.height - keyboard;
}

/// The room between the rails of a phone held sideways.
(double, double) _betweenRails(Size size) => (
  kSimpleInset + kSimpleRailWidth,
  size.width - kSimpleInset - kSimpleRailWidth,
);

void main() {
  setUpAll(prepareLooks);

  for (final size in _small) {
    testWidgets('on a phone (${_at(size)}) search shows its results over the keyboard', (tester) async {
      final shell = await _phone(tester, size);
      await tester.tap(find.byKey(const Key('simple-search-button')));
      await settle(tester);
      final free = await _type(tester, size);
      await tester.enterText(find.byKey(const Key('simple-search-field')), 'focus');
      await settle(tester);
      final panel = tester.getRect(find.byKey(const Key('simple-search')));
      final field = tester.getRect(find.byKey(const Key('simple-search-field')));
      expect(panel.bottom, lessThanOrEqualTo(free));
      expect(panel.bottom - field.bottom, greaterThan(60), reason: 'room for a result: $panel');
      await closeLook(tester, shell);
    });

    testWidgets("on a phone (${_at(size)}) Preview's Offset stays in sight while it is typed", (tester) async {
      final shell = await _phone(tester, size);
      await tester.tap(find.byKey(const Key('simple-settings')));
      await settle(tester);
      await _press(tester, [find.byKey(const Key('simple-offset-binning'))]);
      final field = find.byKey(const Key('simple-offset'));
      await tester.ensureVisible(field);
      await settle(tester);
      await tester.tap(field);
      final free = await _type(tester, size);
      await tester.pump(const Duration(seconds: 1));
      expect(field.hitTestable(), findsOneWidget);
      expect(tester.getRect(field).bottom, lessThanOrEqualTo(free));
      expect(tester.getRect(field).top, greaterThanOrEqualTo(0));
      await closeLook(tester, shell);
    });

    testWidgets("on a phone (${_at(size)}) a rig's address stays in sight while it is typed", (tester) async {
      final link = RigLink();
      final shell = await _phone(tester, size, link: link);
      link.drop();
      await settle(tester);
      final bar = find.byKey(const Key('simple-rig-bar-connect'));
      if (bar.evaluate().isNotEmpty) {
        await tester.tap(bar);
        await settle(tester);
      }
      final open = find.byKey(const Key('simple-rig-card-address-open'));
      await tester.ensureVisible(open);
      await settle(tester);
      await tester.tap(open);
      await settle(tester);
      final free = await _type(tester, size);
      await tester.pump(const Duration(seconds: 1));
      final field = find.byKey(const Key('simple-rig-card-address'));
      await tester.enterText(field, '192.0.2.24');
      await settle(tester);
      expect(field.hitTestable(), findsOneWidget);
      expect(tester.getRect(field).bottom, lessThanOrEqualTo(free));
      expect(find.text('192.0.2.24'), findsOneWidget);
      // Its room is all the keyboard leaves, not what is left under the strip.
      expect(tester.getRect(find.byKey(const Key('simple-rig-card'))).height, greaterThan(120));
      await closeLook(tester, shell);
    });
  }

  testWidgets("on a phone sideways the Mount window stops at the right rail, clear of Stop", (tester) async {
    const size = Size(667, 375);
    final shell = await _phone(tester, size);
    await tester.tap(find.bySemanticsLabel(RegExp('^Mount')).first);
    await settle(tester);
    final window = tester.getRect(
      find.ancestor(of: find.byKey(const Key('simple-device-mount')), matching: find.byType(SimplePanel)).first,
    );
    expect(window.right, lessThanOrEqualTo(_betweenRails(size).$2));
    expect(window.overlaps(tester.getRect(find.byType(EmergencyStopButton))), isFalse);
    await closeLook(tester, shell);
  });

  testWidgets('on a phone sideways Info stands between the rails', (tester) async {
    for (final size in const [Size(667, 375), Size(914, 411)]) {
      final shell = await _phone(tester, size);
      shell.read(simpleInfoShownProvider.notifier).toggle(); // Preview's Info switch
      await settle(tester);
      final info = tester.getRect(find.byKey(const Key('simple-solve-panel')));
      final (left, right) = _betweenRails(size);
      expect(info.left, greaterThanOrEqualTo(left), reason: '$size: $info');
      expect(info.right, lessThanOrEqualTo(right), reason: '$size: $info');
      await closeLook(tester, shell);
    }
  });

  testWidgets('on a phone sideways Info leaves a warning its line, and a new one opens over it', (tester) async {
    final shell = await _phone(tester, const Size(667, 375));
    final messages = shell.read(simpleMessagesProvider.notifier);
    messages.show(SimpleMessageKind.warning, 'The disk is almost full');
    await settle(tester);
    shell.read(simpleInfoShownProvider.notifier).toggle();
    await settle(tester);
    // Beside Info, whole.
    final line = find.text('The disk is almost full').hitTestable();
    expect(line, findsOneWidget);
    final info = tester.getRect(find.byKey(const Key('simple-solve-panel')));
    expect(info.overlaps(tester.getRect(line)), isFalse);
    var pressed = false;
    messages.show(
      SimpleMessageKind.warning,
      'The camera is not cooling',
      actions: [SimpleMessageAction('Look at it', () => pressed = true)],
    );
    await settle(tester);
    await tester.tap(find.text('Look at it'));
    expect(pressed, isTrue);
    await closeLook(tester, shell);
  });

  testWidgets("on a phone sideways Info stands beside the status lines, and no plan squares are on it", (tester) async {
    final shell = await _phone(tester, const Size(844, 390));
    shell.read(simpleRunProvider.notifier).state = _oneTarget;
    shell.read(captureProgressProvider.notifier).beginExposing(const Duration(seconds: 60));
    await settle(tester);
    final card = find.byType(SimpleStatusCard);
    shell.read(simpleInfoShownProvider.notifier).toggle();
    await settle(tester);
    expect(find.descendant(of: card, matching: find.textContaining('Taking a frame')).hitTestable(), findsOneWidget);
    expect(find.descendant(of: card, matching: find.textContaining('Guiding')).hitTestable(), findsOneWidget);
    final info = tester.getRect(find.byKey(const Key('simple-solve-panel')));
    expect(info.overlaps(tester.getRect(card)), isFalse);
    expect(find.byType(SimpleRunTracker), findsNothing);
    shell.read(captureProgressProvider.notifier).reset();
    await closeLook(tester, shell);
  });

  testWidgets('on a phone sideways Info keeps room for its numbers under many status lines', (tester) async {
    final shell = await _phone(tester, const Size(667, 375));
    final shot = shell.read(captureProgressProvider.notifier)..beginExposing(const Duration(seconds: 60));
    // Larger text makes the lines taller, as more of them do.
    tester.platformDispatcher.textScaleFactorTestValue = 1.3;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    shell.read(simpleInfoShownProvider.notifier).toggle();
    await settle(tester);
    final info = tester.getRect(find.byKey(const Key('simple-solve-panel')));
    expect(info.height, greaterThanOrEqualTo(96), reason: '$info');
    shot.reset();
    await closeLook(tester, shell);
  });

  testWidgets('on a phone sideways Info waits under an open panel or window', (tester) async {
    final shell = await _phone(tester, const Size(914, 411));
    shell.read(simpleInfoShownProvider.notifier).toggle();
    await settle(tester);
    final info = find.byKey(const Key('simple-solve-panel'));
    expect(info, findsOneWidget);
    for (final open in [find.byKey(const Key('simple-settings')), find.bySemanticsLabel(RegExp('^Mount')).first]) {
      await tester.tap(open);
      await settle(tester);
      expect(info, findsNothing);
      await tester.tap(open);
      await settle(tester);
      expect(info, findsOneWidget, reason: 'it comes back');
    }
    await closeLook(tester, shell);
  });

  testWidgets('on a phone sideways a message leaves the card that offers the rig whole', (tester) async {
    final link = RigLink();
    final shell = await _phone(tester, const Size(914, 411), link: link);
    shell.read(simpleInfoShownProvider.notifier).toggle();
    shell.read(simpleMessagesProvider.notifier).show(
      SimpleMessageKind.question,
      'The rig has no clock or site yet. Send the location and time of this phone?',
      actions: [SimpleMessageAction('Send', () {})],
    );
    link.drop();
    await settle(tester);
    final card = tester.getRect(find.byKey(const Key('simple-rig-card')));
    final line = find.byKey(const Key('simple-messages-folded')).hitTestable();
    expect(line, findsOneWidget);
    expect(tester.getRect(line).overlaps(card), isFalse, reason: 'card $card');
    expect(find.byKey(const Key('simple-solve-panel')), findsNothing, reason: 'Info waits under it');
    await closeLook(tester, shell);
  });

  testWidgets("on a phone upright a panel stops above the bar that offers the rig", (tester) async {
    final link = RigLink();
    final shell = await _phone(tester, const Size(411, 914), link: link);
    link.drop();
    await settle(tester);
    await tester.tap(find.byKey(const Key('simple-settings')));
    await settle(tester);
    final bar = tester.getRect(find.byKey(const Key('simple-rig-bar')));
    final room = tester.getRect(
      find.ancestor(of: find.byKey(const Key('simple-offset-binning')), matching: find.byType(SingleChildScrollView)).first,
    );
    expect(room.bottom, lessThanOrEqualTo(bar.top), reason: 'panel $room, bar $bar');
    await closeLook(tester, shell);
  });

  testWidgets('on a phone sideways a tap that closes a panel shows the Info that waited', (tester) async {
    final shell = await _phone(tester, const Size(914, 411));
    await tester.tap(find.byKey(const Key('simple-settings')));
    await settle(tester);
    shell.read(simpleInfoShownProvider.notifier).set(true);
    await settle(tester);
    final info = find.byKey(const Key('simple-solve-panel'));
    expect(info, findsNothing, reason: 'precondition: it waits');
    // The strip of picture beside the left rail, clear of the panel.
    final sky = Offset(_betweenRails(const Size(914, 411)).$1 + 6, 395);
    await tester.tapAt(sky);
    await settle(tester);
    expect(find.byKey(const Key('simple-offset-binning')), findsNothing, reason: 'the panel closed');
    expect(info, findsOneWidget);
    await closeLook(tester, shell);
  });

  testWidgets("on a phone upright the menu's Info takes the place of an open panel", (tester) async {
    final shell = await _phone(tester, const Size(411, 914));
    await tester.tap(find.byKey(const Key('simple-settings')));
    await settle(tester);
    await tapInPhoneMenu(tester, 'simple-info');
    expect(find.byKey(const Key('simple-offset-binning')), findsNothing);
    expect(find.byKey(const Key('simple-solve-panel')), findsOneWidget);
    await tapInPhoneMenu(tester, 'simple-info');
    expect(find.byKey(const Key('simple-solve-panel')), findsNothing, reason: 'with nothing open it is a switch');
    await closeLook(tester, shell);
  });

  testWidgets("on a phone upright the bar's Connect opens the rig card in place of a panel", (tester) async {
    final link = RigLink();
    final shell = await _phone(tester, const Size(411, 914), link: link);
    link.drop();
    await settle(tester);
    await tester.tap(find.byKey(const Key('simple-settings')));
    await settle(tester);
    await tester.tap(find.byKey(const Key('simple-rig-bar-connect')));
    await settle(tester);
    expect(find.byKey(const Key('simple-rig-card')), findsOneWidget);
    expect(find.byKey(const Key('simple-offset-binning')), findsNothing);
    await closeLook(tester, shell);
  });

  testWidgets('on a small phone upright the opened rig card takes the room of its bar', (tester) async {
    const size = Size(360, 640);
    final link = RigLink();
    final shell = await _phone(tester, size, link: link);
    shell.read(simpleMessagesProvider.notifier).show(SimpleMessageKind.warning, 'The disk is almost full');
    link.drop();
    await settle(tester);
    final bar = tester.getRect(find.byKey(const Key('simple-rig-bar')));
    await tester.tap(find.byKey(const Key('simple-rig-bar-connect')));
    await settle(tester);
    expect(tester.getRect(find.byKey(const Key('simple-rig-card'))).bottom, greaterThan(bar.top));
    expect(find.byKey(const Key('simple-rig-card-reconnect')).hitTestable(), findsOneWidget);
    await closeLook(tester, shell);
  });

  testWidgets('on a small phone sideways the rig card keeps its height in Preflight', (tester) async {
    const size = Size(667, 375);
    final link = RigLink();
    final shell = await _phone(tester, size, link: link);
    shell.read(simplePreflightProvider.notifier).start();
    shell.read(simpleMessagesProvider.notifier).show(SimpleMessageKind.warning, 'The disk is almost full');
    await settle(tester);
    link.drop();
    await settle(tester);
    // The step's own panel is open over it until it is closed.
    if (find.byKey(const Key('simple-rig-card')).evaluate().isEmpty) {
      await tester.tapAt(Offset(_betweenRails(size).$1 + 6, size.height - 6));
      await settle(tester);
    }
    final card = tester.getRect(find.byKey(const Key('simple-rig-card')));
    expect(card.height, greaterThan(120), reason: '$card');
    expect(card.overlaps(tester.getRect(find.byType(EmergencyStopButton))), isFalse);
    await closeLook(tester, shell);
  });

  testWidgets("on a phone without a rig the Sky Map keeps its buttons sideways", (tester) async {
    final link = RigLink();
    final shell = await _phone(tester, const Size(914, 411), link: link);
    await _press(tester, [find.byKey(const Key('simple-sky'))]);
    link.drop();
    await settle(tester);
    expect(find.byKey(const Key('simple-rig-card')), findsOneWidget, reason: 'precondition');
    expect(shell.read(skyPageProvider.notifier).told('cover')?['behind'], isFalse);
    await closeLook(tester, shell);
  });

  testWidgets("on a phone upright Plan's sheet takes the room of the rig bar while it is typed in", (tester) async {
    const size = Size(411, 914);
    final link = RigLink();
    final shell = await _phone(tester, size, link: link);
    link.drop();
    await settle(tester);
    await tapInPhoneMenu(tester, 'companion-section-plan');
    final sheet = find.byType(SimpleRunSheet);
    final field = find.descendant(of: sheet, matching: find.byType(TextField)).first;
    await tester.ensureVisible(field);
    await tester.tap(field);
    final free = await _type(tester, size);
    expect(find.byKey(const Key('simple-rig-bar')), findsNothing, reason: 'precondition');
    final deck = tester.getRect(find.byKey(const Key('companion-deck')));
    final floor = deck.top < free ? deck.top : free;
    expect(floor - tester.getRect(sheet).bottom, lessThan(40), reason: 'sheet ${tester.getRect(sheet)}, deck $deck');
    await closeLook(tester, shell);
  });

  testWidgets("turning a phone upright keeps the rig address being typed", (tester) async {
    const size = Size(914, 411);
    final link = RigLink();
    final shell = await _phone(tester, size, link: link);
    link.drop();
    await settle(tester);
    final open = find.byKey(const Key('simple-rig-card-address-open'));
    await tester.ensureVisible(open);
    await settle(tester);
    await tester.tap(open);
    await settle(tester);
    await _type(tester, size);
    await tester.enterText(find.byKey(const Key('simple-rig-card-address')), '192.0.2.24');
    await settle(tester);
    tester.view.physicalSize = const Size(411, 914) * tester.view.devicePixelRatio;
    await settle(tester);
    expect(find.text('192.0.2.24'), findsOneWidget);
    await closeLook(tester, shell);
  });

  testWidgets('on a phone a typed rig address outlives the keyboard, a turn and a panel over it', (tester) async {
    const size = Size(914, 411);
    final link = RigLink();
    final shell = await _phone(tester, size, link: link);
    link.drop();
    await settle(tester);
    final open = find.byKey(const Key('simple-rig-card-address-open'));
    await tester.ensureVisible(open);
    await settle(tester);
    await tester.tap(open);
    await settle(tester);
    await tester.enterText(find.byKey(const Key('simple-rig-card-address')), '192.0.2.24');
    await settle(tester);
    tester.view.physicalSize = const Size(411, 914) * tester.view.devicePixelRatio;
    await settle(tester);
    expect(find.text('192.0.2.24'), findsOneWidget, reason: 'turned with the keyboard closed');
    await tester.tap(find.byKey(const Key('simple-settings')));
    await settle(tester);
    expect(find.text('192.0.2.24'), findsNothing, reason: 'precondition: a panel has its place');
    await tester.tap(find.byKey(const Key('simple-settings')));
    await settle(tester);
    expect(find.text('192.0.2.24'), findsOneWidget);
    await closeLook(tester, shell);
  });

  testWidgets('on a phone sideways Info outlives a tap beside the rig card', (tester) async {
    const size = Size(914, 411);
    final link = RigLink();
    final shell = await _phone(tester, size, link: link);
    shell.read(simpleInfoShownProvider.notifier).set(true);
    link.drop();
    await settle(tester);
    expect(find.byKey(const Key('simple-rig-card')), findsOneWidget, reason: 'precondition');
    await tester.tapAt(Offset(_betweenRails(size).$1 + 6, size.height - 6));
    await settle(tester);
    expect(shell.read(simpleInfoShownProvider), isTrue);
    await closeLook(tester, shell);
  });

  testWidgets('on a phone Info closes with one tap after the guiding graph left by itself', (tester) async {
    final rig = FakeRig();
    final shell = await showLook(tester, Look.phone, rig, size: const Size(411, 914), socket: RigLink().call);
    await tapInPhoneMenu(tester, 'simple-info');
    await tester.tap(find.byKey(const Key('simple-guide-bar')));
    await settle(tester);
    expect(find.byKey(const Key('simple-guide-graph-panel')), findsOneWidget, reason: 'precondition');
    rig.answers['/api/v1/equipment/guider'] = {
      ...rig.answers['/api/v1/equipment/guider']! as Map<String, Object?>,
      'runtime': {'state': 'stopped'},
    };
    shell.invalidate(guiderStatusProvider);
    await settle(tester);
    expect(find.byKey(const Key('simple-guide-graph-panel')), findsNothing, reason: 'precondition: it left');
    expect(shell.read(simpleInfoShownProvider), isTrue, reason: 'precondition');
    await tapInPhoneMenu(tester, 'simple-info');
    expect(shell.read(simpleInfoShownProvider), isFalse);
    await closeLook(tester, shell);
  });

  testWidgets('on a phone the rig card typed in sideways does not open by itself upright later', (tester) async {
    const size = Size(914, 411);
    final link = RigLink();
    final shell = await _phone(tester, size, link: link);
    link.drop();
    await settle(tester);
    final open = find.byKey(const Key('simple-rig-card-address-open'));
    await tester.ensureVisible(open);
    await settle(tester);
    await tester.tap(open);
    await settle(tester);
    await _type(tester, size);
    tester.view.resetViewInsets();
    await settle(tester);
    tester.view.physicalSize = const Size(411, 914) * tester.view.devicePixelRatio;
    await settle(tester);
    expect(find.byKey(const Key('simple-rig-bar')), findsOneWidget);
    expect(find.byKey(const Key('simple-rig-card')), findsNothing);
    await closeLook(tester, shell);
  });

  testWidgets("on a phone upright the bar's Connect folds the opened messages", (tester) async {
    final link = RigLink();
    final shell = await _phone(tester, const Size(411, 914), link: link);
    shell.read(simpleMessagesProvider.notifier).show(SimpleMessageKind.warning, 'The disk is almost full');
    link.drop();
    await settle(tester);
    await tester.tap(find.byKey(const Key('simple-settings')));
    await settle(tester);
    final line = find.byKey(const Key('simple-messages-folded'));
    await tester.tap(line);
    await settle(tester);
    expect(line.hitTestable(), findsNothing, reason: 'precondition: opened');
    await tester.tap(find.byKey(const Key('simple-rig-bar-connect')));
    await settle(tester);
    expect(find.byKey(const Key('simple-rig-card')), findsOneWidget);
    expect(line.hitTestable(), findsOneWidget);
    await closeLook(tester, shell);
  });

  testWidgets("on a phone Plan's tiles stand one under the other, sideways behind Find a target", (tester) async {
    for (final (size, upright) in const [(Size(411, 914), true), (Size(914, 411), false)]) {
      final shell = await _phone(tester, size);
      shell.read(simpleShowingProvider.notifier).pick(SimpleModeScreen.plan);
      await settle(tester);
      await _press(tester, [find.byKey(const Key('simple-settings'))]);
      if (find.byType(SimpleRunSheet).evaluate().isEmpty) await _press(tester, [find.byKey(const Key('simple-settings'))]);
      final tile = find.byWidgetPredicate(
        (w) => w.key is ValueKey<String> && (w.key! as ValueKey<String>).value.startsWith('simple-run-suggestion-'),
      );
      if (!upright) {
        expect(tile, findsNothing);
        await _press(tester, [find.byKey(const Key('simple-run-find'))]);
      }
      // The catalog the tiles come from loads in real time.
      for (var i = 0; i < 100 && tile.evaluate().isEmpty; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
        await tester.pump();
      }
      final (a, b) = (tester.getRect(tile.at(0)), tester.getRect(tile.at(1)));
      expect(b.top, greaterThanOrEqualTo(a.bottom), reason: '$size');
      if (upright) expect(a.width, greaterThan(size.width * 0.75), reason: '$size');
      await closeLook(tester, shell);
    }
  });

  testWidgets('turning a phone keeps the words in search', (tester) async {
    final shell = await _phone(tester, const Size(411, 914));
    await tester.tap(find.byKey(const Key('simple-search-button')));
    await settle(tester);
    await tester.enterText(find.byKey(const Key('simple-search-field')), 'focus');
    await settle(tester);
    for (final size in const [Size(914, 411), Size(411, 914)]) {
      tester.view.physicalSize = size * tester.view.devicePixelRatio;
      await settle(tester);
      expect(find.widgetWithText(TextField, 'focus'), findsOneWidget, reason: '$size');
    }
    await closeLook(tester, shell);
  });

  testWidgets('on a phone sideways a Preflight step has room under a message', (tester) async {
    const size = Size(667, 375);
    final shell = await _phone(tester, size);
    shell.read(simpleMessagesProvider.notifier).show(SimpleMessageKind.warning, 'The disk is almost full');
    shell.read(simplePreflightProvider.notifier).start();
    await settle(tester);
    final sheet = tester.getRect(find.byType(SimpleRunSheet));
    expect(sheet.bottom, size.height - AraSpace.s8);
    expect(sheet.overlaps(tester.getRect(find.byType(EmergencyStopButton))), isFalse);
    await closeLook(tester, shell);
  });

  testWidgets('on a phone sideways the guiding graph takes the height down to the edge', (tester) async {
    const size = Size(667, 375);
    final shell = await _phone(tester, size);
    await tester.tap(find.byKey(const Key('simple-guide-bar')));
    await settle(tester);
    final graph = tester.getRect(
      find.ancestor(of: find.byKey(const Key('simple-guide-graph-panel')), matching: find.byType(SimplePanel)).first,
    );
    expect(graph.bottom, size.height - AraSpace.s8);
    expect(graph.overlaps(tester.getRect(find.byType(EmergencyStopButton))), isFalse);
    // It covers the guiding bar, not the other way round.
    expect(find.byKey(const Key('simple-guide-bar')).hitTestable(), findsNothing);
    await closeLook(tester, shell);
  });

  testWidgets('on a phone the plan squares leave a panel that is typed in', (tester) async {
    const size = Size(375, 667);
    final shell = await _phone(tester, size);
    shell.read(simpleRunProvider.notifier).state = _oneTarget;
    await settle(tester);
    expect(find.byType(SimpleRunTracker), findsOneWidget, reason: 'precondition');
    await tester.tap(find.byKey(const Key('simple-settings')));
    await settle(tester);
    await _type(tester, size);
    expect(find.byType(SimpleRunTracker), findsNothing);
    tester.view.resetViewInsets();
    await settle(tester);
    // They would lie over the sheet: they come back as it closes.
    expect(find.byType(SimpleRunTracker), findsNothing);
    await tester.tap(find.byKey(const Key('phone-sheet-close')));
    await settle(tester);
    expect(find.byType(SimpleRunTracker), findsOneWidget);
    await closeLook(tester, shell);
  });

  testWidgets('on a small phone upright a tall Info stops under the status strip', (tester) async {
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final shell = await _phone(tester, const Size(375, 640));
    await tapInPhoneMenu(tester, 'simple-info');
    final info = tester.getRect(find.byKey(const Key('simple-solve-panel')));
    final strip = tester.getRect(find.byKey(const Key('simple-search-button')));
    expect(info.top, greaterThanOrEqualTo(strip.bottom), reason: 'info $info, strip $strip');
    await closeLook(tester, shell);
  });

  for (final locale in const [Locale('en'), Locale('pt', 'BR')]) {
    testWidgets('in $locale on the smallest phone at twice the text size Plan and the guiding row fit', (tester) async {
      tester.platformDispatcher
        ..textScaleFactorTestValue = 2
        ..localesTestValue = [locale];
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      addTearDown(tester.platformDispatcher.clearLocalesTestValue);
      final shell = await _phone(tester, const Size(320, 568));
      shell.read(guideStepsProvider.notifier).add(GuideStep(
        at: DateTime.now(),
        raPx: .4,
        decPx: .2,
        raArcsec: .4,
        decArcsec: .2,
        pixelScaleArcsec: 1,
      ));
      await settle(tester);
      expect(find.byKey(const Key('simple-guide-bar')).hitTestable(), findsOneWidget);
      expect(tester.takeException(), isNull, reason: 'the guiding row');

      shell.read(planetariumSelectionProvider.notifier).set(
        const PlanetariumSelection(
          name: 'M 42',
          kind: 'Neb',
          raHours: 5.59,
          decDeg: -5.39,
          raJ2000Hours: 5.59,
          decJ2000Deg: -5.39,
          altDeg: 40,
          maxAltDeg: 45,
        ),
      );
      await tapInPhoneMenu(tester, 'companion-section-plan');
      await settle(tester);
      final start = find.byKey(const Key('simple-run-start'));
      await tester.ensureVisible(start);
      await settle(tester);
      expect(start.hitTestable(), findsOneWidget);
      expect(
        tester.getRect(find.ancestor(of: start, matching: find.byType(Scrollable)).first).bottom,
        lessThanOrEqualTo(tester.getRect(find.byKey(const Key('companion-deck'))).top),
      );
      await closeLook(tester, shell);
    });
  }

  // "Dark" is only offered at some hours, so the test above does not always see all three.
  testWidgets('a choice with more than one line of values at twice the text size wraps and stays in its row', (tester) async {
    const room = Size(264, 400);
    const names = ['now', 'dark', 'time'];
    await tester.pumpWidget(MaterialApp(
      home: MediaQuery(
        data: const MediaQueryData(size: room, textScaler: TextScaler.linear(2)),
        child: Material(
          child: Align(
            alignment: Alignment.topLeft,
            child: SizedBox(
              width: room.width,
              child: SideChoice<int>(
                id: 'start',
                label: 'Início',
                options: const [(0, 'Agora', 'now'), (1, 'Escuro', 'dark'), (2, '04:30', 'time')],
                selected: 0,
                onPick: (_) {},
              ),
            ),
          ),
        ),
      ),
    ));
    expect(tester.takeException(), isNull);
    final spots = [for (final n in names) tester.getRect(find.byKey(Key('start-$n')))];
    for (final spot in spots) {
      expect(spot.right, lessThanOrEqualTo(room.width));
      expect(spot.height, greaterThanOrEqualTo(44));
    }
    expect(spots[1].top, spots[0].top, reason: 'two of them do fit on one line');
    expect(spots[2].top, greaterThan(spots[0].top), reason: 'the third does not');
  });

  testWidgets("on a phone sideways the sky's pick stands between the rails", (tester) async {
    const size = Size(667, 375);
    final shell = await _phone(tester, size);
    await _press(tester, [find.byKey(const Key('simple-sky'))]);
    shell.read(planetariumSelectionProvider.notifier).set(
      const PlanetariumSelection(
        name: 'NGC 2237 Rosette Nebula and its open cluster NGC 2244',
        kind: 'Neb',
        raHours: 6.5,
        decDeg: 5,
        raJ2000Hours: 6.5,
        decJ2000Deg: 5,
        maxAltDeg: 54,
      ),
    );
    await settle(tester);
    final (left, right) = _betweenRails(size);
    final pick = tester.getRect(
      find.ancestor(of: find.byKey(const Key('simple-sky-image-this')), matching: find.byType(SimplePanel)).first,
    );
    expect(pick.left, greaterThanOrEqualTo(left), reason: '$pick');
    expect(pick.right, lessThanOrEqualTo(right), reason: '$pick');
    await closeLook(tester, shell);
  });

  testWidgets('on a portrait tablet with larger text every Preflight step keeps its name', (tester) async {
    tester.platformDispatcher.textScaleFactorTestValue = 1.12;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final shell = await showLook(tester, Look.simple, FakeRig(), size: const Size(744, 1133));
    shell.read(simplePreflightProvider.notifier).start();
    await settle(tester);
    final strip = find.byKey(const Key('preflight-strip'));
    for (final name in ['Plan', 'Focus', 'Polar align', 'Guide']) {
      expect(find.descendant(of: strip, matching: find.text(name)), findsOneWidget, reason: name);
    }
    await closeLook(tester, shell);
  });

  testWidgets("on a phone Stats' Last imaged reads whole beside its date", (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Center(
          child: SizedBox(width: 171, child: StatKpi(value: '17 Dec 2026', label: 'Last imaged')),
        ),
      ),
    );
    final label = tester.renderObject<RenderParagraph>(find.text('Last imaged'));
    expect(label.didExceedMaxLines, isFalse);
    expect(tester.takeException(), isNull);
  });

  for (final (name, page, inside) in [
    ('Sky Album', SkyAlbumScreen(onImageTarget: (_, _) {}), AdaptiveRefresh),
    ('Stats', const StatsDashboardScreen(), AdaptiveRefresh),
    ('Library', const ImageLibraryScreen(), CustomScrollView),
  ]) {
    testWidgets('on a phone sideways $name keeps clear of the camera cutout', (tester) async {
      const size = Size(932, 430), cutout = 59.0;
      final shell = await _phone(tester, size);
      tester.view.padding = const FakeViewPadding(left: cutout, right: cutout);
      tester.view.viewPadding = const FakeViewPadding(left: cutout, right: cutout);
      Navigator.of(tester.element(find.byType(SimpleShell))).push<void>(MaterialPageRoute(builder: (_) => page));
      await settle(tester);
      final body = tester.getRect(find.descendant(of: find.byWidget(page), matching: find.byType(inside)).first);
      expect((body.left, body.right), (cutout, size.width - cutout));
      await closeLook(tester, shell);
    });
  }

  testWidgets("on a phone sideways Monitor's tiles count without the camera cutout", (tester) async {
    const cutout = 62.0;
    final shell = await _phone(tester, const Size(956, 440));
    tester.view.padding = const FakeViewPadding(left: cutout, right: cutout);
    Navigator.of(tester.element(find.byType(SimpleShell))).push<void>(
      MaterialPageRoute(builder: (_) => SimpleMonitorScreen(onOpen: (_) {})),
    );
    await settle(tester);
    final now = find.byKey(const Key('simple-monitor-now'));
    expect(MediaQuery.sizeOf(tester.element(now)).width, 956 - 2 * cutout);
    expect(tester.getRect(now).left, greaterThanOrEqualTo(cutout));
    await closeLook(tester, shell);
  });

  for (final size in const [..._small, Size(411, 914), Size(914, 411)]) {
    testWidgets('on a phone (${_at(size)}) the picked object gives way to its framing box', (tester) async {
      final shell = await _phone(tester, size);
      await _press(tester, [find.byKey(const Key('simple-sky'))]);
      shell.read(planetariumSelectionProvider.notifier).set(const PlanetariumSelection(
          name: 'Andromeda Galaxy', kind: 'Galaxy', raHours: 0.73, decDeg: 41.4, raJ2000Hours: 0.71, decJ2000Deg: 41.27,
          altDeg: 62.4, maxAltDeg: 74.2));
      await settle(tester);
      final button = find.byKey(const Key('simple-sky-image-this'));
      Rect card() => tester.getRect(find.ancestor(of: button, matching: find.byType(SimplePanel)).first);
      double foot() => shell.read(skyPageProvider.notifier).told('cover')!['foot']! as double;
      final whole = card().height, rows = foot();

      shell.read(planFramingProvider.notifier).set(const PlanFraming(on: true, raDeg: 10.7, decDeg: 41.3));
      // The page says which card of its own it has open.
      shell.read(skyPageCardProvider.notifier).set('frame');
      await settle(tester);
      // Its card, with Image this on it, takes the place of this one.
      expect(button, findsNothing);
      expect(foot(), rows, reason: 'it stands where this one stood');
      shell.read(planFramingProvider.notifier).set(PlanFraming.none);
      shell.read(skyPageCardProvider.notifier).set(null);
      await settle(tester);
      expect((card().height, foot()), (whole, rows));
      shell.read(planFramingProvider.notifier).set(const PlanFraming(on: true, raDeg: 10.7, decDeg: 41.3));
      shell.read(skyPageCardProvider.notifier).set('frame');
      await settle(tester);
      shell.read(skyImageThisProvider.notifier).press();
      await settle(tester);
      expect(find.byType(SimpleRunSheet), findsOneWidget);
      await closeLook(tester, shell);
    });
  }

  for (final size in _small) {
    testWidgets('on a phone (${_at(size)}) the plan squares wait while the framing box is open', (tester) async {
      final shell = await _phone(tester, size);
      shell.read(simpleRunProvider.notifier).state = _oneTarget;
      await _press(tester, [find.byKey(const Key('simple-sky'))]);
      final squares = find.byType(SimpleRunTracker);
      // Sideways there is no room for them: none, before and after.
      final shown = size.height > size.width ? findsWidgets : findsNothing;
      expect(squares, shown, reason: 'precondition');
      final foot = shell.read(skyPageProvider.notifier).told('cover')!['foot'];
      shell.read(planFramingProvider.notifier).set(const PlanFraming(on: true, raDeg: 10.7, decDeg: 41.3));
      await settle(tester);
      expect(squares, findsNothing);
      expect(shell.read(skyPageProvider.notifier).told('cover')!['foot'], foot);
      shell.read(planFramingProvider.notifier).set(PlanFraming.none);
      await settle(tester);
      expect(squares, shown);
      await closeLook(tester, shell);
    });
  }

  testWidgets('on a phone a mount on its way keeps its card while the framing box is open', (tester) async {
    final shell = await _phone(tester, const Size(411, 914));
    await _press(tester, [find.byKey(const Key('simple-sky'))]);
    const pick = PlanetariumSelection(
        name: 'M31', kind: 'Galaxy', raHours: 0.73, decDeg: 41.4, raJ2000Hours: 0.71, decJ2000Deg: 41.27,
        altDeg: 62.4, maxAltDeg: 74.2);
    SkyGoTo at(SkyGoToPhase phase) => SkyGoTo(name: 'M31', raHours: 0.73, decDeg: 41.4, raJ2000Hours: 0.71, decJ2000Deg: 41.27, phase: phase);
    shell.read(planetariumSelectionProvider.notifier).set(pick);
    final goTo = shell.read(skyGoToProvider.notifier)..state = at(SkyGoToPhase.going);
    shell.read(planFramingProvider.notifier).set(const PlanFraming(on: true, raDeg: 10.7, decDeg: 41.3));
    shell.read(skyPageCardProvider.notifier).set('frame');
    await settle(tester);
    expect(find.byKey(const Key('simple-sky-goto-going')), findsOneWidget);
    // Not an old question: framing puts that away.
    shell.read(planFramingProvider.notifier).set(PlanFraming.none);
    goTo.state = at(SkyGoToPhase.asking);
    await settle(tester);
    shell.read(planFramingProvider.notifier).set(const PlanFraming(on: true, raDeg: 10.7, decDeg: 41.3));
    await settle(tester);
    expect(shell.read(skyGoToProvider), isNull);
    expect(find.byKey(const Key('simple-sky-goto-ask')), findsNothing);
    await closeLook(tester, shell);
  });
}
