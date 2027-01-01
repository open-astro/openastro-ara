import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:openastroara/models/camera_status.dart';
import 'package:openastroara/models/equipment_device_status.dart';
import 'package:openastroara/models/filter_wheel_status.dart';
import 'package:openastroara/models/guider_status.dart';
import 'package:openastroara/models/mount_status.dart';
import 'package:openastroara/models/sequence/sequence_summary.dart';
import 'package:openastroara/models/server.dart';
import 'package:openastroara/models/switch_device.dart';
import 'package:openastroara/models/ws_event.dart';
import 'package:openastroara/services/equipment_device_api.dart';
import 'package:openastroara/services/guider_api.dart' show GuideStartFailed;
import 'package:openastroara/services/sequence_api.dart';
import 'package:openastroara/services/ws_event_stream.dart';
import 'package:openastroara/state/diagnostics/diagnostics_state.dart';
import 'package:openastroara/state/equipment/camera_state.dart';
import 'package:openastroara/state/equipment/filter_wheel_state.dart';
import 'package:openastroara/state/equipment/mount_state.dart';
import 'package:openastroara/state/equipment/switch_state.dart';
import 'package:openastroara/state/guider/guider_state.dart';
import 'package:openastroara/state/imaging/live_view_state.dart';
import 'package:openastroara/state/plan_edit_lost_state.dart';
import 'package:openastroara/state/rig_prompts_state.dart';
import 'package:openastroara/state/saved_server_state.dart';
import 'package:openastroara/state/sequencer/sequence_list_state.dart';
import 'package:openastroara/state/settings/equipment_connection_state.dart'
    show EquipmentDeviceType;
import 'package:openastroara/state/ws/ws_providers.dart';
import 'package:openastroara/widgets/status_indicator.dart';

class _Diagnostics extends DiagnosticsNotifier {
  _Diagnostics(this.first);
  final Set<String> first;
  static DiagnosticsSnapshot _snap(Set<String> open) =>
      DiagnosticsSnapshot(level: StatusLevel.connected, openTypes: open);
  @override
  DiagnosticsSnapshot build() => _snap(first);
  void open(Set<String> types) => state = _snap(types);
}

class _Switches extends SwitchListNotifier {
  _Switches(this.list);
  final Future<List<SwitchDevice>> list;
  @override
  Future<List<SwitchDevice>> build() => list;
}

class _Camera extends CameraStatusNotifier {
  @override
  Future<CameraStatus?> build() async => null;
  /// A read that does not come back.
  var hangs = false;
  @override
  Future<void> refreshNow() => hangs ? Completer<void>().future : Future.value();
  void cooler({required bool dead, double sensorC = 12}) => state = AsyncData(
    CameraStatus.fromJson({
      'device_id': 'd',
      'name': 'ASI2600',
      'state': 'connected',
      'runtime': {
        'state': 'idle',
        'cooler_not_responding': dead,
        'ccd_temperature': sensorC,
      },
    }),
  );
}

class _Mount extends MountNotifier {
  var reconnects = 0;
  @override
  Future<MountStatus?> build() async => null;
  void report(EquipmentConnectionState s) => state = AsyncData(
    MountStatus.fromJson({
      'device_id': 'd',
      'name': 'AM5',
      // The rig waits for it: an error that the rig deals with itself.
      'state': s == EquipmentConnectionState.waiting ? 'error' : s.name,
      'waiting_for_device': s == EquipmentConnectionState.waiting,
    }),
  );
  @override
  Future<bool> reconnect() async {
    reconnects++;
    return true;
  }

  /// Item L — connected, its position unverified for [reason] (null: trusted).
  void pose(String? reason, {bool tracking = false}) => state = AsyncData(
    MountStatus.fromJson({
      'device_id': 'd',
      'name': 'AM5',
      'state': 'connected',
      'runtime': {
        'state': 'idle',
        'at_home': true,
        'tracking': tracking,
        'position_unverified': reason != null,
        'position_unverified_reason': reason,
      },
    }),
  );

  var confirms = 0;
  @override
  Future<bool> confirmHome() async {
    confirms++;
    return true;
  }
}

/// A wheel turned by hand, as the rig reports it, and the answers it got.
class _Wheel extends FilterWheelNotifier {
  _Wheel(this.first);
  final FilterWheelStatus? first;
  final calls = <String>[];

  /// What the rig does with an answer; false: not sent.
  Future<bool> Function() onAnswer = () async => true;

  @override
  Future<FilterWheelStatus?> build() async => first;

  /// It holds [current] and waits for [pending].
  static FilterWheelStatus waits(
    int? pending, {
    int? current = 0,
    bool manual = true,
    List<String> names = const ['L', 'Ha', ''],
  }) => FilterWheelStatus(
    deviceId: 'w',
    name: 'Wheel',
    connectionState: EquipmentConnectionState.connected,
    runtimeState: pending == null ? 'idle' : 'awaiting_user',
    currentSlot: current,
    pendingSlot: pending,
    manual: manual,
    slots: [
      for (final (i, name) in names.indexed)
        FilterSlot(position: i, name: name, focusOffset: 0),
    ],
  );

