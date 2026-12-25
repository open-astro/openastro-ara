import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:openastroara/screens/simple/simple_calibration.dart';
import 'package:openastroara/screens/simple/simple_focus_panel.dart';
import 'package:openastroara/state/focus/bahtinov_focus_state.dart';
import 'package:openastroara/state/imaging/capture_progress_state.dart';
import 'package:openastroara/state/sky_atlas/planetarium_selection_state.dart';
import 'package:openastroara/widgets/emergency_stop_button.dart';

import 'fake_rig.dart';
import 'looks.dart';
import 'way_in.dart';

/// Simple's words in the middle of the screen before the first picture: what
/// the shutter does in the mode that shows (#1911), and none while that already
/// runs.

const _upright = Size(390, 844);
const _side = Size(844, 390);
const _guiderAt = '/api/v1/equipment/guider';

Map<String, Object?> _guider(String state) => {
  _guiderAt: {
    'device_id': 'd',
    'state': 'connected',
    'name': 'OpenAstro Guider',
    'runtime': {'state': state},
  },
};

/// A rig where nothing runs, and a night whose flats are missing.
FakeRig _rig([Map<String, Object?> changes = const {}]) => FakeRig({
  '/api/v1/autofocus/state': {'state': 'idle'},
  '/api/v1/equipment/polaralign/status': {'state': 'idle'},
  ..._guider('stopped'),
  '/api/v1/calibration/sessions': {
    'items': [_noFlats],
    'has_more': false,
  },
  '/api/v1/calibration/sessions/night': _noFlats,
  ...changes,
});

const _noFlats = {
  'id': 'night',
  'target_name': 'Horsehead',
  'matching_flats_available': false,
  'matching_darks_available': true,
  'matching_bias_available': true,
};

/// M 42, high in the sky: a target the shutter starts at once.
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

Finder _key(String key) => find.byKey(Key(key));

final _hint = _key('simple-shutter-hint');

/// What the hint says; null while there is none.
String? _says(WidgetTester tester) => _hint.evaluate().isEmpty
    ? null
    : tester.widget<Text>(_hint).data;

String _at(Size s) => '${s.width.toInt()}x${s.height.toInt()}';

/// Simple before the first picture.
Future<ProviderContainer> _show(
  WidgetTester tester, {
  Size size = _upright,
  FakeRig? rig,
  RigLink? link,
}) async {
  final shell = await showLook(
    tester,
    Look.phone,
    rig ?? _rig(),
    size: size,
    frame: false,
    socket: (link ?? RigLink()).call,
  );
  await settle(tester);
  return shell;
}

/// Opens [mode] from the menu and closes its panel, which stands over the hint.
Future<void> _mode(WidgetTester tester, String mode) async {
  await tapInPhoneMenu(tester, 'companion-section-$mode');
  final close = _key('phone-sheet-close').hitTestable();
  if (close.evaluate().isNotEmpty) await tester.tap(close);
  await settle(tester);
}

typedef _Pick = void Function(ProviderContainer app, FakeRig rig, RigLink link);

void _asItOpens(ProviderContainer app, FakeRig rig, RigLink link) {}

