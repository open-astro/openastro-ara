import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart' show Key, Offset, Rect, Size;
import 'package:openastroara/features/feature_list.dart';

import 'fake_rig.dart';
import 'looks.dart';
import 'old_readings_rig.dart';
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

Matcher _contains(Rect part) => predicate<Rect>((all) => all.expandToInclude(part) == all, 'contains $part');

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

  for (final (look, size) in [
    (Look.simple, null),
    (Look.phone, null),
    (Look.phone, const Size(844, 390)),
    (Look.phone, const Size(320, 568)),
  ]) {
    final name = size == null ? look.title : '${look.title}, ${size.width.toInt()} wide';
    for (final (how, down) in howOld) {
      testWidgets('$name: $how a tap on the guide picture picks no star, and it is the LAST', (tester) async {
        final rig = FakeRig(_looping(picked: false));
        final link = RigLink();
        final c = await showLook(tester, look, rig, size: size, socket: link.call);
        final sideways = size != null && size.width > size.height;
        await follow(
          tester,
          look,
          Way([
            'section:preview',
            '#simple-settings',
            '#simple-preview-camera-guide',
            if (look == Look.phone && !sideways) '#simple-settings',
          ], shows: '#simple-focus-frame'),
        );
        expect(find.byKey(frame), findsOneWidget);
        final middle = tester.getCenter(find.byKey(frame));
        expect(find.text('LAST'), findsNothing);
        if (down) {
          await dropLink(tester, link);
        } else {
          rig.silent.add('$_guider/live');
          for (var s = 0; s < 6; s++) {
            await tester.pump(const Duration(seconds: 1));
          }
          await settle(tester);
        }
        expect(find.text('Tap a star to guide on it'), findsNothing);
        // At the foot: the strip at the top lies over the picture's corner.
        final hint = find.byKey(const Key('simple-guide-star-hint'));
        expect(find.descendant(of: hint, matching: find.text('LAST')), findsOneWidget);
        expect(Offset.zero & tester.view.physicalSize, _contains(tester.getRect(hint)));
        expect(find.text(down ? 'Rig not connected' : 'Could not reach the guider. Check the connection and try again.'), findsWidgets);
        expectHintInView(tester, 'simple-guide-star-hint');
        await tester.tapAt(middle);
        await settle(tester);
        expect(rig.told.where((p) => p.startsWith('$_guider/live/')), isEmpty);
        // Once the settings are closed a tap hides the controls, but not that the
        // picture is old.
        if (find.byKey(const Key('simple-show-controls')).evaluate().isEmpty) {
          await tester.tapAt(middle);
          await settle(tester);
        }
        // Without the link the Connect card can lie in the way of it.
        if (!down) expect(find.byKey(const Key('simple-show-controls')), findsOneWidget);
        expect(find.descendant(of: hint, matching: find.text('LAST')), findsOneWidget);
        expect(Offset.zero & tester.view.physicalSize, _contains(tester.getRect(hint)));
        expect(stopInReach(), isTrue);
        await closeLook(tester, c);
      });
    }
  }
}
