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
import '../../widgets/sky_atlas/best_controls.dart';
import '../../widgets/sky_atlas/optimal_sub_calculator_dialog.dart';
import '../../widgets/sky_atlas/target_why.dart';
import 'phone_page.dart';
import 'phone_sheet.dart';
import 'simple_plan_panel.dart' show SimpleTargetPicture, simpleSelectionOf;
import 'simple_shell.dart' show SimpleSegments;

String _hhmm(DateTime t) {
  final l = t.toLocal();
  return '${l.hour.toString().padLeft(2, '0')}:${l.minute.toString().padLeft(2, '0')}';
}

/// Tonight's Best on a phone held upright: the targets as a list, Sort and
/// Filter as sheets from the bottom bar, and a card of its own for the target
/// tapped (DESIGN.md "Pages on a phone").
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
        null when target != null => _card(context, target),
        null => null,
      },
      child: SafeArea(
        bottom: false,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            PhonePageHeader(
              title: l10n.bestTitle,
              backKey: const Key('best-back'),
              onBack: widget.onBack,
              about: Semantics(
                button: true,
                label: '${l10n.bestSubtitle(updated)}. ${l10n.bestRefresh}',
                excludeSemantics: true,
                child: InkWell(
                  key: const Key('best-refresh'),
                  borderRadius: BorderRadius.circular(AraRadius.container),
                  onTap: () => ref.invalidate(tonightsBestProvider),
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(minHeight: 44),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      spacing: AraSpace.s4,
                      children: [
                        Text(updated, key: const Key('best-updated')),
                        const Icon(
                          Icons.refresh,
                          size: 18,
                          color: AraColors.textSecondary,
                        ),
                      ],
                    ),
                  ),
                ),
              ),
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

  /// How many filters are on; Up now is not one of the sheet's.
  static int _filtersOn(BestChoices c) => [
    c.types.isNotEmpty,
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
  String _words(BuildContext context, BestChoices c) {
    final l10n = context.l10n;
    return [
      l10n.bestSortedBy(_sortWords(context, c.sort).$1),
      for (final t in BestType.values)
        if (c.types.contains(t)) _typeWord(context, t),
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
    return PhonePageSheet(
      title: l10n.phoneFilter,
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
        children: [
          PhoneGroup(
            head: l10n.bestType,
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
          ),
          PhoneGroup(
            head: l10n.bestField,
            rows: [
              PhoneCell.choice(
                child: SimpleSegments<bool>(
                  keyPrefix: 'best-fits',
                  group: l10n.bestField,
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
                PhoneNote(
                  l10n.bestFieldUnknown,
                  key: const Key('best-field-unknown'),
                ),
            ],
          ),
          PhoneGroup(
            head: l10n.bestPeak,
            rows: [
              PhoneCell.choice(
                child: SimpleSegments<int>(
                  keyPrefix: 'best-peak',
                  group: l10n.bestPeak,
                  selected: choices.minPeakAltDeg,
                  onPick: n.setMinPeakAlt,
                  options: [
                    for (final d in kBestPeakAlts)
                      (
                        d,
                        d == 0 ? l10n.bestPeakAny : l10n.bestPeakDeg(d),
                        d == 0 ? 'any' : '$d',
                      ),
                  ],
                ),
              ),
            ],
          ),
          PhoneGroup(
            rows: [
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
            ],
          ),
          PhoneNote(l10n.bestKept),
        ],
      ),
    );
  }

  Widget _card(BuildContext context, BestRow row) {
    final l10n = context.l10n;
    final o = row.object;
    final running =
        ref.watch(sequenceRunStateProvider).value?.state?.isActive ?? false;
    final fit = _fitWord(context, o.framing);
    final start = o.windowStartUtc;
    final end = o.windowEndUtc;
    final transit = o.transitUtc;
    // A queued Target stays in the Queue once (ADR 0010 rule 2).
    final queue = FilledButton(
      key: Key('best-queue-${o.id}'),
      style: running ? PhoneFoot.main : PhoneFoot.quiet,
      onPressed: row.inQueue || !ref.watch(serverLinkUpProvider)
          ? null
          : () {
              _close();
              widget.onQueue(o);
            },
      child: Text(row.inQueue ? l10n.bestInQueue : l10n.bestAddToQueue),
    );
    return PhonePageSheet(
      title: objectTitle(o.id, o.aliases, o.name),
      onClose: _close,
      child: PhoneSheetBody(
        key: Key('best-card-${o.id}'),
        // While a plan runs a target can only join its queue.
        foot: running
            ? queue
            : PhoneFoot(
                children: [
                  queue,
                  FilledButton(
                    key: Key('best-image-${o.id}'),
                    style: PhoneFoot.main,
                    onPressed: () => widget.onImage(o),
                    child: Text(l10n.bestImage),
                  ),
                ],
              ),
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
/// name, which is the card's title.
class _Row extends StatelessWidget {
  const _Row({super.key, required this.row, this.card = false, this.onTap});

  final BestRow row;
  final bool card;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final o = row.object;
    final type = _PhoneBestPageState._typeWord(context, row.type);
    final fit = _fitWord(context, o.framing).$1;
    final start = o.windowStartUtc;
    final line = [if (!card) type, ?fit].join(' · ');
    final height = row.belowHorizon && start != null
        ? l10n.bestFrom(_hhmm(start))
        : row.belowHorizon
        ? l10n.bestNowBelow
        : l10n.planAltitudeUp(o.altitudeDeg.round());
    final marks = [
      if (row.inQueue) l10n.bestInQueue,
      if (row.collected) l10n.bestCollected,
    ];
    final large = MediaQuery.textScalerOf(context).scale(1) > 1.3;
    final right = Column(
      crossAxisAlignment: large
          ? CrossAxisAlignment.start
          : CrossAxisAlignment.end,
      children: [
        Text(
          height,
          key: Key('best-altitude-${o.id}'),
          style: kPhoneText.copyWith(fontWeight: FontWeight.w600),
        ),
        Text(l10n.bestHoursLeft(_h(o.hoursLeft)), style: kSimpleCaption),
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
    final content = Padding(
      padding: const EdgeInsets.fromLTRB(10, 8, 14, 8),
      child: Row(
        spacing: AraSpace.s12,
        children: [
          SimpleTargetPicture(
            sel: simpleSelectionOf(o),
            size: 60,
            id: card ? 'best-card' : 'best',
          ),
          Expanded(child: words),
          if (!large) right,
        ],
      ),
    );
    return onTap == null
        ? content
        : Semantics(
            button: true,
            child: InkWell(
              key: Key('best-row-${o.id}'),
              onTap: onTap,
              child: content,
            ),
          );
  }
}

/// Chips of one width, three across, or two where the words need the room.
class _Chips extends StatelessWidget {
  const _Chips({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final scale = MediaQuery.textScalerOf(context).scale(1);
      final across = scale > 1.6
          ? 1
          : box.maxWidth / scale < 300
          ? 2
          : 3;
      final width =
          ((box.maxWidth - AraSpace.s8 * (across - 1)) / across).floorToDouble();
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
