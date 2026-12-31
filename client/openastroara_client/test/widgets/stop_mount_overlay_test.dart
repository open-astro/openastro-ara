import 'dart:async';

import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:dio/dio.dart' show DioException, RequestOptions, Response;
import 'package:flutter_test/flutter_test.dart';
import 'package:openastroara/l10n/app_localizations.dart';
import 'package:openastroara/l10n_delegates.dart';
import 'package:openastroara/models/discovered_device.dart';
import 'package:openastroara/models/equipment_device_status.dart';
import 'package:openastroara/models/mount_status.dart';
import 'package:openastroara/models/server.dart';
import 'package:openastroara/models/ws_event.dart';
import 'package:openastroara/models/ws_event_types.dart';
import 'package:openastroara/services/equipment_device_api.dart';
import 'package:openastroara/services/saved_server_service.dart';
import 'package:openastroara/services/sequence_api.dart';
import 'package:openastroara/services/plate_solve_api.dart';
import 'package:openastroara/services/refusal.dart';
import 'package:openastroara/models/verify_position_result.dart';
import 'package:openastroara/models/plate_solve_result.dart';
import 'package:openastroara/state/plate_solve/plate_solve_api_state.dart';
import 'package:openastroara/state/equipment/mount_state.dart';
import 'package:openastroara/state/saved_server_state.dart';
import 'package:openastroara/state/simple_messages_state.dart';
import 'package:openastroara/state/simple_mode_state.dart';
import 'package:openastroara/state/sequencer/sequence_list_state.dart';
import 'package:openastroara/state/ws/ws_providers.dart';
import 'package:openastroara/theme/ara_colors.dart';
import 'package:openastroara/widgets/stop_mount_overlay.dart';
import 'package:openastroara/models/sequence/sequence_summary.dart';
import 'package:openastroara/models/sequence/nina_dom.dart';
import 'package:openastroara/state/sequencer/sequence_editor_state.dart';

class _FakeSavedServerService implements SavedServerService {
  @override
  Future<List<AraServer>> loadAll() async =>
      const [AraServer(hostname: 'h', port: 5555)];
  @override
  Future<void> saveAll(List<AraServer> s) async {}
  @override
  Future<void> add(AraServer server) async {}
}

class _FakeMountApi implements EquipmentDeviceClient<MountStatus> {
  @override
  Future<void> forget() async {}
  final List<String> commands = [];
  bool failCommands = false;
  MountStatus? status;

  /// When set, the NEXT command awaits this before returning (then the gate
  /// auto-clears) — lets a test hold e.g. a park in flight.
  Future<void>? commandGate;

  @override
  Future<MountStatus?> getStatus() async => status;
  @override
  Future<void> connect(DiscoveredDevice device) async {}
  @override
  Future<void> disconnect() async {}
  @override
  Future<void> command(String subpath, [Map<String, dynamic>? body]) async {
    if (failCommands) throw Exception('unreachable');
    final gate = commandGate;
    commandGate = null;
    if (gate != null) await gate;
    commands.add(subpath);
  }

  @override
  void close() {}
}

class _FakeSolveApi extends PlateSolveApi {
  _FakeSolveApi() : super(const AraServer(hostname: 'h', port: 5555));
  int calls = 0;
  Object? error;

  /// When set, the photo takes until this completes.
  Future<void>? gate;
  VerifyPositionResult answer = const VerifyPositionResult(
    success: true, solvedRaHours: 9.93, solvedDecDegrees: 69.07,
    mountRaHours: 9.93, mountDecDegrees: 69.57, intendedRaHours: 9.93, intendedDecDegrees: 69.07,
    solvedToMountArcmin: 30.0, solvedToIntendedArcmin: 0.4, exposureSeconds: 2);
  @override
  Future<VerifyPositionResult> verifyPosition({double? exposureSeconds}) async {
    calls++;
    if (gate case final g?) await g;
    if (error case final e?) throw e;
    return answer;
  }
  @override
  Future<PlateSolveResult> solve(String id) => throw UnimplementedError();
}

class _FakeSeqClient implements SequenceClient {
  /// The run that refuses its stop.
  String? refuseStopOf;
  @override
  Future<SequenceDetail> addRunItem(String id,
          {required List<int> parentPath,
          int? index,
          required Map<String, dynamic> item}) =>
      throw UnimplementedError();
  @override
  Future<SequenceDetail> removeRunItem(String id, List<int> path) =>
      throw UnimplementedError();
  @override
  Future<SequenceDetail> moveRunItem(String id, List<int> path, int newIndex) =>
      throw UnimplementedError();

  final List<String> lifecycle = [];

  /// A daemon from before the skip-target route.
  bool oldRig = false;

  @override
  Future<String> resume(String id,
          {bool recenter = true, bool refocus = false}) async {
    lifecycle.add('resume:$id');
    return 'op';
  }

  /// #2168 — the editor's unsaved settings; a set reason refuses them (422).
  String? refuseFields;

