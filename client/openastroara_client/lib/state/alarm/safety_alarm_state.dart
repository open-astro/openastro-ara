import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show HapticFeedback;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';

import '../settings/notifications_settings_state.dart';
import '../simple_mode_state.dart' show companionModeProvider;
import '../ws/ws_providers.dart';
import 'local_emergency_stop_state.dart';

/// §35.5 bundled tones (generated sine-synth loops shipped in assets/audio/).
const safetyAlarmTones = <String, String>{
  'siren': 'audio/alarm_siren.wav',
  'beeps': 'audio/alarm_beeps.wav',
  'chime': 'audio/alarm_chime.wav',
};

/// The audio surface the controller drives — a seam so tests assert plays
/// without real audio output.
abstract interface class SafetyAlarmPlayer {
  Future<void> playLoop(String assetPath);
  Future<void> stop();
  void dispose();
}

/// Production player: audioplayers at forced-max volume, looping until
/// stopped — a safety alarm that respects a muted mixer defeats its purpose.
class AudioplayersAlarmPlayer implements SafetyAlarmPlayer {
  final AudioPlayer _player = AudioPlayer();

  @override
  Future<void> playLoop(String assetPath) async {
    await _player.setReleaseMode(ReleaseMode.loop);
    await _player.setVolume(1.0);
    await _player.play(AssetSource(assetPath));
  }

  @override
  Future<void> stop() => _player.stop();

  @override
  void dispose() => _player.dispose();
}

/// The vibration surface (§41.1, a phone only) — a seam beside
/// [SafetyAlarmPlayer] so tests assert it without a device motor.
abstract interface class SafetyAlarmHaptics {
  void start();
  void stop();
}

/// Production haptics: Flutter's own [HapticFeedback] (no extra package),
/// pulsed every second until stopped.
class PlatformAlarmHaptics implements SafetyAlarmHaptics {
  Timer? _timer;

  @override
  void start() {
    _timer?.cancel();
    unawaited(HapticFeedback.vibrate());
    _timer = Timer.periodic(
      const Duration(seconds: 1),
      (_) => unawaited(HapticFeedback.vibrate()),
    );
  }

  @override
  void stop() {
    _timer?.cancel();
    _timer = null;
  }
}

/// Overridable in tests.
final safetyAlarmHapticsProvider = Provider<SafetyAlarmHaptics>((ref) {
  final haptics = PlatformAlarmHaptics();
  ref.onDispose(haptics.stop);
  return haptics;
});

/// Device-local §35.5 knobs (each desktop picks its own tone/delay — the
/// machine that rings is the one being configured). Same JSON-in-app-support
/// pattern as the backup-stream prefs.
class SafetyAlarmPrefsService {
  SafetyAlarmPrefsService({Future<Directory> Function()? supportDir})
    : _supportDir = supportDir ?? getApplicationSupportDirectory;

  final Future<Directory> Function() _supportDir;
  static const _fileName = 'safety_alarm.json';
  Future<void> _chain = Future<void>.value();

  Future<File> _file() async {
    final dir = await _supportDir();
    return File('${dir.path}/$_fileName');
  }

  Future<({int delaySec, String tone})> load() async {
    try {
      final f = await _file();
      if (!await f.exists()) return (delaySec: 5, tone: 'siren');
      final decoded = jsonDecode(await f.readAsString());
      if (decoded is! Map) return (delaySec: 5, tone: 'siren');
      final tone = decoded['tone'] is String
          ? decoded['tone'] as String
          : 'siren';
      return (
        delaySec: decoded['delay_sec'] is int ? decoded['delay_sec'] as int : 5,
        tone: safetyAlarmTones.containsKey(tone) ? tone : 'siren',
      );
    } catch (_) {
      return (delaySec: 5, tone: 'siren');
    }
  }

  Future<void> save({required int delaySec, required String tone}) {
    final task = _chain.then((_) async {
      try {
        final f = await _file();
        await f.writeAsString(
          jsonEncode({'delay_sec': delaySec, 'tone': tone}),
          flush: true,
        );
      } catch (_) {
        /* best effort — prefs must not break the alarm */
      }
    });
    _chain = task;
    return task;
  }
}

final safetyAlarmPrefsProvider = Provider<SafetyAlarmPrefsService>(
  (ref) => SafetyAlarmPrefsService(),
);

@immutable
class SafetyAlarmState {
  /// A safety event fired and the silent-popup window is counting down.
  final bool pending;

  /// The tone is looping right now.
  final bool ringing;

  /// What tripped — shown on the alarm modal.
  final String reason;

  final int delaySec;
  final String tone;

  const SafetyAlarmState({
    this.pending = false,
    this.ringing = false,
    this.reason = '',
    this.delaySec = 5,
    this.tone = 'siren',
  });

