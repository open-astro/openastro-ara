import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';

import '../../services/dso_catalog_service.dart' show designationKey;
import '../../services/tonight_sky_api.dart';
import '../../models/stats/stats_target.dart';
import '../../util/sky_tonight.dart'
    show
        CompassPoint,
        TargetTrack,
        darkSpan,
        isDarkNow,
        skySampleStepMinutes,
        targetTrack;
import '../../util/tonight_sky_local.dart' show isSameTarget;
import '../settings/site_settings_state.dart';
import '../simple_run_state.dart';
import '../stats/stats_targets_state.dart';
import 'tonight_sky_state.dart';

/// Tonight's Best (#1900): the ranker's list as the person sorts and filters
/// it, one list for both looks (Simple Mode's page, the full UI's Planning
/// panel). Both render this module and hold no sort, filter or marker logic.

/// [score] is the ranking itself.
enum BestSort { score, hoursLeft, transit, altitudeNow }

/// Show: the whole ranked night, or the Targets whose dark window is open now.
enum BestShow { allNight, upNow }

enum BestType { galaxy, nebula, cluster, planetary, other }

/// Peak altitude choices (degrees); 0 is Any.
const kBestPeakAlts = [0, 30, 45, 60];

/// The Type chip of an OpenNGC type code, or of the starter list's plain
/// words. Own switch, not `typeClass`: that
/// one keeps dark nebulae apart and passes an unknown code through.
BestType bestTypeOf(String openNgcCode) => switch (openNgcCode) {
  'G' || 'GGroup' || 'GPair' || 'GTrpl' || 'galaxy' => BestType.galaxy,
  'HII' ||
  'EmN' ||
  'RfN' ||
  'Neb' ||
  'SNR' ||
  'Cl+N' ||
  'DrkN' ||
  'nebula' => BestType.nebula,
  'OCl' || 'GCl' || '*Ass' || 'cluster' => BestType.cluster,
  'PN' => BestType.planetary,
  _ => BestType.other,
};

/// The kept choices (story 20), saved on this device.
class BestChoices {
  const BestChoices({
    this.sort = BestSort.score,
    this.types = const {},
    this.directions = const {},
    this.show,
    this.minPeakAltDeg = 0,
    this.fitsField = false,
    this.windowFromMin,
    this.windowToMin,
  });

  final BestSort sort;

  /// Empty = All.
  final Set<BestType> types;

  /// The sides of the sky a Target stands on ([standsIn]). Empty = any.
  final Set<CompassPoint> directions;

  /// Null until the person picks one: [tonightsBestShowProvider] then follows
  /// the sky.
  final BestShow? show;
  final int minPeakAltDeg;
  final bool fitsField;

  /// Imaging hours as minutes of the local day (0-1439); both null = no
  /// range. A To at or before From runs past midnight (21:00-01:00).
  final int? windowFromMin;
  final int? windowToMin;

  BestChoices copyWith({
    BestSort? sort,
    Set<BestType>? types,
    Set<CompassPoint>? directions,
    BestShow? show,
    int? minPeakAltDeg,
    bool? fitsField,
    int? windowFromMin,
    int? windowToMin,
    bool clearWindow = false,
  }) => BestChoices(
    sort: sort ?? this.sort,
    types: types ?? this.types,
    directions: directions ?? this.directions,
    show: show ?? this.show,
    minPeakAltDeg: minPeakAltDeg ?? this.minPeakAltDeg,
    fitsField: fitsField ?? this.fitsField,
    windowFromMin: clearWindow ? null : windowFromMin ?? this.windowFromMin,
    windowToMin: clearWindow ? null : windowToMin ?? this.windowToMin,
  );

  /// Whether a filter (not Sort) is set.
  bool get filtered =>
      types.isNotEmpty ||
      directions.isNotEmpty ||
      show == BestShow.upNow ||
      minPeakAltDeg != 0 ||
      fitsField ||
      windowFromMin != null;

