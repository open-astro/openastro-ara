import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/l10n.dart';
import '../../screens/simple/phone_sheet.dart' show PhoneLook;
import '../../screens/simple/simple_shell.dart' show SimpleSegments;
import '../../util/sky_tonight.dart' show CompassPoint;
import '../../util/tonight_sky_local.dart' show oneRowPerTarget;
import '../../state/sky_atlas/tonight_sky_state.dart';
import '../../state/sky_atlas/tonights_best_list_state.dart';
import '../../theme/ara_colors.dart';
import '../../theme/ara_metrics.dart';

/// A minute of the day as a clock time.
String bestMinute(int m) =>
    '${(m ~/ 60).toString().padLeft(2, '0')}:${(m % 60).toString().padLeft(2, '0')}';

/// The eight sides of the sky, clockwise from north, for either look to lay out.
/// Letters on the chip, the whole word for a screen reader.
List<BestChip> bestDirectionChips(
  AppLocalizations l10n,
  BestChoices choices,
  TonightsBestChoicesNotifier n,
) => [
  for (final d in CompassPoint.values)
    BestChip(
      key: Key('best-direction-${d.name}'),
      group: l10n.bestDirection,
      label: l10n.deviceCompass(d.name),
      spoken: l10n.compassWord(d.name),
      selected: choices.directions.contains(d),
      onTap: () => n.toggleDirection(d),
    ),
];

/// Sort and the filters of Tonight's Best, folded, in the full UI's Planning
/// panel. Simple Mode's page sets the same choices from its own sheets.
class BestControls extends ConsumerWidget {
  const BestControls({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final choices = ref.watch(tonightsBestShownChoicesProvider);
    final ranked = ref.watch(tonightsBestProvider).value;
    final knowsField = fieldKnown(ranked ?? const []);
    final l10n = context.l10n;
    final n = ref.read(tonightsBestChoicesProvider.notifier);
    final types = [
      (null, l10n.bestTypeAll, 'all'),
      (BestType.galaxy, l10n.bestTypeGalaxy, 'galaxy'),
      (BestType.nebula, l10n.bestTypeNebula, 'nebula'),
      (BestType.cluster, l10n.bestTypeCluster, 'cluster'),
      (BestType.planetary, l10n.bestTypePlanetary, 'planetary'),
      (BestType.other, l10n.bestTypeOther, 'other'),
    ];
    final directions = bestDirectionChips(l10n, choices, n);
    // Each group only as wide as its segments need (the full width when they
    // need more), so the Wrap can put groups side by side.
    Widget group(String label, Widget child) => Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      spacing: 2,
      children: [
        Text(label, style: kSimpleCaption),
        IntrinsicWidth(child: child),
      ],
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: AraSpace.s8,
      children: [
        Wrap(
          spacing: AraSpace.s12,
          runSpacing: AraSpace.s8,
          children: [
            group(
              l10n.bestSort,
              // Four are too many for one row of segments in the panel: chips
              // go over to a second row and keep their letters.
              Wrap(
                spacing: AraSpace.s8,
                runSpacing: AraSpace.s8,
                children: [
                  for (final (s, label, id) in [
                    (BestSort.score, l10n.bestSortScore, 'score'),
                    (BestSort.hoursLeft, l10n.bestSortHours, 'hours'),
                    (BestSort.transit, l10n.bestSortTransit, 'transit'),
                    (BestSort.altitudeNow, l10n.bestSortAltitude, 'altitude'),
                  ])
                    BestChip(
                      key: Key('best-sort-$id'),
                      group: l10n.bestSort,
                      label: label,
                      selected: choices.sort == s,
                      onTap: () => n.setSort(s),
                    ),
                ],
              ),
            ),
            group(
              l10n.bestShow,
              SimpleSegments<BestShow>(
                keyPrefix: 'best-show',
                expand: false,
                group: l10n.bestShow,
                selected: choices.show,
                onPick: n.setShow,
                options: [
                  (BestShow.allNight, l10n.bestShowAll, 'all'),
                  (BestShow.upNow, l10n.bestShowUp, 'up'),
                ],
              ),
            ),
            group(
              l10n.bestField,
              // A pair of named segments, never a bare Switch (DESIGN.md).
              // Locked when no row knows its framing.
              SimpleSegments<bool>(
                keyPrefix: 'best-fits',
                expand: false,
                group: l10n.bestField,
                selected: choices.fitsField && knowsField,
                onPick: knowsField ? n.setFitsField : null,
                options: [
                  (true, l10n.bestFitsOn, 'on'),
                  (false, l10n.bestFitsOff, 'off'),
                ],
              ),
            ),
          ],
        ),
        if (!knowsField)
          Text(
            l10n.bestFieldUnknown,
            key: const Key('best-field-unknown'),
            style: kSimpleCaption,
          ),
        group(
          l10n.bestPeak,
          SimpleSegments<int>(
            keyPrefix: 'best-peak',
            expand: false,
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
        group(
          l10n.bestHours,
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              spacing: AraSpace.s8,
              children: [
                BestChip(
                  key: const Key('best-window-any'),
                  label: l10n.bestHoursAny,
                  selected: choices.windowFromMin == null,
                  onTap: n.clearWindow,
                ),
                BestChip(
                  key: const Key('best-window-pick'),
                  label: choices.windowFromMin == null
                      ? l10n.bestHoursPick
                      : l10n.bestHoursRange(
                          bestMinute(choices.windowFromMin!),
                          bestMinute(choices.windowToMin!),
                        ),
                  selected: choices.windowFromMin != null,
                  onTap: () => pickBestWindow(context, choices, n),
                ),
              ],
            ),
          ),
        ),
        group(
          l10n.bestType,
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              spacing: AraSpace.s8,
              children: [
                for (final (t, label, id) in types)
                  BestChip(
                    key: Key('best-type-$id'),
                    label: label,
                    selected: t == null
                        ? choices.types.isEmpty
                        : choices.types.contains(t),
                    onTap: t == null ? n.clearTypes : () => n.toggleType(t),
                  ),
              ],
            ),
          ),
        ),
        group(
          l10n.bestDirection,
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: AraSpace.s8,
            children: [
              for (final half in [
                directions.sublist(0, 4),
                directions.sublist(4),
              ])
                Row(
                  mainAxisSize: MainAxisSize.min,
                  spacing: AraSpace.s8,
                  children: [
                    for (final chip in half) SizedBox(width: 60, child: chip),
                  ],
                ),
            ],
          ),
        ),
        Text(l10n.bestDirectionNote, style: kSimpleCaption),
        Text(l10n.bestKept, style: kSimpleCaption),
      ],
    );
  }
}

