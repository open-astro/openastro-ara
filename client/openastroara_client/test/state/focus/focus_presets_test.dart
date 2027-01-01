import 'package:flutter_test/flutter_test.dart';
import 'package:openastroara/state/focus/focus_presets.dart';
import '../../support/settings_values.dart';

void main() {
  test('the three presets set the three triggers a plan has and keep the stored filter change (#1544, #2466)', () {
    final base = const TestAutofocusSettings().copyWith(runAfterFilterChange: false);
    final relaxed = withKeepFocusSharp(base, KeepFocusSharp.relaxed);
    expect(
      (
        relaxed.runAfterFilterChange,
        relaxed.triggerTempDeltaC,
        relaxed.triggerHfrDriftPct,
        relaxed.everyNHours,
      ),
      (false, 3.0, 25.0, 4),
    );
    final tight = withKeepFocusSharp(base, KeepFocusSharp.tight);
    expect(
      (
        tight.runAfterFilterChange,
        tight.triggerTempDeltaC,
        tight.triggerHfrDriftPct,
        tight.everyNHours,
      ),
      (false, 1.0, 10.0, 1),
    );
  });

  test('Normal is the profile default', () {
    expect(keepFocusSharpOf(const TestAutofocusSettings()), KeepFocusSharp.normal);
  });

  test('each preset round-trips; any one trigger changed reads Custom', () {
    for (final p in [
      KeepFocusSharp.relaxed,
      KeepFocusSharp.normal,
      KeepFocusSharp.tight,
    ]) {
      final s = withKeepFocusSharp(const TestAutofocusSettings(), p);
      expect(keepFocusSharpOf(s), p);
      expect(
        keepFocusSharpOf(s.copyWith(triggerTempDeltaC: p.tempC + 0.5)),
        KeepFocusSharp.custom,
      );
      expect(
        keepFocusSharpOf(s.copyWith(triggerHfrDriftPct: p.hfrPct + 1)),
        KeepFocusSharp.custom,
      );
      expect(
        keepFocusSharpOf(s.copyWith(everyNHours: p.hours + 1)),
        KeepFocusSharp.custom,
      );
      expect(
        keepFocusSharpOf(s.copyWith(runAfterFilterChange: false)),
        p,
        reason: 'no plan reads it (#2466)',
      );
    }
  });

  test('picking a preset over Custom overwrites the triggers', () {
    final custom = const TestAutofocusSettings().copyWith(
      triggerTempDeltaC: 7,
      everyNHours: 9,
    );
    expect(keepFocusSharpOf(custom), KeepFocusSharp.custom);
    expect(
      keepFocusSharpOf(withKeepFocusSharp(custom, KeepFocusSharp.tight)),
      KeepFocusSharp.tight,
    );
    // Custom is never applied.
    expect(withKeepFocusSharp(custom, KeepFocusSharp.custom), custom);
  });

  test('autofocus during plans is off when the three triggers a plan has are, whatever the filter change says (#2466)', () {
    final off = withAutofocusDuringPlansOff(const TestAutofocusSettings());
    expect(autofocusDuringPlans(off), isFalse);
    expect(keepFocusSharpOf(off), isNull);
    expect(off.runAfterFilterChange, isTrue, reason: 'the stored value is kept');
    for (final one in [
      off.copyWith(triggerTempDeltaC: 1),
      off.copyWith(triggerHfrDriftPct: 5),
      off.copyWith(everyNHours: 1),
    ]) {
      expect(autofocusDuringPlans(one), isTrue);
    }
  });
}
