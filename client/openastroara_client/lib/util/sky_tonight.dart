import 'dart:math' as math;
import 'dart:typed_data';

import '../state/settings/site_settings_state.dart';

// Sky Tonight supplies the app's planning ephemeris. The daemon's safety
// calculations mirror these formulas in Services/SiteAstrometry.cs.
const int skySampleStepMinutes = 5;
const int _windowHalfSpanMinutes = 12 * 60;
const double _siderealDegPerDay = 360.98564736629;

/// The ranker's five-minute grid across ±12 hours. During dark it is centered
/// on now. By day it uses the next solar midnight, snapped to the same grid to
/// avoid shifting the sampled windows as the estimate drifts during the day.
(DateTime, List<DateTime>, List<double>, List<bool>) nightSampleGrid(
  SiteSettings site,
  DateTime atUtc,
) {
  final at = atUtc.toUtc();
  final lat = site.latitudeDeg;
  final lon = site.longitudeDeg;
  final lst0 = localSiderealTimeDeg(at, lon);
  final darkness = _SolarDarkness(site);
  final sunAtNow = _sunEquatorialDeg(at);
  final sunHaNowDeg = mod360(lst0 - sunAtNow.$1);
  final sunAltNowDeg = altitudeFromHourAngleDeg(sunAtNow.$2, lat, sunHaNowDeg);
  // Sun hour angle 180° = solar midnight; advance to the next one. Snapped
  // to a 5-min UTC boundary so two daytime asks land on the SAME grid — the
  // midnight estimate drifts by seconds across the day (equation of time)
  // and would otherwise jitter every window timestamp with it.
  final rawAnchor = darkness._belowLine(sunAltNowDeg)
      ? at
      : at.add(
          Duration(
            milliseconds:
                (mod360(180.0 - sunHaNowDeg) / 360.0 * 24.0 * 3600000.0)
                    .round(),
          ),
        );
  final anchor = DateTime.fromMillisecondsSinceEpoch(
    (rawAnchor.millisecondsSinceEpoch / (skySampleStepMinutes * 60000))
            .round() *
        skySampleStepMinutes *
        60000,
    isUtc: true,
  );
  const stepsPerSide = _windowHalfSpanMinutes ~/ skySampleStepMinutes;
  const sampleCount = stepsPerSide * 2 + 1;
  final sampleUtc = List<DateTime>.filled(sampleCount, at);
  final sampleLstDeg = List<double>.filled(sampleCount, 0);
  final sunIsDown = List<bool>.filled(sampleCount, false);
  for (var i = 0; i < sampleCount; i++) {
    final t = anchor.add(
      Duration(minutes: (i - stepsPerSide) * skySampleStepMinutes),
    );
    final lst = localSiderealTimeDeg(t, lon);
    final sun = _sunEquatorialDeg(t);
    final sunAlt = altitudeFromHourAngleDeg(sun.$2, lat, mod360(lst - sun.$1));
    sampleUtc[i] = t;
    sampleLstDeg[i] = lst;
    sunIsDown[i] = darkness._belowLine(sunAlt);
  }
  return (anchor, sampleUtc, sampleLstDeg, sunIsDown);
}

/// When it gets dark tonight at [site] (the sun below its twilight line), to
/// the minute; null when it is dark already, the site is unset, or it doesn't
/// get dark in the next day (a polar summer). A site not loaded (null) is
/// unset here and below (ADR 0015: no client default stands in for it).
DateTime? darkStart(SiteSettings? site, DateTime nowUtc) {
  final darkness = _SolarDarkness(site);
  if (!darkness.hasSite) return null;
  final now = _utcMinute(nowUtc);
  if (darkness.isDark(now) || !scheduleAllowed(site, now)) return null;
  return _nextTransition(now, darkness.isDark);
}

/// The twilights lighter than [own], the darkest first.
List<TwilightDefinition> _lighterThan(TwilightDefinition? own) => [
  if (own == TwilightDefinition.astronomical) TwilightDefinition.nautical,
  if (own != TwilightDefinition.civil) TwilightDefinition.civil,
];

