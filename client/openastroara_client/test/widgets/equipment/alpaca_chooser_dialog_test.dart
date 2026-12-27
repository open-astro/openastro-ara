import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openastroara/l10n/l10n.dart';
import 'package:openastroara/l10n_delegates.dart';
import 'package:openastroara/models/discovered_device.dart';
import 'package:openastroara/models/server.dart';
import 'package:openastroara/screens/wizard/screens/screen_equipment_discovery.dart'
    show equipmentDiscoveryApiFactoryProvider;
import 'package:openastroara/services/equipment_discovery_api.dart';
import 'package:openastroara/services/saved_server_service.dart';
import 'package:openastroara/state/saved_server_state.dart';
import 'package:openastroara/state/settings/equipment_connection_state.dart'
    show EquipmentDeviceType;
import 'package:openastroara/widgets/equipment/alpaca_chooser_dialog.dart';

class _FakeSavedServerService implements SavedServerService {
  @override
  Future<List<AraServer>> loadAll() async =>
      const [AraServer(hostname: 'h', port: 5555)];
  @override
  Future<void> saveAll(List<AraServer> s) async {}
  @override
  Future<void> add(AraServer server) async {}
}

class _FakeDiscoveryApi extends EquipmentDiscoveryApi {
  _FakeDiscoveryApi(super.server);
  List<DiscoveredDevice> result = const [];

  @override
  Future<List<DiscoveredDevice>> discover(EquipmentDeviceType type,
          {bool forceRefresh = false}) async =>
      result;
}

void main() {
  testWidgets(
      'an empty discovery shows the §68.2 AlpacaBridge guidance, not a bare shrug',
      (tester) async {
    late _FakeDiscoveryApi fake;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          savedServerServiceProvider
              .overrideWithValue(_FakeSavedServerService()),
          equipmentDiscoveryApiFactoryProvider
              .overrideWithValue((server) => fake = _FakeDiscoveryApi(server)),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => showAlpacaChooserDialog(
                  context,
                  EquipmentDeviceType.mount,
                  deviceTypeLabel: 'Mount',
                ),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ),
    );
    // Resolve the saved-servers chain so the active server binds.
    final container = ProviderScope.containerOf(
      tester.element(find.text('open')),
    );
    await container.read(savedServersProvider.future);
    await tester.pumpAndSettle();

    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    expect(fake.result, isEmpty);
    expect(find.text('No devices found'), findsOneWidget);
    expect(
      find.textContaining('sudo apt install alpaca-bridge'),
      findsOneWidget,
      reason: 'the §68.2 install command must ride the post-setup empty state',
    );
    expect(
      find.textContaining('systemctl status alpaca-bridge'),
      findsOneWidget,
      reason: 'the §68.2 service diagnostic must ride it too',
    );
  });

  for (final locale in const [Locale('en'), Locale('pt', 'BR')]) {
    testWidgets('the device list fits a 360 px window with text at 2x, $locale (#1751)', (tester) async {
      tester.view.physicalSize = const Size(360, 780);
      tester.view.devicePixelRatio = 1;
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.view.reset);
      addTearDown(tester.platformDispatcher.clearAllTestValues);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            savedServerServiceProvider.overrideWithValue(_FakeSavedServerService()),
            equipmentDiscoveryApiFactoryProvider.overrideWithValue(_FakeDiscoveryApi.new),
          ],
          child: MaterialApp(
            locale: locale,
            localizationsDelegates: appLocalizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: Builder(
              builder: (context) => TextButton(
                onPressed: () => showAlpacaChooserDialog(
                  context,
                  EquipmentDeviceType.safetyMonitor,
                  deviceTypeLabel: context.l10n.shellSafetyMonitor,
                ),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('#1298 the manual filter wheel row says there is no driver',
      (tester) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          savedServerServiceProvider
              .overrideWithValue(_FakeSavedServerService()),
          equipmentDiscoveryApiFactoryProvider.overrideWithValue((server) =>
              _FakeDiscoveryApi(server)
                ..result = const [
                  DiscoveredDevice(
                    uniqueId: DiscoveredDevice.manualFilterWheelId,
                    name: 'Manual filter wheel',
                    deviceType: EquipmentDeviceType.filterWheel,
                    hostName: '',
                    ipAddress: '',
                    ipPort: 0,
                    alpacaDeviceNumber: 0,
                    useHttps: false,
                  ),
                ]),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => showAlpacaChooserDialog(
                  context,
                  EquipmentDeviceType.filterWheel,
                  deviceTypeLabel: 'filter wheel',
                ),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ),
    );
    final container = ProviderScope.containerOf(
      tester.element(find.text('open')),
    );
    await container.read(savedServersProvider.future);
    await tester.pumpAndSettle();
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    expect(find.text('Manual filter wheel'), findsOneWidget);
    expect(find.textContaining('No driver'), findsOneWidget);
    expect(find.textContaining('http://'), findsNothing,
        reason: 'no host or port to show for a device nobody dials');
  });
}
