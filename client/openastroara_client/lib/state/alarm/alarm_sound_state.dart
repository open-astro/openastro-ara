import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Why an alarm made no sound on this device.
enum AlarmSoundProblem {
  /// Linux: GStreamer's "base" plugins are missing.
  noBasePlugins,

  /// Linux: GStreamer's "good" plugins are missing.
  noGoodPlugins,

  /// Linux: nothing to play on, such as no sound card.
  noOutput,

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
    _ => AlarmSoundProblem.failed,
  };
}

/// The player found [problem] before it played anything.
class AlarmSoundMissing implements Exception {
  const AlarmSoundMissing(this.problem);
  final AlarmSoundProblem problem;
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

/// Production player: audioplayers at forced-max volume, looping until
/// stopped — a safety alarm that respects a muted mixer defeats its purpose.
class AudioplayersAlarmPlayer implements SafetyAlarmPlayer {
  /// Made for the first sound: see [alarmSoundCheck].
  AudioPlayer? _player;
  bool _wanted = false;

  @override
  Future<void> playLoop(String assetPath) async {
    _wanted = true;
    final problem = await alarmSoundCheck();
    if (problem != null) throw AlarmSoundMissing(problem);
    if (!_wanted) return; // stopped meanwhile
    final player = _player ??= AudioPlayer();
    await player.setReleaseMode(ReleaseMode.loop);
    await player.setVolume(1.0);
    await player.play(AssetSource(assetPath));
  }

  @override
  Future<void> stop() async {
    _wanted = false;
    await _player?.stop();
  }

  @override
  void dispose() {
    _wanted = false;
    _player?.dispose();
  }
}

/// Why the last alarm made no sound here, for the alarm itself and the page
/// with its tone; null once one plays.
class AlarmSoundNotifier extends Notifier<AlarmSoundProblem?> {
  @override
  AlarmSoundProblem? build() => null;

  /// Starts a sound with [play] and keeps why there is none. Never throws: an
  /// alarm without its sound still stands on the screen.
  Future<void> ring(Future<void> Function() play) => _keep(() async {
    await play();
    return null;
  });

  /// Looks without a sound. That finds what is missing, never why a sound that
  /// was tried failed.
  Future<void> check() => _keep(
    () async =>
        await alarmSoundCheck() ??
        (state == AlarmSoundProblem.failed ? state : null),
  );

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
