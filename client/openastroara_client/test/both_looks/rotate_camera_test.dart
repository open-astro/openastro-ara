import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:openastroara/features/feature_list.dart';
import 'package:openastroara/state/app_shell_state.dart';
import 'package:openastroara/state/rotation/rotation_assist_state.dart';
import 'package:openastroara/state/settings/settings_nav.dart';
import 'package:openastroara/state/simple_mode_state.dart';
import 'package:openastroara/state/sky_atlas/plan_framing_state.dart';
import 'package:openastroara/state/sky_atlas/planetarium_selection_state.dart';
import 'package:openastroara/theme/ara_colors.dart';

import 'fake_rig.dart';
import 'looks.dart';
import 'old_readings_rig.dart';
import 'way_in.dart';

const _path = '/api/v1/rotation-assist';

const _m31 = PlanetariumSelection(
  name: 'M 31',
  kind: 'Galaxy',
  raHours: 0.73,
  decDeg: 41.4,
  raJ2000Hours: 0.71,
  decJ2000Deg: 41.27,
  altDeg: 62,
  maxAltDeg: 74,
);

/// The box as the sky page reports it, half a degree off the target.
const _framed = PlanFraming(
  on: true,
  raDeg: 11.2,
  decDeg: 41.7,
  rotationDeg: 35,
  name: 'M 31',
);

Map<String, Object?> _rotator(String state) => {
  '/api/v1/equipment/rotator': {'device_id': 'd', 'name': 'Rotator', 'state': state},
};

