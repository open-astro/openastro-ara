import 'dart:io';

import 'package:dio/dio.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openastroara/l10n/app_localizations.dart';
import 'package:openastroara/l10n_delegates.dart';
import 'package:openastroara/models/sequence/instruction_catalog.dart';
import 'package:openastroara/models/sequence/sequence_node.dart';
import 'package:openastroara/models/sequence/sequence_summary.dart';
import 'package:openastroara/models/sequence/sequence_share_export.dart';
import 'package:openastroara/models/sequence/draft_sequence.dart';
import 'package:openastroara/services/draft_sequence_service.dart';
import 'package:openastroara/models/sequence/nina_dom.dart';
import 'package:openastroara/models/sequence/slew_target_body.dart' show sequenceSchemaVersion;
import 'package:openastroara/models/server.dart';
import 'package:openastroara/services/sequence_api.dart';
import 'package:openastroara/services/server_api.dart' show ServerInfo;
import 'package:openastroara/state/box_state.dart' show newRigInfoProvider;
import 'package:openastroara/state/saved_server_state.dart' show activeServerProvider;
import 'package:openastroara/state/sequencer/draft_sequences_state.dart';
import 'package:openastroara/state/sequencer/sequence_list_state.dart';
import 'package:openastroara/util/nina_import.dart';
import 'package:openastroara/widgets/sequencer/sequence_import.dart';

/// create() returns a configured id (or throws); records what was sent —
/// the import flow now translates CLIENT-side and lands via the ordinary
/// idempotent create (PORT_DECISIONS 2026-07-15).
class _ImportClient implements SequenceClient {
  @override
  Future<SequenceDetail> addRunItem(
    String id, {
    required List<int> parentPath,
    int? index,
    required Map<String, dynamic> item,
  }) => throw UnimplementedError();
  @override
  Future<SequenceDetail> removeRunItem(String id, List<int> path) =>
      throw UnimplementedError();
  @override
  Future<SequenceDetail> moveRunItem(String id, List<int> path, int newIndex) =>
      throw UnimplementedError();
  @override
  Future<SequenceDetail> setRunFields(String id, List<FieldChange> changes,
          {String? baseModifiedUtc}) =>
      throw UnimplementedError();

  /// When set, create() throws this instead of throwOnImport's Exception —
  /// lets tests simulate a pure transport failure (DioException, response
  /// null) vs a daemon rejection.
  Object? throwError;
  @override
  Future<String> decideAutoFlats(
    String id, {
    required String choice,
    required bool remember,
  }) => throw UnimplementedError();
  @override
  Future<bool> deleteSequence(String id) => throw UnimplementedError();
  @override
  Future<SequenceValidationResult> validate(Map<String, dynamic> body) async =>
      const SequenceValidationResult(valid: true);
  _ImportClient({this.throwOnImport = false});
  final bool throwOnImport;
  String? lastName;
  Map<String, dynamic>? lastBody;
  String? lastKey;

  @override
  Future<SequencePage> list({int limit = 50, String? cursor}) async =>
      const SequencePage(items: []);
  @override
  Future<SequenceDetail> getSequenceDetail(String id) async =>
      SequenceDetail(id: id, name: id, body: const {});
  @override
  Future<SequenceDetail> updateSequence(
    String id, {
    String? name,
    String? description,
    Map<String, dynamic>? body,
  }) async => SequenceDetail(
    id: id,
    name: name ?? id,
    description: description,
    body: body ?? const {},
  );
  @override
  Future<SequenceNode> getSequence(String id) async =>
      SequenceNode(id: 'root', kind: SequenceNodeKind.root, displayName: id);
  @override
  Future<SequenceRunStateInfo?> getRunState(String id) async => null;
  @override
  Future<String> start(String id) async => 'op';
  @override
  Future<String> pause(String id) async => 'op';
  @override
  Future<String> pauseAfterFrame(String id) async => 'op';
  @override
  Future<String> resumeAtCameraAngle(String id) =>
      throw UnimplementedError();
  @override
  Future<String> resume(
    String id, {
    bool recenter = true,
    bool refocus = false,
  }) async => 'op';
  @override
  Future<String> skipTarget(String id) => throw UnimplementedError();
  @override
  Future<Map<String, List<int>>?> getPlanFrames(String id) async => null;
  @override
  Future<String> skipCurrent(String id) async => 'op';
  @override
  Future<String> abort(String id) async => 'op';
  @override
  Future<String> stop(String id) async => 'op';
  @override
  Future<SequenceShareExport> exportShare(String id) async =>
      throw UnimplementedError();
  @override
  Future<List<SequenceTemplate>> listTemplates() async => const [];
  @override
  Future<String> instantiateTemplate(String t, String n) async => 'new-seq';
  @override
  Future<String> create(
    String name,
    Map<String, dynamic> body, {
    String? description,
    String? idempotencyKey,
  }) async {
    lastName = name;
    lastBody = body;
    lastKey = idempotencyKey;
    if (throwError != null) throw throwError!;
    if (throwOnImport) throw Exception('boom');
    return 'imp-1';
  }

