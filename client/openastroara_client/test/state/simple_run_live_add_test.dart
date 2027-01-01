import 'dart:async';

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
import 'package:openastroara/state/alarm/local_emergency_stop_state.dart';
import 'package:openastroara/state/sequencer/create_imaging_run.dart';
import 'package:openastroara/state/sequencer/draft_sequences_state.dart';
import 'package:openastroara/state/sequencer/sequence_editor_state.dart';
import 'package:openastroara/state/sequencer/sequence_list_state.dart';
import 'package:openastroara/state/simple_messages_state.dart';
import 'package:openastroara/state/simple_run_state.dart';
import 'package:openastroara/state/sky_atlas/planetarium_selection_state.dart';

import '../support/imaging_sections.dart';

/// A target added while the queue runs (#1185), in Simple Mode and in the full
/// UI: it goes in before the Calibration block, and when that block has already
/// started it is refused in words, leaves nothing on the rig, and the plan that
/// runs stays open.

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
  /// Another list shows now, as after a read of the rig.
  void show(SimpleRun other) => state = other;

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

  /// How many of the next answers about the run get lost.
  int lostAnswers = 0;

  /// How many of the next answers about the run say it is still starting: it
  /// has no plan yet, so it refuses (409) a target.
  int startingAnswers = 0;

  /// The link drops as the Flats block is on its way.
  bool losesFlats = false;

  /// The run comes to the next block when the one before it is removed.
  bool overtakes = true;

  /// The run ends as a target is on its way to it.
  bool endsOnAdd = false;

  /// Nothing runs.
  bool over = false;

  /// Holds every removal until completed (a slow link).
  Completer<void>? removeGate;

  /// Holds the answer to every Pause until completed.
  Completer<void>? pauseGate;

  /// How many of the next writes of the stored plan land, and their answer gets
  /// lost.
  int lostWrites = 0;
  final calls = <String>[];
  final bodies = <String, Map<String, dynamic>>{
    'queue': calibrationQueueBody(calibrationBlockFrom(const {})),
  };

  List<Object?> get blocks => [
    for (final c in childrenOf(bodies['queue']!)) c['Name'],
  ];

  Never _noAnswer() => throw DioException.connectionError(
    requestOptions: RequestOptions(path: '/run'),
    reason: 'no route',
  );

  @override
  Future<SequenceRunStateInfo?> getRunState(String id) async {
    if (down || lostAnswers > 0) {
      if (lostAnswers > 0) lostAnswers--;
      _noAnswer();
    }
    if (id != 'queue' || over) return null;
    if (startingAnswers > 0) {
      startingAnswers--;
      return const SequenceRunStateInfo(
        sequenceId: 'queue',
        state: SequenceRunState.starting,
      );
    }
    return _running;
  }

  @override
  Future<SequenceDetail> getSequenceDetail(String id) async =>
      SequenceDetail(id: id, body: bodies[id] ?? const {});

  Never _refuse(int statusCode, [String? detail]) {
    final request = RequestOptions(path: '/run/items');
    throw DioException(
      requestOptions: request,
      response: Response(
        requestOptions: request,
        statusCode: statusCode,
        data: {'detail': ?detail},
      ),
    );
  }

  void _refuseLocked(int at) {
    if (at < started) _refuse(422);
  }

  @override
  Future<SequenceDetail> addRunItem(
    String id, {
    required List<int> parentPath,
    int? index,
    required Map<String, dynamic> item,
  }) async {
    calls.add('add');
    if (losesFlats && item['Name'] == kEndFlatsBlockName) _noAnswer();
    if (startingAnswers > 0) _refuse(409, _stillStarting);
    if (endsOnAdd) {
      over = true;
      _refuse(409);
    }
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
  Future<SequenceDetail> removeRunItem(String id, List<int> path) async {
    calls.add('remove');
    await removeGate?.future;
    _refuseLocked(path.single);
    final body = bodies[id]!;
    bodies[id] = withChildren(body, childrenOf(body)..removeAt(path.single));
    if (overtakes) started = path.single + 1;
    return SequenceDetail(id: id, body: bodies[id]!);
  }

  @override
  Future<SequenceDetail> updateSequence(
    String id, {
    String? name,
    String? description,
    Map<String, dynamic>? body,
  }) async {
    calls.add('update');
    bodies[id] = body!;
    if (lostWrites > 0) {
      lostWrites--;
      _noAnswer();
    }
    return SequenceDetail(id: id, body: body);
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
  Future<String> pause(String id) async {
    calls.add('pause');
    await pauseGate?.future;
    return 'op';
  }

  @override
  Future<String> pauseAfterFrame(String id) async {
    calls.add('pause after frame');
    return 'op';
  }

  @override
  Future<String> start(String id) async {
    calls.add('start');
    return 'op';
  }

  @override
  Future<String> stop(String id) async {
    calls.add('stop');
    return 'op';
  }

  /// The target in hand ends and the next block starts: none changes place.
  @override
  Future<String> skipTarget(String id) async {
    calls.add('skip');
    started++;
    return 'op';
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

/// The same target from a page of the full UI, which names no queue.
Future<ImagingRunResult?> _addInFull(ProviderContainer c) => createImagingRun(
  null,
  container: c,
  raDeg: 10.65,
  decDeg: 41.27,
  targetName: 'M31',
);

const _stillStarting = 'the run is still starting — try again in a moment';
const _ending = "The run is ending; this target can't join it. "
    'To image again, stop the run, then start a new plan.';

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

  test('in the full UI a target added after the Calibration block started is refused, and the plan that runs stays open', () async {
    final seq = _Seq(started: 1);
    final c = await _rig(seq);
    await expectLater(_addInFull(c), throwsA(isA<RunEndingException>()));
    await _expectQueueStillShown(c, seq);
  });

  test('in the full UI a target added as the run ends goes into the same plan', () async {
    final seq = _Seq(started: 1)..endsOnAdd = true;
    final c = await _rig(seq);
    final r = await _addInFull(c);
    expect(r!.appended, isTrue);
    expect(seq.calls, ['add', 'update']);
    expect(seq.blocks, ['M31', kCalibrationBlockName]);
    expect(seq.bodies.keys, ['queue'], reason: 'no second sequence');
  });

  test('one lost answer about the run: a target still joins the queue that runs', () async {
    final seq = _Seq(started: 0);
    final c = await _rig(seq);
    seq.lostAnswers = 1;
    expect(await c.read(simpleRunProvider.notifier).create(), isTrue);
    expect(seq.lostAnswers, 0, reason: 'precondition: an answer was lost');
    expect(seq.blocks, ['M31', kCalibrationBlockName]);
  });

  test('one lost answer about the run: an edited target stays in the queue that runs', () async {
    final seq = _Seq(started: 0)..overtakes = false;
    final c = await _rig(seq);
    final run = c.read(simpleRunProvider.notifier);
    expect(await run.create(), isTrue);
    seq.lostAnswers = 1;
    expect(await run.edit(0, _steps), isTrue);
    expect(seq.lostAnswers, 0, reason: 'precondition: an answer was lost');
    expect(seq.calls, ['add', 'remove', 'add']);
    expect(seq.blocks, ['M31', kCalibrationBlockName]);
  });

  test('one lost answer about the run: in the full UI too a target joins the plan that runs', () async {
    final seq = _Seq(started: 0);
    final c = await _rig(seq);
    seq.lostAnswers = 1;
    expect((await _addInFull(c))!.appended, isTrue);
    expect(seq.lostAnswers, 0, reason: 'precondition: an answer was lost');
    expect(seq.blocks, ['M31', kCalibrationBlockName]);
    expect(seq.bodies.keys, ['queue'], reason: 'no second sequence');
  });

  test('Undo never puts the removed Calibration block back as a target', () async {
    final seq = _Seq(started: 0)..overtakes = false;
    final c = await _rig(seq);
    final run = c.read(simpleRunProvider.notifier);
    expect(await run.create(), isTrue);
    final gone = c.read(simpleRunProvider).targets.last;
    await run.remove(kCalibrationBlockName);
    seq.calls.clear();
    expect(await run.restore(gone, 1), isFalse);
    expect(seq.calls, isEmpty);
    expect(seq.blocks, ['M31']);
    expect(c.read(simpleRunProvider).busy, isFalse);
  });

  test('Undo of the only target with End of night flats brings the Flats block back too', () async {
    final seq = _Seq(started: 0)..overtakes = false;
    final c = await _rig(seq);
    c.read(simpleRunPlanProvider.notifier).load(const [
      FilterPlanStep(filterName: 'L', exposureSeconds: 120, frameCount: 30),
    ]);
    c.read(simpleRunFlatsProvider.notifier).set(SimpleTargetFlats.endOfNight);
    final run = c.read(simpleRunProvider.notifier);
    expect(await run.create(), isTrue);
    final before = seq.blocks;
    final gone = c.read(simpleRunProvider).targets.first;
    await run.remove('M31');
    expect(seq.blocks, [kCalibrationBlockName], reason: 'precondition');
    expect(await run.restore(gone, 0), isTrue);
    expect(seq.blocks, ['M31', kEndFlatsBlockName, kCalibrationBlockName]);
    expect(seq.blocks, before);
    expect(c.read(simpleRunProvider).targets.map((t) => t.name), seq.blocks);
  });

  test('Undo of the only target with End of night flats, and the flats get lost on the way: the target is back, and the message names the flats', () async {
    final seq = _Seq(started: 0)..overtakes = false;
    final c = await _rig(seq);
    c.read(simpleRunPlanProvider.notifier).load(const [
      FilterPlanStep(filterName: 'L', exposureSeconds: 120, frameCount: 30),
    ]);
    c.read(simpleRunFlatsProvider.notifier).set(SimpleTargetFlats.endOfNight);
    final run = c.read(simpleRunProvider.notifier);
    expect(await run.create(), isTrue);
    final gone = c.read(simpleRunProvider).targets.first;
    await run.remove('M31');
    seq.losesFlats = true;
    expect(await run.restore(gone, 0), isTrue);
    expect(seq.blocks, ['M31', kCalibrationBlockName]);
    expect(c.read(simpleRunProvider).targets.map((t) => t.name), seq.blocks);
    expect(
      c.read(simpleMessagesProvider).single.title,
      startsWith("Couldn't add the end-of-night flats — your rig didn't answer."),
    );
    expect(c.read(simpleRunProvider).busy, isFalse);
  });

  test('Undo after the run came to the next target: it is back after that one, in the list as on the rig', () async {
    final seq = _Seq(started: 0)..overtakes = false;
    final c = await _rig(seq);
    final run = c.read(simpleRunProvider.notifier);
    expect(await run.addMosaic(_mosaic), isTrue);
    expect(await run.create(), isTrue);
    expect(seq.blocks, ['M31 1/2', 'M31 2/2', 'M31', kCalibrationBlockName]);
    final gone = c.read(simpleRunProvider).targets[1];
    await run.remove('M31 2/2');
    seq.started = 2; // M31 images now
    expect(await run.restore(gone, 1), isTrue);
    expect(seq.blocks, ['M31 1/2', 'M31', 'M31 2/2', kCalibrationBlockName]);
    expect(c.read(simpleRunProvider).targets.map((t) => t.name), seq.blocks);
    expect(
      c.read(simpleMessagesProvider).where((m) => m.kind == SimpleMessageKind.error),
      isEmpty,
    );
    expect(c.read(simpleRunProvider).busy, isFalse);
  });

  test('Undo of a target that was added again meanwhile says so, and the queue holds it once', () async {
    final seq = _Seq(started: 0)..overtakes = false;
    final c = await _rig(seq);
    final run = c.read(simpleRunProvider.notifier);
    expect(await run.create(), isTrue);
    final gone = c.read(simpleRunProvider).targets.first;
    await run.remove('M31');
    expect(await run.create(), isTrue);
    expect(await run.restore(gone, 0), isFalse);
    expect(seq.blocks, ['M31', kCalibrationBlockName]);
    expect(c.read(simpleRunProvider).targets.map((t) => t.name), seq.blocks);
    expect(c.read(simpleMessagesProvider).map((m) => m.title), [
      'M31 is already in the queue.',
    ]);
  });

  group('with three targets in the queue', () {
    late _Seq seq;
    late ProviderContainer c;
    late SimpleRunNotifier run;
    setUp(() async {
      seq = _Seq(started: 0)..overtakes = false;
      c = await _rig(seq);
      run = c.read(simpleRunProvider.notifier);
      expect(await run.addMosaic(_mosaic), isTrue);
      expect(await run.create(), isTrue);
      expect(seq.blocks, ['M31 1/2', 'M31 2/2', 'M31', kCalibrationBlockName]);
    });

    void expectBoth(List<String> names) {
      expect(seq.blocks, names);
      expect(c.read(simpleRunProvider).targets.map((t) => t.name), names);
      expect(c.read(simpleRunProvider).busy, isFalse);
    }

    test('two fast removals while the queue runs take out those two targets, not the third', () async {
      seq.removeGate = Completer<void>();
      final both = [run.remove('M31 1/2'), run.remove('M31 2/2')];
      await pumpEventQueue();
      seq.removeGate!.complete();
      expect(await Future.wait(both), [0, 0]);
      expectBoth(['M31', kCalibrationBlockName]);
    });

    test('Undo while the next removal is on its way waits for it, and the target is back in its place', () async {
      final gone = c.read(simpleRunProvider).targets.first;
      final at = await run.remove(gone.name);
      seq.removeGate = Completer<void>();
      final second = run.remove('M31 2/2');
      await pumpEventQueue();
      final undo = run.restore(gone, at!);
      await pumpEventQueue();
      seq.removeGate!.complete();
      expect(await second, 0);
      expect(await undo, isTrue);
      expectBoth(['M31 1/2', 'M31', kCalibrationBlockName]);
    });

    test('a removal right after an Undo waits for it', () async {
      final gone = c.read(simpleRunProvider).targets.first;
      final at = await run.remove(gone.name);
      final undo = run.restore(gone, at!);
      final removal = run.remove('M31');
      expect(await undo, isTrue);
      expect(await removal, 2);
      expectBoth(['M31 1/2', 'M31 2/2', kCalibrationBlockName]);
    });

    test('a removal the rig took, with the answer lost, takes the target out of the list', () async {
      // Standard's Sequence tab holds the queue too.
      c.read(sequenceEditorProvider.notifier).load(await seq.getSequenceDetail('queue'));
      seq
        ..over = true
        ..lostWrites = 1;
      expect(await run.remove('M31 1/2'), 0);
      expect(seq.lostWrites, 0, reason: 'precondition: an answer was lost');
      expectBoth(['M31 2/2', 'M31', kCalibrationBlockName]);
      expect(c.read(sequenceEditorProvider)!.body, seq.bodies['queue'], reason: 'the next target is added to this');
      expect(
        c.read(simpleMessagesProvider).where((m) => m.kind == SimpleMessageKind.error),
        isEmpty,
      );
    });

    test('a removal the rig refuses leaves the target in the list, and the next one still goes', () async {
      seq.started = 1; // M31 1/2 images now
      expect(await Future.wait([run.remove('M31 1/2'), run.remove('M31')]), [null, 2]);
      expectBoth(['M31 1/2', 'M31 2/2', kCalibrationBlockName]);
    });

    final controls = <String, Future<void> Function()>{
      'pause': () => run.pause(),
      'pause after frame': () => run.pauseAfterFrame(),
      'skip': () => run.skipTarget(),
    };
    for (final MapEntry(key: call, value: press) in controls.entries) {
      test('$call while a removal is on its way reaches the rig at once, and only the chosen target goes', () async {
        seq
          ..started = 1 // M31 1/2 images now
          ..removeGate = Completer<void>();
        final removal = run.remove('M31');
        await pumpEventQueue();
        await press();
        expect(seq.calls.last, call, reason: 'before the rig took the removal');
        expect(c.read(simpleRunProvider).busy, isTrue, reason: 'an edit still waits');
        seq.removeGate!.complete();
        expect(await removal, 2);
        expectBoth(['M31 1/2', 'M31 2/2', kCalibrationBlockName]);
      });
    }

    test('a start while a removal is on its way is refused in words, and the chosen target goes', () async {
      seq.removeGate = Completer<void>();
      final removal = run.remove('M31 1/2');
      await pumpEventQueue();
      expect(await run.startQueue(), isFalse);
      expect(
        c.read(simpleMessagesProvider).map((m) => m.title),
        contains('The queue is still updating on the rig. Try again in a moment.'),
      );
      seq.removeGate!.complete();
      expect(await removal, 0);
      expect(seq.calls, isNot(contains('start')));
      expectBoth(['M31 2/2', 'M31', kCalibrationBlockName]);
    });

    const busy = 'The queue is still updating on the rig. Try again in a moment.';
    List<String> said() => [
      for (final m in c.read(simpleMessagesProvider))
        if (m.kind == SimpleMessageKind.error) m.title,
    ];
    final changes = <String, Future<Object?> Function()>{
      'Add to queue': () => run.create(),
      'Plan my night': () => run.create(startsAt: DateTime(2026, 12, 16, 22)),
      'a mosaic': () => run.addMosaic(_mosaic),
      'a reorder': () => run.reorder(1, 0),
      'an edit': () => run.edit(1, _steps),
      'calibration frames': () => run.addCalibration(const {}),
      'a calibration run': () => run.runCalibration(const {}),
    };
    for (final MapEntry(key: change, value: press) in changes.entries) {
      test('$change while a removal is on its way is refused in words', () async {
        seq.removeGate = Completer<void>();
        final removal = run.remove('M31 1/2');
        await pumpEventQueue();
        final before = [...seq.calls];
        expect(await press(), anyOf(isFalse, isNull));
        expect(await press(), anyOf(isFalse, isNull));
        expect(said(), [busy], reason: 'one message, not one for each tap');
        expect(seq.calls, before);
        seq.removeGate!.complete();
        expect(await removal, 0);
        expectBoth(['M31 2/2', 'M31', kCalibrationBlockName]);
      });
    }

    final failing = <String, Future<Object?> Function()>{
      'Add to queue': () => run.create(),
      'a calibration run': () => run.runCalibration(const {}),
      'calibration frames': () => run.addCalibration(const {}),
    };
    for (final MapEntry(key: change, value: press) in failing.entries) {
      test('$change that fails leaves a Pause on its way alone', () async {
        seq
          ..down = true
          ..pauseGate = Completer<void>();
        final first = change == 'calibration frames' ? null : press();
        final pause = run.pause();
        expect(await (first ?? press()), anyOf(isFalse, isNull));
        expect(said(), hasLength(1));
        expect(c.read(simpleRunProvider).controlsBusy, isTrue);
        seq
          ..down = false
          ..pauseGate!.complete();
        await pause;
        expect(c.read(simpleRunProvider).busy, isFalse);
      });
    }

    test('Undo while a Pause is on its way waits for it, and the target is back in its place', () async {
      final gone = c.read(simpleRunProvider).targets.first;
      final at = await run.remove(gone.name);
      seq.pauseGate = Completer<void>();
      final pause = run.pause();
      final undo = run.restore(gone, at!);
      await pumpEventQueue();
      expect(seq.blocks, ['M31 2/2', 'M31', kCalibrationBlockName]);
      seq.pauseGate!.complete();
      await pause;
      expect(await undo, isTrue);
      expectBoth(['M31 1/2', 'M31 2/2', 'M31', kCalibrationBlockName]);
    });

    test('an Undo that waited puts nothing in another queue that shows by then', () async {
      final gone = c.read(simpleRunProvider).targets.first;
      final at = await run.remove(gone.name);
      seq.pauseGate = Completer<void>();
      final pause = run.pause();
      final undo = run.restore(gone, at!);
      await pumpEventQueue();
      seq.bodies['second'] = seq.bodies['queue']!;
      final other = SimpleRun(
        sequenceId: 'second',
        targets: c.read(simpleRunProvider).targets,
      );
      (run as _Queue).show(other);
      seq.pauseGate!.complete();
      await pause;
      expect(await undo, isFalse);
      expect(childrenOf(seq.bodies['second']!), hasLength(3));
      expect(c.read(simpleRunProvider).targets, hasLength(3));
    });

    test('a Pause that fails says so, and leaves another queue that shows by then as it is', () async {
      seq.pauseGate = Completer<void>();
      final pause = run.pause();
      await pumpEventQueue();
      (run as _Queue).show(
        SimpleRun(sequenceId: 'second', targets: c.read(simpleRunProvider).targets),
      );
      seq.pauseGate!.completeError(StateError('refused'));
      await pause;
      expect(said(), hasLength(1));
      expect(c.read(simpleRunProvider).started, isFalse);
    });

    test('Stop plan reaches the rig while a removal is on its way', () async {
      seq.removeGate = Completer<void>();
      final removal = run.remove('M31');
      await pumpEventQueue();
      await run.stop();
      expect(seq.calls.last, 'stop');
      seq.removeGate!.complete();
      expect(await removal, 2);
      expectBoth(['M31 1/2', 'M31 2/2', kCalibrationBlockName]);
    });

    test('an Emergency Stop does not end the removals on their way', () async {
      seq.removeGate = Completer<void>();
      final both = [run.remove('M31 1/2'), run.remove('M31')];
      await pumpEventQueue();
      c.read(localEmergencyStopProvider.notifier).pressed();
      seq.removeGate!.complete();
      expect(await Future.wait(both), [0, 1]);
      expectBoth(['M31 2/2', kCalibrationBlockName]);
    });

    test('a skip that starts the target on its way out: the rig keeps it, and so does the list', () async {
      seq
        ..started = 1
        ..removeGate = Completer<void>();
      final removal = run.remove('M31 2/2');
      await pumpEventQueue();
      await run.skipTarget();
      seq.removeGate!.complete();
      expect(await removal, isNull);
      expectBoth(['M31 1/2', 'M31 2/2', 'M31', kCalibrationBlockName]);
    });

    test('a Pause that fails after the removal is done does not bring the target back', () async {
      seq
        ..started = 1
        ..removeGate = Completer<void>()
        ..pauseGate = Completer<void>();
      final removal = run.remove('M31');
      await pumpEventQueue();
      final pause = run.pause();
      seq.removeGate!.complete();
      expect(await removal, 2);
      expect(c.read(simpleRunProvider).busy, isTrue, reason: 'the Pause is still on its way');
      seq.pauseGate!.completeError(StateError('refused'));
      await pause;
      expect(c.read(simpleRunProvider).pausing, isFalse);
      expectBoth(['M31 1/2', 'M31 2/2', kCalibrationBlockName]);
    });

    test('a Pause on its way stays so when the removal fails', () async {
      seq
        ..started = 1
        ..removeGate = Completer<void>()
        ..pauseGate = Completer<void>();
      final removal = run.remove('M31 1/2');
      await pumpEventQueue();
      final pause = run.pause();
      seq.removeGate!.complete();
      expect(await removal, isNull);
      expect(c.read(simpleRunProvider).busy, isTrue);
      expect(c.read(simpleRunProvider).pausing, isTrue);
      seq.pauseGate!.complete();
      await pause;
      expectBoth(['M31 1/2', 'M31 2/2', 'M31', kCalibrationBlockName]);
    });

    test('a removal that waited takes nothing out of another queue that shows by then', () async {
      seq.removeGate = Completer<void>();
      final both = [run.remove('M31 1/2'), run.remove('M31')];
      await pumpEventQueue();
      seq.bodies['second'] = seq.bodies['queue']!;
      final other = SimpleRun(
        sequenceId: 'second',
        targets: c.read(simpleRunProvider).targets,
      );
      (run as _Queue).show(other);
      seq.removeGate!.complete();
      expect(await Future.wait(both), [null, null]);
      expect(c.read(simpleRunProvider), same(other));
      expect(childrenOf(seq.bodies['second']!), hasLength(4));
      expect(seq.blocks, ['M31 2/2', 'M31', kCalibrationBlockName]);
    });
  });

  test('Undo after the target before it was removed too: the list has it before the Calibration block, as the rig', () async {
    final seq = _Seq(started: 0);
    final c = await _rig(seq);
    // It was second; now only the Calibration block is left.
    expect(
      await c.read(simpleRunProvider.notifier).restore(_waiting, 1),
      isTrue,
    );
    expect(seq.blocks, ['M31', kCalibrationBlockName]);
    expect(c.read(simpleRunProvider).targets.map((t) => t.name), seq.blocks);
  });

  testWidgets('a target added right after Start waits until the run has its plan, then joins it', (tester) async {
    final seq = _Seq(started: 0);
    final c = await _rig(seq);
    seq.startingAnswers = 3;
    final add = c.read(simpleRunProvider.notifier).create();
    await tester.pump(const Duration(seconds: 2));
    expect(await add, isTrue);
    expect(seq.calls, ['add']);
    expect(seq.blocks, ['M31', kCalibrationBlockName]);
  });

  testWidgets('in the full UI too a target added right after Start waits until the run has its plan', (tester) async {
    final seq = _Seq(started: 0);
    final c = await _rig(seq);
    seq.startingAnswers = 3;
    final add = _addInFull(c);
    await tester.pump(const Duration(seconds: 2));
    expect((await add)!.appended, isTrue);
    expect(seq.blocks, ['M31', kCalibrationBlockName]);
    expect(seq.bodies.keys, ['queue'], reason: 'no second sequence');
  });

  testWidgets('a run that takes too long to start: the refusal says that, not that the run is ending', (tester) async {
    final seq = _Seq(started: 0);
    final c = await _rig(seq);
    seq.startingAnswers = 100;
    final add = c.read(simpleRunProvider.notifier).create();
    await tester.pump(const Duration(seconds: 30));
    expect(await add, isFalse);
    expect(
      c.read(simpleMessagesProvider).single.title,
      contains(_stillStarting),
    );
    seq.startingAnswers = 0;
    await _expectQueueStillShown(c, seq);
  });

  test('in the full UI a target added while the rig does not answer makes no second plan and no draft, and the plan that runs stays open', () async {
    final seq = _Seq(started: 0);
    final c = await _rig(seq);
    seq.lostAnswers = 2; // then the link is back
    await expectLater(_addInFull(c), throwsA(isA<DioException>()));
    expect(seq.lostAnswers, 0, reason: 'precondition: both answers were lost');
    await _expectQueueStillShown(c, seq);
    seq.down = true;
    await expectLater(_addInFull(c), throwsA(isA<DioException>()));
    seq.down = false;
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

  test('a target added to a queue that does not run, while the rig does not answer: the error says why, and no draft is made', () async {
    final seq = _Seq(started: 0)..over = true;
    final c = await _rig(seq);
    seq.down = true;
    expect(await c.read(simpleRunProvider.notifier).create(), isFalse);
    expect(
      c.read(simpleMessagesProvider).single.title,
      startsWith("Couldn't create the plan — your rig didn't answer."),
    );
    expect(await c.read(draftSequencesProvider.future), isEmpty);
  });

  test('in the full UI a target added while the rig does not answer is still saved as a draft when the open plan does not run', () async {
    final seq = _Seq(started: 0)..over = true;
    final c = await _rig(seq);
    seq.down = true;
    expect((await _addInFull(c))!.draft, isTrue);
    expect(await c.read(draftSequencesProvider.future), hasLength(1));
  });
}