/// [darkStart]; on a night without full dark, that of the next lighter twilight
/// that does come.
DateTime? darkStartOrLighter(SiteSettings? site, DateTime nowUtc) {
  for (final twilight in _lighterThan(site?.twilightDefinition)) {
    if (darkOfNight(site, nowUtc) != NightDark.never) break;
    site = site?.copyWith(twilightDefinition: twilight);
  }
  return darkStart(site, nowUtc);
}

/// Whether a start later today can be scheduled: not while the sun is below
/// the horizon and rising (the night's end, until sunrise), when the daemon's
/// clock rolls over at sunrise and reads an evening time as yesterday's.
bool scheduleAllowed(SiteSettings? site, DateTime nowUtc) {
  final darkness = _SolarDarkness(site);
  if (!darkness.hasSite) return true;
  final sun = darkness.sunAltitudeAt;
  final now = sun(nowUtc);
  return !(now < 0 && sun(nowUtc.add(const Duration(minutes: 10))) > now);
}

/// When the dark that [startUtc] falls in ends at [site] (the sun back above
/// its twilight line), to the minute; null when [startUtc] isn't dark, the
/// site is unset, or the dark doesn't end within a day (a polar winter).
DateTime? nightEnd(SiteSettings? site, DateTime startUtc) {
  final darkness = _SolarDarkness(site);
  final start = startUtc.toUtc();
  if (!darkness.isDark(start)) return null;
  return _nextTransition(start, (t) => !darkness.isDark(t));
}

/// The lowest altitude Plan's Tonight's Best counts a target as usable at.
const double kRankMinAltDeg = 30;

/// What is left of tonight at [site]: from the later of now and dark to the
/// dawn of the site's twilight line (the same dawn the plan stops at, #1560).
/// Null with no site, or when there is no night to run into.
({DateTime from, DateTime to})? restOfNightSpan(
  SiteSettings? site,
  DateTime nowUtc,
) {
  final from = darkStart(site, nowUtc) ?? nowUtc.toUtc();
  final to = nightEnd(site, from);
  return to == null ? null : (from: from, to: to);
}

/// Hours in [span] a position stands at or above [floorDeg] at [site],
/// counted in 5-minute slots.
double hoursAboveInSpan(
  ({DateTime from, DateTime to}) span,
  double raDeg,
  double decDeg,
  SiteSettings site, {
  required double floorDeg,
}) {
  final target = TargetPosition(raDeg, decDeg, site);
  var slots = 0;
  for (
    var t = span.from;
    t.isBefore(span.to);
    t = t.add(const Duration(minutes: skySampleStepMinutes))
  ) {
    if (altitudeDegreesFromSine(target.altitudeSineAt(t)) >= floorDeg) {
      slots++;
    }
  }
  return slots * skySampleStepMinutes / 60.0;
}

/// How dark a night gets at a site, by the site's twilight line.
enum NightDark { noSite, never, always, some }

/// The dark of the night that [atUtc] is in, or by day of the next one: read at
/// the sun's lowest. [NightDark.always]: no dawn ends it (a polar winter).
NightDark darkOfNight(SiteSettings? site, DateTime atUtc) {
  final darkness = _SolarDarkness(site);
  if (site == null || !darkness.hasSite) return NightDark.noSite;
  final lowest = _lowestSun(site, atUtc);
  if (!darkness._belowLine(darkness.sunAltitudeAt(lowest) + _leastUnderLine)) {
    return NightDark.never;
  }
  return nightEnd(site, lowest) == null ? NightDark.always : NightDark.some;
}

/// When the sun is lowest in the night that [atUtc] is in, or by day in the next.
DateTime _lowestSun(SiteSettings site, DateTime atUtc) {
  final at = atUtc.toUtc();
  final hourAngle = mod360(
    localSiderealTimeDeg(at, site.longitudeDeg) - _sunEquatorialDeg(at).$1,
  );
  var turn = (180 - hourAngle) / 360;
  // The sun rises: from sunrise on, the night meant is the coming one.
  if (turn < 0 && _SolarDarkness(site).sunAltitudeAt(at) >= 0) turn += 1;
  return at.add(Duration(seconds: (turn * 86400).round()));
}

