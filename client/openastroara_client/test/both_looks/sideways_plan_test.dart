import 'dart:async';

import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:openastroara/models/calibration/calibration_models.dart';
import 'package:openastroara/models/sequence/imaging_run_body.dart';
import 'package:openastroara/models/sequence/sequence_summary.dart';
import 'package:openastroara/screens/simple/phone_sheet.dart';
import 'package:openastroara/screens/simple/simple_plan_panel.dart';
import 'package:openastroara/screens/simple/simple_plan_sideways.dart';
import 'package:openastroara/state/calibration/calibration_state.dart';
import 'package:openastroara/state/sequencer/sequence_list_state.dart';
import 'package:openastroara/state/simple_calibration_state.dart';
import 'package:openastroara/state/simple_preflight_state.dart';
import 'package:openastroara/state/sky_atlas/planetarium_selection_state.dart';
import 'package:openastroara/theme/ara_colors.dart';
import 'package:openastroara/widgets/emergency_stop_button.dart';

import '../support/fake_section_rig.dart' show rigDefaults;
import 'fake_rig.dart';
import 'looks.dart';
import 'way_in.dart';

/// Plan and Preflight on a phone held sideways: the picture and two columns
/// whose words stay whole, and small sheets for the queue and the options.

const _phones = [Size(844, 390), Size(667, 375), Size(800, 360), Size(956, 440)];

String _at(Size s) => '${s.width.toInt()}x${s.height.toInt()}';

const _orion = PlanetariumSelection(
  name: 'Orion Nebula',
  kind: 'Nebula',
  raHours: 5.6,
  decDeg: -5.4,
  raJ2000Hours: 5.588,
  decJ2000Deg: -5.39,
  altDeg: 37,
  maxAltDeg: 44,
  designations: ['M 42'],
);

/// Never 30° up over the rig, whatever the hour: no frame of it fits.
const _tooLow = PlanetariumSelection(
  name: 'Omega Centauri',
  kind: 'Cluster',
  raHours: 13.4,
  decDeg: -47,
  raJ2000Hours: 13.4,
  decJ2000Deg: -47,
  altDeg: -20,
  maxAltDeg: 2,
  designations: ['NGC 5139'],
);

/// A winter evening at the rig, with Orion up for hours.
DateTime _evening() => DateTime.utc(2026, 1, 10, 1);

const _filters = {
  '/api/v1/profile/filter-set': {
    'filters': [
      {'name': 'L', 'kind': 'l', 'bandwidth_nm': 300},
      {'name': 'R', 'kind': 'r', 'bandwidth_nm': 100},
      {'name': 'G', 'kind': 'g', 'bandwidth_nm': 100},
    ],
  },
};

/// With a telescope: a sub length can be worked out, for a typical camera.
final _telescope = {
  ..._filters,
  '/api/v1/profile/optics': {
    ...rigDefaults['optics']!,
    'focal_length_mm': 447,
    'pixel_size_um': 3.76,
    'aperture_mm': 91,
    'sensor_width_px': 6248,
    'sensor_height_px': 4176,
  },
};

/// And with the camera's own read noise.
final _optics = {
  ..._telescope,
  '/api/v1/profile/camera-electronics': {
    ...rigDefaults['camera-electronics']!,
    'read_noise_e': 3.5,
  },
};

SimpleRun _queue({bool started = false}) => SimpleRun(
  sequenceId: 'night',
  started: started,
  targets: const [
    SimpleTarget(
      name: 'Orion Nebula',
      tag: 'M42',
      raDeg: 83.8,
      decDeg: -5.39,
      steps: [
        FilterPlanStep(filterName: 'L', exposureSeconds: 120, frameCount: 90),
      ],
    ),
    SimpleTarget(
      name: 'Pleiades',
      tag: 'M45',
      raDeg: 56.8,
      decDeg: 24.1,
      steps: [
        FilterPlanStep(filterName: 'L', exposureSeconds: 120, frameCount: 60),
      ],
    ),
  ],
);

/// The queue as given: the rig here has none to read.
class _Run extends SimpleRunNotifier {
  _Run(this.queue);
  final SimpleRun queue;
  var stops = 0;

  @override
  SimpleRun build() {
    super.build();
    return queue;
  }

  @override
  Future<void> readFromRig({bool openWaiting = true}) async {}

  @override
  Future<void> stop() async => stops++;

  var pausesAfterFrame = 0;

