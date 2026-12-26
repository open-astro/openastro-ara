import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:openastroara/features/feature_list.dart';
import 'package:openastroara/state/app_locale_state.dart';

import 'fake_rig.dart';
import 'looks.dart';
import 'way_in.dart';
import '../support/equipment_events.dart';

const _mount = '/api/v1/equipment/telescope';
const _guider = '/api/v1/equipment/guider';
const _switches = '/api/v1/equipment/switch';

const _devices = ['tip:Settings', '#simple-menu-nav-Devices'];

const _why = 'It has not answered yet. Ara keeps trying and connects it by itself.';

/// [path]'s device as the rig tells of it while it tries it again by itself:
/// [state] is `error` all the time; `connecting` in a try would be the same wait.
Map<String, Object?> _waiting(String path, [String state = 'error']) => {
  ...rigAnswers()[path]! as Map<String, Object?>,
  'state': state,
  'waiting_for_device': true,
};

/// Every device: its path, its words and its row in Simple's Devices list.
const _all = [
  ('camera', 'camera', 'camera'),
  ('telescope', 'mount', 'mount'),
  ('guider', 'guider', 'guider'),
  ('focuser', 'focuser', 'focuser'),
  ('filterwheel', 'filter wheel', 'filterwheel'),
  ('rotator', 'rotator', 'rotator'),
  ('flatdevice', 'flat panel', 'flat'),
  ('switch', 'switch box', 'switch-d'),
  ('observingconditions', 'weather station', 'weather'),
  ('safetymonitor', 'safety monitor', 'safety'),
  ('dome', 'dome', 'dome'),
];

FakeRig _allWaiting() => FakeRig({
  for (final (path, _, _) in _all)
    if (path != 'switch')
      '/api/v1/equipment/$path': _waiting('/api/v1/equipment/$path'),
  _switches: _waitingSwitch(),
});

List<Object?> _waitingSwitch() => [
  {
    ...(rigAnswers()[_switches]! as List).first as Map<String, Object?>,
    'state': 'error',
    'waiting_for_device': true,
  },
];

void _changed(RigLink link, String type) =>
    link.send('equipment.state_changed', equipmentState(type));

/// Where [look] says that it waits: a button in the top bar, or, on a phone, a
/// tile under its Gear button. [_showGear] first.
Finder _chip(Look look, String words) =>
    look == Look.phone ? find.bySemanticsLabel(words) : find.byTooltip(words);

/// A phone's devices are under its Gear button.
Future<void> _showGear(WidgetTester tester, Look look) async {
  if (look != Look.phone) return;
  if (find.byKey(const Key('simple-gear-panel')).evaluate().isNotEmpty) return;
  await tester.tap(find.byKey(const Key('simple-gear-button')));
  await settle(tester);
}

