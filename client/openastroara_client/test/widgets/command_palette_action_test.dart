import 'package:dio/dio.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openastroara/l10n/app_localizations.dart';
import 'package:openastroara/l10n_delegates.dart';
import 'package:openastroara/models/server.dart';
import 'package:openastroara/services/saved_server_service.dart';
import 'package:openastroara/state/saved_server_state.dart';
import 'package:openastroara/widgets/command_palette.dart';
import 'package:openastroara/widgets/sky_atlas/session_plan_dialog.dart';
import 'package:openastroara/models/camera_status.dart';
import 'package:openastroara/models/discovered_device.dart';
import 'package:openastroara/models/switch_device.dart';
import 'package:openastroara/models/mount_status.dart';
import 'package:openastroara/services/equipment_device_api.dart';
import 'package:openastroara/services/tonight_sky_api.dart';
import 'package:openastroara/state/app_shell_state.dart';
import 'package:openastroara/state/ws/ws_providers.dart';
import 'package:openastroara/state/equipment/camera_state.dart';
import 'package:openastroara/state/equipment/mount_state.dart';
import 'package:openastroara/state/equipment/switch_state.dart';
import 'package:openastroara/state/settings/settings_nav.dart';
import 'package:openastroara/state/sky_atlas/sky_atlas_state.dart';
import 'package:openastroara/state/sky_atlas/tonight_sky_state.dart';
import 'package:openastroara/models/sequence/sequence_summary.dart';
import 'package:openastroara/services/sequence_api.dart';
import 'package:openastroara/state/sequencer/sequence_list_state.dart';

/// No saved servers — the backup modal renders its "connect a server" empty
/// state without touching FlutterSecureStorage (absent in widget tests).
class _FakeSavedServerService implements SavedServerService {
  @override
  Future<List<AraServer>> loadAll() async => const <AraServer>[];
  @override
  Future<void> saveAll(List<AraServer> servers) async {}
  @override
  Future<void> add(AraServer server) async {}
}

/// Records the lifecycle calls; everything else is off-limits for the palette.
class _FakeLifecycleClient implements SequenceClient {
  final List<String> calls = [];
  @override
  Future<String> start(String id) async { calls.add('start $id'); return 'op'; }
  @override
  Future<String> pause(String id) async { calls.add('pause $id'); return 'op'; }
  @override
  Future<String> resume(String id, {bool recenter = true, bool refocus = false}) async {
    calls.add('resume $id recenter=$recenter refocus=$refocus');
    return 'op';
  }
  @override
  Future<SequenceRunStateInfo?> getRunState(String id) async => null;
  @override
  void close() {}
  @override
  Future<SequenceDetail> getSequenceDetail(String id) async =>
      SequenceDetail(id: id, name: id, body: const {
        r'$type': 'X.SequentialContainer',
        'Items': <Object?>[],
      });
  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError('${invocation.memberName}');
}

class _SeededRunState extends SequenceRunStateNotifier {
  _SeededRunState(this.seed);
  final SequenceRunState? seed;
  @override
  Future<SequenceRunStateInfo?> build() async => SequenceRunStateInfo(sequenceId: 'seq-1', state: seed);
}

/// Opens the palette over a rig with `seq-1` selected and the run in [state].
Future<(ProviderContainer, _FakeLifecycleClient)> _pumpRunPalette(WidgetTester tester, SequenceRunState? state,
    {String? selected = 'seq-1', bool runTabAlive = true}) async {
  final client = _FakeLifecycleClient();
  final container = ProviderContainer(overrides: [
    savedServerServiceProvider.overrideWithValue(_FakeSavedServerService()),
    sequenceApiProvider.overrideWithValue(client),
    sequenceRunStateProvider.overrideWith(() => _SeededRunState(state)),
  ]);
  addTearDown(container.dispose);
  if (selected != null) container.read(selectedSequenceIdProvider.notifier).select(selected);
  // Keep the autoDispose run state alive, as the Run tab's watch does — or
  // not, for the case where that tab was never built.
  if (runTabAlive) {
    container.listen(sequenceRunStateProvider, (_, _) {});
    await container.read(sequenceRunStateProvider.future);
  }
  await tester.pumpWidget(UncontrolledProviderScope(
    container: container,
    child: MaterialApp(
      home: Scaffold(
        body: Builder(
          builder: (context) => Center(
            child: ElevatedButton(onPressed: () => showCommandPalette(context), child: const Text('open')),
          ),
        ),
      ),
    ),
  ));
  await tester.tap(find.text('open'));
  await tester.pumpAndSettle();
  return (container, client);
}

