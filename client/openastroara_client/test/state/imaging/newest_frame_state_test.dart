import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openastroara/models/library/live_library.dart';
import 'package:openastroara/models/sequence/sequence_summary.dart';
import 'package:openastroara/models/server.dart';
import 'package:openastroara/models/ws_event.dart';
import 'package:openastroara/services/frames_api.dart';
import 'package:openastroara/services/ws_event_stream.dart'
    show WsConnectionState;
import 'package:openastroara/state/imaging/last_frame_state.dart';
import 'package:openastroara/state/imaging/newest_frame_state.dart';
import 'package:openastroara/state/saved_server_state.dart';
import 'package:openastroara/state/sequencer/run_latest_frame_state.dart';
import 'package:openastroara/state/sequencer/sequence_list_state.dart';
import 'package:openastroara/state/sky_atlas/tonight_sky_state.dart';
import 'package:openastroara/state/ws/ws_providers.dart';

import '../../support/frame_events.dart';

/// A rig whose newest frame each test sets, or holds back with [gate].
class _Frames extends Fake implements FramesApi {
  LibraryFrameItem? frame;
  Completer<void>? gate;

  @override
  Future<LibraryFrameItem?> newest() async {
    final answer = frame;
    await gate?.future;
    return answer;
  }
}

class _Run extends SequenceRunStateNotifier {
  @override
  Future<SequenceRunStateInfo?> build() async => null;
  void now(SequenceRunStateInfo? run) => state = AsyncData(run);
}

final _night = DateTime(2026, 12, 15, 23);

LibraryFrameItem _frame(String id, DateTime at) => LibraryFrameItem.fromJson({
  'id': id,
  'filter_name': 'Ha',
  'captured_utc': at.toUtc().toIso8601String(),
});

SequenceRunStateInfo _run(
  DateTime started, [
  SequenceRunState state = SequenceRunState.running,
]) => SequenceRunStateInfo(
  runId: 'r1',
  state: state,
  startedUtc: started.toUtc(),
);

/// #2502 — the frame taken last, for an app that did not hear of it.
void main() {
  late _Frames frames;
  late StreamController<WsEvent> events;
  late ProviderContainer app;

  setUp(() {
    frames = _Frames();
    events = StreamController<WsEvent>.broadcast();
    app = ProviderContainer(
      overrides: [
        activeServerProvider.overrideWithValue(
          const AraServer(hostname: 'rig.test', port: 5555),
        ),
        framesApiFactoryProvider.overrideWithValue((_) => frames),
        wsEventsProvider.overrideWith((ref) => events.stream),
        wsConnectionStateProvider.overrideWith(
          (ref) => Stream.value(WsConnectionState.connected),
        ),
        sequenceRunStateProvider.overrideWith(_Run.new),
        clockProvider.overrideWithValue(() => _night),
      ],
    );
    addTearDown(app.dispose);
    addTearDown(events.close);
  });

  Future<void> open() async {
    app
      ..listen(lastCapturedFrameIdProvider, (_, _) {})
      ..listen(runLatestFrameProvider, (_, _) {});
    await pumpEventQueue();
  }

  String? shown() => app.read(lastCapturedFrameIdProvider);
  String? ofRun() => app.read(runLatestFrameProvider)?.frameId;
  void run(SequenceRunStateInfo? run) =>
      (app.read(sequenceRunStateProvider.notifier) as _Run).now(run);

  test('a start shows the last frame of this night, and none of another', () async {
    frames.frame = _frame('last week', _night.subtract(const Duration(days: 7)));
    await open();
    expect(shown(), isNull);
    frames.frame = _frame('tonight', _night.subtract(const Duration(hours: 1)));
    await app.read(newestFrameProvider.notifier).readFromRig();
    expect(shown(), 'tonight');
    frames.frame = null;
    await app.read(newestFrameProvider.notifier).readFromRig();
    expect(shown(), 'tonight', reason: 'an older rig cannot say');
  });

  test('a frame announced during the read stands over its answer', () async {
    await open();
    frames
      ..frame = _frame('older', _night.subtract(const Duration(minutes: 5)))
      ..gate = Completer();
    final read = app.read(newestFrameProvider.notifier).readFromRig();
    events.add(
      WsEvent(
        type: 'frame.complete',
        ts: _night,
        seq: 1,
        payload: frameComplete('newer'),
      ),
    );
    await pumpEventQueue();
    frames.gate!.complete();
    await read;
    expect(shown(), 'newer');
  });

  test('the run shows the frame it took, whichever the app learns of first', () async {
    final started = _night.subtract(const Duration(hours: 1));
    frames.frame = _frame('of the run', _night.subtract(const Duration(minutes: 5)));
    await open();
    expect(ofRun(), isNull);
    run(_run(started));
    await pumpEventQueue();
    expect(ofRun(), 'of the run');
    expect(app.read(runLatestFrameProvider)?.filterName, 'Ha');

    frames.frame = _frame('the next', _night.subtract(const Duration(minutes: 1)));
    await app.read(newestFrameProvider.notifier).readFromRig();
    expect(ofRun(), 'the next');
  });

  test('the run shows no frame from before it, and an ended run gets none', () async {
    frames.frame = _frame('before', _night.subtract(const Duration(hours: 2)));
    await open();
    run(_run(_night.subtract(const Duration(hours: 1))));
    await pumpEventQueue();
    expect(ofRun(), isNull);
    run(_run(_night.subtract(const Duration(hours: 3)), SequenceRunState.completed));
    await pumpEventQueue();
    expect(ofRun(), isNull);
  });

  test('a plan that is started again shows no frame of its run before', () async {
    final first = _run(_night.subtract(const Duration(hours: 3)), SequenceRunState.completed);
    frames.frame = _frame('of the first run', _night.subtract(const Duration(hours: 1)));
    await open();
    run(first);
    // The rig tells of the new run before the app has read when it started.
    run(first.applyWsProgress(const {'run_id': 'r2', 'state': 'running'}));
    await pumpEventQueue();
    expect(ofRun(), isNull);
  });

  test('Live that opens after the answer shows the frame too', () async {
    frames.frame = _frame('tonight', _night.subtract(const Duration(hours: 1)));
    app.listen(runLatestFrameProvider, (_, _) {});
    await pumpEventQueue();
    expect(shown(), 'tonight');
  });
}
