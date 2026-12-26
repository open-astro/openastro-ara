import 'dart:async';
import 'dart:convert';

import 'package:clock/clock.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openastroara/models/camera_status.dart';
import 'package:openastroara/models/sequence/imaging_run_body.dart';
import 'package:openastroara/models/sequence/sequence_summary.dart';
import 'package:openastroara/models/server.dart';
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

  /// The seconds since the app last asked.
  double get sinceRead =>
      clock.now().difference(_read ?? start).inMilliseconds / 1000;

  bool Function() reachable = () => true;

  @override
  Future<CameraStatus?> getStatus() {
    final now = clock.now();
    final since = now.difference(_read ?? now);
    if (since > wait) wait = since;
    _read = now;
    _reads++;
    final status = reachable() ? _status() : null;
    return Future.delayed(
      const Duration(milliseconds: 50),
      () => status ?? (throw StateError('no route to the rig')),
    );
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
  double length;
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
  void shortens(double to) {
    length = to;
    state = AsyncData(_at(0));
  }
}

/// The rig's end of the event link, in front of the app's own [WsEventStream]:
/// a link that comes back gets what it missed again, as the daemon does it. The
/// camera answers in 50 ms: with [slow] what was missed comes after that.
class _Link {
  _Link({this.slow = false});

  final bool slow;
  late final stream = WsEventStream(
    const AraServer(hostname: 'rig', port: 5555),
    connect: _dial,
  );
  final _log = <Map<String, Object?>>[];
  StreamController<dynamic>? _leg;
  bool _up = true;

  bool get up => stream.connectionState == WsConnectionState.connected;

  WsSocket _dial(Uri _, Map<String, String> _) {
    final leg = StreamController<dynamic>();
    if (_up) {
      _leg = leg;
    } else {
      unawaited(leg.close());
    }
    return WsSocket(
      stream: leg.stream,
      send: (m) {
        final token = (jsonDecode(m) as Map)['resume_token'];
        if (leg.isClosed || token is! String) return;
        final seen = int.tryParse(token);
        final missed = seen == null ? _log.sublist(0, 0) : _log.sublist(seen);
        leg.add(
          jsonEncode({'resumed': seen != null, 'missed_events': missed.length}),
        );
        Timer(Duration(milliseconds: slow ? 200 : 0), () {
          if (!leg.isClosed) missed.map(jsonEncode).forEach(leg.add);
        });
      },
      close: () async => unawaited(leg.close()),
    );
  }

  void drop() {
    _up = false;
    unawaited(_leg?.close());
  }

  /// The app finds it at its next try, within 10 s.
  void back() => _up = true;

  /// The rig's word on a frame of [length]. A lost link does not carry it.
  void tell(String type, int frame, double length, [String kind = 'light']) {
    _log.add({
      'type': 'camera.$type',
      'ts': clock.now().toIso8601String(),
      'seq': _log.length + 1,
      'payload': {
        'frame_id': 'f$frame',
        'exposure_sec': length,
        'started_utc': clock.now().toIso8601String(),
        'kind': kind,
        'elapsed_ms': (length * 1000).round(),
        'reason': 'aborted',
        'stage': 'exposing',
      },
    });
    if (_up) _leg?.add(jsonEncode(_log.last));
  }
}

ProviderContainer _app(_Rig rig, _Run run, _Link link) => ProviderContainer(
  overrides: [
    clockProvider.overrideWithValue(() => clock.now()),
    cameraStatusApiProvider.overrideWithValue(rig),
    simpleRunProvider.overrideWith(() => _Plan(rig.length)),
    sequenceRunStateProvider.overrideWith(() => run),
    wsEventStreamProvider.overrideWith((ref) => link.stream..connect()),
  ],
);

typedef _Seen = ({
  int frame,
  int? said,
  double left,
  bool linked,
  double sinceRead,
});

/// Three frames of [length], looked at each half second and at each change.
/// [hears]: the rig's word on each start and end reaches the app. [down]: the
/// rig is out of reach from the one second to the other, counted from the first
/// frame, and its link is [slow] at first. [late]: the app hears each start so
/// many seconds after it. [shared]: another place shows the camera too, so that
/// only its own poll reads it; alone, each change of the end reads it as well.
/// Gives what the line said and what was true.
List<_Seen> _watch({
  required double length,
  bool hears = true,
  String kind = 'light',
  (double, double)? down,
  bool slow = false,
  double late = 0,
  bool shared = false,
}) {
  final seen = <_Seen>[];
  fakeAsync((time) {
    final rig = _Rig(length);
    final run = _Run(length);
    final link = _Link(slow: slow);
    final app = _app(rig, run, link);
    if (down != null) rig.reachable = () => link.up;
    void look(PlanFrame? line) {
      if (rig.frame < 0) return;
      seen.add((
        frame: rig.frame,
        said: line?.secondsLeft,
        left: rig.left,
        linked: link.up,
        sinceRead: rig.sinceRead,
      ));
    }

    app.listen(planFrameProvider, (_, line) => look(line));
    if (shared) app.listen(cameraStatusProvider, (_, _) {});
    void tell(String type, int frame) {
      if (hears && frame >= 0) link.tell(type, frame, length, kind);
    }

    var wasLeft = 0.0, was = -1.0;
    while (rig.frame < 3) {
      final (frame, left) = (rig.frame, rig.left);
      final now = frame * (length + _gap) + length - left;
      bool past(double second) => was < second && now >= second;
      if (past(frame * (length + _gap) + late)) {
        tell('exposure_started', frame);
      }
      // Its pixels are in 2 s after its end, and it is saved 2 s later.
      if (left <= -2 && wasLeft > -2) tell('exposure_complete', frame);
      if (left <= -4 && wasLeft > -4 && frame >= 0) run.saved(frame + 1);
      if (down case (final from, final to)) {
        if (past(from)) link.drop();
        if (past(to)) link.back();
      }
      (was, wasLeft) = (now, left);
      time.flushMicrotasks();
      look(app.read(planFrameProvider));
      time.elapse(const Duration(milliseconds: 500));
    }
    app.dispose();
    unawaited(link.stream.dispose());
    // The countdown itself asks nothing of the rig.
    if (length > 60) {
      expect(rig.wait, greaterThanOrEqualTo(const Duration(seconds: 15)));
    }
  });
  return seen;
}

