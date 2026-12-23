import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:openastroara/features/feature_list.dart';
import 'package:openastroara/screens/simple/simple_preview_panel.dart' show simpleInfoShownProvider;
import 'package:openastroara/screens/simple/simple_shell.dart';
import 'package:openastroara/screens/simple/simple_status_card.dart';
import 'package:openastroara/state/simple_messages_state.dart';
import 'package:openastroara/state/simple_preflight_state.dart';
import 'package:openastroara/state/sky_atlas/plan_framing_state.dart';
import 'package:openastroara/state/sky_atlas/planetarium_selection_state.dart';
import 'package:openastroara/state/sky_atlas/sky_goto_state.dart';
import 'package:openastroara/state/sky_atlas/sky_page_state.dart';
import 'package:openastroara/widgets/emergency_stop_button.dart';

import 'fake_rig.dart';
import 'looks.dart';
import 'way_in.dart';

/// The Sky Map on a phone held sideways: the page runs under the app's banner
/// and bar, so the app tells it where they are; every card stands in the corner
/// beside the bar, one at a time.

const _sideways = [Size(667, 375), Size(800, 360), Size(844, 390), Size(956, 440)];

/// Where the fake rig's mount points.
const _here = PlanetariumSelection(
  name: 'Crab Nebula', kind: 'Nebula', raHours: 5.5, decDeg: 22, raJ2000Hours: 5.47, decJ2000Deg: 21.98,
  altDeg: 37, maxAltDeg: 71, designations: ['NAME Crab Nebula', 'M 1']);
const _far = PlanetariumSelection(
  name: 'Polaris', kind: 'Star', raHours: 3, decDeg: 89.3, raJ2000Hours: 2.53, decJ2000Deg: 89.26,
  altDeg: 41, maxAltDeg: 41.7);

SkyGoTo _to(PlanetariumSelection sel, SkyGoToPhase phase, {bool plan = false}) =>
    SkyGoTo(name: sel.name, raHours: sel.raHours, decDeg: sel.decDeg, phase: phase, planRuns: plan);

/// The column of the page's own buttons, with the gap beside it.
const _column = 68.0;

Map<String, Object?> _told(ProviderContainer c) =>
    c.read(skyPageProvider.notifier).told('cover') ?? const {};

/// The Sky Map on [size], with a notch at each side where there is one.
Future<ProviderContainer> _sky(WidgetTester tester, Size size, {double text = 1, RigLink? link}) async {
  tester.platformDispatcher.textScaleFactorTestValue = text;
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
  final rig = FakeRig();
  // At a large text size the guiding strip, not of this test, is too low for its two lines.
  if (text > 1) rig.answers['/api/v1/equipment/guider'] = {'state': 'connected', 'runtime': {'state': 'idle'}};
  final c = await showLook(tester, Look.phone, rig, size: size, socket: (link ?? RigLink()).call);
  if (size.width > 700) tester.view.padding = const FakeViewPadding(left: 47, right: 47, bottom: 21);
  await settle(tester);
  await follow(tester, Look.phone, const Way(['#simple-sky'], shows: '#sky'));
  await settle(tester);
  return c;
}

Future<void> _pick(WidgetTester tester, ProviderContainer c, PlanetariumSelection? sel) async {
  c.read(planetariumSelectionProvider.notifier).set(sel);
  await settle(tester);
  await settle(tester);
}

/// The panel that holds [inside].
Rect _card(WidgetTester tester, String inside) =>
    tester.getRect(find.ancestor(of: find.byKey(Key(inside)), matching: find.byType(SimplePanel)).first);

