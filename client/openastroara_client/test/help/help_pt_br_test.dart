// The help behind the info buttons in Brazilian Portuguese (#1751): every text
// is there, and what it quotes from a button or a page is the word on it.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/widgets.dart' show Locale;
import 'package:flutter_test/flutter_test.dart';
import 'package:openastroara/help/help_words.dart';
import 'package:openastroara/help/registry.dart';
import 'package:openastroara/l10n/help_pt_br.dart';
import 'package:openastroara/l10n/l10n.dart';
import 'package:openastroara/settings/registry.dart';
import 'package:openastroara/state/settings/settings_nav.dart';
import 'package:openastroara/state/settings/settings_search.dart';

/// Still English: how many entries start with each of these. A number only goes
/// down. Translate the entries, lower the number, and drop the line at 0.
const _stillEnglish = {
  'safety.policies.': 22,
  'session.storage.': 13,
  'session.filenames.': 12,
  'session.calibration.': 12,
  'session.notifications.': 4,
  'img.platesolve.': 10,
  'imaging.defaults.': 8,
  'img.unguided.': 8,
  'eq.flat.': 6,
  'eq.weather.': 4,
  'eq.dome.': 4,
  'eq.safety.': 3,
  'eq.camera.': 3,
  'eq.mount.': 2,
  'eq.rotator.': 3,
  'eq.switch.': 2,
  'app.night_mode': 1,
};

final _pt = lookupAppLocalizations(const Locale('pt', 'BR'));

Map<String, String> _messages(String file) => {
  for (final e in (jsonDecode(
    File('lib/l10n/$file').readAsStringSync(),
  ) as Map<String, dynamic>).entries)
    if (!e.key.startsWith('@')) e.key: e.value as String,
};

/// A name as a text writes it: without "…", a range or a unit.
String _bare(String s) => s
    .replaceFirst(RegExp(r' \(.*$'), '')
    .replaceFirst(RegExp(r'[….:]+$'), '')
    .trim();

/// [name], a word of three letters or more, is in [text] by itself.
bool _hasName(String text, String name) {
  final letter = RegExp(r'\p{L}', unicode: true);
  if (letter.allMatches(name).length < 3) return false;
  for (final m in name.allMatches(text)) {
    final before = m.start > 0 && letter.hasMatch(text[m.start - 1]);
    final after = m.end < text.length && letter.hasMatch(text[m.end]);
    if (!before && !after) return true;
  }
  return false;
}

/// What a text marks as a name: **bold**, *slanted* or in quotes.
Set<String> _quotes(String body) => {
  for (final mark in [
    RegExp(r'\*\*"?(.+?)"?\*\*'),
    RegExp(r'(?<![*\w])\*([^* \n][^*\n]*?)\*(?![*\w])'),
    RegExp(r'"([^"\n]+)"'),
  ])
    for (final m in mark.allMatches(body)) _bare(m[1]!),
};

