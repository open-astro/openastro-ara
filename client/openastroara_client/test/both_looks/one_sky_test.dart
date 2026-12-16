import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:openastroara/screens/simple/simple_shell.dart';
import 'package:openastroara/services/profile_cache_service.dart';
import 'package:openastroara/services/stellarium_server.dart';
import 'package:openastroara/models/server.dart';
import 'package:openastroara/state/alarm/local_emergency_stop_state.dart';
import 'package:openastroara/state/app_shell_state.dart';
import 'package:openastroara/state/night_mode_state.dart';
import 'package:openastroara/state/profile_cache_state.dart';
import 'package:openastroara/state/saved_server_state.dart';
import 'package:openastroara/state/settings/loaded_section.dart';
import 'package:openastroara/state/settings/optics_settings_state.dart';
import 'package:openastroara/state/settings/settings_nav.dart';
import 'package:openastroara/state/simple_mode_state.dart';
import 'package:openastroara/state/sky_atlas/plan_framing_state.dart';
import 'package:openastroara/state/sky_atlas/planetarium_selection_state.dart';
import 'package:openastroara/state/sky_atlas/sky_atlas_state.dart';
import 'package:openastroara/state/sky_atlas/sky_page_state.dart';
import 'package:openastroara/widgets/emergency_stop_button.dart';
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
}

Map<String, Object?> _sel(String name) => {
  'object': {'name': name, 'kind': 'G', 'raHours': 0.7, 'decDeg': 41.3, 'maxAltDeg': 80},
};

const _box = <String, Object?>{
  'on': true, 'raDeg': 10.0, 'decDeg': 41.0, 'rotationDeg': 30, 'name': 'M 31',
};

/// The app starts through its own launch, in [look].
Future<ProviderContainer> _start(
  WidgetTester tester,
  Look look, {
  int tab = kRunTabIndex,
  FakeRig? rig,
}) async {
  _web = NoWebView();
  WebViewPlatform.instance = _web;
  await _told(tester); // what an earlier test left
  final c = await showLook(
    tester, look, rig ?? FakeRig(),
    launch: true, tab: tab, frame: false,
  );
  await settle(tester);
  return c;
}

void main() {
  setUpAll(() async {
    await prepareLooks();
    _server = await StellariumServer.start();
  });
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
      '_turn': 'look: counted on; else kept, and in the new page\'s address',
      '_rig': 'rig: replaced; else kept',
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
    expect((_web.views, _web.loaded.length, _web.shown), (2, 2, 1));
    expect(_web.loaded.last.queryParameters['api'], 'http://rig.test:5555');
    expect(_web.loaded.last.queryParameters['lat'], '41.0');
    await _says(tester, 'up');
    await _says(tester, 'ready');
    expect(_native, findsOneWidget);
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
      expect((_web.loaded.length, _web.shown), (5, 1));
      // With as many tries as the first time.
      await _says(tester, 'lost');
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
    await _awayAndBack(tester);
    expect(_web.loaded, hasLength(1), reason: 'it answers: nothing to do');
    c.read(planetariumCommandProvider.notifier).send({'type': 'search', 'q': 'M 31'});
    await settle(tester);
    await tester.runAsync(() => _server.loseSocket());
    await _awayAndBack(tester);
    for (var i = 0; i < 50 && _web.loaded.length < 2; i++) {
      await settle(tester);
    }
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
    // That one was started under this test's clock, which ends with it.
    var gone = false;
    unawaited(_server.dispose().then((_) => gone = true));
    for (var i = 0; i < 50 && !gone; i++) {
      await settle(tester);
    }
    expect(gone, isTrue);
    _server = (await tester.runAsync(StellariumServer.start))!;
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
    await settle(tester);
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

/// The app goes to another rig.
Future<void> _otherRig(WidgetTester tester, ProviderContainer c) async {
  const other = AraServer(hostname: 'other.test', port: 5555);
  await c.read(savedServersProvider.notifier).add(other);
  expect(c.read(activeServerProvider), other);
  await settle(tester);
}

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