/// Every hint: the mode, what is picked in it, and its words. In an order in
/// which one app can show them all: a pick stays for the ways after it.
final _ways = <(String, String, _Pick, String, String)>[
  ('Preview', 'preview', _asItOpens, 'Tap the shutter to take a frame', 'Toque no obturador para fazer um quadro'),
  ('Focus', 'focus', _asItOpens, 'Tap the shutter to start Autofocus', 'Toque no obturador para iniciar o foco automático'),
  (
    'Focus on Manual',
    'focus',
    (app, _, _) => app.read(mainFocusMethodProvider.notifier).pick(MainFocusMethod.bahtinov),
    'Tap the shutter to start the Bahtinov readout',
    'Toque no obturador para iniciar a leitura de Bahtinov',
  ),
  (
    'Focus on Offsets',
    'focus',
    (app, _, _) => app.read(simpleFocusOffsetsProvider.notifier).set(true),
    'Tap the shutter to calibrate the focus offsets',
    'Toque no obturador para calibrar os offsets de foco',
  ),
  (
    'Focus on the guide camera',
    'focus',
    (app, _, _) => app.read(simpleFocusScopeProvider.notifier).set(SimpleFocusScope.guide),
    "Tap the shutter to start the guide camera's live focus",
    'Toque no obturador para iniciar o foco ao vivo da câmera de guia',
  ),
  ('Polar align', 'polarAlign', _asItOpens, 'Tap the shutter to start Polar align', 'Toque no obturador para iniciar o alinhamento polar'),
  ('Guider', 'guide', _asItOpens, 'Tap the shutter to start guiding', 'Toque no obturador para iniciar a guiagem'),
  ('Plan with no target', 'plan', _asItOpens, 'Pick a target first', 'Escolha um alvo primeiro'),
  (
    'Plan with a target picked',
    'plan',
    (app, _, _) => app.read(planetariumSelectionProvider.notifier).set(_m42),
    'Tap the shutter to start the plan',
    'Toque no obturador para iniciar o plano',
  ),
  ('Calibration, Flats', 'calibration', _asItOpens, 'Tap the shutter to take the flats', 'Toque no obturador para fazer os flats'),
  (
    'Calibration, Darks',
    'calibration',
    (app, _, _) => app.read(simpleCalibrationTabProvider.notifier).set(SimpleCalibrationTab.darks),
    'Tap the shutter to take the darks and bias you need',
    'Toque no obturador para fazer os darks e bias que faltam',
  ),
  (
    'Calibration, Guide Camera',
    'calibration',
    (app, _, _) => app.read(simpleCalibrationTabProvider.notifier).set(SimpleCalibrationTab.guide),
    "Tap the shutter to take the guide camera's darks",
    'Toque no obturador para fazer os darks da câmera de guia',
  ),
  (
    'Calibration, Guide Camera once its darks are there',
    'calibration',
    (app, rig, link) {
      app.read(simpleCalibrationTabProvider.notifier).set(SimpleCalibrationTab.guide);
      rig.answers['$_guiderAt/darklibrary/status'] = {
        'connected': true,
        'status': {'dark_library_exists': true, 'defect_map_exists': false},
      };
      link.send('guider.dark_library.complete');
    },
    "Tap the shutter to map the guide camera's bad pixels",
    'Toque no obturador para mapear pixels ruins da guia',
  ),
];

