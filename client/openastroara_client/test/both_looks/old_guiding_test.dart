import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:openastroara/features/feature_list.dart' show Way;
import 'package:openastroara/screens/simple/simple_preview_panel.dart'
    show PreviewCamera, SimpleShutterButton, previewCameraProvider;
import 'package:openastroara/state/app_shell_state.dart';
import 'package:openastroara/state/guider/guider_state.dart';
import 'package:openastroara/state/settings/settings_nav.dart';
import 'package:openastroara/widgets/equipment/guider_chip.dart';
import 'package:openastroara/widgets/equipment_chip.dart';
import 'package:openastroara/widgets/status_indicator.dart' show StatusLevel;

import 'fake_rig.dart';
import 'looks.dart';
import 'old_readings_rig.dart';
import 'way_in.dart';

/// #2502 — what the looks say of the guider goes with its reading, and the
/// controls that stop it stay.

final _guider = devicePath('guider');

const _unreachable = 'Could not reach the guider. Check the connection and try again.';

Finder _key(String key) => find.byKey(Key(key));

Future<void> _getOld(WidgetTester tester, RigLink link, FakeRig rig, bool down) async {
  if (down) return dropLink(tester, link);
  rig.silent.add(_guider);
  await passTime(tester, link, const Duration(seconds: 70));
}

