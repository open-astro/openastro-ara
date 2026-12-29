import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:openastroara/app_version.dart';
import 'package:openastroara/features/feature_list.dart' show Way;
import 'package:openastroara/l10n/l10n.dart';
import 'package:openastroara/models/version_news.dart';
import 'package:openastroara/screens/launch_profile_screen.dart';
import 'package:openastroara/services/newest_version_api.dart';
import 'package:openastroara/services/version_news_store.dart';
import 'package:openastroara/state/app_locale_state.dart';
import 'package:openastroara/state/launch_gate_state.dart';
import 'package:openastroara/state/newer_version_state.dart';
import 'package:openastroara/state/simple_messages_state.dart';
import 'package:openastroara/version/ara_version.dart';
import 'package:openastroara/widgets/emergency_stop_button.dart';
import 'package:openastroara/widgets/newer_version.dart';
// ignore: depend_on_referenced_packages
import 'package:plugin_platform_interface/plugin_platform_interface.dart';
// ignore: depend_on_referenced_packages
import 'package:url_launcher_platform_interface/url_launcher_platform_interface.dart';

import 'fake_rig.dart';
import 'looks.dart';
import 'way_in.dart';

const _newer = AraVersion(0, 9, 0, beta: 2);
const _words = 'A newer version of the app is out: 0.9.0-beta.2';

/// This device's disk.
class _Disk extends VersionNewsStore {
  var kept = const VersionNews();
  @override
  Future<VersionNews?> change(VersionNews Function(VersionNews) update) async =>
      kept = update(kept);
}

class _Browser extends Fake
    with MockPlatformInterfaceMixin
    implements UrlLauncherPlatform {
  final opened = <String>[];
  var opens = true;
  @override
  Future<bool> launchUrl(String url, LaunchOptions options) async {
    opened.add(url);
    return opens;
  }
}

/// The address that is asked, played here.
class _Address {
  Future<Set<AraVersion>> Function() answer = () async => {_newer};
  var asked = 0;

  List<Object> with_(_Disk disk) => [
    appVersionProvider.overrideWithValue('0.9.0-beta.1'),
    newestVersionAddressProvider.overrideWithValue(
      Uri.parse('http://newest.test/'),
    ),
    versionNewsStoreProvider.overrideWithValue(disk),
    askNewestVersionsProvider.overrideWithValue((_) {
      asked++;
      return answer();
    }),
  ];
}

/// Every look, and a phone held sideways.
const _all = [
  (Look.simple, null),
  (Look.phone, null),
  (Look.phone, Size(844, 390)),
  (Look.full, null),
];

Way _page(Look look) => Way([
  'tip:Settings',
  look == Look.full ? 'Software & updates' : '#simple-software',
], shows: '#newer-version-switch');

Finder get _message => find.textContaining(_words).hitTestable();

Map<String, Object?> _run(String state) => {
  '/api/v1/sequences': {
    'items': [
      {'id': 'run', 'name': 'Horsehead', 'current_run_state': state},
    ],
    'has_more': false,
  },
};

