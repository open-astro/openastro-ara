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
  'safety.policies.': 24,
  'session.storage.': 13,
  'session.filenames.': 13,
  'session.calibration.': 12,
  'session.notifications.': 10,
  'img.platesolve.': 10,
  'imaging.defaults.': 8,
  'img.unguided.': 8,
  'eq.flat.': 6,
  'eq.weather.': 4,
  'eq.dome.': 4,
  'eq.safety.': 3,
  'eq.camera.': 3,
  'eq.mount.': 3,
  'eq.rotator.': 3,
  'eq.switch.': 2,
  'diagnostics.mode': 1,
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
        final shown = _bare(ptWords[name]!);
        expect(en, contains(name));
        if (!helpPtBr[key]!.body.contains(shown)) {
          wrong.add('$key: ${en[name]} is $shown on the screen');
        }
      }
    });
    expect(wrong, isEmpty, reason: wrong.join('\n'));
    expect(checked, greaterThan(80), reason: 'the quotes are found at all');
  });

  test('a way through Settings that a help text gives is on the screen', () {
    final pages = [
      for (final group in settingsTree)
        for (final panel in group.panels)
          _bare('${group.label} → ${panel.name(_pt)}'),
    ];
    final wrong = <String>[];
    helpPtBr.forEach((key, words) {
      for (final m in RegExp(
        r'(\p{L}+) → ([^,.;)\n]+)',
        unicode: true,
      ).allMatches(words.body)) {
        final way = m[2]!;
        if (m[1] == 'achatada' || !way.contains('→')) continue;
        if (m[1] != _pt.appShellTabSettings || !pages.any(way.startsWith)) {
          wrong.add('$key: ${m[0]}');
        }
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
                'OpenAstro Guider',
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
  'setup.focusing.bahtinov': [
    'gsStart', 'bahtinovWholeFrame', 'bahtinovKeepGoing', 'bahtinovGoBack', //
    'bahtinovInFocus', 'bahtinovFinish', 'bahtinovExposure',
  ],
  'setup.focusing.guide': [
    'guideFocusStart',
    'focusCardInFocus',
    'focusAlreadyInFocus',
    'bahtinovExposure', //
  ],
  'session.rotate_by_hand': [
    'planRotateCamera',
    'planFramingRow',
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
  'setup.presleep': ['preSleepBed', 'preSleepAdjust', 'preSleepRefresh'],
  'profile.rig.rotator_limits': ['deviceReverse'],
  'timesync.client_gps.enabled': ['wizardBasicsFillGps'],
  'safety.site.permanent_pier': ['shellModePreflight', 'shellSimpleMode'],
  'safety.site.max_sequence_runtime_min': ['deviceStop'],
  'eq.filterwheel.manual_filters': ['filterSwapCancel'],
  'img.autofocus.step_size_auto': ['settingsAdvancedToggle', 'stepDetails'],
};