void main() {
  final en = _messages('app_en.arb');
  final ptWords = _messages('app_pt_BR.arb');

  /// The Portuguese words for an English one; the catalogue may have several.
  final byEnglish = <String, Set<String>>{};
  en.forEach((key, value) {
    byEnglish.putIfAbsent(_bare(value), () => {}).add(_bare(ptWords[key]!));
  });

  test(
    'every help text has Brazilian Portuguese words, but for the short list',
    () {
      final missing = [
        for (final key in helpRegistry.keys)
          if (!helpPtBr.containsKey(key)) key,
      ];
      final counted = {
        for (final prefix in _stillEnglish.keys)
          prefix: missing.where((k) => k.startsWith(prefix)).length,
      };
      expect(
        missing.where((k) => !_stillEnglish.keys.any(k.startsWith)),
        isEmpty,
        reason: 'write these in lib/l10n/help_pt_br.dart',
      );
      expect(
        counted,
        _stillEnglish,
        reason: 'translated some? lower the number',
      );
    },
  );

  test(
    'every Portuguese help text belongs to an entry and is not the English one',
    () {
      expect(helpPtBr.keys.where((k) => !helpRegistry.containsKey(k)), isEmpty);
      helpPtBr.forEach((key, words) {
        final help = helpRegistry[key]!;
        expect(words.body, isNot(help.body), reason: key);
        expect(words.title.trim(), isNotEmpty, reason: key);
        expect(words.driverNotes.keys, help.driverNotes.keys, reason: key);
        for (final note in words.driverNotes.entries) {
          expect(note.value, isNot(help.driverNotes[note.key]), reason: key);
        }
      });
    },
  );

  test('a help text keeps the numbers, the commands and the paragraphs of the English one', () {
    // 1.5, 1,5 and "3x" are one number; the order may differ.
    List<String> numbers(String s) => [
      for (final m in RegExp(r'\d+(?:[.,]\d+)*').allMatches(s))
        m[0]!.replaceAll(',', '.'),
    ]..sort();
    final wrong = <String>[];
    helpPtBr.forEach((key, words) {
      final body = helpRegistry[key]!.body;
      if ('${numbers(body)}' != '${numbers(words.body)}') {
        wrong.add('$key numbers\n  ${numbers(body)}\n  ${numbers(words.body)}');
      }
      for (final mark in ['\n\n', '\n* ', '\n    ']) {
        if (mark.allMatches(body).length !=
            mark.allMatches(words.body).length) {
          wrong.add('$key ${jsonEncode(mark)}');
        }
      }
      for (final code in RegExp(r'`[^`]+`|\n {4}.+').allMatches(body)) {
        // A name inside the program: no page shows it.
        if (code[0] == '`settle_time`') continue;
        if (!words.body.contains(code[0]!)) wrong.add('$key ${code[0]}');
      }
    });
    expect(wrong, isEmpty, reason: wrong.join('\n'));
  });

  test('a button or page that a help text names has the word it shows in Portuguese', () {
    final code = StringBuffer();
    for (final dir in ['lib/screens', 'lib/widgets']) {
      for (final f in Directory(
        dir,
      ).listSync(recursive: true).whereType<File>()) {
        if (f.path.endsWith('.dart')) code.write(f.readAsStringSync());
      }
    }
    final labels = {for (final s in settingsRegistry) _bare(s.label)};
    final wrong = <String>[];
    var checked = 0;
    helpPtBr.forEach((key, words) {
      final help = helpRegistry[key]!;
      for (final quote in _quotes(help.body)) {
        if (_notAName.contains(quote)) continue;
        final translated = byEnglish[quote];
        final fixed =
            "'$quote'".allMatches('$code').isNotEmpty || labels.contains(quote);
        if (translated == null && !fixed) continue;
        checked++;
        final right = {...?translated, if (fixed) quote};
        if (!right.any(words.body.contains)) {
          wrong.add('$key: "$quote" is ${right.join(' or ')} on the screen');
        }
      }
    });
    _named.forEach((key, names) {
      for (final name in names) {
        checked++;
        // A note under the readout: the help quotes its first sentence.
        final shown = _bare(ptWords[name]!.split('. ').first);
        expect(en, contains(name));
        if (!helpPtBr[key]!.body.contains(shown)) {
          wrong.add('$key: ${en[name]} is $shown on the screen');
        }
      }
    });
    expect(wrong, isEmpty, reason: wrong.join('\n'));
    expect(checked, greaterThan(80), reason: 'the quotes are found at all');
  });

  test('a name that a Portuguese help text keeps in English is the word on its page', () {
    final wrong = <String>[];
    _englishOnItsPage.forEach((path, names) {
      final page = File(path)
          .readAsLinesSync()
          .where((line) => !line.trimLeft().startsWith('//'))
          .join('\n');
      for (final name in names) {
        if (!page.contains("'$name'") && !page.contains('>$name<')) {
          wrong.add('"$name" is not a word of $path any more');
        }
        if (!helpPtBr.values.any((help) => help.body.contains(name))) {
          wrong.add('no help text says "$name" any more');
        }
      }
    });

    // No other English name: one that is marked in a Portuguese text and that
    // the English help or a page has too.
    final listed = {
      for (final names in _englishOnItsPage.values) ...names,
      ..._englishElsewhere,
    };
    final english = [
      for (final help in helpRegistry.values) '${help.title}\n${help.body}',
      for (final dir in ['lib/screens', 'lib/widgets'])
        for (final f in Directory(
          dir,
        ).listSync(recursive: true).whereType<File>())
          if (f.path.endsWith('.dart')) f.readAsStringSync(),
    ].join('\n');
    final shownInPortuguese = ptWords.values.map(_bare).toSet();
    wrong.addAll([
      for (final MapEntry(:key, value: help) in helpPtBr.entries)
        for (final mark in _quotes(help.body))
          if (!shownInPortuguese.contains(mark) &&
              !listed.any((name) => _bare(name) == mark) &&
              _hasName(english, mark))
            '$key: add "$mark" to _englishOnItsPage',
    ]);
    expect(wrong, isEmpty, reason: wrong.join('\n'));
  });

  test('the page of a help text shows the Portuguese names that the text gives', () {
    // Each entry's text with its `w.message` names, as written in the source.
    final entries = File('lib/l10n/help_pt_br.dart').readAsStringSync().split(
      RegExp(r"\n  (?='[\w.]+': (?:const )?HelpWords\()"),
    );
    final sources = {
      for (final dir in ['lib/screens', 'lib/widgets', 'lib/state'])
        for (final f in Directory(
          dir,
        ).listSync(recursive: true).whereType<File>())
          if (f.path.endsWith('.dart'))
            f.path.replaceAll(r'\', '/'): f.readAsStringSync().replaceAll(
              RegExp(r'^\s*//.*$', multiLine: true),
              '',
            ),
    };
    final wrong = <String>[];
    var checked = 0;
    for (final entry in entries.skip(1)) {
      final key = entry.substring(1, entry.indexOf("'", 1));
      final names = {
        for (final m in RegExp(
          r'\bw\.(\w+)',
        ).allMatches(entry.substring(entry.indexOf('body:'))))
          m[1]!,
      }.where(
        // The name of the look itself, which no button has, and of the Planning
        // tab, whose page has the English word too, as the tab's id.
        (name) =>
            en[name] != ptWords[name] &&
            name != 'shellSimpleMode' &&
            name != 'appShellTabPlanning',
      );
      // The files with its info button, and those listed below.
      final pages = {
        for (final f in sources.entries)
          if (f.value.contains("'$key'")) f.key,
        ...?_otherPages[key],
      };
      for (final name in names) {
        checked++;
        if (!pages.any(
          (p) => RegExp('\\.$name\\b').hasMatch(sources[p] ?? ''),
        )) {
          wrong.add('$key: which page shows $name? Add it to _otherPages');
        }
        // '{target} is in' in the catalogue is '$target is in' in a page.
        final literal = RegExp(
          '[\'"](?:${{en[name]!, _bare(en[name]!)}.map((s) => s.split(RegExp(r'\{\w+\}')).map(RegExp.escape).join(r'\$(?:\w+|\{[^}]*\})')).join('|')})[….:]*[\'"]',
        );
        for (final p in pages) {
          if (literal.hasMatch(sources[p] ?? '')) {
            wrong.add('$key says "${ptWords[name]}", $p has "${en[name]}"');
          }
        }
      }
    }
    expect(wrong, isEmpty, reason: wrong.join('\n'));
    expect(checked, greaterThan(60), reason: 'the names are found at all');
  });

  test('a way through Settings that a help text gives is on the screen', () {
    final pages = [
      for (final group in settingsTree)
        for (final panel in group.panels)
          _bare('${group.label} → ${panel.name(_pt)}'),
    ];
    const arrow = ' → ';
    final wrong = <String>[];
    helpPtBr.forEach((key, words) {
      final body = words.body;
      for (final at in arrow.allMatches(body).map((m) => m.start)) {
        final before = body.substring(0, at);
        if (_noWay.any(before.endsWith)) continue;
        // The way starts at the group: the button that opens Settings has
        // another name in Simple than in Standard.
        final right = pages.any((page) {
          final start = at - page.indexOf(arrow);
          return start >= 0 &&
              body.startsWith(page, start) &&
              !body.substring(0, start).endsWith(arrow);
        });
        if (!right) wrong.add('$key: ${before.split('\n').last}');
      }
    });
    expect(wrong, isEmpty);
  });

  test('a help text calls the gear what the pages call it', () {
    final wrong = {
      for (final e in helpPtBr.entries)
        for (final m
            in RegExp(
              r'\b(rotacionador\w*|autoguia\w*|autoguider|guider|guiador|câmera guia|câmera de guia|equipamento de guia)\b',
              caseSensitive: false,
            ).allMatches(
              '${e.value.title} ${e.value.body}'.replaceAll(
                RegExp('OpenAstro Guider|"Apply to guider"'),
                '',
              ),
            ))
          '${e.key}: ${m[0]}',
    };
    expect(wrong, isEmpty);
  });

  test('a person finds the help by its Portuguese or its English name', () {
    final index = buildSearchIndex(l10n: _pt);
    for (final query in [
      'folga',
      'Alinhamento polar',
      'AlpacaBridge not detected',
    ]) {
      expect(
        searchSettings(index, query).where((e) => e.helpKey != null),
        isNotEmpty,
        reason: query,
      );
    }
    final hit = searchSettings(index, 'AlpacaBridge not detected').first;
    expect(hit.label, 'AlpacaBridge não detectado?');
    expect(hit.groupLabel, 'Ajuda');
  });

  test('the tooltip of an info button ends where its first sentence ends', () {
    expect(
      helpRegistry['img.electronics.sensor_name']!.firstSentence,
      'The sensor model inside your camera (e.g. IMX571, IMX533).',
    );
    for (final l10n in [_pt, lookupAppLocalizations(const Locale('en'))]) {
      for (final help in helpRegistry.values) {
        final first = help.inLanguage(l10n).firstSentence;
        expect(
          '('.allMatches(first).length,
          ')'.allMatches(first).length,
          reason: '${help.key}: $first',
        );
      }
    }
  });

  test('Portuguese from Portugal and English read the English help', () {
    final help = helpRegistry['eq.guider.host']!;
    for (final locale in const [Locale('en'), Locale('pt', 'PT')]) {
      expect(
        help.inLanguage(lookupAppLocalizations(locale)).body,
        help.body,
        reason: '$locale',
      );
    }
    expect(help.inLanguage(_pt).title, 'Host do guia');
  });
}

