import 'package:dio/dio.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openastroara/l10n/l10n.dart';
import 'package:openastroara/l10n_delegates.dart';
import 'package:openastroara/state/ws/ws_providers.dart';
import 'package:openastroara/models/camera_status.dart';
import 'package:openastroara/models/discovered_device.dart';
import 'package:openastroara/models/equipment_device_status.dart';
import 'package:openastroara/state/equipment/camera_state.dart';
import 'package:openastroara/models/server.dart';
import 'package:openastroara/models/switch_device.dart';
import 'package:openastroara/screens/settings/panels/equipment_switch_panel.dart';
import 'package:openastroara/services/equipment_driver_api.dart';
import 'package:openastroara/services/saved_server_service.dart';
import 'package:openastroara/services/equipment_discovery_api.dart';
import 'package:openastroara/services/switch_api.dart';
import 'package:openastroara/state/equipment/equipment_discovery_provider.dart';
import 'package:openastroara/state/equipment/switch_state.dart';
import 'package:openastroara/state/saved_server_state.dart';
import 'package:openastroara/state/settings/equipment_connection_state.dart';

import '../../../support/screen_words.dart';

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

class _NoDiscovery implements EquipmentDiscoveryApi {
  @override
  Future<List<DiscoveredDevice>> discover(
    EquipmentDeviceType type, {
    bool forceRefresh = false,
  }) async => const [];
  @override
  void close() {}
}

class _FakeSwitchApi implements SwitchClient {
  final removed = <String>[];
  _FakeSwitchApi(this.devices, {this.setValueError});
  List<SwitchDevice> devices;
  final List<String> calls = [];

  /// Thrown by [setValue] when set, to exercise the error copy.
  final Object? setValueError;

  /// Thrown by the NEXT [getAll] only, to exercise a transient poll failure.
  Object? getAllErrorOnce;

  /// Thrown by every [getAll] while it is set.
  Object? getAllError;

  @override
  Future<List<SwitchDevice>> getAll() async {
    if (getAllError case final lasting?) throw lasting;
    final err = getAllErrorOnce;
    if (err != null) {
      getAllErrorOnce = null;
      throw err;
    }
    return devices;
  }
  @override
  Future<void> connect(DiscoveredDevice device) async =>
      calls.add('connect:${device.alpacaDeviceNumber}');
  @override
  Future<void> reconnect() async => calls.add("reconnect");
  /// Thrown by [reconnectDevice] when set (the daemon-forgot-it 404 case).
  Object? reconnectDeviceError;

  @override
  Future<void> reconnectDevice(String deviceId) async {
    calls.add('reconnectDevice:$deviceId');
    if (reconnectDeviceError != null) throw reconnectDeviceError!;
  }

  @override
  Future<void> disconnect(String deviceId) async =>
      calls.add('disconnect:$deviceId');

  @override
  Future<void> remove(String deviceId) async => removed.add(deviceId);
  @override
  Future<void> setValue({
    required String deviceId,
    required int portId,
    required double value,
  }) async {
    calls.add('setValue:$deviceId:$portId=$value');
    if (setValueError != null) throw setValueError!;
  }

  @override
  void close() {}
}

SwitchDevice _device(
  List<SwitchPort> ports, {
  SwitchConnectionState state = SwitchConnectionState.connected,
}) => SwitchDevice(
  deviceId: 'sw-0',
  alpacaDeviceNumber: 0,
  name: 'PowerBox',
  connectionState: state,
  ports: ports,
);

/// Minimal connected camera with the given cooler state (for the fan-off
/// interlock tests).
CameraStatus _camera({required bool coolerOn}) => CameraStatus(
  deviceId: 'cam-2',
  name: 'ATR2600M',
  connectionState: EquipmentConnectionState.connected,
  capabilities: null,
  runtimeState: 'idle',
  ccdTemperature: 17.9,
  coolerPowerPct: 0,
  coolerOn: coolerOn,
  exposureProgressPct: null,
);

class _FixedCameraNotifier extends CameraStatusNotifier {
  _FixedCameraNotifier(this._status);
  final CameraStatus? _status;
  @override
  Future<CameraStatus?> build() async => _status;
}

