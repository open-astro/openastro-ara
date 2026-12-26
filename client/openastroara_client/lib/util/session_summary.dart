import '../l10n/l10n.dart';
import '../models/sequence/sequence_summary.dart';
import '../services/notifications_api.dart';

/// §58.13 / #1138 — "what the user sees when they come back": the night's
/// outcome in one card, built from what the daemon already keeps (the run's
/// final state and the notifications it posted) rather than a new report
/// endpoint. Pure — unit-tested.
class SessionSummary {
  final String sequenceId;
  final String runId;

  /// As the user named it; may be empty.
  final String sequenceName;
  final SequenceRunState state;
  final String? targetName;
  final DateTime? startedUtc;

  /// When the run ended, or when the last incident landed for a run the
  /// daemon left paused awaiting the user (the §58.12 shutdown leaves it so).
  final DateTime? endedUtc;
  final int framesCaptured;

  /// Warning-and-above notifications posted during the run, newest first.
  final List<AraNotification> incidents;

  /// The three to name where there is no room for all: worst first.
  List<AraNotification> get worstIncidents =>
      ([...incidents]..sort(worstFirst)).take(3).toList();

  /// The run's end-state reason (`instruction_failed` when a step failed,
  /// `run_failed` when the run stopped on an error) and the rig's words.
  final String? reasonCode;
  final String? reasonText;

  const SessionSummary({
    required this.sequenceId,
    required this.runId,
    required this.sequenceName,
    required this.state,
    this.targetName,
    this.startedUtc,
    this.endedUtc,
    this.framesCaptured = 0,
    this.incidents = const [],
    this.reasonCode,
    this.reasonText,
  });

  /// A step failed or the run stopped on an error: not a clean night
  /// (2026-12-03: a refused go-to read "ran to completion" with no reason).
  bool get hadErrors =>
      state == SequenceRunState.failed ||
      (state == SequenceRunState.completed &&
          (reasonCode == 'instruction_failed' || reasonCode == 'run_failed'));

  /// "Session finished overnight" / "Session ended with errors" /
  /// "Session ended overnight" / "Session needs you".
  String title(AppLocalizations l) => switch (state) {
    SequenceRunState.completed when hadErrors => l.morningTitleErrors,
    SequenceRunState.completed => l.morningTitleFinished,
    SequenceRunState.pausedAwaitingUser => l.morningTitleNeedsYou,
    _ => l.morningTitleEnded,
  };

  /// The one-paragraph account: what happened to which sequence and when.
  String headline(AppLocalizations l) {
    final at = endedUtc == null ? null : _hhmm(endedUtc!);
    final name = sequenceName.trim().isEmpty ? l.morningUnnamed : sequenceName;
    final on = targetName == null || targetName!.trim().isEmpty
        ? name
        : '$name ($targetName)';
    final what = switch (state) {
      SequenceRunState.completed when hadErrors =>
        at == null ? l.morningErrors(on) : l.morningErrorsAt(on, at),
      SequenceRunState.completed =>
        at == null ? l.morningCompleted(on) : l.morningCompletedAt(on, at),
      SequenceRunState.failed =>
        at == null ? l.morningFailed(on) : l.morningFailedAt(on, at),
      SequenceRunState.stopped =>
        at == null ? l.morningStopped(on) : l.morningStoppedAt(on, at),
      SequenceRunState.pausedAwaitingUser =>
        at == null ? l.morningPaused(on) : l.morningPausedAt(on, at),
      _ => at == null ? l.morningEnded(on) : l.morningEndedAt(on, at),
    };
    // The rig's own words for what went wrong, after the line.
    final why = reasonText?.trim() ?? '';
    return hadErrors && why.isNotEmpty ? '$what $why' : what;
  }

  /// What an acknowledgement is keyed on: the run AND the state it was seen
  /// in. A dismissed "paused — needs you" card must not swallow the same
  /// run's later failure or completion (the card itself says "resume it").
  String get ackKey => ackKeyFor(runId, state);

  static String ackKeyFor(String runId, SequenceRunState state) =>
      '$runId:${state.name}';

  String framesLine(AppLocalizations l) => l.morningFrames(framesCaptured);

  static String _hhmm(DateTime utc) {
    final d = utc.toLocal();
    return '${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';
  }
}

/// The worst notification first; of two as bad, the newest.
int worstFirst(AraNotification a, AraNotification b) {
  final worse = b.severity.index.compareTo(a.severity.index);
  return worse != 0 ? worse : b.postedUtc.compareTo(a.postedUtc);
}

