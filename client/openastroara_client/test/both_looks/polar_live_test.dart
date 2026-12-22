import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:openastroara/features/feature_list.dart';
import 'package:openastroara/models/polar_align.dart';
import 'package:openastroara/screens/simple/simple_polar_panel.dart';
import 'package:openastroara/state/app_shell_state.dart';
import 'package:openastroara/state/polar_align/polar_align_state.dart';
import 'package:openastroara/state/settings/settings_nav.dart';
import 'package:openastroara/state/simple_messages_state.dart';
import 'package:openastroara/state/simple_mode_state.dart';
import 'package:openastroara/state/simple_preflight_state.dart';
import 'package:openastroara/widgets/companion_resume_refresh_listener.dart';
import 'package:openastroara/widgets/sky_atlas/sky_slot.dart';

import '../support/fake_section_rig.dart' show rigDefaults;
import 'fake_rig.dart';
import 'looks.dart';
import 'way_in.dart';

const _status = '/api/v1/equipment/polaralign/status';

FakeRig _rig([Map<String, Object?> changes = const {}]) => FakeRig({
  _status: {'state': 'idle'},
  '/api/v1/equipment/polaralign/frame.jpg': onePixel,
  ...changes,
});

FakeRig _singleRig() => _rig({
  '/api/v1/profile/polar-align': {
    ...rigDefaults['polar-align']!,
    'loop_mode': 'single',
  },
});

/// What Simple's pills say of a failed run: each one's reason.
List<String?> _failuresTold(ProviderContainer c) => [
  for (final m in c.read(simpleMessagesProvider))
    if (m.title == _failed) m.detail,
];
const _failed = 'Polar alignment failed';
const _turnAKnob = 'Turn a knob, then tap Take frame';
const _tapAgain = 'Tap Take frame to measure again';

/// Polar Align as each look opens it.
Future<void> _open(WidgetTester tester, Look look) async {
  final way = switch (look) {
    Look.full => const Way(['Checklist', 'Polar align'], shows: '#polar-align-home'),
    _ => const Way(['section:polarAlign'], shows: '#polar-align-home'),
  };
  expect(await follow(tester, look, way), isNull);
}

/// A run starts and has its first live reading.
Future<void> _run(
  WidgetTester tester,
  RigLink link, {
  String camera = 'guide',
  double total = 6.1,
}) async {
  link.send('polar_align.started', {
    'state': 'seeding',
    'stage': 'align',
    'camera': camera,
  });
  await settle(tester);
  await _reading(tester, link, 0, total);
}

Future<void> _reading(WidgetTester tester, RigLink link, int i, double total) async {
  link
    ..send('polar_align.frame_complete', {'frame_id': 'live-$i', 'solved': true})
    ..send('polar_align.progress', {
      'iteration': i,
      'total_error_arcmin': total,
      'altitude_error_arcmin': total,
      'azimuth_error_arcmin': 0.0,
      'total_sigma_arcmin': 0.3,
      'live_samples': i,
    });
  await settle(tester);
}

final _picture = find.descendant(
  of: find.byType(SimplePolarFrame),
  matching: find.byType(Image),
);
final _map = find.byWidgetPredicate((w) => w is SkySlot && w.shown);
final _sky = find.byKey(const Key('simple-sky')).hitTestable();