Future<_FakeSwitchApi> _pump(
  WidgetTester tester,
  List<SwitchDevice> devices, {
  CameraStatus? camera,
  Object? setValueError,
  Locale? locale,
  bool serverUp = true,
}) async {
  final api = _FakeSwitchApi(devices, setValueError: setValueError);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        serverLinkUpProvider.overrideWith((ref) => serverUp),
        savedServerServiceProvider.overrideWithValue(
          _FakeSavedServerService(const [AraServer(hostname: 'h', port: 5555)]),
        ),
        switchApiFactoryProvider.overrideWithValue((_) => api),
        deviceDriverProvider.overrideWith((ref, type) async => null),
        // The card's Connect falls back to discovery on a 404; nothing is
        // discoverable here, so the 404 surfaces as the card's message.
        equipmentDiscoveryApiFactoryProvider.overrideWithValue(
          (_) => _NoDiscovery(),
        ),
        cameraStatusProvider.overrideWith(() => _FixedCameraNotifier(camera)),
      ],
      child: MaterialApp(
        locale: locale,
        localizationsDelegates: appLocalizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: const Scaffold(body: EquipmentSwitchPanel()),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return api;
}

void main() {
  testWidgets('the Switch page is in Brazilian Portuguese (#1751)', (tester) async {
    const pt = Locale('pt', 'BR');
    const top = ['Reconectar', 'Adicionar switch'];
    Future<_FakeSwitchApi> show(List<SwitchDevice> devices, {Object? setValueError, bool serverUp = true}) async {
      await tester.pumpWidget(const SizedBox());
      return _pump(tester, devices, setValueError: setValueError, serverUp: serverUp, locale: pt);
    }

    List<String> words() => wordsIn(tester, find.byType(EquipmentSwitchPanel));
    Future<void> tap(String tip, String says) async {
      await tester.tap(find.byTooltip(tip));
      await tester.pumpAndSettle();
      expect(find.text(says), findsOneWidget);
      ScaffoldMessenger.of(tester.element(find.byType(EquipmentSwitchPanel))).clearSnackBars();
      await tester.pumpAndSettle();
    }

    await show(const []);
    expect(find.text('Switches conectados'), findsOneWidget);
    expect(
      words(),
      containsAll([
        ...top,
        'Nenhum switch conectado',
        'Use “Adicionar switch” para encontrar e conectar uma caixa de energia ou de relés.',
      ]),
    );
    await show(const [], serverUp: false);
    expect(
      words(),
      contains('Servidor desconectado — o estado dos switches fica indisponível até a conexão voltar.'),
    );

    for (final (state, chip, note) in [
      (SwitchConnectionState.connected, 'Conectado', 'Este switch não informou nenhuma porta.'),
      (SwitchConnectionState.connecting, 'Conectando', 'As portas aparecem quando o switch se conecta.'),
      (SwitchConnectionState.error, 'Erro', 'As portas aparecem quando o switch se conecta.'),
      (SwitchConnectionState.disconnected, 'Desconectado', 'As portas aparecem quando o switch se conecta.'),
      (SwitchConnectionState.unknown, 'Desconhecido', 'As portas aparecem quando o switch se conecta.'),
    ]) {
      await show([
        SwitchDevice(deviceId: 'x', alpacaDeviceNumber: 3, name: '', connectionState: state, ports: const []),
      ]);
      expect(words(), containsAllInOrder(['Switch 3', chip, 'dispositivo nº 3', note]));
    }

    final off = await show([_device(const [], state: SwitchConnectionState.disconnected)]);
    off.reconnectDeviceError = Exception('x');
    await tap('Conectar', 'Não foi possível conectar: x');
    off.reconnectDeviceError = DioException.badResponse(
      statusCode: 404,
      requestOptions: RequestOptions(path: '/x'),
      response: Response(requestOptions: RequestOptions(path: '/x'), statusCode: 404),
    );
    await tap(
      'Conectar',
      'O servidor não conseguiu reconectar este switch — ele pode precisar de atualização; '
          'se não for isso, use Adicionar switch.',
    );
    await tap('Remover este switch', 'Remover PowerBox?');
    expect(wordsIn(tester, find.byType(AlertDialog)), [
      'Remover PowerBox?',
      'O switch sai da lista e não se conecta mais sozinho ao ligar o setup. '
          'Reconecte-o quando quiser em Adicionar switch.',
      'Cancelar',
      'Remover',
    ]);

    // The rig's answer is worded in the page's language too, without the generic lead-in.
    await show(
      [
        _device(const [SwitchPort(id: 0, name: 'Dew A', value: 0, min: 0, max: 1, canWrite: true)]),
      ],
      setValueError: DioException(
        requestOptions: RequestOptions(path: '/switch'),
        type: DioExceptionType.receiveTimeout,
      ),
    );
    expect(find.byTooltip('Desconectar'), findsOneWidget);
    await tester.tap(find.descendant(of: find.byType(Card), matching: find.byType(Switch)));
    await tester.pumpAndSettle();
    expect(
      find.text('Não foi possível ajustar Dew A: ${lookupAppLocalizations(pt).errorTooSlow}'),
      findsOneWidget,
    );
  });

  testWidgets('a connecting switch settles to connected via the poll', (
    tester,
  ) async {
    // The daemon's connect is 202 + background, so the first read shows `connecting`.
    // The panel polls while anything is connecting; once the daemon finishes, the
    // card must settle to Connected without the user re-opening the panel.
    final api = _FakeSwitchApi([
      _device(const [], state: SwitchConnectionState.connecting),
    ]);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          serverLinkUpProvider.overrideWith((ref) => true),
          savedServerServiceProvider.overrideWithValue(
            _FakeSavedServerService(const [
              AraServer(hostname: 'h', port: 5555),
            ]),
          ),
          switchApiFactoryProvider.overrideWithValue((_) => api),
          deviceDriverProvider.overrideWith((ref, type) async => null),
        ],
        child: const MaterialApp(home: Scaffold(body: EquipmentSwitchPanel())),
      ),
    );
    await tester.pump(); // build
    await tester.pump(); // resolve the initial getAll
    expect(find.text('Connecting'), findsOneWidget);

    // Daemon finished connecting in the background.
    api.devices = [_device(const [], state: SwitchConnectionState.connected)];
    await tester.pump(
      const Duration(milliseconds: 1600),
    ); // fire the settle-poll tick → refresh
    await tester.pump(); // resolve the refresh getAll
    expect(find.text('Connected'), findsOneWidget);
    expect(find.text('Connecting'), findsNothing);
  });

  testWidgets('a failed telemetry poll keeps the cards, four in a row take them away', (
    tester,
  ) async {
    // The panel re-reads every ~3 s to keep telemetry live. A single 500 or
    // timeout must not blank every card out from under a user mid-interaction.
    final api = _FakeSwitchApi([
      _device(const [
        SwitchPort(
            id: 0, name: 'DC2', value: 1, min: 0, max: 1, canWrite: true),
        SwitchPort(
            id: 1, name: 'Input Voltage', value: 12.6, min: 0, max: 30,
            canWrite: false),
      ], state: SwitchConnectionState.connected),
    ]);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          serverLinkUpProvider.overrideWith((ref) => true),
          savedServerServiceProvider.overrideWithValue(
            _FakeSavedServerService(const [
              AraServer(hostname: 'h', port: 5555),
            ]),
          ),
          switchApiFactoryProvider.overrideWithValue((_) => api),
          deviceDriverProvider.overrideWith((ref, type) async => null),
        ],
        child: const MaterialApp(home: Scaffold(body: EquipmentSwitchPanel())),
      ),
    );
    await tester.pump();
    await tester.pump();
    expect(find.text('DC2'), findsOneWidget);

    // The next telemetry poll fails.
    api.getAllErrorOnce = Exception('boom');
    await tester.pump(const Duration(milliseconds: 1600));
    await tester.pump(const Duration(milliseconds: 1600));
    await tester.pump();
    expect(api.getAllErrorOnce, isNull, reason: 'a read did fail');
    expect(find.text('DC2'), findsOneWidget, reason: 'cards must survive');

    // The device is gone for good.
    api.getAllError = Exception('boom');
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 1600));
    }
    expect(find.text('DC2'), findsNothing);
    expect(find.textContaining("Couldn't read"), findsOneWidget);
    api.getAllError = null;
    await tester.pump(const Duration(seconds: 15));
    await tester.pump();
    expect(find.text('DC2'), findsOneWidget);
  });

  testWidgets('a connected switch with no ports yet polls until they arrive', (
    tester,
  ) async {
    // The daemon flips to `connected` as soon as the Alpaca link opens, BEFORE
    // it has enumerated ports. The old poll stopped the moment nothing was
    // `connecting`, so the card stuck on "No ports reported by this switch"
    // until the user left the panel and came back.
    final api = _FakeSwitchApi([
      _device(const [], state: SwitchConnectionState.connected),
    ]);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          serverLinkUpProvider.overrideWith((ref) => true),
          savedServerServiceProvider.overrideWithValue(
            _FakeSavedServerService(const [
              AraServer(hostname: 'h', port: 5555),
            ]),
          ),
          switchApiFactoryProvider.overrideWithValue((_) => api),
          deviceDriverProvider.overrideWith((ref, type) async => null),
        ],
        child: const MaterialApp(home: Scaffold(body: EquipmentSwitchPanel())),
      ),
    );
    await tester.pump();
    await tester.pump();
    expect(find.text('No ports reported by this switch.'), findsOneWidget);

    // The daemon finishes enumerating.
    api.devices = [
      _device(const [
        SwitchPort(
          id: 0,
          name: 'DC2',
          value: 1,
          min: 0,
          max: 1,
          canWrite: true,
        ),
      ], state: SwitchConnectionState.connected),
    ];
    await tester.pump(const Duration(milliseconds: 1600));
    await tester.pump();
    expect(find.text('No ports reported by this switch.'), findsNothing);
    expect(find.text('DC2'), findsOneWidget);
  });

  testWidgets('empty list shows the empty state + Add switch', (tester) async {
    await _pump(tester, const []);
    expect(find.text('No switches connected'), findsOneWidget);
    expect(find.widgetWithText(TextButton, 'Add switch'), findsOneWidget);
  });

  testWidgets(
    'offers Reconnect when no switch is connected (post power-cycle)',
    (tester) async {
      await _pump(tester, const []);
      expect(find.widgetWithText(TextButton, 'Reconnect'), findsOneWidget);
    },
  );

  testWidgets('hides Reconnect while a switch is connected', (tester) async {
    // Guard from review: reconnectAll re-dispatches every remembered switch, so
    // it must not be offered while one is live (re-connecting a switch whose
    // remembered host differs can tear down the live connection).
    await _pump(tester, [_device(const [])]);
    expect(find.widgetWithText(TextButton, 'Reconnect'), findsNothing);
  });

  testWidgets('hides Reconnect while a switch is connecting', (tester) async {
    await _pump(tester, [
      _device(const [], state: SwitchConnectionState.connecting),
    ]);
    expect(find.widgetWithText(TextButton, 'Reconnect'), findsNothing);
  });

  testWidgets('offers Reconnect when a remembered switch is in error', (
    tester,
  ) async {
    await _pump(tester, [
      _device(const [], state: SwitchConnectionState.error),
    ]);
    expect(find.widgetWithText(TextButton, 'Reconnect'), findsOneWidget);
  });

  testWidgets('tapping Reconnect dispatches reconnect', (tester) async {
    final api = await _pump(tester, const []);
    await tester.tap(find.widgetWithText(TextButton, 'Reconnect'));
    await tester.pumpAndSettle();
    expect(api.calls, contains('reconnect'));
  });

  testWidgets('renders a connected switch with its ports', (tester) async {
    await _pump(tester, [
      _device(const [
        SwitchPort(
          id: 0,
          name: 'Dew A',
          value: 1,
          min: 0,
          max: 1,
          canWrite: true,
        ),
        SwitchPort(
          id: 1,
          name: 'PWM',
          value: 40,
          min: 0,
          max: 100,
          canWrite: true,
        ),
        SwitchPort(
          id: 2,
          name: 'Volts',
          value: 12,
          min: 0,
          max: 30,
          canWrite: false,
        ),
      ]),
    ]);
    expect(find.text('PowerBox'), findsOneWidget);
    expect(find.text('Connected'), findsOneWidget);
    expect(find.text('Dew A'), findsOneWidget); // boolean → toggle
    // Scope to the switch Card so the panel's "Auto-connect on boot" toggle
    // (a separate Switch at the top of the panel) isn't matched.
    expect(
      find.descendant(of: find.byType(Card), matching: find.byType(Switch)),
      findsOneWidget,
    );
    expect(find.text('PWM'), findsOneWidget); // value → slider
    expect(find.byType(Slider), findsOneWidget);
    expect(find.text('Volts'), findsOneWidget); // read-only → text value
  });

  testWidgets('toggling a boolean port writes its value', (tester) async {
    final api = await _pump(tester, [
      _device(const [
        SwitchPort(
          id: 0,
          name: 'Dew A',
          value: 0,
          min: 0,
          max: 1,
          canWrite: true,
        ),
      ]),
    ]);
    await tester.tap(
      find.descendant(of: find.byType(Card), matching: find.byType(Switch)),
    );
    await tester.pumpAndSettle();
    expect(api.calls, contains('setValue:sw-0:0=1.0'));
  });

  // The panel's own "Couldn't …" wording already leads the sentence, so the
  // mapper strips friendlyError's generic lead-in — and only that. A server
  // message is shown whole, em-dash and all.
  testWidgets("a write failure shows the server's own words, not a Dio dump", (
    tester,
  ) async {
    await _pump(
      tester,
      [
        _device(const [
          SwitchPort(
            id: 0,
            name: 'Dew A',
            value: 0,
            min: 0,
            max: 1,
            canWrite: true,
          ),
        ]),
      ],
      setValueError: DioException(
        requestOptions: RequestOptions(path: '/switch'),
        response: Response<Object?>(
          requestOptions: RequestOptions(path: '/switch'),
          statusCode: 409,
          data: const {'detail': "port is locked — stop the sequence first"},
        ),
        type: DioExceptionType.badResponse,
      ),
    );
    await tester.tap(
      find.descendant(of: find.byType(Card), matching: find.byType(Switch)),
    );
    await tester.pumpAndSettle();
    expect(
      find.text("Couldn't set Dew A: port is locked — stop the sequence first"),
      findsOneWidget,
    );
  });

  testWidgets('an unreachable rig drops the generic lead-in', (tester) async {
    await _pump(
      tester,
      [
        _device(const [
          SwitchPort(
            id: 0,
            name: 'Dew A',
            value: 0,
            min: 0,
            max: 1,
            canWrite: true,
          ),
        ]),
      ],
      setValueError: DioException(
        requestOptions: RequestOptions(path: '/switch'),
        type: DioExceptionType.connectionError,
      ),
    );
    await tester.tap(
      find.descendant(of: find.byType(Card), matching: find.byType(Switch)),
    );
    await tester.pumpAndSettle();
    expect(
      find.textContaining("Couldn't set Dew A: your rig didn't answer"),
      findsOneWidget,
    );
    expect(find.textContaining("Couldn't do that"), findsNothing);
  });

  // §25.5.6 / #1065 — the fan-off interlock lives in the daemon; this generic
  // panel sends the write and shows the server's refusal verbatim.
  SwitchDevice thermalSwitch({double fanValue = 1.0}) => SwitchDevice(
    deviceId: 'sw-1',
    alpacaDeviceNumber: 1,
    name: 'ToupTek Thermal Switch',
    connectionState: SwitchConnectionState.connected,
    ports: [
      SwitchPort(
        id: 0,
        name: 'Fan',
        value: fanValue,
        min: 0,
        max: 1,
        canWrite: true,
      ),
    ],
  );

  testWidgets('a Thermal-Switch fan-off is sent while cooling — the daemon '
      'owns the interlock (#1065)', (tester) async {
    final api = await _pump(tester, [
      thermalSwitch(),
    ], camera: _camera(coolerOn: true));
    await tester.tap(
      find.descendant(of: find.byType(Card), matching: find.byType(Switch)),
    );
    await tester.pumpAndSettle();
    expect(api.calls, contains('setValue:sw-1:0=0.0'));
  });

  testWidgets("the daemon's fan-off refusal (409 detail) is shown verbatim", (
    tester,
  ) async {
    final api = await _pump(
      tester,
      [thermalSwitch()],
      camera: _camera(coolerOn: true),
      setValueError: DioException(
        requestOptions: RequestOptions(path: '/switch'),
        response: Response<Object?>(
          requestOptions: RequestOptions(path: '/switch'),
          statusCode: 409,
          data: const {
            'detail': 'Turn the cooler off before stopping the fan — cooling '
                'with the fan off can damage the camera.',
          },
        ),
        type: DioExceptionType.badResponse,
      ),
    );
    await tester.tap(
      find.descendant(of: find.byType(Card), matching: find.byType(Switch)),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('damage the camera'), findsOneWidget);
    expect(api.calls, contains('setValue:sw-1:0=0.0'));
  });

  testWidgets('allows a Thermal-Switch fan-off once the cooler is off', (
    tester,
  ) async {
    final api = await _pump(tester, [
      thermalSwitch(),
    ], camera: _camera(coolerOn: false));
    await tester.tap(
      find.descendant(of: find.byType(Card), matching: find.byType(Switch)),
    );
    await tester.pumpAndSettle();
    expect(api.calls, contains('setValue:sw-1:0=0.0'));
  });

  testWidgets(
    'a writable port with degenerate bounds (min==max) shows no slider',
    (tester) async {
      await _pump(tester, [
        _device(const [
          SwitchPort(
            id: 0,
            name: 'Bad',
            value: 5,
            min: 5,
            max: 5,
            canWrite: true,
          ),
        ]),
      ]);
      // Must not crash on the Slider's min < max assert — falls back to read-only.
      expect(find.byType(Slider), findsNothing);
      expect(find.text('Bad'), findsOneWidget);
    },
  );

  testWidgets('disconnect targets the device', (tester) async {
    final api = await _pump(tester, [_device(const [])]);
    await tester.tap(find.byIcon(Icons.link_off));
    await tester.pumpAndSettle();
    expect(api.calls, contains('disconnect:sw-0'));
  });

  testWidgets('a disconnected switch shows Remove; confirm calls the API', (
    tester,
  ) async {
    final client = await _pump(tester, [
      const SwitchDevice(
        deviceId: 'dead-1',
        alpacaDeviceNumber: 1,
        name: 'ZWO Dew Heater',
        connectionState: SwitchConnectionState.disconnected,
        ports: [],
      ),
    ]);
    expect(find.byTooltip('Remove this switch'), findsOneWidget);
    await tester.tap(find.byTooltip('Remove this switch'));
    await tester.pumpAndSettle();
    expect(find.text('Remove ZWO Dew Heater?'), findsOneWidget);
    await tester.tap(find.text('Remove'));
    await tester.pumpAndSettle();
    expect(client.removed, contains('dead-1'));
  });

  testWidgets('a connected switch offers no Remove (disconnect first)', (
    tester,
  ) async {
    await _pump(tester, [
      const SwitchDevice(
        deviceId: 'live-1',
        alpacaDeviceNumber: 0,
        name: 'Hub',
        connectionState: SwitchConnectionState.connected,
        ports: [],
      ),
    ]);
    expect(find.byTooltip('Remove this switch'), findsNothing);
  });

  testWidgets('a connecting switch offers no Remove either (#1127)', (
    tester,
  ) async {
    // The server refuses removal of a Connecting switch too; the card's gate
    // matches it so a mid-connect Remove can't 409.
    await _pump(tester, [
      const SwitchDevice(
        deviceId: 'mid-1',
        alpacaDeviceNumber: 0,
        name: 'Hub',
        connectionState: SwitchConnectionState.connecting,
        ports: [],
      ),
    ]);
    expect(find.byTooltip('Remove this switch'), findsNothing);
    expect(find.byTooltip('Disconnect'), findsOneWidget);
  });

  testWidgets('a disconnected switch offers Connect, not Disconnect', (
    tester,
  ) async {
    // The bug: a card offered only Disconnect whatever its state, so a switch
    // the user disconnected had no way back on its own card.
    final api = await _pump(tester, [
      _device(const [], state: SwitchConnectionState.disconnected),
    ]);
    expect(find.byTooltip('Connect'), findsOneWidget);
    expect(find.byTooltip('Disconnect'), findsNothing);
    await tester.tap(find.byTooltip('Connect'));
    await tester.pumpAndSettle();
    expect(api.calls, contains('reconnectDevice:sw-0'));
  });

  testWidgets('an errored switch offers Connect as well', (tester) async {
    await _pump(tester, [_device(const [], state: SwitchConnectionState.error)]);
    expect(find.byTooltip('Connect'), findsOneWidget);
    expect(find.byTooltip('Disconnect'), findsNothing);
  });

  testWidgets('a connected switch offers Disconnect, not Connect', (
    tester,
  ) async {
    await _pump(tester, [_device(const [])]);
    expect(find.byTooltip('Disconnect'), findsOneWidget);
    expect(find.byTooltip('Connect'), findsNothing);
  });

  testWidgets('a connecting switch offers Disconnect (cancel), not Connect', (
    tester,
  ) async {
    await _pump(tester, [
      _device(const [], state: SwitchConnectionState.connecting),
    ]);
    expect(find.byTooltip('Disconnect'), findsOneWidget);
    expect(find.byTooltip('Connect'), findsNothing);
  });

  testWidgets('Connect answered 404 (forgotten, or an older daemon) says so', (
    tester,
  ) async {
    final api = await _pump(tester, [
      _device(const [], state: SwitchConnectionState.disconnected),
    ]);
    api.reconnectDeviceError = DioException(
      requestOptions: RequestOptions(path: '/x'),
      response: Response(
        requestOptions: RequestOptions(path: '/x'),
        statusCode: 404,
      ),
    );
    await tester.tap(find.byTooltip('Connect'));
    await tester.pumpAndSettle();
    expect(
      find.text(
        'The server could not reconnect this switch — it may need updating; '
        'otherwise use Add switch.',
      ),
      findsOneWidget,
    );
  });
}
