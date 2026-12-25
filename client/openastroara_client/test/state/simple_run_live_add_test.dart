import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openastroara/models/sequence/imaging_run_body.dart';
import 'package:openastroara/models/sequence/nina_dom.dart'
    show childrenOf, withChildren;
import 'package:openastroara/models/sequence/sequence_summary.dart';
import 'package:openastroara/services/sequence_api.dart';
import 'package:openastroara/state/sequencer/sequence_list_state.dart';
import 'package:openastroara/state/simple_run_state.dart';
import 'package:openastroara/state/sky_atlas/planetarium_selection_state.dart';

import '../support/imaging_sections.dart';

/// A target picked in Simple Mode while its queue runs (#1185): it goes in
/// before the Calibration block, and when that block has already started it is
/// refused in words and leaves nothing on the rig.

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

class _RunState extends SequenceRunStateNotifier {
  @override
  Future<SequenceRunStateInfo?> build() async => _running;
}

/// A queue that holds only its Calibration block.
class _Queue extends SimpleRunNotifier {
  @override
  SimpleRun build() => const SimpleRun(
    sequenceId: 'queue',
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
  final int started;
  final calls = <String>[];
  final bodies = <String, Map<String, dynamic>>{
    'queue': calibrationQueueBody(calibrationBlockFrom(const {})),
  };

  List<Object?> get blocks => [
    for (final c in childrenOf(bodies['queue']!)) c['Name'],
  ];

  @override
  Future<SequenceRunStateInfo?> getRunState(String id) async => _running;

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

  @override
  Future<String> create(
    String name,
    Map<String, dynamic> body, {
    String? description,
    String? idempotencyKey,
  }) async {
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

Future<ProviderContainer> _rig(_Seq seq) async {
  final c = ProviderContainer(
    overrides: [
      ...imagingSectionsFromRig(),
      sequenceApiProvider.overrideWith((ref) => seq),
      planetariumSelectionProvider.overrideWith(_Sel.new),
      sequenceRunStateProvider.overrideWith(_RunState.new),
      simpleRunProvider.overrideWith(_Queue.new),
    ],
  );
  addTearDown(c.dispose);
  c.listen(sequenceRunStateProvider, (_, _) {});
  await c.read(sequenceRunStateProvider.future);
  c.read(simpleRunPlanProvider.notifier).load(const [
    FilterPlanStep(filterName: '', exposureSeconds: 120, frameCount: 30),
  ]);
  return c;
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

  test('a target added after the Calibration block started is refused in words and leaves nothing on the rig', () async {
    final seq = _Seq(started: 1);
    final c = await _rig(seq);
    expect(await c.read(simpleRunProvider.notifier).create(), isFalse);
    expect(
      c.read(simpleRunProvider).error,
      "The run is ending; this target can't join it.",
    );
    expect(seq.blocks, [kCalibrationBlockName]);
    expect(seq.bodies.keys, ['queue'], reason: 'no second sequence');
  });
}
