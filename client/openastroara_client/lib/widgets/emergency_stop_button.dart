import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart'
    show PointerDeviceKind, kLongPressTimeout, kPrimaryButton;
import 'package:material_ui/material_ui.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../l10n/l10n.dart';
import '../models/server.dart';
import '../services/last_rig_service.dart';
import '../services/server_api.dart';
import '../state/equipment/camera_state.dart';
import '../state/alarm/local_emergency_stop_state.dart';
import '../theme/ara_colors.dart';
import '../state/saved_server_state.dart';
import '../state/server_state.dart' show autoPickRig, lastRigProvider, sameRig;
import '../util/friendly_error.dart';
import '../state/simple_messages_state.dart';
import '../state/simple_mode_state.dart' show simpleOnComputerProvider;
import '../state/stop_state.dart';
import '../state/ws/client_session_state.dart';
import 'adaptive_dialog.dart';
import 'adaptive_controls.dart';
import 'window_observer.dart';

export '../state/alarm/local_emergency_stop_state.dart'
    show emergencyStopHeldProvider, emergencyStopInFlightProvider;

/// §35.3 — the persistent big red button, always visible in the bottom
/// status bar. Press and hold for 2 s ("Hold to confirm", a fill sweeping
/// across) → the daemon aborts
/// the running sequence, stops the mount where it is with tracking off (never a park),
/// halts the rotator, aborts the in-flight exposure, stops the guide-camera focus loop,
/// the Bahtinov readout, autofocus and polar alignment, stops guiding, switches the
/// flat panel light off and the camera's cooler off. The message
/// reports honestly what each rung did (a dead mount says so instead of
/// pretending it stopped). Letting go early sends nothing. Keyboard and
/// screen-reader activation can't hold, so they get the confirm dialog
/// ("Stop everything now?") instead; Simple Mode's versions, which show no
/// popups, ask them to press again within 3 s (PRESS AGAIN).
///
/// Heavier than any other control (ALP-4812): a ring of Fault Red set off by
/// a dark gap. [simple] is Simple Mode's version — 56 px tall, 10 px corners,
/// 14 px text — matching the design preview. Standard Mode's own is 24 px tall
/// on a computer and 44 px on a phone or tablet.
class EmergencyStopButton extends ConsumerStatefulWidget {
  const EmergencyStopButton({
    super.key,
    this.simple = false,
    this.compact = false,
    this.enabled = true,
    this.label,
  });

  /// Replaces the idle "STOP" word (the safety alarm's "Emergency Abort");
  /// the hold, its fill and the stop itself are unchanged.
  final String? label;

  final bool simple;

  /// Simple Mode's version in the deck and the bar: a 60 px square reading STOP (HOLD while
  /// held), same hold-to-confirm.
  final bool compact;

  /// False: drawn disabled in its place (a phone before any rig has been
  /// connected, #1775).
  final bool enabled;

  @override
  ConsumerState<EmergencyStopButton> createState() =>
      _EmergencyStopButtonState();
}

/// How long the press has to be held.
const kEmergencyStopHold = Duration(seconds: 2);

