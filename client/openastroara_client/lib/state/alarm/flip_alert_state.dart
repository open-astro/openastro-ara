import 'dart:async';

import 'package:clock/clock.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../models/sequence/sequence_summary.dart';
import '../../models/ws_event.dart';
import '../../services/sequence_api.dart';
import '../equipment/mount_state.dart';
import '../sequencer/sequence_list_state.dart';
import '../settings/notifications_settings_state.dart';
import '../simple_mode_state.dart' show companionModeProvider;
import '../ws/ws_providers.dart';
import 'alarm_sound_state.dart';
import 'safety_alarm_state.dart';

/// How far the flip alert has got.
enum FlipAlertStage {
  /// The flip was announced and the mount has not moved yet.
  coming,

  /// Stop run was tapped and the run has not ended yet.
  stopping,

  /// The run ended on Stop run. The rig turns tracking back on then.
  stopped,
}

/// What a presentation can ask for, by name (ADR 0021).
enum FlipAlertAction { stopRun, keepGoing, stopTracking, park, close }

/// What the mount was asked to do after the run was stopped.
enum FlipAlertMount { tracking, trackingStopped, parking }

/// The failure of a mount command that was not sent: no rig, or another one
/// still on its way.
class FlipAlertNotSent implements Exception {
  const FlipAlertNotSent();
}

/// #1589 — the open Prompt of a flip on a profile with no confirmed flip
/// (ADR 0021): its facts and no words, which the presentation has.
@immutable
class FlipAlert {
  const FlipAlert({
    required this.sequenceId,
    required this.runId,
    this.movesAt,
    this.stage = FlipAlertStage.coming,
    this.moving = false,
    this.flipOff = false,
    this.mount = FlipAlertMount.tracking,
    this.busy = false,
    this.failed,
    this.failure,
  });

  final String sequenceId;
  final String runId;

  /// When the mount moves, on this device's clock; null while the rig has not
  /// said (a run held for a mount that stopped tracking sends no seconds).
  final DateTime? movesAt;

  final FlipAlertStage stage;

  /// The mount moved before Stop run got through.
  final bool moving;

  /// Stop run got through before the mount moved: this flip does not come.
  final bool flipOff;

  final FlipAlertMount mount;

  /// A mount command is on its way.
  final bool busy;

  /// The last action that failed, and why.
  final FlipAlertAction? failed;
  final Object? failure;

  /// Every change drops the last failure unless it brings its own.
  FlipAlert _with({
    DateTime? movesAt,
    FlipAlertStage? stage,
    bool? moving,
    bool? flipOff,
    FlipAlertMount? mount,
    bool busy = false,
    FlipAlertAction? failed,
    Object? failure,
  }) => FlipAlert(
    sequenceId: sequenceId,
    runId: runId,
    movesAt: movesAt ?? this.movesAt,
    stage: stage ?? this.stage,
    moving: moving ?? this.moving,
    flipOff: flipOff ?? this.flipOff,
    mount: mount ?? this.mount,
    busy: busy,
    failed: failed,
    failure: failure,
  );
}

/// The flip alert's own player and vibration, apart from the safety alarm's:
/// silencing one never silences the other. Overridable in tests.
final flipAlertPlayerProvider = Provider<SafetyAlarmPlayer Function()>(
  (ref) => AudioplayersAlarmPlayer.new,
);
final flipAlertHapticsProvider = Provider<SafetyAlarmHaptics>(
  (ref) => PlatformAlarmHaptics(),
);

/// #1589 — warns before a meridian flip on a profile with no confirmed flip.
/// On the rig night of 2026-12-15 the only warning was a row behind the bell,
/// which is polled once a minute.
///
/// Raised from `meridian_flip_unconfirmed` on every run, not only the one the
/// Sequencer has selected, and read from the rig once whenever the link comes
/// up, so an app that connects in the middle of the wait warns too. One alert
/// per flip: answered, it stays away until the rig says that flip is over. The
/// rig's flag is the only thing that withdraws it; a paused run does not, since
/// a pause does not hold the flip back.
///
/// It rings like the safety alarm (the same tone, delay and "Sound alert"
/// switch) on a player of its own, and is quiet while the safety alarm is up.
class FlipAlertNotifier extends Notifier<FlipAlert?> {
  /// Moving this much later than the answered flip makes it another flip: the
  /// link was down when the first one ended.
  static const _anotherFlip = Duration(minutes: 5);

  SequenceClient? _api;
  String? _answeredRun;
  DateTime? _answeredMoves;

  /// Run reports heard live, so a slower read can't undo a newer one.
  int _heard = 0;

  Timer? _delay;
  bool _delayOver = false;
  bool _ringing = false;
  SafetyAlarmPlayer? _player;
  Future<void> _audio = Future<void>.value();
  late SafetyAlarmHaptics _haptics;

