import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openastroara/models/polar_align.dart';
import 'package:openastroara/models/server.dart';
import 'package:openastroara/services/polar_align_api.dart';
import 'package:openastroara/services/ws_event_stream.dart';
import 'package:openastroara/state/polar_align/polar_align_state.dart';
import 'package:openastroara/state/ws/ws_providers.dart';
import 'package:openastroara/widgets/companion_resume_refresh_listener.dart';

/// A rig whose status reads wait to be answered, in order.
class _Rig implements PolarAlignClient {
  final reads = <Completer<PolarAlignStatus?>>[];

  void answer(int read, Map<String, Object?> json) =>
      reads[read].complete(PolarAlignStatus.fromJson(json));

  @override
  Future<PolarAlignStatus?> getStatus() {
    reads.add(Completer());
    return reads.last.future;
  }

  @override
  Future<Uint8List?> getLiveFrame() async => null;
  @override
  Future<void> measurePrecision({int count = 3}) async {}
  @override
  Future<void> start({String? mode}) async {}
  @override
  Future<void> stop() async {}
  @override
  Future<void> complete() async {}
  @override
  Future<void> requestCapture() async {}
  @override
  void close() {}
}

/// The rig's event link: [say] sends an event, [drop] cuts the connection. The
/// app dials again at once.
class _Link {
  late StreamController<dynamic> _wire;
  var _seq = 0;

  WsSocket call(Uri url, Map<String, String> headers) {
    final wire = _wire = StreamController<dynamic>();
    return WsSocket(
      stream: wire.stream,
      send: (_) {},
      close: () async {
        if (!wire.isClosed) await wire.close();
      },
    );
  }

  Future<void> up() async {
    _wire.add('{"resumed":false}');
    await pumpEventQueue();
  }

  Future<void> say(String type, [Map<String, Object?> payload = const {}]) async {
    _wire.add(
      jsonEncode({
        'type': type,
        'ts': '2026-12-21T04:00:00Z',
        'seq': ++_seq,
        'payload': payload,
      }),
    );
    await pumpEventQueue();
  }

  Future<void> drop() async {
    await _wire.close();
    // The backoff is a zero timer.
    await Future<void>.delayed(const Duration(milliseconds: 5));
    await pumpEventQueue();
  }
}

Map<String, Object?> _reading(int iteration, double total) => {
  'iteration': iteration,
  'total_error_arcmin': total,
  'altitude_error_arcmin': total,
  'azimuth_error_arcmin': 0.0,
  'live_samples': 5,
  'steady': true,
};

const _measuring = {'state': 'seeding', 'stage': 'align'};

