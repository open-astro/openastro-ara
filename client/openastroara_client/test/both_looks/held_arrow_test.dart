import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:openastroara/features/feature_list.dart';
import 'package:openastroara/state/app_shell_state.dart';
import 'package:openastroara/state/equipment/mount_state.dart';
import 'package:openastroara/state/settings/settings_nav.dart';
import 'package:openastroara/widgets/emergency_stop_button.dart';

import 'fake_rig.dart';
import 'looks.dart';
import 'way_in.dart';

const _moveAxis = '/api/v1/equipment/telescope/moveaxis';

/// Guiding and a plan would lock the arrows.
final _idle = <String, Object?>{
  '/api/v1/equipment/guider': {
    'device_id': 'd',
    'state': 'connected',
    'name': 'OpenAstro Guider',
    'runtime': {'state': 'idle'},
  },
};

void main() {
  setUpAll(prepareLooks);

  for (final look in [Look.simple, Look.full]) {
    final (way, arrow) = look == Look.full
        ? (
            const Way(['tip:Mount'], shows: '#mount_pad_hint'),
            find.byIcon(Icons.north),
          )
        : (
            const Way([
              'tip:Settings',
              '#simple-menu-nav-Devices',
              '#simple-menu-nav-Mount',
            ], shows: '#simple-mount-pad-n'),
            find.byKey(const Key('simple-mount-pad-n')),
          );

    Future<TestGesture> hold(WidgetTester tester, FakeRig rig) async {
      expect(await follow(tester, look, way), isNull);
      final finger = await tester.startGesture(
        tester.getCenter(arrow.hitTestable().first),
        pointer: 7,
      );
      await tester.pump(const Duration(milliseconds: 400));
      expect(rig.told, contains(_moveAxis));
      return finger;
    }

    Future<void> expectStill(WidgetTester tester, FakeRig rig) async {
      expect((rig.sent[_moveAxis]! as Map)['rate'], 0);
      rig.told.clear();
      await tester.pump(const Duration(seconds: 2));
      expect(rig.told, isNot(contains(_moveAxis)));
    }

    testWidgets('${look.title}: Emergency Stop ends a held mount arrow', (
      tester,
    ) async {
      final rig = FakeRig(_idle);
      final container = await showLook(tester, look, rig);
      final finger = await hold(tester, rig);

      final stop = await tester.startGesture(
        tester.getCenter(find.byType(EmergencyStopButton).hitTestable().first),
        pointer: 8,
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 2100));
      await stop.up();
      await settle(tester);
      expect(rig.told, contains('/api/v1/server/emergency-stop'));
      await expectStill(tester, rig);

      await finger.up();
      await closeLook(tester, container);
    });

    testWidgets('${look.title}: Stop Mount ends a held mount arrow', (
      tester,
    ) async {
      final rig = FakeRig(_idle);
      final container = await showLook(tester, look, rig);
      final finger = await hold(tester, rig);

      unawaited(container.read(mountProvider.notifier).abortSlew());
      await settle(tester);
      await expectStill(tester, rig);

      await finger.up();
      await closeLook(tester, container);
    });

    testWidgets('${look.title}: a swipe that starts on a mount arrow moves '
        'nothing', (tester) async {
      final rig = FakeRig(_idle);
      final container = await showLook(tester, look, rig);
      expect(await follow(tester, look, way), isNull);
      final finger = await tester.startGesture(
        tester.getCenter(arrow.hitTestable().first),
      );
      for (var i = 0; i < 8; i++) {
        await tester.pump(const Duration(milliseconds: 16));
        await finger.moveBy(const Offset(0, -12));
      }
      await tester.pump(const Duration(milliseconds: 400));
      await finger.up();
      await settle(tester);
      expect(rig.told, isNot(contains(_moveAxis)));
      await closeLook(tester, container);
    });

    testWidgets('${look.title}: a finger that moves away from a held mount '
        'arrow stops the mount before it lifts', (tester) async {
      final rig = FakeRig(_idle);
      final container = await showLook(tester, look, rig);
      final finger = await hold(tester, rig);
      expect((rig.sent[_moveAxis]! as Map)['rate'], isNot(0));

      await finger.moveBy(const Offset(0, -80));
      await settle(tester);
      await expectStill(tester, rig);

      await finger.up();
      await closeLook(tester, container);
    });
  }

  testWidgets('a phone turned under a held mount arrow never leaves the mount '
      'moving', (tester) async {
    final rig = FakeRig(_idle);
    final container = await showLook(tester, Look.phone, rig);
    container.read(selectedSettingsPanelProvider.notifier).select('eq.mount');
    container.read(selectedTabIndexProvider.notifier).select(kOptionsTabIndex);
    await settle(tester);
    final arrow = find.byKey(const Key('simple-mount-pad-n'));
    await tester.ensureVisible(arrow);
    await tester.pump();
    final finger = await tester.startGesture(tester.getCenter(arrow));
    await tester.pump(const Duration(milliseconds: 400));
    expect((rig.sent[_moveAxis]! as Map)['rate'], isNot(0));

    tester.view.physicalSize = tester.view.physicalSize.flipped;
    await settle(tester);
    await finger.up();
    await settle(tester);
    expect((rig.sent[_moveAxis]! as Map)['rate'], 0);
    rig.told.clear();
    await tester.pump(const Duration(seconds: 2));
    expect(rig.told, isNot(contains(_moveAxis)));
    await closeLook(tester, container);
  });

  testWidgets(
    'the pad\'s Stop lets a held arrow go before it stops the mount',
    (tester) async {
      final rig = FakeRig(_idle);
      final container = await showLook(tester, Look.simple, rig);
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
      final finger = await tester.startGesture(
        tester.getCenter(find.byKey(const Key('simple-mount-pad-n'))),
      );
      await tester.pump(const Duration(milliseconds: 400));
      expect((rig.sent[_moveAxis]! as Map)['rate'], isNot(0));

      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await settle(tester);
      // The rig takes an arrow pressed again within a second for the same press
      // unless it was let go.
      expect((rig.sent[_moveAxis]! as Map)['rate'], 0);
      expect(rig.told, contains('/api/v1/equipment/telescope/abort'));

      await finger.up();
      await closeLook(tester, container);
    },
  );
}
