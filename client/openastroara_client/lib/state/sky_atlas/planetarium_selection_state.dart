import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../util/sky_tonight.dart'
    show altitudeDegAt, maxAltitudeDeg, nextRiseUtc;
import 'site_location_state.dart';

/// What the planetarium has selected, as its page reports it in Simple Mode
/// (`?bare=1` hides the page's own info panel and posts a `selection` event).
/// [raHours]/[decDeg] are JNOW, as the rig takes a GoTo; [raJ2000Hours]/
/// [decJ2000Deg] are what plate-solve centring takes.
class PlanetariumSelection {
  final String name;
  final String kind;
  final double raHours;
  final double decDeg;
  final double raJ2000Hours;
  final double decJ2000Deg;

  /// Altitude now, degrees; at or below 0 the object is under the horizon.
  final double? altDeg;

  /// Altitude at transit from this site; at or below 0 it never rises here.
  final double maxAltDeg;

  /// Tonight's rise, when the page could work it out.
  final DateTime? rise;

  /// Its catalog designations ("M 42", "NGC 1976", "NAME Orion Nebula"), for
  /// the plan square's tag and the plan header, which names the first catalog
  /// one: the designation a search row or Card picked it by.
  final List<String> designations;

  const PlanetariumSelection({
    required this.name,
    required this.kind,
    required this.raHours,
    required this.decDeg,
    required this.raJ2000Hours,
    required this.decJ2000Deg,
    required this.maxAltDeg,
    this.altDeg,
    this.rise,
    this.designations = const [],
  });

  /// The same object, standing [altDeg] high now.
  PlanetariumSelection _standing({
    required double? altDeg,
    required double maxAltDeg,
    required DateTime? rise,
  }) => PlanetariumSelection(
    name: name,
    kind: kind,
    raHours: raHours,
    decDeg: decDeg,
    raJ2000Hours: raJ2000Hours,
    decJ2000Deg: decJ2000Deg,
    designations: designations,
    altDeg: altDeg,
    maxAltDeg: maxAltDeg,
    rise: rise,
  );

  bool get neverRises => maxAltDeg <= 0;
  bool get belowHorizon => (altDeg ?? 0) <= 0;

  /// One page payload, or null for "nothing selected" or a payload without a
  /// position (nothing to slew to).
  static PlanetariumSelection? tryFromJson(Object? json) {
    if (json is! Map) return null;
    double? n(String k) => (json[k] as num?)?.toDouble();
    final ra = n('raHours'), dec = n('decDeg'), maxAlt = n('maxAltDeg');
    if (ra == null || dec == null || maxAlt == null) return null;
    final riseMs = n('riseMs');
    return PlanetariumSelection(
      name: json['name'] is String ? json['name'] as String : 'Object',
      kind: json['kind'] is String ? json['kind'] as String : '',
      raHours: ra,
      decDeg: dec,
      // An older page sends JNOW only; close enough to start a centring.
      raJ2000Hours: n('raJ2000Hours') ?? ra,
      decJ2000Deg: n('decJ2000Deg') ?? dec,
      altDeg: n('altDeg'),
      maxAltDeg: maxAlt,
      rise: riseMs == null
          ? null
          : DateTime.fromMillisecondsSinceEpoch(riseMs.round()),
      designations: [
        if (json['designations'] case final List list) ...list.whereType<String>(),
      ],
    );
  }
}

class PlanetariumSelectionNotifier extends Notifier<PlanetariumSelection?> {
  @override
  PlanetariumSelection? build() => null;

  /// The pick is the one the sky page has too, and not one made here since.
  bool _onPage = false;

  void set(PlanetariumSelection? s) {
    _onPage = false;
    state = s;
  }

