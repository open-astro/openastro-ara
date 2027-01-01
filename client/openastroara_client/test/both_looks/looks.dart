import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:openastroara/main.dart';
import 'package:openastroara/models/server.dart';
import 'package:openastroara/screens/app_shell.dart';
import 'package:openastroara/screens/simple/simple_shell.dart';
import 'package:openastroara/services/bundled_catalogs.dart';
import 'package:openastroara/services/dso_catalog_service.dart';
import 'package:openastroara/services/pending_profile_draft_service.dart';
import 'package:openastroara/services/saved_server_service.dart';
import 'package:openastroara/services/simple_mode_prefs_service.dart';
import 'package:openastroara/services/stellarium_server.dart';
import 'package:openastroara/services/ws_event_stream.dart';
import 'package:openastroara/state/alarm/flip_alert_state.dart'
    show flipAlertPlayerProvider;
import 'package:openastroara/state/alarm/safety_alarm_state.dart';
import 'package:openastroara/state/app_shell_state.dart';
import 'package:openastroara/state/sky_atlas/dso_catalog_state.dart';
import 'package:openastroara/state/imaging/last_frame_state.dart';
import 'package:openastroara/state/last_place_state.dart';
import 'package:openastroara/state/pending_profile_drafts_state.dart';
import 'package:openastroara/state/rig_setup_state.dart';
import 'package:openastroara/state/saved_server_state.dart';
import 'package:openastroara/state/settings/settings_nav.dart'
    show kRunTabIndex;
import 'package:openastroara/state/server_state.dart'
    show discoveredServersProvider;
import 'package:openastroara/state/simple_mode_state.dart';
import 'package:openastroara/state/sky_atlas/planetarium_selection_state.dart';
import 'package:openastroara/state/sky_atlas/tonight_sky_state.dart' show clockProvider;
import 'package:openastroara/state/software_state.dart'
    show UpdateCheckLog, updateCheckLogProvider;
import 'package:openastroara/state/ws/ws_providers.dart';
import 'package:openastroara/theme/ara_colors.dart';

// ignore: depend_on_referenced_packages
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:webview_all/webview_all.dart' show WebViewPlatform;

import 'fake_rig.dart';
import 'no_web_view.dart';

/// The three ways the app looks: the Simple shell on a desktop and on a phone
/// held upright, and the Full shell on a desktop.
enum Look {
  simple('Simple', Size(1280, 900)),
  phone('Simple on a phone', Size(390, 844)),
  full('Full', Size(1600, 1000));

  const Look(this.title, this.size);
  final String title;
  final Size size;
}

class _Prefs extends SimpleModePrefsService {
  _Prefs(this.on);
  final bool on;
  @override
  Future<bool> load() async => on;
  @override
  Future<void> save(bool enabled) async {}
}

class _Servers extends SavedServerService {
  final _all = [const AraServer(hostname: 'rig.test', port: 5555)];
  @override
  Future<List<AraServer>> loadAll() async => [..._all];
  @override
  Future<void> add(AraServer server) async => _all
    ..remove(server)
    ..add(server);
}

class _StartOnTab extends SelectedTabIndexNotifier {
  _StartOnTab(this.tab);
  final int tab;
  @override
  int build() => tab;
}

/// No profile made offline is waiting to be sent.
class _NoDrafts extends PendingProfileDraftService {
  @override
  Future<List<PendingProfileDraft>> loadAll() async => const [];
}

/// Where each look was left, kept in [places] in place of a file.
class _Places extends LastPlaceStore {
  _Places(this.places);
  final Map<String, Object?> places;
  @override
  Future<Map<String, Object?>> load() async => {...places};
  @override
  Future<void> save(Map<String, Object?> now) async => places
    ..clear()
    ..addAll(now);
}

/// The app looked for updates today: by itself it sends the rig's SBC nothing.
class _LookedToday extends UpdateCheckLog {
  @override
  Future<bool> mayLook(String sbc, DateTime now) async => false;
}

/// The alarm rings without a loudspeaker.
class _NoSound implements SafetyAlarmPlayer {
  @override
  Future<void> playLoop(String assetPath) async {}
  @override
  Future<void> stop() async {}
  @override
  void dispose() {}
}

/// No folder to keep a preference in: nothing is read from or written to the
/// computer the test runs on.
class _NoDisk extends PathProviderPlatform {}

/// The app's own object list: reading it takes longer than the fake clock lets
/// it, so every look shares one copy.
late final List<PlanningDso> _objects;

