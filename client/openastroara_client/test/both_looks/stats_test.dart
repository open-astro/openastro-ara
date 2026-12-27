import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:openastroara/features/feature_list.dart';
import 'package:openastroara/l10n/app_localizations.dart';
import 'package:openastroara/l10n_delegates.dart';
import 'package:openastroara/screens/simple/phone_sheet.dart' show PhoneSplit;
import 'package:openastroara/screens/stats/stats_dashboard_screen.dart';
import 'package:openastroara/state/stats/stats_targets_state.dart';
import 'package:openastroara/widgets/stats/achievements_section.dart';
import 'package:openastroara/widgets/stats/best_frames_section.dart';
import 'package:openastroara/widgets/stats/charts/calendar_heatmap.dart';
import 'package:openastroara/widgets/stats/guiding_night_section.dart';
import 'package:openastroara/widgets/stats/overview_section.dart';

import 'fake_rig.dart';
import 'looks.dart';
import 'way_in.dart';

void main() {
  setUpAll(prepareLooks);

  for (final (look, press) in [
    (Look.simple, 'section:stats'),
    (Look.phone, 'section:stats'),
    (Look.full, 'Stats'),
  ]) {
    testWidgets(
      '${look.title}: Stats shows the same five sections, Guiding tonight among them, and Back leaves it',
      (tester) async {
        final container = await showLook(tester, look, FakeRig());
        expect(
          await follow(tester, look, Way([press], shows: 'Achievements')),
          isNull,
        );
        List<Widget> around<T extends Widget>(List<Widget> Function(T) parts) =>
            parts(
              tester.widget<T>(
                find
                    .ancestor(
                      of: find.byType(OverviewSection),
                      matching: find.byType(T),
                    )
                    .first,
              ),
            );
        // Sideways they stand in two columns, the Overview's rest under the first.
        final parts = look == Look.simple
            ? around<PhoneSplit>((s) => [...s.left, ...s.right])
            : around<Column>((c) => c.children);
        final sections = parts
            .where((child) => child is! SizedBox && child is! OverviewRest)
            .map((child) => child.runtimeType);
        expect(sections, [
          OverviewSection,
          CalendarHeatmap,
          GuidingNightSection,
          BestFramesSection,
          AchievementsSection,
        ]);
        await tester.pageBack();
        await settle(tester);
        expect(find.byType(StatsDashboardScreen), findsNothing);
        await closeLook(tester, container);
      },
    );
  }

  testWidgets('a pull on Stats reads the hours per target again for planning', (
    tester,
  ) async {
    const targets = '/api/v1/stats/targets';
    final rig = FakeRig({
      targets: {'targets': <Object>[]},
    });
    final container = await showLook(tester, Look.full, rig);
    container.listen(statsTargetsProvider, (_, _) {});
    await settle(tester);
    expect(
      await follow(
        tester,
        Look.full,
        const Way(['Stats'], shows: 'Best Frames'),
      ),
      isNull,
    );
    expect(rig.asked, contains(targets));

    rig.asked.clear();
    await tester.ensureVisible(find.text('Overview'));
    await settle(tester);
    await tester.fling(find.text('Overview'), const Offset(0, 400), 1000);
    await settle(tester);
    expect(rig.asked, contains(targets));
    await closeLook(tester, container);
  });

  testWidgets('Stats is titled in the language of the app', (tester) async {
    await tester.pumpWidget(
      const ProviderScope(
        child: MaterialApp(
          locale: Locale('pt', 'BR'),
          localizationsDelegates: appLocalizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: StatsDashboardScreen(),
        ),
      ),
    );
    await settle(tester);
    expect(
      find.descendant(of: find.byType(AppBar), matching: find.text('Números')),
      findsOneWidget,
    );
  });
}
