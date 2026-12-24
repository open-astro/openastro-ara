import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../models/stats/calendar_stats.dart';
import '../../../state/stats/calendar_state.dart';
import '../../../l10n/l10n.dart';
import '../../../screens/simple/phone_page.dart' show phonePageSideways;
import '../../../screens/simple/phone_sheet.dart';
import '../../../theme/ara_colors.dart';
import '../../../theme/ara_metrics.dart';
import 'chart_card.dart';
import 'chart_stale_chip.dart';
import '../../adaptive_controls.dart';
import '../stats_format.dart';
import '../stats_pull_refresh.dart';

/// §50.6 GitHub-style calendar heatmap — one cell per day in a rolling
/// [_daysShown]-day window, shaded by that night's integration minutes, from
/// the live daemon (`GET /api/v1/stats/calendar`). Replaces the Phase-12g demo
/// that summed integration from the in-memory library. fl_chart has no native
/// heatmap, so this is a Wrap of square tiles.
class CalendarHeatmap extends ConsumerStatefulWidget {
  const CalendarHeatmap({super.key});

  @override
  ConsumerState<CalendarHeatmap> createState() => _CalendarHeatmapState();
}

class _CalendarHeatmapState extends ConsumerState<CalendarHeatmap>
    with StatsPullRefresh<CalendarHeatmap> {
  @override
  Future<void> pullRefresh() => _refresh();

  static const int _daysShown = 49;
  static const _staleWords =
      'Couldn’t refresh — showing the last loaded calendar.';

  // Local spinner/banner flags so the heatmap stays on screen during and after
  // a manual refresh (refresh() holds the old data). See StatsRefreshMixin.
  bool _refreshing = false;
  bool _staleError = false;

  Future<void> _refresh() async {
    if (_refreshing) return;
    setState(() => _refreshing = true);
    try {
      await ref.read(calendarProvider.notifier).refresh();
      if (mounted) setState(() => _staleError = false);
    } catch (_) {
      if (mounted) setState(() => _staleError = true);
    } finally {
      if (mounted) setState(() => _refreshing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(calendarProvider, (_, next) {
      if (_staleError && next.hasValue && !next.isLoading) {
        setState(() => _staleError = false);
      }
    });
    final async = ref.watch(calendarProvider);
    final stats = async.asData?.value;
    final spinning = _refreshing || (async.isLoading && stats == null);

    // Real wall-clock — the rolling window advances as time moves.
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final start = today.subtract(const Duration(days: _daysShown - 1));

    // Integration minutes per day within the rendered window. Days outside it
    // (the server may return a slightly wider range) are dropped so they don't
    // inflate `maxMins` and wash out contrast. `minutesByDay` already has one
    // entry per day, so this is a straight copy of the in-window entries.
    final perDay = <String, int>{};
    if (stats != null) {
      stats.minutesByDay.forEach((key, mins) {
        final d = DateTime.tryParse(key);
        if (d == null || d.isBefore(start) || d.isAfter(today)) return;
        perDay[key] = mins;
      });
    }
    final maxMins =
        perDay.values.isEmpty ? 0 : perDay.values.reduce((a, b) => a > b ? a : b);

    if (phonePageSideways(context) && stats != null) {
      return _sideways(start, perDay, maxMins);
    }
    return ChartCard(
      title: 'Calendar Heatmap',
      subtitle:
          'Integration minutes per night, last $_daysShown days (peak: ${maxMins}m)',
      height: 200,
      child: Stack(
        children: [
          _body(async, stats, start, perDay, maxMins),
          if (_staleError && stats != null)
            const Positioned(
              top: 0,
              left: 4,
              child: ChartStaleChip(
                tooltip: _staleWords,
              ),
            ),
          // The page's pull down refreshes; this shows it running.
          if (spinning)
            const Positioned(
              top: 12,
              right: 16,
              child: SizedBox(width: 16, height: 16, child: AdaptiveProgressIndicator(strokeWidth: 2)),
            ),
        ],
      ),
    );
  }

  /// Three rows of days under what they mean, the most of one night at the
  /// right.
  Widget _sideways(DateTime start, Map<String, int> perDay, int maxMins) {
    final l10n = context.l10n;
    return Column(
      key: const Key('stats-heat'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_staleError)
          const Align(
            alignment: Alignment.centerLeft,
            child: ChartStaleChip(
              tooltip: _staleWords,
            ),
          ),
        Padding(
          padding: const EdgeInsets.fromLTRB(6, 2, 6, 6),
          child: Wrap(
            alignment: WrapAlignment.spaceBetween,
            spacing: 8,
            children: [
              Text(
                l10n.statsHeatHead(_daysShown ~/ 7),
                style: kSimpleUnit.copyWith(fontWeight: FontWeight.w600),
              ),
              if (maxMins > 0)
                Text(
                  l10n.statsHeatMost(formatIntegrationHours(maxMins / 60)),
                  style: kSimpleUnit,
                ),
            ],
          ),
        ),
        PhoneGroup(
          rows: [
            Padding(
              padding: const EdgeInsets.all(10),
              child: LayoutBuilder(
                builder: (context, room) {
                  const across = 17, gap = 4.0;
                  final side = ((room.maxWidth - gap * (across - 1)) / across)
                      .floorToDouble();
                  return Wrap(
                    spacing: gap,
                    runSpacing: gap,
                    children: [
                      for (var i = 0; i < _daysShown; i++)
                        _Cell(
                          date: start.add(Duration(days: i)),
                          minutes:
                              perDay[CalendarStats.dayKey(
                                start.add(Duration(days: i)),
                              )] ??
                              0,
                          maxMinutes: maxMins,
                          sideways: side,
                        ),
                    ],
                  );
                },
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _body(
    AsyncValue<CalendarStats?> async,
    CalendarStats? stats,
    DateTime start,
    Map<String, int> perDay,
    int maxMins,
  ) {
    if (async.isLoading && stats == null) {
      return const _Hint('Loading calendar…');
    }
    if (async.hasError && stats == null) {
      return _Hint(
        'Could not load the calendar.',
        onRetry: () => unawaited(_refresh()),
      );
    }
    if (stats == null) {
      return const _Hint('Connect to a server to see your capture calendar.');
    }

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Wrap(
              spacing: 4,
              runSpacing: 4,
              children: [
                for (var i = 0; i < _daysShown; i++)
                  _Cell(
                    date: start.add(Duration(days: i)),
                    minutes:
                        perDay[CalendarStats.dayKey(start.add(Duration(days: i)))] ?? 0,
                    maxMinutes: maxMins,
                  ),
              ],
            ),
          ),
          const SizedBox(height: 6),
          Row(children: [
            Text('Less',
                style: Theme.of(context).textTheme.labelSmall?.copyWith(
                      color: AraColors.textDisabled,
                    )),
            const SizedBox(width: 6),
            for (final s in [0.15, 0.3, 0.6, 0.85, 1.0])
              Container(
                margin: const EdgeInsets.only(right: 3),
                width: 12,
                height: 12,
                decoration: BoxDecoration(
                  color: _shade(s),
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            const SizedBox(width: 4),
            Text('More',
                style: Theme.of(context).textTheme.labelSmall?.copyWith(
                      color: AraColors.textDisabled,
                    )),
          ]),
        ],
      ),
    );
  }

}

// Cell shade scales with that day's integration vs the window peak.
Color _shade(double t) {
  if (t <= 0) return AraColors.bgPanel;
  final base = AraColors.selectionBg;
  return Color.lerp(AraColors.border, base, t.clamp(0.05, 1.0)) ?? base;
}

/// The same from grey to light blue, on a panel as dark as [_shade]'s lowest.
Color _sidewaysShade(double t) => t <= 0
    ? AraColors.bgInput
    : t <= 0.5
    ? Color.lerp(AraColors.selectionTint, AraColors.selectionBg, t * 2)!
    : Color.lerp(AraColors.selectionBg, AraColors.linkText, t * 2 - 1)!;

class _Cell extends StatelessWidget {
  final DateTime date;
  final int minutes;
  final int maxMinutes;

  /// The cell's side on a phone held sideways.
  final double? sideways;
  const _Cell({
    required this.date,
    required this.minutes,
    required this.maxMinutes,
    this.sideways,
  });

  @override
  Widget build(BuildContext context) {
    final t = maxMinutes == 0 ? 0.0 : minutes / maxMinutes;
    return Tooltip(
      message:
          '${date.year}-${date.month}-${date.day}: ${minutes == 0 ? 'no captures' : '$minutes min'}',
      child: Container(
        width: sideways ?? 16,
        height: sideways ?? 16,
        decoration: BoxDecoration(
          color: sideways == null ? _shade(t) : _sidewaysShade(t),
          borderRadius: BorderRadius.circular(3),
          border: sideways == null
              ? Border.all(color: AraColors.border, width: 0.5)
              : null,
        ),
      ),
    );
  }
}

class _Hint extends StatelessWidget {
  const _Hint(this.message, {this.onRetry});

  final String message;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 24),
            child: Text(
              message,
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: AraColors.textDisabled,
                  ),
            ),
          ),
          if (onRetry != null)
            TextButton(onPressed: onRetry, child: const Text('Retry')),
        ],
      ),
    );
  }
}
