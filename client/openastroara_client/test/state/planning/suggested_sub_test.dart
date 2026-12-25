import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openastroara/state/planning/sky_model_calibration_state.dart';
import 'package:openastroara/state/planning/suggested_sub.dart';
import 'package:openastroara/state/settings/filter_set_state.dart';
import 'package:openastroara/state/settings/optics_settings_state.dart';
import 'package:openastroara/util/optimal_sub.dart' show PlannedSubLimit;
import 'package:openastroara/util/optimal_sub_local.dart' show OptimalSubGap;

import '../../support/fake_section_rig.dart';
import '../../support/imaging_sections.dart';
import '../../support/settings_values.dart';
import '../../support/sub_length_rig.dart';

/// The one resolver behind every plan's sub length (#1532).
void main() {
  test('each filter has its own sub, whatever the default exposure is', () {
    for (final seconds in [5, 300, 900]) {
      final inputs = subInputs(
        imaging: TestImagingDefaults(
          defaultExposure: Duration(seconds: seconds),
        ),
      );
      final l = inputs.of(filterName: 'L'), ha = inputs.of(filterName: 'Ha');
      expect(l.seconds, 30, reason: 'default $seconds s');
      expect(l.limit, PlannedSubLimit.shortest);
      expect(ha.seconds, 130, reason: 'default $seconds s');
      expect(ha.limit, isNull);
      expect(l.recommended && ha.recommended, isTrue);
    }
  });

  test('a row with no filter name takes the sub of the filter that is on the camera', () {
    const duo = FilterSetSettings(
      filters: [PlanningFilter(name: 'L-eXtreme', kind: FilterKind.duo, bandwidthNm: 7)],
    );
    expect(subInputs(filterSet: duo).of().seconds, 130);
    expect(subInputs(filterSet: null).of().seconds, 30, reason: 'broadband');
  });

  test('what is missing is said, and the default exposure is used', () {
    SuggestedSub sub(SuggestedSubInputs inputs, [String filter = 'L']) =>
        inputs.of(filterName: filter);
    for (final (what, sub) in [
      (OptimalSubGap.optics, sub(subInputs(optics: const TestOpticsSettings()))),
      (OptimalSubGap.notLoaded, sub(subInputs(optics: null))),
      (OptimalSubGap.notLoaded, sub(subInputs(site: null))),
      (OptimalSubGap.filter, sub(subInputs(), 'Clear')),
    ]) {
      expect(sub.missing?.gap, what);
      expect(sub.seconds, 5, reason: '$what');
      expect(sub.recommended, isFalse);
      expect(sub.fitOf(1), isNull, reason: 'nothing to judge it by');
    }
    expect(subInputs(optics: null, imaging: null).defaultSeconds, isNull);
  });

  test('a sub is too short under the read-noise floor and too long over the ceiling', () {
    final ha = subInputs().of(filterName: 'Ha');
    expect(ha.fitOf(60), SubLengthFit.tooShort);
    expect(ha.fitOf(130), isNull);
    expect(ha.fitOf(600), isNull);
    expect(ha.fitOf(ha.result!.ceilingSec + 1), SubLengthFit.tooLong);
  });

  test('a length that Ara\'s own limits gave is never outside the range', () {
    final longest = subInputs(
      site: const TestSiteSettings(bortleClass: 1),
    ).of(filterName: 'Ha');
    expect(longest.limit, PlannedSubLimit.longest);
    expect(longest.result!.floorSec, greaterThan(600));
    expect(longest.fitOf(600), isNull);
    expect(longest.fitOf(300), SubLengthFit.tooShort);

    final bright = subInputs(
      electronics: const TestCameraElectronics(
        readNoiseE: 1.5,
        fullWellE: 1,
        quantumEfficiencyPeak: 0.8,
      ),
    ).of(filterName: 'L');
    expect(bright.limit, PlannedSubLimit.saturation);
    expect(bright.seconds, 1);
    expect(bright.result!.ceilingSec, lessThan(1));
    expect(bright.fitOf(1), isNull);
  });

  test('an edit in Settings that is not saved changes no sub', () async {
    final c = ProviderContainer(
      overrides: [
        ...subLengthRig().skip(1),
        opticsSettingsProvider.overrideWith(
          () => FakeOpticsSection(initial: subOptics),
        ),
        imagingDefaultsFromRig(),
      ],
    );
    addTearDown(c.dispose);
    final optics = c.read(opticsSettingsProvider.notifier);
    await optics.load(FakeSectionRig(const {}).api());
    await c.read(skyModelCalibrationProvider.future);
    var told = 0;
    c.listen(suggestedSubInputsProvider, (_, _) => told++);
    final before = c.read(suggestedSubInputsProvider).of();
    expect(before.recommended, isTrue);
    optics.edit((o) => o.copyWith(apertureMm: 300));
    await c.pump();
    expect(c.read(opticsSettingsProvider).value!.apertureMm, 300);
    expect(
      c.read(suggestedSubInputsProvider).of().result!.floorSec,
      before.result!.floorSec,
    );
    expect(told, 0, reason: 'and no plan is worked out again');
  });
}
