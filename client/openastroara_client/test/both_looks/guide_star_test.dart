import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart' show Key;
import 'package:openastroara/features/feature_list.dart';

import 'fake_rig.dart';
import 'looks.dart';
import 'way_in.dart';

const _guider = '/api/v1/equipment/guider';

/// A rig whose guide camera loops, with a star picked at the middle of its
/// picture or none.
Map<String, Object?> _looping({required bool picked}) => {
  _guider: {
    'device_id': 'd',
    'state': 'connected',
    'name': 'OpenAstro Guider',
    'runtime': {'state': picked ? 'star_selected' : 'looping'},
  },
  '$_guider/live': {
    'connected': true,
    'app_state': picked ? 'Selected' : 'Looping',
    'frame_width': 640,
    'frame_height': 480,
    'search_region': 15,
    if (picked) ...{'lock_x': 320.0, 'lock_y': 240.0},
    'has_frame': true,
  },
  '$_guider/live/frame': onePixel,
};

void main() {
  setUpAll(prepareLooks);

  const frame = Key('simple-focus-frame');

  for (final look in [Look.simple, Look.phone]) {
    testWidgets('${look.title}: a tap on the guide picture picks the star, a tap on it clears it', (tester) async {
      for (final (picked, hint, path) in [
        (false, 'Tap a star to guide on it', 'select'),
        (true, 'Guide star picked. Tap it again to clear it', 'deselect'),
      ]) {
        final rig = FakeRig(_looping(picked: picked));
        final c = await showLook(tester, look, rig);
        expect(
          await follow(
            tester,
            look,
            Way([
              'section:preview',
              '#simple-settings',
              '#simple-preview-camera-guide',
              // A phone's panel lies over the picture.
              if (look == Look.phone) '#simple-settings',
            ], shows: '#simple-focus-frame'),
          ),
          isNull,
        );
        expect(find.text(hint), findsOneWidget);
        expectHintInView(tester, 'simple-guide-star-hint');
        await tester.tapAt(tester.getCenter(find.byKey(frame)));
        await settle(tester);
        expect(rig.told.where((p) => p.startsWith('$_guider/live/')), ['$_guider/live/$path']);
        await closeLook(tester, c);
      }
    });
  }
}
