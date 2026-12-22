import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:openastroara/l10n/app_localizations.dart';
import 'package:openastroara/l10n_delegates.dart';
import 'package:openastroara/models/equipment_device_status.dart';
import 'package:openastroara/models/filter_wheel_status.dart';
import 'package:openastroara/models/sequence/imaging_run_body.dart';
import 'package:openastroara/models/stats/stats_target.dart';
import 'package:openastroara/screens/simple/simple_night_plan.dart';
import 'package:openastroara/services/tonight_sky_api.dart';
import 'package:openastroara/state/equipment/filter_wheel_state.dart';
import 'package:openastroara/state/settings/filter_set_state.dart';
import 'package:openastroara/state/settings/loaded_section.dart';
import 'package:openastroara/state/simple_run_state.dart';
import 'package:openastroara/state/sky_atlas/planetarium_selection_state.dart';
import 'package:openastroara/state/sky_atlas/session_plan_state.dart';
import 'package:openastroara/state/sky_atlas/target_preview_state.dart';
import 'package:openastroara/state/sky_atlas/tonight_sky_state.dart';
import 'package:openastroara/state/stats/stats_targets_state.dart';
import 'package:openastroara/util/session_planner.dart';
import 'package:openastroara/widgets/sky_atlas/session_plan_dialog.dart';

import '../../support/imaging_sections.dart';

class _NoStats extends StatsTargetsNotifier {
  @override
  Future<List<StatsTarget>?> build() async => const [];
}

const _filters = [
  PlanningFilter(name: 'L', kind: FilterKind.l),
  PlanningFilter(name: 'R', kind: FilterKind.r),
  PlanningFilter(name: 'G', kind: FilterKind.g),
  PlanningFilter(name: 'B', kind: FilterKind.b),
  PlanningFilter(name: 'Ha', kind: FilterKind.ha),
  PlanningFilter(name: 'OIII', kind: FilterKind.oiii),
  PlanningFilter(name: 'SII', kind: FilterKind.sii),
];

class _Filters extends FilterSetNotifier {
  @override
  LoadedSection<FilterSetSettings> build() => LoadedSection(
    value: const FilterSetSettings(filters: _filters),
    source: SectionSource.rig,
  );
}

class _Wheel extends FilterWheelNotifier {
  @override
  Future<FilterWheelStatus?> build() async => FilterWheelStatus(
    deviceId: 'w',
    name: 'Wheel',
    connectionState: EquipmentConnectionState.connected,
    runtimeState: 'idle',
    currentSlot: 0,
    slots: const [],
  );
}

/// Simple's plan, as Add to queue fills it: the picked target and its rows.
class _Queue extends SimpleRunNotifier {
  final added = <(String, List<FilterPlanStep>)>[];

  @override
  SimpleRun build() => const SimpleRun();

  @override
  Future<bool> create({bool first = false, DateTime? startsAt}) async {
    added.add((
      ref.read(planetariumSelectionProvider)!.name,
      ref.read(simpleRunPlanProvider),
    ));
    return true;
  }
}

TonightSkyObject _object(
  String id,
  String name,
  double score,
  TonightFilterAdvice advice,
) => TonightSkyObject(
  id: id,
  name: name,
  type: 'HII',
  magnitude: 7,
  raDeg: 0,
  decDeg: 0,
  altitudeDeg: 50,
  maxAltitudeDeg: 80,
  // A dark window that covers any plannable night window.
  windowStartUtc: DateTime.now().toUtc().subtract(const Duration(hours: 12)),
  windowEndUtc: DateTime.now().toUtc().add(const Duration(hours: 36)),
  score: score,
  hoursFreeScore: score - 20,
  optimalSubS: 300,
  filterAdvice: advice,
);

final _sky = [
  _object('qm', 'Question Mark region', 90, TonightFilterAdvice.narrowband),
  _object('ros', 'Rosette Nebula', 85, TonightFilterAdvice.broadband),
  // The catalog's second row of the same nebula: planned once.
  _object('ros2', 'Rosette Nebula', 84, TonightFilterAdvice.broadband),
  _object('far', 'Far Galaxy', 40, TonightFilterAdvice.broadband),
];

List<Object> _overrides(_Queue queue) => [
  targetPreviewProvider.overrideWith((ref, key) async => null),
  statsTargetsProvider.overrideWith(_NoStats.new),
  tonightSkyAtProvider.overrideWith((ref, at) async => _sky),
  filterSetProvider.overrideWith(_Filters.new),
  filterWheelProvider.overrideWith(_Wheel.new),
  simpleRunProvider.overrideWith(() => queue),
  ...imagingSectionsFromRig(),
];

