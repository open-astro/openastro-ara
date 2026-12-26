import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../l10n/l10n.dart';
import '../models/camera_status.dart';
import '../models/sequence/sequence_summary.dart';
import 'equipment/camera_state.dart';
import 'sequencer/sequence_list_state.dart';
import 'simple_run_state.dart';

// The frame the running plan takes, once for every place that names it:
// Monitor, Plan's line in the status card and Standard's Sequence band (#1911).

/// The target the running plan is on: its place in the queue, its frames done
/// per row and in all. A run this app has no plan of: its frames alone.
final simpleRunAtProvider =
    Provider.autoDispose<
      ({SimpleTarget? target, int index, List<int> rows, int done})
    >((ref) {
      final run = ref.watch(simpleRunProvider);
      final info = ref.watch(sequenceRunStateProvider).value;
      final captured = info?.framesCaptured ?? 0;
      if (info?.sequenceId != run.sequenceId || run.targets.isEmpty) {
        return (target: null, index: 0, rows: const [], done: captured);
      }
      final (:rows, :current) = simpleProgress(
        run.targets,
        captured,
        block: info?.currentBlockName,
        done: ref.watch(simplePlanFramesProvider).value,
      );
      return (
        target: run.targets[current],
        index: current,
        rows: rows[current],
        done: rows[current].fold(0, (a, b) => a + b),
      );
    });

/// The row of [t]'s plan the next frame comes from: the first not yet full;
/// -1 with no rows.
int simpleCurrentStep(SimpleTarget t, List<int> done) {
  if (t.steps.isEmpty) return -1;
  for (var r = 0; r < t.steps.length; r++) {
    if (done[r] < t.steps[r].frameCount) return r;
  }
  return math.max(0, t.steps.length - 1);
}

/// What the daemon says while it takes a light frame, "Exposure 120 s LIGHT —
/// 4/30" (DescribeLeaf, pinned by OpenAstroAra.Test/SequencerLiveStatusTest.cs):
/// the frame's length and how many the row has. It is the only word on which
/// step runs, and it is not translated. Null for every other step.
({double seconds, int count})? _lightFrame(String? rigStep) =>
    switch (RegExp(
      r'^Exposure (\d+(?:\.\d+)?) s LIGHT — \d+/(\d+)$',
    ).firstMatch(rigStep ?? '')) {
      final m? => (seconds: double.parse(m[1]!), count: int.parse(m[2]!)),
      null => null,
    };

/// The frame in hand of [target], which has [done] frames per row: its row,
/// its number over all rows, its length, and how long it still takes by the
/// camera's own progress (null while [camera] does not expose or says none).
/// Null for a target with no rows. [rigStep]: the daemon's own text, whose
/// length counts before the plan's (an unguided run may shorten its frames).
({int step, int frame, int frames, double seconds, Duration? left})?
simpleFrameInHand(
  SimpleTarget target,
  List<int> done,
  CameraStatus? camera,
  String? rigStep,
) {
  final step = simpleCurrentStep(target, done);
  if (step < 0) return null;
  final frames = simplePlanTotal(target.steps);
  final seconds =
      _lightFrame(rigStep)?.seconds ?? target.steps[step].exposureSeconds;
  final pct = camera?.runtimeState == 'exposing'
      ? camera?.exposureProgressPct
      : null;
  return (
    step: step,
    // The last one is in and the run is not over yet: no frame past the plan.
    frame: math.min(done.fold(0, (a, b) => a + b) + 1, frames),
    frames: frames,
    seconds: seconds,
    left: pct == null
        ? null
        : Duration(
            milliseconds: (seconds * (1 - pct.clamp(0, 100) / 100) * 1000)
                .round(),
          ),
  );
}

/// The frame the running plan takes, in numbers.
typedef PlanFrame = ({int frame, int frames, String target, int? secondsLeft});

/// The frame in hand while the plan this app knows images. Null for every
/// other step (a slew, a flip, a hold with its reason), for a paused run and
/// for a run started elsewhere: there the rig's own text says it.
final planFrameProvider = Provider.autoDispose<PlanFrame?>((ref) {
  final info = ref.watch(sequenceRunStateProvider).value;
  final light = _lightFrame(info?.currentInstructionDescription);
  if (light == null ||
      info?.state != SequenceRunState.running ||
      // What the run waits for, the meridian included.
      info!.reasonText != null ||
      info.meridianFlip?.state == 'flipping' ||
      info.meridianFlipUnconfirmed ||
      ref.watch(simpleRunProvider.select((r) => r.pausing))) {
    return null;
  }
  final at = ref.watch(simpleRunAtProvider);
  final target = at.target;
  // No row of that many frames: the plan was edited elsewhere since this app
  // read it, and its counts are old.
  if (target == null || !target.steps.any((s) => s.frameCount == light.count)) {
    return null;
  }
  final inHand = simpleFrameInHand(
    target,
    at.rows,
    ref.watch(cameraStatusProvider).value,
    info.currentInstructionDescription,
  );
  if (inHand == null) return null;
  return (
    frame: inHand.frame,
    frames: inHand.frames,
    target: target.tag ?? target.name,
    // Whole seconds, rounded up: "1 s left" until it is done.
    secondsLeft: switch (inHand.left) {
      final left? => (left.inMilliseconds / 1000).ceil(),
      null => null,
    },
  );
});

/// "Frame 4 of 30 · M 31 · 42 s left". Without its time for a screen reader,
/// which would read a countdown each second.
String planFrameWords(AppLocalizations l10n, PlanFrame f, {bool time = true}) =>
    [
      l10n.monitorFrameCount(f.frame, f.frames),
      f.target,
      if (time && f.secondsLeft != null) l10n.previewSecondsLeft(f.secondsLeft!),
    ].join(' · ');
