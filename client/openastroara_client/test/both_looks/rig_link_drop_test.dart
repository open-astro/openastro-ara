import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:openastroara/screens/app_shell.dart';
import 'package:openastroara/screens/launch_profile_screen.dart';
import 'package:openastroara/state/launch_gate_state.dart';

import 'fake_rig.dart';
import 'looks.dart';

/// Gap 1 of ADR 0027: when the rig link drops, Standard stays on the page the
/// person was on, under the same Connect to your rig card Simple shows.
void main() {
  setUpAll(prepareLooks);

  final card = find.byKey(const Key('simple-rig-card'));

  testWidgets(
    'Standard keeps its page under the Connect card while the link is down, and the card goes when it is back',
    (tester) async {
      final link = RigLink();
      final shell = await showLook(
        tester,
        Look.full,
        FakeRig(),
        launch: true,
        socket: link.call,
      );
      shell.read(profileGatePassedProvider.notifier).pass();
      await settle(tester);
      final page = tester.state(find.byType(AppShell));
      expect(card, findsNothing);

      link.drop();
      await settle(tester);
      // Long after the 15 s that used to send Standard to the profiles (#1570).
      await tester.pump(const Duration(minutes: 2));
      await settle(tester);
      expect(find.byType(LaunchProfileScreen), findsNothing);
      expect(card, findsOneWidget);
      expect(find.text('Connect to your rig'), findsOneWidget);
      expect(
        find.byKey(const Key('simple-rig-card-reconnect')),
        findsOneWidget,
      );
      // The very same page, state and all, under the card.
      expect(tester.state(find.byType(AppShell)), same(page));

      link.comeBack();
      await tester.pump(const Duration(seconds: 15));
      await settle(tester);
      expect(card, findsNothing);
      expect(tester.state(find.byType(AppShell)), same(page));
      await closeLook(tester, shell);
    },
  );

  testWidgets(
    'Standard planning offline shows the card to go online, and × folds it into a bar',
    (tester) async {
      final shell = await showLook(tester, Look.full, FakeRig());
      shell.read(offlineModeProvider.notifier).enter();
      await settle(tester);
      expect(card, findsOneWidget);
      expect(find.text('Go online'), findsOneWidget);

      await tester.tap(find.byKey(const Key('simple-rig-card-close')));
      await settle(tester);
      expect(card, findsNothing);
      expect(find.byKey(const Key('rig-link-cover-bar')), findsOneWidget);

      await tester.tap(find.byKey(const Key('simple-rig-bar-connect')));
      await settle(tester);
      expect(card, findsOneWidget);
      await closeLook(tester, shell);
    },
  );

  test('the card waits for a fresh shell to dial, and leaves a rig that is going down alone', () {
    bool shows({
      bool offline = false,
      bool armed = true,
      bool linkUp = false,
      bool leaving = false,
      bool takenOver = false,
    }) => standardShowsRigCard(
      offline: offline,
      hasServer: true,
      linkUp: linkUp,
      armed: armed,
      leaving: leaving,
      takenOver: takenOver,
    );
    expect(shows(), isTrue);
    expect(shows(linkUp: true), isFalse);
    expect(shows(armed: false), isFalse);
    expect(shows(leaving: true), isFalse);
    expect(shows(takenOver: true), isFalse);
    expect(shows(offline: true, armed: false, linkUp: false), isTrue);
  });
}