/// A dawn to stop at: its `TimeCondition` provider label ('Civil Dawn' …) and
/// when it comes. [lighter]: the dawn it is, when it is not the site's own.
typedef DawnStopTime = ({
  String label,
  DateTime at,
  TwilightDefinition? lighter,
});

/// #1560 — the dawn a plan that starts at [startUtc] stops at, or null for
/// none: a start in daylight (an indoor test runs on), or no dawn to come. On a
/// night without full dark it is the next lighter dawn (#2501).
DawnStopTime? dawnStopAt(SiteSettings? site, DateTime startUtc) {
  final own = site?.twilightDefinition;
  if (dawnOfNight(site, own, startUtc) case final at?) {
    return at.isAfter(startUtc)
        ? (label: _dawnLabels[own]!, at: at, lighter: null)
        : null;
  }
  for (final twilight in _lighterThan(own)) {
    final at = dawnOfNight(site, twilight, startUtc);
    if (canStopAt(at, startUtc)) {
      return (label: _dawnLabels[twilight]!, at: at!, lighter: twilight);
    }
  }
  return null;
}

/// The sun this far down has set for the daemon too: its sunset is at 0.833
/// degrees at any height of the site, and never below 0.86 by the sun here.
const double _sunHasSetDeg = -1.5;

/// The dawn of [twilight] that ends the night of [startUtc], over or still to
/// come; null when that night has none. By day it is the dawn of the last night:
/// a stop some time after it can still come.
DateTime? dawnOfNight(
  SiteSettings? site,
  TwilightDefinition? twilight,
  DateTime startUtc,
) {
  final by = site?.copyWith(twilightDefinition: twilight);
  final darkness = _SolarDarkness(by);
  if (by == null || twilight == null || !darkness.hasSite) return null;
  var lowest = _utcMinute(_lowestSun(by, startUtc));
  // The daemon takes a dawn as the next one from sunset on.
  if (lowest.isAfter(startUtc) &&
      darkness.sunAltitudeAt(startUtc) >= _sunHasSetDeg) {
    lowest = lowest.subtract(const Duration(days: 1));
  }
  final sun = darkness.sunAltitudeAt(lowest);
  return darkness._belowLine(sun + _leastUnderLine) ? nightEnd(by, lowest) : null;
}

/// Whether a start at [startUtc] by day, or at dusk, has a night to come with a
/// dawn to stop at.
bool dawnComesLater(SiteSettings? site, DateTime startUtc) {
  final civil = site?.copyWith(twilightDefinition: TwilightDefinition.civil);
  return darkOfNight(civil, startUtc) == NightDark.some &&
      darkStart(civil, startUtc) != null;
}

/// Whether a run that starts at [startUtc] can still stop at [dawn].
bool canStopAt(DateTime? dawn, DateTime startUtc) =>
    dawn != null && dawn.difference(startUtc) >= _leastBeforeDawn;

/// The daemon works a dawn out by itself, some minutes off this one, and takes
/// no frame that would end after it: a start closer to it than this would end
/// at once.
const _leastBeforeDawn = Duration(minutes: 10);

/// Degrees: where the sun only grazes the line, the daemon may find no dawn.
const _leastUnderLine = 0.02;

const _dawnLabels = {
  TwilightDefinition.civil: 'Civil Dawn',
  TwilightDefinition.nautical: 'Nautical Dawn',
  TwilightDefinition.astronomical: 'Astronomical Dawn',
};

/// The twilight whose dawn has the provider label [label].
TwilightDefinition? twilightOfDawn(String label) => _dawnLabels.entries
    .where((e) => e.value == label)
    .firstOrNull
    ?.key;

/// [dawnStopAt]'s label.
String? dawnStopFor(SiteSettings? site, DateTime startUtc) =>
    dawnStopAt(site, startUtc)?.label;

