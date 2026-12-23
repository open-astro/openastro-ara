import 'dart:ui' show Tristate;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:openastroara/features/feature_list.dart';
import 'package:openastroara/state/equipment/mount_state.dart';
import 'package:openastroara/state/simple_preflight_state.dart';
import 'package:openastroara/state/sky_atlas/planetarium_selection_state.dart';
import 'package:openastroara/state/sky_atlas/sky_goto_state.dart';

import 'fake_rig.dart';
import 'looks.dart';
import 'way_in.dart';

/// What the review of the sideways phone found in its panels: the Polar
/// Aligner's Stop, the Sky Map's "there" and the calibration tabs.
const _telescope = '/api/v1/equipment/telescope';
const _aligner = '/api/v1/equipment/polaraligner';
const _stopInRun = '/api/v1/equipment/polaralign/correction/stop';

Finder _key(String key) => find.byKey(Key(key));

FakeRig _rig({bool moving = false}) => FakeRig({
  '/api/v1/equipment/polaralign/status': {'state': 'idle'},
  '/api/v1/equipment/polaralign/frame.jpg': onePixel,
  _aligner: {
    'present': true,
    'carrier': 'switch',
    'name': 'Polar base',
    'drivable': true,
    'moving': moving,
  },
});

/// Polar align on a phone held sideways, by itself or as Preflight's step.
Future<ProviderContainer> _polar(
  WidgetTester tester,
  FakeRig rig,
  RigLink link, {
  Size size = const Size(844, 390),
  double text = 1,
  bool preflight = false,
}) async {
  tester.platformDispatcher.textScaleFactorTestValue = text;
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
  final shell = await showLook(
    tester,
    Look.phone,
    rig,
    size: size,
    socket: link.call,
  );
  if (size.width > 700) {
    tester.view.padding = const FakeViewPadding(left: 47, right: 47, bottom: 21);
  }
  await settle(tester);
  if (!preflight) {
    await tapInPhoneMenu(tester, 'companion-section-polarAlign');
    await settle(tester);
    return shell;
  }
  final steps = shell.read(simplePreflightProvider.notifier)..start();
  await settle(tester);
  while (shell.read(simplePreflightProvider) != SimplePreflightStep.polarAlign) {
    steps.next();
    await settle(tester);
  }
  return shell;
}

Future<void> _measure(WidgetTester tester, RigLink link) async {
  link.send('polar_align.started', {
    'state': 'seeding',
    'stage': 'align',
    'camera': 'guide',
  });
  await settle(tester);
}

Future<void> _adjust(WidgetTester tester, RigLink link) async {
  await _measure(tester, link);
  link
    ..send('polar_align.frame_complete', {'frame_id': '0', 'solved': true})
    ..send('polar_align.progress', {
      'iteration': 0,
      'total_error_arcmin': 7.3,
      'altitude_error_arcmin': 6.2,
      'azimuth_error_arcmin': -3.8,
    });
  await settle(tester);
}

Future<void> _motors(
  WidgetTester tester,
  RigLink link, {
  bool stopped = false,
  String cause = 'stop_not_confirmed',
}) async {
  link.send('polar_align.correction', {
    'state': stopped ? 'stopped' : 'moving',
    if (stopped) 'cause': cause,
    'axis': 'azimuth',
    'arcmin': 3.8,
    'moves': 1,
  });
  await settle(tester);
}

Future<void> _press(WidgetTester tester, String key) async {
  await tester.ensureVisible(_key(key));
  await settle(tester);
  await tester.tap(_key(key));
  await settle(tester);
}

/// [key] stands whole in what the panel shows of its list, as it opened.
void _whole(WidgetTester tester, String key, {String? reason}) {
  final why = '$key${reason == null ? '' : ', $reason'}';
  expect(_key(key), findsOneWidget, reason: why);
  final at = tester.getRect(_key(key));
  final list = tester.getRect(
    find.ancestor(of: _key(key), matching: find.byType(SingleChildScrollView)).first,
  );
  expect(at.top, greaterThanOrEqualTo(list.top), reason: why);
  expect(at.bottom, lessThanOrEqualTo(list.bottom), reason: why);
}

/// Stop motors, and what the motors do or why they stopped.
void _stopInView(WidgetTester tester, {required bool stopped, String? reason}) {
  _whole(tester, 'polar-aligner-stop', reason: reason);
  expect(_key('polar-aligner-stop').hitTestable(), findsOneWidget, reason: reason);
  expect(tester.getSize(_key('polar-aligner-stop')).height, greaterThanOrEqualTo(44));
  _whole(tester, stopped ? 'polar-aligner-cause' : 'polar-aligner-status', reason: reason);
}

