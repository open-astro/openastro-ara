import 'package:flutter/foundation.dart' show debugPrint;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart' show TimeOfDay;

import '../../models/stats/stats_target.dart';
import '../../services/tonight_sky_api.dart';
import '../../util/banked_hours.dart';
import '../../util/session_planner.dart';
import '../../util/tonight_sky_local.dart' show oneRowPerTarget;
import '../settings/autofocus_settings_state.dart';
import '../settings/phd2_settings_state.dart';
import '../stats/stats_targets_state.dart';
import 'session_plan_state.dart';
import 'tonight_sky_state.dart';

/// The window from [start] to [end] that is on at [now], from now on, or the
/// next one (local). An end "earlier" than the start is on the day after it. The
/// same hour twice is a whole day from the next such hour on.
({DateTime from, DateTime to}) sessionWindow(
  TimeOfDay start,
  TimeOfDay end,
  DateTime now,
) {
  DateTime on(int day, TimeOfDay t) =>
      DateTime(now.year, now.month, now.day + day, t.hour, t.minute);
  final day = on(0, end).isAfter(now) ? 0 : 1;
  if (start == end) return (from: on(day, start), to: on(day + 1, end));
  final to = on(day, end);
  final from = on(on(day, start).isBefore(to) ? day : day - 1, start);
  return (from: from.isAfter(now) ? from : now, to: to);
}

/// The first slot of [plan] is over, or it has none: it is not a plan for now.
bool sessionPlanOver(SessionPlan plan, DateTime now) =>
    plan.targets.isEmpty || !plan.targets.first.endUtc.isAfter(now);

/// §36.8 — plans the window and target count in [sessionPlanProvider] and
/// writes the plan there. Standard's "Plan tonight's session" and Simple's
/// "Plan my night" both call this, so the two looks suggest the same targets
/// and times for the same night (ADR 0027). [alive] false (the asker went
/// away) stops before anything is written.
Future<void> makeSessionPlan(
  WidgetRef ref, {
  required bool Function() alive,
}) async {
  final s = ref.read(sessionPlanProvider);
  final (from: start, to: end) = sessionWindow(
    s.start,
    s.end,
    ref.read(clockProvider)(),
  );
  // Rank around the WINDOW's midpoint, not "now": the base list centres its
  // ±12 h dark-window scan on the current instant, so a plan made in the
  // afternoon would intersect tonight's window with LAST night's windows
  // and find nothing shootable. Rounded to 5 min for a stable family key.
  final midMs =
      (start.millisecondsSinceEpoch + end.millisecondsSinceEpoch) ~/ 2;
  final mid = DateTime.fromMillisecondsSinceEpoch(
    midMs - midMs % (5 * 60 * 1000),
    isUtc: false,
  );
  final List<TonightSkyObject> ranked;
  // Hold a subscription for the await: a bare read of an autoDispose family
  // doesn't keep it alive, so the provider was disposed mid-computation and
  // the future errored ("could not rank" on every plan).
  final keepAlive = ref.listenManual(
    tonightSkyAtProvider(mid.toUtc()),
    (_, _) {},
  );
  try {
    ranked = oneRowPerTarget(
      await ref.read(tonightSkyAtProvider(mid.toUtc()).future),
    );
  } catch (e) {
    debugPrint('[session-plan] ranking failed: $e');
    if (!alive()) return;
    ref
        .read(sessionPlanProvider.notifier)
        .setPlan(
          const SessionPlan(
            targets: [],
            plannedHours: 0,
            notes: ['Could not rank the sky for that window — try again.'],
          ),
          ranked: const [],
          overheads: const SessionOverheads(),
        );
    return;
  } finally {
    keepAlive.close();
  }
  if (!alive()) return;
  // Charge the night's REAL overheads from the user's own settings, so the
  // sub counts describe a session with dithering, guiding settles, plate
  // solving and autofocus in it — not an idealized shutter-open number.
  // A section not loaded charges nothing for what it would set, and the
  // plan says so: never an assumed cadence standing in for the rig's
  // (ADR 0015).
  final phd2 = ref.read(phd2SettingsProvider.notifier).saved;
  final af = ref.read(autofocusSettingsProvider.notifier).saved;
  final overheads = SessionOverheads(
    ditherEnabled: phd2?.ditherEnabled ?? false,
    ditherEveryNFrames: phd2?.ditherEveryNFrames ?? 0,
    ditherSettleSec: phd2?.settleTimeSec.toDouble() ?? 0,
    autofocusEveryHours: af?.everyNHours.toDouble() ?? 0,
  );
  final notLoaded = [
    if (phd2 == null)
      'Guider settings not loaded: dither settles are not counted.',
    if (af == null)
      'Autofocus settings not loaded: refocus runs are not counted.',
  ];
  // §Integration Budget P5 — what the library already holds, so the plan
  // favours finishing a tier tonight over re-shooting a done one. Awaited
  // (bounded) rather than read: the plan may be made before anything else
  // has fetched the stats; a slow or failed fetch plans on tonight alone.
  final banked = bankedHoursByObjectId(
    await _statsBestEffort(ref, alive),
    ranked,
  );
  if (!alive()) return;
  final plan = planImagingSession(
    ranked: ranked,
    windowStartUtc: start.toUtc(),
    windowEndUtc: end.toUtc(),
    targetCount: s.targetCount,
    overheads: overheads,
    bankedHours: banked,
  );
  ref
      .read(sessionPlanProvider.notifier)
      .setPlan(
        SessionPlan(
          targets: plan.targets,
          plannedHours: plan.plannedHours,
          notes: [...plan.notes, ...notLoaded],
        ),
        ranked: ranked,
        overheads: overheads,
        bankedHours: banked,
      );
}

/// The library's stats, waited for briefly so a plan made before any other
/// screen fetched them still plans with the banked hours; null when the fetch
/// is slow, failed or there is no server.
Future<List<StatsTarget>?> _statsBestEffort(
  WidgetRef ref,
  bool Function() alive,
) async {
  try {
    return await ref
        .read(statsTargetsProvider.future)
        .timeout(const Duration(seconds: 3));
  } catch (_) {
    return alive() ? ref.read(statsTargetsProvider).value : null;
  }
}
