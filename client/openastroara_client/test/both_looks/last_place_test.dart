import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openastroara/screens/settings/settings_shell.dart';
import 'package:openastroara/screens/simple/simple_device_windows.dart';
import 'package:openastroara/screens/tabs/options_tab.dart';
import 'package:openastroara/state/app_shell_state.dart';
import 'package:openastroara/state/settings/settings_nav.dart';
import 'package:openastroara/state/simple_mode_state.dart';
import 'package:openastroara/state/simple_preflight_state.dart';
import 'package:material_ui/material_ui.dart';

import 'fake_rig.dart';
import 'looks.dart';

Future<void> _switch(WidgetTester tester) async {
  await tester.tap(find.byKey(const Key('switch-look')).hitTestable());
  await settle(tester);
}

/// Where the full UI stands.
(int, SetupStep) _full(ProviderContainer c) =>
    (c.read(selectedTabIndexProvider), c.read(setupStepProvider));

void _goFull(ProviderContainer c, int tab, [SetupStep? step]) {
  if (step != null) c.read(setupStepProvider.notifier).select(step);
  c.read(selectedTabIndexProvider.notifier).select(tab);
}

Future<void> _keys(
  WidgetTester tester,
  LogicalKeyboardKey key, {
  LogicalKeyboardKey hold = LogicalKeyboardKey.controlLeft,
}) async {
  await tester.sendKeyDownEvent(hold);
  await tester.sendKeyEvent(key);
  await tester.sendKeyUpEvent(hold);
  await settle(tester);
}

