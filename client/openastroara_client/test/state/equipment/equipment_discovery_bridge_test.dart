import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openastroara/models/server.dart';
import 'package:openastroara/state/equipment/equipment_discovery_provider.dart';
import 'package:openastroara/state/settings/equipment_connection_state.dart';
import 'package:openastroara/state/wizard/equipment_readiness_state.dart';
import 'package:openastroara/state/wizard_state.dart';

/// The rig learns the address typed in the wizard with each search, as the
/// profile does not hold it before Save.
void main() {
  test('a search in the wizard names the typed bridge, and no other does', () async {
    final asked = <Uri>[];
    final rig = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => rig.close(force: true));
    rig.listen((r) {
      asked.add(r.uri);
      r.response
        ..headers.contentType = ContentType.json
        ..write(jsonEncode(const <Object>[]))
        ..close();
    });
    final server = AraServer(hostname: '127.0.0.1', port: rig.port);
    final c = ProviderContainer();
    addTearDown(c.dispose);
    c.listen(wizardControllerProvider, (_, _) {});

    for (final (typed, sent) in [
      (null, null),
      ('bridge.lan:6801', 'bridge.lan:6801'),
      ('http://bridge', null),
    ]) {
      c.read(wizardControllerProvider).draft.alpacaBridgeAddress = typed;
      asked.clear();
      final search = c.read(equipmentDiscoveryApiFactoryProvider)(server);
      await search.discover(EquipmentDeviceType.camera, forceRefresh: true);
      search.close();
      final facts = c.read(deviceFactsSourceFactoryProvider)(server);
      await facts.resolve(EquipmentDeviceType.camera, 'cam');
      facts.close();
      expect(asked, isNotEmpty);
      for (final uri in asked) {
        expect(uri.path, '/api/v1/equipment/discover/camera');
        expect(uri.queryParameters['bridge'], sent, reason: '$typed');
      }
      expect(asked, hasLength(greaterThanOrEqualTo(2)));
    }
  });
}
