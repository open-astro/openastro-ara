import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:openastroara/models/sequence/imaging_run_body.dart';
import 'package:openastroara/models/sequence/instruction_catalog.dart';
import 'package:openastroara/models/sequence/nina_dom.dart';
import 'package:openastroara/models/sequence/sequence_summary.dart';
import 'package:openastroara/models/sky_model_calibration.dart';
import 'package:openastroara/state/planning/sky_model_calibration_state.dart';
import 'package:openastroara/state/profile_management_state.dart'
    show profileApiProvider;
import 'package:openastroara/state/sequencer/sequence_editor_state.dart';
import 'package:openastroara/state/sequencer/sequence_list_state.dart';
import 'package:openastroara/state/settings/camera_electronics_state.dart';
import 'package:openastroara/state/settings/filter_set_state.dart';
import 'package:openastroara/state/settings/loaded_section.dart';
import 'package:openastroara/state/settings/optics_settings_state.dart';
import 'package:openastroara/widgets/sequencer/optimal_sub_advisor.dart'
    show filterNameForExposure;
import 'package:openastroara/widgets/sequencer/sub_length_strip.dart';

import '../../support/fake_section_rig.dart';
import '../../support/imaging_sections.dart';
import '../../support/settings_values.dart';
import '../../support/sub_length_rig.dart';

/// The Run tab's line about subs outside the useful range (#1532).

class _Filters extends FilterSetNotifier {
  _Filters(this.set);
  final FilterSetSettings set;
  @override
  LoadedSection<FilterSetSettings> build() =>
      LoadedSection(value: set, source: SectionSource.rig);
}

/// A one-shot-colour camera with a dual-band filter: no plan to choose.
const _dualBand = FilterSetSettings(
  filters: [PlanningFilter(name: 'Duo', kind: FilterKind.duo, bandwidthNm: 7)],
);

/// The camera as it reports itself: no read noise.
const _noReadNoise = TestCameraElectronics(
  fullWellE: 50000,
  electronsPerAdu: 0.8,
);

class _RunState extends SequenceRunStateNotifier {
  _RunState(this.run);
  final SequenceRunState? run;
  @override
  Future<SequenceRunStateInfo?> build() async => run == null
      ? null
      : SequenceRunStateInfo(sequenceId: 's', runId: 'r', state: run!);
}

/// A run with an L and an Hα loop, as the app makes it.
Map<String, dynamic> _body({required double l, required double ha}) =>
    buildImagingRunBody(
      raDeg: 10.68,
      decDeg: 41.27,
      targetName: 'M 31',
      exposureSeconds: 60,
      gain: 100,
      offset: 50,
      frameCount: 10,
      filterPlan: [
        FilterPlanStep(filterName: 'L', exposureSeconds: l, frameCount: 10),
        FilterPlanStep(filterName: 'Ha', exposureSeconds: ha, frameCount: 10),
      ],
    );

/// [node] with every exposure of [seconds] taking [type] frames.
Map<String, dynamic> _asType(
  Map<String, dynamic> node,
  double seconds,
  String type,
) => {
  ...withChildren(node, [
    for (final c in childrenOf(node)) _asType(c, seconds, type),
  ]),
  if (node['ExposureTime'] == seconds) 'ImageType': type,
};

Future<void> _pumpStrip(WidgetTester tester, ProviderContainer container) =>
    tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: Scaffold(body: SubLengthStrip())),
      ),
    );

/// The telescope, the camera and the filters of sub_length_rig.dart, on a rig
/// that still has to be asked.
FakeSectionRig _rig() => FakeSectionRig({
  ...rigDefaults,
  'optics': {
    ...rigDefaults['optics']!,
    'focal_length_mm': 447,
    'pixel_size_um': 3.76,
    'aperture_mm': 91,
    'sensor_width_px': 6248,
    'sensor_height_px': 4176,
  },
  'camera-electronics': {
    ...rigDefaults['camera-electronics']!,
    'read_noise_e': 1.5,
    'full_well_e': 50000,
    'electrons_per_adu': 0.8,
    'quantum_efficiency_peak': 0.8,
  },
  'filter-set': {
    'filters': [
      {'name': 'L', 'kind': 'l', 'bandwidth_nm': 100},
      {'name': 'Ha', 'kind': 'ha', 'bandwidth_nm': 7},
    ],
  },
});

