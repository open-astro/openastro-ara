import 'dart:async';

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

  /// Moves [direction] at [rate] (deg/s) until [release].
  void press(String direction, double rate) {
    if (_held != null) release();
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
  }
}
