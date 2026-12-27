import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openastroara/models/stats/stats_target.dart';
import 'package:openastroara/services/dso_catalog_service.dart';
import 'package:openastroara/services/tonight_sky_api.dart';
import 'package:openastroara/state/saved_server_state.dart';
import 'package:openastroara/state/settings/loaded_section.dart';
import 'package:openastroara/state/settings/site_settings_state.dart';
import 'package:openastroara/state/sky_atlas/dso_catalog_state.dart';
import 'package:openastroara/state/sky_atlas/tonight_sky_state.dart';
import 'package:openastroara/state/sky_atlas/tonights_best_list_state.dart';
import 'package:openastroara/state/stats/stats_targets_state.dart';
import 'package:openastroara/util/sky_tonight.dart';

import '../../support/settings_values.dart';

final _now = DateTime.utc(2026, 11, 17, 22);

TonightSkyObject _o(
  String id, {
  double score = 50,
  double alt = 40,
  double maxAlt = 70,
  String type = 'G',
  List<String> aliases = const [],
  String? name,
  DateTime? transit,
  DateTime? start,
  DateTime? end,
  TonightFraming framing = TonightFraming.good,
  double? moonSep,
  double? moonUp,
  double? moonIllum,
}) => TonightSkyObject(
  id: id,
  name: name ?? id,
  type: type,
  magnitude: 9,
  raDeg: 10,
  decDeg: 20,
  altitudeDeg: alt,
  maxAltitudeDeg: maxAlt,
  aliases: aliases,
  score: score,
  transitUtc: transit,
  windowStartUtc: start ?? _now.subtract(const Duration(hours: 1)),
  windowEndUtc: end ?? _now.add(const Duration(hours: 4)),
  framing: framing,
  moonSeparationDeg: moonSep,
  moonUpFraction: moonUp,
  moonIlluminationPct: moonIllum,
);

List<String> _ids(List<BestRow> r) => [for (final x in r) x.object.id];

List<BestRow> _rows(
  List<TonightSkyObject> ranked, [
  BestChoices c = const BestChoices(),
  List<String> queued = const [],
  List<String> collected = const [],
]) => bestRows(ranked, c, nowUtc: _now, queued: queued, collected: collected);

class _Stats extends StatsTargetsNotifier {
  _Stats(this._v);
  final List<StatsTarget> _v;
  @override
  Future<List<StatsTarget>?> build() async => _v;
}

class _Site extends SiteSettingsNotifier {
  _Site(this._v);
  final SiteSettings _v;
  @override
  LoadedSection<SiteSettings> build() =>
      LoadedSection(value: _v, source: SectionSource.rig);
}

/// Loads a saved Transit only when [gate] opens; saves nothing.
class _GatedPrefs extends TonightsBestPrefsService {
  final gate = Completer<void>();
  @override
  Future<BestChoices> load() async {
    await gate.future;
    return const BestChoices(sort: BestSort.transit);
  }

  @override
  Future<void> save(BestChoices c) async {}
}

