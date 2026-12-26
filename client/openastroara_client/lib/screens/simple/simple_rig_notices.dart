import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/l10n.dart';
import '../../services/notifications_api.dart';
import '../../state/notifications/rig_notices_state.dart';
import '../../state/simple_messages_state.dart';
import '../../util/notice_words.dart';

/// Simple Mode's face of the rig's notices: each open [RigNotice] is a pill that stays
/// until it is closed, here or on another device. What is open, and when one
/// goes, is [rigNoticesProvider]'s to say. It draws nothing itself.
class SimpleRigNotices extends ConsumerStatefulWidget {
  const SimpleRigNotices({super.key});

  @override
  ConsumerState<SimpleRigNotices> createState() => _SimpleRigNoticesState();
}

class _SimpleRigNoticesState extends ConsumerState<SimpleRigNotices> {
  /// The pill of each notice showing, by its id.
  final _pills = <RigNotice, int>{};
  late final SimpleMessagesNotifier _messages = ref.read(
    simpleMessagesProvider.notifier,
  );

  @override
  void initState() {
    super.initState();
    _messages;
    // A frame late: this also fires from initState, and a pill changes a
    // provider. Manual, so a page pushed over the shell does not pause it.
    ref.listenManual(rigNoticesProvider, (_, _) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _show(ref.read(rigNoticesProvider));
      });
      WidgetsBinding.instance.ensureVisualUpdate();
    }, fireImmediately: true);
    ref.listenManual(simpleMessagesProvider, (_, showing) {
      final ids = {for (final m in showing) m.id};
      final closed = [
        for (final MapEntry(:key, :value) in _pills.entries)
          if (!ids.contains(value)) key,
      ];
      for (final notice in closed) {
        _pills.remove(notice);
        unawaited(ref.read(rigNoticesProvider.notifier).close(notice));
      }
    });
  }

  void _show(List<RigNotice> open) {
    for (final gone in [..._pills.keys.where((n) => !open.contains(n))]) {
      // Off the books first, or its pill going would read as a ×.
      final id = _pills.remove(gone);
      if (id != null) _messages.dismiss(id);
    }
    // Oldest first: a new pill goes on top.
    for (final notice in open.reversed) {
      if (!_pills.containsKey(notice)) _pills[notice] = _post(notice);
    }
  }

  int _post(RigNotice notice) {
    final l10n = context.l10n;
    final lead = notice.lead;
    final words = noticeWords(l10n, lead);
    final several = notice.kind == RigNoticeKind.several;
    return _messages.show(
      lead.severity.index >= NotificationSeverity.error.index
          ? SimpleMessageKind.error
          : SimpleMessageKind.warning,
      several ? l10n.rigNoticesSeveral(notice.items.length) : words.title,
      detail: several
          ? words.title
          : words.message.isEmpty
          ? null
          : words.message,
      origin: several ? null : _origin(lead),
      actions: [
        if (several)
          SimpleMessageAction(
            l10n.rigNoticesReview,
            () => ref.read(rigNoticesProvider.notifier).review(notice),
          ),
      ],
      sticky: true,
      fromRig: true,
    );
  }

  /// What a tap opens: the device the notice is about, or the plan.
  static SimpleStatusOrigin? _origin(AraNotification n) =>
      n.relatedEntityType == 'sequence'
      ? SimpleStatusOrigin.plan
      : switch (RigCondition.of(n)) {
          RigCondition.meridianLimit ||
          RigCondition.clearanceLimit ||
          'fault.telescope' => SimpleStatusOrigin.mount,
          RigCondition.guiderLink ||
          'fault.guider' => SimpleStatusOrigin.guide,
          'fault.camera' => SimpleStatusOrigin.camera,
          'fault.focuser' => SimpleStatusOrigin.focuser,
          'fault.filterwheel' => SimpleStatusOrigin.filterWheel,
          'fault.rotator' => SimpleStatusOrigin.rotator,
          'fault.switch' => SimpleStatusOrigin.switches,
          'fault.covercalibrator' => SimpleStatusOrigin.flatPanel,
          'fault.dome' => SimpleStatusOrigin.dome,
          'fault.safetymonitor' => SimpleStatusOrigin.safetyMonitor,
          _ => null,
        };

  @override
  void dispose() {
    // Their place is this shell: the full UI has its bell, and the next
    // shell shows what is still open.
    final pills = [..._pills.values];
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => pills.forEach(_messages.dismiss),
    );
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => const SizedBox.shrink();
}
