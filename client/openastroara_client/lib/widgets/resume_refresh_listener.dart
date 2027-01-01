import 'dart:async';

import 'package:clock/clock.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../state/alarm/safety_alarm_state.dart';
import '../state/diagnostics/diagnostics_state.dart';
import '../state/equipment/camera_state.dart';
import '../state/equipment/dome_state.dart';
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
import '../state/imaging/newest_frame_state.dart';
import '../state/notifications/notifications_state.dart';
import '../state/polar_align/polar_align_state.dart';
import '../state/sequencer/sequence_list_state.dart';
import '../state/ws/ws_providers.dart';

/// A window that only lost the focus, with its link up, was read this recently:
/// its next return reads the safety alone.
const _fresh = Duration(seconds: 5);

/// §41.3 — the app's socket can sleep while it is away, so what was last shown
/// may be stale. Reads what the app holds of the rig once more: its equipment,
/// what runs, and what is known by events alone (#2502). It only reads.
/// [slept]: the app was out of sight, not only behind another window.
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
    again(
      ref.read(cameraStatusProvider.exists),
      () => ref.read(cameraStatusProvider.notifier).refresh(),
    );
    again(
      ref.read(mountProvider.exists),
      () => ref.read(mountProvider.notifier).refresh(),
    );
    again(
      ref.read(focuserProvider.exists),
      () => ref.read(focuserProvider.notifier).refresh(),
    );
    again(
      ref.read(filterWheelProvider.exists),
      () => ref.read(filterWheelProvider.notifier).refresh(),
    );
    again(
      ref.read(rotatorProvider.exists),
      () => ref.read(rotatorProvider.notifier).refresh(),
    );
    again(
      ref.read(domeProvider.exists),
      () => ref.read(domeProvider.notifier).refresh(),
    );
    again(
      ref.read(flatPanelProvider.exists),
      () => ref.read(flatPanelProvider.notifier).refresh(),
    );
    again(
      ref.read(switchListProvider.exists),
      () => ref.read(switchListProvider.notifier).refresh(),
    );
    again(
      ref.read(weatherProvider.exists),
      () => ref.read(weatherProvider.notifier).refresh(),
    );
    again(
      ref.read(safetyMonitorProvider.exists),
      () => ref.read(safetyMonitorProvider.notifier).refresh(),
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

/// True from the app's return to the foreground until the snapshot read lands.
/// No widget reads it yet: a reading is to count as old until then in a later
/// change (#2502, "nothing stale is shown").
final rigResumingProvider = NotifierProvider<_ResumingNotifier, bool>(
  _ResumingNotifier.new,
);

class _ResumingNotifier extends Notifier<bool> {
  @override
  bool build() => false;
  void set(bool v) {
    if (ref.mounted) state = v;
  }
}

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
        unawaited(_refresh(slept: _slept));
        _slept = false;
      case AppLifecycleState.inactive:
        break;
      case AppLifecycleState.hidden ||
          AppLifecycleState.paused ||
          AppLifecycleState.detached:
        _slept = true;
    }
  }

  Future<void> _refresh({required bool slept}) async {
    final resuming = ref.read(rigResumingProvider.notifier)..set(true);
    try {
      await ref.read(rigSnapshotRefreshProvider)(slept: slept);
    } finally {
      resuming.set(false);
    }
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
