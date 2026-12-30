import '../l10n/l10n.dart';
import '../services/notifications_api.dart';
import '../state/notifications/rig_notices_state.dart';

/// What a notice of the rig says, in the app's language where the app knows
/// the condition it names; the rig's own words (English) for the others.
({String title, String message}) noticeWords(
  AppLocalizations l,
  AraNotification n,
) => switch (RigCondition.of(n)) {
  RigCondition.skyFlatsTooLate => (
    title: l.noticeSkyFlatsTooLate,
    message: l.noticeSkyFlatsTooLateDetail,
  ),
  RigCondition.skyFlatsNoDawn => (
    title: l.noticeSkyFlatsNoDawn,
    message: l.noticeSkyFlatsNoDawnDetail,
  ),
  RigCondition.skyFlatsOtherPlan => (
    title: l.noticeSkyFlatsOtherPlan,
    message: l.noticeSkyFlatsOtherPlanDetail,
  ),
  RigCondition.guideExposureReplaced
      when n.payload['asked_ms'] is num && n.payload['used_ms'] is num =>
    (
      title: l.noticeGuideExposureReplaced,
      message: l.noticeGuideExposureReplacedDetail(
        _seconds(l, n.payload['asked_ms'] as num),
        _seconds(l, n.payload['used_ms'] as num),
      ),
    ),
  // #2355 — past the meridian, on a side that nobody knows.
  RigCondition.meridianLimit when n.payload['side_unknown'] == true =>
    n.payload['tracking_stopped'] == true
        ? (
            title: l.noticeSideUnknown,
            message: '${l.limitStoppedSideUnknown} ${l.limitDidntMove}',
          )
        : (
            title: l.noticeSideUnknownNotStopped,
            message: '${l.limitNotStoppedSideUnknown} ${l.limitDidntMove}',
          ),
  // #2406 — with the flip off the rig's own words stay.
  RigCondition.meridianLimit when n.payload['plan_waits'] == true =>
    n.payload['tracking_stopped'] == true
        ? (
            title: l.noticeMeridianPlanWaits,
            message: '${l.limitStoppedPlanWaits} ${l.limitDidntMove}',
          )
        : (
            title: l.noticeMeridianNotStopped,
            message: '${l.limitNotStoppedPlanWaits} ${l.limitDidntMove}',
          ),
  _ => (title: n.title, message: n.message),
};

/// "0.25", in Portuguese "0,25", and "2": milliseconds in seconds.
String _seconds(AppLocalizations l, num ms) =>
    ms % 1000 == 0 ? '${ms ~/ 1000}' : l.decimalSign('${ms / 1000}');
