import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:openastroara/features/feature_list.dart' show Way;
import 'package:openastroara/models/sequence/imaging_run_body.dart' show FilterPlanStep, buildImagingRunBody;
import 'package:openastroara/models/sequence/sequence_summary.dart';
import 'package:openastroara/screens/simple/phone_sheet.dart' show PhoneFoot;
import 'package:openastroara/screens/simple/simple_plan_panel.dart' show SimpleRunTracker;
import 'package:openastroara/state/app_locale_state.dart';
import 'package:openastroara/state/rig_prompts_state.dart';
import 'package:openastroara/state/rotation/rotation_assist_state.dart';
import 'package:openastroara/state/sequencer/sequence_list_state.dart';
import 'package:openastroara/state/setup/setup_readiness.dart';
import 'package:openastroara/state/simple_run_state.dart';
import 'package:openastroara/state/sky_atlas/plan_framing_state.dart';
import 'package:openastroara/state/sky_atlas/planetarium_selection_state.dart';

import 'fake_rig.dart';
import 'looks.dart';
import 'way_in.dart';

const _resume = '/api/v1/sequences/run/resume';
const _readout = '/api/v1/rotation-assist';

const _turn = {
  'target_name': 'M 31',
  'position_angle_deg': 35,
  'camera_angle_deg': 2.6,
  'turn_deg': 32.4,
  'tolerance_deg': 1,
  'rotator_not_connected': false,
};
const _waits = {
  'sequence_id': 'run',
  'state': 'pausedawaitinguser',
  'current_instruction_description': 'the words of the rig',
  'camera_turn': _turn,
};

FakeRig _rig() => FakeRig({
  '/api/v1/sequences/run/state': _waits,
  '$_readout/state': {
    'active': false,
    'state': 'idle',
    'default_exposure_seconds': 4,
    'auto_binning': 2,
    'max_binning': 4,
  },
});

class _Queue extends SimpleRunNotifier {
  _Queue(this.run);
  final SimpleRun run;
  @override
  SimpleRun build() {
    super.build();
    return run;
  }

  /// The rig of the test keeps no list.
  @override
  Future<void> readFromRig({bool openWaiting = true}) async {}
}

SimpleTarget _target(String name, double? angle, {bool chosen = true}) => SimpleTarget(
  name: name,
  raDeg: 83.8,
  decDeg: -5.39,
  positionAngleDeg: angle,
  angleChosen: chosen,
  steps: const [
    FilterPlanStep(filterName: 'L', exposureSeconds: 120, frameCount: 90),
  ],
);

/// A readout that ended on target, toward [plan].
Map<String, Object?> _onTarget(double plan) => {
  'active': false,
  'state': 'stopped',
  'target_position_angle_deg': plan,
  'tolerance_deg': 1,
  'seq': 7,
  'latest': {'seq': 7, 'solved_position_angle_deg': plan - 0.2, 'delta_deg': 0.2},
  'recent': [
    {'seq': 7, 'solved_position_angle_deg': plan - 0.2, 'delta_deg': 0.2},
  ],
  'within_tolerance': true,
  'default_exposure_seconds': 4,
};

