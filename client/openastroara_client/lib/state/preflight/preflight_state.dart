import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../models/preflight_checklist.dart';
import '../../models/sequence/sequence_summary.dart';
import '../../models/server.dart';
import '../../services/preflight_api.dart';
import '../../services/preflight_prefs_service.dart';
import '../alarm/alarm_sound_state.dart';
import '../client_settings_state.dart';
import '../prefs_sync.dart';
import '../saved_server_state.dart';
import '../sequencer/sequence_list_state.dart';
import '../settings/notifications_settings_state.dart';
import '../settings/site_settings_state.dart';
import '../setup/setup_readiness.dart';
import '../sky_atlas/tonight_sky_state.dart' show skyClockProvider;
import '../ws/client_session_state.dart';
import '../../util/sky_tonight.dart';

/// Test seam: how a [PreflightApi] is built for the active server.
final preflightApiFactoryProvider = Provider<PreflightApi Function(AraServer)>(
  (ref) => PreflightApi.new,
);

final preflightPrefsProvider = Provider<PreflightPrefsService>(
  (ref) => PreflightPrefsService(),
);

/// The wall clock the night key and the darkness test use (tests pin it).
final preflightClockProvider = Provider<DateTime Function()>(
  (_) => DateTime.now,
);

/// §58.14 — tonight's checklist from the daemon. Null = no server, or a daemon
/// that predates the route. An unreachable daemon is an error state (the pane
/// says so; the bedtime card never fires on it).
class PreflightChecklistNotifier extends AsyncNotifier<PreflightChecklist?> {
  @override
  Future<PreflightChecklist?> build() async {
    final server = ref.watch(activeServerProvider);
    if (server == null) return null;
    // The alarm sound saved anew, here or on another device: read it again.
    // Compared with the switch last seen: an answer on its way may be old. Not
    // seen yet: with what the checklist says.
    bool? saved() =>
        ref.read(notificationsSettingsProvider.notifier).saved?.soundAlert;
    var sound = saved();
    ref.listen(notificationsSettingsProvider, (_, _) {
      final now = saved();
      final before = sound ?? state.value?.alarmSoundEnabled;
      sound = now ?? sound;
      if (before != null && now != null && now != before) ref.invalidateSelf();
    });
    final api = ref.read(preflightApiFactoryProvider)(server);
    final PreflightChecklist? night;
    try {
      night = await api.fetchToday();
    } finally {
      api.close();
    }
    if (night == null || !ref.mounted || !_ringsHere(night)) return night;
    return night.withSoundProblem(await _soundProblem());
  }

  /// Whether the alarm that the check names is that of this device. What another
  /// device can play is not known here.
  bool _ringsHere(PreflightChecklist night) =>
      night.alarmSoundEnabled &&
      night.alarmDevice == ClientSessionNotifier.localHostname() &&
      ref.read(clientSessionProvider).holdsSlot;

  /// Looks without a sound. No answer is a problem, as it is for the alarm; the
  /// look itself gives up after 3 s, so the check never waits for long.
  static Future<AlarmSoundProblem?> _soundProblem() async {
    try {
      return await alarmSoundCheck().timeout(
        const Duration(seconds: 4),
        onTimeout: () => AlarmSoundProblem.noAnswer,
      );
    } catch (_) {
      return AlarmSoundProblem.failed;
    }
  }

  /// Re-run the self-test (the pane's Refresh, and the card before it shows:
  /// the user is about to go to bed on this answer, so it is never stale).
  Future<PreflightChecklist?> refresh() {
    ref.invalidateSelf();
    return future;
  }
}

final preflightChecklistProvider =
    AsyncNotifierProvider<PreflightChecklistNotifier, PreflightChecklist?>(
      PreflightChecklistNotifier.new,
    );

class PreflightPromptState {
  /// Fire the bedtime card now.
  final bool shouldPrompt;

  /// Tonight has already been answered on this device.
  final bool acknowledgedTonight;
  const PreflightPromptState({
    required this.shouldPrompt,
    required this.acknowledgedTonight,
  });
}

/// §58.14 — when to show the bedtime card: a sequence is running, the site is
/// dark, and tonight has not been answered yet. Follows the 5-minute sky tick
/// and the sequence list, so a run started after dusk still gets its card.
class PreflightPromptNotifier extends AsyncNotifier<PreflightPromptState> {
  Set<String> _acknowledged = const {};

  // #1644 — the answered nights follow the user across devices: the union of
  // this device's and the rig's, capped like the local file.
  SyncedPref<Set<String>> get _synced {
    final svc = ref.read(preflightPrefsProvider);
    Set<String> union(Set<String> a, Set<String> b) => {...b, ...a};
    return SyncedPref<Set<String>>(
      key: 'preflight_nights',
      readLocal: () async {
        final nights = await svc.loadAcknowledgedNights();
        return nights.isEmpty ? null : nights;
      },
      writeLocal: svc.saveAcknowledgedNights,
      encode: (nights) => PreflightPrefsService.capped(nights),
      decode: (raw) => raw is List ? raw.whereType<String>().toSet() : null,
      pushOver: union,
      applyOver: union,
    );
  }

