import 'dart:async';

import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/l10n.dart';
import '../../services/guider_api.dart' show GuideStartFailed;
import '../../state/notifications/rig_notices_state.dart';
import '../../state/rig_prompts_state.dart';
import '../../state/sequencer/sequence_list_state.dart';
import '../../state/settings/equipment_connection_state.dart'
    show EquipmentDeviceType;
import '../../state/simple_messages_state.dart';
import '../../state/simple_run_state.dart';
import '../../util/friendly_error.dart';
import '../../util/rig_time.dart';
import '../../widgets/camera_turn_page.dart';
import '../../widgets/rig_prompts_listener.dart'
    show answerRigPromptSwap, rigPromptDeviceName, rigPromptSwapWords;

/// Simple Mode's face of the rig's Prompts (#1846): each open [RigPrompt] is a
/// pill with the buttons that help. What is open, and when one goes, is
/// [rigPromptsProvider]'s to say. It draws nothing itself.
class SimpleRigPrompts extends ConsumerStatefulWidget {
  const SimpleRigPrompts({
    super.key,
    required this.onSwitches,
    required this.onCamera,
    required this.onDevices,
  });

  /// Opens the switches' window, the camera's, and Settings › Devices.
  final VoidCallback onSwitches;
  final VoidCallback onCamera;
  final VoidCallback onDevices;

  @override
  ConsumerState<SimpleRigPrompts> createState() => _SimpleRigPromptsState();
}

class _SimpleRigPromptsState extends ConsumerState<SimpleRigPrompts> {
  /// The pill of each open prompt; null for one that Simple Mode tells in
  /// another place.
  final _pills = <RigPrompt, int?>{};
  late final SimpleMessagesNotifier _messages = ref.read(
    simpleMessagesProvider.notifier,
  );

  @override
  void initState() {
    super.initState();
    _messages;
    // Manual, so a page pushed over the shell does not pause it.
    ref.listenManual(rigPromptsProvider, (_, _) => _soon());
    ref.listenManual(rigNoticesProvider, (_, _) => _soon());
    ref.listenManual(simpleRunProvider, (_, _) => _soon());
    ref.listenManual(simplePlanFramesProvider, (_, _) => _soon());
    ref.listenManual(simpleMessagesProvider, (_, showing) {
      final ids = {for (final m in showing) m.id};
      final closed = [
        for (final MapEntry(:key, :value) in _pills.entries)
          if (value != null && !ids.contains(value)) key,
      ];
      for (final prompt in closed) {
        _pills.remove(prompt);
        ref.read(rigPromptsProvider.notifier).close(prompt);
      }
    });
    _afterFrame();
  }

  void _afterFrame() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _show();
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  /// Now, or a frame late while the tree builds: a pill changes a provider.
  void _soon() =>
      SchedulerBinding.instance.schedulerPhase ==
          SchedulerPhase.persistentCallbacks
      ? _afterFrame()
      : _show();

  void _show() {
    final open = ref.read(rigPromptsProvider);
    final gone = [
      for (final MapEntry(:key, :value) in _pills.entries)
        // The rig's own notice of the fault says more (what Ara does about
        // it), so the two never show together.
        // The Plan may load after its run: both ways then.
        if (!open.contains(key) ||
            (value != null && _toldElsewhere(key)) ||
            (value == null &&
                key.kind == RigPromptKind.runWaits &&
                !_toldElsewhere(key)))
          key,
    ];
    for (final prompt in gone) {
      // Off the books first, or its pill going would read as a ×.
      final id = _pills.remove(prompt);
      if (id != null) _messages.dismiss(id);
    }
    for (final prompt in open) {
      if (!_pills.containsKey(prompt)) {
        _pills[prompt] = _toldElsewhere(prompt) ? null : _post(prompt);
      }
    }
  }