/// The sun altitude below which [twilight] counts as dark.
double _twilightSunAltitudeDeg(TwilightDefinition twilight) =>
    switch (twilight) {
      TwilightDefinition.civil => -6.0,
      TwilightDefinition.nautical => -12.0,
      TwilightDefinition.astronomical => -18.0,
    };

double _julianDate(DateTime utc) =>
    utc.millisecondsSinceEpoch / 86400000.0 + 2440587.5;

/// Sun RA/Dec (deg) — Meeus ch. 25 low-accuracy solar position (≈0.01°).
(double, double) _sunEquatorialDeg(DateTime atUtc) {
  final t = (_julianDate(atUtc) - 2451545.0) / 36525.0;
  final l0 = mod360(280.46646 + 36000.76983 * t + 0.0003032 * t * t);
  final m = deg2rad(mod360(357.52911 + 35999.05029 * t - 0.0001537 * t * t));
  final c =
      (1.914602 - 0.004817 * t - 0.000014 * t * t) * math.sin(m) +
      (0.019993 - 0.000101 * t) * math.sin(2 * m) +
      0.000289 * math.sin(3 * m);
  final lambda = deg2rad(l0 + c);
  final eps = deg2rad(23.439);
  final ra = math.atan2(math.cos(eps) * math.sin(lambda), math.cos(lambda));
  final dec = math.asin((math.sin(eps) * math.sin(lambda)).clamp(-1.0, 1.0));
  return (mod360(_rad2deg(ra)), _rad2deg(dec));
}

/// Moon RA/Dec (deg) — Astronomical Almanac low-precision series (≈0.3°,
/// geocentric; an advisory figure, not an ephemeris).
(double, double) moonEquatorialDeg(DateTime atUtc) {
  final t = (_julianDate(atUtc) - 2451545.0) / 36525.0;
  final lambda =
      mod360(218.32 + 481267.881 * t) +
      6.29 * _sinDeg(135.0 + 477198.87 * t) -
      1.27 * _sinDeg(259.3 - 413335.36 * t) +
      0.66 * _sinDeg(235.7 + 890534.22 * t) +
      0.21 * _sinDeg(269.9 + 954397.74 * t) -
      0.19 * _sinDeg(357.5 + 35999.05 * t) -
      0.11 * _sinDeg(186.5 + 966404.03 * t);
  final beta =
      5.13 * _sinDeg(93.3 + 483202.02 * t) +
      0.28 * _sinDeg(228.2 + 960400.89 * t) -
      0.28 * _sinDeg(318.3 + 6003.15 * t) -
      0.17 * _sinDeg(217.6 - 407332.21 * t);
  final l = deg2rad(lambda);
  final b = deg2rad(beta);
  final eps = deg2rad(23.439);
  final x = math.cos(b) * math.cos(l);
  final y =
      math.cos(eps) * math.cos(b) * math.sin(l) - math.sin(eps) * math.sin(b);
  final z =
      math.sin(eps) * math.cos(b) * math.sin(l) + math.cos(eps) * math.sin(b);
  final ra = math.atan2(y, x);
  final dec = math.asin(z.clamp(-1.0, 1.0));
  return (mod360(_rad2deg(ra)), _rad2deg(dec));
}

/// Public sun/moon altitude snapshot for display surfaces (weather panel):
/// geometric altitudes (deg) of the sun and moon at [atUtc] from the site.
({double sunAltDeg, double moonAltDeg}) sunMoonAltitudeDeg(
  DateTime atUtc,
  double latitudeDeg,
  double longitudeDeg,
) {
  final lst = localSiderealTimeDeg(atUtc, longitudeDeg);
  final sun = _sunEquatorialDeg(atUtc);
  final moon = moonEquatorialDeg(atUtc);
  return (
    sunAltDeg: altitudeFromHourAngleDeg(
      sun.$2,
      latitudeDeg,
      mod360(lst - sun.$1),
    ),
    moonAltDeg: altitudeFromHourAngleDeg(
      moon.$2,
      latitudeDeg,
      mod360(lst - moon.$1),
    ),
  );
}

