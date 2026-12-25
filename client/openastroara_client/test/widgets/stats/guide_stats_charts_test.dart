import 'package:flutter_test/flutter_test.dart';
import 'package:openastroara/util/phd2_guide_log.dart';
import 'package:openastroara/widgets/stats/guide_stats_charts.dart';

final _t0 = DateTime(2026, 10, 3, 21);

List<Offset?> _trace(List<double?> errors, {double perFrame = 1}) =>
    guideTracePoints(
      [
        for (final (i, e) in errors.indexed)
          Phd2LogFrame(at: _t0.add(Duration(seconds: i)), raPx: e, decPx: e),
      ],
      (f) => f.raPx,
      x: (t) => t.difference(_t0).inSeconds * perFrame,
      y: (v) => -v,
    );

void main() {
  test('a line has each frame, and a gap where the star was lost', () {
    expect(_trace([1, 2, null, null, 3]), const [
      Offset(0, -1),
      Offset(1, -2),
      null,
      Offset(4, -3),
    ]);
    expect(_trace([null, 1]), const [Offset(1, -1)]);
    expect(_trace(const []), isEmpty);
  });

  test('a night of frames keeps its peaks in a few points for each pixel', () {
    // 20 000 frames over 200 px, with one gust.
    final errors = <double?>[
      for (var i = 0; i < 20000; i++) i == 12345 ? 9 : (i.isEven ? 0.5 : -0.5),
    ];
    final points = _trace(errors, perFrame: 0.01);
    expect(points.length, lessThanOrEqualTo(4 * 200));
    expect(points.map((p) => p!.dy).reduce((a, b) => a < b ? a : b), -9);
    for (var px = 0; px < 200; px++) {
      final here = points.where((p) => p!.dx.floor() == px);
      expect(here.map((p) => p!.dy).toSet(), containsAll([0.5]));
    }
  });
}