  @override
  Future<void> pauseAfterFrame() async => pausesAfterFrame++;

  /// Asked to go; the rig never answers.
  final removals = <String>[];

  @override
  Future<int?> remove(String name) {
    removals.add(name);
    state = state.copyWith(removing: true);
    return Completer<int?>().future;
  }
}

class _RunState extends SequenceRunStateNotifier {
  _RunState(this.run);
  final SequenceRunStateInfo run;

  @override
  Future<SequenceRunStateInfo?> build() async => run;
}

SequenceRunStateInfo _imaging(SequenceRunState state) => SequenceRunStateInfo(
  sequenceId: 'night',
  runId: 'r',
  state: state,
  framesCaptured: 43,
  estimatedRemainingSeconds: 5640 + 7200,
  currentTargetName: 'Orion Nebula',
  currentBlockName: state.isActive ? 'Orion Nebula' : null,
  startedUtc: DateTime.now().toUtc().subtract(const Duration(hours: 3)),
  completedUtc: state.isActive ? null : DateTime.now().toUtc(),
);

/// The night of [_imaging] in the rig's library, with or without its flats.
Map<String, Object?> _night({required bool onFile}) {
  final now = DateTime.now().toUtc();
  return {
    'id': 'night',
    'target_name': 'Orion Nebula',
    'session_start_utc': now
        .subtract(const Duration(hours: 2))
        .toIso8601String(),
    'session_end_utc': now.subtract(const Duration(hours: 1)).toIso8601String(),
    'light_frame_count': 43,
    'matching_flats_available': onFile,
    'filters_used': [
      {
        'filter_name': 'L',
        'light_frame_count': 43,
        'matching_flat_frames': onFile ? 25 : 0,
      },
    ],
  };
}

/// A rig with that night.
Map<String, Object?> _flats({required bool onFile}) => {
  ..._filters,
  '/api/v1/calibration/sessions': {
    'items': [_night(onFile: onFile)],
    'has_more': false,
  },
};

/// The rig's nights, known once [answer] is: the first [fails] reads fail.
class _LateNights extends CalibrationSessionsNotifier {
  _LateNights(this.answer, this.fails);
  final Future<List<CalibrationSession>?> answer;
  final Iterator<void> fails;

  @override
  Future<List<CalibrationSession>?> build() async =>
      fails.moveNext() ? throw TimeoutException('no answer') : await answer;
}

/// Simple's own calibration run, as Take flats leaves it.
class _FlatsRun extends SimpleCalibrationNotifier {
  @override
  SimpleCalibrationRun? build() => (sequenceId: 'flats', total: 25);
}

class _FlatsRunState extends SimpleCalibrationRunStateNotifier {
  @override
  Future<SequenceRunStateInfo?> build() async => null;

  /// It started after the plan's end, or [before] it.
  void set(SequenceRunState run, {Duration before = Duration.zero}) =>
      state = AsyncData(
        SequenceRunStateInfo(
          sequenceId: 'flats',
          state: run,
          startedUtc: DateTime.now().toUtc().subtract(before),
          framesCaptured: 9,
        ),
      );
}

/// Notes what it is asked to shoot, and shoots nothing.
class _FlatsAsked extends SimpleCalibrationNotifier {
  final asked = <(String, CalibrationNeed)>[];

  @override
  Future<bool> shoot(
    CalibrationSession session,
    CalibrationNeed need, {
    bool reshoot = false,
  }) async {
    asked.add((session.id, need));
    return true;
  }
}

/// A night on one target, through so many [filters].
SimpleRun _doneWith(int filters) => SimpleRun(
  sequenceId: 'night',
  started: true,
  targets: [
    SimpleTarget(
      name: 'Orion Nebula',
      tag: 'M42',
      raDeg: 83.8,
      decDeg: -5.39,
      steps: [
        for (final name in ['L', 'R', 'G', 'B', 'Ha', 'OIII', 'SII'].take(filters))
          FilterPlanStep(filterName: name, exposureSeconds: 120, frameCount: 6),
      ],
    ),
  ],
);

/// The panel's buttons in the blue of a main button, by their keys.
List<String> _mainButtons(WidgetTester tester) => [
  for (final button in find
      .descendant(
        of: find.byType(PhoneSheet),
        matching: find.byType(FilledButton),
      )
      .evaluate())
    if (tester
            .widget<Material>(
              find
                  .descendant(
                    of: find.byWidget(button.widget),
                    matching: find.byType(Material),
                  )
                  .first,
            )
            .color
        case AraColors.selectionBg || AraColors.buttonPrimary)
      (button.widget.key! as ValueKey<String>).value,
];