/// The Calibration mode, from a phone's menu or from the rail beside it.
Future<void> _calibration(WidgetTester tester) async {
  await settle(tester);
  final rail = _key('simple-rail-tab-calibration');
  if (rail.evaluate().isEmpty) {
    await tapInPhoneMenu(tester, 'companion-section-calibration');
  } else {
    await _press(tester, 'simple-rail-tab-calibration');
  }
  await settle(tester);
}

const _crab = PlanetariumSelection(
  name: 'Crab Nebula',
  kind: 'Nebula',
  raHours: 5.5,
  decDeg: 22,
  raJ2000Hours: 5.47,
  decJ2000Deg: 21.98,
  altDeg: 37,
  maxAltDeg: 71,
);

void main() {
  setUpAll(prepareLooks);

  for (final (size, preflight) in const [
    (Size(844, 390), false),
    (Size(844, 390), true),
    (Size(667, 375), false),
  ]) {
    final at = '${size.width.round()}x${size.height.round()}${preflight ? ' in Preflight' : ''}';

    testWidgets('sideways ($at) Stop motors, the status and the cause are in view with Frames closed and open', (tester) async {
      final link = RigLink();
      final rig = _rig();
      final shell = await _polar(tester, rig, link, size: size, preflight: preflight);
      await _adjust(tester, link);
      for (final frames in [false, true]) {
        if (frames) await _press(tester, 'simple-polar-frames');
        for (final stopped in [false, true]) {
          await _motors(tester, link, stopped: stopped);
          _stopInView(tester, stopped: stopped, reason: 'frames $frames');
          rig.told.clear();
          await tester.tap(_key('polar-aligner-stop'));
          await settle(tester);
          expect(rig.told, contains(_stopInRun));
        }
      }
      // The frames' settings stay in the same list.
      expect(_key('simple-polar-exposure'), findsOneWidget);
      await closeLook(tester, shell);
    });

    testWidgets('sideways ($at) Stop motors is in view while Ara measures', (tester) async {
      final link = RigLink();
      final shell = await _polar(tester, _rig(), link, size: size, preflight: preflight);
      await _measure(tester, link);
      for (final stopped in [false, true]) {
        await _motors(tester, link, stopped: stopped);
        _stopInView(tester, stopped: stopped);
      }
      await closeLook(tester, shell);
    });

    // Preflight's two columns had room for it.
    if (preflight) continue;
    testWidgets('sideways ($at) Stop motors is in view while the Polar Aligner goes back to its zero', (tester) async {
      final shell = await _polar(tester, _rig(moving: true), RigLink(), size: size);
      _stopInView(tester, stopped: false);
      await closeLook(tester, shell);
    });
  }

  testWidgets("sideways the Polar Aligner's Home, down the panel, brings Stop motors into view", (tester) async {
    final rig = _rig();
    final shell = await _polar(tester, rig, RigLink());
    await tester.ensureVisible(_key('polar-aligner-home'));
    await settle(tester);
    final list = tester.state<ScrollableState>(
      find.ancestor(of: _key('polar-aligner-home'), matching: find.byType(Scrollable)).first,
    );
    expect(list.position.pixels, greaterThan(100), reason: 'precondition: scrolled');
    rig.answers[_aligner] = {...rig.answers[_aligner]! as Map<String, Object?>, 'moving': true};
    await tester.tap(_key('polar-aligner-home'));
    await settle(tester);
    _stopInView(tester, stopped: false);
    await closeLook(tester, shell);
  });

  testWidgets('sideways at text size 2 Stop motors comes before the turns and the target', (tester) async {
    final link = RigLink();
    final shell = await _polar(tester, _rig(), link, text: 2);
    await _adjust(tester, link);
    for (final (frames, under) in [
      (false, 'simple-polar-turn-alt'),
      (true, 'simple-polar-bullseye'),
    ]) {
      if (frames) await _press(tester, 'simple-polar-frames');
      await _motors(tester, link);
      expect(
        tester.getRect(_key('polar-aligner-stop')).bottom,
        lessThan(tester.getRect(_key(under)).top),
      );
      expect(_key('polar-aligner-stop').hitTestable(), findsOneWidget, reason: under);
    }
    await closeLook(tester, shell);
  });

  testWidgets('sideways the Sky Map takes back "there" and offers Go to once the mount is elsewhere', (tester) async {
    final rig = _rig();
    final shell = await showLook(tester, Look.phone, rig, size: const Size(844, 390), socket: RigLink().call);
    await settle(tester);
    await follow(tester, Look.phone, const Way(['#simple-sky'], shows: '#sky'));
    await settle(tester);
    shell.read(planetariumSelectionProvider.notifier).set(_crab);
    await settle(tester);
    await settle(tester);
    final goTo = shell.read(skyGoToProvider.notifier);
    goTo.state = SkyGoTo(name: _crab.name, raHours: _crab.raHours, decDeg: _crab.decDeg, phase: SkyGoToPhase.going);
    await settle(tester);
    goTo.state = null;
    await settle(tester);
    expect(_key('simple-sky-goto-there'), findsOneWidget, reason: 'precondition: it arrived');

    final there = rig.answers[_telescope]! as Map<String, Object?>;
    Future<void> point(double dec) async {
      rig.answers[_telescope] = {
        ...there,
        'runtime': {
          ...there['runtime']! as Map<String, Object?>,
          'right_ascension_hours': _crab.raHours,
          'declination_degrees': dec,
        },
      };
      shell.invalidate(mountProvider);
      await settle(tester);
      await settle(tester);
    }

    await point(22.1);
    expect(_key('simple-sky-goto-there'), findsOneWidget, reason: 'a few arcminutes off is there');
    await point(-20);
    expect(_key('simple-sky-goto-there'), findsNothing);
    expect(find.text('There, and tracking'), findsNothing);
    expect(_key('simple-sky-goto').hitTestable(), findsOneWidget);
    // Passing by later is no arrival.
    await point(22);
    expect(_key('simple-sky-goto-there'), findsNothing);
    await closeLook(tester, shell);
  });

  for (final (look, size) in const [
    (Look.simple, Size(1280, 900)),
    (Look.phone, Size(1180, 820)),
    (Look.phone, Size(390, 844)),
    (Look.phone, Size(844, 390)),
  ]) {
    testWidgets('a screen reader stays on the calibration tab that it pressed at ${size.width.round()}x${size.height.round()}', (tester) async {
      final semantics = tester.ensureSemantics();
      final shell = await showLook(tester, look, FakeRig(), size: size);
      await _calibration(tester);
      for (final tab in ['darks', 'guide', 'flats']) {
        final button = _key('simple-calibration-tab-$tab');
        final pressed = tester.getSemantics(button).id;
        tester.semantics.tap(find.semantics.byPredicate((n) => n.id == pressed));
        await settle(tester);
        final now = tester.getSemantics(button);
        expect(now.id, pressed, reason: tab);
        expect(now.getSemanticsData().flagsCollection.isSelected, Tristate.isTrue, reason: tab);
      }
      semantics.dispose();
      await closeLook(tester, shell);
    });
  }

  testWidgets('the upright calibration panel stays where it was scrolled to when the tab changes', (tester) async {
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final shell = await showLook(tester, Look.phone, FakeRig(), size: const Size(390, 700));
    await _calibration(tester);
    ScrollableState list() => tester.state<ScrollableState>(
      find.ancestor(of: _key('simple-calibration-tab-flats'), matching: find.byType(Scrollable)).first,
    );
    final before = list();
    await tester.tap(_key('simple-calibration-tab-darks'));
    await settle(tester);
    expect(list(), same(before));
    await closeLook(tester, shell);
  });

  for (final text in [1.5, 2.0]) {
    testWidgets('sideways why the motors stopped, and Resume, stand where Stop motors was (text $text)', (tester) async {
      final link = RigLink();
      final shell = await _polar(tester, _rig(), link, text: text);
      await _adjust(tester, link);
      await _motors(tester, link);
      _whole(tester, 'polar-aligner-stop');
      await _motors(tester, link, stopped: true, cause: 'stopped_by_user');
      _whole(tester, 'polar-aligner-cause');
      expect(_key('polar-aligner-resume').hitTestable(), findsOneWidget);
      await closeLook(tester, shell);
    });
  }

  testWidgets('sideways an exposure being chosen stays open when the motors start and stop', (tester) async {
    final link = RigLink();
    final shell = await _polar(tester, _rig(), link);
    await _adjust(tester, link);
    await _press(tester, 'simple-polar-frames');
    await _press(tester, 'simple-polar-exposure');
    final wheel = find.byType(ListWheelScrollView);
    expect(wheel, findsOneWidget);
    final open = tester.state(find.ancestor(of: wheel, matching: find.byType(Scrollable)).first);
    await _motors(tester, link);
    expect(wheel, findsOneWidget);
    await _motors(tester, link, stopped: true, cause: 'timeout');
    expect(wheel, findsOneWidget);
    expect(open.mounted, isTrue);
    await closeLook(tester, shell);
  });
}
