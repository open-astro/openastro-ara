import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:openastroara/l10n/app_localizations_en.dart';
import 'package:openastroara/l10n/app_localizations_pt.dart';
import 'package:openastroara/l10n/l10n.dart';
import 'package:openastroara/l10n_delegates.dart';
import 'package:openastroara/models/server.dart';
import 'package:openastroara/screens/setup/setup_box_screen.dart';
import 'package:openastroara/services/box_api.dart';
import 'package:openastroara/services/last_rig_service.dart';
import 'package:openastroara/services/saved_server_service.dart';
import 'package:openastroara/state/saved_server_state.dart';
import 'package:openastroara/state/server_state.dart';
import 'package:openastroara/state/simple_mode_state.dart';
import 'package:openastroara/widgets/box_parts.dart';
import 'package:openastroara/widgets/new_box_rows.dart';

// ignore: depend_on_referenced_packages
import 'package:plugin_platform_interface/plugin_platform_interface.dart';
// ignore: depend_on_referenced_packages
import 'package:url_launcher_platform_interface/url_launcher_platform_interface.dart';

import '../../helpers/fake_box.dart';

const _host = '192.0.2.7';

/// How long an Ara Server that is still starting refuses too, in seconds.
const _startTime = 31;

class _NoLastRig extends LastRigService {
  @override
  Future<LastRig?> load() async => null;
  @override
  Future<void> save(LastRig rig) async {}
}

class _Servers extends SavedServerService {
  final _all = <AraServer>[];
  @override
  Future<List<AraServer>> loadAll() async => [..._all];
  @override
  Future<void> add(AraServer server) async => _all.add(server);
}

class _Browser extends Fake
    with MockPlatformInterfaceMixin
    implements UrlLauncherPlatform {
  bool opens = true;
  String? opened;
  @override
  Future<bool> launchUrl(String url, LaunchOptions options) async {
    opened = url;
    return opens;
  }
}

Finder _key(String key) => find.byKey(Key(key));

Future<void> _settle(WidgetTester tester, [int seconds = 0]) async {
  await tester.pump(Duration(seconds: seconds));
  // Past the slide of a page that opens or closes.
  for (var i = 0; i < 8; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

Future<void> _tap(WidgetTester tester, String key) async {
  await tester.ensureVisible(_key(key));
  await tester.tap(_key(key));
  await _settle(tester);
}

/// The picker of rigs with only [box] on the network, and its page opened.
Future<ProviderContainer> _open(
  WidgetTester tester,
  FakeBox box, {
  Size size = const Size(390, 844),
  double textScale = 1,
  bool simple = true,
  Locale locale = const Locale('en'),
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final container = ProviderContainer(
    overrides: [
      ...box.overrides(_host).cast(),
      simpleModeActiveProvider.overrideWithValue(simple),
      lastRigServiceProvider.overrideWithValue(_NoLastRig()),
      savedServerServiceProvider.overrideWithValue(_Servers()),
    ],
  );
  addTearDown(() async {
    await tester.pumpWidget(const SizedBox());
    container.dispose();
  });
  await container.read(savedServersProvider.future);
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        locale: locale,
        localizationsDelegates: appLocalizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: TextScaler.linear(textScale)),
          child: child!,
        ),
        home: const Scaffold(body: NewBoxRows()),
      ),
    ),
  );
  await _settle(tester, 1);
  await _tap(tester, 'new-box-set-up-$_host');
  return container;
}

