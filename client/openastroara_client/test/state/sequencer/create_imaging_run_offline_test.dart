import 'package:dio/dio.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:openastroara/models/sequence/draft_sequence.dart';
import 'package:openastroara/services/draft_sequence_service.dart';
import 'package:openastroara/services/sequence_api.dart';
import 'package:openastroara/state/sequencer/create_imaging_run.dart';
import 'package:openastroara/state/sequencer/draft_sequences_state.dart';
import 'package:openastroara/state/sequencer/sequence_editor_state.dart';
import 'package:openastroara/state/sequencer/sequence_list_state.dart';
import 'package:openastroara/models/sequence/sequence_summary.dart';
import 'package:openastroara/models/sequence/instruction_catalog.dart';
import 'package:openastroara/state/settings/loaded_section.dart';
import 'package:openastroara/state/settings/phd2_settings_state.dart';
import '../../support/imaging_sections.dart';
import '../../support/settings_values.dart';
import '../../support/sub_length_rig.dart';

/// In-memory draft store — widget tests can't await real file IO.
/// Captures the key a degraded create stamps into the draft.
class _MemDraftService extends DraftSequenceService {
  final Map<String, DraftSequence> store = {};
  int _n = 0;

  @override
  String newId() => '$draftIdPrefix mem-${_n++}'.replaceAll(' ', '');

  @override
  Future<List<DraftSequence>> loadAll() async => store.values.toList();

  @override
  Future<void> save(DraftSequence draft) async => store[draft.id] = draft;

  @override
  Future<void> delete(String id) async => store.remove(id);
}

/// Daemon client whose create() throws a configurable error.
class _ThrowingClient implements SequenceClient {
  @override
  Future<SequenceDetail> addRunItem(String id,
          {required List<int> parentPath,
          int? index,
          required Map<String, dynamic> item}) =>
      throw UnimplementedError();
  @override
  Future<SequenceDetail> removeRunItem(String id, List<int> path) =>
      throw UnimplementedError();
  @override
  Future<SequenceDetail> moveRunItem(String id, List<int> path, int newIndex) =>
      throw UnimplementedError();

  _ThrowingClient(this.error);
  final Object error;

  @override
  Future<String> create(String name, Map<String, dynamic> body,
          {String? description, String? idempotencyKey}) async =>
      throw error;

  @override
  void noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('${invocation.memberName}');
}

class _GuiderPhd2 extends Phd2SettingsNotifier {
  @override
  LoadedSection<Phd2Settings> build() => LoadedSection(
      value: const TestPhd2Settings(guiderCamera: 'Alpaca Camera [rc91.lan:6800/1]'),
      source: SectionSource.rig);
}

