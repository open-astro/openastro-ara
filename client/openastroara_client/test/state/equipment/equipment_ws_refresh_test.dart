import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openastroara/models/discovered_device.dart';
import 'package:openastroara/models/equipment_device_status.dart';
import 'package:openastroara/models/filter_wheel_status.dart';
import 'package:openastroara/models/mount_status.dart';
import 'package:openastroara/models/ws_event.dart';
import 'package:openastroara/services/equipment_device_api.dart';
import 'package:openastroara/state/equipment/filter_wheel_state.dart';
import 'package:openastroara/state/equipment/mount_state.dart';
import 'package:openastroara/state/settings/equipment_connection_state.dart';
import 'package:openastroara/state/ws/ws_providers.dart';

/// §60.9 client half — an `equipment.state_changed` WS event for THIS device
/// type triggers an immediate provider refresh (push replaces waiting out the
/// next poll tick); other types, alias events, and unknown tokens do not.
class _FakeMountApi implements EquipmentDeviceClient<MountStatus> {
  @override
  Future<void> forget() async {}
  int statusReads = 0;

  /// When set, the FIRST read blocks on this — lets a test hold build()'s
  /// initial read in flight while a WS-push refresh overtakes it.
  Completer<void>? gateFirstRead;

  /// When set, the SECOND read (an action's post-202 re-read) blocks on this.
  Completer<void>? gateSecondRead;

  /// When set, the THIRD read blocks on this.
  Completer<void>? gateThirdRead;

  @override
  Future<MountStatus?> getStatus() async {
    final call = ++statusReads;
    if (call == 1 && gateFirstRead != null) {
      await gateFirstRead!.future;
    }
    if (call == 2 && gateSecondRead != null) {
      await gateSecondRead!.future;
    }
    if (call == 3 && gateThirdRead != null) {
      await gateThirdRead!.future;
    }
    return MountStatus(
      deviceId: 'mnt-1',
      name: 'EQ6-R',
      connectionState: EquipmentConnectionState.connected,
      capabilities: null,
      // Tags which read produced the visible status, so the race test can
      // assert the fresher read's result survived.
      runtimeState: 'read-$call',
      rightAscensionHours: null,
      declinationDegrees: null,
      tracking: true,
      parked: false,
      atHome: false,
    );
  }

  @override
  Future<void> connect(DiscoveredDevice device) async {}

  @override
  Future<void> disconnect() async {}

  @override
  Future<void> command(String subpath, [Map<String, dynamic>? body]) async {}

  @override
  void close() {}
}