Finder _key(String key) => find.byKey(Key(key));

Future<void> _tap(WidgetTester tester, String key) async {
  await tester.ensureVisible(_key(key));
  await tester.pump();
  await tester.tap(_key(key));
  await settle(tester);
}

Future<ProviderContainer> _open(
  WidgetTester tester, {
  Size size = const Size(844, 390),
  SimpleRun? queue,
  SequenceRunState? run,
  bool pick = true,
  PlanetariumSelection target = _orion,
  DateTime Function()? clock,
  String section = 'plan',
  Map<String, Object?> rig = _filters,
  List<Object> overrides = const [],
}) async {
  final shell = await showLook(
    tester,
    Look.phone,
    FakeRig(rig),
    size: size,
    clock: clock,
    overrides: [
      simpleRunProvider.overrideWith(() => _Run(queue ?? const SimpleRun())),
      if (run != null)
        sequenceRunStateProvider.overrideWith(() => _RunState(_imaging(run))),
      ...overrides,
    ],
  );
  if (pick) shell.read(planetariumSelectionProvider.notifier).set(target);
  await tapInPhoneMenu(tester, 'companion-section-$section');
  await settle(tester);
  if (find.byType(PhoneSheet).evaluate().isEmpty) {
    await _tap(tester, 'simple-settings');
  }
  return shell;
}

/// No word of the panel is broken over two lines.
void _expectWholeWords(WidgetTester tester) {
  final texts = find.descendant(
    of: find.byType(PhoneSheet),
    matching: find.byType(RichText),
  );
  for (final text in texts.evaluate()) {
    final render = text.renderObject! as RenderParagraph;
    final words = render.text.toPlainText();
    for (final word in RegExp(r'\S+').allMatches(words)) {
      final boxes = render.getBoxesForSelection(
        TextSelection(baseOffset: word.start, extentOffset: word.end),
      );
      expect(
        {for (final b in boxes) b.top.round()}.length,
        lessThanOrEqualTo(1),
        reason: '"${word[0]}" of "$words" is broken',
      );
    }
    expect(render.didExceedMaxLines, isFalse, reason: '"$words" is cut');
  }
}

