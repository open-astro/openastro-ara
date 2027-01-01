import 'package:flutter_test/flutter_test.dart';
import 'package:openastroara/state/settings/site_settings_state.dart';
import 'package:openastroara/util/sky_tonight.dart';

import '../support/settings_values.dart';

void main() {
  const site = TestSiteSettings(latitudeDeg: 34, longitudeDeg: -84);

  test('a compass point is the 45° around it, north on both sides of 0', () {
    expect(
      [for (var a = 0; a < 360; a += 45) CompassPoint.at(a.toDouble())],
      CompassPoint.values,
    );
    expect(
      [337.4, 337.6, 359.9, 22.4, 22.6, 360.0, -45.0].map(CompassPoint.at),
      [
        CompassPoint.nw,
        CompassPoint.n,
        CompassPoint.n,
        CompassPoint.n,
        CompassPoint.ne,
        CompassPoint.n,
        CompassPoint.nw,
      ],
    );
  });

  test(
    'the coming dark and the dark under way report the same dusk and dawn',
    () {
      const site = TestSiteSettings(latitudeDeg: 34, longitudeDeg: -84);
      final afternoon = DateTime.utc(2026, 1, 14, 20);
      final night = DateTime.utc(2026, 1, 15, 3);
      final coming = darkSpan(site, afternoon);
      final underway = darkSpan(site, night);
      expect(coming.start, darkStart(site, afternoon));
      expect(coming.start, isNotNull);
      expect(coming.end, isNotNull);
      expect(underway.start, coming.start);
      expect(underway.end, coming.end);
      expect(coming.inProgress, isFalse);
      expect(underway.inProgress, isTrue);
    },
  );

  test('a target track gives altitude, compass bearing, peak, transit and hours above a floor', () {
    const site = TestSiteSettings();
    final transit = DateTime.utc(2000, 1, 1, 12);
    final track = targetTrack(
      site,
      280.46061837,
      0,
      from: DateTime.utc(2000, 1, 1, 10),
      to: DateTime.utc(2000, 1, 1, 14),
      intervals: 4,
    );
    expect(track.samples, hasLength(5));
    expect(track.samples.first.altitudeDeg, closeTo(59.92, 0.01));
    expect(track.samples.first.azimuthDeg, closeTo(90, 0.01));
    expect(track.samples.last.azimuthDeg, closeTo(270, 0.01));
    expect(track.peak!.altitudeDeg, closeTo(90, 0.01));
    expect(track.peak!.utc, transit);
    expect(track.transitUtc, transit);
    expect(track.hoursAbove(70), 3);
    expect(track.hoursAbove(0), 4);
  });
  test('darkStart: the first minute tonight the sun is below the twilight line; null once dark', () {
    // 20:00 UTC Jan 14 is 15:00 local, daylight at the site.
    final at = darkStart(site, DateTime.utc(2026, 1, 14, 20))!;
    double sun(DateTime t) =>
        sunMoonAltitudeDeg(t, site.latitudeDeg, site.longitudeDeg).sunAltDeg;
    expect(sun(at), lessThan(-18));
    expect(
      sun(at.subtract(const Duration(minutes: 1))),
      greaterThanOrEqualTo(-18),
    );
    expect(
      at.isAfter(DateTime.utc(2026, 1, 14, 23)) &&
          at.isBefore(DateTime.utc(2026, 1, 15, 1)),
      isTrue,
      reason: 'early evening local: $at',
    );
    expect(
      darkStart(site, DateTime.utc(2026, 1, 15, 3)),
      isNull,
      reason: 'already dark',
    );
  });

  test('restOfNightSpan runs from dark (or now) to the site dawn; hoursAboveInSpan counts 5-minute slots', () {
    final now = DateTime.utc(2026, 1, 15, 3);
    final span = restOfNightSpan(site, now)!;
    expect(span.from, now);
    expect(span.to, nightEnd(site, now));
    final h = hoursAboveInSpan(
      span,
      135.0,
      41.3,
      site,
      floorDeg: kRankMinAltDeg,
    );
    expect((h * 12) % 1, 0, reason: 'whole 5-minute slots');
    expect(
      restOfNightSpan(const TestSiteSettings(), now),
      isNull,
      reason: 'no site',
    );
  });

  group('the dawn stop (#1560)', () {
    double sun(DateTime t) =>
        sunMoonAltitudeDeg(t, site.latitudeDeg, site.longitudeDeg).sunAltDeg;

    test('a start in the dark stops at the site\'s dawn; nightEnd is the first minute back above the line', () {
      final night = DateTime.utc(2026, 1, 15, 3);
      expect(dawnStopFor(site, night), 'Astronomical Dawn');
      final end = nightEnd(site, night)!;
      expect(sun(end), greaterThanOrEqualTo(-18));
      expect(sun(end.subtract(const Duration(minutes: 1))), lessThan(-18));
      expect(
        end.isAfter(DateTime.utc(2026, 1, 15, 10, 30)) &&
            end.isBefore(DateTime.utc(2026, 1, 15, 12)),
        isTrue,
        reason: 'before sunrise local: $end',
      );
    });

    test('a start at dark gets it, and one in the dusk before it gets the same', () {
      final dark = darkStart(site, DateTime.utc(2026, 1, 14, 20))!;
      final dawn = nightEnd(site, dark);
      for (final minutes in [0, 1, 45]) {
        final start = dark.subtract(Duration(minutes: minutes));
        expect(dawnStopFor(site, start), 'Astronomical Dawn');
        expect(dawnStopAt(site, start)?.at, dawn);
      }
    });

    test('a start before sunset gets none: the daemon reads the dawn as past until then', () {
      var t = DateTime.utc(2026, 1, 14, 20);
      while (sun(t) > -1.5) {
        expect(dawnStopFor(site, t), isNull, reason: '$t');
        t = t.add(const Duration(minutes: 1));
      }
      expect(dawnStopFor(site, t.add(const Duration(minutes: 1))), 'Astronomical Dawn');
      // The morning dusk too: that dawn has passed.
      expect(dawnStopFor(site, nightEnd(site, DateTime.utc(2026, 1, 15, 3))!), isNull);
    });

    test('daylight and after dawn: no dawn stop (an indoor test runs on)', () {
      expect(dawnStopFor(site, DateTime.utc(2026, 1, 14, 20)), isNull);
      expect(dawnStopFor(site, DateTime.utc(2026, 1, 15, 11, 50)), isNull);
      expect(nightEnd(site, DateTime.utc(2026, 1, 14, 20)), isNull);
    });

    test('follows the twilight definition', () {
      SiteSettings at(TwilightDefinition d) => TestSiteSettings(
        latitudeDeg: site.latitudeDeg,
        longitudeDeg: site.longitudeDeg,
        twilightDefinition: d,
      );
      final night = DateTime.utc(2026, 1, 15, 3);
      expect(dawnStopFor(at(TwilightDefinition.civil), night), 'Civil Dawn');
      expect(
        dawnStopFor(at(TwilightDefinition.nautical), night),
        'Nautical Dawn',
      );
    });

    test('no dawn to stop at: no site', () {
      expect(
        dawnStopFor(const TestSiteSettings(), DateTime.utc(2026, 1, 15, 3)),
        isNull,
      );
    });
  });

  group('the dawn stop of a night without full dark (#2501)', () {
    SiteSettings at(
      double lat, [
      TwilightDefinition twilight = TwilightDefinition.astronomical,
    ]) => TestSiteSettings(
      latitudeDeg: lat,
      longitudeDeg: 0.1,
      twilightDefinition: twilight,
    );
    DateTime june(int day, int hour, [int minute = 0]) =>
        DateTime.utc(2026, 6, day, hour, minute);

    for (final (why, site, start, stop) in [
      ('before midnight', at(53), june(21, 23, 30), 'Nautical Dawn'),
      ('after midnight', at(53), june(22, 0, 30), 'Nautical Dawn'),
      (
        'between civil and nautical dusk',
        at(53),
        june(21, 22),
        'Nautical Dawn',
      ),
      ('after nautical dawn', at(53), june(22, 2), 'Civil Dawn'),
      ('after civil dawn', at(53), june(22, 3, 15), null),
      ('minutes before nautical dawn', at(53), june(22, 1, 8), 'Civil Dawn'),
      ('in the evening, by day', at(53), june(21, 20, 30), null),
      ('in the dusk', at(53), june(21, 20, 45), 'Nautical Dawn'),
      ('in the dusk, only civil dark', at(58), june(21, 21, 20), 'Civil Dawn'),
      ('in the afternoon', at(53), june(21, 15), null),
      (
        'in the polar night, where civil dark does not end',
        at(78, TwilightDefinition.civil),
        DateTime.utc(2026, 12, 21, 23),
        null,
      ),
      ('only civil dark', at(58), june(21, 23, 30), 'Civil Dawn'),
      ('no dark at all', at(63), june(21, 23, 59), null),
      ('polar day', at(78), june(21, 23, 59), null),
      (
        'a site that calls nautical dark dark',
        at(58, TwilightDefinition.nautical),
        june(21, 23, 30),
        'Civil Dawn',
      ),
      (
        'a site that calls civil dark dark',
        at(63, TwilightDefinition.civil),
        june(21, 23, 59),
        null,
      ),
      (
        'the south in December',
        at(-53),
        DateTime.utc(2026, 12, 21, 23, 30),
        'Nautical Dawn',
      ),
      (
        'polar night, always past nautical dusk',
        at(85, TwilightDefinition.nautical),
        DateTime.utc(2026, 12, 21, 23),
        null,
      ),
      (
        'a usual night, after its dawn',
        at(53),
        DateTime.utc(2026, 12, 22, 6, 50),
        null,
      ),
      ('no site', at(0).copyWith(longitudeDeg: 0), june(21, 23, 30), null),
    ]) {
      test('a start $why stops at $stop', () {
        expect(dawnStopFor(site, start), stop);
      });
    }
  });

  test('how dark the night of a moment gets (#2501)', () {
    SiteSettings at(double lat, TwilightDefinition twilight) => TestSiteSettings(
      latitudeDeg: lat,
      longitudeDeg: 0.1,
      twilightDefinition: twilight,
    );
    const full = TwilightDefinition.astronomical;
    final june = DateTime.utc(2026, 6, 21);
    for (final hour in [0, 3, 9, 15, 21, 23]) {
      final t = june.add(Duration(hours: hour));
      expect(darkOfNight(at(53, full), t), NightDark.never, reason: '$t');
      expect(darkOfNight(at(45, full), t), NightDark.some, reason: '$t');
      expect(darkOfNight(at(78, full), t), NightDark.never, reason: '$t');
      expect(darkOfNight(null, t), NightDark.noSite);
      expect(darkOfNight(const TestSiteSettings(), t), NightDark.noSite);
      final winter = DateTime.utc(2026, 12, 21, hour);
      expect(
        darkOfNight(at(78, TwilightDefinition.civil), winter),
        NightDark.always,
        reason: '$winter',
      );
    }
    // The season ends at 53 N: the night before the first full dark is without,
    // also when the dark of the next one is less than a day away.
    final site = at(53, full);
    var day = DateTime.utc(2026, 7, 1, 12);
    while (darkOfNight(site, day) == NightDark.never) {
      day = day.add(const Duration(days: 1));
    }
    final before = DateTime.utc(2026, day.month, day.day, 1);
    expect(darkSpan(site, before).start, isNotNull);
    expect(darkOfNight(site, before), NightDark.never);
    final morning = DateTime.utc(2026, day.month, day.day, 9);
    expect(
      darkOfNight(site, morning),
      NightDark.some,
      reason: 'by day: the night to come',
    );
  });

  test('a lighter dark that the sun only grazes gives no dawn stop (#2501)', () {
    TestSiteSettings at(double lat) =>
        TestSiteSettings(latitudeDeg: lat, longitudeDeg: 0.1);
    SiteSettings nautical(double lat) =>
        at(lat).copyWith(twilightDefinition: TwilightDefinition.nautical);
    final start = DateTime.utc(2026, 6, 21, 23);
    // The sun goes 12.01 degrees under at most. A degree of latitude is one.
    expect(darkStart(nautical(54.552), start), isNotNull);
    expect(dawnStopFor(at(54.552), start), 'Civil Dawn');
    expect(dawnStopFor(at(54.532), start), 'Nautical Dawn');
    // The dawn of the site's own setting too.
    expect(dawnStopFor(nautical(54.552), start), 'Civil Dawn');
    expect(darkOfNight(nautical(54.552), start), NightDark.never);
    expect(darkOfNight(nautical(54.532), start), NightDark.some);
  });

  test('a lighter dark that comes back tomorrow gives no dawn stop tonight (#2501)', () {
    const north = TestSiteSettings(latitudeDeg: 57, longitudeDeg: 0.1);
    final nautical = north.copyWith(
      twilightDefinition: TwilightDefinition.nautical,
    );
    // The last night without nautical dark, some minutes before its middle.
    var night = DateTime.utc(2026, 7, 2);
    while (darkOfNight(nautical, night.add(const Duration(days: 1))) ==
        NightDark.never) {
      night = night.add(const Duration(days: 1));
    }
    expect(darkOfNight(nautical, night), NightDark.never);
    expect(
      darkStart(nautical, night),
      isNotNull,
      reason: 'within a day: tomorrow\'s',
    );
    expect(dawnStopFor(north, night), 'Civil Dawn');
  });

  test('darkStart: none from the end of the night until sunrise (the daemon reads evening times then as yesterday)', () {
    // 11:30 UTC Jan 15 is 06:30 local, morning twilight at the Atlanta-ish site (sunrise ~07:40).
    expect(darkStart(site, DateTime.utc(2026, 1, 15, 11, 30)), isNull);
    expect(scheduleAllowed(site, DateTime.utc(2026, 1, 15, 11, 30)), isFalse);
    expect(
      scheduleAllowed(site, DateTime.utc(2026, 1, 14, 20)),
      isTrue,
      reason: 'afternoon',
    );
  });

  test('isDarkNow follows the sun at the site, never for an unset site', () {
    const belen = TestSiteSettings(latitudeDeg: 34.67, longitudeDeg: -106.79);
    // 22:43 MDT on 2026-09-25 = 04:43 UTC on the 26th: well after dusk.
    expect(isDarkNow(belen, nowUtc: DateTime.utc(2026, 9, 26, 4, 43)), isTrue);
    // 15:00 MDT = 21:00 UTC: broad daylight.
    expect(isDarkNow(belen, nowUtc: DateTime.utc(2026, 9, 25, 21, 0)), isFalse);
    // The (0, 0) "not set" sentinel is never dark.
    expect(
      isDarkNow(const TestSiteSettings(), nowUtc: DateTime.utc(2026, 9, 26, 4, 43)),
      isFalse,
    );
  });

  test('a site not loaded yet is never dark and has no dusk, dawn or dawn stop', () {
    // Night at the test site, so any stand-in site could read as dark.
    final night = DateTime.utc(2026, 1, 15, 3);
    expect(isDarkNow(null, nowUtc: night), isFalse);
    expect(darkSpan(null, night), (start: null, end: null, inProgress: false));
    expect(darkStart(null, night), isNull);
    expect(nightEnd(null, night), isNull);
    expect(restOfNightSpan(null, night), isNull);
    expect(dawnStopFor(null, night), isNull);
    expect(scheduleAllowed(null, night), isTrue);
  });

  test('the altitude of a position from the site at a moment', () {
    // At J2000.0 the sidereal time at longitude 0 is 280.46°: a star there with the site's declination is overhead.
    final utc = DateTime.utc(2000, 1, 1, 12);
    expect(
      altitudeDegAt(280.46, -33, latitudeDeg: -33, longitudeDeg: 0, utc: utc),
      closeTo(90, 0.1),
    );
    expect(
      altitudeDegAt(100.46, -33, latitudeDeg: -33, longitudeDeg: 0, utc: utc),
      closeTo(-24, 0.1),
      reason: 'twelve hours from the meridian',
    );
    // Away from the epoch and off the prime meridian: the time and the site both count (review, #1708).
    // The expected value is from the IAU 1982 sidereal-time polynomial, not this formula.
    expect(
      altitudeDegAt(
        10.68,
        41.27,
        latitudeDeg: 40,
        longitudeDeg: -75,
        utc: DateTime.utc(2026, 11, 9, 3),
      ),
      closeTo(84.08, 0.05),
    );
  });

  test('dusk and dawn follow each configured twilight definition', () {
    const belen = TestSiteSettings(latitudeDeg: 34.67, longitudeDeg: -106.79);
    final daylight = DateTime.utc(2026, 7, 19, 2);
    final crossings = [
      (TwilightDefinition.civil, 2, 48, 11, 40),
      (TwilightDefinition.nautical, 3, 23, 11, 5),
      (TwilightDefinition.astronomical, 4, 1, 10, 27),
    ];
    const minute = Duration(minutes: 1);
    for (final (twilight, duskHour, duskMinute, dawnHour, dawnMinute)
        in crossings) {
      final site = belen.copyWith(twilightDefinition: twilight);
      final dusk = DateTime.utc(2026, 7, 19, duskHour, duskMinute);
      final dawn = DateTime.utc(2026, 7, 19, dawnHour, dawnMinute);
      expect(darkStart(site, daylight), dusk, reason: twilight.name);
      expect(nightEnd(site, dusk), dawn, reason: twilight.name);
      expect(isDarkNow(site, nowUtc: dusk.subtract(minute)), isFalse);
      expect(isDarkNow(site, nowUtc: dusk), isTrue);
      expect(isDarkNow(site, nowUtc: dawn.subtract(minute)), isTrue);
      expect(isDarkNow(site, nowUtc: dawn), isFalse);
    }
  });
  group('sunMoonAltitudeDeg', () {
    test('agrees with the WeeWX feed ephemeris within the low-precision '
        'model tolerance', () {
      // Same GNTO capture: solarAlt -28.198, lunarAlt 5.998 at the SQM
      // timestamp (2026-08-03 04:53:14 UTC) for site 34.53N, -106.85E.
      final at = DateTime.fromMillisecondsSinceEpoch(
        1785732794102,
        isUtc: true,
      );
      final alt = sunMoonAltitudeDeg(at, 34.53, -106.85);
      expect(alt.sunAltDeg, closeTo(-28.198, 2.0));
      expect(alt.moonAltDeg, closeTo(5.998, 2.0));
    });

    test(
      'sun is below the horizon at local solar midnight and above at noon',
      () {
        // Greenwich equator: solar noon ≈ 12:00 UTC, midnight ≈ 00:00 UTC.
        final noon = sunMoonAltitudeDeg(DateTime.utc(2026, 8, 3, 12), 0, 0);
        final midnight = sunMoonAltitudeDeg(DateTime.utc(2026, 8, 3, 0), 0, 0);
        expect(noon.sunAltDeg, greaterThan(50));
        expect(midnight.sunAltDeg, lessThan(-50));
      },
    );
  });

  group('moonPhase', () {
    test('fraction stays in [0,1] and the name matches the fraction band', () {
      for (var day = 0; day < 30; day++) {
        final p = moonPhase(DateTime.utc(2026, 8, 1).add(Duration(days: day)));
        expect(p.illuminatedFraction, inInclusiveRange(0.0, 1.0));
        if (p.illuminatedFraction < 0.03) {
          expect(p.phaseName, 'new moon');
        } else if (p.illuminatedFraction > 0.97) {
          expect(p.phaseName, 'full moon');
        }
      }
    });
  });
}