void main() {
  late _Rig rig;

  /// The rig the app is connected to.
  late _Rig picked;
  late _Link link;
  late ProviderContainer c;

  setUp(() async {
    rig = picked = _Rig();
    link = _Link();
    const server = AraServer(hostname: 'rig', port: 5555);
    c = ProviderContainer(
      overrides: [
        polarAlignApiProvider.overrideWith((ref) => picked),
        wsEventStreamProvider.overrideWith((ref) {
          final stream = WsEventStream(
            server,
            connect: link.call,
            backoff: const [Duration.zero],
          )..connect();
          ref.onDispose(stream.dispose);
          return stream;
        }),
      ],
    );
    addTearDown(c.dispose);
    c.listen(polarAlignLiveProvider, (_, _) {});
    await pumpEventQueue();
    await link.up();
    // What was read when the link first came up is not what these tests are about.
    for (final read in rig.reads) {
      read.complete(null);
    }
    rig.reads.clear();
    await pumpEventQueue();
  });

  PolarAlignLive live() => c.read(polarAlignLiveProvider);
  Future<PolarAlignStatus?> hydrate() =>
      c.read(polarAlignLiveProvider.notifier).hydrate();

  test('a reading that lands during the status read makes the app read again, not go back to measuring', () async {
    await link.say(PolarAlignWsEvents.started, _measuring);
    final opening = hydrate();
    await link.say(PolarAlignWsEvents.progress, _reading(0, 5));
    rig.answer(0, _measuring);
    await pumpEventQueue();
    expect(live().phase, PolarAlignStates.adjusting);
    expect(live().totalErrorArcmin, 5);
    expect(rig.reads, hasLength(2), reason: 'the late answer is not dropped, it is asked for again');
    rig.answer(1, {
      'state': 'adjusting',
      'stage': 'align',
      'current_error_arcmin': 5.0,
      'drift_check': {'error_arcmin': 2.4},
    });
    await opening;
    expect(live().totalErrorArcmin, 5);
    expect(live().driftCheck?.errorArcmin, 2.4, reason: 'only the status carries it');
  });

  test('a frame that ends during the status read does not hold the answer back', () async {
    final opening = hydrate();
    await link.say(PolarAlignWsEvents.frameStarted, {'frame_id': 'live-3'});
    await link.say(PolarAlignWsEvents.frameComplete, {'frame_id': 'live-3', 'solved': true});
    rig.answer(0, {'state': 'adjusting', 'current_error_arcmin': 7.0});
    await opening;
    expect(rig.reads, hasLength(1));
    expect(live().phase, PolarAlignStates.adjusting);
    expect(live().totalErrorArcmin, 7);
  });

  test('a status read that is overtaken every time stops after three and keeps the live reading', () async {
    final opening = hydrate();
    for (var i = 0; i < 3; i++) {
      await link.say(PolarAlignWsEvents.progress, _reading(i, 9.0 - i));
      rig.answer(i, _measuring);
      await pumpEventQueue();
    }
    await opening;
    expect(rig.reads, hasLength(3));
    expect(live().phase, PolarAlignStates.adjusting);
    expect(live().totalErrorArcmin, 7);
  });

  test('two status reads at once: the older answer, landing last, does not undo the newer', () async {
    unawaited(hydrate());
    unawaited(hydrate());
    rig.answer(1, {'state': 'adjusting', 'current_error_arcmin': 4.0});
    await pumpEventQueue();
    rig.answer(0, _measuring);
    await pumpEventQueue();
    expect(live().phase, PolarAlignStates.adjusting);
    expect(live().totalErrorArcmin, 4);
  });

  test('an answer from the rig that was picked before does not show for the new one', () async {
    unawaited(hydrate());
    picked = _Rig();
    c.invalidate(polarAlignApiProvider);
    rig.answer(0, {'state': 'adjusting', 'current_error_arcmin': 4.0});
    await pumpEventQueue();
    expect(live().totalErrorArcmin, isNull);
    picked.answer(0, {'state': 'adjusting', 'current_error_arcmin': 8.0});
    await pumpEventQueue();
    expect(live().totalErrorArcmin, 8);
  });

  test('the event link coming back reads the status again: a rig that restarted has no run', () async {
    await link.say(PolarAlignWsEvents.progress, _reading(4, 6.1));
    await link.drop();
    expect(live().totalErrorArcmin, 6.1);
    expect(rig.reads, isEmpty, reason: 'nobody answers while the link is down');
    await link.up();
    expect(rig.reads, hasLength(1));
    rig.answer(0, {'state': 'idle'});
    await pumpEventQueue();
    expect(live().phase, PolarAlignStates.idle);
    expect(live().totalErrorArcmin, isNull);
  });

  test('a status in the same phase keeps why a run failed, and its first error', () async {
    await link.say(PolarAlignWsEvents.progress, _reading(0, 90));
    await link.say(PolarAlignWsEvents.progress, _reading(1, 60));
    var reading = hydrate();
    rig.answer(0, {'state': 'adjusting', 'current_error_arcmin': 58.0});
    await reading;
    expect(live().totalErrorArcmin, 58);
    expect(live().initialErrorArcmin, 90);

    await link.say(PolarAlignWsEvents.error, {
      'reason': 'slew_aborted_externally',
      'message': 'why',
      'stopped_by': 'pad_stop',
      'stop_unconfirmed': true,
    });
    reading = hydrate();
    rig.answer(1, {'state': 'failed'});
    await reading;
    expect((live().errorReason, live().errorMessage), ('slew_aborted_externally', 'why'));
    expect((live().errorStoppedBy, live().errorStopUnconfirmed), ('pad_stop', true));

    reading = hydrate();
    rig.answer(2, {'state': 'idle'});
    await reading;
    expect((live().errorReason, live().errorMessage), (null, null), reason: 'another phase starts clean');
    expect(live().errorStopUnconfirmed, isFalse);
  });

  test('a phone back in front reads the polar align status again', () async {
    await link.say(PolarAlignWsEvents.progress, _reading(4, 6.1));
    final refresh = c.read(rigSnapshotRefreshProvider)();
    expect(rig.reads, hasLength(1));
    rig.answer(0, {'state': 'stopped'});
    await refresh;
    expect(live().phase, PolarAlignStates.stopped);
  });
}
