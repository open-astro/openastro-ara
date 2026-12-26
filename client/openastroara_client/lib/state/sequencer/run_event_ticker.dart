import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../models/sequence/sequence_summary.dart';
import '../../models/tracking_calibration.dart';
import '../../models/ws_event_types.dart';
import '../ws/ws_providers.dart';
import '../tracking/tracking_probe_live_state.dart';
import 'sequence_list_state.dart';

/// §Run-redesign S11 — the run's heartbeat: a quiet reverse-chronological
/// strip of events, built ONLY from signals the client already receives
/// (sequence.* state transitions, current-instruction changes,
/// frame.complete/analyzed). Autofocus/dither appear naturally as
/// instruction transitions ("▶ Run Autofocus").
enum RunTickerKind { lifecycle, instruction, frame, attention }

class RunTickerEvent {
  final DateTime at;
  final RunTickerKind kind;
  final String label;
  const RunTickerEvent(
      {required this.at, required this.kind, required this.label});
}

class RunEventTickerNotifier extends Notifier<List<RunTickerEvent>> {
  static const int cap = 50;
  String? _runId;
  SequenceRunState? _lastState;
  String? _lastInstruction;

  void _push(RunTickerKind kind, String label) {
    state = [
      RunTickerEvent(at: DateTime.now().toUtc(), kind: kind, label: label),
      ...state.take(cap - 1),
    ];
  }

  @override
  List<RunTickerEvent> build() {
    ref.listen(sequenceRunStateProvider, (prev, next) {
      final run = next.value;
      if (run == null) return;
      // A fresh run clears the buffer — the ticker is run-scoped.
      if (run.runId != _runId) {
        _runId = run.runId;
        _lastState = null;
        _lastInstruction = null;
        state = const [];
      }
      final s = run.state;
      if (s != null && s != _lastState) {
        _lastState = s;
        final label = switch (s) {
          SequenceRunState.starting || SequenceRunState.running =>
            'Run started',
          SequenceRunState.paused => 'Paused',
          SequenceRunState.pausedAwaitingUser => 'Waiting for you',
          SequenceRunState.aborting => 'Aborting…',
          SequenceRunState.stopped => 'Stopped',
          // A step failed (a go-to refused, say): not a clean finish.
          SequenceRunState.completed =>
            run.reasonCode == 'instruction_failed'
                ? 'Run ended with errors'
                : 'Run complete',
          SequenceRunState.failed => 'Run failed',
          SequenceRunState.idle => null,
        };
        if (label != null) {
          // Resumed reads better than a second "Run started".
          final resumed = label == 'Run started' &&
              state.any((e) => e.label == 'Paused' || e.label == 'Waiting for you');
          _push(
              s == SequenceRunState.pausedAwaitingUser ||
                      label == 'Run ended with errors'
                  ? RunTickerKind.attention
                  : RunTickerKind.lifecycle,
              resumed ? 'Resumed' : label);
        }
      }
      final instruction = run.currentInstructionDescription;
      if (instruction != null &&
          instruction.isNotEmpty &&
          instruction != _lastInstruction &&
          (s?.isActive ?? false)) {
        _lastInstruction = instruction;
        _push(RunTickerKind.instruction, '▶ $instruction');
      }
    });
    ref.listen(wsEventsProvider, (prev, next) {
      final event = next.asData?.value;
      if (event == null) return;
      if (ref.read(sequenceRunStateProvider).value?.state?.isActive != true) {
        return;
      }
      // #1264 — the Tracking Probe's rungs and verdict read like the
      // autofocus lines: one entry per rung, one for the chosen ceiling.
      if (event.type == WsEventTypes.trackingProbeRungComplete) {
        final rung = TrackingProbeRung.fromJson(event.payload);
        if (rung != null) _push(RunTickerKind.instruction, describeTrackingRung(rung));
        return;
      }
      if (event.type == WsEventTypes.trackingProbeCompleted) {
        _push(
          RunTickerKind.instruction,
          describeTrackingCeiling(foldTrackingProbeEvent(null, event)!),
        );
        return;
      }
      if (event.type != WsEventTypes.frameComplete) return;
      final frame = event.payloadAs(FrameCompletePayload.fromJson);
      if (frame == null) return;
      final filter = frame.filterName ?? '';
      _push(
          RunTickerKind.frame,
          filter.isNotEmpty
              ? 'Frame captured · $filter'
              : 'Frame captured');
    });
    return const [];
  }
}

final runEventTickerProvider =
    NotifierProvider<RunEventTickerNotifier, List<RunTickerEvent>>(
        RunEventTickerNotifier.new);
