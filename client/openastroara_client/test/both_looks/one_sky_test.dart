import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:openastroara/screens/simple/simple_plan_panel.dart' show SimpleRunSheet;
import 'package:openastroara/screens/simple/simple_shell.dart';
import 'package:openastroara/services/profile_cache_service.dart';
import 'package:openastroara/services/stellarium_server.dart';
import 'package:openastroara/models/sequence/imaging_run_body.dart';
import 'package:openastroara/models/server.dart';
import 'package:openastroara/state/alarm/local_emergency_stop_state.dart';
import 'package:openastroara/state/app_locale_state.dart';
import 'package:openastroara/state/app_shell_state.dart';
import 'package:openastroara/state/night_mode_state.dart';
import 'package:openastroara/state/profile_cache_state.dart';
import 'package:openastroara/state/saved_server_state.dart';
import 'package:openastroara/state/sequencer/sequence_list_state.dart';
import 'package:openastroara/state/settings/loaded_section.dart';
import 'package:openastroara/state/settings/optics_settings_state.dart';
import 'package:openastroara/state/settings/settings_nav.dart';
import 'package:openastroara/state/simple_mode_state.dart';
import 'package:openastroara/state/simple_preflight_state.dart';
import 'package:openastroara/state/sky_atlas/plan_framing_state.dart';
import 'package:openastroara/state/sky_atlas/planetarium_selection_state.dart';
import 'package:openastroara/state/sky_atlas/site_location_state.dart';
import 'package:openastroara/state/sky_atlas/sky_atlas_state.dart';
import 'package:openastroara/state/sky_atlas/sky_page_state.dart';
import 'package:openastroara/theme/ara_colors.dart';
import 'package:openastroara/util/sky_tonight.dart' show localSiderealTimeDeg;
import 'package:openastroara/widgets/adaptive_controls.dart';
import 'package:openastroara/widgets/emergency_stop_button.dart';
import 'package:openastroara/widgets/sky_atlas/sky_slot.dart';
import 'package:webview_all/webview_all.dart'
    show WebViewPlatform, WebViewProcessRecovery;

import 'fake_rig.dart';
import 'looks.dart';
import 'no_web_view.dart';

// The app has one sky page for both looks: these tests count web views and page
// loads, and read what the page is told, over the app's real root.

late NoWebView _web;
late StellariumServer _server;

final _native = find.byKey(const Key('native-sky'));
final _nativeAnywhere = find.byKey(const Key('native-sky'), skipOffstage: false);
final _switch = find.byKey(const Key('switch-look'));

Future<void> _press(WidgetTester tester, Finder what) async {
  await tester.tap(what);
  await settle(tester);
}

/// What the page is told, since the last time it asked.
Future<List<Map<String, Object?>>> _told(WidgetTester tester) async {
  final told = <Map<String, Object?>>[];
  await tester.runAsync(() async {
    for (;;) {
      final next = jsonDecode(await _server.nextCommand(hold: Duration.zero)) as Map;
      if (next.isEmpty) return;
      told.add(next.cast());
    }
  });
  return told;
}

/// The page says [type].
Future<void> _says(
  WidgetTester tester,
  String type, [
  Map<String, Object?> more = const {},
]) async {
  _server.said({'type': type, ...more});
  await settle(tester);
  if (type != 'lost') return;
  await _answersUntil(tester, () => !_loading(tester));
  expect(_loading(tester), isFalse, reason: 'the page is there again, or given up');
  // And time for a load that must not be: of a page given up, or put away.
  await _serverAnswers(tester);
}

/// Somebody asked for the sky and it is on its way.
bool _loading(WidgetTester tester) =>
    tester
        .widgetList<SkySlot>(find.byType(SkySlot, skipOffstage: false))
        .any((slot) => slot.wanted) &&
    tester.any(
      find.descendant(
        of: find.byType(TheSky, skipOffstage: false),
        matching: find.byType(AdaptiveProgressIndicator),
        skipOffstage: false,
      ),
    );

/// Before a page loads again the app asks its local server for a sign of life,
/// over a real socket: real time until it has its answer to all it asked.
Future<void> _serverAnswers(WidgetTester tester) async {
  await _answersUntil(tester, () => !_questions.open);
  expect(_questions.open, isFalse, reason: 'the app has its answer');
}

final _questions = _Questions();

/// The app's own questions to its local server: each is a socket, which the app
/// closes when it has the answer, or no more hope of one.
final class _Questions extends IOOverrides {
  int asked = 0;
  int _connecting = 0;
  final _sockets = <Socket>[];

  bool get open => _connecting > 0 || _sockets.any(_isOpen);

  static bool _isOpen(Socket socket) {
    try {
      return socket.port > 0;
    } on SocketException {
      return false; // closed
    }
  }

  @override
  Future<Socket> socketConnect(
    dynamic host,
    int port, {
    dynamic sourceAddress,
    int sourcePort = 0,
    Duration? timeout,
  }) async {
    asked++;
    _connecting++;
    try {
      final socket = await super.socketConnect(
        host,
        port,
        sourceAddress: sourceAddress,
        sourcePort: sourcePort,
        timeout: timeout,
      );
      _sockets.add(socket);
      return socket;
    } finally {
      _connecting--;
    }
  }
}

/// Real time until [done], at most 30 s (Windows does not refuse a dead port for
/// 2 s). None passes for the app meanwhile: the 2 s it gives its server would run
/// out on a busy machine.
Future<void> _answersUntil(WidgetTester tester, bool Function() done) async {
  final waited = Stopwatch()..start();
  while (!done() && waited.elapsed < const Duration(seconds: 30)) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 5)),
    );
    await tester.pump(Duration.zero);
  }
  await settle(tester);
}

Map<String, Object?> _sel(String name) => {
  'object': {'name': name, 'kind': 'G', 'raHours': 0.7, 'decDeg': 41.3, 'maxAltDeg': 80},
};

/// A request of the page with number [page], over the real loopback socket: the
/// status, and why not.
Future<(int, Object?)> _asks(
  WidgetTester tester,
  String page, [
  Map<String, Object?>? event,
]) async => (await tester.runAsync(
  () => HttpOverrides.runWithHttpOverrides(() async {
    final client = HttpClient();
    final request = event == null
        ? await client.getUrl(Uri.parse('${_server.baseUrl}/aracmd?page=$page'))
        : await client.postUrl(Uri.parse('${_server.baseUrl}/araevent'));
    request.headers
      ..set('x-ara-token', _server.token)
      ..set('x-ara-page', page);
    if (event != null) request.write(jsonEncode(event));
    final response = await request.close();
    final body = await utf8.decodeStream(response);
    client.close();
    return (response.statusCode, body.isEmpty ? null : (jsonDecode(body) as Map)['why']);
  }, _RealHttp()),
))!;

/// What the page that was loaded last was given in its address.
String _given(String name) => _web.loaded.last.queryParameters[name]!;

const _box = <String, Object?>{
  'on': true, 'raDeg': 10.0, 'decDeg': 41.0, 'rotationDeg': 30, 'name': 'M 31',
};

