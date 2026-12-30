import 'package:dio/dio.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openastroara/l10n/app_localizations.dart';
import 'package:openastroara/l10n_delegates.dart';
import 'package:openastroara/state/ws/ws_providers.dart';
import 'package:openastroara/models/discovered_device.dart';
import 'package:openastroara/models/equipment_device_status.dart';
import 'package:openastroara/models/focuser_status.dart';
import 'package:openastroara/models/server.dart';
import 'package:openastroara/screens/settings/panels/equipment_focuser_panel.dart';
import 'package:openastroara/models/autofocus_run.dart';
import 'package:openastroara/services/autofocus_api.dart';
import 'package:openastroara/services/equipment_device_api.dart';
import 'package:openastroara/services/saved_server_service.dart';
import 'package:openastroara/state/equipment/focuser_state.dart';
import 'package:openastroara/state/saved_server_state.dart';
import 'package:openastroara/state/settings/advanced_settings_state.dart';
import 'package:openastroara/state/simple_mode_state.dart';

import '../../../support/refused_answer.dart';

class _FakeSavedServerService implements SavedServerService {
  _FakeSavedServerService(this._stored);
  final List<AraServer> _stored;
  @override
  Future<List<AraServer>> loadAll() async => List.unmodifiable(_stored);
  @override
  Future<void> saveAll(List<AraServer> servers) async {}
  @override
  Future<void> add(AraServer server) async {}
}

class _Advanced extends AdvancedSettings {
  _Advanced(this.on);
  final bool on;
  @override
  Future<bool> build() async => on;
}

class _FakeAutofocusApi implements AutofocusApi {
  @override
  Future<void> recalibrate() async {}

  _FakeAutofocusApi({
    this.terminalState = 'complete',
    this.errorMessage,
    this.failFirstPolls = 0,
    this.runningPolls = 0,
    this.startError,
  });
  final String terminalState;
  final String? errorMessage;
  final int failFirstPolls; // simulate transient poll blips before answering
  final int runningPolls; // answers with 3 of 9 frames done before the end
  final Object? startError; // what the rig answers instead of taking the run
  bool vanish = false; // simulate the daemon losing the job (restart mid-sweep)
  int startCalls = 0;
  int polls = 0;
  @override
  Future<AutofocusJob> start() async {
    startCalls++;
    if (startError case final error?) throw error;
    return const AutofocusJob(jobId: 'j1', state: 'running');
  }

  @override
  Future<AutofocusJob?> job(String jobId) async {
    polls++;
    if (polls <= failFirstPolls) throw Exception('transient blip');
    if (vanish) return null;
    if (polls <= runningPolls) {
      return AutofocusJob(jobId: jobId, state: 'running', done: 3, total: 9);
    }
    return AutofocusJob(
      jobId: jobId,
      state: terminalState,
      errorMessage: errorMessage,
    );
  }

  @override
  Future<AutofocusRun> state() async => AutofocusRun.idle;

  @override
  Future<void> cancel() async {}

  @override
  Future<AutofocusStepSize> stepSize() async =>
      const AutofocusStepSize(stepSize: 31, source: 'measured');

  @override
  Future<AutofocusFrame?> fetchFrame() async => null;

  @override
  void close() {}
}

class _FakeFocuserApi implements EquipmentDeviceClient<FocuserStatus> {
  @override
  Future<void> forget() async {
    calls.add('forget');
  }

  _FakeFocuserApi(this.status);
  FocuserStatus? status;
  final List<String> calls = [];

  /// What a refused command throws; null: every command is taken.
  Object? refusal;
  @override
  Future<FocuserStatus?> getStatus() async => status;
  @override
  Future<void> connect(DiscoveredDevice device) async =>
      calls.add('connect:${device.name}');
  @override
  Future<void> disconnect() async => calls.add('disconnect');
  @override
  Future<void> command(String subpath, [Map<String, dynamic>? body]) async {
    calls.add('command:$subpath:${body?['target_position']}');
    if (refusal case final refusal?) throw refusal;
  }

