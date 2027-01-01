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
import 'package:openastroara/state/planning/suggested_sub.dart';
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
import '../../support/settings_values.dart';
import '../../support/sub_length_rig.dart';

class _NoStats extends StatsTargetsNotifier {
  @override
  Future<List<StatsTarget>?> build() async => const [];
}

const _filters = [
  PlanningFilter(name: 'L', kind: FilterKind.l),
  PlanningFilter(name: 'R', kind: FilterKind.r),
  PlanningFilter(name: 'G', kind: FilterKind.g),
  PlanningFilter(name: 'B', kind: FilterKind.b),
  PlanningFilter(name: 'Ha', kind: FilterKind.ha, bandwidthNm: 7),
  PlanningFilter(name: 'OIII', kind: FilterKind.oiii, bandwidthNm: 3),
  PlanningFilter(name: 'SII', kind: FilterKind.sii, bandwidthNm: 7),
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
  final startHours = <DateTime?>{};

  @override
  SimpleRun build() => const SimpleRun();

  @override
  Future<bool> create({bool first = false, DateTime? startsAt}) async {
    startHours.add(startsAt);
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
  windowStartUtc: DateTime.utc(2026),
  windowEndUtc: DateTime.utc(2100),
  score: score,
  hoursFreeScore: score - 20,
  optimalSubS: 300,
  plannedSubS: 300,
  filterAdvice: advice,
);

final _sky = [
  _object('qm', 'Question Mark region', 90, TonightFilterAdvice.narrowband),
  _object('ros', 'Rosette Nebula', 85, TonightFilterAdvice.broadband),
  // The catalog's second row of the same nebula: planned once.
  _object('ros2', 'Rosette Nebula', 84, TonightFilterAdvice.broadband),
  _object('far', 'Far Galaxy', 40, TonightFilterAdvice.broadband),
];

List<Object> _overrides(_Queue queue, List<Object>? rig, DateTime Function()? clock) => [
  clockProvider.overrideWithValue(clock ?? () => DateTime(2027, 1, 16, 15)),
  targetPreviewProvider.overrideWith((ref, key) async => null),
  statsTargetsProvider.overrideWith(_NoStats.new),
  tonightSkyAtProvider.overrideWith((ref, at) async => _sky),
  filterSetProvider.overrideWith(_Filters.new),
  filterWheelProvider.overrideWith(_Wheel.new),
  simpleRunProvider.overrideWith(() => queue),
  ...rig ?? subLengthRig(),
  ...imagingSectionsFromRig(),
];

Future<ProviderContainer> _show(
  WidgetTester tester,
  Widget child,
  _Queue q, {
  List<Object>? rig,
  DateTime Function()? clock,
}) async {
  final container = ProviderContainer(overrides: _overrides(q, rig, clock).cast());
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
            onAdded: (names) => added = names,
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
      // Each filter at its own length, so its own count.
      expect(find.textContaining(RegExp(r'^Ha \d+ × 130 s · OIII \d+ × 290 s · SII \d+ × 130 s$')), findsOneWidget);
      expect(queue.added, isEmpty, reason: 'nothing changes before the button');

      await tester.tap(find.text('Add both to the plan'));
      await tester.pumpAndSettle();
      expect(
        [for (final (name, _) in queue.added) name],
        [for (final t in mine) t.object.name],
      );
      // The narrowband slot takes Ha, OIII and SII, each at its own sub.
      final narrow = queue.added.firstWhere(
        (a) => a.$1 == 'Question Mark region',
      );
      expect([for (final s in narrow.$2) s.filterName], ['Ha', 'OIII', 'SII']);
      expect([for (final s in narrow.$2) s.exposureSeconds], [130, 290, 130]);
      expect(added, [for (final t in mine) t.object.name]);
      expect(queue.startHours, {mine.first.startUtc.toLocal()}, reason: 'the queue starts with the first slot (#2501)');
    },
  );

  group('Plan my night and the clock:', () {
    late DateTime now;
    late _Queue queue;
    Widget form() => SingleChildScrollView(
      child: SimpleNightPlanForm(onClose: () {}, onAdded: (_) {}),
    );
    Future<ProviderContainer> open(WidgetTester tester, [Widget? child]) =>
        _show(tester, child ?? form(), queue = _Queue(), clock: () => now);
    Future<void> add(WidgetTester tester) async {
      await tester.tap(find.byKey(const Key('simple-night-plan-add')));
      await tester.pumpAndSettle();
    }

    testWidgets('inside the window the plan starts now', (tester) async {
      now = DateTime(2027, 1, 16, 22, 30); // the window is 22:00 to 01:00
      await open(tester);
      expect(find.text('22:30–01:00'), findsOneWidget);
      expect(find.text('This window is tomorrow.'), findsNothing);
      await add(tester);
      expect(queue.startHours, {now});
    });

    testWidgets('a window that is over is the one of tomorrow, and both looks say so', (tester) async {
      now = DateTime(2027, 1, 16, 21, 30);
      for (final look in [form(), const SessionPlanDialog()]) {
        final c = await open(tester, look);
        c.read(sessionPlanProvider.notifier)
          ..setStart(const TimeOfDay(hour: 20, minute: 0))
          ..setEnd(const TimeOfDay(hour: 21, minute: 0));
        await tester.pump();
        await tester.tap(
          look is SessionPlanDialog
              ? find.text('Plan it')
              : find.byKey(const Key('simple-night-plan-count-2')),
        );
        await tester.pumpAndSettle();
        expect(c.read(sessionPlanProvider).plan!.targets.first.startUtc.toLocal(), DateTime(2027, 1, 17, 20));
        expect(find.text('This window is tomorrow.'), findsOneWidget);
        now = DateTime(2027, 1, 17, 0, 2);
        await tester.pump(const Duration(minutes: 5));
        await tester.pump();
        expect(find.text('This window is tomorrow.'), findsNothing, reason: 'midnight has passed');
        now = DateTime(2027, 1, 16, 21, 30);
        await tester.pumpWidget(const SizedBox());
      }
    });

    testWidgets('a plan of the day before is made again when the form opens', (tester) async {
      now = DateTime(2027, 1, 16, 15);
      final c = await open(tester);
      await tester.pumpWidget(const SizedBox());
      now = DateTime(2027, 1, 17, 15);
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: c,
          child: MaterialApp(
            localizationsDelegates: appLocalizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: Scaffold(body: form()),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await add(tester);
      expect(queue.startHours, {DateTime(2027, 1, 17, 22)});
    });

    testWidgets('a form open since the day before shows a new plan before it adds one', (tester) async {
      now = DateTime(2027, 1, 16, 15);
      await open(tester);
      now = DateTime(2027, 1, 17, 15);
      await add(tester);
      expect(queue.added, isEmpty);
      const said = 'The time of that suggestion has passed. This is a new one. Nothing was added yet.';
      expect(find.text(said), findsOneWidget);
      await add(tester);
      expect(find.text(said), findsNothing);
      expect(queue.startHours, {DateTime(2027, 1, 17, 22)});
    });

    testWidgets('a slot that began a moment ago is added as it is', (tester) async {
      now = DateTime(2027, 1, 16, 21, 59);
      await open(tester);
      now = DateTime(2027, 1, 16, 22, 1);
      await add(tester);
      expect(queue.startHours, {DateTime(2027, 1, 16, 22)});
    });
  });

  testWidgets('Plan my night says why its lengths are what they are', (tester) async {
    Future<List<String>> notes(List<Object> rig) async {
      await _show(
        tester,
        SingleChildScrollView(
          child: SimpleNightPlanForm(onClose: () {}, onAdded: (_) {}),
        ),
        _Queue(),
        rig: rig,
      );
      // Planned again, now that the wheel is read.
      await tester.tap(find.byKey(const Key('simple-night-plan-count-2')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('simple-night-plan-count-1')));
      await tester.pumpAndSettle();
      final said = <String>[];
      for (var i = 0; ; i++) {
        final note = find.byKey(Key('simple-night-plan-note-$i'));
        if (note.evaluate().isEmpty) break;
        said.add(tester.widget<Text>(note).data!);
      }
      await tester.pumpWidget(const SizedBox());
      return said;
    }

    expect(await notes(subLengthRig()), isEmpty);
    expect(await notes(subLengthRig(optics: const TestOpticsSettings())), [
      'Ha, OIII, SII: 5 s is your default exposure. Set your telescope and '
          'camera in Settings to get a recommended length.',
    ]);
    expect(
      await notes(
        subLengthRig(electronics: const TestCameraElectronics(fullWellE: 50000)),
      ),
      [
        "Suggested lengths are for a typical camera. Set your camera's read "
            'noise in Settings for better ones.',
        "Ha, OIII, SII: 10 min is Ara's longest sub, and a longer one would "
            'have less noise.',
      ],
    );
  });

  testWidgets('one nebula under two catalog rows takes one slot of the night', (tester) async {
    final simple = await _show(
      tester,
      SingleChildScrollView(
        child: SimpleNightPlanForm(onClose: () {}, onAdded: (_) {}),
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

  group('a slot becomes rows', () {
    // No setup, dither or focus time: the counts are plain time.
    const overheads = SessionOverheads(
      setupMinutesPerTarget: 0,
      ditherEnabled: false,
      autofocusEveryHours: 0,
    );
    final slot = SessionPlanTarget(
      object: _sky.first,
      startUtc: DateTime.utc(2026, 12, 17, 22),
      endUtc: DateTime.utc(2026, 12, 18, 1),
      hours: 3,
    );
    List<(String, double, int)> rows(
      SuggestedSubInputs inputs, {
      SessionPlanTarget? of,
      bool canChangeFilters = true,
    }) => [
      for (final r in simpleNightPlanSteps(
        of ?? slot,
        overheads,
        _filters,
        (filter) => inputs.of(filterName: filter),
        canChangeFilters: canChangeFilters,
      ))
        (r.filterName, r.exposureSeconds, r.frameCount),
    ];
    final rig = subInputs(filterSet: const FilterSetSettings(filters: _filters));

    test('a planner sub under 30 s is raised to the minimum, and each filter has its own', () {
      // 1 h for each of the three.
      expect(rows(rig), [('Ha', 130, 27), ('OIII', 290, 12), ('SII', 130, 27)]);
      // L needs 9 s here.
      expect(rows(rig, canChangeFilters: false), [('', 30, 360)]);
    });

    test('the panels of a mosaic share the slot, and a filter gets a frame at least', () {
      expect(
        rows(rig, of: slot.withMosaic((cols: 2, rows: 1, overlapPct: 10))),
        [('Ha', 130, 13), ('OIII', 290, 6), ('SII', 130, 13)],
      );
      expect(
        rows(rig, of: slot.withMosaic((cols: 10, rows: 10, overlapPct: 10))),
        [('Ha', 130, 1), ('OIII', 290, 1), ('SII', 130, 1)],
      );
    });

    test('without the optics: the default exposure, and a count in the usual bounds', () {
      expect(
        rows(
          subInputs(
            optics: null,
            imaging: const TestImagingDefaults(
              defaultExposure: Duration(seconds: 2),
            ),
          ),
        ),
        [('Ha', 2, 300), ('OIII', 2, 300), ('SII', 2, 300)],
      );
    });
  });
}
