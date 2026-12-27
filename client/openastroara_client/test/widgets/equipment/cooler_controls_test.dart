import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openastroara/state/settings/loaded_section.dart';
import 'package:openastroara/models/camera_status.dart';
import 'package:openastroara/models/discovered_device.dart';
import 'package:openastroara/models/switch_device.dart';
import 'package:openastroara/state/settings/cooling_fan_state.dart';
import 'package:openastroara/models/equipment_device_status.dart';
import 'package:openastroara/models/server.dart';
import 'package:openastroara/services/equipment_device_api.dart';
import 'package:openastroara/services/saved_server_service.dart';
import 'package:openastroara/state/equipment/camera_state.dart';
import 'package:openastroara/state/equipment/switch_state.dart';
import 'package:openastroara/services/switch_api.dart';
import 'package:openastroara/state/saved_server_state.dart';
import 'package:openastroara/state/ws/ws_providers.dart';
import 'package:openastroara/widgets/equipment/cooler_controls.dart';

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

class _FakeSwitchClient implements SwitchClient {
  _FakeSwitchClient(this.devices);
  List<SwitchDevice> devices;
  final List<String> calls = [];
  @override
  Future<List<SwitchDevice>> getAll() async {
    calls.add('getAll');
    return devices;
  }
  @override
  Future<void> connect(DiscoveredDevice device) async {}
  @override
  Future<void> disconnect(String deviceId) async {}
  @override
  Future<void> remove(String deviceId) async {}
  @override
  Future<void> reconnect() async {}
  @override
  Future<void> reconnectDevice(String deviceId) async {}
  @override
  Future<void> setValue({
    required String deviceId,
    required int portId,
    required double value,
  }) async {
    calls.add('setValue:$deviceId:$portId:$value');
  }

  @override
  void close() {}
}

class _FixedSwitchListNotifier extends SwitchListNotifier {
  _FixedSwitchListNotifier(this._client);
  final _FakeSwitchClient _client;
  @override
  Future<List<SwitchDevice>> build() async => _client.devices;
}

/// Simulates the switch endpoint being unreachable (a transient daemon
/// hiccup) — `switchListProvider.future` then completes with an error.
class _FailingSwitchListNotifier extends SwitchListNotifier {
  @override
  Future<List<SwitchDevice>> build() async =>
      throw Exception('switch endpoint unreachable');
}

SwitchDevice _fanDevice({double value = 0.0}) => SwitchDevice(
      deviceId: 'switch-5',
      alpacaDeviceNumber: 5,
      name: 'ToupTek Thermal Switch',
      connectionState: SwitchConnectionState.connected,
      ports: [
        SwitchPort(
            id: 1, name: 'Fan', value: value, min: 0, max: 1, canWrite: true),
      ],
    );

class _FakeCameraApi implements EquipmentDeviceClient<CameraStatus> {
  @override
  Future<void> forget() async {
    calls.add('forget');
  }
  _FakeCameraApi(this.status);
  CameraStatus? status;
  final List<String> calls = [];
  @override
  Future<CameraStatus?> getStatus() async => status;
  @override
  Future<void> connect(DiscoveredDevice device) async =>
      calls.add('connect:${device.name}');
  @override
  Future<void> disconnect() async => calls.add('disconnect');
  @override
  Future<void> command(String subpath, [Map<String, dynamic>? body]) async {
    final enabled = body?['enabled'];
    final target = body?['target_temperature_c'];
    final fanSpeed = body?['fan_speed'];
    calls.add('command:$subpath:enabled=$enabled:target=$target:fan=$fanSpeed');
  }

  @override
  void close() {}
}

CameraStatus _status({
  bool canSetTemperature = true,
  bool? hasCooler,
  bool coolerOn = false,
  double? coolerSetpointC,
  bool coolerNotResponding = false,
}) =>
    CameraStatus(
      deviceId: 'cam-0',
      name: 'ATR2600M',
      connectionState: EquipmentConnectionState.connected,
      capabilities: CameraCapabilities(
        sensorWidth: 6208,
        sensorHeight: 4176,
        pixelSizeUm: 3.45,
        canSetTemperature: canSetTemperature,
        hasCooler: hasCooler ?? canSetTemperature,
        minGain: 0,
        maxGain: 400,
        minOffset: 0,
        maxOffset: 100,
        minBinX: 1,
        maxBinX: 1,
        minBinY: 1,
        maxBinY: 1,
        minExposureSec: 0.001,
        maxExposureSec: 2000,
        bayerPattern: 'RGGB',
      ),
      runtimeState: 'idle',
      ccdTemperature: 17.9,
      coolerPowerPct: 0,
      coolerOn: coolerOn,
      exposureProgressPct: null,
      coolerSetpointC: coolerSetpointC,
      coolerNotResponding: coolerNotResponding,
    );

