import '../models/sequence/run_start_body.dart';
import '../state/settings/site_settings_state.dart';
import 'sky_tonight.dart';

/// The dawn stop of a run. [to], at [at]: where the lights without a stop end,
/// and the stops of [moved]. [one]: the only stop that the plan then has, and
/// when it comes; null when it has more.
typedef RunDawn = ({
  PlanDawn to,
  DateTime at,
  Set<PlanDawn> moved,
  ({PlanDawn dawn, DateTime at})? one,
});

/// When the lights of [root] start: at [at] while that is to come, else at the
/// dark that the plan itself waits for, else [now].
DateTime lightsStart(
  Map<String, dynamic> root,
  SiteSettings? site, {
  required DateTime? at,
  required DateTime now,
}) =>
    (at != null && at.isAfter(now)
            ? at
            : (waitsForTheNight(root) ? darkStartOrLighter(site, now) : null) ??
                  now)
        .toUtc();

/// The dawn stop of [root] when it starts at [startUtc]; null for none.
///
/// A stop of the plan's own that can still come is the person's: it stays as
/// it is. One whose dawn that night does not have moves. One that is over moves
/// only when no other still comes: till then the rig skips just its block.
RunDawn? runDawnOf(
  Map<String, dynamic> root,
  SiteSettings? site,
  DateTime startUtc,
) {
  final stop = dawnStopAt(site, startUtc);
  final usual = stop == null ? null : (label: stop.label, offset: 0);
  final times = {
    for (final d in dawnStopsIn(root))
      d: d == usual
          ? stop!.at
          : dawnOfNight(
              site,
              twilightOfDawn(d.label),
              startUtc,
            )?.add(Duration(minutes: d.offset)),
  };
  final coming = [
    for (final MapEntry(key: d, value: at) in times.entries)
      if (d == usual || canStopAt(at, startUtc)) d,
  ]..sort((a, b) => times[a]!.compareTo(times[b]!));
  // With its offset: only the two together are known to come still.
  final to = usual ?? coming.lastOrNull;
  if (to == null) return null;
  final moved = {
    for (final MapEntry(key: d, value: at) in times.entries)
      if (at == null || coming.isEmpty) d,
  };
  final after = dawnStopsIn(withDawnStops(root, to, insteadOf: moved).body);
  final one = after.length == 1 ? after.single : null;
  return (
    to: to,
    at: times[to] ?? stop!.at,
    moved: moved,
    one: one == null ? null : (dawn: one, at: times[one] ?? stop!.at),
  );
}