/// The time said in [s] is right by the camera's progress alone: never too low,
/// and too high by a percent, the second begun and the way of the answer.
void _rightToAPercent(_Seen s, double length) => expect(
  s.said! - s.left,
  inInclusiveRange(0, length / 100 + 1.05),
  reason: 'frame ${s.frame}, ${s.left} s left',
);

void main() {
  test("a picture that is not the plan's frame, such as one to centre on, has no time left", () {
    final seen = _watch(length: 30, kind: 'plate-solve');
    expect({for (final s in seen) s.said}, {null});
  });

  test('a frame that breaks off takes its time left with it, whatever the camera said before', () {
    fakeAsync((time) {
      final rig = _Rig(300);
      final run = _Run(300);
      final link = _Link();
      final app = _app(rig, run, link);
      app.listen(planFrameProvider, (_, _) {});
      int? left() {
        time.flushMicrotasks();
        return app.read(planFrameProvider)?.secondsLeft;
      }

      time.elapse(const Duration(seconds: 20));
      link.tell('exposure_started', 0, 300);
      expect(left(), 300);
      time.elapse(const Duration(seconds: 100));
      expect(left(), 200);
      link.tell('exposure_failed', 0, 300);
      expect(left(), isNull);
      // Taken again at once, and shorter: the camera last spoke of the other.
      link.tell('exposure_started', 1, 120);
      run.shortens(120);
      expect(left(), 120);
      app.dispose();
      unawaited(link.stream.dispose());
    });
  });

  // It sends the gap again, the start of the frame in hand with it.
  for (final (moment, down) in const [
    ('early in the next frame', (100.0, 350.0)),
    ('late in the next frame', (100.0, 560.0)),
    ('two frames later', (100.0, 800.0)),
  ]) {
    test('a link that comes back $moment never says too much, and soon says the time left', () {
      for (final slow in [false, true]) {
        final seen = _watch(
          length: 300,
          down: down,
          slow: slow,
          shared: true,
        );
        final lost = seen.indexWhere((s) => !s.linked);
        final back = seen[seen.indexWhere((s) => s.linked, lost)];
        final rest = seen.skip(lost).where((s) => s.linked && s.frame == back.frame);
        expect(rest.length, greaterThan(20));
        for (final s in rest) {
          if (s.said != null) {
            _rightToAPercent(s, 300);
          } else {
            // Over, or the camera has not answered yet.
            expect(s.left <= 0 || back.left - s.left < 0.5, isTrue, reason: '$s');
          }
        }
      }
    });
  }

  test('a start that is heard late is put right by the next look at the camera', () {
    const late = 12.0;
    var looks = 0;
    for (final s in _watch(length: 30, late: late, shared: true)) {
      final asked = 30 - s.left - s.sinceRead;
      if (asked <= late || s.sinceRead <= 0.05) continue;
      looks++;
      if (s.said == null) {
        expect(s.left, lessThanOrEqualTo(0), reason: '$s');
      } else {
        _rightToAPercent(s, 30);
      }
    }
    expect(looks, greaterThan(20));
  });

  // In 600 s, 15 s is no whole number of percent: the camera's word is up to 6 s
  // off, each time by another part of it.
  for (final length in const [30.0, 300.0, 600.0]) {
    final frames = '${length.round()} s frames';

    test('$frames: with the camera read every 15 s the time left is right to the second', () {
      for (final s in _watch(length: length)) {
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
        final at = 'frame ${s.frame}, ${s.left} s left';
        if (s.said == null) {
          // In the gap, or until its next look at the camera.
          expect(s.left <= 0 || length - s.left <= 15.5, isTrue, reason: at);
          continue;
        }
        _rightToAPercent(s, length);
        final before = i == 0 ? null : seen[i - 1];
        if (before?.said != null && before!.frame == s.frame) {
          expect(s.said, lessThanOrEqualTo(before.said!), reason: at);
        }
      }
    });
  }
}
