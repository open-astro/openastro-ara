import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openastroara/models/guider_status.dart';
import 'package:openastroara/models/server.dart';
import 'package:openastroara/services/guider_api.dart';
import 'package:openastroara/services/saved_server_service.dart';
import 'package:openastroara/state/guider/guider_state.dart';
import 'package:openastroara/state/app_shell_state.dart';
import 'package:openastroara/state/saved_server_state.dart';
import 'package:openastroara/state/settings/settings_nav.dart';
import 'package:openastroara/state/ws/ws_providers.dart';
import 'package:openastroara/widgets/equipment/guider_chip.dart';
import 'package:openastroara/widgets/equipment/equipment_state_chip.dart';
import 'package:openastroara/widgets/equipment/guider_dialog.dart';
import 'package:openastroara/widgets/status_indicator.dart';
import 'package:openastroara/l10n/l10n.dart';

GuiderStatus _status(GuiderConnectionState c, GuiderRuntimeState r) => GuiderStatus(
      deviceId: 'phd2',
      name: 'OpenAstro Guider',
      connectionState: c,
      runtimeState: r,
    );

class _FakeSavedServerService implements SavedServerService {
  @override
  Future<List<AraServer>> loadAll() async => const [AraServer(hostname: 'h', port: 5555)];
  @override
  Future<void> saveAll(List<AraServer> servers) async {}
  @override
  Future<void> add(AraServer server) async {}
}

class _FakeGuiderClient implements GuiderClient {
  _FakeGuiderClient(this.status, {this.throwOnConnect = false});
  GuiderStatus? status;
  final bool throwOnConnect;
  int connectCalls = 0;
  int disconnectCalls = 0;
  @override
  Future<GuiderStatus?> getStatus() async => status;
  @override
  Future<void> connect({String host = kDefaultGuiderHost, int port = kDefaultGuiderPort}) async {
    connectCalls++;
    if (throwOnConnect) throw StateError('connect failed');
  }

  @override
  Future<void> disconnect() async => disconnectCalls++;
  @override
  Future<String?> startGuiding() async => null;
  @override
  Future<void> stopGuiding() async {}
  @override
  void close() {}
}

Widget _app(GuiderClient fake) => ProviderScope(
      overrides: [
        serverLinkUpProvider.overrideWithValue(true),
        savedServerServiceProvider.overrideWithValue(_FakeSavedServerService()),
        guiderApiFactoryProvider.overrideWithValue((_) => fake),
      ],
      child: const MaterialApp(home: Scaffold(body: GuiderConnectionSection())),
    );

final _en = lookupAppLocalizations(const Locale('en'));

