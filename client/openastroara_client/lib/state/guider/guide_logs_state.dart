import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show compute, immutable;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../models/guider_status.dart';
import '../../models/server.dart';
import '../../services/guider_logs_api.dart';
import '../../util/guide_log_stats.dart';
import '../../util/guide_range.dart';
import '../../util/observing_night.dart';
import '../../util/phd2_guide_log.dart';
import '../saved_server_state.dart';
import 'guide_graph_settings.dart';
import 'guider_state.dart';

/// Builds a [GuiderLogsClient] for a server. Overridable in tests.
final guiderLogsApiFactoryProvider =
    Provider<GuiderLogsClient Function(AraServer)>((ref) => GuiderLogsApi.new);

final guiderLogsApiProvider = Provider.autoDispose<GuiderLogsClient?>((ref) {
  final server = ref.watch(activeServerProvider);
  if (server == null) return null;
  final api = ref.watch(guiderLogsApiFactoryProvider)(server);
  ref.onDispose(api.close);
  return api;
});

/// How often the open log is read again while the guider guides.
const Duration kGuideStatsEvery = Duration(seconds: 30);

/// A log longer than this is read in an isolate, so the page keeps moving.
const int _kLongLog = 200000;

/// What the Guide Stats page shows. No [log]: the newest; no [session]: the
/// log's last. So a page left alone goes on to the next session by itself.
@immutable
class GuideStatsPick {
  const GuideStatsPick({
    this.log,
    this.session,
    this.range,
    this.follows = true,
    this.includeSettling = false,
  });

  final String? log;

  /// When the session began.
  final DateTime? session;

  /// Null: the whole session.
  final GuideRange? range;

  /// Without the [range] it shows the newest session, whichever that is.
  final bool follows;
  final bool includeSettling;
}

class GuideStatsPickNotifier extends Notifier<GuideStatsPick> {
  @override
  GuideStatsPick build() => const GuideStatsPick();

  /// Null for both follows the newest session.
  void open({String? log, DateTime? session}) => state = GuideStatsPick(
    log: log,
    session: session,
    follows: log == null,
    includeSettling: state.includeSettling,
  );

  /// Stays on [session] of [log]: a newer one would have no such stretch.
  void select(String log, DateTime session, GuideRange range) =>
      state = GuideStatsPick(
        log: log,
        session: session,
        range: range,
        follows: state.follows,
        includeSettling: state.includeSettling,
      );

  /// The whole session again.
  void clearRange() => state.follows
      ? open()
      : open(log: state.log, session: state.session);

  void setIncludeSettling(bool on) => state = GuideStatsPick(
    log: state.log,
    session: state.session,
    range: state.range,
    follows: state.follows,
    includeSettling: on,
  );
}

final guideStatsPickProvider =
    NotifierProvider.autoDispose<GuideStatsPickNotifier, GuideStatsPick>(
      GuideStatsPickNotifier.new,
    );

/// Whether a guider in [state] is in a guiding session, so that its log grows.
bool guiderStateInSession(GuiderRuntimeState? state) => const {
  GuiderRuntimeState.guiding,
  GuiderRuntimeState.settling,
  GuiderRuntimeState.dithering,
  GuiderRuntimeState.starLost,
  GuiderRuntimeState.paused,
}.contains(state);

final guiderInSessionProvider = Provider.autoDispose<bool>(
  (ref) => guiderStateInSession(
    ref.watch(guiderStatusProvider.select((s) => s.value?.runtimeState)),
  ),
);

/// The rig's guide logs, and the open one read.
@immutable
class GuideLogBook {
  const GuideLogBook({required this.logs, this.log, this.sessions = const []});

  /// Newest first.
  final List<GuiderLogFile> logs;

  /// Null when no log on the rig has a session in it.
  final GuiderLogFile? log;

  /// [log]'s, newest first; none when it was picked and has none.
  final List<Phd2LogSession> sessions;

  /// The rig's clock at [now]. The log has the rig's local time with no zone,
  /// and this device may be in another: the guider's last line says how far the
  /// two are apart. This device's own clock when the log cannot say.
  DateTime rigTime(DateTime now) {
    final last = sessions.isEmpty ? null : guideSessionEnd(sessions.first);
    if (last == null) return now.toLocal();
    final modified = log!.modifiedUtc;
    final ahead = DateTime.utc(
      last.year,
      last.month,
      last.day,
      last.hour,
      last.minute,
      last.second,
    ).difference(modified);
    // No zone is so far away: a file that was copied, or a clock set later.
    if (ahead.abs() > const Duration(hours: 15)) return now.toLocal();
    final t = now.toUtc().add(ahead);
    return DateTime(t.year, t.month, t.day, t.hour, t.minute, t.second);
  }

  bool tonight(DateTime? t, DateTime now) => isTonight(t, rigTime(now));
}

/// When [s] ended, or its last frame while it runs.
DateTime guideSessionEnd(Phd2LogSession s) =>
    s.endedAt ?? s.frames.last.at;

/// The logs read so far, for as long as the page is open: one that has not
/// changed is not sent again.
class _GuideLogReader {
  _GuideLogReader(this._api);

  final GuiderLogsClient _api;
  final _read = <GuiderLogFile, Future<List<Phd2LogSession>>>{};

