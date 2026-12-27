import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' show PointMode;

import 'package:flutter/gestures.dart' show DragStartBehavior;
import 'package:intl/intl.dart' show DateFormat;
import 'package:material_ui/material_ui.dart';

import '../../l10n/l10n.dart';
import '../../theme/ara_colors.dart';
import '../../theme/ara_metrics.dart';
import '../../util/guide_range.dart';
import '../../util/phd2_guide_log.dart';

/// The graphs of the Guide Stats page: the whole session along its time, and a
/// dot for each frame's error. RA is solid and Dec dashed, as in the guiding
/// graph, so they are told apart by more than color.

/// Minutes between two times under the graph.
const _timeSteps = [1, 2, 5, 10, 15, 30, 60, 120, 240];

/// The times under a graph [width] wide, and where the words of each begin. Words
/// stay left of [right]; a time whose words would then touch the ones before it
/// is left out.
List<({DateTime at, double left})> guideTimeMarks(
  DateTime from,
  DateTime end, {
  required double width,
  required double right,
  required double Function(DateTime) x,
  required double Function(DateTime) labelWidth,
}) {
  final wide = labelWidth(from) + 12;
  final minutes = end.difference(from).inSeconds / 60;
  final step = _timeSteps.firstWhere(
    (s) => s * width >= wide * minutes,
    orElse: () => _timeSteps.last,
  );
  final midnight = DateTime(from.year, from.month, from.day);
  final out = <({DateTime at, double left})>[];
  var free = 0.0;
  var mark = (from.difference(midnight).inSeconds / 60 / step).ceil() * step;
  for (; ; mark += step) {
    final at = midnight.add(Duration(minutes: mark));
    if (at.isAfter(end)) return out;
    final words = labelWidth(at);
    final left = (x(at) - words / 2)
        .clamp(0, math.max(right - words, 0))
        .toDouble();
    if (left < free) continue;
    out.add((at: at, left: left));
    free = left + words + 6;
  }
}

/// A graph's points of one axis, no more than four for each pixel of its width
/// (the first, the least, the most and the last there), so a night of frames
/// draws as fast as an hour. A null between two points breaks the line: a lost star.
List<Offset?> guideTracePoints(
  List<Phd2LogFrame> frames,
  double? Function(Phd2LogFrame) error, {
  required double Function(DateTime) x,
  required double Function(double) y,
}) {
  final out = <Offset?>[];
  Offset? first, low, high, last;
  void flush() {
    final a = first;
    if (a == null) return;
    // A set: most pixels have one frame, which is all four.
    out.addAll({a, low!, high!, last!});
    first = low = high = last = null;
  }

  for (final f in frames) {
    final e = error(f);
    if (e == null) {
      flush();
      if (out.isNotEmpty && out.last != null) out.add(null);
      continue;
    }
    final p = Offset(x(f.at), y(e));
    if (first != null && p.dx.floor() != first!.dx.floor()) flush();
    first ??= p;
    last = p;
    if (low == null || p.dy < low!.dy) low = p;
    if (high == null || p.dy > high!.dy) high = p;
  }
  flush();
  return out;
}

/// The session along its time, with its dithers, the settling after them and
/// the frames with a lost star marked. A drag across it picks a part.
class GuideStatsTimeline extends StatefulWidget {
  const GuideStatsTimeline({
    super.key,
    required this.session,
    required this.end,
    required this.half,
    required this.range,
    required this.onPick,
    required this.height,
  });

  final Phd2LogSession session;

  /// The session's end, or its last frame.
  final DateTime end;

  /// The graph's half height, in arcseconds or, without a scale, pixels.
  final double half;
  final GuideRange? range;
  final ValueChanged<GuideRange> onPick;
  final double height;

  @override
  State<GuideStatsTimeline> createState() => _GuideStatsTimelineState();
}

class _GuideStatsTimelineState extends State<GuideStatsTimeline> {
  /// Where the drag began and where it is now.
  (DateTime, DateTime)? _drag;

  GuideRange? get _dragged => switch (_drag) {
    (final a, final b) => a.isBefore(b) ? (from: a, to: b) : (from: b, to: a),
    null => null,
  };

  static const _edge = 6.0;

  String get _unit => widget.session.pixelScaleArcsec == null ? '' : '″';

