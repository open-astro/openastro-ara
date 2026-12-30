import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openastroara/l10n/app_localizations.dart';
import 'package:openastroara/l10n_delegates.dart';
import 'package:openastroara/state/ws/ws_providers.dart';
import 'package:openastroara/models/discovered_device.dart';
import 'package:openastroara/models/equipment_device_status.dart';
import 'package:openastroara/models/flat_panel_status.dart';
import 'package:openastroara/models/server.dart';
import 'package:openastroara/screens/settings/panels/equipment_flat_panel.dart';
import 'package:openastroara/services/equipment_driver_api.dart';
import 'package:openastroara/services/equipment_device_api.dart';
import 'package:openastroara/services/saved_server_service.dart';
import 'package:openastroara/state/equipment/flat_panel_state.dart';
import 'package:openastroara/state/saved_server_state.dart';
import 'package:openastroara/state/sequencer/sequence_list_state.dart';
import 'package:openastroara/state/profile_management_state.dart';
import 'package:openastroara/state/settings/safety_policies_state.dart';
import 'package:openastroara/widgets/settings/section_load_state.dart';

import '../../../support/fake_section_rig.dart';
import '../../../support/refused_answer.dart';
import '../../../support/safety_section.dart';
import '../../../support/settings_values.dart';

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

class _FakeFlatApi implements EquipmentDeviceClient<FlatPanelStatus> {
  @override
  Future<void> forget() async {
    calls.add('forget');
  }
  _FakeFlatApi(this.status);
  FlatPanelStatus? status;
  final List<String> calls = [];
  final List<Map<String, dynamic>?> bodies = [];
  Object? commandError; // when set, `command` throws it (a failing device)

  @override
  Future<FlatPanelStatus?> getStatus() async => status;
  @override
  Future<void> connect(DiscoveredDevice device) async =>
      calls.add('connect:${device.name}');
  @override
  Future<void> disconnect() async => calls.add('disconnect');
  @override
  Future<void> command(String subpath, [Map<String, dynamic>? body]) async {
    calls.add('command:$subpath');
    bodies.add(body);
    if (commandError != null) throw commandError!;
  }
  @override
  void close() {}
}

FlatPanelStatus _status({
  EquipmentConnectionState state = EquipmentConnectionState.connected,
  bool lightOn = false,
  int brightness = 0,
  bool coverOpen = false,
  String runtimeState = 'cover_closed',
  int maxBrightness = 255,
  bool hasCover = true,
  bool hasCalibrator = true,
  bool lightWarming = false,
}) =>
    FlatPanelStatus(
      deviceId: 'flat-0',
      name: 'FlatMaster',
      connectionState: state,
      runtimeState: runtimeState,
      coverOpen: coverOpen,
      lightOn: lightOn,
      brightness: brightness,
      maxBrightness: maxBrightness,
      hasCover: hasCover,
      hasCalibrator: hasCalibrator,
      lightWarming: lightWarming,
    );

// The settings panels are designed for the wide right-hand pane; give the test a
// generous surface so the shared SettingsSwitchRow doesn't overflow at 800px.
Future<void> _wideSurface(WidgetTester tester) async {
  await tester.binding.setSurfaceSize(const Size(1200, 900));
  addTearDown(() => tester.binding.setSurfaceSize(null));
}

Future<_FakeFlatApi> _pump(WidgetTester tester, FlatPanelStatus? status, {FakeSafetySection? safety, Locale? locale}) async {
  await _wideSurface(tester);
  final api = _FakeFlatApi(status);
  await tester.pumpWidget(ProviderScope(
    overrides: [
      serverLinkUpProvider.overrideWith((ref) => true),
      savedServerServiceProvider.overrideWithValue(
          _FakeSavedServerService(const [AraServer(hostname: 'h', port: 5555)])),
      flatPanelApiFactoryProvider.overrideWithValue((_) => api),
      deviceDriverProvider.overrideWith((ref, type) async => null),
      sequenceApiProvider.overrideWithValue(null), // no plan on the rig
      if (safety != null) ...[
        // The rig's safety policies, loaded as in the app (ADR 0015).
        profileApiProvider.overrideWithValue(FakeSectionRig({}).api()),
        safetyPoliciesProvider.overrideWith(() => safety),
      ],
    ],
    child: MaterialApp(
      locale: locale,
      localizationsDelegates: appLocalizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: const Scaffold(body: EquipmentFlatPanel()),
    ),
  ));
  await tester.pumpAndSettle();
  return api;
}

