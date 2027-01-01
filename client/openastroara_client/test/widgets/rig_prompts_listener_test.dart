import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:openastroara/l10n/app_localizations.dart';
import 'package:openastroara/l10n_delegates.dart';
import 'package:openastroara/models/sequence/sequence_summary.dart' show CameraTurnInfo;
import 'package:openastroara/state/app_shell_state.dart';
import 'package:openastroara/state/rig_prompts_state.dart';
import 'package:openastroara/state/settings/equipment_connection_state.dart'
    show EquipmentDeviceType;
import 'package:openastroara/state/settings/settings_nav.dart';
import 'package:openastroara/widgets/emergency_stop_button.dart';
import 'package:openastroara/widgets/rig_prompts_listener.dart';

/// The open prompts as a test puts them there, and the buttons pressed.
class _Prompts extends RigPromptsNotifier {
  final calls = <String>[];
  Object? refusal;

  @override
  List<RigPrompt> build() => const [];
  void now(List<RigPrompt> open) => state = open;

  @override
  Future<void> reconnect(RigPrompt prompt) async =>
      calls.add('reconnect ${prompt.device!.name}');

  @override
  Future<void> resume(
    RigPrompt prompt, {
    required bool recenter,
    bool refocus = false,
  }) async {
    calls.add('resume ${prompt.sequenceId} $recenter $refocus');
    if (refusal case final e?) throw e;
  }

  /// Whether an answer to a hand swap is sent.
  var sends = true;
  Future<bool> _answer(String call) async {
    calls.add(call);
    if (refusal case final e?) throw e;
    return sends;
  }

  @override
  Future<bool> swapDone(RigPrompt prompt) => _answer('in ${prompt.slot}');
  @override
  Future<bool> cancelSwap(RigPrompt prompt) => _answer('cancel');
}

const _dew = RigPrompt(RigPromptKind.dew, switchUp: true);
const _cooler = RigPrompt(RigPromptKind.coolerNotResponding);
const _calibration = RigPrompt(RigPromptKind.guiderCalibrationFailed);
const _mount = RigPrompt(
  RigPromptKind.deviceFailed,
  device: EquipmentDeviceType.mount,
);
const _gone = RigPrompt(RigPromptKind.planTargetGone, target: 'M42');
const _waits = RigPrompt(
  RigPromptKind.runWaits,
  sequenceId: 's',
  rigWords: 'Put the lens cap on.',
);

const _swap = RigPrompt(
  RigPromptKind.filterSwap,
  slot: 1,
  target: 'Ha',
  current: 'L',
);
const _turn = RigPrompt(
  RigPromptKind.turnCamera,
  sequenceId: 's',
  turn: CameraTurnInfo(
    targetName: 'M 31',
    positionAngleDeg: 35,
    cameraAngleDeg: 2.6,
    turnDeg: 32.4,
  ),
);
final _stop = RigPrompt(
  RigPromptKind.emergencyStopMissed,
  at: DateTime(2026, 1, 2, 2, 14),
);
const _guide = RigPrompt(RigPromptKind.guideStartFailed, rigWords: 'star lost');

