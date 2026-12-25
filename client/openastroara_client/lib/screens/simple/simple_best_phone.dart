import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/l10n.dart';
import '../../services/dso_catalog_service.dart' show objectTitle;
import '../../services/tonight_sky_api.dart';
import '../../state/sequencer/sequence_list_state.dart'
    show sequenceRunStateProvider;
import '../../state/sky_atlas/tonight_sky_state.dart';
import '../../state/sky_atlas/tonights_best_list_state.dart';
import '../../state/ws/ws_providers.dart' show serverLinkUpProvider;
import '../../theme/ara_colors.dart';
import '../../theme/ara_metrics.dart';
import '../../util/sky_tonight.dart' show CompassPoint;
import '../../widgets/sky_atlas/best_controls.dart';
import '../../widgets/sky_atlas/night_curve.dart';
import '../../widgets/sky_atlas/optimal_sub_calculator_dialog.dart';
import '../../widgets/sky_atlas/target_why.dart';
import 'phone_banner.dart';
import 'phone_page.dart';
import 'phone_sheet.dart';
import 'sideways_rows.dart' show SideRow, WholeWords;
import 'simple_plan_panel.dart' show SimpleTargetPicture, simpleSelectionOf;
import 'simple_shell.dart' show SimpleSegments;

String _hhmm(DateTime t) {
  final l = t.toLocal();
  return '${l.hour.toString().padLeft(2, '0')}:${l.minute.toString().padLeft(2, '0')}';
}

/// Tonight's Best on a phone: the targets as a list, Sort and Filter as sheets
/// from the bar, and a card of its own for the target tapped (DESIGN.md "Pages
/// on a phone"). Held sideways that card stands beside the list, on the first
/// target until another is tapped.
class PhoneBestPage extends ConsumerStatefulWidget {
  const PhoneBestPage({
    super.key,
    required this.empty,
    required this.controls,
    required this.note,
    required this.onBack,
    required this.onQueue,
    required this.onImage,
    required this.onShowSky,
  });

  /// In place of the rows: loading, no site, nothing that matches.
  final Widget? empty;

  /// Whether there is anything to sort and filter.
  final bool controls;

  /// Over the list: the rig is off.
  final Widget? note;
  final VoidCallback onBack;
  final ValueChanged<TonightSkyObject> onQueue;
  final ValueChanged<TonightSkyObject> onImage;
  final ValueChanged<TonightSkyObject> onShowSky;

  @override
  ConsumerState<PhoneBestPage> createState() => _PhoneBestPageState();
}

enum _Open { sort, filter }

class _PhoneBestPageState extends ConsumerState<PhoneBestPage> {
  _Open? _open;

  /// The target whose card is up, by its id.
  String? _target;

  /// Sideways: how high the picked target's card gets, of its width.
  static const double _highestPane = 1.4;

  /// Sideways: the target beside the list; null: the first.
  String? _picked;

  /// Sideways: why the target is on the list, under its facts.
  bool _why = false;

  void _toggle(_Open what) => setState(() {
    _target = null;
    _open = _open == what ? null : what;
  });