  @override
  Future<SequenceDetail> setRunFields(String id, List<FieldChange> changes,
      {String? baseModifiedUtc}) async {
    if (refuseFields case final why?) {
      throw DioException(
        requestOptions: RequestOptions(path: '/run/fields'),
        response: Response(
          requestOptions: RequestOptions(path: '/run/fields'),
          statusCode: 422,
          data: {'error': why},
        ),
      );
    }
    lifecycle.add('fields:$id');
    return SequenceDetail(
        id: id, body: applyFieldChanges(_pausedPlan().body, changes));
  }

  @override
  Future<String> skipTarget(String id) async {
    if (oldRig) throw const SkipTargetUnsupported();
    lifecycle.add('skip:$id');
    return 'op';
  }
  @override
  Future<Map<String, List<int>>?> getPlanFrames(String id) async => null;
  @override
  Future<String> skipCurrent(String id) => throw UnimplementedError();

  @override
  Future<String> stop(String id) async {
    lifecycle.add('stop:$id');
    if (id == refuseStopOf) throw StateError('It said no.');
    return 'op';
  }

  @override
  void close() {}

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('${invocation.memberName}');
}

/// #2168 — the paused run's plan, as the Sequencer editor holds it.
SequenceDetail _pausedPlan() => SequenceDetail(id: 'run-7', body: {
      r'$type': 'X.SequentialContainer',
      'Items': {
        r'$type': itemsWrapperType,
        r'$values': [
          {r'$type': 'X.TakeExposure', 'ExposureTime': 60.0},
        ],
      },
    });

class _PausedRun extends SequenceRunStateNotifier {
  @override
  Future<SequenceRunStateInfo?> build() async => const SequenceRunStateInfo(
      sequenceId: 'run-7', runId: 'r-1', state: SequenceRunState.paused);
}

WsEvent _event(String type, [Map<String, dynamic> payload = const {}]) =>
    WsEvent(type: type, ts: DateTime.utc(2026, 7, 11), seq: 1, payload: payload);

/// #1111 — a child that reports how often it was (re)mounted.
class _Probe extends StatefulWidget {
  const _Probe();
  static int initCount = 0;
  @override
  State<_Probe> createState() => _ProbeState();
}

class _ProbeState extends State<_Probe> {
  @override
  void initState() {
    super.initState();
    _Probe.initCount++;
  }

  @override
  Widget build(BuildContext context) => const Text('probe');
}

class _LinkUpNotifier extends Notifier<bool> {
  @override
  bool build() => true;
  void set(bool value) => state = value;
}

final _linkUp = NotifierProvider<_LinkUpNotifier, bool>(_LinkUpNotifier.new);