/// SQM-derived sky metrics — pure functions of the meter reading, matching
/// the formulas WeeWX's SQM extension publishes (verified against the live
/// feed): Schaefer NELM, sky luminance in cd/m², and NSU relative to a
/// 21.60 mag/arcsec² reference sky.
({double nelm, double luminanceCdM2, double nsu}) sqmDerived(
  double sqmMagArcsec2,
) {
  // Clamp to the physically plausible meter range (review r2): a garbage
  // reading (e.g. 0) would overflow 10^(4.316 - sqm/5) to Infinity and
  // propagate; real skies span ~16 (city) to ~22 (pristine) mag/arcsec².
  final sqm = sqmMagArcsec2.clamp(5.0, 30.0);
  final nelm =
      7.93 - 5.0 * (math.log(math.pow(10, 4.316 - sqm / 5.0) + 1) / math.ln10);
  final lum = 10.8e4 * math.pow(10, -0.4 * sqm);
  final nsu = math.pow(10, (21.60 - sqm) / 2.5);
  return (nelm: nelm, luminanceCdM2: lum.toDouble(), nsu: nsu.toDouble());
}

/// Public moon-phase snapshot for display surfaces (e.g. the weather panel):
/// illuminated fraction [0..1] plus waxing/waning (from the fraction's trend
/// over the next day) and a human phase name derived from both.
({double illuminatedFraction, bool waxing, String phaseName}) moonPhase(
  DateTime atUtc,
) {
  final f = moonIlluminatedFraction(atUtc);
  final waxing =
      moonIlluminatedFraction(atUtc.add(const Duration(hours: 24))) >= f;
  final String name;
  if (f < 0.03) {
    name = 'new moon';
  } else if (f > 0.97) {
    name = 'full moon';
  } else if (f < 0.35) {
    name = waxing ? 'waxing crescent' : 'waning crescent';
  } else if (f < 0.65) {
    name = waxing ? 'first quarter' : 'last quarter';
  } else {
    name = waxing ? 'waxing gibbous' : 'waning gibbous';
  }
  return (illuminatedFraction: f, waxing: waxing, phaseName: name);
}

/// Illuminated disc fraction 0–1 (Meeus ch. 48, sun at infinity).
double moonIlluminatedFraction(DateTime atUtc) {
  final sun = _sunEquatorialDeg(atUtc);
  final moon = moonEquatorialDeg(atUtc);
  final psi = deg2rad(angularSeparationDeg(sun.$1, sun.$2, moon.$1, moon.$2));
  return (1.0 - math.cos(psi)) / 2.0;
}

double angularSeparationDeg(
  double ra1Deg,
  double dec1Deg,
  double ra2Deg,
  double dec2Deg,
) {
  final d1 = deg2rad(dec1Deg);
  final d2 = deg2rad(dec2Deg);
  final cosSep =
      math.sin(d1) * math.sin(d2) +
      math.cos(d1) * math.cos(d2) * math.cos(deg2rad(ra1Deg - ra2Deg));
  return _rad2deg(math.acos(cosSep.clamp(-1.0, 1.0)));
}

/// Local apparent sidereal time (deg) — Meeus low-precision GMST +
/// east-positive longitude.
double localSiderealTimeDeg(DateTime atUtc, double longitudeDeg) {
  final d = _julianDate(atUtc) - 2451545.0;
  final gmst = mod360(280.46061837 + 360.98564736629 * d);
  return mod360(gmst + longitudeDeg);
}

/// A position's altitude above the site at [utc], in degrees.
double altitudeDegAt(
  double raDeg,
  double decDeg, {
  required double latitudeDeg,
  required double longitudeDeg,
  required DateTime utc,
}) => altitudeFromHourAngleDeg(
  decDeg,
  latitudeDeg,
  mod360(localSiderealTimeDeg(utc, longitudeDeg) - raDeg),
);

