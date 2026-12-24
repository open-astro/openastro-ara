import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openastroara/screens/simple/companion_portrait_shell.dart';

import 'fake_rig.dart';
import 'looks.dart';
import 'way_in.dart';

/// Who turns: a phone and a tablet do, a computer never does.
void main() {
  setUpAll(prepareLooks);

  void expectSideways(bool sideways, String at) {
    expect(find.byType(CompanionSideBar), sideways ? findsOneWidget : findsNothing, reason: at);
    expect(find.byType(CompanionDeck), sideways ? findsNothing : findsOneWidget, reason: at);
  }

  for (final platform in const [TargetPlatform.macOS, TargetPlatform.windows, TargetPlatform.linux]) {
    testWidgets('a computer (${platform.name}) keeps the sideways layout in a window higher than wide', (tester) async {
      final shell = await showLook(
        tester, Look.simple, FakeRig(), size: const Size(1200, 1920), platform: platform);
      expectSideways(true, 'high');
      tester.view.physicalSize = const Size(1470, 890);
      await settle(tester);
      expectSideways(true, 'wide');
      await closeLook(tester, shell);
    });
  }

  for (final platform in const [TargetPlatform.iOS, TargetPlatform.android]) {
    testWidgets('a tablet (${platform.name}) has the upright layout while it is held upright', (tester) async {
      final shell = await showLook(
        tester, Look.simple, FakeRig(), size: const Size(1180, 820), platform: platform);
      expectSideways(true, 'held sideways');
      tester.view.physicalSize = const Size(820, 1180);
      await settle(tester);
      expectSideways(false, 'turned upright');
      tester.view.physicalSize = const Size(1180, 820);
      await settle(tester);
      expectSideways(true, 'turned back');
      await closeLook(tester, shell);
    });
  }

  // Sideways a line hidden behind the panel is measured with no room at all.
  testWidgets('a phone turned upright with Polar align open has room for it from the first frame', (tester) async {
    final link = RigLink();
    final shell = await showLook(
      tester, Look.phone,
      FakeRig({
        '/api/v1/equipment/polaralign/status': {'state': 'idle'},
        '/api/v1/equipment/polaralign/frame.jpg': onePixel,
      }),
      size: const Size(667, 375), socket: link.call);
    await settle(tester);
    await tapInPhoneMenu(tester, 'companion-section-polarAlign');
    link.send('polar_align.started', {'state': 'seeding', 'stage': 'align', 'camera': 'guide'});
    await settle(tester);
    link
      ..send('polar_align.frame_complete', {'frame_id': 'live-0', 'solved': true})
      ..send('polar_align.progress', {
        'iteration': 0,
        'total_error_arcmin': 129.2,
        'altitude_error_arcmin': 127.4,
        'azimuth_error_arcmin': 21.4,
        'live_samples': 3,
      });
    await settle(tester);
    tester.view.physicalSize = const Size(375, 667);
    await tester.pump();
    expect(tester.takeException(), isNull);
    final first = tester.getRect(find.byKey(const Key('phone-sheet')));
    await settle(tester);
    expect(first.top, tester.getRect(find.byKey(const Key('phone-sheet'))).top);
    await closeLook(tester, shell);
  });
}