/// Let the light command run to its end (it re-reads every 500 ms until the
/// panel shows the change, or its 3 s check fails it) so no timer outlives the
/// test.
Future<void> _drainConfirm(WidgetTester tester) async {
  for (var i = 0; i < 10; i++) {
    await tester.pump(const Duration(milliseconds: 500));
  }
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('no flat panel connected shows the empty state + Connect…',
      (tester) async {
    await _pump(tester, null);
    expect(find.text('No flat panel connected.'), findsOneWidget);
    expect(find.widgetWithText(TextButton, 'Connect…'), findsOneWidget);
  });

  testWidgets('offers Reconnect while disconnected', (tester) async {
    // The shared card surfaces Reconnect only in the disconnected state.
    await _pump(tester, null);
    expect(find.widgetWithText(TextButton, 'Reconnect'), findsOneWidget);
  });

  testWidgets('a disconnected (non-null) status keeps its card with Connect + Remove',
      (tester) async {
    // After a session disconnect the daemon keeps the device and reports
    // state=disconnected (a non-null status, not a 404). The card keeps the
    // device — name, Disconnected chip, a Connect icon (that device, no chooser)
    // and Remove — never a Disconnect button, and the chooser stays reachable.
    final api =
        await _pump(tester, _status(state: EquipmentConnectionState.disconnected));
    expect(find.text('FlatMaster'), findsOneWidget);
    expect(find.text('Not connected.'), findsOneWidget);
    expect(find.byTooltip('Connect'), findsOneWidget);
    expect(find.byTooltip('Remove this flat panel'), findsOneWidget);
    expect(find.widgetWithText(TextButton, 'Connect…'), findsOneWidget);
    expect(find.byIcon(Icons.link_off), findsNothing); // not the connected layout
    await tester.tap(find.byTooltip('Connect'));
    await tester.pumpAndSettle();
    expect(api.calls, contains('command:reconnect'));
  });

  testWidgets('Remove on a disconnected panel confirms, then forgets it',
      (tester) async {
    final api =
        await _pump(tester, _status(state: EquipmentConnectionState.disconnected));
    await tester.tap(find.byTooltip('Remove this flat panel'));
    await tester.pumpAndSettle();
    expect(find.text('Remove FlatMaster?'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, 'Remove'));
    await tester.pumpAndSettle();
    expect(api.calls, contains('forget'));
  });

  testWidgets('a connected panel with the light on shows its readout, no Reconnect',
      (tester) async {
    await _pump(tester,
        _status(lightOn: true, brightness: 128, runtimeState: 'light_on'));
    expect(find.text('FlatMaster'), findsOneWidget);
    expect(find.text('Connected'), findsOneWidget);
    expect(find.text('Light on · brightness 128'), findsOneWidget);
    // Reconnect is hidden while connected (Disconnect is offered instead).
    expect(find.widgetWithText(TextButton, 'Reconnect'), findsNothing);
  });

  testWidgets('a connected panel with the light off shows "Light off"',
      (tester) async {
    await _pump(tester, _status(lightOn: false));
    expect(find.text('Light off'), findsOneWidget);
  });

  testWidgets('a moving cover shows "Cover moving…"', (tester) async {
    await _pump(tester, _status(runtimeState: 'cover_moving'));
    expect(find.text('Cover moving…'), findsOneWidget);
  });

  testWidgets('connecting then settling to connected via the poll turns live',
      (tester) async {
    // The daemon's connect is 202 + background, so the first read shows
    // `connecting`. The generic engine polls while connecting; once the daemon
    // finishes, the card settles to Connected without the user re-opening.
    await _wideSurface(tester);
    final api =
        _FakeFlatApi(_status(state: EquipmentConnectionState.connecting));
    await tester.pumpWidget(ProviderScope(
      overrides: [
        serverLinkUpProvider.overrideWith((ref) => true),
        savedServerServiceProvider.overrideWithValue(
            _FakeSavedServerService(const [AraServer(hostname: 'h', port: 5555)])),
        flatPanelApiFactoryProvider.overrideWithValue((_) => api),
        deviceDriverProvider.overrideWith((ref, type) async => null),
        sequenceApiProvider.overrideWithValue(null), // no plan on the rig
      ],
      child: const MaterialApp(home: Scaffold(body: EquipmentFlatPanel())),
    ));
    await tester.pump(); // build
    await tester.pump(); // resolve the initial getStatus
    expect(find.text('Connecting'), findsOneWidget);

    api.status = _status(lightOn: true, brightness: 64, runtimeState: 'light_on');
    await tester.pump(const Duration(milliseconds: 1600)); // settle tick → refresh
    await tester.pump(); // resolve the refresh getStatus
    expect(find.text('Connected'), findsOneWidget);
    expect(find.text('Light on · brightness 64'), findsOneWidget);
  });

  testWidgets('disconnect targets the device', (tester) async {
    final api = await _pump(tester, _status());
    await tester.tap(find.byIcon(Icons.link_off));
    await tester.pumpAndSettle();
    expect(api.calls, contains('disconnect'));
  });

  testWidgets('Reconnect dispatches the reconnect command', (tester) async {
    final api = await _pump(tester, null);
    await tester.tap(find.widgetWithText(TextButton, 'Reconnect'));
    await tester.pumpAndSettle();
    expect(api.calls, contains('command:reconnect'));
  });

  testWidgets('Open / Close drive the cover through apply', (tester) async {
    final api = await _pump(tester, _status());
    await tester.tap(find.widgetWithText(OutlinedButton, 'Open'));
    await tester.pumpAndSettle();
    expect(api.calls, contains('command:apply'));
    expect(api.bodies.last, {'open_cover': true});
    api.status = _status(coverOpen: true, runtimeState: 'cover_open');
    await _drainConfirm(tester);

    await tester.tap(find.widgetWithText(OutlinedButton, 'Close'));
    await tester.pumpAndSettle();
    expect(api.bodies.last, {'open_cover': false});
  });

  testWidgets('a cover that never moves says so after 3 s', (tester) async {
    await _pump(tester, _status());
    await tester.tap(find.widgetWithText(OutlinedButton, 'Open'));
    await tester.pump();
    expect(find.text('Cover moving…'), findsOneWidget, reason: 'from the tap');
    await tester.pump(const Duration(seconds: 4));
    await tester.pump();
    expect(
      find.textContaining("The flat panel didn't make that change"),
      findsOneWidget,
    );
    expect(find.text('Cover closed'), findsOneWidget);
  });

  testWidgets('both cover buttons are disabled while the cover moves',
      (tester) async {
    await _pump(tester, _status(runtimeState: 'cover_moving'));
    for (final label in ['Open', 'Close']) {
      final button = tester.widget<OutlinedButton>(
          find.widgetWithText(OutlinedButton, label));
      expect(button.onPressed, isNull, reason: '$label must be dead mid-travel');
    }
  });

  testWidgets('the light switch turns the calibrator on', (tester) async {
    final api = await _pump(tester, _status(lightOn: false));
    await tester.tap(find.byKey(const Key('flat-light-switch')));
    await tester.pump();
    expect(api.bodies.last, {'light_on': true});
    // The switch moves under the finger — it does NOT wait for the device.
    expect(tester.widget<Switch>(
            find.byKey(const Key('flat-light-switch'))).value, isTrue);
    expect(find.text('Turning the light on…'), findsOneWidget);
    // What the device becomes once the daemon's background apply lands.
    api.status = _status(lightOn: true, brightness: 255, runtimeState: 'light_on');
    await _drainConfirm(tester);
    // …and the command's own re-read lands the real reading well inside the 15 s
    // liveness poll that used to be the only update.
    expect(find.text('Light on · brightness 255'), findsOneWidget);
  });

  testWidgets('the light switch turns the calibrator off again', (tester) async {
    // The switch reflects the DEVICE's state, not a local toggle: pumped with the
    // light already on, tapping it must command off.
    final api = await _pump(tester,
        _status(lightOn: true, brightness: 255, runtimeState: 'light_on'));
    api.status = _status(lightOn: false);
    await tester.tap(find.byKey(const Key('flat-light-switch')));
    await tester.pump();
    expect(api.bodies.last, {'light_on': false});
    await _drainConfirm(tester);
    expect(find.text('Light off'), findsOneWidget);
  });

  testWidgets('the brightness slider commits once, on release', (tester) async {
    final api = await _pump(tester,
        _status(lightOn: true, brightness: 0, runtimeState: 'light_on'));
    await tester.drag(find.byType(Slider), const Offset(200, 0));
    await tester.pump();
    await _drainConfirm(tester);
    // One apply for the whole drag (onChangeEnd), never one per frame.
    expect(api.calls.where((c) => c == 'command:apply').length, 1);
    final sent = api.bodies.last!['brightness'] as int;
    expect(sent, greaterThan(0));
    expect(sent, lessThanOrEqualTo(255));
  });

  testWidgets('dragging brightness up from off moves the switch with it',
      (tester) async {
    // Brightness alone implies the light state: the daemon maps any positive
    // level to CalibratorOn. The switch must not sit at "off" while the panel is
    // being lit by the slider next to it.
    final api = await _pump(tester, _status(lightOn: false, brightness: 0));
    await tester.drag(find.byType(Slider), const Offset(200, 0));
    await tester.pump();
    expect(tester.widget<Switch>(
            find.byKey(const Key('flat-light-switch'))).value, isTrue);
    expect(find.textContaining('Turning the light on'), findsOneWidget);
    api.status = _status(
        lightOn: true, brightness: api.bodies.last!['brightness'] as int,
        runtimeState: 'light_on');
    await _drainConfirm(tester);
  });

  testWidgets('the brightness slider is disabled until the max is known',
      (tester) async {
    await _pump(tester, _status(lightOn: true, maxBrightness: 0));
    expect(tester.widget<Slider>(find.byType(Slider)).onChanged, isNull);
    expect(find.textContaining('brightness range'), findsOneWidget);
  });

  testWidgets('a device with no cover hides the cover row', (tester) async {
    await _pump(tester, _status(hasCover: false));
    expect(find.widgetWithText(OutlinedButton, 'Open'), findsNothing);
    expect(find.text('Cover closed'), findsNothing);
    expect(find.byKey(const Key('flat-light-switch')), findsOneWidget); // light row stays
  });

  testWidgets('a device with no calibrator hides the light + brightness rows',
      (tester) async {
    await _pump(tester, _status(hasCalibrator: false));
    expect(find.byType(Slider), findsNothing);
    expect(find.byKey(const Key('flat-light-switch')), findsNothing);
    expect(find.text('Light off'), findsNothing);
    expect(find.widgetWithText(OutlinedButton, 'Open'), findsOneWidget);
  });

  testWidgets('a light command waits out a moving cover instead of giving up',
      (tester) async {
    // Panels refuse a calibrator change while the cover travels, so the daemon
    // holds the command until the cover settles. The pending state must survive
    // that wait — well past the 3 s check — rather than snapping back.
    final api = await _pump(tester, _status(runtimeState: 'cover_moving'));
    await tester.tap(find.byKey(const Key('flat-light-switch')));
    await tester.pump();
    expect(api.bodies.last, {'light_on': true});
    for (var i = 0; i < 30; i++) {
      await tester.pump(const Duration(milliseconds: 500)); // 15 s of travel
    }
    expect(find.textContaining('Waiting for the cover'), findsOneWidget);
    expect(tester.widget<Switch>(
            find.byKey(const Key('flat-light-switch'))).value, isTrue);

    // Cover settles, the daemon applies the held command, the panel confirms.
    api.status = _status(lightOn: true, brightness: 255, runtimeState: 'light_on');
    await _drainConfirm(tester);
    expect(find.text('Light on · brightness 255'), findsOneWidget);
  });

  testWidgets('a warming light reads as in-progress, not as a failure',
      (tester) async {
    // EL panels report NotReady while ramping to the commanded level. That is the
    // command still working, so the pending state must hold through it rather
    // than time out and snap the switch back.
    final api = await _pump(tester, _status(lightWarming: true));
    await tester.tap(find.byKey(const Key('flat-light-switch')));
    await tester.pump();
    for (var i = 0; i < 30; i++) {
      await tester.pump(const Duration(milliseconds: 500)); // 15 s of warm-up
    }
    expect(find.text('Light warming up…'), findsOneWidget);
    expect(tester.widget<Switch>(
            find.byKey(const Key('flat-light-switch'))).value, isTrue);

    api.status = _status(lightOn: true, brightness: 255, runtimeState: 'light_on');
    await _drainConfirm(tester);
    expect(find.text('Light on · brightness 255'), findsOneWidget);
  });

  testWidgets('a cover stuck moving forever stops polling and reports it',
      (tester) async {
    // A jammed cover (or a driver bug reporting Moving forever) must not leave the
    // panel polling the daemon every 500 ms for the rest of the session: after
    // the daemon's own 40 s the command ends, the ordinary liveness poll owns the
    // device again and the user is told the command never landed.
    await _pump(tester, _status(runtimeState: 'cover_moving'));
    await tester.tap(find.byKey(const Key('flat-light-switch')));
    await tester.pump();
    // 3 s, then 40 s. Asserted right at the end: a SnackBar auto-dismisses after
    // ~4 s, so over-pumping would hide the very message under test.
    for (var i = 0; i < 88; i++) {
      await tester.pump(const Duration(milliseconds: 500));
    }
    expect(find.textContaining("The flat panel didn't make that change"), findsOneWidget);
    // …and the switch is back to the device's truth, not stuck pending.
    expect(find.textContaining('Waiting for the cover'), findsNothing);
    expect(tester.widget<Switch>(
            find.byKey(const Key('flat-light-switch'))).value, isFalse);
  });

  testWidgets('a failing apply surfaces the error instead of failing silently',
      (tester) async {
    final api = await _pump(tester, _status());
    api.commandError = Exception('driver said no');
    await tester.tap(find.widgetWithText(OutlinedButton, 'Open'));
    await tester.pumpAndSettle();
    expect(find.textContaining("Couldn't change the flat panel"), findsOneWidget);
  });

  testWidgets('a command the rig refuses because no flat panel is connected says so in Brazilian Portuguese (#2366)',
      (tester) async {
    final api = await _pump(tester, _status(), locale: const Locale('pt', 'BR'));
    api.commandError = refusedAnswer('flat-panel-not-connected');
    await tester.tap(find.widgetWithText(OutlinedButton, 'Abrir'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Nenhum painel de flat está conectado. Conecte-o'), findsOneWidget);
  });

  testWidgets('the flat capture rows wait for the safety policies from the rig: Not loaded with Retry, and Retry loads them (ADR 0015)',
      (tester) async {
    final safety = FakeSafetySection(initial: null); // the rig does not answer the read
    await _pump(tester, null, safety: safety);
    final notLoaded = find.byType(SectionNotLoadedRows);
    expect(find.descendant(of: notLoaded, matching: find.textContaining('Not loaded')), findsOneWidget);
    expect(find.text('Frames per filter'), findsNothing, reason: 'no default shows');
    safety.initial = const TestSafetyPolicies(flatFramesPerFilter: 17);
    await tester.tap(find.descendant(of: notLoaded, matching: find.byKey(const Key('section-retry'))));
    await tester.pumpAndSettle();
    expect(notLoaded, findsNothing);
    expect(find.text('Frames per filter'), findsOneWidget, reason: 'Retry loads it');
    expect(find.text('17'), findsOneWidget, reason: "the rig's value");
    expect(safety.puts, isEmpty, reason: 'read only');
  });
}
