import 'package:fl_chart/fl_chart.dart' show LineChart;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:openastroara/l10n/app_localizations.dart';
import 'package:openastroara/l10n_delegates.dart';
import 'package:openastroara/models/autofocus_run.dart';
import 'package:openastroara/models/guide_focus.dart';
import 'package:openastroara/widgets/focus/hfr_trend_chart.dart';
import 'package:openastroara/widgets/focus/v_curve_chart.dart';

GuideFocusSample _sample(int seq, double hfr) => GuideFocusSample(seq: seq, hfr: hfr, stars: 5, peakAdu: 1, fwhm: 3);

Future<void> _show(WidgetTester t, Widget chart) => t.pumpWidget(
  MaterialApp(
    locale: const Locale('pt', 'BR'),
    localizationsDelegates: appLocalizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    home: Scaffold(body: SizedBox(width: 500, height: 300, child: chart)),
  ),
);

/// #1751 — the words and numbers of the two focus charts in Brazilian Portuguese.
void main() {
  testWidgets('the guide camera chart is in Brazilian Portuguese, empty and drawn', (t) async {
    await _show(t, const HfrTrendChart(samples: []));
    await t.pump();
    expect(find.text('O gráfico do HFR aparece depois dos primeiros quadros.'), findsOneWidget);
    await _show(t, HfrTrendChart(samples: [_sample(1, 0), _sample(2, 0)]));
    await t.pump();
    expect(find.text('Nenhuma estrela medida ainda — aponte para um campo de estrelas ou aumente a exposição.'), findsOneWidget);

    await _show(t, HfrTrendChart(samples: [_sample(1, 1.4), _sample(2, 1.2)], bestHfr: 1.2));
    await t.pump();
    expect(find.text('quadros'), findsOneWidget);
    expect(find.textContaining(RegExp(r'^\d,\d')), findsWidgets, reason: 'the axis numbers');
    expect(find.textContaining(RegExp(r'\d\.\d')), findsNothing);
    final best = t.widget<LineChart>(find.byType(LineChart)).data.extraLinesData.horizontalLines.single;
    expect(best.label.labelResolver(best), 'melhor 1,20');
  });

  testWidgets('the V-curve numbers have a decimal comma in Brazilian Portuguese', (t) async {
    await _show(
      t,
      const VCurveChart(
        run: AutofocusRun(state: 'running', phase: 'sweep', probes: [
          AutofocusProbe(index: 1, phase: 'fine', position: 100, hfr: 1.4, stars: 40, kept: true),
          AutofocusProbe(index: 2, phase: 'fine', position: 200, hfr: 1.2, stars: 40, kept: true),
        ]),
      ),
    );
    await t.pump();
    expect(find.textContaining(RegExp(r'^\d,\d')), findsWidgets, reason: 'the axis numbers');
    expect(find.textContaining(RegExp(r'\d\.\d')), findsNothing);
  });
}