/// The app starts through its own launch, in [look].
Future<ProviderContainer> _start(
  WidgetTester tester,
  Look look, {
  int tab = kRunTabIndex,
  FakeRig? rig,
  _Clock? clock,
}) async {
  _web = NoWebView();
  WebViewPlatform.instance = _web;
  await _told(tester); // what an earlier test left
  final c = await showLook(
    tester, look, rig ?? FakeRig(),
    launch: true, tab: tab, frame: false, clock: clock?.call,
  );
  addTearDown(c.dispose); // of a case that failed: its app would go on in the next ones
  await settle(tester);
  return c;
}

void main() {
  setUpAll(() async {
    await prepareLooks();
    IOOverrides.global = _questions;
    _server = await StellariumServer.start();
  });
  tearDownAll(() => IOOverrides.global = null);
  setUp(() => SkyPageNotifier.ownWindow = false);
  tearDown(() => SkyPageNotifier.ownWindow = Platform.isLinux);

  testWidgets('one page for both looks: five switches load nothing and make no view', (
    tester,
  ) async {
    final c = await _start(tester, Look.full, tab: kPlanningTabIndex);
    expect(_native, findsOneWidget);
    final view = tester.element(_native);
    await _told(tester);
    for (var i = 0; i < 5; i++) {
      final from = c.read(simpleModeActiveProvider);
      await tester.tap(_switch);
      for (var n = 0; n < 50 && c.read(simpleModeActiveProvider) == from; n++) {
        await tester.runAsync(() => Future<void>.delayed(Duration.zero));
        await tester.pump(const Duration(milliseconds: 1));
      }
      // The frame that shows the other look shows the sky in it.
      await tester.pump();
      final simple = !from;
      expect(find.byType(SimpleShell), simple ? findsOneWidget : findsNothing);
      expect(_native.hitTestable(), findsOneWidget);
      expect(find.byKey(const Key('simple-wallpaper')), findsNothing);
      expect(find.byKey(const Key('simple-sky-loading')), findsNothing);
      expect(identical(tester.element(_native), view), isTrue);
      await settle(tester);
      final looks = (await _told(tester)).where((t) => t['type'] == 'look');
      expect(looks, [
        {'type': 'look', 'bare': simple, 'turn': i + 1},
      ]);
      expect(_web.shown, 1);
    }
    expect((_web.views, _web.loaded.length, _web.embedded), (1, 1, 1));
    await closeLook(tester, c);
  });

  for (final look in [Look.simple, Look.phone, Look.full]) {
    testWidgets('${look.title}: the page is loaded before anyone asks for the sky', (
      tester,
    ) async {
      final c = await _start(tester, look);
      expect(_web.loaded, hasLength(1));
      expect(_web.loaded.single.queryParameters['bare'], look == Look.full ? isNull : '1');
      expect(_native, findsNothing, reason: 'ready, and put away');
      expect(_nativeAnywhere, findsOneWidget);
      if (look == Look.full) {
        // Opened on another tab: Planning has it at once.
        c.read(selectedTabIndexProvider.notifier).select(kPlanningTabIndex);
        await tester.pump();
        expect(_native, findsOneWidget);
      }
      expect((_web.views, _web.loaded.length, _web.embedded), (1, 1, 1));
      await closeLook(tester, c);
    });
  }

  testWidgets('the page loads under the launch screens, with no word from the rig', (
    tester,
  ) async {
    _web = NoWebView();
    WebViewPlatform.instance = _web;
    final c = await showLook(tester, Look.simple, _SilentRig(), launch: true);
    expect(find.byType(SimpleShell), findsNothing, reason: 'the rig has not answered');
    expect(_web.loaded, hasLength(1));
    expect(_web.shown, 1);
    await closeLook(tester, c);
  });

  testWidgets('it starts on the place and the optics this device last knew', (
    tester,
  ) async {
    _web = NoWebView();
    WebViewPlatform.instance = _web;
    final folder = Directory.systemTemp.createTempSync('one_sky');
    addTearDown(() => folder.deleteSync(recursive: true));
    final c = ProviderContainer(
      overrides: [
        profileCacheServiceProvider.overrideWithValue(
          ProfileCacheService(supportDir: () async => folder),
        ),
      ],
    );
    addTearDown(c.dispose);
    await tester.runAsync(() async {
      final rig = rigAnswers();
      File('${folder.path}/profile_cache.json').writeAsStringSync(
        jsonEncode({
          'active_id': 'p',
          'sections': {
            'p': {
              'site': rig['/api/v1/profile/site'],
              'optics': {
                ...rig['/api/v1/profile/optics']! as Map,
                'focal_length_mm': 400.0,
                'sensor_width_px': 6248,
                'sensor_height_px': 4176,
                'pixel_size_um': 3.76,
              },
            },
          },
        }),
      );
      await c.read(skyPageProvider.notifier).start();
    });
    final asked = _web.loaded.single.queryParameters;
    expect((asked['lat'], asked['lon'], asked['api']), ('41.0', '-74.0', ''));
    expect((jsonDecode(asked['optics']!) as Map)['focal_length_mm'], 400);
  });

  testWidgets('night mode tints the page once it is up, and follows', (
    tester,
  ) async {
    final c = await _start(tester, Look.simple);
    await c.read(nightModeProvider.notifier).set(true);
    await settle(tester);
    expect(_web.scripts.last, contains('createElement'));
    _web.scripts.clear();
    await _says(tester, 'up');
    expect(_web.scripts.single, contains('createElement'));
    await c.read(nightModeProvider.notifier).set(false);
    await settle(tester);
    expect(_web.scripts.last, contains('el.remove()'));
    await closeLook(tester, c);
  });

  testWidgets('a page that loaded itself again hears everything once more', (
    tester,
  ) async {
    final c = await _start(tester, Look.full, tab: kPlanningTabIndex);
    await _says(tester, 'up');
    await _press(tester, _switch);
    await _told(tester);
    await _says(tester, 'up');
    final again = [for (final t in await _told(tester)) t['type']];
    expect(again, containsAll(['look', 'api', 'site', 'visibility', 'prefs']));
    expect(_web.loaded, hasLength(1));
    await closeLook(tester, c);
  });

  testWidgets('not drawn yet, it is painted under a cover; drawn, it rests offstage', (
    tester,
  ) async {
    final c = await _start(tester, Look.simple);
    c.read(planetariumReadyProvider.notifier).set(false);
    await tester.pump();
    expect(_native, findsOneWidget, reason: 'most web views draw only what is painted');
    expect(_native.hitTestable(), findsNothing, reason: 'under the cover');
    expect(find.byKey(const Key('simple-wallpaper')), findsOneWidget);
    final slot = find.ancestor(of: _native, matching: find.byType(SkySlot));
    ColoredBox cover() =>
        tester.widget<Stack>(find.descendant(of: slot, matching: find.byType(Stack)).first).children.last
            as ColoredBox;
    expect(cover().color, AraColors.bgPrimary);
    expect((await _told(tester)).where((t) => t['type'] == 'visibility').last['hidden'], isTrue);
    await _says(tester, 'ready');
    expect(_native, findsNothing);
    await closeLook(tester, c);
  });

  testWidgets('the sky is asked for before it has drawn: it fades in over the wallpaper, or cuts with reduced motion', (
    tester,
  ) async {
    final c = await _start(tester, Look.simple);
    final wallpaper = find.byKey(const Key('simple-wallpaper'));
    for (final reduced in [false, true]) {
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          FakeAccessibilityFeatures(disableAnimations: reduced);
      c.read(planetariumReadyProvider.notifier).set(false);
      await settle(tester);
      await tester.tap(find.byKey(const Key('simple-sky')));
      await tester.pump();
      expect(find.byKey(const Key('simple-sky-loading')), findsOneWidget);
      c.read(planetariumReadyProvider.notifier).set(true);
      await tester.pump();
      expect(find.byKey(const Key('simple-sky-loading')), findsNothing);
      expect(wallpaper, reduced ? findsNothing : findsOneWidget);
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pump();
      expect(wallpaper, findsNothing);
      expect(_native.hitTestable(), findsOneWidget);
      await _press(tester, find.byKey(const Key('simple-sky')));
    }
    tester.platformDispatcher.clearAccessibilityFeaturesTestValue();
    await closeLook(tester, c);
  });

  testWidgets('a framing box is put away by Switch look, at once', (tester) async {
    final c = await _start(tester, Look.full, tab: kPlanningTabIndex);
    await _says(tester, 'framing', {
      'on': true, 'raDeg': 10.0, 'decDeg': 41.0, 'rotationDeg': 30, 'name': 'M 31',
      'targetRaDeg': 10.0, 'targetDecDeg': 41.0,
    });
    expect(c.read(planFramingProvider).on, isTrue);
    unawaited(c.read(simpleModeProvider.notifier).set(true));
    await tester.pump();
    expect(c.read(planFramingProvider).on, isFalse, reason: 'not when the page gets to it');
    await closeLook(tester, c);
  });

  testWidgets('there and back before the page reads: one word, with how many switches it is', (
    tester,
  ) async {
    final c = await _start(tester, Look.simple);
    await _told(tester);
    for (final turn in [2, 4]) {
      await _press(tester, _switch);
      await _press(tester, _switch);
      expect((await _told(tester)).where((t) => t['type'] == 'look'), [
        {'type': 'look', 'bare': true, 'turn': turn},
      ]);
    }
    await closeLook(tester, c);
  });

  testWidgets('a framing the page said before it heard of the switch is an old one', (
    tester,
  ) async {
    final c = await _start(tester, Look.full, tab: kPlanningTabIndex);
    await _press(tester, _switch);
    for (final type in ['framing', 'rotateCamera']) {
      await _says(tester, type, {..._box, 'turn': 0});
      expect(c.read(planFramingProvider).on, isFalse, reason: type);
    }
    expect(c.read(skyAtlasModeProvider), isNot(SkyAtlasMode.rotateCamera));
    await _says(tester, 'framing', {..._box, 'turn': 1});
    expect(c.read(planFramingProvider).on, isTrue);
    await closeLook(tester, c);
  });

  testWidgets("a pick in Simple Mode stays its own through the full UI and back", (
    tester,
  ) async {
    final c = await _start(tester, Look.simple);
    await _says(tester, 'selection', _sel('M 31'));
    await _press(tester, _switch);
    await _press(tester, _switch);
    expect(c.read(planetariumSelectionProvider)?.name, 'M 31');
    await closeLook(tester, c);
  });

  // M 31's place for the sky, and one that never rises at 41 N, the rig's site.
  Map<String, Object?> standing(double decDeg, {required double altDeg, bool again = false}) => {
    'object': {..._sel('M 31')['object']! as Map, 'decDeg': decDeg, 'altDeg': altDeg},
    if (again) 'again': true,
  };
  // The shutter is greyed out while its tap only says why not.
  bool canStart(WidgetTester tester) =>
      tester
          .widget<Icon>(
            find.descendant(
              of: find.byKey(const Key('simple-shutter')),
              matching: find.byType(Icon),
            ),
          )
          .color ==
      AraColors.textPrimary;

  for (final (who, pick) in <(String, Future<void> Function(WidgetTester, ProviderContainer))>[
    ('tapped in the sky', (tester, c) => _says(tester, 'selection', standing(-80, altDeg: 43))),
    ('made in the app', (tester, c) async {
      c.read(planetariumSelectionProvider.notifier).set(
        PlanetariumSelection.tryFromJson(standing(-80, altDeg: 43)['object']),
      );
      await settle(tester);
    }),
  ]) {
    testWidgets('a pick $who that was up then, and is not now: after the full UI, Plan does not start it', (
      tester,
    ) async {
      final c = await _start(tester, Look.simple);
      await pick(tester, c);
      c.read(simpleShowingProvider.notifier).pick(SimpleModeScreen.plan);
      await settle(tester);
      expect(canStart(tester), isTrue);
      await _press(tester, _switch);
      await _press(tester, _switch);
      final sel = c.read(planetariumSelectionProvider)!;
      expect((sel.name, sel.belowHorizon, sel.neverRises), ('M 31', true, true));
      expect(canStart(tester), isFalse);
      await closeLook(tester, c);
    });
  }

  testWidgets('a pick stands anew at the next site, in either look', (tester) async {
    final c = await _start(tester, Look.simple);
    final page = c.read(skyPageProvider.notifier);
    Map<String, Object?> at(double lat) => siteCommandFor(
      SiteLocation(latitudeDeg: lat, longitudeDeg: 149, elevationM: 0),
    );
    await _says(tester, 'selection', standing(80, altDeg: 43));
    page.tell(at(-35));
    await settle(tester);
    expect(c.read(planetariumSelectionProvider)!.neverRises, isTrue);
    await _press(tester, _switch);
    page.tell(at(60));
    await settle(tester);
    expect(c.read(planetariumSelectionProvider)!.belowHorizon, isFalse);
    expect(c.read(planetariumSelectionProvider)!.maxAltDeg, 70);
    await closeLook(tester, c);
  });

  testWidgets('a rise that has passed is not believed: the app works out the next one, where the sky stands', (
    tester,
  ) async {
    final clock = _Clock();
    final c = await _start(tester, Look.simple, clock: clock);
    // 12 h from M 31 in the sky, low in the south: down now, and it comes up there.
    final ra = (localSiderealTimeDeg(clock.now, -74) / 15 + 12) % 24;
    Map<String, Object?> down(Duration? rise) => {
      'object': {
        ...standing(-10, altDeg: -50)['object']! as Map, 'raHours': ra, 'maxAltDeg': 39,
        if (rise != null) 'riseMs': clock.now.add(rise).millisecondsSinceEpoch,
      },
    };
    DateTime rise() => c.read(planetariumSelectionProvider)!.rise!;
    await _says(tester, 'selection', down(const Duration(hours: 3)));
    expect(rise(), clock.now.add(const Duration(hours: 3)).toLocal(), reason: 'still to come: the page knows best');
    for (final passed in [const Duration(hours: -9), Duration.zero, null]) {
      await _says(tester, 'selection', down(passed));
      // Ten degrees south of the equator it is up for less than 12 h.
      expect(
        rise().difference(clock.now).inMinutes / 60,
        inInclusiveRange(6, 7.5),
        reason: '$passed',
      );
      expect(c.read(planetariumSelectionProvider)!.altDeg, -50);
    }
    await closeLook(tester, c);
  });

  testWidgets('a kept pick where no site is known is not taken for up', (tester) async {
    _web = NoWebView();
    WebViewPlatform.instance = _web;
    final c = await showLook(tester, Look.simple, _SilentRig(), launch: true);
    await _says(tester, 'selection', standing(80, altDeg: 80));
    expect(c.read(planetariumSelectionProvider)!.belowHorizon, isFalse);
    await c.read(simpleModeProvider.notifier).set(false);
    await settle(tester);
    expect(c.read(planetariumSelectionProvider)!.altDeg, isNull);
    await closeLook(tester, c);
  });

  testWidgets('what the page says again of its pick is taken, and is never a new pick', (tester) async {
    final c = await _start(tester, Look.simple);
    await _says(tester, 'selection', standing(41.3, altDeg: 43));
    await _says(tester, 'selection', standing(41.3, altDeg: -5, again: true));
    expect(c.read(planetariumSelectionProvider)!.altDeg, -5);
    c.read(planetariumSelectionProvider.notifier).set(null); // it went into the queue
    await _says(tester, 'selection', standing(41.3, altDeg: -5, again: true));
    expect(c.read(planetariumSelectionProvider), isNull);
    await closeLook(tester, c);
  });

  testWidgets('each look sends its gotos to the one page, once, after any number of switches', (
    tester,
  ) async {
    final c = await _start(tester, Look.full, tab: kPlanningTabIndex);
    for (var i = 0; i < 3; i++) {
      await _told(tester);
      final goto = {'type': 'goto', 'ra': 10.0 + i, 'dec': 41.0, 'name': 'M 31'};
      c.read(planetariumCommandProvider.notifier).send(goto);
      await settle(tester);
      expect((await _told(tester)).where((t) => t['type'] == 'goto'), [goto]);
      await _press(tester, _switch);
    }
    await closeLook(tester, c);
  });

  testWidgets('the rig, its site and its optics reach the page; the same again is not said twice', (
    tester,
  ) async {
    final c = await _start(tester, Look.full, tab: kPlanningTabIndex);
    final told = await _told(tester);
    Map<String, Object?> last(String type) =>
        told.lastWhere((t) => t['type'] == type);
    expect(_web.loaded.single.queryParameters['api'], 'http://rig.test:5555');
    expect(last('site')['lat'], 41.0);
    await _press(tester, _switch);
    final again = [for (final t in await _told(tester)) t['type']];
    expect(again, isNot(anyOf(contains('api'), contains('site'), contains('optics'))));
    expect(_web.loaded, hasLength(1));
    await closeLook(tester, c);
  });

  for (final (why, says) in [
    ('look', 'you switched look first'),
    ('rig', 'the rig changed first'),
    ('site', 'the site changed first'),
    ('late', 'it waited too long for an answer'),
    ('page', 'the sky had to load again'),
  ]) {
    testWidgets('a move the page dropped ($why) is told in the look that shows', (
      tester,
    ) async {
      final c = await _start(tester, Look.full, tab: kPlanningTabIndex);
      for (final name in ['M 31', 'M 13']) {
        await _says(tester, 'moveDropped', {'what': 'GoTo', 'name': name, 'why': why});
        expect(find.text('GoTo $name was not sent, because $says.'), findsOneWidget);
        expect(c.read(skyUnsentProvider), isNull, reason: 'told once');
        await _press(tester, _switch);
      }
      await closeLook(tester, c);
    });
  }

  testWidgets('a move dropped while no look is open is kept for the next one', (
    tester,
  ) async {
    _web = NoWebView();
    WebViewPlatform.instance = _web;
    final c = await showLook(tester, Look.simple, _SilentRig(), launch: true);
    await _says(tester, 'moveDropped', {'what': 'Home', 'name': '', 'why': 'rig'});
    expect(c.read(skyUnsentProvider), (what: 'Home', why: 'rig'));
    await closeLook(tester, c);
  });

  // The app knows which move waits in the page, and has the last word before it goes.
  var sites = 0;
  // The page reads what it was told: the last site it heard of is its own.
  Future<void> reads(WidgetTester tester) async {
    sites = int.parse(_given('sites'));
    for (final t in await _told(tester)) {
      if (t['type'] == 'site') sites = t['sites']! as int;
    }
  }

  Map<String, Object?> goto(int id, {int turn = 0}) => {
    'id': id, 'what': 'GoTo', 'name': 'M 31', 'turn': turn, 'api': 'http://rig.test:5555',
    'sites': sites,
  };
  final toldOfIt = find.textContaining('GoTo M 31 was not sent');

  testWidgets('a move goes when nothing changed since the press, once', (tester) async {
    final c = await _start(tester, Look.full, tab: kPlanningTabIndex);
    await reads(tester);
    await _says(tester, 'move', goto(1));
    expect(await _asks(tester, _given('page'), {'type': 'unparkNow', 'id': 1}), (200, null));
    expect(await _asks(tester, _given('page'), {'type': 'moveNow', 'id': 1}), (200, null));
    expect(await _asks(tester, _given('page'), {'type': 'moveNow', 'id': 1}), (409, ''));
    // Sent: a page that ends now takes nothing with it.
    await _says(tester, 'lost');
    expect(toldOfIt, findsNothing);
    await closeLook(tester, c);
  });

  for (final (what, change, why) in <(String, Future<void> Function(WidgetTester, ProviderContainer), String)>[
    ('the look changed', (tester, c) => _press(tester, _switch), 'look'),
    ('the rig changed', _otherRig, 'rig'),
    ('the site changed', (tester, c) async => c.read(skyPageProvider.notifier).tell(
      siteCommandFor(const SiteLocation(latitudeDeg: -35, longitudeDeg: 20, elevationM: 0))), 'site'),
    ('Emergency Stop was pressed', (tester, c) async => c.read(localEmergencyStopProvider.notifier).pressed(), ''),
    ('another object was pressed', (tester, c) => _says(tester, 'move', goto(2)), ''),
  ]) {
    testWidgets('a move does not go when $what, read by the page or not', (tester) async {
      final c = await _start(tester, Look.full, tab: kPlanningTabIndex);
      await reads(tester);
      await _says(tester, 'move', goto(1));
      await change(tester, c);
      expect(await _asks(tester, _given('page'), {'type': 'unparkNow', 'id': 1}), (409, why));
      expect(await _asks(tester, _given('page'), {'type': 'moveNow', 'id': 1}), (409, ''));
      await closeLook(tester, c);
    });

    testWidgets('a move does not go when $what after its unpark', (tester) async {
      final c = await _start(tester, Look.full, tab: kPlanningTabIndex);
      await reads(tester);
      await _says(tester, 'move', goto(1));
      expect(await _asks(tester, _given('page'), {'type': 'unparkNow', 'id': 1}), (200, null));
      await change(tester, c);
      expect(await _asks(tester, _given('page'), {'type': 'moveNow', 'id': 1}), (409, why));
      await closeLook(tester, c);
    });
  }

  // The time passes on the clock and not for the app's timers: a device that slept.
  testWidgets('a move pressed more than 30 s ago does not go, a Slew anyway counts from its question', (
    tester,
  ) async {
    final clock = _Clock();
    final c = await _start(tester, Look.full, tab: kPlanningTabIndex, clock: clock);
    await reads(tester);
    final page = _given('page');
    Future<(int, Object?)> goes(int id) => _asks(tester, page, {'type': 'moveNow', 'id': id});
    for (final (id, waited, answer) in [
      // A slow rig: 15 s for the run check and 8 s for the unpark are what the app
      // allows for them elsewhere.
      (1, const Duration(seconds: 29), (200, null)),
      (2, const Duration(seconds: 31), (409, 'late')),
      (3, const Duration(hours: 8), (409, 'late')),
      (4, const Duration(minutes: -5), (409, 'late')), // the clock was set
    ]) {
      await _says(tester, 'move', goto(id));
      clock.now = clock.now.add(waited);
      expect(await goes(id), answer, reason: '$waited');
    }
    await _says(tester, 'move', goto(5));
    clock.now = clock.now.add(const Duration(seconds: 29));
    await _says(tester, 'move', goto(5)); // a run was found: the page asks
    clock.now = clock.now.add(const Duration(seconds: 18));
    expect(await goes(5), (200, null));
    await closeLook(tester, c);
  });

  testWidgets('a move that waits 30 s: the page is told to drop it, and no sooner, nor one that is over', (
    tester,
  ) async {
    final c = await _start(tester, Look.full, tab: kPlanningTabIndex);
    await reads(tester);
    Future<List<Object?>> late(int seconds) async {
      final told = <Object?>[];
      for (var i = 0; i < seconds; i++) {
        await tester.pump(const Duration(seconds: 1));
        told.addAll([for (final t in await _told(tester)) if (t['type'] == 'late') t['id']]);
      }
      return told;
    }

    await _says(tester, 'move', goto(1));
    expect(await late(29), isEmpty);
    expect(await late(2), [1]);
    for (final (how, over) in <(String, Future<void> Function())>[
      ('sent', () => _asks(tester, _given('page'), {'type': 'moveNow', 'id': 2})),
      ('over', () => _says(tester, 'moveOver', goto(2))),
      ('stopped', () async => c.read(localEmergencyStopProvider.notifier).pressed()),
    ]) {
      await _says(tester, 'move', goto(2));
      await over();
      expect(await late(35), isEmpty, reason: how);
    }
    await closeLook(tester, c);
  });

  testWidgets('an older move that ends does not take the newer one away', (tester) async {
    final c = await _start(tester, Look.full, tab: kPlanningTabIndex);
    await reads(tester);
    for (final (id, how) in [(2, 'moveOver'), (4, 'moveDropped')]) {
      await _says(tester, 'move', goto(id));
      await _says(tester, how, {...goto(id - 1), 'why': 'look'});
      expect(await _asks(tester, _given('page'), {'type': 'moveNow', 'id': id}), (200, null), reason: how);
    }
    await closeLook(tester, c);
  });

  testWidgets('the page has what to say when the app does not answer, in the language of the app', (
    tester,
  ) async {
    final c = await _start(tester, Look.simple);
    expect(_given('noAnswer'), '{what} was not sent, because the app did not answer.');
    c.read(appLocaleProvider.notifier).set(const Locale('pt', 'BR'));
    await _press(tester, find.byKey(const Key('simple-sky')));
    await _says(tester, 'lost');
    await _answersUntil(tester, () => _web.loaded.length > 1);
    expect(_web.loaded, hasLength(2));
    expect(_given('noAnswer'), '{what} não foi enviado, porque o app não respondeu.');
    await closeLook(tester, c);
  });

  for (final (how, end) in <(String, Future<void> Function(WidgetTester))>[
    ('was killed', (tester) async => _web.fail(WebViewProcessRecovery.recreate)),
    ('lost its graphics', (tester) => _says(tester, 'lost')),
    ('stopped answering', (tester) async {
      // In small steps: the wait for the server's answer is on this clock.
      for (var i = 0; i < 60 && _web.closed.isEmpty; i++) {
        await tester.pump(const Duration(milliseconds: 500));
      }
      await _serverAnswers(tester);
    }),
    ('loaded itself again', (tester) async {
      await _says(tester, 'up');
    }),
  ]) {
    testWidgets('a page that $how with a move that waits: the person is told, once', (tester) async {
      final c = await _start(tester, Look.full, tab: kPlanningTabIndex);
      await reads(tester);
      final told = <SkyUnsent>[];
      c.listen(skyUnsentProvider, (_, next) {
        if (next != null) told.add(next);
      });
      await _says(tester, 'up');
      await _told(tester);
      await _says(tester, 'move', goto(2));
      expect(told, isEmpty);
      await end(tester);
      await settle(tester);
      expect(told, hasLength(1));
      await _says(tester, 'lost');
      expect(told, [(what: 'GoTo M 31', why: 'page')]);
      await closeLook(tester, c);
    });
  }

  testWidgets('a page that ends after its move was over tells nothing more', (tester) async {
    final c = await _start(tester, Look.full, tab: kPlanningTabIndex);
    await reads(tester);
    final told = <SkyUnsent>[];
    c.listen(skyUnsentProvider, (_, next) {
      if (next != null) told.add(next);
    });
    for (final (how, says) in [('moveOver', 0), ('moveDropped', 1)]) {
      await _says(tester, 'move', goto(1));
      await _says(tester, how, {...goto(1), 'why': 'look'});
      await _says(tester, 'lost');
      expect(told, hasLength(says), reason: how);
    }
    await closeLook(tester, c);
  });

  testWidgets('each page has its own number and the switches so far; the one before it is refused', (tester) async {
    final c = await _start(tester, Look.full, tab: kPlanningTabIndex);
    expect(_given('turn'), '0');
    for (var i = 0; i < 3; i++) {
      await _press(tester, _switch);
    }
    final first = _given('page');
    expect((await _asks(tester, first)).$1, 200);
    await _press(tester, _switch);
    await _says(tester, 'lost');
    await _answersUntil(tester, () => _web.loaded.length > 1);
    expect(_web.loaded, hasLength(2));
    expect(_given('turn'), '4');
    expect(_given('page'), isNot(first));
    expect((await _asks(tester, _given('page'))).$1, 200, reason: 'its own number is the one that counts');
    expect((await _asks(tester, first)).$1, 410);
    await closeLook(tester, c);
  });

  testWidgets('a page that is gone is refused also while no other has its place', (tester) async {
    final c = await _start(tester, Look.simple);
    expect((await _asks(tester, _given('page'))).$1, 200);
    _web.fail(WebViewProcessRecovery.recreate);
    await settle(tester);
    expect(_web.loaded, hasLength(1), reason: 'nobody asks for the sky');
    expect((await _asks(tester, _given('page'))).$1, 410);
    await closeLook(tester, c);
  });

  testWidgets('Create Run makes no run for another look or rig than it was pressed in', (
    tester,
  ) async {
    final rig = FakeRig();
    final c = await _start(tester, Look.full, tab: kPlanningTabIndex, rig: rig);
    Future<List<String>> create(int turn, String api) async {
      rig.told.clear();
      await _says(tester, 'addToSequence', {
        'raDeg': 10.0, 'decDeg': 41.0, 'name': 'M 31', 'turn': turn, 'api': api,
      });
      return [for (final path in rig.told) if (path.contains('/sequences')) path];
    }

    expect(await create(0, 'http://other.test:5555'), isEmpty);
    expect(find.textContaining('Create Run M 31 was not sent'), findsOneWidget);
    expect(await create(1, 'http://rig.test:5555'), isEmpty);
    expect(await create(0, 'http://rig.test:5555'), isNotEmpty);
    await closeLook(tester, c);
  });

  testWidgets('a second Create Run of a target on its way to a run that starts adds nothing; another target is added too', (
    tester,
  ) async {
    final queue = {
      'id': 'queue',
      'name': 'M 1',
      'body': buildImagingRunBody(
        raDeg: 83.6, decDeg: 22, targetName: 'M 1', exposureSeconds: 60, frameCount: 10,
      ),
    };
    Map<String, Object?> run(String state) => {
      'sequence_id': 'queue', 'run_id': 'x', 'state': state,
    };
    const state = '/api/v1/sequences/queue/state', items = '/api/v1/sequences/queue/run/items';
    final rig = FakeRig({'/api/v1/sequences/queue': queue, state: run('starting')})
      ..replies[items] = queue;
    final c = await _start(tester, Look.full, tab: kPlanningTabIndex, rig: rig);
    c.read(selectedSequenceIdProvider.notifier).select('queue');
    await settle(tester);
    rig.told.clear();
    Future<void> create(String name, double decDeg) => _says(tester, 'addToSequence', {
      'raDeg': 10.0, 'decDeg': decDeg, 'name': name, 'turn': 0, 'api': 'http://rig.test:5555',
    });

    await create('M 31', 41);
    await create('M 31', 41);
    await create('M 33', 30.7);
    expect(rig.told, isEmpty, reason: 'precondition: the run is still starting');
    rig.answers[state] = run('running');
    await settle(tester);
    await settle(tester);
    expect(rig.told, [items, items]);
    expect(jsonEncode(rig.sent[items]), contains('M 33'));
    // It is on the rig now: pressed again, the target is added again.
    await create('M 31', 41);
    expect(rig.told, [items, items, items]);
    await closeLook(tester, c);
  });

  testWidgets("on an upright phone the page's own card takes the place of the object's", (tester) async {
    final c = await _start(tester, Look.phone);
    await _says(tester, 'ready');
    await _press(tester, find.byKey(const Key('simple-sky')));
    await _says(tester, 'selection', _sel('M 31'));
    final object = find.byKey(const Key('simple-sky-image-this'));
    expect(object, findsOneWidget);
    await _says(tester, 'card', {'open': 'frame'});
    expect(object, findsNothing);
    await _says(tester, 'card', {'open': ''});
    expect(object, findsOneWidget, reason: 'the page closed its card');
    await _says(tester, 'card', {'open': 'time'});
    expect(object, findsNothing);
    await _says(tester, 'up');
    expect(object, findsOneWidget, reason: 'a page that loads has no card open');
    await _says(tester, 'card', {'open': 'layers'});
    await _says(tester, 'lost');
    expect(c.read(skyPageCardProvider), isNull, reason: 'its card went with the page');
    await closeLook(tester, c);
  });

  testWidgets("on an upright phone the Framing card's Image this opens Plan, in the look and for the rig it was pressed in only", (tester) async {
    final c = await _start(tester, Look.phone);
    await _says(tester, 'ready');
    await _press(tester, find.byKey(const Key('simple-sky')));
    await _says(tester, 'selection', _sel('M 31'));
    await _says(tester, 'card', {'open': 'frame'});
    final plan = find.byType(SimpleRunSheet);
    for (final stale in [{'turn': 1}, {'turn': 0, 'api': 'http://other.test:5555'}]) {
      await _says(tester, 'imageThis', stale);
      expect(plan, findsNothing, reason: '$stale');
    }
    await _says(tester, 'imageThis', {'turn': 0});
    expect(plan, findsOneWidget);
    await closeLook(tester, c);
  });

  for (final look in [Look.simple, Look.full]) {
    testWidgets("${look.title}: the page's own Stop that failed says so until one works (#2500)", (tester) async {
      const abort = '/api/v1/equipment/telescope/abort';
      final rig = FakeRig();
      final c = await _start(tester, look, rig: rig);
      final api = c.read(activeServerProvider)!.baseUrl;
      final words = find.textContaining('The mount may still move');
      final again = find.text('Send again').hitTestable();
      await _says(tester, 'mountStop', {
        'ok': false, 'api': api, 'status': 409, 'answer': {'detail': 'The mount said no.'},
      });
      await tester.pump(const Duration(minutes: 10));
      await settle(tester);
      expect(words, findsOneWidget);
      expect(find.textContaining('The mount said no.'), findsOneWidget);
      await _says(tester, 'mountStop', {'ok': true, 'api': 'http://other.test:5555'});
      expect(words, findsOneWidget, reason: "another rig's mount");
      await _says(tester, 'mountStop', {'ok': true, 'api': api});
      expect(words, findsNothing);
      // Lost on the way: no status.
      await _says(tester, 'mountStop', {'ok': false, 'api': api});
      expect(words, findsOneWidget);
      expect(rig.told, isNot(contains(abort)));
      await _press(tester, again);
      expect(rig.told, contains(abort));
      expect(words, findsNothing);
      await closeLook(tester, c);
    });
  }

  testWidgets('Emergency Stop takes a move that waits in the page away', (tester) async {
    final c = await _start(tester, Look.simple);
    await _told(tester);
    c.read(localEmergencyStopProvider.notifier).pressed();
    await settle(tester);
    expect(await _told(tester), contains(equals({'type': 'stopped'})));
    await closeLook(tester, c);
  });

  testWidgets("another rig does not get the last one's optics and camera box, nor does a page that loads then", (
    tester,
  ) async {
    // Rigs that say nothing: what goes, goes with the last one.
    final c = await _start(tester, Look.simple, rig: _SilentRig());
    final page = c.read(skyPageProvider.notifier);
    page.tell(const {
      'type': 'optics', 'focal_length_mm': 400, 'reducer_factor': 1,
      'sensor_width_px': 6000, 'sensor_height_px': 4000, 'pixel_size_um': 3.76,
    });
    page.tell(const {
      'type': 'scopeBox', 'ra': 10, 'dec': 41, 'paDeg': 0, 'fovWDeg': 1, 'fovHDeg': 1,
    });
    await _told(tester);
    await _otherRig(tester, c);
    final told = [for (final t in await _told(tester)) t['type']];
    expect(told, containsAllInOrder(['api', 'optics']));
    expect(told, contains('scopeBox'));
    await _says(tester, 'lost');
    page.want(true);
    await settle(tester);
    page.want(false);
    await _answersUntil(tester, () => _web.loaded.length > 1);
    expect(_web.loaded, hasLength(2));
    expect(
      jsonDecode(_web.loaded.last.queryParameters['optics']!),
      isNot(contains('focal_length_mm')),
    );
    expect(
      (await _told(tester)).where((t) => t['type'] == 'scopeBox').last,
      {'type': 'scopeBox', 'clear': true},
    );
    await closeLook(tester, c);
  });

  testWidgets("a profile whose optics are not set takes the last profile's away", (tester) async {
    final c = await _start(tester, Look.full, tab: kPlanningTabIndex);
    final optics = c.read(opticsSettingsProvider.notifier);
    OpticsSettings of(double focalLengthMm) => OpticsSettings(
      focalLengthMm: focalLengthMm, reducerFactor: 1, sensorWidthPx: 6000,
      sensorHeightPx: 4000, pixelSizeUm: 3.76, apertureMm: 80, telescopeName: '',
    );
    for (final (focal, says) in [(400.0, contains('focal_length_mm')), (0.0, {'type': 'optics'})]) {
      await _told(tester);
      // ignore: invalid_use_of_protected_member, invalid_use_of_visible_for_testing_member
      optics.state = LoadedSection(value: of(focal), source: SectionSource.rig);
      await settle(tester);
      expect((await _told(tester)).where((t) => t['type'] == 'optics').last, says);
    }
    await closeLook(tester, c);
  });

  // The notifier and its page live as long as the app. A new field here fails
  // until somebody has decided what becomes of it; the page's own are listed in
  // tool/page_logic/page_state.test.js.
  test('what the sky page state remembers, and what becomes of it', () {
    const fates = {
      // The last word on each thing. A look and a profile say theirs anew; another
      // rig takes optics and scopeBox away; a page that loads again hears it all.
      '_now': 'look, rig, profile: replaced; dead page: said again',
      // On Linux _now's cover is _cover, as it is from the page's _window.
      '_cover': 'as the cover in _now', '_window': 'said again when it moves',
      '_edge': 'never written',
      '_turn': 'look: counted on; else kept, and in the new page\'s address',
      '_sites': 'another site: counted on; else kept, and in the new page\'s address',
      '_rig': 'rig: replaced; else kept',
      // Of the person's doings. The pick and the framing box are providers of their
      // own: the box ends with a look, the pick stands anew (look, rig, profile),
      // both end with the page.
      '_pressed': 'goes with _move', '_late': 'runs while _move waits',
      '_longest': 'never written',
      '_move': 'look, rig, profile: the page drops it, or _refuses; dead page: told, cleared',
      // The page that is up.
      '_up': 'dead page: cleared', '_dead': 'dead page: set until one loads',
      '_server': 'kept; dead page: a new one when it answers no more',
      '_events': 'goes with _server',
      '_tries': 'look, ready, and the sky asked for again: cleared',
      '_polls': 'watch on the page: counts on', '_silent': 'dead page, sky asked for: cleared',
      '_watch': 'runs while the sky is asked for',
      '_wanted': 'said by the look that shows', '_shown': 'said by the look that shows',
      // The app's.
      '_started': 'kept', '_layers': 'kept', '_toSequence': 'kept', '_lastDebugLine': 'kept',
      '_tick': 'never written', '_tint': 'never written', '_noTint': 'never written',
    };
    final source = File('lib/state/sky_atlas/sky_page_state.dart').readAsStringSync();
    final body = source.substring(
      source.indexOf('class SkyPageNotifier'),
      source.indexOf('class _OnResume'),
    );
    final fields = {
      for (final line in body.split('\n'))
        if (RegExp(r'^  \w').hasMatch(line))
          for (final name in RegExp(r' (_\w+)(?:;| =(?!>))').allMatches(line)) name[1],
    };
    expect(fields, fates.keys.toSet());
  });

  testWidgets('the page hears of another rig at once, the launch screens up or not', (
    tester,
  ) async {
    for (final rig in [FakeRig(), _SilentRig()]) {
      _web = NoWebView();
      WebViewPlatform.instance = _web;
      final c = await showLook(tester, Look.simple, rig, launch: true);
      await settle(tester);
      await _told(tester);
      await _otherRig(tester, c);
      expect(
        await _told(tester),
        contains(equals({'type': 'api', 'url': 'http://other.test:5555'})),
      );
      await closeLook(tester, c);
    }
  });

  testWidgets("a page that takes a dead one's place hears how far the app's cards cover it", (tester) async {
    final c = await _start(tester, Look.simple);
    await _says(tester, 'ready');
    await _press(tester, find.byKey(const Key('simple-sky')));
    await _told(tester);
    _web.fail(WebViewProcessRecovery.recreate);
    await settle(tester);
    await _answersUntil(tester, () => _web.loaded.length > 1);
    expect([for (final t in await _told(tester)) t['type']], contains('cover'));
    await closeLook(tester, c);
  });

  testWidgets('a page the system killed while it was put away loads again when it is asked for', (
    tester,
  ) async {
    final c = await _start(tester, Look.simple);
    await _says(tester, 'ready');
    await _says(tester, 'selection', _sel('M 31'));
    await _says(tester, 'framing', _box);
    expect(c.read(planFramingProvider).on, isTrue);
    expect(c.read(planetariumSelectionProvider)?.name, 'M 31');
    _web.fail(WebViewProcessRecovery.recreate);
    await settle(tester);
    // No plan is made from a box nobody sees.
    expect(c.read(planFramingProvider), PlanFraming.none);
    expect(c.read(planetariumSelectionProvider), isNull);
    expect(_web.closed, isEmpty, reason: 'loading anything there would start a process again');
    expect(c.read(planetariumReadyProvider), isFalse);
    expect(_web.shown, 0);
    expect(_web.loaded, hasLength(1), reason: 'not behind the picture');
    await _press(tester, find.byKey(const Key('simple-sky')));
    await _answersUntil(tester, () => _web.loaded.length > 1);
    expect((_web.views, _web.loaded.length, _web.shown), (2, 2, 1));
    expect(_web.loaded.last.queryParameters['api'], 'http://rig.test:5555');
    expect(_web.loaded.last.queryParameters['lat'], '41.0');
    await _says(tester, 'up');
    await _says(tester, 'ready');
    expect(_native, findsOneWidget);
    await closeLook(tester, c);
  });

  testWidgets('a page that is dead already does not die again: what was picked since stays', (tester) async {
    final c = await _start(tester, Look.simple);
    await _says(tester, 'ready');
    _web.fail(WebViewProcessRecovery.recreate);
    await settle(tester);
    await _says(tester, 'selection', _sel('M 13')); // as Plan's own list picks
    await _says(tester, 'lost'); // on its way when the page ended
    expect(c.read(planetariumSelectionProvider)?.name, 'M 13');
    await closeLook(tester, c);
  });

  testWidgets('a page that died in view loads again at once, and one that keeps dying is given up', (
    tester,
  ) async {
    final c = await _start(tester, Look.full, tab: kPlanningTabIndex);
    for (var i = 2; i <= 4; i++) {
      await _says(tester, 'lost');
      expect(_web.loaded, hasLength(i));
      expect(_web.closed, [for (var n = 1; n < i; n++) n], reason: 'one sky engine, not two');
      // The old page's web process ends after it: no word about the new one.
      _web.fail(WebViewProcessRecovery.recreate, view: i - 1);
      await settle(tester);
      expect(_web.loaded, hasLength(i));
    }
    await _says(tester, 'lost');
    await _answersUntil(tester, () => _web.loaded.length > 3);
    expect(_web.loaded, hasLength(4));
    expect(_web.closed, [1, 2, 3, 4]);
    expect(find.text('Planetarium unavailable'), findsOneWidget);
    expect(_web.shown, 0);
    await closeLook(tester, c);
  });

  for (final (how, again) in <(String, Future<void> Function(WidgetTester, ProviderContainer))>[
    ('the sky is opened again', (tester, c) async {
      for (final tab in [kRunTabIndex, kPlanningTabIndex]) {
        c.read(selectedTabIndexProvider.notifier).select(tab);
        await settle(tester);
      }
    }),
    ('the look changes', (tester, c) => _press(tester, _switch)),
    ('the app comes back', (tester, c) => _awayAndBack(tester)),
  ]) {
    testWidgets('a sky that was given up is tried again when $how', (tester) async {
      final c = await _start(tester, Look.full, tab: kPlanningTabIndex);
      for (var i = 0; i < 4; i++) {
        await _says(tester, 'lost');
      }
      expect(find.text('Planetarium unavailable'), findsOneWidget);
      await again(tester, c);
      expect(find.text('Planetarium unavailable'), findsNothing);
      await _answersUntil(tester, () => _web.loaded.length > 4);
      expect((_web.loaded.length, _web.shown), (5, 1));
      // With as many tries as the first time.
      await _says(tester, 'lost');
      await _answersUntil(tester, () => _web.loaded.length > 5);
      expect(_web.loaded, hasLength(6));
      await closeLook(tester, c);
    });
  }

  testWidgets('a local server the system took away is replaced when the app comes back, and the page loads there', (
    tester,
  ) async {
    final c = await _start(tester, Look.full, tab: kPlanningTabIndex);
    await _told(tester);
    final before = _web.loaded.single;
    final asked = _questions.asked;
    await _awayAndBack(tester);
    expect(_questions.asked, asked + 1, reason: 'is the local server still there?');
    await _serverAnswers(tester);
    expect(_web.loaded, hasLength(1), reason: 'it answers: nothing to do');
    c.read(planetariumCommandProvider.notifier).send({'type': 'search', 'q': 'M 31'});
    await settle(tester);
    await tester.runAsync(() => _server.loseSocket());
    await _awayAndBack(tester);
    await _answersUntil(tester, () => _web.loaded.length > 1);
    expect(_web.loaded, hasLength(2));
    _server = (await tester.runAsync(StellariumServer.start))!;
    expect(_web.loaded.last.origin, _server.baseUrl);
    expect(_web.loaded.last.origin, isNot(before.origin));
    expect(
      (await _told(tester)).where((t) => t['type'] == 'search'),
      hasLength(1),
      reason: 'what it was asked meanwhile is still done',
    );
    await _says(tester, 'ready');
    expect(c.read(planetariumReadyProvider), isTrue, reason: 'and it is listened to');
    await closeLook(tester, c);
    await _freshServer(tester);
  });

  testWidgets('a page whose local server is gone is over the moment the app comes back, the sky shown or not', (
    tester,
  ) async {
    final c = await _start(tester, Look.simple);
    await _says(tester, 'ready');
    await _says(tester, 'selection', _sel('M 31'));
    await tester.runAsync(() => _server.loseSocket());
    await _awayAndBack(tester);
    await _answersUntil(tester, () => !c.read(planetariumReadyProvider));
    expect(c.read(planetariumReadyProvider), isFalse);
    expect(c.read(planetariumSelectionProvider), isNull);
    expect(_web.closed, [1]);
    expect(_web.loaded, hasLength(1), reason: 'nobody asks for the sky');
    await closeLook(tester, c);
    await _freshServer(tester);
  });

  testWidgets('a page in view that stops asking loads again after 20 s; a living one does not', (
    tester,
  ) async {
    final c = await _start(tester, Look.full, tab: kPlanningTabIndex);
    for (var i = 0; i < 12; i++) {
      await _told(tester); // it asks
      await tester.pump(const Duration(seconds: 5));
    }
    expect(_web.loaded, hasLength(1));
    await tester.pump(const Duration(seconds: 5));
    await tester.pump(const Duration(seconds: 5));
    await tester.pump(const Duration(seconds: 5));
    await tester.pump(const Duration(seconds: 5));
    await _answersUntil(tester, () => _web.loaded.length > 1);
    expect(_web.loaded, hasLength(2));
    await closeLook(tester, c);
  });

  testWidgets('on Linux the native window loads the page once, and is out of the way while the look changes', (
    tester,
  ) async {
    SkyPageNotifier.ownWindow = true;
    final calls = <MethodCall>[];
    const channel = MethodChannel('org.openastro.openastroara/planetarium');
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, (_) async => null));
    final c = await _start(tester, Look.full, tab: kPlanningTabIndex);
    bool visible() =>
        (calls.lastWhere((c) => c.method == 'setVisible').arguments as Map)['visible'] as bool;
    Rect place() {
      final a = calls.lastWhere((c) => c.method == 'setBounds').arguments as Map;
      return Rect.fromLTWH(a['x'], a['y'], a['width'], a['height']);
    }

    expect(visible(), isTrue);
    for (var i = 0; i < 4; i++) {
      calls.clear();
      await tester.tap(_switch);
      // The frame in which the look changes: hidden in it, not after it.
      for (var n = 0; n < 50 && calls.isEmpty; n++) {
        await tester.runAsync(() => Future<void>.delayed(Duration.zero));
        await tester.pump(const Duration(milliseconds: 10));
      }
      expect((calls.first.method, (calls.first.arguments as Map)['visible']), ('setVisible', false));
      await settle(tester);
      expect(visible(), isTrue);
      // In its new place before it shows there.
      final order = [for (final c in calls) c.method];
      final show = calls.lastIndexWhere(
        (c) => c.method == 'setVisible' && (c.arguments as Map)['visible'] == true,
      );
      expect(order.sublist(0, show), contains('setBounds'));
      for (final button in [find.byType(EmergencyStopButton), _switch]) {
        expect(place().overlaps(tester.getRect(button.first)), isFalse);
      }
      expect(order, isNot(contains('setUrl')));
    }
    expect(_web.views, 0);
    await closeLook(tester, c);
  });
}

