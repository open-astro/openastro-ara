import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:openastroara/features/feature_list.dart';
import 'package:openastroara/state/app_locale_state.dart';
import 'package:openastroara/state/settings/optics_settings_state.dart';
import 'package:openastroara/state/settings/settings_nav.dart';
import 'package:openastroara/widgets/settings/editable_field.dart';

import 'fake_rig.dart';
import 'looks.dart';
import 'way_in.dart';

const _all = Way([
  'tip:Settings',
  '#simple-all-settings',
], shows: 'Unattended running');

const _en = Locale('en');
const _pt = Locale('pt', 'BR');

Finder _field(String label) => find.descendant(
  of: find.widgetWithText(EditableNumberRow, label),
  matching: find.byType(EditableText),
);

/// On a phone whose region writes 3,76 the number keys have no point. A comma
/// there is a decimal sign, in Settings of either look.
void main() {
  setUpAll(prepareLooks);

  for (final look in Look.values) {
    testWidgets('${look.title}: a setting takes a decimal comma', (tester) async {
      final rig = FakeRig({'/api/v1/server/internal-state': <String, Object?>{}});
      final c = await showLook(tester, look, rig, tab: kOptionsTabIndex);
      if (look != Look.full) {
        expect(await follow(tester, look, _all), isNull);
      }
      c.read(selectedSettingsPanelProvider.notifier).select('img.optics');
      await settle(tester);

      for (final (locale, label, typed, reads, shows) in [
        (_en, 'Pixel size (µm)', '3,76', 3.76, '3.76'),
        (_en, 'Focal length (mm)', '1,000', 1000.0, '1000'),
        (_pt, 'Pixel size (µm)', '4,63', 4.63, '4.63'),
        (_pt, 'Focal length (mm)', '382,5', 382.5, '382.5'),
        // No number: the field goes back to what it had.
        (_pt, 'Focal length (mm)', '1,2,3', 382.5, '382.5'),
      ]) {
        c.read(appLocaleProvider.notifier).set(locale);
        await settle(tester);
        final field = _field(label);
        await tester.ensureVisible(field);
        await tester.pump();
        await tester.enterText(field, typed);
        await tester.testTextInput.receiveAction(TextInputAction.done);
        await settle(tester);
        final optics = c.read(opticsSettingsProvider).value!;
        expect(
          label.startsWith('Pixel') ? optics.pixelSizeUm : optics.focalLengthMm,
          reads,
          reason: '$locale "$typed"',
        );
        expect(tester.widget<EditableText>(field).controller.text, shows);
      }
      await closeLook(tester, c);
    });
  }
}
