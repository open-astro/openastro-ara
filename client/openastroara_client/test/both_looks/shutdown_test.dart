import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:openastroara/screens/launch_profile_screen.dart';
import 'package:openastroara/state/last_place_state.dart';
import 'package:openastroara/state/launch_gate_state.dart';
import 'package:openastroara/state/shutdown_state.dart';
import 'package:openastroara/state/simple_mode_state.dart';
import 'package:openastroara/widgets/emergency_stop_button.dart';
import 'package:openastroara/widgets/switch_look.dart';

import 'fake_rig.dart';
import 'looks.dart';
import 'way_in.dart';

const _start = '/api/v1/end-night';
const _statusPath = '/api/v1/end-night/status';

/// Shutting down and restarting the rig's computer, in both looks: the same
/// place, the same window, the same words.

Map<String, Object?> _run(
  String state,
  Map<String, String> steps, {
  bool cancellable = true,
  bool cancelRequested = false,
}) => {
  'state': state,
  'run_id': 'r1',
  'cancellable': cancellable,
  'cancel_requested': cancelRequested,
  'steps': [
    for (final MapEntry(:key, :value) in steps.entries)
      {'id': key, 'state': value, 'detail': null},
  ],
  'host_actions': ['shut_down', 'restart'],
};

Map<String, String> _steps({
  String warm = 'pending',
  String last = 'pending',
  bool restart = false,
}) => {
  'abort_run': 'done',
  'stop_guiding': 'done',
  'stop_tracking': 'done',
  'disconnect_devices': 'done',
  'warm_cooler': warm,
  'disconnect_camera': last == 'pending' ? 'pending' : 'done',
  'notify': last == 'pending' ? 'pending' : 'done',
  if (restart) 'host_restart': last else 'host_poweroff': last,
};

FakeRig _rig([Map<String, Object?> changes = const {}]) => FakeRig(changes)
  ..replies[_start] = _run('running', _steps(warm: 'running'));

Finder _in(Finder what) => find.descendant(
  of: find.byKey(const Key('shutdown-window')),
  matching: what,
);

Future<void> _open(WidgetTester tester) async {
  await tester.tap(find.byKey(const Key('shutdown-button')));
  await settle(tester);
}

Future<void> _press(WidgetTester tester, String key) async {
  await tester.ensureVisible(find.byKey(Key(key)));
  await tester.pump();
  await tester.tap(find.byKey(Key(key)));
  await settle(tester);
}

/// The rig says that its computer goes down now.
void _goDown(RigLink link, {bool restart = false}) =>
    link.send('end_night.progress', {
      'run_id': 'r1',
      'state': 'running',
      'step': restart ? 'host_restart' : 'host_poweroff',
      'step_state': 'running',
      'detail': null,
      'cancellable': false,
    });

