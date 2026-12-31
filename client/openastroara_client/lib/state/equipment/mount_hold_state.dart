import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/l10n.dart';
import '../../models/mount_status.dart';
import '../alarm/local_emergency_stop_state.dart';
import '../alarm/safety_alarm_state.dart';
import '../guider/guider_state.dart';
import '../polar_align/polar_align_state.dart';
import '../sequencer/sequence_list_state.dart';
import 'mount_state.dart';

/// Moving the mount by hand (#1649): what both looks' direction pads share.
/// The pads draw the arrows; when an arrow may move the mount, and how the
/// move ends, is decided here only.

/// How long a held direction's lease is, and how often it is renewed: the rig
/// stops the axis by itself about a second after the renewals stop.
const int kMountHoldLeaseMs = 1000;
const Duration kMountHoldRenew = Duration(milliseconds: 300);

/// How long a finger rests on an arrow before the mount moves, so a swipe that
/// starts there moves nothing (#2465).
const Duration kMountTouchDelay = Duration(milliseconds: 100);

/// How far a finger goes within [kMountTouchDelay] to be a swipe. Less than a
/// scroll needs, so a slow swipe counts too.
const double kMountTouchSlop = kTouchSlop / 2;

/// The eight directions as (axis, sign) moves: the primary axis (RA/azimuth)
/// is W − / E +, the secondary (Dec/altitude) S − / N +.
const kMountDirections = <String, List<(int, int)>>{
  'nw': [(1, 1), (0, -1)],
  'n': [(1, 1)],
  'ne': [(1, 1), (0, 1)],
  'w': [(0, -1)],
  'e': [(0, 1)],
  'sw': [(1, -1), (0, -1)],
  's': [(1, -1)],
  'se': [(1, -1), (0, 1)],
};

/// Why the arrows can't move the mount now, first match wins; null when they
/// can. [planImaging] null: the rig has not said whether a plan runs. A GoTo
/// under way leaves Stop working; while the pad itself moves the
/// mount ([padMoving]) the mount's Slewing is the pad's own move (ASCOM sets
/// it during MoveAxis), not a GoTo. Pure — unit-tested.
String? mountHoldBlocker(
  AppLocalizations l10n,
  MountStatus m, {
  required bool? planImaging,
  required bool polarAligning,
  required bool guiding,
  bool padMoving = false,
}) {
  if (m.parked) return l10n.padUnparkToMove;
  if (planImaging == null) return l10n.padCheckingPlan;
  if (planImaging) return l10n.padPausePlan;
  if (polarAligning) return l10n.padPolarRunning;
  if (guiding) return l10n.padStopGuiding;
  if (m.isBusy && !padMoving) return l10n.padSlewing;
  return null;
}

/// [mountHoldBlocker] on what the rig does now.
String? watchMountHoldBlocker(
  WidgetRef ref,
  AppLocalizations l10n,
  MountStatus m,
) => mountHoldBlocker(
  l10n,
  m,
  planImaging: ref.watch(planImagingProvider),
  polarAligning: ref.watch(polarAlignLiveProvider).isActive,
  guiding: ref.watch(guiderStatusProvider).value?.stopEndsPhase ?? false,
  padMoving: ref.watch(mountPadMovingProvider),
);

/// A pad moves the mount: from a press until a few seconds after it is let
/// go (the mount slows down after the stop). The pads read it so the mount's
/// Slewing during a pad move doesn't block the pad (#1649).
class MountPadMovingNotifier extends Notifier<bool> {
  Timer? _settle;

  @override
  bool build() {
    ref.onDispose(() => _settle?.cancel());
    return false;
  }

  void pressed() {
    _settle?.cancel();
    state = true;
  }

  void released() {
    _settle?.cancel();
    _settle = Timer(const Duration(seconds: 3), () {
      if (ref.mounted) state = false;
    });
  }
}

final mountPadMovingProvider = NotifierProvider<MountPadMovingNotifier, bool>(
  MountPadMovingNotifier.new,
);

