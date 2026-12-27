import 'package:dio/dio.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openastroara/l10n/l10n.dart';
import 'package:openastroara/l10n_delegates.dart';
import 'package:openastroara/models/discovered_device.dart';
import 'package:openastroara/models/equipment_device_status.dart';
import 'package:openastroara/models/server.dart';
import 'package:openastroara/services/equipment_discovery_api.dart';
import 'package:openastroara/state/equipment/equipment_discovery_provider.dart';
import 'package:openastroara/state/saved_server_state.dart';
import 'package:openastroara/state/settings/equipment_connection_state.dart';
import 'package:openastroara/state/ws/ws_providers.dart';
import 'package:openastroara/widgets/equipment/equipment_connection_card.dart';

/// Minimal status for the card: the shared header only needs state + name.
class _Status extends EquipmentDeviceStatus {
  _Status(this.connectionState);
  @override
  final EquipmentConnectionState connectionState;
  @override
  String get name => 'Nightcrawler';
}

class _Calls {
  final List<String> log = [];

  /// The rig refuses the connect with this.
  Object? refuseConnect;
  Future<bool> connect(DiscoveredDevice d) async {
    log.add('connect:${d.name}');
    if (refuseConnect case final Object e) throw e;
    return true;
  }

  Future<bool> disconnect() async {
    log.add('disconnect');
    return true;
  }

  Future<bool> reconnect() async {
    log.add('reconnect');
    return true;
  }

  Future<bool> forget() async {
    log.add('forget');
    return true;
  }
}

const _server = AraServer(hostname: 'h', port: 5555);

/// One device to pick in the chooser.
class _Discovery extends EquipmentDiscoveryApi {
  _Discovery(super.server);

  @override
  Future<List<DiscoveredDevice>> discover(EquipmentDeviceType type, {bool forceRefresh = false}) async => const [
    DiscoveredDevice(
      uniqueId: 'cam-1',
      name: 'Mini',
      deviceType: EquipmentDeviceType.camera,
      hostName: 'rig.example',
      ipAddress: 'rig.example',
      ipPort: 6800,
      alpacaDeviceNumber: 1,
      useHttps: false,
    ),
  ];
}

