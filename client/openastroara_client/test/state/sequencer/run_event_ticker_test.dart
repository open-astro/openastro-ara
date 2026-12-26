import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openastroara/models/sequence/sequence_summary.dart';
import 'package:openastroara/models/ws_event.dart';
import 'package:openastroara/state/sequencer/run_event_ticker.dart';
import 'package:openastroara/state/sequencer/sequence_list_state.dart';
import 'package:openastroara/state/ws/ws_providers.dart';

import '../../support/frame_events.dart';

/// A run-state notifier the test can push new values through.
class _PushableRun extends SequenceRunStateNotifier {
  @override
  Future<SequenceRunStateInfo?> build() async => null;
  void push(SequenceRunStateInfo v) => state = AsyncData(v);
}

void main() {
  late StreamController<WsEvent> ws;
  late ProviderContainer container;
  late _PushableRun run;

  setUp(() async {
    ws = StreamController<WsEvent>.broadcast();
    run = _PushableRun();
    container = ProviderContainer(overrides: [
      wsEventsProvider.overrideWith((ref) => ws.stream),
      sequenceRunStateProvider.overrideWith(() => run),
    ]);
    container.listen(runEventTickerProvider, (_, _) {});
    await container.read(sequenceRunStateProvider.future);
  });

  tearDown(() async {
    container.dispose();
    await ws.close();
  });

  SequenceRunStateInfo info(SequenceRunState s,
          {String runId = 'r1', String? instruction}) =>
      SequenceRunStateInfo(
          runId: runId, state: s, currentInstructionDescription: instruction);

  test('state transitions + instruction changes land, newest first', () {
    run.push(info(SequenceRunState.running, instruction: 'Slew'));
    run.push(info(SequenceRunState.running, instruction: 'Take Exposure'));
    final events = container.read(runEventTickerProvider);
    expect(events.map((e) => e.label).toList(),
        ['▶ Take Exposure', '▶ Slew', 'Run started']);
  });

  test('pause then running reads Resumed; a new run clears the buffer', () {
    run.push(info(SequenceRunState.running));
    run.push(info(SequenceRunState.paused));
    run.push(info(SequenceRunState.running));
    expect(container.read(runEventTickerProvider).first.label, 'Resumed');

    run.push(info(SequenceRunState.running, runId: 'r2'));
    final events = container.read(runEventTickerProvider);
    expect(events, hasLength(1));
    expect(events.single.label, 'Run started');
  });

  test('#1264 tracking probe rungs and the chosen ceiling read like instruction lines', () async {
    run.push(info(SequenceRunState.running));
    ws.add(WsEvent(
        type: 'tracking_probe.rung_complete',
        ts: DateTime.now().toUtc(),
        seq: 1,
        payload: const {'exposure_seconds': 30, 'eccentricity': 0.31, 'fwhm_px': 2.4, 'stars': 100, 'usable': true, 'passed': true}));
    ws.add(WsEvent(
        type: 'tracking_probe.completed',
        ts: DateTime.now().toUtc(),
        seq: 2,
        payload: const {'ceiling_seconds': 30, 'source': 'measured', 'usable_rungs': 2, 'summary': 's'}));
    await Future<void>.delayed(Duration.zero);
    final labels = container.read(runEventTickerProvider).map((e) => e.label).toList();
    expect(labels.first, 'Unguided ceiling 30 s (measured)');
    expect(labels[1], 'Tracking probe 30 s · ecc 0.31 · FWHM 2.4 px · pass');
  });

  test('frame.complete during a run appends with its filter', () async {
    run.push(info(SequenceRunState.running));
    ws.add(WsEvent(
        type: 'frame.complete',
        ts: DateTime.now().toUtc(),
        seq: 1,
        payload: frameComplete('f1', filter: 'OIII')));
    await Future<void>.delayed(Duration.zero);
    expect(container.read(runEventTickerProvider).first.label,
        'Frame captured · OIII');
  });

  test('a frame without a filter is one line, a malformed frame.complete none', () async {
    run.push(info(SequenceRunState.running));
    WsEvent frame(Map<String, dynamic> payload) => WsEvent(
        type: 'frame.complete', ts: DateTime.now().toUtc(), seq: 1, payload: payload);
    ws.add(frame({...frameComplete('f1'), 'filter_name': 3}));
    ws.add(frame(frameComplete('f2')));
    await Future<void>.delayed(Duration.zero);
    expect(container.read(runEventTickerProvider).map((e) => e.label),
        ['Frame captured', 'Run started']);
  });

  test('a completed run with a failed step is logged as attention', () {
    run.push(info(SequenceRunState.running));
    run.push(const SequenceRunStateInfo(
        runId: 'r1',
        state: SequenceRunState.completed,
        reasonCode: 'instruction_failed',
        reasonText: 'A step failed in M51: press Home.'));
    final last = container.read(runEventTickerProvider).first;
    expect(last.label, 'Run ended with errors');
    expect(last.kind, RunTickerKind.attention);
  });

  test('ring buffer caps at 50', () {
    run.push(info(SequenceRunState.running));
    for (var i = 0; i < 80; i++) {
      run.push(info(SequenceRunState.running, instruction: 'step $i'));
    }
    expect(container.read(runEventTickerProvider).length,
        RunEventTickerNotifier.cap);
  });
}