void main() {
  setUpAll(prepareLooks);

  testWidgets('a switch opens the matching place, and the way back leads home', (
    tester,
  ) async {
    final rig = FakeRig();
    final c = await showLook(tester, Look.full, rig, launch: true);
    for (final (tab, step, screen) in [
      (kRunTabIndex, null, SimpleModeScreen.plan),
      (kSetupTabIndex, SetupStep.focus, SimpleModeScreen.focus),
      (kSetupTabIndex, SetupStep.polarAlign, SimpleModeScreen.polarAlign),
      (kSetupTabIndex, SetupStep.calibration, SimpleModeScreen.calibration),
      // Nothing in Simple Mode is like these: back leads to the same step.
      (kSetupTabIndex, SetupStep.connect, SimpleModeScreen.preview),
      (kSetupTabIndex, SetupStep.preSleep, SimpleModeScreen.preview),
      (kLiveTabIndex, null, SimpleModeScreen.preview),
    ]) {
      _goFull(c, tab, step);
      await settle(tester);
      final left = _full(c);
      await _switch(tester);
      expect(c.read(simpleShowingProvider), screen, reason: '$tab $step');
      await _switch(tester);
      expect(_full(c), left, reason: '$tab $step');
    }
    // Simple Mode's Guide has no tab of its own there, and is kept too.
    await _switch(tester);
    c.read(simpleShowingProvider.notifier).pick(SimpleModeScreen.guide);
    await settle(tester);
    await _switch(tester);
    expect(_full(c).$1, kLiveTabIndex);
    await _switch(tester);
    expect(c.read(simpleShowingProvider), SimpleModeScreen.guide);
    await closeLook(tester, c);
  });

  testWidgets('moved on since: the switch follows, not the old place', (
    tester,
  ) async {
    final c = await showLook(tester, Look.full, FakeRig(), launch: true);
    _goFull(c, kRunTabIndex);
    await settle(tester);
    await _switch(tester);
    c.read(simpleShowingProvider.notifier).pick(SimpleModeScreen.polarAlign);
    await settle(tester);
    await _switch(tester);
    expect(_full(c), (kSetupTabIndex, SetupStep.polarAlign));
    await closeLook(tester, c);
  });

  testWidgets('the Sky Map is Planning, over a frame too', (tester) async {
    final c = await showLook(tester, Look.full, FakeRig(), launch: true);
    _goFull(c, kPlanningTabIndex);
    await settle(tester);
    await _switch(tester);
    expect(c.read(simpleModeActiveProvider), isTrue);
    await tester.pump(const Duration(seconds: 4)); // the sky has drawn
    expect(find.byKey(const Key('simple-planetarium')), findsOneWidget);
    await _switch(tester);
    expect(_full(c).$1, kPlanningTabIndex);
    await closeLook(tester, c);
  });

  testWidgets('a Settings page opens over Simple Mode, a device its window', (
    tester,
  ) async {
    final c = await showLook(tester, Look.full, FakeRig(), launch: true);
    openPanel(String id) {
      c.read(selectedSettingsPanelProvider.notifier).select(id);
      _goFull(c, kOptionsTabIndex);
    }

    openPanel('eq.focuser');
    await settle(tester);
    expect(find.byType(OptionsTab).hitTestable(), findsOneWidget);
    await _switch(tester);
    expect(c.read(simpleModeActiveProvider), isTrue);
    expect(find.byType(SimpleFocuserWindow), findsOneWidget);
    await _switch(tester);
    expect(_full(c).$1, kOptionsTabIndex);
    expect(c.read(selectedSettingsPanelProvider), 'eq.focuser');

    openPanel('safety.policies');
    await settle(tester);
    await _switch(tester);
    expect(c.read(simpleModeActiveProvider), isTrue);
    expect(find.byType(SettingsShell).hitTestable(), findsOneWidget);
    await closeLook(tester, c);
  });

  testWidgets('a tab jump from Simple Mode still leads to the full UI', (
    tester,
  ) async {
    final c = await showLook(tester, Look.full, FakeRig(), launch: true);
    await _switch(tester);
    _goFull(c, kRunTabIndex);
    await settle(tester);
    expect(c.read(simpleModeActiveProvider), isFalse);
    expect(_full(c).$1, kRunTabIndex);
    await closeLook(tester, c);
  });

  for (final look in Look.values) {
    testWidgets('${look.title}: a restart opens where it was, and the rig is told nothing', (
      tester,
    ) async {
      final places = <String, Object?>{};
      var rig = FakeRig();
      var c = await showLook(tester, look, rig, launch: true, places: places);
      final usual = [...rig.told];
      for (final at in [1, 2, 3, 4, 5]) {
        if (look == Look.full) {
          _goFull(c, at % 5, SetupStep.values[at - 1]);
        } else {
          c
              .read(simpleShowingProvider.notifier)
              .pick(SimpleModeScreen.values[at]);
        }
        await settle(tester);
        final left = (_full(c), c.read(simpleShowingProvider));
        await closeLook(tester, c);

        rig = FakeRig();
        c = await showLook(tester, look, rig, launch: true, places: places);
        if (look == Look.full) {
          expect(_full(c).$1, left.$1.$1);
          if (left.$1.$1 == kSetupTabIndex) expect(_full(c), left.$1);
        } else {
          expect(c.read(simpleShowingProvider), left.$2);
        }
        expect(rig.told, usual);
      }
      await closeLook(tester, c);
    });
  }

  testWidgets('a restart never starts Preflight, whatever the file says', (
    tester,
  ) async {
    final rig = FakeRig();
    final c = await showLook(
      tester,
      Look.simple,
      rig,
      launch: true,
      places: {
        'simple': {'screen': 'preflight', 'sky': 3},
        'full': {'tab': 'nowhere'},
      },
    );
    expect(c.read(simplePreflightProvider), isNull);
    expect(c.read(simpleShowingProvider), SimpleModeScreen.preview);
    await closeLook(tester, c);
  });

  for (final (look, search, settings) in [
    (Look.full, find.byType(Dialog), find.byType(OptionsTab)),
    (
      Look.simple,
      find.byKey(const Key('simple-search-field')),
      find.byKey(const Key('simple-menu-veil')),
    ),
  ]) {
    testWidgets('${look.title}: the search key opens and closes search, the settings key opens Settings and leaves them open', (
      tester,
    ) async {
      final c = await showLook(tester, look, FakeRig(), launch: true);
      for (final hold in [
        LogicalKeyboardKey.controlLeft,
        LogicalKeyboardKey.metaLeft,
      ]) {
        expect(search, findsNothing);
        await _keys(tester, LogicalKeyboardKey.keyK, hold: hold);
        expect(search.hitTestable(), findsOneWidget);
        await _keys(tester, LogicalKeyboardKey.keyK, hold: hold);
        expect(search, findsNothing);
      }
      await _keys(tester, LogicalKeyboardKey.comma);
      expect(settings, findsOneWidget);
      await _keys(tester, LogicalKeyboardKey.comma);
      expect(settings, findsOneWidget);
      expect(c.read(simpleModeActiveProvider), look == Look.simple);
      await closeLook(tester, c);
    });
  }
}
