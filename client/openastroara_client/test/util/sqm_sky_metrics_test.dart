import 'package:flutter_test/flutter_test.dart';
import 'package:openastroara/models/weather_status.dart';
import 'package:openastroara/util/sky_tonight.dart';

void main() {
  group('sqmDerived', () {
    test('matches the WeeWX SQM extension published values for a live reading',
        () {
      // Reference values captured from Joey's GNTO feed (2026-08-03, SQM
      // 20.81): the panel's derived rows must agree with what the station's
      // own website publishes for the same reading.
      const sqm = 20.809999999999956;
      final d = sqmDerived(sqm);
      expect(d.nelm, closeTo(6.005897282222462, 1e-9));
      expect(d.luminanceCdM2, closeTo(0.0005121813440810642, 1e-12));
      expect(d.nsu, closeTo(2.0701413487910485, 1e-9));
    });

    test('clamps garbage readings instead of overflowing', () {
      // A bogus 0 reading must not propagate Infinity into the display.
      final zero = sqmDerived(0);
      expect(zero.nelm.isFinite, isTrue);
      expect(zero.luminanceCdM2.isFinite, isTrue);
      expect(zero.nsu.isFinite, isTrue);
      final huge = sqmDerived(99);
      expect(huge.nelm.isFinite, isTrue);
      // Darker sky → fainter limiting magnitude is HIGHER; monotonic check.
      expect(sqmDerived(21.5).nelm, greaterThan(sqmDerived(18.0).nelm));
    });
  });

  group('WeatherStatus.fromJson', () {
    test('parses the new SQM fields and tolerates their absence', () {
      final withSqm = WeatherStatus.fromJson(const {
        'device_id': 'WEEWX_OC_0',
        'name': 'WeeWX ObservingConditions',
        'state': 'connected',
        'sky_quality_mag_arcsec2': 20.81,
        'sky_temperature_c': 4.56,
      });
      expect(withSqm.skyQualityMagArcsec2, closeTo(20.81, 1e-9));
      expect(withSqm.skyTemperatureC, closeTo(4.56, 1e-9));

      final without = WeatherStatus.fromJson(const {
        'device_id': 'X',
        'name': 'Y',
        'state': 'connected',
      });
      expect(without.skyQualityMagArcsec2, isNull);
      expect(without.skyTemperatureC, isNull);
    });
  });
}
