import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openastroara/features/feature_list.dart' show Way;
import 'package:openastroara/state/launch_gate_state.dart';
import 'package:openastroara/state/settings/settings_nav.dart';

import '../helpers/fake_box.dart';
import 'fake_rig.dart';
import 'looks.dart';
import 'way_in.dart';

Finder _key(String key) => find.byKey(Key(key));

Future<void> _wait(WidgetTester tester, int seconds) async {
  for (var i = 0; i < seconds; i++) {
    await tester.pump(const Duration(seconds: 1));
  }
  await settle(tester);
}

/// Every look, and a phone held sideways.
const _looks = [
  (Look.simple, null),
  (Look.phone, null),
  (Look.phone, Size(844, 390)),
  (Look.full, null),
];

/// Remote access in the whole app, in every look and on a phone held sideways.
void main() {
  setUpAll(prepareLooks);

  testWidgets(
    'the update that remote access needs opens from its page in every look (#2552)',
    (tester) async {
      for (final (look, size) in _looks) {
        final why = '${look.title} ${size ?? look.size}';
        final box = FakeBox.rig()..tailscale = null;
        final app = await showLook(
          tester,
          look,
          FakeRig(),
          launch: true,
          size: size,
          socket: RigLink().call,
          overrides: box.overrides('rig.test'),
        );
        app.read(profileGatePassedProvider.notifier).pass();
        await _wait(tester, 2);
        final wrong = await follow(
          tester,
          look,
          Way([
            'tip:Settings',
            look == Look.full ? 'Remote access' : '#simple-remote',
          ], shows: '#remote-updates'),
        );
        expect(wrong, isNull, reason: why);
        await tester.ensureVisible(_key('remote-updates'));
        await tester.tap(_key('remote-updates'));
        await _wait(tester, 2);
        expect(app.read(selectedSettingsPanelProvider), 'app.updates', reason: why);
        expect(_key('remote-page'), findsNothing, reason: why);
        expect(_key('software-title').hitTestable(), findsOneWidget, reason: why);
        await closeLook(tester, app);
      }
    },
  );

  testWidgets(
    'remote access is reached from Settings, turned on, and names the account in every look (#2552)',
    (tester) async {
      for (final (look, size) in _looks) {
        final why = '${look.title} ${size ?? look.size}';
        final box = FakeBox.rig();
        final app = await showLook(
          tester,
          look,
          FakeRig(),
          launch: true,
          size: size,
          socket: RigLink().call,
          overrides: box.overrides('rig.test'),
        );
        app.read(profileGatePassedProvider.notifier).pass();
        await _wait(tester, 2);
        final wrong = await follow(
          tester,
          look,
          Way([
            'tip:Settings',
            look == Look.full ? 'Remote access' : '#simple-remote',
          ], shows: '#remote-turn-on'),
        );
        expect(wrong, isNull, reason: why);
        expect(
          box.told.where((t) => t.startsWith('tailscale')),
          isEmpty,
          reason: '$why: opening it changes nothing',
        );

        await tester.ensureVisible(_key('remote-turn-on'));
        await tester.tap(_key('remote-turn-on'));
        await settle(tester);
        expect(box.told.where((t) => t.startsWith('tailscale')), [
          'tailscale/on',
        ], reason: why);
        box.tailscale = tailscaleSample('needs_login');
        await _wait(tester, 3);
        expect(_key('remote-sign-in'), findsOneWidget, reason: why);
        expect(_key('remote-qr'), findsOneWidget, reason: why);
        box.tailscale = tailscaleSample('connected');
        await _wait(tester, 3);
        expect(find.text('observer@example.com'), findsOneWidget, reason: why);
        await closeLook(tester, app);
      }
    },
  );
}