void main() {
  setUpAll(prepareLooks);

  final ask = find.textContaining('Turn the camera 32.4° for M 31');
  final page = find.byKey(const Key('rotation-assist-panel'));
  Finder key(String k) => find.byKey(Key(k));

  Future<void> tap(WidgetTester tester, Finder button) async {
    await tester.ensureVisible(button);
    await tester.pump();
    await tester.tap(button.hitTestable());
    await settle(tester);
  }

  Future<(ProviderContainer, RigLink, FakeRig)> asked(
    WidgetTester tester,
    Look look, {
    Size? size,
  }) async {
    final link = RigLink();
    final rig = _rig();
    final shell = await showLook(tester, look, rig, socket: link.call, size: size);
    expect(ask, findsNothing);
    link.send('sequence.paused', _waits);
    await settle(tester);
    expect(ask, findsOneWidget);
    return (shell, link, rig);
  }

  Future<void> goesOn(WidgetTester tester, RigLink link) async {
    link.send('sequence.resumed', {
      'sequence_id': 'run',
      'state': 'running',
      'camera_turn': null,
    });
    await settle(tester);
    await settle(tester); // a page needs its time to slide away
  }

  for (final (look, size) in [
    (Look.simple, null),
    (Look.phone, null),
    (Look.phone, const Size(320, 568)),
    (Look.phone, const Size(844, 390)),
    (Look.full, null),
  ]) {
    final where = '${look.title}${size == null ? '' : ' at ${size.width.round()}×${size.height.round()}'}';

    testWidgets('$where: a run that waits for the camera opens the readout with its angle, and Resume is there', (tester) async {
      final (shell, link, rig) = await asked(tester, look, size: size);
      expect(find.textContaining('the words of the rig'), findsNothing);
      await tester.tap(find.text('Rotate camera').hitTestable());
      await settle(tester);
      expect(page, findsOneWidget);
      expect(stopInReach(), isTrue);
      expect(
        tester.widget<Text>(key('rotation-assist-planned-angle')).data,
        '35°',
      );
      expect(tester.widget<Text>(key('rotation-assist-target')).data, 'M 31');
      expect(find.textContaining('The telescope is on the target.'), findsOneWidget);
      await tap(tester, key('rotation-assist-start'));
      expect((rig.sent['$_readout/start']! as Map)['position_angle_deg'], 35);

      await tap(tester, key('camera-turn-resume'));
      expect(rig.sent[_resume], {'recenter': false, 'refocus': false});
      expect(page, findsOneWidget, reason: 'until the run goes on');
      await goesOn(tester, link);
      expect(page, findsNothing);
      expect(ask, findsNothing);
      expect(tester.takeException(), isNull);
      await closeLook(tester, shell);
    });

    testWidgets('$where: Use this angle in the readout images the target as the camera is', (tester) async {
      final (shell, _, rig) = await asked(tester, look, size: size);
      await tester.tap(find.text('Rotate camera').hitTestable());
      await settle(tester);
      await tap(tester, key('camera-turn-keep'));
      expect(rig.sent[_resume], {'recenter': false, 'refocus': false, 'keep_camera_angle': true});
      await closeLook(tester, shell);
    });
  }

  for (final look in Look.values) {
    testWidgets('${look.title}: Back from the readout while the run still waits asks again', (tester) async {
      final (shell, _, rig) = await asked(tester, look);
      await tester.tap(find.text('Rotate camera').hitTestable());
      await settle(tester);
      expect(page, findsOneWidget);
      await tester.pageBack();
      await settle(tester);
      expect(page, findsNothing);
      expect(ask, findsOneWidget);
      expect(rig.told, isNot(contains(_resume)));
      await closeLook(tester, shell);
    });

    testWidgets('${look.title}: a readout of the target before says nothing about this one', (tester) async {
      final (shell, _, rig) = await asked(tester, look);
      rig.answers['$_readout/state'] = _onTarget(120);
      Future<void> read() async {
        unawaited(shell.read(rotationAssistProvider.notifier).refresh());
        await settle(tester);
      }
      ButtonStyle? resume() =>
          tester.widget<FilledButton>(key('camera-turn-resume')).style;

      await tester.tap(find.text('Rotate camera').hitTestable());
      await read();
      expect(key('rotation-assist-intro'), findsOneWidget);
      expect(key('rotation-assist-delta'), findsNothing);
      expect(key('rotation-assist-stale'), findsNothing);
      expect(resume(), PhoneFoot.quietColors, reason: 'the camera is 32.4° off');

      rig.answers['$_readout/state'] = _onTarget(35);
      await read();
      expect(tester.widget<Text>(key('rotation-assist-delta')).data, '+0.2°');
      expect(resume(), isNull, reason: 'the next step now');

      rig.silent.add('$_readout/state');
      for (var i = 0; i < 20; i++) {
        await tester.pump(const Duration(seconds: 1));
      }
      expect(key('rotation-assist-old'), findsOneWidget);
      expect(resume(), PhoneFoot.quietColors, reason: 'on target when it answered last');
      expect(tester.widget<FilledButton>(key('camera-turn-resume')).enabled, isTrue);
      await closeLook(tester, shell);
    });

    testWidgets('${look.title}: an answer the rig refuses says why, and the question stays', (tester) async {
      final (shell, _, rig) = await asked(tester, look);
      rig.refuse[_resume] = (409, 'The dome is closed.');
      await tester.tap(find.text('Resume').hitTestable());
      await settle(tester);
      expect(find.textContaining('The dome is closed.'), findsOneWidget);
      expect(ask, findsOneWidget);
      await closeLook(tester, shell);
    });

    testWidgets('${look.title}: the question and its page are in Brazilian Portuguese', (tester) async {
      final link = RigLink();
      final shell = await showLook(tester, look, _rig(), socket: link.call);
      shell.read(appLocaleProvider.notifier).set(const Locale('pt', 'BR'));
      await settle(tester);
      link.send('sequence.paused', _waits);
      await settle(tester);
      expect(find.textContaining('Gire a câmera 32,4° para M 31'), findsOneWidget);
      await tester.tap(find.text('Girar câmera').hitTestable());
      await settle(tester);
      expect(find.text('Ângulo do plano'), findsOneWidget);
      expect(find.text('Usar este ângulo'), findsWidgets);
      await closeLook(tester, shell);
    });
  }

  testWidgets('Standard: a closed question leaves the way to the readout on the running plan', (tester) async {
    final (shell, _, _) = await asked(tester, Look.full);
    shell.read(selectedSequenceIdProvider.notifier).select('run');
    await settle(tester);
    await tester.tap(find.text('Close').hitTestable());
    await settle(tester);
    await tester.tap(key('run-band-turn-camera').hitTestable());
    await settle(tester);
    expect(page, findsOneWidget);
    await closeLook(tester, shell);
  });

  /// Plan with two framings, or the same plan while it waits for the first one.
  List<Object> plan({bool waits = false, List<SimpleTarget>? targets}) => [
    simpleRunProvider.overrideWith(
      () => _Queue(
        SimpleRun(
          sequenceId: waits ? 'run' : 'night',
          started: waits,
          targets: targets ??
              [
                _target('M 31', 35),
                _target('M 32', 215),
                _target('M 33', 120),
                _target('M 45', null),
                _target('M 1', 0, chosen: false),
              ],
        ),
      ),
    ),
  ];

  for (final look in [Look.simple, Look.phone]) {
    testWidgets('${look.title}: a closed question leaves the way to the readout in Plan', (tester) async {
      final link = RigLink();
      final shell = await showLook(
        tester,
        look,
        _rig(),
        socket: link.call,
        overrides: plan(waits: true),
      );
      shell.read(selectedSequenceIdProvider.notifier).select('run');
      link.send('sequence.paused', _waits);
      await settle(tester);
      expect(ask, findsOneWidget);
      expect(find.textContaining('Waiting for the camera to be turned'), findsWidgets);
      expect(
        await follow(tester, look, const Way(['section:plan'], shows: '#simple-run-turn-camera')),
        isNull,
      );
      await tap(tester, key('simple-run-turn-camera'));
      expect(page, findsOneWidget);
      await closeLook(tester, shell);
    });
  }

  Map<String, Object?> rotator(String state) => {
    '/api/v1/equipment/rotator': {'device_id': 'd', 'name': 'Rotator', 'state': state},
  };

  for (final (look, size) in [
    (Look.simple, null),
    (Look.phone, null),
    (Look.phone, const Size(320, 568)),
  ]) {
    final where = '${look.title}${size == null ? '' : ' at ${size.width.round()}×${size.height.round()}'}';
    testWidgets('$where: before the start Plan says where the camera must be turned by hand', (tester) async {
      final shell = await showLook(
        tester,
        look,
        FakeRig(rotator('disconnected')),
        size: size,
        overrides: plan(),
      );
      if (look == Look.simple) {
        expect(await follow(tester, look, const Way(['section:plan'], shows: '#simple-run-queue-open')), isNull);
        await tap(tester, key('simple-run-queue-open'));
      } else {
        await tap(
          tester,
          find.descendant(of: find.byType(SimpleRunTracker), matching: find.byType(InkWell)).first,
        );
      }
      String row(int i) => tester
          .widgetList<Text>(
            find.descendant(of: key('simple-run-edit-$i'), matching: find.byType(Text)),
          )
          .map((t) => t.data)
          .join('|');
      expect(row(0), contains('turn camera to 35°'));
      expect(row(1), isNot(contains('turn camera')), reason: 'the same framing upside down');
      expect(row(2), contains('turn camera to 120°'));
      expect(row(3), isNot(contains('°')));
      expect(row(4), isNot(contains('turn camera')), reason: 'nobody touched its angle');
      if (look != Look.simple) {
        expect(await follow(tester, look, const Way(['section:plan'], shows: '#simple-run-start')), isNull);
        expect(key('simple-run-start').hitTestable(), findsOneWidget, reason: 'not pushed away');
      }
      expect(tester.takeException(), isNull);
      await closeLook(tester, shell);
    });
  }

  // It takes the plan and images at any angle: Ara must not promise a pause.
  const older = {
    '/api/v1/server/info': {'server_uuid': 'rig', 'version': '0.9.0'},
  };

  for (final look in [Look.simple, Look.phone]) {
    testWidgets('${look.title}: an older rig does not ask, so Plan does not say so', (tester) async {
      final shell = await showLook(
        tester,
        look,
        FakeRig({...rotator('disconnected'), ...older}),
        overrides: plan(),
      );
      if (look == Look.simple) {
        expect(await follow(tester, look, const Way(['section:plan'], shows: '#simple-run-queue-open')), isNull);
      }
      await tap(
        tester,
        look == Look.simple
            ? key('simple-run-queue-open')
            : find.descendant(of: find.byType(SimpleRunTracker), matching: find.byType(InkWell)).first,
      );
      expect(key('simple-run-edit-0'), findsOneWidget);
      expect(find.textContaining('turn camera'), findsNothing);
      await closeLook(tester, shell);
    });
  }

  for (final (does, rig, says) in [
    ('names the targets to turn for', const <String, Object?>{}, findsOneWidget),
    ('promises no pause on an older rig', older, findsNothing),
  ]) {
    testWidgets('Standard: Run $does', (tester) async {
      final body = buildImagingRunBody(
        raDeg: 10, decDeg: 41, targetName: 'M31', exposureSeconds: 120, frameCount: 10, positionAngleDeg: 35);
      final shell = await showLook(
        tester,
        Look.full,
        FakeRig({
          ...rotator('disconnected'),
          ...rig,
          '/api/v1/sequences/run': {'id': 'run', 'name': 'Horsehead', 'body': body},
        }),
        overrides: [
          setupPolarAlignStateProvider.overrideWithValue(SetupStepState.done),
        ],
      );
      shell.read(selectedSequenceIdProvider.notifier).select('run');
      await settle(tester);
      await tester.tap(find.text('Run').hitTestable().last);
      await settle(tester);
      expect(find.text('Start run'), findsOneWidget);
      expect(find.textContaining('M31 (35°)'), says);
      await closeLook(tester, shell);
    });
  }

  for (final look in [Look.simple, Look.phone]) {
    testWidgets('${look.title}: Plan says turn by hand for an angle somebody set, not for the untouched 0°', (tester) async {
      final shell = await showLook(tester, look, FakeRig(rotator('disconnected')));
      shell.read(planetariumSelectionProvider.notifier).set(
        const PlanetariumSelection(
          name: 'M 31', kind: 'Galaxy', raHours: 0.73, decDeg: 41.4,
          raJ2000Hours: 0.71, decJ2000Deg: 41.27, altDeg: 62, maxAltDeg: 74,
        ),
      );
      void turnTo(double angle) => shell.read(planFramingProvider.notifier).set(
        PlanFraming(on: true, raDeg: 11.2, decDeg: 41.7, rotationDeg: angle, name: 'M 31'),
      );
      turnTo(35);
      expect(
        await follow(tester, look, const Way(['section:plan', 'fold:#simple-run-options'], shows: '#simple-run-framing')),
        isNull,
      );
      expect(find.text('Framing 35° · off center · turn by hand'), findsOneWidget);
      turnTo(0);
      await settle(tester);
      expect(find.text('Framing 0° · off center'), findsOneWidget);
      await closeLook(tester, shell);
    });
  }

  testWidgets('with a rotator Plan only says the angles', (tester) async {
    final shell = await showLook(
      tester,
      Look.simple,
      FakeRig(rotator('connected')),
      overrides: plan(),
    );
    expect(
      await follow(tester, Look.simple, const Way(['section:plan', '#simple-run-queue-open'], shows: '#simple-run-edit-0')),
      isNull,
    );
    expect(find.textContaining('35°'), findsOneWidget);
    expect(find.textContaining('turn camera'), findsNothing);
    await closeLook(tester, shell);
  });

  testWidgets('Monitor says how far the camera must be turned', (tester) async {
    final link = RigLink();
    final shell = await showLook(
      tester,
      Look.simple,
      _rig(),
      socket: link.call,
      overrides: plan(waits: true),
    );
    shell.read(selectedSequenceIdProvider.notifier).select('run');
    link.send('sequence.paused', _waits);
    await settle(tester);
    expect(
      shell.read(sequenceRunStateProvider).value?.cameraTurn,
      isA<CameraTurnInfo>(),
    );
    await openPhoneMenu(tester);
    await tester.tap(find.text('Monitor').hitTestable());
    await settle(tester);
    expect(find.descendant(of: key('simple-monitor'), matching: ask), findsOneWidget, reason: 'the question itself');
    shell.read(rigPromptsProvider.notifier).close(shell.read(cameraTurnProvider)!);
    await settle(tester);
    expect(find.textContaining('the words of the rig'), findsNothing);
    expect(find.descendant(of: key('simple-monitor'), matching: ask), findsOneWidget);
    await closeLook(tester, shell);
  });
}
