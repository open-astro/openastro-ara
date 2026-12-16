import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../models/fault_row.dart';
import '../../state/faults/fault_feed_state.dart';
import '../../state/faults/faults_state.dart';
import '../../theme/ara_colors.dart';
import '../status_indicator.dart';
import '../../util/friendly_error.dart';
import '../../l10n/l10n.dart';
import '../adaptive_controls.dart';

/// §42.6 fault feed per playbook §42 — renders inline below the diagnostic
/// panel. Collapsed by default: the header rolls up the LIVE standing-fault
/// set (`activeFaultsProvider`, the same overlay the equipment chips blend);
/// expanding shows the persisted fault history (`GET /api/v1/faults`,
/// newest-first, WS-refreshed) with each fault's §42.3 reaction outcome.
class FaultPanel extends ConsumerStatefulWidget {
  const FaultPanel({super.key});

  @override
  ConsumerState<FaultPanel> createState() => _FaultPanelState();
}

class _FaultPanelState extends ConsumerState<FaultPanel> {
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final standing = ref.watch(activeFaultsProvider);
    final n = standing.byDeviceType.length;
    final level = n == 0
        ? StatusLevel.connected
        : standing.byDeviceType.values
            .map((f) => f.level)
            .reduce((a, b) => statusLevelRank(a) >= statusLevelRank(b) ? a : b);
    final label = n == 0
        ? l10n.faultsNoneStanding
        : level == StatusLevel.error
        ? l10n.faultsCritical(n)
        : l10n.faultsAdvisory(n);
    return Container(
      decoration: const BoxDecoration(
        color: AraColors.bgPanel,
        border: Border(top: BorderSide(color: AraColors.border)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          InkWell(
            onTap: () => setState(() => _expanded = !_expanded),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              child: Row(
                children: [
                  Icon(_expanded ? Icons.expand_more : Icons.chevron_right,
                      size: 18, color: AraColors.textSecondary),
                  const SizedBox(width: 4),
                  // Expanded, not a Spacer: the label ellipsizes in the
                  // 320 px rail instead of overflowing (as DiagnosticPanel).
                  Expanded(
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: StatusIndicator(level: level, label: label),
                    ),
                  ),
                  if (_expanded)
                    IconButton(
                      icon: const Icon(Icons.refresh, size: 16),
                      color: AraColors.textSecondary,
                      tooltip: l10n.faultsRefresh,
                      onPressed: () =>
                          ref.read(faultFeedProvider.notifier).refresh(),
                    ),
                ],
              ),
            ),
          ),
          if (_expanded)
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 160),
              child: _FaultHistoryList(),
            ),
        ],
      ),
    );
  }
}

class _FaultHistoryList extends ConsumerWidget {
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final feed = ref.watch(faultFeedProvider);
    final notifier = ref.read(faultFeedProvider.notifier);
    return feed.when(
      loading: () => const Center(
          child: Padding(
              padding: EdgeInsets.all(12),
              child: SizedBox(
                  width: 16,
                  height: 16,
                  child: AdaptiveProgressIndicator(strokeWidth: 2)))),
      error: (e, _) => Padding(
        padding: const EdgeInsets.all(12),
        child: Text(friendlyError(context.l10n, e, action: context.l10n.actionLoadFaults),
            style: Theme.of(context)
                .textTheme
                .bodySmall
                ?.copyWith(color: AraColors.textSecondary)),
      ),
      data: (rows) {
        if (rows == null || rows.isEmpty) {
          return Padding(
            padding: const EdgeInsets.all(12),
            child: Text(
                rows == null
                    ? context.l10n.faultsNoServer
                    : context.l10n.faultsNoneRecorded,
                style: Theme.of(context)
                    .textTheme
                    .bodySmall
                    ?.copyWith(color: AraColors.textSecondary)),
          );
        }
        final groups = groupFaultRows(rows);
        final hasMore = notifier.hasMore;
        return ListView.builder(
          shrinkWrap: true,
          itemCount: groups.length + (hasMore ? 1 : 0),
          itemBuilder: (context, i) {
            if (i == groups.length) {
              return ListTile(
                dense: true,
                title: Text(context.l10n.faultsLoadMore,
                    textAlign: TextAlign.center,
                    style: Theme.of(context)
                        .textTheme
                        .bodySmall
                        ?.copyWith(color: AraColors.textSecondary)),
                onTap: notifier.loadMore,
              );
            }
            return FaultGroupTile(group: groups[i]);
          },
        );
      },
    );
  }
}

/// #1767 — consecutive rows (newest first) for one device and fault type shown as one entry.
/// Presentation only: every row stays in the feed and in [rows].
class FaultGroup {
  final List<FaultRow> rows;
  const FaultGroup(this.rows);
  int get count => rows.length;
  DateTime get lastUtc => rows.first.detectedUtc;
  DateTime get firstUtc => rows.last.detectedUtc;
}

/// A fault row carries no episode id, so an episode is: same session, device and fault type,
/// each row within [faultEpisodeGap] of the next. A longer quiet gap starts a new episode.
const faultEpisodeGap = Duration(minutes: 10);

List<FaultGroup> groupFaultRows(List<FaultRow> rows) {
  String key(FaultRow r) =>
      '${r.sessionId}|${r.equipmentType}|${r.equipmentId ?? r.equipmentName}|${r.faultType}';
  final groups = <List<FaultRow>>[];
  for (final r in rows) {
    // Newest first: the previous row of the group is the later one.
    if (groups.isNotEmpty &&
        key(groups.last.last) == key(r) &&
        groups.last.last.detectedUtc.difference(r.detectedUtc) <=
            faultEpisodeGap) {
      groups.last.add(r);
    } else {
      groups.add([r]);
    }
  }
  return [for (final g in groups) FaultGroup(g)];
}

