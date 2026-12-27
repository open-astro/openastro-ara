import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:openastroara/screens/launch_profile_screen.dart';
import 'package:openastroara/screens/setup/setup_box_screen.dart';
import 'package:openastroara/services/last_rig_service.dart';
import 'package:openastroara/state/launch_gate_state.dart';
import 'package:openastroara/state/saved_server_state.dart';
import 'package:openastroara/state/server_state.dart';

import '../helpers/fake_box.dart';
import 'fake_rig.dart';
import 'looks.dart';

const _host = '192.0.2.7';

class _NoLastRig extends LastRigService {
  @override
  Future<LastRig?> load() async => null;
  @override
  Future<void> save(LastRig rig) async {}
}

Future<void> _tap(WidgetTester tester, String key) async {
  expect(find.byKey(Key(key)), findsOneWidget);
  await tester.ensureVisible(find.byKey(Key(key)));
  await tester.pump();
  await tester.tap(find.byKey(Key(key)));
  await settle(tester);
}

/// The app in [look], with [box] on the network beside the rig it knows.
Future<ProviderContainer> _app(
  WidgetTester tester,
  Look look,
  FakeBox box, {
  Size? size,
  RigLink? link,
}) => showLook(
  tester,
  look,
  FakeRig(),
  launch: true,
  size: size,
  // Each rig has a link of its own; [link] is one that the test cuts.
  socket: (url, headers) => (link ?? RigLink()).call(url, headers),
  overrides: [
    ...box.overrides(_host),
    lastRigServiceProvider.overrideWithValue(_NoLastRig()),
  ],
);

/// The set-up page, from what is installed to the new rig's profile.
Future<void> _setUp(
  WidgetTester tester,
  ProviderContainer app,
  FakeBox box,
  String why,
) async {
  expect(find.text('Ara Server with Ara Solver 0.9.0'), findsOneWidget, reason: why);
  expect(find.text('Ara Guider 3.1.0'), findsOneWidget, reason: why);
  expect(box.told, isEmpty, reason: '$why: nothing before Start');

  await _tap(tester, 'setup-box-start');
  box.step = 'install';
  await tester.pump(const Duration(seconds: 2));
  await settle(tester);
  expect(find.byKey(const Key('setup-box-steps')), findsOneWidget, reason: why);

  box
    ..installer = 'succeeded'
    ..rigUp = true;
  await tester.pump(const Duration(seconds: 2));
  await settle(tester);
  // Beside another rig the person says when to change.
  expect(app.read(activeServerProvider)?.hostname, isNot(_host), reason: why);
  await _tap(tester, 'setup-box-connect');
  expect(app.read(activeServerProvider)?.hostname, _host, reason: why);
  expect(find.byType(SetupBoxScreen), findsNothing, reason: why);
  expect(find.byType(LaunchProfileScreen), findsOneWidget, reason: why);
}

/// Every look, and a phone held sideways.
const _all = [
  (Look.simple, null),
  (Look.phone, null),
  (Look.phone, Size(844, 390)),
  (Look.full, null),
];

/// A new SBC in the whole app, in every look.
void main() {
  setUpAll(prepareLooks);

  testWidgets(
    'a new SBC is offered where you pick a rig, is set up, and becomes your rig',
    (tester) async {
      for (final (look, size) in _all) {
        final why = '${look.title} ${size ?? look.size}';
        final box = FakeBox();
        final app = await _app(tester, look, box, size: size);
        app.read(serverChooserRequestedProvider.notifier).request();
        await settle(tester);
        expect(
          find.text('New SBC found. OpenAstro-65CD'),
          findsOneWidget,
          reason: why,
        );
        await _tap(tester, 'new-box-set-up-$_host');
        await _setUp(tester, app, box, why);
        await closeLook(tester, app);
      }
    },
  );

  testWidgets(
    'the Connect card offers a new SBC too, and without one a quiet way to it',
    (tester) async {
      for (final (look, size) in _all) {
        final why = '${look.title} ${size ?? look.size}';
        final box = FakeBox()..off = true;
        final link = RigLink();
        final app = await _app(tester, look, box, size: size, link: link);
        app.read(profileGatePassedProvider.notifier).pass();
        await settle(tester);
        link.drop();
        await settle(tester);
        await tester.pump(const Duration(seconds: 30));
        await settle(tester);
        if (find.byKey(const Key('simple-rig-card')).evaluate().isEmpty) {
          await _tap(tester, 'simple-rig-bar-connect');
        }
        expect(find.textContaining('New SBC found'), findsNothing, reason: why);
        if (size != null) {
          // The card is as high as the phone allows: one line for both.
          expect(
            tester.getRect(find.byKey(const Key('simple-rig-card-address-open'))).top,
            tester.getRect(find.byKey(const Key('new-box-open'))).top,
            reason: why,
          );
        }
        await _tap(tester, 'new-box-open');
        expect(
          find.text('Looking for a new SBC on this network…'),
          findsOneWidget,
          reason: why,
        );

        // It is switched on now, and the page that looks for it finds it.
        box.off = false;
        await tester.pump(const Duration(seconds: 5));
        await settle(tester);
        await _tap(tester, 'new-box-set-up-$_host');
        await _setUp(tester, app, box, why);
        await closeLook(tester, app);
      }
    },
  );
}