void main() {
  setUpAll(prepareLooks);

  for (final look in [Look.simple, Look.phone]) {
    testWidgets(
      '${look.title}: an open Sky Map makes way for the polar align picture once, after an earlier shot too',
      (tester) async {
        final link = RigLink();
        final c = await showLook(tester, look, _rig(), socket: link.call);
        // The shell draws the earlier shot before the map covers it.
        await settle(tester);
        await tester.tap(_sky);
        await settle(tester);
        expect(_map, findsOneWidget);

        await _open(tester, look);
        expect(_map, findsOneWidget, reason: 'there is no picture yet');
        await _run(tester, link);
        expect(_picture, findsOneWidget);

        // Asked for again, it stays.
        await tester.tap(_sky);
        await settle(tester);
        for (var i = 1; i < 4; i++) {
          await _reading(tester, link, i, 6.1 - i);
        }
        expect(_picture, findsNothing);
        expect(_map, findsOneWidget);
        await closeLook(tester, c);
      },
    );

    for (final shot in [true, false]) {
      testWidgets(
        '${look.title}: a Sky Map opened again during a polar align run stays open over a look at another screen, ${shot ? 'after an earlier shot' : 'with no shot yet'}',
        (tester) async {
          final link = RigLink();
          final c = await showLook(tester, look, _rig(), socket: link.call, frame: shot);
          await settle(tester);
          await _open(tester, look);
          await _run(tester, link);
          await tester.tap(_sky);
          await settle(tester);
          expect(_map, findsOneWidget);

          final showing = c.read(simpleShowingProvider.notifier);
          showing.pick(SimpleModeScreen.guide);
          await settle(tester);
          expect(_map, findsOneWidget);
          showing.pick(SimpleModeScreen.polarAlign);
          await settle(tester);
          expect(_map, findsOneWidget);
          expect(_picture, findsNothing);

          // The next run is another one: its picture shows.
          link.send('polar_align.stopped');
          await settle(tester);
          expect(_map, findsOneWidget);
          await _run(tester, link);
          expect(_picture, findsOneWidget);
          await closeLook(tester, c);
        },
      );
    }

    testWidgets(
      '${look.title}: a polar align run that failed before the app started is not told as a new error',
      (tester) async {
        final link = RigLink()..drop();
        final rig = _rig({_status: {'state': 'failed'}});
        final c = await showLook(tester, look, rig, socket: link.call);
        link.comeBack();
        await tester.pump(const Duration(seconds: 15));
        await settle(tester);
        expect(c.read(polarAlignLiveProvider).phase, PolarAlignStates.failed);
        expect(_failuresTold(c), isEmpty);

        // Nor is one that ended while the phone was away from the app.
        for (final state in ['stopped', 'failed']) {
          rig.answers[_status] = {'state': state};
          unawaited(c.read(rigSnapshotRefreshProvider)());
          await settle(tester);
          expect(c.read(polarAlignLiveProvider).phase, state);
          expect(_failuresTold(c), isEmpty);
        }
        await closeLook(tester, c);
      },
    );

    testWidgets(
      '${look.title}: a polar align failure the rig tells of is shown, its start missed or not',
      (tester) async {
        final link = RigLink();
        final c = await showLook(tester, look, _rig(), socket: link.call);
        link.send('polar_align.error', {'reason': 'internal_error', 'message': 'why'});
        await settle(tester);
        expect(_failuresTold(c), ['why']);
        await closeLook(tester, c);
      },
    );

    testWidgets(
      '${look.title}: a polar align run started elsewhere leaves the Sky Map open until its screen is picked',
      (tester) async {
        final link = RigLink();
        final c = await showLook(tester, look, _rig(), socket: link.call);
        await settle(tester);
        await tester.tap(_sky);
        await settle(tester);
        await _run(tester, link);
        expect(c.read(simpleShowingProvider), SimpleModeScreen.preview);
        expect(_map, findsOneWidget);
        c.read(simpleShowingProvider.notifier).pick(SimpleModeScreen.polarAlign);
        await settle(tester);
        expect(_picture, findsOneWidget);
        await closeLook(tester, c);
      },
    );
  }

  testWidgets(
    "coming from Standard's Planning tab, the polar align picture still takes the screen",
    (tester) async {
      final link = RigLink();
      final c = await showLook(
        tester,
        Look.full,
        _rig(),
        launch: true,
        socket: link.call,
      );
      c.read(selectedTabIndexProvider.notifier).select(kPlanningTabIndex);
      await settle(tester);
      await tester.tap(find.byKey(const Key('switch-look')).hitTestable());
      await settle(tester);
      expect(c.read(simpleModeActiveProvider), isTrue);
      await _open(tester, Look.simple);
      await _run(tester, link);
      expect(_picture, findsOneWidget);
      await closeLook(tester, c);
    },
  );

  testWidgets(
    'a Sky Map opened again during a polar align run is still open after a look at Standard',
    (tester) async {
      final link = RigLink();
      final c = await showLook(tester, Look.simple, _rig(), launch: true, socket: link.call);
      await settle(tester);
      await _open(tester, Look.simple);
      await _run(tester, link);
      await tester.tap(_sky);
      await settle(tester);
      for (final simple in [false, true]) {
        await tester.tap(find.byKey(const Key('switch-look')).hitTestable());
        await settle(tester);
        expect(c.read(simpleModeActiveProvider), simple);
        expect(_map, findsOneWidget);
      }
      expect(c.read(simpleShowingProvider), SimpleModeScreen.polarAlign);
      expect(_picture, findsNothing);
      await closeLook(tester, c);
    },
  );

  for (final (look, size) in [
    for (final look in Look.values) (look, look.size),
    (Look.simple, const Size(1024, 768)),
    (Look.phone, const Size(844, 390)),
  ]) {
    testWidgets(
      '${look.title} at ${size.width.round()} x ${size.height.round()}: a polar align run on the main camera says there is no preview, panel open or not',
      (tester) async {
        final link = RigLink();
        final rig = _rig();
        final c = await showLook(tester, look, rig, socket: link.call, size: size);
        final words = find.text('No preview with the main camera');
        if (look == Look.full) {
          await _open(tester, look);
          await _run(tester, link, camera: 'main');
          expect(words.hitTestable(), findsOneWidget);
        } else {
          // A phone on its side has no button of its own for the section.
          c.read(simpleShowingProvider.notifier).pick(SimpleModeScreen.polarAlign);
          await settle(tester);
          await _run(tester, link, camera: 'main');
          final panel = find.byType(SimplePolarPanel);
          final window = Offset.zero & size;
          expect(panel, findsNothing);
          expect(words, findsOneWidget);
          expect(window.expandToInclude(tester.getRect(words)), window);

          // An opened panel reads the rig, which tells of the same run.
          rig.answers[_status] = {
            'state': 'adjusting',
            'stage': 'align',
            'camera': 'main',
            'current_error_arcmin': 6.1,
          };
          await tester.tap(find.byKey(const Key('simple-settings')).hitTestable());
          await settle(tester);
          final covered = tester.getRect(panel);
          final inPanel = find.descendant(of: panel, matching: words);
          expect(
            inPanel.evaluate().isNotEmpty ||
                !tester.getRect(words).overlaps(covered),
            isTrue,
            reason: 'the panel at $covered covers the words and does not say them',
          );
        }
        await closeLook(tester, c);
      },
    );
  }

  for (final look in Look.values) {
    testWidgets(
      '${look.title}: in Single the polar align screen says to turn a knob and tap Take frame',
      (tester) async {
        final link = RigLink();
        final c = await showLook(tester, look, _singleRig(), socket: link.call);
        await _open(tester, look);
        await _run(tester, link);
        const what = _turnAKnob;
        expect(find.text(what), findsOneWidget);
        link.send('polar_align.frame_started', {'frame_id': 'live-1', 'exposure_seconds': 1.0});
        await settle(tester);
        expect(find.text(what), findsNothing, reason: 'not while the photo is taken');
        await _reading(tester, link, 1, 5);
        expect(find.text(what), findsOneWidget, reason: 'the next one waits for a tap again');
        await closeLook(tester, c);
      },
    );

    testWidgets(
      '${look.title}: a polar align run that fails while the link is down is told once it is back',
      (tester) async {
        final link = RigLink();
        final rig = _rig();
        final c = await showLook(tester, look, rig, socket: link.call);
        await _open(tester, look);
        await _run(tester, link);
        link.drop();
        await settle(tester);
        rig.answers[_status] = {'state': 'failed'};
        link.comeBack();
        await tester.pump(const Duration(seconds: 15));
        await settle(tester);
        if (look != Look.full) expect(_failuresTold(c), [null]);
        expect(find.text(_failed), findsWidgets);
        await closeLook(tester, c);
      },
    );

    testWidgets(
      '${look.title}: a status read during a Single polar align photo does not say the photo is over',
      (tester) async {
        final link = RigLink();
        final rig = _singleRig();
        final c = await showLook(tester, look, rig, socket: link.call);
        await _open(tester, look);
        await _run(tester, link);
        bool canShoot() => tester
            .widget<ButtonStyleButton>(find.byKey(const Key('polar-align-take-frame')))
            .enabled;
        link.send('polar_align.frame_started', {'frame_id': 'live-1', 'exposure_seconds': 1.0});
        await settle(tester);
        final status = {
          'state': 'adjusting',
          'stage': 'align',
          'camera': 'guide',
          'current_error_arcmin': 6.1,
          'last_frame': {'frame_id': 'live-0', 'solved': true},
        };
        rig.answers[_status] = status;
        unawaited(c.read(rigSnapshotRefreshProvider)());
        await settle(tester);
        expect(find.text(_turnAKnob), findsNothing);
        expect(find.text('Waiting for readings…'), findsOneWidget);
        if (look == Look.full) expect(canShoot(), isFalse);

        // Its end was missed: the rig waits for the next tap.
        rig.answers[_status] = {...status, 'waiting_for_capture': true};
        unawaited(c.read(rigSnapshotRefreshProvider)());
        await settle(tester);
        expect(find.text(_turnAKnob), findsOneWidget);
        if (look == Look.full) expect(canShoot(), isTrue);
        await closeLook(tester, c);
      },
    );

    testWidgets(
      '${look.title}: opened in the middle of a Single polar align photo, it asks for no knob until the photo is over',
      (tester) async {
        final link = RigLink();
        final rig = _singleRig();
        final c = await showLook(tester, look, rig, socket: link.call);
        await _open(tester, look);
        rig.answers[_status] = {
          'state': 'adjusting',
          'stage': 'align',
          'camera': 'guide',
          'current_error_arcmin': 6.1,
          'waiting_for_capture': false,
        };
        unawaited(c.read(rigSnapshotRefreshProvider)());
        await settle(tester);
        expect(find.text(_turnAKnob), findsNothing);
        expect(find.text('Waiting for readings…'), findsOneWidget);
        await _reading(tester, link, 1, 5);
        expect(find.text(_turnAKnob), findsOneWidget);
        await closeLook(tester, c);
      },
    );

    testWidgets(
      '${look.title}: in Single no knob is to be turned while the Polar Aligner turns it',
      (tester) async {
        final link = RigLink();
        final c = await showLook(tester, look, _singleRig(), socket: link.call);
        await _open(tester, look);
        await _run(tester, link);
        for (final state in ['probing', 'moving', 'settling']) {
          link.send('polar_align.correction', {'state': state, 'axis': 'azimuth', 'arcmin': 6.1, 'seconds': 2.0});
          await settle(tester);
          expect(find.text(_turnAKnob), findsNothing, reason: state);
          expect(find.byIcon(Icons.touch_app_outlined), findsNothing, reason: state);
        }
        // Nothing is measured before the user taps.
        link.send('polar_align.correction', {'state': 'measuring'});
        await settle(tester);
        expect(find.text(_turnAKnob), findsNothing);
        expect(find.text(_tapAgain), findsOneWidget);
        link.send('polar_align.frame_started', {'frame_id': 'live-1', 'exposure_seconds': 1.0});
        await settle(tester);
        expect(find.text(_tapAgain), findsNothing);
        expect(find.text('Waiting for readings…'), findsOneWidget);
        await _reading(tester, link, 1, 5);
        link.send('polar_align.correction', {'state': 'stopped', 'cause': 'stopped_by_user'});
        await settle(tester);
        expect(find.text(_turnAKnob), findsOneWidget, reason: 'by hand from here');
        await closeLook(tester, c);
      },
    );

    testWidgets(
      '${look.title}: a rig that restarted in the middle of a polar align run no longer shows its numbers',
      (tester) async {
        final link = RigLink();
        final c = await showLook(tester, look, _rig(), socket: link.call);
        await _open(tester, look);
        await _run(tester, link);
        final total = find.textContaining('6.1′ ± 0.3′');
        expect(total, findsWidgets);
        link.drop();
        await settle(tester);
        link.comeBack();
        await tester.pump(const Duration(seconds: 15));
        await settle(tester);
        expect(total, findsNothing);
        await closeLook(tester, c);
      },
    );
  }
}
