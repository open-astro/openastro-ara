import 'package:fl_chart/fl_chart.dart' show FlDotCirclePainter, LineChart;
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openastroara/l10n/app_localizations.dart';
import 'package:openastroara/l10n_delegates.dart';
import 'package:openastroara/models/autofocus_run.dart';
import 'package:openastroara/widgets/focus/v_curve_chart.dart';

void main() {
  // #1898: the padded axis ends got a label of their own, a fraction of a step from the next tick.
  testWidgets('in Simple Mode the position axis labels only its even steps, never the padded ends (#1898)', (tester) async {
    final run = AutofocusRun(state: AutofocusRunStates.running, phase: 'sweep', probes: [
      for (final (i, p, h) in [(0, 10100, 3.4), (1, 10200, 2.1), (2, 10300, 3.8)])
        AutofocusProbe(index: i, phase: 'fine', position: p, hfr: h, stars: 50, kept: true),
    ]);
    await tester.pumpWidget(MaterialApp(
      localizationsDelegates: appLocalizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Scaffold(body: SizedBox(width: 400, height: 200, child: VCurveChart(run: run, simple: true))),
    ));
    await tester.pump();
    final positions = [
      for (final t in tester.widgetList<Text>(find.byType(Text)))
        if (int.tryParse(t.data ?? '') case final v? when v >= 1000) v,
    ];
    expect(positions, isNotEmpty);
    // 10088..10312 after the 6 % pad; the step is 50.
    expect(positions.where((v) => v % 50 != 0), isEmpty, reason: '$positions');
  });

  // #1898 review: with no probe the empty frame drew a fit / Focus line beside "No focus run yet".
  testWidgets('in Simple Mode a run with no probe draws an empty frame: no fit or Focus line, no stretched axis (#1898)',
      (tester) async {
    const run = AutofocusRun(
      state: AutofocusRunStates.complete,
      finalPosition: 29463,
      fit: AutofocusFit(
          algorithm: 'hyperbolic', rSquared: 0.9, bestPosition: 29450, predictedHfr: 1.7, withinSampledRange: true, curve: []),
    );
    await tester.pumpWidget(MaterialApp(
      localizationsDelegates: appLocalizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Scaffold(body: SizedBox(width: 400, height: 200, child: VCurveChart(run: run, simple: true))),
    ));
    await tester.pump();
    final data = tester.widget<LineChart>(find.byType(LineChart)).data;
    expect(data.extraLinesData.verticalLines, isEmpty);
    expect(data.maxX, lessThan(2), reason: 'the empty frame keeps its 0..1 axis');
  });

  testWidgets('a Smart shot taken again shows two dots at one position, the replaced one hollow', (tester) async {
    const run = AutofocusRun(state: AutofocusRunStates.running, phase: 'smart', probes: [
      AutofocusProbe(index: 1, phase: 'smart', position: 10000, hfr: 1.5, stars: 40, kept: false),
      AutofocusProbe(index: 2, phase: 'smart', position: 9800, hfr: 3.0, stars: 40, kept: true),
      AutofocusProbe(index: 3, phase: 'smart', position: 10200, hfr: 3.1, stars: 40, kept: true),
      AutofocusProbe(index: 4, phase: 'smart', position: 10000, hfr: 1.6, stars: 80, kept: true),
    ]);
    await tester.pumpWidget(MaterialApp(
      localizationsDelegates: appLocalizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Scaffold(body: SizedBox(width: 400, height: 200, child: VCurveChart(run: run, simple: true))),
    ));
    await tester.pump();
    // Each dot at 10000: its HFR, and whether it is filled.
    final dots = [
      for (final bar in tester.widget<LineChart>(find.byType(LineChart)).data.lineBarsData)
        for (final (i, spot) in bar.spots.indexed)
          if (spot.x == 10000)
            (spot.y, (bar.dotData.getDotPainter(spot, 0, bar, i) as FlDotCirclePainter).color != Colors.transparent),
    ];
    expect(dots, [(1.5, false), (1.6, true)]);
  });
}