  void now(FilterWheelStatus? status) => state = AsyncData(status);
  void unread() => state = AsyncError(StateError('no answer'), StackTrace.empty);

  @override
  Future<void> refresh([
    EquipmentDeviceClient<FilterWheelStatus>? client,
  ]) async => calls.add('refresh');
  @override
  Future<bool> reportInstalled(int position) {
    calls.add('installed $position');
    return onAnswer();
  }

  @override
  Future<bool> cancelManualSwap() {
    calls.add('cancel');
    return onAnswer();
  }
}

/// The rig behind the real wheel notifier: what a read of the wheel answers.
class _WheelRig implements EquipmentDeviceClient<FilterWheelStatus> {
  _WheelRig(this.says);
  FilterWheelStatus? says;
  bool answers = true;
  int reads = 0;

  /// Holds the next read; it answers what the rig said when it was asked.
  Completer<void>? gate;

  @override
  Future<FilterWheelStatus?> getStatus() async {
    reads++;
    final then = says;
    final wait = gate;
    gate = null;
    await wait?.future;
    return answers ? then : throw StateError('no answer');
  }

  @override
  void close() {}
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Guider extends GuiderStatusNotifier {
  @override
  Future<GuiderStatus?> build() async => null;
  void now(GuiderRuntimeState runtime, {double? rms, String? cap}) => state = AsyncData(
    GuiderStatus(
      name: 'Guider',
      connectionState: GuiderConnectionState.connected,
      runtimeState: runtime,
      rmsTotal: rms,
      guideScopeCap: cap,
    ),
  );
}

class _Run extends SequenceRunStateNotifier {
  @override
  Future<SequenceRunStateInfo?> build() async => null;
  void now(SequenceRunStateInfo? run) => state = AsyncData(run);
}

/// The runs on the rig, as its list tells them.
class _Runs extends RigRunsNotifier {
  @override
  Map<String, SequenceRunState> build() => const {};
  void now(Map<String, SequenceRunState> runs) => state = runs;
}

class _Api implements SequenceClient {
  final calls = <String>[];
  final reads = <String, SequenceRunStateInfo>{};
  var waiting = const <String>[];
  @override
  Future<SequencePage> list({int limit = 50, String? cursor}) async =>
      SequencePage(
        items: [
          for (final id in waiting)
            SequenceListItem(
              id: id,
              currentRunState: SequenceRunState.pausedAwaitingUser,
            ),
        ],
      );
  @override
  Future<SequenceRunStateInfo?> getRunState(String id) async {
    calls.add('read $id');
    return reads[id] ?? (throw StateError('no answer'));
  }

  @override
  Future<String> resume(
    String id, {
    bool recenter = true,
    bool refocus = false,
  }) async {
    calls.add('resume $id recenter=$recenter refocus=$refocus');
    return id;
  }

