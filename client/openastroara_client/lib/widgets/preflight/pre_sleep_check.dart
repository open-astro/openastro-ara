import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/l10n.dart';
import '../../state/preflight/preflight_state.dart';
import '../../state/simple_mode_state.dart';
import '../../theme/ara_colors.dart';
import '../../util/friendly_error.dart';
import '../adaptive_controls.dart';
import 'preflight_checklist_card.dart';

/// §58.14 — Before you sleep: the daemon's pre-flight checklist on demand, with
/// a Refresh (every read is a fresh self-test) and the once-per-night answer.
/// The full UI's Checklist step and Simple Mode's page show it.
class PreSleepCheck extends ConsumerWidget {
  const PreSleepCheck({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = context.l10n;
    final checklist = ref.watch(preflightChecklistProvider);
    final acked =
        ref.watch(preflightPromptProvider).asData?.value.acknowledgedTonight ??
        false;
    final dim = Theme.of(
      context,
    ).textTheme.bodySmall?.copyWith(color: AraColors.textSecondary);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        switch (checklist) {
          AsyncData(:final value) when value != null => PreflightChecklistCard(
            checklist: value,
            simple: ref.watch(simpleModeActiveProvider),
          ),
          AsyncData() => Text(l.preSleepNone, style: dim),
          AsyncError(:final error) => Text(
            l.preSleepFailed(failureReason(l, error)),
            style: dim?.copyWith(color: AraColors.accentError),
          ),
          _ => const Padding(
            padding: EdgeInsets.all(8),
            child: SizedBox(
              width: 20,
              height: 20,
              child: AdaptiveProgressIndicator(strokeWidth: 2),
            ),
          ),
        },
        const SizedBox(height: 12),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            OutlinedButton.icon(
              key: const Key('pre-sleep-refresh'),
              onPressed: checklist.isLoading
                  ? null
                  : () =>
                        ref.read(preflightChecklistProvider.notifier).refresh(),
              icon: const Icon(Icons.refresh, size: 18),
              label: Text(l.preSleepRefresh),
            ),
            if (checklist.asData?.value case final night?)
              FilledButton(
                onPressed: acked
                    ? null
                    : () => ref
                          .read(preflightPromptProvider.notifier)
                          .acknowledgeTonight(),
                child: Text(
                  acked
                      ? l.preSleepAnswered
                      : night.ready
                      ? l.preSleepAllGood
                      : l.preSleepBedAnyway,
                ),
              ),
          ],
        ),
      ],
    );
  }
}