void main() {
  setUpAll(prepareLooks);

  for (final size in _sideways) {
    final at = '${size.width.toInt()}x${size.height.toInt()}';
    testWidgets('sideways ($at) the sky page hears where the banner, the bar and the notch are', (tester) async {
      final c = await _sky(tester, size);
      final told = _told(c);
      final notch = size.width > 700 ? 47.0 : 0.0;
      expect(told['left'], greaterThanOrEqualTo(notch));
      final banner = tester.getRect(find.byKey(const Key('simple-bell')));
      expect(told['top'], greaterThan(banner.bottom));
      final stop = tester.getRect(find.byType(EmergencyStopButton));
      expect(size.width - (told['right']! as double), lessThan(stop.left));
      expect(told['foot'], size.width > 700 ? 21 : lessThan(20));
      expect((told['pick'], told['held']), (0, false));
      // The messages stand beside the page's buttons.
      c.read(simpleMessagesProvider.notifier).show(SimpleMessageKind.warning, 'The mount did not answer.');
      await settle(tester);
      final card = tester.getRect(find.byType(SimpleStatusCard));
      expect(card.left, greaterThanOrEqualTo((told['left']! as double) + _column));
      await closeLook(tester, c);
    });

    testWidgets("sideways ($at) the picked object's card stands beside the bar and says how big it is", (tester) async {
      final c = await _sky(tester, size);
      await _pick(tester, c, _here);
      final told = _told(c), card = _card(tester, 'simple-sky-image-this');
      expect(card.right, closeTo(size.width - (told['right']! as double), 0.5));
      expect(card.bottom, closeTo(size.height - (told['foot']! as double), 8.5));
      expect(card.top, greaterThanOrEqualTo(told['top']! as double));
      expect(card.left, greaterThanOrEqualTo((told['left']! as double) + _column));
      expect(told['pick'], closeTo(card.width, 0.5));
      expect(told['pickHigh'], closeTo(card.height, 1));
      expect(card.overlaps(tester.getRect(find.byType(EmergencyStopButton))), isFalse);
      expect(find.text('M 1'), findsOneWidget);
      for (final b in ['simple-sky-goto', 'simple-sky-image-this']) {
        expect(tester.getSize(find.byKey(Key(b))).height, greaterThanOrEqualTo(44));
      }
      expect(tester.getRect(find.byType(SimpleStatusCard)).overlaps(card), isFalse);
      await closeLook(tester, c);
    });
  }

  testWidgets('upright and on a computer the sky page hears only what it did before', (tester) async {
    for (final (look, size) in [(Look.phone, const Size(390, 844)), (Look.simple, const Size(1280, 800))]) {
      final c = await showLook(tester, look, FakeRig(), size: size);
      await follow(tester, look, const Way(['#simple-sky'], shows: '#sky'));
      await _pick(tester, c, _here);
      expect(_told(c).keys.toSet(), {'type', 'px', 'foot', 'behind'}, reason: '$size');
      await closeLook(tester, c);
    }
  });

  testWidgets("sideways a Go to holds the page's cards until the mount is there", (tester) async {
    final c = await _sky(tester, const Size(844, 390));
    await _pick(tester, c, _far);
    final goTo = c.read(skyGoToProvider.notifier);
    for (final phase in [SkyGoToPhase.asking, SkyGoToPhase.going]) {
      goTo.state = _to(_far, phase);
      await settle(tester);
      expect(_told(c)['held'], isTrue, reason: '$phase');
    }
    expect(find.byKey(const Key('simple-sky-goto-stop')).hitTestable(), findsOneWidget);
    goTo.state = null;
    await settle(tester);
    expect(_told(c)['held'], isFalse);
    // The mount is nowhere near: it was stopped, or it gave up.
    expect(find.byKey(const Key('simple-sky-goto-there')), findsNothing);
    expect(find.byKey(const Key('simple-sky-goto')), findsOneWidget);
    await closeLook(tester, c);
  });

  testWidgets('sideways the card says that the mount is there, and opens Preview without a photo', (tester) async {
    final c = await _sky(tester, const Size(844, 390));
    await _pick(tester, c, _here);
    final goTo = c.read(skyGoToProvider.notifier);
    goTo.state = _to(_here, SkyGoToPhase.going);
    await settle(tester);
    goTo.state = null;
    await settle(tester);
    expect(find.byKey(const Key('simple-sky-goto-there')), findsOneWidget);
    expect(find.text('There, and tracking'), findsOneWidget);
    expect(find.text('Mount says 0.0′ off'), findsOneWidget);
    await tester.tap(find.byKey(const Key('simple-sky-take-frame')));
    await settle(tester);
    expect(c.read(simpleShowingProvider), SimpleModeScreen.preview);
    expect(find.byKey(const Key('simple-sky-goto-there')), findsNothing);
    await closeLook(tester, c);
  });

  testWidgets('sideways another object is not said to be reached', (tester) async {
    final c = await _sky(tester, const Size(844, 390));
    await _pick(tester, c, _here);
    final goTo = c.read(skyGoToProvider.notifier);
    goTo.state = _to(_here, SkyGoToPhase.going);
    await settle(tester);
    goTo.state = null;
    await settle(tester);
    expect(find.byKey(const Key('simple-sky-goto-there')), findsOneWidget, reason: 'precondition');
    await _pick(tester, c, _far);
    expect(find.byKey(const Key('simple-sky-goto-there')), findsNothing);
    await _pick(tester, c, _here);
    expect(find.byKey(const Key('simple-sky-goto-there')), findsNothing, reason: 'the mount may have moved since');
    await closeLook(tester, c);
  });

  for (final text in [1.0, 2.0]) {
    testWidgets('sideways at text size $text the warning that a plan is running is in sight before the move', (tester) async {
      final c = await _sky(tester, const Size(667, 375), text: text);
      await _pick(tester, c, _far);
      c.read(skyGoToProvider.notifier).state = _to(_far, SkyGoToPhase.asking, plan: true);
      await settle(tester);
      final plan = tester.getRect(find.byKey(const Key('simple-sky-goto-plan')));
      final move = tester.getRect(find.byKey(const Key('simple-sky-goto-move')));
      expect(find.byKey(const Key('simple-sky-goto-plan')).hitTestable(), findsOneWidget);
      expect(plan.top + 44, lessThan(move.top), reason: 'its first line is over the buttons');
      expect(move.bottom, lessThan(375));
      expect(find.byKey(const Key('simple-sky-goto-cancel')).hitTestable(), findsOneWidget);
      await closeLook(tester, c);
    });
  }

  testWidgets("sideways Info gives its corner to the picked object and to the page's own card", (tester) async {
    final c = await _sky(tester, const Size(844, 390));
    c.read(simpleInfoShownProvider.notifier).toggle();
    await settle(tester);
    final info = find.byKey(const Key('simple-solve-panel'));
    expect(info, findsOneWidget);
    expect(_told(c)['filled'], closeTo(tester.getRect(info).width, 24), reason: 'the page keeps its line clear of it');
    c.read(skyPageCardProvider.notifier).set('layers');
    await settle(tester);
    expect(info, findsNothing);
    c.read(skyPageCardProvider.notifier).set(null);
    await _pick(tester, c, _here);
    expect(info, findsNothing);
    await _pick(tester, c, null);
    expect(info, findsOneWidget, reason: 'it comes back');
    await closeLook(tester, c);
  });

  testWidgets("sideways the offer to reconnect the rig is clear of the page's buttons", (tester) async {
    final link = RigLink();
    final c = await _sky(tester, const Size(844, 390), link: link);
    link.drop();
    await settle(tester);
    final card = find.byKey(const Key('simple-rig-card'));
    expect(tester.getRect(card).left, greaterThanOrEqualTo((_told(c)['left']! as double) + _column));
    expect(_told(c)['filled'], isPositive);
    c.read(skyPageCardProvider.notifier).set('time');
    await settle(tester);
    expect(card, findsNothing);
    await closeLook(tester, c);
  });
}