  bool _toldElsewhere(RigPrompt p) => switch (p.kind) {
    RigPromptKind.deviceFailed => _faultTold(p),
    RigPromptKind.runWaits => _planPause(p),
    // Item L — its own banner says it (MountHomeConnectBanner).
    RigPromptKind.mountHomeOnConnect => true,
    _ => false,
  };

  bool _faultTold(RigPrompt p) {
    final fault = switch (p.device) {
      null => null,
      EquipmentDeviceType.mount => 'telescope',
      EquipmentDeviceType.filterWheel => 'filterwheel',
      EquipmentDeviceType.flatPanel => 'covercalibrator',
      EquipmentDeviceType.weather => 'observingconditions',
      EquipmentDeviceType.safetyMonitor => 'safetymonitor',
      final device => device.name,
    };
    return fault != null &&
        ref
            .read(rigNoticesProvider)
            .any(
              (n) => n.items.any((i) => RigCondition.of(i) == 'fault.$fault'),
            );
  }

  /// The Plan's own pause has its amber pill and the shutter's Resume, but on
  /// a calibration block (the lens cap, a screen) that shutter is
  /// calibration's, not the Plan's.
  bool _planPause(RigPrompt p) {
    final run = ref.read(simpleRunProvider);
    if (p.sequenceId != run.sequenceId) return false;
    final t = run.targets;
    if (t.isEmpty) return true;
    final info = ref.read(sequenceRunStateProvider).value;
    final ours = info?.sequenceId == p.sequenceId ? info : null;
    return !t[simpleProgress(
          t,
          ours?.framesCaptured ?? 0,
          block: ours?.currentBlockName,
          done: ref.read(simplePlanFramesProvider).value,
        ).current].calibration;
  }

  int _post(RigPrompt prompt) {
    final l10n = context.l10n;
    return switch (prompt.kind) {
      RigPromptKind.dew => _messages.show(
        SimpleMessageKind.warning,
        l10n.simpleDewWarning,
        actions: [
          if (prompt.switchUp)
            SimpleMessageAction(l10n.shellSwitches, () => widget.onSwitches()),
        ],
      ),
      RigPromptKind.coolerNotResponding => _messages.show(
        SimpleMessageKind.warning,
        l10n.simpleCoolerNotResponding,
        origin: SimpleStatusOrigin.camera,
        actions: [
          SimpleMessageAction(
            l10n.shellSectionCamera,
            () => widget.onCamera(),
          ),
        ],
      ),
      RigPromptKind.guiderCalibrationFailed => _messages.show(
        SimpleMessageKind.warning,
        l10n.simpleGuiderCalibrationFailed,
      ),
      RigPromptKind.deviceFailed => _messages.show(
        SimpleMessageKind.warning,
        l10n.simpleDeviceDidNotConnect(
          rigPromptDeviceName(l10n, prompt.device!),
        ),
        actions: [
          SimpleMessageAction(
            l10n.shellReconnect,
            () => unawaited(
              ref
                  .read(rigPromptsProvider.notifier)
                  .reconnect(prompt)
                  .catchError((Object _) {}),
            ),
          ),
          SimpleMessageAction(
            l10n.shellSectionDevices,
            () => widget.onDevices(),
          ),
        ],
      ),
      RigPromptKind.runWaits => _messages.show(
        SimpleMessageKind.question,
        prompt.rigWords ?? l10n.rigPromptRunWaits,
        actions: [
          // No target to re-center on.
          SimpleMessageAction(l10n.planResume, () => _resume(prompt)),
        ],
      ),
      RigPromptKind.turnCamera => _askTurn(prompt),
      RigPromptKind.filterSwap => _askSwap(prompt),
      RigPromptKind.guideStartFailed => _messages.show(
        SimpleMessageKind.error,
        friendlyError(l10n, GuideStartFailed(prompt.rigWords)),
        origin: SimpleStatusOrigin.guide,
      ),
      RigPromptKind.liveViewStopped => _messages.show(
        SimpleMessageKind.error,
        l10n.liveViewStopped,
        detail: prompt.device == null ? null : l10n.refusalNoCamera,
        origin: SimpleStatusOrigin.preview,
      ),
      RigPromptKind.capStillOn => _messages.show(
        SimpleMessageKind.question,
        l10n.capStillOn,
        origin: SimpleStatusOrigin.guide,
        actions: [
          SimpleMessageAction(
            l10n.capIsOff,
            () => _answer(prompt, null, (prompts) => prompts.capIsOff(prompt)),
          ),
        ],
      ),
      RigPromptKind.planTargetGone => _messages.show(
        SimpleMessageKind.warning,
        l10n.planEditedTargetGone(prompt.target!),
        origin: SimpleStatusOrigin.plan,
      ),
      RigPromptKind.emergencyStopMissed => _messages.show(
        SimpleMessageKind.warning,
        l10n.estopMissed(rigTimeText(l10n, prompt.at!)),
        // Nobody may be looking: only the person puts it away.
        sticky: true,
        // It is over: on Monitor what waits for the person goes first.
        fromRig: true,
      ),
      RigPromptKind.mountHomeOnConnect => throw StateError(
        'the mount Home question has its own banner',
      ),
    };
  }

