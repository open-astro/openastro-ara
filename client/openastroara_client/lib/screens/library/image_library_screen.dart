import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import '../../util/friendly_error.dart';
import '../../l10n/l10n.dart';

import 'package:intl/intl.dart' show DateFormat;
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../models/library/live_library.dart';
import '../../services/library_api.dart' show LibraryClient;
import '../../state/faults/fault_feed_state.dart';
import '../../state/library/library_selection.dart';
import '../../state/library/mosaics_state.dart';
import '../../state/library/library_state.dart';
import '../../state/library/live_library_state.dart';
import '../../state/library/session_delete_state.dart';
import '../../state/simple_messages_state.dart';
import '../../theme/ara_colors.dart';
import '../../theme/ara_metrics.dart';
import '../../state/backup/backup_stream_state.dart';
import '../../widgets/imaging/fault_panel.dart'
    show FaultGroupTile, groupFaultRows;
import '../../widgets/imaging/polar_error_rating.dart';
import '../../widgets/library/bulk_action_bar.dart';
import '../../widgets/library/mosaics_section.dart';
import '../../widgets/library/frame_thumbnail.dart';
import '../../widgets/library/load_more_button.dart';
import '../calibration/calibration_screen.dart';
import '../simple/simple_device_windows.dart' show simpleClockTime;
import '../simple/simple_shell.dart' show simpleRailScale;
import '../simple/companion_portrait_shell.dart'
    show kSidewaysWideWidth, simpleColumnMargin;
import '../simple/phone_page.dart';
import '../simple/phone_sheet.dart';
import 'live_frame_viewer_screen.dart';
import '../../widgets/adaptive_dialog.dart';
import '../../widgets/adaptive_controls.dart';
import '../../widgets/page_with_stop.dart';

String _friendlyDate(AppLocalizations l, DateTime utc) =>
    DateFormat.yMMMd(l.localeName).format(utc.toLocal());

/// The sessions that show every frame on a phone held sideways; the others
/// show their first row.
class _OpenSessions extends Notifier<Set<String>> {
  @override
  Set<String> build() => const {};

  void toggle(String id) =>
      state = state.contains(id) ? ({...state}..remove(id)) : {...state, id};
}

final _openSessionsProvider =
    NotifierProvider.autoDispose<_OpenSessions, Set<String>>(_OpenSessions.new);

/// Frames beside each other on a phone held sideways: fewer at large text, so
/// the words under each stay whole.
int _sidewaysAcross(BuildContext context, double width) {
  final scale = MediaQuery.textScalerOf(context).scale(1);
  final tile = 118 * phonePageTiles(context);
  return math.max(1, (width / (tile * math.max(1, scale / 1.4) + 8)).ceil());
}

/// Image Library per playbook §40 — 12f.2: live over `/api/v1/sessions` +
/// `/api/v1/frames` (sessions, frame grids, capture-time thumbnails), with
/// the §39.5 [Capture Calibration Frames] flow on every session's overflow menu.
/// Photos-style layout: session sections with a lazy thumbnail grid, so
/// off-screen tiles never fetch their thumbnails.
class ImageLibraryScreen extends ConsumerWidget {
  const ImageLibraryScreen({super.key, this.onCalibrate, this.onResume});

  /// What a session's two actions do instead, where there is no Run tab to
  /// land on: Simple Mode opens its own Calibration and Plan.
  final ValueChanged<LibrarySession>? onCalibrate;
  final ValueChanged<LibrarySession>? onResume;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final sessions = ref.watch(liveLibrarySessionsProvider);
    final grouping = ref.watch(libraryGroupingProvider);