  void _close() => setState(() {
    _open = null;
    _target = null;
  });

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final choices = ref.watch(tonightsBestShownChoicesProvider);
    final n = ref.read(tonightsBestChoicesProvider.notifier);
    final rows = ref.watch(tonightsBestListProvider).value ?? const <BestRow>[];
    // The build instant, as the list's own clock: when it was ranked.
    ref.watch(tonightsBestProvider);
    final updated = _hhmm(ref.read(clockProvider)());
    final filters = _filtersOn(choices);
    final target = _target == null
        ? null
        : rows.where((r) => r.object.id == _target).firstOrNull;
    if (!widget.controls) _open = null;
    final sideways = phoneIsSideways(context);
    return PhonePageBody(
      tools: [
        if (widget.controls) ...[
          PhoneTool(
            key: const Key('best-sort'),
            icon: Icons.sort,
            label: l10n.bestSort,
            selected: _open == _Open.sort,
            onTap: () => _toggle(_Open.sort),
          ),
          PhoneTool(
            key: const Key('best-filter'),
            icon: Icons.filter_list,
            label: filters == 0
                ? l10n.phoneFilter
                : l10n.phoneFilterCount(filters),
            selected: _open == _Open.filter,
            lit: filters > 0,
            onTap: () => _toggle(_Open.filter),
          ),
        ],
        PhoneTool(
          key: const Key('best-sub-calculator'),
          icon: Icons.calculate_outlined,
          label: l10n.previewExposure,
          onTap: () => openSubCalculatorPage(context, ref),
        ),
      ],
      sheet: switch (_open) {
        _Open.sort => _sort(context, choices, n),
        _Open.filter => _filter(context, choices, n, rows.length),
        null when target != null && !sideways => _card(context, target),
        null => null,
      },
      child: SafeArea(
        bottom: false,
        child: sideways
            ? _sideways(context, choices, n, rows, updated)
            : Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            PhonePageHeader(
              title: l10n.bestTitle,
              backKey: const Key('best-back'),
              onBack: widget.onBack,
              about: _updated(context, updated),
            ),
            Expanded(
              child: RefreshIndicator(
                onRefresh: () async => ref.invalidate(tonightsBestProvider),
                child: ListView(
                  key: const Key('best-list'),
                  physics: const AlwaysScrollableScrollPhysics(),
                  padding: const EdgeInsets.fromLTRB(12, 4, 12, 12),
                  children: [
                    PhoneLines(
                      gap: AraSpace.s12,
                      children: [
                        ?widget.note,
                        if (widget.controls)
                          PhoneGroup(
                            rows: [
                              PhoneCell.choice(
                                child: SimpleSegments<BestShow>(
                                  keyPrefix: 'best-show',
                                  group: l10n.bestShow,
                                  selected: choices.show,
                                  onPick: n.setShow,
                                  options: [
                                    (BestShow.upNow, l10n.bestShowUp, 'up'),
                                    (BestShow.allNight, l10n.bestShowAll, 'all'),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ?widget.empty,
                        if (widget.empty == null)
                          PhoneGroup(
                            key: const Key('best-rows'),
                            head: _words(context, choices),
                            rows: [
                              for (final r in rows)
                                _Row(
                                  key: ValueKey(r.object.id),
                                  row: r,
                                  onTap: () =>
                                      setState(() => _target = r.object.id),
                                ),
                            ],
                          ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// When it was ranked; a tap ranks it again.
  Widget _updated(BuildContext context, String updated) => Semantics(
    button: true,
    label:
        '${context.l10n.bestSubtitle(updated)}. ${context.l10n.bestRefresh}',
    excludeSemantics: true,
    onTap: () => ref.invalidate(tonightsBestProvider),
    child: InkWell(
      key: const Key('best-refresh'),
      borderRadius: BorderRadius.circular(AraRadius.container),
      onTap: () => ref.invalidate(tonightsBestProvider),
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 44, minWidth: 44),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          mainAxisAlignment: MainAxisAlignment.end,
          spacing: AraSpace.s4,
          children: [
            // Smaller at large text, never cut: the title keeps its width.
            Flexible(
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(updated, key: const Key('best-updated')),
              ),
            ),
            const Icon(
              Icons.refresh,
              size: 18,
              color: AraColors.textSecondary,
            ),
          ],
        ),
      ),
    ),
  );

  /// The list on the left, the picked target on the right. Without a target
  /// (loading, no site, nothing that matches) what says so takes the page.
  Widget _sideways(
    BuildContext context,
    BestChoices choices,
    TonightsBestChoicesNotifier n,
    List<BestRow> rows,
    String updated,
  ) {
    final l10n = context.l10n;
    // Up now / All night moves into the list where the title needs the width.
    final large =
        MediaQuery.textScalerOf(context).scale(1) > 1.3 ||
        MediaQuery.sizeOf(context).width <
            MediaQuery.textScalerOf(context).scale(640);
    final wanted = _target ?? _picked;
    final picked =
        rows.where((r) => r.object.id == wanted).firstOrNull ??
        rows.firstOrNull;
    final show = !widget.controls
        ? null
        : _HeadChoice(
            selected: choices.show,
            onPick: n.setShow,
            options: [
              (BestShow.upNow, l10n.bestShowUp, 'up'),
              (BestShow.allNight, l10n.bestShowAll, 'all'),
            ],
          );
    final filters = _words(context, choices, sort: false);
    final list = RefreshIndicator(
      onRefresh: () async => ref.invalidate(tonightsBestProvider),
      child: ListView(
        key: const Key('best-list'),
        shrinkWrap: true,
        physics: const AlwaysScrollableScrollPhysics(),
        padding: EdgeInsets.zero,
        children: [
          PhoneLines(
            gap: AraSpace.s8,
            children: [
              ?widget.note,
              if (large) ?show,
              ?widget.empty,
              if (widget.empty == null)
                PhoneGroup(
                  key: const Key('best-rows'),
                  head: filters.isEmpty ? null : filters,
                  rows: [
                    for (final r in rows)
                      _Row(
                        key: ValueKey(r.object.id),
                        row: r,
                        picked: r == picked,
                        onTap: () => setState(() {
                          _target = null;
                          _picked = r.object.id;
                          _why = false;
                        }),
                      ),
                  ],
                ),
            ],
          ),
        ],
      ),
    );
    return PhoneLook(
      sideways: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          PhonePageHeader(
            title: l10n.bestTitle,
            backKey: const Key('best-back'),
            onBack: widget.onBack,
            // The bar's Sort says it too.
            note: large || !widget.controls
                ? null
                : l10n.bestSortedBy(_sortWords(context, choices.sort).$1),
            about: Row(
              mainAxisSize: MainAxisSize.min,
              spacing: AraSpace.s12,
              children: [
                _updated(context, updated),
                if (!large) ?show,
              ],
            ),
          ),
          Expanded(
            child: Padding(
              padding: EdgeInsets.only(bottom: phonePageFoot(context)),
              child: widget.empty != null || picked == null
                  ? list
                  : Row(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      spacing: 10,
                      children: [
                        Expanded(
                          flex: 11,
                          child: Align(
                            alignment: Alignment.topCenter,
                            // The rows scroll under the card's round corners.
                            child: ClipRRect(
                              borderRadius: BorderRadius.circular(
                                AraRadius.pill,
                              ),
                              child: list,
                            ),
                          ),
                        ),
                        Expanded(
                          flex: 10,
                          child: LayoutBuilder(
                            builder: (context, room) => Align(
                              alignment: Alignment.topCenter,
                              child: ConstrainedBox(
                                // A higher picture would be cut to a strip.
                                constraints: BoxConstraints(
                                  maxHeight:
                                      room.maxWidth *
                                      _highestPane *
                                      MediaQuery.textScalerOf(
                                        context,
                                      ).scale(1).clamp(1, 2),
                                ),
                                child: _pane(context, picked),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
            ),
          ),
        ],
      ),
    );
  }

  /// The picked target beside the list: what its card says, its buttons at the
  /// foot, always in view.
  Widget _pane(BuildContext context, BestRow row) {
    final l10n = context.l10n;
    final o = row.object;
    final fit = _fitWord(context, o.framing);
    final start = o.windowStartUtc;
    final end = o.windowEndUtc;
    final transit = o.transitUtc;
    final sky = PhoneRow(
      key: Key('best-sky-${o.id}'),
      label: l10n.bestShowSky,
      onTap: () => widget.onShowSky(o),
    );
    return Column(
      key: Key('best-card-${o.id}'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 10,
      children: [
        Expanded(
          child: LayoutBuilder(
            builder: (context, room) => SingleChildScrollView(
              key: ValueKey('best-pane-${o.id}'),
              child: PhoneFill(
                height: room.maxHeight,
                least: 90,
                children: [
                  PhoneBanner(
                    id: 'best-banner',
                    sel: simpleSelectionOf(o),
                    title: objectTitle(o.id, o.aliases, o.name),
                    line: TextSpan(
                      children: [
                        if (fit.$1 != null)
                          TextSpan(
                            text: fit.$1,
                            style: fit.$2
                                ? const TextStyle(
                                    color: AraColors.accentWarning,
                                  )
                                : null,
                          ),
                        if (start != null && end != null)
                          TextSpan(
                            text:
                                '${fit.$1 == null ? '' : ' · '}'
                                '${l10n.bestWindow('${_hhmm(start)}–${_hhmm(end)}')}',
                          ),
                      ],
                    ),
                  ),
                  PhoneGroup(
                    rows: [
                      PhoneStats(
                        stats: [
                          PhoneStat(
                            l10n.bestHoursShort(_h(o.hoursLeft)),
                            l10n.bestFactLeft,
                          ),
                          if (transit != null)
                            PhoneStat(_hhmm(transit), l10n.bestFactHighest),
                          PhoneStat(
                            '${o.maxAltitudeDeg.round()}°',
                            l10n.bestFactPeak,
                          ),
                        ],
                      ),
                      if (row.moonSeparationDeg case final sep?)
                        PhoneNote(
                          l10n.bestMoon(sep.round()),
                          color: AraColors.accentWarning,
                        ),
                      if (TargetWhy.has(o))
                        Row(
                          children: [
                            Expanded(child: sky),
                            const SizedBox(
                              height: 28,
                              child: VerticalDivider(
                                width: 1,
                                color: AraColors.border,
                              ),
                            ),
                            TextButton(
                              key: Key('best-why-${o.id}'),
                              style: TextButton.styleFrom(
                                minimumSize: const Size(52, 44),
                                padding: const EdgeInsets.symmetric(
                                  horizontal: AraSpace.s8,
                                ),
                                foregroundColor: AraColors.linkText,
                              ),
                              onPressed: () => setState(() => _why = !_why),
                              child: Text(
                                _why ? l10n.bestWhyHide : l10n.bestWhy,
                              ),
                            ),
                          ],
                        )
                      else
                        sky,
                      if (_why && TargetWhy.has(o))
                        PhoneCell(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 10,
                          ),
                          child: TargetWhy(object: o, style: kSimpleUnit),
                        ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
        _foot(context, row),
      ],
    );
  }

  /// Add to Queue and Image this. While a plan runs a target can only join its
  /// queue.
  Widget _foot(BuildContext context, BestRow row) {
    final l10n = context.l10n;
    final o = row.object;
    final running =
        ref.watch(sequenceRunStateProvider).value?.state?.isActive ?? false;
    // A sideways page has less height to give.
    ButtonStyle low(ButtonStyle style) => phoneIsSideways(context)
        ? style.copyWith(
            minimumSize: const WidgetStatePropertyAll(Size(44, 46)),
            padding: const WidgetStatePropertyAll(
              EdgeInsets.symmetric(horizontal: AraSpace.s12),
            ),
          )
        : style;
    // A queued Target stays in the Queue once (ADR 0010 rule 2).
    final queue = FilledButton(
      key: Key('best-queue-${o.id}'),
      style: low(running ? PhoneFoot.main : PhoneFoot.quiet),
      onPressed: row.inQueue || !ref.watch(serverLinkUpProvider)
          ? null
          : () {
              _close();
              widget.onQueue(o);
            },
      child: Text(row.inQueue ? l10n.bestInQueue : l10n.bestAddToQueue),
    );
    return running
        ? queue
        : PhoneFoot(
            children: [
              queue,
              FilledButton(
                key: Key('best-image-${o.id}'),
                style: low(PhoneFoot.main),
                onPressed: () => widget.onImage(o),
                child: phoneIsSideways(context)
                    ? WholeWords(child: Text(l10n.bestImage))
                    : Text(l10n.bestImage),
              ),
            ],
          );
  }

  /// How many filters are on; Up now is not one of the sheet's.
  static int _filtersOn(BestChoices c) => [
    c.types.isNotEmpty,
    c.directions.isNotEmpty,
    c.fitsField,
    c.minPeakAltDeg != 0,
    c.windowFromMin != null,
  ].where((on) => on).length;

  static (String, String) _sortWords(BuildContext context, BestSort s) {
    final l10n = context.l10n;
    return switch (s) {
      BestSort.score => (l10n.bestSortScore, l10n.bestSortScoreHint),
      BestSort.hoursLeft => (l10n.bestSortHours, l10n.bestSortHoursHint),
      BestSort.transit => (l10n.bestSortTransit, l10n.bestSortTransitHint),
      BestSort.altitudeNow => (l10n.bestSortAltitude, l10n.bestSortAltitudeHint),
    };
  }

  static String _typeWord(BuildContext context, BestType? type) {
    final l10n = context.l10n;
    return switch (type) {
      null => l10n.bestTypeAll,
      BestType.galaxy => l10n.bestTypeGalaxy,
      BestType.nebula => l10n.bestTypeNebula,
      BestType.cluster => l10n.bestTypeCluster,
      BestType.planetary => l10n.bestTypePlanetary,
      BestType.other => l10n.bestTypeOther,
    };
  }

  static String _hours(BuildContext context, BestChoices c) =>
      c.windowFromMin == null
      ? context.l10n.bestHoursAny
      : context.l10n.bestHoursRange(
          bestMinute(c.windowFromMin!),
          bestMinute(c.windowToMin!),
        );

  /// Over the list: how it is sorted, then what filters it.
  String _words(BuildContext context, BestChoices c, {bool sort = true}) {
    final l10n = context.l10n;
    return [
      if (sort) l10n.bestSortedBy(_sortWords(context, c.sort).$1),
      for (final t in BestType.values)
        if (c.types.contains(t)) _typeWord(context, t),
      if (c.directions.isNotEmpty)
        [
          for (final d in CompassPoint.values)
            if (c.directions.contains(d)) l10n.deviceCompass(d.name),
        ].join(', '),
      if (c.fitsField) l10n.bestFitsOn,
      if (c.minPeakAltDeg != 0) l10n.bestAbove(c.minPeakAltDeg),
      if (c.windowFromMin != null) _hours(context, c),
    ].join(' · ');
  }

  Widget _sort(
    BuildContext context,
    BestChoices choices,
    TonightsBestChoicesNotifier n,
  ) => PhonePageSheet(
    title: context.l10n.bestSort,
    onClose: _close,
    child: PhoneSheetBody(
      children: [
        PhonePick(
          options: [
            for (final (s, id) in const [
              (BestSort.score, 'score'),
              (BestSort.hoursLeft, 'hours'),
              (BestSort.transit, 'transit'),
              (BestSort.altitudeNow, 'altitude'),
            ])
              (
                Key('best-sort-$id'),
                _sortWords(context, s).$1,
                _sortWords(context, s).$2,
                choices.sort == s,
                () {
                  n.setSort(s);
                  _close();
                },
              ),
          ],
        ),
      ],
    ),
  );

  Widget _filter(
    BuildContext context,
    BestChoices choices,
    TonightsBestChoicesNotifier n,
    int shown,
  ) {
    final l10n = context.l10n;
    final knowsField = fieldKnown(
      ref.watch(tonightsBestProvider).value ?? const [],
    );
    final sideways = phoneIsSideways(context);
    final types = PhoneGroup(
      // Sideways the chips say it, and the height is short.
      head: sideways ? null : l10n.bestType,
      rows: [
        PhoneCell(
          padding: const EdgeInsets.all(AraSpace.s8),
          child: _Chips(
            children: [
              for (final t in <BestType?>[null, ...BestType.values])
                BestChip(
                  key: Key('best-type-${t?.name ?? 'all'}'),
                  label: _typeWord(context, t),
                  selected: t == null
                      ? choices.types.isEmpty
                      : choices.types.contains(t),
                  onTap: t == null ? n.clearTypes : () => n.toggleType(t),
                ),
            ],
          ),
        ),
      ],
    );
    final direction = PhoneGroup(
      head: sideways ? null : l10n.bestDirection,
      rows: [
        PhoneCell(
          padding: const EdgeInsets.all(AraSpace.s8),
          child: _Chips(
            letters: true,
            children: bestDirectionChips(l10n, choices, n),
          ),
        ),
        PhoneNote(l10n.bestDirectionNote),
      ],
    );
    final field = <Widget>[
      PhoneCell.choice(
        child: SimpleSegments<bool>(
          keyPrefix: 'best-fits',
          group: l10n.bestField,
          shrinkToFit: sideways,
          selected: choices.fitsField && knowsField,
          // Locked when no row knows its framing.
          onPick: knowsField ? n.setFitsField : null,
          options: [
            (false, l10n.bestFitsOff, 'off'),
            (true, l10n.bestFitsOn, 'on'),
          ],
        ),
      ),
      if (!knowsField)
        PhoneNote(l10n.bestFieldUnknown, key: const Key('best-field-unknown')),
    ];
    SimpleSegments<int> peak({required bool expand}) => SimpleSegments<int>(
      keyPrefix: 'best-peak',
      group: l10n.bestPeak,
      selected: choices.minPeakAltDeg,
      onPick: n.setMinPeakAlt,
      expand: expand,
      shrinkToFit: sideways,
      options: [
        for (final d in kBestPeakAlts)
          (
            d,
            d == 0 ? l10n.bestPeakAny : l10n.bestPeakDeg(d),
            d == 0 ? 'any' : '$d',
          ),
      ],
    );
    final hours = <Widget>[
      PhoneRow(
        key: const Key('best-window-pick'),
        label: l10n.bestHours,
        value: _hours(context, choices),
        onTap: () => pickBestWindow(context, choices, n),
      ),
      if (choices.windowFromMin != null)
        PhoneRow(
          key: const Key('best-window-any'),
          label: l10n.bestHoursAny,
          chevron: false,
          onTap: n.clearWindow,
        ),
    ];
    return PhonePageSheet(
      title: l10n.phoneFilter,
      columns: 2,
      width: 560,
      onClose: _close,
      child: PhoneSheetBody(
        foot: PhoneFoot(
          children: [
            FilledButton(
              key: const Key('best-filter-clear'),
              style: PhoneFoot.quiet,
              onPressed: _filtersOn(choices) == 0
                  ? null
                  : () {
                      // Up now stays: it is not one of this sheet's.
                      final show = choices.show;
                      n.clearFilters();
                      if (show != null) n.setShow(show);
                    },
              child: Text(l10n.bestClearFilters),
            ),
            FilledButton(
              key: const Key('best-filter-done'),
              style: PhoneFoot.main,
              onPressed: _close,
              child: Text(l10n.bestShowTargets(shown)),
            ),
          ],
        ),
        children: sideways
            ? [
                PhoneLines(
                  gap: AraSpace.s8,
                  children: [
                    PhoneSplit(
                      leftFlex: 10,
                      rightFlex: 11,
                      left: [types],
                      right: [
                        PhoneGroup(
                          rows: [
                            ...field,
                            PhoneCell(
                              padding: const EdgeInsets.fromLTRB(14, 0, 3, 0),
                              child: SideRow(
                                label: l10n.bestAboveShort,
                                control: peak(expand: false),
                              ),
                            ),
                            ...hours,
                          ],
                        ),
                      ],
                    ),
                    // Under both columns: the eight in one row.
                    direction,
                    PhoneNote(l10n.bestKept),
                  ],
                ),
              ]
            : [
                types,
                direction,
                PhoneGroup(head: l10n.bestField, rows: field),
                PhoneGroup(
                  head: l10n.bestPeak,
                  rows: [PhoneCell.choice(child: peak(expand: true))],
                ),
                PhoneGroup(rows: hours),
                PhoneNote(l10n.bestKept),
              ],
      ),
    );
  }

  Widget _card(BuildContext context, BestRow row) {
    final l10n = context.l10n;
    final o = row.object;
    final fit = _fitWord(context, o.framing);
    final start = o.windowStartUtc;
    final end = o.windowEndUtc;
    final transit = o.transitUtc;
    return PhonePageSheet(
      title: objectTitle(o.id, o.aliases, o.name),
      onClose: _close,
      child: PhoneSheetBody(
        key: Key('best-card-${o.id}'),
        foot: _foot(context, row),
        children: [
          PhoneGroup(
            rows: [
              _Row(row: row, card: true),
              PhoneFacts(
                facts: [
                  (l10n.bestHoursShort(_h(o.hoursLeft)), l10n.bestFactLeft),
                  if (transit != null)
                    (_hhmm(transit), l10n.bestFactHighest),
                  ('${o.maxAltitudeDeg.round()}°', l10n.bestFactPeak),
                ],
              ),
              if (start != null && end != null)
                PhoneRow(
                  label: l10n.bestFactWindow,
                  value: '${_hhmm(start)}–${_hhmm(end)}',
                ),
              if (fit.$2 && fit.$1 != null)
                PhoneNote(fit.$1!, color: AraColors.accentWarning),
              if (row.moonSeparationDeg case final sep?)
                PhoneNote(
                  l10n.bestMoon(sep.round()),
                  color: AraColors.accentWarning,
                ),
              if (row.collected) PhoneNote(l10n.bestCollected),
            ],
          ),
          if (TargetWhy.has(o))
            PhoneGroup(
              head: l10n.bestWhyHead,
              rows: [
                PhoneCell(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 10,
                  ),
                  child: TargetWhy(object: o, style: kSimpleUnit),
                ),
              ],
            ),
          PhoneGroup(
            rows: [
              PhoneRow(
                key: Key('best-sky-${o.id}'),
                label: l10n.bestShowSky,
                onTap: () => widget.onShowSky(o),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// "5", "4.5": the hours left, to the half.
String _h(double hours) {
  final half = (hours * 2).round() / 2;
  return half == half.roundToDouble()
      ? half.toStringAsFixed(0)
      : half.toStringAsFixed(1);
}

/// How the target sits in the frame, and whether that needs a word of warning.
(String?, bool) _fitWord(BuildContext context, TonightFraming framing) {
  final l10n = context.l10n;
  return switch (framing) {
    TonightFraming.tooSmall => (l10n.bestFitTooSmall, true),
    TonightFraming.goodFit || TonightFraming.good => (l10n.bestFitFills, false),
    TonightFraming.tooBig => (l10n.bestFitMosaic, true),
    TonightFraming.unknown => (null, false),
  };
}

/// A target: its picture, its name, what it is and how it fits, and how high
/// it stands and how long it stays. In the target's own [card] without the
/// name, which is the card's title. Sideways it is low, and [picked] when it is
/// the one beside the list.
class _Row extends ConsumerWidget {
  const _Row({
    super.key,
    required this.row,
    this.card = false,
    this.picked = false,
    this.onTap,
  });

  final BestRow row;
  final bool card;
  final bool picked;
  final VoidCallback? onTap;

  /// The most that how high it stands takes from the name, at 1x text: "Now:
  /// below the horizon" goes over two lines.
  static const double _highWidth = 110;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final o = row.object;
    final type = _PhoneBestPageState._typeWord(context, row.type);
    final fit = _fitWord(context, o.framing).$1;
    final start = o.windowStartUtc;
    final line = [if (!card) type, ?fit].join(' · ');
    // Only one still to come: a window behind it says nothing about now.
    final comes =
        windowStateFor(o, ref.watch(clockProvider)().toUtc()) ==
        TonightWindowState.upcoming;
    final height = row.belowHorizon && comes
        ? l10n.bestFrom(_hhmm(start!))
        : row.belowHorizon
        ? l10n.bestNowBelow
        : l10n.planAltitudeUp(o.altitudeDeg.round());
    final marks = [
      if (row.inQueue) l10n.bestInQueue,
      if (row.collected) l10n.bestCollected,
    ];
    final large = MediaQuery.textScalerOf(context).scale(1) > 1.3;
    final night = row.night;
    final right = Column(
      crossAxisAlignment: large
          ? CrossAxisAlignment.start
          : CrossAxisAlignment.end,
      children: [
        Text(
          height,
          key: Key('best-altitude-${o.id}'),
          textAlign: large ? null : TextAlign.end,
          style: kPhoneText.copyWith(fontWeight: FontWeight.w600),
        ),
        Text(l10n.bestHoursLeft(_h(o.hoursLeft)), style: kSimpleCaption),
        if (night != null)
          Padding(
            padding: const EdgeInsets.only(top: AraSpace.s4),
            child: NightCurve(
              key: Key('best-curve-${o.id}'),
              track: night,
              nowUtc: ref.watch(clockProvider)().toUtc(),
              // Under the name at large text, where it has the whole width.
              width: large ? double.infinity : 84,
            ),
          ),
      ],
    );
    final words = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          card ? type : objectTitle(o.id, o.aliases, o.name),
          style: kPhoneText.copyWith(fontWeight: FontWeight.w600),
        ),
        if (line.isNotEmpty) Text(line, style: kSimpleUnit),
        if (marks.isNotEmpty)
          Text(
            marks.join(' · '),
            style: kSimpleCaption.copyWith(color: AraColors.linkText),
          ),
        if (large) right,
      ],
    );
    final sideways = phoneIsSideways(context);
    final content = Padding(
      padding: sideways
          ? const EdgeInsets.fromLTRB(7, 7, 12, 7)
          : const EdgeInsets.fromLTRB(10, 8, 14, 8),
      child: Row(
        spacing: AraSpace.s12,
        children: [
          SimpleTargetPicture(
            sel: simpleSelectionOf(o),
            size: sideways ? 46 : 60,
            id: card ? 'best-card' : 'best',
          ),
          Expanded(child: words),
          if (!large)
            ConstrainedBox(
              constraints: BoxConstraints(
                maxWidth: MediaQuery.textScalerOf(context).scale(_highWidth),
              ),
              child: right,
            ),
        ],
      ),
    );
    return onTap == null
        ? content
        : Semantics(
            button: true,
            selected: sideways ? picked : null,
            child: InkWell(
              key: Key('best-row-${o.id}'),
              onTap: onTap,
              child: picked
                  ? ColoredBox(color: AraColors.selectionTint, child: content)
                  : content,
            ),
          );
  }
}

/// Up now or All night in the sideways header: drawn lower than the 44 px that
/// a finger gets.
class _HeadChoice extends StatelessWidget {
  const _HeadChoice({
    required this.options,
    required this.selected,
    required this.onPick,
  });

  final List<(BestShow, String, String)> options;
  final BestShow? selected;
  final ValueChanged<BestShow> onPick;

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      for (final (i, (value, label, id)) in options.indexed)
        Flexible(
          child: Semantics(
            button: true,
            label: context.l10n.bestShow,
            selected: value == selected,
            child: GestureDetector(
              key: Key('best-show-$id'),
              behavior: HitTestBehavior.opaque,
              onTap: value == selected ? null : () => onPick(value),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 5),
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: AraColors.bgPanel,
                    borderRadius: BorderRadius.horizontal(
                      left: i == 0
                          ? const Radius.circular(AraRadius.container)
                          : Radius.zero,
                      right: i == options.length - 1
                          ? const Radius.circular(AraRadius.container)
                          : Radius.zero,
                    ),
                  ),
                  child: Container(
                    constraints: const BoxConstraints(
                      minHeight: 34,
                      minWidth: 44,
                    ),
                    padding: const EdgeInsets.symmetric(horizontal: 14),
                    decoration: value == selected
                        ? BoxDecoration(
                            color: AraColors.selectionBg,
                            borderRadius: BorderRadius.circular(
                              AraRadius.container,
                            ),
                          )
                        : null,
                    child: Center(
                      widthFactor: 1,
                      heightFactor: 1,
                      child: Text(
                        label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: kSimpleText.copyWith(
                          color: value == selected
                              ? AraColors.selectionFg
                              : AraColors.textSecondary,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
    ],
  );
}

/// Chips of one width, three across, or two where the words need the room. Of
/// [letters] (N to NW) as many as fit of eight, four and two.
class _Chips extends StatelessWidget {
  const _Chips({this.letters = false, required this.children});

  final bool letters;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final scale = MediaQuery.textScalerOf(context).scale(1);
      double wide(int across) =>
          ((box.maxWidth - AraSpace.s8 * (across - 1)) / across).floorToDouble();
      final across = letters
          ? [8, 4].firstWhere(
              (n) => wide(n) >= math.max(44, 34 * scale),
              orElse: () => 2,
            )
          : scale > 1.6
          ? 1
          : box.maxWidth / scale < 300
          ? 2
          : 3;
      final width = wide(across);
      return Wrap(
        spacing: AraSpace.s8,
        runSpacing: AraSpace.s8,
        children: [
          for (final c in children) SizedBox(width: width, child: c),
        ],
      );
    },
  );
}
