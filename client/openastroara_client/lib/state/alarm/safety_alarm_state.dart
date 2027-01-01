import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show HapticFeedback;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';

import '../../models/safety_verdict.dart';
import '../../models/server.dart';
import '../../models/ws_event.dart';
import '../../services/safety_verdict_api.dart';
import '../rig_prompts_state.dart';
import '../saved_server_state.dart';
import '../sequencer/sequence_list_state.dart';
import '../server_state.dart' show sameRig;
import '../settings/notifications_settings_state.dart';
import '../simple_mode_state.dart' show companionModeProvider;
import '../ws/ws_providers.dart';
import 'alarm_sound_state.dart';
import 'local_emergency_stop_state.dart';

export 'alarm_sound_state.dart' show SafetyAlarmPlayer, AudioplayersAlarmPlayer;

/// §35.5 bundled tones (generated sine-synth loops shipped in assets/audio/).
const safetyAlarmTones = <String, String>{
  'siren': 'audio/alarm_siren.wav',
  'beeps': 'audio/alarm_beeps.wav',
  'chime': 'audio/alarm_chime.wav',
};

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

  /// [pending] with no tone to follow: the app opened on an unsafe rig that
  /// runs no plan.
  final bool quiet;

  /// The tone is looping right now.
  final bool ringing;

  /// What tripped — shown on the alarm modal.
  final String reason;

  /// When the conditions turned unsafe; null when the rig did not say, and for
  /// an alarm that is not the weather's.
  final DateTime? since;

  final int delaySec;
  final String tone;

  const SafetyAlarmState({
    this.pending = false,
    this.quiet = false,
    this.ringing = false,
    this.reason = '',
    this.since,
    this.delaySec = 5,
    this.tone = 'siren',
  });

  /// On the screen, ringing or about to.
  bool get showing => pending || ringing;

  /// Ringing or about to: no other sound beside it.
  bool get sounds => ringing || (pending && !quiet);

  SafetyAlarmState copyWith({
    bool? pending,
    bool? quiet,
    bool? ringing,
    String? reason,
    DateTime? Function()? since,
    int? delaySec,
    String? tone,
  }) => SafetyAlarmState(
    pending: pending ?? this.pending,
    quiet: quiet ?? this.quiet,
    ringing: ringing ?? this.ringing,
    reason: reason ?? this.reason,
    since: since == null ? this.since : since(),
    delaySec: delaySec ?? this.delaySec,
    tone: tone ?? this.tone,
  );
}

/// Reads the active rig's verdict; null when no server is saved.
final safetyVerdictApiProvider = Provider<SafetyVerdictClient?>((ref) {
  final server = ref.watch(activeServerProvider);
  if (server == null) return null;
  final api = SafetyVerdictApi(server);
  ref.onDispose(api.close);
  return api;
});

/// What keeps the alarm up, in the order its reasons are shown.
enum SafetyAlarmCause { emergency, tracking, weather }

/// How long until a rig that gave no clear answer is asked again: its own poll
/// of the safety monitor.
const kSafetyVerdictRetry = Duration(seconds: 10);

/// §35.5 — the audible alarm. `safety.unsafe` / `safety.emergency_stop`
/// arrive BEFORE the daemon's reaction runs (the §35.4 contract exists for
/// exactly this), so the modal pops immediately and the tone starts after the
/// configured silent delay (default 5 s — a glance at the screen beats a
/// 3 a.m. siren for a passing cloud you were watching anyway). `safety.safe`
/// auto-silences the weather's alarm. The modal's Silence button stops any
/// alarm, and only it stops an emergency stop's: a sky that clears says nothing
/// of a stop that nobody has seen (#2467). The master on/off is the existing
/// Notifications "Sound alert" toggle.
///
/// 2026-12-03 — a run held because the mount stopped tracking
/// (`sequence.paused` with reason_code `tracking_lost`) rings too, with the
/// daemon's plain reason; that run's resume or end silences it, and so does
/// a later `sequence.paused` for that run with no `tracking_lost` reason.
///
/// #2467 — events are missed while the app is away, so the rig's own verdict is
/// read when the link comes up and when the app comes back ([readFromRig]). It
/// starts a weather alarm that was missed and ends one that is over, and nothing
/// else: not an emergency stop, not a tracking stop. No answer changes nothing.
/// An emergency stop from the gap, which the rig sends again, is over: it is told
/// with its time ([RigPromptKind.emergencyStopMissed]) and does not ring.
class SafetyAlarmController extends Notifier<SafetyAlarmState> {
  Timer? _delayTimer;
  SafetyAlarmPlayer? _player;
  // The runs whose tracking-stop hold rang the alarm; only their resume or
  // end silences it (never a weather alarm). A set: parallel runs can both be
  // held (2026-12-04 review).
  final Set<String> _trackingRunIds = {};
  // What stands, with its reason (2026-12-04 review): weather until
  // `safety.safe`, a tracking stop until its runs go on, an emergency stop until
  // Silence. The alarm ends only when all are settled.
  final Map<SafetyAlarmCause, String> _standing = {};
  // The newest spell of unsafe weather known, by its start on the rig's clock:
  // reads and events name the same spell with it.
  DateTime? _spell;
  // Why the rig can't tell whether the weather that stands is over.
  List<String> _unread = const [];
  // The user silenced [_spell]: neither a read nor an event sent again raises it.
  bool _spellSilenced = false;
  // The rig that [_spell] is of.
  AraServer? _rig;

