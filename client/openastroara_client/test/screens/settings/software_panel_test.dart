import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:openastroara/l10n/l10n.dart';
import 'package:openastroara/l10n_delegates.dart';
import 'package:openastroara/models/server.dart';
import 'package:openastroara/screens/settings/panels/software_panel.dart';
import 'package:openastroara/services/box_api.dart';
import 'package:openastroara/services/saved_server_service.dart';
import 'package:openastroara/services/server_api.dart' show RigUse;
import 'package:openastroara/services/server_maintenance_api.dart';
import 'package:openastroara/services/ws_event_stream.dart';
import 'package:openastroara/state/app_shell_state.dart';
import 'package:openastroara/state/saved_server_state.dart';
import 'package:openastroara/state/settings/settings_nav.dart' show kOptionsTabIndex;
import 'package:openastroara/state/simple_mode_state.dart';
import 'package:openastroara/state/ws/ws_providers.dart';
import 'package:openastroara/widgets/box_parts.dart' show BoxTitle;
import 'package:openastroara/widgets/status_indicator.dart' show StatusLevel;

import '../../helpers/fake_box.dart';

const _host = '192.0.2.7';

class _Servers extends SavedServerService {
  _Servers(this.all);
  final List<AraServer> all;
  @override
  Future<List<AraServer>> loadAll() async => all;
}

class _SettingsTab extends SelectedTabIndexNotifier {
  @override
  int build() => kOptionsTabIndex;
}

Finder _key(String key) => find.byKey(Key(key));

Future<void> _settle(WidgetTester tester, [int seconds = 0]) async {
  for (var i = 0; i < seconds; i++) {
    await tester.pump(const Duration(seconds: 1));
  }
  for (var i = 0; i < 6; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}

/// The page alone, for a rig on [box]. [link]: to Ara Server, up without it.
Future<void> _show(
  WidgetTester tester,
  FakeBox box, {
  Size size = const Size(390, 700),
  double textScale = 1,
  bool simple = true,
  bool rig = true,
  Locale locale = const Locale('en'),
  Stream<WsConnectionState>? link,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final container = ProviderContainer(
    overrides: [
      ...box.overrides(_host).cast(),
      simpleModeActiveProvider.overrideWithValue(simple),
      selectedTabIndexProvider.overrideWith(_SettingsTab.new),
      savedServerServiceProvider.overrideWithValue(
        _Servers([if (rig) const AraServer(hostname: _host, port: 5555)]),
      ),
      wsEventStreamProvider.overrideWithValue(null),
      wsConnectionStateProvider.overrideWith(
        (ref) => link ?? Stream.value(WsConnectionState.connected),
      ),
      daemonVersionsProvider.overrideWith(
        (ref) async => DaemonVersions.fromJson({
          'daemon_version': '0.9.0',
          'guider_version': '3.1.0',
        }),
      ),
    ],
  );
  addTearDown(() async {
    await tester.pumpWidget(const SizedBox());
    container.dispose();
    await tester.pump(const Duration(minutes: 16));
  });
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        locale: locale,
        localizationsDelegates: appLocalizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(textScale)),
          child: child!,
        ),
        home: const Scaffold(body: SoftwarePanel()),
      ),
    ),
  );
  await _settle(tester);
}

Future<void> _press(WidgetTester tester) async {
  await tester.ensureVisible(_key('software-update'));
  await tester.tap(_key('software-update'));
  await _settle(tester);
}

/// Another test of the same file, without the first one's page.
Future<void> _next(WidgetTester tester) => tester.pumpWidget(const SizedBox());

String _problem(WidgetTester tester) =>
    tester.widget<Text>(_key('software-problem')).data!;