  /// Newest first.
  Future<List<Phd2LogSession>> sessions(GuiderLogFile log) {
    _read.removeWhere((f, _) => f.name == log.name && f != log);
    return _read[log] ??= _ask(log);
  }

  Future<List<Phd2LogSession>> _ask(GuiderLogFile log) async {
    try {
      final text = await _api.read(log.name);
      return text.length > _kLongLog
          ? await compute(_parse, text)
          : _parse(text);
    } on Object {
      unawaited(_read.remove(log));
      rethrow;
    }
  }

  static List<Phd2LogSession> _parse(String text) => [
    ...Phd2GuideLog.parse(text).sessions.reversed,
  ];
}

final _guideLogReaderProvider = Provider.autoDispose<_GuideLogReader?>(
  (ref) => switch (ref.watch(guiderLogsApiProvider)) {
    final api? => _GuideLogReader(api),
    null => null,
  },
);

/// The guide logs of the rig, null while no rig is saved. Read again every
/// [kGuideStatsEvery] while the guider guides, and once when it stops; a read
/// that fails keeps the log on screen ([AsyncValue.value]) beside its error.
class GuideLogsNotifier extends AsyncNotifier<GuideLogBook?> {
  @override
  Future<GuideLogBook?> build() async {
    final api = ref.watch(guiderLogsApiProvider);
    final reader = ref.watch(_guideLogReaderProvider);
    final guiding = ref.watch(guiderInSessionProvider);
    final picked = ref.watch(guideStatsPickProvider.select((p) => p.log));
    if (api == null || reader == null) return null;
    try {
      return await _load(api, reader, picked);
    } finally {
      if (guiding && ref.mounted) {
        ref.onDispose(Timer(kGuideStatsEvery, ref.invalidateSelf).cancel);
      }
    }
  }

  static Future<GuideLogBook> _load(
    GuiderLogsClient api,
    _GuideLogReader reader,
    String? picked,
  ) async {
    final logs = await api.list();
    for (final log in logs) {
      if (log.name == picked) {
        return GuideLogBook(
          logs: logs,
          log: log,
          sessions: await reader.sessions(log),
        );
      }
    }
    // The newest is empty from the guider's start until it guides.
    for (final log in logs) {
      final sessions = await reader.sessions(log);
      if (sessions.isNotEmpty) {
        return GuideLogBook(logs: logs, log: log, sessions: sessions);
      }
    }
    return GuideLogBook(logs: logs);
  }
}

final guideLogsProvider =
    AsyncNotifierProvider.autoDispose<GuideLogsNotifier, GuideLogBook?>(
      GuideLogsNotifier.new,
      // The page has its own Try again, and reads again by itself.
      retry: (_, _) => null,
    );

/// The session on the page, and the figures of the stretch picked in it.
class GuideStatsView {
  GuideStatsView({
    required this.log,
    required this.session,
    required this.live,
    required this.range,
    required this.frames,
    required this.counted,
    required this.stats,
  });

  final GuiderLogFile log;
  final Phd2LogSession session;

  /// It runs now.
  final bool live;

  /// Null: the whole session.
  final GuideRange? range;

  /// The frames of [range], and those of them that the figures are from.
  final List<Phd2LogFrame> frames;
  final List<Phd2LogFrame> counted;
  final GuideLogStats stats;

  /// The half height of the graphs, in arcseconds or, without a scale, pixels.
  /// From the whole session, so that it stays as a part is picked.
  late final double half = guideStatsHalf(
    GuideLogStats.counted(session.frames),
    session.pixelScaleArcsec ?? 1,
  );
}

/// The lowest step of the guiding graph's ladder that holds 99.5 % of [frames],
/// so that one gust does not flatten a whole night. What is over it stands at
/// the graph's edge.
double guideStatsHalf(List<Phd2LogFrame> frames, double scale) {
  final errors = [
    for (final f in frames)
      math.max(f.raPx!.abs(), f.decPx!.abs()) * scale,
  ]..sort();
  const steps = GuideGraphSettings.yRanges;
  if (errors.isEmpty) return steps[1];
  final most = errors[((errors.length - 1) * 0.995).floor()];
  return steps.firstWhere((s) => s >= most, orElse: () => steps.last);
}

/// Null while there is no session to show.
final guideStatsViewProvider = Provider.autoDispose<GuideStatsView?>((ref) {
  final book = ref.watch(guideLogsProvider.select((s) => s.value));
  final log = book?.log;
  if (book == null || log == null || book.sessions.isEmpty) return null;
  final pick = ref.watch(guideStatsPickProvider);
  final session = book.sessions.firstWhere(
    (s) => s.beganAt == pick.session,
    orElse: () => book.sessions.first,
  );
  final range = session.beganAt == pick.session ? pick.range : null;
  final frames = range == null
      ? session.frames
      : [
          for (final f in session.frames)
            if (!f.at.isBefore(range.from) && !f.at.isAfter(range.to)) f,
        ];
  return GuideStatsView(
    log: log,
    session: session,
    live:
        log == book.logs.first &&
        session == book.sessions.first &&
        session.endedAt == null &&
        ref.watch(guiderInSessionProvider),
    range: range,
    frames: frames,
    counted: GuideLogStats.counted(
      frames,
      includeSettling: pick.includeSettling,
    ),
    stats: GuideLogStats.compute(
      frames,
      pixelScaleArcsec: session.pixelScaleArcsec,
      includeSettling: pick.includeSettling,
    ),
  );
});
