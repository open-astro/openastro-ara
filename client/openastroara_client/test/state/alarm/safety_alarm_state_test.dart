import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openastroara/models/server.dart';
import 'package:openastroara/services/ws_event_stream.dart';
import 'package:openastroara/state/alarm/local_emergency_stop_state.dart';
import 'package:openastroara/state/alarm/safety_alarm_state.dart';
import 'package:openastroara/state/settings/notifications_settings_state.dart';
import 'package:openastroara/state/ws/ws_providers.dart';

import '../../support/section_load.dart';

class _RecordingPlayer implements SafetyAlarmPlayer {
  final List<String> played = [];
  int stops = 0;
  @override
  Future<void> playLoop(String assetPath) async => played.add(assetPath);
  @override
  Future<void> stop() async => stops++;
  @override
  void dispose() {}
}

class _FakeSocket {
  final StreamController<dynamic> incoming = StreamController<dynamic>();
  late final WsSocket socket = WsSocket(
    stream: incoming.stream,
    send: (_) {},
    close: () async {
      if (!incoming.isClosed) await incoming.close();
    },
    closeCode: () => null,
  );
}

void main() {
  late Directory prefsDir;
  late _FakeSocket socket;
  late _RecordingPlayer player;
  late ProviderContainer container;
  late WsEventStream stream;

  setUp(() async {
    prefsDir = await Directory.systemTemp.createTemp('oara-alarm-prefs');
    socket = _FakeSocket();
    player = _RecordingPlayer();
    stream = WsEventStream(const AraServer(hostname: 'pi-test', port: 5555),
        connect: (url, headers) => socket.socket);
    container = ProviderContainer(overrides: [
      wsEventStreamProvider.overrideWith((ref) {
        stream.connect();
        return stream;
      }),
      safetyAlarmPrefsProvider.overrideWithValue(
          SafetyAlarmPrefsService(supportDir: () async => prefsDir)),
    ]);
    // Sound alert defaults on in NotificationsSettings? Ensure it's on.
    await loadSection(
      container,
      notificationsSettingsProvider,
      'notifications',
    );
    // Riverpod 3 pauses providers without active listeners — in production
    // the shell's SafetyAlarmListener watches; tests need an explicit one or
    // the controller's ws subscription never delivers.
    container.listen(safetyAlarmProvider, (prev, next) {});
    final c = container.read(safetyAlarmProvider.notifier);
    c.playerFactory = () => player;
    c.setDelaySec(0); // compress the silent window for tests
    // connect() runs the §27 claim (a real Dio dial that fails) BEFORE the
    // fake socket is wired — wait until the stream is actually listening or
    // the first emits race into a buffered-but-unread controller.
    for (var i = 0; i < 400 && !socket.incoming.hasListener; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 25));
    }
    expect(socket.incoming.hasListener, isTrue,
        reason: 'the WS stream must be listening before tests emit');
  });

  tearDown(() async {
    container.dispose();
    stream.dispose();
    try {
      await prefsDir.delete(recursive: true);
    } on FileSystemException {
      // best effort
    }
  });

  void emit(String type, [Map<String, dynamic> payload = const {}]) {
    socket.incoming.add(jsonEncode({
      'type': type,
      'ts': '2026-01-01T00:00:00Z',
      'seq': 1,
      'payload': payload,
    }));
  }

  Future<void> settle() async {
    for (var i = 0; i < 20; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
  }

  test('safety.unsafe rings the selected tone with the reasons surfaced', () async {
    container.read(safetyAlarmProvider.notifier).setTone('beeps');
    emit('safety.unsafe', {
      'reasons': ['wind 54 km/h over the 36 km/h limit'],
    });
    await settle();

    final state = container.read(safetyAlarmProvider);
    expect(state.ringing, isTrue);
    expect(state.reason, contains('wind'));
    expect(player.played, ['audio/alarm_beeps.wav']);
  });

  test('safety.safe auto-silences a ringing alarm', () async {
    emit('safety.unsafe');
    await settle();
    expect(container.read(safetyAlarmProvider).ringing, isTrue);

    emit('safety.safe');
    await settle();

    expect(container.read(safetyAlarmProvider).ringing, isFalse);
    expect(player.stops, 1);
  });

  test('silence during the delay window means the tone never plays', () async {
    final c = container.read(safetyAlarmProvider.notifier);
    c.setDelaySec(300); // long silent window
    emit('safety.emergency_stop');
    await settle();
    expect(container.read(safetyAlarmProvider).pending, isTrue);

    c.silence();

    expect(container.read(safetyAlarmProvider).pending, isFalse);
    expect(player.played, isEmpty,
        reason: 'silencing within the delay is the whole point of the delay');
  });

  test('Sound alert off mutes the tone but the modal still alerts', () async {
    container.read(notificationsSettingsProvider.notifier).setSoundAlert(false);
    emit('safety.unsafe');
    await settle();

    final state = container.read(safetyAlarmProvider);
    expect(state.pending, isTrue,
        reason: 'the visual alert must survive a muted siren');
    expect(state.ringing, isFalse);
    expect(player.played, isEmpty, reason: 'the toggle gates only the tone');
  });

  test(
    'Sound alert rings when notifications are not loaded from the rig',
    () async {
      // A rig or profile change resets the section; no value means no mute.
      container.read(notificationsSettingsProvider.notifier).reset();
      expect(container.read(notificationsSettingsProvider).value, isNull);
      emit('safety.unsafe');
      await settle();

      expect(container.read(safetyAlarmProvider).ringing, isTrue);
      expect(player.played, [
        'audio/alarm_siren.wav',
      ], reason: 'a safety alarm fails loud, not quiet');
    },
  );

  test('touching one knob before restore keeps the OTHER persisted value', () async {
    container.dispose();
    await Future<void>.delayed(const Duration(milliseconds: 100));
    await SafetyAlarmPrefsService(supportDir: () async => prefsDir)
        .save(delaySec: 42, tone: 'chime');
    container = ProviderContainer(overrides: [
      wsEventStreamProvider.overrideWith((ref) {
        stream.connect();
        return stream;
      }),
      safetyAlarmPrefsProvider.overrideWithValue(
          SafetyAlarmPrefsService(supportDir: () async => prefsDir)),
    ]);
    await loadSection(
      container,
      notificationsSettingsProvider,
      'notifications',
    );
    container.listen(safetyAlarmProvider, (prev, next) {});
    final c = container.read(safetyAlarmProvider.notifier);
    c.playerFactory = () => player;
    c.setTone('beeps'); // touch ONLY the tone before restore lands

    for (var i = 0; i < 40 &&
        container.read(safetyAlarmProvider).delaySec != 42; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 25));
    }

    final state = container.read(safetyAlarmProvider);
    expect(state.delaySec, 42, reason: 'the untouched knob restores');
    expect(state.tone, 'beeps', reason: 'the touched knob wins');
  });

  test('an emergency stop mid-episode escalates the reason without restacking', () async {
    emit('safety.unsafe', {
      'reasons': ['humidity 95% over the 85% limit'],
    });
    await settle();
    expect(container.read(safetyAlarmProvider).ringing, isTrue);

    emit('safety.emergency_stop');
    await settle();

    final state = container.read(safetyAlarmProvider);
    expect(state.reason, contains('EMERGENCY STOP'),
        reason: 'the modal must show the situation escalated');
    expect(state.reason, contains('humidity'),
        reason: 'the original cause stays visible');
    expect(player.played, hasLength(1), reason: 'no second siren stacked');
  });

  test('the persisted delay and tone apply even to an event racing app launch', () async {
    // Drop the setUp container FIRST and let its chained persist flush, or
    // its deferred write clobbers the seed below.
    container.dispose();
    await Future<void>.delayed(const Duration(milliseconds: 100));
    // Seed prefs BEFORE a fresh controller builds, and never touch the knobs.
    await SafetyAlarmPrefsService(supportDir: () async => prefsDir)
        .save(delaySec: 0, tone: 'chime');
    container = ProviderContainer(overrides: [
      wsEventStreamProvider.overrideWith((ref) {
        stream.connect();
        return stream;
      }),
      safetyAlarmPrefsProvider.overrideWithValue(
          SafetyAlarmPrefsService(supportDir: () async => prefsDir)),
    ]);
    await loadSection(
      container,
      notificationsSettingsProvider,
      'notifications',
    );
    container.listen(safetyAlarmProvider, (prev, next) {});
    final c = container.read(safetyAlarmProvider.notifier);
    c.playerFactory = () => player;
    // Trigger IMMEDIATELY — before the async prefs read can have resolved.
    c.trigger(SafetyAlarmCause.weather, 'launch race');
    await settle();

    expect(player.played, ['audio/alarm_chime.wav'],
        reason: 'the ring must use the persisted tone, not the siren default');
  });

  // 2026-12-03 — the mount stopped tracking at its own meridian limit and the
  // run kept imaging a still mount for 1.5 h with no sound.
  test('sequence.paused with reason tracking_lost starts the alarm with its text', () async {
    emit('sequence.paused', {
      'sequence_id': 'run-1',
      'state': 'pausedawaitinguser',
      'reason_code': 'tracking_lost',
      'reason_text': 'The mount stopped tracking at the meridian.',
    });
    await settle();

    final state = container.read(safetyAlarmProvider);
    expect(state.ringing, isTrue);
    expect(state.reason, 'The mount stopped tracking at the meridian.');
    expect(player.played, hasLength(1));
  });

  test('sequence.paused with another reason does not start the alarm', () async {
    emit('sequence.paused', {'sequence_id': 'run-1', 'state': 'paused'});
    emit('sequence.paused', {
      'sequence_id': 'run-1',
      'state': 'pausedawaitinguser',
      'reason_code': 'meridian_refused',
      'reason_text': 'The flip was refused.',
    });
    await settle();

    final state = container.read(safetyAlarmProvider);
    expect(state.pending, isFalse, reason: 'a user pause is not an alarm');
    expect(state.ringing, isFalse);
    expect(player.played, isEmpty);
  });

  test('resuming the held run silences its tracking alarm but not a weather alarm', () async {
    emit('sequence.paused', {
      'sequence_id': 'run-1',
      'reason_code': 'tracking_lost',
      'reason_text': 'The mount stopped tracking.',
    });
    await settle();
    expect(container.read(safetyAlarmProvider).ringing, isTrue);

    emit('sequence.resumed', {'sequence_id': 'run-1'});
    await settle();
    expect(container.read(safetyAlarmProvider).ringing, isFalse,
        reason: 'the user answered it');
    expect(player.stops, 1);

    emit('safety.unsafe', {
      'reasons': ['rain detected'],
    });
    await settle();
    emit('sequence.resumed', {'sequence_id': 'run-1'});
    await settle();
    expect(container.read(safetyAlarmProvider).ringing, isTrue,
        reason: 'only safety.safe or Silence ends a weather alarm');
  });

  // 2026-12-04 review — a held run that ends without a resume (Stop, Abort,
  // a failure, or it completes) ends its alarm too.
  Future<void> expectEndSilencesHeldRun(String end) async {
    emit('sequence.paused', {
      'sequence_id': 'run-1',
      'reason_code': 'tracking_lost',
      'reason_text': 'The mount stopped tracking.',
    });
    await settle();
    expect(container.read(safetyAlarmProvider).ringing, isTrue);

    emit(end, {'sequence_id': 'run-1'});
    await settle();
    expect(container.read(safetyAlarmProvider).ringing, isFalse);
  }

  test('sequence.stopped of the held run silences its tracking alarm',
      () => expectEndSilencesHeldRun('sequence.stopped'));
  test('sequence.aborted of the held run silences its tracking alarm',
      () => expectEndSilencesHeldRun('sequence.aborted'));
  test('sequence.complete of the held run silences its tracking alarm',
      () => expectEndSilencesHeldRun('sequence.complete'));
  test('sequence.failed of the held run silences its tracking alarm',
      () => expectEndSilencesHeldRun('sequence.failed'));

  test('a silenced weather alarm does not keep a resumed held run ringing', () async {
    emit('safety.unsafe', {
      'reasons': ['rain detected'],
    });
    await settle();
    container.read(safetyAlarmProvider.notifier).silence();
    emit('sequence.paused', {
      'sequence_id': 'run-1',
      'reason_code': 'tracking_lost',
      'reason_text': 'The mount stopped tracking.',
    });
    await settle();
    expect(container.read(safetyAlarmProvider).ringing, isTrue);

    emit('sequence.resumed', {'sequence_id': 'run-1'});
    await settle();
    expect(container.read(safetyAlarmProvider).ringing, isFalse,
        reason: 'the user already silenced the weather alarm');
  });

  // 2026-12-03 merge review — a Resume that settles the tracking stop but
  // stays held by the flip (the mount at rest) emits only sequence.paused.
  test('a later pause of the held run with no tracking_lost reason silences its alarm', () async {
    emit('sequence.paused', {
      'sequence_id': 'run-1',
      'reason_code': 'tracking_lost',
      'reason_text': 'The mount stopped tracking.',
    });
    await settle();
    expect(container.read(safetyAlarmProvider).ringing, isTrue);

    emit('sequence.paused', {'sequence_id': 'run-2', 'state': 'pausedawaitinguser'});
    await settle();
    expect(container.read(safetyAlarmProvider).ringing, isTrue,
        reason: 'another run pausing does not answer this one');

    emit('sequence.paused', {'sequence_id': 'run-1', 'state': 'pausedawaitinguser'});
    await settle();
    expect(container.read(safetyAlarmProvider).ringing, isFalse,
        reason: 'the user answered the tracking stop; the run waits on something else');
    expect(player.stops, 1);
  });

  test('safety.safe does not stop a tracking-stop alarm', () async {
    emit('sequence.paused', {
      'sequence_id': 'run-1',
      'reason_code': 'tracking_lost',
      'reason_text': 'The mount stopped tracking.',
    });
    await settle();
    expect(container.read(safetyAlarmProvider).ringing, isTrue);

    emit('safety.safe');
    await settle();
    expect(container.read(safetyAlarmProvider).ringing, isTrue,
        reason: 'the weather clearing does not move the mount');
    expect(player.stops, 0);
  });

  // 2026-12-04 review — a weather alarm and a tracking stop at the same time:
  // the alarm ends only when both are settled.
  test('a weather alarm during a tracking alarm: safety.safe leaves the held run ringing', () async {
    emit('sequence.paused', {
      'sequence_id': 'run-1',
      'reason_code': 'tracking_lost',
      'reason_text': 'The mount stopped tracking.',
    });
    await settle();
    emit('safety.unsafe', {
      'reasons': ['rain detected'],
    });
    emit('safety.safe');
    await settle();
    expect(container.read(safetyAlarmProvider).ringing, isTrue,
        reason: 'the run is still held: the mount is not tracking');

    emit('sequence.resumed', {'sequence_id': 'run-1'});
    await settle();
    expect(container.read(safetyAlarmProvider).ringing, isFalse);
  });

  test('a tracking stop during a weather alarm: safety.safe leaves the held run ringing', () async {
    emit('safety.unsafe', {
      'reasons': ['rain detected'],
    });
    await settle();
    emit('sequence.paused', {
      'sequence_id': 'run-1',
      'reason_code': 'tracking_lost',
      'reason_text': 'The mount stopped tracking.',
    });
    emit('safety.safe');
    await settle();
    expect(container.read(safetyAlarmProvider).ringing, isTrue,
        reason: 'the weather cleared, but the run is still held');

    emit('sequence.resumed', {'sequence_id': 'run-1'});
    await settle();
    expect(container.read(safetyAlarmProvider).ringing, isFalse);
  });

  test('with two runs held, the alarm rings until both are resumed', () async {
    for (final run in ['run-1', 'run-2']) {
      emit('sequence.paused', {
        'sequence_id': run,
        'reason_code': 'tracking_lost',
        'reason_text': 'The mount stopped tracking.',
      });
    }
    await settle();

    emit('sequence.resumed', {'sequence_id': 'run-1'});
    await settle();
    expect(container.read(safetyAlarmProvider).ringing, isTrue,
        reason: 'run-2 is still held');

    emit('sequence.resumed', {'sequence_id': 'run-2'});
    await settle();
    expect(container.read(safetyAlarmProvider).ringing, isFalse);
  });

  test('an Emergency Stop pressed on this device raises no alarm, the weather still does', () async {
    container.read(localEmergencyStopProvider.notifier).pressed();
    emit('safety.emergency_stop');
    await settle();
    expect(container.read(safetyAlarmShowingProvider), isFalse);
    expect(player.played, isEmpty);

    emit('safety.unsafe', {'reasons': ['rain']});
    await settle();
    expect(player.played, hasLength(1));
    expect(container.read(safetyAlarmProvider).reason, 'rain');
  });

  test('a flapping monitor does not stack alarms', () async {
    final c = container.read(safetyAlarmProvider.notifier);
    emit('safety.unsafe');
    await settle();
    c.trigger(SafetyAlarmCause.weather, 'again');
    c.trigger(SafetyAlarmCause.weather, 'and again');
    await settle();

    expect(player.played, hasLength(1), reason: 'one alarm per episode');
  });
}
