import 'dart:async';

import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openastroara/l10n/l10n.dart';
import 'package:openastroara/l10n_delegates.dart';
import 'package:openastroara/state/ws/ws_providers.dart';
import 'package:openastroara/models/discovered_device.dart';
import 'package:openastroara/models/equipment_device_status.dart';
import 'package:openastroara/models/rotator_status.dart';
import 'package:openastroara/models/server.dart';
import 'package:openastroara/models/sequence/sequence_summary.dart';
import 'package:openastroara/screens/settings/panels/equipment_rotator_panel.dart';
import 'package:openastroara/services/equipment_device_api.dart';
import 'package:openastroara/services/saved_server_service.dart';
import 'package:openastroara/state/equipment/device_command_state.dart';
import 'package:openastroara/state/equipment/rotator_command_state.dart';
import 'package:openastroara/state/equipment/rotator_state.dart';
import 'package:openastroara/state/app_locale_state.dart';
import 'package:openastroara/state/saved_server_state.dart';
import 'package:openastroara/state/simple_messages_state.dart';
import 'package:openastroara/state/sequencer/sequence_list_state.dart';

import '../../../support/refused_answer.dart';

class _FakeSavedServerService implements SavedServerService {
  _FakeSavedServerService(this._stored);
  final List<AraServer> _stored;
  @override
  Future<List<AraServer>> loadAll() async => List.unmodifiable(_stored);
  @override
  Future<void> saveAll(List<AraServer> servers) async {}
  @override
  Future<void> add(AraServer server) async {}
}

class _FakeRotatorApi implements EquipmentDeviceClient<RotatorStatus> {
  @override
  Future<void> forget() async {
    calls.add('forget');
  }
  _FakeRotatorApi(this.status);
  RotatorStatus? status;
  final List<String> calls = [];
  @override
  Future<RotatorStatus?> getStatus() async => status;
  @override
  Future<void> connect(DiscoveredDevice device) async =>
      calls.add('connect:${device.name}');
  @override
  Future<void> disconnect() async => calls.add('disconnect');
  /// Holds the answer of a command until the test gives it.
  Completer<void>? answer;
  @override
  Future<void> command(String subpath, [Map<String, dynamic>? body]) async {
    calls.add('command:$subpath:$body');
    await answer?.future;
  }
  @override
  void close() {}
}

RotatorStatus _status({
  EquipmentConnectionState state = EquipmentConnectionState.connected,
  bool canReverse = true,
  bool reverse = false,
  String runtimeState = 'idle',
}) =>
    RotatorStatus(
      deviceId: 'rot-0',
      name: 'Pyxis',
      connectionState: state,
      capabilities:
          RotatorCapabilities(canReverse: canReverse, stepSize: 0.5),
      runtimeState: runtimeState,
      mechanicalAngleDeg: 12.5,
      skyAngleDeg: 100.0,
      reverse: reverse,
    );

Future<void> _wideSurface(WidgetTester tester) async {
  await tester.binding.setSurfaceSize(const Size(1200, 1200));
  addTearDown(() => tester.binding.setSurfaceSize(null));
}

/// The run state the panel reads: a running plan, or none.
class _Run extends SequenceRunStateNotifier {
  _Run(this.running);
  final bool running;
  @override
  Future<SequenceRunStateInfo?> build() async => running
      ? const SequenceRunStateInfo(runId: 'r', state: SequenceRunState.running)
      : null;
}

Future<_FakeRotatorApi> _pump(WidgetTester tester, RotatorStatus? status,
    {bool planRunning = false, Locale? locale, ValueListenable<bool>? open}) async {
  await _wideSurface(tester);
  final api = _FakeRotatorApi(status);
  await tester.pumpWidget(ProviderScope(
    overrides: [
      serverLinkUpProvider.overrideWith((ref) => true),
      savedServerServiceProvider.overrideWithValue(
          _FakeSavedServerService(const [AraServer(hostname: 'h', port: 5555)])),
      rotatorApiFactoryProvider.overrideWithValue((_) => api),
      if (locale != null) appLocaleProvider.overrideWithBuild((_, _) => locale),
      sequenceRunStateProvider.overrideWith(() => _Run(planRunning)),
      sequenceApiProvider.overrideWithValue(null),
    ],
    child: MaterialApp(
      locale: locale,
      localizationsDelegates: appLocalizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Scaffold(
        body: ValueListenableBuilder(
          valueListenable: open ?? ValueNotifier(true),
          builder: (_, open, _) => open ? const EquipmentRotatorPanel() : const SizedBox(),
        ),
      ),
    ),
  ));
  await tester.pumpAndSettle();
  return api;
}

