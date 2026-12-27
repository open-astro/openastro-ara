import 'package:flutter_test/flutter_test.dart';
import 'package:openastroara/util/optimal_sub.dart';

/// The recommended length as a plan takes it: Ara's limits, the saturation
/// ceiling, and a number a person would type (#1532).
void main() {
  PlannedSub sub(double recommended, [double ceiling = 4000]) =>
      plannedSub(recommendedSec: recommended, ceilingSec: ceiling);

  test('a length inside the limits is only rounded, and no limit is named', () {
    expect(sub(126), (seconds: 130, limit: null));
    expect(sub(64.9), (seconds: 60, limit: null));
    expect(sub(47), (seconds: 45, limit: null));
  });

  test('a length outside 30 to 600 s is brought inside and the limit is named', () {
    expect(sub(8.8), (seconds: 30, limit: PlannedSubLimit.shortest));
    expect(sub(1264), (seconds: 600, limit: PlannedSubLimit.longest));
  });

  test('a limit that only does what rounding does is not named', () {
    expect(sub(29), (seconds: 30, limit: null));
    expect(sub(604), (seconds: 600, limit: null));
  });

  test('no planned sub is over the saturation ceiling, not even by rounding', () {
    expect(sub(8, 16), (seconds: 15, limit: PlannedSubLimit.saturation));
    expect(sub(3, 3.7), (seconds: 3, limit: PlannedSubLimit.saturation));
    expect(sub(0.2, 0.4), (seconds: 1, limit: PlannedSubLimit.saturation));
    // The floor is over the ceiling: the ceiling is the recommendation.
    expect(sub(58, 58), (seconds: 55, limit: null));
    expect(sub(126, 128), (seconds: 120, limit: null));
  });
}