  SafetyAlarmState copyWith({
    bool? pending,
    bool? ringing,
    String? reason,
    int? delaySec,
    String? tone,
  }) => SafetyAlarmState(
    pending: pending ?? this.pending,
    ringing: ringing ?? this.ringing,
    reason: reason ?? this.reason,
    delaySec: delaySec ?? this.delaySec,
    tone: tone ?? this.tone,
  );
}

/// §35.5 — the audible alarm. `safety.unsafe` / `safety.emergency_stop`
/// arrive BEFORE the daemon's reaction runs (the §35.4 contract exists for
/// exactly this), so the modal pops immediately and the tone starts after the
/// configured silent delay (default 5 s — a glance at the screen beats a
/// 3 a.m. siren for a passing cloud you were watching anyway). `safety.safe`
/// auto-silences; the modal's Silence button stops it manually. The master
/// on/off is the existing Notifications "Sound alert" toggle.
///
/// 2026-12-03 — a run held because the mount stopped tracking
/// (`sequence.paused` with reason_code `tracking_lost`) rings too, with the
/// daemon's plain reason; that run's resume or end silences it, and so does
/// a later `sequence.paused` for that run with no `tracking_lost` reason.
class SafetyAlarmController extends Notifier<SafetyAlarmState> {
  Timer? _delayTimer;
  SafetyAlarmPlayer? _player;
  // The runs whose tracking-stop hold rang the alarm; only their resume or
  // end silences it (never a weather alarm). A set: parallel runs can both be
  // held (2026-12-04 review).
  final Set<String> _trackingRunIds = {};
  // A weather alarm or emergency stop stands until `safety.safe` (2026-12-04
  // review): with a tracking stop at the same time, the alarm ends only when
  // both are settled.
  bool _weatherActive = false;
  bool _delayTouched = false;
  bool _toneTouched = false;
  Future<void>? _restoreDone;

  /// Done once this device's saved tone and delay are in [state]: the flip
  /// alert rings with them too.
  Future<void> get restored => _restoreDone ?? Future<void>.value();

  // ─── test seams ───
  SafetyAlarmPlayer Function()? playerFactory;

  @override
  SafetyAlarmState build() {
    ref.onDispose(_teardown);
    ref.listen(wsEventsProvider, (prev, next) {
      final event = next.asData?.value;
      if (event == null) return;
      switch (event.type) {
        case 'safety.unsafe':
          _weatherActive = true; // a weather alarm: a resume must not end it
          final reasons = event.payload['reasons'];
          trigger(
            reasons is List && reasons.isNotEmpty
                ? reasons.whereType<String>().join('; ')
                : 'Conditions are UNSAFE',
          );
        case 'safety.emergency_stop':
          // Pressed on this device: no alarm for the person who is standing
          // here. One that already stands for another reason stays.
          if (ref.read(localEmergencyStopProvider.notifier).recent) return;
          _weatherActive = true;
          trigger(kEmergencyStopReason, urgent: true);
        case 'safety.safe':
          // A tracking-stop alarm is not the weather's: only its run's
          // resume or end (or Silence) stops it.
          _weatherActive = false;
          if (_trackingRunIds.isNotEmpty) return;
          silence();
        case 'sequence.paused':
          if (event.payload['reason_code'] != 'tracking_lost') {
            // The held run paused again for another reason: the user's
            // Resume settled the tracking stop (the daemon took its reason)
            // and the run now waits on something else, such as a mount at
            // rest after a flip. That pause says so on its own.
            if (!_trackingRunIds.remove(event.payload['sequence_id'])) return;
            if (_trackingRunIds.isEmpty && !_weatherActive) silence();
            return;
          }
          final text = event.payload['reason_text'];
          trigger(
            text is String && text.isNotEmpty ? text : kTrackingLostReason,
          );
          // Recorded even under a weather alarm, so `safety.safe` leaves the
          // ringing to this held run.
          final heldRun = event.payload['sequence_id'];
          if (heldRun is String) _trackingRunIds.add(heldRun);
        case 'sequence.resumed' ||
            'sequence.stopped' ||
            'sequence.aborted' ||
            'sequence.complete' ||
            'sequence.failed':
          if (!_trackingRunIds.remove(event.payload['sequence_id'])) return;
          if (_trackingRunIds.isEmpty && !_weatherActive) silence();
      }
    });
    _restoreDone = _restore();
    unawaited(_restoreDone);
    return const SafetyAlarmState();
  }

  Future<void> _restore() async {
    final saved = await ref.read(safetyAlarmPrefsProvider).load();
    if (!ref.mounted) return;
    // Per-field: touching one knob before this async read resolves must not
    // discard the OTHER knob's persisted value.
    state = state.copyWith(
      delaySec: _delayTouched ? null : saved.delaySec,
      tone: _toneTouched ? null : saved.tone,
    );
  }

