import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// A number that a person types is read by `readNumber`, `readWhole` or
/// `readNumbers` (lib/util/typed_number.dart), and its field takes the
/// characters of `NumberInput` there: a decimal comma counts in all of them.
/// These files read text that a machine wrote; there the point is the rule.
const _machineText = {
  'lib/models/guider_advanced_settings.dart',
  'lib/models/guider_status.dart',
  'lib/models/sequence/loop_summary.dart',
  'lib/screens/stats/guide_stats_screen.dart',
  'lib/services/bundled_catalogs.dart',
  'lib/services/library_api.dart',
  'lib/state/simple_plan_frame_state.dart',
  'lib/state/wizard/profile_edit.dart',
  'lib/util/nmea_parser.dart',
  'lib/util/phd2_guide_log.dart',
  'lib/util/tonight_sky_local.dart',
  'lib/widgets/equipment/switch_port_layout.dart',
};

final _ownReading = RegExp(
  r'\b(?:double|num)\.(?:tryParse|parse)\b'
  r'|\bFilteringTextInputFormatter\b'
  r'|\bextends TextInputFormatter\b',
);

/// The lines of [source] that read a typed number in their own way.
List<int> ownReadings(String source) => [
  for (final (i, line) in source.split('\n').indexed)
    if (_ownReading.hasMatch(line.split('//').first)) i + 1,
];

void main() {
  final found = {
    for (final f in Directory('lib').listSync(recursive: true).whereType<File>())
      if (f.path.endsWith('.dart'))
        f.path.replaceAll(r'\', '/'): ownReadings(f.readAsStringSync()),
  }..removeWhere((_, lines) => lines.isEmpty);

  test('every typed number goes through the one reader', () {
    expect(
      [
        for (final MapEntry(key: path, value: lines) in found.entries)
          if (path != 'lib/util/typed_number.dart' &&
              !_machineText.contains(path))
            '$path:${lines.join(', ')}',
      ],
      isEmpty,
      reason:
          'A field that parses by itself turns 3,76 into 376 or into nothing. '
          'Read what a person typed with context.l10n.readNumber (readWhole '
          'for whole numbers, readNumbers for a list) and give the field the '
          'inputFormatters of NumberInput, both in lib/util/typed_number.dart. '
          'Only a file that reads what a machine wrote belongs in the list in '
          'this test.',
    );
  });

  test('the list of machine text names no file that is clean or gone', () {
    expect(_machineText.difference(found.keys.toSet()), isEmpty);
  });

  test('the TestHarness finds every own way to read a number', () {
    expect(
      ownReadings('''
final a = double.tryParse(s);
final b = parse(s, num.tryParse);
final c = double.parse(s);
final d = [FilteringTextInputFormatter.digitsOnly];
class Mine extends TextInputFormatter {}
final e = l10n.readNumber(s); // not double.tryParse
final f = int.tryParse(s);
'''),
      [1, 2, 3, 4, 5],
    );
  });
}