Future<_Calls> _pump(
  WidgetTester tester,
  _Status? status, {
  bool withForget = true,
  bool withReconnect = true,
  Locale? locale,
}) async {
  final calls = _Calls();
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        serverLinkUpProvider.overrideWith((ref) => true),
        activeServerProvider.overrideWithValue(_server),
        equipmentDiscoveryApiFactoryProvider.overrideWithValue(_Discovery.new),
      ],
      child: MaterialApp(
        locale: locale,
        localizationsDelegates: appLocalizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: EquipmentConnectionCard<_Status>(
            status: AsyncData<_Status?>(status),
            deviceType: EquipmentDeviceType.rotator,
            deviceTypeLabel: 'rotator',
            emptyLabel: 'No rotator connected.',
            onConnect: calls.connect,
            onDisconnect: calls.disconnect,
            onReconnect: withReconnect ? calls.reconnect : null,
            onForget: withForget ? calls.forget : null,
            onRetry: () {},
            connectedBody: (context, s) => const Text('BODY'),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return calls;
}

void main() {
  testWidgets('nothing known: empty row with Reconnect + Connect…, no Remove', (
    tester,
  ) async {
    await _pump(tester, null);
    expect(find.text('No rotator connected.'), findsOneWidget);
    expect(find.widgetWithText(TextButton, 'Reconnect'), findsOneWidget);
    expect(find.widgetWithText(TextButton, 'Connect…'), findsOneWidget);
    expect(find.byTooltip('Remove this rotator'), findsNothing);
    expect(find.byTooltip('Connect'), findsNothing);
  });

  testWidgets('connected: Disconnect only, body shown', (tester) async {
    final calls = await _pump(
      tester,
      _Status(EquipmentConnectionState.connected),
    );
    expect(find.text('Nightcrawler'), findsOneWidget);
    expect(find.text('BODY'), findsOneWidget);
    expect(find.byTooltip('Disconnect'), findsOneWidget);
    expect(find.byTooltip('Connect'), findsNothing);
    expect(find.byTooltip('Remove this rotator'), findsNothing);
    expect(find.widgetWithText(TextButton, 'Connect…'), findsNothing);
    await tester.tap(find.byTooltip('Disconnect'));
    await tester.pumpAndSettle();
    expect(calls.log, ['disconnect']);
  });

  testWidgets('connecting: Cancel connecting, no Connect/Remove', (
    tester,
  ) async {
    await _pump(tester, _Status(EquipmentConnectionState.connecting));
    expect(find.byTooltip('Cancel connecting'), findsOneWidget);
    expect(find.byIcon(Icons.close), findsOneWidget);
    expect(find.byTooltip('Connect'), findsNothing);
    expect(find.byTooltip('Remove this rotator'), findsNothing);
  });

  testWidgets('disconnected (known): name, Connect + Remove, chooser kept', (
    tester,
  ) async {
    final calls = await _pump(
      tester,
      _Status(EquipmentConnectionState.disconnected),
    );
    expect(find.text('Nightcrawler'), findsOneWidget);
    expect(find.text('Disconnected'), findsOneWidget);
    expect(find.text('Not connected.'), findsOneWidget);
    expect(find.text('No rotator connected.'), findsNothing);
    expect(find.text('BODY'), findsNothing);
    expect(find.byTooltip('Disconnect'), findsNothing);
    expect(find.widgetWithText(TextButton, 'Reconnect'), findsNothing);
    expect(find.byTooltip('Connect'), findsOneWidget);
    expect(find.byTooltip('Remove this rotator'), findsOneWidget);
    expect(find.widgetWithText(TextButton, 'Connect…'), findsOneWidget);
    await tester.tap(find.byTooltip('Connect'));
    await tester.pumpAndSettle();
    expect(calls.log, ['reconnect']);
  });

  testWidgets('error (known): Connect + Remove, body still shown', (
    tester,
  ) async {
    await _pump(tester, _Status(EquipmentConnectionState.error));
    expect(find.text('BODY'), findsOneWidget);
    expect(find.byTooltip('Disconnect'), findsNothing);
    expect(find.byTooltip('Connect'), findsOneWidget);
    expect(find.byTooltip('Remove this rotator'), findsOneWidget);
    expect(find.widgetWithText(TextButton, 'Connect…'), findsOneWidget);
  });

  testWidgets('Remove asks first; Cancel forgets nothing', (tester) async {
    final calls = await _pump(
      tester,
      _Status(EquipmentConnectionState.disconnected),
    );
    await tester.tap(find.byTooltip('Remove this rotator'));
    await tester.pumpAndSettle();
    expect(find.text('Remove Nightcrawler?'), findsOneWidget);
    await tester.tap(find.widgetWithText(TextButton, 'Cancel'));
    await tester.pumpAndSettle();
    expect(calls.log, isEmpty);
  });

  testWidgets('Remove confirmed calls onForget', (tester) async {
    final calls = await _pump(
      tester,
      _Status(EquipmentConnectionState.disconnected),
    );
    await tester.tap(find.byTooltip('Remove this rotator'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Remove'));
    await tester.pumpAndSettle();
    expect(calls.log, ['forget']);
  });

  // #1847 — the card both looks connect with; the raw 409 as the device's API passes it on.
  testWidgets("a refused connect says why in the app's language", (tester) async {
    const locale = Locale('pt', 'BR');
    final calls = await _pump(tester, null, locale: locale);
    final request = RequestOptions(path: '/camera/connect');
    calls.refuseConnect = DioException.badResponse(
      statusCode: 409,
      requestOptions: request,
      response: Response(
        requestOptions: request,
        statusCode: 409,
        data: {
          'reason': 'guide-camera-in-use',
          'title': 'The guider is using that camera',
          'detail': "The rig's English sentence.",
        },
      ),
    );
    final l = lookupAppLocalizations(locale);
    await tester.tap(find.text(l.equipmentConnect));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Mini'));
    await tester.pumpAndSettle();
    expect(calls.log, ['connect:Mini']);
    expect(
      find.text('${l.shellGearActionFailed(l.shellConnect, 'Mini')}: ${l.refusalGuideCameraInUse}'),
      findsOneWidget,
    );
  });

  testWidgets(
    'no onForget → no Remove icon; no onReconnect → no Connect icon',
    (tester) async {
      await _pump(
        tester,
        _Status(EquipmentConnectionState.disconnected),
        withForget: false,
        withReconnect: false,
      );
      expect(find.byTooltip('Remove this rotator'), findsNothing);
      expect(find.byTooltip('Connect'), findsNothing);
      expect(find.widgetWithText(TextButton, 'Connect…'), findsOneWidget);
    },
  );
}