void main() {
  setUpAll(prepareLooks);

  testWidgets('Full: after a reconnect failing guider reads turn the chip red', (tester) async {
    final link = RigLink();
    final rig = FakeRig();
    final shell = await showLook(tester, Look.full, rig, socket: link.call);
    StatusLevel level() => tester
        .widget<EquipmentChip>(find.descendant(of: find.byType(GuiderChip), matching: find.byType(EquipmentChip)))
        .status;
    expect(level(), StatusLevel.active);
    link.drop();
    await settle(tester);
    rig.silent.add(_guider);
    link.comeBack();
    await passTime(tester, link, const Duration(seconds: 70));
    expect(level(), StatusLevel.error);
    rig.silent.clear();
    await passTime(tester, link, const Duration(seconds: 30));
    expect(level(), StatusLevel.active);
    await closeLook(tester, shell);
  });

  testWidgets('Full: the open Guider page says that the guider does not answer', (tester) async {
    final link = RigLink();
    final rig = FakeRig();
    final shell = await showLook(tester, Look.full, rig, socket: link.call);
    shell.read(selectedSettingsPanelProvider.notifier).select('eq.guider');
    shell.read(selectedTabIndexProvider.notifier).select(kOptionsTabIndex);
    await settle(tester);
    final card = find.byType(Card).first;
    Finder said(String word) => find.descendant(of: card, matching: find.text(word));
    expect(said('Guiding'), findsOneWidget);
    rig.silent.add(_guider);
    await passTime(tester, link, const Duration(seconds: 70));
    expect(said('Guiding'), findsNothing);
    expect(said('Connected'), findsNothing);
    expect(said('Retry'), findsOneWidget);
    await closeLook(tester, shell);
  });

  for (final (how, state) in [
    ('Connect to a known guider', 'disconnected'),
    ('Connect with no guider on the rig', null),
    ('Disconnect', 'connected'),
  ]) {
    testWidgets('Simple: a refused $how is no failed read, and its message goes by itself', (tester) async {
      final link = RigLink();
      final rig = FakeRig();
      if (state == null) {
        rig.answers.remove(_guider);
      } else {
        rig.answers[_guider] = {...rig.answers[_guider]! as Map<String, Object?>, 'state': state};
      }
      final shell = await showLook(tester, Look.phone, rig, socket: link.call);
      shell.read(selectedSettingsPanelProvider.notifier).select('eq.guider');
      shell.read(selectedTabIndexProvider.notifier).select(kOptionsTabIndex);
      await settle(tester);
      rig.refuse['$_guider/connect'] = (503, 'no');
      rig.refuse['$_guider/disconnect'] = (503, 'no');
      final guider = shell.read(guiderStatusProvider.notifier);
      unawaited(state == 'connected' ? guider.disconnect() : guider.connect());
      await settle(tester);
      expect(find.text(_unreachable).hitTestable(), findsOneWidget);
      expect(find.textContaining('read failed'), findsNothing);
      if (state == null) {
        await dropLink(tester, link);
        link.comeBack();
      }
      await passTime(tester, link, const Duration(seconds: 20));
      expect(find.text(_unreachable), findsNothing);
      await closeLook(tester, shell);
    });
  }

  for (final (how, down) in howOld) {
    for (final (name, size) in [('upright', null), ('sideways', const Size(844, 390))]) {
      testWidgets("Simple, $name: $how the Guider panel shows no guiding, and its Stop works", (tester) async {
        final link = RigLink();
        final rig = FakeRig();
        final shell = await showLook(tester, Look.phone, rig, size: size, socket: link.call);
        await tapInPhoneMenu(tester, 'companion-section-guide');
        await settle(tester);
        final panel = _key('simple-guide-panel');
        final rms = find.textContaining('0.62');
        expect(rms, findsWidgets);
        await _getOld(tester, link, rig, down);
        expect(rms, findsNothing);
        expect(find.text('Guiding').hitTestable(), findsNothing);
        expect(find.text('Connect Camera (Guide) in Settings › Devices.'), findsNothing);
        expect(
          find.descendant(
            of: panel,
            matching: find.text(down ? 'Rig not connected' : _unreachable),
          ),
          findsOneWidget,
        );
        final stop = find.byType(SimpleShutterButton).hitTestable();
        expect(tester.widget<SimpleShutterButton>(stop.first).running, isTrue);
        rig.told.clear();
        await tester.tap(stop.first);
        await settle(tester);
        expect(rig.told.where((p) => p.startsWith(_guider) && p.contains('stop')), isNotEmpty);
        expect(tester.takeException(), isNull);
        await tester.pump(const Duration(seconds: 12));
        await closeLook(tester, shell);
      });
    }

    testWidgets("Full: $how the Live tab says no guiding, and keeps its Stop", (tester) async {
      final link = RigLink();
      final rig = FakeRig();
      final shell = await showLook(tester, Look.full, rig, socket: link.call);
      expect(await follow(tester, Look.full, const Way(['Live'], shows: '#guide-camera-button')), isNull);
      expect(find.text('guiding'), findsOneWidget);
      expect(find.text('Stop guiding'), findsOneWidget);
      await _getOld(tester, link, rig, down);
      expect(find.text('guiding'), findsNothing);
      expect(find.text('disconnected'), findsNothing);
      final stop = _key('guide-toggle-button');
      expect(find.descendant(of: stop, matching: find.text('Stop guiding')), findsOneWidget);
      rig.told.clear();
      tester.widget<TextButton>(stop).onPressed!();
      await settle(tester);
      expect(rig.told.where((p) => p.startsWith(_guider) && p.contains('stop')), isNotEmpty);
      await tester.pump(const Duration(seconds: 12));
      await closeLook(tester, shell);
    });

    testWidgets("Full: $how the Live tab's corner has no guiding RMS", (tester) async {
      final link = RigLink();
      final rig = FakeRig();
      final shell = await showLook(tester, Look.full, rig, socket: link.call);
      expect(await follow(tester, Look.full, const Way(['Live'], shows: '#guide-camera-button')), isNull);
      await tester.tap(_key('live-picture'));
      await tester.pump(const Duration(milliseconds: 400));
      await settle(tester);
      expect(find.textContaining('Guiding 0.62'), findsOneWidget);
      await _getOld(tester, link, rig, down);
      expect(find.textContaining('Guiding 0.62'), findsNothing);
      await closeLook(tester, shell);
    });
  }

  testWidgets("Simple: with the link down Preview's guide loop keeps its Stop", (tester) async {
    final link = RigLink();
    final rig = FakeRig(answersWith({'guider': {'state': 'looping'}}));
    final shell = await showLook(tester, Look.phone, rig, socket: link.call);
    shell.read(previewCameraProvider.notifier).set(PreviewCamera.guide);
    await settle(tester);
    bool running() => tester.widget<SimpleShutterButton>(find.byType(SimpleShutterButton).first).running;
    expect(running(), isTrue);
    await dropLink(tester, link);
    expect(running(), isTrue);
    await closeLook(tester, shell);
  });
}
