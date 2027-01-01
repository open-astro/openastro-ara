import 'dart:async';

import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:openastroara/features/feature_list.dart';
import 'package:openastroara/models/sequence/imaging_run_body.dart';
import 'package:openastroara/models/sequence/sequence_summary.dart';
import 'package:openastroara/state/app_locale_state.dart';
import 'package:openastroara/state/equipment/flat_panel_state.dart';
import 'package:openastroara/state/equipment/focuser_state.dart';
import 'package:openastroara/state/focus/autofocus_live_state.dart';
import 'package:openastroara/state/guider/guider_state.dart';
import 'package:openastroara/state/guider/guiding_assistant_state.dart';
import 'package:openastroara/state/sequencer/sequence_list_state.dart';
import 'package:openastroara/state/simple_calibration_state.dart';
import 'package:openastroara/state/simple_run_state.dart';
import 'package:openastroara/state/sky_atlas/planetarium_selection_state.dart';
import 'package:openastroara/state/stop_state.dart';
import 'package:openastroara/widgets/emergency_stop_button.dart';

import 'fake_rig.dart';
import 'looks.dart';
import 'way_in.dart';

/// A stop that fails, is refused, is lost or is not sent leaves a message until
/// the person closes it or a later stop works, with Send again (#2500).

const _mount = '/api/v1/equipment/telescope';
const _abort = '$_mount/abort';
const _guider = '/api/v1/equipment/guider';
const _polar = '/api/v1/equipment/polaralign';
const _run = '/api/v1/sequences/run';
const _focuser = '/api/v1/equipment/focuser';
const _flat = '/api/v1/equipment/flatdevice';
const _autofocus = '/api/v1/autofocus';

final _again = find.text('Send again').hitTestable();

/// How a stop fails: its name, and what the rig does with a write to a path.
final _failures = <(String, void Function(FakeRig rig, String path))>[
  (
    'is refused',
    // A 409 to a Cancel of autofocus only says that none runs.
    (rig, path) => rig.refuse[path] = (
      path.startsWith(_autofocus) ? 500 : 409,
      'The mount said no.',
    ),
  ),
  ('is lost', (rig, path) => rig.lost[path] = () {}),
];

/// Up all night at the fake rig's 41° north, whatever the hour the test runs.
const _polaris = PlanetariumSelection(
  name: 'Polaris',
  kind: 'Star',
  raHours: 3.0,
  decDeg: 89.3,
  raJ2000Hours: 2.53,
  decJ2000Deg: 89.26,
  altDeg: 41,
  maxAltDeg: 41.7,
);

const _idleGuider = <String, Object?>{
  _guider: {
    'device_id': 'd',
    'state': 'connected',
    'name': 'OpenAstro Guider',
    'runtime': {'state': 'idle'},
  },
};

const _planRuns = <String, Object?>{
  '$_run/state': {
    'sequence_id': 'run',
    'state': 'running',
    'current_block_name': 'Ha',
  },
};

/// The same plan as Simple Mode has it.
final _planInSimple = <Object>[
  simpleRunProvider.overrideWith(_Plan.new),
  sequenceRunStateProvider.overrideWith(_Imaging.new),
];

class _Plan extends SimpleRunNotifier {
  @override
  SimpleRun build() {
    super.build();
    return const SimpleRun(
      sequenceId: 'run',
      started: true,
      targets: [
        SimpleTarget(
          name: 'Ha',
          raDeg: 80,
          decDeg: 34,
          steps: [
            FilterPlanStep(
              filterName: 'Red',
              exposureSeconds: 300,
              frameCount: 9,
            ),
          ],
        ),
      ],
    );
  }

  @override
  Future<void> readFromRig({bool openWaiting = true}) async {}
}

class _Imaging extends SequenceRunStateNotifier {
  @override
  Future<SequenceRunStateInfo?> build() async => const SequenceRunStateInfo(
    sequenceId: 'run',
    runId: 'r',
    state: SequenceRunState.running,
    currentBlockName: 'Ha',
  );
}

class _CalibrationStarted extends SimpleCalibrationNotifier {
  @override
  SimpleCalibrationRun? build() => (sequenceId: 'cal', total: 48);
}