void main() {
  setUpAll(prepareLooks);

  for (final look in Look.values) {
    group(look.title, () {
      testWidgets('the power button is directly right of the gear, as big and as plain as it', (tester) async {
        final shell = await showLook(tester, look, _rig());
        final gear = tester.getRect(
          find.widgetWithIcon(IconButton, Icons.settings_outlined).first,
        );
        final power = tester.getRect(find.byKey(const Key('shutdown-button')));
        expect(power.size, gear.size);
        expect(power.width, greaterThanOrEqualTo(44));
        expect(power.center.dy, gear.center.dy);
        expect(power.left, greaterThanOrEqualTo(gear.right));
        expect(power.left - gear.right, lessThan(8));
        expect(power.right, lessThanOrEqualTo(look.size.width));
        final icons = find.byType(IconButton).hitTestable();
        for (final other in icons.evaluate()) {
          final at = tester.getRect(find.byWidget(other.widget));
          if ((at.center.dy - gear.center.dy).abs() < 1) {
            expect(at.left, lessThanOrEqualTo(power.left), reason: 'nothing stands right of it');
          }
        }
        if (look != Look.phone) {
          final switchLook = tester.getRect(find.byType(SwitchLookButton));
          expect(switchLook.right, lessThanOrEqualTo(gear.left));
        }
        final color = IconTheme.of(tester.element(find.byIcon(Icons.power_settings_new))).color;
        expect(color, IconTheme.of(tester.element(find.byIcon(Icons.settings_outlined).first)).color);
        await closeLook(tester, shell);
      });

      testWidgets('a press only asks: it names the plan and what happens, and Close sends nothing', (tester) async {
        final rig = _rig({
          '/api/v1/sequences': {
            'items': [
              {'id': 'run', 'name': 'Horsehead', 'current_run_state': 'running'},
            ],
            'has_more': false,
          },
          '/api/v1/sequences/run/state': {'sequence_id': 'run', 'run_id': 'x', 'state': 'running'},
        });
        final shell = await showLook(tester, look, rig);
        await _open(tester);
        expect(_in(find.text("Shut down the rig's computer")), findsOneWidget);
        expect(_in(find.text('The plan “Horsehead” is running. It stops now, and the rest of it is lost.')), findsOneWidget);
        expect(_in(find.textContaining('Its tracking goes off.')), findsOneWidget);
        expect(_in(find.textContaining('up to 30 minutes')), findsOneWidget);
        expect(_in(find.text("The rig's computer shuts down.")), findsOneWidget);
        expect(stopInReach(), isTrue);
        await _press(tester, 'shutdown-close');
        expect(find.byKey(const Key('shutdown-window')), findsNothing);
        expect(rig.told.where((p) => p.startsWith(_start)), isEmpty);
        await closeLook(tester, shell);
      });

      testWidgets('the mount stays where it is unless it is chosen, every time anew', (tester) async {
        final rig = _rig();
        final shell = await showLook(tester, look, rig);
        await _open(tester);
        expect(_in(find.text('The mount stays where it is. Its tracking goes off.')), findsOneWidget);
        await _press(tester, 'shutdown-mount-2');
        expect(_in(find.text('The mount moves to its park position. Its tracking goes off.')), findsOneWidget);
        expect(_in(find.text('The mount moves. Make sure that nothing is in its way.')), findsOneWidget);
        await _press(tester, 'shutdown-close');
        await _open(tester);
        expect(_in(find.text('The mount stays where it is. Its tracking goes off.')), findsOneWidget);
        await _press(tester, 'shutdown-go');
        expect(rig.sent[_start], {'mount': 'leave'});
        await closeLook(tester, shell);
      });

      testWidgets('a chosen move is sent as chosen', (tester) async {
        final rig = _rig();
        final shell = await showLook(tester, look, rig);
        await _open(tester);
        await _press(tester, 'shutdown-mount-1');
        await _press(tester, 'shutdown-go');
        expect(rig.sent[_start], {'mount': 'home'});
        await closeLook(tester, shell);
      });

      testWidgets('an older rig is never asked: it would move the mount', (tester) async {
        for (final (name, status) in <(String, Object?)>[
          ('no host_actions', {'state': 'idle', 'steps': <Object?>[]}),
          ('no End Night at all', null),
        ]) {
          final rig = _rig();
          status == null ? rig.answers.remove(_statusPath) : rig.answers[_statusPath] = status;
          final shell = await showLook(tester, look, rig);
          await _open(tester);
          expect(_in(find.textContaining("The rig's software is too old")), findsOneWidget, reason: name);
          expect(find.byKey(const Key('shutdown-go')), findsNothing, reason: name);
          expect(find.byKey(const Key('shutdown-other')), findsNothing, reason: name);
          await closeLook(tester, shell);
        }
      });

      testWidgets('Restart is a second, separate choice, and goes out as one', (tester) async {
        final rig = _rig();
        rig.replies[_start] = _run('running', _steps(restart: true, warm: 'running'));
        final shell = await showLook(tester, look, rig);
        await _open(tester);
        expect(_in(find.widgetWithText(FilledButton, 'Shut down')), findsOneWidget);
        expect(_in(find.widgetWithText(FilledButton, 'Restart')), findsNothing);
        await _press(tester, 'shutdown-other');
        expect(rig.told.where((p) => p.startsWith(_start)), isEmpty);
        expect(_in(find.text("Restart the rig's computer")), findsOneWidget);
        expect(_in(find.text("The rig's computer shuts down.")), findsNothing);
        expect(_in(find.widgetWithText(FilledButton, 'Shut down')), findsNothing);
        await _press(tester, 'shutdown-go');
        expect(rig.sent[_start], {'mount': 'leave', 'restart_host': true});
        expect(_in(find.text('Restarting')), findsOneWidget);
        await closeLook(tester, shell);
      });

      testWidgets('a rig without the restart helper offers none', (tester) async {
        final shell = await showLook(tester, look, _rig({
          _statusPath: {'state': 'idle', 'steps': <Object?>[], 'host_actions': ['shut_down']},
        }));
        await _open(tester);
        expect(find.byKey(const Key('shutdown-go')), findsOneWidget);
        expect(find.byKey(const Key('shutdown-other')), findsNothing);
        await closeLook(tester, shell);
      });

      testWidgets('the steps show as they happen; closed, the button says that it goes on', (tester) async {
        final link = RigLink();
        final rig = _rig();
        final shell = await showLook(tester, look, rig, socket: link.call);
        await _open(tester);
        await _press(tester, 'shutdown-go');
        Finder row(String id, String word) => find.descendant(
          of: find.byKey(Key('shutdown-step-$id')),
          matching: find.text(word),
        );
        expect(row('stop_tracking', 'done'), findsOneWidget);
        expect(row('warm_cooler', 'now'), findsOneWidget);
        expect(stopInReach(), isTrue);
        await _press(tester, 'shutdown-close');
        expect(find.byKey(const Key('shutdown-window')), findsNothing);
        expect(find.byKey(const Key('shutdown-going')), findsOneWidget);
        expect(find.byTooltip(RegExp('^Shutting down')), findsOneWidget);
        expect(rig.told.where((p) => p.endsWith('/cancel')), isEmpty);
        link.send('end_night.progress', {
          'run_id': 'r1', 'state': 'running', 'step': 'warm_cooler',
          'step_state': 'done', 'detail': null, 'cancellable': true,
        });
        await settle(tester);
        await _open(tester);
        expect(row('warm_cooler', 'done'), findsOneWidget);
        await closeLook(tester, shell);
      });

      testWidgets('Cancel is there until the computer goes down', (tester) async {
        final link = RigLink();
        final rig = _rig();
        rig.replies['$_start/cancel'] = _run('running', _steps(warm: 'running'), cancelRequested: true);
        final shell = await showLook(tester, look, rig, socket: link.call);
        await _open(tester);
        await _press(tester, 'shutdown-go');
        await _press(tester, 'shutdown-cancel');
        expect(rig.told, contains('$_start/cancel'));
        expect(_in(find.text('It stops after the step it is at.')), findsOneWidget);
        _goDown(link);
        await settle(tester);
        expect(find.byKey(const Key('shutdown-cancel')), findsNothing);
        expect(_in(find.text('Do not switch the power off yet.')), findsOneWidget);
        await closeLook(tester, shell);
      });

      testWidgets('off the network is not yet off: only later may the power go, and nothing cries wolf', (tester) async {
        final link = RigLink();
        final shell = await showLook(tester, look, _rig(), socket: link.call);
        await _open(tester);
        await _press(tester, 'shutdown-go');
        _goDown(link);
        await settle(tester);
        link.drop();
        await settle(tester);
        await tester.pump(const Duration(seconds: 60));
        expect(_in(find.text('Do not switch the power off yet.')), findsOneWidget);
        expect(find.text('You can switch the power off'), findsNothing);
        expect(find.textContaining('Connect to your rig'), findsNothing);
        expect(find.text('Rig not connected'), findsNothing);
        await tester.pump(const Duration(seconds: 40));
        await settle(tester);
        expect(_in(find.text('You can switch the power off')), findsOneWidget);
        expect(_in(find.text('Do not switch the power off yet.')), findsNothing);
        await closeLook(tester, shell);
      });

      testWidgets('a rig that restarts is waited for, and is back by itself', (tester) async {
        final link = RigLink();
        final rig = _rig();
        rig.replies[_start] = _run('running', _steps(restart: true, warm: 'running'));
        final shell = await showLook(tester, look, rig, socket: link.call);
        await _open(tester);
        await _press(tester, 'shutdown-other');
        await _press(tester, 'shutdown-go');
        _goDown(link, restart: true);
        await settle(tester);
        link.drop();
        await settle(tester);
        await tester.pump(const Duration(seconds: 100));
        expect(_in(find.textContaining('is restarting')), findsOneWidget);
        expect(find.text('You can switch the power off'), findsNothing);
        link.comeBack();
        await tester.pump(const Duration(seconds: 15));
        await settle(tester);
        expect(_in(find.text('The rig is back')), findsOneWidget);
        await closeLook(tester, shell);
      });

      testWidgets('a rig that comes back did not shut down', (tester) async {
        final link = RigLink();
        final shell = await showLook(tester, look, _rig(), socket: link.call);
        await _open(tester);
        await _press(tester, 'shutdown-go');
        _goDown(link);
        await settle(tester);
        link.drop();
        await settle(tester);
        await tester.pump(const Duration(seconds: 30));
        link.comeBack();
        await tester.pump(const Duration(seconds: 15));
        await settle(tester);
        expect(_in(find.text('The rig did not shut down')), findsOneWidget);
        await closeLook(tester, shell);
      });

      testWidgets('a mount that was not at rest keeps the computer on, and the window says why', (tester) async {
        final link = RigLink();
        final rig = _rig();
        final shell = await showLook(tester, look, rig, socket: link.call);
        await _open(tester);
        await _press(tester, 'shutdown-go');
        await _press(tester, 'shutdown-close');
        for (final (step, at, state) in [
          ('stop_tracking', 'failed', 'running'),
          (null, null, 'stopped'),
        ]) {
          link.send('end_night.progress', {
            'run_id': 'r1', 'state': state, 'step': step, 'step_state': at,
            'detail': null, 'cancellable': false,
          });
        }
        await settle(tester);
        expect(_in(find.text("The rig's computer stays on")), findsOneWidget);
        expect(_in(find.textContaining('did not confirm that its tracking is off')), findsOneWidget);
        await closeLook(tester, shell);
      });

      testWidgets('a camera that did not warm up is named again when the power may go', (tester) async {
        for (final warmed in [false, true]) {
          final link = RigLink();
          final shell = await showLook(tester, look, _rig(), socket: link.call);
          await _open(tester);
          await _press(tester, 'shutdown-go');
          link.send('end_night.progress', {
            'run_id': 'r1', 'state': 'running', 'step': 'warm_cooler',
            'step_state': warmed ? 'done' : 'failed', 'detail': null, 'cancellable': true,
          });
          _goDown(link);
          await settle(tester);
          link.drop();
          await settle(tester);
          final cold = _in(find.textContaining('It may still be cold.'));
          expect(_in(find.textContaining('has left the network')), findsOneWidget);
          expect(cold, warmed ? findsNothing : findsOneWidget);
          await tester.pump(const Duration(seconds: 100));
          await settle(tester);
          expect(_in(find.text('You can switch the power off')), findsOneWidget);
          expect(cold, warmed ? findsNothing : findsOneWidget);
          await closeLook(tester, shell);
        }
      });

      testWidgets('a mount Ara lost contact with is no mount that is not there: nothing starts', (tester) async {
        for (final state in ['error', 'connecting']) {
          final shell = await showLook(tester, look, _rig({
            '/api/v1/equipment/telescope': {'device_id': 'd', 'name': 'Mount', 'state': state},
          }));
          // The full UI says first, in a dialog, that the mount needs a person.
          final told = find.descendant(of: find.byType(Dialog), matching: find.text('Close'));
          if (told.evaluate().isNotEmpty) {
            await tester.tap(told);
            await settle(tester);
          }
          await _open(tester);
          expect(_in(find.textContaining('Ara has no contact with the mount')), findsOneWidget, reason: state);
          expect(find.byKey(const Key('shutdown-go')), findsNothing, reason: state);
          await closeLook(tester, shell);
        }
      });

      testWidgets('an event link that died unnoticed does not say that the rig is still on', (tester) async {
        final link = RigLink();
        final rig = _rig();
        final shell = await showLook(tester, look, rig, socket: link.call);
        await _open(tester);
        await _press(tester, 'shutdown-go');
        _goDown(link);
        await settle(tester);
        rig.off = true;
        await tester.pump(kShutdownStillUp + const Duration(seconds: 1));
        await settle(tester);
        expect(_in(find.textContaining('has left the network')), findsOneWidget);
        expect(_in(find.textContaining('That did not work')), findsNothing);
        await tester.pump(kShutdownHaltWait);
        await settle(tester);
        expect(_in(find.text('You can switch the power off')), findsOneWidget);
        await closeLook(tester, shell);
      });

      testWidgets('back in front, the app asks the rig whether it went down', (tester) async {
        final link = RigLink();
        final rig = _rig();
        final shell = await showLook(tester, look, rig, socket: link.call);
        await _open(tester);
        await _press(tester, 'shutdown-go');
        _goDown(link);
        await settle(tester);
        rig.answers[_statusPath] = {'state': 'idle', 'steps': <Object?>[], 'host_actions': ['shut_down']};
        tester.binding
          ..handleAppLifecycleStateChanged(AppLifecycleState.inactive)
          ..handleAppLifecycleStateChanged(AppLifecycleState.resumed);
        await settle(tester);
        expect(_in(find.text('The rig did not shut down')), findsOneWidget);
        await closeLook(tester, shell);
      });

      testWidgets('with no rig in reach the button is off, and says why', (tester) async {
        final link = RigLink();
        final shell = await showLook(tester, look, _rig(), socket: link.call);
        link.drop();
        await settle(tester);
        final button = tester.widget<IconButton>(find.byKey(const Key('shutdown-button')));
        expect(button.onPressed, isNull);
        expect(button.tooltip, 'Shut down: connect to a rig first');
        await closeLook(tester, shell);
      });

      testWidgets('Emergency Stop on the window reaches the rig, and the window makes way for what it did', (tester) async {
        final rig = _rig();
        final shell = await showLook(tester, look, rig);
        await _open(tester);
        await _press(tester, 'shutdown-go');
        final stop = _in(find.byType(EmergencyStopButton)).hitTestable();
        expect(stop, findsOneWidget);
        final hold = await tester.startGesture(tester.getCenter(stop));
        await tester.pump();
        await tester.pump(kEmergencyStopHold + const Duration(milliseconds: 100));
        await hold.up();
        await settle(tester);
        expect(rig.told, contains('/api/v1/server/emergency-stop'));
        expect(find.byKey(const Key('shutdown-window')), findsNothing);
        await closeLook(tester, shell);
      });

      testWidgets('no key meant for the page starts anything, and Escape closes', (tester) async {
        final rig = _rig();
        final shell = await showLook(tester, look, rig);
        await _open(tester);
        for (final key in [
          LogicalKeyboardKey.enter,
          LogicalKeyboardKey.arrowDown,
          LogicalKeyboardKey.enter,
          LogicalKeyboardKey.space,
        ]) {
          await tester.sendKeyEvent(key);
          await tester.pump();
        }
        expect(rig.told.where((p) => p.startsWith(_start)), isEmpty);
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await settle(tester);
        expect(find.byKey(const Key('shutdown-window')), findsNothing);
        await closeLook(tester, shell);
      });
    });
  }

  testWidgets("Android's Back closes the window, and leaves the page under it and the app alone", (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    final handled = <Object?>[];
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'SystemNavigator.setFrameworkHandlesBack') handled.add(call.arguments);
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(SystemChannels.platform, null));
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    final shell = await showLook(tester, Look.phone, _rig());

    // Over the shell alone, where Android would leave the app.
    handled.clear();
    await _open(tester);
    expect(handled, [true]);
    expect(await tester.binding.handlePopRoute(), isTrue);
    await settle(tester);
    expect(find.byKey(const Key('shutdown-window')), findsNothing);
    expect(handled, [true, false]);

    final pages = tester.state<NavigatorState>(find.byType(Navigator).first);
    unawaited(pages.push(MaterialPageRoute<void>(builder: (_) => const Text('a page'))));
    await settle(tester);
    expect(handled.last, true);
    shell.read(shutdownProvider.notifier).show();
    await settle(tester);
    expect(await tester.binding.handlePopRoute(), isTrue);
    await settle(tester);
    expect(find.byKey(const Key('shutdown-window')), findsNothing);
    expect(find.text('a page'), findsOneWidget);
    expect(handled.last, true, reason: 'the page still takes Back');
    expect(await tester.binding.handlePopRoute(), isTrue);
    await settle(tester);
    expect(find.text('a page'), findsNothing);
    await closeLook(tester, shell);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('a phone on its side shows that the choices go on below', (tester) async {
    final shell = await showLook(tester, Look.phone, _rig(), size: const Size(844, 390));
    await _open(tester);
    final bar = tester.widget<Scrollbar>(_in(find.byType(Scrollbar)));
    expect(bar.controller!.position.maxScrollExtent, greaterThan(0));
    expect(bar.thumbVisibility, isTrue);
    await closeLook(tester, shell);
  });

  testWidgets('the progress goes along when the look changes', (tester) async {
    final rig = _rig();
    final shell = await showLook(
      tester, Look.simple, rig,
      sky: const ColoredBox(color: Color(0xFF000000)),
    );
    await _open(tester);
    await _press(tester, 'shutdown-go');
    await _press(tester, 'shutdown-close');
    await shell.read(lastPlaceProvider).switchTo(
      simple: false,
      change: () => shell.read(simpleModeProvider.notifier).set(false),
    );
    await settle(tester);
    expect(shell.read(simpleModeActiveProvider), isFalse);
    expect(find.byKey(const Key('shutdown-going')), findsOneWidget);
    await _open(tester);
    expect(_in(find.text('Shutting down')), findsOneWidget);
    expect(find.byKey(const Key('shutdown-step-warm_cooler')), findsOneWidget);
    await closeLook(tester, shell);
  });

  testWidgets('Full: the app stays where it is while the rig goes down, and goes back to the profiles after it', (tester) async {
    final link = RigLink();
    final shell = await showLook(tester, Look.full, _rig(), launch: true, socket: link.call);
    shell.read(profileGatePassedProvider.notifier).pass();
    await settle(tester);
    await _open(tester);
    await _press(tester, 'shutdown-go');
    _goDown(link);
    await settle(tester);
    link.drop();
    await settle(tester);
    await tester.pump(const Duration(seconds: 100));
    await settle(tester);
    expect(find.byType(LaunchProfileScreen), findsNothing);
    expect(_in(find.text('You can switch the power off')), findsOneWidget);
    await _press(tester, 'shutdown-close');
    expect(shell.read(shutdownProvider).rigLeaves, isFalse);
    await tester.pump(rigUnreachableGrace + const Duration(seconds: 1));
    await settle(tester);
    expect(find.byType(LaunchProfileScreen), findsOneWidget);
    await closeLook(tester, shell);
  });

  for (final (locale, scale) in [(const Locale('en'), 1.0), (const Locale('pt', 'BR'), 2.0)]) {
    testWidgets('on a phone at text ${scale}x in $locale the window fits, its buttons and Stop in reach', (tester) async {
      tester.platformDispatcher.localesTestValue = [locale];
      tester.platformDispatcher.textScaleFactorTestValue = scale;
      addTearDown(tester.platformDispatcher.clearLocalesTestValue);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      // Nothing in the bottom row, which is not what this is about.
      final rig = _rig({
        '/api/v1/equipment/guider': {'device_id': 'd', 'state': 'disconnected', 'name': 'G'},
      });
      final shell = await showLook(tester, Look.phone, rig, size: const Size(360, 780), frame: false);
      await _open(tester);
      expect(tester.takeException(), isNull);
      final window = tester.getRect(find.byKey(const Key('shutdown-window')));
      expect(window.left, greaterThanOrEqualTo(0));
      expect(window.right, lessThanOrEqualTo(360));
      expect(window.bottom, lessThanOrEqualTo(780));
      for (final key in ['shutdown-go', 'shutdown-close']) {
        expect(find.byKey(Key(key)).hitTestable(), findsOneWidget, reason: key);
        expect(tester.getSize(find.byKey(Key(key))).height, greaterThanOrEqualTo(44));
      }
      expect(stopInReach(), isTrue);
      await closeLook(tester, shell);
    });
  }
}
