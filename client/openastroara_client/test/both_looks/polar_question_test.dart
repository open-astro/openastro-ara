import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:openastroara/features/feature_list.dart';
import 'package:openastroara/state/simple_preflight_state.dart';
import 'package:openastroara/state/sky_atlas/planetarium_selection_state.dart';

import 'fake_rig.dart';
import 'looks.dart';
import 'way_in.dart';

const _detail =
    'On a mount you set up tonight, pointing and long frames suffer without '
    'it. If the mount is already aligned, on a permanent pier, just start.';

/// M 42, high in the sky: a target the shutter starts at once.
const _m42 = PlanetariumSelection(
  name: 'M 42',
  kind: 'Neb',
  raHours: 5.59,
  decDeg: -5.39,
  raJ2000Hours: 5.59,
  decJ2000Deg: -5.39,
  altDeg: 40,
  maxAltDeg: 45,
);

/// The pill's answer [label], a button.
Finder _button(String label) => find
    .ancestor(
      of: find.text(label),
      matching: find.byWidgetPredicate((w) => w is ButtonStyleButton),
    )
    .last;

/// What Standard asks on Run, Simple asks on its Plan shutter (ADR 0027):
/// polar alignment not done tonight, start anyway, align first or cancel.
void main() {
  setUpAll(prepareLooks);

  for (final look in [Look.simple, Look.phone]) {
    testWidgets(
      '${look.title}: the Plan shutter asks before an unaligned start, and each answer does what it says',
      (tester) async {
        final rig = FakeRig();
        final container = await showLook(tester, look, rig);
        expect(
          await follow(
            tester,
            look,
            const Way(['section:plan'], shows: '#simple-run-pick-in-sky'),
          ),
          isNull,
        );
        container.read(planetariumSelectionProvider.notifier).set(_m42);
        await settle(tester);
        bool started() =>
            rig.told.any((p) => p.startsWith('/api/v1/sequences'));

        Future<void> shutter() async {
          await tester.tap(find.byKey(const Key('simple-shutter')));
          await settle(tester);
          expect(
            find.textContaining(_detail, findRichText: true),
            findsOneWidget,
          );
          // Every answer is a touch target.
          for (final answer in [
            'Cancel',
            'Polar align first',
            'Start anyway',
          ]) {
            final at = _button(answer);
            expect(tester.getSize(at).height, greaterThanOrEqualTo(44));
            final r = tester.getRect(at);
            expect(r.right, lessThanOrEqualTo(look.size.width));
            expect(r.bottom, lessThanOrEqualTo(look.size.height));
          }
        }

        Future<void> answer(String label) async {
          await tester.tap(_button(label));
          await settle(tester);
          expect(
            find.textContaining(_detail, findRichText: true),
            findsNothing,
          );
        }

        await shutter();
        await answer('Cancel');
        expect(started(), isFalse, reason: 'Cancel starts nothing');

        await shutter();
        await answer('Polar align first');
        expect(started(), isFalse);
        expect(
          container.read(simpleShowingProvider),
          SimpleModeScreen.polarAlign,
        );

        expect(
          await follow(
            tester,
            look,
            const Way(['section:plan'], shows: '#simple-run-find'),
          ),
          isNull,
        );
        await shutter();
        await answer('Start anyway');
        expect(started(), isTrue, reason: 'it suggests, never blocks');
        await closeLook(tester, container);
      },
    );

    // Upright a question closes the sheet it was asked from.
    testWidgets(
      "${look.title}: Start on Plan's sheet starts the plan once the question is answered with Start anyway",
      (tester) async {
        final rig = FakeRig();
        final container = await showLook(tester, look, rig);
        expect(
          await follow(
            tester,
            look,
            const Way(['section:plan'], shows: '#simple-run-pick-in-sky'),
          ),
          isNull,
        );
        container.read(planetariumSelectionProvider.notifier).set(_m42);
        await settle(tester);
        final start = find.byKey(const Key('simple-run-start'));
        await tester.ensureVisible(start);
        await tester.pump();
        await tester.tap(start);
        await settle(tester);
        expect(
          rig.told.where((p) => p.startsWith('/api/v1/sequences')),
          isEmpty,
          reason: 'it asks first',
        );
        await tester.tap(_button('Start anyway'));
        await settle(tester);
        expect(rig.told, contains('/api/v1/sequences'));
        await closeLook(tester, container);
      },
    );
  }
}
