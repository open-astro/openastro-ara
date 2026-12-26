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
  _ => (title: n.title, message: n.message),
};