  @override
  void close() {}
}

FocuserStatus _status({
  EquipmentConnectionState state = EquipmentConnectionState.connected,
  int? position = 1000,
  String runtimeState = 'idle',
  bool zero = false,
  bool calibrate = false,
  String? calibration,
}) => FocuserStatus(
  deviceId: 'foc-0',
  name: 'MoonLite',
  connectionState: state,
  capabilities: FocuserCapabilities(
    minPosition: 0,
    maxPosition: 50000,
    stepSizeUm: 1.5,
    canTempComp: true,
    absoluteFocuser: true,
    canSetZero: zero,
    canCalibrate: calibrate,
  ),
  runtimeState: runtimeState,
  calibration: calibration,
  position: position,
  temperature: 3.2,
  tempCompEnabled: false,
);

/// The rig's 409 to `POST /equipment/focuser/autofocus`, raw as the API file passes it on.
DioException _refused(Map<String, Object?> body) {
  final request = RequestOptions(path: '/api/v1/equipment/focuser/autofocus');
  return DioException(
    requestOptions: request,
    type: DioExceptionType.badResponse,
    response: Response(requestOptions: request, statusCode: 409, data: body),
  );
}

Future<void> _wideSurface(WidgetTester tester) async {
  await tester.binding.setSurfaceSize(const Size(1200, 1000));
  addTearDown(() => tester.binding.setSurfaceSize(null));
}

Future<_FakeFocuserApi> _pump(
  WidgetTester tester,
  FocuserStatus? status, {
  _FakeAutofocusApi? autofocus,
  bool advanced = false,
  Locale? locale,
}) async {
  // A working device's status blinks (DESIGN.md status rule) and never settles: Reduce Motion holds it.
  tester.platformDispatcher.accessibilityFeaturesTestValue =
      const FakeAccessibilityFeatures(disableAnimations: true);
  addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
  await _wideSurface(tester);
  final api = _FakeFocuserApi(status);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        serverLinkUpProvider.overrideWith((ref) => true),
        savedServerServiceProvider.overrideWithValue(
          _FakeSavedServerService(const [AraServer(hostname: 'h', port: 5555)]),
        ),
        focuserApiFactoryProvider.overrideWithValue((_) => api),
        // #2036: the switch rules in Simple Mode only.
        simpleModeActiveProvider.overrideWithValue(true),
        advancedSettingsProvider.overrideWith(() => _Advanced(advanced)),
        autofocusApiFactoryProvider.overrideWithValue(
          (_) => autofocus ?? _FakeAutofocusApi(),
        ),
      ],
      child: MaterialApp(
        locale: locale,
        localizationsDelegates: appLocalizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: const Scaffold(body: EquipmentFocuserPanel()),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return api;
}

