import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:openastroara/features/feature_list.dart';
import 'package:openastroara/models/preflight_checklist.dart';
import 'package:openastroara/models/sequence/imaging_run_body.dart';
import 'package:openastroara/models/sequence/sequence_summary.dart';
import 'package:openastroara/screens/app_shell.dart';
import 'package:openastroara/screens/simple/simple_shell.dart';
import 'package:openastroara/services/simple_mode_prefs_service.dart';
import 'package:openastroara/state/app_shell_state.dart';
import 'package:openastroara/state/focus/bahtinov_focus_state.dart';
import 'package:openastroara/state/preflight/preflight_state.dart';
import 'package:openastroara/state/session/session_summary_state.dart';
import 'package:openastroara/state/settings/cooling_fan_state.dart';
import 'package:openastroara/state/settings/settings_nav.dart';
import 'package:openastroara/state/simple_messages_state.dart';
import 'package:openastroara/state/simple_mode_state.dart';
import 'package:openastroara/state/simple_preflight_state.dart';
import 'package:openastroara/state/simple_run_state.dart';
import 'package:openastroara/state/sky_atlas/planetarium_selection_state.dart';
import 'package:openastroara/state/time_sync_state.dart';
import 'package:openastroara/util/session_summary.dart';

import 'fake_rig.dart';
import 'looks.dart';
import 'way_in.dart';

/// A question that waits for an answer is still there after a change of look,
/// and can be answered (#2491).

class _Night extends PreflightPromptNotifier {
  final asks = ValueNotifier(false);
  var answered = 0;

  @override
  Future<PreflightPromptState> build() async => PreflightPromptState(
    shouldPrompt: asks.value,
    acknowledgedTonight: false,
  );

  void ask() => state = const AsyncData(
    PreflightPromptState(shouldPrompt: true, acknowledgedTonight: false),
  );

  @override
  Future<void> acknowledgeTonight() async {
    answered++;
    state = const AsyncData(
      PreflightPromptState(shouldPrompt: false, acknowledgedTonight: true),
    );
  }
}

class _Checklist extends PreflightChecklistNotifier {
  static final _good = PreflightChecklist(
    generatedUtc: DateTime.utc(2026, 7, 19, 5),
    items: const [],
    alarmDevice: 'phone',
    alarmSoundEnabled: true,
    allGood: true,
  );
  @override
  Future<PreflightChecklist?> build() async => _good;
  @override
  Future<PreflightChecklist?> refresh() async => _good;
}

class _Morning extends SessionSummaryNotifier {
  final seen = <String>[];

  @override
  Future<SessionSummary?> build() async => null;

  void ends(SessionSummary summary) => state = AsyncData(summary);

  @override
  Future<void> acknowledge(SessionSummary summary) async {
    seen.add(summary.runId);
    if (state.value?.ackKey == summary.ackKey) state = const AsyncData(null);
  }
}

SessionSummary _night(String run, {bool failed = false}) => SessionSummary(
  sequenceId: 'seq-1',
  runId: run,
  sequenceName: '$run night',
  state: SequenceRunState.completed,
  startedUtc: DateTime.utc(2026, 10, 12, 22),
  endedUtc: DateTime.utc(2026, 10, 13, 3),
  framesCaptured: 47,
  reasonCode: failed ? 'instruction_failed' : null,
  reasonText: failed ? 'A step failed.' : null,
);

class _NeverAsked extends SimpleModePrefsService {
  var _asked = false;
  @override
  Future<bool> load() async => _asked;
  @override
  Future<void> save(bool enabled) async => _asked = enabled;
}

Finder _words(String text) =>
    find.textContaining(text, findRichText: true).hitTestable();

Finder _button(String label) => find
    .ancestor(
      of: find.text(label),
      matching: find.byWidgetPredicate((w) => w is ButtonStyleButton),
    )
    .hitTestable();

Future<void> _press(WidgetTester tester, Finder what) async {
  await tester.tap(what);
  await settle(tester);
}

