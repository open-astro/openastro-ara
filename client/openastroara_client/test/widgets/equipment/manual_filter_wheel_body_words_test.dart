import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:openastroara/l10n/l10n.dart';
import 'package:openastroara/l10n_delegates.dart';
import 'package:openastroara/models/equipment_device_status.dart';
import 'package:openastroara/models/filter_wheel_status.dart';
import 'package:openastroara/state/equipment/filter_wheel_state.dart';
import 'package:openastroara/widgets/equipment/manual_filter_wheel_body.dart';

import '../../support/screen_words.dart';

/// A rig that refuses every tap.
class _Refuses extends FilterWheelNotifier {
  @override
  Future<FilterWheelStatus?> build() async => null;
  @override
  Future<bool> reportInstalled(int position) async => throw StateError('a razão');
  @override
  Future<bool> cancelManualSwap() async => throw StateError('a razão');
}

void main() {
  testWidgets('the wheel changed by hand is in Brazilian Portuguese (#1751)', (tester) async {
    Future<List<String>> show({int? current, int? pending, List<String> filters = const ['L', 'Ha']}) async {
      await tester.pumpWidget(const SizedBox());
      await tester.pumpWidget(
        ProviderScope(
          overrides: [filterWheelProvider.overrideWith(_Refuses.new)],
          child: MaterialApp(
            locale: const Locale('pt', 'BR'),
            localizationsDelegates: appLocalizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: Scaffold(
              body: SingleChildScrollView(
                child: ManualFilterWheelBody(
                  status: FilterWheelStatus(
                    deviceId: 'ara-manual-filter-wheel',
                    name: '-',
                    connectionState: EquipmentConnectionState.connected,
                    runtimeState: pending == null ? 'idle' : 'awaiting_user',
                    currentSlot: current,
                    pendingSlot: pending,
                    manual: true,
                    slots: [
                      for (final (i, name) in filters.indexed) FilterSlot(position: i, name: name, focusOffset: 0),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      return wordsIn(tester, find.byType(ManualFilterWheelBody));
    }

    Future<void> refused(Finder button, String says) async {
      await tester.tap(button);
      await tester.pumpAndSettle();
      expect(find.text(says), findsOneWidget);
      ScaffoldMessenger.of(tester.element(find.byType(ManualFilterWheelBody))).clearSnackBars();
      await tester.pumpAndSettle();
    }

    expect(await show(filters: const []), [
      'Filtro colocado',
      'Desconhecido',
      'Nenhum filtro ainda. Dê nome a eles em Filtros, abaixo.',
    ]);
    expect(await show(), [
      'Filtro colocado',
      'Desconhecido',
      'Toque no filtro que está no trem óptico agora.',
      'L',
      'Ha',
    ]);
    expect(await show(current: 0, pending: 1), [
      'Filtro colocado',
      'L',
      'Coloque o filtro Ha',
      lookupAppLocalizations(const Locale('pt', 'BR')).filterSwapDetailFrom('L', 'Ha'),
      'Ha colocado',
      'Cancelar troca',
      'Trocou à mão? Toque no filtro que está colocado agora.',
      'L',
      'Ha',
    ]);
    await refused(find.text('Ha colocado'), 'Não foi possível confirmar o filtro: a razão');
    await refused(find.text('Cancelar troca'), 'Não foi possível cancelar a troca: a razão');
    await refused(find.byKey(const ValueKey('manual-slot-1')), 'Não foi possível confirmar o filtro: a razão');
  });
}
