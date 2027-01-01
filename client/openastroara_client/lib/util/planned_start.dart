import 'package:material_ui/material_ui.dart' show DateUtils;

import '../models/sequence/imaging_run_body.dart' show scheduledStartOf;
import '../l10n/app_localizations.dart';
import '../state/settings/site_settings_state.dart' show SiteSettings;
import 'sky_tonight.dart' show restOfNightSpan;

/// The dawn that ends the night of [t]: 06:00 where the site has none.
DateTime dawnAfter(SiteSettings? site, DateTime t) {
  if (restOfNightSpan(site, t.toUtc()) case final night?) {
    return night.to.toLocal();
  }
  final at = t.toLocal();
  final six = DateTime(at.year, at.month, at.day, 6);
  return six.isAfter(at) ? six : DateTime(at.year, at.month, at.day + 1, 6);
}

/// Whether the next day is meant by [at]: this night is over by then.
bool isTomorrow(SiteSettings? site, DateTime at, DateTime now) =>
    !DateUtils.isSameDay(at, now) && at.isAfter(dawnAfter(site, now));

/// The time of day of [at] in the words of a start: "20:00", or "20:00
/// tomorrow" for a wait past this night.
String startClock(
  AppLocalizations l, {
  required SiteSettings? site,
  required DateTime at,
  required DateTime now,
}) {
  final time =
      '${'${at.hour}'.padLeft(2, '0')}:${'${at.minute}'.padLeft(2, '0')}';
  return isTomorrow(site, at, now) ? l.planTimeTomorrow(time) : time;
}

/// The start hour in the [body] of a plan, which holds an hour and no date. Of
/// a run that [began], the next one from then. Of a plan not started: the last
/// one, which has passed, when that is less than 3 hours ago or the next one
/// comes later than the morning after the coming night; else the next one.
/// Simple Mode's list and Standard's Run read it alike (#2501).
// shortcut: an hour of tomorrow evening, picked tonight, reads as passed on
// another device; the wait would have to hold its date.
DateTime? plannedStartOf(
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
  final last = DateTime(next.year, next.month, next.day - 1, next.hour, next.minute);
  final morning = dawnAfter(site, now).add(const Duration(hours: 6));
  final justPassed = now.difference(last) < const Duration(hours: 3);
  return justPassed || next.isAfter(morning) ? last : next;
}
