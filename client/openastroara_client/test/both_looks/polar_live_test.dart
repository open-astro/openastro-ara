import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:openastroara/features/feature_list.dart';
import 'package:openastroara/screens/simple/simple_polar_panel.dart';
import 'package:openastroara/state/app_shell_state.dart';
import 'package:openastroara/state/settings/settings_nav.dart';
import 'package:openastroara/state/simple_mode_state.dart';
import 'package:openastroara/state/simple_preflight_state.dart';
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
        final rig = _rig({
          '/api/v1/profile/polar-align': {
            ...rigDefaults['polar-align']!,
            'loop_mode': 'single',
          },
        });
        final c = await showLook(tester, look, rig, socket: link.call);
        await _open(tester, look);
        await _run(tester, link);
        const what = 'Turn a knob, then tap Take frame';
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
