import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:openastroara/features/feature_list.dart';
import 'package:openastroara/l10n/app_localizations.dart';
import 'package:openastroara/screens/settings/settings_shell.dart';
import 'package:openastroara/state/app_shell_state.dart';
import 'package:openastroara/state/profile_management_state.dart';
import 'package:openastroara/state/settings/notifications_settings_state.dart';
import 'package:openastroara/state/settings/safety_policies_state.dart';
import 'package:openastroara/state/settings/settings_nav.dart';
import 'package:openastroara/widgets/settings/editable_field.dart';

import 'fake_rig.dart';
import 'looks.dart';
import 'way_in.dart';

const _all = Way([
  'tip:Settings',
  '#simple-all-settings',
], shows: 'Unattended running');

const _clearance = Way([
  'tip:Settings',
  '#simple-menu-nav-Mount',
  'fold:#simple-mount-limits-open',
  '#simple-mount-clearance-change',
], shows: 'Re-center after flip');

Finder _sheet() => find.byKey(const Key('simple-menu')).hitTestable();

Future<void> _back(WidgetTester tester) async {
  await tester.binding.handlePopRoute();
  await settle(tester);
}

/// The first number of When to stop: a finger's tap puts the cursor in it, and
/// [text] is typed, nothing more.
Future<void> _type(WidgetTester tester, String text) async {
  final field = find.descendant(
    of: find.widgetWithText(EditableNumberRow, 'Resume delay (min)'),
    matching: find.byType(EditableText),
  );
  await tester.tap(field);
  await tester.enterText(field, text);
  await tester.pump();
}

const _asks = 'Your changes in Settings are not saved.';

int _delay(ProviderContainer c) =>
    c.read(safetyPoliciesProvider).value!.resumeDelayMin;

FakeRig _rig() =>
    FakeRig({'/api/v1/server/internal-state': <String, Object?>{}});

