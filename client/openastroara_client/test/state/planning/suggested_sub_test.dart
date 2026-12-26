import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openastroara/models/sky_model_calibration.dart';
import 'package:openastroara/state/planning/sky_model_calibration_state.dart';
import 'package:openastroara/state/planning/suggested_sub.dart';
import 'package:openastroara/state/profile_management_state.dart'
    show profileApiProvider;
import 'package:openastroara/state/settings/camera_electronics_state.dart';
import 'package:openastroara/state/settings/filter_set_state.dart';
import 'package:openastroara/state/settings/migrated_sections.dart';
import 'package:openastroara/state/settings/optics_settings_state.dart';
import 'package:openastroara/state/ws/ws_providers.dart';
import 'package:openastroara/util/optimal_sub.dart' show PlannedSubLimit;
import 'package:openastroara/util/optimal_sub_local.dart' show OptimalSubGap;

import '../../support/fake_section_rig.dart';
import '../../support/imaging_sections.dart';
import '../../support/settings_values.dart';
import '../../support/sub_length_rig.dart';

final _link = NotifierProvider<_Link, bool>(_Link.new);

class _Link extends Notifier<bool> {
  @override
  bool build() => false;
  set up(bool on) => state = on;
}

class _NoSkyModel extends SkyModelCalibrationNotifier {
  @override
  Future<SkyModelCalibration?> build() async => null;
}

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
      (OptimalSubGap.notLoaded, sub(subInputs(filterSet: null))),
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

  test('no length is too short or too long while the camera is not loaded', () {
    final sub = subInputs(electronics: null).of(filterName: 'Ha');
    expect(sub.recommended, isTrue);
    expect(sub.fitOf(5), isNull);
    expect(sub.fitOf(36000), isNull);
    expect(sub.typicalCamera, isFalse, reason: 'its read noise may be set');
  });

  test('no length is too short by an assumed read noise, or too long by an assumed full well', () {
    SuggestedSub ha({double readNoise = 0, double fullWell = 0}) => subInputs(
      electronics: TestCameraElectronics(
        readNoiseE: readNoise,
        fullWellE: fullWell,
        electronsPerAdu: 0.8,
        quantumEfficiencyPeak: 0.8,
      ),
    ).of(filterName: 'Ha');
    // As a camera leaves it: it reports its full well, and no read noise.
    final typical = ha(fullWell: 50000);
    expect(typical.typicalCamera, isTrue);
    expect(typical.seconds, 600, reason: '130 s with the 1.5 e- it may have');
    expect(typical.fitOf(130), isNull);
    expect(typical.fitOf(1e6), SubLengthFit.tooLong);
    final noFullWell = ha(readNoise: 1.5);
    expect(noFullWell.typicalCamera, isFalse);
    expect(noFullWell.seconds, 130);
    expect(noFullWell.fitOf(60), SubLengthFit.tooShort);
    expect(noFullWell.fitOf(1e6), isNull);
  });

  test('an assumed efficiency calls a length too short only when it is so for every sensor', () {
    SuggestedSub ha([double efficiency = 0]) => subInputs(
      electronics: TestCameraElectronics(
        readNoiseE: 1.5,
        fullWellE: 50000,
        electronsPerAdu: 0.8,
        quantumEfficiencyPeak: efficiency,
      ),
    ).of(filterName: 'Ha');
    final assumed = ha();
    expect(assumed.result!.assumedDefaults, ['quantum_efficiency']);
    final best = ha(1).result!.floorSec;
    expect(best, lessThan(assumed.result!.floorSec - 2), reason: 'precondition');
    expect(assumed.fitOf(best + 1), isNull);
    expect(assumed.fitOf(best - 1), SubLengthFit.tooShort);
    // Entered: that one counts.
    expect(ha(0.8).fitOf(best + 1), SubLengthFit.tooShort);
  });

  test('the filter of a step that names none is only known on a rig with one', () {
    const ha = PlanningFilter(name: 'Ha', kind: FilterKind.ha, bandwidthNm: 7);
    const l = PlanningFilter(name: 'L', kind: FilterKind.l, bandwidthNm: 100);
    SuggestedSub step(List<PlanningFilter> filters) => subInputs(
      filterSet: FilterSetSettings(filters: filters),
    ).of(inSequence: true);
    expect(step([ha]).seconds, 130);
    expect(step([ha]).result!.assumedDefaults, isNull);
    expect(step([ha, l]).seconds, 30, reason: 'broadband, not the first one');
    expect(step([ha, l]).result!.assumedDefaults, ['filter_bandwidth_nm']);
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

  test('the settings are read by the screen that needs them, and again after a lost link and for another profile', () async {
    final rig = FakeSectionRig({
      ...rigDefaults,
      'optics': {
        ...rigDefaults['optics']!,
        'focal_length_mm': 447,
        'pixel_size_um': 3.76,
        'aperture_mm': 91,
      },
      'filter-set': {
        'filters': [
          {'name': 'Ha', 'kind': 'ha', 'bandwidth_nm': 7},
        ],
      },
    })..failGet.add('filter-set');
    final c = ProviderContainer(
      overrides: [
        profileApiProvider.overrideWithValue(rig.api()),
        serverLinkUpProvider.overrideWith((ref) => ref.watch(_link)),
        skyModelCalibrationProvider.overrideWith(_NoSkyModel.new),
      ],
    );
    addTearDown(c.dispose);
    OptimalSubGap? gap() =>
        c.read(suggestedSubInputsProvider).of(filterName: 'Ha').missing?.gap;
    expect(gap(), OptimalSubGap.notLoaded);
    c.listen(planSettingsReadProvider, (_, _) {});
    await settle(() => c.read(planSettingsReadProvider).hasValue);
    expect(gap(), OptimalSubGap.notLoaded, reason: 'the rig did not answer');

    rig.failGet.clear();
    c.read(_link.notifier).up = true;
    await settle(() => gap() == null);
    expect(gap(), isNull);
    expect(c.read(cameraElectronicsProvider).value, isNotNull);

    resetMigratedSections(c.read);
    expect(gap(), OptimalSubGap.notLoaded);
    await settle(() => gap() == null);
    expect(gap(), isNull);
    expect(c.read(cameraElectronicsProvider).value, isNotNull);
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
