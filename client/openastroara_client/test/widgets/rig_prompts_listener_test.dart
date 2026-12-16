import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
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

void main() {
  late _Prompts prompts;
  late ProviderContainer c;

  Future<void> pump(WidgetTester tester) async {
    prompts = _Prompts();
    c = ProviderContainer(
      overrides: [rigPromptsProvider.overrideWith(() => prompts)],
    );
    addTearDown(c.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: c,
        child: const MaterialApp(
          home: RigPromptsListener(child: Scaffold(body: Text('a tab'))),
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
    await rigSays(tester, [_dew, _cooler, _calibration, _mount, _gone, _waits]);
    expect(dialog, findsOneWidget);
    for (final words in [
      'Dew may be forming',
      'Cooler not responding',
      'The guider could not calibrate',
      "Mount didn't connect",
      'M42 is no longer on the list',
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
}
