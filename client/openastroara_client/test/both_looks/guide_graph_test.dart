import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:openastroara/features/feature_list.dart';
import 'package:openastroara/state/guider/guide_graph_settings.dart';
import 'package:openastroara/state/guider/guide_step_state.dart';

import 'fake_rig.dart';
import 'looks.dart';
import 'way_in.dart';

/// Simple's bigger guiding graph drives the graph state Standard's Live tab
/// draws from: one graph, one set of settings, two looks (ADR 0027).
void main() {
  setUpAll(prepareLooks);

  Future<void> press(WidgetTester tester, String key) async {
    final at = find.byKey(Key(key));
    await tester.ensureVisible(at);
    await tester.pump();
    expect(
      tester.getSize(at).height,
      greaterThanOrEqualTo(44),
      reason: '$key is a touch target',
    );
    await tester.tap(at);
    await settle(tester);
  }

  for (final look in [Look.simple, Look.phone]) {
    testWidgets(
      '${look.title}: the Guider strip opens the graph with Standard\'s controls on Standard\'s state',
      (tester) async {
        final container = await showLook(tester, look, FakeRig());
        final now = DateTime.now();
        for (var i = 0; i < 120; i++) {
          container
              .read(guideStepsProvider.notifier)
              .add(
                GuideStep(
                  at: now.add(Duration(seconds: i)),
                  raPx: 0.3,
                  decPx: -0.2,
                  raArcsec: 0.4,
                  decArcsec: -0.3,
                  pixelScaleArcsec: 1.3,
                ),
              );
        }
        await settle(tester);
        expect(
          await follow(
            tester,
            look,
            const Way(['#simple-guide-bar'], shows: '#simple-guide-graph'),
          ),
          isNull,
        );
        // Sideways the three RMS numbers stand together, under one name.
        expect(find.text(look == Look.phone ? 'RMS RA' : 'RMS'), findsOneWidget);
        expect(find.text('Peak Dec'), findsOneWidget);
        // Inside the screen, above the phone's deck.
        final panel = tester.getRect(
          find.byKey(const Key('simple-guide-graph-panel')),
        );
        expect(panel.left, greaterThanOrEqualTo(0));
        expect(panel.right, lessThanOrEqualTo(look.size.width));
        expect(panel.top, greaterThanOrEqualTo(0));
        final deck = find.byKey(const Key('companion-deck'));
        if (deck.evaluate().isNotEmpty) {
          expect(panel.bottom, lessThanOrEqualTo(tester.getRect(deck).top));
        }

        GuideGraphSettings settings() =>
            container.read(guideGraphSettingsProvider);
        await press(tester, 'simple-guide-graph-frames-50');
        expect(settings().xRange, 50);
        await press(tester, 'simple-guide-graph-height-2');
        expect(settings().yHalfRange, 2);
        await press(tester, 'simple-guide-graph-height-auto');
        expect(settings().yHalfRange, isNull);
        await press(tester, 'simple-guide-graph-units-px');
        expect(settings().unit, GuideGraphUnit.px);
        await press(tester, 'simple-guide-graph-corrections-off');
        expect(settings().showCorrections, isFalse);
        expect(find.text('50 of 120 frames'), findsWidgets);
        await press(tester, 'simple-guide-graph-clear');
        expect(container.read(guideStepsProvider), isEmpty);
        await press(tester, 'simple-guide-graph-close');
        expect(find.byKey(const Key('simple-guide-graph')), findsNothing);
        await closeLook(tester, container);
      },
    );
  }
}