/// Marked in the English text, but not the name of a button or a page.
/// "Polar align turn direction" is what the search of Settings calls the page's
/// "Turn direction".
const _notAName = {
  'tonight', 'night', 'guider', 'side', 'noisy', 'exposure', //
  'Polar align turn direction',
};

/// What stands before an arrow that is not a way through Settings: a filter's
/// band, a focal ratio, the shape of a curve.
const _noWay = ['"Ha 7 nm"', 'f/4', 'f/8', 'Curva achatada', 'estreito e agudo'];

/// The names that a Portuguese text keeps in English because their page does,
/// by the file that shows them. When a page gets its Portuguese word, write that
/// word in the help (`${w.its_message}`) and drop the name here.
const _englishOnItsPage = <String, List<String>>{
  'lib/screens/settings/panels/equipment_guider_panel.dart': [
    'Discover Alpaca', 'Alpaca host', 'Alpaca port', 'Apply to guider', //
    'Automatic', 'Auto', 'North', 'South', 'Off',
  ],
  'lib/screens/settings/panels/safety_site_panel.dart': [
    'Add vertex', 'Civil (−6°)', 'Nautical (−12°)', 'Astronomical (−18°)', //
  ],
  'lib/screens/settings/panels/imaging_autofocus_panel.dart': [
    'Automatic step size',
    'Refractor',
    'Newtonian',
    'Other / unknown',
  ],
  'lib/screens/settings/panels/session_notifications_panel.dart': [
    'Critical diagnostic', 'Safety event', 'Sequence paused', //
  ],
  'lib/screens/settings/panels/safety_policies_panel.dart': [
    'Pause + retry', 'Skip target', 'Abort sequence', 'Retry timeout (s)', //
  ],
  'lib/screens/settings/panels/imaging_defaults_panel.dart': [
    'Recalibrate from recent frames',
  ],
  'lib/screens/tabs/setup_tab.dart': ['Smart Focus'],
  'lib/widgets/settings/time_sync_section.dart': ['no fix yet'],
  'lib/models/sequence/instruction_catalog.dart': ['Center and Rotate', 'Unpark Scope'],
  'assets/stellarium/index.html': ['Framing'],
};

