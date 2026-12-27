import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openastroara/features/feature_list.dart';
import 'package:openastroara/l10n/l10n.dart';
import 'package:openastroara/state/app_locale_state.dart';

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

/// On the guider's own pages: what becomes of the live view or of guiding.
const _viewWaits = 'The live view starts again by itself when the camera is back.';
const _guidingEnded = '$_reason Guiding has stopped. When the camera is back, start it again yourself, because it moves the mount.';
const _guidingOff = 'Guiding stopped when the guide camera was lost. The camera is back: start guiding again when you are ready.';

Map<String, Object?> _says({String runtime = 'stopped', String? lost, String? after}) => {
  ...rigAnswers()[_guider]! as Map<String, Object?>,
  'runtime': {'state': runtime, 'guide_camera_lost': lost, 'after_camera_drop': after},
};

/// The camera goes: the rig says it once, and its guider's status has it.
Future<void> _drop(WidgetTester tester, FakeRig rig, RigLink link, {String? after}) async {
  rig.answers[_guider] = _says(lost: 'not_connected', after: after);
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

Matcher _holds(Rect words) => predicate<Rect>(
  (window) => window.expandToInclude(words) == window,
  'holds $words',
);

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
      expect(find.text(_reason), findsOneWidget);

      await _back(tester, rig, link, runtime: 'guiding');
      expect(find.textContaining(_reason), findsNothing);
      await closeLook(tester, c);
    });

    testWidgets('${look.title}: guiding started by hand that a lost guide camera ended is to be started again by hand, and says so until then', (tester) async {
      final link = RigLink();
      final rig = FakeRig({_guider: _says(runtime: 'guiding')});
      final c = await show(tester, rig, link, simple
          ? const Way(['section:guide'], shows: '#simple-guide-panel')
          : const Way(['tip:Guider'], shows: 'Connection'));

      await _drop(tester, rig, link, after: 'guiding_ended');
      expect(find.text(_guidingEnded), findsOneWidget);

      rig.answers[_guider] = _says(after: 'guiding_ended');
      await _backAs(tester, link);
      expect(find.text(_guidingOff), findsOneWidget);

      rig.answers[_guider] = _says(runtime: 'calibrating', after: 'guiding_ended');
      await _backAs(tester, link);
      expect(find.text(_guidingOff), findsNothing, reason: 'it is under way');
      await closeLook(tester, c);
    });

    /// The live view of the guide camera on screen.
    Future<(FakeRig, ProviderContainer)> liveView(WidgetTester tester, {bool waits = false}) async {
      final link = RigLink();
      final rig = FakeRig({
        _guider: waits ? _says(lost: 'not_connected', after: 'live_view_waits') : _says(),
        '$_guider/live': {'connected': true, 'app_state': 'Stopped', 'has_frame': false, 'live_view_waits': waits},
      });
      final c = await show(tester, rig, link, simple
          ? const Way(['section:preview', '#simple-settings'], shows: '#simple-preview-camera-guide')
          : const Way(['Live', '#guide-camera-button'], shows: 'Deselect star'));
      if (simple) {
        // An open panel hides the words in the middle.
        for (final key in const ['simple-preview-camera-guide', 'simple-settings']) {
          await tester.tap(find.byKey(Key(key)));
          await settle(tester);
        }
      }
      expect(find.text(_viewWaits), waits ? findsOneWidget : findsNothing);
      return (rig, c);
    }

    /// What starts and stops it: Simple's shutter is both, Standard has two buttons.
    Finder loop() => simple
        ? find.bySemanticsLabel(lookupAppLocalizations(const Locale('en')).previewGuideLoopStart)
        : find.text('Loop');
    Finder stop() => simple
        ? find.bySemanticsLabel(lookupAppLocalizations(const Locale('en')).previewGuideLoopStop)
        : find.byKey(const Key('guide-camera-stop'));

    testWidgets('${look.title}: a guide live view that a person starts can be stopped at once', (tester) async {
      final (rig, c) = await liveView(tester);
      if (simple) expect(stop(), findsNothing);
      // The rig says looping from the request on, before the first picture.
      rig.answers[_guider] = _says(runtime: 'looping');
      rig.answers['$_guider/live'] = {'connected': true, 'app_state': 'Looping', 'has_frame': false};
      await tester.tap(loop());
      await settle(tester);
      expect(find.text('Starting…'), findsOneWidget, reason: 'nothing is left to press but Stop');
      await tester.tap(stop());
      await settle(tester);
      expect(rig.told.where((p) => p.startsWith('$_guider/live/')), ['$_guider/live/loop', '$_guider/live/stop']);
      await closeLook(tester, c);
    });

    testWidgets('${look.title}: a guide live view that waits for its camera says so in full and can be stopped', apartFromEquipmentChips((tester) async {
      final (rig, c) = await liveView(tester, waits: true);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      for (final scale in [2.0, 1.0]) {
        tester.platformDispatcher.textScaleFactorTestValue = scale;
        for (final locale in [const Locale('pt', 'BR'), const Locale('en')]) {
          c.read(appLocaleProvider.notifier).set(locale);
          await settle(tester);
          final words = find.text(lookupAppLocalizations(locale).guideCameraLostLiveViewWaits);
          expect(words, findsOneWidget, reason: '$locale, ${scale}x');
          final box = tester.renderObject<RenderParagraph>(find.descendant(of: words, matching: find.byType(RichText)));
          expect(box.didExceedMaxLines, isFalse, reason: 'cut: $locale, ${scale}x');
          expect(Offset.zero & look.size, _holds(tester.getRect(words)), reason: '$locale, ${scale}x');
        }
      }

      rig.answers[_guider] = _says(lost: 'not_connected');
      rig.answers['$_guider/live'] = {'connected': true, 'app_state': 'Stopped', 'has_frame': false};
      await tester.tap(simple ? find.byKey(const Key('simple-shutter')) : find.byKey(const Key('guide-camera-stop')));
      await settle(tester);
      expect(rig.told.where((p) => p.startsWith('$_guider/live/')), ['$_guider/live/stop']);
      expect(find.textContaining(_viewWaits), findsNothing, reason: 'the Stop shows at once');
      await closeLook(tester, c);
    }));

    testWidgets('${look.title}: a guide live view that starts again is seen within a few seconds', (tester) async {
      final (rig, c) = await liveView(tester, waits: true);
      // The rig pushes nothing when the loop is on again; it says looping from the request on, before the first picture.
      rig.answers[_guider] = _says(runtime: 'looping');
      rig.answers['$_guider/live'] = {'connected': true, 'app_state': 'Looping', 'has_frame': false};
      await tester.pump(const Duration(seconds: 3));
      await settle(tester);
      expect(find.textContaining(_viewWaits), findsNothing);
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
      testWidgets('${look.title}: after a Guiding step that failed, a lost camera still says that guiding started by hand ended', (tester) async {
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
        await _drop(tester, rig, link, after: 'guiding_ended');
        expect(find.text(_guidingEnded), findsOneWidget);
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
