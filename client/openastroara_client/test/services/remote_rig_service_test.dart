import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:openastroara/services/remote_rig_service.dart';

void main() {
  late Directory dir;
  setUp(() => dir = Directory.systemTemp.createTempSync('remote_rigs'));
  tearDown(() => dir.deleteSync(recursive: true));
  RemoteRigService service() => RemoteRigService(supportDir: () async => dir);

  test('only a full Tailscale name counts as one (#2552)', () {
    for (final h in ['rig.tail1234.ts.net', 'Rig-2.fox-owl.TS.net', 'rig.tail1234.ts.net.']) {
      expect(isTailscaleName(h), isTrue, reason: h);
    }
    for (final h in ['rig', 'rig.local', '192.0.2.5', '100.64.0.7', 'ts.net', 'tail1234.ts.net', 'rig.tail1234.ts.net.example.com']) {
      expect(isTailscaleName(h), isFalse, reason: h);
    }
  });

  test('a remembered rig is there at the next start (#2552)', () async {
    const rigs = [
      RemoteRig(host: 'rig.tail1234.ts.net', port: 5555, name: 'Backyard', uuid: 'u1'),
      RemoteRig(host: 'two.tail1234.ts.net', port: 5556, name: 'Remote'),
    ];
    expect(await service().load(), isEmpty);
    await service().save(rigs);
    expect(await service().load(), rigs);
  });

  test('a broken file, or an address that is no Tailscale name, is left out (#2552)', () async {
    final file = File('${dir.path}/remote_rigs.json');
    file.writeAsStringSync('[{"host":"192.0.2.5","port":5555,"name":"a"},{"host":"rig.tail1234.ts.net","port":5555,"name":"b"},7]');
    expect(await service().load(), const [RemoteRig(host: 'rig.tail1234.ts.net', port: 5555, name: 'b')]);
    file.writeAsStringSync('{not json');
    expect(await service().load(), isEmpty);
  });
}