  Future<void> _syncFromRig() async {
    final synced = await ref.read(prefsSyncProvider).reconcile(_synced);
    if (synced == null || !ref.mounted || _acknowledged.containsAll(synced)) {
      return;
    }
    // Nights another device answered: rebuild so the card stays away.
    _acknowledged = {..._acknowledged, ...synced};
    ref.invalidateSelf();
  }

  @override
  Future<PreflightPromptState> build() async {
    ref.listen(clientSettingsProvider, (_, next) {
      if (next.hasValue) unawaited(_syncFromRig());
    }, fireImmediately: true);
    // Merge, never replace: a rebuild that started before acknowledgeTonight()
    // and lands after it must not resurrect the card from a stale disk read.
    _acknowledged = {
      ..._acknowledged,
      ...await ref.read(preflightPrefsProvider).loadAcknowledgedNights(),
    };
    ref.watch(skyClockProvider);
    // Not loaded: never dark, so no bedtime prompt (ADR 0015).
    final site = ref.watch(siteSettingsProvider).value;
    // Await the list (not its AsyncValue): the first build must not answer
    // "nothing running" while the list is still loading.
    List<SequenceListItem>? runs;
    try {
      runs = await ref.watch(sequenceListProvider.future);
    } catch (_) {
      runs = null; // an unreachable daemon: nothing to prompt about
    }
    final now = ref.read(preflightClockProvider)();
    final nightKey = preflightNightKey(now);
    final acked = _acknowledged.contains(nightKey);
    return PreflightPromptState(
      shouldPrompt: shouldPromptPreflight(
        sequenceRunning: anySequenceLive(runs),
        dark: isDarkNow(site, nowUtc: now),
        nightKey: nightKey,
        acknowledgedNights: _acknowledged,
      ),
      acknowledgedTonight: acked,
    );
  }

  /// "All good — let me go to bed" (or Adjust): tonight is answered on this
  /// device; the card stays reachable on Setup → Before you sleep.
  Future<void> acknowledgeTonight() async {
    final key = preflightNightKey(ref.read(preflightClockProvider)());
    _acknowledged = {..._acknowledged, key};
    state = const AsyncData(
      PreflightPromptState(shouldPrompt: false, acknowledgedTonight: true),
    );
    final nights = _acknowledged;
    await ref.read(preflightPrefsProvider).saveAcknowledgedNights(nights);
    if (ref.mounted) await ref.read(prefsSyncProvider).push(_synced, nights);
  }
}

final preflightPromptProvider =
    AsyncNotifierProvider<PreflightPromptNotifier, PreflightPromptState>(
      PreflightPromptNotifier.new,
    );

/// A run the user could sleep through: running, starting or paused (a paused
/// run still needs the rig watched).
bool anySequenceLive(List<SequenceListItem>? runs) =>
    runs?.any(
      (s) => switch (s.currentRunState) {
        SequenceRunState.running ||
        SequenceRunState.starting ||
        SequenceRunState.paused ||
        SequenceRunState.pausedAwaitingUser => true,
        _ => false,
      },
    ) ??
    false;

/// Setup → Before you sleep readiness glyph. Pure — unit-tested.
/// problem = a failing item or a flip below the floor; done = answered tonight
/// with nothing to look at; pending otherwise (not read yet, no daemon, not
/// answered, or answered with a warning: the check mark would call it good).
SetupStepState preSleepStepState(
  AsyncValue<PreflightChecklist?> checklist,
  bool acknowledgedTonight,
) {
  final c = checklist.asData?.value;
  if (c == null) return SetupStepState.pending;
  if (c.hasFailure) return SetupStepState.problem;
  return acknowledgedTonight && c.ready
      ? SetupStepState.done
      : SetupStepState.pending;
}

final setupPreSleepStateProvider = Provider<SetupStepState>((ref) {
  final acked =
      ref.watch(preflightPromptProvider).asData?.value.acknowledgedTonight ??
      false;
  return preSleepStepState(ref.watch(preflightChecklistProvider), acked);
});

/// Bumped by the bedtime card's Adjust button so the Setup tab opens on the
/// Before you sleep step (the tab's selected step is otherwise local state).
class SetupPreSleepRequestNotifier extends Notifier<int> {
  @override
  int build() => 0;
  void request() => state++;
}

final setupPreSleepRequestProvider =
    NotifierProvider<SetupPreSleepRequestNotifier, int>(
      SetupPreSleepRequestNotifier.new,
    );
