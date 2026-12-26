import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:openastroara/features/feature_list.dart' show Way;
import 'package:openastroara/services/server_api.dart' show RigUse;
import 'package:openastroara/state/app_locale_state.dart';
import 'package:openastroara/state/app_shell_state.dart';
import 'package:openastroara/state/launch_gate_state.dart';
import 'package:openastroara/state/settings/settings_nav.dart';
import 'package:openastroara/theme/ara_colors.dart';

import '../helpers/fake_box.dart';
import 'fake_rig.dart';
import 'looks.dart';
import 'way_in.dart';

Finder _key(String key) => find.byKey(Key(key));

Future<void> _tap(WidgetTester tester, Finder what) async {
  expect(what, findsOneWidget);
  await tester.ensureVisible(what);
  await tester.pump();
  await tester.tap(what);
  await settle(tester);
}

Future<void> _wait(WidgetTester tester, int seconds) async {
  for (var i = 0; i < seconds; i += 5) {
    await tester.pump(Duration(seconds: seconds - i < 5 ? seconds - i : 5));
  }
  await settle(tester);
}

/// The app in [look], whose rig is on the SBC [box].
Future<ProviderContainer> _app(
  WidgetTester tester,
  Look look,
  FakeBox box,
  RigLink link, {
  Size? size,
}) async {
  final app = await showLook(
    tester,
    look,
    FakeRig(),
    launch: true,
    size: size,
    socket: link.call,
    overrides: box.overrides('rig.test'),
  );
  app.read(profileGatePassedProvider.notifier).pass();
  await _wait(tester, 2);
  return app;
}

/// Settings, then "Software & updates", as a person gets there.
Future<void> _openPage(WidgetTester tester, Look look) async {
  final wrong = await follow(
    tester,
    look,
    Way([
      'tip:Settings',
      look == Look.full ? 'Software & updates' : '#simple-software',
    ], shows: '#software-versions'),
  );
  expect(wrong, isNull);
  await _wait(tester, 1);
}

/// Every look, and a phone held sideways.
const _all = [
  (Look.simple, null),
  (Look.phone, null),
  (Look.phone, Size(844, 390)),
  (Look.full, null),
];

