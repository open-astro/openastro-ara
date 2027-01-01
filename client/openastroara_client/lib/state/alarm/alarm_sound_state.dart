import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../settings/notifications_settings_state.dart';

/// Why an alarm made no sound on this device.
enum AlarmSoundProblem {
  /// Linux: GStreamer's "base" plugins are missing.
  noBasePlugins,

  /// Linux: GStreamer's "good" plugins are missing.
  noGoodPlugins,

  /// Linux: nothing to play on, such as no sound card.
  noOutput,

  /// Linux: the sound server has not answered in time. It can still do so.
  noAnswer,

  /// Any other error of the player.
  failed,
}

// Must match kChannelName in linux/runner/alarm_sound.cc.
const _linuxSound = MethodChannel('org.openastro.openastroara/alarm_sound');

/// What keeps this device from playing a sound, or null. It has to be asked
/// before audioplayers makes a player: without GStreamer's playback plugin its
/// Linux half throws where nobody catches, which ends the app (#1204). The
/// other platforms play with what the system brings.
Future<AlarmSoundProblem?> alarmSoundCheck() async {
  if (defaultTargetPlatform != TargetPlatform.linux) return null;
  return switch (await _linuxSound.invokeMethod<String>('missing')) {
    null => null,
    'base' => AlarmSoundProblem.noBasePlugins,
    'good' => AlarmSoundProblem.noGoodPlugins,
    'output' => AlarmSoundProblem.noOutput,
    'late' => AlarmSoundProblem.noAnswer,
    _ => AlarmSoundProblem.failed,
  };
}

/// The player found [problem] before it played anything.
class AlarmSoundMissing implements Exception {
  const AlarmSoundMissing(this.problem, {this.later});
  final AlarmSoundProblem problem;

  /// Goes on with the same play: a sound server that is only slow still gives
  /// the sound. Null when there is nothing to wait for.
  final Future<void> Function()? later;
  @override
  String toString() => 'no alarm sound: ${problem.name}';
}

/// The audio surface the alarms drive — a seam so tests assert plays
/// without real audio output.
abstract interface class SafetyAlarmPlayer {
  Future<void> playLoop(String assetPath);
  Future<void> stop();
  void dispose();
}

/// Production player: audioplayers, looping until stopped. Its own volume is at
/// the maximum; that of the device is the person's, and the texts say so (#2467).
class AudioplayersAlarmPlayer implements SafetyAlarmPlayer {
  /// Made for the first sound: see [alarmSoundCheck].
  AudioPlayer? _player;

  /// The number of the last play or stop. A play that is not the last one any
  /// more ends at its next step, so it never starts after a newer stop.
  int _last = 0;

  @override
  Future<void> playLoop(String assetPath) => _play(++_last, assetPath);

  Future<void> _play(int number, String assetPath) async {
    final problem = await alarmSoundCheck();
    if (number != _last) return;
    if (problem != null) {
      throw AlarmSoundMissing(
        problem,
        later: problem == AlarmSoundProblem.noAnswer
            ? () => _play(number, assetPath)
            : null,
      );
    }
    final player = _player ??= AudioPlayer();
    try {
      for (final step in [
        () => player.setReleaseMode(ReleaseMode.loop),
        () => player.setVolume(1.0),
        () => player.setSource(AssetSource(assetPath)),
        player.resume,
      ]) {
        await step();
        if (number != _last) return;
      }
    } catch (_) {
      // Nobody waits for the sound of an older play, nor for its error.
      if (number == _last) rethrow;
    }
  }

  @override
  Future<void> stop() async {
    _last++;
    await _player?.stop();
  }

  @override
  void dispose() {
    _last++;
    _player?.dispose();
  }
}

/// Why the last alarm made no sound here, for the alarm itself and the page
/// with its tone; null once one plays or is silenced before that. An alarm on
/// the screen reads [alarmSilentReasonProvider].
class AlarmSoundNotifier extends Notifier<AlarmSoundProblem?> {
  @override
  AlarmSoundProblem? build() => null;

  /// Starts a sound with [play] and keeps why there is none. Never throws: an
  /// alarm without its sound still stands on the screen. A play that can go on
  /// after its reason does so: see [AlarmSoundMissing.later].
  Future<void> ring(Future<void> Function() play) async {
    Future<void> Function()? next = play;
    while (next != null) {
      final now = next;
      Future<void> Function()? later;
      await _keep(() async {
        try {
          await now();
        } on AlarmSoundMissing catch (e) {
          later = e.later;
          rethrow;
        }
        return null;
      });
      next = later;
    }
  }

  /// Looks without a sound. That finds what is missing, never why a sound that
  /// was tried failed. A sound server that does not answer is asked again for
  /// 30 s: PulseAudio and PipeWire give up after that time.
  Future<void> check() async {
    for (var looks = 0; looks < 10; looks++) {
      await _keep(
        () async =>
            await alarmSoundCheck() ??
            (state == AlarmSoundProblem.failed ? state : null),
      );
      if (!ref.mounted || state != AlarmSoundProblem.noAnswer) return;
    }
  }

  Future<void> _keep(Future<AlarmSoundProblem?> Function() look) async {
    AlarmSoundProblem? problem;
    try {
      problem = await look();
    } catch (e) {
      debugPrint('alarm sound failed: $e');
      problem = e is AlarmSoundMissing ? e.problem : AlarmSoundProblem.failed;
    }
    if (ref.mounted) state = problem;
  }
}

final alarmSoundProblemProvider =
    NotifierProvider<AlarmSoundNotifier, AlarmSoundProblem?>(
      AlarmSoundNotifier.new,
    );

/// Why the alarm on the screen makes no sound, or null. With Sound alert off
/// none is tried, and the reason would be that of an earlier alarm.
final alarmSilentReasonProvider = Provider<AlarmSoundProblem?>((ref) {
  final problem = ref.watch(alarmSoundProblemProvider);
  // Not loaded from the rig yet: the alarms ring.
  return ref.watch(notificationsSettingsProvider).value?.soundAlert == false
      ? null
      : problem;
});
