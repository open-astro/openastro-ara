import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openastroara/state/settings/loaded_section.dart';
import 'package:openastroara/models/sequence/instruction_catalog.dart'
    show takeExposureType;
import 'package:openastroara/models/sequence/nina_dom.dart';
import 'package:openastroara/models/sequence/sequence_summary.dart';
import 'package:openastroara/state/sequencer/sequence_editor_state.dart';
import 'package:openastroara/state/settings/camera_electronics_state.dart';
import 'package:openastroara/state/settings/filter_set_state.dart';
import 'package:openastroara/state/settings/optics_settings_state.dart';
import 'package:openastroara/state/settings/site_settings_state.dart';
import 'package:openastroara/util/input_coordinates.dart';
import 'package:openastroara/widgets/sequencer/optimal_sub_advisor.dart';
import 'package:openastroara/services/planning_prefs_service.dart';
import 'package:openastroara/state/planning/planning_prefs_state.dart';
import 'package:openastroara/state/planning/suggested_sub.dart';
import 'package:openastroara/models/guider_status.dart';
import 'package:openastroara/models/tracking_calibration.dart';
import 'package:openastroara/models/sky_model_calibration.dart';
import 'package:openastroara/state/planning/sky_model_calibration_state.dart';
import 'package:openastroara/state/guider/guider_state.dart';
import 'package:openastroara/state/tracking/tracking_calibration_state.dart';
import 'package:openastroara/services/profile_api.dart';
import 'package:openastroara/state/profile_management_state.dart'
    show profileApiProvider;
import '../../support/fake_section_rig.dart';
import '../../support/settings_values.dart';

const _switchFilter =
    'OpenAstroAra.Sequencer.SequenceItem.FilterWheel.SwitchFilter, OpenAstroAra.Sequencer';

/// A SmartExposure-shaped body: root container → [SwitchFilter(Ha), TakeExposure].
SequenceDetail smartExposureDetail() => SequenceDetail(
      id: 'seq-1',
      name: 'Veil',
      body: {
        'schemaVersion': 'openastroara-sequence-v1',
        r'$type':
            'OpenAstroAra.Sequencer.Container.SequentialContainer, OpenAstroAra.Sequencer',
        'Name': 'root',
        'Items': {
          r'$type': itemsWrapperType,
          r'$values': [
            {
              r'$type': _switchFilter,
              'Filter': {'Name': 'Ha 7nm', 'Position': 4},
            },
            {r'$type': takeExposureType, 'ExposureTime': 60.0, 'Gain': 100},
          ],
        },
      },
    );

