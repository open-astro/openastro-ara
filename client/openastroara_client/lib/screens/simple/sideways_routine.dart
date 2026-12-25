import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../l10n/l10n.dart';
import '../../models/autofocus_run.dart';
import '../../theme/ara_colors.dart';
import '../../theme/ara_metrics.dart';
import 'companion_portrait_shell.dart'
    show kSidewaysBodyHeight, kSidewaysBodyLeast;
import 'phone_sheet.dart';
import 'simple_shell.dart' show SimpleSegments;

// What Focus, Polar align and the Guider share sideways: a body as high as a
// phone's room, with its main button in view, and two graphs that
// read at that height.

/// A routine's body in a sideways [PhoneSheet]: [children] scroll over a foot
/// that stays in view, [quiet] buttons first, then [words], then the [main]
/// one. It takes all of a phone's height, so the panel holds still while a
/// routine goes from step to step; in a tall window it is as high as its groups,
/// at least [kSidewaysBodyLeast].
class RoutineBody extends StatefulWidget {
  const RoutineBody({
    super.key,
    required this.children,
    this.fromTop = false,
    this.quiet = const [],
    this.words,
    this.main,
  });

  /// The groups, for the height they have without scrolling. A lone one puts
  /// its parts side by side itself ([PhoneSplit]).
  final List<Widget> Function(double room) children;
  final List<Widget> quiet;
  final Widget? words;
  final Widget? main;

  /// The first group needs an eye now: the list goes to its top when this
  /// turns true, and keeps its place otherwise.
  final bool fromTop;

  /// The foot's blue button, and the grey ones.
  static final mainStyle = PhoneFoot.main.copyWith(minimumSize: _least);
  static final quietStyle = PhoneFoot.quiet.copyWith(
    minimumSize: _least,
    padding: const WidgetStatePropertyAll(EdgeInsets.symmetric(horizontal: 14)),
  );
  static const _least = WidgetStatePropertyAll(Size(44, 44));

  @override
  State<RoutineBody> createState() => _RoutineBodyState();
}

class _RoutineBodyState extends State<RoutineBody> {
  final _scroll = ScrollController();

  @override
  void didUpdateWidget(RoutineBody old) {
    super.didUpdateWidget(old);
    if (widget.fromTop && !old.fromTop && _scroll.hasClients) _scroll.jumpTo(0);
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final RoutineBody(:children, :quiet, :words, :main) = widget;
    const gap = AraSpace.s8;
    // At large text one button is all the foot has the height for: the others
    // end the list.
    final large = MediaQuery.textScalerOf(context).scale(1) > 1.3;
    final kept = main ?? quiet.firstOrNull;
    final foot = large
        ? kept
        : kept == null && words == null
        ? null
        : _row(wide: PhoneLook.columnsOf(context) > 1 || main == null);
    final later = [
      if (large) ...[
        ?words,
        for (final b in quiet)
          if (b != kept) b,
      ],
    ];
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Flexible(
          child: LayoutBuilder(
            builder: (context, box) {
              final end = foot == null ? gap : 0.0;
              final room = math.min(box.maxHeight, kSidewaysBodyHeight);
              final all = [...children(room - end), ...later];
              final columns = all.length > 1 ? PhoneLook.columnsOf(context) : 1;
              return ConstrainedBox(
                constraints: BoxConstraints(
                  minHeight: math.min(
                    room,
                    // With no buttons it has their height too.
                    kSidewaysBodyLeast + (foot == null ? 60 : 0),
                  ),
                ),
                child: SingleChildScrollView(
                  controller: _scroll,
                  padding: EdgeInsets.fromLTRB(gap, 0, gap, end),
                  child: columns > 1
                      ? PhoneColumns(columns: columns, children: all)
                      : PhoneLines(gap: gap, children: all),
                ),
              );
            },
          ),
        ),
        if (foot != null)
          Padding(padding: const EdgeInsets.all(gap), child: foot),
      ],
    );
  }

  /// In a narrow panel the main button takes what the others leave; in a wide
  /// one it is at the right, under the thumb.
  Widget _row({required bool wide}) => Row(
    spacing: AraSpace.s8,
    children: [
      ...widget.quiet,
      if (widget.words != null || wide)
        Expanded(child: widget.words ?? const SizedBox()),
      if (widget.main case final button?) wide ? button : Expanded(child: button),
    ],
  );
}