    return Scaffold(
      appBar: pageBar(
        context,
        title: context.l10n.shellLibrary,
        AppBar(
        title: const Text('Image Library'),
        bottom: const PreferredSize(
          preferredSize: Size.fromHeight(52),
          child: _LibraryToolbar(),
        ),
      )),
      // Clear of a camera cutout beside a phone held sideways.
      body: SafeArea(
        top: false,
        bottom: false,
        child: _PhoneTools(child: sessions.when(
        loading: () => const Center(child: AdaptiveProgressIndicator()),
        error: (e, _) => _CenteredNotice(
          message: friendlyError(context.l10n, e, action: context.l10n.actionLoadLibrary),
          action: OutlinedButton(
            onPressed: () =>
                ref.read(liveLibrarySessionsProvider.notifier).refresh(),
            child: const Text('Retry'),
          ),
        ),
        data: (list) {
          if (list == null) {
            return const _CenteredNotice(
              message: 'Connect to a server to browse its library.',
            );
          }
          if (list.isEmpty) {
            return const _CenteredNotice(
              message: 'No sessions yet — captured frames will appear here.',
            );
          }
          final filter = ref.watch(libraryFilterProvider);
          final visible = list.where(filter.matchesSession).toList();
          final hasMorePages = ref
              .read(liveLibrarySessionsProvider.notifier)
              .hasMore;
          if (visible.isEmpty) {
            return _CenteredNotice(
              message: 'No sessions match "${filter.query}".',
              detail: hasMorePages
                  ? 'More sessions exist on the server — load them to widen the search.'
                  : null,
              action: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  OutlinedButton(
                    onPressed: () =>
                        ref.read(libraryFilterProvider.notifier).clear(),
                    child: const Text('Clear filters'),
                  ),
                  // A match may live in an unfetched page (r1) — keep paging
                  // reachable without forcing the user to drop their filter.
                  if (hasMorePages) ...[
                    const SizedBox(width: 8),
                    LoadMoreButton(
                      onLoadMore: () => ref
                          .read(liveLibrarySessionsProvider.notifier)
                          .loadMore(),
                    ),
                  ],
                ],
              ),
            );
          }
          final sideways = phonePageSideways(context);
          final groups = _groupSessions(context.l10n, visible, grouping);
          return Column(
            children: [
              Expanded(
                child: RefreshIndicator(
                  onRefresh: () async {
                    await ref.read(liveLibrarySessionsProvider.notifier).refresh();
                    await ref.read(mosaicProjectsProvider.notifier).refresh();
                  },
                  child: CustomScrollView(
                    physics: const AlwaysScrollableScrollPhysics(),
                    slivers: [
                      if (!sideways)
                        const SliverToBoxAdapter(child: SizedBox(height: 8)),
                      // §47 / #1146 — mosaic projects with per-panel progress;
                      // renders nothing without a server or a project.
                      const SliverToBoxAdapter(child: MosaicsSection()),
                      for (final g in groups) ...[
                        // A lone "All sessions" banner is noise — group
                        // labels only earn their row when grouping is on.
                        if (grouping != LibraryGrouping.bySession)
                          SliverToBoxAdapter(child: _GroupLabel(g.label)),
                        for (final s in g.sessions) ...[
                          SliverToBoxAdapter(
                            // The header's open menu must stay on its own
                            // session when the list moves under it.
                            key: ValueKey((g.label, s.id)),
                            child: _SessionHeader(
                              session: s,
                              onCalibrate: onCalibrate,
                              onResume: onResume,
                            ),
                          ),
                          _SessionFramesGrid(sessionId: s.id),
                          SliverToBoxAdapter(
                            child: SizedBox(height: sideways ? 8 : 24),
                          ),
                        ],
                      ],
                      if (hasMorePages)
                        SliverToBoxAdapter(
                          child: Center(
                            child: Padding(
                              padding: const EdgeInsets.all(12),
                              child: LoadMoreButton(
                                onLoadMore: () => ref
                                    .read(liveLibrarySessionsProvider.notifier)
                                    .loadMore(),
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
              // Slides into view when selection is non-empty (§40.8).
              const LibraryBulkActionBar(),
            ],
          );
        },
      )),
      ),
    );
  }

  /// Apply the active grouping. Each group's sessions sort newest-first
  /// (matches NINA's UX).
  List<_SessionGroup> _groupSessions(
    AppLocalizations l,
    List<LibrarySession> sessions,
    LibraryGrouping grouping,
  ) {
    final sorted = [...sessions]
      ..sort((a, b) => b.sessionStartUtc.compareTo(a.sessionStartUtc));
    switch (grouping) {
      case LibraryGrouping.bySession:
        return [_SessionGroup(label: 'All sessions', sessions: sorted)];
      case LibraryGrouping.byTarget:
        final byTarget = <String, List<LibrarySession>>{};
        for (final s in sorted) {
          byTarget.putIfAbsent(s.targetName, () => []).add(s);
        }
        return byTarget.entries
            .map((e) => _SessionGroup(label: e.key, sessions: e.value))
            .toList();
      case LibraryGrouping.byDate:
        final byMonth = <String, List<LibrarySession>>{};
        final months = DateFormat.yMMM(l.localeName);
        for (final s in sorted) {
          final d = s.sessionStartUtc.toLocal();
          byMonth
              .putIfAbsent(months.format(d), () => [])
              .add(s);
        }
        return byMonth.entries
            .map((e) => _SessionGroup(label: e.key, sessions: e.value))
            .toList();
    }
  }
}

class _SessionGroup {
  final String label;
  final List<LibrarySession> sessions;
  const _SessionGroup({required this.label, required this.sessions});
}

class _CenteredNotice extends StatelessWidget {
  final String message;
  final String? detail;
  final Widget? action;
  const _CenteredNotice({required this.message, this.detail, this.action});

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(message, textAlign: TextAlign.center),
          if (detail != null) ...[
            const SizedBox(height: 4),
            Text(
              detail!,
              textAlign: TextAlign.center,
              style: Theme.of(
                context,
              ).textTheme.bodySmall?.copyWith(color: AraColors.textSecondary),
            ),
          ],
          if (action != null) ...[const SizedBox(height: 12), action!],
        ],
      ),
    );
  }
}

class _GroupLabel extends StatelessWidget {
  final String label;
  const _GroupLabel(this.label);

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: phonePageSideways(context)
          ? const EdgeInsets.fromLTRB(6, 6, 6, 0)
          : const EdgeInsets.fromLTRB(20, 16, 20, 4),
      child: Text(
        label,
        style: Theme.of(
          context,
        ).textTheme.titleSmall?.copyWith(color: AraColors.textSecondary),
      ),
    );
  }
}

