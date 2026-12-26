import 'dart:async';

import 'package:clock/clock.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openastroara/models/camera_status.dart';
import 'package:openastroara/models/sequence/imaging_run_body.dart';
import 'package:openastroara/models/sequence/sequence_summary.dart';
import 'package:openastroara/models/ws_event.dart';
import 'package:openastroara/services/equipment_device_api.dart';
import 'package:openastroara/services/ws_event_stream.dart';
import 'package:openastroara/state/equipment/camera_state.dart';
import 'package:openastroara/state/sequencer/sequence_list_state.dart';
import 'package:openastroara/state/simple_plan_frame_state.dart';
import 'package:openastroara/state/simple_run_state.dart';
import 'package:openastroara/state/sky_atlas/tonight_sky_state.dart'
    show clockProvider;
import 'package:openastroara/state/ws/ws_providers.dart';

// #1911: the time left of the plan's frame against a camera that takes three
// frames, read by the app's own poll: every 1.5 s in the first minute and every
// 15 s after it, in whole percents.

const _first = 20.0;
const _gap = 6.0;

/// The rig's truth, in seconds after [start]: frames of [length] with [_gap]
/// between them.
class _Rig implements EquipmentDeviceClient<CameraStatus> {
  _Rig(this.length);

  final double length;
  final DateTime start = clock.now();

  double get _now =>
      clock.now().difference(start).inMilliseconds / 1000 - _first;

  /// The frame that runs now or ran last, from 0.
  int get frame => (_now / (length + _gap)).floor();

  /// The seconds it still takes; negative in the gap after it.
  double get left => frame * (length + _gap) + length - _now;

  /// The longest time the app let go by between two reads.
  Duration wait = Duration.zero;
  DateTime? _read;
  int _reads = 0;

  @override
  Future<CameraStatus?> getStatus() {
    final now = clock.now();
    final since = now.difference(_read ?? now);
    if (since > wait) wait = since;
    _read = now;
    _reads++;
    final status = _status();
    return Future.delayed(const Duration(milliseconds: 50), () => status);
  }