  Map<String, Object> toJson() => {
    'sort': sort.name,
    'types': [for (final t in types) t.name],
    'directions': [for (final d in directions) d.name],
    'showPicked': ?show?.name,
    'minPeakAltDeg': minPeakAltDeg,
    'fitsField': fitsField,
    'windowFromMin': ?windowFromMin,
    'windowToMin': ?windowToMin,
  };

  /// Per field: an unknown or wrongly typed value falls back to its default,
  /// and never takes the other fields with it.
  factory BestChoices.fromJson(Object? raw) {
    if (raw is! Map) return const BestChoices();
    final types = raw['types'];
    final directions = raw['directions'];
    final peak = raw['minPeakAltDeg'];
    final from = raw['windowFromMin'];
    final to = raw['windowToMin'];
    // Only a whole range counts: one end alone, or a minute outside the day,
    // drops both.
    final range =
        from is int && to is int && _minuteOfDay(from) && _minuteOfDay(to);
    return BestChoices(
      sort: BestSort.values.asNameMap()[raw['sort']] ?? BestSort.score,
      types: {
        if (types is List)
          for (final t in types) ?BestType.values.asNameMap()[t],
      },
      directions: {
        if (directions is List)
          for (final d in directions) ?CompassPoint.values.asNameMap()[d],
      },
      // The version before wrote 'show' with every change of another choice, so
      // its 'allNight' says nothing; its 'upNow' was picked.
      show:
          BestShow.values.asNameMap()[raw['showPicked']] ??
          (raw['show'] == BestShow.upNow.name ? BestShow.upNow : null),
      // A hand-edited 30.0 equals 30 but is a double, not an int.
      minPeakAltDeg: kBestPeakAlts.contains(peak) ? (peak as num).toInt() : 0,
      fitsField: raw['fitsField'] is bool ? raw['fitsField'] as bool : false,
      windowFromMin: range ? from : null,
      windowToMin: range ? to : null,
    );
  }
}

bool _minuteOfDay(int m) => m >= 0 && m < 24 * 60;

/// Whether the dark window [start]..[end] overlaps the daily range
/// [fromMin]..[toMin] (minutes of the local day) on any day the window
/// touches. A range whose To is at or before From ends on the next day, so
/// equal ends cover the whole day. Touching ends overlap, as the window's own
/// open test (`windowStateFor`) includes its ends. No window: no overlap.
bool windowOverlapsRange(
  DateTime? start,
  DateTime? end,
  int fromMin,
  int toMin,
) {
  if (start == null || end == null) return false;
  final s = start.toLocal();
  final e = end.toLocal();
  final spanDays = toMin <= fromMin ? 1 : 0;
  // The range that began the day before the window may still run into it.
  for (
    var d = -1;
    d <= 0 || !DateTime(s.year, s.month, s.day + d).isAfter(e);
    d++
  ) {
    final day = DateTime(s.year, s.month, s.day + d);
    final from = DateTime(day.year, day.month, day.day, 0, fromMin);
    final to = DateTime(day.year, day.month, day.day + spanDays, 0, toMin);
    if (!from.isAfter(e) && !to.isBefore(s)) return true;
  }
  return false;
}

/// Whether [o] stands on the chosen sides of the sky long enough to image it
/// there: an hour of the time that counts, or all of a shorter one. What counts
/// is its dark window, from [nowUtc] on with Up now, and only the imaging hours
/// where they are set. No window or no track: no.
///
/// Not the azimuth at transit: a transit is always due north or due south.
bool standsIn(TonightSkyObject o, BestChoices choices, DateTime nowUtc) {
  var start = o.windowStartUtc;
  final end = o.windowEndUtc;
  final track = o.track;
  if (track == null || start == null || end == null) return false;
  if (choices.show == BestShow.upNow && start.isBefore(nowUtc)) start = nowUtc;
  final from = choices.windowFromMin;
  final to = choices.windowToMin;
  var counted = 0;
  var there = 0;
  for (final s in track.samples) {
    if (s.utc.isBefore(start) || !s.utc.isBefore(end)) continue;
    if (from != null && to != null && !_inDailyRange(s.utc, from, to)) continue;
    counted++;
    if (choices.directions.contains(CompassPoint.at(s.azimuthDeg))) there++;
  }
  return counted > 0 && there >= math.min(counted, 60 ~/ skySampleStepMinutes);
}

