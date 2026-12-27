import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:openastroara/models/server.dart';
import 'package:openastroara/services/last_rig_service.dart';
import 'package:openastroara/state/server_state.dart';

void main() {
  test('remembers the last rig name across instances; nothing or junk reads as null', () async {
    final dir = await Directory.systemTemp.createTemp('last_rig');
    addTearDown(() => dir.delete(recursive: true));
    LastRigService svc() => LastRigService(supportDir: () async => dir);
    expect(await svc().load(), isNull);
    await svc().save(const LastRig('astro.lan', uuid: 'u1'));
    expect(await svc().load(), const LastRig('astro.lan', uuid: 'u1'));
    // A file from before uuids were kept: the name alone.
    await File('${dir.path}/last_rig.json').writeAsString('{"name":"astro.lan"}');
    expect(await svc().load(), const LastRig('astro.lan'));
    await File('${dir.path}/last_rig.json').writeAsString('not json');
    expect(await svc().load(), isNull);
  });

  test('a rig saved with an id from before ids were kept still connects by itself, by its name', () async {
    final dir = await Directory.systemTemp.createTemp('last_rig');
    addTearDown(() => dir.delete(recursive: true));
    // What the app wrote when the daemon made a new id at every start.
    await File('${dir.path}/last_rig.json').writeAsString('{"name":"astro","uuid":"u-of-one-start"}');
    final last = await LastRigService(supportDir: () async => dir).load();
    const updated = AraServer(hostname: '10.0.0.5', port: 5555, mdnsName: 'astro', uuid: 'u-kept');
    expect(autoPickRig([updated], last), updated);
  });
}