/// The grouping's names.
const _groupingLabels = {
  LibraryGrouping.bySession: 'All Sessions',
  LibraryGrouping.byTarget: 'By Target',
  LibraryGrouping.byDate: 'By Month',
};

/// What an upright phone's bar opens over the library: the search over the
/// list, or the sheet that groups and filters it.
enum _LibraryOpen { search, sessions }

/// The toolbar's controls on an upright phone: Search, Sessions and Refresh in
/// the bottom bar. Anywhere else [child] alone.
class _PhoneTools extends ConsumerStatefulWidget {
  const _PhoneTools({required this.child});

  final Widget child;

  @override
  ConsumerState<_PhoneTools> createState() => _PhoneToolsState();
}

class _PhoneToolsState extends ConsumerState<_PhoneTools> {
  _LibraryOpen? _open;

  void _toggle(_LibraryOpen what) =>
      setState(() => _open = _open == what ? null : what);

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final filter = ref.watch(libraryFilterProvider);
    final grouping = ref.watch(libraryGroupingProvider);
    // On the bar's column in a wide window.
    final margin = simpleColumnMargin(context);
    return PhonePageBody(
      tools: [
        PhoneTool(
          key: const Key('library-search'),
          icon: Icons.search,
          label: l10n.phoneSearch,
          selected: _open == _LibraryOpen.search,
          lit: filter.query.isNotEmpty,
          onTap: () => _toggle(_LibraryOpen.search),
        ),
        PhoneTool(
          key: const Key('library-sessions'),
          icon: Icons.filter_list,
          label: l10n.phoneSessions,
          selected: _open == _LibraryOpen.sessions,
          lit: filter.filterName != null || filter.minRating > 0,
          onTap: () => _toggle(_LibraryOpen.sessions),
        ),
        PhoneTool(
          key: const Key('library-refresh'),
          icon: Icons.refresh,
          label: l10n.bestRefresh,
          onTap: () => ref.read(liveLibrarySessionsProvider.notifier).refresh(),
        ),
      ],
      under: _open == _LibraryOpen.search || filter.query.isNotEmpty
          ? Padding(
              padding: phonePageSideways(context)
                  ? const EdgeInsets.only(bottom: 4)
                  : EdgeInsets.fromLTRB(margin, 4, margin, 8),
              child: Align(
                alignment: Alignment.centerLeft,
                heightFactor: 1,
                child: ConstrainedBox(
                  constraints: BoxConstraints(
                    maxWidth: kSidewaysWideWidth * simpleRailScale(context),
                  ),
                  child: const _SearchField(wide: true),
                ),
              ),
            )
          : null,
      sheet: _open != _LibraryOpen.sessions
          ? null
          : PhonePageSheet(
              title: l10n.phoneSessions,
              columns: 2,
              onClose: () => setState(() => _open = null),
              child: _sessions(filter, grouping),
            ),
      child: widget.child,
    );
  }

  Widget _sessions(LibraryFilter filter, LibraryGrouping grouping) {
    final names = <String>{
      for (final s
          in ref.watch(liveLibrarySessionsProvider).value ??
              const <LibrarySession>[])
        ...s.filtersUsed,
    }.toList()..sort();
    final n = ref.read(libraryFilterProvider.notifier);
    return PhoneSheetBody(
      foot: !filter.isActive
          ? null
          : FilledButton(
              style: PhoneFoot.quiet,
              onPressed: n.clear,
              child: Text(context.l10n.bestClearFilters),
            ),
      children: [
        PhonePick(
          options: [
            for (final e in _groupingLabels.entries)
              (
                Key('library-group-${e.key.name}'),
                e.value,
                null,
                grouping == e.key,
                () => ref.read(libraryGroupingProvider.notifier).set(e.key),
              ),
          ],
        ),
        PhonePick(
          options: [
            (
              const Key('library-filter-all'),
              'All filters',
              null,
              filter.filterName == null,
              () => n.setFilterName(null),
            ),
            for (final name in names)
              (
                Key('library-filter-$name'),
                name,
                null,
                filter.filterName == name,
                () => n.setFilterName(name),
              ),
          ],
        ),
        PhonePick(
          options: [
            for (var i = 0; i <= 5; i++)
              (
                Key('library-rating-$i'),
                i == 0 ? 'Any rating' : '$i+ stars',
                null,
                filter.minRating == i,
                () => n.setMinRating(i),
              ),
          ],
        ),
      ],
    );
  }
}

