import 'package:flutter_test/flutter_test.dart';
import 'package:openastroara/models/sequence/imaging_run_body.dart' show FilterPlanStep, kSimpleFlatFrames;
import 'package:openastroara/state/simple_run_state.dart';

/// How far Simple Mode's queue is, when a target ended short of its frames.
void main() {
  SimpleTarget target(String name, {SimpleTargetFlats flats = SimpleTargetFlats.none}) => SimpleTarget(
    name: name,
    flats: flats,
    steps: const [
      FilterPlanStep(filterName: 'L', exposureSeconds: 60, frameCount: 10),
      FilterPlanStep(filterName: 'R', exposureSeconds: 60, frameCount: 10),
    ],
  );
  final three = [target('A'), target('B'), target('C')];
  const none = [0, 0];

  test('a target cut short keeps its own count, and the next one starts at nothing', () {
    final at = simpleProgress(three, 7, block: 'B', done: {'A': [4, 0], 'B': [3, 0], 'C': none});
    expect(at.current, 1);
    expect(at.rows, [[4, 0], [3, 0], none]);
  });

  test('between two targets and after the last, the count says where the plan is', () {
    expect(simpleProgress(three, 20, done: {'A': [10, 10], 'B': none, 'C': none}).current, 1);
    expect(simpleProgress(three, 44, done: {'A': [4, 0], 'B': [10, 10], 'C': [10, 10]}).current, 2);
  });

  test("a target cut short took no After target flats; a full one's come off the next one's count", () {
    final withFlats = [target('A', flats: SimpleTargetFlats.afterTarget), target('B')];
    expect(simpleProgress(withFlats, 7, block: 'B', done: {'A': [4, 0], 'B': [3, 0]}).rows, [[4, 0], [3, 0]]);
    final full = 20 + 2 * kSimpleFlatFrames + 3;
    expect(simpleProgress(withFlats, full, block: 'B', done: {'A': [10, 10], 'B': [3, 0]}).rows, [[10, 10], [3, 0]]);
  });

  test('without the count of the rig, or with another plan on it, the frames count in plan order', () {
    for (final done in <Map<String, List<int>>?>[null, {'X': none}]) {
      final at = simpleProgress(three, 23, block: 'B', done: done);
      expect(at.current, 1);
      expect(at.rows, [[10, 10], [3, 0], none]);
    }
  });
}