  @override
  FlipAlert? build() {
    final api = _api = ref.watch(sequenceApiProvider);
    _haptics = ref.read(flipAlertHapticsProvider);
    ref.onDispose(() {
      _endSound();
      final player = _player;
      _player = null;
      unawaited(_audio.whenComplete(() => player?.dispose()));
    });
    ref.listen(wsEventsProvider, (_, next) {
      if (next.asData?.value case final event?) _onEvent(event);
    });
    ref.listen(serverLinkUpProvider, (_, up) {
      if (up && api != null) unawaited(_readFromRig(api));
    }, fireImmediately: true);
    ref.listen(safetyAlarmProvider, (_, _) => _syncSound());
    ref.listen(notificationsSettingsProvider, (_, _) => _syncSound());
    return null;
  }

  Future<void> act(FlipAlertAction action) async {
    final alert = state;
    if (alert == null || alert.busy) return;
    switch (action) {
      case FlipAlertAction.stopRun when alert.stage == FlipAlertStage.coming:
        await _stopRun(alert);
      case FlipAlertAction.keepGoing when alert.stage == FlipAlertStage.coming:
        _answeredRun = alert.runId;
        _answeredMoves = alert.movesAt;
        _show(null);
      case FlipAlertAction.stopTracking when alert.stage == FlipAlertStage.stopped:
        await _tellMount(
          action,
          (mount) => mount.setTracking(false),
          FlipAlertMount.trackingStopped,
        );
      case FlipAlertAction.park when alert.stage == FlipAlertStage.stopped:
        await _tellMount(action, (mount) => mount.park(), FlipAlertMount.parking);
      case FlipAlertAction.close when alert.stage != FlipAlertStage.coming:
        _show(null);
      default:
        break; // a tap that crossed a change of stage
    }
  }

  void _show(FlipAlert? alert) {
    state = alert;
    _syncSound();
  }

  void _onEvent(WsEvent event) {
    if (!event.type.startsWith(SequenceWsEvents.prefix)) return;
    final payload = event.payload;
    final sequenceId = payload['sequence_id'];
    final runId = payload['run_id'];
    if (sequenceId is! String || runId is! String) return;
    final over = switch (event.type) {
      SequenceWsEvents.stopped ||
      SequenceWsEvents.aborted ||
      SequenceWsEvents.complete ||
      SequenceWsEvents.failed => true,
      _ => false,
    };
    // An older daemon never sends the flag: no alert.
    if (!over && !payload.containsKey('meridian_flip_unconfirmed')) return;
    final run = SequenceRunStateInfo(sequenceId: sequenceId, runId: runId).applyWsProgress(payload);
    if (event.replayed) {
      // From the gap of a lost link: an end still counts, but seconds left are
      // long past. The read that the new link started tells the flip of now.
      if (!over && run.meridianFlipUnconfirmed) return;
    } else {
      _heard++;
    }
    _onRun(run, over: over);
  }

  /// The active runs as they stand, for an app that connected in the wait or
  /// lost the link during it.
  Future<void> _readFromRig(SequenceClient api) async {
    final heard = _heard;
    bool current() => ref.mounted && identical(api, _api) && heard == _heard;
    try {
      final active = [
        for (final s in await loadSequencePages(api))
          if (s.currentRunState?.isActive ?? false) s.id,
      ];
      for (final id in active) {
        final run = await api.getRunState(id);
        if (!current()) return;
        if (run != null) _onRun(run);
      }
      final alert = current() ? state : null;
      if (alert != null && !active.contains(alert.sequenceId)) {
        _onRun(
          SequenceRunStateInfo(sequenceId: alert.sequenceId, runId: alert.runId),
          over: true,
        );
      }
    } catch (e) {
      // The rig also says it in every frame of the wait, one a second.
      debugPrint('[flip alert] could not read the active run: $e');
    }
  }