class _Calibrating extends SimpleCalibrationRunStateNotifier {
  @override
  Future<SequenceRunStateInfo?> build() async => const SequenceRunStateInfo(
    sequenceId: 'cal',
    state: SequenceRunState.running,
    framesCaptured: 12,
  );
}

/// [device] as the fake rig has it, with [runtime] over its own.
Map<String, Object?> _with(String device, Map<String, Object?> runtime) {
  final now = rigAnswers()[device]! as Map<String, Object?>;
  return {
    device: {
      ...now,
      'runtime': {...now['runtime']! as Map<String, Object?>, ...runtime},
    },
  };
}

Future<void> _press(WidgetTester tester, Finder what) async {
  if (what.evaluate().isEmpty) fail('nothing to press: $what');
  await Scrollable.ensureVisible(what.evaluate().first, alignment: 0.5);
  await tester.pump();
  await tester.tap(what.hitTestable().first);
  await settle(tester);
}

Finder _key(String key) => find.byKey(Key(key));

/// One Stop: its look, what the rig is like, the path it goes to, what may
/// still move, and how the person comes to it and presses it.
class _Stop {
  const _Stop(
    this.name,
    this.looks,
    this.path,
    this.words,
    this.press, {
    this.rig = const {},
    this.overrides = const [],
    this.setUp,
  });

  final String name;
  final List<Look> looks;
  final String path;
  final String words;
  final Map<String, Object?> rig;
  final List<Object> overrides;

  /// Leads to the Stop; [press] can then press it again and again.
  final Future<void> Function(
    WidgetTester tester,
    Look look,
    ProviderContainer shell,
    RigLink link,
  )?
  setUp;
  final Future<void> Function(WidgetTester tester) press;
}

Future<void> _open(WidgetTester tester, Look look, Way way) async =>
    expect(await follow(tester, look, way), isNull);

Future<void> _polarRuns(WidgetTester tester, Look look, RigLink link) async {
  await _open(
    tester,
    look,
    look == Look.full
        ? const Way(['Checklist', 'Polar align'], shows: '#polar-align-home')
        : const Way(['section:polarAlign'], shows: '#polar-align-home'),
  );
  link.send('polar_align.started', {
    'state': 'seeding',
    'stage': 'align',
    'camera': 'guide',
  });
  await settle(tester);
}

final _slews = _with(_mount, {'state': 'slewing'});

final _focuserMoves = _with(_focuser, {'state': 'moving'});
final _coverMoves = _with(_flat, {'state': 'cover_moving', 'cover_open': false});
const _autofocusRuns = <String, Object?>{
  '$_autofocus/state': {'state': 'running'},
};

const _focuserWindow = Way([
  'tip:Settings',
  '#simple-menu-nav-Focuser',
], shows: '#simple-device-focuser');
const _focuserPage = Way(['tip:Focuser'], shows: '#focuser-stop');
const _flatWindow = Way([
  'tip:Settings',
  '#simple-menu-nav-Flat panel',
], shows: '#simple-device-flat');
const _flatPage = Way(['tip:Flat Panel'], shows: '#flat-cover-stop');
const _smartFocus = Way(['Checklist', 'Smart Focus'], shows: 'Main telescope');

