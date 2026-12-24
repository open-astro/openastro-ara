import 'package:flutter_test/flutter_test.dart';
import 'package:openastroara/features/feature_list.dart';
import 'package:openastroara/widgets/library/frame_thumbnail.dart';

import 'fake_rig.dart';
import 'looks.dart';
import 'way_in.dart';

/// A guided light's info says how guiding held during it, the same in each look.
void main() {
  setUpAll(prepareLooks);

  for (final look in [Look.simple, Look.phone, Look.full]) {
    testWidgets(
      "${look.title}: a frame's info reads its guiding and why its stars are stretched",
      (tester) async {
        final rig = FakeRig({
          '/api/v1/frames/frame': {
            'id': 'frame',
            'frame_type': 'light',
            'width': 6248,
            'height': 4176,
            'tags': <Object?>[],
            'guiding': {
              'ra_rms_arcsec': 2.1,
              'dec_rms_arcsec': 0.4,
              'total_rms_arcsec': 2.14,
              'peak_arcsec': 4.0,
              'elongation_angle_deg': 3.0,
              'elongation_axis': 'ra',
              'rms_high': true,
              'elongation_high': false,
              'night_median_rms_arcsec': 0.8,
            },
          },
        });
        final c = await showLook(tester, look, rig);
        expect(
          await follow(
            tester,
            look,
            Way([
              look == Look.full ? 'Image Library' : '#simple-library',
            ], shows: 'tip:Session actions'),
          ),
          isNull,
        );
        await tester.tap(find.byType(FrameThumbnail).first);
        await settle(tester);
        final stretch = find.text(
          'Stars stretched along RA: RA guiding 2.10″ during this frame',
        );
        await tester.ensureVisible(stretch);
        await settle(tester);
        expect(stretch, findsOneWidget);
        expect(
          find.text('Guiding 2.14″ (RA 2.10″, Dec 0.40″), peak 4.00″'),
          findsOneWidget,
        );
        expect(
          find.text('Guiding far worse than tonight\'s usual 0.80″'),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
        await closeLook(tester, c);
      },
    );
  }
}