/// Quiet toolbar under the app bar: grouping popup, filter/rating pills, and
/// an inline search field — no dialogs for typing a search.
class _LibraryToolbar extends ConsumerWidget {
  const _LibraryToolbar();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final grouping = ref.watch(libraryGroupingProvider);
    final filter = ref.watch(libraryFilterProvider);
    final sessions = ref.watch(liveLibrarySessionsProvider).value ?? const [];
    final filterNames = {for (final s in sessions) ...s.filtersUsed}.toList()
      ..sort();
    return Container(
      height: 52,
      padding: const EdgeInsets.symmetric(horizontal: 12),
      alignment: Alignment.centerLeft,
      child: Row(
        children: [
          // The pill cluster scrolls when the window narrows; search and
          // refresh keep their footing on the right.
          Expanded(
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  PopupMenuButton<LibraryGrouping>(
                    tooltip: 'Group sessions',
                    onSelected: (g) =>
                        ref.read(libraryGroupingProvider.notifier).set(g),
                    itemBuilder: (context) => [
                      for (final e in _groupingLabels.entries)
                        CheckedPopupMenuItem(
                          value: e.key,
                          checked: grouping == e.key,
                          child: Text(e.value),
                        ),
                    ],
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 6,
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            _groupingLabels[grouping]!,
                            style: Theme.of(context).textTheme.titleSmall
                                ?.copyWith(fontWeight: FontWeight.w600),
                          ),
                          const Icon(
                            Icons.expand_more,
                            size: 18,
                            color: AraColors.textSecondary,
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  _FilterPill(
                    icon: Icons.filter_list,
                    label: filter.filterName ?? 'All filters',
                    active: filter.filterName != null,
                    onTap: () async {
                      final choice = await _pickFromMenu(context, [
                        'All filters',
                        ...filterNames,
                      ]);
                      if (choice == null) return;
                      if (!context.mounted) return;
                      ref
                          .read(libraryFilterProvider.notifier)
                          .setFilterName(
                            choice == 'All filters' ? null : choice,
                          );
                    },
                  ),
                  const SizedBox(width: 8),
                  _FilterPill(
                    icon: Icons.star_border,
                    label: filter.minRating == 0
                        ? 'Any rating'
                        : '${filter.minRating}+ stars',
                    active: filter.minRating > 0,
                    onTap: () async {
                      final choice = await _pickFromMenu(context, [
                        'Any rating',
                        for (var i = 1; i <= 5; i++) '$i+ stars',
                      ]);
                      if (choice == null) return;
                      if (!context.mounted) return;
                      ref
                          .read(libraryFilterProvider.notifier)
                          .setMinRating(
                            choice == 'Any rating'
                                ? 0
                                : int.parse(choice.substring(0, 1)),
                          );
                    },
                  ),
                  if (filter.isActive) ...[
                    const SizedBox(width: 8),
                    _FilterPill(
                      icon: Icons.clear,
                      label: 'Clear',
                      active: false,
                      onTap: () =>
                          ref.read(libraryFilterProvider.notifier).clear(),
                    ),
                  ],
                ],
              ),
            ),
          ),
          const SizedBox(width: 12),
          const _SearchField(),
          IconButton(
            tooltip: 'Refresh',
            icon: const Icon(Icons.refresh, size: 20),
            color: AraColors.textSecondary,
            onPressed: () =>
                ref.read(liveLibrarySessionsProvider.notifier).refresh(),
          ),
        ],
      ),
    );
  }
}

/// Inline debounced search over target names.
class _SearchField extends ConsumerStatefulWidget {
  const _SearchField({this.wide = false});

  /// The page's whole width and a finger's height: an upright phone's.
  final bool wide;

  @override
  ConsumerState<_SearchField> createState() => _SearchFieldState();
}

class _SearchFieldState extends ConsumerState<_SearchField> {
  late final _controller = TextEditingController(
    text: ref.read(libraryFilterProvider).query,
  );
  Timer? _debounce;

  @override
  void dispose() {
    _debounce?.cancel();
    _controller.dispose();
    super.dispose();
  }

