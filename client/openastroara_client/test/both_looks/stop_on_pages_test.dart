import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:openastroara/features/feature_list.dart';
import 'package:openastroara/screens/app_shell.dart';
import 'package:openastroara/screens/settings/settings_shell.dart';
import 'package:openastroara/state/app_shell_state.dart';
import 'package:openastroara/state/settings/settings_nav.dart';
import 'package:openastroara/widgets/emergency_stop_button.dart';

import 'fake_rig.dart';
import 'looks.dart';
import 'way_in.dart';

const _route = '/api/v1/server/emergency-stop';

/// Every page over the main screen, and the phone's Settings menu, whose veil
/// lies over the deck with Stop in it.
const _pages = [
  (Look.simple, 'Image Library', Way(['#simple-library'], shows: 'tip:Session actions')),
  (Look.simple, 'Stats', Way(['section:stats'], shows: 'tip:Back')),
  (Look.simple, 'Sky Album', Way(['section:album'], shows: 'tip:Back')),
  (Look.phone, 'Image Library', Way(['#simple-library'], shows: 'tip:Session actions')),
  (Look.phone, 'Settings', Way(['tip:Settings'], shows: '#simple-menu-nav-Rig')),
  (
    Look.phone,
    'All settings',
    Way(['tip:Settings', '#simple-all-settings'], shows: 'Unattended running'),
  ),
  (Look.full, 'Library', Way(['Image Library'], shows: 'Horsehead')),
  (Look.full, 'Calibration', Way(['Calibration'], shows: 'tip:Back')),
  (Look.full, 'Stats', Way(['Stats'], shows: 'tip:Back')),
  (Look.full, 'Wizard', Way(['Run profile wizard'], shows: 'tip:Close')),
];

Finder _stop() => find.byType(EmergencyStopButton).hitTestable();

/// Held two seconds, the one Stop on screen reaches the rig.
Future<void> _works(WidgetTester tester, FakeRig rig) async {
  expect(_stop(), findsOneWidget);
  final press = await tester.startGesture(tester.getCenter(_stop()));
  await tester.pump();
  await tester.pump(const Duration(seconds: 1));
  expect(rig.told, isNot(contains(_route)));
  await tester.pump(const Duration(milliseconds: 1100));
  await press.up();
  await settle(tester);
  expect(rig.told.where((p) => p == _route), hasLength(1));
}

void main() {
  setUpAll(prepareLooks);

  for (final (look, page, way) in _pages) {
    testWidgets('${look.title}: Emergency Stop on $page', (tester) async {
      final rig = FakeRig();
      final container = await showLook(tester, look, rig);
      expect(await follow(tester, look, way), isNull);
      await _works(tester, rig);
      await closeLook(tester, container);
    });
  }

  testWidgets('Simple: Emergency Stop on the full Settings page', (
    tester,
  ) async {
    final rig = FakeRig();
    final container = await showLook(tester, Look.simple, rig);
    // What a "fix it" link under a failed solve does.
    container
        .read(selectedSettingsPanelProvider.notifier)
        .select('img.autofocus');
    container.read(selectedTabIndexProvider.notifier).select(kOptionsTabIndex);
    await settle(tester);
    expect(find.byType(SettingsShell), findsOneWidget);
    await _works(tester, rig);
    await closeLook(tester, container);
  });

  for (final look in Look.values) {
    testWidgets('${look.title}: the keyboard lifts Emergency Stop', (
      tester,
    ) async {
      final rig = FakeRig();
      final container = await showLook(tester, look, rig);
      final open = look == Look.full ? 'Image Library' : '#simple-library';
      expect(
        await follow(tester, look, Way([open], shows: 'tip:Session actions')),
        isNull,
      );
      tester.view.viewInsets = const FakeViewPadding(bottom: 300);
      await settle(tester);
      expect(
        tester.getRect(_stop()).bottom,
        lessThanOrEqualTo(look.size.height - 300),
      );
      await _works(tester, rig);
      await closeLook(tester, container);
    });
  }

  testWidgets('Full: a message never covers Emergency Stop', (tester) async {
    final rig = FakeRig();
    final container = await showLook(tester, Look.full, rig);
    ScaffoldMessenger.of(tester.element(find.byType(AppShell)))
        .showSnackBar(const SnackBar(content: Text('Frame saved')));
    await settle(tester);
    expect(find.text('Frame saved').hitTestable(), findsOneWidget);
    await _works(tester, rig);
    await closeLook(tester, container);
  });
}