void main() {
  late _MemDraftService drafts;

  setUp(() {
    drafts = _MemDraftService();
  });

  /// Mounts a Consumer so createImagingRun gets a real WidgetRef + context,
  /// runs it, and returns (result, error). Errors are captured AT CREATION —
  /// an error completing before a listener attaches would otherwise be
  /// reported by the test binding as an uncaught in-test exception.
  Future<({ImagingRunResult? result, Object? error})> run(
    WidgetTester tester, {
    required SequenceClient? api,
    ProviderContainer? container,
    bool guiding = true,
  }) async {
    final owned = container == null;
    container ??= ProviderContainer(overrides: [
      draftSequenceServiceProvider.overrideWithValue(drafts),
      ...imagingSectionsFromRig(),
      sequenceApiProvider.overrideWith((ref) => api),
    ]);
    if (owned) addTearDown(container.dispose);
    Future<({ImagingRunResult? result, Object? error})>? pending;
    await tester.pumpWidget(UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        home: Consumer(
          builder: (context, ref, _) => ElevatedButton(
            onPressed: () => pending = createImagingRun(ref,
                    raDeg: 10.7, decDeg: 41.3, targetName: 'M 31', guiding: guiding)
                .then<({ImagingRunResult? result, Object? error})>(
                    (r) => (result: r, error: null),
                    onError: (Object e) => (result: null, error: e)),
            child: const Text('go'),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('go'));
    await tester.pump();
    final outcome = await tester.runAsync(() => pending!);
    return outcome!;
  }

  testWidgets('no server: saves a local draft and reports draft:true',
      (tester) async {
    final outcome = await run(tester, api: null);
    final result = outcome.result;
    expect(outcome.error, isNull);
    expect(result, isNotNull);
    expect(result!.draft, isTrue);
    expect(isDraftSequenceId(result.sequenceId), isTrue);
    expect(drafts.store, hasLength(1));
    expect(drafts.store.values.single.name, 'M 31');
    // The draft body is a real run body, not a placeholder.
    expect(drafts.store.values.single.body, isNotEmpty);
  });

  testWidgets('#1532 no server: a target nobody was asked about gets the recommended sub', (
    tester,
  ) async {
    Future<String> draft(List<Override> rig) async {
      drafts.store.clear();
      final c = ProviderContainer(overrides: [
        draftSequenceServiceProvider.overrideWithValue(drafts),
        ...rig,
        ...imagingSectionsFromRig(
          defaults: const TestImagingDefaults(
            defaultExposure: Duration(seconds: 300),
          ),
        ),
        sequenceApiProvider.overrideWith((ref) => null),
      ]);
      addTearDown(c.dispose);
      await run(tester, api: null, container: c);
      await tester.pumpWidget(const SizedBox());
      return drafts.store.values.single.body.toString();
    }

    // No filter set: a broadband frame, which needs 9 s here, and 30 s is the
    // shortest Ara plans.
    expect(await draft(subLengthRig()), contains('ExposureTime: 30.0'));
    expect(await draft(const []), contains('ExposureTime: 300.0'));
  });

  testWidgets('no server: the draft is cooked from the rig the settings describe',
      (tester) async {
    // Offline there is no daemon to ask, so a guider counts when the profile
    // names its camera: with one, Start Guiding rides into the draft; without,
    // it does not (the night of 2026-10-02 a rig with a guider got none).
    final plain = ProviderContainer(overrides: [
      draftSequenceServiceProvider.overrideWithValue(drafts),
      ...imagingSectionsFromRig(),
      sequenceApiProvider.overrideWith((ref) => null),
    ]);
    addTearDown(plain.dispose);
    await run(tester, api: null, container: plain);
    expect(drafts.store.values.single.body.toString(),
        isNot(contains(startGuidingType)));
    drafts.store.clear();

    final guided = ProviderContainer(overrides: [
      draftSequenceServiceProvider.overrideWithValue(drafts),
      ...imagingSectionsFromRig(),
      sequenceApiProvider.overrideWith((ref) => null),
      phd2SettingsProvider.overrideWith(_GuiderPhd2.new),
    ]);
    addTearDown(guided.dispose);
    await run(tester, api: null, container: guided);
    expect(drafts.store.values.single.body.toString(),
        contains(startGuidingType));
    // Drain the feedback SnackBar's timer before the tree goes away.
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('no server, no guider: a cache with no unguided section stops '
      'the create, and no draft is saved', (tester) async {
    final c = ProviderContainer(overrides: [
      draftSequenceServiceProvider.overrideWithValue(drafts),
      ...imagingSectionsFromRig(unguided: null),
      sequenceApiProvider.overrideWith((ref) => null),
    ]);
    addTearDown(c.dispose);
    final outcome = await run(tester, api: null, container: c);
    expect(outcome.error, isA<SectionNotLoadedException>(),
        reason: 'an unguided run needs the guard and probe settings');
    expect(drafts.store, isEmpty);
  });

  testWidgets('no server, a guider named: the draft is built with no unguided '
      'section, which a guided run never reads', (tester) async {
    final c = ProviderContainer(overrides: [
      draftSequenceServiceProvider.overrideWithValue(drafts),
      ...imagingSectionsFromRig(unguided: null),
      sequenceApiProvider.overrideWith((ref) => null),
      phd2SettingsProvider.overrideWith(_GuiderPhd2.new),
    ]);
    addTearDown(c.dispose);
    final outcome = await run(tester, api: null, container: c);
    expect(outcome.error, isNull);
    expect(drafts.store.values.single.body.toString(),
        contains(startGuidingType));
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('no server: a target without guiding stops the guider first, in a new '
      'draft and in an open one', (tester) async {
    final c = ProviderContainer(overrides: [
      draftSequenceServiceProvider.overrideWithValue(drafts),
      ...imagingSectionsFromRig(),
      sequenceApiProvider.overrideWith((ref) => null),
      phd2SettingsProvider.overrideWith(_GuiderPhd2.new),
    ]);
    addTearDown(c.dispose);
    await run(tester, api: null, container: c, guiding: false);
    expect(stopGuidingType.allMatches(drafts.store.values.single.body.toString()), hasLength(1));
    await run(tester, api: null, container: c, guiding: false);
    expect(stopGuidingType.allMatches(drafts.store.values.single.body.toString()), hasLength(2));
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('no server: a second add APPENDS to the open draft', (tester) async {
    final container = ProviderContainer(overrides: [
      draftSequenceServiceProvider.overrideWithValue(drafts),
      ...imagingSectionsFromRig(),
      sequenceApiProvider.overrideWith((ref) => null),
    ]);
    addTearDown(container.dispose);
    final first = await run(tester, api: null, container: container);
    final draftId = first.result!.sequenceId;
    expect(drafts.store, hasLength(1));
    final before = drafts.store[draftId]!.body.toString();

    // The first create selected its draft; the next target must land IN it
    // (one multi-target night plan), not as a second draft — the planner's
    // "Add all" builds the run this way.
    final second = await run(tester, api: null, container: container);
    expect(second.error, isNull);
    expect(second.result!.draft, isTrue);
    expect(second.result!.appended, isTrue);
    expect(second.result!.sequenceId, draftId);
    expect(drafts.store, hasLength(1), reason: 'no second draft');
    final after = drafts.store[draftId]!.body.toString();
    expect(after.length, greaterThan(before.length));
    expect('M 31'.allMatches(after).length,
        greaterThan('M 31'.allMatches(before).length));
  });

  testWidgets('offline append starts from the editor\'s UNSAVED working copy',
      (tester) async {
    final container = ProviderContainer(overrides: [
      draftSequenceServiceProvider.overrideWithValue(drafts),
      ...imagingSectionsFromRig(),
      sequenceApiProvider.overrideWith((ref) => null),
    ]);
    addTearDown(container.dispose);
    final first = await run(tester, api: null, container: container);
    final draftId = first.result!.sequenceId;
    // The Run tab opens the draft; the user edits it and does NOT save. The
    // editor's working copy carries a marker the stored body doesn't.
    final stored = drafts.store[draftId]!;
    final edited = Map<String, dynamic>.from(stored.body)
      ..['Name'] = 'EDITED-BUT-UNSAVED';
    container.read(sequenceEditorProvider.notifier).load(
        SequenceDetail(id: draftId, name: stored.name, body: edited));

    final second = await run(tester, api: null, container: container);
    expect(second.result!.appended, isTrue);
    // The edit survived: the saved draft is the editor's copy + the target.
    expect(drafts.store[draftId]!.body['Name'], 'EDITED-BUT-UNSAVED');
    expect(container.read(sequenceEditorProvider)!.body['Name'],
        'EDITED-BUT-UNSAVED');
  });

  testWidgets('feedback copy: an appended draft says added, a new one says saved',
      (tester) async {
    late ScaffoldMessengerState messenger;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Builder(builder: (context) {
          messenger = ScaffoldMessenger.of(context);
          return const SizedBox();
        }),
      ),
    ));
    showImagingRunFeedback(messenger,
        targetName: 'M 42',
        result: const ImagingRunResult('draft:x', appended: true, draft: true));
    await tester.pump();
    expect(find.text('Added "M 42" to the offline draft.'), findsOneWidget);
    messenger.hideCurrentSnackBar();
    await tester.pumpAndSettle();
    showImagingRunFeedback(messenger,
        targetName: 'M 31',
        result: const ImagingRunResult('draft:y', appended: false, draft: true));
    await tester.pump();
    expect(find.textContaining('Saved "M 31" as an offline draft'), findsOneWidget);
  });

  testWidgets(
      'unreachable daemon (DioException without response) degrades to a draft',
      (tester) async {
    final api = _ThrowingClient(DioException(
      requestOptions: RequestOptions(path: '/api/v1/sequences'),
      type: DioExceptionType.connectionError,
    ));
    final outcome = await run(tester, api: api);
    expect(outcome.error, isNull);
    expect(outcome.result?.draft, isTrue);
    expect(drafts.store, hasLength(1));
  });

  testWidgets(
      'daemon rejection (DioException WITH a response) rethrows — no silent draft',
      (tester) async {
    final api = _ThrowingClient(DioException(
      requestOptions: RequestOptions(path: '/api/v1/sequences'),
      response: Response(
          requestOptions: RequestOptions(path: '/api/v1/sequences'),
          statusCode: 422),
      type: DioExceptionType.badResponse,
    ));
    final outcome = await run(tester, api: api);
    expect(outcome.result, isNull);
    expect(outcome.error, isA<DioException>());
    expect((outcome.error as DioException).response?.statusCode, 422);
    expect(drafts.store, isEmpty);
  });

  testWidgets('a degraded create stamps its idempotency key into the draft',
      (tester) async {
    final api = _ThrowingClient(DioException(
      requestOptions: RequestOptions(path: '/api/v1/sequences'),
      type: DioExceptionType.connectionError,
    ));
    final outcome = await run(tester, api: api);
    expect(outcome.result?.draft, isTrue);
    final draft = drafts.store.values.single;
    expect(draft.pushKey, isNotNull,
        reason: 'the eventual push must reuse the original create key so the '
            'daemon dedupes if the "failed" create actually landed');
    expect(draft.pushKey, startsWith('run-'));
  });
}
