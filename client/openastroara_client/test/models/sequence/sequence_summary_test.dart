import 'package:flutter_test/flutter_test.dart';
import 'package:openastroara/models/sequence/sequence_summary.dart';

void main() {
  test('stop after frame parses and follows a progress frame (#1557)', () {
    expect(SequenceRunStateInfo.fromJson(const {}).stopAfterFrame, isFalse);
    final info = SequenceRunStateInfo.fromJson(const {'stop_after_frame': true});
    expect(info.stopAfterFrame, isTrue);
    expect(info.applyWsProgress(const {}).stopAfterFrame, isTrue);
    expect(info.applyWsProgress(const {'stop_after_frame': false}).stopAfterFrame, isFalse);
  });

  group('the turn of the camera a run waits for (#2344)', () {
    const turn = {
      'target_name': 'M 31',
      'position_angle_deg': 35,
      'camera_angle_deg': 2.6,
      'turn_deg': 32.4,
      'tolerance_deg': 1.5,
      'rotator_not_connected': true,
    };

    test('is read with its target, angles and rotator', () {
      final read = SequenceRunStateInfo.fromJson(const {'camera_turn': turn}).cameraTurn!;
      expect((read.targetName, read.positionAngleDeg, read.cameraAngleDeg), ('M 31', 35, 2.6));
      expect((read.turnDeg, read.toleranceDeg, read.rotatorNotConnected), (32.4, 1.5, true));
    });

    test('an older daemon sends none, and one without its angles is none', () {
      expect(SequenceRunStateInfo.fromJson(const {}).cameraTurn, isNull);
      expect(SequenceRunStateInfo.fromJson(const {'camera_turn': {'target_name': 'M 31'}}).cameraTurn, isNull);
    });

    test('an event sets it, takes it back with null, and keeps it when it says nothing', () {
      const before = SequenceRunStateInfo();
      final asked = before.applyWsProgress(const {'camera_turn': turn});
      expect(asked.cameraTurn?.turnDeg, 32.4);
      expect(asked, isNot(before), reason: 'a new question is a new state');
      expect(asked.applyWsProgress(const {}).cameraTurn?.turnDeg, 32.4);
      expect(asked.applyWsProgress(const {'camera_turn': null}).cameraTurn, isNull);
    });
  });

  group('the run state\'s meridian flip (#1597)', () {
    const flip = {'expected_utc': '2026-11-09T10:30:00+00:00', 'state': 'due_at', 'target': 'M 31'};

    test('parses the time, state and target', () {
      final info = SequenceRunStateInfo.fromJson({'meridian_flip': flip}).meridianFlip!;
      expect(info.expectedUtc, DateTime.utc(2026, 11, 9, 10, 30));
      expect(info.state, 'due_at');
      expect(info.target, 'M 31');
    });

    test('a run state without one has none', () {
      expect(SequenceRunStateInfo.fromJson(const {}).meridianFlip, isNull);
    });

    test('a progress frame replaces it, clears it with null, and keeps it when omitted', () {
      final info = SequenceRunStateInfo.fromJson({'meridian_flip': flip});
      final moved = info.applyWsProgress({'meridian_flip': {'state': 'flipping'}});
      expect(moved.meridianFlip!.state, 'flipping');
      expect(info.applyWsProgress({'meridian_flip': null}).meridianFlip, isNull);
      expect(info.applyWsProgress(const {}).meridianFlip!.state, 'due_at');
    });
  });

  group('the meridian wait\'s seconds left (#1747)', () {
    test('parse, and a wait needs the code and the seconds together', () {
      final wait = SequenceRunStateInfo.fromJson(const {'reason_code': 'meridian', 'meridian_wait_seconds_left': 272});
      expect(wait.meridianWaitLeft, 272);
      expect(SequenceRunStateInfo.fromJson(const {'reason_code': 'meridian'}).meridianWaitLeft, isNull,
          reason: 'an older daemon: no seconds, no wait');
      expect(SequenceRunStateInfo.fromJson(const {'reason_code': 'meridian_refused'}).meridianWaitLeft, isNull);
    });

    test('a progress frame updates them, clears them with null, and keeps them when omitted', () {
      final wait = SequenceRunStateInfo.fromJson(const {'reason_code': 'meridian', 'meridian_wait_seconds_left': 272});
      expect(wait.applyWsProgress(const {'meridian_wait_seconds_left': 271}).meridianWaitLeft, 271);
      expect(wait.applyWsProgress(const {'reason_code': null, 'meridian_wait_seconds_left': null}).meridianWaitSecondsLeft, isNull);
      expect(wait.applyWsProgress(const {}).meridianWaitLeft, 272);
      expect(wait.applyWsProgress(const {'meridian_wait_seconds_left': 271}), isNot(wait), reason: 'a new count is a new state');
    });
  });

  group('SequenceRunState.fromWire', () {
    test('parses every state by its daemon wire name (lowercased enum name)',
        () {
      // The daemon lower-cases the whole C# enum name, so multi-word states
      // arrive with no separators — pausedawaitinguser, not
      // paused_awaiting_user. Round-trip every value through that convention.
      for (final s in SequenceRunState.values) {
        expect(SequenceRunState.fromWire(s.name.toLowerCase()), s);
      }
      expect(
        SequenceRunState.fromWire('pausedawaitinguser'),
        SequenceRunState.pausedAwaitingUser,
        reason: 'the §58.12 state is one word on the wire',
      );
    });

    test('unknown or non-string wire values degrade to null', () {
      expect(SequenceRunState.fromWire('paused_awaiting_user'), isNull,
          reason: 'snake_case is NOT the wire form for this enum');
      expect(SequenceRunState.fromWire('warpspeed'), isNull);
      expect(SequenceRunState.fromWire(3), isNull);
      expect(SequenceRunState.fromWire(null), isNull);
    });
  });

  group('SequenceRunState flags', () {
    test('pausedAwaitingUser is active and paused-flavored', () {
      expect(SequenceRunState.pausedAwaitingUser.isActive, isTrue,
          reason: 'the suspended worker still owns the run — Start must not '
              'reappear and the sequence file stays edit-locked');
      expect(SequenceRunState.pausedAwaitingUser.isAnyPaused, isTrue);
      expect(SequenceRunState.paused.isAnyPaused, isTrue);
      expect(SequenceRunState.running.isAnyPaused, isFalse);
      expect(SequenceRunState.failed.isAnyPaused, isFalse);
    });
  });

  test('two run states that differ only in the flip or in stop after frame are not equal (#1589)', () {
    SequenceRunStateInfo info({Map<String, dynamic>? flip, bool stop = false}) =>
        SequenceRunStateInfo.fromJson({
          'sequence_id': 's',
          'meridian_flip': flip,
          'stop_after_frame': stop,
        });
    final due = {'state': 'due_at', 'expected_utc': '2026-12-16T02:44:00Z', 'target': 'M 31'};
    final base = info(flip: due);
    expect(info(flip: {...due}), base);
    expect(info(flip: {...due}).hashCode, base.hashCode);
    expect(info(flip: {...due, 'state': 'flipping'}), isNot(base));
    expect(info(flip: {...due, 'expected_utc': '2026-12-16T02:45:00Z'}), isNot(base));
    expect(info(flip: {...due, 'target': 'M 33'}), isNot(base));
    expect(info(), isNot(base));
    expect(info(flip: due, stop: true), isNot(base));
  });

  test('an unconfirmed flip is read from the state and from a live frame, and an older daemon keeps it false (#1589)', () {
    final state = SequenceRunStateInfo.fromJson(const {'meridian_flip_unconfirmed': true});
    expect(state.meridianFlipUnconfirmed, isTrue);
    expect(SequenceRunStateInfo.fromJson(const {}).meridianFlipUnconfirmed, isFalse);
    expect(state, isNot(const SequenceRunStateInfo()));
    expect(state.applyWsProgress(const {'state': 'paused'}).meridianFlipUnconfirmed, isTrue);
    expect(state.applyWsProgress(const {'meridian_flip_unconfirmed': false}).meridianFlipUnconfirmed, isFalse);
  });

  test('flats that Ara started are read from the state, a live frame keeps that, and an older daemon has none (#1185)', () {
    final state = SequenceRunStateInfo.fromJson(const {'gives_way': true});
    expect(state.givesWay, isTrue);
    expect(SequenceRunStateInfo.fromJson(const {}).givesWay, isFalse);
    expect(state, isNot(const SequenceRunStateInfo()));
    expect(state.applyWsProgress(const {'state': 'paused'}).givesWay, isTrue);
  });

  group('SequenceRunStateInfo estimated seconds (#1068)', () {
    test('a progress frame keeps the frames filed so far, and takes a new count when it brings one', () {
      const info = SequenceRunStateInfo(framesCaptured: 8);
      expect(info.applyWsProgress({'instructions_completed': 2}).framesCaptured, 8);
      expect(info.applyWsProgress({'frames_captured': 9}).framesCaptured, 9);
    });

    test('parses the daemon estimate from run state and keeps it on WS frames',
        () {
      final info = SequenceRunStateInfo.fromJson({
        'sequence_id': 's',
        'run_id': 'r',
        'state': 'running',
        'instructions_completed': 1,
        'instructions_total': 10,
        'estimated_total_seconds': 1215.0,
        'estimated_remaining_seconds': 1100,
      });
      expect(info.estimatedTotalSeconds, 1215);
      expect(info.estimatedRemainingSeconds, 1100);
      final next = info.applyWsProgress({
        'instructions_completed': 2,
        'estimated_remaining_seconds': 980.5,
      });
      expect(next.estimatedTotalSeconds, 1215, reason: 'kept when omitted');
      expect(next.estimatedRemainingSeconds, 980.5);
      expect(SequenceRunStateInfo.fromJson(const {}).estimatedTotalSeconds,
          isNull, reason: 'null until the run tree has loaded');
    });

    test('a progress frame carries the current instruction and target', () {
      // Rig night 2026-10-18: the Run tab read "Run started" for the 4.7 min
      // the camera cooled, because the description only came by REST.
      const info = SequenceRunStateInfo(
        state: SequenceRunState.running,
        currentInstructionDescription: 'Run started',
        currentTargetName: null,
      );
      final cooling = info.applyWsProgress({
        'current_instruction_description': 'Cooling camera to -10 °C',
        'current_target_name': 'Helix Nebula',
      });
      expect(cooling.currentInstructionDescription, 'Cooling camera to -10 °C');
      expect(cooling.currentTargetName, 'Helix Nebula');
      final older = cooling.applyWsProgress({'instructions_completed': 1});
      expect(older.currentInstructionDescription, 'Cooling camera to -10 °C',
          reason: 'an older daemon omits it: keep the last known');
      expect(older.currentTargetName, 'Helix Nebula');
    });

    test('the running instruction\'s fraction: read, updated, cleared by the next step, kept when omitted', () {
      final info = SequenceRunStateInfo.fromJson({'state': 'running', 'current_instruction_progress': 0.25});
      expect(info.currentInstructionProgress, 0.25);
      final later = info.applyWsProgress({'current_instruction_progress': 0.6});
      expect(later.currentInstructionProgress, 0.6);
      expect(later.applyWsProgress({'instructions_completed': 3}).currentInstructionProgress, 0.6,
          reason: 'an older daemon omits it: keep the last known');
      expect(later.applyWsProgress({'current_instruction_progress': null}).currentInstructionProgress, isNull,
          reason: 'the next step reports none yet: the bar goes');
      expect(info == later, isFalse, reason: 'a new fraction notifies watchers');
    });
  });

  test('run states differing only in frames captured are not equal', () {
    // A poll that only files another frame must still notify its watchers
    // (Simple Mode's "Stop after this frame" waits on exactly that).
    const a = SequenceRunStateInfo(sequenceId: 's', framesCaptured: 23);
    const b = SequenceRunStateInfo(sequenceId: 's', framesCaptured: 24);
    expect(a == b, isFalse);
    expect(a.hashCode == b.hashCode, isFalse);
  });

  test('a new run takes no start or end over from the one before it (#2502)', () {
    final before = SequenceRunStateInfo(
      runId: 'r1',
      state: SequenceRunState.completed,
      startedUtc: DateTime.utc(2026, 12, 15, 20),
      completedUtc: DateTime.utc(2026, 12, 15, 22),
    );
    final again = before.applyWsProgress(const {'run_id': 'r2', 'state': 'running'});
    expect(again.startedUtc, isNull);
    expect(again.completedUtc, isNull);
    for (final same in [const {'run_id': 'r1'}, const <String, dynamic>{}]) {
      expect(before.applyWsProgress(same).startedUtc, before.startedUtc);
      expect(before.applyWsProgress(same).completedUtc, before.completedUtc);
    }
  });
}
