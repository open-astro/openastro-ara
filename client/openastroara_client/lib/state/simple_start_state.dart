import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/sequence/sequence_summary.dart';
import '../util/sky_tonight.dart' show darkStart, scheduleAllowed;
import 'settings/site_settings_state.dart';
import 'simple_run_state.dart';
import 'sky_atlas/tonight_sky_state.dart';

/// [SimpleStartHour.when] for the screens. True: with the target picked in the
/// sky added to the list, as the sheet's Start does.
final simpleStartHourProvider = Provider.autoDispose
    .family<SimpleStartsWhen, bool>((ref, adds) {
      ref.watch(skyClockProvider);
      final (start, takesLights) = ref.watch(simpleRunProvider.select((r) => (r.start, r.takesLights)));
      return start.when(
        site: ref.watch(siteSettingsProvider).value,
        dark: ref.watch(simpleDarkStartProvider),
        now: ref.watch(clockProvider)(),
        lights: adds || takesLights,
      );
    });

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