/// The app goes to the background and comes back.
Future<void> _awayAndBack(WidgetTester tester) async {
  for (final state in [
    AppLifecycleState.inactive, AppLifecycleState.hidden, AppLifecycleState.paused,
    AppLifecycleState.hidden, AppLifecycleState.inactive, AppLifecycleState.resumed,
  ]) {
    tester.binding.handleAppLifecycleStateChanged(state);
  }
  await settle(tester);
}

/// A server for the next test, after one that lost its own: that one was started,
/// or lost its socket, under this test's clock, which ends with it.
Future<void> _freshServer(WidgetTester tester) async {
  var gone = false;
  unawaited(_server.dispose().then((_) => gone = true));
  for (var i = 0; i < 50 && !gone; i++) {
    await settle(tester);
  }
  expect(gone, isTrue);
  _server = (await tester.runAsync(StellariumServer.start))!;
}

/// The app goes to another rig.
Future<void> _otherRig(WidgetTester tester, ProviderContainer c) async {
  const other = AraServer(hostname: 'other.test', port: 5555);
  await c.read(savedServersProvider.notifier).add(other);
  expect(c.read(activeServerProvider), other);
  await settle(tester);
}

class _Clock {
  DateTime now = DateTime.utc(2026, 12, 16, 22);
  DateTime call() => now;
}

class _RealHttp extends HttpOverrides {}

/// A rig that is on the list and never answers.
class _SilentRig extends FakeRig {
  @override
  HttpClient createHttpClient(SecurityContext? context) => _Silent();
}

class _Silent implements HttpClient {
  @override
  dynamic noSuchMethod(Invocation i) =>
      i.isSetter || i.memberName == #close ? null : Completer<HttpClientRequest>().future;
}