  void _onRun(SequenceRunStateInfo run, {bool over = false}) {
    final alert = state;
    final same = alert != null && alert.runId == run.runId;
    if (over || !run.meridianFlipUnconfirmed) {
      if (_answeredRun == run.runId) _answeredRun = _answeredMoves = null;
      if (!same) return;
      // The flag falls when the mount moves and when the run is stopped; the
      // run's state says which.
      final ending = switch (run.state) {
        SequenceRunState.aborting => true,
        final s => s != null && !s.isActive,
      };
      switch (alert.stage) {
        // Stop run got no answer, yet the run stops: it was heard after all.
        case FlipAlertStage.coming
            when alert.failed == FlipAlertAction.stopRun && !alert.moving && (over || ending):
          _show(
            alert._with(
              stage: over ? FlipAlertStage.stopped : FlipAlertStage.stopping,
              flipOff: true,
            ),
          );
        case FlipAlertStage.coming:
          // Out of the way of the Stop Mount button, unless it still has to
          // say that the run was not stopped.
          if (over || !alert.moving) _show(null);
        case FlipAlertStage.stopping:
          _show(
            over
                ? alert._with(stage: FlipAlertStage.stopped)
                : ending && !alert.moving
                ? alert._with(flipOff: true)
                : alert._with(moving: !alert.flipOff),
          );
        case FlipAlertStage.stopped:
          break;
      }
      return;
    }
    final left = run.meridianWaitSecondsLeft;
    final movesAt = left == null ? null : clock.now().add(Duration(seconds: left));
    if (same) {
      if (alert.stage == FlipAlertStage.coming && movesAt != null) {
        state = alert._with(
          movesAt: movesAt,
          failed: alert.failed,
          failure: alert.failure,
        );
      }
      return;
    }
    // One mount, one flip at a time: the alert that is up goes first.
    if (alert != null && alert.stage == FlipAlertStage.coming) return;
    if (_answeredRun == run.runId) {
      final before = _answeredMoves;
      if (movesAt == null || before == null || movesAt.difference(before) < _anotherFlip) {
        _answeredMoves = movesAt ?? before;
        return;
      }
    }
    _raise(FlipAlert(sequenceId: run.sequenceId, runId: run.runId, movesAt: movesAt));
  }

  Future<void> _stopRun(FlipAlert alert) async {
    final api = _api;
    _show(alert._with(stage: FlipAlertStage.stopping));
    try {
      if (api == null) throw const FlipAlertNotSent();
      await api.stop(alert.sequenceId);
    } catch (e) {
      if (!ref.mounted) return;
      final now = state;
      if (now?.runId != alert.runId || now?.stage != FlipAlertStage.stopping) return;
      if (now!.flipOff) return; // only the answer was lost: the run stops
      _show(
        now._with(
          stage: FlipAlertStage.coming,
          failed: FlipAlertAction.stopRun,
          failure: e,
        ),
      );
    }
  }

  Future<void> _tellMount(
    FlipAlertAction action,
    Future<bool> Function(MountNotifier mount) ask,
    FlipAlertMount then,
  ) async {
    final alert = state!;
    _show(alert._with(busy: true));
    Object? failure;
    try {
      if (!await ask(ref.read(mountProvider.notifier))) {
        failure = const FlipAlertNotSent();
      }
    } catch (e) {
      failure = e;
    }
    if (!ref.mounted || state?.runId != alert.runId) return;
    _show(
      failure == null
          ? alert._with(mount: then)
          : alert._with(failed: action, failure: failure),
    );
  }

  // ─── sound ───

  void _raise(FlipAlert alert) {
    _endSound();
    _show(alert);
    final alarm = ref.read(safetyAlarmProvider.notifier);
    // The user's own delay, also right after the app started.
    unawaited(
      alarm.restored.then((_) {
        if (!ref.mounted || state?.stage != FlipAlertStage.coming) return;
        _delay?.cancel();
        _delay = Timer(Duration(seconds: ref.read(safetyAlarmProvider).delaySec), () {
          _delayOver = true;
          _syncSound();
        });
      }),
    );
  }

  void _endSound() {
    _delay?.cancel();
    _delay = null;
    _delayOver = false;
    _ring(false);
  }

  void _syncSound() {
    if (state?.stage != FlipAlertStage.coming) {
      // Answered: no sound again for this flip, also when Stop run fails.
      _endSound();
      return;
    }
    final safety = ref.read(safetyAlarmProvider);
    _ring(
      _delayOver &&
          !safety.pending &&
          !safety.ringing &&
          // Not loaded from the rig yet: ring, as the safety alarm does.
          ref.read(notificationsSettingsProvider).value?.soundAlert != false,
    );
  }

  void _ring(bool on) {
    if (on == _ringing) return;
    _ringing = on;
    if (!on) {
      _haptics.stop();
      _play((player) => player.stop());
      return;
    }
    // §41.1 — a phone also vibrates; desktops only ring.
    if (ref.read(companionModeProvider)) _haptics.start();
    final tone = safetyAlarmTones[ref.read(safetyAlarmProvider).tone];
    final sound = ref.read(alarmSoundProblemProvider.notifier);
    _play(
      (player) => sound.ring(
        () => player.playLoop(tone ?? safetyAlarmTones['siren']!),
      ),
    );
  }

  /// One command after the other, so a stop never lands before its start.
  void _play(Future<void> Function(SafetyAlarmPlayer player) command) {
    final player = _player ??= ref.read(flipAlertPlayerProvider)();
    _audio = _audio
        .then((_) => command(player))
        .catchError((Object e) => debugPrint('flip alert sound failed: $e'));
  }
}

final flipAlertProvider = NotifierProvider<FlipAlertNotifier, FlipAlert?>(
  FlipAlertNotifier.new,
);
