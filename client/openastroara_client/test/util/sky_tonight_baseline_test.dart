import 'package:flutter_test/flutter_test.dart';
import 'package:openastroara/state/settings/site_settings_state.dart';
import 'package:openastroara/util/tonight_sky_local.dart';

import '../support/settings_values.dart';

void main() {
  test('fixed winter catalog keeps the same Tonight’s Best ranking', () {
    const site = TestSiteSettings(
      latitudeDeg: 34,
      longitudeDeg: -84,
      defaultHorizonAltitudeDeg: 20,
      twilightDefinition: TwilightDefinition.astronomical,
    );
    final rows = computeTonightSkyLocal(
      site: site,
      optics: const TestOpticsSettings(),
      atUtc: DateTime.utc(2026, 1, 15, 3),
      catalog: starterTonightCatalog,
      restOfNight: true,
    );
    final ranking = rows.map(
      (r) => [
        r.id,
        r.hoursLeft,
        r.score,
        r.windowStartUtc,
        r.windowEndUtc,
      ].join('|'),
    );
    // By score, which counts the hours left tonight.
    expect(ranking, [
      'M81|8.25|68.3|2026-01-15 00:20:00.000Z|2026-01-15 11:15:00.000Z',
      'M63|5.166666666666667|67.1|2026-01-15 05:05:00.000Z|2026-01-15 11:15:00.000Z',
      'M51|5.166666666666667|66.9|2026-01-15 05:00:00.000Z|2026-01-15 11:15:00.000Z',
      'M101|4.833333333333333|65.1|2026-01-15 05:10:00.000Z|2026-01-15 11:15:00.000Z',
      'M45|3.4166666666666665|54.7|2026-01-15 00:20:00.000Z|2026-01-15 07:10:00.000Z',
      'M104|3.3333333333333335|54.0|2026-01-15 06:55:00.000Z|2026-01-15 11:15:00.000Z',
      'M33|1.4166666666666667|53.6|2026-01-15 00:20:00.000Z|2026-01-15 05:15:00.000Z',
      'REGION-SIMEIS-147|5.333333333333333|51.7|2026-01-15 00:20:00.000Z|2026-01-15 09:15:00.000Z',
      'M13|1.5833333333333333|51.5|2026-01-15 08:45:00.000Z|2026-01-15 11:15:00.000Z',
      'M97|7.666666666666667|51.4|2026-01-15 02:20:00.000Z|2026-01-15 11:15:00.000Z',
    ]);
  });
  test(
    'a ranked row retains samples before the target clears the site horizon',
    () {
      const site = TestSiteSettings(
        latitudeDeg: 34,
        longitudeDeg: -84,
        defaultHorizonAltitudeDeg: 20,
      );
      final rows = computeTonightSkyLocal(
        site: site,
        optics: const TestOpticsSettings(),
        atUtc: DateTime.utc(2026, 1, 15, 3),
        restOfNight: true,
      );
      final row = rows.singleWhere((row) => row.id == 'M51');
      final track = row.track!;
      expect(track.samples.first.utc.isBefore(row.windowStartUtc!), isTrue);
      expect(track.samples.first.altitudeDeg, lessThan(20));
      expect(track.peak!.altitudeDeg, closeTo(76.46, 0.01));
      expect(track.hoursAbove(30), greaterThan(0));
    },
  );
}
