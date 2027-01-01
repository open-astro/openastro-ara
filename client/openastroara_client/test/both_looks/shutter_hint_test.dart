import 'dart:async';

import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:openastroara/screens/simple/simple_calibration.dart';
import 'package:openastroara/screens/simple/simple_focus_panel.dart';
import 'package:openastroara/screens/simple/simple_shell.dart' show SimpleSegment;
import 'package:openastroara/state/focus/bahtinov_focus_state.dart';
import 'package:openastroara/state/imaging/capture_progress_state.dart';
import 'package:openastroara/state/polar_align/polar_align_routine_state.dart';
import 'package:openastroara/state/settings/loaded_section.dart';
import 'package:openastroara/state/settings/site_settings_state.dart';
import 'package:openastroara/state/simple_preflight_state.dart';
import 'package:openastroara/state/simple_run_state.dart';
import 'package:openastroara/state/sky_atlas/planetarium_selection_state.dart';
import 'package:openastroara/widgets/emergency_stop_button.dart';

import 'fake_rig.dart';
import 'looks.dart';
import 'way_in.dart';

/// Simple's words in the middle of the screen before the first picture: what
/// the shutter does in the mode that shows (#1911), and none while that already
/// runs or, in Preflight, comes later by itself.

/// Dark at the rig's site, so a plan starts at once.
final _night = DateTime.utc(2026, 1, 11, 3).toLocal();
final _later = _night.add(const Duration(hours: 1));
final _laterAt = _hm(_later);
String _hm(DateTime t) => '${'${t.hour}'.padLeft(2, '0')}:${'${t.minute}'.padLeft(2, '0')}';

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

/// Plan's queue as given, whatever the rig has.
class _Queue extends SimpleRunNotifier {
  _Queue(this.run);
  final SimpleRun run;
  @override
  SimpleRun build() => run;
  @override
  Future<void> readFromRig({bool openWaiting = true}) async {}
}

Finder _key(String key) => find.byKey(Key(key));

final _hint = _key('simple-shutter-hint');

/// What the hint says; null while there is none.
String? _says(WidgetTester tester) => _hint.evaluate().isEmpty
    ? null
    : tester.widget<Text>(_hint).data;

/// Whether the shutter is live, as it tells a screen reader.
bool? _live(WidgetTester tester) => tester
    .widget<Semantics>(
      find
          .ancestor(
            of: _key('simple-shutter'),
            matching: find.byWidgetPredicate((w) => w is Semantics && w.properties.button == true),
          )
          .first,
    )
    .properties
    .enabled;

/// A plan whose one target rises at [rise].
SimpleRun _riseAt(DateTime rise) =>
    SimpleRun(sequenceId: 'q', targets: [SimpleTarget(name: 'M31', rise: rise)]);

String _at(Size s) => '${s.width.toInt()}x${s.height.toInt()}';

/// Simple before the first picture.
Future<ProviderContainer> _show(
  WidgetTester tester, {
  Size size = _upright,
  FakeRig? rig,
  RigLink? link,
  DateTime Function()? clock,
  List<Object> overrides = const [],
}) async {
  final shell = await showLook(
    tester,
    Look.phone,
    rig ?? _rig(),
    size: size,
    frame: false,
    socket: (link ?? RigLink()).call,
    clock: clock ?? () => _night,
    overrides: overrides,
  );
  await settle(tester);
  return shell;
}

/// Opens [mode] from the menu and closes its panel, which stands over the hint.
Future<void> _mode(WidgetTester tester, String mode) async {
  await tapInPhoneMenu(tester, 'companion-section-$mode');
  await _closePanel(tester);
}

Future<void> _closePanel(WidgetTester tester) async {
  final close = _key('phone-sheet-close').hitTestable();
  if (close.evaluate().isNotEmpty) await tester.tap(close);
  await settle(tester);
}

/// Starts Preflight and goes on to [step], with its panel closed.
Future<void> _preflight(WidgetTester tester, ProviderContainer app, SimplePreflightStep step) async {
  final steps = app.read(simplePreflightProvider.notifier)..start();
  while (app.read(simplePreflightProvider) != step) {
    steps.next();
    await settle(tester);
  }
  await settle(tester);
  await _closePanel(tester);
  expect(app.read(simplePreflightProvider), step);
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
    'Toque no obturador para iniciar o foco ao vivo da câmera de guiagem',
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
  (
    'Plan while the site is not in',
    'plan',
    (app, rig, _) {
      app.read(planetariumSelectionProvider.notifier).set(_m42);
      rig.answers.remove('/api/v1/profile/site');
      app.read(siteSettingsProvider.notifier).state = const LoadedSection();
    },
    'Not known yet when it gets dark. Pick Now or a time in Plan.',
    'Ainda não se sabe quando escurece. Escolha Agora ou um horário no Plano.',
  ),
  (
    'Plan with an hour picked',
    'plan',
    (app, _, _) {
      app.read(planetariumSelectionProvider.notifier).set(_m42);
      app.read(simpleRunProvider.notifier).pickStart(_later);
    },
    'Tap the shutter. The plan waits until $_laterAt, then starts',
    'Toque no obturador. O plano espera até $_laterAt e então começa',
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
    'Toque no obturador para fazer os darks da câmera de guiagem',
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
    'Toque no obturador para mapear os pixels ruins',
  ),
];

