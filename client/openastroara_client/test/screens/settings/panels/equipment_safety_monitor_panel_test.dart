import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openastroara/state/ws/ws_providers.dart';
import 'package:openastroara/models/discovered_device.dart';
import 'package:openastroara/models/equipment_device_status.dart';
import 'package:openastroara/models/safety_monitor_status.dart';
import 'package:openastroara/models/server.dart';
import 'package:openastroara/screens/settings/panels/equipment_safety_monitor_panel.dart';
import 'package:openastroara/services/equipment_driver_api.dart';
import 'package:openastroara/services/equipment_device_api.dart';
import 'package:openastroara/services/saved_server_service.dart';
import 'package:openastroara/state/equipment/safety_monitor_state.dart';
import 'package:openastroara/state/saved_server_state.dart';
import 'package:openastroara/state/profile_management_state.dart';
import 'package:openastroara/state/settings/safety_policies_state.dart';
import 'package:openastroara/widgets/settings/section_load_state.dart';

import '../../../support/fake_section_rig.dart';
import '../../../support/safety_section.dart';
import '../../../support/settings_values.dart';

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

class _FakeSafetyApi implements EquipmentDeviceClient<SafetyMonitorStatus> {
  @override
  Future<void> forget() async {
    calls.add('forget');
  }
  _FakeSafetyApi(this.status);
  SafetyMonitorStatus? status;
  final List<String> calls = [];
  int getCount = 0;

  @override
  Future<SafetyMonitorStatus?> getStatus() async {
    getCount++;
    return status;
  }
  @override
  Future<void> connect(DiscoveredDevice device) async =>
      calls.add('connect:${device.name}');
  @override
  Future<void> disconnect() async => calls.add('disconnect');
  @override
  Future<void> command(String subpath, [Map<String, dynamic>? body]) async =>
      calls.add('command:$subpath');
  @override
  void close() {}
}

SafetyMonitorStatus _status({
  EquipmentConnectionState state = EquipmentConnectionState.connected,
  bool safe = true,
}) =>
    SafetyMonitorStatus(
      deviceId: 'sm-0',
      name: 'CloudWatcher',
      connectionState: state,
      safe: safe,
      lastTransitionAt: DateTime.utc(2026, 6, 22, 4),
    );

// The settings panels are designed for the wide right-hand pane; give the test a
// generous surface so the shared SettingsSwitchRow doesn't overflow at 800px.
Future<void> _wideSurface(WidgetTester tester) async {
  await tester.binding.setSurfaceSize(const Size(1200, 900));
  addTearDown(() => tester.binding.setSurfaceSize(null));
}

Future<_FakeSafetyApi> _pump(
    WidgetTester tester, SafetyMonitorStatus? status, {FakeSafetySection? safety}) async {
  await _wideSurface(tester);
  final api = _FakeSafetyApi(status);
  await tester.pumpWidget(ProviderScope(
    overrides: [
      serverLinkUpProvider.overrideWith((ref) => true),
      savedServerServiceProvider.overrideWithValue(
          _FakeSavedServerService(const [AraServer(hostname: 'h', port: 5555)])),
      safetyMonitorApiFactoryProvider.overrideWithValue((_) => api),
      deviceDriverProvider.overrideWith((ref, type) async => null),
      if (safety != null) ...[
        // The rig's safety policies, loaded as in the app (ADR 0015).
        profileApiProvider.overrideWithValue(FakeSectionRig({}).api()),
        safetyPoliciesProvider.overrideWith(() => safety),
      ],
    ],
    child: const MaterialApp(home: Scaffold(body: EquipmentSafetyMonitorPanel())),
  ));
  await tester.pumpAndSettle();
  return api;
}

