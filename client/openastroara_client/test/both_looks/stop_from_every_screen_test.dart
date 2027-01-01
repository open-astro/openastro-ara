import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:openastroara/features/feature_list.dart';
import 'package:openastroara/models/sequence/imaging_run_body.dart';
import 'package:openastroara/models/sequence/sequence_summary.dart';
import 'package:openastroara/state/sequencer/sequence_list_state.dart';
import 'package:openastroara/state/simple_run_state.dart';
import 'package:openastroara/widgets/emergency_stop_button.dart';

import 'fake_rig.dart';
import 'looks.dart';
import 'way_in.dart';

/// Simple Mode stops a mount that moves, and a plan that runs, from every
/// screen (#2500).

const _abort = '/api/v1/equipment/telescope/abort';
const _stopPlan = '/api/v1/sequences/run/stop';

final _pill = find.byKey(const Key('simple-stop-mount')).hitTestable();

/// Far from where the mount is: a real slew, not a correction.
const _far = <String, Object?>{
  'ra_hours': 2.0,
  'dec_degrees': 40.0,
  'target_ra_hours': 5.0,
  'target_dec_degrees': 34.0,
};

/// A small correction, as centring makes them.
const _near = <String, Object?>{
  'ra_hours': 5.0,
  'dec_degrees': 34.0,
  'target_ra_hours': 5.02,
  'target_dec_degrees': 34.1,
};

const _shapes = <(String, Look, Size)>[
  ('a computer', Look.simple, Size(1280, 900)),
  ('a tablet', Look.simple, Size(820, 1180)),
  ('a phone', Look.phone, Size(390, 844)),
  ('a phone held sideways', Look.phone, Size(844, 390)),
];

/// Screens of Simple Mode with no Stop for the mount of their own.
const _screens = <(String, Way?)>[
  ('the main screen', null),
  ('the plan', Way(['section:plan'], shows: '#simple-run-starts')),
  ('the open Sky Map', Way(['#simple-sky'], shows: '#sky')),
  (
    "the Focuser's window",
    Way([
      'tip:Settings',
      '#simple-menu-nav-Focuser',
    ], shows: '#simple-focuser-coarse'),
  ),
  (
    'a page of Settings',
    Way([
      'tip:Settings',
      '#simple-all-settings',
      'When something breaks',
    ], shows: 'Notify only (default)'),
  ),
  ('the Monitor', Way(['section:monitor'], shows: '#simple-monitor')),
  (
    'the Help window',
    Way([
      'tip:Settings',
      'fold:#simple-menu-nav-Rig',
      '#simple-help',
    ], shows: 'Copy diagnostics'),
  ),
];

