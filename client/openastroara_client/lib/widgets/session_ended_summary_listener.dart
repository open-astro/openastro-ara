import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/sequence/sequence_summary.dart';
import '../services/notifications_api.dart';
import '../state/alarm/local_emergency_stop_state.dart';
import '../state/app_shell_state.dart';
import '../state/notifications/rig_notices_state.dart';
import '../state/sequencer/sequence_list_state.dart';
import '../l10n/l10n.dart';
import '../state/session/session_summary_state.dart';
import '../state/simple_messages_state.dart';
import '../state/settings/settings_nav.dart';
import '../theme/ara_colors.dart';
import '../util/notice_words.dart';
import '../util/session_summary.dart';
import 'notifications/notification_center.dart';

/// §58.13 / #1138 — the morning card. When the client reconnects and finds a
/// run that ended (or was parked awaiting the user) while nobody was watching,
/// one dialog says what happened, when, what landed, and what the daemon did
/// about it — with the ways out: review the incidents, go to the run, dismiss.
class SessionEndedSummaryListener extends ConsumerStatefulWidget {
  final Widget child;

  /// Simple Mode: a message pill instead of the dialog, and no way out into
  /// the full UI (no popups, nothing links to it).
  final bool quiet;
  const SessionEndedSummaryListener({
    super.key,
    required this.child,
    this.quiet = false,
  });

  @override
  ConsumerState<SessionEndedSummaryListener> createState() =>
      _SessionEndedSummaryListenerState();
}

class _SessionEndedSummaryListenerState
    extends ConsumerState<SessionEndedSummaryListener> {
  String? _showingRunId;

  @override
  Widget build(BuildContext context) {
    ref.listen<AsyncValue<SessionSummary?>>(sessionSummaryProvider, (
      prev,
      next,
    ) {
      final summary = next.asData?.value;
      if (summary == null) return;
      // One card at a time: a second run's summary arriving while a card is
      // open waits for the next connect instead of stacking a dialog.
      if (_showingRunId != null) return;
      _showingRunId = summary.runId;
      if (widget.quiet) {
        _pill(summary);
      } else {
        unawaited(_show(summary));
      }
    });
    return widget.child;
  }

  void _pill(SessionSummary summary) {
    // The pill can outlive this listener (a switch to the full UI): its
    // action goes through the container, never this widget's ref.
    final container = ProviderScope.containerOf(context, listen: false);
    final l10n = context.l10n;
    void acknowledge() {
      unawaited(
        container.read(sessionSummaryProvider.notifier).acknowledge(summary),
      );
      if (mounted) _showingRunId = null;
    }

    // A night with a failed step is an error that waits to be read (it
    // leads Monitor's top line until OK), not a quiet question.
    container
        .read(simpleMessagesProvider.notifier)
        .show(
          summary.hadErrors
              ? SimpleMessageKind.error
              : SimpleMessageKind.question,
          summary.title(l10n),
          detail: [
            summary.headline(l10n),
            summary.framesLine(l10n),
            for (final n in summary.worstIncidents) noticeWords(l10n, n).title,
          ].join('\n'),
          sticky: summary.hadErrors,
          actions: [
            // As the full UI's card: only with something to review.
            if (summary.incidents.isNotEmpty)
              SimpleMessageAction(l10n.rigNoticesReview, () {
                acknowledge();
                container.read(noticeListAskedProvider.notifier).ask();
              }),
            SimpleMessageAction(l10n.shellOk, acknowledge),
          ],
        );
  }

  Future<void> _show(SessionSummary summary) async {
    await ref.read(emergencyStopHeldProvider.notifier).released();
    if (!mounted) return;
    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) => SessionEndedSummaryDialog(
        summary: summary,
        onReview: () {
          Navigator.of(dialogContext).pop();
          unawaited(showNotificationCenter(context));
        },
        onOpenRun: () {
          Navigator.of(dialogContext).pop();
          ref
              .read(selectedSequenceIdProvider.notifier)
              .select(summary.sequenceId);
          ref.read(selectedTabIndexProvider.notifier).select(kRunTabIndex);
        },
        onDismiss: () => Navigator.of(dialogContext).pop(),
      ),
    );
    if (!mounted) return;
    // Any way out acknowledges: the card is a once-per-night surface.
    unawaited(ref.read(sessionSummaryProvider.notifier).acknowledge(summary));
    _showingRunId = null;
  }
}

/// The card itself (stateless so it can be golden/widget-tested alone).
class SessionEndedSummaryDialog extends StatelessWidget {
  final SessionSummary summary;
  final VoidCallback onReview;
  final VoidCallback onOpenRun;
  final VoidCallback onDismiss;
  const SessionEndedSummaryDialog({
    super.key,
    required this.summary,
    required this.onReview,
    required this.onOpenRun,
    required this.onDismiss,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = context.l10n;
    final dim = theme.textTheme.bodySmall?.copyWith(
      color: AraColors.textSecondary,
    );
    final needsYou =
        summary.state == SequenceRunState.pausedAwaitingUser ||
        summary.hadErrors;
    return AlertDialog(
      title: Row(
        children: [
          Icon(
            needsYou
                ? Icons.report_problem_outlined
                : Icons.nights_stay_outlined,
            color: needsYou ? AraColors.accentBusy : AraColors.accentInfo,
          ),
          const SizedBox(width: 8),
          Expanded(child: Text(summary.title(l10n))),
        ],
      ),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 480),
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(summary.headline(l10n)),
              const SizedBox(height: 8),
              Text(summary.framesLine(l10n), style: dim),
              if (summary.incidents.isNotEmpty) ...[
                const SizedBox(height: 12),
                Text(l10n.morningWhatHappened, style: theme.textTheme.titleSmall),
                const SizedBox(height: 4),
                for (final n in summary.incidents) _Incident(n),
              ] else ...[
                const SizedBox(height: 8),
                Text(l10n.morningNoWarnings, style: dim),
              ],
            ],
          ),
        ),
      ),
      actions: [
        if (summary.incidents.isNotEmpty)
          TextButton(onPressed: onReview, child: Text(l10n.morningReview)),
        TextButton(onPressed: onOpenRun, child: Text(l10n.morningOpenRun)),
        FilledButton(onPressed: onDismiss, child: Text(l10n.morningGotIt)),
      ],
    );
  }
}

class _Incident extends StatelessWidget {
  final AraNotification n;
  const _Incident(this.n);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final words = noticeWords(context.l10n, n);
    final local = n.postedUtc.toLocal();
    final hhmm =
        '${local.hour.toString().padLeft(2, '0')}:${local.minute.toString().padLeft(2, '0')}';
    final color = switch (n.severity) {
      NotificationSeverity.critical ||
      NotificationSeverity.error => AraColors.accentError,
      NotificationSeverity.warning => AraColors.accentBusy,
      NotificationSeverity.info => AraColors.textSecondary,
    };
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '$hhmm · ${words.title}',
            style: theme.textTheme.bodyMedium?.copyWith(color: color),
          ),
          if (words.message.trim().isNotEmpty)
            Text(
              words.message,
              style: theme.textTheme.bodySmall?.copyWith(
                color: AraColors.textSecondary,
              ),
              maxLines: 4,
              overflow: TextOverflow.ellipsis,
            ),
        ],
      ),
    );
  }
}