final _stops = <_Stop>[
  _Stop(
    'Stop the mount on the sky card',
    const [Look.simple, Look.phone],
    _abort,
    'The mount may still move',
    (tester) => _press(tester, _key('simple-sky-goto-stop')),
    setUp: (tester, look, shell, _) async {
      await _open(tester, look, const Way(['#simple-sky'], shows: '#sky'));
      shell.read(planetariumSelectionProvider.notifier).set(_polaris);
      await settle(tester);
      await _press(tester, _key('simple-sky-goto'));
      await tester.pump(const Duration(seconds: 4));
      await settle(tester);
      await _press(tester, _key('simple-sky-goto-move'));
    },
  ),
  _Stop(
    "the Mount window's Stop",
    const [Look.simple, Look.phone],
    _abort,
    'The mount may still move',
    (tester) => _press(tester, _key('simple-mount-pad-stop')),
    rig: {..._slews, ..._idleGuider},
    setUp: (tester, look, _, _) => _open(
      tester,
      look,
      const Way([
        'tip:Settings',
        '#simple-menu-nav-Mount',
      ], shows: '#simple-mount-pad-stop'),
    ),
  ),
  _Stop(
    "the Mount page's Stop",
    const [Look.full],
    _abort,
    'The mount may still move',
    (tester) => _press(
      tester,
      find.descendant(
        of: find.byType(OutlinedButton),
        matching: find.text('Stop'),
      ),
    ),
    rig: {..._slews, ..._idleGuider},
    setUp: (tester, look, _, _) =>
        _open(tester, look, const Way(['tip:Mount'], shows: '#mount_find_home')),
  ),
  _Stop(
    'STOP MOUNT',
    const [Look.full],
    _abort,
    'The mount may still move',
    (tester) =>
        _press(tester, find.byKey(const ValueKey('stop_mount_button'))),
    setUp: (tester, _, _, link) async {
      link.send('telescope.slew_started');
      await settle(tester);
    },
  ),
  _Stop(
    'Stop plan',
    const [Look.simple, Look.phone],
    '$_run/stop',
    'The plan may still run',
    (tester) async {
      await _press(tester, _key('simple-run-stop'));
      await _press(tester, _key('simple-run-stop-confirm'));
    },
    overrides: _planInSimple,
    setUp: (tester, look, _, _) =>
        _open(tester, look, const Way(['section:plan', 'fold:#simple-settings'], shows: '#simple-run-stop')),
  ),
  _Stop(
    'Abort on the Sequence tab',
    const [Look.full],
    '$_run/abort',
    'The plan may still run',
    (tester) async {
      await _press(tester, find.text('Abort'));
      await _press(tester, find.text('Abort run'));
    },
    rig: _planRuns,
    setUp: (tester, _, shell, _) async {
      shell.read(selectedSequenceIdProvider.notifier).select('run');
      await settle(tester);
    },
  ),
  _Stop(
    "the rotator's Stop",
    const [Look.simple, Look.phone],
    '/api/v1/equipment/rotator/halt',
    'The rotator may still turn',
    (tester) => _press(tester, _key('simple-rotator-hub')),
    rig: _with('/api/v1/equipment/rotator', {'state': 'moving'}),
    setUp: (tester, look, _, _) => _open(
      tester,
      look,
      const Way([
        'tip:Settings',
        '#simple-menu-nav-Rotator',
      ], shows: '#simple-rotator-hub'),
    ),
  ),
  _Stop(
    "the Rotator page's Stop",
    const [Look.full],
    '/api/v1/equipment/rotator/halt',
    'The rotator may still turn',
    (tester) => _press(tester, _key('rotator-stop')),
    rig: _with('/api/v1/equipment/rotator', {'state': 'moving'}),
    setUp: (tester, look, _, _) =>
        _open(tester, look, const Way(['tip:Rotator'], shows: '#rotator-stop')),
  ),
  _Stop(
    'Stop guiding',
    const [Look.full],
    '$_guider/stop',
    'Guiding may still move the mount',
    (tester) => _press(tester, _key('guide-toggle-button')),
    setUp: (tester, look, _, _) =>
        _open(tester, look, const Way(['Live'], shows: '#guide-toggle-button')),
  ),
  _Stop(
    'Stop calibration',
    const [Look.simple, Look.phone],
    '/api/v1/sequences/cal/stop',
    'The calibration frames may still go on',
    (tester) => _press(tester, _key('simple-calibration-panel-stop')),
    overrides: [
      simpleCalibrationProvider.overrideWith(_CalibrationStarted.new),
      simpleCalibrationRunStateProvider.overrideWith(_Calibrating.new),
    ],
    setUp: (tester, look, _, _) => _open(
      tester,
      look,
      const Way(
        ['section:calibration'],
        shows: '#simple-calibration-panel-stop',
      ),
    ),
  ),
  _Stop(
    'Stop of the Guiding step',
    Look.values,
    '$_guider/tuning/stop',
    'The Guiding step may still move the mount',
    (tester) => _press(tester, _key('guiding-step-stop')),
    rig: const {
      ..._idleGuider,
      '$_guider/tuning': {'state': 'calibrating'},
    },
    setUp: (tester, look, _, _) => _open(
      tester,
      look,
      Way([
        if (look == Look.full) ...[
          'Checklist',
          'Guiding',
        ] else
          'section:guide',
      ], shows: '#guiding-step-stop'),
    ),
  ),
  _Stop(
    'Stop of the Guiding Assistant',
    Look.values,
    '$_guider/live/assistant/stop',
    'The Guiding Assistant may still move the mount',
    (tester) => _press(
      tester,
      tester.any(_key('guiding-assistant-stop'))
          ? _key('guiding-assistant-stop')
          : _key('simple-guider-assistant'),
    ),
    rig: const {
      ..._idleGuider,
      '$_guider/live/assistant': {
        'connected': true,
        'state': 'measuring_backlash',
      },
    },
    setUp: (tester, look, _, _) => _open(
      tester,
      look,
      look == Look.full
          ? const Way([
              'Live',
              '#guide-camera-button',
              '#guide-camera-assistant',
            ], shows: '#guiding-assistant-stop')
          : const Way([
              'section:guide',
              '#simple-guider-tab-tools',
            ], shows: '#simple-guider-assistant'),
    ),
  ),
  _Stop(
    'Stop of polar alignment',
    const [Look.simple, Look.phone],
    '$_polar/stop',
    'Polar alignment may still move the mount',
    // Upright the shutter is the Stop.
    (tester) => _press(
      tester,
      tester.any(_key('simple-polar-stop'))
          ? _key('simple-polar-stop')
          : _key('simple-shutter'),
    ),
    rig: const {
      ..._idleGuider,
      '$_polar/status': {'state': 'idle'},
    },
    setUp: (tester, look, _, link) => _polarRuns(tester, look, link),
  ),
  _Stop(
    'Stop of polar alignment in the Checklist',
    const [Look.full],
    '$_polar/stop',
    'Polar alignment may still move the mount',
    (tester) => _press(tester, _key('polar-align-stop')),
    rig: const {
      ..._idleGuider,
      '$_polar/status': {'state': 'idle'},
    },
    setUp: (tester, look, _, link) => _polarRuns(tester, look, link),
  ),
  for (final (looks, way, key) in [
    (const [Look.simple, Look.phone], _focuserWindow, 'simple-focuser-stop'),
    (const [Look.full], _focuserPage, 'focuser-stop'),
  ])
    _Stop(
      'Stop of the focuser ($key)',
      looks,
      '$_focuser/halt',
      'The focuser may still move',
      (tester) => _press(tester, _key(key)),
      rig: _focuserMoves,
      setUp: (tester, look, _, _) => _open(tester, look, way),
    ),
  _Stop(
    "the Bahtinov mask's Stop of the focuser",
    const [Look.full],
    '$_focuser/halt',
    'The focuser may still move',
    (tester) => _press(tester, _key('manual-focus-stop')),
    rig: _focuserMoves,
    setUp: (tester, look, _, _) async {
      await _open(tester, look, _smartFocus);
      await _press(tester, find.text('Bahtinov mask'));
    },
  ),
  for (final (looks, way, key) in [
    (const [Look.simple, Look.phone], _focuserWindow, 'simple-focuser-autofocus'),
    (const [Look.full], _focuserPage, 'focuser-autofocus-cancel'),
    (const [Look.full], _smartFocus, 'smart-focus-cancel'),
  ])
    _Stop(
      'Cancel of autofocus ($key)',
      looks,
      '$_autofocus/cancel',
      'Autofocus may still move the focuser',
      (tester) => _press(tester, _key(key)),
      rig: _autofocusRuns,
      setUp: (tester, look, _, _) => _open(tester, look, way),
    ),
  for (final (looks, way, key) in [
    (const [Look.simple, Look.phone], _flatWindow, 'simple-flat-cover-stop'),
    (const [Look.full], _flatPage, 'flat-cover-stop'),
  ])
    _Stop(
      'Stop of the cover ($key)',
      looks,
      '$_flat/halt',
      'The cover may still move',
      (tester) => _press(tester, _key(key)),
      rig: _coverMoves,
      setUp: (tester, look, _, _) => _open(tester, look, way),
    ),
];

