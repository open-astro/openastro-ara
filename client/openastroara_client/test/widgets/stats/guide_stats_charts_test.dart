import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:openastroara/l10n/l10n.dart';
import 'package:openastroara/l10n/app_localizations.dart';
import 'package:openastroara/l10n_delegates.dart';
import 'package:openastroara/state/guider/guide_graph_settings.dart';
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

final _en = lookupAppLocalizations(const Locale('en'));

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

  test('the times under the graph never touch, at any width', () {
    // The session of 50 minutes that once read "01:1801:20" at its end.
    final from = DateTime(2026, 10, 3, 0, 30);
    for (final minutes in [7, 50, 53, 118, 480]) {
      final end = from.add(Duration(minutes: minutes));
      for (final words in [32.0, 64.0]) {
        for (var width = 200.0; width <= 1500; width += 7) {
          final marks = guideTimeMarks(
            from,
            end,
            width: width,
            right: 40 + width,
            x: (t) =>
                40 + t.difference(from).inSeconds / (minutes * 60) * width,
            labelWidth: (_) => words,
          );
          final why = '$minutes min, $width px, words of $words px';
          expect(marks, isNotEmpty, reason: why);
          for (final (i, m) in marks.indexed) {
            expect(m.left, greaterThanOrEqualTo(0), reason: why);
            expect(m.left + words, lessThanOrEqualTo(40 + width), reason: why);
            if (i == 0) continue;
            expect(
              m.left - marks[i - 1].left,
              greaterThanOrEqualTo(words + 6),
              reason: why,
            );
          }
        }
      }
    }
  });

  testWidgets('the marks beside the graph have the room that they need', (
    tester,
  ) async {
    for (final half in GuideGraphSettings.yRanges) {
      for (final text in [1.0, 2.0]) {
        await tester.pumpWidget(
          MaterialApp(
            localizationsDelegates: appLocalizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: MediaQuery(
              data: MediaQueryData(textScaler: TextScaler.linear(text)),
              child: GuideStatsTimeline(
                session: Phd2LogSession(
                  beganAt: _t0,
                  pixelScaleArcsec: 2,
                  steps: const [],
                  markers: const [],
                  frames: [Phd2LogFrame(at: _t0, raPx: 0, decPx: 0)],
                ),
                end: _t0.add(const Duration(minutes: 1)),
                half: half,
                range: null,
                onPick: (_) {},
                height: 200,
              ),
            ),
          ),
        );
        await tester.pump();
        final graph = tester
            .widgetList<CustomPaint>(find.byType(CustomPaint))
            .map((p) => p.painter)
            .whereType<GuideTimelinePainter>()
            .single;
        for (final (_, mark) in GuideTimelinePainter.marks(_en, half, '″')) {
          final painter = TextPainter(
            text: TextSpan(text: mark, style: graph.style),
            textDirection: TextDirection.ltr,
            textScaler: graph.scaler,
          )..layout();
          expect(
            graph.plot.left - 4 - painter.width,
            greaterThanOrEqualTo(0),
            reason: '$mark at ${text}x',
          );
          painter.dispose();
        }
      }
    }
    expect(GuideTimelinePainter.marks(_en, 0.5, '″').map((m) => m.$2), [
      '+0.5″',
      '+0.25″',
      '0″',
      '−0.25″',
      '−0.5″',
    ]);
    expect(GuideTimelinePainter.marks(_en, 2, '').first.$2, '+2');
  });
}