void main() {
  testWidgets('a connected + safe monitor shows Safe and the Connected chip',
      (tester) async {
    await _pump(tester, _status(safe: true));
    expect(find.text('CloudWatcher'), findsOneWidget);
    expect(find.text('Connected'), findsOneWidget);
    expect(find.text('Safe'), findsOneWidget);
    expect(find.text('Unsafe'), findsNothing);
  });

  testWidgets('a connected + unsafe monitor shows Unsafe', (tester) async {
    await _pump(tester, _status(safe: false));
    expect(find.text('Unsafe'), findsOneWidget);
    expect(find.text('Safe'), findsNothing);
  });

  testWidgets('an error state shows a distinct message, not "Reading…"',
      (tester) async {
    await _pump(
        tester, _status(state: EquipmentConnectionState.error, safe: false));
    expect(find.text('Error'), findsOneWidget); // the chip
    expect(find.text('Sensor read failed — check the device.'), findsOneWidget);
    expect(find.text('Reading…'), findsNothing);
    expect(find.text('Safe'), findsNothing);
  });

  testWidgets('no device connected shows the empty state + Connect…',
      (tester) async {
    await _pump(tester, null);
    expect(find.text('No safety monitor connected.'), findsOneWidget);
    expect(find.widgetWithText(TextButton, 'Connect…'), findsOneWidget);
  });

  testWidgets('a disconnected (non-null) monitor keeps its card with Connect + Remove',
      (tester) async {
    // The daemon keeps the device after a disconnect and reports
    // state=disconnected (non-null, not a 404). The shared card keeps the device
    // (name + Connect + Remove + the chooser), not the connected layout.
    await _pump(tester, _status(state: EquipmentConnectionState.disconnected));
    expect(find.text('CloudWatcher'), findsOneWidget);
    expect(find.text('Not connected.'), findsOneWidget);
    expect(find.byTooltip('Connect'), findsOneWidget);
    expect(find.byTooltip('Remove this safety monitor'), findsOneWidget);
    expect(find.widgetWithText(TextButton, 'Connect…'), findsOneWidget);
    expect(find.byIcon(Icons.link_off), findsNothing);
  });

  testWidgets('a connecting monitor settles to connected via the poll',
      (tester) async {
    // The daemon's connect is 202 + background, so the first read shows
    // `connecting`. The generic engine polls while connecting; once the daemon
    // finishes, the card must settle to Connected/Safe without re-opening.
    await _wideSurface(tester);
    final api = _FakeSafetyApi(
        _status(state: EquipmentConnectionState.connecting, safe: false));
    await tester.pumpWidget(ProviderScope(
      overrides: [
        serverLinkUpProvider.overrideWith((ref) => true),
        savedServerServiceProvider.overrideWithValue(
            _FakeSavedServerService(const [AraServer(hostname: 'h', port: 5555)])),
        safetyMonitorApiFactoryProvider.overrideWithValue((_) => api),
        deviceDriverProvider.overrideWith((ref, type) async => null),
      ],
      child:
          const MaterialApp(home: Scaffold(body: EquipmentSafetyMonitorPanel())),
    ));
    await tester.pump(); // build
    await tester.pump(); // resolve the initial getStatus
    expect(find.text('Connecting'), findsOneWidget);

    // Daemon finished connecting in the background.
    api.status = _status(state: EquipmentConnectionState.connected, safe: true);
    await tester.pump(const Duration(milliseconds: 1600)); // settle tick → refresh
    await tester.pump(); // resolve the refresh getStatus
    expect(find.text('Connected'), findsOneWidget);
    expect(find.text('Safe'), findsOneWidget);
    expect(find.text('Connecting'), findsNothing);
  });

  testWidgets('a device wedged in connecting stops polling at the cap',
      (tester) async {
    // A device stuck in `connecting` (e.g. network dropped after the 202) must
    // not poll forever — the settle-poll is capped at maxSettlePolls ticks.
    await _wideSurface(tester);
    final api = _FakeSafetyApi(
        _status(state: EquipmentConnectionState.connecting, safe: false));
    await tester.pumpWidget(ProviderScope(
      overrides: [
        serverLinkUpProvider.overrideWith((ref) => true),
        savedServerServiceProvider.overrideWithValue(
            _FakeSavedServerService(const [AraServer(hostname: 'h', port: 5555)])),
        safetyMonitorApiFactoryProvider.overrideWithValue((_) => api),
        deviceDriverProvider.overrideWith((ref, type) async => null),
      ],
      child:
          const MaterialApp(home: Scaffold(body: EquipmentSafetyMonitorPanel())),
    ));
    await tester.pump(); // build
    await tester.pump(); // resolve the initial getStatus (getCount == 1)

    // Pump well past the cap; the device never settles in the fake.
    for (var i = 0; i < 60; i++) {
      await tester.pump(const Duration(milliseconds: 1600));
      await tester.pump();
    }
    // Initial read + at most maxSettlePolls (40) poll reads — NOT one per pump.
    expect(api.getCount, lessThanOrEqualTo(42));
    expect(find.text('Connecting'), findsOneWidget);
  });

  testWidgets('a connected monitor keeps polling so its reading stays live',
      (tester) async {
    // is_safe transitions autonomously on the device — the panel must pick up a
    // safe→unsafe flip via the background liveness poll without any user action.
    await _wideSurface(tester);
    final api = _FakeSafetyApi(_status(safe: true));
    await tester.pumpWidget(ProviderScope(
      overrides: [
        serverLinkUpProvider.overrideWith((ref) => true),
        savedServerServiceProvider.overrideWithValue(
            _FakeSavedServerService(const [AraServer(hostname: 'h', port: 5555)])),
        safetyMonitorApiFactoryProvider.overrideWithValue((_) => api),
        deviceDriverProvider.overrideWith((ref, type) async => null),
      ],
      child:
          const MaterialApp(home: Scaffold(body: EquipmentSafetyMonitorPanel())),
    ));
    await tester.pump(); // build
    await tester.pump(); // resolve the initial getStatus
    expect(find.text('Safe'), findsOneWidget);
    final initial = api.getCount;

    // Daemon flips to unsafe in the background.
    api.status = _status(safe: false);
    await tester.pump(const Duration(seconds: 16)); // > livePollInterval → live tick
    await tester.pump(); // resolve the refresh
    expect(api.getCount, greaterThan(initial));
    expect(find.text('Unsafe'), findsOneWidget);
    expect(find.text('Safe'), findsNothing);
  });

  testWidgets('disconnect targets the device', (tester) async {
    final api = await _pump(tester, _status());
    await tester.tap(find.byIcon(Icons.link_off));
    await tester.pumpAndSettle();
    expect(api.calls, contains('disconnect'));
  });

  testWidgets('the safety monitor behavior rows wait for the safety policies from the rig: Not loaded with Retry, and Retry loads them (ADR 0015)',
      (tester) async {
    final safety = FakeSafetySection(initial: null); // the rig does not answer the read
    await _pump(tester, null, safety: safety);
    final notLoaded = find.byType(SectionNotLoadedRows);
    expect(find.descendant(of: notLoaded, matching: find.textContaining('Not loaded')), findsOneWidget);
    expect(find.text('Resume delay (min)'), findsNothing, reason: 'no default shows');
    safety.initial = const TestSafetyPolicies(resumeDelayMin: 23);
    await tester.tap(find.descendant(of: notLoaded, matching: find.byKey(const Key('section-retry'))));
    await tester.pumpAndSettle();
    expect(notLoaded, findsNothing);
    expect(find.text('Resume delay (min)'), findsOneWidget, reason: 'Retry loads it');
    expect(find.text('23'), findsOneWidget, reason: "the rig's value");
    expect(safety.puts, isEmpty, reason: 'read only');
  });
}
