import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:openastroara/features/feature_list.dart';
import 'package:openastroara/screens/app_shell.dart';
import 'package:openastroara/screens/launch_profile_screen.dart';
import 'package:openastroara/state/alarm/alarm_sound_state.dart';
import 'package:openastroara/state/alarm/safety_alarm_state.dart';
import 'package:openastroara/state/last_place_state.dart';
import 'package:openastroara/state/launch_gate_state.dart';
import 'package:openastroara/state/settings/notifications_settings_state.dart';
import 'package:openastroara/state/simple_mode_state.dart';
import 'package:openastroara/widgets/emergency_stop_button.dart';
import 'package:openastroara/widgets/safety_alarm.dart';

import '../support/section_load.dart';
import 'fake_rig.dart';
import 'looks.dart';
import 'way_in.dart';

/// A rig whose arrows may move the mount: nothing guides and no plan runs.
FakeRig _freeRig() => FakeRig({
  '/api/v1/equipment/guider': {
    'device_id': 'd',
    'state': 'connected',
    'name': 'OpenAstro Guider',
    'runtime': {'state': 'idle'},
  },
});

/// A device that can't play a sound, such as a computer that lacks GStreamer's
/// "base" plugins.
class _NoSound implements SafetyAlarmPlayer {
  _NoSound([this.problem = AlarmSoundProblem.noBasePlugins]);
  final AlarmSoundProblem problem;
  @override
  Future<void> playLoop(String assetPath) async =>
      throw AlarmSoundMissing(problem);
  @override
  Future<void> stop() async {}
  @override
  void dispose() {}
}

const _moveAxis = '/api/v1/equipment/telescope/moveaxis';

Finder _stopOnAlarm() => find.descendant(
  of: find.byType(SafetyAlarm),
  matching: find.byType(EmergencyStopButton),
);

/// Keys that start, stop or open something on a page of one look or the other.
Future<void> _typeAway(WidgetTester tester) async {
  for (final arrow in [
    LogicalKeyboardKey.arrowDown,
    LogicalKeyboardKey.arrowUp,
    LogicalKeyboardKey.arrowLeft,
    LogicalKeyboardKey.arrowRight,
  ]) {
    for (final press in [LogicalKeyboardKey.enter, LogicalKeyboardKey.space]) {
      await tester.sendKeyEvent(arrow);
      await tester.pump();
      await tester.sendKeyEvent(press);
      await tester.pump();
    }
  }
  for (final key in [LogicalKeyboardKey.delete, LogicalKeyboardKey.escape]) {
    await tester.sendKeyEvent(key);
    await tester.pump();
  }
  for (final key in [
    LogicalKeyboardKey.keyR,
    LogicalKeyboardKey.keyK,
    LogicalKeyboardKey.comma,
    LogicalKeyboardKey.period,
    LogicalKeyboardKey.period,
  ]) {
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(key);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await settle(tester);
  }
}

/// The alarm is up and the keyboard is on it, not on the page under it.
void _expectKeyboardOnAlarm(String at) {
  expect(find.text('SAFETY ALERT').hitTestable(), findsOneWidget, reason: at);
  final focused = FocusManager.instance.primaryFocus;
  expect(
    find.descendant(
      of: find.byType(SafetyAlarm),
      matching: find.byElementPredicate((e) => e == focused?.context),
    ),
    findsOneWidget,
    reason: '$at: the keyboard is on $focused',
  );
}

