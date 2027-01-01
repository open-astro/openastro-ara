import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:openastroara/features/feature_list.dart' show Way;
import 'package:openastroara/models/server.dart';
import 'package:openastroara/state/app_shell_state.dart';
import 'package:openastroara/state/guider/guide_darks_state.dart';
import 'package:openastroara/state/saved_server_state.dart';
import 'package:openastroara/state/settings/settings_nav.dart';

import 'fake_rig.dart';
import 'looks.dart';
import 'old_readings_rig.dart';
import 'way_in.dart';

/// #2502 — after a change of rig nothing shows the state of the rig before.

const _other = AraServer(hostname: 'other.test', port: 5555);

/// What each device's page says while its reading is fresh.
const _said = {'safety': 'Safe', 'camera': 'Cooler', 'mount': 'Tracking'};

Finder _windowed(Look look, String device, String word) => look == Look.full
    ? find.text(word)
    : find.descendant(of: find.byKey(Key('simple-device-$device')), matching: find.text(word));

Future<ProviderContainer> _show(WidgetTester tester, Look look, FakeRig rig, RigLink first, RigLink second) =>
    showLook(
      tester,
      look,
      rig,
      socket: (uri, headers) => (uri.host == _other.hostname ? second : first)(uri, headers),
      // Its first read throws when the rig changes again at once, a fault of its own.
      overrides: [guideDarksApiProvider.overrideWithValue(null)],
    );

Future<void> _open(WidgetTester tester, ProviderContainer shell, String device) async {
  shell.read(selectedSettingsPanelProvider.notifier).select('eq.$device');
  shell.read(selectedTabIndexProvider.notifier).select(kOptionsTabIndex);
  await settle(tester);
}

void _change(ProviderContainer shell) =>
    shell.read(savedServersProvider.notifier).state = const AsyncData([_other]);

