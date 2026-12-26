import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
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

import '../../support/screen_words.dart';

const _pt = Locale('pt', 'BR');

class _Status extends EquipmentDeviceStatus {
  _Status(this.connectionState);
  @override
  final EquipmentConnectionState connectionState;
  @override
  String get name => 'Falcon';
}

/// One device to pick in the chooser.
class _Discovery extends EquipmentDiscoveryApi {
  _Discovery(super.server);

  @override
  Future<List<DiscoveredDevice>> discover(EquipmentDeviceType type, {bool forceRefresh = false}) async => const [
    DiscoveredDevice(
      uniqueId: 'rot-1',
      name: 'Falcon',
      deviceType: EquipmentDeviceType.rotator,
      hostName: 'rig.example',
      ipAddress: 'rig.example',
      ipPort: 6800,
      alpacaDeviceNumber: 1,
      useHttps: false,
    ),
  ];
}

/// What the rig answers to every tap: null does it, false drops it.
Object? _answer;

Future<bool> _act([Object? _]) async => switch (_answer) {
  null => true,
  false => false,
  final e => throw e,
};

Future<void> _show(WidgetTester tester, AsyncValue<_Status?> status, {bool serverUp = true}) async {
  await tester.pumpWidget(const SizedBox());
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        serverLinkUpProvider.overrideWith((ref) => serverUp),
        activeServerProvider.overrideWithValue(const AraServer(hostname: 'h', port: 5555)),
        equipmentDiscoveryApiFactoryProvider.overrideWithValue(_Discovery.new),
      ],
      child: MaterialApp(
        locale: _pt,
        localizationsDelegates: appLocalizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: EquipmentConnectionCard<_Status>(
            status: status,
            deviceType: EquipmentDeviceType.rotator,
            deviceTypeLabel: 'rotator',
            emptyLabel: '-',
            onConnect: _act,
            onDisconnect: _act,
            onReconnect: _act,
            onForget: _act,
            onRetry: () {},
            connectedBody: (context, s) => const SizedBox(),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

/// The dropped tap, the refused one and the one the rig knows no device or no route for.
final _slow = DioException(requestOptions: RequestOptions(path: '/x'), type: DioExceptionType.receiveTimeout);
final _notFound = DioException.badResponse(
  statusCode: 404,
  requestOptions: RequestOptions(path: '/x'),
  response: Response(requestOptions: RequestOptions(path: '/x'), statusCode: 404),
);

void main() {
  tearDown(() => _answer = null);

  testWidgets('a device card says its state in Brazilian Portuguese (#1751)', (tester) async {
    // "Connect…" is not in this list on purpose: see the note in the test below.
    Future<List<String>> card(AsyncValue<_Status?> status, {bool serverUp = true}) async {
      await _show(tester, status, serverUp: serverUp);
      return wordsIn(tester, find.byType(Card)).where((w) => w != 'Connect…').toList();
    }

    expect(await card(const AsyncData(null)), ['Desconectado', 'Reconectar']);
    expect(await card(const AsyncData(null), serverUp: false), [
      'Servidor desconectado — o estado do dispositivo fica indisponível até a conexão voltar.',
    ]);
    expect(await card(AsyncError(_slow, StackTrace.empty)), [
      'Não foi possível ler este dispositivo: Seu setup demorou demais para responder. '
          'Ele pode estar ocupado; tente de novo em instantes.',
      'Tentar de novo',
    ]);
    for (final (state, chip, tips) in [
      (EquipmentConnectionState.connecting, 'Conectando', ['Cancelar conexão']),
      (EquipmentConnectionState.error, 'Erro', ['Conectar', 'Remover este dispositivo']),
      (EquipmentConnectionState.unknown, 'Desconhecido', ['Conectar', 'Remover este dispositivo']),
    ]) {
      expect(await card(AsyncData(_Status(state))), ['Falcon', chip]);
      for (final tip in tips) {
        expect(find.byTooltip(tip), findsOneWidget);
      }
    }
    expect(
      await card(AsyncData(_Status(EquipmentConnectionState.disconnected))),
      ['Falcon', 'Desconectado', 'Não conectado.'],
    );
  });

  testWidgets('a device card says in Brazilian Portuguese what did not work (#1751)', (tester) async {
    const slow = 'Seu setup demorou demais para responder. Ele pode estar ocupado; tente de novo em instantes.';
    const busy = 'Outra conexão ou desconexão ainda está em andamento.';
    Future<void> tap(Finder button, Object answer, String says, {bool confirm = false}) async {
      _answer = answer;
      await tester.tap(button);
      await tester.pumpAndSettle();
      if (confirm) {
        await tester.tap(find.widgetWithText(FilledButton, 'Remover'));
        await tester.pumpAndSettle();
      }
      expect(find.text(says), findsOneWidget);
      ScaffoldMessenger.of(tester.element(find.byType(Card))).clearSnackBars();
      await tester.pumpAndSettle();
    }

    await _show(tester, AsyncData(_Status(EquipmentConnectionState.connecting)));
    final disconnect = find.byTooltip('Cancelar conexão');
    await tap(disconnect, false, busy);
    await tap(disconnect, _slow, 'Não foi possível desconectar: $slow');

    await _show(tester, AsyncData(_Status(EquipmentConnectionState.disconnected)));
    final reconnect = find.byTooltip('Conectar'), remove = find.byTooltip('Remover este dispositivo');
    await tap(reconnect, false, busy);
    await tap(reconnect, _slow, 'Não foi possível reconectar: $slow');
    await tap(reconnect, _notFound, 'Nenhum dispositivo anterior para reconectar — conecte um primeiro.');
    await tester.tap(remove);
    await tester.pumpAndSettle();
    expect(wordsIn(tester, find.byType(AlertDialog)), [
      'Remover Falcon?',
      'O dispositivo sai do setup e não se conecta mais sozinho ao ligar. Conecte-o de novo quando quiser.',
      'Cancelar',
      'Remover',
    ]);
    await tester.tap(find.text('Cancelar'));
    await tester.pumpAndSettle();
    await tap(remove, false, busy, confirm: true);
    await tap(remove, _slow, 'Não foi possível remover: $slow', confirm: true);
    await tap(
      remove,
      _notFound,
      'O servidor não conseguiu remover este dispositivo — ele pode precisar de atualização.',
      confirm: true,
    );

    // The button that opens the chooser is the last English word of the card.
    for (final (answer, says) in [
      (false as Object, busy),
      (_slow, 'Conectar falhou · Falcon: $slow'),
    ]) {
      _answer = answer;
      await tester.tap(find.byIcon(Icons.search));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Falcon').last);
      await tester.pumpAndSettle();
      expect(find.text(says), findsOneWidget);
      ScaffoldMessenger.of(tester.element(find.byType(Card))).clearSnackBars();
      await tester.pumpAndSettle();
    }
  });
}
