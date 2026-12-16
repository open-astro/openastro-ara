import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:openastroara/l10n/l10n.dart';
import 'package:openastroara/services/equipment_driver_api.dart';
import 'package:openastroara/widgets/equipment/device_driver_rows.dart';

Widget _app(Future<DeviceDriver?> Function() read, String device) =>
    ProviderScope(
      overrides: [
        deviceDriverProvider('camera').overrideWith((ref) => read()),
      ],
      child: MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        home: Scaffold(
          body: DeviceDriverRows(type: 'camera', device: device),
        ),
      ),
    );

void main() {
  testWidgets('a device page lists what the rig knows and leaves out the rest', (
    tester,
  ) async {
    await tester.pumpWidget(
      _app(
        () async =>
            const DeviceDriver(driverVersion: '1.2', serialNumber: 'A7'),
        'ASI2600',
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Driver'), findsOneWidget);
    expect(find.text('1.2'), findsOneWidget);
    expect(find.text('Serial number'), findsOneWidget);
    expect(find.text('A7'), findsOneWidget);
    expect(find.text('SDK'), findsNothing);
    expect(find.text('Firmware'), findsNothing);
  });

  testWidgets('another device on the page: its own versions are read', (
    tester,
  ) async {
    var version = 'old';
    Future<DeviceDriver?> read() async => DeviceDriver(driverVersion: version);
    await tester.pumpWidget(_app(read, 'ASI2600'));
    await tester.pumpAndSettle();
    version = 'new';
    await tester.pumpWidget(_app(read, 'QHY268'));
    await tester.pumpAndSettle();
    expect(find.text('new'), findsOneWidget);
    expect(find.text('old'), findsNothing);
  });
}
