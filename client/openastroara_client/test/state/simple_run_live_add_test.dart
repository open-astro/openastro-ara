import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openastroara/models/sequence/draft_sequence.dart';
import 'package:openastroara/models/sequence/imaging_run_body.dart';
import 'package:openastroara/models/sequence/nina_dom.dart'
    show childrenOf, withChildren;
import 'package:openastroara/models/sequence/sequence_summary.dart';
import 'package:openastroara/services/draft_sequence_service.dart';
import 'package:openastroara/services/sequence_api.dart';
import 'package:openastroara/state/sequencer/draft_sequences_state.dart';
import 'package:openastroara/state/sequencer/sequence_list_state.dart';
import 'package:openastroara/state/simple_messages_state.dart';
import 'package:openastroara/state/simple_run_state.dart';
import 'package:openastroara/state/sky_atlas/planetarium_selection_state.dart';

import '../support/imaging_sections.dart';

/// A target added in Simple Mode while its queue runs (#1185): it goes in
/// before the Calibration block, and when that block has already started it is
/// refused in words, leaves nothing on the rig, and Plan still shows the run.

const _m31 = PlanetariumSelection(
  name: 'M31',
  kind: 'Galaxy',
  raHours: 0.73,
  decDeg: 41.4,
  raJ2000Hours: 0.71,
  decJ2000Deg: 41.27,
  altDeg: 62.4,
  maxAltDeg: 74.2,
);

class _Sel extends PlanetariumSelectionNotifier {
  @override
  PlanetariumSelection? build() => _m31;
}

const _running = SequenceRunStateInfo(
  sequenceId: 'queue',
  state: SequenceRunState.running,
);

const _steps = [
  FilterPlanStep(filterName: '', exposureSeconds: 120, frameCount: 30),
];

const _waiting = SimpleTarget(
  name: 'M31',
  steps: _steps,
  raDeg: 10.65,
  decDeg: 41.27,
);

const _mosaic = SimpleMosaic(
  name: 'M31',
  raDeg: 10.65,
  decDeg: 41.27,
  rotationDeg: 0,
  panels: [(raDeg: 10, decDeg: 41.27), (raDeg: 11.3, decDeg: 41.27)],
);

/// A queue that runs and holds only its Calibration block.
class _Queue extends SimpleRunNotifier {
  @override
  SimpleRun build() => const SimpleRun(
    sequenceId: 'queue',
    started: true,
    targets: [
      SimpleTarget(
        name: kCalibrationBlockName,
        calibration: true,
        steps: [
          FilterPlanStep(filterName: '', exposureSeconds: 1, frameCount: 1),
        ],
      ),
    ],
  );
}

/// The rig while the queue runs: as the daemon, it refuses (422) a place at or
/// before a started block.
class _Seq implements SequenceClient {
  _Seq({required this.started});

  /// How many of the queue's blocks have started.
  int started;

  /// The link to the rig is down.
  bool down = false;
  final calls = <String>[];
  final bodies = <String, Map<String, dynamic>>{
    'queue': calibrationQueueBody(calibrationBlockFrom(const {})),
  };

  List<Object?> get blocks => [
    for (final c in childrenOf(bodies['queue']!)) c['Name'],
  ];

  @override
  Future<SequenceRunStateInfo?> getRunState(String id) async {
    if (down) {
      throw DioException.connectionError(
        requestOptions: RequestOptions(path: '/run'),
        reason: 'no route',
      );
    }
    return id == 'queue' ? _running : null;
  }

  @override
  Future<SequenceDetail> getSequenceDetail(String id) async =>
      SequenceDetail(id: id, body: bodies[id] ?? const {});

  void _refuseLocked(int at) {
    if (at >= started) return;
    final request = RequestOptions(path: '/run/items');
    throw DioException(
      requestOptions: request,
      response: Response(requestOptions: request, statusCode: 422),
    );
  }

  @override
  Future<SequenceDetail> addRunItem(
    String id, {
    required List<int> parentPath,
    int? index,
    required Map<String, dynamic> item,
  }) async {
    calls.add('add');
    _refuseLocked(index!);
    final body = bodies[id]!;
    bodies[id] = withChildren(body, childrenOf(body)..insert(index, item));
    return SequenceDetail(id: id, body: bodies[id]!);
  }

  @override
  Future<SequenceDetail> moveRunItem(
    String id,
    List<int> path,
    int newIndex,
  ) async {
    calls.add('move');
    _refuseLocked(newIndex);
    final body = bodies[id]!;
    final kids = childrenOf(body);
    kids.insert(newIndex, kids.removeAt(path.single));
    bodies[id] = withChildren(body, kids);
    return SequenceDetail(id: id, body: bodies[id]!);
  }

  /// The block goes, and the run comes to the next one, which starts.
  @override
  Future<SequenceDetail> removeRunItem(String id, List<int> path) async {
    final body = bodies[id]!;
    bodies[id] = withChildren(body, childrenOf(body)..removeAt(path.single));
    started = path.single + 1;
    return SequenceDetail(id: id, body: bodies[id]!);
  }

