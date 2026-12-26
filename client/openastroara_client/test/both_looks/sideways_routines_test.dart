import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:openastroara/state/guider/guide_step_state.dart';
import 'package:openastroara/state/simple_preflight_state.dart';
import 'package:openastroara/widgets/imaging/guiding_strip.dart';

import 'fake_rig.dart';
import 'looks.dart';
import 'way_in.dart';

/// Focus, Polar align and the Guider on a phone held sideways: the main button
/// in view at the foot, and wide where the numbers are read from the mount.
const _size = Size(844, 390);
const _autofocus = '/api/v1/autofocus/state';
const _telescope = '/api/v1/equipment/telescope';

Map<String, Object?> _guider(String state, {bool ready = false}) => {
  '/api/v1/equipment/guider': {
    'device_id': 'd',
    'state': 'connected',
    'name': 'OpenAstro Guider',
    'runtime': {
      'state': state,
      if (state == 'guiding') ...{
        'rms_total_arcsec': 0.62,
        'rms_ra_arcsec': 0.44,
        'rms_dec_arcsec': 0.43,
      },
    },
  },
  '/api/v1/equipment/guider/live/calibration': <String, Object?>{},
  '/api/v1/equipment/guider/live/assistant': <String, Object?>{},
  if (ready)
    '/api/v1/equipment/guider/tuning': {
      'state': 'idle',
      'assistant_needed': false,
      'ready_tonight': true,
      'now': <String, Object?>{},
    },
};

FakeRig _rig([Map<String, Object?> changes = const {}]) => FakeRig({
  _autofocus: {'state': 'idle'},
  '/api/v1/equipment/polaralign/status': {'state': 'idle'},
  '/api/v1/equipment/polaralign/frame.jpg': onePixel,
  ..._guider('stopped'),
  ...changes,
});

final _sweep = {
  _autofocus: {
    'job_id': 'j',
    'state': 'running',
    'phase': 'sweep',
    'total_steps': 9,
    'completed_steps': 4,
    'probes': [
      for (final (i, hfr) in [6.0, 5.0, 4.0, 3.0].indexed)
        {
          'index': i,
          'phase': 'fine',
          'position': 1000 + i * 100,
          'hfr': hfr,
          'stars': 50,
          'kept': true,
        },
    ],
  },
};

Future<ProviderContainer> _open(
  WidgetTester tester,
  FakeRig rig,
  String mode, {
  RigLink? link,
  Size size = _size,
}) async {
  final shell = await showLook(
    tester,
    Look.phone,
    rig,
    size: size,
    socket: (link ?? RigLink()).call,
  );
  await settle(tester);
  await tapInPhoneMenu(tester, 'companion-section-$mode');
  await settle(tester);
  return shell;
}

/// A run up to its first live readings: the bolts are being turned.
Future<void> _turn(WidgetTester tester, RigLink link, {String? caution}) async {
  link.send('polar_align.started', {
    'state': 'seeding',
    'stage': 'align',
    'camera': 'guide',
  });
  await settle(tester);
  for (var i = 0; i < 2; i++) {
    link
      ..send('polar_align.frame_complete', {'frame_id': '$i', 'solved': true})
      ..send('polar_align.progress', {
        'iteration': i,
        'total_error_arcmin': 7.3,
        'altitude_error_arcmin': 6.2,
        'azimuth_error_arcmin': -3.8,
        'total_sigma_arcmin': 0.3,
        'altitude_sigma_arcmin': 0.2,
        'azimuth_sigma_arcmin': 0.2,
        'live_samples': i,
        'readout_caution': ?caution,
      });
    await settle(tester);
  }
}

Finder _key(String key) => find.byKey(Key(key));

Future<void> _press(WidgetTester tester, String key) async {
  await tester.ensureVisible(_key(key));
  await settle(tester);
  await tester.tap(_key(key));
  await settle(tester);
}

Rect _sheet(WidgetTester tester) => tester.getRect(_key('phone-sheet').last);

/// [key] is whole, under a finger and a finger high, at the panel's foot.
void _atTheFoot(WidgetTester tester, String key) {
  expect(_key(key).hitTestable(), findsOneWidget, reason: '$key is in view');
  final (sheet, button) = (_sheet(tester), tester.getRect(_key(key)));
  expect(button.height, greaterThanOrEqualTo(44), reason: key);
  expect(sheet.bottom - button.bottom, inInclusiveRange(0, 12), reason: key);
}