void main() {
  group('one row per target', () {
    final big = _o('NGC6992', name: 'Eastern Veil', framing: TonightFraming.tooBig);
    final small = _o('NGC6995', name: 'Eastern Veil', framing: TonightFraming.goodFit);

    test('two rows of one target show as the better scored one', () {
      expect(_ids(_rows([big, small])), ['NGC6992']);
    });

    test('when a filter takes the better row, the other one stands for the target', () {
      expect(
        _ids(_rows([big, small], const BestChoices(fitsField: true))),
        ['NGC6995'],
      );
    });

    test('the row is marked for what was queued or taken under the other one', () {
      final r = _rows([big, small], const BestChoices(), ['NGC 6995'], ['NGC 6995']).single;
      expect((r.inQueue, r.collected), (true, true));
    });
  });

  // N1: B and C tie on altitude; ranker order C, B disagrees with name and
  // with score order (B 90 > C 70).
  final a = _o(
    'A',
    score: 80,
    alt: 20,
    transit: _now.add(const Duration(hours: 3)),
  );
  final c = _o(
    'C',
    score: 70,
    alt: 60,
    transit: _now.add(const Duration(hours: 2)),
  );
  final b = _o(
    'B',
    score: 90,
    alt: 60,
    transit: _now.add(const Duration(hours: 1)),
  );
  final ranked = [a, c, b];

  test('Score keeps the ranker order and never re-ranks', () {
    expect(_ids(_rows(ranked)), ['A', 'C', 'B']);
  });

  test('Transit puts the earliest transit first, an unknown transit last', () {
    final none = _o('N');
    expect(
      _ids(_rows([none, ...ranked], const BestChoices(sort: BestSort.transit))),
      ['B', 'C', 'A', 'N'],
    );
  });

  test('Most hours sorts by the hours left and near-equal ones keep the ranking order', () {
    TonightSkyObject h(String id, double hours) => TonightSkyObject(
      id: id,
      name: id,
      type: 'G',
      magnitude: 9,
      raDeg: 10,
      decDeg: 20,
      altitudeDeg: 40,
      maxAltitudeDeg: 60,
      hoursLeft: hours,
    );
    expect(
      _ids(
        _rows([
          h('A', 2),
          h('B', 5),
          h('C', 5.05),
          h('D', 7),
        ], const BestChoices(sort: BestSort.hoursLeft)),
      ),
      ['D', 'B', 'C', 'A'],
    );
  });

  test('Altitude now sorts highest first and ties keep the ranking order', () {
    expect(_ids(_rows(ranked, const BestChoices(sort: BestSort.altitudeNow))), [
      'C',
      'B',
      'A',
    ]);
  });

  test('the type codes fall in five groups', () {
    for (final t in ['G', 'GGroup', 'GPair', 'GTrpl']) {
      expect(bestTypeOf(t), BestType.galaxy, reason: t);
    }
    for (final t in ['HII', 'EmN', 'RfN', 'Neb', 'SNR', 'Cl+N', 'DrkN']) {
      expect(bestTypeOf(t), BestType.nebula, reason: t);
    }
    for (final t in ['OCl', 'GCl', '*Ass']) {
      expect(bestTypeOf(t), BestType.cluster, reason: t);
    }
    expect(bestTypeOf('PN'), BestType.planetary);
    expect(bestTypeOf('*'), BestType.other);
    expect(bestTypeOf('???'), BestType.other);
  });

  test('onlyNotUpYet names the next opening only when Up now alone hides the rows', () {
    final now = DateTime.utc(2026, 11, 17, 22);
    TonightSkyObject later(String id, int hours, {String type = 'G'}) => _o(
      id,
      type: type,
      start: now.add(Duration(hours: hours)),
      end: now.add(const Duration(hours: 9)),
    );
    final ranked = [later('B', 3), later('A', 2, type: 'HII')];
    ({DateTime? opensUtc})? ask(BestChoices c) =>
        onlyNotUpYet(ranked, c, nowUtc: now);
    const upNow = BestChoices(show: BestShow.upNow);
    expect(ask(upNow)?.opensUtc, now.add(const Duration(hours: 2)));
    expect(
      ask(upNow.copyWith(types: {BestType.galaxy}))?.opensUtc,
      now.add(const Duration(hours: 3)),
    );
    expect(ask(upNow.copyWith(types: {BestType.planetary})), isNull);
    expect(ask(const BestChoices(show: BestShow.allNight)), isNull);
  });

  test('several chips keep their union; no chip (All) keeps every row', () {
    final rows = [
      _o('G1', type: 'G'),
      _o('N1', type: 'HII'),
      _o('C1', type: 'OCl'),
    ];
    expect(_ids(_rows(rows)), ['G1', 'N1', 'C1']);
    expect(
      _ids(
        _rows(
          rows,
          const BestChoices(types: {BestType.galaxy, BestType.cluster}),
        ),
      ),
      ['G1', 'C1'],
    );
  });

  test(
    'All night keeps every ranked Target, Up now keeps open windows only',
    () {
      final later = _o(
        'L',
        start: _now.add(const Duration(hours: 2)),
        end: _now.add(const Duration(hours: 6)),
      );
      final gone = _o(
        'P',
        start: _now.subtract(const Duration(hours: 6)),
        end: _now.subtract(const Duration(hours: 1)),
      );
      final rows = [later, _o('U'), gone];
      expect(_ids(_rows(rows)), ['L', 'U', 'P']);
      expect(_ids(_rows(rows, const BestChoices(show: BestShow.upNow))), ['U']);
    },
  );

  test('below the horizon now is flagged and kept in All night', () {
    // Open window but altitude -6 at the rank instant: Up now must not use altitude.
    final low = _o('LOW', alt: -6);
    final rows = _rows([low, _o('HI', alt: 30)]);
    expect(_ids(rows), ['LOW', 'HI']);
    expect(rows.map((r) => r.belowHorizon), [true, false]);
    expect(_ids(_rows([low], const BestChoices(show: BestShow.upNow))), [
      'LOW',
    ]);
  });

  test('a Target that never rises is dropped, as the tiles drop it', () {
    final rows = [_o('UP'), _o('NEVER', maxAlt: 0), _o('BELOW', maxAlt: -12)];
    expect(_ids(_rows(rows)), ['UP']);
  });

  test('Queue and Collected read any designation of the row', () {
    final row = _o(
      'NGC 7000',
      name: 'North America Nebula',
      aliases: ['C 20', 'Sh2-117'],
    );
    final other = _o('M 31');
    final rows = _rows([row, other], const BestChoices(), ['c20'], ['NGC7000']);
    expect(rows.map((r) => r.inQueue), [true, false]);
    expect(rows.map((r) => r.collected), [true, false]);
    // The common name counts too (a queued block is named by what was picked).
    expect(
      _rows(
        [row],
        const BestChoices(),
        ['North America Nebula'],
      ).single.inQueue,
      isTrue,
    );
  });

  test('the Moon distance shows only on a Target the Moon affects', () {
    final hurt = _o('H', moonSep: 28, moonUp: 0.6, moonIllum: 80);
    final far = _o('F', moonSep: 75, moonUp: 0.6, moonIllum: 80);
    final down = _o('D', moonSep: 28, moonUp: 0, moonIllum: 80);
    final dark = _o('K', moonSep: 28, moonUp: 0.6, moonIllum: 0);
    final unknown = _o('U');
    final rows = _rows([hurt, far, down, dark, unknown]);
    expect(rows.map((r) => r.moonSeparationDeg), [28, null, null, null, null]);
  });

  test('Peak altitude keeps Targets whose transit altitude reaches the chosen height', () {
    final rows = [
      _o('P59', maxAlt: 59.9),
      _o('P60', maxAlt: 60),
      _o('P30', maxAlt: 30, alt: 80),
    ];
    expect(_ids(_rows(rows, const BestChoices(minPeakAltDeg: 60))), ['P60']);
    expect(_ids(_rows(rows, const BestChoices(minPeakAltDeg: 30))), [
      'P59',
      'P60',
      'P30',
    ]);
    expect(_ids(_rows(rows)), ['P59', 'P60', 'P30']);
  });

  test('Fits my field keeps good and good-fit framing', () {
    final rows = [
      _o('GOOD', framing: TonightFraming.good),
      _o('FIT', framing: TonightFraming.goodFit),
      _o('SMALL', framing: TonightFraming.tooSmall),
      _o('BIG', framing: TonightFraming.tooBig),
      _o('UNK', framing: TonightFraming.unknown),
    ];
    expect(_ids(_rows(rows, const BestChoices(fitsField: true))), [
      'GOOD',
      'FIT',
    ]);
  });

  test(
    'Fits my field is disabled with a reason when no row knows its framing',
    () {
      final rows = [
        _o('A', framing: TonightFraming.unknown),
        _o('B', framing: TonightFraming.unknown),
      ];
      expect(fieldKnown(rows), isFalse);
      expect(fieldKnown(const []), isFalse);
      expect(
        fieldKnown([...rows, _o('C', framing: TonightFraming.tooSmall)]),
        isTrue,
      );
      expect(_ids(_rows(rows, const BestChoices(fitsField: true))), ['A', 'B']);
    },
  );

  test('Peak altitude and Fits my field combine with the other filters', () {
    final rows = [
      _o('OK', type: 'G', maxAlt: 80, framing: TonightFraming.good),
      _o('LOWPEAK', type: 'G', maxAlt: 40, framing: TonightFraming.good),
      _o('BADFIT', type: 'G', maxAlt: 80, framing: TonightFraming.tooBig),
      _o('NEB', type: 'HII', maxAlt: 80, framing: TonightFraming.good),
    ];
    const ch = BestChoices(
      types: {BestType.galaxy},
      minPeakAltDeg: 60,
      fitsField: true,
    );
    expect(_ids(_rows(rows, ch)), ['OK']);
  });

  // Time-range filter (#2005): the range is minutes of the local day, so
  // each case builds its window from local DateTimes.
  group('time range', () {
    DateTime at(int day, int h, [int m = 0]) => DateTime(2026, 11, day, h, m);
    TonightSkyObject w(String id, DateTime? s, DateTime? e) => TonightSkyObject(
      id: id,
      name: id,
      type: 'G',
      magnitude: 9,
      raDeg: 10,
      decDeg: 20,
      altitudeDeg: 40,
      maxAltitudeDeg: 70,
      score: 50,
      windowStartUtc: s?.toUtc(),
      windowEndUtc: e?.toUtc(),
    );
    List<String> kept(TonightSkyObject o, int from, int to) =>
        _ids(_rows([o], BestChoices(windowFromMin: from, windowToMin: to)));
    const evening = 21 * 60, one = 60;

    test('an unset range leaves every row, windowless ones too', () {
      expect(_ids(_rows([w('A', at(17, 22), at(18, 2)), w('B', null, null)])), [
        'A',
        'B',
      ]);
    });

    test('a window inside the range, and one that only touches it, stay', () {
      expect(kept(w('A', at(17, 22), at(17, 23)), evening, 23 * 60 + 30), [
        'A',
      ]);
      expect(kept(w('A', at(17, 19), at(17, 21)), evening, 23 * 60), ['A']);
    });

    test('a window wholly outside the range goes', () {
      expect(
        kept(w('A', at(17, 18), at(17, 20, 59)), evening, 23 * 60),
        isEmpty,
      );
      expect(kept(w('A', at(17, 23, 1), at(18, 2)), evening, 23 * 60), isEmpty);
    });

    test(
      'a range that crosses midnight matches a window either side of it',
      () {
        expect(kept(w('A', at(17, 20), at(17, 21, 30)), evening, one), ['A']);
        expect(kept(w('A', at(18, 0, 30), at(18, 3)), evening, one), ['A']);
        expect(kept(w('A', at(18, 2), at(18, 5)), evening, one), isEmpty);
      },
    );

    test('a window that crosses midnight matches a range on the later day', () {
      expect(kept(w('A', at(17, 22), at(18, 4)), 2 * 60, 3 * 60), ['A']);
      expect(kept(w('A', at(17, 22), at(18, 4)), 5 * 60, 6 * 60), isEmpty);
    });

    test('a row with no dark window is dropped under an active range', () {
      expect(kept(w('A', null, null), evening, one), isEmpty);
      expect(kept(w('A', at(17, 22), null), evening, one), isEmpty);
    });

    test(
      'a window ending at midnight touches a range starting at midnight',
      () {
        expect(kept(w('A', at(17, 22), at(18, 0)), 0, one), ['A']);
      },
    );

    test('equal ends mean the whole day', () {
      expect(kept(w('A', at(17, 3), at(17, 4)), 600, 600), ['A']);
    });
  });

  // From the equator a star on the celestial equator climbs due east, passes
  // overhead at its transit and goes down due west.
  group('directions', () {
    const site = TestSiteSettings(longitudeDeg: 10);
    final ra = localSiderealTimeDeg(_now, site.longitudeDeg);
    final track = targetTrack(
      site,
      ra,
      0,
      from: _now.subtract(const Duration(hours: 6)),
      to: _now.add(const Duration(hours: 6)),
      intervals: 144,
    );
    TonightSkyObject t(
      int eastMin,
      int westMin, {
      bool tracked = true,
      String id = 'T',
    }) =>
        TonightSkyObject(
          id: id,
          name: id,
          type: 'G',
          magnitude: 9,
          raDeg: ra,
          decDeg: 0,
          altitudeDeg: 90,
          maxAltitudeDeg: 90,
          windowStartUtc: _now.subtract(Duration(minutes: eastMin)),
          windowEndUtc: _now.add(Duration(minutes: westMin)),
          track: tracked ? track : null,
        );
    bool kept(TonightSkyObject o, Set<CompassPoint> chosen) =>
        _rows([o], BestChoices(directions: chosen)).isNotEmpty;
    const east = {CompassPoint.e};
    const west = {CompassPoint.w};
    int minute(int fromNow) {
      final t = _now.add(Duration(minutes: fromNow)).toLocal();
      return t.hour * 60 + t.minute;
    }

    test('a Target stays when it stands there for an hour, wherever it is highest', () {
      expect(kept(t(60, 180), east), isTrue);
      expect(kept(t(55, 180), east), isFalse);
      expect(kept(t(60, 180), {CompassPoint.s, CompassPoint.nw}), isFalse);
    });

    test('two chosen directions count together', () {
      expect(kept(t(40, 45), east), isFalse);
      expect(kept(t(40, 45), {CompassPoint.w}), isFalse);
      expect(kept(t(40, 45), {CompassPoint.e, CompassPoint.w}), isTrue);
    });

    test('a dark window under an hour counts when all of it is there', () {
      expect(kept(t(30, 0), east), isTrue);
      expect(kept(t(30, 20), east), isFalse);
    });

    test('no direction keeps every Target, all eight too', () {
      expect(kept(t(5, 5), const {}), isTrue);
      expect(kept(t(5, 5), {...CompassPoint.values}), isTrue);
    });

    test('a Target whose way over the sky is not known goes under a direction', () {
      expect(kept(t(180, 180, tracked: false), const {}), isTrue);
      expect(kept(t(180, 180, tracked: false), east), isFalse);
    });

    test('Up now counts a direction from now on, All night the hours gone too', () {
      final o = t(180, 180);
      for (final (show, inEast) in [
        (BestShow.upNow, false),
        (BestShow.allNight, true),
      ]) {
        List<BestRow> rows(Set<CompassPoint> d) =>
            _rows([o], BestChoices(directions: d, show: show));
        expect(rows(east), inEast ? hasLength(1) : isEmpty, reason: show.name);
        expect(rows(west), hasLength(1), reason: show.name);
      }
    });

    test('with imaging hours only those count for a direction', () {
      final o = t(180, 180);
      bool during(int from, int to, Set<CompassPoint> d) => _rows([
        o,
      ], BestChoices(
        directions: d,
        windowFromMin: minute(from),
        windowToMin: minute(to),
      )).isNotEmpty;
      expect(during(-120, 0, east), isTrue);
      expect(during(-120, 0, west), isFalse);
      expect(during(0, 120, east), isFalse);
      expect(during(0, 120, west), isTrue);
      // An hour on either side.
      expect(during(-60, 65, east), isTrue);
      expect(during(-60, 65, west), isTrue);
      // From 23 hours ago to now: the range runs past midnight.
      expect(during(60, 0, east), isTrue);
    });

    test('with Up now and imaging hours, what is left of the hours counts', () {
      bool kept(Set<CompassPoint> d, BestShow show) => _rows([
        t(180, 180),
      ], BestChoices(
        directions: d,
        show: show,
        windowFromMin: minute(-60),
        windowToMin: minute(30),
      )).isNotEmpty;
      // Overhead, where it is now, reads as south.
      const gone = {CompassPoint.s, CompassPoint.w};
      expect(kept(east, BestShow.allNight), isTrue);
      expect(kept(gone, BestShow.allNight), isFalse);
      // Half an hour is left, none of it in the east.
      expect(kept(east, BestShow.upNow), isFalse);
      expect(kept(gone, BestShow.upNow), isTrue);
    });

    test('a Target that has left the direction is not one still to come', () {
      const c = BestChoices(directions: east, show: BestShow.upNow);
      final gone = t(180, 180);
      expect(_rows([gone], c), isEmpty);
      expect(onlyNotUpYet([gone], c, nowUtc: _now), isNull);
      // Its transit six hours from now, in the east until then.
      final opens = _now.add(const Duration(hours: 2));
      final later = TonightSkyObject(
        id: 'L',
        name: 'L',
        type: 'G',
        magnitude: 9,
        raDeg: ra + 90,
        decDeg: 0,
        altitudeDeg: 0,
        maxAltitudeDeg: 90,
        windowStartUtc: opens,
        windowEndUtc: _now.add(const Duration(hours: 5)),
        track: targetTrack(
          site,
          ra + 90,
          0,
          from: _now,
          to: _now.add(const Duration(hours: 5)),
          intervals: 60,
        ),
      );
      expect(_rows([gone, later], c), isEmpty);
      expect(onlyNotUpYet([gone, later], c, nowUtc: _now)?.opensUtc, opens);
    });

    test('the best of a direction are the ones up, or without any the ones to come', () {
      const upNow = BestChoices(directions: west, show: BestShow.upNow);
      // Transits in two hours, and stands in the west from then on.
      TonightSkyObject later(int i) => TonightSkyObject(
        id: 'L$i',
        name: 'L$i',
        type: 'G',
        magnitude: 9,
        raDeg: ra + 30,
        decDeg: 0,
        altitudeDeg: 60,
        maxAltitudeDeg: 90,
        windowStartUtc: _now.add(const Duration(hours: 1)),
        windowEndUtc: _now.add(const Duration(hours: 6)),
        track: targetTrack(
          site,
          ra + 30,
          0,
          from: _now,
          to: _now.add(const Duration(hours: 6)),
          intervals: 72,
        ),
      );
      // The ones to come score better, and are as many as a ranking lists.
      final toCome = [for (var i = 0; i < 40; i++) later(i)];
      final up = t(60, 180, id: 'UP');
      List<String> best(List<TonightSkyObject> ranked, BestChoices c) => [
        for (final o in bestInDirections(ranked, c, _now)) o.id,
      ];
      expect(best([...toCome, up], upNow), ['UP']);
      expect(best(toCome, upNow), [for (var i = 0; i < 30; i++) 'L$i']);
      expect(
        best([up, ...toCome], upNow.copyWith(show: BestShow.allNight)),
        ['UP', for (var i = 0; i < 29; i++) 'L$i'],
      );
    });

    test('a direction lists the best there, however many others score better, and follows the sky clock', () async {
      const site = TestSiteSettings(latitudeDeg: 41, longitudeDeg: -74);
      var now = DateTime.utc(2026, 12, 26, 3, 40);
      final ra = localSiderealTimeDeg(DateTime.utc(2026, 12, 26, 5), -74);
      PlanningDso star(String id, double raDeg, double decDeg) => PlanningDso(
        id: id,
        name: id,
        type: 'G',
        magnitude: 9,
        raDeg: raDeg,
        decDeg: decDeg,
      );
      final tick = StreamController<int>();
      final c = ProviderContainer(
        overrides: [
          tonightsBestPrefsServiceProvider.overrideWithValue(_GatedPrefs()),
          activeServerFutureProvider.overrideWith((ref) async => null),
          statsTargetsProvider.overrideWith(() => _Stats(const [])),
          siteSettingsProvider.overrideWith(() => _Site(site)),
          dsoCatalogProvider.overrideWith(
            (ref) async => [
              // High in the north, and lower in the south.
              for (var i = 0; i < 40; i++) star('N$i', ra + i / 10, 65),
              for (var i = 0; i < 3; i++) star('S$i', ra + i, 0),
            ],
          ),
          clockProvider.overrideWithValue(() => now),
          skyClockProvider.overrideWith((ref) => tick.stream),
        ],
      );
      addTearDown(() {
        c.dispose();
        tick.close();
      });
      c.listen(tonightsBestListProvider, (_, _) {});
      final n = c.read(tonightsBestChoicesProvider.notifier)
        ..setShow(BestShow.allNight);
      final all = await c.read(tonightsBestProvider.future);
      expect(all, hasLength(30));
      expect(all.where((o) => o.id.startsWith('S')), isEmpty);
      n.toggleDirection(CompassPoint.s);
      Future<List<TonightSkyObject>> south() async {
        await c.read(tonightsBestInDirectionsProvider.future);
        return [
          for (final r in c.read(tonightsBestListProvider).value!) r.object,
        ];
      }

      final first = await south();
      final ids = [for (final o in first) o.id];
      expect(ids, containsAll(['S0', 'S1', 'S2']));
      expect(ids.where((id) => id.startsWith('N')), isEmpty);
      expect(c.read(tonightsBestRankedProvider).value, hasLength(ids.length));
      now = DateTime.utc(2026, 12, 26, 6);
      tick.add(1);
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect((await south()).first.hoursLeft, lessThan(first.first.hoursLeft));
      // Without one the whole sky's best are back.
      n.toggleDirection(CompassPoint.s);
      expect(c.read(tonightsBestListProvider).value, hasLength(30));
    });

    test('while a direction is ranked its known rows stay, and none is not said yet', () async {
      final gate = Completer<List<TonightSkyObject>>();
      final c = ProviderContainer(
        overrides: [
          tonightsBestPrefsServiceProvider.overrideWithValue(_GatedPrefs()),
          statsTargetsProvider.overrideWith(() => _Stats(const [])),
          clockProvider.overrideWithValue(() => _now),
          skyClockProvider.overrideWith((ref) => const Stream<int>.empty()),
          tonightsBestProvider.overrideWith(
            (ref) async => [t(120, 0, id: 'E'), t(0, 120, id: 'W')],
          ),
          tonightsBestInDirectionsProvider.overrideWith((ref) => gate.future),
        ],
      );
      addTearDown(c.dispose);
      c.listen(tonightsBestListProvider, (_, _) {});
      final n = c.read(tonightsBestChoicesProvider.notifier)
        ..setShow(BestShow.allNight);
      await c.read(tonightsBestProvider.future);
      AsyncValue<List<BestRow>> list() => c.read(tonightsBestListProvider);
      n.toggleDirection(CompassPoint.e);
      expect(_ids(list().value!), ['E']);
      n
        ..toggleDirection(CompassPoint.e)
        ..toggleDirection(CompassPoint.n);
      expect(list().isLoading, isTrue);
      expect(list().value, isNull);
      gate.complete(const []);
      await Future<void>.delayed(Duration.zero);
      expect(list().value, isEmpty);
    });
  });

  test('every row carries its height from dusk to dawn, and none without a site', () async {
    Future<TargetTrack?> night(SiteSettings site) async {
      final c = ProviderContainer(
        overrides: [
          tonightsBestPrefsServiceProvider.overrideWithValue(_GatedPrefs()),
          tonightsBestProvider.overrideWith((ref) async => [_o('A')]),
          statsTargetsProvider.overrideWith(() => _Stats(const [])),
          siteSettingsProvider.overrideWith(() => _Site(site)),
          clockProvider.overrideWithValue(() => _now),
          skyClockProvider.overrideWith((ref) => const Stream<int>.empty()),
        ],
      );
      addTearDown(c.dispose);
      c.listen(tonightsBestListProvider, (_, _) {});
      await c.read(tonightsBestProvider.future);
      return c.read(tonightsBestListProvider).value!.single.night;
    }

    const site = TestSiteSettings(latitudeDeg: 41, longitudeDeg: -74);
    final dark = darkSpan(site, _now);
    final track = (await night(site))!;
    expect(track.samples.first.utc, dark.start);
    expect(track.samples.last.utc, dark.end);
    expect(
      track.samples.first.altitudeDeg,
      closeTo(
        altitudeDegAt(10, 20, latitudeDeg: 41, longitudeDeg: -74, utc: dark.start!),
        0.001,
      ),
    );
    expect(await night(const TestSiteSettings()), isNull);
  });

  test('past dawn the curves run over the next night', () async {
    const site = TestSiteSettings(latitudeDeg: 41, longitudeDeg: -74);
    var now = DateTime.utc(2026, 12, 26, 3, 40);
    final tick = StreamController<int>();
    addTearDown(tick.close);
    final c = ProviderContainer(
      overrides: [
        tonightsBestPrefsServiceProvider.overrideWithValue(_GatedPrefs()),
        tonightsBestProvider.overrideWith((ref) async => [_o('A')]),
        statsTargetsProvider.overrideWith(() => _Stats(const [])),
        siteSettingsProvider.overrideWith(() => _Site(site)),
        clockProvider.overrideWithValue(() => now),
        skyClockProvider.overrideWith((ref) => tick.stream),
      ],
    );
    addTearDown(c.dispose);
    c.listen(tonightsBestListProvider, (_, _) {});
    c.read(tonightsBestChoicesProvider.notifier).setShow(BestShow.allNight);
    await c.read(tonightsBestProvider.future);
    List<DateTime> night() {
      final s = c.read(tonightsBestListProvider).value!.single.night!.samples;
      return [s.first.utc, s.last.utc];
    }

    List<DateTime?> dark() {
      final d = darkSpan(site, now);
      return [d.start, d.end];
    }

    expect(night(), dark());
    final last = night();
    now = DateTime.utc(2026, 12, 26, 17);
    tick.add(1);
    await Future<void>.delayed(Duration.zero);
    expect(night(), dark());
    expect(night().first.isAfter(last.last), isTrue);
  });

  group('kept choices', () {
    late Directory dir;
    setUp(() => dir = Directory.systemTemp.createTempSync('best_prefs'));
    tearDown(() => dir.deleteSync(recursive: true));

    ProviderContainer make({List<TonightSkyObject> list = const []}) {
      final container = ProviderContainer(
        overrides: [
          tonightsBestPrefsServiceProvider.overrideWithValue(
            TonightsBestPrefsService(supportDir: () async => dir),
          ),
          tonightsBestProvider.overrideWith((ref) async => list),
          statsTargetsProvider.overrideWith(() => _Stats(const [])),
        ],
      );
      addTearDown(container.dispose);
      return container;
    }

    test('sort, types, Show, Peak altitude and Fits my field come back after a restart', () async {
      final first = make();
      final n = first.read(tonightsBestChoicesProvider.notifier);
      await n.ready;
      n.setSort(BestSort.transit);
      n.toggleType(BestType.nebula);
      n.toggleType(BestType.galaxy);
      n.toggleType(BestType.galaxy);
      n.setShow(BestShow.upNow);
      n.setMinPeakAlt(45);
      n.setFitsField(true);
      n.setWindow(21 * 60, 60);
      await n.saved;
      final second = make();
      await second.read(tonightsBestChoicesProvider.notifier).ready;
      final got = second.read(tonightsBestChoicesProvider);
      expect(got.sort, BestSort.transit);
      expect(got.types, {BestType.nebula});
      expect(got.show, BestShow.upNow);
      expect(got.minPeakAltDeg, 45);
      expect(got.fitsField, isTrue);
      expect(got.windowFromMin, 21 * 60);
      expect(got.windowToMin, 60);
    });

    test('the directions come back after a restart, and Clear filters drops them', () async {
      Future<(TonightsBestChoicesNotifier, BestChoices)> start() async {
        final c = make();
        final n = c.read(tonightsBestChoicesProvider.notifier);
        await n.ready;
        return (n, c.read(tonightsBestChoicesProvider));
      }

      final (first, _) = await start();
      first
        ..toggleDirection(CompassPoint.e)
        ..toggleDirection(CompassPoint.nw)
        ..toggleDirection(CompassPoint.s)
        ..toggleDirection(CompassPoint.s);
      await first.saved;
      final (second, got) = await start();
      expect(got.directions, {CompassPoint.e, CompassPoint.nw});
      expect(got.filtered, isTrue);
      second.clearFilters();
      await second.saved;
      expect((await start()).$2.directions, isEmpty);
    });

    test('a stored direction that is none of the eight is dropped alone', () async {
      File('${dir.path}/tonights_best.json').writeAsStringSync(
        jsonEncode({
          'directions': ['e', 'up', 7],
          'fitsField': true,
        }),
      );
      final c = make();
      await c.read(tonightsBestChoicesProvider.notifier).ready;
      final got = c.read(tonightsBestChoicesProvider);
      expect(got.directions, {CompassPoint.e});
      expect(got.fitsField, isTrue);
    });

    test(
      'a stored range that is half set or out of the day is dropped',
      () async {
        File('${dir.path}/tonights_best.json').writeAsStringSync(
          jsonEncode({'windowFromMin': 90, 'windowToMin': 1440}),
        );
        final c = make();
        await c.read(tonightsBestChoicesProvider.notifier).ready;
        final got = c.read(tonightsBestChoicesProvider);
        expect(got.windowFromMin, isNull);
        expect(got.windowToMin, isNull);
      },
    );

    test(
      'an unknown stored value falls back to the default, not a crash',
      () async {
        File('${dir.path}/tonights_best.json').writeAsStringSync(
          jsonEncode({
            'sort': 'luck',
            'types': ['galaxy', 'quasar', 7],
            'show': 'always',
            'minPeakAltDeg': 33,
            'fitsField': 'yes',
          }),
        );
        final c = make();
        await c.read(tonightsBestChoicesProvider.notifier).ready;
        final got = c.read(tonightsBestChoicesProvider);
        expect(got.sort, BestSort.score);
        expect(got.types, {
          BestType.galaxy,
        }, reason: 'one bad entry keeps the good one');
        expect(got.show, isNull, reason: 'the sky decides again');
        expect(got.minPeakAltDeg, 0);
        expect(got.fitsField, isFalse);
        // One bad field never discards the others.
        File('${dir.path}/tonights_best.json')
            .writeAsStringSync(jsonEncode({'sort': 'transit', 'show': 42}));
        final d = make();
        await d.read(tonightsBestChoicesProvider.notifier).ready;
        expect(d.read(tonightsBestChoicesProvider).sort, BestSort.transit);
        // Non-map and malformed file.
        File('${dir.path}/tonights_best.json').writeAsStringSync('[1]');
        final e = make();
        await e.read(tonightsBestChoicesProvider.notifier).ready;
        expect(e.read(tonightsBestChoicesProvider).sort, BestSort.score);
        File('${dir.path}/tonights_best.json').writeAsStringSync('{nope');
        final f = make();
        await f.read(tonightsBestChoicesProvider.notifier).ready;
        expect(f.read(tonightsBestChoicesProvider).show, isNull);
      },
    );

    test(
      'a Peak altitude saved as 30.0 loads as 30 and keeps the other choices',
      () async {
        // A hand edit of the file can write the whole number as a double.
        File('${dir.path}/tonights_best.json').writeAsStringSync(
          '{"sort": "transit", "minPeakAltDeg": 30.0, "fitsField": true}',
        );
        final c = make();
        await c.read(tonightsBestChoicesProvider.notifier).ready;
        final got = c.read(tonightsBestChoicesProvider);
        expect(got.minPeakAltDeg, 30);
        expect(got.sort, BestSort.transit);
        expect(got.fitsField, isTrue);
      },
    );

    test('a change that races the load wins', () async {
      // The load is held until after the change, and the save never reaches
      // the file, so only the race guard keeps the change.
      final prefs = _GatedPrefs();
      final c = ProviderContainer(
        overrides: [tonightsBestPrefsServiceProvider.overrideWithValue(prefs)],
      );
      addTearDown(c.dispose);
      final n = c.read(tonightsBestChoicesProvider.notifier);
      n.setSort(BestSort.altitudeNow);
      prefs.gate.complete();
      await n.ready;
      expect(c.read(tonightsBestChoicesProvider).sort, BestSort.altitudeNow);
    });

    test('Clear filters resets types, Show, Peak altitude and Fits my field; Sort stays', () async {
      final c = make();
      final n = c.read(tonightsBestChoicesProvider.notifier);
      await n.ready;
      n
        ..setSort(BestSort.transit)
        ..toggleType(BestType.cluster)
        ..setShow(BestShow.upNow)
        ..setMinPeakAlt(60)
        ..setFitsField(true)
        ..setWindow(21 * 60, 60)
        ..clearFilters();
      // Windows cannot delete the dir while a save holds the file open.
      await n.saved;
      final got = c.read(tonightsBestChoicesProvider);
      expect(got.sort, BestSort.transit);
      expect(got.filtered, isFalse);
      expect(got.types, isEmpty);
      expect(got.minPeakAltDeg, 0);
      expect(got.fitsField, isFalse);
      expect(got.windowFromMin, isNull);
      expect(got.windowToMin, isNull);
    });

    test('Clear filters leaves Show as it was unless it was the filter', () async {
      Future<BestShow?> cleared(BestShow? picked) async {
        final c = make();
        final n = c.read(tonightsBestChoicesProvider.notifier);
        await n.ready;
        if (picked != null) n.setShow(picked);
        n
          ..setMinPeakAlt(60)
          ..clearFilters();
        await n.saved;
        final again = make();
        await again.read(tonightsBestChoicesProvider.notifier).ready;
        final kept = again.read(tonightsBestChoicesProvider).show;
        expect(c.read(tonightsBestChoicesProvider).show, kept);
        return kept;
      }

      expect(await cleared(null), isNull, reason: 'the sky still decides');
      expect(await cleared(BestShow.upNow), isNull);
      expect(await cleared(BestShow.allNight), BestShow.allNight, reason: 'picked, and hides nothing');
    });

    test("an older version's file counts as a choice of Show only for Up now", () async {
      // It wrote 'allNight' with every other choice, picked or not.
      for (final (was, now) in [
        ('allNight', null),
        ('upNow', BestShow.upNow),
      ]) {
        File('${dir.path}/tonights_best.json')
            .writeAsStringSync(jsonEncode({'sort': 'transit', 'show': was}));
        final c = make();
        await c.read(tonightsBestChoicesProvider.notifier).ready;
        expect(c.read(tonightsBestChoicesProvider).show, now, reason: was);
        expect(c.read(tonightsBestChoicesProvider).sort, BestSort.transit);
      }
      // Picked in this version, the whole night is kept.
      final c = make();
      final n = c.read(tonightsBestChoicesProvider.notifier);
      await n.ready;
      n.setShow(BestShow.allNight);
      await n.saved;
      final again = make();
      await again.read(tonightsBestChoicesProvider.notifier).ready;
      expect(again.read(tonightsBestChoicesProvider).show, BestShow.allNight);
    });

    test('Score with no filter starts with the four tiles of tonightsBest, not of tonightSkyProvider', () async {
      final best = [
        _o('N1', maxAlt: 0),
        for (var i = 1; i <= 5; i++) _o('B$i'),
      ];
      final whole = [_o('WHOLE_NIGHT'), for (var i = 1; i <= 5; i++) _o('B$i')];
      final container = ProviderContainer(
        overrides: [
          tonightsBestPrefsServiceProvider.overrideWithValue(
            TonightsBestPrefsService(supportDir: () async => dir),
          ),
          tonightsBestProvider.overrideWith((ref) async => best),
          tonightSkyProvider.overrideWith((ref) async => whole),
          statsTargetsProvider.overrideWith(() => _Stats(const [])),
        ],
      );
      addTearDown(container.dispose);
      await container.read(tonightsBestChoicesProvider.notifier).ready;
      await container.read(tonightsBestProvider.future);
      final rows = container.read(tonightsBestListProvider).value!;
      expect(_ids(rows).take(4), ['B1', 'B2', 'B3', 'B4']);
    });

    test('a sky clock tick ranks again and the list follows', () async {
      final tick = StreamController<int>();
      addTearDown(tick.close);
      var n = 0;
      final container = ProviderContainer(
        overrides: [
          tonightsBestPrefsServiceProvider.overrideWithValue(
            TonightsBestPrefsService(supportDir: () async => dir),
          ),
          skyClockProvider.overrideWith((ref) => tick.stream),
          tonightsBestProvider.overrideWith((ref) async {
            ref.watch(skyClockProvider);
            return [_o(n++ == 0 ? 'A' : 'B')];
          }),
          statsTargetsProvider.overrideWith(() => _Stats(const [])),
        ],
      );
      addTearDown(container.dispose);
      container.listen(tonightsBestListProvider, (_, _) {});
      await container.read(tonightsBestProvider.future);
      expect(_ids(container.read(tonightsBestListProvider).value!), ['A']);
      tick.add(1);
      await Future<void>.delayed(Duration.zero);
      await container.read(tonightsBestProvider.future);
      expect(_ids(container.read(tonightsBestListProvider).value!), ['B']);
    });

    test('markers come from the Queue and the Collected targets', () async {
      final container = ProviderContainer(
        overrides: [
          tonightsBestPrefsServiceProvider.overrideWithValue(
            TonightsBestPrefsService(supportDir: () async => dir),
          ),
          tonightsBestProvider.overrideWith(
            (ref) async => [
              _o('M 31', aliases: ['NGC 224']),
            ],
          ),
          statsTargetsProvider.overrideWith(
            () => _Stats(const [StatsTarget(targetName: 'NGC224')]),
          ),
        ],
      );
      addTearDown(container.dispose);
      await container.read(tonightsBestProvider.future);
      await container.read(statsTargetsProvider.future);
      final row = container.read(tonightsBestListProvider).value!.single;
      expect(row.collected, isTrue);
      expect(row.inQueue, isFalse);
    });
  });
}
