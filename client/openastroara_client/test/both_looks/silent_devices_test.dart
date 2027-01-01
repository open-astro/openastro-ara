import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:openastroara/features/feature_list.dart' show Way;
import 'package:openastroara/state/app_shell_state.dart';
import 'package:openastroara/state/settings/settings_nav.dart';
import 'package:openastroara/widgets/equipment/cooler_controls.dart';
import 'package:openastroara/widgets/equipment/guider_chip.dart';
import 'package:openastroara/widgets/equipment_chip.dart';
import 'package:openastroara/widgets/status_indicator.dart' show StatusLevel;

import 'fake_rig.dart';
import 'looks.dart';
import 'old_readings_rig.dart';
import 'way_in.dart';

/// #2502 — a device that stops answering says so by itself: no event of the rig
/// and no tap makes the app read it. One read that fails says nothing yet.

const _live = Way(['Live'], shows: '#guide-camera-button');

int _reads(FakeRig rig, String device) => rig.asked.where((p) => p == devicePath(device)).length;

StatusLevel _guiderChip(WidgetTester tester) => tester
    .widget<EquipmentChip>(
      find.descendant(of: find.byType(GuiderChip), matching: find.byType(EquipmentChip)),
    )
    .status;

Future<void> _openSettings(WidgetTester tester, ProviderContainer shell, String device) async {
  shell.read(selectedSettingsPanelProvider.notifier).select('eq.$device');
  shell.read(selectedTabIndexProvider.notifier).select(kOptionsTabIndex);
  await settle(tester);
}

/// Waits for the app's next read of [device], which fails, and no other does.
Future<void> _missOne(WidgetTester tester, FakeRig rig, String device) async {
  rig.silent.add(devicePath(device));
  final before = _reads(rig, device);
  for (var i = 0; i < 60 && _reads(rig, device) == before; i++) {
    await tester.pump(const Duration(milliseconds: 500));
  }
  expect(_reads(rig, device), greaterThan(before));
  rig.silent.clear();
  await tester.pump(const Duration(milliseconds: 300));
}

void main() {
  setUpAll(prepareLooks);

  for (final look in Look.values) {
    testWidgets('${look.title}: open Switches that go silent say so by themselves', (tester) async {
      final link = RigLink();
      final rig = FakeRig();
      final shell = await showLook(tester, look, rig, socket: link.call);
      await _openSettings(tester, shell, 'switch');
      final failed = find.textContaining(look == Look.full ? "Couldn't read" : 'read failed');
      expect(find.text('Dew A'), findsWidgets);
      rig.silent.add(devicePath('switch'));
      await passTime(tester, link, const Duration(seconds: 70));
      expect(find.text('Dew A'), findsNothing);
      expect(failed, findsWidgets);
      rig.silent.clear();
      await passTime(tester, link, const Duration(seconds: 20));
      expect(find.text('Dew A'), findsWidgets);
      await closeLook(tester, shell);
    });

    testWidgets('${look.title}: one failed read of an empty switch list is no failure', (tester) async {
      final link = RigLink();
      final rig = FakeRig({devicePath('switch'): <Object?>[]});
      final shell = await showLook(tester, look, rig, socket: link.call);
      await _openSettings(tester, shell, 'switch');
      link.send('equipment.state_changed', {'device_type': 'switch', 'state': 'disconnected'});
      await _missOne(tester, rig, 'switch');
      expect(find.textContaining(look == Look.full ? "Couldn't read" : 'read failed'), findsNothing);
      await closeLook(tester, shell);
    });
  }

  testWidgets('Full: a silent guider turns its chip red on the start screen', (tester) async {
    final link = RigLink();
    final rig = FakeRig();
    final shell = await showLook(tester, Look.full, rig, socket: link.call);
    expect(_guiderChip(tester), StatusLevel.active);
    rig.silent.add(devicePath('guider'));
    await passTime(tester, link, const Duration(seconds: 70));
    expect(_guiderChip(tester), StatusLevel.error);
    await closeLook(tester, shell);
  });

  testWidgets('Full: with the guiding strip closed a silent guider is not guiding', (tester) async {
    final link = RigLink();
    final rig = FakeRig();
    final shell = await showLook(tester, Look.full, rig, socket: link.call);
    expect(await follow(tester, Look.full, _live), isNull);
    await tester.tap(find.text('guiding'));
    await settle(tester);
    expect(find.text('guiding'), findsOneWidget);
    rig.silent.add(devicePath('guider'));
    await passTime(tester, link, const Duration(seconds: 70));
    expect(find.text('guiding'), findsNothing);
    expect(_guiderChip(tester), StatusLevel.error);
    await closeLook(tester, shell);
  });

  testWidgets('one failed read of a guider that is not connected gives Monitor no warning', (tester) async {
    final link = RigLink();
    final rig = FakeRig({
      devicePath('guider'): {
        ...rigAnswers()[devicePath('guider')]! as Map<String, Object?>,
        'state': 'disconnected',
      },
    });
    final shell = await showLook(tester, Look.phone, rig, socket: link.call);
    await tapInPhoneMenu(tester, 'companion-section-monitor');
    await settle(tester);
    await _missOne(tester, rig, 'guider');
    expect(find.textContaining('Guider does not answer'), findsNothing);
    await closeLook(tester, shell);
  });

  for (final (how, down) in howOld) {
    testWidgets("Full: $how the Live tab's cooler has no temperature, and its buttons stay", (tester) async {
      final link = RigLink();
      final rig = FakeRig();
      final shell = await showLook(tester, Look.full, rig, socket: link.call);
      expect(await follow(tester, Look.full, _live), isNull);
      Finder cooler(Finder what) =>
          find.descendant(of: find.byType(CoolerControls, skipOffstage: false), matching: what, skipOffstage: false);
      final degrees = cooler(find.textContaining(RegExp(r'\d °C$'), skipOffstage: false));
      final targets = cooler(find.byType(ChoiceChip, skipOffstage: false));
      expect(degrees, findsOneWidget);
      expect(targets, findsNWidgets(5));
      if (down) {
        await dropLink(tester, link);
      } else {
        rig.silent.add(devicePath('camera'));
        await passTime(tester, link, const Duration(seconds: 70));
      }
      expect(degrees, findsNothing);
      expect(targets, findsNWidgets(5));
      expect(tester.widgetList<ChoiceChip>(targets).where((c) => c.selected), isEmpty);
      await closeLook(tester, shell);
    });

    testWidgets('Full: $how the Checklist does not say that the mount and the camera are connected', (tester) async {
      final link = RigLink();
      final rig = FakeRig();
      final shell = await showLook(tester, Look.full, rig, socket: link.call);
      await tester.tap(find.text('Checklist').first);
      await settle(tester);
      final connected = find.text('Mount and camera connected');
      expect(connected, findsOneWidget);
      if (down) {
        await dropLink(tester, link);
      } else {
        rig.silent.addAll([devicePath('mount'), devicePath('camera')]);
        await passTime(tester, link, const Duration(seconds: 70));
      }
      expect(connected, findsNothing);
      expect(
        find.text(down ? 'Rig not connected' : 'Mount read failed — check the device.'),
        findsWidgets,
      );
      await closeLook(tester, shell);
    });
  }
}