/// Whether [utc] falls in the daily range [fromMin]..[toMin], as
/// [windowOverlapsRange] reads one.
bool _inDailyRange(DateTime utc, int fromMin, int toMin) {
  final t = utc.toLocal();
  final m = t.hour * 60 + t.minute;
  return fromMin < toMin
      ? m >= fromMin && m < toMin
      : m >= fromMin || m < toMin;
}

/// What the rows' height curves run over: the site, and its dark tonight.
typedef BestNight = ({SiteSettings site, DateTime dusk, DateTime dawn});

/// One listed Target with what the screen shows beside the ranker's row.
class BestRow {
  const BestRow({
    required this.object,
    required this.type,
    required this.upNow,
    required this.belowHorizon,
    required this.inQueue,
    required this.collected,
    required this.moonSeparationDeg,
    this.night,
  });

  final TonightSkyObject object;
  final BestType type;

  /// Its dark window is open now.
  final bool upNow;

  /// Below the horizon at the rank instant.
  final bool belowHorizon;
  final bool inQueue;
  final bool collected;

  /// Set only on a Target the Moon affects; null draws nothing.
  final double? moonSeparationDeg;

  /// Its height from dusk to dawn, for the curve on its row; null with no site
  /// or no dark.
  final TargetTrack? night;
}

/// The parts of a height curve: about a quarter of an hour each, finer than a
/// row can show.
const _curveIntervals = 48;

/// The ranker's moon-full separation: past it the Moon does not hurt.
const _moonAffectsBelowDeg = 60;

/// True when any row has a known framing: the field is configured.
bool fieldKnown(List<TonightSkyObject> ranked) =>
    ranked.any((o) => o.framing != TonightFraming.unknown);

/// [ranked] as the person chose to see it. Never re-ranks: Score keeps the
/// ranker's order, and every sort is stable. Rows go only for a Target that
/// never rises (cut as the plan sheet's tiles cut it) and for the filters.
/// [queued] and [collected] are raw Target names, matched by designation
/// against every id, alias and name of the row.
List<BestRow> bestRows(
  List<TonightSkyObject> ranked,
  BestChoices choices, {
  required DateTime nowUtc,
  Iterable<String> queued = const [],
  Iterable<String> collected = const [],
  BestNight? night,
}) {
  final queuedKeys = {for (final n in queued) designationKey(n)};
  final collectedKeys = {for (final n in collected) designationKey(n)};
  bool any(Set<String> keys, TonightSkyObject o) =>
      [o.id, ...o.aliases, o.name].any((n) => keys.contains(designationKey(n)));
  // A filtered-out field is not applied when no row knows it.
  final useField = choices.fitsField && fieldKnown(ranked);
  final rows = <BestRow>[];
  for (final o in ranked) {
    if (o.maxAltitudeDeg <= 0) continue;
    final type = bestTypeOf(o.type);
    final up = windowStateFor(o, nowUtc) == TonightWindowState.open;
    if (choices.types.isNotEmpty && !choices.types.contains(type)) continue;
    if (choices.show == BestShow.upNow && !up) continue;
    if (o.maxAltitudeDeg < choices.minPeakAltDeg) continue;
    if (choices.directions.isNotEmpty && !standsIn(o, choices, nowUtc)) {
      continue;
    }
    final from = choices.windowFromMin;
    final to = choices.windowToMin;
    if (from != null &&
        to != null &&
        !windowOverlapsRange(o.windowStartUtc, o.windowEndUtc, from, to)) {
      continue;
    }
    if (useField &&
        o.framing != TonightFraming.goodFit &&
        o.framing != TonightFraming.good) {
      continue;
    }
    // One row per target, after the filters: the row that passes them stands
    // for the target, and carries the marks of its other rows.
    if (rows.any((r) => isSameTarget(r.object, o))) continue;
    final same = [for (final t in ranked) if (isSameTarget(t, o)) t];
    final sep = o.moonSeparationDeg;
    final moonHurts =
        sep != null &&
        sep < _moonAffectsBelowDeg &&
        (o.moonUpFraction ?? 0) > 0 &&
        (o.moonIlluminationPct ?? 0) > 0;
    rows.add(
      BestRow(
        object: o,
        type: type,
        upNow: up,
        // Altitude at the rank instant (at most one sky tick old). Not the
        // flat defaultHorizonAltitudeDeg nor the custom skyline: the row
        // carries no azimuth to test a skyline against.
        belowHorizon: o.altitudeDeg < 0,
        inQueue: same.any((t) => any(queuedKeys, t)),
        collected: same.any((t) => any(collectedKeys, t)),
        moonSeparationDeg: moonHurts ? sep : null,
        night: night == null
            ? null
            : targetTrack(
                night.site,
                o.raDeg,
                o.decDeg,
                from: night.dusk,
                to: night.dawn,
                intervals: _curveIntervals,
              ),
      ),
    );
  }
  // List.sort is not stable; sorting indexed pairs keeps ties in ranker order.
  final order = [for (final (i, r) in rows.indexed) (i, r)];
  int cmp((int, BestRow) a, (int, BestRow) b) {
    final c = switch (choices.sort) {
      BestSort.score => 0,
      // Quarter hours, so near-equal ones keep the ranking's order.
      BestSort.hoursLeft =>
        (b.$2.object.hoursLeft * 4).round().compareTo(
          (a.$2.object.hoursLeft * 4).round(),
        ),
      BestSort.transit => switch ((
        a.$2.object.transitUtc,
        b.$2.object.transitUtc,
      )) {
        (null, null) => 0,
        (null, _) => 1,
        (_, null) => -1,
        (final x?, final y?) => x.compareTo(y),
      },
      BestSort.altitudeNow => b.$2.object.altitudeDeg.compareTo(
        a.$2.object.altitudeDeg,
      ),
    };
    return c != 0 ? c : a.$1.compareTo(b.$1);
  }

  order.sort(cmp);
  return [for (final e in order) e.$2];
}

