import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:openastroara/state/app_shell_state.dart';
import 'package:openastroara/state/settings/settings_nav.dart';
import 'package:openastroara/state/sky_atlas/sky_atlas_state.dart';
import 'package:openastroara/state/sky_atlas/tonight_sky_state.dart';

import '../support/fake_section_rig.dart' show rigDefaults;
import 'fake_rig.dart';
import 'looks.dart';
import 'way_in.dart';

/// 21 June at 53 N, an hour before the middle of the night.
final _june = DateTime.utc(2026, 6, 21, 23);

FakeRig _rig({double latitude = 53, double longitude = 0.1}) =>
    FakeRig({
      '/api/v1/profile/site': {
        ...rigDefaults['site']!,
        'latitude_deg': latitude,
        'longitude_deg': longitude,
      },
    });

/// Monitor and the target lists say why there is no dark (#2501).
void main() {
  setUpAll(prepareLooks);

  for (final (look, size) in [
    for (final look in Look.values) (look, null),
    (Look.phone, const Size(844, 390)),
  ]) {
    final where = size == null ? look.title : '${look.title}, sideways';

    Future<void> monitor(
      WidgetTester tester,
      FakeRig rig,
      DateTime now, {
      required String says,
      List<String> never = const [],
    }) async {
      final shell = await showLook(
        tester,
        look,
        rig,
        size: size,
        clock: () => now.toLocal(),
      );
      if (look == Look.full) {
        await tester.tap(find.text('Monitor'));
      } else {
        await tapInPhoneMenu(tester, 'companion-section-monitor');
      }
      await settle(tester);
      // Upright a phone has the night at the end of the page.
      if (look == Look.phone && size == null) {
        await tester.dragUntilVisible(
          find.byKey(const Key('simple-monitor-night')),
          find.byKey(const Key('simple-monitor')),
          const Offset(0, -200),
        );
        await settle(tester);
      }
      expect(find.text(says), findsOneWidget);
      for (final words in never) {
        expect(find.textContaining(words), findsNothing);
      }
      await closeLook(tester, shell);
    }

    testWidgets('$where: Monitor tells no full dark from no site', (
      tester,
    ) async {
      await monitor(
        tester,
        _rig(),
        _june,
        says: 'It does not get fully dark tonight',
        never: ['Set the site'],
      );
      await monitor(
        tester,
        _rig(latitude: 0, longitude: 0),
        _june,
        says: "Set the site to see tonight's dark",
        never: ['fully dark'],
      );
    });

    testWidgets('$where: the target list tells no full dark from no site', (
      tester,
    ) async {
      Future<void> list(FakeRig rig, String says, String never) async {
        final c = await showLook(
          tester,
          look,
          rig,
          size: size,
          clock: () => _june.toLocal(),
          overrides: [
            // The app's own ranks in an isolate, which the fake clock never
            // ends. It is empty here too: no hour of this night is dark.
            tonightsBestProvider.overrideWith((ref) async => const []),
          ],
        );
        if (look == Look.full) {
          c.read(selectedTabIndexProvider.notifier).select(kPlanningTabIndex);
          await settle(tester);
          c.read(skyAtlasModeProvider.notifier).set(SkyAtlasMode.tonightsSky);
        } else {
          await tapInPhoneMenu(tester, 'companion-section-best');
        }
        await settle(tester);
        await settle(tester);
        expect(find.textContaining(says), findsOneWidget);
        expect(find.textContaining(never), findsNothing);
        await closeLook(tester, c);
      }

      const noDark = 'It does not get fully dark tonight';
      final noSite = look == Look.full
          ? 'Set your site location'
          : 'Set your site';
      await list(_rig(), noDark, noSite);
      await list(_rig(latitude: 0, longitude: 0), noSite, noDark);
      // A site with dark and no target for it is not a missing site.
      await list(_rig(latitude: 41), 'Nothing well placed tonight', noSite);
    });
  }
}
