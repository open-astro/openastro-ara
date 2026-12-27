import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../l10n/l10n.dart';
import '../models/end_night.dart';
import '../models/equipment_device_status.dart';
import '../screens/simple/companion_portrait_shell.dart'
    show CompanionStop, simpleSideways, kSideBarWidth;
import '../screens/simple/phone_sheet.dart';
import '../screens/simple/simple_device_windows.dart' show simpleCelsius;
import '../screens/simple/simple_shell.dart'
    show
        SimplePanel,
        SimpleSegment,
        kSimpleStopSize,
        simpleRailScale,
        simpleSidePanelInsets,
        simpleTheme;
import '../state/alarm/safety_alarm_state.dart';
import '../state/equipment/camera_state.dart';
import '../state/equipment/mount_state.dart';
import '../state/sequencer/sequence_list_state.dart';
import '../state/shutdown_state.dart';
import '../state/simple_mode_state.dart';
import '../state/ws/ws_providers.dart';
import '../theme/ara_colors.dart';
import '../theme/ara_metrics.dart';
import '../util/friendly_error.dart';
import 'emergency_stop_button.dart';
import 'inline_choices.dart';
import 'keyboard_keeper.dart';

/// After it opens, when the steps take the place of the question, and when a
/// choice in it changes its size, a press this soon was meant for what stood
/// there before. Without this a double press could choose a move of the mount.
const _kDoublePress = Duration(milliseconds: 500);

/// The window behind [ShutdownButton], the same in both looks but for the
/// surface it is drawn on. It lies above the Navigator, under the safety alarm:
/// no page covers it, and it outlives the shell, the look and the rig link.
class ShutdownWindow extends ConsumerStatefulWidget {
  const ShutdownWindow({super.key});

  @override
  ConsumerState<ShutdownWindow> createState() => _ShutdownWindowState();
}

class _ShutdownWindowState extends ConsumerState<ShutdownWindow> {
  // No button has the focus: an Enter meant for the page must start nothing.
  final _scope = FocusScopeNode(debugLabel: 'Shut down');
  late final KeyboardKeeper _keyboard;
  final _scroll = ScrollController();

  // Asked anew every time: the mount moves only when it was chosen for now.
  var _mount = ShutdownMount.leave;
  var _then = ShutdownThen.shutDown;

  /// Runs for [_kDoublePress].
  Timer? _changed;

  ShutdownNotifier get _shutdown => ref.read(shutdownProvider.notifier);

  @override
  void initState() {
    super.initState();
    _keyboard = KeyboardKeeper(
      _scope,
      up: () =>
          ref.read(shutdownProvider).open &&
          !ref.read(safetyAlarmShowingProvider),
    );
  }

  void _justChanged() {
    _changed?.cancel();
    _changed = Timer(_kDoublePress, () {});
  }

  /// [choose] something in the question. It can move under the finger.
  void _chosen(VoidCallback choose) {
    _justChanged();
    setState(choose);
  }

  /// [does] it, unless this is the second half of a double press.
  VoidCallback _meant(VoidCallback does) => () {
    if (!(_changed?.isActive ?? false)) does();
  };

