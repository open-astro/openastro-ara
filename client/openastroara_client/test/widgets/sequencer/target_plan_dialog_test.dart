import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openastroara/state/settings/loaded_section.dart';
import 'package:openastroara/models/sky_model_calibration.dart';
import 'package:openastroara/state/planning/sky_model_calibration_state.dart';
import 'package:openastroara/state/settings/camera_electronics_state.dart';
import 'package:openastroara/state/settings/filter_set_state.dart';
import 'package:openastroara/state/settings/filter_wheel_labels_state.dart';
import 'package:openastroara/state/settings/optics_settings_state.dart';
import 'package:openastroara/state/settings/site_settings_state.dart';
import 'package:openastroara/widgets/sequencer/target_plan_dialog.dart';
import '../../support/imaging_sections.dart';
import '../../support/settings_values.dart';
import '../../support/sub_length_rig.dart';

class _SeededOptics extends OpticsSettingsNotifier {
  _SeededOptics(this._v);
  final OpticsSettings _v;
  @override
  LoadedSection<OpticsSettings> build() =>
      LoadedSection(value: _v, source: SectionSource.rig);
}

class _SeededElectronics extends CameraElectronicsNotifier {
  _SeededElectronics(this._v);
  final CameraElectronics _v;
  @override
  LoadedSection<CameraElectronics> build() =>
      LoadedSection(value: _v, source: SectionSource.rig);
}

class _SeededFilters extends FilterSetNotifier {
  _SeededFilters(this._v);
  final FilterSetSettings _v;
  @override
  LoadedSection<FilterSetSettings> build() =>
      LoadedSection(value: _v, source: SectionSource.rig);
}

class _SeededLabels extends FilterWheelLabelsNotifier {
  _SeededLabels(this._v);
  final FilterWheelLabels _v;
  @override
  LoadedSection<FilterWheelLabels> build() =>
      LoadedSection(value: _v, source: SectionSource.rig);
}

class _SeededSite extends SiteSettingsNotifier {
  _SeededSite(this._v);
  final SiteSettings _v;
  @override
  LoadedSection<SiteSettings> build() =>
      LoadedSection(value: _v, source: SectionSource.rig);
}

class _SeededSkyModel extends SkyModelCalibrationNotifier {
  _SeededSkyModel(this._v);
  final SkyModelCalibration? _v;
  @override
  Future<SkyModelCalibration?> build() async => _v;
}