void main() {
  testWidgets('with everything up to date there is no button, only what is installed', (tester) async {
    await _show(tester, FakeBox.rig()..onServer.addAll({SuiteStatus.bridge: '7.1.0', SuiteStatus.server: '0.9.0'}));
    expect(find.text('Everything is up to date'), findsOneWidget);
    expect(_key('software-update'), findsNothing);
    for (final version in ['0.9.0', '3.1.0', '7.1.0']) {
      expect(find.text(version), findsOneWidget);
    }
  });

  testWidgets('a dark site looks normal: the versions, and one quiet line', (tester) async {
    for (final code in ['no_internet', 'server_unreachable']) {
      await _show(tester, FakeBox.rig()..checkCode = code);
      expect(find.text('The SBC has no internet for updates. Ara works without it.'), findsOneWidget);
      expect(find.text('0.9.0'), findsOneWidget);
      expect(_key('software-title'), findsNothing);
      expect(_key('software-update'), findsNothing);
      await _next(tester);
    }
    await _show(tester, FakeBox.rig(knowsSuite: false)..checkError = 'curl: (6)');
    expect(find.text('The SBC has no internet for updates. Ara works without it.'), findsOneWidget);
    expect(find.text('7.1.0'), findsOneWidget);
  });

  testWidgets('what the SBC cannot do is said in one line each, and never as up to date', (tester) async {
    for (final (box, line) in [
      (FakeBox.rig()..checkCode = 'clock_wrong', 'The SBC’s clock is wrong, so it can’t look for updates. Connect it to the internet, wait a minute, then check again.'),
      (
        FakeBox.rig()
          ..neverLooks = true
          ..checkedAt = null,
        'This SBC does not look for updates. That is switched off in AlpacaBridge.',
      ),
      (FakeBox.rig()..off = true, 'The app can’t look for updates, because AlpacaBridge does not answer on this SBC.'),
      (FakeBox.rig()..installer = 'unavailable', 'This SBC can’t be updated from the app, because AlpacaBridge was not installed as a package.'),
      (FakeBox.rig(knowsSuite: false), 'AlpacaBridge on this SBC is too old to update Ara, and there is no newer one to download.'),
      (FakeBox.rig()..onServer.remove(SuiteStatus.guider), 'The download server does not have Ara Guider for this SBC.'),
      (
        FakeBox.rig()
          ..handBuilt.add(SuiteStatus.server)
          ..versions[SuiteStatus.server] = '0.9.5',
        'Ara Server with Ara Solver is newer than the released version. It stays as it is.',
      ),
    ]) {
      await _show(tester, box);
      expect(find.text(line), findsOneWidget, reason: line);
      expect(find.text('Everything is up to date'), findsNothing, reason: line);
      await _next(tester);
    }
  });

  testWidgets('a refusal says that nothing started, and keeps the way to try again', (tester) async {
    for (final (use, words) in [
      (RigUse.busy, 'The SBC is working with your equipment. Wait until it has finished, then try again.'),
      (RigUse.unclear, 'Ara Server does not say clearly whether the rig is free. Switching the SBC off and on may help.'),
    ]) {
      final box = FakeBox.rig();
      await _show(tester, box);
      box
        ..told.clear()
        ..rigUse = use;
      await _press(tester);
      await _settle(tester, 6);
      expect(find.text('The update did not start'), findsOneWidget);
      expect(_problem(tester), words);
      expect(box.told, isEmpty);
      box.rigUse = null;
      await _press(tester);
      expect(box.told.last, 'suite/install');
      await _next(tester);
    }
  });

  testWidgets('an update that did not work says whether the old versions are back', (tester) async {
    for (final (back, words) in [
      (null, 'The SBC has too little free space. Free some space or use a larger card, then try again.'),
      ('done', 'A new version did not start. The old versions and your settings are back.'),
      ('failed', 'A new version did not start. Not every old version came back, so the rig may not work. Update again to repair it.'),
    ]) {
      final box = FakeBox.rig();
      await _show(tester, box);
      await _press(tester);
      if (back != null) {
        box.putBack = 'running';
        await _settle(tester, 2);
        expect(find.text('The update did not work. The old versions are coming back.'), findsOneWidget);
      }
      box.breakOff(back == null ? 'not_enough_space' : 'start_failed', back: back);
      await _settle(tester, 3);
      expect(find.text('The update did not work'), findsOneWidget);
      expect(_problem(tester), words);
      expect(find.text('Try again'), findsOneWidget);
      await _next(tester);
      if (back == null) continue;

      // Another device, later.
      await _show(tester, box);
      expect(_problem(tester), words, reason: 'told on every device');
      await _next(tester);
    }
  });

  testWidgets('a part that was silent before and still is gets its name, and is no update that did not work', (tester) async {
    for (final (says, words) in [
      ('Ara Guider is installed but does not answer.', 'Ara Guider does not answer. Restart the SBC, then try again.'),
      ('Ara Server is installed but does not start.', 'Ara Server with Ara Solver does not answer. Restart the SBC, then try again.'),
      (null, 'Ara is installed, but it did not start. Restart the SBC, then try again.'),
    ]) {
      final box = FakeBox.rig();
      await _show(tester, box);
      await _press(tester);
      box
        ..finish()
        ..breakOff('start_failed', words: says);
      await _settle(tester, 3);
      expect(find.text('A part does not answer'), findsOneWidget);
      expect(tester.widget<BoxTitle>(_key('software-title')).level, StatusLevel.busy);
      expect(_problem(tester), words);
      expect(find.text('Try again'), findsOneWidget);
      await _next(tester);
    }
  });

  testWidgets('a run that the SBC stopped before it changed anything did not start', (tester) async {
    for (final (code, words) in [
      ('busy', 'The SBC is working with your equipment. Wait until it has finished, then try again.'),
      ('tracking', 'The mount is tracking. Stop its tracking or park it, then try again.'),
      ('other_update_running', 'The SBC is installing another update. Wait a few minutes, then try again.'),
    ]) {
      final box = FakeBox.rig();
      await _show(tester, box);
      await _press(tester);
      box.breakOff(code);
      await _settle(tester, 3);
      expect(find.text('The update did not start'), findsOneWidget, reason: code);
      expect(tester.widget<BoxTitle>(_key('software-title')).level, StatusLevel.busy);
      expect(_problem(tester), words);
      expect(find.text('Try again'), findsOneWidget);
      await _next(tester);
    }
  });

  testWidgets('a reason that only the SBC knows is shown in its words, but not beside what went back', (tester) async {
    const broken = 'The package odd on this computer is broken.';
    for (final (code, back, says, words) in [
      ('apt_refused', null, broken, 'The SBC says: $broken'),
      ('internal', null, broken, 'The SBC says: $broken'),
      ('apt_refused', null, null, 'The SBC could not install the packages.'),
      ('apt_refused', 'done', '$broken The old version is back.', 'The SBC could not install the packages. The old versions and your settings are back.'),
    ]) {
      final box = FakeBox.rig();
      await _show(tester, box);
      await _press(tester);
      box.breakOff(code, back: back, words: says);
      await _settle(tester, 3);
      expect(_problem(tester), words);
      await _next(tester);
    }
  });

  testWidgets('an SBC that is silent gets no good news and no button, only what to check', (tester) async {
    const bridge = 'The app can’t look for updates, because AlpacaBridge does not answer on this SBC.';
    const sbc = 'The SBC does not answer. Check its power and its network, then try again.';
    for (final (newer, news) in [(false, 'Everything is up to date'), (true, 'An update is ready')]) {
      final box = FakeBox.rig();
      if (!newer) box.onServer.addAll(box.versions);
      final link = StreamController<WsConnectionState>()..add(WsConnectionState.connected);
      await _show(tester, box, link: link.stream);
      expect(find.text(news), findsOneWidget);

      box.off = true;
      await _settle(tester, 6);
      expect(find.text(news), findsOneWidget, reason: 'one lost answer');
      await _settle(tester, 5);
      expect(_key('software-title'), findsNothing);
      expect(_key('software-update'), findsNothing);
      expect(find.text('0.9.0'), findsOneWidget, reason: 'what was installed');
      expect((find.text(bridge).evaluate().length, find.text(sbc).evaluate().length), (1, 0));

      link.add(WsConnectionState.reconnecting);
      await _settle(tester, 1);
      expect((find.text(bridge).evaluate().length, find.text(sbc).evaluate().length), (0, 1));

      box.off = false;
      link.add(WsConnectionState.connected);
      await _settle(tester, 6);
      expect(find.text(news), findsOneWidget);
      expect(find.text(sbc), findsNothing);

      if (newer) {
        // A press that finds nobody has said it already.
        box.off = true;
        await _press(tester);
        link.add(WsConnectionState.reconnecting);
        await _settle(tester, 6);
        expect(find.text('The update did not start'), findsOneWidget);
        expect(find.text(sbc), findsOneWidget);
        expect(find.text(bridge), findsNothing);
      }
      await _next(tester);
      unawaited(link.close());
    }
  });

  testWidgets('the button waits with the rig, and says for what', (tester) async {
    for (final (code, use, words) in [
      ('busy', RigUse.busy, 'The SBC is working with your equipment. Wait until it has finished, then try again.'),
      ('tracking', RigUse.tracking, 'The mount is tracking. Stop its tracking or park it, then try again.'),
      ('other_update_running', RigUse.free, 'The SBC is installing another update. Wait a few minutes, then try again.'),
      ('busy', RigUse.unclear, 'Ara Server does not say clearly whether the rig is free. Switching the SBC off and on may help.'),
    ]) {
      await _show(
        tester,
        FakeBox.rig()
          ..blocked = code
          ..rigUse = use,
      );
      expect(find.text(words), findsOneWidget);
      expect(tester.widget<FilledButton>(_key('software-update')).onPressed, isNull, reason: words);
      await _next(tester);
    }
  });

  testWidgets('when only AlpacaBridge could be updated the page says so, and has no button that can not help', (tester) async {
    final box = FakeBox.rig(knowsSuite: false, newerBridge: true);
    await _show(tester, box);
    await _press(tester);
    box
      ..updater = 'succeeded'
      ..versions[SuiteStatus.bridge] = '7.2.0'
      ..newerBridge = false;
    await _settle(tester, 3);
    expect(find.text('AlpacaBridge is updated'), findsOneWidget);
    expect(find.text('It can’t update Ara from the app yet. Check again later.'), findsOneWidget);
    expect(find.text('7.2.0'), findsOneWidget);
    expect(find.textContaining('did not work'), findsNothing);
    expect(find.textContaining('too old'), findsNothing, reason: 'said once');
    expect(_key('software-update'), findsNothing);
  });

  testWidgets('an old AlpacaBridge makes it two steps, and no way back is promised for the first', (tester) async {
    final box = FakeBox.rig(knowsSuite: false, newerBridge: true);
    await _show(tester, box);
    expect(find.textContaining('AlpacaBridge on this SBC is updated first.'), findsOneWidget);
    expect(find.textContaining('the old versions come back'), findsNothing);
    expect(find.text('0.9.0'), findsOneWidget, reason: 'Ara Server says its own version');
    await _press(tester);
    expect(find.text('Step 1 of 2: updating AlpacaBridge'), findsOneWidget);
    box
      ..knowsSuite = true
      ..updater = 'succeeded';
    await _settle(tester, 3);
    expect(find.text('Step 2 of 2: updating the rest'), findsOneWidget);
  });

  testWidgets('a part that is missing is offered like an update', (tester) async {
    await _show(
      tester,
      FakeBox.rig()
        ..guiderInstalled = false
        ..onServer.addAll({SuiteStatus.bridge: '7.1.0', SuiteStatus.server: '0.9.0'}),
    );
    expect(find.text('A part of Ara is missing'), findsOneWidget);
    expect(find.text('not installed'), findsOneWidget);
    expect(find.text('New: 3.1.0'), findsOneWidget);
    expect(_key('software-update'), findsOneWidget);
  });

  testWidgets('with a part missing, no internet is not called harmless, and is said once', (tester) async {
    for (final (contract, words) in [
      (2, 'The SBC has no internet. Connect it to your router with a network cable, then try again.'),
      (1, 'The SBC can’t reach the download server. Check its internet connection, then try again.'),
    ]) {
      await _show(
        tester,
        FakeBox.rig()
          ..contract = contract
          ..guiderInstalled = false
          ..checkCode = 'no_internet',
      );
      for (final pressed in [false, true]) {
        if (pressed) await _press(tester);
        expect(find.text(words), findsOneWidget, reason: '$contract $pressed');
        expect(find.textContaining('Ara works without it'), findsNothing);
      }
      await _next(tester);
    }
  });

  testWidgets('without a rig the page shows the app alone', (tester) async {
    final box = FakeBox.rig();
    await _show(tester, box, rig: false);
    expect(find.text('This app'), findsOneWidget);
    expect(find.text('Connect to your rig to see what is installed on it.'), findsOneWidget);
    expect(_key('software-check'), findsNothing);
    expect([box.asked, ...box.told], [0]);
  });

  testWidgets('every state fits a small phone with large letters, in both languages and looks', (tester) async {
    for (final (size, simple) in [
      (const Size(320, 480), true),
      (const Size(568, 260), true),
      (const Size(760, 640), false),
    ]) {
      for (final locale in AppLocalizations.supportedLocales) {
        final box = FakeBox.rig()..onServer.remove(SuiteStatus.guider);
        await _show(tester, box, size: size, textScale: 2, simple: simple, locale: locale);
        if (simple) {
          for (final key in ['software-update', 'software-check']) {
            await tester.ensureVisible(_key(key));
            expect(tester.getSize(_key(key)).height, greaterThanOrEqualTo(44), reason: key);
          }
        }
        await _press(tester);
        box.off = true;
        await _settle(tester, 6);
        expect(_key('software-silent'), findsOneWidget);
        box
          ..off = false
          ..breakOff('start_failed', back: 'failed');
        await _settle(tester, 4);
        expect(_key('software-problem'), findsOneWidget);
        // An overflow anywhere above has thrown by now.
        await _next(tester);
      }
    }
  });
}
