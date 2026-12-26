import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openastroara/l10n/l10n.dart';
import 'package:openastroara/util/sky_flats_note.dart';

import '../support/settings_values.dart';

void main() {
  final en = lookupAppLocalizations(const Locale('en'));
  final pt = lookupAppLocalizations(const Locale('pt', 'BR'));

  test('sky flats: the telescope moves to the place in the settings, in both languages', () {
    const place = TestSafetyPolicies(
      skyFlatTargetAzimuth: 315,
      skyFlatTargetAltitude: 60.7,
    );
    // Whole degrees, cut as the rig cuts them.
    expect(
      skyFlatsMove(en, place),
      'The telescope moves then: it points 60° up, toward the northwest. If the mount is parked, unpark it first.',
    );
    expect(
      skyFlatsMove(pt, place),
      'O telescópio se move nessa hora: aponta a 60° de altura, para o noroeste. Se a montagem estiver estacionada, desestacione-a antes.',
    );
  });

  test('sky flats: settings not read from the rig say the move without a guessed place', () {
    expect(
      skyFlatsMove(en, null),
      'The telescope moves then. If the mount is parked, unpark it first.',
    );
  });
}