void main() {
  group('planOptionsAvailable', () {
    test('mono narrowband or broadband filters offer a choice', () {
      expect(
        planOptionsAvailable(
            const [PlanningFilter(name: 'Ha', kind: FilterKind.ha)]),
        isTrue,
      );
      expect(
        planOptionsAvailable(
            const [PlanningFilter(name: 'L', kind: FilterKind.l)]),
        isTrue,
      );
    });

    test('OSC / dual-band only (or empty) offers none', () {
      expect(planOptionsAvailable(const []), isFalse);
      expect(
        planOptionsAvailable(const [
          PlanningFilter(name: 'OSC', kind: FilterKind.osc),
          PlanningFilter(name: 'L-eXtreme', kind: FilterKind.duo),
        ]),
        isFalse,
      );
    });
  });

  group('showTargetPlanDialog', () {
    Future<TargetPlanChoice?> open(
      WidgetTester tester, {
      required List<PlanningFilter>? filters,
      required Future<void> Function(WidgetTester) interact,
      bool guider = true,
      List<Object> overrides = const [],
    }) async {
      TargetPlanChoice? result;
      final container = ProviderContainer(
        overrides: [
          if (filters != null)
            filterSetProvider.overrideWith(
              () => _SeededFilters(FilterSetSettings(filters: filters)),
            ),
          ...overrides.cast(),
        ],
      );
      addTearDown(container.dispose);
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            home: Builder(
              builder: (context) => Center(
                child: ElevatedButton(
                  onPressed: () async {
                    result = await showTargetPlanDialog(
                      context,
                      targetName: 'Veil',
                      raDeg: 311.0,
                      decDeg: 31.7,
                      remainingDarkHours: 6,
                      guiderAvailable: guider,
                    );
                  },
                  child: const Text('go'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('go'));
      await tester.pumpAndSettle();
      await interact(tester);
      await tester.pumpAndSettle();
      return result;
    }

    const shoSet = [
      PlanningFilter(name: 'Ha', kind: FilterKind.ha),
      PlanningFilter(name: 'OIII', kind: FilterKind.oiii),
      PlanningFilter(name: 'SII', kind: FilterKind.sii),
      PlanningFilter(name: 'L', kind: FilterKind.l),
    ];

    testWidgets('offers SHO, broadband, per-filter and Basic options',
        (tester) async {
      await open(tester, filters: shoSet, interact: (t) async {
        expect(find.text('Narrowband · SHO'), findsOneWidget);
        expect(find.textContaining('Broadband ·'), findsOneWidget);
        expect(find.text('Ha only'), findsOneWidget);
        expect(find.text('Basic'), findsOneWidget);
        expect(find.text('Guide with OpenAstro Guider'), findsOneWidget);
        await t.tap(find.text('Cancel'));
      });
    });

    testWidgets('on iOS it is an iOS alert and Create run, its default action, returns the plan', (tester) async {
      final choice = await open(tester, filters: shoSet, interact: (t) async {
        expect(find.byType(CupertinoAlertDialog), findsOneWidget);
        final create = find.widgetWithText(CupertinoDialogAction, 'Create run');
        expect(t.widget<CupertinoDialogAction>(create).isDefaultAction, isTrue);
        await t.ensureVisible(create);
        await t.pumpAndSettle();
        await t.tap(create);
      });
      expect(choice, isNotNull);
    }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));

    testWidgets('no guider on the rig: no toggle, no guiding', (tester) async {
      final choice = await open(tester, filters: shoSet, guider: false,
          interact: (t) async {
        expect(find.text('Guide with OpenAstro Guider'), findsNothing);
        expect(find.textContaining('No guider on this rig'), findsOneWidget);
        await t.tap(find.text('Create run'));
      });
      expect(choice, isNotNull);
      expect(choice!.guide, isFalse);
    });

    testWidgets('SHO pick returns a 3-step plan with guiding', (tester) async {
      final choice = await open(tester, filters: shoSet, interact: (t) async {
        await t.tap(find.text('Narrowband · SHO'));
        await t.pump();
        await t.tap(find.text('Create run'));
      });
      expect(choice, isNotNull);
      expect(choice!.guide, isTrue); // the rig has a guider → guide by default
      expect(choice.filterPlan!.map((s) => s.filterName), ['Ha', 'OIII', 'SII']);
      for (final step in choice.filterPlan!) {
        expect(step.exposureSeconds, greaterThan(0));
        expect(step.frameCount, greaterThanOrEqualTo(12));
      }
    });

    testWidgets('the guide switch off gives a plan without guiding', (tester) async {
      final choice = await open(tester, filters: shoSet, interact: (t) async {
        final guide = find.text('Guide with OpenAstro Guider');
        await t.ensureVisible(guide);
        await t.pumpAndSettle();
        await t.tap(guide);
        await t.pumpAndSettle();
        await t.tap(find.text('Create run'));
      });
      expect(choice!.guide, isFalse);
    });

    testWidgets('#1140 P2 a fitted sky-model k for Hα lengthens the Hα step\'s exposure only', (tester) async {
      // A configured rig; the plan clamps the Glover floor to [30 s, 10 min] and
      // under the saturation ceiling, so pick the sky (Bortle) where the Hα floor
      // itself sets the step — then halving the measured sky rate must move it.
      List<Object> rig(int bortle) => <Object>[
        opticsSettingsProvider.overrideWith(() => _SeededOptics(const TestOpticsSettings(
            focalLengthMm: 447, reducerFactor: 1.0, sensorWidthPx: 6248, sensorHeightPx: 4176, pixelSizeUm: 3.76, apertureMm: 91))),
        cameraElectronicsProvider.overrideWith(() => _SeededElectronics(const TestCameraElectronics(
            readNoiseE: 0.7, fullWellE: 50000, electronsPerAdu: 0.8, quantumEfficiencyPeak: 0.8))),
        siteSettingsProvider.overrideWith(() => _SeededSite(TestSiteSettings(bortleClass: bortle))),
      ];
      Future<Map<String, double>> exposures(int bortle, SkyModelCalibration? record) async {
        final choice = await open(tester, filters: shoSet, overrides: [
          ...rig(bortle),
          skyModelCalibrationProvider.overrideWith(() => _SeededSkyModel(record)),
        ], interact: (t) async {
          await t.tap(find.text('Narrowband · SHO'));
          await t.pump();
          await t.tap(find.text('Create run'));
        });
        await tester.pumpWidget(const SizedBox());
        return {for (final s in choice!.filterPlan!) s.filterName: s.exposureSeconds};
      }
      final halfHa = SkyModelCalibration(
        fittedUtc: DateTime.utc(2026, 10, 13), framesConsidered: 9,
        filters: const [SkyModelFilterCalibration(kind: 'ha', bin: 1, k: 0.5, frameCount: 9, passed: true)]);
      Map<String, double>? spec;
      Map<String, double>? fitted;
      for (var bortle = 4; bortle <= 9 && spec == null; bortle++) {
        final s = await exposures(bortle, null);
        if (s['Ha']! > 30 && s['Ha']! < 600) {
          spec = s;
          fitted = await exposures(bortle, halfHa);
        }
      }
      expect(spec, isNotNull, reason: 'some sky puts the Hα floor inside the plan\'s clamp');
      expect(fitted!['Ha']!, greaterThan(spec!['Ha']!), reason: 'half the measured sky rate moves the Hα floor out');
      expect(fitted['OIII'], spec['OIII'], reason: 'OIII has no fitted k');
    });

    // The plan the card [label] makes, and the lines on that card.
    Future<(Map<String, double>, List<String>)> card(
      WidgetTester tester,
      String label,
      List<Object> overrides,
    ) async {
      var lines = <String>[];
      final choice = await open(tester, filters: shoSet, overrides: overrides, interact: (t) async {
        final card = find.ancestor(of: find.text(label), matching: find.byType(InkWell)).first;
        lines = [
          for (final text in t.widgetList<Text>(
            find.descendant(of: card, matching: find.byType(Text))))
            text.data!,
        ].skip(2).toList();
        await t.ensureVisible(card);
        await t.pumpAndSettle();
        await t.tap(card);
        await t.pump();
        await t.tap(find.text('Create run'));
      });
      return ({for (final s in choice!.filterPlan!) s.filterName: s.exposureSeconds}, lines);
    }

    testWidgets('#1532 a long default exposure does not raise the suggested sub', (tester) async {
      final (subs, _) = await card(tester, 'L only', [
        ...subLengthRig(),
        imagingDefaultsFromRig(const TestImagingDefaults(defaultExposure: Duration(seconds: 300))),
      ]);
      expect(subs, {'L': 30}, reason: 'a bright broadband filter needs 9 s, not the 300 s default');
    });

    testWidgets('#1532 optics missing: the default is used and the card says why', (tester) async {
      final (subs, lines) = await card(tester, 'Narrowband · SHO', [
        ...subLengthRig(optics: const TestOpticsSettings()),
        imagingDefaultsFromRig(const TestImagingDefaults(defaultExposure: Duration(seconds: 120))),
      ]);
      expect(subs, {'Ha': 120, 'OIII': 120, 'SII': 120});
      expect(lines, [
        'Ha, OIII, SII: 2 min is your default exposure. Set your telescope and '
            'camera in Settings to get a recommended length.',
      ]);
    });

    testWidgets('#1532 no read noise: the plan chooser says once that its lengths are for a typical camera', (tester) async {
      const why = "Suggested lengths are for a typical camera. Set your camera's "
          'read noise in Settings for better ones.';
      Future<void> look(CameraElectronics camera, Matcher said) async {
        await open(tester, filters: shoSet, overrides: [
          ...subLengthRig(electronics: camera),
          imagingDefaultsFromRig(),
        ], interact: (t) async {
          expect(find.text('Ha only'), findsOneWidget, reason: 'more than one card');
          expect(find.text(why), said);
          await t.tap(find.text('Cancel'));
        });
        await tester.pumpWidget(const SizedBox());
      }

      await look(const TestCameraElectronics(fullWellE: 50000), findsOneWidget);
      await look(subElectronics, findsNothing);
    });

    testWidgets('#1532 a clamped length is marked', (tester) async {
      Future<(Map<String, double>, List<String>)> at(String label, int bortle) =>
          card(tester, label, [
            ...subLengthRig(site: TestSiteSettings(bortleClass: bortle)),
            imagingDefaultsFromRig(),
          ]);
      final (short, shortLines) = await at('L only', 6);
      expect(short, {'L': 30});
      expect(shortLines, ["L: 30 s is Ara's shortest sub, and your sky needs less."]);
      await tester.pumpWidget(const SizedBox());
      final (long, longLines) = await at('Ha only', 1);
      expect(long, {'Ha': 600});
      expect(longLines, ["Ha: 10 min is Ara's longest sub, and a longer one would have less noise."]);
      await tester.pumpWidget(const SizedBox());
      final (_, none) = await at('Ha only', 6);
      expect(none, isEmpty, reason: 'nothing to say about a length that is fine');
    });

    testWidgets('camera electronics not loaded: the plan reads unset electronics, never a saved value', (tester) async {
      Future<Map<String, double>> exposures(List<Object> electronics) async {
        final choice = await open(tester, filters: shoSet, overrides: [
          opticsSettingsProvider.overrideWith(() => _SeededOptics(const TestOpticsSettings(
              focalLengthMm: 447, reducerFactor: 1.0, sensorWidthPx: 6248, sensorHeightPx: 4176, pixelSizeUm: 3.76, apertureMm: 91))),
          siteSettingsProvider.overrideWith(() => _SeededSite(const TestSiteSettings(bortleClass: 5))),
          ...electronics,
        ], interact: (t) async {
          await t.tap(find.text('Narrowband · SHO'));
          await t.pump();
          await t.tap(find.text('Create run'));
        });
        await tester.pumpWidget(const SizedBox());
        return {for (final s in choice!.filterPlan!) s.filterName: s.exposureSeconds};
      }
      final notLoaded = await exposures(const []);
      final unset = await exposures([
        cameraElectronicsProvider.overrideWith(() => _SeededElectronics(const TestCameraElectronics())),
      ]);
      expect(notLoaded, unset);
    });

    testWidgets('filter set not loaded: only Basic is offered, and it returns '
        'no plan', (tester) async {
      final choice = await open(
        tester,
        filters: null,
        interact: (t) async {
          expect(find.text('Basic'), findsOneWidget);
          expect(find.textContaining('Narrowband'), findsNothing);
          expect(find.textContaining('Broadband'), findsNothing);
          await t.tap(find.text('Create run'));
        },
      );
      expect(choice!.filterPlan, isNull);
    });

    testWidgets('filter wheel labels not loaded: no manual filter swap is '
        'assumed; blank labels loaded from the rig mean a manual swap', (
      tester,
    ) async {
      Future<bool> manualSwap(List<Object> labels) async {
        final choice = await open(
          tester,
          filters: shoSet,
          overrides: labels,
          interact: (t) async {
            await t.tap(find.text('Create run'));
          },
        );
        await tester.pumpWidget(const SizedBox());
        return choice!.manualFilterSwap;
      }

      expect(await manualSwap(const []), isFalse);
      expect(
        await manualSwap([
          filterWheelLabelsProvider.overrideWith(
            () => _SeededLabels(FilterWheelLabels(labels: const ['', ''])),
          ),
        ]),
        isTrue,
      );
    });

    testWidgets('Basic pick returns no plan; cancel returns null',
        (tester) async {
      final choice = await open(tester, filters: shoSet, interact: (t) async {
        await t.ensureVisible(find.text('Basic'));
        await t.pumpAndSettle();
        await t.tap(find.text('Basic'));
        await t.pump();
        await t.tap(find.text('Create run'));
      });
      expect(choice!.filterPlan, isNull);

      final cancelled = await open(tester, filters: shoSet,
          interact: (t) async {
        await t.tap(find.text('Cancel'));
      });
      expect(cancelled, isNull);
    });
  });
}