void main() {
  late StreamController<WsEvent> ws;
  late _FakeMountApi mountApi;
  late _FakeSeqClient seqApi;
  late _FakeSolveApi solveApi;
  late ProviderContainer container;

  Future<void> pump(WidgetTester tester, {Widget child = const Text('tab content'), bool quiet = false, Locale? locale, List<Override> extra = const []}) async {
    ws = StreamController<WsEvent>.broadcast();
    addTearDown(ws.close);
    mountApi = _FakeMountApi();
    seqApi = _FakeSeqClient();
    solveApi = _FakeSolveApi();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          savedServerServiceProvider
              .overrideWithValue(_FakeSavedServerService()),
          wsEventsProvider.overrideWith((ref) => ws.stream),
          serverLinkUpProvider.overrideWith((ref) => ref.watch(_linkUp)),
          mountApiFactoryProvider.overrideWithValue((_) => mountApi),
          sequenceApiFactoryProvider.overrideWithValue((_) => seqApi),
          plateSolveApiFactoryProvider.overrideWithValue((_) => solveApi),
          ...extra,
        ],
        child: MaterialApp(
          locale: locale,
          localizationsDelegates: appLocalizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: StopMountListener(quiet: quiet, child: child),
          ),
        ),
      ),
    );
    // Resolve the saved-servers chain so the device/sequence APIs bind —
    // nothing in this minimal tree watches it before the first action.
    container = ProviderScope.containerOf(
      tester.element(find.byType(StopMountListener)),
    );
    container.read(_linkUp.notifier).set(true);
    await container.read(savedServersProvider.future);
    await tester.pumpAndSettle();
  }

  Future<void> fire(WidgetTester tester, WsEvent event) async {
    ws.add(event);
    await tester.pumpAndSettle();
  }

  testWidgets('the button surfaces on slew_started and hides on complete', (
    tester,
  ) async {
    await pump(tester);
    expect(find.byKey(const ValueKey('stop_mount_button')), findsNothing);

    await fire(
      tester,
      _event(WsEventTypes.telescopeSlewStarted, {
        'target_ra_hours': 9.92,
        'target_dec_degrees': 69.1,
      }),
    );
    expect(find.byKey(const ValueKey('stop_mount_button')), findsOneWidget);
    expect(find.textContaining('RA 9.92h'), findsOneWidget);

    await fire(tester, _event(WsEventTypes.telescopeSlewComplete));
    expect(
      find.byKey(const ValueKey('stop_mount_button')),
      findsNothing,
      reason: 'the button only exists while a slew is in progress (§57.2)',
    );
  });

  // The Stop button of a moving mount goes by the event's name, never by what
  // is in it.
  for (final (what, started, aborted) in [
    ('without its fields', <String, dynamic>{}, <String, dynamic>{}),
    (
      'with fields of a wrong type',
      {'target_ra_hours': '9.92', 'target_dec_degrees': 69.1},
      {'halted_ra_hours': 9.57, 'halted_dec_degrees': true, 'reason': 3},
    ),
  ]) {
    for (final quiet in [false, true]) {
      testWidgets('quiet $quiet: a slew event $what still opens and ends the panic stop', (tester) async {
        final button = find.byKey(const ValueKey('stop_mount_button'));
        await pump(tester, quiet: quiet, child: const Focus(autofocus: true, child: Text('tab content')));
        Future<int> stops() async {
          mountApi.commands.clear();
          await tester.sendKeyEvent(LogicalKeyboardKey.space);
          await tester.pumpAndSettle();
          return mountApi.commands.where((c) => c == 'abort').length;
        }

        for (final (over, payload) in [
          (WsEventTypes.telescopeSlewComplete, {...started, 'duration_seconds': 'long'}),
          (WsEventTypes.telescopeSlewAborted, aborted),
        ]) {
          await fire(tester, _event(WsEventTypes.telescopeSlewStarted, started));
          expect(button, quiet ? findsNothing : findsOneWidget);
          expect(await stops(), 1, reason: 'Space stops a mount that moves');
          await fire(tester, _event(over, payload));
          expect(button, findsNothing);
          expect(find.text('Mount stopped at user request'),
              over == WsEventTypes.telescopeSlewAborted && !quiet ? findsOneWidget : findsNothing);
          expect(await stops(), 0, reason: '$over: nothing turns any more');
        }
        if (!quiet) expect(find.text('Current position: unknown'), findsOneWidget);
      });
    }
  }

  for (final quiet in [false, true]) {
    testWidgets('quiet $quiet: a space typed in a text field stays there while the mount slews', (tester) async {
      await pump(tester, quiet: quiet, child: const TextField(autofocus: true));
      await fire(tester, _event(WsEventTypes.telescopeSlewStarted));
      final taken = await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await tester.pumpAndSettle();
      expect(mountApi.commands, isEmpty);
      expect(taken, isFalse, reason: 'the key goes on to the field, which types it');

    });

    testWidgets('quiet $quiet: Space stops the slew after a text field was left, but not under a dialog', (tester) async {
      await pump(tester, quiet: quiet, child: const TextField(autofocus: true));
      // Once for the click beside the field, once more for a Save button.
      for (var left = 1; left <= 2; left++) {
        mountApi.commands.clear();
        FocusManager.instance.primaryFocus!.unfocus();
        await tester.pump();
        await tester.sendKeyEvent(LogicalKeyboardKey.space);
        await tester.pumpAndSettle();
        expect(mountApi.commands, isEmpty, reason: 'nothing moves');
        await fire(tester, _event(WsEventTypes.telescopeSlewStarted));
        await tester.sendKeyEvent(LogicalKeyboardKey.space);
        await tester.pumpAndSettle();
        expect(mountApi.commands, ['abort'], reason: 'left $left times');
        await fire(tester, _event(WsEventTypes.telescopeSlewComplete));
      }

      mountApi.commands.clear();
      await fire(tester, _event(WsEventTypes.telescopeSlewStarted));
      showDialog<void>(
        context: tester.element(find.byType(StopMountListener)),
        builder: (_) => const AlertDialog(title: Text('a question')),
      ).ignore();
      await tester.pumpAndSettle();
      for (var left = 0; left <= 2; left++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.space);
        await tester.pumpAndSettle();
        expect(mountApi.commands, isEmpty, reason: 'left $left times');
        FocusManager.instance.primaryFocus!.unfocus();
        await tester.pump();
      }
    });

    testWidgets('quiet $quiet: Space stops the slew from a focused button, and from a field that takes no text', (tester) async {
      var pressed = 0;
      final button = FocusNode();
      final field = FocusNode();
      addTearDown(button.dispose);
      addTearDown(field.dispose);
      await pump(
        tester,
        quiet: quiet,
        child: Column(
          children: [
            TextButton(focusNode: button, onPressed: () => pressed++, child: const Text('a button')),
            TextField(focusNode: field, readOnly: true),
          ],
        ),
      );
      for (final focus in [button, field]) {
        mountApi.commands.clear();
        await fire(tester, _event(WsEventTypes.telescopeSlewStarted));
        focus.requestFocus();
        await tester.pump();
        expect(focus.hasPrimaryFocus, isTrue);
        await tester.sendKeyEvent(LogicalKeyboardKey.space);
        await tester.pumpAndSettle();
        expect(mountApi.commands, ['abort']);
        await fire(tester, _event(WsEventTypes.telescopeSlewComplete));
      }
      expect(pressed, 0);
    });
  }

  testWidgets('tapping the button issues the panic stop', (tester) async {
    await pump(tester);
    await fire(tester, _event(WsEventTypes.telescopeSlewStarted));

    await tester.tap(find.byKey(const ValueKey('stop_mount_button')));
    await tester.pumpAndSettle();

    expect(mountApi.commands, contains('abort'));
    expect(
      find.byKey(const ValueKey('stop_mount_button')),
      findsOneWidget,
      reason: 'the overlay stays until the daemon confirms via slew_aborted',
    );
  });

  testWidgets('slew_aborted closes the overlay and opens the modal', (
    tester,
  ) async {
    await pump(tester);
    await fire(tester, _event(WsEventTypes.telescopeSlewStarted));

    await fire(
      tester,
      _event(WsEventTypes.telescopeSlewAborted, {
        'halted_ra_hours': 9.57,
        'halted_dec_degrees': 61.0,
        'reason': 'user_request',
      }),
    );

    expect(find.byKey(const ValueKey('stop_mount_button')), findsNothing);
    expect(find.text('Mount stopped at user request'), findsOneWidget);
    expect(find.textContaining('RA 9.57h'), findsOneWidget);
  });

  testWidgets('on iOS the post-stop window is an iOS alert with Close as its default action', (tester) async {
    await pump(tester);
    await fire(tester, _event(WsEventTypes.telescopeSlewStarted));
    await fire(tester, _event(WsEventTypes.telescopeSlewAborted, {'reason': 'user_request'}));
    expect(find.byType(CupertinoAlertDialog), findsOneWidget);
    final close = tester.widget<CupertinoDialogAction>(find.byKey(const ValueKey('stop_modal_close')));
    expect(close.isDefaultAction, isTrue);
    await tester.ensureVisible(find.byKey(const ValueKey('stop_modal_close')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('stop_modal_close')));
    await tester.pumpAndSettle();
    expect(find.text('Mount stopped at user request'), findsNothing);
  }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));

  testWidgets('quiet (Simple Mode, no popups): no slewing banner and no stopped dialog', (tester) async {
    await pump(tester, quiet: true);
    await fire(tester, _event(WsEventTypes.telescopeSlewStarted, {'target_ra_hours': 9.92, 'target_dec_degrees': 69.1}));
    expect(find.byKey(const ValueKey('stop_mount_button')), findsNothing);
    await fire(tester, _event(WsEventTypes.telescopeSlewAborted, {'reason': 'user_request'}));
    expect(find.text('Mount stopped at user request'), findsNothing);
    expect(find.byType(AlertDialog), findsNothing);
  });

  for (final quiet in [false, true]) {
    testWidgets('quiet $quiet: a slew that Ara itself stopped for a plan that starts is over, and no window asks about it (#1185)', (tester) async {
      await pump(tester, quiet: quiet, child: const Focus(autofocus: true, child: Text('tab content')));
      await fire(tester, _event(WsEventTypes.telescopeSlewStarted, {'target_ra_hours': 9.92, 'target_dec_degrees': 69.1}));
      await fire(tester, _event(WsEventTypes.telescopeSlewAborted, {'halted_ra_hours': 9.57, 'halted_dec_degrees': 61.0, 'reason': 'sky_flats'}));
      expect(find.text('Mount stopped at user request'), findsNothing);
      expect(find.byKey(const ValueKey('stop_mount_button')), findsNothing);
      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await tester.pumpAndSettle();
      expect(mountApi.commands, isEmpty, reason: 'nothing turns any more');
    });
  }

  testWidgets('quiet: Space during a slew with the server unreachable says so in a pill, no snackbar (#1556)', (tester) async {
    await pump(
      tester,
      quiet: true,
      child: const Focus(autofocus: true, child: Text('tab content')),
      extra: [simpleModeActiveProvider.overrideWithValue(true)],
    );
    await fire(tester, _event(WsEventTypes.telescopeSlewStarted));
    mountApi.failCommands = true;
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await tester.pump();
    await tester.pump();
    expect(container.read(simpleMessagesProvider).map((m) => m.title),
        contains('The stop failed. The mount may still move.'),
        reason: 'friendly and localised, never the raw exception');
    expect(find.byType(SnackBar), findsNothing);
  });

  testWidgets('resume acts on the run the daemon paused for this stop', (
    tester,
  ) async {
    await pump(tester);
    await fire(tester, _event(WsEventTypes.telescopeSlewStarted));
    await tester.tap(find.byKey(const ValueKey('stop_mount_button')));
    await tester.pumpAndSettle();
    await fire(tester, _event(WsEventTypes.telescopeSlewAborted));
    // The §57.4 pause lands after the modal opens (gate-arm semantics).
    await fire(
      tester,
      _event(SequenceWsEvents.paused, {'sequence_id': 'run-7'}),
    );

    await tester.tap(find.byKey(const ValueKey('stop_modal_resume')));
    await tester.pumpAndSettle();

    expect(seqApi.lifecycle, ['resume:run-7']);
  });

  testWidgets('skip target ends the whole target, then resumes', (
    tester,
  ) async {
    await pump(tester);
    await fire(tester, _event(WsEventTypes.telescopeSlewStarted));
    await tester.tap(find.byKey(const ValueKey('stop_mount_button')));
    await tester.pumpAndSettle();
    await fire(tester, _event(WsEventTypes.telescopeSlewAborted));
    await fire(
      tester,
      _event(SequenceWsEvents.paused, {'sequence_id': 'run-7'}),
    );

    await tester.tap(find.byKey(const ValueKey('stop_modal_skip')));
    await tester.pumpAndSettle();

    expect(seqApi.lifecycle, ['skip:run-7', 'resume:run-7']);
  });

  testWidgets('skip target on a rig that has no such route says to update it, and the run stays paused', (tester) async {
    await pump(tester);
    seqApi.oldRig = true;
    await fire(tester, _event(WsEventTypes.telescopeSlewStarted));
    await tester.tap(find.byKey(const ValueKey('stop_mount_button')));
    await tester.pumpAndSettle();
    await fire(tester, _event(WsEventTypes.telescopeSlewAborted));
    await fire(tester, _event(SequenceWsEvents.paused, {'sequence_id': 'run-7'}));

    await tester.tap(find.byKey(const ValueKey('stop_modal_skip')));
    await tester.pumpAndSettle();

    expect(seqApi.lifecycle, isEmpty);
    expect(find.text('This rig cannot skip a whole target yet. Update the rig.'), findsOneWidget);
  });

  /// #2168 — the paused run open in the Sequencer with an unsaved exposure.
  Future<void> pumpDirtyEditor(WidgetTester tester) async {
    await pump(tester, extra: [sequenceRunStateProvider.overrideWith(_PausedRun.new)]);
    final keep = container.listen(sequenceRunStateProvider, (_, _) {});
    addTearDown(keep.close);
    await container.read(sequenceRunStateProvider.future);
    final editor = container.read(sequenceEditorProvider.notifier);
    editor.load(_pausedPlan());
    editor.setNodeField(const [0], 'ExposureTime', 180.0);
    expect(container.read(sequenceEditorProvider)!.isDirty, isTrue);
    await fire(tester, _event(WsEventTypes.telescopeSlewStarted));
    await fire(tester, _event(WsEventTypes.telescopeSlewAborted));
    await fire(tester, _event(SequenceWsEvents.paused, {'sequence_id': 'run-7'}));
  }

  testWidgets("the stop window's Resume sends the editor's unsaved settings first (#2168)", (tester) async {
    await pumpDirtyEditor(tester);
    await tester.tap(find.byKey(const ValueKey('stop_modal_resume')));
    await tester.pumpAndSettle();
    expect(seqApi.lifecycle, ['fields:run-7', 'resume:run-7']);
  });

  testWidgets("the stop window's Skip target sends the editor's unsaved settings before resuming (#2168)", (tester) async {
    await pumpDirtyEditor(tester);
    await tester.tap(find.byKey(const ValueKey('stop_modal_skip')));
    await tester.pumpAndSettle();
    expect(seqApi.lifecycle, ['skip:run-7', 'fields:run-7', 'resume:run-7']);
  });

  testWidgets("the stop window's Resume keeps the run paused and says why when the settings are refused (#2168)", (tester) async {
    await pumpDirtyEditor(tester);
    seqApi.refuseFields = 'ExposureTime not changed: exposure time must be above 0';
    await tester.tap(find.byKey(const ValueKey('stop_modal_resume')));
    await tester.pumpAndSettle();
    expect(seqApi.lifecycle, isEmpty, reason: 'no resume on refused settings');
    expect(find.textContaining('exposure time must be above 0'), findsOneWidget);
  });

  testWidgets('a stop that paused TWO runs acts on both', (tester) async {
    // #837 r3 — PauseActiveRunsAsync pauses every active run; the modal's
    // answer applies to all of them, not just the last-seen id.
    await pump(tester);
    await fire(tester, _event(WsEventTypes.telescopeSlewStarted));
    await fire(tester, _event(WsEventTypes.telescopeSlewAborted));
    await fire(
      tester,
      _event(SequenceWsEvents.paused, {'sequence_id': 'run-a'}),
    );
    await fire(
      tester,
      _event(SequenceWsEvents.paused, {'sequence_id': 'run-b'}),
    );

    await tester.tap(find.byKey(const ValueKey('stop_modal_end')));
    await tester.pumpAndSettle();

    expect(seqApi.lifecycle, ['stop:run-a', 'stop:run-b']);
  });

  testWidgets('End session that one of two runs refuses says so, though the other ended (#2500)', (tester) async {
    await pump(tester);
    await fire(tester, _event(WsEventTypes.telescopeSlewStarted));
    await fire(tester, _event(WsEventTypes.telescopeSlewAborted));
    for (final id in ['run-a', 'run-b']) {
      await fire(tester, _event(SequenceWsEvents.paused, {'sequence_id': id}));
    }
    seqApi.refuseStopOf = 'run-a';
    await tester.tap(find.byKey(const ValueKey('stop_modal_end')));
    await tester.pumpAndSettle();
    expect(seqApi.lifecycle, ['stop:run-a', 'stop:run-b']);
    expect(
      container.read(simpleMessagesProvider).single.title,
      'The stop failed. The plan may still run and move the mount.',
    );
  });

  testWidgets('the panic tap dispatches even while another command is acting', (
    tester,
  ) async {
    // #837 r3 — abortSlew bypasses the per-device re-entrancy guard (the
    // moveAxis pattern): a mid-flight park must not swallow the STOP.
    await pump(tester);
    await fire(tester, _event(WsEventTypes.telescopeSlewStarted));

    // Hold a park in flight so performAction's _acting guard is latched.
    final parkGate = Completer<void>();
    mountApi.commandGate = parkGate.future;
    final park = container.read(mountProvider.notifier).park();
    mountApi.commandGate = null; // only the park is gated

    await tester.tap(find.byKey(const ValueKey('stop_mount_button')));
    await tester.pump();

    expect(mountApi.commands, contains('abort'),
        reason: 'the STOP must never wait behind (or be dropped by) the guard');

    parkGate.complete();
    await park;
    await tester.pumpAndSettle();
  });

  testWidgets('with no paused run the modal actions explain instead of throwing', (
    tester,
  ) async {
    await pump(tester);
    await fire(tester, _event(WsEventTypes.telescopeSlewStarted));
    await fire(tester, _event(WsEventTypes.telescopeSlewAborted));

    await tester.tap(find.byKey(const ValueKey('stop_modal_end')));
    await tester.pumpAndSettle();

    expect(seqApi.lifecycle, isEmpty);
    expect(find.textContaining('No paused run to act on'), findsOneWidget);
  });

  testWidgets('a dropped server link clears a stale overlay', (tester) async {
    await pump(tester);
    await fire(tester, _event(WsEventTypes.telescopeSlewStarted));
    expect(find.byKey(const ValueKey('stop_mount_button')), findsOneWidget);

    container.read(_linkUp.notifier).set(false);
    await tester.pumpAndSettle();

    expect(
      find.byKey(const ValueKey('stop_mount_button')),
      findsNothing,
      reason: 'the slew state is unknown when the link drops — no stale panic button',
    );
  });

  testWidgets('a slew already in progress at reconnect re-arms the button', (
    tester,
  ) async {
    // #837 r2 — the event stream only carries transitions: a link drop
    // mid-slew clears the overlay and no fresh slew_started ever fires, so
    // the polled mount status must re-arm the panic button.
    await pump(tester);
    expect(find.byKey(const ValueKey('stop_mount_button')), findsNothing);

    mountApi.status = MountStatus(
      deviceId: 'm1',
      name: 'Bench Mount',
      connectionState: EquipmentConnectionState.connected,
      capabilities: null,
      runtimeState: 'slewing',
      rightAscensionHours: 5.5,
      declinationDegrees: 20.0,
      tracking: true,
      parked: false,
      atHome: false,
    );
    // Reconnect: link down (clears any state), back up → the widget does a
    // one-shot status read and re-arms from runtimeState == 'slewing'.
    container.read(_linkUp.notifier).set(false);
    await tester.pumpAndSettle();
    container.read(_linkUp.notifier).set(true);
    await tester.pumpAndSettle();

    expect(
      find.byKey(const ValueKey('stop_mount_button')),
      findsOneWidget,
      reason: 'the polled status says slewing — the panic button must exist',
    );

    // The slew's END happens after reconnect, so the event stream clears it.
    await fire(tester, _event(WsEventTypes.telescopeSlewComplete));
    expect(find.byKey(const ValueKey('stop_mount_button')), findsNothing);
  });

  testWidgets('a REMOTE abort still binds the paused run for the modal', (
    tester,
  ) async {
    // #837 r1 — the abort may come from another client or the server itself:
    // no local button press, so the paused-run capture must arm on the
    // aborted event, not in the tap handler.
    await pump(tester);
    await fire(tester, _event(WsEventTypes.telescopeSlewStarted));
    await fire(tester, _event(WsEventTypes.telescopeSlewAborted)); // no tap
    await fire(
      tester,
      _event(SequenceWsEvents.paused, {'sequence_id': 'run-9'}),
    );

    await tester.tap(find.byKey(const ValueKey('stop_modal_resume')));
    await tester.pumpAndSettle();

    expect(seqApi.lifecycle, ['resume:run-9']);
  });

  testWidgets('a second stop cycle never acts on the previous cycle\'s run', (
    tester,
  ) async {
    // #837 r1 — the previous cycle's paused id must not leak: cycle 2's pause
    // hasn't landed yet, so the action explains rather than resuming run-7.
    await pump(tester);
    await fire(tester, _event(WsEventTypes.telescopeSlewStarted));
    await fire(tester, _event(WsEventTypes.telescopeSlewAborted));
    await fire(
      tester,
      _event(SequenceWsEvents.paused, {'sequence_id': 'run-7'}),
    );
    await tester.tap(find.byKey(const ValueKey('stop_modal_close')));
    await tester.pumpAndSettle();

    await fire(tester, _event(WsEventTypes.telescopeSlewStarted));
    await fire(tester, _event(WsEventTypes.telescopeSlewAborted)); // cycle 2, pause not landed
    await tester.tap(find.byKey(const ValueKey('stop_modal_resume')));
    await tester.pumpAndSettle();

    expect(seqApi.lifecycle, isEmpty,
        reason: 'acting on stale run-7 would resume the wrong run');
    expect(find.textContaining('No paused run to act on'), findsOneWidget);
  });

  group('#1111 the shell under the listener keeps its State', () {
    testWidgets('across slew started, complete, aborted and a link drop',
        (tester) async {
      _Probe.initCount = 0;
      await pump(tester, child: const _Probe());
      expect(_Probe.initCount, 1);
      final state = tester.state(find.byType(_Probe));

      await fire(tester, _event(WsEventTypes.telescopeSlewStarted));
      expect(find.byKey(const ValueKey('stop_mount_button')), findsOneWidget);
      expect(tester.state(find.byType(_Probe)), same(state));

      await fire(tester, _event(WsEventTypes.telescopeSlewComplete));
      expect(find.byKey(const ValueKey('stop_mount_button')), findsNothing);
      expect(tester.state(find.byType(_Probe)), same(state));

      await fire(tester, _event(WsEventTypes.telescopeSlewStarted));
      await fire(tester, _event(WsEventTypes.telescopeSlewAborted));
      expect(tester.state(find.byType(_Probe)), same(state));
      // Dismiss the post-stop modal.
      await tester.tap(find.byKey(const ValueKey('stop_modal_close')));
      await tester.pumpAndSettle();

      await fire(tester, _event(WsEventTypes.telescopeSlewStarted));
      container.read(_linkUp.notifier).set(false);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('stop_mount_button')), findsNothing);
      expect(tester.state(find.byType(_Probe)), same(state));

      expect(_Probe.initCount, 1, reason: 'the child must never be remounted');
    });

    testWidgets('Space aborts only while a slew is in progress', (tester) async {
      await pump(tester);
      // Give the shortcut scope focus, as the shell's autofocus would.
      final focus = FocusNode();
      addTearDown(focus.dispose);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            savedServerServiceProvider
                .overrideWithValue(_FakeSavedServerService()),
            wsEventsProvider.overrideWith((ref) => ws.stream),
            serverLinkUpProvider.overrideWith((ref) => ref.watch(_linkUp)),
            mountApiFactoryProvider.overrideWithValue((_) => mountApi),
            sequenceApiFactoryProvider.overrideWithValue((_) => seqApi),
            plateSolveApiFactoryProvider.overrideWithValue((_) => solveApi),
          ],
          child: MaterialApp(
            home: Scaffold(
              body: StopMountListener(
                child: Focus(
                  focusNode: focus,
                  autofocus: true,
                  child: const Text('tab content'),
                ),
              ),
            ),
          ),
        ),
      );
      container = ProviderScope.containerOf(
        tester.element(find.byType(StopMountListener)),
      );
      await container.read(savedServersProvider.future);
      await tester.pumpAndSettle();
      expect(focus.hasFocus, isTrue);

      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await tester.pumpAndSettle();
      expect(mountApi.commands, isNot(contains('abort')),
          reason: 'idle: Space must not reach the mount');

      await fire(tester, _event(WsEventTypes.telescopeSlewStarted));
      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await tester.pumpAndSettle();
      expect(mountApi.commands, contains('abort'));
    });
  });

  testWidgets('§57.4 Verify Position takes one image through the daemon and shows the three positions', (tester) async {
    await pump(tester);
    await fire(tester, _event(WsEventTypes.telescopeSlewStarted, {'target_ra_hours': 9.93, 'target_dec_degrees': 69.07}));
    await fire(tester, _event(WsEventTypes.telescopeSlewAborted, {'halted_ra_hours': 9.93, 'halted_dec_degrees': 69.57, 'reason': 'user_request'}));
    expect(find.byKey(const ValueKey('stop_modal_verify')), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('stop_modal_verify')));
    await tester.pumpAndSettle();
    expect(solveApi.calls, 1, reason: 'one quick snapshot + solve on the daemon');
    expect(find.text('Image solved: RA 9.93h, Dec +69.07°'), findsOneWidget);
    expect(find.text('Mount reports: RA 9.93h, Dec +69.57° (30.0′ off)'), findsOneWidget);
    expect(find.text('Slew was aimed at: RA 9.93h, Dec +69.07° (24″ off)'), findsOneWidget);
    expect(find.byKey(const ValueKey('stop_modal_resume')), findsOneWidget, reason: 'the choices stay; verify only looks');
    expect(mountApi.commands, isEmpty, reason: 'no slew, no sync');
  });

  testWidgets('§57.4 a daemon refusal (no camera / solver unconfigured) is shown in the modal, not thrown', (tester) async {
    await pump(tester);
    solveApi.error = const Refusal(
        cause: RefusalCause.noCamera, reason: 'no-camera', detail: 'The daemon\'s own English sentence.', status: 409);
    await fire(tester, _event(WsEventTypes.telescopeSlewStarted));
    await fire(tester, _event(WsEventTypes.telescopeSlewAborted));
    await tester.tap(find.byKey(const ValueKey('stop_modal_verify')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('stop_modal_verify_error')), findsOneWidget);
    expect(find.text('No camera is connected. Connect one in Camera settings, then try again.'), findsOneWidget,
        reason: 'the app words a known cause, not the daemon detail');
    expect(find.byKey(const ValueKey('stop_modal_verify')), findsOneWidget, reason: 'the user can try again');
  });

  group('in Brazilian Portuguese (#1751)', () {
    const pt = Locale('pt', 'BR');

    testWidgets('the slewing banner is in Brazilian Portuguese', (tester) async {
      await pump(tester, locale: pt);
      await fire(tester, _event(WsEventTypes.telescopeSlewStarted));
      expect(find.text('A montagem está se movendo'), findsOneWidget);
      await fire(tester, _event(WsEventTypes.telescopeSlewStarted, {'target_ra_hours': 9.92, 'target_dec_degrees': 69.1}));
      expect(find.text('A montagem está indo para AR 9,92h, Dec +69,1°'), findsOneWidget);
      expect(find.text('⛔ PARAR MONTAGEM'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('stop_mount_button')));
      await tester.pumpAndSettle();
      expect(find.text('PARANDO…'), findsOneWidget);
    });

    testWidgets('the mount-stopped window is in Brazilian Portuguese', (tester) async {
      await pump(tester, locale: pt);
      await fire(tester, _event(WsEventTypes.telescopeSlewStarted));
      await fire(tester, _event(WsEventTypes.telescopeSlewAborted, {'halted_ra_hours': 9.57, 'halted_dec_degrees': -61.0, 'reason': 'user_request'}));
      expect([
        for (final t in tester.widgetList<Text>(find.descendant(of: find.byType(AlertDialog), matching: find.byType(Text))))
          t.data,
      ], [
        'Montagem parada a pedido do usuário',
        'Posição atual: AR 9,57h, Dec -61,0°',
        'Qualquer sequência em execução pausa; um quadro ou conjunto de flats em andamento termina antes. '
            'A refrigeração, o guia e os outros dispositivos continuam ligados. '
            'Confirme que a montagem está em uma posição segura antes de retomar.',
        'Verificar posição — quero ver uma imagem',
        'Retomar a sequência',
        'Pular este alvo',
        'Encerrar a sessão',
        'Fechar',
      ]);

      await tester.tap(find.byKey(const ValueKey('stop_modal_end')));
      await tester.pumpAndSettle();
      expect(find.textContaining('Nenhuma execução pausada para controlar'), findsOneWidget);
    });

    testWidgets('a mount that stopped at an unknown position says so in Brazilian Portuguese', (tester) async {
      await pump(tester, locale: pt);
      await fire(tester, _event(WsEventTypes.telescopeSlewAborted));
      expect(find.text('Posição atual: desconhecida'), findsOneWidget);
    });

    testWidgets('the position check answers in Brazilian Portuguese, and a photo that did not solve stands out',
        (tester) async {
      Color? colorOf(String line) => tester.widget<Text>(find.text(line)).style?.color;
      await pump(tester, locale: pt);
      await fire(tester, _event(WsEventTypes.telescopeSlewAborted));
      final photo = Completer<void>();
      solveApi.gate = photo.future;
      await tester.tap(find.byKey(const ValueKey('stop_modal_verify')));
      await tester.pump();
      expect(find.text('Fazendo uma imagem de 2 s e resolvendo…'), findsOneWidget);
      photo.complete();
      await tester.pumpAndSettle();
      expect(colorOf('Imagem resolvida: AR 9,93h, Dec +69,07°'), isNot(AraColors.accentBusy));

      solveApi.answer = const VerifyPositionResult(
          success: false, mountRaHours: 9.93, mountDecDegrees: 69.57, exposureSeconds: 2);
      await tester.tap(find.byKey(const ValueKey('stop_modal_verify')));
      await tester.pumpAndSettle();
      expect(colorOf('A imagem não foi resolvida.'), AraColors.accentBusy);
      expect(colorOf('A montagem indica: AR 9,93h, Dec +69,57°'), isNot(AraColors.accentBusy),
          reason: 'only the line that says so');
    });

    testWidgets('no rig to take the check photo is said in Brazilian Portuguese', (tester) async {
      await pump(tester, locale: pt, extra: [plateSolveApiProvider.overrideWithValue(null)]);
      await fire(tester, _event(WsEventTypes.telescopeSlewAborted));
      await tester.tap(find.byKey(const ValueKey('stop_modal_verify')));
      await tester.pumpAndSettle();
      expect(find.text('Sem conexão com o servidor — não é possível tirar a imagem de verificação.'), findsOneWidget);
    });
  });
}
