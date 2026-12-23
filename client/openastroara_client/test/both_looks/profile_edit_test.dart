import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:openastroara/features/feature_list.dart';
import 'package:openastroara/l10n/l10n.dart';
import 'package:openastroara/screens/launch_profile_screen.dart';
import 'package:openastroara/screens/settings/profile_management_screen.dart';
import 'package:openastroara/screens/wizard/wizard_shell.dart';
import 'package:openastroara/state/app_locale_state.dart';
import 'package:openastroara/state/profile_management_state.dart';
import 'package:openastroara/state/saved_server_state.dart';
import 'package:openastroara/state/wizard_state.dart';

import '../support/edit_rig.dart';
import '../support/fake_section_rig.dart' show rigDefaults;
import '../support/review_page.dart';
import 'fake_rig.dart';
import 'looks.dart';
import 'way_in.dart';

/// Every look opens a saved profile in the same editor, from the profile list.
void main() {
  setUpAll(prepareLooks);

  Way into(Look look) {
    final f = features.firstWhere((f) => f.name == 'Edit a saved profile');
    return (look == Look.full ? f.full : f.simple) as Way;
  }

  /// Nothing guides, so Save may write.
  FakeRig rig() => FakeRig({
    '/api/v1/equipment/guider': {
      'device_id': 'd',
      'state': 'connected',
      'name': 'OpenAstro Guider',
      'runtime': {'state': 'stopped'},
    },
    // Simple's Monitor under the page asks for it now and then.
    '/api/v1/server/internal-state': <String, Object?>{},
  })..replies['/api/v1/profile/site'] = {
    ...rigDefaults['site']!,
    'latitude_deg': 41.0,
    'longitude_deg': -74.0,
    'site_name': 'Valley',
  };

  Future<void> openDetails(WidgetTester tester) async {
    for (final e in find.byType(ExpansionTile).evaluate().toList()) {
      final tile = find.byWidget(e.widget);
      await tester.ensureVisible(tile);
      await tester.tap(
        find.descendant(of: tile, matching: find.byType(ListTile)).first,
      );
      await settle(tester);
    }
  }

  for (final look in Look.values) {
    testWidgets('a saved profile is edited and saved in ${look.title}', (
      tester,
    ) async {
      final r = rig();
      final c = await showLook(tester, look, r);
      expect(await follow(tester, look, into(look)), isNull);
      expect(find.text('Edit Backyard'), findsOneWidget);
      expect(stopInReach(), isTrue);
      final page = readReview(tester);
      expect(page['Profile basics'], containsPair('Latitude', '41°'));
      expect(page['Equipment'], {'Assigned': 'Camera'});

      final before = r.told.length;
      await tester.tap(find.text('Edit').first);
      await settle(tester);
      final site = find.widgetWithText(TextField, 'Site name');
      await tester.ensureVisible(site);
      await tester.enterText(site, 'Valley');
      await tester.tap(find.text('Back to review'));
      await settle(tester);
      expect(
        readReview(tester)['Profile basics'],
        containsPair('Site name', 'Valley'),
      );
      await tester.tap(find.text('Save changes'));
      await settle(tester);
      await settle(tester);
      expect(find.byType(WizardShell), findsNothing);
      expect(find.textContaining('Saved: Backyard'), findsOneWidget);
      expect(
        r.told
            .skip(before)
            .where((p) => p.contains('/profile') || p.contains('/equipment/')),
        ['/api/v1/profile/site'],
      );
      expect((r.sent['/api/v1/profile/site']! as Map)['site_name'], 'Valley');
      expect(tester.takeException(), isNull);
      await closeLook(tester, c);
    });

    testWidgets('the flip, settle time, rotator limits and bridge address of a '
        'saved profile are changed in ${look.title}', (tester) async {
      final r = rig();
      final c = await showLook(tester, look, r);
      expect(await follow(tester, look, into(look)), isNull);
      Future<void> type(String label, String text) async {
        final field = find.widgetWithText(TextField, label);
        await tester.ensureVisible(field);
        await tester.enterText(field, text);
        await settle(tester);
      }

      c.read(wizardControllerProvider.notifier).jumpTo(2);
      await settle(tester);
      await type('AlpacaBridge address', 'bridge.lan');
      c.read(wizardControllerProvider.notifier).jumpTo(3);
      await settle(tester);
      await openDetails(tester);
      await type('Settle time after a slew (s)', '8');
      await type('Minimum angle (°)', '-90');
      await type('Maximum angle (°)', '90');
      await tester.tap(find.text('Back to review'));
      await settle(tester);
      final page = readReview(tester);
      expect(page['Connection'], {'AlpacaBridge': 'bridge.lan'});
      expect(page['Mount'], {'Meridian flip': 'Auto', 'Settle time': '8 s'});
      expect(page['Rotator'], {'Range': '-90° – 90°'});
      final before = r.told.length;
      await tester.tap(find.text('Save changes'));
      await settle(tester);
      await settle(tester);
      expect(
        r.told.skip(before).where((p) => p.contains('/profile/')),
        ['/api/v1/profile/rig-setup'],
      );
      expect(r.sent['/api/v1/profile/rig-setup'], {
        'slew_settle_seconds': 8,
        'rotator_min_angle_deg': -90.0,
        'rotator_max_angle_deg': 90.0,
        'alpaca_bridge_address': 'bridge.lan',
      });
      await closeLook(tester, c);
    });
  }

  for (final (look, width, text) in [
    (Look.full, 1600.0, 1.0),
    (Look.simple, 1280.0, 1.0),
    (Look.phone, 390.0, 1.0),
    (Look.phone, 320.0, 2.0),
  ]) {
    testWidgets('a Save that fails and then works says one thing at a time in '
        '${look.title} (${width.round()} px, text size $text)', (tester) async {
      final r = rig();
      final c = await showLook(tester, look, r);
      expect(await follow(tester, look, into(look)), isNull);
      tester.view.physicalSize = Size(width, look.size.height);
      tester.platformDispatcher.textScaleFactorTestValue = text;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await settle(tester);
      c.read(wizardControllerProvider).draft.siteName = 'Valley';

      r.refuse['/api/v1/profile/site'] = (409, 'The rig says no.');
      final save = find.text('Save changes');
      await tester.tap(save);
      await settle(tester);
      await settle(tester);
      final why = find.textContaining('The rig says no.');
      expect(why, findsOneWidget);
      expect(save.hitTestable(), findsOneWidget);
      expect(tester.getRect(why).bottom, lessThan(tester.getRect(save).top));

      r.refuse.clear();
      await tester.tap(save);
      await settle(tester);
      await settle(tester);
      expect(find.byType(WizardShell), findsNothing);
      expect(why, findsNothing);
      expect(find.textContaining('Saved: Backyard'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await closeLook(tester, c);
    });
  }

  for (final (name, page) in [
    ('start screen', const LaunchProfileScreen() as Widget),
    ('profile list', const ProfileManagementScreen()),
  ]) {
    testWidgets('the $name fits a 320 px phone at text size 2.0', (
      tester,
    ) async {
      final rig = EditRig();
      final c = ProviderContainer(
        overrides: [
          activeServerProvider.overrideWithValue(EditRig.server),
          profileApiProvider.overrideWithValue(rig.api()),
        ],
      );
      addTearDown(c.dispose);
      tester.view
        ..physicalSize = const Size(320, 844)
        ..devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      for (final locale in const [Locale('en'), Locale('pt', 'BR')]) {
        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: c,
            child: MaterialApp(
              locale: locale,
              localizationsDelegates: AppLocalizations.localizationsDelegates,
              supportedLocales: AppLocalizations.supportedLocales,
              home: page,
            ),
          ),
        );
        await settle(tester);
        expect(tester.takeException(), isNull);
      }
      expect(find.byTooltip('Editar Backyard'), findsOneWidget);
      // The page's own words are whole, not cut to "Pr…".
      if (page is ProfileManagementScreen) {
        final title = tester.renderObject<RenderParagraph>(find.text('Perfis'));
        expect(title.didExceedMaxLines, isFalse);
      }
    });
  }

  testWidgets('the question before a switch fits a 320 px phone at text size '
      '2.0', (tester) async {
    final r = rig();
    r.answers['/api/v1/profiles'] = {
      'active_id': 'p1',
      'profiles': [
        {'id': 'p1', 'name': 'Backyard'},
        {'id': 'p2', 'name': 'The long refractor in the garden'},
      ],
    };
    final c = await showLook(tester, Look.phone, r);
    expect(await follow(tester, Look.phone, into(Look.phone)), isNull);
    await tester.tap(find.byType(CloseButton));
    await settle(tester);
    tester.view.physicalSize = const Size(320, 568);
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    c.read(appLocaleProvider.notifier).set(const Locale('pt', 'BR'));
    await settle(tester);
    await tester.tap(find.byTooltip('Editar The long refractor in the garden'));
    await settle(tester);
    final yes = find.text('Mudar e editar');
    await tester.ensureVisible(yes);
    expect(yes.hitTestable(), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.tap(find.text('Cancelar'));
    await settle(tester);
    await closeLook(tester, c);
  });

  for (final (width, text) in [(320.0, 1.0), (320.0, 2.0), (390.0, 2.0)]) {
    testWidgets('editing a profile fits a ${width.round()} px phone at text '
        'size $text', (tester) async {
      final c = await showLook(tester, Look.phone, rig());
      expect(await follow(tester, Look.phone, into(Look.phone)), isNull);

      final cut = <String>{};
      final report = FlutterError.onError;
      FlutterError.onError = (d) {
        if (!'${d.exception}'.contains('overflowed')) return report?.call(d);
        cut.add('$d');
      };
      tester.view.physicalSize = Size(width, 844);
      tester.platformDispatcher.textScaleFactorTestValue = text;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      for (final locale in [null, const Locale('pt', 'BR')]) {
        c.read(appLocaleProvider.notifier).set(locale);
        for (final step in [5, 1, 2, 3, 4]) {
          c.read(wizardControllerProvider.notifier).jumpTo(step);
          await settle(tester);
          await openDetails(tester);
          final button = tester.getRect(find.byType(FilledButton).last);
          expect(button.left, greaterThanOrEqualTo(0));
          expect(button.right, lessThanOrEqualTo(width));
        }
      }
      // The question before leaving, in the longer language of the two.
      c.read(wizardControllerProvider).draft.siteName = 'Valley';
      c.read(wizardControllerProvider.notifier).jumpTo(5);
      await settle(tester);
      await tester.tap(find.byType(CloseButton));
      await settle(tester);
      // On its side there is little height left for it.
      tester.view.physicalSize = Size(568, width);
      await settle(tester);
      final keep = find.descendant(
        of: find.byType(AlertDialog),
        matching: find.byType(FilledButton),
      );
      // A question without room is cut, and Flutter reports nothing.
      final question = tester.renderObject<RenderParagraph>(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.textContaining('Backyard', findRichText: true),
        ),
      );
      expect(
        question.size.height,
        greaterThanOrEqualTo(
          question.getMinIntrinsicHeight(question.size.width),
        ),
      );
      await tester.ensureVisible(keep);
      expect(keep.hitTestable(), findsOneWidget);
      FlutterError.onError = report;
      expect(cut, isEmpty);
      await closeLook(tester, c);
    });
  }
}