/// "12 of 30 Targets", counted after the cut of what never rises; null until
/// the list is ranked.
String? bestCount(BuildContext context, WidgetRef ref) {
  final shown = ref.watch(tonightsBestListProvider).value?.length;
  final ranked = ref.watch(tonightsBestProvider).value;
  final total = ranked == null
      ? null
      : oneRowPerTarget(ranked).where((o) => o.maxAltitudeDeg > 0).length;
  return shown == null || total == null
      ? null
      : context.l10n.bestCount(shown, total);
}

/// From, then To, in the system time picker; backing out of either keeps
/// the range as it was. Hours are the device's local day, as the rows show,
/// and read 24-hour like the chip and the rows.
Future<void> pickBestWindow(
  BuildContext context,
  BestChoices choices,
  TonightsBestChoicesNotifier n,
) async {
  final l10n = context.l10n;
  TimeOfDay of(int? m, int fallback) =>
      TimeOfDay(hour: (m ?? fallback) ~/ 60, minute: (m ?? fallback) % 60);
  Widget twentyFour(BuildContext context, Widget? child) => MediaQuery(
    data: MediaQuery.of(context).copyWith(alwaysUse24HourFormat: true),
    child: child!,
  );
  final from = await showTimePicker(
    context: context,
    initialTime: of(choices.windowFromMin, 21 * 60),
    helpText: l10n.bestHoursFromHelp,
    builder: twentyFour,
  );
  if (from == null || !context.mounted) return;
  final to = await showTimePicker(
    context: context,
    initialTime: of(choices.windowToMin, 60),
    helpText: l10n.bestHoursToHelp,
    builder: twentyFour,
  );
  if (to == null) return;
  n.setWindow(from.hour * 60 + from.minute, to.hour * 60 + to.minute);
}

/// One of a set of choices, solid blue when picked.
class BestChip extends StatelessWidget {
  const BestChip({
    super.key,
    required this.label,
    this.group,
    this.spoken,
    required this.selected,
    required this.onTap,
  });

  final String label;

  /// Read with it: what the row chooses, where it chooses one.
  final String? group;

  /// Read in place of [label], where that is only letters.
  final String? spoken;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    label: group,
    selected: selected,
    child: Material(
      color: selected ? AraColors.selectionBg : AraColors.tileFill,
      borderRadius: BorderRadius.circular(AraRadius.container),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(AraRadius.container),
        child: Container(
          constraints: const BoxConstraints(minHeight: 44, minWidth: 44),
          padding: EdgeInsets.symmetric(
            horizontal: PhoneLook.of(context) ? 6 : 14,
          ),
          child: Center(
            widthFactor: 1,
            heightFactor: 1,
            child: Text(
              label,
              semanticsLabel: spoken,
              textAlign: TextAlign.center,
              maxLines: PhoneLook.of(context) ? 2 : 1,
              style: kSimpleText.copyWith(
                color: selected
                    ? AraColors.selectionFg
                    : AraColors.textSecondary,
              ),
            ),
          ),
        ),
      ),
    ),
  );
}
