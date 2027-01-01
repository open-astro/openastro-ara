import 'dart:async';

import 'package:clock/clock.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/equipment_device_status.dart';
import '../state/alarm/safety_alarm_state.dart';
import '../state/diagnostics/diagnostics_state.dart';
import '../state/equipment/awaited_answers.dart';
import '../state/equipment/camera_state.dart';
import '../state/equipment/dome_state.dart';
import '../state/equipment/equipment_device_state.dart';
import '../state/equipment/filter_wheel_state.dart';
import '../state/equipment/flat_panel_state.dart';
import '../state/equipment/focuser_state.dart';
import '../state/equipment/mount_state.dart';
import '../state/equipment/rotator_state.dart';
import '../state/equipment/safety_monitor_state.dart';
import '../state/equipment/switch_state.dart';
import '../state/equipment/weather_state.dart';
import '../state/faults/faults_state.dart';
import '../state/guider/guide_darks_state.dart';
import '../state/guider/guider_build_activity_state.dart';
import '../state/guider/guider_state.dart';
import '../state/imaging/newest_frame_state.dart';
import '../state/notifications/notifications_state.dart';
import '../state/polar_align/polar_align_state.dart';
import '../state/sequencer/sequence_list_state.dart';
import '../state/settings/equipment_connection_state.dart'
    show EquipmentDeviceType;
import '../state/ws/ws_providers.dart';

/// A window that only lost the focus, with its link up, was read this recently:
/// its next return reads the safety alone.
const _fresh = Duration(seconds: 5);

/// The devices with one status each. The switches and the guider read theirs
/// their own way.
final _devices =
    <
      EquipmentDeviceType,
      AsyncNotifierProvider<
        EquipmentDeviceNotifier<EquipmentDeviceStatus>,
        EquipmentDeviceStatus?
      >
    >{
      EquipmentDeviceType.camera: cameraStatusProvider,
      EquipmentDeviceType.mount: mountProvider,
      EquipmentDeviceType.focuser: focuserProvider,
      EquipmentDeviceType.filterWheel: filterWheelProvider,
      EquipmentDeviceType.rotator: rotatorProvider,
      EquipmentDeviceType.dome: domeProvider,
      EquipmentDeviceType.flatPanel: flatPanelProvider,
      EquipmentDeviceType.weather: weatherProvider,
      EquipmentDeviceType.safetyMonitor: safetyMonitorProvider,
    };

/// §41.3 — the app's socket can sleep while it is away, so what was last shown
/// may be stale. Reads what the app holds of the rig once more: its equipment,
/// what runs, and what is known by events alone (#2502). It only reads.
/// [slept]: the app was out of sight, not only without the focus.
/// Overridable in tests.
final rigSnapshotRefreshProvider =
    Provider<Future<void> Function({bool slept})>((ref) {
  DateTime? lastRead;
  ref.listen(serverLinkUpProvider, (_, up) {
    if (!up) lastRead = null;
  });
  return ({bool slept = true}) async {
    final reads = <Future<void>>[];
    // Only providers already built: a snapshot of what the screen holds.
    void again(bool exists, Future<void> Function() refresh) {
      if (exists) reads.add(refresh().catchError((Object _) {}));
    }

    again(
      ref.read(safetyAlarmProvider.exists),
      () => ref.read(safetyAlarmProvider.notifier).readFromRig(),
    );
    final now = clock.now();
    final since = lastRead == null ? null : now.difference(lastRead!);
    if (!slept && since != null && !since.isNegative && since < _fresh) {
      await Future.wait(reads);
      return;
    }
    lastRead = now;
    again(
      ref.read(activeFaultsProvider.exists),
      () => ref.read(activeFaultsProvider.notifier).readFromRig(),
    );
    again(
      ref.read(diagnosticsStateProvider.exists),
      () => ref.read(diagnosticsStateProvider.notifier).readFromRig(),
    );
    again(
      ref.read(newestFrameProvider.exists),
      () => ref.read(newestFrameProvider.notifier).readFromRig(),
    );
    again(
      ref.read(guiderBuildActivityProvider.exists),
      () => ref.read(guiderBuildActivityProvider.notifier).readFromRig(),
    );
    again(
      ref.read(guideDarksProvider.exists),
      () => ref.read(guideDarksProvider.notifier).refresh(),
    );
    // After a sleep a read under way is from before: this one starts now.
    for (final device in _devices.values) {
      again(
        ref.read(device.exists),
        () => slept
            ? ref.read(device.notifier).refreshNow()
            : ref.read(device.notifier).refresh(),
      );
    }
    again(
      ref.read(switchListProvider.exists),
      () => ref
          .read(switchListProvider.notifier)
          .refresh(slept ? ref.read(switchApiProvider) : null),
    );
    again(
      ref.read(guiderStatusProvider.exists),
      () => ref
          .read(guiderStatusProvider.notifier)
          .refresh(slept ? ref.read(guiderApiProvider) : null),
    );
    again(
      ref.read(notificationInboxProvider.exists),
      () => ref.read(notificationInboxProvider.notifier).refresh(),
    );
    again(
      ref.read(polarAlignLiveProvider.exists),
      () => ref.read(polarAlignLiveProvider.notifier).hydrate(),
    );
    again(
      ref.read(rigRunsProvider.exists),
      () => ref.read(rigRunsProvider.notifier).refresh(keep: !slept),
    );
    again(
      ref.read(sequenceRunStateProvider.exists),
      () => ref.read(sequenceRunStateProvider.notifier).refresh(),
    );
    await Future.wait(reads);
  };
});

/// §41.3 — on `AppLifecycleState.resumed`, on every device, refresh the rig
/// state from the REST snapshot. At the root of the app, over the shells, so
/// the safety alarm is read too where no shell shows.
class ResumeRefreshListener extends ConsumerStatefulWidget {
  const ResumeRefreshListener({super.key, required this.child});

  final Widget child;

  @override
  ConsumerState<ResumeRefreshListener> createState() =>
      _ResumeRefreshListenerState();
}

class _ResumeRefreshListenerState
    extends ConsumerState<ResumeRefreshListener>
    with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    // Each device reads itself when the link is back.
    ref.listenManual(serverLinkUpProvider, (was, up) {
      if (was == false && up) _expectAnswers();
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  /// The app was out of sight since it was last in front. A window that only
  /// lost the focus keeps its link.
  bool _slept = false;

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    switch (state) {
      case AppLifecycleState.resumed:
        if (_slept) _expectAnswers();
        unawaited(ref.read(rigSnapshotRefreshProvider)(slept: _slept));
        _slept = false;
      case AppLifecycleState.inactive:
        break;
      case AppLifecycleState.hidden ||
          AppLifecycleState.paused ||
          AppLifecycleState.detached:
        _slept = true;
    }
  }

  /// What the app holds of each device is old until that device answers.
  void _expectAnswers() => ref.read(awaitedAnswersProvider.notifier).expect({
    for (final MapEntry(key: type, value: device) in _devices.entries)
      if (ref.read(device.exists)) device: type,
    if (ref.read(switchListProvider.exists))
      switchListProvider: EquipmentDeviceType.switchDevice,
    if (ref.read(guiderStatusProvider.exists))
      guiderStatusProvider: EquipmentDeviceType.guider,
  });

  @override
  Widget build(BuildContext context) => widget.child;
}