  @override
  void close() {}
}

/// In-memory draft store — widget tests can't await real file IO. Records
/// what the degraded/offline import path saved.
class _MemDraftService extends DraftSequenceService {
  final Map<String, DraftSequence> store = {};
  int _n = 0;

  @override
  String newId() => '${draftIdPrefix}mem-${_n++}';

  @override
  Future<List<DraftSequence>> loadAll() async => store.values.toList();

  @override
  Future<void> save(DraftSequence draft) async => store[draft.id] = draft;

  @override
  Future<void> delete(String id) async => store.remove(id);
}

/// A minimal NINA export: a root holding one exposure. Imports clean.
const _nina = <String, dynamic>{
  r'$type': 'NINA.Sequencer.Container.SequenceRootContainer, NINA.Sequencer',
  'Name': 'M42',
  'Items': {
    r'$values': [
      {
        r'$type':
            'NINA.Sequencer.SequenceItem.Imaging.TakeExposure, NINA.Sequencer',
        'ExposureTime': 60.0,
        'Gain': 100,
        'Offset': 10,
        'ImageType': 'LIGHT',
      },
    ],
  },
};

const _exampleType =
    'NINA.Plugin.Example.Instructions.ExampleInstruction, NINA.Plugin.Example';

/// The same export plus one instruction Ara does not ship: one placeholder, so
/// one warning.
const _ninaWithPlaceholder = <String, dynamic>{
  r'$type': 'NINA.Sequencer.Container.SequenceRootContainer, NINA.Sequencer',
  'Name': 'M42',
  'Items': {
    r'$values': [
      {r'$type': _exampleType, 'Strength': 5},
    ],
  },
};

/// A NINA export that runs only while the safety monitor says safe.
const _ninaWhileSafe = <String, dynamic>{
  ..._nina,
  'Conditions': {
    r'$values': [
      {r'$type': 'NINA.Sequencer.Conditions.SafetyMonitorCondition, NINA.Sequencer'},
    ],
  },
};

const _rig = AraServer(hostname: 'rig', port: 5555);

ServerInfo _info({bool safetyLoops = false}) => ServerInfo(
  name: 'rig',
  version: '0.0.1.0',
  apiVersion: 'v1',
  safetyLoops: safetyLoops,
);

const _placeholderWarning =
    '"$_exampleType" is not supported by OpenAstro Ara and was not imported. '
    'It stays in the sequence as a placeholder that is skipped when the '
    'sequence runs.';

/// A sequence shared from Ara: the format the daemon stores.
const _shared = <String, dynamic>{
  'schemaVersion': sequenceSchemaVersion,
  r'$type': sequentialContainerType,
  'Items': {
    r'$values': [
      {r'$type': takeExposureType, 'ExposureTime': 60.0},
    ],
  },
};