  void _onChanged(String v) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 300), () {
      if (mounted) {
        ref.read(libraryFilterProvider.notifier).setQuery(v.trim());
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    // An external clear (the Clear pill) must empty the visible field too.
    ref.listen(libraryFilterProvider, (_, next) {
      if (next.query.isEmpty && _controller.text.isNotEmpty) {
        _controller.clear();
      }
    });
    return SizedBox(
      width: widget.wide ? null : 220,
      height: widget.wide ? 48 : 32,
      child: TextField(
        controller: _controller,
        onChanged: _onChanged,
        autofocus: widget.wide && _controller.text.isEmpty,
        style: widget.wide
            ? kPhoneText
            : Theme.of(context).textTheme.bodySmall,
        decoration: InputDecoration(
          isDense: true,
          contentPadding: EdgeInsets.zero,
          hintText: 'Search targets',
          hintStyle: Theme.of(
            context,
          ).textTheme.bodySmall?.copyWith(color: AraColors.textDisabled),
          prefixIcon: const Icon(
            Icons.search,
            size: 16,
            color: AraColors.textSecondary,
          ),
          filled: true,
          fillColor: AraColors.bgInput,
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(8),
            borderSide: BorderSide.none,
          ),
        ),
      ),
    );
  }
}

/// Bottom-sheet style single-choice menu used by the filter/rating pills.
Future<String?> _pickFromMenu(BuildContext context, List<String> options) {
  return showDialog<String>(
    context: context,
    builder: (context) => SimpleDialog(
      children: [
        for (final option in options)
          SimpleDialogOption(
            onPressed: () => Navigator.of(context).pop(option),
            child: Text(option),
          ),
      ],
    ),
  );
}

class _FilterPill extends StatelessWidget {
  final IconData icon;
  final String label;
  final bool active;
  final VoidCallback onTap;
  const _FilterPill({
    required this.icon,
    required this.label,
    required this.active,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final color = active ? AraColors.selectionFg : AraColors.textSecondary;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(16),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          color: active ? AraColors.selectionBg : AraColors.bgInput,
          borderRadius: BorderRadius.circular(16),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 14, color: color),
            const SizedBox(width: 6),
            Text(
              label,
              style: Theme.of(
                context,
              ).textTheme.bodySmall?.copyWith(color: color),
            ),
          ],
        ),
      ),
    );
  }
}