/// A choice in its label's row, no wider than its words.
class RoutineSegments<T> extends StatelessWidget {
  const RoutineSegments({
    super.key,
    this.keyPrefix,
    this.group,
    required this.options,
    required this.selected,
    required this.onPick,
  });

  final String? keyPrefix;
  final String? group;

  /// (value, label, id), as [SimpleSegments.options].
  final List<(T, String, String)> options;
  final T? selected;
  final ValueChanged<T>? onPick;

  @override
  Widget build(BuildContext context) => IntrinsicWidth(
    child: SimpleSegments<T>(
      keyPrefix: keyPrefix,
      group: group,
      expand: false,
      shrinkToFit: true,
      // Three or more leave less room for each.
      padding: EdgeInsets.symmetric(horizontal: options.length > 2 ? 8 : 14),
      options: options,
      selected: selected,
      onPick: onPick,
    ),
  );
}

/// The numbers a routine is watched by, side by side: (value, what it is, its
/// colour). Large enough to read from beside the mount.
class RoutineNumbers extends StatelessWidget {
  const RoutineNumbers(this.numbers, {super.key, this.size = 22});

  final double size;

  final List<(String, String, Color?)> numbers;

  @override
  Widget build(BuildContext context) => IntrinsicHeight(
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final (i, (value, label, color)) in numbers.indexed) ...[
          if (i > 0) const VerticalDivider(width: 1, color: AraColors.border),
          Expanded(
            child: MergeSemantics(
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: AraSpace.s12,
                  vertical: AraSpace.s8,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: Alignment.centerLeft,
                      child: Text(
                        value,
                        maxLines: 1,
                        style: kPhoneText.copyWith(
                          fontSize: size,
                          fontWeight: FontWeight.w700,
                          color: color,
                        ),
                      ),
                    ),
                    // Its longest word may not break in a small phone's column.
                    FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: Alignment.centerLeft,
                      child: Text(label, style: kSimpleCaption),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ],
    ),
  );
}

/// A graph on a card, [height] high, with a [caption] over it and a word in
/// each corner under it.
class RoutineGraph extends StatelessWidget {
  const RoutineGraph({
    super.key,
    required this.height,
    this.caption,
    this.left,
    this.right,
    this.empty,
    this.painter,
  });

  final double height;
  final Widget? caption;
  final String? left;
  final String? right;

  /// Said in place of the graph while there is nothing to draw.
  final String? empty;
  final CustomPainter? painter;

  @override
  Widget build(BuildContext context) => SizedBox(
    height: height,
    child: Padding(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: AraSpace.s4,
        children: [
          ?caption,
          Expanded(
            child: empty != null
                ? Center(
                    child: Text(
                      empty!,
                      textAlign: TextAlign.center,
                      style: kSimpleUnit,
                    ),
                  )
                : CustomPaint(size: Size.infinite, painter: painter),
          ),
          if (empty == null && (left != null || right != null))
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              spacing: AraSpace.s8,
              children: [
                Flexible(child: Text(left ?? '', style: kSimpleCaption)),
                Text(right ?? '', style: kSimpleCaption),
              ],
            ),
        ],
      ),
    ),
  );
}

/// [path] in dashes, for a line that must not be told by its colour alone.
void _dashed(Canvas canvas, Path path, Paint paint, {double dash = 4}) {
  for (final m in path.computeMetrics()) {
    for (var at = 0.0; at < m.length; at += dash * 1.75) {
      canvas.drawPath(m.extractPath(at, math.min(at + dash, m.length)), paint);
    }
  }
}

void _middle(Canvas canvas, Size size) => _dashed(
  canvas,
  Path()
    ..moveTo(0, size.height / 2)
    ..lineTo(size.width, size.height / 2),
  Paint()
    ..style = PaintingStyle.stroke
    ..color = AraColors.textDisabled,
);

/// The autofocus curve of [run] so far, or with its fit, in on the left and
/// out on the right.
class FocusCurve extends StatelessWidget {
  const FocusCurve({
    super.key,
    required this.run,
    required this.height,
    this.caption,
  });

  final AutofocusRun run;
  final double height;
  final Widget? caption;

  /// Whether [run] measured anything to draw.
  static bool drawn(AutofocusRun run) =>
      run.probes.any((p) => p.hfr > 0 && p.phase != AutofocusProbePhases.backlash);