  void _persist() {
    // Wait for the restore before writing: a knob touched at launch persists
    // the WHOLE state, and writing the still-default other knob would clobber
    // its saved value on disk (read-modify-write race).
    final prefs = ref.read(safetyAlarmPrefsProvider);
    unawaited(
      (_restoreDone ?? Future<void>.value()).then((_) {
        if (!ref.mounted) return; // disposed mid-flight — nothing to persist
        unawaited(prefs.save(delaySec: state.delaySec, tone: state.tone));
      }),
    );
  }

  void setDelaySec(int v) {
    if (v < 0 || v > 300) return;
    _delayTouched = true;
    state = state.copyWith(delaySec: v);
    _persist();
  }

  void setTone(String tone) {
    if (!safetyAlarmTones.containsKey(tone)) return;
    _toneTouched = true;
    state = state.copyWith(tone: tone);
    _persist();
  }

  /// Fires the alarm flow for [reason]. While an episode is already pending
  /// or ringing, a flapping monitor must not stack sirens — but an [urgent]
  /// event (emergency stop) arriving mid-episode still updates the modal's
  /// reason so the user learns the situation escalated. Master-gated by the
  /// Notifications "Sound alert" toggle.
  @visibleForTesting
  void trigger(String reason, {bool urgent = false}) {
    if (state.pending || state.ringing) {
      if (urgent && !state.reason.contains('EMERGENCY')) {
        state = state.copyWith(reason: '$reason — plus: ${state.reason}');
      }
      return;
    }
    // The MODAL always pops on a safety event — the Sound alert toggle
    // gates only the tone (its copy promises exactly that). A muted user
    // still sees the visual alert; it just never rings.
    state = state.copyWith(pending: true, reason: reason);
    _delayTimer?.cancel();
    // The delay timer starts only after the device-local prefs restore
    // resolved (a tiny file read) — an event racing app launch must ring
    // with the USER'S delay/tone, not the defaults. The modal is already
    // up either way; silence() mid-wait still wins (pending re-checked).
    unawaited(
      (_restoreDone ?? Future<void>.value()).then((_) {
        if (!ref.mounted || !state.pending) return;
        _delayTimer?.cancel();
        _delayTimer = Timer(Duration(seconds: state.delaySec), _startRinging);
      }),
    );
  }

  void _startRinging() {
    if (!state.pending) return;
    // Not loaded from the rig yet: ring (a safety alarm fails loud, not quiet).
    if (ref.read(notificationsSettingsProvider).value?.soundAlert == false) {
      // Sound muted: stay pending — the modal remains up until Silence or
      // safety.safe, it just never rings.
      return;
    }
    state = state.copyWith(pending: false, ringing: true);
    // §41.1 — a phone also vibrates; desktops only ring.
    if (ref.read(companionModeProvider)) {
      ref.read(safetyAlarmHapticsProvider).start();
    }
    _player ??= (playerFactory ?? AudioplayersAlarmPlayer.new)();
    unawaited(
      _player!
          .playLoop(safetyAlarmTones[state.tone] ?? safetyAlarmTones['siren']!)
          .catchError((Object e) => debugPrint('safety alarm play failed: $e')),
    );
  }

  /// Stops the countdown and/or the tone — the modal's Silence button and
  /// the daemon's `safety.safe` both land here.
  void silence() {
    _trackingRunIds.clear();
    // Silenced is answered: a held run's later resume must not keep ringing
    // for a weather alarm the user already silenced (2026-12-04 review).
    _weatherActive = false;
    _delayTimer?.cancel();
    _delayTimer = null;
    if (state.ringing) {
      unawaited(_player?.stop());
      ref.read(safetyAlarmHapticsProvider).stop();
    }
    if (state.pending || state.ringing) {
      state = state.copyWith(pending: false, ringing: false);
    }
  }

  void _teardown() {
    _delayTimer?.cancel();
    _player?.dispose();
    _player = null;
  }
}

/// The alarm's reason for a `safety.emergency_stop` on its own.
const kEmergencyStopReason = 'EMERGENCY STOP triggered';

/// The alarm's reason for a tracking-stop hold whose `sequence.paused` frame
/// carries no text.
const kTrackingLostReason = 'The mount stopped tracking. The run is paused.';

final safetyAlarmProvider =
    NotifierProvider<SafetyAlarmController, SafetyAlarmState>(
      SafetyAlarmController.new,
    );

/// The alarm is on the screen, ringing or about to.
final safetyAlarmShowingProvider = Provider<bool>(
  (ref) => ref.watch(safetyAlarmProvider.select((a) => a.pending || a.ringing)),
);
