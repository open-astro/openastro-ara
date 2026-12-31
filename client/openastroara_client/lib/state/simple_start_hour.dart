import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/sequence/sequence_summary.dart';
import '../util/sky_tonight.dart' show darkStart, scheduleAllowed;
import 'settings/site_settings_state.dart';
import 'simple_run_state.dart' show SimpleRun, simpleRunOver;
import 'sky_atlas/tonight_sky_state.dart';

/// When Simple Mode's plan starts: the one place that decides it.
extension SimpleStartHour on SimpleRun {
  /// When a start at [now] lets the plan begin, or null for at once: the hour
  /// picked, else the list's own, else [dark]. One that has passed is now. The
  /// sheet shows it, and every start sends it (#2501).
  DateTime? startHour({required DateTime? dark, required DateTime now}) {
    DateTime? ahead(DateTime? at) => at != null && at.isAfter(now) ? at : null;
    return switch (startPick) {
      (:final at) => ahead(at),
      null => ahead(startAt) ?? ahead(dark),
    };
  }
}

/// [t]'s time of day at its next occurrence after [now], on the wheel's
/// 5-minute grid.
DateTime simpleNextAt(DateTime t, DateTime now) {
  final at = DateTime(now.year, now.month, now.day, t.hour, t.minute ~/ 5 * 5);
  return at.isAfter(now) ? at : at.add(const Duration(days: 1));
}

/// When it gets dark tonight (local), or null once dark: worked out once per
/// site and 5-minute tick, not on every rebuild of the sheet (a minute-by-
/// minute sun scan).
final simpleDarkStartProvider = Provider<DateTime?>((ref) {
  ref.watch(skyClockProvider);
  return darkStart(
    ref.watch(siteSettingsProvider).value,
    ref.watch(clockProvider)().toUtc(),
  )?.toLocal();
});

/// Whether a start time can be picked now: not from the night's end until
/// sunrise (the daemon would read it as yesterday's and start at once).
final simpleScheduleAllowedProvider = Provider<bool>((ref) {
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
