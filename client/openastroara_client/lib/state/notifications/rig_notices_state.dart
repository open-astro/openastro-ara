import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../models/ws_event_types.dart';
import '../../services/notifications_api.dart';
import '../../util/session_summary.dart';
import '../alarm/local_emergency_stop_state.dart';
import '../saved_server_state.dart';
import '../session/session_summary_state.dart';
import '../ws/ws_providers.dart';
import 'notifications_state.dart';

/// The rig's warnings and critical notices that wait to be read, as Prompts
/// (#1846, ADR 0021): this module decides which are open, which two are the
/// same and when one goes. Simple Mode words them as pills; Full's bell reads
/// the same inbox.
enum RigNoticeKind {
  /// One notice: the rig's own words.
  notice,

  /// More than [kRigNoticesShown] at once: the worst one names them.
  several,
}

/// This many notices show one by one; more become one [RigNoticeKind.several].
const int kRigNoticesShown = 3;

/// A notice the app finds when it opens is worth a Prompt when it is from this
/// night; the list keeps the older ones. One that arrives while the app is
/// open always is, whatever the rig's clock says.
const Duration kRigNoticeMaxAge = Duration(hours: 24);

/// The conditions a notification can name (`NotificationConditions` in the
/// daemon).
abstract final class RigCondition {
  static const relatedEntityType = 'condition';
  static const meridianLimit = 'mount.meridian_limit';
  static const clearanceLimit = 'mount.clearance_limit';
  static const emergencyStop = 'safety.emergency_stop';
  static const guiderLink = 'guider.link';
  static const guideExposureReplaced = 'guider.exposure_replaced';
  static const skyFlatsTooLate = 'flats.sky_too_late';
  static const skyFlatsNoDawn = 'flats.sky_no_dawn';
  static const skyFlatsOtherPlan = 'flats.sky_other_plan';

  /// Simple Mode asks or tells these from the rig's live state, with the
  /// button that helps, and takes them back when they are over.
  static const askedLive = {
    'dew_formation',
    'guider.calibration.failed',
    'filter_wheel.manual_swap',
    'sequence.camera_turn',
  };

  /// The condition [n] is about, or null.
  static String? of(AraNotification n) =>
      n.relatedEntityType == relatedEntityType ? n.relatedEntityId : null;
}

@immutable
class RigNotice {
  const RigNotice(this.kind, this.items);

  final RigNoticeKind kind;

  /// What it stands for, the one to name first.
  final List<AraNotification> items;

  AraNotification get lead => items.first;

  @override
  bool operator ==(Object other) =>
      other is RigNotice &&
      other.kind == kind &&
      listEquals(
        [for (final n in other.items) n.id],
        [for (final n in items) n.id],
      );

  @override
  int get hashCode => Object.hash(kind, Object.hashAll(items.map((n) => n.id)));
}

/// Test seam: "now" for [kRigNoticeMaxAge].
final rigNoticesClockProvider = Provider<DateTime Function()>(
  (ref) => DateTime.now,
);

class RigNoticesNotifier extends Notifier<List<RigNotice>> {
  /// Shown and closed, replaced by a newer word, or told by another message.
  final _done = <String>{};

  /// What the list held when the app first read it; null before that.
  Set<String>? _atFirst;

  /// The live event of a meridian stop was shown, its notice is still to come.
  bool _meridianStopTold = false;

  @override
  List<RigNotice> build() {
    ref.watch(activeServerProvider);
    _done.clear();
    _atFirst = null;
    _meridianStopTold = false;
    ref.listen(notificationInboxProvider, (_, _) => _update());
    ref.listen(sessionSummaryProvider, (_, _) => _update());
    ref.listen(wsEventsProvider, (_, next) {
      if (next.value?.type != WsEventTypes.telescopeLimitReached) return;
      // The rig sends the event before it posts the notice; after a
      // reconnect the list can be read before the event is replayed.
      final open = [
        for (final p in state)
          for (final n in p.items)
            if (RigCondition.of(n) == RigCondition.meridianLimit) n.id,
      ];
      open.isEmpty ? _meridianStopTold = true : _done.addAll(open);
      _update();
    });
    return _open() ?? const [];
  }

