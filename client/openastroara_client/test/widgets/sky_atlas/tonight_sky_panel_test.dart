import 'package:dio/dio.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openastroara/state/settings/loaded_section.dart';
import 'package:openastroara/l10n/app_localizations.dart';
import 'package:openastroara/l10n_delegates.dart';
import 'package:openastroara/models/sequence/imaging_run_body.dart';
import 'package:openastroara/models/sequence/instruction_catalog.dart';
import 'package:openastroara/models/sequence/nina_dom.dart';
import 'package:openastroara/models/sequence/sequence_share_export.dart';
import 'package:openastroara/models/sequence/sequence_node.dart';
import 'package:openastroara/models/sequence/sequence_summary.dart';
import 'package:openastroara/services/sequence_api.dart';
import 'package:openastroara/models/sequence/draft_sequence.dart';
import 'package:openastroara/services/draft_sequence_service.dart';
import 'package:openastroara/services/tonight_sky_api.dart';
import 'package:openastroara/state/sequencer/draft_sequences_state.dart';
import 'package:openastroara/state/planning/planning_prefs_state.dart';
import 'package:openastroara/state/sky_atlas/target_preview_state.dart';
import 'package:openastroara/state/sky_atlas/tonight_sky_state.dart';
import 'package:openastroara/state/sky_atlas/tonights_best_list_state.dart';
import 'package:openastroara/state/sequencer/sequence_editor_state.dart';
import 'package:openastroara/state/sequencer/sequence_list_state.dart';
import 'package:openastroara/state/sky_atlas/sky_atlas_state.dart';
import 'package:openastroara/widgets/sky_atlas/planning_visuals.dart';
import 'package:openastroara/models/sky_model_calibration.dart';
import 'package:openastroara/state/planning/sky_model_calibration_state.dart';
import 'package:openastroara/state/settings/camera_electronics_state.dart';
import 'package:openastroara/state/settings/filter_set_state.dart';
import 'package:openastroara/state/settings/optics_settings_state.dart';
import 'package:openastroara/state/settings/site_settings_state.dart';
import 'package:openastroara/widgets/settings/editable_field.dart';
import 'package:openastroara/widgets/sky_atlas/tonight_sky_panel.dart';
import 'package:openastroara/models/stats/stats_target.dart';
import 'package:openastroara/state/stats/stats_targets_state.dart';
import 'package:openastroara/theme/ara_colors.dart';
import 'package:openastroara/util/integration_budget.dart';
import 'package:openastroara/util/optimal_sub.dart';
import '../../support/imaging_sections.dart';
import '../../support/settings_values.dart';

/// Records create()/updateSequence() calls; the append path additionally reads
/// [runState] (null = no active run) and [detail] (the open sequence's body).
class _RecordingClient implements SequenceClient {
  String? liveAddedId;
  int? liveAddedIndex;
  Map<String, dynamic>? liveAddedItem;

  /// The steps that close the night have started: the daemon refuses the place.
  bool refusesLiveAdd = false;

  @override
  Future<SequenceDetail> addRunItem(String id,
      {required List<int> parentPath,
      int? index,
      required Map<String, dynamic> item}) async {
    if (refusesLiveAdd) {
      final request = RequestOptions(path: '/run/items');
      throw DioException(
          requestOptions: request, response: Response(requestOptions: request, statusCode: 422));
    }
    liveAddedId = id;
    liveAddedIndex = index;
    liveAddedItem = item;
    return detail ?? SequenceDetail(id: id, name: '', body: const {});
  }
  @override
  Future<SequenceDetail> removeRunItem(String id, List<int> path) =>
      throw UnimplementedError();
  @override
  Future<SequenceDetail> moveRunItem(String id, List<int> path, int newIndex) =>
      throw UnimplementedError();

  String? createdName;
  Map<String, dynamic>? createdBody;
  bool throwOnCreate = false;
  SequenceRunStateInfo? runState;
  SequenceDetail? detail;
  String? updatedId;
  Map<String, dynamic>? updatedBody;

  @override
  Future<String> create(String name, Map<String, dynamic> body,
      {String? description, String? idempotencyKey}) async {
    if (throwOnCreate) throw Exception('boom');
    createdName = name;
    createdBody = body;
    return 'seq-new';
  }

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('${invocation.memberName} not stubbed');

  // The interface members the panel never calls — explicit overrides keep the
  // analyzer happy without `noSuchMethod` swallowing a real miss.
  @override
  Future<SequencePage> list({int limit = 50, String? cursor}) => throw UnimplementedError();
  @override
  Future<List<SequenceTemplate>> listTemplates() => throw UnimplementedError();
  @override
  Future<String> instantiateTemplate(String t, String n) =>
      throw UnimplementedError();
  @override
  Future<SequenceNode> getSequence(String id) => throw UnimplementedError();
  @override
  Future<SequenceDetail> getSequenceDetail(String id) async =>
      detail ?? (throw UnimplementedError());
  @override
  Future<SequenceDetail> updateSequence(String id,
      {String? name, String? description, Map<String, dynamic>? body}) async {
    updatedId = id;
    updatedBody = body;
    return SequenceDetail(id: id, name: name ?? '', body: body ?? const {});
  }

  @override
  Future<bool> deleteSequence(String id) => throw UnimplementedError();
  @override
  Future<SequenceValidationResult> validate(Map<String, dynamic> body) =>
      throw UnimplementedError();
  @override
  Future<SequenceRunStateInfo?> getRunState(String id) async => runState;
  @override
  Future<String> start(String id) => throw UnimplementedError();
  @override
  Future<String> pause(String id) => throw UnimplementedError();
  @override
  Future<String> resume(String id,
          {bool recenter = true, bool refocus = false}) => throw UnimplementedError();
  @override
  Future<String> skipTarget(String id) => throw UnimplementedError();
  @override
  Future<Map<String, List<int>>?> getPlanFrames(String id) async => null;
  @override
  Future<String> skipCurrent(String id) => throw UnimplementedError();
  @override
  Future<String> abort(String id) => throw UnimplementedError();
  @override
  Future<String> stop(String id) => throw UnimplementedError();
  @override
  Future<SequenceShareExport> exportShare(String id) =>
      throw UnimplementedError();
  @override
  void close() {}
}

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