void main() {
  setUpAll(prepareLooks);

  testWidgets('sideways Focus has Autofocus at its foot, and it starts the run', (tester) async {
    final rig = _rig();
    final shell = await _open(tester, rig, 'focus');
    _atTheFoot(tester, 'simple-focus-go');
    // With the readings and the exposure over it, nothing to scroll for.
    expect(_key('simple-focus-af-exposure-15').hitTestable(), findsOneWidget);
    expect(_key('simple-focus-tools').hitTestable(), findsOneWidget);
    await _press(tester, 'simple-focus-go');
    expect(rig.told, contains('/api/v1/equipment/focuser/autofocus'));
    await closeLook(tester, shell);
  });

  testWidgets('sideways Focus picks the camera in its title', (tester) async {
    final shell = await _open(tester, _rig(), 'focus');
    final title = tester.getRect(_key('phone-sheet-title'));
    final guide = tester.getRect(_key('simple-focus-scope-guide'));
    expect(guide.center.dy, closeTo(title.center.dy, 4));
    await closeLook(tester, shell);
  });

  testWidgets('sideways Focus tools opens both tools in view', (tester) async {
    final shell = await _open(tester, _rig(), 'focus');
    expect(_key('simple-focus-tool-manual'), findsNothing);
    await _press(tester, 'simple-focus-tools');
    expect(_key('simple-focus-tool-manual').hitTestable(), findsOneWidget);
    expect(_key('simple-focus-tool-offsets').hitTestable(), findsOneWidget);
    // One opens in place, with its own Start and a way back.
    await _press(tester, 'simple-focus-tool-manual');
    _atTheFoot(tester, 'simple-focus-go');
    await _press(tester, 'simple-focus-back');
    expect(_key('simple-focus-af-exposure-5'), findsOneWidget);
    await closeLook(tester, shell);
  });

  testWidgets('sideways Focus draws the curve while autofocus runs, over its Cancel', (tester) async {
    final rig = _rig(_sweep);
    final shell = await _open(tester, rig, 'focus');
    final curve = tester.getRect(_key('focus-curve'));
    expect(curve.height, greaterThan(90));
    expect(curve.bottom, lessThanOrEqualTo(tester.getRect(_key('simple-focus-go')).top));
    expect(find.descendant(of: _key('simple-focus-go'), matching: find.text('Cancel autofocus')), findsOneWidget);
    await _press(tester, 'simple-focus-go');
    expect(rig.told, contains('/api/v1/autofocus/cancel'));
    await closeLook(tester, shell);
  });

  testWidgets('sideways Polar align is wide only while the bolts are turned, with the steps in its title', (tester) async {
    final link = RigLink();
    final shell = await _open(tester, _rig(), 'polarAlign', link: link);
    final narrow = _sheet(tester);
    _atTheFoot(tester, 'polar-align-home');
    await _turn(tester, link);
    final wide = _sheet(tester);
    expect(wide.width, greaterThan(narrow.width * 1.8));
    expect(wide.right, narrow.right);
    final title = tester.getRect(_key('phone-sheet-title'));
    expect(tester.getRect(find.text('Adjust')).center.dy, closeTo(title.center.dy, 16));
    _atTheFoot(tester, 'simple-polar-done');
    _atTheFoot(tester, 'simple-polar-start-over');
    await closeLook(tester, shell);
  });

  testWidgets('sideways Polar align shows both turns as large cards, with the numbers Ara gives', (tester) async {
    final link = RigLink();
    final shell = await _open(tester, _rig(), 'polarAlign', link: link);
    await _turn(tester, link);
    final (alt, az) = (
      tester.getRect(_key('simple-polar-turn-alt')),
      tester.getRect(_key('simple-polar-turn-az')),
    );
    expect(alt.top, az.top);
    expect(alt.right, lessThan(az.left));
    for (final (key, card, value) in [
      ('simple-polar-turn-alt', alt, '6.2′'),
      ('simple-polar-turn-az', az, '3.8′'),
    ]) {
      expect(card.height, greaterThan(150), reason: key);
      final number = find.descendant(of: _key(key), matching: find.text(value));
      expect(tester.getRect(number).height, greaterThan(45), reason: key);
      expect(
        find.descendant(of: _key(key), matching: find.textContaining('± 0.2′')),
        findsOneWidget,
        reason: 'how sure it is',
      );
    }
    expect(
      find.textContaining('7.3′ ± 0.3′', findRichText: true).hitTestable(),
      findsWidgets,
    );
    await closeLook(tester, shell);
  });

  testWidgets('sideways Polar align keeps the target and the frame settings behind Frames', (tester) async {
    final link = RigLink();
    final shell = await _open(tester, _rig(), 'polarAlign', link: link);
    await _turn(tester, link);
    await _press(tester, 'simple-polar-frames');
    expect(_key('simple-polar-bullseye').hitTestable(), findsOneWidget);
    expect(_key('simple-polar-exposure').hitTestable(), findsOneWidget);
    await _press(tester, 'simple-polar-frames');
    expect(_key('simple-polar-turn-alt').hitTestable(), findsOneWidget);
    await closeLook(tester, shell);
  });

  for (final (size, text) in const [
    (Size(667, 375), 1.0),
    (Size(844, 390), 1.0),
    (Size(844, 390), 1.6),
    (Size(1180, 820), 1.0),
  ]) {
    testWidgets('sideways a shifted Polar align shows what happened and Measure again without a scroll at ${size.width.round()}x${size.height.round()}, text $text', (tester) async {
      tester.platformDispatcher.textScaleFactorTestValue = text;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final link = RigLink();
      final rig = _rig();
      final shell = await _open(tester, rig, 'polarAlign', link: link, size: size);
      await _turn(tester, link, caution: 'mount_shifted');
      expect(tester.takeException(), isNull);
      expect(find.text('The mount or the camera shifted while the bolts were turned').hitTestable(), findsOneWidget);
      expect(_key('polar-align-measure-again').hitTestable(), findsOneWidget);
      _atTheFoot(tester, 'simple-polar-done');
      await tester.tap(_key('polar-align-measure-again'));
      await settle(tester);
      expect(rig.told, ['/api/v1/equipment/polaralign/remeasure']);
      await closeLook(tester, shell);
    });
  }

  testWidgets('sideways Start over ends the polar align run', (tester) async {
    final link = RigLink();
    final rig = _rig();
    final shell = await _open(tester, rig, 'polarAlign', link: link);
    await _turn(tester, link);
    rig.told.clear();
    await _press(tester, 'simple-polar-start-over');
    expect(rig.told, ['/api/v1/equipment/polaralign/stop']);
    await closeLook(tester, shell);
  });

  testWidgets('sideways the pole star question has its answers side by side', (tester) async {
    final mount = _rig().answers[_telescope]! as Map<String, Object?>;
    final shell = await _open(
      tester,
      _rig({
        _telescope: {
          ...mount,
          'runtime': {
            ...mount['runtime']! as Map<String, Object?>,
            'at_home': true,
          },
        },
      }),
      'polarAlign',
    );
    await _press(tester, 'polar-align-start');
    final yes = tester.getRect(_key('simple-pole-star-yes'));
    final no = tester.getRect(_key('simple-pole-star-no'));
    expect(yes.top, no.top);
    expect(yes.right, lessThan(no.left));
    expect(_key('simple-pole-star-cancel').hitTestable(), findsOneWidget);
    await closeLook(tester, shell);
  });

  testWidgets('sideways the Guider has four lines and Start, which asks before the mount moves', (tester) async {
    final rig = _rig();
    final shell = await _open(tester, rig, 'guide');
    expect(find.text('Once a night'), findsOneWidget);
    _atTheFoot(tester, 'guiding-step-start');
    final start = tester.getRect(_key('guiding-step-start')).top;
    for (var i = 1; i <= 4; i++) {
      final line = tester.getRect(_key('guiding-step-part-$i'));
      expect(line.bottom, lessThanOrEqualTo(start), reason: 'line $i in view');
    }
    _atTheFoot(tester, 'simple-guider-tab-tools');
    rig.told.clear();
    await _press(tester, 'guiding-step-start');
    expect(find.byType(Dialog), findsOneWidget);
    expect(rig.told, isEmpty);
    await closeLook(tester, shell);
  });

  testWidgets('sideways the Guider is wide while it guides: the graph beside the controls', (tester) async {
    final shell = await _open(tester, _rig(_guider('guiding', ready: true)), 'guide');
    expect(_sheet(tester).width, greaterThan(600));
    for (final value in ['0.62″', '0.44″', '0.43″']) {
      final number = find.descendant(
        of: _key('simple-guide-panel'),
        matching: find.text(value),
      );
      expect(number.hitTestable(), findsOneWidget, reason: value);
    }
    final graph = tester.getRect(_key('simple-guide-live-graph'));
    expect(graph.height, greaterThan(150));
    for (final control in [
      'simple-guider-dither-up',
      'simple-guider-calibration',
      'simple-guider-assistant-row',
      'simple-guider-tab-tools',
      'simple-guide-expert-settings',
    ]) {
      expect(_key(control).hitTestable(), findsOneWidget, reason: control);
      expect(tester.getRect(_key(control)).left, greaterThan(graph.right), reason: control);
    }
    // Tools takes the panel, and comes back.
    await _press(tester, 'simple-guider-tab-tools');
    expect(_key('simple-guide-live-graph'), findsNothing);
    await tester.tap(_key('simple-guider-tab-guide'));
    await settle(tester);
    expect(_key('simple-guide-live-graph'), findsOneWidget);
    await closeLook(tester, shell);
  });

  testWidgets('sideways the bigger guiding graph has its choices beside it', (tester) async {
    final shell = await showLook(
      tester,
      Look.phone,
      _rig(_guider('guiding', ready: true)),
      size: _size,
    );
    for (var i = 0; i < 20; i++) {
      shell.read(guideStepsProvider.notifier).add(
        GuideStep(
          at: DateTime(2026).add(Duration(seconds: i)),
          raPx: 0.3,
          decPx: -0.2,
          raArcsec: 0.4,
          decArcsec: -0.3,
          pixelScaleArcsec: 1.3,
        ),
      );
    }
    await settle(tester);
    await tester.tap(_key('simple-guide-bar'));
    await settle(tester);
    final graph = tester.getRect(_key('simple-guide-graph'));
    expect(graph.height, greaterThan(150));
    for (final choice in ['frames-50', 'height-auto', 'units-px', 'corrections-off']) {
      final at = _key('simple-guide-graph-$choice');
      expect(at.hitTestable(), findsOneWidget, reason: choice);
      expect(tester.getRect(at).left, greaterThan(graph.right), reason: choice);
    }
    // It draws the pulses the Corrections choice is about.
    GuideGraphPainter painter() => tester
        .widgetList<CustomPaint>(
          find.descendant(
            of: _key('simple-guide-graph'),
            matching: find.byType(CustomPaint),
          ),
        )
        .map((w) => w.painter)
        .whereType<GuideGraphPainter>()
        .single;
    expect((painter().compact, painter().corrections), (true, true));
    expect(painter().model.settings.showCorrections, isTrue);
    await _press(tester, 'simple-guide-graph-corrections-off');
    expect(painter().model.settings.showCorrections, isFalse);
    await closeLook(tester, shell);
  });

  testWidgets('sideways Preflight has each routine\'s button in view', (tester) async {
    final shell = await showLook(tester, Look.phone, _rig(), size: _size);
    final preflight = shell.read(simplePreflightProvider.notifier)..start();
    await settle(tester);
    for (final (step, button) in [
      (SimplePreflightStep.focus, 'simple-focus-go'),
      (SimplePreflightStep.polarAlign, 'polar-align-home'),
      (SimplePreflightStep.guide, 'guiding-step-start'),
    ]) {
      while (shell.read(simplePreflightProvider) != step) {
        preflight.next();
        await settle(tester);
      }
      expect(_key(button).hitTestable(), findsOneWidget, reason: '$step');
      // In the right half, under the thumb.
      expect(
        tester.getRect(_key(button)).left,
        greaterThan(_sheet(tester).center.dx - 1),
        reason: '$step',
      );
    }
    await closeLook(tester, shell);
  });

  for (final (size, text) in const [
    (Size(667, 375), 1.0),
    (Size(800, 360), 1.0),
    (Size(956, 440), 1.0),
    (Size(844, 390), 1.3),
    (Size(844, 390), 2.0),
  ]) {
    testWidgets('sideways the routines keep their main button in view at ${size.width.round()}x${size.height.round()}, text $text', (tester) async {
      tester.platformDispatcher.textScaleFactorTestValue = text;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      for (final (mode, button) in [
        ('focus', 'simple-focus-go'),
        ('polarAlign', 'simple-polar-done'),
        ('guide', 'guiding-step-start'),
      ]) {
        final link = RigLink();
        final shell = await _open(tester, _rig(), mode, link: link, size: size);
        if (mode == 'polarAlign') await _turn(tester, link);
        _atTheFoot(tester, button);
        expect(tester.takeException(), isNull, reason: mode);
        await closeLook(tester, shell);
      }
    });
  }
}
