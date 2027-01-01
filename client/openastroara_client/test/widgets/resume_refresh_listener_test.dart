import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openastroara/models/discovered_device.dart';
import 'package:openastroara/models/focuser_status.dart';
import 'package:openastroara/models/guider_status.dart';
import 'package:openastroara/models/rotator_status.dart';
import 'package:openastroara/models/switch_device.dart';
import 'package:openastroara/services/equipment_device_api.dart';
import 'package:openastroara/services/guider_api.dart';
import 'package:openastroara/services/switch_api.dart';
import 'package:openastroara/services/ws_event_stream.dart'
    show WsConnectionState;
import 'package:openastroara/state/alarm/safety_alarm_state.dart';
import 'package:openastroara/state/equipment/awaited_answers.dart';
import 'package:openastroara/state/equipment/focuser_state.dart';
import 'package:openastroara/state/equipment/rotator_state.dart';
import 'package:openastroara/state/equipment/switch_state.dart';
import 'package:openastroara/state/guider/guider_state.dart';
import 'package:openastroara/state/ws/ws_providers.dart';
import 'package:openastroara/widgets/resume_refresh_listener.dart';

/// Counts status reads; no device connected (null), so no poll is armed.
class _CountingApi<T> implements EquipmentDeviceClient<T> {
  int reads = 0;
  @override
  Future<T?> getStatus() async {
    reads++;
    return null;
  }

  @override
  Future<void> connect(DiscoveredDevice device) async {}
  @override
  Future<void> disconnect() async {}
  @override
  Future<void> forget() async {}
  @override
  Future<void> command(String subpath, [Map<String, dynamic>? body]) async {}
  @override
  void close() {}
}

class _Switches implements SwitchClient {
  int reads = 0;
  @override
  Future<List<SwitchDevice>> getAll() async {
    reads++;
    return const [];
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Guider implements GuiderClient {
  int reads = 0;
  @override
  Future<GuiderStatus?> getStatus() async {
    reads++;
    return null;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _CountingSafety extends SafetyAlarmController {
  int reads = 0;
  @override
  SafetyAlarmState build() => const SafetyAlarmState();
  @override
  Future<void> readFromRig() async => reads++;
}

void main() {
  testWidgets('a resume re-reads the REST snapshot, and tells a sleep from a '
      'window that was behind another', (tester) async {
    final log = <String>[];
    late final ProviderContainer container;
    container = ProviderContainer(
      overrides: [
        rigSnapshotRefreshProvider.overrideWithValue(({bool slept = true}) async {
          log.add(slept ? 'refresh after a sleep' : 'refresh');
        }),
      ],
    );
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(
          home: ResumeRefreshListener(child: SizedBox.shrink()),
        ),
      ),
    );
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    log.clear();

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    expect(log, isEmpty, reason: 'going to the background reads nothing');
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    expect(log, ['refresh after a sleep']);

    log.clear();
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    expect(log, ['refresh']);
  });

  testWidgets(
    'a resume re-reads the equipment the app holds and nothing it does not',
    (tester) async {
      final rotator = _CountingApi<RotatorStatus>();
      final focuser = _CountingApi<FocuserStatus>();
      final container = ProviderContainer(
        overrides: [
          wsEventsProvider.overrideWith((ref) => const Stream.empty()),
          rotatorApiProvider.overrideWithValue(rotator),
          focuserApiProvider.overrideWithValue(focuser),
        ],
      );
      addTearDown(container.dispose);
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const MaterialApp(
            home: ResumeRefreshListener(child: SizedBox.shrink()),
          ),
        ),
      );
      // The rotator is on screen (built); the focuser never was.
      container.listen(rotatorProvider, (_, _) {});
      await tester.runAsync(() => container.read(rotatorProvider.future));
      expect(rotator.reads, 1);

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      expect(rotator.reads, 2);
      expect(focuser.reads, 0);
    },
  );

  testWidgets('a window that gets the focus again and again reads once in 5 s, '
      'unless the app slept or the link was lost', (tester) async {
    final rotator = _CountingApi<RotatorStatus>();
    final safety = _CountingSafety();
    final link = StreamController<WsConnectionState>.broadcast();
    addTearDown(link.close);
    final container = ProviderContainer(
      overrides: [
        wsEventsProvider.overrideWith((ref) => const Stream.empty()),
        wsConnectionStateProvider.overrideWith((ref) => link.stream),
        rotatorApiProvider.overrideWithValue(rotator),
        safetyAlarmProvider.overrideWith(() => safety),
      ],
    );
    addTearDown(container.dispose);
    container.listen(rotatorProvider, (_, _) {});
    container.read(safetyAlarmProvider);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(
          home: ResumeRefreshListener(child: SizedBox.shrink()),
        ),
      ),
    );
    Future<void> away(AppLifecycleState how) async {
      tester.binding.handleAppLifecycleStateChanged(how);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
    }

    link.add(WsConnectionState.connected);
    await tester.pump();
    await away(AppLifecycleState.inactive);
    rotator.reads = safety.reads = 0;
    await away(AppLifecycleState.inactive);
    expect(rotator.reads, 0);
    expect(safety.reads, 1, reason: 'the safety is read each time');
    await away(AppLifecycleState.paused);
    expect(rotator.reads, 1, reason: 'it slept');
    link.add(WsConnectionState.reconnecting);
    await tester.pump();
    link.add(WsConnectionState.connected);
    // The device reads itself when the link returns.
    for (var i = 0; i < 10; i++) {
      await tester.pump();
    }
    rotator.reads = 0;
    await away(AppLifecycleState.inactive);
    expect(rotator.reads, 1, reason: 'the link was lost');
    await tester.pump(const Duration(seconds: 6));
    await away(AppLifecycleState.inactive);
    expect(rotator.reads, 2);
  });

  testWidgets('a device that no screen showed when the link came back is read when one does', (
    tester,
  ) async {
    final rotator = _CountingApi<RotatorStatus>();
    final switches = _Switches();
    final guider = _Guider();
    final link = StreamController<WsConnectionState>.broadcast();
    addTearDown(link.close);
    final container = ProviderContainer(
      overrides: [
        wsEventsProvider.overrideWith((ref) => const Stream.empty()),
        wsConnectionStateProvider.overrideWith((ref) => link.stream),
        rotatorApiProvider.overrideWithValue(rotator),
        switchApiProvider.overrideWithValue(switches),
        guiderApiProvider.overrideWithValue(guider),
      ],
    );
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(
          home: ResumeRefreshListener(child: SizedBox.shrink()),
        ),
      ),
    );
    List<ProviderSubscription<Object?>> show() => [
      container.listen(rotatorProvider, (_, _) {}),
      container.listen(switchListProvider, (_, _) {}),
      container.listen(guiderStatusProvider, (_, _) {}),
    ];
    Future<void> settle() async {
      for (var i = 0; i < 10; i++) {
        await tester.pump();
      }
    }

    link.add(WsConnectionState.connected);
    final shown = show();
    await settle();
    expect(container.read(awaitedAnswersProvider), isEmpty);
    final before = (rotator.reads, switches.reads, guider.reads);
    for (final s in shown) {
      s.close();
    }
    link.add(WsConnectionState.reconnecting);
    await settle();
    link.add(WsConnectionState.connected);
    await settle();
    show();
    await settle();
    expect(container.read(awaitedAnswersProvider), isEmpty);
    expect(rotator.reads, greaterThan(before.$1));
    expect(switches.reads, greaterThan(before.$2));
    expect(guider.reads, greaterThan(before.$3));
  });
}
