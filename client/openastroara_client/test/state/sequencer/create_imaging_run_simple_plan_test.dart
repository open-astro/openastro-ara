import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:openastroara/models/sequence/imaging_run_body.dart';
import 'package:openastroara/models/sequence/instruction_catalog.dart';
import 'package:openastroara/services/sequence_api.dart';
import 'package:openastroara/state/sequencer/create_imaging_run.dart';
import 'package:openastroara/state/sequencer/sequence_list_state.dart';
import 'package:openastroara/models/focuser_status.dart';
import 'package:openastroara/state/equipment/focuser_state.dart';
import 'package:openastroara/state/settings/autofocus_settings_state.dart';
import 'package:openastroara/state/settings/imaging_defaults_state.dart';
import 'package:openastroara/state/settings/loaded_section.dart';
import 'package:openastroara/models/guider_status.dart';
import 'package:openastroara/state/guider/guider_state.dart';
import 'package:openastroara/state/settings/camera_electronics_state.dart';
import 'package:openastroara/state/settings/filter_set_state.dart';
import 'package:openastroara/state/settings/phd2_settings_state.dart';

import '../../support/fake_section_rig.dart' show rigDefaults;
import '../../support/section_load.dart';
import '../../support/imaging_sections.dart';
import '../../support/settings_values.dart';
import '../../support/sub_length_rig.dart';

/// Simple Mode's Run hands createImagingRun a finished plan: no plan chooser,
/// its own sub length and frame count, and a run of its own even with a
/// sequence open (no append).

class _SeqClient implements SequenceClient {
  final bodies = <Map<String, dynamic>>[];
  @override
  Future<String> create(
    String name,
    Map<String, dynamic> body, {
    String? description,
    String? idempotencyKey,
  }) async {
    bodies.add(body);
    return 'seq-${bodies.length}';
  }

  @override
  void close() {}
  // Any append path (run state, detail, update) is a failure here.
  @override
  void noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('${invocation.memberName}');
}

// A rig with a focuser: the temperature trigger is gated on one.
class _Focuser extends FocuserNotifier {
  @override
  Future<FocuserStatus?> build() async =>
      FocuserStatus.fromJson({'device_id': 'd', 'name': 'EAF', 'state': 'connected'});
}

// A rig the daemon reports a guider on.
class _Guider extends GuiderStatusNotifier {
  @override
  Future<GuiderStatus?> build() async => GuiderStatus.fromJson({
    'device_id': 'g',
    'name': 'PHD2',
    'state': 'connected',
    'runtime': {'state': 'stopped'},
  });
}

// The guider settings as the rig's copy.
class _RigPhd2 extends Phd2SettingsNotifier {
  @override
  LoadedSection<Phd2Settings> build() =>
      LoadedSection(value: const TestPhd2Settings(), source: SectionSource.rig);
}

// A one-shot-colour rig: no filter to choose, so nobody is asked.
class _Osc extends FilterSetNotifier {
  @override
  LoadedSection<FilterSetSettings> build() => LoadedSection(
    value: const FilterSetSettings(
      filters: [PlanningFilter(name: 'L-eXtreme', kind: FilterKind.duo, bandwidthNm: 7)],
    ),
    source: SectionSource.rig,
  );
}

// An LRGB filter set: the plan chooser has a real choice to offer.
class _Lrgb extends FilterSetNotifier {
  @override
  LoadedSection<FilterSetSettings> build() => LoadedSection(
    value: const FilterSetSettings(filters: [
      PlanningFilter(name: 'L', kind: FilterKind.l, bandwidthNm: 0),
      PlanningFilter(name: 'R', kind: FilterKind.r, bandwidthNm: 0),
      PlanningFilter(name: 'G', kind: FilterKind.g, bandwidthNm: 0),
      PlanningFilter(name: 'B', kind: FilterKind.b, bandwidthNm: 0),
    ]),
    source: SectionSource.rig,
  );
}