/// A group of one is a plain [FaultHistoryTile]; a longer one is a collapsed row with the
/// count and first / last time, its raw rows behind a tap.
class FaultGroupTile extends StatelessWidget {
  final FaultGroup group;
  const FaultGroupTile({super.key, required this.group});

  @override
  Widget build(BuildContext context) {
    if (group.count == 1) return FaultHistoryTile(row: group.rows.first);
    final r = group.rows.first;
    final l10n = context.l10n;
    final unresolved = group.rows.where((x) => !x.resolved).length;
    final span = l10n.faultGroupSpan(
      FaultHistoryTile.formatTime(group.firstUtc.toLocal()),
      FaultHistoryTile.formatTime(group.lastUtc.toLocal()),
    );
    // Once every row is resolved, the newest says how the run of faults ended.
    final o = unresolved > 0 ? FaultOutcome.unresolved : FaultOutcome.of(r);
    // The outcome in words too: night mode's red filter makes the dot colours look alike.
    final outcome = switch (o) {
      FaultOutcome.unresolved => l10n.faultGroupUnresolved(unresolved),
      FaultOutcome.recovered => l10n.faultGroupRecovered,
      FaultOutcome.released => l10n.faultGroupReleased,
    };
    // A single row's 8 px leading slot, so group and row titles line up.
    return ListTileTheme.merge(
      minLeadingWidth: 8,
      child: ExpansionTile(
        // The oldest row is the group's: an open group stays open when the feed refreshes.
        key: PageStorageKey('fault-group-${group.rows.last.id}'),
        dense: true,
        tilePadding: const EdgeInsets.symmetric(horizontal: 16),
        shape: const Border(),
        collapsedShape: const Border(),
        leading: StatusDot.of(o.level(r.faultType), size: 8),
        title: Text(
          // Count first, so an ellipsis never cuts the number; three lines, as a
          // single row, so the narrow iOS alert keeps the fault type.
          '${l10n.faultGroupCount(group.count)} · '
          '${r.equipmentName ?? r.equipmentType} — ${r.faultType.replaceAll('_', ' ')}',
          maxLines: 3,
          overflow: TextOverflow.ellipsis,
          style: Theme.of(context).textTheme.bodySmall,
        ),
        subtitle: Text(
          '$span · $outcome',
          // Tabular, as the rows' times: a new drop changes "last" without a shift.
          style: Theme.of(context).textTheme.labelSmall?.copyWith(
            color: AraColors.textSecondary,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
        // Indented, so an open group's rows read as its own and not as the next entries.
        childrenPadding: const EdgeInsetsDirectional.only(start: 16),
        children: [for (final row in group.rows) FaultHistoryTile(row: row)],
      ),
    );
  }
}

/// How a fault row ended. A row resolved because the user disconnected the device
/// mid-recovery (#1307) is released, not recovered. A row's dot and words read this,
/// and so do a group's.
enum FaultOutcome {
  unresolved,
  recovered,
  released;

  static FaultOutcome of(FaultRow row) => !row.resolved
      ? unresolved
      : (row.actionTaken?.startsWith('released') ?? false)
      ? released
      : recovered;

  /// The dot: an open fault by its kind; released is grey, the device is off
  /// (DESIGN.md status rule), not the recovered green.
  StatusLevel level(String faultType) => switch (this) {
    FaultOutcome.unresolved => faultKindLevel(faultType),
    FaultOutcome.recovered => StatusLevel.connected,
    FaultOutcome.released => StatusLevel.disconnected,
  };
}

/// One fault-history row: severity/resolution dot, device + kind, details,
/// the §42.3 reaction outcome, and the detection time. Shared with the §42.6
/// per-session timeline dialog.
class FaultHistoryTile extends StatelessWidget {
  final FaultRow row;
  const FaultHistoryTile({super.key, required this.row});

  @override
  Widget build(BuildContext context) {
    final o = FaultOutcome.of(row);
    final dot = o.level(row.faultType);
    final device = row.equipmentName ?? row.equipmentType;
    // A row resolved because the user disconnected the device mid-recovery
    // (#1307) is not "recovered": say what happened.
    final outcome = switch (o) {
      FaultOutcome.unresolved => row.actionTaken ?? context.l10n.faultUnresolved,
      FaultOutcome.recovered => context.l10n.faultGroupRecovered,
      FaultOutcome.released => context.l10n.faultGroupReleased,
    };
    return ListTile(
      dense: true,
      // The 8 px dot needs no 40 px leading slot; the title gets the room.
      minLeadingWidth: 8,
      leading: StatusDot.of(dot, size: 8),
      title: Text(
        '$device — ${row.faultType.replaceAll('_', ' ')}'
        '${row.details == null ? '' : ' (${row.details})'}',
        // Three lines: in the narrow iOS alert a camera name plus the fault
        // type needs three, and the fault type must not be cut off.
        maxLines: 3,
        overflow: TextOverflow.ellipsis,
        style: Theme.of(context).textTheme.bodySmall,
      ),
      subtitle: Text(
        outcome,
        style: Theme.of(context)
            .textTheme
            .labelSmall
            ?.copyWith(color: AraColors.textSecondary),
      ),
      trailing: Text(
        formatTime(row.detectedUtc.toLocal()),
        style: Theme.of(context).textTheme.labelSmall?.copyWith(
          color: AraColors.textSecondary,
          fontFeatures: const [FontFeature.tabularFigures()],
        ),
      ),
    );
  }

  static String formatTime(DateTime t) =>
      '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}:${t.second.toString().padLeft(2, '0')}';
}
