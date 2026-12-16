import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:openastroara/features/feature_list.dart';
import 'package:openastroara/state/imaging/exposure_state.dart';

import 'fake_rig.dart';
import 'looks.dart';
import 'way_in.dart';

const _camera = '/api/v1/equipment/camera';

Map<String, Object?> _cameraWith(Map<String, Object?> caps) {
  final camera = rigAnswers()[_camera]! as Map<String, Object?>;
  return {
    _camera: {
      ...camera,
      'capabilities': {...camera['capabilities']! as Map<String, Object?>, ...caps},
    },
  };
}

void main() {
  setUpAll(prepareLooks);

  for (final look in [Look.simple, Look.phone]) {
    testWidgets('${look.title}: a test frame is taken with the offset and binning set here', (tester) async {
      final rig = FakeRig();
      final c = await showLook(tester, look, rig);
      expect(
        await follow(tester, look, const Way(['section:preview', '#simple-settings', '#simple-offset-binning'], shows: '#simple-offset')),
        isNull,
      );
      await tester.enterText(find.byKey(const Key('simple-offset')), '35');
      await tester.pump();
      final two = find.byKey(const Key('simple-binning-2'));
      await tester.ensureVisible(two);
      await tester.pump();
      await tester.tap(two);
      await tester.pump();
      // The folded row still says what the next frame is taken with.
      expect(find.text('35 · 2×2'), findsOneWidget);
      final single = find.text('Single');
      await tester.ensureVisible(single);
      await tester.pump();
      await tester.tap(single);
      await tester.pump();
      await tester.tap(find.byKey(const Key('simple-shutter')).hitTestable().first);
      await settle(tester);
      final sent = rig.sent.entries.singleWhere((e) => e.key.startsWith('$_camera/')).value! as Map;
      expect((sent['camera_offset'], sent['bin_x'], sent['bin_y']), (35, 2, 2), reason: '$sent');
      await closeLook(tester, c);
    });
  }

  testWidgets('a camera without offset and binning has no row for them, and one with less binning takes what it can', (tester) async {
    final none = await showLook(tester, Look.simple, FakeRig(_cameraWith({'max_offset': 0, 'max_bin_x': 1, 'max_bin_y': 1})));
    expect(await follow(tester, Look.simple, const Way(['section:preview', '#simple-settings'], shows: '#simple-exposure')), isNull);
    expect(find.byKey(const Key('simple-offset-binning')), findsNothing);
    await closeLook(tester, none);

    final c = await showLook(tester, Look.simple, FakeRig(_cameraWith({'max_bin_x': 2, 'max_bin_y': 2})));
    c.read(exposureControllerProvider.notifier).setBin(4);
    expect(await follow(tester, Look.simple, const Way(['section:preview', '#simple-settings'], shows: '#simple-exposure')), isNull);
    expect(c.read(exposureControllerProvider).bin, 2);
    await closeLook(tester, c);
  });
}