void main() {
  late _Prompts prompts;
  late ProviderContainer c;

  Future<void> pump(WidgetTester tester, {Locale? locale}) async {
    prompts = _Prompts();
    c = ProviderContainer(
      overrides: [rigPromptsProvider.overrideWith(() => prompts)],
    );
    addTearDown(c.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: c,
        child: MaterialApp(
          locale: locale,
          localizationsDelegates: appLocalizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: const RigPromptsListener(child: Scaffold(body: Text('a tab'))),
        ),
      ),
    );
  }

  Future<void> rigSays(WidgetTester tester, List<RigPrompt> open) async {
    prompts.now(open);
    await tester.pumpAndSettle();
  }

  final dialog = find.byType(AlertDialog);

  testWidgets('every kind has its sentence in one dialog, the waiting run first', (tester) async {
    await pump(tester);
    expect(dialog, findsNothing);
    await rigSays(tester, [_dew]);
    await rigSays(tester, [_dew, _cooler, _calibration, _guide, _mount, _gone, _stop, _waits]);
    expect(dialog, findsOneWidget);
    for (final words in [
      'Dew may be forming',
      'Cooler not responding',
      'The guider could not calibrate',
      "Guiding didn't start: star lost.",
      "Mount didn't connect",
      'M42 is no longer on the list',
      '02:14: pressed while this app had no link to the rig.',
    ]) {
      expect(find.textContaining(words), findsOneWidget);
      expect(
        tester.getTopLeft(find.textContaining('Put the lens cap on.')).dy,
        lessThan(tester.getTopLeft(find.textContaining(words)).dy),
      );
    }
  });

  testWidgets('it goes by itself when the rig has nothing left to say', (tester) async {
    await pump(tester);
    await rigSays(tester, [_dew, _mount]);
    await rigSays(tester, [_mount]);
    expect(find.textContaining('Dew may be forming'), findsNothing);
    expect(dialog, findsOneWidget);
    await rigSays(tester, []);
    expect(dialog, findsNothing);
    expect(find.text('a tab'), findsOneWidget);
  });

  testWidgets('Close puts away what it shows; the next warning opens it again', (tester) async {
    await pump(tester);
    await rigSays(tester, [_dew, _mount]);
    await tester.tapAt(const Offset(5, 5));
    await tester.pumpAndSettle();
    expect(dialog, findsOneWidget, reason: 'a click beside it is no answer');
    await tester.tap(find.text('Close'));
    await tester.pumpAndSettle();
    expect(dialog, findsNothing);
    expect(c.read(rigPromptsProvider), isEmpty);
    await rigSays(tester, [_cooler]);
    expect(dialog, findsOneWidget);
  });

  testWidgets('Resume asks about the target as the Run tab does, and a refusal shows', (tester) async {
    await pump(tester);
    await rigSays(tester, [_waits]);
    prompts.refusal = StateError('Finish the filter swap first.');
    await tester.tap(find.text('Resume'));
    await tester.pumpAndSettle();
    expect(prompts.calls, isEmpty);
    await tester.tap(find.text('Just resume'));
    await tester.pumpAndSettle();
    expect(prompts.calls, ['resume s false false']);
    expect(find.textContaining('Finish the filter swap first.'), findsOneWidget);
    expect(dialog, findsOneWidget);
  });

  testWidgets('a run that goes on takes only its own dialog, not the question over it', (tester) async {
    await pump(tester);
    await rigSays(tester, [_waits]);
    await tester.tap(find.text('Resume'));
    await tester.pumpAndSettle();
    await rigSays(tester, []);
    expect(find.text('Resume imaging?'), findsOneWidget);
    expect(find.text('The rig needs you'), findsNothing);
  });

  testWidgets('Reconnect stays until the device is back; Devices opens its settings page', (tester) async {
    await pump(tester);
    await rigSays(tester, [_mount]);
    await tester.tap(find.text('Reconnect'));
    await tester.pumpAndSettle();
    expect(prompts.calls, ['reconnect mount']);
    expect(dialog, findsOneWidget);
    await tester.tap(find.text('Devices'));
    await tester.pumpAndSettle();
    expect(dialog, findsNothing);
    expect(c.read(selectedTabIndexProvider), kOptionsTabIndex);
    expect(c.read(selectedSettingsPanelProvider), 'eq.mount');
  });

  testWidgets('the camera to turn comes first, with how far, and Resume goes to the run', (tester) async {
    await pump(tester);
    await rigSays(tester, [_dew, _turn]);
    final ask = find.textContaining('Turn the camera 32.4° for M 31');
    expect(ask, findsOneWidget);
    expect(find.textContaining('The plan has 35.0°, the camera is at 2.6°.'), findsOneWidget);
    expect(
      tester.getTopLeft(ask).dy,
      lessThan(tester.getTopLeft(find.textContaining('Dew may be forming')).dy),
    );
    prompts.refusal = StateError('Finish the filter swap first.');
    await tester.tap(find.text('Resume'));
    await tester.pumpAndSettle();
    expect(prompts.calls, ['resume s false false'], reason: 'no question about centering: it centers anyway');
    expect(find.textContaining('Finish the filter swap first.'), findsOneWidget);
    expect(ask, findsOneWidget);
  });

  testWidgets('a rotator that is not connected is named in place of the angles', (tester) async {
    await pump(tester);
    await rigSays(tester, [
      const RigPrompt(
        RigPromptKind.turnCamera,
        sequenceId: 's',
        turn: CameraTurnInfo(
          positionAngleDeg: 35,
          cameraAngleDeg: 40,
          turnDeg: -5,
          rotatorNotConnected: true,
        ),
      ),
    ]);
    expect(find.textContaining('Turn the camera 5.0°\n'), findsOneWidget, reason: 'a target without a name');
    expect(find.textContaining('The rotator is not connected.'), findsOneWidget);
  });

  testWidgets('a filter to swap by hand comes first and is answered with its three buttons', (tester) async {
    await pump(tester);
    await rigSays(tester, [_dew, _swap]);
    final install = find.textContaining('Install the Ha filter');
    expect(find.textContaining('Take out L and swap in Ha'), findsOneWidget);
    expect(
      tester.getTopLeft(install).dy,
      lessThan(tester.getTopLeft(find.textContaining('Dew may be forming')).dy),
      reason: 'a run may stand still for it',
    );
    await tester.tap(find.widgetWithText(FilledButton, 'Ha is in'));
    await tester.pumpAndSettle();
    expect(prompts.calls, ['in 1']);
    expect(install, findsOneWidget, reason: 'it goes when the wheel says so');
    expect(find.textContaining("Couldn't confirm"), findsNothing);
    await tester.tap(find.text('Cancel swap'));
    await tester.pumpAndSettle();
    expect(prompts.calls, ['in 1', 'cancel']);
    await tester.tap(find.text('Later'));
    await tester.pumpAndSettle();
    expect(prompts.calls, hasLength(2), reason: 'Later answers nothing');
    expect(install, findsNothing);
    expect(find.textContaining('Dew may be forming'), findsOneWidget);
  });

  testWidgets('an answer to the filter swap that did not reach the rig keeps the question and says why', (tester) async {
    await pump(tester);
    await rigSays(tester, [_swap]);
    prompts.sends = false;
    await tester.tap(find.text('Ha is in'));
    await tester.pumpAndSettle();
    expect(find.text("Couldn't confirm the filter: Another action is still in progress."), findsOneWidget);
    prompts.refusal = StateError('The wheel is off.');
    await tester.tap(find.text('Cancel swap'));
    await tester.pumpAndSettle();
    expect(find.textContaining("Couldn't cancel the swap: The wheel is off."), findsOneWidget);
    expect(find.textContaining('Install the Ha filter'), findsOneWidget);
    expect(find.text('Ha is in').hitTestable(), findsOneWidget);
  });

  testWidgets('the filter swap dialog is in Brazilian Portuguese', (tester) async {
    await pump(tester, locale: const Locale('pt', 'BR'));
    await rigSays(tester, [const RigPrompt(RigPromptKind.filterSwap, slot: 3)]);
    expect(find.textContaining('Coloque o filtro Posição 3'), findsOneWidget);
    for (final label in ['Cancelar troca', 'Depois', 'Posição 3 colocado']) {
      expect(find.text(label), findsOneWidget);
    }
  });

  testWidgets('it lies over the status bar, so it has Emergency Stop itself', (tester) async {
    await pump(tester);
    await rigSays(tester, [_mount]);
    expect(find.byType(EmergencyStopButton).hitTestable(), findsOneWidget);
  });

  testWidgets('a held Emergency Stop keeps the window until the finger lifts', (tester) async {
    await pump(tester);
    await rigSays(tester, [_mount]);
    final finger = await tester.startGesture(tester.getCenter(find.byType(EmergencyStopButton)));
    await tester.pump(const Duration(milliseconds: 600));
    prompts.now([]); // the mount came back
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(dialog, findsOneWidget);
    await finger.up();
    await tester.pumpAndSettle();
    expect(dialog, findsNothing);
  });

  testWidgets('Live View that stopped is a message with nothing to answer, told once', (tester) async {
    await pump(tester);
    prompts.now(const [RigPrompt(RigPromptKind.liveViewStopped, device: EquipmentDeviceType.camera)]);
    await tester.pump();
    await tester.pump();
    expect(dialog, findsNothing);
    expect(find.textContaining('Live View stopped. No camera is connected.'), findsOneWidget);
    expect(c.read(rigPromptsProvider), isEmpty);
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    expect(find.byType(SnackBar), findsNothing);
  });
}
