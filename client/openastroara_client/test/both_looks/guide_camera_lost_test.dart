import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openastroara/features/feature_list.dart';

import '../support/equipment_events.dart';
import 'fake_rig.dart';
import 'looks.dart';
import 'way_in.dart';

// #1871 — the guider runs, its camera dropped off USB: every place that shows
// the guider says so with the reason, and is itself again when it is back.

const _guider = '/api/v1/equipment/guider';
const _polar = '/api/v1/equipment/polaralign';
const _focus = '$_guider/focus';
const _reason = 'The guide camera is disconnected. Check its USB cable and its power.';

/// Where a Polar Align or a guide focus waits for it.
const _why = '$_reason Ara goes on by itself when it is back.';

/// On the guider's own pages: nobody starts hand-started guiding again.
const _again = '$_reason If you started guiding or looping by hand, start it again when the camera is back.';

Map<String, Object?> _says({String runtime = 'stopped', String? lost}) => {
  ...rigAnswers()[_guider]! as Map<String, Object?>,
  'runtime': {'state': runtime, 'guide_camera_lost': lost},
};

/// The camera goes: the rig says it once, and its guider's status has it.
Future<void> _drop(WidgetTester tester, FakeRig rig, RigLink link) async {
  rig.answers[_guider] = _says(lost: 'not_connected');
  link.send('equipment.fault', equipmentFault('guider', 'disconnected'));
  await settle(tester);
}

/// Its pictures come again.
Future<void> _back(WidgetTester tester, FakeRig rig, RigLink link, {String runtime = 'stopped'}) async {
  rig.answers[_guider] = _says(runtime: runtime);
  await _backAs(tester, link);
}

Future<void> _backAs(WidgetTester tester, RigLink link) async {
  link.send('equipment.fault_action_taken', {
    ...equipmentFault('guider', 'disconnected'),
    'action': 'recovered',
  });
  await settle(tester);
}