void main() {
  group('filterNameForExposure', () {
    test('finds the SwitchFilter sibling ahead of the exposure', () {
      final body = smartExposureDetail().body;
      expect(filterNameForExposure(body, [1]), 'Ha 7nm');
    });

    test('the nearest preceding switch wins; later switches are ignored', () {
      final body = {
        r'$type': 'X.Seq',
        'Items': {
          r'$type': itemsWrapperType,
          r'$values': [
            {
              r'$type': _switchFilter,
              'Filter': {'Name': 'L'},
            },
            {
              r'$type': _switchFilter,
              'Filter': {'Name': 'OIII'},
            },
            {r'$type': takeExposureType, 'ExposureTime': 10.0},
            {
              r'$type': _switchFilter,
              'Filter': {'Name': 'SII'},
            },
          ],
        },
      };
      expect(filterNameForExposure(body, [2]), 'OIII');
    });

    test(
        'a switch that is a sibling of the exposure\'s CONTAINER counts '
        '(the smart-target plan shape), and _name is read', () {
      final body = {
        r'$type': 'X.Seq',
        'Items': {
          r'$type': itemsWrapperType,
          r'$values': [
            {
              r'$type': _switchFilter,
              'Filter': {'_name': 'Ha'},
            },
            {
              r'$type': 'X.Seq',
              'Name': 'Ha Imaging',
              'Items': {
                r'$type': itemsWrapperType,
                r'$values': [
                  {r'$type': takeExposureType, 'ExposureTime': 110.0},
                ],
              },
            },
            {
              r'$type': _switchFilter,
              'Filter': {'_name': 'OIII'},
            },
            {
              r'$type': 'X.Seq',
              'Name': 'OIII Imaging',
              'Items': {
                r'$type': itemsWrapperType,
                r'$values': [
                  {r'$type': takeExposureType, 'ExposureTime': 90.0},
                ],
              },
            },
          ],
        },
      };
      expect(filterNameForExposure(body, [1, 0]), 'Ha');
      expect(filterNameForExposure(body, [3, 0]), 'OIII');
    });

    test('no switch before it (or a nameless filter) → null', () {
      final body = {
        r'$type': 'X.Seq',
        'Items': {
          r'$type': itemsWrapperType,
          r'$values': [
            {r'$type': takeExposureType, 'ExposureTime': 10.0},
            {r'$type': _switchFilter, 'Filter': null},
            {r'$type': takeExposureType, 'ExposureTime': 10.0},
          ],
        },
      };
      expect(filterNameForExposure(body, [0]), isNull);
      expect(filterNameForExposure(body, [2]), isNull,
          reason: 'a null Filter (unset SwitchFilter) names nothing');
      expect(filterNameForExposure(body, []), isNull, reason: 'root has no siblings');
    });
  });

  group('targetPositionForExposure', () {
    const slewType =
        'OpenAstroAra.Sequencer.SequenceItem.Telescope.SlewScopeToRaDec, OpenAstroAra.Sequencer';
    const dsoType =
        'OpenAstroAra.Sequencer.Container.DeepSkyObjectContainer, OpenAstroAra.Sequencer';

    Map<String, dynamic> items(List<Map<String, dynamic>> values) =>
        {r'$type': itemsWrapperType, r'$values': values};

    test('a preceding slew names the position — converted to DEGREES', () {
      final body = {
        r'$type': 'X.Seq',
        'Items': items([
          {r'$type': slewType, 'Coordinates': inputCoordinatesFromDeg(83.822, -5.391)},
          {r'$type': takeExposureType, 'ExposureTime': 10.0},
        ]),
      };
      final pos = targetPositionForExposure(body, [1]);
      expect(pos, isNotNull);
      expect(pos!.raDeg, closeTo(83.822, 1e-6),
          reason: 'NINA stores RA in HOURS — the scan must hand back degrees');
      expect(pos.decDeg, closeTo(-5.391, 1e-6));
    });

    test('an enclosing DSO container target wins over an outer slew', () {
      final body = {
        r'$type': 'X.Seq',
        'Items': items([
          {r'$type': slewType, 'Coordinates': inputCoordinatesFromDeg(10.0, 10.0)},
          {
            r'$type': dsoType,
            'Target': {
              'TargetName': 'M42',
              'InputCoordinates': inputCoordinatesFromDeg(83.822, -5.391),
            },
            'Items': items([
              {r'$type': takeExposureType, 'ExposureTime': 10.0},
            ]),
          },
        ]),
      };
      final pos = targetPositionForExposure(body, [1, 0]);
      expect(pos!.raDeg, closeTo(83.822, 1e-6),
          reason: 'the DSO container wraps the exposure more tightly');
    });

    test('a zeroed default position (fresh instruction) counts as not-set', () {
      final body = {
        r'$type': 'X.Seq',
        'Items': items([
          {r'$type': slewType, 'Coordinates': inputCoordinatesFromDeg(0, 0)},
          {r'$type': takeExposureType, 'ExposureTime': 10.0},
        ]),
      };
      expect(targetPositionForExposure(body, [1]), isNull,
          reason: 'RA 0h Dec 0° is the catalog default, not a chosen target');
    });

    test('an Inherited slew with stale coordinates yields to the DSO target', () {
      // NINA resolves Inherited: true from the enclosing target at runtime; the
      // node's own Coordinates may be leftovers from before the toggle and must
      // not shadow the container's actual target.
      const centerType =
          'OpenAstroAra.Sequencer.SequenceItem.Platesolving.CenterAndRotate, OpenAstroAra.Sequencer';
      final body = {
        r'$type': dsoType,
        'Target': {
          'TargetName': 'M42',
          'InputCoordinates': inputCoordinatesFromDeg(83.822, -5.391),
        },
        'Items': items([
          {
            r'$type': centerType,
            'Inherited': true,
            'Coordinates': inputCoordinatesFromDeg(200.0, 50.0), // stale
          },
          {r'$type': takeExposureType, 'ExposureTime': 10.0},
        ]),
      };
      final pos = targetPositionForExposure(body, [1]);
      expect(pos!.raDeg, closeTo(83.822, 1e-6),
          reason: 'the inherited slew is skipped; the DSO target is the truth');
      expect(pos.decDeg, closeTo(-5.391, 1e-6));
    });

    test('the last step before the exposure decides, also when it goes back to the target of the block', () {
      final body = {
        r'$type': dsoType,
        'Target': {'InputCoordinates': inputCoordinatesFromDeg(83.822, -5.391)},
        'Items': items([
          {r'$type': slewType, 'Inherited': false, 'Coordinates': inputCoordinatesFromDeg(200.0, 50.0)},
          {r'$type': slewType, 'Inherited': true, 'Coordinates': inputCoordinatesFromDeg(10.0, 20.0)},
          {r'$type': takeExposureType, 'ExposureTime': 10.0},
        ]),
      };
      expect(targetPositionForExposure(body, [2])!.raDeg, closeTo(83.822, 1e-6));
    });

    test('an Inherited slew outside any block goes to its own coordinates', () {
      final body = {
        r'$type': 'X.Seq',
        'Items': items([
          {r'$type': slewType, 'Inherited': true, 'Coordinates': inputCoordinatesFromDeg(200.0, 50.0)},
          {r'$type': takeExposureType, 'ExposureTime': 10.0},
        ]),
      };
      expect(targetPositionForExposure(body, [1])!.raDeg, closeTo(200, 1e-6));
    });

    test('a non-inherited CenterAndRotate names the position like a slew', () {
      const centerType =
          'OpenAstroAra.Sequencer.SequenceItem.Platesolving.CenterAndRotate, OpenAstroAra.Sequencer';
      final body = {
        r'$type': 'X.Seq',
        'Items': items([
          {
            r'$type': centerType,
            'Inherited': false,
            'Coordinates': inputCoordinatesFromDeg(150.0, 20.0),
          },
          {r'$type': takeExposureType, 'ExposureTime': 10.0},
        ]),
      };
      final pos = targetPositionForExposure(body, [1]);
      expect(pos!.raDeg, closeTo(150.0, 1e-6));
      expect(pos.decDeg, closeTo(20.0, 1e-6));
    });

    test('no coordinates anywhere → null (pure Glover window)', () {
      expect(targetPositionForExposure(smartExposureDetail().body, [1]), isNull);
    });
  });


  group('OptimalSubAdvisor (local compute)', () {
    late ProviderContainer container;

    Future<void> pumpAdvisor(
      WidgetTester tester, {
      String? filterName,
      ({double raDeg, double decDeg})? targetPosition,
      OpticsSettings optics = _rigOptics,
      CameraElectronics? electronics = _rigElectronics, // null: not loaded
      FilterSetSettings? filterSet = _rigFilters, // null: not loaded
      SiteSettings site = _rigSite,
      GuiderStatus? guider,
      TrackingCalibration? tracking,
      double noiseTolerancePct = 5,
      TrackingPrior prior = const TrackingPrior(),
      SkyModelCalibration? skyModel,
      ProfileApi? api, // for a section that is not loaded
    }) async {
      container = ProviderContainer(
        overrides: [
          profileApiProvider.overrideWithValue(api),
          trackingPriorProvider.overrideWith((ref) async => prior),
          skyModelCalibrationProvider.overrideWith(
            () => _SeededSkyModel(skyModel),
          ),
          planningPrefsProvider.overrideWith(
            () => _SeededPrefs(
              PlanningPrefs(noiseTolerancePct: noiseTolerancePct),
            ),
          ),
          opticsSettingsProvider.overrideWith(() => _SeededOptics(optics)),
          if (electronics != null)
            cameraElectronicsProvider.overrideWith(
              () => _SeededElectronics(electronics),
            ),
          if (filterSet != null)
            filterSetProvider.overrideWith(() => _SeededFilters(filterSet)),
          siteSettingsProvider.overrideWith(() => _SeededSite(site)),
          // #1264 — the rig's guider and stored tracking ceiling, no daemon.
          guiderStatusProvider.overrideWith(() => _SeededGuider(guider)),
          trackingCalibrationProvider.overrideWith(
            () => _SeededTracking(tracking),
          ),
        ],
      );
      addTearDown(container.dispose);
      container.read(sequenceEditorProvider.notifier).load(smartExposureDetail());
      await tester.pumpWidget(UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          home: Scaffold(
            body: OptimalSubAdvisor(
                path: const [1],
                filterName: filterName,
                targetPosition: targetPosition),
          ),
        ),
      ));
      await tester.pump(); // settle the calibration read…
      await tester.pump(); // …and the compute future
    }

    testWidgets('#1264 an unguided rig sees the tracking ceiling beside the sky limit',
        (tester) async {
      await pumpAdvisor(tester,
          tracking: TrackingCalibration(
              ceilingSeconds: 45,
              measuredUtc: DateTime.utc(2026, 10, 11),
              source: 'measured'));
      expect(find.textContaining('Suggested exposure:'), findsOneWidget);
      expect(find.textContaining('Unguided: about 45 s (measured 2026-10-1'),
          findsOneWidget);
    });

    testWidgets('#1264 stage 1: with nothing measured, the daemon\'s resolved prior is shown with its source', (tester) async {
      await pumpAdvisor(tester,
          prior: const TrackingPrior(seconds: 13.8, source: "the mount's spec sheet (community)"));
      expect(find.textContaining("from the mount's spec sheet (community); the first run measures it"),
          findsOneWidget);
    });

    testWidgets('#1264 a guided rig gets no unguided line', (tester) async {
      await pumpAdvisor(tester,
          guider: const GuiderStatus(
              name: 'OpenAstro Guider',
              connectionState: GuiderConnectionState.connected,
              runtimeState: GuiderRuntimeState.guiding),
          tracking: TrackingCalibration(
              ceilingSeconds: 45,
              measuredUtc: DateTime.utc(2026, 10, 11),
              source: 'measured'));
      expect(find.textContaining('Unguided'), findsNothing);
    });

    testWidgets('#1140 P2 a fitted sky-model k for the filter\'s kind moves the suggested exposure', (tester) async {
      await pumpAdvisor(tester, filterName: 'Ha 7nm');
      final spec = tester.widget<Text>(find.textContaining('Suggested exposure:')).data!;
      await tester.pumpWidget(const SizedBox());
      await pumpAdvisor(tester, filterName: 'Ha 7nm', skyModel: SkyModelCalibration(
        fittedUtc: DateTime.utc(2026, 10, 13), framesConsidered: 9,
        filters: const [SkyModelFilterCalibration(kind: 'ha', bin: 1, k: 0.5, frameCount: 9, passed: true)]));
      final fitted = tester.widget<Text>(find.textContaining('Suggested exposure:')).data!;
      expect(fitted, isNot(spec), reason: 'the advisor read the calibration, not the spec-sheet model');
      // A k for another kind, or one that failed the gate, leaves the figure alone.
      await tester.pumpWidget(const SizedBox());
      await pumpAdvisor(tester, filterName: 'Ha 7nm', skyModel: SkyModelCalibration(
        fittedUtc: DateTime.utc(2026, 10, 13), framesConsidered: 9,
        filters: const [SkyModelFilterCalibration(kind: 'ha', bin: 1, k: 0.5, frameCount: 9, passed: false, note: 'scatter')]));
      expect(tester.widget<Text>(find.textContaining('Suggested exposure:')).data!, spec);
    });

    testWidgets('#1140 the noise-tolerance knob moves the suggested exposure', (tester) async {
      await pumpAdvisor(tester, filterName: 'Ha 7nm');
      final at5 = tester.widget<Text>(find.textContaining('Suggested exposure:')).data!;
      await tester.pumpWidget(const SizedBox());
      await pumpAdvisor(tester, filterName: 'Ha 7nm', noiseTolerancePct: 2);
      final at2 = tester.widget<Text>(find.textContaining('Suggested exposure:')).data!;
      expect(at2, isNot(at5), reason: 'the advisor read the pref, not the 5 % default');
    });

    testWidgets('renders the figure, filter and attribution from local math',
        (tester) async {
      await pumpAdvisor(tester, filterName: 'Ha 7nm');
      expect(find.textContaining('Suggested exposure:'), findsOneWidget);
      expect(find.textContaining('read noise'), findsWidgets);
      expect(find.textContaining('For filter "Ha 7nm"'), findsOneWidget);
      expect(find.textContaining('Dr. Robin Glover'), findsOneWidget,
          reason: 'the attribution is a condition of the permission');
    });

    testWidgets('#1532 the advisor shows and applies the length a plan starts at, and names the limit', (tester) async {
      await pumpAdvisor(tester, filterName: 'L');
      expect(find.text('Suggested exposure: 30 s per sub'), findsOneWidget);
      expect(find.text("30 s is Ara's shortest sub, and your sky needs less."), findsOneWidget);
      await tester.tap(find.text('Apply'));
      await tester.pump();
      expect(nodeAt(container.read(sequenceEditorProvider)!.body, [1])!['ExposureTime'], 30.0);

      await tester.pumpWidget(const SizedBox());
      await pumpAdvisor(tester, filterName: 'Ha 7nm', site: const TestSiteSettings(bortleClass: 1));
      expect(find.text('Suggested exposure: 10 min per sub'), findsOneWidget);
      expect(find.text("10 min is Ara's longest sub, and a longer one would have less noise."), findsOneWidget);
      expect(find.textContaining('swamps'), findsNothing, reason: 'read noise still counts at the limit');
    });

    testWidgets('Apply writes ONLY ExposureTime, matching the plan\'s suggestion',
        (tester) async {
      await pumpAdvisor(tester, filterName: 'Ha 7nm');
      final before = container.read(sequenceEditorProvider)!.body;

      await tester.tap(find.text('Apply'));
      await tester.pump();

      // The expected figure comes from the SAME inputs the advisor uses.
      final expected = container
          .read(suggestedSubInputsProvider)
          .of(filterName: 'Ha 7nm')
          .seconds;

      final after = container.read(sequenceEditorProvider)!.body;
      final exposure = nodeAt(after, [1])!;
      expect(exposure['ExposureTime'], expected,
          reason: 'a plain double — NINA-valid');
      expect(exposure['Gain'], 100, reason: 'sibling fields untouched');
      expect(exposure[r'$type'], takeExposureType, reason: 'no \$type churn');
      expect(nodeAt(after, [0]), nodeAt(before, [0]),
          reason: 'other nodes untouched');
    });

    testWidgets('a collapsed window renders the saturation-limited warning',
        (tester) async {
      // Huge read noise over a tiny well: floor >> ceiling.
      await pumpAdvisor(tester,
          electronics: const TestCameraElectronics(
              readNoiseE: 100, fullWellE: 500, quantumEfficiencyPeak: 0.8));
      expect(find.textContaining('longer subs just saturate'), findsOneWidget);
      expect(find.text('Apply'), findsOneWidget); // still applicable
    });

    testWidgets('unset electronics render the generic-defaults hint',
        (tester) async {
      await pumpAdvisor(tester, electronics: const TestCameraElectronics());
      expect(find.textContaining('generic defaults for'), findsOneWidget);
      expect(find.textContaining('read noise'), findsWidgets);
    });

    testWidgets(
      'camera electronics not loaded: the advisor plans with unset electronics, never a saved value',
      (tester) async {
        await pumpAdvisor(tester, electronics: null);
        expect(container.read(cameraElectronicsProvider).value, isNull);
        expect(find.textContaining('generic defaults for'), findsOneWidget);
      },
    );

    testWidgets('filter set not loaded: the advisor names no filter and offers '
        'no Apply', (tester) async {
      await pumpAdvisor(tester, filterName: 'Ha 7nm', filterSet: null);
      expect(container.read(filterSetProvider).value, isNull);
      expect(find.textContaining('The filter set is not loaded'), findsOneWidget);
      expect(find.text('Open filter set'), findsOneWidget);
      expect(find.text('Apply'), findsNothing);
    });

    testWidgets('a step that names no filter: broadband on a rig with several, and it says so', (tester) async {
      await pumpAdvisor(tester);
      expect(find.text('Suggested exposure: 30 s per sub'), findsOneWidget);
      expect(find.textContaining('generic defaults for filter bandwidth'), findsOneWidget);

      await tester.pumpWidget(const SizedBox());
      await pumpAdvisor(tester, filterSet: FilterSetSettings(filters: [_rigFilters.filters.first]));
      expect(find.text('Suggested exposure: 30 s per sub'), findsNothing, reason: 'the one filter is 7 nm');
      expect(find.textContaining('generic defaults'), findsNothing);
    });

    testWidgets('Retry reads from the rig what is not in', (tester) async {
      final rig = FakeSectionRig({
        ...rigDefaults,
        'filter-set': {
          'filters': [
            {'name': 'Ha 7nm', 'kind': 'ha', 'bandwidth_nm': 7},
          ],
        },
      })..failGet.add('filter-set');
      Future<void> answered() async {
        for (var i = 0; i < 10; i++) {
          await tester.runAsync(() => Future<void>.delayed(Duration.zero));
          await tester.pump(const Duration(milliseconds: 10));
        }
      }

      await pumpAdvisor(tester, filterName: 'Ha 7nm', filterSet: null, api: rig.api());
      await answered();
      expect(find.textContaining('The filter set is not loaded'), findsOneWidget);
      rig.failGet.clear();
      await tester.tap(find.text('Retry'));
      await answered();
      expect(find.textContaining('Suggested exposure:'), findsOneWidget);
      expect(find.text('For filter "Ha 7nm"'), findsOneWidget);
    });

    testWidgets('a target position renders the local star line',
        (tester) async {
      await pumpAdvisor(tester,
          filterName: 'Ha 7nm',
          targetPosition: (raDeg: 83.822, decDeg: -5.391));
      expect(find.textContaining('stars/sub'), findsOneWidget);
    });

    testWidgets('no target → no star line', (tester) async {
      await pumpAdvisor(tester, filterName: 'Ha 7nm');
      expect(find.textContaining('stars/sub'), findsNothing);
    });

    testWidgets('an unknown filter shows the actionable detail quietly',
        (tester) async {
      await pumpAdvisor(tester, filterName: 'Filter 9');
      expect(find.textContaining("Unknown filter 'Filter 9'"), findsOneWidget);
      expect(find.text('Open filter set'), findsOneWidget);
      expect(find.text('Apply'), findsNothing);
    });

    testWidgets("a wheel name of the same kind finds the planning filter",
        (tester) async {
      // AlpacaBridge / custom spellings of the set's 'Ha 7nm' entry.
      for (final name in ['Hα', 'H-alpha', 'Ha']) {
        await pumpAdvisor(tester, filterName: name);
        expect(find.textContaining('Unknown filter'), findsNothing,
            reason: name);
        expect(find.text('Apply'), findsOneWidget, reason: name);
      }
    });

    testWidgets('an incomplete imaging train points at optics', (tester) async {
      await pumpAdvisor(tester,
          optics: const TestOpticsSettings(
              focalLengthMm: 0,
              reducerFactor: 1,
              sensorWidthPx: 0,
              sensorHeightPx: 0,
              pixelSizeUm: 0,
              apertureMm: 0));
      expect(find.textContaining('imaging train is incomplete'), findsOneWidget);
      expect(find.text('Open optics'), findsOneWidget);
      expect(find.text('Apply'), findsNothing);
    });
  });
}