void main() {
  setUpAll(prepareLooks);

  for (final look in [Look.simple, Look.phone]) {
    testWidgets('${look.title}: the camera of a framed target is turned by hand with a live angle', (tester) async {
      final rig = FakeRig({
        ..._rotator('disconnected'),
        '$_path/state': {'active': false, 'state': 'idle', 'default_exposure_seconds': 4, 'auto_binning': 2, 'max_binning': 4},
      });
      final c = await showLook(tester, look, rig);
      c.read(planetariumSelectionProvider.notifier).set(_m31);
      c.read(planFramingProvider.notifier).set(_framed);
      expect(
        await follow(tester, look, const Way(['section:plan', 'fold:#simple-run-options', '#simple-run-rotate'], shows: '#rotation-assist-start')),
        isNull,
      );
      expect(stopInReach(), isTrue);
      rig.answers['$_path/state'] = {
        'active': true,
        'state': 'running',
        'mode': 'loop',
        'target_position_angle_deg': 35,
        'tolerance_deg': 1,
        'seq': 1,
        'latest': {'seq': 1, 'solved_position_angle_deg': 23.0, 'delta_deg': 12.0},
        'recent': [
          {'seq': 1, 'solved_position_angle_deg': 23.0, 'delta_deg': 12.0},
        ],
      };
      final start = find.byKey(const Key('rotation-assist-start'));
      await tester.ensureVisible(start);
      await tester.pump();
      await tester.tap(start);
      await settle(tester);
      expect((rig.sent['$_path/start']! as Map)['position_angle_deg'], 35);
      expect(find.text('+12.0°'), findsOneWidget);
      // What was started here stops with it.
      final close = find.byKey(const Key('rotation-assist-close'));
      await tester.ensureVisible(close);
      await tester.pump();
      await tester.tap(close);
      await settle(tester);
      expect(rig.told.where((p) => p.startsWith(_path)), ['$_path/start', '$_path/stop']);
      expect(find.byKey(const Key('simple-run-framing')), findsOneWidget, reason: 'back on the plan');
      await closeLook(tester, c);
    });
  }

  for (final look in [Look.phone, Look.full]) {
    for (final how in [
      'a read that fails',
      // The time limit is the same in both looks, and Full's sky page gives up
      // waiting for its web view before it.
      if (look == Look.phone) 'a read that hangs',
      'the link down',
    ]) {
      testWidgets('${look.title}: $how ends the advice to turn, and the loop still stops', (tester) async {
        final rig = FakeRig({
          ..._rotator('disconnected'),
          '$_path/state': {
            'active': true,
            'state': 'running',
            'mode': 'loop',
            'target_position_angle_deg': 35,
            'tolerance_deg': 1,
            'seq': 2,
            'latest': {'seq': 2, 'solved_position_angle_deg': 23.0, 'delta_deg': 12.0, 'frame_width': 300, 'frame_height': 200},
            'recent': [
              {'seq': 1, 'solved_position_angle_deg': 15.0, 'delta_deg': 20.0},
              {'seq': 2, 'solved_position_angle_deg': 23.0, 'delta_deg': 12.0},
            ],
            'has_frame': true,
            'frame_seq': 2,
          },
          '$_path/frame': onePixel,
        });
        final link = RigLink();
        final c = await showLook(tester, look, rig, socket: link.call);
        c.read(planetariumSelectionProvider.notifier).set(_m31);
        c.read(planFramingProvider.notifier).set(_framed);
        if (look == Look.full) {
          c.read(selectedTabIndexProvider.notifier).select(kPlanningTabIndex);
          await settle(tester);
          await tester.tap(find.byKey(const Key('planning-rotate-toggle')));
          await settle(tester);
        } else {
          await follow(tester, look, const Way(['section:plan', 'fold:#simple-run-options', '#simple-run-rotate'], shows: '#rotation-assist-stop'));
        }
        final advice = find.text('Keep going', skipOffstage: false);
        final now = find.textContaining('points right now', skipOffstage: false);
        Color? angle() => tester.widget<Text>(find.byKey(const Key('rotation-assist-delta'), skipOffstage: false)).style!.color;
        void isOld(bool old) {
          expect(advice, old ? findsNothing : findsOneWidget);
          expect(now, old ? findsNothing : findsOneWidget);
          expect(angle(), old ? AraColors.textSecondary : AraColors.textPrimary);
        }

        for (var s = 0; s < 3; s++) {
          await tester.pump(const Duration(seconds: 1));
        }
        isOld(false);
        final hangs = Completer<void>();
        switch (how) {
          case 'the link down':
            await dropLink(tester, link);
          case 'a read that fails':
            rig.silent.add('$_path/state');
            for (var s = 0; s < 2; s++) {
              await tester.pump(const Duration(seconds: 1));
            }
            isOld(false);
            for (var s = 0; s < 3; s++) {
              await tester.pump(const Duration(seconds: 1));
            }
          default:
            rig.slowReads['$_path/state'] = hangs.future;
            for (var s = 0; s < 26; s++) {
              if (s % 10 == 0) link.send('heartbeat');
              await tester.pump(const Duration(seconds: 1));
            }
        }
        isOld(true);
        final why = tester.widget<Text>(find.byKey(const Key('rotation-assist-old'), skipOffstage: false));
        expect(why.data, how == 'the link down' ? 'Rig not connected' : isNot('Rig not connected'));
        expect(tester.widget<ButtonStyleButton>(find.byKey(const Key('rotation-assist-done'), skipOffstage: false)).enabled, isFalse);
        final stop = find.byKey(const Key('rotation-assist-stop'), skipOffstage: false);
        expect(tester.widget<ButtonStyleButton>(stop).enabled, isTrue);
        if (how != 'the link down') {
          await tester.ensureVisible(stop);
          await tester.pump();
          await tester.tap(stop);
          await settle(tester);
          expect(rig.told.where((p) => p.startsWith(_path)), ['$_path/stop']);
        }
        rig.slowReads.clear();
        hangs.complete();
        await settle(tester);
        await closeLook(tester, c);
      });
    }
  }

  testWidgets('Switch look ends the turning started in Simple, and opens the plan in Full', (tester) async {
    final rig = FakeRig({
      ..._rotator('disconnected'),
      '$_path/state': {'active': false, 'state': 'idle', 'default_exposure_seconds': 4, 'auto_binning': 2, 'max_binning': 4},
    });
    final c = await showLook(tester, Look.simple, rig, launch: true);
    c.read(planetariumSelectionProvider.notifier).set(_m31);
    c.read(planFramingProvider.notifier).set(_framed);
    expect(
      await follow(tester, Look.simple, const Way(['section:plan', 'fold:#simple-run-options', '#simple-run-rotate'], shows: '#rotation-assist-start')),
      isNull,
    );
    final start = find.byKey(const Key('rotation-assist-start'));
    await tester.ensureVisible(start);
    await tester.pump();
    await tester.tap(start);
    await settle(tester);
    await tester.tap(find.byKey(const Key('switch-look')).hitTestable());
    await settle(tester);
    expect(c.read(simpleModeActiveProvider), isFalse);
    expect(c.read(selectedTabIndexProvider), kRunTabIndex);
    expect(rig.told.where((p) => p.startsWith(_path)), ['$_path/start', '$_path/stop']);
    await closeLook(tester, c);
  });

  for (final (title, startedHere) in [
    ('ends the turning started in Full, which Simple does not show', true),
    ('leaves alone the turning another device started', false),
  ]) {
    testWidgets('Switch look to Simple $title', (tester) async {
      const running = {
        'active': true,
        'state': 'running',
        'mode': 'loop',
        'target_position_angle_deg': 35,
        'default_exposure_seconds': 4,
        'auto_binning': 2,
        'max_binning': 4,
      };
      final rig = FakeRig({
        ..._rotator('disconnected'),
        '$_path/state': startedHere ? {...running, 'active': false, 'state': 'idle'} : running,
      });
      final c = await showLook(tester, Look.full, rig, launch: true);
      c.read(selectedTabIndexProvider.notifier).select(kPlanningTabIndex);
      c.read(planFramingProvider.notifier).set(_framed);
      await settle(tester);
      await tester.tap(find.byKey(const Key('planning-rotate-toggle')));
      await settle(tester);
      if (startedHere) {
        rig.answers['$_path/state'] = running;
        await tester.tap(find.byKey(const Key('rotation-assist-start')));
        await settle(tester);
      }
      expect(c.read(rotationAssistProvider).status.active, isTrue);
      await tester.tap(find.byKey(const Key('switch-look')).hitTestable());
      await settle(tester);
      expect(c.read(simpleModeActiveProvider), isTrue);
      expect(
        rig.told.where((p) => p.startsWith(_path)),
        startedHere ? ['$_path/start', '$_path/stop'] : isEmpty,
      );
      await closeLook(tester, c);
    });
  }

  testWidgets('a rig with a rotator turns the camera itself: no Rotate camera', (tester) async {
    final c = await showLook(tester, Look.simple, FakeRig(_rotator('connected')));
    c.read(planetariumSelectionProvider.notifier).set(_m31);
    c.read(planFramingProvider.notifier).set(_framed);
    expect(await follow(tester, Look.simple, const Way(['section:plan', 'fold:#simple-run-options'], shows: '#simple-run-framing')), isNull);
    expect(find.text('Framing 35° · off center').hitTestable(), findsOneWidget);
    expect(find.byKey(const Key('simple-run-rotate')), findsNothing);
    await closeLook(tester, c);
  });
}