Future<void> _pick(WidgetTester tester, String query, String label) async {
  await tester.enterText(find.byType(TextField), query);
  await tester.pump();
  await tester.tap(find.text(label));
  await tester.pumpAndSettle();
}

class _FakeMountApi implements EquipmentDeviceClient<MountStatus> {
  final List<String> commands = [];
  @override
  Future<void> forget() async {}
  @override
  Future<MountStatus?> getStatus() async => null;
  @override
  Future<void> connect(DiscoveredDevice device) async {}
  @override
  Future<void> disconnect() async {}
  @override
  Future<void> command(String subpath, [Map<String, dynamic>? body]) async {
    if (commandError case final error?) throw error;
    commands.add(body == null ? subpath : '$subpath $body');
  }
  /// What the rig, or the link to it, answers to a command instead of taking it.
  Object? commandError;
  @override
  void close() {}
}

class _FakeCameraApi implements EquipmentDeviceClient<CameraStatus> {
  final List<String> commands = [];
  @override
  Future<void> forget() async {}
  @override
  Future<CameraStatus?> getStatus() async => null;
  @override
  Future<void> connect(DiscoveredDevice device) async {}
  @override
  Future<void> disconnect() async {}
  @override
  Future<void> command(String subpath, [Map<String, dynamic>? body]) async => commands.add('$subpath $body');
  @override
  void close() {}
}

class _NoSwitches extends SwitchListNotifier {
  @override
  Future<List<SwitchDevice>> build() async => const [];
}

/// A palette over a rig with fake mount and camera clients ([connected] false
/// = no active server, so every notifier action returns false).
Future<(ProviderContainer, _FakeMountApi, _FakeCameraApi)> _pumpEquipmentPalette(WidgetTester tester,
    {bool connected = true, Object? mountError, Locale? locale}) async {
  final mountApi = _FakeMountApi()..commandError = mountError;
  final cameraApi = _FakeCameraApi();
  final container = await _pumpPalette(tester, [
    if (connected) activeServerProvider.overrideWithValue(const AraServer(hostname: 'rig', port: 1)),
    mountApiFactoryProvider.overrideWithValue((_) => mountApi),
    sequenceApiProvider.overrideWithValue(null), // no plan on the rig
    cameraStatusApiFactoryProvider.overrideWithValue((_) => cameraApi),
    switchListProvider.overrideWith(_NoSwitches.new),
    wsEventsProvider.overrideWith((ref) => const Stream.empty()),
  ], locale: locale);
  return (container, mountApi, cameraApi);
}

/// The rig's 409 to a mount command, raw as the mount's API file passes it on.
DioException _refused(Map<String, Object?> body) {
  final request = RequestOptions(path: '/api/v1/equipment/telescope/park');
  return DioException(
    requestOptions: request,
    type: DioExceptionType.badResponse,
    response: Response(requestOptions: request, statusCode: 409, data: body),
  );
}

class _FakeSeqClient implements SequenceClient {
  final List<String> created = [];
  @override
  Future<String> instantiateTemplate(String templateName, String newName) async {
    created.add('$templateName → $newName');
    return 'seq-new';
  }
  @override
  Future<List<SequenceTemplate>> listTemplates() async =>
      const [SequenceTemplate(name: 'Deep Sky LRGB', category: 'Imaging', description: null, isBuiltIn: true)];
  @override
  void close() {}
  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError('${invocation.memberName}');
}

final _m31 = TonightSkyObject(
  id: 'M31', name: 'Andromeda Galaxy', type: 'galaxy', magnitude: 3.4, raDeg: 10.68, decDeg: 41.27,
  altitudeDeg: 55, maxAltitudeDeg: 60, windowStartUtc: DateTime.utc(2026, 10, 13, 20), windowEndUtc: DateTime.utc(2026, 10, 14, 4),
  score: 90, hoursFreeScore: 60,
);

Future<ProviderContainer> _pumpPalette(WidgetTester tester, List<Object> extra, {Locale? locale}) async {
  final container = ProviderContainer(overrides: [
    savedServerServiceProvider.overrideWithValue(_FakeSavedServerService()),
    ...extra,
  ].cast());
  addTearDown(container.dispose);
  await tester.pumpWidget(UncontrolledProviderScope(
    container: container,
    child: MaterialApp(
      locale: locale,
      localizationsDelegates: appLocalizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Scaffold(
        body: Builder(
          builder: (context) => Center(
            child: ElevatedButton(onPressed: () => showCommandPalette(context), child: const Text('open')),
          ),
        ),
      ),
    ),
  ));
  await tester.tap(find.text('open'));
  await tester.pumpAndSettle();
  return container;
}