void main() {
  // Captures importSequenceFromJson's return value (the created id, or null on
  // failure) so tests can assert the contract the Load dialog relies on to
  // decide whether to close.
  late String? returnedId;
  late bool returned;

  Future<ProviderContainer> pump(
    WidgetTester tester,
    _ImportClient? client, {
    Map<String, dynamic> ninaJson = _nina,
    _MemDraftService? drafts,
    AraServer? rig,
    Future<ServerInfo> Function(AraServer)? info,
  }) async {
    returnedId = null;
    returned = false;
    final container = ProviderContainer(
      overrides: [
        sequenceApiProvider.overrideWithValue(client),
        activeServerProvider.overrideWithValue(rig),
        if (info != null) newRigInfoProvider.overrideWithValue(info),
        if (drafts != null)
          draftSequenceServiceProvider.overrideWithValue(drafts),
      ],
    );
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          localizationsDelegates: appLocalizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: Consumer(
              builder: (context, ref, _) {
                return ElevatedButton(
                  onPressed: () async {
                    final id = await importSequenceFromJson(
                      context,
                      ref,
                      name: 'M42',
                      ninaJson: ninaJson,
                    );
                    returnedId = id;
                    returned = true;
                  },
                  child: const Text('import'),
                );
              },
            ),
          ),
        ),
      ),
    );
    return container;
  }

  testWidgets('a sequence shared from Ara is uploaded as written, selected and confirmed', (
    tester,
  ) async {
    final client = _ImportClient();
    final container = await pump(tester, client, ninaJson: _shared);
    await tester.tap(find.text('import'));
    await tester.pumpAndSettle();

    expect(client.lastBody, _shared);
    expect(container.read(selectedSequenceIdProvider), 'imp-1');
    expect(find.textContaining('Imported "M42"'), findsOneWidget); // SnackBar
    // Returns the created id so the caller knows the import succeeded (→ closes
    // the Load dialog).
    expect(returned, isTrue);
    expect(returnedId, 'imp-1');
  });

  testWidgets('a clean NINA import uploads with no dialog', (tester) async {
    final client = _ImportClient();
    final container = await pump(tester, client);
    await tester.tap(find.text('import'));
    await tester.pumpAndSettle();

    expect(find.byType(AlertDialog), findsNothing);
    expect(client.lastBody!['schemaVersion'], sequenceSchemaVersion);
    expect(container.read(selectedSequenceIdProvider), 'imp-1');
    expect(find.textContaining('Imported "M42"'), findsOneWidget);
  });

  testWidgets('placeholder warnings are shown before anything is uploaded', (
    tester,
  ) async {
    final client = _ImportClient();
    final container = await pump(
      tester,
      client,
      ninaJson: _ninaWithPlaceholder,
    );
    await tester.tap(find.text('import'));
    await tester.pumpAndSettle();

    expect(find.textContaining(_placeholderWarning), findsOneWidget);
    expect(
      client.lastBody,
      isNull,
      reason: 'nothing is uploaded until the user confirms',
    );
    expect(returned, isFalse);

    await tester.tap(find.text('Import'));
    await tester.pumpAndSettle();

    expect(client.lastBody!['schemaVersion'], sequenceSchemaVersion);
    expect(container.read(selectedSequenceIdProvider), 'imp-1');
    expect(returnedId, 'imp-1');
  });

  testWidgets("the warnings are in the app's language, and one names the block that will not run", (
    tester,
  ) async {
    const type = 'NINA.Plugin.Example.LoopWhileExample, NINA.Plugin.Example';
    const loop = (what: NinaWarning.loop, name: type, where: 'M 31');
    const safety = (what: NinaWarning.safetyLoop, name: type, where: 'M 31');
    const device = (what: NinaWarning.device, name: 'Camera 7', where: 'connect-equipment');
    const step = (what: NinaWarning.step, name: _exampleType, where: '');
    final en = await AppLocalizations.delegate.load(const Locale('en'));
    expect(ninaWarningText(en, step), _placeholderWarning);
    expect(
      ninaWarningText(en, loop),
      'Ara does not know the loop condition "$type", so "M 31" does not run: '
      'everything in it is skipped. Remove the condition in the editor, or use '
      'another one.',
    );
    expect(
      ninaWarningText(en, device),
      'The device "Camera 7" of "connect-equipment" is not one of this rig\'s '
      'equipment roles. It was kept as found; assign it in the editor.',
    );
    final pt = await AppLocalizations.delegate.load(const Locale('pt', 'BR'));
    expect(ninaWarningText(pt, loop), contains('"M 31" não roda'));
    expect(ninaWarningText(pt, safety), contains('pula tudo o que há em "M 31"'));
    expect(ninaWarningText(pt, step), contains('é pulado quando a sequência roda'));
    expect(ninaWarningText(pt, device), contains('atribua-o no editor'));
  });

  for (final (what, rig, info, warned) in [
    ('a rig that says it runs them gives no warning', _rig, (AraServer _) async => _info(safetyLoops: true), false),
    ('an older rig is warned of', _rig, (AraServer _) async => _info(), true),
    ('a rig that does not answer is warned of', _rig, (AraServer _) async => throw StateError('no answer'), true),
    ('without a rig there is a warning too', null, (AraServer _) async => _info(safetyLoops: true), true),
  ]) {
    testWidgets('a NINA loop on the safety monitor: $what', (tester) async {
      final client = _ImportClient();
      await pump(tester, client, ninaJson: _ninaWhileSafe, rig: rig, info: info);
      await tester.tap(find.text('import'));
      await tester.pumpAndSettle();

      expect(
        find.text(
          '"M42" follows your safety monitor. If the rig\'s software is too old '
          'for that, it skips everything in "M42". Update the rig\'s software '
          'before you run this sequence.',
        ),
        warned ? findsOneWidget : findsNothing,
      );
      if (warned) {
        expect(client.lastBody, isNull);
        await tester.tap(find.text('Import'));
        await tester.pumpAndSettle();
      }
      expect(returnedId, 'imp-1');
    });
  }

  testWidgets('cancelling the warnings uploads nothing and selects nothing', (
    tester,
  ) async {
    final client = _ImportClient();
    final drafts = _MemDraftService();
    final container = await pump(
      tester,
      client,
      ninaJson: _ninaWithPlaceholder,
      drafts: drafts,
    );
    await tester.tap(find.text('import'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();

    expect(client.lastBody, isNull);
    expect(drafts.store, isEmpty);
    expect(container.read(selectedSequenceIdProvider), isNull);
    expect(returned, isTrue);
    expect(returnedId, isNull, reason: 'the Load dialog stays open');
  });

  for (final refused in <String, Map<String, dynamic>>{
    'a body with no \$type': {'Name': 'M42'},
    'a root that is not a container': {
      r'$type':
          'NINA.Sequencer.SequenceItem.Imaging.TakeExposure, NINA.Sequencer',
      'ExposureTime': 60.0,
    },
    'a shared node': {
      r'$type':
          'NINA.Sequencer.Container.SequenceRootContainer, NINA.Sequencer',
      'Items': {
        r'$values': [
          {
            r'$id': '3',
            r'$type': 'NINA.Sequencer.SequenceItem.Utility.Annotation, NINA.Sequencer',
          },
          {r'$ref': '3'},
        ],
      },
    },
  }.entries) {
    testWidgets('${refused.key} is refused and uploads nothing', (
      tester,
    ) async {
      final client = _ImportClient();
      final drafts = _MemDraftService();
      final container = await pump(
        tester,
        client,
        ninaJson: refused.value,
        drafts: drafts,
      );
      await tester.tap(find.text('import'));
      await tester.pumpAndSettle();

      expect(client.lastBody, isNull);
      expect(drafts.store, isEmpty);
      expect(container.read(selectedSequenceIdProvider), isNull);
      expect(returned, isTrue);
      expect(returnedId, isNull);
      expect(find.byType(AlertDialog), findsNothing);
      expect(
        find.textContaining('Couldn\'t import the sequence'),
        findsNothing,
        reason: 'a refusal says what is wrong with the file, not "check the connection"',
      );
      expect(
        find.text(
          refused.key == 'a shared node'
              ? 'This sequence has a shared node, which OpenAstro Ara cannot import.'
              : 'This file is not a NINA sequence.',
        ),
        findsOneWidget,
      );
    });
  }

  testWidgets('an import failure shows a SnackBar and selects nothing', (
    tester,
  ) async {
    final container = await pump(tester, _ImportClient(throwOnImport: true));
    await tester.tap(find.text('import'));
    await tester.pumpAndSettle();

    expect(find.textContaining("Couldn't import the sequence"), findsOneWidget);
    expect(container.read(selectedSequenceIdProvider), isNull);
    // Returns null on failure so the caller keeps the Load dialog open.
    expect(returned, isTrue);
    expect(returnedId, isNull);
  });

  testWidgets(
    'a pure transport failure degrades to a local draft with the same key',
    (tester) async {
      // A saved server isn't a reachable one: DioException with NO response
      // (link down) must not lose the translated result — it lands as a draft
      // stamped with the import key so the eventual push dedupes (#854 round 2).
      final client = _ImportClient()
        ..throwError = DioException(
          requestOptions: RequestOptions(path: '/sequences'),
          type: DioExceptionType.connectionError,
        );
      final drafts = _MemDraftService();
      await pump(tester, client, drafts: drafts);
      await tester.tap(find.text('import'));
      await tester.pumpAndSettle();

      expect(drafts.store, hasLength(1));
      final draft = drafts.store.values.single;
      expect(
        draft.pushKey,
        client.lastKey,
        reason: 'the draft reuses the key the failed create already sent',
      );
      expect(draft.pushKey, startsWith('import-'));
      expect(draft.body['schemaVersion'], sequenceSchemaVersion);
      expect(
        draft.body,
        client.lastBody,
        reason: 'the draft holds what the create sent',
      );
      expect(returnedId, draft.id, reason: 'caller closes the dialog');
    },
  );

  testWidgets('an offline import saves a draft the daemon can take later', (tester) async {
    final drafts = _MemDraftService();
    await pump(tester, null, drafts: drafts);
    await tester.tap(find.text('import'));
    await tester.pumpAndSettle();

    expect(
      drafts.store.values.single.body['schemaVersion'],
      sequenceSchemaVersion,
    );
    expect(returnedId, drafts.store.keys.single);
  });

  testWidgets('a daemon rejection (response present) does NOT create a draft', (
    tester,
  ) async {
    final client = _ImportClient()
      ..throwError = DioException(
        requestOptions: RequestOptions(path: '/sequences'),
        response: Response(
          requestOptions: RequestOptions(path: '/sequences'),
          statusCode: 422,
        ),
        type: DioExceptionType.badResponse,
      );
    final drafts = _MemDraftService();
    await pump(tester, client, drafts: drafts);
    await tester.tap(find.text('import'));
    await tester.pumpAndSettle();

    expect(
      drafts.store,
      isEmpty,
      reason: 'a rejected body would be rejected on push too',
    );
    expect(find.textContaining("Couldn't import the sequence"), findsOneWidget);
    expect(returnedId, isNull);
  });

  testWidgets(
    'creates via the ordinary endpoint: a body, a name and a key',
    (tester) async {
      final client = _ImportClient();
      await pump(tester, client);
      await tester.tap(find.text('import'));
      await tester.pumpAndSettle();
      expect(client.lastName, 'M42');
      expect(
        childrenOf(client.lastBody!).single[r'$type'],
        takeExposureType,
        reason: 'the body arrives with the names the editor knows',
      );
      expect(
        client.lastKey,
        startsWith('import-'),
        reason: 'imports ride the idempotent create (PR E)',
      );
    },
  );

  test('a file that is not JSON gets the one refusal sentence', () {
    expect(
      ninaFileErrorMessage(
        lookupAppLocalizations(const Locale('en')),
        NinaFileError.notJson,
      ),
      'This file is not a NINA sequence.',
    );
  });

  group('readNinaSequenceFile', () {
    late Directory tmp;
    setUp(
      () async => tmp = await Directory.systemTemp.createTemp('nina_import_'),
    );
    tearDown(() async => tmp.delete(recursive: true));

    test('parses a valid object and derives the name from the file', () async {
      final f = File('${tmp.path}/M42 Wide.json')
        ..writeAsStringSync('{"Name":"M42"}');
      final r = await readNinaSequenceFile(f.path);
      expect(r.ok, isTrue);
      expect(r.nina, const {'Name': 'M42'});
      expect(r.name, 'M42 Wide'); // basename minus .json
    });

    test('a non-object JSON body → notJson', () async {
      final f = File('${tmp.path}/arr.json')..writeAsStringSync('[1,2,3]');
      final r = await readNinaSequenceFile(f.path);
      expect(r.ok, isFalse);
      expect(r.error, NinaFileError.notJson);
    });

    test('unparseable content → notJson', () async {
      final f = File('${tmp.path}/junk.json')..writeAsStringSync('not json');
      final r = await readNinaSequenceFile(f.path);
      expect(r.error, NinaFileError.notJson);
    });

    test(
      'a missing/unreadable file degrades to readError, does not throw',
      () async {
        // length()/readAsString() on a nonexistent path throws FileSystemException;
        // it must be caught (not escape) and surface as a read error — distinct
        // from a parse failure so the user gets the right hint.
        final r = await readNinaSequenceFile('${tmp.path}/does-not-exist.json');
        expect(r.ok, isFalse);
        expect(r.error, NinaFileError.readError);
      },
    );

    test('an over-limit file → tooLarge (distinct from notJson)', () async {
      // Make the file one byte past the 32 MiB cap WITHOUT allocating a 32 MiB
      // string: seek past the cap and write a single byte (the length check
      // returns tooLarge before any content is read, so the bytes don't matter).
      final f = File('${tmp.path}/huge.json');
      final raf = await f.open(mode: FileMode.write);
      await raf.setPosition(32 * 1024 * 1024); // == _maxSequenceFileBytes
      await raf.writeByte(0x20); // → length is cap + 1
      await raf.close();
      final r = await readNinaSequenceFile(f.path);
      expect(r.ok, isFalse);
      expect(r.error, NinaFileError.tooLarge);
    });
  });
}
