import 'dart:async';

import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openastroara/models/sequence/draft_sequence.dart';
import 'package:openastroara/services/draft_sequence_service.dart';
import 'package:openastroara/services/tonight_sky_api.dart';
import 'package:openastroara/state/sequencer/draft_sequences_state.dart';
import 'package:openastroara/state/sequencer/sequence_list_state.dart';
import 'package:openastroara/state/settings/loaded_section.dart';
import 'package:openastroara/state/settings/optics_settings_state.dart';
import 'package:openastroara/state/sky_atlas/session_plan_state.dart';
import 'package:openastroara/state/sky_atlas/sky_atlas_state.dart';
import 'package:openastroara/state/sky_atlas/target_preview_state.dart';
import 'package:openastroara/state/sky_atlas/tonight_sky_state.dart';
import 'package:openastroara/models/stats/stats_target.dart';
import 'package:openastroara/state/stats/stats_targets_state.dart';
import 'package:openastroara/widgets/sky_atlas/session_plan_dialog.dart';
import 'package:openastroara/widgets/sky_atlas/target_preview.dart';
import '../../support/settings_values.dart';
import '../../support/imaging_sections.dart';

class _FixedStats extends StatsTargetsNotifier {
  _FixedStats(this._v);
  final List<StatsTarget>? _v;
  @override
  Future<List<StatsTarget>?> build() async => _v;
}

TonightSkyObject _allNight(String id, String name, double score, {double? budgetFullHours}) =>
    TonightSkyObject(
      id: id,
      name: name,
      type: 'HII',
      magnitude: 7,
      raDeg: 0,
      decDeg: 0,
      altitudeDeg: 50,
      maxAltitudeDeg: 80,
      // A dark window that covers any plannable night window.
      windowStartUtc:
          DateTime.now().toUtc().subtract(const Duration(hours: 12)),
      windowEndUtc: DateTime.now().toUtc().add(const Duration(hours: 36)),
      score: score,
      hoursFreeScore: score - 20,
      optimalSubS: 120,
      budgetFullHours: budgetFullHours,
    );

