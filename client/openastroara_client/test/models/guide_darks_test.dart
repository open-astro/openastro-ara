import 'package:flutter_test/flutter_test.dart';
import 'package:openastroara/models/guide_darks.dart';

void main() {
  test('the state of a running build is read whole', () {
    final d = GuideDarks.fromJson({
      'state': 'building',
      'cover': 'ask',
      'binnings': [2],
      'exposure_min_ms': 1000,
      'exposure_max_ms': 2000,
      'estimate_sec': 48,
      'missing': true,
      'missing_reason': 'gain',
      'record': null,
      'message': null,
      'choices': {
        'exposures_ms': [500, 1000, 2000],
        'binnings': [1, 2],
        'one_binning': true,
        'frames_per_exposure': 5,
        'per_binning_sec': 20,
        'light_check_sec': 5,
      },
      'progress': {
        'binning': 2,
        'exposure_ms': 2000,
        'exposure_index': 2,
        'exposure_count': 2,
        'frame': 1,
        'frame_count': 5,
      },
      'stopping': 'after_frame_set',
      'message_reason': null,
      'loaded': {'count': 3, 'min_exposure_ms': 500, 'max_exposure_ms': 2000},
    });
    expect(d.missingReason, 'gain');
    expect(d.choices!.oneBinning, isTrue);
    expect(d.exposures, [1000, 2000]);
    expect(d.stopping, 'after_frame_set');
    expect(d.loaded!.maxExposureMs, 2000);
    // 5 s of 15 s are taken.
    expect(d.work!.fraction, closeTo(1 / 3, 0.001));
    expect(d.work!.leftSec, 10);
  });

  test('an older server says nothing of choices, progress or the darks in use', () {
    final d = GuideDarks.fromJson({
      'state': 'building',
      'cover': 'ask',
      'binnings': [1],
      'exposure_min_ms': 500,
      'exposure_max_ms': 4000,
      'estimate_sec': 115,
      'missing': false,
      'missing_reason': null,
    });
    expect(d.choices, isNull);
    expect(d.work, isNull);
    expect(d.stopping, isNull);
    expect(d.loaded, isNull);
  });

  test('the time of a choice counts its exposures and binnings, as the server does', () {
    const choices = GuideDarksChoices(
      exposuresMs: [500, 1000, 4000, 6000],
      binnings: [1, 2],
    );
    expect(choices.seconds(const GuideDarksChoice(500, 4000, [1, 2])), 100);
    expect(choices.seconds(const GuideDarksChoice(1000, 1000, [2])), 30);
  });
}
