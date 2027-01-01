import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openastroara/models/sequence/imaging_run_body.dart';
import 'package:openastroara/models/sequence/nina_dom.dart' show childrenOf, withChildren;
import 'package:openastroara/models/sequence/rig_capabilities.dart';
import 'package:openastroara/models/sequence/run_start_body.dart';
import 'package:openastroara/models/sequence/sequence_summary.dart';
import 'package:openastroara/services/sequence_api.dart';
import 'package:openastroara/state/profile_management_state.dart';
import 'package:openastroara/state/sequencer/sequence_list_state.dart';
import 'package:openastroara/state/settings/safety_policies_state.dart';
import 'package:openastroara/state/simple_run_state.dart';
import 'package:openastroara/state/sky_atlas/planetarium_selection_state.dart';

import '../support/fake_section_rig.dart';
import '../support/imaging_sections.dart';
import '../support/safety_section.dart';
import '../support/settings_values.dart';

/// #2456: whether Simple Mode's queue parks the mount at its end is the
/// setting "Park the mount at the end", as it is saved on the rig.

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

const _m42 = PlanetariumSelection(
  name: 'M42',
  kind: 'Nebula',
  raHours: 5.59,
  decDeg: -5.39,
  raJ2000Hours: 5.59,
  decJ2000Deg: -5.39,
  altDeg: 30,
  maxAltDeg: 45,
);

const _mosaic = SimpleMosaic(
  name: 'M 31',
  raDeg: 10.65,
  decDeg: 41.27,
  rotationDeg: 0,
  panels: [(raDeg: 10, decDeg: 41.27), (raDeg: 11.3, decDeg: 41.27)],
);

class _Sel extends PlanetariumSelectionNotifier {
  @override
  PlanetariumSelection? build() => _m31;
}

/// The rig as the queue sees it: it keeps the bodies, and takes a block into a
/// queue that [runs] as the daemon does.
class _Seq implements SequenceClient {
  final bodies = <String, Map<String, dynamic>>{};
  final started = <String>[];
  bool runs = false;

  SequenceDetail _detail(String id) => SequenceDetail(id: id, body: bodies[id]!);

  @override
  Future<String> create(
    String name,
    Map<String, dynamic> body, {
    String? description,
    String? idempotencyKey,
  }) async {
    bodies['queue'] = body;
    return 'queue';
  }

  @override
  Future<SequenceDetail> getSequenceDetail(String id) async => _detail(id);

  @override
  Future<SequenceDetail> updateSequence(
    String id, {
    String? name,
    String? description,
    Map<String, dynamic>? body,
  }) async {
    if (body != null) bodies[id] = body;
    return _detail(id);
  }

  @override
  Future<SequenceDetail> addRunItem(
    String id, {
    required List<int> parentPath,
    int? index,
    required Map<String, dynamic> item,
  }) async {
    final body = bodies[id]!;
    bodies[id] = withChildren(body, [...childrenOf(body)]..insert(index!, item));
    return _detail(id);
  }

  @override
  Future<String> start(String id) async {
    started.add(id);
    return 'op';
  }

  @override
  Future<SequenceRunStateInfo?> getRunState(String id) async => runs
      ? SequenceRunStateInfo(sequenceId: id, state: SequenceRunState.running)
      : null;
  @override
  Future<SequencePage> list({int limit = 50, String? cursor}) async =>
      SequencePage(items: [
        for (final id in bodies.keys)
          SequenceListItem(id: id, name: id, description: kSimpleQueueDescription),
      ]);
  @override
  void close() {}
  @override
  void noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('${invocation.memberName}');
}