void main() {
  setUpAll(prepareLooks);

  for (final look in Look.values) {
    final simple = look != Look.full;

    Future<ProviderContainer> show(WidgetTester tester, FakeRig rig, RigLink link, Way way) async {
      final c = await showLook(tester, look, rig, socket: link.call);
      expect(await follow(tester, look, way), isNull);
      return c;
    }

    testWidgets('${look.title}: a lost guide camera is said with its reason where the guider is shown, until it is back', (tester) async {
      final link = RigLink();
      final rig = FakeRig({_guider: _says(runtime: 'guiding')});
      final c = await show(tester, rig, link, simple
          ? const Way(['section:guide'], shows: '#simple-guide-panel')
          : const Way(['tip:Guider'], shows: 'Connection'));
      expect(find.textContaining(_reason), findsNothing);

      await _drop(tester, rig, link);
      expect(find.text(_again), findsOneWidget);

      await _back(tester, rig, link, runtime: 'guiding');
      expect(find.textContaining(_reason), findsNothing);
      await closeLook(tester, c);
    });

    testWidgets('${look.title}: Monitor says the guide camera is gone, with no guiding numbers, until it is back', (tester) async {
      final link = RigLink();
      Map<String, Object?> guiding({String? lost}) => {
        ...rigAnswers()[_guider]! as Map<String, Object?>,
        'runtime': {'state': 'guiding', 'rms_total_arcsec': 1.87, 'guide_camera_lost': lost},
      };
      final rig = FakeRig({_guider: guiding()});
      final c = await show(tester, rig, link, simple
          ? const Way(['section:monitor'], shows: '#simple-monitor')
          : const Way(['Monitor'], shows: '#simple-monitor'));
      if (look == Look.phone) {
        // Its guider tile is further down the page; the top line stays.
        await tester.dragUntilVisible(
          find.byKey(const Key('simple-monitor-guider')),
          find.byKey(const Key('simple-monitor-column')),
          const Offset(0, -200),
        );
        await settle(tester);
      }
      expect(find.textContaining('1.87'), findsWidgets);
      expect(find.text('Guide camera disconnected'), findsNothing);

      // The phase can still say guiding.
      rig.answers[_guider] = guiding(lost: 'not_connected');
      link.send('equipment.fault', equipmentFault('guider', 'disconnected'));
      await settle(tester);
      expect(find.text('Guide camera disconnected'), findsWidgets);
      expect(find.textContaining(_reason), findsOneWidget, reason: 'the top line says why');
      expect(find.textContaining('1.87'), findsNothing);

      rig.answers[_guider] = guiding();
      await _backAs(tester, link);
      expect(find.text('Guide camera disconnected'), findsNothing);
      expect(find.textContaining('1.87'), findsWidgets);
      await closeLook(tester, c);
    });

    testWidgets('${look.title}: Polar Align without its guide camera names the camera, not the sky', (tester) async {
      final link = RigLink();
      final rig = FakeRig({_guider: _says(), '$_polar/status': {'state': 'idle'}, '$_polar/frame.jpg': onePixel});
      final c = await show(tester, rig, link, simple
          ? const Way(['section:polarAlign'], shows: '#polar-align-home')
          : const Way(['Checklist', 'Polar align'], shows: '#polar-align-home'));
      final lost = find.byKey(Key(simple ? 'simple-polar-camera-lost' : 'polar-align-camera-lost'));

      // While it measures.
      link.send('polar_align.started', {'state': 'seeding', 'stage': 'align', 'camera': 'guide'});
      await settle(tester);
      await _drop(tester, rig, link);
      expect(lost, findsOneWidget);
      expect(find.text(_why), findsOneWidget);
      await _back(tester, rig, link);
      expect(lost, findsNothing);

      // While the bolts are turned.
      link.send('polar_align.progress', {
        'iteration': 0, 'total_error_arcmin': 6.1, 'altitude_error_arcmin': 6.1, 'azimuth_error_arcmin': 0.0,
        'live_samples': 0, 'zone': 'red',
      });
      await settle(tester);
      await _drop(tester, rig, link);
      link
        ..send('polar_align.frame_complete', {'frame_id': 'live-1', 'solved': false})
        ..send('polar_align.paused', {'state': 'paused'});
      await settle(tester);
      expect(lost, findsOneWidget);
      expect(find.text(_why), findsOneWidget);
      expect(find.textContaining('No solve'), findsNothing, reason: 'the sky is not why');
      await _back(tester, rig, link);
      expect(lost, findsNothing);
      await closeLook(tester, c);
    });

    testWidgets('${look.title}: Polar Align on the main camera says nothing of the guide camera', (tester) async {
      final link = RigLink();
      final rig = FakeRig({_guider: _says(), '$_polar/status': {'state': 'idle'}, '$_polar/frame.jpg': onePixel});
      final c = await show(tester, rig, link, simple
          ? const Way(['section:polarAlign'], shows: '#polar-align-home')
          : const Way(['Checklist', 'Polar align'], shows: '#polar-align-home'));
      link.send('polar_align.started', {'state': 'seeding', 'stage': 'align', 'camera': 'main'});
      await settle(tester);
      await _drop(tester, rig, link);
      expect(find.byKey(Key(simple ? 'simple-polar-camera-lost' : 'polar-align-camera-lost')), findsNothing);
      await closeLook(tester, c);
    });

    testWidgets('${look.title}: the live focus of a lost guide camera says why it waits, and that it cannot start', (tester) async {
      final link = RigLink();
      final rig = FakeRig({_guider: _says(), _focus: {'active': false, 'state': 'idle'}});
      final c = await show(tester, rig, link, simple
          ? const Way(['section:focus', '#simple-focus-scope-guide'], shows: '#simple-guide-exposure-2')
          : const Way(['Checklist', 'Smart Focus', 'Guide camera'], shows: 'Start live focus'));

      await _drop(tester, rig, link);
      expect(find.text(_reason), findsOneWidget, reason: 'why it cannot start, and nothing goes on by itself');

      rig.answers[_focus] = {'active': true, 'state': 'running', 'exposure_sec': 2.0};
      await tester.pump(const Duration(seconds: 6));
      await settle(tester);
      expect(find.byKey(Key(simple ? 'simple-guide-focus-camera-lost' : 'guide-focus-camera-lost')), findsOneWidget);
      expect(find.text(_why), findsOneWidget);
      await _back(tester, rig, link);
      expect(find.text(_why), findsNothing);
      await closeLook(tester, c);
    });

    if (simple) {
      testWidgets('${look.title}: after a Guiding step that failed, a lost camera still says that guiding started by hand waits', (tester) async {
        final link = RigLink();
        const tuning = '$_guider/tuning';
        final rig = FakeRig({
          _guider: _says(),
          tuning: {
            ...rigAnswers()[tuning]! as Map<String, Object?>,
            'state': 'failed',
            'error': 'No star to guide on.', // an earlier failure, and nothing to do with the camera
          },
        });
        final c = await show(tester, rig, link, const Way(['section:guide'], shows: '#simple-guide-panel'));
        await _drop(tester, rig, link);
        expect(find.text(_again), findsOneWidget);
        await closeLook(tester, c);
      });

      testWidgets('${look.title}: the Devices list calls the guide camera disconnected, not the guider connected', (tester) async {
        final link = RigLink();
        final rig = FakeRig({_guider: _says()});
        final c = await show(tester, rig, link, const Way(['tip:Settings', '#simple-menu-nav-Devices'], shows: '#simple-gear-guider-disconnect'));
        await _drop(tester, rig, link);
        expect(find.text('Guide camera disconnected'), findsWidgets);
        await closeLook(tester, c);
      });
    }
  }
}