/// Section header for one session: title + metadata line on the left, faults
/// badge and an overflow menu (Capture Calibration Frames / Resume Target /
/// Delete all files) on the right — actions live behind "⋯" instead of a row
/// of link buttons.
class _SessionHeader extends ConsumerWidget {
  final LibrarySession session;
  final ValueChanged<LibrarySession>? onCalibrate;
  final ValueChanged<LibrarySession>? onResume;
  const _SessionHeader({
    required this.session,
    this.onCalibrate,
    this.onResume,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final api = ref.watch(libraryApiProvider);
    return phonePageSideways(context)
        ? LayoutBuilder(
            builder: (context, room) => _row(
              context,
              ref,
              api,
              across: _sidewaysAcross(context, room.maxWidth),
            ),
          )
        : _row(context, ref, api);
  }

  /// [across]: held sideways, the frames in the row under it.
  Widget _row(
    BuildContext context,
    WidgetRef ref,
    LibraryClient? api, {
    int? across,
  }) {
    final filters = session.filtersUsed.join(' · ');
    final sideways = across != null;
    final facts = [
      _friendlyDate(context.l10n, session.sessionStartUtc),
      // Sideways the button beside it says how many.
      if (!sideways) '${session.lightFrames} lights',
      if (session.calibrationFrames > 0)
        '${session.calibrationFrames} calibration',
      if (filters.isNotEmpty) filters,
    ];
    return Padding(
      padding: sideways
          ? const EdgeInsets.only(left: 6)
          : const EdgeInsets.fromLTRB(20, 12, 20, 10),
      child: Row(
        crossAxisAlignment: sideways
            ? CrossAxisAlignment.center
            : CrossAxisAlignment.end,
        children: [
          Expanded(
            child: sideways
                ? Semantics(
                    header: true,
                    child: Text(
                      [session.targetName, ...facts].join(' · '),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: kSimpleUnit.copyWith(fontWeight: FontWeight.w600),
                    ),
                  )
                : Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  session.targetName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(
                    context,
                  ).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: 2),
                Text(
                  facts.join(' · '),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: AraColors.textSecondary,
                  ),
                ),
              ],
            ),
          ),
          if (sideways) _AllFrames(sessionId: session.id, across: across),
          _SessionPaResidualBadge(sessionId: session.id),
          _SessionFaultsBadge(
            sessionId: session.id,
            targetName: session.targetName,
          ),
          if (ref.watch(sessionDeleteProvider).contains(session.id))
            SizedBox.square(
              dimension: 48,
              child: Center(
                child: SizedBox.square(
                  dimension: 16,
                  child: Semantics(
                    label: context.l10n.librarySessionWorking,
                    child: const AdaptiveProgressIndicator(strokeWidth: 2),
                  ),
                ),
              ),
            )
          else
            PopupMenuButton<String>(
              tooltip: 'Session actions',
              icon: const Icon(
                Icons.more_horiz,
                size: 20,
                color: AraColors.textSecondary,
              ),
              onSelected: (action) => _runAction(context, ref, action),
              itemBuilder: (context) => [
                const PopupMenuItem(
                  value: 'flats',
                  child: ListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    leading: Icon(Icons.add_photo_alternate_outlined, size: 18),
                    title: Text('Capture Calibration Frames'),
                  ),
                ),
                PopupMenuItem(
                  value: 'resume',
                  enabled: api != null || onResume != null,
                  child: const ListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    leading: Icon(Icons.replay, size: 18),
                    title: Text('Resume Target'),
                  ),
                ),
                PopupMenuItem(
                  value: 'delete',
                  enabled: api != null,
                  child: ListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    iconColor: AraColors.accentError,
                    textColor: AraColors.errorText,
                    leading: const Icon(Icons.delete_outline, size: 18),
                    title: Text(context.l10n.libraryDeleteAllFiles),
                  ),
                ),
              ],
            ),
        ],
      ),
    );
  }

  Future<void> _runAction(
    BuildContext context,
    WidgetRef ref,
    String action,
  ) async {
    switch (action) {
      case 'delete':
        await _deleteAllFiles(context, ref);
      case 'flats' when onCalibrate != null:
        onCalibrate!(session);
      case 'resume' when onResume != null:
        onResume!(session);
      case 'flats':
        // §39.5 — live since 12f.2: cards carry real session ids.
        await showDialog<void>(
          context: context,
          builder: (_) => MatchingFlatsDialog(
            sessionId: session.id,
            targetName: session.targetName,
            filterNames: session.filtersUsed,
          ),
        );
      case 'resume':
        // §40.6 — the server resumes the session's recorded sequence (or
        // synthesizes a per-filter plan from its lights) and we land on it
        // in the Run tab.
        final api = ref.read(libraryApiProvider);
        if (api == null) return;
        try {
          final id = await api.resumeTarget(session.id);
          if (!context.mounted) return;
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text(
                'Resume sequence saved — review the slew/center steps before running.',
              ),
            ),
          );
          openGeneratedSequence(context, ref, id);
        } on Exception catch (e) {
          if (!context.mounted) return;
          ScaffoldMessenger.of(
            context,
          ).showSnackBar(SnackBar(content: Text(friendlyError(context.l10n, e, action: context.l10n.actionResumeSequence))));
        }
    }
  }

  /// Asks first, with the number of files, then deletes exactly those. What is
  /// needed after a wait is read before it: the header may be gone by then.
  Future<void> _deleteAllFiles(BuildContext context, WidgetRef ref) async {
    final l = context.l10n;
    final notify = userNotifier(context);
    final deleter = ref.read(sessionDeleteProvider.notifier);

    final SessionFiles files;
    try {
      files = await deleter.files(session.id);
    } on Exception catch (e) {
      notify(
        friendlyError(l, e, action: l.actionLoadFrames),
        error: true,
        snackBarRed: false,
      );
      return;
    }
    final (:ids, :targets) = files;
    // The session's own name is only its most common target.
    final several = targets.length > 1;
    final name = several ? l.libraryThisSession : session.targetName;
    if (!context.mounted) return;
    if (ids.isEmpty) {
      // Deleted meanwhile, on another device.
      deleter.refreshLibrary();
      return;
    }
    final approved = await showAdaptiveAlert<bool>(
      context: context,
      builder: (context) => adaptiveAlertDialog(
        title: Text(l.libraryDeleteAllTitle(ids.length, name)),
        content: Text(
          [
            l.libraryDeleteAllStarted(_friendlyDate(context.l10n, session.sessionStartUtc)),
            if (several)
              l.libraryDeleteAllTargets(
                targets.where((t) => t.isNotEmpty).join(', '),
              ),
            l.libraryDeleteAllBody,
          ].join(' '),
        ),
        scrollable: true,
        actions: [
          adaptiveDialogAction(
            context,
            isDefault: true,
            onPressed: () => Navigator.of(context).pop(),
            child: Text(l.libraryDeleteAllCancel),
          ),
          adaptiveDialogAction(
            context,
            filled: true,
            isDestructive: true,
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(l.libraryDeleteAllConfirm(ids.length)),
          ),
        ],
      ),
    );
    if (approved != true) return;
    final (:deleted, :error) = await deleter.delete(session.id, ids);
    if (error == null) {
      notify(l.libraryDeleteAllDone(deleted, name));
    } else {
      notify(
        l.libraryDeleteAllStopped(deleted, ids.length, failureReason(l, error)),
        error: true,
        snackBarRed: false,
      );
    }
  }
}

