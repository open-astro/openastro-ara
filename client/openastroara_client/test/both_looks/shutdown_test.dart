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
import 'package:openastroara/state/software_state.dart' show rigAwayProvider;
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
  int? warmMinutes,
  bool shutDownHost = true,
  List<String> hostActions = const ['shut_down', 'restart'],
}) => {
  'state': state,
  'run_id': 'r1',
  'shut_down_host': shutDownHost,
  'cancellable': cancellable,
  'cancel_requested': cancelRequested,
  'steps': [
    for (final MapEntry(:key, :value) in steps.entries)
      {'id': key, 'state': value, 'detail': null},
  ],
  'host_actions': hostActions,
  'warm_minutes_left': ?warmMinutes,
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

/// [word] on the row of a step.
Finder _row(String id, String word) => find.descendant(
  of: find.byKey(Key('shutdown-step-$id')),
  matching: find.text(word),
);

/// The buttons that turn the window into another choice for the computer.
final _choices = find.byWidgetPredicate((w) => '${w.key}'.contains('shutdown-instead-'));

Finder _in(Finder what) => find.descendant(
  of: find.byKey(const Key('shutdown-window')),
  matching: what,
);

Future<void> _open(WidgetTester tester) async {
  await tester.tap(find.byKey(const Key('shutdown-button')));
  await settle(tester);
}

/// The part of the window with [key]. Sideways its Close is the header's ×.
Finder _at(String key) {
  final part = find.byKey(Key(key));
  return key == 'shutdown-close' && part.evaluate().isEmpty
      ? _in(find.byKey(const Key('phone-sheet-close')))
      : part;
}

Future<void> _press(WidgetTester tester, String key) async {
  await tester.ensureVisible(_at(key));
  await tester.pump();
  await tester.tap(_at(key));
  await settle(tester);
}

/// Two presses on the same spot, as fast as cold fingers do it. The button that
/// took the place of the first may be wider: [also] are pressed just as fast.
Future<void> _pressTwice(WidgetTester tester, String key, {List<String> also = const []}) async {
  final at = tester.getCenter(find.byKey(Key(key)));
  await tester.tapAt(at);
  for (var i = 0; i < 9; i++) {
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pump(const Duration(milliseconds: 10));
  }
  await tester.tapAt(at);
  for (final other in also) {
    await tester.tap(_at(other));
  }
  await settle(tester);
}

/// Standard says first, in a dialog, that a device needs a person.
Future<void> _closeDialog(WidgetTester tester) async {
  final told = find.descendant(of: find.byType(Dialog), matching: find.text('Close'));
  if (told.evaluate().isEmpty) return;
  await tester.tap(told);
  await settle(tester);
}

/// [answer] of the rig for a device, with [changes] in its [part].
Map<String, Object?> _device(String path, String part, Map<String, Object?> changes) {
  final answer = rigAnswers()[path]! as Map<String, Object?>;
  return {
    path: {
      ...answer,
      part: {...answer[part]! as Map<String, Object?>, ...changes},
    },
  };
}

/// How bright [color] is in Night mode, which keeps only red.
double _atNight(Color color) =>
    color.r * 0.30 + color.g * 0.59 + color.b * 0.11;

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
          expect(_choices, findsNothing, reason: name);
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
        await _press(tester, 'shutdown-instead-restart');
        expect(rig.told.where((p) => p.startsWith(_start)), isEmpty);
        expect(_in(find.text("Restart the rig's computer")), findsOneWidget);
        expect(_in(find.text("The rig's computer shuts down.")), findsNothing);
        expect(_in(find.widgetWithText(FilledButton, 'Shut down')), findsNothing);
        await _press(tester, 'shutdown-go');
        expect(rig.sent[_start], {'mount': 'leave', 'restart_host': true});
        expect(_in(find.text('Restarting')), findsOneWidget);
        await closeLook(tester, shell);
      });

      testWidgets('Keep the computer on is a separate choice, sends shut_down_host false and never the power step', (tester) async {
        final link = RigLink();
        final rig = _rig();
        rig.replies[_start] = _run('running', _steps(warm: 'running'), shutDownHost: false);
        final shell = await showLook(tester, look, rig, socket: link.call);
        await _open(tester);
        expect(_in(find.widgetWithText(FilledButton, 'Shut down')), findsOneWidget, reason: 'still the first choice');
        await _press(tester, 'shutdown-instead-keepOn');
        expect(rig.told.where((p) => p.startsWith(_start)), isEmpty);
        expect(find.descendant(of: find.byKey(const Key('shutdown-title')), matching: find.text('End the night'), matchRoot: true), findsOneWidget);
        expect(_in(find.text("The rig's computer stays on.")), findsOneWidget);
        expect(_in(find.text("The rig's computer shuts down.")), findsNothing);
        expect(_in(find.text('The mount stays where it is. Its tracking goes off.')), findsOneWidget);
        // Back and forth between all three.
        await _press(tester, 'shutdown-instead-shutDown');
        expect(_in(find.text("Shut down the rig's computer")), findsOneWidget);
        await _press(tester, 'shutdown-instead-keepOn');
        await _press(tester, 'shutdown-go');
        expect(rig.sent[_start], {'mount': 'leave', 'shut_down_host': false});
        expect(_in(find.text('Ending the night')), findsOneWidget);
        expect(find.byKey(const Key('shutdown-step-warm_cooler')), findsOneWidget);
        expect(find.byKey(const Key('shutdown-step-host_poweroff')), findsNothing);
        await _press(tester, 'shutdown-close');
        expect(find.byTooltip(RegExp('^Ending the night')), findsOneWidget);

        rig.answers[_statusPath] = _run('complete', _steps(warm: 'done', last: 'skipped'), cancellable: false, shutDownHost: false);
        link.send('end_night.progress', {
          'run_id': 'r1', 'state': 'complete', 'step': null,
          'step_state': null, 'detail': null, 'cancellable': false,
        });
        await settle(tester);
        expect(_in(find.text('The rig is done for the night')), findsOneWidget);
        expect(_in(find.text("The rig's computer is still on. Before you cut its power, shut it down with Ara's power button.")), findsOneWidget);
        expect(_in(find.text('Put the cover on the telescope and switch the mount off.')), findsOneWidget);
        expect(find.textContaining('You can switch the power off'), findsNothing);
        expect(find.byKey(const Key('shutdown-step-host_poweroff')), findsNothing);
        await _press(tester, 'shutdown-close');
        await _open(tester);
        expect(_in(find.text("Shut down the rig's computer")), findsOneWidget, reason: 'chosen anew every time');
        await closeLook(tester, shell);
      });

      testWidgets('a camera that stayed cold is named when the computer stays on', (tester) async {
        for (final warmed in [false, true]) {
          final link = RigLink();
          final rig = _rig();
          rig.replies[_start] = _run('running', _steps(warm: 'running'), shutDownHost: false);
          final shell = await showLook(tester, look, rig, socket: link.call);
          await _open(tester);
          await _press(tester, 'shutdown-instead-keepOn');
          await _press(tester, 'shutdown-go');
          for (final (step, at, state) in [
            ('warm_cooler', warmed ? 'done' : 'failed', 'running'),
            (null, null, 'complete'),
          ]) {
            link.send('end_night.progress', {
              'run_id': 'r1', 'state': state, 'step': step, 'step_state': at,
              'detail': null, 'cancellable': false,
            });
          }
          await settle(tester);
          expect(_in(find.text('The rig is done for the night')), findsOneWidget);
          expect(_in(find.textContaining('It may still be cold.')), warmed ? findsNothing : findsOneWidget);
          await closeLook(tester, shell);
        }
      });

      testWidgets('with the computer kept on, a lost link is a lost rig, and the window says what goes on', (tester) async {
        final link = RigLink();
        final rig = _rig();
        rig.replies[_start] = _run('running', _steps(warm: 'running'), shutDownHost: false);
        final shell = await showLook(tester, look, rig, socket: link.call);
        await _open(tester);
        await _press(tester, 'shutdown-instead-keepOn');
        await _press(tester, 'shutdown-go');
        link.drop();
        await settle(tester);
        expect(_in(find.textContaining('and its computer stays on')), findsOneWidget);
        expect(find.byKey(const Key('shutdown-cancel')), findsNothing);
        expect(shell.read(rigAwayProvider), isNull);
        await tester.pump(const Duration(seconds: 200));
        await settle(tester);
        expect(find.textContaining('switch the power off'), findsNothing);
        await closeLook(tester, shell);
      });

      testWidgets('ended early with the computer kept on, the window does not call that news', (tester) async {
        final link = RigLink();
        final rig = _rig();
        rig.replies[_start] = _run('running', _steps(warm: 'running'), shutDownHost: false);
        final shell = await showLook(tester, look, rig, socket: link.call);
        await _open(tester);
        await _press(tester, 'shutdown-instead-keepOn');
        await _press(tester, 'shutdown-go');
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
        expect(_in(find.text('Not every step was done')), findsOneWidget);
        expect(_in(find.text("The rig's computer stays on")), findsNothing);
        expect(_in(find.textContaining('did not confirm that its tracking is off')), findsOneWidget);
        await closeLook(tester, shell);
      });

      testWidgets('a rig that started again before its end was heard says that nobody knows it', (tester) async {
        final link = RigLink();
        final rig = _rig();
        rig.replies[_start] = _run('running', _steps(warm: 'running'), shutDownHost: false);
        final shell = await showLook(tester, look, rig, socket: link.call);
        await _open(tester);
        await _press(tester, 'shutdown-instead-keepOn');
        await _press(tester, 'shutdown-go');
        link.drop();
        await settle(tester);
        link.comeBack();
        await tester.pump(const Duration(seconds: 15));
        await settle(tester);
        expect(_in(find.text('The rig started again')), findsOneWidget);
        expect(_in(find.textContaining('Check the mount and the camera.')), findsOneWidget);
        await closeLook(tester, shell);
      });

      testWidgets('a rig that can neither shut down nor restart still ends the night, and says why there is no more', (tester) async {
        final rig = _rig({
          _statusPath: {'state': 'idle', 'steps': <Object?>[], 'host_actions': <Object?>[]},
        });
        rig.replies[_start] = _run('running', _steps(warm: 'running'), shutDownHost: false);
        final shell = await showLook(tester, look, rig);
        await _open(tester);
        expect(_in(find.textContaining('cannot be shut down from the app')), findsOneWidget);
        expect(_choices, findsNothing);
        await _press(tester, 'shutdown-go');
        expect(rig.sent[_start], {'mount': 'leave', 'shut_down_host': false});
        await closeLook(tester, shell);
      });

      testWidgets('a rig that Ara cannot shut down is not told at the end to shut down with the power button', (tester) async {
        for (final can in [<String>[], ['restart']]) {
          final link = RigLink();
          final rig = _rig({
            _statusPath: {'state': 'idle', 'steps': <Object?>[], 'host_actions': can},
          });
          rig.replies[_start] = _run('running', _steps(warm: 'running'), shutDownHost: false, hostActions: can);
          final shell = await showLook(tester, look, rig, socket: link.call);
          await _open(tester);
          if (can.isNotEmpty) await _press(tester, 'shutdown-instead-keepOn');
          await _press(tester, 'shutdown-go');
          link.send('end_night.progress', {
            'run_id': 'r1', 'state': 'complete', 'step': null,
            'step_state': null, 'detail': null, 'cancellable': false,
          });
          await settle(tester);
          expect(_in(find.text('The rig is done for the night')), findsOneWidget, reason: '$can');
          expect(_in(find.textContaining('Before you cut its power')), findsNothing, reason: '$can');
          expect(_in(find.textContaining('still on, and Ara cannot shut it down')), findsOneWidget, reason: '$can');
          expect(_in(find.textContaining('Do not cut its power while it runs.')), findsOneWidget, reason: '$can');
          expect(_in(find.textContaining("Update the rig's software, or install it again.")), findsOneWidget, reason: '$can');
          await closeLook(tester, shell);
        }
      });

      testWidgets('when the power may go, the window says to cover the scope and switch the mount off', (tester) async {
        final link = RigLink();
        final shell = await showLook(tester, look, _rig(), socket: link.call);
        await _open(tester);
        await _press(tester, 'shutdown-go');
        final cover = _in(find.text('Put the cover on the telescope and switch the mount off.'));
        _goDown(link);
        await settle(tester);
        link.drop();
        await settle(tester);
        expect(cover, findsNothing, reason: 'not before the power may go');
        await tester.pump(const Duration(seconds: 100));
        await settle(tester);
        expect(_in(find.text('You can switch the power off')), findsOneWidget);
        expect(cover, findsOneWidget);
        await closeLook(tester, shell);
      });

      testWidgets('a rig without the restart helper offers none', (tester) async {
        final shell = await showLook(tester, look, _rig({
          _statusPath: {'state': 'idle', 'steps': <Object?>[], 'host_actions': ['shut_down']},
        }));
        await _open(tester);
        expect(find.byKey(const Key('shutdown-go')), findsOneWidget);
        expect(find.byKey(const Key('shutdown-instead-restart')), findsNothing);
        await closeLook(tester, shell);
      });

      testWidgets('the steps show as they happen; closed, the button says that it goes on', (tester) async {
        final link = RigLink();
        final rig = _rig();
        final shell = await showLook(tester, look, rig, socket: link.call);
        await _open(tester);
        await _press(tester, 'shutdown-go');
        expect(_row('stop_tracking', 'done'), findsOneWidget);
        expect(_row('warm_cooler', 'now −10 °C'), findsOneWidget);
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
        expect(_row('warm_cooler', 'done'), findsOneWidget);
        await closeLook(tester, shell);
      });

      testWidgets('while the camera warms, the step shows its temperature and the time left', (tester) async {
        final link = RigLink();
        final rig = _rig();
        rig.replies[_start] = _run('running', _steps(warm: 'running'), warmMinutes: 12);
        final shell = await showLook(tester, look, rig, socket: link.call);
        await _open(tester);
        await _press(tester, 'shutdown-go');
        expect(_row('warm_cooler', 'now −10 °C, about 12 min'), findsOneWidget);
        expect(_in(find.textContaining('°C')), findsOneWidget, reason: 'on that step only');

        // A minute later: the rig says that something changed, and not what.
        rig.answers.addAll(_device('/api/v1/equipment/camera', 'runtime', {'ccd_temperature': -8.6}));
        rig.answers[_statusPath] = _run('running', _steps(warm: 'running'), warmMinutes: 11);
        link.send('end_night.progress', {
          'run_id': 'r1', 'state': 'running', 'step': null,
          'step_state': null, 'detail': null, 'cancellable': true,
        });
        await settle(tester);
        expect(_row('warm_cooler', 'now −10 °C, about 11 min'), findsOneWidget);
        await tester.pump(const Duration(seconds: 16));
        await settle(tester);
        expect(_row('warm_cooler', 'now −8.6 °C, about 11 min'), findsOneWidget);
        await closeLook(tester, shell);
      });

      testWidgets('an older rig without the field shows the temperature only', (tester) async {
        final shell = await showLook(tester, look, _rig());
        await _open(tester);
        await _press(tester, 'shutdown-go');
        expect(_row('warm_cooler', 'now −10 °C'), findsOneWidget);
        expect(_in(find.textContaining('about')), findsNothing);
        await closeLook(tester, shell);
      });

      testWidgets('a camera with no reading, or a lost link, leaves the plain word: no old numbers', (tester) async {
        final link = RigLink();
        final rig = _rig(_device('/api/v1/equipment/camera', 'runtime', {'ccd_temperature': null}));
        rig.replies[_start] = _run('running', _steps(warm: 'running'), warmMinutes: 12);
        final blind = await showLook(tester, look, rig);
        await _open(tester);
        await _press(tester, 'shutdown-go');
        expect(_row('warm_cooler', 'now'), findsOneWidget);
        await closeLook(tester, blind);

        final other = _rig();
        other.replies[_start] = _run('running', _steps(warm: 'running'), warmMinutes: 12);
        final shell = await showLook(tester, look, other, socket: link.call);
        await _open(tester);
        await _press(tester, 'shutdown-go');
        expect(_row('warm_cooler', 'now −10 °C, about 12 min'), findsOneWidget);
        link.drop();
        await settle(tester);
        expect(_row('warm_cooler', 'now'), findsOneWidget);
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
        await _press(tester, 'shutdown-instead-restart');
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
          await _closeDialog(tester);
          await _open(tester);
          expect(_in(find.textContaining('Ara has no contact with the mount')), findsOneWidget, reason: state);
          expect(find.byKey(const Key('shutdown-go')), findsNothing, reason: state);
          await closeLook(tester, shell);
        }
      });

      testWidgets('a mount that Ara still waits for after a boot keeps the computer on, and the window says how to end that', (tester) async {
        for (final state in ['error', 'connecting']) {
          final shell = await showLook(tester, look, _rig({
            '/api/v1/equipment/telescope': {'device_id': 'd', 'name': 'Mount', 'state': state, 'waiting_for_device': true},
          }));
          await _open(tester);
          expect(_in(find.textContaining('press “Stop waiting”')), findsOneWidget, reason: state);
          expect(find.byKey(const Key('shutdown-go')), findsNothing, reason: state);
          await closeLook(tester, shell);
        }
      });

      testWidgets('with no contact with the mount, a night with the computer kept on is not told that it goes off later', (tester) async {
        for (final waiting in [false, true]) {
          final shell = await showLook(tester, look, _rig({
            _statusPath: {'state': 'idle', 'steps': <Object?>[], 'host_actions': <Object?>[]},
            '/api/v1/equipment/telescope': {'device_id': 'd', 'name': 'Mount', 'state': 'error', 'waiting_for_device': waiting},
          }));
          if (!waiting) await _closeDialog(tester);
          await _open(tester);
          expect(_in(find.text('End the night')), findsOneWidget, reason: '$waiting');
          expect(_in(find.textContaining('Nothing can start here until the mount')), findsOneWidget, reason: '$waiting');
          expect(_in(find.textContaining('computer stays on')), findsNothing, reason: '$waiting');
          await closeLook(tester, shell);
        }
      });

      testWidgets('a camera Ara lost contact with may still be cold: the window says so before the start', (tester) async {
        for (final state in ['error', 'connecting']) {
          final rig = _rig({
            '/api/v1/equipment/camera': {'device_id': 'd', 'name': 'ASI2600MC', 'state': state},
          });
          final shell = await showLook(tester, look, rig);
          await _closeDialog(tester);
          await _open(tester);
          expect(_in(find.textContaining('Ara has no contact with the camera')), findsOneWidget, reason: state);
          expect(_in(find.textContaining('up to 30 minutes')), findsNothing, reason: state);
          expect(find.byKey(const Key('shutdown-go')), findsOneWidget, reason: 'the camera keeps nothing on');
          await closeLook(tester, shell);
        }
      });

      testWidgets('only what ends the night warms the camera: the list for a restart says so', (tester) async {
        final cold = _device('/api/v1/equipment/camera', 'runtime', {'cooler_on': true});
        final lost = {
          '/api/v1/equipment/camera': {'device_id': 'd', 'name': 'ASI2600MC', 'state': 'error'},
        };
        final warms = _in(find.textContaining('up to 30 minutes'));
        final stays = _in(find.textContaining('The camera is not warmed up before a restart.'));
        final cannot = _in(find.textContaining('cannot warm it up'));
        for (final (camera, word) in [(cold, warms), (lost, cannot)]) {
          final shell = await showLook(tester, look, _rig(camera));
          await _closeDialog(tester);
          await _open(tester);
          expect(word, findsOneWidget);
          expect(stays, findsNothing);
          await _press(tester, 'shutdown-instead-restart');
          expect(word, findsNothing);
          expect(stays, camera == cold ? findsOneWidget : findsNothing);
          await _press(tester, 'shutdown-instead-keepOn');
          expect(word, findsOneWidget);
          await closeLook(tester, shell);
        }
      });

      testWidgets('a parked mount is offered no move', (tester) async {
        final rig = _rig(_device('/api/v1/equipment/telescope', 'runtime', {'parked': true, 'tracking': false}));
        final shell = await showLook(tester, look, rig);
        await _open(tester);
        expect(_in(find.text('The mount is parked and stays parked.')), findsOneWidget);
        expect(find.byKey(const Key('shutdown-mount-0')), findsNothing);
        await _press(tester, 'shutdown-go');
        expect(rig.sent[_start], {'mount': 'leave'});
        await closeLook(tester, shell);
      });

      testWidgets('a move the mount cannot make cannot be chosen, and the window says so', (tester) async {
        for (final (option, can) in [(1, 'can_find_home'), (2, 'can_park')]) {
          final rig = _rig(_device('/api/v1/equipment/telescope', 'capabilities', {can: false}));
          final shell = await showLook(tester, look, rig);
          await _open(tester);
          // Sideways the choices share one row, and the line under them names it.
          if (look == Look.simple) {
            final name = option == 1 ? 'Home' : 'Park';
            expect(_in(find.text('$name: This mount cannot do that.')), findsOneWidget, reason: can);
          } else {
            final row = find.byKey(Key('shutdown-mount-$option'));
            expect(find.descendant(of: row, matching: find.text('This mount cannot do that.')), findsOneWidget, reason: can);
          }
          expect(_in(find.textContaining('This mount cannot do that.')), findsOneWidget, reason: can);
          await _press(tester, 'shutdown-mount-$option');
          expect(_in(find.text('The mount stays where it is. Its tracking goes off.')), findsOneWidget, reason: can);
          await _press(tester, 'shutdown-go');
          expect(rig.sent[_start], {'mount': 'leave'}, reason: can);
          await closeLook(tester, shell);
        }
      });

      testWidgets('in Night mode the chosen mount option is no darker than the others', (tester) async {
        final shell = await showLook(tester, look, _rig());
        await _open(tester);
        Color drawn(int option) {
          final choice = find.byKey(Key('shutdown-mount-$option'));
          // Sideways the choices are words side by side.
          if (look == Look.simple) {
            return tester.widget<Text>(find.descendant(of: choice, matching: find.byType(Text))).style!.color!;
          }
          Color? color;
          expect(
            find.descendant(
              of: choice,
              matching: find.byWidgetPredicate((w) => w is Radio),
            ),
            paints..something((method, args) {
              if (method != #drawCircle) return false;
              color = (args[2] as Paint).color;
              // The first one is its background, which shows nothing.
              return color!.a > 0;
            }),
          );
          return color!;
        }

        expect(_atNight(drawn(0)), greaterThanOrEqualTo(_atNight(drawn(1))));
        await closeLook(tester, shell);
      });

      testWidgets('a double press opens the window, and starts one shutdown that stays in view', (tester) async {
        final rig = _rig();
        final shell = await showLook(tester, look, rig);
        await _pressTwice(tester, 'shutdown-button');
        expect(find.byKey(const Key('shutdown-window')), findsOneWidget);
        await tester.ensureVisible(find.byKey(const Key('shutdown-go')));
        await _pressTwice(tester, 'shutdown-go', also: ['shutdown-cancel', 'shutdown-close']);
        expect(rig.told.where((p) => p.startsWith(_start)), [_start], reason: 'one start, and no cancel');
        expect(_in(find.text('Shutting down')), findsOneWidget);
        // A press that is meant counts again.
        await _press(tester, 'shutdown-close');
        expect(find.byKey(const Key('shutdown-window')), findsNothing);
        await closeLook(tester, shell);
      });

      testWidgets('a double press in the window chooses nothing that was not pressed', (tester) async {
        for (final scale in [1.0, if (look == Look.phone) 2.0]) {
          tester.platformDispatcher.textScaleFactorTestValue = scale;
          addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
          for (final (press, mount, then) in [
            ('shutdown-instead-restart', 'leave', {'restart_host': true}),
            ('shutdown-instead-keepOn', 'leave', {'shut_down_host': false}),
            ('shutdown-mount-0', 'leave', <String, Object?>{}),
            ('shutdown-mount-1', 'home', <String, Object?>{}),
            ('shutdown-mount-2', 'park', <String, Object?>{}),
          ]) {
            // Nothing in the bottom row, which is not what this is about.
            final rig = _rig({
              '/api/v1/equipment/guider': {'device_id': 'd', 'state': 'disconnected', 'name': 'G'},
            });
            final shell = await showLook(tester, look, rig, frame: false);
            await _open(tester);
            await tester.pump(const Duration(seconds: 1));
            await tester.ensureVisible(find.byKey(Key(press)));
            await tester.pump();
            await _pressTwice(tester, press);
            expect(rig.told, isNot(contains(_start)), reason: '$press at $scale starts nothing');
            await tester.pump(const Duration(seconds: 1));
            await _press(tester, 'shutdown-go');
            expect(rig.sent[_start], {'mount': mount, ...then}, reason: '$press at $scale');
            await closeLook(tester, shell);
          }
        }
      });

      testWidgets('a start whose answer was lost shows the steps, and no failure', (tester) async {
        final rig = _rig();
        rig.lost[_start] = () =>
            rig.answers[_statusPath] = _run('running', _steps(warm: 'running'));
        final shell = await showLook(tester, look, rig);
        await _open(tester);
        await _press(tester, 'shutdown-go');
        expect(_in(find.text('Shutting down')), findsOneWidget);
        expect(_in(find.textContaining('That did not work')), findsNothing);
        await closeLook(tester, shell);
      });

      testWidgets('without a link to the rig there is no Cancel that could not reach it', (tester) async {
        final link = RigLink();
        final shell = await showLook(tester, look, _rig(), socket: link.call);
        await _open(tester);
        await _press(tester, 'shutdown-go');
        expect(find.byKey(const Key('shutdown-cancel')), findsOneWidget);
        link.drop();
        await settle(tester);
        expect(find.byKey(const Key('shutdown-cancel')), findsNothing);
        expect(_in(find.textContaining('Ara has no contact with the rig now.')), findsOneWidget);
        await closeLook(tester, shell);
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
        final stops = find.byType(EmergencyStopButton);
        // Sideways it is in the bar's corner, beside the window.
        final stop = (look == Look.simple ? stops : _in(stops)).hitTestable();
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
        await settle(tester);
        expect(rig.told.where((p) => p.startsWith(_start)), isEmpty);
        expect(_in(find.text("Shut down the rig's computer")), findsOneWidget);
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

  testWidgets("Android's back swipe is the same Back: the window first, then the page", (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    Future<void> swipe() async {
      Future<void> tell(String method, [Map<String, Object?>? at]) =>
          tester.binding.defaultBinaryMessenger.handlePlatformMessage(
            'flutter/backgesture',
            const StandardMethodCodec().encodeMethodCall(MethodCall(method, at)),
            (_) {},
          );
      Map<String, Object?> at(double progress) => {
        'touchOffset': [5.0, 300.0],
        'progress': progress,
        'swipeEdge': 0,
      };
      await tell('startBackGesture', at(0));
      await tester.pump();
      await tell('updateBackGestureProgress', at(0.6));
      await tester.pump();
      await tell('commitBackGesture');
      await settle(tester);
      await settle(tester);
    }

    final shell = await showLook(tester, Look.phone, _rig());
    final pages = tester.state<NavigatorState>(find.byType(Navigator).first);
    unawaited(pages.push(MaterialPageRoute<void>(builder: (_) => const Text('a page'))));
    await settle(tester);
    await settle(tester);
    shell.read(shutdownProvider.notifier).show();
    await settle(tester);
    await swipe();
    expect(find.byKey(const Key('shutdown-window')), findsNothing);
    expect(find.text('a page'), findsOneWidget);
    await swipe();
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

  testWidgets('a phone on its side shows the start of what the window says next, not its end', (tester) async {
    final link = RigLink();
    final rig = _rig();
    rig.replies[_start] = _run('running', _steps(warm: 'running'), shutDownHost: false);
    final shell = await showLook(tester, Look.phone, rig, size: const Size(844, 390), socket: link.call);
    double scrolled() => tester.widget<Scrollbar>(_in(find.byType(Scrollbar))).controller!.offset;
    await _open(tester);
    await _press(tester, 'shutdown-instead-keepOn');
    expect(scrolled(), greaterThan(0), reason: 'the choice is at the end');
    await _press(tester, 'shutdown-go');
    expect(scrolled(), 0);
    link.send('end_night.progress', {
      'run_id': 'r1', 'state': 'complete', 'step': null,
      'step_state': null, 'detail': null, 'cancellable': false,
    });
    await settle(tester);
    expect(_in(find.textContaining("The rig's computer is still on.")).hitTestable(), findsOneWidget);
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

  testWidgets('Standard: the app stays where it is while the rig goes down, and offers the Connect card after it', (tester) async {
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
    expect(find.byKey(const Key('simple-rig-card')), findsNothing);
    await _press(tester, 'shutdown-close');
    expect(shell.read(shutdownProvider).rigLeaves, isFalse);
    await tester.pump(const Duration(seconds: 100));
    await settle(tester);
    expect(find.byType(LaunchProfileScreen), findsNothing);
    expect(find.byKey(const Key('simple-rig-card')), findsOneWidget);
    await closeLook(tester, shell);
  });

  for (final (locale, scale, size) in [
    (const Locale('en'), 1.0, const Size(360, 780)),
    (const Locale('pt', 'BR'), 1.0, const Size(360, 780)),
    (const Locale('pt', 'BR'), 2.0, const Size(360, 780)),
    (const Locale('en'), 1.0, const Size(780, 360)),
    (const Locale('pt', 'BR'), 1.0, const Size(780, 360)),
    (const Locale('pt', 'BR'), 2.0, const Size(780, 360)),
  ]) {
    testWidgets('on a phone of ${size.width.round()} px at text ${scale}x in $locale the choices for the computer fit', (tester) async {
      tester.platformDispatcher.localesTestValue = [locale];
      tester.platformDispatcher.textScaleFactorTestValue = scale;
      addTearDown(tester.platformDispatcher.clearLocalesTestValue);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      // Nothing in the bottom row, which is not what this is about.
      final rig = _rig({
        '/api/v1/equipment/guider': {'device_id': 'd', 'state': 'disconnected', 'name': 'G'},
      });
      final shell = await showLook(tester, Look.phone, rig, size: size, frame: false);
      await _open(tester);
      for (final choice in ['keepOn', 'restart', 'shutDown']) {
        final button = find.byKey(Key('shutdown-instead-$choice'));
        await tester.ensureVisible(button);
        await tester.pump();
        expect(tester.takeException(), isNull);
        final window = tester.getRect(find.byKey(const Key('shutdown-window')));
        expect(tester.getSize(button).height, greaterThanOrEqualTo(44));
        expect(tester.getRect(button).left, greaterThan(window.left));
        expect(tester.getRect(button).right, lessThan(window.right));
        await _press(tester, 'shutdown-instead-$choice');
        expect(find.byKey(const Key('shutdown-go')).hitTestable(), findsOneWidget);
        expect(stopInReach(), isTrue);
      }
      await closeLook(tester, shell);
    });
  }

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

  for (final (locale, scale, size) in [
    (const Locale('en'), 1.0, const Size(360, 780)),
    (const Locale('pt', 'BR'), 1.0, const Size(360, 780)),
    (const Locale('pt', 'BR'), 2.0, const Size(360, 780)),
    (const Locale('pt', 'BR'), 1.0, const Size(780, 360)),
    (const Locale('pt', 'BR'), 2.0, const Size(780, 360)),
  ]) {
    testWidgets('on a phone of ${size.width.round()} px at text ${scale}x in $locale the warming camera fits its row', (tester) async {
      tester.platformDispatcher.localesTestValue = [locale];
      tester.platformDispatcher.textScaleFactorTestValue = scale;
      addTearDown(tester.platformDispatcher.clearLocalesTestValue);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final rig = _rig({
        ..._device('/api/v1/equipment/camera', 'runtime', {'ccd_temperature': -18.4}),
        // Nothing in the bottom row, which is not what this is about.
        '/api/v1/equipment/guider': {'device_id': 'd', 'state': 'disconnected', 'name': 'G'},
      });
      rig.replies[_start] = _run('running', _steps(warm: 'running'), warmMinutes: 28);
      final shell = await showLook(tester, Look.phone, rig, size: size, frame: false);
      await _open(tester);
      await _press(tester, 'shutdown-go');
      expect(tester.takeException(), isNull);
      final window = tester.getRect(find.byKey(const Key('shutdown-window')));
      final word = _row('warm_cooler', locale.languageCode == 'pt' ? 'agora −18,4 °C, cerca de 28 min' : 'now −18.4 °C, about 28 min');
      await tester.ensureVisible(word);
      await tester.pump();
      final at = tester.getRect(word);
      expect(at.left, greaterThan(window.left));
      expect(at.right, lessThan(window.right));
      double nameHeight(String id) => tester.getSize(find.descendant(
        of: find.byKey(Key('shutdown-step-$id')),
        matching: find.byType(Text),
      ).first).height;
      expect(nameHeight('warm_cooler'), nameHeight('abort_run'), reason: 'its name stays on one line');
      expect(find.byKey(const Key('shutdown-cancel')).hitTestable(), findsOneWidget);
      expect(stopInReach(), isTrue);
      await closeLook(tester, shell);
    });
  }
}