class _FakeWheelApi implements EquipmentDeviceClient<FilterWheelStatus> {
  int statusReads = 0;
  Completer<void>? gate;
  @override
  Future<FilterWheelStatus?> getStatus() async {
    statusReads++;
    await gate?.future;
    return null;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

WsEvent _stateChanged(
  String deviceType, {
  String type = 'equipment.state_changed',
}) => WsEvent(
  type: type,
  ts: DateTime.utc(2026, 7, 6),
  seq: 1,
  payload: {'device_type': deviceType, 'device_id': 'x', 'state': 'connected'},
);

void main() {
  group('equipment WS refresh (§60.9)', () {
    late _FakeMountApi api;
    late StreamController<WsEvent> events;
    late ProviderContainer container;

    setUp(() {
      api = _FakeMountApi();
      events = StreamController<WsEvent>.broadcast();
      container = ProviderContainer(
        overrides: [
          mountApiProvider.overrideWithValue(api),
          wsEventsProvider.overrideWith((ref) => events.stream),
        ],
      );
      addTearDown(() async {
        container.dispose();
        await events.close();
      });
    });

    Future<void> prime() async {
      // Keep the autoDispose family alive and complete the initial read.
      container.listen(mountProvider, (_, _) {});
      await container.read(mountProvider.future);
      expect(api.statusReads, 1, reason: 'the build-time read');
    }

    test(
      'a matching state_changed event triggers an immediate re-read',
      () async {
        await prime();

        events.add(_stateChanged('telescope'));
        await pumpEventQueue();

        expect(api.statusReads, 2, reason: 'push refresh, no poll wait');
      },
    );

    test('a state_changed that cannot be read reads nothing', () async {
      await prime();
      events.add(WsEvent(
        type: 'equipment.state_changed',
        ts: DateTime.utc(2026, 7, 6),
        seq: 1,
        payload: const {'device_type': 'telescope', 'state': 1},
      ));
      await pumpEventQueue();
      expect(api.statusReads, 1);
    });

    test('another device type does not refresh this provider', () async {
      await prime();

      events.add(_stateChanged('camera'));
      events.add(_stateChanged('filterwheel'));
      await pumpEventQueue();

      expect(api.statusReads, 1);
    });

    test(
      'alias events are ignored (state_changed already covered the transition)',
      () async {
        await prime();

        events.add(_stateChanged('telescope', type: 'equipment.connected'));
        events.add(_stateChanged('telescope', type: 'equipment.disconnected'));
        await pumpEventQueue();

        expect(api.statusReads, 1);
      },
    );

    test('a WS refresh landing during build()s in-flight read is not clobbered '
        'by the staler build result', () async {
      // Hold build()'s initial read open...
      api.gateFirstRead = Completer<void>();
      container.listen(mountProvider, (_, _) {});
      await pumpEventQueue();
      expect(api.statusReads, 1, reason: 'build read issued and held');

      // ...while a state transition arrives and its push refresh completes.
      events.add(_stateChanged('telescope'));
      await pumpEventQueue();
      expect(
        api.statusReads,
        2,
        reason: 'the WS refresh read ran to completion',
      );

      // The stale build read then resolves — it must NOT overwrite the fresher
      // refresh result (latest-issued read wins).
      api.gateFirstRead!.complete();
      final settled = await container.read(mountProvider.future);
      expect(
        settled!.runtimeState,
        'read-2',
        reason: 'the pre-transition build read would silently revert the panel',
      );
    });

    test('a push during an action\'s re-read is replayed once it ends', () async {
      // The daemon pushes Connected before it has read the device's details,
      // then pushes again once they are cached. The second push can land while
      // the connect's own re-read is in flight — dropping it left the card on
      // detail-less status until the 15 s liveness poll.
      await prime();
      api.gateSecondRead = Completer<void>();
      final action = container.read(mountProvider.notifier).reconnect();
      await pumpEventQueue();
      expect(api.statusReads, 2, reason: 'the post-202 re-read is held');

      events.add(_stateChanged('telescope'));
      await pumpEventQueue();
      expect(api.statusReads, 2, reason: 'no overlapping read');

      api.gateSecondRead!.complete();
      await action;
      await pumpEventQueue();
      expect(api.statusReads, 3, reason: 'the held push re-reads at once');
    });

    test('a push during a push-driven read is replayed once it ends', () async {
      // The first Connected push starts a refresh; the details-ready push can
      // land while that read is still in flight and must not be dropped.
      await prime();
      api.gateSecondRead = Completer<void>();
      events.add(_stateChanged('telescope'));
      await pumpEventQueue();
      expect(api.statusReads, 2, reason: 'the first push read is held');

      events.add(_stateChanged('telescope'));
      await pumpEventQueue();
      expect(api.statusReads, 2, reason: 'no overlapping read');

      api.gateSecondRead!.complete();
      await pumpEventQueue();
      expect(api.statusReads, 3, reason: 'the held push re-reads at once');
    });

    test('a push held across a manual read and an action survives both', () async {
      // A poll read is in flight when the user connects; the details-ready
      // push lands while both reads are. The poll read ending first must not
      // spend the held push on a refresh() that the action's guard drops.
      await prime();
      api.gateSecondRead = Completer<void>();
      api.gateThirdRead = Completer<void>();
      final notifier = container.read(mountProvider.notifier);
      final manual = notifier.refresh();
      await pumpEventQueue();
      final action = notifier.reconnect();
      await pumpEventQueue();
      expect(api.statusReads, 3, reason: 'manual read and action re-read held');

      events.add(_stateChanged('telescope'));
      await pumpEventQueue();
      api.gateSecondRead!.complete();
      await manual;
      await pumpEventQueue();
      expect(api.statusReads, 3, reason: 'still held while the action reads');

      api.gateThirdRead!.complete();
      await action;
      await pumpEventQueue();
      expect(api.statusReads, 4, reason: 'replayed once the action ends');
    });

    test('a hand swap reads the wheel again, also when a read was on its way', () async {
      final wheel = _FakeWheelApi();
      final c = ProviderContainer(
        overrides: [
          mountApiProvider.overrideWithValue(api),
          filterWheelApiProvider.overrideWithValue(wheel),
          wsEventsProvider.overrideWith((ref) => events.stream),
        ],
      );
      addTearDown(c.dispose);
      c.listen(mountProvider, (_, _) {});
      c.listen(filterWheelProvider, (_, _) {});
      await pumpEventQueue();
      expect(wheel.statusReads, 1);
      void swap() => events.add(
        _stateChanged(
          'filterwheel',
          type: 'equipment.filter_wheel.manual_swap',
        ),
      );
      swap();
      await pumpEventQueue();
      expect(wheel.statusReads, 2);
      wheel.gate = Completer<void>();
      swap();
      await pumpEventQueue();
      swap();
      await pumpEventQueue();
      expect(wheel.statusReads, 3, reason: 'one read at a time');
      wheel.gate!.complete();
      await pumpEventQueue();
      expect(wheel.statusReads, 4);
      expect(api.statusReads, 1, reason: 'no matter of the mount');
    });

    test(
      'an unknown device_type token from a newer daemon is ignored',
      () async {
        await prime();

        events.add(_stateChanged('hyperdrive'));
        await pumpEventQueue();

        expect(api.statusReads, 1);
      },
    );
  });

  group('DiscoveredDevice.tryParseDeviceType', () {
    test(
      'maps every wire token including the equipment-event flatdevice form',
      () {
        expect(
          DiscoveredDevice.tryParseDeviceType('telescope'),
          EquipmentDeviceType.mount,
        );
        expect(
          DiscoveredDevice.tryParseDeviceType('filterwheel'),
          EquipmentDeviceType.filterWheel,
        );
        expect(
          DiscoveredDevice.tryParseDeviceType('safetymonitor'),
          EquipmentDeviceType.safetyMonitor,
        );
        expect(
          DiscoveredDevice.tryParseDeviceType('flatdevice'),
          EquipmentDeviceType.flatPanel,
        );
        expect(
          DiscoveredDevice.tryParseDeviceType('observingconditions'),
          EquipmentDeviceType.weather,
        );
        expect(
          DiscoveredDevice.tryParseDeviceType('switch'),
          EquipmentDeviceType.switchDevice,
        );
      },
    );

    test('unknown or null tokens return null instead of asserting', () {
      expect(DiscoveredDevice.tryParseDeviceType('hyperdrive'), isNull);
      expect(DiscoveredDevice.tryParseDeviceType(null), isNull);
      expect(DiscoveredDevice.tryParseDeviceType(''), isNull);
    });
  });
}
