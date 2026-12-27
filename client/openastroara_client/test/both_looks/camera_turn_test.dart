import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:openastroara/features/feature_list.dart' show Way;
import 'package:openastroara/models/sequence/imaging_run_body.dart' show FilterPlanStep;
import 'package:openastroara/models/sequence/sequence_summary.dart';
import 'package:openastroara/screens/simple/simple_plan_panel.dart' show SimpleRunTracker;
import 'package:openastroara/state/app_locale_state.dart';
import 'package:openastroara/state/rig_prompts_state.dart';
import 'package:openastroara/state/sequencer/sequence_list_state.dart';
import 'package:openastroara/state/simple_run_state.dart';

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

SimpleTarget _target(String name, double? angle) => SimpleTarget(
  name: name,
  raDeg: 83.8,
  decDeg: -5.39,
  positionAngleDeg: angle,
  steps: const [
    FilterPlanStep(filterName: 'L', exposureSeconds: 120, frameCount: 90),
  ],
);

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
      if (look != Look.simple) {
        expect(await follow(tester, look, const Way(['section:plan'], shows: '#simple-run-start')), isNull);
        expect(key('simple-run-start').hitTestable(), findsOneWidget, reason: 'not pushed away');
      }
      expect(tester.takeException(), isNull);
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
