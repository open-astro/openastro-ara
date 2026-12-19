import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:openastroara/models/camera_status.dart';
import 'package:openastroara/models/equipment_device_status.dart';
import 'package:openastroara/models/mount_status.dart';
import 'package:openastroara/models/sequence/sequence_summary.dart';
import 'package:openastroara/models/switch_device.dart';
import 'package:openastroara/services/sequence_api.dart';
import 'package:openastroara/services/ws_event_stream.dart';
import 'package:openastroara/state/diagnostics/diagnostics_state.dart';
import 'package:openastroara/state/equipment/camera_state.dart';
import 'package:openastroara/state/equipment/mount_state.dart';
import 'package:openastroara/state/equipment/switch_state.dart';
import 'package:openastroara/state/plan_edit_lost_state.dart';
import 'package:openastroara/state/rig_prompts_state.dart';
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

void main() {
  late _Diagnostics diagnostics;
  late _Camera camera;
  late _Mount mount;
  late _Run run;
  late _Runs runs;
  late _Api api;
  late ProviderContainer c;

  Future<void> start({
    Set<String> open = const {},
    Future<List<SwitchDevice>>? switches,
  }) async {
    diagnostics = _Diagnostics(open);
    camera = _Camera();
    mount = _Mount();
    run = _Run();
    runs = _Runs();
    api = _Api();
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
      ],
    );
    addTearDown(c.dispose);
    c.listen(rigPromptsProvider, (_, _) {});
    await pumpEventQueue();
  }

  List<RigPrompt> prompts() => c.read(rigPromptsProvider);
  List<RigPromptKind> kinds() => [for (final p in prompts()) p.kind];
  void close(RigPrompt p) => c.read(rigPromptsProvider.notifier).close(p);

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
