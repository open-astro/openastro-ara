import 'package:flutter_test/flutter_test.dart';
import 'package:openastroara/util/once_a_day.dart';

void main() {
  test('what is done once a day waits for the rest of the day, also after the clock was set back', () {
    final last = DateTime.utc(2027, 1, 10, 20);
    Duration at(Duration later) => untilNextDay(last, last.add(later));
    expect(untilNextDay(null, last), Duration.zero);
    expect(at(Duration.zero), const Duration(days: 1));
    expect(at(const Duration(hours: 23)), const Duration(hours: 1));
    expect(at(const Duration(days: 1)), Duration.zero);
    expect(at(const Duration(days: 9)), Duration.zero);
    expect(at(const Duration(hours: -1)), const Duration(hours: 23));
    expect(at(const Duration(days: -9)), Duration.zero);
  });
}
