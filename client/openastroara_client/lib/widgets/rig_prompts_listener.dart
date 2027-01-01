import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../l10n/l10n.dart';
import '../services/guider_api.dart' show GuideStartFailed;
import '../state/rig_prompts_state.dart';
import '../state/settings/equipment_connection_state.dart'
    show EquipmentDeviceType;
import '../state/settings/settings_nav.dart';
import '../theme/ara_colors.dart';
import '../util/friendly_error.dart';
import '../util/rig_time.dart';
import 'camera_turn_page.dart';
import 'emergency_stop_button.dart';
import 'equipment/manual_filter_wheel_body.dart' show manualSwapDetail;
import 'sequencer/sequencer_toolbar.dart' show askResume;

/// The name of [device] in a sentence of the app's.
String rigPromptDeviceName(AppLocalizations l, EquipmentDeviceType device) =>
    switch (device) {
      EquipmentDeviceType.mount => l.shellSectionMount,
      EquipmentDeviceType.focuser => l.shellSectionFocuser,
      EquipmentDeviceType.filterWheel => l.shellFilterWheel,
      EquipmentDeviceType.rotator => l.shellRotator,
      EquipmentDeviceType.flatPanel => l.shellFlatPanel,
      EquipmentDeviceType.dome => l.shellDome,
      EquipmentDeviceType.weather => l.shellWeather,
      EquipmentDeviceType.safetyMonitor => l.shellSafetyMonitor,
      _ => l.shellSectionCamera,
    };

/// What a [RigPromptKind.filterSwap] asks, why, and the name of the filter.
({String install, String detail, String filter}) rigPromptSwapWords(
  AppLocalizations l,
  RigPrompt p,
) {
  final filter = p.target ?? l.deviceSlot(p.slot!);
  return (
    install: l.filterSwapInstall(filter),
    detail: manualSwapDetail(l, filter, p.current),
    filter: filter,
  );
}

/// Gives the rig the answer to a [RigPromptKind.filterSwap]: it is in, or
/// ([done] false) cancel it. Why it did not reach the rig, or null.
Future<String?> answerRigPromptSwap(
  AppLocalizations l,
  RigPromptsNotifier prompts,
  RigPrompt p, {
  required bool done,
}) async {
  final failed = done ? l.filterSwapCouldntConfirm : l.filterSwapCouldntCancel;
  try {
    final sent = await (done ? prompts.swapDone(p) : prompts.cancelSwap(p));
    return sent ? null : '$failed: ${l.filterDropdownBusy}';
  } catch (e) {
    return '$failed: ${failureReason(l, e)}';
  }
}

/// Whether [p] shows in the full UI's dialog: the mount's Home question after
/// a connect has its own banner in both looks (item L), and a Live View that
/// stopped leaves nothing to decide, so it is a message that goes by itself.
bool rigPromptInDialog(RigPrompt p) =>
    p.kind != RigPromptKind.mountHomeOnConnect &&
    p.kind != RigPromptKind.liveViewStopped;

/// The full UI's face of the rig's Prompts: one dialog over whatever tab shows, with every open [RigPrompt] and the
/// buttons that help. It follows the rig while it is up and goes by itself
/// when nothing is left; Close puts away what it shows.
///
/// Both looks show every kind (ADR 0027), so a person on another tab does not
/// miss that the night stopped.
class RigPromptsListener extends ConsumerStatefulWidget {
  const RigPromptsListener({super.key, required this.child});

  final Widget child;

  @override
  ConsumerState<RigPromptsListener> createState() => _RigPromptsListenerState();
}

class _RigPromptsListenerState extends ConsumerState<RigPromptsListener> {
  DialogRoute<void>? _route;

  /// Fingers on the dialog: it stays while one holds Emergency Stop, also when
  /// the trouble ends meanwhile.
  int _touches = 0;

  void _touched(int change) {
    _touches += change;
    if (_touches == 0) _soon();
  }

  @override
  void initState() {
    super.initState();
    // Manual, so a page pushed over the shell does not pause it; a frame late,
    // because a route cannot be pushed while the tree builds.
    ref.listenManual(
      rigPromptsProvider,
      (_, _) => _soon(),
      fireImmediately: true,
    );
    // It waits while a finger holds Emergency Stop.
    ref.listenManual(emergencyStopHeldProvider, (_, held) {
      if (!held) _soon();
    });
  }

