import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/camera_status.dart';
import '../models/equipment_device_status.dart';
import '../models/filter_wheel_status.dart';
import '../models/guider_status.dart';
import '../models/mount_status.dart';
import '../models/sequence/sequence_summary.dart';
import '../models/server.dart';
import '../models/switch_device.dart';
import '../models/ws_event_types.dart';
import '../services/guider_api.dart' show GuideStartFailed;
import '../services/mount_pose_reason.dart';
import 'diagnostics/diagnostics_state.dart';
import 'equipment/camera_state.dart';
import 'equipment/dome_state.dart';
import 'equipment/equipment_device_state.dart';
import 'equipment/filter_wheel_state.dart';
import 'equipment/flat_panel_state.dart';
import 'equipment/focuser_state.dart';
import 'equipment/mount_state.dart';
import 'equipment/rotator_state.dart';
import 'equipment/safety_monitor_state.dart';
import 'equipment/switch_state.dart';
import 'equipment/weather_state.dart';
import 'guider/guider_state.dart';
import 'imaging/live_view_state.dart';
import 'plan_edit_lost_state.dart';
import 'saved_server_state.dart';
import 'sequencer/sequence_editor_state.dart';
import 'sequencer/sequence_list_state.dart';
import 'server_state.dart' show sameRig;
import 'settings/equipment_connection_state.dart' show EquipmentDeviceType;
import 'simple_calibration_state.dart' show simpleCalibrationRunStateProvider;
import 'ws/ws_providers.dart';

/// What the rig's live state asks or tells the person (#1846, ADR 0021).
/// Both looks show every kind (ADR 0027), Simple Mode as a pill and the full UI
/// as a dialog.
enum RigPromptKind {
  /// #1564 — stars swell at high humidity.
  dew,

  /// #2076 — a cooler the rig switched on takes no power (no 12 V).
  coolerNotResponding,

  /// #1716 — the guider fell back to its earlier calibration.
  guiderCalibrationFailed,

  /// #2438 — guiding did not start, and the guide camera sees only black: is
  /// the cap from the guide darks still on?
  capStillOn,

  /// #1756 — a start of the guider that failed after it began to calibrate.
  guideStartFailed,

  /// #2502 — the rig ended Live View by itself.
  liveViewStopped,

  /// #1298 — the wheel waits for the person to put a filter in by hand, and a
  /// run may wait with it.
  filterSwap,

  /// #1559 — a device of the profile went into error.
  deviceFailed,

  /// #1563 — a run is paused until somebody presses Resume.
  runWaits,

  /// #2344 — a run waits before the first frame of a target: the camera is not
  /// at the angle in the plan, and no rotator can turn it.
  turnCamera,

  /// Another device took the target being edited here off the list of the
  /// night, so the edit closed.
  planTargetGone,

  /// Item L — the mount said Home as soon as it connected (its position is
  /// unverified): asked once per connection, so the person answers before
  /// they press Start. Shown as a banner in both looks
  /// (`MountHomeConnectBanner`), never as the dialog or a pill; to drop it,
  /// remove this kind, [RigPromptsNotifier.confirmHome] and that banner.
  mountHomeOnConnect,

  /// #2467 — Emergency Stop was pressed while this app had no link. It is over,
  /// so no alarm rings for it, but nobody here has seen it: it stays until the
  /// person closes it.
  emergencyStopMissed,
}

/// One open Prompt: its facts, and no sentence of the app's. The look that
/// shows it words the kind and names the buttons.
@immutable
class RigPrompt {
  const RigPrompt(
    this.kind, {
    this.device,
    this.sequenceId,
    this.rigWords,
    this.target,
    this.slot,
    this.current,
    this.switchUp = false,
    this.turn,
    this.at,
  });

  final RigPromptKind kind;

  /// [RigPromptKind.deviceFailed]: which one.
  /// [RigPromptKind.liveViewStopped]: the camera, when it is not there.
  final EquipmentDeviceType? device;

  /// [RigPromptKind.runWaits] and [RigPromptKind.turnCamera]: which run.
  /// [rigWords] of the first: what the rig says it waits for
  /// (the plan's own text, or why the rig paused); null when it says nothing.
  /// [RigPromptKind.guideStartFailed]: the guider's own reason, or null.
  final String? sequenceId;
  final String? rigWords;

  /// [RigPromptKind.planTargetGone]: its name on the list.
  /// [RigPromptKind.filterSwap]: the filter to put in; null when the rig
  /// gives no name.
  final String? target;