void main() {
  group('guiderStatusLevel', () {
    test('null status → disconnected', () {
      expect(guiderStatusLevel(null), StatusLevel.disconnected);
    });

    test('connecting → info', () {
      expect(
        guiderStatusLevel(_status(GuiderConnectionState.connecting, GuiderRuntimeState.stopped)),
        StatusLevel.info,
      );
    });

    test('connected + guiding → active (working: blinking green, DESIGN.md status rule)', () {
      expect(
        guiderStatusLevel(_status(GuiderConnectionState.connected, GuiderRuntimeState.guiding)),
        StatusLevel.active,
      );
    });

    test('connected + star lost → busy, a warning: still searching (runtime overrides link)', () {
      expect(
        guiderStatusLevel(_status(GuiderConnectionState.connected, GuiderRuntimeState.starLost)),
        StatusLevel.busy,
      );
    });

    test('connected + calibrating/dithering/paused → changing (blue: on its way, or paused by Ara)', () {
      expect(
        guiderStatusLevel(_status(GuiderConnectionState.connected, GuiderRuntimeState.calibrating)),
        StatusLevel.changing,
      );
      expect(
        guiderStatusLevel(_status(GuiderConnectionState.connected, GuiderRuntimeState.dithering)),
        StatusLevel.changing,
      );
      expect(
        guiderStatusLevel(_status(GuiderConnectionState.connected, GuiderRuntimeState.paused)),
        StatusLevel.changing,
        reason: 'a paused guider must not read as a healthy green guide',
      );
    });

    test('connected + settling/looping/star selected → changing (#1364: the guide camera is in use)', () {
      for (final r in [GuiderRuntimeState.settling, GuiderRuntimeState.looping, GuiderRuntimeState.starSelected]) {
        expect(
          guiderStatusLevel(_status(GuiderConnectionState.connected, r)),
          StatusLevel.changing,
          reason: '$r is not a healthy idle or a steady guide',
        );
      }
    });

    test('connected + stopped → connected (idle but healthy)', () {
      expect(
        guiderStatusLevel(_status(GuiderConnectionState.connected, GuiderRuntimeState.stopped)),
        StatusLevel.connected,
      );
    });

    test('connected + unknown runtime → info (not a misleading green)', () {
      expect(
        guiderStatusLevel(_status(GuiderConnectionState.connected, GuiderRuntimeState.unknown)),
        StatusLevel.info,
      );
    });

    test('connected without its guide camera → error in every phase (#1871)', () {
      for (final r in GuiderRuntimeState.values) {
        GuiderStatus lost(GuiderConnectionState c) =>
            GuiderStatus(name: 'g', connectionState: c, runtimeState: r, guideCameraLost: 'not_connected');
        expect(guiderStatusLevel(lost(GuiderConnectionState.connected)), StatusLevel.error, reason: '$r');
        expect(guiderStatusLevel(lost(GuiderConnectionState.disconnected)), StatusLevel.disconnected, reason: 'no guider at all');
      }
    });

    test('error / unknown link → error / disconnected', () {
      expect(
        guiderStatusLevel(_status(GuiderConnectionState.error, GuiderRuntimeState.stopped)),
        StatusLevel.error,
      );
      expect(
        guiderStatusLevel(_status(GuiderConnectionState.unknown, GuiderRuntimeState.unknown)),
        StatusLevel.disconnected,
      );
    });
  });

  group('guiderChipLevel (AsyncValue)', () {
    test('loading → info, error → error, data delegates', () {
      expect(guiderChipLevel(const AsyncValue<GuiderStatus?>.loading()), StatusLevel.info);
      expect(guiderChipLevel(AsyncValue<GuiderStatus?>.error('x', StackTrace.empty)), StatusLevel.error);
      expect(
        guiderChipLevel(AsyncValue<GuiderStatus?>.data(
            _status(GuiderConnectionState.connected, GuiderRuntimeState.guiding))),
        StatusLevel.active,
      );
    });
  });

  group('labels', () {
    test('runtime labels', () {
      expect(guiderRuntimeText(_en, GuiderRuntimeState.guiding), 'Guiding');
      expect(guiderRuntimeText(_en, GuiderRuntimeState.starLost), 'Star lost');
    });
  });

  testWidgets('GuiderChip renders the Guider label (disconnected by default)', (tester) async {
    await tester.pumpWidget(const ProviderScope(
      child: MaterialApp(home: Scaffold(body: GuiderChip())),
    ));
    await tester.pump();
    expect(find.text('Guider'), findsOneWidget);
  });

  testWidgets('tapping the chip routes to the guider Settings panel (Options tab), like the other devices',
      (tester) async {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    await tester.pumpWidget(UncontrolledProviderScope(
      container: container,
      child: const MaterialApp(home: Scaffold(body: GuiderChip())),
    ));
    await tester.pump();
    await tester.tap(find.byType(GuiderChip));
    await tester.pump();
    expect(container.read(selectedSettingsPanelProvider), 'eq.guider');
    expect(container.read(selectedTabIndexProvider), kOptionsTabIndex);
    expect(find.byType(Dialog), findsNothing, reason: 'no popup any more');
  });

  testWidgets('the connection section shows "not configured" with no server', (tester) async {
    await tester.pumpWidget(ProviderScope(
      overrides: [serverLinkUpProvider.overrideWithValue(true)],
      child: const MaterialApp(home: Scaffold(body: GuiderConnectionSection())),
    ));
    await tester.pumpAndSettle();
    expect(find.text('No guider configured on this server.'), findsOneWidget);
    expect(find.byTooltip('Connect'), findsOneWidget);
    // Same card language as the mount/camera/focuser: the link-state chip.
    expect(find.byType(EquipmentStateChip), findsOneWidget);
  });

  testWidgets('tapping Connect on a disconnected guider calls the notifier', (tester) async {
    final fake = _FakeGuiderClient(
        _status(GuiderConnectionState.disconnected, GuiderRuntimeState.stopped));
    await tester.pumpWidget(_app(fake));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Connect'));
    await tester.pumpAndSettle();
    expect(fake.connectCalls, 1);
  });

  testWidgets('a failed connect shows the error message in the section', (tester) async {
    final fake = _FakeGuiderClient(
        _status(GuiderConnectionState.disconnected, GuiderRuntimeState.stopped),
        throwOnConnect: true);
    await tester.pumpWidget(_app(fake));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Connect'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Could not reach the guider'), findsOneWidget);
  });

  testWidgets('tapping Disconnect on a connected guider calls the notifier', (tester) async {
    final fake = _FakeGuiderClient(
        _status(GuiderConnectionState.connected, GuiderRuntimeState.guiding));
    await tester.pumpWidget(_app(fake));
    await tester.pumpAndSettle();
    expect(find.byTooltip('Disconnect'), findsOneWidget);
    expect(find.text('Guiding'), findsOneWidget, reason: 'the runtime state is in the card body');
    await tester.tap(find.byTooltip('Disconnect'));
    await tester.pumpAndSettle();
    expect(fake.disconnectCalls, 1);
  });
}
