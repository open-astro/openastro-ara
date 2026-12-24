import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openastroara/screens/simple/companion_portrait_shell.dart';

import 'fake_rig.dart';
import 'looks.dart';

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
}