/// One pad's held direction. Each start carries a short lease and is renewed
/// while the direction is held, so a lost link stops the mount on the rig.
/// Leaving the app, a safety alarm, Emergency Stop, Stop Mount and [dispose]
/// stop it too.
///
/// The pad makes one in `initState` and gives it up in its own `dispose`.
class MountHold with WidgetsBindingObserver {
  MountHold(
    WidgetRef ref, {
    required this.onChanged,
    required this.onRefused,
    required this.onStopFailed,
  }) // Read now: dispose may still have to stop a held move, and ref is gone by
     // then.
     : _mount = ref.read(mountProvider.notifier),
       _moving = ref.read(mountPadMovingProvider.notifier) {
    WidgetsBinding.instance.addObserver(this);
    ref.listenManual(safetyAlarmShowingProvider, (_, showing) {
      if (showing) release();
    });
    // A stop from this device (a second finger, a key) ends the move: the
    // renewals would start the motor again. A new press is needed.
    ref.listenManual(localEmergencyStopProvider, (_, _) => release());
    ref.listenManual(mountStopsSentProvider, (_, _) => release());
  }

  final MountNotifier _mount;
  final MountPadMovingNotifier _moving;

  /// The held direction changed: draw the pad again.
  final VoidCallback onChanged;

  /// The rig refused to start a move: called once per press (a diagonal's two
  /// starts share it).
  final void Function(Object error) onRefused;

  /// Stop did not reach the mount.
  final void Function(Object error) onStopFailed;

  /// The held direction, a key of [kMountDirections].
  String? get held => _held;
  String? _held;
  double _rate = 0;
  Timer? _renew;
  bool _refused = false;
  bool _disposed = false;

  late final _touches = _ArrowTouches(this);

  /// The touch that has not moved the mount yet. Every stop ends it too.
  Timer? _waiting;
  String? _waitingFor;

  /// A pointer went down on [direction]'s arrow, which covers [within] of the
  /// screen; [begin] is the pad's press. A mouse button presses at once and
  /// until it is let go. A finger presses after [kMountTouchDelay], and lets go
  /// when it lifts, is cancelled, leaves the arrow or scrolls the page.
  void touch(
    PointerDownEvent down,
    String direction, {
    required Rect within,
    required VoidCallback begin,
  }) {
    _touches.follow(down, direction, within);
    _stopWaiting();
    if (down.kind == PointerDeviceKind.mouse) return begin();
    _waitingFor = direction;
    _waiting = Timer(kMountTouchDelay, () {
      _stopWaiting();
      begin();
    });
  }

  void _stopWaiting() {
    _waiting?.cancel();
    _waiting = null;
    _waitingFor = null;
  }

  /// The press on [direction] ended, however it ended.
  void letGo(String direction) {
    if (_waitingFor == direction) _stopWaiting();
    if (_held == direction) release();
  }

  /// Moves [direction] at [rate] (deg/s) until [release].
  void press(String direction, double rate) {
    release();
    _moving.pressed();
    _held = direction;
    _rate = rate;
    _refused = false;
    onChanged();
    _start();
    _renew = Timer.periodic(kMountHoldRenew, (_) => _start());
  }

  void _start() {
    for (final (axis, sign) in kMountDirections[_held]!) {
      _send(axis, sign * _rate, lease: kMountHoldLeaseMs);
    }
    // The position follows the move: many mounts report a hand move as
    // tracking, not slewing, so the busy poll never starts.
    _mount.refresh().ignore();
  }

  /// Ends the held move; nothing held, nothing sent.
  void release() {
    _stopWaiting();
    final direction = _held;
    if (direction == null) return;
    _end();
    for (final (axis, _) in kMountDirections[direction]!) {
      _send(axis, 0);
    }
    if (!_disposed) _mount.refresh().ignore();
  }

