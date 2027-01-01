import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../imaging/newest_frame_state.dart';
import 'sequence_list_state.dart';

/// §Run-redesign S10 — the newest frame captured during the ACTIVE run.
class RunLatestFrame {
  final String frameId;
  final String? filterName;
  final DateTime at;
  const RunLatestFrame(
      {required this.frameId, this.filterName, required this.at});
}

/// Follows [newestFrameProvider] — lower latency and simpler than deriving from
/// the library's 2s-debounced list refresh. Frames landing while no run is
/// active are ignored (the Run tab's thumbnail is run-scoped); reset when
/// the run id changes so a new run never opens showing last night's frame.
class RunLatestFrameNotifier extends Notifier<RunLatestFrame?> {
  String? _runId;

  @override
  RunLatestFrame? build() {
    ref.listen(sequenceRunStateProvider, (prev, next) {
      final id = next.value?.runId;
      if (id != _runId) {
        _runId = id;
        state = null;
      }
      // The app can learn of the run after its frame (#2502).
      state ??= _ofRun(ref.read(newestFrameProvider));
    });
    ref.listen(newestFrameProvider, (_, frame) {
      if (_ofRun(frame) case final shown?) {
        state = shown;
      } else if (frame != null &&
          frame.capturedUtc == null &&
          ref.read(sequenceRunStateProvider).value?.state?.isActive == true) {
        // Announced just now, so it is of the run that is active.
        state = RunLatestFrame(
          frameId: frame.id,
          filterName: frame.filterName,
          at: DateTime.now().toUtc(),
        );
      }
    });
    return _ofRun(ref.read(newestFrameProvider));
  }

  /// A frame that was read from the rig, if the active run took it.
  RunLatestFrame? _ofRun(NewestFrame? frame) {
    final run = ref.read(sequenceRunStateProvider).value;
    final started = run?.startedUtc;
    final captured = frame?.capturedUtc;
    if (run?.state?.isActive != true || started == null || captured == null) {
      return null;
    }
    if (captured.isBefore(started)) return null;
    return RunLatestFrame(
      frameId: frame!.id,
      filterName: frame.filterName,
      at: captured,
    );
  }
}

final runLatestFrameProvider =
    NotifierProvider<RunLatestFrameNotifier, RunLatestFrame?>(
        RunLatestFrameNotifier.new);
