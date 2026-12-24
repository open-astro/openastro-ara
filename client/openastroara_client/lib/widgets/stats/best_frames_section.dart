import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/l10n.dart';
import '../../models/stats/best_frame.dart';
import '../../state/stats/best_frames_state.dart';
import '../../screens/simple/phone_page.dart' 
    show phonePageSideways, phonePageTall;
import '../../screens/simple/phone_sheet.dart';
import '../../state/library/live_library_state.dart' show libraryApiProvider;
import '../../theme/ara_colors.dart';
import '../../theme/ara_metrics.dart';
import 'stats_format.dart';
import '../adaptive_controls.dart';
import 'stats_pull_refresh.dart';

/// §50 Stats dashboard Best Frames section — the catalog's top-ranked frames
/// (best composite quality first) from the live daemon
/// (`GET /api/v1/stats/best-frames`), replacing the Phase 12g.1 demo list.
class BestFramesSection extends ConsumerStatefulWidget {
  const BestFramesSection({super.key});

  @override
  ConsumerState<BestFramesSection> createState() => _BestFramesSectionState();
}

class _BestFramesSectionState extends ConsumerState<BestFramesSection>
    with StatsPullRefresh<BestFramesSection> {
  @override
  Future<void> pullRefresh() => _refresh();

  // Local spinner/banner flags so the list stays on screen during and after a
  // manual refresh (refresh() holds the old data instead of dropping to
  // loading). See StatsRefreshMixin.
  bool _refreshing = false;
  bool _staleError = false;

  Future<void> _refresh() async {
    if (_refreshing) return;
    setState(() => _refreshing = true);
    try {
      await ref.read(bestFramesProvider.notifier).refresh();
      if (mounted) setState(() => _staleError = false);
    } catch (_) {
      if (mounted) setState(() => _staleError = true);
    } finally {
      if (mounted) setState(() => _refreshing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(bestFramesProvider, (_, next) {
      if (_staleError && next.hasValue && !next.isLoading) {
        setState(() => _staleError = false);
      }
    });
    final async = ref.watch(bestFramesProvider);
    final frames = async.asData?.value;
    final spinning = _refreshing || (async.isLoading && frames == null);

    if (phonePageSideways(context) && (frames?.isNotEmpty ?? false)) {
      return _sideways(frames!);
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Text('Best Frames',
                  style: Theme.of(context).textTheme.titleMedium),
            ),
            // The page's pull down refreshes; this shows it running.
            if (spinning)
              const Padding(
                padding: EdgeInsets.all(8),
                child: SizedBox(width: 16, height: 16, child: AdaptiveProgressIndicator(strokeWidth: 2)),
              ),
          ],
        ),
        const SizedBox(height: 8),
        if (_staleError && frames != null) const _StaleBanner(),
        _body(async, frames),
      ],
    );
  }

  /// Every frame, or the best two; null: every one where there is the height.
  bool? _picked;

  /// The best of them with their pictures, the others behind a button.
  Widget _sideways(List<BestFrame> frames) {
    final l10n = context.l10n;
    final api = ref.watch(libraryApiProvider);
    final all = _picked ?? phonePageTall(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_staleError) const _StaleBanner(),
        PhoneGroup(
          head: l10n.statsBestFrames,
          rows: [
            for (final f in all ? frames : frames.take(2))
              PhoneRow(
                leading: ClipRRect(
                  borderRadius: BorderRadius.circular(AraRadius.field),
                  child: SizedBox.square(
                    dimension: 44,
                    child: ColoredBox(
                      color: AraColors.bgInput,
                      child: api == null
                          ? null
                          : Image.network(
                              api.thumbnailUrl(f.frameId),
                              fit: BoxFit.cover,
                              excludeFromSemantics: true,
                              errorBuilder: (_, _, _) => const Icon(
                                Icons.image_outlined,
                                size: 20,
                                color: AraColors.textDisabled,
                              ),
                            ),
                    ),
                  ),
                ),
                label: f.targetName.isEmpty
                    ? l10n.statsUnnamedTarget
                    : f.targetName,
                sub: [
                  ?f.filterName,
                  if (f.capturedUtc != null) formatStatsDate(f.capturedUtc),
                ].join(' · '),
                trailing: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Text(
                      f.compositeScore.toStringAsFixed(2),
                      style: kPhoneText.copyWith(fontWeight: FontWeight.w600),
                    ),
                    Text(l10n.statsScore, style: kSimpleUnit),
                  ],
                ),
              ),
            if (frames.length > 2)
              PhoneRow(
                key: const Key('stats-best-all'),
                label: all
                    ? l10n.libraryFewer
                    : l10n.libraryAll(frames.length),
                chevron: false,
                trailing: Icon(
                  all ? Icons.expand_less : Icons.expand_more,
                  color: AraColors.textSecondary,
                ),
                onTap: () => setState(() => _picked = !all),
              ),
          ],
        ),
      ],
    );
  }

  Widget _body(
    AsyncValue<List<BestFrame>?> async,
    List<BestFrame>? frames,
  ) {
    if (async.isLoading && frames == null) {
      return const _Hint('Loading best frames…');
    }
    if (async.hasError && frames == null) {
      return Row(
        children: [
          const Expanded(child: _Hint('Could not load best frames.')),
          TextButton(
            onPressed: () => unawaited(_refresh()),
            child: const Text('Retry'),
          ),
        ],
      );
    }
    if (frames == null) {
      return const _Hint('Connect to a server to see your best frames.');
    }
    if (frames.isEmpty) {
      return const _Hint('No scored frames yet — your best frames appear here once captures are quality-scored.');
    }
    return Column(
      children: [
        for (final entry in frames.asMap().entries)
          _BestFrameTile(rank: entry.key + 1, frame: entry.value),
      ],
    );
  }
}

/// Shown above the stale list when a manual refresh failed but data remains.
class _StaleBanner extends StatelessWidget {
  const _StaleBanner();

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(
        children: [
          const Icon(Icons.sync_problem, size: 14, color: AraColors.accentBusy),
          const SizedBox(width: 6),
          Flexible(
            child: Text(
              'Couldn’t refresh — showing the last loaded frames.',
              style: Theme.of(context).textTheme.labelSmall?.copyWith(
                    color: AraColors.accentBusy,
                  ),
            ),
          ),
        ],
      ),
    );
  }
}

class _BestFrameTile extends StatelessWidget {
  const _BestFrameTile({required this.rank, required this.frame});

  final int rank;
  final BestFrame frame;

  @override
  Widget build(BuildContext context) {
    final subtitle = [
      'Score ${frame.compositeScore.toStringAsFixed(2)}',
      ?frame.filterName,
      if (frame.capturedUtc != null) formatStatsDate(frame.capturedUtc),
    ].join(' · ');

    return ListTile(
      dense: true,
      leading: CircleAvatar(
        radius: 12,
        backgroundColor: AraColors.selectionBg,
        child: Text('$rank', style: Theme.of(context).textTheme.labelSmall),
      ),
      title: Text(
        frame.targetName.isEmpty ? '(unnamed target)' : frame.targetName,
        style: Theme.of(context).textTheme.bodyMedium,
      ),
      subtitle: Text(subtitle),
    );
  }
}

class _Hint extends StatelessWidget {
  const _Hint(this.message);

  final String message;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Text(message,
          style: const TextStyle(color: AraColors.textSecondary)),
    );
  }
}