void main() {
  setUpAll(prepareLooks);

  for (final look in [Look.phone, Look.full]) {
    testWidgets('${look.title}: failed first reads of another rig show no state of the rig before', (tester) async {
      for (final MapEntry(key: device, value: word) in _said.entries) {
        final (first, second, rig) = (RigLink(), RigLink(), FakeRig());
        final shell = await _show(tester, look, rig, first, second);
        await _open(tester, shell, device);
        final said = _windowed(look, device, word);
        expect(said, findsWidgets, reason: device);
        rig.silent.add(devicePath(device));
        _change(shell);
        await tester.pump();
        for (var s = 0; s < 40; s += 2) {
          if (s % 10 == 0) second.send('heartbeat');
          await tester.pump(const Duration(seconds: 2));
          expect(said, findsNothing, reason: '$device after $s s');
        }
        expect(
          find.textContaining(look == Look.full ? "Couldn't read" : 'read failed'),
          findsWidgets,
          reason: device,
        );
        await closeLook(tester, shell);
      }
    });

    testWidgets('${look.title}: a slow first read of another rig shows no state until it is in', (tester) async {
      for (final MapEntry(key: device, value: word) in _said.entries) {
        final (first, second, rig) = (RigLink(), RigLink(), FakeRig());
        final shell = await _show(tester, look, rig, first, second);
        await _open(tester, shell, device);
        final said = _windowed(look, device, word);
        expect(said, findsWidgets, reason: device);
        final answered = Completer<void>();
        rig.slowReads[devicePath(device)] = answered.future;
        _change(shell);
        await tester.pump();
        await tester.pump(const Duration(seconds: 3));
        expect(said, findsNothing, reason: device);
        if (look == Look.phone) expect(find.text('Reading…'), findsWidgets, reason: device);
        // A Park there would go to the new rig.
        expect(find.byKey(const Key('simple-mount-park-parked')), findsNothing);
        expect(find.widgetWithText(OutlinedButton, 'Park'), findsNothing);
        rig.slowReads.clear();
        answered.complete();
        await settle(tester);
        await tester.pump(const Duration(seconds: 1));
        expect(said, findsWidgets, reason: device);
        await closeLook(tester, shell);
      }
    });
  }

  testWidgets('Full: the device pages of another rig do not have the text typed for the rig before', (tester) async {
    for (final (device, label) in [('mount', 'RA (h, JNow)'), ('focuser', 'Target')]) {
      final (first, second, rig) = (RigLink(), RigLink(), FakeRig());
      final shell = await _show(tester, Look.full, rig, first, second);
      await _open(tester, shell, device);
      final field = find.widgetWithText(TextField, label, skipOffstage: false);
      await tester.ensureVisible(field);
      await tester.enterText(field, '12');
      final answered = Completer<void>();
      rig.slowReads[devicePath(device)] = answered.future;
      _change(shell);
      await tester.pump();
      await tester.pump(const Duration(seconds: 3));
      rig.slowReads.clear();
      answered.complete();
      await settle(tester);
      await tester.pump(const Duration(seconds: 1));
      expect(tester.widget<TextField>(field).controller!.text, isNot('12'), reason: device);
      await closeLook(tester, shell);
    }
  });

  for (final look in [Look.phone, Look.full]) {
    testWidgets('${look.title}: failed reads of the rig before are no failure of a slow new rig', (tester) async {
      for (final device in ['safety', 'switch', 'monitor']) {
        final (first, second, rig) = (RigLink(), RigLink(), FakeRig());
        final path = devicePath(device == 'monitor' ? 'safety' : device);
        final shell = await _show(tester, look, rig, first, second);
        if (device != 'monitor') {
          await _open(tester, shell, device);
        } else if (look == Look.full) {
          expect(await follow(tester, look, const Way(['Monitor'], shows: '#simple-monitor')), isNull);
        } else {
          await tapInPhoneMenu(tester, 'companion-section-monitor');
        }
        final failed = find.textContaining(RegExp("Couldn't read|read failed|does not answer"));
        rig.silent.add(path);
        await passTime(tester, first, const Duration(seconds: 70));
        expect(failed, findsWidgets, reason: device);
        final answered = Completer<void>();
        rig.slowReads[path] = answered.future;
        rig.silent.clear();
        _change(shell);
        await tester.pump();
        await tester.pump(const Duration(seconds: 3));
        expect(failed, findsNothing, reason: device);
        rig.slowReads.clear();
        answered.complete();
        await settle(tester);
        await tester.pump(const Duration(seconds: 1));
        await closeLook(tester, shell);
      }
    });
  }

  for (final (how, fails) in [('fail', true), ('are slow', false)]) {
    testWidgets('no Guiding line of the rig before while the guider reads of another rig $how', (tester) async {
      final (first, second, rig) = (RigLink(), RigLink(), FakeRig());
      final shell = await _show(tester, Look.phone, rig, first, second);
      final line = find.textContaining('Guiding').hitTestable();
      expect(line, findsWidgets);
      final answered = Completer<void>();
      if (fails) {
        rig.silent.add(devicePath('guider'));
      } else {
        rig.slowReads[devicePath('guider')] = answered.future;
      }
      _change(shell);
      await tester.pump();
      // Past the second a line stays up at least, and before a slow read is given up.
      await tester.pump(const Duration(seconds: 3));
      expect(line, findsNothing);
      rig.silent.clear();
      rig.slowReads.clear();
      answered.complete();
      await passTime(tester, second, const Duration(seconds: 30));
      expect(line, findsWidgets);
      await closeLook(tester, shell);
    });
  }

  testWidgets('an ordinary refresh keeps the state on show while it reads', (tester) async {
    for (final MapEntry(key: device, value: word) in _said.entries) {
      final link = RigLink();
      final rig = FakeRig();
      final shell = await showLook(tester, Look.phone, rig, socket: link.call);
      await _open(tester, shell, device);
      final said = _windowed(Look.phone, device, word);
      final answered = Completer<void>();
      rig.slowReads[devicePath(device)] = answered.future;
      final before = rig.asked.where((p) => p == devicePath(device)).length;
      await passTime(tester, link, const Duration(seconds: 20));
      expect(rig.asked.where((p) => p == devicePath(device)).length, greaterThan(before));
      expect(said, findsWidgets, reason: device);
      answered.complete();
      await settle(tester);
      expect(said, findsWidgets, reason: device);
      await closeLook(tester, shell);
    }
  });
}