void main() {
  setUpAll(prepareLooks);

  testWidgets('Full: Silence works after the rig link dropped for 15 s', (
    tester,
  ) async {
    final link = RigLink();
    final shell = await showLook(
      tester,
      Look.full,
      FakeRig(),
      launch: true,
      socket: link.call,
    );
    expect(find.byType(AppShell), findsOneWidget);

    link.send('safety.unsafe', {
      'reasons': ['wind over the limit'],
    });
    await settle(tester);
    expect(find.text('SAFETY ALERT'), findsOneWidget);

    link.drop();
    await tester.pump(const Duration(seconds: 16));
    await settle(tester);
    // Standard stays where it was, under the Connect card (ADR 0027 gap 1).
    expect(find.byType(AppShell), findsOneWidget);
    expect(find.byKey(const Key('simple-rig-card')), findsOneWidget);
    expect(find.text('SAFETY ALERT'), findsOneWidget);

    await tester.tap(find.text('Silence alarm'));
    await settle(tester);
    expect(tester.takeException(), isNull);
    expect(find.text('SAFETY ALERT'), findsNothing);
    await closeLook(tester, shell);
  });

  testWidgets('Full: the alarm shows on the start screens too', (tester) async {
    final link = RigLink();
    final shell = await showLook(
      tester,
      Look.full,
      FakeRig(),
      launch: true,
      socket: link.call,
    );
    shell.read(profileGatePassedProvider.notifier).reset();
    await settle(tester);
    expect(find.byType(LaunchProfileScreen), findsOneWidget);
    link.send('safety.unsafe');
    await settle(tester);
    expect(find.text('SAFETY ALERT').hitTestable(), findsOneWidget);
    await tester.tap(find.text('Silence alarm'));
    await settle(tester);
    expect(find.text('SAFETY ALERT'), findsNothing);
    await closeLook(tester, shell);
  });

  for (final look in Look.values) {
    testWidgets('${look.title}: the alarm has an Emergency Stop of its own', (
      tester,
    ) async {
      final link = RigLink();
      final rig = FakeRig();
      final shell = await showLook(tester, look, rig, socket: link.call);
      link.send('safety.unsafe');
      await settle(tester);
      expect(find.text('SAFETY ALERT'), findsOneWidget);

      final press = await tester.startGesture(tester.getCenter(_stopOnAlarm()));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(rig.told, isNot(contains('/api/v1/server/emergency-stop')));
      await tester.pump(const Duration(milliseconds: 1100));
      await press.up();
      await settle(tester);
      expect(
        rig.told.where((p) => p == '/api/v1/server/emergency-stop'),
        hasLength(1),
      );
      expect(
        find.text('SAFETY ALERT'),
        findsNothing,
        reason: 'what the stop did must be readable',
      );
      await closeLook(tester, shell);
    });
  }
  for (final look in Look.values) {
    testWidgets('${look.title}: an alarm that can make no sound says why', (
      tester,
    ) async {
      final link = RigLink();
      final shell = await showLook(tester, look, FakeRig(), socket: link.call);
      shell.read(safetyAlarmProvider.notifier).playerFactory = _NoSound.new;
      const why =
          "No alarm sound. Install GStreamer's base plugins on this computer.";
      link.send('safety.unsafe');
      await settle(tester);
      expect(find.text(why), findsNothing);
      await tester.pump(const Duration(seconds: 6));
      await settle(tester);
      expect(shell.read(safetyAlarmProvider).ringing, isTrue);
      expect(find.text('SAFETY ALERT').hitTestable(), findsOneWidget);
      expect(find.text(why).hitTestable(), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.tap(find.text('Silence alarm'));
      await settle(tester);
      await closeLook(tester, shell);
    });
  }

  for (final look in Look.values) {
    testWidgets('${look.title}: with Sound alert off the alarm keeps an earlier reason to itself', (
      tester,
    ) async {
      final link = RigLink();
      final shell = await showLook(tester, look, FakeRig(), socket: link.call);
      await tester.runAsync(
        () => loadSection(shell, notificationsSettingsProvider, 'notifications'),
      );
      await shell
          .read(alarmSoundProblemProvider.notifier)
          .ring(() async => throw const AlarmSoundMissing(AlarmSoundProblem.noOutput));
      link.send('safety.unsafe');
      await settle(tester);
      expect(find.textContaining('No alarm sound').hitTestable(), findsOneWidget);
      shell.read(notificationsSettingsProvider.notifier).setSoundAlert(false);
      await settle(tester);
      expect(find.text('SAFETY ALERT').hitTestable(), findsOneWidget);
      expect(find.textContaining('No alarm sound'), findsNothing);
      await tester.tap(find.text('Silence alarm'));
      await settle(tester);
      await closeLook(tester, shell);
    });
  }

  testWidgets('Simple on a phone: a silent alarm says that it still vibrates', (
    tester,
  ) async {
    final link = RigLink();
    final shell = await showLook(
      tester,
      Look.phone,
      FakeRig(),
      socket: link.call,
    );
    shell.read(safetyAlarmProvider.notifier).playerFactory = () =>
        _NoSound(AlarmSoundProblem.failed);
    const sounds =
        'This phone sounds and vibrates. '
        'Keep the app open, the screen on and the volume up.';
    const vibrates =
        'This phone vibrates. '
        'Keep the app open and the screen on.';
    link.send('safety.unsafe');
    await settle(tester);
    expect(find.text(sounds), findsOneWidget);
    await tester.pump(const Duration(seconds: 6));
    await settle(tester);
    expect(
      find.text('No alarm sound. This device could not play it.').hitTestable(),
      findsOneWidget,
    );
    expect(find.text(vibrates).hitTestable(), findsOneWidget);
    expect(find.text(sounds), findsNothing);
    await tester.tap(find.text('Silence alarm'));
    await settle(tester);
    await closeLook(tester, shell);
  });

  testWidgets('Simple: the alarm ends a mount move held with an arrow key', (
    tester,
  ) async {
    final link = RigLink();
    final rig = _freeRig();
    final shell = await showLook(tester, Look.simple, rig, socket: link.call);
    expect(
      await follow(
        tester,
        Look.simple,
        const Way([
          'tip:Settings',
          '#simple-menu-nav-Devices',
          '#simple-menu-nav-Mount',
        ], shows: '#simple-mount-pad-n'),
      ),
      isNull,
    );
    // A press on the pad gives it the keyboard.
    await tester.tap(find.byKey(const Key('simple-mount-pad-n')));
    await settle(tester);
    rig.told.clear();
    await tester.sendKeyDownEvent(LogicalKeyboardKey.arrowUp);
    await settle(tester);
    expect(rig.told, contains(_moveAxis), reason: 'the mount moves');

    link.send('safety.unsafe');
    await settle(tester);
    expect(find.text('SAFETY ALERT'), findsOneWidget);
    rig.told.clear();
    await tester.sendKeyUpEvent(LogicalKeyboardKey.arrowUp);
    await tester.pump(const Duration(seconds: 5));
    expect(rig.told, isNot(contains(_moveAxis)), reason: 'nothing renews it');
    await closeLook(tester, shell);
  });

  testWidgets('Full: the alarm ends a mount move held with the mouse', (
    tester,
  ) async {
    final link = RigLink();
    final rig = _freeRig();
    final shell = await showLook(tester, Look.full, rig, socket: link.call);
    expect(
      await follow(
        tester,
        Look.full,
        const Way(['tip:Mount'], shows: '#mount_pad_hint'),
      ),
      isNull,
    );
    final arrow = await tester.startGesture(
      tester.getCenter(find.byIcon(Icons.north)),
    );
    await settle(tester);
    expect(rig.told, contains(_moveAxis), reason: 'the mount moves');

    link.send('safety.unsafe');
    await settle(tester);
    rig.told.clear();
    await tester.pump(const Duration(seconds: 5));
    expect(rig.told, isNot(contains(_moveAxis)), reason: 'nothing renews it');
    await arrow.up();
    await closeLook(tester, shell);
  });

  for (final look in [Look.simple, Look.full]) {
    testWidgets('${look.title}: a key typed as the alarm comes up leaves it', (
      tester,
    ) async {
      final link = RigLink();
      final shell = await showLook(tester, look, FakeRig(), socket: link.call);
      link.send('safety.unsafe');
      await settle(tester);
      for (final key in [LogicalKeyboardKey.space, LogicalKeyboardKey.enter]) {
        await tester.sendKeyEvent(key);
        await tester.pump();
      }
      expect(find.text('SAFETY ALERT'), findsOneWidget);
      expect(shell.read(safetyAlarmProvider).pending, isTrue);

      // Meant: Tab goes to Silence first.
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await settle(tester);
      expect(find.text('SAFETY ALERT'), findsNothing);
      await closeLook(tester, shell);
    });

    testWidgets('${look.title}: the alarm waits for a stop held on it', (
      tester,
    ) async {
      final link = RigLink();
      final rig = FakeRig();
      final shell = await showLook(tester, look, rig, socket: link.call);
      link.send('safety.unsafe');
      await settle(tester);

      // Let go early: the alarm goes then, and nothing was sent.
      var press = await tester.startGesture(tester.getCenter(_stopOnAlarm()));
      await tester.pump(const Duration(milliseconds: 500));
      link.send('safety.safe');
      await settle(tester);
      expect(find.text('SAFETY ALERT'), findsOneWidget);
      await press.up();
      await settle(tester);
      expect(find.text('SAFETY ALERT'), findsNothing);
      expect(rig.told, isNot(contains('/api/v1/server/emergency-stop')));

      // Held to the end: the stop goes out.
      link.send('safety.unsafe');
      await settle(tester);
      press = await tester.startGesture(tester.getCenter(_stopOnAlarm()));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 1500));
      link.send('safety.safe');
      await settle(tester);
      await tester.pump(const Duration(seconds: 1));
      await press.up();
      await settle(tester);
      expect(
        rig.told.where((p) => p == '/api/v1/server/emergency-stop'),
        hasLength(1),
      );
      expect(find.text('SAFETY ALERT'), findsNothing);
      expect(tester.takeException(), isNull);
      await closeLook(tester, shell);
    });
  }

  for (final look in Look.values) {
    testWidgets('${look.title}: a shell that opens under the alarm leaves it the keyboard', (
      tester,
    ) async {
      final link = RigLink();
      final rig = FakeRig();
      final shell = await showLook(tester, look, rig, launch: true, socket: link.call);
      shell.read(profileGatePassedProvider.notifier).reset();
      await settle(tester);
      link.send('safety.unsafe');
      await settle(tester);
      _expectKeyboardOnAlarm('on the start screens');
      shell.read(profileGatePassedProvider.notifier).pass();
      await settle(tester);
      rig.told.clear();
      _expectKeyboardOnAlarm('in the shell');
      await _typeAway(tester);
      expect(rig.told, isEmpty);
      _expectKeyboardOnAlarm('after the keys');
      await closeLook(tester, shell);
    });
  }

  testWidgets('the alarm keeps the keyboard when the look changes under it', (
    tester,
  ) async {
    final link = RigLink();
    final rig = FakeRig();
    final shell = await showLook(tester, Look.full, rig, launch: true, socket: link.call);
    link.send('safety.unsafe');
    await settle(tester);
    for (final simple in [true, false]) {
      await shell
          .read(lastPlaceProvider)
          .switchTo(
            simple: simple,
            change: () => shell.read(simpleModeProvider.notifier).set(simple),
          );
      await settle(tester);
      expect(shell.read(simpleModeActiveProvider), simple);
      _expectKeyboardOnAlarm('simple: $simple');
      rig.told.clear();
      await _typeAway(tester);
      expect(rig.told, isEmpty);
      _expectKeyboardOnAlarm('simple: $simple, after the keys');
    }
    await closeLook(tester, shell);
  });
}