void main() {
  setUpAll(prepareLooks);

  testWidgets('on a phone All settings is a list first, Back returns to it', (
    tester,
  ) async {
    final container = await showLook(tester, Look.phone, FakeRig());
    expect(await follow(tester, Look.phone, _all), isNull);
    expect(find.text('Default exposure (s)'), findsNothing);

    await tester.tap(find.text('When to stop'));
    await settle(tester);
    expect(find.text('On unsafe weather').hitTestable(), findsOneWidget);
    expect(find.text('Unattended running'), findsNothing);

    await _back(tester);
    expect(find.text('Unattended running').hitTestable(), findsOneWidget);
    await _back(tester);
    expect(find.byType(SettingsShell), findsNothing);
    expect(_sheet(), findsOneWidget);
    await closeLook(tester, container);
  });

  testWidgets('a desktop shows the list and a page side by side', (
    tester,
  ) async {
    final container = await showLook(tester, Look.simple, FakeRig());
    expect(await follow(tester, Look.simple, _all), isNull);
    expect(find.text('Default exposure (s)').hitTestable(), findsOneWidget);
    expect(find.text('Unattended running').hitTestable(), findsOneWidget);
    await _back(tester);
    expect(_sheet(), findsOneWidget);
    await closeLook(tester, container);
  });

  for (final look in [Look.simple, Look.phone]) {
    testWidgets('${look.title}: leaving All settings asks about unsaved changes', (
      tester,
    ) async {
      final rig = FakeRig({
        '/api/v1/server/internal-state': <String, Object?>{},
      });
      final container = await showLook(tester, look, rig);
      expect(await follow(tester, look, _all), isNull);
      await tester.tap(find.text('When to stop').first);
      await settle(tester);
      final safety = container.read(safetyPoliciesProvider.notifier);
      safety.setOnUnsafe(
        UnsafeAction.values.firstWhere((a) => a != safety.saved!.onUnsafe),
      );
      await settle(tester);
      Future<void> leave() async {
        await _back(tester);
        // A phone goes to the list first.
        if (look == Look.phone && find.byType(AlertDialog).evaluate().isEmpty) {
          await _back(tester);
        }
      }

      await leave();
      expect(find.text('Your changes in Settings are not saved.'), findsOneWidget);
      await tester.tap(find.text('Keep editing'));
      await settle(tester);
      expect(find.byType(SettingsShell), findsOneWidget);
      expect(safety.hasUnsavedEdits, isTrue);

      await leave();
      await tester.tap(find.text('Discard'));
      await settle(tester);
      expect(find.byType(SettingsShell), findsNothing);
      expect(safety.hasUnsavedEdits, isFalse);
      expect(_sheet(), findsOneWidget);
      await closeLook(tester, container);
    });
  }

  for (final look in [Look.simple, Look.phone]) {
    testWidgets('${look.title}: Back keeps a value still being typed, and asks', (
      tester,
    ) async {
      final container = await showLook(tester, look, _rig());
      expect(await follow(tester, look, _all), isNull);
      for (final back in [
        () => tester.tap(find.byTooltip('Back').hitTestable().last),
        () => tester.binding.handlePopRoute(),
      ]) {
        await tester.tap(find.text('When to stop').first);
        await settle(tester);
        final saved = _delay(container);
        await _type(tester, '77');
        await back();
        await settle(tester);
        expect(_delay(container), 77);
        if (look == Look.phone) {
          expect(find.text('Unattended running').hitTestable(), findsOneWidget);
          await back();
          await settle(tester);
        }
        expect(find.text(_asks), findsOneWidget);
        await tester.tap(find.text('Discard'));
        await settle(tester);
        expect(find.byType(SettingsShell), findsNothing);
        expect(_delay(container), saved);

        await tester.tap(find.byKey(const Key('simple-all-settings')));
        await settle(tester);
      }
      await closeLook(tester, container);
    });
  }

  testWidgets('Full: a value still being typed is kept when another page or tab opens', (
    tester,
  ) async {
    final container = await showLook(
      tester,
      Look.full,
      _rig(),
      tab: kOptionsTabIndex,
    );
    final pages = container.read(selectedSettingsPanelProvider.notifier);
    var typed = 70;
    for (final leave in [
      () => tester.tap(find.text('Notifications')),
      () async {
        await tester.tap(find.text('Sequence').first);
        await settle(tester);
        pages.select('eq.mount');
      },
      () async {
        // Turned upright: the page stands alone and keeps the text.
        tester.view.physicalSize = const Size(640, 900);
        await settle(tester);
        await tester.tap(find.byKey(const Key('settings-open-list')));
      },
    ]) {
      pages.select('safety.policies');
      container.read(selectedTabIndexProvider.notifier).select(kOptionsTabIndex);
      await settle(tester);
      await _type(tester, '${++typed}');
      await leave();
      await settle(tester);
      expect(find.text('Resume delay (min)').hitTestable(), findsNothing);
      expect(_delay(container), typed);
    }
    await closeLook(tester, container);
  });

  testWidgets('Save on a settings page sends a value still being typed', (
    tester,
  ) async {
    final rig = _rig();
    final container = await showLook(tester, Look.phone, rig);
    expect(await follow(tester, Look.phone, _all), isNull);
    await tester.tap(find.text('Notifications'));
    await settle(tester);
    final token = find.descendant(
      of: find.widgetWithText(EditableTextRow, 'Pushover app token'),
      matching: find.byType(EditableText),
    );
    await tester.tap(token);
    await tester.enterText(token, 'mine');
    await tester.pump();
    await tester.tap(find.text('Save'));
    await settle(tester);
    expect('${rig.sent['/api/v1/profile/notifications']}', contains('mine'));
    await closeLook(tester, container);
  });

  testWidgets("search on a settings page asks before it leaves for Simple's own page", (
    tester,
  ) async {
    final container = await showLook(tester, Look.simple, FakeRig());
    expect(await follow(tester, Look.simple, _all), isNull);
    final pages = container.read(notificationsSettingsProvider.notifier);
    await tester.runAsync(
      () => pages.load(container.read(profileApiProvider)!),
    );
    pages.setPushoverToken('mine');
    await settle(tester);
    await tester.tap(find.textContaining('Search settings').hitTestable());
    await settle(tester);
    await tester.enterText(find.byType(EditableText).hitTestable().last, 'image library');
    await settle(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await settle(tester);
    expect(find.text('Your changes in Settings are not saved.'), findsOneWidget);
    await tester.tap(find.text('Keep editing'));
    await settle(tester);
    expect(find.byType(SettingsShell), findsOneWidget);
    expect(pages.hasUnsavedEdits, isTrue);
    await closeLook(tester, container);
  });

  for (final look in [Look.simple, Look.phone]) {
    testWidgets('${look.title}: every page in the list is 44 high to tap', (
      tester,
    ) async {
      final container = await showLook(tester, look, FakeRig());
      expect(await follow(tester, look, _all), isNull);
      for (final page in simpleSettingsGroups.first.panels) {
        final row = find.ancestor(
          of: find.text(page.name(lookupAppLocalizations(const Locale('en')))).last,
          matching: find.byType(InkWell),
        );
        expect(tester.getSize(row.first).height, greaterThanOrEqualTo(44));
      }
      await closeLook(tester, container);
    });
  }

  test('When to stop and Notifications lead the list of All settings', () {
    final pages = [for (final g in simpleSettingsGroups) ...g.panels];
    expect(pages.take(2).map((p) => p.label), [
      'When to stop',
      'Notifications',
    ]);
    expect(
      pages.map((p) => p.id).toSet(),
      {for (final g in settingsTree) ...g.panels.map((p) => p.id)},
      reason: 'every page is in it',
    );
    expect(pages.map((p) => p.id).toSet(), hasLength(pages.length));
  });

  for (final look in [Look.simple, Look.phone]) {
    testWidgets('${look.title}: Change beside the clearance limit lands on it', (
      tester,
    ) async {
      final container = await showLook(tester, look, FakeRig());
      // Pressed by hand: following the whole way would scroll to the limit.
      for (final spot in _clearance.presses) {
        final fold = spot.startsWith('fold:');
        final press = fold
            ? find.byKey(Key(spot.substring(6)))
            : spot.startsWith('#')
            ? find.byKey(Key(spot.substring(1)))
            : find.byTooltip('Settings');
        if (fold && press.evaluate().isEmpty) continue;
        await tester.tap(press);
        await settle(tester);
      }
      final limit = find.descendant(
        of: find.byKey(const Key('safety-clearance-limit')),
        matching: find.byType(Switch),
      );
      expect(limit.hitTestable(), findsOneWidget);

      await _back(tester);
      expect(find.byType(SettingsShell), findsNothing);
      expect(
        find.byKey(const Key('simple-mount-clearance')).hitTestable(),
        findsOneWidget,
      );
      await closeLook(tester, container);
    });
  }

  testWidgets('search on a settings page changes the page there', (
    tester,
  ) async {
    final container = await showLook(tester, Look.phone, FakeRig());
    expect(await follow(tester, Look.phone, _all), isNull);
    await tester.tap(find.byKey(const Key('settings-search-compact')));
    await settle(tester);
    await tester.enterText(
      find.byType(EditableText).hitTestable(),
      'where to find the solver',
    );
    await settle(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await settle(tester);
    expect(find.text('Solving parameters').hitTestable(), findsOneWidget);
    expect(find.byType(SettingsShell, skipOffstage: false), findsOneWidget);
    await _back(tester);
    expect(find.text('Unattended running').hitTestable(), findsOneWidget);
    await closeLook(tester, container);
  });

  testWidgets('search in Simple finds All settings', (tester) async {
    final container = await showLook(tester, Look.phone, FakeRig());
    expect(
      await follow(
        tester,
        Look.phone,
        const Way([
          'tip:Search',
          'type:alarm',
          '#simple-search-all-settings',
        ], shows: 'Unattended running'),
      ),
      isNull,
    );
    await closeLook(tester, container);
  });
}