  @override
  Widget build(BuildContext context) => RoutineGraph(
    key: const Key('focus-curve'),
    height: height,
    caption: caption,
    left: context.l10n.deviceIn,
    right: context.l10n.deviceOut,
    empty: drawn(run)
        ? null
        : run.isRunning
        ? context.l10n.focusChartFirstProbe
        : context.l10n.focusChartEmpty,
    painter: _CurvePainter(run),
  );
}

class _CurvePainter extends CustomPainter {
  _CurvePainter(this.run);

  final AutofocusRun run;

  /// From where to where the curve runs. While a sweep goes, its whole width,
  /// so the curve grows across the card and does not stretch.
  static (double, double) range(AutofocusRun run) {
    final sweep = [for (final p in run.sweepProbes) p.position.toDouble()];
    final xs = [
      ...sweep.isEmpty
          ? [for (final p in run.coarseProbes) p.position.toDouble()]
          : sweep,
      for (final c in run.fit?.curve ?? const <AutofocusCurvePoint>[]) c.position,
      ?run.finalPosition?.toDouble(),
    ];
    if (run.isRunning &&
        run.phase == 'sweep' &&
        sweep.length > 1 &&
        run.totalSteps > sweep.length) {
      xs.add(sweep.first + (sweep[1] - sweep.first) * (run.totalSteps - 1));
    }
    if (xs.isEmpty) return (0, 1);
    final from = xs.reduce(math.min);
    final to = xs.reduce(math.max);
    return to - from < 1 ? (from - 50, to + 50) : (from, to);
  }

  @override
  void paint(Canvas canvas, Size size) {
    _middle(canvas, size);
    final (from, to) = range(run);
    bool shown(AutofocusProbe p) =>
        p.hfr > 0 && p.position >= from && p.position <= to;
    final sweep = run.sweepProbes.where(shown).toList()
      ..sort((a, b) => a.position.compareTo(b.position));
    final coarse = run.coarseProbes.where(shown);
    final fit = [
      for (final c in run.fit?.curve ?? const <AutofocusCurvePoint>[])
        if (c.hfr > 0) c,
    ]..sort((a, b) => a.position.compareTo(b.position));
    final ys = [
      for (final p in sweep) p.hfr,
      for (final p in coarse) p.hfr,
      for (final c in fit) c.hfr,
    ];
    if (ys.isEmpty) return;
    final top = ys.reduce(math.max);
    final foot = ys.reduce(math.min);
    final high = math.max(top - foot, 0.5);
    // Room for a dot at each edge.
    const r = 4.0;
    Offset at(double x, double y) => Offset(
      r + (x - from) / (to - from) * (size.width - 2 * r),
      r + (top - y) / high * (size.height - 2 * r),
    );
    // Best focus, a line from top to bottom.
    if (run.isComplete ? run.finalPosition : null case final best?) {
      final x = at(best.toDouble(), top).dx;
      _dashed(
        canvas,
        Path()
          ..moveTo(x, 0)
          ..lineTo(x, size.height),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.5
          ..color = AraColors.accentConnected,
      );
    }
    final kept = [for (final p in sweep) if (p.kept) p];
    final line = fit.length > 1
        ? [for (final c in fit) at(c.position, c.hfr)]
        : [for (final p in kept) at(p.position.toDouble(), p.hfr)];
    if (line.length > 1) {
      canvas.drawPath(
        Path()..addPolygon(line, false),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.5
          ..strokeJoin = StrokeJoin.round
          ..strokeCap = StrokeCap.round
          ..color = AraColors.accentInfo,
      );
    }
    for (final p in coarse) {
      canvas.drawCircle(
        at(p.position.toDouble(), p.hfr),
        2,
        Paint()..color = AraColors.textDisabled,
      );
    }
    // A shot the sweep left out is hollow.
    for (final p in sweep) {
      canvas.drawCircle(
        at(p.position.toDouble(), p.hfr),
        3,
        Paint()
          ..style = p.kept ? PaintingStyle.fill : PaintingStyle.stroke
          ..color = p.kept ? AraColors.textPrimary : AraColors.textSecondary,
      );
    }
  }

  @override
  bool shouldRepaint(_CurvePainter old) => run != old.run;
}
