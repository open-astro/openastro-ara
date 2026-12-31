import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/l10n.dart';
import '../../state/guider/guide_graph_settings.dart';
import '../../state/equipment/live_reading.dart';
import '../../state/guider/guider_state.dart';
import '../../state/guider/live_guiding_state.dart';
import '../../theme/ara_colors.dart';
import '../../theme/ara_metrics.dart';
import '../../widgets/imaging/guiding_strip.dart';
import '../stats/guide_stats_screen.dart' show openGuideStats;
import 'companion_portrait_shell.dart' show simpleSideways;
import 'phone_sheet.dart';
import 'sideways_routine.dart';
import 'simple_shell.dart' show SimplePanel, SimpleSegments;

/// The bigger guiding graph is open over the image: a tap on the Guider strip
/// along the bottom, sideways on the guiding line, opens and closes it (session
/// only; closed to start).
class SimpleGuideGraphShown extends Notifier<bool> {
  @override
  bool build() => false;

  void set(bool shown) => state = shown;
  void toggle() => state = !state;
}

final simpleGuideGraphShownProvider =
    NotifierProvider<SimpleGuideGraphShown, bool>(SimpleGuideGraphShown.new);

/// Standard's guiding graph with its controls, in Simple Mode (ADR 0027): the
/// same graph, settings, Clear and Load log… as the Live tab's guiding strip
/// ([GuidingStrip]), from the same state. Of its figures RA Osc is left out.
/// Frames in view, height and units are segments here, not menus (DESIGN.md: no
/// popups). Upright the controls stack, each a row of its own.
class SimpleGuideGraphPanel extends ConsumerWidget {
  const SimpleGuideGraphPanel({super.key});

  /// The frames-in-view and height choices Simple offers: Standard's first
  /// three and its Auto, ±1″, ±2″ and ±4″.
  static const frames = [50, 100, 200];
  static const heights = <double?>[null, 1, 2, 4];

