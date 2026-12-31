import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openastroara/state/setup/setup_readiness.dart';
import 'package:openastroara/models/polar_align.dart';
import 'package:openastroara/models/ws_event.dart';
import 'package:openastroara/state/polar_align/polar_align_flow_state.dart';
import 'package:openastroara/state/polar_align/polar_align_state.dart';
import 'package:openastroara/widgets/imaging/polar_error_rating.dart';

WsEvent _event(String type, [Map<String, dynamic> payload = const {}]) =>
    WsEvent(type: type, ts: DateTime.utc(2026, 7, 30, 4), seq: 1, payload: payload);

void main() {
  group('foldPolarAlignEvent', () {
    test('non polar-align events are a no-op (null)', () {
      expect(
        foldPolarAlignEvent(const PolarAlignLive(), _event('guider.state')),
        isNull,
      );
    });

    test('started resets to a fresh seeding view', () {
      const stale = PolarAlignLive(
        phase: PolarAlignStates.failed,
        iteration: 12,
        totalErrorArcmin: 42,
        errorReason: 'seed_solve_failed',
      );
      final folded = foldPolarAlignEvent(stale, _event(PolarAlignWsEvents.started))!;
      expect(folded.phase, PolarAlignStates.seeding);
      expect(folded.iteration, 0);
      expect(folded.totalErrorArcmin, isNull);
      expect(folded.errorReason, isNull);
    });

    test('progress carries the errors, zone, and adjusting phase', () {
      final folded = foldPolarAlignEvent(
        const PolarAlignLive(phase: PolarAlignStates.seeding),
        _event(PolarAlignWsEvents.progress, {
          'iteration': 7,
          'altitude_error_arcmin': -12.5,
          'azimuth_error_arcmin': 3.25,
          'total_error_arcmin': 12.92,
          'zone': 'yellow',
          'solved': true,
        }),
      )!;
      expect(folded.phase, PolarAlignStates.adjusting);
      expect(folded.iteration, 7);
      expect(folded.altErrorArcmin, -12.5);
      expect(folded.azErrorArcmin, 3.25);
      expect(folded.totalErrorArcmin, 12.92);
      expect(folded.zone, 'yellow');
      expect(folded.consecutiveSolveFailures, 0, reason: 'a solved iteration clears the retry streak');
    });

    test('started carries the run camera and progress the noisy flag; a new run clears it (#2082)', () {
      final started = foldPolarAlignEvent(
        const PolarAlignLive(),
        _event(PolarAlignWsEvents.started, {'state': 'seeding', 'stage': 'fine', 'camera': 'main'}),
      )!;
      expect(started.camera, PolarAlignCameras.main);
      expect(started.usesMainCamera, isTrue);
      final noisy = foldPolarAlignEvent(
        started,
        _event(PolarAlignWsEvents.progress, {
          'iteration': 0,
          'altitude_error_arcmin': 1.0,
          'azimuth_error_arcmin': 1.0,
          'total_error_arcmin': 1.41,
          'measurement_noisy': true,
        }),
      )!;
      expect(noisy.measurementNoisy, isTrue);
      expect(noisy.camera, PolarAlignCameras.main, reason: 'progress keeps the run camera');
      final next = foldPolarAlignEvent(noisy, _event(PolarAlignWsEvents.started, {'stage': 'fine', 'camera': 'guide'}))!;
      expect((next.measurementNoisy, next.usesMainCamera), (false, false));
      final fromStatus = liveFromStatus(PolarAlignStatus.fromJson({
        'state': 'adjusting', 'stage': 'fine', 'camera': 'main', 'measurement_noisy': true,
      }));
      expect((fromStatus.camera, fromStatus.measurementNoisy), (PolarAlignCameras.main, true));
    });

    test("progress, checked and the status carry the readout's 1σ; a new run clears it (#2072)", () {
      final progress = foldPolarAlignEvent(
        const PolarAlignLive(phase: PolarAlignStates.seeding, stage: 'fine'),
        _event(PolarAlignWsEvents.progress, {
          'iteration': 0,
          'altitude_error_arcmin': 0.1,
          'azimuth_error_arcmin': 0.17,
          'total_error_arcmin': 0.2,
          'total_sigma_arcmin': 1.1,
        }),
      )!;
      expect(progress.totalSigmaArcmin, 1.1);
      final checked = foldPolarAlignEvent(
        progress,
        _event(PolarAlignWsEvents.checked, {
          'altitude_error_arcmin': 0.3,
          'azimuth_error_arcmin': 0.4,
          'total_error_arcmin': 0.5,
          'total_sigma_arcmin': 0.6,
          'verdict': 'excellent',
        }),
      )!;
      expect((checked.totalSigmaArcmin, checked.checkResult?.totalSigmaArcmin), (0.6, 0.6));
      final next = foldPolarAlignEvent(checked, _event(PolarAlignWsEvents.started, {'stage': 'fine'}))!;
      expect(next.totalSigmaArcmin, isNull);
      final fromStatus = liveFromStatus(PolarAlignStatus.fromJson({
        'state': 'adjusting', 'stage': 'fine', 'current_error_arcmin': 0.2, 'current_sigma_arcmin': 1.1,
      }));
      expect(fromStatus.totalSigmaArcmin, 1.1);
    });

    test('a progress or checked event with no 1σ clears the earlier one, so no stale ± shows (#2072 review)', () {
      const withSigma = PolarAlignLive(
          phase: PolarAlignStates.adjusting, stage: 'fine', totalErrorArcmin: 0.2, totalSigmaArcmin: 1.1);
      final progress = foldPolarAlignEvent(
        withSigma,
        _event(PolarAlignWsEvents.progress, {'iteration': 3, 'total_error_arcmin': 0.3}),
      )!;
      expect((progress.totalErrorArcmin, progress.totalSigmaArcmin), (0.3, null));
      final checked = foldPolarAlignEvent(
        withSigma,
        _event(PolarAlignWsEvents.checked, {'total_error_arcmin': 0.5, 'verdict': 'excellent'}),
      )!;
      expect((checked.totalErrorArcmin, checked.totalSigmaArcmin), (0.5, null));
    });

    test('progress after paused resumes adjusting', () {
      final folded = foldPolarAlignEvent(
        const PolarAlignLive(phase: PolarAlignStates.paused, consecutiveSolveFailures: 5),
        _event(PolarAlignWsEvents.progress, {
          'iteration': 8,
          'altitude_error_arcmin': 1.0,
          'azimuth_error_arcmin': 1.0,
          'total_error_arcmin': 1.41,
          'zone': 'green',
        }),
      )!;
      expect(folded.phase, PolarAlignStates.adjusting);
      expect(folded.consecutiveSolveFailures, 0);
    });

    test('frame_complete tracks the failed-solve streak without touching errors', () {
      const current = PolarAlignLive(
        phase: PolarAlignStates.adjusting,
        totalErrorArcmin: 9.9,
      );
      final folded = foldPolarAlignEvent(
        current,
        _event(PolarAlignWsEvents.frameComplete,
            {'frame_id': 'live-9', 'solved': false, 'consecutive_solve_failures': 3}),
      )!;
      expect(folded.consecutiveSolveFailures, 3);
      expect(folded.totalErrorArcmin, 9.9);
      expect(folded.phase, PolarAlignStates.adjusting);
    });

    test('frame_started marks a frame in progress; frame_complete records it', () {
      final at = DateTime.utc(2026, 10, 3, 3);
      final started = foldPolarAlignEvent(
        const PolarAlignLive(phase: PolarAlignStates.adjusting),
        _event(PolarAlignWsEvents.frameStarted, {'frame_id': 'live-3', 'exposure_seconds': 1.5}),
        now: () => at,
      )!;
      expect(started.frameInProgress, isTrue);
      expect(started.frameStartedAt, at);
      expect(started.frameExposureSeconds, 1.5);

      final done = foldPolarAlignEvent(
        started,
        _event(PolarAlignWsEvents.frameComplete, {
          'frame_id': 'live-3',
          'solved': true,
          'consecutive_solve_failures': 0,
          'exposure_seconds': 1.5,
          'capture_ms': 2100,
          'solve_ms': 480,
          'ra_deg': 138.6667,
          'dec_deg': 87.1822,
        }),
      )!;
      expect(done.frameInProgress, isFalse);
      expect(done.frameExposureSeconds, isNull);
      expect(done.lastFrame!.frameId, 'live-3');
      expect(done.lastFrame!.captureMs, 2100);
      expect(done.lastFrame!.solveMs, 480);
      expect(done.lastFrame!.decDeg, 87.1822);
    });

    test('paused and stopped flip only the phase', () {
      const current = PolarAlignLive(
          phase: PolarAlignStates.adjusting, totalErrorArcmin: 2.0);
      expect(
        foldPolarAlignEvent(current, _event(PolarAlignWsEvents.paused))!.phase,
        PolarAlignStates.paused,
      );
      final stopped =
          foldPolarAlignEvent(current, _event(PolarAlignWsEvents.stopped))!;
      expect(stopped.phase, PolarAlignStates.stopped);
      expect(stopped.totalErrorArcmin, 2.0, reason: 'final error stays visible after stop');
    });

    test('error carries reason + message and the failed phase', () {
      final folded = foldPolarAlignEvent(
        const PolarAlignLive(phase: PolarAlignStates.seeding),
        _event(PolarAlignWsEvents.error,
            {'reason': 'axis_fit_failed', 'message': 'the fitted axis is far from the pole'}),
      )!;
      expect(folded.phase, PolarAlignStates.failed);
      expect(folded.errorReason, 'axis_fit_failed');
      expect(folded.errorMessage, contains('fitted axis'));
    });

    // #2107 the stop's name rides on the error, and never carries over to the
    // next error that has none.
    test('a stop from outside keeps stopped_by, and the next error drops it', () {
      final stopped = foldPolarAlignEvent(
        const PolarAlignLive(phase: PolarAlignStates.seeding),
        _event(PolarAlignWsEvents.error, {
          'reason': 'slew_aborted_externally',
          'message': 'the mount was stopped from the direction pad',
          'stopped_by': 'pad_stop',
        }),
      )!;
      expect(stopped.errorStoppedBy, 'pad_stop');
      final next = foldPolarAlignEvent(
        stopped,
        _event(PolarAlignWsEvents.error, {'reason': 'mount_did_not_stop', 'message': 'cut power'}),
      )!;
      expect(next.errorStoppedBy, isNull);
    });

    // #2066 an error whose run could not confirm its stop says so, and the
    // next error that does not say so drops it.
    test('stop_unconfirmed rides on the error, and the next error drops it', () {
      final unconfirmed = foldPolarAlignEvent(
        const PolarAlignLive(phase: PolarAlignStates.seeding),
        _event(PolarAlignWsEvents.error, {
          'reason': 'slew_aborted_externally',
          'message': 'stopped from the direction pad. Cut the mount\'s power now',
          'stopped_by': 'pad_stop',
          'stop_unconfirmed': true,
        }),
      )!;
      expect(unconfirmed.errorStopUnconfirmed, isTrue);
      final next = foldPolarAlignEvent(
        unconfirmed,
        _event(PolarAlignWsEvents.error, {
          'reason': 'slew_aborted_externally',
          'message': 'stopped (Stop Mount)',
          'stopped_by': 'user_request',
        }),
      )!;
      expect(next.errorStopUnconfirmed, isFalse);
    });

    test('the cause of a failed turn rides on the error, and the next error drops it', () {
      final lost = foldPolarAlignEvent(
        const PolarAlignLive(phase: PolarAlignStates.seeding),
        _event(PolarAlignWsEvents.error, {'reason': 'slew_failed', 'message': 'why', 'cause': 'connection_lost'}),
      )!;
      expect(lost.errorCause, 'connection_lost');
      final next = foldPolarAlignEvent(
        lost,
        _event(PolarAlignWsEvents.error, {'reason': 'slew_failed', 'message': 'the mount refused'}),
      )!;
      expect(next.errorCause, isNull);
    });
  });

  group('liveFromStatus', () {
    test('fully rebuilds the view — stale fields from a previous run are cleared', () {
      // A failed run's leftovers must not survive a REST resync into a new run
      // (the resync exists because the WS stream missed the started event).
      final fresh = liveFromStatus(PolarAlignStatus.fromJson(const {
        'state': 'adjusting',
        'current_error_arcmin': 5.0,
        'azimuth_adjustment_arcmin': 3.0,
        'altitude_adjustment_arcmin': 4.0,
      }));
      expect(fresh.phase, PolarAlignStates.adjusting);
      expect(fresh.totalErrorArcmin, 5.0);
      expect(fresh.errorReason, isNull);
      expect(fresh.zone, 'green', reason: "the snapshot's own error, not a previous run's zone");
      expect(fresh.consecutiveSolveFailures, 0);
      expect(fresh.iteration, 0);
    });

    test('reopening the panel after aligning keeps the Checklist step done', () {
      // The panel resyncs from REST on open; the snapshot carries the error but
      // no zone, so the green zone (and the Checklist tick) used to vanish.
      final reopened = liveFromStatus(PolarAlignStatus.fromJson(const {
        'state': 'stopped',
        'current_error_arcmin': 3.2,
      }));
      expect(polarAlignStepState(reopened), SetupStepState.done);
      expect(liveFromStatus(PolarAlignStatus.fromJson(const {'state': 'stopped', 'current_error_arcmin': 30.0})).zone,
          'yellow');
      expect(liveFromStatus(PolarAlignStatus.fromJson(const {'state': 'stopped', 'current_error_arcmin': 90.0})).zone,
          'red');
    });

    test('a null-error snapshot clears previous error values', () {
      final idle = liveFromStatus(PolarAlignStatus.fromJson(const {'state': 'idle'}));
      expect(idle.zone, isNull);
      expect(idle.totalErrorArcmin, isNull);
      expect(idle.altErrorArcmin, isNull);
      expect(idle.azErrorArcmin, isNull);
    });
  });

  group('PolarAlignStatus', () {
    test('parses a full status payload', () {
      final status = PolarAlignStatus.fromJson(const {
        'state': 'adjusting',
        'current_error_arcmin': 27.3,
        'azimuth_adjustment_arcmin': -23.4,
        'altitude_adjustment_arcmin': 14.2,
        'frames_captured': 47,
        'last_frame_id': 'live-45',
      });
      expect(status.state, PolarAlignStates.adjusting);
      expect(status.currentErrorArcmin, 27.3);
      expect(status.azimuthAdjustmentArcmin, -23.4);
      expect(status.altitudeAdjustmentArcmin, 14.2);
      expect(status.framesCaptured, 47);
      expect(status.lastFrameId, 'live-45');
      expect(status.isActive, isTrue);
    });

    test('tolerates a minimal payload and reports inactive states', () {
      final status = PolarAlignStatus.fromJson(const {'state': 'stopped'});
      expect(status.currentErrorArcmin, isNull);
      expect(status.framesCaptured, 0);
      expect(status.isActive, isFalse);
    });
  });

  group('stages', () {
    test('started carries the stage and opening state', () {
      final folded = foldPolarAlignEvent(
        const PolarAlignLive(),
        _event(PolarAlignWsEvents.started, {'state': 'seeding', 'stage': 'align'}),
      )!;
      expect(folded.phase, PolarAlignStates.seeding);
      expect(folded.stage, PolarAlignStages.align);
      expect(folded.isActive, isTrue);
      expect(
        foldPolarAlignEvent(const PolarAlignLive(), _event(PolarAlignWsEvents.started))!.stage,
        PolarAlignStages.align,
        reason: 'every run opens with the align stage',
      );
    });

    test('a new stage clears the readout of the stage before it', () {
      // The adjust loop reached green; the verify stage that follows Done must
      // not carry that green through its own solves (or a Stop from them).
      final folded = foldPolarAlignEvent(
        const PolarAlignLive(
            stage: PolarAlignStages.align,
            phase: PolarAlignStates.adjusting,
            altErrorArcmin: 0.3,
            azErrorArcmin: -0.2,
            totalErrorArcmin: 0.36,
            zone: 'green'),
        _event(PolarAlignWsEvents.stage, {'stage': 'verify', 'state': 'homing'}),
      )!;
      expect(folded.stage, PolarAlignStages.verify);
      expect(folded.phase, PolarAlignStates.homing);
      expect(folded.zone, isNull);
      expect(folded.totalErrorArcmin, isNull);
      expect(folded.altErrorArcmin, isNull);
      // The same stage's own state changes keep the readout.
      final same = foldPolarAlignEvent(
        const PolarAlignLive(stage: PolarAlignStages.verify, phase: PolarAlignStates.homing, zone: 'green'),
        _event(PolarAlignWsEvents.stage, {'stage': 'verify', 'state': 'checking'}),
      )!;
      expect(same.zone, 'green');
    });

    test('stage counts the check solves', () {
      final folded = foldPolarAlignEvent(
        const PolarAlignLive(stage: PolarAlignStages.verify, phase: PolarAlignStates.checking),
        _event(PolarAlignWsEvents.stage, {'stage': 'verify', 'state': 'checking', 'check_solves_done': 2}),
      )!;
      expect(folded.checkSolvesDone, 2);
    });

    test('checked is terminal and carries the result into the error fields', () {
      final folded = foldPolarAlignEvent(
        const PolarAlignLive(stage: PolarAlignStages.verify, phase: PolarAlignStates.checking),
        _event(PolarAlignWsEvents.checked, {
          'altitude_error_arcmin': -0.9,
          'azimuth_error_arcmin': 0.4,
          'total_error_arcmin': 0.98,
          'verdict': 'excellent',
        }),
      )!;
      expect(folded.phase, PolarAlignStates.checked);
      expect(folded.isActive, isFalse);
      expect(folded.checkResult!.verdict, 'excellent');
      expect(folded.totalErrorArcmin, 0.98);
      expect(folded.zone, 'green');
      expect(polarAlignStepState(folded), SetupStepState.done);
    });

    test('a checked event and a status check result carry the noisy flag (#2082)', () {
      final noisy = foldPolarAlignEvent(
        const PolarAlignLive(stage: PolarAlignStages.verify, phase: PolarAlignStates.checking),
        _event(PolarAlignWsEvents.checked, {'total_error_arcmin': 0.98, 'verdict': 'excellent', 'noisy': true}),
      )!;
      expect(noisy.checkResult!.noisy, isTrue);
      final steady = foldPolarAlignEvent(
        const PolarAlignLive(stage: PolarAlignStages.verify, phase: PolarAlignStates.checking),
        _event(PolarAlignWsEvents.checked, {'total_error_arcmin': 0.98, 'verdict': 'excellent'}),
      )!;
      expect(steady.checkResult!.noisy, isFalse, reason: 'an older daemon sends no key');
      final fromStatus = liveFromStatus(PolarAlignStatus.fromJson(const {
        'state': 'checked',
        'check_result': {'total_error_arcmin': 0.98, 'verdict': 'excellent', 'noisy': true},
      }));
      expect(fromStatus.checkResult!.noisy, isTrue);
    });

    test('progress carries the stage; an older daemon leaves it null', () {
      final fine = foldPolarAlignEvent(
        const PolarAlignLive(),
        _event(PolarAlignWsEvents.progress, {'stage': 'align', 'total_error_arcmin': 70.0}),
      )!;
      expect(fine.stage, PolarAlignStages.align);
      final old = foldPolarAlignEvent(
        const PolarAlignLive(),
        _event(PolarAlignWsEvents.progress, {'total_error_arcmin': 70.0}),
      )!;
      expect(old.stage, isNull);
    });

    test('each progress event says the readout caution afresh; a snapshot carries it too (#2072)', () {
      final weak = foldPolarAlignEvent(
        const PolarAlignLive(phase: PolarAlignStates.seeding),
        _event(PolarAlignWsEvents.progress, {'total_error_arcmin': 4.0, 'readout_caution': 'altitude_weak'}),
      )!;
      expect(weak.readoutCaution, PolarAlignReadoutCautions.altitudeWeak);
      final again = foldPolarAlignEvent(
        weak,
        _event(PolarAlignWsEvents.progress, {'total_error_arcmin': 3.0, 'readout_caution': 'altitude_weak'}),
      )!;
      expect(again.readoutCaution, PolarAlignReadoutCautions.altitudeWeak);
      expect(again.totalErrorArcmin, 3.0);
      final sound = foldPolarAlignEvent(
        again,
        _event(PolarAlignWsEvents.progress, {'total_error_arcmin': 2.0, 'readout_caution': null}),
      )!;
      expect(sound.readoutCaution, isNull, reason: 'a new seed with a sound readout clears it');
      expect(
        liveFromStatus(PolarAlignStatus.fromJson(const {'state': 'adjusting', 'readout_caution': 'altitude_weak'}))
            .readoutCaution,
        PolarAlignReadoutCautions.altitudeWeak,
      );
      expect(liveFromStatus(PolarAlignStatus.fromJson(const {'state': 'adjusting'})).readoutCaution, isNull);
    });

    test('a shifted readout counts no more until Measure again starts the first stage afresh', () {
      const before = PolarAlignLive(
        phase: PolarAlignStates.adjusting,
        stage: PolarAlignStages.align,
        totalErrorArcmin: 2.3,
        zone: 'green',
        measuringPoint: 3,
      );
      expect(before.shifted, isFalse);
      final shifted = foldPolarAlignEvent(
        before,
        _event(PolarAlignWsEvents.progress, {
          'iteration': 14,
          'stage': 'align',
          'total_error_arcmin': 2.3,
          'zone': null,
          'readout_caution': 'mount_shifted',
        }),
      )!;
      expect(shifted.shifted, isTrue);
      expect(shifted.zone, isNull, reason: 'an earlier green does not stay');
      expect(shifted.copyWith(phase: PolarAlignStates.paused).shifted, isTrue, reason: 'a photo that did not solve');

      final again = foldPolarAlignEvent(
        shifted,
        _event(PolarAlignWsEvents.stage, {'stage': 'align', 'state': 'homing'}),
      )!;
      expect(again.shifted, isFalse);
      expect(again.totalErrorArcmin, isNull, reason: 'the number that counts no more is gone');
      expect(again.zone, isNull);
      expect(again.measuringPoint, isNull, reason: 'the mount turns back before its first point');

      final read = liveFromStatus(
        PolarAlignStatus.fromJson(const {
          'state': 'adjusting',
          'stage': 'align',
          'current_error_arcmin': 2.3,
          'readout_caution': 'mount_shifted',
        }),
      );
      expect(read.shifted, isTrue, reason: 'an app opened after it');
    });

    test("a spoiled run stays spoiled after its end, until a check or a new run", () {
      const spoiled = PolarAlignLive(
        phase: PolarAlignStates.adjusting,
        stage: PolarAlignStages.align,
        totalErrorArcmin: 2.3,
        zone: 'green',
        readoutCaution: PolarAlignReadoutCautions.mountShifted,
      );
      for (final end in [
        _event(PolarAlignWsEvents.stopped),
        _event(PolarAlignWsEvents.error, {'reason': 'internal_error'}),
      ]) {
        final ended = foldPolarAlignEvent(spoiled, end)!;
        expect((ended.spoiled, ended.shifted), (true, false), reason: end.type);
        expect(foldPolarAlignEvent(ended, _event(PolarAlignWsEvents.started, {'state': 'seeding'}))!.spoiled, isFalse);
      }
      const result = {'altitude_error_arcmin': 1.0, 'azimuth_error_arcmin': 2.0, 'total_error_arcmin': 2.2};
      expect(
        foldPolarAlignEvent(
          spoiled,
          _event(PolarAlignWsEvents.stage, {'stage': 'verify', 'state': 'homing', 'check_result': result}),
        )!.spoiled,
        isFalse,
        reason: 'the event in which the check began was missed',
      );
      expect(foldPolarAlignEvent(spoiled, _event(PolarAlignWsEvents.checked, result))!.spoiled, isFalse);
    });

    test('the status says how many solves the check takes, and whether the mount turned cleanly', () {
      const result = {'altitude_error_arcmin': 1.0, 'azimuth_error_arcmin': 2.0, 'total_error_arcmin': 2.2};
      final four = liveFromStatus(PolarAlignStatus.fromJson(const {
        'state': 'checking',
        'stage': 'verify',
        'check_solves_done': 3,
        'check_solves_total': 4,
      }));
      expect((four.checkSolvesDone, four.checkSolvesTotal), (3, 4));
      expect(liveFromStatus(PolarAlignStatus.fromJson(const {'state': 'checking'})).checkSolvesTotal, 3,
          reason: 'an older rig');
      expect(PolarAlignCheckResult.fromJson(const {...result, 'turn_not_clean': true}).turnNotClean, isTrue);
      expect(PolarAlignCheckResult.fromJson(result).turnNotClean, isFalse);
    });

    test('a camera that moved in its mounting is on each reading, on the result and on the status (#2519)', () {
      final reading = foldPolarAlignEvent(
        const PolarAlignLive(phase: PolarAlignStates.seeding, stage: 'align'),
        _event(PolarAlignWsEvents.progress, {'iteration': 0, 'total_error_arcmin': 6.0, 'measurement_camera_moves': true}),
      )!;
      expect((reading.measurementCameraMoves, reading.rough), (true, true));
      final next = foldPolarAlignEvent(reading, _event(PolarAlignWsEvents.progress, {'iteration': 0, 'total_error_arcmin': 6.0}))!;
      expect(next.measurementCameraMoves, isFalse, reason: 'each reading says it afresh');
      final fromStatus = liveFromStatus(PolarAlignStatus.fromJson(const {'state': 'adjusting', 'measurement_camera_moves': true}));
      expect(fromStatus.measurementCameraMoves, isTrue);
      const result = {'altitude_error_arcmin': 1.0, 'azimuth_error_arcmin': 2.0, 'total_error_arcmin': 2.2, 'total_sigma_arcmin': 0.1};
      final moved = PolarAlignCheckResult.fromJson(const {...result, 'camera_moves': true});
      expect(polarCheckVerdict(moved), polarNotRated);
      expect(PolarAlignLive(phase: PolarAlignStates.checked, checkResult: moved).rough, isTrue);
      expect(polarCheckVerdict(PolarAlignCheckResult.fromJson(result)), 'very_good');
    });

    test('the status snapshot hydrates stage, solves and the check result', () {
      final live = liveFromStatus(PolarAlignStatus.fromJson(const {
        'state': 'checked',
        'stage': 'verify',
        'check_solves_done': 3,
        'current_error_arcmin': 0.98,
        'check_result': {'total_error_arcmin': 0.98, 'verdict': 'excellent'},
      }));
      expect(live.stage, PolarAlignStages.verify);
      expect(live.checkSolvesDone, 3);
      expect(live.checkResult!.verdict, 'excellent');
      final homing = liveFromStatus(PolarAlignStatus.fromJson(const {'state': 'homing'}));
      expect(homing.isActive, isTrue);
    });

    test('a stage event carries the verify verdict as soon as the rig has it, with the mount still going Home', () {
      const checking = PolarAlignLive(
          stage: PolarAlignStages.verify, phase: PolarAlignStates.checking, checkSolvesDone: 2);
      final folded = foldPolarAlignEvent(
        checking,
        _event(PolarAlignWsEvents.stage, {
          'stage': 'verify',
          'state': 'homing',
          'check_solves_done': 3,
          'check_solves_total': 3,
          'check_result': {
            'altitude_error_arcmin': -0.4,
            'azimuth_error_arcmin': 0.3,
            'total_error_arcmin': 0.5,
            'total_sigma_arcmin': 0.2,
            'verdict': 'excellent',
          },
        }),
      )!;
      expect(folded.phase, PolarAlignStates.homing);
      expect(folded.isActive, isTrue, reason: 'the mount is still on its way Home');
      expect(folded.checkResult!.totalErrorArcmin, 0.5);
      expect(folded.checkResult!.verdict, 'excellent');
      expect((folded.altErrorArcmin, folded.azErrorArcmin, folded.totalErrorArcmin), (-0.4, 0.3, 0.5));
      expect(folded.totalSigmaArcmin, 0.2);
      expect(folded.zone, 'green');
      expect(polarFlowStep(folded), PolarFlowStep.returningHome);
      // A later stage event without the verdict keeps it.
      final still = foldPolarAlignEvent(
        folded,
        _event(PolarAlignWsEvents.stage, {'stage': 'verify', 'state': 'homing', 'check_solves_done': 3}),
      )!;
      expect(still.checkResult!.verdict, 'excellent');
      expect(still.totalErrorArcmin, 0.5);
    });

    test('before the verdict, going Home after Done has no result and no readout', () {
      final folded = foldPolarAlignEvent(
        const PolarAlignLive(
            stage: PolarAlignStages.align, phase: PolarAlignStates.adjusting, totalErrorArcmin: 0.4, zone: 'green'),
        _event(PolarAlignWsEvents.stage, {'stage': 'verify', 'state': 'homing', 'check_solves_done': 0}),
      )!;
      expect(folded.checkResult, isNull);
      expect(folded.totalErrorArcmin, isNull);
      expect(polarFlowStep(folded), PolarFlowStep.goingHome);
    });

    test('checked ends the run with the mount back Home: the verdict stays, nothing runs', () {
      const returning = PolarAlignLive(
        stage: PolarAlignStages.verify,
        phase: PolarAlignStates.homing,
        checkSolvesDone: 3,
        checkResult: PolarAlignCheckResult(altErrorArcmin: -0.4, azErrorArcmin: 0.3, totalErrorArcmin: 0.5),
      );
      final folded = foldPolarAlignEvent(
        returning,
        _event(PolarAlignWsEvents.checked, {
          'altitude_error_arcmin': -0.4,
          'azimuth_error_arcmin': 0.3,
          'total_error_arcmin': 0.5,
          'verdict': 'excellent',
        }),
      )!;
      expect(folded.phase, PolarAlignStates.checked);
      expect(folded.isActive, isFalse);
      expect(folded.checkResult!.verdict, 'excellent');
      expect(polarFlowStep(folded), PolarFlowStep.result);
    });

    test('a seed frame says which point of the measurement is being taken; a new run forgets it', () {
      expect(polarMeasuringPoint('seed-a-1'), 1);
      expect(polarMeasuringPoint('seed-b-2'), 2);
      expect(polarMeasuringPoint('seed-c'), 3);
      expect(polarMeasuringPoint('live-4'), isNull);
      expect(polarMeasuringPoint('check-2-1'), isNull);
      expect(polarMeasuringPoint(null), isNull);
      final second = foldPolarAlignEvent(
        const PolarAlignLive(phase: PolarAlignStates.seeding),
        _event(PolarAlignWsEvents.frameStarted, {'frame_id': 'seed-b-1', 'exposure_seconds': 1.0}),
      )!;
      expect(second.measuringPoint, 2);
      expect(foldPolarAlignEvent(second, _event(PolarAlignWsEvents.started))!.measuringPoint, isNull);
      final hydrated = liveFromStatus(PolarAlignStatus.fromJson(const {'state': 'seeding', 'last_frame_id': 'seed-a-1'}));
      expect(hydrated.measuringPoint, 1);
    });

    test('Done on the result leaves it until a new run or another result', () {
      final c = ProviderContainer();
      addTearDown(c.dispose);
      final live = c.read(polarAlignLiveProvider.notifier);
      PolarAlignStatus checked(double total) => PolarAlignStatus.fromJson({
            'state': 'checked',
            'stage': 'verify',
            'current_error_arcmin': total,
            'check_result': {'total_error_arcmin': total, 'verdict': 'excellent'},
          });
      live.hydrateFromStatus(checked(0.5));
      expect(polarFlowStep(c.read(polarAlignLiveProvider)), PolarFlowStep.result);

      live.dismissResult();
      expect(polarFlowStep(c.read(polarAlignLiveProvider)), PolarFlowStep.ready);
      expect(c.read(polarAlignLiveProvider).checkResult, isNotNull, reason: 'the Setup checklist still reads it');
      expect(polarAlignStepState(c.read(polarAlignLiveProvider)), SetupStepState.done);

      // The panel opens again and reads the same result from the rig: still left.
      live.hydrateFromStatus(checked(0.5));
      expect(polarFlowStep(c.read(polarAlignLiveProvider)), PolarFlowStep.ready);
      // A result this screen has not shown: shown.
      live.hydrateFromStatus(checked(0.8));
      expect(polarFlowStep(c.read(polarAlignLiveProvider)), PolarFlowStep.result);
      // Dismissing does nothing outside a result.
      live.hydrateFromStatus(PolarAlignStatus.fromJson(const {'state': 'adjusting'}));
      live.dismissResult();
      expect(c.read(polarAlignLiveProvider).resultDismissed, isFalse);
    });
  });
}