/// To the other look: by its button, or, from Standard with a window over the
/// button, as when a foldable phone is closed.
Future<void> _switch(WidgetTester tester, ProviderContainer shell) async {
  final simple = shell.read(simpleModeActiveProvider);
  if (simple) {
    await _press(tester, find.byKey(const Key('switch-look')));
  } else {
    await shell.read(simpleModeProvider.notifier).set(true);
    await settle(tester);
  }
  expect(
    find.byType(simple ? AppShell : SimpleShell),
    findsOneWidget,
    reason: 'the look changed',
  );
}

/// The rig's own questions, one by one.
class _Asks {
  final link = RigLink();
  final night = _Night();
  final morning = _Morning();

  late final overrides = [
    preflightPromptProvider.overrideWith(() => night),
    preflightChecklistProvider.overrideWith(_Checklist.new),
    sessionSummaryProvider.overrideWith(() => morning),
  ];

  List<Object?> get takeoverAnswers => [
    for (final s in link.said)
      if ((jsonDecode(s) as Map)['type'] == 'connection.response')
        (jsonDecode(s) as Map)['action'],
  ];
}

typedef _Question = ({
  String name,
  void Function(_Asks) ask,
  String words,

  /// The answer in Simple Mode and in Standard Mode.
  (String, String) answer,
  bool Function(_Asks) answered,
});

final _questions = <_Question>[
  (
    name: 'another device that wants to take over',
    ask: (a) => a.link.askTakeover('ipad'),
    words: 'ipad wants to connect',
    answer: ('Allow', 'Allow'),
    answered: (a) => '${a.takeoverAnswers}' == '[allow]',
  ),
  (
    name: 'a transferred session',
    ask: (a) => a.link
      ..closeCode = 4004
      ..drop(),
    words: 'Another client took control',
    answer: ('Reconnect', 'Reconnect'),
    answered: (a) => a.link.dials == 2,
  ),
  (
    name: 'before you sleep',
    ask: (a) => a.night.ask(),
    words: 'Before you sleep',
    answer: ('Got it — let me go to bed', 'All good — let me go to bed'),
    answered: (a) => a.night.answered == 1,
  ),
  (
    name: 'the morning summary',
    ask: (a) => a.morning.ends(_night('M81')),
    words: 'M81 night',
    answer: ('OK', 'Got it'),
    answered: (a) => '${a.morning.seen}' == '[M81]',
  ),
  (
    name: 'the summary of a failed night',
    ask: (a) => a.morning.ends(_night('M81', failed: true)),
    words: 'Session ended with errors',
    answer: ('OK', 'Got it'),
    answered: (a) => '${a.morning.seen}' == '[M81]',
  ),
];