  int _askSwap(RigPrompt prompt) {
    final l10n = context.l10n;
    final words = rigPromptSwapWords(l10n, prompt);
    return _messages.show(
      SimpleMessageKind.question,
      words.install,
      detail: words.detail,
      actions: [
        SimpleMessageAction(
          l10n.filterSwapCancel,
          () => _answerSwap(prompt, done: false),
        ),
        // The tap itself puts it away.
        SimpleMessageAction(l10n.filterSwapLater, () {}),
        SimpleMessageAction(
          l10n.filterSwapIsIn(words.filter),
          () => _answerSwap(prompt, done: true),
        ),
      ],
    );
  }

  Future<void> _answerSwap(RigPrompt prompt, {required bool done}) async {
    final why = await answerRigPromptSwap(
      context.l10n,
      ref.read(rigPromptsProvider.notifier),
      prompt,
      done: done,
    );
    if (why == null || !mounted) return;
    _messages.show(SimpleMessageKind.error, why);
    // The question came back before the reason: it goes over it, and opens
    // again on a phone.
    if (_pills[prompt] case final id?) _messages.raise(id);
  }

  int _askTurn(RigPrompt prompt) {
    final l10n = context.l10n;
    final words = cameraTurnWords(l10n, prompt.turn!);
    return _messages.show(
      SimpleMessageKind.question,
      words.ask,
      detail: words.detail,
      actions: [
        SimpleMessageAction(l10n.planResume, () => _resume(prompt)),
        // The other answer, "Use this angle", is on that page.
        SimpleMessageAction(
          l10n.planRotateCamera,
          () => unawaited(openCameraTurn(context, prompt)),
        ),
      ],
    );
  }

  Future<void> _resume(RigPrompt prompt) => _answer(
    prompt,
    context.l10n.planActionResume,
    (prompts) => prompts.resume(prompt, recenter: false),
  );

  /// Gives the rig an answer to [prompt]. Refused, it says why, and the
  /// question, which the tap put away, is back while the rig waits for it.
  Future<void> _answer(
    RigPrompt prompt,
    String? action,
    Future<void> Function(RigPromptsNotifier prompts) answer,
  ) async {
    final prompts = ref.read(rigPromptsProvider.notifier);
    try {
      await answer(prompts);
    } catch (e) {
      if (mounted) {
        _messages.show(
          SimpleMessageKind.error,
          friendlyError(context.l10n, e, action: action),
        );
      }
      prompts.askAgain(prompt);
    }
  }

  @override
  void dispose() {
    // Their buttons belong to this shell: the next one shows what is open.
    final pills = [..._pills.values.nonNulls];
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => pills.forEach(_messages.dismiss),
    );
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => const SizedBox.shrink();
}
