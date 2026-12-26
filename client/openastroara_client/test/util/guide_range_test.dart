import 'package:flutter_test/flutter_test.dart';
import 'package:openastroara/util/guide_range.dart';

DateTime _t(int hour, int minute, [int second = 0]) =>
    DateTime(2026, 10, 3, hour, minute, second);

void main() {
  test('a longer session takes longer steps', () {
    expect(guideRangeStep(const Duration(minutes: 4)).inMinutes, 1);
    expect(guideRangeStep(const Duration(minutes: 30)).inMinutes, 1);
    expect(guideRangeStep(const Duration(minutes: 70)).inMinutes, 5);
    expect(guideRangeStep(const Duration(hours: 5)).inMinutes, 10);
    expect(guideRangeStep(const Duration(hours: 40)).inMinutes, 60);
  });

  test('an end moves to the next round time, and stays in the session', () {
    // 70 minutes: steps of 5.
    final whole = (from: _t(21, 12, 8), to: _t(22, 22, 40));
    var r = stepGuideRange(whole, whole, start: true, on: true);
    expect(r, (from: _t(21, 15), to: whole.to));
    r = stepGuideRange(whole, r, start: true, on: true);
    expect(r.from, _t(21, 20));
    r = stepGuideRange(whole, r, start: false, on: false);
    expect(r, (from: _t(21, 20), to: _t(22, 20)));
    r = stepGuideRange(whole, r, start: false, on: true);
    expect(r.to, whole.to, reason: 'not past the end');
    r = stepGuideRange(whole, r, start: true, on: false);
    r = stepGuideRange(whole, r, start: true, on: false);
    expect(r, whole, reason: 'not before the start');
    expect(stepGuideRange(whole, r, start: true, on: false), whole);
  });

  test('the ends do not cross', () {
    final whole = (from: _t(21, 0), to: _t(22, 0));
    final short = (from: _t(21, 30), to: _t(21, 32));
    expect(stepGuideRange(whole, short, start: true, on: true), short);
    expect(stepGuideRange(whole, short, start: false, on: false), short);
  });

  test('a session over midnight steps through it', () {
    final whole = (from: _t(23, 40), to: DateTime(2026, 10, 4, 0, 40));
    var r = (from: _t(23, 58), to: whole.to);
    r = stepGuideRange(whole, r, start: true, on: true);
    expect(r.from, DateTime(2026, 10, 4));
    r = stepGuideRange(whole, r, start: true, on: false);
    expect(r.from, _t(23, 58));
  });
}
