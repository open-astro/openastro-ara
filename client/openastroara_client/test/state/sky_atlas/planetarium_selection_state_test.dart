import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openastroara/state/sky_atlas/planetarium_selection_state.dart';
import 'package:openastroara/state/sky_atlas/site_location_state.dart';

void main() {
  test('the sky page naming a typed place keeps the pick made here; another place or object replaces it', () {
    final c = ProviderContainer();
    addTearDown(c.dispose);
    final picked = c.read(planetariumSelectionProvider.notifier);
    const typed = PlanetariumSelection(
      name: 'Field 7',
      kind: 'Galaxy',
      raHours: 10.5,
      decDeg: 20,
      raJ2000Hours: 10.5,
      decJ2000Deg: 20,
      maxAltDeg: 60,
      designations: ['Field 7', 'PGC 1'],
    );
    Map<String, Object?> said(double ra, {bool place = true}) => {
      'name': 'Field 7',
      'raHours': ra + 0.02,
      'decDeg': 19.9,
      'raJ2000Hours': ra,
      'decJ2000Deg': 20.0,
      'maxAltDeg': 60,
      if (place) 'place': true,
    };
    picked.set(typed);
    picked.fromPage(said(10.5));
    expect(c.read(planetariumSelectionProvider), typed);
    picked.fromPage(said(11));
    expect(c.read(planetariumSelectionProvider)!.raJ2000Hours, 11);
    picked.set(typed);
    picked.fromPage(said(10.5, place: false));
    expect(c.read(planetariumSelectionProvider)!.designations, isEmpty);
    picked.fromPage(null);
    expect(c.read(planetariumSelectionProvider), isNull);
  });

  Map<String, Object?> said(String name, double alt, {bool place = false}) => {
    'name': name, 'raHours': 1.0, 'decDeg': 20.0, 'raJ2000Hours': 1.0, 'decJ2000Deg': 20.0,
    'altDeg': alt, 'maxAltDeg': 60 + alt / 10, if (place) 'place': true,
  };

  test('a pick the page says again gets its new numbers; one made here since, or put down, stays', () {
    final c = ProviderContainer();
    addTearDown(c.dispose);
    final picked = c.read(planetariumSelectionProvider.notifier);
    PlanetariumSelection? now() => c.read(planetariumSelectionProvider);
    picked.fromPage(said('A', 40));
    picked.fromPage(said('A', -30), again: true);
    expect((now()!.name, now()!.altDeg, now()!.maxAltDeg), ('A', -30, 57));
    picked.fromPage(null, again: true);
    expect(now(), isNull, reason: 'the page has none any more');
    const own = PlanetariumSelection(
      name: 'B', kind: 'Galaxy', raHours: 1, decDeg: 20, raJ2000Hours: 1, decJ2000Deg: 20,
      maxAltDeg: 60, altDeg: 40, designations: ['B', 'PGC 1'],
    );
    for (final mine in [own, null]) {
      picked.fromPage(said('A', 40));
      picked.set(mine);
      picked.fromPage(said('A', -30), again: true);
      expect(now(), mine);
    }
    // A place: its names and type are from here, its numbers from the page.
    picked.set(own);
    picked.fromPage(said('B', 40, place: true));
    expect(now(), own);
    picked.fromPage(said('B', -30, place: true), again: true);
    expect((now()!.kind, now()!.designations.last, now()!.altDeg, now()!.maxAltDeg), ('Galaxy', 'PGC 1', -30, 57));
  });

  test('a pick stands where its position is at the site and the hour given', () {
    final c = ProviderContainer();
    addTearDown(c.dispose);
    final picked = c.read(planetariumSelectionProvider.notifier);
    PlanetariumSelection now() => c.read(planetariumSelectionProvider)!;
    const north = SiteLocation(latitudeDeg: 50, longitudeDeg: 0, elevationM: 0);
    final utc = DateTime.utc(2026, 12, 16, 22);
    picked.standAt(north, utc); // none picked: nothing to do
    expect(c.read(planetariumSelectionProvider), isNull);
    // 1 h, +20: up in the evening, down twelve sidereal hours later.
    picked.fromPage(said('A', 12));
    picked.standAt(north, utc);
    expect((now().belowHorizon, now().neverRises, now().rise), (false, false, null));
    expect(now().maxAltDeg, 60);
    picked.standAt(north, utc.add(const Duration(hours: 12)));
    expect((now().name, now().belowHorizon, now().neverRises), ('A', true, false));
    final rise = now().rise!.toUtc();
    expect(rise.isAfter(utc.add(const Duration(hours: 12))), isTrue);
    picked.standAt(north, rise.add(const Duration(minutes: 5)));
    expect(now().altDeg, inInclusiveRange(0, 3));
    // From 75 S it never comes up.
    picked.standAt(const SiteLocation(latitudeDeg: -75, longitudeDeg: 0, elevationM: 0), utc);
    expect((now().belowHorizon, now().neverRises, now().rise), (true, true, null));
    // No site known: not up, so nothing starts on it.
    picked.standAt(null, utc);
    expect((now().altDeg, now().belowHorizon), (null, true));
  });

  // By the almanac: at 0 h UTC on 2000-01-01 the sidereal time at Greenwich is
  // 6.6645 h, so what has that right ascension is on the meridian there.
  test('a pick is as high as its right ascension and the hour say, to a tenth of a degree', () {
    final c = ProviderContainer();
    addTearDown(c.dispose);
    final picked = c.read(planetariumSelectionProvider.notifier);
    const site = SiteLocation(latitudeDeg: 50, longitudeDeg: 0, elevationM: 0);
    final utc = DateTime.utc(2000);
    for (final (raHours, altDeg) in [(6.6645, 60.0), (18.6645, -20.0), (0.6645, 15.19)]) {
      picked.fromPage({...said('A', 40), 'raHours': raHours});
      picked.standAt(site, utc);
      expect(c.read(planetariumSelectionProvider)!.altDeg, closeTo(altDeg, 0.1), reason: '$raHours h');
    }
  });
}