  void _soon() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _tellLiveView();
      _follow(ref.read(rigPromptsProvider).any(rigPromptInDialog));
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  void _tellLiveView() {
    final l = context.l10n;
    for (final p in ref.read(rigPromptsProvider)) {
      if (p.kind != RigPromptKind.liveViewStopped) continue;
      ref.read(rigPromptsProvider.notifier).close(p);
      final words = p.device == null
          ? l.liveViewStopped
          : '${l.liveViewStopped} ${l.refusalNoCamera}';
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(words)));
    }
  }

  void _follow(bool open) {
    if (!open) {
      if (_touches == 0) _takeDown();
      return;
    }
    if (_route != null || ref.read(emergencyStopHeldProvider)) return;
    _touches = 0;
    final route = _route = DialogRoute<void>(
      context: context,
      // A click meant for the page under it must not put it away unread.
      barrierDismissible: false,
      builder: (_) => Listener(
        onPointerDown: (_) => _touched(1),
        onPointerUp: (_) => _touched(-1),
        onPointerCancel: (_) => _touched(-1),
        child: const _RigPromptsDialog(),
      ),
    );
    unawaited(
      Navigator.of(context, rootNavigator: true)
          .push(route)
          .whenComplete(() {
            if (_route == route) _route = null;
          }),
    );
  }

  /// Only ever this dialog: a question may have come up over it.
  void _takeDown() {
    final route = _route;
    _route = null;
    if (route?.isActive ?? false) route!.navigator?.removeRoute(route);
  }

  @override
  void dispose() {
    final route = _route;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (route?.isActive ?? false) route!.navigator?.removeRoute(route);
    });
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

class _RigPromptsDialog extends ConsumerStatefulWidget {
  const _RigPromptsDialog();

  @override
  ConsumerState<_RigPromptsDialog> createState() => _RigPromptsDialogState();
}

class _RigPromptsDialogState extends ConsumerState<_RigPromptsDialog> {
  /// Why the last button did nothing, under its prompt.
  final _refused = <RigPrompt, String>{};

  /// The prompt whose button is at work.
  RigPrompt? _busy;

  void _close() {
    final prompts = ref.read(rigPromptsProvider.notifier);
    for (final p in ref.read(rigPromptsProvider)) {
      prompts.close(p);
    }
  }

  /// A page of Settings, with the dialog out of its way.
  void _open(String panel) {
    openSettingsPanel(ref, panel);
    _close();
  }

  Future<void> _do(
    RigPrompt prompt,
    String? action,
    Future<void> Function(RigPromptsNotifier prompts) work,
  ) => _try(prompt, (prompts) async {
    try {
      await work(prompts);
      return null;
    } catch (e) {
      return mounted ? friendlyError(context.l10n, e, action: action) : null;
    }
  });

  /// Runs a button of [prompt] and shows why it did nothing, if it did.
  Future<void> _try(
    RigPrompt prompt,
    Future<String?> Function(RigPromptsNotifier prompts) work,
  ) async {
    setState(() {
      _busy = prompt;
      _refused.remove(prompt);
    });
    final why = await work(ref.read(rigPromptsProvider.notifier));
    if (!mounted) return;
    setState(() {
      _busy = null;
      if (why != null) _refused[prompt] = why;
    });
  }

  Future<void> _resume(RigPrompt prompt) async {
    final choice = ref.read(rigPromptsProvider.notifier).hasNoTarget(prompt)
        ? (false, false)
        : await askResume(context);
    if (choice == null || !mounted) return;
    await _do(
      prompt,
      context.l10n.planActionResume,
      (prompts) =>
          prompts.resume(prompt, recenter: choice.$1, refocus: choice.$2),
    );
  }

  static String _panel(EquipmentDeviceType device) => switch (device) {
    EquipmentDeviceType.mount => 'eq.mount',
    EquipmentDeviceType.focuser => 'eq.focuser',
    EquipmentDeviceType.filterWheel => 'eq.filterwheel',
    EquipmentDeviceType.rotator => 'eq.rotator',
    EquipmentDeviceType.flatPanel => 'eq.flat',
    EquipmentDeviceType.dome => 'eq.dome',
    EquipmentDeviceType.weather => 'eq.weather',
    EquipmentDeviceType.safetyMonitor => 'eq.safety',
    _ => 'eq.camera',
  };