/// When a position below the horizon at [nowUtc] next rises, to five minutes;
/// null when it is up or never rises there.
DateTime? nextRiseUtc(
  double raDeg,
  double decDeg, {
  required double latitudeDeg,
  required double longitudeDeg,
  required DateTime nowUtc,
}) {
  bool up(DateTime t) =>
      altitudeDegAt(
        raDeg,
        decDeg,
        latitudeDeg: latitudeDeg,
        longitudeDeg: longitudeDeg,
        utc: t,
      ) >
      0;
  if (up(nowUtc)) return null;
  for (var m = 5; m <= 24 * 60; m += 5) {
    final t = nowUtc.add(Duration(minutes: m));
    if (up(t)) return t;
  }
  return null;
}

double altitudeFromHourAngleDeg(
  double decDeg,
  double latDeg,
  double hourAngleDeg,
) {
  final dec = deg2rad(decDeg);
  final lat = deg2rad(latDeg);
  final h = deg2rad(hourAngleDeg);
  return altitudeDegreesFromSine(
    _altitudeSine(
      math.sin(dec),
      math.cos(dec),
      math.sin(lat),
      math.cos(lat),
      math.cos(h),
    ),
  );
}

double _altitudeSine(
  double sinDec,
  double cosDec,
  double sinLat,
  double cosLat,
  double cosHourAngle,
) => sinDec * sinLat + cosDec * cosLat * cosHourAngle;

/// Geometric upper-culmination altitude: 90 − |φ − δ|.
double maxAltitudeDeg(double decDeg, double latDeg) =>
    (90.0 - (latDeg - decDeg).abs()).clamp(-90.0, 90.0);

double deg2rad(double d) => d * math.pi / 180.0;
double _rad2deg(double r) => r * 180.0 / math.pi;
double _sinDeg(double deg) => math.sin(deg2rad(mod360(deg)));

/// Solar darkness at the site's configured twilight line.
class _SolarDarkness {
  /// A site not loaded (null) is unset, so never dark (ADR 0015).
  _SolarDarkness(SiteSettings? site)
    : _latitudeDeg = site?.latitudeDeg ?? 0,
      _longitudeDeg = site?.longitudeDeg ?? 0,
      _line = site == null
          ? double.negativeInfinity
          : _twilightSunAltitudeDeg(site.twilightDefinition);

  final double _latitudeDeg;
  final double _longitudeDeg;
  final double _line;

  bool get hasSite => _latitudeDeg != 0 || _longitudeDeg != 0;

  bool _belowLine(double sunAltitudeDeg) => sunAltitudeDeg < _line;

  double sunAltitudeAt(DateTime utc) {
    final sun = _sunEquatorialDeg(utc);
    return altitudeDegAt(
      sun.$1,
      sun.$2,
      latitudeDeg: _latitudeDeg,
      longitudeDeg: _longitudeDeg,
      utc: utc,
    );
  }

  bool isDark(DateTime utc) => hasSite && _belowLine(sunAltitudeAt(utc));
}

/// The next twilight at [site], for sky flats: the sun between the horizon
/// and the site's twilight line. [dawn] when the sun rises through it, [from]
/// to the minute, [now] when it is twilight already. Null with no site, or
/// none within a day (a polar summer or winter).
typedef Twilight = ({bool dawn, DateTime from, bool now});

Twilight? nextTwilight(SiteSettings? site, DateTime nowUtc) {
  final darkness = _SolarDarkness(site);
  if (!darkness.hasSite) return null;
  bool inTwilight(DateTime t) {
    final sun = darkness.sunAltitudeAt(t);
    return sun <= 0 && !darkness._belowLine(sun);
  }

  bool rising(DateTime t) =>
      darkness.sunAltitudeAt(t.add(const Duration(minutes: 10))) >
      darkness.sunAltitudeAt(t);
  final now = _utcMinute(nowUtc);
  if (inTwilight(now)) return (dawn: rising(now), from: now, now: true);
  final from = _nextTransition(now, inTwilight);
  if (from == null) return null;
  return (dawn: rising(from), from: from, now: false);
}

/// Whether the sun is below the site's configured twilight line at [nowUtc].
bool isDarkNow(SiteSettings? site, {required DateTime nowUtc}) =>
    _SolarDarkness(site).isDark(nowUtc);

