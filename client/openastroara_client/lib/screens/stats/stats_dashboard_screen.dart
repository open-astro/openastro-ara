import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/l10n.dart';
import '../../state/stats/stats_targets_state.dart';
import '../../widgets/adaptive_refresh.dart';
import '../simple/phone_page.dart' show pageBar, phonePageSideways;
import '../simple/phone_sheet.dart';
import '../../widgets/stats/achievements_section.dart';
import '../../widgets/stats/best_frames_section.dart';
import '../../widgets/stats/charts/calendar_heatmap.dart';
import '../../widgets/stats/guiding_night_section.dart';
import '../../widgets/stats/overview_section.dart';
import '../../widgets/stats/stats_pull_refresh.dart';

/// The Stats page, the same in both looks: Overview, the nights calendar,
/// Guiding tonight, Best frames and Achievements, from the live daemon
/// (`/api/v1/stats/*`).
class StatsDashboardScreen extends ConsumerWidget {
  const StatsDashboardScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) => Scaffold(
    appBar: pageBar(
      context,
      title: context.l10n.shellStats,
      AppBar(
      // The icon leads, as on Sky Album's title.
      title: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.bar_chart_outlined),
          const SizedBox(width: 8),
          Flexible(
            child: Text(
              context.l10n.shellStats,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      ),
    )),
    // Pull down refreshes every section, as on Sky Album. One Column, not a
    // lazy list: every section is built, so a pull reaches the ones below the
    // fold too.
    // Clear of a camera cutout beside a phone held sideways.
    body: SafeArea(
      top: false,
      bottom: false,
      child: AdaptiveRefresh(
      onRefresh: () => Future.wait([
        for (final refresh in [...ref.read(statsPullRefreshersProvider)])
          refresh(),
        // The hours already imaged per target, which planning shows. A read
        // that fails keeps the figures it has.
        ref
            .read(statsTargetsProvider.notifier)
            .refresh()
            .catchError((Object _) {}),
      ]),
      slivers: [
        // Sideways in two columns: the totals beside what stood out.
        if (phonePageSideways(context))
          const SliverPadding(
            padding: EdgeInsets.only(bottom: 16),
            sliver: SliverToBoxAdapter(
              child: PhoneLook(
                sideways: true,
                columns: 2,
                child: PhoneSplit(
                  left: [OverviewSection(), CalendarHeatmap(), OverviewRest()],
                  right: [
                    GuidingNightSection(),
                    BestFramesSection(),
                    AchievementsSection(),
                  ],
                ),
              ),
            ),
          )
        else
        const SliverPadding(
          padding: EdgeInsets.all(16),
          sliver: SliverToBoxAdapter(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                OverviewSection(),
                SizedBox(height: 12),
                CalendarHeatmap(),
                SizedBox(height: 24),
                GuidingNightSection(),
                SizedBox(height: 24),
                BestFramesSection(),
                SizedBox(height: 24),
                AchievementsSection(),
                SizedBox(height: 24),
              ],
            ),
          ),
        ),
      ],
    ),
    ),
  );
}