Future<ProviderContainer> _show(
  WidgetTester tester,
  Widget child,
  _Queue q,
) async {
  final container = ProviderContainer(overrides: _overrides(q).cast());
  addTearDown(container.dispose);
  tester.view.physicalSize = const Size(1024, 1400);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        localizationsDelegates: appLocalizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(body: child),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return container;
}

void main() {
  testWidgets(
    'Plan my night suggests what Standard\'s planner suggests, and adds it only on the button',
    (tester) async {
      // Standard's dialog, two targets.
      final standard = await _show(tester, const SessionPlanDialog(), _Queue());
      await tester.tap(find.text('2'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Plan it'));
      await tester.pumpAndSettle();
      final theirs = [
        for (final t in standard.read(sessionPlanProvider).plan!.targets)
          (t.object.name, t.startUtc, t.endUtc),
      ];
      expect(theirs, hasLength(2));

      // Simple's form, the same window and count, on a fresh app.
      final queue = _Queue();
      List<String>? added;
      final simple = await _show(
        tester,
        SingleChildScrollView(
          child: SimpleNightPlanForm(
            onClose: () {},
            onAdded: (names, _) => added = names,
          ),
        ),
        queue,
      );
      await tester.tap(find.byKey(const Key('simple-night-plan-count-2')));
      await tester.pumpAndSettle();
      final mine = simple.read(sessionPlanProvider).plan!.targets;
      expect(
        [for (final t in mine) (t.object.name, t.startUtc, t.endUtc)],
        theirs,
        reason: 'both looks suggest the same targets and times',
      );
      expect(find.byKey(const Key('simple-night-plan-slot-0')), findsOneWidget);
      expect(find.byKey(const Key('simple-night-plan-slot-1')), findsOneWidget);
      expect(find.textContaining('Ha, OIII, SII · '), findsOneWidget);
      expect(queue.added, isEmpty, reason: 'nothing changes before the button');

      await tester.tap(find.text('Add both to the plan'));
      await tester.pumpAndSettle();
      expect(
        [for (final (name, _) in queue.added) name],
        [for (final t in mine) t.object.name],
      );
      // The narrowband slot takes Ha, OIII and SII at the planner's sub.
      final narrow = queue.added.firstWhere(
        (a) => a.$1 == 'Question Mark region',
      );
      expect([for (final s in narrow.$2) s.filterName], ['Ha', 'OIII', 'SII']);
      expect(narrow.$2.every((s) => s.exposureSeconds == 300), isTrue);
      expect(added, [for (final t in mine) t.object.name]);
    },
  );

  testWidgets('one nebula under two catalog rows takes one slot of the night', (tester) async {
    final simple = await _show(
      tester,
      SingleChildScrollView(
        child: SimpleNightPlanForm(onClose: () {}, onAdded: (_, _) {}),
      ),
      _Queue(),
    );
    await tester.tap(find.byKey(const Key('simple-night-plan-count-3')));
    await tester.pumpAndSettle();
    final names = [
      for (final t in simple.read(sessionPlanProvider).plan!.targets)
        t.object.name,
    ];
    expect(names, hasLength(3));
    expect(names.where((n) => n == 'Rosette Nebula'), hasLength(1));
  });

  test('a slot becomes rows: the planner\'s frames shared by the filters', () {
    final slot = SessionPlanTarget(
      object: _sky.first,
      startUtc: DateTime.utc(2026, 12, 17, 22),
      endUtc: DateTime.utc(2026, 12, 18, 1),
      hours: 3,
      subSeconds: 300,
      subCount: 31,
    );
    final rows = simpleNightPlanSteps(
      slot,
      const SessionOverheads(),
      _filters,
      60,
    );
    expect([for (final r in rows) r.filterName], ['Ha', 'OIII', 'SII']);
    expect([for (final r in rows) r.frameCount], [10, 10, 10]);
    expect(rows.every((r) => r.exposureSeconds == 300), isTrue);
    final osc = simpleNightPlanSteps(
      slot,
      const SessionOverheads(),
      _filters,
      60,
      canChangeFilters: false,
    );
    expect([for (final r in osc) r.filterName], ['']);
    expect(osc.single.frameCount, 31);
  });
}
