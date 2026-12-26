import 'package:material_ui/material_ui.dart';

import '../../l10n/l10n.dart';
import '../../models/preflight_checklist.dart';
import '../../theme/ara_colors.dart';
import '../help_icon.dart';

/// §58.14 — the pre-sleep checklist as the spec draws it: graded lines, the
/// meridian crossings tonight, the unattended hours and the alarm device.
/// Stateless so the bedtime dialog and the Setup pane share one rendering.
class PreflightChecklistCard extends StatelessWidget {
  final PreflightChecklist checklist;
  const PreflightChecklistCard({super.key, required this.checklist});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = context.l10n;
    final dim = theme.textTheme.bodySmall?.copyWith(
      color: AraColors.textSecondary,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                l10n.preSleepCardTitle,
                style: theme.textTheme.titleMedium,
              ),
            ),
            const HelpIcon(helpKey: 'setup.presleep'),
          ],
        ),
        const SizedBox(height: 8),
        for (final item in checklist.items)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 3),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _StatusGlyph(status: item.status),
                const SizedBox(width: 8),
                Expanded(
                  child: Text.rich(
                    TextSpan(
                      text: '${item.title}: ',
                      style: theme.textTheme.bodyMedium?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                      children: [
                        TextSpan(
                          text: item.detail,
                          style: theme.textTheme.bodyMedium,
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        const SizedBox(height: 10),
        Text(l10n.preSleepFlips, style: theme.textTheme.bodyMedium),
        if (checklist.flips.isEmpty)
          Padding(
            padding: const EdgeInsets.only(left: 12, top: 2),
            child: Text(
              checklist.unforecastTargets > 0
                  ? l10n.preSleepFlipsNoneActive
                  : l10n.preSleepFlipsNone,
              style: dim,
            ),
          ),
        for (final f in checklist.flips)
          Padding(
            padding: const EdgeInsets.only(left: 12, top: 2),
            child: Text(
              l10n.preSleepFlip(
                _hhmm(f.atUtc.toLocal()),
                f.target,
                f.altitudeDeg.round(),
                f.standing,
              ),
              style: theme.textTheme.bodyMedium?.copyWith(
                color: switch (f.standing) {
                  'below_floor' => AraColors.accentError,
                  'soft_warning' => AraColors.accentBusy,
                  _ => null,
                },
              ),
            ),
          ),
        if (checklist.unforecastTargets > 0)
          Padding(
            padding: const EdgeInsets.only(left: 12, top: 2),
            child: Text(
              l10n.preSleepUnforecast(checklist.unforecastTargets),
              style: dim,
            ),
          ),
        const SizedBox(height: 10),
        Text(
          checklist.unattendedLine(l10n),
          style: theme.textTheme.bodyMedium,
        ),
        Text(
          checklist.alarmLine(l10n),
          style: theme.textTheme.bodyMedium?.copyWith(
            color: checklist.alarmDevice != null && !checklist.alarmSoundEnabled
                ? AraColors.accentBusy
                : null,
          ),
        ),
        const SizedBox(height: 6),
        Text(
          l10n.preSleepCheckedAt(_hhmm(checklist.generatedUtc.toLocal())),
          style: dim,
        ),
      ],
    );
  }

  static String _hhmm(DateTime t) =>
      '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';
}

class _StatusGlyph extends StatelessWidget {
  final String status;
  const _StatusGlyph({required this.status});

  @override
  Widget build(BuildContext context) => switch (status) {
    'ok' => const Icon(
      Icons.check_circle,
      size: 18,
      color: AraColors.accentConnected,
    ),
    'warn' => const Icon(
      Icons.warning_amber_rounded,
      size: 18,
      color: AraColors.accentBusy,
    ),
    'fail' => const Icon(
      Icons.error_outline,
      size: 18,
      color: AraColors.accentError,
    ),
    _ => const Icon(
      Icons.help_outline,
      size: 18,
      color: AraColors.textDisabled,
    ),
  };
}

/// The bedtime dialog: the card plus the two ways out the spec names.
class PreflightChecklistDialog extends StatelessWidget {
  final PreflightChecklist checklist;
  final VoidCallback onAllGood;
  final VoidCallback onAdjust;
  const PreflightChecklistDialog({
    super.key,
    required this.checklist,
    required this.onAllGood,
    required this.onAdjust,
  });

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return AlertDialog(
      title: Row(
        children: [
          Icon(
            checklist.hasFailure
                ? Icons.report_problem_outlined
                : Icons.bedtime_outlined,
            color: checklist.hasFailure
                ? AraColors.accentError
                : AraColors.accentInfo,
          ),
          const SizedBox(width: 8),
          Expanded(child: Text(l10n.preSleepTitle)),
        ],
      ),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 520),
        child: SingleChildScrollView(
          child: PreflightChecklistCard(checklist: checklist),
        ),
      ),
      actions: [
        TextButton(onPressed: onAdjust, child: Text(l10n.preSleepAdjust)),
        FilledButton(
          onPressed: onAllGood,
          child: Text(
            checklist.hasFailure ? l10n.preSleepBedAnyway : l10n.preSleepBed,
          ),
        ),
      ],
    );
  }
}