void main() {
  testWidgets('renders live angles + reverse toggle + move/sync', (tester) async {
    await _pump(tester, _status());
    expect(find.text('Pyxis'), findsOneWidget);
    expect(find.text('Sky angle'), findsOneWidget);
    expect(find.text('100.0°'), findsOneWidget);
    expect(find.text('12.5°'), findsOneWidget);
    expect(find.text('Reverse direction'), findsOneWidget);
    // Two switches: the reverse toggle (in the card) + auto-connect-on-boot.
    expect(find.byType(Switch), findsNWidgets(2));
    expect(find.widgetWithText(FilledButton, 'Move'), findsOneWidget);
    expect(find.widgetWithText(OutlinedButton, 'Sync'), findsOneWidget);
  });

  testWidgets('Move sends target_angle_deg + use_sky_angle', (tester) async {
    final api = await _pump(tester, _status());
    await tester.enterText(find.byType(TextField), '270');
    await tester.tap(find.widgetWithText(FilledButton, 'Move'));
    await tester.pumpAndSettle();
    expect(
        api.calls.any((c) =>
            c.startsWith('command:move:') &&
            c.contains('target_angle_deg: 270') &&
            c.contains('use_sky_angle: true')),
        isTrue,
        reason: api.calls.toString());
  });

  testWidgets('the sky angle checkbox is the iOS checkbox on iOS and Material on macOS', (tester) async {
    await _pump(tester, _status());
    final ios = Theme.of(tester.element(find.byType(EquipmentRotatorPanel))).platform == TargetPlatform.iOS;
    expect(find.byType(CupertinoCheckbox), ios ? findsOneWidget : findsNothing);
    expect(find.byType(Checkbox), findsOneWidget);
  }, variant: TargetPlatformVariant({TargetPlatform.iOS, TargetPlatform.macOS}));

  testWidgets('Sync sends sky_angle_deg', (tester) async {
    final api = await _pump(tester, _status());
    await tester.enterText(find.byType(TextField), '45');
    await tester.tap(find.widgetWithText(OutlinedButton, 'Sync'));
    await tester.pumpAndSettle();
    expect(api.calls.any((c) => c.startsWith('command:sync:') && c.contains('45')),
        isTrue,
        reason: api.calls.toString());
  });

  testWidgets('toggling Reverse sends the reverse command', (tester) async {
    final api = await _pump(tester, _status(reverse: false));
    // The reverse toggle is the card's Switch (first in tree order, before the
    // auto-connect-on-boot Switch).
    await tester.tap(find.byType(Switch).first);
    await tester.pumpAndSettle();
    expect(api.calls.any((c) => c.startsWith('command:reverse:')), isTrue,
        reason: api.calls.toString());
  });

  // #1751: the help of the rotator limits names this switch.
  testWidgets('the reverse toggle has its name in Brazilian Portuguese', (tester) async {
    await _pump(tester, _status(), locale: const Locale('pt', 'BR'));
    expect(find.text('Inverter direção'), findsOneWidget);
  });

  testWidgets('no reverse toggle when the device cannot reverse', (tester) async {
    await _pump(tester, _status(canReverse: false));
    expect(find.text('Reverse direction'), findsNothing);
    // Only the auto-connect-on-boot switch remains.
    expect(find.byType(Switch), findsOneWidget);
  });

  bool sent(_FakeRotatorApi api, String verb) =>
      api.calls.any((c) => c.startsWith('command:$verb:'));

  testWidgets('while a plan runs, Move asks first in a dialog and sends nothing',
      (tester) async {
    final api = await _pump(tester, _status(), planRunning: true);
    await tester.enterText(find.byType(TextField), '270');
    await tester.tap(find.widgetWithText(FilledButton, 'Move'));
    await tester.pumpAndSettle();
    expect(find.widgetWithText(AlertDialog, 'A plan is running. Rotate anyway?'),
        findsOneWidget);
    expect(sent(api, 'move'), isFalse, reason: api.calls.toString());
  });

  testWidgets('while a plan runs, Sync asks first in a dialog and sends nothing',
      (tester) async {
    final api = await _pump(tester, _status(), planRunning: true);
    await tester.enterText(find.byType(TextField), '45');
    await tester.tap(find.widgetWithText(OutlinedButton, 'Sync'));
    await tester.pumpAndSettle();
    expect(find.widgetWithText(AlertDialog, 'A plan is running. Sync anyway?'),
        findsOneWidget);
    expect(sent(api, 'sync'), isFalse, reason: api.calls.toString());
  });

  testWidgets('Cancel on the question sends nothing; Rotate anyway sends the angle asked',
      (tester) async {
    final api = await _pump(tester, _status(), planRunning: true);
    await tester.enterText(find.byType(TextField), '270');
    await tester.tap(find.widgetWithText(FilledButton, 'Move'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(TextButton, 'Cancel'));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
    expect(sent(api, 'move'), isFalse, reason: api.calls.toString());
    await tester.tap(find.widgetWithText(FilledButton, 'Move'));
    await tester.pumpAndSettle();
    // The field changes while the question shows; the asked angle still goes.
    await tester.enterText(find.byType(TextField), '10');
    await tester.tap(find.widgetWithText(FilledButton, 'Rotate anyway'));
    await tester.pumpAndSettle();
    expect(
        api.calls.where((c) => c.startsWith('command:move:')).toList(),
        [
          predicate<String>((c) =>
              c.contains('target_angle_deg: 270') &&
              c.contains('use_sky_angle: true'))
        ],
        reason: api.calls.toString());
  });

  testWidgets('an answer to a question another window has since replaced applies nothing',
      (tester) async {
    final api = await _pump(tester, _status(), planRunning: true);
    await tester.enterText(find.byType(TextField), '270');
    await tester.tap(find.widgetWithText(FilledButton, 'Move'));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsOneWidget);
    final container =
        ProviderScope.containerOf(tester.element(find.byType(AlertDialog)));
    final other = Object();
    container
        .read(rotatorCommandProvider.notifier)
        .request(const RotatorTarget.sync(80), by: other);
    await tester.pump();
    await tester.tap(find.widgetWithText(FilledButton, 'Rotate anyway'));
    await tester.pumpAndSettle();
    expect(api.calls.where((c) => c.startsWith('command:')), isEmpty,
        reason: api.calls.toString());
    final command = container.read(rotatorCommandProvider);
    expect(command.phase, DeviceCommandPhase.asking);
    expect(command.by, same(other));
  });

  testWidgets('a rotator that never starts moving says so after 3 s',
      (tester) async {
    await _pump(tester, _status());
    await tester.enterText(find.byType(TextField), '270');
    await tester.tap(find.widgetWithText(FilledButton, 'Move'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 3500));
    await tester.pump();
    expect(find.text("Couldn't move the rotator"), findsOneWidget);
  });

  testWidgets('Stop right after Move halts it and is no failed move', (
    tester,
  ) async {
    final api = await _pump(tester, _status());
    await tester.enterText(find.byType(TextField), '270');
    await tester.tap(find.widgetWithText(FilledButton, 'Move'));
    await tester.pump();
    await tester.tap(find.byKey(const Key('rotator-stop')));
    await tester.pump();
    expect(sent(api, 'halt'), isTrue, reason: api.calls.toString());
    await tester.pump(const Duration(seconds: 4));
    expect(find.text("Couldn't move the rotator"), findsNothing);
  });

  testWidgets('a refusal that comes after the page closed is still said (#1751)', (tester) async {
    final open = ValueNotifier(true);
    final api = await _pump(tester, _status(), open: open);
    api.answer = Completer();
    await tester.tap(find.byType(Switch).first);
    await tester.pump();
    expect(sent(api, 'reverse'), isTrue, reason: api.calls.toString());
    open.value = false;
    await tester.pump();
    api.answer!.completeError(StateError('x'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.textContaining("Couldn't set reverse"), findsOneWidget);
  });

  testWidgets('a failed move names the move in Brazilian Portuguese (#1751)', (tester) async {
    final api = await _pump(tester, _status(), locale: const Locale('pt', 'BR'));
    api.answer = Completer();
    await tester.enterText(find.byType(TextField), '270');
    await tester.tap(find.widgetWithText(FilledButton, 'Mover'));
    await tester.pump();
    expect(sent(api, 'move'), isTrue, reason: api.calls.toString());
    api.answer!.completeError(StateError('x'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Não foi possível mover: '), findsOneWidget);
  });

  testWidgets('a command the rig refuses because no rotator is connected says so in Brazilian Portuguese (#2366)', (tester) async {
    for (final (command, act) in [
      ('move', find.widgetWithText(FilledButton, 'Mover')),
      ('sync', find.widgetWithText(OutlinedButton, 'Sincronizar')),
      ('halt', find.byKey(const Key('rotator-stop'))),
      ('reverse', find.byType(Switch).first),
    ]) {
      await tester.pumpWidget(const SizedBox());
      final api = await _pump(tester, _status(), locale: const Locale('pt', 'BR'));
      api.answer = Completer();
      await tester.enterText(find.byType(TextField), '270');
      await tester.tap(act);
      await tester.pump();
      expect(sent(api, command), isTrue, reason: api.calls.toString());
      api.answer!.completeError(refusedAnswer('rotator-not-connected'));
      await tester.pumpAndSettle();
      const why = 'Nenhum rotador está conectado. Conecte-o';
      if (command == 'halt') {
        // The app's messages show it, over every tab.
        final m = ProviderScope.containerOf(tester.element(find.byType(Scaffold))).read(simpleMessagesProvider).single;
        expect((m.title, m.detail), ('A parada falhou. O rotador ainda pode girar.', '$why e tente de novo.'));
      } else {
        expect(find.textContaining(why), findsOneWidget, reason: command);
      }
    }
  });

  testWidgets('no device connected shows the empty state + Connect…',
      (tester) async {
    await _pump(tester, null);
    expect(find.text('No rotator connected.'), findsOneWidget);
    expect(find.widgetWithText(TextButton, 'Connect…'), findsOneWidget);
  });
}
