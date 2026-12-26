import 'dart:ui' show Locale;

import 'package:flutter_test/flutter_test.dart';
import 'package:openastroara/l10n/app_localizations.dart';
import 'package:openastroara/state/planning/suggested_sub.dart';
import 'package:openastroara/state/settings/filter_set_state.dart';
import 'package:openastroara/widgets/sequencer/sub_length_notes.dart';

import '../../support/settings_values.dart';
import '../../support/sub_length_rig.dart';

/// The lines a plan says about its subs (#1532).
void main() {
  final en = lookupAppLocalizations(const Locale('en'));
  const lrgbHa = FilterSetSettings(
    filters: [
      PlanningFilter(name: 'L', kind: FilterKind.l, bandwidthNm: 100),
      PlanningFilter(name: 'R', kind: FilterKind.r, bandwidthNm: 60),
      PlanningFilter(name: 'Ha', kind: FilterKind.ha, bandwidthNm: 7),
    ],
  );
  List<String> notes(
    SuggestedSubInputs inputs,
    Map<String, double?> rows, {
    AppLocalizations? l10n,
  }) => [
    for (final note in subLengthNotes(l10n ?? en, [
      for (final MapEntry(key: name, value: seconds) in rows.entries)
        (
          filterName: name,
          seconds: seconds ?? inputs.of(filterName: name).seconds,
          suggested: inputs.of(filterName: name),
        ),
    ]))
      note.text,
  ];

  test('filters at the same limit share a line; a length that is fine has none', () {
    final inputs = subInputs(filterSet: lrgbHa);
    expect(notes(inputs, {'L': null, 'R': null, 'Ha': null}), [
      "L, R: 30 s is Ara's shortest sub, and your sky needs less.",
    ]);
    expect(notes(inputs, {'Ha': null}), isEmpty);
    expect(notes(inputs, {'L': 60}), isEmpty, reason: 'not the limit any more');
  });

  test('the longest limit, and a sky that saturates sooner', () {
    expect(
      notes(subInputs(site: const TestSiteSettings(bortleClass: 1)), {'Ha': null}),
      ["Ha: 10 min is Ara's longest sub, and a longer one would have less noise."],
    );
    expect(
      notes(
        subInputs(
          electronics: const TestCameraElectronics(
            readNoiseE: 1.5,
            fullWellE: 50,
            quantumEfficiencyPeak: 0.8,
          ),
        ),
        {'L': null},
      ),
      ['L: 15 s, because longer subs overexpose under your bright sky.'],
    );
  });

  test('the default exposure in place of a recommendation says why', () {
    expect(notes(subInputs(optics: const TestOpticsSettings()), {'': null}), [
      '5 s is your default exposure. Set your telescope and camera in '
          'Settings to get a recommended length.',
    ]);
    for (final inputs in [subInputs(site: null), subInputs(optics: null)]) {
      expect(notes(inputs, {'': null}), [
        '5 s is your default exposure: the settings are not loaded from the rig.',
      ]);
    }
    expect(notes(subInputs(), {'Clear': null, 'UV': null, 'Ha': null}), [
      'Clear, UV: 5 s is your default exposure: these filters are not in your '
          'filter set.',
    ]);
    expect(
      notes(subInputs(optics: const TestOpticsSettings()), {'L': 60}),
      isEmpty,
      reason: "the user's own length",
    );
  });

  test('no default exposure is named while the rig has not said what it is', () {
    final nothing = subInputs(optics: null, imaging: null);
    expect(nothing.of(filterName: 'L').seconds, 60, reason: 'precondition');
    expect(notes(nothing, {'L': 60}), isEmpty);
  });

  test('a length outside the useful range is one line for each length', () {
    final rows = {'L': 5.0, 'R': 5.0, 'Ha': 60.0};
    expect(notes(subInputs(filterSet: lrgbHa), rows), [
      'L, R: 5 s is short for this sky and adds noise.',
      'Ha: 1 min is short for this sky and adds noise.',
    ]);
    expect(notes(subInputs(), {'L': 36000}), [
      'L: 600 min is long for this sky and can overexpose.',
    ]);
  });

  test('a typical camera is said in one line, with what gives better lengths', () {
    String? camera(SuggestedSubInputs inputs, {AppLocalizations? l10n}) =>
        typicalCameraNote(l10n ?? en, [
          for (final name in ['L', 'R', 'Ha'])
            (
              filterName: name,
              seconds: 5,
              suggested: inputs.of(filterName: name),
            ),
        ])?.text;
    final unset = subInputs(
      filterSet: lrgbHa,
      electronics: const TestCameraElectronics(fullWellE: 50000),
    );
    expect(
      camera(unset),
      "Suggested lengths are for a typical camera. Set your camera's read "
      'noise in Settings for better ones.',
    );
    expect(
      camera(unset, l10n: lookupAppLocalizations(const Locale('pt', 'BR'))),
      startsWith('As durações sugeridas são para uma câmera típica.'),
    );
    expect(camera(subInputs(filterSet: lrgbHa)), isNull);
    expect(
      camera(subInputs(optics: const TestOpticsSettings())),
      isNull,
      reason: 'no length is suggested',
    );
  });

  test('each line has a few words for where there is no room, with the reason', () {
    String? short(SuggestedSubInputs inputs, String name, [double? seconds]) {
      final sub = inputs.of(filterName: name);
      return subLengthNotes(en, [
        (filterName: name, seconds: seconds ?? sub.seconds, suggested: sub),
      ]).firstOrNull?.short;
    }

    expect(short(subInputs(), 'Ha', 5), 'Subs too short');
    expect(short(subInputs(), 'L', 36000), 'Subs too long');
    expect(short(subInputs(), 'L'), 'Sub length limited');
    expect(short(subInputs(), 'Ha'), isNull);
    expect(
      short(subInputs(optics: const TestOpticsSettings()), 'L'),
      'Default exposure: optics not set',
    );
    expect(
      short(subInputs(site: null), 'L'),
      'Default exposure: settings not loaded',
    );
    expect(short(subInputs(), 'Clear'), 'Default exposure: unknown filter');
  });

  test('the lines are in Brazilian Portuguese too', () {
    final pt = lookupAppLocalizations(const Locale('pt', 'BR'));
    expect(notes(subInputs(), {'Clear': null}, l10n: pt), [
      'Clear: 5 s é a sua exposição padrão: este filtro não está no seu '
          'conjunto de filtros.',
    ]);
  });
}