  @override
  Future<String> create(
    String name,
    Map<String, dynamic> body, {
    String? description,
    String? idempotencyKey,
  }) async {
    await getRunState(name); // the link, as every call
    bodies['second'] = body;
    return 'second';
  }

  @override
  Future<bool> deleteSequence(String id) async => bodies.remove(id) != null;
  @override
  Future<SequencePage> list({int limit = 50, String? cursor}) async =>
      const SequencePage(items: []);
  @override
  void close() {}
  @override
  void noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('${invocation.memberName}');
}

class _Drafts extends DraftSequenceService {
  final _saved = <DraftSequence>[];

  @override
  Future<List<DraftSequence>> loadAll() async => [..._saved];
  @override
  Future<void> save(DraftSequence draft) async => _saved.add(draft);
}

Future<ProviderContainer> _rig(_Seq seq) async {
  final c = ProviderContainer(
    overrides: [
      ...imagingSectionsFromRig(),
      sequenceApiProvider.overrideWith((ref) => seq),
      planetariumSelectionProvider.overrideWith(_Sel.new),
      simpleRunProvider.overrideWith(_Queue.new),
      draftSequenceServiceProvider.overrideWithValue(_Drafts()),
    ],
  );
  addTearDown(c.dispose);
  c.read(selectedSequenceIdProvider.notifier).select('queue');
  // The real one: it follows the sequence that is open.
  c.listen(sequenceRunStateProvider, (_, _) {});
  await c.read(sequenceRunStateProvider.future);
  c.read(simpleRunPlanProvider.notifier).load(_steps);
  return c;
}

const _ending = "The run is ending; this target can't join it.";

/// The refused target left nothing on the rig, and the queue that runs is still
/// the one Plan shows: the shutter offers Pause, and Stop reaches it.
Future<void> _expectQueueStillShown(ProviderContainer c, _Seq seq) async {
  expect(seq.bodies.keys, ['queue'], reason: 'no second sequence');
  expect(seq.blocks, [kCalibrationBlockName]);
  expect(await c.read(draftSequencesProvider.future), isEmpty);
  expect(c.read(selectedSequenceIdProvider), 'queue');
  expect(
    simpleRunPhase(
      c.read(simpleRunProvider),
      await c.read(sequenceRunStateProvider.future),
    ),
    SimpleRunPhase.imaging,
  );
  expect(c.read(simpleRunProvider).busy, isFalse);
}

void main() {
  test('a target added while the queue runs goes in before the Calibration block, with no move after it', () async {
    final seq = _Seq(started: 0);
    final c = await _rig(seq);
    expect(await c.read(simpleRunProvider.notifier).create(), isTrue);
    expect(seq.blocks, ['M31', kCalibrationBlockName]);
    expect(seq.calls, ['add']);
    expect(c.read(simpleRunProvider).targets.map((t) => t.name), [
      'M31',
      kCalibrationBlockName,
    ]);
  });

  test('a target added after the Calibration block started is refused in words, and Plan still shows the run', () async {
    final seq = _Seq(started: 1);
    final c = await _rig(seq);
    expect(await c.read(simpleRunProvider.notifier).create(), isFalse);
    expect(c.read(simpleRunProvider).error, _ending);
    await _expectQueueStillShown(c, seq);
  });

  test('a mosaic added after the Calibration block started is refused in words, and Plan still shows the run', () async {
    final seq = _Seq(started: 1);
    final c = await _rig(seq);
    expect(
      await c.read(simpleRunProvider.notifier).addMosaic(_mosaic),
      isFalse,
    );
    expect(c.read(simpleRunProvider).error, _ending);
    await _expectQueueStillShown(c, seq);
  });

  test('Undo of a removed target after the Calibration block started is refused in words, and Plan still shows the run', () async {
    final seq = _Seq(started: 1);
    final c = await _rig(seq);
    expect(
      await c.read(simpleRunProvider.notifier).restore(_waiting, 0),
      isFalse,
    );
    expect(c.read(simpleMessagesProvider).map((m) => m.title), [_ending]);
    await _expectQueueStillShown(c, seq);
  });

  test('an edit that the Calibration block overtakes is refused in words, and Plan still shows the run', () async {
    final seq = _Seq(started: 0);
    final c = await _rig(seq);
    final run = c.read(simpleRunProvider.notifier);
    expect(await run.create(), isTrue);
    expect(await run.edit(0, _steps), isFalse);
    expect(c.read(simpleMessagesProvider).map((m) => m.title), [_ending]);
    expect(c.read(simpleRunProvider).targets.map((t) => t.name), [
      kCalibrationBlockName,
    ]);
    await _expectQueueStillShown(c, seq);
  });

  test('a target added while the rig does not answer makes no draft, and Plan still shows the run', () async {
    final seq = _Seq(started: 0);
    final c = await _rig(seq);
    seq.down = true;
    expect(await c.read(simpleRunProvider.notifier).create(), isFalse);
    expect(
      c.read(simpleMessagesProvider).single.title,
      startsWith("Couldn't create the plan"),
    );
    await _expectQueueStillShown(c, seq);
  });
}