// ── Seeded-notifier doubles + the reference rig ──────────────────────────────

const _rigOptics = TestOpticsSettings(
    focalLengthMm: 250,
    reducerFactor: 1.0,
    sensorWidthPx: 6248,
    sensorHeightPx: 4176,
    pixelSizeUm: 3.76,
    apertureMm: 51);
const _rigElectronics = TestCameraElectronics(
    sensorName: 'IMX571',
    readNoiseE: 1.5,
    fullWellE: 51000,
    quantumEfficiencyPeak: 0.8);
class _SeededSkyModel extends SkyModelCalibrationNotifier {
  _SeededSkyModel(this._v);
  final SkyModelCalibration? _v;
  @override
  Future<SkyModelCalibration?> build() async => _v;
}

const _rigFilters = FilterSetSettings(filters: [
  PlanningFilter(name: 'Ha 7nm', kind: FilterKind.ha, bandwidthNm: 7),
  PlanningFilter(name: 'L', kind: FilterKind.l, bandwidthNm: 0),
]);
const _rigSite = TestSiteSettings(
    siteName: 'test',
    latitudeDeg: 34,
    longitudeDeg: -84,
    bortleClass: 6,
    typicalSeeingArcsec: 2.5);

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

class _SeededSite extends SiteSettingsNotifier {
  _SeededSite(this._v);
  final SiteSettings _v;
  @override
  LoadedSection<SiteSettings> build() =>
      LoadedSection(value: _v, source: SectionSource.rig);
}

class _SeededGuider extends GuiderStatusNotifier {
  _SeededGuider(this._v);
  final GuiderStatus? _v;
  @override
  Future<GuiderStatus?> build() async => _v;
}

class _SeededTracking extends TrackingCalibrationNotifier {
  _SeededTracking(this._v);
  final TrackingCalibration? _v;
  @override
  Future<TrackingCalibration?> build() async => _v;
}

class _SeededPrefs extends PlanningPrefsNotifier {
  _SeededPrefs(this._v);
  final PlanningPrefs _v;
  @override
  PlanningPrefs build() => _v;
}

