import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:openastroara/features/feature_list.dart';
import 'package:openastroara/state/settings/settings_nav.dart';

/// A page is a widget whose class name says so, whatever stands around it.
final _page = RegExp(
  r'^(?:(?:abstract|base|final|interface|mixin|sealed)\s+)*class\s+'
  r'(\w*(?:Screen|Tab|Panel|Pane|Window|Dialog|Sheet|Modal|Wizard|Shell|Page'
  r'|Popover|Palette|Chooser|Center|View|Form))'
  r'(?:<[^{]*?>)?\s+extends\s+\w*Widget\b',
  multiLine: true,
);

Set<String> pagesIn(String source) => {
  for (final match in _page.allMatches(source)) match[1]!,
};

/// Every page of the app belongs to a feature in `feature_list.dart`, so a new
/// one cannot arrive without its way in for both looks (ADR 0027).
void main() {
  final covered = {for (final f in features) ...f.covers};

  final pages = {
    for (final file
        in Directory('lib')
            .listSync(recursive: true)
            .whereType<File>()
            .where((f) => f.path.endsWith('.dart')))
      for (final name in pagesIn(file.readAsStringSync())) name: file.path,
  };

  test('the TestHarness finds every kind of page class', () {
    expect(
      pagesIn('''
class StatsTab extends StatelessWidget {}
final class StatsDialog extends ConsumerWidget {}
abstract base class _Sheet<T extends Object> extends ConsumerStatefulWidget {}
class ChartView<T>
    extends StatelessWidget {}
class DriverForm extends StatefulWidget {}
class StatsRow extends StatelessWidget {}
class StatsView extends Notifier<int> {}
'''),
      {'StatsTab', 'StatsDialog', '_Sheet', 'ChartView', 'DriverForm'},
    );
  });

  test('every screen, tab, panel, window and dialog belongs to a feature', () {
    final unlisted = {
      for (final MapEntry(:key, :value) in pages.entries)
        if (!covered.contains(key) && !pageHolders.contains(key))
          '$key ($value)',
    };
    expect(
      unlisted,
      isEmpty,
      reason:
          'These belong to no feature. Each must open in both looks, Simple '
          '(on a phone too) and Full. Then, in lib/features/feature_list.dart, '
          'add it to the "covers" of the feature it is part of, or add the new '
          'feature with its way in for Simple and for Full. Putting a page '
          'that only one look has under an old feature hides a gap.',
    );
  });

  test('every settings page belongs to a feature', () {
    final ids = {
      for (final group in settingsTree)
        for (final p in group.panels) p.id,
    };
    expect(
      ids.difference(covered),
      isEmpty,
      reason:
          'These settings pages belong to no feature. Each must open in both '
          'looks. Then, in lib/features/feature_list.dart, add it to the '
          '"covers" of the feature it is part of, or add the new feature with '
          'its way in for both looks.',
    );
  });

  test('the list names nothing that is gone', () {
    final known = {
      ...pages.keys,
      for (final group in settingsTree)
        for (final p in group.panels) p.id,
    };
    expect(
      {...covered, ...pageHolders}.difference(known),
      isEmpty,
      reason:
          'lib/features/feature_list.dart names these, but the app no longer '
          'has them. Take them out, or correct the name.',
    );
  });

  test('each feature is listed once', () {
    final seen = <String>{};
    expect(
      [
        for (final f in features)
          if (!seen.add(f.name)) f.name,
      ],
      isEmpty,
      reason:
          'These names are in lib/features/feature_list.dart twice. Keep one '
          'entry per feature.',
    );
  });
}
