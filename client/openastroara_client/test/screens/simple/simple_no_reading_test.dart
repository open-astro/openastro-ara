import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:openastroara/l10n/l10n.dart';
import 'package:openastroara/screens/simple/simple_no_reading.dart';
import 'package:openastroara/state/equipment/live_reading.dart';
import 'package:openastroara/state/settings/equipment_connection_state.dart' show EquipmentDeviceType;

void main() {
  testWidgets('a window that had a line before its reading got old goes back to its place', (tester) async {
    final scroll = ScrollController();
    addTearDown(scroll.dispose);
    Future<void> show(double height, Widget line) => tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: SingleChildScrollView(
          controller: scroll,
          child: Column(children: [line, SizedBox(height: height)]),
        ),
      ),
    );
    const device = EquipmentDeviceType.mount;
    await show(2000, const SimpleNoReading(device));
    scroll.jumpTo(300);
    await show(100, const SimpleNoReading(device, old: OldReading.unread));
    expect(scroll.offset, 0);
    await show(2000, const SizedBox());
    expect(scroll.offset, 300);
  });
}