  /// [RigPromptKind.filterSwap]: the slot to put in, and the filter that is in
  /// now (null when that is not known).
  final int? slot;
  final String? current;

  /// [RigPromptKind.dew]: a switch box is connected, which may feed the dew
  /// heaters.
  final bool switchUp;

  /// [RigPromptKind.turnCamera]: for which target, and how far.
  final CameraTurnInfo? turn;

  /// [RigPromptKind.emergencyStopMissed]: when, on the rig's clock.
  final DateTime? at;

  @override
  bool operator ==(Object other) =>
      other is RigPrompt &&
      other.kind == kind &&
      other.device == device &&
      other.sequenceId == sequenceId &&
      other.rigWords == rigWords &&
      other.target == target &&
      other.slot == slot &&
      other.current == current &&
      other.switchUp == switchUp &&
      other.turn == turn &&
      other.at == at;

  @override
  int get hashCode => Object.hash(
    kind,
    device,
    sequenceId,
    rigWords,
    target,
    slot,
    current,
    switchUp,
    turn,
    at,
  );
}

/// The open Prompts, oldest first: when one is raised, which two are the same,
/// when one goes by itself, and what its buttons do. One closed by hand stays
/// closed until its cause ends and comes back.
class RigPromptsNotifier extends Notifier<List<RigPrompt>> {
  static const _dew = 'dew_formation';
  static const _calibration = 'guider.calibration.failed';

  /// The diagnostics open at the last look: a Prompt is raised when one opens.
  var _diagnostics = const <String>{};
  bool _coolerOff = false;

  /// The rig that the open Prompts are of, also while the app is on none.
  AraServer? _rig;

  RigPrompt? _waiting;

  /// The hand swap the wheel waits for, open or closed by hand.
  RigPrompt? _swap;

  /// A waiting run nobody picked, which the rig's list of runs told of, and
  /// its state once read: the list has no words.
  String? _unpickedId;
  SequenceRunStateInfo? _unpicked;

  /// The link dropped while it waited: read again once the rig answers.
  bool _unpickedStale = false;

  final _reconnect = <EquipmentDeviceType, Future<bool> Function()>{};

  /// The guider is read now and then while [RigPromptKind.guideStartFailed] is
  /// open: a plan that starts guiding pushes nothing.
  ProviderSubscription<void>? _guiderReads;

  /// [RigPromptKind.mountHomeOnConnect] was raised on this connection.
  bool _homeAsked = false;

  @override
  List<RigPrompt> build() {
    final server = ref.watch(activeServerProvider);
    final moved = switch ((_rig, server)) {
      (final from?, final to?) => !sameRig(from, to),
      _ => false,
    };
    _rig = server ?? _rig;
    _diagnostics = const {};
    _coolerOff = false;
    _waiting = null;
    _swap = null;
    _unpickedId = null;
    _unpicked = null;
    _unpickedStale = false;
    _homeAsked = false;
    ref.listen(diagnosticsStateProvider, (_, next) => _onDiagnostics(next));
    ref.listen(mountProvider, (_, next) => _onMountPose(next.value));
    ref.listen(cameraStatusProvider, (_, next) => _onCooler(next.value));
    ref.listen(sequenceRunStateProvider, (_, _) => _onRuns());
    ref.listen(simpleCalibrationRunStateProvider, (_, _) => _onRuns());
    ref.listen(rigRunsProvider, (_, _) => _onRuns());
    ref.listen(planEditLostProvider, (_, target) => _onPlanEdit(target));
    ref.listen(filterWheelProvider, (_, next) => _onWheel(next));
    ref.listen(
      filterWheelReadsProvider,
      (_, _) => _onWheel(ref.read(filterWheelProvider)),
    );
    ref.listen(wsEventsProvider, (_, next) {
      // Not `value`: a link made anew still carries the last event.
      final event = next.asData?.value;
      if (event?.type == WsEventTypes.filterWheelManualSwap) {
        _onSwapEvent(event!.payloadAs(FilterWheelManualSwapPayload.fromJson));
      }
    });
    ref.listen(guideStartLateFailureProvider, (_, f) => _onGuideStart(f));
    ref.listen(guiderStatusProvider, _onGuider);
    ref.listen(liveViewEndedProvider, (_, ended) => _onLiveView(ended));
    _guiderReads = null;
    listenSelf((_, now) => _readGuider(now));
    _watchDevice(EquipmentDeviceType.camera, cameraStatusProvider);
    _watchDevice(EquipmentDeviceType.mount, mountProvider);
    _watchDevice(EquipmentDeviceType.focuser, focuserProvider);
    _watchDevice(EquipmentDeviceType.filterWheel, filterWheelProvider);
    _watchDevice(EquipmentDeviceType.rotator, rotatorProvider);
    _watchDevice(EquipmentDeviceType.flatPanel, flatPanelProvider);
    _watchDevice(EquipmentDeviceType.dome, domeProvider);
    _watchDevice(EquipmentDeviceType.weather, weatherProvider);
    _watchDevice(EquipmentDeviceType.safetyMonitor, safetyMonitorProvider);
    // What was true before anybody asked.
    scheduleMicrotask(() {
      if (!ref.mounted) return;
      _onDiagnostics(ref.read(diagnosticsStateProvider));
      _onCooler(ref.read(cameraStatusProvider).value);
      _onRuns();
      _onPlanEdit(ref.read(planEditLostProvider));
      _onWheel(ref.read(filterWheelProvider));
      _onMountPose(ref.read(mountProvider).value);
    });
    // The rig says the rest again; a missed stop it sends once.
    return [
      if (!moved)
        for (final p in stateOrNull ?? const <RigPrompt>[])
          if (p.kind == RigPromptKind.emergencyStopMissed) p,
    ];
  }

