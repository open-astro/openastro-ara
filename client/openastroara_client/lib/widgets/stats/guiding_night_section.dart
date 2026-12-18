import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/l10n.dart';
import '../../models/guiding/frame_guiding.dart';
import '../../state/stats/guiding_night_state.dart';
import '../../theme/ara_colors.dart';
import '../adaptive_controls.dart';
import '../guider/frame_guiding_lines.dart';
import 'stats_pull_refresh.dart';

/// Guiding tonight, on the Stats page of both looks: each change "Ara tunes
/// guiding" made ("23:41 guiding: RA correction raised to 90%, stars rounder
/// after") and the frames whose guiding or star stretch stood out against the
/// night.
class GuidingNightSection extends ConsumerStatefulWidget {
  const GuidingNightSection({super.key});

  @override
  ConsumerState<GuidingNightSection> createState() =>
      _GuidingNightSectionState();
}

class _GuidingNightSectionState extends ConsumerState<GuidingNightSection>
    with StatsPullRefresh<GuidingNightSection> {
  @override
  Future<void> pullRefresh() => ref
      .read(guidingNightProvider.notifier)
      .refresh()
      .catchError((Object _) {});

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final async = ref.watch(guidingNightProvider);
    final small = Theme.of(context).textTheme.bodySmall
        ?.copyWith(color: AraColors.textSecondary);
    return Column(
      key: const Key('stats-guiding-night'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          l10n.frameNightTitle,
          style: Theme.of(context).textTheme.titleMedium,
        ),
        const SizedBox(height: 8),
        switch (async) {
          AsyncData(value: final night?) => _body(l10n, night, small),
          AsyncData() => const SizedBox.shrink(),
          AsyncError() => Text(l10n.frameNightNoFrames, style: small),
          AsyncLoading() => const SizedBox(
            height: 16,
            width: 16,
            child: AdaptiveProgressIndicator(strokeWidth: 2),
          ),
        },
      ],
    );
  }

  Widget _body(AppLocalizations l10n, GuidingNight night, TextStyle? small) =>
      Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (!night.tuningEnabled)
            Text(l10n.frameNightTuningOff, style: small)
          else if (night.changes.isEmpty)
            Text(l10n.frameNightNoChanges, style: small),
          for (final c in night.changes)
            Text(guidingChangeLine(l10n, c), style: small),
          const SizedBox(height: 6),
          if (night.measuredFrames == 0)
            Text(l10n.frameNightNoFrames, style: small)
          else if (night.flagged.isEmpty)
            Text(l10n.frameNightNoneFlagged, style: small)
          else ...[
            Text(
              l10n.frameNightFlaggedCount(
                '${night.flagged.length}',
                '${night.measuredFrames}',
              ),
              style: small,
            ),
            for (final f in night.flagged)
              Text(
                flaggedFrameLine(l10n, f),
                style: small?.copyWith(color: AraColors.accentBusy),
              ),
          ],
        ],
      );
}