/// The run states a session summary is about: the run is over, or the daemon
/// parked it awaiting the user (§58.12 unattended shutdown leaves the run
/// paused so a morning resume is possible).
bool isSummaryWorthyState(SequenceRunState? s) =>
    s == SequenceRunState.completed ||
    s == SequenceRunState.failed ||
    s == SequenceRunState.stopped ||
    s == SequenceRunState.pausedAwaitingUser;

/// The daemon's own stamp for when this run's night ended: its `completedUtc`,
/// or — for a run parked `pausedAwaitingUser`, which the daemon never
/// completes — the newest notification the daemon tied to this sequence
/// (the §58.12 unattended-shutdown record is one). Null when neither exists:
/// the card then says "paused" without pretending to know when.
DateTime? sessionEndAnchor(
  SequenceRunStateInfo run,
  Iterable<AraNotification> notifications,
) {
  if (run.completedUtc != null) return run.completedUtc;
  final start = run.startedUtc;
  DateTime? newest;
  for (final n in notifications) {
    if (n.relatedEntityType != 'sequence' ||
        n.relatedEntityId != run.sequenceId) {
      continue;
    }
    if (start != null && n.postedUtc.isBefore(start)) continue;
    if (newest == null || n.postedUtc.isAfter(newest)) newest = n.postedUtc;
  }
  return newest;
}

/// Incidents are warning-and-above notifications posted from the run's start
/// until shortly after its end anchor (the shutdown ladder posts its record a
/// few minutes after the pause), newest first. The card has room for [cap]:
/// the worst stay, so later warnings never push a critical one out. With no
/// anchor at all only notifications the daemon tied to this sequence count — a
/// dew warning the morning after is not the night's story.
/// Pure: no wall clock.
List<AraNotification> incidentsFor(
  SequenceRunStateInfo run,
  Iterable<AraNotification> notifications, {
  Duration tail = const Duration(minutes: 20),
  int cap = 6,
}) {
  final start = run.startedUtc;
  if (start == null) return const [];
  final anchor = sessionEndAnchor(run, notifications);
  final end = anchor?.add(tail);
  bool related(AraNotification n) =>
      n.relatedEntityType == 'sequence' && n.relatedEntityId == run.sequenceId;
  final hits =
      notifications
          .where(
            (n) =>
                n.severity.index >= NotificationSeverity.warning.index &&
                !n.postedUtc.isBefore(start) &&
                (end != null ? !n.postedUtc.isAfter(end) : related(n)),
          )
          .toList()
        ..sort(worstFirst);
  return hits.take(cap).toList()
    ..sort((a, b) => b.postedUtc.compareTo(a.postedUtc));
}

/// Build the card for one run, or null when its state is not worth a card.
SessionSummary? buildSessionSummary({
  required SequenceListItem sequence,
  required SequenceRunStateInfo run,
  required Iterable<AraNotification> notifications,
}) {
  final state = run.state;
  if (state == null || !isSummaryWorthyState(state)) return null;
  return SessionSummary(
    sequenceId: run.sequenceId.isEmpty ? sequence.id : run.sequenceId,
    runId: run.runId,
    sequenceName: sequence.name,
    state: state,
    targetName: run.currentTargetName,
    startedUtc: run.startedUtc,
    endedUtc: sessionEndAnchor(run, notifications),
    framesCaptured: run.framesCaptured,
    incidents: incidentsFor(run, notifications),
    reasonCode: run.reasonCode,
    reasonText: run.reasonText,
  );
}

/// Which of several ended runs is "the night": the one that ended last
/// (a run with no end stamp falls back to its start).
SessionSummary? newestSummary(Iterable<SessionSummary> all) {
  SessionSummary? best;
  for (final s in all) {
    final t =
        s.endedUtc ?? s.startedUtc ?? DateTime.fromMillisecondsSinceEpoch(0);
    final bt =
        best?.endedUtc ??
        best?.startedUtc ??
        DateTime.fromMillisecondsSinceEpoch(0);
    if (best == null || t.isAfter(bt)) best = s;
  }
  return best;
}

/// Show the card only for a night the user did not watch end: not already
/// acknowledged, not seen ending live on this client, and recent enough to be
/// "overnight" rather than history.
/// [acknowledgedKeys] holds [SessionSummary.ackKey]s (run + state);
/// [seenEndingLive] holds run ids this client watched end in this session.
bool shouldShowSessionSummary(
  SessionSummary s, {
  required Set<String> acknowledgedKeys,
  required Set<String> seenEndingLive,
  required DateTime now,
  Duration maxAge = const Duration(hours: 36),
}) {
  if (acknowledgedKeys.contains(s.ackKey) || seenEndingLive.contains(s.runId)) {
    return false;
  }
  final t = s.endedUtc ?? s.startedUtc;
  if (t == null) return false;
  return now.difference(t) <= maxAge;
}
