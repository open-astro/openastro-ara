import 'dart:async';
import 'dart:typed_data';
import 'package:dio/dio.dart';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openastroara/models/guider_advanced_settings.dart';
import 'package:openastroara/models/guider_equipment_choices.dart';
import 'package:openastroara/models/guider_calibration_view.dart';
import 'package:openastroara/models/guider_live.dart';
import 'package:openastroara/models/guider_status.dart';
import 'package:openastroara/models/pa_residual.dart';
import 'package:openastroara/models/server.dart';
import 'package:openastroara/services/guider_advanced_api.dart';
import 'package:openastroara/services/guider_api.dart';
import 'package:openastroara/services/guider_equipment_api.dart';
import 'package:openastroara/services/guider_live_api.dart';
import 'package:openastroara/services/profile_api.dart';
import 'package:openastroara/services/saved_server_service.dart';
import 'package:openastroara/services/sequence_api.dart' show SequenceClient;
import 'package:openastroara/models/sequence/sequence_summary.dart';
import 'package:openastroara/state/sequencer/sequence_list_state.dart';
import 'package:openastroara/state/guider/guider_equipment_state.dart';
import 'package:openastroara/state/guider/guider_live_state.dart';
import 'package:openastroara/state/guider/guider_state.dart';
import 'package:openastroara/state/guider/pa_residual_state.dart';
import 'package:openastroara/state/profile_management_state.dart';
import 'package:openastroara/state/settings/phd2_settings_state.dart';
import 'package:openastroara/state/saved_server_state.dart';
import 'package:openastroara/models/ws_event.dart';
import 'package:openastroara/state/guider/guide_graph_settings.dart';
import 'package:openastroara/state/guider/guide_step_state.dart';
import 'package:openastroara/state/ws/ws_providers.dart';
import 'package:openastroara/theme/ara_colors.dart';
import 'package:openastroara/state/app_locale_state.dart';
import 'package:openastroara/state/simple_messages_state.dart';
import 'package:openastroara/widgets/imaging/guider_advanced_dialog.dart';
import 'package:openastroara/widgets/imaging/guiding_strip.dart';
import 'package:openastroara/widgets/imaging/guiding_tune_dialog.dart';
import 'package:openastroara/state/imaging/main_camera_state.dart';
import 'package:openastroara/l10n/l10n.dart';
import 'package:openastroara/l10n_delegates.dart';
import 'package:openastroara/util/friendly_error.dart';
import '../../support/settings_values.dart';

/// Records the painter's rectangles; every other canvas call is a no-op.
class _RectCanvas implements Canvas {
  final rects = <(Rect, Color)>[];
  @override
  void drawRect(Rect rect, Paint paint) => rects.add((rect, paint.color));
  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _FakeSavedServerService implements SavedServerService {
  _FakeSavedServerService(List<AraServer> stored)
      : _stored = List.of(stored); // growable — add() switches the active server
  final List<AraServer> _stored;
  @override
  Future<List<AraServer>> loadAll() async => List.unmodifiable(_stored);
  @override
  Future<void> saveAll(List<AraServer> servers) async {}
  @override
  Future<void> add(AraServer server) async {
    // Mirror the real service's move-to-end so add() actually switches the
    // active server (the server-switch memo test depends on it).
    _stored
      ..removeWhere((s) => s == server)
      ..add(server);
  }
}

class _FakeGuiderApi implements GuiderClient {
  GuiderStatus? status;
  @override
  Future<GuiderStatus?> getStatus() async => status;
  @override
  void close() {}
  @override
  Future<void> connect(
      {String host = kDefaultGuiderHost, int port = kDefaultGuiderPort}) async {}
  @override
  Future<void> disconnect() async {}
  final calls = <String>[];
  /// Thrown by [startGuiding] when set.
  Object? startError;

  /// Thrown by [stopGuiding] when set.
  Object? stopError;
  @override
  Future<String?> startGuiding() async {
    calls.add('startGuiding');
    if (startError != null) throw startError!;
    return null;
  }
  @override
  Future<void> stopGuiding() async {
    calls.add('stopGuiding');
    if (stopError != null) throw stopError!;
  }
}

class _Run extends SequenceRunStateNotifier {
  _Run(this.run);
  final SequenceRunStateInfo? run;
  @override
  Future<SequenceRunStateInfo?> build() async => run;
}

/// The sequence routes: a resume is recorded.
class _Sequences implements SequenceClient {
  final calls = <String>[];
  @override
  Future<String> resume(String id, {bool recenter = true, bool refocus = false}) async {
    calls.add('resume $id recenter=$recenter refocus=$refocus');
    return 'op';
  }