/// Once per file, before the first [showLook]: the sky page's local server
/// (real sockets, so outside the fake clock) and the web view it draws in.
Future<void> prepareLooks() async {
  TestWidgetsFlutterBinding.ensureInitialized();
  HttpOverrides.global = null;
  await StellariumServer.start();
  await _loadFonts();
  _objects = await loadBundledCatalogs();
  PathProviderPlatform.instance = _NoDisk();
  WebViewPlatform.instance = NoWebView();
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
    // Linux draws the sky in a window of its own, over this channel.
    ..setMockMethodCallHandler(
      const MethodChannel('org.openastro.openastroara/planetarium'),
      (_) async => null,
    )
    // Monitor shows the battery.
    ..setMockStreamHandler(
      const EventChannel('dev.fluttercommunity.plus/charging'),
      MockStreamHandler.inline(onListen: (_, _) {}),
    );
}

/// The real letters: the test font is twice as wide and would push buttons off
/// the screen that a person can press.
Future<void> _loadFonts() async {
  final folder =
      '${Platform.environment['FLUTTER_ROOT']}/bin/cache/artifacts/material_fonts';
  for (final (family, file) in [
    ('Roboto', 'Roboto-Regular.ttf'),
    ('Roboto', 'Roboto-Medium.ttf'),
    ('Roboto', 'Roboto-Bold.ttf'),
    ('MaterialIcons', 'MaterialIcons-Regular.otf'),
  ]) {
    final bytes = File('$folder/$file').readAsBytes();
    final loader = FontLoader(family)
      ..addFont(bytes.then((b) => b.buffer.asByteData()));
    await loader.load();
  }
}

/// A link that is up and says nothing more than hello.
WsSocket _quietSocket(Uri url, Map<String, String> headers) {
  final frames = StreamController<dynamic>()
    ..add('{"type":"hello","ts":"2026-01-01T00:00:00Z","seq":1,"payload":{}}');
  return WsSocket(stream: frames.stream, send: (_) {}, close: () async {});
}

/// The event link of one test: [send] says something, [drop] cuts it, and
/// every later attempt to connect fails until [comeBack]. The rig then no
/// longer knows where the app was (it restarted), so it replays nothing.
class RigLink {
  var _frames = StreamController<dynamic>();
  var _down = false;
  var _seq = 1;

  /// The code the link closes with: 4004 when another device took over.
  int? closeCode;

  /// What the app said over it.
  final said = <String>[];

  /// How often it connected or tried to.
  var dials = 0;

  WsSocket call(Uri url, Map<String, String> headers) {
    dials++;
    final stream = _down ? const Stream<dynamic>.empty() : _frames.stream;
    if (!_down) send('hello');
    return WsSocket(
      stream: stream,
      send: said.add,
      close: () async {},
      closeCode: () => closeCode,
    );
  }

  void send(String type, [Map<String, Object?> payload = const {}]) =>
      _frames.add(
        jsonEncode({
          'type': type,
          'ts': '2026-01-01T00:00:00Z',
          'seq': _seq++,
          'payload': payload,
        }),
      );

  /// Another device, [from], asks to take over.
  void askTakeover(String from) => _frames.add(
    jsonEncode({
      'type': 'connection.request',
      'from': from,
      'request_id': 'req-$from',
    }),
  );

  void drop() {
    _down = true;
    unawaited(_frames.close());
  }

  /// [missed]: what the rig sends again; null = it does not know any more.
  void comeBack({List<String>? missed}) {
    _down = false;
    _frames = StreamController<dynamic>()
      ..add(
        missed == null
            ? '{"resumed":false,"code":"resume_token_expired"}'
            : '{"resumed":true,"missed_events":${missed.length}}',
      );
    missed?.forEach(send);
  }
}