void main() {
  setUpAll(prepareLooks);

  Future<void> close(WidgetTester tester) async {
    await tester.tap(find.byTooltip('Dismiss').hitTestable());
    await settle(tester);
  }

  testWidgets('a newer version is told once, with a link, and closed for good', (tester) async {
    final original = UrlLauncherPlatform.instance;
    addTearDown(() => UrlLauncherPlatform.instance = original);
    for (final (look, size) in _all) {
      final why = '${look.title} ${size ?? look.size}';
      final browser = _Browser();
      UrlLauncherPlatform.instance = browser;
      final disk = _Disk();
      final address = _Address();
      var app = await showLook(tester, look, FakeRig(), size: size, overrides: address.with_(disk));
      expect(_message, findsOneWidget, reason: why);
      expect(address.asked, 1, reason: why);
      final stop = tester.getRect(find.byType(EmergencyStopButton).first);

      await tester.tap(find.text('Download page').hitTestable());
      await settle(tester);
      expect(browser.opened, [kDownloadPage], reason: why);
      expect(_message, findsOneWidget, reason: '$why: a look at the page closes nothing');

      browser.opens = false;
      await tester.tap(find.text('Download page').hitTestable());
      await settle(tester);
      expect(find.textContaining('Open $kDownloadPage yourself.').hitTestable(), findsOneWidget, reason: why);
      await tester.pump(kSimpleErrorLife);
      await settle(tester);

      expect(_message, findsOneWidget, reason: '$why: back after the error');
      await close(tester);
      expect(_message, findsNothing, reason: why);
      expect(tester.getRect(find.byType(EmergencyStopButton).first), stop, reason: '$why: Stop never moved');
      await closeLook(tester, app);

      app = await showLook(tester, look, FakeRig(), size: size, overrides: address.with_(disk));
      expect(_message, findsNothing, reason: '$why: after a restart');
      await closeLook(tester, app);
    }
  });

  testWidgets('it waits for the end of a plan, a paused one too', (tester) async {
    for (final (look, size) in _all) {
      final why = '${look.title} ${size ?? look.size}';
      final link = RigLink();
      final app = await showLook(
        tester,
        look,
        FakeRig(_run('running')),
        size: size,
        socket: link.call,
        overrides: _Address().with_(_Disk()),
      );
      expect(find.textContaining(_words), findsNothing, reason: why);
      link.send('sequence.paused', {'sequence_id': 'run', 'state': 'paused'});
      await settle(tester);
      expect(find.textContaining(_words), findsNothing, reason: why);
      link.send('sequence.completed', {'sequence_id': 'run', 'state': 'completed'});
      await settle(tester);
      expect(find.textContaining(_words), findsOneWidget, reason: why);
      link.send('sequence.started', {'sequence_id': 'run', 'state': 'running'});
      await settle(tester);
      expect(find.textContaining(_words), findsNothing, reason: why);
      await closeLook(tester, app);
    }
  });

  testWidgets('an alert comes before it', (tester) async {
    for (final (look, size) in _all) {
      final why = '${look.title} ${size ?? look.size}';
      final link = RigLink();
      final app = await showLook(
        tester,
        look,
        FakeRig(),
        size: size,
        socket: link.call,
        overrides: _Address().with_(_Disk()),
      );
      expect(_message, findsOneWidget, reason: why);
      if (look != Look.full) {
        final messages = app.read(simpleMessagesProvider.notifier);
        final alert = messages.show(SimpleMessageKind.warning, 'Low disk space');
        await settle(tester);
        expect(find.textContaining('Low disk space'), findsOneWidget, reason: why);
        expect(find.textContaining(_words), findsNothing, reason: '$why: it makes room');
        messages.dismiss(alert);
        await settle(tester);
        expect(_message, findsOneWidget, reason: '$why: and comes back');
      }
      link.send('safety.unsafe');
      await settle(tester);
      expect(_message, findsNothing, reason: '$why: under the alarm');
      await closeLook(tester, app);
    }
  });

  testWidgets('Simple says it on the main screen only', (tester) async {
    for (final look in [Look.simple, Look.phone]) {
      final app = await showLook(tester, look, FakeRig(), overrides: _Address().with_(_Disk()));
      expect(_message, findsOneWidget);
      await tapInPhoneMenu(tester, 'simple-library');
      expect(find.textContaining(_words).hitTestable(), findsNothing, reason: look.title);
      expect(app.read(simpleMessagesProvider), isEmpty, reason: look.title);
      await closeLook(tester, app);
    }
  });

  testWidgets('without internet the app opens as ever and says nothing', (tester) async {
    for (final (look, size) in _all) {
      final why = '${look.title} ${size ?? look.size}';
      final plain = await showLook(tester, look, FakeRig(), size: size);
      final spinners = find.byType(CircularProgressIndicator).evaluate().length;
      await closeLook(tester, plain);

      final address = _Address();
      final silent = Completer<Set<AraVersion>>();
      address.answer = () => silent.future;
      final app = await showLook(tester, look, FakeRig(), size: size, overrides: address.with_(_Disk()));
      for (var i = 0; i < 2; i++) {
        expect(address.asked, 1, reason: why);
        expect(find.byType(EmergencyStopButton), findsWidgets, reason: why);
        expect(find.byType(CircularProgressIndicator).evaluate().length, spinners, reason: why);
        expect(find.byKey(const Key('newer-version')), findsNothing, reason: why);
        expect(app.read(simpleMessagesProvider), isEmpty, reason: why);
        if (i == 0) silent.complete(const {}); // it gave up
        await settle(tester);
      }
      await closeLook(tester, app);
    }
  });

  testWidgets('it is said in Portuguese', (tester) async {
    for (final (look, size) in _all) {
      final why = '${look.title} ${size ?? look.size}';
      final address = _Address();
      final answer = Completer<Set<AraVersion>>();
      address.answer = () => answer.future;
      final app = await showLook(tester, look, FakeRig(), size: size, overrides: address.with_(_Disk()));
      app.read(appLocaleProvider.notifier).set(const Locale('pt', 'BR'));
      await settle(tester);
      answer.complete({_newer});
      await settle(tester);
      expect(
        find.textContaining('Saiu uma versão mais nova do app: 0.9.0-beta.2').hitTestable(),
        findsOneWidget,
        reason: why,
      );
      expect(find.text('Página de download').hitTestable(), findsOneWidget, reason: why);
      await closeLook(tester, app);
    }
  });

  testWidgets('the switch on Software & updates turns it off', (tester) async {
    for (final (look, size) in _all) {
      final why = '${look.title} ${size ?? look.size}';
      final disk = _Disk();
      final app = await showLook(tester, look, FakeRig(), size: size, overrides: _Address().with_(disk));
      final wrong = await follow(
        tester,
        look,
        _page(look),
      );
      expect(wrong, isNull, reason: why);
      final toggle = find.descendant(
        of: find.byKey(const Key('newer-version-switch')),
        matching: find.byType(Switch),
      );
      expect(tester.widget<Switch>(toggle).value, isTrue, reason: why);
      await tester.tap(toggle);
      await settle(tester);
      expect(tester.widget<Switch>(toggle).value, isFalse, reason: why);
      expect(disk.kept.on, isFalse, reason: why);
      expect(app.read(newerVersionProvider), isNull, reason: why);
      expect(find.textContaining(_words), findsNothing, reason: why);
      await closeLook(tester, app);
    }
  });

  testWidgets('Software & updates shows the newer version during a plan, and after the message was closed', (tester) async {
    for (final (look, size) in _all) {
      for (final closed in [true, false]) {
        final why = '${look.title} ${size ?? look.size} closed: $closed';
        final app = await showLook(
          tester,
          look,
          FakeRig(closed ? const {} : _run('running')),
          size: size,
          overrides: _Address().with_(_Disk()),
        );
        if (closed) await close(tester);
        expect(find.textContaining(_words), findsNothing, reason: why);
        expect(await follow(tester, look, _page(look)), isNull, reason: why);
        expect(find.text('New: 0.9.0-beta.2'), findsOneWidget, reason: why);
        expect(find.text('Everything is up to date'), findsNothing, reason: why);
        await closeLook(tester, app);
      }
    }
  });

  testWidgets('the launch screens tell it too, and keep what was typed', (tester) async {
    for (final (look, size) in _all) {
      final why = '${look.title} ${size ?? look.size}';
      final address = _Address();
      final answer = Completer<Set<AraVersion>>();
      address.answer = () => answer.future;
      final app = await showLook(
        tester,
        look,
        FakeRig(),
        launch: true,
        size: size,
        overrides: address.with_(_Disk()),
      );
      app.read(profileGatePassedProvider.notifier).reset();
      await settle(tester);
      expect(address.asked, 1, reason: why);
      final screen = tester.state(find.byType(LaunchProfileScreen));
      answer.complete({_newer});
      await settle(tester);
      expect(_message, findsOneWidget, reason: why);
      expect(tester.state(find.byType(LaunchProfileScreen)), same(screen), reason: why);
      await close(tester);
      expect(_message, findsNothing, reason: why);
      await closeLook(tester, app);
    }
  });

  testWidgets("Standard's line fits a narrow window with large text", (tester) async {
    tester.view.physicalSize = const Size(360, 700);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [newerVersionProvider.overrideWithValue(_newer)],
        child: MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          home: const MediaQuery(
            data: MediaQueryData(
              size: Size(360, 700),
              textScaler: TextScaler.linear(2),
            ),
            child: Scaffold(body: Column(children: [NewerVersionBar()])),
          ),
        ),
      ),
    );
    await tester.pump();
    expect(_message, findsOneWidget);
    expect(find.text('Download page').hitTestable(), findsOneWidget);
    expect(find.byTooltip('Dismiss').hitTestable(), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
