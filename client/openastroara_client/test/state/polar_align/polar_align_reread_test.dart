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
  Future<void> measureAgain() async {}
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
      'cause': 'kept_turning',
    });
    reading = hydrate();
    rig.answer(1, {'state': 'failed'});
    await reading;
    expect((live().errorReason, live().errorMessage), ('slew_aborted_externally', 'why'));
    expect((live().errorStoppedBy, live().errorStopUnconfirmed), ('pad_stop', true));
    expect(live().errorCause, 'kept_turning');

    reading = hydrate();
    rig.answer(2, {'state': 'idle'});
    await reading;
    expect((live().errorReason, live().errorMessage), (null, null), reason: 'another phase starts clean');
    expect(live().errorStopUnconfirmed, isFalse);
  });

  group('a photo being taken', () {
    const inLoop = {'state': 'adjusting', 'current_error_arcmin': 6.1};
    Map<String, Object?> lastFrame(int i) => {'frame_id': 'live-$i', 'solved': true};
    const started = {'frame_id': 'live-5', 'exposure_seconds': 2.0};

    /// Photo 4 is done and photo 5 begins.
    Future<void> shoot() async {
      await link.say(PolarAlignWsEvents.frameComplete, lastFrame(4));
      await link.say(PolarAlignWsEvents.progress, _reading(4, 6.1));
      await link.say(PolarAlignWsEvents.frameStarted, started);
    }

    test('is still being taken after a status read that knows of no newer one', () async {
      await shoot();
      final since = live().frameStartedAt;
      final reading = hydrate();
      rig.answer(0, {...inLoop, 'last_frame': lastFrame(4)});
      await reading;
      expect((live().frameStartedAt, live().frameExposureSeconds), (since, 2.0));
    });

    test('of the measurement keeps its point too', () async {
      await link.say(PolarAlignWsEvents.started, _measuring);
      await link.say(PolarAlignWsEvents.frameComplete, {'frame_id': 'seed-a-1', 'solved': true});
      await link.say(PolarAlignWsEvents.frameStarted, {'frame_id': 'seed-b-1', 'exposure_seconds': 2.0});
      final reading = hydrate();
      rig.answer(0, {
        ..._measuring,
        'last_frame_id': 'seed-a-1',
        'last_frame': {'frame_id': 'seed-a-1', 'solved': true},
      });
      await reading;
      expect((live().frameInProgress, live().measuringPoint), (true, 2));
    });

    test('is still being taken when the rig began a new measurement and has no last photo', () async {
      await link.say(PolarAlignWsEvents.frameComplete, lastFrame(4));
      await link.say(PolarAlignWsEvents.stage, {'state': 'checking', 'stage': 'verify'});
      await link.say(PolarAlignWsEvents.frameStarted, {'frame_id': 'check-1-1', 'exposure_seconds': 2.0});
      final reading = hydrate();
      rig.answer(0, {'state': 'checking', 'stage': 'verify', 'waiting_for_capture': false});
      await reading;
      expect((live().frameInProgress, live().frameExposureSeconds), (true, 2.0));
    });

    test('that this app did not see begin is known from the status until an event tells more', () async {
      var reading = hydrate();
      rig.answer(0, {...inLoop, 'waiting_for_capture': false});
      await reading;
      expect(live().waitingForCapture, isFalse);
      await link.say(PolarAlignWsEvents.frameComplete, {'frame_id': 'live-4', 'solved': false});
      expect(live().waitingForCapture, isNull);

      // One that ends while the status is read: the answer is from before.
      reading = hydrate();
      await link.say(PolarAlignWsEvents.frameComplete, {'frame_id': 'live-5', 'solved': false});
      rig.answer(1, {...inLoop, 'waiting_for_capture': false});
      await reading;
      expect(live().waitingForCapture, isNull);
    });

    test('is over when the status has a newer one, waits for a tap or is in another phase', () async {
      for (final status in [
        {...inLoop, 'last_frame': lastFrame(5)},
        {...inLoop, 'last_frame': lastFrame(4), 'waiting_for_capture': true},
        {'state': 'homing', 'last_frame': lastFrame(4)},
      ]) {
        await shoot();
        expect(live().frameInProgress, isTrue);
        final reading = hydrate();
        rig.answer(rig.reads.length - 1, status);
        await reading;
        expect(live().frameInProgress, isFalse, reason: '$status');
      }
    });

    test('is not ended by an answer from before it began', () async {
      await link.say(PolarAlignWsEvents.frameComplete, lastFrame(4));
      await link.say(PolarAlignWsEvents.progress, _reading(4, 6.1));
      final reading = hydrate();
      await link.say(PolarAlignWsEvents.frameStarted, started);
      rig.answer(0, {...inLoop, 'last_frame': lastFrame(4), 'waiting_for_capture': true});
      await reading;
      expect((live().frameInProgress, live().frameExposureSeconds), (true, 2.0));
    });

    test('that began during the very first status read counts too', () async {
      final reading = hydrate();
      await link.say(PolarAlignWsEvents.frameStarted, started);
      rig.answer(0, {...inLoop, 'last_frame': lastFrame(4)});
      await reading;
      expect((live().phase, live().frameInProgress), (PolarAlignStates.adjusting, true));
    });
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