typedef DarkSpan = ({DateTime? start, DateTime? end, bool inProgress});

/// The current dark, or the next dark within a day, in UTC. During continuous
/// darkness the start is bounded to one day back and the dawn can be absent.
DarkSpan darkSpan(SiteSettings? site, DateTime nowUtc) {
  final darkness = _SolarDarkness(site);
  if (!darkness.hasSite) return (start: null, end: null, inProgress: false);
  final now = _utcMinute(nowUtc);
  final inProgress = darkness.isDark(now);
  final DateTime? start;
  if (inProgress) {
    final precedingLight = _nextTransition(
      now,
      (t) => !darkness.isDark(t),
      direction: -1,
    );
    start =
        precedingLight?.add(const Duration(minutes: 1)) ??
        now.subtract(const Duration(days: 1));
  } else {
    start = _nextTransition(now, darkness.isDark);
  }
  return (
    start: start,
    end: start == null ? null : nightEnd(site, start),
    inProgress: inProgress,
  );
}

DateTime _utcMinute(DateTime at) {
  final utc = at.toUtc();
  return DateTime.utc(utc.year, utc.month, utc.day, utc.hour, utc.minute);
}

DateTime? _nextTransition(
  DateTime from,
  bool Function(DateTime) matches, {
  int direction = 1,
}) {
  for (var minute = 1; minute <= 24 * 60; minute++) {
    final at = from.add(Duration(minutes: direction * minute));
    if (matches(at)) return at;
  }
  return null;
}

/// The upper transit nearest [atUtc], using the local sidereal angle.
DateTime nearestTransitUtc(DateTime atUtc, double hourAngleDeg) {
  final h = mod360(hourAngleDeg);
  final signedDeg = h <= 180.0 ? -h : 360.0 - h;
  return atUtc.toUtc().add(
    Duration(
      milliseconds: (signedDeg / _siderealDegPerDay * 24.0 * 3600000.0).round(),
    ),
  );
}

/// The eight compass points, clockwise from north, each for the 45° around it.
enum CompassPoint {
  n,
  ne,
  e,
  se,
  s,
  sw,
  w,
  nw;

  static CompassPoint at(double azimuthDeg) =>
      values[(mod360(azimuthDeg) / 45).round() % values.length];
}

typedef TargetSample = ({DateTime utc, double altitudeDeg, double azimuthDeg});

/// A target projection at a fixed site. Reuses the latitude and declination
/// terms when the ranker projects an entire grid of sidereal times.
class TargetPosition {
  TargetPosition(this.raDeg, double decDeg, SiteSettings site)
    : _longitudeDeg = site.longitudeDeg,
      _sinLat = math.sin(deg2rad(site.latitudeDeg)),
      _cosLat = math.cos(deg2rad(site.latitudeDeg)),
      _sinDec = math.sin(deg2rad(decDeg)),
      _cosDec = math.cos(deg2rad(decDeg));

  final double raDeg;
  final double _longitudeDeg;
  final double _sinLat;
  final double _cosLat;
  final double _sinDec;
  final double _cosDec;

  double altitudeSine(double cosHourAngle) =>
      _altitudeSine(_sinDec, _cosDec, _sinLat, _cosLat, cosHourAngle);

  double altitudeSineAt(DateTime utc) {
    final h = deg2rad(mod360(_hourAngleAt(utc)));
    return altitudeSine(math.cos(h));
  }

  /// The target at [utc]; [altitudeSine] where it is known already.
  TargetSample sample(DateTime utc, [double? altitudeSine]) {
    final h = deg2rad(_hourAngleAt(utc));
    final cosH = math.cos(h);
    return (
      utc: utc,
      altitudeDeg: altitudeDegreesFromSine(
        altitudeSine ?? this.altitudeSine(cosH),
      ),
      azimuthDeg: azimuthDeg(h, cosH),
    );
  }

  /// Bearing clockwise from north. Multiplying through by cos(δ) avoids
  /// dividing by it near the celestial poles, matching the daemon formula.
  double azimuthDeg(double hourAngleRad, double cosHourAngle) => mod360(
    _rad2deg(
          math.atan2(
            math.sin(hourAngleRad) * _cosDec,
            cosHourAngle * _sinLat * _cosDec - _sinDec * _cosLat,
          ),
        ) +
        180.0,
  );