  /// The same pick at [site] (null: not known) and [utc]: an altitude is only
  /// true where and when it was worked out, and the shutter starts what is up.
  void standAt(SiteLocation? site, DateTime utc) {
    final here = state;
    if (here == null) return;
    final ra = here.raHours * 15, dec = here.decDeg;
    state = site == null
        ? here._standing(altDeg: null, maxAltDeg: here.maxAltDeg, rise: null)
        : here._standing(
            altDeg: altitudeDegAt(
              ra,
              dec,
              latitudeDeg: site.latitudeDeg,
              longitudeDeg: site.longitudeDeg,
              utc: utc,
            ),
            maxAltDeg: maxAltitudeDeg(dec, site.latitudeDeg),
            rise: _nextRise(here, site, utc),
          );
  }

  static DateTime? _nextRise(PlanetariumSelection s, SiteLocation site, DateTime utc) =>
      nextRiseUtc(
        s.raHours * 15,
        s.decDeg,
        latitudeDeg: site.latitudeDeg,
        longitudeDeg: site.longitudeDeg,
        nowUtc: utc,
      )?.toLocal();

  /// What the page says is selected. A place it has no object for is the one
  /// it was sent to: the pick made here stays, which knows its type and names.
  /// [again]: nobody picked anything, the page has new numbers for the pick it
  /// has. They are not for a newer one made here, nor bring back one put down.
  ///
  /// Its rise counts while it is still to come at [nowUtc]. The engine may have
  /// given the last one; the next is then worked out here, for [site].
  void fromPage(
    Object? json, {
    bool again = false,
    SiteLocation? site,
    DateTime? nowUtc,
  }) {
    if (again && !_onPage) return;
    var said = PlanetariumSelection.tryFromJson(json);
    final utc = nowUtc ?? DateTime.now().toUtc();
    if (said != null && !(said.rise?.isAfter(utc) ?? false)) {
      said = said._standing(
        altDeg: said.altDeg,
        maxAltDeg: said.maxAltDeg,
        rise: site == null ? null : _nextRise(said, site, utc),
      );
    }
    _onPage = said != null;
    final here = state;
    if (said != null &&
        here != null &&
        json is Map &&
        json['place'] == true &&
        (said.raJ2000Hours - here.raJ2000Hours).abs() < 1e-4 &&
        (said.decJ2000Deg - here.decJ2000Deg).abs() < 1e-3) {
      if (again) {
        state = here._standing(
          altDeg: said.altDeg,
          maxAltDeg: said.maxAltDeg,
          rise: said.rise,
        );
      }
      return;
    }
    state = said;
  }
}

final planetariumSelectionProvider =
    NotifierProvider<PlanetariumSelectionNotifier, PlanetariumSelection?>(
      PlanetariumSelectionNotifier.new,
    );

/// A search typed outside the planetarium (Simple Mode Plan's sheet), run
/// by the planetarium with its own search (catalogs, the daemon's resolver,
/// the engine). A bus like `planetariumCommandProvider`: every request
/// notifies, even the same text twice; consume it with `ref.listen`.
class PlanetariumSearchNotifier extends Notifier<String?> {
  @override
  String? build() => null;
  void search(String query) => state = query;
  void clear() => state = null;

  @override
  bool updateShouldNotify(String? previous, String? next) => next != null;
}

final planetariumSearchProvider =
    NotifierProvider<PlanetariumSearchNotifier, String?>(
      PlanetariumSearchNotifier.new,
    );

/// Coordinates typed in Simple Mode's search: Plan's sheet opens its
/// coordinates form on them, and clears this.
class SimpleTypedCoordinates extends Notifier<String?> {
  @override
  String? build() => null;
  void set(String? text) => state = text;
}

final simpleTypedCoordinatesProvider =
    NotifierProvider<SimpleTypedCoordinates, String?>(
      SimpleTypedCoordinates.new,
    );

/// The planetarium page has drawn its first sky since it loaded: Simple Mode
/// shows the Sky Map only then, so the tiles are never seen filling in.
class PlanetariumReadyNotifier extends Notifier<bool> {
  @override
  bool build() => false;
  void set(bool ready) => state = ready;
}

final planetariumReadyProvider =
    NotifierProvider<PlanetariumReadyNotifier, bool>(
      PlanetariumReadyNotifier.new,
    );