void main() {
  testWidgets(
      '§61.10 activating an action hit closes the palette and runs its launcher',
      (tester) async {
    // #829 r1 note — the dispatch's context timing is the fragile part: the
    // launcher must run on the ROOT navigator grabbed BEFORE the palette pops
    // (the palette's own context dies with the pop). One action proves the
    // mechanism; the per-action launchers are a 1:1 mirror of app_shell's
    // top-bar buttons.
    await tester.pumpWidget(ProviderScope(
      overrides: [
        savedServerServiceProvider.overrideWithValue(_FakeSavedServerService()),
      ],
      child: MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => Center(
              child: ElevatedButton(
                onPressed: () => showCommandPalette(context),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    // A label-prefix query ranks the action first (500 > any keyword tier), so
    // the row is guaranteed to be built inside the palette's lazy ListView.
    await tester.enterText(find.byType(TextField), 'back up');
    await tester.pump();
    expect(find.text('Back up & restore…'), findsOneWidget,
        reason: 'the backup action is the top hit for its label prefix');

    await tester.tap(find.text('Back up & restore…'));
    await tester.pumpAndSettle();

    // The Backup & Restore dialog is open on the root navigator…
    expect(find.text('Backup & Restore'), findsOneWidget);
    // …and the palette itself popped (its search field is gone).
    expect(find.byType(TextField), findsNothing);
  });

  testWidgets('the search field owns focus on open (type-to-search)',
      (tester) async {
    await tester.pumpWidget(ProviderScope(
      overrides: [
        savedServerServiceProvider.overrideWithValue(_FakeSavedServerService()),
      ],
      child: MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => Center(
              child: ElevatedButton(
                onPressed: () => showCommandPalette(context),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    // Typing with NO click must land in the search box — a competing
    // autofocus wrapper used to swallow focus until a manual click.
    // testTextInput.enterText types into the ATTACHED input client, which
    // only exists when an EditableText actually holds focus.
    tester.testTextInput.enterText('dither');
    await tester.pump();
    expect(find.widgetWithText(TextField, 'dither'), findsOneWidget);
  });

  testWidgets('#1154 "Plan tonight…" opens the session planner on the root navigator', (tester) async {
    await tester.pumpWidget(ProviderScope(
      overrides: [
        savedServerServiceProvider.overrideWithValue(_FakeSavedServerService()),
      ],
      child: MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => Center(
              child: ElevatedButton(
                onPressed: () => showCommandPalette(context),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'plan tonight');
    await tester.pump();
    await tester.tap(find.text('Plan tonight…'));
    await tester.pumpAndSettle();
    expect(find.byType(SessionPlanDialog), findsOneWidget);
    expect(find.text('Plan tonight…'), findsNothing, reason: 'the palette popped');
  });

  group('#1154 run actions dispatch through the Run tab helpers', () {
    testWidgets('Run on an idle, unaligned rig asks first, then "Run anyway" starts it after the palette is gone',
        (tester) async {
      final (_, client) = await _pumpRunPalette(tester, SequenceRunState.idle);
      await _pick(tester, 'run or resume', 'Run or resume the sequence (⌘R)');
      expect(find.text('Not polar aligned — run anyway?'), findsOneWidget);
      expect(find.byType(TextField), findsNothing, reason: 'the palette popped before the dialog');
      await tester.tap(find.text('Run anyway'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Start run'));
      await tester.pumpAndSettle();
      expect(client.calls, ['start seq-1']);
    });

    testWidgets('Run while running only says so', (tester) async {
      final (_, client) = await _pumpRunPalette(tester, SequenceRunState.running);
      await _pick(tester, 'run or resume', 'Run or resume the sequence (⌘R)');
      expect(find.textContaining('already running'), findsOneWidget);
      expect(client.calls, isEmpty);
    });

    testWidgets('Run while paused offers the resume choice and resumes with it', (tester) async {
      final (_, client) = await _pumpRunPalette(tester, SequenceRunState.paused);
      await _pick(tester, 'run or resume', 'Run or resume the sequence (⌘R)');
      await tester.tap(find.text('Just resume'));
      await tester.pumpAndSettle();
      expect(client.calls, ['resume seq-1 recenter=false refocus=false']);
    });

    testWidgets('a paused run is still seen when the Run tab was never built (run state not yet loaded)',
        (tester) async {
      final (_, client) = await _pumpRunPalette(tester, SequenceRunState.paused, runTabAlive: false);
      await _pick(tester, 'pause', 'Pause or resume the sequence (Space)');
      expect(find.text('Resume imaging?'), findsOneWidget, reason: 'the palette waited for the run state');
      await tester.tap(find.text('Just resume'));
      await tester.pumpAndSettle();
      expect(client.calls, ['resume seq-1 recenter=false refocus=false']);
    });

    for (final (state, query, label) in const [
      (SequenceRunState.starting, 'run or resume', 'Run or resume the sequence (⌘R)'),
      (SequenceRunState.aborting, 'run or resume', 'Run or resume the sequence (⌘R)'),
      (SequenceRunState.starting, 'pause', 'Pause or resume the sequence (Space)'),
      (SequenceRunState.aborting, 'pause', 'Pause or resume the sequence (Space)'),
    ]) {
      testWidgets('while ${state.name}, "$label" says to wait (neither key would act)', (tester) async {
        final (_, client) = await _pumpRunPalette(tester, state);
        await _pick(tester, query, label);
        expect(find.textContaining('wait for it to settle'), findsOneWidget);
        expect(find.textContaining('already running'), findsNothing);
        expect(find.textContaining('No sequence is running'), findsNothing);
        expect(client.calls, isEmpty);
      });
    }

    testWidgets('Pause while running pauses', (tester) async {
      final (_, client) = await _pumpRunPalette(tester, SequenceRunState.running);
      await _pick(tester, 'pause', 'Pause or resume the sequence (Space)');
      expect(client.calls, ['pause seq-1']);
    });

    testWidgets('Pause while idle says nothing is running', (tester) async {
      final (_, client) = await _pumpRunPalette(tester, SequenceRunState.idle);
      await _pick(tester, 'pause', 'Pause or resume the sequence (Space)');
      expect(find.textContaining('No sequence is running'), findsOneWidget);
      expect(client.calls, isEmpty);
    });

    testWidgets('with nothing selected the palette explains instead of silently doing nothing', (tester) async {
      final (_, client) = await _pumpRunPalette(tester, null, selected: null);
      await _pick(tester, 'run or resume', 'Run or resume the sequence (⌘R)');
      expect(find.text('Select a saved sequence on a connected rig first.'), findsOneWidget);
      expect(client.calls, isEmpty);
    });
  });
  group('#1170 equipment actions go through the chips\' notifiers', () {
    const cases = <(String query, String label, String mountCommand)>[
      ('park the mount', 'Park the mount', 'park'),
      ('unpark', 'Unpark the mount', 'unpark'),
      ('home position', "Find the mount's home position", 'home'),
      ('start tracking', 'Start tracking', 'tracking {enabled: true}'),
      ('stop tracking', 'Stop tracking', 'tracking {enabled: false}'),
    ];
    for (final (query, label, command) in cases) {
      testWidgets('"$label" sends $command', (tester) async {
        final (_, mountApi, cameraApi) = await _pumpEquipmentPalette(tester);
        await _pick(tester, query, label);
        expect(mountApi.commands, [command]);
        expect(cameraApi.commands, isEmpty);
      });
    }

    testWidgets('"Switch the camera cooler off" sends cooler enabled=false', (tester) async {
      final (_, mountApi, cameraApi) = await _pumpEquipmentPalette(tester);
      await _pick(tester, 'cooler off', 'Switch the camera cooler off');
      expect(cameraApi.commands, ['cooler {enabled: false, target_temperature_c: null}']);
      expect(mountApi.commands, isEmpty);
    });

    testWidgets('with no rig connected the notifier does nothing and the palette says so', (tester) async {
      final (_, mountApi, _) = await _pumpEquipmentPalette(tester, connected: false);
      await _pick(tester, 'park the mount', 'Park the mount');
      expect(mountApi.commands, isEmpty);
      expect(find.textContaining("Couldn't park the mount — the device is not connected"), findsOneWidget);
    });

    testWidgets('a failing command says what failed and why, never the raw error text', (tester) async {
      final (_, mountApi, _) = await _pumpEquipmentPalette(tester,
          mountError: DioException.connectionError(requestOptions: RequestOptions(), reason: 'RAW TEXT'));
      await _pick(tester, 'park the mount', 'Park the mount');
      expect(mountApi.commands, isEmpty);
      expect(find.textContaining("Couldn't park the mount — your rig didn't answer."), findsOneWidget);
      expect(find.textContaining('RAW TEXT'), findsNothing);
      expect(find.textContaining('DioException'), findsNothing);
    });

    testWidgets("a refused Park says why with the words of the app, in the app's language", (tester) async {
      const locale = Locale('pt', 'BR');
      await _pumpEquipmentPalette(tester,
          mountError: _refused({
            'title': 'Polar Align is moving the mount',
            'reason': 'polar-align-moving-mount',
            'detail': 'THE DAEMON SENTENCE',
          }),
          locale: locale);
      await _pick(tester, 'park the mount', 'Park the mount');
      expect(find.text(lookupAppLocalizations(locale).refusalPolarAlignMovingMount), findsOneWidget);
    });

    testWidgets('Park refused for an unverified position, and the question cancelled, says why', (tester) async {
      final l = lookupAppLocalizations(const Locale('en'));
      final (_, mountApi, _) = await _pumpEquipmentPalette(tester,
          mountError: _refused({
            'title': "The mount's position is unverified",
            'reason': 'mount-position-unverified',
            'position_unverified_reason': 'at_home_on_connect',
            'home_is_sensor_search': false,
            'detail': 'THE DAEMON SENTENCE',
          }));
      await _pick(tester, 'park the mount', 'Park the mount');
      await tester.tap(find.text(l.homeAskCancel));
      await tester.pumpAndSettle();
      expect(mountApi.commands, isEmpty);
      expect(find.text(l.refusalMountPositionUnverified), findsOneWidget);
    });
  });

  group('Enter runs the row that has the focus (#2465)', () {
    const tab = LogicalKeyboardKey.tab;
    const down = LogicalKeyboardKey.arrowDown;

    /// Searches for [query], sends [path] and then Enter: what the mount got.
    Future<List<String>> enter(WidgetTester tester, String query, List<LogicalKeyboardKey> path) async {
      final (_, mountApi, _) = await _pumpEquipmentPalette(tester);
      await tester.enterText(find.byType(TextField), query);
      await tester.pump();
      for (final key in path) {
        await tester.sendKeyEvent(key);
        await tester.pumpAndSettle();
      }
      // One row is marked: with an arrow the keyboard is in the search field.
      expect(
        tester.widget<EditableText>(find.byType(EditableText)).focusNode.hasPrimaryFocus,
        path.last != tab,
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(find.byType(TextField), findsNothing, reason: 'the search window closed');
      return mountApi.commands;
    }

    // "the mount" finds a help page, Unpark and Home, in this order.
    for (final (how, path) in [
      ('Tab', [tab, tab, tab]),
      ('the arrows', [down, down]),
      ('Tab and then an arrow', [tab, tab, down]),
    ]) {
      testWidgets('the third row, reached with $how', (tester) async {
        expect(await enter(tester, 'the mount', path), ['home']);
      });
    }

    testWidgets('and never the first row, Park, from a setting under it', (tester) async {
      expect(await enter(tester, 'park', [tab, tab]), isEmpty);
    });
  });

  testWidgets('#1170 a daemon template is a "New sequence from template" entry that creates and selects the run', (tester) async {
    final seq = _FakeSeqClient();
    final container = await _pumpPalette(tester, [sequenceApiProvider.overrideWithValue(seq)]);
    await tester.pumpAndSettle(); // the templates future resolves and the index rebuilds
    await tester.enterText(find.byType(TextField), 'lrgb');
    await tester.pump();
    expect(find.text('New sequence from template: Deep Sky LRGB'), findsOneWidget);
    await tester.tap(find.text('New sequence from template: Deep Sky LRGB'));
    await tester.pumpAndSettle();
    expect(seq.created, hasLength(1));
    expect(seq.created.single, startsWith('Deep Sky LRGB → Deep Sky LRGB 20'));
    expect(container.read(selectedSequenceIdProvider), 'seq-new');
    expect(container.read(selectedTabIndexProvider), kRunTabIndex);
  });

  testWidgets('#1170 a Tonight\'s Sky row is a "Go to" entry that centres the planetarium', (tester) async {
    final container = await _pumpPalette(tester, [tonightsBestProvider.overrideWith((ref) async => [_m31])]);
    // The Planning tab keeps the selection alive by watching it; stand in for it.
    container.listen(selectedTonightObjectProvider, (_, _) {});
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'andromeda');
    await tester.pump();
    await tester.tap(find.text('Go to Andromeda Galaxy'));
    await tester.pumpAndSettle();
    final cmd = container.read(planetariumCommandProvider);
    expect(cmd?['type'], 'goto');
    expect(cmd?['ra'], 10.68);
    expect(cmd?['name'], 'Andromeda Galaxy');
    expect(container.read(selectedTonightObjectProvider), 'M31');
    expect(container.read(selectedTabIndexProvider), kPlanningTabIndex);
  });
}