void main() {
  testWidgets('with no rig yet, the app goes to the new rig by itself', (tester) async {
    final box = FakeBox();
    final app = await _open(tester, box);
    await _tap(tester, 'setup-box-start');
    expect(find.text('Installing Ara Server with Ara Solver, and Ara Guider'), findsOneWidget);
    expect(find.text('Update AlpacaBridge'), findsNothing);
    box
      ..installer = 'succeeded'
      ..rigUp = true;
    await _settle(tester, 2);
    expect(app.read(activeServerProvider)?.hostname, _host);
    expect(find.byType(SetupBoxScreen), findsNothing);
  });

  testWidgets('an old AlpacaBridge makes it two steps, said before Start and at each of them', (tester) async {
    final box = FakeBox(knowsSuite: false, newerBridge: true);
    await _open(tester, box);
    expect(
      find.text(
        'AlpacaBridge on this SBC is updated first. It restarts, so equipment connected to it '
        'is disconnected. Don’t start this during an exposure or a slew.',
      ),
      findsOneWidget,
    );
    await _tap(tester, 'setup-box-start');
    expect(find.text('Asking OpenAstro-65CD…'), findsOneWidget);
    await _settle(tester, _startTime);
    expect(find.text('Step 1 of 2: updating AlpacaBridge'), findsOneWidget);
    expect(_key('setup-box-silent'), findsNothing);

    box.off = true;
    await _settle(tester, 2);
    await _settle(tester, 2);
    expect(_key('setup-box-silent'), findsOneWidget);

    box
      ..off = false
      ..knowsSuite = true
      ..updater = 'succeeded';
    await _settle(tester, 2);
    expect(find.text('Step 2 of 2: installing Ara Server with Ara Solver, and Ara Guider'), findsOneWidget);
    expect(_key('setup-box-silent'), findsNothing);
  });

  testWidgets('only the parts that the SBC lacks are named, before Start and while it runs', (tester) async {
    for (final guider in [true, false]) {
      final box = FakeBox()
        ..guiderInstalled = guider
        ..serverInstalled = !guider;
      // One with Ara Server is only offered while an install broke off or runs.
      if (!guider) box.installer = 'failed';
      await _open(tester, box);
      if (guider) {
        expect(find.text('Ara Server with Ara Solver 0.9.0'), findsOneWidget);
        expect(find.textContaining('Ara Guider'), findsNothing);
        await _tap(tester, 'setup-box-start');
      } else {
        await _tap(tester, 'setup-box-again');
        await _settle(tester, _startTime);
      }
      await _settle(tester, 2);
      expect(
        find.text(guider ? 'Installing Ara Server with Ara Solver' : 'Installing Ara Guider'),
        findsOneWidget,
      );
      await tester.pumpWidget(const SizedBox());
    }
  });

  testWidgets('the way to another new SBC stays under the one that is offered', (tester) async {
    await _open(tester, FakeBox());
    await tester.pageBack();
    await _settle(tester);
    expect(_key('new-box-set-up-$_host'), findsOneWidget);
    await _tap(tester, 'new-box-open');
    expect(find.text('Looking for a new SBC on this network…'), findsOneWidget);
  });

  testWidgets('a package missing on the download server is said plainly, and nothing is changed', (tester) async {
    final box = FakeBox()..blocked = 'not_on_server';
    await _open(tester, box);
    await _tap(tester, 'setup-box-start');
    expect(find.text('Ara is not installed yet'), findsOneWidget);
    expect(find.text('The download server does not have Ara for this SBC yet. Try again later.'), findsOneWidget);
    expect(_key('setup-box-wifi'), findsNothing, reason: 'its network is fine');
    expect(box.told, ['suite/check']);

    box.blocked = null;
    await _tap(tester, 'setup-box-again');
    expect(box.told.last, 'suite/install');
    expect(_key('setup-box-steps'), findsOneWidget);
  });

  testWidgets('an install that broke off says so in other words than a refusal', (tester) async {
    final box = FakeBox();
    await _open(tester, box);
    await _tap(tester, 'setup-box-start');
    box
      ..installer = 'failed'
      ..failure = 'no_internet';
    await _settle(tester, 2);
    expect(find.text('The set-up did not finish'), findsOneWidget);
    expect(find.text('Ara is not installed yet'), findsNothing);
    expect(_key('setup-box-wifi'), findsOneWidget, reason: 'the SBC needs a way to the internet');
  });

  testWidgets('a refusal after AlpacaBridge was updated does not read as if nothing was changed', (tester) async {
    for (final (knowsSuite, reason) in [
      (false, 'AlpacaBridge on this SBC can’t install Ara yet, and there is no newer one to download. Try again later.'),
      (true, 'The download server does not have Ara for this SBC yet. Try again later.'),
    ]) {
      final box = FakeBox(knowsSuite: false, newerBridge: true)..blocked = 'not_on_server';
      await _open(tester, box);
      await _tap(tester, 'setup-box-start');
      await _settle(tester, _startTime);
      box
        ..knowsSuite = knowsSuite
        ..updater = 'succeeded';
      await _settle(tester, 2);
      expect(find.text(reason), findsOneWidget);
      expect(find.text('The set-up did not finish'), findsOneWidget, reason: reason);
      expect(find.text('Ara is not installed yet'), findsNothing, reason: reason);
      await tester.pumpWidget(const SizedBox());
    }
  });

  testWidgets('leaving the page and coming back shows the running install again', (tester) async {
    final box = FakeBox();
    await _open(tester, box);
    await _tap(tester, 'setup-box-start');
    box.step = 'download';
    await _settle(tester, 2);
    await tester.pageBack();
    await _settle(tester, 1);
    expect(find.byType(SetupBoxScreen), findsNothing);
    expect(find.text('Setting up OpenAstro-65CD…'), findsOneWidget);

    await _tap(tester, 'new-box-set-up-$_host');
    expect(_key('setup-box-steps'), findsOneWidget);
    expect(_key('setup-box-start'), findsNothing);
    expect(box.told, ['suite/check', 'suite/install']);
  });

  testWidgets('Use Wi-Fi instead opens the page of the SBC itself, or says where it is', (tester) async {
    final original = UrlLauncherPlatform.instance;
    addTearDown(() => UrlLauncherPlatform.instance = original);
    final browser = _Browser();
    UrlLauncherPlatform.instance = browser;
    await _open(tester, FakeBox());
    await _tap(tester, 'setup-box-wifi');
    expect(browser.opened, 'http://$_host:6800/');
    expect(find.byType(SnackBar), findsNothing);

    browser.opens = false;
    await _tap(tester, 'setup-box-wifi');
    expect(find.text('Could not open the browser. Open http://$_host:6800/ yourself.'), findsOneWidget);
  });

  test('every reason has words of its own, in both languages', () {
    for (final l10n in [AppLocalizationsEn(), AppLocalizationsPtBr()]) {
      final words = {
        for (final problem in BoxProblem.values)
          problem: boxProblemWords(
            l10n,
            BoxTrouble(problem, words: problem == BoxProblem.unknown ? 'Odd.' : null),
          ),
      };
      expect(words[BoxProblem.unknown], contains('Odd.'));
      // Installed already, yet no Ara Server answers: the same for the person.
      expect(words.remove(BoxProblem.nothingMissing), words[BoxProblem.araSilent]);
      expect(words.values.toSet(), hasLength(words.length));
    }
  });

  test('what only the SBC knows is said in its words', () {
    final l10n = AppLocalizationsEn();
    for (final problem in BoxProblem.values) {
      expect(
        boxProblemWords(l10n, BoxTrouble(problem, words: 'The package odd is broken.')),
        const {BoxProblem.aptRefused, BoxProblem.internal, BoxProblem.unknown}.contains(problem)
            ? 'The SBC says: The package odd is broken.'
            : isNot(contains('odd')),
        reason: '$problem',
      );
    }
  });

  testWidgets('a phone held sideways shows the page and its button without a scroll', (tester) async {
    final box = FakeBox(knowsSuite: false, newerBridge: true);
    await _open(tester, box, size: const Size(844, 390));
    Rect at(String key) => tester.getRect(_key(key));
    expect(at('setup-box-start').bottom, lessThanOrEqualTo(390));
    await tester.tap(_key('setup-box-start'));
    await _settle(tester);
    expect(at('setup-box-steps').bottom, lessThanOrEqualTo(390));
    expect(at('setup-box-steps').left, greaterThan(at('setup-box-part').right));
  });

  testWidgets('every state fits a small phone with large letters, in both languages and looks', (tester) async {
    for (final (size, simple) in [
      (const Size(320, 568), true),
      (const Size(568, 320), true),
      (const Size(1024, 720), false),
    ]) {
      for (final locale in AppLocalizations.supportedLocales) {
        final box = FakeBox(knowsSuite: false, newerBridge: true);
        await _open(tester, box, size: size, textScale: 2, simple: simple, locale: locale);
        if (simple) {
          for (final key in ['setup-box-start', 'setup-box-wifi']) {
            await tester.ensureVisible(_key(key));
            expect(tester.getSize(_key(key)).height, greaterThanOrEqualTo(44), reason: key);
          }
        }
        await _tap(tester, 'setup-box-start');
        await _settle(tester, _startTime);
        box.off = true;
        await _settle(tester, 2);
        await _settle(tester, 2);
        expect(_key('setup-box-silent'), findsOneWidget);
        box
          ..off = false
          ..updater = 'failed';
        await _settle(tester, 2);
        expect(_key('setup-box-problem'), findsOneWidget);
        // An overflow anywhere above has thrown by now.
        await tester.pumpWidget(const SizedBox());
      }
    }
  });

  testWidgets('beside a rig in use, the person says when to change to the new one', (tester) async {
    final box = FakeBox();
    final app = await _open(tester, box);
    await app.read(savedServersProvider.notifier).add(const AraServer(hostname: '192.0.2.50', port: 5555));
    await _settle(tester);
    await _tap(tester, 'setup-box-start');
    box
      ..installer = 'succeeded'
      ..rigUp = true;
    await _settle(tester, 2);
    expect(find.text('Done. OpenAstro-65CD is ready.'), findsOneWidget);
    expect(app.read(activeServerProvider)?.hostname, '192.0.2.50');
    await _tap(tester, 'setup-box-connect');
    expect(app.read(activeServerProvider)?.hostname, _host);
  });
}