void main() {
  testWidgets('#1140 P5: the library\'s banked hours reach the plan — a finished tier yields and is noted',
      (tester) async {
    await tester.pumpWidget(ProviderScope(
      overrides: [
        targetPreviewProvider.overrideWith((ref, key) async => null),
        statsTargetsProvider.overrideWith(() => _FixedStats(const [
              StatsTarget(targetName: 'Done Nebula', integrationHours: 12),
            ])),
        tonightSkyAtProvider.overrideWith((ref, at) async => [
              _allNight('done', 'Done Nebula', 90, budgetFullHours: 9),
              _allNight('fresh', 'Fresh Nebula', 85),
            ]),
      ],
      child: const MaterialApp(home: Scaffold(body: SessionPlanDialog())),
    ));
    await tester.tap(find.text('Plan it'));
    await tester.pumpAndSettle();
    expect(find.text('Fresh Nebula'), findsOneWidget, reason: 'the higher-scored but finished target yields');
    expect(find.textContaining('Done Nebula'), findsNothing);
  });

  testWidgets('#1140 P5: a slice that completes a tier says so on the card', (tester) async {
    await tester.pumpWidget(ProviderScope(
      overrides: [
        targetPreviewProvider.overrideWith((ref, key) async => null),
        statsTargetsProvider.overrideWith(() => _FixedStats(const [
              StatsTarget(targetName: 'Near Nebula', integrationHours: 8.5),
            ])),
        tonightSkyAtProvider.overrideWith((ref, at) async => [
              _allNight('near', 'Near Nebula', 80, budgetFullHours: 9),
            ]),
      ],
      child: const MaterialApp(home: Scaffold(body: SessionPlanDialog())),
    ));
    await tester.tap(find.text('Plan it'));
    await tester.pumpAndSettle();
    expect(find.textContaining('this slice completes its full-structure tier'), findsOneWidget);
  });
  testWidgets('a planned curated region keeps its catalog number on the card: Skull Nebula (NGC 246) (#1957)',
      (tester) async {
    await tester.pumpWidget(ProviderScope(
      overrides: [
        targetPreviewProvider.overrideWith((ref, key) async => null),
        tonightSkyAtProvider.overrideWith((ref, at) async => [_allNight('NGC0246', 'Skull Nebula', 80)]),
      ],
      child: const MaterialApp(home: Scaffold(body: SessionPlanDialog())),
    ));
    await tester.tap(find.text('Plan it'));
    await tester.pumpAndSettle();
    expect(find.text('Skull Nebula (NGC 246)'), findsOneWidget);
  });

  testWidgets('guider and autofocus settings not loaded: the plan charges no '
      'dither or refocus time and says so', (tester) async {
    final c = ProviderContainer(overrides: [
      targetPreviewProvider.overrideWith((ref, key) async => null),
      tonightSkyAtProvider.overrideWith(
          (ref, at) async => [_allNight('X', 'Test Nebula', 80)]),
    ]);
    addTearDown(c.dispose);
    await tester.pumpWidget(UncontrolledProviderScope(
      container: c,
      child: const MaterialApp(home: Scaffold(body: SessionPlanDialog())),
    ));
    await tester.tap(find.text('Plan it'));
    await tester.pumpAndSettle();
    final o = c.read(sessionPlanProvider).overheads;
    expect(o.ditherEnabled, isFalse, reason: 'never an assumed cadence');
    expect(o.autofocusEveryHours, 0);
    expect(find.textContaining('Guider settings not loaded'), findsOneWidget);
    expect(find.textContaining('Autofocus settings not loaded'), findsOneWidget);
  });

  testWidgets('Plan it ranks at the window midpoint and shows a plan card',
      (tester) async {
    DateTime? rankedAt;
    await tester.pumpWidget(ProviderScope(
      overrides: [
        targetPreviewProvider.overrideWith((ref, key) async => null),
        tonightSkyAtProvider.overrideWith((ref, at) async {
          rankedAt = at;
          return [_allNight('X', 'Test Nebula', 80)];
        }),
      ],
      child: const MaterialApp(home: Scaffold(body: SessionPlanDialog())),
    ));

    await tester.tap(find.text('Plan it'));
    await tester.pumpAndSettle();

    expect(rankedAt, isNotNull,
        reason: 'planning must rank around the window midpoint');
    expect(find.text('Test Nebula'), findsOneWidget);
    // Sub counts render (overhead-adjusted, so just assert the shape).
    expect(find.textContaining('subs ×'), findsOneWidget);
    // Every planned target is actionable, and shows what it looks like
    // (here: the offline placeholder, since the preview is stubbed null).
    expect(find.byTooltip('Show on the planetarium'), findsOneWidget);
    expect(find.byIcon(Icons.image_not_supported_outlined), findsOneWidget);
    expect(find.byTooltip('Add to a run (3.0 h)'), findsOneWidget);
  });

  testWidgets('Swap offers the other candidates and replaces the target',
      (tester) async {
    await tester.pumpWidget(ProviderScope(
      overrides: [
        targetPreviewProvider.overrideWith((ref, key) async => null),
        tonightSkyAtProvider.overrideWith((ref, at) async => [
              _allNight('X', 'Test Nebula', 80),
              _allNight('Y', 'Runner Up', 70),
              _allNight('Z', 'Third Place', 60),
            ]),
      ],
      child: const MaterialApp(home: Scaffold(body: SessionPlanDialog())),
    ));
    await tester.tap(find.text('Plan it'));
    await tester.pumpAndSettle();
    expect(find.text('Test Nebula'), findsOneWidget);

    await tester.ensureVisible(find.text('Swap'));
    await tester.tap(find.text('Swap'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Runner Up'), findsOneWidget);
    expect(find.textContaining('Third Place'), findsOneWidget);
    expect(find.textContaining('Test Nebula'), findsOneWidget,
        reason: 'the planned object is not offered as its own swap');

    await tester.tap(find.textContaining('Third Place'));
    await tester.pumpAndSettle();
    expect(find.text('Third Place'), findsOneWidget);
    expect(find.text('Test Nebula'), findsNothing);
    // The slot's hours carry over to the replacement.
    expect(find.byTooltip('Add to a run (3.0 h)'), findsOneWidget);
  });

  testWidgets('Show sends rotation and grid even when untouched, so a previous slot cannot leak',
      (tester) async {
    final container = ProviderContainer(overrides: [
      targetPreviewProvider.overrideWith((ref, key) async => null),
      opticsSettingsProvider.overrideWith(() => _FixedOptics()),
      tonightSkyAtProvider
          .overrideWith((ref, at) async => [_allNight('X', 'Test Nebula', 80)]),
    ]);
    addTearDown(container.dispose);
    await tester.pumpWidget(UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => showDialog<void>(
                  context: context, builder: (_) => const SessionPlanDialog()),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Plan it'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byTooltip('Show on the planetarium'));
    await tester.tap(find.byTooltip('Show on the planetarium'));
    await tester.pumpAndSettle();
    final cmd = container.read(planetariumCommandProvider)!;
    expect(cmd['rot'], 0.0);
    expect(cmd['cols'], 1);
    expect(cmd['rows'], 1);
    expect(cmd['overlap'], 10);
  });

  testWidgets('Show on atlas closes the dialog and the plan survives reopen',
      (tester) async {
    final container = ProviderContainer(overrides: [
      targetPreviewProvider.overrideWith((ref, key) async => null),
      // A configured train so the rotation control is offered.
      opticsSettingsProvider.overrideWith(() => _FixedOptics()),
      tonightSkyAtProvider
          .overrideWith((ref, at) async => [_allNight('X', 'Test Nebula', 80)]),
    ]);
    addTearDown(container.dispose);
    await tester.pumpWidget(UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => showDialog<void>(
                  context: context, builder: (_) => const SessionPlanDialog()),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Plan it'));
    await tester.pumpAndSettle();
    expect(find.text('Test Nebula'), findsOneWidget);

    // Dial a rotation for the slot; it rides along to the atlas.
    await tester.ensureVisible(find.byType(Slider));
    expect(find.text('0°'), findsOneWidget);
    final slider = tester.widget<Slider>(find.byType(Slider));
    slider.onChanged!(135);
    await tester.pumpAndSettle();
    expect(find.text('135°'), findsOneWidget);

    // Drag the preview: the frame moves off the catalogue centre. Screen-down
    // is south, so dragging DOWN aims south (−north), and the goto follows.
    await tester.ensureVisible(find.byType(TargetPreview));
    await tester.drag(find.byType(TargetPreview), const Offset(0, 40),
        kind: PointerDeviceKind.mouse);
    await tester.pumpAndSettle();
    expect(find.textContaining('Aimed'), findsOneWidget);
    expect(find.textContaining('′ S'), findsOneWidget);
    expect(find.text('Recentre'), findsOneWidget);

    // Make it a 2×1 mosaic with the steppers; the subs line goes per-panel.
    await tester.ensureVisible(find.byTooltip('More cols'));
    await tester.tap(find.byTooltip('More cols'));
    await tester.pumpAndSettle();
    expect(find.textContaining('per panel (2 panels)'), findsOneWidget);
    expect(find.text('Single frame'), findsOneWidget);

    await tester.ensureVisible(find.byTooltip('Show on the planetarium'));
    await tester.tap(find.byTooltip('Show on the planetarium'));
    await tester.pumpAndSettle();
    expect(find.text('Test Nebula'), findsNothing, reason: 'dialog closed');
    final cmd = container.read(planetariumCommandProvider);
    expect(cmd?['type'], 'goto');
    expect(cmd?['frame'], true);
    expect(cmd?['name'], 'Test Nebula');
    expect(cmd?['ra'], closeTo(0.0, 1e-6), reason: 'a pure N/S drag keeps RA');
    expect(cmd?['dec'], lessThan(-0.01), reason: 'aimed south of the object');
    expect(cmd?['dss'], true, reason: 'show = see the real field');
    expect(cmd?['rot'], 135.0, reason: 'the dialled rotation presets the box');
    expect(cmd?['cols'], 2, reason: 'the planned grid presets the Frame panel');
    expect(cmd?['rows'], 1);
    expect(cmd?['overlap'], 10);

    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(find.text('Test Nebula'), findsOneWidget,
        reason: 'the plan is kept across close/reopen');
    expect(find.text('Plan it again'), findsOneWidget);
    expect(find.text('135°'), findsOneWidget, reason: 'rotation kept too');
    expect(find.textContaining('(2 panels)'), findsOneWidget, reason: 'grid kept too');
  });

  testWidgets('A double-tap on a card\'s add button creates one run, not two',
      (tester) async {
    // No daemon → createImagingRun takes the offline-draft path, whose only
    // side effect is one draft save per run. The store's save hangs until
    // released, so the first add is still in flight when the second tap
    // lands — exactly the double-tap the guard has to absorb.
    final drafts = _HangingDraftService();
    await tester.pumpWidget(ProviderScope(
      overrides: [
        targetPreviewProvider.overrideWith((ref, key) async => null),
        tonightSkyAtProvider
            .overrideWith((ref, at) async => [_allNight('X', 'Test Nebula', 80)]),
        sequenceApiProvider.overrideWith((ref) => null),
        draftSequenceServiceProvider.overrideWithValue(drafts),
        // The offline draft is built from the profile's copy (ADR 0015).
        ...imagingSectionsFromRig(),
      ],
      child: const MaterialApp(home: Scaffold(body: SessionPlanDialog())),
    ));
    await tester.tap(find.text('Plan it'));
    await tester.pumpAndSettle();

    final add = find.byTooltip('Add to a run (3.0 h)');
    await tester.ensureVisible(add);
    await tester.tap(add);
    await tester.pump();
    expect(drafts.saves, 1, reason: 'the first tap starts a run');
    await tester.tap(add, warnIfMissed: false);
    await tester.pump();
    expect(drafts.saves, 1,
        reason: 'a second tap while the first add is in flight must be a no-op');

    drafts.release();
    await tester.pumpAndSettle();
  });
}

/// In-memory draft store whose save() blocks until [release] — lets a test
/// hold an add "in flight" and count how many runs got created meanwhile.
class _HangingDraftService extends DraftSequenceService {
  final _gate = Completer<void>();
  int saves = 0;
  int _n = 0;

  void release() => _gate.complete();

  @override
  String newId() => '${draftIdPrefix}hang-${_n++}';

  @override
  Future<List<DraftSequence>> loadAll() async => const [];

  @override
  Future<void> save(DraftSequence draft) {
    saves++;
    return _gate.future;
  }

  @override
  Future<void> delete(String id) async {}
}

class _FixedOptics extends OpticsSettingsNotifier {
  @override
  LoadedSection<OpticsSettings> build() => const LoadedSection(
    value: TestOpticsSettings(
      focalLengthMm: 250,
      reducerFactor: 1,
      sensorWidthPx: 6248,
      sensorHeightPx: 4176,
      pixelSizeUm: 3.76,
      apertureMm: 51),
    source: SectionSource.rig,
  );

}