Future<_FakeCameraApi> _pump(
  WidgetTester tester,
  CameraStatus status, {
  bool compact = false,
  _FakeSwitchClient? switchClient,
  bool switchListFails = false,
  bool fanLoaded = true,
}) async {
  final api = _FakeCameraApi(status);
  final sw = switchClient ?? _FakeSwitchClient(const []);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        serverLinkUpProvider.overrideWith((ref) => true),
        savedServerServiceProvider.overrideWithValue(
          _FakeSavedServerService(const [AraServer(hostname: 'h', port: 5555)]),
        ),
        cameraStatusApiFactoryProvider.overrideWithValue((_) => api),
        switchApiProvider.overrideWithValue(sw),
        coolingFanProvider.overrideWith(() => _FixedFan(loaded: fanLoaded)),
        switchListProvider.overrideWith(
          () => switchListFails
              ? _FailingSwitchListNotifier()
              : _FixedSwitchListNotifier(sw),
        ),
      ],
      child: MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(child: CoolerControls(compact: compact)),
        ),
      ),
    ),
  );
  // The fan row that loads the designation isn't in this harness.
  ProviderScope.containerOf(tester.element(find.byType(CoolerControls)))
      .listen(coolingFanProvider, (_, _) {});
  await tester.pumpAndSettle();
  return api;
}