  // ─── the read of the rig's verdict ───
  Timer? _readAgain;
  // The last read asked for; a live event makes it old too.
  int _read = 0;
  // The rig answered on this link: an event it sends again only has it asked again.
  bool _answered = false;
  // The link was up and went down since the app started.
  bool _linkWasLost = false;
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
          // An older rig sends no `since`: the event itself is as old.
          final since = SafetyVerdict.sinceOf(event.payload) ?? event.ts;
          if (!_isNews(event, since)) return;
          _onUnsafe(SafetyVerdict.reasonsOf(event.payload), since);
        case 'safety.emergency_stop':
          if (event.replayed) {
            ref.read(rigPromptsProvider.notifier).emergencyStopMissed(event.ts);
            return;
          }
          // Pressed on this device: no alarm for the person who is standing
          // here. One that already stands for another reason stays.
          if (ref.read(localEmergencyStopProvider.notifier).recent) return;
          trigger(SafetyAlarmCause.emergency, kEmergencyStopReason);
        case 'safety.safe':
          if (_isNews(event, event.ts)) _onWeatherOver();
        case 'sequence.paused':
          if (event.payload['reason_code'] != 'tracking_lost') {
            // The held run paused again for another reason: the user's
            // Resume settled the tracking stop (the daemon took its reason)
            // and the run now waits on something else, such as a mount at
            // rest after a flip. That pause says so on its own.
            _onRunSettled(event);
            return;
          }
          final text = event.payload['reason_text'];
          trigger(
            SafetyAlarmCause.tracking,
            text is String && text.isNotEmpty ? text : kTrackingLostReason,
          );
          // Recorded even under a weather alarm, so `safety.safe` leaves the
          // ringing to this held run.
          final heldRun = event.payload['sequence_id'];
          if (heldRun is String) _trackingRunIds.add(heldRun);
        case 'sequence.started':
          if (state.quiet) _startSound();
        case 'sequence.resumed' ||
            'sequence.stopped' ||
            'sequence.aborted' ||
            'sequence.complete' ||
            'sequence.failed':
          _onRunSettled(event);
      }
    });
    ref.listen(activeServerProvider, (_, server) {
      if (server == null) return;
      if (_rig case final rig? when !sameRig(rig, server)) {
        _spell = null; // on the clock of the other rig
        _spellSilenced = false;
        _settleAll(); // what stands is of the other rig too
      }
      _rig = server;
    }, fireImmediately: true);
    ref.listen(serverLinkUpProvider, (wasUp, up) {
      if (up) {
        unawaited(readFromRig());
      } else {
        _forgetRead();
        _answered = false;
        _linkWasLost |= wasUp ?? false;
      }
    }, fireImmediately: true);
    _restoreDone = _restore();
    unawaited(_restoreDone);
    return const SafetyAlarmState();
  }

  void _onRunSettled(WsEvent event) {
    if (!_trackingRunIds.remove(event.payload['sequence_id'])) return;
    if (_trackingRunIds.isEmpty) _standing.remove(SafetyAlarmCause.tracking);
    _endIfSettled();
  }

  // ─── the weather ───

  /// Whether a `safety.*` event of the rig's time [at] tells more than is known.
  /// One that is sent again after a reconnect does until the rig's answer is in,
  /// unless it is older than the newest spell; a live one always does, also more
  /// than a read on its way. The rig can have written an answer before it sends an
  /// event again, so such an event has it asked once more.
  bool _isNews(WsEvent event, DateTime at) {
    if (event.replayed) {
      unawaited(readFromRig());
      final spell = _spell;
      return !_answered && (spell == null || !at.isBefore(spell));
    }
    _forgetRead();
    _spellSilenced = false; // the rig sends one for a change only
    return true;
  }

  void _onUnsafe(List<String> reasons, DateTime? since, {bool sound = true}) {
    // A read of an older rig names no spell: it can't tell a new one.
    if (_spellSilenced && (since == null || since == _spell)) return;
    _spellSilenced = false;
    _spell = since;
    _unread = const [];
    trigger(
      SafetyAlarmCause.weather,
      reasons.isEmpty ? 'Conditions are UNSAFE' : reasons.join('; '),
      sound: sound,
    );
  }

  /// A tracking-stop alarm is not the weather's: only its run's resume or end
  /// (or Silence) stops it.
  void _onWeatherOver() {
    _standing.remove(SafetyAlarmCause.weather);
    _spellSilenced = false;
    _endIfSettled();
  }

  /// Reads the rig's verdict: after a start, a reconnect and a return to the
  /// app. It only reads; the rig's own poll reacts to the weather.
  Future<void> readFromRig() async {
    final api = ref.read(safetyVerdictApiProvider);
    if (api == null || !ref.read(serverLinkUpProvider)) return;
    _forgetRead();
    final read = _read;
    bool current() => ref.mounted && read == _read;
    SafetyVerdict? verdict;
    try {
      verdict = await api.read();
    } catch (e) {
      debugPrint('[safety alarm] could not read the verdict: $e');
      if (current()) _readAgainLater();
      return;
    }
    if (verdict == null || !current()) return;
    switch (verdict.state) {
      case SafetyVerdictState.unknown:
        // No event says that a source is back and safe, so an alarm asks on.
        if (!_standing.containsKey(SafetyAlarmCause.weather)) return;
        _unread = verdict.reasons;
        _showReasons();
        _readAgainLater();
      case SafetyVerdictState.safe || SafetyVerdictState.notWatched:
        _answered = true;
        _onWeatherOver();
      case SafetyVerdictState.unsafe:
        // An older rig names no spell: the events it sends again tell more.
        _answered = verdict.since != null;
        _onUnsafe(verdict.reasons, verdict.since, sound: _linkWasLost);
        // On the screen at once, before the rig has listed its plans.
        if (state.quiet && await _planOnRig() && current()) _startSound();
    }
  }

  void _readAgainLater() =>
      _readAgain = Timer(kSafetyVerdictRetry, readFromRig);

  void _forgetRead() {
    _read++;
    _readAgain?.cancel();
  }

  /// Also when the rig can't say: a safety alarm fails loud.
  Future<bool> _planOnRig() async {
    final api = ref.read(sequenceApiProvider);
    if (api == null) return true;
    try {
      return (await loadSequencePages(api)).any((s) => s.currentRunState?.isActive ?? false);
    } catch (e) {
      debugPrint('[safety alarm] could not read the plans: $e');
      return true;
    }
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

  /// Fires the alarm flow for [cause]. While an episode is already pending
  /// or ringing, a flapping monitor must not stack sirens — but the modal's
  /// reason follows, so the user learns the situation escalated. Master-gated by
  /// the Notifications "Sound alert" toggle. Without [sound] it stays silent,
  /// until something that has a sound joins it.
  @visibleForTesting
  void trigger(SafetyAlarmCause cause, String reason, {bool sound = true}) {
    _standing[cause] = reason;
    final silent = state.quiet || !state.showing;
    // The MODAL always pops on a safety event — the Sound alert toggle
    // gates only the tone (its copy promises exactly that). A muted user
    // still sees the visual alert; it just never rings.
    _showReasons();
    state = state.copyWith(pending: !state.ringing, quiet: silent && !sound);
    if (silent && sound) _startSound();
  }

  void _showReasons() {
    final weather = _standing.containsKey(SafetyAlarmCause.weather);
    final reasons = [
      for (final cause in SafetyAlarmCause.values) ?_standing[cause],
    ].join(' — plus: ');
    state = state.copyWith(
      reason: [reasons, if (weather) ..._unread].join('; '),
      since: () => weather ? _spell : null,
    );
  }

  /// The silent delay, then the tone.
  void _startSound() {
    state = state.copyWith(quiet: false);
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
    final player = _player ??=
        (playerFactory ?? AudioplayersAlarmPlayer.new)();
    final tone = safetyAlarmTones[state.tone] ?? safetyAlarmTones['siren']!;
    unawaited(
      ref
          .read(alarmSoundProblemProvider.notifier)
          .ring(() => player.playLoop(tone)),
    );
  }

  /// The modal's Silence button. Silenced is answered: a held run's later
  /// resume must not keep ringing for a weather alarm the user already silenced
  /// (2026-12-04 review), and neither must a reconnect in the same spell.
  void silence() {
    _spellSilenced |= _standing.containsKey(SafetyAlarmCause.weather);
    _settleAll();
  }

  void _settleAll() {
    _trackingRunIds.clear();
    _standing.clear();
    _endIfSettled();
  }

  /// Stops the countdown and/or the tone once nothing keeps the alarm up.
  void _endIfSettled() {
    if (_standing.isNotEmpty) return _showReasons();
    _delayTimer?.cancel();
    _delayTimer = null;
    if (state.ringing) {
      unawaited(_player?.stop());
      ref.read(safetyAlarmHapticsProvider).stop();
    }
    if (state.showing) {
      state = state.copyWith(pending: false, quiet: false, ringing: false);
    }
  }

  void _teardown() {
    _delayTimer?.cancel();
    _readAgain?.cancel();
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
  (ref) => ref.watch(safetyAlarmProvider.select((a) => a.showing)),
);
