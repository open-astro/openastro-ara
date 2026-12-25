import 'package:material_ui/material_ui.dart';

import '../../l10n/l10n.dart';
import '../../theme/ara_colors.dart';
import '../../util/sky_tonight.dart';

/// A target's height from dusk to dawn, small enough for a row of Tonight's
/// Best in both looks: the curve over the line of the horizon, the time above
/// it filled, and a bar with a dot for now. Every row has the same scale, so a
/// low target looks low. Shape and brightness carry it, never a colour (Night
/// mode). A screen reader hears when it is highest and which way it goes.
class NightCurve extends StatelessWidget {
  const NightCurve({
    super.key,
    required this.track,
    required this.nowUtc,
    this.width = 84,
    this.height = 24,
  });

  final TargetTrack track;

  /// Off the night (a plan made by day) there is no mark for now.
  final DateTime nowUtc;
  final double width;

  /// At 1x text; it grows with the text to twice this.
  final double height;

  static String _hhmm(DateTime utc) {
    final t = utc.toLocal();
    return '${t.hour.toString().padLeft(2, '0')}:'
        '${t.minute.toString().padLeft(2, '0')}';
  }

  /// Where now is in the track's samples, counted in parts of them; null
  /// before dusk and after dawn.
  static double? _place(List<TargetSample> samples, DateTime nowUtc) {
    final from = samples.first.utc;
    final span = samples.last.utc.difference(from).inSeconds;
    final at = nowUtc.difference(from).inSeconds;
    return span <= 0 || at < 0 || at > span
        ? null
        : at / span * (samples.length - 1);
  }

  @override
  Widget build(BuildContext context) {
    final samples = track.samples;
    final peak = track.peak;
    if (samples.length < 2 || peak == null) return const SizedBox.shrink();
    final l10n = context.l10n;
    final now = _place(samples, nowUtc);
    final i = now?.floor().clamp(0, samples.length - 2);
    final said = [
      l10n.bestCurve(
        _hhmm(peak.utc),
        peak.altitudeDeg.round(),
        l10n.compassWord(CompassPoint.at(peak.azimuthDeg).name),
      ),
      if (i != null)
        samples[i + 1].altitudeDeg > samples[i].altitudeDeg
            ? l10n.bestCurveRising
            : l10n.bestCurveSinking,
    ].join('. ');
    return Semantics(
      label: said,
      child: SizedBox(
        width: width,
        height: MediaQuery.textScalerOf(context)
            .scale(height)
            .clamp(height, height * 2),
        child: CustomPaint(painter: NightCurvePainter(samples, now)),
      ),
    );
  }
}

class NightCurvePainter extends CustomPainter {
  const NightCurvePainter(this.samples, this.now);

  final List<TargetSample> samples;

  /// A place among [samples]; null: none to mark.
  final double? now;

  /// Shown under the horizon, so that a curve is seen to cross its line.
  static const double _below = 10;
  static const double _dot = 2.5;

  @override
  void paint(Canvas canvas, Size size) {
    double x(double i) => i / (samples.length - 1) * size.width;
    // A pixel at the top, or a curve at 90° would lose half its stroke.
    double y(double altitude) =>
        1 +
        (size.height - 1) *
            (90 - altitude.clamp(-_below, 90)) /
            (90 + _below);
    final horizon = y(0);
    final line = [
      for (final (i, s) in samples.indexed)
        Offset(x(i.toDouble()), y(s.altitudeDeg)),
    ];
    canvas.drawPath(
      Path()..addPolygon([
        Offset(0, horizon),
        for (final p in line) Offset(p.dx, p.dy < horizon ? p.dy : horizon),
        Offset(size.width, horizon),
      ], true),
      Paint()..color = AraColors.border,
    );
    canvas.drawLine(
      Offset(0, horizon),
      Offset(size.width, horizon),
      Paint()
        ..color = AraColors.textTertiary
        ..strokeWidth = 1,
    );
    canvas.drawPath(
      Path()..addPolygon(line, false),
      Paint()
        ..color = AraColors.textSecondary
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5
        ..strokeJoin = StrokeJoin.round,
    );
    final at = now;
    if (at == null) return;
    final i = at.floor().clamp(0, line.length - 2);
    final here = Offset.lerp(line[i], line[i + 1], at - i)!;
    final mark = Paint()
      ..color = AraColors.textPrimary
      ..strokeWidth = 1;
    canvas.drawLine(Offset(here.dx, 0), Offset(here.dx, size.height), mark);
    canvas.drawCircle(here, _dot, mark);
  }

  @override
  bool shouldRepaint(NightCurvePainter old) =>
      !identical(old.samples, samples) || old.now != now;
}