  void _update() {
    final next = _open();
    if (next != null && !listEquals(next, state)) state = next;
  }

  /// What is open now, or null while the list cannot be read: a poll that
  /// failed says nothing about the rig, so what shows stays.
  List<RigNotice>? _open() {
    final inbox = ref.read(notificationInboxProvider);
    if (inbox is! AsyncData<List<AraNotification>?> || inbox.isLoading) {
      return null;
    }
    final list = [...?inbox.value]
      ..sort((a, b) => b.postedUtc.compareTo(a.postedUtc));
    final atFirst = _atFirst ??= {for (final n in list) n.id};

    // The newest word about a thing stands for those before it.
    final newest = <String, AraNotification>{};
    for (final n in list) {
      if (newest.putIfAbsent(_key(n), () => n).id != n.id) _done.add(n.id);
    }

    final summary = ref.read(sessionSummaryProvider).value;
    final oldest = ref.read(rigNoticesClockProvider)().subtract(
      kRigNoticeMaxAge,
    );
    final open = <AraNotification>[];
    for (final n in newest.values) {
      if (n.read ||
          n.severity.index < NotificationSeverity.warning.index ||
          _done.contains(n.id)) {
        continue;
      }
      if (_toldElsewhere(n, summary)) {
        _done.add(n.id);
      } else if (!atFirst.contains(n.id) || n.postedUtc.isAfter(oldest)) {
        open.add(n);
      }
    }
    if (open.length <= kRigNoticesShown) {
      return [
        for (final n in open) RigNotice(RigNoticeKind.notice, [n]),
      ];
    }
    open.sort(worstFirst);
    return [RigNotice(RigNoticeKind.several, open)];
  }

  /// Two notifications are about the same thing when they name the same
  /// condition, or else say the same.
  static String _key(AraNotification n) =>
      RigCondition.of(n) ?? '${n.title}\n${n.message}';

  bool _toldElsewhere(AraNotification n, SessionSummary? summary) {
    final condition = RigCondition.of(n);
    if (RigCondition.askedLive.contains(condition)) return true;
    if (condition == RigCondition.meridianLimit && _meridianStopTold) {
      _meridianStopTold = false;
      return true;
    }
    // Pressed on this device, which then says itself what the stop did.
    if (condition == RigCondition.emergencyStop &&
        ref.read(localEmergencyStopProvider.notifier).recent) {
      return true;
    }
    // The morning message lists it.
    return summary?.incidents.any((i) => i.id == n.id) ?? false;
  }

  /// The person closed [notice]. Only the one it named counts as read: the
  /// others of a [RigNoticeKind.several] stay unread in the list.
  Future<void> close(RigNotice notice) async {
    _done.addAll(notice.items.map((n) => n.id));
    _update();
    final key = _key(notice.lead);
    final same = [
      for (final n in ref.read(notificationInboxProvider).value ?? const [])
        if (!n.read && _key(n) == key) n.id,
    ];
    for (final id in same) {
      await ref.read(notificationInboxProvider.notifier).markRead(id);
      if (!ref.mounted) return;
    }
  }

  /// The person went on to the list: that shows them, all still unread.
  void review(RigNotice notice) {
    _done.addAll(notice.items.map((n) => n.id));
    _update();
    ref.read(noticeListAskedProvider.notifier).ask();
  }
}

final rigNoticesProvider =
    NotifierProvider<RigNoticesNotifier, List<RigNotice>>(
      RigNoticesNotifier.new,
    );

/// Counts the asks for the list of notices: the shell that shows opens it.
class NoticeListAskedNotifier extends Notifier<int> {
  @override
  int build() => 0;

  void ask() => state++;
}

final noticeListAskedProvider = NotifierProvider<NoticeListAskedNotifier, int>(
  NoticeListAskedNotifier.new,
);