  @override
  Widget build(BuildContext context) {
    final scaler = MediaQuery.textScalerOf(
      context,
    ).clamp(maxScaleFactor: 1.6);
    final line = scaler.scale(AraFontSize.simpleCaption);
    final style = DefaultTextStyle.of(context).style.merge(kSimpleCaption);
    // "+0.25″" needs more room than "+1″".
    var left = line * 3;
    for (final (_, mark) in GuideTimelinePainter.marks(
      context.l10n,
      widget.half,
      _unit,
    )) {
      final painter = GuideTimelinePainter.words(mark, style, scaler);
      left = math.max(left, painter.width + 8);
      painter.dispose();
    }
    final from = widget.session.beganAt;
    final span = math.max(
      widget.end.difference(from).inMilliseconds.toDouble(),
      1.0,
    );
    return LayoutBuilder(
      builder: (context, room) {
        final plot = Rect.fromLTRB(
          left,
          _edge,
          math.max(room.maxWidth - _edge, left + 1),
          widget.height - line * 1.7,
        );
        double x(DateTime t) =>
            plot.left +
            t.difference(from).inMilliseconds / span * plot.width;
        DateTime at(Offset p) => from.add(
          Duration(
            milliseconds: ((p.dx - plot.left) / plot.width * span)
                .clamp(0, span)
                .round(),
          ),
        );
        final shown = _dragged ?? widget.range;
        void end() {
          final picked = _dragged;
          setState(() => _drag = null);
          // A finger that only slipped picks nothing.
          if (picked != null && x(picked.to) - x(picked.from) >= 8) {
            widget.onPick(picked);
          }
        }

        return Semantics(
          image: true,
          label: context.l10n.guideStatsTimelineLabel,
          child: MouseRegion(
            cursor: SystemMouseCursors.precise,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              dragStartBehavior: DragStartBehavior.down,
              onHorizontalDragStart: (d) =>
                  setState(() => _drag = (at(d.localPosition), at(d.localPosition))),
              onHorizontalDragUpdate: (d) => setState(
                () => _drag = (_drag!.$1, at(d.localPosition)),
              ),
              onHorizontalDragEnd: (_) => end(),
              onHorizontalDragCancel: () => setState(() => _drag = null),
              child: SizedBox(
                width: double.infinity,
                height: widget.height,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    // Not drawn again as a finger goes across it.
                    RepaintBoundary(
                      child: CustomPaint(
                        painter: GuideTimelinePainter(
l10n: context.l10n,
                          session: widget.session,
                          end: widget.end,
                          half: widget.half,
                          unit: _unit,
                          plot: plot,
                          style: style,
                          scaler: scaler,
                          locale: Localizations.localeOf(
                            context,
                          ).toLanguageTag(),
                        ),
                      ),
                    ),
                    if (shown != null)
                      Positioned(
                        left: x(shown.from),
                        top: plot.top,
                        width: math.max(x(shown.to) - x(shown.from), 1),
                        height: plot.height,
                        child: const DecoratedBox(
                          key: Key('guide-stats-picked'),
                          decoration: BoxDecoration(
                            color: AraColors.selectionTint,
                            border: Border.symmetric(
                              vertical: BorderSide(color: AraColors.linkText),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

/// The lines of a [GuideStatsTimeline] in [plot], its scale left of it and the
/// times under it.
class GuideTimelinePainter extends CustomPainter {
  GuideTimelinePainter({
    required this.session,
    required this.end,
    required this.half,
    required this.unit,
    required this.plot,
    required this.style,
    required this.scaler,
    required this.locale,
    required this.l10n,
  });

  final AppLocalizations l10n;
  final Phd2LogSession session;
  final DateTime end;
  final double half;

  /// Behind each mark of the scale: none for pixels.
  final String unit;
  final Rect plot;
  final TextStyle style;
  final TextScaler scaler;
  final String locale;

  /// The scale's marks from the top down: where each stands, and its words.
  static List<(double, String)> marks(
    AppLocalizations l10n,
    double half,
    String unit,
  ) => [
    for (final f in const [1.0, 0.5, 0.0, -0.5, -1.0])
      (f * half, _mark(l10n, f * half, unit)),
  ];

  static String _mark(AppLocalizations l10n, double at, String unit) {
    final v = at.abs();
    final digits = v == v.roundToDouble()
        ? 0
        : (v * 10 == (v * 10).roundToDouble() ? 1 : 2);
    return '${at > 0 ? '+' : at < 0 ? '−' : ''}${l10n.decimal(v, digits)}$unit';
  }

  static TextPainter words(String text, TextStyle style, TextScaler scaler) =>
      TextPainter(
        text: TextSpan(text: text, style: style),
        textDirection: TextDirection.ltr,
        textScaler: scaler,
      )..layout();

  @override
  void paint(Canvas canvas, Size size) {
    final scale = session.pixelScaleArcsec ?? 1;
    final from = session.beganAt;
    final span = math.max(end.difference(from).inMilliseconds, 1);
    double x(DateTime t) =>
        plot.left + t.difference(from).inMilliseconds / span * plot.width;
    double y(double v) => plot.center.dy -
        (v / half).clamp(-1.0, 1.0) * plot.height / 2;

    _marks(canvas, x);
    final grid = Paint()..color = AraColors.border;
    for (final (value, mark) in marks(l10n, half, unit)) {
      final at = y(value);
      canvas.drawLine(Offset(plot.left, at), Offset(plot.right, at), grid);
      _text(
        canvas,
        mark,
        (size) => Offset(plot.left - 4 - size.width, at - size.height / 2),
      );
    }
    _times(canvas, x);

    final ra = guideTracePoints(
      session.frames,
      (f) => f.raPx == null ? null : f.raPx! * scale,
      x: x,
      y: y,
    );
    final path = Path();
    var open = false;
    for (final p in ra) {
      if (p == null) {
        open = false;
      } else if (open) {
        path.lineTo(p.dx, p.dy);
      } else {
        path.moveTo(p.dx, p.dy);
        open = true;
      }
    }
    canvas.drawPath(
      path,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.4
        ..color = AraColors.accentInfo,
    );
    canvas.drawRawPoints(
      PointMode.lines,
      _dashes(
        guideTracePoints(
          session.frames,
          (f) => f.decPx == null ? null : f.decPx! * scale,
          x: x,
          y: y,
        ),
      ),
      Paint()
        ..strokeWidth = 1.4
        ..color = AraColors.errorText,
    );
  }

  /// Settling as a band, a dither as a line, a lost star as a dotted one.
  void _marks(Canvas canvas, double Function(DateTime) x) {
    final band = Paint()
      ..color = AraColors.textPrimary.withValues(alpha: 0.1);
    final dither = Paint()
      ..color = AraColors.textTertiary.withValues(alpha: 0.7);
    final lost = Paint()
      ..color = AraColors.accentWarning
      ..strokeWidth = 1.5;
    DateTime? settles;
    final frames = session.frames;
    double? dotted;
    for (var i = 0; i < frames.length; i++) {
      final f = frames[i];
      if (f.settling) settles ??= f.at;
      if (settles != null && (!f.settling || i == frames.length - 1)) {
        final left = x(settles);
        canvas.drawRect(
          Rect.fromLTRB(
            left,
            plot.top,
            math.max(x(f.at), left + 1),
            plot.bottom,
          ),
          band,
        );
        settles = null;
      }
      final at = x(f.at);
      if (f.dither) {
        canvas.drawLine(Offset(at, plot.top), Offset(at, plot.bottom), dither);
      }
      // One line for each pixel, however long the star was gone.
      if (f.starLost && (dotted == null || at - dotted >= 3)) {
        dotted = at;
        for (var y = plot.top; y < plot.bottom; y += 5) {
          canvas.drawLine(Offset(at, y), Offset(at, y + 2), lost);
        }
      }
    }
  }

  void _times(Canvas canvas, double Function(DateTime) x) {
    final clock = DateFormat.Hm(locale);
    final marks = guideTimeMarks(
      session.beganAt,
      end,
      width: plot.width,
      right: plot.right,
      x: x,
      labelWidth: (t) {
        final painter = _painter(clock.format(t));
        final width = painter.width;
        painter.dispose();
        return width;
      },
    );
    for (final m in marks) {
      _text(canvas, clock.format(m.at), (_) => Offset(m.left, plot.bottom + 3));
    }
  }

  TextPainter _painter(String text) => words(text, style, scaler);

  void _text(Canvas canvas, String text, Offset Function(Size) at) {
    final painter = _painter(text);
    painter.paint(canvas, at(painter.size));
    painter.dispose();
  }

  /// [points] as the ends of dashes: 5 px on and 3 px off across the graph,
  /// so a line that is nearly upright at every frame is broken up too.
  static Float32List _dashes(List<Offset?> points) {
    const on = 5.0, both = 8.0;
    final out = <double>[];
    for (var i = 1; i < points.length; i++) {
      final a = points[i - 1], b = points[i];
      if (a == null || b == null) continue;
      final wide = b.dx - a.dx;
      if (wide <= 0) {
        if (a.dx % both < on) out.addAll([a.dx, a.dy, b.dx, b.dy]);
        continue;
      }
      double y(double x) => a.dy + (b.dy - a.dy) * (x - a.dx) / wide;
      for (var d = (a.dx / both).floor() * both; d < b.dx; d += both) {
        final l = math.max(d, a.dx), r = math.min(d + on, b.dx);
        if (r > l) out.addAll([l, y(l), r, y(r)]);
      }
    }
    return Float32List.fromList(out);
  }

  @override
  bool shouldRepaint(GuideTimelinePainter old) =>
      session != old.session ||
      end != old.end ||
      half != old.half ||
      unit != old.unit ||
      plot != old.plot ||
      style != old.style ||
      scaler != old.scaler ||
      locale != old.locale;
}

/// A dot for each of [frames], its RA error across and its Dec error up, with
/// rings at 1″ and 2″, or at 0.5 px without a scale.
class GuideStatsScatter extends StatelessWidget {
  const GuideStatsScatter({
    super.key,
    required this.frames,
    required this.pixelScaleArcsec,
    required this.half,
  });

  final List<Phd2LogFrame> frames;
  final double? pixelScaleArcsec;
  final double half;

  @override
  Widget build(BuildContext context) => Semantics(
    image: true,
    label: context.l10n.guideStatsScatterLabel,
    child: AspectRatio(
      aspectRatio: 1,
      child: CustomPaint(
        painter: _ScatterPainter(
          frames: frames,
          scale: pixelScaleArcsec,
          half: half,
          ra: context.l10n.shellRa,
          dec: context.l10n.shellDec,
          style: DefaultTextStyle.of(context).style.merge(kSimpleCaption),
          scaler: MediaQuery.textScalerOf(context).clamp(maxScaleFactor: 1.6),
        ),
      ),
    ),
  );
}

class _ScatterPainter extends CustomPainter {
  _ScatterPainter({
    required this.frames,
    required this.scale,
    required this.half,
    required this.ra,
    required this.dec,
    required this.style,
    required this.scaler,
  });

  final List<Phd2LogFrame> frames;
  final double? scale;
  final double half;
  final String ra;
  final String dec;
  final TextStyle style;
  final TextScaler scaler;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.clipRect(Offset.zero & size);
    final center = size.center(Offset.zero);
    final k = scale ?? 1;
    // Room for the rings, whatever the errors.
    final reach = size.width / 2 / math.max(half, scale == null ? 1.0 : 2.5);
    final axis = Paint()..color = AraColors.border;
    canvas
      ..drawLine(Offset(center.dx, 0), Offset(center.dx, size.height), axis)
      ..drawLine(Offset(0, center.dy), Offset(size.width, center.dy), axis);
    final dots = Float32List(frames.length * 2);
    for (var i = 0; i < frames.length; i++) {
      dots[2 * i] = center.dx + frames[i].raPx! * k * reach;
      dots[2 * i + 1] = center.dy - frames[i].decPx! * k * reach;
    }
    canvas.drawRawPoints(
      PointMode.points,
      dots,
      Paint()
        ..strokeCap = StrokeCap.round
        ..strokeWidth = 3
        ..color = AraColors.accentInfo.withValues(alpha: 0.55),
    );
    final ring = Paint()
      ..style = PaintingStyle.stroke
      ..color = AraColors.textSecondary;
    for (final r in scale == null ? const [0.5] : const [1.0, 2.0]) {
      canvas.drawCircle(center, r * reach, ring);
      _text(
        canvas,
        scale == null ? '$r px' : '${r.toStringAsFixed(0)}″',
        (s) => center + Offset(r * reach * 0.71 + 3, -r * reach * 0.71 - s.height),
      );
    }
    _text(
      canvas,
      ra,
      (s) => Offset(size.width - s.width - 4, center.dy + 2),
    );
    _text(canvas, dec, (s) => Offset(center.dx + 6, 2));
  }

  void _text(Canvas canvas, String text, Offset Function(Size) at) {
    final painter = TextPainter(
      text: TextSpan(text: text, style: style),
      textDirection: TextDirection.ltr,
      textScaler: scaler,
    )..layout();
    painter.paint(canvas, at(painter.size));
    painter.dispose();
  }

  @override
  bool shouldRepaint(_ScatterPainter old) =>
      frames != old.frames ||
      scale != old.scale ||
      half != old.half ||
      ra != old.ra ||
      dec != old.dec ||
      style != old.style ||
      scaler != old.scaler;
}