  void _raise(RigPrompt prompt) {
    if (!state.contains(prompt)) state = [...state, prompt];
  }

  void _withdraw(bool Function(RigPrompt p) over) {
    if (state.any(over)) {
      state = [
        for (final p in state)
          if (!over(p)) p,
      ];
    }
  }

  void _withdrawKind(RigPromptKind kind) => _withdraw((p) => p.kind == kind);

  void _onDiagnostics(DiagnosticsSnapshot now) {
    final before = _diagnostics;
    _diagnostics = now.openTypes;
    bool opened(String type) =>
        now.openTypes.contains(type) && !before.contains(type);
    if (opened(_calibration)) {
      _raise(const RigPrompt(RigPromptKind.guiderCalibrationFailed));
    } else if (!now.openTypes.contains(_calibration)) {
      _withdrawKind(RigPromptKind.guiderCalibrationFailed);
    }
    if (opened(_dew)) {
      unawaited(_raiseDew());
    } else if (!now.openTypes.contains(_dew)) {
      _withdrawKind(RigPromptKind.dew);
    }
  }

  Future<void> _raiseDew() async {
    // Awaited: at startup the list may not have loaded yet.
    final devices = await ref
        .read(switchListProvider.future)
        .catchError((Object _) => const <SwitchDevice>[]);
    // Dew may have cleared during the wait.
    if (!ref.mounted || !_diagnostics.contains(_dew)) return;
    _raise(
      RigPrompt(
        RigPromptKind.dew,
        switchUp: devices.any(
          (d) => d.connectionState == SwitchConnectionState.connected,
        ),
      ),
    );
  }

  void _onCooler(CameraStatus? camera) {
    final off =
        camera != null &&
        camera.connectionState == EquipmentConnectionState.connected &&
        camera.coolerNotResponding;
    if (off == _coolerOff) return;
    _coolerOff = off;
    off
        ? _raise(const RigPrompt(RigPromptKind.coolerNotResponding))
        : _withdrawKind(RigPromptKind.coolerNotResponding);
  }

  void _onPlanEdit(String? lost) {
    _withdrawKind(RigPromptKind.planTargetGone);
    if (lost != null) {
      _raise(RigPrompt(RigPromptKind.planTargetGone, target: lost));
    }
  }

  void _watchDevice<T extends EquipmentDeviceStatus>(
    EquipmentDeviceType device,
    AsyncNotifierProvider<EquipmentDeviceNotifier<T>, T?> provider,
  ) {
    _reconnect[device] = () => ref.read(provider.notifier).reconnect();
    ref.listen(provider, (previous, next) {
      final was = previous?.value?.connectionState;
      final now = next.value?.connectionState;
      // #1901 — a device the rig waits for has not failed. A wait ends in error
      // only when somebody's own connect failed.
      if (now == EquipmentConnectionState.error && was != now) {
        _raise(RigPrompt(RigPromptKind.deviceFailed, device: device));
      } else if (now == EquipmentConnectionState.connected ||
          now == EquipmentConnectionState.waiting) {
        _withdraw(
          (p) => p.kind == RigPromptKind.deviceFailed && p.device == device,
        );
      }
    });
  }

