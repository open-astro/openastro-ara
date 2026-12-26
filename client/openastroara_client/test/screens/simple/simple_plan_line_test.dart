import 'package:clock/clock.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:openastroara/l10n/l10n.dart';
import 'package:openastroara/l10n_delegates.dart';
import 'package:openastroara/models/camera_status.dart';
import 'package:openastroara/models/sequence/imaging_run_body.dart';
import 'package:openastroara/models/sequence/sequence_summary.dart';
import 'package:openastroara/screens/simple/simple_preview_panel.dart';
import 'package:openastroara/state/equipment/camera_state.dart';
import 'package:openastroara/state/sequencer/sequence_list_state.dart';
import 'package:openastroara/state/simple_run_state.dart';
import 'package:openastroara/state/sky_atlas/tonight_sky_state.dart'
    show clockProvider;

// #1911: Plan's line in the status card says which frame of which target is
// taken and how long it still takes, in the app's own words. The daemon's text
// stays for every other step.

class _Plan extends SimpleRunNotifier {
  _Plan(this.value);
  final SimpleRun value;
  @override
  SimpleRun build() => value;
}

class _Run extends SequenceRunStateNotifier {
  _Run(this.value);
  final SequenceRunStateInfo value;
  @override
  Future<SequenceRunStateInfo?> build() async => value;
  void report(SequenceRunStateInfo next) => state = AsyncData(next);
}

class _Camera extends CameraStatusNotifier {
  _Camera(this.first);
  final CameraStatus first;
  @override
  Future<CameraStatus?> build() async => first;
  void report(CameraStatus next) => state = AsyncData(next);
}

CameraStatus _camera(String runtime, [double? pct]) => CameraStatus.fromJson({
  'device_id': 'cam',
  'name': 'ASI2600MM',
  'state': 'connected',
  'runtime': {'state': runtime, 'exposure_progress_pct': ?pct},
});

/// 65 % of a 120 s frame: 42 s are left.
final _exposing = _camera('exposing', 65);

const _m31 = SimpleRun(
  sequenceId: 'seq-1',
  started: true,
  targets: [
    SimpleTarget(
      name: 'M 31',
      steps: [
        FilterPlanStep(filterName: 'L', exposureSeconds: 120, frameCount: 30),
      ],
    ),
  ],
);

/// What the rig reports while it takes a light frame (the text is pinned by
/// OpenAstroAra.Test/SequencerLiveStatusTest.cs).
const _raw = 'Exposure 120 s LIGHT — 4/30';

SequenceRunStateInfo _info(
  String text, {
  String sequenceId = 'seq-1',
  SequenceRunState state = SequenceRunState.running,
  int captured = 3,
  String? reasonCode,
  String? reasonText,
  int? waitLeft,
  MeridianFlipInfo? flip,
  bool unconfirmed = false,
}) => SequenceRunStateInfo(
  sequenceId: sequenceId,
  runId: 'r1',
  state: state,
  currentInstructionDescription: text,
  framesCaptured: captured,
  reasonCode: reasonCode,
  reasonText: reasonText,
  meridianWaitSecondsLeft: waitLeft,
  meridianFlip: flip,
  meridianFlipUnconfirmed: unconfirmed,
);

late _Run _run;
late _Camera _cam;

Future<void> _pump(
  WidgetTester tester,
  SequenceRunStateInfo info, {
  SimpleRun plan = _m31,
  CameraStatus? camera,
  Locale? locale,
}) async {
  _run = _Run(info);
  _cam = _Camera(camera ?? _exposing);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        simpleRunProvider.overrideWith(() => _Plan(plan)),
        sequenceRunStateProvider.overrideWith(() => _run),
        cameraStatusProvider.overrideWith(() => _cam),
        // The clock that the test's pumps move.
        clockProvider.overrideWithValue(() => clock.now()),
      ],
      child: MaterialApp(
        locale: locale,
        localizationsDelegates: appLocalizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(disableAnimations: true),
          child: child!,
        ),
        home: const Scaffold(
          body: Align(alignment: Alignment.topLeft, child: SimpleStatusPill()),
        ),
      ),
    ),
  );
  await tester.pump();
}

/// The status card's lines as one string.
String _lines() => find
    .descendant(
      of: find.byType(SimpleStatusPill),
      matching: find.byType(RichText),
    )
    .evaluate()
    .map((e) => (e.widget as RichText).text.toPlainText())
    .join('|');

/// How far the bar at the line's foot is.
double _bar(WidgetTester tester) => tester
    .widget<LinearProgressIndicator>(
      find.descendant(
        of: find.byType(SimpleStatusPill),
        matching: find.byType(LinearProgressIndicator),
      ),
    )
    .value!;

/// What a screen reader is told: each line's announced label.
List<String?> _spoken() => [
  for (final e
      in find
          .descendant(
            of: find.byType(SimpleStatusPill),
            matching: find.byWidgetPredicate(
              (w) => w is Semantics && (w.properties.liveRegion ?? false),
            ),
          )
          .evaluate())
    (e.widget as Semantics).properties.label,
];