  (String, List<Widget>) _say(RigPrompt p) {
    final l = context.l10n;
    final free = _busy == null;
    Widget button(String label, VoidCallback go) =>
        TextButton(onPressed: free ? go : null, child: Text(label));
    return switch (p.kind) {
      RigPromptKind.runWaits => (
        p.rigWords == null
            ? l.rigPromptRunWaits
            : '${l.rigPromptRunWaits}\n${p.rigWords}',
        [button(l.planResume, () => _resume(p))],
      ),
      RigPromptKind.turnCamera => _sayTurn(p, button),
      RigPromptKind.filterSwap => _saySwap(p, button),
      RigPromptKind.guideStartFailed => (
        friendlyError(l, GuideStartFailed(p.rigWords)),
        const [],
      ),
      RigPromptKind.capStillOn => (
        l.capStillOn,
        [
          button(
            l.capIsOff,
            () => _do(p, null, (prompts) => prompts.capIsOff(p)),
          ),
        ],
      ),
      RigPromptKind.dew => (
        l.simpleDewWarning,
        [
          if (p.switchUp) button(l.shellSwitches, () => _open('eq.switch')),
        ],
      ),
      RigPromptKind.coolerNotResponding => (
        l.simpleCoolerNotResponding,
        [button(l.shellSectionCamera, () => _open('eq.camera'))],
      ),
      RigPromptKind.guiderCalibrationFailed => (
        l.simpleGuiderCalibrationFailed,
        const [],
      ),
      RigPromptKind.planTargetGone => (
        l.planEditedTargetGone(p.target!),
        const [],
      ),
      RigPromptKind.emergencyStopMissed => (
        l.estopMissed(rigTimeText(l, p.at!)),
        const [],
      ),
      // Neither shows here ([rigPromptInDialog]).
      RigPromptKind.liveViewStopped ||
      RigPromptKind.mountHomeOnConnect => ('', const []),
      RigPromptKind.deviceFailed => (
        l.simpleDeviceDidNotConnect(rigPromptDeviceName(l, p.device!)),
        [
          button(
            l.shellReconnect,
            () => _do(p, null, (prompts) => prompts.reconnect(p)),
          ),
          button(l.shellSectionDevices, () => _open(_panel(p.device!))),
        ],
      ),
    };
  }

  (String, List<Widget>) _sayTurn(
    RigPrompt p,
    Widget Function(String label, VoidCallback go) button,
  ) {
    final l = context.l10n;
    final words = cameraTurnWords(l, p.turn!);
    return (
      '${words.ask}\n${words.detail}',
      [
        // It centers again by itself, so there is nothing to choose.
        button(
          l.planResume,
          () => _do(
            p,
            l.planActionResume,
            (prompts) => prompts.resume(p, recenter: false),
          ),
        ),
        // The other answer, "Use this angle", is on that page.
        FilledButton(
          onPressed: _busy == null ? () => openCameraTurn(context, p) : null,
          child: Text(l.planRotateCamera),
        ),
      ],
    );
  }

  (String, List<Widget>) _saySwap(
    RigPrompt p,
    Widget Function(String label, VoidCallback go) button,
  ) {
    final l = context.l10n;
    final words = rigPromptSwapWords(l, p);
    void answer({required bool done}) => _try(
      p,
      (prompts) => answerRigPromptSwap(l, prompts, p, done: done),
    );
    return (
      '${words.install}\n${words.detail}',
      [
        button(l.filterSwapCancel, () => answer(done: false)),
        button(
          l.filterSwapLater,
          () => ref.read(rigPromptsProvider.notifier).close(p),
        ),
        FilledButton(
          onPressed: _busy == null ? () => answer(done: true) : null,
          child: Text(l.filterSwapIsIn(words.filter)),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    // A run that stands still costs the night, so it comes first, after the
    // question that may say why.
    final open = [...ref.watch(rigPromptsProvider).where(rigPromptInDialog)]
      ..sort((a, b) => _rank(a).compareTo(_rank(b)));
    return AlertDialog(
      backgroundColor: AraColors.bgPanel,
      icon: const Icon(Icons.warning_amber, color: AraColors.accentBusy),
      title: Text(l.rigPromptsTitle),
      scrollable: true,
      content: SizedBox(
        width: 440,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final (i, p) in open.indexed) ...[
              if (i > 0) const Divider(height: 24),
              Text(_say(p).$1),
              if (_refused[p] case final why?)
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Text(
                    why,
                    style: const TextStyle(color: AraColors.errorText),
                  ),
                ),
              Wrap(alignment: WrapAlignment.end, children: _say(p).$2),
            ],
          ],
        ),
      ),
      actionsAlignment: MainAxisAlignment.spaceBetween,
      actions: [
        // It comes up unasked, over the one in the status bar.
        const EmergencyStopButton(),
        TextButton(onPressed: _close, child: Text(l.rigPromptsClose)),
      ],
    );
  }

  static int _rank(RigPrompt p) => switch (p.kind) {
    RigPromptKind.capStillOn => -1,
    RigPromptKind.runWaits ||
    RigPromptKind.turnCamera ||
    RigPromptKind.filterSwap => 0,
    _ => 1,
  };
}