/// Whether only "Up now" hides every row of [ranked], and when the first of
/// them opens (null: none opens later). Null when something else hides them.
({DateTime? opensUtc})? onlyNotUpYet(
  List<TonightSkyObject> ranked,
  BestChoices choices, {
  required DateTime nowUtc,
}) {
  if (choices.show != BestShow.upNow) return null;
  final night = bestRows(
    // The directions as Up now counts them, or a Target that has left them
    // would stand for one that is still to come.
    choices.directions.isEmpty
        ? ranked
        : [for (final o in ranked) if (standsIn(o, choices, nowUtc)) o],
    choices.copyWith(show: BestShow.allNight, directions: const {}),
    nowUtc: nowUtc,
  );
  if (night.isEmpty) return null;
  DateTime? next;
  for (final r in night) {
    final start = r.object.windowStartUtc;
    if (start != null &&
        start.isAfter(nowUtc) &&
        (next == null || start.isBefore(next))) {
      next = start;
    }
  }
  return (opensUtc: next);
}

/// Saves [BestChoices] to `tonights_best.json` in app support: this device
/// only, apart from the synced planning prefs.
class TonightsBestPrefsService {
  TonightsBestPrefsService({Future<Directory> Function()? supportDir})
    : _supportDir = supportDir ?? getApplicationSupportDirectory;

  final Future<Directory> Function() _supportDir;
  static const _fileName = 'tonights_best.json';
  Future<void> _chain = Future<void>.value();

  Future<File> _file() async =>
      File('${(await _supportDir()).path}/$_fileName');

  /// The saved choices; defaults on a missing file or any read error.
  Future<BestChoices> load() async {
    try {
      final f = await _file();
      if (!await f.exists()) return const BestChoices();
      return BestChoices.fromJson(jsonDecode(await f.readAsString()));
    } catch (_) {
      return const BestChoices();
    }
  }

  Future<void> save(BestChoices c) {
    final task = _chain.then((_) async {
      try {
        await (await _file()).writeAsString(
          jsonEncode(c.toJson()),
          flush: true,
        );
      } catch (_) {
        /* best effort: a failed prefs write must not break the UI */
      }
    });
    _chain = task;
    return task;
  }
}

