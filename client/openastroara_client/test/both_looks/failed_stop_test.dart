import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:openastroara/features/feature_list.dart';
import 'package:openastroara/models/sequence/imaging_run_body.dart';
import 'package:openastroara/models/sequence/sequence_summary.dart';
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

final _again = find.text('Send again').hitTestable();

/// How a stop fails: its name, and what the rig does with a write to a path.
final _failures = <(String, void Function(FakeRig rig, String path))>[
  ('is refused', (rig, path) => rig.refuse[path] = (409, 'The mount said no.')),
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