  /// The pad's Stop: every motion of the mount ends, a GoTo too. It asks no
  /// lock and waits for nothing.
  void stopAll() {
    // The arrow counts as let go, or the rig would take the next press for the
    // one this stop ended.
    release();
    _mount.abortSlew().catchError((Object e) {
      if (!_disposed) onStopFailed(e);
      return false;
    });
  }

  void _end() {
    _renew?.cancel();
    _renew = null;
    _held = null;
    _moving.released();
    if (!_disposed) onChanged();
  }

  // Fire-and-forget: a release must never wait. A refused start is said once
  // per press; stop legs stay silent (the lease and Stop back them up).
  void _send(int axis, double rate, {int? lease}) {
    _mount.moveAxis(axis: axis, rate: rate, leaseMs: lease).catchError((
      Object e,
    ) {
      if (rate != 0 && !_refused && !_disposed) {
        _refused = true;
        // The rig said no: nothing to renew.
        _renew?.cancel();
        _renew = null;
        onRefused(e);
      }
      return false;
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) release();
  }

  void dispose() {
    _disposed = true;
    WidgetsBinding.instance.removeObserver(this);
    release();
    _touches.dispose();
  }
}

/// Follows the pointers on a pad's arrows. It never claims a touch: the page
/// may still scroll with it, and that ends the press.
///
/// It belongs to the pad, not to an arrow, so an arrow drawn anew under the
/// finger (the phone turned) still hears it lift.
class _ArrowTouches extends OneSequenceGestureRecognizer {
  _ArrowTouches(this._hold);

  final MountHold _hold;
  final _down = <int, ({String direction, Rect within, PointerDownEvent at})>{};

  void follow(PointerDownEvent down, String direction, Rect within) {
    _down[down.pointer] = (direction: direction, within: within, at: down);
    addPointer(down);
  }

  @override
  void handleEvent(PointerEvent event) {
    final touch = _down[event.pointer];
    if (touch == null) return;
    if (event is PointerUpEvent || event is PointerCancelEvent) {
      _end(event.pointer);
    } else if (event is PointerMoveEvent && !_isMouse(touch.at)) {
      final swiped =
          _hold._waitingFor == touch.direction &&
          (event.position - touch.at.position).distance > kMountTouchSlop;
      if (swiped || !touch.within.contains(event.position)) {
        _end(event.pointer);
      }
    }
  }

  static bool _isMouse(PointerEvent event) =>
      event.kind == PointerDeviceKind.mouse;

  void _end(int pointer) {
    final touch = _down.remove(pointer);
    if (touch == null) return;
    _hold.letGo(touch.direction);
    resolvePointer(pointer, GestureDisposition.rejected);
    stopTrackingPointer(pointer);
  }

  @override
  void acceptGesture(int pointer) {}

  /// Something else took the touch: the page scrolls with it. A mouse button
  /// still holds its arrow.
  @override
  void rejectGesture(int pointer) {
    final touch = _down[pointer];
    if (touch != null && !_isMouse(touch.at)) _end(pointer);
  }

  @override
  void didStopTrackingLastPointer(int pointer) {}

  @override
  String get debugDescription => 'mount arrow';
}

/// One arrow of a direction pad under a pointer (see [MountHold.touch]).
class MountArrow extends StatelessWidget {
  const MountArrow({
    super.key,
    required this.hold,
    required this.direction,
    required this.onPress,
    required this.child,
  });

  final MountHold hold;

  /// A key of [kMountDirections].
  final String direction;

  /// The pad's press; null: the arrow is off.
  final VoidCallback? onPress;
  final Widget child;

  @override
  Widget build(BuildContext context) => Listener(
    onPointerDown: onPress == null
        ? null
        : (down) {
            final box = context.findRenderObject()! as RenderBox;
            hold.touch(
              down,
              direction,
              within: MatrixUtils.transformRect(
                box.getTransformTo(null),
                Offset.zero & box.size,
              ),
              begin: onPress!,
            );
          },
    child: child,
  );
}