  /// No two reads are the same: the sensor's temperature moves a little.
  CameraStatus _status() => CameraStatus.fromJson({
    'device_id': 'cam',
    'name': 'ASI2600MM',
    'state': 'connected',
    'runtime': left > 0
        ? {
            'state': 'exposing',
            'ccd_temperature': -10 + _reads / 100,
            'exposure_progress_pct': (100 * (1 - left / length)).floor(),
          }
        : {'state': 'downloading', 'ccd_temperature': -10 + _reads / 100},
  });

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Plan extends SimpleRunNotifier {
  _Plan(this.length);
  final double length;
  @override
  SimpleRun build() => SimpleRun(
    sequenceId: 'seq-1',
    started: true,
    targets: [
      SimpleTarget(
        name: 'M 31',
        steps: [
          FilterPlanStep(
            filterName: 'L',
            exposureSeconds: length,
            frameCount: 30,
          ),
        ],
      ),
    ],
  );
}

class _Run extends SequenceRunStateNotifier {
  _Run(this.length);
  final double length;
  SequenceRunStateInfo _at(int done) => SequenceRunStateInfo(
    sequenceId: 'seq-1',
    runId: 'r1',
    state: SequenceRunState.running,
    framesCaptured: done,
    currentInstructionDescription:
        'Exposure ${length.round()} s LIGHT — ${done + 1}/30',
  );
  @override
  Future<SequenceRunStateInfo?> build() async => _at(0);
  void saved(int frames) => state = AsyncData(_at(frames));
}

ProviderContainer _app(_Rig rig, _Run run, StreamController<WsEvent> ws) =>
    ProviderContainer(
      overrides: [
        clockProvider.overrideWithValue(() => clock.now()),
        cameraStatusApiProvider.overrideWithValue(rig),
        simpleRunProvider.overrideWith(() => _Plan(rig.length)),
        sequenceRunStateProvider.overrideWith(() => run),
        wsEventsProvider.overrideWith((ref) => ws.stream),
        wsConnectionStateProvider.overrideWith(
          (ref) => const Stream<WsConnectionState>.empty(),
        ),
      ],
    );

int _seq = 0;

/// The rig's word on a frame of [length].
WsEvent _word(String type, int frame, double length, [String kind = 'light']) =>
    WsEvent(
      type: 'camera.$type',
      ts: clock.now(),
      seq: _seq++,
      payload: {
        'frame_id': 'f$frame',
        'exposure_sec': length,
        'started_utc': clock.now().toIso8601String(),
        'kind': kind,
        'elapsed_ms': (length * 1000).round(),
        'reason': 'aborted',
        'stage': 'exposing',
      },
    );

/// Three frames of [length], looked at each half second. [hears]: the rig's
/// word on each start and end reaches the app. Gives what the line said and
/// what was true.
List<({int frame, int? said, double left})> _watch({
  required double length,
  required bool hears,
  String kind = 'light',
}) {
  final seen = <({int frame, int? said, double left})>[];
  fakeAsync((time) {
    final rig = _Rig(length);
    final run = _Run(length);
    final ws = StreamController<WsEvent>();
    final app = _app(rig, run, ws);
    app.listen(planFrameProvider, (_, _) {});
    void tell(String type, int frame) {
      if (!hears || frame < 0) return;
      ws.add(_word(type, frame, length, kind));
    }

    var wasFrame = -1, wasLeft = -1.0;
    while (rig.frame < 3) {
      final (frame, left) = (rig.frame, rig.left);
      if (frame != wasFrame) tell('exposure_started', frame);
      // Its pixels are in 2 s after its end, and it is saved 2 s later.
      if (left <= -2 && wasLeft > -2) tell('exposure_complete', frame);
      if (left <= -4 && wasLeft > -4 && frame >= 0) run.saved(frame + 1);
      (wasFrame, wasLeft) = (frame, left);
      time.flushMicrotasks();
      if (frame >= 0) {
        seen.add((
          frame: frame,
          said: app.read(planFrameProvider)?.secondsLeft,
          left: left,
        ));
      }
      time.elapse(const Duration(milliseconds: 500));
    }
    app.dispose();
    unawaited(ws.close());
    // The countdown itself asks nothing of the rig.
    if (length > 60) {
      expect(rig.wait, greaterThanOrEqualTo(const Duration(seconds: 15)));
    }
  });
  return seen;
}

void main() {
  test('a picture that is not the plan\'s frame, such as one to centre on, has no time left', () {
    final seen = _watch(length: 30, hears: true, kind: 'plate-solve');
    expect({for (final s in seen) s.said}, {null});
  });

  test('a frame that breaks off takes its time left with it, whatever the camera said before', () {
    fakeAsync((time) {
      final rig = _Rig(300);
      final ws = StreamController<WsEvent>();
      final app = _app(rig, _Run(300), ws);
      app.listen(planFrameProvider, (_, _) {});
      int? left() {
        time.flushMicrotasks();
        return app.read(planFrameProvider)?.secondsLeft;
      }

      time.elapse(const Duration(seconds: 20));
      ws.add(_word('exposure_started', 0, 300));
      expect(left(), 300);
      time.elapse(const Duration(seconds: 100));
      expect(left(), 200);
      ws.add(_word('exposure_failed', 0, 300));
      expect(left(), isNull);
      app.dispose();
      unawaited(ws.close());
    });
  });

  // In 600 s, 15 s is no whole number of percent: the camera's word is up to 6 s
  // off, each time by another part of it.
  for (final length in const [30.0, 300.0, 600.0]) {
    final frames = '${length.round()} s frames';

    test('$frames: with the camera read every 15 s the time left is right to the second', () {
      for (final s in _watch(length: length, hears: true)) {
        expect(
          s.said,
          s.left > 0 ? s.left.ceil() : null,
          reason: 'frame ${s.frame}, ${s.left} s left',
        );
      }
    });

    test('$frames: an app that did not hear them start is right to a percent, and never counts up', () {
      final seen = _watch(length: length, hears: false);
      for (final (i, s) in seen.indexed) {
        // A percent, the second begun, and the way of the answer.
        final off = length / 100 + 1.05;
        final at = 'frame ${s.frame}, ${s.left} s left';
        if (s.said == null) {
          // In the gap, or until its next look at the camera.
          expect(s.left <= 0 || length - s.left <= 15.5, isTrue, reason: at);
          continue;
        }
        expect(s.said! - s.left, inInclusiveRange(0, off), reason: at);
        final before = i == 0 ? null : seen[i - 1];
        if (before?.said != null && before!.frame == s.frame) {
          expect(s.said, lessThanOrEqualTo(before.said!), reason: at);
        }
      }
    });
  }
}
