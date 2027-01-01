import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openastroara/models/guider_calibration_view.dart';
import 'package:openastroara/models/guider_live.dart';
import 'package:openastroara/models/server.dart';
import 'package:openastroara/services/guider_live_api.dart';
import 'package:openastroara/state/guider/guider_live_state.dart';
import 'package:openastroara/state/saved_server_state.dart';

/// Answers each read of the live view when the test says so.
class _Live implements GuiderLiveClient {
  final reads = <Completer<GuiderLive>>[];

  @override
  Future<GuiderLive> getLive() => (reads..add(Completer())).last.future;
  @override
  Future<GuiderCalibrationView> getCalibration() async => GuiderCalibrationView.disconnected;
  @override
  void close() {}
  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError('${invocation.memberName}');
}

void main() {
  test('reads that overlap count as one missed read', () async {
    final live = _Live();
    final c = ProviderContainer(
      overrides: [
        activeServerProvider.overrideWithValue(const AraServer(hostname: 'h', port: 5555)),
        guiderLiveApiFactoryProvider.overrideWithValue((_) => live),
      ],
    );
    addTearDown(c.dispose);
    c.listen(guiderLiveProvider, (_, _) {});
    await pumpEventQueue();
    live.reads.single.complete(GuiderLive.fromJson({'connected': true, 'app_state': 'Guiding'}));
    await pumpEventQueue();
    for (var i = 0; i < 4; i++) {
      unawaited(c.read(guiderLiveProvider.notifier).refresh());
    }
    for (final read in live.reads.skip(1)) {
      read.completeError(StateError('no answer'));
    }
    await pumpEventQueue();
    expect(live.reads, hasLength(5));
    expect(c.read(guiderLiveProvider).readError, isNotNull);
    expect(c.read(guiderLiveProvider).silent, isFalse);
  });
}
