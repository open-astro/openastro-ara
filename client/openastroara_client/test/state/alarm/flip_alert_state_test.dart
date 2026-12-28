import 'dart:async';

import 'package:clock/clock.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openastroara/state/alarm/flip_alert_state.dart';
import 'package:openastroara/state/alarm/safety_alarm_state.dart';
import 'package:openastroara/state/sequencer/sequence_list_state.dart';
import 'package:openastroara/state/settings/notifications_settings_state.dart';

import '../../support/flip_alert_rig.dart';
import '../../support/section_load.dart';

/// A player whose sound never gets ready, as with a sound server that hangs.
class _Slow extends RecordingPlayer {
  @override
  Future<void> playLoop(String assetPath) async {
    await super.playLoop(assetPath);
    await Completer<void>().future;
  }

  bool gone = false;
  @override
  void dispose() => gone = true;
}

/// #1589 — the alert before a flip on a profile with no confirmed flip. On the
/// rig night of 2026-12-15 the mount moved 10 min 36 s after it was announced.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  /// Lets Riverpod pass its changes on, with no time gone by.
  void settle(FakeAsync async) {
    for (var i = 0; i < 4; i++) {
      async.elapse(Duration.zero);
    }
  }

  void run(
    void Function(FakeAsync async, FlipRig rig, ProviderContainer c) body, {
    bool linkUp = true,
    bool companion = false,
    RecordingPlayer? player,
    void Function(FlipRig rig)? before,
  }) => fakeAsync((async) {
    final rig = FlipRig(linkUp: linkUp, companion: companion, player: player);
    before?.call(rig);
    final c = ProviderContainer(overrides: rig.overrides);
    c.listen(flipAlertProvider, (_, _) {});
    settle(async);
    body(async, rig, c);
    c.dispose();
    settle(async);
  });

  Duration left(ProviderContainer c) => c.read(flipAlertProvider)!.movesAt!.difference(clock.now());

  Future<void> act(ProviderContainer c, FlipAlertAction a) => c.read(flipAlertProvider.notifier).act(a);

  test('an announced flip raises the alert with the time to the move, and rings after the delay', () {
    run((async, rig, c) {
      rig.frame(left: 636);
      settle(async);
      final alert = c.read(flipAlertProvider)!;
      expect((alert.sequenceId, alert.runId, alert.stage), ('seq-1', 'run-1', FlipAlertStage.coming));
      expect(left(c), const Duration(minutes: 10, seconds: 36));
      async.elapse(const Duration(seconds: 4));
      expect(rig.player.calls, isEmpty);
      async.elapse(const Duration(seconds: 1));
      expect(rig.player.calls, ['play audio/alarm_beeps.wav']);
      expect(rig.haptics.on, isFalse);
    });
  });

  test('a phone vibrates with the sound', () {
    run(companion: true, (async, rig, c) {
      rig.frame();
      async.elapse(const Duration(seconds: 6));
      expect(rig.haptics.on, isTrue);
      unawaited(act(c, FlipAlertAction.keepGoing));
      settle(async);
      expect(rig.haptics.on, isFalse);
    });
  });

  test('the alert comes for a run that is not the one the Sequencer has selected', () {
    run((async, rig, c) {
      c.read(selectedSequenceIdProvider.notifier).select('another-plan');
      rig.frame(id: 'seq-1');
      settle(async);
      expect(c.read(flipAlertProvider)?.sequenceId, 'seq-1');
    });
  });

  test('an app that connects in the middle of the wait alerts with the time that is left', () {
    run(linkUp: false, before: (rig) => rig.runs('seq-1', left: 323), (async, rig, c) {
      expect(rig.sequences.lists, 0);
      rig.link(c, true);
      settle(async);
      expect(c.read(flipAlertProvider)?.sequenceId, 'seq-1');
      expect(left(c), const Duration(minutes: 5, seconds: 23));
    });
  });

  test('a read that a newer frame overtook raises nothing', () {
    run(linkUp: false, before: (rig) => rig.runs('seq-1', left: 2), (async, rig, c) {
      final gate = rig.sequences.listGate = Completer<void>();
      rig.link(c, true);
      settle(async);
      rig.frame(flag: false, left: null); // the mount moves
      settle(async);
      gate.complete();
      settle(async);
      expect(c.read(flipAlertProvider), isNull);
    });
  });

  test('a minute of frames is one alert and one sound, and an answered one stays away', () {
    run((async, rig, c) {
      var raised = 0;
      c.listen(flipAlertProvider, (was, now) => raised += was == null && now != null ? 1 : 0);
      for (var s = 636; s > 576; s--) {
        rig.frame(left: s);
        async.elapse(const Duration(seconds: 1));
      }
      expect(raised, 1);
      expect(rig.player.calls, hasLength(1));

      unawaited(act(c, FlipAlertAction.keepGoing));
      settle(async);
      expect(c.read(flipAlertProvider), isNull);
      expect(rig.player.ringing, isFalse);

      // More frames, then a lost link and a new read of the same flip.
      rig.frame(left: 576);
      async.elapse(const Duration(seconds: 1));
      rig.link(c, false);
      async.elapse(const Duration(seconds: 20));
      rig.runs('seq-1', left: 555);
      rig.link(c, true);
      async.elapse(const Duration(seconds: 10));
      expect(raised, 1);
      expect(rig.player.calls, hasLength(2), reason: 'one play, one stop');
      expect(rig.sequences.stops, isEmpty);

      // The next target's flip.
      rig.frame(flag: false, left: null);
      settle(async);
      rig.frame(left: 723);
      settle(async);
      expect(raised, 2);
      expect(left(c), const Duration(minutes: 12, seconds: 3));
    });
  });

  test('an answered flip that ended while the link was down does not hide the next one', () {
    run((async, rig, c) {
      rig.frame(left: 60);
      settle(async);
      unawaited(act(c, FlipAlertAction.keepGoing));
      rig.link(c, false);
      async.elapse(const Duration(hours: 1));
      rig.runs('seq-1', left: 723);
      rig.link(c, true);
      settle(async);
      expect(left(c), const Duration(minutes: 12, seconds: 3));
    });
  });

  for (final answered in [true, false]) {
    test('frames sent again after a long gap neither raise nor set back ${answered ? 'an answered flip' : 'the count'}', () {
      run((async, rig, c) {
        rig.frame(left: 636);
        settle(async);
        if (answered) unawaited(act(c, FlipAlertAction.keepGoing));
        var raised = 0;
        c.listen(flipAlertProvider, (was, now) => raised += was == null && now != null ? 1 : 0);
        rig.link(c, false);
        async.elapse(const Duration(minutes: 6));
        rig.runs('seq-1', left: 276);
        rig.link(c, true);
        for (var s = 635; s >= 277; s--) {
          rig.frame(left: s, replayed: true);
        }
        settle(async);
        if (!answered) expect(left(c), const Duration(seconds: 276));
        async.elapse(const Duration(seconds: 1));
        rig.frame(left: 275);
        settle(async);
        expect(raised, 0);
        expect(c.read(flipAlertProvider), answered ? isNull : isNotNull);
        if (!answered) expect(left(c), const Duration(seconds: 275));
      });
    });
  }

  test('a flip that ended in the gap frees the alert for the next one, which the rig then tells', () {
    run((async, rig, c) {
      rig.frame(left: 60);
      settle(async);
      unawaited(act(c, FlipAlertAction.keepGoing));
      rig.link(c, false);
      async.elapse(const Duration(minutes: 4));
      rig.runs('seq-1', left: 100);
      rig.link(c, true);
      rig.frame(left: 1, replayed: true);
      rig.frame(flag: false, left: null, replayed: true);
      rig.frame(left: 101, replayed: true);
      settle(async);
      expect(left(c), const Duration(seconds: 100));
    });
  });

  test('a paused run keeps the alert, its count and its sound', () {
    run((async, rig, c) {
      rig.frame(left: 576);
      async.elapse(const Duration(seconds: 5));
      for (final state in ['paused', 'pausedawaitinguser']) {
        rig.frame(type: 'sequence.paused', state: state, left: 560);
        settle(async);
        expect(left(c), const Duration(seconds: 560));
        expect(rig.player.ringing, isTrue);
      }
      // A hold for a mount that stopped tracking takes the seconds away.
      async.elapse(const Duration(seconds: 1));
      rig.frame(state: 'pausedawaitinguser', left: null);
      settle(async);
      expect(left(c), const Duration(seconds: 559));
    });
  });

  for (final (what, send) in <(String, void Function(FlipRig))>[
    ('the mount moves or the flip is refused', (r) => r.frame(flag: false, left: null)),
    ('the run is stopped elsewhere', (r) => r.frame(type: 'sequence.stopped', state: 'stopped', flag: false, left: null)),
    ('the run ends without the flag in its frame', (r) => r.send('sequence.aborted', {'sequence_id': 'seq-1', 'run_id': 'run-1'})),
  ]) {
    test('the alert and its sound go when $what', () {
      run((async, rig, c) {
        rig.frame();
        async.elapse(const Duration(seconds: 6));
        expect(rig.player.ringing, isTrue);
        send(rig);
        settle(async);
        expect(c.read(flipAlertProvider), isNull);
        expect(rig.player.ringing, isFalse);
      });
    });
  }

  test('a run that ended while the link was down takes its alert with it', () {
    run((async, rig, c) {
      rig.frame();
      settle(async);
      rig.link(c, false);
      settle(async);
      expect(c.read(flipAlertProvider), isNotNull, reason: 'the mount still moves');
      rig.link(c, true); // no active run in the list
      settle(async);
      expect(c.read(flipAlertProvider), isNull);
    });
  });

  test('frames without the flag, from an older daemon, raise nothing', () {
    run((async, rig, c) {
      rig.send('sequence.progress', {
        'sequence_id': 'seq-1',
        'run_id': 'run-1',
        'reason_code': 'meridian',
        'meridian_wait_seconds_left': 636,
      });
      settle(async);
      expect(c.read(flipAlertProvider), isNull);
    });
  });

  test('with Sound alert off the alert shows and stays silent', () {
    run((async, rig, c) {
      unawaited(loadSection(c, notificationsSettingsProvider, 'notifications'));
      async.elapse(const Duration(seconds: 1));
      c.read(notificationsSettingsProvider.notifier).setSoundAlert(false);
      expect(c.read(notificationsSettingsProvider).value?.soundAlert, isFalse);
      rig.frame();
      async.elapse(const Duration(seconds: 30));
      expect(c.read(flipAlertProvider), isNotNull);
      expect(rig.player.calls, isEmpty);
    });
  });

  test('Keep going reaches a player that still waits for its sound', () {
    final player = _Slow();
    run(player: player, (async, rig, c) {
      rig.frame();
      async.elapse(const Duration(seconds: 5));
      expect(player.ringing, isTrue);
      unawaited(act(c, FlipAlertAction.keepGoing));
      settle(async);
      expect(player.ringing, isFalse);
    });
  });

  test('a player that still waits for its sound goes with the alert', () {
    final player = _Slow();
    run(player: player, (async, rig, c) {
      rig.frame();
      async.elapse(const Duration(seconds: 5));
      expect(player.ringing, isTrue);
      c.dispose();
      settle(async);
      expect(player.ringing, isFalse);
      expect(player.gone, isTrue);
    });
  });

  test('silencing the safety alarm leaves the flip alert ringing, and the other way round', () {
    run((async, rig, c) {
      final safetyPlayer = RecordingPlayer();
      c.read(safetyAlarmProvider.notifier).playerFactory = () => safetyPlayer;
      rig.frame();
      async.elapse(const Duration(seconds: 5));
      expect(rig.player.ringing, isTrue);

      rig.send('safety.unsafe', {'reasons': ['wind']});
      async.elapse(const Duration(seconds: 5));
      expect(safetyPlayer.ringing, isTrue);
      expect(rig.player.ringing, isFalse, reason: 'one sound at a time, the safety alarm first');
      c.read(safetyAlarmProvider.notifier).silence();
      settle(async);
      expect(safetyPlayer.ringing, isFalse);
      expect(rig.player.ringing, isTrue);

      rig.send('safety.unsafe', {'reasons': ['wind']});
      async.elapse(const Duration(seconds: 5));
      unawaited(act(c, FlipAlertAction.keepGoing));
      settle(async);
      expect(safetyPlayer.ringing, isTrue);
    });
  });

  group('Stop run', () {
    test('stops the alert\'s own run and waits for its end before it offers the mount', () {
      run((async, rig, c) {
        c.read(selectedSequenceIdProvider.notifier).select('another-plan');
        rig.frame();
        async.elapse(const Duration(seconds: 6));
        unawaited(act(c, FlipAlertAction.stopRun));
        settle(async);
        expect(rig.sequences.stops, ['seq-1']);
        expect(rig.player.ringing, isFalse);
        // The flag falls at once; tracking is back only when the run has ended.
        rig.frame(state: 'stopped', flag: false, left: null);
        settle(async);
        expect(c.read(flipAlertProvider)!.stage, FlipAlertStage.stopping);
        expect(c.read(flipAlertProvider)!.moving, isFalse, reason: 'the run stopped in time');
        expect(c.read(flipAlertProvider)!.flipOff, isTrue);
        unawaited(act(c, FlipAlertAction.stopTracking));
        settle(async);
        expect(rig.mount.commands, isEmpty);
        rig.frame(type: 'sequence.stopped', state: 'stopped', flag: false, left: null);
        settle(async);
        expect(c.read(flipAlertProvider)!.stage, FlipAlertStage.stopped);
        expect(rig.mount.commands, isEmpty, reason: 'nothing moves or stops the mount unasked');
      });
    });

    test('that fails keeps the alert up, counting, with the reason', () {
      run((async, rig, c) {
        rig.sequences.stopError = StateError('rig unreachable');
        rig.frame(left: 300);
        settle(async);
        unawaited(act(c, FlipAlertAction.stopRun));
        settle(async);
        rig.frame(left: 299);
        async.elapse(const Duration(seconds: 10));
        final alert = c.read(flipAlertProvider)!;
        expect(alert.stage, FlipAlertStage.coming);
        expect(alert.failed, FlipAlertAction.stopRun);
        expect(alert.failure, isA<StateError>());
        expect(left(c), const Duration(seconds: 289));
        expect(rig.player.calls, isEmpty, reason: 'someone is there: no sound again');

        rig.sequences.stopError = null;
        unawaited(act(c, FlipAlertAction.stopRun));
        settle(async);
        expect(rig.sequences.stops, ['seq-1', 'seq-1']);
        expect(c.read(flipAlertProvider)!.failure, isNull);
      });
    });

    for (final (how, lost) in [
      ('before the rig says the run has stopped', true),
      ('after it', false),
    ]) {
      test('whose answer is lost $how still ends in the stopped alert', () {
        run((async, rig, c) {
          final gate = rig.sequences.stopGate = Completer<void>();
          rig.sequences.stopError = TimeoutException('no answer');
          rig.frame();
          settle(async);
          unawaited(act(c, FlipAlertAction.stopRun));
          settle(async);
          if (lost) gate.complete();
          settle(async);
          rig.frame(state: 'stopped', flag: false, left: null);
          settle(async);
          if (!lost) gate.complete();
          settle(async);
          final alert = c.read(flipAlertProvider)!;
          expect((alert.stage, alert.flipOff, alert.failed), (FlipAlertStage.stopping, true, null));
          rig.frame(type: 'sequence.stopped', state: 'stopped', flag: false, left: null);
          settle(async);
          expect(c.read(flipAlertProvider)?.stage, FlipAlertStage.stopped);
        });
      });
    }

    test('whose answer is lost with the link shows the stopped alert when the link is back', () {
      run((async, rig, c) {
        rig.sequences.stopError = TimeoutException('no answer');
        rig.frame();
        settle(async);
        unawaited(act(c, FlipAlertAction.stopRun));
        settle(async);
        expect(c.read(flipAlertProvider)!.failed, FlipAlertAction.stopRun);
        rig.link(c, false);
        async.elapse(const Duration(seconds: 20));
        rig.link(c, true); // no active run in the list
        settle(async);
        expect(c.read(flipAlertProvider)?.stage, FlipAlertStage.stopped);
      });
    });

    test('that comes too late says that the mount moves, until the run ends', () {
      run((async, rig, c) {
        rig.frame(left: 1);
        settle(async);
        unawaited(act(c, FlipAlertAction.stopRun));
        settle(async);
        rig.frame(flag: false, left: null); // the run still runs: the mount moves
        settle(async);
        rig.frame(state: 'stopped', flag: false, left: null);
        settle(async);
        final alert = c.read(flipAlertProvider)!;
        expect((alert.stage, alert.moving, alert.flipOff), (FlipAlertStage.stopping, true, false));
      });
    });

    test('that fails after the mount began to move still says so', () {
      run((async, rig, c) {
        final gate = rig.sequences.stopGate = Completer<void>();
        rig.sequences.stopError = StateError('rig unreachable');
        rig.frame(left: 1);
        settle(async);
        unawaited(act(c, FlipAlertAction.stopRun));
        rig.frame(flag: false, left: null);
        settle(async);
        gate.complete();
        settle(async);
        rig.frame(flag: false, left: null);
        settle(async);
        final alert = c.read(flipAlertProvider)!;
        expect((alert.moving, alert.failed), (true, FlipAlertAction.stopRun));
      });
    });
  });

  group('after the run is stopped', () {
    void stopped(FakeAsync async, FlipRig rig, ProviderContainer c) {
      rig.frame();
      settle(async);
      unawaited(act(c, FlipAlertAction.stopRun));
      settle(async);
      rig.frame(type: 'sequence.stopped', state: 'stopped', flag: false, left: null);
      settle(async);
    }

    test('Stop tracking and Park go to the mount, and Close ends the alert', () {
      run((async, rig, c) {
        stopped(async, rig, c);
        unawaited(act(c, FlipAlertAction.stopTracking));
        settle(async);
        expect(c.read(flipAlertProvider)!.mount, FlipAlertMount.trackingStopped);
        unawaited(act(c, FlipAlertAction.park));
        settle(async);
        expect(c.read(flipAlertProvider)!.mount, FlipAlertMount.parking);
        expect(rig.mount.commands, ['tracking:false', 'park']);
        unawaited(act(c, FlipAlertAction.close));
        expect(c.read(flipAlertProvider), isNull);
      });
    });

    test('a mount command that is refused or not sent says so and can be tried again', () {
      run((async, rig, c) {
        stopped(async, rig, c);
        rig.mount.error = StateError('Mount is not connected');
        unawaited(act(c, FlipAlertAction.park));
        settle(async);
        var alert = c.read(flipAlertProvider)!;
        expect((alert.mount, alert.failed), (FlipAlertMount.tracking, FlipAlertAction.park));
        expect(alert.busy, isFalse);
        rig.mount
          ..error = null
          ..taken = false;
        unawaited(act(c, FlipAlertAction.stopTracking));
        settle(async);
        alert = c.read(flipAlertProvider)!;
        expect(alert.mount, FlipAlertMount.tracking);
        expect(alert.failure, isA<FlipAlertNotSent>());
      });
    });
  });
}
