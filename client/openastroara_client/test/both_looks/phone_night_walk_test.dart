import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:openastroara/state/simple_messages_state.dart';
import 'package:openastroara/state/sky_atlas/planetarium_selection_state.dart';

import 'fake_rig.dart';
import 'looks.dart';
import 'way_in.dart';

/// A whole night is set up on a phone in one go (#1776): Focus, Polar align,
/// the Guider, then a target from the sky and Plan's start. Each start reaches
/// the rig, and STOP can be pressed at every step.

const _autofocus = '/api/v1/autofocus/state';
const _telescope = '/api/v1/equipment/telescope';
const _polar = '/api/v1/equipment/polaralign';
const _guider = '/api/v1/equipment/guider';
const _sequences = '/api/v1/sequences';

/// M 42, high in the sky.
const _m42 = PlanetariumSelection(
  name: 'M 42',
  kind: 'Neb',
  raHours: 5.59,
  decDeg: -5.39,
  raJ2000Hours: 5.59,
  decJ2000Deg: -5.39,
  altDeg: 40,
  maxAltDeg: 45,
);

Map<String, Object?> _guiderIs(String state) => {
  'device_id': 'd',
  'state': 'connected',
  'name': 'OpenAstro Guider',
  'runtime': {'state': state},
};

/// A rig just set up: the mount at Home, nothing runs, no plan and no picture.
FakeRig _rig() {
  final answers = rigAnswers();
  final mount = answers[_telescope]! as Map<String, Object?>;
  return FakeRig({
      _autofocus: {'state': 'idle'},
      '$_polar/status': {'state': 'idle'},
      '$_polar/frame.jpg': onePixel,
      _guider: _guiderIs('stopped'),
      _telescope: {
        ...mount,
        'runtime': {
          ...mount['runtime']! as Map<String, Object?>,
          'at_home': true,
          'tracking': false,
        },
      },
      _sequences: {'items': <Object?>[], 'has_more': false},
      // The plan the app makes below, as the rig gives it back.
      '$_sequences/night': {
        ...answers['$_sequences/run']! as Map<String, Object?>,
        'id': 'night',
      },
    })
    ..replies.addAll({
      '/api/v1/equipment/focuser/autofocus': {'job_id': 'j', 'state': 'running'},
      '$_guider/start': {'operation_id': 'g'},
      _sequences: {'id': 'night'},
      '$_sequences/night/start': {'operation_id': 's'},
    });
}

Finder _key(String key) => find.byKey(Key(key));

void main() {
  setUpAll(prepareLooks);

  for (final (held, size) in const [
    ('upright', Size(390, 844)),
    ('sideways', Size(844, 390)),
  ]) {
    testWidgets('a night is set up on a phone held $held, from Focus to Image this, with STOP in reach all the way', (tester) async {
      final rig = _rig();
      final link = RigLink();
      final shell = await showLook(
        tester,
        Look.phone,
        rig,
        size: size,
        frame: false,
        socket: link.call,
      );
      void stops(String at) {
        expect(stopInReach(), isTrue, reason: at);
        expect(tester.takeException(), isNull, reason: at);
      }

      /// Presses what is on the screen, at a size a finger hits.
      Future<void> press(String key) async {
        await tester.ensureVisible(_key(key).first);
        await tester.pump();
        final target = _key(key).hitTestable();
        expect(target, findsOneWidget, reason: key);
        await tester.tap(target);
        await settle(tester);
        await settle(tester);
        stops('after $key');
      }

      Future<void> open(String mode) async {
        await openPhoneMenu(tester);
        stops('the menu, for $mode');
        await press('companion-section-$mode');
        expect(_key('phone-sheet-title').hitTestable(), findsOneWidget, reason: '$mode opens its panel');
      }

      /// The rig is told of [path] by this step, not by one before it.
      Future<void> tells(String path, Future<void> Function() step) async {
        expect(rig.told, isNot(contains(path)));
        await step();
        expect(rig.told, contains(path));
      }

      stops('the first screen');

      await open('focus');
      await tells('/api/v1/equipment/focuser/autofocus', () => press('simple-shutter'));
      rig.answers[_autofocus] = {'job_id': 'j', 'state': 'completed', 'hfr': 2.1};
      link.send('autofocus.completed');
      await settle(tester);

      await open('polarAlign');
      await press('simple-shutter');
      await tells('$_polar/start', () => press('simple-pole-star-yes'));
      link.send('polar_align.stopped', {'state': 'idle'});
      await settle(tester);

      await open('guide');
      await tells('$_guider/start', () async {
        rig.answers[_guider] = _guiderIs('guiding');
        await press('simple-shutter');
      });

      await open('plan');
      await press('simple-run-pick-in-sky');
      shell.read(planetariumSelectionProvider.notifier).set(_m42);
      await settle(tester);
      stops('a target in the sky');
      await press('simple-sky-image-this');
      await tells('$_sequences/night/start', () async {
        await press('simple-run-start');
        // The alignment was stopped before its end, so Plan asks.
        await tester.tap(find.text('Start anyway').hitTestable());
        await settle(tester);
        await settle(tester);
      });
      stops('the plan has started');
      expect(
        shell.read(simpleMessagesProvider).where((m) => m.kind == SimpleMessageKind.error).map((m) => m.title),
        isEmpty,
      );
      await closeLook(tester, shell);
    });
  }
}
