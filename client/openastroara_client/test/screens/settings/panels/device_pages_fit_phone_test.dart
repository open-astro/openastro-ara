import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:openastroara/l10n/l10n.dart';
import 'package:openastroara/l10n_delegates.dart';
import 'package:openastroara/models/equipment_device_status.dart';
import 'package:openastroara/models/server.dart';
import 'package:openastroara/models/switch_device.dart';
import 'package:openastroara/screens/settings/panels/equipment_switch_panel.dart';
import 'package:openastroara/services/switch_api.dart';
import 'package:openastroara/state/equipment/switch_state.dart';
import 'package:openastroara/state/saved_server_state.dart';
import 'package:openastroara/state/settings/equipment_connection_state.dart';
import 'package:openastroara/state/ws/ws_providers.dart';
import 'package:openastroara/widgets/equipment/equipment_connection_card.dart';

import '../../../support/real_fonts.dart';

class _Switches implements SwitchClient {
  _Switches(this.devices);
  final List<SwitchDevice> devices;
  @override
  Future<List<SwitchDevice>> getAll() async => devices;
  @override
  void close() {}
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// [page] at [width] x 800 with the letters the app draws. A row that does not fit fails the test by itself.
Future<void> _show(
  WidgetTester tester,
  Widget page, {
  required Locale locale,
  required double width,
  required double text,
  List<SwitchDevice> switches = const [],
}) async {
  tester.view
    ..devicePixelRatio = 1
    ..physicalSize = Size(width, 800);
  tester.platformDispatcher.textScaleFactorTestValue = text;
  await tester.pumpWidget(const SizedBox());
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        serverLinkUpProvider.overrideWith((ref) => true),
        activeServerProvider.overrideWithValue(const AraServer(hostname: 'h', port: 5555)),
        switchApiFactoryProvider.overrideWithValue((_) => _Switches(switches)),
      ],
      child: MaterialApp(
        locale: locale,
        localizationsDelegates: appLocalizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(body: page),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Future<bool> _done() async => true;

/// A device page as the Devices pages build it, with nothing connected yet.
Widget _emptyCard(AppLocalizations l10n) => ListView(
  padding: const EdgeInsets.all(24),
  children: [
    EquipmentConnectionCard<EquipmentDeviceStatus>(
      status: const AsyncData(null),
      deviceType: EquipmentDeviceType.safetyMonitor,
      deviceTypeLabel: l10n.equipmentTypeWord('safetyMonitor'),
      emptyLabel: l10n.equipmentNone('safetyMonitor'),
      onConnect: (_) => _done(),
      onDisconnect: _done,
      onReconnect: _done,
      onRetry: () {},
      connectedBody: (context, s) => const SizedBox(),
    ),
  ],
);

void main() {
  setUpAll(loadRealFonts);

  void reset(WidgetTester tester) {
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearAllTestValues);
  }

  for (final locale in const [Locale('pt', 'BR'), Locale('en')]) {
    for (final text in [1.0, 2.0]) {
      testWidgets('the Switch page fits a small phone, $locale, text x$text (#1751)', (tester) async {
        reset(tester);
        final l10n = lookupAppLocalizations(locale);
        await _show(tester, const EquipmentSwitchPanel(), locale: locale, width: 360, text: text);
        for (final words in [l10n.switchesTitle, l10n.shellReconnect, l10n.wizardEquipmentAddSwitch]) {
          expect(find.text(words).hitTestable(), findsOneWidget);
        }
        await _show(
          tester,
          const EquipmentSwitchPanel(),
          locale: locale,
          width: 360,
          text: text,
          switches: const [
            SwitchDevice(
              deviceId: 'x',
              alpacaDeviceNumber: 0,
              name: 'PowerBox',
              connectionState: SwitchConnectionState.disconnected,
              ports: [],
            ),
          ],
        );
        expect(find.text('PowerBox'), findsOneWidget);
      });

      testWidgets('an empty device card fits a small phone, $locale, text x$text (#1751)', (tester) async {
        reset(tester);
        final l10n = lookupAppLocalizations(locale);
        await _show(tester, _emptyCard(l10n), locale: locale, width: 360, text: text);
        for (final words in [l10n.shellReconnect, l10n.equipmentConnect, l10n.equipmentNone('safetyMonitor')]) {
          expect(find.text(words).hitTestable(), findsOneWidget);
        }
      });
    }
  }

  testWidgets('with room, the buttons of a device page stay on the line of its words', (tester) async {
    reset(tester);
    const pt = Locale('pt', 'BR');
    final l10n = lookupAppLocalizations(pt);
    double middle(String words) => tester.getCenter(find.text(words)).dy;

    await _show(tester, const EquipmentSwitchPanel(), locale: pt, width: 1000, text: 1);
    final add = find.widgetWithText(TextButton, l10n.wizardEquipmentAddSwitch);
    expect(tester.getRect(add).right, 1000 - 24);
    expect(middle(l10n.switchesTitle), closeTo(tester.getCenter(add).dy, 8));

    await _show(tester, _emptyCard(l10n), locale: pt, width: 1000, text: 1);
    final connect = find.widgetWithText(TextButton, l10n.equipmentConnect);
    expect(tester.getRect(connect).right, 1000 - 24 - 8);
    expect(middle(l10n.equipmentNone('safetyMonitor')), closeTo(tester.getCenter(connect).dy, 1));
  });
}
