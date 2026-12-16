import 'package:flutter_test/flutter_test.dart';
import 'package:openastroara/services/profile_api.dart';
import 'package:openastroara/state/settings/safety_policies_state.dart';

import '../../support/settings_values.dart';

/// #2044 — Simple Mode's "At the meridian" value and the wire fields it writes.
void main() {
  test('At the meridian writes minutes-after and the window end, and leaves the stop before it', () {
    for (final pause in [5, 20]) {
      final p = withFlipAfterMeridianMin(
        TestSafetyPolicies(meridianPauseMin: pause),
        15,
      );
      expect(
        (p.meridianPauseMin, p.minutesAfterMeridian, p.maxMinutesAfterMeridian),
        (pause, 15, 20),
      );
    }
  });

  test('the meridian window and stop-before fields round-trip on the wire, Off as null', () {
    final json = ProfileApi.safetyPoliciesToJson(
      const TestSafetyPolicies(
        minutesAfterMeridian: 15,
        maxMinutesAfterMeridian: 20,
        stopBeforeMeridianMin: 10,
      ),
    );
    expect(json['minutes_after_meridian'], 15);
    expect(json['max_minutes_after_meridian'], 20);
    expect(json['stop_before_meridian_min'], 10);
    final back = ProfileApi.safetyPoliciesFromJson(json);
    expect(
      (back.minutesAfterMeridian, back.maxMinutesAfterMeridian, back.stopBeforeMeridianMin),
      (15, 20, 10),
    );
    final off = ProfileApi.safetyPoliciesToJson(const TestSafetyPolicies());
    expect(off.containsKey('stop_before_meridian_min'), isTrue);
    expect(off['stop_before_meridian_min'], isNull);
    expect(ProfileApi.safetyPoliciesFromJson(off).stopBeforeMeridianMin, 0);
  });

  test('a rig that sends no meridian window does not load, so no default is saved over it', () {
    for (final key in [
      'minutes_after_meridian',
      'max_minutes_after_meridian',
      'stop_before_meridian_min',
    ]) {
      final json = ProfileApi.safetyPoliciesToJson(const TestSafetyPolicies())..remove(key);
      expect(() => ProfileApi.safetyPoliciesFromJson(json), throwsA(anything), reason: key);
    }
  });
}