/// Answers after the settings did.
class _SlowSkyModel extends SkyModelCalibrationNotifier {
  _SlowSkyModel(this.k);
  final double k;
  @override
  Future<SkyModelCalibration?> build() async {
    await Future<void>.delayed(const Duration(milliseconds: 200));
    return SkyModelCalibration(
      fittedUtc: DateTime.utc(2026),
      framesConsidered: 9,
      filters: [
        SkyModelFilterCalibration(
          kind: 'ha',
          bin: 1,
          k: k,
          frameCount: 9,
          passed: true,
        ),
      ],
    );
  }
}

void main() {
  List<(String, double)> outside(Map<String, dynamic> body) => [
    for (final (path: _, :row) in subsToCheck(body, subInputs()))
      (row.filterName, row.seconds),
  ];

  test('the light frames under the useful range, each judged by its own filter', () {
    expect(outside(_body(l: 60, ha: 60)), [('Ha', 60.0)]);
    expect(outside(_body(l: 5, ha: 130)), [('L', 5.0)]);
    expect(outside(_body(l: 30, ha: 600)), isEmpty);
  });

  test('darks and flats have no sky to be short for', () {
    final body = _body(l: 5, ha: 60);
    expect(outside(body), hasLength(2), reason: 'precondition');
    expect(outside(_asType(body, 5, 'DARK')), [('Ha', 60.0)]);
  });

  test('a step without a filter is judged only when the rig has one', () {
    final body = buildImagingRunBody(
      raDeg: 10.68,
      decDeg: 41.27,
      exposureSeconds: 5,
      frameCount: 10,
    );
    List<double> check(FilterSetSettings? set) => [
      for (final (path: _, :row) in subsToCheck(
        body,
        subInputs(filterSet: set),
      ))
        row.seconds,
    ];
    expect(check(FilterSetSettings(filters: [subFilters.filters.first])), [5.0]);
    expect(check(subFilters), isEmpty);
  });

  test('no length is short by the read noise of a typical camera', () {
    // 130 s is what Ara takes once this camera's 1.5 e- are entered.
    final body = _body(l: 5, ha: 130);
    expect(subsToCheck(body, subInputs(electronics: _noReadNoise)), isEmpty);
    expect(subsToCheck(body, subInputs()), hasLength(1), reason: 'the L');
    // With mono filters the plan chooser said it.
    expect(
      subsForTypicalCamera(
        _body(l: 30, ha: 600),
        subInputs(electronics: _noReadNoise),
      ),
      isEmpty,
    );
  });

  test('without the optics only the default exposure is a length to look at', () {
    List<(String, double)> check(OpticsSettings? optics) => [
      for (final (path: _, :row) in subsToCheck(
        _body(l: 5, ha: 60),
        subInputs(optics: optics),
      ))
        (row.filterName, row.seconds),
    ];
    expect(check(const TestOpticsSettings()), [('L', 5.0)]);
    expect(check(null), isEmpty, reason: 'not loaded yet: nothing to do about it');
  });

  Future<ProviderContainer> show(
    WidgetTester tester,
    Map<String, dynamic> body, {
    SequenceRunState? run,
    CameraElectronics electronics = subElectronics,
    FilterSetSettings filters = subFilters,
  }) async {
    final c = ProviderContainer(
      overrides: [
        ...subLengthRig(electronics: electronics),
        imagingDefaultsFromRig(const TestImagingDefaults()),
        filterSetProvider.overrideWith(() => _Filters(filters)),
        sequenceRunStateProvider.overrideWith(() => _RunState(run)),
      ],
    );
    addTearDown(c.dispose);
    c
        .read(sequenceEditorProvider.notifier)
        .load(SequenceDetail(id: 's', name: 's', body: body));
    await _pumpStrip(tester, c);
    await tester.pumpAndSettle();
    return c;
  }

  testWidgets('a short sub is said in a line, and Show opens its step; the plan stays as it is', (tester) async {
    final body = _body(l: 60, ha: 60);
    final c = await show(tester, body);
    expect(
      find.text('Ha: 1 min is short for this sky and adds noise.'),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const Key('sub-length-show')));
    await tester.pumpAndSettle();
    final editor = c.read(sequenceEditorProvider)!;
    final step = nodeAt(editor.body, editor.selectedPath!)!;
    expect(step[r'$type'], takeExposureType);
    expect(filterNameForExposure(editor.body, editor.selectedPath!), 'Ha');
    expect(editor.isDirty, isFalse);
  });

  testWidgets('at large text in a small window the whole line can be read', (tester) async {
    tester.view
      ..physicalSize = const Size(700, 700)
      ..devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await show(
      tester,
      buildImagingRunBody(
        raDeg: 10.68,
        decDeg: 41.27,
        exposureSeconds: 600,
        frameCount: 10,
      ),
      electronics: _noReadNoise,
      filters: _dualBand,
    );
    final line = tester.renderObject<RenderParagraph>(
      find.descendant(
        of: find.textContaining('typical camera'),
        matching: find.byType(RichText),
      ),
    );
    expect(line.size.height, greaterThan(60), reason: 'more than two lines');
    expect(line.didExceedMaxLines, isFalse);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a rig with no filters to choose from says here that its lengths are for a typical camera', (tester) async {
    Map<String, dynamic> body(double seconds) => buildImagingRunBody(
      raDeg: 10.68,
      decDeg: 41.27,
      exposureSeconds: seconds,
      frameCount: 10,
    );
    final strip = find.byKey(const Key('sub-length-strip'));
    final c = await show(
      tester,
      body(600),
      electronics: _noReadNoise,
      filters: _dualBand,
    );
    expect(
      find.text(
        "Suggested lengths are for a typical camera. Set your camera's read "
        'noise in Settings for better ones.',
      ),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const Key('sub-length-show')));
    await tester.pumpAndSettle();
    final editor = c.read(sequenceEditorProvider)!;
    expect(
      nodeAt(editor.body, editor.selectedPath!)![r'$type'],
      takeExposureType,
    );

    // The user's own length, and a camera with its read noise.
    await tester.pumpWidget(const SizedBox());
    await show(
      tester,
      body(130),
      electronics: _noReadNoise,
      filters: _dualBand,
    );
    expect(strip, findsNothing);
    await tester.pumpWidget(const SizedBox());
    await show(tester, body(130), filters: _dualBand);
    expect(strip, findsNothing);
  });

  testWidgets('no line is false while the settings come in, and it is there without another page having read them', (tester) async {
    Future<Set<String>> lines(
      Map<String, dynamic> body,
      FakeSectionRig rig, {
      double skyK = 1,
    }) async {
      final c = ProviderContainer(
        overrides: [
          profileApiProvider.overrideWithValue(rig.api()),
          skyModelCalibrationProvider.overrideWith(() => _SlowSkyModel(skyK)),
          sequenceRunStateProvider.overrideWith(() => _RunState(null)),
        ],
      );
      addTearDown(c.dispose);
      c
          .read(sequenceEditorProvider.notifier)
          .load(SequenceDetail(id: 's', name: 's', body: body));
      expect(c.read(filterSetProvider).value, isNull);
      expect(c.read(cameraElectronicsProvider).value, isNull);
      await _pumpStrip(tester, c);
      final said = <String>{};
      for (var i = 0; i < 40; i++) {
        final strip = find.byKey(const Key('sub-length-strip'));
        if (strip.evaluate().isNotEmpty) {
          said.add(
            tester
                .widget<Text>(
                  find.descendant(of: strip, matching: find.byType(Text)).first,
                )
                .data!,
          );
        }
        await tester.runAsync(() => Future<void>.delayed(Duration.zero));
        await tester.pump(const Duration(milliseconds: 10));
      }
      await tester.pumpWidget(const SizedBox());
      return said;
    }

    // 5 s is the rig's default exposure too.
    expect(await lines(_body(l: 5, ha: 5), _rig()), {
      'L, Ha: 5 s is short for this sky and adds noise.',
    });
    // In range for this camera; short for a generic one, which has more noise.
    expect(await lines(_body(l: 30, ha: 130), _rig()), isEmpty);
    // The rig measured twice as much sky as the model has, so less is enough.
    expect(await lines(_body(l: 30, ha: 80), _rig(), skyK: 2), isEmpty);
    expect(await lines(_body(l: 30, ha: 80), _rig()), {
      'Ha: 80 s is short for this sky and adds noise.',
    });
    for (final section in ['camera-electronics', 'filter-set']) {
      expect(
        await lines(_body(l: 5, ha: 5), _rig()..failGet.add(section)),
        isEmpty,
        reason: 'no answer for $section',
      );
    }
  });

  testWidgets('no line for a plan in range, and none during a run', (tester) async {
    await show(tester, _body(l: 60, ha: 130));
    expect(find.byKey(const Key('sub-length-strip')), findsNothing);
    await tester.pumpWidget(const SizedBox());
    await show(tester, _body(l: 60, ha: 60), run: SequenceRunState.running);
    expect(find.byKey(const Key('sub-length-strip')), findsNothing);
  });
}
