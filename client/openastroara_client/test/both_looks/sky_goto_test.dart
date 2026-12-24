import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:openastroara/features/feature_list.dart';
import 'package:openastroara/state/sky_atlas/planetarium_selection_state.dart';

import 'fake_rig.dart';
import 'looks.dart';
import 'way_in.dart';

/// Up all night at the fake rig's 41° north, whatever the hour the test runs.
const _polaris = PlanetariumSelection(
  name: 'Polaris',
  kind: 'Star',
  raHours: 3.0,
  decDeg: 89.3,
  raJ2000Hours: 2.53,
  decJ2000Deg: 89.26,
  altDeg: 41,
  maxAltDeg: 41.7,
);

const _slew = '/api/v1/equipment/telescope/slew';

/// [key] is on screen whole, above a phone's deck of buttons, and big enough
/// for a finger.
void _inReach(WidgetTester tester, String key) {
  final at = tester.getRect(find.byKey(Key(key)));
  final screen =
      Offset.zero & tester.view.physicalSize / tester.view.devicePixelRatio;
  expect(
    screen.contains(at.topLeft) &&
        screen.contains(at.bottomRight - const Offset(1, 1)),
    isTrue,
    reason: '$key off screen: $at',
  );
  expect(at.height, greaterThanOrEqualTo(44), reason: '$key too small to tap');
  final deck = find.byKey(const Key('companion-deck'));
  if (deck.evaluate().isNotEmpty) {
    expect(
      at.bottom,
      lessThanOrEqualTo(tester.getRect(deck).top),
      reason: '$key under the deck',
    );
  }
}

Future<void> _tap(WidgetTester tester, String key) async {
  final at = find.byKey(Key(key));
  await tester.ensureVisible(at);
  await tester.pump();
  _inReach(tester, key);
  await tester.tap(at);
  await settle(tester);
}

void main() {
  setUpAll(prepareLooks);

  for (final look in [Look.simple, Look.phone]) {
    testWidgets(
      '${look.title}: Go to on the picked object asks once, then moves the mount',
      (tester) async {
        final rig = FakeRig();
        final c = await showLook(tester, look, rig);
        expect(
          await follow(tester, look, const Way(['#simple-sky'], shows: '#sky')),
          isNull,
        );
        c.read(planetariumSelectionProvider.notifier).set(_polaris);
        await settle(tester);

        await _tap(tester, 'simple-sky-goto');
        // The plan check waits at most a few seconds for the rig to say.
        await tester.pump(const Duration(seconds: 4));
        await settle(tester);
        final question = find.text(
          // Sideways the card that asks is Polaris's own, too.
          'Move the mount?',
        );
        expect(question, findsOneWidget);
        expect(
          rig.sent.containsKey(_slew),
          isFalse,
          reason: 'the question moves nothing',
        );

        await _tap(tester, 'simple-sky-goto-cancel');
        expect(question, findsNothing);
        expect(
          rig.sent.containsKey(_slew),
          isFalse,
          reason: 'Cancel moves nothing',
        );

        await _tap(tester, 'simple-sky-goto');
        await tester.pump(const Duration(seconds: 4));
        await settle(tester);
        await _tap(tester, 'simple-sky-goto-move');
        final sent = rig.sent[_slew]! as Map;
        expect(sent['right_ascension_hours'], 3.0);
        expect(sent['declination_degrees'], 89.3);
        expect(find.text('Going to Polaris'), findsOneWidget);
        expect(stopInReach(), isTrue);
        _inReach(tester, 'simple-sky-goto-stop');
        await closeLook(tester, c);
      },
    );
  }
}