/// Software & updates in the whole app, in every look.
void main() {
  setUpAll(prepareLooks);

  testWidgets('an update is seen on Settings, runs from one button, and ends with the new versions', (tester) async {
    for (final (look, size) in _all) {
      final why = '${look.title} ${size ?? look.size}';
      final box = FakeBox.rig();
      final link = RigLink();
      final app = await _app(tester, look, box, link, size: size);
      expect(find.byTooltip('Settings. An update is ready'), findsOneWidget, reason: why);
      expect(_key('update-dot'), findsWidgets, reason: why);
      if (look == Look.phone && size == null) {
        await _tap(tester, find.byTooltip('Settings. An update is ready'));
        double arrow(String row) => tester
            .getRect(find.descendant(of: _key(row), matching: find.byIcon(Icons.chevron_right)))
            .right;
        expect(arrow('simple-software'), arrow('simple-all-settings'));
        await _tap(tester, find.byTooltip('Settings. An update is ready'));
      }

      await _openPage(tester, look);
      for (final text in ['This app', 'Ara Server with Ara Solver', '0.9.0', 'New: 0.9.1', 'Ara Guider', '3.1.0', 'AlpacaBridge', '7.1.0', 'New: 7.2.0']) {
        expect(find.text(text), findsWidgets, reason: '$why: $text');
      }
      final button = tester.getRect(_key('software-update'));
      expect(button.bottom, lessThanOrEqualTo((size ?? look.size).height), reason: '$why: in view without a scroll');

      box.told.clear();
      await _tap(tester, _key('software-update'));
      expect(box.told, ['suite/check', 'suite/install'], reason: why);
      expect(find.text('The SBC is being updated'), findsOneWidget, reason: why);
      box.step = 'install';
      link.drop();
      await _wait(tester, 6);
      expect(_key('software-steps'), findsOneWidget, reason: why);
      expect(find.text('Connect to your rig'), findsNothing, reason: why);
      expect(_key('update-dot'), findsNothing, reason: '$why: it waits no more');

      box.finish();
      link.comeBack();
      await _wait(tester, 15);
      expect(find.text('The update is done'), findsOneWidget, reason: why);
      expect(find.text('0.9.1'), findsWidgets, reason: why);
      expect(_key('software-update'), findsNothing, reason: why);
      expect(_key('update-dot'), findsNothing, reason: why);
      await closeLook(tester, app);
    }
  });

  testWidgets('a device that did not start the update warns of no lost rig, until the SBC is silent for too long', (tester) async {
    for (final (look, size) in _all) {
      final why = '${look.title} ${size ?? look.size}';
      final box = FakeBox.rig();
      final link = RigLink();
      final app = await _app(tester, look, box, link, size: size);
      box
        ..installer = 'running'
        ..step = 'install'
        ..rigUp = false;
      link.drop();
      await _wait(tester, 3);
      expect(_key('rig-update-bar'), findsOneWidget, reason: why);
      expect(_key('simple-rig-card'), findsNothing, reason: why);
      expect(_key('simple-rig-bar'), findsNothing, reason: why);
      expect(find.text('Rig not connected'), findsNothing, reason: why);
      if (look != Look.full) {
        final strip = tester.widget<RichText>(
          find.descendant(of: find.text('Updating'), matching: find.byType(RichText)),
        );
        expect(strip.text.style!.color, isNot(AraColors.accentWarning), reason: '$why: no fault');
      }

      // AlpacaBridge restarts, and later the SBC stays away for good.
      box.off = true;
      await _wait(tester, 14 * 60);
      expect(_key('rig-update-bar'), findsOneWidget, reason: why);
      expect(_key('simple-rig-card'), findsNothing, reason: why);
      await _wait(tester, 80);
      expect(_key('rig-update-bar'), findsNothing, reason: why);
      if (_key('simple-rig-card').evaluate().isEmpty) {
        await _tap(tester, _key('simple-rig-bar-connect'));
      }
      expect(_key('simple-rig-card'), findsOneWidget, reason: why);
      expect(
        find.text('The SBC has not answered for a long time. Check its power and its network.'),
        findsOneWidget,
        reason: why,
      );
      expect(_key('new-box-rig.test'), findsNothing, reason: '$why: it is no new SBC');

      // The old versions came back, and the way to the page is on the card.
      box
        ..off = false
        ..breakOff('start_failed', back: 'failed');
      await _wait(tester, 45);
      expect(_key('rig-update-note'), findsOneWidget, reason: why);
      await _tap(tester, _key('rig-update-show'));
      await _wait(tester, 1);
      expect(find.text('The update did not work'), findsOneWidget, reason: why);
      expect(find.textContaining('Not every old version came back'), findsOneWidget, reason: why);
      expect(_key('software-update'), findsOneWidget, reason: why);
      await closeLook(tester, app);
    }
  });

  testWidgets('a rig in use gets one plain reason and no update, in every look', (tester) async {
    for (final (look, size) in _all) {
      final why = '${look.title} ${size ?? look.size}';
      final box = FakeBox.rig()
        ..blocked = 'tracking'
        ..rigUse = RigUse.tracking;
      final app = await _app(tester, look, box, RigLink(), size: size);
      await _openPage(tester, look);
      expect(
        find.text('The mount is tracking. Stop its tracking or park it, then try again.'),
        findsOneWidget,
        reason: why,
      );
      expect(tester.widget<FilledButton>(_key('software-update')).onPressed, isNull, reason: why);
      await closeLook(tester, app);
    }
  });

  testWidgets('Standard covers the page with the Connect card once the SBC is silent, not while AlpacaBridge answers', (tester) async {
    final box = FakeBox.rig();
    final link = RigLink();
    final app = await _app(tester, Look.full, box, link);
    await _openPage(tester, Look.full);
    box.rigUp = false;
    link.drop();
    await _wait(tester, 60);
    expect(_key('simple-rig-card'), findsNothing, reason: 'an update may repair Ara Server');
    expect(find.text('An update is ready'), findsOneWidget);

    box.off = true;
    await _wait(tester, 10);
    expect(_key('simple-rig-card'), findsOneWidget);
    expect(find.text('An update is ready'), findsNothing);

    // How an update ended stays in view.
    box
      ..off = false
      ..breakOff('start_failed', back: 'failed');
    await _wait(tester, 10);
    box.off = true;
    await _wait(tester, 10);
    expect(_key('simple-rig-card'), findsNothing);
    expect(find.text('The update did not work'), findsOneWidget);
    await closeLook(tester, app);
  });

  testWidgets('the page has a Portuguese name too, in every look', (tester) async {
    for (final (look, size) in _all) {
      final why = '${look.title} ${size ?? look.size}';
      final app = await _app(tester, look, FakeBox.rig(), RigLink(), size: size);
      await _openPage(tester, look);
      expect(find.text('Software & updates'), findsWidgets, reason: why);
      app.read(appLocaleProvider.notifier).set(const Locale('pt', 'BR'));
      await settle(tester);
      expect(find.text('Software e atualizações'), findsWidgets, reason: why);
      expect(find.text('Software & updates'), findsNothing, reason: why);
      if (look == Look.full) {
        expect(find.byTooltip('Configurações. Há uma atualização'), findsOneWidget);
      }
      await closeLook(tester, app);
    }
  });

  testWidgets('Standard asks the SBC nothing more once another tab covers the page', (tester) async {
    final box = FakeBox.rig();
    final app = await _app(tester, Look.full, box, RigLink());
    await _openPage(tester, Look.full);
    final before = box.asked;
    await _wait(tester, 20);
    expect(box.asked, greaterThan(before));
    app.read(selectedTabIndexProvider.notifier).select(kRunTabIndex);
    await settle(tester);
    final after = box.asked;
    await _wait(tester, 60);
    expect(box.asked, after);
    await closeLook(tester, app);
  });
}
