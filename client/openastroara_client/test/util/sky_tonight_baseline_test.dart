import 'package:flutter_test/flutter_test.dart';
import 'package:openastroara/state/settings/optics_settings_state.dart';
import 'package:openastroara/state/settings/site_settings_state.dart';
import 'package:openastroara/util/tonight_sky_local.dart';

void main() {
  test('fixed winter catalog keeps the same Tonight’s Best ranking', () {
    const site = SiteSettings(
      latitudeDeg: 34,
      longitudeDeg: -84,
      defaultHorizonAltitudeDeg: 20,
      twilightDefinition: TwilightDefinition.astronomical,
    );
    final rows = computeTonightSkyLocal(
      site: site,
      optics: const OpticsSettings(),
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
    expect(ranking, [
      'M81|8.25|68.3|2026-01-15 00:20:00.000Z|2026-01-15 11:15:00.000Z',
      'M97|7.666666666666667|51.4|2026-01-15 02:20:00.000Z|2026-01-15 11:15:00.000Z',
      'M63|5.166666666666667|70.6|2026-01-15 05:05:00.000Z|2026-01-15 11:15:00.000Z',
      'M51|5.166666666666667|70.4|2026-01-15 05:00:00.000Z|2026-01-15 11:15:00.000Z',
      'REGION-SIMEIS-147|5.333333333333333|53.8|2026-01-15 00:20:00.000Z|2026-01-15 09:15:00.000Z',
      'NGC2237|5.333333333333333|51.0|2026-01-15 00:20:00.000Z|2026-01-15 09:10:00.000Z',
      'M1|5.083333333333333|52.8|2026-01-15 00:20:00.000Z|2026-01-15 08:55:00.000Z',
      'M101|4.833333333333333|70.0|2026-01-15 05:10:00.000Z|2026-01-15 11:15:00.000Z',
      'M42|3.75|52.0|2026-01-15 00:20:00.000Z|2026-01-15 07:40:00.000Z',
      'M45|3.4166666666666665|63.9|2026-01-15 00:20:00.000Z|2026-01-15 07:10:00.000Z',
    ]);
  });
  test(
    'a ranked row retains samples before the target clears the site horizon',
    () {
      const site = SiteSettings(
        latitudeDeg: 34,
        longitudeDeg: -84,
        defaultHorizonAltitudeDeg: 20,
      );
      final rows = computeTonightSkyLocal(
        site: site,
        optics: const OpticsSettings(),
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