class _SeededSite extends SiteSettingsNotifier {
  _SeededSite(this._v);
  final SiteSettings _v;
  @override
  LoadedSection<SiteSettings> build() =>
      LoadedSection(value: _v, source: SectionSource.rig);
}

class _SeededFilters extends FilterSetNotifier {
  _SeededFilters(this._v);
  final FilterSetSettings _v;
  @override
  LoadedSection<FilterSetSettings> build() =>
      LoadedSection(value: _v, source: SectionSource.rig);
}

class _SeededSkyModel extends SkyModelCalibrationNotifier {
  _SeededSkyModel(this._v);
  final SkyModelCalibration? _v;
  @override
  Future<SkyModelCalibration?> build() async => _v;
}

// A high-scoring, well-framed target with a full timing payload. Window times
// are UTC; the panel renders them in local tz, so the test asserts on the
// score / framing / type rather than on a tz-sensitive clock string.
final _m31 = TonightSkyObject(
  id: 'M31',
  name: 'Andromeda Galaxy',
  type: 'galaxy',
  magnitude: 3.4,
  raDeg: 10.6847,
  decDeg: 41.269,
  altitudeDeg: 55,
  maxAltitudeDeg: 60,
  windowStartUtc: DateTime.utc(2026, 6, 29, 20, 14),
  windowEndUtc: DateTime.utc(2026, 6, 30, 4, 32),
  transitUtc: DateTime.utc(2026, 6, 30, 1, 10),
  integrationHours: 6.3,
  remainingHours: 3.2,
  framing: TonightFraming.good,
  score: 88,
  scoreReasons: const ['fills the frame (+35)', '6 h dark window (+25)'],
);

// A low-scoring, oversized target — must still appear (advise, don't dictate).
final _nam = TonightSkyObject(
  id: 'NGC7000',
  name: 'North America Nebula',
  type: 'Neb',
  magnitude: null,
  raDeg: 314.8,
  decDeg: 44.5,
  altitudeDeg: 50,
  maxAltitudeDeg: 70,
  aliases: const ['C 020', 'LBN 373', 'Sh2-117'],
  score: 70,
);

const _ngc = TonightSkyObject(
  id: 'NGC1976',
  name: 'Orion Nebula',
  type: 'nebula',
  magnitude: 4.0,
  raDeg: 83.8,
  decDeg: -5.4,
  altitudeDeg: 11,
  maxAltitudeDeg: 40,
  integrationHours: 2.0,
  framing: TonightFraming.tooBig,
  score: 32,
);

Widget _host(_RecordingClient client,
        {List<TonightSkyObject>? objects}) =>
    ProviderScope(
      overrides: [
        tonightsBestProvider.overrideWith((ref) async => objects ?? [_m31]),
        ...imagingSectionsFromRig(),
        sequenceApiProvider.overrideWith((ref) => client),
        // No network in widget tests: the Why? preview renders its placeholder.
        targetPreviewProvider.overrideWith((ref, key) async => null),
      ],
      child: const MaterialApp(home: Scaffold(body: TonightSkyPanel())),
    );

