import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openastroara/models/guide_darks.dart';
import 'package:openastroara/services/ws_event_stream.dart'
    show WsConnectionState;
import 'package:openastroara/state/guider/guide_darks_state.dart';
import 'package:openastroara/state/ws/ws_providers.dart';

import '../../support/fake_guide_darks.dart';

/// Holds one read back, with the answer it had when it was asked.
class _Slow extends FakeGuideDarks {
  Completer<void>? gate;

  @override
  Future<GuideDarks> get() async {
    final held = gate?.future;
    final answer = await super.get();
    await held;
    return answer;
  }
}

/// #2502 — the guide darks after a gap.
void main() {
  late _Slow rig;
  late StreamController<WsConnectionState> link;
  late ProviderContainer app;

  setUp(() async {
    rig = _Slow();
    link = StreamController<WsConnectionState>.broadcast();
    app = ProviderContainer(
      overrides: [
        guideDarksApiProvider.overrideWithValue(rig),
        wsConnectionStateProvider.overrideWith((ref) => link.stream),
      ],
    );
    addTearDown(app.dispose);
    addTearDown(link.close);
    app.listen(guideDarksProvider, (_, _) {});
    link.add(WsConnectionState.connected);
    await pumpEventQueue();
  });

  test('a build that began while the link was down shows when it is back', () async {
    expect(app.read(guideDarksProvider).darks.isRunning, isFalse);
    link.add(WsConnectionState.reconnecting);
    await pumpEventQueue();
    rig.state = 'building';
    link.add(WsConnectionState.connected);
    await pumpEventQueue();
    expect(app.read(guideDarksProvider).darks.isRunning, isTrue);
  });

  test('an earlier read that answers late takes no running build and its Stop away', () async {
    final gate = rig.gate = Completer();
    final early = app.read(guideDarksProvider.notifier).refresh();
    rig
      ..gate = null
      ..state = 'building';
    await app.read(guideDarksProvider.notifier).refresh();
    gate.complete();
    await early;
    expect(app.read(guideDarksProvider).darks.isRunning, isTrue);
  });
}
