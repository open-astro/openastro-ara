import 'package:flutter/widgets.dart' show Locale;
import 'package:flutter_test/flutter_test.dart';
import 'package:openastroara/help/registry.dart';
import 'package:openastroara/l10n/l10n.dart';
import 'package:openastroara/settings/registry.dart';
import 'package:openastroara/state/settings/settings_search.dart';

/// #2456: the setting has the name of the box in the Run window, and says
/// what it does in each look.
void main() {
  const id = 'safety.policies.park_if_no_more_targets';
  final box = lookupAppLocalizations(const Locale('en')).runStartPark;

  test('the help of the park setting says what each look does with it', () {
    final help = helpRegistry[id]!;
    expect(help.title, box);
    expect(help.body, contains('after the last step of a plan with targets'));
    expect(help.body, contains('Simple Mode does not park the mount'));
    expect(help.body, contains('In Standard Mode'));
    expect(help.body, contains('**$box**'), reason: 'it names the box');
    expect(help.body, contains('keeps tracking after the plan ends'));
    expect(help.body, contains('**Unpark Scope**'), reason: 'when the box does not tick itself');
  });

  test('search finds the park setting by its new and its old words', () {
    final setting = settingsRegistry.singleWhere((s) => s.id == id);
    expect(setting.label, box);
    expect(setting.description, contains('Simple Mode'));
    expect(setting.description, contains('Standard Mode'));
    expect(setting.description, contains('keeps tracking'));
    for (final words in ['park the mount', 'no more targets', 'targets run out', 'sequence end', 'idle']) {
      expect(
        searchSettings(buildSearchIndex(), words).map((e) => e.settingId),
        contains(id),
        reason: words,
      );
    }
  });
}