/// Sideways: every frame of the session or its first row only. Nothing when
/// they fit in that row.
class _AllFrames extends ConsumerWidget {
  const _AllFrames({required this.sessionId, required this.across});

  final String sessionId;
  final int across;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final filter = ref.watch(libraryFilterProvider);
    final frames =
        ref.watch(sessionFramesProvider(sessionId)).value ??
        const <LibraryFrameItem>[];
    final count = frames.where(filter.matchesFrame).length;
    final open = ref.watch(_openSessionsProvider).contains(sessionId);
    if (count <= across) return const SizedBox.shrink();
    return TextButton(
      key: Key('library-all-$sessionId'),
      style: TextButton.styleFrom(
        minimumSize: const Size(44, 44),
        padding: const EdgeInsets.symmetric(horizontal: 10),
        foregroundColor: AraColors.linkText,
      ),
      onPressed: () =>
          ref.read(_openSessionsProvider.notifier).toggle(sessionId),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(open ? context.l10n.libraryFewer : context.l10n.libraryAll(count)),
          Icon(open ? Icons.expand_less : Icons.expand_more, size: 18),
        ],
      ),
    );
  }
}

/// #1311 — the polar alignment left after Align during this session, measured
/// from guiding ("PA ≥ 48″"); the tooltip carries every measurement, newest
/// first. Nothing while loading, on error, or when the session was unguided.
class _SessionPaResidualBadge extends ConsumerWidget {
  final String sessionId;
  const _SessionPaResidualBadge({required this.sessionId});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // A row whose figure is Dec pulses says nothing about the polar axis (#2524): no number for it.
    final rows = ref.watch(sessionPaResidualsProvider(sessionId)).asData?.value.where((r) => !r.backlash).toList();
    if (rows == null || rows.isEmpty) return const SizedBox.shrink();
    final latest = rows.first;
    final error = latest.paErrorMinArcmin!;
    final color = latest.reliable ? zoneColor(error) : AraColors.textSecondary;
    return Tooltip(
      message: rows.map((r) => paResidualDetail(context.l10n, r)).join('\n\n'),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 10),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.explore_outlined, size: 16, color: color),
            const SizedBox(width: 4),
            Text(
              'PA ≥ ${formatPoleOffset(error).$1}',
              style: Theme.of(context).textTheme.labelLarge?.copyWith(color: color),
            ),
          ],
        ),
      ),
    );
  }
}

/// §42.6 per-session fault badge — hidden while the session has no recorded
/// faults; otherwise an amber count that opens the session's fault timeline.
/// Lazily fetched per card (like the frame grid): the sessions endpoint
/// carries no fault count, so each visible card asks the §42.5 log directly.
class _SessionFaultsBadge extends ConsumerWidget {
  final String sessionId;
  final String targetName;
  const _SessionFaultsBadge({
    required this.sessionId,
    required this.targetName,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final faults = ref.watch(sessionFaultsProvider(sessionId));
    final rows = faults.asData?.value;
    // Loading/error/none all render nothing — the badge is an alert, not a
    // status field, and a fault-log hiccup must not clutter every card.
    if (rows == null || rows.isEmpty) return const SizedBox.shrink();
    final groups = groupFaultRows(rows);
    return TextButton.icon(
      onPressed: () => showAdaptiveAlert<void>(
        context: context,
        builder: (_) => adaptiveAlertDialog(
          title: Text('Faults — $targetName'),
          // A Column, not a ListView: the iOS alert measures its content's
          // height, which a lazy list cannot report. At most 50 rows.
          scrollable: true,
          content: SizedBox(
            width: 480,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (final group in groups) FaultGroupTile(group: group),
              ],
            ),
          ),
          actions: [
            adaptiveDialogAction(
              context,
              isDefault: true,
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('Close'),
            ),
          ],
        ),
      ),
      icon: const Icon(Icons.warning_amber_outlined, size: 16),
      style: TextButton.styleFrom(foregroundColor: AraColors.accentBusy),
      label: Text('${rows.length} fault${rows.length == 1 ? '' : 's'}'),
    );
  }
}