void main() {
  late _Seq seq;
  late ProviderContainer c;
  SimpleRunNotifier run() => c.read(simpleRunProvider.notifier);
  bool parks() => parksAtEnd(seq.bodies['queue']!);

  void rig({bool? park}) {
    seq = _Seq();
    final safety = FakeSafetySection(
      initial: park == null ? null : TestSafetyPolicies(parkIfNoMoreTargets: park),
    );
    c = ProviderContainer(
      overrides: [
        ...imagingSectionsFromRig(),
        profileApiProvider.overrideWithValue(FakeSectionRig({'site': rigDefaults['site']}).api()),
        safetyPoliciesProvider.overrideWith(() => safety),
        sequenceApiProvider.overrideWith((ref) => seq),
        planetariumSelectionProvider.overrideWith(_Sel.new),
      ],
    );
    addTearDown(c.dispose);
    c.read(simpleRunPlanProvider.notifier).load(const [
      FilterPlanStep(filterName: '', exposureSeconds: 120, frameCount: 30),
    ]);
  }

  /// The app opens again, or another device does, on the same rig: its setting
  /// is [park] now, or cannot be read.
  Future<void> reopen({bool? park}) async {
    final onRig = seq.bodies;
    rig(park: park);
    seq.bodies.addAll(onRig);
    await run().readFromRig();
  }

  Future<void> save({required bool park}) => c
      .read(safetyPoliciesProvider.notifier)
      .editAndSave((p) => p.copyWith(parkIfNoMoreTargets: park));

  for (final (what, add) in [
    ('a target', (SimpleRunNotifier r) => r.create()),
    ('a mosaic', (SimpleRunNotifier r) => r.addMosaic(_mosaic)),
  ]) {
    test('a new queue made with $what parks when the setting is on, not when it is off', () async {
      // Nothing read the setting before: the queue loads it.
      rig(park: true);
      expect(await add(run()), isTrue);
      expect(parks(), isTrue);

      rig(park: false);
      expect(await add(run()), isTrue);
      expect(parks(), isFalse);
    });

    test('a new queue made with $what parks when the setting cannot be read', () async {
      rig();
      expect(await add(run()), isTrue);
      expect(parks(), isTrue);
      expect(c.read(simpleRunProvider).parks, isTrue);
    });
  }

  test('the setting at Start decides for a queue made before it changed', () async {
    for (final made in [true, false]) {
      rig(park: made);
      expect(await run().create(), isTrue);
      await save(park: !made);
      expect(parks(), made, reason: 'the queue is as it was until Start');
      expect(await run().startQueue(), isTrue);
      expect(parks(), !made);
      expect(c.read(simpleRunProvider).parks, !made, reason: 'the screens say what the rig does');
      expect(seq.started, ['queue']);
    }
  });

  test('a queue read back from the rig says whether its own steps park', () async {
    for (final made in [true, false]) {
      rig(park: made);
      expect(await run().create(), isTrue);
      await reopen(park: !made);
      expect(c.read(simpleRunProvider).sequenceId, 'queue');
      expect(c.read(simpleRunProvider).parks, made);
    }
  });

  test('a change of the setting that nobody saved does not count at Start', () async {
    rig(park: true);
    expect(await run().create(), isTrue);
    c.read(safetyPoliciesProvider.notifier).setParkIfNoMoreTargets(false);
    expect(await run().startQueue(), isTrue);
    expect(parks(), isTrue);
  });

  test('a queue keeps its steps when the setting cannot be read at Start', () async {
    rig(park: false);
    expect(await run().create(), isTrue);
    await reopen();
    expect(await run().startQueue(), isTrue);
    expect(parks(), isFalse);
    expect(seq.started, ['queue']);
  });

  test('a running queue keeps its own end, also with a target added after the setting changed', () async {
    for (final made in [true, false]) {
      rig(park: made);
      expect(await run().create(), isTrue);
      expect(await run().startQueue(), isTrue);
      seq.runs = true;
      await save(park: !made);
      c.read(planetariumSelectionProvider.notifier).set(_m42);
      expect(await run().create(), isTrue);
      expect(indexOfTargetBlock(seq.bodies['queue']!, 'M42'), isPositive);
      expect(parks(), made);
    }
  });

  test('a queue of calibration frames alone never gets the park', () async {
    rig(park: true);
    final block = endFlatsBlock(['L'], RigCapabilities.everything);
    expect(await run().runCalibration(block), 'queue');
    expect(seq.started, ['queue']);
    expect(parks(), isFalse);
  });

  test('calibration frames left alone in a queue lose the park of its target', () async {
    rig(park: true);
    expect(await run().create(), isTrue);
    final block = endFlatsBlock(['L'], RigCapabilities.everything);
    expect(await run().addCalibration(block), isTrue);
    expect(await run().remove(0), isTrue);
    expect(parks(), isTrue, reason: 'the queue is as it was until Start');
    expect(await run().startQueue(), isTrue);
    expect(parks(), isFalse);
    expect(c.read(simpleRunProvider).parks, isFalse);
  });
}
