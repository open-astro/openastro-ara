import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/sequence/imaging_run_body.dart' show scheduledStartOf;
import '../models/sequence/sequence_summary.dart';
import '../util/sky_tonight.dart'
    show darkStart, restOfNightSpan, scheduleAllowed;
import 'settings/site_settings_state.dart';
import 'simple_run_state.dart' show SimpleRun, simpleRunOver, simpleRunProvider;
import 'sky_atlas/tonight_sky_state.dart';

/// What was picked in Plan's sheet and is not on the rig yet: an hour, or now
/// ([at] null), which the rig has no step for. [made]: when it was picked.
typedef SimpleStartPick = ({DateTime? at, DateTime made});

/// The dawn that ends the night of [t]: 06:00 where the site has none.
DateTime _dawnAfter(SiteSettings? site, DateTime t) {
  if (restOfNightSpan(site, t.toUtc()) case final night?) {
    return night.to.toLocal();
  }
  final at = t.toLocal();
  final six = DateTime(at.year, at.month, at.day, 6);
  return six.isAfter(at) ? six : DateTime(at.year, at.month, at.day + 1, 6);
}

/// The start hour in the [body] of a list not started yet. The body holds an
/// hour and no date: it is the next such hour up to the morning after the
/// coming night, else the last one, which has passed.
// shortcut: an hour of tomorrow evening, picked tonight, reads as passed on
// another device; the wait would have to hold its date.
DateTime? simpleListHour(
  Map<String, dynamic> body, {
  required SiteSettings? site,
  required DateTime now,
  int? daemonUtcOffsetMinutes,
}) {
  final next = scheduledStartOf(
    body,
    now: now,
    within: const Duration(days: 1),
    daemonUtcOffsetMinutes: daemonUtcOffsetMinutes,
  );
  final morning = _dawnAfter(site, now).add(const Duration(hours: 6));
  return next == null || !next.isAfter(morning)
      ? next
      : DateTime(next.year, next.month, next.day - 1, next.hour, next.minute);
}

/// When Simple Mode's plan starts: the one place that decides it.
extension SimpleStartHour on SimpleRun {
  /// When a start at [now] lets the plan begin, or null for at once: the hour
  /// picked, else the list's own, else [dark]. One that has passed is now until
  /// its night is over, and nothing after that. The sheet shows it, and every
  /// start sends it (#2501).
  DateTime? startHour({
    required SiteSettings? site,
    required DateTime? dark,
    required DateTime now,
  }) => switch (_chosen(site, now)) {
    (:final at) => at,
    null => dark != null && dark.isAfter(now) ? dark : null,
  };

  /// Nothing picked holds, here or on the rig: the start is at dark.
  bool waitsForDark({required SiteSettings? site, required DateTime now}) =>
      _chosen(site, now) == null;

  /// The hour picked that still holds; at null: now.
  ({DateTime? at})? _chosen(SiteSettings? site, DateTime now) {
    for (final (at, from) in [
      (startPick?.at, startPick?.made),
      (startAt, startAt),
    ]) {
      if (at != null && at.isAfter(now)) return (at: at);
      if (from != null && now.isBefore(_dawnAfter(site, from))) {
        return (at: null);
      }
    }
    return null;
  }
}

/// [SimpleStartHour.startHour] for the screens.
final simpleStartHourProvider = Provider.autoDispose<DateTime?>((ref) {
  ref.watch(skyClockProvider);
  return ref.watch(simpleRunProvider).startHour(
    site: ref.watch(siteSettingsProvider).value,
    dark: ref.watch(simpleDarkStartProvider),
    now: ref.watch(clockProvider)(),
  );
});

/// [t]'s time of day at its next occurrence after [now], on the wheel's
/// 5-minute grid.
DateTime simpleNextAt(DateTime t, DateTime now) {
  final at = DateTime(now.year, now.month, now.day, t.hour, t.minute ~/ 5 * 5);
  return at.isAfter(now) ? at : at.add(const Duration(days: 1));
}

/// When it gets dark tonight (local), or null once dark: worked out once per
/// site and 5-minute tick, not on every rebuild of the sheet (a minute-by-
/// minute sun scan).
final simpleDarkStartProvider = Provider.autoDispose<DateTime?>((ref) {
  ref.watch(skyClockProvider);
  return darkStart(
    ref.watch(siteSettingsProvider).value,
    ref.watch(clockProvider)().toUtc(),
  )?.toLocal();
});

/// Whether a start time can be picked now: not from the night's end until
/// sunrise (the daemon would read it as yesterday's and start at once).
final simpleScheduleAllowedProvider = Provider.autoDispose<bool>((ref) {
  ref.watch(skyClockProvider);
  return scheduleAllowed(
    ref.watch(siteSettingsProvider).value,
    ref.watch(clockProvider)().toUtc(),
  );
});

/// When the plan [id] with the start time [startAt] starts, while that is still
/// to come. Null once its run is over (it gave up, failed or was stopped):
/// nothing starts at that time any more, so nothing may say that it does.
DateTime? simpleStartAhead(
  String? id,
  DateTime? startAt,
  SequenceRunStateInfo? info,
  DateTime now,
) {
  final over =
      id != null && info?.sequenceId == id && simpleRunOver(info?.state);
  return startAt != null && startAt.isAfter(now) && !over ? startAt : null;
}