final tonightsBestPrefsServiceProvider = Provider<TonightsBestPrefsService>(
  (ref) => TonightsBestPrefsService(),
);

class TonightsBestChoicesNotifier extends Notifier<BestChoices> {
  bool _touched = false;
  final _ready = Completer<void>();
  Future<void> _saved = Future<void>.value();

  /// Completes once the saved choices are applied (or the load failed).
  Future<void> get ready => _ready.future;

  /// Completes when the last write lands.
  Future<void> get saved => _saved;

  @override
  BestChoices build() {
    unawaited(_restore());
    return const BestChoices();
  }

  Future<void> _restore() async {
    try {
      final loaded = await ref.read(tonightsBestPrefsServiceProvider).load();
      // A change that raced the load wins.
      if (!_touched && ref.mounted) state = loaded;
    } finally {
      if (!_ready.isCompleted) _ready.complete();
    }
  }

  void _set(BestChoices c) {
    _touched = true;
    state = c;
    _saved = ref.read(tonightsBestPrefsServiceProvider).save(c);
  }

  void setSort(BestSort s) => _set(state.copyWith(sort: s));
  void setShow(BestShow s) => _set(state.copyWith(show: s));
  void setMinPeakAlt(int deg) => _set(state.copyWith(minPeakAltDeg: deg));
  void setFitsField(bool on) => _set(state.copyWith(fitsField: on));

  /// Both ends, minutes of the local day.
  void setWindow(int fromMin, int toMin) =>
      _set(state.copyWith(windowFromMin: fromMin, windowToMin: toMin));
  void clearWindow() => _set(state.copyWith(clearWindow: true));
  void clearTypes() => _set(state.copyWith(types: const {}));

  void toggleDirection(CompassPoint d) {
    final next = {...state.directions};
    if (!next.remove(d)) next.add(d);
    _set(state.copyWith(directions: next));
  }

  void toggleType(BestType t) {
    final next = {...state.types};
    if (!next.remove(t)) next.add(t);
    _set(state.copyWith(types: next));
  }

  /// Resets the six filters (types, directions, Show, Peak altitude, Fits my
  /// field, Imaging hours); Sort stays, and so does a picked All night, which
  /// filters nothing. Show goes back to following the sky.
  void clearFilters() => _set(
    BestChoices(
      sort: state.sort,
      show: state.show == BestShow.allNight ? BestShow.allNight : null,
    ),
  );
}

final tonightsBestChoicesProvider =
    NotifierProvider<TonightsBestChoicesNotifier, BestChoices>(
      TonightsBestChoicesNotifier.new,
    );

/// Show, as picked, else by the sky: "Up now" once the sun is below the site's
/// own twilight line, where the dark windows open; the whole night before that
/// (a plan made in the afternoon needs the Targets that rise later). A site
/// not loaded, or an unset one, is never dark.
final tonightsBestShowProvider = Provider<BestShow>((ref) {
  final picked = ref.watch(tonightsBestChoicesProvider.select((c) => c.show));
  if (picked != null) return picked;
  // A session opened at dusk turns over when it gets dark (#1105).
  ref.watch(skyClockProvider);
  final site = ref.watch(siteSettingsProvider).value;
  final dark = isDarkNow(site, nowUtc: ref.read(clockProvider)());
  return dark ? BestShow.upNow : BestShow.allNight;
});

/// The choices the list is made with: [tonightsBestChoicesProvider] with Show
/// filled in.
final tonightsBestShownChoicesProvider = Provider<BestChoices>(
  (ref) => ref
      .watch(tonightsBestChoicesProvider)
      .copyWith(show: ref.watch(tonightsBestShowProvider)),
);

/// Tonight's dark for the rows' height curves, looked up again when the sky
/// clock ticks and not with every filter: it scans the sun minute by minute.
final tonightsBestNightProvider = Provider<BestNight?>((ref) {
  ref.watch(skyClockProvider);
  final site = ref.watch(siteSettingsProvider).value;
  final dark = darkSpan(site, ref.read(clockProvider)());
  final dusk = dark.start;
  final dawn = dark.end;
  return site == null || dusk == null || dawn == null
      ? null
      : (site: site, dusk: dusk, dawn: dawn);
});