  /// The read decides, whatever the last event said: an event can come late or
  /// get lost.
  void _onWheel(AsyncValue<FilterWheelStatus?> read) {
    // Asked before the event: the read that follows it decides.
    if (ref.read(filterWheelProvider.notifier).readsAgain) return;
    // A wheel that cannot be read may still wait.
    if (read case AsyncData(value: final wheel)) {
      _onSwap(
        wheel != null && wheel.manual && wheel.isAwaitingUser
            ? _swapTo(
                wheel.pendingSlot!,
                wheel.pending?.name,
                wheel.current?.name,
              )
            : null,
      );
    }
  }

  /// Heard too, not only read: a swap that ends and is asked for again (a step
  /// the plan tries once more) looks like one swap to the reads around it.
  /// One that cannot be read ([p] null) says nothing: the read that follows it
  /// decides.
  void _onSwapEvent(FilterWheelManualSwapPayload? p) {
    if (p == null) return;
    final slot = p.pendingSlot;
    final swap = slot == null
        ? null
        : _swapTo(slot, p.pendingName, p.currentName);
    _onSwap(swap);
    // A person or the plan wants the same filter once more: Later was for the
    // time before.
    if (swap != null && p.askedAgain == true) _raise(swap);
  }

  static RigPrompt _swapTo(int slot, String? target, String? current) =>
      RigPrompt(
        RigPromptKind.filterSwap,
        slot: slot,
        target: target == '' ? null : target,
        current: current == '' ? null : current,
      );

  void _onSwap(RigPrompt? swap) {
    if (swap == _swap) return;
    _swap = swap;
    _withdrawKind(RigPromptKind.filterSwap);
    if (swap != null) _raise(swap);
  }

  void _onGuideStart(GuideStartFailed? failed) {
    _withdrawKind(RigPromptKind.guideStartFailed);
    if (asksAboutTheCap(failed?.reason)) {
      _raise(const RigPrompt(RigPromptKind.capStillOn));
    } else if (failed != null) {
      _raise(
        RigPrompt(RigPromptKind.guideStartFailed, rigWords: failed.reason),
      );
    }
  }

  /// Goes when Live View runs again.
  Future<void> _onLiveView(bool ended) async {
    _withdrawKind(RigPromptKind.liveViewStopped);
    if (!ended) return;
    // A camera that went away ends it, and its last read may be from before. A
    // read that hangs must not keep the message back.
    await ref
        .read(cameraStatusProvider.notifier)
        .refreshNow()
        .timeout(const Duration(seconds: 2), onTimeout: () {});
    if (!ref.mounted || !ref.read(liveViewEndedProvider)) return;
    final gone = switch (ref.read(cameraStatusProvider)) {
      AsyncData(:final value) => !(value?.isConnected ?? false),
      _ => false,
    };
    _raise(
      RigPrompt(
        RigPromptKind.liveViewStopped,
        device: gone ? EquipmentDeviceType.camera : null,
      ),
    );
  }

  void _readGuider(List<RigPrompt> open) {
    if (open.any(
      (p) =>
          p.kind == RigPromptKind.guideStartFailed ||
          p.kind == RigPromptKind.capStillOn,
    )) {
      _guiderReads ??= ref.listen(guiderPollProvider, (_, _) {});
    } else {
      _guiderReads?.close();
      _guiderReads = null;
    }
  }

  /// A guider that gets on with it has no failed start to tell. One that reads
  /// the same as before may have been read before the start failed.
  void _onGuider(
    AsyncValue<GuiderStatus?>? before,
    AsyncValue<GuiderStatus?> now,
  ) {
    int stage(AsyncValue<GuiderStatus?>? s) => switch (s?.value?.runtimeState) {
      GuiderRuntimeState.guiding => 2,
      GuiderRuntimeState.calibrating || GuiderRuntimeState.settling => 1,
      _ => 0,
    };
    if (stage(now) > stage(before)) {
      _withdrawKind(RigPromptKind.guideStartFailed);
    }
    if (now case AsyncData(value: final guider?)) {
      if (!guider.asksIfCapIsOn) {
        _withdrawKind(RigPromptKind.capStillOn);
      } else if (before?.value?.asksIfCapIsOn != true) {
        _raise(const RigPrompt(RigPromptKind.capStillOn));
      }
    }
  }

  /// A run that begins to wait may do so because guiding did not start, and the
  /// rig pushes nothing about the guider then.
  Future<void> _askAboutCap() async {
    await ref.read(guiderStatusProvider.notifier).refresh();
    if (ref.mounted &&
        _waiting != null &&
        ref.read(guiderStatusProvider).value?.asksIfCapIsOn == true) {
      _raise(const RigPrompt(RigPromptKind.capStillOn));
    }
  }