void main() {
  _budgetTests();
  _offlineAddTests();
  _upNowTests();
  testWidgets('#1622 the framing label shows off 1x1 only', (tester) async {
    final container = ProviderContainer(
      overrides: [
        tonightsBestProvider.overrideWith((ref) async => [_m31]),
        ...imagingSectionsFromRig(),
        sequenceApiProvider.overrideWith((ref) => _RecordingClient()),
        targetPreviewProvider.overrideWith((ref, key) async => null),
      ],
    );
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: Scaffold(body: TonightSkyPanel())),
      ),
    );
    await tester.pump();
    expect(find.textContaining('Framing for a'), findsNothing);
    container.read(planningPrefsProvider.notifier).setMosaicTiles(2, 3);
    await tester.pump();
    expect(find.text('Framing for a 2×3 mosaic'), findsOneWidget);
    container.read(planningPrefsProvider.notifier).setMosaicTiles(1, 1);
    await tester.pump();
    expect(find.textContaining('Framing for a'), findsNothing);
  });
  testWidgets('#1622 the framing label reads in Brazilian Portuguese', (
    tester,
  ) async {
    final container = ProviderContainer(
      overrides: [
        tonightsBestProvider.overrideWith((ref) async => [_m31]),
        ...imagingSectionsFromRig(),
        sequenceApiProvider.overrideWith((ref) => _RecordingClient()),
        targetPreviewProvider.overrideWith((ref, key) async => null),
      ],
    );
    addTearDown(container.dispose);
    container.read(planningPrefsProvider.notifier).setMosaicTiles(2, 3);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(
          locale: Locale('pt', 'BR'),
          localizationsDelegates: appLocalizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(body: TonightSkyPanel()),
        ),
      ),
    );
    await tester.pump();
    expect(find.text('Enquadramento para um mosaico 2×3'), findsOneWidget);
  });
  testWidgets('the add action creates a full imaging run named after the object',
      (tester) async {
    final client = _RecordingClient();
    await tester.pumpWidget(_host(client));
    await tester.pump(); // resolve the tonightSky future

    expect(find.text('Andromeda Galaxy'), findsOneWidget);
    await tester.tap(find.byIcon(Icons.playlist_add));
    await tester.pump(); // run create()
    await tester.pump(); // settle the SnackBar

    expect(client.createdName, 'Andromeda Galaxy');
    final body = client.createdBody!;
    expect(body['schemaVersion'], 'openastroara-sequence-v1');
    // A real session, not a bare slew: the slew plus an imaging loop of
    // TakeExposures are all in the created tree.
    final json = body.toString();
    expect(json, contains('SlewScopeToRaDec'));
    expect(json, contains('TakeExposure'));
    expect(json, contains('LoopCondition'));
    // S8: success renders the panel's confirmation card, not a SnackBar.
    expect(find.textContaining('Run created for "Andromeda Galaxy"'),
        findsOneWidget);
    // S8: flush the confirmation card's auto-dismiss timer.
    await tester.pump(const Duration(seconds: 7));
  });

  // The append-path harness: a session for M 42 already open (selected), then
  // the add action for Andromeda. Returns the container so tests can pre-set
  // run state and inspect what happened.
  Future<ProviderContainer> pumpWithOpenSequence(
      WidgetTester tester, _RecordingClient client) async {
    client.detail = SequenceDetail(
      id: 'seq-open',
      name: 'M 42',
      body: buildImagingRunBody(
        raDeg: 83.8,
        decDeg: -5.4,
        targetName: 'M 42',
        exposureSeconds: 120,
        frameCount: 48,
        warmAtEnd: true,
      ),
    );
    final container = ProviderContainer(overrides: [
      tonightsBestProvider.overrideWith((ref) async => [_m31]),
      ...imagingSectionsFromRig(),
      sequenceApiProvider.overrideWith((ref) => client),
    ]);
    addTearDown(container.dispose);
    container.read(selectedSequenceIdProvider.notifier).select('seq-open');
    await tester.pumpWidget(UncontrolledProviderScope(
      container: container,
      child: const MaterialApp(home: Scaffold(body: TonightSkyPanel())),
    ));
    await tester.pump(); // resolve the tonightSky future
    return container;
  }

  testWidgets('a target that the running plan can no longer take: the panel says why, and nothing is made',
      (tester) async {
    final client = _RecordingClient()
      ..runState = const SequenceRunStateInfo(sequenceId: 'seq-open', state: SequenceRunState.running)
      ..refusesLiveAdd = true;
    final container = await pumpWithOpenSequence(tester, client);

    await tester.tap(find.byIcon(Icons.playlist_add));
    await tester.pump();
    await tester.pump();

    final why = find.text(
      "The run is ending; this target can't join it. "
      'To image again, stop the run, then start a new plan.',
    );
    expect(why, findsOneWidget);
    for (final seconds in [1, 6, 1]) {
      await tester.pump(Duration(seconds: seconds)); // it opens, stays, would close
    }
    expect(why, findsOneWidget, reason: 'two sentences take longer to read than 4 seconds');
    expect(client.createdName, isNull);
    expect(client.updatedId, isNull);
    expect(container.read(selectedSequenceIdProvider), 'seq-open');
  });

  testWidgets('with a sequence open, the add action appends the target to it',
      (tester) async {
    final client = _RecordingClient();
    await pumpWithOpenSequence(tester, client);

    await tester.tap(find.byIcon(Icons.playlist_add));
    await tester.pump(); // run the append round-trip
    await tester.pump(); // settle the SnackBar

    // Patched, not created — ONE plan with both targets, the warm-up still last.
    expect(client.createdName, isNull);
    expect(client.updatedId, 'seq-open');
    final names = childrenOf(client.updatedBody!).map((c) => c['Name']).toList();
    expect(names, contains('M 42'));
    expect(names, contains('Andromeda Galaxy'));
    expect(names.indexOf('Andromeda Galaxy'), greaterThan(names.indexOf('M 42')));
    expect((childrenOf(client.updatedBody!).last[r'$type'] as String),
        contains('WarmCamera'));
    expect(find.textContaining('"Andromeda Galaxy" joined tonight\'s run'),
        findsOneWidget);
    // S8: flush the confirmation card's auto-dismiss timer.
    await tester.pump(const Duration(seconds: 7));
  });

  testWidgets('an actively-running open sequence takes the target LIVE',
      (tester) async {
    // §38.9 — the daemon's live-edit endpoints graft the target into the
    // EXECUTING plan, so the new object images tonight instead of forking a
    // second sequence (the pre-§38.9 behavior this test used to assert).
    final client = _RecordingClient()
      ..runState = const SequenceRunStateInfo(
          sequenceId: 'seq-open', state: SequenceRunState.running);
    final container = await pumpWithOpenSequence(tester, client);
    // A DIRTY editor holding a diverged working copy (extra leading child):
    // the live-append index must come from the daemon's saved body, not this
    // local structure (review #872 — only the integer travels to the server).
    final divergedBody = Map<String, dynamic>.of(client.detail!.body);
    container.read(sequenceEditorProvider.notifier).load(SequenceDetail(
        id: 'seq-open',
        name: 'M 42',
        body: withChildren(divergedBody, [
          instructionForType(sequentialContainerType)!.build(),
          ...childrenOf(divergedBody),
        ])));

    await tester.tap(find.byIcon(Icons.playlist_add));
    await tester.pump();
    await tester.pump();

    // Live-added, not created and not PATCHed.
    expect(client.createdName, isNull);
    expect(client.updatedId, isNull);
    expect(client.liveAddedId, 'seq-open');
    expect(client.liveAddedItem!['Name'], 'Andromeda Galaxy');
    // The insert slot skips the trailing warm-up (session-end) step, computed
    // from the SERVER's saved body — the diverged editor copy (one extra
    // child) would have produced a different index.
    expect(client.liveAddedIndex,
        childrenOf(client.detail!.body).length - 1);
    expect(find.textContaining('"Andromeda Galaxy" joined tonight\'s run'),
        findsOneWidget);
    // S8: flush the confirmation card's auto-dismiss timer.
    await tester.pump(const Duration(seconds: 7));
  });

  testWidgets('a curated region keeps its catalog number in the row and the details: Skull Nebula (NGC 246) (#1957)',
      (tester) async {
    const skull = TonightSkyObject(
        id: 'NGC0246', name: 'Skull Nebula', type: 'PN', magnitude: 8, raDeg: 11.76, decDeg: -11.87,
        altitudeDeg: 40, maxAltitudeDeg: 60, aliases: ['C 056'], score: 60);
    await tester.pumpWidget(_host(_RecordingClient(), objects: [skull]));
    await tester.pumpAndSettle();
    expect(find.text('Skull Nebula (NGC 246)'), findsOneWidget, reason: 'the row');
    await tester.tap(find.byIcon(Icons.info_outline));
    await tester.pump();
    expect(find.text('Skull Nebula (NGC 246)'), findsNWidgets(2), reason: 'the row and the details title');
  });

  testWidgets('a merged row lists its other designations under the name (#1267)',
      (tester) async {
    await tester.pumpWidget(_host(_RecordingClient(), objects: [_nam]));
    await tester.pumpAndSettle();
    expect(find.textContaining('also Sh2-117, C 020, LBN 373'), findsOneWidget);
  });

  testWidgets('tapping the row sends a framing goto and highlights the row',
      (tester) async {
    await tester.pumpWidget(_host(_RecordingClient()));
    await tester.pump();

    await tester.tap(find.text('Andromeda Galaxy'));
    await tester.pump();

    final container = ProviderScope.containerOf(
        tester.element(find.byType(TonightSkyPanel)));
    // The framing goto carries the name (the page labels the frame with it)
    // and frame:true (the page opens the framing overlay on the object).
    expect(container.read(planetariumCommandProvider), {
      'type': 'goto',
      'ra': _m31.raDeg,
      'dec': _m31.decDeg,
      'name': 'Andromeda Galaxy',
      'frame': true,
    });
    // The tapped row is remembered and painted selected, so the user can see
    // which row drove the atlas.
    expect(container.read(selectedTonightObjectProvider), 'M31');
    // S3 made the row's paint a BoxDecoration (hero/selection share it).
    final rowBox = tester.widget<Container>(find
        .ancestor(of: find.text('Andromeda Galaxy'),
            matching: find.byType(Container))
        .first);
    expect((rowBox.decoration as BoxDecoration?)?.color, isNotNull);
  });

  testWidgets('framing a second row after the first still sends its goto',
      (tester) async {
    // Repro for "frame A, then frame B doesn't work": two sequential row taps
    // must each deliver their own framing goto (the command bus re-fires on
    // every non-null send, even when the page-side frame was toggled between).
    await tester.pumpWidget(_host(_RecordingClient(), objects: [_m31, _ngc]));
    await tester.pump();
    final container = ProviderScope.containerOf(
        tester.element(find.byType(TonightSkyPanel)));

    await tester.tap(find.text('Andromeda Galaxy'));
    await tester.pump();
    expect(container.read(planetariumCommandProvider)?['ra'], _m31.raDeg);

    // The StellariumView listener consumes + clears the bus after forwarding;
    // model that so the second tap starts from a cleared bus like the real app.
    container.read(planetariumCommandProvider.notifier).clear();
    expect(container.read(planetariumCommandProvider), isNull);

    await tester.tap(find.text('Orion Nebula'));
    await tester.pump();
    expect(container.read(planetariumCommandProvider), {
      'type': 'goto',
      'ra': _ngc.raDeg,
      'dec': _ngc.decDeg,
      'name': 'Orion Nebula',
      'frame': true,
    });
    expect(container.read(selectedTonightObjectProvider), 'NGC1976');
  });

  testWidgets('the crosshair icon stays a centre-only goto (no frame key)',
      (tester) async {
    await tester.pumpWidget(_host(_RecordingClient()));
    await tester.pump();

    await tester.tap(find.byIcon(Icons.my_location));
    await tester.pump();

    final container = ProviderScope.containerOf(
        tester.element(find.byType(TonightSkyPanel)));
    expect(container.read(planetariumCommandProvider), {
      'type': 'goto',
      'ra': _m31.raDeg,
      'dec': _m31.decDeg,
      'name': 'Andromeda Galaxy',
    });
    // Centre-only: no selection claim — the row is not marked as framed.
    expect(container.read(selectedTonightObjectProvider), isNull);
  });

  testWidgets('info action opens target details without changing atlas command',
      (tester) async {
    await tester.pumpWidget(_host(_RecordingClient()));
    await tester.pump();

    final container = ProviderScope.containerOf(
        tester.element(find.byType(TonightSkyPanel)));
    await tester.tap(find.byIcon(Icons.info_outline));
    await tester.pump();

    expect(find.text('Andromeda Galaxy'), findsNWidgets(2));
    expect(find.textContaining('Coordinates:'), findsOneWidget);
    expect(find.text('Type: Galaxy'), findsOneWidget);
    expect(find.text('Tonight score: 88'), findsOneWidget);
    expect(find.text('• fills the frame (+35)'), findsOneWidget);
    expect(find.text('Close'), findsOneWidget);
    // The info button wins the gesture over the row's tap: no goto was sent
    // and nothing was framed.
    expect(container.read(planetariumCommandProvider), isNull);
    expect(container.read(selectedTonightObjectProvider), isNull);
  });

  testWidgets('a create failure surfaces an error SnackBar', (tester) async {
    final client = _RecordingClient()..throwOnCreate = true;
    await tester.pumpWidget(_host(client));
    await tester.pump();

    await tester.tap(find.byIcon(Icons.playlist_add));
    await tester.pump();
    await tester.pump();

    expect(find.textContaining("Couldn't create the run"), findsOneWidget);
  });

  testWidgets('renders the score badge, framing chip and timing line',
      (tester) async {
    await tester.pumpWidget(_host(_RecordingClient()));
    await tester.pump();

    expect(find.text('88'), findsOneWidget); // score badge
    expect(find.text('Fills frame'), findsOneWidget); // framing chip (good)
    // S4: the window renders as the timeline strip + a duration caption
    // (tz-agnostic — the clock labels are localised).
    expect(find.byType(DarkWindowStrip), findsWidgets);
    expect(find.textContaining('6.3 h dark'), findsOneWidget);
    expect(find.textContaining('3.2 h left'), findsOneWidget);
  });

  testWidgets('the "why" reasons stay collapsed until tapped', (tester) async {
    await tester.pumpWidget(_host(_RecordingClient()));
    await tester.pump();

    expect(find.text('• fills the frame (+35)'), findsNothing);
    await tester.tap(find.text('Why?'));
    await tester.pump();
    expect(find.text('• fills the frame (+35)'), findsOneWidget);
    expect(find.text('• 6 h dark window (+25)'), findsOneWidget);
  });

  testWidgets(
      'filter advice renders a chip, and the Why? breakdown carries the '
      'reason + Optimal Sub + Glover attribution', (tester) async {
    final advised = TonightSkyObject(
      id: 'NGC6960',
      name: 'Veil Nebula (West)',
      type: 'SNR',
      magnitude: 7.0,
      raDeg: 311.9,
      decDeg: 30.7,
      altitudeDeg: 48,
      maxAltitudeDeg: 80,
      integrationHours: 5.0,
      framing: TonightFraming.good,
      score: 75,
      scoreReasons: const ['narrowband recommended (+0)'],
      filterAdvice: TonightFilterAdvice.narrowband,
      adviceReason:
          'Emission-line target — narrowband (Ha 7nm) sees ~14× less sky glow.',
      optimalSubS: 300,
    );
    await tester.pumpWidget(_host(_RecordingClient(), objects: [advised]));
    await tester.pump();

    expect(find.text('Narrowband'), findsOneWidget); // the advice chip
    // Reason + figure + attribution live in the collapsed Why? breakdown.
    expect(find.textContaining('~14×'), findsNothing);
    await tester.tap(find.text('Why?'));
    await tester.pump();
    expect(find.textContaining('~14× less sky glow'), findsOneWidget);
    expect(find.textContaining('Optimal sub ≈ 5.0 min'), findsOneWidget);
    expect(find.textContaining('Dr. Robin Glover'), findsOneWidget,
        reason: 'the attribution is a condition of the permission');
  });

  testWidgets('no advice fields → no chip and no advice lines', (tester) async {
    await tester.pumpWidget(_host(_RecordingClient()));
    await tester.pump();
    expect(find.text('Narrowband'), findsNothing);
    expect(find.text('Broadband'), findsNothing);
    await tester.tap(find.text('Why?'));
    await tester.pump();
    expect(find.textContaining('Optimal sub'), findsNothing);
    expect(find.textContaining('Glover'), findsNothing);
  });

  testWidgets('a moon-up window renders the separation/illumination chip',
      (tester) async {
    final moonlit = TonightSkyObject(
      id: _m31.id, name: _m31.name, type: _m31.type,
      magnitude: _m31.magnitude, raDeg: _m31.raDeg, decDeg: _m31.decDeg,
      altitudeDeg: 55, maxAltitudeDeg: 60, score: 88,
      moonSeparationDeg: 42.3, moonIlluminationPct: 78, moonUpFraction: 0.65,
    );
    await tester.pumpWidget(_host(_RecordingClient(), objects: [moonlit]));
    await tester.pump();
    expect(find.text('42° · 78%'), findsOneWidget); // S7: icon replaces the glyph char
    expect(find.text('Moonless'), findsNothing);
  });

  testWidgets('a moonless window renders the Moonless chip', (tester) async {
    final moonless = TonightSkyObject(
      id: _m31.id, name: _m31.name, type: _m31.type,
      magnitude: _m31.magnitude, raDeg: _m31.raDeg, decDeg: _m31.decDeg,
      altitudeDeg: 55, maxAltitudeDeg: 60, score: 88,
      moonSeparationDeg: 120, moonIlluminationPct: 78, moonUpFraction: 0,
    );
    await tester.pumpWidget(_host(_RecordingClient(), objects: [moonless]));
    await tester.pump();
    expect(find.text('Moonless'), findsOneWidget);
    expect(find.textContaining('☾'), findsNothing);
  });

  group('windowStateFor (slice-4 best-window highlight)', () {
    TonightSkyObject obj({DateTime? start, DateTime? end}) => TonightSkyObject(
          id: 'X', name: 'X', type: 'galaxy', magnitude: 8,
          raDeg: 0, decDeg: 0, altitudeDeg: 40, maxAltitudeDeg: 60,
          windowStartUtc: start, windowEndUtc: end,
        );
    final t0 = DateTime.utc(2026, 12, 21, 22);
    final t1 = DateTime.utc(2026, 12, 22, 4);

    test('no window → none', () {
      expect(windowStateFor(obj(), t0), TonightWindowState.none);
      expect(windowStateFor(obj(start: t0), t0), TonightWindowState.none);
    });
    test('before the window → upcoming', () {
      expect(windowStateFor(obj(start: t0, end: t1), DateTime.utc(2026, 12, 21, 20)),
          TonightWindowState.upcoming);
    });
    test('inside (and at both boundaries) → open', () {
      final o = obj(start: t0, end: t1);
      expect(windowStateFor(o, DateTime.utc(2026, 12, 22, 1)), TonightWindowState.open);
      expect(windowStateFor(o, t0), TonightWindowState.open,
          reason: 'the opening instant is in the window');
      expect(windowStateFor(o, t1), TonightWindowState.open,
          reason: 'an exposure started in the last minute still counts');
    });
    test('after the window → passed', () {
      expect(windowStateFor(obj(start: t0, end: t1), DateTime.utc(2026, 12, 22, 6)),
          TonightWindowState.passed);
    });
  });

  testWidgets('an open window renders the green "now · " timing treatment',
      (tester) async {
    // Window straddling the real clock (±1 h) — deterministic for any test run.
    final now = DateTime.now().toUtc();
    final inWindow = TonightSkyObject(
      id: _m31.id, name: _m31.name, type: _m31.type, magnitude: _m31.magnitude,
      raDeg: _m31.raDeg, decDeg: _m31.decDeg,
      altitudeDeg: 55, maxAltitudeDeg: 60, score: 88,
      windowStartUtc: now.subtract(const Duration(hours: 1)),
      windowEndUtc: now.add(const Duration(hours: 1)),
      integrationHours: 2,
    );
    await tester.pumpWidget(_host(_RecordingClient(), objects: [inWindow]));
    await tester.pump();
    expect(find.textContaining('now · '), findsOneWidget);
  });

  testWidgets('a fully-passed window renders without the "now" marker',
      (tester) async {
    final now = DateTime.now().toUtc();
    final passed = TonightSkyObject(
      id: _m31.id, name: _m31.name, type: _m31.type, magnitude: _m31.magnitude,
      raDeg: _m31.raDeg, decDeg: _m31.decDeg,
      altitudeDeg: 55, maxAltitudeDeg: 60, score: 88,
      windowStartUtc: now.subtract(const Duration(hours: 8)),
      windowEndUtc: now.subtract(const Duration(hours: 2)),
      integrationHours: 6,
    );
    await tester.pumpWidget(_host(_RecordingClient(), objects: [passed]));
    await tester.pump();
    expect(find.textContaining('now · '), findsNothing);
    expect(find.textContaining('h dark'), findsOneWidget,
        reason: 'the row still shows its timing — advise, never hide');
  });

  testWidgets('a pre-slice-4 daemon (no moon fields) renders no moon chip',
      (tester) async {
    // _m31 carries no moon fields at all.
    await tester.pumpWidget(_host(_RecordingClient()));
    await tester.pump();
    expect(find.text('Moonless'), findsNothing);
    expect(find.textContaining('☾'), findsNothing);
  });

  testWidgets(
      'the recentre action sends a goto with the object ra/dec to the '
      'planetarium command provider', (tester) async {
    // Own container so we can read the provider seam after the tap.
    final container = ProviderContainer(overrides: [
      tonightsBestProvider.overrideWith((ref) async => [_m31]),
      ...imagingSectionsFromRig(),
      sequenceApiProvider.overrideWith((ref) => _RecordingClient()),
    ]);
    addTearDown(container.dispose);
    await tester.pumpWidget(UncontrolledProviderScope(
      container: container,
      child: const MaterialApp(home: Scaffold(body: TonightSkyPanel())),
    ));
    await tester.pump(); // resolve the tonightSky future

    expect(container.read(planetariumCommandProvider), isNull);
    await tester.tap(find.byIcon(Icons.my_location));
    await tester.pump();

    expect(container.read(planetariumCommandProvider), {
      'type': 'goto',
      'ra': _m31.raDeg,
      'dec': _m31.decDeg,
      'name': 'Andromeda Galaxy',
    });
  });

  testWidgets('low-scoring rows are still shown, ranked below', (tester) async {
    // Server ranks descending; the panel must render every row it's given,
    // including the low-score oversized target (advise, don't dictate).
    await tester.pumpWidget(
      _host(_RecordingClient(), objects: [_m31, _ngc]),
    );
    await tester.pump();

    expect(find.text('Andromeda Galaxy'), findsOneWidget);
    expect(find.text('Orion Nebula'), findsOneWidget);
    expect(find.text('32'), findsOneWidget); // low score still rendered
    expect(find.text('Too big'), findsOneWidget); // framing advice shown
  });

  testWidgets('cards are uniform: no hero treatment, altitude on every row',
      (tester) async {
    // #861 review follow-up — the rank-#1 card must render exactly like the
    // rest: same name style, no accent border, and the plain altitude figure
    // (formerly swapped for the framing glyph) present on EVERY row.
    await tester.pumpWidget(
      _host(_RecordingClient(), objects: [_m31, _ngc]),
    );
    await tester.pump();

    expect(find.text('55°'), findsOneWidget); // rank-#1 row's altitude
    expect(find.text('11°'), findsOneWidget); // second row's altitude

    final firstName = tester.widget<Text>(find.text('Andromeda Galaxy'));
    final secondName = tester.widget<Text>(find.text('Orion Nebula'));
    expect(firstName.style, secondName.style,
        reason: 'rank-#1 must not get a bigger title than other rows');

    // Neither ROW's own container carries a border (the old hero accent
    // outline) — chips inside the row have their own borders, so check the
    // nearest Container ancestor of each row's name, not every Container.
    for (final name in ['Andromeda Galaxy', 'Orion Nebula']) {
      final rowBox = tester.widget<Container>(find
          .ancestor(of: find.text(name), matching: find.byType(Container))
          .first);
      expect((rowBox.decoration as BoxDecoration?)?.border, isNull,
          reason: '"$name" row must not carry the hero accent border');
    }
  });
}


