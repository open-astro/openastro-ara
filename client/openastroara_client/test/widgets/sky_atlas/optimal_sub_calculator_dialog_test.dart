import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openastroara/l10n/l10n.dart';
import 'package:openastroara/l10n_delegates.dart';
import 'package:openastroara/state/settings/filter_set_state.dart';
import 'package:openastroara/util/optimal_sub.dart' show defaultReadNoiseE;
import 'package:openastroara/util/optimal_sub_calculator.dart';
import 'package:openastroara/widgets/settings/editable_field.dart';
import 'package:openastroara/widgets/sky_atlas/optimal_sub_calculator_dialog.dart';

const _rig = CalculatorInputs(
  readNoiseE: 1.5,
  fullWellE: 50000,
  electronsPerAdu: 0.8,
  pixelSizeUm: 3.76,
  apertureMm: 91,
  focalLengthMm: 447,
  quantumEfficiency: 0.8,
  skyMagPerArcsec2: 20.5,
  filterBandwidthNm: 100,
);

Future<void> _pump(
  WidgetTester tester, {
  Map<String, double> k = const {},
  Map<String, double> bandwidth = const {},
  CalculatorInputs initial = _rig,
  Locale? locale,
}) async {
  tester.view.physicalSize = const Size(1400, 2400);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ProviderScope(
      child: MaterialApp(
        locale: locale,
        localizationsDelegates: appLocalizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: SingleChildScrollView(
            child: OptimalSubCalculatorForm(
              initial: initial,
              kByKind: k,
              bandwidthByKind: bandwidth,
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pump();
}

Future<void> _type(WidgetTester tester, String label, String text) async {
  final row = find.widgetWithText(EditableNumberRow, label);
  await tester.scrollUntilVisible(
    row,
    200,
    scrollable: find.byType(Scrollable).first,
  );
  await tester.enterText(
    find.descendant(of: row, matching: find.byType(TextField)),
    text,
  );
  await tester.testTextInput.receiveAction(TextInputAction.done);
  await tester.pumpAndSettle();
}

String _suggested(WidgetTester tester) =>
    tester.widget<Text>(find.textContaining('Suggested exposure:')).data!;

void main() {
  testWidgets(
    'camera electronics not loaded: the calculator seeds the generic defaults, never a saved value',
    (tester) async {
      tester.view.physicalSize = const Size(1400, 2400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            home: Consumer(
              builder: (context, ref, _) => ElevatedButton(
                onPressed: () => showOptimalSubCalculator(context, ref),
                child: const Text('go'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('go'));
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<EditableNumberRow>(
              find.widgetWithText(EditableNumberRow, 'Read noise (e⁻)'),
            )
            .currentValue,
        defaultReadNoiseE.toString(),
      );
    },
  );

  testWidgets('#1140 NEXTGEN §5 the calculator recomputes as inputs change', (
    tester,
  ) async {
    await _pump(tester);
    // Integer rows keep their zeros: a focus-out commit must not read 50000 back as 5.
    expect(
      tester
          .widget<EditableNumberRow>(
            find.widgetWithText(EditableNumberRow, 'Full well (e⁻)'),
          )
          .currentValue,
      '50000',
    );
    expect(
      tester
          .widget<EditableNumberRow>(
            find.widgetWithText(EditableNumberRow, 'Peak altitude (°)'),
          )
          .currentValue,
      '60',
    );
    final before = _suggested(tester);
    expect(
      find.textContaining('Integration budget:'),
      findsNothing,
      reason: 'no target yet',
    );

    // A darker sky lengthens the Glover floor.
    await _type(tester, 'Sky brightness (mag/arcsec²)', '21.9');
    final darker = _suggested(tester);
    expect(darker, isNot(before));

    // A target surface brightness turns the budget on, with its audit lines.
    await _type(tester, 'Surface brightness (mag/arcsec²)', '22');
    expect(find.textContaining('Integration budget:'), findsOneWidget);
    expect(find.text('Sky model calibration'), findsOneWidget);
    expect(find.text('not fitted — spec-sheet model'), findsOneWidget);

    // An impossible input is a sentence, not a crash.
    await _type(tester, 'Aperture (mm)', '0');
    expect(find.text('Needs a positive aperture.'), findsOneWidget);
    expect(find.textContaining('Suggested exposure:'), findsNothing);
    await _type(tester, 'Aperture (mm)', '91');
    await _type(tester, 'e⁻/ADU (0 = unknown)', '-0.8');
    expect(find.text('Needs e⁻/ADU of 0 or more.'), findsOneWidget);
    expect(find.byType(ErrorWidget), findsNothing);
  });

  testWidgets('every figure of the calculator has a comma in Brazilian Portuguese (#1751)', (tester) async {
    Future<List<String>> figures(Locale locale) async {
      await tester.pumpWidget(const SizedBox());
      await _pump(
        tester,
        locale: locale,
        initial: _rig.copyWith(surfaceBrightnessMagArcsec2: 21.5, skyCalibrationK: 0.75, filterBandwidthNm: 7),
      );
      return [
        for (final t in tester.widgetList<Text>(find.byType(Text))) ?t.data,
        for (final f in tester.widgetList<TextField>(find.byType(TextField))) ...[
          f.controller!.text,
          ?f.decoration?.hintText,
        ],
      ].where((t) => t.contains(RegExp(r'\d[.,]\d'))).toList();
    }

    final english = await figures(const Locale('en'));
    final portuguese = await figures(const Locale('pt', 'BR'));
    expect(english, containsAll(['1.5', contains('Suggested exposure:'), contains('Integration budget:')]));
    expect(portuguese, hasLength(english.length));
    expect(portuguese.where((t) => t.contains(RegExp(r'\d\.\d'))), isEmpty);

    // A comma in the field is still the same figure for the sum.
    await _type(tester, 'Read noise (e⁻)', '1,5');
    expect(find.text('1,5'), findsOneWidget);
  });

  testWidgets('a comma marks thousands only where a thousand fits', (
    tester,
  ) async {
    await _pump(tester);
    for (final (label, typed, shows) in [
      ('e⁻/ADU (0 = unknown)', '1,234', '1.234'),
      ('Sky model calibration k', '1,125', '1.125'),
      ('Aperture (mm)', '1,016', '1016'),
      ('Focal length (mm)', '2,032', '2032'),
      ('Full well (e⁻)', '51,400', '51400'),
    ]) {
      await _type(tester, label, typed);
      expect(
        tester
            .widget<EditableNumberRow>(
              find.widgetWithText(EditableNumberRow, label),
            )
            .currentValue,
        shows,
        reason: label,
      );
    }
  });

  testWidgets(
    '#1140 picking a filter kind swaps in its passband and fitted k',
    (tester) async {
      await _pump(tester, k: const {'ha': 0.7}, bandwidth: const {'ha': 3});
      expect(
        find.textContaining('(k 0.70 applied)'),
        findsNothing,
        reason: 'L has no fitted k',
      );
      await tester.tap(find.byType(DropdownButton<FilterKind>));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Hα').last);
      await tester.pumpAndSettle();
      expect(find.textContaining('(k 0.70 applied)'), findsOneWidget);
      final passband = tester.widget<EditableNumberRow>(
        find.widgetWithText(EditableNumberRow, 'Filter passband (nm)'),
      );
      expect(
        passband.currentValue,
        '3',
        reason: "the profile's declared 3 nm beats the kind's 7 nm default",
      );
    },
  );
}
