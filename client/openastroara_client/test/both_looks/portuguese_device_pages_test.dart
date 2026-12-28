import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:openastroara/features/feature_list.dart';
import 'package:openastroara/screens/settings/panels/equipment_camera_panel.dart';
import 'package:openastroara/screens/settings/panels/equipment_dome_panel.dart';
import 'package:openastroara/screens/settings/panels/equipment_filter_wheel_panel.dart';
import 'package:openastroara/screens/settings/panels/equipment_flat_panel.dart';
import 'package:openastroara/screens/settings/panels/equipment_focuser_panel.dart';
import 'package:openastroara/screens/settings/panels/equipment_mount_panel.dart';
import 'package:openastroara/screens/settings/panels/equipment_rotator_panel.dart';
import 'package:openastroara/screens/settings/panels/equipment_safety_monitor_panel.dart';
import 'package:openastroara/screens/settings/panels/equipment_weather_panel.dart';
import 'package:openastroara/state/app_locale_state.dart';
import 'package:openastroara/state/settings/settings_nav.dart';

import '../support/screen_words.dart';
import 'fake_rig.dart';
import 'looks.dart';
import 'way_in.dart';

const _en = Locale('en');
const _pt = Locale('pt', 'BR');

/// The page, its panel and what its device answers on.
const _pages = [
  ('eq.camera', EquipmentCameraPanel, 'camera'),
  ('eq.mount', EquipmentMountPanel, 'telescope'),
  ('eq.focuser', EquipmentFocuserPanel, 'focuser'),
  ('eq.filterwheel', EquipmentFilterWheelPanel, 'filterwheel'),
  ('eq.rotator', EquipmentRotatorPanel, 'rotator'),
  ('eq.flat', EquipmentFlatPanel, 'flatdevice'),
  ('eq.dome', EquipmentDomePanel, 'dome'),
  ('eq.weather', EquipmentWeatherPanel, 'observingconditions'),
  ('eq.safety', EquipmentSafetyMonitorPanel, 'safetymonitor'),
];

/// What the rig names, and words that both languages share.
const _shared = {
  'ASI2600MC', 'Mount', 'EAF', 'EFW', 'Rotator', 'Flat panel', 'Dome', 'Weather', 'Safety', 'Power box › Fan', //
  'L', 'R', 'G', 'B', 'Ha', 'Hα', 'OIII', 'SII', 'Sensor', 'Driver', 'Dec (°, JNow)', 'Offset', 'Latitude', 'Longitude',
  '1.2', // the version of a driver
};

/// Down the page, line by line: a list builds only what is near.
Future<Set<String>> _wholePage(WidgetTester tester, Finder panel) async {
  final lines = <String>{};
  final list = tester.state<ScrollableState>(find.descendant(of: panel, matching: find.byType(Scrollable)).first);
  list.position.jumpTo(0);
  await tester.pump();
  while (true) {
    lines.addAll(linesIn(panel));
    if (list.position.extentAfter <= 0) return lines;
    list.position.jumpTo((list.position.pixels + 300).clamp(0, list.position.maxScrollExtent));
    await tester.pump();
  }
}

void main() {
  setUpAll(prepareLooks);

  for (final look in [Look.full, Look.phone]) {
    testWidgets('${look.title}: no line of a device page stays English in Brazilian Portuguese (#1751)', (
      tester,
    ) async {
      final rig = FakeRig({'/api/v1/server/internal-state': <String, Object?>{}});
      final c = await showLook(tester, look, rig, tab: kOptionsTabIndex);
      if (look != Look.full) {
        expect(await follow(tester, look, const Way(['tip:Settings', '#simple-all-settings'], shows: 'Unattended running')), isNull);
      }
      final left = <String, Set<String>>{};
      for (final state in ['connected', 'error', 'none']) {
        final lines = <Locale, Map<String, Set<String>>>{};
        // Each page opens anew in each language: a field holds what it was filled with.
        for (final locale in [_en, _pt]) {
          c.read(appLocaleProvider.notifier).set(locale);
          for (final (id, panel, device) in _pages) {
            final path = '/api/v1/equipment/$device';
            final now = rig.answers[path] as Map<String, Object?>?;
            state == 'none' ? rig.answers.remove(path) : rig.answers[path] = {...?now, 'state': state};
            c.read(selectedSettingsPanelProvider.notifier).select(id);
            await settle(tester);
            await tester.pump(const Duration(seconds: 6));
            await settle(tester);
            final page = find.byType(panel);
            expect(page, findsOneWidget, reason: id);
            (lines[locale] ??= {})[id] = await _wholePage(tester, page);
          }
        }
        for (final (id, _, _) in _pages) {
          final english = lines[_en]![id]!;
          expect(english, isNotEmpty);
          final still = leftEnglish(english, lines[_pt]![id]!, shared: _shared);
          if (still.isNotEmpty) left['$id $state'] = still;
        }
      }
      expect(left, isEmpty);
      await closeLook(tester, c);
    });
  }
}
