import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:openastroara/features/feature_list.dart';
import 'package:openastroara/state/app_locale_state.dart';
import 'package:openastroara/state/settings/settings_nav.dart';
import 'package:openastroara/widgets/help_icon.dart';

import 'fake_rig.dart';
import 'looks.dart';
import 'way_in.dart';

void main() {
  setUpAll(prepareLooks);

  for (final look in Look.values) {
    testWidgets(
      '${look.title}: an info button in Settings opens its help in Brazilian Portuguese',
      (tester) async {
        final c = await showLook(tester, look, FakeRig());
        final all = look == Look.full
            ? const Way(['tip:Settings'], shows: 'Unattended running')
            : const Way([
                'tip:Settings',
                '#simple-all-settings',
              ], shows: 'Unattended running');
        expect(await follow(tester, look, all), isNull);
        // The way in is written in English, so the language changes on the page.
        c.read(appLocaleProvider.notifier).set(const Locale('pt', 'BR'));
        c.read(selectedSettingsPanelProvider.notifier).select('img.optics');
        await settle(tester);
        final button = find.byWidgetPredicate(
          (w) => w is HelpIcon && w.helpKey == 'imaging.optics.focal_length',
        );
        await tester.ensureVisible(button);
        await settle(tester);
        await tester.tap(button);
        await settle(tester);
        expect(
          find.textContaining('A distância focal nativa do seu telescópio'),
          findsOneWidget,
        );
        await closeLook(tester, c);
      },
    );
  }
}