/// A plan that takes pictures, as Simple Mode has it.
final _plan = <Object>[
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

Future<void> _open(WidgetTester tester, Look look, Way? way) async {
  if (way != null) expect(await follow(tester, look, way), isNull);
}

Future<void> _tap(WidgetTester tester, Finder what) async {
  await tester.tap(what.first);
  await settle(tester);
}

Future<void> _stopKey(WidgetTester tester, {int repeats = 0}) async {
  const period = LogicalKeyboardKey.period;
  await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
  await tester.sendKeyDownEvent(period);
  for (var i = 0; i < repeats; i++) {
    await tester.sendKeyRepeatEvent(period);
  }
  await tester.sendKeyUpEvent(period);
  await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
  await settle(tester);
}

void main() {
  setUpAll(prepareLooks);

  int sent(FakeRig rig, String path) => rig.told.where((p) => p == path).length;

  for (final (shape, look, size) in _shapes) {
    for (final (screen, way) in _screens) {
      testWidgets(
        'Simple on $shape: over $screen, a mount that moves has a Stop mount that works with one tap',
        (tester) async {
          final rig = FakeRig();
          final link = RigLink();
          final shell = await showLook(
            tester,
            look,
            rig,
            size: size,
            socket: link.call,
          );
          await _open(tester, look, way);
          expect(_pill, findsNothing, reason: 'the mount rests');
          link.send('telescope.slew_started', _far);
          await settle(tester);
          expect(_pill, findsOneWidget);
          expect(tester.takeException(), isNull);
          expect(
            find.byType(EmergencyStopButton).hitTestable(),
            findsOneWidget,
            reason: 'Emergency Stop keeps its place',
          );
          rig.told.clear();
          await _tap(tester, _pill);
          expect(rig.told, contains(_abort));
          expect(_pill, findsOneWidget, reason: 'the mount still moves');
          await _tap(tester, _pill);
          expect(sent(rig, _abort), 2, reason: 'every press goes out');
          link.send('telescope.slew_aborted');
          await settle(tester);
          expect(_pill, findsNothing);
          await closeLook(tester, shell);
        },
      );

      testWidgets(
        'Simple on $shape: over $screen, the stop key pressed twice stops the plan',
        (tester) async {
          final rig = FakeRig();
          final shell = await showLook(
            tester,
            look,
            rig,
            size: size,
            overrides: _plan,
          );
          rig.replies[_stopPlan] = {'operation_id': 'op'};
          await _open(
            tester,
            look,
            screen == 'the plan'
                ? const Way([
                    'section:plan',
                    'fold:#simple-settings',
                  ], shows: '#simple-run-stop')
                : way,
          );
          await _stopKey(tester);
          expect(sent(rig, _stopPlan), 0, reason: 'the first press asks');
          expect(find.textContaining('again to stop the run'), findsOneWidget);
          await _stopKey(tester);
          expect(sent(rig, _stopPlan), 1);
          await closeLook(tester, shell);
        },
      );
    }
  }

  for (final look in [Look.simple, Look.phone]) {
    testWidgets(
      '${look.title}: a small correction of the mount shows Stop mount only once it lasts',
      (tester) async {
        final link = RigLink();
        final shell = await showLook(
          tester,
          look,
          FakeRig(),
          socket: link.call,
        );
        for (var i = 0; i < 3; i++) {
          link.send('telescope.slew_started', _near);
          await tester.pump(const Duration(seconds: 2));
          expect(_pill, findsNothing);
          link.send('telescope.slew_complete');
          await tester.pump(const Duration(seconds: 2));
          expect(_pill, findsNothing);
        }
        link.send('telescope.slew_started', _near);
        await tester.pump(const Duration(seconds: 4));
        await settle(tester);
        expect(_pill, findsOneWidget);
        await closeLook(tester, shell);
      },
    );

    testWidgets(
      '${look.title}: a slew that runs when the app comes has its Stop mount, and none is left with the link down',
      (tester) async {
        final mount =
            rigAnswers()['/api/v1/equipment/telescope']!
                as Map<String, Object?>;
        final link = RigLink();
        final shell = await showLook(
          tester,
          look,
          FakeRig({
            '/api/v1/equipment/telescope': {
              ...mount,
              'runtime': {
                ...mount['runtime']! as Map<String, Object?>,
                'state': 'slewing',
              },
            },
          }),
          socket: link.call,
        );
        await settle(tester);
        expect(_pill, findsOneWidget);
        link.drop();
        await settle(tester);
        expect(_pill, findsNothing);
        await closeLook(tester, shell);
      },
    );

    testWidgets(
      '${look.title}: a Stop mount that fails says so, and Stop mount stays while the mount moves',
      (tester) async {
        final rig = FakeRig();
        final link = RigLink();
        final shell = await showLook(tester, look, rig, socket: link.call);
        final words = find.textContaining('The mount may still move');
        link.send('telescope.slew_started', _far);
        await settle(tester);
        rig.refuse[_abort] = (409, 'The mount said no.');
        await _tap(tester, _pill);
        expect(words, findsOneWidget);
        expect(find.text('Send again').hitTestable(), findsOneWidget);
        expect(_pill, findsOneWidget);
        await _tap(tester, _pill);
        expect(sent(rig, _abort), 2);
        rig.refuse.clear();
        await _tap(tester, find.text('Send again').hitTestable());
        expect(sent(rig, _abort), 3);
        expect(words, findsNothing);
        expect(_pill, findsOneWidget, reason: 'the mount still moves');
        link.send('telescope.slew_aborted');
        await settle(tester);
        expect(_pill, findsNothing);
        await closeLook(tester, shell);
      },
    );

    testWidgets(
      '${look.title}: a stop key held down, or pressed again too late, only asks',
      (tester) async {
        final rig = FakeRig();
        final shell = await showLook(tester, look, rig, overrides: _plan);
        final asks = find.textContaining('again to stop the run');
        await _stopKey(tester, repeats: 5);
        expect(asks, findsOneWidget);
        expect(sent(rig, _stopPlan), 0);
        await tester.pump(const Duration(seconds: 4));
        await settle(tester);
        expect(asks, findsNothing);
        await _stopKey(tester);
        expect(asks, findsOneWidget);
        expect(sent(rig, _stopPlan), 0);
        await tester.pump(const Duration(seconds: 4));
        await closeLook(tester, shell);
      },
    );
  }

  for (final (size, scale) in [
    (const Size(360, 640), 2.0),
    (const Size(390, 844), 2.0),
    (const Size(667, 375), 1.0),
    (const Size(844, 390), 2.0),
  ]) {
    testWidgets(
      'Simple on a phone of ${size.width.round()} by ${size.height.round()} at text size $scale: Stop mount fits, also beside the message of a stop that failed',
      (tester) async {
        final rig = FakeRig();
        final link = RigLink();
        final shell = await showLook(
          tester,
          Look.phone,
          rig,
          size: size,
          socket: link.call,
        );
        tester.platformDispatcher.textScaleFactorTestValue = scale;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        rig.refuse[_abort] = (409, 'The mount said no.');
        link.send('telescope.slew_started', _far);
        await settle(tester);
        for (final way in <Way?>[
          null,
          const Way(['section:plan'], shows: '#simple-run-starts'),
          const Way(['section:monitor'], shows: '#simple-monitor'),
        ]) {
          await _open(tester, Look.phone, way);
          await _tap(tester, _pill);
          expect(_pill, findsOneWidget);
          expect(tester.takeException(), isNull);
        }
        expect(sent(rig, _abort), 3);
        await closeLook(tester, shell);
      },
    );
  }

  testWidgets('Simple: with no plan running the stop key does nothing', (
    tester,
  ) async {
    final rig = FakeRig();
    final shell = await showLook(tester, Look.simple, rig);
    rig.told.clear();
    for (var i = 0; i < 2; i++) {
      await _stopKey(tester);
      expect(find.textContaining('again to stop'), findsNothing);
    }
    expect(rig.told.where((p) => p.endsWith('/stop')), isEmpty);
    await closeLook(tester, shell);
  });

  testWidgets(
    'Simple: the stop key in a text field stops the plan and leaves the text alone',
    (tester) async {
      final rig = FakeRig();
      final shell = await showLook(
        tester,
        Look.simple,
        rig,
        overrides: _plan,
      );
      rig.replies[_stopPlan] = {'operation_id': 'op'};
      await _open(
        tester,
        Look.simple,
        const Way(['tip:Search'], shows: '#simple-search-field'),
      );
      final field = find.byType(EditableText).hitTestable().first;
      await tester.enterText(field, 'a.b');
      await settle(tester);
      final typed = tester.widget<EditableText>(field).controller;
      // A dot of its own is only a dot.
      await tester.sendKeyEvent(LogicalKeyboardKey.period);
      await settle(tester);
      expect(find.textContaining('again to stop'), findsNothing);
      await _stopKey(tester);
      await _stopKey(tester);
      expect(typed.text, 'a.b');
      expect(sent(rig, _stopPlan), 1);
      await closeLook(tester, shell);
    },
  );

  testWidgets(
    'Standard: a mount that moves has its Stop Mount button, and no second one',
    (tester) async {
      final rig = FakeRig();
      final link = RigLink();
      final shell = await showLook(tester, Look.full, rig, socket: link.call);
      link.send('telescope.slew_started', _far);
      await settle(tester);
      expect(_pill, findsNothing);
      await _tap(
        tester,
        find.byKey(const ValueKey('stop_mount_button')).hitTestable(),
      );
      expect(sent(rig, _abort), 1);
      link.send('telescope.slew_aborted');
      await settle(tester);
      await closeLook(tester, shell);
    },
  );
}