  @override
  Future<String> resumeAtCameraAngle(String id) async {
    calls.add('resume $id at the angle of the camera');
    return id;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

SequenceRunStateInfo _waits(
  String id, {
  String? says,
  String? why,
  String? code,
}) => SequenceRunStateInfo(
  sequenceId: id,
  state: SequenceRunState.pausedAwaitingUser,
  currentInstructionDescription: says,
  reasonText: why,
  reasonCode: code,
);

/// Which link to the rig the app is on: another one makes the stream of events
/// anew, as Connect to the same rig does.
class _Link extends Notifier<int> {
  @override
  int build() => 0;
  void again() => state++;
}

final _linkProvider = NotifierProvider<_Link, int>(_Link.new);

/// The rig that the app is on.
class _Server extends Notifier<AraServer?> {
  @override
  AraServer? build() => const AraServer(hostname: 'pier.local', port: 5555, uuid: 'a');
  void set(AraServer? server) => state = server;
}

final _serverProvider = NotifierProvider(_Server.new);

void main() {
  late _Diagnostics diagnostics;
  late _Camera camera;
  late _Mount mount;
  late _Run run;
  late _Runs runs;
  late _Api api;
  late _Wheel wheel;
  late _Guider guider;
  var guiderIsRead = false; // now and then
  late StreamController<WsEvent> events;
  late ProviderContainer c;

  Future<void> start({
    Set<String> open = const {},
    Future<List<SwitchDevice>>? switches,
    FilterWheelStatus? wheelSays,
    _WheelRig? wheelRig,
  }) async {
    diagnostics = _Diagnostics(open);
    camera = _Camera();
    mount = _Mount();
    run = _Run();
    runs = _Runs();
    api = _Api();
    wheel = _Wheel(wheelSays);
    guider = _Guider();
    events = StreamController<WsEvent>.broadcast();
    addTearDown(events.close);
    c = ProviderContainer(
      overrides: <Override>[
        diagnosticsStateProvider.overrideWith(() => diagnostics),
        switchListProvider.overrideWith(
          () => _Switches(switches ?? Future.value(const [])),
        ),
        cameraStatusProvider.overrideWith(() => camera),
        mountProvider.overrideWith(() => mount),
        sequenceRunStateProvider.overrideWith(() => run),
        rigRunsProvider.overrideWith(() => runs),
        sequenceApiProvider.overrideWithValue(api),
        if (wheelRig == null)
          filterWheelProvider.overrideWith(() => wheel)
        else
          filterWheelApiProvider.overrideWithValue(wheelRig),
        guiderStatusProvider.overrideWith(() => guider),
        guiderPollProvider.overrideWith((ref) {
          guiderIsRead = true;
          ref.onDispose(() => guiderIsRead = false);
        }),
        activeServerProvider.overrideWith((ref) => ref.watch(_serverProvider)),
        wsEventsProvider.overrideWith((ref) {
          ref.watch(_linkProvider);
          return events.stream;
        }),
      ],
    );
    addTearDown(c.dispose);
    // Another part of the app has read the wheel by then.
    await c.read(filterWheelProvider.future);
    c.listen(rigPromptsProvider, (_, _) {});
    await pumpEventQueue();
  }

  /// The rig's word that a hand swap is asked for, or (null) over.
  void swapEvent(int? pending, {String? name, String? current, bool again = false}) => events.add(
    WsEvent(
      type: 'equipment.filter_wheel.manual_swap',
      ts: DateTime.utc(2026, 10, 7),
      seq: 1,
      payload: {
        'device_type': 'filterwheel',
        'pending_slot': pending,
        'pending_name': name,
        'current_name': current,
        if (again) 'asked_again': true,
      },
    ),
  );

  List<RigPrompt> prompts() => c.read(rigPromptsProvider);
  List<RigPromptKind> kinds() => [for (final p in prompts()) p.kind];
  void close(RigPrompt p) => c.read(rigPromptsProvider.notifier).close(p);

  test('a missed Emergency Stop waits for the person at any address of its rig', () async {
    await start(open: {'dew_formation'});
    final (first, second) = (DateTime.utc(2026, 10, 7, 1), DateTime.utc(2026, 10, 7, 2));
    c.read(rigPromptsProvider.notifier)
      ..emergencyStopMissed(first)
      ..emergencyStopMissed(second);
    List<DateTime?> stops() => [
      for (final p in prompts())
        if (p.kind == RigPromptKind.emergencyStopMissed) p.at,
    ];

    Future<void> moveTo(AraServer server) async {
      c.read(_serverProvider.notifier).set(null);
      await pumpEventQueue();
      c.read(_serverProvider.notifier).set(server);
      await pumpEventQueue();
    }

    await moveTo(const AraServer(hostname: '10.0.0.7', port: 5555, uuid: 'a'));
    expect(stops(), [first, second]);
    expect(kinds(), hasLength(3), reason: 'the dew is told anew, once');
    close(prompts().firstWhere((p) => p.at == first));
    expect(stops(), [second]);

    await moveTo(const AraServer(hostname: '10.0.0.8', port: 5555, uuid: 'b'));
    expect(kinds(), [RigPromptKind.dew], reason: 'the stop was of the other rig');
  });

  test('dew that is open when the app starts is told, and goes when it clears', () async {
    await start(open: {'dew_formation'});
    expect(kinds(), [RigPromptKind.dew]);
    diagnostics.open({'dew_formation', 'disk.low'});
    await pumpEventQueue();
    expect(kinds(), [RigPromptKind.dew], reason: 'another issue is no new dew');
    diagnostics.open({});
    await pumpEventQueue();
    expect(prompts(), isEmpty);
  });

  test('dew that clears while the switches are read is not told', () async {
    final gate = Completer<List<SwitchDevice>>();
    await start(switches: gate.future);
    diagnostics.open({'dew_formation'});
    await pumpEventQueue();
    diagnostics.open({});
    gate.complete(const []);
    await pumpEventQueue();
    expect(prompts(), isEmpty);
  });

  test('a prompt closed by hand stays closed until its cause comes back', () async {
    await start(open: {'guider.calibration.failed'});
    expect(kinds(), [RigPromptKind.guiderCalibrationFailed]);
    close(prompts().single);
    diagnostics.open({'guider.calibration.failed', 'disk.low'});
    await pumpEventQueue();
    expect(prompts(), isEmpty);
    diagnostics.open({});
    await pumpEventQueue();
    diagnostics.open({'guider.calibration.failed'});
    await pumpEventQueue();
    expect(kinds(), [RigPromptKind.guiderCalibrationFailed]);
  });

  test('a cooler with no power is told once, until it responds', () async {
    await start();
    camera.cooler(dead: true);
    await pumpEventQueue();
    expect(kinds(), [RigPromptKind.coolerNotResponding]);
    close(prompts().single);
    camera.cooler(dead: true, sensorC: 12.5); // the next poll
    await pumpEventQueue();
    expect(prompts(), isEmpty);
    camera.cooler(dead: false);
    await pumpEventQueue();
    camera.cooler(dead: true);
    await pumpEventQueue();
    expect(kinds(), [RigPromptKind.coolerNotResponding]);
  });

  test('Live View that the rig ended is told once, and goes when it runs again', () async {
    await start();
    camera.cooler(dead: false);
    final ended = c.read(liveViewEndedProvider.notifier);
    ended.set(true);
    await pumpEventQueue();
    expect(prompts(), [const RigPrompt(RigPromptKind.liveViewStopped)]);
    close(prompts().single);
    camera.cooler(dead: false, sensorC: 5);
    await pumpEventQueue();
    expect(prompts(), isEmpty);
    ended.set(false);
    ended.set(true);
    await pumpEventQueue();
    expect(kinds(), [RigPromptKind.liveViewStopped]);
    ended.set(false);
    await pumpEventQueue();
    expect(prompts(), isEmpty);
  });

  test('Live View that ended with no camera says so, also once the camera is back', () async {
    await start();
    c.read(liveViewEndedProvider.notifier).set(true);
    await pumpEventQueue();
    const gone = RigPrompt(RigPromptKind.liveViewStopped, device: EquipmentDeviceType.camera);
    expect(prompts(), [gone]);
    camera.cooler(dead: false);
    await pumpEventQueue();
    expect(prompts(), [gone]);
  });

  test('a camera read that hangs does not keep back that Live View ended', () async {
    await start();
    camera.hangs = true;
    c.read(liveViewEndedProvider.notifier).set(true);
    await Future<void>.delayed(const Duration(milliseconds: 2200));
    expect(kinds(), [RigPromptKind.liveViewStopped]);
  });

  test('a device that fails is one prompt however often it fails, and goes when it connects', () async {
    await start();
    mount.report(EquipmentConnectionState.error);
    await pumpEventQueue();
    mount.report(EquipmentConnectionState.connecting);
    await pumpEventQueue();
    mount.report(EquipmentConnectionState.error);
    await pumpEventQueue();
    expect(prompts(), [
      const RigPrompt(RigPromptKind.deviceFailed, device: EquipmentDeviceType.mount),
    ]);
    await c.read(rigPromptsProvider.notifier).reconnect(prompts().single);
    expect(mount.reconnects, 1);
    expect(prompts(), hasLength(1), reason: 'it stays until the device connects');
    mount.report(EquipmentConnectionState.connected);
    await pumpEventQueue();
    expect(prompts(), isEmpty);
  });

  test('a device the rig waits for after its boot is no prompt, until a person tried it and failed', () async {
    await start();
    mount.report(EquipmentConnectionState.error);
    await pumpEventQueue();
    expect(kinds(), [RigPromptKind.deviceFailed]);
    mount.report(EquipmentConnectionState.waiting);
    await pumpEventQueue();
    expect(prompts(), isEmpty, reason: 'the rig does what the prompt asks for');
    mount.report(EquipmentConnectionState.disconnected); // its toggle went off
    await pumpEventQueue();
    expect(prompts(), isEmpty, reason: 'who ended the wait knows');
    // A wait ends in error only by a connect that failed. The app may miss that it ran.
    for (final tried in [EquipmentConnectionState.connecting, EquipmentConnectionState.waiting]) {
      mount.report(EquipmentConnectionState.waiting);
      await pumpEventQueue();
      expect(prompts(), isEmpty);
      mount.report(tried);
      await pumpEventQueue();
      mount.report(EquipmentConnectionState.error);
      await pumpEventQueue();
      expect(kinds(), [RigPromptKind.deviceFailed], reason: tried.name);
    }
  });

  test('an edit whose target left the list is told until the next edit opens', () async {
    await start();
    final edit = c.read(planEditLostProvider.notifier);
    edit.lost('M42');
    await pumpEventQueue();
    expect(prompts().single, const RigPrompt(RigPromptKind.planTargetGone, target: 'M42'));
    edit.clear();
    await pumpEventQueue();
    expect(prompts(), isEmpty);
    edit.lost('M42');
    await pumpEventQueue();
    expect(kinds(), [RigPromptKind.planTargetGone]);
  });

  test('a run that waits is told in the words of the rig, and goes when it moves on', () async {
    await start();
    run.now(_waits('s', says: 'Put the lens cap on.'));
    await pumpEventQueue();
    expect(prompts(), [
      const RigPrompt(RigPromptKind.runWaits, sequenceId: 's', rigWords: 'Put the lens cap on.'),
    ]);
    close(prompts().single);
    run.now(_waits('s', says: 'Put the lens cap on.'));
    await pumpEventQueue();
    expect(prompts(), isEmpty, reason: 'closed for as long as it waits for this');
    run.now(_waits('s', says: 'x', why: 'The flip failed.'));
    await pumpEventQueue();
    expect(prompts().single.rigWords, 'The flip failed.');

    await c.read(rigPromptsProvider.notifier).resume(prompts().single, recenter: false);
    expect(api.calls, ['resume s recenter=false refocus=false']);
    run.now(const SequenceRunStateInfo(sequenceId: 's', state: SequenceRunState.running));
    await pumpEventQueue();
    expect(prompts(), isEmpty);
  });

  test('a run somebody paused asks nothing, and one that lost tracking has its alarm', () async {
    await start();
    run.now(const SequenceRunStateInfo(sequenceId: 's', state: SequenceRunState.paused));
    await pumpEventQueue();
    run.now(_waits('s', code: 'tracking_lost', why: 'Tracking stopped.'));
    await pumpEventQueue();
    expect(prompts(), isEmpty);
  });

  test('a run that waits for the camera asks for the turn, and keeps it for its page when closed', () async {
    const turn = CameraTurnInfo(
      targetName: 'M 31',
      positionAngleDeg: 35,
      cameraAngleDeg: 2.6,
      turnDeg: 32.4,
    );
    const asks = SequenceRunStateInfo(
      sequenceId: 's',
      state: SequenceRunState.pausedAwaitingUser,
      currentInstructionDescription: "in the rig's words",
      cameraTurn: turn,
    );
    const asked = RigPrompt(RigPromptKind.turnCamera, sequenceId: 's', turn: turn);
    await start();
    c.listen(cameraTurnProvider, (_, _) {});
    final notifier = c.read(rigPromptsProvider.notifier);
    run.now(asks);
    await pumpEventQueue();
    expect(prompts(), [asked]);
    expect(c.read(cameraTurnProvider), asked);

    close(asked);
    await pumpEventQueue();
    expect(prompts(), isEmpty);
    expect(c.read(cameraTurnProvider), asked, reason: 'the run still waits');
    notifier.askAgain(asked);
    expect(prompts(), [asked]);

    await notifier.keepCameraAngle(asked);
    expect(api.calls, ['resume s at the angle of the camera']);
    close(asked);
    run.now(const SequenceRunStateInfo(sequenceId: 's', state: SequenceRunState.running));
    await pumpEventQueue();
    expect(c.read(cameraTurnProvider), isNull);
    notifier.askAgain(asked);
    expect(prompts(), isEmpty, reason: 'nobody waits any more');
  });

  test('a waiting run that is not the open sequence is told too, and read once', () async {
    await start();
    api.reads['other'] = _waits('other', says: 'Swap the filter.');
    runs.now(const {'other': SequenceRunState.pausedAwaitingUser});
    await pumpEventQueue();
    runs.now(const {
      'other': SequenceRunState.pausedAwaitingUser,
      'done': SequenceRunState.completed,
    });
    await pumpEventQueue();
    expect(prompts().single.rigWords, 'Swap the filter.');
    expect(api.calls, ['read other']);
    runs.now(const {'other': SequenceRunState.running});
    await pumpEventQueue();
    expect(prompts(), isEmpty);
  });

  test('a waiting run the rig cannot describe is told without words', () async {
    await start();
    runs.now(const {'other': SequenceRunState.pausedAwaitingUser});
    await pumpEventQueue();
    expect(prompts(), [const RigPrompt(RigPromptKind.runWaits, sequenceId: 'other')]);
  });

  group('a link to the rig that drops', () {
    late StreamController<WsConnectionState> link;

    Future<void> drop() async {
      link.add(WsConnectionState.disconnected);
      await pumpEventQueue();
      link.add(WsConnectionState.connected);
      await pumpEventQueue();
    }

    setUp(() async {
      link = StreamController<WsConnectionState>();
      addTearDown(link.close);
      api = _Api()
        ..waiting = ['other']
        ..reads['other'] = _waits('other', says: 'Swap the filter.');
      c = ProviderContainer(
        overrides: <Override>[
          sequenceApiProvider.overrideWithValue(api),
          wsConnectionStateProvider.overrideWith((ref) => link.stream),
          wsEventsProvider.overrideWith((ref) => const Stream.empty()),
          sequenceRunStateProvider.overrideWith(_Run.new),
        ],
      );
      addTearDown(c.dispose);
      c.listen(rigPromptsProvider, (_, _) {});
      link.add(WsConnectionState.connected);
      await pumpEventQueue();
      expect(prompts().single.rigWords, 'Swap the filter.');
    });

    test('does not bring back a waiting run the person closed', () async {
      close(prompts().single);
      await drop();
      expect(prompts(), isEmpty);
    });

    test('keeps a waiting run on the screen until the rig says it went on', () async {
      link.add(WsConnectionState.disconnected);
      await pumpEventQueue();
      expect(prompts(), hasLength(1));
      api.waiting = [];
      link.add(WsConnectionState.connected);
      await pumpEventQueue();
      expect(prompts(), isEmpty);
    });

    test('tells a closed run again when it waits for something else', () async {
      close(prompts().single);
      api.reads['other'] = _waits('other', says: 'Put the lens cap on.');
      await drop();
      expect(prompts().single.rigWords, 'Put the lens cap on.');
    });
  });

  const swapToHa = RigPrompt(
    RigPromptKind.filterSwap,
    slot: 1,
    target: 'Ha',
    current: 'L',
  );
  RigPromptsNotifier module() => c.read(rigPromptsProvider.notifier);

  group('a hand swap the wheel waits for', () {
    test('is told when the app starts in the middle of it, and goes when it is resolved elsewhere', () async {
      await start(wheelSays: _Wheel.waits(1));
      expect(prompts(), [swapToHa]);
      wheel.now(_Wheel.waits(null, current: 1));
      await pumpEventQueue();
      expect(prompts(), isEmpty);
      wheel.now(_Wheel.waits(2, current: 1));
      await pumpEventQueue();
      expect(prompts(), [
        const RigPrompt(RigPromptKind.filterSwap, slot: 2, current: 'Ha'),
      ], reason: 'the rig gives slot 2 no name');
      wheel.now(null);
      await pumpEventQueue();
      expect(prompts(), isEmpty, reason: 'the wheel is gone');
    });

    test('is told and taken back by the event, before the wheel is read again', () async {
      await start(wheelSays: _Wheel.waits(null));
      swapEvent(1, name: 'Ha', current: 'L');
      await pumpEventQueue();
      expect(prompts(), [swapToHa]);
      swapEvent(null, current: 'Ha');
      await pumpEventQueue();
      expect(prompts(), isEmpty);
    });

    test('an event that cannot be read changes nothing', () async {
      await start(wheelSays: _Wheel.waits(1));
      for (final payload in [
        const <String, dynamic>{},
        const {'device_type': 'filterwheel', 'pending_slot': '2', 'pending_name': 'OIII'},
      ]) {
        events.add(
          WsEvent(
            type: 'equipment.filter_wheel.manual_swap',
            ts: DateTime.utc(2026, 10, 7),
            seq: 1,
            payload: payload,
          ),
        );
        await pumpEventQueue();
        expect(prompts(), [swapToHa]);
      }
    });

    test('stays closed after Later, and the next swap asks again', () async {
      await start(wheelSays: _Wheel.waits(1));
      close(prompts().single);
      swapEvent(1, name: 'Ha', current: 'L');
      await pumpEventQueue();
      expect(prompts(), isEmpty);
      wheel.now(_Wheel.waits(1, current: 2));
      await pumpEventQueue();
      expect(prompts().single.slot, 1, reason: 'somebody put the wrong one in');
      close(prompts().single);
      wheel.now(_Wheel.waits(0, current: 2));
      await pumpEventQueue();
      expect(prompts().single.slot, 0, reason: 'another filter is wanted');
      close(prompts().single);
      // Cancelled on another device, and the plan tries again: the wheel is read
      // only after both.
      swapEvent(null);
      swapEvent(0, name: 'L');
      await pumpEventQueue();
      expect(prompts().single.slot, 0, reason: 'the same filter, asked for anew');
    });

    test('comes back after Later when the same filter is asked for once more', () async {
      await start(wheelSays: _Wheel.waits(1));
      close(prompts().single);
      swapEvent(1, name: 'Ha', current: 'L', again: true);
      await pumpEventQueue();
      expect(prompts(), [swapToHa]);
      swapEvent(1, name: 'Ha', current: 'L', again: true);
      await pumpEventQueue();
      expect(prompts(), [swapToHa], reason: 'open already: still one question');
    });

    test('a swap that changes while it is open is one prompt, with the new facts', () async {
      await start(wheelSays: _Wheel.waits(1));
      wheel.now(_Wheel.waits(1, current: 2));
      await pumpEventQueue();
      expect(prompts(), [
        const RigPrompt(RigPromptKind.filterSwap, slot: 1, target: 'Ha'),
      ]);
    });

    test('stays while the wheel cannot be read, and Later holds through it', () async {
      await start(wheelSays: _Wheel.waits(1));
      wheel.unread();
      await pumpEventQueue();
      expect(prompts(), [swapToHa]);
      wheel.now(_Wheel.waits(1));
      await pumpEventQueue();
      expect(prompts(), [swapToHa]);
      close(prompts().single);
      wheel.unread();
      await pumpEventQueue();
      wheel.now(_Wheel.waits(1));
      await pumpEventQueue();
      expect(prompts(), isEmpty);
      wheel.now(null);
      swapEvent(1, name: 'Ha', current: 'L');
      await pumpEventQueue();
      wheel.unread();
      await pumpEventQueue();
      expect(prompts(), [swapToHa], reason: 'heard of, and never read');
    });

    test('is never asked for a wheel with a motor', () async {
      await start(wheelSays: _Wheel.waits(1, manual: false));
      expect(prompts(), isEmpty);
    });

    test('"it is in" and Cancel tell the rig, and the prompt goes with the swap', () async {
      await start(wheelSays: _Wheel.waits(1));
      wheel.onAnswer = () async {
        wheel.now(_Wheel.waits(null, current: 1));
        return true;
      };
      expect(await module().swapDone(prompts().single), isTrue);
      expect(wheel.calls, ['installed 1']);
      expect(prompts(), isEmpty);
      wheel.now(_Wheel.waits(0, current: 1));
      await pumpEventQueue();
      wheel.calls.clear();
      wheel.onAnswer = () async {
        wheel.now(_Wheel.waits(null, current: 1));
        return true;
      };
      expect(await module().cancelSwap(prompts().single), isTrue);
      expect(wheel.calls, ['cancel']);
      expect(prompts(), isEmpty);
    });

    test('an answer that was not sent keeps the prompt open', () async {
      await start(wheelSays: _Wheel.waits(1));
      for (final answer in [module().swapDone, module().cancelSwap]) {
        // Simple closes its pill with the tap, before the answer is known.
        for (final closed in [true, false]) {
          wheel.onAnswer = () async => false;
          if (closed) close(swapToHa);
          expect(await answer(swapToHa), isFalse);
          expect(prompts(), [swapToHa]);
          wheel.onAnswer = () async => throw StateError('refused');
          if (closed) close(swapToHa);
          await expectLater(answer(swapToHa), throwsStateError);
          expect(prompts(), [swapToHa]);
        }
      }
    });

    test('an answer the rig took but whose reply was lost: the wheel is read, and says so', () async {
      await start(wheelSays: _Wheel.waits(1));
      wheel.onAnswer = () async => throw StateError('no answer');
      await expectLater(module().swapDone(swapToHa), throwsStateError);
      expect(wheel.calls, ['installed 1', 'refresh']);
    });

    test('an answer does not bring back a swap that ended meanwhile', () async {
      await start(wheelSays: _Wheel.waits(1));
      wheel.onAnswer = () async {
        wheel.now(_Wheel.waits(null, current: 1)); // confirmed on another device
        throw StateError('refused');
      };
      await expectLater(module().swapDone(swapToHa), throwsStateError);
      expect(prompts(), isEmpty);
    });

    test('a cancelled swap the plan asks for again at once is open again', () async {
      await start(wheelSays: _Wheel.waits(1));
      close(swapToHa);
      // The read after it finds the retry: the wheel never looked idle.
      expect(await module().cancelSwap(swapToHa), isTrue);
      expect(prompts(), [swapToHa]);
    });
  });

  // The module and the real wheel notifier: every read counts, also one that
  // says the same as the read before the event.
  group('a hand swap, when the event and the read of the wheel differ', () {
    Future<void> poll() => c.read(filterWheelProvider.notifier).refresh();

    test('a late word that the last swap is over does not take away the next one', () async {
      final rig = _WheelRig(_Wheel.waits(2, current: 0));
      await start(wheelRig: rig);
      rig.says = _Wheel.waits(1); // the last filter is in, and the plan wants Ha
      swapEvent(1, name: 'Ha', current: 'L');
      await pumpEventQueue();
      expect(prompts(), [swapToHa]);
      swapEvent(null, current: 'L');
      await pumpEventQueue();
      expect(prompts(), [swapToHa], reason: 'the wheel still waits');
      close(swapToHa);
      await poll();
      await pumpEventQueue();
      expect(prompts(), isEmpty, reason: 'Later holds through the next reads');
    });

    test('one that was only heard of goes when the wheel, read again, waits for nothing', () async {
      final rig = _WheelRig(_Wheel.waits(null));
      await start(wheelRig: rig);
      final reads = rig.reads;
      rig.answers = false;
      swapEvent(1, name: 'Ha', current: 'L');
      await pumpEventQueue();
      expect(rig.reads, reads + 1);
      expect(prompts(), [swapToHa], reason: 'the read failed');
      rig.answers = true; // it ended while the link was lost: no event
      await poll();
      await pumpEventQueue();
      expect(prompts(), isEmpty);
    });

    test('a read from before the swap was asked for does not take it away', () async {
      final rig = _WheelRig(_Wheel.waits(null));
      await start(wheelRig: rig);
      final reads = rig.reads;
      final gate = rig.gate = Completer<void>();
      final before = poll();
      rig.says = _Wheel.waits(1);
      swapEvent(1, name: 'Ha', current: 'L');
      await pumpEventQueue();
      final told = <List<RigPrompt>>[];
      c.listen(rigPromptsProvider, (_, now) => told.add(now));
      gate.complete();
      await before;
      await pumpEventQueue();
      expect(rig.reads, reads + 2, reason: 'the event had it read once more');
      expect(prompts(), [swapToHa]);
      expect(told, isEmpty, reason: 'and the question never left the screen');
    });

    test('the last event is not heard again when the link is made anew', () async {
      final rig = _WheelRig(_Wheel.waits(null));
      await start(wheelRig: rig);
      Future<void> newLink() async {
        c.read(_linkProvider.notifier).again();
        await pumpEventQueue();
      }

      rig.says = _Wheel.waits(1);
      swapEvent(1, name: 'Ha', current: 'L');
      await pumpEventQueue();
      expect(prompts(), [swapToHa]);
      rig.says = _Wheel.waits(null, current: 1); // it is in: read, not heard
      await poll();
      await pumpEventQueue();
      expect(prompts(), isEmpty);
      await newLink();
      expect(prompts(), isEmpty, reason: 'that swap is over');

      swapEvent(null, current: 'Ha');
      await pumpEventQueue();
      rig.says = _Wheel.waits(0, current: 1); // asked for: read, not heard
      await poll();
      await pumpEventQueue();
      final asked = prompts().single;
      expect(asked.slot, 0);
      await newLink();
      expect(prompts(), [asked], reason: 'the old "over" was of the last swap');
    });
  });

  group('a guider start that failed after calibration began', () {
    void fails(String? reason) => c
        .read(guideStartLateFailureProvider.notifier)
        .report(GuideStartFailed(reason));

    test("is told once in the guider's words, and goes when guiding starts", () async {
      await start();
      guider.now(GuiderRuntimeState.calibrating);
      await pumpEventQueue();
      fails('star lost');
      await pumpEventQueue();
      expect(prompts(), [
        const RigPrompt(RigPromptKind.guideStartFailed, rigWords: 'star lost'),
      ]);
      guider.now(GuiderRuntimeState.calibrating, rms: 1); // read before it failed
      await pumpEventQueue();
      expect(prompts(), hasLength(1));
      guider.now(GuiderRuntimeState.stopped);
      await pumpEventQueue();
      expect(prompts(), hasLength(1));
      guider.now(GuiderRuntimeState.guiding);
      await pumpEventQueue();
      expect(prompts(), isEmpty);
    });

    // #2438
    test('with only black in the guide camera asks about the cap, until the rig no longer does', () async {
      await start();
      fails('Is the cap still on the guide scope? The guide camera sees only black.');
      await pumpEventQueue();
      expect(prompts(), [const RigPrompt(RigPromptKind.capStillOn)]);
      expect(guiderIsRead, isTrue);
      guider.now(GuiderRuntimeState.stopped, cap: 'still_on');
      await pumpEventQueue();
      expect(prompts(), hasLength(1));
      guider.now(GuiderRuntimeState.stopped);
      await pumpEventQueue();
      expect(prompts(), isEmpty);
    });

    test('goes when the next start calibrates or settles', () async {
      await start();
      for (final next in [GuiderRuntimeState.calibrating, GuiderRuntimeState.settling]) {
        guider.now(GuiderRuntimeState.stopped);
        fails(null);
        await pumpEventQueue();
        expect(prompts(), [const RigPrompt(RigPromptKind.guideStartFailed)]);
        guider.now(next);
        await pumpEventQueue();
        expect(prompts(), isEmpty, reason: next.name);
      }
    });

    test('closed by hand, the next failure is told, also in the same words', () async {
      await start();
      for (var i = 0; i < 2; i++) {
        fails('star lost');
        await pumpEventQueue();
        expect(kinds(), [RigPromptKind.guideStartFailed]);
        close(prompts().single);
      }
    });

    test('has the guider read again for as long as it is told', () async {
      await start();
      guider.now(GuiderRuntimeState.calibrating);
      await pumpEventQueue();
      expect(guiderIsRead, isFalse);
      for (final over in [
        () => close(prompts().single),
        () => guider.now(GuiderRuntimeState.guiding),
      ]) {
        fails('star lost');
        await pumpEventQueue();
        expect(guiderIsRead, isTrue);
        over();
        await pumpEventQueue();
        expect(prompts(), isEmpty);
        expect(guiderIsRead, isFalse);
      }
    });

    test('goes when a new start is asked for', () async {
      await start();
      fails('star lost');
      await pumpEventQueue();
      c.read(guideStartLateFailureProvider.notifier).clear();
      await pumpEventQueue();
      expect(prompts(), isEmpty);
    });
  });

  // Item L — the Home question right after the mount connects saying Home.
  test('the Home question is raised once per connection and goes when the position is trusted', () async {
    await start();
    mount.pose('at_home_on_connect');
    await pumpEventQueue();
    expect(kinds(), [RigPromptKind.mountHomeOnConnect]);
    close(prompts().single);
    mount.pose('at_home_on_connect', tracking: true);
    await pumpEventQueue();
    expect(prompts(), isEmpty, reason: 'answered: no nagging on this connection');
    mount.report(EquipmentConnectionState.disconnected);
    await pumpEventQueue();
    mount.pose('at_home_on_connect');
    await pumpEventQueue();
    expect(kinds(), [RigPromptKind.mountHomeOnConnect], reason: 'a new connection asks again');
    mount.pose(null);
    await pumpEventQueue();
    expect(prompts(), isEmpty, reason: 'trusted: nothing to ask');
  });

  test('the Home question is not raised for another reason, and its Yes confirms Home', () async {
    await start();
    mount.pose('pose_jump_in_session');
    await pumpEventQueue();
    expect(prompts(), isEmpty, reason: 'only a mount that said Home as it connected');
    mount.report(EquipmentConnectionState.disconnected);
    await pumpEventQueue();
    mount.pose('at_home_on_connect');
    await pumpEventQueue();
    await c.read(rigPromptsProvider.notifier).confirmHome(prompts().single);
    expect(mount.confirms, 1);
    expect(prompts(), isEmpty);
  });
}