  @override
  void dispose() {
    _changed?.cancel();
    _keyboard.dispose();
    _scroll.dispose();
    _scope.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(shutdownProvider.select((s) => s.open), (_, open) {
      if (!open) return;
      _justChanged();
      setState(() {
        _mount = ShutdownMount.leave;
        _then = ShutdownThen.shutDown;
      });
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _scope.requestFocus();
      });
    });
    ref.listen(shutdownProvider.select((s) => s.stage), (_, stage) {
      if (stage == ShutdownStage.steps) _justChanged();
      // What it says now begins at the top, wherever the last text was read to.
      if (_scroll.hasClients) _scroll.jumpTo(0);
    });
    // What an Emergency Stop did has to be read, and it shows under the window.
    ref.listen(emergencyStopInFlightProvider, (_, onItsWay) {
      if (!onItsWay && ref.read(shutdownProvider).open) _shutdown.hide();
    });
    final now = ref.watch(shutdownProvider);
    if (!now.open) return const SizedBox.shrink();
    final simple = ref.watch(simpleModeActiveProvider);
    final side = simple && simpleSideways(context, ref);
    final theme = Theme.of(context);
    return Positioned.fill(
      child: Theme(
        data: simple ? simpleTheme(theme) : theme,
        child: NoArrowKeys(
          child: CallbackShortcuts(
            bindings: {
              const SingleActivator(LogicalKeyboardKey.escape): _shutdown.hide,
            },
            child: FocusScope(
              node: _scope,
              child: BlockSemantics(
                child: Stack(
                  children: [
                    Positioned.fill(
                      child: GestureDetector(
                        key: const Key('shutdown-beside'),
                        behavior: HitTestBehavior.opaque,
                        excludeFromSemantics: true,
                        onTap: _meant(_shutdown.hide),
                        // Sideways it is one more panel under the banner,
                        // whose button is lit.
                        child: side
                            ? const SizedBox.expand()
                            : const ColoredBox(color: AraColors.dialogScrim),
                      ),
                    ),
                    if (side) ..._sideways(context, now) else SafeArea(
                      minimum: const EdgeInsets.all(AraSpace.s16),
                      child: Center(
                        child: ConstrainedBox(
                          constraints: BoxConstraints(
                            maxWidth:
                                480 *
                                math.max(
                                  1,
                                  MediaQuery.textScalerOf(context).scale(1),
                                ),
                          ),
                          child: _surface(simple, _content(context, now)),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// On a phone held sideways: a panel at the right under the banner, and Stop
  /// over the one it covers, in the same place.
  List<Widget> _sideways(BuildContext context, ShutdownState now) {
    final scale = simpleRailScale(context);
    final (title, body, actions) = _say(context.l10n, now, side: true);
    final foot = [
      for (final a in actions)
        // The header has it.
        if (a.key != const Key('shutdown-close')) a,
    ];
    final at = simpleSidePanelInsets(context);
    return [
      Positioned.fill(
        child: Padding(
          padding: at,
          child: Align(
            alignment: Alignment.topRight,
            child: ConstrainedBox(
              constraints: BoxConstraints(maxWidth: 360 * scale),
              child: GestureDetector(
                key: const Key('shutdown-window'),
                behavior: HitTestBehavior.opaque,
                excludeFromSemantics: true,
                onTap: () {},
                child: BackdropGroup(
                  child: SimplePanel(
                    child: Material(
                      type: MaterialType.transparency,
                      child: PhoneLook(
                        sideways: true,
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Semantics(
                              key: const Key('shutdown-title'),
                              liveRegion: true,
                              child: PhoneSheetHeader(
                                title: title,
                                onClose: _meant(_shutdown.hide),
                              ),
                            ),
                            Flexible(
                              // The panel is clear of the camera already; the
                              // scroll bar would step in from it once more.
                              child: MediaQuery.removePadding(
                                context: context,
                                removeLeft: true,
                                removeRight: true,
                                removeBottom: true,
                                child: ScrollConfiguration(
                                  behavior: ScrollConfiguration.of(context)
                                      .copyWith(scrollbars: false),
                                  child: Scrollbar(
                                    controller: _scroll,
                                    // As upright: it shows that more is below.
                                    thumbVisibility: true,
                                    child: SingleChildScrollView(
                                      controller: _scroll,
                                      padding: const EdgeInsets.fromLTRB(
                                        8,
                                        0,
                                        8,
                                        8,
                                      ),
                                      child: PhoneLines(
                                        gap: AraSpace.s8,
                                        children: [
                                          PhoneGroup(
                                            rows: [
                                              for (final line in body)
                                                PhoneCell(
                                                  padding:
                                                      const EdgeInsets.symmetric(
                                                        horizontal: 14,
                                                        vertical: 8,
                                                      ),
                                                  child: line,
                                                ),
                                              if (now.error case final why?)
                                                PhoneCell(
                                                  padding:
                                                      const EdgeInsets.symmetric(
                                                        horizontal: 14,
                                                        vertical: 8,
                                                      ),
                                                  child: _Note(
                                                    context.l10n.shutdownFailed(
                                                      failureReason(
                                                        context.l10n,
                                                        why,
                                                      ),
                                                    ),
                                                    icon: Icons.error_outline,
                                                    color: AraColors.errorText,
                                                  ),
                                                ),
                                            ],
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                            if (foot.isNotEmpty)
                              Padding(
                                padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
                                child: PhoneFoot(children: foot),
                              ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
      Positioned(
        right:
            at.right -
            AraSpace.s8 -
            (kSideBarWidth + kSimpleStopSize) / 2 * scale,
        bottom: at.bottom + AraSpace.s8,
        child: const CompanionStop(),
      ),
    ];
  }

  Widget _surface(bool simple, Widget child) {
    // Taps on it stay on it.
    final body = GestureDetector(
      key: const Key('shutdown-window'),
      behavior: HitTestBehavior.opaque,
      excludeFromSemantics: true,
      onTap: () {},
      child: Padding(
        padding: const EdgeInsets.all(AraSpace.s16),
        child: child,
      ),
    );
    return simple
        ? BackdropGroup(
            child: SimplePanel(
              child: Material(type: MaterialType.transparency, child: body),
            ),
          )
        : Material(
            color: AraColors.bgPanel,
            shape: RoundedRectangleBorder(
              side: const BorderSide(color: AraColors.border),
              borderRadius: BorderRadius.circular(AraRadius.pill),
            ),
            child: body,
          );
  }

  Widget _content(BuildContext context, ShutdownState now) {
    final (title, body, actions) = _say(context.l10n, now);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: AraSpace.s12,
      children: [
        Semantics(
          header: true,
          liveRegion: true,
          child: Text(
            title,
            key: const Key('shutdown-title'),
            style: kSimpleHeading,
          ),
        ),
        Flexible(
          child: ScrollConfiguration(
            // A desktop brings a bar of its own.
            behavior: ScrollConfiguration.of(
              context,
            ).copyWith(scrollbars: false),
            child: Scrollbar(
              controller: _scroll,
              // Where the list is cut off, the mount choices may be below.
              thumbVisibility: true,
              child: SingleChildScrollView(
                controller: _scroll,
                padding: const EdgeInsetsDirectional.only(end: AraSpace.s12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: AraSpace.s12,
                  children: [
                    ...body,
                    if (now.error case final why?)
                      _Note(
                        context.l10n.shutdownFailed(
                          failureReason(context.l10n, why),
                        ),
                        icon: Icons.error_outline,
                        color: AraColors.errorText,
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
        // The tall Stop, as on the alarm: the window covers the one of the look.
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: AraSpace.s16,
          runSpacing: AraSpace.s12,
          children: [
            const EmergencyStopButton(simple: true),
            Wrap(
              alignment: WrapAlignment.end,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: AraSpace.s8,
              runSpacing: AraSpace.s8,
              children: actions,
            ),
          ],
        ),
      ],
    );
  }

  (String, List<Widget>, List<Widget>) _say(
    AppLocalizations l,
    ShutdownState now, {
    bool side = false,
  }) {
    final close = TextButton(
      key: const Key('shutdown-close'),
      onPressed: _meant(_shutdown.hide),
      child: Text(l.shutdownClose),
    );
    final going = switch (now.then) {
      ShutdownThen.shutDown => l.shutdownGoing,
      ShutdownThen.restart => l.shutdownRestarting,
      ShutdownThen.keepOn => l.shutdownEnding,
    };
    final steps = _Steps(
      now,
      // Without a link the last reading is an old one.
      cameraC: now.stage == ShutdownStage.steps && ref.watch(serverLinkUpProvider)
          ? ref.watch(cameraStatusProvider).value?.ccdTemperature
          : null,
    );
    Widget note(String text, {bool warn = false}) => warn
        ? _Note(text, icon: Icons.warning_amber, color: AraColors.accentBusy)
        : Text(text, style: kSimpleText);
    // The list of steps is gone by then, and the notice is on the rig.
    final cold =
        now.status?.stateOf(EndNightSteps.warmCooler) ==
        EndNightStepState.failed;
    return switch (now.stage) {
      ShutdownStage.ask => _ask(l, now, close, side: side),
      ShutdownStage.steps => (
        going,
        [
          steps,
          if (!ref.watch(serverLinkUpProvider))
            note(
              now.keepsOn ? l.shutdownLinkLostKeepOn : l.shutdownLinkLost,
              warn: true,
            )
          else if (now.status?.cancelRequested ?? false)
            note(l.shutdownCancelling)
          else
            note(l.shutdownMayClose),
        ],
        [
          if (ref.watch(serverLinkUpProvider) &&
              (now.status?.cancellable ?? false) &&
              !(now.status?.cancelRequested ?? false))
            OutlinedButton(
              key: const Key('shutdown-cancel'),
              // The theme's blue is too dark for words on Standard's panel.
              style: OutlinedButton.styleFrom(
                foregroundColor: ref.watch(simpleModeActiveProvider)
                    ? null
                    : AraColors.linkText,
                minimumSize: side ? const Size(44, 50) : null,
              ),
              onPressed: now.sending ? null : _meant(_shutdown.cancel),
              child: Text(switch (now.then) {
                ShutdownThen.shutDown => l.shutdownCancel,
                ShutdownThen.restart => l.shutdownCancelRestart,
                ShutdownThen.keepOn => l.shutdownCancelKeepOn,
              }),
            ),
          close,
        ],
      ),
      ShutdownStage.cancelled => (
        l.shutdownCancelledTitle,
        [note(l.shutdownCancelled), steps],
        [close],
      ),
      // How it ended went with the rig's restart.
      ShutdownStage.stopped when now.cameBack => (
        l.shutdownAnewTitle,
        [note(l.shutdownAnew, warn: true)],
        [close],
      ),
      ShutdownStage.stopped => (
        now.keepsOn ? l.shutdownUnfinishedTitle : l.shutdownStoppedTitle,
        [..._whyStopped(l, now.status, note), steps],
        [close],
      ),
      ShutdownStage.done => (
        l.shutdownDoneTitle,
        [
          // Without its helper, the power button offers no shutdown.
          if (now.status?.choices.contains(ShutdownThen.shutDown) ?? false)
            _Note(
              l.shutdownDone,
              icon: Icons.check_circle_outline,
              color: AraColors.accentConnected,
            )
          else
            note(l.shutdownDoneNoHelper, warn: true),
          note(l.shutdownCover),
          if (cold) note(l.shutdownMaybeCold, warn: true),
          steps,
        ],
        [close],
      ),
      ShutdownStage.goingDown => (
        going,
        [
          steps,
          if (now.restart)
            note(l.shutdownRestartGoing)
          else ...[
            note(l.shutdownGoingDown),
            note(l.shutdownDoNotCut, warn: true),
          ],
        ],
        [close],
      ),
      ShutdownStage.gone => (
        going,
        now.restart
            ? [note(l.shutdownRestartGoing)]
            : [
                note(l.shutdownGone),
                note(l.shutdownDoNotCut, warn: true),
                if (cold) note(l.shutdownMaybeCold, warn: true),
              ],
        [close],
      ),
      ShutdownStage.safe => (
        l.shutdownSafeTitle,
        [
          _Note(
            l.shutdownSafe,
            icon: Icons.check_circle_outline,
            color: AraColors.accentConnected,
          ),
          note(l.shutdownCover),
          if (cold) note(l.shutdownMaybeCold, warn: true),
        ],
        [close],
      ),
      ShutdownStage.back => (
        l.shutdownBackTitle,
        [
          _Note(
            l.shutdownBack,
            icon: Icons.check_circle_outline,
            color: AraColors.accentConnected,
          ),
        ],
        [close],
      ),
      ShutdownStage.overdue => (
        l.shutdownOverdueTitle,
        [note(l.shutdownOverdue, warn: true)],
        [close],
      ),
      ShutdownStage.notDown => (
        now.restart && !now.cameBack
            ? l.shutdownNotRestartedTitle
            : l.shutdownNotDownTitle,
        [
          note(now.cameBack ? l.shutdownCameBack : l.shutdownStillUp, warn: true),
        ],
        [close],
      ),
    };
  }

  List<Widget> _whyStopped(
    AppLocalizations l,
    EndNightStatus? status,
    Widget Function(String, {bool warn}) note,
  ) {
    bool failed(String id) => status?.stateOf(id) == EndNightStepState.failed;
    final mount = [
      if (failed(EndNightSteps.findHome)) l.shutdownNoHome,
      if (failed(EndNightSteps.parkMount)) l.shutdownNoPark,
      if (failed(EndNightSteps.stopTracking)) l.shutdownTracks,
    ];
    if (mount.isEmpty) return [note(l.shutdownHostRefused, warn: true)];
    return [
      note([...mount, l.shutdownCheckMount].join(' '), warn: true),
      if (ref.watch(cameraStatusProvider).value?.coolerOn ?? false)
        note(l.shutdownStillCold, warn: true),
    ];
  }

  (String, List<Widget>, List<Widget>) _ask(
    AppLocalizations l,
    ShutdownState now,
    Widget close, {
    bool side = false,
  }) {
    final can = now.status?.choices ?? const <ShutdownThen>[];
    final then = can.contains(_then) ? _then : can.firstOrNull;
    final (title, go, icon) = _named(l, then);
    (String, List<Widget>, List<Widget>) only(String text) => (
      title,
      [Text(text, key: const Key('shutdown-no-start'), style: kSimpleText)],
      [close],
    );
    if (!ref.watch(serverLinkUpProvider)) return only(l.shutdownTipNoRig);
    if (now.status == null) {
      return now.error == null ? only(l.shutdownAsking) : (title, [], [close]);
    }
    // ADR 0017 and the mount rule: an older daemon would move the mount unasked.
    if (then == null) return only(l.shutdownOldRig);

    final mount = ref.watch(mountProvider).value;
    final connected = mount?.isConnected ?? false;
    // The rig would stop the plan, and then stay on for want of an answer.
    if (mount != null &&
        !connected &&
        mount.connectionState != EquipmentConnectionState.disconnected) {
      return only(
        mount.isWaiting ? l.shutdownMountWaiting : l.shutdownMountLost,
      );
    }
    final parked = connected && mount!.parked;
    final camera = ref.watch(cameraStatusProvider).value;
    final choices = connected && !parked;
    final move = choices ? _mount : ShutdownMount.leave;
    bool able(ShutdownMount m) => switch (m) {
      ShutdownMount.leave => true,
      ShutdownMount.home => mount?.capabilities?.canFindHome ?? false,
      ShutdownMount.park => mount?.capabilities?.canPark ?? false,
    };
    final mountChoices = InlineChoices<ShutdownMount>(
      id: 'shutdown-mount',
      value: move,
      style: kSimpleText,
      blue: ref.watch(simpleModeActiveProvider),
      options: [
        (ShutdownMount.leave, l.shutdownMountLeave),
        (ShutdownMount.home, l.shutdownMountHome),
        (ShutdownMount.park, l.shutdownMountPark),
      ],
      enabled: able,
      detail: (m) => !able(m)
          ? l.shutdownMountCannot
          : m == move && m != ShutdownMount.leave
          ? l.shutdownMountMoves
          : null,
      onChanged: now.sending
          ? null
          : (m) => _meant(() => _chosen(() => _mount = m))(),
    );
    final happens = [
          l.shutdownWillStop,
          !connected
              ? l.shutdownNoMount
              : parked
              ? l.shutdownStaysParked
              : switch (move) {
                  ShutdownMount.leave => l.shutdownWillStay,
                  ShutdownMount.home => l.shutdownWillHome,
                  ShutdownMount.park => l.shutdownWillPark,
                },
          if (camera != null && camera.isConnected) ...[
            if (camera.coolerOn)
              then == ShutdownThen.restart
                  ? l.shutdownWontWarm
                  : l.shutdownWillWarm,
          ] else if (camera != null &&
              !camera.isDisconnected &&
              then != ShutdownThen.restart)
            l.shutdownCameraLost,
          switch (then) {
            ShutdownThen.shutDown => l.shutdownWillGoOff,
            ShutdownThen.restart => l.shutdownWillRestart,
            ShutdownThen.keepOn => l.shutdownWillStayOn,
          },
    ];
    // The computer can only stay on: why there is no more to choose.
    final noHelper = can.length == 1
        ? Text(l.shutdownNoHelper, style: kSimpleText)
        : null;
    final others = _instead(
      l,
      [for (final c in can) if (c != then) c],
      enabled: !now.sending,
    );
    if (side) {
      return (
        title,
        [
          ?_planWarning(l),
          ?noHelper,
          if (choices)
            // Large text: a line each.
            MediaQuery.textScalerOf(context).scale(1) > 1.3
                ? mountChoices
                : _mountRow(l, now, move, able),
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: AraSpace.s4,
            children: [
              Text(
                l.shutdownWhatHappens,
                style: kSimpleUnit.copyWith(color: AraColors.textPrimary),
              ),
              _Happens(
                happens,
                style: kSimpleUnit.copyWith(color: AraColors.textPrimary),
              ),
              if (choices && move != ShutdownMount.leave)
                Text(
                  l.shutdownMountMoves,
                  style: kSimpleUnit.copyWith(
                    color: AraColors.accentWarning,
                    fontWeight: FontWeight.w600,
                  ),
                ),
            ],
          ),
          ?others,
        ],
        [
          FilledButton(
            key: const Key('shutdown-go'),
            style: PhoneFoot.main,
            onPressed: now.sending
                ? null
                : _meant(() => _shutdown.start(mount: move, then: then)),
            child: Text(go),
          ),
        ],
      );
    }
    return (
      title,
      [
        ?_planWarning(l),
        ?noHelper,
        Text(l.shutdownWhatHappens, style: kSimpleText),
        _Happens(happens),
        if (choices) ...[
          Semantics(
            header: true,
            child: Text(
              l.shutdownMount,
              style: kSimpleText.copyWith(fontWeight: FontWeight.w600),
            ),
          ),
          mountChoices,
        ],
        ?others,
      ],
      [
        close,
        FilledButton.icon(
          key: const Key('shutdown-go'),
          onPressed: now.sending
              ? null
              : _meant(() => _shutdown.start(mount: move, then: then)),
          icon: Icon(icon, size: 18),
          label: Text(go),
        ),
      ],
    );
  }

  /// The window's title, its button and that one's icon.
  (String, String, IconData) _named(AppLocalizations l, ShutdownThen? then) =>
      switch (then) {
        ShutdownThen.shutDown || null => (
          l.shutdownTitle,
          l.shutdownGo,
          Icons.power_settings_new,
        ),
        ShutdownThen.restart => (
          l.shutdownRestartTitle,
          l.shutdownGoRestart,
          Icons.restart_alt,
        ),
        ShutdownThen.keepOn => (
          l.shutdownKeepOnTitle,
          l.shutdownGoKeepOn,
          Icons.bedtime_outlined,
        ),
      };

  /// The quiet buttons that turn the whole window into one of [others].
  Widget? _instead(
    AppLocalizations l,
    List<ShutdownThen> others, {
    required bool enabled,
  }) {
    if (others.isEmpty) return null;
    final simple = ref.watch(simpleModeActiveProvider);
    return Wrap(
      spacing: AraSpace.s8,
      runSpacing: AraSpace.s8,
      children: [
        for (final other in others)
          TextButton.icon(
            key: Key('shutdown-instead-${other.name}'),
            style: simple ? PhoneFoot.quiet : null,
            onPressed: enabled
                ? _meant(() => _chosen(() => _then = other))
                : null,
            icon: Icon(_named(l, other).$3, size: 18),
            label: Text(switch (other) {
              ShutdownThen.shutDown => l.shutdownInstead,
              ShutdownThen.restart => l.shutdownRestartInstead,
              ShutdownThen.keepOn => l.shutdownKeepOnInstead,
            }),
          ),
      ],
    );
  }

  /// Sideways the mount's three choices are one row.
  Widget _mountRow(
    AppLocalizations l,
    ShutdownState now,
    ShutdownMount move,
    bool Function(ShutdownMount) able,
  ) {
    final choices = [
      (ShutdownMount.leave, l.shutdownMountLeaveShort),
      (ShutdownMount.home, l.deviceHome),
      (ShutdownMount.park, l.devicePark),
    ];
    final barred = choices.any((c) => !able(c.$1));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // The choices go under the word where both have no room.
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: AraSpace.s8,
          children: [
            Text(l.shutdownMount, style: kPhoneText),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (final (i, (value, label)) in choices.indexed)
                  Opacity(
                    opacity: able(value) ? 1 : 0.4,
                    child: SimpleSegment(
                      key: Key('shutdown-mount-$i'),
                      label: label,
                      group: l.shutdownMount,
                      selected: value == move,
                      radius: AraRadius.container,
                      padding: const EdgeInsets.symmetric(horizontal: 10),
                      onTap: now.sending || !able(value) || value == move
                          ? null
                          : _meant(() => _chosen(() => _mount = value)),
                    ),
                  ),
              ],
            ),
          ],
        ),
        if (barred)
          Text(
            [
              for (final (value, label) in choices)
                if (!able(value)) '$label: ${l.shutdownMountCannot}',
            ].join('\n'),
            style: kSimpleUnit,
          ),
      ],
    );
  }

  /// The plan that this ends: of this app or another, picked or not.
  Widget? _planWarning(AppLocalizations l) {
    final runs = ref.watch(planOnRigProvider);
    if (runs == false) return null;
    final picked = ref.watch(sequenceRunStateProvider).value;
    final id = picked?.state?.isActive ?? false
        ? picked!.sequenceId
        : ref
              .watch(rigRunsProvider)
              .entries
              .where((r) => r.value.isActive)
              .firstOrNull
              ?.key;
    final name = ref
        .watch(sequenceListProvider)
        .value
        ?.where((s) => s.id == id)
        .firstOrNull
        ?.name;
    return _Note(
      id == null
          ? l.shutdownPlanUnknown
          : name == null || name.isEmpty
          ? l.shutdownPlanRuns
          : l.shutdownNamedPlanRuns(name),
      icon: Icons.warning_amber,
      color: AraColors.accentBusy,
    );
  }
}

/// What the device tells the app and the window has to know. Android's Back
/// closes the open window, before a page under it hears of it: the app's
/// listeners are asked in the order they came, so this one stands above
/// [MaterialApp]. And back in front, the app looks where the rig is by now.
class ShutdownSystemEvents extends ConsumerStatefulWidget {
  const ShutdownSystemEvents({super.key, required this.child});

  final Widget child;

  @override
  ConsumerState<ShutdownSystemEvents> createState() =>
      _ShutdownSystemEventsState();
}

class _ShutdownSystemEventsState extends ConsumerState<ShutdownSystemEvents>
    with WidgetsBindingObserver {
  var _pagesTakeBack = false;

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

  @override
  Future<bool> didPopRoute() async {
    if (!ref.read(shutdownProvider).open ||
        ref.read(safetyAlarmShowingProvider)) {
      return false;
    }
    ref.read(shutdownProvider.notifier).hide();
    return true;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      ref.read(shutdownProvider.notifier).resumed();
    }
  }

  /// Without this Android leaves the app and does not ask, as [WidgetsApp]
  /// has it; like there, not before the app is ready.
  void _tellSystem() {
    final life = WidgetsBinding.instance.lifecycleState;
    if (life == null || life == AppLifecycleState.detached) return;
    SystemNavigator.setFrameworkHandlesBack(
      _pagesTakeBack || ref.read(shutdownProvider).open,
    );
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(shutdownProvider.select((s) => s.open), (_, _) => _tellSystem());
    return NotificationListener<NavigationNotification>(
      onNotification: (n) {
        _pagesTakeBack = n.canHandlePop;
        _tellSystem();
        return true;
      },
      child: widget.child,
    );
  }
}

/// A sentence that has to be seen: its icon and colour say what kind it is.
class _Note extends StatelessWidget {
  const _Note(this.text, {required this.icon, required this.color});

  final String text;
  final IconData icon;
  final Color color;

  @override
  Widget build(BuildContext context) => Row(
    crossAxisAlignment: CrossAxisAlignment.start,
    spacing: AraSpace.s8,
    children: [
      Icon(icon, size: 20, color: color),
      Expanded(
        child: Text(
          text,
          style: kSimpleText.copyWith(fontWeight: FontWeight.w600),
        ),
      ),
    ],
  );
}

/// What will happen, numbered: the order matters.
class _Happens extends StatelessWidget {
  const _Happens(this.lines, {this.style = kSimpleText});

  final List<String> lines;
  final TextStyle style;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    spacing: AraSpace.s4,
    children: [
      for (final (i, line) in lines.indexed)
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: AraSpace.s8,
          children: [
            Text('${i + 1}.', style: style),
            Expanded(child: Text(line, style: style)),
          ],
        ),
    ],
  );
}

/// The rig's steps, each with a word for where it stands: never by colour or
/// shape alone.
class _Steps extends StatelessWidget {
  const _Steps(this.now, {this.cameraC});

  final ShutdownState now;

  /// The camera's sensor in °C, for the step that warms it.
  final double? cameraC;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final steps = [
      for (final s in now.status?.steps ?? const <EndNightStep>[])
        // The rig lists it also when nobody asked for it.
        if (!now.keepsOn || s.id != EndNightSteps.hostPoweroff) s,
    ];
    final ended =
        now.stage == ShutdownStage.cancelled ||
        now.stage == ShutdownStage.stopped;
    // After an early end the rig skips what it did not come to.
    final last = ended
        ? steps.lastIndexWhere(
            (s) =>
                s.state == EndNightStepState.done ||
                s.state == EndNightStepState.failed,
          )
        : steps.length;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: AraSpace.s4,
      children: [
        for (final (i, s) in steps.indexed) _row(l, s, notRun: i > last),
      ],
    );
  }

  Widget _row(AppLocalizations l, EndNightStep step, {required bool notRun}) {
    final (icon, color, word) = switch (step.state) {
      EndNightStepState.skipped when notRun => (
        Icons.remove,
        AraColors.textTertiary,
        l.shutdownStepNotRun,
      ),
      EndNightStepState.skipped => (
        Icons.remove,
        AraColors.textTertiary,
        l.shutdownStepSkipped,
      ),
      EndNightStepState.pending => (
        Icons.more_horiz,
        AraColors.textTertiary,
        l.shutdownStepWaits,
      ),
      EndNightStepState.running => (
        Icons.arrow_forward,
        AraColors.linkText,
        switch (cameraC) {
          final c? when step.id == EndNightSteps.warmCooler =>
            switch (now.status?.warmMinutesLeft) {
              final left? => l.shutdownStepWarming(simpleCelsius(l, c), left),
              null => l.shutdownStepWarmingNow(simpleCelsius(l, c)),
            },
          _ => l.shutdownStepNow,
        },
      ),
      EndNightStepState.done => (
        Icons.check,
        AraColors.accentConnected,
        l.shutdownStepDone,
      ),
      EndNightStepState.failed => (
        Icons.error_outline,
        AraColors.errorText,
        l.shutdownStepFailed,
      ),
    };
    final running = step.state == EndNightStepState.running;
    final label = Text(
      shutdownStepLabel(l, step.id),
      style: kSimpleText.copyWith(fontWeight: running ? FontWeight.w600 : null),
    );
    final state = Text(word, style: kSimpleText.copyWith(color: color));
    return MergeSemantics(
      child: Row(
        key: Key('shutdown-step-${step.id}'),
        spacing: AraSpace.s8,
        children: [
          Icon(icon, size: 18, color: color),
          // The numbers of the warming camera go under its name where both have
          // no room.
          if (running && step.id == EndNightSteps.warmCooler)
            Expanded(
              child: Wrap(
                alignment: WrapAlignment.spaceBetween,
                spacing: AraSpace.s8,
                children: [label, state],
              ),
            )
          else ...[Expanded(child: label), state],
        ],
      ),
    );
  }
}

/// A step in words; a step this app does not know shows its token.
String shutdownStepLabel(AppLocalizations l, String id) => switch (id) {
  EndNightSteps.abortRun => l.shutdownStepPlan,
  EndNightSteps.stopGuiding => l.shutdownStepGuiding,
  EndNightSteps.findHome => l.shutdownStepHome,
  EndNightSteps.parkMount => l.shutdownStepPark,
  EndNightSteps.stopTracking => l.shutdownStepTracking,
  EndNightSteps.disconnectDevices => l.shutdownStepDevices,
  EndNightSteps.warmCooler => l.shutdownStepWarm,
  EndNightSteps.disconnectCamera => l.shutdownStepCamera,
  EndNightSteps.notify => l.shutdownStepNotify,
  EndNightSteps.hostPoweroff => l.shutdownStepOff,
  EndNightSteps.hostRestart => l.shutdownStepRestart,
  _ => id,
};