/// Shows [look] over [rig], as the app does: the real root (theme, language,
/// message pills) with the shell as its home. [launch]: the app's own start
/// screens pick the shell instead. [socket]: the event link, for a test that
/// sends events or drops it. [places]: what the app remembers of where each
/// look was left, for a test that starts it again. [sky]: Simple Mode's sky, in
/// a home that follows Switch look. [tab]: where the full UI stands. [size]:
/// another window than [look]'s own. [platform]: another device than a phone
/// for [Look.phone], and than a computer for the others, or a tablet where
/// [size] is higher than wide (a computer's Simple is never upright). Without [frame] the rig took none yet.
/// [rigSetup]: the Rig setup sheet or window may open by itself; without it
/// "Not now" was chosen for the rig before, so it opens over nothing.
Future<ProviderContainer> showLook(
  WidgetTester tester,
  Look look,
  FakeRig rig, {
  bool launch = false,
  WsConnector socket = _quietSocket,
  Map<String, Object?>? places,
  Widget? sky,
  int tab = kRunTabIndex,
  Size? size,
  TargetPlatform? platform,
  bool frame = true,
  DateTime Function()? clock,
  bool rigSetup = false,
  List<Object> overrides = const [],
}) async {
  HttpOverrides.global = rig;
  final report = FlutterError.onError;
  addTearDown(() => FlutterError.onError = report);
  FlutterError.onError = (details) {
    // A ripple drawn under a panel's colour is no reason a page can't open.
    if ('${details.exception}'.startsWith('ListTile background color')) return;
    report?.call(details);
  };
  tester.view.physicalSize = size ?? look.size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final container = ProviderContainer(
    overrides: [
      ...overrides.cast(),
      companionPlatformProvider.overrideWithValue(
        platform ??
            (look == Look.phone || (size != null && size.height > size.width)
                ? TargetPlatform.iOS
                : TargetPlatform.linux),
      ),
      simpleModePrefsProvider.overrideWithValue(_Prefs(look != Look.full)),
      simpleModeFeaturePrefsProvider.overrideWithValue(_Prefs(true)),
      savedServerServiceProvider.overrideWithValue(_Servers()),
      wsEventStreamFactoryProvider.overrideWithValue(
        (server) => WsEventStream(server, connect: socket),
      ),
      discoveredServersProvider.overrideWith(
        (ref) => const Stream<AraServer>.empty(),
      ),
      pendingProfileDraftServiceProvider.overrideWithValue(_NoDrafts()),
      bundledCatalogProvider.overrideWith((ref) async => _objects),
      selectedTabIndexProvider.overrideWith(() => _StartOnTab(tab)),
      lastPlaceStoreProvider.overrideWithValue(_Places(places ?? {})),
      updateCheckLogProvider.overrideWithValue(_LookedToday()),
      flipAlertPlayerProvider.overrideWithValue(_NoSound.new),
      if (clock != null) clockProvider.overrideWithValue(clock),
      if (!rigSetup)
        rigSetupDismissedPrefsProvider.overrideWith((ref, key) => _Prefs(true)),
    ],
  );
  container.read(safetyAlarmProvider.notifier).playerFactory = _NoSound.new;
  await container.read(savedServersProvider.future);
  await container.read(simpleModeProvider.future);
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: OpenAstroAraApp(
        home: launch
            ? null
            : sky != null
            ? Consumer(
                builder: (context, ref, _) =>
                    ref.watch(simpleModeActiveProvider)
                    ? SimpleShell(planetarium: sky)
                    : const AppShell(),
              )
            : look == Look.full
            ? const AppShell()
            : const SimpleShell(
                planetarium: ColoredBox(
                  key: Key('sky'),
                  color: AraColors.bgPrimary,
                ),
              ),
      ),
    ),
  );
  await settle(tester);
  // The rig took a frame a moment ago.
  if (frame) container.read(lastCapturedFrameIdProvider.notifier).set('frame');
  // The sky page says so itself when it has drawn.
  container.read(planetariumReadyProvider.notifier).set(true);
  return container;
}

Future<void> settle(WidgetTester tester) async {
  for (var i = 0; i < 6; i++) {
    // Real time for the few things outside the fake clock (the sky's server).
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pump(const Duration(milliseconds: 100));
  }
}

/// Standard's equipment chips run over in the top bar at large text, on every
/// tab: their overflow alone is let go.
WidgetTesterCallback apartFromEquipmentChips(WidgetTesterCallback body) =>
    (tester) async {
      final report = FlutterError.onError;
      FlutterError.onError = (d) {
        if (!d.toString().contains('equipment_chip.dart')) report?.call(d);
      };
      try {
        await body(tester);
      } finally {
        FlutterError.onError = report;
      }
    };

/// Takes the shell down and lets its timers go.
Future<void> closeLook(WidgetTester tester, ProviderContainer container) async {
  await tester.pumpWidget(const SizedBox());
  container.dispose();
  await tester.pump(const Duration(minutes: 5));
}

/// What a tap on the picture does ([key]) can be read: above the bottom row,
/// and above a phone's deck of buttons.
void expectHintInView(WidgetTester tester, String key) {
  final hint = tester.getRect(find.byKey(Key(key)));
  for (final bar in ['companion-deck', 'simple-histogram']) {
    final at = find.byKey(Key(bar));
    if (at.evaluate().isEmpty) continue;
    expect(hint.bottom, lessThanOrEqualTo(tester.getRect(at).top), reason: bar);
  }
}