  double _hourAngleAt(DateTime utc) =>
      localSiderealTimeDeg(utc, _longitudeDeg) - raDeg;
}

/// The target's retained altitude samples and their corresponding bearings.
class TargetTrack {
  /// [sampleTimes] is the caller's immutable time grid. A fixed [slotWidth]
  /// lets grids with gaps count each retained sample for its own slot.
  TargetTrack.fromAltitudeSamples(
    this._target,
    List<DateTime> sampleTimes,
    Iterable<double> altitudeSines, {
    this._slotWidth,
  }) : _times = sampleTimes,
       _altitudeSines = Float64List.fromList(altitudeSines.toList()) {
    assert(_times.length == _altitudeSines.length);
  }

  final TargetPosition _target;
  final List<DateTime> _times;
  final Float64List _altitudeSines;
  final Duration? _slotWidth;

  double _altitudeAt(int index) =>
      altitudeDegreesFromSine(_altitudeSines[index]);

  TargetSample _sampleAt(int index) =>
      _target.sample(_times[index], _altitudeSines[index]);

  late final List<TargetSample> samples = List.unmodifiable(
    List.generate(_times.length, _sampleAt),
  );

  /// The highest sample in this track, with the earliest breaking any tie.
  late final TargetSample? peak = _findPeak();

  TargetSample? _findPeak() {
    if (_times.isEmpty) return null;
    var best = 0;
    for (var i = 1; i < _times.length; i++) {
      if (_altitudeSines[i] > _altitudeSines[best]) best = i;
    }
    return _sampleAt(best);
  }

  /// Geometric upper transit nearest the sampled peak.
  DateTime? get transitUtc {
    final utc = peak?.utc;
    return utc == null
        ? null
        : nearestTransitUtc(utc, _target._hourAngleAt(utc));
  }

  /// The target at its highest between the first sample and the last: at its
  /// transit where that is among them, and at the [peak] otherwise.
  TargetSample? get highest {
    final at = transitUtc;
    return at == null || at.isBefore(_times.first) || at.isAfter(_times.last)
        ? peak
        : _target.sample(at);
  }

  /// Sampled time at or above [floorDeg]. Each sample represents the slot
  /// beginning there. The terminal point of an endpoint-inclusive curve
  /// contributes zero duration.
  double hoursAbove(double floorDeg) {
    var microseconds = 0;
    for (var i = 0; i < _times.length; i++) {
      if (_altitudeAt(i) >= floorDeg) {
        final slot =
            _slotWidth ??
            (i + 1 < _times.length
                ? _times[i + 1].difference(_times[i])
                : Duration.zero);
        microseconds += slot.inMicroseconds;
      }
    }
    return microseconds / Duration.microsecondsPerHour;
  }
}

/// An endpoint-inclusive altitude and azimuth curve with [intervals] equal
/// subdivisions of the supplied span.
TargetTrack targetTrack(
  SiteSettings site,
  double raDeg,
  double decDeg, {
  required DateTime from,
  required DateTime to,
  required int intervals,
}) {
  if (intervals < 1) throw RangeError.range(intervals, 1, null, 'intervals');
  if (to.isBefore(from)) throw ArgumentError.value(to, 'to', 'precedes from');
  final target = TargetPosition(raDeg, decDeg, site);
  final span = to.difference(from);
  final times = List<DateTime>.unmodifiable(
    List.generate(
      intervals + 1,
      (i) => from.toUtc().add(span * (i / intervals)),
    ),
  );
  return TargetTrack.fromAltitudeSamples(
    target,
    times,
    times.map(target.altitudeSineAt),
  );
}

double altitudeDegreesFromSine(double sine) =>
    _rad2deg(math.asin(sine.clamp(-1.0, 1.0)));

double mod360(double x) {
  final r = x % 360.0;
  return r < 0 ? r + 360.0 : r;
}