Future<ImagingRunResult?> _run(
  WidgetTester tester,
  ProviderContainer container, {
  List<FilterPlanStep>? filterPlan,
  double? exposureSeconds,
  int? frameCount,
}) async {
  ImagingRunResult? result;
  var done = false;
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        home: Scaffold(
          body: Consumer(
            builder: (context, ref, _) => ElevatedButton(
              onPressed: () => createImagingRun(
                ref,
                raDeg: 10.68,
                decDeg: 41.27,
                targetName: 'M31',
                jumpToRun: false,
                appendToOpen: false,
                filterPlan: filterPlan,
                exposureSeconds: exposureSeconds,
                frameCount: frameCount,
              ).then((r) {
                result = r;
                done = true;
              }),
              child: const Text('go'),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('go'));
  for (var i = 0; i < 20 && !done; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
  expect(done, isTrue, reason: 'createImagingRun must finish');
  return result;
}

void main() {
  late _SeqClient seq;
  late ProviderContainer container;

  setUp(() {
    seq = _SeqClient();
    container = ProviderContainer(
      overrides: [...imagingSectionsFromRig(), sequenceApiProvider.overrideWith((ref) => seq)],
    );
    // A sequence is open: Simple Mode's run must not join it.
    container.read(selectedSequenceIdProvider.notifier).select('open-one');
  });
  tearDown(() => container.dispose());

  testWidgets('a given filter plan becomes a fresh run with one loop per filter', (
    tester,
  ) async {
    final r = await _run(
      tester,
      container,
      filterPlan: const [
        FilterPlanStep(filterName: 'L', exposureSeconds: 300, frameCount: 40),
        FilterPlanStep(filterName: 'R', exposureSeconds: 180, frameCount: 20),
      ],
    );
    expect(r?.appended, isFalse);
    expect(r?.sequenceId, 'seq-1');
    expect(seq.bodies, hasLength(1));
    final json = jsonEncode(seq.bodies.single);
    expect(json, contains('"L Imaging"'));
    expect(json, contains('"R Imaging"'));
    expect(json, contains('"ExposureTime":300.0'));
    expect(json, contains('"Iterations":40'));
    expect(json, contains('"ExposureTime":180.0'));
  });

  testWidgets('without a plan the given sub length and frame count are used', (
    tester,
  ) async {
    await _run(tester, container, exposureSeconds: 120, frameCount: 30);
    final json = jsonEncode(seq.bodies.single);
    expect(json, contains('"ExposureTime":120.0'));
    expect(json, contains('"Iterations":30'));
  });

  group('#1532 the sub of a run that nobody was asked about', () {
    Future<Map<String, dynamic>> loop(
      WidgetTester tester,
      List<Override> rig, {
      double? exposureSeconds,
    }) async {
      container.dispose();
      container = ProviderContainer(
        overrides: [
          ...rig,
          ...imagingSectionsFromRig(
            defaults: const TestImagingDefaults(
              defaultExposure: Duration(seconds: 300),
            ),
          ),
          filterSetProvider.overrideWith(_Osc.new),
          sequenceApiProvider.overrideWith((ref) => seq),
        ],
      );
      await _run(tester, container, exposureSeconds: exposureSeconds);
      Map<String, dynamic>? found;
      void walk(Object? node) {
        if (node is Map<String, dynamic>) {
          if (node[r'$type'] == takeExposureType) found = node;
          node.values.forEach(walk);
        } else if (node is List) {
          node.forEach(walk);
        }
      }

      walk(seq.bodies.last);
      return found!;
    }

    testWidgets('a one-shot-colour rig with optics set gets the recommended sub', (tester) async {
      final frame = await loop(tester, subLengthRig());
      expect(frame['ExposureTime'], 130.0);
    });

    testWidgets('a rig without its optics gets the default exposure', (tester) async {
      final frame = await loop(
        tester,
        subLengthRig(optics: const TestOpticsSettings()),
      );
      expect(frame['ExposureTime'], 300.0);
    });

    testWidgets('a length that was given stays', (tester) async {
      final frame = await loop(tester, subLengthRig(), exposureSeconds: 45);
      expect(frame['ExposureTime'], 45.0);
    });

    testWidgets('the log has the length used beside the recommended one, and the sky', (tester) async {
      Future<String> logged(CameraElectronics camera) async {
        final log = <String>[];
        final print = debugPrint;
        debugPrint = (line, {wrapWidth}) => log.add('$line');
        try {
          await loop(
            tester,
            subLengthRig(electronics: camera),
            exposureSeconds: 45,
          );
        } finally {
          debugPrint = print;
        }
        return log.singleWhere((l) => l.contains('suggested'));
      }

      expect(
        await logged(subElectronics),
        allOf(
          contains('sub 45.0 s, suggested 130.0 s (recommended 12'),
          contains('Bortle 6, sky 0.'),
          isNot(contains('assumed')),
        ),
      );
      expect(
        await logged(
          const TestCameraElectronics(
            fullWellE: 50000,
            quantumEfficiencyPeak: 0.8,
          ),
        ),
        contains(', assumed read_noise_e)'),
      );
    });
  });

  testWidgets('#1532 Basic in the plan chooser is the default exposure', (tester) async {
    container.dispose();
    container = ProviderContainer(
      overrides: [
        ...subLengthRig(),
        ...imagingSectionsFromRig(
          defaults: const TestImagingDefaults(
            defaultExposure: Duration(seconds: 300),
          ),
        ),
        filterSetProvider.overrideWith(_Lrgb.new),
        sequenceApiProvider.overrideWith((ref) => seq),
      ],
    );
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          home: Consumer(
            builder: (context, ref, _) => ElevatedButton(
              onPressed: () => createImagingRun(
                ref,
                raDeg: 10.68,
                decDeg: 41.27,
                targetName: 'M31',
                jumpToRun: false,
                appendToOpen: false,
              ),
              child: const Text('go'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('go'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Basic'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Basic'));
    await tester.pump();
    await tester.tap(find.text('Create run'));
    await tester.pumpAndSettle();
    expect(jsonEncode(seq.bodies.single), contains('"ExposureTime":300.0'));
  });

  testWidgets('what was typed in Settings and not saved stays out of the run', (
    tester,
  ) async {
    container.dispose();
    container = ProviderContainer(overrides: [
      ...imagingSectionsFromRig().skip(1),
      sequenceApiProvider.overrideWith((ref) => seq),
    ]);
    await tester.runAsync(
      () => loadSection(container, imagingDefaultsProvider, 'imaging-defaults'),
    );
    final section = container.read(imagingDefaultsProvider.notifier);
    const typed = Duration(seconds: 777);
    section.edit((d) => d.copyWith(defaultExposure: typed));

    await _run(tester, container, frameCount: 30);
    expect(jsonEncode(seq.bodies.single), contains('"ExposureTime":5.0'));
    expect(
      container.read(imagingDefaultsProvider).value!.defaultExposure,
      typed,
      reason: 'the page keeps it',
    );
  });

  testWidgets('connected with the imaging defaults not loaded from the rig, no run is built from the class defaults (ADR 0015)', (
    tester,
  ) async {
    container.dispose();
    container = ProviderContainer(
      overrides: [sequenceApiProvider.overrideWith((ref) => seq)],
    );
    // Autofocus is in; only the imaging defaults are missing.
    await tester.runAsync(
      () => loadSection(container, autofocusSettingsProvider, 'autofocus'),
    );
    Object? error;
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          home: Consumer(
            builder: (context, ref, _) => ElevatedButton(
              onPressed: () => createImagingRun(
                ref,
                raDeg: 10.68,
                decDeg: 41.27,
                targetName: 'M31',
                jumpToRun: false,
                appendToOpen: false,
                exposureSeconds: 120,
                frameCount: 30,
              ).catchError((Object e) {
                error = e;
                return null;
              }),
              child: const Text('go'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('go'));
    for (var i = 0; i < 20 && error == null; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(error, isA<SectionNotLoadedException>());
    expect(seq.bodies, isEmpty, reason: 'nothing reaches the rig');
  });

  testWidgets('connected with a guider and its settings not loaded, the '
      'create stops before the plan chooser with nothing sent', (tester) async {
    container.dispose();
    container = ProviderContainer(overrides: [
      ...imagingSectionsFromRig(),
      sequenceApiProvider.overrideWith((ref) => seq),
      guiderStatusProvider.overrideWith(_Guider.new),
      filterSetProvider.overrideWith(_Lrgb.new),
    ]);
    Object? error;
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          home: Consumer(
            builder: (context, ref, _) => ElevatedButton(
              onPressed: () => createImagingRun(
                ref,
                raDeg: 10.68,
                decDeg: 41.27,
                targetName: 'M31',
                jumpToRun: false,
                appendToOpen: false,
              ).catchError((Object e) {
                error = e;
                return null;
              }),
              child: const Text('go'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('go'));
    for (var i = 0; i < 20 && error == null; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(find.byType(Dialog), findsNothing, reason: 'no plan chooser');
    expect(error, isA<SectionNotLoadedException>());
    expect(seq.bodies, isEmpty, reason: 'nothing reaches the rig');
  });

  testWidgets('connected with a guider, a run is built with the unguided '
      'section not loaded (a guided run never reads it)', (tester) async {
    container.dispose();
    container = ProviderContainer(overrides: [
      ...imagingSectionsFromRig(unguided: null),
      sequenceApiProvider.overrideWith((ref) => seq),
      guiderStatusProvider.overrideWith(_Guider.new),
      phd2SettingsProvider.overrideWith(_RigPhd2.new),
    ]);
    final r = await _run(tester, container, exposureSeconds: 120, frameCount: 30);
    expect(r?.sequenceId, 'seq-1');
    expect(jsonEncode(seq.bodies.single), contains(startGuidingType));
  });

  // The profile's refocus amounts (star size, temperature) reach the run, plan or not.
  for (final withPlan in [true, false]) {
    testWidgets('the profile\'s star-size and temperature refocus become the run\'s triggers (plan: $withPlan)', (
      tester,
    ) async {
      container.dispose();
      container = ProviderContainer(
        overrides: [
          ...imagingSectionsFromRig(),
          sequenceApiProvider.overrideWith((ref) => seq),
          focuserProvider.overrideWith(_Focuser.new),
        ],
      );
      await tester.runAsync(
        () => loadSection(container, autofocusSettingsProvider, 'autofocus', {
          ...rigDefaults['autofocus']!,
          'trigger_temp_delta_c': 1.5,
          'trigger_hfr_drift_pct': 12.0,
        }),
      );
      await _run(
        tester,
        container,
        filterPlan: withPlan
            ? const [FilterPlanStep(filterName: 'L', exposureSeconds: 300, frameCount: 40)]
            : null,
        exposureSeconds: withPlan ? null : 120,
        frameCount: withPlan ? null : 30,
      );
      final json = jsonEncode(seq.bodies.single);
      expect(json, contains('AutofocusAfterTemperatureChange'));
      expect(json, contains('"Amount":1.5'));
      expect(json, contains('AutofocusAfterHFRIncreaseTrigger'));
      expect(json, contains('"Amount":12.0'));
    });
  }
}