  /// "The cap is off" of a [RigPromptKind.capStillOn]. Throws when that does
  /// not reach the rig.
  Future<void> capIsOff(RigPrompt prompt) async {
    await ref.read(guiderStatusProvider.notifier).capIsOff();
    if (ref.mounted) close(prompt);
  }

  /// The run that waits for the person: a calibration run, the sequence that
  /// is open, or any other on the rig.
  void _onRuns() {
    final calibration = ref.read(simpleCalibrationRunStateProvider).value;
    final picked = ref.read(sequenceRunStateProvider).value;
    final known = {calibration?.sequenceId, picked?.sequenceId};
    final runs = ref.read(rigRunsProvider);
    // While the rig has not listed its runs, nobody knows whether it went on.
    final unknown =
        _unpickedId != null &&
        !runs.containsKey(_unpickedId) &&
        !known.contains(_unpickedId) &&
        ref.read(rigRunsProvider.notifier).listed != true;
    _unpickedStale |= unknown;
    final unpicked = unknown
        ? _unpickedId
        : runs.entries
              .where(
                (r) =>
                    r.value == SequenceRunState.pausedAwaitingUser &&
                    !known.contains(r.key),
              )
              .firstOrNull
              ?.key;
    if (_unpickedId != unpicked) {
      _unpickedId = unpicked;
      _unpicked = null;
      _unpickedStale = false;
      if (unpicked != null) unawaited(_readUnpicked(unpicked));
    } else if (_unpickedStale && !unknown && unpicked != null) {
      _unpickedStale = false;
      unawaited(_readUnpicked(unpicked));
    }
    final run = [calibration, picked, _unpicked].nonNulls
        .where(
          (r) =>
              r.state == SequenceRunState.pausedAwaitingUser &&
              // The safety alarm rings for this one, over every page.
              r.reasonCode != 'tracking_lost',
        )
        .firstOrNull;
    final words = run?.reasonText ?? run?.currentInstructionDescription;
    final waiting = run == null
        ? null
        : run.cameraTurn != null
        ? RigPrompt(
            RigPromptKind.turnCamera,
            sequenceId: run.sequenceId,
            turn: run.cameraTurn,
          )
        : RigPrompt(
            RigPromptKind.runWaits,
            sequenceId: run.sequenceId,
            rigWords: (words?.trim().isEmpty ?? true) ? null : words,
          );
    if (waiting == _waiting) return;
    _waiting = waiting;
    if (waiting?.kind == RigPromptKind.runWaits) unawaited(_askAboutCap());
    // Also when nothing of it was open any more: [cameraTurnProvider] tells more
    // than what is open.
    state = [
      for (final p in state)
        if (p.kind != RigPromptKind.runWaits &&
            p.kind != RigPromptKind.turnCamera)
          p,
      ?waiting,
    ];
  }

  /// The run that waits for the person now, also when they closed its Prompt.
  RigPrompt? get waiting => _waiting;

  /// The person came back from the page a [RigPromptKind.turnCamera] opened, or
  /// an answer was refused: a tap on a button closed the pill. Asks again if the
  /// rig still waits for the answer.
  void askAgain(RigPrompt prompt) {
    if (!ref.mounted) return;
    final waits = prompt.kind == RigPromptKind.capStillOn
        ? ref.read(guiderStatusProvider).value?.asksIfCapIsOn == true
        : prompt == _waiting;
    if (waits) _raise(prompt);
  }

  /// The run of [prompt] waits in its flats, bias and darks, which have no
  /// target: a Resume has nothing to center on again.
  bool hasNoTarget(RigPrompt prompt) => [
    ref.read(simpleCalibrationRunStateProvider).value,
    ref.read(sequenceRunStateProvider).value,
    _unpicked,
  ].nonNulls.any(
    (run) => run.sequenceId == prompt.sequenceId && run.inCalibrationBlock,
  );

  Future<void> _readUnpicked(String id) async {
    SequenceRunStateInfo? info;
    try {
      info = await ref.read(sequenceApiProvider)?.getRunState(id);
    } catch (_) {
      // It still waits: told without the rig's words.
    }
    // It went on meanwhile, or was picked.
    if (!ref.mounted || _unpickedId != id) return;
    _unpicked =
        info ??
        _unpicked ??
        SequenceRunStateInfo(
          sequenceId: id,
          state: SequenceRunState.pausedAwaitingUser,
        );
    _onRuns();
  }