void main() {
  testWidgets(
    'the derived step size shows beside the focuser with Advanced on (#1544)',
    (tester) async {
      await _pump(tester, _status(), advanced: true);
      expect(
        find.text('Derived: 31 steps, from the V width of the last sweep'),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    'without Advanced the focuser panel shows no derived step size (#1544)',
    (tester) async {
      await _pump(tester, _status());
      expect(find.byKey(const Key('focuser-derived-step-size')), findsNothing);
    },
  );

  testWidgets('renders live position + temperature + move control', (
    tester,
  ) async {
    await _pump(tester, _status(position: 1234));
    expect(find.text('MoonLite'), findsOneWidget);
    expect(find.text('Connected'), findsOneWidget);
    // Shown twice: the live Position row + the Target field seeded from it.
    expect(find.text('1234'), findsNWidgets(2));
    expect(find.text('Position'), findsOneWidget);
    expect(find.text('3.2 °C'), findsOneWidget);
    expect(find.widgetWithText(FilledButton, 'Move'), findsOneWidget);
  });

  // ADR 0009 rule 1: the full UI reaches the same focuser actions as Simple Mode.
  testWidgets('Set zero asks first, then sends setzero', (tester) async {
    final api = await _pump(tester, _status(position: 1234, zero: true));
    expect(
      find.byKey(const Key('focuser-calibrate')),
      findsNothing,
      reason: 'only what the driver offers',
    );
    await tester.tap(find.byKey(const Key('focuser-set-zero')));
    await tester.pumpAndSettle();
    expect(
      api.calls.where((c) => c.startsWith('command:setzero')),
      isEmpty,
      reason: 'asks first',
    );
    await tester.tap(find.byKey(const Key('focuser-set-zero-confirm')));
    await tester.pumpAndSettle();
    expect(api.calls, contains('command:setzero:null'));
  });

  testWidgets('Calibrate travel starts it; while it runs Stop aborts it', (
    tester,
  ) async {
    final api = await _pump(
      tester,
      _status(calibrate: true, calibration: 'not_calibrated'),
    );
    expect(find.byKey(const Key('focuser-set-zero')), findsNothing);
    await tester.tap(find.byKey(const Key('focuser-calibrate')));
    await tester.pumpAndSettle();
    expect(api.calls, contains('command:calibrate:null'));
  });

  testWidgets('a calibrating focuser shows Stop, which aborts', (tester) async {
    final api = await _pump(
      tester,
      _status(zero: true, calibrate: true, calibration: 'calibrating'),
    );
    final zero = tester.widget<OutlinedButton>(
      find.byKey(const Key('focuser-set-zero')),
    );
    expect(zero.onPressed, isNull, reason: 'no zero while it calibrates');
    await tester.tap(find.byKey(const Key('focuser-calibrate-stop')));
    await tester.pumpAndSettle();
    expect(api.calls, contains('command:calibrate/abort:null'));
  });

  testWidgets('Move sends the target position command', (tester) async {
    final api = await _pump(tester, _status(position: 1000));
    await tester.enterText(find.byType(TextField), '2500');
    await tester.tap(find.widgetWithText(FilledButton, 'Move'));
    await tester.pumpAndSettle();
    expect(api.calls, contains('command:move:2500'));
  });

  testWidgets('Move refuses a target with a comma, it does not join the digits', (
    tester,
  ) async {
    final api = await _pump(tester, _status(position: 1000));
    await tester.enterText(find.byType(TextField), '12,5');
    expect(find.text('12,5'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, 'Move'));
    await tester.pumpAndSettle();
    expect(api.calls.where((c) => c.startsWith('command:move')), isEmpty);
    expect(find.text('Enter a target position.'), findsOneWidget);
  });

  testWidgets('Move clamps a past-max target to the device range', (
    tester,
  ) async {
    final api = await _pump(tester, _status());
    await tester.enterText(find.byType(TextField), '99999'); // > max 50000
    await tester.tap(find.widgetWithText(FilledButton, 'Move'));
    await tester.pumpAndSettle();
    expect(api.calls, contains('command:move:50000'));
  });

  testWidgets('a moving focuser shows Moving… and disables Move', (
    tester,
  ) async {
    await _pump(tester, _status(runtimeState: 'moving'));
    expect(find.text('Moving…'), findsOneWidget);
    final btn = tester.widget<FilledButton>(
      find.widgetWithText(FilledButton, 'Move'),
    );
    expect(btn.onPressed, isNull);
  });

  testWidgets('a relative focuser allows a negative step and does not clamp', (
    tester,
  ) async {
    final api = await _pump(
      tester,
      FocuserStatus(
        deviceId: 'foc-1',
        name: 'Relative',
        connectionState: EquipmentConnectionState.connected,
        capabilities: const FocuserCapabilities(
          minPosition: 0,
          maxPosition: 0, // relative focusers report no absolute range
          stepSizeUm: 1.0,
          canTempComp: false,
          absoluteFocuser: false,
        ),
        runtimeState: 'idle',
        position: 0,
        temperature: null,
        tempCompEnabled: false,
      ),
    );
    expect(find.text('Steps (±)'), findsOneWidget);
    await tester.enterText(find.byType(TextField), '-300'); // inward, negative
    await tester.tap(find.widgetWithText(FilledButton, 'Move'));
    await tester.pumpAndSettle();
    // Sent as-is (no clamp to the 0..0 absolute range).
    expect(api.calls, contains('command:move:-300'));
  });

  testWidgets(
    'a command the rig refuses because no focuser is connected says so in Brazilian Portuguese (#2366)',
    (tester) async {
      for (final (command, calibration, act) in [
        (
          'move',
          'not_calibrated',
          find.widgetWithText(FilledButton, 'Mover'),
        ),
        (
          'calibrate',
          'not_calibrated',
          find.byKey(const Key('focuser-calibrate')),
        ),
        (
          'calibrate/abort',
          'calibrating',
          find.byKey(const Key('focuser-calibrate-stop')),
        ),
      ]) {
        await tester.pumpWidget(const SizedBox());
        final api = await _pump(
          tester,
          _status(calibrate: true, calibration: calibration),
          locale: const Locale('pt', 'BR'),
        );
        api.refusal = refusedAnswer('focuser-not-connected');
        await tester.tap(act);
        await tester.pumpAndSettle();
        expect(api.calls.single, startsWith('command:$command:'));
        expect(
          find.textContaining('Nenhum focalizador está conectado. Conecte-o'),
          findsOneWidget,
          reason: command,
        );
      }
    },
  );

  testWidgets('no device connected shows the empty state + Connect…', (
    tester,
  ) async {
    await _pump(tester, null);
    expect(find.text('No focuser connected.'), findsOneWidget);
    expect(find.widgetWithText(TextButton, 'Connect…'), findsOneWidget);
  });

  testWidgets('Run autofocus polls the job to completion', (tester) async {
    final af = _FakeAutofocusApi(terminalState: 'complete');
    await _pump(tester, _status(), autofocus: af);
    await tester.tap(find.widgetWithText(FilledButton, 'Run autofocus'));
    await tester.pump(); // start() resolves; row flips to running
    expect(find.text('Autofocusing…'), findsOneWidget);
    await tester.pump(const Duration(seconds: 3)); // first poll → terminal
    await tester.pumpAndSettle();
    expect(af.startCalls, 1);
    expect(find.textContaining('Autofocus complete'), findsOneWidget);
  });

  testWidgets('failed sweep surfaces the daemon reason inline', (tester) async {
    final af = _FakeAutofocusApi(
      terminalState: 'failed',
      errorMessage: 'Autofocus sweep failed — curve fit unusable',
    );
    await _pump(tester, _status(), autofocus: af);
    await tester.tap(find.widgetWithText(FilledButton, 'Run autofocus'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();
    expect(find.textContaining('curve fit unusable'), findsOneWidget);
  });

  for (final (how, words) in [
    ('complete', 'Foco automático concluído — o focalizador está na melhor posição calculada.'),
    ('failed', 'O foco automático falhou — veja Suporte → Logs'),
    ('cancelled', 'O foco automático foi cancelado.'),
    ('lost', 'O Ara perdeu a varredura de vista — o servidor pode ter reiniciado durante o foco automático. Verifique a posição do focalizador antes de fotografar.'),
    ('unreachable', 'Contato com o servidor perdido durante o foco automático — ele pode ainda estar em andamento. Verifique o painel do Focalizador.'),
  ]) {
    testWidgets('Run autofocus says how it goes and ends in Brazilian Portuguese: $how (#1751)', (tester) async {
      final af = _FakeAutofocusApi(
        terminalState: how,
        failFirstPolls: how == 'unreachable' ? 15 : 0,
        runningPolls: how == 'unreachable' ? 0 : 1,
      )..vanish = how == 'lost';
      await _pump(tester, _status(), autofocus: af, locale: const Locale('pt', 'BR'));
      await tester.tap(find.widgetWithText(FilledButton, 'Executar foco automático'));
      await tester.pump();
      expect(find.text('Foco automático em andamento…'), findsOneWidget);
      if (how == 'complete') {
        await tester.pump(const Duration(seconds: 2));
        await tester.pump();
        expect(find.text('Foco automático em andamento… (3/9)'), findsOneWidget);
      }
      for (var i = 0; i < 16; i++) {
        await tester.pump(const Duration(seconds: 2));
      }
      await tester.pumpAndSettle();
      expect(find.text(words), findsOneWidget);
    });
  }

  testWidgets("Run autofocus refused for a reason the app knows says so in the app's language", (
    tester,
  ) async {
    const locale = Locale('pt', 'BR');
    final af = _FakeAutofocusApi(
      startError: _refused({
        'title': 'The Bahtinov focus readout is running',
        'reason': 'bahtinov-focus-active',
        'detail': 'THE DAEMON SENTENCE',
      }),
    );
    await _pump(tester, _status(), autofocus: af, locale: locale);
    await tester.tap(find.widgetWithText(FilledButton, 'Executar foco automático'));
    await tester.pumpAndSettle();
    expect(af.startCalls, 1);
    expect(
      find.text(lookupAppLocalizations(locale).refusalBahtinovFocusActive),
      findsOneWidget,
    );
  });

  testWidgets("Run autofocus refused without a reason shows the rig's sentence", (
    tester,
  ) async {
    const said =
        'A focus offset calibration is running. Stop it before running autofocus.';
    final af = _FakeAutofocusApi(
      startError: _refused({
        'title': 'offset_calibration_refused',
        'detail': said,
      }),
    );
    await _pump(tester, _status(), autofocus: af);
    await tester.tap(find.widgetWithText(FilledButton, 'Run autofocus'));
    await tester.pumpAndSettle();
    expect(find.text(said), findsOneWidget);
  });

  testWidgets('transient poll blips do not abort the tracking', (tester) async {
    // The daemon job keeps running through a dropped request — one blip must
    // not declare failure (the mid-sweep-outage convention from the device
    // liveness polls).
    final af = _FakeAutofocusApi(terminalState: 'complete', failFirstPolls: 2);
    await _pump(tester, _status(), autofocus: af);
    await tester.tap(find.widgetWithText(FilledButton, 'Run autofocus'));
    await tester.pump();
    // Two failing polls + the successful third (2s apart each).
    await tester.pump(const Duration(seconds: 3));
    await tester.pump(const Duration(seconds: 2));
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpAndSettle();
    expect(find.textContaining('Autofocus complete'), findsOneWidget);
    expect(af.polls, greaterThanOrEqualTo(3));
  });

  testWidgets('a vanished job reads as lost-track, never as finished', (
    tester,
  ) async {
    // The daemon's job store never evicts — a 404 means it LOST STATE (restart
    // mid-sweep) and the focuser may sit at a probe position. The row must warn,
    // not report success.
    final af = _FakeAutofocusApi()..vanish = true;
    await _pump(tester, _status(), autofocus: af);
    await tester.tap(find.widgetWithText(FilledButton, 'Run autofocus'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();
    expect(find.textContaining('Lost track of the sweep'), findsOneWidget);
    expect(find.textContaining('finished'), findsNothing);
  });

  testWidgets('Run autofocus disabled without a connected focuser', (
    tester,
  ) async {
    await _pump(tester, _status(state: EquipmentConnectionState.disconnected));
    final button = tester.widget<FilledButton>(
      find.widgetWithText(FilledButton, 'Run autofocus'),
    );
    expect(button.onPressed, isNull);
    expect(find.text('Connect a focuser to run autofocus.'), findsOneWidget);
    await _pump(
      tester,
      _status(state: EquipmentConnectionState.disconnected),
      locale: const Locale('pt', 'BR'),
    );
    expect(
      find.text('Conecte um focalizador para executar o foco automático.'),
      findsOneWidget,
    );
  });
}