/// Last of all: its queue stays, so that Plan has no other words after it.
final (String, String, _Pick, String, String) _toRise = (
  'Plan with a target that is down',
  'plan',
  (app, _, _) => app.read(simpleRunProvider.notifier).state = _riseAt(DateTime(2100, 1, 1, 23, 58)),
  'The target rises at 23:58. You can start the plan then.',
  'O alvo nasce às 23:58. Você pode iniciar o plano nessa hora.',
);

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

  for (final size in [_upright, _side]) {
    testWidgets('at ${_at(size)} with the site not in, the sheet picks no start and says so, and Now can be tapped', (tester) async {
      final rig = _rig()..answers.remove('/api/v1/profile/site');
      final shell = await _show(tester, size: size, rig: rig);
      shell.read(planetariumSelectionProvider.notifier).set(_m42);
      await _mode(tester, 'plan');
      expect(_says(tester), 'Not known yet when it gets dark. Pick Now or a time in Plan.');
      await tester.tap(_key('simple-settings'));
      await settle(tester);
      expect(find.text('Starts now'), findsNothing);
      if (size == _side) {
        await tester.tap(_key('simple-run-starts-open'));
        await settle(tester);
      }
      SimpleSegment segment(String name) => tester.widget(_key('simple-run-start-$name'));
      expect([segment('now').selected, segment('time').selected], [false, false]);
      await tester.ensureVisible(_key('simple-run-start-now'));
      await settle(tester);
      await tester.tap(_key('simple-run-start-now').hitTestable());
      await settle(tester);
      expect(segment('now').selected, isTrue);
      expect(shell.read(simpleRunProvider).start.pick, (at: null, made: _night));
      await closeLook(tester, shell);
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
    (
      'Polar align',
      'polarAlign',
      {
        '/api/v1/equipment/polaralign/status': {'state': 'seeding'},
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

  testWidgets('no hint in the middle while the mount goes Home for Polar align', (tester) async {
    final rig = _rig();
    final shell = await _show(tester, rig: rig);
    await tapInPhoneMenu(tester, 'companion-section-polarAlign');
    await tester.tap(_key('polar-align-home').hitTestable());
    await settle(tester);
    // Where the run starts from is asked first.
    await tester.tap(_key('simple-pole-star-yes').hitTestable());
    await settle(tester);
    expect(rig.told, contains('/api/v1/equipment/telescope/home'));
    await _closePanel(tester);
    expect(_says(tester), isNull);
    // The mount never moved: nothing goes on any more.
    await tester.pump(const Duration(seconds: 4));
    await settle(tester);
    expect(_says(tester), 'Tap the shutter to start Polar align');
    await closeLook(tester, shell);
  });

  testWidgets('no hint in the middle while the rig is asked to start Polar align', (tester) async {
    final shell = await _show(tester);
    await _mode(tester, 'polarAlign');
    final answer = Completer<void>();
    unawaited(shell.read(polarAlignActionProvider.notifier).run((_) => answer.future, describe: (_) => null));
    await settle(tester);
    expect(_says(tester), isNull);
    answer.complete();
    await settle(tester);
    expect(_says(tester), 'Tap the shutter to start Polar align');
    await closeLook(tester, shell);
  });

  for (final size in [_upright, _side]) {
    testWidgets('at ${_at(size)} no hint in the middle while the Guiding step moves the mount', (tester) async {
      // The guider itself does nothing yet.
      final rig = _rig({
        '$_guiderAt/tuning': {'state': 'moving'},
      });
      final shell = await _show(tester, size: size, rig: rig);
      await tapInPhoneMenu(tester, 'companion-section-guide');
      expect(find.text('Moving to the tuning spot…'), findsOneWidget);
      await _closePanel(tester);
      expect(_key('simple-frame').hitTestable(), findsOneWidget, reason: 'nothing stands over it');
      expect(_says(tester), isNull);
      rig.answers['$_guiderAt/tuning'] = {'state': 'stopped'};
      await tester.pump(const Duration(seconds: 1));
      await settle(tester);
      expect(_says(tester), 'Tap the shutter to start guiding');
      await closeLook(tester, shell);
    });
  }

  testWidgets("no hint in the middle on Preflight's Guide step, where the plan starts guiding", (tester) async {
    final shell = await _show(tester);
    await _preflight(tester, shell, SimplePreflightStep.guide);
    expect(_key('simple-frame').hitTestable(), findsOneWidget, reason: 'nothing stands over it');
    expect(_says(tester), isNull);
    // Its panel says so, and Guider by itself still has the words.
    await tester.tap(_key('simple-settings'));
    await settle(tester);
    expect(find.text('Guiding starts by itself when imaging starts.'), findsOneWidget);
    await _mode(tester, 'guide');
    expect(_says(tester), 'Tap the shutter to start guiding');
    await closeLook(tester, shell);
  });

  testWidgets("no hint in the middle on Preflight's Plan step once a target is picked", (tester) async {
    final shell = await _show(tester);
    await _preflight(tester, shell, SimplePreflightStep.plan);
    expect(_says(tester), 'Pick a target first');
    shell.read(planetariumSelectionProvider.notifier).set(_m42);
    await settle(tester);
    expect(_key('simple-frame').hitTestable(), findsOneWidget, reason: 'nothing stands over it');
    expect(_says(tester), isNull);
    // Its sheet says when imaging starts, and Plan by itself has the words.
    await tester.tap(_key('simple-settings'));
    await settle(tester);
    expect(find.text('Imaging starts after focus and polar alignment.'), findsOneWidget);
    await _mode(tester, 'plan');
    expect(_says(tester), 'Tap the shutter to start the plan');
    await closeLook(tester, shell);
  });

  testWidgets("the hint in the middle says when a plan's target that is down rises; at its rise it says to start", (tester) async {
    var now = _night;
    final shell = await _show(
      tester,
      clock: () => now,
      overrides: [
        simpleRunProvider.overrideWith(
          () => _Queue(_riseAt(now.add(const Duration(seconds: 5)))),
        ),
      ],
    );
    await _mode(tester, 'plan');
    expect((_says(tester), _live(tester)), ('The target rises at ${_hm(_night)}. You can start the plan then.', false));
    now = now.add(const Duration(seconds: 5));
    await tester.pump(const Duration(seconds: 5));
    await tester.pump();
    expect((_says(tester), _live(tester)), ('Tap the shutter to start the plan', true));
    await closeLook(tester, shell);
  });

  testWidgets('the hint in the middle says tomorrow for a start past this night', (tester) async {
    final at = _night.add(const Duration(hours: 22));
    final shell = await _show(
      tester,
      overrides: [
        simpleRunProvider.overrideWith(
          () => _Queue(
            SimpleRun(
              sequenceId: 'q',
              targets: const [SimpleTarget(name: 'M31')],
              start: SimpleStartHour(onRig: at),
            ),
          ),
        ),
      ],
    );
    await _mode(tester, 'plan');
    expect(_says(tester), 'Tap the shutter. The plan waits until ${_hm(at)} tomorrow, then starts');
    await closeLook(tester, shell);
  });
  testWidgets('at midnight the hint says tomorrow no more', (tester) async {
    var now = DateTime(_night.year, _night.month, _night.day, 23, 58);
    final shell = await _show(
      tester,
      clock: () => now,
      overrides: [
        simpleRunProvider.overrideWith(
          () => _Queue(
            SimpleRun(
              sequenceId: 'q',
              targets: const [SimpleTarget(name: 'M31')],
              start: SimpleStartHour(onRig: DateTime(now.year, now.month, now.day + 1, 20)),
            ),
          ),
        ),
      ],
    );
    await _mode(tester, 'plan');
    expect(_says(tester), 'Tap the shutter. The plan waits until 20:00 tomorrow, then starts');
    now = now.add(const Duration(minutes: 5));
    await tester.pump(const Duration(minutes: 5));
    await tester.pump();
    expect(_says(tester), 'Tap the shutter. The plan waits until 20:00, then starts');
    await closeLook(tester, shell);
  });
  testWidgets("a target that rose while the device slept can be started 10 s after it wakes", (tester) async {
    var now = _night;
    final shell = await _show(
      tester,
      clock: () => now,
      overrides: [
        simpleRunProvider.overrideWith(() => _Queue(_riseAt(now.add(const Duration(hours: 1))))),
      ],
    );
    await _mode(tester, 'plan');
    expect((_says(tester), _live(tester)), ('The target rises at $_laterAt. You can start the plan then.', false));
    // Asleep: the clock goes on, the app's timers stand still.
    now = now.add(const Duration(hours: 2));
    await tester.pump(const Duration(seconds: 10));
    await tester.pump();
    expect((_says(tester), _live(tester)), ('Tap the shutter to start the plan', true));
    await closeLook(tester, shell);
  });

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
        for (final (name, mode, pick, en, pt) in [..._ways, _toRise]) {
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