void main() {
  for (final (locale, words) in const [
    (Locale('en'), 'Frame 4 of 30 · M 31 · 42 s left'),
    (Locale('pt', 'BR'), 'Quadro 4 de 30 · M 31 · faltam 42 s'),
  ]) {
    testWidgets(
      'in $locale a running plan names the frame, the target and the time left',
      (tester) async {
        await _pump(tester, _info(_raw), locale: locale);
        expect(_lines(), contains(words));
        expect(_lines(), isNot(contains('LIGHT')), reason: "the rig's raw text");
      },
    );
  }

  testWidgets('the short name of a target is used where it has one', (
    tester,
  ) async {
    await _pump(
      tester,
      _info(_raw),
      plan: const SimpleRun(
        sequenceId: 'seq-1',
        started: true,
        targets: [
          SimpleTarget(
            name: 'Andromeda Galaxy',
            tag: 'M 31',
            steps: [
              FilterPlanStep(
                filterName: 'L',
                exposureSeconds: 120,
                frameCount: 30,
              ),
            ],
          ),
        ],
      ),
    );
    expect(_lines(), contains('Frame 4 of 30 · M 31 · 42 s left'));
  });

  testWidgets('the frame counts over all filters of the target, each with its own time', (
    tester,
  ) async {
    await _pump(
      tester,
      _info('Exposure 60 s LIGHT — 2/10', captured: 21),
      camera: _camera('exposing', 50),
      plan: const SimpleRun(
        sequenceId: 'seq-1',
        started: true,
        targets: [
          SimpleTarget(
            name: 'M 31',
            steps: [
              FilterPlanStep(
                filterName: 'L',
                exposureSeconds: 120,
                frameCount: 20,
              ),
              FilterPlanStep(
                filterName: 'Ha',
                exposureSeconds: 60,
                frameCount: 10,
              ),
            ],
          ),
        ],
      ),
    );
    expect(_lines(), contains('Frame 22 of 30 · M 31 · 30 s left'));
  });

  testWidgets('a frame that the rig shortened counts down its own length', (
    tester,
  ) async {
    await _pump(tester, _info('Exposure 60 s LIGHT — 4/30'));
    expect(_lines(), contains('Frame 4 of 30 · M 31 · 21 s left'));
  });

  testWidgets(
    'between two frames the line keeps the frame and the target, and shows no time',
    (tester) async {
      await _pump(tester, _info(_raw), camera: _camera('downloading'));
      expect(_lines(), contains('Frame 4 of 30 · M 31'));
      expect(_lines(), isNot(contains('s left')));
      expect(_lines(), isNot(contains('LIGHT')));
      // The last frame is in, the run not over yet: no 31st frame of 30.
      _run.report(_info(_raw, captured: 30));
      await tester.pump();
      expect(_lines(), contains('Frame 30 of 30 · M 31'));
    },
  );

  for (final (what, info, kept) in [
    ('a slew', _info('Slewing to M 31'), 'Slewing to M 31'),
    ('centering', _info('Centring on M 31'), 'Centring on M 31'),
    ('a flat', _info('Exposure 2 s FLAT — 4/30'), 'Exposure 2 s FLAT — 4/30'),
    (
      'a flip wait',
      _info(
        _raw,
        reasonCode: 'meridian',
        reasonText: 'Passing meridian — 00:04:32',
        waitLeft: 272,
      ),
      'Waiting for the meridian flip · 04:32',
    ),
    (
      'a meridian flip',
      _info(_raw, flip: const MeridianFlipInfo(state: 'flipping')),
      _raw,
    ),
    ('a flip that is announced', _info(_raw, unconfirmed: true), _raw),
    (
      'a hold with its reason',
      _info(
        _raw,
        reasonCode: 'tracking_lost',
        reasonText: 'The mount stopped tracking',
      ),
      'The mount stopped tracking',
    ),
    ('a pause', _info(_raw, state: SequenceRunState.paused), _raw),
    (
      'a plan whose frames were changed elsewhere',
      _info('Exposure 120 s LIGHT — 4/40'),
      'Exposure 120 s LIGHT — 4/40',
    ),
    ('a run started elsewhere', _info(_raw, sequenceId: 'other'), _raw),
  ]) {
    testWidgets("$what does not show a frame on Plan's line", (
      tester,
    ) async {
      await _pump(tester, info);
      expect(_lines(), contains(kept));
      expect(_lines(), isNot(contains('Frame ')));
    });
  }

  testWidgets(
    'the time left and the bar go on while the camera says nothing new',
    (tester) async {
      await _pump(tester, _info(_raw));
      expect(_lines(), contains('42 s left'));
      expect(_bar(tester), closeTo(1 - 42 / 120, 0.001));
      for (final left in [41, 40, 39]) {
        await tester.pump(const Duration(seconds: 1));
        expect(_lines(), contains('· $left s left'));
        expect(_bar(tester), closeTo(1 - left / 120, 0.001));
      }
      expect(_spoken(), ['Plan, Frame 4 of 30 · M 31'], reason: 'not each second');
      // Its end is there, and still no word from the camera.
      await tester.pump(const Duration(seconds: 39));
      expect(_lines(), contains('Frame 4 of 30 · M 31'));
      expect(_lines(), isNot(contains('s left')));
    },
  );

  testWidgets('a pause that is asked for says so, not the frame', (
    tester,
  ) async {
    await _pump(tester, _info(_raw), plan: _m31.copyWith(pausing: true));
    expect(_lines(), contains('Pausing'));
    expect(_lines(), isNot(contains('Frame ')));
    expect(_spoken(), ['Plan, Pausing…']);
  });

  testWidgets(
    'a screen reader hears a frame once, not each second of its countdown',
    (tester) async {
      await _pump(tester, _info(_raw));
      expect(_spoken(), ['Plan, Frame 4 of 30 · M 31']);
      _cam.report(_camera('exposing', 66));
      await tester.pump();
      expect(_lines(), contains('41 s left'));
      expect(_spoken(), ['Plan, Frame 4 of 30 · M 31']);
      _run.report(_info('Exposure 120 s LIGHT — 5/30', captured: 4));
      await tester.pump();
      expect(_spoken(), ['Plan, Frame 5 of 30 · M 31']);
    },
  );
}