/// English in both texts, but no page of this app writes it: what the guider or
/// the rig names, the data sheet of a camera, and words of the trade.
const _englishElsewhere = {
  'On-camera', 'Alpaca Camera', 'None', 'Filter N', 'North / South', //
  'SCT / Maksutov / RC', 'gain', 'localhost', 'binning',
};

/// The files that show what a help text names, beside the ones with its button.
const _otherPages = <String, List<String>>{
  'diagnostics.mode': [
    'lib/screens/settings/panels/diagnostics_mode_panel.dart',
  ],
  'eq.auto_connect_on_boot': [
    'lib/screens/settings/panels/equipment_filter_wheel_panel.dart',
    'lib/screens/settings/panels/equipment_dome_panel.dart',
    'lib/screens/settings/panels/equipment_safety_monitor_panel.dart',
    'lib/screens/settings/panels/equipment_weather_panel.dart',
  ],
  'profile.rig.rotator_limits': [
    'lib/screens/settings/panels/equipment_rotator_panel.dart',
  ],
  'timesync.client_gps.enabled': [
    'lib/screens/settings/panels/safety_site_panel.dart',
  ],
  'safety.site.permanent_pier': [
    'lib/state/simple_preflight_state.dart',
  ],
  'safety.site.sqm_mag_per_arcsec2': [
    'lib/widgets/sky_atlas/stellarium_view.dart',
    'lib/widgets/sky_atlas/tonight_sky_panel.dart',
  ],
  'safety.site.soft_warning_altitude_deg': [
    'lib/widgets/sky_atlas/stellarium_view.dart',
    'lib/widgets/sky_atlas/tonight_sky_panel.dart',
  ],
  'eq.filterwheel.manual_filters': [
    'lib/widgets/equipment/manual_filter_wheel_body.dart',
    'lib/widgets/rig_prompts_listener.dart',
    'lib/screens/simple/simple_rig_prompts.dart',
  ],
  'eq.guider.dec_guide_mode': [
    'lib/widgets/guider/guiding_step_card.dart',
  ],
  'setup.focusing.bahtinov': [
    'lib/screens/simple/simple_focus_panel.dart',
  ],
  'setup.focusing.guide': [
    'lib/screens/simple/simple_focus_panel.dart',
  ],
  'img.autofocus.step_size_auto': [
    'lib/screens/settings/settings_shell.dart',
    'lib/widgets/focus/focus_section.dart',
  ],
  'setup.polar_align.flow': [
    'lib/widgets/imaging/polar_flow.dart',
    'lib/widgets/imaging/polar_align_readout.dart',
    'lib/screens/simple/simple_polar_panel.dart',
    'lib/screens/settings/panels/imaging_polar_panel.dart',
  ],
  'img.polar.target_tolerance_arcmin': [
    'lib/widgets/imaging/polar_align_panel.dart',
    'lib/screens/simple/simple_polar_panel.dart',
  ],
  'img.polar.turn_spread_deg': [
    'lib/widgets/imaging/polar_align_panel.dart',
    'lib/screens/simple/simple_polar_panel.dart',
  ],
  'img.polar.camera': [
    'lib/widgets/imaging/polar_align_panel.dart',
    'lib/screens/simple/simple_polar_panel.dart',
  ],
  'img.polar.frames_per_point': [
    'lib/widgets/imaging/polar_align_panel.dart',
    'lib/screens/simple/simple_polar_panel.dart',
  ],
  'session.rotate_by_hand': [
    'lib/state/rotation/rotation_assist_state.dart',
    'lib/widgets/sky_atlas/stellarium_view.dart',
    'lib/screens/simple/simple_plan_panel.dart',
  ],
  'plan.optimal_sub_calculator': [
    'lib/widgets/sky_atlas/stellarium_view.dart',
    'lib/widgets/sky_atlas/tonight_sky_panel.dart',
  ],
  'img.defaults.sky_model_calibration': [
    'lib/widgets/sky_atlas/stellarium_view.dart',
    'lib/widgets/sky_atlas/tonight_sky_panel.dart',
  ],
  'img.defaults.noise_tolerance_pct': [
    'lib/widgets/sky_atlas/stellarium_view.dart',
    'lib/widgets/sky_atlas/tonight_sky_panel.dart',
  ],
  'setup.presleep': [
    'lib/widgets/preflight/pre_sleep_check.dart',
    'lib/widgets/preflight_checklist_listener.dart',
  ],
};

