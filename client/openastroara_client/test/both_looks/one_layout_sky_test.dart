import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:openastroara/features/feature_list.dart';
import 'package:openastroara/screens/simple/companion_portrait_shell.dart';
import 'package:openastroara/screens/simple/simple_status_card.dart';
import 'package:openastroara/state/simple_messages_state.dart';
import 'package:openastroara/state/sky_atlas/planetarium_selection_state.dart';
import 'package:openastroara/state/sky_atlas/sky_page_state.dart';
import 'package:openastroara/widgets/emergency_stop_button.dart';

import 'fake_rig.dart';
import 'looks.dart';
import 'way_in.dart';

/// The Sky Map has the phone's two layouts on a tablet and a computer as well:
/// the app tells its page which one, and where its own controls are.

const _object = PlanetariumSelection(
  name: 'Crab Nebula', kind: 'Nebula', raHours: 5.5, decDeg: 22, raJ2000Hours: 5.47, decJ2000Deg: 21.98,
  altDeg: 37, maxAltDeg: 71, designations: ['NAME Crab Nebula', 'M 1']);

Map<String, Object?> _told(ProviderContainer c) =>
    c.read(skyPageProvider.notifier).told('cover') ?? const {};

Future<ProviderContainer> _sky(WidgetTester tester, Size size, {double text = 1, TargetPlatform? platform}) async {
  tester.platformDispatcher.textScaleFactorTestValue = text;
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
  final c = await showLook(tester, Look.simple, FakeRig(), size: size, platform: platform);
  await settle(tester);
  expect(await follow(tester, Look.simple, const Way(['#simple-sky'], shows: '#sky')), isNull);
  await settle(tester);
  return c;
}

void main() {
  setUpAll(prepareLooks);

  for (final (size, text, margin) in const [
    (Size(390, 844), 1.0, 16.0),
    (Size(820, 1180), 1.0, 90.0),
    (Size(1024, 1366), 1.0, 192.0),
    (Size(1100, 1500), 1.0, 230.0),
    (Size(1100, 1500), 1.5, 113.64), // the column grows with the text
  ]) {
    testWidgets('upright ($size, text x$text) the sky page hears where the deck and the column are', (tester) async {
      final c = await _sky(tester, size, text: text);
      final deck = tester.getRect(find.byType(CompanionDeck));
      var told = _told(c);
      expect(told.containsKey('top'), isFalse, reason: 'that is what says sideways');
      expect(size.height - (told['foot']! as double), lessThanOrEqualTo(deck.top - 8), reason: 'a sheet stands on it');
      expect(told['left'], closeTo(margin, 0.01));
      expect(told['right'], told['left']);
      expect(told['behind'], isFalse);

      // What the app says goes over the page's buttons, so they move down.
      for (final m in c.read(simpleMessagesProvider)) {
        c.read(simpleMessagesProvider.notifier).dismiss(m.id);
      }
      await settle(tester);
      final message = c.read(simpleMessagesProvider.notifier).show(
        SimpleMessageKind.error, 'The mount did not answer.');
      await settle(tester);
      await settle(tester);
      told = _told(c);
      final card = tester.getRect(find.byType(SimpleStatusCard));
      expect(88 + (told['px']! as double), greaterThanOrEqualTo(card.bottom));
      c.read(simpleMessagesProvider.notifier).dismiss(message);

      // They leave while a panel of the app is open.
      await openPhoneMenu(tester);
      expect(_told(c)['behind'], isTrue);
      await closeLook(tester, c);
    });
  }

  for (final size in const [Size(844, 390), Size(900, 900), Size(1180, 820), Size(1470, 890)]) {
    testWidgets('sideways ($size) the sky page hears where the banner, the bar and the card are', (tester) async {
      final c = await _sky(tester, size);
      expect(_told(c)['top'], greaterThan(tester.getRect(find.byKey(const Key('simple-bell'))).bottom));
      final stop = tester.getRect(find.byType(EmergencyStopButton));
      expect(size.width - (_told(c)['right']! as double), lessThan(stop.left));
      expect(_told(c)['pick'], 0);
      c.read(planetariumSelectionProvider.notifier).set(_object);
      await settle(tester);
      await settle(tester);
      expect(_told(c)['pick'], 300);
      expect(_told(c)['pickHigh'], greaterThan(100));
      await closeLook(tester, c);
    });
  }

  testWidgets('a tablet turned from tall to wide and back tells the sky page each time', (tester) async {
    final c = await _sky(tester, const Size(820, 1180));
    for (final (size, sideways) in [(const Size(1180, 820), true), (const Size(820, 1180), false)]) {
      tester.view.physicalSize = size * tester.view.devicePixelRatio;
      await settle(tester);
      await settle(tester);
      expect(_told(c).containsKey('top'), sideways, reason: '$size');
    }
    await closeLook(tester, c);
  });
}
