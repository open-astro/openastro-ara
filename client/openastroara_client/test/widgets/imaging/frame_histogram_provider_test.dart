import 'dart:async';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openastroara/models/server.dart';
import 'package:openastroara/models/ws_event.dart';
import 'package:openastroara/state/saved_server_state.dart';
import 'package:openastroara/state/ws/ws_providers.dart';
import 'package:openastroara/widgets/imaging/histogram_strip.dart';

import '../../support/frame_events.dart';

// No widget test in this file: its binding would answer every request with 400.
void main() {
  test("a frame's numbers are read again on its own analysis only", () async {
    final rig = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => rig.close(force: true));
    var reads = 0;
    rig.listen((request) {
      reads++;
      request.response
        ..headers.contentType = ContentType.json
        ..write('{}')
        ..close();
    });
    final ws = StreamController<WsEvent>();
    addTearDown(ws.close);
    final container = ProviderContainer(
      overrides: [
        activeServerProvider.overrideWithValue(
          AraServer(hostname: '127.0.0.1', port: rig.port),
        ),
        wsEventsProvider.overrideWith((ref) => ws.stream),
      ],
    );
    addTearDown(container.dispose);
    final histogram = frameHistogramProvider('f1');
    container.listen(histogram, (_, _) {});
    Future<int> readsAfter(String type, Map<String, dynamic> payload) async {
      ws.add(
        WsEvent(type: type, ts: DateTime.utc(2026), seq: 1, payload: payload),
      );
      await Future<void>.delayed(Duration.zero);
      await container.read(histogram.future);
      return reads;
    }

    await container.read(histogram.future);
    expect(reads, 1);
    expect(await readsAfter('frame.analyzed', frameAnalyzed('f2')), 1);
    expect(await readsAfter('frame.complete', frameComplete('f1')), 1);
    expect(
      await readsAfter('frame.analyzed', {'frame_id': 'f1'}),
      1,
      reason: 'a malformed one is ignored',
    );
    expect(await readsAfter('frame.analyzed', frameAnalyzed('f1')), 2);
  });
}