const _calibration = {
  r'$type':
      'OpenAstroAra.Sequencer.Container.SequentialContainer, OpenAstroAra.Sequencer',
  'Name': kCalibrationBlockName,
  'Items': {r'$values': <Object?>[]},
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

void main() {
  setUpAll(prepareLooks);

  for (final from in [Look.simple, Look.full]) {
    final to = from == Look.full ? Look.simple : Look.full;
    for (final q in _questions) {
      testWidgets(
        '${from.title}: ${q.name} still asks after a change of look, and takes its answer',
        (tester) async {
          final asks = _Asks();
          final shell = await showLook(
            tester,
            from,
            FakeRig(),
            launch: true,
            socket: asks.link.call,
            overrides: asks.overrides,
          );
          q.ask(asks);
          await settle(tester);
          expect(_words(q.words), findsOneWidget);
          await _switch(tester, shell);
          expect(_words(q.words), findsOneWidget);
          expect(
            find.byType(AlertDialog),
            to == Look.full ? findsOneWidget : findsNothing,
            reason: 'in the form that look has for it',
          );
          expect(q.answered(asks), isFalse, reason: 'only the person answers');
          // The rig takes a Reconnect.
          asks.link
            ..closeCode = null
            ..comeBack();
          await _press(
            tester,
            _button(to == Look.full ? q.answer.$2 : q.answer.$1).last,
          );
          expect(tester.takeException(), isNull);
          expect(q.answered(asks), isTrue);
          expect(_words(q.words), findsNothing);
          await _switch(tester, shell);
          expect(_words(q.words), findsNothing, reason: 'answered is answered');
          await closeLook(tester, shell);
        },
      );
    }

    testWidgets(
      "${from.title}: a takeover request keeps the rig's time limit over a change of look, and is never answered by it",
      (tester) async {
        final asks = _Asks();
        final shell = await showLook(
          tester,
          from,
          FakeRig(),
          launch: true,
          socket: asks.link.call,
          overrides: asks.overrides,
        );
        asks.link.askTakeover('ipad');
        await settle(tester);
        await tester.pump(const Duration(seconds: 18));
        await _switch(tester, shell);
        expect(_words('ipad wants to connect'), findsOneWidget);
        // 25 s after it was asked, not after the switch.
        await tester.pump(const Duration(seconds: 7));
        await settle(tester);
        expect(find.textContaining('ipad wants to connect'), findsNothing);
        expect(asks.takeoverAnswers, isEmpty);
        await closeLook(tester, shell);
      },
    );
  }

  testWidgets(
    'Standard: the time limit of a takeover request closes its own window only',
    (tester) async {
      final asks = _Asks();
      final shell = await showLook(
        tester,
        Look.full,
        FakeRig(),
        socket: asks.link.call,
        overrides: asks.overrides,
      );
      asks.link.askTakeover('ipad');
      await settle(tester);
      asks.morning.ends(_night('M81'));
      await settle(tester);
      expect(_words('M81 night'), findsOneWidget);
      await tester.pump(const Duration(seconds: 26));
      await settle(tester);
      expect(_words('M81 night'), findsOneWidget);
      expect(find.textContaining('ipad wants to connect'), findsNothing);
      expect(asks.morning.seen, isEmpty);
      await closeLook(tester, shell);
    },
  );

  testWidgets('Standard: a tap beside a takeover request answers nothing', (
    tester,
  ) async {
    final asks = _Asks();
    final shell = await showLook(
      tester,
      Look.full,
      FakeRig(),
      launch: true,
      socket: asks.link.call,
      overrides: asks.overrides,
    );
    asks.link.askTakeover('ipad');
    await settle(tester);
    await tester.tapAt(const Offset(20, 300));
    await settle(tester);
    expect(find.textContaining('ipad wants to connect'), findsNothing);
    await _switch(tester, shell);
    expect(find.textContaining('ipad wants to connect'), findsNothing);
    expect(asks.takeoverAnswers, isEmpty);
    await closeLook(tester, shell);
  });

  for (final look in Look.values) {
    testWidgets("${look.title}: closing one night's summary lets the next one show", (
      tester,
    ) async {
      final asks = _Asks();
      final shell = await showLook(
        tester,
        look,
        FakeRig(),
        socket: asks.link.call,
        overrides: asks.overrides,
      );
      asks.morning.ends(_night('M81', failed: true));
      await settle(tester);
      await _press(
        tester,
        look == Look.full
            ? _button('Got it')
            : find.byTooltip('Dismiss').hitTestable(),
      );
      expect(asks.morning.seen, ['M81'], reason: 'it does not come back');
      asks.morning.ends(_night('M42', failed: true));
      await settle(tester);
      expect(_words('M42 night'), findsOneWidget);
      await closeLook(tester, shell);
    });

    testWidgets(
      '${look.title}: a summary that came while another was open shows when that one closes',
      (tester) async {
        final asks = _Asks();
        final shell = await showLook(
          tester,
          look,
          FakeRig(),
          socket: asks.link.call,
          overrides: asks.overrides,
        );
        asks.morning.ends(_night('M81'));
        await settle(tester);
        asks.morning.ends(_night('M42'));
        await settle(tester);
        expect(_words('M42 night'), findsNothing, reason: 'one at a time');
        await _press(tester, _button(look == Look.full ? 'Got it' : 'OK'));
        expect(asks.morning.seen, ['M81']);
        expect(_words('M42 night'), findsOneWidget);
        await closeLook(tester, shell);
      },
    );
  }

  testWidgets(
    'Standard: the question about calibration frames takes its answer after a change of look, and a newer one closes only it',
    (tester) async {
      final asks = _Asks();
      final rig = FakeRig();
      final shell = await showLook(
        tester,
        Look.full,
        rig,
        launch: true,
        socket: asks.link.call,
        overrides: asks.overrides,
      );
      void ask(String run) => asks.link.send('sequence.auto_flats_prompt', {
        'sequence_id': run,
      });
      ask('first');
      await settle(tester);
      asks.morning.ends(_night('M81'));
      await settle(tester);
      ask('second');
      await settle(tester);
      final question = find.text('Capture calibration frames tonight?');
      expect(question, findsOneWidget);
      expect(find.textContaining('M81 night'), findsOneWidget);
      await _switch(tester, shell);
      await _press(tester, _button('Not tonight'));
      expect(tester.takeException(), isNull);
      expect(
        rig.told,
        contains('/api/v1/sequences/second/auto-flats-decision'),
      );
      expect(question, findsNothing);
      await closeLook(tester, shell);
    },
  );

  group('a question of Simple Mode waits over the bar of Standard Mode:', () {
    TimeSyncClockError? clock;
    setUp(
      () => clock = const TimeSyncClockError(seconds: 900, slow: true),
    );

    Future<ProviderContainer> plan(
      WidgetTester tester,
      FakeRig rig, {
      List<Object> overrides = const [],
    }) async {
      final shell = await showLook(
        tester,
        Look.simple,
        rig,
        launch: true,
        overrides: overrides,
      );
      expect(
        await follow(
          tester,
          Look.simple,
          const Way(['section:plan'], shows: '#simple-run-pick-in-sky'),
        ),
        isNull,
      );
      shell.read(planetariumSelectionProvider.notifier).set(_m42);
      await settle(tester);
      await _press(tester, find.byKey(const Key('simple-shutter')));
      return shell;
    }

    bool started(FakeRig rig) =>
        rig.told.any((p) => p.startsWith('/api/v1/sequences'));

    testWidgets('polar alignment not done, Start anyway starts the plan', (
      tester,
    ) async {
      final rig = FakeRig();
      final shell = await plan(tester, rig);
      expect(_button('Start anyway'), findsOneWidget);
      await _switch(tester, shell);
      expect(started(rig), isFalse);
      await _press(tester, _button('Start anyway'));
      expect(started(rig), isTrue);
      expect(_button('Start anyway'), findsNothing);
      await closeLook(tester, shell);
    });

    testWidgets('polar alignment not done, Polar align first opens it', (
      tester,
    ) async {
      final rig = FakeRig();
      final shell = await plan(tester, rig);
      await _switch(tester, shell);
      await _press(tester, _button('Polar align first'));
      expect(started(rig), isFalse);
      expect(shell.read(selectedTabIndexProvider), kSetupTabIndex);
      expect(shell.read(setupStepProvider), SetupStep.polarAlign);
      await closeLook(tester, shell);
    });

    testWidgets('it goes when Simple Mode closes for another reason', (
      tester,
    ) async {
      final shell = await plan(tester, FakeRig());
      expect(shell.read(simpleMessagesProvider), hasLength(1));
      await tester.pumpWidget(const SizedBox());
      await tester.pump();
      expect(shell.read(simpleMessagesProvider), isEmpty);
      await closeLook(tester, shell);
    });

    testWidgets('the clock is wrong, Start anyway starts the plan', (
      tester,
    ) async {
      final rig = FakeRig()..replies['/api/v1/sequences'] = {'id': 'run'};
      final shell = await plan(
        tester,
        rig,
        overrides: [
          timeSyncClockErrorProvider.overrideWith(
            (ref) async => clock,
          ),
        ],
      );
      await _press(tester, _button('Start anyway')); // not polar aligned
      const start = '/api/v1/sequences/run/start';
      expect(_words("The rig's clock is"), findsOneWidget);
      expect(rig.told, isNot(contains(start)));
      await _switch(tester, shell);
      await _press(tester, _button('Start anyway'));
      expect(rig.told, contains(start));
      await closeLook(tester, shell);
    });

    testWidgets('calibration frames in the queue, Start queue starts it', (
      tester,
    ) async {
      final rig = FakeRig()..replies['/api/v1/sequences'] = {'id': 'run'};
      const start = '/api/v1/sequences/run/start';
      final shell = await plan(
        tester,
        rig,
        overrides: [
          timeSyncClockErrorProvider.overrideWith((ref) async => clock),
        ],
      );
      // A plan that is made and not started: the clock was wrong.
      await _press(tester, _button('Start anyway'));
      await _press(tester, _button('Not now'));
      clock = null;
      unawaited(
        shell.read(simpleRunProvider.notifier).runCalibration(_calibration),
      );
      await settle(tester);
      expect(_button('Start queue'), findsOneWidget);
      await _switch(tester, shell);
      expect(rig.told, isNot(contains(start)));
      await _press(tester, _button('Start queue'));
      expect(rig.told, contains(start));
      await closeLook(tester, shell);
    });

    testWidgets('the guide scope to cover, Covered builds the defect map', (
      tester,
    ) async {
      final rig = FakeRig({
        '/api/v1/equipment/guider': {
          'device_id': 'd',
          'state': 'connected',
          'name': 'OpenAstro Guider',
          'runtime': {'state': 'stopped'},
        },
      });
      final shell = await showLook(tester, Look.simple, rig, launch: true);
      expect(
        await follow(
          tester,
          Look.simple,
          const Way([
            'section:calibration',
            '#simple-calibration-tab-guide',
          ], shows: '#simple-calibration-guide-build-defects'),
        ),
        isNull,
      );
      final build = find.byKey(
        const Key('simple-calibration-guide-build-defects'),
      );
      await tester.ensureVisible(build);
      await _press(tester, build);
      const defects = '/api/v1/equipment/guider/defectmap/build';
      expect(_button('Covered, build'), findsOneWidget);
      await _switch(tester, shell);
      expect(rig.told, isNot(contains(defects)));
      await _press(tester, _button('Covered, build'));
      expect(rig.told, contains(defects));
      await closeLook(tester, shell);
    });

    testWidgets("the camera's cooling fan, Choose opens the camera's page", (
      tester,
    ) async {
      final prefs = _NeverAsked();
      final shell = await showLook(
        tester,
        Look.simple,
        FakeRig({
          '/api/v1/profile/cooling-fan': {'device_id': null, 'port_id': null},
        }),
        launch: true,
        overrides: [coolingFanAskedPrefsProvider.overrideWith((ref, id) => prefs)],
      );
      expect(_button('Choose'), findsOneWidget);
      await _switch(tester, shell);
      await _press(tester, _button('Choose'));
      expect(shell.read(selectedTabIndexProvider), kOptionsTabIndex);
      expect(shell.read(selectedSettingsPanelProvider), 'eq.camera');
      await closeLook(tester, shell);
    });

    testWidgets('the mask is still on, Mask removed ends the mask focus', (
      tester,
    ) async {
      final shell = await showLook(
        tester,
        Look.simple,
        FakeRig({
          '/api/v1/bahtinov-focus/state': {
            'active': false,
            'state': 'stopped',
            'latest': {'seq': 1, 'detected': true, 'offset_px': 0.1},
          },
        }),
        launch: true,
      );
      shell.listen(bahtinovFocusProvider, (_, _) {});
      shell.read(simpleShowingProvider.notifier).pick(SimpleModeScreen.focus);
      await settle(tester);
      shell.read(simpleShowingProvider.notifier).pick(SimpleModeScreen.preview);
      await settle(tester);
      expect(_button('Mask removed'), findsOneWidget);
      // Not by the button, which asks the same itself.
      await shell.read(simpleModeProvider.notifier).set(false);
      await settle(tester);
      expect(find.byType(AppShell), findsOneWidget);
      await _press(tester, _button('Mask removed'));
      expect(tester.takeException(), isNull);
      expect(shell.read(bahtinovFocusProvider).finished, isTrue);
      await closeLook(tester, shell);
    });
  });
}