void main() {
  setUpAll(prepareLooks);

  for (final (name, mode, pick, en, _) in _ways) {
    testWidgets('the hint in the middle says what the shutter does: $name', (tester) async {
      for (final size in [_upright, _side]) {
        final (rig, link) = (_rig(), RigLink());
        final shell = await _show(tester, size: size, rig: rig, link: link);
        await _mode(tester, mode);
        pick(shell, rig, link);
        await settle(tester);
        expect(_says(tester), en, reason: _at(size));
        await closeLook(tester, shell);
      }
    });
  }

  testWidgets('no hint in the middle while Calibration has nothing to do', (tester) async {
    // Its own night has every frame on file.
    final shell = await _show(tester, rig: FakeRig(_guider('stopped')));
    await _mode(tester, 'calibration');
    expect(_says(tester), isNull);
    await closeLook(tester, shell);
  });

  for (final (name, mode, changes) in [
    (
      'Focus',
      'focus',
      {
        '/api/v1/autofocus/state': {'job_id': 'j', 'state': 'running', 'phase': 'sweep'},
      },
    ),
    ('Guider', 'guide', _guider('calibrating')),
    (
      'Plan',
      'plan',
      {
        '/api/v1/sequences': {
          'items': [
            {'id': 'run', 'name': 'Horsehead', 'current_run_state': 'running'},
          ],
          'has_more': false,
        },
        '/api/v1/sequences/run/state': {'sequence_id': 'run', 'run_id': 'x', 'state': 'running'},
      },
    ),
  ]) {
    testWidgets('no hint in the middle while the routine of $name runs', (tester) async {
      final shell = await _show(tester, rig: _rig(changes));
      await _mode(tester, mode);
      expect(_key('simple-frame').hitTestable(), findsOneWidget, reason: 'nothing stands over it');
      expect(_says(tester), isNull);
      await closeLook(tester, shell);
    });
  }

  testWidgets("no hint in the middle while Preview's first frame is exposing", (tester) async {
    final shell = await _show(tester);
    expect(_says(tester), 'Tap the shutter to take a frame');
    final shot = shell.read(captureProgressProvider.notifier);
    shot.beginExposing(const Duration(seconds: 5));
    await settle(tester);
    expect(_says(tester), isNull);
    shot.reset();
    await settle(tester);
    expect(_says(tester), 'Tap the shutter to take a frame');
    await closeLook(tester, shell);
  });

  testWidgets("no hint in the middle while the guide camera's dark library is being built", (tester) async {
    final link = RigLink();
    final shell = await _show(tester, link: link);
    await _mode(tester, 'calibration');
    shell.read(simpleCalibrationTabProvider.notifier).set(SimpleCalibrationTab.guide);
    link.send('guider.dark_library.started');
    await settle(tester);
    expect(_says(tester), isNull);
    link.send('guider.dark_library.failed', {'error': 'no frames'});
    await settle(tester);
    expect(_says(tester), "Tap the shutter to take the guide camera's darks");
    await closeLook(tester, shell);
  });

  for (final (locale, text) in const [
    (Locale('en'), 1.0),
    (Locale('en'), 1.5),
    (Locale('en'), 2.0),
    (Locale('pt', 'BR'), 1.0),
    (Locale('pt', 'BR'), 1.5),
    (Locale('pt', 'BR'), 2.0),
  ]) {
    testWidgets('in $locale at text ${text}x every hint in the middle is whole and clear of the bars', (tester) async {
      final platform = tester.platformDispatcher
        ..textScaleFactorTestValue = text
        ..localesTestValue = [locale];
      addTearDown(platform.clearTextScaleFactorTestValue);
      addTearDown(platform.clearLocalesTestValue);
      for (final size in const [Size(360, 640), _upright, Size(667, 375), _side]) {
        final (rig, link) = (_rig(), RigLink());
        final shell = await _show(tester, size: size, rig: rig, link: link);
        for (final (name, mode, pick, en, pt) in _ways) {
          await _mode(tester, mode);
          pick(shell, rig, link);
          await settle(tester);
          final why = '$name at ${_at(size)}';
          expect(_says(tester), locale.languageCode == 'en' ? en : pt, reason: why);
          final p = tester.renderObject<RenderParagraph>(
            find.descendant(of: _hint, matching: find.byType(RichText)),
          );
          final at = tester.getRect(_hint);
          expect(p.didExceedMaxLines, isFalse, reason: why);
          expect(p.size.height, greaterThanOrEqualTo(p.getMinIntrinsicHeight(p.size.width)), reason: why);
          expect(p.size.width, greaterThanOrEqualTo(p.getMinIntrinsicWidth(double.infinity)), reason: '$why: a word is broken');
          expect(at.left >= 0 && at.right <= size.width, isTrue, reason: '$why: $at');
          expect(at.top, greaterThanOrEqualTo(tester.getRect(_key('simple-bell')).bottom), reason: '$why: under the strip');
          for (final bar in ['companion-deck', 'companion-side-bar']) {
            if (_key(bar).evaluate().isEmpty) continue;
            expect(at.overlaps(tester.getRect(_key(bar))), isFalse, reason: '$why: $bar');
          }
          expect(at.overlaps(tester.getRect(find.byType(EmergencyStopButton))), isFalse, reason: why);
          expect(tester.takeException(), isNull, reason: why);
        }
        await closeLook(tester, shell);
      }
    });
  }
}
