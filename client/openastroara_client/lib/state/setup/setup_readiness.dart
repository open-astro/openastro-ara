import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../models/camera_status.dart';
import '../../models/equipment_device_status.dart';
import '../../models/mount_status.dart';
import '../../models/autofocus_run.dart';
import '../../models/polar_align.dart';
import '../../util/observing_night.dart';
import '../equipment/camera_state.dart';
import '../equipment/live_reading.dart';
import '../equipment/mount_state.dart';
import '../focus/autofocus_live_state.dart';
import '../polar_align/polar_align_state.dart';
import '../simple_preflight_state.dart'
    show nightFocusStateProvider, nightPolarAlignStateProvider;

/// Setup-stage readiness (§25 flow redesign). Each checklist row on the Setup
/// tab maps to one [SetupStepState]; the Run tab's pre-flight confirm reads
/// the same providers. Gates are ADVISORY — readiness is shown, never
/// enforced (soft dependencies get status affordances, not locks).

enum SetupStepState {
  /// Not started / no signal yet — neutral dot.
  pending,

  /// Actively underway (device connecting, alignment routine running).
  inProgress,

  /// The gate is satisfied — green check.
  done,

  /// Something went wrong and needs attention — red.
  problem,
}

/// Connect-equipment readiness from the two devices a session cannot start
/// without. Pure — unit-tested.
///
/// done = mount AND camera connected; problem = either reports an error;
/// inProgress = either is connecting or waited for (and none errored); else
/// pending.
SetupStepState connectStepState(MountStatus? mount, CameraStatus? camera) {
  final states = [mount?.connectionState, camera?.connectionState];
  if (states.any((s) => s == EquipmentConnectionState.error)) {
    return SetupStepState.problem;
  }
  if (states.every((s) => s == EquipmentConnectionState.connected)) {
    return SetupStepState.done;
  }
  if (states.any((s) => s == EquipmentConnectionState.connecting ||
      s == EquipmentConnectionState.waiting)) {
    return SetupStepState.inProgress;
  }
  return SetupStepState.pending;
}

/// Polar-align readiness from the live routine view. Pure — unit-tested.
///
/// done = the last solved error sat in the green zone (the zone survives a
/// clean Stop, so "aligned then stopped the loop" stays satisfied), unless
/// something besides the knobs has moved since ([PolarAlignLive.spoiled]) or
/// the camera moved while it was measured ([PolarAlignLive.rough]);
/// problem = the routine failed; inProgress = any running stage;
/// else pending. This is a THIS-SESSION signal by design: alignment is
/// physical and per-setup, so a fresh app session starts unaligned. Simple
/// Mode's Night Setup (#1565) passes [last] and [now] to also count the rig's
/// last routine: done when it ended in tonight's observing
/// night inside the green zone, unless a newer routine stopped here outside it.
/// The Full UI passes neither.
SetupStepState polarAlignStepState(
  PolarAlignLive live, {
  PolarAlignLastResult? last,
  DateTime? now,
}) {
  // A new stage starts with no readout (the daemon and the fold both clear
  // it), so a green is the running stage's own.
  if (live.zone == 'green' && !live.spoiled && !live.rough) return SetupStepState.done;
  if (live.phase == PolarAlignStates.failed) return SetupStepState.problem;
  // A verified run outside the green zone is a measurement that says
  // "not aligned": the step needs work, it is not untouched.
  if (live.phase == PolarAlignStates.checked) return SetupStepState.problem;
  if (live.isActive) return SetupStepState.inProgress;
  // A routine stopped outside the green here, after the mount shifted, or with
  // numbers too rough to count, is newer than [last].
  if (live.phase == PolarAlignStates.stopped &&
      (live.spoiled || live.rough || (live.zone != null && live.zone != 'green'))) {
    return SetupStepState.pending;
  }
  if (last != null &&
      now != null &&
      !last.cameraMoves &&
      polarAlignZone(last.errorArcmin) == 'green' &&
      isTonight(last.completedUtc, now)) {
    return SetupStepState.done;
  }
  return SetupStepState.pending;
}

/// Smart Focus readiness from the live autofocus view. Pure — unit-tested.
///
/// done = a run completed this app session (or the user marked the scope as
/// already in focus); inProgress = a run is underway; problem = the last run
/// failed; else pending. A cancelled run is pending, not a problem — the user
/// asked for it. THIS-SESSION by design, like polar alignment: focus drifts.
/// Simple Mode's Night Setup (#1565) passes [now] to also count a completed run
/// the rig kept from earlier in tonight's observing night; the Full UI does not.
SetupStepState focusStepState(AutofocusLive live, {DateTime? now}) {
  if (live.run.isRunning) return SetupStepState.inProgress;
  if (live.focusedThisSession) return SetupStepState.done;
  if (now != null &&
      live.run.isComplete &&
      isTonight(live.run.completedUtc, now)) {
    return SetupStepState.done;
  }
  if (live.run.state == AutofocusRunStates.failed) return SetupStepState.problem;
  return SetupStepState.pending;
}

/// Live connect-equipment step state for the checklist glyph.
final setupConnectStateProvider = Provider<SetupStepState>((ref) {
  final mount = ref.watchReading(mountProvider).current;
  final camera = ref.watchReading(cameraStatusProvider).current;
  return connectStepState(mount, camera);
});

/// Polar-align step state — shared by the Setup checklist glyph and the Run
/// pre-flight confirm. Both looks count the rig's last routine from tonight,
/// as Simple's Night Setup does (ADR 0027): an app restart after aligning no
/// longer shows the step as not run while the Guiding step, read from the rig,
/// shows done.
final setupPolarAlignStateProvider = Provider<SetupStepState>(
  (ref) => ref.watch(nightPolarAlignStateProvider),
);

/// Focusing step state for the checklist glyph, counting a run the rig kept
/// from tonight, as Simple does.
final setupFocusStateProvider = Provider<SetupStepState>(
  (ref) => ref.watch(nightFocusStateProvider),
);