/// A target ranked for later tonight: its window opens 40 min from now.
TonightSkyObject _risingLater() => TonightSkyObject(
      id: 'LATER',
      name: 'Later Nebula',
      type: 'HII',
      magnitude: 7,
      raDeg: 0,
      decDeg: 0,
      altitudeDeg: 12,
      maxAltitudeDeg: 70,
      windowStartUtc: DateTime.now().toUtc().add(const Duration(minutes: 40)),
      windowEndUtc: DateTime.now().toUtc().add(const Duration(hours: 5)),
      integrationHours: 4.3,
      remainingHours: 4.3,
      framing: TonightFraming.good,
      score: 90,
    );

/// A target whose window is open right now.
TonightSkyObject _upNow() => TonightSkyObject(
      id: 'NOW',
      name: 'Now Nebula',
      type: 'HII',
      magnitude: 7,
      raDeg: 0,
      decDeg: 0,
      altitudeDeg: 60,
      maxAltitudeDeg: 70,
      windowStartUtc: DateTime.now().toUtc().subtract(const Duration(hours: 1)),
      windowEndUtc: DateTime.now().toUtc().add(const Duration(hours: 4)),
      integrationHours: 5,
      remainingHours: 4,
      framing: TonightFraming.good,
      score: 85,
    );

