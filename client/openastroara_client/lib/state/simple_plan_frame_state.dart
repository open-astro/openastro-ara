import 'dart:async';
import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../l10n/l10n.dart';
import '../models/sequence/sequence_summary.dart';
import 'equipment/camera_state.dart';
import 'imaging/exposure_activity_state.dart';
import 'sequencer/sequence_list_state.dart';
import 'simple_run_state.dart';
import 'sky_atlas/tonight_sky_state.dart' show clockProvider;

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

/// Whether the camera takes a frame of the plan, or a [light] of it. The kind of
/// the [shot] the app heard start decides (ExposureActivity.kind): a picture to
/// centre on or to focus with is none.
/// No shot heard, as in an app opened in the middle of one: the rig's step
/// [rigStep] says it, "Exposure 120 s LIGHT — 4/30", "Flat 4/30 at 3s" or "Sky
/// flat 4/30 at 3s". No text, or "Resumed — trying the step again", which stays
/// until the next step or frame: the rig did not say, so it may.
bool simpleTakesFrame(String? rigStep, String? shot, {bool light = false}) =>
    switch (shot) {
      'plate-solve' || 'analysis' => false,
      null =>
        rigStep == null ||
            rigStep == 'Resumed — trying the step again' ||
            (light
                ? rigStep.startsWith('Exposure ') && rigStep.contains(' s LIGHT')
                : rigStep.startsWith(RegExp('Exposure |Flat |Sky flat'))),
      _ => !light || shot == 'light',
    };

/// The frame in hand of [target], which has [done] frames per row: its row,
/// its number over all rows and its length. Null for a target with no rows.
/// [rigStep]: the daemon's own text, whose length counts before the plan's (an
/// unguided run may shorten its frames).
({int step, int frame, int frames, double seconds})? simpleFrameInHand(
  SimpleTarget target,
  List<int> done,
  String? rigStep,
) {
  final step = simpleCurrentStep(target, done);
  if (step < 0) return null;
  final frames = simplePlanTotal(target.steps);
  return (
    step: step,
    // The last one is in and the run is not over yet: no frame past the plan.
    frame: math.min(done.fold(0, (a, b) => a + b) + 1, frames),
    frames: frames,
    seconds:
        _lightFrame(rigStep)?.seconds ?? target.steps[step].exposureSeconds,
  );
}

/// When the light frame that the main camera takes ends, by this device's
/// clock; null while none is known to run. The rig says when each one starts.
/// An app that was opened, or connected again, in the middle of a frame did not
/// hear that in time and goes by the camera's progress in a frame of [seconds].
/// The app reads that every 15 s, so it counts down to the end by itself.
class LightFrameEnd extends Notifier<DateTime?> {
  LightFrameEnd(this.seconds);

  final double seconds;

  /// When a shot last began or went: what the camera said before is about
  /// another one.
  DateTime? _since;

  /// The end of this shot by the camera's progress, and that progress.
  DateTime? _byCamera;
  double _pct = 0;

  @override
  DateTime? build() {
    // Heard, not watched: a rebuild lets go of the camera and takes it again,
    // and then the app reads it at once.
    ref.listen(cameraStatusProvider, (_, _) => state = _end());
    ref.listen(exposureActivityProvider, (was, shot) {
      // What is told again after a lost link is not of now: the camera's word
      // is newer.
      if (!(shot ?? was!).replayed) _since = ref.read(clockProvider)();
      state = _end();
    });
    final shot = ref.read(exposureActivityProvider);
    if (shot != null && !shot.replayed) _since = shot.startedAt;
    return _end();
  }

  DateTime? _end() {
    final shot = ref.read(exposureActivityProvider);
    final end = shot?.startedAt.add(shot.exposure);
    // Long over, and no word of the next: that start was missed.
    if (end == null ||
        !end
            .add(const Duration(seconds: 10))
            .isAfter(ref.read(clockProvider)())) {
      return _cameraEnd(heard: false);
    }
    if (shot!.kind != 'light') return null;
    if (shot.replayed) return _cameraEnd(heard: false);
    // A phone that slept hears a start late, and nothing says so: then the
    // camera is further than that start makes it.
    final byCamera = _cameraEnd(heard: true);
    return byCamera != null && byCamera.isBefore(end) ? byCamera : end;
  }

  DateTime? _cameraEnd({required bool heard}) {
    final camera = ref.read(cameraStatusProvider).value;
    final pct = camera?.runtimeState == 'exposing'
        ? camera?.exposureProgressPct?.clamp(0, 100).toDouble()
        : null;
    final read =
        ref.read(cameraStatusProvider.notifier).readAt ??
        ref.read(clockProvider)();
    if (!read.isAfter(_since ?? DateTime(0)) || (pct == null && !heard)) {
      return _byCamera = null;
    }
    // The camera reads out a shot whose start was heard: its end stays where it
    // was until the rig says that it is done.
    if (pct == null) return _byCamera;
    final end = read.add(
      Duration(milliseconds: (seconds * (1 - pct / 100) * 1000).round()),
    );
    final before = _byCamera;
    final sameFrame = before != null && before.isAfter(read) && pct >= _pct;
    _pct = pct;
    // Cameras count whole percents (3 s of a 300 s frame), cut off: of all
    // reads of one frame the earliest end is the closest, and the time left
    // never goes up.
    return _byCamera = sameFrame && before.isBefore(end) ? before : end;
  }
}

final lightFrameEndProvider = NotifierProvider.autoDispose
    .family<LightFrameEnd, DateTime?, double>(LightFrameEnd.new);

/// The frame the running plan takes, in numbers. Between two frames it has no
/// time left.
typedef PlanFrame = ({
  int frame,
  int frames,
  String target,
  int? secondsLeft,
  double seconds,
});

/// The frame in hand while the plan this app knows images. Null for every
/// other step (a slew, a flip, a hold with its reason), for a paused run and
/// for a run started elsewhere: there the rig's own text says it.
class PlanFrameNotifier extends Notifier<PlanFrame?> {
  Timer? _tick;

  @override
  PlanFrame? build() {
    ref.onDispose(() => _tick?.cancel());
    final frame = ref.watch(_frameInHandProvider);
    if (frame == null) return null;
    return _at(frame, ref.watch(lightFrameEndProvider(frame.seconds)));
  }

  /// [frame] with the time left to [end], and again when that second is over.
  PlanFrame _at(PlanFrame frame, DateTime? end) {
    final left = end?.difference(ref.read(clockProvider)());
    if (left == null || left <= Duration.zero) return frame;
    // Whole seconds, rounded up: "1 s left" until it is done.
    final seconds = (left.inMilliseconds / 1000).ceil();
    _tick = Timer(
      left - Duration(seconds: seconds - 1),
      () => state = _at(frame, end),
    );
    return (
      frame: frame.frame,
      frames: frame.frames,
      target: frame.target,
      secondsLeft: seconds,
      seconds: frame.seconds,
    );
  }
}

final planFrameProvider =
    NotifierProvider.autoDispose<PlanFrameNotifier, PlanFrame?>(
      PlanFrameNotifier.new,
    );

/// [planFrameProvider] without its time.
final _frameInHandProvider = Provider.autoDispose<PlanFrame?>((ref) {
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
    info.currentInstructionDescription,
  );
  if (inHand == null) return null;
  return (
    frame: inHand.frame,
    frames: inHand.frames,
    target: target.tag ?? target.name,
    secondsLeft: null,
    seconds: inHand.seconds,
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