/// Names that the English text does not mark, by catalogue message.
const _named = <String, List<String>>{
  'setup.polar_align.flow': [
    'polarHome',
    'polarStart',
    'polarStepAdjust',
    'polarDone',
    'polarMeasureAgain', //
    'polarAdjustAgain',
    'polarStop',
    'polarAzimuth',
    'polarHintLower',
    'polarHintRaise', //
    'polarHintMoveEast',
    'polarHintMoveWest',
    'paKnobSpread',
    'polarKnobEastDirection', //
    'polarKnobFramesPerPoint',
  ],
  'img.polar.target_tolerance_arcmin': ['polarDone'],
  'img.polar.turn_spread_deg': ['polarDone'],
  'img.polar.frames_per_point': ['polarDone'],
  'img.polar.camera': [
    'polarDone',
    'polarKnobCameraGuide',
    'polarKnobCameraMain',
  ],
  'img.polar.east_direction': [
    'polarKnobEastDirectionAuto',
    'polarKnobEastDirectionEast',
    'polarKnobEastDirectionWest', //
  ],
  'setup.focusing.main': ['planCancel', 'focusHfrAtFocus'],
  'eq.guider.dec_guide_mode': ['gsCardTitle'],
  'setup.focusing.bahtinov': [
    'gsStart', 'bahtinovWholeFrame', 'bahtinovKeepGoing', 'bahtinovGoBack', //
    'bahtinovInFocus', 'bahtinovFinish', 'bahtinovExposure',
    'bahtinovPassedDetail',
  ],
  'setup.focusing.guide': [
    'guideFocusStart',
    'bahtinovInFocus',
    'focusAlreadyInFocus',
    'bahtinovExposure', //
  ],
  'session.rotate_by_hand': [
    'planRotateCamera',
    'rotateExposure',
    'rotateSingle',
    'rotateLoop', //
    'rotateTakeFrame',
    'rotateHintKeep',
    'rotateHintBack',
    'rotateHintOnTarget',
    'rotateDone', //
    'rotateHintApproved', 'rotateHintNotQuite',
  ],
  'setup.presleep': [
    'preSleepBed',
    'preSleepBedAnyway',
    'preSleepAdjust',
    'preSleepRefresh',
    'shellSimpleMode',
    'shellBedtimeAnswer',
  ],
  'profile.rig.rotator_limits': ['rotatorReverseDirection'],
  'timesync.client_gps.enabled': ['wizardBasicsFillGps'],
  'safety.site.permanent_pier': ['shellModePreflight', 'shellSimpleMode'],
  'eq.filterwheel.manual_filters': ['filterSwapCancel'],
  'safety.site.sqm_mag_per_arcsec2': ['tonightSkyTitle'],
  'safety.site.soft_warning_altitude_deg': ['tonightSkyTitle'],
  'plan.optimal_sub_calculator': ['tonightSkyTitle'],
  'img.defaults.sky_model_calibration': ['tonightSkyTitle'],
  'img.defaults.noise_tolerance_pct': ['tonightSkyTitle'],
  'img.autofocus.step_size_auto': ['settingsAdvancedToggle', 'stepDetails'],
};
