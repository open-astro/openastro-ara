import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:openastroara/models/sequence/imaging_run_body.dart';
import 'package:openastroara/models/sequence/instruction_catalog.dart';
import 'package:openastroara/models/sequence/nina_dom.dart';
import 'package:openastroara/models/sequence/sequence_summary.dart';
import 'package:openastroara/state/sequencer/sequence_editor_state.dart';
import 'package:openastroara/state/sequencer/sequence_list_state.dart';
import 'package:openastroara/state/settings/filter_set_state.dart';
import 'package:openastroara/state/settings/loaded_section.dart';
import 'package:openastroara/state/settings/optics_settings_state.dart';
import 'package:openastroara/widgets/sequencer/optimal_sub_advisor.dart'
    show filterNameForExposure;
import 'package:openastroara/widgets/sequencer/sub_length_strip.dart';

import '../../support/imaging_sections.dart';
import '../../support/settings_values.dart';
import '../../support/sub_length_rig.dart';

/// The Run tab's line about subs outside the useful range (#1532).

class _Filters extends FilterSetNotifier {
  @override
  LoadedSection<FilterSetSettings> build() =>
      const LoadedSection(value: subFilters, source: SectionSource.rig);
}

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
  }) async {
    final c = ProviderContainer(
      overrides: [
        ...subLengthRig(),
        imagingDefaultsFromRig(const TestImagingDefaults()),
        filterSetProvider.overrideWith(_Filters.new),
        sequenceRunStateProvider.overrideWith(() => _RunState(run)),
      ],
    );
    addTearDown(c.dispose);
    c
        .read(sequenceEditorProvider.notifier)
        .load(SequenceDetail(id: 's', name: 's', body: body));
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: c,
        child: const MaterialApp(home: Scaffold(body: SubLengthStrip())),
      ),
    );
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

  testWidgets('no line for a plan in range, and none during a run', (tester) async {
    await show(tester, _body(l: 60, ha: 130));
    expect(find.byKey(const Key('sub-length-strip')), findsNothing);
    await tester.pumpWidget(const SizedBox());
    await show(tester, _body(l: 60, ha: 60), run: SequenceRunState.running);
    expect(find.byKey(const Key('sub-length-strip')), findsNothing);
  });
}
