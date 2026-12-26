import 'dart:io';
import 'dart:ui' show Locale;

import 'package:flutter_test/flutter_test.dart';
import 'package:openastroara/l10n/l10n.dart';
import 'package:openastroara/models/profile_draft.dart';
import 'package:openastroara/models/server.dart';
import 'package:openastroara/screens/wizard/wizard_equipment_apply.dart';

void main() {
  for (final (locale, kinds, why) in [
    (
      const Locale('en'),
      ['Camera', 'Filter wheel', 'Focuser', 'Mount', 'Rotator', 'Dome', 'Weather', 'Safety monitor', 'Flat panel', 'Switch'],
      'assigned device is no longer on the Alpaca bridge.',
    ),
    (
      const Locale('pt', 'BR'),
      ['Câmera', 'Roda de filtros', 'Focalizador', 'Montagem', 'Rotador', 'Cúpula', 'Clima', 'Monitor de segurança', 'Painel de flat', 'Switch'],
      'o dispositivo atribuído não está mais no AlpacaBridge.',
    ),
  ]) {
    test('Save names each device that left the bridge, in $locale (#1751)', () async {
      final bridge = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => bridge.close(force: true));
      bridge.listen((request) {
        request.response.headers.contentType = ContentType.json;
        request.response
          ..write('[]')
          ..close();
      });
      final notes = await applyWizardEquipment(
        AraServer(hostname: '127.0.0.1', port: bridge.port),
        EquipmentSlots()
          ..cameraDeviceId = 'gone'
          ..filterWheelDeviceId = 'gone'
          ..focuserDeviceId = 'gone'
          ..mountDeviceId = 'gone'
          ..rotatorDeviceId = 'gone'
          ..domeDeviceId = 'gone'
          ..observingConditionsDeviceId = 'gone'
          ..safetyMonitorDeviceId = 'gone'
          ..flatPanelDeviceId = 'gone'
          ..switchDeviceIds.add('gone'),
        lookupAppLocalizations(locale),
      );
      expect(notes, [for (final kind in kinds) '$kind: $why']);
    });
  }
}
