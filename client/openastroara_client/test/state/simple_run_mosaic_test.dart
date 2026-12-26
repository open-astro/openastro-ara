import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openastroara/models/sequence/imaging_run_body.dart';
import 'package:openastroara/models/sequence/instruction_catalog.dart'
    show centerAndRotateType, slewScopeToRaDecType;
import 'package:openastroara/models/sequence/nina_dom.dart' show childrenOf;
import 'package:openastroara/models/sequence/sequence_summary.dart';
import 'package:openastroara/services/sequence_api.dart';
import 'package:openastroara/state/sequencer/sequence_list_state.dart';
import 'package:openastroara/state/simple_run_state.dart';
import 'package:openastroara/state/sky_atlas/planetarium_selection_state.dart';
import 'package:openastroara/util/input_coordinates.dart';

import '../support/imaging_sections.dart';

/// Simple Mode's Framing card adds a mosaic to its plan (ADR 0027, gap 9): the
/// panels the sky page drew reach the rig as one block each, in order, each
/// centred and turned to the box's angle.

/// What the page sends for a 2 × 2 mosaic of M 31 at 30°.
const _event = <String, Object?>{
  'type': 'addMosaic',
  'name': 'M 31',
  'raDeg': 10.68,
  'decDeg': 41.27,
  'rotationDeg': 30,
  'cols': 2,
  'rows': 2,
  'overlapPercent': 20,
  'panels': [
    {'raDeg': 10.0, 'decDeg': 41.8},
    {'raDeg': 11.4, 'decDeg': 41.8},
    {'raDeg': 10.0, 'decDeg': 40.7},
    {'raDeg': 11.4, 'decDeg': 40.7},
  ],
};

class _Sel extends PlanetariumSelectionNotifier {
  @override
  PlanetariumSelection? build() => null;
}

/// The rig as the Queue sees it: it keeps each sequence's body.
class _Seq implements SequenceClient {
  final bodies = <String, Map<String, dynamic>>{};
  var _n = 0;
  @override
  Future<String> create(
    String name,
    Map<String, dynamic> body, {
    String? description,
    String? idempotencyKey,
  }) async {
    final id = 'seq-${++_n}';
    bodies[id] = body;
    return id;
  }

  @override
  Future<SequenceDetail> getSequenceDetail(String id) async =>
      SequenceDetail(id: id, body: bodies[id] ?? const {});

  @override
  Future<SequenceDetail> updateSequence(
    String id, {
    String? name,
    String? description,
    Map<String, dynamic>? body,
  }) async {
    if (body != null) bodies[id] = body;
    return SequenceDetail(id: id, body: bodies[id] ?? const {});
  }

  @override
  Future<SequenceRunStateInfo?> getRunState(String id) async => null;
  @override
  Future<SequencePage> list({int limit = 50, String? cursor}) async =>
      const SequencePage(items: []);
  @override
  Future<bool> deleteSequence(String id) async => true;
  @override
  void close() {}
  @override
  void noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('${invocation.memberName}');
}

/// A target block's go-to: the Center and Rotate, or the centring slew (never
/// the blind one a focus-first block adds).
Map<String, dynamic> _goTo(Map<String, dynamic> body, String target) {
  final block = childrenOf(body)[indexOfTargetBlock(body, target)];
  final found = <Map<String, dynamic>>[];
  void walk(Map<String, dynamic> n) {
    final t = n[r'$type'];
    if (t == centerAndRotateType ||
        (t == slewScopeToRaDecType && n['Center'] != false)) {
      found.add(n);
    }
    for (final c in childrenOf(n)) {
      walk(c);
    }
  }

  walk(block);
  expect(found, hasLength(1), reason: '$target has one go-to');
  return found.single;
}

void main() {
  late _Seq seq;
  late ProviderContainer c;

  setUp(() {
    seq = _Seq();
    c = ProviderContainer(
      overrides: [
        ...imagingSectionsFromRig(),
        sequenceApiProvider.overrideWith((ref) => seq),
        planetariumSelectionProvider.overrideWith(_Sel.new),
      ],
    );
    addTearDown(c.dispose);
    c.read(simpleRunPlanProvider.notifier).load(const [
      FilterPlanStep(filterName: '', exposureSeconds: 120, frameCount: 30),
    ]);
  });

  test('the page\'s mosaic is read with its panels in order and its grid', () {
    final m = SimpleMosaic.fromEvent(_event)!;
    expect(m.name, 'M 31');
    expect(m.rotationDeg, 30);
    expect(m.panels, hasLength(4));
    expect(m.panels[1], (raDeg: 11.4, decDeg: 41.8));
    expect(m.grid, (cols: 2, rows: 2, overlapPercent: 20.0));
    expect(
      SimpleMosaic.fromEvent({..._event, 'panels': const []}),
      isNull,
      reason: 'one frame is no mosaic',
    );
  });

  test('Add 4 panels to the plan puts one centred, turned block per panel in the plan', () async {
    final run = c.read(simpleRunProvider.notifier);
    expect(await run.addMosaic(SimpleMosaic.fromEvent(_event)!), isTrue);
    final body = seq.bodies['seq-1']!;
    final names = [for (var i = 1; i <= 4; i++) 'M 31 $i/4'];
    expect(c.read(simpleRunProvider).targets.map((t) => t.name), names);
    for (final (i, name) in names.indexed) {
      final goTo = _goTo(body, name);
      expect(goTo[r'$type'], centerAndRotateType);
      expect(goTo['PositionAngle'], 30);
      final p = (_event['panels']! as List)[i] as Map;
      expect(
        goTo['Coordinates'],
        inputCoordinatesFromDeg(p['raDeg'] as double, p['decDeg'] as double),
      );
    }
  });

  test('two taps add the panels of a mosaic once', () async {
    final run = c.read(simpleRunProvider.notifier);
    final m = SimpleMosaic.fromEvent(_event)!;
    expect(await Future.wait([run.addMosaic(m), run.addMosaic(m)]), [
      true,
      false,
    ]);
    expect(seq.bodies, hasLength(1));
    expect(c.read(simpleRunProvider).targets, hasLength(4));
  });

  test(
    'the same mosaic twice is refused with the reason, and the plan keeps one',
    () async {
      final run = c.read(simpleRunProvider.notifier);
      final m = SimpleMosaic.fromEvent(_event)!;
      expect(await run.addMosaic(m), isTrue);
      expect(await run.addMosaic(m), isFalse);
      expect(c.read(simpleRunProvider).error, contains('M 31'));
      expect(c.read(simpleRunProvider).targets, hasLength(4));
    },
  );
}