void main() {
  setUpAll(prepareLooks);

  for (final stop in _stops) {
    for (final look in stop.looks) {
      Future<(FakeRig, ProviderContainer)> there(WidgetTester tester) async {
        final rig = FakeRig(stop.rig);
        final link = RigLink();
        final shell = await showLook(
          tester,
          look,
          rig,
          socket: link.call,
          overrides: stop.overrides,
        );
        await stop.setUp?.call(tester, look, shell, link);
        // As the rig answers a command of a plan.
        rig.replies[stop.path] = {'operation_id': 'op'};
        return (rig, shell);
      }

      int sent(FakeRig rig) => rig.told.where((p) => p == stop.path).length;

      for (final (what, fails) in _failures) {
        testWidgets(
          '${look.title}: ${stop.name} that $what says so until a stop works, and Send again sends one more',
          (tester) async {
            final (rig, shell) = await there(tester);
            fails(rig, stop.path);
            await stop.press(tester);
            expect(sent(rig), 1);
            await tester.pump(const Duration(minutes: 10));
            await settle(tester);
            expect(find.textContaining(stop.words).hitTestable(), findsOneWidget);
            await _press(tester, _again);
            expect(sent(rig), 2);
            expect(
              find.textContaining(stop.words).hitTestable(),
              findsOneWidget,
              reason: 'it failed again, and says so once',
            );
            rig.refuse.clear();
            rig.lost.clear();
            await _press(tester, _again);
            expect(sent(rig), 3);
            expect(find.textContaining(stop.words).hitTestable(), findsNothing);
            await closeLook(tester, shell);
          },
        );
      }
    }
  }

  for (final look in Look.values) {
    testWidgets(
      '${look.title}: the Stop of the Guiding Assistant goes out while its Start is on its way',
      (tester) async {
        final stop = _stops.firstWhere(
          (s) => s.name == 'Stop of the Guiding Assistant',
        );
        final rig = FakeRig(stop.rig);
        final shell = await showLook(tester, look, rig);
        await stop.setUp!(tester, look, shell, RigLink());
        final answer = Completer<void>();
        const start = '$_guider/live/assistant/start';
        rig.slow[start] = answer.future;
        unawaited(
          shell
              .read(guidingAssistantProvider.notifier)
              .start(measureBacklash: true),
        );
        await settle(tester);
        expect(rig.told, contains(start));
        await stop.press(tester);
        expect(rig.told, contains(stop.path));
        answer.complete();
        await settle(tester);
        await closeLook(tester, shell);
      },
    );
  }

  // Another command of the same device is out, and has no answer yet.
  for (final (name, path, busy) in <(String, String, Future<void> Function(ProviderContainer))>[
    (
      'Stop of the focuser',
      '$_focuser/move',
      (shell) => shell.read(focuserProvider.notifier).move(700),
    ),
    (
      'Cancel of autofocus',
      '$_focuser/autofocus',
      (shell) => shell.read(autofocusLiveProvider.notifier).start(),
    ),
    (
      'Stop of the cover',
      '$_flat/apply',
      (shell) => shell.read(flatPanelProvider.notifier).apply(openCover: true),
    ),
  ]) {
    for (final look in Look.values) {
      testWidgets(
        '${look.title}: $name goes out while another command is on its way',
        (tester) async {
          final stop = _stops.firstWhere(
            (s) => s.name.startsWith(name) && s.looks.contains(look),
          );
          final rig = FakeRig(stop.rig);
          final shell = await showLook(tester, look, rig);
          await stop.setUp!(tester, look, shell, RigLink());
          final answer = Completer<void>();
          rig.slow[path] = answer.future;
          unawaited(busy(shell));
          await settle(tester);
          expect(rig.told, contains(path));
          await stop.press(tester);
          expect(rig.told, contains(stop.path));
          answer.complete();
          await settle(tester);
          await closeLook(tester, shell);
        },
      );
    }
  }

  for (final look in Look.values) {
    final full = look == Look.full;
    final focuser = _focuserMoves[_focuser]! as Map<String, Object?>;
    for (final (what, rigSays, way, words, stop) in [
      (
        'focuser',
        {
          _focuser: {
            ...focuser,
            'capabilities': {
              ...focuser['capabilities']! as Map<String, Object?>,
              'can_halt': false,
            },
          },
        },
        full ? const Way(['tip:Focuser'], shows: 'Target') : _focuserWindow,
        'This focuser cannot be stopped.',
        full ? 'focuser-stop' : 'simple-focuser-stop',
      ),
      (
        'cover',
        _with(_flat, {'state': 'cover_moving', 'cover_can_stop': false}),
        full
            ? const Way(['tip:Flat Panel'], shows: '#flat-light-switch')
            : _flatWindow,
        'This cover cannot be stopped.',
        full ? 'flat-cover-stop' : 'simple-flat-cover-stop',
      ),
    ]) {
      testWidgets(
        '${look.title}: a $what that cannot be stopped says so in place of Stop',
        (tester) async {
          final shell = await showLook(tester, look, FakeRig(rigSays));
          await _open(tester, look, way);
          expect(find.text(words), findsOneWidget);
          expect(_key(stop), findsNothing);
          await closeLook(tester, shell);
        },
      );
    }

    testWidgets(
      '${look.title}: a cover that was stopped part way is not called closed, and opens or closes from there',
      (tester) async {
        final rig = FakeRig(
          _with(_flat, {
            'state': 'cover_closed',
            'cover_open': false,
            'cover_stopped': true,
          }),
        );
        final shell = await showLook(tester, look, rig);
        await _open(tester, look, full ? _flatPage : _flatWindow);
        expect(
          find.text(full ? 'Cover stopped part way' : 'Stopped part way'),
          findsOneWidget,
        );
        expect(find.text('Cover closed'), findsNothing);
        final close = full
            ? find.text('Close')
            : _key('simple-flat-cover-closed');
        await _press(tester, close);
        expect(rig.told, contains('$_flat/apply'));
        await closeLook(tester, shell);
      },
    );
  }

  // Each on a phone upright and sideways, and in a narrow window of Standard.
  for (final (look, size) in [
    (Look.phone, const Size(360, 640)),
    (Look.phone, const Size(667, 375)),
    (Look.full, const Size(900, 700)),
  ]) {
    for (final (way, stops) in [
      if (look == Look.full) ...[
        (_focuserPage, ['focuser-stop', 'focuser-autofocus-cancel']),
        (_flatPage, ['flat-cover-stop']),
      ] else ...[
        (_focuserWindow, ['simple-focuser-stop', 'simple-focuser-autofocus']),
        (_flatWindow, ['simple-flat-cover-stop']),
      ],
    ]) {
      testWidgets(
        '${look.title}, ${size.width.round()} by ${size.height.round()}: at 2x text ${stops.first} fits in both languages, whole and big enough',
        (tester) async {
          final shell = await showLook(
            tester,
            look,
            FakeRig({..._focuserMoves, ..._coverMoves, ..._autofocusRuns}),
            size: size,
          );
          await _open(tester, look, way);
          tester.platformDispatcher.textScaleFactorTestValue = 2;
          addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
          for (final locale in const [Locale('en'), Locale('pt', 'BR')]) {
            shell.read(appLocaleProvider.notifier).set(locale);
            await settle(tester);
            for (final stop in locale.languageCode == 'en' ? stops : stops.reversed) {
              // The page builds its rows as they come into view.
              for (var i = 0; !tester.any(_key(stop)) && i < 9; i++) {
                await tester.drag(_key(stops.first), const Offset(0, -150));
                await settle(tester);
              }
              await Scrollable.ensureVisible(
                tester.element(_key(stop)),
                alignment: 0.5,
              );
              await settle(tester);
              expect(tester.takeException(), isNull, reason: '$locale $stop');
              final button = tester.getRect(_key(stop));
              expect(_key(stop).hitTestable(), findsOneWidget);
              if (look != Look.full) {
                expect(button.height, greaterThanOrEqualTo(44));
              }
              expect(button.width, greaterThanOrEqualTo(44));
              for (final words in tester.renderObjectList<RenderParagraph>(
                find.descendant(
                  of: _key(stop),
                  matching: find.byType(RichText),
                ),
              )) {
                expect(words.didExceedMaxLines, isFalse);
                expect(
                  button.inflate(0.5).contains(
                    words.localToGlobal(Offset.zero),
                  ),
                  isTrue,
                );
                expect(
                  words.size.width + 0.01,
                  greaterThanOrEqualTo(words.getMinIntrinsicWidth(0)),
                  reason: 'no word breaks: $locale $stop',
                );
              }
            }
          }
          await closeLook(tester, shell);
        },
      );
    }
  }

  testWidgets(
    'Simple: an Emergency Stop that stopped the focuser and the cover takes their messages away, and only then',
    (tester) async {
      const stopAll = '/api/v1/server/emergency-stop';
      final rig = FakeRig();
      final shell = await showLook(tester, Look.simple, rig);
      for (final path in ['$_focuser/halt', '$_flat/halt']) {
        rig.refuse[path] = (409, 'No.');
      }
      await tester.runAsync(shell.read(stopProvider.notifier).focuser);
      await tester.runAsync(shell.read(stopProvider.notifier).flatCover);
      final focuser = find.textContaining('The focuser may still move');
      final cover = find.textContaining('The cover may still move');
      for (final (focuserStopped, coverStopped) in [
        (false, false),
        (true, false),
        (true, true),
      ]) {
        rig.replies[stopAll] = {
          'mount_stopped': true,
          'focuser_stopped': focuserStopped,
          'flat_cover_stopped': coverStopped,
          'failed_rungs': <String>[],
        };
        final press = await tester.startGesture(
          tester.getCenter(find.byType(EmergencyStopButton).hitTestable()),
        );
        await tester.pump(const Duration(milliseconds: 2100));
        await press.up();
        await settle(tester);
        expect(focuser, focuserStopped ? findsNothing : findsOneWidget);
        expect(cover, coverStopped ? findsNothing : findsOneWidget);
      }
      await closeLook(tester, shell);
    },
  );

  // The Stops that halt the mount with one tap, in Simple Mode.
  for (final stop in _stops.where(
    (s) =>
        s.path == _abort ||
        s.name == 'Stop of polar alignment' ||
        s.name == 'Stop of the Guiding step',
  )) {
    for (final look in stop.looks.where((l) => l != Look.full)) {
      testWidgets(
        '${look.title}: beside ${stop.name} there is no second Stop for a mount that moves',
        (tester) async {
          final second = _key('simple-stop-mount');
          final rig = FakeRig(stop.rig);
          final link = RigLink();
          final shell = await showLook(
            tester,
            look,
            rig,
            socket: link.call,
            overrides: stop.overrides,
          );
          link.send('telescope.slew_started');
          await settle(tester);
          expect(second.hitTestable(), findsOneWidget);
          await stop.setUp!(tester, look, shell, link);
          expect(second, findsNothing);
          rig.refuse[stop.path] = (409, 'The mount said no.');
          await stop.press(tester);
          expect(find.textContaining(stop.words), findsOneWidget);
          expect(second, findsNothing, reason: 'its own Stop is still there');
          await closeLook(tester, shell);
        },
      );
    }
  }

  testWidgets(
    'Simple on a phone: a Stop of the mount that is scrolled out of sight gives way to Stop mount, and back',
    (tester) async {
      final link = RigLink();
      final stop = _stops.firstWhere((s) => s.name == "the Mount window's Stop");
      final shell = await showLook(
        tester,
        Look.phone,
        FakeRig(stop.rig),
        size: const Size(390, 640),
        socket: link.call,
      );
      await stop.setUp!(tester, Look.phone, shell, link);
      link.send('telescope.slew_started');
      await settle(tester);
      final pad = _key('simple-mount-pad-stop');
      final second = _key('simple-stop-mount');
      expect(pad.hitTestable(), findsOneWidget);
      expect(second, findsNothing);
      final page = Scrollable.of(tester.element(pad)).position;
      final from = page.pixels;
      page.jumpTo(page.maxScrollExtent);
      await settle(tester);
      expect(pad.hitTestable(), findsNothing);
      expect(second.hitTestable(), findsOneWidget);
      page.jumpTo(from);
      await settle(tester);
      expect(second, findsNothing);
      await closeLook(tester, shell);
    },
  );

  for (final look in [Look.simple, Look.phone]) {
    testWidgets(
      '${look.title}: the sky card stays with its Stop until the mount took one',
      (tester) async {
        final stop = _stops.first;
        final rig = FakeRig();
        final link = RigLink();
        final shell = await showLook(tester, look, rig, socket: link.call);
        await stop.setUp!(tester, look, shell, link);
        rig.lost[_abort] = () {};
        await stop.press(tester);
        expect(find.text('Going to Polaris'), findsOneWidget);
        rig.lost.clear();
        await stop.press(tester);
        expect(find.text('Going to Polaris'), findsNothing);
        expect(find.textContaining('may still move'), findsNothing);
        expect(find.text('The mount is at Polaris.'), findsNothing);
        await closeLook(tester, shell);
      },
    );

    testWidgets('${look.title}: Stop plan goes out while Pause is on its way', (
      tester,
    ) async {
      final rig = FakeRig();
      final shell = await showLook(
        tester,
        look,
        rig,
        overrides: _planInSimple,
      );
      final stop = _stops.firstWhere((s) => s.name == 'Stop plan');
      await stop.setUp!(tester, look, shell, RigLink());
      final answer = Completer<void>();
      rig.slow['$_run/pause'] = answer.future;
      unawaited(shell.read(simpleRunProvider.notifier).pause());
      await settle(tester);
      expect(rig.told, contains('$_run/pause'));
      await stop.press(tester);
      expect(rig.told, contains('$_run/stop'));
      answer.complete();
      await settle(tester);
      await closeLook(tester, shell);
    });
  }

  testWidgets('Standard: Abort goes out while Pause is on its way', (
    tester,
  ) async {
    final rig = FakeRig(_planRuns);
    final shell = await showLook(tester, Look.full, rig);
    final stop = _stops.firstWhere((s) => s.name.startsWith('Abort'));
    await stop.setUp!(tester, Look.full, shell, RigLink());
    final answer = Completer<void>();
    rig.slow['$_run/pause'] = answer.future;
    await _press(tester, find.text('Pause'));
    expect(rig.told, contains('$_run/pause'));
    await stop.press(tester);
    expect(rig.told, contains('$_run/abort'));
    answer.complete();
    await settle(tester);
    await closeLook(tester, shell);
  });

  testWidgets('Standard: Stop guiding goes out while Guide is on its way', (
    tester,
  ) async {
    final rig = FakeRig(_idleGuider);
    final link = RigLink();
    final shell = await showLook(tester, Look.full, rig, socket: link.call);
    await _open(tester, Look.full, const Way(['Live'], shows: '#guide-toggle-button'));
    final answer = Completer<void>();
    rig.slow['$_guider/start'] = answer.future;
    await _press(tester, _key('guide-toggle-button'));
    expect(rig.told, contains('$_guider/start'));
    // The guider calibrates before the start has its answer.
    rig.answers.addAll(_with(_guider, {'state': 'calibrating'}));
    unawaited(shell.read(guiderStatusProvider.notifier).refresh());
    await settle(tester);
    expect(find.text('Stop guiding'), findsOneWidget);
    await _press(tester, _key('guide-toggle-button'));
    expect(rig.told, contains('$_guider/stop'));
    answer.complete();
    await settle(tester);
    await closeLook(tester, shell);
  });

  for (final look in [Look.simple, Look.full]) {
    testWidgets(
      '${look.title}: the message of a failed stop closes on its ×, and an Emergency Stop that works takes it away',
      (tester) async {
        const stopAll = '/api/v1/server/emergency-stop';
        final rig = FakeRig();
        final shell = await showLook(tester, look, rig);
        final words = find.textContaining('The mount may still move');
        rig.lost[_abort] = () {};
        await tester.runAsync(shell.read(stopProvider.notifier).mount);
        await settle(tester);
        expect(words, findsOneWidget);
        await _press(tester, find.byTooltip('Dismiss'));
        expect(words, findsNothing);
        expect(rig.told.where((p) => p == _abort), hasLength(1));

        await tester.runAsync(shell.read(stopProvider.notifier).mount);
        await settle(tester);
        expect(words, findsOneWidget);
        for (final (stopped, left) in [(false, findsOneWidget), (true, findsNothing)]) {
          rig.replies[stopAll] = {
            'mount_stopped': stopped,
            'failed_rungs': [if (!stopped) 'stop_mount'],
          };
          final press = await tester.startGesture(
            tester.getCenter(find.byType(EmergencyStopButton).hitTestable()),
          );
          await tester.pump(const Duration(milliseconds: 2100));
          await press.up();
          await settle(tester);
          expect(words, left);
        }
        await closeLook(tester, shell);
      },
    );
  }
}