void main() {
  setUpAll(prepareLooks);

  for (final size in _phones) {
    testWidgets('on a phone sideways (${_at(size)}) Plan is a picture and two columns, its words whole', (tester) async {
      final shell = await _open(tester, size: size, queue: _queue());
      final picture = tester.getRect(_key('simple-run-target-card'));
      final queue = tester.getRect(_key('simple-run-queue-open'));
      final gain = tester.getRect(_key('simple-run-gain'));
      final start = tester.getRect(_key('simple-run-start').hitTestable());
      expect(picture.right, lessThan(queue.left));
      expect(queue.right, lessThan(gain.left));
      expect(start.top, greaterThanOrEqualTo(picture.bottom));
      expect(start.height, greaterThanOrEqualTo(44));
      expect(
        start.overlaps(tester.getRect(find.byType(EmergencyStopButton).first)),
        isFalse,
      );
      for (final row in ['queue-open', 'find', 'options', 'coordinates']) {
        expect(
          tester.getSize(_key('simple-run-$row')).height,
          greaterThanOrEqualTo(44),
          reason: row,
        );
      }
      _expectWholeWords(tester);
      await closeLook(tester, shell);
    });
  }

  for (final size in const [Size(844, 390), Size(667, 375)]) {
    for (final (target, fits, frames) in [
      (_orion, true, 'all frames fit'),
      (_tooLow, false, 'a warning that they do not fit'),
    ]) {
      testWidgets('on a phone sideways (${_at(size)}) Plan needs no scroll, $frames', (tester) async {
        final shell = await _open(
          tester,
          size: size,
          queue: _queue(),
          target: target,
          clock: _evening,
        );
        final warning = _key('simple-run-frames-fit').hitTestable();
        expect(warning, fits ? findsNothing : findsOneWidget);
        final scroll = tester.state<ScrollableState>(
          find
              .descendant(
                of: find.byType(SideLayout),
                matching: find.byType(Scrollable),
              )
              .first,
        );
        expect(scroll.position.maxScrollExtent, 0);
        _expectWholeWords(tester);
        await closeLook(tester, shell);
      });
    }
  }

  for (final scale in [1.3, 2.0]) {
    testWidgets('on a phone sideways at ${scale}x text Plan, its queue and its options keep their words whole', (tester) async {
      tester.platformDispatcher.textScaleFactorTestValue = scale;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final shell = await _open(tester, queue: _queue());
      // The guiding card over the picture is another panel's.
      tester.takeException();
      _expectWholeWords(tester);
      for (final way in ['simple-run-queue-open', 'simple-run-options']) {
        await _tap(tester, way);
        _expectWholeWords(tester);
        await tester.tap(_key('side-over-close'));
        await settle(tester);
      }
      expect(tester.takeException(), isNull);
      await closeLook(tester, shell);
    });
  }

  testWidgets('on a phone sideways a sub that is too short is said in the foot, and Use all is with the filters (#1532)', (tester) async {
    final shell = await _open(tester, clock: _evening, rig: _optics);
    List<double> subs() => [
      for (final r in shell.read(simpleRunPlanProvider)) r.exposureSeconds,
    ];
    final suggested = subs();
    expect(suggested, [30, 50, 50], reason: 'L, R, G: not the 5 s default');
    expect(_key('simple-run-sub-outside'), findsNothing);

    shell.read(simpleRunPlanProvider.notifier).setExposure(1, 1);
    await settle(tester);
    expect(_key('simple-run-sub-outside').hitTestable(), findsOneWidget);
    // The warning first.
    expect(find.text('Subs too short · Sub length limited'), findsOneWidget);
    _expectWholeWords(tester);
    await _tap(tester, 'simple-run-filters');
    expect(find.text('Suggested: R 50 s'), findsOneWidget);
    expect(
      tester.widget<Text>(_key('simple-run-sub-note-1')).data,
      'R: 1 s is short for this sky and adds noise.',
    );
    await _tap(tester, 'simple-run-use-suggested');
    expect(subs(), suggested);
    await _tap(tester, 'side-over-done');
    expect(_key('simple-run-sub-outside'), findsNothing);
    await closeLook(tester, shell);
  });

  for (final size in const [Size(844, 390), Size(1280, 800)]) {
    testWidgets('sideways (${_at(size)}) Plan says in the foot why its lengths are what they are (#1532)', (tester) async {
      for (final (rig, foot, whole) in [
        (
          _filters,
          'Default exposure: optics not set',
          'L, R, G: 5 s is your default exposure. Set your telescope and '
              'camera in Settings to get a recommended length.',
        ),
        (
          _telescope,
          'Typical camera: read noise not set · Sub length limited',
          "Suggested lengths are for a typical camera. Set your camera's read "
              'noise in Settings for better ones.',
        ),
        (
          _optics,
          "L: 30 s is Ara's shortest sub, and your sky needs less.",
          "L: 30 s is Ara's shortest sub, and your sky needs less.",
        ),
      ]) {
        final shell = await _open(tester, size: size, clock: _evening, rig: rig);
        final said = find.descendant(
          of: _key('simple-run-sub-said'),
          matching: find.byType(Text),
        );
        expect(said.hitTestable(), findsOneWidget, reason: foot);
        expect(tester.widget<Text>(said).data, foot);
        _expectWholeWords(tester);
        final rows = find.descendant(
          of: find.byType(SideLayout),
          matching: find.byType(Scrollable),
        );
        expect(
          tester.state<ScrollableState>(rows.first).position.maxScrollExtent,
          0,
          reason: foot,
        );
        // The way to it in full.
        await _tap(tester, 'simple-run-filters');
        expect(find.text(whole), findsWidgets);
        expect(tester.takeException(), isNull);
        await closeLook(tester, shell);
      }
    });
  }

  testWidgets('on a phone sideways a sub is not called too short for a typical camera (#1532)', (tester) async {
    final shell = await _open(tester, clock: _evening, rig: _telescope);
    shell.read(simpleRunPlanProvider.notifier).setExposure(1, 1);
    await settle(tester);
    expect(_key('simple-run-sub-outside'), findsNothing);
    expect(find.textContaining('Typical camera:').hitTestable(), findsOneWidget);
    await closeLook(tester, shell);
  });

  testWidgets('sideways the reason is under the frames at larger text, and short beside three buttons (#1532)', (tester) async {
    // At a fixed time: once Orion is low, the foot warns first that the frames do
    // not fit, and the reason has no room.
    tester.platformDispatcher.textScaleFactorTestValue = 1.3;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    var shell = await _open(tester, clock: _evening);
    expect(_key('simple-run-sub-said'), findsNothing);
    expect(
      tester.widget<Text>(_key('simple-run-sub-line-0')).data,
      startsWith('L, R, G: 5 s is your default exposure.'),
    );
    await closeLook(tester, shell);

    tester.platformDispatcher.clearTextScaleFactorTestValue();
    tester.platformDispatcher.localesTestValue = [const Locale('pt', 'BR')];
    addTearDown(tester.platformDispatcher.clearLocalesTestValue);
    shell = await _open(
      tester,
      size: const Size(667, 375),
      clock: _evening,
      section: 'preflight',
      rig: _telescope,
    );
    expect(find.text('Câmera típica').hitTestable(), findsOneWidget);
    _expectWholeWords(tester);
    await closeLook(tester, shell);
  });

  for (final size in const [Size(844, 390), Size(667, 375), Size(1280, 800)]) {
    testWidgets('sideways (${_at(size)}) an edit says too that its sub is too short (#1532)', (tester) async {
      final shell = await _open(tester, size: size, queue: _queue(), rig: _optics);
      await _tap(tester, 'simple-run-queue-open');
      await _tap(tester, 'simple-run-queue-edit');
      await _tap(tester, 'simple-run-edit-1');
      expect(find.text('Edit Pleiades').hitTestable(), findsOneWidget);
      expect(_key('simple-run-sub-outside'), findsNothing, reason: '120 s');
      shell.read(simpleRunPlanProvider.notifier).setExposure(0, 1);
      await settle(tester);
      expect(_key('simple-run-sub-outside').hitTestable(), findsOneWidget);
      expect(find.text('Edit Pleiades').hitTestable(), findsOneWidget);
      _expectWholeWords(tester);
      expect(tester.takeException(), isNull);
      await closeLook(tester, shell);
    });
  }

  testWidgets('on a phone sideways one tap sets the seconds and the frames of every filter', (tester) async {
    final shell = await _open(tester);
    List<FilterPlanStep> rows() => shell.read(simpleRunPlanProvider);
    expect(rows().length, greaterThan(1));
    shell.read(simpleRunPlanProvider.notifier).setExposure(0, 120);
    await settle(tester);
    // Not alike: the values, and the way to each filter's own.
    expect(find.byType(SideChoice<double>), findsNothing);
    await _tap(tester, 'simple-run-filters');
    expect(_key('simple-run-exposure-1'), findsOneWidget);
    for (var i = 0; i < rows().length; i++) {
      shell.read(simpleRunPlanProvider.notifier).setExposure(i, 120);
    }
    await _tap(tester, 'side-over-done');
    await _tap(tester, 'simple-run-exposure-0-180');
    expect({for (final r in rows()) r.exposureSeconds}, {180.0});
    final frames = rows().first.frameCount;
    await _tap(tester, 'simple-run-frames-0-up');
    expect({for (final r in rows()) r.frameCount}, hasLength(1));
    expect(rows().first.frameCount, greaterThan(frames));
    await closeLook(tester, shell);
  });

  testWidgets('on a phone sideways the queue opens over Plan; Edit shows how to move and remove', (tester) async {
    final shell = await _open(tester, queue: _queue());
    await _tap(tester, 'simple-run-queue-open');
    expect(find.text('Pleiades'), findsOneWidget);
    expect(_key('simple-run-remove-1'), findsNothing);
    await _tap(tester, 'simple-run-queue-edit');
    expect(_key('simple-run-remove-1').hitTestable(), findsOneWidget);
    expect(find.byIcon(Icons.drag_indicator), findsNWidgets(2));
    // Its name opens its rows, with Save.
    await _tap(tester, 'simple-run-edit-1');
    expect(_key('simple-run-save').hitTestable(), findsOneWidget);
    expect(shell.read(simpleRunPlanProvider).single.frameCount, 60);
    await closeLook(tester, shell);
  });

  testWidgets('on a phone sideways a second × in the queue counts while the first removal is on its way', (tester) async {
    final shell = await _open(tester, queue: _queue());
    await _tap(tester, 'simple-run-queue-open');
    await _tap(tester, 'simple-run-queue-edit');
    await _tap(tester, 'simple-run-remove-0');
    await _tap(tester, 'simple-run-remove-1');
    final run = shell.read(simpleRunProvider.notifier) as _Run;
    expect(run.removals, ['Orion Nebula', 'Pleiades']);
    await closeLook(tester, shell);
  });

  testWidgets('on a phone sideways the Pause after this frame switch works while a removal is on its way', (tester) async {
    final shell = await _open(tester, queue: _queue(started: true), run: SequenceRunState.running);
    final run = shell.read(simpleRunProvider.notifier) as _Run;
    unawaited(run.remove('Pleiades'));
    await settle(tester);
    await _tap(tester, 'simple-run-pause-after-frame');
    expect(run.pausesAfterFrame, 1);
    await closeLook(tester, shell);
  });

  testWidgets('on a phone sideways the options hold the start, guiding and flats', (tester) async {
    final shell = await _open(tester, queue: _queue());
    await _tap(tester, 'simple-run-options');
    await _tap(tester, 'simple-run-start-now');
    await _tap(tester, 'simple-run-flats-end');
    await _tap(tester, 'simple-run-guiding-off');
    expect(shell.read(simpleRunFlatsProvider), SimpleTargetFlats.endOfNight);
    expect(shell.read(simpleRunGuideProvider), isFalse);
    await _tap(tester, 'side-over-done');
    expect(find.textContaining('starts now'), findsOneWidget);
    await closeLook(tester, shell);
  });

  testWidgets('on a phone sideways the running plan opens from the settings chip, with its progress and its queue', (tester) async {
    final shell = await _open(
      tester,
      queue: _queue(started: true),
      run: SequenceRunState.running,
      pick: false,
    );
    // The plan squares are not there to say it.
    expect(find.byType(SimpleRunTracker), findsNothing);
    expect(
      find.descendant(
        of: _key('simple-settings'),
        matching: find.text('43 of 90'),
      ),
      findsOneWidget,
    );
    final progress = tester.getRect(_key('simple-run-progress'));
    expect(
      progress.right,
      lessThan(tester.getRect(_key('simple-run-stop')).left),
    );
    _expectWholeWords(tester);
    await _tap(tester, 'simple-run-queue-open');
    expect(find.text('0 of 60 · L'), findsOneWidget);
    await closeLook(tester, shell);
  });

  testWidgets('on a phone sideways Add target over a run shows the search, not nothing', (tester) async {
    final shell = await _open(
      tester,
      queue: _queue(started: true),
      run: SequenceRunState.running,
      pick: false,
    );
    await _tap(tester, 'simple-run-add');
    expect(_key('simple-run-search').hitTestable(), findsOneWidget);
    await closeLook(tester, shell);
  });

  testWidgets('on a phone sideways Stop plan asks before it stops', (tester) async {
    final shell = await _open(
      tester,
      queue: _queue(started: true),
      run: SequenceRunState.running,
      pick: false,
    );
    final run = shell.read(simpleRunProvider.notifier) as _Run;
    await _tap(tester, 'simple-run-stop');
    expect(run.stops, 0);
    final (keep, stop) = (
      tester.getRect(_key('simple-run-stop-keep')),
      tester.getRect(_key('simple-run-stop-confirm')),
    );
    expect(keep.top, stop.top, reason: 'side by side');
    await _tap(tester, 'simple-run-stop-keep');
    expect(run.stops, 0);
    await _tap(tester, 'simple-run-stop');
    await _tap(tester, 'simple-run-stop-confirm');
    expect(run.stops, 1);
    await closeLook(tester, shell);
  });

  testWidgets('on a phone sideways Night done keeps New plan in view', (tester) async {
    final shell = await _open(
      tester,
      queue: _queue(started: true),
      run: SequenceRunState.completed,
      pick: false,
    );
    expect(
      find.descendant(
        of: find.byType(SideFoot),
        matching: _key('simple-run-new-plan').hitTestable(),
      ),
      findsOneWidget,
    );
    _expectWholeWords(tester);
    await closeLook(tester, shell);
  });

  for (final (held, size) in const [
    ('sideways', Size(844, 390)),
    ('upright', Size(390, 844)),
  ]) {
    for (final (onFile, flats, main) in const [
      (false, 'missing', 'simple-calibration-take-flats'),
      (true, 'on file', 'simple-run-new-plan'),
    ]) {
      testWidgets('on a phone $held Night done with flats $flats has one main button', (tester) async {
        final shell = await _open(
          tester,
          size: size,
          queue: _queue(started: true),
          run: SequenceRunState.completed,
          pick: false,
          rig: _flats(onFile: onFile),
        );
        expect(_key('simple-run-new-plan'), findsOneWidget);
        expect(_key('simple-calibration'), findsOneWidget);
        expect(
          _key('simple-calibration-take-flats'),
          onFile ? findsNothing : findsOneWidget,
        );
        expect(_mainButtons(tester), [main]);
        await closeLook(tester, shell);
      });
    }

    testWidgets('on a phone $held Night done offers Take flats after the calibration run of an earlier plan', (tester) async {
      final flats = _FlatsRunState();
      final shell = await _open(
        tester,
        size: size,
        queue: _queue(started: true),
        run: SequenceRunState.completed,
        pick: false,
        rig: _flats(onFile: false),
        overrides: [
          simpleCalibrationProvider.overrideWith(_FlatsRun.new),
          simpleCalibrationRunStateProvider.overrideWith(() => flats),
        ],
      );
      for (final run in [SequenceRunState.completed, SequenceRunState.stopped]) {
        flats.set(run, before: const Duration(days: 1));
        await settle(tester);
        expect(find.text('Flats missing'), findsOneWidget, reason: run.name);
        expect(find.text('Stopped · 9 of 25'), findsNothing, reason: run.name);
        expect(_mainButtons(tester), [
          'simple-calibration-take-flats',
        ], reason: run.name);
      }
      await closeLook(tester, shell);
    });
  }

  for (final (what, size, filters, text) in const [
    ('sideways, seven filters', Size(844, 390), 7, 1.0),
    ('sideways, one filter and text twice as large', Size(844, 390), 1, 2.0),
    ('sideways, seven filters and text twice as large', Size(667, 375), 7, 2.0),
    ('upright, seven filters', Size(360, 640), 7, 1.0),
    ('upright, seven filters and text twice as large', Size(390, 844), 7, 2.0),
  ]) {
    testWidgets('on a phone Night done keeps Take flats in view, $what', (tester) async {
      tester.platformDispatcher.textScaleFactorTestValue = text;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final flats = _FlatsAsked();
      final shell = await _open(
        tester,
        size: size,
        queue: _doneWith(filters),
        run: SequenceRunState.completed,
        pick: false,
        rig: _flats(onFile: false),
        overrides: [simpleCalibrationProvider.overrideWith(() => flats)],
      );
      expect(find.text('Flats missing'), findsOneWidget);
      // Once in the panel, and no scroll to it.
      final take = _key('simple-calibration-take-flats');
      expect(take, findsOneWidget);
      expect(take.hitTestable(), findsOneWidget);
      final plan = tester.getRect(_key('simple-run-new-plan').hitTestable());
      if (size.width < size.height && text > 1.3) {
        expect(tester.getRect(take).bottom, lessThan(plan.top));
      } else {
        expect(plan.right, lessThan(tester.getRect(take).left));
      }
      expect(_mainButtons(tester), ['simple-calibration-take-flats']);
      _expectWholeWords(tester);
      await tester.tap(take);
      await settle(tester);
      expect(flats.asked, [
        ('night', (flats: true, darks: false, bias: false)),
      ]);
      await closeLook(tester, shell);
    });
  }

  for (final (what, size, text, fails) in const [
    ('sideways', Size(844, 390), 1.0, 0),
    ('sideways with text twice as large', Size(844, 390), 2.0, 0),
    ('sideways after a read that failed', Size(844, 390), 1.0, 1),
    ('upright', Size(375, 667), 1.0, 0),
    ('upright with large text', Size(390, 844), 1.5, 0),
    ('upright and very small with text twice as large', Size(320, 568), 2.0, 0),
  ]) {
    testWidgets('on a phone $what New plan stays under the finger when the rig says late that flats are missing', (tester) async {
      tester.platformDispatcher.textScaleFactorTestValue = text;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final flats = _FlatsAsked();
      final nights = Completer<List<CalibrationSession>?>();
      final failing = List.filled(fails, null).iterator;
      final shell = await _open(
        tester,
        size: size,
        queue: _doneWith(7),
        run: SequenceRunState.completed,
        pick: false,
        overrides: [
          simpleCalibrationProvider.overrideWith(() => flats),
          calibrationSessionsProvider.overrideWith(
            () => _LateNights(nights.future, failing),
          ),
        ],
      );
      if (size.width < 360) {
        // The guiding card over the picture is another panel's.
        tester.takeException();
        await tester.ensureVisible(_key('simple-run-new-plan'));
        await settle(tester);
      }
      final at = tester.getRect(_key('simple-run-new-plan').hitTestable());
      expect(_mainButtons(tester), ['simple-run-new-plan']);
      nights.complete([CalibrationSession.fromJson(_night(onFile: false))]);
      await settle(tester);
      expect(find.text('Flats missing'), findsOneWidget);
      expect(_mainButtons(tester), ['simple-calibration-take-flats']);
      expect(tester.takeException(), isNull);
      await tester.tapAt(at.centerRight - const Offset(10, 0));
      await settle(tester);
      // Plan opens then, and its own foot has too little room there.
      if (size.width < 360) tester.takeException();
      expect(flats.asked, isEmpty);
      expect(shell.read(simpleRunProvider).sequenceId, isNull);
      await closeLook(tester, shell);
    });
  }

  testWidgets('Night done: New plan is the main button while the flats are shot and once they are done', (tester) async {
    final flats = _FlatsRunState();
    final shell = await _open(
      tester,
      queue: _queue(started: true),
      run: SequenceRunState.completed,
      pick: false,
      rig: _flats(onFile: false),
      overrides: [
        simpleCalibrationProvider.overrideWith(_FlatsRun.new),
        simpleCalibrationRunStateProvider.overrideWith(() => flats),
      ],
    );
    for (final (run, main) in const [
      (SequenceRunState.running, 'simple-run-new-plan'),
      (SequenceRunState.stopped, 'simple-calibration-take-flats'),
      (SequenceRunState.completed, 'simple-run-new-plan'),
    ]) {
      flats.set(run);
      await settle(tester);
      expect(_mainButtons(tester), [main], reason: run.name);
    }
    await closeLook(tester, shell);
  });

  testWidgets('on a phone sideways Preflight says its step on the chip, and Skip is beside Next', (tester) async {
    final shell = await _open(tester, queue: _queue(), section: 'preflight');
    Finder chip(String text) => find.descendant(
      of: _key('simple-settings'),
      matching: find.text(text),
    );
    expect(chip('1 of 4'), findsOneWidget);
    final skip = tester.getRect(_key('preflight-skip'));
    expect(
      skip.center.dy,
      closeTo(tester.getRect(_key('simple-run-start')).center.dy, 1),
    );
    await _tap(tester, 'preflight-skip');
    expect(shell.read(simplePreflightProvider), SimplePreflightStep.focus);
    expect(chip('2 of 4'), findsOneWidget);
    await closeLook(tester, shell);
  });

  testWidgets('on a phone sideways a keyboard over the search and the coordinates keeps what is typed', (tester) async {
    final shell = await _open(tester);
    for (final (way, field) in [
      ('simple-run-find', _key('simple-run-search')),
      (
        'simple-run-coordinates',
        find.descendant(
          of: find.byType(SideOver),
          matching: find.byType(TextField),
        ).first,
      ),
    ]) {
      await _tap(tester, way);
      await tester.tap(field);
      await tester.pump();
      tester.view.viewInsets = const FakeViewPadding(bottom: 200);
      await settle(tester);
      expect(tester.takeException(), isNull, reason: way);
      expect(tester.testTextInput.isVisible, isTrue, reason: way);
      tester.testTextInput.enterText('M3');
      await settle(tester);
      expect(
        tester.widget<TextField>(field.hitTestable()).controller!.text,
        'M3',
        reason: way,
      );
      tester.view.resetViewInsets();
      await settle(tester);
      expect(find.text('M3'), findsOneWidget, reason: way);
      await _tap(tester, 'side-over-close');
    }
    await closeLook(tester, shell);
  });

  test('the four seconds to choose from always hold the one in use', () {
    expect(sideSeconds(120), [60, 120, 180, 300]);
    expect(sideSeconds(5), [2, 3, 5, 10]);
    expect(sideSeconds(47), hasLength(4));
    expect(sideSeconds(47), contains(47));
  });

  test('many filters are said short, and a whole number of hours too', () {
    List<FilterPlanStep> of(List<String> names) => [
      for (final n in names)
        FilterPlanStep(filterName: n, exposureSeconds: 60, frameCount: 1),
    ];
    expect(sideFilters(of(['L', 'R', 'G', 'B'])), 'L R G B');
    expect(sideFilters(of(['Luminance', 'Red', 'Green'])), 'Luminance +2');
    expect(simpleRunShort(3 * 3600), '3 h');
    expect(simpleRunShort(3 * 3600 + 300), '3 h 5 min');
  });
}