void _upNowTests() {
  testWidgets('a row that rises later says so, and "Up now" hides it',
      (tester) async {
    await tester.pumpWidget(_host(_RecordingClient(),
        objects: [_risingLater(), _upNow()]));
    await tester.pump();
    // Whole night by default: both listed, the later one honest about it.
    expect(find.text('Later Nebula'), findsOneWidget);
    expect(find.textContaining('rises into your window at'), findsOneWidget);
    expect(find.textContaining('open now'), findsOneWidget);

    await tester.tap(find.text('Up now'));
    await tester.pumpAndSettle();
    expect(find.text('Later Nebula'), findsNothing);
    expect(find.text('Now Nebula'), findsOneWidget);

    await tester.tap(find.text('Up now'));
    await tester.pumpAndSettle();
    expect(find.text('Later Nebula'), findsOneWidget);
  });

  testWidgets('Sort and filter: the panel sorts and filters as Simple Mode does',
      (tester) async {
    tester.view.physicalSize = const Size(800, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(_host(_RecordingClient(),
        objects: [_m31, _nam, _ngc]));
    await tester.pump();
    List<double> tops() => [
          for (final name in ['Andromeda Galaxy', 'Orion Nebula'])
            tester.getTopLeft(find.textContaining(name)).dy,
        ];
    expect(find.text('3 of 3 Targets'), findsOneWidget);
    expect(find.byKey(const Key('best-sort-altitude')), findsNothing,
        reason: 'folded until asked for');
    await tester.tap(find.byKey(const Key('best-controls-toggle')));
    await tester.pumpAndSettle();
    final before = tops();
    expect(before.first, lessThan(before.last));

    await tester.ensureVisible(find.byKey(const Key('best-type-nebula')));
    await tester.tap(find.byKey(const Key('best-type-nebula')));
    await tester.pumpAndSettle();
    expect(find.textContaining('Andromeda Galaxy'), findsNothing);
    expect(find.textContaining('Orion Nebula'), findsOneWidget);
    expect(find.text('2 of 3 Targets'), findsOneWidget);

    await tester.tap(find.byKey(const Key('best-type-nebula')));
    await tester.ensureVisible(find.byKey(const Key('best-type-planetary')));
    await tester.tap(find.byKey(const Key('best-type-planetary')));
    await tester.pumpAndSettle();
    expect(find.text('Your filters hide every Target.'), findsOneWidget);
    await tester.tap(find.text('Clear filters'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Andromeda Galaxy'), findsOneWidget);
  });

  testWidgets('"Up now" with nothing open explains when the next one opens',
      (tester) async {
    final container = ProviderContainer(overrides: [
      tonightsBestProvider.overrideWith((ref) async => [_risingLater()]),
      ...imagingSectionsFromRig(),
      sequenceApiProvider.overrideWith((ref) => _RecordingClient()),
      targetPreviewProvider.overrideWith((ref, key) async => null),
    ]);
    addTearDown(container.dispose);
    container.read(tonightsBestChoicesProvider.notifier).setShow(BestShow.upNow);
    await tester.pumpWidget(UncontrolledProviderScope(
      container: container,
      child: const MaterialApp(home: Scaffold(body: TonightSkyPanel())),
    ));
    await tester.pump();
    expect(find.textContaining('Nothing on the list is up right now'),
        findsOneWidget);
    expect(find.textContaining('The next one opens at'), findsOneWidget);
  });
}


void _offlineAddTests() {
  testWidgets('with no server the row add is live and saves a local draft',
      (tester) async {
    final drafts = _MemDrafts();
    final container = ProviderContainer(overrides: [
      tonightsBestProvider.overrideWith((ref) async => [_m31]),
      ...imagingSectionsFromRig(),
      sequenceApiProvider.overrideWith((ref) => null),
      draftSequenceServiceProvider.overrideWithValue(drafts),
      targetPreviewProvider.overrideWith((ref, key) async => null),
    ]);
    addTearDown(container.dispose);
    await tester.pumpWidget(UncontrolledProviderScope(
      container: container,
      child: const MaterialApp(home: Scaffold(body: TonightSkyPanel())),
    ));
    await tester.pump();
    final add = find.byTooltip(
        'Save as a draft run (no server — pushes when you reconnect)');
    expect(add, findsOneWidget);
    expect(tester.widget<IconButton>(find.ancestor(
            of: add, matching: find.byType(IconButton))).onPressed,
        isNotNull, reason: 'offline add must not be disabled');
    await tester.tap(add);
    await tester.pump();
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await tester.pump();
    expect(drafts.store, hasLength(1));
    expect(drafts.store.values.single.name, 'Andromeda Galaxy');
  });
}

/// In-memory draft store, so the offline add can be observed without disk.
class _MemDrafts extends DraftSequenceService {
  final store = <String, DraftSequence>{};
  @override
  Future<List<DraftSequence>> loadAll() async => store.values.toList();
  @override
  Future<void> save(DraftSequence draft) async => store[draft.id] = draft;
  @override
  Future<void> delete(String id) async => store.remove(id);
}

class _FixedStats extends StatsTargetsNotifier {
  _FixedStats(this._v);
  final List<StatsTarget>? _v;
  @override
  Future<List<StatsTarget>?> build() async => _v;
}

/// #1140 — the budget's inputs are auditable from the row, and banked hours
/// against the full tier read as a standing (complete / finishes tonight /
/// another night).
void _budgetTests() {
  final budget = computeIntegrationBudget(
    input: const OptimalSubInput(
      readNoiseE: 1.5,
      fullWellE: 50000,
      pixelSizeUm: 3.76,
      apertureMm: 91,
      focalLengthMm: 447,
      quantumEfficiency: 0.8,
      skyMagPerArcsec2: 18.5,
      filterBandwidthNm: 300,
    ),
    surfaceBrightnessMagArcsec2: 22, // full tier ≈ 10 h: room for a standing
    peakAltitudeDeg: 60,
  );
  TonightSkyObject withBudget({double remaining = 3.2}) => TonightSkyObject(
        id: 'M31',
        name: 'Andromeda Galaxy',
        type: 'galaxy',
        magnitude: 3.4,
        raDeg: 10.6847,
        decDeg: 41.269,
        altitudeDeg: 55,
        maxAltitudeDeg: 60,
        integrationHours: 6.3,
        remainingHours: remaining,
        surfaceBrightness: 22,
        score: 88,
        integrationBudget: budget.display,
        budgetFullHours: budget.full.hours,
        budget: budget,
      );

  Widget host(TonightSkyObject o, {List<StatsTarget>? stats}) => ProviderScope(
        overrides: [
          tonightsBestProvider.overrideWith((ref) async => [o]),
          ...imagingSectionsFromRig(),
          sequenceApiProvider.overrideWith((ref) => _RecordingClient()),
          targetPreviewProvider.overrideWith((ref, key) async => null),
          statsTargetsProvider.overrideWith(() => _FixedStats(stats)),
        ],
        child: const MaterialApp(home: Scaffold(body: TonightSkyPanel())),
      );

  testWidgets('#1140 the details popover lists the budget inputs', (tester) async {
    await tester.pumpWidget(host(withBudget()));
    await tester.pump();
    await tester.tap(find.byIcon(Icons.info_outline));
    await tester.pumpAndSettle();
    expect(find.text('Hours needed — how it was computed'), findsOneWidget);
    expect(find.textContaining('Surface brightness: 22.0 mag/arcsec²'), findsOneWidget);
    expect(find.textContaining('Sky flux:'), findsOneWidget);
    expect(find.textContaining('SNR goals: core 5'), findsOneWidget);
  });

  testWidgets('the hours formula and Glover attribution read in Dim Text', (
    tester,
  ) async {
    final o = TonightSkyObject(
      id: 'M31',
      name: 'Andromeda Galaxy',
      type: 'galaxy',
      magnitude: 3.4,
      raDeg: 10.6847,
      decDeg: 41.269,
      altitudeDeg: 55,
      maxAltitudeDeg: 60,
      integrationHours: 6.3,
      score: 88,
      scoreReasons: const ['fills the frame (+35)'],
      optimalSubS: 300,
      budget: budget,
    );
    await tester.pumpWidget(host(o));
    await tester.pump();
    // DESIGN.md: captions are Dim Text (5.8:1 on Panel Grey); Faint Text is
    // for disabled text and reads 2.4:1.
    Color? colorOf(String text) =>
        tester.widget<Text>(find.textContaining(text)).style?.color;
    await tester.tap(find.byIcon(Icons.info_outline));
    await tester.pumpAndSettle();
    expect(colorOf('T = SNR²'), AraColors.textSecondary);
    await tester.tap(find.text('Close'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Why?'));
    await tester.pump();
    expect(colorOf('Dr. Robin Glover'), AraColors.textSecondary);
  });

  testWidgets('#1140 banked hours past the full tier flag diminishing returns', (tester) async {
    final needed = budget.full.hours;
    await tester.pumpWidget(host(withBudget(), stats: [
      StatsTarget(targetName: 'Andromeda Galaxy', integrationHours: needed + 1),
    ]));
    await tester.pump();
    await tester.pump();
    expect(find.text('Tier complete — diminishing returns'), findsOneWidget);
    expect(find.textContaining('consider a new target'), findsOneWidget);
  });

  testWidgets('#1140 the remaining need is judged against tonight\'s window', (tester) async {
    final needed = budget.full.hours;
    await tester.pumpWidget(host(withBudget(remaining: 3.2), stats: [
      StatsTarget(targetName: 'M31', integrationHours: needed - 1),
    ]));
    await tester.pump();
    await tester.pump();
    expect(find.textContaining('to go — finishes tonight.'), findsOneWidget);
    expect(find.text('Tier complete — diminishing returns'), findsNothing);

    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(host(withBudget(remaining: 0.5), stats: [
      StatsTarget(targetName: 'M31', integrationHours: needed - 1),
    ]));
    await tester.pump();
    await tester.pump();
    expect(find.textContaining('to go — needs another night.'), findsOneWidget);
  });

  testWidgets('#1140 NEXTGEN §5 the header opens the Optimal Sub calculator seeded from the profile', (tester) async {
    tester.view.physicalSize = const Size(1400, 2000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final container = ProviderContainer(overrides: [
      tonightsBestProvider.overrideWith((ref) async => [_m31]),
    ]);
    addTearDown(container.dispose);
    await tester.pumpWidget(UncontrolledProviderScope(
      container: container,
      child: const MaterialApp(home: Scaffold(body: TonightSkyPanel())),
    ));
    await tester.pump();
    await tester.tap(find.byTooltip('Optimal Sub calculator'));
    await tester.pumpAndSettle();
    expect(find.text('Optimal Sub calculator'), findsOneWidget);
    // An unset profile (0 mm aperture…) is a sentence, not a crash.
    expect(find.textContaining('Needs a positive'), findsOneWidget);
  });

  testWidgets('#1140 the calculator opens seeded from the profile: first filter, its passband, its k, Tier-0 camera defaults', (tester) async {
    tester.view.physicalSize = const Size(1400, 2400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final container = ProviderContainer(overrides: [
      tonightsBestProvider.overrideWith((ref) async => [_m31]),
      opticsSettingsProvider.overrideWith(() => _SeededOptics(const TestOpticsSettings(
          focalLengthMm: 447, reducerFactor: 1.0, sensorWidthPx: 6248, sensorHeightPx: 4176, pixelSizeUm: 3.76, apertureMm: 91))),
      // Read noise / full well UNSET: the Tier-0 defaults must seed the rows.
      cameraElectronicsProvider.overrideWith(() => _SeededElectronics(const TestCameraElectronics(electronsPerAdu: 0.8, quantumEfficiencyPeak: 0.8))),
      siteSettingsProvider.overrideWith(() => _SeededSite(const TestSiteSettings(bortleClass: 4, sqmMagPerArcsec2: 21.3))),
      filterSetProvider.overrideWith(() => _SeededFilters(const FilterSetSettings(filters: [
        PlanningFilter(name: 'Ha 3nm', kind: FilterKind.ha, bandwidthNm: 3),
        PlanningFilter(name: 'L', kind: FilterKind.l),
      ]))),
      skyModelCalibrationProvider.overrideWith(() => _SeededSkyModel(SkyModelCalibration(
        fittedUtc: DateTime.utc(2026, 10, 13), framesConsidered: 9,
        filters: const [SkyModelFilterCalibration(kind: 'ha', bin: 1, k: 0.7, frameCount: 9, passed: true)]))),
    ]);
    addTearDown(container.dispose);
    await tester.pumpWidget(UncontrolledProviderScope(
      container: container,
      child: const MaterialApp(home: Scaffold(body: TonightSkyPanel())),
    ));
    await tester.pump();
    await container.read(skyModelCalibrationProvider.future);
    await tester.tap(find.byTooltip('Optimal Sub calculator'));
    await tester.pumpAndSettle();

    String row(String label) => tester.widget<EditableNumberRow>(find.widgetWithText(EditableNumberRow, label)).currentValue;
    expect(row('Filter passband (nm)'), '3', reason: "the first filter's declared passband");
    expect(row('Sky model calibration k'), '0.7', reason: "appliedK for the first filter's kind");
    expect(find.textContaining('(k 0.70 applied)'), findsOneWidget);
    expect(row('Sky brightness (mag/arcsec²)'), '21.3', reason: 'SQM beats Bortle');
    expect(row('Read noise (e⁻)'), '3.5', reason: 'Tier-0 default for an unset profile (defaultReadNoiseE)');
    expect(defaultReadNoiseE, 3.5);
    expect(row('Full well (e⁻)'), defaultFullWellE.toStringAsFixed(0));
    expect(row('Aperture (mm)'), '91');
    expect(find.textContaining('Suggested exposure:'), findsOneWidget);
  });

  test('aliasSuffix lists up to three other designations (#1267 item 4)', () {
    expect(aliasSuffix(const []), '');
    expect(aliasSuffix(const ['C 020', 'Sh2-117']), ' · also Sh2-117, C 020');
    expect(
      aliasSuffix(const ['2MASX J00424433+4116074', 'Messier 31', 'UGC 00454', 'M 31']),
      ' · also M 31',
    );
    expect(
      aliasSuffix(const ['LBN 1', 'Arp 2', 'IC 3', 'NGC 4', 'M 5']),
      ' · also M 5, NGC 4, IC 3, …',
    );
    expect(aliasSuffix(const ['2MASX J1', 'PGC 2']), '');
  });
}