void main() {
  testWidgets('renders the cooler switch, presets and custom field',
      (tester) async {
    await _pump(tester, _status(coolerOn: true, coolerSetpointC: -5));
    expect(find.text('Cooler'), findsOneWidget);
    // Presets −10 / −5 / 0 / +5.
    expect(find.text('-10'), findsOneWidget);
    expect(find.text('-5'), findsOneWidget);
    expect(find.text('0'), findsOneWidget);
    expect(find.text('+5'), findsOneWidget);
    expect(find.text('+10'), findsOneWidget);
    expect(find.text('Target temperature (°C)'), findsOneWidget);
    expect(find.text('Custom (°C)'), findsOneWidget);
  });

  testWidgets('tapping a preset turns cooling on at that target', (tester) async {
    final api = await _pump(tester, _status());
    await tester.tap(find.text('-10'));
    await tester.pumpAndSettle();
    expect(api.calls,
        contains('command:cooler:enabled=true:target=-10.0:fan=null'));
  });

  testWidgets('custom target + Set sends the entered temperature',
      (tester) async {
    final api = await _pump(tester, _status());
    await tester.enterText(find.byType(TextField), '-7.5');
    await tester.tap(find.widgetWithText(OutlinedButton, 'Set'));
    await tester.pumpAndSettle();
    expect(api.calls,
        contains('command:cooler:enabled=true:target=-7.5:fan=null'));
  });

  testWidgets('custom target takes a decimal comma, in both sizes of the card',
      (tester) async {
    for (final compact in [false, true]) {
      final api = await _pump(tester, _status(), compact: compact);
      await tester.enterText(find.byType(TextField), '-7,5');
      expect(find.text('-7,5'), findsOneWidget);
      await tester.tap(find.widgetWithText(OutlinedButton, 'Set'));
      await tester.pumpAndSettle();
      expect(api.calls,
          contains('command:cooler:enabled=true:target=-7.5:fan=null'));
      await tester.pumpWidget(const SizedBox());
    }
  });

  testWidgets(
      'compact (Imaging tab) shows only the target picker — no toggles or '
      'readouts', (tester) async {
    await _pump(
      tester,
      _status(coolerOn: true, coolerSetpointC: -5),
      compact: true,
    );
    expect(find.text('Cooling target'), findsOneWidget);
    expect(find.text('-10'), findsOneWidget);
    expect(find.text('+5'), findsOneWidget);
    expect(find.text('Custom (°C)'), findsOneWidget);
    expect(find.text('Target temperature (°C)'), findsOneWidget);
    // Only the sensor-temp readout — the other readouts and on/off toggles
    // stay in Settings → Camera.
    expect(find.text('Sensor temperature'), findsOneWidget);
    expect(find.text('17.9 °C'), findsOneWidget);
    expect(find.text('Cooler power'), findsNothing);
    expect(find.text('Cooling to'), findsNothing);
    expect(find.byType(Switch), findsNothing);
    // The presets still arm cooling at that target.
    final api = await _pump(tester, _status(), compact: true);
    await tester.tap(find.text('-10'));
    await tester.pumpAndSettle();
    expect(api.calls,
        contains('command:cooler:enabled=true:target=-10.0:fan=null'));
  });

  testWidgets('turning the cooler on never writes the fan from the client '
      '(the daemon syncs it — #1065) but re-reads the switch list so the fan '
      'row is not stale', (tester) async {
    final sw = _FakeSwitchClient([_fanDevice(value: 0.0)]);
    await _pump(tester, _status(coolerOn: false), switchClient: sw);
    final readsBefore = sw.calls.where((c) => c == 'getAll').length;
    await tester.tap(find.byType(Switch).first); // cooler switch
    await tester.pumpAndSettle();
    expect(sw.calls.where((c) => c.startsWith('setValue')), isEmpty);
    expect(sw.calls.where((c) => c == 'getAll').length,
        greaterThan(readsBefore),
        reason: 'the list is pull-on-demand; refresh after the cooler command');
  });

  testWidgets('a cooler that Ara switched on and that reads off shows on, and '
      'the switch turns it off (#2076)', (tester) async {
    // The run's pause says "switch the cooler off first".
    final api = await _pump(
        tester, _status(coolerOn: false, coolerNotResponding: true));
    expect(tester.widget<Switch>(find.byType(Switch)).value, isTrue);
    await tester.tap(find.byType(Switch));
    await tester.pumpAndSettle();
    expect(api.calls,
        contains('command:cooler:enabled=false:target=null:fan=null'));
  });

  testWidgets('a fan designation not loaded: the cooler command still goes, '
      'and the switch list is not re-read', (tester) async {
    final sw = _FakeSwitchClient([_fanDevice(value: 0.0)]);
    final api = await _pump(
      tester,
      _status(coolerOn: false),
      switchClient: sw,
      fanLoaded: false,
    );
    final readsBefore = sw.calls.where((c) => c == 'getAll').length;
    await tester.tap(find.byType(Switch).first); // cooler switch
    await tester.pumpAndSettle();
    expect(
      api.calls,
      contains('command:cooler:enabled=true:target=null:fan=null'),
    );
    expect(sw.calls.where((c) => c == 'getAll').length, readsBefore);
  });

  testWidgets(
      'uncooled camera still shows the sensor temperature + a no-cooling note',
      (tester) async {
    await _pump(tester, _status(hasCooler: false));
    expect(find.text('Sensor temperature'), findsOneWidget);
    expect(find.text('17.9 °C'), findsOneWidget);
    expect(find.text('Does not support cooling'), findsOneWidget);
    expect(find.byType(Switch), findsNothing);
  });

  testWidgets('compact (Imaging tab) collapses entirely for an uncooled camera',
      (tester) async {
    await _pump(tester, _status(hasCooler: false), compact: true);
    expect(find.text('Cooling target'), findsNothing);
    expect(find.text('Sensor temperature'), findsNothing);
    expect(find.text('Does not support cooling'), findsNothing);
    expect(find.byType(TextField), findsNothing);
  });

  testWidgets(
      'a switch-list read failure does not alarm the cooler toggle — the '
      'cooler command succeeds and the fan sync is a no-op', (tester) async {
    final api = await _pump(tester, _status(coolerOn: false),
        switchListFails: true);
    await tester.tap(find.byType(Switch).first); // cooler switch
    await tester.pumpAndSettle();
    expect(api.calls,
        contains('command:cooler:enabled=true:target=null:fan=null'));
    expect(find.textContaining("Couldn't change that"), findsNothing);
    expect(find.textContaining('could not read the switch state'), findsNothing);
  });
}

class _FixedFan extends CoolingFanNotifier {
  _FixedFan({this.loaded = true});
  final bool loaded;
  @override
  LoadedSection<CoolingFan> build() => !loaded
      ? const LoadedSection()
      : LoadedSection(
          value: const CoolingFan(deviceId: 'switch-5', portId: 1),
          source: SectionSource.rig,
        );
}