  @override
  dynamic noSuchMethod(Invocation i) => throw UnimplementedError('${i.memberName}');
}

const _server = AraServer(hostname: 'h', port: 5555);

/// Swappable profile-API source for the late-appearing-API test.
class _ApiSwitchNotifier extends Notifier<ProfileApi?> {
  @override
  ProfileApi? build() => null;
  void set(ProfileApi? value) => state = value;
}

final _apiSwitchProvider =
    NotifierProvider<_ApiSwitchNotifier, ProfileApi?>(_ApiSwitchNotifier.new);

/// Pure [ProfileApi] fake — the hydrate/apply round-trip without Dio. The
/// default loader resolves immediately with the client defaults.
class _FakeProfileApi extends ProfileApi {
  _FakeProfileApi([this._load]) : super(_server);
  final Future<Phd2Settings> Function()? _load;
  /// The rig's tag for its copy; [savedElsewhere] moves it on.
  int version = 1;
  void savedElsewhere() => version++;
  @override
  Future<({Phd2Settings value, String? etag})> getPhd2Section() async => (
    value: await (_load != null ? _load() : Future.value(const TestPhd2Settings())),
    etag: '"v$version"',
  );
  /// Every PUT body, in order — Apply's persisted object is asserted on it.
  final List<Phd2Settings> puts = [];
  final List<String?> ifMatches = [];
  @override
  Future<({Phd2Settings value, String? etag})> putPhd2Section(
    Phd2Settings value, {
    String? ifMatch,
  }) async {
    if (ifMatch != null && ifMatch != '"v$version"') {
      final req = RequestOptions(path: '/api/v1/profile/phd2');
      throw DioException(
        requestOptions: req,
        response: Response<void>(requestOptions: req, statusCode: 412),
      );
    }
    puts.add(value);
    ifMatches.add(ifMatch);
    version++;
    return (value: value, etag: '"v$version"');
  }
}

/// A PUT that fails from the second call on: a re-Apply that does not land.
class _FailsAfterFirstProfileApi extends _FakeProfileApi {
  @override
  Future<({Phd2Settings value, String? etag})> putPhd2Section(
    Phd2Settings value, {
    String? ifMatch,
  }) async {
    if (puts.isNotEmpty) throw Exception('the daemon went away');
    return super.putPhd2Section(value, ifMatch: ifMatch);
  }
}

/// What the Guider did not land, for Tune Guiding's list.
class _FakeAdvanced implements GuiderAdvancedClient {
  _FakeAdvanced(this.view);
  final GuiderAdvancedView view;
  @override
  Future<GuiderAdvancedView> getGuider() async => view;
  @override
  Future<({GuiderAdvancedSettings value, String? etag})> getProfile() async =>
      (value: GuiderAdvancedSettings.empty, etag: '"v1"');
  @override
  Future<({GuiderAdvancedSettings value, String? etag})> putProfile(
    GuiderAdvancedSettings settings, {
    String? ifMatch,
  }) async => (value: settings, etag: '"v2"');
  @override
  Future<void> pushTuning() async {}
  @override
  Future<void> applyMultiStar() async {}
  @override
  void close() {}
}

/// Records each profile push's `tuningOnly` flag. Apply must ask for the
/// tuning-only push: the full push re-sends equipment and stops guiding.
class _RecordingEquipmentClient implements GuiderEquipmentClient {
  final List<bool> pushes = [];
  @override
  Future<GuiderEquipmentChoicesResponse> getChoices() async =>
      const GuiderEquipmentChoicesResponse(connected: true);
  @override
  Future<List<String>> discoverAlpaca(
          {int? numQueries, int? timeoutSeconds}) async =>
      const [];
  @override
  Future<double?> getAlpacaCameraPixelSize(
          {String? host, int? port, int? device}) async =>
      null;
  @override
  Future<void> pushProfile({bool tuningOnly = false}) async =>
      pushes.add(tuningOnly);
  @override
  void close() {}
}

Future<ProviderContainer> _pump(WidgetTester tester,
    {GuiderStatus? status,
    bool withServer = true,
    ProfileApi? profileApi,
    Stream<WsEvent>? ws,
    GuiderEquipmentClient? equipment,
    _FakeGuiderApi? guider,
    GuiderAdvancedView advanced = GuiderAdvancedView.disconnected,
    SequenceRunStateInfo? run,
    SequenceClient? sequences,
    Locale? locale,
    double graphHeight = GuidingStrip.defaultGraphHeight}) async {
  final api = (guider ?? _FakeGuiderApi())..status = status;
  final equipmentClient = equipment ?? _RecordingEquipmentClient();
  final container = ProviderContainer(overrides: [
    serverLinkUpProvider.overrideWithValue(true),
    savedServerServiceProvider.overrideWithValue(
        _FakeSavedServerService(withServer ? const [_server] : const [])),
    rigCameraTakingFramesProvider.overrideWithValue(false),
    if (locale != null) appLocaleProvider.overrideWithBuild((_, _) => locale),
    guiderApiFactoryProvider.overrideWithValue((_) => api),
    // The strip's guide-step buffer listens to the WS stream; a real stream
    // would try to dial the fake server.
    wsEventsProvider.overrideWith((ref) => ws ?? const Stream<WsEvent>.empty()),
    // A deterministic hydrate by default — the real ProfileApi would hit the
    // test env's blocked HttpClient and leave the Apply gate in flux.
    profileApiProvider.overrideWithValue(profileApi ?? _FakeProfileApi()),
    guiderAdvancedApiFactoryProvider.overrideWithValue((_) => _FakeAdvanced(advanced)),
    // Apply's push goes to a pure fake, never the real Dio client.
    guiderEquipmentApiFactoryProvider.overrideWithValue((_) => equipmentClient),
    // #1364 — the step buffer seeds from the guider's history on connect.
    guiderLiveApiFactoryProvider.overrideWithValue((_) => _NoHistoryLive()),
    // The strip shows a paused run; the real one would dial the fake server.
    sequenceRunStateProvider.overrideWith(() => _Run(run)),
    sequenceApiProvider.overrideWithValue(sequences),
  ]);
  addTearDown(container.dispose);
  // Steps and markers are stamped on arrival. On Windows (~15 ms clock) three
  // steps and a dither can share one DateTime.now(), which puts the steps
  // inside the dither's settle window and out of the RMS. One shared clock
  // that moves on every stamp keeps the arrival order the test wrote.
  var clock = DateTime.utc(2026, 10, 4, 21);
  DateTime tick() => clock = clock.add(const Duration(milliseconds: 100));
  container.read(guideStepsProvider.notifier).now = tick;
  container.read(guideMarkersProvider.notifier).now = tick;
  await tester.pumpWidget(UncontrolledProviderScope(
    container: container,
    child: MaterialApp(
      locale: locale,
      localizationsDelegates: appLocalizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Scaffold(body: GuidingStrip(graphHeight: graphHeight)),
    ),
  ));
  // Let saved servers load + the initial status read land.
  await tester.pump();
  await tester.pump();
  return container;
}

/// Tears down the panel AND its container so the autoDispose live-RMS poller
/// (a periodic timer) is cancelled before the binding's pending-timer check —
/// riverpod's deferred autoDispose doesn't run early enough under testWidgets.
Future<void> _teardownPanel(WidgetTester tester, ProviderContainer c) async {
  await tester.pumpWidget(const SizedBox());
  c.dispose();
  await tester.pump();
}

final _en = lookupAppLocalizations(const Locale('en'));

void main() {
  // 2026-10-17: guiding stopped from the guide camera's Stop had no way back
  // short of a run's Start Guiding step.
  for (final (state, label, call) in <(GuiderRuntimeState, String, String)>[
    (GuiderRuntimeState.stopped, 'Guide', 'startGuiding'),
    (GuiderRuntimeState.starSelected, 'Guide', 'startGuiding'),
    (GuiderRuntimeState.starLost, 'Guide', 'startGuiding'),
    (GuiderRuntimeState.guiding, 'Stop guiding', 'stopGuiding'),
    (GuiderRuntimeState.settling, 'Stop guiding', 'stopGuiding'),
    (GuiderRuntimeState.paused, 'Stop guiding', 'stopGuiding'),
    (GuiderRuntimeState.calibrating, 'Stop guiding', 'stopGuiding'),
    (GuiderRuntimeState.dithering, 'Stop guiding', 'stopGuiding'),
  ]) {
    testWidgets('a ${state.name} guider offers $label on the strip header',
        (tester) async {
      final guider = _FakeGuiderApi();
      final container = await _pump(tester,
          guider: guider,
          status: GuiderStatus(
            name: 'OpenAstro Guider',
            connectionState: GuiderConnectionState.connected,
            runtimeState: state,
          ));
      final button = find.byKey(const Key('guide-toggle-button'));
      expect(find.descendant(of: button, matching: find.text(label)),
          findsOneWidget);

      await tester.tap(button);
      await tester.pump();
      await tester.pump();

      expect(guider.calls, [call]);
      expect(container.read(guidingStripExpandedProvider), isTrue,
          reason: 'the button must not also toggle the strip');
      await _teardownPanel(tester, container);
    });
  }

  testWidgets("the strip's Guide and Stop guiding, and their failures, are in the app's language", (tester) async {
    const locale = Locale('pt', 'BR');
    final l = lookupAppLocalizations(locale);
    for (final (state, label) in [
      (GuiderRuntimeState.stopped, 'Guiar'),
      (GuiderRuntimeState.guiding, 'Parar guiagem'),
    ]) {
      final refused = StateError('no');
      final container = await _pump(
        tester,
        guider: _FakeGuiderApi()
          ..startError = refused
          ..stopError = refused,
        status: GuiderStatus(
          name: 'OpenAstro Guider',
          connectionState: GuiderConnectionState.connected,
          runtimeState: state,
        ),
        locale: locale,
      );
      await tester.tap(find.widgetWithText(TextButton, label));
      await tester.pump();
      await tester.pump();
      if (state == GuiderRuntimeState.stopped) {
        expect(find.text(l.guidingStripGuideFailed(failureReason(l, refused))), findsOneWidget);
      } else {
        // The app's messages show it, over every tab, in the app's language.
        final m = container.read(simpleMessagesProvider).single;
        expect((m.title, m.detail), (l.stopFailedGuiding, failureReason(l, refused)));
      }
      await _teardownPanel(tester, container);
    }
  });

  testWidgets('the strip header says how far the calibration leg has to go, and drops the "of" with no target '
      '(#1895)', (tester) async {
    GuiderStatus calibrating(Map<String, dynamic> extra) =>
        GuiderStatus.fromJson(<String, dynamic>{
          'state': 'connected',
          'runtime': <String, dynamic>{
            'state': 'calibrating',
            'calibration_direction': 'North',
            'calibration_step': 7,
            'calibration_distance_px': 11.94,
            ...extra,
          },
        });
    var container = await _pump(
      tester,
      guider: _FakeGuiderApi(),
      status: calibrating({'calibration_target_px': 25}),
    );
    expect(
      find.textContaining('calibrating · North step 7 · 11.9 of 25 px'),
      findsOneWidget,
    );
    await _teardownPanel(tester, container);

    container = await _pump(
      tester,
      guider: _FakeGuiderApi(),
      status: calibrating({}),
    );
    expect(
      find.textContaining('calibrating · North step 7 · 11.9 px'),
      findsOneWidget,
    );
    expect(find.textContaining('11.9 of'), findsNothing);
    await _teardownPanel(tester, container);
  });

  testWidgets('a start the guider gave up on shows its reason in a snackbar '
      '(#1664)', (tester) async {
    final guider = _FakeGuiderApi()
      ..startError = const GuideStartFailed('Stopped capturing');
    final container = await _pump(
      tester,
      guider: guider,
      status: const GuiderStatus(
        name: 'OpenAstro Guider',
        connectionState: GuiderConnectionState.connected,
        runtimeState: GuiderRuntimeState.stopped,
      ),
    );

    await tester.tap(find.byKey(const Key('guide-toggle-button')));
    await tester.pump();
    await tester.pump();

    expect(
      find.text("Guiding didn't start: Stopped capturing."),
      findsOneWidget,
    );
    await _teardownPanel(tester, container);
  });

  testWidgets('a start the rig refuses while the Guiding step runs says so',
      (tester) async {
    final request = RequestOptions(path: '/api/v1/equipment/guider/start');
    final guider = _FakeGuiderApi()
      ..startError = DioException(
        requestOptions: request,
        response: Response(
          requestOptions: request,
          statusCode: 409,
          data: const {
            'title': 'Another routine is running',
            'reason': 'another-routine-running',
            'routine': 'guiding_step',
            'detail': 'THE DAEMON SENTENCE',
          },
        ),
      );
    final container = await _pump(
      tester,
      guider: guider,
      status: const GuiderStatus(
        name: 'OpenAstro Guider',
        connectionState: GuiderConnectionState.connected,
        runtimeState: GuiderRuntimeState.stopped,
      ),
    );

    await tester.tap(find.byKey(const Key('guide-toggle-button')));
    await tester.pump();
    await tester.pump();

    expect(
      find.text('Guide failed: The Guiding step is running. '
          'Stop it, or let it finish, then try again.'),
      findsOneWidget,
    );
    await _teardownPanel(tester, container);
  });

  testWidgets('a disconnected guider shows no Guide button', (tester) async {
    final container = await _pump(tester,
        status: const GuiderStatus(
          name: 'OpenAstro Guider',
          connectionState: GuiderConnectionState.disconnected,
          runtimeState: GuiderRuntimeState.stopped,
        ));
    expect(find.byKey(const Key('guide-toggle-button')), findsNothing);
    await _teardownPanel(tester, container);
  });

  testWidgets('open by default: header shows the guider state and em-dash '
      'RMS when not guiding; the graph says so; the header tap collapses it',
      (tester) async {
    final container = await _pump(tester,
        status: const GuiderStatus(
          name: 'OpenAstro Guider',
          connectionState: GuiderConnectionState.connected,
          runtimeState: GuiderRuntimeState.stopped,
        ));
    expect(find.text('Guiding'), findsOneWidget);
    expect(find.text('not guiding'), findsOneWidget);
    expect(find.text('RMS —'), findsOneWidget);
    expect(find.text('Not guiding'), findsOneWidget);
    // Telemetry only — no tuning controls inline.
    expect(find.text('RA aggressiveness'), findsNothing);

    await tester.tap(find.text('Guiding'));
    await tester.pump();
    expect(find.text('Not guiding'), findsNothing);
    expect(container.read(guidingStripExpandedProvider), isFalse);
    // Re-open so the next test's default is untouched (root provider, but a
    // fresh container per test — this is belt and braces).
    await tester.tap(find.text('Guiding'));
    await tester.pump();
    await _teardownPanel(tester, container);
  });

  testWidgets('a disconnected guider reads as such in header and graph',
      (tester) async {
    final container = await _pump(tester, status: null);
    expect(find.text('disconnected'), findsOneWidget);
    expect(find.text('Guider not connected'), findsOneWidget);
    await _teardownPanel(tester, container);
  });

  WsEvent step(int i, {double? raArcsec, double? decArcsec, double? scale}) =>
      WsEvent(
        type: 'guider.step',
        ts: DateTime.utc(2026, 10, 4, 21, 0, i),
        seq: i + 1,
        payload: <String, dynamic>{
          'frame': i,
          'ra_raw_px': 0.2 * i,
          'dec_raw_px': -0.1 * i,
          'ra_arcsec': ?raArcsec,
          'dec_arcsec': ?decArcsec,
          'ra_duration_ms': 50,
          'dec_duration_ms': -20,
          'pixel_scale_arcsec': ?scale,
        },
      );

  testWidgets('at its laptop floor (110 px) the open strip fits its stats grid', (tester) async {
    final ws = StreamController<WsEvent>.broadcast();
    addTearDown(ws.close);
    final container = await _pump(tester,
        status: const GuiderStatus(
          name: 'OpenAstro Guider',
          connectionState: GuiderConnectionState.connected,
          runtimeState: GuiderRuntimeState.guiding,
        ),
        ws: ws.stream,
        graphHeight: GuidingStrip.graphHeightFor(500));
    expect(GuidingStrip.graphHeightFor(500), 110);
    for (var i = 0; i < 5; i++) {
      ws.add(step(i, raArcsec: 0.3 * i, decArcsec: -0.2 * i, scale: 1.5));
    }
    await tester.pump();
    await tester.pump();
    // Six stats in a 2x3 grid plus the frame count: the old single column of
    // six rows overflowed the 110 px floor.
    expect(tester.takeException(), isNull);
    expect(find.text('RMS RA'), findsOneWidget);
    expect(find.text('RA Osc'), findsOneWidget);
    await _teardownPanel(tester, container);
  });

  testWidgets('a paused run says so on the strip, collapsed too, and Resume asks as the toolbar does (#1589)',
      (tester) async {
    final sequences = _Sequences();
    final container = await _pump(tester,
        status: const GuiderStatus(
          name: 'OpenAstro Guider',
          connectionState: GuiderConnectionState.connected,
          runtimeState: GuiderRuntimeState.guiding,
        ),
        run: const SequenceRunStateInfo(sequenceId: 's', runId: 'r', state: SequenceRunState.pausedAwaitingUser),
        sequences: sequences);
    container.read(selectedSequenceIdProvider.notifier).select('s');
    expect(find.text('The run is paused. Press Resume to carry on.'), findsOneWidget);
    container.read(guidingStripExpandedProvider.notifier).toggle();
    await tester.pump();
    await tester.tap(find.byKey(const Key('paused-run-resume')));
    await tester.pumpAndSettle();
    expect(sequences.calls, isEmpty);
    await tester.tap(find.text('Resume & re-center'));
    await tester.pumpAndSettle();
    expect(sequences.calls, ['resume s recenter=true refocus=false']);
    await _teardownPanel(tester, container);
  });

  testWidgets('a running run, and a paused one whose flip is under way, leave the strip alone (#1589)', (tester) async {
    for (final run in const [
      SequenceRunStateInfo(sequenceId: 's', state: SequenceRunState.running),
      SequenceRunStateInfo(
          sequenceId: 's', state: SequenceRunState.paused, meridianFlip: MeridianFlipInfo(state: 'flipping')),
      SequenceRunStateInfo(
          sequenceId: 's', state: SequenceRunState.pausedAwaitingUser, meridianFlipUnconfirmed: true),
    ]) {
      final container = await _pump(tester, run: run);
      expect(find.byKey(const Key('paused-run-resume')), findsNothing, reason: '$run');
      await _teardownPanel(tester, container);
    }
  });

  testWidgets('a strip opened while the guider settles waits for frames, not "Not guiding" (#1364)',
      (tester) async {
    final container = await _pump(tester,
        status: const GuiderStatus(
          name: 'OpenAstro Guider',
          connectionState: GuiderConnectionState.connected,
          runtimeState: GuiderRuntimeState.settling,
        ));
    expect(find.text('settling'), findsOneWidget);
    expect(find.text('Waiting for guide frames…'), findsOneWidget,
        reason: 'a post-dither settle is still guiding');
    await _teardownPanel(tester, container);
  });

  testWidgets('pixel-only steps plot and read in px until a scale is known, '
      'then in arcsec from the guide train', (tester) async {
    final ws = StreamController<WsEvent>.broadcast();
    addTearDown(ws.close);
    final container = await _pump(tester,
        status: const GuiderStatus(
          name: 'OpenAstro Guider',
          connectionState: GuiderConnectionState.connected,
          runtimeState: GuiderRuntimeState.guiding,
        ),
        ws: ws.stream);
    expect(find.text('guiding'), findsOneWidget);
    expect(find.text('Waiting for guide frames…'), findsOneWidget);
    expect(find.text('RMS —'), findsOneWidget);

    // ra px: 0, 0.2, 0.4; dec px: 0, -0.1, -0.2 → RMS tot = sqrt(mean(ra²+dec²))
    // = sqrt((0 + 0.05 + 0.20) / 3) = 0.2887 px.
    for (var i = 0; i < 3; i++) {
      ws.add(step(i));
    }
    await tester.pump();
    await tester.pump();
    expect(find.text('RMS 0.29 px'), findsOneWidget);
    expect(find.text('0.29 px'), findsOneWidget, reason: 'RMS Tot row');
    expect(find.text('0.40 px'), findsOneWidget, reason: 'Peak RA row');
    expect(find.text('no scale'), findsOneWidget);
    expect(find.text('3 of 3 frames · px'), findsOneWidget);

    // With the §63.5 guide train set the pixels convert:
    // 206.265 * 3.75 / 200 ≈ 3.867 ″/px → 0.2887 px ≈ 1.12″.
    final phd2N = container.read(phd2SettingsProvider.notifier);
    phd2N.setGuideFocalLength(200);
    phd2N.setGuidePixelSize(3.75);
    await tester.pump();
    expect(find.text('RMS 1.12″'), findsOneWidget);
    expect(find.text('3.87″/px'), findsOneWidget);
    expect(find.text('3 of 3 frames · arc-sec'), findsOneWidget);

    // PHD2's units toggle forces px again.
    container.read(guideGraphSettingsProvider.notifier).setUnit(GuideGraphUnit.px);
    await tester.pump();
    expect(find.text('RMS 0.29 px'), findsOneWidget);

    // The tuning controls no longer live inline — they open in the dialog.
    expect(find.text('RA aggressiveness'), findsNothing);

    await _teardownPanel(tester, container);
  });

  testWidgets('guider.step events with the guider\'s own scale fill the graph '
      'in arcsec; markers draw; Clear empties both', (tester) async {
    final ws = StreamController<WsEvent>.broadcast();
    addTearDown(ws.close);
    final container = await _pump(tester,
        status: const GuiderStatus(
          name: 'OpenAstro Guider',
          connectionState: GuiderConnectionState.connected,
          runtimeState: GuiderRuntimeState.guiding,
        ),
        ws: ws.stream);
    for (var i = 0; i < 3; i++) {
      ws.add(step(i, raArcsec: 0.4 * i, decArcsec: -0.2 * i, scale: 2.0));
    }
    ws.add(WsEvent(
        type: 'guider.event',
        ts: DateTime.utc(2026, 10, 4, 21, 0, 5),
        seq: 9,
        payload: const <String, dynamic>{'kind': 'dithered', 'dx_px': 2, 'dy_px': -1}));
    await tester.pump();
    await tester.pump();
    expect(container.read(guideStepsProvider).length, 3);
    expect(container.read(guideMarkersProvider).single.kind, GuideMarkerKind.dithered);
    expect(find.text('Waiting for guide frames…'), findsNothing);
    final paint = tester.widget<CustomPaint>(find.byWidgetPredicate(
        (w) => w is CustomPaint && w.painter is GuideGraphPainter));
    expect(paint.painter, isA<GuideGraphPainter>());
    // ra″: 0, 0.4, 0.8; dec″: 0, −0.2, −0.4 → tot = sqrt((0 + 0.2 + 0.8)/3) = 0.577″.
    expect(find.text('RMS 0.58″'), findsOneWidget);
    expect(find.text('2.00″/px'), findsOneWidget);
    expect(find.text('3 of 3 frames · arc-sec'), findsOneWidget);

    // The control row scrolls sideways at the test's 800 px width.
    await tester.ensureVisible(find.text('Clear'));
    await tester.tap(find.text('Clear'));
    await tester.pump();
    expect(container.read(guideStepsProvider), isEmpty);
    expect(container.read(guideMarkersProvider), isEmpty);
    expect(find.text('Waiting for guide frames…'), findsOneWidget);
    await _teardownPanel(tester, container);
  });

  testWidgets('the collapsed header keeps settle frames out of its RMS, as '
      'the open graph does', (tester) async {
    final ws = StreamController<WsEvent>.broadcast();
    addTearDown(ws.close);
    final container = await _pump(tester,
        status: const GuiderStatus(
          name: 'OpenAstro Guider',
          connectionState: GuiderConnectionState.connected,
          runtimeState: GuiderRuntimeState.guiding,
        ),
        ws: ws.stream);
    for (var i = 0; i < 3; i++) {
      ws.add(step(i, raArcsec: 0.4 * i, decArcsec: -0.2 * i, scale: 2.0));
    }
    // A dither at 21:00:02.5 with no settle_done yet: frames 3 and 4 are the
    // dither's own excursion, drawn but kept out of the stats.
    ws.add(WsEvent(
        type: 'guider.event',
        ts: DateTime.utc(2026, 10, 4, 21, 0, 2, 500),
        seq: 9,
        payload: const <String, dynamic>{'kind': 'dithered', 'dx_px': 2, 'dy_px': -1}));
    for (var i = 3; i < 5; i++) {
      ws.add(step(i, raArcsec: 5.0, decArcsec: -4.0, scale: 2.0));
    }
    await tester.pump();
    await tester.pump();
    expect(find.text('RMS 0.58″'), findsOneWidget);

    container.read(guidingStripExpandedProvider.notifier).toggle();
    await tester.pump();
    expect(container.read(guidingStripExpandedProvider), isFalse);
    expect(find.text('RMS 0.58″'), findsOneWidget,
        reason: 'collapsing must not fold the dither into the one-line status');
    await _teardownPanel(tester, container);
  });

  test('the graph takes a fifth of the Live tab: a laptop keeps the stats floor, a big monitor caps it', () {
    expect(GuidingStrip.graphHeightFor(500), 110, reason: 'a short laptop window keeps the stats floor');
    expect(GuidingStrip.graphHeightFor(758), closeTo(152, 1), reason: 'MacBook Air');
    expect(GuidingStrip.graphHeightFor(1268), 220, reason: '2560×1400');
    expect(GuidingStrip.graphHeightFor(double.infinity), 220);
  });

  test('GuideGraphModel: a settle whose settle_done was lost ends when guiding '
      'restarts', () {
    final t = DateTime.utc(2026);
    final steps = [
      for (var i = 0; i < 6; i++)
        GuideStep(at: t.add(Duration(seconds: i)), raPx: 0.1, decPx: 0.1, raArcsec: 0.2, decArcsec: 0.2, pixelScaleArcsec: 2),
    ];
    final model = GuideGraphModel(
      steps: steps,
      markers: [
        GuideMarker(at: t.add(const Duration(milliseconds: 500)), kind: GuideMarkerKind.dithered),
        // no settle_done: the link dropped mid-settle
        GuideMarker(at: t.add(const Duration(milliseconds: 2500)), kind: GuideMarkerKind.guidingStarted),
      ],
      settings: const GuideGraphSettings(),
      fallbackScale: null,
    );
    expect(model.isSettling(t.add(const Duration(seconds: 2))), isTrue);
    expect(model.isSettling(t.add(const Duration(seconds: 3))), isFalse);
    expect(model.stats.samples, 4, reason: 'frames 0, 3, 4, 5 count; 1-2 were settling');

    // The graph agrees with the stats: the shading stops at the restart
    // instead of running on to the right edge as a still-open settle does.
    final settleColor = AraColors.accentWarning.withValues(alpha: 0.08);
    List<Rect> shading(GuideGraphModel m) {
      final canvas = _RectCanvas();
      GuideGraphPainter(m).paint(canvas, const Size(600, 160));
      return canvas.rects
          .where((r) => r.$2.toARGB32() == settleColor.toARGB32())
          .map((r) => r.$1)
          .toList();
    }

    final stillOpen = GuideGraphModel(
      steps: steps,
      markers: [model.markers.first],
      settings: const GuideGraphSettings(),
      fallbackScale: null,
    );
    final closed = shading(model);
    final open = shading(stillOpen);
    expect(closed, hasLength(1));
    expect(open, hasLength(1));
    final slot = (open.single.right - open.single.left) / 5.5; // dither at frame 0.5 → right edge
    expect(closed.single.right, lessThan(open.single.right - 2 * slot),
        reason: 'frames 3-5 are guiding again: no shading over them');
  });

  test('GuideGraphModel: unit choice, visible window and auto y-range follow '
      'PHD2', () {
    final t = DateTime.utc(2026);
    GuideGraphModel model(List<GuideStep> steps,
            {GuideGraphSettings settings = const GuideGraphSettings(),
            double? fallbackScale}) =>
        GuideGraphModel(
            steps: steps, markers: const [], settings: settings, fallbackScale: fallbackScale);

    final arcsec = model([
      GuideStep(at: t, raPx: 0.5, decPx: 0.1, raArcsec: 1.3, decArcsec: 0.2, pixelScaleArcsec: 2.6),
      GuideStep(at: t, raPx: 0.1, decPx: -0.9, raArcsec: 0.2, decArcsec: -1.8, pixelScaleArcsec: 2.6),
    ]);
    expect(arcsec.inArcsec, isTrue);
    expect(arcsec.yHalfRange, 2.0);
    expect(arcsec.stats.peakDec, 1.8);

    final px = model([GuideStep(at: t, raPx: 0.3, decPx: -0.2)]);
    expect(px.inArcsec, isFalse);
    expect(px.yHalfRange, 0.5);

    // A client-side scale converts pixel-only steps to arcsec.
    final converted = model([GuideStep(at: t, raPx: 1.0, decPx: 0.0)], fallbackScale: 3.0);
    expect(converted.inArcsec, isTrue);
    expect(converted.yHalfRange, 4.0);

    // Forced px ignores the scale; forced arcsec with no scale plots nothing.
    expect(model([GuideStep(at: t, raPx: 1.0, decPx: 0.0)],
            fallbackScale: 3.0, settings: const GuideGraphSettings(unit: GuideGraphUnit.px))
        .inArcsec, isFalse);
    final blind = model([GuideStep(at: t, raPx: 1.0, decPx: 0.0)],
        settings: const GuideGraphSettings(unit: GuideGraphUnit.arcsec));
    expect(blind.inArcsec, isTrue);
    expect(blind.stats.samples, 0);

    // Fixed y wins over auto; the window is the newest xRange frames.
    final many = model(
        [for (var i = 0; i < 120; i++) GuideStep(at: t, raPx: i.toDouble(), decPx: 0)],
        settings: const GuideGraphSettings(xRange: 50, yHalfRange: 1));
    expect(many.visible.length, 50);
    expect(many.visible.first.raPx, 70);
    expect(many.yHalfRange, 1);

    // Beyond the ladder the top rung holds (clipped, not unbounded).
    expect(model([GuideStep(at: t, raPx: 0, decPx: 0, raArcsec: 40, decArcsec: 0, pixelScaleArcsec: 2)]).yHalfRange, 16.0);

    // Frames inside a dither's settle window are drawn but kept out of the
    // stats and the auto y range (Ara's choice; PHD2's graph counts them).
    final dithered = GuideGraphModel(
      steps: [
        for (var i = 0; i < 10; i++)
          GuideStep(at: t.add(Duration(seconds: i)), raPx: 0.1, decPx: 0.1, raArcsec: 0.2, decArcsec: 0.2, pixelScaleArcsec: 2),
        for (var i = 10; i < 14; i++)
          GuideStep(at: t.add(Duration(seconds: i)), raPx: 5, decPx: 5, raArcsec: 10, decArcsec: 10, pixelScaleArcsec: 2),
        for (var i = 14; i < 20; i++)
          GuideStep(at: t.add(Duration(seconds: i)), raPx: 0.1, decPx: 0.1, raArcsec: 0.2, decArcsec: 0.2, pixelScaleArcsec: 2),
      ],
      markers: [
        GuideMarker(at: t.add(const Duration(seconds: 10, milliseconds: -500)), kind: GuideMarkerKind.dithered),
        GuideMarker(at: t.add(const Duration(seconds: 14, milliseconds: -500)), kind: GuideMarkerKind.settleDone, status: 0),
      ],
      settings: const GuideGraphSettings(),
      fallbackScale: null,
    );
    expect(dithered.isSettling(t.add(const Duration(seconds: 11))), isTrue);
    expect(dithered.isSettling(t.add(const Duration(seconds: 15))), isFalse);
    expect(dithered.stats.samples, 16);
    expect(dithered.stats.peakRa, 0.2);
    expect(dithered.yHalfRange, 0.5);
  });

  testWidgets('the Tune dialog shows the runtime-safe controls only',
      (tester) async {
    final container = await _pump(tester,
        status: const GuiderStatus(
          name: 'OpenAstro Guider',
          connectionState: GuiderConnectionState.connected,
          runtimeState: GuiderRuntimeState.guiding,
          rmsTotal: 0.5,
        ));
    await tester.tap(find.byTooltip('Tune guiding…'));
    await tester.pumpAndSettle();

    expect(find.byType(GuidingTuneDialog), findsOneWidget);
    expect(find.text('RA aggressiveness'), findsOneWidget);
    expect(find.text('Dec aggressiveness'), findsOneWidget);
    expect(find.text('RA minimum move (px)'), findsOneWidget);
    expect(find.text('Dec minimum move (px)'), findsOneWidget, reason: '#1156 — Dec has its own dead band');
    expect(find.text('Dec guide mode'), findsOneWidget);
    expect(find.text('Dither (main-camera pixels)'), findsOneWidget);
    // Guide exposure (set_exposure, runtime-safe) — unset by default.
    expect(find.text('Guide exposure'), findsOneWidget);
    expect(find.text('Unset'), findsOneWidget);
    expect(find.text('Guide camera'), findsNothing);
    expect(find.text('Applies live — guiding is not interrupted.'),
        findsOneWidget);
    // Default aggressiveness renders as a percent: RA Hysteresis 0.7, Dec Resist Switch 1.0.
    expect(find.text('70%'), findsOneWidget);
    expect(find.text('100%'), findsOneWidget);

    await _teardownPanel(tester, container);
  });

  testWidgets('a guide exposure outside the dark-library range shows the '
      'hint; one inside does not', (tester) async {
    final container = await _pump(tester,
        status: const GuiderStatus(
          name: 'OpenAstro Guider',
          connectionState: GuiderConnectionState.connected,
          runtimeState: GuiderRuntimeState.guiding,
        ),
        profileApi: _FakeProfileApi(() async => const TestPhd2Settings(
            guideExposureMinMs: 1000, guideExposureMaxMs: 6000)));
    await tester.tap(find.byTooltip('Tune guiding…'));
    await tester.pumpAndSettle();
    final hint = find.textContaining('Outside your dark-library range');
    expect(hint, findsNothing, reason: 'Unset: nothing to compare against');

    await tester.tap(find.text('Unset'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('0.5 s').last);
    await tester.pumpAndSettle();
    expect(hint, findsOneWidget, reason: '0.5 s is under the 1 s dark minimum');
    expect(find.textContaining('(1 s–6 s)'), findsOneWidget);

    await tester.tap(find.text('0.5 s'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('2 s').last);
    await tester.pumpAndSettle();
    expect(hint, findsNothing, reason: '2 s is inside the range');
    await _teardownPanel(tester, container);
  });

  FilledButton applyButton(WidgetTester tester) =>
      tester.widget<FilledButton>(find
          .ancestor(
              of: find.text('Apply'),
              matching: find.bySubtype<FilledButton>())
          .first);

  testWidgets('Apply is disabled until the initial hydrate succeeds — a '
      'full-object PUT must never run from client defaults', (tester) async {
    final gate = Completer<Phd2Settings>();
    final container = await _pump(tester,
        status: const GuiderStatus(
          name: 'OpenAstro Guider',
          connectionState: GuiderConnectionState.connected,
          runtimeState: GuiderRuntimeState.guiding,
          rmsTotal: 0.5,
        ),
        profileApi: _FakeProfileApi(() => gate.future));
    await tester.tap(find.byTooltip('Tune guiding…'));
    await tester.pump();
    await tester.pump();
    expect(applyButton(tester).onPressed, isNull,
        reason: 'hydrate has not resolved yet');

    gate.complete(const TestPhd2Settings(host: 'daemon.local'));
    await tester.pump();
    expect(applyButton(tester).onPressed, isNotNull);
    expect(container.read(phd2SettingsProvider).value?.host, 'daemon.local',
        reason: 'the shared section holds the rig\'s copy, never a client default');

    await _teardownPanel(tester, container);
  });

  testWidgets('a late-appearing profile API still hydrates an open dialog',
      (tester) async {
    // The dialog can open before saved servers resolve (profile API null).
    // The listenManual retry must hydrate once the API appears — otherwise
    // Apply stays silently disabled for the whole dialog session.
    final api = _FakeGuiderApi()
      ..status = const GuiderStatus(
        name: 'OpenAstro Guider',
        connectionState: GuiderConnectionState.connected,
        runtimeState: GuiderRuntimeState.guiding,
        rmsTotal: 0.5,
      );
    final container = ProviderContainer(overrides: [
      serverLinkUpProvider.overrideWithValue(true),
      savedServerServiceProvider
          .overrideWithValue(_FakeSavedServerService(const [_server])),
      rigCameraTakingFramesProvider.overrideWithValue(false),
      guiderApiFactoryProvider.overrideWithValue((_) => api),
      wsEventsProvider.overrideWith((ref) => const Stream<WsEvent>.empty()),
      profileApiProvider.overrideWith((ref) => ref.watch(_apiSwitchProvider)),
      guiderLiveApiFactoryProvider.overrideWithValue((_) => _NoHistoryLive()),
      sequenceRunStateProvider.overrideWith(() => _Run(null)),
    ]);
    addTearDown(container.dispose);
    await tester.pumpWidget(UncontrolledProviderScope(
      container: container,
      child: const MaterialApp(home: Scaffold(body: GuidingStrip())),
    ));
    await tester.pump();
    await tester.pump();

    await tester.tap(find.byTooltip('Tune guiding…'));
    await tester.pump();
    await tester.pump();
    expect(applyButton(tester).onPressed, isNull,
        reason: 'no profile API yet — hydrate could not run');

    container.read(_apiSwitchProvider.notifier).set(_FakeProfileApi());
    await tester.pump();
    await tester.pump();
    expect(applyButton(tester).onPressed, isNotNull,
        reason: 'the late-appearing API must trigger the hydrate retry');

    await _teardownPanel(tester, container);
  });

  testWidgets('edits are a local draft: Done discards, provider untouched '
      'until Apply', (tester) async {
    final container = await _pump(tester,
        status: const GuiderStatus(
          name: 'OpenAstro Guider',
          connectionState: GuiderConnectionState.connected,
          runtimeState: GuiderRuntimeState.guiding,
          rmsTotal: 0.5,
        ));
    await tester.tap(find.byTooltip('Tune guiding…'));
    await tester.pumpAndSettle();

    // Drag the RA slider: the DRAFT changes (dialog shows 100% for RA too, Dec
    // is at its 100% default), the shared provider does not — unapplied edits
    // never sit in shared state, so no other surface's hydrate/save can leak
    // or clobber them.
    await tester.drag(find.byType(Slider).first, const Offset(400, 0));
    await tester.pump();
    expect(find.text('100%'), findsNWidgets(2));
    expect(container.read(phd2SettingsProvider).value!.raAggressiveness, 0.7,
        reason: 'provider unchanged until Apply');

    // Done discards the draft; reopening shows the provider values again.
    await tester.ensureVisible(find.text('Done'));
    await tester.tap(find.text('Done'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Tune guiding…'));
    await tester.pumpAndSettle();
    expect(find.text('70%'), findsOneWidget,
        reason: 'the discarded draft must not survive a reopen');

    await _teardownPanel(tester, container);
  });

  testWidgets('opening the dialog never clobbers staged Settings edits '
      'in the shared provider', (tester) async {
    final container = await _pump(tester,
        status: const GuiderStatus(
          name: 'OpenAstro Guider',
          connectionState: GuiderConnectionState.connected,
          runtimeState: GuiderRuntimeState.guiding,
          rmsTotal: 0.5,
        ));
    // Simulate an unsaved Settings → Guider edit staged in the shared provider.
    container.read(phd2SettingsProvider.notifier).setHost('edited.local');

    await tester.tap(find.byTooltip('Tune guiding…'));
    await tester.pumpAndSettle();
    expect(container.read(phd2SettingsProvider).value!.host, 'edited.local',
        reason: 'the dialog hydrates its own draft, never the shared provider');

    // Apply persists daemon-copy + tuning fields and touches only the six
    // tuning fields in the provider — the staged host edit survives.
    await tester.drag(find.byType(Slider).first, const Offset(400, 0));
    await tester.pump();
    await tester.ensureVisible(find.text('Apply'));
    await tester.tap(find.text('Apply'));
    await tester.pumpAndSettle();
    expect(container.read(phd2SettingsProvider).value!.host, 'edited.local');
    expect(container.read(phd2SettingsProvider).value!.raAggressiveness, 1.0);

    await _teardownPanel(tester, container);
  });

  testWidgets('invalid numeric input never enters the draft', (tester) async {
    final container = await _pump(tester,
        status: const GuiderStatus(
          name: 'OpenAstro Guider',
          connectionState: GuiderConnectionState.connected,
          runtimeState: GuiderRuntimeState.guiding,
          rmsTotal: 0.5,
        ));
    await tester.tap(find.byTooltip('Tune guiding…'));
    await tester.pumpAndSettle();

    // A negative minimum move is rejected at parse time (the notifier bound,
    // mirrored) — the field snaps back to the canonical draft value instead
    // of sitting invalid until an Apply silently drops it.
    // Two fields show 0.15 now (RA and Dec minimum move, #1156); the RA row comes first.
    final field = find.widgetWithText(TextField, '0.15').first;
    await tester.enterText(field, '-3');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(find.widgetWithText(TextField, '0.15'), findsNWidgets(2),
        reason: 'invalid input snaps back to the last good value');
    expect(container.read(phd2SettingsProvider).value!.minimumMove, 0.15);
    expect(container.read(phd2SettingsProvider).value!.decMinimumMove, 0.15);

    await _teardownPanel(tester, container);
  });

  testWidgets('Apply commits the draft to the provider', (tester) async {
    final profileApi = _FakeProfileApi();
    final equipment = _RecordingEquipmentClient();
    final container = await _pump(tester,
        status: const GuiderStatus(
          name: 'OpenAstro Guider',
          connectionState: GuiderConnectionState.connected,
          runtimeState: GuiderRuntimeState.guiding,
          rmsTotal: 0.5,
        ),
        profileApi: profileApi,
        equipment: equipment);
    await tester.tap(find.byTooltip('Tune guiding…'));
    await tester.pumpAndSettle();
    await tester.drag(find.byType(Slider).first, const Offset(400, 0));
    await tester.pump();
    // Choose a guide exposure (default Unset) from the dropdown.
    await tester.tap(find.text('Unset'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('2 s').last);
    await tester.pumpAndSettle();
    // Lower the guide camera gain from its 50 % default.
    await tester.enterText(find.widgetWithText(TextField, '50'), '30');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Apply'));
    await tester.tap(find.text('Apply'));
    await tester.pumpAndSettle();
    expect(container.read(phd2SettingsProvider).value!.raAggressiveness, 1.0,
        reason: 'Apply commits the draft, then persists');
    expect(container.read(phd2SettingsProvider).value!.guideExposureMs, 2000);
    // The PUT carries the chosen guide exposure…
    expect(profileApi.puts, hasLength(1));
    expect(profileApi.puts.single.guideExposureMs, 2000);
    expect(profileApi.puts.single.guideCameraGain, 30);
    expect(container.read(phd2SettingsProvider).value!.guideCameraGain, 30);
    expect(profileApi.puts.single.raAggressiveness, 1.0);
    // …and the re-push is the tuning-only one: the full push re-sends the
    // equipment selections and stops guiding mid-run.
    expect(equipment.pushes, [true],
        reason: 'Apply must request pushProfile(tuningOnly: true)');
    expect(find.text('Applied — guiding continues uninterrupted.'),
        findsOneWidget);

    await _teardownPanel(tester, container);
  });

  testWidgets('Tune Guiding: Apply sends the tuning over the rig\'s copy with '
      'its tag, never an edit staged elsewhere (ADR 0015)', (tester) async {
    final profileApi = _FakeProfileApi(
      () async => const TestPhd2Settings(host: 'rig.lan', guiderCamera: 'ZWO'),
    );
    final container = await _pump(tester,
        status: const GuiderStatus(
          name: 'OpenAstro Guider',
          connectionState: GuiderConnectionState.connected,
          runtimeState: GuiderRuntimeState.guiding,
          rmsTotal: 0.5,
        ),
        profileApi: profileApi);
    await tester.pump();
    // An edit staged in the shared section, not saved yet.
    container.read(phd2SettingsProvider.notifier).setHost('edited.local');
    await tester.tap(find.byTooltip('Tune guiding…'));
    await tester.pumpAndSettle();
    await tester.drag(find.byType(Slider).first, const Offset(400, 0));
    await tester.pump();
    await tester.ensureVisible(find.text('Apply'));
    await tester.tap(find.text('Apply'));
    await tester.pumpAndSettle();
    expect(profileApi.ifMatches, ['"v1"']);
    final put = profileApi.puts.single;
    expect(put.raAggressiveness, 1.0);
    expect(put.host, 'rig.lan', reason: 'the staged host is not sent');
    expect(put.guiderCamera, 'ZWO');
    expect(container.read(phd2SettingsProvider).value!.host, 'edited.local');

    await _teardownPanel(tester, container);
  });

  testWidgets('Tune Guiding: Apply over a copy another device saved since is '
      'refused, nothing written or pushed (ADR 0015)', (tester) async {
    final profileApi = _FakeProfileApi();
    final equipment = _RecordingEquipmentClient();
    final container = await _pump(tester,
        status: const GuiderStatus(
          name: 'OpenAstro Guider',
          connectionState: GuiderConnectionState.connected,
          runtimeState: GuiderRuntimeState.guiding,
          rmsTotal: 0.5,
        ),
        profileApi: profileApi,
        equipment: equipment);
    await tester.tap(find.byTooltip('Tune guiding…'));
    await tester.pumpAndSettle();
    profileApi.savedElsewhere();
    await tester.drag(find.byType(Slider).first, const Offset(400, 0));
    await tester.pump();
    await tester.ensureVisible(find.text('Apply'));
    await tester.tap(find.text('Apply'));
    await tester.pumpAndSettle();
    expect(profileApi.puts, isEmpty);
    expect(equipment.pushes, isEmpty);
    expect(find.textContaining('changed on the rig'), findsOneWidget);

    await _teardownPanel(tester, container);
  });

  group('what the guider did not apply (#1748)', () {
    const guiding = GuiderStatus(
      name: 'OpenAstro Guider',
      connectionState: GuiderConnectionState.connected,
      runtimeState: GuiderRuntimeState.guiding,
      rmsTotal: 0.5,
    );
    const notLanded = GuiderAdvancedView(
      connected: true,
      notApplied: [GuiderNotApplied('RA aggressiveness', 'The current guide algorithm has no aggressiveness setting.')],
    );
    Future<void> apply(WidgetTester tester) async {
      await tester.ensureVisible(find.text('Apply'));
      await tester.tap(find.text('Apply'));
      await tester.pumpAndSettle();
    }

    testWidgets('Tune Guiding lists it and does not read as a clean success', (tester) async {
      final container = await _pump(tester, status: guiding, advanced: notLanded);
      await tester.tap(find.byTooltip('Tune guiding…'));
      await tester.pumpAndSettle();
      await apply(tester);
      expect(find.byKey(const Key('guider-not-applied')), findsOneWidget);
      expect(find.text('Applied — guiding continues uninterrupted.'), findsNothing);
      await _teardownPanel(tester, container);
    });

    testWidgets('Tune Guiding shows the exposure the rig took for one the guider does not have, and sends that from then on (#2321)', (tester) async {
      late final _FakeProfileApi profileApi;
      // The rig saves 15 s for the 30 s that was sent.
      profileApi = _FakeProfileApi(() async => TestPhd2Settings(guideExposureMs: profileApi.puts.isEmpty ? 30000 : 15000));
      final container = await _pump(tester, status: guiding, advanced: notLanded, profileApi: profileApi);
      await tester.tap(find.byTooltip('Tune guiding…'));
      await tester.pumpAndSettle();
      expect(find.text('30 s'), findsOneWidget);
      await apply(tester);
      expect(find.text('15 s'), findsOneWidget);
      expect(find.text('30 s'), findsNothing);
      await apply(tester);
      expect([for (final p in profileApi.puts) p.guideExposureMs], [30000, 15000]);
      await _teardownPanel(tester, container);
    });

    testWidgets('a re-Apply that fails does not leave the old list up', (tester) async {
      final container = await _pump(tester, status: guiding, advanced: notLanded, profileApi: _FailsAfterFirstProfileApi());
      await tester.tap(find.byTooltip('Tune guiding…'));
      await tester.pumpAndSettle();
      await apply(tester);
      expect(find.byKey(const Key('guider-not-applied')), findsOneWidget);
      await apply(tester);
      expect(find.byKey(const Key('guider-not-applied')), findsNothing);
      await _teardownPanel(tester, container);
    });
  });

  testWidgets('hydrate failure: error surfaced and Apply stays disabled',
      (tester) async {
    final container = await _pump(tester,
        status: const GuiderStatus(
          name: 'OpenAstro Guider',
          connectionState: GuiderConnectionState.connected,
          runtimeState: GuiderRuntimeState.guiding,
          rmsTotal: 0.5,
        ),
        profileApi: _FakeProfileApi(
            () async => throw StateError("Your rig didn't answer.")));
    await tester.tap(find.byTooltip('Tune guiding…'));
    await tester.pump();
    await tester.pump();

    // A StateError already carries copy written for people — friendlyError
    // passes it through rather than wrapping it in a second sentence.
    expect(find.textContaining("Your rig didn't answer."), findsOneWidget);
    expect(applyButton(tester).onPressed, isNull,
        reason: 'applying defaults would clobber the saved profile');

    await _teardownPanel(tester, container);
  });

  testWidgets('disconnected: hint shown and the controls are inert',
      (tester) async {
    final container = await _pump(tester,
        status: const GuiderStatus(
          name: 'OpenAstro Guider',
          connectionState: GuiderConnectionState.disconnected,
          runtimeState: GuiderRuntimeState.stopped,
        ));
    expect(find.text('disconnected'), findsOneWidget);

    await tester.tap(find.byTooltip('Tune guiding…'));
    await tester.pumpAndSettle();

    expect(
        find.textContaining('Guider disconnected — connect the guider'),
        findsOneWidget);
    // Controls render (saved values stay visible) but are inert, and Apply
    // is hard-disabled while disconnected.
    final ignore = tester.widget<IgnorePointer>(find
        .ancestor(
            of: find.text('RA aggressiveness'),
            matching: find.byType(IgnorePointer))
        .first);
    expect(ignore.ignoring, isTrue);
    expect(applyButton(tester).onPressed, isNull);

    await _teardownPanel(tester, container);
  });

  test('the strip labels every guider phase in the shared wording, lower case (#1364)', () {
    GuiderStatus st(GuiderRuntimeState r, {Map<String, dynamic>? cal}) =>
        cal == null
        ? GuiderStatus(
            name: 'G',
            connectionState: GuiderConnectionState.connected,
            runtimeState: r,
          )
        : GuiderStatus.fromJson(<String, dynamic>{
            'state': 'connected',
            'runtime': cal,
          });
    expect(
      GuidingStrip.stateLabel(_en, st(GuiderRuntimeState.looping)),
      'looping',
    );
    expect(
      GuidingStrip.stateLabel(_en, st(GuiderRuntimeState.starSelected)),
      'star selected',
    );
    expect(
      GuidingStrip.stateLabel(_en, st(GuiderRuntimeState.settling)),
      'settling',
    );
    expect(
      GuidingStrip.stateLabel(_en, st(GuiderRuntimeState.starLost)),
      'star lost',
    );
    expect(
      GuidingStrip.stateLabel(_en, st(GuiderRuntimeState.unknown)),
      'connected',
      reason: 'not yet polled',
    );
    expect(GuidingStrip.stateLabel(_en, null), 'disconnected');
    expect(
      GuidingStrip.stateLabel(_en, const GuiderStatus(name: 'g', connectionState: GuiderConnectionState.connected,
          runtimeState: GuiderRuntimeState.unknown, guideCameraLost: 'not_connected')),
      'guide camera disconnected',
      reason: '#1871: not "connected"',
    );
    expect(
      GuidingStrip.stateLabel(
        _en,
        st(
          GuiderRuntimeState.calibrating,
          cal: {
            'state': 'calibrating',
            'calibration_direction': 'East',
            'calibration_step': 4,
            'calibration_distance_px': 6.0,
          },
        ),
      ),
      'calibrating · East step 4 · 6.0 px',
      reason: 'a guider that reports no target keeps today\'s text',
    );
    expect(
      GuidingStrip.stateLabel(
        _en,
        st(
          GuiderRuntimeState.calibrating,
          cal: {
            'state': 'calibrating',
            'calibration_direction': 'East',
            'calibration_step': 4,
            'calibration_distance_px': 6.0,
            'calibration_target_px': 25,
          },
        ),
      ),
      'calibrating · East step 4 · 6.0 of 25 px',
    );
    for (final r in GuiderRuntimeState.values.where(
      (r) => r != GuiderRuntimeState.unknown,
    )) {
      expect(
        GuidingStrip.stateLabel(_en, st(r)),
        guiderRuntimeText(_en, r).toLowerCase(),
        reason: '$r drifts from the shared wording',
      );
    }
  });

  group('#1311 PA residual chip', () {
    const guiding = GuiderStatus(
      name: 'OpenAstro Guider',
      connectionState: GuiderConnectionState.connected,
      runtimeState: GuiderRuntimeState.guiding,
    );

    testWidgets('a finished measurement reads as a lower bound with the '
        'Polar Align band; the tooltip compares it with Align', (tester) async {
      final container = await _pump(tester,
          status: const GuiderStatus(
            name: 'OpenAstro Guider',
            connectionState: GuiderConnectionState.connected,
            runtimeState: GuiderRuntimeState.guiding,
            paResidual: PaResidual(
              id: 'r1',
              status: PaResidualStatus.done,
              sampleSeconds: 300,
              targetSeconds: 300,
              frames: 120,
              driftArcsecPerMin: 0.21,
              paErrorMinArcmin: 0.8,
              uncertaintyArcmin: 0.2,
              alignErrorArcmin: 0.68,
            ),
          ));
      expect(find.text('PA ≥ 48″ · Excellent'), findsOneWidget);
      final tip = tester.widget<Tooltip>(find.ancestor(
          of: find.text('PA ≥ 48″ · Excellent'), matching: find.byType(Tooltip)));
      expect(tip.message, contains('at least 48″'));
      expect(tip.message, contains("Polar Align's figure: 41″"));
      await _teardownPanel(tester, container);
    });

    testWidgets('measuring shows progress from guider.pa_residual; a noisy '
        'fit says so instead of a band', (tester) async {
      final ws = StreamController<WsEvent>.broadcast();
      addTearDown(() => unawaited(ws.close()));
      final container = await _pump(tester, status: guiding, ws: ws.stream);
      expect(find.textContaining('PA'), findsNothing, reason: 'nothing measured yet');

      ws.add(WsEvent(type: 'guider.pa_residual', ts: DateTime.utc(2026, 10, 8), seq: 1, payload: const {
        'id': 'r2', 'status': 'measuring', 'sample_seconds': 60.0, 'target_seconds': 300.0, 'frames': 24,
      }));
      await tester.pump(); // the stream delivers
      await tester.pump(); // the strip rebuilds
      expect(container.read(paResidualProvider)?.status, PaResidualStatus.measuring);
      expect(find.text('PA residual · measuring 1:00 / 5:00'), findsOneWidget);

      ws.add(WsEvent(type: 'guider.pa_residual', ts: DateTime.utc(2026, 10, 8), seq: 2, payload: const {
        'id': 'r2', 'status': 'done', 'sample_seconds': 300.0, 'target_seconds': 300.0, 'frames': 120,
        'pa_error_min_arcmin': 1.6, 'uncertainty_arcmin': 1.4, 'reliable': false,
      }));
      await tester.pump();
      await tester.pump();
      expect(find.text('PA ≥ 96″ · noisy'), findsOneWidget);
      await _teardownPanel(tester, container);
    });

    testWidgets('a window whose Dec pulses the star did not answer reads as backlash, not noisy (#2072)', (tester) async {
      final ws = StreamController<WsEvent>.broadcast();
      addTearDown(() => unawaited(ws.close()));
      final container = await _pump(tester, status: guiding, ws: ws.stream);
      ws.add(WsEvent(type: 'guider.pa_residual', ts: DateTime.utc(2026, 11, 22), seq: 1, payload: const {
        'id': 'r9', 'status': 'done', 'sample_seconds': 301.0, 'target_seconds': 300.0, 'frames': 130,
        'pa_error_min_arcmin': 45.61, 'uncertainty_arcmin': 1.0, 'reliable': false, 'align_error_arcmin': 0.61,
        'above_align': null, 'dec_pulses_unanswered': true,
      }));
      await tester.pump();
      await tester.pump();
      expect(find.text('PA ≥ 46′ · backlash'), findsOneWidget);
      final tip = tester.widget<Tooltip>(find.ancestor(
          of: find.text('PA ≥ 46′ · backlash'), matching: find.byType(Tooltip)));
      expect(tip.message, contains("Dec backlash ate the guide pulses, so this window can't measure polar alignment."));
      expect(tip.message, isNot(contains('too noisy')));
      await _teardownPanel(tester, container);
    });

    testWidgets('a run with too many Dec corrections shows no number, no band and no warning (#2524)', (tester) async {
      final ws = StreamController<WsEvent>.broadcast();
      addTearDown(() => unawaited(ws.close()));
      final container = await _pump(tester, status: guiding, ws: ws.stream);
      ws.add(WsEvent(type: 'guider.pa_residual', ts: DateTime.utc(2026, 12, 31), seq: 1, payload: const {
        'id': 'r10', 'status': 'unavailable', 'sample_seconds': 180.0, 'target_seconds': 300.0, 'frames': 73, 'reason': 'dec_pulses',
      }));
      await tester.pump();
      await tester.pump();
      expect(find.textContaining('PA ≥'), findsNothing);
      final tip = tester.widget<Tooltip>(find.ancestor(of: find.text('PA residual n/a'), matching: find.byType(Tooltip)));
      expect(tip.message, contains('Dec corrections too often'));
      await _teardownPanel(tester, container);
    });

    testWidgets('a fit far above Polar Align says so instead of noisy (#1731)', (tester) async {
      final container = await _pump(tester,
          status: const GuiderStatus(
            name: 'OpenAstro Guider',
            connectionState: GuiderConnectionState.connected,
            runtimeState: GuiderRuntimeState.guiding,
            paResidual: PaResidual(
              id: 'r4',
              status: PaResidualStatus.done,
              sampleSeconds: 300,
              paErrorMinArcmin: 17,
              uncertaintyArcmin: 0.5,
              reliable: false,
              alignErrorArcmin: 0.9,
            ),
          ));
      expect(find.text('PA ≥ 17′ · disagrees with Polar Align'), findsOneWidget);
      final tip = tester.widget<Tooltip>(find.ancestor(
          of: find.text('PA ≥ 17′ · disagrees with Polar Align'), matching: find.byType(Tooltip)));
      expect(tip.message, isNot(contains('too noisy')));
      expect(tip.message, contains('Polar Align and guiding disagree'));
      await _teardownPanel(tester, container);
    });

    testWidgets('hidden while the guider is not connected', (tester) async {
      final container = await _pump(tester,
          status: const GuiderStatus(
            name: 'OpenAstro Guider',
            connectionState: GuiderConnectionState.disconnected,
            runtimeState: GuiderRuntimeState.stopped,
            paResidual: PaResidual(id: 'r3', status: PaResidualStatus.done, paErrorMinArcmin: 2),
          ));
      expect(find.textContaining('PA ≥'), findsNothing);
      await _teardownPanel(tester, container);
    });
  });
}

/// #1364 — a live-view client with no history, so the step buffer's seed
/// never reaches the network.
class _NoHistoryLive implements GuiderLiveClient {
  @override
  Future<List<Map<String, dynamic>>> getHistory() async => const [];
  @override
  Future<GuiderLive> getLive() async => GuiderLive.disconnected;
  @override
  Future<Uint8List?> getFrame() async => null;
  @override
  Future<void> loop() async {}
  @override
  Future<void> stop() async {}
  @override
  Future<void> selectStar(double x, double y) async {}
  @override
  Future<void> deselectStar() async {}
  @override
  Future<void> findStar() async {}
  @override
  Future<GuiderCalibrationView> getCalibration() async => GuiderCalibrationView.disconnected;
  @override
  Future<void> clearCalibration() async {}
  @override
  void close() {}
}