class _EmergencyStopButtonState extends ConsumerState<EmergencyStopButton>
    with SingleTickerProviderStateMixin {
  /// A stop is on its way, from this button or a shutter's hold.
  bool get _inFlight => ref.read(emergencyStopInFlightProvider);

  /// The fill's sweep. It only shows the hold: [_holds] confirm it.
  late final AnimationController _hold = _holdFill(this, kEmergencyStopHold);

  /// The fingers that hold the button, each with its own full
  /// [kEmergencyStopHold]: the first to reach it is the confirmation. A timer,
  /// not the animation, which the system can shorten.
  final _holds = <int, Timer>{};

  /// Every finger on the button, so that its own onPressed (which fires on
  /// release) doesn't also open the dialog meant for keyboard and screen
  /// readers.
  final _touching = <int>{};
  late final _held = ref.read(emergencyStopHeldProvider.notifier);

  /// The press is down and counting: the label reads "Hold to confirm".
  bool get _holding => _holds.isNotEmpty;

  /// Simple Mode, keyboard or screen reader: pressed once, waiting for the
  /// second press.
  bool _armed = false;
  Timer? _disarm;

  /// How long the first press stays armed.
  static const _pressAgainWindow = Duration(seconds: 3);

  @override
  void dispose() {
    _endHolds();
    // Not while the tree changes.
    if (_touching.isNotEmpty) scheduleMicrotask(() => _held.set(this, held: false));
    _hold.dispose();
    _disarm?.cancel();
    super.dispose();
  }

  void _pressDown(PointerDownEvent e) {
    if (!widget.enabled) return;
    // Only the primary button (a finger, a left click) arms the hold.
    if (e.kind == PointerDeviceKind.mouse && e.buttons != kPrimaryButton) {
      return;
    }
    _touching.add(e.pointer);
    _held.set(this, held: true);
    if (_inFlight) return;
    if (!_holding) _hold.forward(from: 0);
    setState(() => _holds[e.pointer] = Timer(kEmergencyStopHold, _confirmed));
  }

  void _confirmed() {
    setState(_endHolds);
    _hold.value = 0;
    _stop();
  }

  void _endHolds() {
    for (final hold in _holds.values) {
      hold.cancel();
    }
    _holds.clear();
  }

  void _pressEnd(PointerEvent e) {
    // The finger can outlast the page the button was on.
    if (!mounted) return;
    final first = _holds.keys.firstOrNull;
    // A release short of 2 s sends nothing.
    if (_holds.remove(e.pointer) case final hold?) {
      hold.cancel();
      setState(() {});
      if (!_holding) {
        MediaQuery.disableAnimationsOf(context)
            ? _hold.value = 0
            : _hold.reverse();
      } else if (e.pointer == first) {
        // Another finger still holds, for less long: the fill must not run
        // ahead of it.
        _hold.forward(from: 0);
      }
    }
    // onPressed (if the release counts as a tap) runs in this same dispatch.
    scheduleMicrotask(() {
      _touching.remove(e.pointer);
      if (mounted) _held.set(this, held: _touching.isNotEmpty);
    });
  }

  void _onPressed() {
    if (_touching.isNotEmpty) return;
    // The flip alert would cover the question.
    if (widget.simple || widget.compact || windowObserver.alertUp) {
      _pressAgain();
    } else {
      _confirmAndStop();
    }
  }

  void _pressAgain() {
    if (_armed) {
      _disarm?.cancel();
      setState(() => _armed = false);
      _stop();
      return;
    }
    setState(() => _armed = true);
    SemanticsService.sendAnnouncement(
      View.of(context),
      context.l10n.estopPressAgainAnnouncement,
      Directionality.of(context),
    );
    _disarm = Timer(_pressAgainWindow, () {
      if (mounted) setState(() => _armed = false);
    });
  }

  Future<void> _confirmAndStop() async {
    final l10n = context.l10n;
    final confirmed = await showAdaptiveAlert<bool>(
      context: windowObserver.openFrom(context),
      builder: (dialogContext) => adaptiveAlertDialog(
        icon: Icon(
          Icons.warning_amber_rounded,
          color: AraColors.accentError,
          size: 32,
        ),
        title: Text(l10n.estopConfirmTitle),
        content: Text(l10n.estopConfirmBody),
        actions: [
          adaptiveDialogAction(
            dialogContext,
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: Text(l10n.estopCancel),
          ),
          // Stop stays the default action on both platforms.
          adaptiveDialogAction(
            dialogContext,
            filled: true,
            isDefault: true,
            isDestructive: true,
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: Text(l10n.estopConfirm),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    await _stop();
  }

  Future<void> _stop() => emergencyStopNow(
    context,
    failuresFirst: widget.simple || widget.compact,
  );

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    ref.watch(emergencyStopInFlightProvider);
    final still = MediaQuery.disableAnimationsOf(context);
    final compact = widget.compact;
    final simple = widget.simple || compact;
    const red = AraColors.emergencyStop;
    final radius = simple ? 10.0 : 16.0;
    final icon = _inFlight
        ? SizedBox(
            width: simple ? 18 : 14,
            height: simple ? 18 : 14,
            child: const AdaptiveProgressIndicator(strokeWidth: 2),
          )
        : Icon(Icons.report, size: simple ? 20 : 16);
    final label = Text(
      compact
          ? (_inFlight
                ? '…'
                : _holding
                ? l10n.estopCompactHold
                : _armed
                ? l10n.estopCompactPressAgain
                : l10n.estopCompactStop)
          : _inFlight
          ? l10n.estopStopping
          : _holding
          ? l10n.estopHoldToConfirm
          : _armed
          ? l10n.estopPressAgain
          : (widget.label ?? l10n.estopLabel),
      semanticsLabel: compact && _inFlight ? l10n.estopStopping : null,
      // A second line before it is cut. The square's one word has no second.
      maxLines: compact && !_armed ? 1 : 2,
      textAlign: TextAlign.center,
    );
    final style = FilledButton.styleFrom(
      backgroundColor: red,
      // Not onError: the app's dark scheme makes that black (4.2:1 on the red).
      foregroundColor: AraColors.onEmergencyStop,
      // Drawn disabled (#1775), STOP still reads as STOP: a dim red with the
      // icon and word in grey, not the theme's near-invisible default.
      disabledBackgroundColor: widget.enabled
          ? null
          : red.withValues(alpha: 0.24),
      disabledForegroundColor: widget.enabled ? null : AraColors.textSecondary,
      padding: EdgeInsets.symmetric(
        horizontal: compact ? 0 : (simple ? 8 : 18),
      ),
      minimumSize: Size(
        0,
        compact
            ? 54
            : simple
            ? 50
            : ref.watch(simpleOnComputerProvider)
            ? 24
            : 44,
      ),
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      // A computer's compact density would take 8 px off the height.
      visualDensity: VisualDensity.standard,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(radius),
      ),
      // From the theme's label style, so it carries the app's font family.
      textStyle: Theme.of(context).textTheme.labelLarge?.copyWith(
        fontSize: compact ? 12 : (simple ? 14 : 13),
        fontWeight: compact ? FontWeight.w700 : FontWeight.w600,
      ),
    );
    // Simple Mode stacks the icon over the label: the 60 px compact square
    // has no room for both on one line.
    final button = simple
        ? FilledButton(
            onPressed: _inFlight || !widget.enabled ? null : _onPressed,
            style: style,
            // Armed, the compact square drops the icon: PRESS AGAIN needs
            // both lines' room at larger text.
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (!(_armed && compact)) ...[icon, const SizedBox(height: 2)],
                label,
              ],
            ),
          )
        : FilledButton.icon(
            onPressed: _inFlight || !widget.enabled ? null : _onPressed,
            style: style,
            icon: icon,
            label: label,
          );
    return Padding(
      padding: EdgeInsets.symmetric(horizontal: simple ? 0 : 8),
      // Simple Mode's ring: a 2 px dark gap, then 1 px of Fault Red around it
      // (the full UI keeps its plain button; the hold and its sweep are both).
      child: Container(
        padding: EdgeInsets.all(simple ? 2 : 0),
        decoration: simple
            ? BoxDecoration(
                color: AraColors.bgPrimary,
                borderRadius: BorderRadius.circular(radius + 3),
                border: Border.all(color: red),
              )
            : null,
        child: Listener(
          onPointerDown: _pressDown,
          onPointerUp: _pressEnd,
          onPointerCancel: _pressEnd,
          child: Stack(
            fit: StackFit.passthrough,
            children: [
              button,
              // The hold's progress, sweeping left to right over the red.
              Positioned.fill(
                child: IgnorePointer(
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(radius),
                    child: AnimatedBuilder(
                      animation: _hold,
                      builder: (context, _) => FractionallySizedBox(
                        alignment: Alignment.centerLeft,
                        widthFactor: _sweep(_hold.value, still: still),
                        // Darkens, keeping HOLD at 7.7:1.
                        child: const ColoredBox(color: AraColors.holdFill),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The fill of a hold: it keeps its time when the system has animations off,
/// where Flutter runs any other animation at a twentieth of it.
AnimationController _holdFill(TickerProvider vsync, Duration duration) =>
    AnimationController(
      vsync: vsync,
      duration: duration,
      animationBehavior: AnimationBehavior.preserve,
    );

/// How much of the fill shows. With animations off ([still]) it moves in four
/// steps, and it is never full before the hold is.
double _sweep(double value, {required bool still}) =>
    still ? (value * 4).floor() / 4 : value;

/// The one Emergency Stop path (ADR 0009 rule 3): the status-bar button,
/// Simple Mode's Stop, every shutter's 2 s hold and a failure's Send again all
/// end here, and nothing else calls the daemon's emergency-stop route. It shows
/// no plan-running question (ADR 0013 rule 2). [failuresFirst]: Simple Mode's
/// message pill shows two lines, so a failed rung leads.
Future<void> emergencyStopNow(
  BuildContext context, {
  bool failuresFirst = true,
}) => _send(
  ProviderScope.containerOf(context, listen: false),
  userNotifier(context),
  context.l10n,
  failuresFirst: failuresFirst,
);

/// [emergencyStopNow] without its context, which is gone when Send again is
/// pressed on another page. [again] is the rig a failed stop was for, [lost]
/// the last rig of an earlier start, of which the app knows no address.
Future<void> _send(
  ProviderContainer container,
  UserNotify notify,
  AppLocalizations l10n, {
  required bool failuresFirst,
  AraServer? again,
  LastRig? lost,
}) async {
  if (container.read(emergencyStopInFlightProvider)) return;
  final active = container.read(activeServerProvider);
  // Its newest address, but never another rig that is connected by now.
  final server = lost != null
      ? autoPickRig([?active], lost)
      : again == null || (active != null && sameRig(again, active))
      ? active
      : again;
  if (server == null) {
    return _notReached(container, notify, l10n, failuresFirst, lost);
  }
  // The person has asked for this stop already: one press, no second hold.
  final sendAgain = SimpleMessageAction(
    l10n.estopSendAgain,
    () => unawaited(
      _send(
        container,
        notify,
        l10n,
        failuresFirst: failuresFirst,
        again: server,
      ),
    ),
  );
  final inFlight = container.read(emergencyStopInFlightProvider.notifier);
  inFlight.begin();
  container.read(localEmergencyStopProvider.notifier).pressed();
  VoidCallback? clearFailure;
  try {
    final result = await container
        .read(serverApiFactoryProvider)(server)
        .emergencyStop();
    // The cooler toggle polls every 15 s; show the stop's cooler-off now.
    if (container.read(cameraStatusProvider.exists)) {
      unawaited(container.read(cameraStatusProvider.notifier).refresh());
    }
    final failed = result.failedRungs.isNotEmpty;
    _tellFailedStops(container.read(stopProvider.notifier), server, result);
    final clear = notify(
      _summarize(l10n, result, failuresFirst: failuresFirst),
      error: failed,
      // Red when a rung failed; else amber, done but the rig needs a look.
      // Either way it waits to be read (user, 2026-11-04).
      warning: true,
      sticky: true,
      action: failed ? sendAgain : null,
    );
    if (failed) clearFailure = clear;
  } catch (e) {
    clearFailure = notify(
      l10n.estopFailed(friendlyError(l10n, e, action: l10n.estopActionReach)),
      error: true,
      // The stop did NOT happen: it waits to be read (ALP-5016).
      sticky: true,
      action: sendAgain,
    );
  } finally {
    inFlight.end(clearFailure);
  }
}

/// What Emergency Stop has stopped may no longer move: the message of an earlier
/// Stop that failed goes (#2500). A device that is not connected is no failed
/// rung, so the rotator's and the Polar Aligner's messages stay; the focuser's and
/// the cover's go only when the rig says that it stopped them.
void _tellFailedStops(
  StopNotifier stops,
  AraServer rig,
  EmergencyStopResult result,
) {
  final asked = !result.alreadyInProgress;
  for (final (what, ended) in [
    (StopOf.mount, result.mountStopped),
    (StopOf.guiding, result.guidingStopped),
    (StopOf.focuser, result.focuserStopped),
    (StopOf.flatCover, result.flatCoverStopped),
    (
      StopOf.autofocus,
      asked && !result.failedRungs.contains('cancel_autofocus'),
    ),
    for (final run in [StopOf.plan, StopOf.calibration])
      (run, asked && !result.failedRungs.contains('abort_runs')),
    (
      StopOf.polarAlign,
      asked && !result.failedRungs.contains('stop_polar_align'),
    ),
  ]) {
    if (ended) stops.worked(what, rig: rig);
  }
}

/// A stop with no rig to send it to. When the app knows its last rig ([lost],
/// else the one kept from an earlier start) it says that the stop did not reach
/// it; Send again sends one once that same rig is connected again.
Future<void> _notReached(
  ProviderContainer container,
  UserNotify notify,
  AppLocalizations l10n,
  bool failuresFirst,
  LastRig? lost,
) async {
  final inFlight = container.read(emergencyStopInFlightProvider.notifier);
  inFlight.begin();
  VoidCallback? clearFailure;
  try {
    final last = lost ?? await container.read(lastRigProvider.future);
    if (last == null) {
      notify(l10n.estopNoServer, error: true, snackBarRed: false);
      return;
    }
    clearFailure = notify(
      l10n.estopFailed(l10n.estopNotReached(last.name)),
      error: true,
      sticky: true,
      action: SimpleMessageAction(
        l10n.estopSendAgain,
        () => unawaited(
          _send(
            container,
            notify,
            l10n,
            failuresFirst: failuresFirst,
            lost: last,
          ),
        ),
      ),
    );
  } finally {
    inFlight.end(clearFailure);
  }
}

/// Wire tokens → operator-facing failure phrases. Every attempted-but-
/// failed rung is loud — a hung guider that kept correcting is exactly as
/// dangerous as a mount still moving, so no rung fails silently.
String _failurePhrase(AppLocalizations l, String rung) => switch (rung) {
  'abort_runs' => l.estopFailAbortRuns,
  'abort_exposure' => l.estopFailAbortExposure,
  'stop_guide_focus' => l.estopFailGuideFocus,
  'stop_bahtinov' => l.estopFailBahtinov,
  'cancel_autofocus' => l.estopFailAutofocus,
  'stop_polar_align' => l.estopFailPolarAlign,
  'stop_polar_aligner' => l.estopFailPolarAligner,
  'stop_guiding' => l.estopFailStopGuiding,
  'stop_mount' => l.estopFailStopMount,
  'halt_rotator' => l.estopFailRotator,
  'halt_focuser' => l.estopFailFocuser,
  'halt_flat_cover' => l.estopFailFlatCover,
  'stop_dome' => l.estopFailDome,
  'close_dome_shutter' => l.estopFailDomeShutterClose,
  'read_dome_shutter' => l.estopFailDomeShutterUnknown,
  'roof_left_open' => l.estopFailRoofLeftOpen,
  'flat_panel_light_off' => l.estopFailFlatPanel,
  'cooler_off' => l.estopFailCooler,
  _ => l.estopFailOther(rung),
};

/// [failuresFirst]: Simple Mode's message pill shows two lines, so a
/// failed rung leads instead of trailing off past them.
String _summarize(
  AppLocalizations l,
  EmergencyStopResult r, {
  bool failuresFirst = false,
}) {
  if (r.alreadyInProgress) {
    return l.estopAlreadyRunning;
  }
  final parts = <String>[
    r.runsAborted > 0 ? l.estopRunsAborted(r.runsAborted) : l.estopNoSequence,
    if (r.exposureAborted) l.estopExposureAborted,
    if (r.guidingStopped) l.estopGuidingStopped,
    if (r.mountStopped) l.estopMountStopped,
    if (r.domeStopped) l.estopDomeStopped,
    if (r.domeShutterCloses) l.estopDomeShutterCloses,
    if (r.focuserStopped) l.estopFocuserStopped,
    if (r.flatCoverStopped) l.estopFlatCoverStopped,
    if (r.flatPanelLightOff) l.estopFlatPanelOff,
    if (r.coolerOff) l.estopCoolerOff,
  ];
  final failures = r.failedRungs
      .map((rung) => _failurePhrase(l, rung))
      .toList(growable: false);
  final summary = l.estopSummary(parts.join(', '));
  if (failures.isEmpty) return summary;
  final check = l.estopCheckRig(failures.join('; '));
  return failuresFirst ? '$check $summary' : '$summary $check';
}

/// The hold every Simple Mode shutter has (#1911).
/// The timer starts at pointer down. A release before [kLongPressTimeout]
/// (500 ms) is a tap and runs [onTap]; the red fill and HOLD start at 500 ms;
/// 2 s from pointer down fires one Emergency Stop through [emergencyStopNow].
/// A release or a slide off the control after the fill started and before
/// 2 s cancels and fires nothing, and is no tap. A keyboard's Enter or a screen
/// reader's activate runs [onTap] too: it never stops anything by itself.
class EmergencyStopHold extends ConsumerStatefulWidget {
  const EmergencyStopHold({
    super.key,
    required this.child,
    this.onTap,
  });

  final Widget child;

  /// A pointer tap: a release before 500 ms.
  final VoidCallback? onTap;

  @override
  ConsumerState<EmergencyStopHold> createState() => _EmergencyStopHoldState();
}

class _EmergencyStopHoldState extends ConsumerState<EmergencyStopHold>
    with SingleTickerProviderStateMixin {
  /// The fill's sweep, from 500 ms to 2 s after pointer down.
  late final AnimationController _fill = _holdFill(
    this,
    kEmergencyStopHold - kLongPressTimeout,
  );
  Timer? _fillTimer;
  Timer? _fireTimer;

  /// The finger whose press counts, the first one down; null when none does.
  int? _down;

  /// 500 ms passed: the red fill and HOLD show.
  bool _filling = false;

  /// The pointers on the control, which the [Listener] handles; the
  /// [InkResponse] tap is for the keyboard and screen readers only.
  final _touching = <int>{};

  @override
  void dispose() {
    _fillTimer?.cancel();
    _fireTimer?.cancel();
    _fill.dispose();
    super.dispose();
  }

  void _pointerDown(PointerDownEvent e) {
    _touching.add(e.pointer);
    // Only a finger or the main mouse button, as the Emergency Stop.
    if (e.kind == PointerDeviceKind.mouse && e.buttons != kPrimaryButton) {
      return;
    }
    if (_down != null) return;
    _down = e.pointer;
    _fillTimer = Timer(kLongPressTimeout, () {
      _filling = true;
      _fill.forward(from: 0);
      setState(() {});
    });
    _fireTimer = Timer(kEmergencyStopHold, () {
      _reset();
      emergencyStopNow(context);
    });
  }

  void _pointerMove(PointerMoveEvent e) {
    if (e.pointer != _down) return;
    final size = context.size;
    if (size != null && !(Offset.zero & size).contains(e.localPosition)) {
      _reset();
    }
  }

  void _pointerUp(PointerUpEvent e) {
    scheduleMicrotask(() => _touching.remove(e.pointer));
    if (e.pointer != _down) return;
    final tap = !_filling;
    _reset();
    if (tap) widget.onTap?.call();
  }

  void _pointerCancel(PointerCancelEvent e) {
    scheduleMicrotask(() => _touching.remove(e.pointer));
    if (e.pointer == _down) _reset();
  }

  /// Ends the press: the timers stop and the fill goes. A press that fired
  /// leaves [_down] null, so its release is no tap.
  void _reset() {
    _fillTimer?.cancel();
    _fireTimer?.cancel();
    _down = null;
    if (_filling) {
      _filling = false;
      _fill.value = 0;
      if (mounted) setState(() {});
    }
  }

  @override
  Widget build(BuildContext context) {
    final still = MediaQuery.disableAnimationsOf(context);
    return Listener(
      onPointerDown: _pointerDown,
      onPointerMove: _pointerMove,
      onPointerUp: _pointerUp,
      onPointerCancel: _pointerCancel,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          InkResponse(
            radius: 36,
            onTap: widget.onTap == null
                ? null
                : () {
                    if (_touching.isEmpty) widget.onTap?.call();
                  },
            child: widget.child,
          ),
          if (_filling)
            Positioned.fill(
              child: IgnorePointer(
                child: ClipRRect(
                  key: const Key('emergency-hold-fill'),
                  borderRadius: const BorderRadius.all(Radius.circular(30)),
                  child: AnimatedBuilder(
                    animation: _fill,
                    builder: (context, _) => CustomPaint(
                      painter: _HoldSweep(
                        // Reduced motion: four steps, not a smooth sweep.
                        _sweep(_fill.value, still: still),
                      ),
                      child: Center(
                        child: Text(
                          context.l10n.estopCompactHold,
                          style: const TextStyle(
                            color: AraColors.onEmergencyStop,
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                            letterSpacing: 0.4,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// The hold's progress: Fault Red sweeping clockwise from twelve o'clock over
/// a dark red, so the word HOLD reads on both.
class _HoldSweep extends CustomPainter {
  const _HoldSweep(this.progress);

  final double progress;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(Offset.zero & size, Paint()..color = AraColors.holdBase);
    final centre = size.center(Offset.zero);
    final reach = size.longestSide;
    canvas.drawArc(
      Rect.fromCircle(center: centre, radius: reach),
      -math.pi / 2,
      2 * math.pi * progress,
      true,
      Paint()..color = AraColors.emergencyStop,
    );
  }

  @override
  bool shouldRepaint(_HoldSweep old) => old.progress != progress;
}