  static Widget _hug<T>(SimpleSegments<T> c) => RoutineSegments<T>(
    keyPrefix: c.keyPrefix,
    group: c.group,
    options: c.options,
    selected: c.selected,
    onPick: c.onPick,
  );

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    // Keeps the guider's 2 s status poll alive while the graph shows, as the
    // Live tab's strip does while it is open.
    ref.watch(liveGuidingRmsProvider);
    final settings = ref.watch(guideGraphSettingsProvider);
    final n = ref.read(guideGraphSettingsProvider.notifier);
    final model = watchGuideGraphModel(ref);
    final s = model.stats;
    final u = model.unitSuffix;
    final sideways = simpleSideways(context, ref);
    final head = Row(
      children: [
        Expanded(child: Text(l10n.shellGuiding, style: kSimpleHeading)),
        Text(
          l10n.shellGuidingRms(l10n.decimalSign(GuidingStrip.fmt(s.rmsTotal, u))),
          style: kSimpleText.copyWith(color: AraColors.textSecondary),
        ),
        const SizedBox(width: AraSpace.s12),
        // Named, and Dec dashed on the Simple strip: the lines are told apart
        // by more than colour (WCAG 1.4.1).
        Text(
          '— ${l10n.shellRa}',
          style: AraText.caption.copyWith(color: AraColors.accentInfo),
        ),
        const SizedBox(width: AraSpace.s8),
        Text(
          '— ${l10n.shellDec}',
          style: AraText.caption.copyWith(color: AraColors.errorText),
        ),
        IconButton(
          key: const Key('simple-guide-graph-close'),
          tooltip: l10n.rotateClose,
          icon: const Icon(Icons.close, size: 20),
          onPressed: () =>
              ref.read(simpleGuideGraphShownProvider.notifier).set(false),
        ),
      ],
    );
    final figures = [
      (l10n.guideGraphRmsRa, l10n.decimalSign(GuidingStrip.fmt(s.rmsRa, u))),
      (l10n.guideGraphRmsDec, l10n.decimalSign(GuidingStrip.fmt(s.rmsDec, u))),
      (l10n.guideGraphPeakRa, l10n.decimalSign(GuidingStrip.fmt(s.peakRa, u))),
      (l10n.guideGraphPeakDec, l10n.decimalSign(GuidingStrip.fmt(s.peakDec, u))),
    ];
    Widget figure((String, String) f) => Row(
      children: [
        Expanded(child: Text(f.$1, style: AraText.caption)),
        Text(
          f.$2,
          style: kSimpleText.copyWith(
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
      ],
    );
    final framesLine = Text(
      l10n.guideGraphFramesShown(s.samples, model.steps.length),
      style: AraText.caption,
    );
    final graph = SizedBox(
      key: const Key('simple-guide-graph'),
      height: 140,
      child: GuideGraphArea(model: model),
    );
    final inArcsec = model.inArcsec;
    final controls = <(String, Widget)>[
      (
        l10n.guideGraphShow,
        SimpleSegments<int>(
          keyPrefix: 'simple-guide-graph-frames',
          group: l10n.guideGraphShow,
          options: [for (final f in frames) (f, '$f', '$f')],
          selected: settings.xRange,
          onPick: n.setXRange,
        ),
      ),
      (
        l10n.guideGraphHeight,
        SimpleSegments<double?>(
          keyPrefix: 'simple-guide-graph-height',
          group: l10n.guideGraphHeight,
          options: [
            for (final h in heights)
              (
                h,
                h == null ? l10n.deviceAuto : '±${h.toStringAsFixed(0)}″',
                h == null ? 'auto' : h.toStringAsFixed(0),
              ),
          ],
          selected: settings.yHalfRange,
          onPick: n.setYHalfRange,
        ),
      ),
      (
        l10n.guideGraphUnits,
        SimpleSegments<bool>(
          keyPrefix: 'simple-guide-graph-units',
          group: l10n.guideGraphUnits,
          options: [
            (true, l10n.guideGraphArcsec, 'arcsec'),
            (false, l10n.guideGraphPixels, 'px'),
          ],
          selected: inArcsec,
          onPick: (arcsec) =>
              n.setUnit(arcsec ? GuideGraphUnit.arcsec : GuideGraphUnit.px),
        ),
      ),
      (
        l10n.guideGraphCorrections,
        SimpleSegments<bool>(
          keyPrefix: 'simple-guide-graph-corrections',
          group: l10n.guideGraphCorrections,
          options: [
            (true, l10n.deviceOn, 'on'),
            (false, l10n.deviceOff, 'off'),
          ],
          selected: settings.showCorrections,
          onPick: n.setShowCorrections,
        ),
      ),
    ];
    // The whole session, from the guider's log on the rig (#1874).
    final stats = OutlinedButton(
      key: const Key('simple-guide-graph-stats'),
      style: OutlinedButton.styleFrom(
        padding: const EdgeInsets.symmetric(horizontal: AraSpace.s8),
      ),
      onPressed: () => openGuideStats(context),
      child: Text(l10n.guideStatsTitle, textAlign: TextAlign.center),
    );
    final actions = [
      OutlinedButton(
        key: const Key('simple-guide-graph-clear'),
        onPressed: () => clearGuideGraph(ref),
        child: Text(l10n.guideGraphClear),
      ),
      if (guideLogLoadable)
        OutlinedButton(
          key: const Key('simple-guide-graph-load'),
          onPressed: () => loadGuideLog(context, ref),
          child: Text(l10n.guideGraphLoadLog),
        ),
    ];
    // Held sideways: the numbers and the graph as large as they get, with the
    // choices in rows beside them.
    if (sideways) {
      final top = 26 + MediaQuery.textScalerOf(context).scale(40);
      final half = model.yHalfRange;
      return PhoneSheet(
        title: l10n.shellGuiding,
        about: framesLine,
        columns: 2,
        closeKey: const Key('simple-guide-graph-close'),
        onClose: () =>
            ref.read(simpleGuideGraphShownProvider.notifier).set(false),
        child: RoutineBody(
          key: const Key('simple-guide-graph-panel'),
          children: (room) => [
            PhoneSplit(
              leftFlex: 11,
              rightFlex: 10,
              left: [
                PhoneGroup(
                  rows: [
                    RoutineNumbers([
                      (
                        l10n.decimalSign(GuidingStrip.fmt(s.rmsTotal, u)),
                        l10n.deviceRms,
                        null,
                      ),
                      (
                        l10n.decimalSign(GuidingStrip.fmt(s.rmsRa, u)),
                        l10n.guideAxisRa,
                        AraColors.accentInfo,
                      ),
                      (
                        l10n.decimalSign(GuidingStrip.fmt(s.rmsDec, u)),
                        l10n.guideAxisDec,
                        AraColors.errorText,
                      ),
                    ]),
                    RoutineGraph(
                      key: const Key('simple-guide-graph'),
                      height: math.max(room - top, 120),
                      left: l10n.guideGraphLines,
                      right:
                          '±${l10n.decimal(half, half == half.roundToDouble() ? 0 : 1)}$u',
                      empty: model.visible.isEmpty
                          ? GuidingStrip.readingLabel(
                              l10n,
                              ref.watchReading(guiderStatusProvider),
                            )
                          : null,
                      painter: GuideGraphPainter(
                        model,
                        compact: true,
                        labelStyle: AraText.caption,
                      ),
                    ),
                  ],
                ),
              ],
              right: [
                PhoneGroup(
                  rows: [
                    for (final (label, control) in controls)
                      PhoneRow(
                        label: label,
                        // No wider than its words, beside its label.
                        trailing: switch (control) {
                          final SimpleSegments<int> c => _hug(c),
                          final SimpleSegments<double?> c => _hug(c),
                          final SimpleSegments<bool> c => _hug(c),
                          _ => control,
                        },
                      ),
                  ],
                ),
                PhoneGroup(
                  rows: [
                    for (final (label, value) in figures.skip(2))
                      PhoneRow(label: label, value: value),
                  ],
                ),
                Row(
                  spacing: AraSpace.s8,
                  children: [
                    for (final a in [stats, ...actions]) Expanded(child: a),
                  ],
                ),
              ],
            ),
          ],
        ),
      );
    }
    return SimplePanel(
      padding: const EdgeInsets.all(AraSpace.s12),
      child: SingleChildScrollView(
        key: const Key('simple-guide-graph-panel'),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: AraSpace.s8,
          children: [
            head,
            graph,
            GridView.count(
              crossAxisCount: 2,
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              crossAxisSpacing: AraSpace.s12,
              childAspectRatio: 6,
              children: [for (final f in figures) figure(f)],
            ),
            framesLine,
            // Not with the others at the end, which a phone has to scroll to.
            stats,
            for (final (label, control) in controls) ...[
              Text(label, style: AraText.caption),
              control,
            ],
            Row(
              spacing: AraSpace.s8,
              children: [for (final a in actions) Expanded(child: a)],
            ),
          ],
        ),
      ),
    );
  }
}