/// Lazily-loaded Photos-style thumbnail grid for one session. Rendered as a
/// sliver so off-screen tiles are never built — with hundreds of frames per
/// session, eagerly building every tile fires hundreds of concurrent
/// thumbnail fetches at the rig and none of them finish. In selection mode,
/// tap toggles selection; out of selection mode, tap opens the §40.5 frame
/// viewer. Long-press (or the hover circle) always enters selection mode.
class _SessionFramesGrid extends ConsumerWidget {
  final String sessionId;
  const _SessionFramesGrid({required this.sessionId});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final sideways = phonePageSideways(context);
    final padding = sideways
        ? EdgeInsets.zero
        : const EdgeInsets.symmetric(horizontal: 20);
    final frames = ref.watch(sessionFramesProvider(sessionId));
    final api = ref.watch(libraryApiProvider);
    return frames.when(
      loading: () => const SliverToBoxAdapter(
        child: SizedBox(
          height: 72,
          child: Center(
            child: SizedBox(
              width: 16,
              height: 16,
              child: AdaptiveProgressIndicator(strokeWidth: 2),
            ),
          ),
        ),
      ),
      error: (e, _) => SliverToBoxAdapter(
        child: Padding(
          padding: padding,
          child: Text(
            friendlyError(context.l10n, e, action: context.l10n.actionLoadFrames),
            style: Theme.of(
              context,
            ).textTheme.bodySmall?.copyWith(color: AraColors.textSecondary),
          ),
        ),
      ),
      data: (all) {
        if (all.isEmpty) {
          return SliverToBoxAdapter(
            child: Padding(
              padding: padding,
              child: Text(
                'No frames recorded for this session.',
                style: Theme.of(
                  context,
                ).textTheme.bodySmall?.copyWith(color: AraColors.textSecondary),
              ),
            ),
          );
        }
        final filter = ref.watch(libraryFilterProvider);
        final list = all.where(filter.matchesFrame).toList();
        if (list.isEmpty) {
          return SliverToBoxAdapter(
            child: Padding(
              padding: padding,
              child: Text(
                'No frames match the active filters.',
                style: Theme.of(
                  context,
                ).textTheme.bodySmall?.copyWith(color: AraColors.textSecondary),
              ),
            ),
          );
        }
        final selection = ref.watch(librarySelectionProvider);
        final inSelectionMode = selection.isNotEmpty;
        final backupConfigured = ref.watch(
          backupStreamProvider.select((s) => s.enabled),
        );
        Widget tile(LibraryFrameItem f) => FrameThumbnail(
          filter: f.filterName ?? f.frameType.toUpperCase(),
          hfr: f.hfr,
          rating: f.rating,
          imageUrl: api?.thumbnailUrl(f.id),
          selected: selection.contains(f.id),
          selectionMode: inSelectionMode,
          // §44 badge only when a backup stream is configured, and
          // "protected" only when mirrored to THIS desktop — sync is
          // per-target, another machine's mirror doesn't cover us.
          synced: frameSyncedForThisDesktop(
            f,
            backupConfigured: backupConfigured,
            hostname: Platform.localHostname,
          ),
          onTap: () {
            if (inSelectionMode) {
              ref.read(librarySelectionProvider.notifier).toggle(f.id);
            } else {
              Navigator.of(context).push(
                AraPageRoute<void>(
                  builder: (_) => LiveFrameViewerScreen(frame: f),
                ),
              );
            }
          },
          onLongPress: () {
            // Long-press is add-only — never deselects.
            if (!selection.contains(f.id)) {
              ref.read(librarySelectionProvider.notifier).toggle(f.id);
            }
          },
          captioned: !sideways,
        );
        final tiles = phonePageTiles(context);
        if (sideways) {
          final open = ref.watch(_openSessionsProvider).contains(sessionId);
          return SliverLayoutBuilder(
            builder: (context, room) {
              final across = _sidewaysAcross(context, room.crossAxisExtent);
              return SliverGrid.builder(
                gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: across,
                  mainAxisSpacing: 4,
                  crossAxisSpacing: 8,
                  mainAxisExtent:
                      80 * tiles +
                      MediaQuery.textScalerOf(context).scale(12) * 1.6,
                ),
                itemCount: open ? list.length : math.min(across, list.length),
                itemBuilder: (context, i) {
                  final f = list[i];
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      SizedBox(height: 80 * tiles, child: tile(f)),
                      ExcludeSemantics(
                        child: Text(
                          '${f.filterName ?? f.frameType.toUpperCase()} · '
                          '${simpleClockTime(f.capturedUtc.toLocal())}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: kSimpleCaption.copyWith(
                            color: AraColors.textPrimary,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ],
                  );
                },
              );
            },
          );
        }
        return SliverPadding(
          padding: padding,
          sliver: SliverGrid.builder(
            gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(
              maxCrossAxisExtent: 132 * tiles,
              mainAxisSpacing: 6,
              crossAxisSpacing: 6,
            ),
            itemCount: list.length,
            itemBuilder: (context, i) {
              final f = list[i];
              return tile(f);
            },
          ),
        );
      },
    );
  }
}
