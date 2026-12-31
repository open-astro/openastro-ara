import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openastroara/models/autofocus_run.dart';
import 'package:openastroara/models/camera_status.dart';
import 'package:openastroara/models/mount_status.dart';
import 'package:openastroara/models/polar_align.dart';
import 'package:openastroara/state/focus/autofocus_live_state.dart';
import 'package:openastroara/state/polar_align/polar_align_state.dart';
import 'package:openastroara/state/setup/setup_readiness.dart';
import 'package:openastroara/state/simple_preflight_state.dart'
    show nightFocusStateProvider, nightPolarAlignStateProvider;

MountStatus _mount(String state) => MountStatus.fromJson({'state': state});
CameraStatus _camera(String state) => CameraStatus.fromJson({'state': state});

void main() {
  test('Standard\'s checklist counts tonight\'s focus and alignment from the rig, as Simple does', () {
    final container = ProviderContainer(
      overrides: [
        nightPolarAlignStateProvider.overrideWith((ref) => SetupStepState.done),
        nightFocusStateProvider.overrideWith((ref) => SetupStepState.done),
      ],
    );
    addTearDown(container.dispose);
    expect(container.read(setupPolarAlignStateProvider), SetupStepState.done);
    expect(container.read(setupFocusStateProvider), SetupStepState.done);
  });

  group('tonight, across a relaunch (#1565)', () {
    final now = DateTime(2026, 11, 12, 0, 30); // night of 11 Nov
    final tonight = DateTime(2026, 11, 11, 22, 0);
    final lastNight = DateTime(2026, 11, 10, 22, 0);
    AutofocusLive live(
      DateTime? completed, {
      String state = AutofocusRunStates.complete,
    }) => AutofocusLive(
      run: AutofocusRun.fromJson({
        'state': state,
        if (completed != null)
          'completed_utc': completed.toUtc().toIso8601String(),
      }),
    );
    PolarAlignLastResult last(double arcmin, DateTime at) =>
        PolarAlignLastResult(errorArcmin: arcmin, completedUtc: at.toUtc());

    test('focus: a run completed tonight is done; last night, a failed or cancelled one is not', () {
      expect(focusStepState(live(tonight), now: now), SetupStepState.done);
      expect(focusStepState(live(lastNight), now: now), SetupStepState.pending);
      expect(
        focusStepState(
          live(tonight, state: AutofocusRunStates.cancelled),
          now: now,
        ),
        SetupStepState.pending,
      );
      expect(
        focusStepState(
          live(tonight, state: AutofocusRunStates.failed),
          now: now,
        ),
        SetupStepState.problem,
      );
    });

    test(
      'focus: the Full UI passes no clock and keeps the this-session rule',
      () {
        expect(focusStepState(live(tonight)), SetupStepState.pending);
      },
    );

    test('polar: a green last result from tonight is done; yellow, last night and no clock are not', () {
      expect(
        polarAlignStepState(
          const PolarAlignLive(),
          last: last(4, tonight),
          now: now,
        ),
        SetupStepState.done,
      );
      expect(
        polarAlignStepState(
          const PolarAlignLive(),
          last: last(25, tonight),
          now: now,
        ),
        SetupStepState.pending,
      );
      expect(
        polarAlignStepState(
          const PolarAlignLive(),
          last: last(4, lastNight),
          now: now,
        ),
        SetupStepState.pending,
      );
      expect(
        polarAlignStepState(const PolarAlignLive(), last: last(4, tonight)),
        SetupStepState.pending,
      );
    });

    test('polar: a routine running now wins over the remembered result', () {
      expect(
        polarAlignStepState(
          const PolarAlignLive(phase: PolarAlignStates.adjusting),
          last: last(4, tonight),
          now: now,
        ),
        SetupStepState.inProgress,
      );
    });

    test('polar: a routine stopped outside the green wins over an older green result, one with no reading does not', () {
      expect(
        polarAlignStepState(
          const PolarAlignLive(
            phase: PolarAlignStates.stopped,
            stage: PolarAlignStages.align,
            totalErrorArcmin: 18,
            zone: 'yellow',
          ),
          last: last(4, tonight),
          now: now,
        ),
        SetupStepState.pending,
      );
      expect(
        polarAlignStepState(
          const PolarAlignLive(
            phase: PolarAlignStates.stopped,
            stage: PolarAlignStages.align,
          ),
          last: last(4, tonight),
          now: now,
        ),
        SetupStepState.done,
      );
    });

    test('polar: a routine in which the mount shifted is never done, whatever its number or an older result says', () {
      const shifted = PolarAlignLive(
        phase: PolarAlignStates.adjusting,
        stage: PolarAlignStages.align,
        totalErrorArcmin: 2.3,
        zone: 'green',
        readoutCaution: PolarAlignReadoutCautions.mountShifted,
      );
      SetupStepState step(String phase) => polarAlignStepState(
        shifted.copyWith(phase: phase),
        last: last(4, tonight),
        now: now,
      );
      expect(step(PolarAlignStates.adjusting), SetupStepState.inProgress);
      expect(step(PolarAlignStates.paused), SetupStepState.inProgress);
      expect(step(PolarAlignStates.stopped), SetupStepState.pending);
      expect(step(PolarAlignStates.failed), SetupStepState.problem);
    });

    test('polar: a small number of a camera that moved in its mounting is never done (#2519)', () {
      const rough = PolarAlignLive(
        phase: PolarAlignStates.adjusting,
        stage: PolarAlignStages.align,
        totalErrorArcmin: 2.3,
        zone: 'green',
        measurementCameraMoves: true,
      );
      SetupStepState step(PolarAlignLive live) => polarAlignStepState(live, last: last(4, tonight), now: now);
      expect(step(rough), SetupStepState.inProgress);
      expect(step(rough.copyWith(phase: PolarAlignStates.stopped)), SetupStepState.pending);
      // The rig keeps such a result too, for an app that starts again.
      SetupStepState kept({required bool moved}) => polarAlignStepState(
        const PolarAlignLive(phase: PolarAlignStates.stopped),
        last: PolarAlignStatus.fromJson({
          'last_result': {
            'error_arcmin': 2.3,
            'completed_utc': tonight.toIso8601String(),
            'camera_moves': moved,
          },
        }).lastResult,
        now: now,
      );
      expect(kept(moved: true), SetupStepState.pending);
      expect(kept(moved: false), SetupStepState.done);
      expect(
        step(const PolarAlignLive(
          phase: PolarAlignStates.checked,
          totalErrorArcmin: 2.3,
          zone: 'green',
          checkResult: PolarAlignCheckResult(altErrorArcmin: 1, azErrorArcmin: 2, totalErrorArcmin: 2.3, cameraMoves: true),
        )),
        SetupStepState.problem,
      );
    });

    test('the status carries last_result; an older daemon has none', () {
      final s = PolarAlignStatus.fromJson({
        'state': 'idle',
        'last_result': {
          'error_arcmin': 3.5,
          'completed_utc': '2026-11-11T11:00:00Z',
        },
      });
      expect(s.lastResult?.errorArcmin, 3.5);
      expect(s.lastResult?.completedUtc, DateTime.utc(2026, 11, 11, 11));
      expect(PolarAlignStatus.fromJson({'state': 'idle'}).lastResult, isNull);
    });
  });

  group('connectStepState', () {
    test('done only when mount AND camera are connected', () {
      expect(connectStepState(_mount('connected'), _camera('connected')),
          SetupStepState.done);
      expect(connectStepState(_mount('connected'), _camera('disconnected')),
          SetupStepState.pending);
      expect(connectStepState(_mount('disconnected'), _camera('connected')),
          SetupStepState.pending);
    });

    test('null statuses (nothing ever connected) are pending', () {
      expect(connectStepState(null, null), SetupStepState.pending);
      expect(connectStepState(_mount('connected'), null),
          SetupStepState.pending);
    });

    test('a connecting device shows in-progress', () {
      expect(connectStepState(_mount('connecting'), _camera('connected')),
          SetupStepState.inProgress);
      expect(connectStepState(null, _camera('connecting')),
          SetupStepState.inProgress);
      // Nor has one failed that the rig tries again by itself after its boot.
      final waiting = MountStatus.fromJson(const {'state': 'error', 'waiting_for_device': true});
      expect(connectStepState(waiting, _camera('connected')), SetupStepState.inProgress);
    });

    test('an errored device wins over everything else', () {
      expect(connectStepState(_mount('error'), _camera('connected')),
          SetupStepState.problem);
      expect(connectStepState(_mount('connecting'), _camera('error')),
          SetupStepState.problem);
    });
  });

  group('polarAlignStepState', () {
    test('fresh session is pending', () {
      expect(polarAlignStepState(const PolarAlignLive()),
          SetupStepState.pending);
    });

    test('seeding / adjusting / paused are in-progress', () {
      for (final phase in [
        PolarAlignStates.seeding,
        PolarAlignStates.adjusting,
        PolarAlignStates.paused,
      ]) {
        expect(polarAlignStepState(PolarAlignLive(phase: phase)),
            SetupStepState.inProgress,
            reason: 'failed for $phase');
      }
    });

    test('green zone is done, and survives a clean stop', () {
      const aligned = PolarAlignLive(
        phase: PolarAlignStates.adjusting,
        zone: 'green',
        totalErrorArcmin: 0.7,
      );
      expect(polarAlignStepState(aligned), SetupStepState.done);
      // Stop keeps the zone (copyWith semantics) — still satisfied.
      expect(
          polarAlignStepState(
              aligned.copyWith(phase: PolarAlignStates.stopped)),
          SetupStepState.done);
    });

    test('a finished check outside the green zone needs work', () {
      const checked = PolarAlignLive(
          phase: PolarAlignStates.checked, stage: PolarAlignStages.verify, zone: 'yellow');
      expect(polarAlignStepState(checked), SetupStepState.problem);
      expect(polarAlignStepState(checked.copyWith(zone: 'green')), SetupStepState.done);
    });

    test('red/yellow zones are not done', () {
      expect(
          polarAlignStepState(const PolarAlignLive(
              phase: PolarAlignStates.adjusting, zone: 'red')),
          SetupStepState.inProgress);
      expect(
          polarAlignStepState(const PolarAlignLive(
              phase: PolarAlignStates.stopped, zone: 'yellow')),
          SetupStepState.pending);
    });

    test('failed routine is a problem (unless it had reached green)', () {
      expect(
          polarAlignStepState(
              const PolarAlignLive(phase: PolarAlignStates.failed)),
          SetupStepState.problem);
    });
  });
}
