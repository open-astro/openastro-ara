import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:openastroara/features/feature_list.dart' show Way;
import 'package:openastroara/screens/simple/phone_sheet.dart';
import 'package:openastroara/state/app_shell_state.dart';
import 'package:openastroara/state/settings/settings_nav.dart';
import 'package:openastroara/widgets/status_indicator.dart' show StatusDot;

import 'fake_rig.dart';
import 'looks.dart';
import 'old_readings_rig.dart';
import 'way_in.dart';

/// #2502 — Monitor while the first read of a device failed or is not in: all is
/// well only when the devices said so.

/// With a plan that runs, Monitor says "All good".
const _running = <String, Object?>{
  '/api/v1/sequences': {
    'items': [
      {'id': 'run', 'name': 'Horsehead', 'current_run_state': 'running'},
    ],
    'has_more': false,
  },
  '/api/v1/sequences/run/state': {
    'sequence_id': 'run',
    'run_id': 'r1',
    'state': 'running',
    'current_target_name': 'Horsehead Nebula',
    'frames_captured': 3,
  },
};

Finder _said(String words) => find.descendant(
  of: find.byKey(const Key('simple-monitor')),
  matching: find.textContaining(words),
);

Future<void> _openMonitor(WidgetTester tester, Look look) async {
  if (look == Look.full) {
    expect(await follow(tester, look, const Way(['Monitor'], shows: '#simple-monitor')), isNull);
  } else {
    await tapInPhoneMenu(tester, 'companion-section-monitor');
  }
  await settle(tester);
}

void main() {
  setUpAll(prepareLooks);

  for (final look in [Look.phone, Look.full]) {
    for (final (device, name) in [
      ('safety', 'Safety monitor'),
      ('weather', 'Weather'),
      ('mount', 'Mount'),
    ]) {
      testWidgets('${look.title}: Monitor names the $device whose first read failed, until it answers', (tester) async {
        final link = RigLink();
        final rig = FakeRig(_running)..silent.add(devicePath(device));
        final shell = await showLook(tester, look, rig, socket: link.call);
        await _openMonitor(tester, look);
        // Riverpod reads again for about half a minute, and then no more.
        for (var i = 0; i < 8; i++) {
          expect(_said('$name does not answer'), findsOneWidget, reason: '$i');
          expect(_said('last known reading'), findsNothing);
          expect(_said('All good'), findsNothing);
          await passTime(tester, link, const Duration(seconds: 10));
        }
        rig.silent.clear();
        await passTime(tester, link, const Duration(seconds: 20));
        expect(_said('does not answer'), findsNothing);
        expect(_said('All good'), findsOneWidget);
        await closeLook(tester, shell);
      });
    }

    for (final (device, name) in [('safety', 'Safety monitor'), ('weather', 'Weather')]) {
      testWidgets('${look.title}: Monitor says that it reads the $device until the first read is in', (tester) async {
        final link = RigLink();
        final answer = Completer<void>();
        final rig = FakeRig(_running)..slowReads[devicePath(device)] = answer.future;
        final shell = await showLook(tester, look, rig, socket: link.call);
        await _openMonitor(tester, look);
        expect(_said('$name · Reading…'), findsOneWidget);
        expect(_said('All good'), findsNothing);
        answer.complete();
        await settle(tester);
        expect(_said('Reading…'), findsNothing);
        expect(_said('All good'), findsOneWidget);
        await closeLook(tester, shell);
      });
    }

    testWidgets('${look.title}: with no plan Monitor calls no rig ready whose safety monitor does not answer', (tester) async {
      final link = RigLink();
      final rig = FakeRig()..silent.add(devicePath('safety'));
      final shell = await showLook(tester, look, rig, socket: link.call);
      await _openMonitor(tester, look);
      expect(_said('Safety monitor does not answer'), findsOneWidget);
      expect(_said('Rig ready'), findsNothing);
      await closeLook(tester, shell);
    });

    testWidgets('${look.title}: a rig with no safety monitor and no weather station is all good', (tester) async {
      final link = RigLink();
      final rig = FakeRig(_running);
      rig.answers
        ..remove(devicePath('safety'))
        ..remove(devicePath('weather'));
      final shell = await showLook(tester, look, rig, socket: link.call);
      await _openMonitor(tester, look);
      expect(_said('All good'), findsOneWidget);
      await closeLook(tester, shell);
    });
  }

  for (final (silent, lastKnown) in [('focuser', false), ('camera', true)]) {
    testWidgets('sideways the camera temperature is last known with a silent $silent: $lastKnown', (tester) async {
      final link = RigLink();
      final rig = FakeRig(answersWith({'camera': {'ccd_temperature': -10.0}}));
      final shell = await showLook(tester, Look.phone, rig, size: const Size(844, 390), socket: link.call);
      await _openMonitor(tester, Look.phone);
      rig.silent.add(devicePath(silent));
      await passTime(tester, link, const Duration(seconds: 70));
      final camera = find.byKey(const Key('simple-monitor-fact-camera'));
      expect(camera, findsOneWidget);
      expect(
        find.descendant(of: camera, matching: find.text('Last known')),
        lastKnown ? findsOneWidget : findsNothing,
      );
      await closeLook(tester, shell);
    });
  }

  for (final device in ['mount', 'guider']) {
    testWidgets('a $device that connects has a ring in the header of its window', (tester) async {
      final link = RigLink();
      final rig = FakeRig({
        devicePath(device): {
          ...rigAnswers()[devicePath(device)]! as Map<String, Object?>,
          'state': 'connecting',
        },
      });
      final shell = await showLook(tester, Look.phone, rig, socket: link.call);
      shell.read(selectedSettingsPanelProvider.notifier).select('eq.$device');
      shell.read(selectedTabIndexProvider.notifier).select(kOptionsTabIndex);
      await settle(tester);
      final dot = find.descendant(of: find.byType(PhoneSheetHeader), matching: find.byType(StatusDot));
      expect(tester.widget<StatusDot>(dot).ring, isTrue);
      await closeLook(tester, shell);
    });
  }
}
