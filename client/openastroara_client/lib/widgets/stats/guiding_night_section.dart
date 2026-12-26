import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/l10n.dart';
import '../../models/guiding/frame_guiding.dart';
import '../../state/simple_mode_state.dart' show simpleModeActiveProvider;
import '../../state/stats/guiding_night_state.dart';
import '../../screens/simple/phone_banner.dart' show PhoneStat, PhoneStats;
import '../../screens/simple/phone_page.dart' show phonePageSideways;
import '../../screens/simple/phone_sheet.dart';
import '../../screens/stats/guide_stats_screen.dart' show openGuideStats;
import '../../theme/ara_colors.dart';
import '../../theme/ara_metrics.dart';
import '../adaptive_controls.dart';
import '../guider/frame_guiding_lines.dart';
import 'stats_pull_refresh.dart';

/// Guiding tonight, on the Stats page of both looks: each change "Ara tunes
/// guiding" made ("23:41 guiding: RA correction raised to 90%, stars rounder
/// after") and the frames whose guiding or star stretch stood out against the
/// night. And the way to Guide Stats (#1874) that is there when nothing guides:
/// Simple's guiding graph is not.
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
    final simple = ref.watch(simpleModeActiveProvider);
    if (phonePageSideways(context)) {
      if (async.value case final night?) return _sideways(l10n, night);
    }
    return Column(
      key: const Key('stats-guiding-night'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _title(l10n),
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
        const SizedBox(height: 8),
        if (simple)
          PhoneGroup(rows: [_guideStats(l10n)])
        else
          OutlinedButton(
            key: const Key('stats-guide-stats'),
            onPressed: () => openGuideStats(context),
            child: Text(l10n.guideStatsTitle, textAlign: TextAlign.center),
          ),
      ],
    );
  }

  /// Simple's way to Guide Stats, the same row upright and sideways.
  Widget _guideStats(AppLocalizations l10n) => PhoneRow(
    key: const Key('stats-guide-stats'),
    label: l10n.guideStatsTitle,
    onTap: () => openGuideStats(context),
  );

  /// The lines under the numbers, on a phone held sideways.
  bool _open = false;

  /// The heading, as those of the sections beside it.
  Widget _title(AppLocalizations l10n) => Text(
    l10n.frameNightTitle,
    style: Theme.of(context).textTheme.titleMedium,
  );

  /// The night in numbers; a tap opens the lines [_body] has under them.
  Widget _sideways(AppLocalizations l10n, GuidingNight night) {
    final usual = night.flagged
        .map((f) => f.guiding.nightMedianRms)
        .nonNulls
        .firstOrNull;
    final numbers = night.measuredFrames > 0;
    return Column(
      key: const Key('stats-guiding-night'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: AraSpace.s8,
      children: [
        _title(l10n),
        PhoneGroup(
          rows: [
            if (numbers)
              // One button to a screen reader, its numbers in its name.
              MergeSemantics(
                child: Semantics(
                  button: true,
                  label: l10n.frameNightTitle,
                  expanded: _open,
                  child: InkWell(
                    key: const Key('stats-guiding-open'),
                    onTap: () => setState(() => _open = !_open),
                    child: Row(
                      children: [
                        Expanded(
                          child: PhoneStats(
                            columns: usual == null ? 2 : 3,
                            stats: [
                              if (usual != null)
                                PhoneStat(
                                  '${usual.toStringAsFixed(2)}″', // l10n-ok
                                  l10n.statsGuidingError,
                                ),
                              PhoneStat(
                                '${night.measuredFrames}',
                                l10n.statsGuidedFrames,
                              ),
                              PhoneStat(
                                '${night.flagged.length}',
                                l10n.statsStoodOut,
                                color: night.flagged.isEmpty
                                    ? null
                                    : AraColors.accentBusy,
                              ),
                            ],
                          ),
                        ),
                        Padding(
                          padding: const EdgeInsets.only(right: 8),
                          child: Icon(
                            _open ? Icons.expand_less : Icons.expand_more,
                            color: AraColors.textSecondary,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            if (_open || !numbers)
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
                child: _body(l10n, night, kSimpleUnit),
              ),
            _guideStats(l10n),
          ],
        ),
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
