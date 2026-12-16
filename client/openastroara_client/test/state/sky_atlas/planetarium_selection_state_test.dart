import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openastroara/state/sky_atlas/planetarium_selection_state.dart';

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
}
