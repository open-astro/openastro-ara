import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// ADR 0028: the app talks to AlpacaBridge to find, set up and update an SBC,
/// and asks Ara Server for everything else.
void main() {
  test('only the set-up and the discovery call AlpacaBridge, and only its management routes', () {
    final callers = [
      for (final file in Directory('lib').listSync(recursive: true).whereType<File>())
        if (file.path.endsWith('.dart') && file.readAsStringSync().contains('/management/v1/'))
          file.uri.pathSegments.last,
    ];
    expect(callers.toSet(), {'box_api.dart', 'server_discovery_service.dart'});

    final box = File('lib/services/box_api.dart').readAsStringSync();
    expect(box, isNot(contains('/api/v1')), reason: 'those routes are the equipment');
  });
}