  /// Item L — asked once per connection while the mount's position is
  /// unverified because it said Home as it connected; gone once it is trusted
  /// or the mount disconnects.
  void _onMountPose(MountStatus? m) {
    if (m == null || !m.isConnected) {
      _homeAsked = false;
      _withdrawKind(RigPromptKind.mountHomeOnConnect);
      return;
    }
    if (m.poseReason != MountPoseReason.atHomeOnConnect) {
      _withdrawKind(RigPromptKind.mountHomeOnConnect);
      return;
    }
    if (_homeAsked) return;
    _homeAsked = true;
    _raise(const RigPrompt(RigPromptKind.mountHomeOnConnect));
  }

  /// Yes of a [RigPromptKind.mountHomeOnConnect]: the person says the mount
  /// is at Home. Throws the rig's refusal (it does not report Home).
  Future<void> confirmHome(RigPrompt prompt) async {
    await ref.read(mountProvider.notifier).confirmHome();
    close(prompt);
  }

  /// The rig sent an Emergency Stop of [at] again after the link came back. Told
  /// by the safety alarm, which rings for a live one: between the two no stop
  /// gets lost, also while no look is there to show it.
  void emergencyStopMissed(DateTime at) =>
      _raise(RigPrompt(RigPromptKind.emergencyStopMissed, at: at));

  /// The person closed [prompt].
  void close(RigPrompt prompt) => _withdraw((p) => p == prompt);

  /// Reconnect of a [RigPromptKind.deviceFailed]. The Prompt goes when the
  /// device is back, and the next failure says so again.
  Future<void> reconnect(RigPrompt prompt) async =>
      _reconnect[prompt.device]?.call();

  /// "It is in" of a [RigPromptKind.filterSwap]. False: another action of the
  /// wheel is at work, nothing was sent. Throws the rig's refusal.
  Future<bool> swapDone(RigPrompt prompt) =>
      _answerSwap((wheel) => wheel.reportInstalled(prompt.slot!));

  /// Cancel of a [RigPromptKind.filterSwap]: a run that waits for it fails
  /// that step. Answers as [swapDone] does.
  Future<bool> cancelSwap(RigPrompt prompt) =>
      _answerSwap((wheel) => wheel.cancelManualSwap());

  Future<bool> _answerSwap(
    Future<bool> Function(FilterWheelNotifier wheel) answer,
  ) async {
    final wheel = ref.read(filterWheelProvider.notifier);
    try {
      return await answer(wheel);
    } catch (_) {
      // The rig may have done it, and only its reply was lost.
      if (ref.mounted) unawaited(wheel.refresh());
      rethrow;
    } finally {
      // An answer is no Later: a wheel that still waits asks again, though the
      // tap closed the pill.
      if (_swap case final swap? when ref.mounted) _raise(swap);
    }
  }

  /// Resume of a [RigPromptKind.runWaits]. The editor's unsaved settings of
  /// that run go to the rig first (#2168). Throws the rig's refusal.
  Future<void> resume(
    RigPrompt prompt, {
    required bool recenter,
    bool refocus = false,
  }) async {
    final api = ref.read(sequenceApiProvider);
    final id = prompt.sequenceId;
    if (api == null || id == null) return;
    await resumeWithEdits(
      ref.read(sequenceEditorProvider.notifier),
      api,
      id,
      recenter: recenter,
      refocus: refocus,
    );
  }

  /// "Use this angle" of a [RigPromptKind.turnCamera]: the target is imaged at
  /// the angle the camera has. Throws the rig's refusal.
  Future<void> keepCameraAngle(RigPrompt prompt) async {
    final api = ref.read(sequenceApiProvider);
    final id = prompt.sequenceId;
    if (api == null || id == null) return;
    await resumeWithEdits(
      ref.read(sequenceEditorProvider.notifier),
      api,
      id,
      atCameraAngle: true,
    );
  }
}

final rigPromptsProvider = NotifierProvider<RigPromptsNotifier, List<RigPrompt>>(
  RigPromptsNotifier.new,
);

/// The run that waits for the camera to be turned by hand (#2344), with its
/// Prompt open or closed; null for none.
final cameraTurnProvider = Provider<RigPrompt?>((ref) {
  ref.watch(rigPromptsProvider);
  final waiting = ref.read(rigPromptsProvider.notifier).waiting;
  return waiting?.kind == RigPromptKind.turnCamera ? waiting : null;
});