/// After a boot the rig tries a device that does not answer yet again by itself,
/// such as a mount that joins its Wi-Fi late (#1901). Both looks say so in the
/// same words, and raise no alarm for it.
void main() {
  setUpAll(prepareLooks);

  for (final look in Look.values) {
    group(look.title, () {
      testWidgets('the app says that it waits for the mount, through every try, and then shows the mount', (tester) async {
        final link = RigLink();
        final rig = FakeRig({_mount: _waiting(_mount)});
        final shell = await showLook(tester, look, rig, socket: link.call);
        await _showGear(tester, look);
        for (final state in ['connecting', 'error', 'connecting']) {
          rig.answers[_mount] = _waiting(_mount, state);
          _changed(link, 'telescope');
          await settle(tester);
          expect(_chip(look, 'Waiting for the mount'), findsOneWidget, reason: state);
          expect(find.textContaining("didn't connect"), findsNothing, reason: 'nothing failed');
        }
        await tester.tap(_chip(look, 'Waiting for the mount'));
        await settle(tester);
        expect(find.text('Waiting for the mount. $_why'), findsOneWidget);
        expect(find.textContaining('Reading'), findsNothing);

        rig.answers[_mount] = rigAnswers()[_mount];
        _changed(link, 'telescope');
        await settle(tester);
        expect(find.textContaining('Waiting for the mount'), findsNothing);
        expect(_chip(look, 'Waiting for the mount'), findsNothing);
        await closeLook(tester, shell);
      });

      testWidgets('Connect works during the wait, and Stop waiting ends it', (tester) async {
        for (final (state, button, sent) in [
          ('error', 'Connect', 'reconnect'),
          ('connecting', 'Connect', 'reconnect'),
          ('error', 'Stop waiting', 'disconnect'),
          ('connecting', 'Stop waiting', 'disconnect'),
        ]) {
          final rig = FakeRig({_mount: _waiting(_mount, state)});
          final shell = await showLook(tester, look, rig);
          if (look == Look.full) {
            await tester.tap(_chip(look, 'Waiting for the mount'));
            await settle(tester);
            await tester.tap(find.byTooltip(button));
            await settle(tester);
          } else {
            final stop = button == 'Stop waiting';
            expect(
              await follow(tester, look, Way([
                ..._devices,
                if (stop) '#simple-gear-mount-more',
              ], shows: stop ? '#simple-gear-mount-stop-waiting' : '#simple-gear-mount-connect')),
              isNull,
            );
            expect(find.text('Waiting for the mount'), findsOneWidget);
            await tester.tap(find.byKey(Key('simple-gear-mount-${stop ? 'stop-waiting' : 'connect'}')));
            await settle(tester);
          }
          expect(rig.told, contains('$_mount/$sent'), reason: '$button in $state');
          await closeLook(tester, shell);
        }
      });

      testWidgets('back on the link after a restart, the app reads what the rig waits for', (tester) async {
        final link = RigLink();
        final off = {
          ...rigAnswers()[_mount]! as Map<String, Object?>,
          'state': 'disconnected',
        };
        final rig = FakeRig({_mount: off});
        final shell = await showLook(tester, look, rig, socket: link.call);
        link.drop();
        await settle(tester);
        rig.answers[_mount] = _waiting(_mount);
        rig.answers[_guider] = _waiting(_guider);
        rig.answers[_switches] = _waitingSwitch();
        link.comeBack();
        await tester.pump(const Duration(seconds: 2));
        await settle(tester);
        await _showGear(tester, look);
        for (final device in ['mount', 'guider', 'switch box']) {
          expect(_chip(look, 'Waiting for the $device'), findsOneWidget);
        }
        await closeLook(tester, shell);
      });

      testWidgets('the guider that answers at last is shown, although the rig pushes nothing for it', (tester) async {
        final rig = FakeRig({_guider: _waiting(_guider)});
        final shell = await showLook(tester, look, rig);
        await _showGear(tester, look);
        expect(_chip(look, 'Waiting for the guider'), findsOneWidget);
        rig.answers[_guider] = _waiting(_guider, 'connecting');
        await tester.pump(const Duration(seconds: 11));
        await settle(tester);
        expect(_chip(look, 'Waiting for the guider'), findsOneWidget);
        rig.answers[_guider] = rigAnswers()[_guider];
        await tester.pump(const Duration(seconds: 11));
        await settle(tester);
        expect(_chip(look, 'Waiting for the guider'), findsNothing);
        await closeLook(tester, shell);
      });

      testWidgets('a wait whose end was pushed to nobody is over by the next read', (tester) async {
        final rig = FakeRig({_mount: _waiting(_mount)});
        final shell = await showLook(tester, look, rig);
        await _showGear(tester, look);
        expect(_chip(look, 'Waiting for the mount'), findsOneWidget);
        rig.answers[_mount] = rigAnswers()[_mount];
        await tester.pump(const Duration(seconds: 16));
        await settle(tester);
        expect(_chip(look, 'Waiting for the mount'), findsNothing);
        await closeLook(tester, shell);
      });

      testWidgets('every device that the rig waits for says so on its own page', (tester) async {
        final shell = await showLook(tester, look, _allWaiting());
        for (final (_, name, _) in _all) {
          await _showGear(tester, look);
          final chip = _chip(look, 'Waiting for the $name');
          await tester.ensureVisible(chip);
          await settle(tester);
          await tester.tap(chip);
          await settle(tester);
          expect(find.text('Waiting for the $name. $_why'), findsOneWidget);
        }
        await closeLook(tester, shell);
      });

      if (look == Look.full) {
        testWidgets('Stop waiting ends the wait for the guider and for a switch box too', (tester) async {
          for (final (name, sent) in [
            ('guider', '$_guider/disconnect'),
            ('switch box', '$_switches/d/disconnect'),
          ]) {
            final rig = _allWaiting();
            final shell = await showLook(tester, look, rig);
            final chip = find.byTooltip('Waiting for the $name');
            await tester.ensureVisible(chip);
            await settle(tester);
            await tester.tap(chip);
            await settle(tester);
            await tester.tap(find.byTooltip('Stop waiting'));
            await settle(tester);
            expect(rig.told, contains(sent), reason: name);
            await closeLook(tester, shell);
          }
        });

        testWidgets('the Checklist tab waits for the mount and the camera in the same words', (tester) async {
          final shell = await showLook(tester, look, _allWaiting());
          expect(await follow(tester, look, const Way(['Checklist'], shows: 'Connect equipment')), isNull);
          expect(find.text('Waiting for the mount'), findsOneWidget);
          expect(find.text('Waiting for the camera'), findsOneWidget);
          expect(find.text('Error'), findsNothing);
          await closeLook(tester, shell);
        });
      }

      if (look != Look.full) {
        testWidgets('each row in the Devices list says so, with Connect and Stop waiting', (tester) async {
          final rig = _allWaiting();
          final shell = await showLook(tester, look, rig);
          expect(await follow(tester, look, const Way(_devices, shows: '#simple-gear')), isNull);
          for (final (path, name, row) in _all) {
            expect(find.text('Waiting for the $name'), findsOneWidget);
            expect(find.byKey(Key('simple-gear-$row-connect')), findsOneWidget, reason: name);
            for (final key in ['simple-gear-$row-more', 'simple-gear-$row-stop-waiting']) {
              await tester.ensureVisible(find.byKey(Key(key)));
              await settle(tester);
              await tester.tap(find.byKey(Key(key)));
              await settle(tester);
            }
            expect(rig.told.last, startsWith('/api/v1/equipment/$path'), reason: name);
            expect(rig.told.last, endsWith('disconnect'), reason: name);
          }
          await closeLook(tester, shell);
        });
      }

      testWidgets('it says so in Portuguese too', (tester) async {
        final shell = await showLook(tester, look, FakeRig({_mount: _waiting(_mount)}));
        shell.read(appLocaleProvider.notifier).set(const Locale('pt', 'BR'));
        await settle(tester);
        await _showGear(tester, look);
        await tester.tap(_chip(look, 'Aguardando a montagem'));
        await settle(tester);
        expect(
          find.text('Aguardando a montagem. Ainda não respondeu. O Ara continua tentando e conecta sozinho.'),
          findsOneWidget,
        );
        await closeLook(tester, shell);
      });
    });
  }
}
