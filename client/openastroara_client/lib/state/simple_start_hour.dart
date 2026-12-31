import '../models/sequence/imaging_run_body.dart' show scheduledStartOf;
import '../util/sky_tonight.dart' show restOfNightSpan;
import 'settings/site_settings_state.dart' show SiteSettings;

/// What was picked in Plan's sheet: an hour, or now ([at] null), which the rig
/// has no step for. [made]: when it was picked.
typedef SimpleStartPick = ({DateTime? at, DateTime made});

/// When a start lets the plan begin.
sealed class SimpleStartsWhen {
  const SimpleStartsWhen();

  /// The hour the rig waits for, if any.
  DateTime? get at => null;
}

class SimpleStartsNow extends SimpleStartsWhen {
  const SimpleStartsNow();
}

class SimpleStartsAt extends SimpleStartsWhen {
  const SimpleStartsAt(this.at);
  @override
  final DateTime at;

  @override
  bool operator ==(Object other) => other is SimpleStartsAt && other.at == at;
  @override
  int get hashCode => at.hashCode;
}

/// At dark, and the rig's site is not in: nobody knows when that is.
class SimpleDarkNotKnown extends SimpleStartsWhen {
  const SimpleDarkNotKnown();
}

/// The start hour of Simple Mode's list, and the one place with its rules
/// (#2501). The sheet, the shutter and Preflight show and send [when].
class SimpleStartHour {
  const SimpleStartHour({this.onRig, this.pick});

  /// The hour the list has on the rig: a started run waits there until then,
  /// one not started yet keeps it for its start.
  final DateTime? onRig;

  /// Picked here for the next start, and not on the rig yet.
  final SimpleStartPick? pick;

  /// [at] was picked at [now]; null: start at once.
  SimpleStartHour picked(DateTime? at, DateTime now) =>
      SimpleStartHour(onRig: onRig, pick: (at: at, made: now));

  /// The rig took [hour], sent while [sent] was the pick. A later pick is not
  /// on the rig yet, and neither is "now".
  SimpleStartHour written(DateTime? hour, SimpleStartPick? sent) =>
      SimpleStartHour(
        onRig: hour,
        pick: hour == null || pick != sent ? pick : null,
      );

  /// The list on the rig says [hour] at [now]. Another hour than the one known
  /// here comes from another device, and is newer than the pick.
  SimpleStartHour readBack(DateTime? hour, DateTime now) {
    final own = onRig;
    if ((own?.hour, own?.minute) != (hour?.hour, hour?.minute)) {
      return SimpleStartHour(onRig: hour);
    }
    // The body has no date: the day is the one picked here.
    return SimpleStartHour(
      onRig: own != null && own.isAfter(now) ? own : hour,
      pick: pick,
    );
  }

  /// A pick is for one start.
  SimpleStartHour started() => SimpleStartHour(onRig: onRig);

  /// When a start at [now] begins: at the hour picked, else at the rig's, else
  /// at [dark] (null: it is dark, or never gets so). An hour that has passed is
  /// now until its night is over, and nothing after that.
  /// A list without [lights] (calibration frames alone) needs no dark, nor the
  /// dark that its targets had put on the rig.
  SimpleStartsWhen when({
    required SiteSettings? site,
    required DateTime? dark,
    required DateTime now,
    required bool lights,
  }) {
    final own = onRig;
    final forLights =
        !lights &&
        own != null &&
        (own.hour, own.minute) == (dark?.hour, dark?.minute);
    for (final (at, from) in [
      (pick?.at, pick?.made),
      if (!forLights) (own, own),
    ]) {
      if (at != null && at.isAfter(now)) return SimpleStartsAt(at);
      if (from != null && now.isBefore(_dawnAfter(site, from))) {
        return const SimpleStartsNow();
      }
    }
    if (!lights) return const SimpleStartsNow();
    if (site == null) return const SimpleDarkNotKnown();
    return dark != null && dark.isAfter(now)
        ? SimpleStartsAt(dark)
        : const SimpleStartsNow();
  }
}

/// The dawn that ends the night of [t]: 06:00 where the site has none.
DateTime _dawnAfter(SiteSettings? site, DateTime t) {
  if (restOfNightSpan(site, t.toUtc()) case final night?) {
    return night.to.toLocal();
  }
  final at = t.toLocal();
  final six = DateTime(at.year, at.month, at.day, 6);
  return six.isAfter(at) ? six : DateTime(at.year, at.month, at.day + 1, 6);
}

/// The start hour in the [body] of a list, which holds an hour and no date. Of
/// a run that [began], the next one from then. Of a list not started: the next
/// one up to the morning after the coming night, else the last one, which has
/// passed.
// shortcut: an hour of tomorrow evening, picked tonight, reads as passed on
// another device; the wait would have to hold its date.
DateTime? simpleListHour(
  Map<String, dynamic> body, {
  required SiteSettings? site,
  required DateTime now,
  DateTime? began,
  int? daemonUtcOffsetMinutes,
}) {
  final next = scheduledStartOf(
    body,
    now: began ?? now,
    within: const Duration(days: 1),
    daemonUtcOffsetMinutes: daemonUtcOffsetMinutes,
  );
  if (next == null || began != null) return next;
  final morning = _dawnAfter(site, now).add(const Duration(hours: 6));
  return next.isAfter(morning)
      ? DateTime(next.year, next.month, next.day - 1, next.hour, next.minute)
      : next;
}

/// [t]'s time of day at its next occurrence after [now], on the wheel's
/// 5-minute grid.
DateTime simpleNextAt(DateTime t, DateTime now) {
  final at = DateTime(now.year, now.month, now.day, t.hour, t.minute ~/ 5 * 5);
  return at.isAfter(now) ? at : at.add(const Duration(days: 1));
}