/// The best of [ranked], the whole ranking, on the chosen sides of the sky.
/// With Up now those that are up, or the ones still to come when none is
/// ([onlyNotUpYet] says so then).
List<TonightSkyObject> bestInDirections(
  List<TonightSkyObject> ranked,
  BestChoices choices,
  DateTime nowUtc,
) {
  final there = ranked.where((o) => standsIn(o, choices, nowUtc));
  final up = [
    if (choices.show == BestShow.upNow)
      ...there
          .where((o) => windowStateFor(o, nowUtc) == TonightWindowState.open)
          .take(kRankedTargets),
  ];
  return up.isNotEmpty ? up : there.take(kRankedTargets).toList();
}

/// Apart from its caller, so that it holds no [Ref] on its way to the isolate.
List<TonightSkyObject> Function(List<TonightSkyObject>) _pickBest(
  BestChoices choices,
  DateTime nowUtc,
) =>
    (ranked) => bestInDirections(ranked, choices, nowUtc);

/// [bestInDirections], ranked apart: a filter over the whole sky's best would
/// leave few or none. Some nights nothing in the south is among those, with
/// hundreds of Targets standing there.
final tonightsBestInDirectionsProvider =
    FutureProvider.autoDispose<List<TonightSkyObject>>((ref) async {
      // Only what [standsIn] reads: no other choice ranks again.
      final (directions, show, from, to) = ref.watch(
        tonightsBestShownChoicesProvider.select(
          (c) => (c.directions, c.show, c.windowFromMin, c.windowToMin),
        ),
      );
      // With it, a refresh and the sky clock rank these again too.
      await ref.watch(tonightsBestProvider.future);
      final nowUtc = ref.read(clockProvider)().toUtc();
      return rankTonightsBest(
        ref,
        nowUtc,
        pick: _pickBest(
          BestChoices(
            directions: directions,
            show: show,
            windowFromMin: from,
            windowToMin: to,
          ),
          nowUtc,
        ),
      );
    });

/// The ranking the rows are picked from.
final tonightsBestRankedProvider = Provider<AsyncValue<List<TonightSkyObject>>>(
  (ref) =>
      ref.watch(
        tonightsBestShownChoicesProvider.select((c) => c.directions.isEmpty),
      )
      ? ref.watch(tonightsBestProvider)
      : ref.watch(tonightsBestInDirectionsProvider),
);

/// The list both looks show. It follows [tonightsBestRankedProvider], which
/// re-ranks on each sky clock tick by itself, so no listener of its own.
final tonightsBestListProvider = Provider<AsyncValue<List<BestRow>>>((ref) {
  final choices = ref.watch(tonightsBestShownChoicesProvider);
  final ranked = ref.watch(tonightsBestRankedProvider);
  final queued = ref.watch(
    simpleRunProvider.select((r) => [for (final t in r.targets) t.name]),
  );
  final collected = ref
      .watch(statsTargetsProvider)
      .maybeWhen(
        data: (l) => [for (final t in l ?? <StatsTarget>[]) t.targetName],
        orElse: () => const <String>[],
      );
  final night = ref.watch(tonightsBestNightProvider);
  final nowUtc = ref.read(clockProvider)().toUtc();
  List<BestRow> rows(List<TonightSkyObject> list) => bestRows(
    list,
    choices,
    nowUtc: nowUtc,
    queued: queued,
    collected: collected,
    night: night,
  );
  if (choices.directions.isNotEmpty && ranked.isLoading && !ranked.hasError) {
    // A direction was picked: what is known of it stays in sight while its best
    // are ranked, and only the ranking says that there are none.
    for (final known in [
      ranked.value,
      ref.watch(tonightsBestProvider).value,
    ]) {
      final shown = rows(known ?? const []);
      if (shown.isNotEmpty) return AsyncData(shown);
    }
    return const AsyncLoading();
  }
  return ranked.whenData(rows);
});
